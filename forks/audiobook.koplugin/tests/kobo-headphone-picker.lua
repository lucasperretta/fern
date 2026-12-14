-- Headphone picker: every controller transition and every invalidation race.
-- LuaJIT, host only: Bluetooth, PulseAudio and widgets are stubs. A pass here
-- says nothing about real headphones or e-ink; those need hardware checks.
-- Usage: luajit tests/kobo-headphone-picker.lua <plugin dir>
local root = assert(arg[1], "pass the plugin directory") .. "/"
local noop = function() end
local passed = 0
local function pass(name)
    passed = passed + 1
    print("PASS " .. name)
end

-- ── Part 1: the pure controller ─────────────────────────────────────────
local Picker = dofile(root .. "headphonepicker.lua")

local function controller(opts)
    local log = { renders = {}, closes = {}, connects = {}, scans = {}, cancel_connect = 0, cancel_scan = 0 }
    local devices = opts and opts.devices or {
        { name = "AirPods Max", address = "AA:00:00:00:00:01", paired = true },
        { name = "AirPods Pro", address = "AA:00:00:00:00:02", paired = true },
    }
    local valid = true
    local p = Picker.new{
        queued = not (opts and opts.manual),
        list = function() return devices end,
        valid = function() return valid end,
        connect = function(dev, report) log.connects[#log.connects + 1] = { dev = dev, report = report } end,
        cancel_connect = function() log.cancel_connect = log.cancel_connect + 1 end,
        scan = function(report) log.scans[#log.scans + 1] = report end,
        cancel_scan = function() log.cancel_scan = log.cancel_scan + 1 end,
        on_close = function(reason, was) log.closes[#log.closes + 1] = reason .. "<" .. was end,
        render = function(pk) log.renders[#log.renders + 1] = pk.state end,
    }
    return p, log, devices, function(v) valid = v end
end

do -- open → choose with rows, select → connecting → stereo confirmed closes once
    local p, log, devices = controller()
    p:open()
    assert(p.state == "choose" and #p.devices == 2)
    assert(p:select(devices[1]))
    assert(p.state == "connecting" and p.selected == devices[1])
    assert(not p:select(devices[2]), "a second row is ignored while connecting")
    assert(not p:scan(), "scan is disabled while an attempt is active")
    assert(#log.connects == 1)
    assert(log.connects[1].report(true) == true)
    assert(p.state == "closed" and log.closes[1] == "connected<connecting")
    assert(log.connects[1].report(true) == false, "duplicate completion ignored")
    assert(log.connects[1].report(false, "late") == false)
    assert(#log.closes == 1 and log.cancel_connect == 0)
    pass("choose → connecting → connected closes exactly once; repeated completions ignored")
end

do -- failure keeps the dialog with the observed error; Retry and Choose another
    local p, log, devices = controller()
    p:open()
    p:select(devices[1])
    log.connects[1].report(false, "Stereo audio unavailable. Try Bluetooth again.")
    assert(p.state == "failed" and p.failure:find("Stereo audio unavailable", 1, true))
    assert(#log.closes == 0, "failure does not close the picker")
    assert(p:retry() and p.state == "connecting" and p.selected == devices[1] and #log.connects == 2)
    assert(log.connects[1].report(true) == false, "the first attempt's late success is stale after Retry")
    assert(p.state == "connecting")
    log.connects[2].report(false, "again")
    assert(p:chooseAnother() and p.state == "choose" and p.failure == nil)
    assert(log.connects[2].report(true) == false, "a failed attempt cannot later succeed")
    assert(p:select(devices[2]) and p.selected == devices[2])
    log.connects[3].report(true)
    assert(p.state == "closed" and log.closes[1] == "connected<connecting")
    pass("failed keeps the dialog; Retry reuses the pair; Choose another returns to the list")
end

do -- a refused pairing keeps its kind for the view; the next attempt clears it
    local p, log, devices = controller()
    p:open()
    p:select(devices[1])
    log.connects[1].report(false, "Put the device in pairing mode, then tap Retry.", "pairing")
    assert(p.state == "failed" and p.failure_kind == "pairing", "the failure kind reaches the view")
    assert(p:retry() and p.failure == nil and p.failure_kind == nil, "Retry clears the previous failure and its kind")
    log.connects[2].report(false, "Stereo audio unavailable.")
    assert(p.state == "failed" and p.failure_kind == nil, "an audio failure has no pairing kind")
    assert(p:retry())
    log.connects[3].report(false, "x", "pairing")
    assert(p.failure_kind == "pairing")
    assert(p:chooseAnother() and p.failure_kind == nil, "Choose another clears the kind")
    pass("a pairing failure keeps its kind; Retry and Choose another clear it")
end

do -- power failure from an attempt, from a scan, and as the initial state
    local p, log, devices = controller()
    p:open()
    p:select(devices[1])
    log.connects[1].report(false, "Could not turn Bluetooth on.", "power")
    assert(p.state == "power" and not p:retry() and not p:select(devices[1]))
    p:cancel()
    assert(p.state == "closed" and log.closes[1] == "cancel<power")

    p, log = controller()
    p:open()
    assert(p:scan() and p.state == "scanning")
    log.scans[1](false, "Could not turn Bluetooth on.", "power")
    assert(p.state == "power")

    p, log = controller()
    p:open("power", "Could not turn Bluetooth on.")
    assert(p.state == "power" and p.failure and #p.devices == 0)
    assert(not p:scan() and not p:select({ address = "x" }))
    pass("radio power failure shows the power state from connect, scan and entry")
end

do -- scan: list refresh, Back, scan failure, and select disabled while scanning
    local p, log, devices = controller({ devices = {} })
    p:open()
    assert(p.state == "choose" and #p.devices == 0)
    assert(p:scan())
    assert(not p:scan(), "repeated scan refused")
    assert(not p:select({ address = "AA" }), "no connection while scanning")
    devices[1] = { name = "Wireless headphones", address = "BB:00:00:00:00:01", paired = false }
    assert(log.scans[1](true))
    assert(p.state == "choose" and #p.devices == 1)
    assert(log.scans[1](true) == false, "duplicate scan completion ignored")
    p:scan()
    assert(p:back() and p.state == "choose" and log.cancel_scan == 1)
    assert(log.scans[2](true) == false, "scan result after Back ignored")
    p:scan()
    log.scans[3](false, "Could not scan for devices. Try again.")
    assert(p.state == "choose" and p.scan_failure)
    p:scan()
    p:cancel()
    assert(log.cancel_scan == 2 and log.closes[1] == "cancel<scanning")
    assert(log.scans[4](true) == false)
    pass("scan returns to discovered devices; Back and Cancel stop discovery; late results ignored")
end

do -- invalidation races from every non-terminal state
    for _, from in ipairs({ "choose", "connecting", "failed", "scanning", "power" }) do
        for _, reason in ipairs({ "cancel", "superseded", "closed", "off", "suspend" }) do
            local p, log, devices = controller()
            p:open(from == "power" and "power" or nil)
            if from == "connecting" or from == "failed" then p:select(devices[1]) end
            if from == "failed" then log.connects[1].report(false, "x") end
            if from == "scanning" then p:scan() end
            assert(p.state == from, from)
            if reason == "cancel" then p:cancel() else p:invalidate(reason) end
            assert(p.state == "closed" and #log.closes == 1, from .. "/" .. reason)
            assert(log.cancel_connect == (from == "connecting" and 1 or 0))
            assert(log.cancel_scan == (from == "scanning" and 1 or 0))
            if log.connects[1] then
                assert(log.connects[1].report(true) == false, "late success after " .. reason)
            end
            if log.scans[1] then assert(log.scans[1](true) == false) end
            assert(not p:invalidate("again") and #log.closes == 1, "close is idempotent")
            assert(not p:select(devices[1]) and not p:retry() and not p:scan())
        end
    end
    pass("cancel, newer request, close, Off and suspend invalidate every state; late results never act")
end

do -- a stale queued request cannot start a new attempt
    local p, log, devices, setValid = controller()
    p:open()
    p:select(devices[1])
    log.connects[1].report(false, "x")
    setValid(false)
    assert(not p:retry() and p.state == "closed" and log.closes[1] == "stale<failed")
    assert(#log.connects == 1)
    p, log, devices, setValid = controller({ manual = true })
    p:open()
    setValid(false)
    assert(p:select(devices[1]), "manual entry has no queued sentence to go stale")
    pass("Retry keeps the sentence only while its book and action stay valid")
end

do -- headphones ready elsewhere: close as a pick from every open state, stopping scan or attempt first
    for _, from in ipairs({ "choose", "scanning", "pairing", "connecting", "failed", "power" }) do
        local p, log, devices = controller({ devices = {
            { name = "AirPods Max", address = "AA:00:00:00:00:01", paired = true },
            { name = "New headphones", address = "BB:00:00:00:00:09", paired = false },
        } })
        p:open(from == "power" and "power" or nil)
        if from == "scanning" then p:scan() end
        if from == "pairing" then p:select(devices[2]) end
        if from == "connecting" or from == "failed" then p:select(devices[1]) end
        if from == "failed" then log.connects[1].report(false, "x") end
        assert(p.state == from, from)
        local ready = from == "connecting" and "AA:00:00:00:00:03" or "aa:00:00:00:00:01"
        assert(p:ready(ready) == true, from)
        assert(p.state == "closed" and p.close_reason == "connected" and log.closes[1] == "connected<" .. from)
        assert(log.cancel_connect == ((from == "pairing" or from == "connecting") and 1 or 0), from)
        assert(log.cancel_scan == (from == "scanning" and 1 or 0), from)
        assert(not p:ready(ready) and #log.closes == 1, "ready closes once")
        if log.connects[1] then assert(log.connects[1].report(true) == false, "late attempt result ignored") end
        if log.scans[1] then assert(log.scans[1](true) == false, "late scan result ignored") end
    end
    -- The pair already being connected finishes on its own path.
    local p, log, devices = controller()
    p:open()
    p:select(devices[1])
    assert(p:ready("AA:00:00:00:00:01") == false and p.state == "connecting" and log.cancel_connect == 0)
    assert(log.connects[1].report(true) and log.closes[1] == "connected<connecting" and #log.closes == 1)
    -- Manual entry has no sentence to start; a stale sentence closes instead.
    p, log = controller({ manual = true })
    p:open()
    assert(p:ready("AA:00:00:00:00:01") == false and p.state == "choose" and #log.closes == 0)
    local setValid
    p, log, devices, setValid = controller()
    p:open()
    setValid(false)
    assert(p:ready("AA:00:00:00:00:01") == false and log.closes[1] == "stale<choose")
    pass("ready headphones close the queued picker from every state; same pair, manual entry and stale sentence excluded")
end

-- ── Part 2: main.lua + btui.lua with a stub Bluetooth manager ───────────
local clock, queue, shown, events
local UI = {
    scheduleIn = function(_, delay, fn)
        local event = { at = clock + delay, run = fn }
        for i, pending in ipairs(queue) do
            if pending.at > event.at then
                table.insert(queue, i, event)
                return
            end
        end
        queue[#queue + 1] = event
    end,
    unschedule = noop,
    tickAfterNext = function(self, fn) self:scheduleIn(0, fn) end,
    show = function(_, widget)
        shown[#shown + 1] = widget
        events[#events + 1] = "show " .. (widget.text or (widget.picker and "picker") or "?")
    end,
    close = function(_, widget)
        for i = #shown, 1, -1 do if shown[i] == widget then table.remove(shown, i) end end
        events[#events + 1] = "close " .. (widget.text or (widget.picker and "picker") or "?")
        if widget.dismiss_callback then widget.dismiss_callback() end
    end,
    forceRePaint = function() events[#events + 1] = "repaint" end,
    setDirty = noop,
    topdown_widgets_iter = function() return function() end end,
}
local function advance(seconds)
    local until_time = clock + (seconds or 0)
    while queue[1] and queue[1].at <= until_time do
        local event = table.remove(queue, 1)
        clock = event.at
        event.run()
    end
    clock = until_time
end

local Device = { model = "Kobo_monza", isKobo = function() return true end, isAndroid = function() return false end,
    hasKeys = function() return false end }
local message = { new = function(_, o) return o end }
package.loaded.device = Device
package.loaded.logger = { warn = noop, dbg = noop, info = noop }
package.loaded.audiobook_gettext = function(s) return s end
package.loaded["ui/widget/container/widgetcontainer"] = { extend = function(_, o) return o end }
package.loaded["ui/uimanager"] = UI
package.loaded["ui/time"] = { now = function() return clock end, s = function(s) return s end }
package.loaded["ui/widget/infomessage"] = message
package.loaded["ui/widget/buttondialog"] = message
package.loaded["ffi/util"] = { template = function(s, v) return (s:gsub("%%1", v)) end }

local App = dofile(root .. "main.lua")
local function bind(fn, key, value)
    for i = 1, 60 do
        local name = debug.getupvalue(fn, i)
        if name == key then debug.setupvalue(fn, i, value); return end
        if not name then break end
    end
    error("missing test binding: " .. key)
end
bind(App._startReaderAudiobook, "UIManager", UI)
bind(App._startReaderAudiobook, "InfoMessage", message)
bind(App.onSuspend, "Device", Device)

local A, B = "AA:00:00:00:00:01", "AA:00:00:00:00:02"
local bt, state, plugin, ui, doc, starts

local function newBt()
    state = { powered = true, routes = {}, restores = {}, cancels = 0, discovery = 0, stops = 0,
        power_requests = {}, devices = {
            { name = "AirPods Max", address = A, paired = true },
            { name = "AirPods Pro", address = B, paired = true },
        } }
    return {
        supportsAutoReadAlongBluetooth = function() return true end,
        autoReadAlongBluetoothEnabled = function() return true end,
        hasNativePulse = function() return true end,
        getStackType = function() return "bluez" end,
        clearAudioDeviceCache = noop,
        listAudioDevices = function() return state.devices end,
        readAlongPulseRoutes = function()
            local r = {}
            for address in pairs(state.routes) do r[address:upper()] = true end
            return r
        end,
        readAlongPulseSink = function(_, address)
            if address then return state.routes[address] and "sink" or nil end
            return next(state.routes) and "sink" or nil
        end,
        isPowered = function() return state.powered end,
        powerOnReadAlong = function(_, active, done)
            state.power_requests[#state.power_requests + 1] = { active = active, done = done }
        end,
        restoreReadAlongBluetooth = function(self, _, finish, manual)
            -- Same-address requests join, as in btmanager.lua.
            local pending = self._restore_request
            local addr = manual and manual.address
            if pending and pending.addr == addr then
                if manual then pending.manual = manual end
                pending.callbacks[#pending.callbacks + 1] = finish
                state.restores[#state.restores + 1] = { finish = finish, manual = manual, joined = pending }
                return true
            end
            self._restore_request = { addr = addr, manual = manual, callbacks = { finish } }
            state.restores[#state.restores + 1] = { finish = finish, manual = manual }
            return true
        end,
        cancelReadAlongBluetooth = function(self)
            self._restore_request = nil
            state.cancels = state.cancels + 1
        end,
        startDiscovery = function() state.discovery = state.discovery + 1; return true end,
        stopDiscovery = function() state.stops = state.stops + 1 end,
        anyAudioDeviceConnected = function() return next(state.routes) ~= nil end,
        pair = function(_, address)
            events[#events + 1] = "pair " .. address
            state.pair_state = plugin._headphone_picker and plugin._headphone_picker.state
            return true
        end,
        connect = function() return true end,
        disconnect = function() return true end,
        powerOff = function() state.powered = false; return true end,
    }
end

local function setup()
    clock, queue, shown, events, starts = 0, {}, {}, {}, 0
    bt = newBt()
    ui = dofile(root .. "btui.lua")
    ui._headphonedialog = dofile(root .. "tests/support/headphone-dialog-stub.lua")(UI)
    bind(App._startReaderAudiobook, "BtUI", ui)
    doc = {}
    local settings = { bt_device_addr = A, bt_device_name = "AirPods Max" }
    plugin = setmetatable({ _init_ok = true, bt_manager = bt, ui = { document = doc } }, { __index = App })
    function plugin:getSetting(key, default)
        if settings[key] == nil then return default end
        return settings[key]
    end
    function plugin:setSetting(key, value) settings[key] = value end
    function plugin:stopReadAlong() self._audiobook_pending_start = nil end
    plugin:holdReadAlongBluetooth(false)
    -- BtMediaControl rescan is loaded by file after a connection; keep it inert.
    package.loaded.btmediacontrol_stub = true
end

local function picker() return plugin._headphone_picker end
local function dialog()
    for i = #shown, 1, -1 do if shown[i].picker then return shown[i] end end
end
local function count(prefix)
    local n = 0
    for _, e in ipairs(events) do if e:sub(1, #prefix) == prefix then n = n + 1 end end
    return n
end
local function doubleTap()
    plugin:_startReaderAudiobook(function() starts = starts + 1 end, true)
    advance(0)
end
local function choose(address)
    local d = assert(dialog(), "picker visible")
    for _, row in ipairs(d.item_table) do
        if row.device and row.device.address == address then
            d:onMenuSelect(row)
            advance(0.3)
            return state.restores[#state.restores]
        end
    end
    error("missing row " .. address)
end
-- Simulate the BtMediaControl rescan file that btui loads 2 s after a connection.
local real_dofile = dofile
dofile = function(path)
    if path:match("btmediacontrol%.lua$") then return { rescan = noop } end
    return real_dofile(path)
end

do -- missing route → picker; connected → picker closes first, exact sentence starts once
    setup()
    doubleTap()
    local p = assert(picker())
    assert(p.queued and p.state == "choose" and dialog())
    assert(plugin._audiobook_pending_start)
    local restore = choose(A)
    assert(p.state == "connecting" and restore.manual.address == A)
    assert(count("show Connecting") == 0, "no separate connecting notice under the picker")
    state.routes[A] = true
    local order = #events
    restore.finish(true)
    assert(p.state == "closed" and not dialog() and not plugin._headphone_picker)
    assert(events[order + 1] == "close picker", "the picker closes before playback starts")
    advance(0)
    assert(starts == 1, "exact queued sentence starts once")
    restore.finish(true)
    advance(5)
    assert(starts == 1, "a duplicate completion never restarts")
    assert(count("show Connected") == 0, "no extra notice when the sentence starts")
    pass("stereo confirmed: dialog dismissed first, then the exact sentence starts once")
end

do -- failure keeps the dialog; Retry then succeeds; Choose another selects a different pair
    setup()
    doubleTap()
    local p = picker()
    local restore = choose(A)
    restore.finish(false, "Headphones unavailable for audio.")
    assert(p.state == "failed" and p.failure == "Headphones unavailable for audio." and dialog())
    assert(count("show Headphones unavailable") == 0, "failure is shown inside the dialog only")
    assert(plugin._audiobook_pending_start, "the sentence stays queued for an explicit retry")
    p:retry()
    advance(0.3)
    local second = state.restores[#state.restores]
    assert(second ~= restore and p.state == "connecting")
    restore.finish(true)
    advance(0)
    assert(starts == 0 and p.state == "connecting", "the first attempt's late success is ignored")
    second.finish(false, "Stereo audio unavailable. Try Bluetooth again.")
    p:chooseAnother()
    assert(p.state == "choose")
    local third = choose(B)
    state.routes[B] = true
    third.finish(true)
    advance(0)
    assert(starts == 1 and p.state == "closed")
    pass("failure keeps the dialog with the observed error; Retry and Choose another work")
end

do -- Cancel while connecting withdraws the request; a late result never starts playback
    setup()
    doubleTap()
    local p = picker()
    local restore = choose(A)
    local cancels = state.cancels
    dialog().picker:cancel()
    assert(p.state == "closed" and not dialog())
    assert(plugin._audiobook_pending_start == nil, "Cancel drops the queued sentence")
    assert(state.cancels > cancels, "Cancel withdraws the pending Bluetooth request")
    state.routes[A] = true
    restore.finish(true)
    advance(5)
    assert(starts == 0)
    pass("Cancel while connecting: late completion never starts playback")
end

local function raceCase(name, invalidate)
    setup()
    doubleTap()
    local p = picker()
    local restore = choose(A)
    invalidate()
    assert(p.state == "closed", name .. " closes the picker")
    assert(not plugin._headphone_picker)
    state.routes[A] = true
    restore.finish(true)
    advance(5)
    -- The old sentence adds 1; a newer request's own sentence adds 100.
    assert(starts % 100 == 0, name .. ": late completion must not start the old sentence")
    pass(name .. " while connecting: picker closes and a late completion never plays")

    setup()
    doubleTap()
    p = picker()
    invalidate()
    assert(p.state == "closed" and plugin._audiobook_pending_start == nil, name .. " from the list")
    pass(name .. " while choosing: picker closes and the sentence is dropped")
end

raceCase("Bluetooth Off", function() plugin:holdReadAlongBluetooth(true) end)
raceCase("Suspend", function() plugin:onSuspend() end)
raceCase("Book close", function() plugin:onCloseDocument() end)
raceCase("Newer request", function()
    -- A newer Play (e.g. a headset media button) supersedes the picker's sentence.
    plugin:_startReaderAudiobook(function() starts = starts + 100 end, true)
end)

do -- the newer request owns the next picker; the old attempt's late result is still inert
    setup()
    doubleTap()
    local old = picker()
    local restore = choose(A)
    plugin:_startReaderAudiobook(function() starts = starts + 10 end, true)
    advance(0)
    local new = picker()
    assert(old.state == "closed" and new and new ~= old and new.state == "choose")
    state.routes[A] = true
    restore.finish(true)
    advance(0)
    assert(starts == 0, "old attempt cannot start either sentence")
    local second = choose(A)
    second.finish(true)
    advance(0)
    assert(starts == 10, "only the newer sentence starts, once")
    pass("newer request: old picker invalidated; only the newest sentence starts")
end

do -- book changes between failure and Retry: Retry closes instead of reconnecting
    setup()
    doubleTap()
    local p = picker()
    choose(A).finish(false, "x")
    plugin.ui.document = {}
    local n = #state.restores
    p:retry()
    advance(0.3)
    assert(p.state == "closed" and #state.restores == n)
    pass("Retry after the book changed closes without reconnecting")
end

do -- radio power failure at entry: power state, Kobo Home guidance, nothing queued
    setup()
    state.powered = false
    doubleTap()
    local req = assert(state.power_requests[1])
    assert(req.active())
    req.done(false)
    local p = assert(picker())
    assert(p.state == "power" and p.failure:find("Kobo Home", 1, true))
    assert(not p.queued and plugin._audiobook_pending_start == nil)
    assert(count("show Could not") == 0, "power failure is shown in the dialog, not a stacked notice")
    p:cancel()
    assert(not dialog())
    pass("radio power failure: one dialog with Kobo Home guidance; no queued sentence")
end

do -- scan from the picker: no notices, discovery stops, discovered rows appear; suspend stops it
    setup()
    state.devices = {}
    doubleTap()
    local p = picker()
    assert(#p.devices == 0 and p.state == "choose")
    p:scan()
    assert(p.state == "scanning")
    advance(0.5)
    assert(state.discovery == 1 and count("show Scanning") == 0)
    state.devices[1] = { name = "Wireless headphones", address = B, paired = false }
    advance(8)
    assert(state.stops == 1 and p.state == "choose" and #p.devices == 1)
    assert(dialog().item_table[1].device.address == B, "discovered device is selectable")
    assert(not plugin._bt_scan)
    p:scan()
    advance(0.5)
    plugin:onSuspend()
    assert(p.state == "closed" and state.stops == 2 and not plugin._bt_scan)
    advance(10)
    assert(starts == 0)
    pass("scan inside the dialog: discovery stops, new rows appear, suspend cancels it")
end

do -- scan Back stops discovery quietly; the picker stays open
    setup()
    doubleTap()
    local p = picker()
    p:scan()
    advance(0.5)
    p:back()
    assert(p.state == "choose" and state.stops == 1 and not plugin._bt_scan)
    advance(10)
    assert(p.state == "choose", "the stale scan timer does nothing")
    pass("scan Back stops discovery and keeps the dialog")
end

do -- a link failure while the radio happens to be off is still a Retry-able failure
    setup()
    doubleTap()
    local p = picker()
    local restore = choose(A)
    state.powered = false
    restore.finish(false, "Headphones unavailable for audio.")
    assert(p.state == "failed" and dialog(), "no Kobo Home guidance for a link failure")
    pass("link failure with the radio off stays in failed with Retry")
end

do -- only an explicit power-on failure shows the power state
    setup()
    doubleTap()
    local p = picker()
    state.powered = false
    local d = dialog()
    for _, row in ipairs(d.item_table) do
        if row.device and row.device.address == A then d:onMenuSelect(row) end
    end
    advance(0.3)
    local req = assert(state.power_requests[#state.power_requests], "picker powers the radio explicitly")
    assert(req.active())
    req.done(false)
    assert(p.state == "power" and #state.restores == 0)
    pass("explicit power-on failure from a selection shows the power state")
end

do -- Cancel after joining a background reconnect leaves it running
    for _, before_restore in ipairs({ false, true }) do
        setup()
        local background_done = 0
        bt._restore_request = { addr = A, callbacks = { function() background_done = background_done + 1 end } }
        local background = bt._restore_request
        doubleTap()
        local p = picker()
        local action = plugin:currentReadAlongBluetoothAction()
        local d = dialog()
        for _, row in ipairs(d.item_table) do
            if row.device and row.device.address == A then d:onMenuSelect(row) end
        end
        if before_restore then advance(0.3) end
        assert(p.state == "connecting")
        assert(plugin:currentReadAlongBluetoothAction() == action, "joining does not supersede the reconnect")
        local cancels = state.cancels
        p:cancel()
        assert(p.state == "closed" and plugin._audiobook_pending_start == nil)
        assert(bt._restore_request == background, "background reconnect still pending")
        assert(background.manual == nil, "background request keeps its own mode")
        assert(state.cancels == cancels and plugin:currentReadAlongBluetoothAction() == action)
        advance(1)
        state.routes[A] = true
        for _, cb in ipairs(background.callbacks) do cb(true) end
        advance(5)
        assert(background_done == 1 and starts == 0, "background finishes; the canceled sentence never plays")
    end
    pass("Cancel withdraws only the picker's wait; a joined wake/auto reconnect keeps running")
end

do -- Cancel restores the joined request's link ownership, not just its mode
    for _, late_join in ipairs({ false, true }) do
        setup()
        local background
        if not late_join then
            bt._restore_request = { addr = A, callbacks = {} }
            background = bt._restore_request
        end
        assert(plugin:openHeadphonePicker())
        local p = picker()
        local d = dialog()
        for _, row in ipairs(d.item_table) do
            if row.device and row.device.address == A then d:onMenuSelect(row) end
        end
        if late_join then
            -- The background request appears between the tap and the connect step.
            bt._restore_request = { addr = A, callbacks = {} }
            background = bt._restore_request
        end
        advance(0.3)
        assert(p.state == "connecting" and background.manual and background.manual.address == A)
        -- btmanager's check sends A2DP Connect in the picker's name and claims the link.
        background.sent, background.owns_link = true, true
        local cancels = state.cancels
        p:cancel()
        assert(bt._restore_request == background and state.cancels == cancels, "background keeps running")
        assert(background.manual == nil, "background request keeps its own mode")
        assert(not background.owns_link, "a plain background reconnect never owns the link")
    end
    pass("Cancel after joining gives the background request back its own link ownership")
end

do -- Cancel never clears a wake resume the picker did not create
    setup()
    assert(plugin:openHeadphonePicker())
    local p = picker()
    local wake = {}
    plugin._bt_wake_request = wake
    local background = { addr = A, callbacks = {} }
    bt._restore_request = background
    local d = dialog()
    for _, row in ipairs(d.item_table) do
        if row.device and row.device.address == A then d:onMenuSelect(row) end
    end
    assert(plugin._bt_wake_request == wake, "joining keeps the wake request")
    -- The wake reconnect finishes (its 1.5 s resume is now pending) before the connect step.
    bt._restore_request = nil
    advance(0.3)
    local mine = state.restores[#state.restores]
    assert(mine and not mine.joined and p.state == "connecting", "picker started its own request")
    local cancels = state.cancels
    p:cancel()
    assert(p.state == "closed" and state.cancels == cancels + 1, "the picker's own request is withdrawn")
    assert(bt._restore_request == nil)
    assert(plugin._bt_wake_request == wake, "the wake's pending resume survives Cancel")

    -- A picker request that never joined a wake still supersedes it as before.
    setup()
    assert(plugin:openHeadphonePicker())
    p = picker()
    plugin._bt_wake_request = {}
    choose(B)
    assert(plugin._bt_wake_request == nil, "an explicit selection of another pair supersedes the wake")
    p:cancel()
    assert(plugin._bt_wake_request == nil)
    pass("Cancel keeps a wake reconnect's resume; it clears only the picker's own request")
end

do -- a discovered device shows a distinct pairing state, painted before the blocking pair
    setup()
    state.devices[3] = { name = "Wireless headphones", address = "BB:00:00:00:00:09", paired = false }
    doubleTap()
    local p = picker()
    local seen = {}
    local d = dialog()
    local update = d.update
    d.update = function(self, prev) seen[#seen + 1] = p.state; return update(self, prev) end
    local restore = choose("BB:00:00:00:00:09")
    assert(state.pair_state == "pairing", "pairing state is current while bt:pair runs")
    local i_repaint, i_pair
    for i, e in ipairs(events) do
        if e == "repaint" and not i_pair then i_repaint = i end
        if e == "pair BB:00:00:00:00:09" then i_pair = i end
    end
    assert(i_repaint and i_pair and i_repaint < i_pair, "the pairing state is painted before pair blocks")
    assert(table.concat(seen, ",") == "pairing,connecting", "an unknown pair opens on pairing: " .. table.concat(seen, ","))
    assert(p.state == "connecting" and restore.manual.address == "BB:00:00:00:00:09")
    -- A paired device skips pairing entirely.
    setup()
    doubleTap()
    choose(A)
    for _, e in ipairs(events) do assert(not e:find("^pair ")) end
    pass("pairing, link and stereo are distinct: pairing state precedes the blocking pair")
end

do -- mixed false/nil flags still sort by name
    local p = controller({ devices = {
        { name = "delta", address = "AA:00:00:00:00:04", paired = false, connected = false },
        { name = "Charlie", address = "AA:00:00:00:00:03" },
        { name = "bravo", address = "AA:00:00:00:00:02", paired = false },
        { name = "alpha", address = "AA:00:00:00:00:01", connected = false },
    } })
    p:open()
    local names = {}
    for _, dev in ipairs(p.devices) do names[#names + 1] = dev.name end
    assert(table.concat(names, ",") == "alpha,bravo,Charlie,delta", table.concat(names, ","))
    pass("unset and false flags compare equal; names order the rest")
end

do -- rows are ordered connected, paired, then name
    setup()
    state.devices = {
        { name = "zeta", address = "AA:00:00:00:00:05", paired = false },
        { name = "Beta", address = "AA:00:00:00:00:04", paired = true },
        { name = "alpha", address = "AA:00:00:00:00:03", paired = true },
        { name = "Omega", address = "AA:00:00:00:00:06", paired = true },
    }
    -- Omega has a live stereo route (connected); the saved pair A does not.
    state.routes["AA:00:00:00:00:06"] = true
    doubleTap()
    local names = {}
    for _, dev in ipairs(picker().devices) do names[#names + 1] = dev.name end
    assert(table.concat(names, ",") == "Omega,alpha,Beta,zeta", table.concat(names, ","))
    pass("device order: connected, paired, then name")
end

do -- manual entry: connect and return to the reader, one notice, no playback
    setup()
    assert(plugin:openHeadphonePicker())
    local p = picker()
    assert(not p.queued and plugin._audiobook_pending_start == nil)
    local restore = choose(B)
    state.routes[B] = true
    restore.finish(true)
    advance(5)
    assert(p.state == "closed" and starts == 0)
    assert(count("show Connected to") == 1, "one confirmation for one outcome")
    assert(plugin:getSetting("bt_device_addr") == B)
    pass("manual entry connects, returns to the reader with one notice, never starts narration")
end

do -- the silent-route advisory (with Play anyway) never stacks on an open picker
    setup()
    doubleTap()
    assert(not ui._showBtSilentDialog(plugin), "advisory suppressed while the picker is open")
    picker():cancel()
    local ok = ui._showBtSilentDialog(plugin)
    assert(ok and shown[#shown].buttons, "the existing no-route advisory still exists elsewhere")
    local has_play_anyway = false
    for _, row in ipairs(shown[#shown].buttons) do
        if row[1].text == "Play anyway" then has_play_anyway = true end
    end
    assert(has_play_anyway, "Play anyway stays in its existing advisory")
    for _, row in ipairs(dialog() and dialog().item_table or {}) do assert(not row.play_anyway) end
    pass("no Play anyway in the queued picker; the no-route advisory keeps it and never stacks")
end

do -- a connection withdrawn by another request releases the picker's waiting state
    setup()
    doubleTap()
    local p = picker()
    choose(A)
    -- Another explicit device connect (e.g. from Bluetooth settings) supersedes it.
    ui.btQuickConnect(plugin, { name = "AirPods Pro", address = B, paired = true })
    assert(p.state == "closed", "superseded attempt closes the picker")
    assert(plugin._audiobook_pending_start == nil)
    pass("an attempt superseded elsewhere closes the picker and drops its sentence")
end

do -- a same-address connect elsewhere releases the picker too
    setup()
    doubleTap()
    local p = picker()
    choose(A)
    assert(p.state == "connecting")
    ui.btQuickConnect(plugin, { name = "AirPods Max", address = A, paired = true })
    assert(p.state == "closed" and p.close_reason == "canceled", "a same-address request closes the waiting picker")
    assert(plugin._audiobook_pending_start == nil)
    pass("a same-address connect elsewhere closes the picker and drops its sentence")
end

do -- refused pairing: the picker reports it at once, without a connect
    local function refuse(listed_paired)
        setup()
        local addr = "BB:00:00:00:00:09"
        state.devices[3] = { name = "Wireless headphones", address = addr, paired = false }
        bt.pair = function(_, address)
            events[#events + 1] = "pair " .. address
            state.devices[3].paired = listed_paired
            return false, "org.bluez.Error.AuthenticationFailed"
        end
        doubleTap()
        local p = picker()
        local restores = #state.restores
        choose(addr)
        return p, #state.restores - restores
    end
    local p, connects = refuse(false)
    assert(p.state == "failed" and connects == 0, "no connect after a refused pairing")
    assert(p.failure_kind == "pairing", "the picker knows it was the pairing: " .. tostring(p.failure_kind))
    assert(p.failure:find("pairing mode", 1, true) and not p.failure:find("didn’t finish", 1, true),
        "the detail is the instruction; the dialog heads it: " .. tostring(p.failure))
    assert(plugin._bt_connect_attempt == nil)
    assert(p:retry() and p.state == "pairing", "Retry pairs again")
    -- BlueZ still lists it as paired (stale property): connect anyway, as before.
    p, connects = refuse(true)
    assert(p.state == "connecting" and connects == 1, "a listed pair still connects after a reported failure")
    -- Without the picker the old behavior stays: connect anyway.
    setup()
    bt.pair = function() return false, "x" end
    local before = #state.restores
    ui.btQuickConnect(plugin, { name = "New", address = "BB:00:00:00:00:0A", paired = false }, nil, nil, true)
    advance(0.3)
    assert(#state.restores == before + 1, "the settings menu still connects after a reported pairing failure")
    pass("refused pairing fails fast in the picker; a listed pair and the menu keep connecting")
end

do -- the dialog is shown with its own region; a failed build leaves nothing behind
    setup()
    local show = UI.show
    local seen
    UI.show = function(self, widget, mode, region)
        if widget.picker then seen = { mode = mode, region = region } end
        return show(self, widget, mode, region)
    end
    local Stub = ui._headphonedialog
    ui._headphonedialog = { new = function(_, o)
        local d = Stub:new(o)
        d.dimen = { x = 1, y = 2, w = 3, h = 4 }
        return d
    end }
    doubleTap()
    assert(seen and seen.mode == "ui" and seen.region == dialog().dimen, "show refreshes only the dialog region")
    picker():cancel()
    UI.show = show
    -- Construction throws: the picker is invalidated and the sentence dropped.
    ui._headphonedialog = { new = function() error("layout failed") end }
    doubleTap()
    assert(plugin._headphone_picker == nil, "a failed build must not leave the picker set")
    assert(plugin._audiobook_pending_start == nil, "a failed build drops the queued sentence")
    assert(count("show Couldn’t open the device list") == 1, "a failed build says so once, so Play does not look dead")
    assert(shown[#shown].timeout, "the notice dismisses itself")
    ui._headphonedialog = Stub
    doubleTap()
    assert(picker() and picker().state == "choose" and dialog(), "the next Play opens a picker normally")
    assert(count("show Couldn’t open the device list") == 1, "a working open shows no notice")
    pass("picker shows with its region; a throwing build is invalidated with a short notice and the next open works")
end

-- ── Headphones that become ready while Play waits on the dialog ─────────
local function routePolls()
    local n = 0
    local routes = bt.readAlongPulseRoutes
    bt.readAlongPulseRoutes = function(...) n = n + 1; return routes(...) end
    return function() return n end
end

do -- route appears while the list is shown: dialog closes, sentence plays once, on that pair
    setup()
    doubleTap()
    local p = picker()
    advance(2)
    assert(p.state == "choose" and starts == 0, "no route, no change")
    state.routes[B] = true
    local order = #events
    advance(1)
    assert(p.state == "closed" and p.close_reason == "connected" and not dialog())
    assert(events[order + 1] == "close picker", "the dialog closes before playback starts")
    advance(0)
    assert(starts == 1 and plugin._audiobook_pending_start == nil)
    assert(plugin:getSetting("bt_device_addr") == B and plugin:getSetting("bt_device_name") == "AirPods Pro")
    advance(10)
    assert(starts == 1 and count("show Connected") == 0, "one start, no extra notice")
    pass("headphones ready while the list is shown: dialog closes and the sentence starts once")
end

for _, cancel in ipairs({false, true}) do
    setup()
    local selected = { text = "A passage", pos0 = "start", pos1 = "end" }
    plugin.media_sync, doc.file = {}, "fixture.epub"
    plugin._audioOutputReady = function() return true end
    plugin._hasMediaOverlays = function() return true end
    plugin._startSmilPlaybackFromSelection = function(_, file, selection, resume)
        assert(file == doc.file and selection == selected and resume == false)
        starts = starts + 1
    end
    plugin:startAlignedAudioFromSelection(selected)
    advance(0)
    local p = assert(picker())
    if cancel then p:cancel() end
    state.routes[B] = true
    advance(5)
    assert(not p:isOpen() and starts == (cancel and 0 or 1), "Play narration from here honors the selected passage and Cancel")
end
pass("Play narration from here starts the selected passage once unless canceled")

do -- Disconnect suppresses automatic reconnect, not a subsequent Play.
    setup()
    plugin:holdReadAlongBluetooth(true, "disconnect")
    doubleTap()
    local p = picker()
    advance(1)
    assert(p:isOpen() and starts == 0 and #state.restores == 0)
    state.routes[B] = true
    advance(2)
    assert(not p:isOpen() and starts == 1 and plugin:getSetting("bt_device_addr") == B)
    assert(plugin:allowReadAlongBluetooth())
    pass("Play accepts ready headphones after Disconnect without initiating a connection")
end

do -- while searching: discovery stops first, then the dialog closes and plays once
    setup()
    doubleTap()
    local p = picker()
    p:scan()
    advance(0.5)
    assert(p.state == "scanning" and state.discovery == 1)
    state.routes[A] = true
    advance(1)
    assert(p.state == "closed" and state.stops == 1 and not plugin._bt_scan)
    advance(10)
    assert(starts == 1)
    pass("headphones ready while searching: scan stops, dialog closes, sentence starts once")
end

do -- while connecting another pair: the attempt is withdrawn as Cancel does; its late result is inert
    setup()
    doubleTap()
    local p = picker()
    local restore = choose(B)
    assert(p.state == "connecting")
    local cancels = state.cancels
    state.routes[A] = true
    advance(1)
    assert(p.state == "closed" and state.cancels == cancels + 1 and plugin._bt_connect_attempt == nil)
    advance(0)
    assert(starts == 1 and plugin:getSetting("bt_device_addr") == A)
    state.routes[B] = true
    restore.finish(true)
    advance(10)
    assert(starts == 1, "the withdrawn attempt never starts a second time")
    pass("headphones ready while connecting another pair: attempt withdrawn, sentence starts once")
end

for _, same in ipairs({false, true}) do -- the new pair itself or another pair becomes ready
    setup()
    local C = "BB:00:00:00:00:09"
    state.devices[3] = { name = "New headphones", address = C, paired = false }
    local stopped = 0
    ui.pairInBackground = function(pl, _, done)
        pl._bt_connect_attempt.stop_pairing = function() stopped = stopped + 1 end
        state.pair_done = done
        return true
    end
    doubleTap()
    local p = picker()
    choose(C)
    assert(p.state == "pairing")
    state.routes[same and C or A] = true
    advance(1)
    assert(p.state == "closed" and stopped == 1)
    state.pair_done(true)
    advance(10)
    assert(starts == 1)
    assert(plugin:getSetting("bt_device_addr") == (same and C or A))
    pass("headphones ready while pairing a new device: pairing stops, sentence starts once")
end

do -- simultaneous pick of the ready pair: the pick's own path starts it, once
    setup()
    doubleTap()
    local p = picker()
    local restore = choose(A)
    state.routes[A] = true
    advance(1)
    assert(p.state == "connecting" and starts == 0, "the attempt on that pair is left to finish")
    restore.finish(true)
    advance(10)
    assert(p.state == "closed" and starts == 1)
    -- The poll wins first: a tap right after finds the dialog closed.
    setup()
    doubleTap()
    p = picker()
    local d = dialog()
    state.routes[B] = true
    advance(1)
    assert(p.state == "closed")
    for _, row in ipairs(d.item_table) do
        if row.device and row.device.address == A then assert(not d:onMenuSelect(row)) end
    end
    advance(10)
    assert(starts == 1 and #state.restores == 0)
    pass("a pick at the same moment as a ready route starts narration once")
end

do -- manual entry never starts narration and never polls
    setup()
    local polls = routePolls()
    assert(plugin:openHeadphonePicker())
    local p = picker()
    local before = polls()
    state.routes[B] = true
    advance(10)
    assert(p.state == "choose" and starts == 0 and polls() == before)
    pass("dialog opened from the menu stays open when headphones connect; no route poll")
end

do -- closed book, sleep and Bluetooth off: nothing starts; the poll stops with the dialog
    for _, case in ipairs({ "cancel", "close", "suspend", "off" }) do
        setup()
        local polls = routePolls()
        doubleTap()
        local p = picker()
        advance(1.5)
        assert(polls() > 0, "the poll runs while Play waits")
        if case == "cancel" then p:cancel()
        elseif case == "close" then plugin:onCloseDocument()
        elseif case == "suspend" then plugin:onSuspend()
        else plugin:holdReadAlongBluetooth(true) end
        assert(p.state == "closed", case)
        local after = polls()
        state.routes[A] = true
        advance(10)
        assert(starts == 0 and polls() == after, case .. ": nothing starts and the poll stopped")
    end
    pass("Cancel, book close, sleep and Bluetooth off: nothing starts; the poll stops with the dialog")
end

do -- a running wake reconnect of the saved pair reports at once, without waiting for the poll
    setup()
    local wake_done = 0
    local background = { addr = A, callbacks = { function() wake_done = wake_done + 1 end } }
    bt._restore_request = background
    doubleTap()
    local p = picker()
    assert(#background.callbacks == 2, "the dialog listens to the running reconnect")
    state.routes[A] = true
    bt._restore_request = nil
    for _, callback in ipairs(background.callbacks) do callback(true) end
    assert(p.state == "closed" and wake_done == 1)
    advance(0)
    assert(starts == 1)
    advance(10)
    assert(starts == 1)
    -- A request with no listener finishes at once in btmanager: leave it alone.
    setup()
    background = { addr = A, callbacks = {} }
    bt._restore_request = background
    doubleTap()
    advance(1.5)
    assert(#background.callbacks == 0)
    pass("a wake reconnect finishing while Play waits closes the dialog at once and starts once")
end

print(("Headphone picker: %d checks passed (host stubs only; no Bluetooth hardware)."):format(passed))
