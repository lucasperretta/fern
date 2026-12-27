-- run-host:
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/mediaengine.lua
-- covers: forks/audiobook.koplugin/mediasync.lua forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- A reflow during narration (font size, margins, line spacing, rotation) keeps the page on the narration. It once
-- stopped until the reader tapped Return to narration, although the reader never turned a page:
--   readerrolling.lua:1056-1058  stock updatePos re-renders, then _gotoXPointer(page top)
--                                sends PageUpdate before DocumentRerendered
--   main.lua:4730-4739, 4796-4815  onPageUpdate -> _handlePageTurnFollow treats every
--                                PageUpdate it did not start as a manual turn
--   mediasync.lua:2342-2369      refreshCueForView: cue now off the page -> browsing_away
--   mediasync.lua:2213-2216      the tick then only calls refreshCueForView, never jumps
-- The real MediaEngine, MediaSync and the plugin's real _handlePageTurnFollow run on the
-- fork's speed-world virtual clock. The reflow grows the layout so the narrated cue and
-- everything after it move one page later, while the view stays on the page that holds
-- the old page-top xpointer, as crengine does.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local W = T.use("speed-world")
local check, case = W.check, W.case

-- Load main.lua for the real PageUpdate handler.
T.module("ui/widget/container/widgetcontainer", { extend = function(_, t) return t end })
local Plugin = dofile(T.plugin() .. "/main.lua")

-- Grow the layout: the cue `from_id` and every later cue of its part move one page on.
local function reflow(book, path, from_id, s)
    -- crengine re-renders: a new rendering hash (ReaderRolling:updatePos).
    s.app.ui.rolling.rendering_hash = (s.app.ui.rolling.rendering_hash or 0) + 1
    local moving = false
    for _, e in ipairs(book.by_path[path].timing) do
        if e.fragment_id == from_id then moving = true end
        if moving then
            e.page = e.page + 1
            if e.page_to then e.page_to = e.page_to + 1 end
        end
    end
end

local function startAt(cue_id)
    local book = W.sampleBook()
    local s = W.session(book, {})
    s:start()
    local e = book.cue_by_id[cue_id]
    s:runTo((e.start_time + e.end_time) / 2)
    s:run(0.2)
    check(s.ms.overlay_mode, "overlay session")
    check(s.painted == cue_id and s.page == e.page,
        string.format("setup: expected %s on page %d, got %s on page %d", cue_id, e.page, tostring(s.painted), s.page))
    return s, book
end

