-- KOBO_RENDER_SCRIPT=phase9/o.lua. The dictionary window, Wikipedia, translation, the lookup field and its
-- history, links that leave the book and Vocabulary builder, with invented words. No sdcv and no network:
-- the results are given. KOBO_RENDER_ICONS brings the plugin's folder; see tests/render/phase9-o.sh.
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
local _ = require("gettext")
local T = require("ffi/util").template
UIManager.setDirty = function() end
UIManager.forceRePaint = function() end
local online = true
local Network = require("ui/network/manager")
Network.isConnected = function() return online end
Network.willRerunWhenOnline = function() return false end

-- What sdcv, Wikipedia and the translation service would answer.
local short = "a sheltered area of water where ships load, unload or wait out a storm.\nThe boats came back to the harbor before dark."
local many = {}
for i = 1, 12 do
    many[i] = i .. ". A part of the coast that keeps the sea out, and by extension any place where a person feels safe. To give shelter to somebody; to keep a thought in mind for a long time."
end
local dictionaries = { "Webster's 1913", "Cambridge Dictionary", "Diccionario inglés-español" }
local function entry(dict, word, text, html)
    return { dict = dict, word = word, definition = text, is_html = html, css = html and "p{margin:0 0 .4em}" or nil, ifo_lang = { lang_in = "en", lang_out = "en" } }
end
local found = {
    harbor = { entry(dictionaries[1], "harbor", short), entry(dictionaries[2], "harbor", "<p><b>harbor</b> <i>noun</i></p><p>1. an area of water next to the coast, protected by a wall</p><p>2. a place of safety</p>", true),
        entry(dictionaries[1], "harbor master", "the officer in charge of a harbor.") },
    harbors = { entry(dictionaries[1], "harbor", short) },
    shelter = { entry(dictionaries[1], "shelter", table.concat(many, "\n")) },
    zzyx = { { dict = "", word = "zzyx", definition = _("No results."), no_result = true } },
}
local ReaderDictionary = require("apps/reader/modules/readerdictionary")
ReaderDictionary.startSdcv = function(_self, word) return found[word] end
ReaderDictionary.onLookupWord = function(self, word, _sane, boxes, highlight, link, callback)
    self.highlight = highlight
    self:showDict(word, found[word], boxes, link, callback)
end
local ReaderWikipedia = require("apps/reader/modules/readerwikipedia")
local article = "A harbor is a sheltered body of water where ships, boats and barges can be moored. The term harbor is often used interchangeably with port, which is a man-made facility built for loading and unloading vessels."
local wiki_answer
ReaderWikipedia.lookupWikipedia = function(self, word, _sane, boxes, full, lang, callback)
    lang = lang or "en"
    local results = wiki_answer and { { dict = "Wikipedia EN", word = word, definition = wiki_answer, lang = lang } }
        or full and { { dict = "Wikipedia EN", word = "Harbor", definition = article:rep(14, "\n"), lang = lang, is_wiki_fullpage = true,
            lang_links = { { lang = "es", ["*"] = "Puerto" }, { lang = "de", ["*"] = "Hafen" }, { lang = "fr", ["*"] = "Port" } } } }
        or { { dict = "Wikipedia EN", word = "Harbor", definition = article .. "\n" .. T(_("(full article : %1 kB, = %2 x this intro length)"), 42, 180), lang = lang },
            { dict = "Wikipedia EN", word = "Harbor porpoise", definition = "The harbor porpoise is one of eight species of porpoise.", lang = lang } }
    self:showDict(word, results, boxes, nil, callback)
end
local Translator = require("ui/translator")
local answer
Translator.loadPage = function() return answer end
Translator.getTargetLanguage = function() return "es" end
Translator.getSourceLanguage = function() return "auto" end

local plugins = dofile("/icons/stock-plugin.lua")()
for _i, name in ipairs({ "2-fern-dialogs-shared", "2-fern-dialogs-quiet", "2-fern-reading-lookup" }) do
    assert(pcall(dofile, "/patches/" .. name .. ".lua"), name .. " did not load")
end
local Lookup = package.loaded.fern_reading_lookup
assert(Lookup.window and Lookup.vocabulary, "the lookup patch stopped early")
step("patch")

