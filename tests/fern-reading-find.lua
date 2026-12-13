-- run-host: {patches}/2-fern-reading-find.lua {patches}/2-fern-consistency-jump-undo.lua
-- Host test for patches/2-fern-reading-find.lua over the real
-- KoboActionSheet.lua (stubbed KOReader widgets, no frontend):
-- 1. after the results list, the bar is one Fern sheet: ← to all results at
--    this match, "“q” · n of m", Previous and Next (holds: first and last),
--    above the footer, never over the match; stepping redraws it in place;
-- 2. after the input's ▷ / ◁, the same bar with stock's own steps; ← finds
--    all the matches;
-- 3. a page turn by hand (tap or swipe outside, a page button) closes the bar
--    and turns the page (QR18);
-- 4. kobo_reader_sheets_off gives stock's bars.
-- The ReaderSearch stand-in follows stock's gotoResultsItem and
-- onShowSearchDialog (readersearch.lua:402-605, 873-963): it moves, marks the
-- match and shows a ButtonDialog with stock's button row.
local patch = assert(arg[1], "pass the find bar patch path")
local failures, checks = 0, 0
local function check(cond, msg)
    checks = checks + 1
    if not cond then failures = failures + 1; print("FAIL " .. msg) end
end
local function eq(a, b, msg) check(a == b, ("%s: expected %s, got %s"):format(msg, tostring(b), tostring(a))) end

