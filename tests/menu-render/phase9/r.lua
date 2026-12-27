-- KOBO_RENDER_SCRIPT=phase9/r.lua. Book status, the end of a book, Book information, Reading statistics,
-- Calendar view and their questions, with KOReader's own statistics plugin and an invented reading history.
-- KOBO_RENDER_ICONS brings the plugin's folder (/icons/statistics.koplugin); see tests/render/phase9-r.sh.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = pcall(function()
require("setupkoenv")
step("env")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
G_reader_settings:saveSetting("twelve_hour_clock", true)
G_reader_settings:saveSetting("lastfile", "/mnt/The Quiet Sea.epub")
G_reader_settings:saveSetting("document_metadata_arc_folder", "/mnt/arc")
-- One fixed day, so the pictures never depend on when they are made.
local NOW = 1797271200 -- Monday, December 14, 2026, 18:00
local real_time, real_date = os.time, os.date
os.time = function(t) if t then return real_time(t) end return NOW end
os.date = function(f, t) return real_date(f or "%c", t or NOW) end
KOBO_COLOR = true
local BB = require("ffi/blitbuffer")
local W, H = 1264, 1680
local fakeDevice = { display_dpi = 300, model = "Kobo_monza", home_dir = "/mnt" }
local screen = require("ffi/framebuffer_dummy"):new{ device = fakeDevice, debug = function() end }
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
screen.bb:fill(BB.COLOR_WHITE)
screen.isColorEnabled = function() return KOBO_COLOR end
fakeDevice.screen = screen
local power = { getCapacity = function() return 72 end, isCharging = function() return false end,
    isCharged = function() return false end, getBatterySymbol = function() return "" end }
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, hasFrontlight = true,
    canUseWAL = true, hasClipboard = true, isKobo = true, hasGSensor = true }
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
-- The harness has the Noto fonts only.
for _i, key in ipairs({ "scfont", "hpkfont", "infont", "smallinfont" }) do require("ui/font").fontmap[key] = "NotoSans-Regular.ttf" end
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
package.loaded.kobo_theme = Theme
dofile("/patches/KoboPopup.lua")
local plugins = dofile("/icons/stock-plugin.lua")()
local Info = dofile("/patches/2-fern-book-info.lua")
assert(Info, "book information did not load")
local Statistics = package.loaded.fern_statistics
step("patch")

-- The plugin with its own database, filled below.
require("libs/libkoreader-lfs").mkdir("./settings")
local Plugin = plugins.load("statistics", "/icons")

local cover_on, long, spanish = true, false, false
local settings_data = { summary = { status = "reading", modified = "2026-12-14" }, doc_path = "/mnt/The Quiet Sea.epub", doc_pages = 50, annotations = {} }
local doc_settings = { data = settings_data, readSetting = function(_, k, d) if settings_data[k] == nil then settings_data[k] = d end return settings_data[k] end,
    saveSetting = function(_, k, v) settings_data[k] = v end, has = function(_, k) return settings_data[k] ~= nil end, flush = function() end,
    isTrue = function(_, k) return settings_data[k] == true end }
local document = { file = "/mnt/The Quiet Sea.epub", getPageCount = function() return 50 end, hasHiddenFlows = function() return false end,
    getProps = function() return {} end, getCoverPageImage = function() if cover_on then return RenderImage:renderImageFile("/cover.jpg", false) end end }
local f = io.open(document.file, "w"); f:write(("x"):rep(368900)); f:close()
require("libs/libkoreader-lfs").touch(document.file, NOW - 3 * 86400, NOW - 3 * 86400)
local props = { title = "The Quiet Sea", display_title = "The Quiet Sea", authors = "Mara Hallow", series = "The Harbor Cycle", series_index = 1, language = "en",
    description = "Behind the last row of houses the road climbed through heather and loose stone. From the top a person could see the whole bay, folded like a letter.", pages = 50 }
