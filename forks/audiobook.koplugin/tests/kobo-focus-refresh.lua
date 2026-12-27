-- run-host:
-- covers: forks/audiobook.koplugin/focusdim.lua forks/audiobook.koplugin/highlightmanager.lua
-- covers: forks/audiobook.koplugin/mediaengine.lua forks/audiobook.koplugin/mediasync.lua
-- covers: forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- E-ink refreshes of a narration re-position (double tap, play from here).
-- A double tap on a sentence of the page already on screen must look like a
-- sentence advance: one refresh limited to the old and the new sentence, in
-- the mode an advance uses. It must not repaint the page as a page turn, which
-- refreshes the whole screen and counts toward KOReader's periodic full flash.
-- The focus moves straight from the old sentence to the new one: the restart of the audio behind a tap must
-- not drop the focus mask, or the whole page repaints at full ink before the new sentence is focused.
--
-- What is real: MediaSync (start, navigateToSentenceEntry, _gotoSmilFragment, the sync loop), MediaEngine on
-- the speed-world clock, HighlightManager, and stock's refresh queue and page turns (support/reader.lua).
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local W = T.use("speed-world")
local Reader = T.use("reader")(W)
local check, case, UI, Geom, Event = W.check, W.case, Reader.UI, Reader.Geom, Reader.Event
local noop = function() end
local refreshes, frames, list, doubleTap = Reader.refreshes, Reader.painted, Reader.list, Reader.doubleTap
local book = W.sampleBook()
local function cue(id) return assert(book.cue_by_id[id], id) end
local function session(opts) return Reader.session(opts and opts.book or book, opts) end

local function union(a, b)
    local top, bottom = math.min(a.y, b.y), math.max(a.y + a.h, b.y + b.h)
    return {x = math.min(a.x, b.x), y = top, w = math.max(a.x + a.w, b.x + b.w) - math.min(a.x, b.x), h = bottom - top}
end

