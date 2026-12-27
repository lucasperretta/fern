-- run-host:
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernStorytellerAccount.lua
-- covers: patches/KoboAbout.lua patches/KoboPressFeedback.lua patches/KoboSettingsGlyphs.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua patches/kobo-theme-menu.lua
-- covers: settings/filemanager_menu_order.lua settings/reader_menu_order.lua
-- covers: patches/FernStorage.lua patches/FernMenuSearch.lua
-- covers: patches/FernNumber.lua patches/FernTextPage.lua patches/FernWindow.lua
-- covers: patches/FernBookLink.lua patches/FernExtensions.lua patches/FernLanguageTools.lua
-- covers: patches/FernRoundedCorners.lua
-- tier: everyday
-- Every registered action is on a page of the panel, with its native item, on Home and in EPUB and PDF
-- books, and every page opens. Stock's MenuSorter sorts the items of stock's and Fern's menu orders; what
-- KOReader does not register for the host or format is left out. Two items stand for unfamiliar plugins:
-- one without a sorting hint (stock puts it in the first tab as new) and one hinted into More tools.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local env = T.use("panel")
local H = env.hosts()
T.patch("2-kobo-menu-panel")
local Kobo = T.patch("KoboMenuPanel")
Kobo.plan = T.patch("kobo-menu-plan")
local Screens = T.patch("kobo-menu-screens")(Kobo)
local Plan = Kobo.plan

