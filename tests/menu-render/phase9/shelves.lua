-- Shared by phase9/h.lua and phase9/i.lua, staged with the patches as /patches/shelves.lua: the real shelf list,
-- status bar, Home sheets, cover grid and book sheet on invented books. No device, no server.
--   local S = dofile("/patches/shelves.lua")
--   S.each(function(prefix) … end)  upright and landscape, in Light mode and Night mode
--   S.only = "pattern"              draws only the scenes whose names match, for a quick look
--   S.scene(name)                   draws the open windows into one picture and closes them
--   S.manager, S.books, S.home      the stand-in Home, its files by title, Storyteller's part of it
--   S.reader(title)                 a reader with this book open, with the same lists
--   S.tap(id), S.hold(id)           on a control of the list or an item by its name; S.row(label) in a sheet
io.stdout:setvbuf("line")
local S = {}
function S.step(msg) print("KOBO_STEP " .. msg) end
require("setupkoenv")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
local BB = require("ffi/blitbuffer")
local W, H = 1264, 1680
local noop = function() end
local fakeDevice = { display_dpi = 300, model = "Kobo_monza", home_dir = "/mnt/onboard/Books" }
local screen = require("ffi/framebuffer_dummy"):new{ device = fakeDevice, debug = noop }
screen.isColorEnabled = function() return true end
screen.isColorScreen = function() return true end
screen.getWidth = function() return W end
screen.getHeight = function() return H end
fakeDevice.screen = screen
local power = setmetatable({ getCapacity = function() return 72 end, getBatterySymbol = function() return "" end,
    fl_intensity = 40, fl_warmth = 60, fl_min = 0, fl_max = 100, isFrontlightOn = function() return true end,
    frontlightIntensity = function() return 40 end }, { __index = function() return function() return false end end })
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, hasFrontlight = true, isKobo = true,
    hasGSensor = true, hasWifiToggle = true }