-- What the reader should see some seconds after the reflow.
local function expectFollowing(s, label)
    local _, cue, page = s:heard()
    local errs = {}
    if s.app._readaloud_browsing_away then errs[#errs + 1] = "Return to narration is up (browsing away)" end
    if s.page ~= page then errs[#errs + 1] = string.format("view on page %d, narration on page %d", s.page, page) end
    if s.painted ~= cue.fragment_id then
        errs[#errs + 1] = string.format("highlight %s, narration at %s", tostring(s.painted), cue.fragment_id)
    end
    if #errs > 0 then error(label .. ": " .. table.concat(errs, "; "), 0) end
end

case("Playing: font size grows, the page keeps following the narration", function()
    local s, book = startAt("a3")                 -- a1..a4 on page 1; narration at a3
    reflow(book, "/b/one.mp4", "a3", s)              -- a3 and later now start on page 2
    -- Stock ReaderRolling:updatePos -> _gotoXPointer(page top) -> PageUpdate.
    Plugin._handlePageTurnFollow(s.app)
    s:run(6)                                      -- narration moves on to a4/a5 (page 2)
    expectFollowing(s, "after a reflow while playing")
end)

case("Rotation while playing (plugin pauses, resumes after 0.5 s), page keeps following", function()
    local s, book = startAt("a3")
    reflow(book, "/b/one.mp4", "a3", s)
    Plugin._handlePageTurnFollow(s.app)           -- PageUpdate from SetDimensions, still PLAYING
    s.ms:pause()                                  -- main.lua:5594-5607 onSetRotationMode
    s:run(0.5)
    s.ms:resume()
    s:run(6)
    expectFollowing(s, "after rotation")
end)

case("Paused: change the font, then Play, the page turns to the narration", function()
    local s, book = startAt("a3")
    s.ms:pause()
    s:run(0.3)
    reflow(book, "/b/one.mp4", "a3", s)
    Plugin._handlePageTurnFollow(s.app)
    expectFollowing(s, "immediately after a reflow while paused")
    check(s.ms.state == s.ms.STATE.PAUSED, "following the cue must leave narration paused")
    s:run(1)
    s.ms:resume()
    s:run(3)
    expectFollowing(s, "Play after a reflow while paused")
end)

case("A manual turn after the reflow still shows Return", function()
    local s, book = startAt("a3")
    reflow(book, "/b/one.mp4", "a3", s)
    Plugin._handlePageTurnFollow(s.app)           -- the reflow's PageUpdate
    s:run(1)
    s.page = s.page + 2                            -- the reader turns away
    Plugin._handlePageTurnFollow(s.app)
    s:run(0.5)
    check(s.app._readaloud_browsing_away, "a manual turn after a reflow is still browsing away")
end)

case("A reader who browsed away stays away through a reflow", function()
    local s, book = startAt("a3")
    s.page = s.page + 3                            -- browse away first
    Plugin._handlePageTurnFollow(s.app)
    check(s.app._readaloud_browsing_away, "setup: browsing away")
    local page = s.page
    reflow(book, "/b/one.mp4", "a3", s)
    Plugin._handlePageTurnFollow(s.app)
    s:run(3)
    check(s.app._readaloud_browsing_away and s.page == page, "the reflow does not pull the reader back")
end)

-- Review of the W4 fix (4.4): with partial rerendering on (stock default),
-- updatePos changes the rendering hash at once but sends PageUpdate only at
-- the next paint (handlePartialRerendering), after due sync ticks have run.
case("Playing: sync ticks between the re-render and its PageUpdate", function()
    local s, book = startAt("a3")
    reflow(book, "/b/one.mp4", "a3", s)
    s:run(0.2)                                    -- ticks before the paint
    Plugin._handlePageTurnFollow(s.app)           -- handlePartialRerendering's PageUpdate
    s:run(6)
    expectFollowing(s, "after a partial re-render while playing")
end)

-- Rotation: onSetDimensions sends PageUpdate (onRedrawCurrentView), and the
-- delayed re-render sends another at the next paint.
case("Rotation while playing: two PageUpdates with ticks between", function()
    local s, book = startAt("a3")
    reflow(book, "/b/one.mp4", "a3", s)
    Plugin._handlePageTurnFollow(s.app)           -- onRedrawCurrentView
    s:run(0.2)
    Plugin._handlePageTurnFollow(s.app)           -- handlePartialRerendering
    s:run(6)
    expectFollowing(s, "after rotation with two PageUpdates")
end)

case("Rotation while playing: two PageUpdates back to back", function()
    local s, book = startAt("a3")
    reflow(book, "/b/one.mp4", "a3", s)
    Plugin._handlePageTurnFollow(s.app)
    Plugin._handlePageTurnFollow(s.app)
    s:run(6)
    expectFollowing(s, "after rotation with two PageUpdates back to back")
end)

case("Follow narration page off: a reflow while playing shows Return to narration, as before", function()
    local s, book = startAt("a3")
    s.settings.media_follow_page_turn = false
    reflow(book, "/b/one.mp4", "a3", s)              -- the narrated sentence leaves the page
    Plugin._handlePageTurnFollow(s.app)
    s:run(1)
    check(s.app._readaloud_browsing_away, "Return to narration should be up with page-follow off")
    check(s.page == 1, "the view must not turn with page-follow off, got page " .. tostring(s.page))
end)

case("A reflow while stopped is not taken for a later manual turn", function()
    local s, book = startAt("a3")
    s.ms:stop()
    reflow(book, "/b/one.mp4", "a3", s)
    s:start()
    s:run(1)
    s.page = s.page + 3                           -- the reader turns away
    Plugin._handlePageTurnFollow(s.app)
    s:run(0.5)
    check(s.app._readaloud_browsing_away, "a manual turn after Play is browsing away")
end)

-- Paused, the page turns to the cue while the reflow's own PageUpdate is still on its way through the reader. KOReader
-- loads the plugins by name, so Reading statistics hears it after this one. Its handler, and how an event goes from one
-- to the next, are stock's own.
local function stockMethod(file, class, name, env)
    local source = assert(io.open(T.stock() .. file)):read("*a")
    local code = assert(source:match("\nfunction " .. class .. ":" .. name .. "%(.-\nend\n"), name)
    local methods = {}
    setfenv(assert(loadstring("local " .. class .. ", MAX_PAGETURNS_BEFORE_FLUSH = ..." .. code)),
        setmetatable(env or {}, { __index = _G }))(methods, 50)
    return methods[name]
end
local function readerWith(s)
    local onPageUpdate = stockMethod("/plugins/statistics.koplugin/main.lua", "ReaderStatistics", "onPageUpdate", {
        os = { time = function() return math.floor(W.now()) end }, logger = { dbg = function() end },
    })
    local reader, heard = {}, {}
    reader.handleEvent = stockMethod("/frontend/ui/widget/container/widgetcontainer.lua", "WidgetContainer", "propagateEvent")
    local function Module(widget)
        function widget:handleEvent(page) return self:onPageUpdate(page) end
        return widget
    end
    local statistics = Module({ onPageUpdate = onPageUpdate, isEnabledAndNotFrozen = function() return true end,
        curr_page = s.page, page_stat = { [s.page] = { { math.floor(W.now()), 0 } } }, pageturn_count = 0, mem_read_time = 0,
        mem_read_pages = 0, book_read_pages = 0, book_read_time = 0, settings = { min_sec = 5, max_sec = 120 } })
    local view = Module({ onPageUpdate = function(self, page) self.page = page end })
    local later = Module({ onPageUpdate = function(_, page) heard[#heard + 1] = page end })
    setmetatable(s.app, { __index = function(_, name) return Plugin[name] end })
    for i, module in ipairs({ view, Module(s.app), statistics, later }) do reader[i] = module end
    s.app.ui.statistics = statistics
    local goto_cue = s.ms._gotoSmilFragment
    s.ms._gotoSmilFragment = function(...) -- as ReaderRolling:_gotoPage
        local went = goto_cue(...)
        if went then reader:handleEvent(s.page) end
        return went
    end
    return { turn = function() reader:handleEvent(s.page) end,
        statistics = statistics, view = view, heard = heard }
end

case("Paused: whoever hears of the page after this plugin ends on the page that is shown", function()
    local s, book = startAt("a3")
    s.ms:pause()
    s:run(0.3)
    local reader = readerWith(s)
    s:run(10)                                     -- the reader looks at page 1
    reflow(book, "/b/one.mp4", "a3", s)
    reader.turn()                                 -- the reflow's PageUpdate: page 1, whose top line it kept
    expectFollowing(s, "after the reflow")
    check(s.page == 2 and reader.view.page == 2, "setup: the page turned, got " .. s.page)
    T.eq(reader.heard[#reader.heard], 2, "a later plugin ends on the page that is shown")
    T.eq(#reader.heard, 1, "and hears of it once")
    T.eq(reader.statistics.curr_page, 2, "Reading statistics count for the page that is shown")
    T.eq(s.app._tts_hl_page, 2, "and so does this plugin")
    s:run(20)
    s.page = 3
    reader.turn()
    local stat = reader.statistics.page_stat
    T.eq(stat[2] and stat[2][1][2], 20, "the time went to page 2")
    local first = 0
    for _, visit in ipairs(stat[1]) do first = first + visit[2] end
    T.eq(first, 10, "and none of it to page 1")
    T.eq(reader.heard[#reader.heard], 3, "a turn after it reaches everyone")
end)

case("Paused: a reflow that leaves the cue on its page reaches everyone as before", function()
    local s = startAt("a3")
    s.ms:pause()
    s:run(0.3)
    local reader = readerWith(s)
    s.app.ui.rolling.rendering_hash = (s.app.ui.rolling.rendering_hash or 0) + 1
    reader.turn()
    T.eq(table.concat(reader.heard, " "), "1", "one page, once")
end)

T.finish()
