-- The stock reader already records an origin for Contents, bookmarks, links
-- and Go to page. Offer that same Back action when the jump changes pages.
local ReaderLink = require("apps/reader/modules/readerlink")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

local add = ReaderLink.addCurrentLocationToStack
if not add or ReaderLink._fern_jump_undo then return end
ReaderLink._fern_jump_undo = true

local function currentPageLabel(ui, page)
    if page and ui.pagemap and ui.pagemap:wantsPageLabels() then
        return ui.pagemap:getCurrentPageLabel() or page
    end
    return page
end

local function offerReturn(link, page, label)
    local ui, stack = link.ui, link.location_stack
    local origin = stack[#stack]
    local undo = package.loaded.kobo_undo
    if not (page and origin and undo) then return end
    local function isCurrent()
        return ui.document and not ui.tearing_down and link.location_stack == stack and stack[#stack] == origin
    end
    -- Finish the jump and any list or dialog close before showing the bar.
    -- A manual "add current location" never changes the page.
    UIManager:nextTick(function()
        if not isCurrent() or ui:getCurrentPage() == page then return end
        -- Fern's Skim stays open over the jump: the bar keeps off its
        -- controls, and Skim follows the book back.
        local skim = ui.gotopage and ui.gotopage.skimto
        if not (skim and skim.wentBack) or skim.closed then skim = nil end
        undo.show{
            button = T(_("Back to p. %1"), label),
            above = skim and skim.undoAbove(),
            undo = function()
                if not isCurrent() then return end
                local nav = package.loaded.fern_navigation
                if nav and nav.returnToLocation and link.compareLocationToCurrent then
                    nav.returnToLocation(link, origin)
                elseif link.compareLocationToCurrent and link:compareLocationToCurrent(origin) then
                    link:popFromLocationStack()
                else
                    link:onGoBackLink()
                end
                if skim and not skim.closed then skim.wentBack() end
            end,
        }
    end)
end

function ReaderLink:addCurrentLocationToStack(...)
    local ui = self.ui
    local page = ui.document and ui:getCurrentPage()
    local label = currentPageLabel(ui, page)
    local result = add(self, ...)
    if not self._fern_find_jump then offerReturn(self, page, label) end
    return result
end

-- Stock adds history for numeric Go to page, while the page-label and
-- hidden-flow branches can change pages without adding a location.
local ReaderGoto = require("apps/reader/modules/readergoto")
local gotoPage = ReaderGoto.gotoPage
if gotoPage then
    function ReaderGoto:gotoPage(...)
        local ui = self.ui
        local link = ui.link
        if not (link and ui.document and package.loaded.kobo_undo) then return gotoPage(self, ...) end
        local page = ui:getCurrentPage()
        local label = currentPageLabel(ui, page)
        local location, depth = link:getCurrentLocation(), #link.location_stack
        local result = gotoPage(self, ...)
        if page ~= ui:getCurrentPage() and depth == #link.location_stack then
            add(link, location)
            offerReturn(link, page, label)
        end
        return result
    end
end
