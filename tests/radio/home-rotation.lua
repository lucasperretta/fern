-- run-host:
-- covers: patches/koreader-v2026.07.1-home-rotation.patch
-- scans: patches/koreader-v2026.07.1-*.patch
-- tier: everyday
-- Fern opens in the rotation Kobo Home had: the screen is set before the first view, and that view, Home or a book,
-- keeps it, once. The next view, and a Fern that was not opened from Kobo Home, follow KOReader's own settings.
-- How the rotation reaches Fern is in tests/radio/launcher.py and tests/radio/kobo-home.py.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local eq = T.eq
local built = T.use("build")("koreader", { "frontend/device/generic/device.lua",
    "frontend/apps/filemanager/filemanager.lua", "frontend/apps/reader/modules/readerview.lua" })

-- The part of a built file from one line up to another, as a function of the names it uses.
local function part(file, first, last, names, before, after)
    local handle = assert(io.open(built .. "/" .. file))
    local text = handle:read("*a")
    handle:close()
    local from = assert(text:find(first, 1, true), "no " .. first)
    assert(not text:find(first, from + 1, true), first .. " is there twice")
    local to = assert(text:find(last, from, true), "no " .. last)
    local chunk = assert(loadstring((before or "") .. text:sub(from, to - 1) .. (after or ""), "@" .. file))
    return setfenv(chunk, setmetatable(names, { __index = _G }))
end

local mode, home_rotation, settings
local Screen = { DEVICE_ROTATED_UPRIGHT = 0, getRotationMode = function() return mode end,
    setRotationMode = function(_, value) mode = value end }
local names = {
    Screen = Screen, G_defaults = { readSetting = function() end }, logger = { info = function() end },
    os = setmetatable({ getenv = function(key) eq(key, "FERN_HOME_ROTATION", "the variable the launcher sets"); return home_rotation end },
        { __index = os }),
    G_reader_settings = {
        readSetting = function(_, key) return settings[key] end,
        isTrue = function(_, key) return settings[key] == true end,
        nilOrFalse = function(_, key) return not settings[key] end,
    },
}
-- Device:init() is one long function: only its rotation step runs here.
local start = part("frontend/device/generic/device.lua", "    -- Ensure the proper rotation on startup.", "    -- Dithering", names,
    "local self = ... ")
names.FileManager, names.ReaderView = {}, {}
part("frontend/apps/filemanager/filemanager.lua", "function FileManager:setRotationMode()", "function FileManager:initGesListener()", names)()
part("frontend/apps/reader/modules/readerview.lua", "function ReaderView:onReadSettings(config)", "    self.page_scroll =", names,
    nil, "\nend")()

local function launch(kobo)
    Screen.fern_home_rotation_pending, mode = nil, 0
    start({ screen = Screen, isKobo = function() return kobo ~= false end })
end
local function view(which, saved)
    if which == "Home" then return names.FileManager:setRotationMode() end
    local paging = which == "PDF"
    names.ReaderView.onReadSettings({
        ui = { paging = paging }, document = { setTileCacheValidity = function() end }, resetLayout = function() end,
        onSetRotationMode = function(_, value) Screen:setRotationMode(value) end,
    }, {
        readSetting = function(_, key) if key == (paging and "kopt_rotation_mode" or "copt_rotation_mode") then return saved end end,
        has = function() return false end,
    })
end

for target = 0, 3 do
    local closed, saved = (target + 2) % 4, (target + 1) % 4
    for _, which in ipairs({ "Home", "EPUB", "PDF" }) do
        for _, locked in ipairs({ false, true }) do
            local case = (", rotation %d, %s"):format(target, locked and "locked" or "not locked")
            home_rotation = tostring(target)
            settings = { closed_rotation_mode = closed, fm_rotation_mode = saved, lock_rotation = locked }
            launch()
            eq(mode, target, "device startup must use Kobo Home rotation" .. case)
            view(which, saved)
            eq(mode, target, which .. " must keep the launch rotation" .. case)
            view(which, saved)
            eq(mode, locked and target or saved, which .. " must consume the launch rotation" .. case)
        end
    end
end
for _, invalid in ipairs({ false, "", "4", "2.0", " 2", "@fern_home_rotation@" }) do
    home_rotation, settings = invalid, { closed_rotation_mode = 2 }
    launch()
    eq(mode, 2, "an ordinary launch uses the closed rotation: " .. tostring(invalid))
    view("Home")
    eq(mode, 0, "ordinary Home uses the default when no setting exists: " .. tostring(invalid))
end
home_rotation, settings = "3", { closed_rotation_mode = 2 }
launch(false)
eq(mode, 2, "only on a Kobo")
T.finish()
