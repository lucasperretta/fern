--[[
Menu search: a window over the panel that finds its rows while the reader types.

KoboMenuPanel.lua opens it through package.loaded.fern_panel_pages, from More
and from the Menu search gesture. Panel:search("") lists the rows of the open
panel, so a removed row is not found and a plugin's row is. A tap on a result,
or Enter for the first one, shows the page with that row through
Panel:openMenu; the row itself never runs from here.

Without this file the panel shows KOReader's own search windows.
]]
local BB = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local Screen = Device.screen
local floor, max, min = math.floor, math.max, math.min

local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local W = package.loaded.fern_window or dofile(dir .. "FernWindow.lua")

local Search = {}
Search.DELAY = 0.35 -- seconds without a letter before the list changes, as in Find in book
local MARGIN, TIGHT = 16, 8 -- between the window and the edges of its space, and the same over the keyboard

-- The drawing is 568 units across the short side.
local function px(units)
    return floor(units * min(Screen:getWidth(), Screen:getHeight()) / 568 + 0.5)
end

-- ── Comparing texts ─────────────────────────────────────────────────────
-- Letters without their accents, after lowercase.
local PLAIN = {}
for letter, accented in pairs{ a = "àáâãäåāăąǎạảấầẩẫậắằẳẵặ", c = "çćĉċč", d = "ďđ", e = "èéêëēĕėęěẹẻẽếềểễệ",
        g = "ĝğġģ", h = "ĥħ", i = "ìíîïĩīĭįıǐỉị", j = "ĵ", k = "ķ", l = "ĺļľł", n = "ñńņňǹ",
        o = "òóôõöøōŏőơǒọỏốồổỗộớờởỡợ", r = "ŕŗř", s = "śŝşšș", t = "ţťŧț", u = "ùúûüũūŭůűųưǔụủứừửữự",
        w = "ŵẁẃẅ", y = "ýÿŷỳỵỷỹ", z = "źżž",
        ["α"] = "ά", ["ε"] = "έ", ["η"] = "ή", ["ι"] = "ίϊΐ", ["ο"] = "ό", ["υ"] = "ύϋΰ", ["ω"] = "ώ", ["е"] = "ё" } do
    for char in accented:gmatch("[\194-\244][\128-\191]+") do PLAIN[char] = letter end
end
local function plain(text)
    return (require("ffi/utf8proc").lowercase(text):gsub("[\194-\244][\128-\191]+", PLAIN))
end

