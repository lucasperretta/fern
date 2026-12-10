-- run-host: {fork} {tmp}
-- Sentence focus moves straight from the old sentence to the new one when the
-- reader re-positions narration. A double tap (play from this sentence)
-- restarts the session at the tapped cue: MediaSync:start() soft-stops the
-- running part and _startSmilPlayback then navigates to the entry
-- (main.lua do_start). That soft stop must not drop the focus mask, or the
-- whole page repaints at full ink for the restart gap before the new sentence
-- is focused. Uses the real HighlightManager on the speed-world session; each
-- coalesced setDirty becomes one painted frame, recorded as the focused cue
-- (or "none" when the page is painted without the mask).
-- Arguments: the plugin dir and an empty temporary directory.
local root = assert(arg[1], "pass the plugin dir") .. "/"
local W = dofile(root .. "tests/support/speed-world.lua").load(root)
W.tmp = assert(arg[2], "pass an empty temporary directory")
package.loaded["ffi/blitbuffer"] = package.loaded["ffi/blitbuffer"] or {}
local HighlightManager = dofile(root .. "highlightmanager.lua")
local R = W.runner("focus reposition")
local book = W.sampleBook()
local function cue(id) return assert(book.cue_by_id[id], id) end
local noop = function() end

local function session()
    local s = W.session(book, {settings = {aligned_focus_dim = 50}})
    local ui, doc = s.app.ui, s.app.ui.document
    ui.dialog = {}
    ui.view = {footer_visible = false, registerViewModule = noop}
    ui.rolling.current_header_height = 0
    -- One 30 px line per cue, in page order.
    local function boxesFor(id)
        local e = book.cue_by_id[id]
        if not (e and s.page >= e.page and s.page <= (e.page_to or e.page)) then return {} end
        local row = 0
        for _, other in ipairs(book.by_path[e.audio_path].timing) do
            if other == e then break end
            if other.page == e.page then row = row + 1 end
        end
        return {{x = 20, y = 20 + 40 * row, w = 500, h = 30}}
    end
    doc.clearSelection = noop
    doc.getTextFromXPointers = function(_, a) return a end
    doc.getScreenBoxesFromPositions = function(_, a) return boxesFor(a) end
    local hm = HighlightManager:new{ui = ui, plugin = s.app, style = "underline"}
    hm._fragmentTextRange = function(_, _, id) return id, id, id end
    hm._fragmentOnCurrentDoc = function() return false end
    local hs = hm.highlightSentence
    hm.highlightSentence = function(self, c, ...)
        local ok = hs(self, c, ...)
        s.painted = ok and c.fragment_id or nil
        return ok
    end
    s.hm, s.ms.highlight_manager = hm, hm

    -- The screen: setDirty from the reader dialog repaints it on the next tick.
    s.frames, s.refreshes = {}, {}
    local scheduled = false
    W.UI.setDirty = function(_, widget, mode, region)
        if widget ~= ui.dialog then return end
        s.refreshes[#s.refreshes + 1] = {mode = mode, full = region == nil, t = W.now()}
        if scheduled then return end
        scheduled = true
        W.UI:nextTick(function()
            scheduled = false
            local dimmed = false
            hm:_paintOverlay({lightenRect = function() dimmed = true end,
                paintRect = noop, invertRect = noop, darkenRect = noop}, 0, 0)
            local focus = dimmed and hm._aligned_sentence and hm._aligned_sentence.fragment_id or "none"
            local last = s.frames[#s.frames]
            if not last or last.focus ~= focus or last.page ~= s.page then
                s.frames[#s.frames + 1] = {focus = focus, page = s.page, t = W.now()}
            end
        end)
    end
    s:start()
    s.ms.playlist_files = s.playlist
    return s
end

-- main.lua _startSmilPlayback do_start for a tapped entry in a live session.
local function doubleTap(s, id)
    local e = cue(id)
    local p = book.by_path[e.audio_path]
    s.frames, s.refreshes = {}, {}
    s.tap_at = W.now()
    assert(s.ms:start(e.audio_path, p.timing, {}, nil, s.playlist, e.audio_path, e.start_time))
    s.ms:navigateToSentenceEntry(e)
end

local function describe(frames)
    local out = {}
    for _, f in ipairs(frames) do out[#out + 1] = ("%s@p%d"):format(f.focus, f.page) end
    return table.concat(out, " -> ")
end

-- Every frame from the tap until `target` is focused keeps a focus mask.
local function expectDirect(s, from, target, what)
    local seq = describe(s.frames)
    local reached
    for i, f in ipairs(s.frames) do
        if f.focus == "none" then
            error(("%s: frame %d painted the page without focus (%s)"):format(what, i, seq), 0)
        end
        if f.focus ~= from and f.focus ~= target then
            error(("%s: focused %s on the way (%s)"):format(what, f.focus, seq), 0)
        end
        if f.focus == target then reached = f; break end
    end
    assert(reached, ("%s: never focused %s (%s)"):format(what, target, seq))
    assert(reached.t - s.tap_at <= 0.5, ("%s: focus moved %.2f s after the tap"):format(what, reached.t - s.tap_at))
    for _, r in ipairs(s.refreshes) do
        if r.t > reached.t then break end
        assert(not r.full, ("%s: a full-page refresh at t=%.2f (%s)"):format(what, r.t, seq))
    end
end

R.case("1. double tap a later sentence on the same page", function()
    local s = session()
    s:runTo(cue("a2").start_time + 0.5)
    assert(s.hm._aligned_sentence.fragment_id == "a2" and s.hm._pending_boxes, "a2 focused before the tap")
    doubleTap(s, "a4")
    s:run(1.5)
    expectDirect(s, "a2", "a4", "tap a4")
    assert(s.painted == "a4" and s.ms._highlighted_sentence_idx, "narration focus after the tap: " .. tostring(s.painted))
end)

R.case("2. double tap an earlier sentence on the same page", function()
    local s = session()
    s:runTo(cue("a3").start_time + 0.5)
    doubleTap(s, "a1")
    s:run(1.5)
    expectDirect(s, "a3", "a1", "tap a1")
end)

R.case("3. double tap in the second audio part", function()
    local s = session()
    s.ms:start("/b/two.mp4", book.by_path["/b/two.mp4"].timing, {}, nil, s.playlist, "/b/two.mp4", 0)
    s.ms:navigateToSentenceEntry(cue("b13"))
    s:run(1.5)
    assert(s.hm._aligned_sentence.fragment_id == "b13", "b13 focused")
    doubleTap(s, "b15")
    s:run(1.5)
    expectDirect(s, "b13", "b15", "tap b15")
end)

R.case("4. double tap a sentence on the next page turns and focuses it", function()
    local s = session()
    s:runTo(cue("a2").start_time + 0.5)
    doubleTap(s, "a6")
    s:run(1.5)
    local last = s.frames[#s.frames]
    assert(last and last.focus == "a6" and last.page == 2, "ends on a6, page 2: " .. describe(s.frames))
    for _, f in ipairs(s.frames) do
        assert(f.page == 2 or f.focus ~= "none", "unfocused old page before the turn: " .. describe(s.frames))
    end
end)

R.case("5. stop and pause after a double tap", function()
    local s = session()
    s:runTo(cue("a2").start_time + 0.5)
    doubleTap(s, "a4")
    s:run(1.5)
    s.ms:pause()
    s:run(0.2)
    assert(s.hm._pending_boxes and s.frames[#s.frames].focus == "a4", "pause keeps the focus: " .. describe(s.frames))
    s.ms:resume()
    s:run(0.5)
    s.ms:stop()
    s:run(0.2)
    assert(not s.hm._pending_boxes and not s.hm._aligned_sentence, "stop clears focus state")
    assert(s.frames[#s.frames].focus == "none", "stop repaints without focus: " .. describe(s.frames))
end)

R.case("6. a failed restart does not leave the old focus behind", function()
    local s = session()
    s:runTo(cue("a2").start_time + 0.5)
    local load = s.engine.load
    s.engine.load = function() return false end
    s.frames = {}
    assert(not s.ms:start("/b/one.mp4", book.by_path["/b/one.mp4"].timing, {}, nil, s.playlist, "/b/one.mp4", 5))
    s.engine.load = load
    s:run(0.2)
    assert(not s.hm._pending_boxes, "focus cleared after a failed start")
    assert(s.frames[#s.frames].focus == "none", "repainted without focus: " .. describe(s.frames))
end)

R.finish()
