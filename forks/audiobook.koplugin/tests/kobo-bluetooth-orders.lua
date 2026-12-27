-- run-host:
-- covers: forks/audiobook.koplugin/btmanager.lua patches/koreader-v2026.07.1-wifi-fixes.patch
-- covers: forks/audiobook.koplugin/btui.lua forks/audiobook.koplugin/btnames.lua
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/headphonepicker.lua
-- covers: patches/KoboStatusPopups.lua forks/audiobook.koplugin/headphonedialog.lua
-- covers: patches/FernBluetoothPopup.lua patches/FernWindow.lua
-- covers: patches/FernConnectionActions.lua
-- scans: patches/koreader-v2026.07.1-*.patch
-- tier: read-along
-- rounds: installed
-- Random orders of On, Off, Play, scans, their Cancel, opening and closing a book, sleep and wake, in the seconds
-- after a wake. Five things hold in every order:
--   Bluetooth ends as the reader asked last, and no turn-on fails.
--   #lost   no Play vanishes: it opens Choose a device or starts, unless the reader gave it up.
--   #sleep  at each kernel sleep Bluetooth is off, or the sleep is blocked.
--   #inuse  Bluetooth never goes off by itself while headphones are ready or narration plays.
--   #scan   nor while a scan runs.
-- Real are Play, the rows of Bluetooth settings with their scan, the Bluetooth popup, Choose a
-- device without its window ("dialog": with it), the Kobo's own btmanager.lua and Fern's quiet Wi-Fi. The driver and headphones are a model.
-- A seed always gives the same order. For a long search, or for one order as text:
--   FERN_ORDERS=awake:1:5000 (awake, quick, sleep, dense, used, cold, hands, lists, cancels, dozes or grid)
-- "power 1.4": BlueZ turns on in 1.4 s, so the switch gets no reply in its 0.7 s, and Busy to another. "busy 1.4": Busy to
--   the first too, as it is already turning on. "refuses": it answers InProgress at once.
-- "tardy": the first power check of each Play gets no answer in time.
--   FERN_ORDER="late 0.8 slow 0.2 book gap 0, 1 off, 0.3 play"     with a sleep: "seed 7 late …", for its details
-- Each prints a line per order, with FERN_TRACE_ORDER=1 also each step. "@FILE" reads the orders from a file.
-- An order starts after a wake whose Bluetooth is on its way back. "cold": it is off, and nobody turned it off by hand.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local session, S = T.use("wifi-world"), 1000000
local PLUGIN, HCI = T.plugin(), "/sys/class/bluetooth/hci0"
local TRACE = os.getenv("FERN_TRACE_ORDER")
local loads = {}
local function run(name)
    loads[name] = loads[name] or assert(loadfile(PLUGIN .. "/" .. name .. ".lua"))
    return loads[name]()
end
local source = assert(io.open(PLUGIN .. "/main.lua")):read("*a")
local opening = assert(source:match("if Device:isKobo%(%) and self%.bt_manager then\n(.-UIManager:scheduleIn%(2, restore%)\n)"))
opening = "local self, Audiobook, UIManager = ...\nlocal bluetooth_action = self:currentReadAlongBluetoothAction()\n" .. opening

local popups = assert(loadfile(T.repo .. "/patches/KoboStatusPopups.lua"))

-- Numbers from a seed, the same on every computer.
local function numbers(seed)
    local x = (seed * 7919 + 12345) % 2147483646 + 1
    for _ = 1, 5 do x = x * 16807 % 2147483647 end
    return function(n) x = x * 16807 % 2147483647; return math.floor(x / 2147483647 * n) + 1 end
end

local Real -- the window of Choose a device (dialogs.lua)
local W, k, D, App, BtUI, Popups, popup, player, page, ask, book_open, settings, loose
local HEADPHONES = "11:22:33:44:55:66"
-- As BlueZ lists it. The Kobo's btmanager.lua keeps that list for 5 seconds.
local DEVICE = 'object path "/org/bluez/hci0/dev_11_22_33_44_55_66"\nstring "Name"\nvariant string "Headphones"\n'
    .. 'string "Paired"\nvariant boolean true\nstring "Connected"\nvariant boolean %s'
local function adapter() return D.since ~= nil and k.clock >= D.since or D.leaves ~= nil and k.clock < D.leaves end
local function powered() return adapter() and D.set ~= nil and k.clock - D.set >= (D.takes or 0.6) * S end
-- Headphones that are ready while somebody wants Bluetooth, with narration or without.
local wanted
local function in_use() return D.ready and powered() and (D.plays or wanted()) or false end
local function broken(rule) D.broken[rule] = (D.broken[rule] or 0) + 1 end
local function manager()
    local bt = T.upvalue(App._initSubmodules, "loadBluetoothManager")(PLUGIN .. "/") -- as every window loads it
    T.upvalue(bt.powerOn, "bt_stack", "bluez")
    bt.hasNativePulse = function() return true end
    bt.writeAtWake = nil
    for _, name in ipairs({ "powerOn", "powerOff" }) do
        local real = bt[name]
        bt[name] = function(self, wait)
            local thread = coroutine.running()
            if thread and wait ~= coroutine.yield then
                D.workers[thread] = true
                local function copy(list) return list and setmetatable({}, { __index = list }) end
                self = setmetatable({ _readalong_power = copy(self._readalong_power), _readalong_shared = copy(self._readalong_shared) },
                    { __index = self })
                local plain = wait
                wait = function(seconds) return plain(seconds + D.slow) end
            end
            return real(self, wait)
        end
    end
    function bt.startDiscovery() D.scanning = powered(); return D.scanning end
    function bt.stopDiscovery() D.scanning = nil end
    function bt.readAlongPulseRoutes() return D.ready and powered() and { [HEADPHONES] = true } or {} end
    function bt.readAlongPulseSink(_, address)
        if D.ready and powered() and (address or HEADPHONES) == HEADPHONES then return "bluez_sink.headphones" end
    end
    function bt.disconnect() D.ready, D.plays = nil, nil; return true end
    function bt.remove() D.ready, D.plays, D.listed = nil, nil, nil; return true end
    return bt
end

local FM, RD = "apps/filemanager/filemanager", "apps/reader/readerui"
local function noop() end
local function new_player(book)
    local plugin = setmetatable({ bt_manager = manager(), path = PLUGIN, _init_ok = true, ui = { document = book and {} or nil },
        getSetting = function(_, name, default) if settings[name] == nil then return default end return settings[name] end,
        setSetting = function(_, name, value) settings[name] = value end }, { __index = App })
    package.loaded[FM].instance = not book and { audiobook = plugin } or nil
    package.loaded[RD].instance = book and { audiobook = plugin } or nil
    player, book_open = plugin, book
    return plugin
end
local function open_page()
    if page then page.closed = true; W.manager:close(page) end
    page = { item_table = BtUI.buildBluetoothMenu(player), updateItems = noop }
    W.manager:show(page)
end
local function close_page()
    if page then page.closed = true; W.manager:close(page); page = nil end
end

local function close_popup() if popup then popup:close(); popup = nil end end
-- `drawn`: the switch was drawn while Bluetooth was on, or off, and is tapped now. nil: as it is.
-- `icon`: with a tap on its icon in the status bar of Home, which turns Bluetooth on after an Off.
local function open_popup(drawn, icon)
    close_popup()
    popup = Popups.openBluetooth({ audiobook = player, ui = { audiobook = player }, bluetoothUI = BtUI, homeBluetooth = icon and not book_open })
    if popup and drawn ~= nil then
        local state = popup.api.state
        popup.api.state = function() return { bt = player.bt_manager, powered = drawn, devices = {} } end
        popup:layout()
        popup.api.state = state
    end
    return popup
