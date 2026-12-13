-- run-host: {fork} {tmp} {stock}
-- E-ink refreshes of a narration re-position (double tap, play from here).
-- A double tap on a sentence of the page already on screen must look like a
-- sentence advance: one refresh limited to the old and the new sentence, in
-- the mode an advance uses. It must not repaint the page as a page turn, which
-- refreshes the whole screen and counts toward KOReader's periodic full flash.
--
-- What is real: MediaSync (start, navigateToSentenceEntry, _gotoSmilFragment,
-- the sync loop), MediaEngine on the speed-world clock and HighlightManager.
-- From the pinned stock tree: UIManager's setDirty, _refresh and _repaint (the
-- refresh queue, merging and flash promotion), ReaderRolling's _gotoPage,
-- _gotoXPointer and onGotoXPointer, and ReaderView's onPageUpdate and
-- recalculate. Simulated: CRe (ids, pages, boxes) and the screen, which
-- records every refresh call that would reach the e-ink driver.
-- Arguments: the plugin dir, an empty temporary directory, the stock tree.
local root = assert(arg[1], "pass the plugin dir") .. "/"
local W = dofile(root .. "tests/support/speed-world.lua").load(root)
W.tmp = assert(arg[2], "pass an empty temporary directory")
local stock = assert(arg[3], "pass the pinned stock KOReader directory") .. "/frontend/"
local noop = function() end
local SW, SH = 600, 800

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
-- The named methods of a stock class, compiled from its source.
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
    Screen[method] = function(_, x, y, w, h, dither)
        screen_refreshes[#screen_refreshes + 1] = {mode = mode, x = x, y = y, w = w, h = h,
            whole = w >= SW and h >= SH, t = W.now(), dither = dither and true or false}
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
local dirties, shown, repaint_due = {}, {}, false
local reader_dialog
local function resetUI(window_stack)
    UI._window_stack, UI._dirty, UI._refresh_stack, UI._refresh_func_stack = window_stack, {}, {}, {}
    UI.refresh_count, UI.refresh_counted, UI.currently_scrolling = 0, false, false
    dirties, shown, screen_refreshes, repaint_due = {}, {}, {}, false
end
function UI:setDirty(widget, mode, region, dither)
    dirties[#dirties + 1] = {to = widget == "all" and "all" or widget == reader_dialog and "reader" or "other",
        mode = mode, whole = region == nil, t = W.now()}
    StockUI.setDirty(self, widget, mode, region, dither)
    if repaint_due then return end
    repaint_due = true
    self:nextTick(function()
        repaint_due = false
        self:_repaint()
    end)
