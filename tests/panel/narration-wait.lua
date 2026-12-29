-- run-host:
-- covers: patches/FernHills.lua
-- covers: patches/FernExtensions.lua patches/FernLanguageTools.lua
-- covers: patches/KoboMenuPanel.lua patches/kobo-menu-screens.lua patches/2-kobo-menu-panel.lua patches/FernWait.lua
-- covers: patches/FernTextPage.lua patches/FernWindow.lua patches/FernNumber.lua patches/kobo-menu-plan.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernStorytellerAccount.lua
-- covers: patches/KoboAbout.lua patches/KoboPressFeedback.lua patches/KoboSettingsGlyphs.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua patches/kobo-theme-menu.lua
-- covers: settings/reader_menu_order.lua forks/audiobook.koplugin/main.lua
-- covers: forks/audiobook.koplugin/pagebuttons.lua forks/audiobook.koplugin/focusdim.lua
-- covers: forks/audiobook.koplugin/speedprefs.lua forks/audiobook.koplugin/mediaengine.lua
-- covers: patches/FernMenuSearch.lua patches/FernStorage.lua
-- covers: patches/FernBookLink.lua
-- covers: patches/FernRoundedCorners.lua
-- tier: read-along
-- Original narration in the panel while Play waits: the clock, the count, Cancel and Retry on the card, with the
-- plugin's own start request behind them, and what is left of the wait once the panel closes.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local env = T.use("panel")
local check, eq, UI, k = T.check, T.eq, env.UI, env.k
T.module("audiobook_gettext", function(s) return s end)
local H = env.hosts()
T.patch("2-kobo-menu-panel")
local api = package.loaded.kobo_menu_panel
local Wait = T.patch("FernWait")
package.loaded.fern_wait = Wait
local app = dofile(T.plugin() .. "/main.lua")
T.upvalue(app._startReaderAudiobook, "UIManager", UI)
local AUDIO = 3

