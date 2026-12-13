-- Render scene for the reading tools' Fern changes: the word sheet naming its
-- word after a normal long-press, the highlight Style and Color pickers
-- (patches/2-fern-reading-highlight-pickers.lua) on their own and as Saved
-- highlight subpages with ← Back, the Undo after Delete highlight
-- (patches/2-fern-reading-annotations.lua), and device-size mockups of the
-- designs not built yet (D1 lookup sheet, D2 footnote sheet, D4 find bar),
-- drawn with the same reader sheet; their PNGs are named reading-mock-*.
-- Setup copied from scene-reader-sheets.lua.
-- Run: KOBO_RENDER_SCRIPT=$PWD/tests/menu-render/scene-reading-tools.lua \
--      KOBO_RENDER_OUT=<own tmp dir> tests/menu-render/run.sh
-- The stock factories come from the real ReaderHighlight:init; the audiobook
-- fork's 15/16, QR and an unknown plugin are registered with their real keys.
-- Annotations are in-memory tables: nothing is written. Simulation only.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = pcall(function()
require("setupkoenv")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
-- The device state: stock saves this default the first time it reads it.
G_reader_settings:saveSetting("highlight_dialog_position", "center")
KOBO_COLOR = false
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
    canUseWAL = true, isKobo = true, hasGSensor = true, hasClipboard = true }
setmetatable(fakeDevice, { __index = function(_, k)
    if k == "input" then return { group = { Back = { "Back" }, PgFwd = { "RPgFwd" }, PgBack = { "RPgBack" },
        Cursor = {}, Any = {}, }, fake_event_args = {} } end
    if k == "getPowerDevice" then return function() return power end end
    if yes[k] then return function() return true end end
    return function() return false end
end })
package.loaded.device = fakeDevice
require("document/canvascontext"):init(fakeDevice)
local Geom = require("ui/geometry")
screen.getSize = function() return Geom:new{ w = W, h = H } end
local Font = require("ui/font")
local UIManager = require("ui/uimanager")
local Event = require("ui/event")
local TextWidget = require("ui/widget/textwidget")
step("env")

local Sheet = dofile("/patches/KoboActionSheet.lua")
local M = dofile("/patches/2-kobo-reader-sheets.lua")
local Pickers = dofile("/patches/2-fern-reading-highlight-pickers.lua")
local Undo = dofile("/patches/KoboUndo.lua")
local Annotations = dofile("/patches/2-fern-reading-annotations.lua")
local ReaderHighlight = require("apps/reader/modules/readerhighlight")
step("patch loaded")

local fails = 0
local function check(cond, msg)
    if not cond then fails = fails + 1 end
    step((cond and "check ok " or "check FAIL ") .. msg)
end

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
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
    step("rendered " .. name)
end

