-- run-host:
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/KoboPressFeedback.lua
-- covers: patches/kobo-menu-icons/ink/back.svg patches/kobo-menu-icons/ink/menu.svg
-- covers: patches/kobo-menu-icons/ink/skip.svg patches/kobo-menu-icons/ink/x.svg
-- tier: everyday
-- One chrome for the stock windows, on stock's own title bar, Menu and KeyValuePage: the shared close target
-- (the sheets' glyph, at least 9 mm, centered in it), the header's face and padding, the menu button that mirrors
-- the ×, the pager "← n / m →" with the first and last page on a hold, and a collection's Back in the header.
-- The file browser and lists that keep the stock look are left alone.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ color = true }
local widgets = T.use("widgets")
local check, screen, Icon = T.check, k.screen, widgets.IconWidget
local W, DPI = 1264, 300
T.module("kobo_theme", { press = function() return false, nil, 0.1 end,
    resolved = function() return { head_line = { 0x8e, 0x94, 0x86 }, muted = { 0x52, 0x58, 0x49 } } end })
local IconButton = require("ui/widget/iconbutton")

-- ── KoboPopup's chrome ──────────────────────────────────────────────────
local Popup = T.patch("KoboPopup")
check(package.loaded.kobo_popup == Popup, "KoboPopup is not the shared module")

local function exists(path) local f = io.open(path, "rb"); if f then f:close() end; return f ~= nil end
for _, name in ipairs({ "fern.close", "fern.prev", "fern.next", "fern.menu" }) do
    local icon = Icon:new{ icon = name }
    check(icon.file == Popup.GLYPHS[name] and exists(icon.file), name .. " does not resolve to an existing file")
end
check(Icon:new{ icon = "close" }.file == nil, "a stock icon name was redirected")
check(Popup.GLYPHS["fern.close"]:match("kobo%-menu%-icons/ink/x%.svg$"), "the × is not the reader sheets' glyph")

local m = Popup.closeMetrics()
local nine_mm = math.floor(9 * DPI / 25.4 + 0.5)
check(m.glyph == math.floor(19 * W / 500 + 0.5), "the × is not the sheets' 19-unit glyph: " .. m.glyph)
check(m.hit_w >= nine_mm and m.hit_h >= nine_mm, "the × target is under 9 mm")
check(m.inset == math.floor(m.hit_w / 2), "the × is not centered in its target")
check(math.abs(m.inset - 24 * W / 500) <= 1, "the × is not 24 units from the inner edge, as on the sheets")

local tapped = 0
local button = Popup.closeButton{ callback = function() tapped = tapped + 1 end, height = 20 }
check(button.icon == "fern.close" and button.image.file == Popup.GLYPHS["fern.close"], "closeButton draws another glyph")
check(button.padding_left + button.width + button.padding_right == m.hit_w, "closeButton is not the target's width")
check(button.padding_right + math.floor(m.glyph / 2) == m.inset, "closeButton's glyph is off its inset")
check(button.padding_top + button.height + button.padding_bottom >= nine_mm, "closeButton is under 9 mm tall")
check(button.allow_flash == false, "closeButton flashes on press")
button.callback()
check(tapped == 1, "closeButton does not run its callback")

-- ── Stock's title bar, lists and pages ──────────────────────────────────
local TitleBar, Menu = require("ui/widget/titlebar"), require("ui/widget/menu")
T.module("ui/widget/textviewer", {}) -- the page a long value opens in; it needs the PDF library
local KeyValuePage = require("ui/widget/keyvaluepage")
local FileChooser = T.module("ui/widget/filechooser", Menu:extend{})
T.patch("2-fern-consistency-chrome")

local bar = TitleBar:new{ title = "Contents", close_callback = function() end, with_bottom_line = true }
check(bar.align == "left", "a title bar with a × is not left-aligned")
check(bar.title_face and bar.title_face.orig_font == "tfont", "the header title is not the bold UI sans")
check(bar.button_padding + math.floor(m.glyph / 2) == m.inset, "the title bar × is off the shared inset")
check(math.abs(screen:scaleBySize(G_defaults:readSetting("DGENERIC_ICON_SIZE") * bar.right_icon_size_ratio) - m.glyph) <= 1,
    "the title bar × is not the shared size")
