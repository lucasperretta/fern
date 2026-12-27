-- run-host:
-- covers: patches/FernWindow.lua patches/FernNumber.lua
-- tier: everyday
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true }
local widgets = T.use("widgets")
local check, eq, ui = T.check, T.eq, k.ui.manager
local Theme = T.patch("KoboTheme")
-- The ARM scene exercises the actual glyph masks.
Theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
local W, N = T.patch("FernWindow"), T.patch("FernNumber")
local yes, no = 0, 0
local function cancel() no = no + 1 end
local function accept() yes = yes + 1 end
local function ask(enabled)
    return W.question{ title = "Delete file permanently?", consequence = "Tide Tables.pdf",
        primary = W.primary("Delete", accept, enabled), cancel = cancel }
end
local q = ask(true)
eq(#q.controls, 2)
eq(q.dimen.w, 1072)
q:onNext()
q:onActivate()
eq(no, 1)
q:activate("primary")
eq(yes, 0)
q = ask(false)
q:activate("primary")
eq(yes, 0)
q:onBack()
eq(no, 2)
q = ask(true)
q:activate("primary")
q:activate("primary")
eq(yes, 1)
eq(no, 2)
q = ask(true)
q:onGesture{ ges = "tap", pos = { x = 0, y = 0 } }
eq(no, 3)
do
    local calls = 0
    local function discard()
        return W.question{ title = "Keep changes?", primary = W.primary("Save", accept),
            cancel = {label="Discard", run=function() calls = calls+1 end} }
    end
    discard():onBack()
    discard():onPageForward()
    discard():onGesture{ ges = "tap", pos = { x = 0, y = 0 } }
    eq(calls, 0)
    discard():activate("cancel")
    eq(calls, 1)
end
local note = W.notice{ text = "Page pinned", timeout = 1 }
k.ui.advance(1.1)
check(note.closed)
local old = W.notice{ text = "Working…", cancel = cancel, timeout = 2 }
old:close()
k.ui.advance(3)
eq(no, 3)
local c = W.colors()
Theme.set("palette", "rose")
check(W.colors().accent[1] ~= c.accent[1])
local value, writes = 0.25, 0
local spec = { label = "Spacing", get = function() return value end,
    set = function(n) value, writes = n, writes + 1 end, min = 0, max = 1, step = 0.1, default = 0.25 }
local row = N.row(spec)
row:activate("plus")
eq(value, 0.35)
eq(writes, 1)
row:activate("plus", true)
eq(value, 0.35)
value = 0.95
row:refresh()
row:activate("plus")
eq(value, 1)
row:activate("plus")
eq(writes, 2)
value = 0.05
row:refresh()
row:activate("minus")
eq(value, 0)
local edit = N.edit(spec)
edit:activate("9")
edit:activate("primary")
check(not edit.closed)
eq(writes, 3)
edit:activate("reset")
edit:onBack()
eq(writes, 3)
edit = N.edit(spec)
edit:activate("reset")
edit:activate("primary")
edit:activate("primary")
eq(value, 0.25)
eq(writes, 4)
edit = N.edit(spec)
check(not edit:control("reset"))
edit:activate("0")
edit:activate(".")
edit:activate("7")
edit:activate("primary")
eq(value, 0.7)
eq(writes, 5)
edit = N.edit(spec)
edit:activate("1")
value = 0.8 -- a newer native change wins
edit:activate("primary")
eq(writes, 5)
edit:close()
spec.enabled = false
row:activate("minus")
eq(writes, 5)
spec.enabled, spec.values, value = true, { 0, 0.5, 1 }, 0.5
row:refresh()
row:activate("minus")
eq(value, 0)
edit = N.edit(spec)
edit:activate("0")
edit:activate(".")
edit:activate("2")
edit:activate("primary")
eq(writes, 6)
edit:close()
local pair = { 2, 4 }
local both = { label = "Margins", get = function() return pair end,
    set = function(v) pair = v; writes = writes + 1 end,
    fields = { { label = "Left", min = 1, max = 5 }, { label = "Right", min = 1, max = 5 } } }
local r = N.row(both)
r:activate("plus2")
eq(pair[1], 2)
eq(pair[2], 5)
eq(writes, 7)
local p = N.edit(both)
p:activate("plus")
p:activate("value2")
local pad = k.ui.windows()[2]
pad:activate("4")
pad:activate("primary")
eq(writes, 7)
p:activate("primary")
eq(pair[1], 3)
eq(pair[2], 4)
eq(writes, 8)
r:free()
r:activate("minus")
eq(writes, 8)
eq(#k.ui.windows(), 0)

-- Gestures use the actual painted offsets. A hold on a decision never selects it.
local function press(widget, name, gesture)
    local c = assert(widget:control(name))
    return widget:onGesture{ ges = gesture or "tap",
        pos = { x = widget.dimen.x+c.x+c.w/2, y = widget.dimen.y+c.y+c.h/2 } }
end
q = ask(true)
press(q, "primary", "hold")
eq(yes, 1)
press(q, "primary")
eq(yes, 2)
local Key = require("device/key")
q = ask(true)
check(q:onKeyPress(Key:new("RPgFwd", {})))
check(q.closed)
eq(no, 4)
eq(yes, 2)
local message = W.notice{ title = "Notes", text = "Last line." }
eq(#message.controls, 1)
press(message, "close")
check(message.closed)
local cancelWait = W.notice{ text = "Connecting…", cancel = cancel }
eq(#cancelWait.controls, 1)
press(cancelWait, "cancel")
eq(no, 5)
local stale = W.notice{ text = "Working…", timeout = 1, cancel = cancel }
local timer = stale.expire
stale:close()
timer()
eq(no, 5)
local function noop() end
local multi = W.frame{ title = "Save changes?", body = "The draft has changed.",
    actions = { { label = "Cancel", cancel = true }, { label = "Discard", run = noop }, W.primary("Save", noop) } }
eq(#multi.controls, 3)
check(not multi:control("close"))
multi:free()
check(not pcall(W.frame, { title = "Save?", actions = { W.primary("A", noop), W.primary("B", noop) } }))

-- Editing a pair, then closing or superseding it, never commits either half.
p = N.edit(both)
press(p, "value")
pad = k.ui.windows()[2]
press(pad, "1")
press(pad, "primary")
press(p, "cancel")
eq(pair[1], 3)
eq(writes, 8)
local v = 12
local rate = { label = "Regular", min = -1, max = 200, minusOne = "Once a chapter",
    get = function() return v end, set = function(n) v = n end }
local rateRow = N.row(rate)
press(rateRow, "value")
local form = k.ui.windows()[1]
press(form, "special")
press(form, "primary")
eq(v, -1)
form = N.edit(rate)
press(form, "delete")
press(form, "clear")
form:activate("primary")
check(not form.closed)
press(form, "3")
k.screen:setRotationMode(1)
form:onSetDimensions()
eq(form.dimen.w, 1360)
check(form.dimen.h <= k.screen:getHeight())
press(form, "primary")
eq(v, 3)
press(rateRow, "value")
form = k.ui.windows()[1]
press(form, "4")
rateRow:free()
form:activate("primary")
eq(v, 3)
form:close()
eq(#k.ui.windows(), 0)

-- The stub sizes a text box but doesn't render its lines. The ARM scene
-- exercises real pagination, including the last line.
function widgets.TextBoxWidget:scrollLines(n) self.offset = n end
function widgets.TextBoxWidget:scrollDown() self:scrollLines(self:getVisLineCount()) end
local function pos(w, id)
    local b = assert(w:control(id))
    return (w.dimen.x+b.x)..","..(w.dimen.y+b.y)..","..b.w..","..b.h
end
local function fits(w)
    local b = w:control("primary")
    return w.dimen.y >= 0 and w.dimen.y+w.dimen.h <= k.screen:getHeight()
        and (not b or w.dimen.y+b.y+b.h <= k.screen:getHeight())
end
local function hasText(w, text)
    for _, item in ipairs(w.items) do
        if item.widget and item.widget.text == text then return item.widget end
    end
end
local function sample(n)
    local s = { label = "Value", min = 0, max = 100, step = 5, default = 50 }
    s.get = function() return n end
    s.set = function(nextValue) n = nextValue end
    return s
end
local function repair(i, run)
    local ok, err = pcall(run)
    check(ok, "repair "..i.." "..tostring(err))
    k.ui.reset()
end

repair(1, function()
    for _, mode in ipairs({0, 1}) do
        k.screen:setRotationMode(mode)
        local s = sample(50)
        local w = N.edit(s)
        local zero, save = pos(w, "0"), pos(w, "primary")
        for _, digit in ipairs({"1","0","0","0","delete","clear","reset"}) do
            press(w, digit)
            eq(pos(w, "0"), zero, "1 keypad must stay fixed")
            eq(pos(w, "primary"), save, "1 Set must stay fixed")
        end
        eq(s.get(), 50)
        w:close()
    end
end)
repair(2, function()
    local many = sample(50)
    many.values = {}
    for i = 1, 800 do many.values[i] = i end
    both.help = ("Help for both values. "):rep(120)
    for _, mode in ipairs({0, 1}) do
        k.screen:setRotationMode(mode)
        for _, s in ipairs({many, both}) do
            local w = N.edit(s)
            check(fits(w), "2 long editor footer")
            check(w:control("next") or w.scroll, "2 overflow is reachable")
            w:close()
        end
        local verbose = N.edit{ label = ("Margins "):rep(55), fields = {
            { label = ("Left margin "):rep(80), min = 1, max = 10 }, both.fields[2] },
            get = both.get, set = both.set }
        check(fits(verbose) and verbose.textViews, "2 long title and paired labels")
        verbose:close()
        local custom = W.frame{ title = "Details", body = widgets.class{}:new{
            dimen = require("ui/geometry"):new{ w = 960, h = 3800 } }, actions = {W.primary("Done", noop)} }
        check(fits(custom) and custom.scroll, "2 custom body scrolls inside the window")
        custom:free()
    end
    both.help = nil
end)
repair(3, function()
    local s = sample(101)
    local one = N.row(s)
    press(one, "minus")
    eq(s.get(), 101, "3 no invented step from invalid value")
    local old = writes
    local two = N.row(both)
    pair[2] = 2
    press(two, "minus")
    eq(writes, old, "3 reject stale pair")
    check(hasText(two, "2"), "3 repaint external change")
    pair[2] = 10
    two:refresh()
    press(two, "minus")
    eq(writes, old, "3 reject invalid sibling")
    pair[2] = 4
end)
repair(4, function()
    local s = sample(50)
    local held = 0
    s.hold = function() held = held+1 end
    press(N.row(s), "minus", "hold")
    eq(s.get(), 50, "4 hold never writes")
    eq(held, 1, "4 native help")
    s.hold = nil
    press(N.row(s), "plus", "hold")
    eq(s.get(), 50)
end)
repair(5, function()
    local s = sample(0)
    s.default = 0.12345678901234567
    local w = N.edit(s)
    press(w, "reset")
    press(w, "primary")
    check(s.get() == s.default, "5 exact reset")
end)
repair(6, function()
    for _, s in ipairs({sample(nil), { fields = both.fields, get = noop, set = noop }}) do
        local missing = N.row(s)
        check(not missing:control("plus").enabled, "6 missing")
        press(missing, "value")
        eq(#k.ui.windows(), 0)
    end
end)
repair(7, function()
    local host = require("ui/widget/container/inputcontainer"):new{}
    local s = sample(50)
    local child = N.row(s)
    host[1] = child
    ui:show(host)
    ui:forceRePaint()
    local last = #k.ui.refreshes
    press(child, "plus")
    check(ui._dirty[host], "7 containing window dirty")
    ui:forceRePaint()
    eq(s.get(), 55)
    check(hasText(child, "55"))
    check(#k.ui.refreshes > last, "7 refresh queued")
    local region = k.ui.refreshes[#k.ui.refreshes].region
    check(region and region.h == child.dimen.h and region.w == child.dimen.w, "7 only the row")
end)
repair(8, function()
    local help = W.notice{ title = "Notes", text = ("Example\n"):rep(145) }
    local key = Key:new("RPgFwd", {})
    help:onKeyPress(key)
    help:onKeyRepeat(key)
    help:onKeyRepeat(key)
    eq(help.page, 2, "8 one page per press")
end)
repair(9, function()
    local w = N.edit(both)
    press(w, "value")
    local inner = k.ui.windows()[2]
    ui:close(w)
    check(inner.closed and #k.ui.windows() == 0, "9 parent owns keypad")
    local owner = W.notice{ text = "Working", timeout = 1 }
    local child = W.notice{ parent = owner, text = "Waiting", timeout = 15 }
    local oldTimer = child.expire
    k.ui.advance(1.1)
    check(owner.closed and child.closed and not child.expire, "9 timeout closes owned child")
    eq(#k.ui.windows(), 0)
    for _, job in ipairs(ui._task_queue) do check(job.action ~= oldTimer, "9 no child timer") end
    local timed = W.notice{ text = "Saved", timeout = 10 }
    local expire = timed.expire
    ui:show(timed)
    check(expire == timed.expire, "9 only one timer")
    ui:broadcastEvent(require("ui/event"):new("Suspend"))
    check(timed.closed and not timed.expire and #k.ui.windows() == 0, "9 sleep dismisses timed notice")
    for _, job in ipairs(ui._task_queue) do check(job.action ~= expire, "9 no timer after close") end
end)
repair(10, function()
    k.screen:setRotationMode(0)
    local s = sample(50)
    local w = N.edit(s)
    press(w, "4")
    k.screen:setRotationMode(1)
    w:paintTo(k.screen.bb, 0, 0)
    eq(w.dimen.w, 1360, "10 paint after rotation")
    press(w, "primary")
    eq(s.get(), 4)
end)
repair(11, function()
    local loader = assert(loadfile(T.repo.."/patches/FernNumber.lua"))
    for _, attempt in ipairs({function() error("missing") end, function() return {} end}) do
        setfenv(loader, setmetatable({ package = { loaded = {} }, dofile = attempt }, { __index = _G }))
        local ok, module = pcall(loader)
        check(ok and not module, "11 safe fallback")
    end
end)
repair(12, function()
    local help = W.notice{ title = "Notes", text = "Groups and lists\n"..("Example\n"):rep(120),
        headings = {"Groups and lists"} }
    local prev, nextButton = help:control("prev"), help:control("next")
    check(nextButton.x-prev.x < 300, "12 centered pager")
    local heading = hasText(help, "Groups and lists")
    check(heading and tostring(heading.fgcolor) == tostring(help:color("accent")), "12 accented heading")
    local arrow = hasText(help, "←")
    check(arrow and tostring(arrow.fgcolor) == tostring(help:color("disabled")), "12 dimmed arrow")
end)
repair(13, function()
    local s = sample(5)
    local small = N.row(s)
    eq(hasText(small, "Value").face.orig_font, "tfont", "13 row label")
    local line
    for _, item in ipairs(small.items) do if item.h == 2 then line = item.w end end
    check(line < 45, "13 underline follows the number")
    local colors = W.colors()
    check(colors.warning and Theme.luma(colors.warning) > Theme.luma(colors.tint), "13 pale error")
    check(colors.outline and Theme.luma(colors.outline) < Theme.luma(colors.step), "13 dark edge")
    local q = W.question{ title = "Continue?", kind = "status", primary = W.primary("OK", noop) }
    local t = q:control("cancel")
    local edge
    for _, item in ipairs(q.items) do
        if item.x == t.x and item.y == t.y and item.line then edge = item.color end
    end
    eq(tostring(edge), tostring(q:color("outline")))
    q:close()
    local num = N.edit(s)
    for i = 1, 3 do num:activate("9") end
    local warning = hasText(num, "This value should be 100 or less.")
    check(warning and tostring(warning.bgcolor) == tostring(num:color("warning")))
    num:close()
end)
T.finish()
