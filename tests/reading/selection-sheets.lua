-- run-host:
-- covers: patches/2-kobo-reader-sheets.lua
-- tier: everyday
-- Which sheet a long press or a tap on a saved highlight opens, and its rows (2-kobo-reader-sheets.lua), on
-- a recording sheet: the selection sheets, Saved highlight, Saved note and Choose highlight, their handlers
-- and states, the text band each sheet is anchored to, and the narration probe that runs ahead of the sheet.
-- Where the real sheet goes on the screen: sheet-placement.lua.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()
local UIManager, settings = k.ui.manager, k.settings
local W = T.use("highlights")
local log, stock_calls, narrated, plain = W.log, W.stock, W.narrated, W.plain
local shown = {} -- every window opened, also the ones closed since
local show = UIManager.show
function UIManager:show(widget, ...) shown[#shown + 1] = widget; return show(self, widget, ...) end
-- Runs what is due and says how many tasks were waiting.
local function flush()
    local waiting = #UIManager._task_queue
    k.ui.tick()
    return waiting
end

-- A recording sheet: keeps the root page and supports push/back like the widget.
local Sheet = {}
Sheet.__index = Sheet
function Sheet:new(o)
    o = setmetatable(o, Sheet)
    o.stack = { { title = o.title, icon = o.icon, quote = o.quote, rows = o.rows, pairs = o.pairs } }
    return o
end
function Sheet:page() return self.stack[#self.stack] end
function Sheet:push(p) self.stack[#self.stack + 1] = p end
function Sheet:back()
    local page = table.remove(self.stack)
    if page.on_leave then page.on_leave("back") end
end
function Sheet:getContentSize() return { w = 400, h = 300 } end
function Sheet:reanchor(moved)
    self.reanchored = (self.reanchored or 0) + 1
    self.moved = moved
end
function Sheet:onClose()
    for i = #self.stack, 1, -1 do
        if self.stack[i].on_leave then self.stack[i].on_leave("dismiss") end
    end
    if self.tap_close_callback then self.tap_close_callback() end
    UIManager:close(self)
end
function Sheet:onShow() self.visible = true end
function Sheet:onCloseWidget()
    self.visible = false
    if self.close_callback then self.close_callback() end
end
T.module("kobo_action_sheet", Sheet)

local M = T.patch("2-kobo-reader-sheets")
check(package.loaded.kobo_reader_sheets == M, "module published")

local function labels(rows)
    local out = {}
    for i, r in ipairs(rows) do out[i] = r.text_func and r.text_func() or r.text end
    return table.concat(out, "|")
end
local function find(rows, text)
    for _, r in ipairs(rows) do if (r.text_func and r.text_func() or r.text) == text then return r end end
end
local function last() return shown[#shown] end
-- ── Selected passage, narrated book ─────────────────────────────────────
local hl = W.highlight{ audiobook = narrated }
hl:onShowHighlightMenu()
local sheet = last()
eq(sheet.kind, "text", "passage kind")
eq(sheet.title, "Selected passage", "passage title")
eq(hl.highlight_dialog, sheet, "sheet is the highlight_dialog")
eq(sheet.quote, nil, "Selected passage sheet has no quote (approved gallery)")
eq(sheet.modal, nil, "not modal: result windows stack above it like ButtonDialog")
eq(labels(sheet.rows), "Play narration from here|Highlight|Add note|Dictionary|More actions", "passage priority")
local more = find(sheet.rows, "More actions").page
eq(labels(more.rows), "Copy|Translate|Find in book|Extend selection|Read aloud with text-to-speech|Wikipedia|Text tools",
    "passage More")
local tools = find(more.rows, "Text tools").page
eq(labels(tools.rows), "Generate QR code|View HTML|Hello plugin|Plugin action", "text tools incl. unknown plugins")
eq(#tools.rows, 4, "icon-only plugin row present")
check(tools.intro == nil, "text tools: no intro (R17)")
local iconic = tools.rows[4]
eq(iconic.text, "Plugin action", "an icon-only plugin row without a name is labeled Plugin action, its icon kept as the glyph")
eq(iconic.native_icon, "appbar.pokeball", "icon-only plugin keeps its icon")
eq(M.pluginLabel({ icon = "x", name = "Send to Pocket" }), "Send to Pocket", "a plugin's own name is the label")
eq(M.pluginLabel({ icon = "x", help_text = "Counts the words in the selection.", label = "Word count" }), "Word count",
    "a help text (often a paragraph) is never the label")
eq(M.pluginLabel({ icon = "x", name = "  " }), "Plugin action", "Plugin action is the last resort")
eq(iconic.allow_hold_when_disabled, true, "allow_hold_when_disabled kept")
local hello = find(tools.rows, "Hello plugin")
eq(hello.enabled_func(), false, "unknown plugin enabled_func kept")
hello.hold_callback(); eq(log[#log], "hello_hold", "unknown plugin hold kept")
find(sheet.rows, "Play narration from here").callback()
eq(log[#log], "aligned", "narration row runs the fork's 16_play_aligned")
find(sheet.rows, "Dictionary").callback(); eq(log[#log], "dict:nil", "dictionary handler")
-- Tap outside while holding: stock tap_close clears the selection.
sheet:onClose()
eq(log[#log], "clear", "outside tap clears pending selection")
eq(hl.highlight_dialog, nil, "highlight_dialog reset on close")

-- ── No original narration: voice action promoted, aligned kept in More ──
hl = W.highlight{ audiobook = plain }
hl:onShowHighlightMenu()
sheet = last()
eq(labels(sheet.rows), "Read aloud with text-to-speech|Highlight|Add note|Dictionary|More actions", "no narration")
more = find(sheet.rows, "More actions").page
check(find(more.rows, "Play narration from here") ~= nil, "aligned action kept in More for provider errors")
-- Cached per document: a failing probe would not be re-run.
local calls = 0
local probe = { _hasMediaOverlays = function() calls = calls + 1; return true end }
hl = W.highlight{ audiobook = probe }
hl:onShowHighlightMenu(); hl:onShowHighlightMenu()
eq(calls, 1, "narration probe cached per document")

-- No narration and no text-to-speech: Play narration is not promoted.
hl = W.highlight{ audiobook = plain }
hl._highlight_buttons["15_read_aloud"] = nil
hl:onShowHighlightMenu()
sheet = last()
eq(labels(sheet.rows), "Highlight|Add note|Dictionary|More actions", "no voice action promoted")
check(find(find(sheet.rows, "More actions").page.rows, "Play narration from here") ~= nil, "aligned action in More")

-- ── Unknown narration (no plugin method): aligned button keeps first place ─
hl = W.highlight{ audiobook = nil }
hl:onShowHighlightMenu()
eq(last().rows[1].text, "Play narration from here", "uncertain narration keeps fork action first")

-- ── Disabled states and clipboard ───────────────────────────────────────
W.clipboard = false
hl = W.highlight{ audiobook = narrated, hold_pos = false }
hl:onShowHighlightMenu()
sheet = last()
eq(find(sheet.rows, "Highlight").enabled, false, "Highlight disabled without hold_pos")
more = find(sheet.rows, "More actions").page
eq(find(more.rows, "Copy"), nil, "Copy hidden without clipboard")
W.clipboard = true

-- ── Single word ─────────────────────────────────────────────────────────
settings.default_highlight_action = "note"
local before = #shown
hl = W.highlight{ audiobook = narrated, text = "shore" }
W.release(hl, true)
eq(#shown, before + 1, "word hold opens the sheet with Add note set for passages")
eq(hl.highlight_dialog and hl.highlight_dialog.kind, "word", "the word uses its Selected word sheet")
before = #shown
W.release(W.highlight{ audiobook = narrated }, false)
eq(#shown, before, "passage hold still uses its action")
eq(stock_calls[#stock_calls], "add note", "passage hold still opens Add note")
settings.highlight_action_on_single_word = nil
M.wordMenuDefault(G_reader_settings)
W.release(W.highlight{ text = "shore" }, true)
eq(stock_calls[#stock_calls], "word dictionary", "re-enabling the dictionary keeps direct lookup")
settings.highlight_action_on_single_word = false
M.wordMenuDefault(G_reader_settings)
W.release(W.highlight{ text = "shore" }, true)
eq(stock_calls[#stock_calls], "word dictionary", "explicit single-word dictionary choice is kept")
settings.highlight_action_on_single_word = true
hl = W.highlight{ text = "shore" }
hl.clear_id = 1
W.release(hl, true)
eq(#shown, before, "word hold is ignored while its selection is being cleared")
settings.default_highlight_action = "ask"
hl = W.highlight{ audiobook = narrated, text = "shore", hyph = true }
W.release(hl, true)
sheet = last()
eq(sheet.kind, "word", "word kind")
eq(labels(sheet.rows), "Dictionary|Highlight|Add note|Play narration from here|More actions", "word priority")
eq(sheet.icon, nil, "the Selected word header has no glyph; the quoted word names it")
eq(find(sheet.rows, "Dictionary").icon, "book", "Dictionary uses the open book; Translate keeps language")
eq(find(find(sheet.rows, "More actions").page.rows, "Translate").icon, "language", "Translate keeps language")
more = find(sheet.rows, "More actions").page
eq(labels(more.rows),
    "Copy|Translate|Find in book|Extend selection|Read aloud with text-to-speech|Wikipedia|Hyphenate|Text tools",
    "word More with Hyphenate")
hl = W.highlight{ audiobook = narrated, text = "shore", hyph = false }
W.release(hl, true)
check(find(find(last().rows, "More actions").page.rows, "Hyphenate") == nil, "Hyphenate needs user dictionary")

-- Stock's word signal decides, not the text: a CJK passage without spaces
-- is a passage, and a later menu for another selection is not a word.
hl = W.highlight{ audiobook = narrated, text = "海岸比从山上看起来更近" }
W.release(hl, false)
eq(last().kind, "text", "CJK passage stays a passage")
hl = W.highlight{ audiobook = narrated, text = "shore" }
W.release(hl, true)
eq(last().kind, "word", "word from stock signal")
hl.selected_text = { text = "shore again", sboxes = {}, pos0 = { page = 1 } }
hl:onShowHighlightMenu()
eq(last().kind, "text", "signal tied to its own selection")

-- ── Link ────────────────────────────────────────────────────────────────
hl = W.highlight{ audiobook = narrated, text = "the shore", link = { link = "#x" } }
hl:onShowHighlightMenu()
sheet = last()
eq(sheet.kind, "link", "link kind")
eq(labels(sheet.rows), "Follow link|Play narration from here|Highlight|Add note|Dictionary|More actions", "link order")
sheet.rows[1].callback(); eq(log[#log], "link", "follow link handler")

-- ── Handmade TOC editing ────────────────────────────────────────────────
hl = W.highlight{ audiobook = narrated, handmade = true }
hl:onShowHighlightMenu()
more = find(last().rows, "More actions").page
eq(more.rows[1].text_func(), "Start TOC chapter", "TOC action first in More")
more.rows[1].hold_callback(); eq(log[#log], "toc_hold", "TOC hold kept")

-- ── Saved highlight ─────────────────────────────────────────────────────
hl = W.highlight{ audiobook = narrated }
hl:showChooseHighlightDialog({ 1 })
sheet = last()
eq(sheet.kind, "highlight", "single tap goes to the saved highlight")
eq(labels(sheet.rows), "Add note|Style|Color|Adjust selection|More actions", "saved highlight rows")
local adjust = find(sheet.rows, "Adjust selection").page
eq(#adjust.pairs, 2, "four boundary controls")
adjust.pairs[1][1].callback(); eq(log[#log], "update:1:0:-1:false", "start earlier")
adjust.pairs[2][2].hold_callback(); eq(log[#log], "update:1:1:1:true", "hold moves by character")
adjust.pairs[1][2].callback(); eq(log[#log], "update:1:0:1:true", "hold toggles character mode like stock")
find(sheet.rows, "Style").callback()
eq(log[#log], "style:1", "style handler"); check(not UIManager:isWidgetShown(sheet), "style closes sheet")
more = find(sheet.rows, "More actions").page
eq(labels(more.rows), "Details|Text selection actions|Extend|Delete highlight", "saved More")
hl.hold_pos = nil -- a tap on a saved highlight has no pending hold
local saved = find(more.rows, "Text selection actions").page()
eq(saved.title, "Selection actions", "saved selection is a subpage")
eq(saved.icon, "pen", "the saved-highlight selection header uses the highlight pen")
eq(hl.highlight_dialog, sheet, "native onClose closes the Saved highlight sheet")
eq(labels(saved.rows), "Play narration from here|Highlight|Add note|Dictionary|More actions|Extend",
    "saved selection rows (savedSelection)")
eq(find(saved.rows, "Highlight").enabled, false, "Highlight disabled for a saved item")
eq(find(more.rows, "Extend").arrow, true, "Extend has a chevron")
find(more.rows, "Delete highlight").callback(); eq(log[#log], "delete:1", "delete highlight")
-- invert + text_edited: Color and boundaries disabled, Extend disabled.
hl:showHighlightDialog(2)
sheet = last()
eq(find(sheet.rows, "Color").enabled, false, "Color disabled for invert")
eq(find(sheet.rows, "Adjust selection").page.pairs[1][1].enabled, false, "boundaries disabled for edited text")
eq(find(find(sheet.rows, "More actions").page.rows, "Extend").enabled, false, "Extend disabled for edited text")

-- ── Saved note ──────────────────────────────────────────────────────────
hl:showChooseHighlightDialog({ 2 })
sheet = last()
eq(sheet.kind, "note", "Saved note sheet")
eq(sheet.quote, "Return to this passage.", "note text quoted")
eq(labels(sheet.rows), "Edit note|Highlight actions|Read full note|Delete note|Delete highlight", "note rows")
find(sheet.rows, "Read full note").callback(); eq(stock_calls[#stock_calls], "note:2", "short note reaches stock viewer")
find(sheet.rows, "Delete note").callback()
eq(hl.ui.annotation.annotations[2].note, nil, "delete note clears only the note (fake annotation)")
eq(log[#log - 1], "event:AnnotationsModified", "annotations modified event")
eq(log[#log], "pdf:content", "pdf content cleared")
hl.ui.annotation.annotations[2].note = "Return to this passage."
find(last().rows, "Delete highlight").callback(); eq(log[#log], "delete:2", "distinct delete highlight")
find(last().rows, "Highlight actions").callback(); eq(last().kind, "highlight", "note → highlight actions")
hl:showChooseHighlightDialog({ 3 })
sheet = last()
find(sheet.rows, "Read full note").callback(); eq(stock_calls[#stock_calls], "note:3", "full note uses stock viewer")
eq(M.notePreview{ note = "# Title\n*bold* [link](http://x)", note_format = "md" }, "Title bold link", "md preview")
eq(M.notePreview{ note = "<p>Hello <b>there</b></p>" }, "Hello there", "html preview")
eq(M.notePreview{ note = "# Heading\n- item one\n- item _two_ uses snake_case\n2. last", note_format = "md" },
    "Heading item one item two uses snake_case last", "md lists, emphasis and snake_case")
eq(M.notePreview{ note = "<p>It&#39;s &quot;fine&quot; &amp; &#x41;</p>" }, "It's \"fine\" & A", "html entities")
-- Numeric entities beyond ASCII are UTF-8 text, not "?".
eq(M.notePreview{ note = "<p>caf&#233; &#x2014; &#8220;ok&#8221; &#128512;</p>" },
    "caf\u{E9} \u{2014} \u{201C}ok\u{201D} \u{1F600}", "numeric entities as UTF-8 (2, 3 and 4 bytes)")
eq(M.notePreview{ note = "<p>a&#160;b &#0; &#xD800; &#x110000; &amp;#233;</p>" },
    "a b \u{FFFD} \u{FFFD} \u{FFFD} &#233;", "no-break space, invalid references, no double decoding")

-- ── Overlapping highlights ──────────────────────────────────────────────
hl:showChooseHighlightDialog({ 1, 2 })
sheet = last()
eq(sheet.kind, "chooser", "chooser")
eq(labels(sheet.rows), "The shore was closer than it had seemed from the hill.|shore", "chooser rows")
eq(sheet.rows[2].icon, "sheet-note", "note glyph in chooser")
eq(sheet.rows[1].icon, "pen", "highlight glyph in chooser is the pen, as the Highlight row")
sheet.rows[2].callback()
check(not UIManager:isWidgetShown(sheet), "chooser closes"); eq(last().kind, "note", "chooser opens note")

-- ── Kill switch and fallback ────────────────────────────────────────────
settings.kobo_reader_sheets_off = true
before = #shown
hl:onShowHighlightMenu()
eq(stock_calls[#stock_calls], "menu", "kill switch uses stock menu"); eq(#shown, before, "no sheet")
settings.kobo_reader_sheets_off = nil
local broken = W.highlight{ audiobook = narrated }
broken._highlight_buttons["99_broken"] = function() error("plugin bug") end
broken:onShowHighlightMenu()
eq(stock_calls[#stock_calls], "menu", "factory error falls back to the stock dialog")

-- ── Anchor: always beside the text, whatever the stock setting says ──────
-- Stock saves "center" when it first reads the setting.
settings.highlight_dialog_position = "center"
local a, down = M.anchor(W.highlight{}, nil)
eq(a.y, 295, "band starts above the selection (padding)"); eq(a.h, 50, "band covers the selection")
eq(a.pad, 5, "band names its padding, which a page a few pixels too tall may use")
eq(down, true, "prefers below")
settings.highlight_dialog_position = "top"
local hl2 = W.highlight{}
function hl2:_getDialogAnchor() return { y = 5 } end
eq(M.anchor(hl2, nil).y, 295, "stock position setting ignored: next to the text")
settings.highlight_dialog_position = "center"
eq(M.anchor(W.highlight{}, 1).y, 295, "saved highlight anchored to its visible boxes")
local hl3 = W.highlight{}
function hl3:getHighlightVisibleBoxes(i)
    if i == 1 then return { { x = 90, y = 300, w = 900, h = 40 } } end
    return { { x = 90, y = 500, w = 900, h = 40 } }
end
local band = M.anchor(hl3, { 1, 2 })
eq(band.y .. ":" .. band.h, "295:250", "chooser band spans every overlapping highlight")
band = M.anchor(hl3, { 2, 1 })
eq(band.y .. ":" .. band.h, "295:250", "chooser band: the same with the lower highlight first")
hl3.selected_text = nil
eq(M.anchor(hl3, nil), nil, "no visible text and no hold: no band (the sheet opens at the bottom)")
-- No boxes: the line under the finger (43 px each way and the padding), in screen coordinates.
hl3.hold_pos = { x = 300, y = 420, page = 1 }
band, down = M.anchor(hl3, nil)
eq(band.y .. ":" .. band.h, "372:96", "no visible text: band around the hold position")
eq(down, true, "hold band prefers below")
hl3.selected_text = { text = "x", sboxes = {}, pos0 = { page = 1 } }
eq(M.anchor(hl3, nil).y, 372, "empty box list falls back to the hold position")
-- A paged document holds page coordinates: stock's transform gives the screen.
hl3.ui.paging = true
hl3.view.pageToScreenTransform = function(_, page, r) return { x = r.x, y = r.y + 1000 * page, w = r.w, h = r.h } end
eq(M.anchor(hl3, nil).y, 1372, "paged document: hold position through pageToScreenTransform")
hl3.view.pageToScreenTransform = function() return nil end
eq(M.anchor(hl3, nil), nil, "hold outside the visible page: no band")

-- ── Narration probe warmed at hold start, not on release ───────────────
flush() -- boundary moves above scheduled their re-placement
local tasks, queued_by = UIManager._task_queue, {}
for _, name in ipairs({ "nextTick", "tickAfterNext" }) do
    local queue = UIManager[name]
    UIManager[name] = function(self, ...) queued_by[#queued_by + 1] = name; return queue(self, ...) end
end
local probe_calls = 0
local warm = { _hasMediaOverlays = function() probe_calls = probe_calls + 1; return true end }
hl = W.highlight{ audiobook = warm }
queued_by = {}
hl:onHold()
eq(probe_calls, 0, "hold itself does not run the probe")
eq(queued_by[1], "tickAfterNext", "probe waits for the repaint that shows the held word")
eq(flush(), 1, "probe scheduled once after the hold")
eq(probe_calls, 1, "probe ran off the release path")
hl:onHold(); eq(#tasks, 0, "cached: nothing scheduled again")
hl:onShowHighlightMenu(); eq(probe_calls, 1, "release reuses the cache")
hl = W.highlight{ audiobook = nil }
hl:onHold(); eq(#tasks, 0, "no plugin: nothing scheduled")
-- An older UIManager without tickAfterNext still defers the probe.
local tick_after_next = UIManager.tickAfterNext
UIManager.tickAfterNext = false
hl = W.highlight{ audiobook = warm }
queued_by = {}
hl:onHold()
eq(queued_by[1], "nextTick", "falls back to nextTick")
eq(probe_calls, 1, "fallback still defers the probe"); flush()
UIManager.tickAfterNext = tick_after_next
-- Warmed once when the book opens, so a tap on a saved highlight is cached too.
probe_calls = 0
hl = W.highlight{ audiobook = warm }
queued_by = {}
hl:onReaderReady()
eq(probe_calls, 0, "reader ready does not run the probe itself")
eq(queued_by[1], "tickAfterNext", "reader ready warms after the first repaint")
hl:onHold(); eq(#tasks, 1, "a hold before the warm-up ran does not schedule a second probe")
flush(); eq(probe_calls, 1, "one probe per book")
hl:showHighlightDialog(1)
find(find(last().rows, "More actions").page.rows, "Text selection actions").page()
eq(probe_calls, 1, "saved highlight selection actions reuse the warm cache")
hl = W.highlight{ audiobook = nil }
hl:onReaderReady(); eq(#tasks, 0, "no plugin: reader ready schedules nothing")
settings.kobo_reader_sheets_off = true
hl = W.highlight{ audiobook = warm }
hl:onReaderReady(); hl:onHold(); eq(#tasks, 0, "kill switch: no warm-up")
settings.kobo_reader_sheets_off = nil

-- ── Saved highlight: live quote, selection restored on Back and close ──
hl = W.highlight{ audiobook = narrated }
hl.hold_pos = nil
local before_sel = hl.selected_text
hl:showHighlightDialog(1)
sheet = last()
eq(sheet.quote_func(), hl.ui.annotation.annotations[1].text, "quote is the saved text")
local adjust1 = find(sheet.rows, "Adjust selection").page
function hl:updateHighlight(i)
    local item = self.ui.annotation.annotations[i]
    item.text = item.text .. " More."
end
sheet:push(adjust1)
adjust1.pairs[2][2].callback()
eq(#tasks, 1, "re-placement scheduled after the boundary move")
flush(); eq(sheet.reanchored, 1, "sheet re-placed after the repaint")
eq(sheet.moved, "end", "End later names the end that moved")
local grow_text = hl.updateHighlight
function hl:updateHighlight() end
adjust1.pairs[1][1].hold_callback(); flush()
eq(sheet.moved, "start", "a hold on Start earlier names the start")
hl.updateHighlight = grow_text
sheet:back()
eq(sheet.quote_func(), "The shore was closer than it had seemed from the hill. More.", "quote follows the moved boundary")
more = find(sheet.rows, "More actions").page
sheet:push(more)
sheet:push(find(more.rows, "Text selection actions").page())
check(hl.selected_text ~= before_sel and hl.selected_text.text:find("More%.$"), "saved item is the selection")
eq(find(sheet:page().rows, "More actions").page.title, "More actions", "saved selection More is not a second 'Selection actions'")
sheet:back()
eq(hl.selected_text, before_sel, "Back restores the previous selection")
eq(hl.highlight_dialog, nil, "Back restores highlight_dialog")
sheet:push(find(more.rows, "Text selection actions").page())
sheet:onClose()
eq(hl.selected_text, before_sel, "× restores the previous selection")

-- ── Titles, glyphs and checked state ────────────────────────────────────
hl = W.highlight{ audiobook = narrated, text = "shore" }
W.release(hl, true)
more = find(last().rows, "More actions").page
eq(more.title, "Word actions", "word More title")
eq(find(more.rows, "Wikipedia").icon, nil, "Wikipedia has no glyph (gallery)")
hl = W.highlight{ audiobook = narrated }
hl:onShowHighlightMenu()
eq(find(last().rows, "More actions").page.title, "Selection actions", "passage More title")
hl._highlight_buttons["13_hello_plugin"] = function() return { text = "Toggle", checked_func = function() return true end,
    callback = function() end } end
hl:onShowHighlightMenu()
local toggle = find(find(find(last().rows, "More actions").page.rows, "Text tools").page.rows, "Toggle")
eq(toggle.checked_func(), true, "plugin checked_func forwarded")
T.finish()
