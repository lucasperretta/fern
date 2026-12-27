-- An open read-along book on the speed world, for the tests of the narration highlight and of Follow
-- narration page (aligned): the plugin's HighlightManager on the page, KOReader's own refresh queue behind it. From the pinned stock tree:
-- UIManager's setDirty, _refresh and _repaint (merging and flash promotion), ReaderRolling's updatePos,
-- _gotoPage, _gotoXPointer, onGotoXPointer and onRedrawCurrentView, ReaderView's onPageUpdate and
-- recalculate. Simulated: CRe (ids, the pages of each layout, one 30 px line per cue) and the screen, which
-- records every refresh call that would reach the e-ink driver.
--   local W = T.use("speed-world"); local Reader = T.use("reader")(W)
-- Reader.session(book, opts) starts narration and returns the world's session with
--   s.hm, s.painted            the highlight manager, the cue it shows now
--   s.frames, s.page_updates   every paint of the page ({ page, focus, t }; "none" without its cue), page turns
--   s.mark([due])              forget all of these; the counted refresh number `due` from here flashes
--   s.boxes(id)                where a cue is on the page
--   s.rotate()                 the other orientation: two sentences a page instead of four
-- opts: settings, dim (Surrounding text, 50), style, view_mode, visible_pages; main = true: page turns and
-- relayouts go through main.lua's own handlers, and s.return_shown tells whether it shows Return to narration.
-- Reader.screen_refreshes, .dirties (setDirty calls), .shown (windows shown), .UI, .Screen, .Geom
return function(T)
    local stock = T.stock() .. "/frontend/"
    local function noop() end
    return function(W)
        local Reader = { screen_refreshes = {}, dirties = {}, shown = {} }
        local SW, SH = 600, 800
        local screen = package.loaded.device.screen
        screen.getWidth = function() return SW end
        screen.getHeight = function() return SH end

        -- Stock code, on this world's modules.
        local function quiet() return setmetatable({}, { __index = function() return noop end }) end
        local function stockModule(name, modules)
            local chunk = assert(loadfile(stock .. name .. ".lua"))
            setfenv(chunk, setmetatable({ require = function(n)
                if modules[n] ~= nil then return modules[n] end
                return require(n)
            end }, { __index = _G }))
            return chunk()
        end
        -- The named methods of a stock class, compiled from its source.
        local function stockMethods(file, class, names, env)
            local input = assert(io.open(stock .. file, "rb")); local source = input:read("*a"); input:close()
            env[class] = {}
            setmetatable(env, { __index = _G })
            for _, name in ipairs(names) do
                local from = assert(source:find("\nfunction " .. class .. ":" .. name .. "(", 1, true),
                    "stock has no " .. class .. ":" .. name)
                local to = assert(source:find("\nend\n", from, true))
                setfenv(assert(loadstring(source:sub(from, to + 4), "=stock " .. class .. ":" .. name)), env)()
            end
            return env[class]
        end
        local settings = {}
        G_reader_settings = { -- luacheck: ignore
            readSetting = function(_, key) return settings[key] end,
            isTrue = function(_, key) return settings[key] == true end,
            isFalse = function(_, key) return settings[key] == false end,
            nilOrTrue = function(_, key) return settings[key] == nil or settings[key] == true end,
            has = function(_, key) return settings[key] ~= nil end,
        }
        local dbg = quiet()
        dbg.is_on = false
        local Geom = stockModule("ui/geometry", { optmath = stockModule("optmath", { dbg = dbg }), dbg = dbg })

        local Screen = { getWidth = screen.getWidth, getHeight = screen.getHeight,
            beforePaint = noop, afterPaint = noop, hw_dithering = false, bb = {} }
        for mode, method in pairs{ a2 = "refreshA2", fast = "refreshFast", ui = "refreshUI", partial = "refreshPartial",
                ["[ui]"] = "refreshNoMergeUI", ["[partial]"] = "refreshNoMergePartial", flashui = "refreshFlashUI",
                flashpartial = "refreshFlashPartial", full = "refreshFull" } do
            Screen[method] = function(_, x, y, w, h, dither)
                Reader.screen_refreshes[#Reader.screen_refreshes + 1] = { mode = mode, x = x, y = y, w = w, h = h,
                    whole = w >= SW and h >= SH, t = W.now(), dither = dither and true or false }
            end
        end
        local StockUI = stockModule("ui/uimanager", {
            device = setmetatable({ screen = Screen, input = quiet() },
                { __index = function() return function() return false end end }),
            ["ui/event"] = package.loaded["ui/event"], ["ui/geometry"] = Geom, dbg = dbg, logger = quiet(),
            ["ffi/util"] = quiet(), util = quiet(), ["ui/time"] = package.loaded["ui/time"],
            gettext = function(text) return text end, ["ui/hook_container"] = { new = function() return quiet() end },
        })

        -- The plugin's UIManager is the speed world's scheduler with stock's refresh
        -- queue. Stock repaints once per event-loop pass: here, on the next tick.
        local UI = W.UI
        for _, name in ipairs{ "_refresh", "_repaint", "avoidFlashOnNextRepaint" } do UI[name] = StockUI[name] end
        UI.FULL_REFRESH_COUNT = StockUI.FULL_REFRESH_COUNT
        local reader_dialog, repaint_due
        local function forget() Reader.dirties, Reader.shown, Reader.screen_refreshes = {}, {}, {} end
        function UI:setDirty(widget, mode, region, dither)
            Reader.dirties[#Reader.dirties + 1] = { to = widget == "all" and "all" or widget == reader_dialog and "reader" or "other",
                mode = mode, whole = region == nil, t = W.now() }
            StockUI.setDirty(self, widget, mode, region, dither)
            if repaint_due then return end
            repaint_due = true
            self:nextTick(function()
                repaint_due = false
                self:_repaint()
            end)
        end
        function UI:show(widget) Reader.shown[#Reader.shown + 1] = widget and widget.text or "?" end

        T.module("ui/geometry", Geom)
        T.module("ffi/blitbuffer", package.loaded["ffi/blitbuffer"] or {})
        T.module("ui/widget/container/widgetcontainer", { extend = function(_, class) return class end })
        local HighlightManager = dofile(T.plugin() .. "/highlightmanager.lua")
        local Event = package.loaded["ui/event"]
        local Rolling = stockMethods("apps/reader/modules/readerrolling.lua", "ReaderRolling",
            { "_gotoPage", "_gotoXPointer", "onGotoXPointer", "updatePos", "onRedrawCurrentView" },
            { UIManager = UI, Event = Event, band = require("bit").band, logger = quiet() })
        local View = stockMethods("apps/reader/modules/readerview.lua", "ReaderView",
            { "onPageUpdate", "recalculate" }, { UIManager = UI, Event = Event, Geom = Geom })
        local Audiobook
        local function main()
            if not Audiobook then
                Audiobook = dofile(T.plugin() .. "/main.lua")
                for _, fn in ipairs{ Audiobook.onSetRotationMode, Audiobook._cancelRotationResume } do
                    T.upvalue(fn, "UIManager", UI)
                end
            end
            return Audiobook
        end

        local SPINE = { "c1.xhtml", "c2.xhtml", "x1.xhtml" }
        local function docIndex(name)
            for i, doc in ipairs(SPINE) do if doc == name then return i end end
        end
        -- The book in two layouts. The book's own pages, or `per_page` sentences a page;
        -- each content document starts on a new page.
        local function layOut(book, per_page)
            for _, part in ipairs(book.parts) do
                local page, doc, n = 0, nil, 0
                for _, e in ipairs(part.timing) do
                    e.portrait = e.portrait or { page = e.page, page_to = e.page_to }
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

        function Reader.session(book, opts)
            opts = opts or {}
            SW, SH = 600, 800
            local saved = { aligned_focus_dim = opts.dim or 50 }
            for key, value in pairs(opts.settings or {}) do saved[key] = value end
            local s = W.session(book, { settings = saved })
            s.layout = 1 -- CRe's rendering hash: a font change makes a new one
            local app, ui, doc = s.app, s.app.ui, s.app.ui.document
            function s.cue(id) return assert(book.cue_by_id[id], id) end
            app._smil_parser = { _spine_hrefs = SPINE, partReady = function() return true end }
            s.ms._gotoSmilFragment, s.ms._cacheResolvedXPointer = nil, nil -- the real ones
            if opts.main then
                setmetatable(app, { __index = main() })
                app._showReturnToReadAloudButton = function() s.return_shown = true end
                app._hideReturnToReadAloudButton = function() s.return_shown = false end
            end

            -- CRe: ids are namespaced per content document; a raw id does not resolve.
            local function cueOf(xp)
                local n, id = xp:match("^#_doc_fragment_(%d+)_ (.+)$")
                if not n then n, id = xp:match("^/body/DocFragment%[(%d+)%]/body/span%[@id='(.+)'%]$") end
                local e = id and book.cue_by_id[id]
                if e and docIndex(e.text_doc) == (xp:sub(1, 1) == "#" and n + 1 or tonumber(n)) then return e end
            end
            local function xpOf(e) return ("/body/DocFragment[%d]/body/span[@id='%s']"):format(docIndex(e.text_doc), e.fragment_id) end
            -- The view's top line: the first sentence on the page.
            doc.getXPointer = function()
                for _, e in ipairs(book.by_path[s.ms.current_audio_path or book.parts[1].path].timing) do
                    if e.page == s.page then return xpOf(e) end
                end
                return "/body/DocFragment[1]/body/page"
            end
            doc.isXPointerInDocument = function(_, xp) return cueOf(xp) ~= nil end
            doc.getNormalizedXPointer = function(_, xp) local e = cueOf(xp); return e and xpOf(e) or false end
            doc.getPageFromXPointer = function(_, xp)
                local e = cueOf(xp)
                return e and e.page or 1 -- as CRe: page 1 for what it cannot resolve
            end
            doc.getVisiblePageCount = function() return opts.visible_pages or 1 end
            doc.getVisiblePageNumberCount = doc.getVisiblePageCount
            doc.getDocumentRenderingHash = function() return s.layout end
            doc.isRerenderingDelayed = function() return false end
            doc.resetCallCache, doc._readMetadata, doc.clearSelection = noop, noop, noop
            doc.getHeaderHeight = function() return 0 end
            doc.gotoPage = function(_, page) s.page = page end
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
                return { { x = 20, y = 20 + 40 * row, w = 500, h = 30 } }
            end
            doc.getScreenBoxesFromPositions = function(_, a) return s.boxes(a) end

            -- ReaderUI is the window; ReaderView paints the page and its view modules.
            s.frames = {}
            local function area() return Geom:new{ x = 0, y = 0, w = SW, h = SH } end
            local view = setmetatable({ ui = ui, state = { page = s.page, drawn = true }, view_mode = opts.view_mode or "page",
                dimen = area(), visible_area = area(),
                highlight = { temp = {} }, footer_visible = false, img_count = 0, view_modules = {},
                checkAutoSaveSettings = noop, setupNoteMarkPosition = noop }, { __index = View })
            function view:registerViewModule(name, module) self.view_modules[name] = module end
            local dialog = { name = "ReaderUI" }
            -- Yellow background colours the cue's boxes through ReaderView.
            ui.highlight = { getHighlightColor = function() return "yellow" end }
            function view.drawHighlightRect() s.coloured = true end
            function dialog:paintTo(_, x, y)
                local dimmed = false
                s.coloured = false
                local bb = { lightenRect = function() dimmed = true end, paintRect = noop, invertRect = noop, darkenRect = noop }
                for _, module in pairs(view.view_modules) do module:paintTo(bb, x, y) end
                view.state.drawn = true
                s.frames[#s.frames + 1] = { page = s.page, t = W.now(),
                    focus = (dimmed or s.coloured) and s.hm._aligned_sentence and s.hm._aligned_sentence.fragment_id or "none" }
            end
            view.dialog, ui.dialog, ui.view, reader_dialog = dialog, dialog, view, dialog
            local rolling = setmetatable({ ui = ui, view = view, current_page = s.page, current_header_height = 0,
                rendering_hash = s.layout, onUpdateTopStatusBarMarkers = noop, onCheckDomStyleCoherence = noop },
                { __index = Rolling })
            ui.rolling = rolling
            s.page_updates = 0
            -- ReaderUI's modules first, then the plugin, as on the device.
            ui.handleEvent = function(_, ev)
                if ev.name == "PageUpdate" then
                    s.page_updates = s.page_updates + 1
                    rolling.current_page = ev.args[1]
                    view:onPageUpdate(ev.args[1])
                    if opts.main then app:_handlePageTurnFollow() end
                elseif ev.name == "GotoViewRel" then
                    rolling:_gotoPage(s.page + (ev.args[1] or 1))
                elseif ev.name == "PosUpdate" then
                    UI:setDirty(dialog, "partial") -- ReaderView repaints the scrolled view
                elseif ev.name == "DocumentRerendered" then
                    if opts.main then app:onDocumentRerendered()
                    else s.ms:revalidateCueAfterRelayout() end -- what main.lua's handler does
                end
                return true
            end

            local hm = HighlightManager:new{ ui = ui, plugin = app, style = opts.style or "underline" }
            hm._fragmentTextRange = function(_, _, id) return id, id, id end
            hm._fragmentOnCurrentDoc = function() return false end
            local highlight = hm.highlightSentence
            hm.highlightSentence = function(self, cue, ...)
                local ok = highlight(self, cue, ...)
                s.painted = ok and cue.fragment_id or nil
                return ok
            end
            s.hm, s.ms.highlight_manager = hm, hm

            UI._window_stack = { { widget = dialog, x = 0, y = 0 }, { widget = { name = "player", paintTo = noop }, x = 0, y = 0 } }
            UI._dirty, UI._refresh_stack, UI._refresh_func_stack = {}, {}, {}
            UI.refresh_count, UI.refresh_counted, UI.currently_scrolling = 0, false, false
            repaint_due = false
            forget()
            s:start()
            s.ms.playlist_files = s.playlist
            if opts.main then s.bar.visible, s.bar.onSetDimensions = true, noop end
            function s.mark(flash_due_in)
                s:run(0.02)
                s.frames, s.page_updates, s.violations = {}, 0, {}
                forget()
                UI.refresh_count = flash_due_in and (UI.FULL_REFRESH_COUNT - 1 - flash_due_in) % UI.FULL_REFRESH_COUNT or 0
            end
            -- ReaderView:rotate to the other orientation: flash, new size, relayout at
            -- the old top line (ReaderRolling:onSetDimensions), then the plugins'
            -- SetRotationMode handlers.
            function s.rotate()
                local landscape = SW < SH
                rolling.xpointer = doc:getXPointer()
                UI:setDirty(nil, "full")
                SW, SH = SH, SW
                view.dimen, view.visible_area = area(), area()
                layOut(book, landscape and 2 or nil)
                s.layout = s.layout + 1
                rolling:updatePos()
                rolling:onRedrawCurrentView()
                app:onSetRotationMode()
            end
            return s
        end

        -- Main.lua's _startSmilPlayback for a tapped entry in a live session (a double tap on a sentence).
        function Reader.doubleTap(s, id, flash_due_in)
            local e = s.cue(id)
            s.mark(flash_due_in)
            s.tap_at = W.now()
            assert(s.ms:start(e.audio_path, s.book.by_path[e.audio_path].timing, {}, nil, s.playlist, e.audio_path, e.start_time))
            s.ms:navigateToSentenceEntry(e)
        end

        -- For the messages: what was refreshed and painted.
        local function list(items, text)
            local out = {}
            for i, item in ipairs(items) do out[i] = text(item) end
            return #out > 0 and table.concat(out, ", ") or "nothing"
        end
        Reader.list = list
        function Reader.refreshes()
            return list(Reader.screen_refreshes, function(r)
                return ("%s %s@%.2f"):format(r.mode, r.whole and "whole screen" or ("%d,%d %dx%d"):format(r.x, r.y, r.w, r.h), r.t)
            end)
        end
        function Reader.painted(s)
            return list(s.frames, function(f) return ("%s@p%d"):format(f.focus, f.page) end)
        end
        Reader.UI, Reader.Screen, Reader.Geom, Reader.Event = UI, Screen, Geom, Event
        return Reader
    end
end