local function world()
    local w = { plays = 0, ready = true }
    local radio = {
        supportsAutoReadAlongBluetooth = function() return true end,
        readAlongPulseSink = function() return w.ready end,
        isPowered = function() return false end,
        powerOnReadAlong = function(_, active, done) w.power = { active, done } end,
    }
    local plugin
    plugin = setmetatable({ bt_manager = radio, getSetting = function() end, _init_ok = true,
        _hasMediaOverlays = function() return true end, _audioOutputReady = function() return true end,
        media_sync = { STATE = { PLAYING = "playing", PAUSED = "paused", STOPPED = "stopped" }, state = "stopped",
            overlay_mode = true, media_engine = {}, stop = function() end },
        _smil_parser = { partReady = function() return true end },
        _startPartCopy = function(_, _, _, _, done) w.copy = done return true end,
        _stopPartCopy = function() end,
        _startMediaPlaybackForDocument = function(self)
            if w.fail then return error("no audio") end
            self:_waitForFirstPart("part", nil, function()
                w.plays = w.plays + 1
                self.media_sync.state = "playing"
            end)
        end,
    }, { __index = app })
    w.reader = H.reader("cre", { plugin = plugin })
    plugin.ui, w.plugin = w.reader, plugin
    function w.open()
        check(api.show("reader", w.reader, w.reader.menu), "the panel opens")
        w.panel = w.reader._kobo_panel
        w.panel:switchMenuTab(AUDIO)
        w.panel:paintTo(env.canvas, 0, 0)
        return w.panel
    end
    function w.card() return w.panel.parts.rows[1].widget end
    function w.says()
        local out = {}
        for _, part in ipairs(w.card().parts) do if part.widget.text then out[#out + 1] = part.widget.text end end
        return table.concat(out, " | ")
    end
    function w.sign()
        for _, part in ipairs(w.card().parts) do
            local name = (part.widget.file or ""):match("/([%w-]+)%.svg$")
            if name then return name end
        end
    end
    function w.tap(on_button)
        w.panel:paintTo(env.canvas, 0, 0)
        local card, hit = w.card(), w.card().button_hit
        local x = on_button and hit.x + hit.w / 2 or card.width / 4
        local y = on_button and hit.y + hit.h / 2 or card.height / 2
        env.gesture(w.panel, "tap", card.dimen.x + x, card.dimen.y + y)
        k.ui.advance(0)
    end
    return w
end
local function shownWaits()
    local n = 0
    for _, entry in ipairs(UI.stack) do if entry.widget.message ~= nil or entry.widget.waitTitle then n = n + 1 end end
    return n
end

-- Play, the wait, its count, and the sound.
do
    local w = world()
    w.open()
    check(w.says():find("Ready", 1, true) and w.sign() == "play", "the card starts ready: " .. w.says())
    local ready = w.card().parts
    w.tap()
    k.ui.advance(1)
    check(w.card().parts ~= ready, "the card changes at once")
    eq(w.sign(), "time", "the wait has its clock")
    check(w.says():find("Loading audiobook…", 1, true) and w.says():find("Cancel", 1, true), "and Cancel: " .. w.says())
    eq(shownWaits(), 0, "nothing else says so")
    local request = w.plugin:narrationWait()
    request.current, request.total = 5, 12
    w.plugin:_refreshNarrationCard()
    UI.dirty = {}
    UI:runTicks()
    check(w.says():find("5 / 12", 1, true), "the count: " .. w.says())
    eq(#UI.dirty, 1, "with one refresh")
    eq(UI.dirty[1].region.h, w.card().height, "of the card")
    -- Only the button acts, and a tap on the rest starts nothing twice.
    w.tap()
    check(w.plugin:narrationWait() == request, "a tap beside Cancel leaves the wait")
    w.copy()
    k.ui.advance(0)
    eq(w.plays, 1, "one start")
    check(w.says():find("Playing", 1, true) and w.sign() == "pause" and not w.card().button, "then it plays: " .. w.says())
    w.panel:closeMenu()
    eq(shownWaits(), 0, "and nothing waits in the book")
end

-- Cancel, and a tap on a button painted for an earlier start.
do
    local w = world()
    w.open()
    w.tap()
    local stale = w.copy
    w.panel:paintTo(env.canvas, 0, 0)
    w.tap(true)
    eq(w.plugin:narrationWait(), nil, "Cancel ends the wait")
    check(w.says():find("Ready", 1, true) and not w.card().button, "the card is ready again: " .. w.says())
    stale()
    k.ui.advance(1)
    eq(w.plays, 0, "a copy that ends later starts nothing")
    w.tap()
    k.ui.advance(1)
    w.panel:paintTo(env.canvas, 0, 0)
    local card = w.card()
    local first = w.plugin:narrationWait()
    -- A new start replaces the first one before the card is painted again.
    w.plugin:_closeAudiobookStartNotice()
    w.plugin:startMediaPlayback({ underneath = w.panel.show_parent, on_state_changed = function() end })
    local second = w.plugin:narrationWait()
    check(second and second ~= first, "a new start")
    card:onTapSelect(nil, env.ges("tap", card.dimen.x + card.button_hit.x + 5, card.dimen.y + card.button_hit.y + 5))
    check(w.plugin:narrationWait() == second, "the old Cancel cannot stop it")
    k.ui.advance(1)
    w.tap(true)
    eq(w.plugin:narrationWait(), nil, "its own Cancel does")
    w.panel:closeMenu()
end

-- A failure, and Retry.
do
    local w = world()
    w.open()
    w.fail = true
    w.tap()
    k.ui.advance(1)
    eq(w.sign(), "warning", "a failure has its sign")
    check(w.says():find("Could not start the audiobook.", 1, true) and w.says():find("Retry", 1, true),
        "what failed, and Retry: " .. w.says())
    check(w.card().button.solid, "Retry is the main action")
    eq(shownWaits(), 0, "no second window")
    w.fail = nil
    w.tap(true)
    k.ui.advance(0)
    check(w.plugin:narrationWait() and not w.plugin:narrationWait().failure, "Retry waits again")
    w.copy()
    k.ui.advance(1)
    eq(w.plays, 1, "and starts once")
    w.panel:closeMenu()
end

-- A failure the reader has not seen goes to the book when the panel closes. One that was seen is not told again.
do
    local w = world()
    local function fail_elsewhere()
        w.open()
        w.tap()
        k.ui.advance(1)
        check(w.plugin:narrationWait() and not w.plugin:narrationWait().failure, "Play waits")
        w.panel:switchMenuTab(1)
        w.plugin:_startFailed("load")
        k.ui.advance(1)
        check(w.plugin:narrationWait().failure, "it fails in another category")
        eq(shownWaits(), 0, "while the panel is open nothing covers it")
    end
    fail_elsewhere()
    w.panel:closeMenu()
    local window = w.plugin:narrationWait().window
    check(window and UI:isWidgetShown(window), "the book tells the failure when the panel closes")
    eq(window.waitTitle, "Could not load the built-in audiobook.", "what failed")
    eq(shownWaits(), 1, "once")
    window:activate("primary")
    k.ui.advance(1)
    check(w.plugin:narrationWait() and not w.plugin:narrationWait().failure, "Retry starts it again from there")
    w.plugin:narrationWait().run("cancel")

    fail_elsewhere()
    w.panel:switchMenuTab(AUDIO)
    w.panel:paintTo(env.canvas, 0, 0)
    eq(w.sign(), "warning", "back in Audio the card tells it")
    w.panel:closeMenu()
    eq(shownWaits(), 0, "a failure that was seen is not told again")
    w.open()
    eq(w.sign(), "warning", "and stays on the card")
    w.panel:closeMenu()
    eq(shownWaits(), 0, "also after that")

    -- A panel that closes for a rotation comes back at once, and tells it itself.
    w.plugin:_clearStartFailure()
    fail_elsewhere()
    local function turn() w.reader.menu:onSetDimensions(env.screen:getSize()) end
    turn()
    eq(shownWaits(), 0, "a rotation leaves it to the panel that comes back")
    k.ui.advance(0)
    check(w.reader._kobo_panel and w.reader._kobo_panel ~= w.panel, "it comes back")
    eq(shownWaits(), 0, "in the same category, and says nothing over it")
    w.reader._kobo_panel:closeMenu()
    eq(shownWaits(), 1, "it hands the failure on")
    w.plugin:_clearStartFailure()

    -- Under a dialog the panel doesn't come back after a rotation: the book tells it.
    fail_elsewhere()
    local dialog = env.WidgetContainer:new{ dimen = env.screen:getSize() }
    UI:show(dialog)
    turn()
    eq(shownWaits(), 1, "under a dialog the book tells the failure at the rotation")
    k.ui.advance(1)
    check(not w.reader._kobo_panel, "the panel stays away")
    eq(shownWaits(), 1, "once")
    UI:close(dialog)
    w.plugin:_clearStartFailure()

    -- Something closes the panel while it is on its way back.
    fail_elsewhere()
    turn()
    api.close(w.reader)
    k.ui.advance(1)
    eq(shownWaits(), 1, "a panel that is called off leaves the failure to the book")
    w.plugin:_clearStartFailure()
    -- A book that closes takes it along, also while the panel is on its way back.
    fail_elsewhere()
    w.reader:onClose()
    eq(shownWaits(), 0, "a closing book tells nothing")
    w = world()
    fail_elsewhere()
    turn()
    w.reader:onClose()
    k.ui.advance(1)
    eq(shownWaits(), 0, "nor does one that closes right after a rotation")
end

-- The decoder fails while narration plays. In the Audio category the card tells it, and no window with it.
do
    local w = world()
    local function play()
        w.open()
        w.tap()
        w.copy()
        k.ui.advance(1)
        check(w.says():find("Playing", 1, true), "it plays")
    end
    local function decoder()
        w.plugin.media_sync.state = "stopped"
        w.plugin:showAudioFailure("The audio ended early.", function() w.retried = true end)
    end
    play()
    decoder()
    k.ui.advance(1)
    eq(w.sign(), "warning", "the card tells the failure")
    eq(shownWaits(), 0, "and no window tells it too")
    w.panel:paintTo(env.canvas, 0, 0)
    w.panel:closeMenu()
    eq(shownWaits(), 0, "it was seen")
    w.plugin:_clearStartFailure()
    -- The panel closes before the card could show it.
    play()
    decoder()
    w.panel:closeMenu()
    eq(shownWaits(), 1, "not seen yet: the book tells it")
    w.plugin:_clearStartFailure()
    -- In another category nothing shows that the sound is gone: the window comes at once, as in the book.
    play()
    w.panel:switchMenuTab(1)
    decoder()
    eq(shownWaits(), 1, "in another category the window tells it")
    w.panel:closeMenu()
    eq(shownWaits(), 1, "once")
    w.plugin:_clearStartFailure()
end

-- The panel closes while Play still waits: the book shows what is left, with the time already spent.
do
    local w = world()
    w.open()
    w.tap()
    k.ui.advance(2)
    eq(shownWaits(), 0, "while the panel is open")
    w.panel:closeMenu()
    local row = w.plugin:narrationWait().window
    check(row and UI:isWidgetShown(row), "the wait goes back to the book")
    k.ui.advance(0)
    eq(row.message, "Loading audiobook…", "with its clock, as the first moments are over")
    -- The panel again: the card follows the same wait, and closing it shows no second line.
    w.open()
    eq(w.sign(), "time", "a new panel shows the same wait")
    w.panel:closeMenu()
    check(w.plugin:narrationWait().window == row, "and leaves the one line in the book")
    row:activate("cancel")
    eq(w.plugin:narrationWait(), nil, "Cancel works there")
    check(not UI:isWidgetShown(row), "and removes the line")
    w.copy()
    k.ui.advance(1)
    eq(w.plays, 0, "nothing starts")
end

-- The book closes with the panel: no wait is left on Home.
do
    local w = world()
    w.open()
    w.tap()
    k.ui.advance(1)
    w.reader:onClose()
    eq(shownWaits(), 0, "a closing book takes no wait along")
end

-- Bluetooth is off: the same card while it turns on, and Cancel leaves the request behind.
do
    local w = world()
    w.ready = false
    w.open()
    w.tap()
    k.ui.advance(1)
    eq(w.sign(), "time", "turning Bluetooth on is a wait")
    check(w.power[1](), "still wanted")
    w.tap(true)
    check(not w.power[1](), "Cancel withdraws it")
    w.panel:closeMenu()
end

-- Without FernWait.lua or with an older plugin the card keeps its plain "Cancel loading".
do
    local w = world()
    w.plugin.narrationWait = false
    w.plugin._overlay_job = {}
    w.open()
    check(w.says():find("Cancel loading", 1, true) and not w.card().button, "the plain card: " .. w.says())
    w.panel:closeMenu()
end

T.finish()
