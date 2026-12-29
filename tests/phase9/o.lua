-- run-host:
-- covers: tests/support/stock-plugin.lua patches/FernPlugin.lua
-- covers: patches/2-fern-reading-lookup.lua patches/FernVocabulary.lua patches/FernStatistics.lua
-- covers: patches/FernWindow.lua patches/KoboTheme.lua patches/FernHardcoverCover.lua
-- tier: everyday
-- The dictionary window, translation, the lookup field, links and Vocabulary builder over stock's own classes:
-- 1. another tab's result arrives in the same window, ← goes back one step, and nothing arrives late;
-- 2. a closed field gives its text back, a used one does not;
-- 3. the original stays beside its translation, a stopped translation shows nothing;
-- 4. an external link's sheet and the reworded questions run stock's own actions;
-- 5. a word stays one record, and what was answered is saved when the page closes;
-- 6. the action for the vocabulary belongs to the word on screen;
-- 7. dictionaries to download, and the ones for this book, in Fern's rows with every action;
-- 8. a search in Vocabulary builder reads its page from the plugin's own database in a few reads.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true }
local widgets = T.use("widgets")
local check, eq, UIManager = T.check, T.eq, k.ui.manager
local Geom = require("ui/geometry")
local _ = require("gettext")

-- Text that scrolls by lines, as far as the page buttons ask.
local Box = widgets.TextBoxWidget
Box.virtual_line_num = 1
function Box:scrollLines(n) self.virtual_line_num = math.max(1, self.virtual_line_num + n) end
function Box:scrollDown() self:scrollLines(self.shown_lines) end
function Box:scrollUp() self:scrollLines(-self.shown_lines) end
function Box:getCharPos() return 1, 1 end
Box.moveCursorToCharPos = function() end
T.module("ui/widget/virtualkeyboard", widgets.class{ dimen = Geom:new{ w = 1264, h = 500 }, hideKeyboard = function() end, showKeyboard = function() end,
    isVisible = function() return false end, setVisibility = function() end, lockVisibility = function() end, free = function() end })
T.module("ui/widget/scrollhtmlwidget", {})
k.device.startTextInput, k.device.stopTextInput = function() end, function() end
local online = true
T.module("ui/network/manager", { isConnected = function() return online end, isOnline = function() return online end, willRerunWhenOnline = function() return false end,
    runWhenOnline = function(_, fn) fn() end })
T.module("ui/presets", { getPresets = function() return {} end })
package.loaded["libs/libkoreader-lfs"].currentdir = function() return "/data" end
local plugins = T.use("stock-plugin")

