-- Loads the real headphonedialog.lua with stub KOReader widgets and checks
-- hit-testing, paging, touch-target sizes, drawing details and refresh regions.
-- Host only (LuaJIT); widget metrics are approximations, so this proves the
-- dialog's logic, not its pixels. Pixels: tests/menu-render scene in the VM.
-- Usage: luajit tests/kobo-headphone-dialog.lua <plugin dir>
local root = assert(arg[1], "pass the plugin directory") .. "/"
local passed = 0
local function pass(name) passed = passed + 1; print("PASS " .. name) end

local W, H = 1264, 1680
local dirty, closes, scheduled = {}, {}, 0
local function class(base)
    local c = {}
    c.__index = c
    setmetatable(c, { __index = base })
    function c:extend(o) o = o or {}; o.__index = o; return setmetatable(o, { __index = self }) end
    function c:new(o) o = setmetatable(o or {}, self); if o.init then o:init() end; return o end
    return c
end
local Geom = class()
function Geom:copy() return Geom:new{ x = self.x, y = self.y, w = self.w, h = self.h } end
function Geom:combine(b)
    local x, y = math.min(self.x, b.x), math.min(self.y, b.y)
    return Geom:new{ x = x, y = y, w = math.max(self.x + self.w, b.x + b.w) - x,
        h = math.max(self.y + self.h, b.y + b.h) - y }
end
local Screen = { getWidth = function() return W end, getHeight = function() return H end,
    scaleBySize = function(_, n) return n end, isColorEnabled = function() return false end }
