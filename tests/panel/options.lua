-- run-host:
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernStorytellerAccount.lua
-- covers: patches/KoboAbout.lua patches/KoboPressFeedback.lua patches/KoboSettingsGlyphs.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua patches/kobo-menu-screens.lua
-- covers: patches/kobo-theme-menu.lua settings/reader_menu_order.lua
-- covers: patches/FernStorage.lua patches/FernMenuSearch.lua
-- covers: patches/FernNumber.lua patches/FernTextPage.lua patches/FernWindow.lua
-- covers: patches/FernBookLink.lua patches/FernExtensions.lua patches/FernLanguageTools.lua
-- covers: patches/FernRoundedCorners.lua
-- tier: everyday
-- The book panel's rows for stock's document options (font, margins, zoom, cropping …): what they show,
-- what a step, a choice, a hold and Custom value do through stock's own ConfigDialog, and what they repaint.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local env = T.use("panel")
local check, UI, Event, Geom, ges, top = T.check, env.UI, env.Event, env.Geom, env.ges, env.top
local H = env.hosts()
local newHome, newReader = H.home_window, H.reader
T.patch("2-kobo-menu-panel")
local api = package.loaded.kobo_menu_panel
local W, SH = 1264, 1680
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
local Kobo = T.patch("KoboMenuPanel")
Kobo.plan = T.patch("kobo-menu-plan")


