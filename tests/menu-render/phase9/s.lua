-- KOBO_RENDER_SCRIPT=phase9/s.lua. Render the opt-in parts in isolation.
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
local Popup = dofile("/patches/KoboPopup.lua")
local function legacy()
    local p = Popup:new{ title = "Reference", build = function(self) self:row("Reference", "Unchanged") end }
    screen.bb:fill(BB.COLOR_WHITE)
    p:paintTo(screen.bb, 0, 0)
    p:free()
    return BB.tostring(screen.bb)
end
local before = legacy()
local Window = dofile("/patches/FernWindow.lua")
local Number = dofile("/patches/FernNumber.lua")
assert(legacy() == before, "The existing popup changed")
before = nil
UIManager.show = function() end
UIManager.setDirty = function() end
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
        local function scene(name, widget) render(prefix..name, widget) end
        local function noop() end
        scene("question", Window.question{ title = "Delete file permanently?", consequence = "Tide Tables.pdf",
            primary = Window.primary("Delete", noop) })
        scene("status", Window.question{ title = "Turn on Wi-Fi?", consequence = "This needs a network.",
            kind = "status", icon = "wifi", primary = Window.primary("Turn on", noop) })
        scene("long", Window.question{ title = "¿Borrar el historial de batería?",
            consequence = "Borra el tiempo y el uso desde la última carga, y las cifras de esa carga. El nivel de carga no cambia.",
            primary = Window.primary("Borrar todo el historial de la batería", noop), cancel = { label = "Keep the existing history" } })
        scene("notice", Window.notice{ title = "SSH needs Wi-Fi", text = "Connect the Kobo to Wi-Fi, then tap Start SSH." })
        local pages = Window.notice{
            title = "Regular expressions",
            headings = { "Groups and lists", "Start and end", "Examples" },
            text = table.concat({
                "A dot stands for any one character.",
                "A star repeats what comes before it, any number of times.",
                "Groups and lists",
                "Brackets list the characters that fit: [aeiou].",
                "Parentheses group a part, and a bar means “or”: (pier|port).",
                "Start and end",
                "A caret finds the start of a line.",
                "A dollar sign finds the end of a line.",
                "Examples",
                ("har.or finds harbor. ^The finds lines that start with The. "):rep(24).."End.",
            }, "\n"),
        }
        assert(pages:control("next"))
        while pages:control("next").enabled do pages:onPageForward() end
        assert(pages.page > 1)
        while pages:control("prev").enabled do pages:onPageBack() end
        scene("pages", pages)
        scene("cancel", Window.notice{ text = "Connecting to Wi-Fi…", icon = "opening-clock", cancel = noop })
        local function row(label, n, enabled)
            return Number.row{ label = label, min = 0, max = 100, step = 1, enabled = enabled,
                icon = "sun", width = land and 1398 or 1022, format = function(v) return v.."%" end, get = function() return n end, set = noop }
        end
        scene("row", row("Brightness", 40))
        scene("min", row("Brightness", 0))
        scene("max", row("Brightness", 100))
        scene("disabled", row("Tiempo de espera antes de reducir el brillo de la pantalla", 40, false))
        local function editor(label, default)
            return Number.edit{ label = label, min = 10, max = 100, default = default, step = 5,
                get = function() return 40 end, set = noop }
        end
        local e = editor("Enter number")
        e:activate("5")
        e:activate("0")
        scene("entry", e)
        e = editor("Enter number")
        for _, digit in ipairs({ "1", "8", "0" }) do e:activate(digit) end
        scene("range", e)
        scene("reset", editor("Delay before the screen automatically dims while reading", 50))
        scene("pair", Number.edit{ label = "Full refresh rate", help = "Pages between full refreshes. −1 means once a chapter.",
            get = function() return { 12, 12 } end, set = noop,
            fields = { { label = "Regular", min = -1, max = 200, minusOne = "Once a chapter" }, { label = "Night", min = -1, max = 200, minusOne = "Once a chapter" } } })
        -- Keep Set and Cancel above the lower edge with real font metrics.
        local choices = {}
        for i = 1, 500 do choices[i] = i end
        local list = Number.edit{ label = "Scale", values = choices, default = 50,
            get = function() return 50 end, set = noop }
        local set, zero = list:control("primary"), list:control("0")
        local sy, zy = list.dimen.y+set.y, list.dimen.y+zero.y
        assert(list:control("next"))
        list:onPageForward()
        for _, digit in ipairs({ "9", "0", "0", "clear", "reset" }) do
            list:activate(digit)
            assert(list.dimen.y+list:control("primary").y == sy)
            assert(list.dimen.y+list:control("0").y == zy)
        end
        assert(list.dimen.h <= H)
        list:paintTo(screen.bb, 0, 0)
        list:free()
        local lengthy = Number.edit{ label = "Margins", help = ("Choose both margins. "):rep(120),
            fields = { { label = "Left", min = 0, max = 99 }, { label = "Right", min = 0, max = 99 } },
            get = function() return { 2, 4 } end, set = noop }
        assert(lengthy.dimen.h <= H and lengthy:control("next"))
        lengthy:onPageForward()
        lengthy:paintTo(screen.bb, 0, 0)
        lengthy:free()
        local verbose = Number.edit{ label = ("Margins "):rep(55), get = function() return {2, 3} end,
            fields = { { label = ("Left margin "):rep(80), min = 1, max = 10 },
                { label = "Right", min = 1, max = 10 } }, set = noop }
        assert(verbose.dimen.h <= H and #verbose.textViews == 2)
        verbose:paintTo(screen.bb, 0, 0)
        verbose:free()
        local body = require("ui/widget/verticalspan"):new{ width = 3000 }
        local custom = Window.frame{ title = "Notes", body = body, actions = { Window.primary("Done", noop) } }
        assert(custom.dimen.h <= H and custom.scroll)
        custom:paintTo(screen.bb, 0, 0)
        custom:free()
        local changed = Window.question{ title = "Delete file permanently?", consequence = "Tide Tables.pdf",
            primary = Window.primary("Delete", noop) }
        Theme.set("palette", "rose")
        scene("palette", changed)
    end
end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR "..tostring(err)))