-- What option rows apply, through stock's own dialog methods.
local applied = {}
for _, method in ipairs({ "onConfigChoose", "onConfigFineTuneChoose" }) do
    local apply = env.ConfigDialog[method]
    env.ConfigDialog[method] = function(dialog, values, name, event, args, position, ...)
        applied[#applied + 1] = { name = name, position = position }
        return apply(dialog, values, name, event, args, position, ...)
    end
end

-- Tag option rows with their ReaderConfig name.
local optionItem = Kobo.optionItem
Kobo.optionItem = function(get_panel, ui, name, ...)
    local item = optionItem(get_panel, ui, name, ...)
    if item then rawset(item, "kobo_test_option", name) end
    return item
end

local PAGING_ONLY = { page_overlap = true, djvu_render_mode = true, switch_zoom_mode = true, panel_zoom_options = true }
local ROLLING_ONLY = { change_font = true, hide_nonlinear_flows = true, partial_rerendering = true, page_map = true,
    style_tweaks = true, set_render_style = true, typography = true, typesetfootnotes = true }

-- Drawn on Layout itself, or a row FernTextPage.lua makes: the row of Layout's list, or of a page under it,
-- that has the setting. The second margin pair is one row, so stock's switch that joins the pair is gone.
local ON_LAYOUT = {
    cre = { change_font = "font", font_size = "font_size", font_fine_tune = "font_size", line_spacing = "line_spacing",
        h_page_margins = "h_page_margins", t_page_margin = "vertical", b_page_margin = "vertical",
        sync_t_b_page_margins = "vertical", rotation_mode = "rotation_mode" },
    kopt = { switch_zoom_mode = "zoom_mode_type", zoom_mode_type = "zoom_mode_type", rotation_mode = "rotation_mode",
        text_wrap = "text_wrap", contrast = "contrast", font_size = "font_size", font_fine_tune = "font_size",
        line_spacing = "line_spacing", max_columns = "max_columns", writing_direction = "writing_direction" },
}

-- Planned ids no menu order names: rows inside a plugin's own menu, and items of optional plugins.
local NO_ORDER = {}
for id in ("server auth link auto period boundaries sync push pull a_type_to_search button_press_does_hotkeys hotkeys "
    .. "library_list_settings choose_network handmade_page_numbers httpremote opds"):gmatch("%S+") do
    NO_ORDER[id] = true
end

local check = T.check

local function set(list, extra)
    local s = {}
    for _, id in ipairs(list) do s[id] = true end
    for id in pairs(extra or {}) do s[id] = true end
    return s
end

local function build(host, kind, configure)
    local prefix = host == "home" and "filemanager" or "reader"
    local skip = set(Plan[host].excluded, kind == "cre" and PAGING_ONLY or kind == "kopt" and ROLLING_ONLY or nil)
    local extra = {
        kobo_unknown = { text = "Unfamiliar plugin action" },
        kobo_hinted = { text = "Hinted plugin action", sorting_hint = "more_tools" },
    }
    local tree, by_id, calls = env.tree(prefix, skip, extra)
    -- Native conditions and holds that the panel must forward unchanged.
    local held = function() end
    if by_id.history then by_id.history.hold_callback = held end
    local disabled = host == "home" and "network_info" or "open_previous_document"
    if by_id[disabled] then by_id[disabled].enabled_func = function() return false end end
    local ui = kind and env.document(kind) or {}
    for name, value in pairs(configure or {}) do ui.document.configurable[name] = value end
    -- On the device a document module stores each change.
    function ui:handleEvent(event)
        if event.handler == "onConfigChange" then self.document.configurable[event.args[1]] = event.args[2] end
    end
    -- Book › Bookmark this page: stock ReaderBookmark's toggle.
    if kind then
        local marked = false
        ui.bookmark = { isPageBookmarked = function() return marked end,
            onToggleBookmark = function() marked = not marked end }
    end
    local holder = {}
    local tabs_fn = host == "home" and Screens.home(ui) or Screens.reader(ui, function() return holder.panel end)
    local tabs, exit_item = Kobo.build(host, ui, tree, { tabs = tabs_fn, panel_ref = function() return holder.panel end })
    return { tabs = tabs, exit_item = exit_item, by_id = by_id, calls = calls, ui = ui, held = held,
        disabled = disabled, host = host, kind = kind, configured = configure ~= nil, later = {} }
end

local reach
function reach(case, reached, options, rows)
    reached, options, rows = reached or {}, options or {}, rows or {}
    local on_layout = ON_LAYOUT[case.kind] or {}
    local function visit(item, path)
        local native = env.native(item)
        local id = native and rawget(native, "id")
        local option = rawget(item, "kobo_test_option")
        if not option then
            local cur = item
            while cur and not option do
                option = rawget(cur, "kobo_test_option")
                local mt = getmetatable(cur)
                cur = mt and type(mt.__index) == "table" and mt.__index or nil
            end
        end
        local entry = { item = item, path = table.concat(path, " › "), native = native }
        rows[#rows + 1] = entry
        if id then
            reached[id] = reached[id] or {}
            table.insert(reached[id], entry)
        end
        if option then
            options[option] = options[option] or {}
            table.insert(options[option], entry)
        end
        for name, row in pairs(on_layout) do
            if rawget(item, "menu_item_id") == "text:" .. row then
                if case.by_id[name] then reached[name] = reached[name] or { { path = entry.path, native = case.by_id[name] } }
                else options[name] = options[name] or { entry } end
            end
        end
    end
    env.walk(case.tabs, visit)
    if case.kind then
        local panel = Kobo.Panel:new{ host = case.host, ui = case.ui, tab_item_table = case.tabs }
        env.walkLayout(panel, visit)
        -- A PDF offers its text settings only while it is reflowed, and the reading order only by column.
        if case.kind == "kopt" and not case.configured then
            for _, configure in ipairs({ { text_wrap = 1 }, { zoom_mode_genus = 2 } }) do
                local _more, others = reach(build(case.host, case.kind, configure))
                for name, entries in pairs(others) do case.later[name] = entries end
            end
        end
    end
    return reached, options, rows
end

local function firstRows(tab)
    local labels = {}
    for _, item in ipairs(tab) do
        labels[#labels + 1] = env.text(item) or (item.kobo_card and item.kobo_card.label)
            or (item.kobo_widget and "(note)")
    end
    return table.concat(labels, " · ")
end

for _, spec in ipairs{ { "home" }, { "reader", "cre" }, { "reader", "kopt" } } do
    local host, kind = spec[1], spec[2]
    local case = build(host, kind)
    local reached, options = reach(case)
    local label = host .. (kind and ("/" .. kind) or "")

    local report = reached.report_bug and reached.report_bug[1]
    check(report and report.path:match("^More › Support & diagnostics › "), label .. ": Report a bug belongs under More › Support & diagnostics")
    if report then
        local panel = Kobo.Panel:new{ host = host, ui = case.ui, tab_item_table = case.tabs }
        local row = Kobo.Row:new{ panel = panel, item = report.item, width = panel.content_w, height = panel.row_h }
        local icon = row.parts[1].widget
        check(icon.file and icon.file:match("/ink/bug%.svg$") and icon.width == Kobo.u(21) and icon.height == Kobo.u(21),
            label .. ": Report a bug draws the bug icon at the standard row size")
    end

    -- 1. Every registered item is reachable, with its native table.
    -- A container without its own action is covered when all its children are.
    local function covered(item)
        if reached[item.id] then return true end
        if not item.sub_item_table or item.callback then return false end
        for _, child in ipairs(item.sub_item_table) do
            if child.id ~= "exit" and not covered(child) then return false end
        end
        return true
    end
    local containers = {}
    for id, item in pairs(case.by_id) do
        if id ~= "exit" and item.text then
            check(covered(item), label .. ": registered item not reachable: " .. id)
            if not reached[id] and item.sub_item_table then
                containers[#containers + 1] = id .. (item.hold_callback and " (hold)" or "")
            end
            if reached[id] then
                check(rawequal(reached[id][1].native, item),
                    label .. ": " .. id .. " is not bound to its native item")
            end
        end
    end
    -- The rail Exit is the native exit item, and only there.
    check(case.exit_item ~= nil and case.exit_item == case.by_id.exit, label .. ": rail Exit is not the native exit")
    check(reached.exit == nil, label .. ": exit also appears as a row")

    -- 2. Unfamiliar plugin items: unhinted under More › Plugins, hinted inside its native container.
    local unknown = reached.kobo_unknown and reached.kobo_unknown[1].path or ""
    check(unknown:match("^More › Plugins › ") ~= nil, label .. ": unknown plugin item at " .. unknown)
    local hinted = reached.kobo_hinted and reached.kobo_hinted[1].path or ""
    check(hinted ~= "" and not hinted:find("More › Plugins › ", 1, true),
        label .. ": hinted plugin item should stay in its container, got " .. hinted)
    -- Plugins holds nothing KOReader or Fern's own plugins register: the plan has a place for each.
    local unplaced = {}
    for id, entries in pairs(reached) do
        for _, entry in ipairs(entries) do
            if entry.path:find("More › Plugins › ", 1, true) and id ~= "kobo_unknown" then unplaced[#unplaced + 1] = id end
        end
    end
    check(#unplaced == 0, label .. ": without a place of their own: " .. table.concat(unplaced, ", "))

    -- Each native item has one destination. Intended repeats:
    -- Words & translation is on the reader's More screen and under Reading
    -- tools, and the Text page's first screen shortcuts its everyday controls.
    local repeat_prefix = "More › Reading tools › Words & translation"
    for id, entries in pairs(reached) do
        local paths = {}
        for _, entry in ipairs(entries) do
            local intended = host == "reader" and (entry.path:sub(1, #repeat_prefix) == repeat_prefix
                or entry.path:match("^Text › [^›]+$") ~= nil)
            if not intended then paths[#paths + 1] = entry.path end
        end
        check(#paths <= 1, label .. ": " .. id .. " repeated at " .. table.concat(paths, " | "))
    end
    if host == "reader" then
        local dictionaries = 0
        for _, row in ipairs(case.tabs[6]) do
            if env.text(row) == "Words & translation" then dictionaries = dictionaries + 1 end
        end
        check(dictionaries == 1, label .. ": More lists Words & translation once")
    end

    check(not reached.filemanager_display_mode, label .. ": Library must not offer Display mode")
    check(host ~= "reader" or not Plan.reader.groups["Settings › Library"], label .. ": no empty Library submenu")
    -- 3. Native conditions and holds are forwarded.
    check(reached.history and reached[case.disabled], label .. ": the rows for native conditions are reached")
    if reached.history then
        local row = reached.history[1].item
        check(row.hold_callback == case.held, label .. ": history hold callback not forwarded")
    end
    if reached[case.disabled] then
        local row = reached[case.disabled][1].item
        check(row.enabled_func and row.enabled_func() == false, label .. ": disabled state not forwarded")
    end
    if reached.history then
        local row = reached.history[1].item
        row.callback(nil)
        check(case.calls[#case.calls] == "history", label .. ": native callback not invoked")
    end
    -- On the panel a native callback gets the panel, where stock would give it its own menu.
    do
        local panel = Kobo.Panel:new{ host = host, ui = case.ui, tab_item_table = case.tabs }
        local got
        case.by_id.kobo_unknown.callback = function(menu) got = menu end
        panel:onMenuSelect(reached.kobo_unknown[1].item)
        for _ = 1, 2 do env.UI:runTicks() end
        check(rawequal(got, panel), label .. ": a native callback gets the panel as its menu")
    end

    -- 4. Destination coverage.
    for _, name in ipairs(Plan[host].order) do
        local missing = {}
        for _, entry in ipairs(Plan[host].groups[name]) do
            local id, fmt = entry, nil
            if type(entry) == "table" then id, fmt = entry.id, entry.format end
            if fmt and fmt ~= kind then
                check(options[id] == nil or Kobo.findOption(kind == "cre" and env.CreOptions or env.KoptOptions, id) ~= nil,
                    label .. ": " .. id .. " (" .. fmt .. ") shown in " .. tostring(kind))
            elseif case.by_id[id] then
                if not covered(case.by_id[id]) then missing[#missing + 1] = id end
            elseif kind and Kobo.findOption(case.ui.config.options, id) then
                local option = Kobo.findOption(case.ui.config.options, id)
                local doc = case.ui.document
                local shown = option.show ~= false
                if shown and option.show_func then
                    shown = option.show_func(doc.configurable, doc) and true or false
                end
                if id == "doc_language" then shown = false end -- no OCR languages here, so stock has it off
                if shown then
                    if not (options[id] or case.later[id]) then missing[#missing + 1] = id end
                else
                    check(options[id] == nil, label .. ": hidden option " .. id .. " is shown")
                end
            elseif not (fmt == nil and (PAGING_ONLY[id] or ROLLING_ONLY[id])) then
                check(NO_ORDER[id], label .. ": " .. name .. " plans " .. id .. ", which nothing registers")
            end
        end
        check(#missing == 0, label .. ": " .. name .. " misses " .. table.concat(missing, ", "))
    end

    -- 5. First screens.
    local screens = {}
    for _, tab in ipairs(case.tabs) do screens[tab.kobo_caption] = firstRows(tab) end
    if host == "home" then
        check(screens.Home:find("Recently opened · Collections & favorites · Rows & columns · Reading progress · Covers & shelves · File browser settings", 1, true), screens.Home)
        check(screens.Settings == "Theme & colors · Screen & light · Sleep screen · Connections · Document preferences · Controls · Sleep & power · System & language", screens.Settings)
        check(screens.More == "Menu search · Reading statistics · Reading timer · Annotations & files · Words & translation · Plugins & profiles · Plugins · Support & diagnostics · About Fern", screens.More)
    else
        check(screens.Book == "Chapters · Go to page · Find in book · Bookmarks & highlights · Bookmark this page · Browse pages · Book details · Other books", screens.Book)
        -- One tap marks or unmarks the page; the row shows ✓ while marked.
        local toggle
        for _, tab in ipairs(case.tabs) do
            if tab.kobo_caption == "Book" then
                for _, item in ipairs(tab) do if env.text(item) == "Bookmark this page" then toggle = item end end
            end
        end
        check(toggle and toggle.checked_func and toggle.checked_func() == false, label .. ": page not marked yet")
        if toggle then
            toggle.callback()
            check(toggle.checked_func() == true, label .. ": one tap marks the page (✓)")
            toggle.callback()
            check(toggle.checked_func() == false, label .. ": a second tap unmarks it")
        end
        -- A fixed-layout book's Audio page has the narration note instead of
        -- the player rows (no Audiobook Read-Along here, so no "Open an audiobook file").
        check(screens.Audio == (kind == "kopt" and "(note) · Narration settings"
            or "Speed · Sleep timer · Chapters · Narration settings"),
            label .. " Audio: " .. screens.Audio)
        check(screens.More == "Menu search · Reading statistics · Reading timer · Annotations & files · Words & translation · Plugins & profiles · Plugins · Support & diagnostics · About Fern", screens.More)
        check(case.tabs[5].kobo_key == "settings" and case.tabs[6].kobo_key == "more", label .. ": Settings before More")
        check(screens.Settings == "Theme & colors · Screen & light · Sleep screen · Connections · Reading · Document preferences · Controls · Sleep & power · System & language", screens.Settings)
        if kind == "cre" then
            check(screens.Layout == "Font · Size · Line spacing · Margins · Font settings · More text options", screens.Layout)
        else
            check(screens.Layout == "Zoom · Cropping · Columns · Rotation · Contrast · Reflow the text · More page options", screens.Layout)
            check(options.text_wrap and case.later.max_columns, "PDF reflow and columns")
        end
        local story = case.tabs[4][1]
        check(story and env.text(story) == "Storyteller" and story.kobo_icon == "book-check", "Accounts starts with Storyteller")
        check(story and env.native(story) and env.native(story).id == "storyteller_sync",
            label .. ": Storyteller row is not the native storyteller_sync item")
    end

    -- 6. Option rows: steppers and radio choices apply through the stock dialog methods.
    if kind then
        local stepper, radio
        local names = {}
        for name in pairs(options) do names[#names + 1] = name end
        table.sort(names)
        for _, name in ipairs(names) do
            local item = options[name][1].item
            if item.kobo_stepper and not stepper then stepper = { name = name, item = item } end
            if not item.kobo_stepper and item.sub_item_table_func and not radio then
                local choices = item.sub_item_table_func()
                if #choices >= 2 and choices[2].radio then radio = { name = name, item = item, choices = choices } end
            end
        end
        check(stepper ~= nil, label .. ": no stepper row")
        check(radio ~= nil, label .. ": no radio row")
        if radio then
            local before = #applied
            radio.choices[2].callback()
            for _ = 1, 2 do env.UI:runTicks() end -- stock's dialog applies after the next repaint
            local last = applied[#applied]
            check(#applied == before + 1 and last.name == radio.name and last.position == 2,
                label .. ": radio " .. radio.name .. " applies its position")
            check(radio.choices[2].checked_func() == true, label .. ": radio " .. radio.name .. " shows the new choice")
        end
        -- Only one option of the list is tried above, so the embedded stylesheet has its own case.
        if kind == "cre" then
            for position, choice in ipairs({ "off", "on" }) do
                local css = case.ui.document.configurable
                css.embedded_css = 2 - position
                local before = #applied
                options.embedded_css[1].item.sub_item_table_func()[position].callback()
                for _ = 1, 2 do env.UI:runTicks() end
                local last = applied[#applied]
                check(#applied == before + 1 and last.name == "embedded_css" and css.embedded_css == position - 1,
                    "the embedded stylesheet can be turned " .. choice .. ", got " .. tostring(css.embedded_css))
            end
        end
    end
end

-- Even when Help is absent, an unfamiliar plugin must not displace the last rows.
do
    local tree = { {
        { id = "kobo_unknown", text = "Unfamiliar plugin action", callback = function() end },
        { id = "poweroff", text = "Poweroff", callback = function() end },
    } }
    local ui = {}
    local tabs = Kobo.build("home", ui, tree, { tabs = Screens.home(ui) })
    local more = firstRows(tabs[5])
    check(more == "Plugins · About Fern", "More without Help: " .. more)
end

-- Rows that bind ReaderConfig options are format specific.
do
    local cre = build("reader", "cre")
    local _, cre_options = reach(cre)
    local kopt = build("reader", "kopt")
    local _, kopt_options = reach(kopt)
    check(cre_options.h_page_margins and not kopt_options.h_page_margins, "margins only in EPUB")
    check(kopt_options.trim_page and not cre_options.trim_page, "page crop only in PDF")
    check(kopt_options.text_wrap and not cre_options.text_wrap, "reflow only in PDF")
    check(cre_options.embedded_fonts and not kopt_options.embedded_fonts, "embedded fonts only in EPUB")
end

-- One settings destination, one glyph: the book panel's Settings rows
-- use the glyphs of Home's Settings.
do
    local function glyphs(case, parent)
        local out = {}
        env.walk(case.tabs, function(item, path)
            if #path ~= #parent + 1 then return end
            for i, name in ipairs(parent) do
                if path[i] ~= name then return end
            end
            out[path[#path]] = item.kobo_icon or false
        end)
        return out
    end
    local home = glyphs(build("home"), { "Settings" })
    local book = glyphs(build("reader", "cre"), { "Settings" })
    local shared = 0
    for name, glyph in pairs(Kobo.group_glyphs) do
        if book[name] ~= nil then
            shared = shared + 1
            check(book[name] == glyph, "book Settings › " .. name .. " uses " .. glyph .. ", got " .. tostring(book[name]))
            if home[name] ~= nil then
                check(home[name] == book[name], name .. ": the same glyph in Home Settings and the book's Settings")
            end
        end
    end
    check(shared >= 7, "the book's Settings shows the shared destinations, got " .. shared)
end

-- M.tab keeps rows after an absent one.
do
    local tab = Kobo.tab("t", "T", "x", "T", { nil, { text = "a" }, nil, { text = "b" } })
    check(#tab == 2 and tab[1].text == "a" and tab[2].text == "b", "M.tab keeps rows after a nil row")
end

do
    -- Every page and subpage builds without error, in EPUB, PDF and at Home
    -- (catches option rows whose stock fields have unexpected types).
    local pages = 0
    local function walk(panel, path, depth)
        check(depth <= 6, "no page is more than six levels down: " .. path)
        for p = 1, panel.page_num or 1 do
            local ok, err = pcall(panel.onGotoPage, panel, p)
            pages = pages + 1
            check(ok, "page builds: " .. path .. " p" .. p .. ": " .. tostring(err))
        end
        local list = {}
        for _, item in ipairs(panel.item_table) do list[#list + 1] = item end
        for _, item in ipairs(list) do
            if item.sub_item_table_func or item.sub_item_table then
                local name = item.text_func and item.text_func() or item.text or "?"
                local before = #panel.item_table_stack
                local ok, err = pcall(panel.onMenuSelect, panel, item)
                check(ok, "subpage opens: " .. path .. " › " .. tostring(name) .. ": " .. tostring(err))
                -- Only a dimmed row may have an empty page: Document Language without OCR languages.
                check(#panel.item_table_stack == before + 1 or item.enabled_func and not item.enabled_func()
                    and #(item.sub_item_table or item.sub_item_table_func()) == 0,
                    "a row with a page leads there: " .. path .. " › " .. tostring(name))
                if #panel.item_table_stack > before then
                    walk(panel, path .. " › " .. tostring(name), depth + 1)
                    panel:backToUpperMenu(true)
                end
            end
        end
    end
    for _, kind in ipairs{ "cre", "kopt" } do
        local reader = H.reader(kind)
        reader:handleEvent(env.Event:new("Gesture", env.ges("swipe", 632, 1650, "north")))
        local panel = reader._kobo_panel
        for t = 1, #panel.tab_item_table do
            panel:switchMenuTab(t)
            walk(panel, kind .. ":" .. panel.tab_item_table[t].kobo_caption, 0)
        end
    end
    local fm = H.home_window()
    fm.menu:handleEvent(env.Event:new("Gesture", env.ges("swipe", 632, 20, "south")))
    local panel = fm._kobo_panel
    for t = 1, #panel.tab_item_table do
        panel:switchMenuTab(t)
        walk(panel, "home:" .. panel.tab_item_table[t].kobo_caption, 0)
    end
    check(pages > 100, "page walk covered " .. pages .. " pages")
end

T.finish()
