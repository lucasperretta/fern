--[[--
Bluetooth Media Control (AVRCP) Module
Handles BT headset media buttons (play/pause/next/prev) and sends
playback status / metadata back to the connected BT device.

Two mechanisms for receiving media button events:
  1. **evdev** — If BlueZ/mtkbtd creates a virtual input device for AVRCP
     passthrough commands, we open it and read key events directly.
  2. **D-Bus polling** — If no evdev device is found, we poll the
     org.bluez.MediaControl1 / MediaPlayer1 interfaces via D-Bus.

For sending feedback to the BT device:
  - Uses the org.bluez.MediaPlayer1 D-Bus interface (if available) to
    set Track metadata, Status, and Position.
  - Falls back to dbus-send commands to update AVRCP target properties.

@module btmediacontrol
--]]

local Device = require("device")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("audiobook_gettext")

local BtMediaControl = {}

-- ── Linux media key codes ────────────────────────────────────────────
local KEY_NEXTSONG     = 163
local KEY_PLAYPAUSE    = 164
local KEY_PREVIOUSSONG = 165
local KEY_STOPCD       = 166
local KEY_PLAYCD       = 200
local KEY_PAUSECD      = 201
local KEY_FASTFORWARD  = 208
-- Some speakers (e.g. Wonderboom) send the plain play and pause keys.
local KEY_PAUSE        = 119
local KEY_PLAY         = 207
local KEY_REWIND       = 168
-- Headsets without absolute volume send their volume buttons as keys.
local KEY_VOLUMEDOWN   = 114
local KEY_VOLUMEUP     = 115

-- Event map: media key codes → our internal event names
BtMediaControl.MEDIA_KEY_MAP = {
    [KEY_PLAYPAUSE]    = "MediaPlayPause",
    [KEY_PLAYCD]       = "MediaPlay",
    [KEY_PAUSECD]      = "MediaPause",
    [KEY_PLAY]         = "MediaPlay",
    [KEY_PAUSE]        = "MediaPause",
    [KEY_STOPCD]       = "MediaStop",
    [KEY_NEXTSONG]     = "MediaNext",
    [KEY_PREVIOUSSONG] = "MediaPrev",
    [KEY_FASTFORWARD]  = "MediaFastForward",
    [KEY_REWIND]       = "MediaRewind",
    [KEY_VOLUMEUP]     = "MediaVolumeUp",
    [KEY_VOLUMEDOWN]   = "MediaVolumeDown",
}

-- D-Bus constants
local DBUS_DEST = "com.kobo.mtk.bluedroid"

-- ── State ────────────────────────────────────────────────────────────

-- Path to the opened AVRCP evdev device (nil if not found)
BtMediaControl._avrcp_evdev_path = nil
-- Whether the evdev-based input is active
BtMediaControl._evdev_active = false
-- True only when we called Device.input.open ourselves. KOReader core may
-- have opened the AVRCP node first; closing its fd would kill input.
BtMediaControl._evdev_opened_by_us = false
-- Original event_map before we merged media keys
BtMediaControl._original_event_map = nil
-- Whether the D-Bus polling fallback is active
BtMediaControl._dbus_polling_active = false
-- Reference to the plugin for callbacks
BtMediaControl._plugin = nil
-- Last known status sent to BT device
BtMediaControl._last_sent_status = nil

-- ══════════════════════════════════════════════════════════════════════
-- RECEIVING MEDIA BUTTONS
-- ══════════════════════════════════════════════════════════════════════

--[[--
Start listening for BT media button events.
Tries evdev first, falls back to D-Bus polling.

@param plugin  The Audiobook plugin instance (for pause/resume/next/prev callbacks)
--]]
function BtMediaControl.start(plugin)
    BtMediaControl._plugin = plugin
    -- The instance whose handlers dispatch to this plugin: BtUI re-attaches
    -- through it when the headphones reconnect.
    if type(plugin) == "table" then plugin._bt_media_control = BtMediaControl end
    -- BtUI runs D-Bus queries in the background (kept after stop() for the
    -- final "stopped" status).
    if type(plugin) == "table" and plugin.bt_ui then BtMediaControl._bt_ui = plugin.bt_ui end

    -- Android (Boox): AVRCP arrives via MediaSession, not BlueZ evdev.
    if Device.isAndroid and Device:isAndroid() then
        return BtMediaControl._startAndroidMediaSession(plugin)
    end

    -- Try evdev approach first: the node of the device playing, when known.
    local found = BtMediaControl._tryEvdevApproach(BtMediaControl._activeAddress(plugin))
    if found then
        logger.warn("BtMediaControl: AVRCP evdev device found and opened")
        return true
    end

    -- Kindle: no BlueZ AVRCP — advertise playback state via btui (if present)
    -- and keep rescanning input nodes; AirPods stem needs an AVRCP target.
    if Device.isKindle and Device:isKindle() then
        logger.warn("BtMediaControl: Kindle AVRCP path (no BlueZ evdev)")
        BtMediaControl._startKindleAvrcpSupport()
        return true
    end

    -- The headset went away: the node we had open is gone.  Drop it so the
    -- node a reconnect creates is opened afresh instead of being taken for
    -- "already opened" (a dead fd that never delivers a key).
    if BtMediaControl._avrcp_evdev_path and Device.input then
        -- Only close what we opened. If KOReader's own input layer opened
        -- this node, the fd belongs to it and closing it would leave the
        -- device deaf until restart.
        if BtMediaControl._evdev_opened_by_us then
            pcall(Device.input.close, Device.input, BtMediaControl._avrcp_evdev_path)
            logger.warn("BtMediaControl: AVRCP evdev gone, closed:",
                BtMediaControl._avrcp_evdev_path)
        else
            logger.warn("BtMediaControl: AVRCP evdev gone, released (owned by KOReader):",
                BtMediaControl._avrcp_evdev_path)
        end
        BtMediaControl._avrcp_evdev_path = nil
        BtMediaControl._avrcp_identity = nil
        BtMediaControl._evdev_active = false
        BtMediaControl._evdev_opened_by_us = false
        -- The next headset gets a fresh status push instead of being
        -- suppressed by the dedupe guard.
        BtMediaControl._last_sent_status = nil
    end

    -- Fall back to D-Bus key monitoring
    logger.warn("BtMediaControl: No AVRCP evdev device found, trying D-Bus polling")
    BtMediaControl._startDbusPolling()
    return true
end

