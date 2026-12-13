-- run-host: {fork} {tmp} {stock}
-- A rotation while narrating keeps the page following the narration (R78).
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
-- What is real: MediaSync, MediaEngine on the speed-world clock,
-- HighlightManager, main.lua's PageUpdate, DocumentRerendered and rotation
-- handlers. From the pinned stock tree: UIManager's refresh queue,
-- ReaderRolling's updatePos, _gotoPage, _gotoXPointer, onGotoXPointer and
-- onRedrawCurrentView, and ReaderView's onPageUpdate and recalculate.
-- Simulated: CRe (ids, pages per layout, boxes) and the screen.
-- Arguments: the plugin dir, an empty temporary directory, the stock tree.
local root = assert(arg[1], "pass the plugin dir") .. "/"
local W = dofile(root .. "tests/support/speed-world.lua").load(root)
W.tmp = assert(arg[2], "pass an empty temporary directory")
local stock = assert(arg[3], "pass the pinned stock KOReader directory") .. "/frontend/"
local noop = function() end
local SW, SH = 600, 800
local Device = package.loaded.device
Device.screen.getWidth = function() return SW end
Device.screen.getHeight = function() return SH end

-- Stock code -------------------------------------------------------------------
local function read(path)
    local f = assert(io.open(path, "rb"), "cannot read " .. path)
    local text = f:read("*a")
    f:close()
    return text
end
local function quiet() return setmetatable({}, {__index = function() return noop end}) end
local function stockModule(name, modules)
    local chunk = assert(loadfile(stock .. name .. ".lua"))
    setfenv(chunk, setmetatable({require = function(n)
        if modules[n] ~= nil then return modules[n] end
        return require(n)
    end}, {__index = _G}))
    return chunk()
end
local function stockMethods(file, class, names, env)
    local src = read(stock .. file)
    env[class] = {}
    setmetatable(env, {__index = _G})
    for _, name in ipairs(names) do
        local from = assert(src:find("\nfunction " .. class .. ":" .. name .. "(", 1, true),
            "stock " .. class .. ":" .. name .. " is gone; update this test")
        local to = assert(src:find("\nend\n", from, true))
        setfenv(assert(loadstring(src:sub(from, to + 4), "=stock " .. class .. ":" .. name)), env)()
    end
    return env[class]
end

local settings = {}
G_reader_settings = { -- luacheck: ignore
    readSetting = function(_, k) return settings[k] end,
    isTrue = function(_, k) return settings[k] == true end,
    isFalse = function(_, k) return settings[k] == false end,
    nilOrTrue = function(_, k) return settings[k] == nil or settings[k] == true end,
    has = function(_, k) return settings[k] ~= nil end,
}

local dbg = quiet()
dbg.is_on = false
local Geom = stockModule("ui/geometry", {optmath = stockModule("optmath", {dbg = dbg}), dbg = dbg})

-- The screen: every refresh call the driver would get.
local screen_refreshes = {}
local Screen = {getWidth = function() return SW end, getHeight = function() return SH end,
    beforePaint = noop, afterPaint = noop, hw_dithering = false, bb = {}}
