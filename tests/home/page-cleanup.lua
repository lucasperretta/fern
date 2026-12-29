-- run-host:
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg
-- covers: forks/audiobook.koplugin/*.lua patches/2-clean-library-grid.lua patches/FernCurrentBook.lua
-- covers: patches/FernHardcover.lua patches/KoboTheme.lua patches/storyteller-home/*.lua
-- covers: assets/home-backgrounds/shelf-mono-ledge.png
-- covers: patches/FernRoundedCorners.lua
-- covers: patches/FernHomeColors.lua
-- tier: everyday
--[[
The memory cleanup and Home's page turns. Cover browser collects all garbage 0.2 s after every fifth page it builds;
a Home page takes longer to build, so that ran before the page was painted. On Home it now comes after the paint.
Real: stock's Cover browser, file chooser, UI manager and its loop of tasks and paints, and Audiobook Read-Along's
player over Home, without its sound. The clock is the test's own,
and building a page takes as long as the test says. A cleanup is seen as the two calls it makes.
]]
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local Event, BUILD = nil, 0.3
local k, home, chooser, manager, log, playing
local cleanups, loop, turn

local collect = collectgarbage
T.atexit(function() collectgarbage = collect end) -- luacheck: ignore

-- Home, with a cleanup just done.
local function scene()
    k = T.koreader({ ui = "stock", width = 632, height = 840, settings = { show_parent_folder = false } })
    home, manager = T.use("grid"), k.ui.manager
    for _, name in ipairs({ "socket", "socket.http", "ssl.https" }) do T.module(name, {}) end
    T.module("apps/reader/readerui", {}) -- asked for when a list closes
    T.module("ui/network/manager", { isWifiOn = function() return false end, isConnected = function() return false end })
    Event = require("ui/event")
    home.addBooks(156) -- more pages than a scene turns
    home.addBooks(156, "/library/More")
    home.link("patches")
    home.start()
    -- grid.lua turns stock's own cleanup off. Here it is on, as on the Kobo.
    T.upvalue(require("covermenu").updateItems, "NB_DRAWINGS_BETWEEN_COLLECTGARBAGE", 5)
    chooser = home.show()
    playing = false
    home.manager.instance.audiobook = { media_engine = { isPlaying = function() return playing end } }
    home.paint()
    k.ui.advance(60)
    home.paint()
    log = {}
    local calls = 0
    function collectgarbage(...) -- luacheck: ignore
        if select("#", ...) > 0 then return collect(...) end
        calls = calls + 1
        if calls % 2 == 0 then log[#log + 1] = "cleanup" end
        return 0
    end
    local group = chooser.item_group
    local paint = group.paintTo
    function group:paintTo(...) log[#log + 1] = "paint"; return paint(self, ...) end
    local FileChooser = require("ui/widget/filechooser")
    local build = FileChooser.updatePageInfo
    function FileChooser:updatePageInfo(...) k.clock = k.clock + BUILD * 1000000; return build(self, ...) end
    repeat turn(2) until cleanups() > 0
    log = {}
end
function cleanups()
    local count = 0
    for _, entry in ipairs(log) do if entry == "cleanup" then count = count + 1 end end
    return count
end
-- One pass of stock's loop: due tasks, then the paint, until nothing is due.
function loop()
    repeat manager:_checkTasks(); manager:_repaint() until not manager._task_queue_dirty
end
local function touch() manager.event_hook:execute("InputEvent") end
function turn(seconds) -- and then this long without a touch
    touch()
    chooser:onNextPage()
    loop()
    k.ui.advance(seconds or 0)
    loop()
end
local function waiting() -- tasks of Home's cleanup
    local count = 0
    for _, task in ipairs(manager._task_queue) do
        if debug.getinfo(task.action, "S").source:find("2-clean-library-grid", 1, true) then count = count + 1 end
    end
    return count
end
-- Turns until a cleanup is due, less than a second apart.
local function due()
    for _ = 1, 5 do turn(0.1) end
    T.check(cleanups() == 0 and waiting() == 1, "after five pages one cleanup waits")
end

do -- Never between a turn and its picture.
    scene()
    for page = 1, 4 do
        turn(5)
        T.eq(cleanups(), 0, "none after page " .. page)
    end
    log = {}
    turn(0.9)
    T.eq(table.concat(log, ", "), "paint", "the fifth page is painted, and nothing else yet")
    k.ui.advance(0.2)
    T.eq(table.concat(log, ", "), "paint, cleanup", "a second later the cleanup runs, once")
    k.ui.advance(60)
    T.check(cleanups() == 1 and waiting() == 0, "and then none is planned")
    for _ = 1, 4 do turn(2) end
    T.eq(cleanups(), 1, "the count starts again")
    turn(2)
    T.eq(cleanups(), 2, "as often as stock's")
end

do -- A touch, a turn, and ten turns without a pause.
    scene()
    due()
    touch()
    k.ui.advance(0.95)
    T.eq(cleanups(), 0, "a touch starts the second again")
    k.ui.advance(0.1)
    T.eq(cleanups(), 1, "which then ends in the cleanup")
    scene()
    due()
    k.ui.advance(0.8)
    turn() -- its build ends after the cleanup was due
    T.check(cleanups() == 0 and log[#log] == "paint", "a turn just before the cleanup is painted first")
    scene()
    due()
    BUILD = 1.2
    turn()
    T.check(cleanups() == 0 and log[#log] == "paint", "also when building it takes longer than the wait")
    BUILD = 0.3
    scene()
    for _ = 1, 9 do turn(0.1) end
    T.eq(cleanups(), 0, "nine quick turns wait")
    turn()
    T.check(cleanups() == 1 and log[#log] == "cleanup" and log[#log - 1] == "paint", "the tenth cleans up, after its paint")
end

do -- It waits for narration and for windows over Home.
    scene()
    playing = true
    for _ = 1, 12 do turn(2) end
    T.eq(cleanups(), 0, "none while narration plays")
    playing = false
    turn(2)
    T.eq(cleanups(), 1, "the next page after it cleans up")

    scene()
    due()
    local Window = T.use("widgets").class{ paintTo = function() end, dimen = require("ui/geometry"):new{ x = 0, y = 400, w = 632, h = 40 } }
    local window = Window:new{}
    manager:show(window)
    loop()
    k.ui.advance(5)
    T.eq(cleanups(), 0, "none under a window")
    manager:close(window)
    loop()
    k.ui.advance(2)
    T.eq(cleanups(), 1, "once Home is back on top, it runs")
end

do -- A paused player over Home, shown as Audiobook Read-Along does when a recording is played from Home.
    scene()
    T.module("audiobook_gettext", function(text) return text end)
    local MediaSync = dofile(T.plugin() .. "/mediasync.lua")
    local plugin = home.manager.instance.audiobook
    plugin.ui = home.manager.instance
    function plugin.getSetting(_, _, default) return default end
    function plugin.setSetting() end
    require("document/documentregistry").isImageFile = function() return true end -- its icons
    require("ui/renderimage").renderSVGImageFile = function(_, _, w, h) return require("ffi/blitbuffer").new(w, h) end
    function plugin.media_engine.getSpeed() return 1 end
    function plugin.media_engine.getVolume() return 1 end
    plugin.media_sync = MediaSync:new{ plugin = plugin, media_engine = plugin.media_engine }
    plugin.media_sync.state = MediaSync.STATE.PLAYING
    plugin.media_sync:showPlaybackBar()
    loop()
    local bar = plugin.media_sync.playback_bar
    T.check(manager:getTopmostVisibleWidget() == bar and bar.ui_widget == home.manager.instance, "the player lies over Home")
    T.check(bar.dimen.w == 632 and bar.dimen.h > 0 and bar.dimen.h < 420, "as a bar at the bottom: " .. tostring(bar.dimen))
    function bar.paintTo() end -- drawn once above; without KOReader's C library that is slow
    for _ = 1, 12 do turn(2) end
    T.eq(cleanups(), 0, "none while it plays")
    plugin.media_sync.state = MediaSync.STATE.PAUSED
    turn(2)
    T.eq(cleanups(), 1, "paused, the next page cleans up")
    for _ = 1, 10 do turn(0.1) end
    T.eq(cleanups(), 2, "ten quick turns under it clean up once")
    for _ = 1, 5 do turn(0.1) end
    local Window = T.use("widgets").class{ paintTo = function() end, dimen = require("ui/geometry"):new{ x = 0, y = 400, w = 632, h = 40 } }
    local sheet = Window:new{}
    manager:show(sheet)
    loop()
    k.ui.advance(5)
    T.eq(cleanups(), 2, "none under a sheet over the player")
    manager:close(sheet)
    manager:close(bar)
    manager:show(sheet)
    manager:show(bar)
    manager:setDirty(home.manager.instance, "ui")
    loop()
    k.ui.advance(5)
    T.eq(cleanups(), 2, "none with a sheet between Home and the player")
    manager:close(sheet)
    bar._minimized = false
    loop()
    k.ui.advance(5)
    T.eq(cleanups(), 2, "none under a player that isn't docked")
    bar._minimized = true
    manager:setDirty(home.manager.instance, "ui")
    loop()
    k.ui.advance(2)
    T.eq(cleanups(), 3, "once only the bar is left, it runs")
end

do -- Nothing is left over.
    scene()
    due()
    manager:broadcastEvent(Event:new("Suspend"))
    T.eq(waiting(), 0, "sleep drops the cleanup")
    k.device.screen_saver_mode = true
    manager:setDirty(home.manager.instance, "ui")
    loop()
    T.eq(waiting(), 0, "and a paint under the Sleep screen plans none")
    k.device.screen_saver_mode = false
    manager:setDirty(home.manager.instance, "ui")
    loop()
    k.ui.advance(2)
    T.eq(cleanups(), 1, "after wake it runs")

    scene()
    due()
    home.show("/library/More")
    T.eq(waiting(), 0, "another folder drops it")

    scene()
    due()
    home.manager.instance:onClose()
    T.eq(waiting(), 0, "closing Home drops it")
    home.manager.instance = nil
    home.show()
    loop()
    T.eq(waiting(), 0, "and Home opened again counts from the start")
end

do -- The other lists keep stock's own cleanup.
    scene()
    home.show("/library/More")
    loop()
    log, BUILD = {}, 0
    for _ = 1, 5 do turn(1) end
    T.eq(cleanups(), 1, "five pages of another folder clean up as stock does")
end
T.finish()
