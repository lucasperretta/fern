-- run-host:
-- covers: patches/KoboPopup.lua patches/KoboUndo.lua
-- tier: everyday
-- What follows the theme outside Fern's own screens: the battery mark's Soft fill, the reading footer and the
-- highlight colors (registered pastels, the picker, what a book stores and what is never saved as the default).
-- Then the Theme & colors pages: which changes repaint the whole screen, the palette the row shows, and the copy
-- these pages no longer carry.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader()
local check, eq, screen, store = T.check, T.eq, k.screen, k.settings
local color_screen = true
function screen.isColorEnabled() return color_screen end
local BB = require("ffi/blitbuffer")
local function hex(c)
    if type(c) == "cdata" then
        c = c:getColorRGB32()
        return ("%02x%02x%02x"):format(c.r, c.g, c.b)
    end
    return ("%02x%02x%02x"):format(c[1], c[2], c[3])
end
local Theme = T.patch("KoboTheme")

-- ── Stock consumers: reading footer and highlights ───────────────────────
-- What is painted on a color screen: which painter, the box and the color.
local painted = {}
local target = {
    getType = function() return BB.TYPE_BBRGB32 end,
    paintRectRGB32 = function(_, x, y, w, h, c) painted[#painted + 1] = { "rgb", x, y, w, h, c } end,
    paintRect = function(_, x, y, w, h, c) painted[#painted + 1] = { "gray", x, y, w, h, c } end,
}
local Footer = { calls = 0 }
function Footer:updateFooterContainer()
    self.calls = self.calls + 1
    local frame = { background = "white", painted = {} }
    function frame:getSize() return { w = 100, h = 20 } end
    function frame:paintTo(bb, x, y) self.painted[#self.painted + 1] = { background = self.background, x = x, y = y } end
    self.footer_content = frame
end
T.module("apps/reader/modules/readerfooter", Footer)

local Highlight = {
    highlight_colors = { { "Yellow", "yellow" }, { "Blue", "blue" } },
    _fallback_color = "yellow",
}
function Highlight:getHighlightColorString(name)
    for _, color in ipairs(self.highlight_colors) do
        if color[2] == name then return color[1] end
    end
    return name
end
function Highlight:onReadSettings(config)
    self.view.highlight.saved_color = config:readSetting("highlight_color")
        or G_reader_settings:readSetting("highlight_color") or self.view.highlight.saved_color
end
function Highlight:onSaveSettings()
    self.ui.doc_settings:saveSetting("highlight_color", self.view.highlight.saved_color)
end
function Highlight:setSelectionColor() self.selection = self.view.highlight.saved_color end
-- Stock's Highlights menu: the style rows, then the color row whose long press
-- saves the book's color as the default for new books.
function Highlight:addToMainMenu(menu_items)
    local rows = {}
    menu_items.highlight_options = { sub_item_table = rows }
    rows[1] = { hold_callback = function(menu) menu.style_held = true end }
    rows[2] = {
        callback = function() end,
        hold_callback = function(menu)
            G_reader_settings:saveSetting("highlight_color", self.view.highlight.saved_color)
            menu:updateItems()
        end,
    }
end
T.module("apps/reader/modules/readerhighlight", Highlight)

local function book(doc)
    doc = doc or {}
    local settings = {
        data = doc,
        readSetting = function(self, key) return self.data[key] end,
        saveSetting = function(self, key, value) self.data[key] = value end,
        delSetting = function(self, key) self.data[key] = nil end,
    }
    local reader = setmetatable({
        view = { highlight = { saved_color = "yellow" } },
        ui = { doc_settings = settings }, document = {},
    }, { __index = Highlight })
    return reader, settings
end

-- The battery mark's module loads with the Status Bar, after this patch.
store.highlight_color = "fern-sky"
local yellow = BB.HIGHLIGHT_COLORS.yellow
function k.ui.manager:ToggleNightMode() end
local Stock = T.patch("2-kobo-theme")
eq(store.highlight_color, nil, "a pastel saved as the global default before is cleared")

-- Battery mark: its Soft fill hook is the theme's.
eq(#k.ui.manager._task_queue, 1, "the battery hook waits for the first UI tick when the mark is not loaded yet")
local mark = { palette = { soft = { 0xC9, 0xD8, 0xC2 } } }
T.module("kobo_battery_icon", mark)
k.ui.tick()
eq(mark.softTint, Theme.batterySoft, "the mark's Soft fill asks the theme")
Theme.set("intensity", "medium")
check(select("#", mark.softTint()) == 2 and hex((mark.softTint())) == "c9d8c2", "sage at medium: the mark's own sage")
Theme.reset()
mark.softTint = nil
Theme.set("palette", "rose")
eq(mark.softTint, Theme.batterySoft, "a theme change re-checks the hook")
eq(hex((mark.softTint())), hex((Theme.batterySoft())), "the mark gets the palette's soft fill")
Theme.reset()

-- Footer.
Theme.set("bars", false)
local footer = setmetatable({}, { __index = Footer })
footer:updateFooterContainer()
local frame = footer.footer_content
painted = {}
frame:paintTo(target, 5, 6)
check(frame.painted[1].background == "white" and #painted == 0, "bars off: the stock footer paint, on white")
Theme.set("bars", true); Theme.set("palette", "teal")
frame:paintTo(target, 5, 6)
check(#painted == 1 and hex(painted[1][6]) == hex(Theme.tokens("teal", "strong").tint), "bars on: footer on the tint")
check(painted[1][2] == 5 and painted[1][3] == 6 and painted[1][4] == 100 and painted[1][5] == 20, "the footer's own box")
eq(frame.painted[2].background, nil, "the frame paints no white over the tint")
eq(frame.background, "white", "the frame's background is put back")
Theme.set("bars", false)
frame:paintTo(target, 5, 6)
eq(frame.painted[3].background, "white", "bars off again: live, on white")
Stock.colorFooter(frame)
frame:paintTo(target, 5, 6)
eq(#frame.painted, 4, "a footer frame is wrapped once")
Theme.reset()

-- Highlights: every palette's pastel is a registered color name.
for _, id in ipairs(Theme.order) do
    local name = "fern-" .. id
    check(type(BB.HIGHLIGHT_COLORS[name]) == "string" and BB.HIGHLIGHT_COLORS[name]:match("^#%x%x%x%x%x%x$"),
        "registered highlight color " .. name)
end
eq(BB.HIGHLIGHT_COLORS.yellow, yellow, "stock colors are untouched")
Theme.set("highlight", false)
eq(#Highlight.highlight_colors, 2, "option off: the picker lists the stock colors")

-- Off: nothing changes for a new book or an old one.
local reader, doc = book()
reader:onReadSettings(doc)
eq(reader.view.highlight.saved_color, "yellow", "option off: stock default for a new book")
reader, doc = book({ highlight_color = "blue" })
reader:onReadSettings(doc)
eq(reader.view.highlight.saved_color, "blue", "option off: a book's own color")

-- On: new highlights take the palette pastel; existing highlights and picks stay.
local ReaderUI = T.module("apps/reader/readerui", {})
Theme.set("palette", "rose")
Theme.set("highlight", true)
eq(Highlight.highlight_colors[1][2], "fern-rose", "the picker lists the palette pastel first")
eq(Highlight.highlight_colors[1][1], "Theme: Rose", "with the palette's name")
eq(#Highlight.highlight_colors, 3, "one extra picker entry")
reader, doc = book()
reader:onReadSettings(doc)
eq(reader.view.highlight.saved_color, "fern-rose", "a new book highlights in the palette pastel")
eq(reader.selection, "fern-rose", "the selection color follows")
reader, doc = book({ highlight_color = "yellow" })
reader:onReadSettings(doc)
eq(reader.view.highlight.saved_color, "fern-rose", "a book still on the stock default follows the palette")
reader, doc = book({ highlight_color = "blue" })
reader:onReadSettings(doc)
eq(reader.view.highlight.saved_color, "blue", "a color picked for the book is kept")

-- Existing highlights keep the color name they were made with.
local annotations = { { color = "yellow" }, { color = "blue" }, { color = "fern-sky" }, { drawer = "underscore" } }
reader, doc = book({ annotations = annotations })
reader:onReadSettings(doc)
ReaderUI.instance = { highlight = reader }
local sky = BB.HIGHLIGHT_COLORS["fern-sky"]
Theme.set("palette", "teal")
eq(reader.view.highlight.saved_color, "fern-teal", "an open book follows a palette change at once")
eq(Highlight.highlight_colors[1][2], "fern-teal", "the picker entry follows the palette")
eq(#Highlight.highlight_colors, 3, "still one extra picker entry")
Theme.set("intensity", "vivid")
eq(reader.view.highlight.saved_color, "fern-teal", "the intensity does not change the highlight")
check(annotations[1].color == "yellow" and annotations[2].color == "blue" and annotations[3].color == "fern-sky"
    and annotations[4].color == nil, "existing highlights are untouched")
eq(BB.HIGHLIGHT_COLORS["fern-sky"], sky, "an old pastel keeps its exact color after palette and intensity changes")
eq(reader:getHighlightColorString("fern-sky"), "Theme: Sky", "an old pastel is named in the highlight list")
eq(reader:getHighlightColorString("blue"), "Blue", "stock names are unchanged")

-- The followed color is a default, not a per-book choice.
reader:onSaveSettings()
eq(doc.data.highlight_color, nil, "the followed color is not written to the book")
reader.view.highlight.saved_color = "blue"
reader:onSaveSettings()
eq(doc.data.highlight_color, "blue", "a picked color is written as before")
reader.view.highlight.saved_color = "fern-teal"

-- A global stock default set by the reader is respected as the fallback.
store.highlight_color = "blue"
local other = book({ highlight_color = "blue" })
other:onReadSettings(other.ui.doc_settings)
eq(other.view.highlight.saved_color, "fern-teal", "a book on the reader's global default follows the palette")
Theme.set("highlight", false)
eq(reader.view.highlight.saved_color, "blue", "option off: the open book returns to the reader's default")
Theme.set("highlight", false)
eq(#Highlight.highlight_colors, 2, "option off: the picker entry is gone")
store.highlight_color = nil
check(annotations[3].color == "fern-sky" and BB.HIGHLIGHT_COLORS["fern-sky"] == sky,
    "option off: highlights made with a pastel still have their color")
ReaderUI.instance = nil
Theme.reset()

-- "Set as default for new books" never saves a pastel globally.
do
    Theme.set("palette", "rose")
    Theme.set("highlight", true)
    local menu = { updates = 0 }
    function menu:updateItems() self.updates = self.updates + 1 end
    local function hold(reader, row)
        local items = {}
        reader:addToMainMenu(items)
        items.highlight_options.sub_item_table[row].hold_callback(menu)
    end
    local reader = book()
    reader:onReadSettings(reader.ui.doc_settings)
    eq(reader.view.highlight.saved_color, "fern-rose", "a new book follows the palette")
    hold(reader, 2)
    eq(store.highlight_color, nil, "a followed pastel is not saved as the global default")
    eq(menu.updates, 2, "the row is redrawn with the kept default")
    store.highlight_color = "blue"
    hold(reader, 2)
    eq(store.highlight_color, "blue", "the previous global default stays")
    reader.view.highlight.saved_color = "red"
    reader:setSelectionColor()
    hold(reader, 2)
    eq(store.highlight_color, "red", "a stock color is saved as the default as before")
    hold(reader, 1)
    check(menu.style_held and store.highlight_color == "red", "the other long presses are untouched")
    store.highlight_color = nil
    Theme.reset()
end

-- A pick of the stock default is kept: stock writes the color into every book,
-- so the pick is marked.
do
    Theme.set("palette", "rose")
    Theme.set("highlight", true)
    local reader, doc = book()
    reader:onReadSettings(doc)
    ReaderUI.instance = { highlight = reader }
    eq(reader.view.highlight.saved_color, "fern-rose", "a new book follows the palette")
    reader.view.highlight.saved_color = "yellow" -- the reader picks yellow, the stock default
    reader:setSelectionColor()
    reader:onSaveSettings()
    eq(doc.data.highlight_color, "yellow", "the pick is written to the book")
    eq(doc.data.kobo_theme_highlight_picked, true, "and marked as a pick")
    Theme.set("palette", "teal")
    eq(reader.view.highlight.saved_color, "yellow", "a picked stock default does not follow a palette change")
    local again = book(doc.data)
    again:onReadSettings(again.ui.doc_settings)
    eq(again.view.highlight.saved_color, "yellow", "the pick is kept when the book opens again")
    local unmarked = book({ highlight_color = "yellow" })
    unmarked:onReadSettings(unmarked.ui.doc_settings)
    eq(unmarked.view.highlight.saved_color, "fern-teal", "an unmarked stock default follows the palette")
    reader.view.highlight.saved_color = "fern-teal" -- the reader picks the palette's entry
    reader:setSelectionColor()
    reader:onSaveSettings()
    check(doc.data.highlight_color == nil and doc.data.kobo_theme_highlight_picked == nil,
        "picking the palette's entry follows it again")
    Theme.set("palette", "sky")
    eq(reader.view.highlight.saved_color, "fern-sky", "and follows the next palette change")
    reader.view.highlight.saved_color = "blue"
    reader:setSelectionColor()
    Theme.set("highlight", false)
    reader:onSaveSettings()
    check(doc.data.highlight_color == "blue" and doc.data.kobo_theme_highlight_picked == true,
        "option off: a pick is written and marked as before")
    ReaderUI.instance = nil
    Theme.reset()
end

-- ── Theme & colors menu ─────────────────────────────────────────────────
-- What a change repaints: the panel always, the whole screen only when the
-- change alters something outside it (colored bars, toned shelves, Soft fill).
do
    local Base = {}
    function Base:extend(o)
        o = o or {}
        self.__index = self
        return setmetatable(o, self)
    end
    Base.new = Base.extend
    T.module("ui/widget/container/inputcontainer", Base:extend{})
    T.module("ui/widget/textboxwidget", Base:extend{})
    local function whole()
        local count = 0
        for _, refresh in ipairs(k.ui.refreshes) do if refresh.widget == "all" then count = count + 1 end end
        return count
    end
    local fills = {}
    local kit = setmetatable({
        u = function(n) return n end, token = function(c) return c end,
        fillRound = function(_, _, _, _, _, c) fills[#fills + 1] = hex(c) end,
        palette = function() return {} end,
    }, { __index = function() return function() end end })
    local Menu = T.patch("kobo-theme-menu")({ kit = kit, Row = Base:extend{} })
    local asked = {}
    local row = Menu.row(function(id) asked[#asked + 1] = id; return { id = id } end)
    local function find(list, text)
        for _, item in ipairs(list) do
            if item.text == text then return item end
        end
        error("no row " .. text)
    end
    local main = row.sub_item_table_func()
    eq(table.concat(asked, " "), "night_mode", "Night mode is the one native setting of Theme & colors")
    eq(main[1].text .. "|" .. main[1].id, "Night mode|night_mode", "and its buttons open the page")
    local apply = find(main, "Where colors apply").sub_item_table_func()
    for _, item in ipairs(main) do
        check(item.text ~= "Accent color", "Where colors apply is the sole accent editor")
    end
    for _, item in ipairs(main) do
        check(item.text ~= "Color rendering", "Screen is the sole color rendering editor")
    end
    local soft = find(find(main, "Number contrast").sub_item_table_func(), "Soft fill")
    local split = find(find(main, "Number contrast").sub_item_table_func(), "Split color")
    local intensity = find(main, "Intensity").sub_item_table_func()
    local refreshed = 0 -- how often the panel was asked to redraw itself
    local panel = { host = "reader", ui = { view = { footer_visible = true } }, item_table_stack = { main, apply } }
    function panel.refreshSoon() refreshed = refreshed + 1 end
    local function level(i) intensity[i + 1].kobo_widget(panel, 900).pick(Theme.levels[i].id) end
    -- After a tap on a checkbox or radio row the panel redraws itself, as stock's menu does. The Intensity row
    -- and Restore the default look have to ask for it.
    local tapped
    local function tap(item) tapped = item.checked_func ~= nil; item.callback(panel) end
    local function repaints(action, want, message)
        local before, panels = whole(), refreshed
        tapped = false
        action()
        eq(whole() - before, want and 1 or 0, message)
        eq(refreshed - panels, tapped and 0 or 1, message .. ": what asks the panel to redraw")
    end
    local panel_only = {
        { "accent", function() tap(find(apply, "Row and rail icons")) end },
        { "surfaces", function() tap(find(apply, "Tint the selected tab and cards")) end },
        { "background", function() tap(find(apply, "Tint menu and sheet backgrounds")) end },
        { "highlight", function() tap(find(apply, "Highlights follow the palette")) end },
        { "contrast boost", function() tap(find(apply, "Contrast boost")) end },
    }
    local function panelOnly(state)
        for _, change in ipairs(panel_only) do
            repaints(change[2], false, state .. ": " .. change[1] .. " repaints the panel only")
        end
    end

    -- Where colors apply counts what is colored on its page: four accents, surfaces and five more switches.
    local where = find(main, "Where colors apply")
    local function shown() return where.mandatory_func() end
    eq(shown(), "8 on", "every place is colored by default")
    store.kobo_theme_press = "off"
    Theme.invalidate()
    eq(shown(), "8 on", "a saved press highlight does not count")
    store.kobo_theme_press = nil
    tap(find(apply, "Row and rail icons"))
    eq(shown(), "7 on", "without the icons")
    tap(find(apply, "Tint the selected tab and cards"))
    eq(shown(), "6 on", "and without the soft surfaces")
    Theme.reset()
    eq(#apply, 10, "the combined page has ten switches")

    Theme.set("bars", false)
    Theme.set("shelves", false)
    panelOnly("opt-outs")
    repaints(function() level(3) end, false, "opt-outs: intensity, panel only")
    repaints(function() tap(find(main, "Restore the default look")) end, true, "restore turns bars and shelves back on")

    Theme.set("bars", false)
    repaints(function() tap(find(apply, "Color the top and bottom bars")) end, true, "bars on: whole screen")
    panelOnly("colored bars")
    repaints(function() level(3) end, true, "colored bars: intensity, whole screen")
    screen.night_mode = true
    Theme.invalidate()
    screen.night_mode = false
    Theme.invalidate()
    repaints(function() tap(find(main, "Restore the default look")) end, true, "colored bars: restore, whole screen")

    panel.ui.view.footer_visible = false
    repaints(function() level(3) end, false, "hidden reading footer: panel only")
    repaints(function() tap(find(apply, "Shelves follow the palette")) end, false, "shelves off in a book: panel only")
    panel.host = "home"
    repaints(function() tap(find(apply, "Shelves follow the palette")) end, true, "shelves on: whole screen")
    panel.host = "reader"
    panelOnly("toned shelves")
    Theme.reset()

    repaints(function() tap(soft) end, true, "Soft fill: whole screen")
    panelOnly("Soft fill")
    repaints(function() level(1) end, true, "Soft fill: intensity, whole screen")
    repaints(function() tap(split) end, true, "Split color: whole screen")
    Theme.reset()

    -- The reset acts at once and its Undo names it, and no page speaks of a press highlight.
    Theme.set("intensity", "medium")
    local restore = find(row.sub_item_table_func(), "Restore the default look")
    eq(restore.kobo_caption, nil, "Restore carries a caption again")
    tap(restore)
    eq(Theme.get("intensity"), "strong", "Restore does not give the default intensity")
    -- Every text of every page: the rows', and those of the notes and labels between them.
    local texts, notes = {}, 0
    local function read(page, title)
        for _, item in ipairs(page) do
            local widget = not item.kobo_caption and item.kobo_widget and item.kobo_widget(panel, 900)
            local note = widget and (widget.text or widget.note)
            if note then notes = notes + 1 end
            for _, text in ipairs({ item.text or "", item.kobo_caption or "", item.help_text or "", note or "" }) do
                if text ~= "" then texts[#texts + 1] = title .. ": " .. text end
            end
            if item.sub_item_table_func then read(item.sub_item_table_func(), item.text) end
        end
    end
    read(row.sub_item_table_func(), "Theme & colors")
    check(#texts >= 32 and notes >= 1, "the walk reads the pages, " .. #texts .. " texts and " .. notes .. " notes")
    for _, text in ipairs(texts) do
        check(not text:lower():find("press", 1, true), "a page promises a mark on a press: " .. text)
    end

    -- The Settings row shows the palette in use: the night palette at night.
    Theme.set("palette", "rose")
    Theme.set("night_palette", "teal")
    local function swatch()
        fills = {}
        row.kobo_swatch({}, 0, 0, 20)
        return fills[#fills]
    end
    eq(row.mandatory_func(), "Rose", "by day the row names the day palette")
    eq(swatch(), hex(Theme.tokens("rose", "strong").accent), "by day the swatch is the day palette")
    screen.night_mode = true
    Theme.invalidate()
    eq(row.mandatory_func(), "Teal", "at night the row names the night palette")
    eq(swatch(), hex(Theme.tokens("teal", "strong").accent), "at night the swatch is the night palette")
    screen.night_mode = false
    Theme.invalidate()
    Theme.reset()
    store.kobo_battery_contrast = nil
end

T.finish()
