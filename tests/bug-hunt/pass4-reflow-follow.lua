-- Bug hunt reproduction (pass 4, read-along N1): a reflow during narration (font size,
-- margins, line spacing, rotation) stops page-follow until the reader taps Return to
-- narration, although the reader never turned a page.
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
-- Run: luajit tests/bug-hunt/pass4-reflow-follow.lua <audiobook fork> <empty temp dir>
-- Fails on today's code (exit 1).
local root = assert(arg[1], "pass the audiobook fork dir"):gsub("/?$", "/")
local W = dofile(root .. "tests/support/speed-world.lua").load(root)
W.tmp = assert(arg[2], "pass an empty temporary directory")

-- Load main.lua for the real PageUpdate handler.
local noop = function() end
package.loaded["ui/widget/container/widgetcontainer"] = { extend = function(_, t) return t end }
for _, k in ipairs({ "ui/widget/infomessage" }) do package.loaded[k] = package.loaded[k] or {} end
local original_dofile = dofile
dofile = function(path) if path:match("/utils.lua$") then return {} end return original_dofile(path) end
local Plugin = original_dofile(root .. "main.lua")
dofile = original_dofile
assert(type(Plugin._handlePageTurnFollow) == "function", "main.lua handler not found")

local R = W.runner("pass 4 · reflow keeps page-follow")

-- Grow the layout: the cue `from_id` and every later cue of its part move one page on.
local function reflow(book, path, from_id)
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
    assert(s.ms.overlay_mode, "overlay session")
    assert(s.painted == cue_id and s.page == e.page,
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

R.case("Playing: font size grows, the page keeps following the narration", function()
    local s, book = startAt("a3")                 -- a1..a4 on page 1; narration at a3
    reflow(book, "/b/one.mp4", "a3")              -- a3 and later now start on page 2
    -- Stock ReaderRolling:updatePos -> _gotoXPointer(page top) -> PageUpdate.
    Plugin._handlePageTurnFollow(s.app)
    s:run(6)                                      -- narration moves on to a4/a5 (page 2)
    expectFollowing(s, "after a reflow while playing")
end)

R.case("Rotation while playing (plugin pauses, resumes after 0.5 s), page keeps following", function()
    local s, book = startAt("a3")
    reflow(book, "/b/one.mp4", "a3")
    Plugin._handlePageTurnFollow(s.app)           -- PageUpdate from SetDimensions, still PLAYING
    s.ms:pause()                                  -- main.lua:5594-5607 onSetRotationMode
    s:run(0.5)
    s.ms:resume()
    s:run(6)
    expectFollowing(s, "after rotation")
end)

R.case("Paused: change the font, then Play, the page turns to the narration", function()
    local s, book = startAt("a3")
    s.ms:pause()
    s:run(0.3)
    reflow(book, "/b/one.mp4", "a3")
    Plugin._handlePageTurnFollow(s.app)
    s:run(1)
    s.ms:resume()
    s:run(3)
    expectFollowing(s, "Play after a reflow while paused")
end)

R.finish()
