-- run-host:
-- covers: forks/audiobook.koplugin/btmanager.lua forks/audiobook.koplugin/main.lua
-- covers: forks/audiobook.koplugin/synccontroller.lua forks/audiobook.koplugin/airpodsstate.lua
-- covers: forks/audiobook.koplugin/audiobookplayer.lua forks/audiobook.koplugin/btmediacontrol.lua
-- covers: forks/audiobook.koplugin/mediaengine.lua forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- rounds: checkout installed
-- Text-to-speech across a sleep with Bluetooth headphones: the sentence heard before it starts again 1.5 s after the
-- sound is back, once. What the reader does in that time wins: a pause, a close, a skip, a menu, another sleep. After
-- a rotation it is the same sentence in the new layout, or silence when the page cannot show which one it was.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
T.koreader()
local W = T.use("sleep")
local advance = W.advance
local function noop() end
local state, plugin, playback, settings, tts_starts
local function setup(options)
    state, plugin, playback, settings = W.setup(options)
    playback.state, tts_starts = "stopped", 0
end
-- Runs until the sound is back and the sentence is about to start again.
local function restartPending()
    for _ = 1, 200 do
        if plugin._suspend_tts_sentence == nil then break end
        advance(0.1)
    end
    return plugin._suspend_tts_sentence == nil and plugin._bt_wake_request and tts_starts == 0
end

-- Text-to-speech: the second sleep comes after the route is back, in the
-- 1.5 s before the sentence restarts. The next wake restarts that sentence.
setup()
plugin.tts_engine = { forceKillAll = noop, BACKENDS = { PIPER = "piper" }, backend = "espeak" }
plugin.sync_controller = {
    STATE = { PLAYING = "playing", PAUSED = "paused" }, state = "playing",
    reading_sentence_idx = 7, parsed_data = {},
    isPlaying = function(self) return self.state == "playing" end,
    isPaused = function(self) return self.state == "paused" end,
    readNextSentence = function(self)
        tts_starts = tts_starts + 1
        eq(self.reading_sentence_idx, 6, "restarts the sentence it was reading")
    end,
}
plugin:onSuspend()
check(plugin.sync_controller.state == "paused" and plugin._suspend_was_playing,
    "speech pauses for sleep and is owed after it")
W.sleep()
plugin:onResume()
check(restartPending(), "route back, sentence restart pending")
plugin:onSuspend()
W.sleep()
eq(tts_starts, 0, "no speech behind the sleep screen")
plugin:onResume()
advance(20)
check(tts_starts == 1 and plugin.sync_controller.state == "playing",
    ("speech restarts after the second wake (starts=%d)"):format(tts_starts))

-- A text-to-speech session with the mini bar's own handlers from
-- synccontroller.lua, around a stub bar widget.
local SyncController = dofile(T.plugin() .. "/synccontroller.lua")
local function ttsSession(opts)
    setup(opts)
    plugin.tts_engine = { forceKillAll = noop, pause = noop, resume = noop,
        BACKENDS = { PIPER = "piper" }, backend = "espeak" }
    local controller = SyncController:new{ plugin = plugin, tts_engine = plugin.tts_engine }
    controller.state, controller.reading_sentence_idx, controller.parsed_data = "playing", 7, {}
    if not (opts and opts.real_chain) then
        controller.readNextSentence = function() tts_starts = tts_starts + 1 end
    end
    local real_dofile, bar = dofile, nil
    dofile = function(path)
        if not path:find("audiobookplayer", 1, true) then return real_dofile(path) end
        return { new = function(_, options)
            bar = options
            options.show, options.hide = noop, noop
            options.updatePlayState, options.setSuppressed = noop, noop
            options.updateSleepTimer, options.isVisible = noop, function() return true end
            return options
        end }
    end
    local ok, err = pcall(controller.showPlaybackBar, controller)
    dofile = real_dofile
    assert(ok, err)
    plugin.sync_controller = controller
    return assert(bar, "the mini bar was built")
