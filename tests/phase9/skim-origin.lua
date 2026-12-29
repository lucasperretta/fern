-- run-host:
-- covers: patches/FernNavigation.lua patches/FernNumber.lua patches/FernWindow.lua
-- covers: patches/2-fern-consistency-jump-undo.lua patches/KoboUndo.lua tests/support/navigation.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local H = T.use("navigation")
local k, Nav = H.scene()
G_reader_settings:saveSetting("skim_dialog_position", "top")
local ui = H.book{ page = 9 }
Nav.jump(ui, 34)
local earlier = ui.link.location_stack[1]
local skim = Nav.skim(ui.gotopage)
H.touch(k, skim, "+1")
H.eq(ui.page, 35, "Skim goes one page forward")
H.touch(k, skim, "−1")
H.eq(ui.page, 34, "Skim is already at its starting page")
H.touch(k, skim, "origin")
H.eq(ui.page, 34, "Skim return leaves the reader at its starting page")
H.eq(#ui.link.location_stack, 1, "the ordinary history entry is still available")
H.eq(ui.link.location_stack[1], earlier, "the earlier place is unchanged")
H.eq(#ui.link.forward_location_stack, 0, "returning in place creates no forward entries")
H.touch(k, skim, "+1")
H.touch(k, skim, "origin")
H.eq(ui.page, 34, "returning from a different page restores the origin")
H.eq(#ui.link.location_stack, 1, "another trip keeps just the earlier place")
ui.link:onGoForwardLink()
H.eq(ui.page, 35, "a normal return still allows going forward")
ui.link:onGoBackLink()
H.eq(ui.page, 34, "Back from the forward trip returns to the origin")
ui.link:onGoBackLink()
H.eq(ui.page, 9, "ordinary Go back uses the earlier history entry")

skim:close()

T.patch("KoboPopup")
local Undo = T.patch("KoboUndo")
T.patch("2-fern-consistency-jump-undo")
local Event = require("ui/event")
local Paging = require("apps/reader/modules/readerpaging")

local function tapUndo()
    local bar = assert(Undo.current(), "the jump should show the Undo bar")
    local button = bar.button.dimen
    H.gesture(k, "tap", button.x + button.w / 2, button.y + button.h / 2)
end

local function pdf()
    local book = H.book{ page = 34 }
    book.rolling = nil
    book.paging = setmetatable({ ui = book, view = book.view, current_page = book.page,
        number_of_pages = book.document:getPageCount(), page_positions = {} }, { __index = Paging })
    book.view.document, book.view.zoom_mode = book.document, "page"
    book.document.configurable = { text_wrap = 0 }
    book.offset = 280
    book.view.footer.onUpdateFooter = function() end
    function book.view:getViewContext()
        return {{ page = book.page, pos = book.offset, zoom = self.zoom_mode == "page" and 1 or 2 }}
    end
    function book.view:restoreViewContext(context)
        book.offset = context[1].pos
        return true
    end
    local receive = book.handleEvent
    function book:handleEvent(event)
        if event.handler == "onGotoPage" or event.handler == "onPageUpdate" then
            self.offset = 0
        elseif event.handler == "onRestoreBookLocation" then
            return self.paging:onRestoreBookLocation(event.args[1])
        end
        return receive(self, event)
    end
    return book
end

for _, use_bar in ipairs({ false, true }) do
    local action = use_bar and "Undo bar" or "Skim return arrow"
    ui = pdf()
    local older = {{ page = 9, pos = 120 }}
    ui.link:addCurrentLocationToStack(older)
    skim = Nav.skim(ui.gotopage)
    H.touch(k, skim, "+1")
    k.ui.tick()
    if use_bar then
        ui:handleEvent(Event:new("GotoPage", 34))
        H.check(Undo.current(), "a page event leaves the Undo bar available")
        tapUndo()
    else
        H.touch(k, skim, "−1")
        H.touch(k, skim, "origin")
    end
    H.eq(ui.page, 34, action .. " stays on the PDF origin page")
    H.eq(ui.offset, 280, action .. " restores the viewport within the PDF origin page")
    H.eq(#ui.link.location_stack, 1, action .. " consumes only the matching history entry")
    H.eq(ui.link.location_stack[1], older, action .. " preserves the earlier location")
    H.eq(#ui.link.forward_location_stack, 0, action .. " creates no same-page forward entry")
    ui.link:onGoBackLink()
    H.eq(ui.page, 9, "ordinary Back still reaches the earlier PDF page")
    H.eq(ui.offset, 120, "ordinary Back still restores the earlier PDF viewport")
    skim:close()
    Undo.dismiss()
end

ui = pdf()
ui.view.zoom_mode = "width"
ui.zooming = {
    onSetZoomMode = function(_, mode) ui.view.zoom_mode = mode end,
    onReZoom = function() ui.offset = 0 end,
}
local pre_skim = {{ page = 9, pos = 120 }}
ui.link:addCurrentLocationToStack(pre_skim)
skim = Nav.skim(ui.gotopage)
H.eq(ui.view.zoom_mode, "page", "Skim fits the PDF page while open")
H.touch(k, skim, "+1")
H.touch(k, skim, "−1")
H.touch(k, skim, "origin")
skim:close()
H.eq(ui.page, 34, "closing Skim leaves the zoomed PDF on the origin page")
H.eq(ui.view.zoom_mode, "width", "closing Skim restores the prior zoom mode")
H.eq(ui.offset, 280, "closing Skim restores the viewport from before it opened")
H.eq(ui.link.location_stack[1], pre_skim, "restoring the zoomed PDF leaves earlier history available")

skim = Nav.skim(ui.gotopage)
H.touch(k, skim, "+1")
k.ui.tick()
ui:handleEvent(Event:new("GotoPage", 34))
skim:close()
tapUndo()
H.eq(ui.offset, 280, "Undo after Skim closes keeps the recovered zoomed viewport")
H.eq(ui.link.location_stack[1], pre_skim, "Undo after closing still preserves earlier history")

-- In continuous view, the reported page can differ from the top of the viewport.
ui = pdf()
local function scrollState(page, y)
    return {{ page = page, zoom = 1, page_area = { y = 0, h = 1000 }, visible_area = { y = y } }}
end
ui.view.page_scroll = true
ui.view.page_states = scrollState(9, 120)
function ui.view:getViewContext() return self.page_states end
function ui.view:restoreViewContext(context)
    self.page_states = context
    return true
end
ui.link:addCurrentLocationToStack()
k.ui.tick()
earlier = ui.link.location_stack[1]
ui:handleEvent(Event:new("GotoPage", 35))
ui.view.page_states = scrollState(34, 280)
ui.link:addCurrentLocationToStack()
ui:handleEvent(Event:new("GotoPage", 50))
ui.view.page_states = scrollState(50, 0)
k.ui.tick()
ui:handleEvent(Event:new("GotoPage", 34))
ui.view.page_states = scrollState(34, 20)
tapUndo()
H.eq(ui.paging:getTopPage(), 34, "Undo leaves the scrolled PDF on its origin page")
H.eq(ui.view.page_states[1].visible_area.y, 280, "Undo restores the PDF scroll offset")
H.eq(#ui.link.location_stack, 1, "Undo consumes only the scrolled PDF origin")
H.eq(ui.link.location_stack[1], earlier, "Undo preserves the earlier PDF place")
H.eq(#ui.link.forward_location_stack, 0, "Undo creates no forward entries at the PDF origin")

for _, origin_page in ipairs({ 34, 41 }) do
    ui = H.book{ page = 9 }
    Nav.jump(ui, 34)
    k.ui.tick()
    Undo.dismiss()
    earlier = ui.link.location_stack[1]
    -- The XPointer survives reflow, even if its page number changes.
    local xpointer = "x34"
    function ui.rolling:getBookLocation() return xpointer end
    Nav.jump(ui, 35)
    xpointer = "x35"
    k.ui.tick()
    ui:handleEvent(Event:new("GotoPage", origin_page))
    xpointer = "x34"
    tapUndo()
    H.eq(ui.page, origin_page, "Undo stays at the EPUB origin on page " .. origin_page)
    H.eq(#ui.link.location_stack, 1, "Undo removes only the jump it offered to reverse")
    H.eq(ui.link.location_stack[1], earlier, "Undo keeps the earlier EPUB place")
    H.eq(#ui.link.forward_location_stack, 0, "Undo at the EPUB origin creates no forward entry")
end

H.finish()