local long, spanish = false, false
local settings_data = {}
local doc_settings = { data = settings_data, readSetting = function(_self, k, d) if settings_data[k] == nil then settings_data[k] = d end return settings_data[k] end,
    saveSetting = function(_self, k, v) settings_data[k] = v end, has = function(_self, k) return settings_data[k] ~= nil end, isTrue = function(_self, k) return settings_data[k] == true end,
    nilOrTrue = function(_self, k) return settings_data[k] ~= false end }
local boxes = { Geom:new{ x = 130, y = 110, w = 150, h = 62 } }
local highlight = { clear = function() end, getClearId = function() return 1 end, highlight_dialog = nil, selected_text = { text = "harbor", sboxes = boxes },
    ui = {}, addNote = function() end, getSelectedWordContext = function() return "The ", " woke slowly." end }
local ui = { registerTouchZones = function() end, registerPostInitCallback = function() end, menu = { registerToMainMenu = function() end }, document = { file = "/mnt/The Quiet Sea.epub", info = {} }, doc_settings = doc_settings, highlight = highlight,
    doc_props = { language = "en", display_title = "The Quiet Sea" }, view = {}, handleEvent = function(self, event)
        if event.handler == "onLookupWord" then self.dictionary:onLookupWord(unpack(event.args, 1, 6))
        elseif event.handler == "onLookupWikipedia" then self.wikipedia:lookupWikipedia(unpack(event.args, 1, 6))
        elseif event.handler == "onWordLookedUp" then self.vocabulary:onWordLookedUp(unpack(event.args, 1, 3)) end
    end }
ui.dictionary = ReaderDictionary:new{ ui = ui }
ui.dictionary.enabled_dict_names = dictionaries
ui.wikipedia = ReaderWikipedia:new{ ui = ui }
ui.wikipedia.wiki_languages = { "en", "es" }
ui.paging = nil
highlight.ui = ui
package.loaded["apps/reader/readerui"] = { instance = ui }
require("libs/libkoreader-lfs").mkdir("./settings")
local Plugin = plugins.load("vocabbuilder", "/icons")
ui.cloudstorage = { getServerNameType = function() return "Harbor cloud (WebDAV)" end, getReadablePath = function() return "/reading/words" end }
local vocabulary = plugins.new(Plugin, ui)
assert(Plugin._fern_vocabulary, "the vocabulary plugin changed")
ui.vocabulary = vocabulary
local DB = require("db")
local settings = G_reader_settings:readSetting("vocabulary_builder")
step("plugin")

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
    for _i, window in ipairs(UIManager._window_stack) do
        window.widget:paintTo(screen.bb, window.x, window.y)
        local d = window.widget._fern and window.widget._fern.canvas.dimen or window.widget.canvas and window.widget.dimen
        assert(not d or d.x >= 0 and d.y >= 0 and d.x + d.w <= W and d.y + d.h <= H, name .. " leaves the screen")
    end
    screen.bb:setInverse(0)
    emit(prefix .. name)
    screen.bb:setInverse(screen.night_mode and 1 or 0)
