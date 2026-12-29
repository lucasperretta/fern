-- Update changed areas of Search on Home, then clean the screen after a pause.
local ffi = require("ffi")
local BB = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local UI = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local logger = require("logger")

-- Use the same dispatch table as stock and refresh diagnostics. A separate entry,
-- appended after the ordinary requests, cannot be merged or promoted.
local methods
if type(UI._repaint) == "function" then
    for i = 1, debug.getinfo(UI._repaint, "u").nups do
        local name, value = debug.getupvalue(UI._repaint, i)
        if name == "refresh_methods" then methods = value; break end
    end
end
if type(methods) ~= "table" or type(methods.full) ~= "function" or Device.model ~= "Kobo_monza" then return end

ffi.cdef[[int memcmp(const void *a, const void *b, size_t n);]]
local memcmp = ffi.C.memcmp
local Refresh = {}
local SETTLE_DELAY = 1.5
local capture, frame, queued, sending
local waiting, cleanup, due

local function active(chooser)
    local home, window = chooser._storyteller_home, chooser.ui
    return home and (home.search_open or (home.query or "") ~= "") and window
        and not window.tearing_down and not window.selected_files and chooser.show_parent == window
        and not Device.screen_saver_mode and home.visible() and home
end

local function clearHome(chooser)
    local home = active(chooser)
    if not home then return false end
    local stack = UI._window_stack
    return stack[1] and stack[1].widget == chooser.ui
        and (#stack == 1 or #stack == 2 and home.search and stack[2].widget == home.search.input.keyboard)
end

local function ready()
    local bb = Screen.bb
    return rawget(Screen, "mech_refresh") and Screen.waveform_color and Screen.update_data
        and Screen.refresh_pixel_size == 1 and not Screen.viewport and not Screen.night_mode
        and Screen.hw_dithering and Screen:isColorEnabled()
        and Screen.alignment_constraint == 16 and Screen.dither_alignment_constraint == 16
        and bb:getType() == BB.TYPE_BBRGB32 and bb.w % 16 == 0 and bb.h % 16 == 0
        and not UI.currently_scrolling and not G_reader_settings:isTrue("avoid_flashing_ui")
end

local function logicalRect(bb, x, y, w, h)
    local rotation = bb:getRotation()
    if rotation == 1 then return y, bb.w - x - w, h, w end
    if rotation == 2 then return bb.w - x - w, bb.h - y - h, w, h end
    if rotation == 3 then return bb.h - y - h, x, h, w end
    return x, y, w, h
end

-- Stock still sends its regions as requested. Exclude the pixels those
-- requests will cover, with the same alignment the driver uses.
local function changedAreas(before, bb)
    for _, request in ipairs(UI._refresh_stack) do
        local r = request.region
        local x, y, w, h = bb:getBoundedRect(r.x, r.y, r.w, r.h, 16)
        if w > 1 and h > 1 then before:blitFrom(bb, x, y, x, y, w, h) end
    end

    local width, height, stride = bb.w, bb.h, bb.stride
    local old = ffi.cast("const uint8_t *", before.data)
    local new = ffi.cast("const uint8_t *", bb.data)
    local regions, touched, previous = {}, {}, {}
    local columns = width / 16
    for y = 0, height - 1, 16 do
        for i = 0, columns - 1 do touched[i] = false end
        local count = 0
        for j = y, y + 15 do
            if count == columns then break end
            local a, b = old + j * stride, new + j * stride
            if memcmp(a, b, width * 4) ~= 0 then
                for i = 0, columns - 1 do
                    if not touched[i] and memcmp(a + i * 64, b + i * 64, 64) ~= 0 then
                        touched[i], count = true, count + 1
                    end
                end
            end
        end
        local first, row = nil, {}
        for i = 0, columns do
            if touched[i] then
                first = first or i
            elseif first then
                local x, w = first * 16, (i - first) * 16
                local rect = previous[x]
                if rect and rect.w == w then
                    rect.h = rect.h + 16
                else
                    rect = { x = x, y = y, w = w, h = 16 }
                    regions[#regions + 1] = rect
                end
                row[x], first = rect, nil
            end
        end
        previous = row
    end
    return regions
end

function Refresh.pause(chooser)
    if chooser and waiting == chooser then
        if cleanup then UI:unschedule(cleanup) end
        cleanup, due = nil, nil
    end
end

function Refresh.cancel(chooser)
    if waiting ~= chooser then return end
    Refresh.pause(chooser)
    waiting = nil
end

local function finishFrame()
    local callbacks = UI._refresh_func_stack
    if callbacks[#callbacks] ~= finishFrame then
        -- Calls made after Search still get to enqueue their ordinary requests.
        callbacks[#callbacks + 1] = finishFrame
        return
    end
    queued = nil
    local update = frame
    frame = nil
    if update then
        local before, bb = update.before, Screen.bb
        local visible = active(update.chooser)
        local same = visible and ready() and bb == update.bb and bb:getRotation() == before:getRotation()
            and bb:getInverse() == before:getInverse() and bb.stride == before.stride
        local ok, regions
        if same then ok, regions = pcall(changedAreas, before, bb) end
        before:free()
        if visible and not ok then
            -- A changed framebuffer or a comparison error uses Cover browser's regions.
            for _, fallback in ipairs(update.fallback) do
                local mode, region, dither = fallback()
                if mode then UI:_refresh(clearHome(update.chooser) and mode or "ui", region, dither) end
            end
        else
            sending = ok and #regions > 0 and { chooser = update.chooser, regions = regions } or nil
            -- Even an identical repaint needs an entry to suppress stock's implicit
            -- whole-screen partial. The entry sends nothing if no pixels changed.
            local requests = UI._refresh_stack
            requests[#requests + 1] = { mode = "fern_search", region = Geom:new{} }
        end
    end
    if due and not sending then
        local action = due
        due = nil
        if update or UI._refresh_stack[1] then UI:nextTick(action)
        else
            Refresh.cancel(waiting)
            return "full", nil, true
        end
    end
end

local function finishAfterRequests()
    if queued then return end
    local callbacks = UI._refresh_func_stack
    callbacks[#callbacks + 1] = finishFrame
    queued = true
end

function Refresh.resume(chooser)
    if not chooser or waiting ~= chooser then return end
    Refresh.pause(chooser)
    if not clearHome(chooser) or not ready() then
        Refresh.cancel(chooser)
        return
    end
    local row = chooser._storyteller_home.search
    if row and (row.pending or row.closing) then return end
    local function clean()
        if cleanup ~= clean then return end
        if not clearHome(chooser) or not ready() then Refresh.cancel(chooser); return end
        due = clean
        finishAfterRequests()
    end
    cleanup = clean
    UI:scheduleIn(SETTLE_DELAY, clean)
end

function methods.fern_search(fb)
    local update = sending
    sending = nil
    if not update then return end
    -- Wait for the last ordinary update once. The stock wait logs failures.
    -- The previous update was already submitted, so a failed wait is not a rejection.
    if fb.marker ~= 0 and not fb:getMxcWaitForBypass() then fb:refreshWaitForLast() end

    local C = ffi.C
    local data = ffi.new("struct hwtcon_update_data", fb.update_data)
    local rejected, classifiers
    local path = setmetatable({
        update_data = data,
        marker = fb.marker,
        wait_for_submission_before = false,
        wait_for_submission_after = false,
        mech_wait_update_complete = false,
        _isKaleidoWaveFormMode = function(_, waveform)
            classifiers = classifiers + 1
            -- Keep CFA processing. The second check would promote the update to FULL.
            return classifiers == 1 and fb:_isKaleidoWaveFormMode(waveform)
        end,
        debug = function(message, ...)
            if message:match("^mxc_update:") then
                assert(classifiers == 2 and data.update_mode == C.UPDATE_MODE_PARTIAL
                    and data.waveform_mode == fb.waveform_color, "unexpected Search waveform")
            elseif message == "MXCFB_SEND_UPDATE ioctl failed:" then
                rejected = true
            end
            fb.debug(message, ...)
        end,
    }, { __index = fb })

    for _, region in ipairs(update.regions) do
        local x, y, w, h = logicalRect(fb.bb, region.x, region.y, region.w, region.h)
        data.flags, rejected, classifiers, path.marker = 0, false, 0, fb.marker
        local ok = pcall(fb.mech_refresh, path, false, fb.waveform_color, x, y, w, h, true)
        if ok and not rejected and path.marker ~= fb.marker then
            fb.marker = path.marker
        else
            logger.warn("Home Search: regional update rejected")
            fb:refreshUI(x, y, w, h, true)
        end
    end
    waiting = update.chooser
    Refresh.resume(waiting)
end

local show = UI.show
function UI:show(...)
    show(self, ...)
    if waiting and not clearHome(waiting) then Refresh.cancel(waiting) end
end

local full = Screen.refreshFullImp
function Screen:refreshFullImp(x, y, w, h, ...)
    if waiting and x == 0 and y == 0 and w == self:getWidth() and h == self:getHeight() then
        Refresh.cancel(waiting)
    end
    return full(self, x, y, w, h, ...)
end

function Refresh.capturing(chooser)
    return capture == chooser
end

function Refresh.draw(chooser, draw, ...)
    if not active(chooser) or not ready() then return draw(...) end
    local setDirty, previous = UI.setDirty, capture
    capture = chooser
    function UI:setDirty(widget, mode, ...)
        -- Cover browser sets this deferred request only if it built a page
        -- or found a late cover. A poll that found nothing never takes a copy.
        if widget == chooser.ui and type(mode) == "function" then
            if not frame then
                local bb = Screen.bb
                local ok, before = pcall(bb.copy, bb)
                if not ok then return setDirty(self, widget, mode, ...) end
                frame = { chooser = chooser, bb = bb, before = before, fallback = {} }
            end
            frame.fallback[#frame.fallback + 1] = mode
            finishAfterRequests()
            return setDirty(self, widget)
        end
        return setDirty(self, widget, mode, ...)
    end
    local ok, result = pcall(draw, ...)
    UI.setDirty, capture = setDirty, previous
    if not ok then error(result, 0) end
    return result
end

return Refresh
