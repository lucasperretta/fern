-- Present the registered menu trees in the panel. The loader, user patch
-- manager and Profiles still own all mutations, confirmations and restarts.
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local W = package.loaded.fern_window or dofile(dir .. "FernWindow.lua")
local N = package.loaded.fern_number or dofile(dir .. "FernNumber.lua")
local UI = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template
local util = require("util")
local P = {}

local function label(text)
    -- Leave paths, addresses, filenames and longer words intact.
    return (text:gsub("%S+", function(token)
        if token:match("^[%(\"'%[]*KOReader[.,;:!?)\"'%]]*$") then
            return token:gsub("KOReader", "Fern")
        end
    end))
end

local function project(source, fields)
    return setmetatable(fields or {}, { __index = source })
end

-- Only while calling a native action that constructs a dialog synchronously.
-- Return an unshown widget: the native code shows it and may close that
-- exact instance later. Restore inherited methods too, even after an error.
local function during(kind, adapt, run, ...)
    local class = require("ui/widget/" .. kind)
    local original, inherited = rawget(class, "new"), class.new
    function class:new(spec, ...)
        if self == class and type(spec) == "table" then
            local window = adapt(spec)
            if window then return window end
        end
        return inherited(self, spec, ...)
    end
    local ok, result = pcall(run, ...)
    class.new = original
    if not ok then error(result, 0) end
    return result
end

