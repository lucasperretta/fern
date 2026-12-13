-- Bug hunt reproduction (fern-ui a-1): Storyteller Home saves an empty
-- `storyteller_sync` table, which hides the Storyteller Sync plugin's defaults.
--
-- Usage: luajit tests/bug-hunt/fern-ui-storyteller-sync-defaults.lua <repo root> <stock KOReader tree>
--
-- Uses the stock v2026.07.1 LuaSettings (frontend/luasettings.lua) as G_reader_settings,
-- with the key absent (a fresh install, or nobody has opened a book yet). Home.new is
-- what the Home grid's refreshPath hook calls first (2-clean-library-grid.lua:292).
-- Expected: Home leaves the key absent, so the plugin's own
-- readSetting("storyteller_sync", self.default_settings) (main.lua:61 at ef852ec)
-- installs its defaults. Before the fix the key held {} and the plugin's defaults
-- (sync_forward, pages_before_update) never applied. Also checks the one-time repair.
-- run-host: {repo} {stock}
local root, stock = assert(arg[1], "repo root"), assert(arg[2], "stock KOReader tree")
local loaded = package.loaded

-- Stock LuaSettings with inert dependencies (no file is opened or written).
loaded["dump"] = dofile(stock .. "/frontend/dump.lua")
loaded["libs/libkoreader-lfs"] = { attributes = function() end }
loaded["logger"] = { warn = function() end, info = function() end, dbg = function() end }
loaded["util"] = { fixUtf8 = function(value) return value end }
local LuaSettings = dofile(stock .. "/frontend/luasettings.lua")
G_reader_settings = LuaSettings:wrap({})
assert(not G_reader_settings:has("storyteller_sync"), "fixture starts without the key")

-- Home's other dependencies, as tests/storyteller-home.lua stubs them.
loaded["ffi/utf8proc"] = { lowercase = string.lower }
loaded["ui/widget/buttondialog"] = { new = function(_, data) return data end }
loaded["ui/widget/infomessage"] = loaded["ui/widget/buttondialog"]
loaded["datastorage"] = { getDataDir = function() return "/nonexistent-fern-test" end }
loaded["docsettings"] = { hasSidecarFile = function() return false end }
loaded["ffi/util"], loaded["ui/network/manager"], loaded["json"] = {}, {}, {}
loaded["ui/uimanager"] = { show = function() end, close = function() end }
loaded["ffi/sha2"] = {}
loaded["ui/network/networklistener"] = {}
loaded["gettext"] = function(text) return text end
local directory = root .. "/patches/storyteller-home"
local Model = dofile(directory .. "/StorytellerHomeModel.lua")
local env = setmetatable({
    dofile = function(path)
        if path:match("HomeModel.lua$") then return Model end
        return {}
    end,
}, { __index = _G })
local Home = setfenv(assert(loadfile(directory .. "/StorytellerHome.lua")), env)(directory)

-- The Home grid opens before any book (Fern starts at Home).
Home.new({ path = "/Books", path_items = {}, refreshPath = function() end },
    function() return true end, function() end)

-- What the Storyteller Sync plugin does on its first book open (main.lua:51-61, pinned ef852ec).
local plugin_defaults = { auto_sync = false, pages_before_update = 5, sync_forward = 1, sync_backward = 3 }
local plugin_settings = G_reader_settings:readSetting("storyteller_sync", plugin_defaults)

local failures = 0
local function check(condition, message)
    print((condition and "OK:   " or "FAIL: ") .. message)
    if not condition then failures = failures + 1 end
end
check(plugin_settings == plugin_defaults,
    "the plugin's first readSetting gets its own defaults (got " .. loaded.dump(plugin_settings) .. ")")
check(plugin_settings.sync_forward == 1, "sync_forward defaults to PROMPT (1), got " .. tostring(plugin_settings.sync_forward))
check(plugin_settings.pages_before_update == 5,
    "pages_before_update defaults to 5, got " .. tostring(plugin_settings.pages_before_update))

-- Repair: an install where an earlier Home build saved the empty table and the user then
-- signed in. Home fills in only the missing defaults and keeps the login. Not auto_sync:
-- the plugin works it out from the user's choice (R80); on upgrade it keeps only a stored
-- true as that choice, and a stored false or none gets the default (on once signed in).
local function opened(stored)
    G_reader_settings = LuaSettings:wrap({ storyteller_sync = stored })
    -- The repair runs first; the signed-in catalog setup after it needs stubs this test lacks.
    pcall(Home.new, { path = "/Books", path_items = {}, refreshPath = function() end },
        function() return true end, function() end)
    return G_reader_settings:readSetting("storyteller_sync")
end
local repaired = opened({ server_url = "https://fixture.invalid", auth_token = "token" })
check(repaired.sync_forward == 1 and repaired.sync_backward == 3 and repaired.pages_before_update == 5
        and repaired.auto_sync == nil,
    "repair: the three defaults are filled in, auto_sync left absent (got " .. loaded.dump(repaired) .. ")")
check(repaired.server_url == "https://fixture.invalid" and repaired.auth_token == "token",
    "repair: the login fields stay")

-- A table the plugin made is left exactly as it is, including a disabled page count.
local own = opened({ server_url = "https://fixture.invalid", auth_token = "token", auto_sync = true,
    sync_forward = 2, sync_backward = 3 })
check(own.pages_before_update == nil and own.auto_sync == true and own.sync_forward == 2,
    "the plugin's own table is not changed (got " .. loaded.dump(own) .. ")")
os.exit(failures == 0 and 0 or 1)
