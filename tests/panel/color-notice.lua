-- run-host:
-- covers: patches/2-fern-color-notice.lua
-- tier: everyday
-- Stock's notice about color rendering stays away on a color screen, and nothing else changes: the setting, the
-- Color rendering row, a saved choice and the warning on a grayscale screen. Runs KOReader's own launch code and
-- row around the patch, so a stock change to either fails here.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
T.koreader()
local check, stock = T.check, T.stock()
local Settings = require("luasettings")

local function read(path)
    local file = assert(io.open(path, "rb"))
    local text = file:read("*a")
    file:close()
    return text
end

-- reader.lua, from the color notice to the end of the grayscale warning. It must follow
-- the late user patches, or a patch could not get ahead of the notice.
local reader = read(stock .. "/reader.lua")
local late = assert(reader:find("userpatch.applyPatches(userpatch.late)", 1, true), "late user patches moved")
local first = assert(reader:find("-- Inform once about color rendering", late, true), "color notice moved")
local last = assert(reader:find("\nlocal exit_code", first, true), "end of the launch checks moved")
local after_patches = reader:sub(first, last)
assert(after_patches:find("Documents will be rendered in color", 1, true), "color notice changed")
assert(after_patches:find("Color rendering is mistakenly enabled", 1, true), "grayscale warning moved")
after_patches = assert(loadstring(after_patches, "=stock reader.lua"))

-- Device:init's Screen.isColorEnabled, which the Color rendering row reads.
local generic = read(stock .. "/frontend/device/generic/device.lua")
local open = "self.screen.isColorEnabled = function()"
first = assert(generic:find(open, 1, true), "Screen.isColorEnabled moved")
last = assert(select(2, generic:find("\n    end\n", first, true)), "Screen.isColorEnabled changed")
local color_enabled = assert(loadstring("return function(self) return "
    .. generic:sub(first + #open - #"function()", last) .. " end", "=stock device.lua"))()

local shown, events, restarts, waits
T.module("ui/uimanager", {
    show = function(_, widget) shown[#shown + 1] = widget end,
    broadcastEvent = function(_, event) events[#events + 1] = event end,
    askForRestart = function() restarts = restarts + 1 end,
    runOnce = function() waits = waits + 1 end,
})
T.module("ui/event", { new = function(_, name) return name end })
T.module("ui/widget/infomessage", { new = function(_, widget) widget.kind = "notice"; return widget end })
T.module("ui/widget/confirmbox", { new = function(_, widget) widget.kind = "warning"; return widget end })
local canvas = { setColorRenderingEnabled = function(self, value) self.enabled = value end }
T.module("document/canvascontext", canvas)

-- One launch: device setup, the late user patches, then the stock checks.
-- Returns the stock Color rendering row.
local function launch(settings, color, with_patch)
    G_reader_settings = settings
    shown, events, restarts, waits = {}, {}, 0, 0
    local device = {
        isKobo = function() return true end,
        hasColorScreen = function() return color end,
        screen = { isColorScreen = function() return color end },
    }
    device.screen.isColorEnabled = color_enabled(device)
    package.loaded.device = device
    canvas.enabled = device.screen.isColorEnabled()
    if with_patch then T.patch("2-fern-color-notice") end
    setfenv(after_patches, setmetatable({
        Device = device, UIManager = package.loaded["ui/uimanager"], CanvasContext = canvas,
        _ = require("gettext"),
    }, { __index = _G }))()
    return dofile(stock .. "/frontend/ui/elements/screen_color_menu_table.lua")
end

local function fresh(saved)
    return Settings:wrap({ color_rendering = saved })
end

local function same(a, b)
    for key, value in pairs(a) do if b[key] ~= value then return false end end
    for key in pairs(b) do if a[key] == nil then return false end end
    return true
end

-- Color screen, no saved choice. Stock alone shows the notice and saves the setting as on.
local stock_settings = fresh()
local stock_row = launch(stock_settings, true, false)
check(#shown == 1 and shown[1].kind == "notice"
    and shown[1].text:find("Documents will be rendered in color", 1, true), "stock no longer shows the color notice")
check(stock_settings.data.color_rendering == true, "stock saves the setting as on")
-- Read now: the next launch replaces the settings both rows look at.
local stock_checked, stock_canvas = stock_row.checked_func(), canvas.enabled
check(stock_checked == true and stock_canvas == true, "stock's row is checked and the renderer in color")

-- With the patch the notice is gone, and the settings, the row and the renderer end up as stock leaves them.
local settings = fresh()
local row = launch(settings, true, true)
check(#shown == 0, "color notice shown on a fresh install")
check(same(settings.data, stock_settings.data), "Color rendering differs from stock after a fresh install")
check(row.checked_func() == stock_checked, "the row is checked as stock leaves it")
check(row.enabled == stock_row.enabled and canvas.enabled == stock_canvas, "the row and the renderer are as stock leaves them")
check(#events == 0 and restarts == 0, "no event and no restart")

-- Turned off from the stock row, the choice survives later launches.
row.callback()
check(settings.data.color_rendering == false and canvas.enabled == false and restarts == 1, "the row turns color off and asks for a restart")
for _ = 1, 2 do
    row = launch(settings, true, true)
    check(#shown == 0 and waits == 0, "nothing shown while it is off")
    check(settings.data.color_rendering == false and row.checked_func() == false and canvas.enabled == false, "off stays off")
end
-- Turned back on from the row, it stays on.
row.callback()
row = launch(settings, true, true)
check(#shown == 0 and settings.data.color_rendering == true and row.checked_func() == true, "on again stays on")

-- Color screen, a saved choice: on stays on and off stays off, with nothing shown.
for _, saved in ipairs{ true, false } do
    settings = fresh(saved)
    row = launch(settings, true, true)
    check(#shown == 0 and waits == 0, "something shown over a saved choice")
    check(same(settings.data, { color_rendering = saved }), "saved choice changed")
    check(row.checked_func() == saved and canvas.enabled == saved, "the row and the renderer follow the saved choice")
end

-- Grayscale screen: the setting stays unset and the row stays off and disabled.
settings = fresh()
row = launch(settings, false, true)
check(#shown == 0 and waits == 0, "nothing shown on a grayscale screen")
check(next(settings.data) == nil and not settings:has("color_rendering"), "setting saved on a grayscale screen")
check(row.checked_func() == false and row.enabled == false and canvas.enabled == false, "the row is off and disabled on a grayscale screen")

-- Grayscale screen with a saved off: nothing changes.
settings = fresh(false)
launch(settings, false, true)
check(#shown == 0 and same(settings.data, { color_rendering = false }), "a saved off stays on a grayscale screen")

-- Grayscale screen with color saved as on: the stock warning still shows, waits for an
-- answer, and its Disable still clears the setting.
settings = fresh(true)
launch(settings, false, true)
check(#shown == 1 and shown[1].kind == "warning" and waits == 1, "grayscale warning missing")
check(shown[1].text:find("Color rendering is mistakenly enabled", 1, true), "the grayscale warning says why")
check(same(settings.data, { color_rendering = true }), "the setting waits for the answer")
shown[1].ok_callback()
check(not settings:has("color_rendering") and canvas.enabled == false and events[1] == "ColorRenderingUpdate", "Disable clears the setting and tells the renderer")

T.finish()
