--[[
Vocabulary builder in Fern's look, for KOReader's own plugin: the page with the
saved words, a sheet for one word, the menu, the books and the questions.

The plugin keeps its database, its review times, its buttons in the dictionary
window and its cloud sync. Fern replaces the windows only, and asks the
plugin's own database module for every change. "Review now" opens the words that
are due, one after another.

2-fern-reading-lookup.lua loads this file. If the plugin changed, its own windows stay.
]]
local Device = require("device")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local userpatch = require("userpatch")
local _ = require("gettext")
local N_ = _.ngettext
local T = require("ffi/util").template
local floor, max = math.floor, math.max

local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local M = {}

return function(P, W)

-- "Due now", "5 min", "2 h", "Tomorrow", "9 days": when a word comes back.
function M.due(at)
    local left = at - os.time()
    if left <= 0 then return _("Due now") end
    if left < 3600 then return T(_("%1 min"), math.ceil(left / 60)) end
    if left < 24 * 3600 then
        if os.date("%Y-%m-%d", at) == os.date("%Y-%m-%d") or left < 12 * 3600 then return T(_("%1 h"), math.ceil(left / 3600)) end
        return _("Tomorrow")
    end
    local days = math.ceil(left / 24 / 3600)
    if days < 60 then return T(N_("1 day", "%1 days", days), days) end
    return T(_("%1 months"), floor(days / 30))
end
local function day(at) return P.when(os.date("%Y-%m-%d %H:%M", at)) end

-- The words around the saved one, with it in bold.
local function context(word, before, after)
    if not (before or after) then return end
    local Text = require("ui/widget/textboxwidget")
    return Text.PTF_HEADER .. "…" .. (before or ""):gsub("\n", " ") .. Text.PTF_BOLD_START .. word .. Text.PTF_BOLD_END
        .. (after or ""):gsub("\n", " ") .. "…"
end
local function lines(c, x, y, w, item, word)
    local top = y
    local around = context(item.highlight or word, item.prev_context, item.next_context)
    if around then
        local box = c:box(around, 38, w - 16)
        if box:getAllLineCount() > 6 then
            box:free()
            box = c:box(around, 38, w - 16, { height = floor(6 * 38 * 1.7) })
        end
        c:place(box, x + 8, y + 26)
        y = y + box:getSize().h + 26
    end
    local dates = P.text(c, T(_("Added: %1"), day(item.create_time)) .. " · " .. T(_("Next review: %1"), M.due(item.due_time)), 31, w - 16, 2, { fg = "muted" })
    c:place(dates, x + 8, y + 18)
    return y + 18 + dates:getSize().h + 26 - top
end
local function pair(c, x, y, w, forgot, got)
    local each = floor((w - 18) / 2)
    P.button(c, "forgot", x, y, each, _("Forgot"), forgot)
    return P.button(c, "got_it", x + w - each, y, each, _("Got it"), got, { main = true }) + 24
end

-- A saved word met again in a book.
function M.exists(o)
    local sheet
    local function done(run) return function() UIManager:close(sheet); run() end end
    sheet = P.sheet{ title = o.word, sub = T(_("Already saved · %1"), o.book_title), name = "fern_vocabulary_exists",
        build = function(c, x, y, w)
            local around = context(o.highlighted_word or o.word, o.prev_context, o.next_context)
            local top = y
            local box = around and c:box(around, 38, w - 16)
            if box then c:place(box, x + 8, y + 26); y = y + box:getSize().h + 26 end
            local dates = P.text(c, o.dates:gsub(" | ", " · "), 31, w - 16, 3, { fg = "muted" })
            c:place(dates, x + 8, y + 18)
            y = y + 18 + dates:getSize().h + 26
            y = y + pair(c, x, y, w, done(o.forgot_callback), done(o.got_it_callback))
            return y + P.button(c, "overwrite", x, y - 6, w, _("Overwrite"), done(o.update_callback)) + 18 - top
        end }
    return sheet
end

