--[[
Fern's marks: Bookmarks & highlights of the open book, Browse annotations of
all books, one mark's details, the note editor and the full note.

Both lists are one page: a row per mark, grouped by chapter or by book, with
tabs, filters, a search and a selection. A mark goes at once and Undo brings
it back. In the open book every change goes through ReaderBookmark and
ReaderHighlight. In another book it goes to that book's own settings file,
read again right before the change, so nothing saved meanwhile is lost.

A note's text is a draft until Save: Cancel, Back and a tap outside keep it,
under the key 2-fern-reading-annotations.lua gives its passage.
]]
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local loaded, Nav = pcall(function() return package.loaded.fern_navigation or dofile(dir .. "FernNavigation.lua") end)
if not loaded or type(Nav) ~= "table" then return nil end

local Device = require("device")
local Event = require("ui/event")
local UI = require("ui/uimanager")
local logger = require("logger")
local util = require("util")
local T = require("ffi/util").template
local _ = require("gettext")
local Screen = Device.screen
local W = package.loaded.fern_window
local floor, max, min = math.floor, math.max, math.min
local lineHeight = Nav.lineHeight

local M = {}

local KINDS = { { "all", "All" }, { "highlight", "Highlights" }, { "note", "Notes" }, { "bookmark", "Bookmarks" } }