for mode, method in pairs{a2 = "refreshA2", fast = "refreshFast", ui = "refreshUI", partial = "refreshPartial",
        ["[ui]"] = "refreshNoMergeUI", ["[partial]"] = "refreshNoMergePartial", flashui = "refreshFlashUI",
        flashpartial = "refreshFlashPartial", full = "refreshFull"} do
    Screen[method] = function(_, x, y, w, h)
        screen_refreshes[#screen_refreshes + 1] = {mode = mode, whole = w >= SW and h >= SH, t = W.now()}
    end
end
local StockUI = stockModule("ui/uimanager", {
    device = setmetatable({screen = Screen, input = quiet()}, {__index = function() return function() return false end end}),
    ["ui/event"] = package.loaded["ui/event"], ["ui/geometry"] = Geom, dbg = dbg, logger = quiet(),
    ["ffi/util"] = quiet(), util = quiet(), ["ui/time"] = package.loaded["ui/time"],
    gettext = function(x) return x end, ["ui/hook_container"] = {new = function() return quiet() end},
})

-- The plugin's UIManager is the speed world's scheduler with stock's refresh
-- queue. Stock repaints once per event-loop pass: here, on the next tick.
local UI = W.UI
for _, name in ipairs{"_refresh", "_repaint", "avoidFlashOnNextRepaint"} do UI[name] = StockUI[name] end
UI.FULL_REFRESH_COUNT = StockUI.FULL_REFRESH_COUNT
local repaint_due = false
function UI:setDirty(widget, mode, region, dither)
    StockUI.setDirty(self, widget, mode, region, dither)
    if repaint_due then return end
    repaint_due = true
    self:nextTick(function()
        repaint_due = false
        self:_repaint()
    end)
end
local function resetUI(window_stack)
    UI._window_stack, UI._dirty, UI._refresh_stack, UI._refresh_func_stack = window_stack, {}, {}, {}
    UI.refresh_count, UI.refresh_counted, UI.currently_scrolling = 0, false, false
    screen_refreshes, repaint_due = {}, false
end

package.loaded["ui/geometry"] = Geom
package.loaded["ffi/blitbuffer"] = package.loaded["ffi/blitbuffer"] or {}
package.loaded["ui/widget/container/widgetcontainer"] = {extend = function(_, t) return t end}
local HighlightManager = dofile(root .. "highlightmanager.lua")
local Audiobook = dofile(root .. "main.lua")
for _, fn in ipairs{Audiobook.onSetRotationMode, Audiobook._cancelRotationResume} do
    for i = 1, 60 do
        local name = debug.getupvalue(fn, i)
        if name == "UIManager" then debug.setupvalue(fn, i, UI); break end
        assert(name, "main.lua: no UIManager upvalue to bind")
    end
end
local Event = package.loaded["ui/event"]
local Rolling = stockMethods("apps/reader/modules/readerrolling.lua", "ReaderRolling",
    {"_gotoPage", "_gotoXPointer", "onGotoXPointer", "updatePos", "onRedrawCurrentView"},
    {UIManager = UI, Event = Event, band = require("bit").band, logger = quiet()})
local View = stockMethods("apps/reader/modules/readerview.lua", "ReaderView",
    {"onPageUpdate", "recalculate"}, {UIManager = UI, Event = Event, Geom = Geom})

-- The book in two layouts --------------------------------------------------------
-- Portrait: four sentences a page (a8 runs onto the next page). Landscape:
-- two a page. Each content document starts on a new page.
local SPINE = {"c1.xhtml", "c2.xhtml", "x1.xhtml"}
local function docIndex(doc_name)
    for i, name in ipairs(SPINE) do
        if name == doc_name then return i end
    end
end
local function layOut(book, per_page)
    for _, part in ipairs(book.parts) do
        local p = book.by_path[part.path]
        local page, doc, n = 0, nil, 0
        for _, e in ipairs(p.timing) do
            e.portrait = e.portrait or {page = e.page, page_to = e.page_to}
            if per_page then
                if e.text_doc ~= doc then doc, n, page = e.text_doc, 0, page + 1
                elseif n % per_page == 0 then page = page + 1 end
                n = n + 1
                e.page, e.page_to = page, nil
            else
                e.page, e.page_to = e.portrait.page, e.portrait.page_to
            end
        end
    end
end

local R = W.runner("rotation follow")

local function session()
    SW, SH = 600, 800
    local book = W.sampleBook()
    local function cue(id) return assert(book.cue_by_id[id], id) end
    local s = W.session(book, {settings = {aligned_focus_dim = 50}})
    s.cue = cue
    s.layout = 1
    local app, ui, doc = s.app, s.app.ui, s.app.ui.document
    setmetatable(app, {__index = Audiobook})
    app._smil_parser = {_spine_hrefs = SPINE}
    app._showReturnToReadAloudButton = function() s.return_shown = true end
    app._hideReturnToReadAloudButton = function() s.return_shown = false end
    s.ms._gotoSmilFragment, s.ms._cacheResolvedXPointer = nil, nil -- the real ones

    local function cueOf(xp)
        local n, id = xp:match("^#_doc_fragment_(%d+)_ (.+)$")
        if not n then n, id = xp:match("^/body/DocFragment%[(%d+)%]/body/span%[@id='(.+)'%]$") end
        local e = id and book.cue_by_id[id]
        if e and docIndex(e.text_doc) == (xp:sub(1, 1) == "#" and n + 1 or tonumber(n)) then return e end
    end
    local function xpOf(e) return ("/body/DocFragment[%d]/body/span[@id='%s']"):format(docIndex(e.text_doc), e.fragment_id) end
    -- The view's top line: the first sentence on the page.
    doc.getXPointer = function()
        for _, e in ipairs(book.by_path[s.ms.current_audio_path or "/b/one.mp4"].timing) do
            if e.page == s.page then return xpOf(e) end
        end
        return "/body/DocFragment[1]/body/page"
    end
    doc.isXPointerInDocument = function(_, xp) return cueOf(xp) ~= nil end
    doc.getNormalizedXPointer = function(_, xp) local e = cueOf(xp); return e and xpOf(e) or false end
    doc.getPageFromXPointer = function(_, xp) local e = cueOf(xp); return e and e.page or 1 end
    doc.getVisiblePageCount = function() return 1 end
    doc.getVisiblePageNumberCount = doc.getVisiblePageCount
    doc.getDocumentRenderingHash = function() return s.layout end
    doc.isRerenderingDelayed = function() return false end
    doc.resetCallCache, doc._readMetadata = noop, noop
    doc.getHeaderHeight = function() return 0 end
    doc.gotoPage = function(_, page) s.page = page end
    doc.clearSelection = noop
    doc.getTextFromXPointers = function(_, a) return a end
    function s.boxes(id)
        local e = book.cue_by_id[id]
        if not (e and s.page >= e.page and s.page <= (e.page_to or e.page)) then return {} end
        local row = 0
        for _, other in ipairs(book.by_path[e.audio_path].timing) do
            if other == e then break end
            if other.page == e.page then row = row + 1 end
        end
        return {{x = 20, y = 20 + 40 * row, w = 500, h = 30}}
    end
    doc.getScreenBoxesFromPositions = function(_, a) return s.boxes(a) end

    s.frames = {}
    local view = setmetatable({ui = ui, state = {page = s.page, drawn = true}, view_mode = "page",
        dimen = Geom:new{x = 0, y = 0, w = SW, h = SH}, visible_area = Geom:new{x = 0, y = 0, w = SW, h = SH},
        highlight = {temp = {}}, footer_visible = false, img_count = 0, view_modules = {},
        checkAutoSaveSettings = noop, setupNoteMarkPosition = noop}, {__index = View})
    function view:registerViewModule(name, module) self.view_modules[name] = module end
    local dialog = {name = "ReaderUI"}
    ui.highlight = {getHighlightColor = function() return "yellow" end}
    function dialog:paintTo(_, x, y)
        local dimmed = false
        local bb = {lightenRect = function() dimmed = true end, paintRect = noop, invertRect = noop, darkenRect = noop}
        for _, module in pairs(view.view_modules) do module:paintTo(bb, x, y) end
        s.frames[#s.frames + 1] = {page = s.page, t = W.now(),
            focus = dimmed and s.hm._aligned_sentence and s.hm._aligned_sentence.fragment_id or "none"}
    end
    view.dialog, ui.dialog, ui.view = dialog, dialog, view
    local rolling = setmetatable({ui = ui, view = view, current_page = s.page, current_header_height = 0,
        rendering_hash = s.layout, onUpdateTopStatusBarMarkers = noop, onCheckDomStyleCoherence = noop},
        {__index = Rolling})
    ui.rolling = rolling
    -- ReaderUI's modules first, then the plugin, as on the device.
    ui.handleEvent = function(_, ev)
        if ev.name == "PageUpdate" then
            rolling.current_page = ev.args[1]
            view:onPageUpdate(ev.args[1])
            app:_handlePageTurnFollow()
        elseif ev.name == "GotoViewRel" then
            rolling:_gotoPage(s.page + (ev.args[1] or 1))
        elseif ev.name == "PosUpdate" then
            UI:setDirty(dialog, "partial")
        elseif ev.name == "DocumentRerendered" then
            app:onDocumentRerendered()
        end
        return true
    end

    local hm = HighlightManager:new{ui = ui, plugin = app, style = "underline"}
    hm._fragmentTextRange = function(_, _, id) return id, id, id end
    hm._fragmentOnCurrentDoc = function() return false end
    local highlight = hm.highlightSentence
    hm.highlightSentence = function(self, c, ...)
        local ok = highlight(self, c, ...)
        s.painted = ok and c.fragment_id or nil
        return ok
    end
    s.hm, s.ms.highlight_manager = hm, hm

    resetUI({{widget = dialog, x = 0, y = 0}, {widget = {name = "player", paintTo = noop}, x = 0, y = 0}})
    s:start()
    s.ms.playlist_files = s.playlist
    s.bar.visible, s.bar.onSetDimensions = true, noop

    function s.mark()
        s:run(0.02)
        s.frames, screen_refreshes = {}, {}
        s.violations = {}
    end
    -- ReaderView:rotate to the other orientation: flash, new size, relayout at
    -- the old top line (ReaderRolling:onSetDimensions), then the plugins'
    -- SetRotationMode handlers.
    function s.rotate()
        local landscape = SW < SH
        rolling.xpointer = doc:getXPointer()
        UI:setDirty(nil, "full")
        SW, SH = SH, SW
        view.dimen = Geom:new{x = 0, y = 0, w = SW, h = SH}
        view.visible_area = Geom:new{x = 0, y = 0, w = SW, h = SH}
        layOut(book, landscape and 2 or nil)
        s.layout = s.layout + 1
        rolling:updatePos()
        rolling:onRedrawCurrentView()
        app:onSetRotationMode()
    end
    return s
end

local function frames(s)
    local out = {}
    for i, f in ipairs(s.frames) do out[i] = ("%s@p%d"):format(f.focus, f.page) end
    return #out > 0 and table.concat(out, ", ") or "nothing"
end
local function refreshes()
    local out = {}
    for i, r in ipairs(screen_refreshes) do
        out[i] = ("%s %s@%.2f"):format(r.mode, r.whole and "page" or "strip", r.t)
    end
    return #out > 0 and table.concat(out, ", ") or "nothing"
end
-- Following: the view shows the sentence heard, no Return to narration.
local function expectFollowing(s, what)
    assert(not s.app._readaloud_browsing_away and not s.return_shown,
        what .. ": took the relayout for browsing away (Return to narration shown)")
    local id = s.painted
    local e = id and s.cue(id)
    assert(e and s.page >= e.page and s.page <= (e.page_to or e.page),
        ("%s: page %d shows no narrated sentence (painted %s)"):format(what, s.page, tostring(id)))
end
-- The rotated screen goes out once, on the narrated sentence's page, with it.
local function expectOneRefresh(s, id, page, what)
    local pages = 0
    for _, r in ipairs(screen_refreshes) do
        if r.whole then pages = pages + 1 end
    end
    assert(pages == 1, what .. ": expected the rotation's one page refresh, got " .. refreshes())
    local last = s.frames[#s.frames]
    assert(last and last.page == page and last.focus == id,
        ("%s: painted %s, expected %s@p%d"):format(what, frames(s), id, page))
    for _, f in ipairs(s.frames) do
        assert(f.page == page, what .. ": a page other than the sentence's went out: " .. frames(s))
    end
end

R.case("1. rotating during narration follows the sentence onto its new page, once", function()
    local s = session()
    -- a7 is on portrait page 2 (a5-a8, top line a5). In landscape a5 is on
    -- page 3 and a7 on page 4.
    s:runTo(s.cue("a7").start_time + 0.5)
    assert(s.page == 2 and s.painted == "a7", "portrait: a7 on page 2")
    s.mark()
    s.rotate()
    s:run(0.8)
    expectFollowing(s, "after the rotation")
    expectOneRefresh(s, "a7", 4, "landscape")
    -- Narration goes on and the page keeps following, onto the next pages.
    s.mark()
    s:runTo(s.cue("a10").start_time + 0.5)
    expectFollowing(s, "after a7")
    assert(s.page == 5 and s.painted == "a10", "landscape: followed to a10 on page 5, at page " .. s.page)
    assert(#s.violations == 0, table.concat(s.violations, "\n"))
end)

R.case("2. rotating back follows too", function()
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
    assert(s.page == 4 and s.painted == "b2", "portrait: followed to b2 on page 4, at page " .. s.page)
end)

R.case("3. a rotation that keeps the sentence on the view repaints it in place", function()
    local s = session()
    -- a5 is the top line: on the view in both layouts.
    s:runTo(s.cue("a5").start_time + 0.5)
    s.mark()
    s.rotate()
    s:run(0.8)
    expectFollowing(s, "a5 stays on the view")
    expectOneRefresh(s, "a5", 3, "landscape")
end)

R.case("4. rotating back and forth quickly ends on the sentence, following", function()
    local s = session()
    s:runTo(s.cue("a7").start_time + 0.5)
    s.mark()
    -- Within each rotation's resync delay: landscape, portrait, landscape.
    s.rotate()
    s:run(0.2)
    s.rotate()
    s:run(0.2)
    assert(s.page == 2 and s.painted == "a7", "portrait again: a7 on page 2, at page " .. s.page)
    s.rotate()
    s:run(0.8)
    expectFollowing(s, "after three rotations")
    assert(s.page == 4 and s.painted == "a7", "landscape: a7 on page 4, at page " .. s.page)
    local pages = 0
    for _, r in ipairs(screen_refreshes) do
        if r.whole then pages = pages + 1 end
    end
    assert(pages == 3, "one page refresh per rotation: " .. refreshes())
    s:runTo(s.cue("a10").start_time + 0.5)
    expectFollowing(s, "later")
    assert(s.page == 5 and s.painted == "a10", "followed to a10 on page 5, at page " .. s.page)
end)

R.case("5. rotating while paused shows the paused sentence; Play keeps following", function()
    local s = session()
    s:runTo(s.cue("a7").start_time + 0.5)
    s.ms:pause()
    s:run(0.5)
    s.mark()
    s.rotate()
    s:run(0.8)
    expectFollowing(s, "paused")
    expectOneRefresh(s, "a7", 4, "paused, landscape")
    assert(s.ms:isPaused(), "the rotation left narration paused")
    s.ms:resume()
    s:runTo(s.cue("a10").start_time + 0.5)
    expectFollowing(s, "after Play")
    assert(s.page == 5 and s.painted == "a10", "followed to a10 on page 5, at page " .. s.page)
end)

R.case("6. a reader who turned away stays there through a rotation", function()
    local s = session()
    s:runTo(s.cue("a7").start_time + 0.5)
    -- The reader turns back to page 1 (a1-a4).
    s.app.ui.rolling:_gotoPage(1)
    assert(s.app._readaloud_browsing_away and s.return_shown, "a page turn by the reader browses away")
    s.rotate()
    s:run(0.8)
    -- Landscape: the old top line a1 is on page 1.
    assert(s.app._readaloud_browsing_away and s.return_shown, "the rotation brought the page back")
    assert(s.page == 1, "the view moved to page " .. s.page)
    s:runTo(s.cue("a8").start_time + 0.5)
    assert(s.page == 1 and s.app._readaloud_browsing_away, "narration pulled the page back")
    -- Return to narration still brings it back, and following resumes.
    assert(s.ms:returnToNarration())
    s:run(0.5)
    s:runTo(s.cue("a9").start_time + 0.5)
    expectFollowing(s, "after Return")
end)

R.case("7. with page-follow off, a rotation keeps the view and shows Return", function()
    local s = session()
    s:runTo(s.cue("a7").start_time + 0.5)
    s.app:setSetting("media_follow_page_turn", false)
    s.rotate()
    s:run(0.8)
    assert(s.page == 3, "page-follow off: the view moved to page " .. s.page)
    assert(s.app._readaloud_browsing_away and s.return_shown, "page-follow off: Return to narration")
end)

R.case("8. delayed rerendering: the rotation's resync follows the sentence, the page with it", function()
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
    assert(s.page == 4 and s.painted == "a7", "landscape: a7 on page 4, at page " .. s.page)
    for _, f in ipairs(s.frames) do
        assert(f.page ~= 4 or f.focus == "a7", "page 4 went out without a7 first: " .. frames(s))
    end
end)

R.finish()