local ui = { document = document, doc_props = props, doc_settings = doc_settings, menu = { registerToMainMenu = function() end }, getCurrentPage = function() return 18 end,
    view = { footer = {}, getCurrentPageLineWordCounts = function() return 28, 301 end }, handleEvent = function() end }
local BookInfo = require("apps/filemanager/filemanagerbookinfo")
ui.bookinfo = BookInfo:new{ ui = ui, document = document }
local plugin = plugins.new(Plugin, ui)
assert(Plugin._fern_query, "the statistics plugin changed")
ui.statistics = plugin
local SQ3 = require("lua-ljsqlite3/init")
local conn = SQ3.open("./settings/statistics.sqlite3")
local function read(id, day, hour, minute, minutes)
    local start = real_time{ year = 2026, month = 12, day = day, hour = hour, min = minute }
    for m = 0, minutes - 1 do
        conn:exec(("INSERT INTO page_stat_data VALUES (%d, %d, %d, 60, 50);"):format(id, (day * 7 + hour + m) % 18 + 1, start + m * 60))
    end
end
for i, title in ipairs({ "The Quiet Sea", "Letters to the Harbor", "Nine Quiet Kettles", "Un título muy largo sobre la historia de los faros y de quienes los cuidaron" }) do
    conn:exec(("INSERT INTO book (id, title, authors, notes, last_open, highlights, pages, series, language, md5, total_read_time, total_read_pages) VALUES (%d, '%s', 'Mara Hallow', 2, %d, 5, 50, 'N/A', 'en', 'm%d', 0, 0);")
        :format(i, title, NOW - i * 86400, i))
end
local minutes = { 0, 18, 0, 30, 88, 74, 42, 18, 64, 55 }
for day, n in ipairs(minutes) do if n > 0 then read(day % 3 + 2, day, 20, 5, n) end end
conn:exec(("INSERT INTO page_stat_data VALUES (2, 1, %d, 60, 50);"):format(real_time{ year = 2026, month = 10, day = 4, hour = 9 }))
read(1, 11, 8, 0, 31); read(1, 12, 23, 40, 55); read(1, 13, 21, 10, 26); read(1, 14, 8, 10, 10); read(1, 14, 15, 2, 16)
conn:close()
plugin.id_curr_book, plugin.is_doc, plugin.is_doc_not_frozen = 1, true, true
plugin.avg_time, plugin.start_current_period, plugin.curr_page = 460, NOW - 3 * 3600, 18
plugin.insertDB = function() end
step("database")

-- The windows on UIManager's own stack, drawn from the bottom up.
UIManager.setDirty = function() end
local Text = require("ui/widget/textboxwidget")
local Font = require("ui/font")
local function clear()
    while #UIManager._window_stack > 0 do UIManager:close(UIManager._window_stack[#UIManager._window_stack].widget) end
