-- run-host:
-- covers: forks/audiobook.koplugin/btnames.lua forks/audiobook.koplugin/headphonedialog.lua
-- covers: forks/audiobook.koplugin/headphonepicker.lua
-- tier: read-along
-- The Choose a device window itself: what a tap hits, how large the targets are, paging, where it stands on the
-- screen, what it refreshes and what it says. Text and icons are sized boxes, so nothing here speaks for the pixels.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader{ color = false, scale = function(n) return n end }
local D = T.use("dialogs")
D.real()
local make, tap, partWith = D.make, D.tap, D.part

local W, H = 1264, 1680 -- the screen, which some cases turn or change
k.screen.getWidth = function() return W end
k.screen.getHeight = function() return H end
-- What a refresh asked for, and what each close asked for.
local dirty, closes = {}, {}
local setDirty, close = k.ui.manager.setDirty, k.ui.manager.close
function k.ui.manager:setDirty(widget, refresh, ...)
    if type(refresh) == "function" then
        local mode, region = refresh()
        dirty[#dirty + 1] = { widget = widget, mode = mode, region = region }
    end
    return setDirty(self, widget, refresh, ...)
end
function k.ui.manager:close(widget, mode, region)
    closes[#closes + 1] = { mode = mode, region = region }
    return close(self, widget)
end
local u = function(n) return math.floor(n * math.min(W, H) / 560 + 0.5) end
local touch = math.floor(44 * math.min(W, H) / 568 + 0.5)

local function devices(n)
    local list = {}
    for i = 1, n do
        list[i] = { name = ("Headphones %02d"):format(i), address = ("AA:00:00:00:00:%02d"):format(i), paired = i <= 2 }
    end
    return list
end

do -- hit-testing in the list
    local list = devices(2)
    local p, d, log = make(list)
    local row = partWith(d, "Headphones 02")
    check(row, "second row drawn")
    check(tap(d, d.pad + 5, row.y + 2), "the row takes the tap")
    check(#log.connects == 1 and log.connects[1].dev == list[2], "row tap starts that exact device")
    eq(p.state, "connecting", "connecting")

    p, d, log = make(devices(2))
    local before = #log.connects
    eq(tap(d, -50, -50), true, "outside taps are absorbed")
    eq(tap(d, d.width + 40, 10), true, "beside the dialog too")
    check(#log.connects == before and p.state == "choose", "nothing happens")

    p, d, log = make(devices(2))
    local x_icon = assert(partWith(d, "/ink/x.svg"), "× drawn in ink")
    check(tap(d, x_icon.x + 3, x_icon.y + 3), "the × takes the tap")
    check(p.state == "closed" and log.closes[1] == "cancel", "it closes as a cancel")
end

do -- a touch marks nothing, also with an older set of patches that still has a press module beside the theme
    local dir = T.folder()
    for name, body in pairs({ KoboTheme = "return { resolved = function() return {} end }\n",
        KoboPressFeedback = "_G.__picker_press = true\nreturn { attach = function() end, paint = function() end, "
            .. "isDown = function() return false end }\n" }) do
        local f = assert(io.open(dir .. "/" .. name .. ".lua", "w"))
        f:write(body)
        f:close()
    end
    package.loaded.kobo_theme = dofile(dir .. "/KoboTheme.lua")
    D.real() -- a fresh copy
    make(devices(2))
    check(_G.__picker_press == nil, "no press module is loaded")
    package.loaded.kobo_theme = nil
    D.real()
end

do -- Scan and footer buttons: ≥44 px (568 scale) tap areas without changing what is drawn
    local p, d, log = make(devices(2))
    local shape
    for _, s in ipairs(d.shapes) do if s.kind == "button" then shape = s end end
    check(shape and shape.h == u(40), "Scan still draws 40 design px")
    local scan_target = d.targets[#d.targets]
    check(scan_target.h >= touch, "Scan tap area " .. scan_target.h .. " < " .. touch)
    check(tap(d, shape.x + 10, shape.y - 1), "just above the drawn Scan button still hits")
    check(#log.scans == 1 and p.state == "scanning", "the search starts")
    check(partWith(d, "Searching for devices") and partWith(d, "Searching…"), "the heading and the button say so")
    for _, t in ipairs(d.targets) do check(t.h >= touch, "every target ≥ 44") end
    local back
    for _, s in ipairs(d.shapes) do if s.kind == "button" then back = s end end
    eq(back.h, u(47), "footer buttons are drawn about 9.5 mm tall")
    check(tap(d, back.x + 10, back.y + back.h - 1), "the bottom of the drawn Back button hits")
    eq(p.state, "choose", "Back returns to the list")
end

do -- failed and power footers, lead spacing, plain clock
    local list = devices(2)
    local p, d, log = make(list)
    p:select(list[1])
    check(partWith(d, "clock-plain.svg"), "connecting uses the plain clock")
    check(not partWith(d, "/clock.svg"), "not the clock with a hand of its own")
    log.connects[1].report(false, "Stereo audio unavailable.")
    eq(p.state, "failed", "failed")
    local lead = assert(partWith(d, "couldn’t confirm"))
    local lead_bottom = lead.y + lead.widget:getSize().h
    local next_top = math.huge
    for _, part in ipairs(d.parts) do if part.y > lead.y and part.y < next_top then next_top = part.y end end
    check(next_top - lead_bottom >= u(12), "lead keeps a 12 px gap below")
    eq(lead.widget.line_height, 0.45, "lead leading ≈ 1.45")
    eq(d.pad, u(23), "side inset 23")
    local retry = assert(partWith(d, "Retry"))
    check(tap(d, retry.x, retry.y), "Retry takes the tap")
    check(p.state == "connecting" and #log.connects == 2, "the same pair again")
    log.connects[2].report(false, "again")
    local other = assert(partWith(d, "Choose another device"))
    check(tap(d, other.x, other.y), "Choose another device takes the tap")
    eq(p.state, "choose", "the list again")

    -- A refused pairing has its own heading and lead; the audio wording stays away.
    p, d, log = make(list)
    p:select(list[1])
    log.connects[1].report(false, "Put the device in pairing mode, then tap Retry.", "pairing")
    eq(p.state, "failed", "failed")
    check(partWith(d, "Pairing didn’t finish"), "pairing failure has its own heading")
    check(partWith(d, "couldn’t pair with Headphones 01"), "pairing failure has its own lead")
    check(partWith(d, "What to try") and partWith(d, "pairing mode"), "the instruction is shown once, as what to try")
    check(not partWith(d, "Stereo audio") and not partWith(d, "stereo audio") and not partWith(d, "What happened"),
        "a pairing failure must not be worded as an audio failure")
    local headings = 0
    for _, part in ipairs(d.parts) do
        if part.widget.text and part.widget.text:find("Pairing didn’t finish", 1, true) then headings = headings + 1 end
    end
    eq(headings, 1, "the heading is not repeated in the body")
    local retry_button
    for _, part in ipairs(d.parts) do if part.widget.text == "Retry" then retry_button = part end end
    check(retry_button and partWith(d, "Choose another device"), "pairing failure keeps both actions")
    -- Retry that then fails on audio goes back to the audio wording.
    check(tap(d, retry_button.x, retry_button.y) and #log.connects == 2, "Retry takes the tap and connects again")
    log.connects[2].report(false, "Stereo audio unavailable.")
    check(partWith(d, "Stereo audio unavailable") and partWith(d, "couldn’t confirm") and partWith(d, "What happened"),
        "the audio wording is back")
    check(not partWith(d, "Pairing didn’t finish"), "the pairing wording clears with the next attempt")

    p, d = make(list)
    p:select(list[1])
    log = nil
    p.state = "pairing"
    d:update()
    check(partWith(d, "Pairing…") and partWith(d, "Cancel"), "pairing can be stopped")
    eq(#d.targets, 2, "Cancel and × both stop the attempt")
end

do -- paging: every device is reachable, order kept, one dialog
    local list = devices(14)
    local p, d, log = make(list)
    check(d.pages > 1, "14 devices need paging on a 1680 px screen")
    check(d.dimen.y >= 0 and d.dimen.y + d.dimen.h <= H, "dialog stays on screen")
    local seen = {}
    -- The panel's pager (← N / M →): both arrows always, paging wraps at the ends.
    local back = assert(partWith(d, "/back.svg"), "← on page 1")
    check(partWith(d, "1 / "), "the count is drawn")
    check(tap(d, back.x + 2, back.y + 2) and d.page == d.pages, "← on page 1 wraps to the last page")
    local fwd = assert(partWith(d, "/skip.svg"))
    check(tap(d, fwd.x + 2, fwd.y + 2) and d.page == 1, "→ on the last page wraps to page 1")
    -- Each arrow's target runs from its row end to the count: never smaller
    -- than the old thirds-wide Previous / Next targets.
    local third = math.floor(d.inner_w / 3)
    local function targetAt(x, y)
        for _, t in ipairs(d.targets) do
            if x >= t.x and x < t.x + t.w and y >= t.y and y < t.y + t.h then return t end
        end
    end
    local bt, ft = assert(targetAt(back.x + 2, back.y + 2)), assert(targetAt(fwd.x + 2, fwd.y + 2))
    check(bt.w >= third and ft.w >= third, "pager targets at least a third of the row wide")
    check(bt.x == d.pad and ft.x + ft.w == d.pad + d.inner_w, "pager targets reach the row ends")
    check(tap(d, d.pad + 2, back.y + 2) and d.page == d.pages, "the row's left end pages back")
    check(tap(d, d.pad + d.inner_w - 2, back.y + 2) and d.page == 1, "the row's right end pages forward")
    -- The count is not a target: a tap on "N / M" does not page.
    local count = assert(partWith(d, " / " .. d.pages))
    local cw = count.widget:getSize().w
    check(bt.x + bt.w <= count.x and ft.x >= count.x + cw, "the targets stop at the count")
    check(not targetAt(count.x + math.floor(cw / 2), back.y + 2), "no target on the count")
    tap(d, count.x + math.floor(cw / 2), back.y + 2)
    eq(d.page, 1, "a tap on the count does not page")
    for page = 1, d.pages do
        eq(d.page, page, "page " .. page .. " is shown")
        for _, dev in ipairs(d.visible_rows) do seen[#seen + 1] = dev.address end
        if page < d.pages then
            local nxt = assert(partWith(d, "/skip.svg"))
            local before = #dirty
            check(tap(d, nxt.x + 2, nxt.y + 2), "→ takes the tap")
            check(#dirty == before + 1 and dirty[#dirty].mode == "ui", "page change: one ui refresh")
        end
    end
    eq(#seen, #list, "every device is reached")
    check(partWith(d, "/skip.svg") and partWith(d, "/back.svg"), "last page: both arrows, as on the panel")
    for i, address in ipairs(seen) do eq(address, p.devices[i].address, "order kept across pages") end
    -- A row on the last page selects the device shown there.
    local last = d.visible_rows[#d.visible_rows]
    local part = assert(partWith(d, last.name))
    check(tap(d, d.pad + 5, part.y + 2), "the row takes the tap")
    eq(log.connects[1].dev, last, "the device shown there is connected")

    p, d, log = make(list)
    local nxt = assert(partWith(d, "/skip.svg"))
    tap(d, nxt.x + 2, nxt.y + 2)
    eq(d.page, 2, "the second page")
    p:scan()
    log.scans[1](true)
    eq(d.page, 1, "a refreshed list starts at page 1")
    local _, small = make(devices(3))
    check(small.pages == 1 and not partWith(small, "/skip.svg"), "no pager when everything fits")
end

do -- several pages: the dialog keeps one height, so Next never lands on Scan
    for _, dims in ipairs({ { 1264, 1680 }, { 1680, 1264 } }) do
        local saved_w, saved_h = W, H
        W, H = dims[1], dims[2]
        local _, probe = make(devices(40))
        local n = probe.per_page * 2 + 1   -- the last page holds a single row
        local p, d = make(devices(n))
        eq(d.pages, 3, "three pages")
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
            check(tap(d, nxt.x + 2, nxt.y + 2), "→ takes the tap")
            local now = snapshot()
            for k, v in pairs(first) do
                eq(now[k], v, ("%dx%d page %d: %s moved %d → %d"):format(W, H, d.page, k, v, now[k]))
            end
            check(dirty[#dirty].widget == d and #dirty == before + 1, "a same-size page refreshes only the dialog")
        end
        eq(#d.visible_rows, 1, "one row on the last page")
        -- A second tap where → was stays on the pager (it wraps), never on Scan.
        local scans = #p.devices
        check(tap(d, next_x + 2, next_y + 2) and d.page == 1 and p.state == "choose" and #p.devices == scans,
            "the tap wraps to the first page and starts no search")
        W, H = saved_w, saved_h
    end
end

do -- a long failure reason is cut so the footer stays on screen in landscape
    for _, dims in ipairs({ { 1680, 1264 }, { 1448, 1072 }, { 1264, 1680 } }) do
        local saved_w, saved_h = W, H
        W, H = dims[1], dims[2]
        local list = devices(2)
        local p, d, log = make(list)
        p:select(list[1])
        log.connects[1].report(false, ("The headset refused the audio profile. "):rep(80))
        eq(p.state, "failed", "failed")
        local retry = assert(partWith(d, "Retry"))
        local bottom = H - math.max(u(8), math.floor(H * 0.06))
        check(d.dimen.y + d.dimen.h <= bottom,
            ("%dx%d: dialog bottom %d past %d"):format(W, H, d.dimen.y + d.dimen.h, bottom))
        check(d.dimen.y + retry.y < H, "Retry stays on screen")
        local x, y = retry.x + 2, retry.y + 2
        check(tap(d, x, y) and #log.connects == 2, "Retry still answers")
        W, H = saved_w, saved_h
    end
end

do -- the dialog stays below the reader's status bar in both orientations
    local saved_w, saved_h = W, H
    for _, dims in ipairs({ { 1264, 1680 }, { 1680, 1264 }, { 1072, 1448 }, { 1448, 1072 } }) do
        W, H = dims[1], dims[2]
        local bar = math.floor(43 * math.min(W, H) / 420 + 0.5)
        for _, n in ipairs({ 1, 3, 6, 14, 30 }) do
            local _, d = make(devices(n))
            check(d.dimen.y >= bar, ("%dx%d, %d devices: top %d under the %d px bar"):format(W, H, n, d.dimen.y, bar))
            check(d.dimen.y + d.dimen.h <= H, ("%dx%d, %d devices: dialog leaves the screen"):format(W, H, n))
            check(#d.visible_rows >= 1, "at least one row is shown")
        end
    end
    -- The reader chrome's own bar height wins when it is loaded.
    W, H = 1680, 1264
    package.loaded.kobo_reader_chrome = { StatusBar = { height = function() return 300 end } }
    local _, d = make(devices(14))
    check(d.dimen.y >= 300 and d.dimen.y + d.dimen.h <= H and d.pages > 1, "the bar the reader draws sets the top")
    package.loaded.kobo_reader_chrome = nil
    W, H = saved_w, saved_h
end

do -- refresh regions: ui only, union when shrinking, close region, no timers
    dirty, closes = {}, {}
    k.ui.reset()
    local list = devices(3)
    local p, d, log = make(list)
    local old = d.dimen:copy()
    p:select(list[1]) -- choose → connecting shrinks
    local e = dirty[#dirty]
    check(e.widget == "all" and e.mode == "ui", "shrink repaints the page below in ui mode")
    local union = old:combine(d.dimen)
    check(e.region.x == union.x and e.region.y == union.y and e.region.w == union.w and e.region.h == union.h,
        "the region covers the dialog before and after")
    old = d.dimen:copy()
    log.connects[1].report(false, "A long failure reason that wraps across more than one line of the dialog body text.")
    e = dirty[#dirty]
    check(d.dimen.h > old.h and e.widget == d and e.mode == "ui", "growth refreshes the dialog region")
    check(e.region.y == d.dimen.y and e.region.h == d.dimen.h, "the region is the dialog")
    p:cancel()
    check(closes[#closes].mode == "ui" and closes[#closes].region == d.dimen, "close refreshes its own region")
    -- Over the reading page the close flashes its own region, as the reader sheets do.
    package.loaded["apps/reader/readerui"] = { instance = {} }
    local _, over = make(devices(2))
    over:dismiss()
    check(closes[#closes].mode == "flashui" and closes[#closes].region == over.dimen, "over the book: flashui")
    -- A self-close (connected) hands over to playback: ui, no flash.
    local _, auto = make(devices(2))
    auto.picker.close_reason = "connected"
    auto:dismiss()
    eq(closes[#closes].mode, "ui", "a self-close over the book stays ui")
    -- A picker closed with no reason reports and stores a cancel.
    local _, bare = make(devices(2))
    bare.picker:close()
    eq(bare.picker.close_reason, "cancel", "close(nil) stores cancel")
    -- With Fern's popups loaded, their over-reader rule decides.
    local asked = 0
    package.loaded.kobo_popup_rules = { overReader = function() asked = asked + 1; return false end }
    local _, fern = make(devices(2))
    fern:dismiss()
    check(asked == 1 and closes[#closes].mode == "ui", "the popups' rule decides when Fern is loaded")
    package.loaded.kobo_popup_rules = nil
    -- Over the panel, the panel repaints itself: ui.
    package.loaded["apps/reader/readerui"] = { instance = { _kobo_panel = {} } }
    local _, on_panel = make(devices(2))
    on_panel:dismiss()
    eq(closes[#closes].mode, "ui", "over the panel: ui")
    package.loaded["apps/reader/readerui"] = nil
    for _, x in ipairs(dirty) do eq(x.mode, "ui", "only ui refreshes") end
    eq(#k.ui.manager._task_queue, 0, "the dialog schedules no timers")
end

do -- the serif heading asks for the bundled Bold file, with fallbacks
    -- Which face KOReader really draws with is checked against the stock font
    -- module in tests/kobo-headphone-font.lua; this covers the request order.
    local Font = require("ui/font")
    local real = Font.getFace
    local function heading()
        local _, d = make(devices(1))
        local w = assert(partWith(d, "Choose a device")).widget
        return w.face.orig_font, w.bold
    end
    local name, bold = heading()
    check(name == "noto/NotoSerif-Bold.ttf" and bold == false,
        "heading asks for the Bold file itself, without a bold flag: " .. tostring(name) .. " " .. tostring(bold))
    Font.getFace = function(self, name, size)
        if name:find("/", 1, true) then return nil end
        return real(self, name, size)
    end
    name, bold = heading()
    check(name == "NotoSerif-Regular.ttf" and bold == true, "falls back to the bare name KOReader promotes to bold")
    Font.getFace = function(self, name, size)
        if name:find("Serif", 1, true) then return nil end
        return real(self, name, size)
    end
    name, bold = heading()
    check(name == "cfont" and bold == true, "falls back to the UI font, bold")
    Font.getFace = real
end

do -- the frame at the sheets' weight, painted inside; nothing below the rule moves
    local sheet = function(n) return math.max(1, math.floor(n * math.min(W, H) / 500 + 0.5)) end
    local _, d = make(devices(2))
    check(d.border == math.max(sheet(1.5), u(1.5)) and d.border == 4, "outline 4 px at 1264 px, as the sheets'")
    local rule = d.shapes[1]
    check(rule.kind == "rule" and rule.h == math.max(sheet(1), u(1)) and rule.h == 3, "header rule 3 px, as the sheets'")
    check(rule.x == d.border and rule.w == d.width - 2 * d.border, "the rule runs full width inside the outline")
    -- The rule grows upward into the gap: its bottom edge stays where the 2 px rule ended.
    local lead = assert(partWith(d, "Select a device"))
    eq(rule.y + rule.h + u(12), lead.y, "the lead keeps its place under the rule")
end

do -- the power lead keeps the baseline voice of the other leads
    local p, d = make(devices(2))
    p.state = "power"
    d:update()
    check(partWith(d, "Fern couldn’t turn on Bluetooth. Check Bluetooth in Kobo Home."), "baseline power lead")
end

do -- the primary fill comes from the theme's one rule when Fern loaded it
    local asked
    package.loaded.kobo_theme = { resolved = function() return { accent = { 0x80, 0xA0, 0x90 } } end,
        primaryFill = function(accent) asked = accent; return { 0x10, 0x20, 0x30 } end }
    local list = devices(2)
    local p, d, log = make(list)
    p:select(list[1])
    log.connects[1].report(false, "again")
    eq(p.state, "failed", "failed")
    local fill
    for _, s in ipairs(d.shapes) do if s.kind == "button" and s.fill == s.line then fill = s.fill end end
    local want = math.floor(0.299 * 0x10 + 0.587 * 0x20 + 0.114 * 0x30 + 0.5)
    check(asked and asked[1] == 0x80 and fill and fill.a == want, "Retry is filled with Theme.primaryFill's color")
    package.loaded.kobo_theme = nil
end

do -- a Fern nickname (btnames.lua, by address) names the device everywhere in the picker
    G_reader_settings:saveSetting("bluetooth_nicknames", { ["AA:00:00:00:00:02"] = "Desk speaker" })
    local list = devices(2)
    local p, d, log = make(list)
    check(partWith(d, "Desk speaker") and not partWith(d, "Headphones 02"), "the list row shows the nickname")
    check(partWith(d, "Headphones 01"), "a device without a nickname keeps its own name")
    local texts = {}
    for _, item in ipairs(p:itemTable()) do texts[#texts + 1] = item.text end
    -- Sorted by the shown name: the nickname "Desk speaker" now comes first.
    check(texts[1] == "Desk speaker" and texts[2] == "Headphones 01",
        "the picker's item table: " .. table.concat(texts, ", "))
    p:select(list[2])
    check(p.state == "connecting" and partWith(d, "Desk speaker"), "the connecting step names the nickname")
    log.connects[1].report(false, "again", "pairing")
    check(p.state == "failed" and partWith(d, "Fern couldn’t pair with Desk speaker."), "the failure names the nickname")
    eq(log.connects[1].dev.name, "Headphones 02", "the connect keeps the device's own name")
    G_reader_settings:delSetting("bluetooth_nicknames")
end

do -- without KOReader's settings, or with ones that cannot be saved, a device keeps its own name
    local names, settings = dofile(T.plugin() .. "/btnames.lua"), G_reader_settings
    for _, store in ipairs({ false, { readSetting = function() return { ["AA:00:00:00:00:02"] = "Desk speaker" } end } }) do
        rawset(_G, "G_reader_settings", store or nil)
        eq(names.display("AA:00:00:00:00:02", "Headphones 02"), "Headphones 02", "its own name")
        eq(names.set("AA:00:00:00:00:02", "Desk speaker"), nil, "a new name is not taken")
    end
    rawset(_G, "G_reader_settings", settings)
end

do -- external teardown still invalidates the picker
    local p, d, log = make(devices(2))
    d:onCloseWidget()
    check(p.state == "closed" and log.closes[1] == "closed", "the picker closes with its window")
end

T.finish()