--- Android MediaSession path (AirPods stem / BT headset buttons on Boox).
function BtMediaControl._startAndroidMediaSession(plugin)
    if BtMediaControl._android_session then
        local session = BtMediaControl._android_session
        session:startPolling(plugin)
        -- stopSession() keeps the Lua wrapper but releases the Java session.
        -- Re-activate so headset events reach us after a previous stop.
        if not BtMediaControl._android_session_started then
            pcall(function() session:startSession("Audiobook", "") end)
            BtMediaControl._android_session_started = true
        end
        return true
    end
    local plugin_dir = (plugin and plugin.path) or "."
    local ok, AndroidMediaSession = pcall(dofile,
        plugin_dir:gsub("/+$", "") .. "/androidmediasession.lua")
    if not ok or not AndroidMediaSession then
        -- Fallback: same folder as this module.
        local here = debug.getinfo(1, "S").source:match("^@(.*/)[^/]*$") or "./"
        ok, AndroidMediaSession = pcall(dofile, here .. "androidmediasession.lua")
    end
    if not ok or not AndroidMediaSession then
        logger.warn("BtMediaControl: AndroidMediaSession load failed:", AndroidMediaSession)
        return false
    end
    local session = AndroidMediaSession:new()
    if not session:init(plugin_dir) then
        logger.warn("BtMediaControl: Android MediaSession helper unavailable")
        return false
    end
    BtMediaControl._android_session = session
    session:startSession("Audiobook", "")
    session:startPolling(plugin)
    logger.warn("BtMediaControl: Android MediaSession AVRCP active")
    return true
end

function BtMediaControl.getAndroidSession()
    return BtMediaControl._android_session
end

--[[--
Stop listening for BT media button events.
--]]
function BtMediaControl.stop()
    BtMediaControl._stopEvdev()
    BtMediaControl._stopDbusPolling()
    BtMediaControl._stopKindleAvrcpSupport()
    if BtMediaControl._android_session then
        pcall(function()
            BtMediaControl._android_session:stopPolling()
            BtMediaControl._android_session:stopSession()
        end)
    end
    BtMediaControl._plugin = nil
end

-- ── evdev approach ───────────────────────────────────────────────────

--- The Bluetooth address of the output narration plays on (or last played
--- on, after a loss released the stream), or nil.
function BtMediaControl._activeAddress(plugin)
    if type(plugin) ~= "table" then return nil end
    local ms = plugin.media_sync
    local engine = ms and ms.media_engine
    if engine and engine.activeBluetoothAddress then
        local ok, address = pcall(engine.activeBluetoothAddress, engine)
        if ok and address then return address end
    end
    local w = plugin._output_watch
    return w and w.address or nil
end

--[[--
Scan /sys/class/input/ for an AVRCP virtual input device.
BlueZ creates these with "(AVRCP)" in the name.

@return string|nil  Path to the evdev device (e.g. "/dev/input/event5")
@return string|nil  Device name
--]]
function BtMediaControl._findAvrcpEvdevDevice()
    -- Method 1: scan /sys/class/input/ for AVRCP device name
    -- Collect all AVRCP devices, prefer the device-specific one (has
    -- the BT device name like "OpenRun Pro by Shokz (AVRCP)") over the
    -- generic "AVRCP" device.
    local handle = io.popen(
        'for d in /sys/class/input/event*; do '
        .. '  name_file="$d/device/name"; '
        .. '  [ -f "$name_file" ] && name=$(cat "$name_file") && '
        .. '  echo "$d $name"; '
        .. 'done 2>/dev/null'
    )
    if handle then
        local output = handle:read("*a")
        handle:close()
        local generic_path, generic_name = nil, nil
        for line in output:gmatch("[^\n]+") do
            local sys_path, dev_name = line:match("^(%S+)%s+(.+)$")
            if sys_path and dev_name then
                local ev_num = sys_path:match("event(%d+)")
                if ev_num and dev_name:lower():find("avrcp") then
                    local dev_path = "/dev/input/event" .. ev_num
                    -- Prefer device-specific name (contains more than just "AVRCP")
                    if dev_name ~= "AVRCP" then
                        logger.warn("BtMediaControl: Found device-specific AVRCP evdev:",
                            dev_path, "name:", dev_name)
                        return dev_path, dev_name
                    else
                        generic_path = dev_path
                        generic_name = dev_name
                    end
                end
            end
        end
        -- Fall back to generic AVRCP device
        if generic_path then
            logger.warn("BtMediaControl: Found generic AVRCP evdev:",
                generic_path, "name:", generic_name)
            return generic_path, generic_name
        end
    end

    -- Method 2: check /proc/bus/input/devices for AVRCP / media keys.
    -- Blocks end at a blank line; KEY= usually appears after Handlers=.
    handle = io.popen("cat /proc/bus/input/devices 2>/dev/null")
    if handle then
        local output = handle:read("*a")
        handle:close()
        local current_name, current_handlers, current_key_bitmap = nil, nil, nil
        local function consider_block()
            if not current_name or not current_handlers then return nil end
            local lname = current_name:lower()
            local name_hit = lname:find("avrcp", 1, true)
                or lname:find("media key", 1, true)
                or lname:find("consumer control", 1, true)
                or lname:find("airpods", 1, true)
                or lname:find("beats", 1, true)
                or lname:find("headset", 1, true)
                or lname:find("headphone", 1, true)
            local key_hit = current_key_bitmap
                and (BtMediaControl._keyBitmapHasCode(current_key_bitmap, KEY_PLAYPAUSE)
                    or BtMediaControl._keyBitmapHasCode(current_key_bitmap, KEY_PLAYCD)
                    or BtMediaControl._keyBitmapHasCode(current_key_bitmap, KEY_PAUSECD)
                    or BtMediaControl._keyBitmapHasCode(current_key_bitmap, KEY_PLAY)
                    or BtMediaControl._keyBitmapHasCode(current_key_bitmap, KEY_PAUSE))
            if not (name_hit or key_hit) then return nil end
            local event_dev = current_handlers:match("(event%d+)")
            if not event_dev then return nil end
            local dev_path = "/dev/input/" .. event_dev
            logger.warn("BtMediaControl: Found media input:",
                dev_path, "name:", current_name,
                "name_hit=", name_hit and "yes" or "no",
                "key_hit=", key_hit and "yes" or "no")
            return dev_path, current_name
        end
        for line in (output .. "\n"):gmatch("([^\n]*)\n") do
            if line == "" then
                local path, name = consider_block()
                if path then return path, name end
                current_name, current_handlers, current_key_bitmap = nil, nil, nil
            else
                local name = line:match('^N: Name="(.-)"')
                if name then current_name = name end
                local handlers = line:match("^H: Handlers=(.*)")
                if handlers then current_handlers = handlers end
                local keys = line:match("^B: KEY=(.*)")
                if keys then current_key_bitmap = keys end
            end
        end
        local path, name = consider_block()
        if path then return path, name end
    end

    return nil, nil
end

