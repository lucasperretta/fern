-- run-host:
-- covers: patches/FernNavigation.lua patches/FernNumber.lua patches/FernWindow.lua
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local H = T.use("navigation")
local k, Nav = H.scene()
local Paging = require("apps/reader/modules/readerpaging")

local function destination(count, percent, skim)
    local ui = H.book{ count = count }
    ui.view.document, ui.view.zoom_mode = ui.document, "page"
    ui.document.configurable = { text_wrap = 0 }
    ui.view.getViewContext = function() return {{ page = ui.page }} end
    ui.view.footer.onUpdateFooter = function() end
    ui.paging = setmetatable({ ui = ui, view = ui.view, current_page = ui.page,
        number_of_pages = count, page_positions = {} }, { __index = Paging })
    ui.rolling = nil
    local receive = ui.handleEvent
    function ui:handleEvent(event)
        if event.handler == "onGotoPercent" or event.handler == "onGotoPage" then
            return self.paging[event.handler](self.paging, unpack(event.args))
        end
        return receive(self, event)
    end
    local v = Nav.goTo(ui.gotopage)
    H.touch(k, v, "segment:true")
    for digit in tostring(percent):gmatch(".") do H.touch(k, v, "key:" .. digit) end
    H.touch(k, v, skim and "skim" or "go")
    H.check(v.closed, "the action accepts the percentage and closes Go to page")
    k.ui.reset()
    return ui.page
end

for _, count in ipairs({ 100, 101 }) do
    for _, percent in ipairs({ 0, 29, 50, 99, 100 }) do
        local direct = destination(count, percent, false)
        local skim = destination(count, percent, true)
        print(("%d pages at %d%%: Go to %% %d, Skim %d"):format(count, percent, direct, skim))
        H.eq(skim, direct, "Skim and Go to % reach the same PDF page")
    end
end
H.finish()