setmetatable(fakeDevice, { __index = function(_, k)
    if k == "input" then return { group = { Back = {}, PgFwd = {}, PgBack = {}, Cursor = {}, Any = {} },
        fake_event_args = {}, inhibitInputUntil = noop } end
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
for _, key in ipairs({ "scfont", "hpkfont", "infont", "smallinfont" }) do -- the image has only Noto
    require("ui/font").fontmap[key] = "NotoSans-Regular.ttf"
end
local UIManager = require("ui/uimanager")
local waiting = {}
UIManager.nextTick = function(_, run, ...)
    local args = { ... }
    waiting[#waiting + 1] = function() run(unpack(args)) end
end
UIManager.tickAfterNext = UIManager.nextTick
UIManager.scheduleIn, UIManager.unschedule, UIManager.forceRePaint, UIManager.waitForVSync = noop, noop, noop, noop
UIManager.setDirty = noop
UIManager.event_handlers = UIManager.event_handlers or {}
local function tick()
    for _ = 1, 20 do
        local now = waiting
        if #now == 0 then return end
        waiting = {}
        for _, run in ipairs(now) do run() end
    end
end
S.tick = tick
local NetworkMgr = require("ui/network/manager")
NetworkMgr.isWifiOn = function() return true end
NetworkMgr.isConnected = function() return true end

-- ── Invented books ──────────────────────────────────────────────────────
local LIB = "/mnt/onboard/Books"
lfs.mkdir("/mnt/onboard"); lfs.mkdir(LIB); lfs.mkdir(LIB .. "/Sea stories"); lfs.mkdir(LIB .. "/Essays")
S.library = LIB
S.long_series = "The Voyages of the Northern Coast and Its Harbors, Told in the Order of the Long Tides"
local BOOKS = { -- title, author, paper, ink, series
    { "The Salt Orchard", "Mara Quell", 0x2F4858, 0xF3E9D2, "Low Tide" },
    { "Harbour of Glass", "Ines Varro", 0xD9A441, 0x2B2118 },
    { "A Quiet Cartography", "Theo Lindqvist", 0xE9E3D3, 0x3B3024 },
    { "Nightjar Season", "Mara Quell", 0x1D2A44, 0xE7C46A, "Low Tide" },
    { "The Lamplighter’s Atlas", "Orla Penhaligon", 0x7A2E2E, 0xF6E7CB },
    { "Low Water", "Ines Varro", 0x6FA3A9, 0x14252A },
    { "Letters from the Tidal Observatory, with a Preface on Fog and Other Weather", "Theo Lindqvist", 0xC8D3C0, 0x26352A },
    { "Copper Winter", "Sana Okafor", 0xB5653A, 0xFFF1DE },
    { "The Ninth Ferry", "Sana Okafor", 0x394B2F, 0xE9E1C6 },
    { "Paper Lanterns", "Yun Castellane", 0xF1D9CF, 0x7B2D26 },
    { "Still Life with Rain", "Yun Castellane", 0x545B66, 0xF2F2EE },
    { "Field Notes on Moss", "Orla Penhaligon", 0x4F7A52, 0xF4F1DF },
    { "The Borrowed Coast", "Mara Quell", 0x8C6E9C, 0xFBF4E6, "Low Tide" },
    { "Winter Ferries", "Sana Okafor", 0x203A3A, 0xD8E6DF },
    { "Small Hours", "Ines Varro", 0xEDE7DC, 0x1F1F1F, S.long_series },
    { "A Map of Echoes", "Theo Lindqvist", 0xA23B47, 0xFCEBD9 },
}
S.books, S.titles = {}, {}
local byfile, art = {}, {}
for i, book in ipairs(BOOKS) do
    local file = ("%s/%s.epub"):format(LIB, book[1])
    local f = assert(io.open(file, "w")); f:write(("fixture "):rep(20000)); f:close()
    S.books[book[1]], S.titles[i], byfile[file] = file, book[1], book
end
local function rgb(hex) return BB.ColorRGB32(math.floor(hex / 65536) % 256, math.floor(hex / 256) % 256, hex % 256, 255) end
local function cover(book)
    local Font, TextBox = require("ui/font"), require("ui/widget/textboxwidget")
    local w, h = 480, 720
    local bb = BB.new(w, h, BB.TYPE_BBRGB32)
    bb:paintRectRGB32(0, 0, w, h, rgb(book[3]))
    bb:paintRectRGB32(36, 96, w - 72, 5, rgb(book[4]))
    bb:paintRectRGB32(36, 610, w - 72, 5, rgb(book[4]))
    local size = 24 / (screen:scaleBySize(100) / 100) * 2.1
    for _, line in ipairs({ { book[1], "NotoSerif-Bold.ttf", size, 130, 460 }, { book[2], "cfont", size * 0.55, 636, 70 } }) do
        local box = TextBox:new{ text = line[1], face = Font:getFace(line[2], math.floor(line[3])), width = w - 72,
            fgcolor = rgb(book[4]), bgcolor = rgb(book[3]), alignment = "center", height = line[5], height_adjust = true,
            height_overflow_show_ellipsis = true }
        box:paintTo(bb, 36, line[4])
        box:free()
    end
    return bb
end

-- ── Fern, as at startup ─────────────────────────────────────────────────
package.path = "/patches/plugins/coverbrowser.koplugin/?.lua;" .. package.path
G_reader_settings:saveSetting("home_dir", LIB)
for key, value in pairs({ library_show_shelves = true, library_shelf_style = "shelf-wood", library_hardcover = true,
        library_grid_radius = 4, library_grid_gap = 8 }) do G_reader_settings:saveSetting(key, value) end
package.loaded.bookinfomanager = {
    getBookInfo = function(_, path)
        local book = byfile[path]
        if not book then return nil end
        art[path] = art[path] or cover(book)
        return { cover_fetched = true, has_cover = true, cover_bb = art[path], cover_w = 480, cover_h = 720, title = book[1] }
    end,
    getCachedCoverSize = function(w, h, max_w, max_h)
        local s = math.min(max_w / w, max_h / h)
        return math.floor(w * s + 0.5), math.floor(h * s + 0.5), s
    end,
    isCachedCoverInvalid = function() return false end, getSetting = noop, saveSetting = noop,
    isExtractingInBackground = function() return false end, extractInBackground = function() return false end,
}
dofile("/patches/KoboThemeLoad.lua")
local Theme = package.loaded.kobo_theme
Theme.set("palette", "oak")
local FileChooser = require("ui/widget/filechooser")
FileChooser.nb_cols_portrait, FileChooser.nb_rows_portrait = 4, 3
FileChooser.nb_cols_landscape, FileChooser.nb_rows_landscape = 5, 2
local userpatch = require("userpatch")
local hooks = {}
userpatch.registerPatchPluginFunc = function(name, run) if name == "coverbrowser" then hooks[#hooks + 1] = run end end
for _, name in ipairs({ "2-clean-library-grid", "2-fern-collections", "2-fern-home-progress", "2-fern-library-browser",
        "2-fern-library-folder", "2-fern-recents", "2-kobo-home-sheets", "2-material-library-icons" }) do
    dofile("/patches/" .. name .. ".lua")
end
local plugin = { name = "coverbrowser", addToMainMenu = noop }
for _, run in ipairs(hooks) do run(plugin) end
FileChooser._recalculateDimen = require("mosaicmenu")._recalculateDimen -- the plugin does this for a cover grid
local lists = assert(package.loaded.fern_shelf_list, "the shelf list loads")
S.lists = lists

local Collection = require("apps/filemanager/filemanagercollection")
local History = require("apps/filemanager/filemanagerhistory")
local ReadCollection, ReadHistory = require("readcollection"), require("readhistory")
local BookList = require("ui/widget/booklist")
S.collections, S.history = ReadCollection, ReadHistory
local class = assert(loadfile("/patches/storyteller-home/StorytellerHome.lua"))("/patches/storyteller-home")
local home = setmetatable({ state = { books = {}, downloads = {}, dir = "/tmp/" }, badges = {},
    coverFor = function(_, book)
        for file, known in pairs(byfile) do
            if known[1] == book.title then
                local path = "/tmp/cover-" .. book.uuid .. ".png"
                if lfs.attributes(path, "mode") ~= "file" then
                    art[file] = art[file] or cover(known)
                    art[file]:writePNG(path)
                end
                return path
            end
        end
    end,
    downloadBadge = function(_, uuid) return S.badges and S.badges[uuid] end,
    recordBadge = noop, resolveBook = function(self, uuid)
        for _, book in ipairs(self.state.books) do if book.uuid == uuid then return book, self:coverFor(book) end end
    end }, { __index = class })
S.home = home
local function button(text) return function() return { text = text, callback = noop } end end
local manager = { menu = { registerToMainMenu = noop }, registerTouchZones = noop,
    bookinfo = {
        getDocProps = function(_, file)
            local book = byfile[file]
            local title = file:match("([^/]+)%.%w+$")
            return { title = book and title, authors = book and book[2], series = book and book[5], display_title = title }
        end,
        genShowButton = button("Book information"), genBookInformationButton = button("Book information"),
        genBookCoverButton = button("Book cover"), genBookDescriptionButton = button("Book description"),
    },
    file_dialog_added_buttons = {}, folder_shortcuts = { title = "Folder shortcuts", hasFolderShortcut = noop },
    onToggleSelectMode = noop, handleEvent = noop,
    file_chooser = { _storyteller_home = home, item_table = {}, refreshPath = noop, updateItems = noop, path = LIB } }
manager.file_chooser.ui = manager
manager.collections = Collection:new{ ui = manager }
manager.history = History:new{ ui = manager }
S.manager = manager

local reader
function S.reader(title)
    reader = { document = { file = S.books[title] }, menu = manager.menu, bookinfo = manager.bookinfo, handleEvent = noop,
        doc_settings = require("docsettings"):open(S.books[title]), view = { onSetRotationMode = noop } }
    reader.collections, reader.history = Collection:new{ ui = reader }, History:new{ ui = reader }
    require("apps/reader/readerui").instance = reader
    return reader
end
function S.status(title, status, percent)
    BookList.book_info_cache[S.books[title]] = { been_opened = status ~= nil, status = status or "new", percent_finished = percent }
end
for _, title in ipairs(S.titles) do S.status(title) end
S.status("The Salt Orchard", "reading", 0.42)
S.status("Harbour of Glass", "complete", 1)
S.status("Nightjar Season", "reading", 0.07)
S.status("Low Water", "abandoned", 0.63)
S.status("Paper Lanterns", "complete", 1)

-- ── Drawing ─────────────────────────────────────────────────────────────
local b64chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function b64(data)
    local out = {}
    for i = 1, #data, 3 do
        local a, b, c = data:byte(i, i + 2)
        local n, s = a * 65536 + (b or 0) * 256 + (c or 0), ""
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
    S.step("rendered " .. name)
end
local prefix
function S.win()
    for _, ui in ipairs({ manager, reader }) do
        local win = ui.collections.booklist_menu or ui.history.booklist_menu
        if win then return win end
    end
end
function S.sheet() return S.win() and S.win().sheet end
local function windows()
    local found = {}
    for _, entry in ipairs(UIManager._window_stack) do found[#found + 1] = entry.widget end
    return found
end
S.windows = windows
function S.draw(name)
    tick()
    screen.bb:fill(BB.COLOR_WHITE)
    for _, widget in ipairs(windows()) do
        local entry
        for _, one in ipairs(UIManager._window_stack) do if one.widget == widget then entry = one end end
        widget:paintTo(screen.bb, entry.x or 0, entry.y or 0)
    end
    screen.bb:setInverse(0)
    emit(prefix .. name)
    screen.bb:setInverse(screen.night_mode and 1 or 0)
end
function S.close()
    for i = #windows(), 1, -1 do
        local widget = windows()[i]
        if widget and widget.view and widget.leave then widget:leave() elseif widget then UIManager:close(widget) end
    end
    package.loaded.kobo_undo = nil
    tick()
end
function S.scene(name, prepare, only)
    if S.only and not (prefix .. name):find(S.only) then return end
    local ok, problem = xpcall(function()
        prepare()
        S.draw(name)
    end, debug.traceback)
    if not ok then print("KOBO_BAD " .. prefix .. name .. " " .. tostring(problem):gsub("\n", " / ")) end
    local closed, why = pcall(S.close)
    if not closed then print("KOBO_BAD close " .. name .. " " .. tostring(why)); UIManager._window_stack = {} end
end
local function place(id)
    local win = S.win()
    local at = win:control(id)
    if not at then
        local first, last = win:pageItems()
        for index = first, last do if win.view.items[index].text == id then at = win:cell(index - first + 1) end end
    end
    return assert(at, id .. " is not on the screen")
end
local function touch(ges, id)
    local at = place(id)
    local pos = Geom:new{ x = at.x + math.floor(at.w / 2), y = at.y + math.floor(at.h / 2), w = 0, h = 0 }
    S.win()[ges](S.win(), nil, { ges = ges, pos = pos, time = 0 })
    tick()
end
function S.tap(id) touch("onTap", id) end
function S.hold(id) touch("onHold", id) end
function S.type(text)
    local finder = S.win().view.finder
    finder.row.input:setText(text)
    S.win():setQuery(finder, text)
    tick()
end
function S.row(label)
    local top = windows()[#windows()]
    local function look(widget)
        if type(widget) ~= "table" then return end
        if widget.row and (widget.row.label or widget.row.text or widget.row.id) == label then return widget end
        if widget.id == label and widget.onActivate then return widget end -- Home's book sheet
        for _, child in ipairs(widget) do
            local found = look(child)
            if found then return found end
        end
    end
    local row = assert(look(top.body), "no row " .. label)
    row:onActivate()
    tick()
end
function S.each(run)
    for _, land in ipairs({ false, true }) do
        W, H = land and 1680 or 1264, land and 1264 or 1680
        if screen.bb then screen.bb:free() end
        screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
        for _, night in ipairs({ false, true }) do
            screen.night_mode = night
            screen.bb:setInverse(night and 1 or 0)
            Theme.invalidate()
            prefix = (land and "land-" or "up-") .. (night and "night-" or "light-")
            run(prefix, land, night)
        end
    end
end
function S.run(run)
    local ok, err = xpcall(run, debug.traceback)
    print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err):gsub("\n", " / ")))
end
return S
