-- run-host:
-- covers: forks/audiobook.koplugin/btmanager.lua patches/koreader-v2026.07.1-wifi-fixes.patch
-- covers: forks/audiobook.koplugin/btui.lua forks/audiobook.koplugin/btnames.lua
-- covers: forks/audiobook.koplugin/main.lua
-- scans: patches/koreader-v2026.07.1-*.patch
-- tier: read-along
-- rounds: installed
-- After a wake Fern may have powered an idle Bluetooth off for Wi-Fi. A Wi-Fi worker turns it on again, and every
-- request that comes meanwhile shares that turn-on. The reader turns Bluetooth off and on by hand in those seconds:
-- the last tap counts, each request that is still wanted has one answer, and no write of the worker comes over a
-- newer turn-on. Off before the adapter registers has nothing to write, so the worker's late shutdown does it.
-- The Kobo's own btmanager.lua and Fern's quiet Wi-Fi are real, for a book and for Home; the driver is a model.
-- The last part has the real Play and the real rows of Bluetooth settings, which look before they ask.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
local session, S = T.use("wifi-world"), 1000000
local PLUGIN, HCI = T.plugin(), "/sys/class/bluetooth/hci0"

-- ── The driver and the adapter ───────────────────────────────────────────
-- A 1 takes 0.7 s and hci0 comes `late` seconds after it; a 0 takes 0.1 s and takes hci0 away. Writes wait for each
-- other. A new adapter is off, and on 0.6 s after "set Powered". Workers have a copy of each manager, and each of their
-- looks takes `slow` seconds more than one of Fern's, so that they see a new state sooner or later than Fern does.
local W, k, D, off, action, book, home, answers, page
local function adapter() return D.since ~= nil and k.clock >= D.since end
local function powered() return adapter() and D.set ~= nil and k.clock - D.set >= 0.6 * S end
local function manager()
    local bt = dofile(PLUGIN .. "/btmanager.lua")
    T.upvalue(bt.powerOn, "bt_stack", "bluez")
    bt.hasNativePulse = function() return true end
    bt.writeAtWake = nil
    for _, name in ipairs({ "powerOn", "powerOff" }) do
        local real = bt[name]
        bt[name] = function(self, wait)
            local thread = coroutine.running()
            if thread and wait ~= coroutine.yield then -- in the Wi-Fi worker: what it changes stays there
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
    return bt
end
-- A player with the real Play and Bluetooth settings. What it hears and shows is a stand-in: the list of devices,
-- the search for new ones and the Choose a device dialog.
local function real_player()
    local App, BtUI, bt = dofile(PLUGIN .. "/main.lua"), dofile(PLUGIN .. "/btui.lua"), manager()
    T.upvalue(App._startReaderAudiobook, "BtUI", BtUI)
    T.upvalue(App._startReaderAudiobook, "UIManager", W.manager)
    T.upvalue(App._startReaderAudiobook, "InfoMessage", require("ui/widget/infomessage"))
    function BtUI.showPlaybackDevicePicker(_, _, opts) D.picker = opts and opts.failure or "devices"; return {} end
    function BtUI.holdDiscovery() end
    function bt.startDiscovery() D.scanning = powered(); return true end
    function bt.stopDiscovery() D.scanning, D.heard = nil, D.scanning and powered() end
    function bt.listAudioDevices() return {} end
    function bt.readAlongPulseRoutes() return {} end
    function bt.readAlongPulseSink() end
    local plugin = setmetatable({ bt_manager = bt, path = PLUGIN, _init_ok = true, ui = { document = {} },
        getSetting = function(_, _, default) return default end, setSetting = function() end }, { __index = App })
    -- The page is open since before the wake retry turned an idle Bluetooth off.
    D.since, D.set = k.clock, k.clock - S
    page = { item_table = BtUI.buildBluetoothMenu(plugin), updateItems = function() end }
    W.manager:show(page)
    D.since, D.set = nil, nil
    return plugin
