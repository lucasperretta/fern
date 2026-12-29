-- run-host:
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/mediaengine.lua
-- covers: forks/audiobook.koplugin/mediasync.lua forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- The timing omits <br/>. CREngine reports a newline there. Model its
-- text runs and pages, then use the actual break estimate and follow loop.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local W = T.use("speed-world")
T.module("ui/widget/container/widgetcontainer", {extend = function(_, t) return t end})
local Plugin = dofile(T.plugin() .. "/main.lua")
local time = require("ui/time")

-- The two passages have repeated openings and short stanzas. Use invented words.
local verse = {"You are late, the young sailor said,", "And your boat has gone away,",
    "But the gulls still turn above the pier", "At the closing of the day."}
local reply = {"Speak softly to the sleeping cat,", "The café doors are wide,",
    "She dreams of all the ships at sea,", "And of the changing tide."}

local function passage(lines, page)
    local s = {page = page or 53, hash = 1, reads = 0, turns = 0}
    local root = "/body/DocFragment[1]/body/"
    local a, b = root .. "p[1]/span", root .. "p[2]/span"
    local doc = {}
    local ui = {document = doc, rolling = {}, view = {view_mode = "page"}}
    function ui:handleEvent(e)
        if e.name == "GotoViewRel" then s.turns = s.turns + e.args[1] end
    end
    local app = {ui = ui, _smil_parser = {_spine_paths = {"verse.xhtml"}},
        _elementPathFromXPointer = Plugin._elementPathFromXPointer, _xpointerString = Plugin._xpointerString}
    local hm = {_toCrengineId = function(_, id) return id end, clearHighlights = function() end}
    local ms = W.MediaSync:new{plugin = app, highlight_manager = hm, media_engine = {seek = function() end, stop = function() end}}
    ms.state, ms.overlay_mode, ms._current_sentence_idx = ms.STATE.PLAYING, true, 1
    ms._paintCueWithTurn = function() return true end
    local cue = {fragment_id = "a", text_doc = "verse.xhtml", elem_path = "body/p/span",
        text = table.concat(lines), start_time = 0, end_time = 10}
    local after = {fragment_id = "b", text_doc = cue.text_doc, elem_path = "body/p[2]/span",
        start_time = 10, end_time = 20}
    ms.timing_data = {cue, after}
    ms:noteLayout()
    s.ms, s.cue, s.after, s.ui = ms, cue, after, ui
    function s:tick(pos) ms:_followSentenceAcrossPages(cue, pos or 9) end

    function doc:getCurrentPage() return s.page end
    function doc:getVisiblePageCount() return 1 end
    function doc:hasHiddenFlows() return false end
    function doc:getPageMargins() return {bottom = 105} end
    function doc:getDocumentRenderingHash() return s.hash end
    function doc:getTextFromPositions() return {text = table.concat(lines, "\n", 1, s.split or #lines)} end
    function doc:getScreenBoxesFromPositions() return {} end
    function doc:getNormalizedXPointer(id) return id == "#a" and a or b end
    function doc:compareXPointers() return 1 end
    local function run(xp) return tonumber(xp:match("text%(%)%[(%d+)%]")) end
    function doc:getNextVisibleChar(xp)
        local i = xp == a and 1 or run(xp) + 1
        if not lines[i] then return b .. "/text().0" end
        return a .. (s.inset == i and "/em" or "") .. "/text()[" .. i .. "].0"
    end
    function doc:getTextFromXPointer(xp)
        s.reads = s.reads + 1
        return lines[run(xp)]
    end
    function doc:isXPointerInDocument(xp)
        local _, n = lines[run(xp)]:gsub("[^\128-\191]", "")
        return xp:match("%.(%d+)$") == tostring(n - 1)
    end
    function doc:getPageFromXPointer(xp)
        local i = run(xp)
        if i == s.inset or (s.split and i > s.split) then return s.page + 1 end
        return s.page
    end
    function doc:isXPointerInCurrentPage(xp) return self:getPageFromXPointer(xp) == s.page end
    function doc:getTextFromXPointers() return table.concat(lines, "\n") end
    function s:overlap()
        b, after.elem_path = root .. "p[1]", "body/p"
    end
    return s
end

for _, sample in ipairs{{verse, 53}, {reply, 70}} do
    local s = passage(unpack(sample))
    s:tick(0)
    T.check(type(s.ms._pf_break) == "number" and s.reads == 0, "no scan before the estimated turn")
    s:tick()
    s:tick(9.5)
    T.eq(s.turns, 0, "stay on the verse on page " .. s.page)
    T.eq(s.reads, 4, "read each run once across ticks")
end

local single = passage({"É", verse[2], verse[3], verse[4]})
local page_for = single.ui.document.getPageFromXPointer
local first_run_lookups = 0
function single.ui.document:getPageFromXPointer(xp)
    if xp:match("/text%(%)%[1%]%.0$") then first_run_lookups = first_run_lookups + 1 end
    return page_for(self, xp)
end
T.eq(single.ms:_joinedLinesFit(single.ui.document, single.cue, 1, single.page), true,
    "a single multibyte character still fits")
T.eq(first_run_lookups, 1, "one page lookup when both ends are the same character")

local function fallback(label, setup, lines)
    local s = passage(lines or verse)
    setup(s)
    s:tick(0)
    local due = s.ms._pf_break * 10
    s:tick(due - 0.01)
    T.eq(s.turns, 0, label .. " waits for the original estimate")
    s:tick(due + 0.01)
    T.eq(s.turns, 1, label .. " turns at the original estimate")
    return s
end
fallback("split after line two", function(s) s.split = 2 end)
fallback("floating inset with the last line back on this page", function(s) s.inset = 2 end)
fallback("enclosing next cue", function(s) s:overlap() end)
-- The lookup can keep the first of two clips even after the second starts.
local clips = passage({"The wind moves in the trees", "The tide comes in at noon.",
    "A gull returns to shore", "We eat our lunch."}, 1)
clips.after.start_time = 2
T.eq(clips.ms:_findSentenceAtTime(2.30), 1, "still on the first clip")
clips:tick(2.25)
T.eq(clips.turns, 0, "wait for the original estimate")
clips:tick(2.30)
T.eq(clips.turns, 1, "the next clip overlaps, so request page two")
T.eq(clips.reads, 0, "reject overlapping times before scanning")

local function previous(s, overlap)
    s.cue.start_time, s.cue.end_time = 10, 20
    s.after.start_time, s.after.end_time = 20, 30
    table.insert(s.ms.timing_data, 1, {fragment_id = "intro", start_time = 0, end_time = 10 + overlap})
    s.ms._current_sentence_idx = 2
end
local earlier = passage(verse)
previous(earlier, 0.002)
earlier:tick(19)
T.eq(earlier.turns, 1, "the previous clip overlaps")
local rounded = passage(verse)
previous(rounded, 0.001)
rounded.after.start_time = 19.999
rounded:tick(19)
T.eq(rounded.turns, 0, "one millisecond of rounding at either end")
fallback("wrong path", function(s) s.after.elem_path = "body/p[3]/span" end)
fallback("no path", function(s) s.cue.elem_path = nil end)
fallback("different words", function(s) s.cue.text = s.cue.text .. " More words." end)
local paragraph = {}
for i = 1, 12 do paragraph[i] = verse[(i - 1) % 4 + 1] end
local long = fallback("twelve lines", function() end, paragraph)
T.eq(long.reads, 4, "stop at the fourth run")
local large = fallback("over 512 bytes", function(s) s.cue.text = s.cue.text .. string.rep(" more", 110) end)
T.eq(large.reads, 0, "reject oversized timing before a scan")

-- A turn request may leave the same page showing. Retry the turn after
-- the cooldown without asking the renderer the same question twice.
local function retry(s)
    s.ms:noteLayout()
    s:tick(9.6)
    T.eq(s.turns, 2, "the usual estimate still turns")
end
local now, monotonic = time.now, time.monotonic
local stamp = 0
time.now = function() return stamp end
time.monotonic = time.now
local split = passage(verse)
split.split = 2
split:tick()
stamp = stamp + time.s(0.5)
retry(split)
T.eq(split.reads, 2, "one scan of the split cue")
-- Pay for layout calls on the test clock. A four-line verse needs about 11 ms.
local function timedPassage(scale)
    local s = passage(verse)
    local doc = s.ui.document
    local fits = s.ms._joinedLinesFit
    local checking
    function s.ms:_joinedLinesFit(...)
        checking = true
        local result = fits(self, ...)
        checking = false
        return result
    end
    for method, cost in pairs{
        getNormalizedXPointer = 650, compareXPointers = 150, getNextVisibleChar = 450,
        getPageFromXPointer = 200, getTextFromXPointer = 450, isXPointerInDocument = 200,
        isXPointerInCurrentPage = 350, getTextFromXPointers = 2350,
    } do
        local call = doc[method]
        doc[method] = function(self, ...)
            if checking then stamp = stamp + scale * cost end
            return call(self, ...)
        end
    end
    return s
end

local verse_on_kobo = timedPassage(1)
local start = stamp
verse_on_kobo:tick()
T.eq(stamp - start, 10950, "first look uses the Kobo-like layout timings")
T.eq(verse_on_kobo.turns, 0, "an 11 ms check keeps a fitting verse on the page")
start = stamp
verse_on_kobo:tick(9.6)
T.eq(stamp, start, "a fit reuses the result without a second scan")

local slow = timedPassage(3)
start = stamp
slow:tick()
T.check(stamp - start >= 25000 and stamp - start < 27000, "stop between layout calls at 25 ms")
T.eq(slow.turns, 1, "a timeout uses the usual page turn estimate")
stamp = stamp + time.s(0.5)
start = stamp
retry(slow)
T.eq(stamp, start, "another turn request on the same page reuses the timeout")

slow.page = 54
slow.ms:noteLayout()
stamp = stamp + time.s(0.5)
start = stamp
slow:tick()
T.check(stamp > start, "another page gets its own scan")
slow.page = 53
slow.ms:noteLayout()
stamp = stamp + time.s(0.5)
start = stamp
slow:tick()
T.eq(stamp, start, "returning to a page in the same cue reuses its timeout")

local overrun = passage(verse)
local read_range = overrun.ui.document.getTextFromXPointers
function overrun.ui.document:getTextFromXPointers(...)
    stamp = stamp + time.ms(29)
    return read_range(self, ...)
end
start = stamp
overrun:tick()
T.eq(stamp - start, time.ms(29), "one CREngine call can run past 25 ms")
T.eq(overrun.turns, 1, "text returned after the deadline uses the usual estimate")
stamp = stamp + time.s(0.5)
start = stamp
retry(overrun)
T.eq(stamp, start, "reuse the refusal after a single slow call")

-- A chapter can keep its old line positions until the next paint even
-- after CREngine reports the new layout hash.
local late = passage(verse)
late.hash = 2
late:tick()
T.eq(late.reads, 4, "the tick checks all four lines before the redraw")
T.eq(late.turns, 0, "the old line positions still fit under the new hash")
late.split = 3
late.ui.rolling.rendering_hash = 2
T.eq(late.ms:noteLayout(), true, "PageUpdate reports the reflow")
late:tick(9.6)
T.eq(late.turns, 1, "turn after the redraw moves the fourth line to the next page")

local partial = passage(verse)
partial.ui.rolling.nb_partial_rerenderings = 0
partial.hash = 2
partial:tick()
T.eq(partial.reads, 4, "the new hash sees the old verse before the partial draw")
T.eq(partial.turns, 0, "the old line positions still fit")
partial.split = 3
partial.ui.rolling.nb_partial_rerenderings = 1
partial:tick(9.6)
T.eq(partial.turns, 1, "the completed partial draw moves the last line to the next page")
time.now, time.monotonic = now, monotonic

local function release(label, change)
    local s = passage(verse)
    s:tick()
    T.eq(s.turns, 0, label .. " starts with a fitting verse")
    change(s)
    s.split = 2
    s:tick()
    T.eq(s.turns, 1, label .. " releases the turn")
end
release("font change before PageUpdate", function(s) s.hash = 2 end)
release("margin change", function(s) s.ui.rolling.rendering_hash = 2; s.ms:noteLayout() end)
release("rotation", function(s)
    local screen = require("device").screen
    local w, h = screen.getWidth, screen.getHeight
    screen.getWidth, screen.getHeight = h, w
    s.ms:noteLayout()
    screen.getWidth, screen.getHeight = w, h
end)
release("page turn", function(s) s.page = 54 end)
release("seek within the cue", function(s) s.ms:seekToTime(9, true) end)
release("another book", function(s) s.ui.document = setmetatable({}, {__index = s.ui.document}) end)
release("new timing table with the same entries", function(s) s.ms.timing_data = {s.cue, s.after} end)
local stopped = passage(verse)
stopped:tick()
stopped.ms:stop()
T.eq(stopped.ms._line_fit, nil, "Stop releases the document")
T.finish()
