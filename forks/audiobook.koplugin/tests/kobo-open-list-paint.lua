-- run-host:
-- covers: forks/audiobook.koplugin/mediasync.lua forks/audiobook.koplugin/utils.lua
-- covers: forks/audiobook.koplugin/ferntimer.lua
-- tier: read-along
-- Playlist and Chapters on the screen, as KOReader's own Menu and UIManager paint them, with no bar in the book:
-- - the check that moves while the list stays open is painted, with one refresh of the list's region per
--   move, whether the next audio part plays or is held paused;
-- - nothing is painted or refreshed while the check stays, and the page under the list never is;
-- - the list stays on the page the reader turned to; a swipe and the pager's arrow paint the page they turn to;
-- - a tap outside closes the list.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local k = T.koreader{ ui = "stock" }
T.use("widgets")
local UI, eq, noop = k.ui.manager, T.eq, function() end
local Event, Geom = require("ui/event"), require("ui/geometry")
T.module("audiobook_gettext", function(s) return s end)
k.device.isAndroid = function() return false end
package.loaded["apps/filemanager/filemanager"], package.loaded["apps/reader/readerui"] = {}, {}

local Sync = dofile(T.plugin() .. "/mediasync.lua")
local WIDTH, HEIGHT = k.screen:getWidth(), k.screen:getHeight()

-- The page of the book, under the list.
local page_paints = 0
local page = { covers_fullscreen = true, dimen = k.screen:getSize(), handleEvent = noop,
    paintTo = function() page_paints = page_paints + 1 end }
UI:show(page)

-- The engine keeps the position it is given; the plugin's own code starts the part and asks for the position.
local function files(name, count)
    local list = {}
    for i = 1, count do list[i] = { name = name .. " " .. i, path = "/b/" .. i .. ".mp4" } end
    return list
end
local function session(parts, chapters)
    local engine = { getPosition = function(e) return e._paused_position or e._seek_offset end,
        getDuration = function() return 600 end, play = function() return true end, stop = noop,
        isPlaying = function() return true end, setVolume = noop, setVolumeListener = noop,
        getSpeed = function() return 1 end }
    function engine:load(path)
        self.current_path, self._paused_position, self._seek_offset = path, nil, 0
        return true
    end
    local sync = Sync:new{ media_engine = engine }
    sync.plugin = { _smil_overlay_chapters = chapters, getSetting = function(_, _, default) return default end }
    for _, name in ipairs({ "showPlaybackBar", "_reserveMiniBarSpace", "_refreshPlaybackTimeUi", "_startSyncLoop",
        "_waitForStartPage", "_reconcilePausedMark" }) do sync[name] = noop end
    return sync, function(part, position, options)
        local cue = { start_time = 0, end_time = 600, text = "Words.", fragment_id = chapters and "s1",
            text_doc = chapters and "one" }
        assert(sync:start(parts[part].path, { cue }, nil, nil, parts, nil, position, options), "the part starts")
        engine._paused_position = position
    end, function(position) engine._paused_position = position end
end

