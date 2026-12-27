-- run-host:
-- covers: patches/*.lua settings/filemanager_menu_order.lua settings/reader_menu_order.lua
-- tier: everyday
-- KOReader's menu is built in a quiet moment on Home and in a book, ahead of the panel's first opening. It is the
-- menu that opening would build, and the opening makes the same screen updates. Nothing waits after the host closes
-- or while the Kobo sleeps. The menus come from stock's own FileManagerMenu and ReaderMenu.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local env = T.use("panel")
local H, k, UI = env.hosts(), env.k, env.UI
local check, eq = T.check, T.eq
env.inert("apps/filemanager/filemanagerbookinfo", "ui/language", "ui/network/manager", "ui/otamanager", "ui/screensaver",
    "ui/widget/textviewer", "userpatch")
local BookList = require("ui/widget/booklist")
function BookList.getBookStatusString(status) return status end
rawset(k.device, "setDateTime", function() end)
rawset(k.device.powerd, "hasHallSensor", function() return true end)
rawset(UI, "getRefreshRate", function() return 0, 0 end)
rawset(k.screen, "fb_bpp", 32)
-- Stock reads its pages of menu items from the folder KOReader runs in.
local dofile_here = dofile
function _G.dofile(path) return dofile_here(path:match("^frontend/") and T.stock() .. "/" .. path or path) end

local builds, broken = 0, false
for _, Menu in ipairs{ H.FileManagerMenu, H.ReaderMenu } do
    local build = Menu.setUpdateItemTable
    function Menu:setUpdateItemTable(...)
        builds = builds + 1
        local tree = build(self, ...)
        if broken then error("broken on purpose") end
        return tree
    end
end
T.patch("2-kobo-menu-panel")

local QUIET = 5
local function touch() UI.event_hook:execute("InputEvent") end
local function tasks() return #UI._task_queue end
local function plugin(id)
    return { addToMainMenu = function(_, items) items[id] = { text = id, callback = function() end } end }
end

local kind
local function newHost(...)
    local home = kind == "home"
    local host = home and H.home_window() or H.reader(kind)
    if home then
        H.FileManager.instance = host
        host.file_chooser.collates = {}
    else
        H.ReaderUI.instance = host
        host.view = { inverse_reading_order = false, getOverlapStyles = function() return {} end }
        host.menu.view = host.view
    end
    host.menu.tab_item_table = nil
    for _, id in ipairs{ "first_plugin", ... } do host.menu:registerToMainMenu(plugin(id)) end
    builds = 0
    k.clock = k.clock + 60 * 1000000 -- a slow book
    k.ui.tick() -- the host is on screen
    eq(builds, 0, kind .. ": loading does not count as a quiet moment")
    return host
end
local function open(host)
    env.gesture(host, "swipe", 632, kind == "home" and 20 or 1650, kind == "home" and "south" or "north")
    return host._kobo_panel
end

-- Everything a menu shows and holds, in its order, with the values its rows have now.
local function written(tree)
    local lines = {}
    local function write(item, depth)
        local keys = {}
        for key in pairs(item) do
            if type(key) ~= "number" and key ~= "idx" then keys[#keys + 1] = tostring(key) end -- idx: set by the panel
        end
        table.sort(keys)
        for _, key in ipairs(keys) do
            local value = item[key]
            if type(value) == "function" then
                value = "function"
                if key == "text_func" or key == "checked_func" or key == "enabled_func" then
                    local ok, now = pcall(item[key])
                    value = ok and tostring(now) or "error"
                end
            elseif type(value) == "table" then value = "table" end
            lines[#lines + 1] = ("%s%s=%s"):format((" "):rep(depth), key, tostring(value))
        end
        if type(item.sub_item_table) == "table" then write(item.sub_item_table, depth + 1) end
        for _, child in ipairs(item) do if type(child) == "table" then write(child, depth + 1) end end
    end
    write(tree, 0)
    return table.concat(lines, "\n")
end
local function asked() -- the screen updates asked for
    local updates = {}
    for i, update in ipairs(UI.dirty) do
        local r = update.region
        updates[i] = table.concat({ tostring(update.mode), r and table.concat({ r.x, r.y, r.w, r.h }, ",") or "-",
            tostring(update.dither) }, " ")
    end
    return table.concat(updates, "; ")
end
-- The menu that a first opening builds, and the screen updates that opening asks for.
local function opened(...)
    local host = newHost(...)
    UI.dirty = {}
    check(open(host), kind .. ": the panel opens")
    eq(builds, 1, kind .. ": an opening before the quiet moment builds the menu itself")
    return written(host.menu.tab_item_table), asked(), host
end

for _, name in ipairs{ "home", "cre", "kopt" } do
    kind = name
    local function says(text) return kind .. ": " .. text end
    local usual, usual_updates, plain = opened()
    check(#usual > 5000, says("stock's menu is there"))
    eq(tasks(), 0, says("an opening that came first leaves no task"))
    k.ui.advance(60)
    eq(builds, 1, says("and no second build"))
    plain:onClose()

    -- ── When ──
    local host = newHost()
    k.ui.advance(QUIET - 0.1)
    eq(builds, 0, says("nothing is built before the wait is over"))
    touch()
    k.ui.advance(QUIET - 0.1)
    eq(builds, 0, says("a touch starts the wait again"))
    eq(tasks(), 1, says("a series of touches has one task"))
    UI.dirty = {}
    k.ui.advance(0.2)
    eq(builds, 1, says("the menu is built in the quiet moment"))
    eq(#UI.dirty, 0, says("without a screen update"))
    touch()
    eq(tasks(), 0, says("the build leaves no task, nor does a later touch"))
    -- ── The same menu ──
    local ahead = host.menu.tab_item_table
    eq(written(ahead), usual, says("it is the menu of a first opening"))
    -- Its rows read their settings when they are shown.
    k.settings.auto_save_settings_interval_minutes = 44
    k.settings.avoid_flashing_ui = true
    local changed = opened()
    check(changed ~= usual, says("the menu shows these settings"))
    eq(written(ahead), changed, says("a setting changed after the build shows"))
    k.settings.auto_save_settings_interval_minutes, k.settings.avoid_flashing_ui = 15, nil

    host = newHost()
    k.ui.advance(QUIET)
    ahead = host.menu.tab_item_table
    UI.dirty = {}
    check(open(host), says("the panel opens on the menu built ahead"))
    eq(builds, 1, says("and builds none"))
    check(rawequal(host.menu.tab_item_table, ahead), says("and keeps it"))
    eq(asked(), usual_updates, says("with the usual screen updates"))
    -- In use, it stays for as long as its host, as it always did.
    host.menu:registerToMainMenu(plugin("very_late_plugin"))
    check(rawequal(host.menu.tab_item_table, ahead), says("a menu in use is not built again"))
    host:onClose()

    host = newHost()
    host.menu:setUpdateItemTable() -- a popup of the status bar needed it
    ahead = host.menu.tab_item_table
    k.ui.advance(QUIET)
    eq(builds, 1, says("a menu that is there is not built again"))
    check(rawequal(host.menu.tab_item_table, ahead), says("and stays"))
    host:onClose()

    -- ── What it was built from changes ──
    local usual_two, _, two = opened("late_plugin")
    two:onClose()
    host = newHost()
    k.ui.advance(QUIET)
    host.menu:registerToMainMenu(plugin("late_plugin"))
    check(open(host), says("the panel opens after a late plugin"))
    eq(written(host.menu.tab_item_table), usual_two, says("a plugin that registers after the build has its row"))
    host:onClose()
    host = newHost()
    k.ui.advance(QUIET)
    host.menu:registerToMainMenu(plugin("late_plugin"))
    k.ui.advance(QUIET)
    eq(builds, 2, says("another quiet moment builds the menu with it"))
    eq(written(host.menu.tab_item_table), usual_two, says("and it is the same menu"))
    host.menu:onSetDimensions(k.screen:getSize())
    eq(host.menu.tab_item_table, nil, says("a rotation throws an unused menu away"))
    check(open(host), says("the panel opens after a rotation"))
    eq(written(host.menu.tab_item_table), usual_two, says("with the menu of a first opening"))
    host:onClose()

    -- ── Not now ──
    host = newHost()
    local playing = { isPlaying = function() return true end }
    local downloads
    package.loaded.storyteller_home_working = function() return downloads end
    for what, state in pairs{
        ["narration plays"] = { audiobook = { media_sync = playing } },
        ["an audiobook plays"] = { audiobook = { media_engine = playing } },
        ["text-to-speech plays"] = { audiobook = { sync_controller = playing } },
        ["narration is about to start"] = { audiobook = { isNarrationStartPending = function() return true end } },
        ["a sync runs"] = { storytellersync = { engine = { is_syncing = true } } },
        ["the book is laid out again"] = { rolling = { _stepRerenderingAutomation = function() end } },
        ["a book downloads"] = { downloads = true },
        ["the player can't tell"] = { audiobook = { media_sync = { isPlaying = function() error("no player") end } } },
    } do
        host.audiobook, host.storytellersync, host.rolling = state.audiobook, state.storytellersync, state.rolling
        downloads = state.downloads
        touch()
        k.ui.advance(QUIET * 3)
        eq(builds, 0, says("nothing is built while " .. what))
        eq(tasks(), 0, says("and nothing waits while " .. what))
    end
    host.audiobook, host.storytellersync, host.rolling, downloads = nil, nil, nil, nil
    k.settings.kobo_menu_panel_off = true
    touch()
    k.ui.advance(QUIET)
    eq(builds, 0, says("nothing is built for a panel that is off"))
    k.settings.kobo_menu_panel_off = nil
    -- ── Sleep ──
    touch()
    host.menu:handleEvent(env.Event:new("Suspend"))
    eq(tasks(), 0, says("no task goes to sleep"))
    k.device.screen_saver_mode = true
    touch()
    eq(tasks(), 0, says("no touch starts one during sleep"))
    k.device.screen_saver_mode = false
    touch()
    k.device.screen_saver_mode = true
    k.ui.advance(QUIET)
    eq(builds, 0, says("nothing is built under the Sleep screen"))
    k.device.screen_saver_mode = false
    touch()
    k.ui.advance(QUIET)
    eq(builds, 1, says("the first quiet moment after wake builds it"))
    -- ── Closing ──
    host = newHost()
    touch()
    check(tasks() > 0, says("a task waits"))
    host:onClose()
    eq(tasks(), 0, says("closing drops it"))
    touch()
    eq(tasks(), 0, says("and no touch brings it back"))

    -- ── A build that fails ──
    host = newHost()
    broken = true
    k.ui.advance(QUIET)
    broken = false
    eq(builds, 1, says("a build fails"))
    eq(host.menu.tab_item_table, nil, says("and leaves no menu"))
    k.ui.advance(60)
    eq(builds, 1, says("nor is it tried again"))
    check(open(host), says("the panel opens after it"))
    eq(written(host.menu.tab_item_table), usual, says("with the menu of a first opening"))
    host:onClose()
end
T.finish()