local has_plugin, H = pcall(dofile, dir .. "FernPlugin.lua")
function M.install(plugin)
    if not has_plugin or plugin._fern_vocabulary then return end
    for _i, name in ipairs({ "onShowVocabBuilder", "onSyncVocabBuilder", "onWordLookedUp" }) do
        if not H.get(plugin, name) then return logger.warn("Fern vocabulary: the plugin changed", name) end
    end
    local DB = userpatch.getUpValue(H.get(plugin, "onSyncVocabBuilder"), "DB")
    for _i, name in ipairs({ "selectCount", "select_items", "batchUpdateItems", "remove", "resetProgress", "purge", "selectBooks", "toggleBookFilter",
            "updateBookIdOfWord", "insertNewBook", "changeBookTitle", "hasFilteredBook" }) do
        if not (DB and type(DB[name]) == "function") then return logger.warn("Fern vocabulary: the database changed", name) end
    end
    local stock_show = H.get(plugin, "onShowVocabBuilder")
    local function off() return G_reader_settings:isTrue("kobo_reader_sheets_off") end
    local function settings() return G_reader_settings:readSetting(plugin.settings_key or "vocabulary_builder", { enabled = false, with_context = true }) end
    local looked_up = H.get(plugin, "onWordLookedUp")
    local Word, slot = userpatch.getUpValue(looked_up, "WordInfoDialog")
    if Word then
        userpatch.replaceUpValue(looked_up, slot, setmetatable({ new = function(_class, o)
            if off() or not o.update_callback then return Word:new(o) end
            return M.exists(o)
        end }, { __index = Word }))
    end
    plugin._fern_vocabulary = true
    H.replace(plugin, "onShowVocabBuilder", function(self)
        if off() then return stock_show(self) end
        self.widget = M.page(self, DB, settings())
        UIManager:show(self.widget)
        return true
    end)
end

