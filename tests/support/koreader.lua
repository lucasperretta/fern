-- The leaves of KOReader (device, clock, log, file system, C libraries) as stand-ins, with the
-- pinned stock tree's own code for everything above them. T.koreader(options) returns
--   { settings = table, screen = Screen, device = Device, ui = helpers of ui.lua, clock = µs }
-- options: settings       initial reader settings, copied   width, height, color   the screen
--          scale(n)       what Screen:scaleBySize does, instead of stock's rule
--          ui = "stock"   stock's UIManager             now()   another clock than the test's own (µs)
-- Called again, it starts over (restart.lua).
return function(T)
    local strict = T.use("strict")
    local screen = dofile(T.repo .. "/tests/support/screen.lua")(T, strict)
    -- Names of a C library, so there is no stock source to look them up in.
    local lfs_names = { "attributes", "chdir", "currentdir", "dir", "link", "lock", "lock_dir", "mkdir", "rmdir",
        "setmode", "symlinkattributes", "touch", "unlock" }

    local function copy(value) -- what a scene saves stays out of the table the test gave
        if type(value) ~= "table" then return value end
        local new = {}
        for name, part in pairs(value) do new[name] = copy(part) end
        return new
    end

    return function(o)
        local stock, loaded, noop = T.stock(), package.loaded, function() end
        local k = { clock = 1000 * 1000000, strict = strict }
        k.now = o.now or function() return k.clock end

        loaded.logger = { levels = { dbg = 1, info = 2, warn = 3, err = 4 }, setLevel = noop, LvDEBUG = noop, dbg = noop,
            info = noop, warn = function(...) print("warn", ...) end, err = function(...) print("err", ...) end }
        local lfs = { attributes = noop, dir = function() return noop end }
        for _, name in ipairs(lfs_names) do
            lfs[name] = lfs[name] or function() T.gap("the file system stand-in has no " .. name .. ", stock has one") end
        end
        loaded["libs/libkoreader-lfs"] = lfs
        loaded.datastorage = strict({ getDataDir = function() return "/data" end,
            getFullDataDir = function() return "/data" end, getSettingsDir = function() return "/data/settings" end,
            getPatchesDir = function() return "/data/patches" end, getHistoryDir = function() return "/data/history" end,
            getDocSettingsDir = function() return "/data/docsettings" end, getDocSettingsHashDir = function() return "/data/hashdocsettings" end,
        }, "data storage", "datastorage.lua", "DataStorage")
        loaded["ffi/utf8proc"] = strict({}, "utf8proc", "ffi/utf8proc.lua", "Utf8Proc")
        package.preload.json = function() return require("dkjson") end -- stock's json needs a C library

        -- Stock's own, with the clock, paths and child processes replaced.
        local util = require("ffi/util")
        function util.realpath(path) return path end
        function util.usleep(us) k.clock = k.clock + us end
        function util.sleep(seconds) k.clock = k.clock + seconds * 1000000 end
        for _, name in ipairs({ "runInSubProcess", "isSubProcessDone", "terminateSubProcess" }) do
            util[name] = function() T.gap("ffi/util." .. name .. ' needs real child processes: T.use("process")') end
        end
        local time = require("ui/time")
        for _, name in ipairs({ "now", "monotonic", "monotonic_coarse", "realtime", "realtime_coarse", "boottime",
                "boottime_or_monotonic", "boottime_or_monotonic_coarse", "boottime_or_realtime", "boottime_or_realtime_coarse" }) do
            time[name] = k.now
        end
        G_reader_settings = require("luasettings"):wrap(copy(o.settings or {}))
        k.settings = G_reader_settings.data
        G_defaults = require("luadefaults"):extend{ ro = dofile(stock .. "/defaults.lua"), rw = {} }

        -- A Kobo Libra Colour: capabilities stock lists for it answer by themselves.
        local kobo = "frontend/device/kobo/device.lua"
        local function yes() return true end
        local powerd = strict({}, "power device", "frontend/device/kobo/powerd.lua", "KoboPowerD",
            "frontend/device/generic/powerd.lua", "BasePowerD")
        k.device = strict({ model = "Kobo_monza", display_dpi = 300, _UIManagerReady = noop,
            powerd = powerd, getPowerDevice = function() return powerd end,
            hasColorScreen = function() return o.color ~= false end,
            hasKaleidoWfm = function() return o.color ~= false end, canHWDither = yes, hasNaturalLightMixer = yes, isAlwaysFullscreen = yes,
            input = strict({ disable_double_tap = true, group = { Back = { "Back" }, PgFwd = { "RPgFwd", "LPgFwd" },
                PgBack = { "RPgBack", "LPgBack" } } }, "input", "frontend/device/input.lua", "Input"),
        }, "device", kobo, "Kobo KoboMonza", "frontend/device/generic/device.lua", "Device", { hasBGRFrameBuffer = kobo .. ":708" })
        loaded.device = k.device

        screen(k, o)
        k.ui = T.use("ui")(k, o)
        return k
    end
end
