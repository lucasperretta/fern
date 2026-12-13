-- run-host: {repo} {stock}
--[[
Kobo menu panel: every registered action is reachable from the panel with its
native item, per host and document format.

Usage: luajit tests/kobo-menu-panel-coverage.lua <repo root> <stock koreader root> [--table]

The live trees come from the stock MenuSorter with the stock and project menu
orders. Host- and format-specific registrations are removed as KOReader does:
ids the plan excludes for the host, paging-only modules in EPUB, rolling-only
modules in PDF. Two unfamiliar plugin items are added: one without a sorting
hint (stock puts it in the first tab as NEW) and one hinted into More tools.
]]
local root, stock = assert(arg[1], "repo root"), assert(arg[2], "stock koreader root")
local show_table = arg[3] == "--table"
local env = dofile(root .. "/tests/kobo-menu-panel-env.lua")(root, stock)
local Kobo = env.load("KoboMenuPanel.lua")
Kobo.plan = env.load("kobo-menu-plan.lua")
local Screens = env.load("kobo-menu-screens.lua")(Kobo)
local Plan = Kobo.plan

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

local failures = 0
local function check(cond, msg)
    if not cond then
        failures = failures + 1
        io.stderr:write("FAIL: " .. msg .. "\n")
    end
end

local function set(list, extra)
    local s = {}
    for _, id in ipairs(list) do s[id] = true end
    for id in pairs(extra or {}) do s[id] = true end
    return s
end

local function build(host, kind)
    local prefix = host == "home" and "filemanager" or "reader"
    local skip = set(Plan[host].excluded, kind == "cre" and PAGING_ONLY or kind == "kopt" and ROLLING_ONLY or nil)
    local extra = {
        kobo_unknown = { text = "Unfamiliar plugin action" },
        kobo_hinted = { text = "Hinted plugin action", sorting_hint = "more_tools" },
    }
    -- CoverBrowser also registers its display mode in the reader, outside the reader order.
    if host == "reader" then extra.filemanager_display_mode = { text = "Display mode" } end
    local tree, by_id, calls = env.tree(prefix, skip, extra)
    -- Native conditions and holds that the panel must forward unchanged.
    local held = function() end
    if by_id.history then by_id.history.hold_callback = held end
    local disabled = host == "home" and "network_info" or "open_previous_document"
    if by_id[disabled] then by_id[disabled].enabled_func = function() return false end end
    local ui = kind and env.document(kind) or {}
    if kind == "cre" then ui.font = { font_face = "Bookerly" } end
    -- Book › Bookmark this page (gallery QR7): stock ReaderBookmark's toggle.
    if kind then
        local marked = false
        ui.bookmark = { isPageBookmarked = function() return marked end,
            onToggleBookmark = function() marked = not marked end }
    end
    local holder = {}
    local tabs_fn = host == "home" and Screens.home(ui) or Screens.reader(ui, function() return holder.panel end)
    local tabs, exit_item = Kobo.build(host, ui, tree, { tabs = tabs_fn, panel_ref = function() return holder.panel end })
    return { tabs = tabs, exit_item = exit_item, by_id = by_id, calls = calls, ui = ui, held = held,
        disabled = disabled, host = host, kind = kind }
end

local function reach(case)
    local reached, options, rows = {}, {}, {}
    env.walk(case.tabs, function(item, path)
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
    end)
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

local coverage = {}
local function record(host, kind, destination, status, detail)
    coverage[#coverage + 1] = { host = host .. (kind and (" " .. kind) or ""), destination = destination,
        status = status, detail = detail or "" }
end

