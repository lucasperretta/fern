-- run-host: {repo} {stock} {fork}
-- Real Fern panel, stock TouchMenu navigation and the plugin's live menu
-- providers. No radio or player: inject the modules normally set by init.
local root, stock, fork = assert(arg[1]), assert(arg[2]), assert(arg[3])
local env = dofile(root .. "/tests/kobo-menu-panel-env.lua")(root, stock)
local UI = env.UI
env.settings.kobo_theme_intensity = "medium"
for _, name in ipairs{ "apps/filemanager/filemanagermenu", "apps/reader/modules/readerconfig",
        "apps/reader/modules/readermenu" } do
    package.loaded[name] = {}
end
env.load("2-kobo-menu-panel.lua")
local api = assert(package.loaded.kobo_menu_panel)
package.loaded.audiobook_gettext = require("gettext")
local App = dofile(fork .. "/main.lua")
local BtUI = dofile(fork .. "/btui.lua")
local media = {}
function media.start() media.running = true end
function media.stop() media.running = false end
local values = { MenuBuilder = {}, Device = require("device"), UIManager = UI, BtUI = BtUI,
    BtMediaControl = media, T = require("ffi/util").template }
for i = 1, 80 do
    local name = debug.getupvalue(App.addToMainMenu, i)
    if not name then break end
    if values[name] then debug.setupvalue(App.addToMainMenu, i, values[name]) end