--- Return true if a /proc/bus/input/devices KEY= bitmap includes keycode.
function BtMediaControl._keyBitmapHasCode(bitmap, keycode)
    if not bitmap or not keycode then return false end
    -- KEY= words are little-endian hex longs (native long width).  Use 32-bit
    -- words as a practical common case on Kindle ARM; also try 64-bit.
    local words = {}
    for hex in bitmap:gmatch("%x+") do
        table.insert(words, tonumber(hex, 16) or 0)
    end
    for _, bits_per_word in ipairs({32, 64}) do
        local idx = math.floor(keycode / bits_per_word) + 1
        local bit = keycode % bits_per_word
        local word = words[idx]
        if word and math.floor(word / (2 ^ bit)) % 2 == 1 then
            return true
        end
    end
    return false
end

--[[--
Try to open the AVRCP evdev device and merge media keys into the event map.
@param address string|nil  the Bluetooth device whose buttons to listen to
@param strict boolean      only that device's node (see _findNode)
@return boolean  true if an AVRCP device was found and opened
--]]
function BtMediaControl._tryEvdevApproach(address, strict)
    local dev_path, dev_name, identity = BtMediaControl._findNode(address, strict)
    if not dev_path then
        return false
    end
    local input = Device.input
    local opened = input and input.opened_devices
    local held = BtMediaControl._avrcp_evdev_path
    -- The node held, still listed open, and the same input device: keep it.
    -- An identity unknown on one side only is never taken for the same; with
    -- the input list unreadable on both (never on a Kobo) nothing tells them
    -- apart, so the node stays.
    if held == dev_path and identity == BtMediaControl._avrcp_identity
            and opened and opened[dev_path] then
        BtMediaControl._evdev_active = true
        return true
    end
    if held and not BtMediaControl._dropStaleNode(dev_path, identity) then
        -- It could not be closed and is still alive: keep listening to it.
        BtMediaControl._evdev_active = true
        return true
    end

    -- Opened by KOReader's own input system (Fern started with the headset
    -- linked). Its entry outlives the node: once the radio's sleep cycle
    -- removes it, the fd is dead ("No such device") but the path stays
    -- listed, so the headset's new node at that path is never read. Take the
    -- node over: close KOReader's entry (a dead fd's close clears it too) and
    -- open our own below, which the stale-node checks then follow. Only a
    -- headset's own AVRCP node: a remote or keyboard KOReader opened stays its.
    local is_avrcp = type(dev_name) == "string" and dev_name:lower():find("avrcp", 1, true)
    if opened and opened[dev_path] and input.close and is_avrcp then
        pcall(input.close, input, dev_path)
        if not opened[dev_path] then
            logger.warn("BtMediaControl: took the AVRCP node over from KOReader:", dev_path)
        end
    end
    -- Still listed: not a headset node, or the close was unavailable or
    -- failed, so keep listening through KOReader's fd.
    if opened and opened[dev_path] then
        logger.warn("BtMediaControl: AVRCP device already opened:", dev_path)
        BtMediaControl._mergeMediaKeyMap()
        BtMediaControl._avrcp_evdev_path = dev_path
        BtMediaControl._avrcp_identity = identity
        BtMediaControl._evdev_active = true
        BtMediaControl._evdev_opened_by_us = false
        return true
    end

    -- Open the evdev device
    if input and input.open then
        local ok, fd = pcall(input.open, input, dev_path)
        if ok and fd then
            logger.warn("BtMediaControl: Opened AVRCP evdev:", dev_path, "fd:", fd, identity)
            BtMediaControl._avrcp_evdev_path = dev_path
            BtMediaControl._avrcp_identity = identity
            BtMediaControl._evdev_active = true
            BtMediaControl._evdev_opened_by_us = true
            if address and dev_name then BtMediaControl._node_names[address] = dev_name end
            BtMediaControl._mergeMediaKeyMap()
            return true
        else
            logger.warn("BtMediaControl: Failed to open AVRCP device:", dev_path, fd)
        end
    end

    return false
end

-- Read without a child process (the watch checks it every few seconds).
BtMediaControl.INPUT_DEVICES = "/proc/bus/input/devices"
-- The AVRCP node name seen for each device address ("Speaker (AVRCP)").
BtMediaControl._node_names = {}