end
local function start(late, slow, real)
    W = session{ settings = { wifi_was_on = true, auto_restore_wifi = true } }
    k, D, off, action, answers = W.k, { writes = {}, free = 0, workers = {}, slow = slow or 0 }, false, 0, {}
    k.device.model = "Kobo_monza"
    T.module("audiobook_gettext", function(text) return text end)
    require("ffi/util").writeToSysfs = function(value, path)
        eq(path, "/dev/wmtBluetooth", "the driver's node")
        local worker = D.workers[coroutine.running() or 0]
        D.writes[#D.writes + 1] = value
        D.free = math.max(k.clock, D.free) + (value == "1" and 0.7 or 0.1) * S
        if value == "0" then D.since, D.set = nil, nil elseif not D.since then D.since = D.free + late * S end
        if worker then W.sleep((D.free - k.clock) / S) else k.clock = D.free end
        return true
    end
    function W.command(line)
        if line == "test -d " .. HCI then return adapter() and 0 or 256 end
        return 0
    end
    function W.pipe(line)
        if line:find("pidof bluetoothd", 1, true) then return "77" end
        if not line:find('"Powered"', 1, true) then return "" end
        if line:find("Properties.Set", 1, true) and adapter() and not D.dead then D.set = D.set or k.clock end
        return "variant boolean " .. tostring(powered()) .. (adapter() and "\n__EXIT:0" or "\n__EXIT:1")
    end
    local lfs = require("libs/libkoreader-lfs")
    local attributes = lfs.attributes
    lfs.attributes = function(path, what)
        if path == HCI then return adapter() and "directory" or nil end
        return attributes(path, what)
    end
    local function player()
        return { bt_manager = manager(), bluetoothTurnedOffByUser = function() return off end }
    end
    book, home = real and real_player() or player(), player()
    T.module("apps/filemanager/filemanager", { instance = { audiobook = home } })
    T.module("apps/reader/readerui", { instance = { audiobook = book } })
    -- The wake retry has ended, and Bluetooth is off: its way back starts here.
    W.quiet.recovery = { player = book, started = k.clock }
    W.quiet:finishRecovery("ended")
    check(W.quiet.bluetooth, "Bluetooth comes back in a worker")
    check(book.bt_manager._readalong_power and book.bt_manager._readalong_power == home.bt_manager._readalong_power,
        "the book and Home share the turn-on")
end

-- The taps. As the Bluetooth popup makes them, Off holds Bluetooth and calls powerOff, and On clears the hold once it
-- is on. Play, and a scan, turn Bluetooth on and leave the hold.
local function tap(what, player)
    action = action + 1
    if what == "off" then
        off = true
        local writes = #D.writes
        player.bt_manager:powerOff()
        D.unwritten = #D.writes == writes and D.since ~= nil -- a 1 is on its way, and Off had no adapter to turn off
        return
    end
    local mine = action
    answers[mine] = 0
    player.bt_manager:powerOnReadAlong(function() return action == mine end, function(ok)
        answers[mine] = answers[mine] + 1
        if ok and what == "on" then off = false end
        if not ok then T.failed(what .. ": it hears that Bluetooth can't be turned on") end
    end)
end
local function ended(name, on, held)
    W.wait(function() return not W.quiet.bluetooth end, 60)
    local after_worker = D.unwritten and D.since and D.since > k.clock
    W.pass(30)
    eq(powered(), on, name .. ": the last tap counts")
    -- Older, and left alone: Off came before the adapter, and Wi-Fi's worker ended before it too. It stays registered.
    if on or not after_worker then eq(adapter(), on, name .. ": the adapter") end
    eq(off, held or not on, name .. ": and Fern knows it")
    check(not W.quiet.bluetooth and not book.bt_manager._readalong_power and not home.bt_manager._readalong_power,
        name .. ": nothing is left waiting")
    if on and answers[action] then eq(answers[action], 1, name .. ": the last request has one answer") end
end

start(0)
ended("no tap", true)
eq(table.concat(D.writes, " "), "1", "no tap: one write")

-- ── Off, on, and off again, at any moment of the turn-on and of the late shutdown ────────────────────────────
-- In the last three the worker looks for the last time while the newer turn-on still waits for its adapter.
local soon, pauses = { 0.1, 0.8, 0.95, 1.1, 1.25, 1.4 }, { 0, 0.15, 0.3, 0.45, 1 }
for _, times in ipairs({ { 0, soon, pauses }, { 0.4, soon, pauses }, { 1.2, soon, pauses },
    { 0.8, { 2.4, 2.6 }, { 1.7, 1.9 } }, { 1.2, { 2.3, 2.5 }, { 1.3, 1.6, 1.8 } }, { 1.6, { 2.4 }, { 1, 1.4, 1.8 } } }) do
    local late = times[1]
    for _, first in ipairs(times[2]) do
        for _, second in ipairs(times[3]) do
            for _, player in ipairs({ "book", "home" }) do -- On in the book, or at Home with a manager of its own
                local name = ("hci0 %.1f s late, off after %.2f s, on %.2f s later (%s)"):format(late, first, second, player)
                local slow = 0
                local function taps(...)
                    start(late, slow)
                    W.pass(first)
                    tap("off", book)
                    for _, step in ipairs({ ... }) do W.pass(step[2]); tap(step[1], player == "book" and book or home) end
                end
                taps({ "on", second })
                ended(name, true)
                for _, third in ipairs({ 0.05, 0.6 }) do
                    taps({ "on", second }, { "off", third })
                    ended(("%s, off %.2f s later"):format(name, third), false)
                end
                taps({ "on", second }, { "off", 0.3 }, { "on", 0.2 })
                ended(name .. ", off and on again", true)
                -- Play leaves the hold, so nothing but its turn-on tells the worker that Off isn't the last word.
                name, slow = name:gsub(", on ", ", play "), 0.2
                taps({ "play", second })
                ended(name, true, true)
                for _, third in ipairs({ 0.6, 2 }) do -- before and after its turn-on has ended
                    taps({ "play", second }, { "off", third })
                    ended(("%s, off %.2f s later"):format(name, third), false)
                    taps({ "play", second }, { "off", third }, { "play", 0.2 })
                    ended(("%s, off %.2f s later and play again"):format(name, third), true, true)
                end
            end
        end
    end
end

-- ── After Play's turn-on has ended, and before the worker's has ──────────────────────────────────────────────
for _, first in ipairs({ 1.6, 1.8, 2 }) do
    for _, second in ipairs({ 0, 0.6 }) do
        for _, player in ipairs({ "book", "home" }) do
            local one, other
            local name = ("play ends first, off after %.1f s, play %.1f s later (%s)"):format(first, second, player)
            local function play_ends()
                start(0.8, 0.2)
                one, other = book, home
                if player == "home" then one, other = home, book end
                W.pass(first)
                tap("off", book)
                W.pass(second)
                tap("play", one)
                W.wait(function() return answers[action] > 0 end, 10)
                check(W.quiet.bluetooth, name .. ": the worker is still at it")
            end
            play_ends()
            ended(name, true, true)
            for _, last in ipairs({ "the same player", "the other player" }) do
                play_ends()
                local by = last == "the same player" and one or other
                tap("off", by)
                ended(name .. ", off by " .. last, false)
                -- The second Play is given up before its adapter registers: only the late shutdown turns that off.
                play_ends()
                by = last == "the same player" and one or other
                tap("off", by)
                tap("play", by)
                W.pass(0.05)
                tap("off", by)
                check(D.unwritten and W.quiet.bluetooth, name .. ": that off has nothing to write")
                ended(name .. ", off, play and off by " .. last, false)
            end
        end
    end
end

do -- Play's turn-on fails while the worker still looks: Off is the last word again, and the adapter goes
    start(0, 0.3)
    W.pass(0.8)
    tap("off", book)
    D.dead = true
    local told
    book.bt_manager:powerOnReadAlong(function() return true end, function(ok) told = ok end)
    W.wait(function() return told ~= nil end, 12)
    check(told == false and adapter() and W.quiet.bluetooth, "play fails: before the worker, with an adapter that stays off")
    ended("play fails", false)
end

-- ── On during the late shutdown ──────────────────────────────────────────
-- Off while hci0 is not there yet writes nothing: the worker turns Bluetooth on, then off again.
for _, player in ipairs({ "book", "home" }) do
    for _, before in ipairs({ false, true }) do -- before: an Off and an On that wrote for themselves came first
        local name = ("on during the late shutdown, %s%s"):format(player, before and ", after a turn-on of its own" or "")
        start(0.4)
        if before then
            W.pass(1.3)
            tap("off", book)
            tap("on", book)
        else
            W.pass(0.3)
        end
        tap("off", book)
        check(not adapter(), name .. ": hci0 is not there yet")
        local writes = #D.writes
        W.wait(function() return #D.writes > writes end, 10)
        eq(D.writes[#D.writes], "0", name .. ": the late shutdown")
        tap("on", player == "book" and book or home)
        eq(#D.writes, writes + 1, name .. ": no write under the shutdown")
        ended(name, true)
        eq(D.writes[#D.writes], "1", name .. ": Bluetooth comes back after it")
    end
end

-- ── A request that stays wanted through Off and On ───────────────────────
for _, player in ipairs({ "book", "home" }) do
    for _, first in ipairs({ 0.8, 1.2 }) do
        start(0)
        W.pass(0.3)
        local told = {}
        book.bt_manager:powerOnReadAlong(function() return true end, function(ok) told[#told + 1] = tostring(ok) end)
        W.pass(first)
        tap("off", book)
        tap("on", player == "book" and book or home)
        W.pass(30)
        eq(table.concat(told, " "), "true", ("a request that stays wanted, off after %.1f s, on in the %s: one answer"):format(first, player))
        check(powered(), "and Bluetooth is on")
    end
end

-- ── The real Play and the real scan row ──────────────────────────────────
-- Both look whether Bluetooth is on before they ask for it. The Off row as it is on a page that is open already.
local function row(icon)
    for _, item in ipairs(page.item_table) do if item.kobo_icon == icon then return item.callback(page) end end
    error("no row " .. icon)
end
local function play() book:_startReaderAudiobook(function() T.failed("narration starts without a device") end, true) end
local function row_off(late, first, slow)
    start(late, slow, true)
    W.pass(first)
    eq(page.item_table[1].text, "Turn Bluetooth off", "the row turns Bluetooth off")
    row("power")
    check(book:bluetoothTurnedOffByUser(), "Off holds Bluetooth")
end
local function rest(name, on)
    W.wait(function() return not W.quiet.bluetooth end, 60)
    local after_worker = D.since and D.since > k.clock
    W.pass(30)
    eq(powered(), on, name .. ": Bluetooth")
    if on or not after_worker then eq(adapter(), on, name .. ": the adapter") end
    check(not W.quiet.bluetooth and not book.bt_manager._readalong_power and not home.bt_manager._readalong_power
        and not book._bt_scan and not book._bt_settings_scan and not book._bt_pending_scan_power, name .. ": nothing is left waiting")
    check(book:bluetoothTurnedOffByUser(), name .. ": and it stays held")
end

for _, times in ipairs({ { 0, { 0.1, 0.8, 1.1, 1.4 } }, { 0.4, { 0.1, 1.2, 1.5, 1.8 } }, { 0.8, { 0.1, 1.6, 1.8, 2.1 } } }) do
    local late = times[1]
    for _, first in ipairs(times[2]) do
        for _, second in ipairs({ 0.3, 0.7, 1.5, 2 }) do
            local name = ("hci0 %.1f s late, the row off after %.1f s, %.2f s later "):format(late, first, second)
            -- Canceled: nobody else wants Bluetooth, so what the scan turned on goes off again.
            for _, third in ipairs({ 0.6, 3 }) do
                row_off(late, first)
                W.pass(second)
                row("search")
                W.pass(third)
                row("search")
                rest(("%sa scan, canceled after %.1f s"):format(name, third), false)
            end
            -- Not canceled: the scan keeps Bluetooth to its end, and Play up to Choose a device and beyond.
            row_off(late, first, 0.2)
            W.pass(second)
            row("search")
            rest(name .. "a scan", true)
            check(D.heard, name .. "a scan: Bluetooth is on from its start to its end")
            row_off(late, first, 0.2)
            W.pass(second)
            play()
            rest(name .. "play", true)
            eq(D.picker, "devices", name .. "play: Choose a device")
            -- Somebody else wants Bluetooth too: a canceled scan leaves it on.
            for _, order in ipairs({ "play first", "scan first" }) do
                row_off(late, first)
                W.pass(second)
                if order == "play first" then play(); W.pass(0.1); row("search") else row("search"); W.pass(0.6); play() end
                W.pass(3)
                row("search")
                rest(name .. "play and a canceled scan, " .. order, true)
            end
        end
    end
end

-- The scan's turn-on has ended and a slow worker's has not, so Wi-Fi's restore still counts as pending.
for _, first in ipairs({ 1.2, 1.4, 1.6 }) do
    local name = ("a scan ends its turn-on first, the row off after %.1f s"):format(first)
    row_off(0, first, 0.6)
    row("search")
    W.wait(function() return D.scanning end)
    check(W.quiet.bluetooth and book._bt_restore_pending, name .. ": the worker is still at it")
    row("search")
    rest(name .. ", canceled", false)
end

-- Off had no adapter to turn off yet. The first Cancel reads the page again just when Bluetooth is on, so the second
-- scan starts on a page that says so.
for _, times in ipairs({ { 0, 0.1, 0.2 }, { 0, 0.1, 0.45 }, { 0, 0.5, 0.2 }, { 0.4, 0.5, 0.45 }, { 0.4, 0.8, 0.2 } }) do
    local late, first, second = unpack(times)
    local name = ("hci0 %.1f s late, the row off after %.1f s, a scan canceled after %.2f s, and another"):format(late, first, second)
    row_off(late, first)
    eq(#D.writes, 1, name .. ": Off has nothing to write")
    W.pass(1)
    row("search")
    W.pass(second)
    row("search")
    eq(page.item_table[1].text, "Turn Bluetooth off", name .. ": the page says that Bluetooth is on")
    W.pass(0.1)
    row("search")
    W.pass(3)
    row("search")
    rest(name, false)
end

do -- Bluetooth is on and nothing is under way: Play and a scan ask for nothing, and are as fast as they were
    start(0, 0, true)
    W.pass(20)
    check(powered() and not book.bt_manager._readalong_power and not W.quiet.bluetooth, "Bluetooth is back")
    function book.bt_manager.powerOnReadAlong() T.failed("Bluetooth is on: nobody turns it on") end
    local rows, clock = #W.rows, k.clock
    play()
    W.wait(function() return D.picker end)
    eq(k.clock - clock, 0, "Play: Choose a device at once")
    row("search")
    clock = k.clock
    W.wait(function() return D.scanning end)
    eq(k.clock - clock, 0.5 * S, "a scan: it starts after half a second")
    W.pass(10)
    check(D.heard and powered(), "and ends with Bluetooth on")
    eq(table.concat(D.writes, " "), "1", "nothing is written")
end
T.finish()