end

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
    assert(api.openAt(ui, entry.id), "Bluetooth did not open")
    assert(#UI.shown == windows + 1, "one window, directly on the requested page")
    local panel = assert(ui._kobo_panel)
    assert(panel:pageTitle() == "Bluetooth")
    return panel, panel.item_table
end
local function top() return UI.shown[#UI.shown] end
function UI:topdown_widgets_iter()
    local i = #self.stack + 1
    return function()
        i = i - 1
        return self.stack[i] and self.stack[i].widget
    end
end
local function scheduled(delay)
    for i = #UI.scheduled, 1, -1 do
        if UI.scheduled[i].delay == delay then return table.remove(UI.scheduled, i).action() end
    end
    error("expected timer " .. delay)
end

-- Landscape has eight rows on page one and four on page two. The
-- first row of page two is the last headset, followed by three settings.
do
    env.screen.resize(1680, 1264)
    for i = 4, 6 do
        devices[i] = { address = "AA:00:00:00:00:0" .. i, name = "Device " .. i, paired = true }
    end
    local panel, rows = open(host(nil, items.audiobook, entry))
    assert(panel.perpage == 8 and panel.page_num == 2, "first page size " .. panel.perpage)
    panel:updateItems(2)
    assert(panel.perpage == 4 and rows[9].mandatory_func() == "Paired")
    local routes, update, repaints = bt.readAlongPulseRoutes, panel.updateItems, 0
    function bt:readAlongPulseRoutes() return { [devices[2].address] = true, [devices[6].address] = true } end
    function panel:updateItems(...) repaints = repaints + 1; return update(self, ...) end
    scheduled(3)
    scheduled(3)
    assert(repaints == 1 and rows[9].mandatory_func() == "Connected", "one repaint for row 9 on the short page")
    panel:closeMenu()
    bt.readAlongPulseRoutes = routes
    for i = 4, 6 do devices[i] = nil end
    env.screen.resize(1264, 1680)
    UI:reset()
    print("PASS live connection repaint on the short last Bluetooth page")
end

-- Home's Audio group, the one-child shortcut and both reader engines.
for _, ui in ipairs{ host(nil, items.audiobook, entry), host(nil, entry),
        host("cre", items.audiobook, entry), host("kopt", items.audiobook, entry) } do
    UI:reset()
    local panel, rows = open(ui)
    assert(#rows == 9 and rows[1].text == "Turn Bluetooth off")
    assert(rows[2].help_text and rows[2].checked_func() and rows[3].kobo_panel_label == "Scan for devices…")
    assert(rows[4].kobo_panel_label == "Headphones" and rows[4].mandatory_func() == "Paired")
    assert(rows[5].mandatory_func() == "Connected" and rows[5].checked_func())
    assert(rows[6].mandatory_func() == "New" and not rows[6].checked_func())
    assert(rows[7].checked_func() and rows[7].help_text)
    assert(rows[8].help_text and not rows[8].enabled_func() and rows[8].mandatory == "Kindle only")
    assert(rows[9].kobo_panel_label == "Disconnect alert")
    panel:onMenuSelect(rows[9])
    assert(panel:pageTitle() == "Disconnect alert" and #panel.item_table == 4)
    for i, value in ipairs{ 0, 15, 30, 60 } do
        local option = panel.item_table[i]
        panel:onMenuSelect(option)
        assert(settings.bt_disconnect_check == value and option.radio and option.checked_func())
        assert(rows[9].mandatory_func() == (value == 0 and "Off" or value .. " s"))
    end
    panel:backToUpperMenu()
    assert(panel.item_table == rows)
    panel:onMenuSelect(rows[3])
    assert(rows[3].mandatory == "Cancel" and panel.item_table == rows)
    panel:onMenuSelect(rows[3])
    scheduled(0.5)
    assert(not plugin._bt_scan and not bt.scanning and not rows[3].mandatory)
    assert(UI:isWidgetShown(panel.show_parent) and panel.item_table == rows)
    panel:backToUpperMenu()
    assert(panel:pageTitle() == (ui.document and "Audiobook" or #ui.menu.tab_item_table[1] == 1 and "Settings" or "Audio"))
    panel:closeMenu()
end
local ui = host(nil, items.audiobook, entry)
assert(not api.openAt(host(nil, items.audiobook), entry.id))
env.settings.kobo_menu_panel_off = true
assert(not api.openAt(ui, entry.id))
env.settings.kobo_menu_panel_off = nil

-- Exercise the callbacks through TouchMenu. The fallback retains native text.
local panel, rows = open(ui)
assert(rows[5].text_func() == "[*] Speaker" and rows[9].text_func() == "Disconnect alert: 60s")
panel:onMenuSelect(rows[2])
assert(not rows[2].checked_func() and bt.canceled)
panel:onMenuSelect(rows[2])
assert(rows[2].checked_func() and bt.restored)
panel:onMenuSelect(rows[7])
assert(media.running == false and not rows[7].checked_func())
panel:onMenuSelect(rows[7])
assert(media.running and rows[7].checked_func())

-- Record the same popup builders that the ARM scene paints. Dispatch
-- Show and CloseWidget through the stock event handlers, including timers.
local Popup = env.WidgetContainer:extend{ modal = true }
function Popup:init()
    self.rows = {}
    self:build()
end
function Popup:row(label, detail, buttons)
    self.rows[#self.rows + 1] = { label = label, detail = detail, buttons = buttons or {} }
end
function Popup:action(label, icon, run)
    self.rows[#self.rows + 1] = { label = label, icon = icon, run = run }
end
function Popup:onShow() self.visible = true end
function Popup:onCloseWidget()
    assert(self.visible)
    self.visible = false
    if self.closed then self.closed() end
end
function Popup:close() UI:close(self) end
function Popup:closeTimed() self.timed = true; self:close() end
package.loaded.kobo_popup = Popup
local function box(title, icon)
    local w = top()
    assert(w.modal and w.visible and w.title == title and w.header_icon == (icon or "bluetooth"), title)
    return w.rows
end
local function hasTimer(delay)
    for _, timer in ipairs(UI.scheduled) do if timer.delay == delay then return true end end
end
panel:onMenuHold(rows[5])
local options = box("Bluetooth")
assert(options[1].label == "Speaker" and options[1].detail == devices[2].address)
assert(options[1].buttons[1].text == "Disconnect")
assert(options[2].label == "Forget device" and options[2].icon == "x")
top():close()
assert(not plugin._bt_dialog)
panel:onMenuHold(rows[6])
assert(#box("Bluetooth") == 1, "no Forget for an unpaired device")
top():close()
panel:onMenuHold(rows[4])
local connect = box("Bluetooth")[1].buttons[1]
assert(connect.text == "Connect")
connect.run()
local progress = box("Bluetooth", "headphones")[1]
assert(progress.label == "Connecting to Headphones…" and progress.detail == "Verifying audio…")
assert(top() == plugin._bt_connect_notice and top().honor_silent_mode and hasTimer(18))
top():onOutside()
assert(not plugin._bt_connect_notice and plugin._bt_connect_attempt and not hasTimer(18))
plugin._bt_connect_attempt = nil

-- The settings row keeps the list in place. The standalone scan still uses its own popup.
local function stillOpen()
    assert(ui._kobo_panel == panel and panel.item_table == rows and UI:isWidgetShown(panel.show_parent))
end
panel:onMenuSelect(rows[3])
stillOpen()
assert(rows[3].mandatory == "Cancel")
scheduled(0.5)
assert(bt.scanning)
panel:onMenuSelect(rows[3])
assert(not bt.scanning and not rows[3].mandatory and not plugin._bt_scan)
scheduled(8)
stillOpen()
panel:onMenuSelect(rows[3])
scheduled(0.5)
devices[4] = { name = "New headset", address = "AA:00:00:00:00:04" }
scheduled(8)
stillOpen()
assert(not bt.scanning and rows[7].kobo_panel_label == "New headset" and #rows == 10)
assert(rows[10].mandatory_func() == "60 s" and not rows[3].mandatory)
devices[4] = nil
panel:closeMenu()
BtUI.btScanAndShow(plugin)
local scan = box("Bluetooth")[1]
assert(scan.label == "Scanning for devices…" and scan.detail == "This takes 8 seconds.")
scheduled(0.5)
assert(bt.scanning)
scheduled(2)
assert(top().timed and bt.scanning, "dismissing progress does not stop discovery")
scheduled(8)
local results = box("Scan complete")
assert(not bt.scanning and #results == 3 and top().header_detail)
for i, state in ipairs{ "Paired", "Connected", "New" } do
    assert(results[i].label == devices[i].name and results[i].detail == state)
end
scheduled(6)
assert(top().timed and not top().visible)
local previous = devices
devices = {}
BtUI.btScanAndShow(plugin)
top():onKeyPress()
scheduled(0.5)
scheduled(8)
assert(box("Scan complete")[1].label == "No audio devices found." and not top().header_detail)
top():close()
assert(not hasTimer(6))
devices = previous

settings.bt_device_addr, settings.bt_device_name = devices[1].address, devices[1].name
assert(BtUI._showBtSilentDialog(plugin))
local silent = box("No headphones connected", "headphones")
assert(silent[1].label == "Headphones" and silent[1].buttons[1].text == "Reconnect")
assert(silent[2].label == "Play anyway" and silent[2].icon)
silent[2].run()
assert(not plugin._bt_silent_dialog and not plugin._bt_connect_attempt)
plugin._bt_silent_warned = nil
assert(BtUI._showBtSilentDialog(plugin))
box("No headphones connected", "headphones")[1].buttons[1].run()
assert(not plugin._bt_silent_dialog and plugin._bt_connect_notice == top())
plugin:_cancelBluetoothWork()
assert(not top().visible and not plugin._bt_connect_notice and not hasTimer(18))

function bt:remove(address) self.removed = address; return true end
BtUI.btDeviceHoldMenu(plugin, devices[1])
box("Bluetooth")[2].run()
assert(bt.removed == devices[1].address and not settings.bt_device_addr and not settings.bt_device_name)
assert(box("Bluetooth")[1].label == "Removed Headphones.")
top():close()
plugin._bt_silent_warned = nil
assert(BtUI._showBtSilentDialog(plugin))
silent = box("No headphones connected", "headphones")
assert(#silent == 1 and silent[1].label == "Play anyway", "no reconnect without a saved address")
top():close()

panel, rows = open(ui)
panel:onMenuSelect(rows[1])
assert(not bt.powered and top() == panel.show_parent)
stillOpen()
assert(#rows == 6 and rows[1].text == "Turn Bluetooth on" and rows[6].mandatory_func() == "60 s")
panel:onMenuSelect(rows[1])
assert(box("Bluetooth")[1].label == "Turning Bluetooth on…")
scheduled(2)
assert(top().timed and not top().visible)
function bt:powerOnReadAlong(active, done)
    assert(active())
    self.powered = true
    done(true)
end
scheduled(0.1)
stillOpen()
assert(rows[1].text == "Turn Bluetooth off" and #rows == 9 and rows[9].mandatory_func() == "60 s")
panel:onMenuSelect(rows[3])
scheduled(0.5)
panel:closeMenu()
local windows = #UI.shown
scheduled(8)
assert(not bt.scanning and #UI.shown == windows and panel.closed, "late scan cannot reopen settings")
print("PASS Bluetooth settings, callbacks, alert choices, popups and dismissal")

-- Use the shared power worker and the plugin's real sleep and wake handlers.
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
            assert(panel:pageTitle() == "Bluetooth" and panel.item_table ~= rows)
            rows = panel.item_table
            return stillOpen()
        end
    end
    error("missing Bluetooth entry")
end

local function turnOff()
    panel:onMenuSelect(rows[1])
    assert(not bt.powered and not plugin:allowReadAlongBluetooth())
end
local function turnOn()
    panel:onMenuSelect(rows[1])
    top():close()
    scheduled(0.1)
    assert(bt.powered and #rows == 9 and rows[1].text == "Turn Bluetooth off")
end
local function scan()
    panel:onMenuSelect(rows[3])
    scheduled(0.5)
end

UI:reset()
panel, rows = open(ui)
scan()
reenter()
assert(rows[3].mandatory == "Cancel", "reopened scan lost Cancel")
panel:onMenuSelect(rows[3])
assert(not bt.scanning and bt.powered and not rows[3].mandatory)
scheduled(8)
scan()
reenter()
devices[4] = { name = "New headset", address = "AA:00:00:00:00:04" }
scheduled(8)
assert(#rows == 10 and rows[7].kobo_panel_label == "New headset", "reopened scan lost results")
devices[4] = nil
turnOff()
panel:onMenuSelect(rows[1])
top():close()
reenter()
scheduled(0.1)
assert(bt.powered and #rows == 9 and rows[1].text == "Turn Bluetooth off", "lost power result")
stillOpen()
print("PASS Bluetooth scan, Cancel and power follow Back and re-entry")

turnOff()
scan()
assert(bt.scanning)
plugin:onSuspend()
assert(not bt.powered and not bt.scanning and plugin._bt_off_for_sleep == "native")
plugin:onResume()
assert(not bt.powered and #rows == 6 and rows[1].text == "Turn Bluetooth on", "stale after wake")
assert(not rows[3].mandatory)
turnOn()
stillOpen()
print("PASS Bluetooth settings reflect manual Off on wake and the first tap powers on")

-- The same cancellation during normal sleep must not prevent wake restore.
settings.bt_auto_enable_readalong = false
scan()
plugin:onSuspend()
scheduled(3) -- the menu poll falls due while asleep
plugin:onResume()
assert(not bt.powered and #rows == 6)
scheduled(0.5)
scheduled(3)
assert(bt.powered and #rows == 9 and not rows[3].mandatory, "late wake restore missed the menu")
settings.bt_auto_enable_readalong = true

turnOff()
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
    assert(not bt.scanning and not plugin._bt_scan and not rows[3].mandatory)
    if phase == "shared" then
        assert(bt.powered and plugin:allowReadAlongBluetooth(), "Cancel overrode explicit On")
    else
        assert(not bt.powered and not plugin:allowReadAlongBluetooth() and #rows == 6,
            "Cancel must restore manual Off during " .. phase)
    end
    stillOpen()
end
panel:closeMenu()
print("PASS Cancel restores only the scan's own power request")

UI:reset()
panel, rows = open(ui)
bt.phase = nil
-- Completing the scan leaves no cancellation callback to drive a wake refresh.
turnOff()
scan()
scheduled(8)
assert(bt.powered and not plugin._bt_scan and #rows == 9)
plugin:onSuspend()
plugin:onResume()
assert(not bt.powered and #rows == 6 and rows[1].text == "Turn Bluetooth on",
    "completed scan left stale devices after wake")
turnOn()
print("PASS completed scan reconciles power and device rows on wake")

-- The wake belongs to the plugin even when the page or its scan changes.
settings.bt_auto_enable_readalong = false
for _, action in ipairs{ "reenter", "cancel" } do
    scan()
    plugin:onSuspend()
    plugin:onResume()
    assert(plugin._bt_restore_pending and not bt.powered and #rows == 6)
    if action == "reenter" then
        reenter()
    else
        panel:onMenuSelect(rows[3])
        panel:onMenuSelect(rows[3])
        scheduled(0.5) -- withdrawn scan
    end
    scheduled(0.5) -- wake power worker
    if hasTimer(3) then scheduled(3) end
    assert(bt.powered and #rows == 9 and rows[1].text == "Turn Bluetooth off"
        and not rows[3].mandatory, "lost wake result after " .. action)
    scheduled(8) -- withdrawn discovery
    stillOpen()
end
settings.bt_auto_enable_readalong = true
print("PASS wake restore follows Back and scan cancellation")

-- Cancel while registering, retry before the worker returns. Registration
-- may finish either side of the retry's deferred discovery callback.
turnOff()
bt.phase = "registering"
for _, timing in ipairs{ "before", "after", "cancel early", "explicit on", "shared" } do
    scan()
    panel:onMenuSelect(rows[3])
    assert(not bt.powered and bt._readalong_power and not plugin._bt_scan)
    panel:onMenuSelect(rows[3])
    if timing == "after" then scheduled(0.5) end
    if timing == "cancel early" then panel:onMenuSelect(rows[3]) end
    if timing == "explicit on" then
        panel:onMenuSelect(rows[1])
        top():close()
    elseif timing == "shared" then
        bt:powerOnReadAlong(function() return true end, function(ok) assert(ok) end)
    end
    if timing == "before" then bt.powered = true end -- adapter visible before the worker resumes
    scheduled(0.25)
    if timing ~= "after" then scheduled(0.5) end
    if timing ~= "cancel early" then
        assert(bt.powered and bt.scanning and rows[3].mandatory == "Cancel", timing)
        panel:onMenuSelect(rows[3])
        scheduled(8)
    end
    assert(not bt.scanning and not bt._readalong_power and not plugin._bt_scan)
    if timing == "explicit on" or timing == "shared" then
        assert(bt.powered, "Cancel overrode " .. timing)
        if timing == "explicit on" then
            bt.phase = nil
            scheduled(0.1)
            assert(plugin:allowReadAlongBluetooth())
            bt.phase = "registering"
        end
        turnOff()
    else
        assert(not bt.powered and #rows == 6 and not plugin:allowReadAlongBluetooth(),
            "retry lost manual Off: " .. timing)
    end
end
-- If the manager already dropped the cancelled request, a new scan
-- must join the remaining user normally, never reclaim their worker.
bt.phase = "slow"
scan()
panel:onMenuSelect(rows[3])
bt:powerOnReadAlong(function() return true end, function(ok) assert(ok) end)
scheduled(0.25)
scan()
scheduled(0.25)
assert(bt.scanning and bt.powered, "retry did not join the remaining power request")
panel:onMenuSelect(rows[3])
scheduled(8)
assert(bt.powered, "retry took ownership of another user's worker")
turnOff()
bt.phase = nil
panel:closeMenu()
print("PASS scan retries preserve manual Off and respect other power requests")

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
assert(native:search("scan for new devices")[1][3] == "1.1.3")
native:onMenuSelect(entry)
local row = native.item_table[3]
native:onMenuSelect(row)
scheduled(0.5)
assert(bt.scanning and native.label:find("Scanning") and native.label:find("Cancel"),
    "native TouchMenu hides scan progress or Cancel")
native:onMenuSelect(row)
assert(not bt.scanning and not bt.powered and native.label == "Scan for new devices...")
UI:close(native)
print("PASS native menu search shows scanning and Cancel in the row text")
