-- Render scene: Home contextual sheets (2-kobo-home-sheets.lua, StorytellerBookActions,
-- kobo-bottom-panel More/Sort). Run with KOBO_RENDER_SCRIPT=scene-home-sheets.lua.
-- Set KOBO_RENDER_ICONS to the absolute path to the repository's icons directory.
-- Every handler is a stub: no real file, account, sync or download operation runs.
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
local power = { getCapacity = function() return 100 end, isCharging = function() return false end,
    isCharged = function() return true end, getBatterySymbol = function() return "" end }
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
local ImageWidget = require("ui/widget/imagewidget")
local TextWidget = require("ui/widget/textwidget")
step("uimanager")

-- Keep the stock FileManager out of the scene: the sheets install no hook here.
package.loaded["apps/filemanager/filemanager"] = {}
package.loaded["apps/filemanager/filemanagerbookinfo"] = {
    getDocProps = function() return { title = "Tides of Verdance", authors = "E. L. Fernsby" } end,
    extendProps = function(props) return props or {} end,
    getCoverImage = function() end,
}
local Sheets = dofile("/patches/2-kobo-home-sheets.lua")
step("sheets module")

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
    screen.bb:writePNG(path)
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    os.remove(path)
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
end

-- Capture what the sheets show; the scene paints it over a Home underlay.
local last_shown
local show, close = UIManager.show, UIManager.close
function UIManager:show(widget, ...)
    last_shown = widget
    return show(self, widget, ...)
end

local shelf = ImageWidget:new{ file = "/shelf.jpg", width = W, height = H, scale_factor = 0 }
-- The Home status bar ends at 130 px and the footer is 110 px tall in this underlay.
local status_bar = { dimen = Geom:new{ x = 0, y = 0, w = W, h = 130 } }
local function underlay(selecting)
    -- At night Home shows no art, only the paper (2-clean-library-grid.lua).
    if screen.night_mode then screen.bb:fill(BB.COLOR_WHITE) else shelf:paintTo(screen.bb, 0, 0) end
    screen.bb:paintRect(0, 0, W, 129, BB.COLOR_WHITE)
    screen.bb:paintRect(0, 128, W, 2, BB.COLOR_DARK_GRAY)
    local s = TextWidget:new{ text = "100%     Wi-Fi     BT        9:41                 ☀  🔒  🔍",
        face = Font:getFace("cfont", 18) }
    s:paintTo(screen.bb, 40, 45)
    screen.bb:paintRect(0, H - 110, W, 110, BB.COLOR_WHITE)
    screen.bb:paintRect(0, H - 110, W, 2, BB.COLOR_GRAY)
    local foot = TextWidget:new{ text = selecting and "Cancel                         2 selected                        ✓ Actions"
        or "↑  ⋯                                    1 / 1                                  ⇅  ☁  ⟳",
        face = Font:getFace("cfont", 17), bold = selecting }
    foot:paintTo(screen.bb, 40, H - 72)
end
local function render(name, sheet, selecting)
    underlay(selecting)
    sheet:paintTo(screen.bb, 0, 0)
    emit(name)
    step("rendered " .. name)
end
local function control(sheet, id)
    for _, row in ipairs(sheet.layout) do
        for _, item in ipairs(row) do if item.id == id then return item end end
    end
    error("no control " .. tostring(id))
end
local function activate(sheet, id) control(sheet, id):onActivate() end
local function done(sheet) if sheet and sheet.visible then close(UIManager, sheet) end end

local noop = function() end
local function spec(text, enabled, extra)
    local s = { text = text, enabled = enabled, callback = noop }
    for k, v in pairs(extra or {}) do s[k] = v end
    return s
end

-- ── Book hold: local and cloud ─────────────────────────────────────────
local Actions = assert(loadfile("/patches/storyteller-home/StorytellerBookActions.lua"))("/patches/storyteller-home")
local manager = {
    collections = {
        genAddToCollectionButton = function() return spec("Collections…", true) end,
        genExportHighlightsButton = function() return spec("Export highlights", true) end,
        genBookmarkBrowserButton = function() return spec("Bookmarks", true) end,
    },
    file_dialog_added_buttons = { function() return { spec("Ignore cover", true), spec("Ignore metadata", true),
        spec("Refresh cached book information", true) } end },
    folder_shortcuts = { title = "Folder shortcuts" },
    onToggleSelectMode = noop,
}
local chooser = { ui = manager, item_table = {}, updateItems = noop, refreshPath = noop,
    _kobo_bottom_panel = { height = 110 }, custom_title_bar = status_bar }