-- The tap repaints only the strip from the old sentence to the new one, once.
local function expectAdvanceRefresh(s, from, to, mode)
    local what = ("%s -> %s"):format(from, to)
    check(#Reader.shown == 0, what .. ": showed " .. table.concat(Reader.shown, ", "))
    check(s.page_updates == 0, what .. ": the page was re-sent as a page turn (PageUpdate x" .. s.page_updates .. ")")
    for _, d in ipairs(Reader.dirties) do
        check(d.to ~= "all", what .. ": every window was repainted (setDirty \"all\", " .. tostring(d.mode) .. ")")
        check(not d.whole, what .. ": whole-screen refresh request (" .. tostring(d.mode) .. ")")
    end
    for _, f in ipairs(s.frames) do
        check(f.focus == from or f.focus == to, what .. ": painted " .. f.focus .. " (" .. frames(s) .. ")")
    end
    check(s.frames[#s.frames] and s.frames[#s.frames].focus == to, what .. ": never focused (" .. frames(s) .. ")")
    if s.tap_at then
        local waited = s.frames[#s.frames].t - s.tap_at
        check(waited <= 0.5, ("%s: focus moved %.2f s after the tap"):format(what, waited))
    end
    check(#Reader.screen_refreshes == 1, what .. ": expected one screen refresh, got " .. refreshes())
    local r, want = Reader.screen_refreshes[1], union(s.boxes(from)[1], s.boxes(to)[1])
    check(r.mode == mode, what .. ": refresh mode " .. refreshes() .. ", expected " .. mode)
    check(r.x == want.x and r.y == want.y and r.w == want.w and r.h == want.h,
        ("%s: refreshed %s, expected %d,%d %dx%d"):format(what, refreshes(), want.x, want.y, want.w, want.h))
end

case("1. reference: a sentence advance is one regional partial refresh", function()
    local s = session()
    s:runTo(cue("a1").start_time + 0.5)
    s.mark()
    s:runTo(cue("a2").start_time + 0.5)
    expectAdvanceRefresh(s, "a1", "a2", "partial")
end)

case("2. double tap a later sentence on the page refreshes like an advance", function()
    local s = session()
    s:runTo(cue("a2").start_time + 0.5)
    check(s.hm._aligned_sentence.fragment_id == "a2" and s.hm._pending_boxes, "a2 focused before the tap")
    doubleTap(s, "a4")
    s:run(1.5)
    expectAdvanceRefresh(s, "a2", "a4", "partial")
    check(s.painted == "a4" and s.ms._highlighted_sentence_idx, "narration follows a4")
end)

case("3. double tap an earlier, already narrated sentence on the page", function()
    local s = session()
    s:runTo(cue("a3").start_time + 0.5)
    check(s.ms._xpointer_cache["c1.xhtml#a1"], "a1 was cached while it was narrated")
    doubleTap(s, "a1")
    s:run(1.5)
    expectAdvanceRefresh(s, "a3", "a1", "partial")
end)

case("4. a sentence change never flashes, also when a flash is due", function()
    -- KOReader promotes every Nth "partial" to "full" or "flashui". Only a page
    -- turn may take that flash: an advance or a tap on the page never does,
    -- and neither counts toward the next one.
    local s = session()
    s:runTo(cue("a1").start_time + 0.5)
    s.mark(1)
    local count = UI.refresh_count
    s:runTo(cue("a2").start_time + 0.5)
    expectAdvanceRefresh(s, "a1", "a2", "partial")
    check(UI.refresh_count == count, "an advance does not count toward the full flash")
    doubleTap(s, "a4", 1)
    s:run(1.5)
    expectAdvanceRefresh(s, "a2", "a4", "partial")
    check(UI.refresh_count == count, "a tap does not count toward the full flash")
    for due = 2, UI.FULL_REFRESH_COUNT do
        s = session()
        s:runTo(cue("a2").start_time + 0.5)
        doubleTap(s, "a4", due)
        s:run(1.5)
        expectAdvanceRefresh(s, "a2", "a4", "partial")
    end
end)

case("5. double tap while paused", function()
    local s = session()
    s:runTo(cue("a2").start_time + 0.5)
    s.ms:pause()
    s:run(0.3)
    doubleTap(s, "a3")
    s:run(1.5)
    expectAdvanceRefresh(s, "a2", "a3", "partial")
end)

case("6. double tap on a browsed page puts the focus on in one refresh", function()
    -- The reader turned to page 2 while page 1 is narrated: no focus there.
    local s = session()
    s:runTo(cue("a2").start_time + 0.5)
    s.app.ui.rolling:_gotoPage(2)
    s.app._readaloud_browsing_away = true
    s.ms:refreshCueForView()
    s:run(0.2)
    check(s.frames[#s.frames].focus == "none" and s.page == 2, "page 2 without focus: " .. frames(s))
    s.app._readaloud_browsing_away = false -- main.lua startAt
    doubleTap(s, "a6")
    s:run(1.5)
    check(s.page_updates == 0, "no page turn for a sentence on this page")
    check(#s.frames == 1 and s.frames[1].focus == "a6", "one paint, focused: " .. frames(s))
    -- The mask changes the whole reading area: one page refresh, as when
    -- narration turns a page, and nothing else.
    check(#Reader.screen_refreshes == 1 and Reader.screen_refreshes[1].mode == "partial" and Reader.screen_refreshes[1].whole,
        "one page refresh: " .. refreshes())
    for _, d in ipairs(Reader.dirties) do check(d.to ~= "all", "every window was repainted") end
end)

-- A page turn: the page, then the focus on it.
local function pageTurnRefreshes(s)
    local out = {}
    for i, r in ipairs(Reader.screen_refreshes) do out[i] = r.mode .. (r.whole and " page" or " strip") end
    return table.concat(out, ", "), s.frames[#s.frames]
end

case("7. double tap that needs a page turn refreshes no more than narration's own turn", function()
    local auto = session()
    auto:runTo(cue("a4").start_time + 0.5)
    auto.mark()
    auto:runTo(cue("a5").start_time + 1)
    local auto_seq, auto_last = pageTurnRefreshes(auto)
    check(auto_last.focus == "a5" and auto_last.page == 2, "narration turned to a5: " .. frames(auto))
    local auto_n = #Reader.screen_refreshes

    local s = session()
    s:runTo(cue("a2").start_time + 0.5)
    doubleTap(s, "a6")
    s:run(1.5)
    local seq, last = pageTurnRefreshes(s)
    check(last.focus == "a6" and last.page == 2, "the tap turned to a6: " .. frames(s))
    check(#Reader.shown == 0, "showed " .. table.concat(Reader.shown, ", "))
    for _, f in ipairs(s.frames) do
        check(f.page == 2 or f.focus ~= "none", "unfocused old page before the turn: " .. frames(s))
    end
    for _, r in ipairs(Reader.screen_refreshes) do
        check(r.mode == "partial", "the turn flashed: " .. refreshes())
    end
    -- The new page arrives focused, in the one refresh of the turn itself.
    check(#Reader.screen_refreshes <= auto_n and seq == "partial page",
        ("tap turn: %s; narration's turn: %s"):format(seq, auto_seq))
    check(#s.frames == 1, "one paint: " .. frames(s))
end)

case("8. a page turn keeps the reader's full-refresh rate", function()
    local s = session()
    s:runTo(cue("a2").start_time + 0.5)
    doubleTap(s, "a6", 1)
    s:run(1.5)
    check(Reader.screen_refreshes[1] and Reader.screen_refreshes[1].mode == "full" and Reader.screen_refreshes[1].whole,
        "the due full refresh still happens on the turn: " .. refreshes())
end)

case("9. scroll view and two-page view keep the reader's own navigation", function()
    local two = session{visible_pages = 2}
    two:runTo(cue("a2").start_time + 0.5)
    doubleTap(two, "a4")
    two:run(1.5)
    check(two.page_updates == 1 and two.painted == "a4", "two pages: the reader's _gotoPage ran")

    local scroll = session{view_mode = "scroll"}
    local moved = 0
    scroll.app.ui.document.getPosFromXPointer = function() return 4000 end
    scroll.app.ui.rolling._gotoPos = function() moved = moved + 1 end
    scroll:runTo(cue("a2").start_time + 0.5)
    doubleTap(scroll, "a4")
    scroll:run(1.5)
    check(moved == 1 and scroll.painted == "a4", "scroll view: the reader's _gotoPos ran " .. moved .. " time(s)")
end)

case("10. an armed (prepare-only) start on the open page paints nothing", function()
    local s = session()
    s:runTo(cue("a2").start_time + 0.5)
    s.ms:stop()
    s:run(0.3)
    s.mark()
    local e = cue("a3")
    check(s.ms:start(e.audio_path, book.by_path[e.audio_path].timing, {}, nil, s.playlist, e.audio_path,
        e.start_time, {prepare_only = true}))
    s.ms:navigateToSentenceEntry(e)
    s:run(1)
    check(not s.hm._pending_boxes, "no sentence painted before Play")
    for _, f in ipairs(s.frames) do check(f.focus == "none", "focused before Play: " .. frames(s)) end
end)

-- Narration's page turns (R74) -------------------------------------------------
-- The new page goes out once, already showing the cue narrated on it, in the
-- turn's single page refresh. It is never shown first without the cue, and
-- nothing refreshes again for that cue. Run until just before the next cue so
-- a delayed repaint would be caught.
local function expectTurnWithCue(s, id, page, what)
    what = what or id
    check(#Reader.shown == 0, what .. ": showed " .. table.concat(Reader.shown, ", "))
    check(#s.frames == 1, what .. ": expected one paint, got " .. frames(s))
    local f = s.frames[1]
    check(f.page == page and f.focus == id,
        ("%s: painted %s, expected %s@p%d"):format(what, frames(s), id, page))
    check(#Reader.screen_refreshes == 1 and Reader.screen_refreshes[1].whole and Reader.screen_refreshes[1].mode == "partial",
        what .. ": expected one page refresh, got " .. refreshes())
    check(s.page_updates == 1, what .. ": page turns " .. s.page_updates)
end

-- A turn the reader makes: ReaderRolling turns, then the plugin's PageUpdate
-- handler reconciles the cue with the new view (main.lua _handlePageTurnFollow).
local function manualTurn(s, page)
    s.app.ui.rolling:_gotoPage(page)
    s.ms:refreshCueForView()
end

case("11. narration turns at a sentence: the new page arrives highlighted, once", function()
    local s = session()
    s:runTo(cue("a4").start_time + 0.5)
    s.mark()
    s:runTo(cue("a6").start_time - 0.1)
    expectTurnWithCue(s, "a5", 2, "a4 -> a5")
end)

case("12. a sentence continuing on the next page keeps it highlighted, not the next one", function()
    local s = session()
    s:runTo(cue("a8").start_time + 0.1)
    check(s.page == 2 and s.frames[#s.frames].focus == "a8", "a8 starts on page 2: " .. frames(s))
    s.mark()
    s:runTo(cue("a9").start_time - 0.1)
    expectTurnWithCue(s, "a8", 3, "a8 tail on page 3")
    -- The next sentence on that page is an ordinary advance.
    s.mark()
    s:runTo(cue("a9").start_time + 0.5)
    expectAdvanceRefresh(s, "a8", "a9", "partial")
end)

case("13. a chapter start in the next content document", function()
    local s = session()
    s:runTo(cue("a12").start_time + 0.5)
    s.mark()
    s:runTo(cue("b2").start_time - 0.1)
    expectTurnWithCue(s, "b1", 4, "a12 -> b1")
end)

case("14. past an image page onto a page with an image", function()
    -- Page 2 is an image alone: no cue there, the turn goes on to page 3.
    -- Page 3 holds a picture too, so the reader refreshes it dithered.
    local img = W.book{{path = "/i/one.mp4", cues = {
        {id = "i1", dur = 2.4, doc = "c1.xhtml", page = 1}, {id = "i2", dur = 3.1, doc = "c1.xhtml", page = 1},
        {id = "i3", dur = 2.8, doc = "c1.xhtml", page = 3}, {id = "i4", dur = 3.5, doc = "c1.xhtml", page = 3},
    }}}
    local s = session{book = img}
    s.app.ui.dialog.dithered, s.app.ui.view.img_count = true, 1
    s:runTo(img.cue_by_id.i2.start_time + 0.5)
    s.mark()
    s:runTo(img.cue_by_id.i4.start_time - 0.1)
    expectTurnWithCue(s, "i3", 3, "i2 -> i3 past the image page")
end)

case("15. a reader's turn while narrating: away and back", function()
    local s = session()
    s:runTo(cue("a5").start_time + 0.5)
    s.mark()
    manualTurn(s, 3)
    s:run(0.2)
    check(s.page == 3 and s.app._readaloud_browsing_away, "browsing page 3")
    check(#s.frames == 1 and s.frames[1].focus == "none", "page 3 without the cue: " .. frames(s))
    -- Narration goes on without turning the reader's page or stamping the cue.
    s:runTo(cue("a7").start_time + 0.5)
    check(s.page == 3, "narration turned the browsed page to " .. s.page)
    for _, f in ipairs(s.frames) do check(f.focus == "none", "cue painted while away: " .. frames(s)) end
    -- Back on the narrated page: the cue comes with that page, in its refresh.
    s.mark()
    manualTurn(s, 2)
    s:runTo(cue("a8").start_time - 0.1)
    expectTurnWithCue(s, "a7", 2, "turn back to a7")
    check(not s.app._readaloud_browsing_away, "following narration again")
end)

case("16. a reader's turn right after narration's turn gets no late cue", function()
    local s = session()
    s:runTo(cue("a4").start_time + 0.5)
    s.mark()
    s:runTo(cue("a5").start_time + 0.1)
    check(s.page == 2 and s.frames[#s.frames].focus == "a5", "narration turned to a5: " .. frames(s))
    s.mark()
    manualTurn(s, 3)
    s:runTo(cue("a6").start_time - 0.1)
    check(s.page == 3, "the reader's page was turned to " .. s.page)
    for _, f in ipairs(s.frames) do check(f.focus == "none", "a5 stamped on page 3: " .. frames(s)) end
    check(#Reader.screen_refreshes == 1, "only the reader's turn refreshes: " .. refreshes())
end)

case("17. backward turns: a sentence back across the page, and a seek back", function()
    -- Page buttons: press = back one sentence (pagebuttons.lua seeks to it).
    local s = session()
    s:runTo(cue("a5").start_time + 0.5)
    s.mark()
    s.ms:seekToTime(cue("a4").start_time + 0.05, true)
    s:run(2) -- a4 lasts 2.8 s
    expectTurnWithCue(s, "a4", 1, "back to a4")

    s = session()
    s:runTo(cue("a10").start_time + 0.5)
    s.mark()
    s.ms:seekToTime(cue("a2").start_time + 0.05, true)
    s:run(2) -- a2 lasts 3.1 s
    expectTurnWithCue(s, "a2", 1, "seek back to a2")
end)

case("18. a jump forward that moves pages (seek or resync)", function()
    local s = session()
    s:runTo(cue("a2").start_time + 0.5)
    s.mark()
    s.ms:seekToTime(cue("a10").start_time + 0.05, true)
    s:runTo(cue("a11").start_time - 0.1)
    expectTurnWithCue(s, "a10", 3, "jump to a10")
end)

case("19. a whole run: every page arrives highlighted and each cue paints once", function()
    local s = session()
    s:runTo(cue("a1").start_time + 0.5)
    s.mark()
    s:runTo(cue("b3").start_time + 0.5)
    local turns, prev = 0, {page = 1, focus = "a1"}
    for _, f in ipairs(s.frames) do
        check(f.focus ~= "none", "a page painted without its cue: " .. frames(s))
        if f.page ~= prev.page then
            turns = turns + 1
        else
            check(f.focus ~= prev.focus, "the same cue was painted again on its page: " .. frames(s))
        end
        prev = f
    end
    check(turns == 3, "pages 2, 3 and 4: " .. frames(s))
    check(#Reader.screen_refreshes == #s.frames, ("one refresh per paint: %d paints, %s"):format(#s.frames, refreshes()))
    local whole = 0
    for _, r in ipairs(Reader.screen_refreshes) do whole = whole + (r.whole and 1 or 0) end
    check(whole == turns, "a page refresh per turn only: " .. refreshes())
end)

-- R74 review ---------------------------------------------------------------------
-- Scroll view: 1000 px per page here. The reader scrolls with _gotoPos, which
-- does nothing at the position already shown (stock returns early there).
local function scrollView(s)
    local rolling, doc = s.app.ui.rolling, s.app.ui.document
    doc.getPosFromXPointer = function(_, xp) return doc:getPageFromXPointer(xp) * 1000 end
    rolling.current_pos = s.page * 1000
    rolling._gotoPos = function(self, pos)
        if pos == self.current_pos then return end
        self.current_pos, s.page = pos, pos / 1000
        self.current_page = s.page
        self.ui:handleEvent(Event:new("PosUpdate", pos, s.page))
    end
end

case("20. a font change right after narration's turn keeps the cue (scroll view)", function()
    local s = session{view_mode = "scroll"}
    scrollView(s)
    s:runTo(cue("a4").start_time + 0.5)
    s.mark()
    s:runTo(cue("a5").start_time + 0.1)
    local last = s.frames[#s.frames]
    check(s.page == 2 and last and last.focus == "a5", "narration scrolled to a5: " .. frames(s))
    -- Within 0.35 s of the jump, the same position in a new layout. Stock
    -- updatePos sends DocumentRerendered and no PageUpdate or PosUpdate.
    s.mark()
    s.layout = 2
    s.app.ui.rolling:updatePos()
    s:runTo(cue("a6").start_time - 0.1)
    check(s.page == 2 and s.page_updates == 0, "the relayout kept the position")
    last = s.frames[#s.frames]
    check(last and last.focus == "a5" and last.page == 2, "the relaid page lost a5: " .. frames(s))
    check(s.hm:_boxesMatchCurrentView(), "a5's boxes belong to the new layout")
    check(#Reader.screen_refreshes == 1 and Reader.screen_refreshes[1].whole,
        "one page refresh for the relayout, the cue in it: " .. refreshes())
end)

-- The cue's boxes are missing at the first lookup after the turn (the view had
-- not settled) and present at the next poll.
local function missFirstLookup(s, page)
    local doc = s.app.ui.document
    local boxes, goto_page = doc.getScreenBoxesFromPositions, doc.gotoPage
    local miss_until
    doc.gotoPage = function(d, p)
        if p == page and not miss_until then miss_until = W.now() + 0.005 end
        return goto_page(d, p)
    end
    doc.getScreenBoxesFromPositions = function(d, a, ...)
        if miss_until and s.page == page and W.now() < miss_until then return {} end
        return boxes(d, a, ...)
    end
end
local function paintsOf(s, id, page)
    local n = 0
    for _, f in ipairs(s.frames) do
        if f.focus == id and f.page == page then n = n + 1 end
    end
    return n
end

case("21. a cue missed at the turn is painted once when found", function()
    -- Mid-sentence turn: a8's tail on page 3.
    local s = session()
    s:runTo(cue("a8").start_time + 0.1)
    s.mark()
    missFirstLookup(s, 3)
    s:runTo(cue("a9").start_time - 0.1)
    check(paintsOf(s, "a8", 3) == 1, "a8 painted on page 3 more than once or never: " .. frames(s))
    check(#Reader.screen_refreshes == 2, "the page, then the cue, and nothing more: " .. refreshes())
    -- Turn at a sentence start: a5 first on page 2.
    s = session()
    s:runTo(cue("a4").start_time + 0.5)
    s.mark()
    missFirstLookup(s, 2)
    s:runTo(cue("a6").start_time - 0.1)
    check(paintsOf(s, "a5", 2) == 1, "a5 painted on page 2 more than once or never: " .. frames(s))
    check(#Reader.screen_refreshes == 2, "the page, then the cue, and nothing more: " .. refreshes())
end)

case("22. Yellow background at Surrounding text 100 %: the colour update stays on the cue", function()
    -- Kaleido refreshes a dithered partial with its colour waveform. Only the
    -- cue's strip may take it, as before R74; the page turn stays undithered.
    Reader.Screen.hw_dithering = true
    local ok, err = pcall(function()
        local s = session{style = "yellow", dim = 0}
        s:runTo(cue("a8").start_time + 0.1)
        check(s.page == 2 and s.painted == "a8", "a8 starts on page 2")
        s.mark()
        s:runTo(cue("a9").start_time - 0.1)
        check(s.page == 3 and s.painted == "a8", "a8's tail on page 3: " .. frames(s))
        local strips = 0
        for _, r in ipairs(Reader.screen_refreshes) do
            check(not (r.whole and r.dither), "a dithered page refresh: " .. refreshes())
            if r.dither then
                strips = strips + 1
                local box = s.boxes("a8")[1]
                check(r.y <= box.y and r.y + r.h >= box.y + box.h, "the colour strip misses a8: " .. refreshes())
            end
        end
        check(strips == 1, "one colour update for a8: " .. refreshes())
        local last = s.frames[#s.frames]
        check(last.focus == "a8" and last.page == 3, "a8 coloured on page 3: " .. frames(s))
    end)
    Reader.Screen.hw_dithering = false
    check(ok, err)
end)

case("23. the reader's full flash comes every N page turns, each turn counted once", function()
    -- Due on the turn: the turn flashes, already showing its cue.
    local s = session()
    s:runTo(cue("a8").start_time + 0.1)
    s.mark(1)
    s:runTo(cue("a9").start_time - 0.1)
    check(#Reader.screen_refreshes == 1 and Reader.screen_refreshes[1].mode == "full" and Reader.screen_refreshes[1].whole,
        "the due flash happens on the turn: " .. refreshes())
    check(#s.frames == 1 and s.frames[1].focus == "a8" and s.frames[1].page == 3, "flashed with a8: " .. frames(s))
    -- Due one counted refresh later. Before R74 the second paint of a
    -- mid-sentence turn took it (that turn counted twice); now the turn
    -- counts once, as a reader's turn does. Sentence advances on the page
    -- never count, so the next counted page turn flashes.
    s = session()
    s:runTo(cue("a8").start_time + 0.1)
    s.mark(2)
    local before = UI.refresh_count
    s:runTo(cue("a9").start_time - 0.1)
    check(#Reader.screen_refreshes == 1 and Reader.screen_refreshes[1].mode == "partial", "no flash on this turn: " .. refreshes())
    check(UI.refresh_count == (before + 1) % UI.FULL_REFRESH_COUNT,
        ("the turn counted %d times"):format((UI.refresh_count - before) % UI.FULL_REFRESH_COUNT))
    s:runTo(cue("a11").start_time + 0.5)
    check(UI.refresh_count == (before + 1) % UI.FULL_REFRESH_COUNT, "a sentence advance counted toward the flash")
    s.mark()
    UI.refresh_count = (before + 1) % UI.FULL_REFRESH_COUNT
    manualTurn(s, 4)
    s:run(0.2)
    check(Reader.screen_refreshes[1] and Reader.screen_refreshes[1].mode == "full" and Reader.screen_refreshes[1].whole,
        "the next page turn flashes: " .. refreshes())
end)

case("24. a window over the page: flashes only on page turns, whole, at the reader's rate", function()
    -- blink.md: with a box over the middle of the page the cue's refresh goes
    -- out in pieces around it. A piece that took the counted "partial" was
    -- promoted to a flash of that piece alone (the player bar blinked), and
    -- sooner than every N turns. Only the reader's page refresh may count.
    local pages = W.book{{path = "/t/one.mp4", cues = {
        {id = "t1", dur = 2.6, doc = "c1.xhtml", page = 1}, {id = "t2", dur = 3.1, doc = "c1.xhtml", page = 1},
        {id = "t3", dur = 3.4, doc = "c1.xhtml", page = 1, page_to = 2},
        {id = "t4", dur = 2.8, doc = "c1.xhtml", page = 2},
        {id = "t5", dur = 2.9, doc = "c1.xhtml", page = 3}, {id = "t6", dur = 2.7, doc = "c1.xhtml", page = 3},
        {id = "t7", dur = 3.0, doc = "c1.xhtml", page = 4}, {id = "t8", dur = 2.6, doc = "c1.xhtml", page = 4},
        {id = "t9", dur = 3.2, doc = "c1.xhtml", page = 5}, {id = "t10", dur = 2.5, doc = "c1.xhtml", page = 5},
        {id = "t11", dur = 2.9, doc = "c1.xhtml", page = 6},
        {id = "t12", dur = 3.6, doc = "c1.xhtml", page = 6, page_to = 7},
        {id = "t13", dur = 2.8, doc = "c1.xhtml", page = 7},
        {id = "t14", dur = 3.0, doc = "c1.xhtml", page = 8}, {id = "t15", dur = 3.3, doc = "c1.xhtml", page = 8},
    }}}
    local rate = UI.FULL_REFRESH_COUNT
    UI.FULL_REFRESH_COUNT = 3
    local ok, err = pcall(function()
        local s = session{book = pages}
        local box = {name = "box", paintTo = noop, dimen = Geom:new{x = 60, y = 300, w = 480, h = 200}}
        table.insert(UI._window_stack, 2, {widget = box, x = 0, y = 0})
        s:runTo(pages.cue_by_id.t1.start_time + 0.5)
        s.mark()
        s:runTo(pages.cue_by_id.t15.start_time + 1)
        -- Each turn: its page refresh, in the order they went out.
        local turns, prev_page, flashes = {}, 1, {}
        for _, f in ipairs(s.frames) do
            if f.page ~= prev_page then turns[#turns + 1] = f.t end
            prev_page = f.page
        end
        check(#turns == 7, "seven automatic turns: " .. frames(s))
        for _, r in ipairs(Reader.screen_refreshes) do
            if r.mode ~= "partial" and r.mode ~= "ui" then
                check(r.whole, "a flash of a piece of the page: " .. refreshes())
                local at
                for n, t in ipairs(turns) do
                    if math.abs(t - r.t) < 0.001 then at = n end
                end
                check(at, ("a flash at %.2f, not on a page turn: %s"):format(r.t, refreshes()))
                flashes[#flashes + 1] = at
            end
        end
        -- Every turn counts once: with a rate of 3, turns 2 and 5 flash.
        check(table.concat(flashes, ",") == "2,5", "flashed on turns " .. table.concat(flashes, ",")
            .. " (turns " .. list(turns, function(t) return ("%.2f"):format(t) end) .. "): " .. refreshes())
    end)
    UI.FULL_REFRESH_COUNT = rate
    check(ok, err)
end)

-- What the restart behind a tap does to the focus -----------------------------------
case("25. double tap in the second audio part", function()
    local s = session()
    s.ms:start("/b/two.mp4", book.by_path["/b/two.mp4"].timing, {}, nil, s.playlist, "/b/two.mp4", 0)
    s.ms:navigateToSentenceEntry(cue("b13"))
    s:run(1.5)
    check(s.hm._aligned_sentence.fragment_id == "b13", "b13 focused")
    doubleTap(s, "b15")
    s:run(1.5)
    expectAdvanceRefresh(s, "b13", "b15", "partial")
end)

case("26. stop and pause after a double tap", function()
    local s = session()
    s:runTo(cue("a2").start_time + 0.5)
    doubleTap(s, "a4")
    s:run(1.5)
    s.ms:pause()
    s:run(0.2)
    check(s.hm._pending_boxes and s.frames[#s.frames].focus == "a4", "pause keeps the focus: " .. frames(s))
    s.ms:resume()
    s:run(0.5)
    s.ms:stop()
    s:run(0.2)
    check(not s.hm._pending_boxes and not s.hm._aligned_sentence, "stop clears focus state")
    check(s.frames[#s.frames].focus == "none", "stop repaints without focus: " .. frames(s))
end)

case("27. a failed restart does not leave the old focus behind", function()
    local s = session()
    s:runTo(cue("a2").start_time + 0.5)
    s.engine.load = function() return false end
    s.mark()
    check(not s.ms:start("/b/one.mp4", book.by_path["/b/one.mp4"].timing, {}, nil, s.playlist, "/b/one.mp4", 5),
        "the start fails")
    s:run(0.2)
    check(not s.hm._pending_boxes, "focus cleared after a failed start")
    check(s.frames[#s.frames].focus == "none", "repainted without focus: " .. frames(s))
end)

T.finish()
