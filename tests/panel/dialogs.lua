-- run-host:
-- covers: patches/2-fern-reading-lists.lua patches/FernNavigation.lua patches/2-fern-dialogs-lists.lua
-- covers: patches/2-fern-dialogs-shared.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernScrollBar.lua
-- covers: patches/FernWindow.lua patches/2-fern-maintenance.lua
-- covers: patches/FernFields.lua patches/KoboPressFeedback.lua patches/KoboThemeLoad.lua
-- covers: patches/FernNumber.lua
-- tier: everyday
-- The shared dialogs and lists around stock's own code: drafts kept only for the text field they were typed in
-- (search fields included) and never for a password; which toasts still show and where; page buttons on dialogs a
-- tap outside closes; and the list rows' detail, check, tones and rules. At real size: editors with a long title
-- open, long help fits the screen, and the keyboard covers no button of a form.
-- What the windows look like and do is in tests/phase9/d.lua.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock" }
local widgets = T.use("widgets")
local check, eq, ui, noop = T.check, T.eq, k.ui.manager, function() end
local Geom, Size, Key = require("ui/geometry"), require("ui/size"), require("device/key")
local class = widgets.class

-- ── What stock's dialogs stand on ───────────────────────────────────────
-- Text boxes know how many lines they have, and carry the name the restyle tells them by.
local Box = widgets.TextBoxWidget
local initBox = Box.init
Box._evalCharWidthList = noop
function Box:init()
    initBox(self)
    self.vertical_string_list = {}
    for i = 1, self.lines do self.vertical_string_list[i] = i end
end
-- A text field that holds its text and paints nothing: stock's asks the text renderer where each character is.
local Field = T.module("ui/widget/inputtext", class{ text = "", height = 60 })
function Field:init() self.keyboard = {} end
function Field:getSize() return Geom:new{ w = self.width, h = self.height } end
function Field:getText() return self.text end
function Field:setText(text) self.text = text end
function Field:getTextHeight() return self.height end
function Field:getLineHeight() return 40 end
function Field:getKeyboardDimen() return Geom:new{ w = 1264, h = 500 } end
function Field:getFocusableWidgets() return {} end
for _, name in ipairs({ "focus", "unfocus", "onShowKeyboard", "onCloseKeyboard", "isKeyboardVisible", "paintTo", "free", "resyncPos",
        "onCloseWidget", "getPasswordToggleWidget" }) do Field[name] = noop end
T.module("ui/network/manager", {})
T.module("ui/widget/textviewer", class{ init = noop }) -- stock's needs the PDF library
-- The book information page: it shows its cover without a title bar.
local ImageViewer = T.module("ui/widget/imageviewer", class{})
function ImageViewer:init() self.built_with_title_bar = self.with_title_bar end
local BookInfo = T.module("apps/filemanager/filemanagerbookinfo", {})
function BookInfo:onShowBookCover() self.viewer = ImageViewer:new{ with_title_bar = false, fullscreen = true } end

local InputDialog, MultiInputDialog = require("ui/widget/inputdialog"), require("ui/widget/multiinputdialog")
local Notification, ConfirmBox = require("ui/widget/notification"), require("ui/widget/confirmbox")
local MultiConfirmBox, ButtonDialog = require("ui/widget/multiconfirmbox"), require("ui/widget/buttondialog")
local InfoMessage, Menu = require("ui/widget/infomessage"), require("ui/widget/menu")
local FileChooser = T.module("ui/widget/filechooser", Menu:extend{})

-- Stock's three search fields: each method builds its own InputDialog.
local opened
local function field(input, more)
    local dialog
    local spec = { title = "Note", input = input, buttons = { {
        { text = "Cancel", id = "close", callback = function() ui:close(dialog) end },
        { text = "Save", id = "save", callback = function() ui:close(dialog) end },
    } } }
    for name, value in pairs(more or {}) do spec[name] = value end
    dialog = (spec.fields and MultiInputDialog or InputDialog):new(spec)
    ui:show(dialog)
    opened = dialog
    return dialog
end
local ReaderSearch = T.module("apps/reader/modules/readersearch", {})
function ReaderSearch:onShowFulltextSearchInput(text) self.input_dialog = field(text or self.last_search_text or "") end
local ReaderBookmark = T.module("apps/reader/modules/readerbookmark", {})
function ReaderBookmark:onSearchBookmark() field(nil) end
local FileSearcher = T.module("apps/filemanager/filemanagerfilesearcher", {})
function FileSearcher:onShowFileSearch(text) field(text or FileSearcher.search_string) end

local Theme, Popup = T.patch("KoboTheme"), T.patch("KoboPopup")
-- The render scenes use the real icons.
package.loaded.kobo_theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
T.patch("2-fern-dialogs-lists")
T.patch("2-fern-dialogs-quiet")
T.patch("2-fern-dialogs-shared")
local Quiet, Lists, M = package.loaded.fern_dialogs_quiet, package.loaded.fern_lists, package.loaded.fern_dialogs_shared

local function press(dialog, id) dialog.button_table:getButtonById(id).callback() end
local function typed(dialog, text) dialog:setInputText(text) end
-- What a new field with this key opens with.
local function reopened(input, key) return field(input, { draft_key = key }):getInputText() end
-- Depth-first: the first widget the test accepts.
local function find(widget, test)
    for _, child in ipairs(widget) do
        if type(child) == "table" then
            local found = test(child) and child or find(child, test)
            if found then return found end
        end
    end
end
local function textBox(widget) return find(widget, function(w) return w.vertical_string_list end) end

-- ── Drafts ──────────────────────────────────────────────────────────────
-- Two new notes on two highlights: same title, same empty start.
typed(field("", { draft_key = "note\0book\0p1" }), "half a thought")
press(opened, "close")
eq(reopened("", "note\0book\0p9"), "", "a draft never reappears on another note")
eq(reopened("", "note\0book\0p1"), "half a thought", "the same note opens with its draft")
press(opened, "save")
eq(reopened("", "note\0book\0p1"), "", "saving clears the draft")
press(opened, "save")
-- No key: nothing kept, whatever the title.
typed(field("a.epub"), "b.epub"); press(opened, "close")
eq(field("a.epub"):getInputText(), "a.epub", "no key, no draft")
eq(next(Quiet.drafts), nil, "nothing stored without a key")
-- Password: never kept.
typed(field("", { text_type = "password", draft_key = "wifi" }), "secret"); press(opened, "close")
eq(Quiet.drafts.wifi, nil, "no password draft")
-- Re-layout runs init again: the draft is looked up once.
typed(field("", { draft_key = "k" }), "typed"); press(opened, "close")
local again = field("", { draft_key = "k" })
again.input = "edited since"; again:init()
eq(again.input, "edited since", "re-init keeps what is in the field")
-- Unchanged text keeps no draft.
field("same", { draft_key = "u" }); press(opened, "close")
eq(Quiet.drafts.u, nil, "unchanged text, no draft")
-- Several fields: kept without the password one.
local fields = { { text = "host" }, { text = "", text_type = "password" } }
local server = field(nil, { fields = fields, draft_key = "server" })
server.input_fields[1]:setText("new host"); server.input_fields[2]:setText("pw")
press(server, "close")
check(type(Quiet.drafts.server) == "table", "multi-field draft kept")
eq(Quiet.drafts.server and Quiet.drafts.server[2], nil, "no password in a multi-field draft")
eq(field(nil, { fields = fields, draft_key = "server" }).fields[1].text, "new host", "multi-field draft restored")
eq(fields[1].text, "host", "the caller's field table stays as given")

-- A field stock creates inside a function takes the caller's key.
Quiet.withDraftKey("rename\0/Books/a.epub", function() field("a.epub") end)
typed(opened, "a (draft).epub"); press(opened, "close")
local renamed = Quiet.drafts["rename\0/Books/a.epub"]
eq(renamed and renamed.text, "a (draft).epub", "withDraftKey keys a stock-made field")
eq(field("a.epub"):getInputText(), "a.epub", "outside the call, no key")