end
local prefix
local function scene(name)
    jit.flush() -- so many windows fill the compiler's memory, and then a pixel loop takes a minute
    screen.bb:fill(BB.COLOR_WHITE)
    local text = Text:new{ text = ("The harbor woke slowly. A single lamp burned at the end of the pier, and the water moved under it like cloth. "):rep(14),
        face = Font:getFace("NotoSerif-Regular.ttf", 17), width = W - 120 }
    text:paintTo(screen.bb, 60, 110)
    text:free()
    assert(#UIManager._window_stack > 0, name .. " shows nothing")
    for _, window in ipairs(UIManager._window_stack) do
        window.widget:paintTo(screen.bb, window.x, window.y)
        local d = window.widget.dimen
        assert(d and d.x >= 0 and d.y >= 0 and d.x + d.w <= W and d.y + d.h <= H, name .. " leaves the screen")
    end
    screen.bb:setInverse(0)
    emit(prefix .. name)
    screen.bb:setInverse(screen.night_mode and 1 or 0)
end
local function top() return UIManager._window_stack[#UIManager._window_stack].widget end
local function tap(id, held)
    local c = top().canvas or top()
    while not c:control(id) and c:control("next") and c.page < c.pages do c:activate("next") end
    assert(c:control(id), "no control " .. id)
    c:activate(id, held)
end
local Status = require("apps/reader/modules/readerstatus")
local status = Status:new{ ui = ui, document = document }
local ConfirmBox, InfoMessage = require("ui/widget/confirmbox"), require("ui/widget/infomessage")
local _ = require("gettext")
local T = require("ffi/util").template

local Archive = require("ui/widget/bookmetadataarchive")
local archived = {}
Archive.getBookList = function() return archived end
local function kept(title, author, date, annotations)
    local data = { partial_md5_checksum = "0" .. #title, doc_path = "/mnt/" .. title .. ".epub", metadata_arc = { datetime = date, on_closing = true }, annotations = annotations or {} }
    return { text = author .. " • " .. title, mandatory = date, doc_settings = { readSetting = function(_, k) return data[k] end, flush = function() end } }
end
ui.collections = { genBookmarkBrowserButton = function(_self, _files, _close, off_) return { text = _("Bookmarks"), enabled = not off_, callback = function() end } end }

-- The same windows after the screen turned under them.
local function turned(name)
    local function turn()
        W, H = H, W
        screen.bb:free()
        screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
        screen.bb:setInverse(screen.night_mode and 1 or 0)
    end
    turn(); scene(name); clear(); turn()
end
local function all()
    local function done(name) scene(name); clear() end
    status:onShowBookStatus(); scene("status")
    tap("star4"); tap("tab3"); settings_data.summary.note = "I would read it again in winter."; top():refresh(); done("status-finished")
    settings_data.summary = { status = "reading", modified = "2026-12-14" }
    status:onEndOfBook(); scene("end")
    tap("primary"); scene("end-finished"); tap("more"); done("end-more")
    settings_data.summary = { status = "reading", modified = "2026-12-14" }
    status:onShowBookStatus(); turned("status-turned")
    status:onEndOfBook(); turned("end-turned")
    ui.bookinfo:onShowBookInfo(); scene("info")
    if top().canvas:control("next") then tap("next"); scene("info-file"); tap("prev") end
    tap("title"); scene("info-field"); clear()
    ui.bookinfo:onShowBookInfo(); tap("description"); done("info-description")
    cover_on = false
    ui.bookinfo:onShowBookInfo(); tap("cover"); done("info-no-cover")
    status:onShowBookStatus(); done("status-no-cover")
    cover_on = true
    plugin:onShowBookStats(); scene("statistics-book")
    if top().canvas:control("next") then tap("next"); scene("statistics-book-2") end
    tap("tab2"); scene("statistics-all"); tap("books"); done("statistics-books")
    plugin:onShowBookStats(); tap("tab2"); tap("periods"); scene("statistics-periods"); tap("row3"); done("statistics-by-month")
    -- A year with reading on every day.
    conn = SQ3.open("./settings/statistics.sqlite3")
    conn:exec("BEGIN;")
    for back = 14, 364 do conn:exec(("INSERT INTO page_stat_data VALUES (3, 3, %d, %d, 50);"):format(NOW - back * 86400 - 3600, 240 + back * 37 % 5000)) end
    conn:exec("COMMIT;"); conn:close()
    plugin:onShowBookStats(); tap("tab2"); tap("periods")
    local began = os.clock()
    tap("row6")
    local opened = os.clock()
    top().canvas:activate("next")
    step(("days %d: open %.3f s, turn %.3f s"):format(#top().kv_pairs, opened - began, os.clock() - opened))
    done("statistics-days")
    conn = SQ3.open("./settings/statistics.sqlite3")
    conn:exec("DELETE FROM page_stat_data WHERE id_book = 3 AND page = 3 AND total_pages = 50 AND start_time < " .. (NOW - 14 * 86400) .. ";"); conn:close()
    plugin:onShowBookStats(); tap("reset"); done("statistics-reset")
    plugin:onShowCalendarView(); scene("calendar"); tap("day12"); scene("day"); tap("book1", true); done("day-reset")
    -- Six books on one day.
    conn = SQ3.open("./settings/statistics.sqlite3")
    for i, title in ipairs({ "Tide Tables", "The Lamp Keeper" }) do
        conn:exec(("INSERT INTO book (id, title, authors, notes, last_open, highlights, pages, series, language, md5, total_read_time, total_read_pages) VALUES (%d, '%s', 'Ana Brisa', 0, %d, 0, 50, 'N/A', 'en', 'm%d', 0, 0);"):format(i + 4, title, NOW, i + 4))
    end
    for id = 1, 6 do read(id, 9, 7 + id, id * 7, 8 + id * 4) end
    conn:close()
    Statistics.day(plugin, "2026-12-09"); scene("day-six"); tap("show1"); done("day-hidden")
    conn = SQ3.open("./settings/statistics.sqlite3")
    conn:exec(("DELETE FROM page_stat_data WHERE start_time BETWEEN %d AND %d; DELETE FROM book WHERE id > 4;"):format(real_time{ year = 2026, month = 12, day = 9, hour = 7 }, real_time{ year = 2026, month = 12, day = 9, hour = 15 })); conn:close()
    plugin:onShowCalendarView(); tap("prev"); done("calendar-empty")
    local function ask(text, ok_text, cancel_text) UIManager:show(ConfirmBox:new{ text = text, ok_text = ok_text, cancel_text = cancel_text }) end
    ask(T(_("Would you like to open the last document: %1?"), "The Quiet Sea.epub"), _("OK")); done("ask-last")
    ask(_("Reset current document settings to their default values?\n\nReading position, highlights and bookmarks will be kept.\nThe document will be reloaded."), _("Reset")); done("ask-reset")
    ask(_("Save current document settings as default values?"), _("Save")); done("ask-new-books")
    ask(_("Are you sure that you want to delete cover and metadata cache?\n(This will also reset your display mode settings.)"), _("Purge")); done("ask-cache")
    UIManager:show(InfoMessage:new{ text = _("Book view settings, reading progress, highlights, bookmarks and notes (collectively known as metadata) are stored in a separate folder named <book-filename>.sdr (\".sdr\" meaning \"sidecar\").") .. "\n…" })
    done("help-metadata")
    ask(_[[This book was previously opened on this device.
Would you like to restore its metadata from the archive?
Discarded metadata will be removed from the archive.]], _("Restore"), _("Discard")); done("ask-restore")
    ask(T(_.ngettext("1 book with metadata not in your preferred location found.", "%1 books with metadata not in your preferred location found.", 12), 12)
        .. "\n" .. _("Move book metadata to your preferred location?"), _("Move")); done("ask-move")
    UIManager:show(InfoMessage:new{ text = T(_("%1 requires calculating partial file hashes of documents which may slow down file browser navigation. Any file modifications (such as embedding annotations into PDF files or downloading from calibre) may change the partial hash, thereby losing track of any highlights, bookmarks, and progress data. Embedding PDF annotations can be set at menu Typeset → Highlights → Write highlights into PDF."),
        require("docsettings").getSidecarStorage("hash")) }); done("hash-notice")
    UIManager:show(InfoMessage:new{ text = _("Could not open next file. Sort by date does not support this feature.") }); done("end-no-next")
    local DocSettings = require("docsettings")
    local find, open_file = DocSettings.findSidecarFilesInHashLocation, DocSettings.openSettingsFile
    local by_hash = { one = { doc_props = { title = "The Quiet Sea", authors = "Mara Hallow" }, doc_path = document.file },
        two = { doc_props = { title = "Un título muy largo sobre la historia de los faros y de quienes los cuidaron", authors = "Ana Brisa" }, doc_path = "/mnt/gone.epub" } }
    DocSettings.findSidecarFilesInHashLocation = function() return { { "one" }, { "two" } } end
    DocSettings.openSettingsFile = function(name) return { readSetting = function(_self, key) return by_hash[name][key] end } end
    BookInfo.showBooksWithHashBasedMetadata()
    DocSettings.findSidecarFilesInHashLocation, DocSettings.openSettingsFile = find, open_file
    done("hash-list")
    archived = {}
    Archive:showBookList(ui); done("archive-empty")
    archived = { kept("The Quiet Sea", "Mara Hallow", "2026-11-02", { {} }), kept("Letters to the Harbor", "Ana Brisa", "2026-12-01") }
    Archive:showBookList(ui); scene("archive"); tap("book1"); done("archive-book")
    plugin:onShowCalendarView(); tap("title"); done("calendar-go-to")
    status:onShowBookStatus(); tap("review"); done("status-review")
    -- August 2026 needs six rows; three books on every day.
    conn = SQ3.open("./settings/statistics.sqlite3")
    local august = real_time{ year = 2026, month = 8, day = 1, hour = 9 }
    for day = 0, 30 do
        for id = 1, 3 do conn:exec(("INSERT INTO page_stat_data VALUES (%d, 1, %d, %d, 50);"):format(id, august + day * 86400 + id * 7200, 600 + day * 180)) end
    end
    conn:close()
    plugin:onShowCalendarView(); for _n = 1, 4 do tap("prev") end; done("calendar-full")
    conn = SQ3.open("./settings/statistics.sqlite3")
    conn:exec(("DELETE FROM page_stat_data WHERE start_time < %d;"):format(august + 31 * 86400)); conn:close()
    local book, doc = plugin.id_curr_book, plugin.is_doc
    plugin.id_curr_book, plugin.is_doc = nil, false
    conn = SQ3.open("./settings/statistics.sqlite3")
    conn:exec("CREATE TABLE kept_data AS SELECT * FROM page_stat_data; DELETE FROM page_stat_data;"); conn:close()
    local shown, err = pcall(function() plugin:onShowCalendarView(); done("calendar-none") end)
    conn = SQ3.open("./settings/statistics.sqlite3")
    conn:exec("INSERT INTO page_stat_data SELECT * FROM kept_data; DROP TABLE kept_data;"); conn:close()
    plugin.id_curr_book, plugin.is_doc = book, doc
    assert(shown, err)
end
for _i, land in ipairs({ false, true }) do
    W, H = land and 1680 or 1264, land and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    for _j, night in ipairs({ false, true }) do
        screen.night_mode = night
        screen.bb:setInverse(night and 1 or 0)
        Theme.set("palette", "oak")
        Theme.invalidate()
        prefix = (land and "land-" or "up-") .. (night and "night-" or "light-")
        all()
        if not night then
            local was = { props.title, props.display_title, props.authors, props.description }
            props.title = "Historia abreviada de los faros del extremo sur y de quienes los cuidaron durante los inviernos más largos"
            props.display_title, props.authors = props.title, "Montserrat Villaescusa Etxeberria-Goicoechea\nMara Hallow"
            props.description = ("Detrás de la última hilera de casas el camino subía entre brezos y piedra suelta. "):rep(70)
            prefix = prefix .. "long-"
            status:onShowBookStatus(); scene("status"); clear()
            status:onEndOfBook(); scene("end"); clear()
            Archive.getBookList = function() return { kept(props.title:rep(2, ", "), "Mara Hallow", "2026-11-02") } end
            Archive:showBookList(ui); tap("book1", true); scene("archive-read"); clear()
            Archive.getBookList = function() return archived end
            ui.bookinfo:onShowBookInfo(); scene("info"); tap("title"); scene("info-field"); clear()
            ui.bookinfo:onShowBookInfo(); tap("description"); scene("info-description"); clear()
            props.title, props.display_title, props.authors, props.description = unpack(was)
        end
    end
end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR "..tostring(err)))
