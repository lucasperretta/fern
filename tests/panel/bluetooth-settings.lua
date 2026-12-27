-- run-host:
-- covers: patches/FernExtensions.lua patches/FernLanguageTools.lua
-- covers: forks/audiobook.koplugin/btmanager.lua forks/audiobook.koplugin/btnames.lua
-- covers: forks/audiobook.koplugin/btui.lua forks/audiobook.koplugin/focusdim.lua
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/mediaengine.lua
-- covers: forks/audiobook.koplugin/pagebuttons.lua forks/audiobook.koplugin/speedprefs.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernStorytellerAccount.lua
-- covers: patches/KoboAbout.lua patches/KoboMenuPanel.lua patches/KoboPressFeedback.lua
-- covers: patches/KoboSettingsGlyphs.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- covers: patches/kobo-menu-plan.lua patches/kobo-menu-screens.lua patches/kobo-theme-menu.lua
-- covers: patches/FernWindow.lua patches/FernBluetoothPopup.lua
-- covers: patches/FernStorage.lua patches/FernMenuSearch.lua
-- covers: patches/FernConnectionActions.lua patches/FernNumber.lua patches/FernTextPage.lua
-- covers: patches/FernBookLink.lua
-- covers: patches/FernRoundedCorners.lua
-- tier: everyday
-- Settings › Bluetooth, from Home and from both kinds of book: the panel's page against Audiobook Read-Along's
-- own menu providers and device popups. The rows and what they say, the disconnect alert, the wake trial's switch,
-- scanning and Cancel, connecting, forgetting, power, sleep and wake, and stock's menu search. There is no radio:
-- the Bluetooth manager is a stand-in, except for its shared power worker.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local env = T.use("panel")
local UI, k, fork, stored = env.UI, env.k, T.plugin(), env.settings
env.hosts()
package.loaded.kobo_reader_chrome = nil -- the panel alone, without a status bar
function k.device.powerd.isCharging() return false end
T.patch("2-kobo-menu-panel")
local api = package.loaded.kobo_menu_panel
package.loaded.audiobook_gettext = require("gettext")
local App = dofile(fork .. "/main.lua")
local BtUI = dofile(fork .. "/btui.lua")
local media = {}
function media.start() media.running = true end
function media.stop() media.running = false end
-- What the plugin's init would set.
for name, value in pairs({ MenuBuilder = {}, Device = k.device, UIManager = UI, BtUI = BtUI, BtMediaControl = media,
    T = require("ffi/util").template }) do T.upvalue(App.addToMainMenu, name, value) end

local devices = {
    { address = "AA:00:00:00:00:01", name = "Headphones", paired = true },
    { address = "AA:00:00:00:00:02", name = "Speaker", paired = true },
    { address = "AA:00:00:00:00:03", name = "Earbuds" },
}
local bt = { powered = true }
function bt:getStackType() return "bluez" end
function bt:isPowered() return self.powered end
function bt:powerOff() self.powered = false; return true end
function bt:supportsAutoReadAlongBluetooth() return true end
function bt:autoReadAlongBluetoothEnabled(plugin) return plugin:getSetting("bt_auto_enable_readalong", true) end
function bt:clearAudioDeviceCache() end
function bt:listAudioDevices() return devices end
function bt:readAlongPulseRoutes() return { [devices[2].address] = true } end
function bt:cancelReadAlongBluetooth() self.canceled = true end
function bt:restoreSavedDevice() self.restored = true end
function bt:startDiscovery() self.scanning = true; return true end
function bt:stopDiscovery() self.scanning = false end
BtUI.holdDiscovery = function() end
local plugin = setmetatable({ bt_manager = bt, path = fork }, { __index = App })
local settings = {}
function plugin:getSetting(k, default)
    if settings[k] == nil then return default end
    return settings[k]
end
function plugin:setSetting(k, value) settings[k] = value end
local items = {}
plugin:addToMainMenu(items)
for id, item in pairs(items) do item.id = id end
local entry = items.audiobook_bluetooth
local function host(kind, ...)
    local ui = kind and env.document(kind) or {}
    ui.audiobook = plugin
    ui.menu = { ui = ui, tab_item_table = { { ... } } }
    return ui