function P.source(fn, path, first, last)
    if type(fn) ~= "function" then return false end
    local info = debug.getinfo(fn, "S")
    return info.source:sub(-#path) == path and info.linedefined == first and info.lastlinedefined == last
end

function P.upvalue(fn, name)
    for i = 1, 255 do
        local key, value = debug.getupvalue(fn, i)
        if not key then break end
        if key == name then return value end
    end
end

-- These two names come from the dispatcher. Require its action key too:
-- the same words in an assigned value or a profile name belong to the reader.
function P.actionLabel(text, actions)
    if type(actions) == "table" then
        if actions.restart ~= nil and text == _("Restart KOReader") then return _("Restart Fern") end
        if actions.exit ~= nil and text == _("Exit KOReader") then return _("Exit Fern") end
    end
    return text
end

function P.actionRow(row)
    if row.text and P.source(row.callback, "frontend/dispatcher.lua", 896, 899) then
        local key = P.upvalue(row.callback, "k")
        if key == "restart" or key == "exit" then return P.actionLabel(row.text, { [key] = true }) end
    end
end

-- These pinned callbacks do nothing before creating their editor. Stop at
-- its constructor to use the exact bounds, defaults and setter in FernNumber.
function P.options(kind, callback, panel)
    local token, spec = {}, nil
    local ok, err = pcall(during, kind, function(o)
        spec = o
        error(token, 0)
    end, callback, panel)
    if err == token then return spec end
    if not ok then error(err, 0) end
end

local function notice(title, callback)
    return function(...)
        return during("infomessage", function(o)
            if type(o.text) == "string" and not (o.timeout or o.dismiss_callback or o.show_delay) then
                return W.frame{ title = title, body = o.text }
            end
        end, callback, ...)
    end
end

local function current(panel, list)
    return not panel.closed and panel.item_table == list
end

-- A dispatcher may replace an entry or edit the same table in place.
-- Recheck the page, target, keyboard and contents when the window answers.
local function guard(panel, identity, available)
    local list = panel.item_table
    local target, keyboard = identity()
    local before, map = util.tableDeepCopy(target), util.tableDeepCopy(keyboard)
    return function()
        local entry, input = identity()
        return current(panel, list) and (not available or available()) and input == keyboard
            and entry == target and util.tableEquals(entry, before) and util.tableEquals(input, map)
    end
end

-- Gesture bindings reach the panel directly from Dispatcher:addSubMenu.
-- Profiles and shortcuts already wrap this callback when building their rows.
function P.arrangeGesture(callback)
    if not P.source(callback, "frontend/dispatcher.lua", 1123, 1125) then return end
    local location, key = P.upvalue(callback, "location"), P.upvalue(callback, "settings")
    if location and key then
        return P.dispatcherEditor(callback, function() return location[key] end)
    end
end

function P.dispatcherEditor(callback, identity, available)
    local kind
    if P.source(callback, "frontend/dispatcher.lua", 910, 932)
            or P.source(callback, "frontend/dispatcher.lua", 948, 976) then
        kind = "spinwidget"
    elseif P.source(callback, "frontend/dispatcher.lua", 1123, 1125) then
        kind = "sortwidget"
    else return end
    return function(panel, ...)
        if available and not available() then return end
        local valid = guard(panel, identity, available)
        local function protect(run)
            if not run then return end
            return function(...)
                if valid() then return run(...) end
            end
        end
        return during(kind, function(o)
            -- The dispatcher writes a separator as soon as its callback
            -- runs. Keep the checks local until Save accepts the order.
            local pending = {}
            for _, item in ipairs(o.item_table or {}) do
                local toggle, checked = item.callback, item.checked_func
                if toggle and checked and o.underscore_checked_item then
                    local initial = not not checked()
                    item.checked_func = function() return initial ~= (pending[toggle] == true) end
                    item.callback = protect(function() pending[toggle] = not pending[toggle] end)
                end
            end
            local save = o.callback
            o.callback = save and protect(function(...)
                for toggle, changed in pairs(pending) do if changed then toggle() end end
                return save(...)
            end)
            o.option_callback = protect(o.option_callback)
        end, callback, panel, ...)
    end
end

local function question(o, detail, valid, parent, close_stale)
    if type(o.ok_callback) ~= "function" or type(o.text) ~= "string" or o.extra_buttons or o.other_buttons
            or o.dismissable == false then return end
    local title, body = o.text:match("^(.-)\n\n(.+)$")
    return W.frame{ title = title or o.text, body = body or detail, parent = parent,
        actions = {
            { id = "cancel", label = o.cancel_text or _("Cancel"), cancel = true, run = o.cancel_callback },
            W.primary(o.ok_text or _("OK"), function()
                if valid() then o.ok_callback() end
            end, not close_stale and valid or nil),
        } }
end

-- Use only the actions pluginloader offers for this instance. A separator
-- is an empty row. A changed layout goes back to its native dialog.
local function pluginDialog(o, panel, row, name)
    if type(o.title) ~= "string" or type(o.buttons) ~= "table" then return end
    local title, description = o.title:match("^(.-)\n\n(.*)$")
    if not title then return end
    title = name or title
    local buttons = {}
    for _i, group in ipairs(o.buttons) do
        if #group > 1 then return end
        if #group == 1 then
            local b = group[1]
            if not (b.text and b.callback) or b.hold_callback or b.enabled_func or b.enabled == false then return end
            buttons[#buttons+1] = b
        end
    end
    if #buttons < 1 or #buttons > 4 then return end
    local list, checked = panel.item_table, row.checked_func()
    local function valid()
        return current(panel, list) and row.checked_func() == checked
            and (not row.enabled_func or row.enabled_func())
    end
    local text = label(description:gsub("%s+$", ""))
    local function body(win, x, y, width, m, room)
        local top, height, boxes = y, 0, {}
        for i, b in ipairs(buttons) do
            local box = win:limitText(win:box(label(b.text), m.text, width-88), 136)
            boxes[i] = { text = box, h = math.max(106, box:getSize().h+26) }
            height = height + boxes[i].h
        end
        if text ~= "" and not win.subtitleShown then
            y = y+win:paragraph(text, x+2, y+6, width-12, room-height-18, 34)+18
        end
        for i, b in ipairs(buttons) do
            local box, h = boxes[i].text, boxes[i].h
            if i > 1 or not win.subtitleShown then win:rect(x, y, width, m.line, "line") end
            win:icon(dir .. "kobo-menu-icons/ink/" .. (i == 1 and "power" or "trash") .. ".svg",
                48, x+8, y+(h-48)/2)
            win:place(box, x+76, y+(h-box:getSize().h)/2)
            win:target("plugin"..i, x, y, width, h, function()
                local function prompt(spec)
                    local run = spec.ok_callback
                    if type(run) ~= "function" or spec.ok_text ~= _("Delete") then return end
                    return question(project(spec, { ok_callback = notice(_("Delete plugin"), run) }),
                        title, function() return not win.closed and valid() end, win)
                end
                during("confirmbox", prompt, b.callback)
            end, valid)
            y = y+h
        end
        return y-top
    end
    return W.frame{ title = title, subtitle = text ~= "" and text or nil, buildBody = body }
end

local function count(rows)
    return function()
        local enabled = 0
        for _, item in ipairs(rows) do
            if item.checked_func and item.checked_func() then enabled = enabled+1 end
        end
        return enabled .. " / " .. #rows
    end
end

local function plugin(row)
    if not (row.hold_callback and row.checked_func and row.text) then return row end
    local name
    if row.text == _("Tweak document settings") and type(row.hold_callback) == "function" then
        local owner = P.upvalue(row.hold_callback, "plugin")
        if type(owner) == "table" and owner.name == "docsettingtweak" then name = _("Folder defaults") end
    end
    return project(row, {
        text = name,
        hold_callback = function(panel, ...)
            if panel.closed or row.enabled_func and not row.enabled_func() then return end
            return during("buttondialog", function(o) return pluginDialog(o, panel, row, name) end,
                row.hold_callback, panel, ...)
        end,
    })
end

local function map(list, convert)
    local rows = {}
    for k, v in pairs(list) do if type(k) ~= "number" then rows[k] = v end end
    for i, row in ipairs(list) do rows[i] = convert(row, i) end
    return rows
end

local function group(row, i, is_plugin)
    local entries = row.sub_item_table
    if not entries then
        if not is_plugin and row.callback and (i == 1 or i == 2) then
            local title = i == 1 and _("About patch management") or _("Patches executed")
            return project(row, { kobo_icon = i == 1 and "info" or "list-checks",
                callback = notice(title, row.callback) })
        end
        return row
    end
    return project(row, {
        kobo_icon = is_plugin and (i == 1 and "puzzle" or "account") or "time",
        mandatory_func = count(entries),
        sub_item_table = is_plugin and map(entries, plugin) or entries,
    })
end

-- Keep the registered table's metadata and defer all generated submenus
-- until opened. Search and Back see the same items as taps.
local function branch(item, convert, fields)
    local row = project(item, fields)
    if item.sub_item_table then row.sub_item_table = map(item.sub_item_table, convert) end
    if item.sub_item_table_func then
        row.sub_item_table_func = function(...)
            local children = item.sub_item_table_func(...)
            if children then return map(children, convert) end
        end
    end
    return row
end

local function guardedQuestion(callback, name, available, identity, deleting)
    return function(panel, ...)
        local valid = guard(panel, identity, available)
        if not valid() then return end
        return during("confirmbox", function(o)
            if deleting and o.text == _("Do you want to delete this profile?") then
                o = project(o, { text = _("Delete this profile?") })
                local detail = T(_("‘%1’ and its list of actions are lost. What the actions already changed stays."), name)
                return question(o, detail, valid, nil, true)
            end
            return question(o, name, valid, nil, true)
        end, callback, panel, ...)
    end
end

-- A custom delay of exactly three seconds and an interval starting
-- at this minute are valid even if the draft has not changed. Keep Set
-- separate from the two draft controls so those choices stay possible.
local function editTime(row, isClock, identity)
    return function(panel)
        local valid = guard(panel, identity)
        local o = P.options(isClock and "datetimewidget" or "spinwidget", row.callback, panel)
        if not o then return end
        if not o.callback or (isClock and not (o.hour and o.min)) or (not isClock and not o.value) then
            return row.callback(panel)
        end
        local draft = { hour = o.hour, min = o.min, value = o.value }
        local metrics = W.metrics()
        local function number(key, text, low, high, step)
            return N.row{
                width = metrics.width - 2*(metrics.inset + metrics.edge),
                min = low, max = high, step = step, label = text, enabled = valid,
                get = function() return draft[key] end,
                set = function(value) draft[key] = value end,
            }
        end
        local controls = require("ui/widget/verticalgroup"):new{}
        if isClock then
            controls[1] = number("hour", _("Hour"), 0, 23)
            controls[2] = number("min", _("Minute"), 0, 59)
        else
            controls[1] = number("value", _("Seconds"), o.value_min, o.value_max, o.value_hold_step)
        end
        local function set()
            if valid() then o.callback(draft) end
        end
        local window = W.frame{ title = o.title_text, body = controls, actions = {
            { id = "cancel", label = _("Cancel"), cancel = true },
            W.primary(o.ok_text or _("Set"), set),
        } }
        for _, control in ipairs(controls) do control.owner = window end
        UI:show(window)
    end
end

local profilePath = "profiles.koplugin/main.lua"

-- Keep the native field, keyboard, draft and auxiliary buttons. Its
-- name checks, path expansion and Show actions supply the notice content.
local function editField(callback, owner, name, action)
    return function(panel, ...)
        local list = panel.item_table
        local target = name and owner and owner.data[name]
        local function field(o)
            if not o.buttons then return end
            local message
            local naming = o.title == _("Enter profile name") and owner
            if naming and action == "rename" then
                o.title = _("Rename profile")
            elseif naming and action == "duplicate" then
                o.title = _("Duplicate profile")
                o.input = T(_("%1 copy"), name)
            end
            for _i, group in ipairs(o.buttons) do
                for _j, button in ipairs(group) do
                    if button.callback and button.id ~= "close" then
                        local run = button.callback
                        local saveName = naming and button.text == _("Save")
                        if saveName and action == "rename" then button.text = _("Rename") end
                        if button.text == _("Show") or button.text == _("Info") then run = notice(o.title, run) end
                        button.callback = function(...)
                            if not current(panel, list) or not UI:isWidgetShown(o) then return end
                            if target and owner.data[name] ~= target then return end
                            if saveName then
                                -- The native handler closes the keyboard before
                                -- checking uniqueness. Check first to retain the draft.
                                local draft = o:getInputText()
                                local errorText
                                if draft == "" then errorText = _("Write a name first.")
                                elseif owner.data[draft] and not (action == "rename" and draft == name) then
                                    errorText = T(_("Profile already exists: %1"), draft)
                                end
                                if errorText then
                                    if message then
                                        message:setText(errorText)
                                    else
                                        message = require("ui/widget/textwidget"):new{
                                            text = errorText, face = require("ui/font"):getFace("cfont", 16),
                                            max_width = o:getAddedWidgetAvailableWidth(),
                                        }
                                        o:addWidget(message, nil, true)
                                        if o.vgroup then o.vgroup:resetLayout() end
                                        if o.dialog_frame then o.dialog_frame.dimen = nil end
                                        if o.movable then o.movable.dimen = nil end
                                    end
                                    UI:setDirty(o, "ui")
                                    return
                                end
                            end
                            return run(...)
                        end
                    end
                end
            end
        end
        return during("inputdialog", field, callback, panel, ...)
    end
end

local profileIcons = {
    [_("New")] = "plus", [_("New with current book settings")] = "book",
    [_("Auto-executing")] = "timer", [_("Execute")] = "play", [_("Duplicate")] = "copy",
    [_("Delete")] = "trash", [_("Auto-execute")] = "timer",
}
local fieldsAt = { [104]=true, [119]=true, [808]=true, [954]=true, [1024]=true }

-- A profile's native actions capture its data table. Dispatcher replaces
-- that table on Nothing. Rebind the entire page on that rare change, so
-- even a row retained on the Back stack uses fresh native callbacks.
local function liveActions(owner, build, name, actions)
    local entry = owner.data[name]
    local function live()
        local saved = owner.data[name]
        if saved ~= entry then
            entry, actions = saved, nil
            if saved then
                for _, candidate in ipairs(build(owner)) do
                    if candidate.name == name then actions = candidate.sub_item_table break end
                end
            end
        end
        return actions
    end
    return map(actions, function(row, i)
        local fields = {}
        for _, key in ipairs{ "callback", "checked_func", "text_func", "hold_callback", "sub_item_table_func" } do
            if row[key] then
                fields[key] = function(...)
                    local rows = live()
                    local active = rows and rows[i]
                    if active and active[key] then return active[key](...) end
                end
            end
        end
        return project(row, fields)
    end)
end

local function triggerCount(owner, name)
    return function()
        local count, seen = 0, {}
        for _, profiles in pairs(owner.autoexec) do
            if name then
                if profiles[name] then count = count + 1 end
            else
                for key in pairs(profiles) do
                    if not seen[key] then seen[key], count = true, count+1 end
                end
            end
        end
        return count > 0 and tostring(count) or ""
    end
end

local function profileRow(row, i, owner, build, name, onProfile)
    local fields = {}
    local profile = row.name and row.sub_item_table
    name = row.name or name
    local function identity() return owner and owner.data[name] end
    if profile then
        fields.kobo_icon, fields.kobo_panel_label = "actions", name
        if owner then
            row = project(row, { sub_item_table = liveActions(owner, build, name, profile) })
            fields.mandatory_func = function()
                local entry = identity()
                if entry and entry.settings.show_as_quickmenu then return _("QuickMenu") end
                if entry and entry.settings.execute_one_by_one then return _("Execute one by one") end
            end
        end
    elseif row.text and not row.name then
        fields.kobo_icon = profileIcons[row.text]
        fields.text = P.actionRow(row)
        -- Never rewrite interpolated profile names, file paths or values.
        if row.text == _("on KOReader start") then fields.text = _("on Fern start") end
        if owner and (row.text == _("Auto-executing") or row.text == _("Auto-execute")) then
            fields.mandatory_func = triggerCount(owner, name)
            fields.checked_func = false
        end
    end
    if onProfile and (i == 1 or i == 2) and owner then
        fields.enabled_func = function()
            local entry = identity()
            return entry and util.tableSize(entry) > (entry.settings and 1 or 0) or false
        end
        fields.callback = function(...)
            if fields.enabled_func() then return row.callback(...) end
        end
    elseif onProfile and i == 7 then fields.text = _("Rename…")
    elseif onProfile and i == 8 then fields.text = _("Duplicate…")
    elseif onProfile and i == 9 then fields.text = _("Delete…")
    elseif onProfile and i == 6 and row.text_func and owner then
        fields.text, fields.text_func = _("Edit actions"), false
        fields.mandatory_func = function()
            local entry = identity()
            return P.actionLabel(require("dispatcher"):menuTextFunc(entry), entry)
        end
    end
    if row.callback then
        local editor = owner and P.dispatcherEditor(row.callback, identity)
        if editor then fields.callback = editor
        elseif onProfile and row.text == _("Delete") then
            fields.callback = guardedQuestion(row.callback, name, nil, identity, true)
        elseif onProfile and (i == 7 or i == 8) then
            fields.callback = editField(row.callback, owner, name, i == 7 and "rename" or "duplicate")
        elseif N and P.source(row.callback, profilePath, 616, 634) then
            fields.callback = editTime(row, false, identity)
        elseif N and P.source(row.callback, profilePath, 665, 686) then
            fields.callback = editTime(row, true, identity)
        elseif row.radio and row.text == _("Nothing") then
            fields.callback = guardedQuestion(row.callback, name, nil, identity)
        elseif row.keep_menu_open or row.check_callback_updates_menu then
            local info = debug.getinfo(row.callback, "S")
            if info.source:sub(-#profilePath) == profilePath and fieldsAt[info.linedefined] then
                fields.callback = editField(row.callback, owner, name)
            end
        end
    end
    if row.hold_callback and row.events then fields.hold_callback = guardedQuestion(row.hold_callback, name, nil, identity) end
    return branch(row, function(child, index)
        return profileRow(child, index, owner, build, name, profile ~= nil)
    end, fields)
end

local function profileList(list, owner, build)
    local rows = map(list, function(row, i) return profileRow(row, i, owner, build) end)
    if rows[2] and rows[2].text == _("New with current book settings") and rows[2].enabled == false then
        table.remove(rows, 2)
    end
    return rows
end

-- Profiles registers before its Start event. Guard Execute then, even
-- if this reader never opens the panel. The source check also prevents
-- wrapping the same instance twice.
function P.installProfiles(profiles)
    local execute = profiles.executeAutoExec
    if P.source(execute, profilePath, 1238, 1285) then
        function profiles:executeAutoExec(name, event)
            local profile = self.data[name]
            if not (profile and profile.settings.auto_exec_ask) then return execute(self, name, event) end
            return during("confirmbox", function(o)
                if o.ok_text == _("Execute") then
                    return question(o, name, function() return self.data[name] == profile end)
                end
            end, execute, self, name, event)
        end
    end
end

function P.decorate(id, item, ui)
    if not item then return end
    if id == "patch_management" and P.source(item.sub_item_table_func,
            "ui/elements/patch_management.lua", 108, 161) then
        -- The native registration snapshots filenames before the first
        -- rename. Rebuild that snapshot only when entering Manage patches.
        local path = "frontend/ui/elements/patch_management.lua"
        return project(item, { sub_item_table_func = function()
            local ok, fresh = pcall(dofile, path)
            if not ok or type(fresh) ~= "table" or not fresh.sub_item_table_func then
                return map(item.sub_item_table_func(), group)
            end
            return map(fresh.sub_item_table_func(), group)
        end })
    elseif id == "plugin_management" or id == "patch_management" then
        return branch(item, function(row, i) return group(row, i, id == "plugin_management") end)
    elseif id == "profiles" then
        local profiles = ui and ui.profiles
        if profiles and P.source(profiles.getSubMenuItems, profilePath, 98, 294) then
            -- New, Rename, Duplicate and Delete replace panel.item_table
            -- directly, bypassing the registered entry on the way back.
            local build = profiles.getSubMenuItems
            function profiles:getSubMenuItems(...)
                return profileList(build(self, ...), self, build)
            end
            profiles.fern_profile_rows = true
        end
        if profiles and profiles.fern_profile_rows then return item end
        if item.sub_item_table then return project(item, { sub_item_table = profileList(item.sub_item_table) }) end
        return branch(item, profileRow)
    end
    return item
end

P.branch, P.during, P.label, P.notice, P.guardedQuestion = branch, during, label, notice, guardedQuestion
package.loaded.fern_extensions = P
return P
