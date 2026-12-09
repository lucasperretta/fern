--[[
Approved Kobo redesign: reader context sheets (docs/menu-redesign/actions-map.md,
"Reader selection").

A presentation layer over the native factories. The selection sheet is built
at runtime from ReaderHighlight._highlight_buttons, so every registered button
keeps its label function, enabled state, visibility callback, handler and hold
callback; only its placement (priority row, More, Text tools) changes. Keys this
file does not know (other plugins) go to More → Text tools. The saved highlight,
saved note and overlapping-highlight chooser reuse the stock handlers of
ReaderHighlight:showHighlightDialog / showHighlightNoteOrDialog /
showChooseHighlightDialog.

"Play narration from here" is the audiobook fork's own 16_play_aligned button.
Its callback (headphone routing, aligned start) runs unchanged.

Set the reader setting kobo_reader_sheets_off to true to get the stock dialogs.
]]
local Device = require("device")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")
local C_ = _.pgettext or function(_context, text) return _(text) end

if not Device:isTouchDevice() then return end

local ok_rh, ReaderHighlight = pcall(require, "apps/reader/modules/readerhighlight")
if not ok_rh then
    logger.warn("Kobo reader sheets: no ReaderHighlight", ReaderHighlight)
    return
end

local Sheet = package.loaded.kobo_action_sheet
if not Sheet then
    local patch_dir = require("datastorage"):getDataDir() .. "/patches/"
    local ok, result = pcall(dofile, patch_dir .. "KoboActionSheet.lua")
    if not ok then
        logger.warn("Kobo reader sheets unavailable:", result)
        return
    end
    Sheet = result
end

local M = {}

-- Placement of the known registered keys. `native` is the stock label the
-- approved shorter label replaces; any other text (a translation, another
-- patch, a text_func) is kept as registered.
local KNOWN = {
    ["01_select"] = { slot = "more", native = "Select", label = "Extend selection", arrow = true },
    -- Text tools order follows the approved sheet (actions.html, textTools).
    ["02_highlight"] = { slot = "highlight", icon = "mark" },
    ["03_copy"] = { slot = "more", icon = "copy", hide_disabled = true },
    ["04_add_note"] = { slot = "note", icon = "sheet-note" },
    ["05_wikipedia"] = { slot = "more", arrow = true },
    ["06_dictionary"] = { slot = "dictionary", icon = "book", arrow = true },
    ["07_translate"] = { slot = "more", icon = "language", arrow = true },
    ["08_share_text"] = { slot = "tools" },
    ["09_view_html"] = { slot = "tools" },
    ["10_user_dict"] = { slot = "hyphenate" },
    ["11_follow_link"] = { slot = "link", icon = "arrow", native = "Follow Link", label = "Follow link" },
    ["12_0_make_handmade_toc_item"] = { slot = "toc" },
    ["12_generate_qr_code"] = { slot = "tools" },
    ["12_search"] = { slot = "more", icon = "search", native = "Search", label = "Find in book" },
    ["15_read_aloud"] = { slot = "voice", icon = "headphones", native = "Read aloud from here",
        label = "Read aloud with text-to-speech" },
    ["16_play_aligned"] = { slot = "narration", icon = "headphones", native = "Play aligned audiobook from here",
        label = "Play narration from here" },
}
M.KNOWN = KNOWN

local function disabled()
    return G_reader_settings and G_reader_settings:isTrue("kobo_reader_sheets_off")
end

local function sortedKeys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end

