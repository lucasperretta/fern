-- Panel rows for the providers and keys the host actually registered.
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local P = package.loaded.fern_extensions or dofile(dir .. "FernExtensions.lua")
local W = package.loaded.fern_window
local N = package.loaded.fern_number or dofile(dir .. "FernNumber.lua")
local Device = require("device")
local _ = require("gettext")
local L = {}

-- A menu may already have its own selected item. Keep its priority and
-- native order. TouchMenu asks for the id again on each open.
local function focus(rows)
    if not rows or rows.open_on_menu_item_id_func then return end
    rows.open_on_menu_item_id_func = function()
        for _, row in ipairs(rows) do
            local selected = row.checked
            if row.checked_func then selected = row.checked_func() end
            if selected then
                row.menu_item_id = row.menu_item_id or tostring(row)
                return row.menu_item_id
            end
        end
    end
end

local function help(row, fields)
    if row.text then fields.text = row.text end
    if row.help_text then
        fields.help_text = P.label(row.help_text)
        if not (row.hold_callback or row.hold_callback_func or row.help_text_func) then
            fields.hold_callback = function()
                W.notice{ title = fields.text or _("Language support"), text = fields.help_text }
            end
            if not (row.callback or row.sub_item_table or row.sub_item_table_func or row.checked ~= nil
                    or row.checked_func or row.callback_func) then
                fields.callback = fields.hold_callback
                fields.keep_menu_open = true
            end
        end
    end
    return fields
end

local function scanLength(row, provider)
    local spec = P.options("spinwidget", row.callback)
    if not (spec and spec.title_text == _("Text scan length") and spec.callback and provider
            and provider.max_scan_length == spec.value) then return end
    return function(panel, width)
        local list = panel.item_table
        local function active()
            return not panel.closed and list == panel.item_table and (not row.enabled_func or row.enabled_func())
        end
        local widget = N.row{
            owner = panel, width = width, label = spec.title_text,
            icon = dir .. "kobo-menu-icons/ink/search.svg",
            valueWidth = math.floor(W.metrics("row").value*2.5),
            format = function(value)
                return require("ffi/util").template(_.ngettext("%1 character", "%1 characters", value), value)
            end,
            get = function() return provider.max_scan_length end,
            enabled = active, min = spec.value_min, max = spec.value_max,
            step = spec.value_step, default = spec.default_value,
            hold = function() W.notice{ title = spec.title_text, text = spec.info_text } end,
            set = function(value)
                if active() then spec.callback{ value = value } end
            end,
        }
        widget.height = widget:getSize().h
        return widget
    end
end

local function providerRow(row)
    local fields = help(row, {})
    if row.text == _("Deinflector information") and row.callback then
        fields.callback = P.notice(row.text, row.callback)
        fields.kobo_icon = "info"
    elseif N and P.source(row.callback, "japanese.koplugin/main.lua", 210, 235) then
        local provider = P.upvalue(row.callback, "self")
        if provider and type(provider.max_scan_length) == "number" then fields.kobo_widget = scanLength(row, provider) end
    end
    local result = P.branch(row, providerRow, fields)
    focus(result.sub_item_table)
    return result
end

local function fallback(row)
    if not row.callback then return row end
    local about = row.text == _("About additional UI fallback fonts")
    local function show(o)
        if not o.text or o.timeout or o.dismiss_callback then return end
        if about then return W.frame{ title = _("About fallback fonts"), body = P.label(o.text) } end
        local limit = require("ui/font").additional_fallback_max_nb
        if limit and o.text == require("ffi/util").template(
                _("The number of allowed additional fallback fonts is limited to %1.\nUncheck some of them if you want to add this one."), limit) then
            return W.frame{ title = _("Too many fallback fonts"), body = _("Turn one off to add this one.") }
        end
    end
    return setmetatable({ callback = function(...) return P.during("infomessage", show, row.callback, ...) end },
        { __index = row })
end

local function available()
    return Device:hasKeyboard() or Device:hasScreenKB()
end

