-- run-host:
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerHomeModel.lua
-- covers: patches/storyteller-auto-sync-default.patch patches/storyteller-book-sync.patch
-- covers: patches/storyteller-keep-kobo-responsive-v2.patch patches/storyteller-session-fixes.patch
-- covers: patches/storyteller-suspend-sync.patch patches/storyteller-sign-in-landscape.patch
-- covers: patches/storyteller-home-sync.patch
-- covers: patches/storyteller-continuous-sync.patch
-- tier: everyday
-- What Storyteller Home does with the account that Storyteller Sync signs in:
--   * the plugin's settings table stays the plugin's: Home never stores an empty one, which would hide the plugin's
--     defaults, and completes one that an earlier build of Home left without them;
--   * a new sign-in gives a new token, and with it a new name for a book's partial download: the hidden partial of
--     the earlier sign-in goes, so it cannot fill the Kobo. The same sign-in goes on from its checkpoint.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader()
local check, eq = T.check, T.eq
local MiB = 1024 * 1024

T.use("widgets").plain("ui/widget/infomessage", "ui/widget/buttondialog")
T.module("docsettings", { hasSidecarFile = function() return false end })
T.module("ui/network/manager", { isConnected = function() return true end })
T.module("ui/network/networklistener", {})
T.module("pluginloader", { getPluginInstance = function() end }) -- nothing is playing
T.use("registry")
T.module("apps/filemanager/filemanagerutil", { getHomeFolder = function() return "/Books" end })
require("ffi/utf8proc").lowercase = string.lower

-- The book folder in memory: path -> size, on a card with room for 140 MiB.
local disk, capacity = {}, 140 * MiB
local lfs, util, FFIUtil = require("libs/libkoreader-lfs"), require("util"), require("ffi/util")
function lfs.attributes(path, field)
    local size = disk[path]
    if not size then return nil end
    local found = { mode = "file", size = size }
    if field then return found[field] end
    return found
