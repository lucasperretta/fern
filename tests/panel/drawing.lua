-- run-host:
-- covers: patches/FernHills.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernStorytellerAccount.lua
-- covers: patches/KoboAbout.lua patches/KoboPressFeedback.lua patches/KoboSettingsGlyphs.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua patches/kobo-menu-plan.lua
-- covers: patches/kobo-theme-menu.lua settings/filemanager_menu_order.lua
-- covers: settings/reader_menu_order.lua
-- covers: patches/FernStorage.lua patches/FernMenuSearch.lua
-- covers: patches/FernNumber.lua patches/FernTextPage.lua
-- covers: patches/FernBookLink.lua patches/FernExtensions.lua patches/FernLanguageTools.lua
-- covers: patches/FernRoundedCorners.lua
-- tier: everyday
-- What the panel draws and repaints: refresh areas, press feedback, glyphs, the pager, covers and the
-- work done for each opening.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local env = T.use("panel")
local check, UI, Event, Geom, ges, top = T.check, env.UI, env.Event, env.Geom, env.ges, env.top
local H = env.hosts()
local newHome, newReader = H.home_window, H.reader
T.patch("2-kobo-menu-panel")
local api = package.loaded.kobo_menu_panel
local W, SH = 1264, 1680
local function dirtyCount(mode)
    local n = 0
    for _, d in ipairs(UI.dirty) do if d.mode == mode then n = n + 1 end end
    return n
end
local function byId(list, id)
    for _, item in ipairs(list) do if item.menu_item_id == id then return item end end
end
local function byText(list, text)
    for _, item in ipairs(list) do if env.text(item) == text then return item end end
