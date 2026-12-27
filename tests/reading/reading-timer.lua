-- run-host:
-- covers: patches/koreader-v2026.07.1-reading-timer.patch
-- scans: patches/koreader-v2026.07.1-*.patch
-- tier: everyday
-- Reading timer on KOReader's task queue. The displays record their text.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock" }
local UI, eq = k.ui.manager, T.eq
local path = "plugins/readtimer.koplugin/main.lua"
local built = T.use("build")("koreader", { path })
local function noop() end
local widget = { new = function(_, fields) return fields end }
for _, name in ipairs{ "checkbutton", "confirmbox", "datetimewidget", "infomessage", "notification" } do
    T.module("ui/widget/" .. name, widget)
end
T.module("dispatcher", { registerAction = noop })
local Timer = dofile(built .. "/" .. path)
local shown, header, footer, expired
function UI:show(box) shown = box end
function UI:close() shown = nil end
function UI:broadcastEvent(event)
    if event.handler == "onUpdateHeader" then header = header + 1 end
    if event.handler == "onRefreshAdditionalContent" then footer = footer + 1 end
    if event.handler == "onReadTimerExpired" then expired = expired + 1 end
end
local function reset(h, f)
    k.ui.reset()
    header, footer, expired = 0, 0, 0
    k.settings.readtimer = { show_value_in_header = h, show_value_in_footer = f, show_on_expiry = "nothing" }
    Timer.restore_scheduled_time, Timer.restore_last_interval_time = nil, nil
end
local function open(home)
    local ui = { registerPostInitCallback = noop, menu = { registerToMainMenu = noop },
        bookinfo = { expandString = noop } }
    if not home then
        ui.crelistener = { addAdditionalHeaderContent = noop, removeAdditionalHeaderContent = noop }
        ui.view = { footer = { settings = {}, addAdditionalFooterContent = noop, removeAdditionalFooterContent = noop } }
    end
    return Timer:new{ ui = ui }
end
local function tasks() return #UI._task_queue end
local function toggle(timer, which)
    local boxes = {}
    timer:addCheckboxes({ addWidget = function(_, box) boxes[#boxes + 1] = box end })
    boxes[which].callback()
end
for _, flags in ipairs{ { true, false }, { false, true }, { true, true } } do
    local h, f = unpack(flags)
    reset(h, f)
    for _ = 1, 5 do open():onCloseWidget() end
    local before = header + footer
    k.ui.advance(3600)
    eq(header + footer - before, 0, "no broadcasts from five closed books")
    eq(tasks(), 0, "nothing left on Home")
    reset(h, f)
    local timer = open()
    timer:rescheduleIn(3665)
    local deadline = timer.time
    eq(tasks(), 2, "one display task and the alarm")
    header, footer = 0, 0
    k.ui.advance(3600)
    eq(header, h and 60 or 0, "header updates in one hour")
    eq(footer, f and 60 or 0, "footer updates in one hour")
    eq(timer.additional_header_content_func(), timer.timer_symbol .. "00:02", "remaining header text")
    eq(timer.additional_footer_content_func(), "T: 00:02", "remaining footer text")
    timer:onCloseWidget()
    eq(tasks(), 0, "handing off cancels both tasks")
    local home = open(true)
    eq(home.time, deadline, "same alarm on Home")
    eq(tasks(), 1, "Home needs only the alarm")
    k.ui.advance(4)
    home:onCloseWidget()
    timer = open()
    eq(timer.time, deadline, "same alarm in a book")
    eq(tasks(), 2, "restoring displays starts only one task")
    k.clock = k.clock + 2000000
    timer:onResume()
    eq(timer.time, deadline, "wake preserves deadline")
    k.ui.advance(58.5)
    eq(expired, 0, "no early alarm")
    header, footer = 0, 0
    k.ui.advance(0.5)
    eq(expired, 1, "expires once")
    eq(header, h and 1 or 0, "clear header once")
    eq(footer, f and 1 or 0, "clear footer once")
    eq(timer.additional_header_content_func(), nil, "no text after expiry")
    eq(tasks(), 0, "expiry stops updates")
end
reset(true, true)
local timer = open()
timer:rescheduleIn(125)
local deadline = timer.time
toggle(timer, 1)
eq(tasks(), 2, "one display remains")
toggle(timer, 2)
eq(tasks(), 1, "both disabled, alarm remains")
toggle(timer, 1)
toggle(timer, 2)
eq(tasks(), 2, "both enabled together")
eq(timer.time, deadline, "display changes leave the alarm alone")
local other = open()
other:rescheduleIn(90)
header, footer = 0, 0
other:onStopTimer({ updateItems = noop })
eq(header + footer, 2, "Stop clears both displays once")
eq(tasks(), 2, "Stop leaves the other instance alone")
timer.settings.auto_reschedule_interval, timer.last_interval_time = true, 65
k.ui.advance(124)
header, footer = 0, 0
k.ui.advance(1)
eq(header + footer, 2, "Auto-reschedule replaces both readings without an extra clear")
eq(expired, 1, "Auto-reschedule fires once")
eq(timer.time, deadline + 65000000, "next deadline")
eq(tasks(), 2, "one display task after Auto-reschedule")
timer.settings.auto_reschedule_interval, timer.settings.show_on_expiry = nil, nil
k.ui.advance(65)
eq(tasks(), 0, "no task waiting for Repeat")
shown.ok_callback()
eq(timer.time, deadline + 130000000, "Repeat deadline")
eq(tasks(), 2, "one display task after Repeat")
k.clock = k.clock + 70000000
timer:onResume()
k.ui.tick()
eq(expired, 3, "expiry during sleep fires once on wake")
eq(tasks(), 0, "no task after expiry on wake")
reset(true, true)
timer = open()
timer.settings.auto_reschedule_interval, timer.last_interval_time = true, 65
timer:rescheduleIn(65)
k.clock = k.clock + 70000000
timer:onResume()
k.ui.tick()
eq(expired, 1, "Auto-reschedule on wake keeps stock expiry")
eq(tasks(), 0, "stock cancels the restart on wake")
eq(timer.additional_footer_content_func(), nil, "no stale timer after wake")
T.finish()
