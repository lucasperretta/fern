-- run-host: {patches}
local patches = assert(arg[1])
local next_tick, bar, page, went_back = {}, nil, 3, 0
local ui = {
    document = {}, getCurrentPage = function() return page end,
    pagemap = { wantsPageLabels = function() return true end, getCurrentPageLabel = function() return "iii" end },
}
local link = { ui = ui, location_stack = {} }
function link:getCurrentLocation() return { page = page } end
function link:addCurrentLocationToStack(origin)
    self.location_stack[#self.location_stack + 1] = origin or self:getCurrentLocation()
end
function link:onGoBackLink()
    page = table.remove(self.location_stack).page
    went_back = went_back + 1
end
local goto_widget = { ui = ui, gotoPage = function() page = 7 end }
ui.link = link
package.loaded["apps/reader/modules/readergoto"] = goto_widget
package.loaded["apps/reader/modules/readerlink"] = link
package.loaded["ui/uimanager"] = { nextTick = function(_, fn) next_tick[#next_tick + 1] = fn end }
package.loaded.gettext = function(s) return s end
package.loaded["ffi/util"] = { template = function(s, value) return (s:gsub("%%1", value)) end }
package.loaded.kobo_undo = { show = function(spec) bar = spec end }
dofile(patches .. "/2-fern-consistency-jump-undo.lua")

local function drain()
    for _, fn in ipairs(next_tick) do fn() end
    next_tick = {}
end
link:addCurrentLocationToStack()
drain()
assert(not bar, "recording a location without a jump showed Undo")
link:addCurrentLocationToStack()
page = 9
drain()
assert(bar and bar.button == "Back to p. iii", "a jump did not offer the source page label")
bar.undo()
assert(page == 3 and went_back == 1, "one tap did not return to the exact source through the native stack")
bar.undo()
assert(went_back == 1, "a stale Undo returned to an older location")
bar = nil
link:addCurrentLocationToStack()
ui.tearing_down = true
page = 11
drain()
assert(not bar, "Undo appeared after closing the book")
ui.tearing_down = nil
page = 3
goto_widget:gotoPage()
drain()
assert(page == 7 and bar.button == "Back to p. iii", "labeled Go to page lost its return")
bar.undo()
assert(page == 3 and went_back == 2, "labeled Go to page did not return in one tap")
print("OK fern-consistency-jump-undo")
