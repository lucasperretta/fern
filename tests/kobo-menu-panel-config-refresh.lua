-- run-host: {repo} {stock}
--[[
Kobo menu panel: refreshes of option rows applied through the stock ConfigDialog.

Usage: luajit tests/kobo-menu-panel-config-refresh.lua <repo root> <stock koreader root>

The panel's option rows run the real stock ConfigDialog apply methods through
a shim. This checks that a value change costs the document event plus one
regional "ui" refresh of the panel: no full-screen dialog-frame refresh, no
refresh delayed by hide_on_apply, and nothing at all once the panel closes.
]]
local root, stock = assert(arg[1], "repo root"), assert(arg[2], "stock koreader root")
local env = dofile(root .. "/tests/kobo-menu-panel-env.lua")(root, stock)
local UI, Event = env.UI, env.Event

local failures = 0
local function check(cond, msg)
    if not cond then
        failures = failures + 1
        io.stderr:write("FAIL: " .. msg .. "\n")
    end
end

-- The real stock ConfigDialog (the environment stubs it): its widgets are inert.
for _, name in ipairs{ "ui/widget/buttonprogresswidget", "ui/widget/container/bottomcontainer",
    "ui/widget/fixedtextwidget", "ui/widget/toggleswitch", "ui/widget/focusmanager",
    "ui/widget/spinwidget", "ui/widget/doublespinwidget", "ffi/serpent" } do
    if not package.loaded[name] then
        local ok = pcall(require, name)
        if not ok then
            package.loaded[name] = env.WidgetContainer:extend{ kobo_stub = name }
        end
    end
end
package.loaded["ui/widget/configdialog"] = nil
local ConfigDialog = require("ui/widget/configdialog")
check(ConfigDialog.onConfigChoose and ConfigDialog.onConfigFineTuneChoose, "stock ConfigDialog loaded")

local Kobo = env.load("KoboMenuPanel.lua")
Kobo.plan = env.load("kobo-menu-plan.lua")
local W, H = env.screen:getWidth(), env.screen:getHeight()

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
    UI.dirty, UI.scheduled, UI.ticks = {}, {}, {}
    events = {}
    apply()
    settle()
    return UI.dirty, UI.scheduled, events
end

local function onlyPanelRefresh(label, panel, dirty, scheduled)
    check(#dirty == 1, label .. ": one refresh request (got " .. #dirty .. ")")
    local entry = dirty[1] or {}
    check(entry.widget == panel.show_parent, label .. ": the panel repaints itself")
    check(entry.mode == "ui", label .. ": refresh mode is ui (got " .. tostring(entry.mode) .. ")")
    local r = entry.region
    check(r and r.w > 0 and r.h > 0 and r.y >= panel.top and r.y + r.h <= panel.top + panel.dimen.h
        and not (r.w == W and r.h == H), label .. ": refresh region is the panel, not the screen")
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
    check(ev and ev.args[1] == 0.5, "Size + sends ChangeSize +0.5 to the reader")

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
    UI.dirty, UI.scheduled, UI.ticks = {}, {}, {}
    events = {}
    local stored = doc.document.configurable.kobo_test_delay
    choices[1].callback()
    margins.kobo_stepper.step("-")
    check(#UI.ticks > 0, "applies are deferred like the stock dialog")
    panel:closeMenu()
    check(not panel.visible, "panel closed")
    UI.dirty = {}
    settle()
    check(#events == 0, "no document event after close (got " .. #events .. ")")
    check(#UI.dirty == 0, "no refresh after close (got " .. #UI.dirty .. ")")
    check(#UI.scheduled == 0, "nothing scheduled after close")
    check(doc.document.configurable.kobo_test_delay == stored, "no value applied after close")
end

if failures > 0 then
    io.stderr:write(failures .. " config refresh failure(s)\n")
    os.exit(1)
end
print("Panel config refresh passed: Size and Margins steppers and a delayed radio cost one regional ui refresh; nothing fires after close")
