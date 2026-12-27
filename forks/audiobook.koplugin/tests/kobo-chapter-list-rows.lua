-- run-host:
-- covers: forks/audiobook.koplugin/mediasync.lua forks/audiobook.koplugin/utils.lua
-- covers: forks/audiobook.koplugin/ferntimer.lua
-- tier: read-along
-- The Chapters list of the recording, its rows and messages:
-- - every row is the chapter title, with its length in the Menu's detail
--   column (`mandatory`), for embedded chapters and Storyteller chapters
--   alike; the current row is the list's `current` (the one check);
-- - the Android picker shows the same length and the one check;
-- - "Could not open chapter list." carries no Lua error;
-- - next and previous chapter without Storyteller chapters: by the recording's own chapters, or by file;
-- - loop and shuffle show no message when the bar's button shows the state;
-- - rows at least 9 mm tall; a pick from the Audio category closes the panel too;
-- - while Playlist or Chapters stays open, the check follows the track, or the
--   chapter, as the next audio part starts.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check = T.check
local shown, scheduled = {}, {}
local stacked = {}
local k = T.koreader{ width = 600, height = 800, scale = function(n) return n end }
local screen, UI = k.screen, k.ui.manager
local android = false
k.device.isAndroid = function() return android end
function UI:show(w) shown[#shown + 1] = w end
function UI:close() end
function UI:topdown_widgets_iter()
    local i = 0
    return function() i = i + 1; return stacked[i] end
end
function UI:scheduleIn(_, fn) scheduled[#scheduled + 1] = fn end
function UI:nextTick(fn) scheduled[#scheduled + 1] = fn end
T.module("audiobook_gettext", function(s) return s end)
package.loaded.logger.err = function() end -- the plugin's log
local widget = { new = function(_, o) return o end }
T.module("ui/widget/infomessage", widget)
T.module("ui/widget/container/centercontainer", widget)
local menus, dialogs = {}, {}
T.module("ui/widget/menu", { new = function(_, o) menus[#menus + 1] = o; return o end })
T.module("ui/widget/buttondialog", { new = function(_, o) dialogs[#dialogs + 1] = o; return o end })

local Sync = dofile(T.plugin() .. "/mediasync.lua")
local function run()
    local list = scheduled
    scheduled = {}
    for _, fn in ipairs(list) do fn() end
end

-- The recording uses the shared Chapters window when present. A scheduled
-- open that lost its owner cannot reopen the page or seek.
do
    local current, seeks, views = 1, 0, {}
    local subtitle = "The Pier"
    package.loaded.fern_navigation = { disabled = function() return false end,
        window = function(spec)
            if not spec.list then views[#views+1] = spec; return spec end
            local view = { row = function(_, row) return row end, section = function(_, label) return label end }
            T.eq(spec.icon, "headphones")
            T.eq(spec.subtitle, subtitle)
            function view:refresh() self.rows = spec.list(self, 0, 800) end
            view:refresh()
            views[#views+1] = view
            return view
        end }
    local sync = Sync:new{ plugin = { ui = { doc_props = { title = "The Pier" } } } }
    sync.chapters = { { title="Opening", part="Morning" }, { title="End", part="Night" } }
    function sync:getCurrentChapter() return nil, current end
    function sync:_chapterLengthText() return "1:00" end
    function sync:seekToChapter(i) seeks = seeks + 1; check(i == 2) end
    sync:showChapterList()
    sync:_closeModalMenu()
    run()
    check(#views == 0)
    sync:showChapterList()
    sync:showChapterList()
    run()
    check(#views == 1 and views[1].rows[1].tick)
    T.eq(views[1].rows[1].group, "Morning")
    T.eq(views[1].rows[2].group, "Night")
    current = 2
    sync:_markOpenList()
    check(views[1].rows[2].tick and not views[1].rows[1].tick)
    views[1].rows[2].run()
    views[1].rows[2].run()
    check(seeks == 1 and not sync._chapter_menu)
    sync.chapters = {}
    sync:showChapterList()
    check(views[2] and views[2].icon == "headphones" and views[2].body)
    sync.chapters = {{title = "End"}}
    local make = package.loaded.fern_navigation.window
    package.loaded.fern_navigation.window = function(spec)
        if spec.list then error("failed") end
        return make(spec)
    end
    sync:showChapterList()
    run()
    check(views[3] and views[3].footer)
    package.loaded.fern_navigation.window = make
    sync.overlay_mode = true
    sync.plugin._smil_playlist = { {path = "a"}, {path = "b"} }
    sync.plugin._smil_overlay_chapters = {
        {title = "Opening", audio_path = "a", start_time = 0},
        {title = "End", audio_path = "b", start_time = 0},
    }
    function sync:_resolveOverlayChapter() return self.plugin._smil_overlay_chapters[2] end
    local sought
    function sync:seekToOverlayChapter(i) sought = i end
    sync:showChapterList()
    run()
    T.eq(views[4].rows[1].group, "Part 1")
    T.eq(views[4].rows[2].group, "Part 2")
    check(views[4].rows[2].tick)
    T.eq(views[4].rows[3].text, "From start")
    views[4].rows[3].run()
    T.eq(sought, 1)
    sync.overlay_mode, sync.plugin.ui = false, {}
    subtitle = "Night Sailing"
    sync.media_engine = {current_path = "/private/recordings/Night Sailing.m4b"}
    sync:showChapterList()
    run()
    T.eq(#views, 5)
    package.loaded.fern_navigation = nil
end

-- Embedded chapters: title and length; the last one ends with the audio.
local ms = Sync:new{
    media_engine = { getPosition = function() return 700 end, getDuration = function() return 3725 end },
}
ms.chapters = {
    { title = "Opening", start_time = 0 },
    { title = "The shore", start_time = 610 },
    { start_time = 1300 },
}
ms:showChapterList()
run()
local m = assert(menus[#menus], "a Menu list")
local items = m.item_table
check(items[1].text == "Opening" and items[1].mandatory == "10:10", "title, then the length on the right")
check(items[2].text == "The shore" and items[2].mandatory == "11:30")
check(items[3].text == "Chapter 3" and items[3].mandatory == "40:25", "the last chapter runs to the end")
for _, item in ipairs(items) do check(not item.text:find("(", 1, true), "no time in brackets in the title") end
check(items.current == 2, "the chapter playing is the list's current row (the one check)")
ms:_closeModalMenu()

-- Rows at least 9 mm: at 300 dpi (Libra Colour), 107 px rows in a 560 px
-- list leave room for 3 rows plus title and pager, but never fewer than 4.
screen.getDPI = function() return 300 end
ms:showChapterList()
run()
check(menus[#menus].items_per_page == 4, "9 mm rows: " .. tostring(menus[#menus].items_per_page))
ms:_closeModalMenu()
screen.getDPI = nil

-- From the Audio category: a pick closes the list, then the panel
-- (on_pick), then seeks; closing without a pick calls nothing.
local order = {}
local seek = ms.seekToChapter
ms.seekToChapter = function(_, i) order[#order + 1] = "seek " .. i end
local close = ms._closeModalMenu
ms._closeModalMenu = function(self) order[#order + 1] = "list"; return close(self) end
ms:showChapterList{ on_pick = function() order[#order + 1] = "panel" end }
run()
order = {}
menus[#menus].item_table[2].callback()
check(table.concat(order, ",") == "list,panel,seek 2", "pick: " .. table.concat(order, ","))
ms.seekToChapter, ms._closeModalMenu = seek, close

-- Next and previous chapter, by the recording's own chapters at 0, 610 and 1300 s. Previous within a second of a
-- chapter's start goes to the one before it, later to this one's start.
local function picked(at, method)
    local got
    ms.media_engine.getPosition = function() return at end
    ms.seekToChapter = function(_, i) got = i end
    ms[method](ms)
    return got
end
T.eq(picked(700, "nextChapter"), 3, "next chapter")
T.eq(picked(1400, "nextChapter"), nil, "next chapter in the last one: nothing")
T.eq(picked(700, "prevChapter"), 2, "previous chapter: back to the start of this one")
T.eq(picked(610.5, "prevChapter"), 1, "previous chapter at the start of one: the one before it")
T.eq(picked(0.5, "prevChapter"), nil, "previous chapter at the start of the recording: nothing")
-- A book of several files without chapters: by file.
local file
ms.playlist_files, ms.current_playlist_idx = { { path = "a" }, { path = "b" } }, 1
ms.switchToPlaylistFile = function(_, i) file = i end
ms:prevChapter(); T.eq(file, nil, "previous in the first file: nothing")
ms:nextChapter(); T.eq(file, 2, "next: the next file")
ms.current_playlist_idx, file = 2, nil
ms:nextChapter(); T.eq(file, nil, "next in the last file: nothing")
ms:prevChapter(); T.eq(file, 1, "previous: the file before")
ms.playlist_files, ms.current_playlist_idx, ms.switchToPlaylistFile, ms.seekToChapter = nil, nil, nil, nil
ms.media_engine.getPosition = function() return 700 end

-- Without a known end, the last row has no length (never a wrong one).
ms.media_engine.getDuration = function() error("no duration") end
check(ms:_chapterLengthText(3) == nil and ms:_chapterLengthText(1) == "10:10")

-- Android picker: the same length and the one check, no "> " marker.
android = true
ms.media_engine.getDuration = function() return 3725 end
ms:showChapterList()
run(); run()
local d = assert(dialogs[#dialogs], "the Android picker")
check(d.buttons[2][1].text == "The shore  11:30  \u{2713}", "length and check on the current row")
check(d.buttons[1][1].text == "Opening  10:10" and not d.buttons[1][1].text:find("> ", 1, true))
android = false

-- Storyteller chapters: the same row (title, length on the right).
ms = Sync:new{ media_engine = { getPosition = function() return 0 end, getDuration = function() return 0 end } }
ms.plugin = { _smil_overlay_chapters = { { title = "One" }, { title = "Two" } } }
ms.overlay_mode = true
function ms:_uniqueOverlayChapters()
    return { { ch = { title = "One" }, index = 1, duration = 95 }, { ch = { title = "Two" }, index = 2, duration = 0 } }
end
function ms:_resolveOverlayChapter() return { title = "Two" } end
ms:showChapterList()
run()
items = menus[#menus].item_table
check(items[1].text == "One" and items[1].mandatory == "1:35")
check(items[2].text == "Two" and items[2].mandatory == nil, "an unknown length shows nothing")
local restart_order = {}
ms._closeModalMenu = function() restart_order[#restart_order + 1] = "list" end
ms.seekToOverlayChapter = function(_, index) restart_order[#restart_order + 1] = "seek " .. index end
ms:showOverlayChapterList{ on_pick = function() restart_order[#restart_order + 1] = "panel" end }
run()
restart_order = {}
local restart = menus[#menus].item_table[3]
check(restart.text == "From start")
restart.callback()
check(table.concat(restart_order, ",") == "list,panel,seek 1")

-- An error opening the list: the message, never the Lua error.
shown = {}
function ms:_showModalMenu() error("boom at mediasync.lua:1") end
ms:showOverlayChapterList()
local msg = shown[#shown]
check(msg and msg.text == "Could not open chapter list.", "no Lua error in the message")

-- Loop and shuffle: the bar's button is the answer, no message over it.
shown = {}
local active = {}
ms.playback_bar = {
    loop_button = {}, shuffle_button = {}, show_loop = true, show_shuffle = true, visible = true,
    setLoopActive = function(_, on) active.loop = on end,
    setShuffleActive = function(_, on) active.shuffle = on end,
}
stacked = { ms.playback_bar }
ms.playlist_files = { { name = "a", path = "a" }, { name = "b", path = "b" } }
ms.current_playlist_idx = 1
ms:toggleLoop()
ms:shufflePlaylist()
check(active.loop == ms.loop_enabled and active.shuffle == true and #shown == 0, "the buttons show it; no message")
-- Built but not shown (left out of the row, or the bar minimized): the
-- message stays, since nothing on screen shows the state.
ms.playback_bar.show_loop = false
ms:toggleLoop()
check(#shown == 1 and shown[1].text:find("^Loop "), "a button left out of the row: the message stays")
ms.playback_bar.show_shuffle, ms.playback_bar._minimized = true, true
ms:shufflePlaylist()
check(#shown == 2 and (shown[2].text:find("^Shuffle ") or shown[2].text:find("^Playlist ")),
    "a minimized bar: the message stays")
ms.playback_bar._minimized, ms.playback_bar.show_loop = false, true
stacked = { {}, ms.playback_bar }
ms:toggleLoop()
check(#shown == 3 and shown[3].text:find("^Loop "), "a covered button cannot show the state")
ms.playback_bar = nil
ms:toggleLoop()
check(#shown == 4 and shown[4].text:find("^Loop "), "without a bar the message stays")

-- ── The mark while the list stays open ──────────────────────────────────
-- Another audio part starts while Playlist or Chapters is open: the marked
-- row is the track, or the chapter, that plays now. The start of a part is
-- the plugin's own; the engine, the player and the page are stand-ins.
do
    shown, stacked = {}, {}
    local noop = function() end
    local wrong = {}
    local function session(chapters, files, fragment)
        -- As the engine has it: a file just loaded is at 0:00 until it is told where to start.
        local engine = { getPosition = function(e) return e._paused_position or e._seek_offset end,
            getDuration = function() return 600 end, isPlaying = function() return true end,
            play = function() return true end, stop = noop,
            setVolume = noop, setVolumeListener = noop, getSpeed = function() return 1 end }
        function engine:load(path) self.current_path, self._paused_position, self._seek_offset = path, nil, 0; return true end
        local sync = Sync:new{ media_engine = engine, playlist_files = files,
            playback_bar = setmetatable({}, { __index = function() return noop end }) }
        sync.plugin = { _smil_overlay_chapters = chapters, getSetting = function(_, _, d) return d end }
        for _, name in ipairs({ "showPlaybackBar", "_reserveMiniBarSpace", "_refreshPlaybackTimeUi", "_startSyncLoop",
            "_waitForStartPage", "_reconcilePausedMark" }) do sync[name] = noop end
        return sync, function(part, pos)
            local entry = { start_time = 0, end_time = 600, text = "Words.", fragment_id = fragment, text_doc = fragment and "x" }
            assert(sync:start(files[part].path, { entry }, nil, nil, files, nil, pos), "the part starts")
        end, function(pos) -- the player's look at the position, once a second
            engine._paused_position = pos
            sync:_startPositionPoller(sync._chain_generation)
            run()
        end
    end
    -- The marked row's text, once the list had time to follow.
    local function marks(want, what)
        run(); run()
        local list = menus[#menus]
        local row = list.item_table[list.item_table.current]
        local got = row and row.text or "no row"
        if got ~= want then
            wrong[#wrong + 1] = ("%s: “%s” is marked, not “%s”"):format(what, got, want)
        elseif list.moved and list.redraws == 0 then
            wrong[#wrong + 1] = what .. ": the open list is not redrawn"
        end
    end
    local function open(show)
        show()
        run()
        local list = menus[#menus]
        list.redraws, list.moved = 0, false
        function list:updateItems() self.redraws = self.redraws + 1 end
        return list
    end
    local function files(...)
        local list = {}
        for i, name in ipairs({ ... }) do list[i] = { name = name, path = "/b/" .. i .. ".mp4" } end
        return list
    end

    -- Playlist: Shuffle and Loop come before the tracks.
    local sync, part, reach = session(nil, files("Track 1", "Track 2", "Track 3", "Track 4"))
    part(1, 0)
    local list = open(function() sync:showPlaylist() end)
    marks("Track 1", "Playlist as it opens")
    list.moved = true
    for i = 2, 4 do
        part(i, 0)
        marks("Track " .. i, "Playlist, track " .. i .. " starts")
    end
    part(1, 0)
    marks("Track 1", "Playlist, back to track 1")

    -- Chapters: the first part holds two chapters, the third two more.
    local chapters = {
        { title = "One", text_doc = "one", audio_path = "/b/1.mp4", start_time = 0 },
        { title = "Two", text_doc = "two", audio_path = "/b/1.mp4", start_time = 300 },
        { title = "Three", text_doc = "three", audio_path = "/b/2.mp4", start_time = 0 },
        { title = "Three", text_doc = "three", audio_path = "/b/3.mp4", start_time = 0 },
        { title = "Four", text_doc = "four", audio_path = "/b/3.mp4", start_time = 200 },
    }
    sync, part, reach = session(chapters, files("Part 1", "Part 2", "Part 3"), "s1")
    part(1, 400)
    list = open(function() sync:showChapterList() end)
    marks("Two", "Chapters as it opens")
    list.moved = true
    part(2, 5)
    marks("Three", "Chapters, part 2 starts")
    part(3, 5)
    marks("Three", "Chapters, part 3 starts inside the same chapter")
    part(3, 250)
    marks("Four", "Chapters, a jump to the last chapter")
    part(1, 10)
    marks("One", "Chapters, back to part 1")
    list.redraws = 0
    part(3, 250)
    marks("Four", "Chapters, from part 1 to the middle of part 3")
    T.eq(list.redraws, 1, "the open list is redrawn once, not for the part's first chapter before")
    part(1, 10)
    marks("One", "Chapters, part 1 again")
    reach(310)
    marks("Two", "Chapters, the next one begins inside part 1")
    list.redraws = 0
    reach(320)
    T.eq(list.redraws, 0, "the open list is not redrawn while its mark stays")
    T.eq(table.concat(wrong, "; "), "", "the open list")
end


T.finish()