-- A keyboard may be unplugged inside a dispatcher section. Guard both
-- its static rows and the choices it generates on demand.
local function binding(row, identity)
    local fields = {
        text = P.actionRow(row),
        enabled_func = function()
            return available() and row.enabled ~= false and (not row.enabled_func or row.enabled_func())
        end,
    }
    local function protect(run)
        return function(...)
            if available() then return run(...) end
        end
    end
    if row.callback then
        local editor = P.dispatcherEditor(row.callback, identity, available)
        if editor then fields.callback = editor
        elseif row.radio then
            fields.callback = P.guardedQuestion(row.callback, nil, available, identity)
        else
            fields.callback = protect(row.callback)
        end
    end
    if row.hold_callback then fields.hold_callback = protect(row.hold_callback) end
    local result = P.branch(row, function(child) return binding(child, identity) end, fields)
    if row.sub_item_table_func then result.sub_item_table_func = protect(result.sub_item_table_func) end
    return result
end

local function shortcut(row)
    if not (row.text_func and row.sub_item_table_func) then return row end
    local owner = P.upvalue(row.sub_item_table_func, "self")
    local key = P.upvalue(row.sub_item_table_func, "hotkey")
    -- Keep localized titles intact when a translation uses another order.
    local function parts()
        local text = row.text_func()
        local title, action = text:match("^(.-): %((.*)%)$")
        return title or text, P.actionLabel(action, owner and owner.hotkeys and owner.hotkeys[key])
    end
    local function identity()
        if owner and key then return owner.hotkeys and owner.hotkeys[key], Device.input.event_map end
        return row.text_func(), Device.input.event_map
    end
    local result = P.branch(row, function(child) return binding(child, identity) end, {
        text_func = function() return (parts()) end,
        mandatory_func = function() return select(2, parts()) end,
        enabled_func = function()
            return available() and row.enabled ~= false and (not row.enabled_func or row.enabled_func())
        end,
    })
    local build = result.sub_item_table_func
    result.sub_item_table_func = function(...)
        if not available() then return end
        local rows = build(...)
        focus(rows)
        return rows
    end
    return result
end

-- The plugin keeps ownership of detection and its event map. Replace
-- just its two timed messages and its error, preserving the timeout.
local function keyboardNotice(o)
    if o.timeout == 1 and (o.text == _("Keyboard connected") or o.text == _("Keyboard disconnected")) then
        return W.frame{ body = o.text, compact = true, tap_close = true, timeout = o.timeout }
    end
    local reason = type(o.text) == "string" and o.text:match("^Error opening keyboard:\n(.+)$")
    if reason then return W.frame{ title = _("Could not open keyboard"), body = reason } end
end

local function keyboardMessages(plugin, method, first, last)
    local run = plugin and plugin[method]
    if P.source(run, "externalkeyboard.koplugin/main.lua", first, last) then
        plugin[method] = function(...) return P.during("infomessage", keyboardNotice, run, ...) end
    end
end

local groupIcons = {
    [_("Cursor keys")] = "scroll", [_("Page-turn buttons")] = "page-button",
    [_("Function keys")] = "keyboard", [_("Alphabet keys")] = "type",
    [_("Alphabet keys (single key)")] = "type", [_("Gamepad")] = "tap",
}

-- A keyboard can connect or leave before the first visit to Settings.
function L.installKeyboard(keyboard)
    keyboardMessages(keyboard, "setupKeyboard", 368, 438)
    keyboardMessages(keyboard, "_onEvdevInputRemove", 258, 302)
end

function L.decorate(id, item)
    if not item then return end
    if id == "language" then
        local result = P.branch(item, function(row) return setmetatable({}, { __index = row }) end)
        focus(result.sub_item_table)
        return result
    elseif id == "language_support" then
        local result = P.branch(item, providerRow, help(item, {}))
        focus(result.sub_item_table)
        return result
    elseif id == "font_ui_fallbacks" then
        return P.branch(item, fallback)
    elseif id == "hotkeys" then
        if not available() then return end
        return P.branch(item, function(group)
            local rows = group.sub_item_table
            return P.branch(group, shortcut, { kobo_icon = groupIcons[group.text] or "keyboard",
                mandatory = rows and tostring(#rows) })
        end, { enabled_func = function()
            return available() and item.enabled ~= false and (not item.enabled_func or item.enabled_func())
        end })
    elseif id == "external_keyboard" then
        return P.branch(item, function(row)
            if row.text ~= _("Help") or not row.callback then return row end
            return setmetatable({ callback = P.notice(_("External keyboard"), row.callback) }, { __index = row })
        end)
    end
    return item
end

package.loaded.fern_language_tools = L
return L