-- A caller that adds to the note (a translation saved to it) keeps both.
typed(field("Old note", { draft_key = "tr" }), "Old note, typed more"); press(opened, "close")
eq(reopened("Old note\n\nshore: la orilla", "tr"), "Old note, typed more\n\nshore: la orilla",
    "the draft and the caller's addition both kept")
eq(reopened("Something else", "tr"), "Something else", "a different starting text wins over an old draft")
eq(Quiet.restore({ text = "d", from = "x" }, "x"), "d", "same start: the draft")

-- ── Drafts of the search fields ─────────────────────────────────────────
check(type(Quiet.withDraftKey) == "function", "shared drafts loaded")
local function inBook(file, module) return setmetatable({ ui = { document = { file = file } } }, { __index = module }) end
local search = inBook("/books/a.epub", ReaderSearch)
local bookmarks = inBook("/books/a.epub", ReaderBookmark)
-- Find in book: typed, Cancel, reopened.
search:onShowFulltextSearchInput()
typed(opened, "harbo"); press(opened, "close")
search:onShowFulltextSearchInput()
eq(opened:getInputText(), "harbo", "Find in book: Cancel keeps the typed text")
-- Explicit queries take precedence when the draft started empty or the selected text happens to start with
-- the draft's original query.
search:onShowFulltextSearchInput("shore")
eq(opened:getInputText(), "shore", "explicit selection does not append to a draft from empty")
search:onShowFulltextSearchInput()
eq(opened:getInputText(), "harbo", "opening a different query leaves the draft available")
-- Another book has its own field.
inBook("/books/b.epub", ReaderSearch):onShowFulltextSearchInput()
eq(opened:getInputText(), "", "Find in book: another book starts empty")
press(opened, "close")
-- A search uses the text: no draft afterwards.
search:onShowFulltextSearchInput()
press(opened, "save")
search.last_search_text = "harbo"
search:onShowFulltextSearchInput()
eq(opened:getInputText(), "harbo", "Find in book: after a search, stock's last search")
typed(opened, ""); press(opened, "close")
search:onShowFulltextSearchInput()
eq(opened:getInputText(), "", "Find in book: a cleared field stays cleared")
-- Opened from a selection: the selected text wins over an older draft.
search:onShowFulltextSearchInput("shore")
eq(opened:getInputText(), "shore", "Find in book from a selection: the selection")
-- Bookmark search.
bookmarks:onSearchBookmark()
typed(opened, "storm"); press(opened, "close")
bookmarks:onSearchBookmark()
eq(opened:getInputText(), "storm", "bookmark search: Cancel keeps the typed text")
press(opened, "save")
bookmarks:onSearchBookmark()
eq(opened:getInputText(), "", "bookmark search: a search clears the draft")
-- File search.
FileSearcher:onShowFileSearch()
typed(opened, "tide"); press(opened, "close")
FileSearcher:onShowFileSearch()
eq(opened:getInputText(), "tide", "file search: Cancel keeps the typed text")
FileSearcher:onShowFileSearch("new query")
eq(opened:getInputText(), "new query", "explicit file search does not append to a draft from empty")
-- Without a book (no document), the stock method runs with no draft.
setmetatable({ ui = {} }, { __index = ReaderSearch }):onShowFulltextSearchInput()
check(opened.draft_key == nil, "no book: no draft key")
k.ui.reset()

-- ── Toasts ──────────────────────────────────────────────────────────────
-- A gesture's action says so, as stock's Dispatcher does: these sources show by default in stock.
Notification:setNotifySource(Notification.SOURCE_DISPATCHER)
local function toasts() return #ui._window_stack end
local function lastToast() return ui._window_stack[toasts()].widget.text end
eq(Notification:notify("Font size set to: 22."), false, "setting toast muted by default")
Notification:notify("Disabled touch input")
Notification:notify("Statistics disabled")
Notification:notify("Annotations exported", Notification.SOURCE_ALWAYS_SHOW)
eq(toasts(), 3, "toasts with no visible result still show")
Notification:notify("RTL page turning.")
eq(lastToast(), "RTL page turning.", "page turn gesture confirms right-to-left")
Notification:notify("LTR page turning.")
eq(lastToast(), "LTR page turning.", "page turn gesture confirms left-to-right")
Notification:notify("Page pinned")
eq(lastToast(), "Page pinned", "pin gesture confirms the page was saved")
k.settings.notification_sources_to_show_mask = Notification.SOURCE_ALL
Notification:notify("Font size set to: 22.")
eq(lastToast(), "Font size set to: 22.", "a chosen level applies")
k.settings.notification_sources_to_show_mask = nil
eq(Notification.SOURCE_DEFAULT, Notification.SOURCE_NONE, "settings page shows the real default")
k.ui.reset()