-- The list as it opens, and what reached the screen since the last look: how often the list was painted, with
-- the row marked then, and the regions refreshed.
local list, painted
local function open(sync, show)
    show(sync)
    k.ui.advance(0.1)
    list, painted = assert(sync._chapter_menu, "the list is open"), {}
    local paintTo = list.paintTo
    function list:paintTo(...)
        local row = self.item_table[self.item_table.current]
        local first = self.item_group[1]
        painted[#painted + 1] = { mark = row and row.text, first = first and first.text }
        return paintTo(self, ...)
    end
    UI:forceRePaint()
end
local function look()
    UI:forceRePaint()
    local seen = { paints = #painted, last = painted[#painted] or {}, refreshes = {}, page = page_paints }
    for i, r in ipairs(k.screen_refreshes) do
        seen.refreshes[i] = r.mode .. " " .. table.concat({ r.x, r.y, r.w, r.h }, " ")
    end
    for i = #k.screen_refreshes, 1, -1 do k.screen_refreshes[i] = nil end
    painted, page_paints = {}, 0
    return seen
end
local function region()
    return "UI " .. table.concat({ list.dimen.x, list.dimen.y, list.dimen.w, list.dimen.h }, " ")
end
local function moved(want, what)
    local seen = look()
    eq(seen.last.mark, want, what .. ": the row marked on the screen")
    eq(seen.paints, 1, what .. ": the list is painted once")
    eq(table.concat(seen.refreshes, "; "), region(), what .. ": one refresh, of the list's region")
    eq(seen.page, 0, what .. ": the page under it is left alone")
end
local function still(what)
    local seen = look()
    eq(seen.paints + #seen.refreshes + seen.page, 0, what .. ": nothing is painted or refreshed")
end
local function gesture(ges, x, y, direction)
    UI:sendEvent(Event:new("Gesture", { ges = ges, direction = direction, time = 0,
        pos = Geom:new{ x = x, y = y, w = 0, h = 0 } }))
end

-- ── Playlist ────────────────────────────────────────────────────────────
local sync, part, reach = session(files("Track", 40))
part(1, 0)
open(sync, sync.showPlaylist)
look()
part(2, 0)
moved("Track 2", "Playlist, the next track plays")
k.ui.advance(5)
still("Playlist, five seconds into the track")
part(3, 0, { start_paused = true })
moved("Track 3", "Playlist, the next track is held paused")
k.ui.advance(5)
still("Playlist, five seconds paused")

-- A choice can wait for the Reading position question while paused.
-- Mark it on the tap, even if the next Play loses its Bluetooth output.
part(1, 0)
moved("Track 1", "Playlist, back to the first track")
local engine, waiting, retry = sync.media_engine
engine.BACKENDS, engine.backend, engine.pause = {}, "synthetic", noop
sync:pause()
k.ui.advance(3)
function sync.plugin:_playAudioFile(path) waiting = path end
list.item_table[4].callback()
eq(waiting, "/b/2.mp4", "the next start waits")
moved("Track 2", "Playlist, the choice is marked immediately")
eq(#UI._task_queue, 0, "the choice leaves no timer")

engine._pulse_clock, engine._pulse_sink = {}, "headphones"
sync.plugin.bt_manager = {
    supportsAutoReadAlongBluetooth = function() return true end,
    readAlongPulseSink = function() return "headphones" end,
}
function engine:resume() return false, "no_pulse_sink" end
function sync.plugin:_startReaderAudiobook() retry = true end
sync:resume()
eq(retry, true, "the output vanished between the two resume checks")
eq(sync.state, sync.STATE.PAUSED, "Play failed and left the recording paused")
k.ui.advance(5)
eq(list.item_table.current, 4, "the check stays on the chosen track after failed Play")
still("Playlist, failed Play needs no second refresh")
eq(#UI._task_queue, 0, "no update is pending after failed Play")

part(2, 0, { start_paused = true })
still("Playlist, the chosen track starts paused with the check already in place")
list.item_table[3].callback()
moved("Track 1", "Playlist, another choice after a paused start")
sync:_closeModalMenu()
look()
sync:switchToPlaylistFile(3)
eq(waiting, "/b/3.mp4", "a track can be chosen with Playlist closed")
eq(#UI._task_queue, 0, "a closed Playlist leaves no update pending")
k.ui.advance(2)
still("Playlist, no paint after closing")
open(sync, sync.showPlaylist)
eq(list.item_table.current, 5, "reopening Playlist shows the choice")
look()

-- Page turns, then a move while the reader looks at another page.
local function turned(want, what)
    local seen = look()
    eq(list.page, want, what .. ": the page of the list")
    eq(seen.last.first, list.item_table[(want - 1) * list.perpage + 1].text, what .. ": its rows are on the screen")
    eq(seen.paints, 1, what .. ": painted once")
    eq(table.concat(seen.refreshes, "; "), region(), what .. ": one refresh, of the list's region")
end
assert(list.page_num > 2, "a list of several pages")
gesture("swipe", WIDTH / 2, HEIGHT / 2, "west")
turned(2, "a swipe to the next page")
part(4, 0)
moved("Track 4", "Playlist, a track starts while page 2 shows")
eq(list.page, 2, "the list stays on the page the reader turned to")
gesture("swipe", WIDTH / 2, HEIGHT / 2, "east")
turned(1, "a swipe back")
k.settings.flash_ui = false -- as in Fern: the arrow draws no mark of its own
local arrow = list.page_info_right_chev.dimen
gesture("tap", arrow.x + arrow.w / 2, arrow.y + arrow.h / 2)
turned(2, "a tap on the pager's arrow")
sync:_closeModalMenu()
look()

-- ── Chapters ────────────────────────────────────────────────────────────
sync, part, reach = session(files("Part", 3), {
    { title = "One", text_doc = "one", audio_path = "/b/1.mp4", start_time = 0 },
    { title = "Two", text_doc = "two", audio_path = "/b/1.mp4", start_time = 300 },
    { title = "Three", text_doc = "three", audio_path = "/b/2.mp4", start_time = 0 },
    { title = "Four", text_doc = "four", audio_path = "/b/3.mp4", start_time = 0 },
})
part(1, 10)
open(sync, sync.showChapterList)
look()
k.ui.advance(3)
still("Chapters, inside chapter One")
reach(310)
k.ui.advance(1)
moved("Two", "Chapters, the next one begins inside the part")
part(2, 5)
moved("Three", "Chapters, the next part plays")
part(3, 5, { start_paused = true })
moved("Four", "Chapters, the next part is held paused")
part(1, 310, { start_paused = true })
moved("Two", "Chapters, back to the first part, paused")
k.ui.advance(5)
still("Chapters, paused")
eq(sync._position_timer, nil, "a start that lands paused schedules no position callback")
function sync.media_engine:seek(at) self._paused_position = at end
sync:seekToTime(12, true)
moved("One", "a paused seek in the same part")
k.ui.advance(5)
still("Chapters, after the paused seek")
gesture("tap", 5, 5)
eq(#k.ui.windows(), 1, "a tap outside closes the list")
look()
part(2, 5)
eq(look().paints, 0, "a closed list is not painted")

T.finish()
