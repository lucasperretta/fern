-- run-host:
-- covers: forks/audiobook.koplugin/audiobookplayer.lua forks/audiobook.koplugin/main.lua
-- covers: forks/audiobook.koplugin/mediasync.lua forks/audiobook.koplugin/miniicon.lua
-- covers: forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- What narration leaves on KOReader's scheduler (its real UIManager): the chapter list asked for just before
-- the book or the player closes never shows, one position poll and one highlight tick run however often
-- narration pauses and resumes, a failed read keeps the poll alive, and a stop leaves nothing behind.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check = T.check
local S = T.use("player"){ width = 600, height = 800, scale = function(px) return px end, ui = "stock" }
local ui = S.UI
local function noop() end
-- One late turn of the scheduler: what fell due in these seconds runs once.
local function tick(seconds)
    S.k.clock = S.k.clock + seconds * 1000000
    ui:_checkTasks()
    ui:_repaint()
end
S.Screen.bb = S.canvas()
-- The windows under test: how often one is painted.
local paints = 0
local Window = S.class(S.Widget)
function Window:paintTo() paints = paints + 1 end
for _, name in ipairs{ "infomessage", "menu", "container/inputcontainer" } do T.module("ui/widget/" .. name, Window) end
local Player, Sync = S.load("audiobookplayer.lua"), S.load("mediasync.lua")

-- 1. The chapter list asked for, then the book closed.
local ms = Sync:new{
    getCurrentChapter = function(self) return self.chapters[1], 1 end,
}
ms.chapters = {{title = "Sample chapter", start_time = 0}}
local player = Player:extend{
    _minimized = true, visible = true, paintTo = noop,
    handleEvent = function(self, event)
        if event.handler == "onCloseWidget" then self:onCloseWidget() end
    end,
    on_chapter_list = function() ms:showChapterList() end,
}
ms.playback_bar = player
local audiobook = setmetatable({media_sync = ms, _init_ok = true}, {__index = S.load("main.lua")})
local book_window = {covers_fullscreen = true, paintTo = noop, handleEvent = noop, document = {}}
audiobook.ui = book_window
ui:show(book_window)
ui:show(player)
player:onChapterList()
-- Same ordering as ReaderUI:onClose: CloseDocument dispatch, native document
-- close and clearing, then UIManager:close on the reader widget.
audiobook:onCloseDocument()
book_window.document = nil
ui:close(book_window)
tick(0.3)
tick(0.1)
check(not ui:isWidgetShown(player), "the player closes with its book")
check(paints == 0, "chapter callback after player teardown")

paints = 0
ui:show(player)
player.visible = true
player._minimized = true
player:onChapterList()
tick(0.3)
tick(0.1)
check(paints == 1, "a visible player's chapter callback must still run")
ms:_closeModalMenu()
ui:close(player)
while #ui._window_stack > 0 do ui:close(ui._window_stack[#ui._window_stack].widget) end
tick(0.01)