local function helpers() return package.loaded.fern_reading_annotations end
local function pickers() return package.loaded.fern_reading_highlight_pickers end
local function flat(text) return (tostring(text or ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")) end
local function indexOf(list, item)
    for i, value in ipairs(list or {}) do if value == item then return i end end
end
local function count(n, one, many) return n == 1 and _(one) or T(_(many), n) end

local function styles()
    local p = pickers()
    return p and p.STYLES or { { _("Lighten"), "lighten" }, { _("Underline"), "underscore" },
        { _("Strikethrough"), "strikeout" }, { _("Invert"), "invert" } }
end
local function swatch(name)
    local p = pickers()
    return p and p.swatch(name) or { 128, 128, 128 }
end
local function named(list, value)
    for _i, entry in ipairs(list or {}) do if entry[2] == value then return entry[1] end end
    return value
end
local function colors(ui) return ui.highlight and ui.highlight.highlight_colors or {} end

-- ── Changes in the open book ────────────────────────────────────────────
-- As stock's note editor saves (ReaderBookmark:setBookmarkNote).
function M.setNote(ui, item, note)
    local kind = ui.bookmark.getBookmarkType(item)
    ui.highlight:writePdfAnnotation("content", item, note or "")
    item.note = note
    if note then item.is_tmp = nil end
    local after = ui.bookmark.getBookmarkType(item)
    if kind ~= after then
        local added = after == "note" and 1 or -1
        ui:handleEvent(Event:new("AnnotationsModified", { item, nb_highlights_added = -added, nb_notes_added = added }))
    end
    UI:setDirty(ui.dialog, "ui")
end

-- Take the marks (or only their notes) away. Returns what puts them back.
function M.removeHere(ui, list, notes)
    local document, annotations = ui.document, ui.annotation.annotations
    local function still() return ui.document == document and ui.annotation.annotations == annotations end
    if notes then
        local old = {}
        for _i, m in ipairs(list) do
            if m.item.note and indexOf(annotations, m.item) then
                old[#old + 1] = { m.item, m.item.note }
                M.setNote(ui, m.item, nil)
            end
        end
        return function()
            for _i, pair in ipairs(old) do
                if still() and indexOf(annotations, pair[1]) and not pair[1].note then M.setNote(ui, pair[1], pair[2]) end
            end
            return true
        end
    end
    local gone = {}
    for _i, m in ipairs(list) do
        local index = indexOf(annotations, m.item)
        if index then
            ui.bookmark:removeItem(m.item, index)
            -- Stock removeItem announces highlights and notes only. Match
            -- toggleBookmark so thumbnails and the chapter page lose the corner.
            if not m.item.drawer then
                ui:handleEvent(Event:new("AnnotationsModified", { m.item, index_modified = -index }))
            end
            gone[#gone + 1] = m.item
        end
    end
    return function()
        if still() then for _i, item in ipairs(gone) do helpers().restore(ui, item) end end
        return true
    end
end

-- ── Changes in another book ─────────────────────────────────────────────
local function where(pos)
    if type(pos) == "table" then return ("%s:%s:%s"):format(tostring(pos.page), tostring(pos.x), tostring(pos.y)) end
    return tostring(pos)
end
local function identity(item)
    return table.concat({ tostring(item.datetime), tostring(item.drawer), where(item.page), where(item.pos0), where(item.pos1) }, "\0")
end

-- Read this book's settings file, let `change` edit its marks, write it back.
-- Nothing is kept when the file cannot be written.
function M.withBook(book, change)
    local DocSettings = require("docsettings")
    local settings
    if book.is_deleted then settings = DocSettings.openSettingsFile(book.file)
    else settings = DocSettings:open(book.file) end
    local list = settings:readSetting("annotations")
    if type(list) ~= "table" then return nil end
    local result = change(list)
    settings:saveSetting("annotations", list)
    local written
    if book.is_deleted then
        written = util.writeToFile(require("dump")(settings.data, nil, true), book.file, true, true)
    else written = settings:flush() end
    if not written then return nil end
    book.annotations, book.doc_settings = list, settings
    if not book.is_deleted then
        require("ui/widget/booklist").setBookInfoCacheProperty(book.file, "has_annotations", #list > 0)
    end
    return result or true
end

function M.removeThere(book, list, notes)
    local wanted = {}
    for _i, m in ipairs(list) do wanted[identity(m.item)] = true end
    local taken = M.withBook(book, function(annotations)
        local taken = {}
        for i = #annotations, 1, -1 do
            local item = annotations[i]
            if wanted[identity(item)] then
                if notes then
                    if item.note then
                        taken[#taken + 1] = { key = identity(item), note = item.note }
                        item.note = nil
                        item.datetime_updated = os.date("%Y-%m-%d %H:%M:%S")
                    end
                else taken[#taken + 1] = { index = i, item = table.remove(annotations, i) } end
            end
        end
        return taken
    end)
    if not taken then return nil end
    return function()
        return M.withBook(book, function(annotations)
            local present = {}
            for _i, item in ipairs(annotations) do present[identity(item)] = item end
            for i = #taken, 1, -1 do
                local t = taken[i]
                if t.note then
                    local item = present[t.key]
                    if item and not item.note then item.note = t.note end
                elseif not present[identity(t.item)] then
                    table.insert(annotations, min(t.index, #annotations + 1), t.item)
                end
            end
        end)
    end
end

-- ── The list ────────────────────────────────────────────────────────────
-- `src` is one book or many: records(), group(list, m), remove(list, notes).
local List = {}
List.__index = List
M.List = List

function M.list(src)
    return setmetatable({ src = src, ui = src.ui, kind = src.kind or "all", color = src.color, style = src.style,
        types = { highlight = true, note = true, bookmark = true }, sel = {}, known = {} }, List)
end

function List:all()
    self.records = self.records or self.src.records()
    return self.records
end

local function isKind(m, kind)
    if kind == "all" then return true end
    if kind == "note" then return m.item.note ~= nil end
    if kind == "highlight" then return m.item.drawer ~= nil end
    return m.item.drawer == nil
end

function List:found(m)
    if not self.query then return true end
    local key = tostring(self.case) .. self.query
    if m.asked ~= key then
        local text = (m.item.text or "") .. "\u{FFFF}" .. (m.item.note or "") .. "\u{FFFF}" .. (m.item.chapter or "")
        m.asked, m.answer = key, util.stringSearch(text, self.query, self.case) > 0
    end
    return m.answer
end

function List:hits(kind)
    kind = kind or self.kind
    local hits, off = {}, self.src.off
    for _i, m in ipairs(self:all()) do
        local item = m.item
        local typed = self.types[item.drawer and "highlight" or "bookmark"] or item.note and self.types.note
        if isKind(m, kind) and typed and not (off and off(m)) and (not self.color or item.color == self.color)
                and (not self.style or item.drawer == self.style) and (not self.edited or item.text_edited)
                and self:found(m) then hits[#hits + 1] = m end
    end
    return hits
end

function List:narrowed()
    return self.kind ~= "all" or self.color or self.style or self.edited or self.query
        or not (self.types.highlight and self.types.note and self.types.bookmark)
        or self.src.narrowed and self.src.narrowed() or false
end

function List:reset()
    self.kind, self.color, self.style, self.edited, self.query, self.case = "all", nil, nil, nil, nil, nil
    self.types = { highlight = true, note = true, bookmark = true }
    if self.src.reset then self.src.reset() end
end

function List:summary()
    local parts = {}
    if self.query then parts[1] = "“" .. self.query .. "”" end
    if self.color then parts[#parts + 1] = named(colors(self.ui), self.color) end
    if self.style then parts[#parts + 1] = named(styles(), self.style) end
    if self.edited then parts[#parts + 1] = _("Edited text") end
    return parts
end

function List:refresh(changed)
    if changed then self.records = nil end
    if self.view and not self.view.closed then self.view:refresh() end
end

function List:first()
    self.view.page, self.view.anchor = 1, nil
end

-- What just went, and the way back. The list ends above the bar.
function List:offer(text, undo)
    local Undo = helpers() and helpers().undo()
    if not Undo then return self:refresh(true) end
    local above = self.view and not self.view.closed and Screen:getHeight() - 127 - 12 or nil
    self.bar = Undo.show{ text = text, above = above,
        undo = function()
            self.bar = nil
            if not undo() then
                W.notice{ text = _("Could not save the change."), icon = "book-action-warning", timeout = 4 }
            end
            self:refresh(true)
        end,
        -- The tap that closes the bar still belongs to the rows on screen.
        expire = function()
            self.bar = nil
            UI:nextTick(function() self:refresh() end)
        end }
    self:refresh(true)
end

function List:remove(list, notes)
    if #list == 0 then return end
    local with_notes = 0
    for _i, m in ipairs(list) do if m.item.note then with_notes = with_notes + 1 end end
    local text
    if notes then text = with_notes > 1 and T(_("%1 notes deleted"), with_notes) or _("Note deleted")
    elseif #list > 1 then text = T(_("%1 marks removed"), #list)
    else text = list[1].item.drawer and _("Highlight deleted") or _("Bookmark removed") end
    self.sel, self.pick = {}, nil
    local undo = self.src.remove(list, notes)
    if undo then return self:offer(text, undo) end
    self:refresh(true)
    W.notice{ text = _("Could not save the change."), icon = "book-action-warning", timeout = 4 }
end

-- A row: the color or the bookmark sign, the text, its note and the page.
function List:row(v, m, x, w, room)
    local item, pick = m.item, self.pick
    local size = self.src.size or 38
    local cap = self.src.lines or self.src.least and max(1, floor((self.src.least - 39) / lineHeight(size))) or 2
    -- What was measured outlives the list's records, also in a closed book,
    -- where a removal reads every mark again.
    local place = m.book and m.book.file .. "\0" .. identity(item) or m.id
    local known = self.known[place]
    if not known or known.from ~= item.text or known.said ~= item.note or known.page ~= m.page then
        known = { from = item.text, said = item.note, page = m.page,
            text = item.drawer and flat(item.text) or _("Bookmark"), note = item.note and flat(item.note) }
        self.known[place] = known
    end
    local text, note = known.text, known.note
    local side = pick and 76 or item.drawer and 40 or 70
    local key = side .. ":" .. w
    local fit = known[key]
    if not fit then
        local nw = v:numberWidth(m.page, 33) + 6
        fit = { nw = nw, tw = w - 16 - side - nw - 26 }
        fit.lines = v:lines(text, size, fit.tw, cap)
        fit.notes = note and v:lines(note, 33, fit.tw - 50, cap) or 0
        fit.h = fit.lines * lineHeight(size) + (note and fit.notes * lineHeight(33) + 6 or 0)
        known[key] = fit
    end
    -- An oversized first row has no following page to move to. Keep whole
    -- lines of each preview above the footer, leaving the cached fit intact.
    if fit.h + 39 > room then
        local th, nh = lineHeight(size), lineHeight(33)
        local available = room - 39 - (note and 6 or 0)
        local lines = min(fit.lines, max(1, floor((available - (note and nh or 0)) / th)))
        local notes = min(fit.notes, max(1, floor((available - lines * th) / nh)))
        fit = { tw = fit.tw, nw = fit.nw, lines = lines, notes = notes,
            h = lines * th + (note and notes * nh + 6 or 0) }
    end
    local height = min(room, max(fit.h + 39, 89, self.src.least or 0))
    return { id = m.id, height = height, current = m.start, draw = function(y)
        local h = height - 3
        local top = y + (h - fit.h) / 2
        if pick then v:icon(self.sel[m.id] and "boxcheck" or "box", 50, x + 8, y + (h - 50) / 2, "accent")
        elseif item.drawer then v:swatch(swatch(item.color or "gray"), x + 8, y + 18, 14, h - 36, 7)
        else v:icon("mark", 44, x + 8, y + (h - 44) / 2, "accent") end
        local left = x + 8 + side
        v:place(v:box(text, size, fit.tw, { lines = fit.lines }), left, top)
        if note then
            local ny = top + fit.lines * lineHeight(size) + 6
            v:icon("sheet-note", 36, left, ny + (lineHeight(33) - 36) / 2, "accent")
            v:place(v:box(note, 33, fit.tw - 50, { fg = "muted", lines = fit.notes }), left + 50, ny)
        end
        v:place(v:box(m.page, 33, fit.nw, { align = "right", fg = "muted", lines = 1 }), x + w - 8 - fit.nw, top)
        v:rect(x, y + height - 3, w, 3, "rule")
        v:target(m.id, x, y, w, height, function()
            if not self.pick then return self:details(m) end
            self.sel[m.id] = not self.sel[m.id] or nil
            v:refresh()
        end)
    end }
end

function List:show()
    local src = self.src
    local function selected()
        local list = {}
        for _i, m in ipairs(self:hits()) do if self.sel[m.id] then list[#list + 1] = m end end
        return list
    end
    self.selected = selected
    local function leaveSelection()
        if not self.pick then return false end
        self.pick, self.sel = nil, {}
        self:refresh()
        return true
    end
    self.view = Nav.page{
        title = function() return self.pick and T(_("Selected: %1"), #selected()) or src.title end,
        subtitle = function() return not self.pick and src.subtitle(self) or nil end,
        left = function()
            if self.pick then return { id = "back", icon = "back", run = leaveSelection } end
            if src.menu then return { id = "menu", icon = "menu", run = function() src.menu(self) end } end
        end,
        leave = leaveSelection,
        tabs = function(v, x, y, w)
            if self.pick or #self:all() == 0 then return 0 end
            local tabs = {}
            for i, kind in ipairs(KINDS) do tabs[i] = { kind[1], _(kind[2]) .. " " .. #self:hits(kind[1]) } end
            return 28 + v:segments(tabs, self.kind, x, y + 22, w, function(kind)
                self.kind = kind
                self:first()
                self:refresh()
            end)
        end,
        list = function(v, x, w, room)
            local rows, heads = {}, {}
            local hits = self:hits()
            for i, m in ipairs(hits) do
                local head
                if m.group then
                    head = heads[m.group] or src.head(self, v, m, hits, x, w)
                    heads[m.group] = head
                end
                rows[i] = self:row(v, m, x, w, room - (head and head.height or 0))
                rows[i].group = head
            end
            if #self:all() == 0 then return rows, { "mark", src.none[1], src.none[2] } end
            return rows, { "search", _("No results."), not self.query and _("No mark has this filter.") or nil }
        end,
        reserve = function()
            local bar = self.bar
            return bar and not bar.closing and bar.dimen and bar.dimen.y - 12 or nil
        end,
        footer = function()
            if #self:all() == 0 then return nil end
            if self.pick then
                local any = #selected() > 0
                return { left = { { label = any and _("Deselect all") or _("Select all"), id = "all", run = function()
                    self.sel = {}
                    if not any then for _i, m in ipairs(self:hits()) do self.sel[m.id] = true end end
                    self:refresh()
                end } }, right = { { label = _("Remove…"), id = "remove", icon = "trash", primary = true,
                    enabled = any and not self:locked(), run = function() self:askRemove(selected()) end } } }
            end
            local left = {
                { label = _("Filter"), id = "filter", icon = "filter", run = function() src.filter(self) end },
                { label = _("Search"), id = "search", icon = "search", run = function() self:search() end },
            }
            if #self:hits() > 0 then
                left[3] = { label = _("Select"), id = "select", icon = "list-checks", run = function() self:select() end }
                return { left = left }
            end
            return { left = left, right = { { label = _("Reset all filters"), id = "reset", primary = true, run = function()
                self:reset()
                self:first()
                self:refresh()
            end } } }
        end,
        onClose = function(reason)
            if self.bar and helpers().undo() then helpers().undo().dismiss() end
            if src.onClose then src.onClose(self, reason) end
        end,
    }
    return self.view
end

-- Stock removes nothing while a selection is being extended: the marks around
-- it are counted by place.
function List:locked(book)
    return (not self.src.many or book and book.is_current_file)
        and self.ui.highlight and self.ui.highlight.select_mode and true or false
end

function List:select()
    self.pick, self.sel = true, {}
    self:refresh()
end

function List:askRemove(list, back)
    local locked = false
    local marks, saved, notes, books, seen = 0, 0, 0, 0, {}
    for _i, m in ipairs(list) do
        if self:locked(m.book) then locked = true end
        if m.item.drawer then marks = marks + 1 else saved = saved + 1 end
        if m.item.note then notes = notes + 1 end
        if m.book and not seen[m.book] then seen[m.book], books = true, books + 1 end
    end
    local parts, one = {}, #list == 1
    if marks > 0 then parts[#parts + 1] = count(marks, "1 highlight", "%1 highlights") end
    if saved > 0 then parts[#parts + 1] = count(saved, "1 bookmark", "%1 bookmarks") end
    if books > 1 then parts[#parts + 1] = T(_("%1 books"), books) end
    local mark = one and list[1].item.drawer
    -- A closed PDF keeps the highlights that were written into it.
    local stay = 0
    for _i, m in ipairs(list) do if m.item.drawer and self.src.written and self.src.written(m.book) then stay = stay + 1 end end
    local sub = notes == 0 and _("The text of the book does not change.") or one and _("Its note goes too.") or _("Their notes go too.")
    if stay > 0 then
        sub = sub .. " " .. (one and _("The highlight stays visible in the PDF.") or _("Highlights written into a PDF stay visible there."))
    end
    local view
    view = Nav.window{ title = one and _("Remove from this mark") or _("Remove from selected marks"),
        subtitle = table.concat(parts, " · "), close = false, back = back,
        list = function(v, x, w)
            return {
                v:row({ id = "notes", icon = "sheet-note", enabled = notes > 0,
                    text = notes > 1 and T(_("Delete %1 notes"), notes) or _("Delete the note text"),
                    sub = notes == 0 and _("No note text here.") or one and (mark and _("The highlight stays.") or _("The bookmark stays."))
                        or _("The highlights and bookmarks stay."),
                    run = v:after(function() self:remove(list, true) end) }, x, w),
                v:row({ id = "marks", icon = "trash", rule = false, enabled = not locked,
                    text = not one and T(_("Remove %1 marks"), #list) or mark and _("Remove the highlight") or _("Remove the bookmark"),
                    sub = sub, run = v:after(function() self:remove(list) end) }, x, w),
            }
        end,
        footer = { { { label = _("Cancel"), id = "cancel", run = function() view:onBack() end } } } }
    return view
end

-- ── Search ──────────────────────────────────────────────────────────────
function List:search(done)
    local quiet = package.loaded.fern_dialogs_quiet
    local drafts = quiet and quiet.drafts or {}
    local key = self.src.search_key
    local types = { highlight = self.types.highlight, note = self.types.note, bookmark = self.types.bookmark }
    local case = self.case
    local one = not self.src.many
    local draft = key and drafts[key]
    local view, ready
    local function can(text)
        return one and (types.highlight or types.note or types.bookmark) and true or not one and util.trim(text) ~= ""
    end
    local function find()
        local text = util.trim(view:text("query"))
        if not can(text) then return end
        view:close("set")
        if key then drafts[key] = nil end
        self.query, self.case, self.types = text ~= "" and text or nil, case, types
        if done then return done() end
        self:first()
        self:refresh()
    end
    local checks = { { "highlight", _("Highlights") }, { "note", _("Notes") }, { "bookmark", _("Bookmarks") }, { "case", _("Case sensitive") } }
    if not one then checks = { checks[4] } end
    local start = type(draft) == "table" and draft.text or self.query or ""
    ready = can(start)
    view = Nav.window{ title = _("Search bookmarks"), close = false, keyboard = "query",
        cancel = function()
            if key then
                local text = view.kept
                drafts[key] = text and text ~= "" and { text = text, from = "" } or nil
            end
        end,
        leave = function(v) v.kept = v:text("query") end,
        body = function(v, x, y, w)
            v:field("query", { text = start, hint = one and _("Search bookmarks") or _("Text"), enter = find, changed = function(text)
                local now = can(text)
                if now ~= ready then ready = now; v:refresh() end
            end }, x, y + 24, w, 96)
            local across = Nav.landscape() and #checks or 1
            local each = floor(w / across)
            for i, check in ipairs(checks) do
                local value
                if check[1] == "case" then value = case and true or false else value = types[check[1]] end
                v:row({ id = "check:" .. check[1], text = check[2], check = value, rule = false, min = 88, run = function()
                    if check[1] == "case" then case = not case or nil else types[check[1]] = not types[check[1]] end
                    ready = can(v:text("query"))
                    v:refresh()
                end }, x + (i - 1) % across * each, each - 10).draw(y + 134 + floor((i - 1) / across) * 88)
            end
            return 134 + math.ceil(#checks / across) * 88 + 6
        end,
        footer = function(v)
            return { { Nav.cancel(function() return v end), { label = _("Search"), id = "find", primary = true, enabled = ready, run = find } } }
        end }
    return view
end

-- ── One mark ────────────────────────────────────────────────────────────
function List:details(m)
    local list = self:hits()
    local at
    for i, other in ipairs(list) do if other.id == m.id then at = i end end
    if not at then list, at = { m }, 1 end
    local function now() return list[at] end
    local function again() return self:details(now()) end
    local many = self.src.many
    local view
    view = Nav.window{ page = at, turned = function(_v, to) at = to end,
        title = function()
            local item = now().item
            return not item.drawer and _("Bookmark") or item.note and _("Note") or _("Highlight")
        end,
        icon = function()
            local item = now().item
            return not item.drawer and "mark" or item.note and "sheet-note" or "pen"
        end,
        subtitle = function()
            local mark = now()
            local place = many and mark.book.doc_props.display_title or mark.item.chapter
            local page = T(_("Page %1"), mark.page)
            return place and place ~= "" and place .. " · " .. page or page
        end,
        body = function(v, x, y, w, room)
            v.page, v.pages = at, #list
            local item = now().item
            local top = y + 30
            local bottom = (item.drawer and 62 or 0) + (#list > 1 and 102 or 0)
            local free = room - bottom - 56
            local text = item.drawer and util.trim(item.text or "") or _("The whole page is marked.")
            local style, size = item.drawer and "italic" or nil, item.drawer and 42 or 38
            local tw = w - 16 - (item.drawer and 40 or 0)
            local qh, nh = lineHeight(size, style), lineHeight(38)
            -- One line more than there is room for is enough to know.
            local ql = v:lines(text, size, tw, max(1, floor(free / qh)) + 1, style)
            local nl = item.note and v:lines(item.note, 38, w - 52, max(1, floor(free / nh)) + 1) or 0
            local function used() return ql * qh + (nl > 0 and nl * nh + 44 + 30 or 0) end
            local cut = used() > free
            if cut then
                free = free - 76
                if nl > 0 then nl = max(1, min(nl, floor((free - min(ql, 3) * qh - 74) / nh))) end
                ql = max(1, min(ql, floor((free - (nl > 0 and nl * nh + 74 or 0)) / qh)))
            end
            local h = ql * qh
            if item.drawer then v:swatch(swatch(item.color or "gray"), x + 8, top, 14, h, 7) end
            v:place(v:box(text, size, tw, { style = style, lines = ql }), x + 8 + (item.drawer and 40 or 0), top)
            top = top + h + 26
            if nl > 0 then
                v:rect(x, top, w, nl * nh + 44, "warning", 16)
                v:place(v:box(item.note, 38, w - 52, { bg = "warning", lines = nl }), x + 26, top + 22)
                top = top + nl * nh + 44 + 26
            end
            if cut then
                local label = v:box(_("Read all"), 35, w - 16, { bold = true, fg = "accent", align = "right", lines = 1 })
                v:place(label, x + 8, top - 6)
                v:target("read", x, top - 20, w, 76, v:after(function()
                    M.readAll{ title = item.note and _("Note") or _("Highlight"), quote = item.drawer and text or nil, note = item.note, back = again }
                end))
                top = top + 56
            end
            if item.drawer then
                local parts = { item.color and named(colors(self.ui), item.color) or nil }
                parts[#parts + 1] = named(styles(), item.drawer)
                if item.text_edited then parts[#parts + 1] = _("Edited text") end
                if item.datetime then parts[#parts + 1] = item.datetime:sub(1, 10) end
                v:rect(x - 32, top, w + 64, 3, "rule")
                v:place(v:box(table.concat(parts, " · "), 32, w - 16, { fg = "muted", lines = 1 }), x + 8, top + 15)
                top = top + 62
            end
            if #list > 1 then
                v:rect(x - 32, top, w + 64, 3, "rule")
                v:pager(x, top + 3, w, 96)
                top = top + 102
            end
            return top - y
        end,
        footer = function(v)
            local mark = now()
            if many then
                return { { { label = _("Remove…"), id = "remove", icon = "trash", run = v:after(function() self:askRemove({ now() }, again) end) },
                    { label = _("View in book"), id = "go", primary = true, enabled = not mark.book.is_deleted, run = v:after(function() self.src.go(self, now()) end) } } }
            end
            return { {
                { label = mark.item.note and _("Edit note") or _("Add note"), id = "note", icon = "sheet-note", run = v:after(function()
                    M.note(self.ui, now().item, { done = function() self:refresh(true); again() end, cancelled = again, list = self })
                end) },
                { label = _("More actions"), id = "more", icon = "ellipsis", run = v:after(function() self:more(now(), again) end) },
            }, { { label = _("Go to bookmark"), id = "go", primary = true, run = v:after(function()
                if self.view then self.view:close("jump") end
                self.ui.link:addCurrentLocationToStack()
                self.ui.bookmark:gotoBookmark(now().item.page, now().item.pos0)
            end) } } }
        end }
    return view
end

function List:more(m, back)
    local item = m.item
    local view
    view = Nav.window{ title = _("More actions"), left = { id = "back", icon = "back", run = function() view:onBack() end }, back = back,
        list = function(v, x, w)
            local rows = {}
            local function row(o) rows[#rows + 1] = v:row(o, x, w) end
            if item.drawer then
                row{ id = "text", text = _("Edit text"), icon = "note", run = v:after(function()
                    M.text(self.ui, item, { done = function() self:refresh(true); back() end, cancelled = back })
                end) }
                row{ id = "reset", text = _("Reset text"), icon = "refresh", enabled = item.text_edited and true or false, run = v:after(function()
                    self.ui.bookmark:setHighlightedText(indexOf(self.ui.annotation.annotations, item), nil, function() end)
                    self:refresh(true)
                    back()
                end) }
            end
            row{ id = "delnote", text = _("Delete the note text"), icon = "sheet-note", enabled = item.note ~= nil,
                sub = not item.note and _("No note text here.") or item.drawer and _("The highlight stays.") or _("The bookmark stays."),
                run = v:after(function() self:remove({ m }, true) end) }
            row{ id = "remove", text = item.drawer and _("Remove the highlight") or _("Remove the bookmark"), icon = "trash", rule = false,
                enabled = not self:locked(), sub = item.note and _("Its note goes too.") or _("The text of the book does not change."),
                run = v:after(function() self:remove({ m }) end) }
            return rows
        end }
    return view
end

-- A whole note to read, page by page.
function M.readAll(o)
    local view
    view = Nav.window{ title = o.title or _("Note"), back = o.back, pad = true,
        left = o.back and { id = "back", icon = "back", run = function() view:onBack() end } or nil,
        list = function(v, x, w)
            local rows = o.quote and v:paragraphs(o.quote, x, w, nil, { style = "italic", fg = "muted" }) or {}
            for _i, row in ipairs(o.note and v:paragraphs(o.note, x, w, nil, { style = "reading", size = 42, blanks = true }) or {}) do rows[#rows + 1] = row end
            return rows
        end,
        footer = function(v)
            local line = {}
            if Device:hasClipboard() then
                line[1] = { label = _("Copy"), id = "copy", icon = "copy", run = function()
                    Device.input.setClipboardText(o.note or o.quote)
                    W.notice{ text = _("Copied"), timeout = 2, parent = v }
                end }
            end
            if o.edit then line[#line + 1] = { label = _("Edit note"), id = "edit", icon = "sheet-note", primary = true, run = v:after(o.edit) } end
            return #line > 0 and { line } or {}
        end }
    return view
end

-- ── Writing ─────────────────────────────────────────────────────────────
local own_drafts = {}
local function draftTable()
    local quiet = package.loaded.fern_dialogs_quiet
    return quiet and quiet.drafts or own_drafts
end
local function added(text, more)
    text = text:gsub("%s+$", "")
    return text == "" and more or text .. "\n\n" .. more
end

-- The window both editors are. o: title, subtitle, from, key, tools, extra(v),
-- save(text), cancelled, required, line (a word before "Not saved yet").
local function editor(o)
    local drafts = draftTable()
    local view
    local text = o.text
    local dirty = text ~= o.from
    local blank = util.trim(text) == ""
    local line, line_icon = o.line, o.line_icon
    local lines
    local function keep(now)
        if now ~= o.from then
            -- A translation handed in and cancelled leaves the earlier draft.
            if not (o.handed and now == o.text) then drafts[o.key] = { text = now, from = o.from } end
        else drafts[o.key] = nil end
    end
    view = Nav.window{ title = o.title, subtitle = o.subtitle, tools = o.tools and o.tools(function() return view end, keep) or nil,
        close = false, keyboard = "note",
        leave = function(v) v.kept = v:text("note") end,
        cancel = function()
            keep(view.kept)
            if o.cancelled then o.cancelled() end
        end,
        body = function(v, x, y, w, room)
            local top = y + 22
            if dirty then
                local words = (line and _(line) .. " " or "") .. _("Not saved yet. Cancel keeps this draft.")
                local box = v:box(words, 33, w - 60, { fg = "muted", lines = 2 })
                v:icon(line_icon or "sheet-note", 36, x + 4, top, "accent")
                v:place(box, x + 54, top)
                top = top + box:getSize().h + 16
            end
            local step = Nav.fieldLine(38)
            lines = lines or max(3, v:lines(text, 38, w - 40, 9))
            local h = min(lines, Nav.landscape() and 3 or 9) * step + 36
            h = max(2 * step + 36, min(h, room - (top - y) - 16))
            v:field("note", { text = text, hint = o.hint, changed = function(now)
                local was_dirty, was_blank = dirty, blank
                dirty, blank = now ~= o.from, util.trim(now) == ""
                if dirty ~= was_dirty or o.required and blank ~= was_blank then v:refresh() end
            end }, x, top, w, h)
            return top + h + 6 - y
        end,
        footer = function(v)
            local buttons = {}
            if dirty then
                buttons[1] = { label = _("Discard draft"), id = "discard", run = function()
                    drafts[o.key] = nil
                    line, line_icon, o.handed = nil, nil, nil
                    dirty, blank = false, util.trim(o.from) == ""
                    v:setText("note", o.from)
                    v:refresh()
                end }
            end
            buttons[#buttons + 1] = Nav.cancel(function() return v end)
            buttons[#buttons + 1] = { label = _("Save"), id = "save", primary = true, enabled = not (o.required and blank), run = function()
                local now = util.trim(v:text("note"))
                drafts[o.key] = nil
                v:close("save")
                o.save(now)
            end }
            return { buttons }
        end }
    return view
end

local function place(ui, item)
    local page = T(_("Page %1"), ui.bookmark:getBookmarkPageString(item.page))
    return item.chapter and item.chapter ~= "" and item.chapter .. " · " .. page or page
end

-- Add or edit a note. o: is_new, handed (a translation to add), done,
-- cancelled, list (the list whose Undo bar this is), state (back from a window).
function M.note(ui, item, o)
    local from = item.note or ""
    local key = helpers().noteKey(ui, item)
    local draft = draftTable()[key]
    local text, line, icon = from, nil, nil
    if type(draft) == "table" and type(draft.text) == "string" and (draft.from or "") == from and draft.text ~= from then
        text, line = draft.text, "Draft from before."
    end
    if o.state then text, line, icon = o.state.text, o.state.added and "Translation added below." or nil, o.state.added and "check" or nil end
    if o.handed and o.handed ~= "" then text, line, icon = added(text, o.handed), "Translation added below.", "check" end
    local function saved(now)
        local note = now ~= "" and now or nil
        local before = item.note
        if o.commit then
            item.note = note
            if not o.commit() then return end
        elseif note ~= before then
            M.setNote(ui, item, note)
        end
        if before and not note then
            local document = ui.document
            local list = o.list or M.list(M.book(ui))
            if o.done then o.done() end
            return list:offer(_("Note deleted"), function()
                if ui.document == document and indexOf(ui.annotation.annotations, item) and not item.note then M.setNote(ui, item, before) end
                return true
            end)
        end
        if o.done then o.done() end
    end
    return editor{ title = from ~= "" and _("Edit note") or _("Add note"), subtitle = place(ui, item), from = from, text = text, key = key,
        line = line, line_icon = icon, handed = o.handed, hint = _("Note"), save = saved, cancelled = o.cancelled,
        tools = function(view, keep)
            local tools = {}
            if ui.dictionary then
                -- The editor stays open under the lookup, text and cursor too.
                tools[1] = { id = "look", icon = "book", run = function()
                    view():hideKeyboard()
                    ui.dictionary:onShowDictionaryLookup()
                end }
            end
            if item.drawer and item.text and item.text ~= "" then
                tools[#tools + 1] = { id = "translate", icon = "language", run = function()
                    local now = view():text("note")
                    keep(now)
                    view():close("swap")
                    local function back(translation)
                        return M.note(ui, item, { is_new = o.is_new, commit = o.commit, done = o.done, cancelled = o.cancelled, list = o.list,
                            state = { text = translation and added(now, translation) or now, added = translation ~= nil } })
                    end
                    M.translate(item.text, function() back() end, back)
                end }
                -- Stock's Paste: the highlighted text, into the note.
                tools[#tools + 1] = { id = "paste", icon = "copy", run = function()
                    local field = view().inputs.note.input
                    field:addChars(item.text)
                end }
            end
            return tools
        end }
end

function M.text(ui, item, o)
    local from = item.text or ""
    local key = "text\0" .. helpers().noteKey(ui, item)
    local draft = draftTable()[key]
    local kept = type(draft) == "table" and draft.from == from and draft.text ~= from
    return editor{ title = _("Edit text"), subtitle = place(ui, item), from = from, text = kept and draft.text or from, key = key,
        line = kept and "Draft from before." or nil, hint = _("Text"), required = true, cancelled = o.cancelled,
        save = function(now)
            if now ~= from then
                ui.bookmark:setHighlightedText(indexOf(ui.annotation.annotations, item), now, function() end)
            end
            if o.done then o.done() end
        end }
end

-- ── Translation for a note ──────────────────────────────────────────────
function M.translate(text, back, add)
    local Translator = require("ui/translator")
    local NetworkMgr = require("ui/network/manager")
    local target, source = Translator:getTargetLanguage(), Translator:getSourceLanguage()
    local run
    local function direction(from)
        return Translator:getLanguageName(from or source, _("Automatic")) .. " → " .. Translator:getLanguageName(target, "?")
    end
    local function failed(title)
        local view
        view = Nav.window{ title = _("Translation"), icon = "book-action-warning", subtitle = direction(), close = false, back = back, pad = true,
            list = function(v, x, w)
                local rows = v:paragraphs(text, x, w, nil, { style = "italic", fg = "muted" })
                for _i, part in ipairs({ { title, "bold" }, { title == _("No connection")
                        and _("Your note is safe. Connect to Wi-Fi and try again.") or _("Your note is safe. Try again.") } }) do
                    for _j, row in ipairs(v:paragraphs(part[1], x, w, nil, { style = part[2] })) do rows[#rows + 1] = row end
                end
                return rows
            end,
            footer = { { { label = _("Back to note"), id = "back", run = function() view:onBack() end },
                { label = _("Retry"), id = "retry", primary = true, run = function()
                    -- Wi-Fi turns on as the reader's own setting says.
                    if NetworkMgr:willRerunWhenOnline(function() if not view.closed then view:after(run)() end end) then return end
                    view:after(run)()
                end } } } }
        return view
    end
    local function shown(result, from)
        local view
        view = Nav.window{ title = _("Translation"), subtitle = direction(from), close = false, back = back, pad = true,
            list = function(v, x, w)
                local rows = v:paragraphs(text, x, w, nil, { style = "italic", fg = "muted" })
                for _i, row in ipairs(v:paragraphs(result, x, w, nil, { size = 44 })) do rows[#rows + 1] = row end
                return rows
            end,
            footer = { { { label = _("Back to note"), id = "back", run = function() view:onBack() end },
                { label = _("Add to note"), id = "add", primary = true, icon = "sheet-note", run = function() view:after(function() add(result) end)() end } } } }
        return view
    end
    run = function()
        if not NetworkMgr:isOnline() then return failed(_("No connection")) end
        local Trapper = require("ui/trapper")
        Trapper:wrap(function()
            local completed, result = Trapper:dismissableRunInSubprocess(function()
                return Translator:loadPage(text, target, source)
            end, _("Querying translation service…"))
            if not completed then return back() end
            local parts = {}
            if type(result) == "table" and type(result[1]) == "table" then
                for _i, r in ipairs(result[1]) do if type(r[1]) == "string" then parts[#parts + 1] = r[1] end end
            end
            if #parts == 0 then return failed(_("Translation failed.")) end
            shown(table.concat(parts, " "), type(result[3]) == "string" and result[3] or nil)
        end)
    end
    return run()
end

-- ── Bookmarks & highlights ──────────────────────────────────────────────
-- The rows follow stock's order settings (page or date, and reversed).
local function ordered(list, date, reverse)
    local copy = {}
    for i, m in ipairs(list) do copy[i] = m; m.order = i end
    table.sort(copy, function(a, b)
        if date and (a.item.datetime or "") ~= (b.item.datetime or "") then
            if reverse then return (a.item.datetime or "") > (b.item.datetime or "") end
            return (a.item.datetime or "") < (b.item.datetime or "")
        end
        if reverse then return a.order > b.order end
        return a.order < b.order
    end)
    return copy
end

local ids, next_id = setmetatable({}, { __mode = "k" }), 0
local function idOf(item)
    if not ids[item] then
        next_id = next_id + 1
        ids[item] = "mark:" .. next_id
    end
    return ids[item]
end

-- The number of rows and the font size stock copies when the first book opens are no choice.
function M.noteStart(class) return Nav.noteStart(class, "bookmarks_items") end

local function listSettings(src)
    local per_page, size = Nav.chosenRows("bookmarks_items")
    src.size = size and Screen:scaleBySize(size) or nil
    src.lines = G_reader_settings:readSetting("bookmarks_items_max_lines")
    -- Marks per page counts only without a number of lines, as in stock.
    src.least = per_page and not src.lines and floor((Screen:getHeight() - 400) / per_page) or nil
    src.date = G_reader_settings:readSetting("bookmarks_items_sorting") == "date"
    src.reverse = G_reader_settings:isTrue("bookmarks_items_reverse_sorting")
    return src
end

function M.book(ui)
    local bookmark = ui.bookmark
    local file = ui.document.file or ""
    local src = listSettings{ ui = ui, title = _("Bookmarks & highlights"), search_key = "bookmark-search\0" .. file,
        none = { _("No marks yet"), _("Hold a word or a passage to save it here.") } }
    function src.records()
        local list = {}
        local here = bookmark:getBookmarkPageNumber({ page = bookmark:getCurrentPageNumber() })
        local start
        for i, item in ipairs(ui.annotation.annotations) do
            local group = src.date and (item.datetime or ""):sub(1, 10) or item.chapter
            list[i] = { id = idOf(item), item = item, page = bookmark:getBookmarkPageString(item.page), group = group ~= "" and group or nil }
            if (bookmark:getBookmarkPageNumber(item) or 0) <= here then start = list[i] end
        end
        -- The list opens where the reader is.
        if start then start.start = true end
        return ordered(list, src.date, src.reverse)
    end
    function src.subtitle(list)
        local parts = list:summary()
        return #parts > 0 and table.concat(parts, " · ") or Nav.bookTitle(ui)
    end
    function src.head(_list, v, m, _hits, x, w) return v:section(m.group, x, w) end
    function src.remove(list, notes) return M.removeHere(ui, list, notes) end
    function src.filter(list)
        Nav.window{ title = _("Filter"), body = function(v, x, y, w)
            local function chips(title, entries, field, top)
                local head = v:section(title, x, w)
                head.draw(top)
                local out = {}
                for i, entry in ipairs(entries) do
                    out[i] = { id = field .. ":" .. entry[2], label = entry[1], on = list[field] == entry[2],
                        color = field == "color" and swatch(entry[2]) or nil, run = function()
                            list[field] = list[field] ~= entry[2] and entry[2] or nil
                            list:first()
                            list:refresh()
                            v:refresh()
                        end }
                end
                return head.height + v:chips(out, x, top + head.height, w)
            end
            local h = chips(_("Color"), colors(ui), "color", y)
            h = h + chips(_("Style"), styles(), "style", y + h) + 18
            v:row({ id = "edited", text = _("Edited text"), check = list.edited and true or false, rule = false, min = 88, run = function()
                list.edited = not list.edited or nil
                list:first()
                list:refresh()
                v:refresh()
            end }, x, w).draw(y + h)
            return h + 88
        end, footer = function(v)
            return { { { label = _("Reset all filters"), id = "reset", enabled = list:narrowed() and true or false, run = function()
                list:reset()
                list:first()
                list:refresh()
                v:refresh()
            end }, { label = T(_("Show %1"), #list:hits()), id = "show", primary = true, run = function() v:close("set") end } } }
        end }
    end
    function src.menu(list)
        local all = list:all()
        local none = #all == 0
        local now, latest
        for _i, m in ipairs(all) do if m.start then now = m end end
        now = now or all[1]
        local item = not none and bookmark:getLatestBookmark()
        for _i, m in ipairs(all) do if m.item == item then latest = m end end
        latest = latest or now
        local is_pdf = ui.document.is_pdf and ui.document.getEmbeddedAnnotations
        local can_import = is_pdf and ui.document.configurable.text_wrap == 0 or false
        Nav.window{ title = _("Bookmarks & highlights"), list = function(v, x, w)
            local function open(m)
                return v:after(function()
                    list:reset()
                    list.view.anchor, list.view.placed = m.id, true
                    list:refresh()
                    list:details(m)
                end)
            end
            local sub = none and _("No marks yet") or nil
            return {
                v:row({ id = "select", text = _("Select bookmarks"), icon = "list-checks", enabled = not none, run = v:after(function() list:select() end) }, x, w),
                v:row({ id = "search", text = _("Search bookmarks"), icon = "search", enabled = not none, run = v:after(function() list:search() end) }, x, w),
                v:row({ id = "current", text = _("Current page"), icon = "pages", enabled = not none, sub = sub,
                    value = now and T(_("Page %1"), now.page), run = now and open(now) or function() end }, x, w),
                v:row({ id = "latest", text = _("Latest bookmark"), icon = "mark", enabled = not none, sub = sub,
                    value = latest and T(_("Page %1"), latest.page), run = latest and open(latest) or function() end }, x, w),
                v:row({ id = "import", text = _("Import embedded annotations"), icon = "download", enabled = can_import,
                    sub = not can_import and _("Only in a PDF, with Reflow off.") or nil, run = v:after(function()
                        M.import(ui)
                        list:refresh(true)
                    end) }, x, w),
                v:row({ id = "export", text = _("Export annotations"), icon = "upload", enabled = not none, rule = false,
                    run = v:after(function() ui.annotation:onExportAnnotations() end) }, x, w),
            }
        end }
    end
    return src
end

function M.import(ui)
    local found = ui.document:getEmbeddedAnnotations()
    if not found then return W.notice{ text = _("No embedded annotations found.") } end
    local n, skipped = ui.highlight:importEmbeddedAnnotations(found)
    if n == 0 then return W.notice{ text = _("All embedded annotations are already imported.") } end
    local text = count(n, "1 annotation imported.", "%1 annotations imported.")
    if skipped > 0 then text = text .. "\n" .. count(skipped, "1 duplicate skipped.", "%1 duplicates skipped.") end
    return W.notice{ text = text }
end

-- Open Bookmarks & highlights of the open book. The panel may call it too.
function M.open(ui, onReturn)
    ui.bookmark.bookmark_menu = nil
    local list = M.list(M.book(ui))
    list.src.onClose = onReturn
    list:show()
    return list
end

function M.searchBook(ui)
    local list = M.list(M.book(ui))
    list:search(function() list:show() end)
    return list
end

-- One mark from the page itself (Saved highlight › Details).
function M.detailsOf(ui, index)
    local item = ui.annotation.annotations[index]
    local list = M.list(M.book(ui))
    for _i, m in ipairs(list:all()) do if m.item == item then return list:details(m) end end
end

function M.fullNote(ui, index)
    local item = ui.annotation.annotations[index]
    local sheets = package.loaded.kobo_reader_sheets
    local note = item.note
    -- Only a note another program saved with a format of its own is turned
    -- into plain text. What the reader wrote stays as it is.
    if item.note_format and sheets and sheets.notePreview then note = sheets.notePreview(item) end
    return M.readAll{ quote = item.drawer and flat(item.text) or nil, note = note,
        back = sheets and function() ui.highlight:showHighlightNoteOrDialog(index) end or nil,
        edit = function() ui.highlight:editNote(index) end }
end

-- ── Browse annotations ──────────────────────────────────────────────────
function M.shelf(browser, files)
    local ui = browser.ui
    local books = browser:getBookList(files)
    browser.books = books
    local saved = G_reader_settings:readSetting("bookmarks_browser_filter") or {}
    local src = listSettings{ ui = ui, many = true, title = _("Browse annotations"), kind = saved.type, style = saved.style, color = saved.color,
        none = { _("No results."), _("No book here has marks.") } }
    local current = ui.document and ui.document.file
    function src.records()
        local all = {}
        for _i, book in ipairs(books) do
            local list = {}
            for i, item in ipairs(book.annotations) do
                local page = item.pageref or item.pageno or type(item.page) == "number" and item.page or ""
                list[i] = { id = idOf(item), item = item, book = book, group = book, page = tostring(page) }
            end
            for _j, m in ipairs(ordered(list, src.date, src.reverse)) do all[#all + 1] = m end
        end
        return all
    end
    function src.off(m) return not m.book.enabled end
    function src.narrowed()
        for _i, book in ipairs(books) do if not book.enabled then return true end end
        return false
    end
    function src.reset() for _i, book in ipairs(books) do book.enabled = true end end
    local function shown(list)
        local seen, n = {}, 0
        for _i, m in ipairs(list:hits()) do if not seen[m.book] then seen[m.book], n = true, n + 1 end end
        return n
    end
    function src.subtitle(list)
        local parts = list:summary()
        parts[#parts + 1] = count(shown(list), "1 book", "%1 books")
        return table.concat(parts, " · ")
    end
    function src.head(list, v, m, hits, x, w)
        -- Each redraw has its own filtered hits. Count them once for all headings.
        if not hits.counts then
            local counts = {}
            for _i, other in ipairs(hits) do
                local book = other.book
                counts[book] = (counts[book] or 0) + 1
            end
            hits.counts = counts
        end
        return v:section(m.book.doc_props.display_title, x, w, { value = tostring(hits.counts[m.book]), side = 190,
            run = not list.pick and function() src.bookWindow(list, m.book) end or nil })
    end
    function src.remove(list, notes)
        local order, by = {}, {}
        for _i, m in ipairs(list) do
            if not by[m.book] then by[m.book] = {}; order[#order + 1] = m.book end
            table.insert(by[m.book], m)
        end
        local undos = {}
        for _i, book in ipairs(order) do
            local undo
            if book.file == current and ui.document and ui.document.file == current then undo = M.removeHere(ui, by[book], notes)
            else undo = M.removeThere(book, by[book], notes) end
            if undo then undos[#undos + 1] = undo else logger.warn("Fern marks: could not write the marks of a book") end
        end
        if #undos < #order then
            -- Not a part of it: what did go comes back.
            for _i, undo in ipairs(undos) do undo() end
            return nil
        end
        return function()
            local ok = true
            for _i, undo in ipairs(undos) do ok = undo() and ok end
            return ok
        end
    end
    -- Whether this book is a closed PDF that highlights were written into. The
    -- open one loses them with the mark.
    function src.written(book)
        return not book.is_deleted and not (book.file == current and ui.document and ui.document.file == current)
            and book.doc_settings and book.doc_settings:readSetting("highlight_write_into_pdf") == true
    end
    function src.go(list, m)
        local book, item = m.book, m.item
        list.view:close("jump")
        local function jump(reader)
            reader.link:addCurrentLocationToStack()
            reader.bookmark:gotoBookmark(item.page, item.pos0)
        end
        if not ui.document then ui:openFile(book.file, nil, nil, nil, jump)
        elseif book.is_current_file then jump(ui)
        else ui:switchDocument(book.file, nil, jump) end
    end

    function src.bookWindow(list, book)
        local util_ = require("apps/filemanager/filemanagerutil")
        local function nothing() end
        local props, file, gone = book.doc_props, book.file, book.is_deleted
        local info = util_.genBookInformationButton(book.doc_settings, props, nothing)
        local cover = util_.genBookCoverButton(file, props, nothing, gone)
        local text = util_.genBookDescriptionButton(file, props, nothing, gone)
        Nav.window{ title = props.display_title, subtitle = book.authors, list = function(v, x, w)
            local function row(id, label, icon, button, chevron)
                return v:row({ id = id, text = label, icon = icon, chevron = chevron, enabled = button.enabled ~= false, run = v:after(button.callback) }, x, w)
            end
            return {
                row("open", _("Open"), "eye", { enabled = not gone, callback = function()
                    list.view:close("jump")
                    if not ui.document then ui:openFile(file)
                    elseif not book.is_current_file then ui:switchDocument(file) end
                end }),
                row("info", _("Book information"), "info", info, true),
                row("description", _("Description"), "list", text, true),
                row("cover", _("Cover image"), "image", cover, true),
                v:row({ id = "books", text = _("Book list"), icon = "library", chevron = true, rule = false,
                    run = v:after(function() src.bookList(list) end) }, x, w),
            }
        end }
    end
    -- Every book in the list, to go to its marks.
    function src.bookList(list)
        local items, marks = {}, {}
        for _i, m in ipairs(list:hits()) do
            if not marks[m.book] then
                marks[m.book] = { first = m, n = 0 }
                items[#items + 1] = { m.book, m.book.doc_props.display_title, sub = m.book.authors }
            end
            marks[m.book].n = marks[m.book].n + 1
        end
        for _i, item in ipairs(items) do item.num = marks[item[1]].n end
        Nav.choose{ title = _("Book list"), items = items, set = function(book)
            list.view.anchor, list.view.placed = marks[book].first.id, true
            list:refresh()
        end }
    end

    -- Books by author, series, language or keyword.
    local function byProperty(back, set)
        local empty = _("N/A")
        local names = { { "authors", _("Author(s)") }, { "series", _("Series") }, { "language", _("Language") }, { "keywords", _("Keywords") } }
        Nav.choose{ title = _("Select books by"), back = back, items = names, set = function(prop)
            local by, items = {}, {}
            for _i, book in ipairs(books) do
                local value = book.doc_props[prop]
                local list = not value and { empty } or (prop == "series" or prop == "language") and { prop == "language" and value:lower() or value }
                    or util.splitToArray(value, "\n")
                for _j, name in ipairs(list) do
                    if not by[name] then by[name] = {}; items[#items + 1] = { name, name } end
                    table.insert(by[name], book)
                end
            end
            for _i, item in ipairs(items) do item.num = #by[item[1]] end
            local collate = require("ffi/util").strcoll
            table.sort(items, function(a, b) return collate and collate(a[1], b[1]) or not collate and a[1] < b[1] end)
            Nav.choose{ title = named({ { names[1][2], "authors" }, { names[2][2], "series" }, { names[3][2], "language" }, { names[4][2], "keywords" } }, prop),
                back = function() byProperty(back, set) end, items = items, set = function(name)
                    for _i, book in ipairs(books) do book.enabled = false end
                    for _i, book in ipairs(by[name]) do book.enabled = true end
                    set()
                end }
        end }
    end

    function src.filter(list)
        local function again() src.filter(list) end
        local function changed() list:first(); list:refresh() end
        local function pickBooks()
            local view
            view = Nav.window{ title = _("Books"), left = { id = "back", icon = "back", run = function() view:onBack() end }, back = again,
                tools = { { id = "by", icon = "filter", run = function() view:after(function() byProperty(pickBooks, function() changed(); pickBooks() end) end)() end } },
                list = function(v, x, w)
                    local rows = {}
                    for i, book in ipairs(books) do
                        rows[i] = v:row({ id = "book:" .. i, text = book.doc_props.display_title, sub = book.authors, check = book.enabled and true or false, check_last = true,
                            run = function()
                                book.enabled = not book.enabled
                                changed()
                                v:refresh()
                            end }, x, w)
                    end
                    return rows
                end,
                footer = function(v)
                    local all = not src.narrowed()
                    return { { { label = all and _("Deselect all") or _("Select all"), id = "all", run = function()
                        for _i, book in ipairs(books) do book.enabled = not all end
                        changed()
                        v:refresh()
                    end }, { label = T(_("Show %1"), #list:hits()), id = "show", primary = true, run = function() v:close("set") end } } }
                end }
        end
        local function pick(title, field, entries, nums)
            local items = { { "all", _("All") } }
            for _i, entry in ipairs(entries) do items[#items + 1] = { entry[2], entry[1], color = field == "color" and swatch(entry[2]) or nil } end
            for _i, item in ipairs(items) do item.num = nums and #list:hits(item[1]) or nil end
            Nav.choose{ title = title, items = items, current = list[field] or "all", back = again, always = true, set = function(value)
                if field == "kind" then list.kind = value else list[field] = value ~= "all" and value or nil end
                changed()
                again()
            end }
        end
        local on = 0
        for _i, book in ipairs(books) do if book.enabled then on = on + 1 end end
        Nav.window{ title = _("Filter"), list = function(v, x, w)
            local function row(id, text, value, run)
                return v:row({ id = id, text = text, value = value, chevron = true, run = v:after(run) }, x, w)
            end
            local kinds = {}
            for i = 2, #KINDS do kinds[i - 1] = { _(KINDS[i][2]), KINDS[i][1] } end
            return {
                row("books", _("Books"), on < #books and T(_("%1 of %2"), on, #books) or _("All"), pickBooks),
                row("type", _("Type"), list.kind == "all" and _("All") or named(kinds, list.kind), function() pick(_("Type"), "kind", kinds, true) end),
                row("style", _("Style"), list.style and named(styles(), list.style) or _("All"), function() pick(_("Style"), "style", styles()) end),
                row("color", _("Color"), list.color and named(colors(ui), list.color) or _("All"), function() pick(_("Color"), "color", colors(ui)) end),
                row("source", _("Book source"), M.SOURCES[browser.source_key] and M.SOURCES[browser.source_key][1] or "", function()
                    browser._fern_back = again
                    browser:showSourceDialog(ui, true)
                end),
            }
        end, footer = function(v)
            return { { { label = _("Reset all filters"), id = "reset", enabled = list:narrowed() and true or false, run = v:after(function()
                list:reset()
                changed()
                again()
            end) }, { label = T(_("Show %1"), #list:hits()), id = "show", primary = true, run = function() v:close("set") end } } }
        end }
    end
    function src.onClose(list)
        local filter = { type = list.kind ~= "all" and list.kind or nil, style = list.style, color = list.color }
        if next(filter) then G_reader_settings:saveSetting("bookmarks_browser_filter", filter)
        else G_reader_settings:delSetting("bookmarks_browser_filter") end
        browser.source_key, browser.books, browser.bm_list = nil, nil, nil
        UI:scheduleIn(0.5, function() collectgarbage(); collectgarbage() end)
    end
    return src
end

function M.browse(browser, files, ui)
    browser.ui = ui or browser.ui
    browser.ui.highlight = browser.ui.highlight or require("apps/reader/modules/readerhighlight")
    local list = M.list(M.shelf(browser, files))
    list:show()
    -- Stock closes the list by this name before another source replaces it.
    browser.bm_list = { onClose = function() list.view:close("source") end }
    return list
end

M.SOURCES = {
    history = { _("History") }, collections = { _("Collections") }, selected_files = { _("Selected files") },
    metadata_archive = { _("Book metadata archive") }, home_folder = { _("Home folder") },
    home_folder_subfolders = { _("Home folder"), _("With subfolders") }, folder = { _("Choose folder") },
    folder_subfolders = { _("Choose folder"), _("With subfolders") },
}
M.SOURCE_ORDER = { "history", "collections", "selected_files", "metadata_archive", "home_folder", "home_folder_subfolders", "folder", "folder_subfolders" }

-- Stock's source buttons, with their own callbacks, as rows. Holding one
-- makes it the source Browse annotations opens with, as in stock.
function M.sources(browser, dialog)
    local rows = {}
    for _i, line in ipairs(dialog.buttons) do if line[1] then rows[#rows + 1] = line[1] end end
    if #rows ~= #M.SOURCE_ORDER then return nil end
    local default = G_reader_settings:readSetting("bookmarks_browser_source")
    local back = browser._fern_back
    browser._fern_back = nil
    local view
    view = Nav.window{ title = _("Book source"), back = back, left = back and { id = "back", icon = "back", run = function() view:onBack() end } or nil,
        list = function(v, x, w)
            local out = {}
            for i, key in ipairs(M.SOURCE_ORDER) do
                local button, name = rows[i], M.SOURCES[key]
                local now = browser.source_key == key
                out[i] = v:row({ id = key, text = name[1], sub = name[2], enabled = button.enabled and true or false, current = now, tick = now,
                    value = default and default[key] and _("Default") or nil, rule = i < #rows, chevron = key:find("^folder") and true or nil,
                    run = v:after(button.callback), hold = v:after(function()
                        browser._fern_back = back
                        button.hold_callback()
                    end) }, x, w)
            end
            return out
        end }
    return view
end

-- ── Stock's highlight windows ───────────────────────────────────────────
local function bookFile()
    local ok, Reader = pcall(require, "apps/reader/readerui")
    local ui = ok and Reader.instance
    local file = ui and ui.document and ui.document.file
    return file and file:gsub(".*/", "") or ""
end
M.select_message = "You are currently in SELECT mode.\nTo finish highlighting, long press where the highlight should end and press the HIGHLIGHT button.\nYou can also exit select mode by tapping on the start of the highlight."
Nav.question(M.select_message,
    "You are extending a selection", "Turn the page and hold the last word.", "Go on", { stay = _("Stop selecting") })
Nav.question("Are you sure you want to update all highlights?", "Change all highlights?",
    "Every highlight in this book takes the current style and color.", "Change")
Nav.question(_("Are you sure you want to write all KOReader highlights into PDF file?"), "Write all highlights into the PDF?", bookFile, "Write")
Nav.question(_("Are you sure you want to delete all KOReader highlights from PDF file?"), "Delete all highlights from the PDF?",
    function() return bookFile() .. "\n" .. _("They stay in Fern.") end, "Delete")
Nav.spinner("Gray highlight opacity", { text = "", scale = 100, unit = "%" })
Nav.spinner("Gray selection opacity", { text = "", scale = 100, unit = "%" })
Nav.spinner("Highlight line height", { text = "" })
Nav.spinner("Max lines per bookmark", { title = _("Lines per mark") })
Nav.spinner("Bookmarks per page", {})
Nav.spinner("Bookmark font size", {})
Nav.notices[_("Fetching bookmarks…")] = { text = _("Reading marks from your books…"), busy = true }
Nav.notices[_("Warning: Book metadata location is set to hash-based storage. Writing highlights into a PDF modifies the file which may change the partial hash, resulting in its metadata (e.g., highlights and progress) being unlinked and lost.")] =
    { title = _("Your marks may be lost"), icon = "book-action-warning",
        text = _("Fern finds this book’s marks and progress by the contents of its file. Writing highlights into the PDF changes the file, and Fern may no longer find them.") }
Nav.notices[_([[
Highlights in this document will be saved in the settings file, but they won't be written in the document itself because the file is in a read-only location.

If you wish your highlights to be saved in the document, just move it to a writable directory first.]])] =
    { title = _("This PDF cannot be changed"), icon = "book-action-warning",
        text = _("Your highlights are saved in Fern, not in the PDF. To write them there too, move the file to a folder that allows changes.") }

-- The color, style and note marker lists.
function M.fromSelector(selector)
    if selector.multi_choice or type(selector.values) ~= "table" then return nil end
    local first = selector.values[1] and selector.values[1][2]
    local title
    local seen = {}
    for _i, entry in ipairs(selector.values) do seen[entry[2]] = true end
    if seen.sideline then title = _("Note marker")
    elseif seen.underscore then title = _("Highlight style")
    elseif seen.yellow and seen.red then title = _("Highlight color")
    else return nil end
    local items = {}
    for i, entry in ipairs(selector.values) do items[i] = { entry[2], entry[1], color = seen.yellow and swatch(entry[2]) or nil } end
    return first and Nav.choose{ title = title, items = items, current = function() return selector.current_value end,
        always = selector.apply_current_value, stay = selector.keep_open_on_apply, set = function(value)
            selector.callback(value)
            selector.current_value = value
        end }
end
table.insert(Nav.takers, function(w) return Nav.classOf(w, "ui/widget/buttonselector") and M.fromSelector(w) end)

package.loaded.fern_marks = M
return M