--- The kernel's input devices: { name, uniq, id ("input5"), path
--- ("/dev/input/event4") }, or nil when the list cannot be read.
function BtMediaControl._listInputNodes()
    local f = io.open(BtMediaControl.INPUT_DEVICES, "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    if not text then return nil end
    local nodes, cur = {}, {}
    for line in (text .. "\n\n"):gmatch("([^\n]*)\n") do
        if line == "" then
            if cur.name then nodes[#nodes + 1] = cur end
            cur = {}
        else
            cur.name = line:match('^N: Name="(.*)"%s*$') or cur.name
            cur.uniq = line:match("^U: Uniq=(%S*)") or cur.uniq
            cur.id = line:match("^S: Sysfs=.-/(input%d+)%s*$") or cur.id
            local handlers = line:match("^H: Handlers=(.*)")
            local ev = handlers and handlers:match("(event%d+)")
            if ev then cur.path = "/dev/input/" .. ev end
        end
    end
    return nodes
end

--- The kernel's input device behind an evdev node ("input5"); false when no
--- node is at that path; nil when unknown. A headset that reconnects gets a
--- new one, often at the same /dev/input path.
function BtMediaControl._nodeIdentity(dev_path)
    local nodes = BtMediaControl._listInputNodes()
    if not nodes then return nil end
    for _, n in ipairs(nodes) do
        if n.path == dev_path then return n.id end
    end
    return false
end

--[[--
The AVRCP node of the device at `address`: path, name, identity. It is the
node whose Uniq is the address, or whose name is the one seen for this
device before (or its saved name + " (AVRCP)"); a device never seen takes
the only device-specific node there is. Another headset's node is never
taken for it. Without `strict`, falls back to the first AVRCP node found.
--]]
function BtMediaControl._findNode(address, strict)
    local nodes = address and BtMediaControl._listInputNodes()
    if nodes then
        local want = address:lower()
        local learned = BtMediaControl._node_names[address]
        local saved
        local plugin = BtMediaControl._plugin
        if plugin and plugin.getSetting and plugin:getSetting("bt_device_addr") == address then
            local name = plugin:getSetting("bt_device_name")
            if type(name) == "string" and name ~= "" then saved = name .. " (AVRCP)" end
        end
        local specific = {}
        for _, n in ipairs(nodes) do
            if n.path and n.name and n.name ~= "AVRCP" and n.name:lower():find("avrcp", 1, true) then
                if (n.uniq and n.uniq:lower() == want) or n.name == learned or n.name == saved then
                    return n.path, n.name, n.id
                end
                specific[#specific + 1] = n
            end
        end
        if not learned and #specific == 1 then
            return specific[1].path, specific[1].name, specific[1].id
        end
    end
    if strict then return nil end
    local path, name = BtMediaControl._findAvrcpEvdevDevice()
    if not path then return nil end
    return path, name, BtMediaControl._nodeIdentity(path) or nil
end

--[[--
Forget the node we hold: the headset's node is now another one (a new input
device at the same path after the headset went away and came back, or a
different path), or its identity is unknown. When the node went away,
KOReader's input loop logged "No such device" and dropped the fd, but its
table still lists the path as open, so the next start took the dead fd for an
open node and the buttons stayed silent until Fern restarted. Returns false
when the held node could not be closed and is still alive (it is kept).
--]]
function BtMediaControl._dropStaleNode(dev_path, identity)
    local held = BtMediaControl._avrcp_evdev_path
    if not held then return true end
    local known = BtMediaControl._avrcp_identity
    local input = Device.input
    local opened = input and input.opened_devices
    -- Its node is gone, or another input device now has its path: the fd is dead.
    local now = BtMediaControl._nodeIdentity(held)
    local dead = now == false or (now ~= nil and known ~= nil and now ~= known)
    if opened and opened[held] and (BtMediaControl._evdev_opened_by_us or dead) then
        if input.close then pcall(input.close, input, held) end
        if opened[held] then
            if not dead then
                logger.warn("BtMediaControl: could not close the AVRCP node, keeping it:", held)
                return false
            end
            opened[held] = nil
        end
    end
    logger.warn("BtMediaControl: AVRCP node changed:", held, known, "->", dev_path, identity)
    BtMediaControl._avrcp_evdev_path = nil
    BtMediaControl._avrcp_identity = nil
    BtMediaControl._evdev_active = false
    BtMediaControl._evdev_opened_by_us = false
    BtMediaControl._last_sent_status = nil
    return true
end

--[[--
The active headphones connected again: open their own new button node (by
their address). It can appear a moment after the link, so a missing node is
retried a few times. Idempotent: the node already held stays, the key map is
installed once, and a newer call replaces an older one's retries. Only for the
plugin media control runs for; retries stop at a release, a stop, a sleep or a
book close.
--]]
BtMediaControl.REATTACH_TRIES = 6
BtMediaControl.REATTACH_DELAY_S = 2
function BtMediaControl._cancelReattach()
    local fn = BtMediaControl._reattach_fn
    BtMediaControl._reattach_token, BtMediaControl._reattach_fn = nil, nil
    if fn then UIManager:unschedule(fn) end
end

function BtMediaControl.reattach(plugin, address)
    if not plugin or plugin ~= BtMediaControl._plugin then return false end
    if Device.isAndroid and Device:isAndroid() then return false end
    BtMediaControl._cancelReattach()
    local token = {}
    BtMediaControl._reattach_token = token
    local tries = 0
    local function try()
        if BtMediaControl._reattach_token ~= token then return end
        if BtMediaControl._plugin ~= plugin or plugin._bt_suspended or plugin._bt_closed then
            BtMediaControl._cancelReattach()
            return
        end
        tries = tries + 1
        local ok, found = pcall(BtMediaControl._tryEvdevApproach, address, address ~= nil)
        if ok and found then
            BtMediaControl._reattach_token, BtMediaControl._reattach_fn = nil, nil
            logger.warn("BtMediaControl: buttons re-attached:", BtMediaControl._avrcp_evdev_path)
            return
        end
        if tries < BtMediaControl.REATTACH_TRIES then
            UIManager:scheduleIn(BtMediaControl.REATTACH_DELAY_S, try)
        else
            BtMediaControl._reattach_token, BtMediaControl._reattach_fn = nil, nil
            logger.warn("BtMediaControl: no button node after the reconnect")
        end
    end
    BtMediaControl._reattach_fn = try
    try()
    return true
end

--[[--
The watch's check, every few seconds while read-along is on: when the node of
the device at `address` is not the one held (a new input device, another
path, or nothing held), open it. Catches a power cycle between two checks and
a reconnect long after the loss was seen, or never seen. Reads one /proc file.
--]]
function BtMediaControl.checkNode(plugin, address)
    if not plugin or plugin ~= BtMediaControl._plugin or plugin._bt_suspended or plugin._bt_closed then
        return false
    end
    if BtMediaControl._reattach_token or (Device.isAndroid and Device:isAndroid()) then return false end
    local path, _, id = BtMediaControl._findNode(address, true)
    if not path then return false end
    local opened = Device.input and Device.input.opened_devices
    if path == BtMediaControl._avrcp_evdev_path and opened and opened[path]
            and (id == nil or id == BtMediaControl._avrcp_identity) then
        return false
    end
    logger.warn("BtMediaControl: button node of", address, "is new:", path, id)
    local ok, found = pcall(BtMediaControl._tryEvdevApproach, address, true)
    if ok and found then logger.warn("BtMediaControl: buttons re-attached:", path) end
    return ok and found or false
end

--[[--
Merge media key codes into KOReader's event_map and install
event_map_adapter + UIManager.event_handlers so media key presses
are dispatched directly to our handlers (like SleepCover / Power).

KOReader dispatch flow for adapter-mapped keys:
  evdev EV_KEY → event_map[code] → event_map_adapter[name](ev)
  → returns string → UIManager.event_handlers[string]()

This bypasses the widget tree (no onKeyPress needed) and gives us
reliable global handling regardless of what widget is focused.
--]]
function BtMediaControl._mergeMediaKeyMap()
    if not Device.input or not Device.input.event_map then return end
    if BtMediaControl._keys_installed then return end

    -- Save original map entries for restoration
    BtMediaControl._original_event_map = {}
    BtMediaControl._original_adapters = {}
    BtMediaControl._original_handlers = {}

    -- Step 1: Add key codes → names in event_map
    for keycode, event_name in pairs(BtMediaControl.MEDIA_KEY_MAP) do
        BtMediaControl._original_event_map[keycode] = Device.input.event_map[keycode]
        Device.input.event_map[keycode] = event_name
    end

    -- Step 2: Add event_map_adapter entries (convert press/release → string)
    -- The adapter function receives the raw ev and returns a string on press.
    local adapter = Device.input.event_map_adapter
    if adapter then
        for _, event_name in pairs(BtMediaControl.MEDIA_KEY_MAP) do
            if not BtMediaControl._original_adapters[event_name] then
                BtMediaControl._original_adapters[event_name] = adapter[event_name]
                adapter[event_name] = function(ev)
                    -- Only handle key press, ignore repeat/release
                    if Device.input:isEvKeyPress(ev) then
                        return event_name
                    end
                end
            end
        end
    end

    -- Step 3: Register UIManager.event_handlers for each media event name
    if UIManager.event_handlers then
        for _, event_name in pairs(BtMediaControl.MEDIA_KEY_MAP) do
            if not BtMediaControl._original_handlers[event_name] then
                BtMediaControl._original_handlers[event_name] = UIManager.event_handlers[event_name]
                UIManager.event_handlers[event_name] = function()
                    BtMediaControl._dispatchMediaEvent(event_name)
                end
            end
        end
    end

    BtMediaControl._keys_installed = true
    logger.warn("BtMediaControl: Media key map + adapters + handlers installed")
end

--[[--
Close the AVRCP evdev device we opened and forget it, keeping the key map,
the handlers and the plugin. Used before the radio goes off for sleep: the
node disappears with the link, and the wake reconnect creates a new one,
often at the same path, which start() or rescan() then opens afresh.
--]]
function BtMediaControl.releaseDevice()
    BtMediaControl._cancelReattach()
    local path = BtMediaControl._avrcp_evdev_path
    if path and Device.input and BtMediaControl._evdev_opened_by_us then
        pcall(Device.input.close, Device.input, path)
        logger.warn("BtMediaControl: Closed AVRCP evdev for sleep:", path)
    end
    BtMediaControl._avrcp_evdev_path = nil
    BtMediaControl._avrcp_identity = nil
    BtMediaControl._evdev_active = false
    BtMediaControl._evdev_opened_by_us = false
    BtMediaControl._last_sent_status = nil
end

--[[--
Close the AVRCP evdev device and restore event_map, adapters, and handlers.
--]]
function BtMediaControl._stopEvdev()
    BtMediaControl._cancelReattach()
    if BtMediaControl._avrcp_evdev_path and Device.input then
        if BtMediaControl._evdev_opened_by_us then
            pcall(Device.input.close, Device.input, BtMediaControl._avrcp_evdev_path)
            logger.warn("BtMediaControl: Closed AVRCP evdev:", BtMediaControl._avrcp_evdev_path)
        else
            logger.warn("BtMediaControl: Released AVRCP evdev (owned by KOReader):",
                BtMediaControl._avrcp_evdev_path)
        end
    end

    -- Restore everything we changed
    if BtMediaControl._keys_installed and Device.input then
        -- Restore event_map
        if BtMediaControl._original_event_map then
            for keycode, orig_val in pairs(BtMediaControl._original_event_map) do
                Device.input.event_map[keycode] = orig_val
            end
        end
        -- Restore event_map_adapter
        if BtMediaControl._original_adapters and Device.input.event_map_adapter then
            for name, orig_fn in pairs(BtMediaControl._original_adapters) do
                Device.input.event_map_adapter[name] = orig_fn
            end
        end
        -- Restore UIManager.event_handlers
        if BtMediaControl._original_handlers and UIManager.event_handlers then
            for name, orig_fn in pairs(BtMediaControl._original_handlers) do
                UIManager.event_handlers[name] = orig_fn
            end
        end
    end

    BtMediaControl._avrcp_evdev_path = nil
    BtMediaControl._avrcp_identity = nil
    BtMediaControl._evdev_active = false
    BtMediaControl._evdev_opened_by_us = false
    BtMediaControl._original_event_map = nil
    BtMediaControl._original_adapters = nil
    BtMediaControl._original_handlers = nil
    BtMediaControl._keys_installed = false
end

-- ── D-Bus polling fallback ───────────────────────────────────────────
-- If no evdev device exists, poll for AVRCP button events via D-Bus.
-- mtkbtd may expose a MediaControl1 or MediaPlayer1 interface that
-- reflects button presses from the connected headset.

function BtMediaControl._startDbusPolling()
    if BtMediaControl._dbus_polling_active then return end
    BtMediaControl._dbus_polling_active = true
    BtMediaControl._last_dbus_status = nil
    BtMediaControl._dbus_poll_count = 0

    BtMediaControl._pollDbusMediaControl()
end

function BtMediaControl._stopDbusPolling()
    BtMediaControl._dbus_polling_active = false
end

--[[--
Poll for AVRCP/MediaPlayer1 status changes via D-Bus.
Checks the connected device's MediaPlayer1 or MediaControl1 properties
for status changes that indicate headset button presses.
--]]
function BtMediaControl._pollDbusMediaControl()
    if not BtMediaControl._dbus_polling_active then return end

    local plugin = BtMediaControl._plugin
    if not plugin then
        BtMediaControl._dbus_polling_active = false
        return
    end

    -- The AVRCP evdev node exists only while a headset is connected.  Pick it
    -- up when it (re)appears instead of staying on D-Bus polling, which sees
    -- no key presses on the Kobo MTK stack. Probing scans /sys and /proc
    -- with two shells, so do it every third poll (about 6 s) rather than on
    -- every 2 s tick on a one-core device; the first tick still probes.
    BtMediaControl._dbus_poll_count = (BtMediaControl._dbus_poll_count or 0) + 1
    if BtMediaControl._dbus_poll_count % 3 == 1
            and BtMediaControl._tryEvdevApproach() then
        logger.warn("BtMediaControl: AVRCP evdev device appeared, leaving D-Bus polling")
        BtMediaControl._dbus_polling_active = false
        return
    end

    -- Look for MediaPlayer1 Status property on connected device, in the
    -- background (never waiting on bluetoothd on the UI thread).
    local ui = BtMediaControl._bt_ui
    if ui and ui.runInBackground and not BtMediaControl._dbus_query_running then
        BtMediaControl._dbus_query_running = true
        local started = ui.runInBackground(string.format(
            "dbus-send --system --print-reply --reply-timeout=1500 --dest=%s / "
            .. "org.freedesktop.DBus.ObjectManager.GetManagedObjects", DBUS_DEST), 3, function(output)
            BtMediaControl._dbus_query_running = nil
            if not BtMediaControl._dbus_polling_active then return end
            local status = BtMediaControl._parseDbusStatus(output)
            if status and BtMediaControl._last_dbus_status
                    and status ~= BtMediaControl._last_dbus_status then
                -- Status changed — headset button was pressed
                logger.warn("BtMediaControl: D-Bus status changed:",
                    BtMediaControl._last_dbus_status, "→", status)
                BtMediaControl._handleDbusStatusChange(status)
            end
            if status then
                BtMediaControl._last_dbus_status = status
            end
        end)
        if not started then BtMediaControl._dbus_query_running = nil end
    end

    -- Reschedule polling (2s interval — low overhead)
    if BtMediaControl._dbus_polling_active then
        UIManager:scheduleIn(2.0, BtMediaControl._pollDbusMediaControl)
    end
end

--- The status the old shell filter found: the first line mentioning
--- "status" within a MediaPlayer1 line and the two after it
--- (grep -A2 MediaPlayer1 | grep -i status | head -1), its string value.
function BtMediaControl._parseDbusStatus(output)
    local left = 0
    for line in ((output or "") .. "\n"):gmatch("([^\n]*)\n") do
        if line:find("MediaPlayer1", 1, true) then left = 3 end
        if left > 0 then
            left = left - 1
            if line:lower():find("status", 1, true) then return line:match('string "(%w+)"') end
        end
    end
    return nil
end

--[[--
Handle a status change detected via D-Bus polling.
--]]
function BtMediaControl._handleDbusStatusChange(new_status)
    local plugin = BtMediaControl._plugin
    if not plugin then return end

    -- These mirror the reported state, so they must stay directional: a
    -- "paused" report while we are already paused must not resume playback
    -- the way a single-button toggle would.
    if new_status == "paused" then
        BtMediaControl._dispatchMediaEvent("MediaPause", { from_status = true })
    elseif new_status == "playing" then
        BtMediaControl._dispatchMediaEvent("MediaPlay", { from_status = true })
    elseif new_status == "stopped" then
        BtMediaControl._dispatchMediaEvent("MediaStop")
    end
end

-- ── Event dispatch ───────────────────────────────────────────────────

--[[--
Dispatch a media event to the plugin.
@param event_name string  One of "MediaPlayPause", "MediaPlay", "MediaPause",
                          "MediaStop", "MediaNext", "MediaPrev"
@param opts table|nil  from_status: the event mirrors a reported state, so
                       Kobo must not turn it into a toggle.
--]]
function BtMediaControl._dispatchMediaEvent(event_name, opts)
    local plugin = BtMediaControl._plugin
    if not plugin then return end

    logger.warn("BtMediaControl: Dispatching media event:", event_name)

    -- Kobo (mtkbtd): every AirPods stem press arrives as KEY_PLAYCD, since
    -- the headset is never told we are playing and so always asks to play.
    -- Treat play / pause as one toggle so the same press can also pause.
    -- Status-change events are excluded: those mirror a state, so pausing
    -- an already-paused player must stay a no-op.
    -- Speakers may send Stop from their play/pause button: on Kobo it toggles
    -- too, so it can pause (and resume) instead of ending the session.
    if Device:isKobo() and not (opts and opts.from_status)
            and (event_name == "MediaPlay" or event_name == "MediaPause" or event_name == "MediaStop") then
        logger.warn("BtMediaControl: Kobo play/pause key treated as a toggle:", event_name)
        event_name = "MediaPlayPause"
    end

    -- Determine which controller is active: media_sync (audio files) or
    -- sync_controller (TTS).  media_sync takes priority when it is not stopped.
    local media_active = plugin.media_sync and plugin.media_sync.state ~= "stopped"
    local tts_active = not media_active and plugin.sync_controller
        and (plugin.sync_controller:isPlaying() or plugin.sync_controller:isPaused())

    if event_name == "MediaPlayPause" then
        if media_active then
            if plugin.media_sync.state == "playing" then
                plugin:pauseReadAlong()
            elseif plugin.media_sync.state == "paused" then
                plugin:resumeReadAlong()
            end
        elseif tts_active then
            if plugin.sync_controller:isPlaying() then
                plugin:pauseReadAlong()
            elseif plugin.sync_controller:isPaused() then
                plugin:resumeReadAlong()
            end
        end
    elseif event_name == "MediaPlay" then
        if media_active then
            if plugin.media_sync.state == "paused" then
                plugin:resumeReadAlong()
            end
        elseif plugin.sync_controller and plugin.sync_controller:isPaused() then
            plugin:resumeReadAlong()
        end
    elseif event_name == "MediaPause" then
        if media_active then
            if plugin.media_sync.state == "playing" then
                plugin:pauseReadAlong()
            end
        elseif plugin.sync_controller and plugin.sync_controller:isPlaying() then
            plugin:pauseReadAlong()
        end
    elseif event_name == "MediaStop" then
        plugin:stopReadAlong()
    elseif event_name == "MediaNext" or event_name == "MediaPrev" then
        local ok, err = pcall(plugin["on" .. event_name], plugin)
        if not ok then logger.warn("BtMediaControl: headphone skip failed:", err) end
    elseif event_name == "MediaFastForward" then
        if media_active then
            local ok, err = pcall(BtMediaControl._skipLikeOnScreen, plugin, "forward")
            if not ok then logger.warn("BtMediaControl: headphone skip failed:", err) end
        elseif tts_active then
            plugin.sync_controller:nextSentence()
        end
    elseif event_name == "MediaRewind" then
        if media_active then
            local ok, err = pcall(BtMediaControl._skipLikeOnScreen, plugin, "back")
            if not ok then logger.warn("BtMediaControl: headphone skip failed:", err) end
        elseif tts_active then
            plugin.sync_controller:prevSentence()
        end
    elseif event_name == "MediaVolumeUp" or event_name == "MediaVolumeDown" then
        -- One step through the player's volume path, as its ♪ buttons do.
        local bar = media_active and plugin.media_sync.playback_bar
        if bar and bar.on_volume and bar._applyVolume then
            bar:_applyVolume(event_name == "MediaVolumeUp" and 10 or -10)
        end
    end
end

--[[--
Seek the way a tap on the minified player's Back / Skip control does: the
same handler (AudiobookPlayer:onSkipBack / onSkipForward) and the same
seconds (AudiobookPlayer:_cornerSkipSeconds, i.e. the "corner_skip_back" /
"corner_skip_forward" settings), read at press time so a changed setting
applies at once.  A tap is ignored while the player shows its loading
state, so the button is too.  Without a player bar, seek media_sync
directly with the same setting.
@param direction "back"|"forward"
--]]
function BtMediaControl._skipLikeOnScreen(plugin, direction)
    local media_sync = plugin.media_sync
    if not media_sync then return end
    local bar = media_sync.playback_bar
    if bar and bar._cornerSkipSeconds then
        if bar._loading_text then
            logger.warn("BtMediaControl: skip ignored while loading:", direction)
            return
        end
        local seconds = bar:_cornerSkipSeconds(direction)
        logger.warn("BtMediaControl: headphone skip", direction, seconds)
        if direction == "back" then
            bar:onSkipBack(seconds)
        else
            bar:onSkipForward(seconds)
        end
        return
    end
    -- Same rule as AudiobookPlayer:_cornerSkipSeconds (15 or 30, default 15).
    local seconds = plugin.getSetting
        and plugin:getSetting("corner_skip_" .. direction, 15) == 30 and 30 or 15
    logger.warn("BtMediaControl: headphone skip (no bar)", direction, seconds)
    if direction == "back" then
        media_sync:skipBack(seconds)
    else
        media_sync:skipForward(seconds)
    end
end


-- ── Kindle AVRCP (AirPods stem / headset buttons) ────────────────────
-- Kindle uses Lab126 btfd/Bluedroid, not BlueZ.  There is often no
-- "(AVRCP)" evdev node.  We:
--   1) advertise playback state via `btui` when available (AVRCP TG),
--   2) periodically rescan /dev/input for media-key devices,
--   3) poll lipc for playermgr / btfd hints that a remote command arrived.