for _, spec in ipairs{ { "home" }, { "reader", "cre" }, { "reader", "kopt" } } do
    local host, kind = spec[1], spec[2]
    local case = build(host, kind)
    local reached, options = reach(case)
    local label = host .. (kind and ("/" .. kind) or "")

    local report = reached.report_bug and reached.report_bug[1]
    check(report and report.path:match("^More › Help › "), label .. ": Report a bug belongs under More › Help")
    if report then
        local panel = Kobo.Panel:new{ host = host, ui = case.ui, tab_item_table = case.tabs }
        local row = Kobo.Row:new{ panel = panel, item = report.item, width = panel.content_w, height = panel.row_h }
        local icon = row.parts[1].widget
        check(icon.file and icon.file:match("/ink/note%.svg$") and icon.width == Kobo.u(21) and icon.height == Kobo.u(21),
            label .. ": Report a bug draws the note icon at the standard row size")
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
                check(rawequal(reached[id][1].native, item) or reached[id][1].native.id == id,
                    label .. ": " .. id .. " is not bound to its native item")
            end
        end
    end
    if show_table then print(label .. " containers covered by their placed children: " .. table.concat(containers, ", ")) end
    -- The rail Exit is the native exit item, and only there.
    check(case.exit_item ~= nil and case.exit_item == case.by_id.exit, label .. ": rail Exit is not the native exit")
    check(reached.exit == nil, label .. ": exit also appears as a row")

    -- 2. Unfamiliar plugin items: unhinted under More › Plugins (FULL-PLAN), hinted inside its native container.
    local unknown = reached.kobo_unknown and reached.kobo_unknown[1].path or ""
    check(unknown:match("^More › Plugins › ") ~= nil, label .. ": unknown plugin item at " .. unknown)
    local hinted = reached.kobo_hinted and reached.kobo_hinted[1].path or ""
    check(hinted ~= "" and not hinted:find("Plugins", 1, true),
        label .. ": hinted plugin item should stay in its container, got " .. hinted)
    -- Plugins holds nothing the plan places.
    for id, entries in pairs(reached) do
        for _, entry in ipairs(entries) do
            if entry.path:find("More › Plugins", 1, true) and id ~= "kobo_unknown" then
                local placed = false
                for _, ids in pairs(Plan[host].groups) do
                    for _, e in ipairs(ids) do if (type(e) == "table" and e.id or e) == id then placed = true end end
                end
                check(not placed, label .. ": placed item " .. id .. " also under Plugins")
            end
        end
    end

    -- Each native item has one destination. Intended repeats (FULL-PLAN):
    -- Dictionaries & translation is on the reader's More screen and under Reading
    -- tools, and the Text tab's first screen shortcuts its everyday controls.
    local repeat_prefix = "More › Reading tools › Dictionaries & translation"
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
        for _, row in ipairs(case.tabs[4]) do
            if env.text(row) == "Dictionaries & translation" then dictionaries = dictionaries + 1 end
        end
        check(dictionaries == 1, label .. ": More lists Dictionaries & translation once")
    end

    if host == "reader" then
        local mode = reached.filemanager_display_mode and reached.filemanager_display_mode[1].path or ""
        check(mode == "More › Settings › Library › Display mode", label .. ": reader display mode at " .. mode)
    end
    -- 3. Native conditions and holds are forwarded.
    if reached.history then
        local row = reached.history[1].item
        check(row.hold_callback == case.held, label .. ": history hold callback not forwarded")
    end
    if reached[case.disabled] then
        local row = reached[case.disabled][1].item
        check(row.enabled_func and row.enabled_func() == false, label .. ": disabled state not forwarded")
    end
    -- A native callback runs with the panel as its touch menu.
    if reached.history then
        local row = reached.history[1].item
        row.callback(nil)
        check(case.calls[#case.calls] == "history", label .. ": native callback not invoked")
    end

    -- 4. Destination coverage.
    for _, name in ipairs(Plan[host].order) do
        local live, missing, children, wrong_format, hidden = 0, {}, 0, 0, {}
        for _, entry in ipairs(Plan[host].groups[name]) do
            local id, fmt = entry, nil
            if type(entry) == "table" then id, fmt = entry.id, entry.format end
            if fmt and fmt ~= kind then
                wrong_format = wrong_format + 1
                check(options[id] == nil or Kobo.findOption(kind == "cre" and env.CreOptions or env.KoptOptions, id) ~= nil,
                    label .. ": " .. id .. " (" .. fmt .. ") shown in " .. tostring(kind))
            elseif case.by_id[id] then
                live = live + 1
                if not covered(case.by_id[id]) then missing[#missing + 1] = id end
            elseif kind and Kobo.findOption(case.ui.config.options, id) then
                local option = Kobo.findOption(case.ui.config.options, id)
                local doc = case.ui.document
                local shown = option.show ~= false
                if shown and option.show_func then
                    local ok, value = pcall(option.show_func, doc.configurable, doc)
                    shown = ok and value and true or false
                end
                if shown then
                    live = live + 1
                    if not options[id] then missing[#missing + 1] = id end
                else
                    hidden[#hidden + 1] = id
                    check(options[id] == nil, label .. ": hidden option " .. id .. " is shown")
                end
            elseif fmt == nil and (PAGING_ONLY[id] or ROLLING_ONLY[id]) then
                wrong_format = wrong_format + 1
            else
                children = children + 1
            end
        end
        local status
        if #missing > 0 then
            status = "MISSING"
            check(false, label .. ": " .. name .. " misses " .. table.concat(missing, ", "))
        elseif live > 0 then
            status = "reached"
        elseif wrong_format > 0 and children == 0 then
            status = "other format"
        else
            status = "native child"
        end
        record(host, kind, name, status,
            (live > 0 and (live .. " live") or "") .. (children > 0 and (" " .. children .. " nested in a native parent") or "")
            .. (#hidden > 0 and (" hidden by native condition: " .. table.concat(hidden, ", ")) or ""))
    end

    -- 5. First screens follow FULL-PLAN.
    local screens = {}
    for _, tab in ipairs(case.tabs) do screens[tab.kobo_caption] = firstRows(tab) end
    if host == "home" then
        check(screens.Library == "Continue reading · Recently opened · Collections & favorites · Browse annotations · Reading statistics"
            or screens.Library == "open_last_document · Recently opened · Collections & favorites · Browse annotations · Reading statistics",
            "home Library: " .. tostring(screens.Library))
        -- The gallery's ten Settings rows and Theme & colors; native
        -- Document and Device menus sit inside their rows.
        check(screens.Settings == "Library · Screen · Theme & colors · Connections · Controls · Sleep & power · Audio · Documents · Language, time & units · Device · Lookup & search",
            "home Settings: " .. screens.Settings)
        check(screens.More:match("^Reading tools · Libraries & services · Maintenance · Plugins · Help · Power options · About Fern$"),
            "home More: " .. screens.More)
    else
        check(screens.Book == "Chapters · Bookmarks & highlights · Bookmark this page · Find in book · Go to page · Navigation tools · Book details",
            label .. " Book: " .. screens.Book)
        -- QR7: one tap marks or unmarks the page; the row shows ✓ while marked.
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
        -- Gallery: a fixed-layout book's Audio tab has the narration note instead of
        -- the player rows (no audiobook plugin here, so no "Open an audiobook file").
        check(screens.Audio == (kind == "kopt" and "(note) · Headphones · Narration settings"
            or "Speed · Sleep timer · Chapters · Headphones · Narration settings"),
            label .. " Audio: " .. screens.Audio)
        check(screens.More == "Settings · Library · Dictionaries & translation · Reading tools · Libraries & services · Maintenance · Plugins · Help · Power options · About Fern · Storyteller",
            label .. " More: " .. screens.More)
        -- More › Settings: the plan's destinations with Theme & colors after Screen.
        -- The native Document and Device menus have every child placed, so they
        -- add no rows of their own (no "Document preferences", one "Device").
        local settings = case.tabs[4][1]
        local settings_rows = settings and settings.sub_item_table_func and firstRows(settings.sub_item_table_func()) or ""
        check(settings_rows == "Connections · Controls · Device · Documents · Language, time & units · Library · Lookup & search · Reading navigation · Screen · Theme & colors · Selection & highlights · Sleep & power · Status bar",
            label .. " More › Settings: " .. settings_rows)
        if kind == "cre" then
            check(screens.Text == "Font · Size · Line spacing · Margins · More text options", "cre Text: " .. screens.Text)
        else
            check(screens.Text == "Zoom · Cropping · Contrast · Reflow & columns · More page options", "kopt Text: " .. screens.Text)
            local reflow = case.tabs[2][4].sub_item_table_func()
            check(reflow[1].kobo_test_option == "text_wrap", "kopt Reflow & columns starts with the reflow switch")
            local has_columns = false
            for _, row in ipairs(reflow) do if row.kobo_test_option == "max_columns" then has_columns = true end end
            check(has_columns, "kopt Reflow & columns has Document Columns")
        end
        -- Storyteller opens its native submenu directly.
        local story
        for _, row in ipairs(case.tabs[4]) do if env.text(row) == "Storyteller" then story = row end end
        check(story and env.native(story) and env.native(story).id == "storyteller_sync",
            label .. ": Storyteller row is not the native storyteller_sync item")
    end

    -- 6. Option rows: steppers and radio choices apply through the stock dialog methods.
    if kind then
        local stepper, radio
        for name, entries in pairs(options) do
            local item = entries[1].item
            if item.kobo_stepper and not stepper then stepper = { name = name, item = item } end
            if not item.kobo_stepper and item.sub_item_table_func and not radio then
                local choices = item.sub_item_table_func()
                if #choices >= 2 and choices[2].radio then radio = { name = name, item = item, choices = choices } end
            end
        end
        check(stepper ~= nil, label .. ": no stepper row")
        check(radio ~= nil, label .. ": no radio row")
        if kind == "cre" then
            local size = options.font_fine_tune and options.font_fine_tune[1].item
            check(size and size.kobo_stepper, "cre Size is a stepper")
            local before = #env.applied
            size.kobo_stepper.step("+")
            local last = env.applied[#env.applied]
            check(#env.applied == before + 1 and last.name == "font_fine_tune" and last.position == 2,
                "cre Size + applies font_fine_tune position 2")
        end
        if radio then
            local before = #env.applied
            radio.choices[2].callback()
            local last = env.applied[#env.applied]
            check(#env.applied == before + 1 and last.name == radio.name and last.position == 2,
                label .. ": radio " .. radio.name .. " applies its position")
            check(radio.choices[2].checked_func() == true, label .. ": radio " .. radio.name .. " shows the new choice")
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
    local more = firstRows(tabs[3])
    check(more == "Plugins · Power options · About Fern", "More without Help: " .. more)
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

-- One settings destination, one glyph: the book panel's More › Settings rows
-- use the Home Settings tab's glyphs (the gallery's groupIcons).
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
    local book = glyphs(build("reader", "cre"), { "More", "Settings" })
    local shared = 0
    for name, glyph in pairs(Kobo.group_glyphs) do
        if book[name] ~= nil then
            shared = shared + 1
            check(book[name] == glyph, "More › Settings › " .. name .. " uses " .. glyph .. ", got " .. tostring(book[name]))
            if home[name] ~= nil then
                check(home[name] == book[name], name .. ": the same glyph in Home Settings and the book's More › Settings")
            end
        end
    end
    check(shared >= 8, "the book's More › Settings shows the shared destinations, got " .. shared)
end

-- M.tab keeps rows after an absent one.
do
    local tab = Kobo.tab("t", "T", "x", "T", { nil, { text = "a" }, nil, { text = "b" } })
    check(#tab == 2 and tab[1].text == "a" and tab[2].text == "b", "M.tab keeps rows after a nil row")
end

if show_table then
    print("| Host | Destination | Status | Detail |")
    print("|---|---|---|---|")
    for _, row in ipairs(coverage) do
        print(string.format("| %s | %s | %s | %s |", row.host, row.destination, row.status, row.detail))
    end
end
if failures > 0 then
    io.stderr:write(failures .. " coverage failure(s)\n")
    os.exit(1)
end
print("Panel coverage passed: Home, EPUB and PDF registered actions, Plugins, Exit, format rows, steppers and radio rows")
