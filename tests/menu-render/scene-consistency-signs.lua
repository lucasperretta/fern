-- Render scene: the two shared R18 pieces (Fern consistency).
--   consistency-sign-*: the status-bar sign right of the clock, for each
--     background event (sync, sync failed, download, timer), in the reader
--     bar and the Home bar, in color, gray and night (painted inverted, saved
--     with the inverse flag cleared, as the other scenes do), and night-hw:
--     painted in day space and the whole frame inverted afterwards, as the
--     Libra Colour's hardware night mode shows it (canHWInvert: the buffer
--     is never inverted, so code that reads bb:getInverse() takes its day path).
--   consistency-undo-*: the shared Undo over a reading page (bottom margin)
--     and over Home (above the footer), color, gray and night, plus its
--     pressed button, its place above the corner narration player, and the
--     button-only form ("Back to p. 123", reading D8).
--   consistency-outline-{popup,sheet}: the Screen popup with today's popup
--     outline (what ships) and with the sheets' outline (gallery question
--     Q3), side by side for the maintainer.
-- Fixtures only: no radio, sync or timer runs. Run with
-- KOBO_RENDER_SCRIPT=scene-consistency-signs.lua and a private KOBO_RENDER_OUT.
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
local level, charging, charged = 100, false, false
local power = { getCapacity = function() return level end, isCharging = function() return charging end,
    isCharged = function() return charged end, getBatterySymbol = function() return "" end }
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
local UIManager = require("ui/uimanager")
local TextWidget = require("ui/widget/textwidget")
step("uimanager")