function BtMediaControl._startKindleAvrcpSupport()
    if BtMediaControl._kindle_avrcp_active then return end
    BtMediaControl._kindle_avrcp_active = true
    BtMediaControl._kindleAdvertisePlaybackState("paused")
    BtMediaControl._startKindleLipcEventWatch()
    BtMediaControl._pollKindleAvrcp()
end

function BtMediaControl._stopKindleAvrcpSupport()
    BtMediaControl._kindle_avrcp_active = false
    BtMediaControl._stopKindleLipcEventWatch()
end

-- PW11 / Lab126 Bluedroid never creates an AVRCP evdev node. Headset stem
-- clicks still land on playermgr / audiomgrd / btfd as LIPC events (Pause,
-- Play, Stop). Watch those in the background and treat them as toggles.
local KINDLE_AVRCP_LOG = "/tmp/abk-kindle-avrcp.log"
local KINDLE_LIPC_WATCH = {
    "com.lab126.playermgr",
    "com.lab126.audiomgrd",
    "com.lab126.btfd",
    "com.lab126.acsbt",
}

local function kindleLipcPidFile(svc)
    return "/tmp/abk_lipc_" .. svc:gsub("%.", "_") .. ".pid"
end

function BtMediaControl._startKindleLipcEventWatch()
    if BtMediaControl._kindle_lipc_watch_started then return end
    BtMediaControl._kindle_lipc_watch_started = true
    os.execute("rm -f " .. KINDLE_AVRCP_LOG)
    os.execute("touch " .. KINDLE_AVRCP_LOG)
    for _, svc in ipairs(KINDLE_LIPC_WATCH) do
        -- Background the watcher and record its pid. Killing a wrapper shell
        -- would orphan lipc-wait-event across sessions, so stop() and the
        -- startup sweep (main.lua) both work from these pidfiles instead.
        os.execute(string.format(
            "lipc-wait-event -m %s '*' >> %s 2>/dev/null & echo $! > %s",
            svc, KINDLE_AVRCP_LOG, kindleLipcPidFile(svc)))
    end
    BtMediaControl._kindle_avrcp_log_pos = 0
    logger.warn("BtMediaControl: Kindle LIPC AVRCP watch started")