local function reader(kind)
    local ui = env.document(kind)
    local events = {}
    -- ReaderConfig stores a ConfigChange in the configurable.
    ui.handleEvent = function(_, ev)
        if ev.handler == "onConfigChange" then
            ui.document.configurable[ev.args[1]] = ev.args[2]
            return true
        end
        events[#events + 1] = ev
    end
    ui.events = events
    local panel = { visible = true, dimen = Geom:new{ x = 0, y = 129, w = 1264, h = 900 } }
    function panel.refreshSoon() end
    function panel.configChanged() end
    return ui, function() return panel end
end

local function find(options, name)
    for _, tab in ipairs(options) do
        for _, option in ipairs(tab.options or {}) do
            if option.name == name then return option end
        end
    end
end

-- ── The custom value editor of Top/Bottom margins ────────────────────
for _, name in ipairs{ "t_page_margin", "b_page_margin", "h_page_margins" } do
    local ui, get = reader("cre")
    local item = Kobo.optionItem(get, ui, name)
    check(item and item.callback, name .. " has a custom value tap")
    UI.shown = {}
    local done, err = pcall(function() item.callback(); UI:runTicks() end)
    check(done, name .. " label tap opens the editor without error: " .. tostring(err))
    local editor = UI.shown[1]
    check(editor and getmetatable(editor) == require("ui/widget/doublespinwidget"), name .. " opens the two-value editor")
    if editor and name ~= "h_page_margins" then
        local option = find(ui.config.options, name)
        local names = option.more_options_param.names
        check(editor.left_default == find(ui.config.options, names[1]).default_value
            and editor.right_default == find(ui.config.options, names[2]).default_value,
            name .. " editor defaults are both stock defaults: " .. tostring(editor.left_default) .. "/"
            .. tostring(editor.right_default))
    end
end

-- The radio list's "Custom value…" of an option with presets.
do
    local ui, get = reader("cre")
    local item = Kobo.optionItem(get, ui, "font_base_weight")
    local choices = item and item.sub_item_table_func and item.sub_item_table_func()
    local custom = choices and choices[#choices]
    check(custom and custom.text == "Custom value…", "font weight lists Custom value…")
    UI.shown = {}
    local done, err = pcall(function() custom.callback(); UI:runTicks() end)
    check(done and UI.shown[1] and getmetatable(UI.shown[1]) == require("ui/widget/spinwidget"), "Custom value… opens the spin editor: "
        .. tostring(err))
end

-- show_true_value_func reaches the editor through more_options_param, as stock.
do
    local ui, get = reader("cre")
    local option = find(ui.config.options, "line_spacing")
    local item = Kobo.optionItem(get, ui, "line_spacing")
    if option.show_true_value_func then
        option.more_options_param.show_true_value_func = nil
        item.callback()
        UI:runTicks()
        check(option.more_options_param.show_true_value_func == option.show_true_value_func,
            "show_true_value_func is copied into more_options_param")
    end
end

-- ── Hold callbacks receive the document ──────────────────────────────
for _, name in ipairs{ "font_base_weight", "embedded_fonts", "font_gamma" } do
    local ui, get = reader("cre")
    local option = find(ui.config.options, name)
    local stock_hold = option and option.name_text_hold_callback
    if stock_hold then
        local got
        option.name_text_hold_callback = function(...) got = { ... } end
        local item = Kobo.optionItem(get, ui, name)
        local done, err = pcall(item.hold_callback)
        option.name_text_hold_callback = stock_hold
        check(done, name .. " hold runs: " .. tostring(err))
        check(got and got[1] == ui.document.configurable and got[2] == option
            and got[3] == ui.config.options.prefix and got[4] == ui.document,
            name .. " hold gets (configurable, option, prefix, document) as in the bottom dialog")
    else
        check(false, name .. " has a stock hold callback")
    end
end

-- ── Steps keep the native limits and precision ───────────────────────
local function stepper(kind, name, configure)
    local ui, get = reader(kind)
    if configure then configure(ui.document.configurable) end
    local item = Kobo.optionItem(get, ui, name)
    assert(item and item.kobo_stepper, name .. " is a stepper")
    local function press(direction, times)
        for _ = 1, times do
            item.kobo_stepper.step(direction)
            UI:runTicks()
        end
        return ui.document.configurable[name]
    end
    return press, ui
end

local function near(a, b) return math.abs(a - b) < 1e-9 end

do
    local press = stepper("kopt", "contrast")
    check(near(press("-", 300), 0.8), "PDF contrast stops at 0.8")
    check(near(press("+", 1000), 50), "PDF contrast stops at 50")
    local press2 = stepper("kopt", "contrast")
    local v = press2("+", 3)
    check(string.format("%.10f", v) == string.format("%.10f", tonumber(string.format("%.1f", v))),
        "PDF contrast steps land on its %.1f precision: " .. string.format("%.17g", v))
end
do
    local press, ui = stepper("kopt", "white_threshold")
    local start = ui.document.configurable.white_threshold
    local before = #ui.events
    check(press("+", 5) == math.min(255, start + 5), "PDF white threshold stops at 255")
    if start == 255 then check(#ui.events == before, "a step at the limit applies nothing") end
    check(press("-", 400) == 0, "PDF white threshold stops at 0")
end
do
    local press = stepper("kopt", "page_margin")
    local v = press("+", 300)
    check(near(v, 1.5), "PDF page margin stops at 1.5: " .. string.format("%.17g", v))
    local press2 = stepper("kopt", "page_margin")
    v = press2("+", 7)
    check(v == tonumber(string.format("%.2f", v)), "PDF page margin steps are rounded to 0.01: "
        .. string.format("%.17g", v))
end
do
    local press = stepper("cre", "h_page_margins")
    local v = press("+", 300)
    check(type(v) == "table" and v[1] == 140 and v[2] == 140, "EPUB left/right margins stop at 140")
    v = press("-", 300)
    check(type(v) == "table" and v[1] == 0 and v[2] == 0, "EPUB left/right margins stop at 0")
    check(press("+", 1)[1] == 1, "EPUB margins step by one")
    local press_t = stepper("cre", "t_page_margin")
    check(press_t("+", 300) == 140, "EPUB top margin stops at 140")
    local press_b = stepper("cre", "b_page_margin")
    check(press_b("+", 300) == 140, "EPUB bottom margin stops at 140")
end
do
    local press = stepper("cre", "font_gamma")
    local option = find(env.CreOptions, "font_gamma")
    local param = option.more_options_param
    local high = #param.value_table - (param.value_table_shift or 0)
    check(press("+", 300) == high, "EPUB contrast (gamma) index stops at the end of its value table: " .. high)
    check(press("-", 300) == 1 - (param.value_table_shift or 0), "EPUB contrast (gamma) index stops at its start")
end
do
    local press = stepper("cre", "line_spacing")
    check(press("-", 300) == 50 and press("+", 600) == 200, "EPUB line spacing keeps 50..200")
end
do
    -- The value a step sets goes out as the event argument, as stock's step does.
    local press, ui = stepper("cre", "t_page_margin")
    local v = press("+", 1)
    local last = ui.events[#ui.events]
    check(last and last.handler == "onSetPageTopMargin" and last.args[1] == v,
        "a step sends the stepped value with the option's event")
end

do
    -- Option values honor the stock precision; untitled options read as words.
    local Kobo = T.patch("KoboMenuPanel")
    local doc = env.document("kopt")
    doc.document.configurable.page_margin = 0.15
    local margin = Kobo.optionItem(function() end, doc, "page_margin")
    check(margin and margin.kobo_stepper and margin.kobo_stepper.value() == "0.15",
        "PDF page margin shows two decimals: " .. tostring(margin and margin.kobo_stepper and margin.kobo_stepper.value()))
    -- The presets and the stepper are told apart, in sentence case, in both formats.
    for _, kind in ipairs{ "kopt", "cre" } do
        local d = kind == "kopt" and doc or env.document("cre")
        local size = Kobo.optionItem(function() end, d, "font_size")
        local fine = Kobo.optionItem(function() end, d, "font_fine_tune")
        check(size and env.text(size) == "Font size presets", kind .. " font_size row is Font size presets: "
            .. tostring(size and env.text(size)))
        check(fine and env.text(fine) == "Font size", kind .. " font_fine_tune row is Font size: "
            .. tostring(fine and env.text(fine)))
    end
    local spacing = Kobo.optionItem(function() end, env.document("cre"), "line_spacing")
    check(spacing and spacing.kobo_stepper.value() == "100%", "EPUB line spacing reads 100% as in the design: "
        .. tostring(spacing and spacing.kobo_stepper.value()))
end

-- ── Hold on a choice: "Set default … to …?" ──────────────────────────────
do
    local reader = newReader("kopt")
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    panel:onMenuSelect(Kobo.optionItem(function() return panel end, reader, "trim_page", "Cropping"))
    local choice = byText(panel.item_table, "Semi-auto")
    local shown = #UI.shown
    panel:onMenuHold(choice)
    local box = UI.shown[#UI.shown]
    check(#UI.shown == shown + 1 and box and box.ok_callback, "hold on a choice shows a confirmation")
    check(box and box.text == "Set default Cropping to semi-auto?", "confirmation text: " .. tostring(box and box.text))
    check(reader._kobo_panel == panel, "the panel stays open under the confirmation")
    if box and box.ok_callback then box.ok_callback() end
    check(env.settings.kopt_trim_page == 2, "Set as default stores the choice's value, got "
        .. tostring(env.settings.kopt_trim_page))
    env.settings.kopt_trim_page = nil
    panel:closeMenu()
    UI:runTicks()
end

-- ── One refresh per value tap ────────────────────────────────────────────
do
    local reader = newReader("kopt")
    function reader:onPageCrop() return true end
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    panel:onMenuSelect(Kobo.optionItem(function() return panel end, reader, "trim_page"))
    UI:runTicks()
    UI.dirty = {}
    panel:onMenuSelect(byText(panel.item_table, "None"))
    UI:runTicks()
    check(reader.document.configurable.trim_page == 3, "None applied")
    local panel_refreshes = 0
    for _, d in ipairs(UI.dirty) do if d.widget == panel.show_parent then panel_refreshes = panel_refreshes + 1 end end
    check(panel_refreshes == 1, "a value tap refreshes the panel once, got " .. panel_refreshes)
    local choice = byText(panel.item_table, "None")
    check(choice and choice.checked_func(), "the chosen value is checked after the refresh")
    panel:closeMenu()
end

-- ── Rotation shows the screen's rotation (current_func) ──────────────────
do
    local reader = newReader("kopt")
    local option = Kobo.findOption(reader.config.options, "rotation_mode")
    -- The host screen has no rotation constants: give the option the device's four.
    local values, labels = option.values, option.labels
    option.values, option.labels = { 0, 1, 2, 3 }, { "↑ 0°", "→ 90°", "↓ 180°", "← 270°" }
    reader.document.configurable.rotation_mode = 3 -- stale stored value
    local item = Kobo.optionItem(function() return nil end, reader, "rotation_mode")
    local runtime = option.current_func()
    local index
    for i, v in ipairs(option.values) do if v == runtime then index = i end end
    -- (Host tables may lack the rotation labels: then the value itself shows.)
    local expected = tostring(option.labels and option.labels[index] or runtime):gsub("^%l", string.upper)
    check(runtime ~= 3, "the runtime rotation differs from the stale stored one")
    check(item.mandatory_func() == expected, "Rotation shows " .. expected .. ", got " .. item.mandatory_func())
    local checked = {}
    for _, choice in ipairs(item.sub_item_table_func()) do
        if choice.checked_func and choice.checked_func() then checked[#checked + 1] = choice.text end
    end
    check(#checked == 1 and checked[1] == expected, "the runtime rotation is the checked choice")
    option.values, option.labels = values, labels
end

-- A CRE book whose option table also has a radio option with a numeric
-- hide_on_apply (stock CRE/KOPT have only `true`; the delay path is the same).
local doc = env.document("cre")
local options = {}
for k, v in pairs(env.CreOptions) do options[k] = v end
options[#options + 1] = { options = { {
    name = "kobo_test_delay", name_text = "Delay", values = { 1, 2, 3 }, args = { 1, 2, 3 },
    labels = { "one", "two", "three" }, event = "KoboTestDelay", hide_on_apply = 0.5,
} } }
doc.config.options = options
doc.document.configurable.kobo_test_delay = 1
local events = {}
-- ReaderConfig stores a ConfigChange in the configurable; record everything.
function doc:handleEvent(event)
    events[#events + 1] = event
    if event.handler == "onConfigChange" then self.document.configurable[event.args[1]] = event.args[2] end
    return true
end

-- One panel with the option rows, shown like the gesture hook shows it.
local holder = {}
local function get_panel() return holder.panel end
local size = Kobo.optionItem(get_panel, doc, "font_fine_tune", "Size", "type")
local margins = Kobo.optionItem(get_panel, doc, "h_page_margins", "Margins", "margin")
local delay = Kobo.optionItem(get_panel, doc, "kobo_test_delay", "Delay")
check(size and size.kobo_stepper, "Size is a stepper")
check(margins and margins.kobo_stepper, "Margins is a stepper")
check(delay and delay.sub_item_table_func, "Delay is a radio row")
local function open()
    local tabs = { Kobo.tab("text", "Text", "type", "Text & layout", { size, margins, delay }) }
    local panel = Kobo.Panel:new{ host = "reader", ui = doc, top = 129, tab_item_table = tabs, not_shown = true }
    panel.not_shown = nil
    holder.panel = panel
    UI.dirty = {}
    UI:show(panel)
    check(panel.visible, "panel visible once shown")
    -- onShow builds the first page once: that open refresh flashes.
    check(#UI.dirty == 1 and UI.dirty[1].mode == "flashui", "the first paint after showing flashes")
    return panel
end

local function settle()
    UI:runTicks()
end

-- Applies one change and returns the refreshes and events it caused.
local function change(apply)
    UI.dirty = {}; UI:dropTasks()
    events = {}
    apply()
    settle()
    return UI.dirty, UI:scheduled(), events
end

local function onlyPanelRefresh(label, panel, dirty, scheduled)
    check(#dirty == 1, label .. ": one refresh request (got " .. #dirty .. ")")
    local entry = dirty[1] or {}
    check(entry.widget == panel.show_parent, label .. ": the panel repaints itself")
    check(entry.mode == "ui", label .. ": refresh mode is ui (got " .. tostring(entry.mode) .. ")")
    local r = entry.region
    check(r and r.w > 0 and r.h > 0 and r.y >= panel.top and r.y + r.h <= panel.top + panel.dimen.h
        and not (r.w == W and r.h == SH), label .. ": refresh region is the panel, not the screen")
    check(#scheduled == 0, label .. ": nothing scheduled for later (got " .. #scheduled .. ")")
end

local function eventNamed(list, name)
    for _, event in ipairs(list) do
        if event.handler == "on" .. name then return event end
    end
end


do
    local panel = open()

    -- Size stepper (stock onConfigChoose through the fine-tune toggle).
    local dirty, scheduled, sent = change(function() size.kobo_stepper.step("+") end)
    onlyPanelRefresh("Size +", panel, dirty, scheduled)
    local ev = eventNamed(sent, "ChangeSize")
    check(ev and ev.args[1] == 1, "Size + sends ChangeSize +1 to the reader")

    -- Margins stepper: hide_on_apply = true in the stock table.
    local before = doc.document.configurable.h_page_margins
    before = before and { before[1], before[2] }
    dirty, scheduled, sent = change(function() margins.kobo_stepper.step("+") end)
    onlyPanelRefresh("Margins + (hide_on_apply = true)", panel, dirty, scheduled)
    ev = eventNamed(sent, "SetPageHorizMargins")
    check(ev ~= nil, "Margins + sends SetPageHorizMargins")
    check(ev and ev.args[2] == nil, "Margins + passes no dialog refresh callback")
    local after = doc.document.configurable.h_page_margins
    check(before and after and after[1] == before[1] + 1, "Margins + steps the stored value")

    -- Radio with a numeric hide_on_apply: applies now, no delayed refresh.
    local choices = delay.sub_item_table_func()
    dirty, scheduled, sent = change(function() choices[3].callback() end)
    onlyPanelRefresh("Delay radio (hide_on_apply = 0.5)", panel, dirty, scheduled)
    check(eventNamed(sent, "KoboTestDelay") ~= nil, "Delay radio sends its event")
    check(doc.document.configurable.kobo_test_delay == 3, "Delay radio stores the chosen value")
    check(choices[3].checked_func(), "Delay radio shows the chosen value")

    -- Nothing fires after close: a tap whose apply is still pending, then ×.
    UI.dirty = {}; UI:dropTasks()
    events = {}
    local stored = doc.document.configurable.kobo_test_delay
    choices[1].callback()
    margins.kobo_stepper.step("-")
    check(#UI:ticks() > 0, "applies are deferred like the stock dialog")
    panel:closeMenu()
    check(not panel.visible, "panel closed")
    UI.dirty = {}
    settle()
    check(#events == 0, "no document event after close (got " .. #events .. ")")
    check(#UI.dirty == 0, "no refresh after close (got " .. #UI.dirty .. ")")
    check(#UI:scheduled() == 0, "nothing scheduled after close")
    check(doc.document.configurable.kobo_test_delay == stored, "no value applied after close")
end

T.finish()
