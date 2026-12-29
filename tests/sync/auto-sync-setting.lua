-- run-host:
-- covers: patches/storyteller-auto-sync-default.patch patches/storyteller-book-sync.patch
-- covers: patches/storyteller-keep-kobo-responsive-v2.patch patches/storyteller-session-fixes.patch
-- covers: patches/storyteller-suspend-sync.patch patches/storyteller-sign-in-landscape.patch
-- covers: patches/storyteller-home-sync.patch
-- covers: patches/storyteller-continuous-sync.patch
-- tier: everyday
-- "Automatically sync" is on by default once Storyteller is signed in, and stays off only when the user switches it
-- off. On upgrade only a stored auto_sync = true is kept, as the user's choice; a stored false (upstream saved it
-- with its defaults) and a missing key get the new default. What runs with both switches on is in together.lua.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader()
local check, eq = T.check, T.eq
local function noop() end

local widgets = T.use("widgets")
widgets.plain("ui/widget/infomessage", "ui/widget/inputdialog")
local part = widgets.class{ getSize = function() return { w = 400, h = 100 } end } -- the sign-in asks how tall its dialog is
T.module("ui/widget/buttondialog", widgets.class{ title_group = part, buttontable = part })
T.module("ui/widget/qrwidget", widgets.class{ getSize = function() return { w = 400, h = 400 } end })
T.module("ui/network/manager", { willRerunWhenOnline = function() return false end })
k.device.setIgnoreInput = noop
local poll_result
T.module("StorytellerApi", {
    startDeviceAuth = function() return true, { user_code = "CODE", device_code = "device", interval = 1 } end,
    pollDeviceToken = function() return true, poll_result end,
})
T.module("LocatorHelper", {})
T.module("StorytellerBookLink", {})
local boundary = false -- "Sync on open and close"
T.module("StorytellerBookSync", { new = function() return { active = boundary, cancelKeepKobo = noop } end })
T.module("StorytellerSuspendSync", { new = function() return { abandon = noop } end })
T.module("StorytellerSyncEngine", { new = function() return { init = noop } end })
T.use("storyteller")({ "main.lua", "StorytellerAuth.lua" })
local StorytellerSync, StorytellerAuth = require("main"), require("StorytellerAuth")

-- Upstream stores its default table itself on a new install, so each new install here gets a fresh one.
local pristine = {}
for key, value in pairs(StorytellerSync.default_settings) do pristine[key] = value end
local function newInstall()
    local defaults = {}
    for key, value in pairs(pristine) do defaults[key] = value end
    StorytellerSync.default_settings = defaults
    k.settings.storyteller_sync = nil
end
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
    k.ui.reset()
    poll_result = { access_token = "token" }
    StorytellerAuth.startLogin(plugin, nil)
    eq(#k.ui.manager._task_queue, 1, "the login poll is scheduled")
    k.ui.advance(1)
end

-- A new install: off while signed out, on at once after sign-in.
local plugin = open()
k.settings.storyteller_sync.server_url = "https://storyteller.invalid"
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
k.settings.storyteller_sync.server_url = "https://storyteller.invalid"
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
    k.settings.storyteller_sync = settings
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
k.settings.storyteller_sync = { server_url = "https://storyteller.invalid", auth_token = "token" }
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
T.finish()