end

function BtMediaControl._stopKindleLipcEventWatch()
    if not BtMediaControl._kindle_lipc_watch_started then return end
    BtMediaControl._kindle_lipc_watch_started = false
    for _, svc in ipairs(KINDLE_LIPC_WATCH) do
        local pid_file = kindleLipcPidFile(svc)
        local f = io.open(pid_file, "r")
        if f then
            local pid = tonumber(f:read("*l"))
            f:close()
            if pid and pid > 1 then
                os.execute(string.format("kill -9 %d 2>/dev/null", pid))
            end
            os.remove(pid_file)
        end
    end
end

function BtMediaControl._consumeKindleLipcEvents()
    local f = io.open(KINDLE_AVRCP_LOG, "r")
    if not f then return end
    f:seek("set", BtMediaControl._kindle_avrcp_log_pos or 0)
    local chunk = f:read("*a") or ""
    BtMediaControl._kindle_avrcp_log_pos = f:seek()
    f:close()
    if chunk == "" then return end
    local now = os.time()
    for line in chunk:gmatch("[^\n]+") do
        -- Ignore our own status chatter and volume / connection noise.
        if line:find("audioOutput", 1, true)
            or line:find("speakerVolume", 1, true)
            or line:find("ListConnected", 1, true) then
            -- skip
        else
            local ev = line:lower()
            -- Frontier patterns so "paused", "playing" and "InPlayback"
            -- never read as bare pause / play commands.
            local is_pause = ev:find("%f[%a]pause%f[%A]")
            local is_play = ev:find("%f[%a]play%f[%A]")
                or ev:find("%f[%a]playparameter%f[%A]")
            local is_stop = ev:find("%f[%a]stop%f[%A]")
            local is_next = ev:find("%f[%a]next%f[%A]") or ev:find("forward", 1, true)
            local is_prev = ev:find("%f[%a]prev%f[%A]") or ev:find("backward", 1, true)
            if is_pause or is_play or is_stop or is_next or is_prev then
                if BtMediaControl._kindle_avrcp_debounce
                    and (now - BtMediaControl._kindle_avrcp_debounce) < 1 then
                    logger.warn("BtMediaControl: Kindle LIPC debounce", line)
                else
                    BtMediaControl._kindle_avrcp_debounce = now
                    logger.warn("BtMediaControl: Kindle LIPC AVRCP", line)
                    if is_next then
                        BtMediaControl._dispatchMediaEvent("MediaNext")
                    elseif is_prev then
                        BtMediaControl._dispatchMediaEvent("MediaPrev")
                    else
                        -- Stem clicks on Soundcore / AirPods are one button:
                        -- treat Play, Pause, and Stop as a toggle.
                        BtMediaControl._dispatchMediaEvent("MediaPlayPause")
                    end
                end
            end
        end
    end
