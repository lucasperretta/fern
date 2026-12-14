-- Run with LuaJIT: kobo-auto-bluetooth.lua /path/to/audiobook.koplugin
local root = assert(arg[1]) .. "/"
local state, queue, plugin, bt, ui, settings, clock, menu_widget, modal
local saved = "12:34:56:78:9A:BC"
local Device = {model="Kobo_monza",isKobo=function() return true end,isAndroid=function() return false end}
local noop = function() end
local UI = {
    scheduleIn = function(_, seconds, fn) queue[#queue+1] = {seconds, fn} end,
    show = noop,
    close = function(_, widget)
        if widget.dismiss_callback then widget.dismiss_callback() end
    end,
    forceRePaint = noop,
}
UI.topdown_widgets_iter = function()
    local widget, overlay = menu_widget, modal
    return function()
        if overlay then
            local shown = overlay
            overlay = nil
            return shown
        end
        local shown = widget
        widget = nil
        return shown
    end
end
package.loaded.device = Device
package.loaded.logger = {warn=noop,dbg=noop}
package.loaded.audiobook_gettext = function(s) return s end
package.loaded["ui/widget/container/widgetcontainer"] = {extend=function(_, t) return t end}
package.loaded["ui/uimanager"] = UI
package.loaded["ui/time"] = {now = function() return clock end, s = function(seconds) return seconds end}
package.loaded["ui/widget/infomessage"] = {new=function(_, t) return t end}
package.loaded["ui/widget/menu"] = {new=function(_, t) return t end}
package.loaded["ui/widget/buttondialog"] = {new=function(_, t) return t end}
package.loaded["ffi/util"] = {template=function(s,v) return (s:gsub("%%1",v)) end}
local App = dofile(root .. "main.lua")
local function bind(f, key, val)
    for i=1,50 do
        local name=debug.getupvalue(f,i)
        if name==key then debug.setupvalue(f,i,val);return end
        if not name then break end
    end
end
bind(App.onSuspend,"Device",Device)
bind(App._resumeAfterSuspend,"UIManager",UI)
-- The wake brings the radio back after a Disconnect, never after an Off.
local function holdOrigin()
    for i=1,50 do
        local name,value=debug.getupvalue(App.holdReadAlongBluetooth,i)
        if name=="bluetooth_hold_origin" then return value end
        if not name then break end
    end
    error("missing hold origin")
end
local function setup(opts)
    clock = 0
    menu_widget, modal = nil, nil
    queue, settings = {}, {bt_auto_enable_readalong=true}
    state={power=0,sent=0,profiles=0,uuid_probes=0,pactl=0,awake=true,connected=false,sink=false,resumes=0}
    for k,v in pairs(opts or {}) do state[k]=v end
    bt=dofile(root.."btmanager.lua")
    bind(bt.powerOn,"bt_stack","bluez")
    bt.powerOn=function() state.power=state.power+1;return state.awake end
    bt.powerOff=function() return true end
    bt:clearAudioDeviceCache()
    bt.isPowered=function() return state.awake end
    bt.listAudioDevices=function() return state.devices or {} end
    bt.getStackType=function() return "bluez" end
    bt.disconnect=function() return not state.disconnect_error end
    bt.remove=function() return true end
    bt.connect=function() error("manual connect retry used") end
    bt.pair=function() error("unexpected pairing") end
    plugin=setmetatable({_init_ok=true,bt_manager=bt}, {__index=App})
    plugin:holdReadAlongBluetooth(false)
    plugin.getSetting=function(_,key,default) if settings[key]~=nil then return settings[key] else return default end end
    plugin.setSetting=function(_,key,value) settings[key]=value end
    ui=dofile(root.."btui.lua")
    ui._headphonedialog = dofile(root .. "tests/support/headphone-dialog-stub.lua")(UI)
end
os.execute=function(cmd)
    if cmd:find("/drivers/",1,true) or cmd:find("/run/pulse/native",1,true) or cmd:find("/dev/wmtBluetooth",1,true) then return 0 end
    error("unexpected mutation: "..cmd)
end
io.popen=function(cmd)
    local reply, lines = "", {}
    if cmd:find(".Connect",1,true) and not cmd:find(".Get",1,true) then
        assert(cmd:find("dev_12_34_56_78_9A_BC",1,true))
        state.sent = state.sent + 1
        if cmd:find(".ConnectProfile", 1, true) then state.profiles = state.profiles + 1 end
        reply = state.connect_reply or "__EXIT:0"
    elseif cmd:find(".Get",1,true) then
        assert(cmd:find("--reply-timeout=400",1,true))
        if cmd:find('"UUIDs"',1,true) then
            state.uuid_probes = state.uuid_probes + 1
            reply = "0000110b-0000-1000-8000-00805f9b34fb\n__EXIT:0"
        else
            assert(cmd:find('"Connected"',1,true))
            reply="variant boolean "..tostring(state.connected).."\n__EXIT:0"
        end
    elseif cmd:find("pactl",1,true) then
        state.pactl = state.pactl + 1
        if state.sink then
            lines = {"1 bluez_sink.12_34_56_78_9A_BC.a2dp_sink driver s16le "
                .. (state.mono and "1ch" or "2ch") .. " 44100Hz SUSPENDED"}
        end
    else
        error("unexpected process: "..cmd)
    end
    return {close=noop,read=function() return reply end,lines=function()
        local i=0;return function() i=i+1;return lines[i] end
    end}
end
local function step()
    local event = assert(table.remove(queue, 1), "no scheduled work")
    clock = clock + event[1]
    event[2]()
end
local function drain() local i=0;while #queue>0 do step();i=i+1;assert(i<=16,"unbounded reconnect") end end
local function wake()
    plugin._paused_by_suspend,plugin._media_was_playing=true,true
    plugin.media_sync={resume=function() state.resumes=state.resumes+1 end}
    plugin:onResume()
end
setup();bt:restoreSavedDevice(plugin);drain();assert(state.sent==0)
print("PASS cold entry powers on without pairing or connecting an unknown headset")
setup();settings.bt_device_addr=saved;settings.bt_auto_enable_readalong=false
bt:restoreSavedDevice(plugin);drain();assert(state.power==0 and state.sent==0)
print("PASS saved headset plus explicit false leaves the radio alone")
setup();settings.bt_device_addr=saved;state.awake=false
bt.powerOn=function() state.awake=true;state.power=state.power+1;return true end
bt:restoreSavedDevice(plugin);wake();step();assert(state.sent==1 and state.resumes==0)
plugin:onResume()
state.connected=true;step();assert(state.resumes==0)
state.sink=true;drain();assert(state.resumes==1 and state.sent==1 and state.power==1)
assert(state.profiles == 0 and state.uuid_probes == 0)
print("PASS coalesced startup and active wake use ordinary Connect and wait for audio before resuming")
setup();settings.bt_device_addr=saved;wake();drain()
assert(state.sent==1 and state.resumes==0 and not plugin._paused_by_suspend)
print("PASS unavailable headphones leave narration paused after one bounded attempt")
setup();settings.bt_device_addr=saved
plugin._paused_by_suspend, plugin._media_was_playing = true, false
plugin.media_sync = {resume = function() error("resumed manually paused audio") end}
plugin:onResume();drain()
assert(state.sent == 1 and state.profiles == 0)
print("PASS manually paused wake reconnects once and leaves narration paused")
setup({connected = true})
settings.bt_device_addr = saved
bt:restoreSavedDevice(plugin)
step()
assert(state.sent == 0)
state.sink = true
drain()
assert(state.sent == 0 and state.profiles == 0)
print("PASS automatic startup waits on an existing link without requesting a profile")
setup();wake();drain();assert(state.sent==0 and state.resumes==0)
print("PASS no saved device resumes only with a confirmed audio output")
setup();settings.bt_device_addr=saved
bt:restoreSavedDevice(plugin);ui.buildBluetoothMenu(plugin)[1].callback();drain()
assert(settings.bt_device_addr==saved and state.power==0)
assert(holdOrigin()=="off", "Turn Bluetooth off holds as an Off")
wake();drain();assert(state.resumes==0 and state.power==0)
print("PASS manual power-off preserves selection and suppresses wake/queued work")
setup();settings.bt_device_addr=saved
ui.btQuickConnect(plugin,{name="headset",address=saved,connected=true,paired=true})
assert(holdOrigin()=="disconnect", "Disconnect holds as a Disconnect")
bt:restoreSavedDevice(plugin);drain();assert(state.power==0 and settings.bt_device_addr==saved)
ui.btQuickConnect(plugin,{name="other",address="22:34:56:78:9A:BC",paired=false})
plugin:holdReadAlongBluetooth(true);drain()
print("PASS deliberate disconnect and intervening off cancel reconnection")
setup({awake = false})
settings.bt_auto_enable_readalong = false
plugin:holdReadAlongBluetooth(true)
bt.powerOn = function()
    state.power, state.awake = state.power + 1, true
    return true
end
local selected
ui.btQuickConnect(plugin, {name = "headset", address = saved, paired = true}, nil,
    function(address) selected = address end, true)
step()
step()
assert(state.power == 1 and state.sent == 1 and not selected)
state.connected, state.sink = true, true
drain()
assert(selected == saved and settings.bt_device_addr == saved)
print("PASS explicit headset selection enables the radio even with automatic Bluetooth off")
setup();settings.bt_device_addr=saved
wake();step();plugin._bt_closed=true;state.connected=true;state.sink=true;drain()
assert(state.resumes==0)
print("PASS closing the book cancels deferred audio resume")
setup();settings.bt_device_addr=saved;wake();step();plugin:notifyAudioPaused()
state.connected=true;state.sink=true;drain();assert(state.resumes==0)
print("PASS explicit compact-player pause cancels deferred audio resume")
setup();settings.bt_device_addr="corrupt address";wake();drain();assert(state.power==0 and state.resumes==0)
print("PASS malformed preference never reaches a shell command")
setup()
settings.bt_device_addr, settings.bt_device_name = saved, "headset"
state.devices = {{name = "headset", address = saved, connected = true, paired = true}}
state.connected, state.sink = true, true
local row = ui.buildBluetoothMenu(plugin)[4]
assert(row.checked_func() and row.text_func() == "[*] headset")
state.connected = false -- The cached list and Pulse still show the old connection.
row = ui.buildBluetoothMenu(plugin)[4]
assert(not row.checked_func() and row.text_func() == "✓ headset")
assert(ui.btMenuLabel(plugin) == "BT: headset (not connected)")
assert(not bt:readAlongPulseSink(saved, true))
state.connected, state.sink = true, false
assert(not bt:readAlongPulseSink(saved, true), "BlueZ only is not an audio route")
state.sink, state.mono = true, true
assert(not bt:readAlongPulseSink(saved, true), "mono headset is not the stereo output")
state.mono = false
assert(not bt:readAlongPulseSink("22:34:56:78:9A:BC", true), "another headset cannot satisfy an exact request")
assert(bt:readAlongPulseSink(saved, true), "idle stereo sink is a valid route")
print("PASS stale menu metadata, BlueZ-only links, and stale Pulse sinks do not show connected")

setup()
state.devices = {{name = "headset", address = saved, connected = true, paired = true}}
state.connected, state.sink = true, true
local items = ui.buildBluetoothMenu(plugin)
local repaints = 0
menu_widget = {{item_table = items, updateItems = function()
    repaints = repaints + 1
    assert(not items[4].checked_func() and items[4].text_func() == "✓ headset")
end}}
step()
assert(repaints == 0)
state.connected = false
step()
assert(repaints == 1)
menu_widget = nil
step()
assert(#queue == 0, "closed menu left a route poll running")

setup()
state.devices = {{name = "headset", address = saved, connected = true, paired = true}}
state.connected, state.sink = true, true
local shown_connected = ui.buildBluetoothMenu(plugin)[4]
assert(shown_connected.checked_func())
state.connected = false
local disconnects = 0
bt.disconnect = function() disconnects = disconnects + 1; return true end
shown_connected.callback()
drain()
assert(disconnects == 1 and state.sent == 0, "a tap on the shown Disconnect action tried to reconnect")
print("PASS open menu refreshes remote disconnects and honors the shown action")

setup()
state.awake = false
local starts, stops = 0, 0
bt.powerOn = function() state.awake, state.power = true, state.power + 1; return true end
bt.startDiscovery = function() starts = starts + 1; return true end
bt.stopDiscovery = function() stops = stops + 1; return true end
ui.btScanAndShow(plugin, function() error("stale scan reopened picker") end)
assert(state.power == 0)
step()
assert(state.power == 1)
plugin:onSuspend()
drain()
assert(starts == 1 and stops == 1)
setup()
bt.startDiscovery = function() error("scan started after suspend") end
ui.btScanAndShow(plugin)
plugin:onSuspend()
drain()
print("PASS Scan enables Bluetooth and cancels discovery across suspend")


setup()
state.devices = {{name = "headset", address = saved, connected = true, paired = true}}
for i = 1, 4 do
    state.devices[#state.devices + 1] = {
        name = "other " .. i, address = string.format("22:34:56:78:9A:%02X", i), paired = true,
    }
end
state.connected, state.sink = true, true
local rows = ui.buildBluetoothMenu(plugin)
local paints = 0
local touchmenu = {item_table = rows, item_table_stack = {}, page = 1, perpage = 10,
    updateItems = function()
        paints = paints + 1
        for i = 4, #rows do
            rows[i].text_func()
            rows[i].checked_func()
        end
    end}
menu_widget = {touchmenu}
assert(state.pactl == 1, "initial render did not share a route snapshot")
step()
assert(state.pactl == 2 and paints == 0)
table.insert(touchmenu.item_table_stack, rows)
touchmenu.item_table = ui.buildBTDisconnectMenu(plugin)
state.connected = false
step()
assert(state.pactl == 2 and paints == 0, "probed a menu behind its submenu")
-- Mirror the pinned TouchMenu's Back order, including its refresh hook.
touchmenu.item_table = table.remove(touchmenu.item_table_stack)
if touchmenu.item_table.needs_refresh then touchmenu.item_table = touchmenu.item_table.refresh_func() end
touchmenu:updateItems()
assert(rows[4].text_func() == "✓ headset" and state.pactl == 3)
state.connected = true
step()
assert(rows[4].text_func() == "[*] headset" and state.pactl == 4 and paints == 2)
touchmenu.page, touchmenu.perpage = 1, 3
step()
assert(state.pactl == 4, "probed a page with no device rows")
touchmenu.page, touchmenu.perpage = 1, 10
rows[4].hold_callback(touchmenu)
local button = plugin._bt_dialog.buttons[1][1]
assert(button.text == "Disconnect")
modal = plugin._bt_dialog
state.connected = false
step()
assert(state.pactl == 4, "probed a menu behind a dialog")
modal = nil
step()
assert(rows[4].text_func() == "✓ headset" and state.pactl == 5 and paints == 3)
local disconnected_address
bt.disconnect = function(_, address) disconnected_address = address; return true end
button.callback()
assert(disconnected_address == saved and state.sent == 0)
menu_widget = nil
drain()
assert(state.pactl == 5)
print("PASS Back refreshes immediately, polling shares one visible route snapshot, and held Disconnect keeps its action")

setup()
local dev = {name = "held headset", address = saved, connected = true, paired = true}
ui.btDeviceHoldMenu(plugin, dev)
local held_button = plugin._bt_dialog.buttons[1][1]
dev.address, dev.connected = "22:34:56:78:9A:BC", false
bt.disconnect = function(_, address) assert(address == saved); disconnected_address = address; return true end
disconnected_address = nil
held_button.callback()
assert(disconnected_address == saved and state.sent == 0)
print("PASS held dialog keeps the original device address")

setup()
local busy = "Error org.bluez.Error.Failed: br-connection-busy\n__EXIT:1"
state.connect_reply = busy
state.devices = {{name = "headset", address = saved, connected = false, paired = true}}
plugin.ui = {document = {}}
local visible, played
UI.show = function(_, widget) visible = widget end
UI.tickAfterNext = function(self, fn) self:scheduleIn(0, fn) end
bind(App._startReaderAudiobook, "InfoMessage", package.loaded["ui/widget/infomessage"])
bind(App._startReaderAudiobook, "BtUI", ui)
bind(App._startReaderAudiobook, "UIManager", UI)
plugin:_startReaderAudiobook(function() played = (played or 0) + 1 end, true)
step()
assert(visible.item_table[1].device.address == saved)
visible:onMenuSelect(visible.item_table[1])
-- The dialog's one-second route poll shares this untimed queue.
for _ = 1, 2 do
    assert(queue[1][1] == 1 and state.sent == 0)
    step() -- route poll
    step() -- connection work
end
assert(state.profiles == 1 and state.sent == 1 and not played and plugin._audiobook_pending_start)
state.connected, state.sink = true, true
drain()
assert(played == 1 and state.sent == 1 and not plugin._audiobook_pending_start)
print("PASS BlueZ busy keeps the tapped sentence queued until the selected route appears")