end
local function press(id)
    if not popup then return false end
    local stack = k.ui.windows()
    local top = stack[#stack]
    local key = id == "scan" and not popup:control("scan") and "retry" or id
    for _, window in ipairs({ top, top and top.list }) do
        if window.control and window:control(key) then window:activate(key); return true end
    end
    return false
end

-- What the reader asked for last. Off ends every wish before it; a request that is given up is none.
-- "any": either end is right, because the rules don't say.
local function turning_on() return Popups and T.upvalue(Popups.openBluetooth, "powerRequest")(player) end
local function look()
    if ask.on and turning_on() ~= ask.on.request then ask.on = nil end
    if ask.scan and player._bt_settings_scan ~= ask.scan then ask.scan, ask.scanned = nil, true end
    if ask.quick and player._bt_quick_scan ~= ask.quick then ask.quick, ask.scanned = nil, true end
    if ask.waiting == true and not player._audiobook_start_notice then ask.waiting = "lost"; broken("lost") end
end
function wanted()
    look()
    return ask.base or ask.play or ask.list or ask.waiting or ask.scan or ask.quick or ask.scanned or ask.used or false
end
-- Whoever gives up leaves headphones that are ready alone. Without an Off a Play that is given up changes nothing.
local function given_up(what)
    if ask[what] and in_use() then ask.used = true end
    if ask[what] and what == "waiting" and ask.cold then ask.any = ask.any or "until the next Play" end
    if ask[what] and what == "waiting" and ask.first then ask.left = k.clock end
    ask[what] = nil
end

-- Cancel, or the switch, while the popup's own On is turning Bluetooth on. That On is then none: what was asked for
-- before it holds, and a Play that waits is Bluetooth's only user, if nobody else was.
local function take_back(id)
    look()
    local on = ask.on
    if not on then return end
    if not (popup and not popup.closed) then open_popup() end
    popup:activate(id)
    if turning_on() == on.request then return end
    ask.on, ask.base, ask.any = nil, on.base, on.any
    if ask.waiting and not (on.on or ask.base or ask.play or ask.scanned or ask.used) then ask.first = true end
end
-- Choose a device goes away without a pick. It is Bluetooth's only user if that was off before its Play (`list`). While
-- a device connects, it leaves Bluetooth on. A scan that started beside it goes on; without an Off the rules don't say
-- whose Bluetooth it is then.
local function left_list()
    local picker = player._headphone_picker
    if not (picker and ask.list) then return end
    if picker.state == "connecting" or picker.state == "pairing" or D.linked then ask.play, ask.list = true, nil end
    if ask.list and ask.cold and (ask.scan or ask.quick) then ask.any = true end
    given_up("list")
    ask.left = k.clock
end
local act = {}
local function dismiss() -- what stands in front of a page: the notice of a Play that waits, then Choose a device
    close_popup()
    if player._audiobook_start_notice then given_up("waiting"); player:_closeAudiobookStartNotice() end
    act.unpick()
end
local function row(icon)
    for _, item in ipairs(page.item_table) do if item.kobo_icon == icon then return item.callback(page) end end
end
local function front() if not loose then dismiss() end if not page then open_page() end end
function act.off()
    front()
    local before, action = ask, player:currentReadAlongBluetoothAction()
    look()
    -- While the popup's own On turns it on, its switch is Cancel.
    if ask.on and page.item_table[1].text ~= "Turn Bluetooth off" then return take_back("power") end
    ask, D.by_hand = { base = false }, true
    if page.item_table[1].text == "Turn Bluetooth off" then row("power") else
        open_popup(true)
        press("power")
        if player:currentReadAlongBluetoothAction() == action then ask = before end
    end
    D.by_hand = nil
end
-- The same with the row of Bluetooth settings, drawn while Bluetooth was on. The popup's own On may still run.
function act.rowoff()
    front()
    look()
    local bt = player.bt_manager
    local real = bt.isPowered
    bt.isPowered = function() return true end
    page.item_table = BtUI.buildBluetoothMenu(player)
    bt.isPowered = real
    ask, D.by_hand = { base = false }, true
    row("power")
    D.by_hand = nil
end
function act.on()
    front()
    look()
    if page.item_table[1].text ~= "Turn Bluetooth on" then return act.popon() end
    ask.base, ask.any = true, nil
    if ask.on then ask.on.base = true end -- the popup's Cancel takes back only its own On
    row("power")
end
function act.popon() -- in the Bluetooth popup; on Home a tap on its icon can be enough
    if not loose then dismiss(); close_page() end
    look()
    local base, any, before, was_on = ask.base, ask.any, turning_on(), powered()
    ask.base, ask.any = true, nil
    -- While it turns on already, the switch shows On and a tap on it is Cancel.
    if open_popup(false, true) and not popup.model.powered then press("power") end
    local request = turning_on()
    if request and request.pending and request ~= before then ask.on = { request = request, base = base, any = any, on = was_on } end
end
function act.icon() -- a tap on its icon on Home, nothing more: after an Off it turns Bluetooth on, without the popup
    dismiss()
    ask.base, ask.any = true, nil
    D.direct = open_popup(nil, true) == nil
end
function act.popcancel() take_back("dismiss") end
function act.popswitch() take_back("power") end
function act.play()
    if not book_open then return end
    if not loose then dismiss(); close_page() end
    close_popup()
    if player._audiobook_start_notice then return end
    -- Off until now, or its turn-on isn't over, and nobody else wants it on. A second list takes over from the one that
    -- stood here.
    ask.first = ask.list or ask.left == k.clock
        or not (powered() and not player.bt_manager._readalong_power) and not (ask.base or ask.play or ask.scanned or ask.used)
    -- It finds Bluetooth on or off, as Fern shows it, unless that is just going on.
    if ask.any == "until the next Play" and (powered() or not D.set) then ask.any = nil end
    ask.waiting, ask.asked, ask.list = true, true, nil
    D.tardy = D.slow_check
    player:_startReaderAudiobook(function() ask.waiting, ask.list, ask.play, D.plays = nil, nil, true, true end, true)
end
function act.unplay() if player._audiobook_start_notice then given_up("waiting"); player:_closeAudiobookStartNotice() end end
function act.unpick() if player._headphone_picker then left_list(); player._headphone_picker:cancel() end end
function act.again() act.unpick(); act.play() end
function act.again_unplay() act.again(); act.unplay() end
function act.take() -- the first device of the list. Its connection fails after 14 seconds, unless the device gets ready
    local picker = player._headphone_picker
    if picker and picker.devices[1] and picker:select(picker.devices[1]) then ask.cold = true end -- as Connect, it ends an Off
end
-- With its window: ×, the Back key, and a tap beside it, which does nothing.
local function window() return player._headphone_picker and Real and BtUI.window end
function act.close()
    left_list()
    local x = Real.part(window(), "/ink/x.svg")
    Real.tap(window(), x.x + 3, x.y + 3)
end
function act.backkey() left_list(); window():onClose() end
function act.link() D.linked = powered() or nil end -- a device connects, without audio
function act.mute() D.mute = true end -- from here on BlueZ doesn't answer
function act.reconnect() player.bt_manager._restore_request = { addr = HEADPHONES, sent = true, callbacks = {} } end
function act.narrate() player.media_sync = { isPlaying = function() return true end } end
function act.outside() Real.tap(window(), -50, -50) end
function act.pick() if player._headphone_picker then player._headphone_picker:scan() end end
function act.scan()
    front()
    if player._bt_settings_scan or player._bt_scan then return end
    row("search")
    ask.scan, ask.asked = player._bt_settings_scan, true
    if ask.cold and ask.left == k.clock then ask.any = true end -- as in left_list
end
function act.cancel()
    look()
    if not ask.scan then return end
    front()
    look()
    if ask.scan then given_up("scan"); row("search") end
end
function act.quick()
    if not loose then dismiss(); close_page() end
    if player._bt_scan or not player.bt_manager:isPowered() then return end -- the popup offers it only while Bluetooth is on
    if open_popup() and press("scan") then ask.quick, ask.asked = player._bt_quick_scan, true end
end
function act.unquick()
    if not ask.quick then return end
    if open_popup() and popup.bt_scanning and popup:control("dismiss") then given_up("quick"); press("dismiss") end
end
-- The headphones connect by themselves, or go away. Narration ends. If they come while a turn-on that was given up
-- still waits to be undone, both ends are right.
function act.ready()
    if not powered() then return end
    if ask.asked and not wanted() then ask.any = true end
    -- Choose a device takes saved headphones that become ready. That ends an Off, as Connect does.
    if player._headphone_picker and settings.bt_device_addr then ask.base, ask.any = true, nil end
    D.ready = true
end
function act.away() D.ready, D.plays = nil, nil end
function act.stop() D.plays, player.media_sync = nil, nil end
function act.plug() D.charging = true end
function act.unplug() if D.charging then D.charging = nil; player:onNotCharging() end end
-- "Auto-enable for read-along": switched on it ends an Off, and Bluetooth turns on if headphones are saved.
function act.auto()
    dismiss()
    open_page()
    local on = not player.bt_manager:autoReadAlongBluetoothEnabled(player)
    row("bt")
    if on and settings.bt_device_addr then ask.base, ask.any = true, nil
    elseif not ask.base or not on and not powered() then ask.any = true end
end
function act.forget()
    dismiss()
    if open_popup() and press(HEADPHONES .. "-actions") and press("forget") then press("primary") end
end
function act.disconnect()
    dismiss()
    if open_popup() and press(HEADPHONES .. "-actions") then press("connection") end
end
function act.stuck() D.stuck = true end -- from here on the driver takes no 0
function act.balk() D.balks = true end -- it refuses the next 0
function act.page() if not loose then dismiss() end open_page() end
function act.back() close_page() end
local function other_window()
    close_page() -- a page goes with its window
    local book = book_open
    package.loaded[FM].instance, package.loaded[RD].instance = nil, nil
    if book then player:onCloseDocument() end
    player:onCloseWidget()
    D.plays = nil
    new_player(not book)
    setfenv(assert(loadstring(opening)), _G)(player, App, W.manager)
end
function act.swap()
    if not loose then dismiss() end
    close_popup()
    close_page()
    look()
    -- Without an Off, a scan leaves on what it turned on. Before Bluetooth is on, the rules don't say.
    if ask.scan and ask.cold then if powered() then ask.scanned = true else ask.any = true end end
    left_list()
    given_up("scan"); given_up("quick"); given_up("waiting")
    other_window()
end
-- Wi-Fi's wake retry has turned an idle Bluetooth off, and its worker brings it back after `gap` seconds.
local function retry(gap)
    if D.first then D.first = nil else
        if W.quiet.recovery or W.quiet.bluetooth or not powered() then return end
        if not T.upvalue(W.QuietWifi.request, "recoveryCandidate")() then return end
    end
    if D.ready or D.stuck then return end -- it looks for links itself, and lets them be
    D.since, D.set = nil, nil
    local mine = { player = player, radio = player.bt_manager, action = player:currentReadAlongBluetoothAction(), started = k.clock }
    W.quiet.recovery = mine
    player._bt_restore_pending = "native"
    W.manager:scheduleIn(gap, function() if W.quiet.recovery == mine then W.quiet:finishRecovery("lease verified") end end)
end
function act.sleep(random, other)
    local listener, wifi_first = require("ui/network/networklistener"), random(2) == 1
    local lag, again, gap = ({ 0, 0.3, 2 })[random(3)], ({ 0.6, 1.5, 3, 5 })[random(4)], ({ 0, 0.5, 2 })[random(3)]
    close_popup()
    look()
    left_list()
    local pending, on = ask.waiting or ask.scan or ask.quick, ask.cold and wanted()
    local kept = ask.base or ask.play or ask.scanned or ask.used
    D.asleep, k.device.screen_saver_mode = true, true
    if wifi_first then listener:onSuspend(); player:onSuspend() else player:onSuspend(); listener:onSuspend() end
    W.pass(lag)
    if other then other_window(); W.pass(({ 0, 2.6 })[random(2)]) end
    if D.charging and random(2) == 1 then act.unplug(); W.pass(lag) end
    if D.charging then -- no kernel sleep, and Bluetooth stays on
        if adapter() then
            -- It ends a Play or a scan. Against an Off Bluetooth goes off a few seconds after the wake.
            ask.any = ask.any or ask.cold and pending and not kept
            ask.waiting, ask.scan, ask.quick = nil, nil, nil
        else ask = { base = ask.base, cold = ask.cold, any = ask.any } end
        W.pass(5)
    else
        local radio = {}
        if player.onFernPrepareBluetoothSleep then player:onFernPrepareBluetoothSleep(radio) end
        if adapter() and not radio.blocked then broken("sleep") end
        -- A wake brings back what was there. Without an Off that is also what a Play or a scan turned on.
        ask = { base = ask.base or on or false, cold = ask.cold, any = ask.any and true or ask.cold and pending and not kept }
        W.wake_after(60)
    end
    if other == "twice" then other_window() end
    D.asleep, k.device.screen_saver_mode = nil, false
    if wifi_first then listener:onResume(); player:onResume() else player:onResume(); listener:onResume() end
    W.manager:scheduleIn(again, function() retry(gap) end)
end
function act.nap(random) act.sleep(random, true) end -- a book opens or closes between Suspend and Resume
function act.naps(random) act.sleep(random, "twice") end

local AWAKE = { "off", "off", "off", "off", "on", "on", "play", "play", "play", "unplay", "scan", "scan", "scan", "scan",
    "cancel", "cancel", "cancel", "page", "back", "swap", "swap", "pick", "unpick" }
local QUICK, SLEEP = { "quick", "quick", "unquick", "unquick" }, { "sleep", "sleep", "sleep" }
local DENSE = { "off", "on", "popon", "play", "play", "unplay", "scan", "scan", "quick", "cancel", "unquick", "swap", "swap", "pick", "unpick", "back" }
-- used: headphones, narration and the charger. cold: Bluetooth starts off, without an Off. hands: the other changes by hand.
local USED = { "ready", "ready", "ready", "ready", "play", "play", "play", "stop", "away", "plug", "unplug", "sleep", "sleep",
    "off", "off", "on", "scan", "scan", "scan", "cancel", "cancel", "unplay", "unpick", "swap" }
local COLD = { "scan", "scan", "scan", "cancel", "cancel", "play", "play", "unplay", "off", "on", "page", "back", "swap", "sleep" }
local HANDS = { "auto", "auto", "forget", "disconnect", "ready", "nap", "sleep" }
-- lists: Choose a device, opened, picked from, closed and opened again.
local LISTS = { "play", "play", "play", "play", "unpick", "unpick", "unpick", "again", "take", "take", "pick", "link", "ready", "away",
    "off", "off", "on", "popon", "scan", "cancel", "unplay", "swap", "sleep" }
-- cancels: the popup's own On, canceled while it turns on, among the others.
local CANCELS = { "popon", "popon", "popon", "popon", "popcancel", "popcancel", "popcancel", "popswitch", "play", "play", "unplay",
    "unpick", "scan", "scan", "cancel", "off", "off", "on", "swap", "sleep", "take" }
-- dozes: the same with a sleep in between, also on the charger.
local DOZES = { "popon", "popon", "popon", "popon", "popcancel", "popcancel", "popcancel", "popswitch", "sleep", "sleep", "sleep", "nap",
    "plug", "unplug", "play", "scan", "cancel", "off", "on", "swap", "unpick" }
local WAITS = { 0.05, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 1, 1.3, 1.6, 2, 3, 5, 9 }

-- An order as its text: the driver's delays, where the reader is, then each action after a wait in seconds.
-- A loose order acts without first closing what stands in front.
local function written(seed, kinds, dense, kind)
    local random = numbers(seed)
    local text = { ("late %.1f slow %.1f"):format(({ 0, 0.2, 0.4, 0.8, 1.2 })[random(5)], ({ 0, 0.2, 0.5 })[random(3)]) }
    local function add(word) text[1] = text[1] .. " " .. word end
    if random(2) == 1 then add("loose") end
    local saved, auto = random(3) == 1, random(3) == 1 and "auto=" .. tostring(random(2) == 1)
    add(random(4) > 1 and "book" or "home")
    if random(2) == 1 then add("page") end
    local cold = kind == "cold" or kind == "dozes"
    if saved and not cold then add("saved") end
    if cold then add("cold auto=false") elseif auto and kind ~= "lists" then add(auto) end
    if kind == "lists" then
        add(({ "listed auto=false cold", "listed auto=false", "listed auto=true" })[random(3)])
        if random(3) == 1 then add("tardy") end
        if random(4) == 1 then add("charging") end
    end
    if kind == "used" and random(3) == 1 then add("charging") end
    if kind == "hands" then add("listed") end
    add("gap " .. (random(3) == 1 and WAITS[random(12)] or 0))
    if dense then -- a few actions close to each other, around an Off
        text[2] = random(30) / 20 .. " " .. ({ "off", "on", "play", "scan" })[random(4)]
        text[3] = random(50) / 20 .. " off"
        for i = 4, 4 + random(3) do text[i] = random(60) / 20 .. " " .. kinds[random(#kinds)] end
    else
        for i = 2, 2 + random(6) do text[i] = WAITS[random(#WAITS)] .. " " .. kinds[random(#kinds)] end
    end
    return table.concat(text, ", ")
end

local function order(text, seed)
    local random, start, plan = numbers(seed or tonumber(text:match("^seed (%d+)")) or 1), text:match("^[^,]*"), {}
    for wait, name in text:gmatch(", ([%d.]+) ([%l_]+)") do plan[#plan + 1] = { tonumber(wait), name } end
    local late, slow = tonumber(start:match("late ([%d.]+)")), tonumber(start:match("slow ([%d.]+)"))
    local gap, auto = tonumber(start:match("gap ([%d.]+)")), start:match("auto=(%l+)")
    local gone = tonumber(start:match("gone ([%d.]+)")) -- so long the adapter stays after a write of 0
    W = session{ settings = { wifi_was_on = true } }
    k, D = W.k, { free = 0, workers = {}, slow = slow, writes = {}, broken = {} }
    loose = start:find("loose", 1, true) ~= nil
    settings = { bt_device_addr = start:find("saved", 1, true) and HEADPHONES or nil }
    if auto then settings.bt_auto_enable_readalong = auto == "true" end
    k.device.model = "Kobo_monza"
    k.device.powerd.isCharging = function() return D.charging or false end
    k.device.isMTK = function() return true end
    D.charging, D.listed = start:find("charging", 1, true) ~= nil, start:find("listed", 1, true) ~= nil
    D.busy, D.refuses = tonumber(start:match("busy ([%d.]+)")), start:find("refuses", 1, true) ~= nil
    D.takes = D.busy or tonumber(start:match("power ([%d.]+)"))
    D.slow_check = start:find("tardy", 1, true) and true or nil
    os.time = function() return math.floor(k.clock / S) end -- luacheck: ignore
    T.module("audiobook_gettext", function(text) return text end)
    local util = require("ffi/util")
    util.writeToSysfs = function(value, path)
        if path ~= "/dev/wmtBluetooth" then return true end
        local worker = D.workers[coroutine.running() or 0]
        D.writes[#D.writes + 1] = value
        if value == "0" and in_use() and not (D.by_hand or D.asleep) then broken("inuse") end
        if value == "0" and D.scanning and not (D.by_hand or D.asleep) then broken("scan") end
        if value == "0" and (D.stuck or D.balks) then D.balks = nil; return false end
        D.free = math.max(k.clock, D.free, D.leaves or 0) + (value == "1" and 0.7 or 0.1) * S
        if value == "0" and gone and D.since and k.clock >= D.since then D.leaves = D.free + gone * S end
        if value == "0" then D.since, D.set, D.ready, D.linked, D.plays = nil, nil, nil, nil, nil elseif not D.since then D.since = D.free + late * S end
        if worker then W.sleep((D.free - k.clock) / S) else k.clock = D.free end
        return true
    end
    function W.command(line)
        if line == "test -d " .. HCI then return adapter() and 0 or 256 end
        return 0
    end
    function W.pipe(line)
        if line:find("pidof bluetoothd", 1, true) then return "77" end
        if D.mute then return "Error org.freedesktop.DBus.Error.NoReply\n__EXIT:1" end
        if line:find("GetManagedObjects", 1, true) then
            local connected = D.ready or D.linked or false
            return "method return time=1 sender=:1.5\n" .. (D.listed and powered() and DEVICE:format(tostring(connected)) or "") .. "\n__EXIT:0"
        end
        if not line:find('"Powered"', 1, true) then return "" end
        if D.tardy and not coroutine.running() then
            D.tardy, k.clock = nil, k.clock + 0.4 * S
            return "Error org.freedesktop.DBus.Error.NoReply\n__EXIT:1"
        end
        if line:find("Properties.Set", 1, true) and adapter() then
            if D.refuses then return "Error org.bluez.Error.InProgress: " .. HEADPHONES .. " Headphones\n__EXIT:1" end
            local busy = D.busy or D.takes and D.set and not powered()
            D.set = D.set or k.clock
            if busy then return "Error org.bluez.Error.Busy: \n__EXIT:1" end
            if D.takes then
                if D.workers[coroutine.running() or 0] then W.sleep(0.7) else k.clock = k.clock + 0.7 * S end
                return "Error org.freedesktop.DBus.Error.NoReply\n__EXIT:1"
            end
        end
        return "variant boolean " .. tostring(powered()) .. (adapter() and "\n__EXIT:0" or "\n__EXIT:1")
    end
    local lfs = require("libs/libkoreader-lfs")
    local attributes, open = lfs.attributes, io.open
    lfs.attributes = function(path, what)
        if path == HCI then return adapter() and "directory" or nil end
        return attributes(path, what)
    end
    io.open = function(path, ...) -- luacheck: ignore
        if type(path) == "string" and path:sub(1, #HCI) == HCI then
            if adapter() then return { close = noop } end
            return nil, path, 2
        end
        return open(path, ...)
    end
    App, BtUI = run("main"), run("btui")
    for name, value in pairs({ BtUI = BtUI, UIManager = W.manager, InfoMessage = require("ui/widget/infomessage") }) do
        T.upvalue(App._startReaderAudiobook, name, value)
    end
    T.upvalue(App.onSuspend, "Device", k.device)
    T.upvalue(App._powerOffRadio, "BtMediaControl", nil)
    function App._setSleepTimerAside() end
    function App._removeSleepCoverOverride() end
    function BtUI.holdDiscovery() end
    BtUI._headphonedialog = { new = function(_, o) o.update, o.dismiss = noop, noop; return o end }
    Real = nil
    if start:find("dialog", 1, true) then
        Real = T.use("dialogs")
        Real.real()
        BtUI._headphonedialog = { new = function(_, o) BtUI.window = Real.Dialog:new(o); return BtUI.window end }
    end
    local show = BtUI.showPlaybackDevicePicker
    function BtUI.showPlaybackDevicePicker(plugin, connected, opts)
        ask.waiting = nil
        D.lists = (D.lists or 0) + 1
        if not (opts and opts.failure) then ask[ask.first and "list" or "play"] = true else D.failures = (D.failures or 0) + 1 end
        return show(plugin, connected, opts)
    end
    T.module(FM, {}); T.module(RD, {})
    -- The status popups also load the list of devices, and with it the theme.
    T.patch("KoboTheme").tintedIcon = function(file, size) return T.use("widgets").IconWidget:new{ file = file, width = size, height = size } end
    local bluetooth = T.patch("FernBluetoothPopup")
    package.loaded.kobo_theme = nil
    local env = { dofile = function(path)
        if path:find("KoboPopup", 1, true) then return {} end
        return path:find("FernBluetoothPopup", 1, true) and bluetooth or BtUI
    end }
    Popups = setfenv(popups, setmetatable(env, { __index = _G }))()
    local cold = start:find("cold", 1, true) ~= nil
    page, popup, ask = nil, nil, { base = not cold, cold = cold or nil }
    if not cold then D.since, D.set = k.clock, k.clock - S end
    new_player(start:find("book", 1, true) ~= nil)
    player:_takeUpBluetoothSleep() -- as every window does when it opens
    if start:find("page", 1, true) then open_page() end -- open since before the retry
    D.first = true
    if cold then D.first = nil
    elseif gap == 0 then D.first = nil; D.since, D.set = nil, nil
        W.quiet.recovery = { player = player, started = k.clock }
        W.quiet:finishRecovery("ended")
    else retry(gap) end
    for _, step in ipairs(plan) do
        W.pass(step[1])
        look()
        act[step[2]](random)
        if TRACE then print(("%8.2f %-7s want %-5s on %-5s adapter %-5s held %-5s worker %s writes %s"):format(k.clock / S, step[2], tostring(wanted() and true), tostring(powered()), tostring(adapter()), tostring(player:bluetoothTurnedOffByUser()), tostring(W.quiet.bluetooth ~= nil), table.concat(D.writes))) end
    end
    W.pass(45)
    local want, failures = wanted() and true or false, (D.failures or 0) + 0
    for _, text in ipairs(W.rows) do if text:find("^show .*[Cc]ould.*not turn") then failures = failures + 1 end end
    local wakes = 0
    for _, text in ipairs(W.rows) do if text:find("Bluetooth back on after sleep: ok", 1, true) then wakes = wakes + 1 end end
    local told, before = 0, nil
    for _, text in ipairs(W.rows) do
        if before and before:find("nobody waits for it: ok", 1, true) and text == "event FernBluetoothPowerChanged" then told = told + 1 end
        before = text
    end
    return { lists = D.lists or 0, told = told, writes = table.concat(D.writes), wakes = wakes, want = want, on = powered(), adapter = adapter(), failures = failures, text = text, broken = D.broken, any = ask.any }
end

local KINDS = { dense = DENSE, awake = AWAKE, quick = {}, sleep = {}, used = USED, cold = COLD, hands = {}, lists = LISTS, cancels = CANCELS, dozes = DOZES }
for _, list in ipairs({ AWAKE, QUICK }) do for _, name in ipairs(list) do table.insert(KINDS.quick, name) end end
for _, list in ipairs({ AWAKE, SLEEP }) do for _, name in ipairs(list) do table.insert(KINDS.sleep, name) end end
for _, list in ipairs({ AWAKE, HANDS }) do for _, name in ipairs(list) do table.insert(KINDS.hands, name) end end

-- Close times around an Off: a Play that is given up, and an On whose window closes.
local grid = {}
do
    local W7 = { 0.1, 0.3, 0.6, 0.9, 1.3, 1.8, 2.4 }
    local function add(...) grid[#grid + 1] = table.concat({ ... }) end
    for _, driver in ipairs({ { 0, 0 }, { 0, 0.5 }, { 0.4, 0 }, { 0.4, 0.5 }, { 0.8, 0 }, { 1.2, 0.5 } }) do
        local head = ("late %s slow %s book gap 0, "):format(driver[1], driver[2])
        for _, a in ipairs({ 0.2, 1, 2 }) do for _, b in ipairs(W7) do for _, c in ipairs(W7) do
            for _, last in ipairs({ "unplay", "swap" }) do
                add(head, a, " off, ", b, " play, ", c, " ", last)
                add(head, a, " off, ", b, " play, ", c, " ", last, ", 0.3 scan")
            end
            add(head, a, " off, ", b, " on, ", c, " swap")
            add(head, a, " off, ", b, " on, ", c, " swap, 0.4 scan, 0.9 cancel")
        end end end
        for _, b in ipairs({ 0.2, 0.7 }) do for _, c in ipairs({ 0.4, 0.9, 1.3 }) do for _, d in ipairs({ 0.2, 0.6, 1.2 }) do
            for _, e in ipairs(W7) do for _, on in ipairs({ "on", "popon" }) do
                add(head, "0.2 off, ", b, " scan, ", c, " swap, ", d, " ", on, ", ", e, " swap")
            end end
        end end end
    end
end
local function numbered(kind, seed)
    if kind == "grid" then return grid[seed] and order(grid[seed]) end
    return order(written(seed, KINDS[kind], kind == "dense", kind), seed)
end

local function line(r)
    local tags = ""
    for _, rule in ipairs({ "lost", "sleep", "inuse", "scan" }) do if r.broken[rule] then tags = tags .. " #" .. rule end end
    print(("%s %s %s %d%s | %s"):format(r.any and "any" or r.want and "want" or "nowant", (r.any or r.on == r.want) and "right" or "WRONG",
        r.adapter and "adapter" or "clean", r.failures, tags, r.text))
end

local given = os.getenv("FERN_ORDER")
if given then
    if given:sub(1, 1) == "@" then given = assert(io.open(given:sub(2))):read("*a") end
    for text in given:gmatch("[^;\n]+") do line(order(text)) end
end
local kind, first, last = (os.getenv("FERN_ORDERS") or ""):match("(%a+):(%d+):(%d+)")
if kind then
    for seed = tonumber(first), tonumber(last) do local r = numbered(kind, seed); if r then line(r) end end
end
if given or kind then T.check(true); T.finish() end

local function ends_right(r, name)
    local text = (name and name .. ": " or "") .. r.text
    T.check(r.any or r.on == r.want, "Bluetooth ends " .. (r.want and "on: " or "off: ") .. text)
    T.eq(r.failures, 0, "no turn-on fails: " .. text)
    T.eq(r.broken.lost, nil, "no Play vanishes: " .. text)
    if not r.any then T.eq(r.adapter, r.on, "the driver is as Fern shows it: " .. text) end
    T.eq(r.broken.sleep, nil, "the kernel sleeps only with Bluetooth off: " .. text)
    T.eq(r.broken.inuse, nil, "Bluetooth stays on while headphones are ready or play: " .. text)
    T.eq(r.broken.scan, nil, "a scan keeps Bluetooth: " .. text)
end
for _, text in ipairs({
    -- A request that Off withdrew is nobody else's: the canceled scan after it takes its power along.
    "late 0 slow 0 book gap 0, 0.2 play, 0.2 off, 0.7 scan, 0.7 cancel",
    "late 0 slow 0 book gap 0, 0.2 on, 0.2 off, 0.7 scan, 0.7 cancel",
    "late 0.4 slow 0 book gap 0, 0.2 scan, 0.5 off, 1 scan, 1 cancel",
    -- Play has got Bluetooth: the Cancel of the scan that turned it on leaves it on.
    "late 1.2 slow 0.5 book page gap 0, 0.25 off, 1.3 scan, 3 play, 1 cancel",
    "late 1.2 slow 0.5 loose book page gap 0, 0.25 off, 1.3 scan, 3 play, 0.1 cancel",
    -- The book closes during a scan: the Off before it still holds, also with a Play that was given up.
    "late 0 slow 0 book gap 0, 0.2 off, 0.7 scan, 1.3 swap",
    "late 0 slow 0.5 home page gap 0, 1 off, 0.3 scan, 0.1 back, 1 swap, 0.4 scan, 0.7 swap",
    "late 0.8 slow 0.5 book page saved gap 0, 0.6 off, 0.6 cancel, 0.3 scan, 1 play, 0.2 scan, 5 swap, 1.6 unpick",
    -- That shutdown is over before the next window scans.
    "late 0 slow 0 book gap 0, 0.2 off, 2 scan, 0.7 swap, 0.2 scan",
    -- But an On since then counts, of Bluetooth settings or of the Bluetooth popup, also in another window.
    "late 0.2 slow 0.2 loose book gap 1.6, 0.5 scan, 5 off, 1.3 on, 0.6 scan, 0.7 swap",
    "late 0.2 slow 0.2 loose book gap 1.6, 0.5 scan, 5 off, 1.3 popon, 0.6 scan, 0.7 swap",
    "late 1.2 slow 0 loose book saved gap 0, 1 off, 2.4 popon, 0.9 swap, 1.15 scan, 1.55 cancel",
    "late 0 slow 0 book gap 0, 0.2 off, 0.2 on, 0.7 swap",
}) do ends_right(order(text)) end

-- Cancel, or the switch, while the popup's own On is turning Bluetooth on, at many moments: before the driver has the
-- write, before the adapter is there, just after. Nothing stays on that nobody wants, not even the driver behind an Off.
-- A Play that waits for the same turn-on opens Choose a device once; a scan that waits runs.
for _, driver in ipairs({ "late 0 slow 0", "late 0.8 slow 0.5", "late 3 slow 0" }) do
    for _, before in ipairs({ { "cold auto=false gap 0", "" }, { "auto=false gap 0", "9 off, " } }) do
        for _, wait in ipairs({ 0.05, 0.2, 0.4, 0.6, 0.8, 1, 1.3, 1.7, 2.3, 3.5 }) do
            local start = driver .. " loose book page " .. before[1] .. ", " .. before[2]
            for _, kind in ipairs({
                { "alone", "1 popon, %s popcancel", 0 },
                { "with the switch", "1 popon, %s popswitch", 0 },
                { "its window closes after it", "1 popon, %s popcancel, 0.1 swap", 0 },
                { "On again after it", "1 popon, %s popcancel, 0.2 popon", 0 },
                { "and that one too", "1 popon, %s popcancel, 0.2 popon, 0.3 popcancel", 0 },
                { "a Play waits", "1 play, 0.2 popon, %s popcancel", 1 },
                { "a Play after the On", "1 popon, 0.2 play, %s popcancel", 1 },
                { "its list is canceled", "1 play, 0.2 popon, %s popcancel, 6 unpick", 1 },
                { "the list of a Play after the On is canceled", "1 popon, 0.2 play, %s popcancel, 6 unpick", 1 },
                { "a Play that is given up", "1 popon, 0.1 play, %s popcancel, 0.1 unplay" },
                { "a scan waits", "1 scan, 0.2 popon, %s popcancel", 0, true },
                { "a scan after the On", "1 popon, 0.2 scan, %s popcancel", 0, true },
                { "that scan is canceled", "1 popon, 0.2 scan, %s popcancel, 0.3 cancel", 0 },
                { "a canceled scan before it", "1 scan, 0.2 popon, 0.1 cancel, %s popcancel", 0 },
                { "then a sleep", "1 popon, %s popcancel, 0.05 sleep", 0 },
                { "then a sleep a moment later", "1 popon, %s popcancel, 0.6 sleep", 0 },
                { "then two sleeps", "1 popon, %s popcancel, 0.3 sleep, 1.6 sleep", 0 },
                { "its window closes, then a sleep", "1 popon, %s popcancel, 0.05 swap, 0.3 sleep", 0 },
                { "a book opens or closes during the sleep", "1 popon, %s popcancel, 0.3 nap", 0 },
            }) do
                local r = order(start .. kind[2]:format(wait))
                ends_right(r, "Cancel of an On, " .. kind[1])
                if kind[3] then T.eq(r.lists, kind[3], "Cancel of an On, " .. kind[1] .. ": Choose a device: " .. r.text) end
                if kind[4] then T.eq(r.on, true, "Cancel of an On, " .. kind[1] .. ": it ran: " .. r.text) end
            end
        end
    end
end
-- Off by hand while a turn-on still runs, at many moments. The driver takes no off before its adapter is there, so it
-- goes off a few seconds later, and stays on only for what was asked for after that Off.
for _, driver in ipairs({ "late 0 slow 0", "late 0.8 slow 0.5", "late 3 slow 0" }) do
    for _, before in ipairs({ { "cold auto=false gap 0", "" }, { "auto=false gap 0", "9 off, " }, { "saved listed auto=true gap 0", "9 off, " } }) do
        for _, wait in ipairs({ 0.05, 0.4, 0.8, 1.3, 2.3 }) do
            for _, kind in ipairs({
                { "an On in Bluetooth settings", "1 on, %s off", false },
                { "the same, off in Bluetooth settings", "1 on, %s rowoff", false },
                { "an On in the popup", "1 popon, %s rowoff", false },
                { "the same, canceled before the Off", "1 popon, %s popcancel, 0.1 rowoff", false },
                { "a Play", "1 play, %s off", false },
                { "an On and a Play", "1 on, 0.1 play, %s off", false },
                { "a scan", "1 scan, %s off", false },
                { "an On and a scan", "1 on, 0.1 scan, %s off", false },
                { "a device that Choose a device connects", "1 play, 6 take, %s off", false },
                { "Off twice", "1 on, %s off, 0.3 rowoff", false },
                { "its window closes before the Off", "1 on, %s swap, 0.1 off", false },
                { "its window closes after the Off", "1 on, %s off, 0.1 swap", false },
                { "On again", "1 on, %s off, 0.2 on", true },
                { "On again in the popup", "1 on, %s off, 0.2 popon", true },
                { "that one is canceled", "1 on, %s off, 0.2 popon, 0.3 popcancel", false },
                { "On again, then Off again", "1 on, %s off, 0.2 on, 0.3 off", false },
                { "On again in another window", "1 on, %s off, 0.1 swap, 0.1 on", true },
                { "a Play after the Off", "1 on, %s off, 0.2 play", true, 1 },
                { "that Play is given up", "1 on, %s off, 0.2 play, 0.4 unplay", false, 0 },
                { "its Choose a device is canceled", "1 on, %s off, 0.2 play, 6 unpick", false, 1 },
                { "a scan after the Off", "1 on, %s off, 0.2 scan", true },
                { "that scan is canceled", "1 on, %s off, 0.2 scan, 0.4 cancel", false },
                { "a sleep after the Off", "1 on, %s off, 0.1 sleep", false },
                { "a sleep a moment later", "1 on, %s off, 0.6 sleep", false },
                { "a book opens or closes during it", "1 on, %s off, 0.2 nap", false },
                { "two sleeps", "1 on, %s off, 0.3 sleep, 1.6 sleep", false },
                { "a sleep on the charger", "1 on, 0 plug, %s off, 0.1 sleep", false },
                { "On again after a sleep", "1 on, %s off, 0.2 sleep, 1 on", true },
                { "the Off after a wake", "1 sleep, %s off", false },
            }) do
                local r = order(driver .. " loose book page " .. before[1] .. ", " .. before[2] .. kind[2]:format(wait))
                local name = "Off during a turn-on, " .. kind[1]
                ends_right(r, name)
                T.eq(r.on, kind[3], name .. ": the end: " .. r.text)
                if kind[4] then T.eq(r.lists, kind[4], name .. ": Choose a device: " .. r.text) end
            end
        end
    end
end
-- Wi-Fi's worker turns Bluetooth back on after a wake. An Off, then a sleep that ends the worker before the adapter is there.
for _, driver in ipairs({ "late 0 slow 0", "late 0.8 slow 0.2", "late 3 slow 0" }) do
    for _, wait in ipairs({ 0.05, 0.3, 0.8, 1.3, 2.5 }) do
        for _, rest in ipairs({ "0.05 sleep", "0.6 sleep", "0 plug, 0.1 sleep", "0.05 sleep, 5 sleep" }) do
            ends_right(order(driver .. " loose book page gap 0, " .. wait .. " off, " .. rest), "an Off, then a sleep that ends Wi-Fi's worker")
        end
    end
end
-- A wake whose sleep had ended a turn-on: the Off comes before the wake has started its own.
for _, text in ipairs({
    "late 0.4 slow 0 loose book page auto=false gap 0, 0.2 sleep, 0.05 off",
    "late 1.2 slow 0 loose book page cold auto=false gap 0, 1.6 popon, 0.2 sleep, 1.6 sleep, 0.05 off",
    "late 0 slow 0 book auto=false gap 0, 0.2 scan, 0.1 sleep, 0.05 off, 0.3 back",
    "late 0.4 slow 0.2 home page gap 0, 0.3 sleep, 0.3 off, 1.6 cancel",
}) do ends_right(order(text), "an Off right after a wake") end
-- A long sleep on the charger doesn't put that off until the wake.
order("late 3 slow 0 loose book page charging cold auto=false gap 0")
act.on(); W.pass(0.5); act.off(); W.pass(0.2)
k.device.screen_saver_mode = true
player:onSuspend()
W.pass(9)
T.eq(table.concat(D.writes), "10", "an Off during a turn-on, then a long sleep on the charger: off during the sleep")
T.check(not adapter(), "and its driver")
-- A canceled On, then a sleep on battery. The driver refuses the late off, and the check before the kernel's sleep does it:
-- the wake still leaves Bluetooth off, as only that On had wanted it.
order("late 1.2 slow 0 loose book page cold auto=false gap 0")
act.popon(); W.pass(0.3); act.popcancel(); act.balk(); W.pass(0.1)
k.device.screen_saver_mode = true
player:onSuspend()
W.pass(9)
T.eq(table.concat(D.writes), "10", "a canceled On, then a sleep: the driver refuses the late off")
T.check(adapter(), "and stays on")
player:onFernPrepareBluetoothSleep({})
T.check(not adapter(), "the check before the kernel's sleep turns it off")
W.wake_after(60)
k.device.screen_saver_mode = false
player:onResume()
W.pass(9)
T.eq(table.concat(D.writes), "100", "and the wake leaves it off")
-- Whoever gives up leaves Bluetooth on for headphones that are ready. It stays on when they have no route for a moment,
-- also at the look that an Off or a wake has planned.
for _, kind in ipairs({
    { "a canceled scan", "cold auto=false gap 0, 1 on, 0.3 off, 0.2 scan, 1.8 ready, 0.2 cancel, 0.1 away, 5 ready" },
    { "a scan in the popup", "cold auto=false gap 0, 1 on, 0.3 off, 0.2 scan, 1.8 quick, 0.1 ready, 0.1 cancel, 0.1 unquick, 0.1 away" },
    { "a wake on the charger", "charging auto=false gap 0, 9 off, 1 scan, 3 ready, 0.2 cancel, 1 sleep, 0.2 away" },
}) do
    local r = order("late 0 slow 0 loose book page " .. kind[2])
    ends_right(r, "Bluetooth kept on for headphones, " .. kind[1])
    T.eq(r.on, true, "Bluetooth kept on for headphones, " .. kind[1])
end
-- On, then Off: the Off and the end of that turn-on share one look.
for _, off in ipairs({ "off", "rowoff" }) do
    order("late 3 slow 0 loose book page cold auto=false gap 0")
    local real, looks = App.bluetoothGivenUp, 0
    function App.bluetoothGivenUp(self, for_list, late) if late then looks = looks + 1 end return real(self, for_list, late) end
    act.on(); W.pass(0.3); act[off](); W.pass(20)
    App.bluetoothGivenUp = real
    T.eq(looks, 1, "On, then Off in Bluetooth settings: one look")
    T.check(not adapter(), "which turns the driver off")
end
-- On Home a tap on the icon after that Off turns Bluetooth on at once, also while the turn-on before it still runs.
for _, wait in ipairs({ 0.6, 1, 2, 5 }) do
    local r = order("late 3 slow 0 loose home cold auto=false gap 0, 1 on, 0.5 off, " .. wait .. " icon")
    T.check(D.direct, "the first tap after an Off turns Bluetooth on without the popup, after " .. wait .. " s")
    ends_right(r, "the first tap after an Off during a turn-on")
end
-- Bluetooth was on already, although the popup still showed Off: the Cancel leaves it on.
for _, start in ipairs({ "book auto=false gap 0, 9 page", "book cold auto=false gap 0, 1 on, 9 page", "book auto=false gap 0, 9 off, 1 play, 9 page" }) do
    for _, wait in ipairs({ 0, 0.05, 0.3, 0.6, 1 }) do
        order("late 0 slow 0 loose " .. start)
        open_popup(false)
        press("power")
        W.pass(wait)
        if turning_on() then popup:layout(); press("dismiss") end
        W.pass(9)
        T.check(powered(), "Cancel of an On while Bluetooth is on leaves it on, after " .. wait .. " s: " .. start)
    end
end

-- A sleep after the Cancel, on the charger too. The wake turns Bluetooth on only for something else that wants it.
for _, kind in ipairs({
    { "on the charger", "charging cold auto=false gap 0, 1 popon, 0.3 popcancel, 0.1 sleep", false, "10" },
    { "it was on before", "auto=false gap 0, 9 page, 0.1 popon, 0.1 popcancel, 0.1 sleep", true },
    { "an On in Bluetooth settings before it", "cold auto=false gap 0, 1 on, 0.1 popon, 0.1 popcancel, 0.1 sleep", true },
    { "an On in Bluetooth settings after it", "cold auto=false gap 0, 1 popon, 0.2 popcancel, 0.1 on, 0.1 sleep", true },
    { "a scan before it that ran to its end", "cold auto=false gap 0, 1 scan, 20 popon, 0.1 popcancel, 0.1 sleep", true },
    { "Auto-enable", "cold auto=true gap 0, 1 popon, 0.3 popcancel, 0.1 sleep", true },
    -- That Cancel is over once anything wants Bluetooth again: here the switch, which later goes off again.
    { "Auto-enable on and off after the wake", "saved listed late 0.8 cold auto=false gap 0, 1 popon, 0.3 popcancel, 0.05 sleep, 9 auto, 20 auto, 5 sleep", true },
    { "the same in another window", "saved listed late 3 cold auto=false gap 0, 1 popon, 0.3 popcancel, 0.05 sleep, 2 swap, 1 auto, 20 auto, 3 sleep", true },
    -- An Off by hand ends what the wake retry of Wi-Fi still owes. Without that Off its restore goes on.
    { "an Off during Wi-Fi's wake retry, on the charger", "charging auto=false gap 1.6, 0.2 off, 0.1 popon, 0.1 popcancel, 0.05 sleep", false, "10" },
    { "the same, the adapter comes just before the sleep", "late 0.8 charging auto=false gap 3, 0.2 off, 0.1 popon, 0.7 popcancel, 0.8 sleep", false, "10" },
    { "the same retry without an Off", "charging auto=false gap 3, 0.2 popon, 0.1 popcancel, 0.05 sleep", true },
    { "the adapter comes after the sleep's check", "late 3 cold auto=false gap 0, 1 popon, 0.3 popcancel, 0.1 sleep", false, "10" },
    { "the same on the charger", "late 3 charging cold auto=false gap 0, 1 popon, 0.3 popcancel, 0.1 sleep", false, "10" },
    { "the same, and an On after the wake", "late 3 cold auto=false gap 0, 1 popon, 0.3 popcancel, 0.1 sleep, 0.2 on", true, "11" },
}) do
    local r = order((kind[2]:find("late", 1, true) and "" or "late 0 ") .. "slow 0 loose book page " .. kind[2])
    T.eq(r.on, kind[3], "a canceled On, then a sleep, " .. kind[1] .. ": the end")
    if kind[4] then T.eq(r.writes, kind[4], "a canceled On, then a sleep, " .. kind[1] .. ": the writes") end
    T.eq(r.adapter, r.on, "a canceled On, then a sleep, " .. kind[1] .. ": the driver")
    T.eq(r.broken.sleep, nil, "a canceled On, then a sleep, " .. kind[1] .. ": the kernel sleeps only with Bluetooth off")
end

-- One order for each kind of fault that was open when these checks were written.
for _, kind in ipairs({
    { "a Play that is given up leaves Bluetooth on", "late 0 slow 0 book gap 0, 2 off, 0.9 play, 0.3 unplay" },
    { "the same, its book closes", "late 0.8 slow 0.5 book gap 0, 0.9 play, 2.45 off, 1.5 play, 1.8 swap" },
    { "a canceled scan of the popup leaves Bluetooth on", "late 0.2 slow 0.5 book gap 0.5, 0.65 scan, 0.6 off, 1.65 quick, 2.1 scan, 2.65 unquick" },
    { "an On whose window closes", "late 0.4 slow 0.2 home gap 0, 1.5 scan, 1.65 off, 1.8 on, 0.75 swap" },
    { "an On in the popup whose window closes", "late 0.8 slow 0.5 book page gap 0, 1.4 scan, 1.3 off, 3 unpick, 2 popon, 0.25 swap" },
    { "an On without an Off whose window closes", "late 1.2 slow 0.2 loose book page cold auto=false gap 0, 3 on, 2 swap" },
    { "a book that closes after a wake takes its turn-on along", "seed 558 late 0.4 slow 0.2 loose book gap 0, 0.6 sleep, 0.4 swap" },
    { "a scan before Wi-Fi gives Bluetooth back, canceled", "late 1.2 slow 0.2 loose book gap 0.7, 0.1 scan, 0.7 cancel" },
    { "an On just before a sleep", "seed 327 late 1.2 slow 0.2 loose home auto=true gap 0, 0.3 off, 1 scan, 0.1 cancel, 2 on, 1 sleep" },
    { "an On in the popup just before a sleep", "late 1.2 slow 0 book auto=false gap 0, 9 off, 1 popon, 0.1 sleep" },
    { "an On right before an Off, then a sleep", "late 1.2 slow 0 loose book page auto=false gap 0, 9 off, 1 on, 0.2 off, 0.2 sleep" },
    { "an On, then two sleeps close together", "seed 865 late 0.4 slow 0.2 loose home auto=true gap 0, 1 page, 0.1 sleep, 0.3 off, 0.5 on, 1.3 sleep, 0.5 sleep" },
    { "a Play just after an On vanishes", "late 0 slow 0 loose book gap 0.05, 0.2 on, 1.3 off, 1.8 on, 0.25 play" },
    { "a canceled scan with headphones ready", "late 1.2 slow 0.5 loose home gap 0, 1.6 off, 9 scan, 4.4 ready, 0.7 cancel" },
    { "a canceled scan during narration", "late 0 slow 0 loose book gap 0, 3 off, 2 scan, 3 ready, 0.5 play, 0.5 cancel" },
    { "a book that opens or closes during a sleep: the wake", "seed 1301 late 0.2 slow 0.2 book listed gap 0, 5 nap, 0.6 cancel" },
    { "a book that opens or closes during a sleep: the kernel sleep", "seed 2044 late 0.0 slow 0.2 book listed gap 0, 0.5 nap, 0.8 play" },
    { "two windows during one sleep, unplugged after the first", "seed 5 late 0 slow 0 book charging gap 0, 5 naps, 0.6 page" },
    -- Right today: a sleep on the charger, and a scan after it.
    { "a sleep on the charger", "late 0 slow 0 loose book charging gap 0, 3 off, 2 play, 4 unpick, 1 sleep, 2 ready, 1 play, 1 scan, 1 cancel" },
    { "a scan that turned Bluetooth on is canceled", "late 0.2 slow 0 book cold auto=false gap 0, 0.5 scan, 4 cancel" },
    { "its book closes", "late 0.2 slow 0 book cold auto=false gap 0, 0.5 scan, 4 swap" },
    -- Whoever gives up leaves Bluetooth on for these.
    { "a scan while Wi-Fi's worker still ends for a Play that was given up", "late 0 slow 0 book gap 0, 1 off, 0.1 play, 0.1 unplay, 0.3 scan" },
    { "a Play in the book that opens", "late 0.4 slow 0 home gap 0, 9 off, 2 scan, 0.6 swap, 0.05 play" },
    { "a Play with headphones ready, which then go away", "late 0 slow 0 loose book gap 0, 9 off, 2 scan, 3 ready, 0.5 play, 0.2 away, 0.3 cancel" },
    { "a scan that ran to its end", "late 0 slow 0 book gap 0, 9 off, 1 scan, 9 back, 3 scan, 2 cancel" },
    { "an On, then Forget device", "late 1.2 slow 0 loose book auto=true listed gap 0, 3 off, 0.4 auto, 1.3 pick, 0.4 on, 3 forget" },
    { "a scan that Forget device ends", "seed 2928 late 0 slow 0.2 loose book saved listed gap 0, 9 off, 0.05 page, 5 nap, 0.6 scan, 9 forget" },
    { "a Play before a sleep doesn't count after it", "late 0 slow 0 book gap 0, 9 off, 1 play, 5 unpick, 1 sleep, 9 play, 0.2 unplay" },
}) do ends_right(order(kind[2]), kind[1]) end

-- A turn-on of the wake that has its answer is over: no later window asks for it again.
local once = order("late 0 slow 0 book cold auto=false gap 0, 0.2 on, 3 sleep, 9 swap, 3 swap")
ends_right(once, "a wake, then other windows")
T.eq(once.wakes, 1, "the wake turns Bluetooth on once")

-- Each write of the driver, and how often Bluetooth went off by itself: seldom, never during a sleep, and announced.
for _, kind in ipairs({
    { "a newer scan goes on with Bluetooth", "late 0 slow 0 book gap 0, 9 off, 1 play, 0.1 unplay, 0.1 scan", "101", 0 },
    { "an Off by hand writes for itself", "late 0 slow 0 book gap 0, 9 off, 1 scan, 3 off", "1010", 0 },
    { "a canceled scan, before Bluetooth is on", "late 0 slow 0 book gap 0, 9 off, 1 scan, 0.7 cancel", "1010", 1 },
    { "a canceled scan", "late 0 slow 0 book gap 0, 9 off, 1 scan, 3 cancel", "1010", 1 },
    { "a Play that a sleep on the charger ends, against an Off", "seed 5 late 0.4 slow 0 book charging gap 0, 9 off, 1 play, 0.2 sleep", "1010", 1 },
    { "a scan that a sleep on the charger ends, against an Off", "late 0 slow 0 book charging gap 0, 9 off, 1 scan, 3 sleep", "1010", 1 },
    { "the same, and a scan right after the wake", "late 0 slow 0 book charging gap 0, 9 off, 1 scan, 3 sleep, 1 scan", "101", 0 },
}) do
    local r = order(kind[2])
    ends_right(r, kind[1])
    T.eq(r.writes, kind[3], kind[1] .. ": the writes")
    T.eq(r.told, kind[4], kind[1] .. ": announced")
end

-- What the random orders leave out: a driver that takes no 0, an adapter that goes away late, and one that comes later
-- than 1.2 s. The ends are fixed: on or off, the writes, how often the reader is told that it failed.
for _, kind in ipairs({
    { "an Off that fails", "late 0 slow 0 book page gap 0, 9 stuck, 0.1 off", true, "10", 1 },
    { "a canceled scan whose off fails: one attempt", "late 0 slow 0 book page gap 0, 9 off, 1 scan, 3 stuck, 0.1 cancel", true, "1010", 1 },
    { "the same, its book closes", "late 0 slow 0 book page gap 0, 9 off, 1 scan, 3 stuck, 0.1 swap", true, "1010", 0 },
    { "an Off during Choose a device that fails: one attempt", "late 0 slow 0 loose book page gap 0, 9 off, 1 play, 3 stuck, 0.1 off", true, "1010", 0 },
    { "a canceled Choose a device whose off fails: one attempt", "late 0 slow 0 book gap 0, 9 off, 1 play, 3 stuck, 0.1 unpick", true, "1010", 0 },
    { "a sleep whose off fails", "late 0 slow 0 book gap 0, 9 stuck, 0.1 sleep", true, "1000", 0 },
    { "the adapter goes a second late", "late 0 slow 0 book gone 1 gap 0, 9 off, 0.2 on", true, "101", 0 },
    { "it goes after the Off has given up: an On in that time fails", "late 0 slow 0 book gone 2 gap 0, 9 off, 0.2 on", false, "10", 2 },
    { "an On after that time", "late 0 slow 0 book page gone 2 gap 0, 9 off, 9 on", true, "101", 1 },
    { "the same at a sleep", "late 0 slow 0 book gone 2 gap 0, 9 sleep", true, "1001", 0 },
    { "an On, the adapter comes after 3 s", "late 3 slow 0 book gap 0, 9 off, 9 on", true, "101", 0 },
    { "the same, its book closes", "late 3 slow 0 book gap 0, 9 off, 9 on, 0.1 swap", true, "101", 0 },
    { "the same, a sleep", "late 3 slow 0 book gap 0, 9 off, 9 on, 0.1 sleep", true, "1011", 0 },
    { "a Play, BlueZ's reply comes late", "late 0 slow 0 book cold auto=false power 1.4 gap 0, 1 play", true, "1", 0 },
    { "the same with an On", "late 0 slow 0 book cold auto=false power 1.4 gap 0, 1 on", true, "1", 0 },
    { "the same with a scan", "late 0 slow 0 book cold auto=false power 1.4 gap 0, 1 scan", true, "1", 0 },
    { "a wake, BlueZ's reply comes late", "late 0 slow 0 book cold auto=false power 1.4 gap 0, 1 on, 9 sleep", true, "101", 0, 1 },
    { "the same without an On before it", "late 0 slow 0 book auto=false power 1.4 gap 0, 9 sleep", true, "101", 0, 1 },
    { "a Play, BlueZ is busy turning on", "late 0 slow 0 book cold auto=false busy 1.4 gap 0, 1 play", true, "1", 0 },
    { "a wake, BlueZ is busy turning on", "late 0 slow 0 book auto=false busy 1.4 gap 0, 9 sleep", true, "101", 0, 1 },
    { "BlueZ stays busy: Play says so", "late 0 slow 0 book cold auto=false busy 99 gap 0, 1 play", false, "1", 1 },
    { "BlueZ never turns on: Play says so", "late 0 slow 0 book cold auto=false power 99 gap 0, 1 play", false, "1", 1 },
    { "BlueZ refuses: Play says so", "late 0 slow 0 book cold auto=false refuses gap 0, 1 play", false, "1", 1 },
    { "a scan canceled before it comes", "late 3 slow 0 book gap 0, 9 off, 9 scan, 1 cancel", false, "1010", 0 },
    { "an Off before it comes", "late 3 slow 0 book gap 0, 1 off", false, "10", 0 },
}) do
    local r = order(kind[2])
    T.eq(r.on, kind[3], kind[1] .. ": the end")
    T.eq(r.writes, kind[4], kind[1] .. ": the writes")
    T.eq(r.failures, kind[5], kind[1] .. ": told")
    -- The log names BlueZ's error, and nothing of what stands behind the name.
    local expected = kind[2]:find("refuses", 1, true) and "InProgress" or kind[2]:find("busy", 1, true) and "Busy"
        or kind[2]:find("power", 1, true) and "NoReply" or ""
    local named = {}
    for _, row in ipairs(W.rows) do named[#named + 1] = row:match("power request not confirmed, BlueZ: (.*)") end
    T.eq(named[1] or "", expected, kind[1] .. ": the log")
    if kind[6] then T.eq(r.wakes, kind[6], kind[1] .. ": the wake itself turns Bluetooth on") end
    T.eq(r.broken.sleep, nil, kind[1] .. ": the kernel sleeps only with Bluetooth off")
end

-- Choose a device with its real window. A Play that turned Bluetooth on only for it gives it back when the list goes away
-- without a pick (the maintainer's choice): the end, on or off, and each write of the driver.
for _, kind in ipairs({
    { "× after an Off", "9 off, 1 play, 3 close", false, "1010" },
    { "× when Bluetooth was not on yet", "0.2 play, 3 close", false, "10", "cold" },
    { "the Back key", "9 off, 1 play, 3 backkey", false, "1010" },
    { "a tap beside the window does nothing", "9 off, 1 play, 3 outside", true, "101" },
    { "its book closes", "9 off, 1 play, 3 swap", false, "1010" },
    { "its book closes, without an Off", "0.2 play, 3 swap", false, "10", "cold" },
    { "a sleep", "9 off, 1 play, 3 sleep", false, "1010" },
    { "a sleep, without an Off: the wake leaves it off", "0.2 play, 3 sleep", false, "10", "cold" },
    { "a sleep on the charger", "9 off, 1 play, 3 sleep", false, "1010", "charging" },
    { "× during its scan", "9 off, 1 play, 3 pick, 2 close", false, "1010" },
    { "× after its scan", "9 off, 1 play, 3 pick, 9 close", false, "1010" },
    { "× after a connection that failed", "9 off, 1 play, 3 take, 20 close", false, "1010" },
    { "it was on before", "9 play, 3 close", true, "1" },
    { "it was on before, from a Play that was canceled", "0.2 play, 0.3 unplay, 5 play, 3 close", true, "1", "cold" },
    { "a device is connecting", "9 off, 1 play, 3 take, 5 close", true, "101" },
    { "headphones reconnect by themselves", "9 off, 1 play, 3 reconnect, 1 close", true, "101" },
    { "a device is connected, without audio", "9 off, 1 play, 3 link, 1 close", true, "101" },
    { "the same while Wi-Fi's worker still runs", "1.2 off, 0.4 off, 1.7 off, 1.05 play, 2.6 link, 0.05 close", true, "101", "late 0.4 slow 0.5" },
    { "a device connects by itself: the list closes", "9 off, 1 play, 3 ready, 3 stop, 1 away", true, "101" },
    { "headphones are ready at the ×", "9 off, 1 play, 3 ready, 0.1 close", true, "101" },
    { "narration plays", "9 off, 1 play, 3 narrate, 1 close", true, "101" },
    { "narration played, then a scan is canceled", "9 off, 1 play, 3 narrate, 1 close, 1 stop, 1 scan, 3 cancel", true, "101" },
    { "On in the Bluetooth popup during the list", "9 off, 1 play, 3 popon, 2 close", true, "101", "loose" },
    { "the same, its book closes", "9 off, 1 play, 3 popon, 2 swap", true, "101", "loose" },
    { "an On before the Play, still open", "9 off, 1 on, 0.1 play, 3 close", true, "101", "loose" },
    { "Auto-enable asks after the list did", "1 swap, 0.1 play, 5 close", true, "1", "home cold auto=true" },
    { "an Off during the list writes once", "9 off, 1 play, 3 off", false, "1010" },
    { "the list again at once: it keeps Bluetooth", "9 off, 1 play, 3 again", true, "101" },
    { "and gives it back", "9 off, 1 play, 3 again, 3 close", false, "1010" },
    { "the list again a moment later", "9 off, 1 play, 3 close, 0.2 play, 3 ready, 3 stop", true, "10101" },
    { "a Play that took over from the list is canceled", "9 off, 1 play, 3 again_unplay", false, "1010" },
    { "while Wi-Fi's worker still runs", "1.2 off, 0.4 off, 1.7 off, 1.05 play, 2.65 swap", false, "1010", "late 0.4 slow 0.5" },
    { "BlueZ doesn't answer", "9 off, 1 play, 3 mute, 1 close", true, "101" },
    { "it was on, but Play's power check had no answer", "9 play, 3 close", true, "1", "tardy" },
    { "the same after an Off and a scan that ran to its end", "9 off, 1 scan, 9 back, 3 play, 3 close", true, "101", "tardy" },
    { "a Play canceled before the adapter came left Bluetooth off", "0.2 play, 0.75 unplay, 3 play, 5 close", false, "10", "late 0.4 slow 0 cold" },
    { "the list again at once, and its Play gets no answer", "0.2 play, 3 again, 3 close", false, "10", "cold tardy" },
    { "a second Play while the turn-on of a canceled one still runs", "0.2 play, 1 unplay, 0.2 play, 3 close", false, "10", "cold tardy" },
    { "in a book that has just opened, without Auto-enable", "1 swap, 0.1 play, 5 close", false, "10", "home cold" },
    { "Auto-enable, long after the book opened", "1 swap, 0.1 off, 0.5 play, 3 take, 20 close, 5 play, 3 close", false, "101010", "home auto=true" },
    { "right after a wake, in a book that has just opened", "9 sleep, 0.1 swap, 0.3 play, 0.6 take, 20 close", true, "101", "home saved auto=true" },
    { "a scan in Bluetooth settings shares its turn-on with Play", "1.2 off, 0.3 scan, 0.1 play, 1.9 close", true, "101", "late 0 slow 0.5 loose page" },
    { "and is canceled after it", "1.2 off, 0.3 scan, 0.1 play, 1.9 close, 0.5 cancel", false, "1010", "late 0 slow 0.5 loose page" },
}) do
    local start = kind[5] or ""
    if not start:find("late", 1, true) then start = "late 0 slow 0 " .. start end
    if not start:find("home", 1, true) then start = start .. " book" end
    if not start:find("auto=", 1, true) then start = start .. " auto=false" end
    local r = order(start .. " listed dialog gap 0, " .. kind[2])
    T.eq(r.on, kind[3], "Choose a device, " .. kind[1] .. ": the end")
    T.eq(r.writes, kind[4], "Choose a device, " .. kind[1] .. ": the writes")
    T.eq(r.failures, 0, "Choose a device, " .. kind[1] .. ": no turn-on fails")
    T.eq(r.broken.scan, nil, "Choose a device, " .. kind[1] .. ": a scan keeps Bluetooth")
end

-- Auto-enable takes over an On that is still open. A Disconnect after it holds over a sleep, but the On counts.
order("late 0 slow 0 book saved listed auto=false gap 0, 9 off, 1 on, 0.1 auto, 2 ready, 1 disconnect, 1 sleep")
T.check(powered() and not player:allowReadAlongBluetooth(), "a sleep leaves a Disconnect alone")
order("late 0.8 slow 0 book saved auto=false gap 0, 9 off, 1 on, 0.2 auto, 0.1 auto, 0.1 sleep")
T.check(powered(), "an On that Auto-enable took over goes on after a sleep")

-- A book opens during a sleep and asks for its password: no window hears of the wake. The next one wakes for it.
local function unheard_wake(charging)
    order("late 0 slow 0 home auto=false" .. charging .. " gap 0, 9 page")
    k.device.screen_saver_mode = true
    player:onSuspend()
    player:onCloseWidget()
    W.pass(60)
    k.device.screen_saver_mode = false
    W.pass(60)
    new_player(true)
    player:_takeUpBluetoothSleep()
end
for _, charging in ipairs({ "", " charging" }) do
    unheard_wake(charging)
    W.pass(9)
    T.check(powered() and player:allowReadAlongBluetooth(), "a window that opens after the wake doesn't sleep" .. charging)
end
-- A new sleep begins before that window has woken: it sleeps on, until the wake it hears of.
unheard_wake("")
k.device.screen_saver_mode = true
player:onSuspend()
W.pass(9)
T.check(not adapter() and not player:allowReadAlongBluetooth(), "a sleep before the late wake: the window sleeps, with Bluetooth off")
k.device.screen_saver_mode = false
player:onResume()
W.pass(9)
T.check(powered() and player:allowReadAlongBluetooth(), "its own wake turns Bluetooth back on")
-- It closes before it has woken: the next window wakes instead.
unheard_wake("")
player:onCloseWidget()
W.pass(9)
new_player(false)
player:_takeUpBluetoothSleep()
W.pass(9)
T.check(powered() and player:allowReadAlongBluetooth(), "a window that closes before the late wake leaves it to the next")

order("late 0.2 slow 0.5 loose book page gap 0.5, 0.65 scan, 0.6 off, 1.65 quick, 2.1 scan, 2.65 unquick")
T.eq(page.item_table[1].text, "Turn Bluetooth on", "Bluetooth settings show that it went off again")
order("late 0 slow 0 book gap 0, 9 off, 1 scan, 9 back")
for _, name in ipairs({ "media_sync", "sync_controller" }) do
    player[name] = { isPlaying = function() return true end }
    T.check(player:giveBluetoothBack() and powered() and player:bluetoothKeptOn(), "narration keeps Bluetooth on: " .. name)
    player[name] = nil
end
T.check(player:giveBluetoothBack() and not adapter(), "without it, Bluetooth goes off")
T.check(table.concat(W.rows, "\n"):find("Bluetooth off: ok write ms 100 wait ms 0\n", 1, true), "the log has both times")

-- Forget device fails in the popup while something else is under way. Every tap after it is answered by what is drawn:
-- Pair new device follows the scan of Bluetooth settings, and its Cancel is that scan's own.
local function failed_forget(start, before)
    order("late 0 slow 0 loose listed auto=false " .. start)
    before()
    W.pass(3) -- a scan runs for 8 seconds
    player.bt_manager.remove = function() return false end
    open_popup()
    T.check(press(HEADPHONES .. "-actions") and press("forget") and press("primary"), "Forget device is confirmed")
    W.pass(0.1)
    T.check(popup.forgetFailed and popup:control("retry") and popup:control("scan"), "it fails, with Retry and Pair new device")
end
local ON, OFF = "book gap 0, 9 page", "book gap 0, 9 off, 1 page" -- Bluetooth is on already, or only for the scan
for _, start in ipairs({ ON, OFF }) do
    failed_forget(start, act.scan)
    popup:activate("retry")
    W.pass(0.1)
    T.check(k.ui.windows()[#k.ui.windows()] ~= popup, "Retry asks again")
    failed_forget(start, act.scan)
    local scan = player._bt_scan
    popup:activate("scan")
    W.pass(0.1)
    T.eq(popup.model.title, "Searching for devices…", "Pair new device shows the scan that runs")
    T.eq(player._bt_scan, scan, "and starts no second one")
    open_popup()
    T.eq(popup.model.title, "Searching for devices…", "also in a popup that opens again")
    popup:activate("dismiss")
    W.pass(3)
    T.check(not player._bt_scan and not player._bt_settings_scan and not player._bt_quick_scan, "Cancel ends it for both")
    T.eq(page.item_table[1].text, start == ON and "Turn Bluetooth off" or "Turn Bluetooth on", "Bluetooth settings show it")
    T.eq(powered(), start == ON, "Bluetooth is as after Cancel in Bluetooth settings")
    T.check(popup.model.title ~= "Searching for devices…" and not popup.forgetFailed, "and the popup is done with it")
end
failed_forget(ON, act.scan)
popup:activate("scan")
W.pass(9)
T.check(not player._bt_scan and popup.bt_discovered and popup.model.title == "No new devices found", "it runs to its end: the popup shows what it found")
T.check(popup:control("retry"), "with Retry")
popup:activate("retry")
W.pass(1)
T.check(player._bt_scan and popup.model.title == "Searching for devices…", "which scans for the popup itself")
failed_forget(ON, function() end)
player._bt_connect_attempt = {}
popup:activate("scan")
W.pass(0.1)
T.check(not popup.forgetFailed and not popup:control("retry") and popup.list:control(HEADPHONES .. "-actions"),
    "while a device connects, the popup goes back to its devices")
player._bt_connect_attempt = nil

-- A sleep takes along only an On that still waits for its answer.
local function on_then_sleep(on, wait, answer)
    order("late 0 slow 0 book auto=false gap 0, 9 off")
    local bt, real = player.bt_manager, player.bt_manager.powerOnReadAlong
    if answer ~= "real" then bt.powerOnReadAlong = function(_, _, done) if answer ~= nil then done(answer) end end end
    act[on]()
    W.pass(wait)
    bt.powerOnReadAlong = real
    if answer == "real" then player:holdReadAlongBluetooth(true, "disconnect") end
    act.sleep(numbers(1))
    W.pass(45)
end
for _, on in ipairs({ "on", "popon" }) do
    on_then_sleep(on, 1, false)
    T.check(not powered() and player:bluetoothTurnedOffByUser() and not player:bluetoothKeptOn(), on .. ": one that failed leaves the Off")
    on_then_sleep(on, 5, "real")
    T.check(powered() and not player:allowReadAlongBluetooth(), on .. ": one that has its answer is over, a Disconnect since holds")
    on_then_sleep(on, 45)
    T.check(not powered() and player:bluetoothTurnedOffByUser(), on .. ": one that got no answer counts for 40 seconds")
end
order("late 0 slow 0 book auto=false gap 0, 9 off")
player.bt_manager.hasNativePulse = function() return false end
player:keepBluetoothOn(true)
player:_handBluetoothOnToWake()
T.eq(player._bt_off_for_sleep, "direct", "without PulseAudio the wake writes for itself")

for _, part in ipairs({ { "awake", 300 }, { "quick", 80 }, { "sleep", 120 }, { "used", 100 }, { "cold", 60 }, { "hands", 60 }, { "lists", 150 }, { "cancels", 150 }, { "dozes", 150 } }) do
    for seed = 1, part[2] do ends_right(numbered(part[1], seed), part[1] .. " " .. seed) end
end
for i = 1, #grid, 60 do ends_right(numbered("grid", i), "grid " .. i) end
T.finish()