end

function BtMediaControl._btuiAvailable()
    if BtMediaControl._btui_checked then
        return BtMediaControl._btui_path ~= nil
    end
    BtMediaControl._btui_checked = true
    local h = io.popen("command -v btui 2>/dev/null; ls /usr/bin/btui 2>/dev/null")
    if not h then return false end
    local out = h:read("*a") or ""
    h:close()
    local path = out:match("(/[^\n]+btui)")
    BtMediaControl._btui_path = path
    return path ~= nil
end

--- Best-effort AVRCP target state via Amazon's btui test UI (menu 33).
--- 1=stopped 2=paused 3=playing
function BtMediaControl._kindleAdvertisePlaybackState(status)
    if not BtMediaControl._btuiAvailable() then return end
    local state = ({ playing = 3, paused = 2, stopped = 1 })[status] or 1
    -- btui is an interactive menu; feed "33" (UpdatePlayBackState) + value + quit.
    local cmd = string.format(
        "( printf '33\\n%d\\n0\\n' | timeout 2 %s ) >/dev/null 2>&1 &",
        state, BtMediaControl._btui_path or "btui")
    os.execute(cmd)
    logger.warn("BtMediaControl: Kindle btui UpdatePlayBackState", state, "(", status, ")")
end

function BtMediaControl._pollKindleAvrcp()
    if not BtMediaControl._kindle_avrcp_active then return end

    -- Late-appearing media input nodes after AirPods reconnect.
    local scans = (BtMediaControl._kindle_evdev_scans or 0) + 1
    BtMediaControl._kindle_evdev_scans = scans
    if not BtMediaControl._evdev_active and scans % 4 == 0 then
        if BtMediaControl._tryEvdevApproach() then
            logger.warn("BtMediaControl: Kindle media input appeared on rescan")
        end
    end

    BtMediaControl._consumeKindleLipcEvents()

    -- Some firmwares toggle playermgr InPlayback when the headset sends AVRCP.
    local h = io.popen("lipc-get-prop com.lab126.playermgr InPlayback 2>/dev/null")
    if h then
        local v = (h:read("*a") or ""):match("(%d+)")
        h:close()
        if v then
            local n = tonumber(v)
            if BtMediaControl._last_kindle_inplayback ~= nil
                    and n ~= BtMediaControl._last_kindle_inplayback then
                logger.warn("BtMediaControl: playermgr InPlayback",
                    BtMediaControl._last_kindle_inplayback, "→", n)
                if n == 0 then
                    BtMediaControl._dispatchMediaEvent("MediaPause")
                elseif n == 1 then
                    BtMediaControl._dispatchMediaEvent("MediaPlay")
                end
            end
            BtMediaControl._last_kindle_inplayback = n
        end
    end

    if BtMediaControl._kindle_avrcp_active then
        -- LIPC events land in the log from background waiters; a 0.4 s poll
        -- keeps stem clicks responsive without busy-waiting.
        UIManager:scheduleIn(0.4, BtMediaControl._pollKindleAvrcp)
    end