-- 2. Pause and resume before the old poll and the old highlight tick ran.
local polls, highlights = 0, 0
ms = Sync:new{
    media_engine = {getPosition = function() return 1 end, getDuration = function() polls = polls + 1; return 4 end},
    _updateHighlightAtTime = function() highlights = highlights + 1 end,
    _checkAutoAdvance = noop,
}
ms.state = ms.STATE.PLAYING
ms:_startSyncLoop(0)
ms:_startPositionPoller(0)
tick(0.1)
ms.state = ms.STATE.PAUSED
tick(0.1)
-- Resume before the old one-second poll runs. The pinned scheduler returns nil.
ms.state = ms.STATE.PLAYING
ms:_startSyncLoop(0)
ms:_startPositionPoller(0)
polls = 0
tick(1.1)
check(polls == 1, "duplicate position polls after resume")
check(highlights == 2, "sync loop should resume after the paused tick")
-- A second pause/resume before the old highlight tick reached its deadline
-- gives both old and new work the same generation and a playable state.
ms.state = ms.STATE.PAUSED
ms.state = ms.STATE.PLAYING
ms:_startSyncLoop(0)
highlights = 0
tick(0.1)
check(highlights == 1, "duplicate highlight ticks after quick resume")
ms:stop()
tick(2)
check(#ui._task_queue == 0, "stopped session must not create recurring tasks")

-- 3. Chapters tapped twice, and the player closed before the list is painted.
paints = 0
local menu_calls = 0
player = Player:extend{
    _minimized = true, paintTo = noop,
    handleEvent = function(self, event)
        if event.handler == "onCloseWidget" then self:onCloseWidget() end
    end,
}
ms = Sync:new{
    getCurrentChapter = function(self) return self.chapters[1], 1 end,
}
ms.chapters = {{title = "Sample chapter", start_time = 0}}
player.on_chapter_list = function()
    menu_calls = menu_calls + 1
    ms:showChapterList()
end
ui:show(player)
player:onChapterList()
player:onChapterList()
tick(0.26)
check(menu_calls == 1 and paints == 0, "coalesce requests before the modal is shown")
ms:_closeModalMenu()
ui:close(player)
tick(0.1)
check(paints == 0, "close between chapter callback and modal show")

-- 4. The real pause and resume, no polling while paused, reads that fail, and a stop.
local pos_fault, dur_fault = false, false
polls, highlights = 0, 0
ms = Sync:new{
    _refreshPlaybackTimeUi = noop,
    _publishPlayState = noop,
    _checkAutoAdvance = noop,
    _updateHighlightAtTime = function() highlights = highlights + 1 end,
    media_engine = {
        BACKENDS = {},
        backend = "synthetic",
        getPosition = function() if pos_fault then error("position") end return 1 end,
        getDuration = function() if dur_fault then error("duration") end polls = polls + 1 return 4 end,
        pause = noop, resume = function() return true end, stop = noop,
    },
}
ms.state = ms.STATE.PLAYING
ms:_startSyncLoop(0)
ms:_startPositionPoller(0)
for _ = 1, 5 do ms:pause(); ms:resume() end
check(#ui._task_queue == 2, "five pauses and resumes leave one poll and one highlight tick")
highlights = 0
tick(1.1)
check(polls == 1 and highlights == 1, "and each runs once")
local stale = ms._position_timer
ms:pause()
for _ = 1, 60 do tick(1) end
T.eq(polls - 1, 0, "position callbacks in one minute paused")
check(highlights == 1 and #ui._task_queue == 0 and not ms._position_timer, "pause leaves both timers idle")
stale()
check(#ui._task_queue == 0, "a stale callback cannot restart the poll")
ms:resume()
pos_fault = true
tick(1.1)
check(#ui._task_queue == 2 and polls == 1, "a position that cannot be read keeps both going")
pos_fault, dur_fault = false, true
tick(1.1)
check(#ui._task_queue == 2 and polls == 1, "nor does a length that cannot be read stop them")
dur_fault = false
tick(1.1)
check(polls == 2 and #ui._task_queue == 2, "and the next good read counts")
ms:stop()
check(#ui._task_queue == 0, "a stop leaves nothing scheduled")

-- 5. A stop from inside a tick leaves one callback, which does nothing.
ms.state = ms.STATE.PLAYING
ms._checkAutoAdvance = function(self) self:stop() end
ms:_startSyncLoop(ms._chain_generation)
ms:_startPositionPoller(ms._chain_generation)
tick(0.06)
check(ms.state == ms.STATE.STOPPED and #ui._task_queue == 1, "a stop inside a tick leaves one queued callback")
local before = highlights
tick(0.06)
check(#ui._task_queue == 0 and highlights == before, "which does nothing")

-- A playing tick can straddle a chapter boundary. Keep the live chapter
-- lookup even when pause no longer leaves a poll running.
do
    local reads = 0
    local engine = { current_path = "a", getDuration = function() return 300 end }
    function engine:getPosition()
        reads = reads + 1
        return reads == 1 and 119.9 or 120.1
    end
    local sync = Sync:new{ media_engine = engine }
    sync.plugin = { _smil_overlay_chapters = {
        { title = "One", audio_path = "a", start_time = 0 },
        { title = "Two", audio_path = "a", start_time = 120 },
    } }
    sync.playlist_files = { { path = "a" } }
    sync.timing_data = { { audio_path = "a", end_time = 300 } }
    sync.state, sync.overlay_mode = sync.STATE.PLAYING, true
    local bar = Player:extend{ chapter_title = "One" }
    sync.playback_bar = bar
    sync:_startPositionPoller(0)
    tick(1)
    T.eq(bar.current_time_str, "0:00 / 3:00", "the clock crossed into chapter two")
    T.eq(bar.chapter_title, "Two", "the title follows the live chapter")
    sync:stop()
end

-- The file clock uses the chapter's bounds before formatting the labels.
-- Nothing polls a paused recording to correct the text a second later.
do
    local pos = 595
    local engine = { BACKENDS = {}, backend = "synthetic", pause = noop,
        getPosition = function() return pos end, getDuration = function() return 1500 end }
    function engine:seek(n, mode) pos = mode == "relative" and pos + n or n end
    local sync = Sync:new{ media_engine = engine, _publishPlayState = noop }
    sync.chapters = {
        { title = "One", start_time = 0, end_time = 600 },
        { title = "Two", start_time = 600, end_time = 1500 },
    }
    local bar = Player:extend{}
    sync.playback_bar, sync.state = bar, sync.STATE.PLAYING
    sync:_startPositionPoller(0)
    sync:pause()
    check(bar:toggleTimeDisplay(), "choose chapter time")
    local function held(title, text, what)
        T.eq(bar.current_time_str, text, what)
        T.eq(bar.chapter_title, title, what .. " title")
        check(sync.state == sync.STATE.PAUSED and not sync._position_timer, what .. " stays paused")
    end
    held("One", "9:55 / 10:00", "before the boundary")
    sync:skipForward(15)
    held("Two", "0:10 / 15:00", "Skip across the boundary")
    sync:skipBack(15)
    held("One", "9:55 / 10:00", "Back across the boundary")
    sync:seekToChapter(2)
    held("Two", "0:00 / 15:00", "choose chapter two")
    sync:seekToChapter(1)
    sync.state, pos = sync.STATE.PLAYING, 600.5
    sync:_startPositionPoller(0)
    sync:pause()
    held("Two", "0:00 / 15:00", "pause just past the boundary")
end

T.finish()
