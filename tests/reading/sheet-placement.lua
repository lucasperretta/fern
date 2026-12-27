-- run-host:
-- covers: patches/KoboActionSheet.lua patches/2-kobo-reader-sheets.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- tier: everyday
-- Where a sheet goes beside the text (KoboActionSheet.lua): under or over the selection, never over it while
-- it fits, on the same side for its subpages, paged or without its quote when the room is short, and at a
-- screen edge as the last resort. On its own and through the reader's sheets (2-kobo-reader-sheets.lua).
-- Texts have fixed heights here, so the numbers do not depend on a font.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
-- Medium: the look whose glyphs come from the generated icon sets. Stronger ones tint glyphs at run time.
local k = T.koreader{ color = false, settings = { kobo_theme_intensity = "medium" } }
local UIManager, Geom = k.ui.manager, require("ui/geometry")
local W = T.use("highlights")
local widgets = T.use("widgets")
-- One-line labels; a quote fills the lines it is given.
function widgets.TextBoxWidget:getSize()
    return Geom:new{ w = self.width, h = self.text:sub(1, 3) == "\u{201C}" and self.height or 40 }
end
function widgets.TextWidget:getSize() return Geom:new{ w = 10 * #self.text, h = 30 } end

local Real = T.patch("KoboActionSheet")
local R = T.patch("2-kobo-reader-sheets")
local u = Real.u
local SH
local function turn(rotation)
    k.screen:setRotationMode(rotation)
    SH = k.screen:getHeight()
end
turn(0)
local shown -- the last window opened
local show = UIManager.show
function UIManager:show(widget, ...) shown = widget; return show(self, widget, ...) end
local function last() return shown end
-- Runs what is due and says how many tasks were waiting.
local function flush()
    local waiting = #UIManager._task_queue
    k.ui.tick()
    return waiting
end
local marked = 0
local function mark() marked = #k.ui.refreshes end
local function refreshes() return #k.ui.refreshes - marked end

local function rowsOf(n, prefix)
    local rows = {}
    for i = 1, n do rows[i] = { id = (prefix or "r") .. i, text = "Row " .. i, callback = function() end } end
    return rows
end
local function ids(sh)
    local out = {}
    for _, t in ipairs(sh.targets) do out[#out + 1] = t.id end
    return table.concat(out, ",")
end
local function target(sh, id)
    for _, t in ipairs(sh.targets) do if t.id == id then return t end end
end
local function tap(sh, id)
    local r = target(sh, id).screen
    sh:onTapSheet(nil, { pos = Geom:new{ x = r.x + math.floor(r.w / 2), y = r.y + math.floor(r.h / 2), w = 0, h = 0 } })
end
local function clear(sh, y0, y1, msg)
    check(sh.frame_y >= y1 or sh.frame_y + sh.frame_h <= y0,
        ("%s: frame %d..%d clear of %d..%d"):format(msg, sh.frame_y, sh.frame_y + sh.frame_h, y0, y1))
end
local top_lim, bottom_lim = u(8), SH - u(8)
local function inside(sh, msg)
    check(sh.frame_y >= top_lim and sh.frame_y + sh.frame_h <= bottom_lim,
        ("%s: frame %d..%d inside %d..%d"):format(msg, sh.frame_y, sh.frame_y + sh.frame_h, top_lim, bottom_lim))
end

-- A selection sheet over the real widget opens below the text even with
--    the stock setting saved as "center".
k.settings.highlight_dialog_position = "center"
local hl = W.highlight{ audiobook = W.narrated }
R.showSelection(hl)
local sheet = last()
eq(sheet.frame_y, 345, "real sheet opens just below the selection")

-- Subpages keep the anchored edge; Back returns to the same place.
local function bandAt(y0, y1) return function() return { y = y0, h = y1 - y0 }, true end end
local small = { title = "Root", rows = rowsOf(3) }
small.rows[1].page = { title = "Tall", rows = rowsOf(12, "t") }
sheet = Real:new{ title = small.title, rows = small.rows, anchor = bandAt(700, 760) }
UIManager:show(sheet)
eq(sheet.frame_y, 760, "root below the band")
local root_h = sheet.frame_h
mark()
tap(sheet, "r1")
eq(sheet.frame_y, 760, "taller subpage keeps the top edge below the text")
clear(sheet, 700, 760, "subpage"); inside(sheet, "subpage")
check(target(sheet, "next_rows") ~= nil, "subpage too tall for its side is paged")
local repaint = k.ui.refreshes[#k.ui.refreshes].region
eq(repaint.y, 760, "repaint starts at the sheet, not above it")
check(repaint.h <= bottom_lim - 760 + u(2), "repaint limited to the sheet's side")
tap(sheet, "back")
eq(sheet.frame_y, 760, "Back: same place"); eq(sheet.frame_h, root_h, "Back: root height")
UIManager:close(sheet)
-- Placed above: the bottom edge stays on the text.
sheet = Real:new{ title = small.title, rows = small.rows, anchor = bandAt(1300, 1360) }
UIManager:show(sheet)
eq(sheet.frame_y + sheet.frame_h, 1300, "root above a low band")
tap(sheet, "r1")
eq(sheet.frame_y + sheet.frame_h, 1300, "subpage keeps the bottom edge above the text")
clear(sheet, 1300, 1360, "subpage above"); inside(sheet, "subpage above")
UIManager:close(sheet)

-- Adjust selection: the highlight grows under the sheet, which moves.
local grow = { y0 = 700, y1 = 760 }
sheet = Real:new{ title = "Saved", rows = rowsOf(3),
    anchor = function() return { y = grow.y0, h = grow.y1 - grow.y0 }, true end }
UIManager:show(sheet)
eq(sheet.frame_y, 760, "below before the move")
grow.y1 = 1450 -- End later extended the highlight down the page
sheet:reanchor()
clear(sheet, grow.y0, grow.y1, "after End later"); inside(sheet, "after End later")
local above_y = sheet.frame_y
grow.y1 = 1500
sheet:reanchor()
eq(sheet.frame_y, above_y, "stays on its side while it still fits")
UIManager:close(sheet)
-- Through the reader patch: a boundary move schedules the re-placement.
hl = W.highlight{ audiobook = W.narrated }
hl.hold_pos = nil
local vis = { { x = 90, y = 300, w = 900, h = 40 } }
function hl:getHighlightVisibleBoxes() return vis end
function hl:updateHighlight() vis = { { x = 90, y = 300, w = 900, h = 40 }, { x = 90, y = 900, w = 900, h = 40 } } end
R.showHighlight(hl, 1)
sheet = last()
tap(sheet, "adjust")
tap(sheet, "End later")
eq(sheet.frame_y, 345, "placement waits for the repaint")
flush()
clear(sheet, 295, 945, "sheet re-placed beside the extended highlight"); inside(sheet, "re-placed")

-- Overflow: 14 overlapping highlights page inside the screen.
hl = W.highlight{ audiobook = W.narrated }
local many = {}
for i = 1, 14 do
    hl.ui.annotation.annotations[i] = { text = "Highlight number " .. i, drawer = "lighten", pos0 = { page = 1 } }
    many[i] = i
end
function hl:getHighlightVisibleBoxes() return { { x = 90, y = 820, w = 900, h = 40 } } end
R.showChooser(hl, many)
sheet = last()
inside(sheet, "14-row chooser")
clear(sheet, 815, 865, "chooser")
check(target(sheet, "close") and target(sheet, "next_rows"), "title, × and pager visible")
local function firstRow(sh)
    for _, t in ipairs(sh.targets) do if type(t.id) == "number" then return t.id end end
end
local first_row = firstRow(sheet)
-- The pager is the panel's: both arrows always enabled, paging wraps, and
-- each arrow's target runs from its row end to the count (wider than a third).
local prev0, next0 = target(sheet, "prev_rows"), target(sheet, "next_rows")
check(prev0.enabled and next0.enabled, "both pager arrows enabled on the first page")
local row_w = next0.rect.x + next0.rect.w - prev0.rect.x
check(prev0.rect.w * 3 >= row_w and next0.rect.w * 3 >= row_w, "pager targets at least a third of the row")
check(prev0.rect.x + prev0.rect.w <= next0.rect.x, "pager targets do not overlap (the count is between them)")
local seen, pages = {}, 0
repeat
    pages = pages + 1
    for _, t in ipairs(sheet.targets) do if type(t.id) == "number" then seen[t.id] = true end end
    tap(sheet, "next_rows")
    inside(sheet, "chooser page " .. pages)
until firstRow(sheet) == first_row or pages > 20
check(pages > 1 and pages <= 20, "next on the last page wraps to the first")
local count = 0
for _ in pairs(seen) do count = count + 1 end
eq(count, 14, "every highlight reachable across pages")
tap(sheet, "prev_rows")
check(firstRow(sheet) ~= first_row, "previous on the first page wraps to the last")
tap(sheet, "next_rows")
eq(firstRow(sheet), first_row, "next from the last page returns to the first")
UIManager:close(sheet)

-- A touch on ×, a row or Back refreshes nothing. Only a painted sheet answers a touch.
sheet = Real:new{ title = small.title, rows = small.rows, anchor = bandAt(700, 760) }
UIManager:show(sheet)
for _, id in ipairs({ "close", "r1", "back" }) do
    if id == "back" then tap(sheet, "r1") end
    sheet:paintTo(k.screen.bb, 0, 0)
    flush()
    mark()
    local at = target(sheet, id).screen
    sheet:handleEvent(require("ui/event"):new("Gesture", { ges = "touch", time = 0,
        pos = Geom:new{ x = at.x + 5, y = at.y + 5, w = 0, h = 0 } }))
    flush()
    eq(refreshes(), 0, "touching " .. id .. " refreshes nothing")
end
UIManager:close(sheet)

-- A boundary tap that moves nothing costs no sheet refresh.
local function quoted(sh)
    for _, part in ipairs(sh.parts) do
        if part.widget and type(part.widget.text) == "string" and part.widget.text:sub(1, 3) == "\u{201C}" then
            return true
        end
    end
    return false
end
local function rowCount(sh)
    local n = 0
    for _, t in ipairs(sh.targets) do if t.row then n = n + 1 end end
    return n
end
local moving = { y0 = 700, y1 = 760 }
sheet = Real:new{ title = "Saved", rows = rowsOf(3),
    anchor = function() return { y = moving.y0, h = moving.y1 - moving.y0 }, true end }
UIManager:show(sheet)
local parts_before, targets_before = sheet.parts, sheet.targets
mark()
sheet:reanchor()
eq(refreshes(), 0, "same band: no refresh")
check(sheet.parts == parts_before and sheet.targets == targets_before, "same band: the sheet is not rebuilt")
-- The far end of the highlight moves: the band changes, the sheet does not.
UIManager:close(sheet)
moving = { y0 = 1300, y1 = 1360 }
sheet = Real:new{ title = "Saved", rows = rowsOf(3),
    anchor = function() return { y = moving.y0, h = moving.y1 - moving.y0 }, true end }
UIManager:show(sheet)
eq(sheet.frame_y + sheet.frame_h, 1300, "above a low band")
parts_before = sheet.parts
mark()
moving.y1 = 1440 -- End later added a line below
sheet:reanchor()
eq(refreshes(), 0, "band grew away from the sheet: no refresh")
check(sheet.parts == parts_before, "band grew away from the sheet: not rebuilt")
moving.y0 = 1226 -- Start earlier added a line above: the sheet must move
sheet:reanchor()
eq(refreshes(), 1, "band moved into the sheet: one refresh")
eq(sheet.frame_y + sheet.frame_h, 1226, "sheet follows the band")
mark()
sheet:reanchor()
eq(refreshes(), 0, "settled: no further refresh")
UIManager:close(sheet)
-- Through the reader patch: taps at a boundary that cannot move.
hl = W.highlight{ audiobook = W.narrated }
hl.hold_pos = nil
R.showHighlight(hl, 1)
sheet = last()
tap(sheet, "adjust")
local frame_before = sheet.frame_y
mark()
tap(sheet, "End later"); tap(sheet, "Start earlier")
eq(flush(), 2, "each boundary tap checks the placement after the repaint")
eq(refreshes(), 0, "boundary taps that move nothing do not refresh the sheet")
eq(sheet.frame_y, frame_before, "sheet stays put")
UIManager:close(sheet)

-- Saved highlight placement: the quote goes first, pages keep at least
-- three rows, and the last resort is the screen edge on the roomier side.
local function saved(y0, y1)
    local sh = Real:new{ title = "Saved highlight", quote = "The shore was closer", quote_lines = 2,
        quote_min_lines = 0, rows = rowsOf(5), anchor = bandAt(y0, y1) }
    UIManager:show(sh)
    return sh
end
local function overlap(sh, y0, y1)
    return math.max(0, math.min(sh.frame_y + sh.frame_h, y1) - math.max(sh.frame_y, y0))
end
sheet = saved(700, 760) -- room for everything below
check(quoted(sheet) and rowCount(sheet) == 5 and not target(sheet, "next_rows"), "roomy: quote and five rows")
eq(sheet.frame_y, 760, "roomy: below the highlight")
UIManager:close(sheet)
sheet = saved(800, 860) -- mid-screen: the page with its quote fits on neither side
check(not quoted(sheet), "mid-screen: the quote is dropped first")
check(rowCount(sheet) == 5 and not target(sheet, "next_rows"), "mid-screen: all five rows, no pager")
eq(sheet.frame_y, 860, "mid-screen: still beside the highlight")
clear(sheet, 800, 860, "mid-screen"); inside(sheet, "mid-screen")
UIManager:close(sheet)
sheet = saved(600, 1050) -- six lines: three rows per page still fit beside it
check(not quoted(sheet) and rowCount(sheet) == 3 and target(sheet, "next_rows") ~= nil, "tall: pages of three rows")
clear(sheet, 600, 1050, "tall"); inside(sheet, "tall")
tap(sheet, "next_rows")
eq(rowCount(sheet), 2, "tall: the rest on page two")
clear(sheet, 600, 1050, "tall page two"); inside(sheet, "tall page two")
UIManager:close(sheet)
sheet = saved(520, 1110) -- eight lines mid-screen: fewer than three rows would fit
check(rowCount(sheet) == 5 and not target(sheet, "next_rows"), "eight lines: the whole page, not a one-row pager")
eq(sheet.frame_y + sheet.frame_h, bottom_lim, "eight lines: at the bottom edge, the roomier side")
inside(sheet, "eight lines")
check(overlap(sheet, 520, 1110) < (1110 - 520) / 2, "eight lines: most of the highlight stays visible")
local screen_top = sheet.frame_y
sheet:push({ title = "Adjust selection", intro = "Tap to adjust.", pairs = { { { text = "a" }, { text = "b" } } } })
clear(sheet, 520, 1110, "eight lines: a short subpage goes beside the highlight again")
eq(sheet.frame_y, 1110, "short subpage sits below the highlight")
sheet:back()
eq(sheet.frame_y, screen_top, "Back returns to the screen edge")
UIManager:close(sheet)
sheet = saved(600, 1300) -- the roomier side is above: the top edge
eq(sheet.frame_y, top_lim, "tall low highlight: top edge, away from the highlight")
check(rowCount(sheet) == 5, "top edge: the whole page")
UIManager:close(sheet)
-- A note is not on the page: its quote shortens but is never dropped.
sheet = Real:new{ title = "Saved note", quote = "Return to this passage.", quote_lines = 4, quote_min_lines = 1,
    rows = rowsOf(5), anchor = bandAt(760, 820) }
UIManager:show(sheet)
check(quoted(sheet), "note: the quote stays")
check(rowCount(sheet) == 5 and not target(sheet, "next_rows"), "note: shortened quote leaves room for five rows")
clear(sheet, 760, 820, "note"); inside(sheet, "note")
UIManager:close(sheet)
-- Without quote_min_lines a quote keeps its lines (paged as before).
sheet = Real:new{ title = "Fixed", quote = "Fixed quote", quote_lines = 1, rows = rowsOf(5), anchor = bandAt(800, 880) }
UIManager:show(sheet)
check(quoted(sheet) and rowCount(sheet) == 3 and target(sheet, "next_rows") ~= nil, "fixed quote: three-row pages")
clear(sheet, 800, 880, "fixed quote")
UIManager:close(sheet)
-- A subpage that cannot keep three rows on the sheet's side uses the other
-- side when the whole page is clear of the text there.
small.rows[1].page = { title = "Tall", rows = rowsOf(6, "t") }
sheet = Real:new{ title = small.title, rows = small.rows, anchor = bandAt(1000, 1110) }
UIManager:show(sheet)
eq(sheet.frame_y, 1110, "root below a low band")
tap(sheet, "r1")
check(rowCount(sheet) == 6 and not target(sheet, "next_rows"), "subpage: whole on the other side")
eq(sheet.frame_y + sheet.frame_h, 1000, "subpage: above, beside the text"); clear(sheet, 1000, 1110, "subpage other side")
tap(sheet, "back")
eq(sheet.frame_y, 1110, "Back: the root returns to its side")
UIManager:close(sheet)
small.rows[1].page = { title = "Tall", rows = rowsOf(12, "t") }
-- Through the reader patch: saved highlight and saved note give way.
hl = W.highlight{ audiobook = W.narrated }
hl.hold_pos = nil
function hl:getHighlightVisibleBoxes() return { { x = 90, y = 805, w = 900, h = 50 } } end
R.showHighlight(hl, 1)
sheet = last()
check(not quoted(sheet) and rowCount(sheet) == 5, "reader saved highlight: quote dropped, five rows")
clear(sheet, 800, 860, "reader saved highlight")
UIManager:close(sheet)
function hl:getHighlightVisibleBoxes() return { { x = 90, y = 765, w = 900, h = 50 } } end
hl.ui.annotation.annotations[2].note = "Return to this passage."
R.showNote(hl, 2, function() end)
sheet = last()
check(quoted(sheet) and rowCount(sheet) == 5, "reader saved note: quote kept, five rows")
clear(sheet, 760, 820, "reader saved note")
UIManager:close(sheet)
-- Landscape: less height, same rules.
turn(1)
sheet = saved(400, 460)
check(not quoted(sheet) and rowCount(sheet) == 5 and not target(sheet, "next_rows"), "landscape: five rows without the quote")
eq(sheet.frame_y, 460, "landscape: beside the highlight"); clear(sheet, 400, 460, "landscape")
UIManager:close(sheet)
sheet = saved(380, 620) -- three rows fit below
check(rowCount(sheet) == 3 and target(sheet, "next_rows") ~= nil, "landscape tall: pages of three rows")
clear(sheet, 380, 620, "landscape tall")
check(sheet.frame_y + sheet.frame_h <= SH - u(8), "landscape tall: inside the screen")
UIManager:close(sheet)
sheet = saved(340, 900) -- no side holds even one row
check(rowCount(sheet) == 5 and not target(sheet, "next_rows"), "landscape very tall: whole page at the edge")
eq(sheet.frame_y + sheet.frame_h, SH - u(8), "landscape very tall: bottom edge")
UIManager:close(sheet)
-- One line mid-screen: the edge would hide the whole highlight, so the two
-- rows that fit beside it are paged instead.
sheet = saved(590, 650)
check(rowCount(sheet) == 2 and target(sheet, "next_rows") ~= nil, "landscape mid line: pages rather than a hidden highlight")
clear(sheet, 590, 650, "landscape mid line")
check(sheet.frame_y + sheet.frame_h <= SH - u(8), "landscape mid line: inside the screen")
UIManager:close(sheet)
turn(0)

-- Never centered: no text band means the hold position, else the bottom.
sheet = Real:new{ title = "Root", rows = rowsOf(3) }
UIManager:show(sheet)
eq(sheet.frame_y + sheet.frame_h, bottom_lim, "no anchor: bottom of the screen, not the middle")
local bottom_y = sheet.frame_y
sheet:push({ title = "Sub", rows = rowsOf(2) })
eq(sheet.frame_y, bottom_y, "no anchor: later pages keep the place")
UIManager:close(sheet)
hl = W.highlight{ audiobook = W.narrated, hold_pos = { x = 300, y = 420, page = 1 } }
hl.selected_text.sboxes = nil
R.showSelection(hl)
sheet = last()
eq(sheet.frame_y, 468, "no boxes: opens below the hold position")
UIManager:close(sheet)
hl = W.highlight{ audiobook = W.narrated, hold_pos = false }
hl.selected_text.sboxes = nil
R.showSelection(hl)
sheet = last()
eq(sheet.frame_y + sheet.frame_h, bottom_lim, "no boxes and no hold: bottom of the screen")
UIManager:close(sheet)
hl = W.highlight{ audiobook = W.narrated, hold_pos = false }
function hl:getHighlightVisibleBoxes() return nil end
R.showHighlight(hl, 1)
sheet = last()
eq(sheet.frame_y + sheet.frame_h, bottom_lim, "saved highlight off screen: bottom of the screen")
check(quoted(sheet), "bottom placement keeps the quote when the page fits")
-- The band disappears while the sheet is open: it keeps its place.
local vanish = { y = 700, h = 60 }
UIManager:close(sheet)
sheet = Real:new{ title = "Saved", rows = rowsOf(3), anchor = function() return vanish, true end }
UIManager:show(sheet)
vanish = nil
mark()
sheet:reanchor()
eq(sheet.frame_y, 760, "band gone: the sheet stays where it is")
eq(refreshes(), 0, "band gone: no refresh")
UIManager:close(sheet)

-- A page a few pixels too tall takes them from the screen margin, then
-- from the band's padding, before its rows are paged.
local function note(band)
    local sh = Real:new{ title = "Saved note", quote = "Return to this passage.", quote_lines = 4, quote_min_lines = 1,
        rows = rowsOf(5), anchor = function() return band, true end }
    UIManager:show(sh)
    return sh
end
sheet = note({ y = 100, h = 60, pad = 5 })
local note_h -- the note at its shortest: one line of quote and five rows
UIManager:close(sheet)
sheet = note({ y = 760, h = 60, pad = 5 })
note_h = sheet.frame_h
UIManager:close(sheet)
local tight_top, tight_bottom = u(2), SH - u(2)
-- Six pixels short above a line in the middle of the page (band = line ± 5).
local mid = { y = top_lim + note_h - 6, h = 64, pad = 5 }
check(bottom_lim - (mid.y + mid.h) < note_h - 20, "mid line: below is out of reach")
sheet = note(mid)
check(quoted(sheet) and rowCount(sheet) == 5 and not target(sheet, "next_rows"),
    "six pixels short: the whole note, not a pager")
eq(sheet.frame_y + sheet.frame_h, mid.y, "six pixels short: still clear of the text and its padding")
eq(sheet.frame_y, top_lim - 6, "six pixels short: they come from the screen margin")
check(sheet.frame_y >= tight_top, "six pixels short: on the screen")
UIManager:close(sheet)
-- Below, past the margin's slack: the rest comes from the band's padding.
local low = { y = 700, pad = 5 }
low.h = (bottom_lim - note_h + 18) - low.y
sheet = note(low)
check(rowCount(sheet) == 5 and not target(sheet, "next_rows"), "eighteen pixels short below: the whole note")
eq(sheet.frame_y + sheet.frame_h, tight_bottom, "eighteen pixels short: the frame's shadow stays on the screen")
check(sheet.frame_y >= low.y + low.h - low.pad, "eighteen pixels short: only the padding is used, not the text")
UIManager:close(sheet)
-- Above, the shadow under the frame leaves the padding alone.
local high = { y = top_lim + note_h - 16, h = 400, pad = 5 }
sheet = note(high)
check(rowCount(sheet) == 3 and target(sheet, "next_rows") ~= nil, "sixteen pixels short above: paged, the shadow would touch the text")
clear(sheet, high.y, high.y + high.h, "sixteen pixels short above")
UIManager:close(sheet)
-- More than the slack: paged as before, inside the usual margin.
sheet = note({ y = top_lim + note_h - 30, h = 130, pad = 5 })
check(rowCount(sheet) == 3 and target(sheet, "next_rows") ~= nil, "thirty pixels short: pages of three rows")
inside(sheet, "thirty pixels short")
UIManager:close(sheet)
-- A squeezed sheet stays put while its text only moves at the far end.
local far = { y = mid.y, h = mid.h, pad = 5 }
sheet = note(far)
mark()
far = { y = mid.y, h = mid.h + 62, pad = 5 }
sheet.anchor = function() return far, true end
sheet:reanchor("end")
eq(refreshes(), 0, "squeezed sheet: the far end moved, no refresh")
eq(sheet.frame_y, top_lim - 6, "squeezed sheet: same place")
UIManager:close(sheet)
-- Through the reader patch: a one-line note in the middle of the page.
hl = W.highlight{ audiobook = W.narrated }
hl.hold_pos = nil
hl.ui.annotation.annotations[2].note = "Return to this passage."
function hl:getHighlightVisibleBoxes() return { { x = 90, y = mid.y + 5, w = 900, h = mid.h - 10 } } end
R.showNote(hl, 2, function() end)
sheet = last()
check(quoted(sheet) and rowCount(sheet) == 5 and not target(sheet, "next_rows"), "reader one-line note mid-page: whole")
clear(sheet, mid.y + 5, mid.y + mid.h - 5, "reader one-line note mid-page")
UIManager:close(sheet)

-- Landscape: a page of one row is never the answer.
turn(1)
local function selection(y0, y1)
    local sh = Real:new{ title = "Selected passage", rows = rowsOf(5), anchor = bandAt(y0, y1) }
    UIManager:show(sh)
    return sh
end
sheet = selection(507, 757) -- four lines in the middle: one row would fit on either side
check(rowCount(sheet) == 5 and not target(sheet, "next_rows"), "landscape four lines: the whole page, not 1 / 5")
eq(sheet.frame_y + sheet.frame_h, SH - u(8), "landscape four lines: at the screen edge")
check(sheet.frame_y >= u(8), "landscape four lines: inside the screen")
UIManager:close(sheet)
sheet = selection(580, 684) -- two rows fit beside it: still paged, the text stays clear
check(rowCount(sheet) == 2 and target(sheet, "next_rows") ~= nil, "landscape two lines: two rows a page beside the text")
clear(sheet, 580, 684, "landscape two lines")
UIManager:close(sheet)

-- A sheet at a screen edge leaves the adjusted end of the text in view.
local long = { y = 383, h = 498, pad = 5 } -- eight lines, landscape
local adjust_page = { title = "Adjust selection", intro = "Tap to adjust.",
    pairs = { { { text = "Start earlier" }, { text = "Start later" } }, { { text = "End earlier" }, { text = "End later" } } } }
sheet = Real:new{ title = "Saved highlight", quote = "The shore was closer", quote_lines = 2, quote_min_lines = 0,
    rows = rowsOf(5), anchor = function() return long, true end }
UIManager:show(sheet)
sheet:push(adjust_page)
eq(sheet.frame_y + sheet.frame_h, SH - u(8), "eight lines: Adjust selection opens at the roomier edge")
check(sheet.frame_y < long.y + long.h, "eight lines: that edge covers the end of the highlight")
mark()
sheet:reanchor("end") -- End later moved a word on the same line: the band is the same
eq(sheet.frame_y, u(8), "end adjusted: the sheet goes to the top edge")
check(sheet.frame_y + sheet.frame_h < long.y + long.h - 62, "end adjusted: the last line is in view")
eq(refreshes(), 1, "end adjusted: one refresh")
mark()
long = { y = 383, h = 560, pad = 5 }
sheet:reanchor("end")
eq(sheet.frame_y, u(8), "end adjusted again: the sheet stays at the top edge")
eq(refreshes(), 0, "end adjusted again: no refresh")
sheet:reanchor("start")
eq(sheet.frame_y + sheet.frame_h, SH - u(8), "start adjusted: the sheet goes to the bottom edge")
check(sheet.frame_y > long.y + 62, "start adjusted: the first line is in view")
long = { y = 383, h = 498, pad = 5 }
sheet:back()
eq(adjust_page._moved, nil, "Back forgets which end moved")
sheet:push(adjust_page)
eq(sheet.frame_y + sheet.frame_h, SH - u(8), "Adjust selection again: the roomier edge")
UIManager:close(sheet)
-- An edge that would not show the adjusted end is not chosen for it.
long = { y = 300, h = 550, pad = 5 }
sheet = Real:new{ title = "Tall", rows = rowsOf(7), anchor = function() return long, true end }
UIManager:show(sheet)
check(rowCount(sheet) == 7 and not target(sheet, "next_rows"), "tall page: whole")
eq(sheet.frame_y + sheet.frame_h, SH - u(8), "tall page: bottom edge, the roomier side")
mark()
sheet:reanchor("end")
eq(refreshes(), 0, "tall page: the top edge would cover the end too, so the sheet stays")
UIManager:close(sheet)
-- Through the reader patch: End later, then Start earlier.
hl = W.highlight{ audiobook = W.narrated }
hl.hold_pos = nil
local eight = {}
for i = 0, 7 do eight[#eight + 1] = { x = 90, y = 388 + i * 62, w = 1400, h = 54 } end
function hl:getHighlightVisibleBoxes() return eight end
function hl:updateHighlight() end
R.showHighlight(hl, 1)
sheet = last()
tap(sheet, "adjust")
eq(sheet.frame_y + sheet.frame_h, SH - u(8), "reader eight lines: Adjust selection at the bottom edge")
tap(sheet, "End later"); flush()
eq(sheet.frame_y, u(8), "reader End later: the end of the highlight comes into view")
tap(sheet, "Start earlier"); flush()
eq(sheet.frame_y + sheet.frame_h, SH - u(8), "reader Start earlier: the start stays in view")
UIManager:close(sheet)
turn(0)

-- The anchor is lost: the edge that was next to the text stays, and a
-- page that changed size is placed again inside the screen.
local lost = { y = 900, h = 500 }
sheet = Real:new{ title = "Saved highlight", quote = "The shore was closer", quote_lines = 2, quote_min_lines = 0,
    rows = rowsOf(5), anchor = function() return lost, true end }
UIManager:show(sheet)
check(quoted(sheet), "low highlight: the whole page fits above")
eq(sheet.frame_y + sheet.frame_h, 900, "low highlight: above it")
lost = nil
sheet:reanchor()
sheet:push({ title = "Sub", rows = rowsOf(3) })
eq(sheet.frame_y + sheet.frame_h, 900, "anchor lost: a shorter page keeps the edge that was on the text")
sheet:back()
eq(sheet.frame_y + sheet.frame_h, 900, "anchor lost: Back returns to the same place")
UIManager:close(sheet)
-- The quote was dropped to fit above; it comes back when the anchor goes.
lost = { y = 800, h = 500 }
sheet = Real:new{ title = "Saved highlight", quote = "The shore was closer", quote_lines = 2, quote_min_lines = 0,
    rows = rowsOf(5), anchor = function() return lost, true end }
UIManager:show(sheet)
check(not quoted(sheet), "tight above: the quote is dropped")
eq(sheet.frame_y + sheet.frame_h, 800, "tight above: beside the highlight")
local short_top = sheet.frame_y
lost = nil
mark()
sheet:reanchor()
check(quoted(sheet), "anchor lost: the quote is back")
eq(sheet.frame_y, top_lim, "anchor lost: the taller page grows up from its place, as far as the screen allows")
check(sheet.frame_y < short_top, "anchor lost: not down from its old top edge")
inside(sheet, "anchor lost above")
eq(refreshes(), 1, "anchor lost: one refresh")
mark()
sheet:reanchor()
eq(refreshes(), 0, "anchor still lost: nothing more")
UIManager:close(sheet)
-- Below the text the top edge is the one that stays.
lost = { y = 700, h = 60 }
sheet = Real:new{ title = "Saved", rows = rowsOf(3), anchor = function() return lost, true end }
UIManager:show(sheet)
lost = nil
sheet:reanchor()
sheet:push({ title = "Sub", rows = rowsOf(5) })
eq(sheet.frame_y, 760, "anchor lost below: a taller page keeps its top edge")
inside(sheet, "anchor lost below")
UIManager:close(sheet)
-- A subpage shown on the other side of the text: the edge kept when the
-- anchor goes is the one that page had against the text.
lost = { y = 1100, h = 60, pad = 5 }
sheet = Real:new{ title = "Saved", rows = rowsOf(3), anchor = function() return lost, true end }
UIManager:show(sheet)
eq(sheet.frame_y, 1160, "other side: the root sits below the text")
sheet:push({ title = "Sub", rows = rowsOf(7) })
eq(sheet.frame_y + sheet.frame_h, 1100, "other side: the taller page sits above it")
lost = nil
sheet:reanchor()
sheet:back()
eq(sheet.frame_y + sheet.frame_h, 1100, "other side, anchor lost: Back keeps the edge that was on the text")
sheet:push({ title = "Sub2", rows = rowsOf(8) })
eq(sheet.frame_y + sheet.frame_h, 1100, "other side, anchor lost: a taller page grows up, not over the text")
inside(sheet, "other side, anchor lost")
UIManager:close(sheet)

-- A checked plugin button shows the stock checkmark.
sheet = Real:new{ title = "Root", rows = { { text = "Toggle", checked_func = function() return true end } } }
UIManager:show(sheet)
local checked_label
for _, part in ipairs(sheet.parts) do
    local text = part.widget and part.widget.text
    if type(text) == "string" and text:find("\u{2713}") then checked_label = text end
end
eq(checked_label, "Toggle  \u{2713}", "checked row label")
UIManager:close(sheet)
T.finish()
