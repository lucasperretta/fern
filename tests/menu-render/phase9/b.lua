-- KOBO_RENDER_SCRIPT=phase9/b.lua. Draw the windows with invented device readings.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = pcall(function()
require("setupkoenv")
step("env")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
KOBO_COLOR = true
local BB = require("ffi/blitbuffer")
local W, H = 1264, 1680
local fakeDevice = { display_dpi = 300, model = "Kobo_monza" }
local screen = require("ffi/framebuffer_dummy"):new{ device = fakeDevice, debug = function() end }
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
screen.bb:fill(BB.COLOR_WHITE)
screen.isColorEnabled = function() return KOBO_COLOR end
fakeDevice.screen = screen
local power = { getCapacity = function() return 72 end, isCharging = function() return false end,
    isCharged = function() return false end, getBatterySymbol = function() return "" end }
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, hasFrontlight = true,
    canUseWAL = true, isKobo = true, hasGSensor = true }
setmetatable(fakeDevice, { __index = function(_, k)
    if k == "input" then return { group = { Back = { "Back" }, PgFwd = { "RPgFwd" }, PgBack = { "RPgBack" },
        Cursor = {}, Any = {}, }, fake_event_args = {} } end
    if k == "getPowerDevice" then return function() return power end end
    if yes[k] then return function() return true end end
    return function() return false end
end })
package.loaded.device = fakeDevice
step("device"); require("document/canvascontext"):init(fakeDevice)
local Geom = require("ui/geometry")
screen.getSize = function() return Geom:new{ w = W, h = H } end
local UIManager = require("ui/uimanager")
local b64chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function b64(data)
    local out = {}
    for i = 1, #data, 3 do
        local a, b, c = data:byte(i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        local s = ""
        for j = 3, 0, -1 do
            local idx = math.floor(n / 64 ^ j) % 64
            s = s .. b64chars:sub(idx + 1, idx + 1)
        end
        if not b then s = s:sub(1, 2) .. "==" elseif not c then s = s:sub(1, 3) .. "=" end
        out[#out + 1] = s
    end
    return table.concat(out)
end
local function emit(name, bb)
    local path = "/tmp/" .. name .. ".png"
    (bb or screen.bb):writePNG(path)
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    os.remove(path)
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
    step("rendered " .. name)
end
local Theme = dofile("/patches/KoboTheme.lua")
local Window = dofile("/patches/FernWindow.lua")
package.loaded["ui/network/manager"] = {}
package.loaded["ui/widget/networksetting"] = {}
local StatusBar = dofile("/patches/kobo-status-bar.lua")
local Indicator = StatusBar.Battery
local B = dofile("/patches/FernBatteryWindow.lua")
local time = require("ui/time")
local current
UIManager.show = function(_,w) current=w end
UIManager.close = function(_,w) w:onCloseWidget() end
UIManager.setDirty = function() end
power.batt_capacity_file, power.is_charging_file = "capacity", "status"
function power:unchecked_read_int_file() return self.level end
function power:read_str_file() return self.status end
local messages = {}
local history = require("ui/widget/notification")
function history:getPastMessages() return messages end
dofile("/patches/2-fern-system-notices.lua")
local Info = require("ui/widget/infomessage")
local Confirm = require("ui/widget/confirmbox")
local Viewer = require("ui/widget/textviewer")
local function usage(h,n) return {time=time.s(h*3600),percentage=n} end
local function popup(name,level,status)
    power.level, power.status = level, status or "Discharging"
    local stat = { awake=usage(4,16), sleeping=usage(8.5,2), charging=usage(1.25,62),
        was_charging=status~=nil, awake_state={ timestamp=time.boottime_or_realtime_coarse(),percentage=level } }
    function stat:resetAll() error("Render must never clear history") end
    -- Supply the signed endpoints for the gallery's 62-point gain.
    -- A saved absolute total alone no longer qualifies.
    local clock = time.boottime_or_realtime_coarse
    time.boottime_or_realtime_coarse = function() return time.s(7200) end
    stat.awake_state.timestamp = time.s(7200)
    stat.charging_state = {timestamp=time.s(7200),percentage=82}
    if name == "zero-plug" then stat.charging = usage(0,0) end
    if name == "low" then stat.awake,stat.sleeping=usage(20.5,82),usage(41.667,10) end
    if name == "little" or name == "little-table" then stat.awake,stat.sleeping=usage(0.3,1),usage(0.75,0) end
    if name == "empty" or name == "empty-table" then
        stat.awake,stat.sleeping,stat.charging=usage(0,0),usage(0,0),usage(0,0)
    end
    if stat.charging.percentage > 0 then
        B.recordCharge(stat,{timestamp=time.s(2700),percentage=20})
    end
    local host = name == "off" and {} or {batterystat={stat=function() return stat end}}
    local win = B.open(host,power)
    time.boottime_or_realtime_coarse = clock
    if name == "stats" or name == "clear" or name:find("table") then win:activate("stats") end
    if name == "clear" then current:activate("clear") end
    return current
end
local function render(name, widget)
    local d = widget.dimen
    assert(d.w <= W and d.h <= H, name.." exceeds screen")
    local x, y = 0, 0
    if not widget.modal then x, y = math.floor((W-d.w)/2), math.floor((H-d.h)/2) end
    screen.bb:fill(BB.COLOR_WHITE)
    widget:paintTo(screen.bb, x, y)
    step(name.." "..d.x.." "..d.y.." "..d.w.." "..d.h)
    screen.bb:setInverse(0)
    emit(name)
    screen.bb:setInverse(screen.night_mode and 1 or 0)
    widget:free()
end
-- Rows are Icon only, Split color, Soft fill and Outlined number.
-- Columns are empty, unknown, plugged but idle and charging at zero.
local function indicators(name)
    local canvas = BB.new(640, 320, BB.TYPE_BBRGB32)
    canvas:setInverse(screen.night_mode and 1 or 0)
    canvas:fill(BB.COLOR_WHITE)
    for i, contrast in ipairs{"icon","split","soft","outline"} do
        G_reader_settings:saveSetting("kobo_battery_style", i == 1 and "icon" or "inside")
        G_reader_settings:saveSetting("kobo_battery_contrast", contrast)
        for j, state in ipairs{{0,false},{nil,false},{82,true},{0,true}} do
            local mark = Indicator:new{height=54}
            mark:update{getCapacity=function() return state[1] end, isCharging=function() return state[2] end,
                isCharged=function() return false end}
            if j == 2 then assert(mark.look.label == "?") end
            if j == 4 then assert(mark.look.bolt and (i == 1 or mark.look.label == "0")) end
            mark:paintTo(canvas, (j-1)*160+20, (i-1)*80+13)
            mark:free()
        end
    end
    canvas:setInverse(0)
    emit(name, canvas)
    canvas:free()
end
for _, land in ipairs({ false, true }) do
    W, H = land and 1680 or 1264, land and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    for _, night in ipairs({ false, true }) do
        screen.night_mode = night
        screen.bb:setInverse(night and 1 or 0)
        Theme.set("palette", "oak")
        Theme.invalidate()
        local prefix = (land and "land-" or "up-")..(night and "night-" or "light-")
        indicators(prefix.."indicators")
        local function scene(name, widget) render(prefix..name, widget) end
        local function noop() end
        for _, sample in ipairs{
            {"use",82},{"low",8},{"little",98},{"empty",82},{"unknown"},{"charging",82,"Charging"},
            {"full",100,"Full"},{"idle",82,"Not charging"},{"stats",82},{"clear",82},{"off",82},
            {"zero",0},{"zero-plug",0,"Charging"},{"empty-table",82},{"little-table",98},{"unknown-table"},
        } do scene(sample[1], popup(unpack(sample))) end
        local function ask(name, text, button, cancel)
            scene(name, Confirm:new{text=text,ok_text=button,cancel_text=cancel,ok_callback=noop,
                dismissable = false})
        end
        ask("usb","Share storage via USB?","Share")
        ask("power","Are you sure you want to power off the device?","Power off")
        ask("reboot","Are you sure you want to reboot the device?","Reboot")
        ask("high","High battery level: 96 %\n\nDismiss battery level alert?","Dismiss")
        ask("memory","High memory usage: 212 MB\n\nRestart KOReader?","Restart")
        ask("updated","KOReader's startup script has been updated. You'll need to completely exit KOReader to finalize the update.","Quit","Ignore")
        G_reader_settings:saveSetting("lastfile","A Long Walk Beside the Sea and Across the Distant Hills.epub")
        ask("retry","Cannot open last file.\nThis could be because it was deleted or because external storage is still being mounted.\nDo you want to retry?")
        scene("charge",Info:new{text="Battery 5 %."})
        scene("restart",Info:new{text="High memory usage!\n\nKOReader is restarting…"})
        scene("failed",Info:new{text="Error applying patch:\npatches/2-example.lua"})
        local strip = StatusBar:new{width=W,host={},back=noop,search=noop}
        package.loaded.kobo_status_sign.show{kind="sync-failed",
            detail="The server did not answer. Fern will try again on the next connection."}
        strip.slots[9].action()
        assert(current.spec.icon=="book-action-warning")
        scene("detail", current)
        strip:free()
        messages = {}
        scene("none",Viewer:new{title="Past notifications",justified=false,text="No notifications available."})
        G_reader_settings:makeTrue("twelve_hour_clock")
        messages = {"15:18:09: Page pinned","14:51:00: Annotations exported","14:40:00: Book metadata saved"}
        scene("past",Viewer:new{title="Past notifications",justified=false,text=table.concat(messages,"\n")})
        scene("long", Window.question{kind="status",title="¿Borrar el historial de batería?",
            icon="/patches/kobo-menu-icons/ink/battery.svg",
            consequence="Borra el tiempo y el uso desde la última carga, y las cifras de esa carga. El nivel de carga no cambia.",
            cancel={label="Keep the existing history"}, primary=Window.primary("Borrar todo el historial",noop)})
    end
end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR "..tostring(err)))
