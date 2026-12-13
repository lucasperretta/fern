-- Host test for patches/2-kobo-reader-sheets.lua (no KOReader frontend needed).
-- run-host: {patches}/2-kobo-reader-sheets.lua {stock}
-- The fake ReaderHighlight registers the stock v2026.07.1 factory keys with
-- their stock enabled/visibility rules, plus the audiobook fork's 15/16, the
-- QR clipboard plugin, the handmade TOC button and an unknown plugin action.
-- Nothing here writes bookmarks or annotations: the annotation table is fake.
local patch = assert(arg[1], "pass the reader sheets patch path")
local stock = assert(arg[2], "pass the stock KOReader directory")
local failures, checks = 0, 0
local function check(cond, msg)
    checks = checks + 1
    if not cond then failures = failures + 1; print("FAIL " .. msg) end
end
local function eq(a, b, msg) check(a == b, ("%s: expected %s, got %s"):format(msg, tostring(b), tostring(a))) end

-- ── Stubs ───────────────────────────────────────────────────────────────
local shown, closed, dirty, tasks = {}, {}, {}, {}
local UIManager = {}
function UIManager:show(w)
    shown[#shown + 1] = w
    if w.onShow then w:onShow() else w.visible = true end
end
function UIManager:close(w)
    closed[#closed + 1] = w
    -- The real sheet closes through onCloseWidget (which runs close_callback).
    if w.onCloseWidget then w:onCloseWidget()
    else
        w.visible = false
        if w.close_callback then w.close_callback() end
    end
end
function UIManager:setDirty(...) dirty[#dirty + 1] = { ... } end
function UIManager:isWidgetShown(w) return w.visible end
function UIManager:scheduleIn(_, fn) tasks[#tasks + 1] = fn end
local queued_by = {} -- which scheduler queued each task, in order
function UIManager:nextTick(fn) tasks[#tasks + 1] = fn; queued_by[#queued_by + 1] = "nextTick" end
function UIManager:tickAfterNext(fn) tasks[#tasks + 1] = fn; queued_by[#queued_by + 1] = "tickAfterNext" end
function UIManager:unschedule() end
local function flush()
    local n = 0
    while #tasks > 0 do table.remove(tasks, 1)(); n = n + 1 end
    return n
end

-- Like LuaSettings: readSetting(key, default) saves the default on first
-- read, as stock does with highlight_dialog_position = "center".
local settings = {}
G_reader_settings = {
    has = function(_, k) return settings[k] ~= nil end,
    saveSetting = function(_, k, v) settings[k] = v end,
    isTrue = function(_, k) return settings[k] == true end,
    nilOrTrue = function(_, k) return settings[k] ~= false end,
    readSetting = function(_, k, default)
        if settings[k] == nil and default ~= nil then settings[k] = default end
        return settings[k]
    end,
}
settings.highlight_dialog_position = "center"
-- The theme at Medium: the Sage look whose glyphs come from the generated icon
-- sets. The default (Strong) tints glyphs at run time, which needs widgets
-- these stubs do not provide; these checks are not about color.
settings.kobo_theme_intensity = "medium"
local clipboard = true
local SW, SH = 1264, 1680
package.loaded.device = { isTouchDevice = function() return true end, hasKeys = function() return false end,
    hasClipboard = function() return clipboard end,
    screen = { getHeight = function() return SH end, getWidth = function() return SW end,
        scaleBySize = function(_, n) return n end, isColorEnabled = function() return false end } }
package.loaded["ui/event"] = { new = function(_, name, args) return { name = name, args = args } end }
package.loaded["ui/uimanager"] = UIManager
package.loaded["ui/size"] = { padding = { small = 5 } }
package.loaded.logger = { warn = function(...) print("WARN", ...) end, dbg = function() end }
package.loaded.util = {
    cleanupSelectedText = function(t) return (t:gsub("^%s+", ""):gsub("%s+$", "")) end,
    tableDeepCopy = function(t) local c = {}; for k, v in pairs(t) do c[k] = v end; return c end,
}
local gettext = setmetatable({ pgettext = function(_, t) return t end }, { __call = function(_, t) return t end })
package.loaded.gettext = gettext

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
package.loaded.kobo_action_sheet = Sheet

local ReaderHighlight = {}
ReaderHighlight.__index = ReaderHighlight
local stock_calls = {}
function ReaderHighlight:onShowHighlightMenu(i) stock_calls[#stock_calls + 1] = "menu" end
function ReaderHighlight:showHighlightDialog(i) stock_calls[#stock_calls + 1] = "highlight:" .. tostring(i) end
function ReaderHighlight:showHighlightNoteOrDialog(i) stock_calls[#stock_calls + 1] = "note:" .. tostring(i) end
function ReaderHighlight:showChooseHighlightDialog() stock_calls[#stock_calls + 1] = "choose" end
function ReaderHighlight:onHold() stock_calls[#stock_calls + 1] = "hold"; return true end
local stock_highlight = assert(io.open(stock .. "/frontend/apps/reader/modules/readerhighlight.lua"))
local stock_source = stock_highlight:read("*a")
stock_highlight:close()
local hold_release = assert(stock_source:match("(function ReaderHighlight:onHoldRelease%(%)\n.-\nend)"))
local load_release = assert(loadstring(hold_release))
setfenv(load_release, setmetatable({ ReaderHighlight = ReaderHighlight }, { __index = _G }))
load_release()
function ReaderHighlight:_resetHoldTimer()
    self.long_hold_reached = false
end
function ReaderHighlight:lookupDictWord()
    stock_calls[#stock_calls + 1] = "word dictionary"
end
function ReaderHighlight:addNote()
    stock_calls[#stock_calls + 1] = "add note"
end
package.loaded["apps/reader/modules/readerhighlight"] = ReaderHighlight

local M = dofile(patch)
check(package.loaded.kobo_reader_sheets == M, "module published")

-- ── A highlight instance with stock-like factories ──────────────────────
local log = {}
local function newHighlight(opts)
    opts = opts or {}
    local annotations = {
        { text = "The shore was closer than it had seemed from the hill.", drawer = "lighten",
            pos0 = { page = 1 } },
        { text = "shore", drawer = "invert", note = "Return to this passage.", text_edited = true,
            pos0 = { page = 1 } },
        { text = "long", drawer = "lighten", note = ("x"):rep(200), pos0 = { page = 1 } },
    }
    local hl = setmetatable({
        screen_h = 1680,
        hold_pos = opts.hold_pos == nil and { x = 1 } or opts.hold_pos or nil,
        selected_text = { text = opts.text or "The shore was closer than it had seemed from the hill.",
            sboxes = { { x = 90, y = 300, w = 900, h = 40 } }, pos0 = { page = 1 } },
        selected_link = opts.link,
        view = { highlight = { note_mark = false } },
        ui = {
            annotation = { annotations = annotations },
            bookmark = { display_prefix = { note = "N ", highlight = "H " },
                showBookmarkDetails = function(_, i) log[#log + 1] = "details:" .. i end },
            userhyph = { isAvailable = function() return opts.hyph == true end },
            handleEvent = function(_, ev) log[#log + 1] = "event:" .. ev.name end,
            document = { file = "/book.epub" },
            audiobook = opts.audiobook,
        },
    }, ReaderHighlight)
    local function mk(key, spec) hl._highlight_buttons[key] = spec end
    hl._highlight_buttons = {}
    mk("01_select", function(this, index) return { text = index and "Extend" or "Select",
        enabled = not (index and this.ui.annotation.annotations[index].text_edited),
        callback = function() log[#log + 1] = "select:" .. tostring(index) end } end)
    mk("02_highlight", function(this) return { text = "Highlight", enabled = this.hold_pos ~= nil,
        callback = function() log[#log + 1] = "highlight" end } end)
    mk("03_copy", function() return { text = "Copy", enabled = clipboard,
        callback = function() log[#log + 1] = "copy" end } end)
    mk("04_add_note", function(this) return { text = "Add note", enabled = this.hold_pos ~= nil,
        callback = function() log[#log + 1] = "add_note" end } end)
    mk("05_wikipedia", function() return { text = "Wikipedia", callback = function() log[#log + 1] = "wiki" end } end)
    mk("06_dictionary", function(_, index) return { text = "Dictionary",
        callback = function() log[#log + 1] = "dict:" .. tostring(index) end } end)
    mk("07_translate", function() return { text = "Translate", callback = function() log[#log + 1] = "translate" end } end)
    mk("09_view_html", function() return { text = "View HTML", callback = function() log[#log + 1] = "html" end } end)
    mk("10_user_dict", function(this) return { text = "Hyphenate",
        show_in_highlight_dialog_func = function()
            return this.ui.userhyph:isAvailable() and not this.selected_text.text:find("[ ,;-%.\n]") end,
        callback = function() log[#log + 1] = "hyph" end } end)
    mk("11_follow_link", function(this) return { text = "Follow Link",
        show_in_highlight_dialog_func = function() return this.selected_link ~= nil end,
        callback = function() log[#log + 1] = "link" end } end)
    mk("12_generate_qr_code", function() return { text = "Generate QR code",
        callback = function() log[#log + 1] = "qr" end } end)
    mk("12_search", function() return { text = "Search", callback = function() log[#log + 1] = "search" end } end)
    mk("15_read_aloud", function() return { text = "Read aloud from here",
        callback = function() log[#log + 1] = "tts" end } end)
    mk("16_play_aligned", function() return { text = "Play aligned audiobook from here",
        callback = function() log[#log + 1] = "aligned" end } end)
    mk("13_hello_plugin", function() return { text_func = function() return "Hello plugin" end,
        enabled_func = function() return false end,
        callback = function() log[#log + 1] = "hello" end,
        hold_callback = function() log[#log + 1] = "hello_hold" end } end)
    mk("14_icon_plugin", function() return { icon = "appbar.pokeball", enabled = false,
        allow_hold_when_disabled = true, callback = function() end,
        hold_callback = function() log[#log + 1] = "icon_hold" end } end)
    if opts.handmade then
        mk("12_0_make_handmade_toc_item", function() return {
            text_func = function() return "Start TOC chapter" end,
            callback = function() log[#log + 1] = "toc" end,
            hold_callback = function() log[#log + 1] = "toc_hold" end } end)
    end
    function hl:clear() log[#log + 1] = "clear" end
    function hl:onClose()
        if self.highlight_dialog then UIManager:close(self.highlight_dialog); self.highlight_dialog = nil end
    end
    function hl:getHighlightVisibleBoxes() return { { x = 90, y = 300, w = 900, h = 40 } } end
    function hl:updateHighlight(i, side, dir, by_char)
        log[#log + 1] = ("update:%d:%d:%d:%s"):format(i, side, dir, tostring(by_char)) end
    function hl:deleteHighlight(i) log[#log + 1] = "delete:" .. i end
    function hl:editNote(i) log[#log + 1] = "edit_note:" .. i end
    function hl:editHighlightStyle(i) log[#log + 1] = "style:" .. i end
    function hl:editHighlightColor(i) log[#log + 1] = "color:" .. i end
    function hl:writePdfAnnotation(what) log[#log + 1] = "pdf:" .. what end
    return hl
end

local function labels(rows)
    local out = {}
    for i, r in ipairs(rows) do out[i] = r.text_func and r.text_func() or r.text end
    return table.concat(out, "|")
end
local function find(rows, text)
    for _, r in ipairs(rows) do if (r.text_func and r.text_func() or r.text) == text then return r end end
end
local function last() return shown[#shown] end
-- A hold ending on one word (stock getWordFromPosition) or on a passage.
local function release(h, is_word)
    h.is_word_selection = is_word
    h:onHoldRelease()
end
local narrated = { _hasMediaOverlays = function() return true end }
local plain = { _hasMediaOverlays = function() return false end }

-- ── Selected passage, narrated book ─────────────────────────────────────
local hl = newHighlight{ audiobook = narrated }
hl:onShowHighlightMenu()
local sheet = last()
eq(sheet.kind, "text", "passage kind")
eq(sheet.title, "Selected passage", "passage title")
eq(hl.highlight_dialog, sheet, "sheet is the highlight_dialog")
eq(sheet.quote, nil, "passage sheet has no quote (approved gallery)")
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
hl = newHighlight{ audiobook = plain }
hl:onShowHighlightMenu()
sheet = last()
eq(labels(sheet.rows), "Read aloud with text-to-speech|Highlight|Add note|Dictionary|More actions", "no narration")
more = find(sheet.rows, "More actions").page
check(find(more.rows, "Play narration from here") ~= nil, "aligned action kept in More for provider errors")
-- Cached per document: a failing probe would not be re-run.
narrated.calls = 0
local probe = { _hasMediaOverlays = function() narrated.calls = narrated.calls + 1; return true end }
hl = newHighlight{ audiobook = probe }
hl:onShowHighlightMenu(); hl:onShowHighlightMenu()
eq(narrated.calls, 1, "narration probe cached per document")

-- No narration and no text-to-speech: Play narration is not promoted.
hl = newHighlight{ audiobook = plain }
hl._highlight_buttons["15_read_aloud"] = nil
hl:onShowHighlightMenu()
sheet = last()
eq(labels(sheet.rows), "Highlight|Add note|Dictionary|More actions", "no voice action promoted")
check(find(find(sheet.rows, "More actions").page.rows, "Play narration from here") ~= nil, "aligned action in More")

-- ── Unknown narration (no plugin method): aligned button keeps first place ─
hl = newHighlight{ audiobook = nil }
hl:onShowHighlightMenu()
eq(last().rows[1].text, "Play narration from here", "uncertain narration keeps fork action first")

-- ── Disabled states and clipboard ───────────────────────────────────────
clipboard = false
hl = newHighlight{ audiobook = narrated, hold_pos = false }
hl:onShowHighlightMenu()
sheet = last()
eq(find(sheet.rows, "Highlight").enabled, false, "Highlight disabled without hold_pos")
more = find(sheet.rows, "More actions").page
eq(find(more.rows, "Copy"), nil, "Copy hidden without clipboard")
clipboard = true

-- ── Single word ─────────────────────────────────────────────────────────
settings.default_highlight_action = "note"
local before = #shown
hl = newHighlight{ audiobook = narrated, text = "shore" }
release(hl, true)
eq(#shown, before + 1, "word hold opens the sheet with Add note set for passages")
eq(hl.highlight_dialog and hl.highlight_dialog.kind, "word", "the word uses its word sheet")
before = #shown
release(newHighlight{ audiobook = narrated }, false)
eq(#shown, before, "passage hold still uses its action")
eq(stock_calls[#stock_calls], "add note", "passage hold still opens Add note")
settings.highlight_action_on_single_word = nil
M.wordMenuDefault(G_reader_settings)
release(newHighlight{ text = "shore" }, true)
eq(stock_calls[#stock_calls], "word dictionary", "re-enabling the dictionary keeps direct lookup")
settings.highlight_action_on_single_word = false
M.wordMenuDefault(G_reader_settings)
release(newHighlight{ text = "shore" }, true)
eq(stock_calls[#stock_calls], "word dictionary", "explicit single-word dictionary choice is kept")
settings.highlight_action_on_single_word = true
hl = newHighlight{ text = "shore" }
hl.clear_id = 1
release(hl, true)
eq(#shown, before, "word hold is ignored while its selection is being cleared")
settings.default_highlight_action = "ask"
hl = newHighlight{ audiobook = narrated, text = "shore", hyph = true }
release(hl, true)
sheet = last()
eq(sheet.kind, "word", "word kind")
eq(labels(sheet.rows), "Dictionary|Highlight|Add note|Play narration from here|More actions", "word priority")
eq(sheet.icon, nil, "the Selected word header has no glyph; the quoted word names it")
eq(find(sheet.rows, "Dictionary").icon, "book", "Dictionary uses the open book; Translate keeps language (IC2)")
eq(find(find(sheet.rows, "More actions").page.rows, "Translate").icon, "language", "Translate keeps language")
more = find(sheet.rows, "More actions").page
eq(labels(more.rows),
    "Copy|Translate|Find in book|Extend selection|Read aloud with text-to-speech|Wikipedia|Hyphenate|Text tools",
    "word More with Hyphenate")
hl = newHighlight{ audiobook = narrated, text = "shore", hyph = false }
release(hl, true)
check(find(find(last().rows, "More actions").page.rows, "Hyphenate") == nil, "Hyphenate needs user dictionary")

-- Stock's word signal decides, not the text: a CJK passage without spaces
-- is a passage, and a later menu for another selection is not a word.
hl = newHighlight{ audiobook = narrated, text = "海岸比从山上看起来更近" }
release(hl, false)
eq(last().kind, "text", "CJK passage stays a passage")
hl = newHighlight{ audiobook = narrated, text = "shore" }
release(hl, true)
eq(last().kind, "word", "word from stock signal")
hl.selected_text = { text = "shore again", sboxes = {}, pos0 = { page = 1 } }
hl:onShowHighlightMenu()
eq(last().kind, "text", "signal tied to its own selection")

-- ── Link ────────────────────────────────────────────────────────────────
hl = newHighlight{ audiobook = narrated, text = "the shore", link = { link = "#x" } }
hl:onShowHighlightMenu()
sheet = last()
eq(sheet.kind, "link", "link kind")
eq(labels(sheet.rows), "Follow link|Play narration from here|Highlight|Add note|Dictionary|More actions", "link order")
sheet.rows[1].callback(); eq(log[#log], "link", "follow link handler")

-- ── Handmade TOC editing ────────────────────────────────────────────────
hl = newHighlight{ audiobook = narrated, handmade = true }
hl:onShowHighlightMenu()
more = find(last().rows, "More actions").page
eq(more.rows[1].text_func(), "Start TOC chapter", "TOC action first in More")
more.rows[1].hold_callback(); eq(log[#log], "toc_hold", "TOC hold kept")

-- ── Saved highlight ─────────────────────────────────────────────────────
hl = newHighlight{ audiobook = narrated }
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
eq(log[#log], "style:1", "style handler"); eq(closed[#closed], sheet, "style closes sheet")
more = find(sheet.rows, "More actions").page
eq(labels(more.rows), "Details|Text selection actions|Extend|Delete highlight", "saved More")
hl.hold_pos = nil -- a tap on a saved highlight has no pending hold
local saved = find(more.rows, "Text selection actions").page()
eq(saved.title, "Selection actions", "saved selection is a subpage")
eq(saved.icon, "pen", "the saved-highlight selection header uses the highlight pen")
eq(hl.highlight_dialog, sheet, "native onClose closes the highlight sheet")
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
eq(sheet.kind, "note", "note sheet")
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
eq(closed[#closed], sheet, "chooser closes"); eq(last().kind, "note", "chooser opens note")

-- ── Kill switch and fallback ────────────────────────────────────────────
settings.kobo_reader_sheets_off = true
local before = #shown
hl:onShowHighlightMenu()
eq(stock_calls[#stock_calls], "menu", "kill switch uses stock menu"); eq(#shown, before, "no sheet")
settings.kobo_reader_sheets_off = nil
local broken = newHighlight{ audiobook = narrated }
broken._highlight_buttons["99_broken"] = function() error("plugin bug") end
broken:onShowHighlightMenu()
eq(stock_calls[#stock_calls], "menu", "factory error falls back to the stock dialog")

-- ── Anchor: always beside the text, whatever the stock setting says ──────
-- The settings fake saved "center" on read (as stock does on the device).
eq(settings.highlight_dialog_position, "center", "stock default saved on read")
local a, down = M.anchor(newHighlight{}, nil)
eq(a.y, 295, "band starts above the selection (padding)"); eq(a.h, 50, "band covers the selection")
eq(a.pad, 5, "band names its padding, which a page a few pixels too tall may use")
eq(down, true, "prefers below")
settings.highlight_dialog_position = "top"
local hl2 = newHighlight{}
function hl2:_getDialogAnchor() return { y = 5 } end
eq(M.anchor(hl2, nil).y, 295, "stock position setting ignored: next to the text")
settings.highlight_dialog_position = "center"
eq(M.anchor(newHighlight{}, 1).y, 295, "saved highlight anchored to its visible boxes")
local hl3 = newHighlight{}
function hl3:getHighlightVisibleBoxes(i)
    if i == 1 then return { { x = 90, y = 300, w = 900, h = 40 } } end
    return { { x = 90, y = 500, w = 900, h = 40 } }
end
local band = M.anchor(hl3, { 1, 2 })
eq(band.y .. ":" .. band.h, "295:250", "chooser band spans every overlapping highlight")
hl3.selected_text = nil
eq(M.anchor(hl3, nil), nil, "no visible text and no hold: no band (the sheet opens at the bottom)")
-- No boxes: the line under the finger, in screen coordinates.
hl3.hold_pos = { x = 300, y = 420, page = 1 }
band, down = M.anchor(hl3, nil)
eq(band.y .. ":" .. band.h, "395:50", "no visible text: band around the hold position")
eq(down, true, "hold band prefers below")
hl3.selected_text = { text = "x", sboxes = {}, pos0 = { page = 1 } }
eq(M.anchor(hl3, nil).y, 395, "empty box list falls back to the hold position")
-- A paged document holds page coordinates: stock's transform gives the screen.
hl3.ui.paging = true
hl3.view.pageToScreenTransform = function(_, page, r) return { x = r.x, y = r.y + 1000 * page, w = r.w, h = r.h } end
eq(M.anchor(hl3, nil).y, 1395, "paged document: hold position through pageToScreenTransform")
hl3.view.pageToScreenTransform = function() return nil end
eq(M.anchor(hl3, nil), nil, "hold outside the visible page: no band")

-- ── Narration probe warmed at hold start, not on release ───────────────
flush() -- boundary moves above scheduled their re-placement
local probe_calls = 0
local warm = { _hasMediaOverlays = function() probe_calls = probe_calls + 1; return true end }
hl = newHighlight{ audiobook = warm }
queued_by = {}
hl:onHold()
eq(probe_calls, 0, "hold itself does not run the probe")
eq(queued_by[1], "tickAfterNext", "probe waits for the repaint that shows the held word")
eq(flush(), 1, "probe scheduled once after the hold")
eq(probe_calls, 1, "probe ran off the release path")
hl:onHold(); eq(#tasks, 0, "cached: nothing scheduled again")
hl:onShowHighlightMenu(); eq(probe_calls, 1, "release reuses the cache")
hl = newHighlight{ audiobook = nil }
hl:onHold(); eq(#tasks, 0, "no plugin: nothing scheduled")
-- An older UIManager without tickAfterNext still defers the probe.
local tick_after_next = UIManager.tickAfterNext
UIManager.tickAfterNext = nil
hl = newHighlight{ audiobook = warm }
queued_by = {}
hl:onHold()
eq(queued_by[1], "nextTick", "falls back to nextTick")
eq(probe_calls, 1, "fallback still defers the probe"); flush()
UIManager.tickAfterNext = tick_after_next
-- Warmed once when the book opens, so a tap on a saved highlight is cached too.
probe_calls = 0
hl = newHighlight{ audiobook = warm }
queued_by = {}
hl:onReaderReady()
eq(probe_calls, 0, "reader ready does not run the probe itself")
eq(queued_by[1], "tickAfterNext", "reader ready warms after the first repaint")
hl:onHold(); eq(#tasks, 1, "a hold before the warm-up ran does not schedule a second probe")
flush(); eq(probe_calls, 1, "one probe per book")
hl:showHighlightDialog(1)
find(find(last().rows, "More actions").page.rows, "Text selection actions").page()
eq(probe_calls, 1, "saved highlight selection actions reuse the warm cache")
hl = newHighlight{ audiobook = nil }
hl:onReaderReady(); eq(#tasks, 0, "no plugin: reader ready schedules nothing")
settings.kobo_reader_sheets_off = true
hl = newHighlight{ audiobook = warm }
hl:onReaderReady(); hl:onHold(); eq(#tasks, 0, "kill switch: no warm-up")
settings.kobo_reader_sheets_off = nil

-- ── Saved highlight: live quote, selection restored on Back and close ──
hl = newHighlight{ audiobook = narrated }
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
hl = newHighlight{ audiobook = narrated, text = "shore" }
release(hl, true)
more = find(last().rows, "More actions").page
eq(more.title, "Word actions", "word More title")
eq(find(more.rows, "Wikipedia").icon, nil, "Wikipedia has no glyph (gallery)")
hl = newHighlight{ audiobook = narrated }
hl:onShowHighlightMenu()
eq(find(last().rows, "More actions").page.title, "Selection actions", "passage More title")
hl._highlight_buttons["13_hello_plugin"] = function() return { text = "Toggle", checked_func = function() return true end,
    callback = function() end } end
hl:onShowHighlightMenu()
local toggle = find(find(find(last().rows, "More actions").page.rows, "Text tools").page.rows, "Toggle")
eq(toggle.checked_func(), true, "plugin checked_func forwarded")

-- ── The real sheet widget, with stubbed KOReader widgets ────────────────
local Geom = {}
Geom.__index = Geom
function Geom:new(o) return setmetatable(o or {}, Geom) end
function Geom:copy() return Geom:new{ x = self.x, y = self.y, w = self.w, h = self.h } end
function Geom:contains(g)
    return self.x <= g.x and self.y <= g.y and self.x + self.w >= g.x + (g.w or 0) and self.y + self.h >= g.y + (g.h or 0)
end
function Geom:combine(g)
    local x0, y0 = math.min(self.x, g.x), math.min(self.y, g.y)
    return Geom:new{ x = x0, y = y0, w = math.max(self.x + self.w, g.x + g.w) - x0,
        h = math.max(self.y + self.h, g.y + g.h) - y0 }
end
local function widget(size)
    return { new = function(_, o)
        o = o or {}
        o.getSize = function(this) return size(this) end
        o.free = function() end
        o.paintTo = function() end
        return o
    end }
end
local InputContainer = {}
function InputContainer:extend(o) o = o or {}; o.__index = o; return setmetatable(o, { __index = self }) end
function InputContainer:new(o)
    o = setmetatable(o or {}, self)
    if o.init then o:init() end
    return o
end
function InputContainer:handleEvent() end
package.loaded["ffi/blitbuffer"] = { Color8 = function(v) return v end, ColorRGB32 = function() return 0 end }
package.loaded["ui/font"] = { getFace = function(_, name, size) return { name = name, size = size } end }
package.loaded["ui/geometry"] = Geom
package.loaded["ui/gesturerange"] = { new = function(_, o) return o end }
package.loaded["ui/widget/container/inputcontainer"] = InputContainer
package.loaded["ui/widget/iconwidget"] = widget(function(w) return { w = w.width, h = w.height } end)
-- One-line labels; a quote fills the lines it is given.
package.loaded["ui/widget/textboxwidget"] = widget(function(w)
    return { w = w.width, h = w.text:sub(1, 3) == "\u{201C}" and w.height or 40 }
end)
package.loaded["ui/widget/textwidget"] = widget(function(w) return { w = 10 * #w.text, h = 30 } end)
local patch_dir = patch:match("^(.*/)") or "./"
local Real = dofile(patch_dir .. "KoboActionSheet.lua")
package.loaded.kobo_action_sheet = Real
local R = dofile(patch) -- the patch again, now over the real sheet
local u = Real.u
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

-- 1. A selection sheet over the real widget opens below the text even with
--    the stock setting saved as "center".
settings.highlight_dialog_position = "center"
hl = newHighlight{ audiobook = narrated }
R.showSelection(hl)
sheet = last()
eq(sheet.frame_y, 345, "real sheet opens just below the selection")

-- 2. Subpages keep the anchored edge; Back returns to the same place.
local function bandAt(y0, y1) return function() return { y = y0, h = y1 - y0 }, true end end
local small = { title = "Root", rows = rowsOf(3) }
small.rows[1].page = { title = "Tall", rows = rowsOf(12, "t") }
sheet = Real:new{ title = small.title, rows = small.rows, anchor = bandAt(700, 760) }
UIManager:show(sheet)
eq(sheet.frame_y, 760, "root below the band")
local root_h = sheet.frame_h
dirty = {}
tap(sheet, "r1")
eq(sheet.frame_y, 760, "taller subpage keeps the top edge below the text")
clear(sheet, 700, 760, "subpage"); inside(sheet, "subpage")
check(target(sheet, "next_rows") ~= nil, "subpage too tall for its side is paged")
local last_dirty = dirty[#dirty]
eq(last_dirty[3].y, 760, "repaint starts at the sheet, not above it")
check(last_dirty[3].h <= bottom_lim - 760 + u(2), "repaint limited to the sheet's side")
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

-- 3. Adjust selection: the highlight grows under the sheet, which moves.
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
hl = newHighlight{ audiobook = narrated }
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

-- 7. Overflow: 14 overlapping highlights page inside the screen.
hl = newHighlight{ audiobook = narrated }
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
check(prev0.chip and prev0.chip.w == u(28) and prev0.chip.h == u(32), "pager press is the panel's 28 x 32 chip")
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

-- 8. Press tint stays inside the rounded corners.
sheet = Real:new{ title = "Root", rows = small.rows, anchor = bandAt(700, 760) }
UIManager:show(sheet)
tap(sheet, "r1")
for _, id in ipairs({ "back", "close" }) do
    local t = target(sheet, id)
    local corner = sheet.border + math.ceil(u(11) * (1 - 1 / math.sqrt(2)))
    check(t.tint.x >= corner and t.tint.y >= corner and t.tint.x + t.tint.w <= sheet.frame_w - corner,
        id .. " tint clipped to the rounded frame")
end
UIManager:close(sheet)

-- 9. A boundary tap that moves nothing costs no sheet refresh.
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
dirty = {}
sheet:reanchor()
eq(#dirty, 0, "same band: no refresh")
check(sheet.parts == parts_before and sheet.targets == targets_before, "same band: the sheet is not rebuilt (a press stays valid)")
-- The far end of the highlight moves: the band changes, the sheet does not.
UIManager:close(sheet)
moving = { y0 = 1300, y1 = 1360 }
sheet = Real:new{ title = "Saved", rows = rowsOf(3),
    anchor = function() return { y = moving.y0, h = moving.y1 - moving.y0 }, true end }
UIManager:show(sheet)
eq(sheet.frame_y + sheet.frame_h, 1300, "above a low band")
parts_before = sheet.parts
dirty = {}
moving.y1 = 1440 -- End later added a line below
sheet:reanchor()
eq(#dirty, 0, "band grew away from the sheet: no refresh")
check(sheet.parts == parts_before, "band grew away from the sheet: not rebuilt")
moving.y0 = 1226 -- Start earlier added a line above: the sheet must move
sheet:reanchor()
eq(#dirty, 1, "band moved into the sheet: one refresh")
eq(sheet.frame_y + sheet.frame_h, 1226, "sheet follows the band")
dirty = {}
sheet:reanchor()
eq(#dirty, 0, "settled: no further refresh")
UIManager:close(sheet)
-- Through the reader patch: taps at a boundary that cannot move.
hl = newHighlight{ audiobook = narrated }
hl.hold_pos = nil
R.showHighlight(hl, 1)
sheet = last()
tap(sheet, "adjust")
local frame_before = sheet.frame_y
dirty = {}
tap(sheet, "End later"); tap(sheet, "Start earlier")
eq(flush(), 2, "each boundary tap checks the placement after the repaint")
eq(#dirty, 0, "boundary taps that move nothing do not refresh the sheet")
eq(sheet.frame_y, frame_before, "sheet stays put")
UIManager:close(sheet)

-- 11. Saved highlight placement: the quote goes first, pages keep at least
--     three rows, and the last resort is the screen edge on the roomier side.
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
hl = newHighlight{ audiobook = narrated }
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
SW, SH = 1680, 1264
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
SW, SH = 1264, 1680

-- 12. Never centered: no text band means the hold position, else the bottom.
sheet = Real:new{ title = "Root", rows = rowsOf(3) }
UIManager:show(sheet)
eq(sheet.frame_y + sheet.frame_h, bottom_lim, "no anchor: bottom of the screen, not the middle")
local bottom_y = sheet.frame_y
sheet:push({ title = "Sub", rows = rowsOf(2) })
eq(sheet.frame_y, bottom_y, "no anchor: later pages keep the place")
UIManager:close(sheet)
hl = newHighlight{ audiobook = narrated, hold_pos = { x = 300, y = 420, page = 1 } }
hl.selected_text.sboxes = nil
R.showSelection(hl)
sheet = last()
eq(sheet.frame_y, 445, "no boxes: opens below the hold position")
UIManager:close(sheet)
hl = newHighlight{ audiobook = narrated, hold_pos = false }
hl.selected_text.sboxes = nil
R.showSelection(hl)
sheet = last()
eq(sheet.frame_y + sheet.frame_h, bottom_lim, "no boxes and no hold: bottom of the screen")
UIManager:close(sheet)
hl = newHighlight{ audiobook = narrated, hold_pos = false }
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
dirty = {}
sheet:reanchor()
eq(sheet.frame_y, 760, "band gone: the sheet stays where it is")
eq(#dirty, 0, "band gone: no refresh")
UIManager:close(sheet)

-- 13. A page a few pixels too tall takes them from the screen margin, then
--     from the band's padding, before its rows are paged.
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
dirty = {}
far = { y = mid.y, h = mid.h + 62, pad = 5 }
sheet.anchor = function() return far, true end
sheet:reanchor("end")
eq(#dirty, 0, "squeezed sheet: the far end moved, no refresh")
eq(sheet.frame_y, top_lim - 6, "squeezed sheet: same place")
UIManager:close(sheet)
-- Through the reader patch: a one-line note in the middle of the page.
hl = newHighlight{ audiobook = narrated }
hl.hold_pos = nil
hl.ui.annotation.annotations[2].note = "Return to this passage."
function hl:getHighlightVisibleBoxes() return { { x = 90, y = mid.y + 5, w = 900, h = mid.h - 10 } } end
R.showNote(hl, 2, function() end)
sheet = last()
check(quoted(sheet) and rowCount(sheet) == 5 and not target(sheet, "next_rows"), "reader one-line note mid-page: whole")
clear(sheet, mid.y + 5, mid.y + mid.h - 5, "reader one-line note mid-page")
UIManager:close(sheet)

-- 14. Landscape: a page of one row is never the answer.
SW, SH = 1680, 1264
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

-- 15. A sheet at a screen edge leaves the adjusted end of the text in view.
local long = { y = 383, h = 498, pad = 5 } -- eight lines, landscape
local adjust_page = { title = "Adjust selection", intro = "Tap to adjust.",
    pairs = { { { text = "Start earlier" }, { text = "Start later" } }, { { text = "End earlier" }, { text = "End later" } } } }
sheet = Real:new{ title = "Saved highlight", quote = "The shore was closer", quote_lines = 2, quote_min_lines = 0,
    rows = rowsOf(5), anchor = function() return long, true end }
UIManager:show(sheet)
sheet:push(adjust_page)
eq(sheet.frame_y + sheet.frame_h, SH - u(8), "eight lines: Adjust selection opens at the roomier edge")
check(sheet.frame_y < long.y + long.h, "eight lines: that edge covers the end of the highlight")
dirty = {}
sheet:reanchor("end") -- End later moved a word on the same line: the band is the same
eq(sheet.frame_y, u(8), "end adjusted: the sheet goes to the top edge")
check(sheet.frame_y + sheet.frame_h < long.y + long.h - 62, "end adjusted: the last line is in view")
eq(#dirty, 1, "end adjusted: one refresh")
dirty = {}
long = { y = 383, h = 560, pad = 5 }
sheet:reanchor("end")
eq(sheet.frame_y, u(8), "end adjusted again: the sheet stays at the top edge")
eq(#dirty, 0, "end adjusted again: no refresh")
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
dirty = {}
sheet:reanchor("end")
eq(#dirty, 0, "tall page: the top edge would cover the end too, so the sheet stays")
UIManager:close(sheet)
-- Through the reader patch: End later, then Start earlier.
hl = newHighlight{ audiobook = narrated }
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
SW, SH = 1264, 1680

-- 16. The anchor is lost: the edge that was next to the text stays, and a
--     page that changed size is placed again inside the screen.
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
dirty = {}
sheet:reanchor()
check(quoted(sheet), "anchor lost: the quote is back")
eq(sheet.frame_y, top_lim, "anchor lost: the taller page grows up from its place, as far as the screen allows")
check(sheet.frame_y < short_top, "anchor lost: not down from its old top edge")
inside(sheet, "anchor lost above")
eq(#dirty, 1, "anchor lost: one refresh")
dirty = {}
sheet:reanchor()
eq(#dirty, 0, "anchor still lost: nothing more")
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

-- 10. A checked plugin button shows the stock checkmark.
local checked_label
package.loaded["ui/widget/textboxwidget"].new = function(_, o)
    if o.text and o.text:find("\u{2713}") then checked_label = o.text end
    o.getSize = function(this) return { w = this.width, h = 40 } end
    o.free = function() end
    return o
end
sheet = Real:new{ title = "Root", rows = { { text = "Toggle", checked_func = function() return true end } } }
UIManager:show(sheet)
eq(checked_label, "Toggle  \u{2713}", "checked row label")
UIManager:close(sheet)

print(("kobo-reader-sheets: %d checks, %d failures"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
