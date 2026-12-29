-- run-host: none
-- Support for the Book map, Page browser, Skim, and Go to page regressions.
return function(T)
    local H = { check = T.check, eq = T.eq, finish = T.finish }

    function H.scene(landscape)
        local k = T.koreader{ ui = "stock", width = landscape and 1680 or 1264,
            height = landscape and 1264 or 1680, color = true }
        local widgets = T.use("widgets")
        T.patch("KoboTheme").tintedIcon = function(file, size)
            return widgets.IconWidget:new{ file = file, width = size, height = size }
        end
        return k, T.patch("FernNavigation")
    end

    function H.top(k)
        local windows = k.ui.windows()
        return windows[#windows]
    end

    function H.emit(k, gesture)
        k.ui.manager:handleInputEvent(require("ui/event"):new("Gesture", gesture))
    end

    function H.gesture(k, kind, x, y)
        H.emit(k, { ges = kind, time = k.clock, pos = require("ui/geometry"):new{ x = x, y = y } })
    end

    function H.touch(k, window, id, kind)
        local c = type(id) == "table" and id or assert(window:control(id), "missing control " .. id)
        H.gesture(k, kind or "tap", window.dimen.x + c.x + c.w / 2, window.dimen.y + c.y + c.h / 2)
    end

    function H.book(options)
        options = options or {}
        local function noop() end
        local function no() return false end
        local ui = { page = options.page or 34, jumps = 0, tidy = 0 }
        local default_toc = { {"Opening", 12, 1}, {"Middle", 42, 1}, {"Closing", 72, 1} }
        local entries = {}
        for i, entry in ipairs(options.toc or default_toc) do
            entries[i] = { title = entry[1], page = entry[2], depth = entry[3], xpointer = "x" .. entry[2] }
        end
        ui.getCurrentPage = function(self) return self.page end
        ui.document = {
            getPageCount = function() return options.count or 312 end,
            getToc = function() return entries end,
            hasHiddenFlows = no, canHaveAlternativeToc = no,
        }
        ui.doc_settings = require("luasettings"):extend{ data = options.settings or {} }
        ui.dialog = ui
        ui.view = { footer = { setTocMarkers = noop },
            shouldInvertBiDiLayoutMirroring = function() return options.mirrored or false end }
        ui.rolling = { getBookLocation = function() return "x" .. ui.page end }
        local Link = require("apps/reader/modules/readerlink")
        ui.link = setmetatable({ ui = ui, location_stack = {}, forward_location_stack = {} }, { __index = Link })
        local Toc = require("apps/reader/modules/readertoc")
        ui.toc = setmetatable({ ui = ui, pageno = ui.page, toc_ticks_ignored_levels = {} }, { __index = Toc })
        ui.handmade = { isHandmadeTocEnabled = no, isHandmadeTocEditEnabled = no,
            isHandmadeHiddenFlowsEnabled = no, isHandmadeHiddenFlowsEditEnabled = no }
        ui.bookmark = { onPageUpdate = noop }
        ui.gotopage = { ui = ui, getPinnedPageNumber = noop }
        ui.thumbnail = { ui = ui, tidyCache = function() ui.tidy = ui.tidy + 1 end,
            cancelPageThumbnailRequests = noop, getPageThumbnail = noop }
        function ui:handleEvent(event)
            local arg1 = event.args[1]
            if event.handler == "onGotoPage" or event.handler == "onPageUpdate" then
                self.page = arg1
            elseif event.handler == "onRestoreBookLocation" then
                self.page = tonumber(arg1.xpointer:sub(2))
            else
                return
            end
            self.jumps = self.jumps + 1
            self.toc.pageno = self.page
            if self.paging then self.paging.current_page = self.page end
        end
        return ui
    end

    return H
end
