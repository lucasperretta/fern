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
    Screen[method] = function(_, x, y, w, h)
        screen_refreshes[#screen_refreshes + 1] = {mode = mode, x = x, y = y, w = w, h = h,
            whole = w >= SW and h >= SH, t = W.now()}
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
    {"_gotoPage", "_gotoXPointer", "onGotoXPointer"}, {UIManager = UI, Event = Event, band = require("bit").band})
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
    local s = W.session(book, {settings = {aligned_focus_dim = opts.dim or 50}})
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
    function dialog:paintTo(_, x, y)
        local dimmed = false
        local bb = {lightenRect = function() dimmed = true end, paintRect = noop, invertRect = noop, darkenRect = noop}
        for _, module in pairs(view.view_modules) do module:paintTo(bb, x, y) end
        view.state.drawn = true
        s.frames[#s.frames + 1] = {page = s.page, t = W.now(),
            focus = dimmed and s.hm._aligned_sentence and s.hm._aligned_sentence.fragment_id or "none"}
    end
    view.dialog, ui.dialog, ui.view, reader_dialog = dialog, dialog, view, dialog
    local rolling = setmetatable({ui = ui, view = view, current_page = s.page, current_header_height = 0},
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

R.finish()
