-- "Automatically sync" is on by default once Storyteller is signed in, and stays
-- off only when the user switches it off (storyteller-auto-sync-default.patch).
-- On upgrade only a stored auto_sync = true is kept, as the user's choice; a
-- stored false (upstream saved it with its defaults) and a missing key get the
-- new default. What runs with both toggles on is in
-- storyteller-sync-together.lua.
-- Usage: luajit storyteller-auto-sync.lua <plugin dir>
-- The plugin dir holds main.lua and StorytellerAuth.lua built from the pinned
-- Storyteller Sync source and the five Storyteller Sync patches, in order. Every
-- other module is a stub: no widget, network or device is used.
local plugin_dir = assert(arg[1], "usage: luajit storyteller-auto-sync.lua <plugin dir>")
package.path = plugin_dir .. "/?.lua;" .. package.path

local failures, checks = 0, 0
local function check(ok, message)
    checks = checks + 1
    if not ok then
        failures = failures + 1
        print("FAIL " .. tostring(message))
    end
end

local loaded = package.loaded
local function noop() end
local function widget()
    local class = {}
    function class:new(o)
        o = o or {}
        o.getSize = o.getSize or function() return { w = 1, h = 1 } end
        return o
    end
    return class
end
-- Anything the two files require that isn't set below is an empty widget class.
table.insert(package.loaders, 3, function(name)
    return function() return widget() end
end)