-- Page underlay: status bar, serif text, the selection mark.
local body_face = Font:getFace("NotoSerif-Regular.ttf", 22)
local lines = {
    "The shore was closer than it had seemed from the hill.",
    "She rested a hand on the gate and listened. In the",
    "stillness before dawn she heard the rain moving",
    "across the water.",
    "",
    "A narrow path followed the water. The gray stones",
    "shone in the light; somewhere across the bay a boat",
    "eased away from its mooring.",
}
local line_h, top = 74, 330
local function underlay(mark_line, mark_count)
    screen.bb:fill(BB.COLOR_WHITE)
    for page_row = 0, 15 do
        local text = lines[page_row % #lines + 1]
        if mark_line and page_row >= mark_line and page_row < mark_line + (mark_count or 1) then
            local t = TextWidget:new{ text = text, face = body_face }
            screen.bb:paintRect(110, top + page_row * line_h - 6, t:getSize().w, 62,
                KOBO_COLOR and BB.ColorRGB32(0xE4, 0xDD, 0xC5, 0xFF) or BB.Color8(0xDC))
        end
        TextWidget:new{ text = text, face = body_face }:paintTo(screen.bb, 110, top + page_row * line_h)
    end
    screen.bb:paintRect(0, 0, W, 129, BB.COLOR_WHITE)
    screen.bb:paintRect(0, 128, W, 2, BB.COLOR_DARK_GRAY)
    TextWidget:new{ text = "⌂   100%     Wi-Fi     BT        9:41                 ☀  🔒  🔍",
        face = Font:getFace("cfont", 18) }:paintTo(screen.bb, 40, 45)
    screen.bb:paintRect(0, H - 110, W, 2, BB.COLOR_DARK_GRAY)
    TextWidget:new{ text = "62 / 318", face = Font:getFace("cfont", 16) }:paintTo(screen.bb, W / 2 - 50, H - 70)
end
local function boxFor(row) return { x = 110, y = top + row * line_h - 6, w = 1040, h = 62 } end

-- A ReaderHighlight with the real stock factories.
local log = {}
local function newHighlight(text, row, opts)
    opts = opts or {}
    local annotations = {
        { text = lines[1], drawer = "lighten", color = "yellow", pos0 = { page = 1 } },
        { text = "shore", drawer = "lighten", note = "Return to this passage.", pos0 = { page = 1 } },
    }
    local ui = {
        registerPostInitCallback = function() end,
        annotation = { annotations = annotations,
            addItem = function(self, item) table.insert(self.annotations, 1, item); return 1 end },
        bookmark = { display_prefix = { note = "\u{F040} ", highlight = "\u{2592} " },
            showBookmarkDetails = function(_, i) log[#log + 1] = "details:" .. i end,
            removeItemByIndex = function(self, i) table.remove(annotations, i) end,
            getBookmarkType = function(item) return item.note and "note" or "highlight" end },
        userhyph = { isAvailable = function() return true end },
        document = { file = "/book.epub" },
        audiobook = { _hasMediaOverlays = function() return opts.narrated ~= false end },
        handleEvent = function() end,
    }
    local hl = ReaderHighlight:new{
        ui = ui, dialog = {}, document = { info = { has_pages = false } },
        view = { highlight = { saved_drawer = "lighten", saved_color = "yellow", visible_boxes = {} } },
    }
    hl.hold_pos = { x = 300, y = 340 }
    hl.selected_text = { text = text, sboxes = { boxFor(row) }, pos0 = "/body/p[1]", pos1 = "/body/p[1].10" }
    hl.selected_link = opts.link
    hl.getHighlightVisibleBoxes = function() return { boxFor(row) } end
    hl.clear = function() log[#log + 1] = "clear" end
    hl:addToHighlightDialog("15_read_aloud", function(this) return { text = "Read aloud from here",
        callback = function() log[#log + 1] = "tts"; this:onClose() end } end)
    hl:addToHighlightDialog("16_play_aligned", function(this) return { text = "Play aligned audiobook from here",
        callback = function() log[#log + 1] = "aligned"; this:onClose() end } end)
    hl:addToHighlightDialog("12_generate_qr_code", function() return { text = "Generate QR code",
        callback = function() log[#log + 1] = "qr" end } end)
    hl:addToHighlightDialog("14_icon_plugin", function() return { icon = "appbar.settings",
        callback = function() log[#log + 1] = "icon" end } end)
    hl:addToHighlightDialog("13_hello_plugin", function() return { text = "Unfamiliar plugin action",
        callback = function() log[#log + 1] = "hello" end, hold_callback = function() log[#log + 1] = "hello_hold" end } end)
    if opts.handmade then
        hl:addToHighlightDialog("12_0_make_handmade_toc_item", function() return {
            text_func = function() return "Start TOC chapter \u{2295}" end,
            callback = function() log[#log + 1] = "toc" end } end)
    end
    return hl
end

local function top_sheet()
    local stack = UIManager._window_stack
    return stack[#stack] and stack[#stack].widget
end
local function paint(name, mark_line, mark_count)
    underlay(mark_line, mark_count)
    local sheet = top_sheet()
    sheet:paintTo(screen.bb, 0, 0)
    emit(name)
    return sheet
end
local function center(sheet, id)
    for _, t in ipairs(sheet.targets) do
        if t.id == id then
            local r = t.screen
            return Geom:new{ x = r.x + math.floor(r.w / 2), y = r.y + math.floor(r.h / 2), w = 0, h = 0 }
        end
    end
end
local function gesture(sheet, kind, pos)
    sheet:handleEvent(Event:new("Gesture", { ges = kind, pos = pos, time = 0 }))
end
local function closeAll()
    while top_sheet() do UIManager:close(top_sheet()) end
end


-- 1. A normal long-press on one word: Fern's one-time default turns on stock's
--    "highlight action on single word", so the real onHoldRelease shows the
--    word sheet, which names the word.
G_reader_settings:delSetting("highlight_action_on_single_word")
G_reader_settings:delSetting("kobo_word_menu_default")
M.wordMenuDefault(G_reader_settings)
check(G_reader_settings:isTrue("highlight_action_on_single_word"), "word menu default on")
local hl = newHighlight("shore", 0)
hl.is_word_selection = true
hl:onHoldRelease()
local sheet = top_sheet()
check(sheet and sheet.kind == "word", "normal long-press on a word opens the word sheet")
paint("reading-word-sheet", 0)
closeAll()
-- The reader's own choice survives: once applied, the default is not re-applied.
G_reader_settings:delSetting("highlight_action_on_single_word")
M.wordMenuDefault(G_reader_settings)
check(not G_reader_settings:has("highlight_action_on_single_word"), "a later dictionary choice is kept")

-- 2. Saved highlight › Style and › Color as Fern sheets beside the highlight.
hl = newHighlight(lines[1], 0)
hl.hold_pos = nil
hl.highlight_colors = ReaderHighlight.highlight_colors or hl.highlight_colors
hl:editHighlightStyle(1)
sheet = paint("reading-highlight-style", 0)
check(sheet.name == "fern_highlight_style", "style sheet")
gesture(sheet, "tap", center(sheet, "drawer:underscore"))
check(hl.ui.annotation.annotations[1].drawer == "underscore", "style applied, sheet stays")
paint("reading-highlight-style-chosen", 0)
closeAll()
hl:editHighlightColor(1)
sheet = paint("reading-highlight-color", 0)
check(sheet.name == "fern_highlight_color", "color sheet")
closeAll()
KOBO_COLOR = true
hl:editHighlightColor(1)
paint("reading-highlight-color-color", 0)
closeAll()
KOBO_COLOR = false

-- 3. The same pickers from the Saved highlight sheet: subpages with ← Back.
hl = newHighlight(lines[1], 0)
hl.hold_pos = nil
hl:showHighlightDialog(1)
sheet = top_sheet()
check(sheet and sheet.name == "edit_highlight_dialog", "saved highlight sheet")
gesture(sheet, "tap", center(sheet, "style"))
check(#sheet.stack == 2 and sheet:page().title == "Style", "Style opens as a subpage")
paint("reading-highlight-style-subpage", 0)
gesture(sheet, "tap", center(sheet, "drawer:invert"))
sheet:back()
local color_row
for _, t in ipairs(sheet.targets) do if t.id == "color" then color_row = t end end
check(color_row and not color_row.enabled, "Back: Color off after Invert, as stock")
closeAll()

-- 4. Delete highlight acts at once and offers the Undo.
hl = newHighlight(lines[1], 0)
hl.hold_pos = nil
local before = #hl.ui.annotation.annotations
M.deleteHighlight(hl, 1)
check(#hl.ui.annotation.annotations == before - 1, "highlight deleted at once")
local bar = Undo.current()
check(bar and bar.message == "Highlight deleted", "Undo: Highlight deleted")
underlay()
bar:paintTo(screen.bb, 0, 0)
emit("reading-undo-highlight-deleted")
bar.undo()
check(#hl.ui.annotation.annotations == before, "Undo puts it back")
pcall(Undo.dismiss)
closeAll()

-- 5. Design mockups at device size (not built): the same reader sheet with
--    the approved texts. D1 lookup result beside the word.
-- `body_ink`: the definition is drawn as body text (regular serif, ink), as
-- the built D1 would, not in the sheet's quote style (panel consistency 32).
local TextBoxWidget = require("ui/widget/textboxwidget")
local function mock(name, spec, mark_line, opts)
    opts = opts or {}
    for _, mode in ipairs({ false, true }) do
        KOBO_COLOR = mode
        local stock_new = TextBoxWidget.new
        if opts.body_ink then
            TextBoxWidget.new = function(class, o, ...)
                if o and type(o.text) == "string" and o.text:find("^\u{201C}") and o.face then
                    o.text = o.text:gsub("^\u{201C}", ""):gsub("\u{201D}$", "")
                    o.face = Font:getFace("NotoSerif-Regular.ttf", o.face.orig_size or o.face.size)
                    o.fgcolor = BB.COLOR_BLACK
                end
                return stock_new(class, o, ...)
            end
        end
        local ok_mock, err_mock = pcall(function()
            local s
            if opts.root then
                -- A subpage of the word sheet: ← Back to the sheet, × to the page.
                -- `via`: the pages between the root and this one. The root is
                -- copied: Sheet:new makes its table the sheet, and a table
                -- reused from a closed mock keeps `closing`, which stops every
                -- push from laying out (round 4's Wikipedia mock showed the
                -- word sheet for that reason).
                local root = {}
                for k, v in pairs(opts.root) do root[k] = v end
                s = Sheet:new(root)
                UIManager:show(s)
                for _, page in ipairs(opts.via or {}) do s:push(page) end
                s:push(spec)
            else
                s = Sheet:new(spec)
                UIManager:show(s)
            end
            paint(name .. (mode and "-color" or ""), mark_line)
            if opts.after then opts.after(s) end
        end)
        TextBoxWidget.new = stock_new
        check(ok_mock, name .. ": " .. tostring(err_mock))
        closeAll()
    end
    KOBO_COLOR = false
end
local band = function() return { y = boxFor(0).y, h = boxFor(0).h, pad = 4 }, true end
local word_root = { name = "mock_lookup", title = "Selected word", quote = "shore", quote_lines = 1,
    anchor = band, rows = { { id = "dict", text = "Dictionary", icon = "book", arrow = true } } }
-- D1: a subpage of the word sheet. The source pages the dictionaries
-- ("Oxford · 1 of 4 ›"); "Full entry" opens the whole entry (stock's
-- scrolling window), so a long definition is never cut without a way on;
-- "Wikipedia" is the way on when the dictionaries have nothing more. Rows
-- the word sheet already has (Highlight, Find in book, Play narration) are
-- one ← away and are not repeated (round 4, panel reading 5).
mock("reading-mock-lookup", { title = "shore", icon = "book",
    quote = "noun · the land along the edge of a sea, lake or other large body of water. "
        .. "“We walked along the shore.” verb · to support or hold up (something) with props.",
    quote_lines = 4,
    rows = {
        { id = "source", text = "Oxford · 1 of 4", arrow = true },
        { id = "full", text = "Full entry", icon = "book", arrow = true },
        { id = "wiki", text = "Wikipedia", arrow = true },
    } }, 0, { root = word_root, body_ink = true, after = function(s)
        check(#s.stack == 2, "lookup mock: a subpage, so ← returns to the word sheet")
        local ids = {}
        for _, r in ipairs(s:page().rows) do ids[r.id] = true end
        check(ids.wiki and not ids.hl and not ids.find and not ids.play,
            "lookup mock: a way to Wikipedia, no row the word sheet has")
    end })
-- Wikipedia (gallery: "Redraw the Wikipedia subpage", round 4's picture
-- showed the word sheet): a subpage of the lookup page, so ← returns to the
-- definition and the word sheet is two ← away. The article's opening as
-- body text; the language; the whole article (stock's window); Save as EPUB.
local lookup_page = { title = "shore", icon = "book",
    quote = "noun · the land along the edge of a sea, lake or other large body of water.",
    quote_style = "body", quote_lines = 4,
    rows = {
        { id = "source", text = "Oxford · 1 of 4", arrow = true },
        { id = "full", text = "Full entry", icon = "book", arrow = true },
        { id = "wiki", text = "Wikipedia", arrow = true },
    } }
mock("reading-mock-lookup-wiki", { title = "Shore", icon = "book",
    quote = "A shore or shoreline is the fringe of land at the edge of a large body of water, "
        .. "such as an ocean, sea, or lake.", quote_style = "body", quote_lines = 4,
    rows = {
        { id = "source", text = "Wikipedia · English", arrow = true },
        { id = "full", text = "Full article", icon = "book", arrow = true },
        { id = "epub", text = "Save as EPUB", icon = "download" },
    } }, 0, { root = word_root, via = { lookup_page }, after = function(s)
        check(#s.stack == 3 and s:page().title == "Shore", "wiki mock: the Wikipedia page is the one shown")
        local shown_title
        for _, part in ipairs(s.parts or {}) do
            if part.widget and part.widget.text == "Shore" then shown_title = true end
        end
        check(shown_title, "wiki mock: the painted header is the Wikipedia page's")
        check(s.stack[2] == lookup_page, "wiki mock: ← returns to the definition, not the word sheet")
        local ids = {}
        for _, r in ipairs(s:page().rows) do ids[r.id] = true end
        check(ids.source and ids.full and not ids.hl and not ids.find, "wiki mock: no row the word sheet has")
    end })
-- Translation (gallery: "Draw the translation sheet"): a subpage of the
-- passage sheet. The translation as body text; the languages (stock's
-- language choice); the whole translation with the original (stock's
-- window); Copy and Save to note (Save to note joins a note draft, built).
local passage = "La marée était descendue plus loin que personne ne s'en souvenait."
local passage_root = { name = "mock_translate", title = "Selected passage", quote = passage, quote_lines = 2,
    anchor = band, rows = { { id = "translate", text = "Translate", icon = "language", arrow = true } } }
mock("reading-mock-translation", { title = "Translation", icon = "language",
    quote = "The tide had gone out further than anyone could remember.", quote_style = "body", quote_lines = 4,
    rows = {
        { id = "langs", text = "French \u{2192} English", arrow = true },
        { id = "full", text = "Full translation", icon = "book", arrow = true },
        { id = "copy", text = "Copy", icon = "copy" },
        { id = "note", text = "Save to note", icon = "note" },
    } }, 0, { root = passage_root, after = function(s)
        check(#s.stack == 2 and s:page().title == "Translation", "translation mock: a subpage of the passage sheet")
        local ids = {}
        for _, r in ipairs(s:page().rows) do ids[r.id] = true end
        check(ids.copy and ids.note and ids.langs, "translation mock: Copy, Save to note, the languages")
        check(s:bounds().y >= boxFor(0).y + boxFor(0).h or s:bounds().y + s:bounds().h <= boxFor(0).y,
            "translation mock: clear of the passage")
    end })
-- The wait: one exit, the sheet's × (it cancels the lookup); no second Cancel.
mock("reading-mock-lookup-wait", { name = "mock_wait", title = "Looking up…", icon = "book", anchor = band,
    quote = "shore", quote_lines = 1, rows = {} }, 0)
-- D2 footnote: at the screen edge away from the reference.
mock("reading-mock-footnote", { name = "mock_footnote", title = "Note 12", icon = "sheet-note",
    quote = "The harbour lights were moved inland in 1893, after the second storm.", quote_lines = 4,
    rows = { { id = "go", text = "Go to note", arrow = true } } }, 2, { body_ink = true })
-- D4 find bar (round 4): one control row under the sheet's header.
-- - Header: ← back to all results (the bar is a step after the results
--   list, so the sheet's own Back is "All results"), the query and count, ×.
-- - One pair row: Previous and Next; hold either for the first or last
--   match (stock's holds), with no standing hint (TX1: the list ← reaches
--   every match, so the hold is a shortcut, not the only way).
-- - Placement: the bottom edge, above the page footer, so it stays put
--   from match to match; when the current match would be under it, it sits
--   directly above the match (the reader sheet's own anchor), so it never
--   covers the match. It closes on the next page turn the reader makes by
--   hand (gallery QR18, was Q18).
local footer_top = H - 110
local function findBar(row)
    local root = { name = "mock_find_root", title = "Search results (12)", rows = {},
        limits_func = function(t) return t, footer_top - 8 end }
    local m = boxFor(row)
    if m.y + m.h > footer_top - 330 then
        root.anchor = function() return { y = m.y, h = footer_top - m.y, pad = 4 }, false end
    end
    return root
end
local bar = { title = "“shore” · 3 of 12",
    pairs = { { { text = "Previous" }, { text = "Next" } } }, rows = {} }
local function clearOfMatch(row, label)
    return function(s)
        local b, m = s:bounds(), boxFor(row)
        -- The match's text, inside the 6 px band spacing of boxFor.
        local text_top, text_bottom = m.y + 6, m.y + m.h - 6
        check(#s.stack == 2, label .. ": ← goes back to all results")
        check(b.y >= text_bottom or b.y + b.h <= text_top, label .. ": the bar does not cover the match")
        check(b.y + b.h <= footer_top, label .. ": above the page footer")
        check(b.h <= 360, label .. ": one control row under the header (" .. b.h .. " px)")
    end
end
mock("reading-mock-find-bar", bar, 2, { root = findBar(2), after = clearOfMatch(2, "find bar") })
mock("reading-mock-find-bar-low", bar, 13, { root = findBar(13), after = clearOfMatch(13, "find bar, match low") })

-- 6. Built (6.1): the find bar through patches/2-fern-reading-find.lua, over
--    stock's ReaderSearch:gotoResultsItem with a stand-in reader (match boxes
--    at a page row, the footer 110 px tall). Stock's ButtonDialog row is
--    built and replaced by the Fern bar.
local Find = dofile("/patches/2-fern-reading-find.lua")
local ReaderSearch = require("apps/reader/modules/readersearch")
local function builtFind(row, name)
    for _, mode in ipairs({ false, true }) do
        KOBO_COLOR = mode
        local ok_b, err_b = pcall(function()
            local items = {}
            for k = 1, 12 do items[k] = { start = "r" .. k, ["end"] = "r" .. k .. "e" } end
            local search = setmetatable({ last_search_text = "shore", result_menu = { item_table = items },
                ui = { rolling = { onGotoXPointer = function() end },
                    link = { addCurrentLocationToStack = function() end },
                    document = { getTextFromXPointers = function() end,
                        getScreenBoxesFromPositions = function() return { boxFor(row) } end },
                    highlight = { clear = function() end },
                    view = { footer_visible = true, footer = { getHeight = function() return 110 end } },
                    handleEvent = function() end },
                view = {}, dialog = {} }, { __index = ReaderSearch })
            search:gotoResultsItem(3)
            local s = top_sheet()
            check(s and s.name == "fern_find_bar", name .. ": the Fern bar replaces stock's row")
            paint(name .. (mode and "-color" or ""), row)
            local b, m = s:bounds(), boxFor(row)
            check(b.y >= m.y + m.h - 6 or b.y + b.h <= m.y + 6, name .. ": the bar does not cover the match")
            check(b.y + b.h <= footer_top, name .. ": above the page footer")
            check(b.h <= 360, name .. ": one control row (" .. b.h .. " px)")
            check(s:page().title == "\u{201C}shore\u{201D} · 3 of 12", name .. ": header " .. tostring(s:page().title))
        end)
        check(ok_b, name .. ": " .. tostring(err_b))
        closeAll()
    end
    KOBO_COLOR = false
end
builtFind(2, "reading-built-find-bar")
builtFind(13, "reading-built-find-bar-low")

-- 7. Built (6.1): the footnote sheet through patches/2-fern-reading-footnote.lua
--    over stock's FootnoteWidget (MuPDF lays the note out), as ReaderLink
--    shows it: the reference high on the page (sheet at the bottom), then
--    low (sheet at the top).
local Footnote = dofile("/patches/2-fern-reading-footnote.lua")
local ReaderLink = require("apps/reader/modules/readerlink")
local FootnoteWidget = require("ui/widget/footnotewidget")
local function builtFootnote(link_y, mark_line, name)
    for _, mode in ipairs({ false, true }) do
        KOBO_COLOR = mode
        local ok_f, err_f = pcall(function()
            Footnote.pending = { link = { a_xpointer = "/a", link_y = link_y },
                document = { getTextFromXPointer = function() return "12" end } }
            local popup = FootnoteWidget:new{
                html = "<p>The harbour lights were moved inland in 1893, after the second storm.</p>",
                doc_font_size = 40, doc_margins = { left = 110, right = 110, top = 40, bottom = 40 },
                close_callback = function() end, follow_callback = function() end,
            }
            Footnote.pending = nil
            UIManager:show(popup)
            underlay(mark_line)
            popup:paintTo(screen.bb, 0, 0)
            emit(name .. (mode and "-color" or ""))
            local f = popup._fern_frame
            check(f and f.w < W, name .. ": the sheet's frame, inset")
            check(f and (f.y + f.h < link_y - 10 or f.y > link_y + 60), name .. ": the reference stays in view")
            check(popup._fern_targets and #popup._fern_targets == 2, name .. ": × and Go to note")
            UIManager:close(popup)
        end)
        Footnote.pending = nil
        check(ok_f, name .. ": " .. tostring(err_f))
        closeAll()
    end
    KOBO_COLOR = false
end
builtFootnote(top + 2 * line_h + 20, 2, "reading-built-footnote")
builtFootnote(top + 14 * line_h + 20, 14, "reading-built-footnote-low")
-- 8. Real panel row while a manual progress request waits.
local Sync = dofile("/patches/2-fern-reading-sync.lua")
local Kobo = dofile("/patches/KoboMenuPanel.lua")
for _, mode in ipairs({ false, true }) do
    KOBO_COLOR = mode
    local network = require("ui/network/manager")
    local old = network.willRerunWhenOnline
    network.willRerunWhenOnline = function() return true end
    local item = { text = "Push progress from this device now", callback = function()
        network:willRerunWhenOnline(function() end)
    end }
    Sync.adjust("kosync", { item }, { name = "kosync", ui = {} })
    local tab = Kobo.tab("book", "Book", "book", "Progress sync", { item })
    local panel = Kobo.Panel:new{ host = "reader", ui = {}, top = 117, tab_item_table = { tab } }
    panel:onMenuSelect(item)
    underlay()
    panel:paintTo(screen.bb, 0, 0)
    local detail = item.mandatory_func()
    local drawn
    for _, part in ipairs(panel.parts.rows[1].widget.parts) do
        local widget = part.widget
        if widget and widget.text == detail and widget.getFittedText then drawn = widget:getFittedText() end
    end
    check(detail == "Checking… · Cancel" and drawn == detail, "sync: Cancel is visible in the waiting row")
    emit("reading-sync-checking" .. (mode and "-color" or ""))
    panel:onMenuSelect(item)
    check(not item.mandatory_func(), "sync: the waiting row cancels in one tap")
    network.willRerunWhenOnline = old
    network._fern_sync_willRerunWhenOnline = nil
end
-- 9. The built Book tab, stock's page bookmark toggle, and the shared Undo.
local Screens = dofile("/patches/kobo-menu-screens.lua")(Kobo)
local ReaderBookmark = require("apps/reader/modules/readerbookmark")
for _, mode in ipairs({ false, true }) do
    KOBO_COLOR = mode
    local noted = { page = 62, note = "Return to this page." }
    local ui = {
        paging = {}, document = {}, handleEvent = function() end,
        annotation = {
            annotations = { noted },
            addItem = function(self, item) self.annotations[1] = item; return 1 end,
        },
    }
    local view = { state = { page = 62 }, dogear_visible = true,
        dogear = { onSetDogearVisibility = function() end, getRefreshRegion = function() return Geom:new{} end },
        footer = { maybeUpdateFooter = function() end } }
    ui.bookmark = setmetatable({ ui = ui, view = view }, { __index = ReaderBookmark })
    local tabs = Screens.reader(ui)(function() end, function(text) return { text = text } end,
        "kopt", function() return {} end)
    local row
    for _, item in ipairs(tabs[1]) do
        if item.text == "Bookmark this page" then row = item; break end
    end
    local panel = Kobo.Panel:new{ host = "reader", ui = ui, top = 117, tab_item_table = tabs }
    UIManager:show(panel)
    panel:onMenuSelect(row)
    local undo = Undo.current()
    check(undo and undo.message == "Bookmark removed" and not row.checked_func(), "Book tab: remove and offer Undo")
    underlay()
    panel:paintTo(screen.bb, 0, 0)
    if undo then
        undo:paintTo(screen.bb, 0, 0)
        emit("reading-bookmark-undo" .. (mode and "-color" or ""))
        undo:runUndo()
    end
    check(row.checked_func() and ui.annotation.annotations[1] == noted, "Book tab: Undo restores the noted bookmark")
    UIManager:close(panel)
end
step("checks failed " .. fails)
if fails > 0 then error("reading scene checks failed: " .. fails) end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
