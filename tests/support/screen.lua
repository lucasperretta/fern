-- The screen of a scene: stock's framebuffer on memory. Sizes, scale and rotation are real, refreshes are
-- recorded. What only the Kobo's own framebuffer has is missing, and says so. koreader.lua loads this.
--   screen(k, options)   makes k.screen and k.screen_refreshes; k.device is there already
return function(T, strict)
    -- What stock sets on the Kobo Libra Colour's framebuffer at start, and the line that does it. The
    -- source has another value (nil or false) in the table itself, so a test that needs one sets it.
    local MXCFB, LINUX = "ffi/framebuffer_mxcfb.lua", "ffi/framebuffer_linux.lua"
    local at_start = {}
    for file, names in pairs({
        [MXCFB] = { mech_refresh = 1008, mech_wait_update_complete = 1009, mech_wait_update_submission = 1010,
            wait_for_submission_after = 1012, alignment_constraint = 1018, dither_alignment_constraint = 1019,
            waveform_a2 = 1021, waveform_fast = 1022, waveform_ui = 1023, waveform_flashui = 1024, waveform_full = 1025,
            waveform_reagl = 1027, waveform_partial = 1028, waveform_night = 1030, waveform_flashnight = 1031,
            night_is_reagl = 1032, waveform_color = 1034, waveform_color_reagl = 1035, mech_poweron = 1037,
            CFA_PROCESSING_FLAG = 1061, update_data = 1084, marker_data = 1087, submission_data = 1095 },
        [LINUX] = { _finfo = 52, _vinfo = 53, fd = 54, fb_size = 97, data = 128, fb_bpp = 142, fb_rota = 145 },
    }) do
        for name, line in pairs(names) do at_start[name] = file .. ":" .. line end
    end

    -- The Kobo looks at its framebuffer to find out in which order a pixel has its colors.
    at_start.isBGRFrameBuffer = "frontend/device/generic/device.lua:273"

    local function screen(k, o)
        local BB, width, height, device = require("ffi/blitbuffer"), o.width or 1264, o.height or 1680, k.device
        T.stays("ffi/blitbuffer")
        local base = require("ffi/framebuffer")
        local bypass = G_reader_settings:readSetting("mxcfb_bypass_wait_for")
        if bypass == nil then bypass = not device:hasReliableMxcWaitFor() end
        -- As the Kobo's Device:init makes it.
        k.screen = strict(base:new{ device = device, debug = require("logger").dbg,
            mxcfb_bypass_wait_for = bypass, no_cfa_post_processing = G_reader_settings:isTrue("no_cfa_post_processing"),
            bb = BB.new(width, height, o.color ~= false and BB.TYPE_BBRGB32 or BB.TYPE_BB8) },
            "screen", MXCFB, "framebuffer", LINUX, "framebuffer", at_start)
        k.screen.is_always_portrait = device.isAlwaysPortrait() -- after new(), which would turn a wide screen
        device.screen = k.screen
        -- The Kobo's own versions of these do no more than stock's base class, because this device rotates
        -- in software.
        for _, name in ipairs({ "setRotationMode", "beforePaint", "afterPaint" }) do k.screen[name] = base[name] end
        -- It inverts in hardware, and stock keeps the state itself (frontend/device/kobo/device.lua:716).
        function k.screen:setHWNightmode(toggle) self.hw_night_mode = toggle end
        function k.screen:getHWNightmode() return self.hw_night_mode == true end
        k.screen_refreshes = {} -- what reached the panel, in order
        for _, mode in ipairs({ "A2", "Fast", "UI", "Partial", "FlashUI", "FlashPartial", "Full",
                "NoMergeUI", "NoMergePartial" }) do
            k.screen["refresh" .. mode .. "Imp"] = function(_, x, y, w, h)
                k.screen_refreshes[#k.screen_refreshes + 1] = { mode = mode, x = x, y = y, w = w, h = h }
            end
        end
        if o.scale then k.screen.scaleBySize = function(_, n) return o.scale(n) end end
        -- As stock's Device:init sets them, in its order.
        local saved = G_reader_settings
        k.screen.isColorScreen = device.hasColorScreen
        function k.screen.isColorEnabled()
            if G_reader_settings:has("color_rendering") then return G_reader_settings:isTrue("color_rendering") end
            return device.hasColorScreen()
        end
        function k.screen.getSize() return require("ui/geometry"):new{ x = 0, y = 0, w = k.screen:getWidth(), h = k.screen:getHeight() } end
        if saved:has("low_pan_rate") then k.screen.low_pan_rate = saved:readSetting("low_pan_rate")
        else k.screen.low_pan_rate = device:hasEinkScreen() end
        if saved:has("screen_dpi") then k.screen:setDPI(saved:readSetting("screen_dpi")) end
        if saved:isTrue("night_mode") then k.screen:toggleNightMode() end
        local rotation = saved:readSetting("closed_rotation_mode")
        if rotation and rotation ~= k.screen:getRotationMode() then k.screen:setRotationMode(rotation) end
        k.screen:setupDithering()
        if saved:isTrue("dev_no_hw_dither") then
            k.screen:toggleHWDithering(false)
            if saved:nilOrFalse("dev_no_sw_dither") then k.screen:toggleSWDithering(true) end
        end
    end
    return screen, at_start
end
