-- run-host:
-- covers: tests/support/stock-plugin.lua
-- covers: patches/2-fern-setting-windows.lua patches/FernWindow.lua patches/KoboTheme.lua
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true }
local widgets = T.use("widgets")
local ui = k.ui.manager
T.patch("KoboTheme").tintedIcon = function(file, size)
    return widgets.IconWidget:new{ file = file, width = size, height = size }
end
T.patch("FernWindow")
local S = T.patch("2-fern-setting-windows")
local count, chosen = 0, nil
local radio = { title_text = "Night mode changed", radio_buttons = {},
    callback = function(o) count = count + 1; o.provider() end }
for i = 1, 4 do
    radio.radio_buttons[i] = {{ text = "Choice " .. i, provider = function() chosen = i end }}
end
local function show(w) ui:show(w); return w end
local win = show(S.night(radio))
win:onNext()
T.eq(win.focus, "answer1")
win:onNext()
win:onActivate()
T.eq(win.focus, "answer2")
win:activate("answer4")
T.eq(count, 0)
win:onBack()
win:activate("primary")
T.eq(count, 0)
for i = 1, 4 do
    win = show(S.night(radio))
    if i > 1 then win:activate("answer"..i) end
    win:activate("primary")
    win:activate("primary")
    T.eq(count, i)
    T.eq(chosen, i)
end
radio.radio_buttons[4] = nil
T.eq(S.night(radio), nil)
local saved, canceled = 0, 0
local function save() saved = saved + 1 end
local function cancel() canceled = canceled + 1 end
local keep = { ok_text = "Stay alive", cancel_text = "Close", ok_callback = save, cancel_callback = cancel }
win = show(S.keep(keep))
win:onGesture{ ges = "tap", pos = { x = 1, y = 2 } }
win:activate("primary")
T.eq(canceled, 1)
T.eq(saved, 0)
show(S.keep(keep)):activate("primary")
T.eq(saved, 1)
T.eq(canceled, 1)
local recorder
local function record()
    recorder = show(S.recorder{ title = "Multiswipe recorder", input_hint = "Make a multiswipe gesture",
        buttons = {{{ id = "close", callback = function() cancel(); ui:close(recorder) end },
            { text = "Save", is_enter_default = true, callback = function() save(); ui:close(recorder) end }}} })
    function recorder:onMultiswipe(_, ev)
        self._raw_multiswipe = ev.multiswipe_directions
        self:setInputText("➡ ⬇ ⬅")
    end
end
record()
recorder:activate("primary")
T.eq(saved, 1)
recorder:onGesture{ ges = "multiswipe", multiswipe_directions = "east south west" }
T.eq(recorder._raw_multiswipe, "east south west")
local directions
for _, part in ipairs(recorder.items) do
    if part.widget and part.widget.text == "→   ↓   ←" then directions = true end
end
T.check(directions)
recorder:activate("primary")
recorder:activate("primary")
T.eq(saved, 2)
record()
recorder:onBack()
T.eq(canceled, 2)
T.eq(S.coordinate("-90", -90, 90), -90)
T.eq(S.coordinate("−8,41", -180, 180), -8.41)
for _, bad in ipairs{ "90.1", "-91", "", "0x10", "1e3", "12x" } do T.eq(S.coordinate(bad, -90, 90), nil) end