end
local function top() return UIManager._window_stack[#UIManager._window_stack].widget end
local function tap(id, held)
    local c = top()._fern and top()._fern.canvas or top().canvas or top()
    while not c:control(id) and c:control("next") and c.page and c.page < c.pages do c:activate("next") end
    assert(c:control(id), "no control " .. id)
    c:activate(id, held)
end
local function done(name) scene(name); clear() end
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
local function lookup(word) ui.dictionary:onLookupWord(word, true, boxes, highlight) end
local function translate(result, dialog)
    answer = result
    highlight.highlight_dialog = dialog and { onClose = function() end } or nil
    Translator:_showTranslation(long and ("The harbor woke slowly and the water moved like cloth under the lamp at the end of the pier. "):rep(9) or "harbor", true, nil, nil, true)
    highlight.highlight_dialog = nil
end
local puerto = { { { "puerto", "harbor" } }, nil, "en" }
local function fill()
    DB:purge()
    local at = os.time()
    for i, word in ipairs({ { "harbor", "The Quiet Sea", -300 }, { "heather", "The Quiet Sea", 300 }, { "ledger", "Letters to the Harbor", 2 * 3600 }, { "pier", "The Quiet Sea", 25 * 3600 },
            { "kettle", "Nine Quiet Kettles", 9 * 86400 } }) do
        DB:insertOrUpdate{ word = word[1], book_title = word[2], time = at - i * 86400, prev_context = "The ", next_context = " woke slowly. A single lamp burned at the end of the pier" }
        local item = DB:hasWord(word[1])
        item.due_time, item.review_time = at + word[3], at - 3600
        DB:batchUpdateItems{ item }
    end
end

local function all()
    lookup("harbor"); scene("entry")
    tap("results"); scene("results"); clear()
    lookup("harbors"); done("entry-similar")
    lookup("harbor"); tap("tab2"); scene("entry-html")
    local area, low, high = top().text_widget.htmlbox_widget.dimen, 255, 0
    for y = area.y, area.y + area.h - 1, 3 do
        for x = area.x, area.x + area.w - 1 do
            local tone = screen.bb:getPixel(x, y):getColor8().a
            low, high = math.min(low, tone), math.max(high, tone)
        end
    end
    assert(high - low > 150, "the HTML entry cannot be read"); clear()
    lookup("harbor"); tap("tab3"); done("entry-not-listed")
    lookup("shelter"); scene("entry-long"); tap("next"); done("entry-long-2")
    lookup("harbor"); top()._fern_word_back = true; lookup("shelter"); done("nested")
    lookup("zzyx"); done("none")
    lookup("harbor"); tap("tab4"); scene("wikipedia"); tap("language"); done("language")
    lookup("harbor"); tap("tab4"); tap("full"); scene("article"); tap("tool:language"); done("article-languages")
    wiki_answer = _("No results."); lookup("harbor"); tap("tab4"); done("wikipedia-none")
    wiki_answer = _("Failed searching Wikipedia."); lookup("harbor"); tap("tab4"); done("wikipedia-failed")
    wiki_answer = nil
    online = false; lookup("harbor"); tap("tab4"); done("offline"); online = true
    settings.enabled = true; lookup("harbor"); settings.enabled = false; clear()
    translate(puerto, true); done("translation")
    long = true
    local text = ("El puerto despertó despacio y el agua se movía como tela bajo la lámpara al final del muelle. "):rep(16)
    local full = { { { text, ("The harbor woke slowly and the water moved like cloth under the lamp at the end of the pier. "):rep(9) } }, nil, "en" }
    full[6] = { { "harbor", nil, { { "puerto" }, { "bahía" }, { "refugio" } } } }
    full[13] = { { "noun", { { "a place on the coast where ships shelter" } } } }
    translate(full); scene("translation-long"); tap("next"); scene("translation-long-2")
    tap("find")
    local ask
    for _i, window in ipairs(UIManager._window_stack) do ask = window.widget._input_widget and window.widget or ask end -- below the keyboard
    ask._input_widget:setText("refugio"); scene("translation-find")
    ask.button_table.buttons_layout[1][2].callback()
    assert(top().canvas.page > 2 and Lookup.parts.visible(top().canvas):find("refugio", 1, true), "Find did not turn to the page")
    tap("note"); done("translation-parts")
    long = false
    online = false; translate(nil, true); done("translation-offline"); online = true
    translate(nil); done("translation-failed")
    UIManager:show(Lookup.parts.wait(T(_("Looking up “%1”…"), "harbor"))); done("wait")
    ui.dictionary:onShowDictionaryLookup(); scene("field-empty"); clear()
    Lookup.drafts[""] = "harbor"
    ui.dictionary:onShowDictionaryLookup(); scene("field-typed"); clear()
    Lookup.drafts[""] = nil
    lookup("harbor"); top():lookupInputWord("harbor"); done("field-in-window")
    local pairs_ = { { "The Quiet Sea:", "" } }
    for i, word in ipairs({ "harbor", "heather", "▤ Harbor", "▱ Lighthouse [ES]", "ledger" }) do
        pairs_[#pairs_ + 1] = { os.date("%Y-%m-%d %H:%M:%S", os.time() - ({ 0, 3600, 86400, 9 * 86400, 400 * 86400 })[i]), word, callback = function() end }
    end
    local dicts = {}
    for i, one in ipairs({ { "Plain English Dictionary", "English", 148000 }, { "English–Spanish Dictionary", "Spanish", 31200 }, { "Dictionary of the sea, its ships, harbors, winds and the people who worked there", "English", 9400 },
            { "English–German Dictionary", "German", 81700 }, { "Small Dictionary of Synonyms", "English", 24100 } }) do
        dicts[i] = { name = one[1], lang_in = "English", lang_out = one[2], entries = one[3], license = "Public domain" }
    end
    ui.dictionary:showDownload("English", dicts); scene("download"); tap("tab3"); scene("download-bilingual"); tap("row1"); done("download-ask")
    UIManager:show(require("ui/widget/confirmbox"):new{ text = T(_("Dictionary filesize is %1. Continue with download?"), "4.2 MB"), ok_text = _("Download") }); done("download-size")
    ui.dictionary.preferred_dictionaries, ui.dictionary.doc_disabled_dicts = { dictionaries[2], dictionaries[1] }, { [dictionaries[3]] = true }
    ui.dictionary:showPreferredDictsDialog({}); done("dictionaries-book")
    ui.dictionary.preferred_dictionaries, ui.dictionary.doc_disabled_dicts = {}, {}
    UIManager:show(require("ui/widget/infomessage"):new{ text = T(_("%1 does not look like a valid Wikipedia language."), "e5") }); done("wikipedia-language")
    UIManager:show(Lookup.history{ title = _("Dictionary lookup history"), kv_pairs = pairs_ }); done("history")
    local ReaderLink = require("apps/reader/modules/readerlink")
    local link = ReaderLink:new{ ui = ui, document = ui.document }
    link:addToExternalLinkDialog("25_wallabag", function() return { text = _("Add to Wallabag"), callback = function() end } end)
    link:onGoToExternalLink("https://books.example/harbor"); done("link")
    link:onGoToExternalLink("https://en.wikipedia.org/wiki/Harbor_porpoise"); done("link-wikipedia")
    UIManager:show(require("ui/widget/confirmbox"):new{ text = T(_("Would you like to read this local document?\n\n%1\n"), "/mnt/Tide Tables.pdf") }); done("link-document")
    UIManager:show(require("ui/widget/infomessage"):new{ text = T(_("Invalid or external link:\n%1"), "books.example/%harbor") }); done("link-broken")

    DB:purge()
    vocabulary:onShowVocabBuilder(); done("words-none")
    fill()
    vocabulary:onShowVocabBuilder(); scene("words")
    tap("row1"); scene("word"); tap("remove"); done("word-remove")
    vocabulary:onShowVocabBuilder(); tap("review"); scene("word-review"); clear()
    vocabulary:onShowVocabBuilder(); tap("row2"); tap("book"); done("word-book")
    vocabulary:onShowVocabBuilder(); tap("back"); scene("words-menu"); tap("reset"); done("words-reset")
    vocabulary:onShowVocabBuilder(); tap("back"); turned("words-menu-turned")
    settings.server = { type = "webdav" }
    vocabulary:onShowVocabBuilder(); tap("back"); tap("cloud"); done("words-cloud")
    settings.server = nil
    vocabulary:onShowVocabBuilder(); tap("back"); tap("edit"); done("words-edit")
    vocabulary:onShowVocabBuilder(); tap("back"); tap("filter"); scene("words-filter"); tap("row1", true); done("words-filter-book")
    vocabulary:onShowVocabBuilder(); top():showSearchDialog(); done("words-search")
    vocabulary:onWordLookedUp("harbor", "The Quiet Sea", true); done("word-exists")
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
            prefix = prefix .. "long-"
            local word = "electroencefalografista, desoxirribonucleico y otras palabras larguísimas del vocabulario especializado"
            found[word] = { entry("Diccionario de la lengua española, edición ampliada", word, ("Persona especializada en el registro de la actividad eléctrica del cerebro. "):rep(40)) }
            lookup(word); scene("entry"); clear()
            DB:purge()
            DB:insertOrUpdate{ word = word, book_title = "Historia abreviada de los faros del extremo sur y de quienes los cuidaron durante los inviernos más largos", time = os.time() - 86400,
                prev_context = ("Detrás de la última hilera de casas el camino subía entre brezos. "):rep(6), next_context = (" y piedra suelta, hasta el faro. "):rep(6) }
            vocabulary:onShowVocabBuilder(); scene("words"); tap("row1"); scene("word"); clear()
        end
    end
end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR "..tostring(err)))