end
function UI:show(widget) shown[#shown + 1] = widget and widget.text or "?" end

package.loaded["ui/geometry"] = Geom
package.loaded["ffi/blitbuffer"] = package.loaded["ffi/blitbuffer"] or {}
local HighlightManager = dofile(root .. "highlightmanager.lua")
local Event = package.loaded["ui/event"]
local Rolling = stockMethods("apps/reader/modules/readerrolling.lua", "ReaderRolling",
    {"_gotoPage", "_gotoXPointer", "onGotoXPointer", "updatePos"},
    {UIManager = UI, Event = Event, band = require("bit").band, logger = quiet()})
local View = stockMethods("apps/reader/modules/readerview.lua", "ReaderView",
    {"onPageUpdate", "recalculate"}, {UIManager = UI, Event = Event, Geom = Geom})

-- The book and the reader ------------------------------------------------------
local R = W.runner("focus refresh")
local book = W.sampleBook()
local function cue(id) return assert(book.cue_by_id[id], id) end
local SPINE = {"c1.xhtml", "c2.xhtml", "x1.xhtml"}
local function docIndex(doc_name)
    for i, name in ipairs(SPINE) do
        if name == doc_name then return i end
    end
end

local function session(opts)
    opts = opts or {}
    local book = opts.book or book
    local s = W.session(book, {settings = {aligned_focus_dim = opts.dim or 50}})
    s.layout = 1 -- CRe's rendering hash: a font change makes a new one
    local app, ui, doc = s.app, s.app.ui, s.app.ui.document
    app._smil_parser = {_spine_hrefs = SPINE}
    s.ms._gotoSmilFragment, s.ms._cacheResolvedXPointer = nil, nil -- the real ones

    -- CRe: ids are namespaced per content document; a raw id does not resolve.
    local function cueOf(xp)
        local n, id = xp:match("^#_doc_fragment_(%d+)_ (.+)$")
        if not n then n, id = xp:match("^/body/DocFragment%[(%d+)%]/body/span%[@id='(.+)'%]$") end
        local e = id and book.cue_by_id[id]
        if e and docIndex(e.text_doc) == (xp:sub(1, 1) == "#" and n + 1 or tonumber(n)) then return e end
    end
    doc.getXPointer = function() return ("/body/DocFragment[1]/body/page[%d]"):format(s.page) end
    doc.isXPointerInDocument = function(_, xp) return cueOf(xp) ~= nil end
    doc.getNormalizedXPointer = function(_, xp)
        local e = cueOf(xp)
        return e and ("/body/DocFragment[%d]/body/span[@id='%s']"):format(docIndex(e.text_doc), e.fragment_id) or false
    end
    doc.getPageFromXPointer = function(_, xp)
        local e = cueOf(xp)
        return e and e.page or 1 -- as CRe: page 1 for what it cannot resolve
    end
    doc.getVisiblePageCount = function() return opts.visible_pages or 1 end
    doc.getDocumentRenderingHash = function() return s.layout end
    doc.isRerenderingDelayed = function() return false end
    doc.resetCallCache, doc._readMetadata = noop, noop
    doc.getVisiblePageNumberCount = doc.getVisiblePageCount
    doc.gotoPage = function(_, page) s.page = page end
    doc.clearSelection = noop
    doc.getTextFromXPointers = function(_, a) return a end
    -- One 30 px line per cue, in page order.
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

    -- ReaderUI is the window; ReaderView paints the page and its view modules.
    s.frames = {}
    local view = setmetatable({ui = ui, state = {page = s.page, drawn = true}, view_mode = opts.view_mode or "page",
        dimen = Geom:new{x = 0, y = 0, w = SW, h = SH}, visible_area = Geom:new{x = 0, y = 0, w = SW, h = SH},
        highlight = {temp = {}}, footer_visible = false, img_count = 0, view_modules = {},
        checkAutoSaveSettings = noop, setupNoteMarkPosition = noop}, {__index = View})
    function view:registerViewModule(name, module) self.view_modules[name] = module end
    local dialog = {name = "ReaderUI"}
    -- Yellow background colours the cue's boxes through ReaderView.
    ui.highlight = {getHighlightColor = function() return "yellow" end}
    function view.drawHighlightRect() s.coloured = true end
    function dialog:paintTo(_, x, y)
        local dimmed = false
        s.coloured = false
        local bb = {lightenRect = function() dimmed = true end, paintRect = noop, invertRect = noop, darkenRect = noop}
        for _, module in pairs(view.view_modules) do module:paintTo(bb, x, y) end
        view.state.drawn = true
        s.frames[#s.frames + 1] = {page = s.page, t = W.now(),
            focus = (dimmed or s.coloured) and s.hm._aligned_sentence and s.hm._aligned_sentence.fragment_id or "none"}
    end
    view.dialog, ui.dialog, ui.view, reader_dialog = dialog, dialog, view, dialog
    local rolling = setmetatable({ui = ui, view = view, current_page = s.page, current_header_height = 0,
        rendering_hash = s.layout, onUpdateTopStatusBarMarkers = noop, onCheckDomStyleCoherence = noop},
        {__index = Rolling})
    ui.rolling = rolling
    s.page_updates = 0
    ui.handleEvent = function(_, ev)
        if ev.name == "PageUpdate" then
            s.page_updates = s.page_updates + 1
            rolling.current_page = ev.args[1]
            view:onPageUpdate(ev.args[1])
        elseif ev.name == "GotoViewRel" then
            rolling:_gotoPage(s.page + (ev.args[1] or 1))
        elseif ev.name == "PosUpdate" then
            UI:setDirty(dialog, "partial") -- ReaderView repaints the scrolled view
        elseif ev.name == "DocumentRerendered" then
            -- main.lua Audiobook:onDocumentRerendered
            local relayout = s.ms.revalidateCueAfterRelayout
            if relayout then relayout(s.ms) end
        end
        return true
    end

    local hm = HighlightManager:new{ui = ui, plugin = app, style = opts.style or "underline"}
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
    -- Forget everything up to now; next counted refresh number `due` flashes.
    function s.mark(flash_due_in)
        s:run(0.02)
        s.frames, s.page_updates = {}, 0
        dirties, shown, screen_refreshes = {}, {}, {}
        UI.refresh_count = flash_due_in and (UI.FULL_REFRESH_COUNT - 1 - flash_due_in) % UI.FULL_REFRESH_COUNT or 0
    end
    return s
end

-- main.lua _startSmilPlayback do_start for a tapped entry in a live session.
local function doubleTap(s, id, flash_due_in)
    local e = cue(id)
    s.mark(flash_due_in)
    assert(s.ms:start(e.audio_path, book.by_path[e.audio_path].timing, {}, nil, s.playlist, e.audio_path, e.start_time))
    s.ms:navigateToSentenceEntry(e)
end

local function list(items, fmt)
    local out = {}
    for i, item in ipairs(items) do out[i] = fmt(item) end
    return #out > 0 and table.concat(out, ", ") or "nothing"
end
local function refreshes()
    return list(screen_refreshes, function(r)
        return ("%s %s@%.2f"):format(r.mode, r.whole and "whole screen" or ("%d,%d %dx%d"):format(r.x, r.y, r.w, r.h), r.t)
    end)
end
local function frames(s)
    return list(s.frames, function(f) return ("%s@p%d"):format(f.focus, f.page) end)
end
local function union(a, b)
    local top, bottom = math.min(a.y, b.y), math.max(a.y + a.h, b.y + b.h)
    return {x = math.min(a.x, b.x), y = top, w = math.max(a.x + a.w, b.x + b.w) - math.min(a.x, b.x), h = bottom - top}
end

-- The tap repaints only the strip from the old sentence to the new one, once.
local function expectAdvanceRefresh(s, from, to, mode)
    local what = ("%s -> %s"):format(from, to)
    assert(#shown == 0, what .. ": showed " .. table.concat(shown, ", "))
    assert(s.page_updates == 0, what .. ": the page was re-sent as a page turn (PageUpdate x" .. s.page_updates .. ")")
    for _, d in ipairs(dirties) do
        assert(d.to ~= "all", what .. ": every window was repainted (setDirty \"all\", " .. tostring(d.mode) .. ")")
        assert(not d.whole, what .. ": whole-screen refresh request (" .. tostring(d.mode) .. ")")
    end
    for _, f in ipairs(s.frames) do
        assert(f.focus == from or f.focus == to, what .. ": painted " .. f.focus .. " (" .. frames(s) .. ")")
    end
    assert(s.frames[#s.frames] and s.frames[#s.frames].focus == to, what .. ": never focused (" .. frames(s) .. ")")
    assert(#screen_refreshes == 1, what .. ": expected one screen refresh, got " .. refreshes())
    local r, want = screen_refreshes[1], union(s.boxes(from)[1], s.boxes(to)[1])
    assert(r.mode == mode, what .. ": refresh mode " .. refreshes() .. ", expected " .. mode)
    assert(r.x == want.x and r.y == want.y and r.w == want.w and r.h == want.h,
        ("%s: refreshed %s, expected %d,%d %dx%d"):format(what, refreshes(), want.x, want.y, want.w, want.h))
end

R.case("1. reference: a sentence advance is one regional partial refresh", function()
    local s = session()
    s:runTo(cue("a1").start_time + 0.5)
    s.mark()
    s:runTo(cue("a2").start_time + 0.5)
    expectAdvanceRefresh(s, "a1", "a2", "partial")
end)

R.case("2. double tap a later sentence on the page refreshes like an advance", function()
    local s = session()
    s:runTo(cue("a2").start_time + 0.5)
    doubleTap(s, "a4")
    s:run(1.5)
    expectAdvanceRefresh(s, "a2", "a4", "partial")
    assert(s.painted == "a4" and s.ms._highlighted_sentence_idx, "narration follows a4")
end)

R.case("3. double tap an earlier, already narrated sentence on the page", function()
    local s = session()
    s:runTo(cue("a3").start_time + 0.5)
    assert(s.ms._xpointer_cache["c1.xhtml#a1"], "a1 was cached while it was narrated")
    doubleTap(s, "a1")
    s:run(1.5)
    expectAdvanceRefresh(s, "a3", "a1", "partial")
end)

R.case("4. a sentence change never flashes, also when a flash is due", function()
    -- KOReader promotes every Nth "partial" to "full" or "flashui". Only a page
    -- turn may take that flash: an advance or a tap on the page never does,
    -- and neither counts toward the next one.
    local s = session()
    s:runTo(cue("a1").start_time + 0.5)
    s.mark(1)
    local count = UI.refresh_count
    s:runTo(cue("a2").start_time + 0.5)
    expectAdvanceRefresh(s, "a1", "a2", "partial")
    assert(UI.refresh_count == count, "an advance does not count toward the full flash")
    doubleTap(s, "a4", 1)
    s:run(1.5)
    expectAdvanceRefresh(s, "a2", "a4", "partial")
    assert(UI.refresh_count == count, "a tap does not count toward the full flash")
    for due = 2, UI.FULL_REFRESH_COUNT do
        s = session()
        s:runTo(cue("a2").start_time + 0.5)
        doubleTap(s, "a4", due)
        s:run(1.5)
        expectAdvanceRefresh(s, "a2", "a4", "partial")
    end
end)

R.case("5. double tap while paused", function()
    local s = session()
    s:runTo(cue("a2").start_time + 0.5)
    s.ms:pause()
    s:run(0.3)
    doubleTap(s, "a3")
    s:run(1.5)
    expectAdvanceRefresh(s, "a2", "a3", "partial")
end)

R.case("6. double tap on a browsed page puts the focus on in one refresh", function()
    -- The reader turned to page 2 while page 1 is narrated: no focus there.
    local s = session()
    s:runTo(cue("a2").start_time + 0.5)
    s.app.ui.rolling:_gotoPage(2)
    s.app._readaloud_browsing_away = true
    s.ms:refreshCueForView()
    s:run(0.2)
    assert(s.frames[#s.frames].focus == "none" and s.page == 2, "page 2 without focus: " .. frames(s))
    s.app._readaloud_browsing_away = false -- main.lua startAt
    doubleTap(s, "a6")
    s:run(1.5)
    assert(s.page_updates == 0, "no page turn for a sentence on this page")
    assert(#s.frames == 1 and s.frames[1].focus == "a6", "one paint, focused: " .. frames(s))
    -- The mask changes the whole reading area: one page refresh, as when
    -- narration turns a page, and nothing else.
    assert(#screen_refreshes == 1 and screen_refreshes[1].mode == "partial" and screen_refreshes[1].whole,
        "one page refresh: " .. refreshes())
    for _, d in ipairs(dirties) do assert(d.to ~= "all", "every window was repainted") end
end)

-- A page turn: the page, then the focus on it.
local function pageTurnRefreshes(s)
    local out = {}
    for i, r in ipairs(screen_refreshes) do out[i] = r.mode .. (r.whole and " page" or " strip") end
    return table.concat(out, ", "), s.frames[#s.frames]
end

R.case("7. double tap that needs a page turn refreshes no more than narration's own turn", function()
    local auto = session()
    auto:runTo(cue("a4").start_time + 0.5)
    auto.mark()
    auto:runTo(cue("a5").start_time + 1)
    local auto_seq, auto_last = pageTurnRefreshes(auto)
    assert(auto_last.focus == "a5" and auto_last.page == 2, "narration turned to a5: " .. frames(auto))
    local auto_n = #screen_refreshes

    local s = session()
    s:runTo(cue("a2").start_time + 0.5)
    doubleTap(s, "a6")
    s:run(1.5)
    local seq, last = pageTurnRefreshes(s)
    assert(last.focus == "a6" and last.page == 2, "the tap turned to a6: " .. frames(s))
    assert(#shown == 0, "showed " .. table.concat(shown, ", "))
    for _, f in ipairs(s.frames) do
        assert(f.page == 2 or f.focus ~= "none", "unfocused old page before the turn: " .. frames(s))
    end
    for _, r in ipairs(screen_refreshes) do
        assert(r.mode == "partial", "the turn flashed: " .. refreshes())
    end
    -- The new page arrives focused, in the one refresh of the turn itself.
    assert(#screen_refreshes <= auto_n and seq == "partial page",
        ("tap turn: %s; narration's turn: %s"):format(seq, auto_seq))
    assert(#s.frames == 1, "one paint: " .. frames(s))
end)

R.case("8. a page turn keeps the reader's full-refresh rate", function()
    local s = session()
    s:runTo(cue("a2").start_time + 0.5)
    doubleTap(s, "a6", 1)
    s:run(1.5)
    assert(screen_refreshes[1] and screen_refreshes[1].mode == "full" and screen_refreshes[1].whole,
        "the due full refresh still happens on the turn: " .. refreshes())
end)

R.case("9. scroll view and two-page view keep the reader's own navigation", function()
    local two = session{visible_pages = 2}
    two:runTo(cue("a2").start_time + 0.5)
    doubleTap(two, "a4")
    two:run(1.5)
    assert(two.page_updates == 1 and two.painted == "a4", "two pages: the reader's _gotoPage ran")

    local scroll = session{view_mode = "scroll"}
    local moved = 0
    scroll.app.ui.document.getPosFromXPointer = function() return 4000 end
    scroll.app.ui.rolling._gotoPos = function() moved = moved + 1 end
    scroll:runTo(cue("a2").start_time + 0.5)
    doubleTap(scroll, "a4")
    scroll:run(1.5)
    assert(moved == 1 and scroll.painted == "a4", "scroll view: the reader's _gotoPos ran " .. moved .. " time(s)")
end)

R.case("10. an armed (prepare-only) start on the open page paints nothing", function()
    local s = session()
    s:runTo(cue("a2").start_time + 0.5)
    s.ms:stop()
    s:run(0.3)
    s.mark()
    local e = cue("a3")
    assert(s.ms:start(e.audio_path, book.by_path[e.audio_path].timing, {}, nil, s.playlist, e.audio_path,
        e.start_time, {prepare_only = true}))
    s.ms:navigateToSentenceEntry(e)
    s:run(1)
    assert(not s.hm._pending_boxes, "no sentence painted before Play")
    for _, f in ipairs(s.frames) do assert(f.focus == "none", "focused before Play: " .. frames(s)) end
end)

-- Narration's page turns (R74) -------------------------------------------------
-- The new page goes out once, already showing the cue narrated on it, in the
-- turn's single page refresh. It is never shown first without the cue, and
-- nothing refreshes again for that cue. Run until just before the next cue so
-- a delayed repaint would be caught.
local function expectTurnWithCue(s, id, page, what)
    what = what or id
    assert(#shown == 0, what .. ": showed " .. table.concat(shown, ", "))
    assert(#s.frames == 1, what .. ": expected one paint, got " .. frames(s))
    local f = s.frames[1]
    assert(f.page == page and f.focus == id,
        ("%s: painted %s, expected %s@p%d"):format(what, frames(s), id, page))
    assert(#screen_refreshes == 1 and screen_refreshes[1].whole and screen_refreshes[1].mode == "partial",
        what .. ": expected one page refresh, got " .. refreshes())
    assert(s.page_updates == 1, what .. ": page turns " .. s.page_updates)
end

-- A turn the reader makes: ReaderRolling turns, then the plugin's PageUpdate
-- handler reconciles the cue with the new view (main.lua _handlePageTurnFollow).
local function manualTurn(s, page)
    s.app.ui.rolling:_gotoPage(page)
    s.ms:refreshCueForView()
end

R.case("11. narration turns at a sentence: the new page arrives highlighted, once", function()
    local s = session()
    s:runTo(cue("a4").start_time + 0.5)
    s.mark()
    s:runTo(cue("a6").start_time - 0.1)
    expectTurnWithCue(s, "a5", 2, "a4 -> a5")
end)

R.case("12. a sentence continuing on the next page keeps it highlighted, not the next one", function()
    local s = session()
    s:runTo(cue("a8").start_time + 0.1)
    assert(s.page == 2 and s.frames[#s.frames].focus == "a8", "a8 starts on page 2: " .. frames(s))
    s.mark()
    s:runTo(cue("a9").start_time - 0.1)
    expectTurnWithCue(s, "a8", 3, "a8 tail on page 3")
    -- The next sentence on that page is an ordinary advance.
    s.mark()
    s:runTo(cue("a9").start_time + 0.5)
    expectAdvanceRefresh(s, "a8", "a9", "partial")
end)

R.case("13. a chapter start in the next content document", function()
    local s = session()
    s:runTo(cue("a12").start_time + 0.5)
    s.mark()
    s:runTo(cue("b2").start_time - 0.1)
    expectTurnWithCue(s, "b1", 4, "a12 -> b1")
end)

R.case("14. past an image page onto a page with an image", function()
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

R.case("15. a reader's turn while narrating: away and back", function()
    local s = session()
    s:runTo(cue("a5").start_time + 0.5)
    s.mark()
    manualTurn(s, 3)
    s:run(0.2)
    assert(s.page == 3 and s.app._readaloud_browsing_away, "browsing page 3")
    assert(#s.frames == 1 and s.frames[1].focus == "none", "page 3 without the cue: " .. frames(s))
    -- Narration goes on without turning the reader's page or stamping the cue.
    s:runTo(cue("a7").start_time + 0.5)
    assert(s.page == 3, "narration turned the browsed page to " .. s.page)
    for _, f in ipairs(s.frames) do assert(f.focus == "none", "cue painted while away: " .. frames(s)) end
    -- Back on the narrated page: the cue comes with that page, in its refresh.
    s.mark()
    manualTurn(s, 2)
    s:runTo(cue("a8").start_time - 0.1)
    expectTurnWithCue(s, "a7", 2, "turn back to a7")
    assert(not s.app._readaloud_browsing_away, "following narration again")
end)

R.case("16. a reader's turn right after narration's turn gets no late cue", function()
    local s = session()
    s:runTo(cue("a4").start_time + 0.5)
    s.mark()
    s:runTo(cue("a5").start_time + 0.1)
    assert(s.page == 2 and s.frames[#s.frames].focus == "a5", "narration turned to a5: " .. frames(s))
    s.mark()
    manualTurn(s, 3)
    s:runTo(cue("a6").start_time - 0.1)
    assert(s.page == 3, "the reader's page was turned to " .. s.page)
    for _, f in ipairs(s.frames) do assert(f.focus == "none", "a5 stamped on page 3: " .. frames(s)) end
    assert(#screen_refreshes == 1, "only the reader's turn refreshes: " .. refreshes())
end)

R.case("17. backward turns: a sentence back across the page, and a seek back", function()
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

R.case("18. a jump forward that moves pages (seek or resync)", function()
    local s = session()
    s:runTo(cue("a2").start_time + 0.5)
    s.mark()
    s.ms:seekToTime(cue("a10").start_time + 0.05, true)
    s:runTo(cue("a11").start_time - 0.1)
    expectTurnWithCue(s, "a10", 3, "jump to a10")
end)

R.case("19. a whole run: every page arrives highlighted and each cue paints once", function()
    local s = session()
    s:runTo(cue("a1").start_time + 0.5)
    s.mark()
    s:runTo(cue("b3").start_time + 0.5)
    local turns, prev = 0, {page = 1, focus = "a1"}
    for _, f in ipairs(s.frames) do
        assert(f.focus ~= "none", "a page painted without its cue: " .. frames(s))
        if f.page ~= prev.page then
            turns = turns + 1
        else
            assert(f.focus ~= prev.focus, "the same cue was painted again on its page: " .. frames(s))
        end
        prev = f
    end
    assert(turns == 3, "pages 2, 3 and 4: " .. frames(s))
    assert(#screen_refreshes == #s.frames, ("one refresh per paint: %d paints, %s"):format(#s.frames, refreshes()))
    local whole = 0
    for _, r in ipairs(screen_refreshes) do whole = whole + (r.whole and 1 or 0) end
    assert(whole == turns, "a page refresh per turn only: " .. refreshes())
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

R.case("20. a font change right after narration's turn keeps the cue (scroll view)", function()
    local s = session{view_mode = "scroll"}
    scrollView(s)
    s:runTo(cue("a4").start_time + 0.5)
    s.mark()
    s:runTo(cue("a5").start_time + 0.1)
    local last = s.frames[#s.frames]
    assert(s.page == 2 and last and last.focus == "a5", "narration scrolled to a5: " .. frames(s))
    -- Within 0.35 s of the jump, the same position in a new layout. Stock
    -- updatePos sends DocumentRerendered and no PageUpdate or PosUpdate.
    s.mark()
    s.layout = 2
    s.app.ui.rolling:updatePos()
    s:runTo(cue("a6").start_time - 0.1)
    assert(s.page == 2 and s.page_updates == 0, "the relayout kept the position")
    last = s.frames[#s.frames]
    assert(last and last.focus == "a5" and last.page == 2, "the relaid page lost a5: " .. frames(s))
    assert(s.hm:_boxesMatchCurrentView(), "a5's boxes belong to the new layout")
    assert(#screen_refreshes == 1 and screen_refreshes[1].whole,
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

R.case("21. a cue missed at the turn is painted once when found", function()
    -- Mid-sentence turn: a8's tail on page 3.
    local s = session()
    s:runTo(cue("a8").start_time + 0.1)
    s.mark()
    missFirstLookup(s, 3)
    s:runTo(cue("a9").start_time - 0.1)
    assert(paintsOf(s, "a8", 3) == 1, "a8 painted on page 3 more than once or never: " .. frames(s))
    assert(#screen_refreshes == 2, "the page, then the cue, and nothing more: " .. refreshes())
    -- Turn at a sentence start: a5 first on page 2.
    s = session()
    s:runTo(cue("a4").start_time + 0.5)
    s.mark()
    missFirstLookup(s, 2)
    s:runTo(cue("a6").start_time - 0.1)
    assert(paintsOf(s, "a5", 2) == 1, "a5 painted on page 2 more than once or never: " .. frames(s))
    assert(#screen_refreshes == 2, "the page, then the cue, and nothing more: " .. refreshes())
end)

R.case("22. Yellow background at Surrounding text 100 %: the colour update stays on the cue", function()
    -- Kaleido refreshes a dithered partial with its colour waveform. Only the
    -- cue's strip may take it, as before R74; the page turn stays undithered.
    Screen.hw_dithering = true
    local ok, err = pcall(function()
        local s = session{style = "yellow", dim = 0}
        s:runTo(cue("a8").start_time + 0.1)
        assert(s.page == 2 and s.painted == "a8", "a8 starts on page 2")
        s.mark()
        s:runTo(cue("a9").start_time - 0.1)
        assert(s.page == 3 and s.painted == "a8", "a8's tail on page 3: " .. frames(s))
        local strips = 0
        for _, r in ipairs(screen_refreshes) do
            assert(not (r.whole and r.dither), "a dithered page refresh: " .. refreshes())
            if r.dither then
                strips = strips + 1
                local box = s.boxes("a8")[1]
                assert(r.y <= box.y and r.y + r.h >= box.y + box.h, "the colour strip misses a8: " .. refreshes())
            end
        end
        assert(strips == 1, "one colour update for a8: " .. refreshes())
        local last = s.frames[#s.frames]
        assert(last.focus == "a8" and last.page == 3, "a8 coloured on page 3: " .. frames(s))
    end)
    Screen.hw_dithering = false
    assert(ok, err)
end)

R.case("23. the reader's full flash comes every N page turns, each turn counted once", function()
    -- Due on the turn: the turn flashes, already showing its cue.
    local s = session()
    s:runTo(cue("a8").start_time + 0.1)
    s.mark(1)
    s:runTo(cue("a9").start_time - 0.1)
    assert(#screen_refreshes == 1 and screen_refreshes[1].mode == "full" and screen_refreshes[1].whole,
        "the due flash happens on the turn: " .. refreshes())
    assert(#s.frames == 1 and s.frames[1].focus == "a8" and s.frames[1].page == 3, "flashed with a8: " .. frames(s))
    -- Due one counted refresh later. Before R74 the second paint of a
    -- mid-sentence turn took it (that turn counted twice); now the turn
    -- counts once, as a reader's turn does. Sentence advances on the page
    -- never count, so the next counted page turn flashes.
    s = session()
    s:runTo(cue("a8").start_time + 0.1)
    s.mark(2)
    local before = UI.refresh_count
    s:runTo(cue("a9").start_time - 0.1)
    assert(#screen_refreshes == 1 and screen_refreshes[1].mode == "partial", "no flash on this turn: " .. refreshes())
    assert(UI.refresh_count == (before + 1) % UI.FULL_REFRESH_COUNT,
        ("the turn counted %d times"):format((UI.refresh_count - before) % UI.FULL_REFRESH_COUNT))
    s:runTo(cue("a11").start_time + 0.5)
    assert(UI.refresh_count == (before + 1) % UI.FULL_REFRESH_COUNT, "a sentence advance counted toward the flash")
    s.mark()
    UI.refresh_count = (before + 1) % UI.FULL_REFRESH_COUNT
    manualTurn(s, 4)
    s:run(0.2)
    assert(screen_refreshes[1] and screen_refreshes[1].mode == "full" and screen_refreshes[1].whole,
        "the next page turn flashes: " .. refreshes())
end)

R.case("24. a window over the page: flashes only on page turns, whole, at the reader's rate", function()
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
        assert(#turns == 7, "seven automatic turns: " .. frames(s))
        for _, r in ipairs(screen_refreshes) do
            if r.mode ~= "partial" and r.mode ~= "ui" then
                assert(r.whole, "a flash of a piece of the page: " .. refreshes())
                local at
                for n, t in ipairs(turns) do
                    if math.abs(t - r.t) < 0.001 then at = n end
                end
                assert(at, ("a flash at %.2f, not on a page turn: %s"):format(r.t, refreshes()))
                flashes[#flashes + 1] = at
            end
        end
        -- Every turn counts once: with a rate of 3, turns 2 and 5 flash.
        assert(table.concat(flashes, ",") == "2,5", "flashed on turns " .. table.concat(flashes, ",")
            .. " (turns " .. list(turns, function(t) return ("%.2f"):format(t) end) .. "): " .. refreshes())
    end)
    UI.FULL_REFRESH_COUNT = rate
    assert(ok, err)
end)

R.finish()
