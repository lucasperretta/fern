-- KOBO_RENDER_SCRIPT=phase9/w.lua. The Wi-Fi popup with a stand-in radio.
-- Stage stock DroidSansMono.ttf and symbols.ttf in fern-render-fonts/
-- under the copy of patches passed as KOBO_PATCHES.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = pcall(function()
require("setupkoenv")
step("env")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
-- Invented networks, named in one place because the export's privacy scan takes a written-out one for a real one.
local NET = { quarry = "Quarry Garden", east = "East Beach", biblioteca = "Biblioteca central de los valles" }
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
local Font = require("ui/font")
for _,key in ipairs({"infont","smallinfont","scfont","hpkfont"}) do
    Font.fontmap[key] = "../patches/fern-render-fonts/DroidSansMono.ttf"
end
Font.fallbacks[6] = "../patches/fern-render-fonts/symbols.ttf"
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
UIManager.show = function() end
UIManager.setDirty = function() end
local function render(name, widget)
    local d = widget.dimen
    assert(d.w <= W and d.h <= H, name.." exceeds screen")
    local x, y = 0, 0
    if not widget.modal then x, y = math.floor((W-d.w)/2), math.floor((H-d.h)/2) end
    screen.bb:fill(BB.COLOR_WHITE)
    widget:paintTo(screen.bb, x, y)
    if widget.field then widget.field.keyboard:paintTo(screen.bb,0,0) end
    step(name.." "..d.x.." "..d.y.." "..d.w.." "..d.h)
    screen.bb:setInverse(0)
    emit(name)
    screen.bb:setInverse(screen.night_mode and 1 or 0)
    widget:free()
end
for _, land in ipairs({ true, false }) do
    W, H = land and 1680 or 1264, land and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    for _, night in ipairs({ false, true }) do
        screen.night_mode = night
        screen.bb:setInverse(night and 1 or 0)
        Theme.set("palette", "sage")
        Theme.invalidate()
        local prefix = (land and "land-" or "up-")..(night and "night-" or "light-")
        local function scene(name, widget)
            if not W_SCENES or W_SCENES[name] then render(prefix..name,widget) else widget:free() end
        end
        local function noop() end
        local saved, connected, powered = {}, nil, true
        local quiet = { generation = 1, radioFault = function() return false end }
        local network = { quietWifi = quiet, isWifiOn = function() return powered end,
            isConnected = function() return connected ~= nil end,
            getAllSavedNetworks = function()
                return { data = saved, readSetting = function(_, key) return saved[key] end }
            end }
        package.loaded["ui/network/manager"] = network
        local Popup = dofile("/patches/FernWifiPopup.lua")
        local A = dofile("/patches/FernConnectionActions.lua")
        local model = Popup.new{update=noop, settings=noop, failure=noop,
            network=function() return connected and {ssid=connected,id="9"} end}
        model:reset()
        local function popup(id)
            local win = model:make({}, noop)
            scene(id,win)
        end
        local function add(key) saved[key] = {ssid=key, flags="[WPA2]"} end
        local main = "North Pier"
        add(main); add("Birch House"); add("Dockside")
        connected = main
        local owner = model:make({},noop)
        for _, case in ipairs({"password","edit","wrong","blank","long-edit"}) do
            local item = {ssid=case=="long-edit" and "Biblioteca central de los valles" or main,
                flags="WPA",record=(case=="edit" or case=="long-edit") and {password="example"} or nil}
            local win = model:password(item,case=="wrong" and "example" or nil,
                (case=="wrong" or case=="long-edit") and "password" or case=="blank" and "empty" or nil)
            step("keyboard "..win.field:getKeyboardDimen().h)
            assert(win.dimen.y+win.dimen.h <= H-win.field:getKeyboardDimen().h,"field beneath keyboard")
            scene(case,win)
        end
        -- Paint a form built in the other orientation without delivering a
        -- separate rotation event. Keep the draft and the native keyboard.
        W,H=H,W
        local getWidth,getHeight=screen.getWidth,screen.getHeight
        screen.getWidth,screen.getHeight=function() return W end,function() return H end
        local rotated=model:password({ssid=main,flags="WPA"},"example")
        W,H=H,W
        screen.getWidth,screen.getHeight=getWidth,getHeight
        screen.bb:fill(BB.COLOR_WHITE)
        rotated:paintTo(screen.bb,0,0)
        assert(rotated.dimen.w==(land and 1520 or 1120) and rotated.field:getText()=="example")
        assert(rotated.dimen.y+rotated.dimen.h <= H-rotated.field:getKeyboardDimen().h)
        scene("rotated",rotated)
        owner:free()
        popup("main")
        model.open_link = {ssid=main,id="9"}
        popup("open-namesake")
        model.open_link = nil
        model:more(main)
        popup("more")
        model:reset()
        model:more("Birch House")
        popup("more-saved")
        model:reset()
        model:more()
        popup("which")
        model:reset()
        scene("forget",A.forget(Window,nil,main,noop,noop))
        model.nearby = { {ssid=NET.quarry,flags="[WPA2]",signal_quality=88},
            {ssid=NET.east,flags="[ESS]",signal_quality=50} }
        popup("nearby")
        model.nearby = nil
        for _, pair in ipairs({{"off","off"},{"disconnect","disconnect"},{"failed","failed"},{"address","address"},
            {"wep","wep"},{"empty","empty"},{"fault","fault"},{"scan","scan"},{"power","power"},{"forget-error","forget"}}) do
            model.problem = {code=pair[2],text=main,keep=pair[1]=="off" or pair[1]=="disconnect"}
            popup(pair[1].."-error")
        end
        model.problem = nil
        connected = nil
        popup("idle")
        powered = false
        popup("off")
        powered = true
        for _, status in ipairs({"Searching for networks…","Turning on Wi-Fi…","Connecting…","Reconnecting…",
            "Signing in…","Getting an address…","Disconnecting…"}) do
            model.request = {status=status,disconnecting=status=="Disconnecting…",label=not (status:find("Searching") or status:find("Turning")) and main or nil}
            popup(status:match("^%a+"))
        end
        model.request = nil
        saved = {}
        popup("no-saved")
        connected = "North Pier Reading Room Guest Access"
        add(connected); add("Biblioteca municipal del distrito norte")
        add("Museum of Decorative Arts West Wing")
        popup("long")
        for i=1,15 do add("Private study "..i) end
        popup("many")
        local interfaces={{name="test",wireless="wireless",ssid=NET.biblioteca,
            ipv4="192.0.2.12",mac="AA:00:00:00:00:12"}}
        package.loaded["ffi/netinfo"]={new=function()
            return {retrieve=function() return interfaces end,free=noop}
        end}
        fakeDevice.getDefaultRoute=function() return "192.0.2.1" end
        fakeDevice.ping4=function() return true,3200 end
        scene("info",Popup.networkInfo())
        interfaces[1].ipv4=nil
        scene("info-partial",Popup.networkInfo())
        interfaces={}
        scene("info-none",Popup.networkInfo())
        scene("scan-failure",Popup.scanFailure(false,noop))
        scene("scan-empty",Popup.scanFailure(true,noop))
        scene("off-question",Window.question{kind="status",title="Turn off Wi-Fi?",icon="wifi",
            consequence="The connection will end.",primary=Window.primary("Turn off",noop)})
        scene("choice",Window.frame{kind="status",icon="wifi",title="Wi-Fi is on",body="Not connected",
            actions={{label="Dismiss",cancel=true},{label="Turn Wi-Fi off"},Window.primary("Connect",noop)}})
        scene("turn-on",Window.question{kind="status",title="Turn on Wi-Fi?",icon="wifi",
            consequence="This needs a network.", primary=Window.primary("Turn on",noop)})
        scene("wait",Window.notice{text="Scanning for networks…",icon="wifi",cancel=noop})
    end
end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR "..tostring(err)))
