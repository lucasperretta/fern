-- run-host: {patches}
-- LuaJIT <test> <patches directory>
-- One chrome for every Fern window (KoboPopup.lua "One chrome" and
-- 2-fern-consistency-chrome.lua), over stand-ins for the stock widgets:
--   * the glyph names fern.close, fern.prev, fern.next and fern.menu resolve to Fern's
--     files (which exist) and leave stock names alone;
--   * the close metrics: the sheets' 19-unit glyph, a target of at least
--     9 mm, the glyph centered half the target from the inner edge;
--   * closeButton draws at those metrics, with no press flash;
--   * a stock title bar with a × takes the header (left title in the bold
--     UI sans unless the caller chose a face, the × at the shared size and
--     place, the Fern glyph, the header rule's gray); a dialog's title bar
--     without × takes the same face and padding; a left ☰ mirrors the ×
--     (size, inset, Fern glyph) and a subtitle never runs under it; the
--     file manager's full-screen bar (no ×) is untouched;
--   * a stock Menu's footer becomes "← n / m →": the first and last page
--     buttons go and move to a hold on the arrows, a single page shows no
--     pager, "No items" stays, a page change builds the count once, a
--     second init (rotation, resize) gets the pager again, and the file browser and
--     lists that keep the stock look are left alone;
--   * the popup's own × uses the same metrics, flush with the inner edge.
local patches = assert(arg[1], "pass the patches directory")
local failures, checks = 0, 0
local function check(cond, msg)
    checks = checks + 1
    if not cond then failures = failures + 1; print("FAIL " .. msg) end
end

-- ── Stand-ins ───────────────────────────────────────────────────────────
local W, H, DPI = 1264, 1680, 300
local function color(v) return { a = v } end
package.loaded["ffi/blitbuffer"] = {
    COLOR_WHITE = color(0xFF), COLOR_BLACK = color(0), COLOR_GRAY = color(0xAA),
    COLOR_DARK_GRAY = color(0x88), COLOR_LIGHT_GRAY = color(0xCC), Color8 = color,
}
local screen = { getWidth = function() return W end, getHeight = function() return H end,
    scaleBySize = function(_, n) return math.ceil(n * W / 600) end, getDPI = function() return DPI end }
package.loaded.device = { screen = screen, hasKeys = function() return false end,
    hasKeyboard = function() return false end, input = { group = {} } }
package.loaded.logger = { warn = function(...) print("WARN", ...) end }
package.loaded.gettext = function(t) return t end
package.loaded["ui/font"] = { getFace = function(_, name, size) return { name = name, size = size } end }
package.loaded["ui/geometry"] = { new = function(_, o) return o end }
package.loaded["ui/uimanager"] = { setDirty = function() end, scheduleIn = function() end,
    unschedule = function() end, isWidgetShown = function() return false end }
package.loaded.kobo_theme = { press = function() return false, nil, 0.1 end,
    resolved = function() return { head_line = { 0x8e, 0x94, 0x86 }, muted = { 0x52, 0x58, 0x49 } } end }
DGENERIC_ICON_SIZE = 40

local function class()
    local c = {}
    c.__index = c
    c.extend = function(cls, o) o = o or {}; o.__index = o; return setmetatable(o, cls) end
    c.new = function(cls, o) o = setmetatable(o or {}, cls); o.__index = o; if o.init then o:init() end; return o end
    return c
end
for _, name in ipairs({ "ui/gesturerange", "ui/widget/focusmanager", "ui/widget/container/inputcontainer",
        "ui/widget/container/framecontainer", "ui/widget/container/centercontainer",
        "ui/widget/container/scrollablecontainer", "ui/widget/horizontalgroup", "ui/widget/verticalgroup",
        "ui/widget/verticalspan", "ui/widget/imagewidget", "ui/widget/linewidget",
        "ui/widget/textwidget", "ui/widget/textboxwidget" }) do
    package.loaded[name] = class()
end
package.loaded["ui/widget/horizontalspan"] = class()
local Icon = class()
function Icon:init() if not self.file then self.file = "stock:" .. tostring(self.icon) end end
package.loaded["ui/widget/iconwidget"] = Icon
local IconButton = class()
function IconButton:init() self.image = Icon:new{ icon = self.icon, width = self.width, height = self.height } end
function IconButton:setIcon(icon) self.icon = icon; self:init() end
package.loaded["ui/widget/iconbutton"] = IconButton

-- ── KoboPopup's chrome ──────────────────────────────────────────────────
local Popup = dofile(patches .. "/KoboPopup.lua")
check(package.loaded.kobo_popup == Popup, "KoboPopup is not the shared module")

local function exists(path) local f = io.open(path, "rb"); if f then f:close() end; return f ~= nil end
for _, name in ipairs({ "fern.close", "fern.prev", "fern.next", "fern.menu" }) do
    local icon = Icon:new{ icon = name }
    check(icon.file == Popup.GLYPHS[name] and exists(icon.file), name .. " does not resolve to an existing file")
end
check(Icon:new{ icon = "close" }.file == "stock:close", "a stock icon name was redirected")
check(Popup.GLYPHS["fern.close"]:match("kobo%-menu%-icons/ink/x%.svg$"), "the × is not the reader sheets' glyph")

local m = Popup.closeMetrics()
local nine_mm = math.floor(9 * DPI / 25.4 + 0.5)
check(m.glyph == math.floor(19 * W / 500 + 0.5), "the × is not the sheets' 19-unit glyph: " .. m.glyph)
check(m.hit_w >= nine_mm and m.hit_h >= nine_mm, "the × target is under 9 mm")
check(m.inset == math.floor(m.hit_w / 2), "the × is not centered in its target")
check(math.abs(m.inset - 24 * W / 500) <= 1, "the × is not 24 units from the inner edge, as on the sheets")

local tapped = 0
function IconButton:getSize()
    return { w = self.width + (self.padding_left or self.padding) + (self.padding_right or self.padding) }
end
local button = Popup.closeButton{ callback = function() tapped = tapped + 1 end, height = 20 }
check(button.icon == "fern.close" and button.image.file == Popup.GLYPHS["fern.close"], "closeButton draws another glyph")
check(button.padding_left + button.width + button.padding_right == m.hit_w, "closeButton is not the target's width")
check(button.padding_right + math.floor(m.glyph / 2) == m.inset, "closeButton's glyph is off its inset")
check(button.padding_top + button.height + button.padding_bottom >= nine_mm, "closeButton is under 9 mm tall")
check(button.allow_flash == false, "closeButton flashes on press")
button.callback()
check(tapped == 1, "closeButton does not run its callback")

-- ── The stock title bar (wrapped by 2-fern-consistency-chrome.lua) ──────
local TitleBar = class()
function TitleBar:init()
    if self.close_callback then self.right_icon = "close" end
    if self.right_icon then
        local size = screen:scaleBySize(DGENERIC_ICON_SIZE * (self.right_icon_size_ratio or 0.6))
        self.right_button = IconButton:new{ icon = self.right_icon, width = size, height = size,
            padding = self.button_padding or 11 }
    end
    if self.left_icon then
        local size = screen:scaleBySize(DGENERIC_ICON_SIZE * (self.left_icon_size_ratio or 0.6))
        self.left_button = IconButton:new{ icon = self.left_icon, width = size, height = size,
            padding = self.button_padding or 11 }
    end
end
package.loaded["ui/widget/titlebar"] = TitleBar
local Menu = class()
function Menu:init()
    local function chev(icon, cb)
        local b = { icon = icon, callback = cb, shown = true, enabled = true }
        function b:setIcon(i) self.icon = i end
        function b:hide() self.shown = false end
        function b:show() self.shown = true end
        function b:enableDisable(e) self.enabled = e end
        return b
    end
    -- As stock: the buttons are made once and reused by a later init (a
    -- rotation or resize); the footer group is made again every time.
    self.page_info_left_chev = self.page_info_left_chev or chev("chevron.left", function() self.went = "prev" end)
    self.page_info_right_chev = self.page_info_right_chev or chev("chevron.right", function() self.went = "next" end)
    self.page_info_first_chev = self.page_info_first_chev or chev("chevron.first")
    self.page_info_last_chev = self.page_info_last_chev or chev("chevron.last")
    local text = self.page_info_text
    if not text then
        text = { enabled = true, label_widget = {}, builds = 0 }
        function text:setText(t) self.text = t; self.label_widget = {}; self.builds = self.builds + 1 end
        function text:enable() self.enabled = true end
        function text:disableWithoutDimming() self.enabled = false end
    end
    self.page_info_text = text
    local span = {}
    self.page_info = { self.page_info_first_chev, span, self.page_info_left_chev, span, text, span,
        self.page_info_right_chev, span, self.page_info_last_chev, resetLayout = function() end }
    self.page, self.page_num = self.page or 1, self.page_num or 1
    self:updatePageInfo()
end
function Menu:updatePageInfo()
    if #self.item_table > 0 then
        self.page_info_text:setText(("Page %d of %d"):format(self.page, self.page_num))
        for _, b in ipairs({ self.page_info_left_chev, self.page_info_right_chev }) do b:show() end
    else
        self.page_info_text:setText("No items")
    end
end
function Menu:onFirstPage() self.went = "first" end
function Menu:onLastPage() self.went = "last" end
package.loaded["ui/widget/menu"] = Menu
-- KeyValuePage: its own copy of the footer, filled by _populateItems.
local KeyValuePage = class()
function KeyValuePage:init()
    Menu.init(self)
    -- As stock's Button: setIcon builds a new label that forgets hide().
    self.page_return_arrow = { icon = "back.top", hidden = self.no_return, label_hidden = self.no_return }
    function self.page_return_arrow:setIcon(i) self.icon = i; self.label_hidden = false end
    function self.page_return_arrow:hide() if not self.hidden then self.hidden = true; self.label_hidden = true end end
end
function KeyValuePage:updatePageInfo() end
function KeyValuePage:_populateItems()
    if self.pages >= 1 then self.page_info_text:setText(("Page %d of %d"):format(self.show_page, self.pages)) end
end
function KeyValuePage:goToPage(n) self.went = n end
package.loaded["ui/widget/keyvaluepage"] = KeyValuePage
local FileChooser = Menu:extend{}
package.loaded["ui/widget/filechooser"] = FileChooser

dofile(patches .. "/2-fern-consistency-chrome.lua")

local bar = TitleBar:new{ title = "Contents", close_callback = function() end, with_bottom_line = true }
check(bar.align == "left", "a title bar with a × is not left-aligned")
check(bar.title_face and bar.title_face.name == "tfont", "the header title is not the bold UI sans")
check(bar.button_padding + math.floor(m.glyph / 2) == m.inset, "the title bar × is off the shared inset")
check(math.abs(screen:scaleBySize(DGENERIC_ICON_SIZE * bar.right_icon_size_ratio) - m.glyph) <= 1,
    "the title bar × is not the shared size")
check(bar.right_button.icon == "fern.close" and bar.right_button.image.file == Popup.GLYPHS["fern.close"],
    "the title bar × is not the Fern glyph")
check(type(bar.bottom_line_color) == "table", "the title bar rule is not the header rule's gray")
-- A dialog's title (not full screen, no ×): the same face, left, padded.
local header = Popup.headerMetrics()
local spin = TitleBar:new{ title = "Font size", with_bottom_line = true }
check(spin.align == "left" and spin.title_face and spin.title_face.name == "tfont"
    and spin.title_face.size == header.title_face.size, "a dialog title without × is not the header face")
check(spin.title_h_padding == header.pad, "a dialog title without × is not at the header padding")
check(spin.right_icon_size_ratio == nil and spin.button_padding == nil, "a bar without × got × metrics")
-- A left ☰ mirrors the ×: same size and inset, the Fern glyph; a subtitle
-- starts after it, not under it.
local toc = TitleBar:new{ title = "Contents", subtitle = "12 chapters", subtitle_fullwidth = true,
    left_icon = "appbar.menu", close_callback = function() end, fullscreen = "true" }
check(toc.left_icon_size_ratio == toc.right_icon_size_ratio, "the ☰ is not the × size")
check(toc.left_button.icon == "fern.menu" and toc.left_button.image.file == Popup.GLYPHS["fern.menu"],
    "the ☰ is not the Fern glyph")
check(toc.subtitle_fullwidth == false, "a subtitle can run under the ☰")
local own_face = { name = "dictionary" }
local word = TitleBar:new{ title = "shore", close_callback = function() end, title_face = own_face }
check(word.title_face == own_face, "a caller's title face was replaced")
local home = TitleBar:new{ title = "Home", right_icon = "plus", fullscreen = "true" }
check(home.align == nil and home.right_button.icon == "plus", "the file manager's title bar was restyled")

local list = Menu:new{ item_table = { 1, 2, 3 }, page = 2, page_num = 5 }
local info = list.page_info
check(#info == 5 and info[1] == list.page_info_left_chev and info[3] == list.page_info_text
    and info[5] == list.page_info_right_chev, "the pager is not ← n / m →")
check(list.page_info_text.text == "2 / 5", "the count reads " .. tostring(list.page_info_text.text))
check(list.page_info_left_chev.icon == "fern.prev" and list.page_info_right_chev.icon == "fern.next",
    "the pager arrows are not Fern's")
check(list.page_info_text.label_widget.fgcolor ~= nil, "the count is not muted")
list.page_info_left_chev.hold_callback(); check(list.went == "first", "a hold on ← does not go to the first page")
list.page_info_right_chev.hold_callback(); check(list.went == "last", "a hold on → does not go to the last page")
list.page_info_right_chev.callback(); check(list.went == "next", "a tap on → does not turn the page")
list.page = 3
local builds = list.page_info_text.builds
list:updatePageInfo()
check(list.page_info_text.text == "3 / 5", "the count did not follow the page")
check(list.page_info_text.builds == builds + 1, "a page change built the count label "
    .. (list.page_info_text.builds - builds) .. " times")
check(list.page_info_text.text_font_size ~= nil, "the count is not drawn at the pager's size")
-- A rotation or resize runs init again: stock makes a new footer group.
list:init()
info = list.page_info
check(#info == 5 and info[1] == list.page_info_left_chev and info[5] == list.page_info_right_chev,
    "after init again the footer is stock's (" .. #info .. " parts)")
check(list.page_info_text.text == "3 / 5", "after init again the count reads " .. tostring(list.page_info_text.text))
local single = Menu:new{ item_table = { 1 }, page = 1, page_num = 1 }
check(single.page_info_text.text == "" and not single.page_info_left_chev.shown
    and not single.page_info_right_chev.shown, "a single page shows a pager")
local empty = Menu:new{ item_table = {}, page = 1, page_num = 0 }
check(empty.page_info_text.text == "No items", "an empty list lost \"No items\"")
local browser = FileChooser:new{ item_table = { 1, 2 }, page = 1, page_num = 2 }
check(#browser.page_info == 9 and browser.page_info_text.text == "Page 1 of 2", "the file browser's pager was restyled")
local stock = Menu:new{ item_table = { 1, 2 }, page = 1, page_num = 2, fern_list = false }
check(stock.page_info_text.text == "Page 1 of 2", "a list that keeps the stock look was restyled")
-- History and Collections build a classic BookList before assigning Fern
-- row glyphs and filling it. The row styling must not opt out of the pager.
local rows = Menu:new{ item_table = {}, page = 1, page_num = 0 }
check(rows.page_info_text.text == "No items", "the empty BookList did not show its empty state")
rows._fern_rows = true
rows.item_table, rows.page_num = { 1, 2 }, 2
rows:updatePageInfo()
check(rows.page_info_text.text == "1 / 2", "populating the BookList left a stale empty-state message")
rows.page = 2
rows:updatePageInfo()
check(rows.page_info_text.text == "2 / 2", "the BookList lost the page count on a page turn")
rows.item_table, rows.page, rows.page_num = {}, 1, 0
rows:updatePageInfo()
check(rows.page_info_text.text == "No items", "clearing the BookList did not restore its empty state")

-- A collection's existing Back moves into the header and preserves the
-- action beside Close. One tap reaches the same native return callback.
local collection = Menu:new{ item_table = { 1, 2 }, page_num = 2, onReturn = function() end }
local actions, returns = 0, 0
local collection_bar = TitleBar:new{ title = "Collection", close_callback = function() end, left_icon = "appbar.menu" }
collection_bar.dimen = { w = W }
collection_bar.title_group = { resetLayout = function() end }
collection_bar.left_button.callback = function() actions = actions + 1 end
collection_bar[1], collection_bar[2] = collection_bar.left_button, collection_bar.right_button
package.loaded["ui/bidi"] = { mirroredUILayout = function() return false end }
package.loaded["ui/widget/horizontalgroup"].getSize = function(self)
    return { w = self[1]:getSize().w + self[2]:getSize().w }
end
collection.title_bar = collection_bar
collection.page_return_arrow = { enabled = true, callback = function() returns = returns + 1 end,
    hide = function(self) self.hidden = true end }
collection:updatePageInfo()
local back = collection_bar._fern_list_back
check(back and back.icon == "fern.prev" and collection.page_return_arrow.hidden,
    "collection Back did not move from the footer to the header")
check(collection_bar[1][1] == collection_bar.left_button and collection_bar[1][2] == collection_bar.right_button,
    "the collection actions button did not move beside Close")
if back then back.callback() end
collection_bar.left_button.callback()
check(returns == 1 and actions == 1, "header Back or collection actions needed a second tap")
collection.page_return_arrow.enabled = false
collection:updatePageInfo()
if back then back:paintTo(); back.callback() end
check(back and not back.enabled and returns == 1, "at the root the list still offered a return")

-- KeyValuePage takes the same pager and Back.
local kv = KeyValuePage:new{ kv_pairs = { 1, 2, 3 }, show_page = 1, pages = 3, item_table = false }
kv.item_table = nil
kv:_populateItems()
check(#kv.page_info == 5 and kv.page_info_text.text == "1 / 3", "KeyValuePage's pager is not ← n / m →: "
    .. tostring(kv.page_info_text.text))
kv.page_info_right_chev.hold_callback(); check(kv.went == 3, "a hold on → does not go to KeyValuePage's last page")
kv.page_info_left_chev.hold_callback(); check(kv.went == 1, "a hold on ← does not go to KeyValuePage's first page")
check(kv.page_return_arrow.icon == "fern.back", "KeyValuePage's Back is not the sheets' ‹")
local plain = KeyValuePage:new{ kv_pairs = { 1 }, show_page = 1, pages = 1, no_return = true }
check(plain.page_return_arrow.label_hidden == true, "a hidden Back shows again after its glyph changed")

if failures > 0 then
    print(("fern-consistency-chrome: %d of %d checks failed"):format(failures, checks))
    os.exit(1)
end
print(("OK fern-consistency-chrome (%d checks)"):format(checks))