function M.page(plugin, DB, settings)
    local page
    local ui = plugin.ui
    local api = {} -- one word, as the plugin's dictionary buttons know it

    local function lookup(item, review)
        page.current_lookup_word, page.reviewing = item.word, review
        local closed = review and function() if page.reviewing == review then page.reviewing = nil end end or nil
        ui:handleEvent(Event:new("LookupWord", item.word, true, nil, nil, nil, closed))
    end
    local found -- when each word of a search is due, in the order of the list
    local function words()
        found = nil
        page.reload_time = os.time()
        page.item_table = {}
        for i = 1, DB:selectCount(page) do page.item_table[i] = { callback = lookup } end
    end
    local function item(i)
        if page.item_table[i] and not page.item_table[i].word then DB:select_items(page, i - 1, i) end
        return page.item_table[i]
    end
    local function changed() if not page.canvas.closed then page:refresh() end end
    -- A search is not sorted by due time: its times come from one read.
    local SQ3, location = userpatch.getUpValue(DB.selectCount, "SQ3"), userpatch.getUpValue(DB.selectCount, "db_location")
    local function times()
        if found or not (page.search_text_sql and SQ3 and location) then return found or {} end
        local conn = SQ3.open(location)
        local ok, result = pcall(conn.exec, conn, "SELECT due_time FROM vocabulary INNER JOIN title ON title_id = title.id WHERE word LIKE '" .. page.search_text_sql .. "'")
        conn:close()
        found = {}
        for i, at in ipairs(ok and result and result[1] or {}) do found[i] = tonumber(at) end
        return found
    end
    -- The first word that is due. Only the words before it are read, of a search only that one.
    local function nextDue()
        local later, now = times(), os.time()
        for i = 1, #page.item_table do
            local one = page.item_table[i]
            if one.word or not later[i] or later[i] <= now then one = item(i) end
            if not one.word then
                if not later[i] then return end
            elseif one.due_time <= now then
                return one
            elseif not settings.reverse and not page.search_text_sql and not one.review_time then
                return -- by due time: the rest is later
            end
        end
    end
    -- A review goes on from the answer to its word, and ends when the dictionary window closes without one.
    local function review()
        local one = nextDue()
        if one then lookup(one, { word = one.word }) end
    end
    local function answered(word, got)
        for one in page:vocabItemIter() do
            if one.item.word == word then
                if got then one.item.got_it_callback(one.item) else one.item.forgot_callback(one.item) end
                changed()
                -- The dictionary closes after this; then the next word opens.
                if page.reviewing and page.reviewing.word == word then UIManager:nextTick(function() if not page.canvas.closed then review() end end) end
                return
            end
        end
    end
    local function drop(one)
        one.remove_callback(one)
        for i, other in ipairs(page.item_table) do
            if other == one then
                table.remove(page.item_table, i)
                if found then table.remove(found, i) end
                break
            end
        end
        changed()
    end
    local function reload()
        DB:batchUpdateItems(page.item_table)
        words()
        page.canvas.page = 1
        changed()
    end

    local function titleField(title, text, label, save)
        local InputDialog = require("ui/widget/inputdialog")
        local dialog
        dialog = InputDialog:new{ title = title, input = text or "", input_hint = _("Book title"), buttons = { {
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = label, is_enter_default = true, callback = function()
                local new = dialog:getInputText()
                if new == "" then return end
                if new == text then return UIManager:close(dialog) end
                if save(new) then return UIManager:close(dialog) end
                UIManager:show(require("ui/widget/notification"):new{ text = _("Book title already in use."), timeout = 3 })
            end } } } }
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end
    local function rename(book, done)
        titleField(_("Change book title"), book.name, _("Change title"), function(new)
            if not pcall(DB.changeBookTitle, DB, book.name, new) then return false end
            for _i, one in ipairs(page.item_table) do if one.book_title == book.name then one.book_title = new end end
            book.name = new
            changed()
            done()
            return true
        end)
    end
    local function named(book) return book.name ~= "" and book.name or _("No book") end

    -- The book a word belongs to.
    local function books(one, done)
        local all = DB:selectBooks()
        local sheet
        local function move(book)
            one.book_title = book.name
            DB:updateBookIdOfWord(one.word, book.id)
            UIManager:close(sheet)
            changed()
            done()
        end
        sheet = P.sheet{ title = _("Move to book"), sub = one.word, name = "fern_vocabulary_books", build = function(c, x, y, w, room)
            local h = P.list(c, x, y, w, room, #all + 1, function(i)
                local book = all[i]
                if not book then
                    return { id = "add", icon = "plus", text = _("Add a book"), run = function()
                        titleField(_("Add a book"), nil, _("Add"), function(name)
                            local ok, id = pcall(DB.insertNewBook, DB, name)
                            if ok then move{ name = name, id = id } end
                            return ok
                        end)
                    end }
                end
                return { text = named(book), checked = book.name == one.book_title, run = function() move(book) end,
                    hold = function() rename(book, function() sheet:refresh(); done() end) end }
            end, 108)
            if c.pages > 1 then P.pager(c, x, y + h + 6, w); h = h + 108 end
            return h + 6
        end }
        UIManager:show(sheet)
    end

    local function ask(title, body, label, run)
        W.question{ title = title, consequence = body, primary = W.primary(label, run) }
    end

    local function wordSheet(one)
        local sheet
        local function close() UIManager:close(sheet) end
        local function again() if not sheet.canvas.closed then sheet:refresh() end end
        sheet = P.sheet{ title = one.word, sub = one.book_title, name = "fern_vocabulary_word", build = function(c, x, y, w, room)
            local h = lines(c, x, y, w, one, one.word)
            if one.due_time <= os.time() then
                h = h + pair(c, x, y + h, w, function() one.forgot_callback(one); close(); changed() end,
                    function() one.got_it_callback(one); close(); changed() end)
            end
            local rows = {
                { id = "lookup", icon = "book", text = _("Look up"), run = function() close(); lookup(one) end },
                { id = "book", icon = "library", text = _("Book"), value = one.book_title, chevron = true, value_lines = 1, run = function()
                    books(one, function() sheet.spec.sub = one.book_title; again() end)
                end },
                { id = "copy", icon = "copy", text = _("Copy word"), run = function() Device.input.setClipboardText(one.word); close() end },
                { id = "reset", icon = "refresh", text = _("Reset progress"), run = function()
                    local now = os.time()
                    one.review_count, one.streak_count, one.due_time, one.review_time, one.last_due_time = 0, 0, now, now, nil
                    close(); changed()
                end },
            }
            if one.last_due_time then
                rows[#rows + 1] = { id = "undo", icon = "back", text = _("Undo study status"), run = function()
                    one.streak_count = one.last_streak_count or one.streak_count
                    one.review_count = one.last_review_count or one.review_count
                    one.review_time = one.last_review_time -- nil: the database still has the old state
                    one.due_time = one.last_due_time or one.due_time
                    one.last_streak_count, one.last_review_count, one.last_review_time, one.last_due_time = nil, nil, nil, nil
                    close(); changed()
                end }
            end
            rows[#rows + 1] = { id = "remove", icon = "trash", text = _("Remove word"), run = function()
                ask(_("Remove word?"), one.word .. "\n" .. _("Its review history goes with it."), _("Remove"), function() close(); drop(one) end)
            end }
            local rh = P.rows(c, x, y + h, w, room - h, rows, 1, 108)
            if c.pages > 1 then P.pager(c, x, y + h + rh + 6, w); rh = rh + 108 end
            return h + rh + 6
        end }
        UIManager:show(sheet)
    end

    local function search()
        local InputDialog = require("ui/widget/inputdialog")
        local dialog
        dialog = InputDialog:new{ title = _("Search words"), input = page.search_text or "", input_hint = _("Word, or har* for its start"), buttons = { {
            { text = _("Info"), callback = function()
                W.notice{ title = _("Search words"), text = _("Fern finds every word that contains the text.\nUse * for any letters and ? for one letter: har* finds harbor and harvest.\nSearch for nothing to see all words again.") }
            end },
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Search"), is_enter_default = true, callback = function()
                local text = dialog:getInputText()
                page.search_text = text ~= "" and text or nil
                local sql = text:gsub("'", "''"):gsub("%*", "%%"):gsub("%?", "_")
                page.search_text_sql = text ~= "" and (sql:find("[%%_]") and sql or "%" .. sql .. "%") or nil
                UIManager:close(dialog)
                reload()
            end } } } }
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end

    -- Which books' words are shown. A tap changes it at once.
    local function filter()
        local all = DB:selectBooks()
        local sheet, touched
        local function toggle(list)
            local ids = {}
            for _i, book in ipairs(list) do ids[book.id], book.filter = true, not book.filter end
            if next(ids) then DB:toggleBookFilter(ids); touched = true end
            sheet:refresh()
        end
        local function set(want)
            local list = {}
            for _i, book in ipairs(all) do if book.filter ~= want(book) then list[#list + 1] = book end end
            toggle(list)
        end
        local function more(book)
            local menu
            local function pick(run) return function() UIManager:close(menu); run() end end
            menu = P.choose{ title = named(book), name = "fern_vocabulary_book", rows = {
                { id = "only", icon = "boxcheck", text = _("Select only this book"), run = pick(function() set(function(b) return b == book end) end) },
                { id = "all", icon = "list-checks", text = _("Select all books"), run = pick(function() set(function() return true end) end) },
                { id = "none", icon = "box", text = _("Deselect all books"), run = pick(function() set(function() return false end) end) },
                { id = "rename", icon = "pen", text = _("Change book title"), run = pick(function() rename(book, function() sheet:refresh() end) end) } } }
        end
        sheet = P.sheet{ title = _("Filter books"), sub = _("Hold a book for more"), name = "fern_vocabulary_filter",
            onClose = function() if touched then reload() end end,
            build = function(c, x, y, w, room)
                if #all == 0 then return P.empty(c, x, y, w, 330, { icon = "book", title = _("No books"), text = _("Books come with the words you save.") }) end
                local h = P.list(c, x, y, w, room, #all, function(i)
                    local book = all[i]
                    return { text = named(book), icon = book.filter and "boxcheck" or "box", run = function() toggle({ book }) end, hold = function() more(book) end }
                end, 108)
                if c.pages > 1 then P.pager(c, x, y + h + 6, w); h = h + 108 end
                return h + 6
            end }
        UIManager:show(sheet)
    end

    local function cloud()
        local cs, server, sheet = ui.cloudstorage, settings.server, nil
        local function pick(run) return function() UIManager:close(sheet); run() end end
        local name = server and cs:getServerNameType(server) or _("Not set up")
        local rows = {
            { id = "sync", icon = "sync", text = _("Sync now"), enabled = server ~= nil, run = pick(function() plugin:onSyncVocabBuilder() end) },
            { id = "folder", icon = "folder", text = server and _("Change folder") or _("Choose a folder"), sub = server and cs.getReadablePath(server) or nil, sub_lines = 2,
                run = pick(function()
                    cs:onShowCloudStorageList(function(new)
                        settings.server = new
                        if server and (server.type ~= new.type or server.url ~= new.url or server.address ~= new.address) then os.remove(DB.path .. ".sync") end
                        changed()
                    end)
                end) },
        }
        if server then
            rows[3] = { id = "remove", icon = "trash", text = _("Turn off cloud sync"), run = pick(function()
                settings.server = nil
                os.remove(DB.path .. ".sync")
                changed()
            end) }
        end
        sheet = P.sheet{ title = _("Cloud sync"), sub = name, name = "fern_vocabulary_cloud", build = function(c, x, y, w, room)
            local text = P.text(c, _("Set up the same cloud folder on each device to sync across your devices."), 38, w - 16, 5)
            c:place(text, x + 8, y + 26)
            local top = text:getSize().h + 44
            return top + P.rows(c, x, y + top, w, room - top, rows, 1, 108) + 6
        end }
        UIManager:show(sheet)
    end

    local function menu()
        local sheet
        local function pick(run) return function() UIManager:close(sheet); run() end end
        local function switch(key)
            return function() settings[key] = not settings[key]; sheet:refresh() end
        end
        local function mark(on) return on and "boxcheck" or "box" end
        sheet = P.sheet{ title = _("Vocabulary builder"), name = "fern_vocabulary_menu", build = function(c, x, y, w, room)
            local server = settings.server
            local rows = {
                { id = "enabled", icon = mark(settings.enabled), text = _("Auto add new words"), run = switch("enabled") },
                { id = "context", icon = mark(settings.with_context), text = _("Save context"), sub = _("The words around it"), run = switch("with_context") },
                { id = "reverse", icon = mark(settings.reverse), text = _("Show only words that are due"), sub = _("The last one due comes first"), run = pick(function()
                    settings.reverse = not settings.reverse
                    reload()
                end) },
                { id = "search", icon = "search", text = _("Search words"), chevron = true, run = pick(search) },
                { id = "filter", icon = "list-checks", text = _("Filter books"), value = DB:hasFilteredBook() and _("On") or nil, chevron = true, run = pick(filter) },
                { id = "cloud", icon = "cloud", text = _("Cloud sync"), enabled = ui.cloudstorage ~= nil, value = server and _("On") or _("Off"), chevron = true, run = pick(cloud) },
                { id = "edit", icon = "trash", text = _("Quick deletion"), sub = _("A tap removes a word"), run = pick(function() page.is_edit_mode = true; changed() end) },
                { id = "reset", icon = "refresh", text = _("Reset all progress"), run = function()
                    ask(_("Reset progress of all words?"), _("Every word is due again. The words stay."), _("Reset"), function()
                        DB:resetProgress()
                        UIManager:close(sheet)
                        words() -- what was answered on this page is reset as well
                        changed()
                    end)
                end },
                { id = "clean", icon = "trash", text = _("Remove all words"), run = function()
                    ask(_("Remove all words?"), _("Their review history goes with them."), _("Remove"), function()
                        DB:purge()
                        UIManager:close(sheet)
                        page.item_table, found = {}, nil
                        changed()
                    end)
                end },
            }
            local h = P.rows(c, x, y, w, room, rows, P.landscape() and 2 or 1, 108)
            if c.pages > 1 then P.pager(c, x, y + h + 6, w); h = h + 108 end
            return h + 6
        end, wide = 1400 }
        UIManager:show(sheet)
    end

    local spec = { title = _("Vocabulary builder"), left = { icon = "menu", run = menu }, name = "vocabulary_builder" }
    local function head()
        local count = #page.item_table
        local sub = page.is_edit_mode and { _("Tap a word to remove it") } or count > 0 and { T(N_("1 word", "%1 words", count), count) } or {}
        if page.search_text then sub[#sub + 1] = T(_("Search: %1"), page.search_text) end
        if settings.reverse then sub[#sub + 1] = _("Only words that are due") end
        if DB:hasFilteredBook() then sub[#sub + 1] = _("Filter in effect") end
        spec.sub = table.concat(sub, " · ")
        spec.icons = {}
        if settings.server and ui.cloudstorage then spec.icons[1] = { icon = "sync", id = "sync", run = function() plugin:onSyncVocabBuilder() end } end
        if page.search_text then spec.icons[#spec.icons + 1] = { icon = "search", id = "search", run = search } end
    end
    function spec.build(c, x, y, w, room)
        local items = page and page.item_table or {}
        if #items == 0 then
            local narrowed = page and (page.search_text or settings.reverse or DB:hasFilteredBook())
            P.empty(c, x, y, w, room, narrowed and { icon = "book", title = _("No words here"), text = page.search_text and _("No saved word matches the search.")
                    or settings.reverse and _("Nothing to review now.") or _("The filter hides the other words.") }
                or { icon = "book", title = _("No saved words"), text = _("Words you look up can be saved here.") })
            c.pages = 1
            return
        end
        P.list(c, x, y + 6, w, room - 6, #items, function(i)
            local one = item(i)
            if not one.word then return { text = "" } end
            return { text = one.word, sub = one.book_title, value = M.due(one.due_time), chevron = not page.is_edit_mode, end_icon = page.is_edit_mode and "trash" or nil,
                run = function() if page.is_edit_mode then drop(one) else wordSheet(one) end end, hold = function() lookup(one) end }
        end, 0)
    end
    function spec.footer(c, x, y, w, h)
        if #page.item_table == 0 then return end
        local label = page.is_edit_mode and _("Done") or _("Review now")
        local bw = P.boldTextWidth(c, label, true) + 60
        local due = page.is_edit_mode or nextDue() ~= nil
        P.button(c, "review", x, y + floor((h - 96) / 2), bw, label, function()
            if page.is_edit_mode then page.is_edit_mode = nil; changed() else review() end
        end, { main = true, enabled = due })
        if c.pages > 1 then P.pager(c, x + bw + 30, y + floor((h - 96) / 2), w - bw - 30) end
    end
    spec.onClose = function()
        page.reviewing = nil
        DB:batchUpdateItems(page.item_table)
        if plugin.widget == page then plugin.widget = nil end
    end

    page = { item_table = {}, check_reverse = function() return settings.reverse end }
    words()
    local state = page
    head()
    local shown = P.page(spec)
    for key, value in pairs(state) do shown[key] = value end
    page = shown
    local layout = page.canvas.layout
    page.canvas.layout = function(c) head(); layout(c) end
    page.canvas:layout()
    function page:gotItFromDict(word) answered(word, true) end
    function page:forgotFromDict(word) answered(word, false) end
    function page:vocabItemIter()
        local i = 0
        return function()
            repeat i = i + 1 until not self.item_table[i] or self.item_table[i].word -- the words that were read
            local one = self.item_table[i]
            if one then
                api[one] = api[one] or { item = one }
                return api[one]
            end
        end
    end
    page.reloadItems = reload
    page.onClose = function(self) UIManager:close(self) end
    page.showSearchDialog, page.onShowFilter, page.onShowMenu = search, filter, menu
    local swipe = page.swipe
    function page:swipe(ev)
        if ev.ges == "multiswipe" then
            local ways = ev.multiswipe_directions or ""
            local _s, turns = ways:gsub(" ", "")
            if turns >= 2 and (("east south west north east south west"):find(ways, 1, true) or ("east north west south east north west"):find(ways, 1, true)) then
                reload()
                return true
            end
        elseif ev.ges == "swipe" and ev.direction == "north" then
            filter()
            return true
        end
        return swipe(self, ev)
    end
    return page
end

return M
end
