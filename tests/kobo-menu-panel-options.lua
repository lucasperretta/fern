-- run-host: {repo} {stock}
--[[
Kobo menu panel: ReaderConfig option rows applied through the REAL stock
ConfigDialog methods (onConfigChoose, onConfigFineTuneChoose,
onConfigMoreChoose), with its widgets as inert stand-ins.

Covers: the custom value editor of two-setting options (Top/Bottom margins),
hold callbacks that need the document, and − / + steps that keep the native
editor's limits and precision.

Usage: luajit tests/kobo-menu-panel-options.lua <repo root> <stock koreader root>
]]
local root, stock = assert(arg[1], "repo root"), assert(arg[2], "stock koreader root")
local env = dofile(root .. "/tests/kobo-menu-panel-env.lua")(root, stock)
local UI, Geom, WidgetContainer = env.UI, env.Geom, env.WidgetContainer

local failures = 0
local function check(cond, msg)
    if not cond then
        failures = failures + 1
        io.stderr:write("FAIL: " .. msg .. "\n")
    end
end

-- The real ConfigDialog: any module it needs beyond the env is an inert widget.
local function stub(name)
    local class = WidgetContainer:extend{ kobo_stub = name }
    function class:getSize() return Geom:new{ w = 10, h = 10 } end
    function class:paintTo() end
    function class:free() end
    return class
end
table.insert(package.loaders, function(name) return function() return stub(name) end end)
for _, n in ipairs{ "spinwidget", "doublespinwidget", "titlebar", "buttonprogresswidget", "toggleswitch" } do
    package.loaded["ui/widget/" .. n] = stub(n)
end
package.loaded["ui/widget/configdialog"] = nil
local ok, Real = pcall(require, "ui/widget/configdialog")
assert(ok and Real.onConfigFineTuneChoose and Real.onConfigMoreChoose, "stock ConfigDialog loads: " .. tostring(Real))

local Kobo = env.load("KoboMenuPanel.lua")
local shown = {}
function UI:show(widget) shown[#shown + 1] = widget end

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

-- ── F2: the custom value editor of Top/Bottom margins ────────────────────
for _, name in ipairs{ "t_page_margin", "b_page_margin", "h_page_margins" } do
    local ui, get = reader("cre")
    local item = Kobo.optionItem(get, ui, name)
    check(item and item.callback, name .. " has a custom value tap")
    shown = {}
    local done, err = pcall(function() item.callback(); UI:runTicks() end)
    check(done, name .. " label tap opens the editor without error: " .. tostring(err))
    local editor = shown[1]
    check(editor and editor.kobo_stub == "doublespinwidget", name .. " opens the two-value editor")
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
    shown = {}
    local done, err = pcall(function() custom.callback(); UI:runTicks() end)
    check(done and shown[1] and shown[1].kobo_stub == "spinwidget", "Custom value… opens the spin editor: "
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

-- ── F3: hold callbacks receive the document ──────────────────────────────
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

-- ── F5: steps keep the native limits and precision ───────────────────────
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

if failures > 0 then
    io.stderr:write(failures .. " option failure(s)\n")
    os.exit(1)
end
print("kobo menu panel options: ok")