manager.file_chooser = chooser
local strife = { title = "Tides of Verdance", author = "E. L. Fernsby", uuid = "strife" }
local ruin = { title = "Tides of Ember", author = "E. L. Fernsby", uuid = "ruin" }
local job, failure
local controller = { state = {}, visible = function() return true end, hideSearchKeyboard = noop,
    coverFor = function() return "/cover.jpg" end,
    resolveBook = function(_, uuid)
        if uuid == "strife" then return strife, "/cover.jpg" end
        return ruin, nil, job, failure
    end,
    startDownload = noop, cancelDownload = noop,
}
local local_entry = { is_file = true, path = "/cover.jpg", text = "Tides of Verdance",
    storyteller_book = strife, storyteller_uuid = "strife", storyteller_local = true }
Actions.open(chooser, local_entry, controller)
local sheet = controller.book_popup
render("home-book", sheet)
activate(sheet, "More actions")
render("home-book-more", sheet)
activate(sheet, "Files & folders")
render("home-book-files", sheet)
sheet.back()
activate(sheet, "Cover & metadata")
render("home-book-cover", sheet)
sheet.back(); sheet.back()
activate(sheet, "Book details")
render("home-book-details", sheet)
done(sheet)

local cloud_entry = { is_file = true, storyteller_book = ruin, storyteller_uuid = "ruin", text = "Tides of Ember" }
Actions.open(chooser, cloud_entry, controller)
sheet = controller.book_popup
render("home-cloud", sheet)
job = { progress_label = "36%" }
sheet:refresh()
render("home-cloud-transfer", sheet)
job, failure = nil, "Couldn’t reach the server."
sheet:refresh()
render("home-cloud-failed", sheet)
-- A book waiting in the download queue: two books ahead, then already next.
controller.ahead, controller.is_next = 2, false
controller.queuePlace = function(self) return self.ahead, self.is_next end
controller.downloadNext, controller.removeFromQueue = noop, noop
job, failure = { waiting = true }, nil
sheet:refresh()
render("home-cloud-waiting", sheet)
controller.ahead, controller.is_next = 0, true
sheet:refresh()
render("home-cloud-waiting-next", sheet)
done(sheet)

-- ── Selection footer Actions ───────────────────────────────────────────
local function selection(count)
    local on = count > 0
    return "title", {
        { spec("Delete", on), spec("Move", on), spec("Copy", on) }, {},
        { spec("Reading", on), spec("On hold", on), spec("Finished", on) }, {},
        { spec("Reset", on), spec("Collections…", on) },
        { spec("Export highlights", on), spec("Bookmarks", on) }, {},
        { spec("Refresh cached book information", on) },
        { spec("Deselect all", on), spec("Select all files in folder", true) },
        { spec("Exit select mode", true), spec("Show selected files list", on) }, {},
        { spec("New folder", true), spec("Folder shortcuts", true) },
    }
end
manager.selected_files = { a = true, b = true }
function manager.getPlusDialogButtons() return selection(2) end
Sheets.showPlus(manager)
sheet = manager.plus_dialog
render("home-selection", sheet, true)
activate(sheet, "Reading status")
render("home-selection-status", sheet, true)
sheet.back()
activate(sheet, "Selection & file options")
render("home-selection-options", sheet, true)
activate(sheet, "Files & folders")
render("home-selection-files", sheet, true)
done(sheet)
manager.selected_files = {}
function manager.getPlusDialogButtons() return selection(0) end
Sheets.showPlus(manager)
render("home-selection-zero", manager.plus_dialog, true)
done(manager.plus_dialog)
manager.selected_files = nil

-- ── Footer Sort, More and Folder actions ───────────────────────────────
local home = { sort_modes = {
    { "last_read", "Last read" }, { "title_asc", "Title A–Z" }, { "title_desc", "Title Z–A" },
    { "author", "Author A–Z" }, { "series", "Series order" }, { "recently_added", "Recently added" },
}, sortMode = function() return "last_read" end, setSortMode = noop,
    serverBooksVisible = function() return true end, toggleServerBooks = noop,
    catalogStatus = function() return "ready" end, refresh = noop }
sheet = Sheets.showSort(home)
render("home-sort", sheet)
done(sheet)

local Panel = assert(loadfile("/patches/kobo-bottom-panel.lua"))()
local Widget = require("ui/widget/widget")
local callbacks = {}
local content = {}
local panel_chooser = { [1] = { [1] = content }, ui = manager, _storyteller_home = home, page = 1, page_num = 1,
    inner_dimen = Geom:new{ x = 0, y = 0, w = W, h = H }, custom_title_bar = status_bar }
manager.file_chooser = panel_chooser
Panel.attach(panel_chooser, { at_home = true, height = 110, width = W,
    status_popups = { advancedScreen = noop, networkSettings = noop, open = noop },
    icon = function(name) return "lucide-fine/" .. name end,
    button = function(name, cb, width)
        callbacks[name] = cb
        return Widget:new{ dimen = Geom:new{ w = width, h = 110 }, width = width, padding_left = 0, padding_top = 0 }
    end })