end
local function open(ui)
    local windows = #UI.shown
    check(api.openAt(ui, entry.id), "the panel opens at Bluetooth")
    check(#UI.shown == windows + 1, "one window, directly on the requested page")
    local panel = assert(ui._kobo_panel)
    check(panel:pageTitle() == "Bluetooth", "the page is Bluetooth")
    return panel, panel.item_table
end
local function top() return UI.shown[#UI.shown] end
-- Run the task that is due in this many seconds, the newest one first, and leave the clock alone: the test
-- decides which of the pending callbacks comes back first.
local function pending(delay)
    for i, task in ipairs(UI._task_queue) do
        if task.time - k.clock == delay * 1000000 then return i, task end
    end
end
local function scheduled(delay)
    local i, task = pending(delay)
    check(task, "a timer of " .. delay .. " s")
    table.remove(UI._task_queue, i)
    task.action(unpack(task.args, 1, task.args.n))
end
local function hasTimer(delay) return pending(delay) ~= nil end

-- Landscape has seven rows on page one. The last headset starts page two.
do
    env.screen:setRotationMode(env.screen.DEVICE_ROTATED_CLOCKWISE)
    for i = 4, 5 do
        devices[i] = { address = "AA:00:00:00:00:0" .. i, name = "Device " .. i, paired = true }
    end
    local panel, rows = open(host(nil, items.audiobook, entry))
    check(panel.perpage == 7 and panel.page_num == 2, "first page size " .. panel.perpage)
    panel:updateItems(2)
    check(panel.perpage == 4 and rows[8].mandatory_func() == "Paired", "the last headphone is alone on the short page, paired")
    local routes, update, repaints = bt.readAlongPulseRoutes, panel.updateItems, 0
    function bt:readAlongPulseRoutes() return { [devices[2].address] = true, [devices[5].address] = true } end
    function panel:updateItems(...) repaints = repaints + 1; return update(self, ...) end
    scheduled(3)
    scheduled(3)
    check(repaints == 1 and rows[8].mandatory_func() == "Connected", "one repaint for row 8 on the short page")
    panel:closeMenu()
    bt.readAlongPulseRoutes = routes
    for i = 4, 5 do devices[i] = nil end
    env.screen:setRotationMode(env.screen.DEVICE_ROTATED_UPRIGHT)
    UI:reset()
end

-- Home and both reader engines open the same Bluetooth settings editor.
for _, ui in ipairs{ host(nil, items.audiobook, entry), host(nil, entry),
        host("cre", items.audiobook, entry), host("kopt", items.audiobook, entry) } do
    UI:reset()
    local panel, rows = open(ui)
    check(#rows == 9 and rows[1].text == "Turn Bluetooth off", "nine rows, the first turns Bluetooth off")
    check(rows[2].help_text and rows[2].checked_func() and rows[3].kobo_panel_label == "Scan for devices…", "Turn on with read-along is on and explained; then the scan")
    check(rows[4].kobo_panel_label == "Headphones" and rows[4].mandatory_func() == "Paired", "a paired device")
    check(rows[5].mandatory_func() == "Connected" and rows[5].checked_func(), "a connected device")
    check(rows[6].mandatory_func() == "New" and not rows[6].checked_func(), "a new device")
    check(rows[7].checked_func() and rows[7].help_text, "media buttons, on and explained")
    check(rows[8].kobo_panel_label == "Disconnect alert", "then the disconnect alert")
    check(rows[9].text == "Background Bluetooth wake trial" and rows[9].help_text:find("^A trial%."), "last the trial, called one")
    check(not rows[9].checked_func() and not settings.bt_background_wake_trial, "it is off until the reader turns it on")
    panel:onMenuSelect(rows[9])
    check(rows[9].checked_func() and settings.bt_background_wake_trial == true, "a tap turns the trial on")
    panel:onMenuSelect(rows[9])
    check(not rows[9].checked_func() and settings.bt_background_wake_trial == false, "and off again")
    panel:onMenuSelect(rows[8])
    check(panel:pageTitle() == "Disconnect alert" and #panel.item_table == 4, "the disconnect alert has its own page of four choices")
    for i, value in ipairs{ 0, 15, 30, 60 } do
        local option = panel.item_table[i]
        panel:onMenuSelect(option)
        check(settings.bt_disconnect_check == value and option.radio and option.checked_func(), "a choice is stored and marked")
        check(rows[8].mandatory_func() == (value == 0 and "Off" or value .. " s"), "the alert's row shows the choice")
    end
    panel:backToUpperMenu()
    check(panel.item_table == rows, "Back returns to the same rows")
    panel:onMenuSelect(rows[3])
    check(rows[3].mandatory == "Cancel" and panel.item_table == rows, "a scan offers Cancel in its row")
    panel:onMenuSelect(rows[3])
    scheduled(0.5)
    check(not plugin._bt_scan and not bt.scanning and not rows[3].mandatory, "Cancel ends the scan before it starts")
    check(UI:isWidgetShown(panel.show_parent) and panel.item_table == rows, "the page stays open on the same rows")
    panel:backToUpperMenu()
    check(panel:pageTitle() == "Connections", "Back leads to Connections")
    panel:closeMenu()
end
local ui = host(nil, items.audiobook, entry)
check(not api.openAt(host(nil, items.audiobook), entry.id), "a host without the entry opens nothing")
stored.kobo_menu_panel_off = true
check(not api.openAt(ui, entry.id), "with the panel turned off nothing opens")
stored.kobo_menu_panel_off = nil

-- One row leads to Bluetooth settings, in Settings › Connections, and Menu search finds it there. Home's Audio, left
-- with one entry, opens the narration settings itself.
require("ffi/utf8proc").lowercase = string.lower
local narration = { id = "audiobook", text = "Audiobook (Read Aloud)", sub_item_table = { { text = "General settings" } } }
for _, kind in ipairs{ "home", "cre", "kopt" } do
    UI:reset()
    local here = host(kind ~= "home" and kind or nil, narration, entry, { id = "ssh", text = "SSH access" })
    local shown = open(here)
    shown:backToUpperMenu()
    eq(shown:pageTitle(), "Connections", kind .. ": Back from the page the Bluetooth popup opens")
    local ways = {}
    env.walk(shown.tab_item_table, function(item, path)
        if item.sub_item_table_func == entry.sub_item_table_func then ways[#ways + 1] = table.concat(path, " › ") end
    end)
    eq(table.concat(ways, " | "), "Settings › Connections › Bluetooth settings", kind .. ": the ways to Bluetooth settings")
    local found = shown:search("bluetooth settings")
    eq(#found, 1, kind .. ": Menu search finds one row")
    shown:openMenu(found[1][3])
    check(shown:pageTitle() == "Connections" and #shown.item_table_stack == 1, kind .. ": the result shows it on Connections")
    if kind == "home" then
        shown:switchMenuTab(2)
        check(shown:pageTitle() == "Audio", "Audio is a separate category")
        shown:onMenuSelect(shown.item_table[1])
        check(shown.item_table[1] == narration.sub_item_table[1], "the native narration settings still open")
    end
    shown:closeMenu()
end
UI:reset()

-- Exercise the callbacks through TouchMenu. The fallback retains native text.
local panel, rows = open(ui)
check(rows[5].text_func() == "[*] Speaker" and rows[8].text_func() == "Disconnect alert: 60s", "the rows' native texts for stock's menu")
panel:onMenuSelect(rows[2])
check(not rows[2].checked_func() and bt.canceled, "turning automatic Bluetooth off cancels its work")
panel:onMenuSelect(rows[2])
check(rows[2].checked_func() and bt.restored, "turning it on restores the saved device")
panel:onMenuSelect(rows[7])
check(media.running == false and not rows[7].checked_func(), "media buttons stop listening")
panel:onMenuSelect(rows[7])
check(media.running and rows[7].checked_func(), "media buttons listen again")

-- Exercise the shared windows through stock Show and CloseWidget events.
local function box(title, icon)
    local w = top()
    check(w.modal and UI:isWidgetShown(w) and w.spec and w.spec.kind == "status"
        and w.spec.title == title and w.spec.icon == (icon or "bluetooth"), title)
    return w
end
local Theme = package.loaded.kobo_theme or T.patch("KoboTheme")
Theme.tintedIcon = function(file, size) return T.use("widgets").IconWidget:new{ file = file, width = size, height = size } end
T.patch("FernBluetoothPopup")
panel:onMenuHold(rows[5])
local options = top().list
check(top():control("connection") and options:control("rename") and options:control("forget"), "held device actions")
top():close()
check(not plugin._bt_dialog, "a closed popup is forgotten")
panel:onMenuHold(rows[6])
check(not top().list:control("forget"), "no Forget for an unpaired device")
top():close()
panel:onMenuHold(rows[4])
top():activate("connection")
local progress = box("Bluetooth", "headphones")
check(progress.spec.body == "Connecting to Headphones…\nVerifying audio…", "connecting says what it waits for")
check(top() == plugin._bt_connect_notice and top().honor_silent_mode and hasTimer(18), "the progress popup respects silent mode and has a limit")
progress:onGesture{ ges = "tap", pos = { x = 0, y = 0 } }
check(not plugin._bt_connect_notice and plugin._bt_connect_attempt and not hasTimer(18), "a tap outside hides it, connecting goes on")
plugin._bt_connect_attempt = nil

-- The settings row keeps the list in place. The standalone scan still uses its own popup.
local function stillOpen()
    check(ui._kobo_panel == panel and panel.item_table == rows and UI:isWidgetShown(panel.show_parent), "the page stays open on the same rows")
end
panel:onMenuSelect(rows[3])
stillOpen()
check(rows[3].mandatory == "Cancel", "the scan's row offers Cancel")
scheduled(0.5)
check(bt.scanning, "bt.scanning")
panel:onMenuSelect(rows[3])
check(not bt.scanning and not rows[3].mandatory and not plugin._bt_scan, "Cancel stops the scan")
scheduled(8)
stillOpen()
panel:onMenuSelect(rows[3])
scheduled(0.5)
devices[4] = { name = "New headset", address = "AA:00:00:00:00:04" }
scheduled(8)
stillOpen()
check(not bt.scanning and rows[7].kobo_panel_label == "New headset" and #rows == 10, "the scan adds the new device to the list")
check(rows[9].mandatory_func() == "60 s" and not rows[3].mandatory, "the rows below move down, Cancel is gone")
devices[4] = nil
panel:closeMenu()
BtUI.btScanAndShow(plugin)
local scan = box("Searching for devices")
eq(scan.spec.body, "Searching…")
scheduled(0.5)
check(bt.scanning, "bt.scanning")
scheduled(2)
check(scan.closed, "the search notice expires")
check(plugin.bt_manager.scanning, "dismissing progress does not stop discovery")
scheduled(8)
local results = box("Scan complete")
check(not plugin.bt_manager.scanning, "the scan ends with three devices")
eq(results.spec.body, "Headphones\nPaired\n\nSpeaker\nConnected\n\nEarbuds\nNew")
scheduled(6)
check(results.closed, "the results close by themselves")
local previous = devices
devices = {}
BtUI.btScanAndShow(plugin)
top():onKeyPress()
check(top().closed and not hasTimer(2), "a key closes the notice")
scheduled(0.5)
scheduled(8)
eq(box("Scan complete").spec.body, "No devices found")
top():close()
check(not hasTimer(6), "a closed result leaves no timer")
for i = 1, 40 do devices[i] = previous[1] end
BtUI.btScanAndShow(plugin)
top():onKeyPress()
scheduled(0.5)
scheduled(8)
check(box("Scan complete").noticeScroll, "a long list scrolls")
top():onSetDimensions()
check(top().closed and not hasTimer(6), "rotation dismisses the scan result")
devices = previous
local notice = T.upvalue(BtUI.btScanAndShow, "notice")
local rules = package.loaded.kobo_popup_rules
package.loaded.kobo_popup_rules = { overReader = function() return true end }
local failed = notice{ text = "Could not scan for devices. Try again.", timeout = 4 }
UI.silent_mode = true
UI:show(failed)
check(not UI:isWidgetShown(failed) and not failed.expire, "silent mode starts no notice timer")
UI.silent_mode = false
UI:show(failed)
check(hasTimer(4), "the scan failure times out after four seconds")
failed:onGesture{ ges = "tap", pos = { x = failed.dimen.x + 40, y = failed.dimen.y + 40 } }
check(failed.closed and not hasTimer(4), "tapping the notice removes its timer")
eq(UI.dirty[#UI.dirty].mode, "flashui", "a tap over a book restores the page")
UI:show(notice{ text = "Bluetooth is on.", timeout = 2 })
scheduled(2)
eq(UI.dirty[#UI.dirty].mode, "ui", "expiry never flashes")
package.loaded.kobo_popup_rules = rules

settings.bt_device_addr, settings.bt_device_name = devices[1].address, devices[1].name
check(BtUI._showBtSilentDialog(plugin), "narration without a device asks first")
local silent = box("No audio device connected", "headphones")
eq(silent.spec.body, "Headphones")
eq(silent.spec.actions[1].label, "Reconnect")
eq(silent.spec.actions[2].label, "Play anyway")
check(not BtUI._showBtSilentDialog(plugin), "only one warning per silent spell")
silent:activate("play")
check(not plugin._bt_silent_dialog and not plugin._bt_connect_attempt, "Play anyway connects nothing")
plugin._bt_silent_warned = nil
check(BtUI._showBtSilentDialog(plugin), "it can ask again")
box("No audio device connected", "headphones"):onPageForward()
check(not plugin._bt_silent_dialog and not plugin._bt_connect_attempt, "a page button only dismisses")
plugin._bt_silent_warned = nil
BtUI._showBtSilentDialog(plugin)
local before = #UI.closed
top():onNext()
eq(top().focus, "primary")
top():onActivate()
eq(#UI.closed, before + 1, "Reconnect closes the question once")
check(not plugin._bt_silent_dialog and plugin._bt_connect_notice == top(), "Reconnect shows the connecting popup")
plugin:_cancelBluetoothWork()
check(top().closed and not plugin._bt_connect_notice and not hasTimer(18), "cancelling closes it and its limit")

function bt:remove(address) self.removed = address; return true end
BtUI.btDeviceHoldMenu(plugin, devices[1])
top().list:activate("forget")
check(not bt.removed, "Forget asks first")
top():activate("primary")
check(bt.removed == devices[1].address and not settings.bt_device_addr and not settings.bt_device_name, "Forget removes the device and the saved one")
check(top().spec.title == "Device forgotten" and top().spec.body == "Headphones", "and says so")
top():close()
plugin._bt_silent_warned = nil
check(BtUI._showBtSilentDialog(plugin), "it asks without a saved device too")
silent = box("No audio device connected", "headphones")
check(#silent.spec.actions == 1 and silent.spec.actions[1].label == "Play anyway", "no reconnect without a saved address")
top():close()

panel, rows = open(ui)
panel:onMenuSelect(rows[1])
check(not bt.powered and top() == panel.show_parent, "Turn Bluetooth off acts in place")
stillOpen()
check(#rows == 6 and rows[1].text == "Turn Bluetooth on" and rows[5].mandatory_func() == "60 s", "with Bluetooth off, six rows")
panel:onMenuSelect(rows[1])
check(box("Bluetooth").spec.body == "Turning Bluetooth on…", "turning on says so")
scheduled(2)
check(top().closed, "that popup closes by itself")
function bt:powerOnReadAlong(active, done)
    check(active(), "the power worker asks an active page")
    self.powered = true
    done(true)
end
scheduled(0.1)
stillOpen()
check(rows[1].text == "Turn Bluetooth off" and #rows == 9 and rows[8].mandatory_func() == "60 s", "with Bluetooth on again, nine rows")
panel:onMenuSelect(rows[3])
scheduled(0.5)
panel:closeMenu()
local windows = #UI.shown
scheduled(8)
check(not bt.scanning and #UI.shown == windows and panel.closed, "late scan cannot reopen settings")

-- Use the shared power worker and the plugin's own sleep and wake handlers.
bt.powerOnReadAlong = dofile(fork .. "/btmanager.lua").powerOnReadAlong
function bt:hasNativePulse() return true end
function bt:powerOn(wait)
    if self.phase == "registering" then wait(0.25) end
    if self.phase == "slow" then wait(0.25); wait(0.25) end
    self.powered = true
    if self.phase == "starting" or self.phase == "shared" then wait(0.25) end
    return true
end
plugin._init_ok = true
local function reenter()
    panel:backToUpperMenu()
    for _, item in ipairs(panel.item_table) do
        if item.id == entry.id then
            panel:onMenuSelect(item)
            check(panel:pageTitle() == "Bluetooth" and panel.item_table ~= rows, "the page reopened with new rows")
            rows = panel.item_table
            return stillOpen()
        end
    end
    error("missing Bluetooth entry")
end

local function turnOff()
    panel:onMenuSelect(rows[1])
    check(not bt.powered and not plugin:allowReadAlongBluetooth(), "a manual Off is remembered")
end
local function turnOn()
    panel:onMenuSelect(rows[1])
    top():close()
    scheduled(0.1)
    check(bt.powered and #rows == 9 and rows[1].text == "Turn Bluetooth off", "the first tap turns Bluetooth on")
end
local function scan()
    panel:onMenuSelect(rows[3])
    scheduled(0.5)
end

UI:reset()
panel, rows = open(ui)
scan()
reenter()
check(rows[3].mandatory == "Cancel", "reopened scan lost Cancel")
panel:onMenuSelect(rows[3])
check(not bt.scanning and bt.powered and not rows[3].mandatory, "Cancel in the reopened page stops the scan and keeps Bluetooth on")
scheduled(8)
scan()
reenter()
devices[4] = { name = "New headset", address = "AA:00:00:00:00:04" }
scheduled(8)
check(#rows == 10 and rows[7].kobo_panel_label == "New headset", "reopened scan lost results")
devices[4] = nil
turnOff()
panel:onMenuSelect(rows[1])
top():close()
reenter()
scheduled(0.1)
check(bt.powered and #rows == 9 and rows[1].text == "Turn Bluetooth off", "lost power result")
stillOpen()

turnOff()
scan()
check(bt.scanning, "bt.scanning")
plugin:onSuspend()
check(not bt.powered and not bt.scanning and plugin._bt_off_for_sleep == "native", "sleep turns Bluetooth and the scan off")
plugin:onResume()
check(not bt.powered and #rows == 6 and rows[1].text == "Turn Bluetooth on", "stale after wake")
check(not rows[3].mandatory, "no Cancel is left after wake")
turnOn()
stillOpen()

-- The same cancellation during normal sleep must not prevent wake restore.
settings.bt_auto_enable_readalong = false
scan()
plugin:onSuspend()
scheduled(3) -- the menu poll falls due while asleep
plugin:onResume()
check(not bt.powered and #rows == 6, "still off right after wake")
k.ui.tick() -- the book page is drawn; until then Bluetooth waits
scheduled(0.5)
scheduled(3)
check(bt.powered and #rows == 9 and not rows[3].mandatory, "late wake restore missed the menu")
settings.bt_auto_enable_readalong = true

turnOff()
-- From here no headphones are ready: a Cancel would leave Bluetooth on for them.
function bt:readAlongPulseRoutes() return {} end
for _, phase in ipairs{ "discovery", "registering", "starting", "shared" } do
    bt.phase = phase
    scan()
    if phase == "shared" then
        -- Explicit On joins the worker before the adapter reports success.
        panel:onMenuSelect(rows[1])
        top():close()
        scheduled(0.1)
    end
    panel:onMenuSelect(rows[3])
    if phase == "discovery" then scheduled(8) else scheduled(0.25) end
    check(not bt.scanning and not plugin._bt_scan and not rows[3].mandatory, "Cancel ends the scan")
    if phase == "shared" then
        check(bt.powered and plugin:allowReadAlongBluetooth(), "Cancel overrode explicit On")
    else
        check(not bt.powered and not plugin:allowReadAlongBluetooth() and #rows == 6, "Cancel must restore manual Off during " .. phase)
    end
    stillOpen()
end
panel:closeMenu()

UI:reset()
panel, rows = open(ui)
bt.phase = nil
-- Completing the scan leaves no cancellation callback to drive a wake refresh.
turnOff()
scan()
scheduled(8)
check(bt.powered and not plugin._bt_scan and #rows == 9, "a finished scan leaves Bluetooth on")
plugin:onSuspend()
plugin:onResume()
check(not bt.powered and #rows == 6 and rows[1].text == "Turn Bluetooth on", "completed scan left stale devices after wake")
turnOn()

-- The wake belongs to the plugin even when the page or its scan changes.
settings.bt_auto_enable_readalong = false
for _, action in ipairs{ "reenter", "cancel" } do
    scan()
    plugin:onSuspend()
    plugin:onResume()
    k.ui.tick()
    check(plugin._bt_restore_pending and not bt.powered and #rows == 6, "the restore is pending after wake")
    if action == "reenter" then
        reenter()
    else
        panel:onMenuSelect(rows[3])
        panel:onMenuSelect(rows[3])
        scheduled(0.5) -- withdrawn scan
    end
    scheduled(0.5) -- wake power worker
    if hasTimer(3) then scheduled(3) end
    check(bt.powered and #rows == 9 and rows[1].text == "Turn Bluetooth off"
        and not rows[3].mandatory, "lost wake result after " .. action)
    scheduled(8) -- withdrawn discovery
    stillOpen()
end
settings.bt_auto_enable_readalong = true

-- Cancel while registering, retry before the worker returns. Registration
-- may finish either side of the retry's deferred discovery callback.
turnOff()
bt.phase = "registering"
for _, timing in ipairs{ "before", "after", "cancel early", "explicit on", "shared" } do
    scan()
    panel:onMenuSelect(rows[3])
    check(not bt.powered and bt._readalong_power and not plugin._bt_scan, "the cancelled scan's power request is still running")
    panel:onMenuSelect(rows[3])
    if timing == "after" then scheduled(0.5) end
    if timing == "cancel early" then panel:onMenuSelect(rows[3]) end
    if timing == "explicit on" then
        panel:onMenuSelect(rows[1])
        top():close()
    elseif timing == "shared" then
        bt:powerOnReadAlong(function() return true end, function(ok) check(ok, "ok"); plugin:keepBluetoothOn() end) -- as Play
    end
    if timing == "before" then bt.powered = true end -- adapter visible before the worker resumes
    scheduled(0.25)
    if timing ~= "after" then scheduled(0.5) end
    if timing ~= "cancel early" then
        check(bt.powered and bt.scanning and rows[3].mandatory == "Cancel", timing)
        panel:onMenuSelect(rows[3])
        scheduled(8)
    end
    check(not bt.scanning and not bt._readalong_power and not plugin._bt_scan, "nothing of the scan is left")
    if timing == "explicit on" or timing == "shared" then
        check(bt.powered, "Cancel overrode " .. timing)
        if timing == "explicit on" then
            bt.phase = nil
            scheduled(0.1)
            check(plugin:allowReadAlongBluetooth(), "an explicit On is remembered")
            bt.phase = "registering"
        end
        turnOff()
    else
        check(not bt.powered and #rows == 6 and not plugin:allowReadAlongBluetooth(), "retry lost manual Off: " .. timing)
    end
end
-- If the manager already dropped the cancelled request, a new scan
-- must join the remaining user normally, never reclaim their worker.
bt.phase = "slow"
scan()
panel:onMenuSelect(rows[3])
bt:powerOnReadAlong(function() return true end, function(ok) check(ok, "ok"); plugin:keepBluetoothOn() end) -- as Play
scheduled(0.25)
scan()
scheduled(0.25)
check(bt.scanning and bt.powered, "retry did not join the remaining power request")
panel:onMenuSelect(rows[3])
scheduled(8)
check(bt.powered, "retry took ownership of another user's worker")
turnOff()
bt.phase = nil
panel:closeMenu()

-- Stock menu search builds a separate menu before opening the live page.
-- TouchMenu uses the ordinary text field, without Fern's label or detail.
UI:reset()
require("ffi/utf8proc").lowercase = string.lower
local native = env.WidgetContainer:extend{
    tab_item_table = { { entry } }, item_table_stack = {},
    onMenuSelect = env.TouchMenu.onMenuSelect, search = env.TouchMenu.search,
}
function native:updateItems() self.label = self.item_table[3].text end
native.item_table = native.tab_item_table[1]
UI:show(native)
check(native:search("scan for new devices")[1][3] == "1.1.3", "stock's search finds the scan row")
native:onMenuSelect(entry)
local row = native.item_table[3]
native:onMenuSelect(row)
scheduled(0.5)
check(bt.scanning and native.label:find("Scanning") and native.label:find("Cancel"), "native TouchMenu hides scan progress or Cancel")
native:onMenuSelect(row)
check(not bt.scanning and not bt.powered and native.label == "Scan for new devices...", "Cancel restores the row and Off")
UI:close(native)
T.finish()