check(bar.right_button.icon == "fern.close" and bar.right_button.image.file == Popup.GLYPHS["fern.close"],
    "the title bar × is not the Fern glyph")
check(bar.bottom_line_color and not rawequal(bar.bottom_line_color, TitleBar.bottom_line_color),
    "the title bar rule is not the header rule's gray")
-- A dialog's title (not full screen, no ×): the same face, left, padded.
local header = Popup.headerMetrics()
local spin = TitleBar:new{ title = "Font size", with_bottom_line = true }
check(spin.align == "left" and spin.title_face and spin.title_face.orig_font == "tfont"
    and spin.title_face.size == header.title_face.size, "a dialog title without × is not the header face")
check(spin.title_h_padding == header.pad, "a dialog title without × is not at the header padding")
check(spin.right_icon_size_ratio == TitleBar.right_icon_size_ratio and spin.button_padding == TitleBar.button_padding,
    "a bar without × got × metrics")
-- A left ☰ mirrors the ×: same size and inset, the Fern glyph; a subtitle
-- starts after it, not under it.
local toc = TitleBar:new{ title = "Contents", subtitle = "12 chapters", subtitle_fullwidth = true,
    left_icon = "appbar.menu", close_callback = function() end, fullscreen = "true" }
check(toc.left_icon_size_ratio == toc.right_icon_size_ratio, "the ☰ is not the × size")
check(toc.left_button.icon == "fern.menu" and toc.left_button.image.file == Popup.GLYPHS["fern.menu"],
    "the ☰ is not the Fern glyph")
check(toc.subtitle_fullwidth == false, "a subtitle can run under the ☰")
local own_face = widgets.Font:getFace("infofont")
local word = TitleBar:new{ title = "shore", close_callback = function() end, title_face = own_face }
check(word.title_face == own_face, "a caller's title face was replaced")
local home = TitleBar:new{ title = "Home", right_icon = "plus", fullscreen = "true" }
check(home.align == TitleBar.align and home.right_button.icon == "plus", "the file browser's title bar was restyled")

-- A list of so many items, two to a page.
local function items(n) local out = {}; for i = 1, n do out[i] = { text = "Item " .. i } end return out end
local function newMenu(class, count, options)
    options = options or {}
    options.item_table, options.items_per_page = items(count), 2
    return class:new(options)
end
-- How many times fn builds a list's page count again: stock's Button builds itself again for a new text.
local function builds(menu, fn)
    local count, button = 0, menu.page_info_text
    local init = button.init
    button.init = function(...) count = count + 1; return init(...) end
    fn()
    button.init = init
    return count
end

local list = newMenu(Menu, 9, { page = 2 })
list:onGotoPage(2)
local info = list.page_info
check(#info == 5 and info[1] == list.page_info_left_chev and info[3] == list.page_info_text
    and info[5] == list.page_info_right_chev, "the pager is not ← n / m →")
check(list.page_info_text.text == "2 / 5", "the count reads " .. tostring(list.page_info_text.text))
check(list.page_info_left_chev.icon == "fern.prev" and list.page_info_right_chev.icon == "fern.next",
    "the pager arrows are not Fern's")
