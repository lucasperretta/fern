-- English keyboard at the Kobo Libra Colour's full resolution.
-- Stage stock coverbrowser.koplugin, opds.koplugin and l10n/es/koreader.mo
-- under patches/, plus the fonts used by scene-stock-screens.lua. Point
-- KOBO_RENDER_ICONS and KOBO_RENDER_SHELVES to the icons and shelf art.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = xpcall(function()
require("setupkoenv")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
G_reader_settings:saveSetting("home_dir", "/mnt/onboard/Books")
G_reader_settings:saveSetting("highlight_dialog_position", "center")
KOBO_COLOR = true
local BB = require("ffi/blitbuffer")
local W, H = 1264, 1680
local fakeDevice = { display_dpi = 300, model = "Kobo_monza", home_dir = "/mnt/onboard/Books",
    screen_saver_mode = false, screen_saver_lock = false, screen_dpi = false }
local screen = require("ffi/framebuffer_dummy"):new{ device = fakeDevice, debug = function() end }
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
screen.bb:fill(BB.COLOR_WHITE)
screen.isColorEnabled = function() return KOBO_COLOR end
screen.getWidth = function() return W end
screen.getHeight = function() return H end
fakeDevice.screen = screen
-- Power fixture: 72 %, not charging; frontlight on at 40 %, warmth 60 %.
local power = { getCapacity = function() return 72 end, isCharging = function() return false end,
    isCharged = function() return false end, getBatterySymbol = function() return "" end,
    fl_min = 0, fl_max = 100, fl_intensity = 40, fl_warmth_min = 0, fl_warmth_max = 100,
    fl_warmth = 60, auto_warmth = false }
function power:isFrontlightOn() return true end
function power:isFrontlightOff() return false end
function power:frontlightIntensity() return self.fl_intensity end
function power:frontlightWarmth() return 60 end
function power:toNativeWarmth(w) return w end
function power:fromNativeWarmth(w) return w end
function power:getDismissBatteryStatus() return false end
function power:setDismissBatteryStatus() end
function power:isAuxBatteryConnected() return false end
setmetatable(power, { __index = function() return function() return false end end })
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, hasFrontlight = true,
    hasNaturalLight = true, hasNaturalLightMixer = true, canUseWAL = true, isKobo = true, hasGSensor = true,
    hasClipboard = true, canToggleMassStorage = true, canRestart = true, hasBattery = true,
    hasWifiToggle = true, hasWifiManager = true, canPowerOff = true, canSuspend = true, canReboot = true }
setmetatable(fakeDevice, { __index = function(_, k)
    if k == "input" then return { group = { Back = { "Back" }, PgFwd = { "RPgFwd" }, PgBack = { "RPgBack" },
        Cursor = {}, Any = {}, }, fake_event_args = {}, setClipboardText = function() end,
        getClipboardText = function() return "" end, hasClipboardText = function() return false end,
        inhibitInputUntil = function() end } end
    if k == "getPowerDevice" then return function() return power end end
    if k == "powerd" then return power end
    if yes[k] then return function() return true end end
    return function() return false end
end })
package.loaded.device = fakeDevice
require("document/canvascontext"):init(fakeDevice)
local Geom = require("ui/geometry")
screen.getSize = function() return Geom:new{ w = W, h = H } end
local lfs = require("libs/libkoreader-lfs")
local Font = require("ui/font")
step("env")