-- Without spaces and signs: "Wi-Fi" is also wifi. starts: where a word begins in it.
local function joined(text)
    local out, starts, length = {}, {}, 0
    for word in text:gsub("%p", " "):gsub("\226\128[\128-\191]", " "):gmatch("%S+") do
        out[#out + 1], starts[length + 1], length = word, true, length + #word
    end
    return table.concat(out), starts
end

-- Other words a row is found by: by its id, or by its name when it has none.
-- Controls Fern draws itself are no rows, so the row that opens them has their
-- names, and so have the rows whose page Panel:search doesn't build: every row
-- of that page, in the words of its owner. phase9/ms compares them with it.
local function rowsOf(others, names, translate)
    local all = { others }
    for i, name in ipairs(names) do all[i + 1] = (translate or _)(name):gsub("%%%d", "") end
    return table.concat(all, " ")
end
local function plugin(text) return (package.loaded.audiobook_gettext or _)(text) end
local function storyteller()
    local names = {}
    for _i, forms in pairs((package.loaded.fern_storyteller_account or {}).ROWS or {}) do
        for _j, form in ipairs(forms) do names[#names + 1] = form end
    end
    return rowsOf("account sign in log out reading position", names)
end
local function intensity()
    local names = { "colors theme strength" }
    for _i, level in ipairs((package.loaded.kobo_theme or {}).levels or {}) do names[#names + 1] = level.name end
    return table.concat(names, " ")
end
local WORDS = {
    about = "version credits contributors licenses open source",
    audiobook_bluetooth = function()
        return rowsOf("headphones headset earbuds speaker audio pair connect forget", {
            "Turn Bluetooth on", "Turn Bluetooth off", "Auto-enable for read-along", "Scan for devices…",
            "Scanning for devices…", "No devices found", "Bluetooth unavailable", "Headset media buttons",
            "Disconnect alert", "Off", "15 s", "30 s", "60 s", "Background Bluetooth wake trial" }, plugin)
    end,
    battery_statistics = "battery charge charging time left history awake sleeping",
    collections = "favorites new collection connected folders",
    document_auto_save = "auto save metadata",
    document_metadata_location = "metadata sdr files",
    font_ui_fallbacks = "ui additional fonts missing characters",
    frontlight = table.concat({ _("Brightness"), _("Warmth"), "frontlight backlight" }, " "),
    fulltext_search = "find in book words",
    history = "history last opened files",
    library_grid_layout = table.concat({ _("Cover grid layout"), _("Portrait"), _("Landscape"),
        "library covers orientation" }, " "),
    news_downloader = rowsOf("rss atom articles", { "Go to news folder", "Sync news feeds", "Edit news feeds",
        "Settings", "Set download folder", "Never download images", "Delete all downloaded items", "About" }),
    night_mode = "light dark theme colors appearance",
    open_last_document = "last document book",
    screen_rotation = "rotate orbit orientation portrait landscape turn",
    storyteller_sync = storyteller,
    table_of_contents = "table of contents",
    [_("Audiobookshelf")] = function()
        return rowsOf("account login server url", { "Server: not configured", "Server: %1 (connected)",
            "Server: %1 (not logged in)", "Sync progress now", "Log in…", "Browse libraries…",
            "Downloaded items (none)", "Downloaded items (%1)", "Continue listening", "Log out",
            "Cache size: %1" }, plugin)
    end,
    [_("Fit")] = "zoom page fit full width height",
    [_("Size")] = "text size font size",
    [_("Intensity")] = intensity,
    [_("Intensity for Light only")] = intensity,
    [_("Intensity for Night only")] = intensity,
    [_("Margins")] = "page setup side horizontal",
    [_("Narration highlight")] = "narration audio",
    [_("Playback speed")] = "narration audio quick speeds list faster slower",
    [_("Player opens as")] = "minified bottom player",
    [_("Reflow the text")] = "text wrap",
    [_("Rotation for this book")] = "rotate orbit orientation portrait landscape",
    [_("Sleep screen cover")] = table.concat({ "screensaver", _("Cropping"), _("Match Home"), _("Always crop"),
        _("Never crop"), _("Around the cover"), "black white color blurred dimmed stretched mirrored edges fade",
        _("Cover shadow"), _("Blend sides"), _("Blur"), _("Always crop this book"), _("AI sides"), _("AI whole cover"), _("AI setup"),
        _("API key"), _("Address"), _("Model"), _("Quality"), _("Check the result"), _("Checked by"),
        _("Instructions") }, " "),
    [_("Storage")] = "free space available used downloads remove download largest books temporary copies",
    [_("Storyteller")] = storyteller,
    [_("Theme & colors")] = function()
        local theme = package.loaded.kobo_theme
        local names = { "palette", _("Palette"), _("Add a color"), _("Edit color"), "light night" }
        for _i, id in ipairs(theme and theme.grid and theme.grid() or {}) do
            names[#names + 1] = theme.palettes[id].name
        end
        return table.concat(names, " ")
    end,
    [_("Zoom to")] = "zoom mode page content columns rows manual",
}

-- ── Finding rows ────────────────────────────────────────────────────────
-- Every category and row of the panel, in its order.
local function entriesOf(panel)
    local entries = {}
    local function add(name, path, trail, words, glyph, row)
        if type(words) == "function" then words = words() end
        local entry = { name = name, path = path, trail = trail, glyph = glyph, off = row and row.off,
            choice = row and row.choice, order = #entries, plain = plain(name), words = plain(words) }
        entry.all = entry.plain .. " " .. plain(trail) .. " " .. entry.words
        entry.joined, entry.starts = joined(entry.all)
        entries[#entries + 1] = entry
    end
    local results, at = panel:search(""), 1
    for i, tab in ipairs(panel.tab_item_table) do
        add(tab.kobo_caption or "", tostring(i), "", "", tab.kobo_icon)
        while results[at] and tonumber(results[at][3]:match("^%d+")) == i do
            local name, _icon, path, crumbs = unpack(results[at], 1, 4)
            local row = panel.searched_rows[path]
            if row.id ~= "search_menu" then
                -- Its last step is the row itself.
                local trail = crumbs:sub(1, -#("\n→ " .. name) - 1):gsub("\n→ ", " › ")
                add(name, path, trail, WORDS[row.id] or WORDS[name] or "", row.glyph, row)
            end
            at = at + 1
        end
    end
    return entries
end

-- Where a row has the text without its spaces and signs, from the start of a
-- word. Shorter texts would match by chance: "toc" is no "to current".
local function joinedAt(entry, text)
    local at = #text:gsub("[\128-\191]", "") >= 4 and entry.joined:find(text, 1, true)
    while at and not entry.starts[at] do at = entry.joined:find(text, at + 1, true) end
    return at
end

-- Rows with every typed word in their name, path or other words. A name that
-- is the text comes first, then names that start with it and those that
-- contain it. The choices of a setting, such as Off, come after the settings.
local function filter(entries, text)
    text = plain(text):match("^%s*(.-)%s*$")
    local whole, words = joined(text), {}
    for word in text:gmatch("%S+") do words[#words + 1] = { word, (joined(word)) } end
    local function rank(entry)
        if entry.plain == text then return entry.choice and -1 or -2 end
        if entry.choice and text ~= "" then return 3 end
        if entry.plain:sub(1, #text) == text or entry.words:sub(1, #text) == text
            or joinedAt(entry, whole) == 1 then return 0 end
        return entry.plain:find(text, 1, true) and 1 or 2
    end
    local hits = {}
    for _i, entry in ipairs(entries) do
        local all = true
        for _j, word in ipairs(words) do
            if not (entry.all:find(word[1], 1, true) or joinedAt(entry, word[2])) then all = false break end
        end
        if all then
            hits[#hits + 1] = entry
            entry.rank = rank(entry)
        end
    end
    table.sort(hits, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        return a.order < b.order
    end)
    return hits
end

-- ── The window ──────────────────────────────────────────────────────────
-- The field's ink over the paper: InputText paints itself on white.
local function paintInk(bb, input, x, y, ink, rgb)
    local size = input:getSize()
    local mask = BB.new(x + size.w, y + size.h, BB.TYPE_BB8)
    mask:fill(BB.COLOR_WHITE)
    input:paintTo(mask, x, y)
    mask:invertRect(x, y, size.w, size.h)
    local blit = rgb and bb.colorblitFromRGB32 or bb.colorblitFrom
    blit(bb, mask, x, y, x, y, size.w, size.h, ink)
    mask:free()
end

local function usesOnScreenKeyboard()
    return not ((Device:hasKeyboard() or Device:hasScreenKB())
        and G_reader_settings:nilOrFalse("virtual_keyboard_enabled"))
end

local resume -- what a rotation interrupted: { ui, query, tab }

function Search.open(panel)
    if panel.menu_search then return true end
    local query = ""
    if resume and resume.ui == panel.ui then
        query = resume.query
        if panel.tab_item_table[resume.tab] then panel:switchMenuTab(resume.tab) end
    end
    local entries -- once the window is there
    local hits = {}
    local width = floor(Screen:getWidth() * 0.9 + 0.5)
    local win, input, field_y, waiting

    local function keyboardHeight()
        local size = input:isKeyboardVisible() and input:getKeyboardDimen()
        return size and size.h or 0
    end

    -- Lays the window out again. top: the first line that changed, when
    -- everything above it stayed.
    local function redraw(top)
        if win.closed then return end
        local old = win.dimen
        win:layout()
        local new = win.dimen
        local uncovers = new.y > old.y or new.y + new.h < old.y + old.h
        local region = old:combine(new)
        if top and new.y == old.y then
            region.h = region.y + region.h - (new.y + top)
            region.y = new.y + top
        end
        UIManager:setDirty(uncovers and "all" or win, "ui", region)
    end

    -- The window shows first: a plugin's submenu can take its time.
    local function fill()
        if win.closed or entries then return end
        entries, query = entriesOf(panel), input:getText()
        hits = filter(entries, query)
        redraw(field_y)
    end

    local function apply()
        if waiting then UIManager:unschedule(waiting) end
        waiting = nil
        fill()
        if win.closed or input:getText() == query then return end
        query = input:getText()
        local before, found = hits, filter(entries, query)
        hits = found
        local same = #before == #found
        for i = 1, same and #found or 0 do same = same and before[i] == found[i] end
        if not same then redraw(field_y) end
    end

    local function choose(entry)
        if win.closed then return end
        win:close("primary")
        if not entry.path:find(".", 1, true) then
            local i = tonumber(entry.path)
            -- As a tap on the rail.
            if panel.tab_item_table[i].kobo_key ~= "text" or not panel:openPage("layout") then
                panel:switchMenuTab(i)
            end
        elseif not panel:openMenu(entry.path) and not panel.closed then
            -- The menu changed since the list was made: show the list again.
            resume = { ui = panel.ui, query = query, tab = panel.cur_tab }
            Search.open(panel)
            resume = nil
        end
    end

    local function showKeyboard()
        if win.closed or not usesOnScreenKeyboard() or input:isKeyboardVisible() then return end
        input:onShowKeyboard()
        redraw()
    end

    -- The rows that fit into room, and the line under them.
    local function list(self, x, y, inner, room, tight)
        if not entries then return 0 end
        local small, pad, icon, gap = px(13), px(4), px(21), px(12)
        local text_x = x + pad + icon + gap
        local text_w = inner - 2 * pad - icon - gap
        local most = Screen:getWidth() > Screen:getHeight() and 6 or 10
        local rows, used = {}, 0
        local line_pad = tight and #hits > 0 and px(4) or px(8)
        local function hint(count)
            local text = count > 0 and T(_("%1 more. Keep typing to narrow the list."), count)
                or panel.host == "home" and _("No matches on Home. Settings of a book are found from an open book.")
                or _("No matches.")
            local box = self:box(text, small, inner, { fg = "muted" })
            return box, box:getSize().h + 2 * line_pad
        end
        local function drop()
            local row = table.remove(rows)
            row.name:free()
            if row.trail then row.trail:free() end
            used = used - row.h
        end
        local first_room = room - (#hits > 1 and px(13) + 3 * line_pad or 0)
        local i, cut = 1, 3
        while i <= min(most, #hits) do
            local entry = hits[i]
            -- A label can take three lines, longer ones are cut there. The first
            -- row is always shown, with shorter labels if need be.
            local function box(text, size, fg)
                local whole = self:box(text, size, text_w, { fg = fg })
                if whole:getAllLineCount() <= cut then return whole end
                local height = cut * whole:getLineHeight()
                whole:free()
                return self:box(text, size, text_w, { fg = fg, height = height })
            end
            local row = { entry = entry, name = box(entry.name, px(16), entry.off and "disabled" or "ink"),
                trail = entry.trail ~= "" and box(entry.trail, small, "muted") or nil }
            row.text_h = row.name:getSize().h + (row.trail and row.trail:getSize().h or 0)
            row.h = max(px(50), row.text_h + 2 * pad)
            rows[i], used = row, used + row.h
            if i == 1 and used > first_room and cut > 1 then
                drop()
                cut = cut - 1
            elseif used > room then drop() break
            else i, cut = i + 1, 3 end
        end
        local line, line_h
        while #hits == 0 or #rows < #hits do
            line, line_h = hint(#hits - #rows)
            if #rows == 0 or used + line_h <= room then break end
            line:free()
            line = nil
            drop()
        end
        for i, row in ipairs(rows) do
            local top = y + floor((row.h - row.text_h) / 2)
            if row.entry.glyph then
                self:icon(dir .. "kobo-menu-icons/ink/" .. row.entry.glyph .. ".svg", icon, x + pad,
                    y + floor((row.h - icon) / 2), row.entry.off and "disabled" or "icon")
            end
            self:place(row.name, text_x, top)
            if row.trail then self:place(row.trail, text_x, top + row.name:getSize().h) end
            self:rect(x, y + row.h - max(1, px(1)), inner, max(1, px(1)), "rule")
            local function run() choose(row.entry) end
            self:target("result" .. i, x, y, inner, row.h, run, nil, run)
            y = y + row.h
        end
        if line then
            self:place(line, x, y + line_pad)
            used = used + line_h
        end
        return used
    end

    local m = W.metrics()
    input = require("ui/widget/inputtext"):new{
        text = query, hint = panel.host == "home" and _("Search settings on Home") or _("Search settings in this book"),
        face = Font:getFace("cfont", max(8, floor(px(16) * 100 / Screen:scaleBySize(100) + 0.5))),
        width = width - 2 * (m.edge + m.inset) - 2 * px(11), height = px(26),
        padding = 0, margin = 0, bordersize = 0, scroll = true, focused = true,
        parent = {}, -- the window, once it is there
        enter_callback = function() -- 0.3 s after the key, so the window can be closed by then
            apply()
            if hits[1] then choose(hits[1]) end
        end,
    }
    win = W.frame{ title = _("Menu search"), width = width,
        buildBody = function(self, x, y, inner)
            local height = px(46)
            field_y = y + px(12)
            self:rect(x, field_y, inner, height, "step", px(6), max(1, px(1.5)))
            -- The window frees what it drew at each layout; the field stays.
            self:place({ getSize = function() return input:getSize() end, paintTo = function(_self, bb, left, top)
                paintInk(bb, input, left, top, self:color("ink"), self.rgb)
            end }, x + px(11), field_y + (height - input:getLineHeight()) / 2)
            self:target("field", x, field_y, inner, height, showKeyboard)
            local rows_y = field_y + height + px(4)
            -- Over the keyboard each unit counts: two rows fit in landscape.
            local keyboard = keyboardHeight()
            local tight = keyboard > 0
            local room = Screen:getHeight() - keyboard - 2 * (tight and TIGHT or MARGIN) - m.edge - rows_y
            local foot = px(14)
            local used = list(self, x, rows_y, inner, tight and room or room - foot, tight)
            return rows_y + used + max(0, min(foot, room - used)) - y
        end,
        onClose = function()
            if waiting then UIManager:unschedule(waiting) end
            waiting = nil
            input:onCloseKeyboard()
            input:onCloseWidget()
            panel.menu_search, panel.onCloseWidget = nil, nil
        end }

    -- Over the keyboard the window starts at the top, so the field stays
    -- where it is while the list gets shorter.
    local layout = win.layout
    function win:layout()
        layout(self)
        self.keyboard_h = keyboardHeight()
        self.dimen.y = self.keyboard_h > 0 and TIGHT or max(MARGIN, floor((Screen:getHeight() - self.dimen.h) / 2))
        self:control("close").run = function() self:close("cancel") end
    end
    -- Another keyboard language can have another height.
    function win.changed() return win.keyboard_h ~= keyboardHeight() end
    function win:onKeyboardHeightChanged() redraw() end
    -- Outside the window, and the page buttons: first the keyboard goes, which
    -- leaves room for more results, then the window.
    function win:onBack()
        if self.closed then return true end
        if keyboardHeight() == 0 then return self:close("cancel") end
        input:onCloseKeyboard()
        redraw()
        return true
    end
    function win:handleEvent(event)
        local gesture = event.handler == "onGesture" and event.args[1]
        local typed = (event.handler == "onKeyPress" or event.handler == "onTextInput") and Device:hasKeyboard()
        if gesture or typed then
            local before = keyboardHeight()
            local taken = input:handleEvent(event)
            if not self.closed and keyboardHeight() ~= before then redraw() end
            if taken then return true end
            -- Between two keys.
            if gesture and gesture.pos.y >= Screen:getHeight() - keyboardHeight() then return true end
        end
        return getmetatable(self).handleEvent(self, event)
    end
    win.is_always_active = true -- also gets the taps beside the keyboard, which is over it

    -- The window goes with its panel. A rotation closes the panel under it:
    -- open both again as they were.
    function panel:onCloseWidget(...)
        local ui, tab = self.ui, self.cur_tab
        query = input:getText()
        win:close()
        if self.reflow_close then
            UIManager:nextTick(function()
                if not (UIManager:isWidgetShown(ui) and ui.menu and ui.menu.onMenuSearch) or ui._kobo_panel then return end
                resume = { ui = ui, query = query, tab = tab }
                ui.menu:onMenuSearch()
                resume = nil
            end)
        end
        return self:onCloseWidget(...)
    end

    panel.menu_search = win
    input.parent = win
    input:initTextBox(query)
    -- From here on an edit changes the list, one refresh for each pause.
    function input.edit_callback()
        if waiting then UIManager:unschedule(waiting) end
        waiting = apply
        UIManager:scheduleIn(Search.DELAY, apply)
    end
    UIManager:show(win)
    if usesOnScreenKeyboard() then input:onShowKeyboard() end
    redraw()
    UIManager:tickAfterNext(fill)
    return true
end

package.loaded.fern_panel_pages = package.loaded.fern_panel_pages or {}
package.loaded.fern_panel_pages.search = Search
return Search