-- ── Page buttons and the plugin's own windows ───────────────────────────
local confirm = ConfirmBox:new{ text = "Delete?" }
eq(#confirm.key_events.Close, 3, "page buttons close a dismissable confirm")
confirm.key_events = { Close = { { "Back" } } } -- a re-init builds a new binding
M.pageKeys(confirm)
eq(#confirm.key_events.Close, 3, "page buttons come back after a re-init")
M.pageKeys(confirm)
eq(#confirm.key_events.Close, 3, "page buttons are added once")
eq(ConfirmBox:new{ text = "Delete?", dismissable = false }.key_events.Close, nil, "a confirm that needs a choice keeps it")
eq(ConfirmBox:new{ text = "Delete?", _plugin_chrome = true }.movable[1].radius, Size.radius.window,
    "the plugin's own chrome stays stock")
local function button(dialog, label) return find(dialog, function(w) return w.label_widget and w.text == label end) end
local toast = Notification:new{ text = "Saved" }
eq(toast.frame.radius, 22, "a toast has the round corners of the small notices")
check(toast[1][2] == toast.frame, "and no shadow under it")
-- Kept toasts sit in the Undo's place, stacked, and above a shown Undo.
local bar
T.module("kobo_undo", { place = function(_, h) return 0, 1500 - h end, current = function() return bar end })
local gap = M.unit(4)
local first = Notification:new{ text = "One" }
local tall = first.frame:getSize().h
eq(first[1][1].height, 1500 - tall, "a toast sits in the Undo's place")
ui:show(first)
eq(Notification:new{ text = "Two" }[1][1].height, first[1][1].height - tall - gap, "a second toast stacks above the first")
-- The first box uses more height than the next one, as with large type.
first._fern_toast_y = 1280
eq(Notification:new{ text = "Three" }[1][1].height + tall + gap, 1280, "toast placement uses the occupied bounds")
k.ui.reset()
bar = { dimen = { y = 1300, h = 100 } }
check(Notification:new{ text = "Four" }[1][1].height + tall <= 1300, "a toast shown with an Undo sits above it")
package.loaded.kobo_undo = nil

local input = field("")
input:paintTo(k.screen.bb, 0, 0)
eq(input.dialog_frame.dimen.h, input.dialog_frame:getSize().h, "a frame's refresh region is the frame")
-- Stock adds search options after Fern's keyboard height check measures the group.
local before = input.vgroup:getSize().h
local options = class{ getSize = function() return Geom:new{ w = 100, h = 25 } end, paintTo = noop }
eq(input._fern_input_height, 1680 - 500, "the keyboard fit check measures the original dialog")
input:addWidget(options:new{})
input:addWidget(options:new{})
check(input.vgroup:getSize().h >= before + 2 * 25, "the measured frame includes the added option rows")
check(pcall(input.paintTo, input, k.screen.bb, 0, 0), "the first paint has offsets for every row")
k.ui.reset()

-- ── Stock's own mark, when Fern's press patch is deleted ────────────────
do
    local ran
    local box = field("")
    box.button_table.buttons_layout[1][2].callback = function() ran = true end
    box:paintTo(k.screen.bb, 0, 0)
    local save = box.button_table.buttons_layout[1][2]
    local fill = save.frame.background
    check(save._fern_box, "the form's button has Fern's box")
    local ok, message = pcall(save.onTapSelectButton, save)
    check(ok and ran, "a tap runs the action with stock's mark on: " .. tostring(message))
    eq(save.frame.background, fill, "the box has its color back after the mark")
end

-- The Bluetooth window's icon box.
local function themed(name) return Theme.color(Theme.resolved()[name], true) end
local bluetooth = M.radioIcon("bluetooth")
check(bluetooth[1].file:match("kobo%-popup%-icons/bluetooth%.svg$") and bluetooth[1].alpha,
    "the Bluetooth symbol on a transparent background")
check(bluetooth.background == themed("tint") and bluetooth.color == themed("accent") and bluetooth.radius > 0,
    "the rounded box uses the theme's tint and outline")
Theme.set("palette", "sky")
local repainted = M.radioIcon("bluetooth").background
check(repainted == themed("tint") and repainted ~= bluetooth.background, "a new box follows a theme change")

-- ── The book-information cover only ─────────────────────────────────────
BookInfo:onShowBookCover()
eq(BookInfo.viewer.built_with_title_bar, true, "the book-information cover gets the title bar and ×")
eq(ImageViewer:new{ with_title_bar = false }.built_with_title_bar, false, "other image views stay full-bleed")

-- ── A page press that closes a window does only that ────────────────────
k.ui.reset()
local turns = 0
local reader = { name = "reader", covers_fullscreen = true, paintTo = noop, dimen = k.screen:getSize() }
function reader:handleEvent(event)
    if event.handler == "onKeyPress" or event.handler == "onKeyRepeat" then turns = turns + 1 end
end
local function key(handler) ui:handleInputEvent({ handler = handler, args = { Key:new("RPgFwd", {}) } }) end
ui:show(reader)
ui:show(ConfirmBox:new{ text = "Delete?" })
key("onKeyPress")
eq(#ui._window_stack, 1, "the press closed the dialog")
key("onKeyRepeat"); key("onKeyRepeat")
eq(turns, 0, "holding on doesn't turn the page under it")
key("onKeyRelease"); key("onKeyPress")
eq(turns, 1, "the next press turns the page")
key("onKeyRepeat")
eq(turns, 2, "repeats over the page still turn it")

-- ── Step boxes ──────────────────────────────────────────────────────────
local corner
local small = { frame = { margin = 0, bordersize = 1, getSize = function() return { w = 20, h = 20 } end, paintTo = noop } }
M.stepBox(small)
local function rounded(_, _, _, _, _, _, r) corner = r end
small.frame:paintTo({ paintRoundedRect = rounded, paintRoundedRectRGB32 = rounded, paintBorder = noop, paintBorderRGB32 = noop }, 0, 0)
check(corner and corner <= 9, "a small step box never asks for more than half its size as corner")

-- ── Lists ───────────────────────────────────────────────────────────────
local MUTED, INK = Popup.tokenGray("muted"), Popup.tokenGray("ink")
local function list(items, more)
    local spec = { item_table = items, title = "List" }
    for name, value in pairs(more or {}) do spec[name] = value end
    return Menu:new(spec).item_group
end
-- A row's texts on the right: the detail, then the check.
local function right(item)
    local texts = {}
    find(item._underline_container, function(w)
        if w.getWidth and w.face == item.info_face then texts[#texts + 1] = w end
    end)
    return texts
end
local items = { { text = "One", mandatory = "12" }, { text = "Two", mandatory = "40" } }
items.current = 2
local toc = list(items)
eq(toc[1]._underline_container.color.a, 0xAA, "row rules in the popups' row gray")
eq(right(toc[1])[1].fgcolor, MUTED, "detail in the muted gray")
eq(toc[2].bold, false, "the current row is not bold")
local checked = right(toc[2])
check(#checked == 2 and checked[2].text == "\u{2713}", "the current row ends with the check")
local Tones = package.loaded.fern_fields
eq(checked[2] and checked[2].fgcolor, Tones.tone("selection"), "the check has the selection color")
eq(toc[2][1].background, Tones.tone("tint"), "the current row has the theme's tint")
eq(toc[1][1].background, nil, "the others have none")
-- A caller's detail and current.
local chapters = list({ { text = "Ch 1", start = 0 }, { text = "Ch 2", start = 754 } }, { fern_list = {
    detail = function(item) return ("%d:%02d"):format(math.floor(item.start / 60), item.start % 60) end,
    current = function(item) return item.start == 0 end } })
eq(right(chapters[2])[1].text, "12:34", "the caller's detail fills the right column")
checked = right(chapters[1])
check(checked[2] and checked[2].text == "\u{2713}", "the caller's current row")
-- during(): a Menu stock builds inside the call.
local built
Lists.during({ detail = function() return false end }, function() built = list({ { text = "x", mandatory = "9" } }) end)
eq(right(built[1])[1].text, "", "false clears the right column")
-- Details in the UI sans; a list that dims some details keeps two tones.
eq(toc[1].info_face.orig_font, "smallinfofont", "the detail in the UI sans, not monospace")
local marks = list({ { text = "a", mandatory = "p. 3" }, { text = "b", mandatory = "p. 90", mandatory_dim = true } })
eq(right(marks[1])[1].fgcolor, INK, "before the current page: ink")
eq(right(marks[2])[1].fgcolor, MUTED, "after the current page: muted")
-- Opt-outs: the file browser, and fern_list = false.
local stock = require("ffi/blitbuffer").COLOR_BLACK
eq(right(FileChooser:new{ item_table = { { text = "a.epub", mandatory = "1 MB" } } }.item_group[1])[1].fgcolor, stock,
    "the file browser's rows are left alone")
eq(right(list({ { text = "x", mandatory = "1" } }, { fern_list = false })[1])[1].fgcolor, stock,
    "fern_list = false keeps the stock look")

-- ── Windows at their real size ──────────────────────────────────────────
-- A new scene with Fern's header and text as wide as Noto Sans on average (0.55 of its size in bold, 0.48 in
-- regular), so a window that does not open or does not fit shows here. Its look still needs a render.
k = T.koreader{ ui = "stock" }
widgets = T.use("widgets")
ui, Geom, Size = k.ui.manager, require("ui/geometry"), require("ui/size")
local Words, Lines = widgets.TextWidget, widgets.TextBoxWidget
local function wide(label, face, bold)
    local strong = bold or face.orig_font:match("tfont$") or face.orig_font:match("bold$")
    return math.ceil(select(2, label:gsub("[^\128-\191]", "")) * face.size * (strong and 0.55 or 0.48))
end
function Words:getSize()
    local w = wide(self.text or "", self.face, self.bold)
    self.truncated = self.max_width and w > self.max_width
    return Geom:new{ w = self.truncated and self.max_width or w,
        h = self.forced_height or math.ceil(self.face.size * 1.36) + 2 * self.padding }
end
-- Wraps at spaces, like stock. With a height it shows the lines that fit in it. It paints as stock's does: one
-- block with its background, drawn when it is built.
local BB = require("ffi/blitbuffer")
Lines._evalCharWidthList = noop
function Lines:init()
    self.line_height_px = math.floor((1 + self.line_height) * self.face.size + 0.5)
    self.vertical_string_list = {}
    for paragraph in (self.text .. "\n"):gmatch("(.-)\n") do
        local line = ""
        for word in paragraph:gmatch("%S+") do
            local longer = line == "" and word or line .. " " .. word
            if line ~= "" and wide(longer, self.face, self.bold) > self.width then
                table.insert(self.vertical_string_list, line)
                longer = word
            end
            line = longer
        end
        table.insert(self.vertical_string_list, line)
    end
    self.lines = #self.vertical_string_list
    self.shown_lines = self.height and math.max(1, math.floor(self.height / self.line_height_px)) or self.lines
    if self.height_adjust then self.shown_lines = math.min(self.shown_lines, self.lines) end
    self.dimen = self:getSize()
    self:_renderText()
end
function Lines:_renderText()
    self._bb = BB.new(self.width, math.max(1, self.dimen.h))
    self._bb:fill(self.bgcolor)
    for i = 1, math.min(self.shown_lines, self.lines) do
        local w = math.min(self.width, wide(self.vertical_string_list[i], self.face, self.bold))
        self._bb:paintRect(math.floor((self.width - w) / 2), math.floor((i - 0.85) * self.line_height_px), w,
            self.line_height_px, self.fgcolor)
    end
end
function Lines:update() self:_renderText() end
-- A button's two lines stand closer together, and the letters reach a little below the last one.
local sizeOfLines = Lines.getSize
function Lines:getSize()
    local size = sizeOfLines(self)
    if self.height_adjust then size.h = size.h + math.ceil(self.line_height_px * 0.15) end
    return size
end
function Lines:paintTo(bb, x, y) bb:blitFrom(self._bb, x, y, 0, 0, self.width, self._bb:getHeight()) end
-- The field asks for its height as stock's does: the lines of its text, or of its hint while it is empty. A
-- password brings its “Show password”. The keyboard has five rows.
local CheckButton, FrameContainer = require("ui/widget/checkbutton"), require("ui/widget/container/framecontainer")
local Input = T.module("ui/widget/inputtext", require("ui/widget/container/inputcontainer"):extend{ text = "", hint = "", margin = Size.margin.default,
    padding = Size.padding.default, bordersize = Size.border.inputtext })
function Input:init()
    self.keyboard = { dimen = Geom:new{ w = k.screen:getWidth(), h = k.screen:scaleBySize(64 * 5) } }
    if self.text_type == "password" then
        self._password_toggle = CheckButton:new{ text = "Show password", parent = self.parent, width = self.width }
    end
    self:initTextBox(self.text)
end
function Input:initTextBox(value)
    self.text = value or self.text
    self.box = Lines:new{ text = self.text ~= "" and self.text or self.hint or "", face = self.face, width = self.width, height = self.height }
    if self.height then self.box.height = math.max(self.height, self.box.line_height_px) end -- one line at least
    self.height = self.height or self.box:getTextHeight()
    self[1] = FrameContainer:new{ margin = self.margin, padding = self.padding, bordersize = self.bordersize,
        color = BB.COLOR_BLACK, self.box } -- stock's color for the field typed in
    self._frame_textwidget = self[1]
end
function Input:getSize() return self[1]:getSize() end
function Input:getText() return self.text end
function Input:setText(value) self:initTextBox(value) end
function Input:getTextHeight() return self.height end
function Input:getLineHeight() return self.box.line_height_px end
function Input:getKeyboardDimen() return self.keyboard.dimen end
function Input:getFocusableWidgets() return { self, self._password_toggle } end
function Input:getPasswordToggleWidget() return self._password_toggle end
function Input:isKeyboardVisible() return true end
for _, name in ipairs({ "focus", "unfocus", "onShowKeyboard", "onCloseKeyboard", "free", "resyncPos", "onCloseWidget" }) do Input[name] = noop end
T.module("ui/network/manager", {})
T.module("ui/widget/textviewer", widgets.class{ init = noop })
local FontList = T.module("fontlist", { fontinfo = {}, getLocalizedFontName = noop }) -- stock's reads the font files
Popup = T.patch("KoboPopup")
T.module("kobo_popup", Popup)
T.patch("2-fern-consistency-chrome")
package.loaded.kobo_theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
T.patch("2-fern-dialogs-shared")
local function kind(class) return function(w) return getmetatable(w) == class end end

-- An editor whose title is too long for one line opens: stock then builds its title bar twice, and a color
-- can't be compared with nil.
local TitleBar, LineWidget = require("ui/widget/titlebar"), require("ui/widget/linewidget")
for _, editor in ipairs({ { "Books", "spinwidget" },
        { "Read page duration limits", "doublespinwidget" }, { "Timeout for autosuspend", "datetimewidget" } }) do
    local title, class = editor[1], require("ui/widget/" .. editor[2])
    local opens, window = pcall(class.new, class, { title_text = title, value = 3, value_min = 1, value_max = 5,
        left_value = 1, left_min = 0, left_max = 9, right_value = 2, right_min = 0, right_max = 9,
        hour = 0, min = 15, width_factor = 0.6 })
    check(opens, ("the editor “%s” opens (%s)"):format(title, opens and "" or tostring(window):match("[^/]*$")))
    local head_bar = opens and find(window, kind(TitleBar))
    local rule = head_bar and find(head_bar, kind(LineWidget))
    if opens then
        eq(rule and rule.background and rule.background:getColor8().a, package.loaded.fern_fields.tone("line", true):getColor8().a,
            "the rule under “" .. title .. "” has the window's color")
    end
end

-- Help of any length stays inside the screen, on pages, with its way out.
local Message = require("ui/widget/infomessage")
for _, turned in ipairs({ false, true }) do
    k.screen:setRotationMode(turned and k.screen.DEVICE_ROTATED_CLOCKWISE or k.screen.DEVICE_ROTATED_UPRIGHT)
    for length = 100, 1600, 100 do
        local window = Message:new{ fern_title = "Help", text = ("A sentence of help for the reader. "):rep(60):sub(1, length) }
        check(window.movable:getSize().h <= k.screen:getHeight(), "help of " .. length .. " characters fits the screen")
        check(window.movable[1]:control("close"), "help of " .. length .. " characters has its ×")
    end
end

-- ── Forms and the keyboard ──────────────────────────────────────────────
-- With the keyboard open, all of a form is above it: the buttons under the fields in portrait, beside the title in
-- landscape. Stock's forms with their titles, rows, fields and options.
local Form, Fields = require("ui/widget/inputdialog"), require("ui/widget/multiinputdialog")
local function turn(wide_screen)
    k.screen:setRotationMode(wide_screen and k.screen.DEVICE_ROTATED_CLOCKWISE or k.screen.DEVICE_ROTATED_UPRIGHT)
end
local function form(spec)
    local copy = { title = spec.title, input = spec.input or "", description = spec.description, buttons = {},
        width = spec.width, text_height = spec.text_height, use_available_height = spec.use_available_height }
    for i, labels in ipairs(spec.buttons) do
        copy.buttons[i] = {}
        for j, label in ipairs(labels) do
            local one = { text = label, callback = noop, id = label == "Cancel" and "close" or nil }
            for key, value in pairs(spec.states and spec.states[label] or {}) do one[key] = value end
            copy.buttons[i][j] = one
        end
    end
    for i, one in ipairs(spec.fields or {}) do
        copy.fields = copy.fields or {}
        copy.fields[i] = { hint = one[1], description = one.about, text = one.text or "", text_type = one.password and "password" or nil }
    end
    local dialog = (spec.fields and Fields or Form):new(copy)
    for _, label in ipairs(spec.options or {}) do dialog:addWidget(CheckButton:new{ text = label, parent = dialog }) end
    return dialog
end
local function free(dialog) return k.screen:getHeight() - dialog._input_widget:getKeyboardDimen().h end
-- Where a widget was painted, for a form painted once as UIManager does.
local function painted(dialog)
    dialog:paintTo(k.screen.bb, 0, 0)
    return dialog.button_table.dimen, dialog.dialog_frame.dimen
end
local function fits(dialog, name)
    local row_of_buttons, whole = painted(dialog)
    local bottom = row_of_buttons.y + row_of_buttons.h
    check(bottom <= free(dialog) and whole.y >= 0 and dialog.dialog_frame:getSize().h <= free(dialog),
        ("the keyboard covers no button of %s (%d of %d px)"):format(name, dialog.dialog_frame:getSize().h, free(dialog)))
    return row_of_buttons, whole
end
-- Nothing of a form lies over something else or past its edge.
local function apart(dialog, name)
    local places, whole = dialog._fern_places, dialog.dialog_frame[1]:getSize()
    check(places, name .. ": Fern lays the form out")
    for i, a in ipairs(places or {}) do
        local size = a[1]:getSize()
        check(a[2] >= 0 and a[3] >= 0 and a[2] + size.w <= whole.w and a[3] + size.h <= whole.h,
            ("%s: part %d is inside the window"):format(name, i))
        for j = i + 1, #places do
            local b = places[j]
            local other = b[1]:getSize()
            check(a[2] + size.w <= b[2] or b[2] + other.w <= a[2] or a[3] + size.h <= b[3] or b[3] + other.h <= a[3],
                ("%s: parts %d and %d are apart"):format(name, i, j))
        end
    end
end
local function titleOf(dialog)
    local shown = dialog.title_bar.title_widget
    return shown.text == dialog.title and not (shown.isTruncated and shown:isTruncated()), shown.face.size,
        shown.vertical_string_list and #shown.vertical_string_list or 1
end
local function pairsOf(count)
    local list_of_rows = {}
    for i = 1, count do list_of_rows[i] = { "Left " .. i, "Right " .. i } end
    list_of_rows[count][1] = "Cancel"
    return list_of_rows
end
local short_forms = {
    ["Go to page"] = { title = "Enter page number or percentage", buttons = pairsOf(3) },
    ["File search"] = { title = "Enter text to search for in filename", buttons = { { "Cancel", "Home folder", "Current folder" } },
        options = { "Case sensitive", "Include subfolders", "Also search in book metadata" } },
    -- One title line is not enough here: it gets the longer forms' layout.
    ["File search, long labels"] = { title = "Enter text to search for in filename", buttons = { { "Abbrechen", "Startordner", "Dieser Ordner" } },
        options = { "Groß- und Kleinschreibung beim Suchen beachten", "Alle Unterordner mit einbeziehen", "Auch die Metadaten der Bücher durchsuchen" } },
    ["the dictionary window's look-up field"] = { title = "Enter a word or phrase to look up", buttons = pairsOf(3) },
}
-- The buttons share the first line with the title in landscape and end the form in portrait.
local function laidOut(dialog, name, landscape)
    local buttons_at, box = fits(dialog, name)
    apart(dialog, name)
    check(titleOf(dialog), name .. ": the whole title is shown")
    local first_field = (dialog.input_fields or { dialog._input_widget })[1][1].dimen
    if landscape then
        check(buttons_at.y + buttons_at.h <= first_field.y and buttons_at.x > box.x + box.w / 4, name .. ": the buttons are beside the title")
    else
        check(buttons_at.y >= first_field.y + first_field.h, name .. ": the buttons are below the fields")
    end
    check(box.x >= 0 and box.x + box.w <= k.screen:getWidth(), name .. ": the window is inside the screen")
end
local function bothWays(name, spec)
    for _, wide_screen in ipairs({ true, false }) do
        turn(wide_screen)
        laidOut(form(spec), name .. (wide_screen and " in landscape" or " in portrait"), wide_screen)
    end
end
for name, spec in pairs(short_forms) do bothWays(name, spec) end

-- A label that takes smaller text or two lines stays inside its button's box and leaves the box whole.
local function gray(x, y) return k.screen.bb:getPixel(x, y):getColor8().a end
-- What the label of a painted button changes on the screen, and the box without it.
local function labelMarks(dialog, one)
    k.screen.bb:fill(BB.COLOR_WHITE)
    painted(dialog)
    local at, with = one.frame.dimen, {}
    for y = 0, at.h - 1 do for x = 0, at.w - 1 do with[y * at.w + x] = gray(at.x + x, at.y + y) end end
    local paint = rawget(one.label_widget, "paintTo")
    one.label_widget.paintTo = noop
    painted(dialog)
    one.label_widget.paintTo = paint
    local middle, darker, lighter = math.floor(at.h / 2), 0, 0
    local filled = gray(at.x + 8, at.y + middle) < 0x80
    local marks = { left = at.w, right = -1, top = at.h, bottom = -1, color = 0xFF, w = at.w, h = at.h,
        boxed = filled or gray(at.x, at.y + middle) < gray(at.x + 8, at.y + middle) }
    for y = 0, at.h - 1 do
        for x = 0, at.w - 1 do
            local now, plain_box = with[y * at.w + x], gray(at.x + x, at.y + y)
            if now ~= plain_box then
                marks.left, marks.right = math.min(marks.left, x), math.max(marks.right, x)
                marks.top, marks.bottom = math.min(marks.top, y), math.max(marks.bottom, y)
                marks.color = math.min(marks.color, now)
                if now > plain_box then lighter = lighter + 1 else darker = darker + 1 end
            end
        end
    end
    marks.wrong = filled and darker or lighter
    return marks
end
local function inBox(dialog, label, where)
    local one = button(dialog, label)
    local marks = labelMarks(dialog, one)
    local rim = 2
    check(marks.boxed, where .. ": “" .. label .. "” has a box")
    check(marks.right > marks.left, where .. ": “" .. label .. "” is shown")
    eq(marks.wrong, 0, where .. ": “" .. label .. "” paints over no part of its box")
    check(marks.left >= rim and marks.right < marks.w - rim and marks.top >= rim and marks.bottom < marks.h - rim,
        ("%s: “%s” stays inside the box: %d to %d of %d px, %d to %d of %d px, line %d"):format(where, label,
            marks.left, marks.right, marks.w, marks.top, marks.bottom, marks.h, rim))
    return one
end
M, Tones = package.loaded.fern_dialogs_shared, package.loaded.fern_fields
local tight = {
    ["File search"] = { title = "Enter text to search for in filename", options = { "Distinguir mayúsculas y minúsculas",
        "Incluir subcarpetas", "Buscar también en los metadatos del libro" },
        buttons = { { "Cancelar", "Carpeta de inicio", "Carpeta actual" } } },
    ["Go to page"] = { title = "Enter page number or percentage", buttons = {
        { "Закрепить текущую страницу", "Перейти на закреплённую страницу" }, { "Просмотр", "Перейти на %" },
        { "Отменить", "Перейти на страницу" } } },
}
for name, spec in pairs(tight) do
    for _, wide_screen in ipairs({ true, false }) do
        turn(wide_screen)
        local dialog, where = form(spec), name .. (wide_screen and " in landscape" or " in portrait")
        for _, labels in ipairs(spec.buttons) do
            for _, label in ipairs(labels) do inBox(dialog, label, where) end
        end
    end
end
-- A label that fits keeps stock's size and place. One that gets a longer text later keeps its box too.
local plain_form = form{ title = "Note", buttons = { { "Cancel", "Save" } } }
local save = inBox(plain_form, "Save", "a short label")
local text_size = save.label_widget.face.orig_size
eq(save.padding_h, Size.padding.button, "a short label keeps its place")
save:setText("This text can’t be edited or saved here", save.width)
check(inBox(plain_form, save.text, "a new label").label_widget.vertical_string_list, "a longer label takes two lines")
save:setText("Save", save.width)
eq(inBox(plain_form, "Save", "the short label again").label_widget.face.orig_size, text_size, "a short label gets its text size back")

-- A label on two lines follows its button: its letters take the ink or the disabled color, and the box stays whole.
local pinned = "Перейти на закреплённую страницу"
local ink, faded = Tones.tone("ink", true):getColor8().a, Tones.tone("disabled", true):getColor8().a
local open_page = false
local function pinnedButton(state)
    local dialog = form{ title = "Note", buttons = { { "Закрепить текущую страницу", pinned } }, states = { [pinned] = state } }
    return button(dialog, pinned), function(color, where)
        local one = button(dialog, pinned)
        check(one.label_widget.vertical_string_list, where .. ": the label has two lines")
        eq(labelMarks(dialog, one).color, color, where .. ": the color of the letters")
        inBox(dialog, pinned, where)
    end
end
local one, shows = pinnedButton{}
shows(ink, "a button that starts enabled")
one:disable()
shows(faded, "a button that is disabled")
one, shows = pinnedButton{ enabled = false }
shows(faded, "a button that starts disabled")
one:enable()
shows(ink, "a button that is enabled")
pinned = "Перейти на сохранённую страницу"
one:setText(pinned, one.width)
shows(ink, "a new text of the same width")
one:disable()
shows(faded, "a new text of the same width, disabled")
one, shows = pinnedButton{ enabled_func = function() return open_page end }
shows(faded, "a button whose state is no")
open_page = true
shows(ink, "a button whose state changes to yes")
open_page = false
shows(faded, "a button whose state changes back to no")

-- An editor over the whole screen keeps its earlier look: white, with gray button boxes and nothing of the
-- window's color.
for _, wide_screen in ipairs({ false, true }) do
    turn(wide_screen)
    local editor = Form:new{ title = "Style tweak", description = "Its rules", input = "p { margin: 0; }", fullscreen = true,
        buttons = { { { text = "Cancel", id = "close", callback = noop }, { text = "Save", callback = noop } } } }
    editor:addWidget(CheckButton:new{ text = "Wrap lines", parent = editor })
    k.screen.bb:fill(BB.COLOR_WHITE)
    editor:paintTo(k.screen.bb, 0, 0)
    local tinted, grays = 0, 0
    for y = 0, k.screen:getHeight() - 1, 3 do
        for x = 0, k.screen:getWidth() - 1, 3 do
            local c = k.screen.bb:getPixel(x, y):getColorRGB32()
            if c.r ~= c.g or c.g ~= c.b then tinted = tinted + 1 elseif c.r > 0 and c.r < 255 then grays = grays + 1 end
        end
    end
    eq(tinted, 0, "a full-screen editor has no colored patch"); check(grays > 0, "its buttons have their gray boxes")
    -- Its field's line is the palette's gray, and stays so while typing. A Fern window's is black.
    local shade = package.loaded.fern_dialogs_shared.gray("step_line", BB.COLOR_DARK_GRAY)
    editor._input_widget:setText("p { margin: 1em; }")
    local outline = editor._input_widget._frame_textwidget.color
    eq(outline:getColorRGB32().r, shade:getColorRGB32().r, "a full-screen editor's field has its gray line")
    check(outline:getColorRGB32().r > 0x80 and outline:getColorRGB32().r < 0xD0, "gray, not black: " .. outline:getColorRGB32().r)
    local window = Form:new{ title = "Name", input = "Harbor", buttons = { { { text = "Cancel", id = "close", callback = noop } } } }
    eq(window._input_widget._frame_textwidget.color:getColorRGB32().r, 0, "a window's field typed in is black")
end
turn(false)

-- Forms with many fields, options or long texts. German labels stand for long ones.
local account = { { "Server display name" }, { "WebDAV address, for example https://example.com/dav" }, { "Username" },
    { "Password", password = true }, { "Start folder, for example /books" } }
local long_forms = {
    ["bookmark search"] = { title = "Search bookmarks", buttons = { { "Cancel", "Search" } },
        options = { "Case sensitive", "highlights", "notes", "page bookmarks" } },
    ["the OPDS catalog"] = { title = "Add OPDS catalog", buttons = { { "Cancel", "Save" } },
        fields = { { "Catalog name" }, { "Catalog URL" }, { "Username (optional)" }, { "Password (optional)", password = true } },
        options = { "Use server filenames", "Sync catalog" } },
    ["the OPDS catalog, long labels"] = { title = "Edit OPDS catalog", buttons = { { "Abbrechen", "Speichern und schließen" } },
        fields = { { "Anzeigename des Katalogs", text = "Harbor" }, { "Katalogadresse", text = "https://catalog.example.org/"
            .. ("a-long-address/"):rep(3) }, { "Benutzername (nur wenn der Katalog einen verlangt)" },
            { "Passwort (nur wenn der Katalog eines verlangt)", password = true } },
        options = { "Dateinamen vom Server übernehmen", "Katalog mit dem Gerät synchronisieren" } },
    ["a cloud storage account"] = { title = "WebDAV server settings", buttons = { { "Cancel", "Info", "Save" } }, fields = account },
    ["the older cloud storage account"] = { title = "Add WebDAV account", buttons = { { "Cancel", "Info", "Save" } }, fields = account },
    ["Dropbox"] = { title = "Dropbox server settings", buttons = { { "Cancel", "Info", "Save" } }, fields = { { "Name" },
        { "Dropbox refresh token\nor long-lived token (deprecated)" }, { "Dropbox <APP_KEY>:<APP_SECRET>\n(leave blank for long-lived token)" },
        { "Start folder, for example /books" } } },
    ["the Wikipedia languages"] = { title = "Wikipedia languages", input = "en", buttons = { { "Cancel", "Save" } },
        description = "Enter one or more Wikipedia language codes (the 2 or 3 letters before .wikipedia.org), in the order you wish to "
            .. "see them available, separated by a space. For example:\n    en fr zh\n\nFull list at https://en.wikipedia.org/wiki/List_of_Wikipedias" },
    -- Forms the patch doesn't name.
    ["Find in book, long labels"] = { title = "Enter text to search for", input = "harbor", buttons = pairsOf(2),
        options = { "Groß- und Kleinschreibung beim Suchen beachten", "Regulärer Ausdruck (langsam, siehe die Hilfe)" } },
    ["a review"] = { title = "Edit review", input = "A calm book.", text_height = 400, width = 1300, buttons = { { "Cancel", "Save" } } },
    ["a wide form"] = { title = "Set a new value", input = "300", width = 1500, buttons = pairsOf(2),
        description = ("A sentence that says what the value does. "):rep(8) },
    ["a sign-in"] = { title = "Register or sign in to the sync server", fields = { { "Username" }, { "Password", password = true } },
        buttons = { { "Cancel" }, { "Sign in" }, { "Create a new account" } } },
    ["a form with text above its fields"] = { title = "Set the server", buttons = { { "Cancel", "Save" } }, fields = {
        { "", about = "The address of the server", text = "https://reader.example.org" }, { "", about = "Your name on that server" },
        { "", about = "The folder for new books" } } },
}
for name, spec in pairs(long_forms) do bothWays(name, spec) end

-- A text stays right above the field it is about, and is as wide as that field.
for count = 3, 6 do
    local spec = { title = "Set the server", buttons = { { "Cancel", "Save" } }, fields = {} }
    for i = 1, count do spec.fields[i] = { "", about = "What the field is for: " .. i } end
    turn(true)
    local labelled = form(spec)
    laidOut(labelled, count .. " fields with text above them", true)
    local place = {}
    for _, part in ipairs(labelled._fern_places) do place[part[1]] = part end
    local group, about = labelled.dialog_frame[1], 0
    for i, row in ipairs(group) do
        local field = row[1] and row[1].initTextBox and row[1]
        local text = field and find(group[i - 1], kind(Lines))
        if text then
            about = about + 1
            local where = ("%d fields: the text of field %d "):format(count, about)
            eq(place[group[i - 1]][2], place[row][2], where .. "starts where the field does")
            eq(place[group[i - 1]][3] + group[i - 1]:getSize().h, place[row][3], where .. "is right above it")
            eq(text.width, row[1]:getSize().w, where .. "is as wide as the field")
        end
    end
    eq(about, count, count .. " fields: each has its text")
end
-- Several fields without a text take their name from the hint, which leaves the field unless it says more.
for _, wide_screen in ipairs({ true, false }) do
    turn(wide_screen)
    local where = wide_screen and " in landscape" or " in portrait"
    local account = form{ title = "WebDAV", buttons = { { "Cancel", "Info", "Add" } }, fields = { { "Server display name" },
        { "WebDAV address, for example https://example.com/dav" }, { "username" }, { "Password", password = true }, { "" } } }
    laidOut(account, "an account" .. where, wide_screen)
    local group, names = account.dialog_frame[1], {}
    for i, row in ipairs(group) do
        local text = row[1] and row[1].initTextBox and find(group[i - 1], kind(Lines))
        if text and text.text ~= "Show password" and not group[i - 1][1].initTextBox then names[#names + 1] = text.text end
    end
    eq(table.concat(names, "|"), "Server display name|WebDAV address|Username|Password", "each field has its name above it" .. where)
    eq(account.input_fields[1].hint, "", "a name stands there once")
    eq(account.input_fields[2].hint, "WebDAV address, for example https://example.com/dav", "an example stays in the field")
    check(not BB.isColor8(account.input_fields[1].box.bgcolor), "the field's ground is the window's color")
    account.input_fields[1]:setText("Shelf")
    check(not BB.isColor8(account.input_fields[1].box.bgcolor), "also after typing")
end
do
    turn(true)
    local one = form{ title = "New folder", buttons = { { "Cancel", "Create" } } }
    eq(one._fern_named, nil, "a single field keeps its hint")
end
-- Go to page in a book with hidden flows: long help, a field and six buttons.
do
    turn(true)
    local pages = form{ title = "Enter page number or percentage", buttons = { { "Pin current page", "Go to pinned page" },
        { "Skim", "Go to %" }, { "Cancel", "Go to page" } }, description = "x for an absolute page number\n[x] for a page "
        .. "number in the main (linear) flow\n[x]y for a page number in the non-linear fragment y" }
    laidOut(pages, "Go to page with hidden flows", true)
    eq(pages._fern_info.face.orig_size, Tones.face(34).orig_size, "the help keeps its size")
    local field, main, rest = pages._input_widget[1].dimen, button(pages, "Go to page").frame.dimen, {}
    check(main.y + main.h <= field.y, "Cancel and Go to page stand beside the title")
    for _, label in ipairs({ "Pin current page", "Go to pinned page", "Skim", "Go to %" }) do
        local at = button(pages, label).frame.dimen
        check(at.y >= field.y + field.h and at.y + at.h <= free(pages), label .. " stands between the field and the keyboard")
        rest[at.y] = true
    end
    check(next(rest) and not next(rest, next(rest)), "in one line")
end
-- What gives way when there is no room: never a button or a field.
for _, count in ipairs({ 8, 9, 14 }) do
    local spec = { title = "Edit the sizes", buttons = { { "Cancel", "Save" } }, fields = {} }
    for i = 1, count do spec.fields[i] = { "", text = "Size " .. i } end
    turn(true)
    local many = form(spec)
    laidOut(many, count .. " fields in landscape", true)
    eq(#many.input_fields, count, count .. " fields: all are there")
end

-- Another keyboard height or a turn lays the form out again: typed text and checked options stay.
turn(true)
local kept = form(long_forms["the OPDS catalog"])
kept.input_fields[1]:setText("Harbor Library")
kept.input_fields[4]:setText("invented")
local option = kept._added_widgets[1][1]
option:initCheckButton(true)
for _, orientation in ipairs({ "portrait", "landscape" }) do
    turn(orientation == "landscape")
    kept:onKeyboardHeightChanged()
    laidOut(kept, "the OPDS catalog laid out again in " .. orientation, orientation == "landscape")
    eq(kept.input_fields[1]:getText(), "Harbor Library", orientation .. ": the typed name is kept")
    eq(kept.input_fields[4]:getText(), "invented", orientation .. ": the typed password is kept")
    check(option.checked, orientation .. ": the option stays checked")
    eq(#kept._added_widgets, 2, orientation .. ": both options are there once")
end

-- A real keyboard leaves the screen free: a form looks in landscape as it does in portrait. The on-screen keyboard
-- can be asked for beside it. Either may be connected while a form is open.
local Device = require("device")
local hasKeyboard = Device.hasKeyboard
local function real(connected) Device.hasKeyboard = connected and function() return true end or hasKeyboard end
local function sizeOf(dialog, spec)
    local d = dialog.dialog_frame:getSize()
    return spec.width and "as wide as its caller asks, up to the screen" or d.w .. " × " .. d.h
end
for _, list_of_forms in ipairs({ short_forms, long_forms }) do
    for name, spec in pairs(list_of_forms) do
        real(true)
        turn(false)
        local upright = sizeOf(form(spec), spec)
        turn(true)
        local alone = form(spec)
        local where = "a real keyboard, " .. name
        eq(sizeOf(alone, spec), upright, where .. ": the form keeps its size")
        apart(alone, where)
        real(false)
        local open = form(spec)
        real(true)
        open:onKeyboardHeightChanged()
        eq(sizeOf(open, spec), upright, where .. ": connected later, the form takes that size")
        G_reader_settings:saveSetting("virtual_keyboard_enabled", true)
        laidOut(form(spec), name .. " with both keyboards", true)
        G_reader_settings:delSetting("virtual_keyboard_enabled")
        real(false)
    end
end

-- An error while the form is laid out leaves stock's one column, with every button. It can still be painted.
turn(true)
local opds = long_forms["the OPDS catalog"]
local initOption = CheckButton.initCheckButton
function CheckButton:initCheckButton(...)
    if self._fern_width then error("no room for the option") end
    return initOption(self, ...)
end
local broken = form(opds)
CheckButton.initCheckButton = initOption
check(pcall(painted, broken), "a form whose option fails is painted")
check(button(broken, "Cancel") and button(broken, "Save"), "with its buttons")
eq(#broken._added_widgets, 2, "and its options")

-- The typefaces of Item font: stock's list and its choice, in Fern's window.
do
    for i = 1, 40 do FontList.fontinfo[("/fonts/face%02d.ttf"):format(i)] = { { name = ("Face %02d"):format(i) } } end
    local FontChooser = require("ui/widget/fontchooser")
    for _, wide_screen in ipairs({ false, true }) do
        turn(wide_screen)
        local set
        local window = FontChooser:new{ title = "Item font", font_file = "/fonts/face03.ttf", callback = function(file) set = file end }
        window:paintTo(k.screen.bb, 0, 0)
        local where = wide_screen and "Item font, landscape: " or "Item font, portrait: "
        check(find(window, function(w) return w.text == "Item font" end), where .. "the title is shown")
        check(window.movable[1].radius ~= require("ui/size").radius.window, where .. "it has Fern's frame, not stock's")
        check(button(window, "Close"), where .. "Close is there")
        button(window, "Set font").callback()
        eq(set, "/fonts/face03.ttf", where .. "Set font returns the checked typeface")
    end
end

-- “Open … with:” makes its own window from the title and buttons of a form, and opens no keyboard.
local OpenWith = require("ui/widget/openwithdialog")
for _, wide_screen in ipairs({ false, true }) do
    for _, length in ipairs({ 6, 40, 90 }) do
        turn(wide_screen)
        local window = OpenWith:new{ title = "Open " .. ("Harbor lights "):rep(9):sub(1, length - 5) .. ".epub with:",
            buttons = { { { text = "Reset default", callback = noop } },
                { { text = "Cancel", id = "close", callback = noop }, { text = "Open", callback = noop } } },
            radio_buttons = { { { text = "Cool Reader Engine", checked = true, provider = {} } }, { { text = "MuPDF", provider = {} } } } }
        painted(window)
        local where = ("“Open … with:”, a name of %d characters, %s: "):format(length, wide_screen and "landscape" or "portrait")
        check(titleOf(window), where .. "the whole title is shown")
        check(button(window, "Cancel") and button(window, "Open") and button(window, "Reset default"), where .. "every button is there")
        local size = window.dialog_frame:getSize()
        check(size.w <= k.screen:getWidth() and size.h <= k.screen:getHeight(), where .. "it fits the screen")
    end
end

-- Open View file through the real News downloader and plugin loader. Only
-- the broken test file is read and repaired. No feed is downloaded.
do
    T.patch("2-fern-maintenance")
    function Input:isTextEditable() return true end
    function Input:getLineNums() return 1, 2 end
    for _, name in ipairs{ "document/documentregistry", "epubdownloadbackend", "readhistory", "feed_view",
        "persist", "lib.dateparser", "socket.http", "mime", "ltn12", "socket" } do T.module(name, {}) end
    T.module("ui/trapper", { info = noop, wrap = function(_, f) f() end,
        confirm = function(_, _, _, yes) eq(yes, "View file"); return true end })
    local loader = require("pluginloader")
    loader.enabled_plugins, loader.loaded_plugins = {}, {}
    local root = T.stock() .. "/plugins/newsdownloader.koplugin"
    loader:_load{{ path = root, name = "newsdownloader", main = root .. "/main.lua", meta = root .. "/_meta.lua" }}
    local ok, news = loader:createPluginInstance(assert(loader.enabled_plugins[1]), { ui = { menu = { registerToMainMenu = noop } } })
    assert(ok, news)
    eq(news.name, "newsdownloader")
    eq(type(news.onCloseDocument), "table")
    news.feed_config_path = T.folder() .. "/" .. ("long-name-"):rep(12) .. "feed_config.lua"
    for _, wide in ipairs{ false, true } do
        k.ui.reset()
        turn(wide)
        local broken = "return {\n"
        local file = assert(io.open(news.feed_config_path, "w"))
        assert(file:write(broken))
        file:close()
        news:viewFeedList()
        local stack = k.ui.windows()
        local editor = stack[#stack]
        local bar = editor.title_bar
        eq(bar.title_multilines, false, "the feed path uses the one-line Text editor header")
        eq(bar.title_top_padding, 8)
        check(editor._fern_editor and editor.button_table._fern_prepared, "the feed editor uses Fern buttons")
        fits(editor, "News downloader")
        check(editor.text_height > 0 and editor:getInputText() == broken)
        check(button(editor, "Find") and editor.button_table:getButtonById("go") and editor.button_table:getButtonById("close"))
        editor:setInputText("return {}", true)
        editor.button_table:getButtonById("reset").callback()
        eq(editor:getInputText(), broken)
        editor:setInputText("return {}", true)
        editor.button_table:getButtonById("save").callback()
        file = assert(io.open(news.feed_config_path))
        eq(file:read("*a"), "return {}")
        file:close()
        ui:close(editor)
    end
end

-- Use the actual field, search callbacks, results and option buttons.
T.patch("2-fern-dialogs-lists")
Lines.PTF_HEADER, Lines.PTF_BOLD_START, Lines.PTF_BOLD_END = "\u{FFF1}", "\u{FFF2}", "\u{FFF3}"
T.module("apps/filemanager/filemanager", {})
T.module("apps/reader/readerui", {})
local Search = require("apps/reader/modules/readersearch")
T.patch("2-fern-reading-lists")
local function topWindow() local stack = k.ui.windows(); return stack[#stack] end
for _, wide_screen in ipairs{false, true} do
    k.ui.reset()
    turn(wide_screen)
    local saved, qr
    local edit = Form:new{ title = "Draft.txt", input = "Some words", fullscreen = true,
        add_nav_bar = true, condensed = true, allow_newline = true, view_pos_callback = noop,
        title_bar_left_icon = "appbar.menu", title_bar_left_icon_tap_callback = noop,
        buttons = {{ {text = "QR", callback = function() qr = true end} }},
        save_callback = function(text) saved = text; return true end }
    check(edit._fern_editor and edit.button_table._fern_prepared)
    fits(edit, "Text editor")
    button(edit,"QR").callback()
    check(qr)
    edit:setInputText("A change", true)
    edit.button_table:getButtonById("save").callback()
    eq(saved, "A change")
    for id, method in pairs{top="scrollToTop", bottom="scrollToBottom", up="scrollUp", down="scrollDown"} do
        local called
        edit._input_widget[method] = function() called = true end
        edit.button_table:getButtonById(id).callback()
        check(called, id)
    end
    k.ui.reset()
    local doc = {getPageFromXPointer = function(_, p) return p end}
    local owner = { document = doc, rolling = {getLastProgress = function() return 12 end},
        getCurrentPage = function() return 12 end, menu = { registerToMainMenu = noop },
        annotation = {getPageRef = function(_, _, p) return tostring(p) end}, toc = {
            getFullTocTitleByPage = function() return {"Part One", "The pier"} end,
            getTocTitleOfCurrentPage = function() return "Harbor" end,
            getTocTitleByPage = function(_, p) return p <= 14 and "Harbor" or "Next" end,
        } }
    local s = setmetatable({ui=owner, start_page=2}, {__index=Search})
    s:init()
    local called
    function s:searchCallback(direction) called = direction or "all" end
    s:onShowFulltextSearchInput("harbor")
    local field = s.input_dialog
    fits(field, "Fulltext search")
    apart(field, "Fulltext search")
    local checks = field._added_widgets
    check(s.check_button_case._horizontalgroup[2] == s.check_button_case._checkmark)
    checks[3][1].callback()
    check(checks[3][1].checked and not checks[4][1].checked)
    checks[4][1].callback()
    check(not checks[3][1].checked and checks[4][1].checked and checks[4][1].hold_callback)
    checks[4][1].callback()
    eq(s.current_search_type, s.default_search_type)
    for name, dir in pairs{All="all", ["←"]=1, ["→"]=0} do
        button(field,name).callback()
        eq(called, dir)
    end
    called = nil
    field.enter_callback()
    eq(called, 0, "Enter searches forward")
    button(field,"Cancel").callback()
    check(not ui:isWidgetShown(field))
    s.findall_results, s.last_search_text, s.last_search_hash = {}, "harbor", "test"
    for i=1,23 do
        s.findall_results[i]={start=i,matched_text="harbor",matched_word_prefix="",matched_word_suffix=""}
    end
    s:onShowFindAllResults(true)
    local menu = s.result_menu
    check(menu.fern_list.page and menu.is_borderless)
    eq(menu:getFirstVisibleItemIndex(),11)
    menu:onMenuHold(s.findall_results[12])
    eq(topWindow().spec.title, "Page: 12")
    topWindow():onBack()
    owner.toc.getFullTocTitleByPage = function() return {} end
    menu:onMenuHold(s.findall_results[12])
    eq(topWindow().spec.title, "Page: 12", "a book without chapters")
    topWindow():onBack()
    local original = require("ui/widget/buttondialog").new
    local function choose(i)
        menu:onLeftButtonTap()
        local sheet = topWindow()
        eq(require("ui/widget/buttondialog").new, original)
        eq(sheet.spec.place, "bottom")
        sheet:activate("option"..i)
        check(not ui:isWidgetShown(sheet))
    end
    menu:onLeftButtonTap()
    topWindow():onBack()
    check(ui:isWidgetShown(menu) and #menu.item_table == 23, "Back keeps the full list")
    choose(2)
    eq(#menu.item_table,14)
    choose(1)
    eq(#menu.item_table,23)
    choose(3)
    eq(menu:getFirstVisibleItemIndex(),11)
    function s:gotoResultsItem(index) called=index end
    menu:onMenuChoice(menu.item_table[12])
    eq(called,12)
    function s:onGoToStartPage() called="back" end
    choose(4)
    eq(called,"back")
    check(not ui:isWidgetShown(menu))
    local rows = {{text="DPI = 300",bold=true,callback=function() called="edit" end}}
    local defaults = require("ui/widget/menu"):new{title="Defaults", item_table=rows, show_parent={menu_entries=rows}}
    check(defaults.fern_list.page and defaults.is_borderless and defaults.item_table[1].bold)
    defaults:onMenuChoice(rows[1])
    eq(called,"edit")
end
T.finish()