end
local function sleepAndWake(after)
    plugin:onSuspend()
    W.sleep()
    plugin:onResume()
    advance(after)
end

-- In the wake window the reader taps the mini bar's Play, then Pause.
-- The pause wins over the resume the wake still owes: at the next wake, and
-- when no sleep follows, before the route is back and in the 1.5 s before
-- the sentence restarts.
local bar = ttsSession()
sleepAndWake(1.5)
check(plugin._bt_wake_request and tts_starts == 0, "the wake still owes the restart")
bar.on_play_pause()
check(plugin.sync_controller.state == "playing" and plugin._bt_wake_request, "Play keeps the owed resume")
bar.on_play_pause()
eq(plugin.sync_controller.state, "paused", "the reader paused")
sleepAndWake(20)
check(tts_starts == 0 and plugin.sync_controller.state == "paused",
    ("the bar's pause survives the next sleep (starts=%d state=%s)"):format(tts_starts, plugin.sync_controller.state))
bar = ttsSession()
sleepAndWake(1.5)
bar.on_play_pause(); bar.on_play_pause()
advance(20)
check(tts_starts == 0 and plugin.sync_controller.state == "paused",
    ("the route coming back does not override the pause (starts=%d)"):format(tts_starts))
bar = ttsSession()
plugin:onSuspend()
W.sleep()
plugin:onResume()
check(restartPending(), "route back, sentence restart pending")
bar.on_play_pause(); bar.on_play_pause()
advance(20)
check(tts_starts == 0 and plugin.sync_controller.state == "paused",
    ("the pending restart does not override the pause (starts=%d)"):format(tts_starts))
-- Play alone in the window, then sleep: it was playing, so the next wake restarts.
bar = ttsSession()
sleepAndWake(1.5)
bar.on_play_pause()
sleepAndWake(20)
check(tts_starts == 1 and plugin.sync_controller.state == "playing", "Play then sleep restarts after the wake")

-- Automatic reconnect off: a sleep in the 1.5 s before the sentence
-- restarts cancels it, so no speech starts behind the sleep screen; the next
-- wake restarts that sentence. A bar pause in that window is kept too.
ttsSession({ auto = false })
sleepAndWake(0.5)
check(plugin._suspend_tts_sentence == nil and tts_starts == 0, "sentence restart pending")
plugin:onSuspend()
advance(1.5)
eq(tts_starts, 0, "no speech behind the sleep screen")
W.sleep()
plugin:onResume()
advance(20)
check(tts_starts == 1 and plugin.sync_controller.state == "playing",
    ("speech restarts once after the next wake (starts=%d)"):format(tts_starts))
bar = ttsSession({ auto = false })
sleepAndWake(0.5)
bar.on_play_pause(); bar.on_play_pause()
advance(20)
check(tts_starts == 0 and plugin.sync_controller.state == "paused",
    ("the restart does not override the bar's pause (starts=%d)"):format(tts_starts))

-- Closing the mini bar cancels the pending restart with reconnect on or off.
for _, auto in ipairs({ true, false }) do
    bar = ttsSession({ auto = auto })
    sleepAndWake(0.5)
    for _ = 1, 200 do
        if plugin._wake_restart then break end
        advance(0.1)
    end
    check(plugin._wake_restart and tts_starts == 0, "sentence restart pending")
    bar.on_close()
    local controller = plugin.sync_controller
    check(controller.state == "stopped" and not controller.playback_bar, "the reader closed the bar")
    advance(20)
    check(tts_starts == 0 and controller.state == "stopped" and not controller.playback_bar, ("the bar's close cancels the restart (reconnect=%s starts=%d state=%s)")
            :format(tostring(auto), tts_starts, controller.state))
end

