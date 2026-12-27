-- run-host:
-- covers: patches/FernExtensions.lua patches/FernLanguageTools.lua
-- covers: patches/FernTextPage.lua patches/KoboMenuPanel.lua patches/kobo-menu-screens.lua patches/FernWindow.lua
-- covers: patches/FernNumber.lua patches/2-kobo-menu-panel.lua patches/kobo-menu-plan.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernStorytellerAccount.lua
-- covers: patches/KoboAbout.lua patches/KoboPressFeedback.lua patches/KoboSettingsGlyphs.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua patches/kobo-theme-menu.lua
-- covers: settings/reader_menu_order.lua
-- covers: patches/FernMenuSearch.lua patches/FernStorage.lua
-- covers: patches/FernBookLink.lua
-- covers: patches/FernRoundedCorners.lua
-- tier: everyday
-- Layout in the panel of a book: the page itself, the pages behind "More text options" and "Font settings"
-- with the "This book only" strip, the way back, Menu search, the line under the lower edge, and the plain
-- list without FernTextPage.lua.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local env = T.use("panel")
local check, eq, UI, Event = T.check, T.eq, env.UI, env.Event
local H = env.hosts()
T.patch("2-kobo-menu-panel")
local api = package.loaded.kobo_menu_panel

local function byText(list, text)
    for _, item in ipairs(list) do if env.text(item) == text then return item end end
end
local function byId(list, id)
    for _, item in ipairs(list) do if item.menu_item_id == id then return item end end
end
local function open(kind, tab)
    local reader = H.reader(kind)
    check(api.show("reader", reader, reader.menu), kind .. ": the panel opens")
    local panel = reader._kobo_panel
    if tab ~= false then panel:switchMenuTab(2) end
    return reader, panel, reader.document.configurable
end
local function page(panel) return panel.parts.text end
local function tapStrip(panel, id)
    local strip, target = panel.parts.strip, panel.parts.strip:control(id)
    return env.gesture(panel, "tap", strip.dimen.x + target.x + 5, strip.dimen.y + target.y + 5)
end

