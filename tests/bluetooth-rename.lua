-- run-host: {patches} {fork}
-- R82: a Fern-only Bluetooth nickname, kept in Fern's settings by address.
--
-- Loads the real KoboStatusPopups.lua (with a recording stand-in for KoboPopup)
-- and the audiobook fork's real btui.lua and btnames.lua, over an in-memory
-- G_reader_settings and a fake Bluetooth manager that records every call. Checks:
--   * the ⋯ menu's "Rename…" row: above "Forget device…", for paired or
--     connected devices only;
--   * the dialog: prefilled with the current name, the original as its hint,
--     empty saves back to the original, Reset only while a nickname exists;
--   * the nickname in the panel rows, the Forget confirmation, the discovered
--     list, and btui's connect, ready, disconnect, reconnect and menu names;
--   * Forget (panel and the plugin's hold menu) keeps the nickname, so pairing
--     the same device again shows it;
--   * the nickname never reaches the Bluetooth stack: no alias call, no shell
--     command, no Bluetooth call with it, the saved bt_device_name stays the
--     device's own name, and the fork's btmanager.lua is never loaded;
--   * the status bar's state carries no device name.
-- The headphone picker's names are checked in the fork's kobo-headphone-dialog.lua.
-- Usage: luajit tests/bluetooth-rename.lua <patches dir> <audiobook fork dir>
local patches = assert(arg[1], "pass the patches directory"):gsub("/$", "") .. "/"
local fork = assert(arg[2], "pass the audiobook fork directory"):gsub("/$", "") .. "/"
local passed = 0
local function pass(name) passed = passed + 1; print("PASS " .. name) end

-- ── Fern's settings (LuaSettings-like, in memory) ─────────────────────────
local store, flushes = {}, 0
G_reader_settings = {
    readSetting = function(_, key) return store[key] end,
    saveSetting = function(_, key, value) store[key] = value end,
    delSetting = function(_, key) store[key] = nil end,
    flush = function() flushes = flushes + 1 end,
}
local function nicknames() return store.bluetooth_nicknames end

-- ── No shell command and no load of the fork's btmanager.lua ─────────────
local commands, loaded = {}, {}
os.execute = function(cmd) commands[#commands + 1] = tostring(cmd); return 0 end
io.popen = function(cmd)
    commands[#commands + 1] = tostring(cmd)
    return { read = function() return "" end, lines = function() return function() end end, close = function() end }
end

-- ── KOReader stand-ins ────────────────────────────────────────────────────
local shown, tasks = {}, {}
local UI = {}
-- Stock UIManager:show's stacking: a plain window goes beneath the topmost
-- modal one; a modal window goes on top.
function UI:show(widget)
    for i = #shown, 0, -1 do
        local below = shown[i]
        if widget.modal or not below or not below.modal then
            table.insert(shown, i + 1, widget)
            return
        end
    end
end
function UI:close(widget)
    for i = #shown, 1, -1 do
        if shown[i] == widget then table.remove(shown, i); break end
    end
    if widget and widget.dismiss_callback then widget.dismiss_callback() end
    if widget and widget.onCloseWidget then widget:onCloseWidget() end
end
function UI:nextTick(fn) tasks[#tasks + 1] = fn end
function UI:scheduleIn(_, fn) tasks[#tasks + 1] = fn end
function UI:unschedule(fn)
    for i = #tasks, 1, -1 do if tasks[i] == fn then table.remove(tasks, i) end end
end
function UI:setDirty() end
function UI:forceRePaint() end
local function runTasks() -- the tasks queued now, once (the watcher reschedules itself)
    local now = tasks
    tasks = {}
    for _, fn in ipairs(now) do fn() end
end
local function top() return shown[#shown] end
local function texts()
    local list = {}
    for _, w in ipairs(shown) do if w.text then list[#list + 1] = w.text end end
    return list
end
local function shownText(text)
    for _, w in ipairs(shown) do if w.text == text then return w end end
end

package.loaded["ui/uimanager"] = UI
package.loaded["ui/event"] = { new = function(_, event) return event end }
package.loaded["ui/widget/infomessage"] = { new = function(_, widget) return widget end }
package.loaded["ui/widget/buttondialog"] = { new = function(_, widget) widget.button_dialog = true; return widget end }
local function group(_, widget) return widget end
package.loaded["ui/widget/horizontalgroup"] = { new = group }
package.loaded["ui/widget/horizontalspan"] = { new = group }
package.loaded["ui/widget/inputtext"] = { new = function(_, field)
    field.input_field = true
    function field:getText() return self.typed or self.text end
    function field:getKeyboardDimen() return { h = 40, contains = function(_, pos) return pos.y >= 60 end } end
    function field:isKeyboardVisible() return self.keyboard end
    function field:onShowKeyboard() self.keyboard = true end
    function field:onCloseKeyboard() self.keyboard = false end
    return field
end }
package.loaded["ui/network/manager"] = { isWifiOn = function() return false end }
package.loaded.gettext = function(s) return s end
package.loaded.audiobook_gettext = function(s) return s end
package.loaded.util = { fixUtf8 = function(s) return s end }
package.loaded.device = {
    isKobo = function() return true end,
    hasKeyboard = function() return false end,
    hasScreenKB = function() return false end,
    screen = { getSize = function() return { w = 80, h = 100 } end },
}
package.loaded.logger = { warn = function() end, info = function() end, dbg = function() end }
package.loaded["ffi/util"] = { template = function(s, ...)
    local values = { ... }
    return (s:gsub("%%(%d+)", function(i) return tostring(values[tonumber(i)]) end))
end }

-- The real popup class is modal (KoboPopup.lua); the stand-in below copies that.
local popup_source = assert(io.open(patches .. "KoboPopup.lua")):read("*a")
assert(popup_source:find("local Popup = Focus:extend{ modal = true", 1, true), "KoboPopup is modal")
local original_dofile = dofile
_G.dofile = function(path)
    loaded[#loaded + 1] = path
    assert(not path:match("btmanager%.lua$"), "the fork's btmanager.lua is never loaded")
    if path:match("KoboPopup%.lua$") then
        return {
            onOutside = function(popup, _, ges)
                if not popup:bounds():contains(ges.pos) then popup:close() end
                return true
            end,
            new = function(_, popup)
                popup.visible, popup.items, popup.modal = true, {}, true
                popup.body_width, popup[1] = 100, {}
                popup.bounds = function()
                    return { contains = function(_, pos) return pos.y >= 10 and pos.y < 50 end }
                end
                function popup:u(n) return n end
                function popup:text(text)
                    return { getSize = function() return { w = #text } end, free = function() end }
                end
                function popup:control(spec, width, style)
                    return { text = spec.text, callback = spec.run, width = width, style = style }
                end
                function popup:add(widget, targets)
                    for _, target in ipairs(targets) do self.items[#self.items + 1] = target end
                end
                function popup:paintTo() self.paints = self.paints + 1 end
                function popup:row(label, detail, specs)
                    self.items[#self.items + 1] = { row = true, label = label, detail = detail, specs = specs or {} }
                end
                function popup:action(label, icon, run)
                    self.items[#self.items + 1] = { label = label, icon = icon, run = run }
                end
                function popup:refreshSoon()
                    if self.before_rebuild then self:before_rebuild() end
                    self.items = {}
                    self:build()
                end
                function popup:close() self.visible = false; UI:close(self); return true end
                function popup:handOff() return self:close() end
                function popup:onCloseWidget() self.visible = false; self.closed() end
                popup:build()
                return popup
            end,
        }
    end
    return original_dofile(path)
end
local Popups = dofile(patches .. "KoboStatusPopups.lua")
local BtUI = dofile(fork .. "btui.lua")
assert(BtUI.names and BtUI.names.display, "btui exposes the shared btnames helper")

-- ── A fake Bluetooth manager that records every call ─────────────────────
local A1, A2, A3 = "AA:00:00:00:00:01", "AA:00:00:00:00:02", "AA:00:00:00:00:03"
local devices, calls
local function reset_devices()
    devices = {
        { address = A1, name = "Headphones", paired = true, connected = true },
        { address = A2, name = "Speaker", paired = true, connected = false },
        { address = A3, name = "Car kit", paired = false, connected = true },
    }
    calls = {}
end
reset_devices()
local function find(address)
    for i, dev in ipairs(devices) do if dev.address == address then return dev, i end end
end
local impl = {
    getStackType = function() return "bluez" end,
    isPowered = function() return true end,
    clearAudioDeviceCache = function() end,
    listAudioDevices = function()
        local list = {}
        for i, dev in ipairs(devices) do
            list[i] = { address = dev.address, name = dev.name, paired = dev.paired, connected = dev.connected }
        end
        return list
    end,
    readAlongPulseRoutes = function()
        local routes = {}
        for _, dev in ipairs(devices) do if dev.connected then routes[dev.address:upper()] = true end end
        return routes
    end,
    readAlongPulseSink = function(_, address)
        local dev = find(address)
        return dev and dev.connected and ("bluez_sink." .. address:gsub(":", "_")) or nil
    end,
    supportsAutoReadAlongBluetooth = function() return false end,
    hasNativePulse = function() return true end,
    anyAudioDeviceConnected = function()
        for _, dev in ipairs(devices) do if dev.connected then return true end end
        return false
    end,
    connect = function(_, address) local dev = find(address); if dev then dev.connected = true end; return true end,
    disconnect = function(_, address) local dev = find(address); if dev then dev.connected = false end; return true end,
    remove = function(_, address)
        local _, i = find(address)
        if i then table.remove(devices, i) end
        return true
    end,
    powerOff = function() return true end,
}
local bt = setmetatable({}, { __index = function(_, key)
    local fn = impl[key]
    if not fn then return nil end
    return function(self, ...)
        calls[#calls + 1] = { name = key, args = { ... } }
        return fn(self, ...)
    end
end })

local settings = {}
local plugin = {
    bt_manager = bt, path = fork:gsub("/$", ""),
    getSetting = function(_, key, default)
        local value = settings[key]
        if value == nil then return default end
        return value
    end,
    setSetting = function(_, key, value) settings[key] = value end,
    -- As main.lua's: ends the current connect attempt.
    holdReadAlongBluetooth = function(self)
        local attempt = self._bt_connect_attempt
        self._bt_connect_attempt = nil
        if type(attempt) == "table" and attempt.on_canceled then attempt.on_canceled() end
        return "explicit"
    end,
    allowReadAlongBluetooth = function() return true end,
    currentReadAlongBluetoothAction = function() end,
}

-- ── Panel helpers ─────────────────────────────────────────────────────────
local popup
local function open()
    popup = Popups.openBluetooth{ audiobook = plugin, bluetoothUI = BtUI }
    return popup
end
local function labels()
    local list = {}
    for _, item in ipairs(popup.items) do list[#list + 1] = item.label end
    return list
end
local function row(label)
    for _, item in ipairs(popup.items) do if item.row and item.label == label then return item end end
end
local function action(label)
    for _, item in ipairs(popup.items) do if not item.row and item.label == label then return item end end
end
local function spec(item, id_or_text)
    for _, s in ipairs(item.specs) do
        if s.id == id_or_text or s.text == id_or_text or s.icon == id_or_text then return s end
    end
end
local function moreMenu(label) -- tap the row's ⋯
    local item = assert(row(label), "row " .. label .. " in: " .. table.concat(labels(), " | "))
    assert(spec(item, "ellipsis"), label .. " has a ⋯ button").run()
end
local function after(label)
    local list, out, seen = labels(), {}, false
    for _, l in ipairs(list) do
        if seen then
            if l == "Pair new headphones…" or l == "Bluetooth settings" then break end
            out[#out + 1] = l
        end
        if l == label then seen = true end
    end
    return table.concat(out, " | ")
end
local function control(dialog, text)
    for _, item in ipairs(dialog.items) do
        if item.text == text or item.label == text then return item.callback or item.run, item end
    end
end

local function rename(label)
    moreMenu(label)
    action("Rename…").run()
    local dialog = top()
    local field = dialog and dialog.items[1]
    assert(field and field.input_field and dialog.modal, "Rename opens a modal popup with a native input field")
    assert(dialog.is_always_active, "the modal keyboard allows taps to reach the editor")
    assert(dialog.title == "Rename device" and dialog.header_icon == "bluetooth")
    assert(dialog.header_detail == "This name appears only in Fern.")
    assert(dialog.dimen.h == 60 and dialog[1].dimen == dialog.dimen, "the popup uses the area above the keyboard")
    assert(field.keyboard, "the keyboard is shown when Rename opens")
    assert(not control(dialog, "Cancel"), "the popup's header close cancels")
    assert(shown[#shown - 1] == popup, "the popup stays open beneath the dialog")
    popup.paints = 0
    popup:paintTo()
    assert(popup.paints == 0, "the Bluetooth title must not show behind Rename or Reset")
    return dialog, field
end

-- ── The ⋯ menu: position and visibility ──────────────────────────────────
open()
assert(row("Headphones") and row("Speaker") and row("Car kit"), "the three devices: " .. table.concat(labels(), " | "))
assert(not action("Rename…"), "no Rename… until a ⋯ menu is open")
moreMenu("Headphones")
assert(after("Headphones") == "Disconnect | Rename… | Forget device… | Speaker | Car kit",
    "connected and paired: " .. after("Headphones"))
assert(action("Rename…").icon == "bluetooth")
moreMenu("Speaker")
assert(after("Speaker") == "Rename… | Forget device… | Car kit", "paired only: " .. after("Speaker"))
moreMenu("Car kit")
assert(after("Car kit") == "Disconnect | Rename…", "connected, not paired (no Forget): " .. after("Car kit"))
popup.bt_device = nil
popup.bt_discovered = { { address = "AA:00:00:00:00:04", name = "New buds", paired = false, connected = false } }
popup:refreshSoon()
assert(row("New buds") and not spec(row("New buds"), "ellipsis") and not action("Rename…"),
    "a discovered device has no ⋯ menu, so no Rename…")
-- R83: while it pairs (in the background, ~20 s), the device keeps a row.
spec(row("New buds"), "Pair").run()
assert(row("New buds") and row("New buds").detail == "Pairing…" and spec(row("New buds"), "Cancel"),
    "a device being paired shows Pairing…: " .. table.concat(labels(), " | "))
spec(row("New buds"), "Cancel").run()
assert(not row("New buds") and not popup.bt_connecting and not plugin._bt_connect_attempt, "Cancel ends the attempt")
runTasks()
popup.bt_discovered = nil
pass("Rename… sits above Forget device… in the ⋯ menu, for paired or connected devices only")

do
    local function pairNew()
        popup.bt_discovered = { { address = "AA:00:00:00:00:04", name = "New buds" } }
        popup:refreshSoon()
        spec(row("New buds"), "Pair").run()
    end
    local query, answer = BtUI.queryConnected
    BtUI.queryConnected = function(_, address, done) assert(address == A1); answer = done end
    local disconnect = impl.disconnect
    impl.disconnect = function() return false end
    for _, refused in ipairs{ false, true } do
        spec(row("Headphones"), "Disconnect").run()
        popup:close()
        open()
        assert(spec(row("Headphones"), "Disconnect"))
        find(A1).connected = refused
        for i = 1, refused and 3 or 1 do
            runTasks()
            assert(answer)(refused)
            answer = nil
        end
        local device = row("Headphones")
        if refused then
            assert(device.detail == "Could not disconnect from Headphones. Try again.",
                "reopened popup shows disconnect refusal")
        else
            assert(device.detail == "Not connected" and spec(device, "Connect"),
                "reopened popup reflects confirmed disconnect")
        end
        find(A1).connected = true
        popup:refreshSoon()
    end
    pass("reopened popup receives both disconnect outcomes")
    spec(row("Headphones"), "Disconnect").run()
    runTasks()
    pairNew()
    answer(false)
    assert(plugin._bt_connect_attempt and row("New buds") and spec(row("New buds"), "Cancel"),
        "disconnect recheck cannot clear a newer pairing")
    impl.disconnect, BtUI.queryConnected = disconnect, query
    pass("a delayed disconnect leaves another device pairing")

    popup:close()
    open()
    assert(row("New buds") and row("New buds").detail == "Pairing…" and spec(row("New buds"), "Cancel"),
        "reopening the popup restores Pairing and Cancel")
    -- The old popup timer cannot end a still-live operation.
    for i = 1, 76 do
        UI:unschedule(popup.bt_watch)
        assert(popup.bt_watch)()
    end
    assert(row("New buds") and spec(row("New buds"), "Cancel"))
    spec(row("New buds"), "Cancel").run()
    assert(not plugin._bt_connect_attempt and not row("New buds"))
    runTasks()
    pass("reopened popup can cancel the same pairing")

    local native = impl.supportsAutoReadAlongBluetooth
    impl.supportsAutoReadAlongBluetooth = function() return true end
    impl.pair = function() return false, "Refused" end
    function bt:restoreReadAlongBluetooth(owner, done, manual)
        assert(owner == plugin and manual.address == "AA:00:00:00:00:04" and not manual.name)
        done(false, "No audio route")
    end
    pairNew()
    runTasks()
    local visible = false
    for _, item in ipairs(popup.items) do
        if ((item.label or "") .. (item.detail or "")):find("No audio route", 1, true) then visible = true end
    end
    assert(visible, "a failed new device shows its connection error")
    pass("pairing refusal and failed connection stay visible")

    local buds = { address = "AA:00:00:00:00:04", name = "New buds" }
    devices[#devices + 1] = buds
    impl.powerOnReadAlong = function() error("already on") end
    impl.startDiscovery = function() return true end
    impl.stopDiscovery = function() end
    local function rescan()
        action("Pair new headphones…").run()
        runTasks() -- start discovery and run any due watcher
        assert(plugin._bt_scan and row("Pair new headphones") and not popup.bt_error,
            "fresh scan keeps Scanning after a long pairing")
        runTasks() -- scan timer
        assert(row("New buds") and spec(row("New buds"), "Pair"), "scan returns the Pair action")
    end
    runTasks() -- let the previous watcher end
    rescan()
    local count = 0
    for _, item in ipairs(popup.items) do if item.label == "New buds" then count = count + 1 end end
    assert(count == 1, "rescan shows exactly one row for the failed device")
    pass("rediscovery replaces the new-device failure row")

    local pair, refused = BtUI.pairInBackground
    BtUI.pairInBackground = function(_, _, done) refused = done; return true end
    spec(row("New buds"), "Pair").run()
    for i = 1, 25 do runTasks() end
    assert(refused)(false, "Refused")
    assert(row("New buds").detail == "No audio route")
    rescan() -- no watcher tick between refusal and scan
    pass("immediate rescan gets the full discovery window")

    action("Pair new headphones…").run()
    popup:close()
    open()
    assert(row("Pair new headphones") and spec(row("Pair new headphones"), "Cancel"))
    runTasks()
    runTasks()
    assert(row("New buds") and spec(row("New buds"), "Pair"))
    pass("reopened popup receives the running scan")
    BtUI.pairInBackground = pair
    devices[#devices] = nil
    impl.powerOnReadAlong, impl.startDiscovery, impl.stopDiscovery = nil, nil, nil
    impl.pair, bt.restoreReadAlongBluetooth, impl.supportsAutoReadAlongBluetooth = nil, nil, native
    popup:close()
    open()
end

-- ── The dialog: prefill, hint, empty, reset, cancel ──────────────────────
popup:refreshSoon()
local dialog, field = rename("Headphones")
assert(field.text == "Headphones" and field.hint == "Headphones")
assert(not control(dialog, "Reset to original name"), "no Reset without a nickname")
field.typed = "  My   cans "
control(dialog, "Save")()
assert(top() == popup and not field.keyboard, "Save closes the input and keyboard")
popup:paintTo()
assert(popup.paints == 1, "Save restores the Bluetooth popup")
assert(nicknames()[A1] == "My cans", "saved by address, spaces trimmed and collapsed")
assert(flushes > 0, "the nickname is flushed to Fern's settings")
assert(row("My cans") and not row("Headphones"), "the panel row shows the nickname")
assert(not action("Rename…") and popup.focus_id == A1 .. "-actions", "the ⋯ menu closes, focus on its button")

dialog, field = rename("My cans")
assert(field.text == "My cans" and field.hint == "Headphones", "prefilled with the nickname, original as hint")
local reset, reset_link = control(dialog, "Reset to original name")
assert(reset and reset_link.style == "plain", "Reset is an unboxed link while a nickname exists")
local _, save_button = control(dialog, "Save")
assert(save_button.width < dialog.body_width and not save_button.style, "Save uses the compact popup pill")
field.typed = "Something else"
dialog:close()
field.enter_callback()
assert(nicknames()[A1] == "My cans" and row("My cans"), "header close cancels, even with Enter pending")
popup:paintTo()
assert(popup.paints == 1 and not field.keyboard, "Cancel restores the Bluetooth popup")

dialog, field = rename("My cans")
dialog:onOutside(nil, { pos = { y = 75 } })
assert(top() == dialog and field.keyboard, "a keyboard tap leaves the editor open")
dialog:onOutside(nil, { pos = { y = 5 } })
assert(top() == dialog and not field.keyboard, "the first outside tap hides the keyboard")
dialog:onOutside(nil, { pos = { y = 5 } })
assert(top() == popup and nicknames()[A1] == "My cans", "a second outside tap cancels")

dialog, field = rename("My cans")
field.typed = "   "
field.enter_callback()
assert(nicknames() == nil, "Enter saves empty back to the original and leaves no settings key")
assert(row("Headphones") and not row("My cans"))

dialog, field = rename("Headphones")
field.typed = "Headphones"
control(dialog, "Save")()
assert(nicknames() == nil, "the device's own name is no nickname")

dialog, field = rename("Headphones")
field.typed = "My cans"
control(dialog, "Save")()
dialog, field = rename("My cans")
control(dialog, "Reset to original name")()
assert(nicknames() == nil and row("Headphones"), "Reset returns to the original and leaves no key")
popup:paintTo()
assert(popup.paints == 1 and not field.keyboard, "Reset restores the Bluetooth popup")

-- Two nicknames: resetting one keeps the other.
dialog, field = rename("Headphones")
field.typed = "My cans"
control(dialog, "Save")()
dialog, field = rename("Speaker")
field.typed = "Desk speaker"
control(dialog, "Save")()
control(rename("My cans"), "Reset to original name")()
assert(nicknames() and nicknames()[A1] == nil and nicknames()[A2] == "Desk speaker")
pass("modal Fern rename: native input, Save and Enter, header close, Reset link and keyboard dismissal")

-- ── Forget keeps the nickname; pairing again brings it back ──────────────
moreMenu("Desk speaker")
action("Forget device…").run()
assert(popup.items[1].label == "Forget Desk speaker?", "the Forget confirmation: " .. tostring(popup.items[1].label))
spec(popup.items[1], "Forget").run()
assert(not find(A2) and not row("Desk speaker"), "forgotten")
assert(nicknames()[A2] == "Desk speaker", "Forget keeps the nickname")
popup.bt_discovered = { { address = A2, name = "Speaker", paired = false, connected = false } }
popup:refreshSoon()
assert(row("Desk speaker") and spec(row("Desk speaker"), "Pair"), "the discovered device shows its nickname")
popup.bt_discovered = nil
table.insert(devices, { address = A2, name = "Speaker", paired = true, connected = false })
popup:refreshSoon()
assert(row("Desk speaker"), "pairing the same device again brings the nickname back")
pass("Forget keeps the nickname, and pairing again shows it")
popup:close()

-- ── btui: connect, ready, disconnect, reconnect and menu names ────────────
store.bluetooth_nicknames = { [A1] = "My cans" }
settings.bt_device_addr, settings.bt_device_name = A1, "Headphones"
find(A3).connected = false
assert(BtUI.btMenuLabel(plugin) == "BT: My cans", "the Bluetooth menu's label: " .. BtUI.btMenuLabel(plugin))
shown = {}
BtUI.btQuickConnect(plugin, { address = A1, name = "Headphones", paired = true, connected = true })
assert(shownText("Disconnected from My cans."), "disconnect message: " .. table.concat(texts(), " | "))
shown = {}
BtUI.btQuickConnect(plugin, { address = A1, name = "Headphones", paired = true, connected = false })
assert(shownText("Connecting to My cans…\nVerifying audio…"), "connect message: " .. table.concat(texts(), " | "))
runTasks()
assert(shownText("Connected to My cans."), "ready message: " .. table.concat(texts(), " | "))
assert(settings.bt_device_addr == A1 and settings.bt_device_name == "Headphones",
    "the saved device keeps its own name (AVRCP matching uses it)")
find(A1).connected = false
assert(BtUI.btMenuLabel(plugin) == "BT: My cans (not connected)", "label: " .. BtUI.btMenuLabel(plugin))

-- Fern's sign replaces the ready message and names no device.
local signs = {}
package.loaded.kobo_status_sign = { show = function(sign) signs[#signs + 1] = sign.text end }
shown = {}
BtUI.btQuickConnect(plugin, { address = A1, name = "Headphones", paired = true, connected = false })
runTasks()
assert(signs[1] == "Connected" and not shownText("Connected to My cans."), "Fern's sign: no name")
package.loaded.kobo_status_sign = nil

-- The silent-route dialog and its Reconnect.
find(A1).connected = false
plugin._bt_silent_warned = nil
shown = {}
BtUI._showBtSilentDialog(plugin)
local silent = assert(top(), "the silent-route dialog")
assert(silent.title == "Bluetooth is on but My cans is not connected, so you will not hear anything.", silent.title)
assert(silent.buttons[1][1].text == "Reconnect My cans")
silent.buttons[1][1].callback()
assert(shownText("Reconnecting to My cans...") and shownText("Connected to My cans."),
    "reconnect messages: " .. table.concat(texts(), " | "))

-- The disconnect watcher's message.
shown = {}
plugin._bt_disconnect_watching = nil
BtUI.startWatcher(plugin)
runTasks() -- baseline: connected
find(A1).connected = false
runTasks()
assert(shownText("Bluetooth audio device My cans disconnected."), "watcher: " .. table.concat(texts(), " | "))
BtUI.stopWatcher(plugin)
tasks = {}

-- The plugin's hold menu: its title and Forget (un-pair) message; the nickname stays.
shown = {}
BtUI.btDeviceHoldMenu(plugin, { address = A1, name = "Headphones", paired = true, connected = false })
local hold = assert(top())
assert(hold.title == "My cans", "hold menu title: " .. tostring(hold.title))
for _, line in ipairs(hold.buttons) do
    if line[1].text == "Forget (un-pair)" then line[1].callback() end
end
assert(shownText("Removed My cans.") and nicknames()[A1] == "My cans", "the plugin's Forget keeps the nickname")
pass("btui names the nickname in connect, ready, disconnect, reconnect, the menu label and the hold menu")

-- ── Nothing reaches the Bluetooth stack ───────────────────────────────────
local function mentions(value, needle)
    if type(value) == "string" then return value:find(needle, 1, true) ~= nil end
    if type(value) == "table" then
        for k, v in pairs(value) do if mentions(k, needle) or mentions(v, needle) then return true end end
    end
    return false
end
for _, call in ipairs(calls) do
    assert(not call.name:lower():find("alias"), "no alias call: " .. call.name)
    for _, nick in ipairs{ "My cans", "Desk speaker" } do
        assert(not mentions(call.args, nick), call.name .. " was given the nickname")
    end
end
for _, cmd in ipairs(commands) do
    assert(not cmd:lower():find("alias") and not cmd:find("My cans", 1, true), "shell command: " .. cmd)
end
for _, path in ipairs(loaded) do assert(not path:match("btmanager%.lua$")) end
pass("no alias, shell command or Bluetooth call carries the nickname; btmanager.lua is never loaded")

-- ── The status bar shows state only ───────────────────────────────────────
local status = Popups.status{ audiobook = plugin }
for key, value in pairs(status) do
    assert(not mentions(value, "My cans") and not mentions(value, "Headphones"), key .. " names a device")
end
local bar = assert(io.open(patches .. "kobo-status-bar.lua", "rb")):read("*a")
assert(not bar:find("bt_device_name", 1, true) and not bar:find("%.name%s*[~=]=?%s*\"\""),
    "the status bar reads no device name")
pass("the status bar's Bluetooth state carries no device name")

print(("Bluetooth rename: %d checks passed."):format(passed))