-- A rolling document holding the sentences in order, one space apart.
-- Xpointers are character offsets. show(a, b) shows characters a..b and
-- returns that view's parse: a sentence the view's edge cuts is a fragment.
local tdoc
local function textDocument(texts)
    local full = table.concat(texts, " ")
    local starts, at = {}, 1
    for i, text in ipairs(texts) do starts[i] = at; at = at + #text + 1 end
    local view = { 1, #full }
    local function page() return full:sub(view[1], view[2]) end
    local function n(xp) return tonumber(xp:match("^xp(%d+)$")) end
    local doc = plugin.ui.document
    plugin.ui.rolling = {}
    doc.getTextFromPositions = function()
        return { text = page(), pos0 = "xp" .. view[1], pos1 = "xp" .. view[2] }
    end
    doc.compareXPointers = function(_, a, b)
        a, b = n(a), n(b)
        if a == b then return 0 end
        return b > a and 1 or -1
    end
    doc.getTextFromXPointers = function(_, a, b) return full:sub(n(a), n(b) - 1) end
    -- The live remap's scan of nearby pages finds nothing new here.
    doc.getCurrentPos, doc.gotoPos = function() return 0 end, noop
    plugin.getCurrentPageText = page
    local d = { texts = texts }
    -- First character of sentence i (plus skip), last one (or keep characters).
    function d.at(i, skip) return starts[i] + (skip or 0) end
    function d.last(i, keep) return starts[i] + (keep or #texts[i]) - 1 end
    function d.show(a, b)
        view = { a, b }
        local parse = {}
        for i, text in ipairs(texts) do
            local x, y = math.max(starts[i], a), math.min(starts[i] + #text - 1, b)
            if x <= y then parse[#parse + 1] = { index = i, text = full:sub(x, y) } end
        end
        return parse
    end
    return d
end

-- Run the real sentence reader and stub only the audio and highlight work.
-- layout: { texts = the document's sentences, to = the last character the
-- page before sleep shows, from = the sentence a "read from here" started
-- at }; by default 20 sentences, all on the page, read from the top.
local function wakeTtsChain(auto, pause_on_menu, before_route, layout)
    local player = ttsSession({ auto = auto, real_chain = true })
    settings.pause_on_menu = pause_on_menu
    local controller = plugin.sync_controller
    local texts, dispatched = {}, {}
    for i = 1, 20 do
        texts[i] = layout and layout.texts[i] or ("Sentence " .. i)
    end
    tdoc = textDocument(texts)
    local from = layout and layout.from or 1
    local sentences = tdoc.show(1, layout and layout.to or tdoc.last(#texts))
    if from > 1 then
        -- The page shows every line; the parse holds it from the selection on.
        local suffix = {}
        for i = from, #sentences do suffix[#suffix + 1] = sentences[i] end
        sentences = suffix
    end
    controller.parsed_data = { sentences = sentences }
    if from > 1 then
        -- 7 is still the sentence heard.
        local parts = {}
        for i, sentence in ipairs(sentences) do parts[i] = sentence.text end
        controller.parsed_data.text = table.concat(parts, " ")
        controller.reading_sentence_idx = 7 - from + 1
    end
    controller.total_sentences = #sentences
    controller._highest_dispatched_idx = 7
    controller._piper_abandoned = true
    plugin.tts_engine.espeak_bin = "espeak"
    plugin.tts_engine.usePrefetched = function() return true end
    plugin.tts_engine.current_audio_file = "sentence.wav"
    plugin.tts_engine.stop = noop
    controller.highlight_manager = { clearHighlights = noop }
    controller._cleanConcatFiles = noop
    controller.applySentenceTiming = noop
    controller.beginSentencePlayback = function(self, sentence)
        dispatched[#dispatched + 1] = sentence.index
        self.state = self.STATE.PLAYING
        self._highest_dispatched_idx = sentence.index
    end
    if before_route then
        plugin:onSuspend()
        W.sleep()
        plugin:onResume()
        before_route(controller)
    else
        sleepAndWake(0.5)
    end
    for _ = 1, 200 do
        if plugin._wake_restart then break end
        advance(0.1)
    end
    check(plugin._wake_restart and #dispatched == 0, "sentence restart pending")
    return player, controller, dispatched
end

-- Wake redispatches the sentence heard before sleep.
for _, auto in ipairs({ true, false }) do
    local _, _, dispatched = wakeTtsChain(auto)
    advance(20)
    eq(table.concat(dispatched, ","), "7", "wake dispatches sentence 7 once")
end

-- The reader rotates the Kobo: the page now shows characters a..b.
local function relayout(controller, a, b)
    local old = controller.parsed_data.sentences
    local reflow = tdoc.show(a, b)
    controller.text_parser = { parse = function() return { sentences = reflow } end }
    controller.current_sentence = old[7]
    controller.highlightCurrentSentence = noop
    controller.playback_bar.updateProgress = noop
    controller:_remapAfterRotation()
end
local function reflowTts(controller)
    relayout(controller, tdoc.at(5), tdoc.last(20))
end

for _, auto in ipairs{ true, false } do
    local _, controller, dispatched = wakeTtsChain(auto)
    reflowTts(controller)
    advance(20)
    eq(table.concat(dispatched, ","), "7", "rotation after route check restarts sentence 7 once")
end
local _, _, early_reflow = wakeTtsChain(true, nil, reflowTts)
advance(20)
eq(table.concat(early_reflow, ","), "7", "rotation before route check restarts sentence 7 once")

local _, rotated_controller, repeated_wake = wakeTtsChain(true)
reflowTts(rotated_controller)
sleepAndWake(20)
eq(table.concat(repeated_wake, ","), "7", "another sleep retains the original sentence through relayout")

local _, new_session, superseded_wake = wakeTtsChain(false)
reflowTts(new_session)
new_session._chain_generation = new_session._chain_generation + 1
advance(20)
eq(#superseded_wake, 0, "a new text-to-speech session supersedes the pending wake after relayout")

_, new_session, superseded_wake = wakeTtsChain(false)
reflowTts(new_session)
new_session._chain_generation = new_session._chain_generation + 1
new_session.state, new_session.reading_sentence_idx = "playing", 4
sleepAndWake(20)
eq(table.concat(superseded_wake, ","), "8", "another sleep uses the newer session's sentence")

-- A repeated line: wake resumes the occurrence heard before sleep, or
-- stays paused when the rotated page cannot show which one it is.
-- texts: the sentences that differ from "Sentence i"; from: the first
-- sentence on the rotated page; to: the last on the page before sleep
-- (all 20 when not given).
local function repeatedWake(auto, texts, from, to)
    local all = {}
    for i = 1, 20 do all[i] = texts[i] or ("Sentence " .. i) end
    local layout = { texts = all }
    if to then
        local d = textDocument(all)
        layout.to = d.last(to)
    end
    local _, controller, dispatched = wakeTtsChain(auto, nil, nil, layout)
    relayout(controller, tdoc.at(from), tdoc.last(20))
    advance(20)
    return dispatched, controller
end
for _, auto in ipairs{ true, false } do
    -- The original (7) is off the rotated page; a later copy (11) is on it.
    local dispatched, controller = repeatedWake(auto, { [7] = "Refrain.", [11] = "Refrain." }, 9)
    check(#dispatched == 0 and controller.state == "paused", ("a later copy of the line is not the one heard (reconnect=%s dispatched %s)")
            :format(tostring(auto), table.concat(dispatched, ",")))
    -- The same with the same lines around it.
    dispatched, controller = repeatedWake(auto, { [6] = "Over.", [7] = "Refrain.", [8] = "And over.",
        [10] = "Over.", [11] = "Refrain.", [12] = "And over." }, 9)
    check(#dispatched == 0 and controller.state == "paused",
        "a later copy with the same lines around it is not the one heard (dispatched " .. table.concat(dispatched, ",") .. ")")
    -- Both on the rotated page: the original.
    dispatched = repeatedWake(auto, { [6] = "Over.", [7] = "Refrain.", [8] = "And over.",
        [10] = "Over.", [11] = "Refrain.", [12] = "And over." }, 5)
    eq(table.concat(dispatched, ","), "7", "the occurrence heard (dispatched " .. table.concat(dispatched, ",") .. ")")
end
for _, auto in ipairs{ true, false } do
    -- The rotated page shares only the page's last line (8) with the page
    -- before sleep, and holds a later copy of 6-8 (15-17).
    local dispatched, controller = repeatedWake(auto, { [6] = "Over.", [7] = "Refrain.", [8] = "And over.",
        [15] = "Over.", [16] = "Refrain.", [17] = "And over." }, 8, 8)
    check(#dispatched == 0 and controller.state == "paused",
        "a later copy of the passage is not the one heard (dispatched " .. table.concat(dispatched, ",") .. ")")
end

-- A page edge cuts a sentence next to the one heard, or the one
-- heard itself: it still resumes there.
local function cutWake(auto, before_to, after_from, after_to)
    local texts = {}
    for i = 1, 20 do texts[i] = "Sentence " .. i .. " has a few words." end
    texts[6] = "Sentence six runs long and is cut after it."
    texts[8] = "Sentence eight is cut by the old page edge."
    local _, controller, dispatched = wakeTtsChain(auto, nil, nil,
        { texts = texts, to = before_to(textDocument(texts)) })
    relayout(controller, after_from(tdoc), after_to and after_to(tdoc) or tdoc.last(20))
    advance(20)
    return dispatched, controller
end
for _, auto in ipairs{ true, false } do
    -- Before sleep, 8 was cut by the page's bottom; after the rotation the
    -- page starts inside 6. Only 7 is whole on both.
    local dispatched = cutWake(auto, function(d) return d.last(8, #"Sentence eight is cut") end,
        function(d) return d.at(6, #"Sentence six ") end)
    eq(table.concat(dispatched, ","), "7", ("the sentence heard resumes between cut neighbors (reconnect=%s dispatched %s)")
            :format(tostring(auto), table.concat(dispatched, ",")))
    -- The rotated page ends inside the sentence heard.
    dispatched = cutWake(auto, function(d) return d.last(10) end,
        function(d) return d.at(3) end, function(d) return d.last(7, 12) end)
    eq(table.concat(dispatched, ","), "7",
        "cut at the rotated page's bottom (dispatched " .. table.concat(dispatched, ",") .. ")")
    -- The rotated page starts inside the sentence heard.
    dispatched = cutWake(auto, function(d) return d.last(10) end, function(d) return d.at(7, 9) end)
    eq(table.concat(dispatched, ","), "7",
        "cut at the rotated page's top (dispatched " .. table.concat(dispatched, ",") .. ")")
end

-- Copies of the sentence heard next to it or above a "read from
-- here" selection: wake resumes the one heard, or stays paused when it is
-- off the rotated page.
local function nearWake(auto, texts, from, after_from)
    local all = {}
    for i = 1, 20 do all[i] = texts[i] or ("Sentence " .. i) end
    local _, controller, dispatched = wakeTtsChain(auto, nil, nil, { texts = all, from = from })
    relayout(controller, tdoc.at(after_from), tdoc.last(20))
    advance(20)
    return dispatched, controller
end
for _, auto in ipairs{ true, false } do
    -- The same short line twice in a row: the first one was heard.
    local dispatched = nearWake(auto, { [7] = "I.", [8] = "I." }, 1, 5)
    eq(table.concat(dispatched, ","), "7",
        ("an adjacent copy of the line heard (reconnect=%s dispatched %s)"):format(tostring(auto), table.concat(dispatched, ",")))
    -- The line heard is off the rotated page; the copy right after it is on it.
    local controller
    dispatched, controller = nearWake(auto, { [7] = "I.", [8] = "I." }, 1, 8)
    check(#dispatched == 0 and controller.state == "paused",
        "the copy after an off-page line is not the one heard (dispatched " .. table.concat(dispatched, ",") .. ")")
    -- Read from here at 7; the page holds a copy of it higher up (3).
    dispatched = nearWake(auto, { [3] = "Refrain.", [7] = "Refrain." }, 7, 2)
    eq(table.concat(dispatched, ","), "7",
        "read from here resumes the line heard, not the copy above it (dispatched " .. table.concat(dispatched, ",") .. ")")
    dispatched = nearWake(auto, {}, 7, 2)
    eq(table.concat(dispatched, ","), "7",
        "read from here resumes the line heard (dispatched " .. table.concat(dispatched, ",") .. ")")
end

-- Mini bar navigation supersedes the wake's stored place.
for _, auto in ipairs({ true, false }) do
    for _, move in ipairs({
        { "skip forward", function(player) player.on_skip_forward() end, "8,9" },
        { "skip back", function(player) player.on_skip_back() end, "6,7" },
        { "seek to the same sentence", function(player) player.on_seek(0.35) end, "7,8" },
    }) do
        local player, controller, dispatched = wakeTtsChain(auto)
        move[2](player)
        check(not plugin._wake_restart and not plugin._bt_wake_request, move[1] .. " cancels the wake restart")
        advance(20)
        controller:readNextSentence()
        eq(table.concat(dispatched, ","), move[3], move[1] .. " keeps its sentence chain")
    end

    local player, controller, dispatched = wakeTtsChain(auto)
    local page = 1
    local document = plugin.ui.document
    document.getToc = function() return { { page = 1 }, { page = 5 } } end
    document.getCurrentPage = function() return page end
    document.gotoPage = function(_, target) page = target end
    plugin.getCurrentPageText = function() return "New chapter" end
    controller.start = function(self) self:seekToProgress(0) end
    -- The chapter's delayed start would come after the old wake restart.
    advance(0.8)
    player.on_next_chapter()
    advance(20)
    check(page == 5 and table.concat(dispatched, ",") == "1", "chapter jump dispatches only its own sentence")
end

-- A reader menu holds the pending sentence until it closes.
for _, auto in ipairs({ true, false }) do
    local _, controller, dispatched = wakeTtsChain(auto)
    plugin:onShowReaderMenu()
    advance(20)
    check(#dispatched == 0 and controller:isPaused(), "speech stays paused under the open menu")
    plugin:onCloseReaderMenu()
    advance(20)
    eq(table.concat(dispatched, ","), "7", "closing the menu restarts sentence 7 once")

    _, controller, dispatched = wakeTtsChain(auto)
    plugin:onShowReaderMenu()
    plugin:onCloseReaderMenu()
    check(#dispatched == 0 and controller:isPaused(), "closing the menu early keeps the wake delay")
    advance(20)
    eq(table.concat(dispatched, ","), "7", "the pending timer dispatches after an early close")

    _, _, dispatched = wakeTtsChain(auto, false)
    plugin:onShowReaderMenu()
    advance(20)
    eq(table.concat(dispatched, ","), "7", "wake restarts under the menu when pause on menu is off")

    -- Native menus use the bar's overlay detector without sending menu events.
    local player
    player, controller, dispatched = wakeTtsChain(auto)
    local overlay_open = true
    player._isOverlayActive = function() return overlay_open end
    advance(20)
    check(#dispatched == 0 and controller:isPaused(), "speech stays paused under a native menu")
    overlay_open = false
    controller:resume(true)
    check(controller:isPaused(), "overlay auto-resume leaves the restart to wake")
    advance(0.3)
    eq(table.concat(dispatched, ","), "7", "closing the native menu restarts sentence 7 once")
end

T.finish()