end

-- ══════════════════════════════════════════════════════════════════════
-- SENDING FEEDBACK TO BT DEVICE
-- ══════════════════════════════════════════════════════════════════════

--[[--
Send playback status update to the connected BT device.

Kobo's mtkbtd exposes MediaTransport1 (not MediaPlayer1), so we update
the transport State property.  Some headsets reflect this as a status
indicator or voice prompt.

On Kindle, advertise via btui UpdatePlayBackState so AirPods treat us as
an AVRCP target (required for stem play/pause to generate events).

@param status string  "playing", "paused", or "stopped"
--]]
function BtMediaControl.sendPlaybackStatus(status)
    if BtMediaControl._last_sent_status == status then return end
    BtMediaControl._last_sent_status = status

    if Device.isAndroid and Device:isAndroid() then
        local session = BtMediaControl._android_session
        if session then
            local playing = (status == "playing")
            local pos_ms = 0
            local plugin = BtMediaControl._plugin
            if plugin and plugin.media_sync and plugin.media_sync.media_engine then
                pcall(function()
                    pos_ms = math.floor((plugin.media_sync.media_engine:getPosition() or 0) * 1000)
                end)
            end
            if status == "stopped" then
                pcall(function() session:stopSession() end)
                BtMediaControl._android_session_started = false
            else
                -- startSession once; repeated start() re-requested audio focus
                -- and contributed to AirPods resume dying after ~0.5s.
                if not BtMediaControl._android_session_started then
                    pcall(function() session:startSession("Audiobook", "") end)
                    BtMediaControl._android_session_started = true
                end
                pcall(function() session:setPlaying(playing, pos_ms) end)
            end
        end
        return
    end

    if Device.isKindle and Device:isKindle() then
        BtMediaControl._kindleAdvertisePlaybackState(status)
        return
    end

    -- Map our status names to MediaTransport1 State values
    -- MediaTransport1 uses: "idle", "pending", "active"
    local state_map = {
        playing = "active",
        paused  = "pending",
        stopped = "idle",
    }
    local state = state_map[status] or "idle"

    -- Both D-Bus calls run in the background: a pause (an output loss among
    -- them) never waits on bluetoothd. Only the latest status is sent.
    local ui = BtMediaControl._bt_ui
    if not (ui and ui.runInBackground) then return end
    BtMediaControl._status_seq = (BtMediaControl._status_seq or 0) + 1
    local seq = BtMediaControl._status_seq
    ui.runInBackground(string.format(
        "dbus-send --system --print-reply --reply-timeout=2000 --dest=%s / "
        .. "org.freedesktop.DBus.ObjectManager.GetManagedObjects", DBUS_DEST), 3, function(output)
        if BtMediaControl._status_seq ~= seq then return end
        local transport_path = BtMediaControl._parseTransportPath(output)
        if not transport_path then
            logger.dbg("BtMediaControl: No MediaTransport1 path found, cannot send status")
            return
        end
        os.execute(string.format(
            'dbus-send --system --print-reply --reply-timeout=2000 --dest=%s %s '
            .. 'org.freedesktop.DBus.Properties.Set '
            .. 'string:"org.bluez.MediaTransport1" '
            .. 'string:"State" variant:string:"%s" >/dev/null 2>&1 </dev/null &',
            DBUS_DEST, transport_path, state))
        logger.dbg("BtMediaControl: Sent transport state:", state, "(", status, ") to", transport_path)
    end)
end

--[[--
Send track metadata to the connected BT device.
Note: Requires a registered MediaPlayer via org.bluez.Media1.RegisterPlayer,
which is not yet implemented. This is a stub for future use.

@param title string     Track title (e.g. sentence or book title)
@param artist string    Artist (e.g. "TTS" or book author)
@param duration number  Duration in milliseconds (optional)
--]]
function BtMediaControl.sendTrackMetadata(title, artist, duration)
    -- MediaPlayer1 registration would be needed to push track metadata.
    -- For now just log it; a future version can use Media1.RegisterPlayer.
    logger.dbg("BtMediaControl: Track metadata (not yet sent):",
        title and title:sub(1, 60) or "(nil)")
end

--[[--
The D-Bus object path of the first MediaTransport1 in a GetManagedObjects
reply, or nil. On Kobo mtkbtd this is typically
/org/bluez/hci0/dev_XX_XX_XX_XX_XX_XX/fd0. Read fresh for every status: a
reconnect can bring a new transport object.
--]]
function BtMediaControl._parseTransportPath(output)
    local current_path
    for line in (output or ""):gmatch("[^\n]+") do
        local path = line:match('object path "(.-)"')
        if path then
            current_path = path
        end
        if current_path and line:find("MediaTransport1", 1, true) then
            return current_path:match("^[%w/_]+$")
        end
    end
    return nil
end

--[[--
Re-scan for the AVRCP evdev device.
Call this after a BT device connects — the AVRCP input device may
appear asynchronously after the A2DP connection is established.
--]]
function BtMediaControl.rescan()
    if BtMediaControl._evdev_active then return end  -- already have a device

    local found = BtMediaControl._tryEvdevApproach(BtMediaControl._activeAddress(BtMediaControl._plugin))
    if found then
        logger.warn("BtMediaControl: AVRCP evdev device found on rescan")
    end
end

return BtMediaControl