end
function lfs.dir(folder)
    local names, i = {}, 0
    for path in pairs(disk) do
        local parent, name = path:match("^(.*)/([^/]+)$")
        if parent == folder then names[#names + 1] = name end
    end
    return function() i = i + 1; return names[i] end
end
function util.makePath() return true end
function FFIUtil.df()
    local used = 0
    for _, size in pairs(disk) do used = used + size end
    return capacity, capacity - used
end
function FFIUtil.runInSubProcess() return 4242 end -- the worker is there and does nothing
function FFIUtil.isSubProcessDone() return true end

-- The real controller and catalog model; the network and search modules are not used here.
local directory = T.repo .. "/patches/storyteller-home"
local env = setmetatable({
    os = setmetatable({ tmpname = function() return "/fixture-tmp/job" end, remove = function(path) disk[path] = nil end }, { __index = os }),
    io = setmetatable({ open = function() return nil end }, { __index = io }),
    dofile = function(path)
        if path:match("HomeModel%.lua$") then return dofile(path) end
        return { canResume = function(partial) return disk[partial] and disk[partial .. ".resume"] and true or false end }
    end,
}, { __index = _G })
local Home = setfenv(assert(loadfile(directory .. "/StorytellerHome.lua")), env)(directory)
local function openHome()
    return Home.new({ path = "/Books", path_items = {}, ui = {}, refreshPath = function() end },
        function() return true end, function() end)
end

-- ── The plugin's settings ───────────────────────────────────────────────
for _, name in ipairs({ "LocatorHelper", "StorytellerAuth", "StorytellerBookLink", "StorytellerBookSync",
        "StorytellerSuspendSync", "StorytellerSyncEngine" }) do T.module(name, {}) end
T.use("widgets").plain("ui/widget/inputdialog")
local defaults = dofile(T.use("storyteller")({ "main.lua" }) .. "/main.lua").default_settings

check(not G_reader_settings:has("storyteller_sync"), "a new install has no settings for the plugin")
openHome() -- Fern starts at Home, before any book
check(not G_reader_settings:has("storyteller_sync"), "Home leaves the key absent")
local plugin_settings = G_reader_settings:readSetting("storyteller_sync", defaults) -- the plugin, when a book opens
eq(plugin_settings, defaults, "the plugin's first readSetting gets its own defaults")
eq(plugin_settings.sync_forward, 1, "sync_forward defaults to PROMPT (1)")
eq(plugin_settings.pages_before_update, 5, "pages_before_update defaults to 5")

local function opened(stored)
    k.settings.storyteller_sync = stored
    openHome()
    return k.settings.storyteller_sync
end
-- An empty table from an earlier build of Home, then a sign-in. auto_sync stays absent: the plugin works it out
-- from the user's choice. The three values are written out here, so that Home and the plugin cannot both be wrong;
-- that the two agree is a check of its own.
local repaired = opened({ server_url = "https://fixture.invalid", auth_token = "token" })
for _, case in ipairs({ { "sync_forward", 1, "ask" }, { "sync_backward", 3, "never" }, { "pages_before_update", 5, "every 5 pages" } }) do
    local name, value, meaning = unpack(case)
    eq(repaired[name], value, ("repair: %s is filled in (%s)"):format(name, meaning))
    eq(defaults[name], value, "the plugin's own default for " .. name)
end
eq(repaired.auto_sync, nil, "repair: auto_sync left absent")
check(repaired.server_url == "https://fixture.invalid" and repaired.auth_token == "token", "repair: the login fields stay")
local own = opened({ server_url = "https://fixture.invalid", auth_token = "token", auto_sync = true,
    sync_forward = 2, sync_backward = 3 })
check(own.pages_before_update == nil and own.auto_sync == true and own.sync_forward == 2, "the plugin's own table is not changed")

-- ── A partial download and a new sign-in ────────────────────────────────
local book = { uuid = "00000000-0000-0000-0000-000000000001", title = "Big Readaloud", file_size = 100 * MiB }
local function signIn(token)
    k.settings.storyteller_sync = { server_url = "https://fixture.invalid", auth_token = token }
    local home = openHome()
    home.state.books = { book }
    return home
end
local function download(home)
    home:startDownload(book.uuid, home.state)
    return home.state["download:" .. book.uuid]
end
local function interrupted(partial) -- at 90 MiB, with its checkpoint, and another one half written
    disk[partial], disk[partial .. ".resume"], disk[partial .. ".resume.tmp"] = 90 * MiB, 200, 100
end

-- A new sign-in.
do
    local first = signIn("token-one")
    local old_partial = assert(download(first), "the first download started").partial
    Home.stopWorkers() -- Fern quits: a download's partial and checkpoint stay
    interrupted(old_partial)
    local second = signIn("token-two")
    check(second.state ~= first.state, "a new login is a new account state")
    local again = download(second)
    check(again ~= nil, "the download starts after a new login")
    check(not k.ui.shown("There is not enough space to download this book."), "without a word about space")
    check(again and again.partial ~= old_partial, "under a new name")
    check(not disk[old_partial], "the earlier hidden partial is reused or removed")
    check(not disk[old_partial .. ".resume"] and not disk[old_partial .. ".resume.tmp"], "and its checkpoint with it")
    Home.stopWorkers()
end

-- The same sign-in, on an empty card with files of other books: this sign-in's partial of another book stays, one of an
-- earlier sign-in goes. The name is the one Home gives this account's partial.
do
    for path in pairs(disk) do disk[path] = nil end
    local same = signIn("token-three")
    local other_book = "/Books/.storyteller-00000000-0000-0000-0000-000000000002-"
    local earlier = other_book .. "abcdef123456.part"
    other_book = other_book .. same.state.key:sub(1, 12) .. ".part"
    interrupted(other_book)
    disk[other_book] = 5 * MiB
    interrupted(earlier) -- with it the card has no room for the book
    disk["/Books/A book.epub"] = 1 * MiB
    local current = "/Books/.storyteller-" .. book.uuid .. "-" .. same.state.key:sub(1, 12) .. ".part"
    interrupted(current)
    local resumed = download(same)
    check(resumed and resumed.partial == current and disk[current] == 90 * MiB, "control: the same sign-in keeps and resumes its checkpoint")
    eq(disk[current .. ".resume"], 200, "control: the checkpoint itself stays")
    check(disk[other_book] and disk["/Books/A book.epub"], "control: other books' files stay")
    check(not disk[earlier] and not disk[earlier .. ".resume"], "an earlier sign-in's partial of another book goes too")
    Home.stopWorkers()
end
T.finish()
