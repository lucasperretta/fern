-- run-host:
-- covers: forks/audiobook.koplugin/airpodsstate.lua forks/audiobook.koplugin/btmanager.lua
-- covers: forks/audiobook.koplugin/btmediacontrol.lua forks/audiobook.koplugin/main.lua
-- tier: read-along
-- rounds: checkout installed
-- What a wake does first. Turning Bluetooth on holds the UI, so the page or Home is drawn before it, however long
-- the other work of the wake takes. Nothing but the order changes: in a slow wake, Bluetooth and narration that was
-- playing come later by the page's refresh. And whether this Kobo supports Automatic Bluetooth is asked once while
-- Fern runs.
-- The wake code is the plugin's and the task loop is stock's; the radio is a model. On the Kobo, turning it on took
-- 665 to 684 ms and a full refresh at most 504 ms.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
local k, early = nil, 1000 * 1000000
k = T.koreader({ ui = "stock", now = function() -- it moves with every look at it, as a clock does
    if not k then early = early + 1; return early end
    k.clock = k.clock + 1
    return k.clock
end })
local W, manager = T.use("sleep"), k.ui.manager
local App, Event = W.App, require("ui/event")
local class = T.use("widgets").class
T.upvalue(App._endReadAlongAfterWake, "InfoMessage", class{ paintTo = function() end }) -- stock's needs an image
local WRITE, REFRESH = 680000, 500000
local direct = require("ffi/util").writeToSysfs
local happened, state, plugin, playback, settings, bt
local function note(what) happened[#happened + 1] = { what = what, at = k.clock } end
local function first(what)
    for i, event in ipairs(happened) do if event.what == what then return event.at, i end end
end
k.screen.refreshFullImp = function(_, x, y, w, h)
    k.screen_refreshes[#k.screen_refreshes + 1] = { mode = "Full", x = x, y = y, w = w, h = h }
    k.clock = k.clock + REFRESH
end
require("ffi/util").writeToSysfs = function(value, path)
    if value == "1" then note("Bluetooth"); k.clock = k.clock + WRITE end
    return direct(value, path)
end
function k.device.input:waitEvent(_, deadline) k.clock = math.max(k.clock, deadline or 0) end

-- Stock's main loop for so many seconds: due tasks, a repaint, then the wait for the next task.
local function run(seconds)
    local stop = k.clock + seconds * 1000000
    manager:schedule(stop, function() end)
    while k.clock < stop do manager:handleInput() end
end

local cases = {
    { "an ordinary book", kind = "book" },
    { "a read-along book", kind = "read-along" },
    { "narration playing at sleep", kind = "playing" },
    { "narration paused at sleep", kind = "paused" },
    { "Home", kind = "home" },
}
-- One sleep and one wake. busy: what the wake's other work takes, ms. o: options of the sleep scene;
-- o.unordered leaves the new order out, which is how it was before; o.meanwhile runs before the page is drawn.
local function wake(kind, busy, o)
    happened = {}
    o.paused = kind ~= "playing"
    state, plugin, playback, settings, bt = W.setup(o)
    if kind ~= "playing" and kind ~= "paused" then playback.state, state.stops = "stopped", 0 end
    if kind == "home" then plugin.ui, plugin._smil_doc_path = {}, nil end
    plugin._drawWakeBeforeBluetooth = o.unordered and function() end or nil
    local on = bt.powerOn
    bt.powerOn = function(...) note("Bluetooth"); k.clock = k.clock + WRITE; return on(...) end
    local resume = plugin.media_sync.resume
    plugin.media_sync.resume = function(...) note("resume"); return resume(...) end
    local page = class{ covers_fullscreen = true }:new{}
    function page:paintTo()
        note("page")
        self.mark = self.mark or bt._restore_request and "connecting" or plugin._bt_restore_pending or "none"
    end
    function page:onResume()
        plugin:onResume()
        k.clock = k.clock + busy * 1000
        if o.meanwhile then o.meanwhile() end
    end
    manager:show(page, "full")
    run(1)
    plugin:onSuspend()
    local sleep_screen = class{ covers_fullscreen = true }:new{}
    manager:show(sleep_screen, "full")
    run(1)
    k.clock = k.clock + 300 * 1000000
    happened, page.mark = {}, nil
    for i = #k.screen_refreshes, 1, -1 do k.screen_refreshes[i] = nil end
    manager:close(sleep_screen, "full")
    manager:broadcastEvent(Event:new("Resume"))
    local started = k.clock
    run(30)
    local refreshes = {}
    for _, r in ipairs(k.screen_refreshes) do
        refreshes[#refreshes + 1] = table.concat({ r.mode, r.x, r.y, r.w, r.h }, " ")
    end
    local same = { power_ons = state.power_ons, writes = table.concat(state.writes, " "), connects = #state.commands,
        resumes = state.resumes, stale = state.stale_resumes, stops = state.stops, saved = state.saved_positions,
        playback = playback.state, powered = state.powered, mark = page.mark,
        refreshes = table.concat(refreshes, "\n"), wait = plugin._bt_wake_request or plugin._wake_route }
    local function after(what) return first(what) and first(what) - started end -- µs since the wake
    return { page = after("page"), bluetooth = after("Bluetooth"), resume = after("resume"), same = same }
end
local function equal(now, before, name)
    for key, value in pairs(before) do eq(now[key], value, name .. ": the same " .. key) end
    for key in pairs(now) do check(before[key] ~= nil, name .. ": nothing new in " .. key) end
end

for _, case in ipairs(cases) do
    for _, how in ipairs({
        { "Automatic Bluetooth on", timer = 100 },
        { "Automatic Bluetooth off", timer = 500, auto = false },
        { "after a Disconnect", timer = 500, hold = "disconnect" },
        { "without PulseAudio", timer = 500, native = false, hci0 = true },
    }) do
        local usual_mark
        for _, busy in ipairs({ 20, 150, 700 }) do
            local name = ("%s, %s, %d ms of other work"):format(case[1], how[1], busy)
            local function options(unordered)
                return { auto = how.auto, hold = how.hold, native = how.native, hci0 = how.hci0, unordered = unordered }
            end
            local late = busy > how.timer
            local now = wake(case.kind, busy, options())
            check(now.page and now.bluetooth and now.page < now.bluetooth, name .. ": the page first")
            local before = wake(case.kind, busy, options(true))
            eq(before.bluetooth < before.page, late, name .. ": without the new order, a late timer puts Bluetooth first")
            -- The first picture says what it says after every other wake: the radio is on its way.
            if late then before.same.mark = usual_mark else usual_mark = before.same.mark end
            equal(now.same, before.same, name)
            if late then
                check(before.page - now.page > WRITE - 1000, name .. ": the page comes earlier by the time the radio takes")
            end
            eq(now.resume ~= nil, case.kind == "playing" and how.timer == 100, name .. ": narration resumes only if it played")
            for _, what in ipairs({ "bluetooth", "resume" }) do
                local later = now[what] and now[what] - before[what] or 0
                check(later > -1000 and later < (late and REFRESH or 0) + 1000, ("%s: %s starts %s (%d µs later)"):format(
                    name, what, late and "later by the refresh at most" or "when it did", later))
            end
        end
    end
end

-- Once the page is drawn, nothing of the wait is left.
local function startsAtOnce(name)
    check(not plugin._wake_undrawn, name .. ": the wait is over")
    local at
    bt.powerOn = function() at = k.clock; return true end
    local asked = k.clock
    bt:powerOnReadAlong(function() return true end, function() end)
    check(at and at - asked < 1000, name .. ": a start that is no wake turns Bluetooth on at once")
end

-- A second wake before the page is drawn changes nothing.
for _, auto in ipairs({ true, false }) do
    for _, busy in ipairs({ 20, 700 }) do
        local name = ("two wakes in a row, %s, %d ms"):format(auto and "on" or "off", busy)
        local result = wake("book", busy, { auto = auto, meanwhile = function() plugin:onResume() end })
        check(result.bluetooth and result.page < result.bluetooth, name .. ": the page, then Bluetooth")
        eq(state.power_ons, 1, name .. ": one power-on")
        startsAtOnce(name)
    end
end

-- Two power-ons that wait both run, in their order.
do
    local ran = {}
    wake("book", 700, { meanwhile = function()
        for i = 1, 2 do
            bt:powerOnReadAlong(function() return true end, function(ok) ran[#ran + 1] = ok and i end)
        end
        eq(#ran, 0, "both wait for the page")
    end })
    eq(table.concat(ran, " "), "1 2", "both ran")
end

-- A power-on that waits for the page is withdrawn as before, and the next start of Bluetooth waits for nothing.
for _, auto in ipairs({ true, false }) do
    for name, meanwhile in pairs({
        ["a new sleep"] = function() plugin:onSuspend() end,
        ["Bluetooth turned off"] = function() plugin:holdReadAlongBluetooth(true, "off") end,
        ["Exit"] = function() plugin:onCloseWidget() end,
    }) do
        -- Withdrawn before the timer, and while the power-on already waits.
        for _, waits in ipairs({ false, true }) do
            local queued
            local result = wake("book", 700, { auto = auto, meanwhile = waits and function()
                manager:nextTick(function() -- behind the late timer, before the page
                    queued = #plugin._wake_undrawn
                    meanwhile()
                end)
            end or meanwhile })
            check(not result.bluetooth and state.power_ons == 0, name .. " withdraws the power-on")
            if waits then eq(queued, 1, "it waited for the page") end
            startsAtOnce(name)
        end
    end
end

-- Whether this Kobo supports Automatic Bluetooth: btmanager.lua as init loads it, on Home and in a book.
do
    local execute, popen, asked, supported = os.execute, io.popen, 0, false
    os.execute = function(cmd)
        if cmd:find("wmt_cdev_bt_bluez.ko", 1, true) then
            asked = asked + 1
            return supported and 0 or 256
        end
        return execute(cmd)
    end
    local looked = 0
    io.popen = function(cmd)
        if cmd:find("gst-inspect", 1, true) then looked = looked + 1 end
        return { read = function() return "" end, close = function() end } -- no other stack: BlueZ
    end
    T.upvalue(App._initSubmodules, "PLUGIN_PATH", T.plugin() .. "/")
    local function load(ui)
        local player = setmetatable({ ui = ui, _killOrphanProcessesFromPreviousSession = function() end },
            { __index = App })
        local real, open = dofile, io.open -- the other modules stay out
        dofile = function(path) return path:find("/btmanager.lua", 1, true) and real(path) or {} end
        io.open = function() end
        player:_initSubmodules()
        dofile, io.open = real, open
        return player.bt_manager
    end
    local home = load({})
    check(not home:supportsAutoReadAlongBluetooth() and not home:supportsAutoReadAlongBluetooth(), "not supported")
    eq(asked, 2, "a no is asked again")
    supported = true
    for _ = 1, 3 do check(home:supportsAutoReadAlongBluetooth(), "supported") end
    eq(asked, 3, "a yes is kept")
    eq(looked, 1, "one look for the Bluetooth stack")
    local book = load({ document = {} })
    check(book ~= home, "a book has a manager of its own")
    check(book:supportsAutoReadAlongBluetooth() and asked == 3, "kept for the next book")
    eq(looked, 2, "whose manager looks for its Bluetooth stack as before")
    eq(T.upvalue(book.powerOn, "bt_stack"), "bluez", "and finds it")
    os.execute, io.popen = execute, popen
end

T.finish()
