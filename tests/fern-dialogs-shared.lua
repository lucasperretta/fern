-- run-host: {patches} {stock}
-- Host test for the shared dialog and list restyle:
-- patches/2-fern-dialogs-quiet.lua, 2-fern-dialogs-shared.lua and
-- 2-fern-dialogs-lists.lua, loaded over minimal stand-ins for the stock
-- widgets. Checks: drafts only by the caller's draft_key (never shared
-- between two notes), MultiInputDialog drafts without passwords, muted toasts
-- and their exceptions, page keys kept on re-init and only when dismissable,
-- the popup frame and shadow, the plugin's own chrome skipped, the confirm
-- text re-wrapped where the mark was, the choice-dialog header and its ×
-- (none beside the caller's Cancel or Close, a 9 mm zone), the title bar on
-- the book-information cover only, a closing page press that doesn't turn
-- the page, the step box corner, drafts that keep a caller's addition, and
-- the list rows' detail, check, tones and rules with a per-caller detail.
local patches = assert(arg[1], "pass the patches directory")
local stock = assert(arg[2], "pass the stock KOReader directory")
local failures, checks = 0, 0
local function check(cond, msg)
    checks = checks + 1
    if not cond then failures = failures + 1; print("FAIL " .. msg) end
end
local function eq(a, b, msg) check(a == b, ("%s: expected %s, got %s"):format(msg, tostring(b), tostring(a))) end

-- ── Stand-ins ───────────────────────────────────────────────────────────
local function color(v) return { a = v } end
package.loaded["ffi/blitbuffer"] = {
    COLOR_WHITE = color(0xFF), COLOR_BLACK = color(0), COLOR_GRAY = color(0xAA),
    COLOR_DARK_GRAY = color(0x88), COLOR_LIGHT_GRAY = color(0xCC), Color8 = color,
}
package.loaded.logger = { warn = function() end }
package.loaded.gettext = setmetatable({}, { __call = function(_, t) return t end })
local settings = {}
G_reader_settings = { hasNot = function(_, k) return settings[k] == nil end }
DGENERIC_ICON_SIZE = 40
local has_keys = true
package.loaded.device = {
    screen = { getWidth = function() return 1264 end, getHeight = function() return 1680 end,
        scaleBySize = function(_, n) return n end, getDPI = function() return 300 end },
    hasKeys = function() return has_keys end,
    input = { group = { Back = { "Back" }, PgFwd = { "RPgFwd" }, PgBack = { "RPgBack" } } },
}
package.loaded["ui/geometry"] = { new = function(_, o)
    o.contains = function(g, p) return p.x >= g.x and p.x < g.x + g.w and p.y >= g.y and p.y < g.y + g.h end
    return o
end }
package.loaded["ui/size"] = { radius = { window = 7 } }

local function class(parent)
    local c = {}
    c.__index = c
    c.extend = function(cls, o) o = o or {}; o.__index = o; return setmetatable(o, cls) end
    c.new = function(cls, o) o = setmetatable(o or {}, cls); if o.init then o:init() end; return o end
    if parent then setmetatable(c, parent) end
    return c
end
local WidgetContainer = class()
package.loaded["ui/widget/container/widgetcontainer"] = WidgetContainer
local function leaf(w, h)
    return { getSize = function() return { w = w, h = h } end, paintTo = function() end }
end
package.loaded["ui/bidi"] = { mirroredUILayout = function() return false end }
local VerticalGroup = dofile(stock .. "/frontend/ui/widget/verticalgroup.lua")

-- The popup module the restyle reads its frame from.
package.loaded.kobo_popup = {
    frameStyle = function() return { border = 6, radius = 24, offset = 5, edge = color(0), color = color(0xCC),
        fill = color(0xFF) } end,
    tokenGray = function(name, fallback)
        return ({ muted = color(0x55), head_line = color(0x99), step = color(0xEE), step_line = color(0x66),
            ink = color(0) })[name] or fallback
    end,
    paintShadow = function() end,
}

-- A window frame as stock builds it (radius = Size.radius.window).
local function frame(content)
    return { radius = 7, bordersize = 2, padding_bottom = 0, content or leaf(100, 50),
        getSize = function() return { w = 112, h = 62 } end, paintTo = function() end }
end

-- Notification
local Notification = class()
Notification.SOURCE_ALWAYS_SHOW = 1; Notification.SOURCE_NONE = 0; Notification.SOURCE_DEFAULT = 2
Notification.SOURCE_DISPATCHER = 0x0020
local toasts = {}
function Notification:notify(text) toasts[#toasts + 1] = text; return true end
function Notification:init() self.frame = frame(); self[1] = { { height = 5, width = 1264 }, self.frame } end
package.loaded["ui/widget/notification"] = Notification

-- InputDialog / MultiInputDialog
local InputDialog = class()
function InputDialog:init()
    self.inits = (self.inits or 0) + 1
    self.text_now = self.input
    local dialog = self
    local close = { id = "close", callback = function() dialog.cancelled = true end }
    self.button_table = { getButtonById = function(_, id) return id == "close" and close or nil end }
    self.key_events = {}
    self[1] = { frame() }
    if self.with_keyboard then
        self.screen_width, self.screen_height = 1264, 1680
        self._input_widget = { keyboard = {}, getKeyboardDimen = function() return { w = 1264, h = 500 } end }
        self.vgroup = VerticalGroup:new{ leaf(100, 50), leaf(100, 50) }
        self.dialog_frame = self[1][1]
        self.dialog_frame.getSize = function() return self.vgroup:getSize() end
        self[1].dimen = { h = 1680 }
    end
end
function InputDialog:reinit() self:init() end
function InputDialog:addWidget(widget) table.insert(self.vgroup, #self.vgroup, widget) end
function InputDialog:getInputText() return self.text_now end
function InputDialog:onCloseWidget() end
package.loaded["ui/widget/inputdialog"] = InputDialog
local MultiInputDialog = class(InputDialog)
function MultiInputDialog:init()
    InputDialog.init(self)
    self.texts = {}
    for i, f in ipairs(self.fields) do self.texts[i] = f.text or "" end
end
function MultiInputDialog:getFields() return self.texts end
package.loaded["ui/widget/multiinputdialog"] = MultiInputDialog

-- Confirmations: [icon, span, text group] in a frame.
local function textbox(text, width)
    return { text = text, width = width, _evalCharWidthList = function() end,
        init = function(self) self.inited = (self.inited or 0) + 1 end, free = function() end,
        getSize = function(self) return { w = self.width, h = 20 } end }
end
local ConfirmBox = class()
function ConfirmBox:init()
    self.icon = self.icon or "notice-question"
    if self.dismissable == nil then self.dismissable = true end
    self.key_events = { Close = { { "Back" } } }
    self.text_widget_width = 300
    self.text = textbox(self.text_value or self.text or "Delete?", 300)
    local icon = { icon = self.icon, getSize = function() return { w = 60, h = 60 } end }
    local content = { icon, { width = 10 }, { self.text }, resetLayout = function(g) g.reset = true end }
    self.content = content
    self.frame = frame(content)
    self.movable = { self.frame }
    self[1] = { self.movable }
end
package.loaded["ui/widget/confirmbox"] = ConfirmBox
package.loaded["ui/widget/multiconfirmbox"] = class(ConfirmBox)
local InfoMessage = class()
function InfoMessage:init()
    self.row = { {}, { width = 0 }, textbox(self.text, 900), resetLayout = function() end }
    self[1] = { frame(self.row) }
end
function InfoMessage:onTapClose() self.closed = true end
package.loaded["ui/widget/infomessage"] = InfoMessage
local Button = class()
function Button:getSize() return { w = 220, h = 110 } end
package.loaded["ui/widget/button"] = Button

-- A title box that wraps at 10 px per character (one more line per width).
local function titlebox(text, width)
    local box = { text = text, width = width, face = { name = "info" }, alignment = "center",
        _evalCharWidthList = function() end, free = function() end }
    function box:init() local n = math.max(1, math.ceil(#self.text * 10 / self.width))
        self.vertical_string_list = {}; for i = 1, n do self.vertical_string_list[i] = i end end
    function box:getSize() return { w = self.width, h = 20 * #self.vertical_string_list } end
    box:init()
    return box
end
package.loaded["ui/font"] = { getFace = function(_, name) return { name = name } end }
local InputContainer = class(WidgetContainer)
package.loaded["ui/widget/container/inputcontainer"] = InputContainer
package.loaded["ui/gesturerange"] = { new = function(_, o) return o end }
package.loaded["ui/widget/horizontalspan"] = class()
package.loaded["ui/widget/iconwidget"] = { new = function(_, o) o.getSize = function() return { w = o.width, h = o.height } end; return o end }

local ButtonDialog = class()
function ButtonDialog:init()
    if self.dismissable == nil then self.dismissable = true end
    self.key_events = { Close = { { "Back" } } }
    if self.title then
        self.title_group = { { titlebox(self.title, self.title_width or 400), resetLayout = function() end },
            dimen = { x = 100, y = 200, w = 500, h = 60 } }
    end
    self.frame = frame({ leaf(10, 10), { background = color(0xAA), dimen = {} }, leaf(10, 10) })
    self.movable = { self.frame }
    self[1] = { self.movable }
end
function ButtonDialog:onClose() self.closed = true end
package.loaded["ui/widget/buttondialog"] = ButtonDialog
for _, path in ipairs({ "spinwidget", "doublespinwidget", "datetimewidget", "textviewer", "frontlightwidget",
    "qrmessage" }) do
    local c = class()
    function c:init() self.frame = frame(); self[1] = { self.frame } end
    package.loaded["ui/widget/" .. path] = c
end

-- Menu with a local MenuItem, reached through updateItems' upvalue.
local TextWidget = class()
package.loaded["ui/widget/textwidget"] = TextWidget
local HorizontalGroup = class()
package.loaded["ui/widget/horizontalgroup"] = HorizontalGroup
local MenuItem = class()
local INFO = { name = "info" }
function MenuItem:init()
    self.info_face = INFO
    local detail = TextWidget:new{ text = self.mandatory or "", face = INFO, bold = self.bold,
        getWidth = function() return 10 end, free = function() end }
    self.detail_widget = detail
    self._underline_container = { color = self.line_color, { leaf(1, 1), { detail } } }
end
local Menu = class()
function Menu:init() self.item_table = self.item_table or {} end
function Menu:updateItems()
    self.items = {}
    for _, item in ipairs(self.item_table) do
        self.items[#self.items + 1] = MenuItem:new{ entry = item, menu = self, mandatory = item.mandatory,
            mandatory_dim = item.mandatory_dim or item.dim, mandatory_dim_func = item.mandatory_dim_func,
            bold = self.item_table.current ~= nil and self.item_table[self.item_table.current] == item }
    end
end
package.loaded["ui/widget/menu"] = Menu
local FileChooser = class(Menu)
package.loaded["ui/widget/filechooser"] = FileChooser

-- UIManager: a window stack; a page press closes the top window when it
-- says so (a dialog), else it turns the page.
local turns = 0
local UIManager = { _window_stack = {} }
function UIManager:isWidgetShown(w)
    for _, win in ipairs(self._window_stack) do if win.widget == w then return true end end
    return false
end
function UIManager:handleInputEvent(event)
    local top = self._window_stack[#self._window_stack]
    if event.handler == "onKeyPress" or event.handler == "onKeyRepeat" then
        if top and top.widget.page_closes then table.remove(self._window_stack) else turns = turns + 1 end
    end
end
package.loaded["ui/uimanager"] = UIManager
-- Book information's cover, and another image view without a title bar.
local ImageViewer = class()
function ImageViewer:init() self.built_with_title_bar = self.with_title_bar end
package.loaded["ui/widget/imageviewer"] = ImageViewer
local BookInfo = {}
function BookInfo:onShowBookCover() self.viewer = ImageViewer:new{ with_title_bar = false, fullscreen = true } end
package.loaded["apps/filemanager/filemanagerbookinfo"] = BookInfo

-- ── Load the patches ────────────────────────────────────────────────────
dofile(patches .. "/2-fern-dialogs-lists.lua")
dofile(patches .. "/2-fern-dialogs-quiet.lua")
dofile(patches .. "/2-fern-dialogs-shared.lua")
local Quiet = package.loaded.fern_dialogs_quiet
local Lists = package.loaded.fern_lists

-- ── Drafts ──────────────────────────────────────────────────────────────
local function cancel(d) d.button_table:getButtonById("close").callback() end
-- Two new notes on two highlights: same title, same empty start.
local a = InputDialog:new{ title = "Edit note", input = "", draft_key = "note\0book\0p1" }
a.text_now = "half a thought"
cancel(a)
local b = InputDialog:new{ title = "Edit note", input = "", draft_key = "note\0book\0p9" }
eq(b.input, "", "a draft never reappears on another note")
local a2 = InputDialog:new{ title = "Edit note", input = "", draft_key = "note\0book\0p1" }
eq(a2.input, "half a thought", "the same note opens with its draft")
a2:onCloseWidget() -- saved
local a3 = InputDialog:new{ title = "Edit note", input = "", draft_key = "note\0book\0p1" }
eq(a3.input, "", "saving clears the draft")
-- No key: nothing kept, whatever the title.
local n = InputDialog:new{ title = "Rename", input = "a.epub" }
n.text_now = "b.epub"; cancel(n)
eq(InputDialog:new{ title = "Rename", input = "a.epub" }.input, "a.epub", "no key, no draft")
eq(next(Quiet.drafts), nil, "nothing stored without a key")
-- Password: never kept.
local p = InputDialog:new{ title = "Password", input = "", text_type = "password", draft_key = "wifi" }
p.text_now = "secret"; cancel(p)
eq(Quiet.drafts.wifi, nil, "no password draft")
-- Re-layout runs init again: the draft is looked up once.
local r = InputDialog:new{ title = "Note", input = "", draft_key = "k" }
r.text_now = "typed"; cancel(r)
local r2 = InputDialog:new{ title = "Note", input = "", draft_key = "k" }
r2.input = "edited since"; r2:init()
eq(r2.input, "edited since", "re-init keeps what is in the field")
-- Unchanged text keeps no draft.
local u = InputDialog:new{ input = "same", draft_key = "u" }
cancel(u)
eq(Quiet.drafts.u, nil, "unchanged text, no draft")
-- Several fields: kept without the password one.
local fields = { { text = "host" }, { text = "", text_type = "password" } }
local m = MultiInputDialog:new{ fields = fields, draft_key = "server" }
m.texts = { "new host", "pw" }
cancel(m)
check(type(Quiet.drafts.server) == "table", "multi-field draft kept")
eq(Quiet.drafts.server and Quiet.drafts.server[2], nil, "no password in a multi-field draft")
local m2 = MultiInputDialog:new{ fields = fields, draft_key = "server" }
eq(m2.fields[1].text, "new host", "multi-field draft restored")
eq(fields[1].text, "host", "the caller's field table stays as given")

-- A field stock creates inside a function takes the caller's key.
local made
Quiet.withDraftKey("rename\0/Books/a.epub", function()
    made = InputDialog:new{ title = "Rename", input = "a.epub" }
end)
made.text_now = "a (draft).epub"; cancel(made)
eq(Quiet.drafts["rename\0/Books/a.epub"] and Quiet.drafts["rename\0/Books/a.epub"].text, "a (draft).epub",
    "withDraftKey keys a stock-made field")
eq(InputDialog:new{ title = "Rename", input = "a.epub" }.input, "a.epub", "outside the call, no key")

-- A caller that adds to the note (a translation saved to it) keeps both.
local t1 = InputDialog:new{ input = "Old note", draft_key = "tr" }
t1.text_now = "Old note, typed more"; cancel(t1)
local t2 = InputDialog:new{ input = "Old note\n\nshore: la orilla", draft_key = "tr" }
eq(t2.input, "Old note, typed more\n\nshore: la orilla", "the draft and the caller's addition both kept")
local t3 = InputDialog:new{ input = "Something else", draft_key = "tr" }
eq(t3.input, "Something else", "a different starting text wins over an old draft")
eq(Quiet.restore({ text = "d", from = "x" }, "x"), "d", "same start: the draft")

-- ── Toasts ──────────────────────────────────────────────────────────────
toasts = {}
eq(Notification:notify("Font size set to: 22."), false, "setting toast muted by default")
Notification:notify("Disabled touch input")
Notification:notify("Statistics disabled")
Notification:notify("Annotations exported", Notification.SOURCE_ALWAYS_SHOW)
eq(#toasts, 3, "toasts with no visible result still show")
Notification:notify("RTL page turning.")
Notification:notify("LTR page turning.")
eq(toasts[4], "RTL page turning.", "page turn gesture confirms right-to-left")
eq(toasts[5], "LTR page turning.", "page turn gesture confirms left-to-right")
Notification:notify("Page pinned", Notification.SOURCE_DISPATCHER)
eq(toasts[6], "Page pinned", "pin gesture confirms the page was saved")
settings.notification_sources_to_show_mask = 7
Notification:notify("Font size set to: 22.")
eq(toasts[#toasts], "Font size set to: 22.", "a chosen level applies")
settings.notification_sources_to_show_mask = nil
eq(Notification.SOURCE_DEFAULT, Notification.SOURCE_NONE, "settings page shows the real default")

-- ── Frames, marks, page keys ────────────────────────────────────────────
local c = ConfirmBox:new{}
eq(c.frame.radius, 24, "confirm takes the popup radius")
eq(c.frame.bordersize, 6, "confirm takes the popup outline")
check(c.movable[1] ~= c.frame and c.movable[1]._fern_shadow, "the shadow is reserved in the movable")
eq(c.movable[1]:getSize().h, 62 + 5, "the movable's region covers the shadow")
eq(#c.content, 1, "the question mark and its gap are gone")
eq(c.text.width, 300 + 60 + 10, "the text takes the mark's width")
eq(c.text_widget_width, 370, "added widgets get the new width")
eq(#c.key_events.Close, 3, "page keys close a dismissable confirm")
c.key_events = { Close = { { "Back" } } } -- a re-init builds a new binding
package.loaded.fern_dialogs_shared.pageKeys(c)
eq(#c.key_events.Close, 3, "page keys come back after a re-init")
package.loaded.fern_dialogs_shared.pageKeys(c)
eq(#c.key_events.Close, 3, "page keys are added once")
local MultiConfirm = require("ui/widget/multiconfirmbox")
local prompt_status = "Wi-Fi is enabled, but you're currently not connected to a network.\nConnection in progress."
local prompt_question = "\nHow would you like to proceed?"
local off, connect = function() end, function() end
local wifi = MultiConfirm:new{ text = prompt_status .. prompt_question,
    choice1_text = "Turn Wi-Fi off", choice1_callback = off,
    choice2_text = "Connect", choice2_callback = connect, choice2_enabled = false }
eq(wifi.text.text, prompt_status, "Wi-Fi keeps the status and drops the redundant question")
eq(wifi.choice1_text, "Turn off", "the Wi-Fi off button has a shorter label")
eq(wifi.choice1_callback, off, "the Wi-Fi off callback is native")
eq(wifi.choice2_callback, connect, "the Wi-Fi connect callback is native")
eq(wifi.choice2_enabled, false, "the native Connect disabled state is preserved")
local other = MultiConfirm:new{ text = "Choose an action." .. prompt_question,
    choice1_text = "Keep", choice2_text = "Replace" }
eq(other.text.text, "Choose an action." .. prompt_question, "other choices keep their prompt")

local nd = ConfirmBox:new{ dismissable = false }
eq(#nd.key_events.Close, 1, "a confirm that needs a choice keeps it")
local own = ConfirmBox:new{ _plugin_chrome = true }
eq(own.frame.radius, 7, "the plugin's own chrome stays stock")
local bd = ButtonDialog:new{}
eq(bd.frame.radius, 24, "choice dialog framed")
local toast = Notification:new{}
eq(toast.frame.radius, 24, "toast framed")
check(toast[1][2]._fern_shadow, "toast shadow reserved")
-- Kept toasts sit in the Undo's place, stacked, and above a shown Undo.
do
    local saved = package.loaded.kobo_undo
    local bar
    package.loaded.kobo_undo = { place = function(w, h) return 0, 1500 - h end, current = function() return bar end }
    local t1 = Notification:new{ _shown_idx = 1 }
    eq(t1[1][1].height, 1500 - 67, "a toast sits in the Undo's place")
    local stack = UIManager._window_stack
    UIManager._window_stack = { { widget = t1 } }
    local t2 = Notification:new{ _shown_idx = 2 }
    eq(t2[1][1].height, t1[1][1].height - 67 - 12, "a second toast stacks above the first")
    -- The first box uses more height than the next one, as with large type.
    t1._fern_toast_y = 1280
    local short = Notification:new{}
    eq(short[1][1].height + 67 + 12, 1280, "toast placement uses the occupied bounds")
    UIManager._window_stack = stack
    bar = { dimen = { y = 1300, h = 100 } }
    local t3 = Notification:new{ _shown_idx = 1 }
    check(t3[1][1].height + 67 <= 1300, "a toast shown with an Undo sits above it")
    package.loaded.kobo_undo = saved
end
-- The frame's own dimen grows by the shadow (pickers and input refresh it).
local input = InputDialog:new{}
local f = input[1][1][1]
f.dimen = { x = 0, y = 0, w = 112, h = 62 }
f:paintTo({}, 0, 0)
eq(f.dimen.h, 67, "a frame's refresh region covers its shadow")

-- Stock adds search options after Fern's keyboard height check measures the group.
local search = InputDialog:new{ with_keyboard = true }
eq(search.vgroup:getSize().h, 100, "the keyboard fit check measures the original dialog")
search:addWidget(leaf(100, 30))
search:addWidget(leaf(100, 20))
eq(search.vgroup:getSize().h, 150, "the measured frame includes the added option rows")
check(pcall(search.vgroup.paintTo, search.vgroup, {}, 0, 0), "the first paint has offsets for every row")

-- ── Choice dialog header and × ─────────────────────────────────────────
local M = package.loaded.fern_dialogs_shared
local function titled(buttons, extra)
    local o = { title = "Sort by", buttons = buttons }
    for k, v in pairs(extra or {}) do o[k] = v end
    return ButtonDialog:new(o)
end
local plain_rows = { { { text = "Title" }, { text = "Author" } } }
local x = titled(plain_rows)
local head = x.title_group[1][1]
check(head[1] and head[1].text == "Sort by" and head[3] and head[3].ges_events, "a × when there is no Cancel")
eq(head[1].alignment, "left", "the header is left-aligned")
eq(head[1].face.name, "x_smalltfont", "a one-line title takes the title bars' bold face")
check(M.hasOwnExit({ buttons = { { { text = "Delete" }, { text = "Cancel" } } } }), "Cancel is an own exit")
check(M.hasOwnExit({ buttons = { { { text = "OK", id = "close" } } } }), "the close id is an own exit")
check(not M.hasOwnExit({ buttons = plain_rows }), "no own exit")
local with_cancel = titled({ { { text = "Delete" }, { text = "Cancel" } } })
check(with_cancel.title_group[1][1].text == "Sort by", "no × beside the caller's Cancel")
local with_close = titled({ { { text = "Close", callback = function() end } } })
check(with_close.title_group[1][1].text == "Sort by", "no × beside the caller's Close")
local fixed = titled(plain_rows, { dismissable = false })
check(fixed.title_group[1][1].text == "Sort by", "no × on a dialog that needs a choice")
local long = titled(plain_rows, { title = ("A long message title "):rep(4) })
local long_text = long.title_group[1][1].text and long.title_group[1][1] or long.title_group[1][1][1]
eq(long_text.face.name, "info", "a longer title keeps the info face")
eq(long_text.alignment, "left", "a longer title is left-aligned too")
-- F1: a long title keeps the × (it wraps beside it), at the top.
local long_group = long.title_group[1][1]
check(long_group[3] and long_group[3].ges_events, "a long title keeps the ×")
eq(long_group.align, "top", "the × sits beside the long title's first line")
-- F1: a disabled Close or Cancel is no way out, so the × stays.
check(not M.hasOwnExit({ buttons = { { { text = "Close", enabled = false } } } }), "a disabled Close is no exit")
check(not M.hasOwnExit({ buttons = { { { text = "Cancel", enabled_func = function() return false end } } } }),
    "a Cancel disabled by its enabled_func is no exit")
check(M.hasOwnExit({ buttons = { { { text = "Cancel", enabled_func = function() return true end } } } }),
    "an enabled Cancel is an exit")
local disabled = titled({ { { text = "Close", enabled = false } } })
check(disabled.title_group[1][1][3] ~= nil, "a × beside a disabled Close")
-- The × zone: at least 9 mm (300 dpi: 107 px) square, never below the title.
local button = head[3]
button.dimen = { x = 560, y = 210, w = 40, h = 40 }
local zone = button.ges_events.TapFernClose[1].range()
check(zone.w >= 107, "the × zone is at least 9 mm wide (" .. zone.w .. ")")
check(zone.y + zone.h <= 260, "the × zone stops at the title block's bottom")
check(zone.h >= 40, "the × zone covers the glyph")
button:onTapFernClose()
check(x.closed, "the × closes the dialog as a tap outside does")

-- With the consistency area's close button and header published, they are used.
local shared_popup = package.loaded.kobo_popup
shared_popup.closeMetrics = function() return { hit_w = 107, hit_h = 107 } end
shared_popup.closeButton = function(spec) return { shared = true, spec = spec,
    getSize = function() return { w = 107, h = 107 } end } end
shared_popup.headerMetrics = function() return { size = 60 } end
local y = titled(plain_rows)
local yh = y.title_group[1][1]
check(yh[3] and yh[3].shared and yh[3].spec.height == 20, "the shared close button, at the title's height")
eq(yh[1].face.name, "tfont", "the popup family's header face")
yh[3].spec.callback()
check(y.closed, "the shared × closes the dialog")
shared_popup.closeMetrics, shared_popup.closeButton, shared_popup.headerMetrics = nil, nil, nil

-- ── A message that waits for a tap has one × ────────────────────────────
do
    local text = textbox("Couldn’t start local SSH.", 600)
    local group = { {}, { width = 0 }, text, resetLayout = function(g) g.reset = true end }
    local msg = { text = text.text, onTapClose = function(self) self.closed = true end }
    msg[1] = { frame(group) }
    M.closeInfo(msg)
    local mark = group[#group]
    check(mark and mark.ges_events, "an error message gets the ×")
    check(text.width < 600 and text.inited, "its text re-wraps beside the ×")
    eq(group.align, "top", "the × sits beside the first line")
    mark:onTapFernClose()
    check(msg.closed, "the × closes the message as a tap does")
    local n = #group
    M.closeInfo(msg)
    eq(#group, n, "the × is added once")
    local timed = { timeout = 4 }
    local tgroup = { textbox("SSH is on.", 600) }
    timed[1] = { frame(tgroup) }
    M.closeInfo(timed)
    eq(#tgroup, 1, "a message that closes itself gets no ×")
    timed.timeout = nil
    timed.text = "Connecting…"
    M.closeInfo(timed)
    eq(#tgroup, 1, "a progress message does not promise a cancel")
    check(M.POPUP_BUTTONS, "the approved paired buttons are enabled")
end

-- Dismissing a running scan is different from closing a finished notice.
do
    local Frame = class()
    function Frame:getSize() return { w = self[1].width + (self.padding + self.bordersize) * 2 } end
    package.loaded["ui/widget/container/framecontainer"] = Frame
    local palette = { tint = {}, accent = {} }
    package.loaded.kobo_theme = {
        resolved = function() return palette end, color = function(c) return c end,
    }
    local cancelled = 0
    local function scan()
        return InfoMessage:new{
            text = "Scanning for networks…", fern_wifi_scan = true, fern_close = true,
            fern_cancel = function() cancelled = cancelled + 1 end,
        }
    end
    local msg = scan()
    local button = msg.row[#msg.row]
    eq(button.text, "×  Cancel", "a scan has a labeled Cancel action with an ×")
    local icon = msg.row[1]
    check(icon[1].file:match("kobo%-popup%-icons/wifi%.svg$") and icon[1].alpha,
        "use the standard black Wi-Fi symbol on a transparent background")
    check(icon.background == palette.tint and icon.color == palette.accent and icon.radius > 0,
        "rounded box uses the active tint and outline")
    local bluetooth = M.radioIcon("bluetooth")
    check(bluetooth[1].file:match("kobo%-popup%-icons/bluetooth%.svg$") and bluetooth.background == icon.background,
        "Bluetooth uses its own black symbol on the same tint")
    palette.tint = {}
    check(scan().row[1].background == palette.tint, "a new scan reflects a theme change")
    check(msg.row.align == "center" and msg.row[3].width > 400, "room for the message beside both controls")
    button.callback()
    eq(cancelled, 1, "the button cancels its own scan")
    scan():onTapClose()
    scan():onAnyKeyPressed()
    eq(cancelled, 3, "tapping outside and pressing a page button also cancel")
    local other = InfoMessage:new{ text = "Searching…" }
    other:onTapClose()
    check(other.closed and #other.row == 3, "other progress notices keep their behavior")
    package.loaded.kobo_theme = nil
    package.loaded["ui/widget/container/framecontainer"] = nil
end

-- ── The book-information cover only ─────────────────────────────────────
BookInfo:onShowBookCover()
eq(BookInfo.viewer.built_with_title_bar, true, "the book-information cover gets the title bar and ×")
local picture = ImageViewer:new{ with_title_bar = false }
eq(picture.built_with_title_bar, false, "other image views stay full-bleed")

-- ── A page press that closes a window does only that ────────────────────
local function key(name, handler) return { handler = handler, args = { { key = name } } } end
UIManager._window_stack = { { widget = { name = "reader" } }, { widget = { page_closes = true } } }
turns = 0
UIManager:handleInputEvent(key("RPgFwd", "onKeyPress"))
eq(#UIManager._window_stack, 1, "the press closed the dialog")
UIManager:handleInputEvent(key("RPgFwd", "onKeyRepeat"))
UIManager:handleInputEvent(key("RPgFwd", "onKeyRepeat"))
eq(turns, 0, "holding on doesn't turn the page under it")
UIManager:handleInputEvent(key("RPgFwd", "onKeyRelease"))
UIManager:handleInputEvent(key("RPgFwd", "onKeyPress"))
eq(turns, 1, "the next press turns the page")
UIManager:handleInputEvent(key("RPgFwd", "onKeyRepeat"))
eq(turns, 2, "repeats over the page still turn it")

-- ── Step boxes ──────────────────────────────────────────────────────────
local painted = {}
local bb = { paintRoundedRect = function(_, x, y, w, h, c, r) painted[#painted + 1] = { w = w, h = h, r = r } end }
local small = { frame = { margin = 0, bordersize = 1, radius = 15, background = color(0xFF),
    getSize = function() return { w = 20, h = 20 } end, paintTo = function() end } }
M.stepBox(small)
small.frame:paintTo(bb, 0, 0)
check(painted[1] and painted[1].r <= 9, "a small step box never asks for more than half its size as corner")
eq(small.frame.color.a, 0x66, "the step box takes the step line")

-- ── Lists ───────────────────────────────────────────────────────────────
local items = { { text = "One", mandatory = "12" }, { text = "Two", mandatory = "40" } }
items.current = 2
local toc = Menu:new{ item_table = items }
toc:updateItems()
local row1, row2 = toc.items[1], toc.items[2]
eq(row1._underline_container.color.a, 0xAA, "row rules in the popups' row gray")
eq(row1.detail_widget.fgcolor.a, 0x55, "detail in the muted gray")
eq(row2.bold, false, "the current row is not bold")
local group = row2._underline_container[1][2][1]
check(group and #group == 2 and group[2].text == "\u{2713}", "the current row ends with the check")
eq(group and group[2].fgcolor.a, 0, "the check is ink")
-- A caller's detail and current.
local chapters = { { text = "Ch 1", start = 0 }, { text = "Ch 2", start = 754 } }
local list = Menu:new{ item_table = chapters, fern_list = {
    detail = function(item) return ("%d:%02d"):format(math.floor(item.start / 60), item.start % 60) end,
    current = function(item) return item.start == 0 end } }
list:updateItems()
eq(list.items[2].detail_widget.text, "12:34", "the caller's detail fills the right column")
local g1 = list.items[1]._underline_container[1][2][1]; check(g1[2] and g1[2].text == "\u{2713}", "the caller's current row")
-- during(): a Menu stock builds inside the call.
local built
Lists.during({ detail = function() return false end }, function()
    built = Menu:new{ item_table = { { text = "x", mandatory = "9" } } }
    built:updateItems()
end)
eq(built.items[1].mandatory, nil, "false clears the right column")
-- Details in the UI sans; a list that dims some details keeps two tones.
eq(row1.infont, "smallinfofont", "the detail in the UI sans, not monospace")
local marks = { { text = "a", mandatory = "p. 3" }, { text = "b", mandatory = "p. 90", mandatory_dim = true } }
local bm = Menu:new{ item_table = marks }
bm:updateItems()
eq(bm.items[1].detail_widget.fgcolor.a, 0, "before the current page: ink")
eq(bm.items[2].detail_widget.fgcolor.a, 0x55, "after the current page: muted")
-- Opt-outs: the file browser, and fern_list = false.
local fc = FileChooser:new{ item_table = { { text = "a.epub", mandatory = "1 MB" } } }
fc:updateItems()
eq(fc.items[1].detail_widget.fgcolor, nil, "the file browser's rows are left alone")
local plain = Menu:new{ item_table = { { text = "x", mandatory = "1" } }, fern_list = false }
plain:updateItems()
eq(plain.items[1].detail_widget.fgcolor, nil, "fern_list = false keeps the stock look")

print(("%d checks, %d failed"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