-- Open the actual Keep alive row. Its temporary pause on entry must
-- disappear on Back and survive only an explicit Stay alive.
local share = require("pluginshare")
local items, updates = {}, 0
local menu = { updateItems = function() updates = updates + 1 end }
local plugins = T.use("stock-plugin")
local function noop() end
local host = { menu = { registerToMainMenu = noop }, registerPostInitCallback = noop }
plugins.new(plugins.load("keepalive"), host):addToMainMenu(items)
local function top() local stack = k.ui.windows(); return stack[#stack] end
items.keep_alive.callback(menu)
T.eq(share.pause_auto_suspend, true)
top():onBack()
T.eq(share.pause_auto_suspend, false)
local function leaveKeepAlive(on)
    for _, dismiss in ipairs{
        function(w) w:onBack() end,
        function(w) w:activate("cancel") end,
        function(w) w:onGesture{ ges = "tap", pos = { x = 1, y = 2 } } end,
        function(w) ui:close(w) end,
        function(w) w:close("book") end,
    } do
        items.keep_alive.callback(menu)
        local question = top()
        T.eq(question.spec.actions[2].label, on and "Turn off" or "Stay alive")
        dismiss(question)
        question:activate("primary")
        T.eq(top(),nil)
        T.eq(not not share.keepalive,on)
        T.eq(share.pause_auto_suspend,on)
    end
end
leaveKeepAlive(false)
items.keep_alive.callback(menu)
top():activate("primary")
T.eq(share.keepalive, true)
T.eq(share.pause_auto_suspend, true)
leaveKeepAlive(true)
items.keep_alive.callback(menu)
local changes = updates
top():activate("primary")
T.eq(share.keepalive, false)
T.eq(share.pause_auto_suspend, false)
T.eq(updates, changes + 1)

-- Use the plugin's own conversion from each pair of units. The timers and
-- hardware are stand-ins, the callbacks come from the pinned provider.
T.module("ui/network/manager", {})
local sleep = plugins.load("autosuspend")
sleep._start, sleep._unschedule, sleep._start_standby = noop, noop, noop
sleep._unschedule_standby, sleep.toggleStandbyHandler = noop, noop
sleep._start_kindle = noop
sleep = plugins.new(sleep, host)
local function checkLimits(field)
    local value = field.value
    field.value = field.value_min
    T.eq(field:changeValue(-1), field.value_min)
    field.value = field.value_max
    T.eq(field:changeValue(1), field.value_max)
    field.value = value
end
for _, example in ipairs{
    { 1, "auto_suspend_timeout_seconds", 900, {60, 86400}, {hour=1, min=7}, 4020 },
    { 2, "autoshutdown_timeout_seconds", 259200, {300, 28*86400}, {day=1, hour=2}, 93600 },
    { 0, "auto_standby_timeout_seconds", 4, {1, 900}, {min=1, sec=7}, 67 },
} do
    local scale, key, default, range, value, expected = unpack(example)
    local title = ({[0]="Timeout for autostandby", "Timeout for autosuspend", "Timeout for autoshutdown"})[scale]
    local initial = k.settings[key]
    sleep:pickTimeoutValue(menu, title, "", key, default, range, scale)
    local clock = top()
    T.eq(clock.cancel_text, "Cancel")
    T.eq(clock.ok_text, "Set")
    if scale == 2 then T.eq(clock.day_max, 27)
    elseif scale == 1 then T.eq(clock.hour_max, 23)
    else T.eq(clock.min_max, 14) end
    T.eq(clock.title_text, scale == 1 and "Automatic sleep" or title)
    clock.default_callback()
    for _, key in ipairs{"day","hour","min","sec"} do
        if clock[key] then checkLimits(clock[key.."_widget"]) end
    end
    T.eq(k.settings[key], initial, "setting a draft leaves the saved timeout alone")
    clock.callback(value)
    T.eq(k.settings[key], expected)
    k.ui.reset()
    sleep:pickTimeoutValue(menu, title, "", key, default, range, scale)
    clock = top()
    clock.callback({})
    T.eq(k.settings[key], range[1])
    k.ui.reset()
    sleep:pickTimeoutValue(menu, title, "", key, default, range, scale)
    clock = top()
    clock.extra_callback(clock)
    T.eq(k.settings[key], -1)
    k.ui.reset()
end

-- Real recorder, including a refused built-in sequence, cancellation and
-- one accepted sequence. The user supplies the directions on a Kobo.
T.module("dispatcher", { init = noop, registerAction = noop })
T.module("device/gesturedetector", {})
local gestures = plugins.load("gestures")
gestures.loadSettings, gestures.initGesture = noop, noop
gestures = plugins.new(gestures, host)
gestures.custom_multiswipes = {}
menu.item_table = {}
gestures:multiswipeRecorder(menu)
local rec = top()
rec:onGesture{ ges = "multiswipe", multiswipe_directions = "east south west" }
rec:activate("primary")
T.check(k.ui.shown("Recorded multiswipe already exists."))
T.eq(next(gestures.custom_multiswipes), nil)
k.ui.advance(5.1)
T.eq(top(), rec)
rec:onBack()
T.eq(top(), nil)
gestures:multiswipeRecorder(menu)
rec = top()
rec:onGesture{ ges = "multiswipe", multiswipe_directions = "east south west north west" }
rec:activate("primary")
T.check(gestures.custom_multiswipes.multiswipe_east_south_west_north_west)
T.eq(#menu.item_table, 2)
T.eq(top(), nil)

-- A changed month clamps the selected day, including leap years. Keep
-- stock callbacks for the real clock but send them to a recording device.
local date = show(require("ui/widget/datetimewidget"):new{ title_text = "Set date",
    year = 2024, month = 1, day = 31, ok_text = "Set date" })
local clock = require("ui/widget/datetimewidget"):new{ title_text = "Set time", hour = 23, min = 59 }
T.eq(clock.hour_widget:changeValue(1),0)
T.eq(clock.min_widget:changeValue(1),0)
checkLimits(date.year_widget)
checkLimits(date.month_widget)
checkLimits(date.day_widget)
date.month_widget.value = 2
date.month_widget:update()
T.eq(date.day_widget:getValue(), 29)
date.year_widget.value = 2025
date.year_widget:update()
T.eq(date.day_widget:getValue(), 28)
date:onClose()
local written
k.device.setDateTime = function(_, ...)
    if select("#", ...) > 0 then written = { ... } end
    return true
end
T.module("apps/filemanager/filemanagerbookinfo", {})
T.module("apps/filemanager/filemanagerutil", {})
k.device.powerd.hasHallSensor = function() return true end
T.module("ui/network/manager", { getMenuTable = noop })
T.module("docsettings", { getSidecarStorage = function(key) return key end })
local provider = assert(loadfile(T.stock().."/frontend/ui/elements/common_settings_menu_table.lua"))
-- Skip unrelated submenus loaded relative to the installed app.
setfenv(provider, setmetatable({ dofile = function() return {} end }, { __index = _G }))
local time = provider().time.sub_item_table
local checked = 0
for _, item in ipairs(time) do
    if item.text == "Set time" or item.text == "Set date" then
        item.callback()
        local picker = top()
        T.eq(picker.title_text, item.text)
        T.eq(written, nil)
        picker:onClose()
        T.eq(written, nil)
        item.callback()
        top().callback{ year = 2026, month = 12, day = 14, hour = 23, min = 59 }
        if item.text == "Set time" then
            T.eq(written[4], 23)
            T.eq(written[5], 59)
        else
            T.eq(written[1], 2026)
            T.eq(written[2], 12)
            T.eq(written[3], 14)
        end
        written = nil
        k.ui.reset()
        checked = checked + 1
    end
end
T.eq(checked, 2)

T.module("suntime", {})
T.module("device/devicelistener", {})
k.device.powerd.fl_warmth_max = 100
local warm = plugins.load("autowarmth")
warm.scheduleMidnightUpdate = noop
warm = plugins.new(warm, host)
local scheduled = 0
warm.scheduleMidnightUpdate = function() scheduled = scheduled + 1 end
warm.control_nightmode = true
warm:_onToggleNightMode()
local warning = top()
warning:activate("answer4")
warning:onBack()
T.eq(warm.control_nightmode, true)
T.eq(scheduled, 0)
warm:_onToggleNightMode()
warning = top()
warning:activate("answer4")
warning:activate("primary")
T.eq(warm.control_nightmode, false)
T.eq(scheduled, 1)
T.eq(k.settings.autowarmth_control_nightmode, false)

-- Dismissing a schedule question cannot turn off Night mode.
warm.control_warmth, warm.control_nightmode, warm.easy_mode = false, true, true
warm.warmth = {0,0,0,0,0,1030,0,0,0,0,0}
local function schedule()
    warm:getWarmthMenu()[3].callback()
    return top()
end
local step = schedule()
if step.onBack then step:onBack() else step:onClose() end
T.eq(warm.warmth[6],1030)
step = schedule()
if step.activate then
    step:onGesture{ges="tap", pos={x=1,y=2}}
    T.eq(warm.warmth[6],1030)
    T.eq(top(),nil)
    schedule():activate("cancel")
    T.eq(warm.warmth[6],1030)
    T.eq(scheduled,1)
    schedule():activate("off")
    T.eq(warm.warmth[6],30)
    T.eq(scheduled,2)
    schedule():activate("primary")
    T.eq(warm.warmth[6],1030)
    T.eq(scheduled,3)
else step:onClose() end

-- Only reorder the reading footer buttons, keeping their callbacks and Back.
local info, cancel_button = {text="Info", callback=noop}, {text="Cancel", id="close", callback=noop}
local custom = require("ui/widget/multiinputdialog"):new{ title="Enter a custom text", init=noop,
    fields={{text="~"},{text="1"}}, buttons={{cancel_button, info, {text="Set", callback=noop}}} }
T.eq(custom.title,"Custom text")
T.eq(custom.buttons[1][1],info)
T.eq(custom.buttons[1][2],cancel_button)
T.eq(custom.buttons[1][3].text,"Set")

-- Only the two fields are simulated. Send a bad coordinate, a late Save
-- after closing, and a valid pair through the actual buttons.
local fields = { "1", "181" }
T.module("ui/widget/multiinputdialog", widgets.class{ getFields = function() return fields end,
    onShow = noop, onShowKeyboard = noop, onCloseWidget = noop })
local location, writes = nil, 0
local function coordinates()
    return show(S.pair{ title_text = "Set location", left_text = "Latitude", right_text = "Longitude",
        left_min = -90, left_max = 90, right_min = -180, right_max = 180, left_value = 0, right_value = 0,
        callback = function(a,b) writes = writes + 1; location = {a,b} end })
end
local form = coordinates()
local stale = form.buttons[1][2]
fields = {"0.0", "0"}
T.eq(stale.enabled,false)
T.check(stale.enabled_func and not stale.enabled_func())
fields = {"31", "0"}
T.check(stale.enabled_func and stale.enabled_func())
fields = {"0.0","0"}
stale.callback()
T.eq(writes,0)
k.settings.autowarmth_longitude = 20
fields = {"31","0"}
stale.callback()
T.eq(writes,0)
T.check(stale.enabled_func and not stale.enabled_func())
form.buttons[1][1].callback()
k.ui.reset()
writes = 0
k.settings.autowarmth_longitude = nil
fields = {"1", "181"}
form = coordinates()
form.buttons[1][2].callback()
T.eq(writes, 0)
T.check(top() ~= form)
top():onBack()
form.buttons[1][1].callback()
fields = { "43.36", "−8,41" }
form.buttons[1][2].callback()
T.eq(writes, 0)
form = coordinates()
form.buttons[1][2].callback()
form.buttons[1][2].callback()
T.eq(writes, 1)
T.eq(location[1], 43.36)
T.eq(location[2], -8.41)

-- Changing the heading must not change threshold bounds, defaults or
-- whether an alarm is enabled. The native callback remains the sole writer.
local status = require("apps/reader/modules/readerdevicestatus")
local reset
k.device.powerd.setDismissBatteryStatus = function(_, value) reset = value end
status.battery_threshold, status.battery_threshold_high = 15, 95
status:addToMainMenu(items)
local thresholds = items.device_status_alarm.sub_item_table[3]
T.eq(thresholds.enabled_func(), false)
k.settings.device_status_battery_alarm = true
T.eq(thresholds.enabled_func(), true)
thresholds.callback(menu)
local limits = top()
T.eq(limits.title_text, "Battery alert levels")
T.eq(limits.left_max, 95)
T.eq(limits.right_min, 15)
T.eq(limits.left_default, 20)
T.eq(limits.right_default, 100)
T.eq(reset, nil)
limits.left_widget.value = 85
limits.left_widget:update()
T.eq(limits.right_widget.value_min, 85)
limits.right_widget.value = 30
limits.right_widget:update()
T.check(limits.left_widget:getValue() <= limits.right_widget:getValue())
limits.right_widget.value = 90
limits.right_widget:update()
T.eq(limits.left_widget.value_max,90)
limits.left_widget.value = 95
limits.left_widget:update()
T.eq(limits.left_widget:getValue(),90)
T.eq(limits.right_widget:getValue(),90)
limits:update(limits.left_default, limits.right_default)
T.eq(limits.left_max,100)
T.eq(limits.right_min,20)
limits.callback(91,90)
T.eq(reset,nil)
limits.callback(20, 98)
T.eq(reset, false)
T.eq(k.settings.device_status_battery_threshold, 20)
T.eq(k.settings.device_status_battery_threshold_high, 98)
local footer = require("ui/widget/spinwidget"):new{
    title_text = "Item font size", value = 8, value_min = 8, value_max = 36, keep_shown_on_apply = true }
T.eq(footer.title_text,"Footer text size")
T.eq(footer.value_widget.formatted_value,"8")
local spin = require("ui/widget/spinwidget")
for _, pair in ipairs{ {"Books per row (5)", "Books per row"}, {"Increase frontlight brightness","Increase brightness by"} } do
    local picker = spin:new{ title_text = pair[1], value = 5, value_min = 1, value_max = 8 }
    T.eq(picker.title_text, pair[2])
    T.eq(picker.value_widget.formatted_value, "5")
end
T.eq(spin:new{title_text = "Item font size", value_min = 10, value_max = 72, value = 12}.title_text, "Item font size")
local single = require("ui/widget/datetimewidget"):new{title_text = "Set date", year = 2026, month = 2, day = 3}
T.eq(single.month_widget.formatted_value, "2")
T.eq(single.day_widget.formatted_value, "3")

-- Use native configuration rows and tab callbacks with no document IO.
local actions, held = {}, {}
local colors = { tone = function(id) return id end, draw = noop }
T.module("fern_fields", colors)
local dialog = require("ui/widget/configdialog"):new{
    covers_footer = true, configurable = {mode = 1, count = 2}, ui = {}, document = {},
    config_options = {prefix = "copt", {icon = "appbar.settings", options = {
        { name = "mode", name_text = "Mode", toggle = {"One","Two"}, values = {1,2},
            name_text_hold_callback = function() held.label = true end },
        { name = "count", name_text = "Count", values = {1,2,3}, default_pos = 1, buttonprogress = true,
            fine_tune = true, more_options = true },
    }}, {icon = "appbar.crop", options = {
        { name = "mode", name_text = "Mode", toggle = {"One","Two"}, values = {1,2},
            enabled_func = function() return false end },
    }} },
    onConfigChoose = function(_, _, name, _, _, index) actions[name] = index end,
    onMakeDefault = function(_, name, _, _, _, index) held[name] = index end,
    onConfigMoreChoose = function() actions.more = true end,
    onConfigFineTuneChoose = function(_, _, _, _, _, direction) actions.step = direction end,
}
local rows = dialog.config_panel[1][1]
local toggle, progress = rows[2][2][1][1], rows[3][2][1][1]
T.eq(#dialog.layout, 3)
T.eq(#dialog.config_menubar.menu_items, 2)
T.eq(tostring(toggle.fgcolor), "fill")
T.eq(tostring(toggle.toggle_content[1][1].background), "fill")
rows[2][1][1].hold_callback()
T.check(held.label)
toggle:onTapSelect()
T.eq(actions.mode, 2)
T.eq(tostring(toggle.toggle_content[1][2].background), "fill")
progress.callback("+")
progress.hold_callback(1)
progress.callback("⋮")
T.eq(actions.step, "+")
T.eq(actions.more, true)
T.eq(held.count, 1)
progress.callback(3)
T.eq(actions.count, 3)
progress:setPosition(3,1)
T.eq(tostring(progress.buttonprogress_content[5][1].frame.background), "fill")
dialog.config_menubar.menu_items[2].callback()
T.eq(dialog.panel_index, 2)
T.eq(#dialog.layout, 2)
local disabled = dialog.config_panel[1][1][2][2][1][1]
T.eq(disabled.enabled, false)
actions.mode = nil
disabled:onTapSelect()
T.eq(actions.mode, nil)
dialog.config_menubar.menu_items[1].callback()
T.eq(#dialog.layout, 3)
T.finish()
