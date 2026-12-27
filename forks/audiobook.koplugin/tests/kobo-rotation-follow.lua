-- run-host:
-- covers: forks/audiobook.koplugin/focusdim.lua forks/audiobook.koplugin/highlightmanager.lua
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/mediaengine.lua
-- covers: forks/audiobook.koplugin/mediasync.lua forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- A rotation while narrating keeps the page on the narration (R78).
--
-- On the device, a rotation lays the book out again for the new screen size.
-- ReaderRolling goes to the page holding the old top line and sends
-- PageUpdate for it; the narrated sentence often lies on another page in the
-- new layout. The plugin's PageUpdate handler took that view change for a
-- page turn by the reader: it marked the reader as browsed away and showed
-- Return to narration, and the page stopped following.
--
-- Checked here: a rotation (either way, and back, and twice quickly, playing
-- or paused) shows the narrated sentence after the relayout and keeps
-- following, with the rotated screen's one refresh and nothing more; a
-- reader who had turned away before the rotation stays where they are.
--
-- What is real: MediaSync, MediaEngine on the speed-world clock, HighlightManager, main.lua's PageUpdate,
-- DocumentRerendered and rotation handlers, and stock's refresh queue, relayout and page turns
-- (support/reader.lua). Portrait has four sentences a page (a8 runs onto the next page), landscape two.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local W = T.use("speed-world")
local Reader = T.use("reader")(W)
local check, case = W.check, W.case
local refreshes, frames = Reader.refreshes, Reader.painted
local function session() return Reader.session(W.sampleBook(), { main = true }) end

-- Following: the view shows the sentence heard, no Return to narration.
local function expectFollowing(s, what)
    check(not s.app._readaloud_browsing_away and not s.return_shown,
        what .. ": took the relayout for browsing away (Return to narration shown)")
    local id = s.painted
    local e = id and s.cue(id)
    check(e and s.page >= e.page and s.page <= (e.page_to or e.page),
        ("%s: page %d shows no narrated sentence (painted %s)"):format(what, s.page, tostring(id)))