end
local function texts(list)
    local out = {}
    for _, item in ipairs(list) do out[#out + 1] = env.text(item) or (item.kobo_widget and "(note)") or "?" end
    return table.concat(out, " | ")
end
local bb, rowNamed = env.canvas, env.rowNamed
local function paintShown(panel) panel.show_parent:paintTo(bb, 0, 0) end
local books = T.folder()
local function book(name)
    local path = books .. "/" .. name .. ".epub"
    assert(io.open(path, "a")):close()
    return path
end
local Kobo = T.patch("KoboMenuPanel")

do
    local chrome = package.loaded.kobo_reader_chrome
    chrome.hasHomeStatusBar = function() return true end
    local home = newHome()
    api.show("home", home, home.menu)
    home._kobo_panel:switchMenuTab(1)
    home._kobo_panel:closeMenu()
    UI.dirty = {}
    api.show("home", home, home.menu)
    local panel = home._kobo_panel
    local open = UI.dirty[#UI.dirty]
    check(UI.dirty[1].widget == home and UI.dirty[1].mode == nil,
        "opening marks the Home window for paint without a separate refresh")
    check(open.mode == "flashui" and open.region.y == 0, "opening refreshes the Home status bar with the panel")
    local more
    for _, part in ipairs(panel.parts.rail) do
        if part.widget.caption_text == "More" then
            more = part.widget.glyph.file or part.widget.icon_name
        end
    end
    check(more == "ellipsis" or more and more:match("/ellipsis%.svg$"),
        "More uses three dots on the panel rail")
    local theme = package.loaded.kobo_theme
    local surfaces = theme.get("surfaces")
    theme.set("surfaces", not surfaces)
    UI.dirty = {}
    panel:updateItems()
    local restyle = UI.dirty[#UI.dirty]
    check(UI.dirty[1].widget == home and restyle.mode == "ui" and restyle.region.y == 0,
        "changing the rail colors repaints the attached Home status bar")
    theme.set("surfaces", surfaces)
    UI.dirty = {}
    panel:closeMenu()
    local close = UI.dirty[#UI.dirty]
    check(close.mode == "flashui" and close.region.y == 0, "closing refreshes the Home status bar with the panel")
    chrome.hasHomeStatusBar = nil
end

do
    -- Open flashes once (is_fresh survives init) and, in a book, covers the
    -- status-bar strip the container paints; close covers it too.
    local reader = newReader()
    UI.dirty = {}
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    local open = UI.dirty[1]
    check(#UI.dirty == 1 and open.mode == "flashui", "reader open is one flashui refresh, got "
        .. tostring(open and open.mode) .. " x" .. #UI.dirty)
    check(open and open.widget == panel.show_parent, "reader open refresh targets the shown container")
    check(open and open.region.y == 0 and open.region.y + open.region.h >= panel.top + panel.dimen.h,
        "reader open refresh includes the status-bar strip")
    UI.dirty = {}
    panel:switchMenuTab(2)
    check(#UI.dirty == 1 and UI.dirty[1].mode == "ui" and UI.dirty[1].region.y == panel.top,
        "a later rebuild is a ui refresh of the panel only")
    UI.dirty = {}
    panel:closeMenu()
    local close = UI.dirty[#UI.dirty]
    check(close and close.mode == "flashui" and close.region.y == 0
        and close.region.h >= panel.top + panel.dimen.h, "reader close refresh includes the status-bar strip")
end

do
    -- Settings opens like Library: just the panel area, with no status strip in its regions.
    local fm = newHome()
    api.show("home", fm, fm.menu)
    fm._kobo_panel:switchMenuTab(2)
    fm._kobo_panel:closeMenu()
    UI.dirty = {}
    api.show("home", fm, fm.menu)
    check(#UI.dirty == 1 and UI.dirty[1].mode == "flashui" and UI.dirty[1].region.y == fm._kobo_panel.top,
        "opening directly on Settings is one flashui refresh of the panel")
    fm._kobo_panel:switchMenuTab(1)
    fm._kobo_panel:closeMenu()
    UI.dirty = {}
    api.show("home", fm, fm.menu)
    local panel = fm._kobo_panel
    check(#UI.dirty == 1 and UI.dirty[1].mode == "flashui" and UI.dirty[1].region.y == panel.top,
        "home open is one flashui refresh of the panel")
    UI.dirty = {}
    panel:closeMenu()
    check(UI.dirty[1] and UI.dirty[1].region.y == panel.top, "home close refreshes the panel area")
end

do
    -- No close flash while the host is being replaced (stock TouchMenu).
    local reader = newReader()
    api.show("reader", reader, reader.menu)
    reader.tearing_down = true
    UI.dirty = {}
    reader:onClose()
    check(dirtyCount("flashui") == 0, "no close flash while the reader tears down")
end

do
    -- A touch and a hold through the real container mark nothing and refresh nothing.
    local fm = newHome()
    api.show("home", fm, fm.menu)
    local panel = fm._kobo_panel
    panel:switchMenuTab(1)
    paintShown(panel)
    local row = rowNamed(panel, "Recently opened")
    check(row ~= nil, "Recently opened row painted")
    local d = row.dimen
    local pos = { x = d.x + 20, y = d.y + 10 }
    UI.dirty = {}
    UI:sendEvent(Event:new("Gesture", ges("touch", pos.x, pos.y)))
    check(#UI.dirty == 0 and #UI:scheduled() == 0, "a touch on a row refreshes nothing and waits for nothing")
    UI:sendEvent(Event:new("Gesture", ges("tap", pos.x, pos.y)))
    if fm._kobo_panel then fm._kobo_panel:closeMenu() end
    check(#UI:scheduled() == 0, "nothing is left scheduled after close")
end

do
    -- Checkbox rows: a tap on the drawn box reaches checkmark_callback, a tap
    -- on the label the item callback (stock TouchMenu).
    UI:reset()
    local calls = {}
    local item = { text = "Font family fonts", checked_func = function() return false end, keep_menu_open = true,
        callback = function() calls[#calls + 1] = "callback" end,
        checkmark_callback = function() calls[#calls + 1] = "checkmark" end }
    local container = env.WidgetContainer:new{ dimen = Geom:new{ w = W, h = SH } }
    local panel = T.patch("KoboMenuPanel").Panel:new{ host = "reader", top = 129, show_parent = container,
        tab_item_table = { { kobo_caption = "T", kobo_icon = "type", item } }, not_shown = true }
    panel.not_shown = nil
    container[1] = panel
    UI:show(container)
    panel:onShow()
    panel:updateItems(1)
    panel:paintTo(bb, 0, 0)
    local row = rowNamed(panel, "Font family fonts")
    local d = row.dimen
    panel:handleEvent(Event:new("Gesture", ges("tap", d.x + d.w - 5, d.y + math.floor(d.h / 2))))
    panel:paintTo(bb, 0, 0)
    row = rowNamed(panel, "Font family fonts")
    d = row.dimen
    panel:handleEvent(Event:new("Gesture", ges("tap", d.x + 30, d.y + math.floor(d.h / 2))))
    check(calls[1] == "checkmark" and calls[2] == "callback",
        "checkbox tap reaches checkmark_callback, label tap the callback: " .. table.concat(calls, ","))
    UI:close(container)
end

do
    -- Glyphs: radio choices show only the ✓ of the chosen row (no empty box);
    -- with color rendering off (this environment) green glyphs use the ink set.
    UI:reset()
    local function glyphs(row)
        local files = {}
        for _, part in ipairs(row.parts) do
            local file = part.widget.file
            if file then files[#files + 1] = file:match("([^/]+/[^/]+)%.svg$") end
        end
        return table.concat(files, ",")
    end
    local tab = { kobo_caption = "T", kobo_icon = "type",
        { text = "Chosen", radio = true, checked_func = function() return true end, callback = function() end },
        { text = "Other", radio = true, checked_func = function() return false end, callback = function() end },
        { text = "Toggle", checked_func = function() return false end, callback = function() end },
    }
    local panel = T.patch("KoboMenuPanel").Panel:new{ host = "home", top = 129,
        tab_item_table = { tab }, not_shown = true }
    panel.not_shown = nil
    UI:show(panel)
    panel:updateItems(1)
    check(glyphs(rowNamed(panel, "Chosen")) == "ink/check", "chosen radio shows ✓: " .. glyphs(rowNamed(panel, "Chosen")))
    check(glyphs(rowNamed(panel, "Other")) == "", "unchosen radio shows nothing: " .. glyphs(rowNamed(panel, "Other")))
    check(glyphs(rowNamed(panel, "Toggle")):match("ink/box$") ~= nil, "unchecked toggle shows an empty box: "
        .. glyphs(rowNamed(panel, "Toggle")))
    tab.kobo_key = "settings"
    panel:updateItems(1)
    check(glyphs(rowNamed(panel, "Chosen")) == "ink/setting,ink/check",
        "selected Settings choices keep the check beside a leading icon")
    check(glyphs(rowNamed(panel, "Other")) == "ink/setting",
        "unselected Settings choices also show a leading icon")
    check(glyphs(rowNamed(panel, "Toggle")) == "ink/setting,ink/box",
        "Settings switches keep their checkbox beside a leading icon")
    UI:close(panel)
end

do
    -- The approved icon changes follow Settings destinations through Back,
    -- menu search and rebuilt lists. The same native row can open elsewhere.
    local gettext = package.loaded.gettext
    package.loaded.gettext = setmetatable({}, { __call = function(_, message)
        if message == "Highlight prompt: %1" then return "[%1] Meldung" end
        return message
    end, __index = gettext })
    local Kobo = T.patch("KoboMenuPanel")
    package.loaded.gettext = gettext
    local setting, changed = "aus", 0
    local function prompt()
        return { text_func = function() return "[" .. setting .. "] Meldung" end,
            kobo_icon = "sun", checked_func = function() return false end,
            callback = function(menu)
                changed = changed + 1
                setting = "an"
                menu.item_table = { prompt() }
            end }
    end
    local child = { prompt() }
    local hold = { id = "long_press", text = "Lokales Menü", sub_item_table_func = function() return child end }
    local more = Kobo.tab("more", "More", "ellipsis", "More", { hold })
    local readings = { text = "Lesen", kobo_destination = "Settings › Reading", sub_item_table = { hold } }
    local grid = { id = "library_grid_layout", text = "Cover grid layout", sub_item_table = {
        { text = "Crop tolerance", kobo_icon = "book",
            kobo_stepper = { value = function() return "12%" end, step = function() end } },
    } }
    grid.sub_item_table[1].kobo_widget = function(panel, width)
        return Kobo.Row:new{ panel = panel, width = width, height = panel.row_h, item = grid.sub_item_table[1] }
    end
    local library = { text = "Library", kobo_destination = "Settings › Library", sub_item_table = { grid } }
    local function icons(panel)
        for _, widget in ipairs(panel.widgets) do
            if widget.item and widget.parts then
                local found = {}
                for _, part in ipairs(widget.parts) do
                    if part.widget.file then found[#found + 1] = part.widget.file:match("([^/]+)%.svg$") end
                end
                return table.concat(found, ",")
            end
        end
    end
    for _, spec in ipairs{ { "home" }, { "reader", "cre" }, { "reader", "kopt" } } do
        UI:reset()
        local host, kind = unpack(spec)
        local top_row = kind and readings or library
        local tab = Kobo.tab("settings", "Settings", "gear", "Settings", { top_row })
        local panel = Kobo.Panel:new{ host = host, ui = kind and env.document(kind) or {}, top = 129,
            tab_item_table = { tab, more }, not_shown = true }
        panel.not_shown = nil
        UI:show(panel)
        check(panel:openMenu(("1."):rep(4):sub(1, -2)), host .. ": search opens the owning list")
        check(icons(panel) == (kind and "note,box" or "crop,plus,minus"),
            (kind or host) .. ": approved leading icon and existing controls: " .. tostring(icons(panel)))
        if kind then
            check(panel.item_table == child, "Settings uses the native returned list")
            local previous = changed
            panel:onMenuSelect(panel.item_table[1])
            check(changed == previous + 1 and panel.item_table ~= child and icons(panel) == "note,box",
                kind .. ": native callback changes value and recreates its row with the same icon")
            panel:backToUpperMenu()
            check(icons(panel) == "tap,arrow", kind .. ": Back restores the owning Settings page")
        end
        check(panel:openMenu("2.1.1") and icons(panel) == "sun,box",
            (kind or host) .. ": the shared native list keeps its icon from More")
        UI:close(panel)
    end
end

do
    -- Pager targets: each arrow's target runs from its
    -- row end to the count, as on the reader sheets and the picker; the glyph
    -- and its press chip stay in the design's 44 px slot, 40 px from center.
    local function u(n) return math.floor(n * W / 568 + 0.5) end
    local stub_bb = env.canvas
    local fm = newHome()
    fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south")))
    local panel = fm._kobo_panel
    local function arrows()
        panel:paintTo(stub_bb, 0, 0)
        local prev, next_
        for _, widget in ipairs(panel.widgets) do
            if widget.pager_label == "‹ Previous" then prev = widget end
            if widget.pager_label == "Next ›" then next_ = widget end
        end
        return prev, next_
    end
    local long = {}
    for i = 1, 40 do long[i] = { text = "Row " .. i, callback = function() end } end
    panel:onMenuSelect({ text = "Long list", sub_item_table = long })
    local found = (panel.page_num or 1) > 1
    check(found, "a long list has pages")
    if found then
        panel:onGotoPage(1)
        local prev, next_ = arrows()
        check(prev and next_, "the pager shows both arrows")
        if prev and next_ then
            check(prev.disabled and not next_.disabled, "Previous disabled on the first page")
            check(prev.dimen.w >= u(44) and next_.dimen.w >= u(44), "wide targets")
            check(prev.dimen.x + prev.dimen.w <= next_.dimen.x, "separate targets")
            local cy = prev.dimen.y + math.floor(prev.dimen.h / 2)
            panel:handleEvent(Event:new("Gesture", ges("tap", prev.dimen.x + 2, cy)))
            UI:runTicks()
            check(panel.page == 1, "Previous cannot wrap")
            panel:handleEvent(Event:new("Gesture", ges("tap", next_.dimen.x + next_.dimen.w - 2, cy)))
            UI:runTicks()
            check(panel.page == 2, "Next reaches page two")
            local p2, n2 = arrows()
            check(n2.dimen.y == next_.dimen.y and p2.dimen.y == prev.dimen.y, "pager stays level")
            panel:handleEvent(Event:new("Gesture", ges("tap", p2.dimen.x + 2, cy)))
            UI:runTicks()
            check(panel.page == 1, "Previous returns to page one")
        end
    end
    panel:switchMenuTab(1) -- the panel opens again on the category last used
    panel:closeMenu()
end

-- ── item.idx, as stock TouchMenu sets it ─────────────────────────────────
do
    local reader = newReader("cre")
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    panel:switchMenuTab(4)
    local list = panel.item_table
    local ok = #list > 2
    for i, item in ipairs(list) do if item.idx ~= i then ok = false end end
    check(ok, "every row has idx = its place in item_table")
    -- What presets.lua and the text editor plugin do on delete.
    local second, third = list[2], list[3]
    table.remove(panel.item_table, second.idx)
    panel:updateItems()
    check(panel.item_table[2] == third and third.idx == 2, "removing item_table[item.idx] removes that row")
    panel:closeMenu()
end

-- ── Hold on a disabled row ───────────────────────────────────────────────
do
    UI:reset()
    local held, helped = 0, 0
    local InfoMessage = package.loaded["ui/widget/infomessage"]
    local info_new = InfoMessage.new
    function InfoMessage:new(o) helped = helped + 1; return info_new(self, o) end
    local Window = T.patch("FernWindow")
    local notice = Window.notice
    function Window.notice(spec) helped = helped + 1; return notice(spec) end
    local allowed = { text = "Allowed", enabled = false, allow_hold_when_disabled = true,
        hold_callback = function() held = held + 1 end, callback = function() end }
    local plain = { text = "Plain", enabled = false, help_text = "Why", hold_callback = function() held = held + 100 end,
        callback = function() end }
    local tabs = { Kobo.tab("t", "T", "type", "T", { allowed, plain }) }
    local panel = Kobo.Panel:new{ host = "reader", ui = {}, top = 129, tab_item_table = tabs }
    UI:show(panel)
    local rows = {}
    for _, widget in ipairs(panel.widgets) do if widget.item then rows[widget.item] = widget end end
    local function has_disabled_mark(row)
        for _, part in ipairs(row.parts) do
            if part.widget and tostring(part.widget.file):match("/muted/minus%-off%.svg$") then return true end
        end
        return false
    end
    check(has_disabled_mark(rows[allowed]) and has_disabled_mark(rows[plain]),
        "disabled text-only rows have a visible mark beside the label")
    rows[allowed]._painted, rows[plain]._painted = true, true
    rows[allowed]:onHoldSelect()
    check(held == 1 and helped == 0, "hold on a disabled row that allows it runs its hold")
    rows[plain]:onHoldSelect()
    check(held == 1 and helped == 1, "hold on another disabled row shows its help only")
    InfoMessage.new, Window.notice = info_new, notice
    -- Option rows allow it where the bottom dialog's option name does.
    local reader = newReader("kopt")
    local item = Kobo.optionItem(function() return nil end, reader, "trim_page")
    check(item.allow_hold_when_disabled == true, "an option with a name hold allows it while disabled")
end

-- ── The cover cache follows custom covers and metadata ───────────────────
do
    UI:reset()
    local lfs = package.loaded["libs/libkoreader-lfs"]
    local attributes = lfs.attributes
    local book = book("one")
    local mtimes = { [book] = 100 }
    lfs.attributes = function(path, field)
        if field == "modification" then return mtimes[path] end
        return attributes(path, field)
    end
    local custom, metadata
    local authors = "A"
    package.loaded.docsettings = {
        findCustomCoverFile = function() return custom end,
        findCustomMetadataFile = function() return metadata end,
    }
    local calls, bbs = 0, {}
    package.loaded.bookinfomanager = { getBookInfo = function()
        calls = calls + 1
        local bb = { free = function(self) self.freed = true end }
        bbs[#bbs + 1] = bb
        return { title = "Book " .. calls, authors = authors, has_cover = true, cover_bb = bb }
    end }
    env.settings.lastfile = book
    local Screens = T.patch("kobo-menu-screens")(Kobo)
    local ui = { file_chooser = { path = "/home" } }
    local function card()
        local tabs = Kobo.build("home", ui, env.tree("filemanager", {}), { tabs = Screens.home(ui) })
        return tabs[1][1].kobo_card
    end
    local first = card()
    check(first and first.title == "Book 1" and calls == 1, "the card reads the book once")
    card()
    check(calls == 1, "an unchanged book is not read again")
    custom = "/books/x.sdr/cover.jpg"
    mtimes[custom] = 5
    check(card().title == "Book 2" and calls == 2, "a new custom cover is read")
    check(bbs[1].freed, "the replaced cover is freed")
    mtimes[custom] = 6
    check(card().title == "Book 3" and calls == 3, "a replaced custom cover is read")
    card()
    check(calls == 3, "unchanged again: cached")
    -- A title and author set by hand live in a file of their own; the book and its cover stay as they are.
    metadata, authors = "/books/x.sdr/custom_metadata.lua", "Someone else"
    mtimes[metadata] = 7
    local renamed = card()
    check(renamed.title == "Book 4" and renamed.detail == "Someone else" and calls == 4,
        "a custom title and author are read, got " .. tostring(renamed.title) .. " by " .. tostring(renamed.detail))
    check(bbs[3].freed and not bbs[4].freed, "the cover read before them is freed")
    mtimes[metadata] = 8
    check(card().title == "Book 5" and bbs[4].freed, "changed again, they are read again")
    metadata = nil
    check(card().title == "Book 6" and bbs[5].freed, "removed, the book's own are read")
    lfs.attributes = attributes
    package.loaded.docsettings, package.loaded.bookinfomanager = nil, nil
    env.settings.lastfile = nil
end

-- ── The card glyph uses the theme's icon accent ──────────────────────────
do
    UI:reset()
    local color = env.screen.isColorEnabled
    env.screen.isColorEnabled = function() return true end
    local card = { kobo_card = { label = "Continue reading", title = "T" }, callback = function() end }
    local tabs = { Kobo.tab("library", "Library", "library", "Library", { card }) }
    local panel = Kobo.Panel:new{ host = "home", ui = {}, top = 129, tab_item_table = tabs }
    UI:show(panel)
    local glyph
    for _, widget in ipairs(panel.widgets) do
        if widget.item == card then glyph = widget.parts[#widget.parts].widget end
    end
    check(glyph and tostring(glyph.file):match("/green/arrow%.svg$"),
        "the card chevron is the accent glyph, got " .. tostring(glyph and glyph.file))
    panel:closeMenu()
    env.screen.isColorEnabled = color
end

-- ── Hardcover uses the panel's existing cover slot ─────────────────────
do
    UI:reset()
    local source = { getWidth = function() return 400 end, getHeight = function() return 900 end }
    local card = { kobo_card = { label = "Original narration", title = "Example book", cover = source } }
    local tabs = { Kobo.tab("audio", "Audio", "audio", "Audio", { card }) }
    local panel = Kobo.Panel:new{ host = "reader", ui = {}, top = 129, tab_item_table = tabs }
    UI:show(panel)
    local row
    for _, widget in ipairs(panel.widgets) do
        if widget.item == card then row = widget end
    end
    local part = assert(row, "book card is visible").parts[1]
    local cover, image = part.widget, part.widget[1]
    check(not part.framed and image.image == source and not image.image_disposable,
        "Hardcover supplies the binding for the panel's cached cover")
    check(cover.dimen.w == part.w and cover.dimen.h == part.h
        and image.width + cover.depth <= part.w and image.height + cover.rise <= part.h,
        "narrow cover and binding fit inside the panel slot")
    check(math.abs(image.width - image.height * 400 / 900) <= 1, "panel cover keeps its aspect ratio")
    env.settings.library_hardcover = false
    row:free()
    row:buildParts()
    local flat = row.parts[1]
    check(flat.framed and flat.widget.image == source and flat.w == part.w and flat.h == part.h,
        "the panel keeps the original flat cover and frame with Hardcover off")
    for _, name in ipairs({ "Continue reading", "Original narration" }) do
        card.kobo_card = { label = name, file = "Novel.epub", title = "Novel" }
        row:free()
        row:buildParts()
        check(row.parts[1].widget.image and not card.kobo_card.cover, name .. " draws Hills without publishing a real picture")
    end
    env.settings.library_hardcover = nil
    panel:closeMenu()
end

-- ── Syncing rows use the footer Sync's glyph, not refresh ───────────────
do
    for label, want in pairs{
        ["Progress sync"] = "sync", ["Storyteller sync"] = "sync", ["Sync now"] = "sync",
        ["Automatically sync"] = "sync", ["Sync on open and close"] = "sync", ["Pages before sync"] = "sync",
        ["Synchronize clock"] = "sync",
        -- Linked margins are a margin setting, not a sync.
        ["Sync T/B Margins"] = "margin",
        -- Refresh keeps its own words.
        ["Reconnect"] = "refresh", ["Restore defaults"] = "refresh", ["Check for update"] = "refresh",
    } do
        local got = Kobo.semanticIcon(label)
        check(got == want, label .. " glyph is " .. want .. ", got " .. tostring(got))
    end
end

-- Count widget builds and frees.
local counts = {}
for _, n in ipairs{ "iconwidget", "textwidget", "imagewidget" } do
    local class = package.loaded["ui/widget/" .. n]
    local new = class.new
    class.new = function(self, o) counts[n] = (counts[n] or 0) + 1 return new(self, o) end
end

-- Book info: count cover decodes and frees.
local decodes, freed = 0, 0
package.loaded.bookinfomanager = { getBookInfo = function(_, path, cover)
    decodes = decodes + 1
    return { title = "Title", authors = "Author", has_cover = cover and true or false,
        cover_bb = cover and {
            getWidth = function() return 600 end, getHeight = function() return 900 end,
            free = function() freed = freed + 1 end,
        } or nil }
end }
G_reader_settings:saveSetting("lastfile", book("one"))

local function openHome(fm)
    fm.menu:handleEvent(Event:new("Gesture", ges("swipe", W / 2, 20, "south")))
    return fm._kobo_panel
end

-- ── A closed panel neither rebuilds nor refreshes ────────────────────
do
    local fm = newHome()
    local panel = openHome(fm)
    panel:closeMenu()
    UI.dirty = {}; UI:dropTasks()
    counts = {}
    panel:updateItems()
    panel:refreshSoon()
    UI:runTicks()
    check(#UI.dirty == 0, "updateItems on a closed panel queues no refresh")
    check(next(counts) == nil, "updateItems on a closed panel builds no widgets")
end

-- ── One build per open ────────────────────────────────────────────────
do
    local fm = newHome()
    counts = {}
    local panel = openHome(fm)
    local built = counts.iconwidget or 0
    counts = {}
    panel:updateItems()
    local per_build = counts.iconwidget or 0
    check(per_build > 0 and built == per_build, "opening builds the rows once (" .. built .. " icons, "
        .. per_build .. " per build)")
    panel:closeMenu()
end

-- ── The cover is decoded once per book and freed when replaced ───────
do
    G_reader_settings:saveSetting("lastfile", book("four")) -- not opened by the cases above
    decodes, freed = 0, 0
    local fm = newHome()
    for _ = 1, 3 do
        local panel = openHome(fm)
        check(panel ~= nil, "Home panel opens")
        panel:closeMenu()
    end
    check(decodes == 1, "the last book's cover is decoded once for three opens, got " .. decodes)
    -- Two other books evict and free it.
    G_reader_settings:saveSetting("lastfile", book("two"))
    openHome(fm):closeMenu()
    G_reader_settings:saveSetting("lastfile", book("three"))
    openHome(fm):closeMenu()
    check(freed >= 1, "an evicted cover is freed")
    G_reader_settings:saveSetting("lastfile", book("one"))
end

do
    local speed
    local plugin = { _init_ok = true, media_sync = { state = "playing", playback_bar = { playback_speed = 1.0,
        requestSpeed = function(_, v) speed = v end, _speedText = function() return "1×" end } } }
    function plugin:_hasMediaOverlays() return false end
    local reader = newReader("cre", { plugin = plugin })
    reader:handleEvent(Event:new("Gesture", ges("swipe", W / 2, SH - 30, "north")))
    local panel = reader._kobo_panel
    panel:switchMenuTab(3)
    UI:runTicks()
    local container = panel.show_parent
    container:paintTo(bb, 0, 0)
    local row = rowNamed(panel, "Speed")
    check(row and row.plus_box, "Audio has the Speed stepper")
    if row and row.plus_box then
        local x, y = row.dimen.x + row.plus_box.x + 2, row.dimen.y + row.plus_box.y + 2
        UI.dirty = {}
        container:handleEvent(Event:new("Gesture", ges("touch", x, y)))
        check(#UI.dirty == 0, "touching + refreshes nothing, got " .. #UI.dirty)
        container:handleEvent(Event:new("Gesture", ges("tap", x, y)))
        UI:runTicks()
        check(speed and math.abs(speed - 1.05) < 1e-9, "the + tap steps the speed")
        check(#UI.dirty == 1, "one update refresh repaints the stepper, got " .. #UI.dirty)
        local last = UI.dirty[#UI.dirty]
        check(last and last.region and last.region.h == row.height, "the update refreshes only the row of Speed")

        container:paintTo(bb, 0, 0)
        row = rowNamed(panel, "Speed")
        local sleep = rowNamed(panel, "Sleep timer")
        check(sleep ~= nil, "Audio has a Sleep timer row")
        if sleep then
            UI.dirty = {}
            container:handleEvent(Event:new("Gesture", ges("touch", x, sleep.dimen.y + 2)))
            container:handleEvent(Event:new("Gesture", ges("tap", x, row.dimen.y + row.height - 2)))
            UI:runTicks()
            for _, entry in ipairs(UI.dirty) do
                check(entry.region and entry.region.y ~= sleep.dimen.y, "a touch that slides off a row refreshes that row")
            end
        end
    end
    panel:closeMenu()
end

-- Panel refreshes that include a cover are dithered.
do
    local fm = newHome()
    local panel = openHome(fm)
    check(UI.dirty[#UI.dirty].dither == true, "the open refresh with the cover card is dithered")
    panel.show_parent:paintTo(bb, 0, 0)
    local card
    for _, widget in ipairs(panel.widgets) do if widget.item and widget.item.kobo_card then card = widget end end
    UI.dirty = {}
    local d = card and card.dimen
    check(d ~= nil, "Home has a card with a cover")
    if d then
        panel.show_parent:handleEvent(Event:new("Gesture", ges("touch", d.x + 20, d.y + math.floor(d.h / 2))))
        check(#UI.dirty == 0, "touching the card refreshes nothing")
    end
    panel:closeMenu()

    -- The open book's card is Original narration, which redraws by itself when the player changes.
    local plugin = { _init_ok = true, _hasMediaOverlays = function() return true end, media_sync = { state = "playing" } }
    local reader = newReader("cre", { plugin = plugin })
    reader.document.file = book("narrated")
    reader:handleEvent(Event:new("Gesture", ges("swipe", W / 2, SH - 30, "north")))
    panel = reader._kobo_panel
    panel:switchMenuTab(3)
    UI:runTicks()
    paintShown(panel)
    card = panel.parts.rows[1].widget
    check(card.item.kobo_narration and card.item.kobo_card.cover, "the Audio category starts with the card and its cover")
    UI.dirty = {}
    plugin.media_sync.state = "paused"
    panel:refreshNarrationCard()
    check(#UI.dirty == 1 and UI.dirty[1].region == card.dimen and UI.dirty[1].dither == true,
        "a card that redraws by itself is dithered")

    -- No page has a cover beside a row that updates alone, so the card is made that row here.
    paintShown(panel)
    UI.dirty = {}
    panel.refresh_row = 1
    panel:updateItems()
    check(#UI.dirty == 1 and UI.dirty[1].region.h == card.height and UI.dirty[1].dither == true,
        "a row that updates alone is dithered on a page with a cover")
    panel:closeMenu()
end

-- Gallery tones: row chevrons #51594c (soft), disabled glyphs from the -off set,
-- rail icons idle and active in their own tones (color rendering on).
do
    local function file(widget, pattern)
        for _, part in ipairs(widget.parts or {}) do
            local f = part.widget.file
            if f and f:match(pattern) then return f end
        end
    end
    local color = env.screen.isColorEnabled
    env.screen.isColorEnabled = function() return true end
    local fm = newHome()
    local panel = openHome(fm)
    panel:switchMenuTab(4)
    local row = rowNamed(panel, "Screen & light")
    check(row and file(row, "/soft/arrow%.svg$"), "row chevrons use the soft tone")
    local active, idle
    for _, widget in ipairs(panel.widgets) do
        if widget.caption_text == "Settings" then active = widget.glyph.file end
        if widget.caption_text == "Home" then idle = widget.glyph.file end
    end
    check(active and active:match("/rail%-active/gear%.svg$"), "the active rail icon is darker: " .. tostring(active))
    check(idle and idle:match("/rail/grid%.svg$"), "idle rail icons use the rail tone: " .. tostring(idle))
    panel:closeMenu()
    env.screen.isColorEnabled = color
    -- A disabled row (narration controls while stopped) draws -off glyphs.
    local plugin = { _init_ok = true, media_sync = { state = "stopped" } }
    function plugin:_hasMediaOverlays() return false end
    local reader = newReader("cre", { plugin = plugin })
    reader:handleEvent(Event:new("Gesture", ges("swipe", W / 2, SH - 30, "north")))
    panel = reader._kobo_panel
    panel:switchMenuTab(3)
    local speed_row, timer_row = rowNamed(panel, "Speed"), rowNamed(panel, "Sleep timer")
    check(speed_row and not speed_row.enabled and file(speed_row, "muted/speed%-off%.svg$")
        and file(speed_row, "muted/plus%-off%.svg$"), "a disabled stepper draws -off glyphs")
    check(timer_row and file(timer_row, "muted/arrow%-off%.svg$"), "a disabled row's chevron is -off")
    panel:closeMenu()
end

-- The design is 568 px wide, so its 27 px titles and 16 px rows are 60 and 36 px on this screen. A larger text
-- size in KOReader (its screen DPI) enlarges the type and the rows, within 0.85 and 1.6 times. A row stays at least 44 design px high, for a finger.
do
    local stock = env.screen.scaleBySize
    for _, case in ipairs({ { 1, 1 }, { 1.25, 1.25 }, { 2, 1.6 }, { 0.5, 0.85 } }) do
        local dpi, boost = case[1], case[2]
        function env.screen:scaleBySize(px) return math.ceil(stock(self, px) * dpi) end
        local panel = openHome(newHome())
        panel:switchMenuTab(4)
        local row = rowNamed(panel, "Screen & light")
        local label
        for _, part in ipairs(row.parts) do label = label or part.widget.text == "Screen & light" and part.widget end
        local where = (" with text at %g times"):format(dpi)
        local title = panel.parts.title.face.size
        check(math.abs(title - 60 * boost) <= 3, "a page title is 27 design px" .. where .. ", got " .. title)
        check(math.abs(label.face.size - 36 * boost) <= 3, "a row is 16 design px" .. where .. ", got " .. label.face.size)
        check(math.abs(row.dimen.h - math.max(98, 107 * boost)) <= 2, "a row's height follows its type" .. where .. ", got " .. row.dimen.h)
        panel:closeMenu()
    end
    env.screen.scaleBySize = stock
end

-- Measure the painted number independently of the touch areas. Rows with
-- no editor still split the number between the two buttons.
for _, mode in ipairs{env.screen.DEVICE_ROTATED_UPRIGHT, env.screen.DEVICE_ROTATED_CLOCKWISE} do
    env.screen:setRotationMode(mode)
    for _, value in ipairs{"4", "120"} do
        local actions = ""
        local function record(action) actions = actions .. action end
        local stepper = { value = function() return value end, step = record, widest = value }
        local edit = { text = "Edit", kobo_stepper = stepper, keep_menu_open = true,
            callback = function() record("E") end }
        local plain = { text = "Plain", kobo_stepper = stepper }
        local tab = Kobo.tab("book", "Book", "book", "Book", {edit, plain})
        local panel = Kobo.Panel:new{ host = "reader", ui = {}, top = 129, tab_item_table = {tab}, not_shown = true }
        panel.not_shown = nil
        UI:show(panel)
        panel:paintTo(bb, 0, 0)
        local row, other = rowNamed(panel, "Edit"), rowNamed(panel, "Plain")
        local function tap(r, x)
            env.gesture(panel, "tap", r.dimen.x + x, r.dimen.y + math.floor(r.height / 2))
        end
        local function number(r)
            for _, part in ipairs(r.parts) do
                if part.widget.text == value then return part.x, part.x + part.widget:getSize().w - 1 end
            end
        end
        local first, last = number(row)
        local x, y = number(other)
        check(first == x and last == y and row.minus_box.x == other.minus_box.x
            and row.plus_box.x == other.plus_box.x, "an editor does not move the number or buttons")
        tap(row, first)
        tap(row, math.floor((first + last) / 2))
        tap(row, last)
        tap(row, row.minus_box.x + math.floor(row.minus_box.w / 2))
        tap(row, row.plus_box.x + math.floor(row.plus_box.w / 2))
        T.eq(actions, "EEE-+", "number and buttons at " .. value .. " in rotation " .. mode)
        check(row.minus_hit.w >= Kobo.u(44) and row.plus_hit.w >= Kobo.u(44), "both buttons have room")
        actions = ""
        tap(row, row.minus_hit.x)
        tap(row, row.plus_hit.x + row.plus_hit.w - 1)
        tap(other, x)
        tap(other, y)
        T.eq(actions, "-+-+", "outer edges and the unchanged split without an editor")
        panel:closeMenu()
    end
end
env.screen:setRotationMode(env.screen.DEVICE_ROTATED_UPRIGHT)

T.finish()