check(list.page_info_text.label_widget.fgcolor, "the count is not muted")
list.page_info_left_chev.hold_callback(); check(list.page == 1, "a hold on ← does not go to the first page")
list.page_info_right_chev.hold_callback(); check(list.page == 5, "a hold on → does not go to the last page")
list:onGotoPage(2)
list.page_info_right_chev.callback(); check(list.page == 3, "a tap on → does not turn the page")
list:onGotoPage(3)
check(list.page_info_text.text == "3 / 5", "the count did not follow the page")
local built = builds(list, function() list.page = 4; list:updatePageInfo() end)
check(built == 1, "a page change built the count label " .. built .. " times")
check(list.page_info_text.text_font_size ~= nil, "the count is not drawn at the pager's size")
-- A rotation or resize runs init again: stock makes a new footer group.
list:init()
list:onGotoPage(3)
info = list.page_info
check(#info == 5 and info[1] == list.page_info_left_chev and info[5] == list.page_info_right_chev,
    "after init again the footer is stock's (" .. #info .. " parts)")
check(list.page_info_text.text == "3 / 5", "after init again the count reads " .. tostring(list.page_info_text.text))
local single = newMenu(Menu, 1)
check(single.page_info_text.text == "" and single.page_info_left_chev.hidden
    and single.page_info_right_chev.hidden, "a single page shows a pager")
local empty = newMenu(Menu, 0)
check(empty.page_info_text.text == "No items", "an empty list lost \"No items\"")
local browser = newMenu(FileChooser, 4)
check(#browser.page_info == 9 and browser.page_info_text.text == "Page 1 of 2", "the file browser's pager was restyled")
local stock = newMenu(Menu, 4, { fern_list = false })
check(stock.page_info_text.text == "Page 1 of 2", "a list that keeps the stock look was restyled")
-- History and Collections build an empty list before assigning Fern
-- row glyphs and filling it. The row styling must not opt out of the pager.
local rows = newMenu(Menu, 0)
check(rows.page_info_text.text == "No items", "the empty BookList did not show its empty state")
rows._fern_rows = true
rows:switchItemTable(nil, items(4))
check(rows.page_info_text.text == "1 / 2", "populating the BookList left a stale empty-state message")
rows:onGotoPage(2)
check(rows.page_info_text.text == "2 / 2", "the BookList lost the page count on a page turn")
rows:switchItemTable(nil, {})
check(rows.page_info_text.text == "No items", "clearing the BookList did not restore its empty state")

-- A collection's existing Back moves into the header and preserves the
-- action beside Close. One tap reaches the same native return callback.
local actions, returns = 0, 0
local collection = newMenu(Menu, 4, { title = "Collection", title_bar_left_icon = "appbar.menu",
    onLeftButtonTap = function() actions = actions + 1 end, onReturn = function() returns = returns + 1 end })
collection.paths = { {} }
collection:updatePageInfo()
local collection_bar = collection.title_bar
local back = collection_bar._fern_list_back
check(back and back.icon == "fern.prev" and collection.page_return_arrow.hidden,
    "collection Back did not move from the footer to the header")
local beside
for _, part in ipairs(collection_bar) do
    if part[1] == collection_bar.left_button and part[2] == collection_bar.right_button then beside = true end
end
check(beside, "the collection actions button did not move beside Close")
if back then back.callback() end
collection_bar.left_button.callback()
check(returns == 1 and actions == 1, "header Back or collection actions needed a second tap")
collection.paths = {}
collection:updatePageInfo()
if back then back:paintTo(k.screen.bb, 0, 0); back.callback() end
check(back and not back.enabled and returns == 1, "at the root the list still offered a return")

-- KeyValuePage takes the same pager and Back.
local function pairsOf(n) local out = {}; for i = 1, n do out[i] = { "Key " .. i, "value" } end return out end
local kv = KeyValuePage:new{ title = "Statistics", kv_pairs = pairsOf(40) }
check(#kv.page_info == 5 and kv.page_info_text.text == "1 / " .. kv.pages, "KeyValuePage's pager is not ← n / m →: "
    .. tostring(kv.page_info_text.text))
kv.page_info_right_chev.hold_callback(); check(kv.show_page == kv.pages and kv.pages > 1, "a hold on → does not go to KeyValuePage's last page")
kv.page_info_left_chev.hold_callback(); check(kv.show_page == 1, "a hold on ← does not go to KeyValuePage's first page")
check(kv.page_return_arrow.icon == "fern.back", "KeyValuePage's Back is not the sheets' ‹")
local plain = KeyValuePage:new{ title = "Statistics", kv_pairs = pairsOf(1) }
check(plain.page_return_arrow.hidden and plain.page_return_arrow.label_widget.hide,
    "a hidden Back shows again after its glyph changed")

T.finish()
