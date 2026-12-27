-- run-host:
-- covers: forks/audiobook.koplugin/btnames.lua forks/audiobook.koplugin/btui.lua
-- covers: forks/audiobook.koplugin/headphonepicker.lua forks/audiobook.koplugin/main.lua
-- tier: read-along
-- Choose a device and the connections made from it: what each tap, result and interruption does to the list, to the
-- sentence that waits and to a reconnect already running, and which notices show. headphonedialog.lua is a stand-in
-- (kobo-headphone-dialog.lua draws it), and so is btmanager.lua.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()
local D = T.use("dialogs")
D.plain()
local manager = k.ui.manager
local root = T.plugin() .. "/"
local function noop() end
require("logger").warn = noop
k.device.powerd.isCharging = function() return false end

-- ── headphonepicker.lua alone ──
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
    check(p.state == "choose" and #p.devices == 2, "it opens on the list with both pairs")
    check(p:select(devices[1]), "a row can be tapped")
    check(p.state == "connecting" and p.selected == devices[1], "connecting to the tapped pair")
    check(not p:select(devices[2]), "a second row is ignored while connecting")
    check(not p:scan(), "scan is disabled while an attempt is active")
    eq(#log.connects, 1, "one connection attempt")
    eq(log.connects[1].report(true), true, "the result is taken")
    check(p.state == "closed" and log.closes[1] == "connected<connecting", "it closes as connected")
    eq(log.connects[1].report(true), false, "duplicate completion ignored")
    eq(log.connects[1].report(false, "late"), false, "a late failure is ignored")
    check(#log.closes == 1 and log.cancel_connect == 0, "closed once, and nothing was withdrawn")
end

do -- failure keeps the dialog with the observed error; Retry and Choose another
    local p, log, devices = controller()
    p:open()
    p:select(devices[1])
    log.connects[1].report(false, "Stereo audio unavailable. Try Bluetooth again.")
    check(p.state == "failed" and p.failure:find("Stereo audio unavailable", 1, true), "the reason is kept for the reader")
    eq(#log.closes, 0, "failure does not close the picker")
    check(p:retry() and p.state == "connecting" and p.selected == devices[1] and #log.connects == 2,
        "Retry connects the same pair again")
    eq(log.connects[1].report(true), false, "the first attempt's late success is stale after Retry")
    eq(p.state, "connecting", "the new attempt goes on")
    log.connects[2].report(false, "again")
    check(p:chooseAnother() and p.state == "choose" and p.failure == nil, "Choose another clears the failure")
    eq(log.connects[2].report(true), false, "a failed attempt cannot later succeed")
    check(p:select(devices[2]) and p.selected == devices[2], "another pair can be tapped")
    log.connects[3].report(true)
    check(p.state == "closed" and log.closes[1] == "connected<connecting", "closed as connected")
end

do -- a refused pairing keeps its kind for the view; the next attempt clears it
    local p, log, devices = controller()
    p:open()
    p:select(devices[1])
    log.connects[1].report(false, "Put the device in pairing mode, then tap Retry.", "pairing")
    check(p.state == "failed" and p.failure_kind == "pairing", "the failure kind reaches the view")
    check(p:retry() and p.failure == nil and p.failure_kind == nil, "Retry clears the previous failure and its kind")
    log.connects[2].report(false, "Stereo audio unavailable.")
    check(p.state == "failed" and p.failure_kind == nil, "an audio failure has no pairing kind")
    check(p:retry(), "Retry again")
    log.connects[3].report(false, "x", "pairing")
    eq(p.failure_kind, "pairing", "the kind is there")
    check(p:chooseAnother() and p.failure_kind == nil, "Choose another clears the kind")
end

do -- power failure from an attempt, from a scan, and as the initial state
    local p, log, devices = controller()
    p:open()
    p:select(devices[1])
    log.connects[1].report(false, "Could not turn Bluetooth on.", "power")
    check(p.state == "power" and not p:retry() and not p:select(devices[1]), "no Retry and no row without the radio")
    p:cancel()
    check(p.state == "closed" and log.closes[1] == "cancel<power", "Cancel closes it")

    p, log = controller()
    p:open()
    check(p:scan() and p.state == "scanning", "the search starts")
    log.scans[1](false, "Could not turn Bluetooth on.", "power")
    eq(p.state, "power", "a search shows the missing radio too")

    p, log = controller()
    p:open("power", "Could not turn Bluetooth on.")
    check(p.state == "power" and p.failure and #p.devices == 0, "it opens without the radio, with a reason and no rows")
    check(not p:scan() and not p:select({ address = "x" }), "no search and no row without the radio")
end

do -- scan: list refresh, Back, scan failure, and select disabled while scanning
    local p, log, devices = controller({ devices = {} })
    p:open()
    check(p.state == "choose" and #p.devices == 0, "the list can be empty")
    check(p:scan(), "the search starts")
    check(not p:scan(), "repeated scan refused")
    check(not p:select({ address = "AA" }), "no connection while scanning")
    devices[1] = { name = "Wireless headphones", address = "BB:00:00:00:00:01", paired = false }
    check(log.scans[1](true), "its end is taken")
    check(p.state == "choose" and #p.devices == 1, "the found device is in the list")
    eq(log.scans[1](true), false, "duplicate scan completion ignored")
    p:scan()
    check(p:back() and p.state == "choose" and log.cancel_scan == 1, "Back stops the search and keeps the list")
    eq(log.scans[2](true), false, "scan result after Back ignored")
    p:scan()
    log.scans[3](false, "Could not scan for devices. Try again.")
    check(p.state == "choose" and p.scan_failure, "a search that failed says so on the list")
    p:scan()
    p:cancel()
    check(log.cancel_scan == 2 and log.closes[1] == "cancel<scanning", "Cancel stops the search")
    eq(log.scans[4](true), false, "its late result is ignored")
end

do -- invalidation races from every non-terminal state
    for _, from in ipairs({ "choose", "connecting", "failed", "scanning", "power" }) do
        for _, reason in ipairs({ "cancel", "superseded", "closed", "off", "suspend" }) do
            local p, log, devices = controller()
            p:open(from == "power" and "power" or nil)
            if from == "connecting" or from == "failed" then p:select(devices[1]) end
            if from == "failed" then log.connects[1].report(false, "x") end
            if from == "scanning" then p:scan() end
            eq(p.state, from, from)
            if reason == "cancel" then p:cancel() else p:invalidate(reason) end
            check(p.state == "closed" and #log.closes == 1, from .. "/" .. reason)
            eq(log.cancel_connect, (from == "connecting" and 1 or 0),
                from .. "/" .. reason .. ": only a running attempt is withdrawn")
            eq(log.cancel_scan, (from == "scanning" and 1 or 0),
                from .. "/" .. reason .. ": only a running search is stopped")
            if log.connects[1] then
                eq(log.connects[1].report(true), false, "late success after " .. reason)
            end
            if log.scans[1] then eq(log.scans[1](true), false, "late search result after " .. reason) end
            check(not p:invalidate("again") and #log.closes == 1, "close is idempotent")
            check(not p:select(devices[1]) and not p:retry() and not p:scan(),
                from .. "/" .. reason .. ": nothing acts after the end")
        end
    end
end

do -- a stale queued request cannot start a new attempt
    local p, log, devices, setValid = controller()
    p:open()
    p:select(devices[1])
    log.connects[1].report(false, "x")
    setValid(false)
    check(not p:retry() and p.state == "closed" and log.closes[1] == "stale<failed", "Retry closes it as stale")
    eq(#log.connects, 1, "no second attempt")
    p, log, devices, setValid = controller({ manual = true })
    p:open()
    setValid(false)
    check(p:select(devices[1]), "manual entry has no queued sentence to go stale")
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
        eq(p.state, from, from)
        local ready = from == "connecting" and "AA:00:00:00:00:03" or "aa:00:00:00:00:01"
        eq(p:ready(ready), true, from)
        check(p.state == "closed" and p.close_reason == "connected" and log.closes[1] == "connected<" .. from,
            from .. ": closed as connected")
        eq(log.cancel_connect, ((from == "pairing" or from == "connecting") and 1 or 0), from)
        eq(log.cancel_scan, (from == "scanning" and 1 or 0), from)
        check(not p:ready(ready) and #log.closes == 1, "ready closes once")
        if log.connects[1] then eq(log.connects[1].report(true), false, "late attempt result ignored") end
        if log.scans[1] then eq(log.scans[1](true), false, "late scan result ignored") end
    end
    -- The pair already being connected finishes on its own path.
    local p, log, devices = controller()
    p:open()
    p:select(devices[1])
    check(p:ready("AA:00:00:00:00:01") == false and p.state == "connecting" and log.cancel_connect == 0,
        "the pair being connected is left to its own attempt")
    check(log.connects[1].report(true) and log.closes[1] == "connected<connecting" and #log.closes == 1,
        "which closes it once")
    -- Manual entry has no sentence to start; a stale sentence closes instead.
    p, log = controller({ manual = true })
    p:open()
    check(p:ready("AA:00:00:00:00:01") == false and p.state == "choose" and #log.closes == 0,
        "a list opened by hand stays open")
    local setValid
    p, log, devices, setValid = controller()
    p:open()
    setValid(false)
    check(p:ready("AA:00:00:00:00:01") == false and log.closes[1] == "stale<choose",
        "a sentence that is gone closes it as stale")
end

-- ── The plugin with the picker ──
local events, starts = {}, 0 -- what opens, closes and is painted, in order; and how often a sentence started
local function named(widget) return widget.text or (widget.picker and "picker") or "?" end
local show, close, forceRePaint = manager.show, manager.close, manager.forceRePaint
function manager:show(widget, ...)
    events[#events + 1] = "show " .. named(widget)
    return show(self, widget, ...)
end
function manager:close(widget, ...)
    events[#events + 1] = "close " .. named(widget)
    return close(self, widget, ...)
end
function manager:forceRePaint(...)
    events[#events + 1] = "repaint"
    return forceRePaint(self, ...)
end
local function advance(seconds) k.ui.advance(seconds or 0) end
local function step() k.ui.advance(math.max(0, (manager._task_queue[#manager._task_queue].time - k.clock) / 1000000)) end

local App = dofile(root .. "main.lua")
-- init() fills these; the cases start from a plugin that is running.
T.upvalue(App._startReaderAudiobook, "UIManager", manager)
T.upvalue(App._startReaderAudiobook, "InfoMessage", require("ui/widget/infomessage"))
T.upvalue(App.onSuspend, "Device", k.device)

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
    k.ui.reset()
    events, starts = {}, 0
    bt = newBt()
    ui = dofile(root .. "btui.lua")
    ui._headphonedialog = D.chooser()
    ui.pairInBackground = function(_, addr, done)
        done(bt:pair(addr))
        return true
    end
    T.upvalue(App._startReaderAudiobook, "BtUI", ui)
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
end

local function picker() return plugin._headphone_picker end
local function dialog()
    for widget in manager:topdown_widgets_iter() do if widget.picker then return widget end end
end
local function top() return k.ui.windows()[#k.ui.windows()] end
local function count(prefix)
    local n = 0
    for _, e in ipairs(events) do if e:sub(1, #prefix) == prefix then n = n + 1 end end
    return n
end
local function doubleTap()
    plugin:_startReaderAudiobook(function() starts = starts + 1 end, true)
    advance(0)
end
local function tap(address)
    for _, row in ipairs(assert(dialog(), "no list is open").item_table) do
        if row.device and row.device.address == address then return dialog():onMenuSelect(row) end
    end
    error("missing row " .. address)
end
local function choose(address)
    tap(address)
    advance(0.3)
    return state.restores[#state.restores]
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
    check(p.queued and p.state == "choose" and dialog(), "Play opens the list")
    check(plugin._audiobook_pending_start, "the sentence waits")
    local restore = choose(A)
    check(p.state == "connecting" and restore.manual.address == A, "the tapped pair is being connected")
    eq(count("show Connecting"), 0, "no separate connecting notice under the picker")
    state.routes[A] = true
    local order = #events
    restore.finish(true)
    check(p.state == "closed" and not dialog() and not plugin._headphone_picker, "the dialog is gone")
    eq(events[order + 1], "close picker", "the picker closes before playback starts")
    advance(0)
    eq(starts, 1, "exact queued sentence starts once")
    restore.finish(true)
    advance(5)
    eq(starts, 1, "a duplicate completion never restarts")
    eq(count("show Connected"), 0, "no extra notice when the sentence starts")
end

do -- failure keeps the dialog; Retry then succeeds; Choose another selects a different pair
    setup()
    doubleTap()
    local p = picker()
    local restore = choose(A)
    restore.finish(false, "Headphones unavailable for audio.")
    check(p.state == "failed" and p.failure == "Headphones unavailable for audio." and dialog(),
        "the dialog stays with the reason")
    eq(count("show Headphones unavailable"), 0, "failure is shown inside the dialog only")
    check(plugin._audiobook_pending_start, "the sentence stays queued for an explicit retry")
    p:retry()
    advance(0.3)
    local second = state.restores[#state.restores]
    check(second ~= restore and p.state == "connecting", "Retry makes a new request")
    restore.finish(true)
    advance(0)
    check(starts == 0 and p.state == "connecting", "the first attempt's late success is ignored")
    second.finish(false, "Stereo audio unavailable. Try Bluetooth again.")
    p:chooseAnother()
    eq(p.state, "choose", "back to the list")
    local third = choose(B)
    state.routes[B] = true
    third.finish(true)
    advance(0)
    check(starts == 1 and p.state == "closed", "the other pair starts the sentence once")
end

do -- Cancel while connecting withdraws the request; a late result never starts playback
    setup()
    doubleTap()
    local p = picker()
    local restore = choose(A)
    local cancels = state.cancels
    dialog().picker:cancel()
    check(p.state == "closed" and not dialog(), "the dialog is gone")
    eq(plugin._audiobook_pending_start, nil, "Cancel drops the queued sentence")
    check(state.cancels > cancels, "Cancel withdraws the pending Bluetooth request")
    state.routes[A] = true
    restore.finish(true)
    advance(5)
    eq(starts, 0, "the canceled sentence never starts")
end

local function raceCase(name, invalidate)
    setup()
    doubleTap()
    local p = picker()
    local restore = choose(A)
    invalidate()
    eq(p.state, "closed", name .. " closes the picker")
    check(not plugin._headphone_picker, name .. ": the plugin lets go of it")
    state.routes[A] = true
    restore.finish(true)
    advance(5)
    -- The old sentence adds 1; a newer request's own sentence adds 100.
    eq(starts % 100, 0, name .. ": late completion must not start the old sentence")

    setup()
    doubleTap()
    p = picker()
    invalidate()
    check(p.state == "closed" and plugin._audiobook_pending_start == nil, name .. " from the list")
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
    check(old.state == "closed" and new and new ~= old and new.state == "choose", "the newer Play has its own list")
    state.routes[A] = true
    restore.finish(true)
    advance(0)
    eq(starts, 0, "old attempt cannot start either sentence")
    local second = choose(A)
    second.finish(true)
    advance(0)
    eq(starts, 10, "only the newer sentence starts, once")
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
    check(p.state == "closed" and #state.restores == n, "closed, and no new connection")
end

do -- radio power failure at entry: power state, Kobo Home guidance, nothing queued
    setup()
    state.powered = false
    doubleTap()
    local req = assert(state.power_requests[1])
    check(req.active(), "the power request is still wanted")
    req.done(false)
    local p = assert(picker())
    check(p.state == "power" and p.failure:find("Kobo Home", 1, true), "the failure points to Kobo Home")
    check(not p.queued and plugin._audiobook_pending_start == nil, "no sentence waits")
    eq(count("show Could not"), 0, "power failure is shown in the dialog, not a stacked notice")
    p:cancel()
    check(not dialog(), "Cancel closes it")
end

do -- scan from the picker: no notices, discovery stops, discovered rows appear; suspend stops it
    setup()
    state.devices = {}
    doubleTap()
    local p = picker()
    check(#p.devices == 0 and p.state == "choose", "an empty list")
    p:scan()
    eq(p.state, "scanning", "searching")
    advance(0.5)
    check(state.discovery == 1 and count("show Scanning") == 0, "discovery runs, without a notice")
    state.devices[1] = { name = "Wireless headphones", address = B, paired = false }
    advance(8)
    check(state.stops == 1 and p.state == "choose" and #p.devices == 1, "discovery stopped and the list has the new device")
    eq(dialog().item_table[1].device.address, B, "discovered device is selectable")
    check(not plugin._bt_scan, "the search is over")
    p:scan()
    advance(0.5)
    plugin:onSuspend()
    check(p.state == "closed" and state.stops == 2 and not plugin._bt_scan, "sleep closes the dialog and stops the search")
    advance(10)
    eq(starts, 0, "nothing starts")
end

do -- scan Back stops discovery quietly; the picker stays open
    setup()
    doubleTap()
    local p = picker()
    p:scan()
    advance(0.5)
    p:back()
    check(p.state == "choose" and state.stops == 1 and not plugin._bt_scan, "Back stops the search and keeps the list")
    advance(10)
    eq(p.state, "choose", "the stale scan timer does nothing")
end

do -- a link failure while the radio happens to be off is still a Retry-able failure
    setup()
    doubleTap()
    local p = picker()
    local restore = choose(A)
    state.powered = false
    restore.finish(false, "Headphones unavailable for audio.")
    check(p.state == "failed" and dialog(), "no Kobo Home guidance for a link failure")
end

do -- only an explicit power-on failure shows the power state
    setup()
    doubleTap()
    local p = picker()
    state.powered = false
    tap(A)
    advance(0.3)
    local req = assert(state.power_requests[#state.power_requests], "picker powers the radio explicitly")
    check(req.active(), "the power request is still wanted")
    req.done(false)
    check(p.state == "power" and #state.restores == 0, "the power failure is shown, and nothing connects")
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
        tap(A)
        if before_restore then advance(0.3) end
        eq(p.state, "connecting", "connecting")
        eq(plugin:currentReadAlongBluetoothAction(), action, "joining does not supersede the reconnect")
        local cancels = state.cancels
        p:cancel()
        check(p.state == "closed" and plugin._audiobook_pending_start == nil, "closed, and the sentence is dropped")
        eq(bt._restore_request, background, "background reconnect still pending")
        eq(background.manual, nil, "background request keeps its own mode")
        check(state.cancels == cancels and plugin:currentReadAlongBluetoothAction() == action,
            "the running reconnect is not touched")
        advance(1)
        state.routes[A] = true
        for _, cb in ipairs(background.callbacks) do cb(true) end
        advance(5)
        check(background_done == 1 and starts == 0, "background finishes; the canceled sentence never plays")
    end
end

do -- Cancel restores the joined request's link ownership, not just its mode
    for _, late_join in ipairs({ false, true }) do
        setup()
        local background
        if not late_join then
            bt._restore_request = { addr = A, callbacks = {} }
            background = bt._restore_request
        end
        check(plugin:openHeadphonePicker(), "the list opens from the menu")
        local p = picker()
        tap(A)
        if late_join then
            -- The background request appears between the tap and the connect step.
            bt._restore_request = { addr = A, callbacks = {} }
            background = bt._restore_request
        end
        advance(0.3)
        check(p.state == "connecting" and background.manual and background.manual.address == A,
            "the running reconnect serves the picker")
        -- btmanager's check sends A2DP Connect in the picker's name and claims the link.
        background.sent, background.owns_link = true, true
        local cancels = state.cancels
        p:cancel()
        check(bt._restore_request == background and state.cancels == cancels, "background keeps running")
        eq(background.manual, nil, "background request keeps its own mode")
        check(not background.owns_link, "a plain background reconnect never owns the link")
    end
end

do -- Cancel never clears a wake resume the picker did not create
    setup()
    check(plugin:openHeadphonePicker(), "the list opens from the menu")
    local p = picker()
    local wake = {}
    plugin._bt_wake_request = wake
    local background = { addr = A, callbacks = {} }
    bt._restore_request = background
    tap(A)
    eq(plugin._bt_wake_request, wake, "joining keeps the wake request")
    -- The wake reconnect finishes (its 1.5 s resume is now pending) before the connect step.
    bt._restore_request = nil
    advance(0.3)
    local mine = state.restores[#state.restores]
    check(mine and not mine.joined and p.state == "connecting", "picker started its own request")
    local cancels = state.cancels
    p:cancel()
    check(p.state == "closed" and state.cancels == cancels + 1, "the picker's own request is withdrawn")
    eq(bt._restore_request, nil, "no request is left")
    eq(plugin._bt_wake_request, wake, "the wake's pending resume survives Cancel")

    -- A picker request that never joined a wake still supersedes it as before.
    setup()
    check(plugin:openHeadphonePicker(), "the list opens from the menu")
    p = picker()
    plugin._bt_wake_request = {}
    choose(B)
    eq(plugin._bt_wake_request, nil, "an explicit selection of another pair supersedes the wake")
    p:cancel()
    eq(plugin._bt_wake_request, nil, "Cancel does not bring the wake back")
end

do -- a discovered device shows a distinct pairing state, painted before the worker
    setup()
    state.devices[3] = { name = "Wireless headphones", address = "BB:00:00:00:00:09", paired = false }
    doubleTap()
    local p = picker()
    local seen = {}
    local d = dialog()
    local update = d.update
    d.update = function(self, prev) seen[#seen + 1] = p.state; return update(self, prev) end
    local restore = choose("BB:00:00:00:00:09")
    eq(state.pair_state, "pairing", "pairing state is current while bt:pair runs")
    local i_repaint, i_pair
    for i, e in ipairs(events) do
        if e == "repaint" and not i_pair then i_repaint = i end
        if e == "pair BB:00:00:00:00:09" then i_pair = i end
    end
    check(i_repaint and i_pair and i_repaint < i_pair, "the pairing state is painted before the worker starts")
    eq(table.concat(seen, ","), "pairing,connecting", "an unknown pair opens on pairing: " .. table.concat(seen, ","))
    check(p.state == "connecting" and restore.manual.address == "BB:00:00:00:00:09",
        "the new device is connected after pairing")
    -- A paired device skips pairing entirely.
    setup()
    doubleTap()
    choose(A)
    for _, e in ipairs(events) do check(not e:find("^pair "), "a paired device is not paired again") end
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
    eq(table.concat(names, ","), "alpha,bravo,Charlie,delta", table.concat(names, ","))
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
    eq(table.concat(names, ","), "Omega,alpha,Beta,zeta", table.concat(names, ","))
end

do -- manual entry: connect and return to the reader, one notice, no playback
    setup()
    check(plugin:openHeadphonePicker(), "the list opens from the menu")
    local p = picker()
    check(not p.queued and plugin._audiobook_pending_start == nil, "no sentence waits")
    local restore = choose(B)
    state.routes[B] = true
    restore.finish(true)
    advance(5)
    check(p.state == "closed" and starts == 0, "it closes, and no narration starts")
    eq(count("show Connected to"), 1, "one confirmation for one outcome")
    eq(plugin:getSetting("bt_device_addr"), B, "the pair is saved")
end

do -- the silent-route advisory (with Play anyway) never stacks on an open picker
    setup()
    doubleTap()
    check(not ui._showBtSilentDialog(plugin), "advisory suppressed while the picker is open")
    picker():cancel()
    local ok = ui._showBtSilentDialog(plugin)
    check(ok and top().buttons, "the existing no-route advisory still exists elsewhere")
    local has_play_anyway = false
    for _, row in ipairs(top().buttons) do
        if row[1].text == "Play anyway" then has_play_anyway = true end
    end
    check(has_play_anyway, "Play anyway stays in its existing advisory")
    for _, row in ipairs(dialog() and dialog().item_table or {}) do check(not row.play_anyway, "no Play anyway in the list") end
end

do -- a connection withdrawn by another request releases the picker's waiting state
    setup()
    doubleTap()
    local p = picker()
    choose(A)
    -- Another explicit device connect (e.g. from Bluetooth settings) supersedes it.
    ui.btQuickConnect(plugin, { name = "AirPods Pro", address = B, paired = true })
    eq(p.state, "closed", "superseded attempt closes the picker")
    eq(plugin._audiobook_pending_start, nil, "its sentence is dropped")
end

do -- a same-address connect elsewhere releases the picker too
    setup()
    doubleTap()
    local p = picker()
    choose(A)
    eq(p.state, "connecting", "connecting")
    ui.btQuickConnect(plugin, { name = "AirPods Max", address = A, paired = true })
    check(p.state == "closed" and p.close_reason == "canceled", "a same-address request closes the waiting picker")
    eq(plugin._audiobook_pending_start, nil, "its sentence is dropped")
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
    check(p.state == "failed" and connects == 0, "no connect after a refused pairing")
    eq(p.failure_kind, "pairing", "the picker knows it was the pairing: " .. tostring(p.failure_kind))
    check(p.failure:find("pairing mode", 1, true) and not p.failure:find("didn’t finish", 1, true),
        "the detail is the instruction; the dialog heads it: " .. tostring(p.failure))
    eq(plugin._bt_connect_attempt, nil, "no attempt is left")
    check(p:retry() and p.state == "pairing", "Retry pairs again")
    -- BlueZ still lists it as paired (stale property): connect anyway, as before.
    p, connects = refuse(true)
    check(p.state == "connecting" and connects == 1, "a listed pair still connects after a reported failure")
    -- Without the picker the old behavior stays: connect anyway.
    setup()
    bt.pair = function() return false, "x" end
    local before = #state.restores
    ui.btQuickConnect(plugin, { name = "New", address = "BB:00:00:00:00:0A", paired = false }, nil, nil, true)
    advance(0.3)
    eq(#state.restores, before + 1, "the settings menu still connects after a reported pairing failure")
end

do -- the dialog is shown with its own region; a failed build leaves nothing behind
    setup()
    local real_show = manager.show
    local seen
    manager.show = function(self, widget, mode, region)
        if widget.picker then seen = { mode = mode, region = region } end
        return real_show(self, widget, mode, region)
    end
    local Stub = ui._headphonedialog
    ui._headphonedialog = { new = function(_, o)
        local d = Stub:new(o)
        d.dimen = { x = 1, y = 2, w = 3, h = 4 }
        return d
    end }
    doubleTap()
    check(seen and seen.mode == "ui" and seen.region == dialog().dimen, "show refreshes only the dialog region")
    picker():cancel()
    manager.show = real_show
    -- Construction throws: the picker is invalidated and the sentence dropped.
    ui._headphonedialog = { new = function() error("layout failed") end }
    doubleTap()
    eq(plugin._headphone_picker, nil, "a failed build must not leave the picker set")
    eq(plugin._audiobook_pending_start, nil, "a failed build drops the queued sentence")
    eq(count("show Couldn’t open the device list"), 1, "a failed build says so once, so Play does not look dead")
    check(top().timeout, "the notice dismisses itself")
    ui._headphonedialog = Stub
    doubleTap()
    check(picker() and picker().state == "choose" and dialog(), "the next Play opens a picker normally")
    eq(count("show Couldn’t open the device list"), 1, "a working open shows no notice")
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
    check(p.state == "choose" and starts == 0, "no route, no change")
    state.routes[B] = true
    local order = #events
    advance(1)
    check(p.state == "closed" and p.close_reason == "connected" and not dialog(), "closed as connected")
    eq(events[order + 1], "close picker", "the dialog closes before playback starts")
    advance(0)
    check(starts == 1 and plugin._audiobook_pending_start == nil, "the sentence starts once")
    check(plugin:getSetting("bt_device_addr") == B and plugin:getSetting("bt_device_name") == "AirPods Pro",
        "the pair that was ready is saved")
    advance(10)
    check(starts == 1 and count("show Connected") == 0, "one start, no extra notice")
end

for _, cancel in ipairs({false, true}) do
    setup()
    local selected = { text = "A passage", pos0 = "start", pos1 = "end" }
    plugin.media_sync, doc.file = {}, "fixture.epub"
    plugin._audioOutputReady = function() return true end
    plugin._hasMediaOverlays = function() return true end
    plugin._startSmilPlaybackFromSelection = function(_, file, selection, resume)
        check(file == doc.file and selection == selected and resume == false, "the selected passage starts, not a resume")
        starts = starts + 1
    end
    plugin:startAlignedAudioFromSelection(selected)
    advance(0)
    local p = assert(picker())
    if cancel then p:cancel() end
    state.routes[B] = true
    advance(5)
    check(not p:isOpen() and starts == (cancel and 0 or 1),
        "Play narration from here honors the selected passage and Cancel")
end

do -- Disconnect suppresses automatic reconnect, not a subsequent Play.
    setup()
    plugin:holdReadAlongBluetooth(true, "disconnect")
    doubleTap()
    local p = picker()
    advance(1)
    check(p:isOpen() and starts == 0 and #state.restores == 0, "Play waits and connects nothing")
    state.routes[B] = true
    advance(2)
    check(not p:isOpen() and starts == 1 and plugin:getSetting("bt_device_addr") == B,
        "the ready pair starts it and is saved")
    check(plugin:allowReadAlongBluetooth(), "the hold is over")
end

do -- while searching: discovery stops first, then the dialog closes and plays once
    setup()
    doubleTap()
    local p = picker()
    p:scan()
    advance(0.5)
    check(p.state == "scanning" and state.discovery == 1, "searching")
    state.routes[A] = true
    advance(1)
    check(p.state == "closed" and state.stops == 1 and not plugin._bt_scan, "closed, with the search stopped")
    advance(10)
    eq(starts, 1, "one start")
end

do -- while connecting another pair: the attempt is withdrawn as Cancel does; its late result is inert
    setup()
    doubleTap()
    local p = picker()
    local restore = choose(B)
    eq(p.state, "connecting", "connecting")
    local cancels = state.cancels
    state.routes[A] = true
    advance(1)
    check(p.state == "closed" and state.cancels == cancels + 1 and plugin._bt_connect_attempt == nil,
        "closed, with the attempt withdrawn")
    advance(0)
    check(starts == 1 and plugin:getSetting("bt_device_addr") == A, "one start, on the pair that was ready")
    state.routes[B] = true
    restore.finish(true)
    advance(10)
    eq(starts, 1, "the withdrawn attempt never starts a second time")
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
    eq(p.state, "pairing", "pairing")
    state.routes[same and C or A] = true
    advance(1)
    check(p.state == "closed" and stopped == 1, "closed, with the pairing stopped")
    state.pair_done(true)
    advance(10)
    eq(starts, 1, "one start")
    eq(plugin:getSetting("bt_device_addr"), (same and C or A), "the pair that was ready is saved")
end

do -- simultaneous pick of the ready pair: the pick's own path starts it, once
    setup()
    doubleTap()
    local p = picker()
    local restore = choose(A)
    state.routes[A] = true
    advance(1)
    check(p.state == "connecting" and starts == 0, "the attempt on that pair is left to finish")
    restore.finish(true)
    advance(10)
    check(p.state == "closed" and starts == 1, "the attempt starts it once")
    -- The poll wins first: a tap right after finds the dialog closed.
    setup()
    doubleTap()
    p = picker()
    local d = dialog()
    state.routes[B] = true
    advance(1)
    eq(p.state, "closed", "the ready pair closed it")
    for _, row in ipairs(d.item_table) do
        if row.device and row.device.address == A then check(not d:onMenuSelect(row), "a tap after that does nothing") end
    end
    advance(10)
    check(starts == 1 and #state.restores == 0, "one start, and no connection")
end

do -- manual entry never starts narration and never polls
    setup()
    local polls = routePolls()
    check(plugin:openHeadphonePicker(), "the list opens from the menu")
    local p = picker()
    local before = polls()
    state.routes[B] = true
    advance(10)
    check(p.state == "choose" and starts == 0 and polls() == before, "it stays open, and nobody looks at the sound")
end

do -- closed book, sleep and Bluetooth off: nothing starts; the poll stops with the dialog
    for _, case in ipairs({ "cancel", "close", "suspend", "off" }) do
        setup()
        local polls = routePolls()
        doubleTap()
        local p = picker()
        advance(1.5)
        check(polls() > 0, "the poll runs while Play waits")
        if case == "cancel" then p:cancel()
        elseif case == "close" then plugin:onCloseDocument()
        elseif case == "suspend" then plugin:onSuspend()
        else plugin:holdReadAlongBluetooth(true) end
        eq(p.state, "closed", case)
        local after = polls()
        state.routes[A] = true
        advance(10)
        check(starts == 0 and polls() == after, case .. ": nothing starts and the poll stopped")
    end
end

do -- a running wake reconnect of the saved pair reports at once, without waiting for the poll
    setup()
    local wake_done = 0
    local background = { addr = A, callbacks = { function() wake_done = wake_done + 1 end } }
    bt._restore_request = background
    doubleTap()
    local p = picker()
    eq(#background.callbacks, 2, "the dialog listens to the running reconnect")
    state.routes[A] = true
    bt._restore_request = nil
    for _, callback in ipairs(background.callbacks) do callback(true) end
    check(p.state == "closed" and wake_done == 1, "closed, and the wake heard its result too")
    advance(0)
    eq(starts, 1, "the sentence starts")
    advance(10)
    eq(starts, 1, "and only once")
    -- A request with no listener finishes at once in btmanager: leave it alone.
    setup()
    background = { addr = A, callbacks = {} }
    bt._restore_request = background
    doubleTap()
    advance(1.5)
    eq(#background.callbacks, 0, "no listener was added")
end

-- ── The notice while a pair connects, for a Connect that opens no list ──
local C = "AA:BB:CC:DD:EE:FF"
local function headphones() return { name = "Headphones", address = C, paired = true } end
local function finish(ok, reason) return state.restores[#state.restores].finish(ok, reason) end
-- Connects and returns the notice that says so.
local function connect(on_connected)
    ui.btQuickConnect(plugin, headphones(), nil, on_connected)
    return assert(plugin._bt_connect_notice, "no notice says that it connects")
end
local function closedFirst(notice, what)
    check(events[1] == "show " .. notice.text and events[2] == "close " .. notice.text and events[3] == "repaint",
        what .. ": the notice closes and the page is drawn before the result")
end

for _, case in ipairs({ { true, nil, "Connected to Headphones." }, { false, "No audio route", "No audio route" } }) do
    setup()
    local notice = connect()
    step()
    finish(case[1], case[2])
    closedFirst(notice, case[3])
    check(not plugin._bt_connect_notice and events[4] == "show " .. case[3], "one notice with the result: " .. case[3])
end

do -- without PulseAudio, the notice says when no player can reach the headphones; a browser has no text-to-speech engine
    for _, case in ipairs({ { nil, true }, { "bluealsa", true }, { "aplay", false } }) do
        setup()
        bt.hasNativePulse = function() return false end
        plugin.tts_engine = case[1] and { audio_player_type = case[1], findAudioPlayer = noop } or nil
        connect()
        step()
        finish(true)
        eq(events[4] == "show Connected to Headphones.", case[2], (case[1] or "no engine") .. ": " .. events[4])
        eq(events[4]:find("no Bluetooth audio sink was detected", 1, true) ~= nil, not case[2], "the warning only without a player")
        plugin.tts_engine = nil
    end
end

do -- the reader's choice was withdrawn before the connection began
    setup()
    local notice = connect()
    plugin.allowReadAlongBluetooth = function() return false end
    step()
    closedFirst(notice, "withdrawn")
    check(not plugin._bt_connect_notice and not events[4] and #state.restores == 0, "withdrawn: no result, and nothing connects")
end

do -- an older attempt leaves the notice of a newer one alone
    setup()
    connect()
    step()
    local older = state.restores[#state.restores].finish
    local newer = connect()
    older(true)
    check(plugin._bt_connect_notice == newer and not events[4], "the older result changes nothing")
    step()
    finish(true)
    check(not plugin._bt_connect_notice and events[6] == "show Connected to Headphones.", "the newer one ends on its own result")
end

do -- what follows a connection replaces its notice; after a failure it does not run
    setup()
    local notice = connect(function()
        events[#events + 1] = "play queued sentence"
        return true
    end)
    step()
    finish(true)
    closedFirst(notice, "with a sentence")
    check(events[4] == "play queued sentence" and not events[5], "loading should replace the success notice")
    setup()
    connect(function() events[#events + 1] = "play queued sentence" end)
    step()
    finish(false, "No audio route")
    check(count("play queued sentence") == 0, "connection failure must not resume playback")
end

do -- in Fern the status bar shows a connection, so only failures and a lost connection get a notice
    local signs = {}
    T.module("kobo_status_sign", { show = function(sign) signs[#signs + 1] = sign end })
    setup()
    local notice = connect()
    step()
    finish(true)
    closedFirst(notice, "in Fern")
    check(#signs == 0 and not events[4], "the Fern status bar indicates the connection")

    for _, case in ipairs({ { "AirPods Max", "Bluetooth audio device AirPods Max disconnected." },
            { nil, "Bluetooth audio device disconnected." } }) do
        setup()
        plugin:setSetting("bt_device_name", case[1])
        if not case[1] then plugin:setSetting("bt_device_addr", nil) end
        state.routes[A] = true
        ui.startWatcher(plugin)
        step()
        state.routes[A] = nil
        step()
        check(events[1] == "show " .. case[2] and #signs == 0, "the configured disconnect warning is available in Fern")
        state.routes[A] = true
        step()
        check(#events == 1 and #signs == 0, "a background reconnect has no separate notice in Fern")
        ui.stopWatcher(plugin)
    end

    -- From the Bluetooth popup the tapped row reports, and nothing else.
    setup()
    local result, reason
    local pair = headphones()
    local function fromRow()
        result, reason = nil, nil
        ui.btQuickConnect(plugin, pair, nil, nil, nil, pair, nil, function(ok, why) result, reason = ok, why end)
    end
    fromRow()
    check(plugin._bt_connect_attempt and not plugin._bt_connect_notice and #events == 0, "the row reports, so no notice opens")
    step()
    finish(false, "No audio route")
    check(result == false and reason == "No audio route" and #events == 0 and #signs == 0, "the row gets the reason")
    fromRow()
    step()
    finish(true)
    check(result == true and #events == 0 and #signs == 0, "the initiating row is the only feedback")
    bt.disconnect = function() return false end
    bt.getStackType = function() return "bluedroid" end -- nobody to ask whether it worked after all
    state.routes[C] = true
    plugin:setSetting("bt_device_addr", nil)
    fromRow()
    check(result == false and reason:find("Could not disconnect", 1, true) and #events == 0,
        "a Disconnect that failed reaches the row")
end

T.finish()
