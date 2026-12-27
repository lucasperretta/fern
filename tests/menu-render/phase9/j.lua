-- KOBO_RENDER_SCRIPT=phase9/j.lua. Stage the four plugin modules and icons in patches/a.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = xpcall(function()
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
local Font = require("ui/font")
for _, key in ipairs({ "scfont", "hpkfont", "infont", "smallinfont" }) do
    Font.fontmap[key] = "../patches/a/DroidSansMono.ttf"
end
for i, path in pairs(Font.fallbacks) do
    if path == "nerdfonts/symbols.ttf" or path:match("^freefont/") then
        Font.fallbacks[i] = "../patches/a/"..path:match("[^/]+$")
    end
end
local Theme = dofile("/patches/KoboTheme.lua")
package.loaded.audiobook_gettext = require("gettext")
local BtUI = dofile("/patches/a/btui.lua")
local M = dofile("/patches/FernBluetoothPopup.lua")
local Dialog = dofile("/patches/a/headphonedialog.lua")
local function noop() end
local top
UIManager.show = function(_, widget)
    top = widget
    if widget.showKeyboard then
        widget:onShow()
        widget.dimen.y = H-widget.dimen.h -- the keyboard is not painted by this scene
    end
end
UIManager.setDirty = noop
UIManager.close = function(_, widget) widget:onCloseWidget() end
for _, land in ipairs({ true, false }) do
    W, H = land and 1680 or 1264, land and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    for _, night in ipairs({ false, true }) do
        screen.night_mode = night
        screen.bb:setInverse(night and 1 or 0)
        Theme.set("palette", "sage")
        Theme.invalidate()
        local function scene(s, win)
            if land and (s == "rename" or s == "save-failed") then
                local label
                for _, item in ipairs(win.items) do
                    if item.widget and item.widget.text == "Reset to original name" then label = item end
                end
                assert(label and label.x == win:control("reset").x
                    and label.x+label.widget:getSize().w <= win:control("cancel").x, "Reset overlaps Cancel")
            end
            local tag = (land and "land-" or "up-")..(night and "night-" or "light-")..s
            local d = win.dimen
            assert(d.w <= W and d.h <= H and d.y >= 0 and d.y+d.h <= H, tag)
            screen.bb:fill(BB.COLOR_WHITE)
            win:paintTo(screen.bb, 0, 0)
            step(tag.." "..d.x.." "..d.y.." "..d.w.." "..d.h)
            screen.bb:setInverse(0)
            emit(tag)
            screen.bb:setInverse(night and 1 or 0)
        end
        local a = { name = "Willow Buds", address = "AA:00:00:00:00:01", paired = true, connected = true, ready = true }
        local b = { name = "Loft speaker", address = "AA:00:00:00:00:02", paired = true }
        local c = { name = "Dune Studio", address = "AA:00:00:00:00:03", paired = true }
        local nearby = { name = "Beachcomber", address = "AA:00:00:00:00:04" }
        local bt, power, playing = {}, nil, true
        local plugin = { bt_manager = bt, media_engine = { isPlaying = function() return playing end } }
        local snapshot = { powered = true, bt = bt, devices = { a, b, c } }
        local api = { state = function() return snapshot end, request = function() return power end }
        local function popup(s, opt)
            opt = opt or {}
            opt.plugin, opt.bt_ui, opt.context = plugin, BtUI, {}
            local win = M.new(opt, api)
            scene(s, win)
            return win
        end
        local edit = M.hold(plugin, BtUI, { name = "Altavoces inalámbricos de la biblioteca del conservatorio", address = b.address, paired = true }, noop, noop)
        edit.list:activate("rename")
        local editor
        for child in pairs(edit.children) do editor = child end
        assert(editor:control("close") and editor.dimen.w == (land and 1520 or 1120))
        local function editorBounds()
            local name, border
            for _, item in ipairs(editor.items) do
                local widget = item.widget
                if widget and widget ~= editor[1] and widget.text == editor[1]:getText() then name = widget end
                if item.line and item.radius == 18 and item.w > editor[1].width and item.w < editor.dimen.w then border = item end
            end
            step("editor "..editor.dimen.h.." name "..tostring(name and name:getSize().h))
            assert(name and name:getSize().h > 80, "the long device name must wrap")
            assert(border and editor[1].bordersize == 0, "only the rounded field border")
            assert(editor.dimen.h <= (land and 566 or 963), "editor exceeds its height")
        end
        editorBounds()
        scene("rename", editor)
        BtUI.names.set = function() return nil end
        editor:activate("primary")
        editorBounds()
        scene("save-failed", editor)
        step("keyboard "..editor[1]:getKeyboardDimen().h.." editor "..editor.dimen.h)
        assert(editor.dimen.y+editor.dimen.h <= H-editor[1]:getKeyboardDimen().h, "keyboard overlaps Save")
        if land then
            local cancel, save = editor:control("cancel"), editor:control("primary")
            assert(cancel.x >= editor.dimen.w/2 and cancel.x+cancel.w < save.x and cancel.y == save.y)
            assert(editor[1].dimen.y+editor[1].dimen.h <= editor.dimen.y+save.y)
        end
        editor:close()
        -- Very long names scroll inside the label, never under Save.
        local long = M.hold(plugin, BtUI, { name = string.rep("Wireless studio ", 14),
            address = b.address, paired = true }, noop, noop)
        long.list:activate("rename")
        local large = next(long.children)
        large:activate("primary")
        assert(large.textViews and large.dimen.h <= (land and 566 or 963), "long name hides actions")
        assert(large.dimen.y+large.dimen.h <= H-large[1]:getKeyboardDimen().h)
        if not land then
            W, H = 1680, 1264
            local upright = screen.bb
            screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
            large:onSetDimensions()
            assert(large.dimen.w == 1520 and large[1]:isKeyboardVisible(), "rotate editor with keyboard")
            large:onGesture{ ges = "tap", pos = Geom:new{ x = 1, y = 1, w = 1, h = 1 } }
            assert(large.keyboardHidden and not large[1]:isKeyboardVisible())
            large[1]:onTapTextBox(nil, { pos = Geom:new{ x = 900, y = 540, w = 1, h = 1 } })
            assert(large[1]:isKeyboardVisible() and large.dimen.y+large.dimen.h <= H-large[1]:getKeyboardDimen().h,
                "Save after rotation and a second tap on the field")
            screen.bb:free()
            screen.bb = upright
            W, H = 1264, 1680
        end
        large:close()
        local base = popup("playing")
        base:chooseDevice()
        scene("which", top)
        top.list:activate(a.address)
        scene("actions", top)
        top.list:activate("forget")
        assert(top.dimen.w == 1120 and top:control("close"))
        scene("question", top)
        local remove = BtUI.forgetDevice
        BtUI.forgetDevice = function() return false end
        top:activate("primary")
        base:refresh()
        scene("forget-failed", base)
        base:activate("retry")
        BtUI.forgetDevice = function() return true end
        top:activate("primary")
        scene("forgotten", top)
        top:onBack()
        local inactive = M.hold(plugin, BtUI, b, noop, noop)
        scene("held-connect", inactive)
        inactive:close()
        local held = M.hold(plugin, BtUI, a, noop, noop)
        scene("held", held)
        held.list:activate("forget")
        scene("held-question", top)
        top:activate("primary")
        scene("held-forgotten", top)
        top:onBack()
        BtUI.forgetDevice = remove
        playing = false
        popup("ready")
        a.ready, a.unverified = false, true
        popup("unconfirmed")
        a.unverified = false
        popup("no-audio")
        a.connected = false
        popup("disconnected")
        popup("pairing", { bt_pairing = nearby, bt_connecting = nearby.address })
        popup("connecting", { bt_operation = {}, bt_connecting = a.address })
        bt._restore_request = { addr = a.address }
        popup("reconnecting")
        bt._restore_request.sent = true
        popup("waiting", { bt_operation = {}, bt_connecting = a.address })
        bt._restore_request = nil
        popup("pair-failed", { bt_device_error = { name = nearby.name, device = nearby, kind = "pairing" } })
        popup("connect-failed", { bt_device_error = { name = b.name, device = b } })
        popup("searching", { bt_scanning = {} })
        popup("nearby", { bt_discovered = { nearby } })
        popup("none-found", { bt_discovered = {} })
        popup("scan-failed", { bt_error = "Failed", bt_scan_failed = true })
        a.connected, a.ready = true, true
        popup("disconnect-failed", { bt_device_error = { disconnect = true } })
        popup("off-failed", { bt_error = "Failed" })
        a.name, b.name = "Hawthorn Conservatory wireless headphones", "Altavoces inalámbricos de la biblioteca del conservatorio"
        popup("long")
        for i = 4, 12 do snapshot.devices[i] = { name = "Speaker "..i, address = tostring(i) } end
        assert(popup("many").scroll)
        snapshot.devices = { a }
        popup("one")
        snapshot.devices = {}
        popup("empty")
        snapshot.powered = false
        popup("off")
        popup("on-failed", { bt_error = "Failed" })
        power = { pending = true }
        popup("power")
        snapshot.bt = nil
        popup("unavailable")
        local picker = { devices = { a, b, nearby }, selected = nearby, queued = true, busy = function() return false end }
        for _, state in ipairs({ "choose", "scanning", "connecting", "pairing", "power", "failed", "refused", "empty" }) do
            picker.state = state
            if state == "failed" then picker.failure = "Check the device is on and nearby." end
            if state == "refused" then
                picker.state, picker.failure_kind, picker.failure = "failed", "pairing", "Put the device in pairing mode, then tap Retry."
            elseif state == "empty" then picker.state, picker.devices = "choose", {} end
            local dialog = Dialog:new{ picker = picker }
            scene("picker-"..state, dialog)
            dialog:freeParts()
        end
        collectgarbage()
    end
end
end, debug.traceback)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR "..tostring(err)))