local Net = {}
package.loaded["ui/network/manager"] = Net
package.loaded["ui/widget/networksetting"] = {}
require("datetime").secondsToHour = function() return "19:42" end
local dirty = {}
UIManager.setDirty = function(_, widget, mode, region) dirty[#dirty + 1] = { mode = mode, region = region } end
UIManager.isWidgetShown = function() return true end
UIManager.show = function() end
UIManager.close = function() end
UIManager.scheduleIn = function() end
UIManager.unschedule = function() end
local StatusBar = dofile("/patches/kobo-status-bar.lua")
local Theme = assert(package.loaded.kobo_theme, "theme")
local Sign = assert(package.loaded.kobo_status_sign, "sign")
local Undo = dofile("/patches/KoboUndo.lua")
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
    bb:writePNG(path)
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    os.remove(path)
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
end
local radios = { status = function() return { wifi = "connected", bluetooth = "ready" } end, open = function() end }
local function bar(reader)
    local window = { handleEvent = function() end }
    return StatusBar:new{ width = W, host = window, show_parent = window, popups = radios, reader = reader,
        back = function() end, search = function() end }
end
local BAR_H = StatusBar.height()
local MODES = { { "color", {} }, { "gray", { color = false } }, { "night", { night = true } },
    { "night-hw", { night = true, hw = true } } }
local function mode(opts)
    KOBO_COLOR = opts.color ~= false
    screen.night_mode = opts.night or false
    Theme.invalidate()
end
local KINDS = { false, "sync", "sync-failed", "download", "timer" }
for _, m in ipairs(MODES) do
    mode(m[2])
    local canvas = BB.new(W, BAR_H * #KINDS * 2, BB.TYPE_BBRGB32)
    if m[2].night and not m[2].hw then canvas:setInverse(1) end
    canvas:fill(BB.COLOR_WHITE)
    local row = 0
    for _, kind in ipairs({ "reader", "home" }) do
        for _, k in ipairs(KINDS) do
            if k then Sign.show{ kind = k } else Sign.clear() end
            local s = bar(kind == "reader")
            s:paintTo(canvas, 0, row * BAR_H)
            local sl = s.slots[9]
            print(string.format("KOBO_GEOM sign %s %s %s icon_x=%s label_x=%s region=%d+%d room=%d screen_x=%d em=%s clock_em=%s",
                m[1], kind, tostring(k), tostring(sl.icon_x), tostring(sl.label_x), sl.region.x, sl.region.w,
                s.sign_room or -1, s.slots[6].region.x, tostring(sl.label and sl.label.face.size),
                tostring(s.slots[5].label and s.slots[5].label.face.size)))
            s:free()
            row = row + 1
        end
    end
    canvas:setInverse(0)
    if m[2].hw then canvas:invertRect(0, 0, canvas:getWidth(), canvas:getHeight()) end
    emit("consistency-sign-" .. m[1], canvas)
    canvas:free()
end
Sign.clear()
do
    mode({})
    require("datetime").secondsToDate = function() return "2026-12-11" end
    local status = bar(true)
    local canvas = BB.new(W, BAR_H, BB.TYPE_BBRGB32)
    canvas:fill(BB.COLOR_WHITE)
    status.slots[5].action()
    status:paintTo(canvas, 0, 0)
    emit("consistency-sign-date", canvas)
    status:free()
    canvas:free()
end
-- A sign arriving on a shown bar: the refreshed region is the sign slot only.
do
    mode({})
    local s = bar(true)
    local bb = BB.new(W, BAR_H, BB.TYPE_BBRGB32); bb:fill(BB.COLOR_WHITE); s:paintTo(bb, 0, 0)
    dirty = {}
    Sign.show{ kind = "sync" }
    for _, d in ipairs(dirty) do
        print(string.format("KOBO_DIRTY sign-show %s %d,%d %dx%d", d.mode, d.region.x, d.region.y, d.region.w, d.region.h))
    end
    bb:free(); s:free(); Sign.clear()
end

-- The Undo over a reading page and over Home.
local function page(bb, home)
    local face = Font:getFace("cfont", 22)
    if home then
        for r = 0, 2 do for c = 0, 2 do
            bb:paintRoundedRect(60 + c * 400, BAR_H + 60 + r * 470, 340, 420, BB.COLOR_LIGHT_GRAY, 8)
        end end
        bb:paintRect(0, H - BAR_H, W, BAR_H, BB.COLOR_WHITE)
        bb:paintRect(0, H - BAR_H, W, 3, BB.COLOR_GRAY)
        local t = TextWidget:new{ text = "Home footer", face = face }
        t:paintTo(bb, 60, H - BAR_H + 30); t:free()
    else
        local line = "The river ran quietly under the bridge, and the lamps along the bank came on one by one."
        for i = 0, 34 do
            local t = TextWidget:new{ text = line, face = face, max_width = W - 120 }
            t:paintTo(bb, 60, 60 + i * 45); t:free()
        end
    end
end
for _, m in ipairs(MODES) do
    mode(m[2])
    for _, where in ipairs({ "reader", "home" }) do
        local bb = BB.new(W, H, BB.TYPE_BBRGB32)
        if m[2].night and not m[2].hw then bb:setInverse(1) end
        bb:fill(BB.COLOR_WHITE)
        page(bb, where == "home")
        local above = where == "reader" and (H - math.floor(12 * W / 420 + 0.5)) or nil
        local u = Undo.Bar:new{ message = where == "reader" and "Highlight deleted" or "Removed from history",
            undo = function() end, above = above }
        u:paintTo(bb, 0, 0)
        local b = u:bounds()
        print(string.format("KOBO_GEOM undo %s %s frame=%d,%d %dx%d button=%d,%d %dx%d", m[1], where, b.x, b.y, b.w,
            b.h, u.button.dimen.x, u.button.dimen.y, u.button.dimen.w, u.button.dimen.h))
        bb:setInverse(0)
        if m[2].hw then bb:invertRect(0, 0, W, H) end
        emit("consistency-undo-" .. where .. "-" .. m[1], bb)
        bb:free()
    end
end
-- The pressed Undo button (the popup press, rounded).
do
    mode({})
    local bb = BB.new(W, H, BB.TYPE_BBRGB32); bb:fill(BB.COLOR_WHITE); page(bb, false)
    local u = Undo.Bar:new{ message = "Note deleted", undo = function() end, above = H - 36 }
    u._button_press = { target = u.button, down = true }
    u:paintTo(bb, 0, 0)
    local b = u:bounds()
    local crop = BB.new(b.w, b.h, BB.TYPE_BBRGB32)
    crop:blitFrom(bb, 0, 0, b.x, b.y, b.w, b.h)
    emit("consistency-undo-pressed", crop)
    crop:free(); bb:free()
end
-- Above the corner narration player (its pill in the lower right), and the
-- button-only form. The player stand-in is a window with the pill's box.
do
    mode({})
    package.loaded["apps/reader/readerui"] = { instance = {} }
    local pill = { _plugin_chrome = true, _minimized = true, visible = true,
        dimen = Geom:new{ x = W - 560, y = H - 190, w = 520, h = 130 } }
    UIManager._window_stack = { { widget = pill } }
    local bb = BB.new(W, H, BB.TYPE_BBRGB32); bb:fill(BB.COLOR_WHITE); page(bb, false)
    bb:paintRoundedRect(pill.dimen.x, pill.dimen.y, pill.dimen.w, pill.dimen.h, BB.COLOR_DARK_GRAY, 60)
    local u = Undo.Bar:new{ message = "Speed removed", undo = function() end }
    u:paintTo(bb, 0, 0)
    local b = u:bounds()
    print(string.format("KOBO_GEOM undo corner-player frame=%d,%d %dx%d pill_top=%d", b.x, b.y, b.w, b.h, pill.dimen.y))
    emit("consistency-undo-corner-player", bb)
    bb:free()
    UIManager._window_stack = {}
    bb = BB.new(W, H, BB.TYPE_BBRGB32); bb:fill(BB.COLOR_WHITE); page(bb, false)
    u = Undo.Bar:new{ button_text = "Back to p. 123", undo = function() end }
    u:paintTo(bb, 0, 0)
    b = u:bounds()
    print(string.format("KOBO_GEOM undo back-only frame=%d,%d %dx%d", b.x, b.y, b.w, b.h))
    emit("consistency-undo-back-only", bb)
    bb:free()
    package.loaded["apps/reader/readerui"] = nil
end

-- Gallery question Q3: the popup outline. Today's (ships) and the sheets'.
do
    mode({})
    local Popup = package.loaded.kobo_popup or dofile("/patches/KoboPopup.lua")
    for _, outline in ipairs({ "popup", "sheet" }) do
        Popup.OUTLINE = outline
        local bb = BB.new(W, H, BB.TYPE_BBRGB32); bb:fill(BB.COLOR_WHITE); page(bb, false)
        local popup = Popup:new{ title = "Screen", build = function(p)
            -- The Screen popup's real row and words (KoboStatusPopups screenBody).
            p:row("Appearance", nil, { { text = "Light", width = 62, run = function() end },
                { text = "Dark", width = 62, pressed = true, run = function() end } })
            p:row("Rotation lock", "Keeps the page upright", { { text = "Off", width = 54, pressed = true,
                run = function() end }, { text = "On", width = 54, run = function() end } })
        end }
        popup:paintTo(bb, 0, 0)
        local st = Popup.frameStyle(popup)
        print(string.format("KOBO_GEOM outline %s border=%d edge=%s", outline, st.border, tostring(st.edge and st.edge.a)))
        emit("consistency-outline-" .. outline, bb)
        bb:free(); popup:free()
    end
    Popup.OUTLINE = "popup"
end
step("consistency done")
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