local Text = class()
function Text:getSize()
    local size = self.face.size
    return { w = math.floor(#self.text * size * 0.5), h = math.floor(size * 1.4) }
end
function Text:free() self.freed = true end
function Text:paintTo() end
local Box = class(Text)
function Box:getSize()
    local size = self.face.size
    local lines = math.max(1, math.ceil(#self.text * size * 0.5 / self.width))
    local h = math.floor(lines * size * (1 + self.line_height))
    if self.height then h = math.min(h, self.height) end
    return { w = self.width, h = h }
end
local Icon = class()
function Icon:getSize() return { w = self.width, h = self.height } end
function Icon:paintTo() end
local Input = class()
local UI = {
    setDirty = function(_, widget, fn)
        local mode, region = fn()
        dirty[#dirty + 1] = { widget = widget, mode = mode, region = region }
    end,
    close = function(_, widget, mode, region)
        closes[#closes + 1] = { mode = mode, region = region }
        if widget.onCloseWidget then widget:onCloseWidget() end
    end,
    scheduleIn = function() scheduled = scheduled + 1 end,
    nextTick = function() scheduled = scheduled + 1 end,
}
package.loaded["ffi/blitbuffer"] = { Color8 = function(v) return { v } end,
    ColorRGB32 = function(r, g, b) return { r, g, b } end }
package.loaded.device = { screen = Screen, hasKeys = function() return false end }
package.loaded["ui/font"] = { getFace = function(_, name, size) return { name = name, size = size } end }
package.loaded["ui/geometry"] = Geom
package.loaded["ui/gesturerange"] = { new = function(_, o) return o end }
package.loaded["ui/widget/iconwidget"] = Icon
package.loaded["ui/widget/container/inputcontainer"] = Input
package.loaded["ui/widget/textboxwidget"] = Box
package.loaded["ui/widget/textwidget"] = Text
package.loaded["ui/uimanager"] = UI
package.loaded.audiobook_gettext = function(s) return s end
package.loaded["ffi/util"] = { template = function(s, ...)
    local args = { ... }
    return (s:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
end }

local Dialog = dofile(root .. "headphonedialog.lua")
local Picker = dofile(root .. "headphonepicker.lua")
local u = function(n) return math.floor(n * math.min(W, H) / 560 + 0.5) end
local touch = math.floor(44 * math.min(W, H) / 568 + 0.5)

local function devices(n)
    local list = {}
    for i = 1, n do
        list[i] = { name = ("Headphones %02d"):format(i), address = ("AA:00:00:00:00:%02d"):format(i), paired = i <= 2 }
    end
    return list
end

local function make(list, queued)
    local log = { connects = {}, scans = {}, closes = {} }
    local dialog
    local current = list
    local p = Picker.new{
        queued = queued ~= false,
        list = function() return current end,
        connect = function(dev, report, progress) log.connects[#log.connects + 1] = { dev = dev, report = report, progress = progress } end,
        scan = function(report) log.scans[#log.scans + 1] = report end,
        on_close = function(reason) log.closes[#log.closes + 1] = reason; if dialog then dialog:dismiss() end end,
        render = function() if dialog then dialog:update() end end,
    }
    p:open()
    dialog = Dialog:new{ picker = p }
    return p, dialog, log, function(l) current = l end
end

local function tap(dialog, x, y)
    return dialog:onTapDialog(nil, { pos = { x = dialog.dimen.x + x, y = dialog.dimen.y + y } })
end
local function center(t) return t.x + math.floor(t.w / 2), t.y + math.floor(t.h / 2) end
local function partWith(dialog, pattern)
    for _, part in ipairs(dialog.parts) do
        local w = part.widget
        if (w.text and w.text:find(pattern, 1, true)) or (w.file and w.file:find(pattern, 1, true)) then return part end
    end
end

do -- hit-testing in the list
    local list = devices(2)
    local p, d, log = make(list)
    local row = partWith(d, "Headphones 02")
    assert(row, "second row drawn")
    assert(tap(d, d.pad + 5, row.y + 2))
    assert(#log.connects == 1 and log.connects[1].dev == list[2], "row tap starts that exact device")
    assert(p.state == "connecting")
    pass("tapping a row selects that exact headphone")

    p, d, log = make(devices(2))
    local before = #log.connects
    assert(tap(d, -50, -50) == true, "outside taps are absorbed")
    assert(tap(d, d.width + 40, 10) == true)
    assert(#log.connects == before and p.state == "choose")
    pass("taps outside the frame are absorbed and do nothing")

    p, d, log = make(devices(2))
    local x_icon = assert(partWith(d, "/ink/x.svg"), "× drawn in ink")
    assert(tap(d, x_icon.x + 3, x_icon.y + 3))
    assert(p.state == "closed" and log.closes[1] == "cancel")
    pass("× is ink and cancels")
end

do -- Scan and footer buttons: ≥44 px (568 scale) tap areas without changing what is drawn
    local p, d, log = make(devices(2))
    local shape
    for _, s in ipairs(d.shapes) do if s.kind == "button" then shape = s end end
    assert(shape and shape.h == u(40), "Scan still draws 40 design px")
    local scan_target = d.targets[#d.targets]
    assert(scan_target.h >= touch, "Scan tap area " .. scan_target.h .. " < " .. touch)
    assert(tap(d, shape.x + 10, shape.y - 1), "just above the drawn Scan button still hits")
    assert(#log.scans == 1 and p.state == "scanning")
    assert(partWith(d, "Searching for devices") and partWith(d, "Searching…"))
    for _, t in ipairs(d.targets) do assert(t.h >= touch, "every target ≥ 44") end
    local back
    for _, s in ipairs(d.shapes) do if s.kind == "button" then back = s end end
    assert(back.h == u(47), "footer buttons are drawn about 9.5 mm tall")
    assert(tap(d, back.x + 10, back.y + back.h - 1), "the bottom of the drawn Back button hits")
    assert(p.state == "choose")
    pass("Scan and footer tap areas reach 44 px; footer buttons about 9.5 mm")
end

do -- failed and power footers, lead spacing, plain clock
    local list = devices(2)
    local p, d, log = make(list)
    p:select(list[1])
    assert(partWith(d, "clock-plain.svg"), "connecting uses the plain clock")
    assert(not partWith(d, "/clock.svg"))
    log.connects[1].report(false, "Stereo audio unavailable.")
    assert(p.state == "failed")
    local lead = assert(partWith(d, "couldn’t confirm"))
    local lead_bottom = lead.y + lead.widget:getSize().h
    local next_top = math.huge
    for _, part in ipairs(d.parts) do if part.y > lead.y and part.y < next_top then next_top = part.y end end
    assert(next_top - lead_bottom >= u(12), "lead keeps a 12 px gap below")
    assert(lead.widget.line_height == 0.45, "lead leading ≈ 1.45")
    assert(d.pad == u(23), "side inset 23")
    local retry = assert(partWith(d, "Retry"))
    assert(tap(d, retry.x, retry.y))
    assert(p.state == "connecting" and #log.connects == 2)
    log.connects[2].report(false, "again")
    local other = assert(partWith(d, "Choose another device"))
    assert(tap(d, other.x, other.y))
    assert(p.state == "choose")
    pass("failed footer hit-tests Retry and Choose another; lead gap, leading and inset match")

    -- A refused pairing has its own heading and lead; the audio wording stays away.
    p, d, log = make(list)
    p:select(list[1])
    log.connects[1].report(false, "Put the device in pairing mode, then tap Retry.", "pairing")
    assert(p.state == "failed")
    assert(partWith(d, "Pairing didn’t finish"), "pairing failure has its own heading")
    assert(partWith(d, "couldn’t pair with Headphones 01"), "pairing failure has its own lead")
    assert(partWith(d, "What to try") and partWith(d, "pairing mode"), "the instruction is shown once, as what to try")
    assert(not partWith(d, "Stereo audio") and not partWith(d, "stereo audio") and not partWith(d, "What happened"),
        "a pairing failure must not be worded as an audio failure")
    local headings = 0
    for _, part in ipairs(d.parts) do
        if part.widget.text and part.widget.text:find("Pairing didn’t finish", 1, true) then headings = headings + 1 end
    end
    assert(headings == 1, "the heading is not repeated in the body")
    local retry_button
    for _, part in ipairs(d.parts) do if part.widget.text == "Retry" then retry_button = part end end
    assert(retry_button and partWith(d, "Choose another device"), "pairing failure keeps both actions")
    -- Retry that then fails on audio goes back to the audio wording.
    assert(tap(d, retry_button.x, retry_button.y) and #log.connects == 2)
    log.connects[2].report(false, "Stereo audio unavailable.")
    assert(partWith(d, "Stereo audio unavailable") and partWith(d, "couldn’t confirm") and partWith(d, "What happened"))
    assert(not partWith(d, "Pairing didn’t finish"), "the pairing wording clears with the next attempt")
    pass("a refused pairing reads as pairing, not as a stereo audio failure")

    p, d = make(list)
    p:select(list[1])
    log = nil
    p.state = "pairing"
    d:update()
    assert(partWith(d, "can’t respond"), "pairing copy is honest about the blocked UI")
    assert(#d.targets == 1, "pairing offers only × (no button it could not honour)")
    pass("pairing has its own state and copy")
end

do -- paging: every device is reachable, order kept, one dialog
    local list = devices(14)
    local p, d, log = make(list)
    assert(d.pages > 1, "14 devices need paging on a 1680 px screen")
    assert(d.dimen.y >= 0 and d.dimen.y + d.dimen.h <= H, "dialog stays on screen")
    local seen = {}
    -- The panel's pager (← N / M →): both arrows always, paging wraps at the ends.
    local back = assert(partWith(d, "/back.svg"), "← on page 1")
    assert(partWith(d, "1 / "))
    assert(tap(d, back.x + 2, back.y + 2) and d.page == d.pages, "← on page 1 wraps to the last page")
    local fwd = assert(partWith(d, "/skip.svg"))
    assert(tap(d, fwd.x + 2, fwd.y + 2) and d.page == 1, "→ on the last page wraps to page 1")
    -- Each arrow's target runs from its row end to the count: never smaller
    -- than the old thirds-wide Previous / Next targets.
    local third = math.floor(d.inner_w / 3)
    local function targetAt(x, y)
        for _, t in ipairs(d.targets) do
            if x >= t.x and x < t.x + t.w and y >= t.y and y < t.y + t.h then return t end
        end
    end
    local bt, ft = assert(targetAt(back.x + 2, back.y + 2)), assert(targetAt(fwd.x + 2, fwd.y + 2))
    assert(bt.w >= third and ft.w >= third, "pager targets at least a third of the row wide")
    assert(bt.x == d.pad and ft.x + ft.w == d.pad + d.inner_w, "pager targets reach the row ends")
    assert(tap(d, d.pad + 2, back.y + 2) and d.page == d.pages, "the row's left end pages back")
    assert(tap(d, d.pad + d.inner_w - 2, back.y + 2) and d.page == 1, "the row's right end pages forward")
    -- The count is not a target: a tap on "N / M" does not page.
    local count = assert(partWith(d, " / " .. d.pages))
    local cw = count.widget:getSize().w
    assert(bt.x + bt.w <= count.x and ft.x >= count.x + cw, "the targets stop at the count")
    assert(not targetAt(count.x + math.floor(cw / 2), back.y + 2), "no target on the count")
    tap(d, count.x + math.floor(cw / 2), back.y + 2)
    assert(d.page == 1, "a tap on the count does not page")
    for page = 1, d.pages do
        assert(d.page == page)
        for _, dev in ipairs(d.visible_rows) do seen[#seen + 1] = dev.address end
        if page < d.pages then
            local nxt = assert(partWith(d, "/skip.svg"))
            local before = #dirty
            assert(tap(d, nxt.x + 2, nxt.y + 2))
            assert(#dirty == before + 1 and dirty[#dirty].mode == "ui", "page change: one ui refresh")
        end
    end
    assert(#seen == #list)
    assert(partWith(d, "/skip.svg") and partWith(d, "/back.svg"), "last page: both arrows, as on the panel")
    for i, address in ipairs(seen) do assert(address == p.devices[i].address, "order kept across pages") end
    -- A row on the last page selects the device shown there.
    local last = d.visible_rows[#d.visible_rows]
    local part = assert(partWith(d, last.name))
    assert(tap(d, d.pad + 5, part.y + 2))
    assert(log.connects[1].dev == last)
    pass("paging reaches every device in order; rows on later pages select the right device")

    p, d, log = make(list)
    local nxt = assert(partWith(d, "/skip.svg"))
    tap(d, nxt.x + 2, nxt.y + 2)
    assert(d.page == 2)
    p:scan()
    log.scans[1](true)
    assert(d.page == 1, "a refreshed list starts at page 1")
    assert(make(devices(3)) and true)
    local _, small = make(devices(3))
    assert(small.pages == 1 and not partWith(small, "/skip.svg"), "no pager when everything fits")
    pass("refreshed lists reset to page 1; no pager when all rows fit")
end

do -- several pages: the dialog keeps one height, so Next never lands on Scan
    for _, dims in ipairs({ { 1264, 1680 }, { 1680, 1264 } }) do
        local saved_w, saved_h = W, H
        W, H = dims[1], dims[2]
        local _, probe = make(devices(40))
        local n = probe.per_page * 2 + 1   -- the last page holds a single row
        local p, d = make(devices(n))
        assert(d.pages == 3)
        local function snapshot()
            local pager, scan = assert(partWith(d, " / " .. d.pages)), assert(partWith(d, "Scan for"))
            return { y = d.dimen.y, h = d.dimen.h, pager_y = pager.y, scan_y = scan.y }
        end
        local first = snapshot()
        local next_x, next_y
        for _ = 2, d.pages do
            local nxt = assert(partWith(d, "/skip.svg"))
            next_x, next_y = nxt.x, nxt.y
            local before = #dirty
            assert(tap(d, nxt.x + 2, nxt.y + 2))
            local now = snapshot()
            for k, v in pairs(first) do
                assert(now[k] == v, ("%dx%d page %d: %s moved %d → %d"):format(W, H, d.page, k, v, now[k]))
            end
            assert(dirty[#dirty].widget == d and #dirty == before + 1, "a same-size page refreshes only the dialog")
        end
        assert(#d.visible_rows == 1)
        -- A second tap where → was stays on the pager (it wraps), never on Scan.
        local scans = #p.devices
        assert(tap(d, next_x + 2, next_y + 2) and d.page == 1 and p.state == "choose" and #p.devices == scans)
        W, H = saved_w, saved_h
    end
    pass("paging keeps the dialog height, the pager and Scan in place on a short last page")
end

do -- a long failure reason is cut so the footer stays on screen in landscape
    for _, dims in ipairs({ { 1680, 1264 }, { 1448, 1072 }, { 1264, 1680 } }) do
        local saved_w, saved_h = W, H
        W, H = dims[1], dims[2]
        local list = devices(2)
        local p, d, log = make(list)
        p:select(list[1])
        log.connects[1].report(false, ("The headset refused the audio profile. "):rep(80))
        assert(p.state == "failed")
        local retry = assert(partWith(d, "Retry"))
        local bottom = H - math.max(u(8), math.floor(H * 0.06))
        assert(d.dimen.y + d.dimen.h <= bottom, ("%dx%d: dialog bottom %d past %d"):format(W, H, d.dimen.y + d.dimen.h, bottom))
        assert(d.dimen.y + retry.y < H, "Retry stays on screen")
        local x, y = retry.x + 2, retry.y + 2
        assert(tap(d, x, y) and #log.connects == 2, "Retry still answers")
        W, H = saved_w, saved_h
    end
    pass("long failure text is bounded; Retry and Choose another stay on screen")
end

do -- the dialog stays below the reader's status bar in both orientations
    local saved_w, saved_h = W, H
    for _, dims in ipairs({ { 1264, 1680 }, { 1680, 1264 }, { 1072, 1448 }, { 1448, 1072 } }) do
        W, H = dims[1], dims[2]
        local bar = math.floor(43 * math.min(W, H) / 420 + 0.5)
        for _, n in ipairs({ 1, 3, 6, 14, 30 }) do
            local _, d = make(devices(n))
            assert(d.dimen.y >= bar, ("%dx%d, %d devices: top %d under the %d px bar"):format(W, H, n, d.dimen.y, bar))
            assert(d.dimen.y + d.dimen.h <= H, ("%dx%d, %d devices: dialog leaves the screen"):format(W, H, n))
            assert(#d.visible_rows >= 1)
        end
    end
    -- The reader chrome's own bar height wins when it is loaded.
    W, H = 1680, 1264
    package.loaded.kobo_reader_chrome = { StatusBar = { height = function() return 300 end } }
    local _, d = make(devices(14))
    assert(d.dimen.y >= 300 and d.dimen.y + d.dimen.h <= H and d.pages > 1)
    package.loaded.kobo_reader_chrome = nil
    W, H = saved_w, saved_h
    pass("the dialog stays below the status bar in portrait and landscape; rows page as needed")
end

do -- refresh regions: ui only, union when shrinking, close region, no timers
    dirty, closes, scheduled = {}, {}, 0
    local list = devices(3)
    local p, d, log = make(list)
    local old = d.dimen:copy()
    p:select(list[1]) -- choose → connecting shrinks
    local e = dirty[#dirty]
    assert(e.widget == "all" and e.mode == "ui", "shrink repaints the page below in ui mode")
    local union = old:combine(d.dimen)
    assert(e.region.x == union.x and e.region.y == union.y and e.region.w == union.w and e.region.h == union.h)
    old = d.dimen:copy()
    log.connects[1].report(false, "A long failure reason that wraps across more than one line of the dialog body text.")
    e = dirty[#dirty]
    assert(d.dimen.h > old.h and e.widget == d and e.mode == "ui", "growth refreshes the dialog region")
    assert(e.region.y == d.dimen.y and e.region.h == d.dimen.h)
    p:cancel()
    assert(closes[#closes].mode == "ui" and closes[#closes].region == d.dimen, "close refreshes its own region")
    -- Over the reading page the close flashes its own region, as the reader sheets do.
    package.loaded["apps/reader/readerui"] = { instance = {} }
    local _, over = make(devices(2))
    over:dismiss()
    assert(closes[#closes].mode == "flashui" and closes[#closes].region == over.dimen, "over the book: flashui")
    -- A self-close (connected) hands over to playback: ui, no flash.
    local _, auto = make(devices(2))
    auto.picker.close_reason = "connected"
    auto:dismiss()
    assert(closes[#closes].mode == "ui", "a self-close over the book stays ui")
    -- A picker closed with no reason reports and stores a cancel.
    local _, bare = make(devices(2))
    bare.picker:close()
    assert(bare.picker.close_reason == "cancel", "close(nil) stores cancel")
    -- With Fern's popups loaded, their over-reader rule decides.
    local asked = 0
    package.loaded.kobo_popup_rules = { overReader = function() asked = asked + 1; return false end }
    local _, fern = make(devices(2))
    fern:dismiss()
    assert(asked == 1 and closes[#closes].mode == "ui", "the popups' rule decides when Fern is loaded")
    package.loaded.kobo_popup_rules = nil
    -- Over the top panel the panel repaints itself: ui.
    package.loaded["apps/reader/readerui"] = { instance = { _kobo_panel = {} } }
    local _, on_panel = make(devices(2))
    on_panel:dismiss()
    assert(closes[#closes].mode == "ui", "over the panel: ui")
    package.loaded["apps/reader/readerui"] = nil
    for _, x in ipairs(dirty) do assert(x.mode == "ui", "only ui refreshes") end
    assert(scheduled == 0, "the dialog schedules no timers")
    pass("refresh regions: ui only, old∪new on shrink, own region on growth and close, no timers")
end

do -- the serif heading asks for the bundled Bold file, with fallbacks
    -- Which face KOReader really draws with is checked against the stock font
    -- module in tests/kobo-headphone-font.lua; this covers the request order.
    local Font = package.loaded["ui/font"]
    local real = Font.getFace
    local function heading()
        local _, d = make(devices(1))
        local w = assert(partWith(d, "Choose a device")).widget
        return w.face.name, w.bold
    end
    local name, bold = heading()
    assert(name == "noto/NotoSerif-Bold.ttf" and bold == false,
        "heading asks for the Bold file itself, without a bold flag: " .. tostring(name) .. " " .. tostring(bold))
    Font.getFace = function(self, name, size)
        if name:find("/", 1, true) then return nil end
        return real(self, name, size)
    end
    name, bold = heading()
    assert(name == "NotoSerif-Regular.ttf" and bold == true, "falls back to the bare name KOReader promotes to bold")
    Font.getFace = function(self, name, size)
        if name:find("Serif", 1, true) then return nil end
        return real(self, name, size)
    end
    name, bold = heading()
    assert(name == "cfont" and bold == true, "falls back to the UI font, bold")
    Font.getFace = real
    pass("serif heading asks for fonts/noto Bold, then the bare Regular name with bold, then the UI font")
end

do -- the frame at the sheets' weight, painted inside; nothing below the rule moves
    local sheet = function(n) return math.max(1, math.floor(n * math.min(W, H) / 500 + 0.5)) end
    local _, d = make(devices(2))
    assert(d.border == math.max(sheet(1.5), u(1.5)) and d.border == 4, "outline 4 px at 1264 px, as the sheets'")
    local rule = d.shapes[1]
    assert(rule.kind == "rule" and rule.h == math.max(sheet(1), u(1)) and rule.h == 3, "header rule 3 px, as the sheets'")
    assert(rule.x == d.border and rule.w == d.width - 2 * d.border, "the rule runs full width inside the outline")
    -- The rule grows upward into the gap: its bottom edge stays where the 2 px rule ended.
    local lead = assert(partWith(d, "Select a device"))
    assert(rule.y + rule.h + u(12) == lead.y, "the lead keeps its place under the rule")
    pass("picker outline and header rule at the sheets' weight; nothing below the rule moves")
end

do -- the power lead keeps the baseline voice of the other leads
    local p, d = make(devices(2))
    p.state = "power"
    d:update()
    assert(partWith(d, "Fern couldn’t turn on Bluetooth. Check Bluetooth in Kobo Home."), "baseline power lead")
    pass("the power lead reads as the other leads (Fern couldn’t …)")
end

do -- the primary fill comes from the theme's one rule when Fern loaded it
    local asked
    package.loaded.kobo_theme = { resolved = function() return { accent = { 0x80, 0xA0, 0x90 } } end,
        primaryFill = function(accent) asked = accent; return { 0x10, 0x20, 0x30 } end }
    local list = devices(2)
    local p, d, log = make(list)
    p:select(list[1])
    log.connects[1].report(false, "again")
    assert(p.state == "failed")
    local fill
    for _, s in ipairs(d.shapes) do if s.kind == "button" and s.fill == s.line then fill = s.fill end end
    local want = math.floor(0.299 * 0x10 + 0.587 * 0x20 + 0.114 * 0x30 + 0.5)
    assert(asked and asked[1] == 0x80 and fill and fill[1] == want, "Retry is filled with Theme.primaryFill's color")
    package.loaded.kobo_theme = nil
    pass("the primary fill uses Theme.primaryFill when Fern's theme is loaded")
end

do -- R82: a Fern nickname (btnames.lua, by address) names the device everywhere in the picker
    local saved = {}
    G_reader_settings = {
        readSetting = function(_, key) return saved[key] end,
        saveSetting = function(_, key, value) saved[key] = value end,
        delSetting = function(_, key) saved[key] = nil end,
    }
    saved.bluetooth_nicknames = { ["AA:00:00:00:00:02"] = "Desk speaker" }
    local list = devices(2)
    local p, d, log = make(list)
    assert(partWith(d, "Desk speaker") and not partWith(d, "Headphones 02"), "the list row shows the nickname")
    assert(partWith(d, "Headphones 01"), "a device without a nickname keeps its own name")
    local texts = {}
    for _, item in ipairs(p:itemTable()) do texts[#texts + 1] = item.text end
    -- Sorted by the shown name: the nickname "Desk speaker" now comes first.
    assert(texts[1] == "Desk speaker" and texts[2] == "Headphones 01", "the picker's item table: " .. table.concat(texts, ", "))
    p:select(list[2])
    assert(p.state == "connecting" and partWith(d, "Desk speaker"), "the connecting step names the nickname")
    log.connects[1].report(false, "again", "pairing")
    assert(p.state == "failed" and partWith(d, "Fern couldn’t pair with Desk speaker."), "the failure names the nickname")
    assert(log.connects[1].dev.name == "Headphones 02", "the connect keeps the device's own name")
    G_reader_settings = nil
    pass("a Fern nickname names the device in the list, the connecting step and the failure")
end

do -- external teardown still invalidates the picker
    local p, d, log = make(devices(2))
    d:onCloseWidget()
    assert(p.state == "closed" and log.closes[1] == "closed")
    pass("widget teardown closes the picker and drops its sentence")
end

print(("Headphone dialog: %d checks passed (stub widgets; pixels need the VM render)."):format(passed))