-- Evaluate the active factories exactly as stock onShowHighlightMenu does.
function M.collect(hl, index)
    local list, by_key = {}, {}
    for _i, key in ipairs(sortedKeys(hl._highlight_buttons or {})) do
        local button = hl._highlight_buttons[key](hl, index)
        if button and (not button.show_in_highlight_dialog_func or button.show_in_highlight_dialog_func()) then
            local entry = { key = key, button = button, known = KNOWN[key] }
            list[#list + 1] = entry
            by_key[key] = entry
        end
    end
    return list, by_key
end

-- A sheet row bound to a native button: same handler, hold and states.
local function row(entry, overrides)
    local b, k = entry.button, entry.known or {}
    local r = {
        id = entry.key, icon = k.icon, arrow = k.arrow,
        text = b.text, text_func = b.text_func, checked_func = b.checked_func,
        enabled = b.enabled, enabled_func = b.enabled_func,
        callback = b.callback, hold_callback = b.hold_callback,
        allow_hold_when_disabled = b.allow_hold_when_disabled,
        native_icon = not k.icon and b.icon or nil,
    }
    if k.label and not b.text_func and b.text == _(k.native) then r.text = _(k.label) end
    -- An icon-only plugin button shows its icon alone, as in stock; only a
    -- button with neither text nor icon falls back to its id.
    if not r.text_func and (r.text == nil or r.text == "") and not r.native_icon then r.text = b.id or entry.key end
    for key, value in pairs(overrides or {}) do r[key] = value end
    return r
end

-- true: the open book has original (aligned) narration; false: it has
-- none; nil: unknown, so the fork's own button stays first and reports.
function M.narration(hl)
    local ui = hl.ui
    local ab = ui and ui.audiobook
    if not (ab and ab._hasMediaOverlays) then return nil end
    local doc = ui.document
    local path = doc and (doc.file_path or doc.file)
    local cached = hl._kobo_narration
    if cached and cached.path == path then return cached.value end
    local ok, value = pcall(ab._hasMediaOverlays, ab)
    if ok then value = value and true or false else value = nil end
    hl._kobo_narration = { path = path, value = value }
    return value
end

-- The probe lists the EPUB (unzip | grep). Run it once the book is on
-- screen, and again behind a hold should that not have happened, so the
-- release that shows the sheet finds it cached. It waits for the pending
-- repaint (the first page, the word the hold just marked) before it runs.
-- Nothing runs without the audiobook plugin.
function M.warmNarration(hl)
    local ui = hl.ui
    local ab = ui and ui.audiobook
    if not (ab and ab._hasMediaOverlays) then return end
    local doc = ui.document
    local path = doc and (doc.file_path or doc.file)
    local cached = hl._kobo_narration
    if (cached and cached.path == path) or hl._kobo_narration_warming then return end
    hl._kobo_narration_warming = true
    local after = UIManager.tickAfterNext and "tickAfterNext" or "nextTick"
    UIManager[after](UIManager, function()
        hl._kobo_narration_warming = nil
        if hl.ui and hl.ui.document == doc then M.narration(hl) end
    end)
end

-- Stock's own signal: ReaderHighlight sets is_word_selection when a hold
-- selects one word (getWordFromPosition, script-aware in crengine) and clears
-- it on hold-pan. onHoldRelease resets it before showing the menu, so the
-- hook below records it against that exact selection table.
local function isWord(hl)
    return hl._kobo_word_selection ~= nil and hl._kobo_word_selection == hl.selected_text
end

-- The selection sheet model: { kind, page } where page is a sheet root page.
function M.selectionModel(hl, index)
    local list, by_key = M.collect(hl, index)
    local selected = hl.selected_text or {}
    local word = index == nil and isWord(hl)
    local link = by_key["11_follow_link"]
    local used = {}
    local function take(key, overrides)
        local entry = by_key[key]
        if not entry or used[key] then return nil end
        if entry.known and entry.known.hide_disabled and entry.button.enabled == false then
            used[key] = true
            return nil
        end
        used[key] = true
        return row(entry, overrides)
    end

    -- Voice: original narration first when the book has it (or may have it),
    -- otherwise the available text-to-speech action.
    local narration = M.narration(hl)
    local voice_key
    -- A book known to have no narration never leads with the aligned action.
    if by_key["16_play_aligned"] and narration ~= false then voice_key = "16_play_aligned"
    elseif by_key["15_read_aloud"] then voice_key = "15_read_aloud" end

    local primary = {}
    local function put(r) if r then primary[#primary + 1] = r end end
    if link then put(take("11_follow_link")) end
    if word then
        put(take("06_dictionary"))
        put(take("02_highlight"))
        put(take("04_add_note"))
        if voice_key then put(take(voice_key)) end
    else
        if voice_key then put(take(voice_key)) end
        put(take("02_highlight"))
        put(take("04_add_note"))
        put(take("06_dictionary"))
    end
    -- A saved item's selection actions list Extend directly (savedSelection).
    local extend_row = index and take("01_select", { arrow = true }) or nil

    local more = {}
    local function keep(r) if r then more[#more + 1] = r end end
    keep(take("12_0_make_handmade_toc_item"))
    keep(take("03_copy"))
    keep(take("07_translate"))
    keep(take("12_search"))
    keep(take("01_select"))
    keep(take("15_read_aloud"))
    keep(take("16_play_aligned"))
    keep(take("05_wikipedia"))
    if word then keep(take("10_user_dict")) end

    -- Text tools: conditional stock tools, then every unknown registration.
    local tools = {}
    local function tool(r) if r then tools[#tools + 1] = r end end
    tool(take("12_generate_qr_code"))
    tool(take("09_view_html"))
    tool(take("10_user_dict"))
    tool(take("08_share_text"))
    for _i, entry in ipairs(list) do
        if not used[entry.key] then
            used[entry.key] = true
            tools[#tools + 1] = row(entry)
        end
    end
    if #tools > 0 then
        keep({ id = "text_tools", text = _("Text tools"),
            page = { title = _("Text tools"), icon = "tools", rows = tools,
                intro = _("Additional actions depend on the selected text, book format and enabled plugins.") } })
    end
    if #more > 0 then
        -- Distinct from the level above: a saved item's selection subpage is
        -- itself titled "Selection actions".
        local more_title = (index and _("More actions")) or (word and _("Word actions")) or _("Selection actions")
        put({ id = "more", text = _("More actions"), icon = "sheet-more",
            page = { title = more_title, rows = more } })
    end
    put(extend_row)

    local kind = index and "saved" or (link and "link") or (word and "word") or "text"
    local titles = {
        text = { _("Selected passage"), "mark" },
        word = { _("Selected word"), "book" },
        link = { _("Selected link"), "link" },
        saved = { _("Selection actions"), "mark" },
    }
    -- The approved selection sheets show no quote: the page keeps the mark.
    return { kind = kind, page = { title = titles[kind][1], icon = titles[kind][2], rows = primary } }
end

-- The band of screen the selection (or saved item) occupies, or nil when it
-- is not visible. Always next to the text: the stock
-- highlight_dialog_position setting, which stock saves as "center" on first
-- read, is not consulted.
local function screenBand(hl, boxes, page)
    if not boxes or #boxes == 0 then return end
    local y0, y1
    for _i, box in ipairs(boxes) do
        if hl.ui.paging then box = hl.view:pageToScreenTransform(page, box) end
        if box then
            y0 = math.min(y0 or box.y, box.y)
            y1 = math.max(y1 or (box.y + box.h), box.y + box.h)
        end
    end
    return y0, y1
end

function M.band(hl, index)
    local boxes, page
    if index then
        boxes = hl:getHighlightVisibleBoxes(index)
        local anno = hl.ui.annotation.annotations[index]
        page = anno and anno.pos0 and anno.pos0.page
    elseif hl.selected_text then
        boxes = hl.selected_text.sboxes or hl.selected_text.pboxes
        page = hl.selected_text.pos0 and hl.selected_text.pos0.page
    end
    return screenBand(hl, boxes, page)
end

-- Where the finger held, on screen, while that selection is pending.
local function holdY(hl)
    local pos = hl.hold_pos
    if not (pos and pos.y) then return end
    if not hl.ui.paging then return pos.y end -- crengine keeps screen coordinates
    local ok, on_screen = pcall(hl.view.pageToScreenTransform, hl.view, pos.page,
        { x = pos.x or 0, y = pos.y, w = 1, h = 1 })
    return ok and on_screen and on_screen.y or nil
end

-- Sheet anchor: keep clear of the text band, below it when it fits. With no
-- visible text boxes the band is the line under the finger; with neither,
-- the sheet opens at the bottom of the screen. It is never centered. `pad`
-- is the spacing around the text, which a page a few pixels too tall may use.
function M.anchor(hl, index)
    local indexes = type(index) == "table" and index or { index }
    local y0, y1
    for i = 1, math.max(1, #indexes) do
        local a, b = M.band(hl, indexes[i])
        if a then
            y0 = math.min(y0 or a, a)
            y1 = math.max(y1 or b, b)
        end
    end
    if not y0 then
        local y = holdY(hl)
        if not y then return end
        local half = Device.screen:scaleBySize(20)
        y0, y1 = y - half, y + half
    end
    local Size = require("ui/size")
    local padding = Size.padding.small
    return { y = y0 - padding, h = (y1 - y0) + 2 * padding, pad = padding }, true
end

local function show(sheet)
    UIManager:show(sheet)
    return sheet
end

-- ── Selection (stock onShowHighlightMenu) ───────────────────────────────
function M.showSelection(hl, index)
    if not hl.selected_text then return end
    local model = M.selectionModel(hl, index)
    local page = model.page
    local sheet
    sheet = Sheet:new{
        name = "kobo_selection_sheet", title = page.title, icon = page.icon, rows = page.rows, kind = model.kind,
        anchor = function() return M.anchor(hl, index) end,
        tap_close_callback = function()
            if hl.hold_pos then hl:clear() end
        end,
        close_callback = function()
            if hl.highlight_dialog == sheet then hl.highlight_dialog = nil end
        end,
    }
    hl.highlight_dialog = sheet
    return show(sheet)
end

-- ── Saved highlight (stock showHighlightDialog) ─────────────────────────
function M.highlightModel(hl, index, sheet_ref)
    local item = hl.ui.annotation.annotations[index]
    local boundaries = not item.text_edited
    local move_by_char = false
    local function close() local s = sheet_ref(); if s then UIManager:close(s) end end
    -- The boundary may grow under the sheet or turn the page: once the page
    -- has repainted (its visible highlight boxes are rebuilt on paint), place
    -- the sheet beside the highlight again. `moved` is the end that was
    -- adjusted: a sheet that has to cover part of a long highlight leaves
    -- that end in view.
    local function replace(moved)
        local after = UIManager.tickAfterNext and "tickAfterNext" or "nextTick"
        UIManager[after](UIManager, function()
            local s = sheet_ref()
            if s and s.visible then s:reanchor(moved) end
        end)
    end
    local function boundary(text, side, direction)
        local moved = side == 0 and "start" or "end"
        return {
            id = text, text = text, enabled = boundaries,
            callback = function()
                hl:updateHighlight(index, side, direction, move_by_char)
                replace(moved)
            end,
            hold_callback = function()
                move_by_char = not move_by_char
                hl:updateHighlight(index, side, direction, true)
                replace(moved)
            end,
        }
    end
    local adjust = {
        title = _("Adjust selection"),
        intro = _("Tap to adjust the boundary. Hold to move by character."),
        pairs = {
            { boundary(_("Start earlier"), 0, -1), boundary(_("Start later"), 0, 1) },
            { boundary(_("End earlier"), 1, -1), boundary(_("End later"), 1, 1) },
        },
    }
    local more_rows = {
        { id = "details", text = _("Details"), callback = function()
            hl.ui.bookmark:showBookmarkDetails(index); close() end },
        -- Stock "…": the registered selection buttons for this saved item, here
        -- as a subpage. The sheet is highlight_dialog so their onClose closes it.
        { id = "selection", text = _("Text selection actions"), page = function()
            -- Stock "…" sets the saved item as the selection for the native
            -- buttons. Back, × and an outside tap put the previous one back;
            -- a native handler's own onClose keeps stock behavior.
            local previous_text, previous_dialog = hl.selected_text, hl.highlight_dialog
            hl.selected_text = util.tableDeepCopy(item)
            hl.highlight_dialog = sheet_ref()
            local page = M.selectionModel(hl, index).page
            page.on_leave = function()
                hl.selected_text = previous_text
                hl.highlight_dialog = previous_dialog
            end
            return page
        end },
    }
    local extend = hl._highlight_buttons and hl._highlight_buttons["01_select"]
    if extend then
        local button = extend(hl, index)
        more_rows[#more_rows + 1] = { id = "extend", arrow = true, text = button.text, text_func = button.text_func,
            enabled = button.enabled, enabled_func = button.enabled_func, hold_callback = button.hold_callback,
            callback = function()
                close()
                button.callback()
            end }
    end
    more_rows[#more_rows + 1] = { id = "delete", text = _("Delete highlight"), icon = "trash", callback = function()
        hl:deleteHighlight(index); close() end }
    return {
        -- The quote repeats the highlight beside the sheet: it goes first when
        -- the page does not fit there.
        title = _("Saved highlight"), icon = "pen", quote_lines = 2, quote_min_lines = 0,
        -- Live: updateHighlight rewrites item.text when a boundary moves.
        quote_func = function() return item.text end,
        rows = {
            { id = "note", text = item.note and _("Edit note") or _("Add note"), icon = "sheet-note", callback = function()
                hl:editNote(index); close() end },
            { id = "style", text = C_("Highlight", "Style"), callback = function()
                hl:editHighlightStyle(index); close() end },
            { id = "color", text = C_("Highlight", "Color"), enabled = item.drawer ~= "invert",
                callback = function() hl:editHighlightColor(index); close() end },
            { id = "adjust", text = _("Adjust selection"), page = adjust },
            { id = "more", text = _("More actions"), icon = "sheet-more",
                page = { title = _("Highlight actions"), rows = more_rows } },
        },
    }
end

function M.showHighlight(hl, index)
    local sheet
    local page = M.highlightModel(hl, index, function() return sheet end)
    sheet = Sheet:new{
        name = "edit_highlight_dialog", title = page.title, icon = page.icon, quote = page.quote,
        quote_func = page.quote_func, quote_lines = page.quote_lines, quote_min_lines = page.quote_min_lines,
        rows = page.rows, kind = "highlight",
        anchor = function() return M.anchor(hl, index) end,
        close_callback = function()
            if hl.highlight_dialog == sheet then hl.highlight_dialog = nil end
        end,
    }
    return show(sheet)
end

-- ── Saved note (stock showHighlightNoteOrDialog) ────────────────────────
-- A plain-text preview of HTML and Markdown notes (stock note_format rules).
local function notePreview(anno)
    local note = anno.note
    local format = anno.note_format
    if not format then
        local first = note:gsub("^%s*", ""):sub(1, 1)
        if first == "<" then format = "html"
        elseif first == "#" or first == "*" or first == "[" then format = "md" end
    end
    if format == "html" then
        local named = { nbsp = " ", lt = "<", gt = ">", quot = '"', apos = "'" }
        -- A numeric character reference as UTF-8 (U+FFFD when it names no character).
        local function char(n)
            if not n or n < 1 or n > 0x10FFFF or (n >= 0xD800 and n <= 0xDFFF) then return "\u{FFFD}" end
            if n == 0xA0 then return " " end
            if n < 0x80 then return string.char(n) end
            local floor = math.floor
            if n < 0x800 then return string.char(0xC0 + floor(n / 0x40), 0x80 + n % 0x40) end
            if n < 0x10000 then
                return string.char(0xE0 + floor(n / 0x1000), 0x80 + floor(n / 0x40) % 0x40, 0x80 + n % 0x40)
            end
            return string.char(0xF0 + floor(n / 0x40000), 0x80 + floor(n / 0x1000) % 0x40,
                0x80 + floor(n / 0x40) % 0x40, 0x80 + n % 0x40)
        end
        note = note:gsub("<[^>]*>", " ")
            :gsub("&#[xX](%x+);", function(h) return char(tonumber(h, 16)) end)
            :gsub("&#(%d+);", function(d) return char(tonumber(d)) end)
            :gsub("&(%a+);", function(n) return named[n] end)
            :gsub("&amp;", "&")
    elseif format == "md" then
        note = ("\n" .. note):gsub("%[([^%]]*)%]%([^)]*%)", "%1")
            :gsub("\n%s*[#>]+%s*", "\n")          -- headings and quotes
            :gsub("\n%s*[-*+]%s+", "\n")          -- list bullets
            :gsub("\n%s*%d+[.)]%s+", "\n")        -- numbered items
            :gsub("[*`]+", "")
            :gsub("%f[%w_]__?([^_]-)__?%f[^%w_]", "%1") -- _emphasis_, keeping snake_case
    end
    return (note:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end
M.notePreview = notePreview

function M.noteModel(hl, index, sheet_ref, original)
    local function close() local s = sheet_ref(); if s then UIManager:close(s) end end
    local anno = hl.ui.annotation.annotations[index]
    local rows = {
        { id = "edit", text = _("Edit note"), icon = "sheet-note", callback = function()
            close(); hl:editNote(index) end },
        { id = "highlight", text = _("Highlight actions"), icon = "mark", arrow = true, callback = function()
            close(); hl:showHighlightDialog(index) end },
        { id = "delete_note", text = _("Delete note"), icon = "trash", callback = function()
            close()
            local annotation = hl.ui.annotation.annotations[index]
            annotation.note = nil
            hl.ui:handleEvent(Event:new("AnnotationsModified",
                { annotation, nb_highlights_added = 1, nb_notes_added = -1 }))
            hl:writePdfAnnotation("content", annotation, "")
            if hl.view.highlight.note_mark then UIManager:setDirty(hl.dialog, "ui") end
        end },
        { id = "delete_highlight", text = _("Delete highlight"), icon = "trash", callback = function()
            close(); hl:deleteHighlight(index) end },
    }
    -- Always reachable: the stock note viewer renders Markdown/HTML and keeps
    -- in-note selection, copy and lookup.
    table.insert(rows, 3, { id = "read", text = _("Read full note"), icon = "book", arrow = true,
        callback = function() close(); original(hl, index) end })
    -- The note itself is not on the page: it shortens to one line (Read full
    -- note stays) but is never dropped.
    return { title = _("Saved note"), icon = "pen", quote = notePreview(anno), quote_lines = 4, quote_min_lines = 1,
        rows = rows }
end

function M.showNote(hl, index, original)
    local sheet
    local page = M.noteModel(hl, index, function() return sheet end, original)
    sheet = Sheet:new{
        name = "kobo_note_sheet", title = page.title, icon = page.icon, quote = page.quote,
        quote_lines = page.quote_lines, quote_min_lines = page.quote_min_lines, rows = page.rows, kind = "note",
        anchor = function() return M.anchor(hl, index) end,
    }
    return show(sheet)
end

-- ── Overlapping highlights (stock showChooseHighlightDialog) ────────────
function M.chooserModel(hl, highlights, sheet_ref)
    local rows = {}
    -- The row glyph replaces the stock text prefix (display_prefix).
    for i, index in ipairs(highlights) do
        local item = hl.ui.annotation.annotations[index]
        rows[i] = {
            id = index, icon = item.note and "sheet-note" or "mark", text = item.text or "",
            callback = function()
                local s = sheet_ref(); if s then UIManager:close(s) end
                hl:showHighlightNoteOrDialog(index)
            end,
        }
    end
    return { title = _("Choose highlight"), icon = "pen", rows = rows }
end

function M.showChooser(hl, highlights)
    local sheet
    local page = M.chooserModel(hl, highlights, function() return sheet end)
    sheet = Sheet:new{ name = "kobo_choose_highlight", title = page.title, icon = page.icon,
        rows = page.rows, kind = "chooser",
        anchor = function() return M.anchor(hl, highlights) end }
    return show(sheet)
end

-- ── Hooks ───────────────────────────────────────────────────────────────
local stock = {
    onShowHighlightMenu = ReaderHighlight.onShowHighlightMenu,
    showHighlightDialog = ReaderHighlight.showHighlightDialog,
    showHighlightNoteOrDialog = ReaderHighlight.showHighlightNoteOrDialog,
    showChooseHighlightDialog = ReaderHighlight.showChooseHighlightDialog,
}
M.stock = stock

local function guarded(name, present)
    ReaderHighlight[name] = function(self, ...)
        if disabled() then return stock[name](self, ...) end
        local ok, result = pcall(present, self, ...)
        if ok then return result end
        logger.warn("Kobo reader sheets: stock fallback for", name, result)
        return stock[name](self, ...)
    end
end

-- Warm the narration probe once the book is open, so a tap on a saved
-- highlight finds it cached too. Without the audiobook plugin this is one
-- table lookup.
local stock_ready = ReaderHighlight.onReaderReady
ReaderHighlight.onReaderReady = function(self, ...)
    local result
    if stock_ready then result = stock_ready(self, ...) end
    if not disabled() then pcall(M.warmNarration, self) end
    return result
end

-- A hold starts a selection: warm the probe behind it if it has not run.
local stock_hold = ReaderHighlight.onHold
if stock_hold then
    ReaderHighlight.onHold = function(self, ...)
        local result = stock_hold(self, ...)
        if not disabled() then pcall(M.warmNarration, self) end
        return result
    end
end

-- Record stock's single-word signal for the selection the release will show.
local stock_hold_release = ReaderHighlight.onHoldRelease
if stock_hold_release then
    ReaderHighlight.onHoldRelease = function(self, ...)
        if not self.select_mode and self.is_word_selection and self.selected_text then
            self._kobo_word_selection = self.selected_text
        else
            self._kobo_word_selection = nil
        end
        return stock_hold_release(self, ...)
    end
end

guarded("onShowHighlightMenu", function(self, index)
    if not self.selected_text then return end
    M.showSelection(self, index)
end)

guarded("showHighlightDialog", function(self, index)
    M.showHighlight(self, index)
end)

guarded("showHighlightNoteOrDialog", function(self, index)
    if self.ui.annotation.annotations[index].note then
        M.showNote(self, index, stock.showHighlightNoteOrDialog)
    else
        self:showHighlightDialog(index)
    end
end)

guarded("showChooseHighlightDialog", function(self, highlights)
    if #highlights == 1 then
        self:showHighlightNoteOrDialog(highlights[1])
    else
        M.showChooser(self, highlights)
    end
    return true
end)

package.loaded.kobo_reader_sheets = M
return M
