-- run-host:
-- covers: forks/audiobook.koplugin/*.lua forks/audiobook.koplugin/icons/lucide-fine/*.svg
-- covers: forks/audiobook.koplugin/icons/player-bar/*.svg
-- tier: read-along
-- rounds: checkout installed
-- The start of narration as it is today, held in place before anyone makes
-- it faster: what happens between Play and the first sentence, in order, for
-- a book with saved timing, without it, and already prepared; what Play,
-- Cancel, Back, Skip and the headphones do while it loads; what an error
-- says; which sentence plays first and which line is marked; and what
-- repositioning and a part change show. The code is the plugin's own from
-- startMediaPlayback down to the engine; tests/support/start-world.lua says
-- what is simulated. Times are virtual: these tests hold the order and the
-- results, not how long a real Kobo takes.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local root = T.plugin()
local W = dofile(root .. "/tests/support/speed-world.lua")(T)
local S = dofile(root .. "/tests/support/start-world.lua").load(root, W)
local expect = S.expect
local ONE, TWO = "/b/one.mp4", "/b/two.mp4"

local function eq(got, want, what)
    W.counted()
    if got ~= want then error(string.format("%s: got %s, want %s", what, tostring(got), tostring(want)), 2) end
end
-- The chapter a cue is in, as the book's contents name it.
local function chapterOf(cue)
    local doc = cue.text_doc
    return (doc:find("c1.xhtml", 1, true) or doc:find("one/chapter.xhtml", 1, true)) and "Chapter One" or "Chapter Two"
end
-- The names an audio file's own position is kept under, written out too.
local AUDIO_KEYS = {[ONE] = "pos_53ae6b86", [TWO] = "pos_ea44fdfe", ["/b/three.mp4"] = "pos_1e27793c", ["/b/four.mp4"] = "pos_f22418c0"}
-- Nothing went wrong, and in the plugin's settings nothing changed but this
-- book's own position (each case says which that is) and `s.also`.
local function noErrors(s)
    local errors = s:timerErrors()
    if errors[1] then error("error in a timer: " .. errors[1], 2) end
    if s.strange[1] then error("asked of a stand-in that does not have it: " .. s.strange[1], 2) end
    s:expectSettings(function(want, key)
        want.aligned_positions[key] = s.settings.aligned_positions[key]
        for _, own in pairs(AUDIO_KEYS) do want.audio_positions[own] = s.settings.audio_positions[own] end
        if s.also then s.also(want) end
    end, "at the end")
end
-- The book's own times, none of them round; IN_A8 is in a8, and a whole second
-- or a tenth earlier would be in a7 or beside it.
local BOOK = S.book()
local function from(id) return BOOK.cue_by_id[id].start_time end
local IN_A8 = 18.765
assert(from("a8") > 18 and from("a8") < IN_A8, "18 s is before a8")
local A8 = {audio = ONE, pos = IN_A8, cue = "a8"}
local function audio(file, time) return string.format("audio starts: %s at %.3f", file, time) end
local NOTICE = "notice shown: Loading audiobook…"
local FORMS = {"bottom", "minified", "one row"}

-- Play, by the plugin's start, a tap on the player ("tap") or a double tap on
-- a word (its cue). The answer is there at the tap, before any time passes:
-- the notice with its Cancel, over everything else, which a tap outside closes.
local function go(s, how, id)
    s.before_audio = s:savedPosition()
    local steps, before = #s.log, W.now()
    if how == "tap" then s:playTap() elseif how == "double tap" then s:doubleTap(id) else s:play() end
    local what = (how or "start") .. ", at once"
    eq(W.now(), before, "no time passed")
    eq(#s.log, steps + 1, what .. ", steps")
    eq(s.log[#s.log].what, NOTICE, what)
    local notice = s.app._audiobook_start_notice
    assert(notice and s.windows[notice], what .. ": the notice is a window")
    eq(notice.buttons[1][1].text, "Cancel", what .. ", its button")
    eq(#notice.buttons * #notice.buttons[1], 1, what .. ", its buttons")
    eq(notice.modal and notice.dismissable, true, what .. ", over the rest and closed by a tap outside")
end

-- Every stream since the last mark, in order: one, from the cue (or from
-- `at`), so nothing else is heard first. `before`: cues that rightly played
-- before it. Each is on the headphones it should be heard on (`s.on`), at the
-- speed set, with no decoder gain (the volume is the headphones' own); the output is checked
-- again and watched before each, what an earlier one left behind is removed,
-- and the volume is read before the session's first, the first on another pair
-- and `s.after_stop`, the first after Stop. Only the last one's process is left,
-- it runs, and it is noted for a clean-up after a crash.
local function streams(s, id, at, what, before)
    local got, want = {}, {}
    local function stream(file, time) return string.format("%s at %.3f", file, time) end
    for i = s.first_stream, #s.streams do
        local st = s.streams[i]
        got[#got + 1] = stream(st.file, st.start)
        eq(st.output, S.sinkOf(s.on), what .. ", output")
        eq(st.speed, s.settings.playback_speed, what .. ", speed")
        eq(st.volume, 1, what .. ", decoder gain")
        local new_pair = i == 1 or i == s.after_stop or st.output ~= s.streams[i - 1].output
        -- Play after a pause checked it itself, before the command it lets go.
        eq(st.steps, (i == s.after_pause and "" or "output checked, ") .. (new_pair and "volume read, " or "")
            .. "old failure file removed, old time file removed, output watched", what .. ", before the audio")
        eq(st.process.ended == true, i < #s.streams, what .. ", process " .. i .. " ended")
        eq(st.process.stopped, nil, what .. ", process stopped")
    end
    eq(s:notedProcess(), s.streams[#s.streams].process, what .. ", the process noted")
    for _, asked in ipairs(s.asked) do eq(asked, s.asks or s.on, what .. ", the headphones asked for") end
    for _, earlier in ipairs(before or {}) do
        local e = s.book.cue_by_id[earlier]
        want[#want + 1] = stream(e.audio_path, e.start_time)
    end
    local e = s.book.cue_by_id[id]
    want[#want + 1] = stream(e.audio_path, at or e.start_time)
    eq(table.concat(got, ", "), table.concat(want, ", "), what .. ", audio started")
end
-- Whether the start since the last tap loaded the audio file: not when the
-- book was already prepared.
local function loaded(s)
    for i = #s.log, 1, -1 do
        if s.log[i].what:find("audio file loaded", 1, true) then return true end
        if s.log[i].what == NOTICE then return false end
    end
end
-- The player's time is what is heard, at most a second old, and its volume the
-- headphones'. Its title is the book's, its chapter the sentence's.
local function player(s, what)
    local bar = s.ms.playback_bar
    eq(bar.title, "Invented Book", what .. ", the player's title")
    eq(bar.volume_pct, s.volumes[s.on], what .. ", its volume")
    eq(s.ms:getVolume(), s.volumes[s.on], what .. ", volume")
    local heard, length = s:heardInChapter()
    local behind = heard - bar._clock_pos
    eq(string.format("%.3f", bar._clock_dur), string.format("%.3f", length), what .. ", its chapter's length")
    assert(behind > -0.01 and behind < 1.05 * s.settings.playback_speed,
        string.format("%s: the player's clock is %.2f s behind", what, behind))
    local _, cue = s:heard()
    eq(bar.chapter_title, chapterOf(cue), what .. ", its chapter")
end
-- The cue plays, alone, and the display shows it standing out on its own line
-- of its own page, and nothing else. The session plays and has not paused
-- since, and the player shows Pause. `marked`: the sentence reached by now,
-- when it is not the first.
local function playing(s, id, at, what, before, marked)
    marked = marked or id
    streams(s, id, at, what, before)
    local stream = s.streams[#s.streams]
    assert(s.engine._sim_stream == stream, what .. ": nothing plays")
    eq(s.ms.state, "playing", what .. ", session")
    eq(string.format("%.2f s", stream.played), string.format("%.2f s", W.now() - stream.spawned_at),
        what .. ", audio played since it started")
    eq(s:playButton(), "pause", what .. ", the player's play button")
    eq(s:shownHighlight(), marked, what .. ", highlight on the display")
    eq(s:shownPage(), s.page, what .. ", page on the display")
    player(s, what)
end
-- All the plugin's settings, in memory and on disk, field by field: as the
-- session began, except for this book's reading position when `cue` is given
-- (where, in which chapter and when; which sentence only if `marked`) and for
-- what the case itself changes (`s.also`).
local function settingsAre(s, cue, at, what, marked)
    s:expectSettings(function(want, key, path)
        if cue then
            want.aligned_positions[key] = {path = path, audio_path = cue.audio_path, position = at,
                chapter_title = chapterOf(cue), timestamp = s.saved_at,
                fragment_id = marked and cue.fragment_id or nil, text_doc = marked and cue.text_doc or nil}
        end
        if s.also then s.also(want) end
    end, what)
end
-- The position a start keeps for the next Play: where it started, without a
-- sentence (after a finished book, `s.finished`, with it), and written to disk. No other position was written since the
-- session began, and nothing else in the settings changed.
local function saved(s, id, at, what)
    local e = s.book.cue_by_id[id]
    if #s.saves == 0 and at and at > 10 then
        eq(s:savedPosition():match("^(.-), "), string.format("%s at %.3f", e.audio_path, at), what)
        s:expectSettings(s.also, what)
        return
    end
    local want = string.format("%s at %.3f, %s", e.audio_path, at or e.start_time, s.finished and id or "no sentence")
    eq(s:savedPosition(), want, what .. ", reading position saved")
    eq(s.position_on_disk, want, what .. ", reading position on disk")
    for _, save in ipairs(s.saves) do eq(save, want, what .. ", a reading position written") end
    settingsAre(s, e, at or e.start_time, what, s.finished)
end
-- All of them after Stop, or after an end that saves: this book's position has
-- the sentence, and its audio file's own is kept too once it is past 10 s.
local function stoppedAt(s, at, id, what)
    local cue, also = s.book.cue_by_id[id], s.also
    s.also = function(want)
        if also then also(want) end
        if at > 10 then
            want.audio_positions[AUDIO_KEYS[cue.audio_path]] = {path = cue.audio_path, position = at, timestamp = s.saved_at}
        end
    end
    settingsAre(s, cue, at, what, true)
    s.also = also
end
local function within(got, limit, what)
    assert(got and got <= limit + 0.0001, string.format("%s %s s, at most %.2f s", what, tostring(got), limit))
end
-- The last stream began on the interface's next tick after the last thing it
-- waited for (the tap, or the worker's result), and the display showed Pause on
-- the player, and the sentence within `lit` of the audio.
local function prompt(s, lit, what)
    local stream = s.streams[#s.streams]
    within(stream.spawned_at - s.asked_at, 0.01, what .. ": audio after the tap or the load")
    within(stream.lit, lit, what .. ": highlight on the display after the audio")
    within(stream.said, 0, what .. ": the player's Pause on the display after the audio")
end
-- Every step since the tap, or since the last mark, came on that tick too.
local function atOnce(s, what)
    for _, e in ipairs(s.log) do within(e.t - s.log[1].t, 0.01, what .. ": " .. e.what .. ", after the tap") end
end
-- From now on narration should be heard on the other pair, and the settings
-- should name it: the reader chose it.
local function onOther(s)
    s.on, s.asked = S.OTHER, {}
    s.also = function(want) want.bt_device_addr, want.bt_device_name = S.OTHER, "Other Headphones" end
end
-- A start: the cue plays at once and its place is saved. The display shows the
-- sentence as the audio begins, or for an already prepared book at the sync
-- loop's first tick, 50 ms on. Two seconds later the audio has moved on with no other stream, the highlight and
-- the page are at the sentence heard and were never behind for longer than the
-- sync loop's step, and the player's clock follows.
local function starts(s, id, at, what)
    playing(s, id, at, what)
    saved(s, id, at, what)
    local stream = s.streams[#s.streams]
    assert(stream.on_disk == "nothing" or stream.on_disk == s.before_audio, what .. ", wrote before sound")
    prompt(s, loaded(s) and not s.prepared and 0 or 0.05, what)
    s:run(2)
    what = what .. ", two seconds on"
    local _, heard, page = s:heard()
    playing(s, id, at, what, nil, heard.id)
    eq(s.page, page, what .. ", page")
    saved(s, id, at, what)
    within(stream.dark, 0.06, what .. ": the display without the sentence heard for")
end
-- Nothing of a start is left: no audio, highlight, loading line, notice or player.
local function clean(s, page, what)
    eq(#s.streams, 0, what .. ", audio started")
    eq(next(s.processes), nil, what .. ", a process started")
    eq(s:shownHighlight(), "none", what .. ", highlight")
    eq(s.app._audiobook_start_notice, nil, what .. ", notice")
    eq(s.app._overlay_job, nil, what .. ", load")
    eq(s:loadingText(), nil, what .. ", loading line")
    eq(s.ms.playback_bar, nil, what .. ", player")
    eq(s.ms.state, "stopped", what .. ", session")
    settingsAre(s, nil, nil, what)
    eq(s.page, page, what .. ", page")
    noErrors(s)
end
-- The interface's next tick.
local function tick(s) s:run(0.01) end
local function prepare(s)
    s.app:_startSmilPlayback(s.path, nil, true, {prepare_only = true})
    s:run(1)
    s:mark()
end

local BUTTONS = "headphone buttons attached: " .. S.nodeOf(S.ADDRESS)
-- The page makes room for the player, and has its own margin back.
local ROOM, ROOM_BACK = "page margins: bottom 59", "page margins: bottom 15"
local COLD_TO_WORKER = {NOTICE, "output checked", "no saved timing", "partial files removed",
    "player shown", ROOM, "player says: Loading audiobook…", "notice closed", "worker started"}
local function cold(opts)
    opts = opts or {}
    opts.cached = false
    local s = S.session(opts)
    go(s)
    s:run(1)
    atOnce(s, "the cold load")
    return s
end

-- Order of events ----------------------------------------------------------------
W.case("order: saved timing", function()
    local s = S.session()
    go(s)
    expect(s, {NOTICE}, "at Play, before the next tick")
    s:run(1)
    -- The audio is started before the notice closes and before the highlight.
    expect(s, {NOTICE, "output checked", "saved timing read", BUTTONS,
        "audio file loaded: " .. ONE, "player shown", ROOM, audio(ONE, 0),
        "highlight a1", "notice closed"})
    starts(s, "a1", nil, "saved timing")
    eq(s.writes, 1, "the settings file, written")
    eq(s:shownHighlight(), "a2", "the highlight follows")
    noErrors(s)
end)

W.case("order: no saved timing", function()
    local s = cold()
    expect(s, COLD_TO_WORKER, "until the worker runs")
    eq(#s.streams, 0, "audio while it loads")
    eq(s:playButton(), "hourglass", "the player's play button while it loads")
    eq(s:savedPosition(), "nothing", "reading position saved while it loads")
    s:mark()
    s.workers[1]:progress(3, 12)
    eq(s:loadingText(), "Loading 3 / 12", "the count")
    s:run(5)
    s.workers[1]:finish()
    s:run(1)
    expect(s, {"player says: Loading 3 / 12", "player text cleared", BUTTONS,
        "audio file loaded: " .. ONE, audio(ONE, 0), "highlight a1"}, "after the worker")
    starts(s, "a1", nil, "no saved timing")
    eq(s.writes, 1, "the settings file, written")
    noErrors(s)
end)

W.case("order: already prepared", function()
    local s = S.session{saved = A8, page = 2}
    s.app:_startSmilPlayback(S.BOOK, nil, true, {prepare_only = true})
    s:run(1)
    expect(s, {"saved timing read", "audio file loaded: " .. ONE, "player shown", ROOM}, "preparing")
    eq(#s.streams, 0, "audio while prepared")
    eq(s:shownHighlight(), "none", "highlight while prepared")
    eq(s.ms.state, "stopped", "session while prepared")
    eq(s:playButton(), "play", "the player's play button while prepared")
    saved(s, "a8", IN_A8, "while prepared")
    s:mark()
    go(s, "tap")
    s:run(1)
    -- No timing read and no file load; the headphone buttons come after the
    -- audio. The first tick of the sync loop paints the highlight, after the
    -- notice closed.
    expect(s, {NOTICE, "output checked", audio(ONE, IN_A8), BUTTONS, "notice closed",
        "highlight a8"}, "Play")
    starts(s, "a8", IN_A8, "prepared")
    eq(s.writes, 0, "the settings file, written by Play")
    noErrors(s)
end)

W.case("preparing without a reading position over 10 s only shows the player", function()
    local s = S.session{saved = {audio = ONE, pos = 10, cue = "a4"}}
    prepare(s)
    eq(s.engine.current_path, nil, "file loaded")
    assert(s.ms.playback_bar and s.ms.playback_bar.visible, "the player is up")
    -- Its Play is then a whole start from the page, with the player already up
    -- and the timing read.
    go(s, "tap")
    s:run(1)
    expect(s, {NOTICE, "output checked", BUTTONS,
        "audio file loaded: " .. ONE, audio(ONE, 0), "highlight a1", "notice closed"})
    starts(s, "a1", nil, "a whole start")
    noErrors(s)

    -- Just over 10 s it is loaded, and Play only starts it.
    s = S.session{saved = {audio = ONE, pos = 10.2, cue = "a5"}, page = 2}
    prepare(s)
    eq(s.engine.current_path, ONE, "file loaded")
    go(s, "tap")
    s:run(0.5)
    expect(s, {NOTICE, "output checked", audio(ONE, 10.2), BUTTONS, "notice closed", "highlight a5"}, "just over 10 s")
    starts(s, "a5", 10.2, "just over 10 s")
    noErrors(s)
end)

-- A second Play --------------------------------------------------------------------
W.case("a second Play under the notice starts nothing", function()
    local s = S.session()
    go(s)
    s:play()
    s:doubleTap("a4")
    expect(s, {NOTICE}, "two Plays and a double tap in one tick")
    s:run(1)
    eq(#s.streams, 1, "streams")
    eq(s:count("output checked"), 1, "output checks")
    starts(s, "a1", nil, "the first Play wins")
    noErrors(s)
end)

W.case("a second Play during the cold load starts nothing and says so", function()
    -- The panel's card offers Cancel loading by then, not Play
    -- (tests/panel/audio.lua).
    for _, how in ipairs{"a tap on the player's Play", "the plugin's start again"} do
        local s = cold()
        s:mark()
        if how == "a tap on the player's Play" then go(s, "tap") else go(s) end
        s:run(1)
        -- The output is checked again under a second notice; the load goes on.
        expect(s, {NOTICE, "output checked", "message: Still loading. Playback starts when ready.",
            "notice closed"}, how)
        atOnce(s, how)
        eq(#s.workers, 1, how .. ", workers")
        eq(#s.streams, 0, how .. ", streams")
        s.workers[1]:finish()
        s:run(1)
        eq(#s.streams, 1, how .. ", streams after the load")
        starts(s, "a1", nil, how)
        noErrors(s)
    end
end)

W.case("a double tap during the cold load changes the sentence, not the load", function()
    local s = cold()
    go(s, "double tap", "a3")
    s:run(1)
    eq(#s.workers, 1, "workers")
    eq(#s.streams, 0, "streams")
    s.workers[1]:finish()
    s:run(1)
    eq(#s.streams, 1, "streams after the load")
    starts(s, "a3", nil, "the tapped sentence")
    noErrors(s)
end)

-- Fern's wait stays on screen through the worker and through a new word.
for _, stage in ipairs{"timing", "part"} do
    for _, outcome in ipairs{"play", "early finish", "two taps", "cancel", "lost route",
            "changed book", "sleep", "expired", "other part", "replaced EPUB"} do
        local new_copy = outcome == "other part" or outcome == "replaced EPUB"
        if stage == "part" or outcome ~= "other part" then
            W.case("a new word during the first " .. stage .. ", " .. outcome, function()
                local s = S.session{cached = stage == "part", missing = stage == "part" and {ONE, TWO} or nil}
                local old, opens, closes = package.loaded.fern_wait, 0, 0
                package.loaded.fern_wait = {show = function(wait, state)
                    if state == "waiting" then opens = opens + 1; wait.window = {} end
                    if state == "closed" then closes = closes + 1; wait.window = nil end
                end}
                local ok, err = pcall(function()
                    s:doubleTap("a1")
                    s:run(0.8)
                    local wait = assert(s.app:narrationWait())
                    local workers = stage == "part" and s.copies or s.workers
                    local worker = assert(workers[1])
                    eq(opens, 1, "first wait")
                    if outcome == "two taps" then s:doubleTap("a2") end
                    if stage == "timing" and outcome == "replaced EPUB" then
                        s.fingerprint = "11:99"
                        s.epub = {size = 11, modification = 99}
                    end
                    s:doubleTap(outcome == "other part" and "b14" or "a3")
                    if outcome == "early finish" or outcome == "changed book" then
                        if not worker.cancelled then worker:finish() end
                        eq(#s.streams, 0, "old sentence cannot start before the new route check")
                    end
                    if outcome == "lost route" then s.app.bt_manager.readAlongPulseSink = function() return nil end end
                    if outcome == "changed book" then s.app.ui.document = {file = "/other.epub"} end
                    if stage == "part" and outcome == "replaced EPUB" then
                        s.epub = {size = 11, modification = 99}
                    end
                    if outcome == "expired" then s.app._sleep_timer_end = os.time() end
                    s:run(0.01)
                    if new_copy then
                        eq(#workers, 2, "one new worker")
                        eq(worker.cancelled, true, "old worker ended")
                        if stage == "timing" then worker:finish() end
                        eq(#s.streams, 0, "old worker cannot start playback")
                        local new_wait = assert(s.app:narrationWait())
                        eq(new_wait ~= wait, true, "new wait for a new copy")
                        wait.run("cancel")
                        eq(s.app:narrationWait(), new_wait, "old Cancel cannot stop the new copy")
                        workers[2]:finish()
                    elseif outcome == "play" or outcome == "early finish" or outcome == "two taps"
                            or outcome == "cancel" or outcome == "sleep" then
                        eq(worker.cancelled, nil, "original worker retained")
                        if outcome ~= "early finish" then
                            eq(s.app:narrationWait(), wait, "same wait window")
                            eq(opens, 1, "the clock still belongs to the first tap")
                            eq(closes, 0, "no close while it waits")
                            if outcome == "cancel" then wait.run("cancel")
                            elseif outcome == "sleep" then s.app:onSuspend()
                            else worker:finish() end
                        end
                    end
                    if outcome == "cancel" or outcome == "sleep" or outcome == "lost route" or outcome == "expired" then
                        eq(worker.cancelled, true, "interruption ends the work")
                        if stage == "timing" then worker:finish() end
                    end
                    s:run(0.5)
                    local plays = outcome == "play" or outcome == "early finish" or outcome == "two taps" or new_copy
                    eq(#s.streams, plays and 1 or 0, "one start only when wanted")
                    if plays then
                        eq(s.streams[1].start, from(outcome == "other part" and "b14" or "a3"), "latest sentence")
                    else
                        eq(s:savedPosition(), "nothing", "no Reading position was written")
                    end
                    -- Playback may begin the next part behind the narration.
                    eq(s:count(stage == "part" and "copying first:" or "worker started"),
                        new_copy and 2 or 1, "foreground workers")
                    eq(s.app._overlay_job, nil, "no foreground work left")
                    if outcome ~= "sleep" then noErrors(s) end
                end)
                package.loaded.fern_wait = old
                if not ok then error(err) end
            end)
        end
    end
end

-- Preparing without saved timing reads the book too. A Play meanwhile must
-- turn it into a start.
W.case("Play while the book is still being prepared starts it when it is ready", function()
    for _, form in ipairs(FORMS) do
        for _, c in ipairs{
            {how = "tap", id = "a8", at = IN_A8}, {how = "start", id = "a8", at = IN_A8},
            {how = "double tap", id = "a6"}, {how = "tap", id = "a5", unsaved = true},
        } do
            local what = string.format("%s player, %s%s", form, c.how, c.unsaved and ", no reading position" or "")
            local s = S.session{cached = false, form = form, saved = not c.unsaved and A8 or nil, page = 2}
            s.app:_startSmilPlayback(S.BOOK, nil, true, {prepare_only = true})
            s:run(1)
            expect(s, {"no saved timing", "partial files removed", "player shown", ROOM,
                "player says: Loading audiobook…", "worker started"}, what .. ", preparing")
            atOnce(s, what .. ", preparing")
            s:mark()
            go(s, c.how, c.id)
            s:run(1)
            expect(s, {NOTICE, "output checked", "message: Still loading. Playback starts when ready.",
                "notice closed"}, what .. ", at Play")
            atOnce(s, what .. ", at Play")
            eq(#s.workers + #s.streams, 1, what .. ", workers and streams")
            s:mark()
            s.workers[1]:finish()
            s:run(0.5)
            expect(s, {"player text cleared", BUTTONS, "audio file loaded: " .. ONE,
                audio(ONE, c.at or from(c.id)), "highlight " .. c.id}, what .. ", once it is ready")
            starts(s, c.id, c.at, what)
            noErrors(s)
        end
    end
end)

W.case("preparing with nothing pressed stays silent, and Cancel after a Play does too", function()
    local s = S.session{cached = false, saved = A8, page = 2}
    s.app:_startSmilPlayback(S.BOOK, nil, true, {prepare_only = true})
    s:run(1)
    s.workers[1]:finish()
    s:run(5)
    eq(#s.streams + #s.messages, 0, "streams and messages once it is ready")
    eq(s:playButton(), "play", "the player's play button")
    eq(s:shownHighlight(), "none", "highlight")
    go(s, "tap"); s:run(0.5)
    starts(s, "a8", IN_A8, "prepared by the worker")
    noErrors(s)

    s = S.session{cached = false, page = 2}
    s.app:_startSmilPlayback(S.BOOK, nil, true, {prepare_only = true})
    s:run(1)
    go(s, "tap"); s:run(1)
    s.ms:stop()
    assert(s.workers[1].cancelled, "the worker is cancelled")
    s.workers[1]:finish()
    s:run(5)
    clean(s, 2, "cancelled")
end)

-- Back, Skip and the headphones while it loads ------------------------------------
-- That the player passes no tap on while it loads is held by kobo-mini-player.lua
-- and kobo-player-bar.lua. Here the start goes on after the tap, so that one
-- kept for later shows: when the loading line goes, when the audio begins, or
-- at a later Play.
W.case("Back and Skip while it loads do nothing, then or later", function()
    -- One start and the Play after it, with one press while it loads (nil:
    -- none). Returns every step with its time, the positions written and
    -- what is heard at the end.
    local function start(form, phase, control, kind)
        local what = string.format("%s player, %s, %s", form, phase,
            control and control .. " " .. kind or "no press")
        local s = S.session{cached = false, form = form, saved = A8, page = 2}
        if phase == "prepared while it loads" then
            s.app:_startSmilPlayback(S.BOOK, nil, true, {prepare_only = true})
        else
            go(s)
        end
        s:run(1)
        assert(s:loadingText(), what .. ": the loading line shows")
        s:mark()
        if control then
            s:tapPlayer(control, kind)
            expect(s, {}, what .. ", at the press")
        end
        s:run(1)
        if phase == "a second Play" then
            go(s, "tap")
        elseif phase == "Cancel loading, then Play" then
            s.ms:stop()
            s:run(1)
            settingsAre(s, nil, nil, what .. ", after Cancel")
            go(s)
        end
        s:run(1)
        s.workers[#s.workers]:finish()
        s:run(1)
        if phase == "prepared while it loads" then
            eq(#s.streams, 0, what .. ", audio before Play")
            go(s, "tap")
            s:run(1)
        end
        starts(s, "a8", IN_A8, what)
        s:playTap() -- pauses
        s:run(1)
        eq(s.ms.state, "paused", what .. ", session at a tap on Play")
        s:playTap()
        s:run(3)
        eq(s.ms.state, "playing", what .. ", session at the next")
        noErrors(s)
        local steps = {}
        for i, e in ipairs(s.log) do steps[i] = string.format("%.2f %s", e.t, e.what) end
        steps[#steps + 1] = "positions written: " .. table.concat(s.saves, "; ")
        steps[#steps + 1] = string.format("heard at the end: %.2f", (s:heard()))
        -- The same tap counts once narration runs, so it was on the control.
        if control then
            local seeks = s:count("seek to")
            s:tapPlayer(control, kind)
            s:run(1)
            eq(s:count("seek to"), seeks + 1, what .. ", the same tap while it plays, seeks")
        end
        return table.concat(steps, "\n"), what
    end
    for _, form in ipairs(FORMS) do
        for _, phase in ipairs{"the cold load", "a second Play", "Cancel loading, then Play",
                "prepared while it loads"} do
            local without = start(form, phase)
            for _, control in ipairs{"back", "forward"} do
                for _, kind in ipairs{"tap", "double_tap"} do
                    local with, what = start(form, phase, control, kind)
                    eq(with, without, what .. ", the steps")
                end
            end
        end
    end
end)

W.case("Play in every form of the player, for every kind of start", function()
    for _, form in ipairs(FORMS) do
        local function button(s, want, when) eq(s:playButton(), want, form .. " player, " .. when) end
        local s = cold{form = form}
        -- The one row has no hourglass: its button shows Play while it loads.
        button(s, form == "one row" and "play" or "hourglass", "while it loads")
        s.workers[1]:finish()
        s:run(1)
        starts(s, "a1", nil, form .. " player, no saved timing")
        s:playTap(); s:run(1)
        button(s, "play", "paused")
        s:playTap(); s:run(1)
        button(s, "pause", "resumed")
        noErrors(s)

        s = S.session{form = form, saved = A8, page = 2}
        prepare(s)
        button(s, "play", "prepared")
        go(s, "tap"); s:run(1)
        starts(s, "a8", IN_A8, form .. " player, already prepared")

        s = S.session{form = form}
        go(s); s:run(1)
        starts(s, "a1", nil, form .. " player, saved timing")

        -- A reading position of 10 s or less: the player is up, nothing is loaded.
        s = S.session{form = form, saved = {audio = ONE, pos = 9.8, cue = "a4"}, page = 2}
        prepare(s)
        button(s, "play", "nothing loaded")
        go(s, "tap"); s:run(1)
        starts(s, "a5", nil, form .. " player, nothing loaded")

        -- Stopped, with the player left on the page.
        s = S.session{form = form, settings = {keep_media_overlay_bar = true}}
        go(s); s:run(3)
        s.ms:stop(); s:run(1)
        local stopped, cue = s:heard()
        button(s, "play", "stopped")
        s:mark()
        s.after_stop = 2
        go(s, "tap"); s:run(1.1)
        playing(s, cue.id, stopped, form .. " player, played after Stop")
        prompt(s, 0.05, form .. " player, played after Stop")
        noErrors(s)
    end
end)

-- Every other choice that a start reads: nothing here is at its usual value.
W.case("a start keeps the speed set and shows the highlight chosen", function()
    for _, look in ipairs{{}, {aligned_focus_mode = "ahead"}, {aligned_focus_dim = 25}, {aligned_focus_dim = 0}} do
        for _, speed in ipairs{0.85, 1.25, 2.7} do
            for _, kind in ipairs{"saved timing", "no saved timing", "already prepared"} do
                local settings = {playback_speed = speed}
                for k, v in pairs(look) do settings[k] = v end
                local s = S.session{settings = settings, saved = A8, page = 2, cached = kind ~= "no saved timing"}
                if kind == "already prepared" then prepare(s); go(s, "tap") else go(s) end
                s:run(0.3)
                if kind == "no saved timing" then s.workers[1]:finish(); s:run(0.3) end
                local what = string.format("%s, %.2f×, dimmed %s", kind, speed,
                    look.aligned_focus_dim or look.aligned_focus_mode or "all around")
                starts(s, "a8", IN_A8, what)
                local dim = look.aligned_focus_dim or 60
                eq(s.dimmed_by, dim > 0 and dim / 100 or nil, what .. ", how much the text is dimmed")
                noErrors(s)
            end
        end
    end
end)

-- The keys headphones send, named here so that one the app no longer
-- listens to fails the test.
local KEYS = {{114, "MediaVolumeDown"}, {115, "MediaVolumeUp"}, {119, "MediaPause"}, {163, "MediaNext"},
    {164, "MediaPlayPause"}, {165, "MediaPrev"}, {166, "MediaStop"}, {168, "MediaRewind"},
    {200, "MediaPlay"}, {201, "MediaPause"}, {207, "MediaPlay"}, {208, "MediaFastForward"}}
W.case("headphone buttons do nothing while it loads", function()
    local pressed = {}
    for _, key in ipairs(KEYS) do
        pressed[key[1]] = true
        eq(S.Media.MEDIA_KEY_MAP[key[1]], key[2], "the action of key " .. key[1])
    end
    for code, action in pairs(S.Media.MEDIA_KEY_MAP) do
        assert(pressed[code], "a key this test does not press: " .. code .. ", " .. action)
    end
    -- A start with one key pressed while it loads (nil: none), until three
    -- seconds after the audio began. Returns every step with its time.
    local function start(phase, key)
        local what = key and string.format("%s (%d), %s", key[2], key[1], phase) or "no key, " .. phase
        local prepared = phase == "prepared, notice"
        local s
        -- `buttons`: attached already, as an earlier Play leaves them.
        if phase == "cold load" then
            s = cold{buttons = true}
        else
            s = S.session{saved = prepared and A8 or nil,
                page = prepared and 2 or 1, buttons = true}
            if prepared then prepare(s); go(s, "tap") else go(s) end
        end
        s:mark()
        if key then assert(s:press(key[1]), what .. ": the button reaches the plugin") end
        if phase == "cold load" then
            for _, when in ipairs{"at the press", "a second later"} do
                expect(s, {}, what .. ", " .. when)
                eq(s.ms.state, "stopped", what .. ", session, " .. when)
                if when == "at the press" then s:run(1) end
            end
            s.workers[1]:finish()
        else
            expect(s, {}, what)
            eq(s.ms.state, "stopped", what .. ", session")
        end
        s:run(1)
        starts(s, prepared and "a8" or "a1", prepared and IN_A8 or nil, what)
        eq(s.volumes[S.ADDRESS], 37, what .. ", the headphones' volume")
        noErrors(s)
        local steps = {}
        for i, e in ipairs(s.log) do steps[i] = string.format("%.2f %s", e.t, e.what) end
        return table.concat(steps, "\n"), what
    end
    -- The start goes on as if nothing was pressed: the same steps at the same times.
    for _, phase in ipairs{"notice", "prepared, notice", "cold load"} do
        local without = start(phase)
        for _, key in ipairs(KEYS) do
            local with, what = start(phase, key)
            eq(with, without, what .. ", the start's steps")
        end
    end
end)

W.case("every start attaches the headphone buttons, once, and they work", function()
    local PLAY_PAUSE = 164
    for _, kind in ipairs{"saved timing", "no saved timing", "already prepared"} do
        local s
        if kind == "already prepared" then
            s = S.session{saved = A8, page = 2}
            prepare(s)
            go(s, "tap")
        else
            s = S.session{cached = kind == "saved timing"}
            go(s)
        end
        eq(s:press(PLAY_PAUSE), false, kind .. ", a button before the start attached them")
        s:run(1)
        if kind == "no saved timing" then
            eq(#s.opened, 0, kind .. ", devices opened while it loads")
            s.workers[1]:finish()
            s:run(1)
        end
        eq(table.concat(s.opened, ", "), S.nodeOf(S.ADDRESS), kind .. ", devices opened")
        assert(s:press(PLAY_PAUSE), kind .. ": the button reaches the plugin")
        eq(s.ms.state, "paused", kind .. ", after a press")
        s:run(1)
        s:press(PLAY_PAUSE)
        eq(s.ms.state, "playing", kind .. ", after another")
        s:run(1)
        eq(#s.opened, 1, kind .. ", devices opened in all")
        noErrors(s)
    end
end)

-- Cancel -----------------------------------------------------------------------------
-- The notice goes at the tap itself: no time passes before the check.
local function dismiss(s, how)
    local notice = s.app._audiobook_start_notice
    if how == "Cancel" then s:cancelNotice() else notice:onClose() end
    expect(s, {NOTICE, "notice closed"}, how .. ", at the tap")
    eq(s.windows[notice], nil, how .. ", the notice's window at the tap")
    eq(s.app._audiobook_start_notice, nil, how .. ", the start's notice at the tap")
end
W.case("Cancel on the notice stops the start", function()
    for _, how in ipairs{"Cancel", "tap outside"} do
        local s = S.session{page = 2}
        go(s)
        dismiss(s, how)
        clean(s, 2, how .. ", at the tap")
        s:run(5)
        expect(s, {NOTICE, "notice closed"}, how .. ", five seconds on")
        clean(s, 2, how .. ", five seconds on")
        -- And the next Play works.
        go(s)
        s:run(1)
        starts(s, "a5", nil, "Play after " .. how)
    end
end)

W.case("Cancel on a prepared start keeps the player and its mark", function()
    for _, how in ipairs{"Cancel", "tap outside"} do
        local s = S.session{saved = A8, page = 2}
        prepare(s)
        go(s, "tap")
        dismiss(s, how)
        for _, when in ipairs{"at the tap", "five seconds on"} do
            local at = how .. ", " .. when
            expect(s, {NOTICE, "notice closed"}, at)
            eq(#s.streams, 0, at .. ", streams")
            eq(s:shownHighlight(), "none", at .. ", highlight")
            assert(s.ms.playback_bar and s.ms.playback_bar.visible, at .. ": the player stays")
            eq(s:playButton(), "play", at .. ", the player's play button")
            saved(s, "a8", IN_A8, at)
            if when == "at the tap" then s:run(5) end
        end
        go(s, "tap")
        s:run(1)
        starts(s, "a8", IN_A8, "Play after " .. how)
        noErrors(s)
    end
end)

W.case("Cancel during the cold load stops it and leaves the page clean", function()
    -- The player's close button and the panel's Cancel loading both stop MediaSync.
    for _, how in ipairs{"player closed", "Cancel loading"} do
        local s = cold{page = 2}
        s:mark()
        s.refreshes = {}
        if how == "player closed" then s.ms.playback_bar:onClose() else s.ms:stop() end
        expect(s, {"worker cancelled", "partial files removed", "player text cleared", "player hidden",
            ROOM_BACK}, how)
        assert(s.workers[1].cancelled, how .. ": the worker is cancelled")
        -- The player leaving asks for one full refresh of its own.
        eq(s:fulls(), 1, how .. ", full refreshes")
        -- A result that was already on its way changes nothing.
        s.workers[1]:progress(9, 12)
        s.workers[1]:finish()
        s:run(5)
        eq(#s.log, 5, how .. ", steps after the late result")
        clean(s, 2, how)
        go(s)
        s:run(1)
        eq(#s.workers, 2, how .. ", the next Play loads again")
    end
end)

W.case("leaving the book or going to sleep under the notice drops the start", function()
    -- "Bluetooth": the reader switches it; the start was for the headphones as they were.
    for _, how in ipairs{"other book", "sleep", "closed", "Bluetooth"} do
        local s = S.session()
        s.app._powerOffBluetoothForSleep = function() end
        go(s)
        if how == "other book" then s.app.ui.document = {file = "/books/other.epub"} end
        if how == "sleep" then s.app:onSuspend(); s.app._bt_suspended = false end -- and wakes at once
        if how == "closed" then s.app._bt_closed = true end
        if how == "Bluetooth" then s.app:holdReadAlongBluetooth(false) end
        s:run(2)
        expect(s, {NOTICE, "notice closed"}, how)
        eq(#s.streams, 0, how .. ", streams")
        settingsAre(s, nil, nil, how)
        noErrors(s)
    end
end)

W.case("another book opened or going to sleep during the cold load drops the start", function()
    for _, how in ipairs{"other book", "sleep"} do
        local s = cold{page = 2}
        s.app._powerOffBluetoothForSleep = function() end
        s:mark()
        if how == "sleep" then
            s.app:onSuspend()
            expect(s, {"worker cancelled", "partial files removed", "player text cleared"}, how .. ", at once")
            s.app._bt_suspended = false
        else
            s.app.ui.document = setmetatable({file = "/books/other.epub"}, {__index = s.app.ui.document})
        end
        s.workers[1]:finish()
        s:run(5)
        eq(#s.streams + #s.messages, 0, how .. ", streams and messages after the result")
        eq(s:loadingText(), nil, how .. ", loading line")
        eq(s:shownHighlight(), "none", how .. ", highlight")
        eq(s.ms.state, "stopped", how .. ", session")
        settingsAre(s, nil, nil, how)
        noErrors(s)
    end
end)

-- Other ways to a start ----------------------------------------------------------------
W.case("Play after Stop goes on where it was, with the timing kept in memory", function()
    for _, replaced in ipairs{false, true} do
        local s = S.session{saved = A8, page = 2}
        go(s); s:run(5)
        s.app:stopReadAlong()
        s:run(1)
        local stopped = s:heard()
        eq(s:shownHighlight(), "none", "highlight after Stop")
        eq(s.streams[1].process.ended, true, "the process after Stop")
        assert(stopped > IN_A8 + 4.9, "it played on")
        eq(s:savedPosition(), string.format("%s at %.3f, a10", ONE, stopped), "reading position saved by Stop")
        stoppedAt(s, stopped, "a10", "after Stop")
        s:mark()
        s.after_stop = 2
        -- A book replaced on disk meanwhile is read again.
        if replaced then s.epub = {size = 11, modification = 99} end
        go(s); s:run(0.5)
        local what = replaced and "the book was replaced" or "the same book"
        expect(s, {NOTICE, "output checked", replaced and "saved timing read" or BUTTONS,
            replaced and BUTTONS or "audio file loaded: " .. ONE,
            replaced and "audio file loaded: " .. ONE or "player shown", replaced and "player shown" or ROOM,
            replaced and ROOM or audio(ONE, stopped), replaced and audio(ONE, stopped) or "highlight a10",
            replaced and "highlight a10" or "notice closed", replaced and "notice closed" or nil}, what)
        playing(s, "a10", stopped, what)
        prompt(s, 0, what)
        noErrors(s)
    end
end)

W.case("Play narration from here and Play from Home start by themselves", function()
    -- Play narration from here waits 0.3 s for the selection to close; a
    -- book opened by Play on Home waits 0.5 s.
    for _, c in ipairs{{what = "Play narration from here", wait = 0.3, id = "a7"},
            {what = "Play from Home", wait = 0.5, id = "a8", at = IN_A8}} do
        local s = S.session{saved = A8, page = 2}
        if c.wait == 0.3 then
            s.app:_playAfterSelectionCloses(s:word(c.id))
        else
            S.Audiobook._pending_aligned_start = {path = S.BOOK, action = "start"}
            s.app:_checkPendingAlignedStart()
            eq(S.Audiobook._pending_aligned_start, nil, "the request is taken once")
        end
        s:run(c.wait - 0.01)
        expect(s, {}, c.what .. ", before the wait is over")
        s:run(0.01)
        eq(s.log[1] and s.log[1].what, NOTICE, c.what .. ", the notice")
        s.asked_at = W.now()
        s:run(0.5)
        starts(s, c.id, c.at, c.what)
        noErrors(s)
    end
end)

W.case("after Choose a device the start goes on; without a choice it is dropped", function()
    for _, kind in ipairs{"saved timing", "already prepared", "double tap"} do
        for _, answer in ipairs{"connected", "dismissed", "a new Play"} do
            local what = kind .. ", " .. answer
            local s = S.session{saved = A8, page = 2}
            if kind == "already prepared" then prepare(s) end
            s:connect()
            go(s, kind == "already prepared" and "tap" or kind, "a6"); tick(s)
            expect(s, {NOTICE, "output checked", "notice closed", "Choose a device"}, what)
            s:run(20) -- the reader takes their time
            eq(#s.log, 4, what .. ", steps while the dialog is open")
            s:connect(S.ADDRESS)
            s:mark()
            local picker = s.picker
            assert(picker.opts.valid(), what .. ": the dialog holds the start")
            if answer == "connected" then
                -- The start goes on with the headphones just chosen, and no
                -- others. The dialog closes itself when they connect.
                -- They are not the ones saved before, which are back too and
                -- come first in the Kobo's list.
                s.picker = nil
                s:connect(S.ADDRESS, S.OTHER)
                onOther(s)
                eq(picker.connected(S.OTHER), true, what .. ", taken")
                s.asked_at = W.now()
                expect(s, {NOTICE}, what .. ", at once")
                s:run(0.5)
                eq(s.asked[1], S.OTHER .. ", no others", what .. ", the headphones asked for")
                table.remove(s.asked, 1)
                starts(s, kind == "double tap" and "a6" or "a8", kind ~= "double tap" and IN_A8 or nil, what)
                eq(picker.connected(S.OTHER), nil, what .. ", a second answer")
                eq(#s.streams, 1, what .. ", streams")
            else
                if answer == "dismissed" then
                    picker.opts.on_dismissed()
                else
                    s:play()
                    expect(s, {"Choose a device closed: superseded", NOTICE}, what)
                    s:run(0.5)
                    starts(s, "a8", IN_A8, what)
                    s:mark()
                end
                eq(picker.opts.valid(), false, what .. ": the dialog holds nothing")
                eq(picker.connected(S.ADDRESS), nil, what .. ", a late answer")
                s:run(2)
                eq(s:count("audio starts") + s:count("notice"), 0, what .. ", a late start")
            end
            if answer == "dismissed" then
                if kind == "already prepared" then saved(s, "a8", IN_A8, what)
                else settingsAre(s, nil, nil, what) end
            end
            noErrors(s)
        end
    end
end)

-- Errors -------------------------------------------------------------------------------
-- Each is looked at when it happens: a failure in the start itself on the
-- interface's next tick after Play (`tick`), any other with no time passing.
local STRIPPED = "This book is a read-along copy without narration: its audio was stripped at delivery, most likely"
    .. " by BookOrbit.\n\nIn BookOrbit, set this device's read-along delivery to “Original” and download the book"
    .. " again to get the recorded narration."
W.case("each error shows its message at once", function()
    -- Keep the original Reading position unless the start got as far as saving one.
    local function message(s, text, what, cue, position, marked)
        for _, when in ipairs{"at once", "a second later"} do
            local at = what .. ", " .. when
            eq(table.concat(s.messages, "|"), text, at)
            eq(s:shownHighlight(), "none", at .. ", highlight")
            eq(s.app._audiobook_start_notice, nil, at .. ", notice")
            eq(s:loadingText(), nil, at .. ", loading line")
            eq(s.ms.state, "stopped", at .. ", session")
            settingsAre(s, cue, position, at, marked)
            if when == "at once" then s:run(1) end
        end
        noErrors(s)
    end
    local s = S.session()
    s.no_answer = true
    go(s); tick(s)
    message(s, "Could not start the audiobook.", "the output check fails")

    s = S.session()
    s.unreadable = true
    go(s); tick(s)
    message(s, "Could not start the audiobook.", "the start fails")

    -- The headphones go between the first output check and the app's second,
    -- just before the audio: what it says depends on whether it may connect
    -- them itself (without a choice, when some are saved), and on whether any
    -- are saved. An unheard sentence does not replace the previous mark.
    for _, prepared in ipairs{false, true} do
        for _, c in ipairs{
            {reconnect = false, says = "No Bluetooth audio device connected."},
            {says = "Reconnecting the audio device. Try Play again once connected."},
            {device = false, says = "No Bluetooth audio device connected."},
            {device = false, reconnect = true, says = "Turning Bluetooth on. Connect a device, then press Play."},
        } do
            s = S.session{reconnect = c.reconnect, device = c.device, saved = prepared and A8 or nil,
                page = prepared and 2 or 1}
            if prepared then prepare(s) end
            s.lost = true
            go(s, prepared and "tap" or "start"); tick(s)
            local what = "the output is gone at the start" .. (prepared and ", prepared, " or ", ") .. c.says
            -- A prepared player that goes also saves the sentence it was at.
            message(s, "Audio playback failed: " .. c.says, what,
                prepared and s.book.cue_by_id.a8 or nil, prepared and IN_A8, prepared)
            eq(#s.streams, 0, what .. ", streams")
            eq(next(s.processes), nil, what .. ", processes")
            eq(s.ms.playback_bar, nil, what .. ", the player is gone")
        end
    end

    s = S.session{cached = false, worker = false}
    go(s); tick(s)
    message(s, "Could not load the built-in audiobook. Try again.", "no worker")

    for _, opts in ipairs{{saved = A8, page = 2}, {}} do
        s = cold(opts)
        s.workers[1]:fail("no timing data")
        message(s, "This book has no built-in audiobook.", "no timing in the book")
        eq(s.ms.playback_bar, nil, "the player is gone")
    end

    s = cold()
    s.fingerprint = "11:99"
    s.workers[1]:finish()
    message(s, "Could not load the built-in audiobook. Try again.", "the book changed while it loaded")
    eq(#s.streams, 0, "streams")

    -- When the start itself fails after the worker's result, today nothing is
    -- said: the player goes.
    s = cold()
    s.app._getSavedAlignedPosition = function() error("unreadable") end
    s.workers[1]:finish()
    message(s, "", "the start fails after the load")
    eq(s.ms.playback_bar, nil, "the player is gone")
    eq(#s.streams, 0, "streams")

    -- The app looks into the book's file: one without narration, and one it
    -- was taken out of.
    for _, c in ipairs{{"plain", "No narration in this book.", "This book has no built-in audiobook."},
            {"stripped", STRIPPED, STRIPPED}} do
        s = S.session{archive = c[1], cached = false}
        go(s); tick(s)
        message(s, c[2], "Play in a book whose file is " .. c[1])

        s = S.session{archive = c[1], cached = false}
        go(s, "double tap", "a2"); tick(s)
        message(s, c[3], "a double tap in a book whose file is " .. c[1])
    end

    s = S.session()
    s.app:startAlignedAudioFromSelection{tapped_word = true, text = "word",
        pos0 = "/body/DocFragment[1]/body/p[9]/text().1"}
    tick(s)
    message(s, "No aligned narration at this word.", "a double tap on text without narration")
end)

-- The app asks twice a second whether the command still runs, for the first
-- time a second after its start. So the end of a part, or a failure, waits
-- for the next look: at every point between two looks, no longer than this.
local LOOK, FIRST_LOOK = 0.5, 1
W.case("a command that fails is noticed at the next look, and says what failed", function()
    for failure, says in pairs{decoder = "decoder", headphones = "headphones",
            [127] = "could not start audio worker", [1] = "audio worker exited unexpectedly"} do
        for _, after in ipairs{0.01, 0.5, 0.99, 1.01, 1.17, 1.33, 1.49, 2.01, 2.25} do
            local s = S.session()
            go(s); tick(s)
            eq(#s.streams, 1, "streams")
            s:run(after)
            s:audioFails(failure)
            local waited = 0
            while waited < 3 and not s.messages[1] do tick(s); waited = waited + 0.01 end
            local what = string.format("the %s fails %.2f s after the start", failure, after)
            within(waited, after < FIRST_LOOK and FIRST_LOOK - after or LOOK, what .. ": the message after")
            eq(table.concat(s.messages, "|"), "Audio playback failed: Kobo audio playback failed: " .. says, what)
            eq(s.ms.state, "stopped", what .. ", session")
            eq(s:shownHighlight(), "none", what .. ", highlight")
            eq(s.ms.playback_bar, nil, what .. ", the player is gone")
            local pos, reached = s:heard()
            settingsAre(s, reached, pos, what, true)
            noErrors(s)
        end
    end
end)

W.case("no audio device: Choose a device opens at once, no message", function()
    local s = S.session()
    s:connect()
    go(s); tick(s)
    for _ = 1, 2 do -- and a second later nothing more
        expect(s, {NOTICE, "output checked", "notice closed", "Choose a device"})
        eq(#s.messages + #s.streams, 0, "messages and streams")
        s:run(1)
    end
    settingsAre(s, nil, nil, "waiting for a device")
    noErrors(s)
end)

W.case("Bluetooth is off: the notice waits for it, then Choose a device opens", function()
    local FAILED = "Could not turn Bluetooth on. Check Bluetooth on Kobo Home and try again."
    for _, kind in ipairs{"start", "tap"} do
        for _, c in ipairs{{"it comes on", "Choose a device"}, {"it does not", "Choose a device: " .. FAILED}, {"Cancel"}} do
            local how, what = c[1], kind .. ", " .. c[1]
            local s = S.session{saved = A8, page = 2}
            if kind == "tap" then prepare(s) end
            s:connect()
            s.powered = false
            go(s, kind); tick(s)
            expect(s, {NOTICE, "output checked", "Bluetooth turned on"}, what)
            s:run(3)
            eq(#s.log, 3, what .. ", steps while it comes on")
            if how == "Cancel" then s:cancelNotice() end
            s.power(how == "it comes on")
            expect(s, {NOTICE, "output checked", "Bluetooth turned on", "notice closed", c[2]}, what .. ", at once")
            s:run(2)
            eq(#s.streams + #s.messages, 0, what .. ", streams and messages")
            if how == "it comes on" then -- and the start goes on once a device connects
                s:connect(S.ADDRESS)
                s:mark()
                s.asked = {}
                eq(s.picker.connected(S.ADDRESS), true, what .. ", taken")
                s.asked_at = W.now()
                s:run(0.5)
                eq(table.remove(s.asked, 1), S.ADDRESS .. ", no others", what .. ", the headphones asked for")
                starts(s, "a8", IN_A8, what)
            else
                eq(s.app._audiobook_pending_start, nil, what .. ", a start still waiting")
                if kind == "tap" then saved(s, "a8", IN_A8, what)
                else settingsAre(s, nil, nil, what) end
            end
            noErrors(s)
        end
    end

    -- Repositioning shows no notice, except while Bluetooth comes on.
    local s = S.session()
    go(s); s:run(3); s:mark()
    s:connect()
    s.powered = false
    s:doubleTap("a4"); tick(s)
    expect(s, {"output checked", NOTICE, "Bluetooth turned on"}, "repositioning")
    s.power(true)
    expect(s, {"output checked", NOTICE, "Bluetooth turned on", "notice closed", "Choose a device"},
        "repositioning, it comes on")
    noErrors(s)
end)

-- Another pair of headphones ------------------------------------------------------------
-- Each pair has an output and a level of its own. The command names the
-- output: narration must be on the pair connected now, at that pair's volume.
local KINDS = {"saved timing", "no saved timing", "already prepared", "double tap"}
-- One start of a kind, a8 from its reading position or a6 by a double tap.
-- `change` runs between preparing and Play.
local function startOf(kind, opts, change)
    opts = opts or {}
    opts.saved, opts.page, opts.cached = A8, 2, kind ~= "no saved timing"
    local s = S.session(opts)
    if kind == "already prepared" then prepare(s) end
    if change then change(s) end
    go(s, kind == "double tap" and kind or kind == "already prepared" and "tap" or "start", "a6")
    s:run(0.5)
    if kind == "no saved timing" then s.workers[1]:finish(); s:run(0.5) end
    return s, kind == "double tap" and "a6" or "a8", kind ~= "double tap" and IN_A8 or nil
end
-- What the reader did: chose the other pair with both connected, chose it
-- with the first one gone, or only put the other one on.
local CHANGES = {
    ["the other pair chosen, both connected"] = function(s)
        s:connect(S.ADDRESS, S.OTHER)
        s.app:setSetting("bt_device_addr", S.OTHER)
        s.app:setSetting("bt_device_name", "Other Headphones")
        onOther(s)
    end,
    ["the other pair chosen, the first gone"] = function(s)
        s:connect(S.OTHER)
        s.app:setSetting("bt_device_addr", S.OTHER)
        s.app:setSetting("bt_device_name", "Other Headphones")
        onOther(s)
    end,
    ["only the other pair connected"] = function(s)
        s:connect(S.OTHER)
        s.on, s.asks, s.asked = S.OTHER, S.ADDRESS, {}
    end,
    ["only the other pair connected, the first one's output still listed"] = function(s)
        s:connect(S.OTHER)
        s.still_listed = {S.ADDRESS, S.OTHER}
        s.on, s.asks, s.asked = S.OTHER, S.ADDRESS, {}
    end,
}
W.case("another pair of headphones: every kind of start is heard on it", function()
    for how, change in pairs(CHANGES) do
        for _, kind in ipairs(KINDS) do
            local s, id, at = startOf(kind, nil, change)
            starts(s, id, at, kind .. ", " .. how)
            eq(s.volumes[S.ADDRESS] .. " " .. s.volumes[S.OTHER], "37 62", kind .. ", " .. how .. ", volumes")
            -- Its own buttons work, and change its own volume.
            eq(s.opened[#s.opened], S.nodeOf(s.on), kind .. ", " .. how .. ", its buttons")
            assert(s:press(115), "Volume up reaches the plugin")
            s:run(1)
            assert(s.volumes[S.OTHER] > 62, kind .. ", " .. how .. ": Volume up")
            eq(s.volumes[S.ADDRESS], 37, kind .. ", " .. how .. ", the other pair's volume")
            noErrors(s)
        end
    end
    -- And the saved pair, when another one is connected too.
    for _, kind in ipairs(KINDS) do
        local s, id, at = startOf(kind, nil, function(s) s:connect(S.OTHER, S.ADDRESS) end)
        starts(s, id, at, kind .. ", the saved pair, listed second")
    end
end)

W.case("another pair of headphones between two starts, and back", function()
    for how, change in pairs(CHANGES) do
        -- When the pair goes while it plays, the app pauses instead
        -- (kobo-output-loss.lua): then the change comes after Stop.
        for _, second in ipairs(how == "the other pair chosen, both connected"
                and {"Stop, then Play", "a double tap", "a part change", "Skip"} or {"Stop, then Play"}) do
            local s = S.session{saved = second == "a part change" and {audio = ONE, pos = from("b11"), cue = "b11"} or A8,
                page = 2}
            go(s); s:run(3)
            for _, turn in ipairs{"to the other pair", "back"} do
                local what = second .. ", " .. how .. ", " .. turn
                if second == "Stop, then Play" then s.app:stopReadAlong(); s:run(0.5) end
                s:mark()
                if turn == "back" then
                    s:connect(S.ADDRESS)
                    s.still_listed = nil
                    s.app:setSetting("bt_device_addr", S.ADDRESS)
                    s.app:setSetting("bt_device_name", "Invented Headset")
                    s.on, s.asks, s.asked, s.also = S.ADDRESS, nil, {}, nil
                else
                    change(s)
                end
                local at = s:heard()
                if second == "Stop, then Play" then
                    s.after_stop = #s.streams + 1
                    go(s); s:run(0.5)
                    local _, cue = s:heard()
                    playing(s, cue.id, at, what)
                elseif second == "a double tap" then
                    s:doubleTap("a4"); s:run(1.5)
                    playing(s, "a4", nil, what)
                elseif second == "a part change" and turn == "to the other pair" then
                    for _ = 1, 10 do if #s.streams < s.first_stream then s:run(0.5) end end
                    s:run(1)
                    playing(s, "b13", nil, what)
                else
                    s:tapPlayer("forward"); s:run(1.5)
                    eq(#s.streams, s.first_stream, what .. ", streams")
                    eq(s.streams[#s.streams].output, S.sinkOf(s.on), what .. ", output")
                    eq(s.ms.playback_bar.volume_pct, s.volumes[s.on], what .. ", the player's volume")
                end
                noErrors(s)
            end
        end
    end
end)

W.case("another pair of headphones during a pause: Play goes on there, where it paused", function()
    -- The same pair: the paused command itself goes on, and nothing starts.
    local s = S.session{saved = A8, page = 2}
    go(s); s:run(3)
    s:playTap(); s:run(5)
    eq(s.streams[1].process.stopped, true, "the command while paused")
    s:playTap(); s:run(1)
    streams(s, "a8", IN_A8, "the same pair")
    eq(s.ms.state, "playing", "the same pair, session")

    for how, change in pairs(CHANGES) do
        for _, by in ipairs{"the player", "a headphone button", "a double tap"} do
            local what = how .. ", Play by " .. by
            s = S.session{saved = A8, page = 2}
            go(s); s:run(3)
            s:playTap(); s:run(1)
            local paused, cue = s:heard()
            change(s)
            s:run(5)
            s:mark()
            s.after_pause = by ~= "a double tap" and #s.streams + 1 or nil
            if by == "the player" then s:playTap()
            elseif by == "a headphone button" then assert(s:press(164), what .. ": the button reaches the plugin")
            else s:doubleTap("a6") end
            s:run(0.6)
            local target = by == "a double tap" and "a6" or cue.id
            local _, heard = s:heard()
            playing(s, target, by ~= "a double tap" and paused or nil, what, nil, heard.id)
            eq(s:count("notice"), 0, what .. ", notices")
            noErrors(s)
        end
    end
end)

-- A speed change ---------------------------------------------------------------------------
W.case("a speed change: the audio starts again at the new speed, where it was", function()
    local s = startOf("saved timing")
    s:mark()
    s.ms:setSpeed(1.6)
    assert(s:expectSpeed(1.6, 1.3, "the change"))
    eq(s:count("audio starts"), 1, "audio started by the change")
end)

-- The settings ------------------------------------------------------------------------------
-- Every start, Cancel and error above also compares all the plugin's
-- settings, field by field, with two other books and an audio file in them.
W.case("50 reading positions are kept: a start drops the oldest one over that, and no other", function()
    for _, others in ipairs{49, 50} do
        local places = {}
        for i = 1, others do
            places[string.format("pos_0c0c%04d", i)] = {path = "/books/" .. i .. ".epub", audio_path = "/c/" .. i,
                position = i + 0.25, chapter_title = "Chapter " .. i, fragment_id = "s" .. i, text_doc = "c1.xhtml",
                timestamp = 1700000000 + (i * 7) % 51} -- the oldest is neither the first nor the last
        end
        local oldest
        for name, p in pairs(places) do if not oldest or p.timestamp < places[oldest].timestamp then oldest = name end end
        local s = S.session{settings = {aligned_positions = places}}
        if others == 50 then s.also = function(want) want.aligned_positions[oldest] = nil end end
        go(s); s:run(0.5)
        starts(s, "a1", nil, others .. " other books")
        noErrors(s)
    end
end)

-- Two chapters whose sentences have the same names -----------------------------------------
-- A real book counts the sentences of every chapter file from the same name.
-- Here the two chapters also run through the same times, each in an audio
-- file of its own: only the chapter file tells their sentences apart.
local TWINS
do
    local function chapter(letter, doc, page, durations)
        local cues = {}
        for i, dur in ipairs(durations) do
            cues[i] = {id = letter .. i, frag = "s" .. i, dur = dur, doc = doc, page = page + math.floor((i - 1) / 4)}
        end
        return cues
    end
    TWINS = W.book{
        {path = ONE, cues = chapter("m", "c1.xhtml", 1, {2.437, 3.118, 2.709, 2.843, 3.521, 2.264, 3.3, 2.9})},
        {path = TWO, cues = chapter("n", "c2.xhtml", 4, {2.537, 3.018, 2.609, 2.943, 3.421, 2.364, 3.2, 2.8})},
    }
end
W.case("two chapters with the same sentence names: every start plays its own chapter's", function()
    local AT = 13.004
    for _, c in ipairs{{file = ONE, id = "m5", tap = "m6", first = "m1", page = 2, start = 1},
            {file = TWO, id = "n5", tap = "n6", first = "n1", page = 5, start = 4}} do
        local cue = TWINS.cue_by_id[c.id]
        assert(AT > cue.start_time and AT < cue.end_time, "13 s is in the fifth sentence of both")
        local function session(o)
            o = o or {}
            o.book, o.page = TWINS, o.page or c.page
            if o.saved ~= false then o.saved = {audio = c.file, pos = AT, cue = c.id} else o.saved = nil end
            return S.session(o)
        end
        -- The page shown at Play is the other chapter's: the position decides.
        local away = c.start == 1 and 4 or 1
        for _, kind in ipairs(KINDS) do
            local s = session{page = kind ~= "double tap" and away or nil, cached = kind ~= "no saved timing"}
            if kind == "already prepared" then prepare(s) end
            go(s, kind == "double tap" and kind or kind == "already prepared" and "tap" or "start", c.tap)
            s:run(0.5)
            if kind == "no saved timing" then s.workers[1]:finish(); s:run(0.5) end
            local what = kind .. ", " .. c.id
            if kind == "double tap" then starts(s, c.tap, nil, what) else starts(s, c.id, AT, what) end
            eq(s.page, c.page, what .. ", page")
            noErrors(s)
        end
        -- A double tap during the cold load.
        local s = session{cached = false}
        go(s); s:run(1)
        s:doubleTap(c.tap); tick(s)
        s.workers[1]:finish(); s:run(0.5)
        starts(s, c.tap, nil, "a double tap during the cold load, " .. c.tap)
        -- The page's first sentence, with nothing saved.
        s = session{saved = false, page = c.start}
        go(s); s:run(0.5)
        starts(s, c.first, nil, "the page's first sentence, " .. c.first)
        -- Play narration from here, on a word named by its place in the file.
        s = session()
        s.app:_playAfterSelectionCloses(s:word(c.tap, nil, true))
        s:run(0.3)
        s.asked_at = W.now()
        s:run(0.5)
        starts(s, c.tap, nil, "Play narration from here, " .. c.tap)
        -- Repositioning, in this chapter and to the other one's twin.
        local other = c.start == 1 and "n" or "m"
        for _, id in ipairs{c.id:sub(1, 1) .. "4", other .. "4"} do
            s = session()
            go(s); s:run(1)
            s:mark()
            s:doubleTap(id); s:run(1)
            playing(s, id, nil, "repositioning from " .. c.id .. " to " .. id)
            noErrors(s)
        end
        -- Play after Stop.
        s = session()
        go(s); s:run(1)
        s.app:stopReadAlong(); s:run(0.5)
        local stopped = s:heard()
        eq(s:savedPosition(), string.format("%s at %.3f, %s", c.file, stopped, c.id), "saved by Stop")
        stoppedAt(s, stopped, c.id, "after Stop in " .. c.id)
        s:mark()
        s.after_stop = 2
        s:turnTo(away)
        go(s); s:run(0.5)
        playing(s, c.id, stopped, "Play after Stop, " .. c.id)
        noErrors(s)
    end
    -- With the places in the book that an earlier session found and kept.
    local before = S.session{book = TWINS, page = 2, saved = {audio = ONE, pos = AT, cue = "m5"}}
    go(before); before:run(1)
    before:doubleTap("n5"); before:run(1)
    before.app:stopReadAlong()
    before.app:onFlushSettings()
    local kept = before.places_on_disk and before.places_on_disk[S.BOOK]
    for _, name in ipairs{"OPS/text/c1.xhtml#s5", "OPS/text/c2.xhtml#s5"} do
        assert(kept and kept[name], "no place kept for " .. name)
    end
    for id, c in pairs{m5 = {ONE, 5, 2}, n5 = {TWO, 2, 5}} do
        local s = S.session{book = TWINS, places = before.places_on_disk, page = c[2], saved = {audio = c[1], pos = AT, cue = id}}
        go(s); s:run(0.5)
        starts(s, id, AT, "with the places kept, " .. id)
        eq(s.page, c[3], "with the places kept, " .. id .. ", page")
        noErrors(s)
    end
    -- And the part change between them.
    local s = S.session{book = TWINS, page = 2, saved = {audio = ONE, pos = TWINS.by_path[ONE].duration - 2, cue = "m8"}}
    go(s); s:run(1)
    s:mark()
    s:run(2)
    playing(s, "n1", nil, "the part change")
    noErrors(s)
end)

-- The book's file -------------------------------------------------------------------------
-- The other cases are given the timing. Here the app's own parser and worker
-- read it from a real file, in the layout of Storyteller's.
W.case("a real file: the app's own parser and worker, then its saved timing", function()
    local file = W.tmp .. "/An Invented Book.epub"
    local key = S.Audiobook:_getAudioPositionKey(file)
    local function session(o)
        o = o or {}
        o.on_disk, o.path, o.key = true, file, key
        return S.session(o)
    end
    local s = session()
    s.worker_s = 3.2
    local played = W.now()
    go(s); s:run(1)
    -- Its folder; its two audio files stay in the book until the timing is read.
    eq(s:count("command run: mkdir") .. s:count("command run: unzip"), "10", "the worker's commands")
    -- What the worker says of its progress, at the app's first look at it.
    expect({events = function() return {s.log[#s.log - 1].what, s.log[#s.log].what} end},
        {"player says: Loading 1 / 2", "player says: Loading 2 / 2"}, "while the worker runs")
    while #s.log > 7 do table.remove(s.log) end
    expect(s, {NOTICE, "output checked", "partial files removed", "player shown", ROOM,
        "player says: Loading audiobook…", "notice closed"}, "until the worker runs")
    eq(#s.streams, 0, "audio while it loads")
    s:run(3.2)
    -- The worker is looked at twice a second.
    eq(#s.streams, 1, "streams")
    within(s.streams[1].spawned_at - played - 3.2, 0.52, "audio after the worker ended")
    s.asked_at = s.streams[1].spawned_at
    s:run(0.2)
    local _, heard = s:heard()
    playing(s, "a1", nil, "no saved timing", nil, heard.id)
    saved(s, "a1", nil, "no saved timing")
    noErrors(s)

    -- What it read is what the other cases are given.
    local parser = s.Parser:new()
    local got = parser:loadFromEpub(file, S.root:gsub("/$", ""), nil, true)
    S.same(got, s.readTiming(), "the timing")
    S.same(parser._spine_hrefs, s.spine, "the chapter files")
    S.same(parser._chapter_titles, s.titles, "the chapters' titles")

    -- From now on its timing is saved: every other start.
    for _, kind in ipairs{"saved timing", "already prepared", "double tap", "Play narration from here"} do
        s = session{page = 2, saved = {audio = s.book.parts[1].path, pos = IN_A8, cue = "a8"}}
        if kind == "already prepared" then prepare(s) end
        if kind == "Play narration from here" then
            s.app:_playAfterSelectionCloses(s:word("a6", nil, true)); s:run(0.3)
            s.asked_at = W.now()
        elseif kind == "double tap" then
            s.asked_at = W.now()
            s.app:startAlignedAudioFromSelection(s:word("a6", true, true)) -- by its place in the file
        else
            go(s, kind == "already prepared" and "tap" or "start")
        end
        s:run(0.5)
        local own = kind == "saved timing" or kind == "already prepared"
        starts(s, own and "a8" or "a6", own and IN_A8 or nil, "from the file, " .. kind)
        eq(next(s.helpers) and s.helpers[next(s.helpers)].pipe, nil, kind .. ", a worker")
        noErrors(s)
    end
end)

-- The first sentence and its highlight ---------------------------------------------
W.case("the first sentence is the page's first one", function()
    -- a8 runs from page 2 onto page 3, where a9 is the first to start.
    for page, id in pairs{[1] = "a1", [2] = "a5", [3] = "a9", [4] = "b1", [6] = "b9", [7] = "b13", [8] = "b17"} do
        local s = S.session{page = page}
        go(s); s:run(0.5)
        eq(s.page, page, "page kept")
        starts(s, id, nil, "page " .. page)
        noErrors(s)
    end
end)

W.case("a page where no sentence starts: the one running onto it", function()
    local book = W.book{
        {path = ONE, cues = {{id = "a1", dur = 3, doc = "c1.xhtml", page = 1},
            {id = "a2", dur = 9, doc = "c1.xhtml", page = 1, page_to = 2},
            {id = "a3", dur = 3, doc = "c1.xhtml", page = 3}}},
        {path = TWO, cues = {{id = "b1", dur = 3, doc = "c2.xhtml", page = 4}}},
    }
    local s = S.session{book = book, page = 2}
    go(s); s:run(0.5)
    -- It plays from its beginning, so the page goes back to where it starts.
    eq(s.page, 1, "page")
    starts(s, "a2", nil, "page 2")
    noErrors(s)
end)

-- A page can need a moment after it is turned before its lines are known.
W.case("a page that settles late has its highlight 0.3 s after it turned", function()
    for _, kind in ipairs{"saved timing", "no saved timing", "double tap"} do
        local s = S.session{saved = A8, page = 5, cached = kind ~= "no saved timing"}
        s.settles = 0.2
        go(s, kind, "a6"); s:run(0.5)
        if kind == "no saved timing" then s.workers[1]:finish(); s:run(0.5) end
        local id = kind == "double tap" and "a6" or "a8"
        playing(s, id, id == "a8" and IN_A8 or nil, kind)
        local lit = s.streams[1].lit
        assert(lit > 0.19 and lit < 0.3101, kind .. ": highlight on the display after the audio: " .. lit)
        noErrors(s)
    end
end)

W.case("a reading position over 10 s wins over the page", function()
    local cases = {
        {saved = {audio = ONE, pos = 19, cue = "a8"}, id = "a8", at = 19, page = 2, what = "saved cue"},
        {saved = {audio = ONE, pos = 19}, id = "a8", at = 19, page = 2, what = "time only"},
        {saved = {audio = TWO, pos = 12, cue = "b17"}, id = "b17", at = 12, page = 8, what = "second part"},
        {saved = {audio = ONE, pos = 10, cue = "a4"}, id = "a9", page = 3, what = "10 s or less: the page"},
        {saved = {audio = ONE, pos = 10.2, cue = "a5"}, id = "a5", at = 10.2, page = 2, what = "just over 10 s"},
    }
    for _, c in ipairs(cases) do
        local s = S.session{saved = c.saved, page = 3}
        go(s); s:run(0.5)
        eq(s.page, c.page, c.what .. ", page")
        starts(s, c.id, c.at, c.what)
        noErrors(s)
    end
end)

-- The names are written out as today's app makes them. An app that looks
-- elsewhere loses the place of every reader who has one saved.
W.case("a saved reading position is found under the name it was saved with", function()
    for path, key in pairs{
        ["/books/invented.epub"] = "pos_1efc0898",
        ["/mnt/onboard/a.epub"] = "pos_bbc5b9e1",
        ["/mnt/onboard/invented-56.epub"] = "pos_00a52fb5",
        ["/mnt/onboard/Invented Author/An Invented Book.epub"] = "pos_6edb7f56",
        ["/mnt/onboard/Autora Inventada/Canción número 1.epub"] = "pos_38cddfe6",
    } do
        for _, kind in ipairs{"saved timing", "already prepared"} do
            local s = S.session{path = path, key = key, saved = A8, page = 5}
            local what = path .. ", " .. kind
            if kind == "already prepared" then
                prepare(s)
                go(s, "tap")
            else
                go(s)
            end
            s:run(0.5)
            starts(s, "a8", IN_A8, what)
            -- And it is the only one kept: no second name for the same book.
            local names = {}
            for name, position in pairs(s.settings.aligned_positions) do
                if position.path == path then names[#names + 1] = name end
            end
            eq(table.concat(names, ", "), key, what .. ", its names in the settings")
            noErrors(s)
        end
    end
end)

W.case("a double tap starts at the tapped sentence, over any reading position", function()
    for _, id in ipairs{"a3", "a8", "b2", "b14"} do
        local e = BOOK.cue_by_id[id]
        local s = S.session{saved = {audio = ONE, pos = 40, cue = "b2"}, page = e.page}
        go(s, "double tap", id); s:run(0.5)
        eq(s.page, e.page, "page")
        starts(s, id, nil, "double tap " .. id)
        noErrors(s)
    end
end)

W.case("after a cold load: the page now shown, if it was turned", function()
    local saved = A8
    local s = cold{saved = saved}
    s.workers[1]:finish(); s:run(0.5)
    starts(s, "a8", IN_A8, "not turned: the reading position")

    s = cold{saved = saved}
    s:turnTo(5)
    s.workers[1]:finish(); s:run(0.5)
    eq(s.page, 5, "page")
    starts(s, "b5", nil, "turned: the page")

    -- A tapped word stays the reader's choice after a page turn.
    s = S.session{cached = false}
    go(s, "double tap", "a3"); s:run(1)
    s:turnTo(5)
    s.workers[1]:finish(); s:run(0.5)
    eq(s.page, 1, "page")
    starts(s, "a3", nil, "tapped, then turned")
    noErrors(s)
end)

W.case("the seek 0.8 s after a start does not run when the start is right", function()
    for _, id in ipairs{"a3", "b14"} do
        local s = S.session{page = BOOK.cue_by_id[id].page}
        go(s, "double tap", id); s:run(3)
        eq(s:count("seek to"), 0, id .. ", seeks")
        eq(#s.streams, 1, id .. ", streams")
        noErrors(s)
    end
end)

-- Repositioning and part changes ------------------------------------------------------
local function quiet(s, what)
    local turned -- when the page turned, if it did
    for _, e in ipairs(s.log) do if e.what:match("^page %d") then turned = e.t end end
    eq(s:count("notice shown"), 0, what .. ", notices")
    eq(#s.messages, 0, what .. ", messages")
    eq(s:loadingText(), nil, what .. ", loading line")
    for _, r in ipairs(s.refreshes) do
        assert(r.mode ~= "full" and r.mode ~= "flashui" and r.mode ~= "flashpartial",
            what .. ": asked for " .. tostring(r.mode) .. " on " .. tostring(r.widget))
        -- Without a region it is the whole display: only as the page turns.
        assert(r.region or (r.mode == "partial" and r.t == turned),
            string.format("%s: a refresh (%s) of the whole display", what, tostring(r.mode)))
    end
    noErrors(s)
end
local function live(opts)
    local s = S.session(opts)
    go(s); s:run(3)
    s:mark()
    return s
end

W.case("repositioning: no notice, no full refresh, one restart", function()
    for _, state in ipairs{"playing", "paused"} do
        for _, id in ipairs{"a4", "a6", "b14"} do -- this page, the next page, another part
            local s = live()
            if state == "paused" then s.ms:pause(); s:run(0.5); s:mark() end
            local streams, what = #s.streams, state .. ", double tap " .. id
            s:doubleTap(id); s:run(1.5)
            quiet(s, what)
            eq(#s.streams, streams + 1, what .. ", restarts")
            eq(s:count("player shown") + s:count("player hidden"), 0, what .. ", player")
            playing(s, id, nil, what)
            prompt(s, 0, what)
            eq(s:savedPosition(), string.format("%s at %.3f, no sentence", s.book.cue_by_id[id].audio_path,
                s.book.cue_by_id[id].start_time), what .. ", reading position saved")
        end
    end
end)

W.case("a double tap brings the highlight back after the reader browsed away", function()
    for _, state in ipairs{"playing", "paused", "stopped"} do
        for _, form in ipairs(FORMS) do
            local s = live{form = form, settings = {keep_media_overlay_bar = true}}
            local bar = s.ms.playback_bar
            s:turnTo(3); s:run(0.5)
            local what = form .. " player, " .. state
            eq(s:shownHighlight() .. s:shownPage(), "none3", what .. ", the page the reader went to")
            eq(bar._return_hint_active, true, what .. ", Return to narration")
            if state == "paused" then s.ms:pause(); s:run(0.5) end
            if state == "stopped" then s.ms:stop(); s:run(0.5); s.after_stop = 2 end
            s:mark()
            if state == "stopped" then go(s, "double tap", "a10") else s:doubleTap("a10") end
            s:run(1.5)
            playing(s, "a10", nil, what)
            prompt(s, 0, what)
            eq(bar, s.ms.playback_bar, what .. ", the player")
            eq(bar._return_hint_active, false, what .. ", Return to narration after the double tap")
            noErrors(s)
        end
    end
end)

W.case("repositioning when the output is gone: the message, and no highlight left", function()
    for _, state in ipairs{"playing", "paused"} do
        local s = live()
        if state == "paused" then s.ms:pause(); s:run(0.5) end
        s.lost = true
        s:mark()
        s:doubleTap("a4"); s:run(1)
        eq(table.concat(s.messages, "|"),
            "Audio playback failed: Reconnecting the audio device. Try Play again once connected.", state)
        eq(#s.streams, 1, state .. ", streams")
        eq(s.streams[1].process.ended, true, state .. ", the process before")
        eq(s:shownHighlight(), "none", state .. ", highlight on the display")
        eq(s.ms.state, "stopped", state .. ", session")
        eq(s.ms.playback_bar, nil, state .. ", the player is gone")
        -- The tapped sentence never played.
        settingsAre(s, s.book.cue_by_id.a1, from("a1"), state)
        noErrors(s)
    end
end)

W.case("a part change: no notice, no full refresh, the next part from its start", function()
    local s = live()
    s:doubleTap("b12") -- the last cue of the first part
    s:run(1.5)
    s:mark()
    s:run(3)
    quiet(s, "part change")
    -- The page turns to the next part when its first sentence is marked.
    expect(s, {"audio file loaded: " .. TWO, audio(TWO, 0),
        "page 7", "highlight b13"})
    playing(s, "b13", nil, "part change")
    within(s.streams[#s.streams].lit, 0.05, "its highlight on the display after the audio")
end)

W.case("the next part, or the end, within half a second of the last sentence", function()
    for left = 2.01, 2.5, 0.07 do
        -- After the last part the book ends; with Loop, on as it comes, it
        -- begins again.
        for _, c in ipairs{{file = ONE, next = "b13"}, {file = TWO, loop = true, next = "a1"}, {file = TWO}} do
            local at = BOOK.by_path[c.file].duration - left
            local s = S.session{saved = {audio = c.file, pos = at}}
            go(s); s:run(1)
            if not c.next then s.ms.loop_enabled = false end
            local first = s.streams[1]
            local ends = first.spawned_at + left
            local what = string.format("%s, %.2f s from its end", c.file, left)
            s:mark()
            s:run(ends - W.now())
            assert(math.abs(first.heard_to - BOOK.by_path[c.file].duration) < 0.011, what .. ": heard to its end")
            local waited = 0
            while waited < 3 and #s.streams == 1 and s.ms.state == "playing" do
                tick(s)
                waited = W.now() - ends
            end
            within(waited, LOOK, what .. ": what follows, after the last sentence")
            if c.next then
                s:run(0.1)
                playing(s, c.next, 0, what .. ", the next part")
            else
                eq(s.ms.state, "stopped", what .. ", session at the end of the book")
                eq(#s.messages, 0, what .. ", messages")
            end
            noErrors(s)
        end
    end
end)

-- Regressions at the start of narration
W.case("a second double tap within 0.8 s keeps the second sentence", function()
    local s = S.session()
    go(s, "double tap", "a3"); s:run(0.4)
    s:doubleTap("a6"); s:run(0.3)
    playing(s, "a6", nil, "the second tap starts its sentence", {"a3"})
    s:mark()
    s:run(1.2)
    eq(s:count("seek to"), 0, "no late seek")
    local _, heard = s:heard()
    eq(heard.id, "a6", "the sentence heard")
    eq(s:shownPage(), 2, "the page shown")
    eq(s:shownHighlight(), "a6", "the sentence marked")
    local seeks = 0
    for _, r in ipairs(s.refreshes) do
        if r.widget == "all" and r.mode == "ui" and not r.region then seeks = seeks + 1 end
    end
    eq(seeks, 0, "the seek's refreshes of the whole display")
    noErrors(s)
end)

W.case("a stale saved cue yields to the saved time on the first page", function()
    local saved = {audio = ONE, pos = 19, cue = "a2"} -- 19 s is in a8, on page 2
    local s = S.session{saved = saved, page = 3}
    go(s); s:run(0.5)
    local _, heard = s:heard()
    eq(heard.id, "a8", "the sentence heard")
    eq(s:count("highlight a2"), 0, "never mark the stale cue")
    eq(s:shownHighlight(), "a8", "the first highlight")
    eq(s:shownPage(), 2, "the page shown")
    s:run(2.5)
    eq(s:shownHighlight(), "a9", "right again from the next sentence")

    s = S.session{saved = saved, page = 2}
    prepare(s)
    go(s, "tap"); s:run(0.5)
    starts(s, "a8", 19, "the same position, prepared first")
    noErrors(s)
end)

W.case("a position saved without its sentence keeps its chapter title", function()
    local saved_ = {audio = ONE, pos = 19, title = "Chapter One"}
    local s = S.session{saved = saved_, page = 2}
    go(s); s:run(0.5)
    starts(s, "a8", 19, "the first Play")

    s = S.session{saved = saved_, page = 2}
    prepare(s)
    go(s, "tap"); s:run(0.5)
    starts(s, "a8", 19, "the same position, prepared first")
    noErrors(s)
end)

W.case("Play after the audio failed continues where it failed", function()
    local s = S.session{saved = A8, page = 2}
    go(s); s:run(9.2)
    local reached, cue = s:heard()
    s:audioFails("headphones"); s:run(0.6)
    eq(s:heard(), reached, "no sound while the failure is being detected")
    eq(cue.id, "a11", "the sentence reached")
    assert(reached > IN_A8 + 9, "and the time")
    settingsAre(s, cue, reached, "after the failure", true)
    s:mark()
    s.after_stop = 2
    go(s); s:run(0.5)
    playing(s, "a11", reached, "the next Play")
    noErrors(s)
end)

W.case("Play narration from here uses the selected chapter for repeated names", function()
    for _, tapped in ipairs{"m6", "n6"} do
        local s = S.session{book = TWINS, page = TWINS.cue_by_id[tapped].page}
        s.app:_playAfterSelectionCloses(s:word(tapped)); s:run(0.3)
        s.asked_at = W.now()
        s:run(0.5)
        starts(s, tapped, nil, "Play narration from here on " .. tapped)
        noErrors(s)
    end
    local s = S.session{book = TWINS, page = 5}
    go(s, "double tap", "n6"); s:run(0.5)
    starts(s, "n6", nil, "a double tap on n6")
    noErrors(s)
end)

W.case("a second double tap on another part keeps the second time", function()
    local s = S.session{page = 6}
    go(s, "double tap", "b9"); s:run(0.4) -- 51.9 s into the first part; the second lasts 21.3 s
    s:turnTo(7)
    s:doubleTap("b14"); s:run(0.3)
    playing(s, "b14", nil, "the second tap starts its sentence", {"b9"})
    s:mark()
    s:run(1.2)
    eq(s:count("seek to"), 0, "no late seek across parts")
    eq(#s.streams, 2, "no third stream")
    local _, heard = s:heard()
    eq(heard.id, "b14", "the sentence heard")
    eq(s:shownHighlight(), "b14", "the sentence marked")
    noErrors(s)
end)

W.case("the player shows the chosen chapter and time in the first second", function()
    local function shows(s, id, at, chapter, time, what)
        s:run(0.9)
        playing(s, id, at, what)
        eq(s.ms.playback_bar.chapter_title, chapter, what .. ", chapter")
        eq(string.format("%.2f", s.ms.playback_bar._clock_pos), string.format("%.2f", time), what .. ", time")
        s:run(0.2)
        player(s, what .. ", from the second on")
    end
    local IN_B2 = 35.1
    local B2 = {audio = ONE, pos = IN_B2, cue = "b2"}
    local s = S.session{saved = B2, page = 4}
    go(s)
    shows(s, "b2", IN_B2, "Chapter Two", IN_B2 - from("b1"), "saved timing (it is 3.3 s into Chapter Two)")

    s = S.session{saved = B2, page = 4}
    prepare(s)
    go(s, "tap")
    shows(s, "b2", IN_B2, "Chapter Two", IN_B2 - from("b1"), "already prepared")
    noErrors(s)
end)

W.case("a sentence on the next page within 2 s of the start turns the page", function()
    for _, c in ipairs{{before = 0.6}, {before = 2.2}} do
        local at = from("b1") - c.before -- in a12, the last sentence of page 3
        local s = S.session{saved = {audio = ONE, pos = at, cue = "a12"}, page = 3}
        go(s); s:run(0.5)
        playing(s, "a12", at, "the sentence before")
        s:run(c.before + 1.4)
        local _, heard, page = s:heard()
        eq(heard.id .. page, "b14", "the sentence heard and its page")
        eq(s:shownPage(), 4, "the page shown (it should be 4)")
        eq(s:shownHighlight(), "b1", "highlight on the display (it should be b1)")
        s:run(1)
        eq(s:shownHighlight() .. s:shownPage(), "b24", "right from the sentence after")
        noErrors(s)
    end
end)

W.case("Play after Stop continues at the mark when the player stays on the page", function()
    for _, c in ipairs{{played = 5, stopped = "a10"}, {played = 1, stopped = "a8"}} do
        local s = S.session{saved = A8, page = 2, settings = {keep_media_overlay_bar = true}}
        go(s); s:run(c.played)
        s.app:stopReadAlong()
        s:run(1)
        local stopped = s:heard()
        eq(s:savedPosition(), string.format("%s at %.3f, %s", ONE, stopped, c.stopped),
            "reading position saved by Stop")
        stoppedAt(s, stopped, c.stopped, "Stop with the player kept, in " .. c.stopped)
        s:mark()
        s.after_stop = 2
        go(s, "tap"); s:run(0.5)
        if c.played > 1 then
            local shown = s.ms.playback_bar._clock_pos
            assert(shown > stopped - 1.01 and shown <= stopped, "the player's time in the first second: " .. shown)
        end
        s:run(0.6)
        local what = "Play after Stop in " .. c.stopped
        local _, heard = s:heard()
        playing(s, c.stopped, stopped, what, nil, heard.id)
        noErrors(s)
    end
end)

W.case("a second selection before the first sheet closes wins", function()
    local s = S.session()
    s.app:_playAfterSelectionCloses(s:word("a2"))
    s:run(0.1)
    s.app:_playAfterSelectionCloses(s:word("a4"))
    s:run(0.3)
    s.asked_at = W.now()
    s:run(0.5)
    starts(s, "a4", nil, "only the second selection")
    noErrors(s)
end)

W.case("a double tap cancels a selection still waiting for its sheet", function()
    local s = S.session()
    s.app:_playAfterSelectionCloses(s:word("a2"))
    s:run(0.1)
    go(s, "double tap", "a4")
    s:run(0.5)
    starts(s, "a4", nil, "only the double tap")
    noErrors(s)
end)

W.case("Stop cancels a selection still waiting for its sheet", function()
    local s = S.session{saved = A8}
    s.app:_playAfterSelectionCloses(s:word("a2"))
    s:run(0.1)
    s.app:stopReadAlong()
    s:run(1)
    eq(#s.streams, 0, "no late start")
    settingsAre(s, nil, nil, "no change after Stop")
    noErrors(s)
end)

W.case("a stale cue from another part cannot move the saved time there", function()
    local s = S.session{book = TWINS, saved = {audio = TWO, pos = 13, cue = "m5"}, page = 2}
    go(s); s:run(0.5)
    starts(s, "n5", 13, "the saved part")
    noErrors(s)
end)

W.case("sleep and closing the book keep the audible mark for the next open", function()
    for _, how in ipairs{"sleep", "close"} do
        local s = S.session{saved = A8, page = 2}
        go(s); s:run(5)
        if how == "sleep" then
            s.app._powerOffBluetoothForSleep = function() end
            s.app:onSuspend()
        else
            s.app:onCloseDocument()
        end
        local at, cue = s:heard()
        eq(s.position_on_disk, string.format("%s at %.3f, %s", ONE, at, cue.id), how)
        noErrors(s)
        local pos, _, path = s.app:_getSavedAlignedPosition(s.path)
        local reopened = S.session{saved = {audio = path, pos = pos, cue = cue.id}, page = 1}
        go(reopened); reopened:run(0.5)
        starts(reopened, cue.id, at, how .. ", next open")
        noErrors(reopened)
    end
end)

W.case("a missing final sample cannot replace a later Reading position", function()
    local s = S.session{saved = A8, page = 2}
    go(s); s:run(5)
    local at, cue = s:heard()
    s.app:_saveCurrentAlignedProgress()
    s.engine.getPosition = function() error("clock unavailable") end
    s.app:stopReadAlong()
    eq(s.position_on_disk, string.format("%s at %.3f, %s", ONE, at, cue.id), "keep the last mark")
    noErrors(s)
end)

W.case("a saved cue just before the chapter boundary stays in its chapter", function()
    local at = from("b1") - 0.6
    local s = S.session{saved = {audio = ONE, pos = at, cue = "b1"}, page = 4}
    go(s); s:run(0.2)
    playing(s, "a12", at, "before the chapter boundary")
    eq(s:shownPage(), 3, "the chapter before")
    saved(s, "a12", at, "the chapter before")
    noErrors(s)
end)

W.case("a second double tap after 0.8 s stays where it was tapped", function()
    local s = S.session()
    go(s, "double tap", "a3"); s:run(0.9)
    s:doubleTap("a6"); s:run(2)
    eq(s:count("seek to"), 0, "seeks")
    playing(s, "a6", nil, "the second tap", {"a3"})
    prompt(s, 0, "the second tap")
    noErrors(s)
end)

W.case("a restart crosses back into the former chapter before the first poll", function()
    local s = S.session{saved = {audio = ONE, pos = 35.1, cue = "b2"}, page = 4,
        settings = {playback_speed = 2.7}}
    go(s); s:run(1.2)
    player(s, "Chapter Two")
    s:mark()
    s:doubleTap("a12"); s:run(0.1)
    playing(s, "a12", nil, "last cue in Chapter One")
    s:run(1)
    eq(s:shownHighlight(), "b1", "next chapter")
    player(s, "Chapter Two again")
    noErrors(s)
end)

-- Times without a cue, the end of narration, and chapter files with one name -------------
-- A real recording has holes between its cues, music before the first one, and
-- parts whose first cue starts late. Here Chapter One begins 15 s into its
-- audio file, and Chapter Two 0.6 s into the next one, which ends 0.4 s after
-- its last cue. Between the two pages of each chapter is a hole of 0.25 s, and
-- before each third cue one of 0.02 s.
local HOLES
do
    local function chapter(letter, doc, page, late)
        local cues = {}
        for i, dur in ipairs{2.437, 3.118, 2.709, 2.843, 3.521, 2.264, 3.3, 2.9} do
            cues[i] = {id = letter .. i, frag = "s" .. i, dur = dur, doc = doc, page = page + math.floor((i - 1) / 4),
                gap = i == 1 and late or i == 3 and 0.02 or i == 5 and 0.25 or nil}
        end
        return cues
    end
    HOLES = W.book{
        {path = ONE, cues = chapter("m", "c1.xhtml", 1, 15)},
        {path = TWO, cues = chapter("n", "c2.xhtml", 4, 0.6), tail = 0.4},
    }
end
local IN_HOLE = {[ONE] = HOLES.cue_by_id.m5.start_time - 0.24, [TWO] = HOLES.cue_by_id.n5.start_time - 0.24}
local KEEP = {keep_media_overlay_bar = true}
-- Another session of the book, with what the one before left in the settings.
local function reopened(s, o)
    o.settings = {aligned_positions = S.copyOf(s.settings.aligned_positions),
        audio_positions = S.copyOf(s.settings.audio_positions),
        keep_media_overlay_bar = s.settings.keep_media_overlay_bar}
    return S.session(o)
end

W.case("a Reading position outside every cue keeps the page and the chapter of the last cue begun", function()
    for _, c in ipairs{{file = ONE, at = IN_HOLE[ONE], id = "m4", page = 1}, {file = TWO, at = IN_HOLE[TWO], id = "n4", page = 4},
            -- Before the first cue there is none: that one counts.
            {file = ONE, at = 12.004, id = "m1", page = 1},
            {file = ONE, at = HOLES.cue_by_id.m3.start_time - 0.01, id = "m2", page = 1}} do
        assert(c.at > 10, "a position that counts")
        local saved_ = {audio = c.file, pos = c.at, cue = c.id}
        for _, kind in ipairs{"saved timing", "no saved timing", "already prepared", "the sentence unknown"} do
            local what = kind .. string.format(", %s at %.2f", c.file, c.at)
            local s = S.session{book = HOLES, page = c.page, cached = kind ~= "no saved timing", settings = KEEP,
                saved = kind == "the sentence unknown" and {audio = c.file, pos = c.at} or saved_}
            if kind == "already prepared" then
                prepare(s)
                eq(s.page, c.page, what .. ", the page as the book opens")
                eq(s.ms.playback_bar.chapter_title, c.file == ONE and "Chapter One" or "Chapter Two", what .. ", the player's chapter")
            end
            go(s, kind == "already prepared" and "tap" or "start")
            if kind == "no saved timing" then s:run(1); s.workers[1]:finish() end
            s:run(0.5)
            local _, heard, page = s:heard()
            playing(s, c.id, c.at, what, nil, heard.id)
            saved(s, c.id, c.at, what)
            eq(s.page, page, what .. ", page")
            local marks = {}
            for _, e in ipairs(s.log) do
                local to, mark = e.what:match("^page (%d+)$"), e.what:match("^highlight ([mn]%d+)$")
                assert(not to or tonumber(to) == page, what .. ": the display went to page " .. tostring(to))
                marks[#marks + 1] = mark
            end
            eq(marks[1] == c.id or #marks == 1 and marks[1] == heard.id, true, what .. ", first highlight")
            noErrors(s)
        end
    end
end)

W.case("Stop between two cues, and Play in the next session, stay on the page", function()
    local s = S.session{book = HOLES, page = 1, saved = {audio = ONE, pos = IN_HOLE[ONE] - 1, cue = "m4"}}
    go(s); s:run(1.02)
    s.app:stopReadAlong(); s:run(0.5)
    local at, cue = s:heard()
    eq(cue.id, "m4", "the sentence before the hole")
    assert(at >= cue.end_time, "stopped in the hole")
    stoppedAt(s, at, "m4", "Stop in the hole")
    noErrors(s)
    s = reopened(s, {book = HOLES, page = 1})
    go(s); s:run(0.1)
    eq(s:shownHighlight() .. s.page, "m41", "the next session, in the hole")
    eq(s:count("page 2"), 0, "page turns in the hole")
    s:run(0.4)
    playing(s, "m4", at, "the next session", nil, "m5")
    eq(s.page, 2, "the next session, from the next sentence")
    noErrors(s)
end)

W.case("an audio part that opens a chapter late shows that chapter from its start", function()
    local function reach()
        local s = S.session{book = HOLES, page = 2, settings = KEEP,
            saved = {audio = ONE, pos = HOLES.by_path[ONE].duration - 1.5, cue = "m8"}}
        go(s); s:run(1.2)
        s:mark()
        s:run(0.7)
        local at, cue = s:heard()
        assert(cue.id == "n1" and at < cue.start_time, "before the part's first cue")
        return s, at
    end
    local s = reach()
    playing(s, "n1", 0, "the part change")
    eq(s.ms.playback_bar.chapter_title, "Chapter Two", "the chapter on the player")
    eq(s:shownPage(), 4, "the page")
    s:run(3)
    playing(s, "n1", 0, "in its second cue", nil, "n2")
    noErrors(s)

    local first = HOLES.cue_by_id.n1.start_time
    -- Back has nowhere to go: it is within half a second of the chapter's start.
    -- How far each goes from music has a case of its own, the next one.
    for control, most in pairs{forward = first + 15, back = 0} do
        s, at = reach()
        s:tapPlayer(control); s:run(0.6)
        local stream = s.streams[#s.streams]
        eq(stream.file, TWO, control .. " 15 s, the part")
        assert(stream.start <= most + 0.01 and (control == "back" or stream.start > at + 14.9),
            string.format("%s 15 s from %.2f lands at %.2f", control, at, stream.start))
        eq(s.ms.playback_bar.chapter_title, "Chapter Two", control .. " 15 s, the chapter")
        noErrors(s)
    end

    s = reach()
    s.app:stopReadAlong(); s:run(0.5)
    stoppedAt(s, s:heard(), "n1", "Stop before the part's first cue")
    noErrors(s)

    -- Inside a part the next chapter's name still waits for its first cue.
    s = S.session{saved = {audio = ONE, pos = from("b1") - 0.7, cue = "a12"}, page = 3}
    go(s); s:run(0.5)
    eq(s.ms.playback_bar.chapter_title, "Chapter One", "0.2 s before the next chapter in the same part")
    s:run(1.3)
    eq(s.ms.playback_bar.chapter_title, "Chapter Two", "after it")
    noErrors(s)
end)

W.case("Skip and Back 15 s in the music before a chapter's first sentence", function()
    -- Chapter Two's audio opens with 15 s of music.
    local function cues(letter, doc, page, gap)
        local list = {}
        for i = 1, 8 do
            list[i] = {id = letter .. i, frag = "s" .. i, dur = 4.1, doc = doc, page = page + math.floor((i - 1) / 4),
                gap = i == 1 and gap or nil}
        end
        return list
    end
    local MUSIC = W.book{{path = ONE, cues = cues("m", "c1.xhtml", 1)}, {path = TWO, cues = cues("n", "c2.xhtml", 4, 15)}}
    local wrong = {}
    for _, wait in ipairs{0.1, 6} do
        for _, control in ipairs{"forward", "back"} do
            local s = S.session{book = MUSIC, page = 2, settings = KEEP,
                saved = {audio = ONE, pos = MUSIC.by_path[ONE].duration - 1, cue = "m8"}}
            go(s); s:run(1.3)
            s:run(wait)
            local at = s:heard()
            eq(s.streams[#s.streams].file, TWO, "in the next part")
            assert(at > 0 and at < 15, "in its music: " .. at)
            s:tapPlayer(control); s:run(1)
            local stream = s.streams[#s.streams]
            local what = string.format("%s 15 s from %.2f, in the music", control, at)
            eq(stream.file, TWO, what .. ", the part")
            local to = control == "forward" and at + 15 or 0
            if math.abs(stream.start - to) > 0.1 then
                wrong[#wrong + 1] = string.format("%s: lands at %.2f, not %.2f", what, stream.start, to)
            end
            eq(s.ms.playback_bar.chapter_title, "Chapter Two", what .. ", the chapter")
            noErrors(s)
        end
    end
    eq(table.concat(wrong, "; "), "", "where they land")
    -- Paused in the music, the page and the mark follow and Play goes on from there.
    local s = S.session{book = MUSIC, page = 2, settings = KEEP,
        saved = {audio = ONE, pos = MUSIC.by_path[ONE].duration - 1, cue = "m8"}}
    go(s); s:run(13)
    s:tapPlayer("play"); s:run(0.5)
    eq(s.ms.state, "paused", "paused in the music")
    local at = s:heard()
    assert(at > 0 and at < 15, "in the music: " .. at)
    local there
    for _, e in ipairs(MUSIC.by_path[TWO].timing) do if e.start_time <= at + 15 then there = e.id end end
    assert(there ~= "n1", "Skip reaches a later sentence")
    s:tapPlayer("forward"); s:run(1)
    eq(s:shownHighlight(), there, "Skip while paused, highlight")
    eq(s:shownPage(), 4, "Skip while paused, page")
    s:tapPlayer("play"); s:run(1)
    local stream = s.streams[#s.streams]
    eq(stream.file, TWO, "Play after it, the part")
    assert(math.abs(stream.start - at - 15) < 0.1, string.format("Play after it from %.2f starts at %.2f", at, stream.start))
    noErrors(s)
end)

W.case("Play after Stop turns back to the sentence at once", function()
    for _, c in ipairs{{how = "Stop"}, {how = "the audio failed"}, {how = "Stop", to = 1}, {how = "Stop", form = "minified"}} do
        local s = S.session{saved = {audio = ONE, pos = from("a9") + 0.2, cue = "a9"}, page = 3, settings = KEEP, form = c.form}
        go(s); s:run(1)
        if c.how == "Stop" then s.app:stopReadAlong() else s:audioFails("headphones") end
        s:run(1)
        local at = s:heard()
        s:turnTo(c.to or 4); s:run(1)
        eq(s:shownHighlight(), "none", "highlight after " .. c.how)
        s:mark()
        s.after_stop = 2
        go(s, "tap"); s:run(0.1)
        local what = "Play after " .. c.how .. ", page " .. (c.to or 4)
        eq(s.page, 3, what .. ", page in the first sentence")
        eq(s:shownHighlight(), "a9", what .. ", highlight in the first sentence")
        eq(s:shownPage(), 3, what .. ", page on the display")
        streams(s, "a9", at, what)
        within(s.streams[#s.streams].lit, 0.05, what .. ": the display after the audio")
        eq(s:count("page 3"), 1, what .. ", page turns")
        eq(s:fulls(), 0, what .. ", full refreshes")
        s:run(3)
        local _, heard, page = s:heard()
        playing(s, "a9", at, what .. ", from then on", nil, heard.id)
        eq(s.page, page, what .. ", page from then on")
        noErrors(s)
    end
    -- A page turned once narration goes on is the reader's, and a second tap wins.
    local s = S.session{saved = {audio = ONE, pos = from("a9") + 0.2, cue = "a9"}, page = 3, settings = KEEP}
    go(s); s:run(1)
    s.app:stopReadAlong(); s:run(1)
    s:turnTo(4)
    s:mark()
    s.after_stop = 2
    go(s, "tap"); s:run(0.1)
    s:mark()
    s:doubleTap("b2"); s:run(1)
    playing(s, "b2", nil, "a double tap right after it")
    noErrors(s)
end)

W.case("narration that ends by itself saves its end, and the next Play starts as after a finished book", function()
    local LAST = BOOK.by_path[TWO].duration
    local function ended(keep, loops)
        local s = S.session{saved = {audio = TWO, pos = 12, cue = "b17"}, page = 8, settings = {keep_media_overlay_bar = keep}}
        go(s); s:run(1)
        s.ms.loop_enabled = loops or false
        s:run(LAST - 12 + 0.5)
        return s
    end
    for _, keep in ipairs{false, true} do
        local what = keep and "with Keep the audiobook bar" or "without the player"
        local s = ended(keep)
        eq(s.ms.state, "stopped", what .. ", session at the end")
        eq(#s.streams, 1, what .. ", audio started")
        eq(s:savedPosition(), string.format("%s at %.3f, b20", TWO, LAST), what .. ", Reading position")
        eq(s.position_on_disk, s:savedPosition(), what .. ", on disk")
        if keep then
            -- Its Play repeats the last part, as after a book heard through.
            s:mark()
            s.after_stop = 2
            go(s, "tap"); s:run(1.1)
            playing(s, "b13", 0, what .. ", its Play")
            eq(s.page, 7, what .. ", its page")
            s.app:stopReadAlong(); s:run(0.5)
            s = ended(keep)
        end
        noErrors(s)
        local kept = s:savedPosition()
        s.app:onCloseDocument()
        eq(s:savedPosition(), kept, what .. ", Reading position once the book is closed")
        -- A new session starts at the page, prepared or not.
        for _, kind in ipairs{"saved timing", "already prepared"} do
            local n = reopened(s, {page = 8})
            n.finished = "nothing" -- is written until the audio is heard
            if kind == "already prepared" then
                prepare(n)
                eq(n.engine.current_path, nil, "file loaded for a finished book")
                eq(n.page, 8, "the page as the book opens")
            end
            go(n, kind == "already prepared" and "tap" or "start"); n:run(0.5)
            starts(n, "b17", nil, what .. ", the next session, " .. kind)
            -- From here on there is a position to go on from again.
            n.app:stopReadAlong(); n:run(0.5)
            local at, cue = n:heard()
            local again = reopened(n, {page = 1})
            go(again); again:run(0.5)
            starts(again, cue.id, at, what .. ", and the one after it")
            noErrors(again)
        end
    end
    -- A stream that broke off early leaves the position where it was heard.
    local s = S.session{saved = {audio = TWO, pos = 12, cue = "b17"}, page = 8}
    go(s); s:run(3)
    s.ms.loop_enabled = false
    local at, cue = s:heard()
    s.engine._sim_stream.process.ended = true
    s:run(0.6)
    eq(s.ms.state, "stopped", "session after the stream broke off")
    eq(s:savedPosition(), string.format("%s at %.3f, %s", TWO, at, cue.id), "position after it")
    -- With Loop on, the last part is followed by the first.
    s = ended(false, true)
    eq(s.streams[#s.streams].file, ONE, "with Loop")
    noErrors(s)
end)

W.case("a Play that never sounds leaves a finished book finished", function()
    local LAST = BOOK.by_path[TWO].duration
    local END = string.format("%s at %.3f, b20", TWO, LAST)
    -- What stands in the way of the sound.
    local HOW = {
        ["no output at the second check"] = {before = function(s) s.lost = true end, after = function(s) s.lost = nil end},
        ["the command fails"] = {after = function(s) s:audioFails("headphones"); s:run(1.5) end},
        ["Stop"] = {after = function(s) s.app:stopReadAlong() end},
        ["sleep"] = {after = function(s) s.app._powerOffBluetoothForSleep = function() end; s.app:onSuspend() end},
        ["the book closed"] = {after = function(s) s.app:onCloseDocument() end},
    }
    for _, keep in ipairs{false, true} do
        for how, step in pairs(HOW) do
            for _, start in ipairs{"the player", "a new session", "a double tap"} do
                local what = string.format("%s, %s, bar %s", how, start, keep and "kept" or "gone")
                local s = S.session{saved = {audio = TWO, pos = 18, cue = "b19"}, page = 8, settings = {keep_media_overlay_bar = keep}}
                go(s); s:run(0.1)
                s.ms.loop_enabled = false
                s:run(LAST - 18 + 0.5)
                eq(s:savedPosition(), END, what .. ", heard to its end")
                if start == "a new session" then s = reopened(s, {page = 8}) end
                local function left(when)
                    local _, _, _, _, _, _, finished = s.app:_getSavedAlignedPosition(s.path)
                    eq(s:savedPosition(), END, what .. when .. ", Reading position")
                    eq(finished, true, what .. when .. ", finished mark")
                    if s.position_on_disk then eq(s.position_on_disk, END, what .. when .. ", on disk") end
                end
                s:mark()
                if step.before then step.before(s) end
                if start == "a double tap" then go(s, "double tap", "b18") else go(s, keep and start == "the player" and "tap" or "start") end
                s:run(0.01)
                left(", at Play")
                eq(#s.streams - s.first_stream + 1, step.before and 0 or 1, what .. ", streams")
                step.after(s)
                s:run(0.5)
                left("")
                eq(#s.messages, (step.before or how == "the command fails") and 1 or 0, what .. ", messages")
                noErrors(s)
                -- The next one is heard, and takes its place.
                if how ~= "sleep" and how ~= "the book closed" then
                    go(s, "double tap", "b18"); s:run(0.1)
                    eq(s.position_on_disk, string.format("%s at %.3f, b18", TWO, from("b18")), what .. ", once heard")
                    s:run(1)
                    s.app:stopReadAlong()
                    eq(s:savedPosition(), string.format("%s at %.3f, b18", TWO, (s:heard())), what .. ", Stop after that")
                end
            end
        end
    end
end)

W.case("Play on a kept player shows the chapter and time of its start at once", function()
    -- Stop just past a chapter's start, before the player's next look at it.
    local s = S.session{saved = {audio = ONE, pos = from("b1") - 0.7, cue = "a12"}, page = 3, settings = KEEP}
    go(s); s:run(0.9)
    s.app:stopReadAlong()
    local at, cue = s:heard()
    eq(cue.id, "b1", "stopped in the next chapter")
    s:mark()
    s.after_stop = 2
    go(s, "tap"); tick(s)
    eq(#s.streams, 2, "streams")
    player(s, "as the audio starts")
    s:run(0.5)
    playing(s, "b1", at, "Play after Stop")
    eq(s:fulls(), 0, "full refreshes")
    noErrors(s)

    -- A book heard to its end: its last part has the end of one chapter too.
    s = S.session{book = HOLES, page = 5, saved = {audio = TWO, pos = HOLES.by_path[TWO].duration - 1.5, cue = "n8"}, settings = KEEP}
    go(s); s:run(0.1)
    s.ms.loop_enabled = false
    s:run(2)
    eq(s.ms.state, "stopped", "at its end")
    s:mark()
    s.after_stop = 2
    go(s, "tap"); tick(s)
    eq(#s.streams, 2, "streams, a finished book")
    eq(string.format("%.2f", s.ms.playback_bar._clock_pos), "0.00", "the time, a finished book")
    eq(s.ms.playback_bar.chapter_title, "Chapter Two", "the chapter, a finished book")
    s:run(0.1)
    player(s, "a finished book")
    noErrors(s)
end)

W.case("page lookup checks each full chapter path once per lookup", function()
    local s = S.session{book = S.book(nil, nil, true), page = 2}
    local parser = {_spine_hrefs = s.spine, _spine_paths = s.spine_paths}
    local cues = s.readTiming()
    local check, calls = s.app._isSpineDoc, {}
    s.app._isSpineDoc = function(self, p, n, path)
        if path then calls[path] = (calls[path] or 0) + 1 end
        return check(self, p, n, path)
    end
    cues[#cues + 1] = {audio_path = ONE, fragment_id = "no path"}
    cues[#cues + 1] = {audio_path = ONE, text_doc = "no id"}
    for _, page in ipairs{2, 5} do
        s:turnTo(page)
        local cue = s.app:_entryOnCurrentPage(parser, cues)
        eq(cue.text_doc, s.spine_paths[page == 2 and 1 or 2], "current document")
        eq(cue.fragment_id, "s5", "first sentence on this page")
        for _, path in ipairs(s.spine_paths) do eq(calls[path], 1, path) end
        eq(calls["no id"], nil, "skip ineligible cues")
        calls = {}
    end
end)

W.case("two chapter files with one name: every start plays its own chapter's", function()
    local AT = from("b6") + 0.504
    for _, c in ipairs{{page = 2, tap = "a6", first = "a5"}, {page = 5, tap = "b6", first = "b5"}, {page = 8, tap = "b18", first = "b17"}} do
        local function session(o)
            o = o or {}
            o.book, o.page = S.book(nil, nil, true), c.page
            return S.session(o)
        end
        for _, cached in ipairs{true, false} do
            for _, kind in ipairs{"Play narration from here", "by its place", "double tap", "the page"} do
                -- A double tap has a case of its own, the next one.
                if kind ~= "double tap" then
                    local s = session{cached = cached}
                    if kind == "the page" then
                        go(s)
                    else
                        s.app:_playAfterSelectionCloses(s:word(c.tap, nil, kind == "by its place")); s:run(0.3)
                        s.asked_at = W.now()
                    end
                    s:run(0.5)
                    if not cached then s:run(0.5); s.workers[1]:finish(); s:run(0.5) end
                    local what = string.format("%s, page %d, %s", kind, c.page, cached and "saved timing" or "no saved timing")
                    starts(s, kind == "the page" and c.first or c.tap, nil, what)
                    eq(s.page, c.page, what .. ", page")
                    noErrors(s)
                end
            end
        end
    end
    -- The Reading position, and Play after Stop with the page turned.
    local s = S.session{book = S.book(nil, nil, true), page = 1, saved = {audio = ONE, pos = AT, cue = "b6"}, settings = KEEP}
    prepare(s)
    go(s, "tap"); s:run(0.5)
    starts(s, "b6", AT, "a Reading position in the second")
    noErrors(s)
    -- Timing saved by an earlier build has no paths: it works as it did.
    s = S.session{book = S.book(), page = 5, old_cache = true}
    s.app:_playAfterSelectionCloses(s:word("b6")); s:run(0.3)
    s.asked_at = W.now()
    s:run(0.5)
    starts(s, "b6", nil, "timing without paths")
    noErrors(s)
end)

W.case("two chapter files with one name: a double tap plays its own chapter's sentence", function()
    for _, c in ipairs{{page = 2, tap = "a6"}, {page = 5, tap = "b6"}, {page = 8, tap = "b18"}} do
        local s = S.session{book = S.book(nil, nil, true), page = c.page}
        s:doubleTap(c.tap); s:run(0.5)
        eq(#s.streams, 1, "double tap on " .. c.tap .. ", audio started")
        starts(s, c.tap, nil, "double tap on " .. c.tap)
        eq(s.page, c.page, "double tap on " .. c.tap .. ", page")
        noErrors(s)
    end
end)

W.case("a real file with two chapter files of one name keeps them apart", function()
    local file = W.tmp .. "/Another Invented Book.epub"
    local key = S.Audiobook:_getAudioPositionKey(file)
    local function session(page) return S.session{on_disk = true, path = file, key = key, same_name = true, page = page} end
    local s = session(5)
    s.worker_s = 1
    go(s); s:run(3)
    eq(s.streams[1] and string.format("%.3f", s.streams[1].start), string.format("%.3f", from("b5")), "the page's first sentence")
    noErrors(s)
    for page, id in pairs{[2] = "a6", [5] = "b6"} do
        s = session(page)
        s.app:_playAfterSelectionCloses(s:word(id, nil, true)); s:run(0.3)
        s.asked_at = W.now()
        s:run(0.5)
        starts(s, id, nil, "Play narration from here on " .. id)
        noErrors(s)
    end
    local parser = s.Parser:new()
    local got = parser:loadFromEpub(file, S.root:gsub("/$", ""), nil, true)
    S.same(got, s.readTiming(), "the timing, in the book's order")
    S.same(parser._spine_paths, s.spine_paths, "the chapter files' paths")
    S.same(parser._chapter_titles, s.titles, "the chapters' titles")
end)

-- An earlier build saved the timing without the chapter files' paths. It is enough for a book whose
-- chapter files all have their own name, and used as it is. Where two share one, it can't say which
-- chapter a sentence is in: the book is read once more, and Play narration from here plays the right one.
W.case("timing saved without paths: two chapter files of one name play their own chapter", function()
    local buffer = require("string.buffer")
    local n = 0
    -- A real file with its timing saved as an earlier build did; opens it again on a page.
    local function book(same_name, paths)
        n = n + 1
        local file = W.tmp .. "/Saved Earlier " .. n .. ".epub"
        local key = S.Audiobook:_getAudioPositionKey(file)
        local function open(page) return S.session{on_disk = true, path = file, key = key, same_name = same_name, page = page} end
        local s = open(1)
        s.Parser:new():loadFromEpub(file, S.root:gsub("/$", ""))
        local name = s.cache .. "/.timing.v2.bin"
        local function saved()
            local f = assert(io.open(name, "rb"))
            local bytes = f:read("*a")
            f:close()
            return bytes
        end
        local kept = buffer.decode(saved())
        assert(#kept.spine_paths == 2, "the timing has paths today")
        kept.one_form = nil
        if not paths then kept.spine_paths = nil end
        local f = assert(io.open(name, "wb"))
        f:write(buffer.encode(kept))
        f:close()
        return open, saved
    end
    -- Whether the book was read again, and what was heard.
    local function playFrom(open, page, id, what)
        local s = open(page)
        s.app:_playAfterSelectionCloses(s:word(id, nil, true)); s:run(3)
        noErrors(s)
        local stream = s.streams[1]
        return s:count("player says: Loading 2 / 2") > 0, stream
            and string.format("%s at %.3f", stream.file:match("[^/]+$"), stream.start) or "nothing", s
    end
    local function sentence(id)
        local cue = BOOK.cue_by_id[id]
        for _, part in ipairs(BOOK.parts) do
            for _, e in ipairs(part.timing) do
                if e == cue then return string.format("%s at %.3f", part.path:match("[^/]+$"), cue.start_time) end
            end
        end
    end
    local wrong = {}
    for page, id in pairs{[2] = "a6", [5] = "b6", [8] = "b18"} do
        local open = book(true, false)
        local _, heard = playFrom(open, page, id)
        if heard ~= sentence(id) then
            wrong[#wrong + 1] = string.format("%s on page %d plays %s, not %s", id, page, heard, sentence(id))
        end
        local again, second = playFrom(open, page, id)
        if second ~= sentence(id) then wrong[#wrong + 1] = id .. ", the next time: " .. second end
        eq(again, false, id .. ": the book is read again the next time too")
    end
    for _, c in ipairs{{false, false, "names of their own, no paths"}, {false, true, "names of their own, with paths"},
        {true, true, "one name, with paths"}} do
        local open, saved = book(c[1], c[2])
        local before = saved()
        for page, id in pairs{[2] = "a6", [5] = "b6"} do
            local again, heard = playFrom(open, page, id)
            eq(heard, sentence(id), c[3] .. ", " .. id)
            eq(again, false, c[3] .. ": the book is read again")
        end
        eq(saved() == before, true, c[3] .. ": the saved timing is as it was")
    end
    table.sort(wrong)
    eq(table.concat(wrong, "; "), "", "two chapter files of one name")
end)

W.case("a chapter file's path written in several ways is one file", function()
    local ways = {
        dot = function(p) return "./" .. p end, inner = function(p) return (p:gsub("/", "/./")) end,
        up = function(p) return "other/../" .. p end, slashes = function(p) return (p:gsub("/", "//")) end,
        escaped = function(p) return (p:gsub("chapter", "%%63h%%61pter"):gsub("^two", "t%%77o")) end,
    }
    local n = 0
    local function try(opts, change, what)
        n = n + 1
        local file = W.tmp .. "/Spelled " .. n .. ".epub"
        local key = S.Audiobook:_getAudioPositionKey(file)
        local function session(page)
            return S.session{on_disk = true, path = file, key = key, same_name = opts.same_name, spell = opts.spell, page = page}
        end
        local s = session(5)
        if change then -- the timing an earlier build saved
            local buffer = require("string.buffer")
            local earlier = s.Parser:new()
            earlier:loadFromEpub(file, S.root:gsub("/$", ""))
            s:putParts(earlier, {s.book.parts[1].path, s.book.parts[2].path})
            local name = s.cache .. "/.timing.v2.bin"
            local f = assert(io.open(name, "rb"))
            local kept = buffer.decode(f:read("*a"))
            f:close()
            kept.one_form = nil
            change(kept)
            f = assert(io.open(name, "wb"))
            f:write(buffer.encode(kept))
            f:close()
        else
            go(s); s:run(3)
            eq(s.streams[1] and string.format("%.3f", s.streams[1].start), string.format("%.3f", from("b5")), what .. ", the page's first sentence")
            noErrors(s)
        end
        for page, id in pairs{[2] = "a6", [5] = "b6"} do
            for _, how in ipairs{"Play narration from here", "the page"} do
                s = session(page)
                if how == "the page" then
                    go(s)
                    id = page == 2 and "a5" or "b5"
                else
                    s.app:_playAfterSelectionCloses(s:word(id, nil, true)); s:run(0.3)
                    s.asked_at = W.now()
                end
                s:run(0.5)
                starts(s, id, nil, what .. ", " .. how .. ", page " .. page)
                noErrors(s)
            end
        end
        local parser = s.Parser:new()
        local got, want = parser:loadFromEpub(file, S.root:gsub("/$", ""), nil, true), s.readTiming()
        for i, e in ipairs(want) do e.text_ref = got[i].text_ref end -- as the book writes it
        S.same(got, want, what .. ", the timing")
        S.same(parser._spine_hrefs, s.spine, what .. ", the names")
        S.same(parser._chapter_titles, s.titles, what .. ", the titles")
    end
    for name, way in pairs(ways) do
        for _, where in ipairs{"opf", "text", "toc"} do
            try({same_name = true, spell = {[where] = way}}, nil, name .. " in " .. where)
        end
    end
    -- Saved by an earlier build: with paths as they were written, or with none.
    try({same_name = true}, function(kept)
        for i, p in ipairs(kept.spine_paths) do kept.spine_paths[i] = p:gsub("^OPS/", "OPS/./") end
        for _, e in ipairs(kept.timing) do e.text_doc = e.text_doc:gsub("/chapter", "//ch%%61pter") end
    end, "saved timing with paths")
    try({}, function(kept)
        kept.spine_paths, kept.spine_hrefs[2] = nil, "c%32.xhtml"
        kept.chapter_titles["c2.xhtml"], kept.chapter_titles["c%32.xhtml"] = nil, "Chapter Two"
    end, "saved timing without paths")
end)

W.case("the player's close button cancels a selection still waiting for its sheet", function()
    for _, state in ipairs{"playing", "paused", "prepared", "stopped"} do
        for _, keep in ipairs{false, true} do
            if keep or state ~= "stopped" then
                local what = state .. (keep and ", Keep the audiobook bar" or "")
                local s = S.session{saved = A8, page = 2, settings = {keep_media_overlay_bar = keep}}
                if state == "prepared" then
                    prepare(s)
                else
                    go(s); s:run(1)
                    if state == "paused" then s:tapPlayer("play"); s:run(0.5) end
                    if state == "stopped" then s.app:stopReadAlong(); s:run(0.5) end
                end
                s:mark()
                s.app:_playAfterSelectionCloses(s:word("a6"))
                s:run(0.1)
                s.ms.playback_bar.on_close()
                s:run(1.5)
                eq(#s.streams, s.first_stream - 1, what .. ", audio started")
                eq(s.ms.state, "stopped", what .. ", session")
                eq(s:shownHighlight(), "none", what .. ", highlight")
                eq(s.app._audiobook_start_notice, nil, what .. ", notice")
                noErrors(s)
            end
        end
    end
end)

-- Audio parts copied when narration needs them -------------------------------------------
-- tests/kobo-audio-parts.lua has the copy itself, with real files. Here: when it runs.
W.case("the first part is copied first, the others behind the narration", function()
    -- With saved timing.
    local s = S.session{missing = {ONE, TWO}}
    go(s); s:run(1)
    expect(s, {NOTICE, "output checked", "saved timing read", "copying first: one.mp4", "player shown", ROOM,
        "player says: Loading audiobook…", "notice closed"}, "saved timing")
    eq(#s.streams, 0, "audio before its part is whole")
    eq(s:savedPosition(), "nothing", "reading position saved while it waits")
    eq(s:playButton(), "hourglass", "the player's play button")
    s:run(3)
    s:mark()
    s.copies[1]:finish(); s:run(0.5)
    expect(s, {"player text cleared", BUTTONS, "audio file loaded: " .. ONE, audio(ONE, 0),
        "copying behind: two.mp4", "highlight a1"}, "once the part is there")
    starts(s, "a1", nil, "saved timing")
    eq(#s.copies, 2, "copies")
    s.copies[2]:finish()
    s:mark(); s:doubleTap("b14"); s:run(1.5)
    quiet(s, "a jump to a part that was copied behind")
    playing(s, "b14", nil, "the other part")
    eq(#s.copies, 2, "nothing is copied again")
    noErrors(s)

    -- Without it, the line and the count stay as they are until the part is there.
    s = cold{missing = {ONE, TWO}}
    s.workers[1]:progress(12, 12)
    s:mark()
    s.workers[1]:finish(); s:run(1)
    expect(s, {"copying first: one.mp4"}, "no saved timing")
    eq(s:loadingText(), "Loading 12 / 12", "the loading line")
    s:mark()
    s.copies[1]:finish(); s:run(0.5)
    starts(s, "a1", nil, "no saved timing")
    noErrors(s)

    -- Every way of starting: the same sentence at the same time as with every part there.
    for _, c in ipairs{{how = "start", id = "a8", at = IN_A8}, {how = "double tap", id = "a6"},
            {how = "double tap", id = "b14", waits = "two.mp4"}} do
        s = S.session{missing = {ONE, TWO}, saved = A8, page = 2}
        go(s, c.how, c.id); s:run(1)
        eq(s:count("copying first: " .. (c.waits or "one.mp4")), 1, c.id .. ", its own part first")
        s.copies[1]:finish(); s:run(0.3)
        starts(s, c.id, c.at, c.how .. " " .. c.id)
        noErrors(s)
    end
end)

W.case("the page turned while the first part is copied: narration starts there", function()
    local s = S.session{missing = {ONE}}
    go(s); s:run(1)
    s:turnTo(2); s:run(0.5)
    s.copies[1]:finish(); s:run(0.5)
    local first
    for _, cue in ipairs(BOOK.by_path[ONE].timing) do if cue.page == 2 then first = cue; break end end
    starts(s, first.id, nil, "the page's first sentence")
    noErrors(s)
end)

W.case("a start on a page without narration waits for its part too", function()
    local s = S.session{page = 7, missing = {ONE, TWO}}
    s.app._entryOnCurrentPage = function() end
    go(s); s:run(1)
    eq(#s.streams, 0, "audio before its part is whole")
    s.copies[1]:finish(); s:run(0.5)
    eq(#s.streams, 1, "audio")
    eq(s.streams[1].file, s.copies[1].paths[1], "its part")
    noErrors(s)
end)

W.case("no copy is left after Cancel, Stop, sleep or closing the book; the next Play goes on", function()
    -- While the first part is copied: nothing starts, and the timing stays.
    for how, stop in pairs{
        ["Cancel loading"] = function(s) s.app:_cancelOverlayLoad() end,
        ["the player's close button"] = function(s) s.ms.playback_bar.on_close() end,
        ["sleep"] = function(s) s.app:onSuspend() end,
        ["the book closed"] = function(s) s.app:onCloseDocument() end,
    } do
        local s = S.session{missing = {ONE, TWO}}
        go(s); s:run(1)
        stop(s); s:run(2)
        eq(s.copies[1].cancelled, true, how .. ", the copy")
        eq(#s.copies, 1, how .. ", copies")
        eq(#s.streams, 0, how .. ", audio")
        eq(s.app._overlay_job, nil, how .. ", load")
        eq(s:count("partial files removed"), 0, how .. ", the saved timing stays")
        if how ~= "the book closed" and how ~= "sleep" then
            s:mark(); go(s); s:run(1)
            s.copies[2]:finish(); s:run(0.5)
            starts(s, "a1", nil, how .. ", the next Play")
        end
        if how ~= "sleep" then noErrors(s) end -- its battery watch has no stand-in here
    end
    -- Behind the narration.
    for how, stop in pairs{
        Stop = function(s) s.app:stopReadAlong() end,
        sleep = function(s) s.app:onSuspend() end,
        ["the book closed"] = function(s) s.app:onCloseDocument() end,
    } do
        local s = live{missing = {TWO}}
        stop(s); s:run(2)
        eq(s.copies[1].cancelled, true, how .. ", the copy")
        eq(#s.copies, 1, how .. ", copies")
        eq(s.app._part_copy, nil, how .. ", nothing left")
    end
    -- Paused, it goes on, and Play starts no second one.
    local s = live{missing = {TWO}}
    s.ms:pause(); s:run(5)
    eq(s.copies[1].cancelled, nil, "paused: the copy goes on")
    s.ms:resume(); s:run(1)
    eq(#s.copies, 1, "Play after Pause: the same copy")
    -- One that ended without its part starts again at the next Play, not before.
    s.copies[1]:fail(); s:run(5)
    eq(#s.copies, 1, "a failed copy isn't tried again by itself")
    s.ms:pause(); s:run(0.5); s.ms:resume(); s:run(1)
    eq(#s.copies, 2, "but at the next Play")
    noErrors(s)
end)

-- Stop comes while a start still loads -----------------------------------------------------
local device = package.loaded.device
-- The Sleep timer looks at the two steps stock takes around sleep. The Kobo never sleeps here.
device._beforeSuspend, device._afterResume = function() end, function() end
local function timerEnds(s)
    assert(s.app:_resumeSleepTimer(os.time() + 3, 1), "the timer runs")
    s:run(5.1)
    eq(s.app._sleep_timer_end, nil, "the Sleep timer has ended")
    eq(table.concat(s.messages, "|"), "Sleep timer: playback paused.", "what it says")
end
local STOPS = {
    ["the Sleep timer"] = timerEnds,
    -- On a Kobo their Stop plays or pauses, and does nothing while a book loads ("headphone buttons" above).
    ["Stop from the headphones"] = function(s)
        local kobo = device.isKobo
        device.isKobo = function() return false end
        local reached = s:press(166)
        device.isKobo = kobo
        assert(reached, "the button reaches the plugin")
    end,
    ["the Stop action"] = function(s) s.app:onAudiobookStop() end,
    Cancel = function(s) s.ms:stop() end, -- the measure for the others
}
-- What the start waits for when Stop comes.
local WAITS = {
    ["the timing"] = {cached = false},
    ["the first part"] = {missing = {ONE, TWO}},
    ["the first part, after the timing"] = {cached = false, missing = {ONE, TWO}, both = true},
    ["the timing, on a player being prepared"] = {cached = false, prepare = true},
    ["the first part, on a prepared player"] = {missing = {ONE, TWO}, prepare = true},
}
-- One start, stopped, and the Play after it. Returns what Stop left on the display.
local function stopped(how, wait, keep)
    local c = WAITS[wait]
    local what = string.format("%s, Keep the audiobook bar %s", how, keep and "on" or "off")
    local s = S.session{saved = A8, page = 2, cached = c.cached, missing = c.missing, buttons = true,
        settings = {keep_media_overlay_bar = keep}}
    if c.prepare then s.app:_startSmilPlayback(S.BOOK, nil, true, {prepare_only = true}); s:run(1) end
    go(s, c.prepare and "tap" or nil); s:run(1)
    if c.both then s.workers[1]:finish(); s.cached = true; s:run(0.5) end
    assert(s.app._overlay_job and not s.app._overlay_job.prepare_only, what .. ": a start waits")
    local worker, copy, place = s.workers[1], s.copies[1], s:savedPosition()
    s:mark()
    STOPS[how](s)
    -- What it waited for comes all the same: a copy only if nobody ended it.
    if not copy then worker:finish() elseif not copy.cancelled then copy:finish() end
    s:run(5)
    eq(#s.streams, 0, what .. ", audio started")
    eq((copy or worker).cancelled, true, what .. ", its child process ended")
    eq(s.app._part_copy, nil, what .. ", a copy that runs")
    eq(s.app._overlay_job, nil, what .. ", a load")
    eq(s.app._audiobook_start_notice, nil, what .. ", notice")
    eq(s:loadingText(), nil, what .. ", loading line")
    eq(s.ms.state, "stopped", what .. ", session")
    eq(s:shownHighlight(), "none", what .. ", highlight")
    eq(s:savedPosition(), place, what .. ", the saved place")
    eq(s.page, 2, what .. ", page")
    local bar = s.ms.playback_bar
    eq(bar ~= nil and bar.visible == true, keep, what .. ", the player")
    if keep then eq(s:playButton(), "play", what .. ", its play button") end
    noErrors(s)
    local left = string.format("%s, room given back %d, room taken %d, full refreshes %d",
        s:playButton(), s:count(ROOM_BACK), s:count(ROOM), s:fulls())
    -- And the next Play works.
    s:mark(); go(s, bar and "tap" or nil); s:run(1)
    if #s.workers > (worker and 1 or 0) then s.workers[#s.workers]:finish(); s.cached = true; s:run(0.5) end
    if s.app._overlay_job then s.copies[#s.copies]:finish(); s:run(0.5) end
    playing(s, "a8", IN_A8, what .. ", the next Play", nil, select(2, s:heard()).id)
    noErrors(s)
    return left
end
for _, how in ipairs{"the Sleep timer", "Stop from the headphones", "the Stop action"} do
    for wait in pairs(WAITS) do
        W.case(how .. " ends a start that waits for " .. wait .. ", as Cancel does", function()
            for _, keep in ipairs{false, true} do
                eq(stopped(how, wait, keep), stopped("Cancel", wait, keep), "what is left, Keep the audiobook bar " .. (keep and "on" or "off"))
            end
        end)
    end
end

W.case("Stop leaves a player that is only being prepared alone", function()
    for _, how in ipairs{"the Sleep timer", "Stop"} do
        local s = S.session{saved = A8, page = 2, cached = false, settings = {keep_media_overlay_bar = true}}
        s.app:_restoreAlignedOverlaySession(); s:run(1)
        eq(s.app._overlay_job and s.app._overlay_job.prepare_only, true, how .. ", it is being prepared")
        if how == "Stop" then s.app:stopReadAlong() else timerEnds(s) end
        eq(s.workers[1].cancelled, nil, how .. ", the timing is still read")
        eq(s:loadingText(), "Loading audiobook…", how .. ", the loading line")
        s.workers[1]:finish(); s.cached, s.prepared = true, true; s:run(1)
        eq(#s.streams, 0, how .. ", audio before Play")
        eq(s:playButton(), "play", how .. ", the player's play button")
        s:mark(); go(s, "tap"); s:run(0.5)
        starts(s, "a8", IN_A8, how .. ", Play")
        noErrors(s)
    end
end)

W.case("the saved place is kept when the player's space moves the page during the wait", function()
    for _, cached in ipairs{true, false} do
        for _, canceled in ipairs{false, true} do
            local what = (cached and "saved timing" or "no saved timing") .. (canceled and ", the first wait canceled" or "")
            local s = S.session{saved = A8, page = 2, missing = {ONE}, reflow = true, cached = cached}
            go(s); s:run(1)
            if not cached then s.workers[1]:finish(); s.cached = true; s:run(0.5) end
            if canceled then
                s.app:_cancelOverlayLoad(); s:run(1)
                go(s); s:run(1)
            end
            eq(s:count("page margins: bottom 59"), 1, what .. ", the space for the player")
            eq(#s.saves, 0, what .. ", a place saved over it")
            s.copies[#s.copies]:finish(); s:run(0.5)
            starts(s, "a8", IN_A8, what)
            noErrors(s)
        end
    end
    -- A page the reader turned to still counts, before or after the space moved it.
    local s = S.session{saved = A8, page = 2, missing = {ONE}, reflow = true}
    go(s); s:run(1)
    s:turnTo(1); s:run(0.5)
    s.copies[1]:finish(); s:run(0.5)
    starts(s, "a1", nil, "the page turned to")
    noErrors(s)
end)

W.case("without a saved place, the first sentence is the one on the page at Play", function()
    -- The player's space takes the page's second half: laid out again, the page
    -- begins earlier, with other sentences than the one the reader saw first.
    for _, cancel in ipairs{"none", "the player's close button", "Cancel loading"} do
        for _, cached in ipairs{true, false} do
            local what = "canceled by " .. cancel .. (cached and ", saved timing" or ", no saved timing")
            local s = S.session{page = 2, missing = {ONE, TWO}, reflow = true, cached = cached}
            local first = s:cuesOn(2)[1].id
            local on_page = s.app._entryOnCurrentPage
            s.app._entryOnCurrentPage = function(self, parser, timing)
                -- As CREngine: the page that holds the old first line starts before it.
                if s.ms.playback_bar and s.ms.playback_bar.visible and not s.app.media_sync:_shouldKeepOverlayBar() then
                    return timing[1]
                end
                return on_page(self, parser, timing)
            end
            go(s); s:run(1)
            if cancel ~= "none" then
                if not cached then s.workers[1]:finish(); s.cached = true; s:run(0.5) end
                if cancel == "Cancel loading" then s.ms:stop() else s.ms.playback_bar.on_close() end
                s:run(1)
                eq(s.ms.playback_bar, nil, what .. ", the player goes")
                go(s); s:run(1)
            elseif not cached then
                -- The timing says which sentence it is only now, with the player there.
                s.workers[1]:finish(); s:run(0.5)
                first = "a1"
            end
            s.copies[#s.copies]:finish(); s:run(0.5)
            starts(s, first, nil, what)
            noErrors(s)
        end
    end
end)

W.case("a page turned and turned back is no move, wherever in the page the reader began", function()
    for _, cached in ipairs{true, false} do
        local what = cached and "saved timing" or "no saved timing"
        local s = S.session{saved = A8, page = 2, missing = {ONE}, reflow = true, cached = cached}
        -- KOReader's note is in the middle of the page, as after a link or a search.
        local middle = s.app.ui.document:getNormalizedXPointer("#_doc_fragment_0_ " .. BOOK.cue_by_id.a8.fragment_id)
        eq(s.app.ui.document:getPageFromXPointer(middle), 2, "the place on the page")
        s.app.ui.rolling.xpointer = middle
        go(s); s:run(0.5)
        s:turnTo(3); s:run(0.2); s:turnTo(2); s:run(0.2)
        if not cached then s.workers[1]:finish(); s:run(0.5) end
        s.copies[1]:finish(); s:run(0.5)
        starts(s, "a8", IN_A8, what)
        noErrors(s)
    end
end)

W.case("a double tap while the first Play waits takes its place", function()
    -- Another part, the same part, and a part that is there.
    for id, c in pairs{b14 = {missing = {ONE, TWO}, copies = 2}, a5 = {missing = {ONE, TWO}, copies = 2}, b16 = {missing = {ONE}, copies = 1}} do
        for _, cached in ipairs{true, false} do
            local what = id .. (cached and ", saved timing" or ", no saved timing")
            local s = S.session{saved = A8, page = 2, missing = c.missing, cached = cached}
            go(s); s:run(0.5)
            if not cached then s.workers[1]:finish(); s.cached = true; s:run(0.5) end
            local read = s:count("saved timing read")
            s:doubleTap(id); s:run(0.5)
            eq(s:count("saved timing read"), read, what .. ", the timing isn't read again")
            eq(s.copies[1].cancelled, true, what .. ", the older copy")
            if id ~= "b16" then
                eq(#s.copies, c.copies, what .. ", copies")
                eq(s:loadingText(), "Loading audiobook…", what .. ", the loading line")
                eq(s.app._audiobook_start_notice, nil, what .. ", the notice")
                s:play(); s:run(0.3) -- Play once more is no jump
                eq(table.concat(s.messages, "|"), "Still loading. Playback starts when ready.", what .. ", Play once more")
                eq(#s.copies, c.copies, what .. ", copies after Play once more")
                s.copies[c.copies]:finish(); s:run(0.3)
            end
            eq(s:loadingText(), nil, what .. ", the loading line after it")
            eq(s.app._overlay_job, nil, what .. ", nothing waits")
            eq(#s.streams, 1, what .. ", one start")
            local _, heard = s:heard()
            eq(heard and heard.id, id, what .. ", the sentence heard")
            noErrors(s)
        end
    end
end)

W.case("the first request holds through both waits of a cold start", function()
    for _, how in ipairs{"Play", "Play narration from here"} do
        local s = S.session{saved = A8, page = 2, missing = {ONE}, reflow = true, cached = false}
        s.app.ui.rolling.xpointer = s.app.ui.document:getNormalizedXPointer("#_doc_fragment_0_ " .. BOOK.cue_by_id.a8.fragment_id)
        if how == "Play" then go(s) else s.app:startAlignedAudioFromSelection(s:word("a8")) end
        s:run(0.5)
        s:turnTo(3); s:run(0.2)
        s.workers[1]:finish(); s:run(0.2)
        eq(s.app._overlay_job and s.app._overlay_job.part, ONE, how .. ", the second wait")
        s:turnTo(2); s:run(0.2)
        s.copies[1]:finish(); s:run(0.5)
        starts(s, "a8", how == "Play" and IN_A8 or nil, how)
        noErrors(s)
        -- A reader who stays on the other page starts there.
        s = S.session{saved = A8, page = 2, missing = {ONE}, cached = false}
        go(s); s:run(0.5)
        s:turnTo(1); s:run(0.2)
        s.workers[1]:finish(); s:run(0.2)
        s.copies[1]:finish(); s:run(0.5)
        starts(s, "a1", nil, how .. ", the page turned to")
        noErrors(s)
    end
end)

W.case("the player's space moves the first line of the page to another one", function()
    local s = S.session{saved = A8, page = 2, missing = {ONE}, reflow = "shift"}
    local doc = s.app.ui.document
    s.app.ui.rolling.xpointer = doc:getNormalizedXPointer("#_doc_fragment_0_ " .. BOOK.cue_by_id.a8.fragment_id)
    local first_line = doc:getXPointer()
    go(s); s:run(1)
    eq(doc:isXPointerInCurrentPage(first_line), false, "the page's old first line")
    s.copies[1]:finish(); s:run(0.5)
    starts(s, "a8", IN_A8, "the saved place")
    noErrors(s)
end)

W.case("preparing the player copies nothing; Play does", function()
    for _, cached in ipairs{true, false} do
        local what = cached and "saved timing" or "no saved timing"
        local s = S.session{saved = A8, page = 2, missing = {ONE, TWO}, cached = cached, settings = {keep_media_overlay_bar = true}}
        s.app:_restoreAlignedOverlaySession()
        s:run(1)
        if not cached then s.workers[1]:finish(); s:run(1) end
        s:run(5)
        eq(#s.copies, 0, what .. ", copies before Play")
        eq(s.app._overlay_job, nil, what .. ", nothing waits")
        eq(s:loadingText(), nil, what .. ", loading line")
        eq(s.ms.playback_bar and s.ms.playback_bar.visible, true, what .. ", the player")
        saved(s, "a8", IN_A8, what .. ", the saved place")
        eq(s.engine.current_path, ONE, what .. ", the part it is prepared in")
        s.cached, s.prepared = true, true
        s:mark(); go(s, "tap"); s:run(1)
        eq(s:count("copying first: one.mp4"), 1, what .. ", its part at Play")
        -- The player is prepared once more while Play waits: Play counts.
        s.app:_restoreAlignedOverlaySession(); s:run(0.5)
        s.copies[1]:finish(); s:run(0.5)
        eq(s:count("copying behind: two.mp4"), 1, what .. ", behind the narration")
        starts(s, "a8", IN_A8, what)
        noErrors(s)
    end
end)

-- With a player there, a missing part changes nothing -----------------------------------
-- Three chapters in four parts: the second chapter runs over two of them.
local THREE = "/b/three.mp4"
local FOUR = "/b/four.mp4"
local function fourParts(tail)
    local dur, parts = {2.437, 3.118, 1.709, 2.843, 3.521, 2.264}, {}
    for _, p in ipairs{{ONE, "a", 0, 12, 1, "c1"}, {THREE, "b", 0, 12, 4, "c2"}, {TWO, "b", 12, 8, 7, "c2"}, {FOUR, "d", 0, 8, 9, "c3"}} do
        local cues = {}
        for i = 1, p[4] do
            local k = p[3] + i
            cues[i] = {id = p[2] .. k, frag = "s" .. k, dur = dur[(k - 1) % #dur + 1], doc = p[6] .. ".xhtml",
                page = p[5] + math.floor((i - 1) / 4)}
        end
        parts[#parts + 1] = {path = p[1], cues = cues, tail = tail}
    end
    local book = W.book(parts)
    book.part_count, book.docs = 4, {"text/c1.xhtml", "text/c2.xhtml", "text/c3.xhtml"}
    book.titles = {["c1.xhtml"] = "Chapter One", ["c2.xhtml"] = "Chapter Two", ["c3.xhtml"] = "Chapter Three"}
    return book
end

local ALL_PARTS = {ONE, TWO, THREE, FOUR}
local FOUR_PARTS = fourParts()
local function at(id) return FOUR_PARTS.cue_by_id[id].start_time end
local IN_B6 = at("b6") + 1.1
local CONTROLS = {
    ["a double tap"] = function(s) s:doubleTap("d3") end,
    ["a double tap in the part loaded"] = function(s) s:doubleTap("b2") end,
    Chapters = function(s) s.ms:seekToOverlayChapter(1) end,
    ["the Playlist"] = function(s) s.ms:switchToPlaylistFile(3) end,
    Skip = function(s) s.ms.playback_bar:onSkipForward(30) end,
    Back = function(s) s.ms.playback_bar:onSkipBack(30) end,
    ["the next chapter"] = function(s) s.ms.playback_bar:onNextChapter() end,
    ["the chapter before"] = function(s) s.ms.playback_bar:onPrevChapter() end,
    Sentence = function(s) s.app._page_buttons.stepSentence(s.ms.playback_bar, true) end,
    ["Sentence back"] = function(s) s.app._page_buttons.stepSentence(s.ms.playback_bar, false) end,
    ["the progress pill"] = function(s) s.ms.playback_bar.on_seek(0.9) end,
    ["the headphones' Next"] = function(s) s:press(163) end,
    ["the headphones' Previous"] = function(s) s:press(165) end,
}
local NAMES = {}
for name in pairs(CONTROLS) do NAMES[#NAMES + 1] = name end
table.sort(NAMES)
-- Everything a reader could notice and what is saved, since the last mark.
local function seen(s, no_screen)
    local bar, lines = s.ms.playback_bar, {}
    local function add(...) lines[#lines + 1] = table.concat({...}, " ") end
    add(s.ms.state, tostring(s.engine.current_path), string.format("%.3f", s.engine:getPosition()), "part", tostring(s.ms.current_playlist_idx))
    add("page", s.page, s:shownPage(), "highlight", s:shownHighlight(), "away", tostring(s.app._readaloud_browsing_away or false))
    add("player", tostring(bar and bar.visible), bar and bar.chapter_title or "", bar and bar.current_time_str or "", s:playButton(), tostring(s:loadingText()))
    add("saved", s:savedPosition(), "on disk", tostring(s.position_on_disk), "messages", table.concat(s.messages, "|"))
    add("length", string.format("%.3f", s.engine:getDuration()), "waits", tostring(s.app._overlay_job))
    for i = s.first_stream, #s.streams do add("audio", s.streams[i].file, string.format("%.3f", s.streams[i].start)) end
    if not no_screen then
        for _, e in ipairs(s.log) do if not e.what:find("^cop[iy]") then add(string.format("%.2f", e.t - s.log_from), e.what) end end
        for _, r in ipairs(s.refreshes) do
            local g = r.region
            add(string.format("%.2f", r.t - s.log_from), "screen", tostring(r.mode), g and table.concat({g.x, g.y, g.w, g.h}, " ") or "whole")
        end
    end
    return table.concat(lines, "\n        ")
end
local function mark(s) s:mark(); s:note("mark"); s.log_from = table.remove(s.log).t end
-- A session in the second part, at b6: "playing", "paused", "prepared" or "stopped" (after it had played).
local function inState(state, missing, opts)
    opts = opts or {}
    opts.book, opts.page, opts.missing = fourParts(opts.tail), 5, missing
    opts.saved, opts.settings = {audio = THREE, pos = IN_B6, cue = "b6"}, {keep_media_overlay_bar = true}
    local s = S.session(opts)
    if state == "prepared" then s.app:_restoreAlignedOverlaySession(); s:run(0.5)
    else
        go(s); s:run(0.5)
        if state == "paused" then s.ms:pause() elseif state == "stopped" then s.app:stopReadAlong() end
        s:run(0.3)
    end
    mark(s)
    return s
end
-- The same steps with every part there and with the others missing look the same.
-- One session after the other: the test world has one at a time.
local function same(state, steps, what, missing)
    local shown, s = {}, nil
    for n, gone in ipairs{{}, missing or {ONE, TWO, FOUR}} do
        s = inState(state, gone)
        for i, step in ipairs(steps) do
            step(s)
            if n == 1 then shown[i] = seen(s) else eq(seen(s), shown[i], what .. ", after step " .. i) end
        end
        noErrors(s)
    end
    return s
end
local function run(seconds) return function(s) s:run(seconds) end end

W.case("each jump to a missing part looks as with every part there", function()
    local taken = 0
    for _, state in ipairs{"playing", "paused", "prepared", "stopped"} do
        for _, name in ipairs(NAMES) do
            local s = same(state, {CONTROLS[name], run(0.05), run(1), run(3)}, state .. ", " .. name)
            taken = taken + s.taken
            eq(s.app._overlay_job, nil, "nothing waits")
        end
    end
    assert(taken >= 24, "jumps that took a part out: " .. taken)
end)

W.case("paused, a double tap on a missing part, then another control at once", function()
    for _, id in ipairs{"d3", "b15"} do
        for _, name in ipairs(NAMES) do
            for _, pause in ipairs{0.05, 0.6} do -- before the audio has begun, and after
                local s = same("paused", {function(s) s:doubleTap(id) end, run(pause), CONTROLS[name], run(1)}, id .. ", then " .. name)
                eq(s.ms.state, "playing", id .. ", then " .. name .. ", narration")
                assert(s.engine._sim_stream, "it is heard")
            end
        end
    end
    -- Not one tick between them.
    for _, name in ipairs(NAMES) do
        same("paused", {function(s) s:doubleTap("d3") end, CONTROLS[name], run(1)}, "in the same step, " .. name)
    end
end)

W.case("a long random run of controls ends as with every part there", function()
    local cues = {}
    for _, part in ipairs(FOUR_PARTS.parts) do for _, e in ipairs(part.timing) do cues[#cues + 1] = e.id end end
    local waited, taken = 0, 0
    for round = 1, 24 do
        local state = ({"playing", "paused", "prepared", "stopped"})[round % 4 + 1]
        local shown = {}
        -- A first start waits here too, for no time.
        for n, missing in ipairs{{}, state == "prepared" and ALL_PARTS or {ONE, TWO, FOUR}} do
            local seed, steps = 7919 * round, {}
            local function random(most) seed = (seed * 16807) % 2147483647; return seed % most + 1 end
            local s = inState(state, missing, {copy_first = 0})
            for step = 1, 60 do
                mark(s)
                local kind, name = random(12), nil
                if kind <= 5 then name = NAMES[random(#NAMES)]; CONTROLS[name](s)
                elseif kind <= 7 then name = cues[random(#cues)]; s:doubleTap(name)
                elseif kind <= 9 then name = "Play"; if s.ms.playback_bar then s:playTap() else s:play() end
                elseif kind == 10 then name = "Stop"; s.app:stopReadAlong()
                elseif kind == 11 then name = random(10); s:turnTo(name); name = "page " .. name
                else name = "Loop"; s.ms.loop_enabled = not s.ms.loop_enabled end
                local wait = ({0, 0.05, 0.3, 1.2, 9})[random(5)]
                s:run(wait)
                -- The copy behind the narration goes on for a while, or fails.
                local copy, how = s.copies[#s.copies], random(6)
                if copy and copy.behind and not (copy.cancelled or copy.ended) then
                    if how == 1 then copy:part() elseif how == 2 then copy:fail() end
                end
                s:frame()
                steps[step] = name .. " " .. wait
                -- The player's clock: right at once as a loading line goes, else within a second.
                if s.ms.playback_bar and s.engine.current_path then s.ms:_refreshPlaybackTimeUi() end
                if n == 1 then shown[step] = seen(s, true)
                else eq(seen(s, true), shown[step], state .. ", round " .. round .. ": " .. table.concat(steps, ", ")) end
            end
            for _, copy in ipairs(s.copies) do if not copy.behind then waited = waited + 1 end end
            taken = taken + s.taken
            noErrors(s)
        end
    end
    assert(waited > 0 and taken > 24, "first starts that waited: " .. waited .. ", parts taken out: " .. taken)
end)

W.case("the last part ends while a jump takes its part out: the jump counts", function()
    for _, name in ipairs{"Chapters", "a double tap on a1"} do
        local s = S.session{book = fourParts(), page = 10, missing = {ONE}, copy_s = 0.5, saved = {audio = FOUR, pos = at("d8"), cue = "d8"}}
        s.ms.loop_enabled = false
        go(s); s:run(0.2)
        s:run(FOUR_PARTS.by_path[FOUR].duration - s:heard() - 0.2)
        mark(s)
        if name == "Chapters" then s.ms:seekToOverlayChapter(1) else s:doubleTap("a1") end
        s:run(2)
        eq(s.taken, 1, name .. ", its part")
        eq(s.ms.state, "playing", name .. ", the session")
        eq(s.streams[#s.streams].file .. " " .. s.streams[#s.streams].start, ONE .. " 0", name .. ", the audio")
        local _, _, _, _, _, _, finished = s.app:_getSavedAlignedPosition(s.path)
        eq(finished or false, false, name .. ", not finished")
        s.app:stopReadAlong()
        eq(s:savedPosition():match("^%S+"), ONE, name .. ", the Reading position")
        noErrors(s)
    end
end)

W.case("paused, a jump to a missing part, Play without headphones, and they connect later", function()
    local shown = {}
    for i, missing in ipairs{{}, {ONE, TWO, FOUR}} do
        local s = inState("paused", missing)
        s.ms:seekToOverlayChapter(1); s:run(0.5)
        eq(s.ms.state, "paused", "the jump stays paused")
        s:connect()
        s:playTap(); s:run(0.5)
        assert(s.picker, "Choose a device")
        s:run(20)
        local picker = s.picker
        s:connect(S.ADDRESS)
        s.picker = nil
        eq(picker.connected(S.ADDRESS), true, "they connect")
        s:run(1)
        eq(s.ms.state, "playing", "narration")
        eq(s.streams[#s.streams].file .. " " .. s.streams[#s.streams].start, ONE .. " 0", "from the place of the jump")
        shown[i] = seen(s)
        noErrors(s)
    end
    eq(shown[2], shown[1], "as with every part there")
end)

W.case("a part that can't be copied: the message, and everything stays as it was", function()
    local as_before = {}
    local MESSAGE = "Could not load the built-in audiobook. Try again."
    -- The first start, with saved timing and without.
    for _, cached in ipairs{true, false} do
        local s = S.session{missing = {ONE}, cached = cached}
        go(s); s:run(1)
        if not cached then s.workers[1]:finish(); s:run(0.5) end
        s.copies[1]:fail(); s:run(1)
        eq(table.concat(s.messages, "|"), MESSAGE, "the message")
        clean(s, 1, "a first start")
    end
    -- A jump: narration, the page, Return to narration and the Reading position stay.
    for _, state in ipairs{"playing", "paused", "prepared"} do
        for _, name in ipairs{"no jump", "a double tap", "Chapters", "the Playlist", "the next chapter"} do
            for _, away in ipairs{false, true} do
                local what = state .. ", " .. name .. (away and ", browsing away" or "")
                local jump = name ~= "no jump"
                local s = inState(state, {ONE, TWO, FOUR})
                if away then s:turnTo(9); s:run(0.5) end
                mark(s)
                s.no_room = jump
                if jump then CONTROLS[name](s) end
                s:run(0.5)
                eq(s.taken, jump and 1 or 0, what .. ", a copy was tried")
                eq(table.concat(s.messages, "|"), jump and MESSAGE or "", what .. ", the message")
                eq(s.app._part_copy ~= nil, state ~= "prepared", what .. ", the copy behind goes on")
                s.messages, s.no_room = {}, nil
                -- Narration then goes on to the next part, not to the one after the jump's.
                local now = seen(s, true)
                if state == "playing" and not away then
                    s:run(25)
                    eq(s.engine.current_path, TWO, what .. ", the part that follows")
                    now = now .. seen(s, true)
                end
                local key = state .. tostring(away)
                if jump then eq(now, as_before[key], what) else as_before[key] = now end
                noErrors(s)
            end
        end
    end
end)

W.case("a large part says so before it is copied; a smaller one adds nothing", function()
    local LIMIT = 30 * 1024 * 1024
    local paint = S.UI.forceRePaint
    local ok, err = pcall(function()
        for _, form in ipairs{"bottom", "minified"} do
            for _, state in ipairs{"playing", "paused", "prepared", "stopped"} do
                for _, name in ipairs{"a double tap", "Chapters", "the next chapter", "the part ends"} do
                    for _, no_room in ipairs{false, true} do
                        local screen, result
                        -- Its size unknown (as in the other cases), at the limit, over it.
                        for n, size in ipairs(name == "the part ends" and state ~= "playing" and {} or {false, LIMIT, LIMIT + 1}) do
                            local what = table.concat({form, state, name, tostring(size), no_room and "no room" or "copied"}, ", ")
                            local s = inState(state, {ONE, TWO, FOUR}, {form = form})
                            s.Parser._part_sizes = size and {[ONE] = size, [TWO] = size, [FOUR] = size}
                            s.no_room = no_room
                            local painted, copied, at_copy = 0, 0, nil
                            function S.UI.forceRePaint() painted = painted + 1; s:frame() end -- luacheck: ignore
                            local copy = s.Parser.copyPart
                            function s.Parser.copyPart(...) -- noted here, checked below: the app catches errors
                                copied = copied + 1
                                local notice = s.app._audiobook_start_notice
                                at_copy = table.concat({painted, notice and s.windows[notice] and "notice" or "no notice",
                                    tostring(s:loadingText()), s:playButton()}, ", ")
                                return copy(...)
                            end
                            if name == "the part ends" then s:run(FOUR_PARTS.by_path[THREE].duration - s:heard() + 0.5)
                            else CONTROLS[name](s) end
                            eq(s:loadingText(), nil, what .. ", the loading line after it")
                            s:run(1)
                            eq(copied, 1, what .. ", copies")
                            if n == 3 then
                                -- A double tap that begins a session has its own notice, with the same words.
                                eq(at_copy, name == "a double tap" and (state == "prepared" or state == "stopped") and "1, notice, nil, play"
                                    or "1, no notice, Loading audiobook…, hourglass", what .. ", on the display at the copy")
                            end
                            eq(painted, n == 3 and 1 or 0, what .. ", updates")
                            eq(#s.messages, no_room and 1 or 0, what .. ", messages")
                            if n == 1 then screen = seen(s) elseif n == 2 then eq(seen(s), screen, what .. ", every refresh") end
                            -- As the line goes, the clock is right at once, not at the next poll.
                            s.ms:_refreshPlaybackTimeUi()
                            result = result or seen(s, true)
                            eq(seen(s, true), result, what .. ", the end")
                            noErrors(s)
                        end
                    end
                end
            end
        end
    end)
    S.UI.forceRePaint = paint -- luacheck: ignore
    if not ok then error(err, 0) end
end)

W.case("a part change: silent when the part is there or can be taken out, else the message", function()
    local function atEnd(opts)
        local s = S.session(opts)
        go(s); s:run(3)
        s:doubleTap("b12"); s:run(1.5)
        return s
    end
    for _, how in ipairs{"copied behind", "at once"} do
        local s = atEnd{missing = {TWO}}
        eq(s:count("copying behind: two.mp4"), 1, "copied behind")
        if how == "copied behind" then s.copies[1]:finish() end
        s:mark(); s:run(3)
        quiet(s, "part change, " .. how)
        eq(s.taken, how == "at once" and 1 or 0, how .. ", taken out")
        playing(s, "b13", nil, "the next part, " .. how, nil, (select(2, s:heard())).id)
        noErrors(s)
    end
    local s = atEnd{missing = {TWO}}
    s.no_room = true
    s:run(3)
    eq(s.ms.state, "stopped", "the session without the part")
    eq(table.concat(s.messages, "|"), "Could not load the built-in audiobook. Try again.", "the message")
    eq(s:savedPosition():match("^%S+"), ONE, "the Reading position stays in the part heard")
    noErrors(s)
end)

W.case("the copy behind the narration makes way for a jump and goes on after it", function()
    for _, state in ipairs{"playing", "paused"} do
        local s = inState(state, {ONE, TWO, FOUR})
        local older = s.copies[#s.copies]
        eq(table.concat(older.paths, " "), table.concat({TWO, FOUR, ONE}, " "), state .. ", before the jump")
        s.ms:seekToOverlayChapter(4); s:run(0.5)
        eq(older.cancelled, true, state .. ", it makes way")
        local newer = s.copies[#s.copies]
        eq(#s.copies, 2, state .. ", one goes on")
        eq(newer.behind and table.concat(newer.paths, " "), table.concat({ONE, TWO}, " "), state .. ", from the new part")
        eq(s.ms.state, state, state .. ", the session")
        -- After sleep none runs while paused, and a jump starts none.
        if state == "paused" then
            s.app:_stopPartCopy()
            s.ms:seekToOverlayChapter(1); s:run(0.5)
            eq(s.taken, 2, "another part")
            eq(#s.copies, 2, "no copy by itself")
        end
        noErrors(s)
        -- Sleep before the tick in which it goes on: none runs into sleep.
        s = inState(state, {ONE, TWO, FOUR})
        s.ms:seekToOverlayChapter(4)
        eq(s.taken, 1, state .. ", its part")
        s.app:onSuspend()
        local before = #s.copies
        s:run(2)
        eq(#s.copies, before, state .. ", copies started after sleep began")
        eq(s.app._part_copy, nil, state .. ", nothing runs")
    end
end)

W.case("other controls while a first start waits", function()
    -- A chapter picked, or a word tapped, begins there at once; the wait is over.
    for name, id in pairs{Chapters = "a1", ["a double tap"] = "d3"} do
        for _, begun in ipairs{"cold", "prepared"} do
            local what = begun .. ", " .. name
            local s = S.session{book = fourParts(), page = 5, missing = ALL_PARTS, saved = {audio = THREE, pos = IN_B6, cue = "b6"},
                settings = {keep_media_overlay_bar = begun == "prepared"}}
            if begun == "prepared" then s.app:_restoreAlignedOverlaySession(); s:run(0.5); go(s, "tap") else go(s) end
            s:run(0.5)
            eq(s.app._overlay_job and s.app._overlay_job.part, THREE, what .. ", it waits")
            CONTROLS[name](s); s:run(0.5)
            local waits = begun == "cold" and name == "a double tap" -- no player yet: a first start itself
            eq(s.copies[1].cancelled, true, what .. ", the older copy")
            eq(s.app._overlay_job ~= nil, waits, what .. ", a wait")
            if waits then s.copies[2]:finish(); s:run(0.3) end
            eq(s:loadingText(), nil, what .. ", the loading line")
            local cue = FOUR_PARTS.cue_by_id[id]
            eq(#s.streams, 1, what .. ", one start")
            eq(string.format("%s %.3f", s.streams[1].file, s.streams[1].start), string.format("%s %.3f", cue.audio_path, cue.start_time), what .. ", its place")
            eq(s:shownHighlight(), id, what .. ", the narration highlight")
            eq(#s.ms.playlist_files, 4, what .. ", the parts that follow")
            noErrors(s)
        end
    end
    -- Skip, Back and the headphones do nothing, as while the book loads; Play says that it loads.
    for _, begun in ipairs{"cold", "prepared"} do
        local s = S.session{book = fourParts(), page = 5, missing = ALL_PARTS, saved = {audio = THREE, pos = IN_B6, cue = "b6"},
            settings = {keep_media_overlay_bar = begun == "prepared"}}
        if begun == "prepared" then s.app:_restoreAlignedOverlaySession(); s:run(0.5); go(s, "tap") else go(s) end
        s:run(0.5)
        s:tapPlayer("forward"); s:tapPlayer("back"); s:press(163); s:press(165); s:press(119); s:run(0.5)
        eq(#s.messages, 0, begun .. ", messages")
        for _, how in ipairs{"playTap", "play"} do
            s.messages = {}
            s[how](s); s:run(0.5)
            eq(table.concat(s.messages, "|"), "Still loading. Playback starts when ready.", begun .. ", Play once more")
        end
        eq(#s.copies, 1, begun .. ", the same copy")
        s.copies[1]:finish(); s:run(0.3)
        eq(string.format("%s %.3f %d", s.streams[1].file, s.streams[1].start, #s.streams), string.format("%s %.3f 1", THREE, IN_B6), begun .. ", the first request")
        noErrors(s)
    end
end)

W.case("Play on a prepared player leaves the reader's page alone, its part there or not", function()
    local shown = {}
    for i, missing in ipairs{{}, ALL_PARTS} do
        local s = inState("prepared", missing, {tail = 0.7}) -- a part goes on after its last sentence
        s:turnTo(9); s:run(0.5)
        go(s, "tap"); s:run(0.3)
        if i == 2 then
            eq(s:loadingText(), "Loading audiobook…", "the loading line")
            s.copies[1]:finish(); s:run(0.3)
        end
        local stream = s.streams[1]
        shown[i] = string.format("%s %.3f %.3f", stream.file, stream.start, s.engine:getDuration())
        -- Until the next sentence turns it, the page is the reader's.
        for _, after in ipairs{0.5, 2} do
            s:run(stream.spawned_at + after - W.now())
            shown[i] = table.concat({shown[i], s.page, s:shownPage(), s:shownHighlight(),
                tostring(s.app._readaloud_browsing_away or false), s.ms.state}, " ")
            if after == 0.5 then eq(s:shownPage(), 9, "the page") end
        end
        noErrors(s)
    end
    eq(shown[2], shown[1], "without the part")
end)

W.case("a prepared player has its part's own length at Play, however the wait for the part ended", function()
    for _, ends in ipairs{"copied", "Cancel", "sleep"} do
        local s = inState("prepared", ALL_PARTS, {tail = 1.7}) -- the timing doesn't say how long the part goes on
        local length = FOUR_PARTS.by_path[THREE].duration
        eq(string.format("%.3f", s.engine:getDuration()), string.format("%.3f", length), ends .. ", from the timing")
        go(s, "tap"); s:run(0.3)
        if ends == "copied" then s.copies[1]:finish()
        else
            s.copies[1]:part() -- the part is there, but the wait hasn't seen it
            if ends == "Cancel" then s.app:_cancelOverlayLoad() else s.app:onSuspend(); s.app._bt_suspended = false end
            s:run(0.5)
            s:mark(); go(s, "tap")
        end
        s:run(0.05)
        eq(#s.streams, 1, ends .. ", narration")
        eq(string.format("%.3f", s.engine:getDuration()), string.format("%.3f", length + 1.7), ends .. ", the part's own")
    end
end)

W.case("a player prepared without its audio part shows the saved place", function()
    for _, cached in ipairs{true, false} do
        local shown = {}
        for i, missing in ipairs{{ONE, TWO, FOUR}, ALL_PARTS} do
            local s = S.session{book = fourParts(), page = 5, missing = missing, cached = cached, settings = {keep_media_overlay_bar = true},
                saved = {audio = THREE, pos = IN_B6, cue = "b6"}}
            local popen, asked = io.popen, 0
            io.popen = function(command, ...) -- luacheck: ignore
                if command:find(THREE, 1, true) then asked = asked + 1 end
                return popen(command, ...)
            end
            s.app:_restoreAlignedOverlaySession(); s:run(0.5)
            if not cached then s.workers[1]:finish(); s:run(0.5) end
            io.popen = popen -- luacheck: ignore
            if i == 2 then eq(asked, 0, "commands that look for the missing part") end
            local bar = s.ms.playback_bar
            shown[i] = table.concat({bar.chapter_title, bar.current_time_str, tostring(bar.progress), s:savedPosition(), s:playButton(), s.page}, " | ")
            eq(#s.copies, 0, "copies at the opening")
            -- Play whose copy fails or is canceled leaves it as it was.
            if i == 2 then
                for _, ends in ipairs{"fail", "cancel"} do
                    go(s, "tap"); s:run(0.3)
                    eq(s:loadingText(), "Loading audiobook…", "the loading line")
                    if ends == "fail" then s.copies[#s.copies]:fail() else s.app:_cancelOverlayLoad() end
                    s:run(0.3)
                    eq(bar.chapter_title .. " | " .. bar.current_time_str, "Chapter Two | " .. shown[1]:match("| ([^|]-) |"), "shown after it: " .. ends)
                end
            end
            noErrors(s)
        end
        assert(shown[1]:find("Chapter Two | 0:14 /", 1, true), shown[1])
        eq(shown[2], shown[1], "without its part, as with it")
    end
end)

W.case("a player prepared without a saved place has none to count from: nothing starts", function()
    for _, name in ipairs{"Skip", "Back", "the next chapter", "the chapter before", "Sentence", "Sentence back", "the progress pill"} do
        local s = S.session{book = fourParts(), page = 5, settings = {keep_media_overlay_bar = true}}
        s.app:_restoreAlignedOverlaySession(); s:run(0.5)
        CONTROLS[name](s); s:run(3)
        eq(s.ms.state, "stopped", name .. ", the session")
        eq(s.engine.current_path, nil, name .. ", the part")
        eq(#s.streams, 0, name .. ", audio")
        eq(s.engine:getPosition(), 0, name .. ", the time")
        go(s); s:run(1)
        eq(string.format("%s %.3f", s.streams[1].file, s.streams[1].start), "/b/three.mp4 10.107", name .. ", then Play: the page")
        noErrors(s)
    end
end)

W.case("the parts are copied in listening order from the one that plays", function()
    local missing, started, stopped = {}, {}, 0
    local files = {}
    for i = 1, 5 do files[i] = {path = "/p" .. i}; missing["/p" .. i] = i ~= 3 end
    local app = setmetatable({
        media_sync = {overlay_mode = true, media_engine = {current_path = "/p3"}, playlist_files = files},
        _smil_parser = {partReady = function(_, path) return not missing[path] end},
        _smil_by_file = {["/p3"] = {}, ["/p5"] = {}},
        _startPartCopy = function(self, _, paths, behind)
            assert(behind, "it yields to the narration")
            started[#started + 1] = table.concat(paths, " ")
            self._part_copy = {paths = paths, cancel = function() stopped = stopped + 1 end}
        end,
    }, {__index = S.Audiobook})
    app:_copyPartsBehind()
    eq(started[1], "/p4 /p5 /p1 /p2", "from the third part")
    app:_copyPartsBehind()
    missing["/p4"] = nil
    app:_copyPartsBehind()
    eq(#started, 1, "a copy at the right part goes on")
    app.media_sync.media_engine.current_path, missing["/p5"] = "/p5", nil
    app._part_copy.paths = {"/p2", "/p1"}
    app:_copyPartsBehind()
    eq(started[2], "/p1 /p2", "a copy at another part starts over")
    missing = {}
    app:_copyPartsBehind()
    eq(#started, 2, "nothing is missing")
end)

-- What is known isn't asked again -----------------------------------------------------------

W.case("a second start asks for nothing the first one learned", function()
    local popen, asked = io.popen, {}
    io.popen = function(command, ...) asked[#asked + 1] = command; return popen(command, ...) end -- luacheck: ignore
    local function count(text)
        local n = 0
        for _, command in ipairs(asked) do if command:find(text, 1, true) then n = n + 1 end end
        return n
    end
    local lfs = package.loaded["libs/libkoreader-lfs"]
    local attributes, size = lfs.attributes, 5
    lfs.attributes = function(file, ...)
        if file == ONE then return {size = size, modification = 7} end
        return attributes(file, ...)
    end
    local ok, err = pcall(function()
        local s = S.session{saved = A8, page = 2}
        go(s); s:run(1)
        eq(count("unzip -l"), 1, "looks for narration in the book")
        local lengths, duration = count("'/invented/bin/ffprobe'"), s.engine.current_duration
        eq(lengths, 1, "times a part's length is asked for")
        eq(string.format("%.6f", duration), string.format("%.6f", BOOK.by_path[ONE].duration), "the length")
        s.app:stopReadAlong(); s:run(0.5)
        asked = {}
        s:mark(); go(s, "double tap", "a6"); s:run(0.5)
        eq(count("unzip"), 0, "looks into the same book again")
        eq(count("ffprobe") + count("ffmpeg"), 0, "asks for the same part's length again")
        eq(count("gst-"), 0, "looks for a player it doesn't use")
        eq(s.engine.current_duration, duration, "the same length")
        eq(s.streams[#s.streams].start, from("a6"), "the same place")
        -- Another file under the same name is asked again.
        s.app:stopReadAlong(); s:run(0.5)
        s.epub = {size = s.epub.size + 1, modification = s.epub.modification + 100}
        asked = {}
        s.app:_documentHasMediaOverlays(s.path)
        eq(count("unzip -l"), 1, "a book replaced")
        size = 6
        for _ = 1, 2 do s.engine:_durationOf(ONE) end
        eq(count("'/invented/bin/ffprobe'"), 1, "a part replaced")
    end)
    io.popen, lfs.attributes = popen, attributes -- luacheck: ignore
    if not ok then error(err, 0) end
end)
T.finish()