local scheduled = {}
loaded["ui/uimanager"] = {
    show = noop, close = noop, unschedule = noop, nextTick = noop,
    scheduleIn = function(_, _, task) scheduled[#scheduled + 1] = task end,
}
loaded["ui/network/manager"] = { willRerunWhenOnline = function() return false end }
loaded["device"] = { setIgnoreInput = noop, screen = { getWidth = function() return 100 end,
    getHeight = function() return 100 end } }
loaded["ui/font"] = { getFace = noop }
loaded["ui/size"] = { padding = { fullscreen = 1, large = 1 } }
loaded["logger"] = { dbg = noop, info = noop, warn = noop }
loaded["gettext"] = function(text) return text end
loaded["ffi/util"] = { template = function(text) return text end }
local WidgetContainer = {}
function WidgetContainer:extend(o) return setmetatable(o, { __index = self }) end
loaded["ui/widget/container/widgetcontainer"] = WidgetContainer
local poll_result
loaded["StorytellerApi"] = {
    startDeviceAuth = function() return true, { user_code = "CODE", device_code = "device", interval = 1 } end,
    pollDeviceToken = function() return true, poll_result end,
}
loaded["LocatorHelper"], loaded["StorytellerBookLink"] = {}, {}
local boundary = false -- "Sync on open and close"
loaded["StorytellerBookSync"] = { new = function()
    return { active = boundary, cancelKeepKobo = noop }
end }
loaded["StorytellerSuspendSync"] = { new = function() return { abandon = noop } end }
loaded["StorytellerSyncEngine"] = { new = function() return { init = noop } end }

local stored = {}
G_reader_settings = {
    readSetting = function(_, key, default)
        if stored[key] == nil and default ~= nil then stored[key] = default end
        return stored[key]
    end,
}

local StorytellerSync = require("main")
-- Upstream stores its default table itself on a new install; give each new install a fresh one.
local pristine = {}
for key, value in pairs(StorytellerSync.default_settings) do pristine[key] = value end
local function newInstall()
    local defaults = {}
    for key, value in pairs(pristine) do defaults[key] = value end
    StorytellerSync.default_settings = defaults
    stored = {}
end
local StorytellerAuth = require("StorytellerAuth")

local function open()
    local plugin = setmetatable({ ui = { menu = { registerToMainMenu = noop } } }, { __index = StorytellerSync })
    plugin:init()
    return plugin
end
local function row(plugin)
    for _, item in ipairs(plugin:getSubMenuItems()) do
        if item.text == "Automatically sync" then return item end
    end
    error("no Automatically sync row")
end
local function signIn(plugin)
    scheduled, poll_result = {}, { access_token = "token" }
    StorytellerAuth.startLogin(plugin, nil)
    assert(#scheduled == 1, "the login poll is scheduled")
    scheduled[1]()
end

-- A new install: off while signed out, on at once after sign-in.
local plugin = open()
stored.storyteller_sync.server_url = "https://storyteller.invalid"
check(plugin.settings.auto_sync == false, "signed out: no automatic sync")
check(row(plugin).checked_func() == true, "the row shows the default (on)")
signIn(plugin)
check(plugin.settings.auth_token == "token", "signed in")
check(plugin.settings.auto_sync == true, "on by default right after sign-in")
check(plugin.onPageUpdate == plugin._onPageUpdate and plugin.onResume == plugin._onResume,
    "the automatic handlers are registered after sign-in")
check(plugin.settings.auto_sync_choice == nil, "no choice is stored for the default")
-- The next book reads the same table.
check(open().settings.auto_sync == true, "on when the next book opens")

-- The new install's later books: the derived value stored while signed out is no choice.
newInstall()
plugin = open()
check(plugin.settings.auto_sync == false and plugin.settings.auto_sync_choice == nil, "new install, signed out")
stored.storyteller_sync.server_url = "https://storyteller.invalid"
plugin = open()
signIn(plugin)
check(open().settings.auto_sync == true and plugin.settings.auto_sync_choice == nil,
    "the stored signed-out value is not read as a choice later")

-- Upgrades: upstream stored auto_sync = false with its defaults on the first book open, so a
-- stored false is no choice and gets the new default; a stored true stays on; a missing key is the default.
local function upgraded(fields)
    local settings = { server_url = "https://storyteller.invalid", auth_token = "token",
        pages_before_update = 5, sync_forward = 1, sync_backward = 3 }
    for key, value in pairs(fields) do settings[key] = value end
    stored = { storyteller_sync = settings }
    return open()
end
plugin = upgraded({ auto_sync = false })
check(plugin.settings.auto_sync == true and plugin.settings.auto_sync_choice == nil,
    "an upgraded stored off (upstream's saved default) gets the new default")
check(row(plugin).checked_func() == true, "an upgraded stored off shows on")
check(open().settings.auto_sync == true, "and stays on in the next book")
plugin = upgraded({ auto_sync = true })
check(plugin.settings.auto_sync == true and plugin.settings.auto_sync_choice == true, "an upgraded stored on stays on")
plugin = upgraded({})
check(plugin.settings.auto_sync == true and plugin.settings.auto_sync_choice == nil,
    "an upgraded table without the key gets the new default")
plugin = upgraded({ auto_sync = false, auto_sync_choice = true })
check(plugin.settings.auto_sync == true, "a choice pinned on wins over the stored off")
plugin = upgraded({ auto_sync = false })
check(plugin.settings.auto_sync_migrated == true, "the upgrade is read once")
row(plugin).callback()
check(plugin.settings.auto_sync_choice == false and open().settings.auto_sync == false, "switched off after the upgrade")
row(plugin).callback()
check(plugin.settings.auto_sync_choice == true and open().settings.auto_sync == true, "switched back on")

-- The user's switch: off stays off across books, sign-out and sign-in.
row(plugin).callback()
check(plugin.settings.auto_sync_choice == false and plugin.settings.auto_sync == false, "switched off")
check(row(plugin).checked_func() == false, "the row shows off")
check(plugin.onPageUpdate == nil and plugin.onResume == nil, "the automatic handlers are removed")
plugin = open()
check(plugin.settings.auto_sync == false, "an explicit off stays off in the next book")
StorytellerAuth.logout(plugin, nil)
check(plugin.settings.auto_sync == false and plugin.settings.auto_sync_choice == false, "off after sign-out")
signIn(plugin)
check(plugin.settings.auto_sync == false, "an explicit off stays off after signing in again")
row(plugin).callback()
check(plugin.settings.auto_sync_choice == true and plugin.settings.auto_sync == true, "switched back on")
check(open().settings.auto_sync == true, "an explicit on stays on")

-- Sign-out turns automatic sync off; the default comes back with the next sign-in.
stored = { storyteller_sync = { server_url = "https://storyteller.invalid", auth_token = "token" } }
plugin = open()
StorytellerAuth.logout(plugin, nil)
check(plugin.settings.auto_sync == false and plugin.settings.auto_sync_choice == nil, "sign-out stores no choice")
check(open().settings.auto_sync == false, "signed out: still off in the next book")
signIn(plugin)
check(plugin.settings.auto_sync == true, "on again after signing in")

-- With "Sync on open and close" on too, both are on and the row can be used:
-- automatic sync runs through the open/close check's own handlers.
boundary = true
plugin = open()
plugin:registerEvents()
check(plugin.settings.auto_sync == true, "stored on")
check(row(plugin).enabled_func == nil, "the row is not greyed out while Sync on open and close is on")
check(plugin.onPageUpdate == plugin._onBookPageUpdate and plugin.onResume == plugin._onBookResume,
    "both on: page turns and wakes go to the open/close check's session")
row(plugin).callback()
check(plugin.onPageUpdate == nil and plugin.onResume == plugin._onBookResume, "switched off: open/close alone")

if failures > 0 then
    print(string.format("%d of %d checks failed", failures, checks))
    os.exit(1)
end
print(string.format("Storyteller automatic sync default: %d checks passed (on after sign-in, upgrade "
    .. "keeps only a stored on as the choice, a stored off or missing key gets the default, explicit off kept, "
    .. "sign-out, usable with open/close)", checks))