-- ── Stubs ───────────────────────────────────────────────────────────────
local stack, dirty, closed = {}, {}, {}
local UIManager = {}
function UIManager:show(w)
    stack[#stack + 1] = w
    if w.onShow then w:onShow() else w.visible = true end
end
function UIManager:close(w)
    for i = #stack, 1, -1 do if stack[i] == w then table.remove(stack, i) end end
    closed[#closed + 1] = w
    if w.onCloseWidget then w:onCloseWidget() else w.visible = false end
end
function UIManager:setDirty(...) dirty[#dirty + 1] = { ... } end
local next_tick, after_tick = {}, nil
function UIManager:nextTick(fn) next_tick[#next_tick + 1] = fn end
function UIManager:tickAfterNext(fn) after_tick = fn end
local function drain()
    for _, callback in ipairs(next_tick) do callback() end
    next_tick = {}
end
function UIManager:scheduleIn() end
function UIManager:unschedule() end
local function top() return stack[#stack] end

local settings = { kobo_theme_intensity = "medium" }
G_reader_settings = {
    isTrue = function(_, k) return settings[k] == true end,
    nilOrTrue = function(_, k) return settings[k] ~= false end,
    readSetting = function(_, k, default)
        if settings[k] == nil and default ~= nil then settings[k] = default end
        return settings[k]
    end,
}
local SW, SH = 1264, 1680
package.loaded.device = { isTouchDevice = function() return true end, hasKeys = function() return false end,
    screen = { getHeight = function() return SH end, getWidth = function() return SW end,
        scaleBySize = function(_, n) return n end, isColorEnabled = function() return false end } }
package.loaded["ui/event"] = { new = function(_, name, ...) return { name = name, args = { ... } } end }
package.loaded["ui/uimanager"] = UIManager
package.loaded["ui/size"] = { padding = { small = 5 } }
package.loaded.logger = { warn = function(...) print("WARN", ...) end, dbg = function() end }
package.loaded.gettext = setmetatable({ pgettext = function(_, t) return t end }, { __call = function(_, t) return t end })
package.loaded["ffi/util"] = { template = function(s, ...)
    local args = { ... }
    return (s:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
end }
local trapped = 0
package.loaded["ui/trapper"] = { wrap = function(_, fn) trapped = trapped + 1; return fn() end }

local Geom = {}
Geom.__index = Geom
function Geom:new(o) return setmetatable(o or {}, Geom) end
function Geom:copy() return Geom:new{ x = self.x, y = self.y, w = self.w, h = self.h } end
function Geom:contains(g)
    return self.x <= g.x and self.y <= g.y and self.x + self.w >= g.x + (g.w or 0) and self.y + self.h >= g.y + (g.h or 0)
end
function Geom:combine(g)
    local x0, y0 = math.min(self.x, g.x), math.min(self.y, g.y)
    return Geom:new{ x = x0, y = y0, w = math.max(self.x + self.w, g.x + g.w) - x0,
        h = math.max(self.y + self.h, g.y + g.h) - y0 }
end
local function widget(size)
    return { new = function(_, o)
        o = o or {}
        o.getSize = function(this) return size(this) end
        o.free = function() end
        o.paintTo = function() end
        return o
    end }
end
local InputContainer = {}
function InputContainer:extend(o) o = o or {}; o.__index = o; return setmetatable(o, { __index = self }) end
function InputContainer:new(o)
    o = setmetatable(o or {}, self)
    if o.init then o:init() end
    return o
end
function InputContainer:handleEvent() end
package.loaded["ffi/blitbuffer"] = { Color8 = function(v) return v end, ColorRGB32 = function() return 0 end }
package.loaded["ui/font"] = { getFace = function(_, name, size) return { name = name, size = size } end }
package.loaded["ui/geometry"] = Geom
package.loaded["ui/gesturerange"] = { new = function(_, o) return o end }
package.loaded["ui/widget/container/inputcontainer"] = InputContainer
package.loaded["ui/widget/iconwidget"] = widget(function(w) return { w = w.width, h = w.height } end)
-- One-line labels and titles (a title in quotes is still one line); a quote
-- fills the lines it is given.
package.loaded["ui/widget/textboxwidget"] = widget(function(w)
    local quote = w.text:sub(1, 3) == "\u{201C}" and not (w.face and tostring(w.face.name):find("Bold"))
    return { w = w.width, h = quote and w.height or 40 }
end)
package.loaded["ui/widget/textwidget"] = widget(function(w) return { w = 10 * #w.text, h = 30 } end)

-- ── ReaderSearch, as stock runs it ──────────────────────────────────────
local log = {}
local FOOTER = 110
local RS = {}
RS.__index = RS
package.loaded["apps/reader/modules/readersearch"] = RS
local function stockRow(buttons) return { buttons = { buttons }, name = "stock_button_dialog" } end
function RS:restorePageView() log[#log + 1] = "restore" end
function RS:onShowFindAllResults() log[#log + 1] = "list@" .. tostring(self.findall_results_item_index) end
function RS:findAllText(text) log[#log + 1] = "findall:" .. text end
function RS:search(pattern, origin)
    self.searches = (self.searches or 0) + 1
    return self.next_res and self.next_res(origin) or { { start = "s" .. self.searches, ["end"] = "e" .. self.searches } }
end
local ReaderLink = {}
function ReaderLink:addCurrentLocationToStack()
    self.location_stack[#self.location_stack + 1] = self.ui:getCurrentPage()
end
function ReaderLink:onGoBackLink()
    self.ui.page = table.remove(self.location_stack)
end
package.loaded["apps/reader/modules/readerlink"] = ReaderLink
package.loaded["apps/reader/modules/readergoto"] = {}

function RS:gotoResultsItem(index)
    if self.ui.link then
        self.ui.link:addCurrentLocationToStack()
        self.ui.page = index
    end
    log[#log + 1] = "goto:" .. index
    local dialog
    dialog = stockRow({
        { text = "\u{21BA}", callback = function() end },
        { icon = "chevron.left", enabled = index > 1, callback = function() UIManager:close(dialog); self:gotoResultsItem(index - 1) end },
        { text = index .. " / " .. #self.result_menu.item_table },
        { icon = "chevron.right", callback = function() UIManager:close(dialog); self:gotoResultsItem(index + 1) end },
        { icon = "appbar.search" },
    })
    dialog.tap_close_callback = function() self:restorePageView() end
    UIManager:show(dialog)
end
function RS:onShowSearchDialog(text, direction)
    self.wait_button = stockRow({ { text = "⌛" } })
    local function step(name, origin, initial)
        local function find()
            log[#log + 1] = name
            self._last = self:search(text, origin)
            if self.ui.link then
                self.ui.link:addCurrentLocationToStack()
                self.ui.page = self.ui.page + 1
            end
        end
        return function()
            if self.slow then
                UIManager:show(self.wait_button)
                UIManager:tickAfterNext(function()
                    find()
                    UIManager:close(self.wait_button)
                    if initial then UIManager:show(self.search_dialog) end
                end)
            else
                find()
                if initial then UIManager:show(self.search_dialog) end
            end
        end
    end
    self.search_dialog = stockRow({
        { text = "|<", callback = step("from_start", -1) },
        { text = "<", callback = step("previous", 1) },
        { icon = "appbar.search" },
        { text = ">", callback = step("next", 1) },
        { text = ">|", callback = step("from_end", -1) },
    })
    step("first-search", 0, true)()
    return true
end

local Find = dofile(patch)
check(package.loaded.fern_reading_find == Find, "module published")
local patch_dir = patch:match("^(.*/)") or "./"
local Sheet = package.loaded.kobo_action_sheet or dofile(patch_dir .. "KoboActionSheet.lua")
local u = Sheet.u

-- A reader: match boxes by range start; the footer is FOOTER px tall.
local boxes_at = {}
local events = {}
local function newSearch(opts)
    opts = opts or {}
    local n = opts.count or 12
    local items = {}
    for i = 1, n do items[i] = { start = "r" .. i, ["end"] = "r" .. i .. "e" } end
    local s = setmetatable({
        last_search_text = "shore",
        result_menu = { item_table = items },
        ui = {
            rolling = true,
            document = { getScreenBoxesFromPositions = function(_, a)
                local y = boxes_at[a]
                return y and { { x = 110, y = y, w = 600, h = 50 } } or {}
            end },
            view = { footer_visible = true, footer = { getHeight = function() return FOOTER end } },
            handleEvent = function(_, e) events[#events + 1] = e end,
        },
    }, RS)
    s.view = s.ui.view
    return s
end
local function target(sh, id)
    for _, t in ipairs(sh.targets or {}) do if t.id == id then return t end end
end
local function center(r) return Geom:new{ x = r.x + math.floor(r.w / 2), y = r.y + math.floor(r.h / 2), w = 0, h = 0 } end
local function tap(sh, id) sh:onTapSheet(nil, { pos = center(target(sh, id).screen) }) end
local function hold(sh, id) sh:onHoldSheet(nil, { pos = center(target(sh, id).screen) }) end
local function reset() stack, log, events, dirty, closed = {}, {}, {}, {}, {} end
local footer_top = SH - FOOTER
local function clearOf(sh, y, msg)
    local b = sh:bounds()
    check(b.y >= y + 50 or b.y + b.h <= y, ("%s: bar %d..%d clear of the match %d..%d"):format(msg, b.y, b.y + b.h, y, y + 50))
end

-- 1. After the results list.
reset()
boxes_at.r3 = 400
local s = newSearch()
s:gotoResultsItem(3)
local bar = top()
eq(bar and bar.name, "fern_find_bar", "the Fern bar shows instead of stock's row")
eq(#stack, 1, "stock's button row is not shown")
eq(bar:page().title, "\u{201C}shore\u{201D} · 3 of 12", "header: query and count")
check(target(bar, "back") ~= nil, "header has ← (back to all results)")
check(target(bar, "close") ~= nil, "header has ×")
check(target(bar, "previous").enabled and target(bar, "next").enabled, "Previous and Next")
local b = bar:bounds()
check(b.y + b.h <= footer_top, "above the footer (" .. (b.y + b.h) .. " <= " .. footer_top .. ")")
check(b.h <= 360, "one control row under the header (" .. b.h .. " px)")
check(b.y + b.h >= footer_top - u(8) - 2, "at the bottom edge, above the footer")
clearOf(bar, 400, "match high")
local first_y = b.y

-- Next: stock's own step, the bar redraws in place (no close, no new bar).
boxes_at.r4 = 600
tap(bar, "next")
eq(log[#log], "goto:4", "Next goes to the next match")
eq(top(), bar, "the same bar stays")
eq(#closed, 0, "no close and reopen between matches")
eq(bar:page().title, "\u{201C}shore\u{201D} · 4 of 12", "count follows")
eq(bar:bounds().y, first_y, "the bar stays put from match to match")

-- A match low on the page: the bar sits directly above it.
boxes_at.r5 = footer_top - 120
tap(bar, "next")
b = bar:bounds()
clearOf(bar, footer_top - 120, "match low")
check(b.y + b.h <= footer_top - 120, "match low: the bar is above the match")
-- Back to a high match: back at the bottom edge.
boxes_at.r6 = 300
tap(bar, "next")
eq(bar:bounds().y, first_y, "back at the bottom edge for a high match")

-- Holds: first and last.
hold(bar, "previous")
eq(log[#log], "goto:1", "hold Previous: first match")
check(not target(bar, "previous").enabled, "Previous off at the first match")
hold(bar, "next")
eq(log[#log], "goto:12", "hold Next: last match")
check(not target(bar, "next").enabled, "Next off at the last match")

-- ←: the list at this match, as stock's "n / m" button.
log = {}
tap(bar, "back")
check(not bar.visible and #stack == 0, "← closes the bar")
eq(table.concat(log, ","), "restore,list@12", "← opens all results at this match")

-- ×: stock's close (restorePageView).
reset()
s:gotoResultsItem(2)
bar = top()
tap(bar, "close")
check(#stack == 0, "× closes")
eq(log[#log], "restore", "× restores the page view as stock")

-- 2. A tap outside turns the page (QR18): bar closed, tap passed to the page.
reset()
s:gotoResultsItem(2)
bar = top()
local outside = Geom:new{ x = SW - 50, y = 300, w = 0, h = 0 }
bar:onTapSheet(nil, { ges = "tap", pos = outside })
check(#stack == 0, "outside tap closes the bar")
eq(events[1] and events[1].name, "Gesture", "the tap goes on to the page")
eq(events[1] and events[1].args[1].pos, outside, "the same tap")
eq(log[#log], "restore", "the match mark is cleared as stock's close")
-- A swipe: the same.
reset()
s:gotoResultsItem(2)
bar = top()
check(bar.ges_events.SwipeSheet ~= nil, "the bar listens for swipes")
bar:onSwipeSheet(nil, { ges = "swipe", direction = "west", pos = Geom:new{ x = 600, y = 300, w = 0, h = 0 } })
check(#stack == 0, "swipe closes the bar")
eq(events[1] and events[1].name, "Gesture", "the swipe goes on to the page")
-- A page button: closes and turns the page.
reset()
s:gotoResultsItem(2)
bar = top()
bar:onPageNext()
check(#stack == 0, "page button closes the bar")
eq(events[1] and events[1].name, "GotoViewRel", "and turns the page")
eq(events[1] and events[1].args[1], 1, "forward")
reset()
s:gotoResultsItem(2)
top():onPagePrev()
eq(events[1] and events[1].args[1], -1, "back button turns back")
-- A tap on the bar is not passed on.
reset()
s:gotoResultsItem(2)
bar = top()
local inside = bar:bounds()
bar:onTapSheet(nil, { pos = Geom:new{ x = inside.x + 5, y = inside.y + inside.h - 3, w = 0, h = 0 } })
check(#stack == 1 and #events == 0, "a tap on the bar itself stays on the bar")
UIManager:close(bar)

-- 3. After the input's ▷: stock's steps in the Fern bar.
reset()
local i = newSearch()
boxes_at.s1, boxes_at.s2, boxes_at.s3 = 500, footer_top - 100, 400
i:onShowSearchDialog("shore", 0)
bar = top()
eq(bar and bar.name, "fern_find_bar", "search bar: the Fern bar")
eq(#stack, 1, "search bar: stock's row not shown")
eq(bar:page().title, "\u{201C}shore\u{201D}", "search bar: the query, no count before the list")
check(target(bar, "back") ~= nil, "search bar: ← to all results")
clearOf(bar, 500, "search bar first match")
tap(bar, "next")
eq(log[#log], "next", "search bar Next runs stock's step")
eq(top(), bar, "search bar stays (stock's bar stayed too)")
clearOf(bar, footer_top - 100, "search bar match low")
tap(bar, "previous")
eq(log[#log], "previous", "search bar Previous runs stock's step")
hold(bar, "previous")
eq(log[#log], "from_start", "hold Previous: first match in the book")
hold(bar, "next")
eq(log[#log], "from_end", "hold Next: last match in the book")
log = {}
tap(bar, "back")
eq(table.concat(log, ","), "restore,findall:shore", "search bar ←: all matches")
eq(trapped, 1, "find all runs in stock's Trapper")
check(#stack == 0, "search bar ← closes")
-- A second search replaces the bar.
reset()
i:onShowSearchDialog("shore", 0)
local first_bar = top()
i:onShowSearchDialog("gate", 0)
check(#stack == 1 and top() ~= first_bar and top():page().title == "\u{201C}gate\u{201D}", "a new search: one bar")
UIManager:close(top())

-- Slow regex: a delayed step recomputes the band's position after the jump.
reset()
local regex = newSearch()
regex.slow = true
regex:onShowSearchDialog("sh.re", 0)
eq(top(), regex.wait_button, "initial regex: native wait appears before the result")
after_tick()
bar = top()
eq(bar and bar.name, "fern_find_bar", "slow regex: the Fern bar after the wait")
local original_y = bar:bounds().y
tap(bar, "next")
eq(top(), regex.wait_button, "regex Next waits for the native step")
eq(bar:bounds().y, original_y, "regex Next keeps the bar still while waiting")
after_tick()
eq(top(), bar, "regex Next reuses the same bar")
check(bar:bounds().y < original_y, "regex Next moves above the new low match")
clearOf(bar, footer_top - 100, "regex Next")
UIManager:close(bar)

-- The two real patches coexist. Findings record the native location history
-- without putting Undo over Previous and Next. A regular jump still does.
reset()
local offered = {}
package.loaded.kobo_undo = { show = function(spec) offered[#offered + 1] = spec end }
if arg[2] then dofile(arg[2]) end
local combined = newSearch()
combined.ui.page = 20
combined.ui.getCurrentPage = function(ui) return ui.page end
local link = setmetatable({ ui = combined.ui, location_stack = {} }, { __index = ReaderLink })
combined.ui.link = link
combined:gotoResultsItem(3)
bar = top()
drain()
eq(#offered, 0, "first list match: no overlapping jump Undo")
tap(bar, "next")
drain()
eq(#offered, 0, "Next list match: no overlapping jump Undo")
eq(#link.location_stack, 2, "Find retains the stock location history")
UIManager:close(bar)
combined.slow = true
combined:onShowSearchDialog("sh.re", 0)
after_tick()
bar = top()
drain()
tap(bar, "next")
after_tick()
drain()
eq(#offered, 0, "slow initial and Next jumps do not show Undo")
UIManager:close(bar)
local origin = combined.ui.page
link:addCurrentLocationToStack()
combined.ui.page = 40
drain()
eq(#offered, 1, "an ordinary jump still offers Undo")
if offered[1] then
    offered[1].undo()
    eq(combined.ui.page, origin, "ordinary Undo returns to the stock origin")
end

-- 4. Off: stock's bars.
reset()
settings.kobo_reader_sheets_off = true
s:gotoResultsItem(3)
eq(top() and top().name, "stock_button_dialog", "off: stock results bar")
reset()
i:onShowSearchDialog("shore", 0)
eq(top() and top().name, "stock_button_dialog", "off: stock search bar")
settings.kobo_reader_sheets_off = nil

-- Other windows are never held back.
reset()
UIManager:show({ name = "other" })
eq(top().name, "other", "other windows show")

print(("fern reading find: %d checks, %d failed"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
