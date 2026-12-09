-- Render scene for the reader context sheets (patches/2-kobo-reader-sheets.lua
-- and patches/KoboActionSheet.lua) over the pinned stock ReaderHighlight.
-- Run: KOBO_RENDER_SCRIPT=$PWD/tests/menu-render/scene-reader-sheets.lua \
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
        annotation = { annotations = annotations },
        bookmark = { display_prefix = { note = "\u{F040} ", highlight = "\u{2592} " },
            showBookmarkDetails = function(_, i) log[#log + 1] = "details:" .. i end },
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

-- 1. Selected passage (narrated book), More, Text tools.
local hl = newHighlight(lines[1], 0)
hl:onShowHighlightMenu()
local sheet = paint("reader-sheet-passage", 0)
check(sheet.name == "kobo_selection_sheet" and hl.highlight_dialog == sheet, "passage sheet is highlight_dialog")
check(sheet.frame_y > boxFor(0).y + boxFor(0).h, "passage sheet anchored below selection (stock setting center)")
local root_y = sheet.frame_y
gesture(sheet, "tap", center(sheet, "more"))
paint("reader-sheet-passage-more", 0)
check(sheet.frame_y == root_y, "More keeps the top edge")
gesture(sheet, "tap", center(sheet, "text_tools"))
paint("reader-sheet-text-tools", 0)
check(sheet.frame_y == root_y, "Text tools keeps the top edge")
gesture(sheet, "touch", center(sheet, "back"))
paint("reader-sheet-back-pressed", 0)
gesture(sheet, "hold", center(sheet, "13_hello_plugin"))
check(log[#log] == "hello_hold", "unknown plugin hold reaches native hold_callback")
gesture(sheet, "tap", center(sheet, "back"))
gesture(sheet, "tap", center(sheet, "back"))
check(#sheet.stack == 1 and sheet.frame_y == root_y, "Back returns to the root page in place")
-- Press feedback paints over the touched row (regional).
gesture(sheet, "touch", center(sheet, "02_highlight"))
paint("reader-sheet-passage-pressed", 0)
gesture(sheet, "tap", center(sheet, "16_play_aligned"))
check(log[#log - 1] == "aligned" and not top_sheet(), "Play narration runs the fork action, which closes the sheet")
check(hl.highlight_dialog == nil, "highlight_dialog cleared")

-- Not modal (stock ButtonDialog): a result window (View HTML, Translate,
-- Wikipedia open TextViewer/DictQuickLookup) stacks above the sheet and gets
-- the taps; the sheet and the selection stay.
hl = newHighlight(lines[1], 0)
hl:onShowHighlightMenu()
sheet = top_sheet()
local TextViewer = require("ui/widget/textviewer")
local viewer = TextViewer:new{ title = "Selection HTML", text = "<p>The shore</p>", width = 900, height = 700 }
UIManager:show(viewer)
check(top_sheet() == viewer, "result window opens above the sheet")
viewer:paintTo(screen.bb, 0, 0) -- lays out its centered frame
local before_clear = #log
-- The viewer is centered; its middle also lies inside the sheet below it.
UIManager:sendEvent(Event:new("Gesture", { ges = "tap", time = 0,
    pos = Geom:new{ x = math.floor(W / 2), y = math.floor(H / 2), w = 0, h = 0 } }))
check(sheet.visible and #log == before_clear, "tap on the result window does not reach the sheet")
UIManager:close(viewer)
check(top_sheet() == sheet, "sheet back on top after the result closes")
closeAll()

-- Outside tap clears a pending selection like stock.
hl = newHighlight(lines[1], 0)
hl:onShowHighlightMenu()
sheet = top_sheet()
gesture(sheet, "tap", Geom:new{ x = 20, y = H - 200, w = 0, h = 0 })
check(not top_sheet() and log[#log] == "clear", "outside tap closes and clears selection")

-- 2. Selection near the bottom pops up above it.
hl = newHighlight(lines[2], 13)
hl:onShowHighlightMenu()
sheet = paint("reader-sheet-passage-above", 13)
check(sheet.frame_y + sheet.frame_h <= boxFor(13).y, "sheet above a low selection")
closeAll()

-- 3. No original narration: voice action first.
hl = newHighlight(lines[1], 0, { narrated = false })
hl:onShowHighlightMenu()
paint("reader-sheet-passage-tts", 0)
closeAll()

-- 4. Single word (stock word signal through the real onHoldRelease), link, handmade TOC.
hl = newHighlight("shore", 0)
G_reader_settings:saveSetting("highlight_action_on_single_word", true)
hl.is_word_selection = true
hl:onHoldRelease()
G_reader_settings:delSetting("highlight_action_on_single_word")
check(top_sheet() and top_sheet().kind == "word", "single word via stock onHoldRelease")
paint("reader-sheet-word", 0)
gesture(top_sheet(), "tap", center(top_sheet(), "more"))
paint("reader-sheet-word-more", 0)
check(top_sheet():page().title == "Word actions", "word More title")
closeAll()
hl = newHighlight("the shore", 0, { link = { link = "#note1" } })
hl:onShowHighlightMenu()
paint("reader-sheet-link", 0)
closeAll()
hl = newHighlight(lines[1], 0, { handmade = true })
hl:onShowHighlightMenu()
gesture(top_sheet(), "tap", center(top_sheet(), "more"))
paint("reader-sheet-handmade-more", 0)
closeAll()

-- 5. Saved highlight, Adjust selection, More; note; chooser.
hl = newHighlight(lines[1], 0)
hl.hold_pos = nil
hl:showChooseHighlightDialog({ 1 })
sheet = paint("reader-sheet-highlight", 0)
check(sheet.name == "edit_highlight_dialog", "saved highlight sheet")
gesture(sheet, "tap", center(sheet, "adjust"))
paint("reader-sheet-highlight-adjust", 0)
local updates = {}
hl.updateHighlight = function(_, i, side, dir, by_char) updates[#updates + 1] = table.concat({ i, side, dir, tostring(by_char) }, ":") end
gesture(sheet, "hold", center(sheet, "End later"))
gesture(sheet, "tap", center(sheet, "Start earlier"))
check(updates[1] == "1:1:1:true" and updates[2] == "1:0:-1:true", "boundary hold toggles character mode")
gesture(sheet, "tap", center(sheet, "back"))
gesture(sheet, "tap", center(sheet, "more"))
paint("reader-sheet-highlight-more", 0)
gesture(sheet, "tap", center(sheet, "selection"))
paint("reader-sheet-saved-selection", 0)
check(#sheet.stack == 3 and hl.highlight_dialog == sheet, "text selection actions open as a subpage")
closeAll()
hl:showChooseHighlightDialog({ 2 })
paint("reader-sheet-note", 0)
closeAll()
hl:showChooseHighlightDialog({ 1, 2 })
paint("reader-sheet-chooser", 0)
closeAll()

-- 5b. Fourteen overlapping highlights: paged inside the screen.
hl = newHighlight(lines[1], 6)
local many = {}
for i = 1, 14 do
    hl.ui.annotation.annotations[i] = { text = ("Highlight %d: %s"):format(i, lines[i % #lines + 1]),
        drawer = "lighten", pos0 = { page = 1 }, note = i % 4 == 0 and "A note" or nil }
    many[i] = i
end
hl:showChooseHighlightDialog(many)
sheet = paint("reader-sheet-chooser-many", 6)
check(sheet.frame_y >= 0 and sheet.frame_y + sheet.frame_h <= H, "chooser inside the screen")
check(sheet.frame_y >= boxFor(6).y + boxFor(6).h or sheet.frame_y + sheet.frame_h <= boxFor(6).y,
    "chooser clear of the highlight")
gesture(sheet, "tap", center(sheet, "next_rows"))
paint("reader-sheet-chooser-many-2", 6)
closeAll()

-- 5c. Placement when the page with its quote fits on neither side: the quote
--     goes first; a long highlight gets pages of three rows; a very long one
--     gets the whole page at the screen edge on the roomier side.
local function target(sh, id)
    for _, t in ipairs(sh.targets) do if t.id == id then return t end end
end
local function facts(sh)
    local rows, quote = 0, false
    for _, t in ipairs(sh.targets) do if t.row then rows = rows + 1 end end
    for _, part in ipairs(sh.parts) do
        local w = part.widget
        if w and type(w.text) == "string" and w.text:sub(1, 3) == "\u{201C}" then quote = true end
    end
    return rows, quote, target(sh, "next_rows") ~= nil
end
local function savedAt(first, count)
    local text, boxes = {}, {}
    for row = first, first + count - 1 do
        text[#text + 1] = lines[row % #lines + 1]
        boxes[#boxes + 1] = boxFor(row)
    end
    local h = newHighlight(table.concat(text, " "), first)
    h.hold_pos = nil
    h.ui.annotation.annotations[1].text = table.concat(text, " ")
    h.getHighlightVisibleBoxes = function() return boxes end
    h:showChooseHighlightDialog({ 1 })
    return h, top_sheet(), boxes[1].y, boxes[#boxes].y + boxes[#boxes].h
end
local function apart(sh, y0, y1) return sh.frame_y >= y1 or sh.frame_y + sh.frame_h <= y0 end
local y0, y1, rows, quote, pager
hl, sheet, y0, y1 = savedAt(5, 2)
paint("reader-sheet-highlight-mid", 5, 2)
rows, quote, pager = facts(sheet)
check(rows == 5 and not quote and not pager, "mid-screen highlight: quote dropped, five rows, no pager")
check(apart(sheet, y0, y1), "mid-screen highlight: sheet clear of the highlight")
gesture(sheet, "tap", center(sheet, "adjust"))
paint("reader-sheet-highlight-mid-adjust", 5, 2)
check(apart(sheet, y0, y1), "mid-screen highlight: Adjust selection clear of the highlight")
-- 5e. A pressed boundary button: the tint follows its rounded corners.
local pressed = target(sheet, "End later")
gesture(sheet, "touch", center(sheet, "End later"))
paint("reader-sheet-pair-pressed", 5, 2)
local function gray(x, y) return screen.bb:getPixel(x, y):getColor8().a end
local px, py, pw, ph = pressed.screen.x, pressed.screen.y, pressed.screen.w, pressed.screen.h
local paper = gray(px - 2, py - 2)
check(gray(px + math.floor(pw / 2), py + math.floor(ph / 2) - 30) < paper - 8, "pressed pair button is tinted")
check(gray(px, py) == paper and gray(px + pw - 1, py) == paper and gray(px, py + ph - 1) == paper
    and gray(px + pw - 1, py + ph - 1) == paper, "press tint stays inside the rounded pair button")
closeAll()
hl, sheet, y0, y1 = savedAt(3, 6)
paint("reader-sheet-highlight-tall", 3, 6)
rows, quote, pager = facts(sheet)
check(rows == 3 and not quote and pager, "six-line highlight: pages of three rows")
check(apart(sheet, y0, y1), "six-line highlight: sheet clear of the highlight")
closeAll()
hl, sheet, y0, y1 = savedAt(3, 8)
paint("reader-sheet-highlight-very-tall", 3, 8)
rows, quote, pager = facts(sheet)
check(rows == 5 and not pager, "eight-line highlight mid-screen: the whole page, no one-row pager")
check(sheet.frame_y + sheet.frame_h > H - 40 and sheet.frame_y > (y0 + y1) / 2,
    "eight-line highlight: bottom edge, most of the highlight visible")
closeAll()

-- 5f. Placement at the limits, on a 62 px line grid, portrait and landscape:
--     a page a few pixels too tall is shown whole, a page is never one row,
--     an edge sheet leaves the adjusted end of a highlight in view, and a
--     sheet that loses its anchor keeps the edge that was next to the text.
local function orient(w, h)
    W, H = w, h
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
end
local grid_h, grid_top = 62, 140
local function gridBoxes(first, count)
    local boxes = {}
    for row = first, first + count - 1 do
        boxes[#boxes + 1] = { x = 90, y = grid_top + row * grid_h, w = W - 180, h = 54 }
    end
    return boxes
end
local function gridPaint(name, boxes)
    screen.bb:fill(BB.COLOR_WHITE)
    for _, b in ipairs(boxes) do screen.bb:paintRect(b.x, b.y, b.w, b.h, BB.Color8(0xDC)) end
    for row = 0, math.floor((H - 120 - grid_top) / grid_h) - 1 do
        TextWidget:new{ text = lines[row % 4 + 1], face = body_face }:paintTo(screen.bb, 100, grid_top + row * grid_h + 8)
    end
    screen.bb:paintRect(0, 128, W, 2, BB.COLOR_DARK_GRAY)
    screen.bb:paintRect(0, H - 110, W, 2, BB.COLOR_DARK_GRAY)
    top_sheet():paintTo(screen.bb, 0, 0)
    emit(name)
end
local long_text = table.concat(lines, " ")
local function gridSelection(first, count)
    local boxes = gridBoxes(first, count)
    local h = newHighlight(long_text, 0)
    h.hold_pos = { x = 300, y = boxes[1].y + 10 }
    h.selected_text.sboxes = boxes
    h:onShowHighlightMenu()
    return h, top_sheet(), boxes
end
-- index 1: the saved highlight; 2: the saved note. `show(boxes)` changes
-- what is visible afterward (nil: the highlight left the page).
local function gridSaved(index, first, count)
    local boxes = gridBoxes(first, count)
    local visible = boxes
    local h = newHighlight(long_text, 0)
    h.hold_pos = nil
    h.ui.annotation.annotations[1].text = long_text
    h.ui.annotation.annotations[2].note = "Return to this passage when the chapter about the harbor comes back; "
        .. "it explains why she waits at the gate every morning and what the boat means to her."
    h.getHighlightVisibleBoxes = function() return visible end
    h.updateHighlight = function() end
    h:showChooseHighlightDialog({ index })
    return h, top_sheet(), boxes, function(b) visible = b end
end
local function runTasks()
    for _ = 1, 4 do UIManager:_checkTasks() end
end
local margin, shadow = Sheet.u(8), Sheet.u(2)
local boxes, show
-- A one-line note in the middle of the page: six pixels short above it.
hl, sheet, boxes = gridSaved(2, 11, 1)
gridPaint("reader-sheet-note-mid-line", boxes)
rows, quote, pager = facts(sheet)
check(rows == 5 and quote and not pager, "one-line note mid-page: the whole sheet, no pager")
check(apart(sheet, boxes[1].y, boxes[1].y + boxes[1].h), "one-line note mid-page: clear of the line")
check(sheet.frame_y >= shadow and sheet.frame_y < margin and sheet.frame_y + sheet.frame_h + shadow <= H,
    "one-line note mid-page: the missing pixels come from the screen margin")
closeAll()
-- A note well short of fitting is paged inside the usual margin, as before.
hl, sheet, boxes = gridSaved(2, 9, 4)
rows, quote, pager = facts(sheet)
check(rows == 3 and quote and pager, "four-line note mid-page: pages of three rows")
check(apart(sheet, boxes[1].y, boxes[4].y + boxes[4].h) and sheet.frame_y >= margin
    and sheet.frame_y + sheet.frame_h <= H - margin, "four-line note mid-page: beside the text, inside the margin")
closeAll()
orient(1680, 1264)
margin, shadow = Sheet.u(8), Sheet.u(2)
-- Landscape, four lines in the middle: one row would fit on either side.
hl, sheet, boxes = gridSelection(6, 4)
gridPaint("reader-sheet-landscape-passage-mid", boxes)
rows, quote, pager = facts(sheet)
check(rows == 5 and not pager, "landscape four-line selection: the whole sheet, not one row a page")
check(sheet.frame_y + sheet.frame_h == H - margin and sheet.frame_y >= margin, "landscape four-line selection: at the screen edge")
closeAll()
-- Three lines: two rows a page fit beside them, so the text stays clear.
hl, sheet, boxes = gridSelection(7, 3)
gridPaint("reader-sheet-landscape-passage-two-rows", boxes)
rows, quote, pager = facts(sheet)
check(rows == 2 and pager, "landscape three-line selection: two rows a page")
check(apart(sheet, boxes[1].y, boxes[3].y + boxes[3].h), "landscape three-line selection: clear of the text")
closeAll()
-- A one-line note near the top: six pixels short below it.
hl, sheet, boxes = gridSaved(2, 4, 1)
gridPaint("reader-sheet-landscape-note-upper", boxes)
rows, quote, pager = facts(sheet)
check(rows == 5 and quote and not pager, "landscape one-line note: the whole sheet, no pager")
check(apart(sheet, boxes[1].y, boxes[1].y + boxes[1].h) and sheet.frame_y + sheet.frame_h + shadow <= H,
    "landscape one-line note: clear of the line, shadow on the screen")
closeAll()
-- Eight lines, Adjust selection: no side holds the page.
hl, sheet, boxes = gridSaved(1, 4, 8)
gesture(sheet, "tap", center(sheet, "adjust"))
gridPaint("reader-sheet-landscape-adjust", boxes)
check(sheet.frame_y + sheet.frame_h == H - margin, "landscape eight lines: Adjust selection opens at the bottom edge")
gesture(sheet, "tap", center(sheet, "End later"))
runTasks()
gridPaint("reader-sheet-landscape-adjust-end", boxes)
check(sheet.frame_y == margin, "End later: the sheet goes to the top edge")
check(sheet.frame_y + sheet.frame_h <= boxes[7].y, "End later: the last two lines of the highlight are in view")
local settled = sheet.frame_y
gesture(sheet, "tap", center(sheet, "End earlier"))
runTasks()
check(sheet.frame_y == settled, "End earlier: the sheet stays at the top edge")
gesture(sheet, "tap", center(sheet, "Start earlier"))
runTasks()
gridPaint("reader-sheet-landscape-adjust-start", boxes)
check(sheet.frame_y + sheet.frame_h == H - margin, "Start earlier: the sheet goes to the bottom edge")
check(sheet.frame_y >= boxes[2].y + boxes[2].h, "Start earlier: the first two lines of the highlight are in view")
gesture(sheet, "tap", center(sheet, "back"))
check(#sheet.stack == 1, "Back from Adjust selection")
closeAll()
orient(1264, 1680)
margin, shadow = Sheet.u(8), Sheet.u(2)
-- The highlight leaves the page while its sheet sits above it without the
-- quote: the quote comes back and the sheet grows up, not down over the text.
hl, sheet, boxes, show = gridSaved(1, 10, 8)
rows, quote, pager = facts(sheet)
check(rows == 5 and not quote and sheet.frame_y + sheet.frame_h <= boxes[1].y, "low highlight: above it, without the quote")
local short_top = sheet.frame_y
show(nil)
sheet:reanchor()
gridPaint("reader-sheet-highlight-anchor-lost", {})
rows, quote, pager = facts(sheet)
check(rows == 5 and quote and not pager, "anchor lost: the whole page with its quote")
check(sheet.frame_y == margin and sheet.frame_y < short_top, "anchor lost: the sheet grows up from its place")
check(sheet.frame_y + sheet.frame_h <= H - margin, "anchor lost: inside the screen")
closeAll()

-- 5d. Never centered: no visible boxes means the hold position, else the
--     bottom of the screen.
hl = newHighlight(lines[1], 0)
hl.selected_text.sboxes = nil
hl.hold_pos = { x = 300, y = 500, page = 1 }
hl:onShowHighlightMenu()
sheet = paint("reader-sheet-no-boxes-hold")
check(sheet.frame_y > 500 and sheet.frame_y < 600, "no boxes: sheet opens under the hold position")
closeAll()
hl = newHighlight(lines[1], 0)
hl.selected_text.sboxes = nil
hl.hold_pos = nil
hl:onShowHighlightMenu()
sheet = paint("reader-sheet-no-boxes")
check(sheet.frame_y + sheet.frame_h > H - 40, "no boxes and no hold: bottom of the screen, not centered")
closeAll()

-- 6. Color rendering.
KOBO_COLOR = true
hl = newHighlight(lines[1], 0)
hl:onShowHighlightMenu()
paint("reader-sheet-passage-color", 0)
closeAll()
hl, sheet = savedAt(5, 2)
gesture(sheet, "tap", center(sheet, "adjust"))
pressed = target(sheet, "End later")
sheet:paintTo(screen.bb, 0, 0)
gesture(sheet, "touch", center(sheet, "End later"))
paint("reader-sheet-pair-pressed-color", 5, 2)
local function rgb(x, y)
    local c = screen.bb:getPixel(x, y):getColorRGB32()
    return c.r * 65536 + c.g * 256 + c.b
end
px, py, pw, ph = pressed.screen.x, pressed.screen.y, pressed.screen.w, pressed.screen.h
check(rgb(px + math.floor(pw / 2), py + math.floor(ph / 2) - 30) ~= rgb(px - 2, py - 2), "color: pressed pair button is tinted")
check(rgb(px, py) == rgb(px - 2, py - 2) and rgb(px + pw - 1, py + ph - 1) == rgb(px - 2, py - 2),
    "color: press tint stays inside the rounded pair button")
closeAll()
KOBO_COLOR = false
step("checks failed " .. fails)
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