for _, kind in ipairs({ "cre", "kopt" }) do
    local reader, panel, book = open(kind)
    local first = kind == "cre" and "font_size.plus" or "zoom_mode_type"
    check(page(panel) and page(panel):control(first), kind .. ": the rail opens Layout as its own page")
    eq(#panel.widgets, 1, kind .. ": no rail and no rows beside it")
    eq(panel.dimen.h, page(panel).dimen.h, kind .. ": the panel is as tall as the page")
    check(panel.dimen.h < 700, kind .. ": most of the book stays in view")

    -- Back goes to Book, × closes, and both page buttons and Back reach the page.
    env.gesture(panel, "tap", 60, panel.top + 50)
    eq(panel.cur_tab, 1, kind .. ": Back returns to Book")
    check(not page(panel) and #panel.parts.rail > 0, kind .. ": Book has its rail")
    panel:switchMenuTab(2)

    -- More, a page, a choice, and every way back.
    page(panel):activate("more")
    eq(panel:pageTitle(), kind == "cre" and "More text options" or "More page options", kind .. ": More")
    local strip = panel.parts.strip
    check(strip and not page(panel), kind .. ": the pages behind Layout keep the strip")
    eq(strip.dimen.w, panel.width - panel.rail_w, kind .. ": the strip stands beside the rail")
    eq(strip.dimen.y + strip.dimen.h, panel.top + panel.dimen.h, kind .. ": the strip ends the panel")
    local last
    for _, part in ipairs(panel.parts.rail) do last = part end
    check(panel.exit_item and last.widget.caption_text == "Exit" and last.y + last.widget.height <= panel.dimen.h,
        kind .. ": Exit stays in reach")
    for _, part in ipairs(panel.parts.rows) do
        check(part.y + part.widget.height <= panel.parts.strip_y, kind .. ": no row under the strip")
    end
    check(not strip:control("scope"), kind .. ": nothing differs from new books yet")
    local group = kind == "cre" and "Letters & words" or "Image quality"
    local option = kind == "cre" and "font_kerning" or "page_opt"
    panel:onMenuSelect(byText(panel.item_table, group))
    eq(panel:pageTitle(), group, kind .. ": a group opens")
    panel:onMenuSelect(byId(panel.item_table, "kobo_option:" .. option))
    local value = book[option]
    for _, choice in ipairs(panel.item_table) do
        check(not choice.hold_callback, kind .. ": the strip sets the default here, not a hold")
    end
    for _, choice in ipairs(panel.item_table) do
        if choice.radio and not choice.checked_func() then panel:onMenuSelect(choice) break end
    end
    UI:runTicks()
    check(book[option] ~= value, kind .. ": a choice applies")
    check(panel.parts.strip:control("scope"), kind .. ": the strip names the change at once")
    UI.shown = {}
    tapStrip(panel, "scope")
    local question = UI.shown[1]
    check(question and question.spec.title == "Use for new books too?", kind .. ": the strip takes the tap")
    question:close()
    panel:onBack()
    eq(panel:pageTitle(), group, kind .. ": Back from the choices")
    panel:onBack()
    panel:onBack()
    check(page(panel) and #panel.item_table_stack == 0, kind .. ": Back from More returns to Layout")
    check(page(panel):control("scope"), kind .. ": Layout knows of the change")

    -- About Fern over one of these pages has no strip.
    page(panel):activate("more")
    panel:openAbout()
    check(panel.item_table.kobo_about and not panel.parts.strip, kind .. ": About Fern has no strip")
    panel:onBack()
    check(panel.parts.strip, kind .. ": and the strip is back with the page")
    UI.dirty = {}
    panel:switchMenuTab(1)
    check(not panel.parts.strip, kind .. ": Book has no strip")
    eq(panel.cut_h, 0, kind .. ": and covers no line")
    panel:switchMenuTab(2)
    page(panel):activate("close")
    check(reader._kobo_panel == nil and panel.closed, kind .. ": × closes the panel")
    eq(#UI:scheduled(), 0, kind .. ": nothing is left to run")
end

-- Fonts: its settings, and back to it.
do
    local reader, panel = open("cre")
    page(panel):activate("font")
    check(page(panel):control("face.1"), "Font shows the fonts")
    local shown = page(panel)
    page(panel):activate("face.2")
    eq(reader.font.font_face, "Literata", "a font applies")
    UI:runTicks()
    check(page(panel) == shown and shown:control("face.1"), "and Font stays open")
    panel:configChanged()
    UI:runTicks()
    check(page(panel):control("face.1"), "a change elsewhere leaves Font open")
    page(panel):activate("more")
    eq(panel:pageTitle(), "Font settings", "Font settings")
    check(panel.parts.strip, "with the strip")
    panel:onBack()
    check(page(panel) and page(panel):control("face.1"), "Back returns to Font")
    env.gesture(panel, "swipe", 600, panel.top + 300, "west")
    check(page(panel):control("face.1"), "a swipe on the only page of fonts changes nothing")
    page(panel):onBack()
    check(page(panel):control("font_size.plus"), "Back from Font returns to Layout")
    -- From Font settings to another category: Layout starts on its own page again.
    page(panel):activate("font")
    page(panel):activate("more")
    panel:switchMenuTab(1)
    panel:switchMenuTab(2)
    check(page(panel):control("font_size.plus"), "Layout starts on its own page after another category")
    page(panel):activate("font")
    panel:switchMenuTab(2)
    check(page(panel):control("font_size.plus"), "as after a tap on Layout itself")
    env.gesture(panel, "swipe", 600, panel.top + 300, "north")
    check(panel.closed, "a swipe up closes the panel")
end

-- One refresh for a step, of the panel only.
do
    local _reader, panel, book = open("cre")
    local size = book.font_size
    UI.dirty = {}
    page(panel):activate("font_size.plus")
    UI:runTicks()
    eq(book.font_size, size + 1, "Size steps by one")
    eq(#UI.dirty, 1, "a step asks for one refresh")
    eq(UI.dirty[1].mode, "ui", "without a flash")
    check(UI.dirty[1].widget == panel.show_parent, "of the panel")
    -- A stepper behind More refreshes its row and the strip.
    page(panel):activate("more")
    panel:onMenuSelect(byText(panel.item_table, "Page"))
    local row = env.rowNamed(panel, "Top & bottom margins")
    local before = book.t_page_margin
    UI.dirty = {}
    row.item.kobo_stepper.step("+")
    UI:runTicks()
    check(book.t_page_margin > before, "Top & bottom margins steps")
    eq(#UI.dirty, 1, "with one refresh")
    local region = UI.dirty[1].region
    check(region.y + region.h >= panel.parts.strip.dimen.y + panel.parts.strip.dimen.h, "which includes the strip")
    panel:closeMenu()
end

-- Zoom and Columns of a PDF: what one shows follows the other.
do
    local _reader, panel, book = open("kopt")
    local function rows(control)
        panel:switchMenuTab(2)
        page(panel):activate(control)
        return panel.item_table
    end
    check(not byId(rows("zoom_range_number"), "kobo_option:zoom_overlap_h"), "no overlap yet")
    panel:onMenuSelect(byId(panel.item_table, "kobo_option:zoom_mode_genus"))
    panel:onMenuSelect(byText(panel.item_table, "Columns"))
    UI:runTicks()
    eq(book.zoom_mode_genus, 2, "Columns applied")
    panel:onBack()
    check(byId(panel.item_table, "kobo_option:zoom_overlap_h"), "Back shows the overlap")
    panel:onBack()
    check(page(panel), "Back returns to Layout")
    check(not byText(rows("zoom_mode_type"), "Whole page"), "a page by columns has no Whole page")
    panel:closeMenu()
end

-- Menu search lists the settings on the page and the pages behind it.
do
    local _reader, panel = open("cre", false)
    local function find(query, trail)
        for _, hit in ipairs(panel:search(query)) do if hit[4] == trail then return hit[3] end end
    end
    local size = find("size", "Layout\n→ Size")
    check(size, "Size is found")
    check(panel:openMenu(size) and page(panel), "and opens Layout")
    local text = find("kerning", "Layout\n→ More text options\n→ Letters & words\n→ Font kerning")
    check(text, "an option behind More is found: " .. ((panel:search("kerning")[1] or {})[4] or "nothing"))
    check(text and panel:openMenu(text), "and its page opens")
    eq(panel:pageTitle(), "Letters & words", "on the page with the option")
    check(panel.parts.strip, "with the strip")
    -- A row's own tap goes to the setting on the page.
    panel:switchMenuTab(1)
    byId(panel.tab_item_table[2], "text:font").callback(panel)
    check(page(panel) and page(panel):control("face.1"), "Font opens from its row")
    panel:closeMenu()
end

-- The line of the book that the lower edge would cut in half is covered, also after the narration turns the page.
do
    local reader, panel = open("cre", false)
    local line = { y = 0, h = 0 }
    function reader.document.getNearestWordAndBoxFromPosition() return { sbox = line } end
    panel:switchMenuTab(2)
    local plain = panel.dimen.h
    line = { y = panel.top + plain - 10, h = 40 }
    panel:paintTo(env.canvas, 0, 0)
    eq(panel.dimen.h, plain + 30, "Layout covers the rest of the line")
    line = { y = 0, h = 0 }
    panel:paintTo(env.canvas, 0, 0)
    eq(panel.dimen.h, plain, "and gives the room back on the next page")
    page(panel):activate("more")
    local edge = panel.top + panel.dimen.h
    line = { y = edge - 12, h = 40 }
    panel:updateItems()
    eq(panel.cut_h, 28, "a page behind Layout covers it too")
    local fills = {}
    local bb = setmetatable({ paintRect = function(_, x, y, w, h) fills[#fills + 1] = table.concat({ x, y, w, h }, ":") end },
        { __index = env.canvas })
    panel:paintTo(bb, 0, 0)
    eq(fills[#fills], table.concat({ 0, edge, panel.width, 28 }, ":"), "below its own edge")
    UI.dirty = {}
    panel:closeMenu()
    local refreshed
    for _, d in ipairs(UI.dirty) do refreshed = d.region or refreshed end
    check(refreshed and refreshed.y + refreshed.h >= edge + 28, "closing refreshes that line as well")
end

-- After a rotation the panel comes back on Layout and flashes like any opening.
do
    local reader, panel = open("cre")
    UI.dirty = {}
    reader:handleEvent(Event:new("SetDimensions", env.Geom:new{ w = 1680, h = 1264 }))
    UI:runTicks()
    local again = reader._kobo_panel
    check(again and again ~= panel and page(again), "the panel returns to Layout")
    local flashed
    for _, d in ipairs(UI.dirty) do
        if d.widget == again.show_parent and d.mode == "flashui" then flashed = d.region end
    end
    check(flashed and flashed.y == 0, "with the status bar in the same refresh")
    again:closeMenu()
end

-- Opening the panel reads no file for Layout.
do
    local reader = H.reader("cre")
    local real, read = io.open, {}
    io.open = function(path, ...)
        if tostring(path):find("FernTextPage", 1, true) or tostring(path):find("FernNumber", 1, true) then read[#read + 1] = path end
        return real(path, ...)
    end
    api.show("reader", reader, reader.menu)
    reader._kobo_panel:switchMenuTab(2)
    io.open = real
    eq(#read, 0, "Layout is loaded at startup")
    reader._kobo_panel:closeMenu()
end

-- Without its file, or for a book whose settings it does not know, Layout lists stock's options.
do
    local Kobo = T.patch("KoboMenuPanel")
    Kobo.plan = T.patch("kobo-menu-plan")
    local Screens = T.patch("kobo-menu-screens")(Kobo)
    local ui = H.reader("cre")
    ui.font.face_table = nil
    local panel = env.showPanel(Kobo, Screens, "reader", ui, 2)
    check(not page(panel) and byText(panel.item_table, "Font") and byId(panel.item_table, "kobo_option:line_spacing"),
        "an unknown font table leaves the plain list")
    panel:closeMenu()
    local real = dofile
    dofile = function(path) -- luacheck: ignore
        if path:find("FernTextPage.lua", 1, true) then error("no such file") end
        return real(path)
    end
    local plain = T.patch("kobo-menu-screens")(Kobo)
    dofile = real -- luacheck: ignore
    panel = env.showPanel(Kobo, plain, "reader", H.reader("cre"), 2)
    check(not page(panel) and byText(panel.item_table, "Font") and byText(panel.item_table, "Page setup"),
        "without FernTextPage.lua the plain list stays")
    panel:onMenuSelect(byText(panel.item_table, "Page setup"))
    check(not panel.parts.strip, "and its pages have no strip")
    panel:closeMenu()
end

T.finish()