panel_chooser._kobo_bottom_panel = content[#content]
callbacks.more()
sheet = last_shown
render("home-more", sheet)
function manager.getPlusDialogButtons()
    return "/mnt/onboard/Books", {
        { spec("Select files", true) }, { spec("New folder", true) }, { spec("Paste", false) },
        { spec("Set as HOME folder", true) }, { spec("Go to HOME folder", true) },
        { spec("Open random document", true, { hold_callback = noop }) },
        { spec("Folder shortcuts", true) }, { spec("Add to folder shortcuts", true) },
        {}, { spec("Extract and cache book information", true) },
    }
end
activate(sheet, "Folder actions")
sheet = manager.plus_dialog
render("home-folders", sheet)
done(sheet)

-- Landscape: the full native Folder actions list scrolls between the bars.
W, H = 1680, 1264
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
screen.getWidth = function() return W end
screen.getHeight = function() return H end
screen.getSize = function() return Geom:new{ w = W, h = H } end
shelf = ImageWidget:new{ file = "/shelf.jpg", width = W, height = H, scale_factor = 0 }
status_bar.dimen.w = W
function manager.getPlusDialogButtons()
    return "/mnt/onboard/Books", {
        { spec("Select files", true) }, { spec("New folder", true) }, { spec("Paste", false) },
        { spec("Import files here", true) }, { spec("Switch to SDCard", true) },
        { spec("Set as HOME folder", true) }, { spec("Go to HOME folder", true) },
        { spec("Open random document", true, { hold_callback = noop }) },
        { spec("Folder shortcuts", true) }, { spec("Remove from folder shortcuts", true) },
        {}, { spec("Extract and cache book information", true) },
        { spec("Registered plugin action", true) },
    }
end
Sheets.showPlus(manager, { back = noop })
sheet = manager.plus_dialog
render("home-folders-landscape", sheet)
local b = sheet:bounds()
print(string.format("KOBO_STEP landscape bounds y=%d h=%d bottom=%d scroll=%s", b.y, b.h, b.y + b.h,
    tostring(sheet.scroll ~= nil)))
assert(b.y >= 130 and b.y + b.h <= H - 110, "Folder actions stays between the status bar and the footer")
local scroll = assert(sheet.scroll, "the landscape list scrolls")
local last_offset = scroll[1]:getSize().h - scroll.dimen.h
assert(last_offset > 0 and scroll:getScrolledOffset().y == 0, "the list starts at the top")
scroll:_scrollBy(0, 100000)
assert(scroll:getScrolledOffset().y == last_offset, "the last row can be reached")
render("home-folders-landscape-end", sheet)
done(sheet)
Actions.open(chooser, local_entry, controller)
render("home-book-landscape", controller.book_popup)
done(controller.book_popup)
W, H = 1264, 1680
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
shelf = ImageWidget:new{ file = "/shelf.jpg", width = W, height = H, scale_factor = 0 }
status_bar.dimen.w = W

KOBO_COLOR = false
Actions.open(chooser, local_entry, controller)
render("home-book-gray", controller.book_popup)
done(controller.book_popup)
KOBO_COLOR = true

-- Long, hold-only and unnamed plugin buttons in Folder actions.
manager.file_chooser = chooser
function manager.getPlusDialogButtons()
    return "/mnt/onboard/Books", {
        { spec("New folder", true) },
        { spec("A plugin action with an extremely long label that keeps going well past the width of one row "
            .. "and then past two rows of the sheet", true) },
        { { text = "Hold-only plugin action", hold_callback = noop } },
        { { callback = noop } },
        { spec("Paste", false) },
    }
end
Sheets.showPlus(manager)
render("home-folders-plugins", manager.plus_dialog)
done(manager.plus_dialog)

-- Night mode: the framebuffer inverts what the sheets paint, as it does for the panel.
-- Paint inverted, then save with the inverse flag cleared, as the panel and
-- speed dial scenes do: saving with the flag still set reads the pixels back
-- through the inversion, which gave a day picture.
local function night(name, sheet)
    screen.night_mode = true
    sheet:rebuild()
    screen.bb:setInverse(1)
    underlay()
    sheet:paintTo(screen.bb, 0, 0)
    screen.bb:setInverse(0)
    emit(name)
    step("rendered " .. name)
    screen.night_mode = false
end
Actions.open(chooser, local_entry, controller)
night("home-book-night", controller.book_popup)
done(controller.book_popup)
sheet = Sheets.showSort(home)
night("home-sort-night", sheet)
done(sheet)
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