local UIManager = require("ui/uimanager")
local TextWidget = require("ui/widget/textwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
UIManager.scheduleIn = function() end
UIManager.nextTick = function() end
UIManager.tickAfterNext = function() end
UIManager.unschedule = function() end
UIManager.forceRePaint = function() end
UIManager.broadcastEvent = function() end
UIManager.preventStandby = function() end
UIManager.allowStandby = function() end
UIManager.event_handlers = UIManager.event_handlers or {}
local ffi = require("ffi")
local translate = require("gettext")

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
local function emit(name)
    local path = "/tmp/" .. name .. ".png"
    local inverse = screen.bb:getInverse()
    screen.bb:setInverse(0)
    if KOBO_COLOR then
        screen.bb:writePNG(path)
    else
        local gray = BB.new(W, H, BB.TYPE_BB8)
        gray:blitFrom(screen.bb)
        gray:writePNG(path)
        gray:free()
    end
    screen.bb:setInverse(inverse)
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    os.remove(path)
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
    step("rendered " .. name)
end

local function noop() end
G_reader_settings:saveSetting("keyboard_layout", "en")
G_reader_settings:saveSetting("keyboard_key_border", false)
G_reader_settings:saveSetting("flash_keyboard", false)
local stocks = "/patches/fern-render-fonts/"
for _, name in ipairs({ "scfont", "infont", "hpkfont", "smallinfont" }) do
    Font.fontmap[name] = lfs.attributes(stocks .. "DroidSansMono.ttf", "mode") == "file"
        and "../patches/fern-render-fonts/DroidSansMono.ttf" or "NotoSans-Regular.ttf"
end
for i, path in ipairs(Font.fallbacks) do
    local name = path:match("/([^/]+)$")
    if name and lfs.attributes(stocks .. name, "mode") == "file" then
        Font.fallbacks[i] = "../patches/fern-render-fonts/" .. name
    end
end

local function upvalue(fn, name)
    for i = 1, math.huge do
        local n, v = debug.getupvalue(fn, i)
        if n == name then return v end
        if not n then error("No upvalue " .. name) end
    end
end

dofile("/patches/KoboThemeLoad.lua")
local Theme = assert(package.loaded.kobo_theme)
for _, name in ipairs({ "2-kobo-theme", "2-fern-consistency-chrome", "2-fern-name", "2-material-library-icons",
    "2-fern-dialogs-lists", "2-fern-dialogs-shared", "2-fern-dialogs-quiet" }) do
    dofile("/patches/" .. name .. ".lua")
end
dofile("/patches/2-fern-consistency-press.lua")
dofile("/patches/2-fern-keyboard.lua")
local StatusBar = dofile("/patches/kobo-status-bar.lua")
local FileChooser = require("ui/widget/filechooser")
local searchOverlay = upvalue(FileChooser.updatePageInfo, "syncSearchOverlay")
local host = { handleEvent = noop }
local function statusBar()
    return StatusBar:new{ width = W, host = host, show_parent = host,
        popups = { status = function() return { wifi = "off", bluetooth = "off" } end, open = noop },
        back = noop, search = noop }
end

local function drawText(bb, x, y, value, face, color)
    local widget = TextWidget:new{ text = value, face = face, fgcolor = color }
    widget:paintTo(bb, x, y)
    widget:free()
end

local function mode(w, h, night, rgb)
    W, H, KOBO_COLOR = w, h, rgb ~= false
    screen.night_mode = night or false
    Theme.invalidate()
    screen.bb:free()
    screen.bb = BB.new(w, h, BB.TYPE_BBRGB32)
    screen.bb:setInverse(night and 1 or 0)
    screen.bb:fill(BB.COLOR_WHITE)
end

local function paintStack()
    for _, window in ipairs(UIManager._window_stack) do
        local widget = window.widget
        if not widget.invisible then widget:paintTo(screen.bb, window.x or 0, window.y or 0) end
    end
end

local function clearStack()
    local stack = UIManager._window_stack
    for i = #stack, 1, -1 do
        if stack[i] then UIManager:close(stack[i].widget) end
    end
end

-- The same cover-grid classes as scene-home-progress, with invented titles
-- and generated book art. Search is its real InputText row.
local Search = dofile("/patches/storyteller-home/StorytellerHomeSearch.lua")
local library = { "A Map of Rain", "The Reed Bridge", "Salt and Glass", "Letters at Dawn",
    "A Long Low Tide", "The Winter Orchard", "Small Hours", "The Lantern Keeper" }
local cover_colors = { 0x476962, 0x8f6757, 0x365269, 0xb2a074, 0x545c79, 0x648054, 0x956f74, 0x526d72 }
local function rgb(hex)
    return BB.ColorRGB32(math.floor(hex / 65536) % 256, math.floor(hex / 256) % 256, hex % 256, 255)
end
local function cover(i)
    local bb = BB.new(250, 380, BB.TYPE_BBRGB32)
    bb:paintRectRGB32(0, 0, 250, 380, rgb(cover_colors[i]))
    local line = rgb(0xe1d9c8)
    bb:paintBorderRGB32(14, 14, 222, 352, 2, line, 2)
    if i % 3 == 1 then
        for j = 1, 6 do
            bb:paintCircle(124, 128, 13 + j * 10, line, 1)
        end
    elseif i % 3 == 2 then
        for j = 1, 6 do
            bb:paintBorderRGB32(34 + j * 9, 51 + j * 13, 185 - j * 18, 168 - j * 19, 1, line, 4)
        end
    else
        for j = 1, 6 do
            local w = 100 + j * 15
            bb:paintRectRGB32(math.floor((250 - w) / 2), 69 + j * 18, w, 2, line)
        end
    end
    local a, b = library[i]:match("^(.*) (%S+)$")
    for row, value in ipairs({ a, b }) do
        local title = TextWidget:new{ text = value, face = Font:getFace("NotoSerif-Regular.ttf", 14),
            fgcolor = BB.COLOR_WHITE }
        title:paintTo(bb, math.floor((250 - title:getWidth()) / 2), 235 + row * 31)
        title:free()
    end
    drawText(bb, 94, 334, "M. Vale", Font:getFace("cfont", 8), BB.COLOR_WHITE)
    return bb
end

package.path = "/patches/coverbrowser.koplugin/?.lua;" .. package.path
local art_by_path = {}
package.loaded.bookinfomanager = {
    getBookInfo = function(_, path)
        local entry = art_by_path[path]
        if entry then
            local art = entry.art
            return { cover_fetched = true, has_cover = true, cover_bb = art:copy(),
                cover_w = art:getWidth(), cover_h = art:getHeight(), title = entry.name }
        end
    end,
    getCachedCoverSize = function(w, h, mw, mh)
        local s = math.min(mw / w, mh / h)
        return math.floor(w * s + 0.5), math.floor(h * s + 0.5), s
    end,
    isCachedCoverInvalid = function() return false end,
    getSetting = noop, saveSetting = noop, isExtractingInBackground = function() return false end,
    extractInBackground = noop,
}
local userpatch = require("userpatch")
local register = userpatch.registerPatchPluginFunc
local hooks = {}
userpatch.registerPatchPluginFunc = function(name, fn) if name == "coverbrowser" then hooks[#hooks + 1] = fn end end
dofile("/patches/2-clean-library-grid.lua")
userpatch.registerPatchPluginFunc = register
local plugin = { name = "coverbrowser", addToMainMenu = noop }
for _, hook in ipairs(hooks) do hook(plugin) end
local CoverGrid = require("mosaicmenu")
local Progress = dofile("/patches/2-fern-home-progress.lua")
local Item = assert(Progress._upvalue(CoverGrid._updateItemsBuildUI, "MosaicMenuItem", 3))
local Shelves = assert(package.loaded.kobo_library_shelves)
local BookList = require("ui/widget/booklist")
G_reader_settings:saveSetting("home_dir", "/home")
G_reader_settings:saveSetting("library_home_background", "off")
G_reader_settings:saveSetting("library_show_shelves", true)
G_reader_settings:saveSetting("library_shelf_style", "shelf-wood")
G_reader_settings:saveSetting("library_hardcover", true)
G_reader_settings:saveSetting("library_grid_radius", 4)
G_reader_settings:saveSetting("library_grid_gap", 8)
for i, name in ipairs(library) do
    art_by_path["/home/cover-" .. i .. ".epub"] = { name = name, art = cover(i) }
end

local function home(paint_search)
    local header, footer = StatusBar.height(), screen:scaleBySize(48)
    local chooser = { name = "filemanager", display_mode_type = "mosaic", _do_cover_images = true, path = "/home",
        inner_dimen = Geom:new{ w = W, h = H - header - footer },
        nb_cols_portrait = 4, nb_rows_portrait = 3, nb_cols_landscape = 4, nb_rows_landscape = 3, item_table = {},
        getBookInfo = BookList.getBookInfo, ui = host, show_parent = host, page = 1 }
    for i, title in ipairs(library) do
        chooser.item_table[i] = { is_file = true, path = "/home/cover-" .. i .. ".epub", text = title }
    end
    CoverGrid._recalculateDimen(chooser)
    Shelves.paint(chooser, screen.bb, 0, header)
    local top = header + chooser._library_grid_top
    for i, entry in ipairs(chooser.item_table) do
        local row, col = math.floor((i - 1) / 4), (i - 1) % 4
        local w, h = chooser.item_width, chooser.item_height
        local x = chooser._library_grid_left + col * (w + chooser.item_margin)
        local y = top + row * (h + chooser._library_row_gap)
        local item = Item:new{ entry = entry, text = entry.text, menu = chooser,
            dimen = Geom:new{ w = w, h = h }, width = w, height = h, do_cover_image = true }
        item:paintTo(screen.bb, x, y)
    end
    if not paint_search then
        local bar = statusBar()
        bar:paintTo(screen.bb, 0, 0)
        bar:free()
        return
    end
    local search = Search.new({ chooser = chooser, query = "rain", setQuery = noop, toggleSearch = noop }, W, header)
    chooser[1] = { {} }
    chooser.custom_title_bar = { width = W, _home_controls = true }
    chooser._storyteller_home = { attachSearch = function() return search end }
    searchOverlay(chooser)
    local overlay = assert(chooser._library_search_overlay)
    Search.showKeyboard(search)
    overlay:paintTo(screen.bb, 0, 0)
    overlay[1] = nil
    if overlay.mask then overlay.mask:free() end
    return search
end

local function assertBounds(widget, keyboard_height)
    local d = widget.dimen
    keyboard_height = keyboard_height or (W > H and 590 or 610)
    assert(d.y and d.y >= 0 and d.y + d.h <= H - keyboard_height,
        "form extends beneath the keyboard: " .. tostring(d.y) .. " + " .. tostring(d.h))
end

local function assertSameOutside(before, region)
    local after = screen.bb
    local function rowPart(bb, y, x, length)
        local pixels = ffi.cast("const uint8_t *", bb.data)
        return ffi.string(pixels + y * bb.stride + 4 * x, 4 * length)
    end
    local function assertPart(y, x, length)
        assert(rowPart(before, y, x, length) == rowPart(after, y, x, length),
            "popup changed pixels outside its region on row " .. y)
    end
    for y = 0, H - 1 do
        if region and y >= region.y and y < region.y + region.h then
            assertPart(y, 0, region.x)
            local right = region.x + region.w
            assertPart(y, right, W - right)
        else
            assertPart(y, 0, W)
        end
    end
end

local home_pixels
local function accents(key, name)
    local before = screen.bb:copy()
    key:onHoldSelect()
    local popup = UIManager:getNthTopWidget()
    assert(popup.parent_key == key)
    paintStack()
    local d = popup.box
    assert(d.x >= 0 and d.y >= 0 and d.x + d.w <= W and d.y + d.h <= H)
    for _, row in ipairs(popup.layout) do
        for _, item in ipairs(row) do
            if item._keyOrigHoldPanHandler then
                local origin = item[1].dimen
                assert(origin.y + math.floor(origin.h / 2) == key.dimen.y + math.floor(key.dimen.h / 2))
                assert(origin.x + math.floor(origin.w / 2) == key.dimen.x + math.floor(key.dimen.w / 2))
                assert(not key.ignore_key_release)
            end
        end
    end
    assertSameOutside(before, popup.dimen)
    emit(name)
    UIManager:close(popup)
    screen.bb:blitFrom(home_pixels)
    paintStack()
    assertSameOutside(before)
    before:free()
end

Theme.set("palette", "sage")
mode(1264, 1680, false)
local search = home(true)
local keyboard = search.input.keyboard
home_pixels = screen.bb:copy()
paintStack()
emit("1-letters")
keyboard.layout[4][1]:onTapSelect(true)
paintStack()
emit("2-shift")

assert(keyboard._fern_grid)
accents(keyboard.layout[2][3], "4-accents")
accents(keyboard.layout[3][1], "10-accents-left")
keyboard.layout[5][2]:onTapSelect(true)
paintStack()
emit("3-symbols")
keyboard.layout[4][1]:onTapSelect(true)
paintStack()
emit("7-symbols-2")
keyboard.layout[5][2]:onTapSelect(true)
keyboard.layout[4][1]:onTapSelect(true)
paintStack()
assert(keyboard.layout[3][1].label == "a")
accents(keyboard.layout[2][9], "8-accents-right")
home_pixels:free()
keyboard.layout[4][1]:onHoldSelect()
paintStack()
assert(keyboard[1][1].shift == "caps")
emit("9-caps")
clearStack()
Search.dispose(search)

mode(1680, 1264, false)
local page = TextBoxWidget:new{
    text = string.rep("Birds skimmed over the water. In the distance the reeds bent toward the marsh. ", 5),
    face = Font:getFace("NotoSerif-Regular.ttf", 21), width = W - 192, alignment = "justify" }
page:paintTo(screen.bb, 96, 178)
page:free()
local ReaderBookmark = require("apps/reader/modules/readerbookmark")
local note = {
    text = "At dawn, the last boat turned back toward the village.",
    note = "Look for the same boat in the next chapter.\nThe river carries the sound from the village.\nCompare this with the opening scene.",
    drawer = "lighten",
}
local bookmark = setmetatable({ ui = { annotation = { annotations = { note } } },
    _getDialogHeader = function() return note.text end }, { __index = ReaderBookmark })
bookmark:setBookmarkNote(1, false, nil, noop)
paintStack()
local dialog = UIManager._window_stack[1].widget
assertBounds(dialog.dialog_frame)
emit("5-landscape-note")
clearStack()

mode(1264, 1680, true)
Theme.set("night_palette", "lavender")
home(false)
local Account = dofile("/patches/FernStorytellerAccount.lua")
assert(Account.serverAddress({ settings = { server_url = "https://tales.example" } }))
paintStack()
assertBounds(UIManager._window_stack[1].widget)
assert(UIManager:getNthTopWidget().layout[5][4].label == "OK")
emit("6-night")
clearStack()

-- A long localized action in a real OPDS dialog.
mode(1680, 1264, false)
translate.dirname = "/patches/l10n"
assert(translate.changeLang("es"))
package.path = "/patches/opds.koplugin/?.lua;" .. package.path
local OPDS = require("opdsbrowser")
local browser = setmetatable({}, { __index = OPDS })
function browser:getFileName() return "Un mapa de lluvia", "Un mapa de lluvia" end
function browser:getCurrentDownloadDir() return "/mnt/onboard/Books" end
browser:showDownloads{ acquisitions = {} }
local filename_button
for _, row in ipairs(browser.download_dialog.buttons) do
    for _, button in ipairs(row) do
        if button.text == translate("Change filename") then filename_button = button end
    end
end
assert(filename_button, "OPDS filename form unavailable").callback()
UIManager:close(browser.download_dialog)
paintStack()
local form = UIManager._window_stack[#UIManager._window_stack - 1].widget
assertBounds(form.dialog_frame or form)
local action = form._input_widget.keyboard.layout[5][4]
assert(action.label == "Establecer nombre del archivo", "OPDS action is not localized")
assert(action[1].text.lines)
emit("11-long-action")
clearStack()
translate.changeLang("C")

mode(1264, 1680, false, false)
G_reader_settings:saveSetting("keyboard_key_bold", true)
G_reader_settings:saveSetting("keyboard_key_font_size", 30)
local gray_search = home(true)
gray_search.input.keyboard.layout[5][2]:onTapSelect(true)
paintStack()
assert(gray_search.input.keyboard.symbolmode)
emit("12-large-gray")
clearStack()
Search.dispose(gray_search)

step("Keyboard views passed")
end, debug.traceback)
if not ok then print("KOBO_ERROR " .. tostring(err)); os.exit(1) end