-- The parts of the lookup modules a window asks. Wikipedia keeps what it was asked.
local asked = {}
local InputDialog, KeyValuePage = require("ui/widget/inputdialog"), require("ui/widget/keyvaluepage")
local RD = { is_wiki = false }
RD.__index = RD
function RD:dismissLookupInfo() end
function RD:showLookupInfo() end
function RD:startSdcv() end
function RD:showNoResultsDialog() end
function RD:addToMainMenu() return KeyValuePage end
function RD:onShowDictionaryLookup() return InputDialog end
function RD:onLookupWord(word, _sane, boxes, hl, link, callback) asked[#asked + 1] = { word = word, callback = callback, boxes = boxes, hl = hl, link = link } end
function RD:onTogglePreferredDict() end
function RD:showDict(word, results, boxes, _link, callback)
    local DQL = require("ui/widget/dictquicklookup")
    self.dict_window = DQL:new{ ui = self.ui, highlight = self.highlight, word = word, results = results, is_wiki = self.is_wiki, word_boxes = boxes,
        dict_close_callback = callback }
    UIManager:show(self.dict_window)
end
-- Stock's own two lists of buttons.
do
    local file = assert(io.open(T.stock() .. "/frontend/apps/reader/modules/readerdictionary.lua"))
    local source, parts = file:read("*a"), {}
    file:close()
    for _i, name in ipairs({ "showPreferredDictsDialog", "showSearchWithPresetDialog" }) do
        parts[#parts + 1] = assert(source:match("\n(function ReaderDictionary:" .. name .. ".-\nend)\n"), name)
    end
    assert(loadstring("local ReaderDictionary, UIManager, ButtonDialog, Presets, util, _ = ...\n" .. table.concat(parts, "\n")))(
        RD, UIManager, require("ui/widget/buttondialog"), {}, require("util"), _)
end
function RD:onSaveSettings() end
function RD:updateSdcvDictNamesOptions() end
function RD:buildPreset() return {} end
function RD:loadPreset() end
local stock_download, downloaded = 0, nil
function RD:showDownload() stock_download = stock_download + 1 end
function RD:downloadDictionary(dict) downloaded = dict.name end
T.module("apps/reader/modules/readerdictionary", RD)
local RW = setmetatable({ is_wiki = true }, { __index = RD })
RW.__index = RW
function RW:addToMainMenu() return KeyValuePage end
function RW:lookupInput() return InputDialog end
local language
function RW:setLastSelectedLanguage(lang) language = lang end
function RW:getWikiLanguages() return { "en", "es" }, "en" end
local defer_wifi, resume_wikipedia
function RW:lookupWikipedia(word, sane, boxes, full, lang, callback)
    if defer_wifi and not online then
        resume_wikipedia = function() self:lookupWikipedia(word, sane, boxes, full, lang, callback) end
        return
    end
    asked[#asked + 1] = { word = word, full = full, lang = lang, callback = callback, wiki = true }
end
T.module("apps/reader/modules/readerwikipedia", RW)

local Theme = T.patch("KoboTheme")
Theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
local Translator = require("ui/translator")
local answer, stopped
Translator.loadPage = function() return answer end
Translator.getTargetLanguage = function() return "es" end
Translator.getSourceLanguage = function() return "auto" end
T.module("ui/trapper", { dismissableRunInSubprocess = function(_, task, trap)
    if stopped then if type(trap) == "table" then UIManager:close(trap) end return false end
    return true, task()
end, wrap = function(_, fn) fn() end })

local Lookup = T.patch("2-fern-reading-lookup")
check(Lookup.window and Lookup.vocabulary, "the patch ran to its end")
local DQL = require("ui/widget/dictquicklookup")

local cleared, events = 0, {}
local boxes = { Geom:new{ x = 130, y = 110, w = 150, h = 62 } }
local hl = { selected_text = { text = "harbor", sboxes = boxes }, clear = function() cleared = cleared + 1 end, getClearId = function() return 1 end,
    getSelectedWordContext = function() return "The ", " woke" end }
local ui = { highlight = hl, doc_props = { display_title = "The Quiet Sea" }, menu = { registerToMainMenu = function() end } }
hl.ui = ui
function ui:handleEvent(event)
    events[#events + 1] = event
    if event.handler == "onLookupWord" then self.dictionary:onLookupWord(unpack(event.args, 1, 6))
    elseif event.handler == "onLookupWikipedia" then self.wikipedia:lookupWikipedia(unpack(event.args, 1, 6)) end
end
ui.dictionary = setmetatable({ ui = ui, enabled_dict_names = { "Oxford", "Collins" }, _dict_buttons = {}, preset_obj = {},
    default_layout = { { "prev_dict", "highlight", "next_dict" }, { "wikipedia", "search", "close" } } }, RD)
ui.wikipedia = setmetatable({ ui = ui }, RW)
ui.dictionary.highlight = hl
T.module("apps/reader/readerui", { instance = ui })
local function top()
    local stack = UIManager._window_stack
    return stack[#stack] and stack[#stack].widget
end
local function count() return #UIManager._window_stack end
local function clear() while count() > 0 do UIManager:close(top()) end end
local function canvas(widget) return widget._fern and widget._fern.canvas or widget.canvas or widget end
local function tap(id, held)
    local c = canvas(top())
    check(c:control(id), "no control " .. id)
    c:activate(id, held)
end
local function entry(dict, text) return { dict = dict, word = "harbor", definition = text or "a sheltered place." } end
local function wiki(word, full, lang)
    lang = lang or "en"
    return { { dict = "Wikipedia " .. lang:upper(), word = word, definition = "A harbor is sheltered water.",
        lang = lang, is_wiki_fullpage = full, lang_links = {} } }
end
local function open(results)
    clear()
    asked = {}
    ui.dictionary:showDict("harbor", results or { entry("Oxford"), entry("Oxford", "to give shelter.") }, boxes)
    return top()
end
local function reply(results, i)
    local request = asked[i or #asked]
    ui.wikipedia:showDict(request.word, results, boxes, nil, request.callback)
end

-- 1. One window for every source.
local window = open()
check(window._fern, "Fern draws the window")
eq(canvas(window).dimen.y, 110 + 62 + 16, "the sheet starts below the word")
tap("tab3")
eq(#asked, 1, "Wikipedia is asked once")
eq(count(), 1, "the dictionary stays while Wikipedia answers")
reply(wiki("Harbor"))
eq(top(), window, "Wikipedia arrives in the same window")
eq(window.lookupword, "Harbor")
tap("full")
eq(asked[2].full, true, "the full article is asked for by its title")
reply(wiki("Harbor", true))
eq(window.is_wiki_fullpage, true)
tap("back")
check(not window.is_wiki_fullpage, "← goes from the article to its first lines")
tap("tab1")
eq(window.lookupword, "harbor", "the dictionary comes back without a lookup")
tap("tab3")
eq(#asked, 2, "Wikipedia comes back without another request")
tap("tab2")
check(window._fern.empty, "a dictionary without the word says so")
eq(#asked, 2)
tap("results"); tap("result2")
eq(window.definition, "to give shelter.", "Results opens the chosen one")
local article_title, article_lang = "Bahía de la Calma", "es"
local function failFullArticle(connected)
    online = true
    window = open()
    tap("tab3")
    reply(wiki(article_title, false, article_lang))
    tap("full")
    online = connected
    local failed = wiki(article_title, true, article_lang)
    failed[1].definition = _("Failed to retrieve Wikipedia article.")
    reply(failed)
end
-- Retry and Connect must repeat the exact article request, even when
-- Dictionary started with a different word. Back still returns to the summary.
for _i, connected in ipairs({ true, false }) do
    failFullArticle(connected)
    check(connected and window._fern.empty.retry or not connected and window._fern.empty.connect)
    tap("act")
    eq(asked[3].full, true, "repeat the full request")
    eq(asked[3].word, article_title, "keep the exact title")
    eq(asked[3].lang, article_lang, "keep the article language")
    online = true
    reply(wiki(article_title, true, article_lang))
    tap("back")
    check(not window.is_wiki_fullpage and not window._fern.empty, "Back returns to the summary")
end
-- Back while Wi-Fi is connecting must leave the summary open.
failFullArticle(false)
defer_wifi = true
tap("act")
check(resume_wikipedia, "Connect waits for Wi-Fi")
eq(#asked, 2, "the retry has not reached Wikipedia yet")
tap("back")
online = true
resume_wikipedia()
defer_wifi, resume_wikipedia = nil, nil
eq(#asked, 2, "Wi-Fi coming up after Back must not restart Full article")
check(not window.is_wiki_fullpage and not window._fern.empty, "Back restores the summary")
tap("full")
reply(wiki(article_title, true, article_lang))
check(window.is_wiki_fullpage, "a new Full article opens normally")

-- A reply already on the way when Back is tapped must also be ignored.
failFullArticle(false)
tap("act")
online = true
tap("back")
reply(wiki(article_title, true, article_lang))
check(not window.is_wiki_fullpage and not window._fern.empty, "a late reply leaves the summary on screen")
-- A direct article lookup has no summary to go back to.
clear()
asked = {}
ui.wikipedia:showDict("Harbor", { { dict = "Wikipedia EN", word = "Harbor", lang = "en", is_wiki_fullpage = true,
    definition = _("Failed to retrieve Wikipedia article.") } }, boxes)
tap("act")
eq(asked[1].full, true, "retry a direct article")
reply(wiki("Harbor", true))
check(not top()._fern.back_to, "Back never points at the failed request")
-- A window that Wikipedia opened: the tapped dictionary is the one that shows.
local function fromWikipedia()
    clear()
    asked = {}
    ui.wikipedia:showDict("harbor", wiki("Harbor"), boxes)
    return top()
end
local function look(results)
    eq(#asked, 1, "the dictionaries are asked once")
    ui.dictionary:showDict(asked[1].word, results, boxes, nil, asked[1].callback)
end
window = fromWikipedia()
tap("tab2") -- Collins
look{ entry("Oxford"), entry("Oxford", "to give shelter."), entry("Collins", "a place for ships.") }
eq(window.definition, "a place for ships.", "the tapped dictionary shows, not the first")
window = fromWikipedia()
tap("tab2")
look{ entry("Oxford") }
eq(window._fern.missing, "Collins", "a tapped dictionary without the word says so")
check(window._fern.empty)
window = fromWikipedia()
tap("tab1")
look{ entry("Oxford") }
eq(window.definition, "a sheltered place.")
-- A stopped request leaves the sheet as it is.
window = open()
tap("tab3")
reply{ { dict = "Wikipedia EN", word = "harbor", definition = _("Wikipedia request interrupted."), lang = "en" } }
eq(window.definition, "a sheltered place.", "a cancelled request changes nothing")
-- Late: the window is gone, or asked for something newer.
tap("tab3")
local freed = 0
local late = wiki("Harbor")
late[1].images = { { bb = { free = function() freed = freed + 1 end } } }
tap("close")
eq(count(), 0, "× closes")
reply(late)
eq(count(), 0, "a result after × opens nothing")
eq(freed, 1, "and its pictures are freed")
local before = #asked
ui.wikipedia:lookupWikipedia("harbor", true, boxes, nil, nil, asked[#asked].callback)
eq(#asked, before, "Wi-Fi that comes up later starts no lookup for a closed window")
window = open()
tap("tab3"); reply(wiki("Harbor")); tap("language"); tap("lang:es")
eq(asked[2].lang, "es")
eq(language, "es", "stock remembers the language")
tap("full")
reply(wiki("Puerto"), 2)
eq(window.lookupword, "Harbor", "an older answer does not replace a newer request")
-- Connect before the first request has no Wikipedia result to repeat.
online = false
window = open{ entry("Oxford") }
tap("tab3")
tap("act")
eq(asked[1].word, "harbor")
check(not asked[1].full, "first Connect requests a summary")
-- Offline: nothing is asked until Connect.
online = false
window = open()
tap("tab3")
eq(#asked, 0, "offline asks nothing")
check(window._fern.empty.connect, "and offers Connect")
-- Whatever is pressed, a tab without a result of its own shows its state, never the entry of another tab.
local function press(what)
    local function swipe(way) return function() window:handleEvent({ handler = "onSwipe", args = { nil, { ges = "swipe", direction = way, pos = Geom:new{ x = 600, y = 400 } } } }) end end
    for name, run in pairs({ ["the next page button"] = function() window:onReadNextResult() end, ["the previous page button"] = function() window:onReadPrevResult() end,
            ["a swipe left"] = swipe("west"), ["a swipe right"] = swipe("east"), ["the last result"] = function() window:changeToLastDict() end }) do
        run()
        what(name)
    end
end
press(function(name)
    eq(window._fern.tab, "wiki", name)
    check(window._fern.empty and window._fern.empty.connect, name .. " leaves Connect")
end)
tap("tab2")
eq(window._fern.missing, "Collins")
press(function(name) check(window._fern.missing == "Collins" and window._fern.empty, name .. " leaves the dictionary without the word") end)
tap("tab1")
eq(window.definition, "a sheltered place.", "a tab with a result shows it")
window:onReadNextResult()
eq(window.definition, "to give shelter.", "and the page buttons turn its results again")
online = true
-- A lookup inside the entry goes back to this one; × leaves both.
window = open()
ui.dictionary:showDict("shelter", { entry("Oxford", "cover.") }, boxes)
check(top() ~= window and top()._fern.nested)
tap("back")
eq(top(), window, "← returns to the first word")
ui.dictionary:showDict("shelter", { entry("Oxford", "cover.") }, boxes)
tap("close")
eq(count(), 0, "× goes to the page")
-- Back to the Selected word sheet is the same request stock's button made.
window = open()
window._fern_word_back = true
window._fern.canvas:layout()
local wanted
local close = window.onClose
window.onClose = function(self, no_clear) wanted = { self._fern_back_requested, no_clear } return close(self, no_clear) end
cleared = 0
tap("back")
eq(wanted[1], true, "← asks for the Selected word sheet")
eq(wanted[2], true, "and keeps the word marked")
eq(cleared, 0)
k.settings.kobo_reader_sheets_off = true
window = open()
eq(window._fern, nil, "off: stock's window")
k.settings.kobo_reader_sheets_off = nil
clear()

-- 2. The lookup field.
local closed, searched = 0, nil
local function field(input)
    local dialog
    dialog = Lookup.field{ title = "x", input = input, fern_ui = ui, buttons = { {
        { text = _("Search Wikipedia"), callback = function() UIManager:close(dialog) end },
        { text = _("Cancel"), id = "close", callback = function() closed = closed + 1; UIManager:close(dialog) end },
        { text = _("Search dictionary"), callback = function() searched = dialog:getInputText(); UIManager:close(dialog) end } } } }
    UIManager:show(dialog)
    return dialog
end
local dialog = field("")
local button = dialog.button_table:getButtonById("search1")
eq(button.enabled, false, "an empty field searches for nothing")
eq(dialog.button_table:getButtonById("close"), nil, "× takes the place of Cancel")
dialog.getInputText = function() return "heath" end
dialog.edited_callback()
eq(button.enabled, true)
dialog:onCloseDialog()
eq(closed, 1, "stock's own close runs")
dialog = field("")
eq(dialog.input, "heath", "a closed field gives its text back")
dialog.getInputText = function() return "heather" end
dialog.button_table:getButtonById("search1").callback()
eq(searched, "heather")
eq(field("").input, "", "a used text is not a draft")
clear()
-- A field that brings a word: that word is no draft, what was typed over it is.
dialog = field("harbor")
eq(dialog.input, "harbor", "the word is there")
dialog.getInputText = function() return "harbor" end
dialog:onCloseDialog()
eq(field("").input, "", "a word that was only shown is not kept")
clear()
dialog = field("harbor")
dialog.getInputText = function() return "harbor master" end
dialog:onCloseDialog()
dialog = field("harbor")
eq(dialog.input, "harbor master", "text typed over it is kept")
dialog.getInputText = function() return "harbor master" end
dialog.button_table:getButtonById("search1").callback()
eq(field("harbor").input, "harbor", "a search uses it up")
clear()
-- What was typed over one word is not there for another.
dialog = field("harbor")
dialog.getInputText = function() return "harbor master" end
dialog:onCloseDialog()
dialog = field("heather")
eq(dialog.input, "heather", "another word shows itself")
dialog:onCloseDialog()
eq(field("").input, "", "and the empty field is empty")
eq(field("harbor").input, "harbor master", "the first word still has its text")
clear()
field("harbor")
ui.dictionary.preset_obj.presets = { Short = {} }
ui.dictionary:showSearchWithPresetDialog({ "Short" }, nil, "heath")
tap("row1")
eq(asked[#asked].word, "heath")
eq(field("harbor").input, "harbor", "a search with a preset too")
clear()
local when = Lookup.parts.when
eq(when(os.date("%Y-%m-%d ", os.time() - 86400) .. "10:00:00"), _("Yesterday"))
local list = Lookup.history{ title = _("Dictionary lookup history"), kv_pairs = { { "The Quiet Sea:", "" }, { "2020-03-04 10:00:00", "▤ Puerto [ES]", callback = function() searched = "Puerto" end } } }
UIManager:show(list)
tap("row1")
eq(searched, "Puerto", "a history row runs stock's lookup")
eq(top(), list, "and the history stays below it")
clear()

-- 3. Translation.
answer = { { { "puerto", "harbor" } }, nil, "en" }
local noted
hl.addNote = function(_, text) noted = text end
local dialog_closed = 0
hl.highlight_dialog = widgets.class():new{ onClose = function() dialog_closed = dialog_closed + 1 end }
Translator:_showTranslation("harbor", true, nil, nil, true)
tap("back")
eq(count(), 0)
eq(dialog_closed, 0, "← leaves the Selected word sheet open")
Translator:_showTranslation("harbor", true, nil, nil, true)
tap("close")
eq(dialog_closed, 1, "× leaves it too")
Translator:_showTranslation("harbor", true, nil, nil, true)
tap("note")
eq(noted, "puerto")
eq(hl.highlight_dialog, nil)
answer[6] = { { "harbor", nil, { { "bahía" } } } }
Translator:_showTranslation("harbor", true, nil, nil, true)
tap("note"); tap("all")
check(noted:find("puerto", 1, true) and noted:find("bahía", 1, true), "Everything saves the alternates too")
stopped = true
Translator:_showTranslation("harbor", true, nil, nil, true)
eq(count(), 0, "a stopped translation shows nothing")
local interrupted = require("ui/widget/infomessage"):new{ text = _("Translation interrupted.") }
UIManager:show(interrupted)
eq(top(), interrupted, "outside a translation the same message shows")
UIManager:close(interrupted)
k.settings.kobo_reader_sheets_off = true
Translator:_showTranslation("harbor", true, nil, nil, true)
eq(top() and top().text, _("Translation interrupted."), "off: stock's message")
k.settings.kobo_reader_sheets_off = nil
clear()
stopped, answer = false, nil
Translator:_showTranslation("harbor", true, nil, nil, true)
eq(count(), 1, "a failure shows a sheet")
answer = { { { "puerto", "harbor" } }, nil, "en" }
k.device.hasClipboard = function() return false end
tap("primary")
eq(count(), 1, "Retry replaces the failure")
check(canvas(top()):control("copy"), "with the translation")
clear()

-- 4. Links that leave the book.
local ReaderLink = require("apps/reader/modules/readerlink")
local copied
local link = setmetatable({ ui = ui, _external_link_buttons = {
    ["10_copy"] = function(this, url) return { text = _("Copy"), callback = function() copied = url; UIManager:close(this.external_link_dialog) end } end,
    ["90_cancel"] = function(this) return { text = _("Cancel"), callback = function() UIManager:close(this.external_link_dialog) end } end } }, { __index = ReaderLink })
link:onGoToExternalLink("https://books.example/harbor")
eq(#canvas(top()).controls, 2, "one row and ×: Cancel only repeated ×")
tap("row1")
eq(copied, "https://books.example/harbor")
eq(count(), 0)
local read = 0
local question = require("ui/widget/confirmbox"):new{ text = require("ffi/util").template(_("Would you like to read this local document?\n\n%1\n"), "/Tide Tables.pdf"),
    ok_callback = function() read = read + 1 end }
UIManager:show(question)
tap("cancel")
eq(read, 0, "Cancel opens nothing")
UIManager:show(question)
tap("primary")
eq(read, 1, "Read opens the document")
clear()

-- 5. Vocabulary builder, KOReader's plugin over a database in memory.
local now = os.time()
local rows, saves = {}, 0
local DB = { path = "/data/settings/vocabulary_builder.sqlite3" }
local function sorted() table.sort(rows, function(a, b) return a.due_time < b.due_time end) end
function DB:selectCount() return #rows end
function DB:select_items(widget, first, last)
    sorted()
    for i = first + 1, last do
        local item, row = widget.item_table[i], rows[i]
        if item and row and not item.word then
            for key, value in pairs(row) do item[key] = value end
            item.review_time = nil
            item.got_it_callback = function(one) DB:gotOrForgot(one, true) end
            item.forgot_callback = function(one) DB:gotOrForgot(one, false) end
            item.remove_callback = function(one) DB:remove(one) end
        end
    end
end
function DB:gotOrForgot(item, got)
    item.last_streak_count, item.last_review_count, item.last_review_time, item.last_due_time = item.streak_count, item.review_count, item.review_time, item.due_time
    item.streak_count, item.review_count = got and item.streak_count + 1 or 0, item.review_count + (got and 1 or 0)
    item.review_time, item.due_time = now, now + (got and 1800 or 300)
end
local function row(word) for i, one in ipairs(rows) do if one.word == word then return one, i end end end
function DB:hasWord(word) local one = row(word); return one and setmetatable({}, { __index = one }) end
function DB:batchUpdateItems(items)
    saves = saves + 1
    for _i, item in ipairs(items) do
        local one = item.review_time and row(item.word)
        if one then one.due_time, one.streak_count, one.review_count, item.review_time = item.due_time, item.streak_count, item.review_count, nil end
    end
end
function DB:insertOrUpdate(new)
    local one = row(new.word)
    if not one then one = { word = new.word, review_count = 0, create_time = new.time }; rows[#rows + 1] = one end
    one.book_title, one.due_time, one.streak_count = new.book_title, new.time + 300, 0
end
function DB:remove(item) local _one, i = row(item.word); table.remove(rows, i) end
function DB:resetProgress() for _i, one in ipairs(rows) do one.due_time, one.streak_count, one.review_count = now, 0, 0 end end
function DB:purge() rows = {} end
function DB:selectBooks() return { { id = 1, name = "The Quiet Sea", filter = true }, { id = 2, name = "Letters to the Harbor", filter = true } } end
local moved, filtered = nil, {}
function DB:updateBookIdOfWord(word, id) moved = { word, id } end
function DB:toggleBookFilter(ids) for id in pairs(ids) do filtered[#filtered + 1] = id end end
function DB:hasFilteredBook() return false end
function DB:insertNewBook() return 3 end
function DB:changeBookTitle() end
function DB.onSync() end
package.loaded.db = DB
T.module("dispatcher", { registerAction = function() end })
ui.dictionary.addToDictButtons = function(self, spec) self._dict_buttons[spec.id] = spec end
local Plugin = plugins.load("vocabbuilder")
for _, book in ipairs{false, true} do
    local instance = plugins.new(Plugin, { menu = ui.menu, document = book and {} or nil })
    local items = {}
    instance:addToMainMenu(items)
    for _ = 1, 2 do
        items.vocabbuilder.callback()
        check(top() == instance.widget and top().canvas, "Vocabulary builder opens through its menu")
        clear()
    end
end
eq(saves, 4, "each close flushes once")
saves = 0
local plugin = plugins.new(Plugin, ui)
check(Plugin._fern_vocabulary, "Fern knows the plugin")
for i, word in ipairs({ "harbor", "heather", "ledger" }) do
    rows[i] = { word = word, book_title = "The Quiet Sea", create_time = now - 86400, due_time = now + (i - 3) * 600 + 1, review_count = 1, streak_count = 1 }
end
rows[3].due_time = now + 7200
plugin:onShowVocabBuilder()
local page = plugin.widget
eq(top(), page)
eq(#page.item_table, 3)
-- Remove asks, and Cancel keeps the word.
tap("row3"); tap("remove"); tap("cancel")
eq(#rows, 3, "Cancel keeps the word")
clear()
eq(plugin.widget, nil, "closing the page tells the plugin")
eq(saves, 1, "and saves what was answered")
plugin:onShowVocabBuilder(); page = plugin.widget
tap("row3"); tap("remove"); tap("primary")
eq(#rows, 2, "Remove removes one word")
eq(row("ledger"), nil)
eq(top(), page)
-- An answer can be undone until the page closes.
tap("row1"); tap("got_it")
check(page.item_table[1].due_time > now)
tap("row1"); tap("undo")
eq(page.item_table[1].due_time, row("harbor").due_time)
eq(page.item_table[1].review_time, nil, "nothing left to save")
-- Review now: one due word after another, answered in the dictionary.
asked = {}
tap("review")
eq(asked[1].word, "harbor")
page:gotItFromDict("harbor")
UIManager:_checkTasks()
eq(asked[2] and asked[2].word, "heather", "the next due word opens")
page:forgotFromDict("heather")
UIManager:_checkTasks()
eq(#asked, 2, "no word is due any more")
eq(canvas(page):control("review").enabled, false)
-- Closing the dictionary without an answer ends the review: a later lookup opens no next word.
for _i, item in ipairs(page.item_table) do item.saved, item.due_time = { item.due_time, item.streak_count, item.review_count, item.review_time }, now - 60 end
page:refresh()
asked = {}
tap("review")
eq(asked[1].word, "harbor")
asked[1].callback()
tap("row1"); tap("lookup")
eq(asked[2].word, "harbor", "a lookup of the reader's own")
page:gotItFromDict("harbor")
UIManager:_checkTasks()
eq(#asked, 2, "its answer opens no other word")
for _i, item in ipairs(page.item_table) do item.due_time, item.streak_count, item.review_count, item.review_time = unpack(item.saved, 1, 4) end
-- The answer comes first and the window closes after it: the review goes on.
page.item_table[1].due_time, page.item_table[2].due_time = now - 60, now - 60
asked = {}
tap("review")
page:gotItFromDict("harbor"); asked[1].callback()
UIManager:_checkTasks()
eq(asked[2] and asked[2].word, "heather", "an answer opens the next due word")
asked[2].callback()
for _i, item in ipairs(page.item_table) do item.due_time, item.streak_count, item.review_count, item.review_time = unpack(item.saved, 1, 4) end
-- The menu is open while the screen turns, both ways.
for first = 0, 1 do
    local widths = {}
    for mode = 0, 1 do
        k.screen:setRotationMode(mode)
        page:onShowMenu(); widths[mode] = canvas(top()).dimen.w
        tap("close")
    end
    k.screen:setRotationMode(first)
    page:onShowMenu()
    k.screen:setRotationMode(1 - first)
    top():handleEvent({ handler = "onSetDimensions", args = {} })
    local c, out = canvas(top()), 0
    eq(c.dimen.w, widths[1 - first], "the menu takes the other width")
    check(c.dimen.x >= 0 and c.dimen.x + c.dimen.w <= k.screen:getWidth())
    for _i, t in ipairs(c.controls) do if t.x < 0 or t.x + t.w > c.dimen.w or t.y + t.h > c.dimen.h then out = out + 1 end end
    for _i, item in ipairs(c.items) do if item.x + (item.widget and item.widget:getSize().w or item.w) > c.dimen.w then out = out + 1 end end
    eq(out, 0, "and everything is inside")
    tap("context"); tap("context")
    tap("close")
end
k.screen:setRotationMode(0)
UIManager:close(page)
eq(row("harbor").streak_count, 2, "the answers are saved")
eq(row("heather").streak_count, 0)
-- A word met again stays one record, and only Overwrite changes it.
plugin:onWordLookedUp("harbor", "Letters to the Harbor", true)
eq(top().spec.title, "harbor")
tap("close")
eq(row("harbor").book_title, "The Quiet Sea", "× changes nothing")
plugin:onWordLookedUp("harbor", "Letters to the Harbor", true)
tap("overwrite")
eq(#rows, 2, "no second record")
eq(row("harbor").book_title, "Letters to the Harbor")
plugin:onWordLookedUp("pier", "The Quiet Sea", true)
eq(#rows, 3, "a new word is added at once")
eq(count(), 0)
-- Books, reset and remove all.
plugin:onShowVocabBuilder(); page = plugin.widget
tap("row1"); tap("book"); tap("row2")
eq(moved and moved[2], 2, "Move to book")
clear()
plugin:onShowVocabBuilder(); page = plugin.widget
page:onShowFilter(); tap("row1", true); tap("only")
eq(filtered[1], 2, "Select only this book turns the other off")
clear()
plugin:onShowVocabBuilder(); page = plugin.widget
tap("back"); tap("reset"); tap("cancel")
check(row("pier").due_time > now, "Cancel resets nothing")
tap("reset"); tap("primary")
eq(row("pier").due_time, now, "Reset")
eq(top(), page)
tap("back"); tap("clean"); tap("primary")
eq(#rows, 0, "Remove all words")
eq(#page.item_table, 0)
clear()
-- 6. The word on screen, not the window, is added or removed.
local handle = ui.handleEvent
function ui:handleEvent(event)
    if event.handler == "onWordLookedUp" then return plugin:onWordLookedUp(unpack(event.args, 1, 3)) end
    return handle(self, event)
end
local function tool(id) return canvas(top()):control(id) end
local function offers()
    for _i, one in ipairs(Lookup.window.tools(top())) do
        if one.id == "vocabulary" then return one.label == _("Remove from vocabulary builder") and "remove" or "add" end
    end
end
rows = {}
local master = entry("Collins", "the officer of a harbor.")
master.word = "harbor master"
window = open{ entry("Oxford"), master }
check(tool("tool:vocabulary"), "the plugin's action is there")
eq(offers(), "add")
tap("tool:vocabulary")
check(row("harbor"), "the word is added")
eq(offers(), "remove")
tap("tab2")
eq(window.lookupword, "harbor master")
eq(offers(), "add", "another word on screen can still be added")
tap("tool:vocabulary")
check(row("harbor master"), "and is")
tap("tab1")
tap("tool:vocabulary")
tap("cancel")
check(row("harbor"), "Cancel keeps it")
eq(offers(), "remove")
tap("tool:vocabulary"); tap("primary")
eq(row("harbor"), nil, "Remove removes the word on screen")
check(row("harbor master"), "and only that one")
eq(offers(), "add")
tap("tab2")
eq(offers(), "remove", "the other word is still in")
tap("tab3"); reply(wiki("Harbor (sea)"))
eq(offers(), "add", "the article is a third word")
tap("tool:vocabulary")
check(row("Harbor (sea)"))
-- A dictionary without the word: the word that was looked up.
rows = {}
window = open{ master }
tap("tab2") -- Oxford has nothing
eq(window._fern.missing, "Oxford")
tap("tool:vocabulary")
check(row("harbor") and not row("harbor master"), "the word in the header is added")
clear()

-- 7. Dictionaries.
local list_of = {
    { name = "Plain English", lang_in = "English", lang_out = "English", entries = 1200, license = "Free" },
    { name = "English to Spanish", lang_in = "English", lang_out = "Spanish", entries = 300, license = "Free" },
}
ui.dictionary:showDownload("English", list_of)
eq(stock_download, 0, "Fern's list, not stock's")
eq(top().name, "fern_dictionary_download")
check(tool("row1") and tool("row2"), "every dictionary of the language")
tap("tab2")
check(tool("row1") and not tool("row2"), "the ones within the language")
tap("tab3"); tap("row1"); tap("cancel")
eq(downloaded, nil, "Cancel downloads nothing")
tap("row1"); tap("primary")
eq(downloaded, "English to Spanish", "the bilingual ones, and Download starts it")
clear()
local going
UIManager:show(require("ui/widget/confirmbox"):new{ text = require("ffi/util").template(_("Dictionary filesize is %1. Continue with download?"), "4 MB"), ok_text = _("Download"),
    ok_callback = function() going = true end, cancel_callback = function() going = false end })
eq(top().spec.title, _("Continue with the download?"))
canvas(top()):onBack()
eq(going, false, "Back stops the download")
UIManager:show(require("ui/widget/infomessage"):new{ text = require("ffi/util").template(_("%1 does not look like a valid Wikipedia language."), "e5") })
eq(top().spec.title, _("Check the language"))
check(top().spec.body:find("e5", 1, true), "with what was typed")
clear()
local mine = ui.dictionary
mine.preferred_dictionaries, mine.doc_disabled_dicts = { "Collins" }, {}
mine:showPreferredDictsDialog({})
local function rowsNow() return top().spec.rows end
eq(top().spec.title, _("Dictionaries for this book"))
eq(rowsNow()[1].text, "Oxford")
eq(rowsNow()[2].value, "1", "the order is a number, not a sign in the name")
eq(rowsNow()[2].text, "Collins")
tap("row1")
eq(table.concat(mine.preferred_dictionaries, ","), "Collins,Oxford", "a tap adds it to the order")
eq(rowsNow()[1].value, "2")
tap("row2", true)
eq(mine.doc_disabled_dicts.Collins, true, "a hold turns one off for this book")
eq(rowsNow()[2].value, _("Off in this book"))
tap("row2")
eq(mine.doc_disabled_dicts.Collins, nil, "a tap turns it on again")
tap("row3")
eq(#mine.preferred_dictionaries, 0, "Reset")
eq(rowsNow()[1].value, nil)
clear()
-- 8. A search over the plugin's own database: 600 words match, one of them is due.
local ffi = require("ffi")
ffi.loadlib = function(name)
    for _i, file in ipairs({ name, "lib" .. name .. ".so.0" }) do
        local ok, lib = pcall(ffi.load, file)
        if ok then return lib end
    end
end
if not ffi.loadlib("sqlite3") then print("SKIP the search in Vocabulary builder: no SQLite library on this computer") else
    package.loaded["lua-ljsqlite3/init"] = nil
    T.module("ffi/sqlite3_h", {})
    local folder = T.folder()
    T.module("datastorage", { getSettingsDir = function() return folder end, getDataDir = function() return folder end })
    k.device.canUseWAL = function() return false end
    local SQ3 = require("lua-ljsqlite3/init")
    package.loaded.db = nil
    local Words = dofile(T.stock() .. "/plugins/vocabbuilder.koplugin/db.lua")
    package.loaded.db = Words
    Words:init()
    local conn = SQ3.open(Words.path)
    conn:exec("INSERT INTO title (id, name, filter) VALUES (1, 'The Quiet Sea', 1);")
    conn:exec("BEGIN;")
    for i = 1, 640 do
        conn:exec(("INSERT INTO vocabulary (word, title_id, create_time, due_time) VALUES ('%s%03d', 1, %d, %d);"):format(i <= 600 and "tide" or "lamp", i, now - 86400,
            (i == 555 or i == 620) and now - 60 or now + 3600 + (i * 7919) % 5000))
    end
    conn:exec("COMMIT;")
    conn:close()
    local Real = plugins.load("vocabbuilder")
    local vocabulary = plugins.new(Real, ui)
    local open, reads = SQ3.open, 0
    SQ3.open = function(...) reads = reads + 1; return open(...) end
    vocabulary:onShowVocabBuilder()
    local found = vocabulary.widget
    eq(#found.item_table, 640)
    found:showSearchDialog()
    local typing = top()
    typing.getInputText = function() return "tide" end
    reads = 0
    typing.buttons[1][3].callback()
    eq(#found.item_table, 600, "every match is counted")
    check(reads <= 8, "the page of a search takes " .. reads .. " reads")
    eq(canvas(found):control("review").enabled, true, "one of them is due")
    reads = 0
    tap("next"); tap("next"); tap("next")
    check(reads <= 6, "three page turns take " .. reads .. " reads")
    asked = {}
    tap("review")
    eq(asked[1].word, "tide555", "Review now opens it")
    local buttons = 0 -- the plugin's Got it and Forgot, for the word in the dictionary window
    for _i, id in ipairs({ "got_it", "forgot" }) do if ui.dictionary._dict_buttons[id].show_func({ word = "tide555" }) then buttons = buttons + 1 end end
    eq(buttons, 2, "with Got it and Forgot")
    found:gotItFromDict("tide555"); asked[1].callback()
    UIManager:_checkTasks()
    eq(#asked, 1, "and no word is due after it")
    eq(canvas(found):control("review").enabled, false)
    clear()
    SQ3.open = open
end
-- A plugin with another database keeps its windows.
local Other = { name = "vocabulary_builder", onShowVocabBuilder = function() end, onSyncVocabBuilder = function() end, onWordLookedUp = function() end }
local kept = Other.onShowVocabBuilder
print = function() end -- its warning
plugins.changed("vocabbuilder", Other)
eq(Other.onShowVocabBuilder, kept, "a changed plugin keeps its own windows")
T.finish()