end
-- The rotated screen goes out once, on the narrated sentence's page, with it.
local function expectOneRefresh(s, id, page, what)
    local pages = 0
    for _, r in ipairs(Reader.screen_refreshes) do
        if r.whole then pages = pages + 1 end
    end
    check(pages == 1, what .. ": expected the rotation's one page refresh, got " .. refreshes())
    local last = s.frames[#s.frames]
    check(last and last.page == page and last.focus == id,
        ("%s: painted %s, expected %s@p%d"):format(what, frames(s), id, page))
    for _, f in ipairs(s.frames) do
        check(f.page == page, what .. ": a page other than the sentence's went out: " .. frames(s))
    end
end

case("1. rotating during narration follows the sentence onto its new page, once", function()
    local s = session()
    -- a7 is on portrait page 2 (a5-a8, top line a5). In landscape a5 is on
    -- page 3 and a7 on page 4.
    s:runTo(s.cue("a7").start_time + 0.5)
    check(s.page == 2 and s.painted == "a7", "portrait: a7 on page 2")
    s.mark()
    s.rotate()
    s:run(0.8)
    expectFollowing(s, "after the rotation")
    expectOneRefresh(s, "a7", 4, "landscape")
    -- Narration goes on and the page keeps following, onto the next pages.
    s.mark()
    s:runTo(s.cue("a10").start_time + 0.5)
    expectFollowing(s, "after a7")
    check(s.page == 5 and s.painted == "a10", "landscape: followed to a10 on page 5, at page " .. s.page)
    check(#s.violations == 0, table.concat(s.violations, "\n"))
end)

case("2. rotating back follows too", function()
    local s = session()
    s:runTo(s.cue("a7").start_time + 0.5)
    s.rotate()
    s:run(0.8)
    -- Landscape page 5 (a9, a10). Back to portrait: a9 is on page 3.
    s:runTo(s.cue("a10").start_time + 0.5)
    s.mark()
    s.rotate()
    s:run(0.8)
    expectFollowing(s, "back in portrait")
    expectOneRefresh(s, "a10", 3, "portrait")
    s:runTo(s.cue("b2").start_time + 0.5)
    expectFollowing(s, "portrait, later")
    check(s.page == 4 and s.painted == "b2", "portrait: followed to b2 on page 4, at page " .. s.page)
end)

case("3. a rotation that keeps the sentence on the view repaints it in place", function()
    local s = session()
    -- a5 is the top line: on the view in both layouts.
    s:runTo(s.cue("a5").start_time + 0.5)
    s.mark()
    s.rotate()
    s:run(0.8)
    expectFollowing(s, "a5 stays on the view")
    expectOneRefresh(s, "a5", 3, "landscape")
end)

case("4. rotating back and forth quickly ends on the sentence, following", function()
    local s = session()
    s:runTo(s.cue("a7").start_time + 0.5)
    s.mark()
    -- Within each rotation's resync delay: landscape, portrait, landscape.
    s.rotate()
    s:run(0.2)
    s.rotate()
    s:run(0.2)
    check(s.page == 2 and s.painted == "a7", "portrait again: a7 on page 2, at page " .. s.page)
    s.rotate()
    s:run(0.8)
    expectFollowing(s, "after three rotations")
    check(s.page == 4 and s.painted == "a7", "landscape: a7 on page 4, at page " .. s.page)
    local pages = 0
    for _, r in ipairs(Reader.screen_refreshes) do
        if r.whole then pages = pages + 1 end
    end
    check(pages == 3, "one page refresh per rotation: " .. refreshes())
    s:runTo(s.cue("a10").start_time + 0.5)
    expectFollowing(s, "later")
    check(s.page == 5 and s.painted == "a10", "followed to a10 on page 5, at page " .. s.page)
end)

case("5. rotating while paused shows the paused sentence; Play keeps following", function()
    local s = session()
    s:runTo(s.cue("a7").start_time + 0.5)
    s.ms:pause()
    s:run(0.5)
    s.mark()
    s.rotate()
    s:run(0.8)
    expectFollowing(s, "paused")
    expectOneRefresh(s, "a7", 4, "paused, landscape")
    check(s.ms:isPaused(), "the rotation left narration paused")
    s.ms:resume()
    s:runTo(s.cue("a10").start_time + 0.5)
    expectFollowing(s, "after Play")
    check(s.page == 5 and s.painted == "a10", "followed to a10 on page 5, at page " .. s.page)
end)

case("6. a reader who turned away stays there through a rotation", function()
    local s = session()
    s:runTo(s.cue("a7").start_time + 0.5)
    -- The reader turns back to page 1 (a1-a4).
    s.app.ui.rolling:_gotoPage(1)
    check(s.app._readaloud_browsing_away and s.return_shown, "a page turn by the reader browses away")
    s.rotate()
    s:run(0.8)
    -- Landscape: the old top line a1 is on page 1.
    check(s.app._readaloud_browsing_away and s.return_shown, "the rotation brought the page back")
    check(s.page == 1, "the view moved to page " .. s.page)
    s:runTo(s.cue("a8").start_time + 0.5)
    check(s.page == 1 and s.app._readaloud_browsing_away, "narration pulled the page back")
    -- Return to narration still brings it back, and following resumes.
    check(s.ms:returnToNarration())
    s:run(0.5)
    s:runTo(s.cue("a9").start_time + 0.5)
    expectFollowing(s, "after Return")
end)

case("7. with page-follow off, a rotation keeps the view and shows Return", function()
    local s = session()
    s:runTo(s.cue("a7").start_time + 0.5)
    s.app:setSetting("media_follow_page_turn", false)
    s.rotate()
    s:run(0.8)
    check(s.page == 3, "page-follow off: the view moved to page " .. s.page)
    check(s.app._readaloud_browsing_away and s.return_shown, "page-follow off: Return to narration")
end)

case("8. delayed rerendering: the rotation's resync follows the sentence, the page with it", function()
    -- CRe's partial rerendering: updatePos sends no DocumentRerendered and
    -- does not reposition; the view keeps its page number until drawn.
    local s = session()
    s:runTo(s.cue("a7").start_time + 0.5)
    s.app.ui.document.isRerenderingDelayed = function() return true end
    s.app.ui.rolling.handleRenderingDelayed = function() end
    s.app.ui.doc_settings = {makeTrue = function() end}
    s.mark()
    s.rotate()
    s:run(0.8)
    expectFollowing(s, "after the resync")
    check(s.page == 4 and s.painted == "a7", "landscape: a7 on page 4, at page " .. s.page)
    for _, f in ipairs(s.frames) do
        check(f.page ~= 4 or f.focus == "a7", "page 4 went out without a7 first: " .. frames(s))
    end
end)

-- 10 s on the clock, 0.4 s of it still on the way to the ear, narration set 0.1 s late: the listener is at 9.5 s.
-- The cue lookup and the highlight both take that time, as the sync loop does.
case("9. after a rotation the highlight is where the listener is: less the output latency and the sync offset", function()
    local placed, found
    local ms = setmetatable({
        state = W.MediaSync.STATE.PLAYING, overlay_mode = true, _current_sentence_idx = 4,
        media_engine = { position_latency_s = 0.4, getPosition = function() return 10 end },
        plugin = { getSetting = function(_, key, default)
            if key == "smil_sync_offset_ms" then return 100 end
            return default
        end },
        _findSentenceAtTime = function(_, t) found = t; return 4 end,
        refreshCueForView = function() end,
        _updateHighlightAtTime = function(_, t) placed = t end,
    }, { __index = W.MediaSync })
    ms:resyncAfterRelayout()
    check(found and math.abs(found - 9.5) < 1e-9, "the cue is looked up at " .. tostring(found) .. " s, want 9.5")
    check(placed and math.abs(placed - 9.5) < 1e-9, "the highlight is placed at " .. tostring(placed) .. " s, want 9.5")
end)

T.finish()
