-- Bluetooth device list. Keep power, discovery and route ownership in the
-- status bar and Audiobook Read-Along, including work that outlives this view.
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local W = package.loaded.fern_window or dofile(dir .. "FernWindow.lua")
local Actions = dofile(dir .. "FernConnectionActions.lua")
local UI = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local Geom = require("ui/geometry")
local _ = require("gettext")
local util = require("util")
local M = {}
local min, max, floor = math.min, math.max, math.floor
local function u(n) return floor(n * min(Screen:getWidth(), Screen:getHeight()) / 420 + 0.5) end
local function landscape() return Screen:getWidth() > Screen:getHeight() end

local function name(p, d)
    return util.fixUtf8(p.bt_ui.names.display(d.address, d.name), "�")
end

local function current(p)
    return not p.closed and p.plugin and not p.plugin._bt_closed and not p.plugin._bt_suspended
end

local function link(c, id, label, icon, x, y, w, h, run, centered)
    local gap = icon and u(25) or 0
    local box = c:box(label, u(14), w-gap, { fg = "accent", bold = true,
        align = centered and "center" or "left" })
    h = max(h, box:getSize().h)
    if icon then c:icon(icon, u(18), x, y+(h-u(18))/2) end
    c:place(box, x+gap, y+(h-box:getSize().h)/2)
    c:target(id, x, y, w, h, run)
    return h
end

-- Only the device rows scroll. A refresh can follow a change of orientation
-- or a radio event, so drop the old crop buffer and all old targets together.
local function rows(c, x, y, w, room, build)
    if c[1] then
        if c.scroll then c.scroll:onCloseWidget() end
        c[1]:free()
        c[1], c.scroll = nil, nil
    end
    local body = W._row(function(row)
        local h = build(row, w)
        row:rect(0, 0, w, h, "paper")
        table.insert(row.items, 1, table.remove(row.items))
        return w, h
    end, c)
    local h = body:getSize().h
    c.list = body
    if h > room then
        local Scroll = require("ui/widget/container/scrollablecontainer")
        c.scroll = Scroll:new{ dimen = Geom:new{ x = 0, y = 0, w = w+u(5), h = room },
            scroll_bar_width = u(1.5), show_parent = c, body }
        h = room
    end
    c[1] = c.scroll or body
    c:place(c[1], x, y)
    return h
end

local function rule(c, x, y, w)
    c:rect(x, y, w, u(1), "rule")
end

local function heading(c, x, y, w, title, toggle, powered, compact)
    local size, target = u(23), u(44)
    local available = w-u(33)-target-(toggle and u(73) or u(10))
    local label = c:limitText(c:box(title, u(compact and 16 or 18), available, { bold = true }), u(90))
    local h = max(u(compact and 42 or 55), label:getSize().h+u(16))
    local cy = y+h/2
    c:icon("bluetooth", size, x, cy-size/2)
    c:place(label, x+u(33), cy-label:getSize().h/2)
    local right = x+w-target
    if toggle then
        local tx = right-u(63)
        local sx = tx+u(4.5)
        c:rect(sx, cy-u(12.5), target, u(25), powered and "fill" or "muted", u(12), not powered and u(2) or nil)
        c:rect(sx+u(powered and 23 or 4), cy-u(8.5), u(17), u(17), powered and "white" or "muted", u(8))
        c:target("power", tx, cy-target/2, u(53), target, toggle)
    end
    c:icon("x", u(18), right+u(13), cy-u(9), "ink")
    c:target("close", right, cy-target/2, target, target, function() c:onBack() end)
    rule(c, x, y+h-u(1), w)
    return y+h
end

-- Hide a parent while its replacement paints. In particular, the question
-- never shares a frame with a second set of live device controls.
local function hide(p)
    if p.hidden then return end
    p.hidden = p.paintTo
    p.paintTo = function() end
    UI:setDirty("all", "ui", p.dimen)
end
local function restore(p)
    if p.closed then return end
    if p.held then return p:close() end
    if p.hidden then p.paintTo, p.hidden = p.hidden, nil end
    p:refreshSoon()
end

-- The shared question asks under this window's own heading.
local Question = { primary = W.primary }
function Question.question(s)
    local win = W.frame{ kind = s.kind, width = u(372), parent = s.parent,
        buildBody = function(c, x, y, w)
            local start = y
            x, w = x+u(2), w-u(4)
            y = heading(c, x, y, w, s.title)+u(19)
            local body = c:box(s.consequence, u(15), w)
            c:place(body, x, y)
            return y+body:getSize().h+u(8)-start
        end,
        actions = { { label = _("Cancel"), cancel = true, run = s.cancel }, s.primary } }
    UI:show(win)
    return win
end

local function forget(p, d)
    local title = name(p, d)
    hide(p)
    local function confirm()
        if not current(p) then return restore(p) end
        local ok, removed = pcall(p.bt_ui.forgetDevice, p.plugin, d.address)
        if ok and removed then
            if p.updated then p.updated() end
            if p.context and p.context.onChanged then p.context.onChanged("bluetooth") end
            restore(p)
            W.notice{ kind = "status", title = _("Device forgotten"), text = title,
                cancel = { label = _("Close") } }
            return
        end
        -- Return to the actual device list so its switch and footer still
        -- use the same native actions. Settings has no list under its sheet.
        local list = p
        if p.held then
            local chrome = package.loaded.kobo_reader_chrome
            local popups = chrome and chrome.StatusPopups
            if popups and popups.open and p.plugin.ui and p.plugin.bt_manager:isPowered() then
                list = popups.open("bluetooth", p.plugin.ui)
            end
        end
        if list and list.api then
            if p.held then list.updated = p.updated; p:close() end
            list.forgetFailed = d
            restore(list)
        else
            -- Without the optional status bar, settings can still retry.
            UI:show(W.frame{ parent = p, kind = "status", title = title,
                body = _("Couldn’t forget it. Check that it is still saved."),
                actions = { { label = _("Dismiss"), cancel = true, run = function() restore(p) end },
                    W.primary(_("Retry"), function() forget(p, d) end) } })
        end
    end
    return Actions.forget(Question, p, title, confirm, function() restore(p) end, true)
end

local function rename(p, d)
    hide(p)
    local names = p.bt_ui.names
    local original = names.original(d.address, d.name)
    local title = name(p, d)
    local field, dialog, failed
    local function save(reset)
        if not dialog or dialog.closed or not current(p) then return end
        local ok, saved = pcall(names.set, d.address, reset == true and "" or field:getText(), original)
        if not ok or not saved then
            failed = true
            dialog:refresh()
            return
        end
        if p.updated then p.updated() end
        p.returnFocus = d.address.."-actions"
        dialog:close()
    end
    local function form(c, x, y, w, metrics)
        local land, start = landscape(), y
        x, w = x+u(2), w-u(4)
        y = heading(c, x, y, w, _("Rename device"), nil, nil, land)+u(4)
        local col = land and floor((w-u(12))/2) or w
        local left = x+w-col
        local top = y
        local label = c:box(title, u(land and 14 or 16), col, { bold = true })
        -- Wrap the name and let unusually long ones scroll independently
        -- of the error, field and buttons above the keyboard.
        label = c:limitText(label, u(land and 40 or 44))
        c:place(label, x, y)
        y = y+label:getSize().h
        local detail = c:box(_("This name appears only in Fern."), u(13), col, { fg = "muted" })
        c:place(detail, x, y)
        y = y+detail:getSize().h+u(3)
        if not land then top = y end
        local inset, pad = u(10), u(6)
        if not field or field.width ~= col-2*inset then
            local draft = field and field:getText() or title
            local reopen = field and field:isKeyboardVisible()
            if field then field:onCloseKeyboard(); field:onCloseWidget() end
            field = require("ui/widget/inputtext"):new{
                id = "device-name", parent = c, text = draft, hint = original, scroll = true,
                width = col-2*inset, height = u(32), padding = 0, bordersize = 0,
                margin = 0, enter_callback = function() save() end,
            }
            c[1] = field
            -- Rotation creates a new field. Tapping it after the keyboard
            -- was hidden must still move the editor clear of the keyboard.
            local showKeyboard = field.onShowKeyboard
            function field:onShowKeyboard(...)
                local result = showKeyboard(self, ...)
                if c.keyboardHidden then c:onKeyboardHeightChanged() end
                return result
            end
            if reopen then field:onShowKeyboard() end
        end
        local height = field:getSize().h+2*pad
        c:rect(left, top, col, height, "muted", u(6), u(1.4))
        c:place(field, left+inset, top+pad)
        local bottom = top+height
        if land then y = max(y, bottom) else y = bottom end
        if failed then
            local warning = c:box(_("Couldn’t save this name."), u(land and 14 or 16), col, { bold = true })
            local hint = c:box(_("Check the name and try again."), u(13), col)
            c:place(warning, x, y+u(3))
            y = y+u(4)+warning:getSize().h
            c:place(hint, x, y)
            y = y+hint:getSize().h
        end
        y = y+link(c, "reset", _("Reset to original name"), nil, x, y, col, u(land and 26 or 36), function()
            save(true)
        end)
        if land then
            -- The buttons occupy the right column under the field, beside
            -- the error and Reset. Reserve both columns' measured heights.
            c.actionX, c.actionW = left, col
            local footer = metrics.top+metrics.height+metrics.bottom
            return max(bottom, y+u(3)-footer)-start
        end
        return y-start-u(8)
    end
    local spec = { parent = p, kind = "status", width = u(landscape() and 505 or 372), buildBody = form,
        actions = { { label = _("Cancel"), cancel = true, id = "cancel" }, W.primary(_("Save"), save) },
        onClose = function() field:onCloseKeyboard(); restore(p) end }
    dialog = W.frame(spec)
    local close, layout = dialog.close, dialog.layout
    function dialog:close(reason)
        -- Keep the editor and draft until the write succeeds.
        if reason ~= "primary" then return close(self, reason) end
    end
    local box = dialog.box
    function dialog:box(text, size, width, opts)
        -- Measure button labels at the final width before FernWindow lays
        -- out the frame, including any wrapping in a translation.
        if landscape() and opts and opts.align == "center" then
            local m = W.metrics("status")
            local col = floor((spec.width-2*(m.inset+m.edge)-u(4)-u(12))/2)
            width = floor((col-m.gap)/2)-36
        end
        return box(self, text, size, width, opts)
    end
    function dialog:layout()
        spec.width = u(landscape() and 505 or 372)
        layout(self)
        if landscape() then
            -- Move the two shared controls and their hit areas as one row.
            local gap = W.metrics("status").gap
            local width = floor((self.actionW-gap)/2)
            for i = 2, 1, -1 do
                local hit = self:control(i == 1 and "cancel" or "primary")
                local left = self.actionX+(i-1)*(width+gap)
                for _, item in ipairs(self.items) do
                    if item.y == hit.y and item.x == hit.x and item.w == hit.w then
                        item.x, item.w = left, width
                    elseif item.widget and item.y >= hit.y and item.x == hit.x+18 then
                        item.x = left+18
                    end
                end
                hit.x, hit.w = left, width
            end
        end
        local kb = field:getKeyboardDimen()
        local available = Screen:getHeight()-(self.keyboardHidden and 0 or kb.h)
        self.dimen.y = max(0, floor((available-self.dimen.h)/2))
    end
    function dialog:onKeyboardHeightChanged()
        self.keyboardHidden = not field:isKeyboardVisible()
        if not self.closed then self:refresh() end
    end
    local gesture = dialog.onGesture
    function dialog:onGesture(event)
        if event.ges == "tap" and field:isKeyboardVisible() and not self.dimen:contains(event.pos) then
            if not field:getKeyboardDimen():contains(event.pos) then
                field:onCloseKeyboard()
                self:onKeyboardHeightChanged()
            end
            return true
        end
        return gesture(self, event)
    end
    dialog.is_always_active = true
    dialog:layout()
    UI:show(dialog)
    if not ((Device:hasKeyboard() or Device:hasScreenKB()) and G_reader_settings:nilOrFalse("virtual_keyboard_enabled")) then
        field:onShowKeyboard()
    end
    return dialog
end

local function actions(p, d)
    local choices = {}
    local function item(id, text, icon, run)
        choices[#choices+1] = { id = id, text = text, icon = icon, run = run }
    end
    if not p.held and d.connected then
        item("connection", _("Disconnect"), "bluetooth", function()
            restore(p)
            p.api.connect(p, d, true)
        end)
    end
    item("rename", _("Rename…"), dir.."kobo-menu-icons/ink/pen.svg", function() rename(p, d) end)
    if d.paired then item("forget", _("Forget device…"), "book-action-trash", function() forget(p, d) end) end
    item("cancel", _("Cancel"), nil, function() restore(p) end)
    return name(p, d), choices
end

local function choiceList(c, x, y, w, room, title, choices, p)
    local top = y
    y = heading(c, x, y, w, title)
    if c.held then
        local address = c:box(c.address, u(13), w, { fg = "muted" })
        c:place(address, x, y+u(6))
        y = y+address:getSize().h+u(6)
    end
    y = y+u(8)
    local h = rows(c, x, y, w, room-(y-top)-u(8), function(row)
        local dy = 0
        for i, choice in ipairs(choices) do
            if i > 1 then rule(row, 0, dy, w) end
            local inset = choice.icon and u(29) or 0
            local label = row:box(choice.text, u(15), w-inset)
            local height = max(u(44), label:getSize().h+u(8))
            if choice.icon then row:icon(choice.icon, u(21), 0, dy+(height-u(21))/2, "ink") end
            row:place(label, inset, dy+(height-label:getSize().h)/2)
            row:target(choice.id, 0, dy, w, height, function()
                if c.closed or c.hidden or not current(p) then return end
                if c ~= p then c:close() end
                choice.run()
            end)
            dy = dy+height
        end
        return dy
    end)
    if c.held then c.footTop, c.footHeight = y, h+u(8) end
    return y+h+u(8)-top
end

local function sheet(p, title, choices)
    hide(p)
    local win = W.frame{ kind = "status", width = u(372), parent = p, buildBody = function(c, x, y, w, _, room)
        return choiceList(c, x, y, w, room, title, choices, p)
    end }
    win.cancel = function() restore(p) end
    UI:show(win)
    return win
end

-- Which device a tap means is looked up again in the list as it is by then.
local function choose(p, d)
    local function listed()
        local list = {}
        for i, dev in ipairs(p.bt_snapshot.devices) do list[i] = { id = dev.address, device = dev } end
        return list
    end
    return Actions.resolve(listed, d and d.address, function(list, select)
        local count, choices = {}, {}
        for _i, item in ipairs(list) do
            local title = name(p, item.device)
            count[title] = (count[title] or 0)+1
        end
        for _i, item in ipairs(list) do
            local title = name(p, item.device)
            if count[title] > 1 then title = title.." · "..item.id end
            choices[#choices+1] = { id = item.id, text = title, run = function() select(item.id) end }
        end
        table.insert(choices, { id = "cancel", text = _("Cancel"), run = function() restore(p) end })
        return sheet(p, _("Which device?"), choices)
    end, function(item)
        return sheet(p, actions(p, item.device))
    end, function() restore(p) end)
end

-- Keep the action row FernWindow measured, including its translated labels
-- and hit areas. The two navigation links belong below that row.
local function putLinksLast(p)
    if not p.footTop or not p.spec.actions then return end
    local start, h = p.footTop, p.footHeight
    local room = p.dimen.h-W.metrics("status").edge-start-h
    local function move(item)
        if item.y >= start+h then item.y = item.y-h
        elseif item.y >= start then item.y = item.y+room end
    end
    for _, item in ipairs(p.items) do move(item) end
    for _, hit in ipairs(p.controls) do move(hit) end
end

function M.hold(plugin, ui, d, connect, updated)
    local p
    local action = W.primary(d.connected and _("Disconnect") or _("Connect"), connect, function()
        return not plugin._bt_closed and not plugin._bt_suspended
    end)
    action.id = "connection"
    p = W.frame{ kind = "status", width = u(372), actions = { action },
        buildBody = function(c, x, y, w, metrics, room)
            c.held, c.plugin, c.bt_ui, c.updated, c.address = true, plugin, ui, updated, d.address
            local title, choices = actions(c, d)
            return choiceList(c, x, y, w, room, title, choices, c)
        end, onClose = function() if plugin._bt_dialog == p then plugin._bt_dialog = nil end end }
    local layout = p.layout
    function p:layout()
        layout(self)
        putLinksLast(self)
    end
    putLinksLast(p)
    plugin._bt_dialog = p
    UI:show(p)
    return p
end

local function devices(p, c, w, list, nearby)
    local y, active, counts = 0, false, {}
    for _, d in ipairs(list) do
        local title = name(p, d)
        counts[title] = (counts[title] or 0)+1
        if d.connected then active = true end
    end
    if nearby or not active then
        local label = c:box(nearby and _("New devices") or _("Not connected"), u(17), w, { bold = true })
        c:place(label, 0, u(10))
        y = label:getSize().h+u(20)
    end
    local engine = p.plugin.media_engine
    local playing = engine and engine:isPlaying()
    local function row(d)
        if y > 0 then rule(c, 0, y, w) end
        local title, status, action = name(p, d)
        local disconnect = d.ready or d.unverified
        if d.connected then
            status = d.ready and (playing and _("Playing") or _("Ready for audio"))
                or d.unverified and _("Audio not confirmed yet") or _("Connected · No audio")
            action = disconnect and _("Disconnect") or _("Retry")
        elseif nearby then action = _("Pair") end
        if counts[title] > 1 then status = status and status.." · "..d.address or d.address end
        local dots = nearby and 0 or u(52)
        local aw = action and min(u(110), max(u(44), c:textWidth(action, u(14))+u(10))) or 0
        local left = u(29)
        local width = w-left-dots-aw-u(8)
        local text = c:box(title, u(d.connected and 16 or 15), width,
            { fg = d.connected and "accent" or "ink", bold = d.connected })
        local small = status and c:box(status, u(13), width, { fg = "muted" })
        local total = text:getSize().h+(small and small:getSize().h or 0)
        local h = max(u(57), total+u(12))
        local cy = y+h/2
        c:icon(d.connected and "book-action-check" or "headphones", u(21), 0, cy-u(10.5))
        c:place(text, left, cy-total/2)
        if small then c:place(small, left, cy-total/2+text:getSize().h) end
        local function more() if current(p) and not p.hidden then choose(p, d) end end
        local function connect()
            if not current(p) or p.hidden or p.bt_connecting then return end
            p.bt_discovered = nil
            p.api.connect(p, d, disconnect == true)
        end
        c:target(d.address, 0, y, w-aw-dots, h, d.connected and more or connect)
        if action then link(c, d.address.."-primary", action, nil, w-dots-aw, y, aw, h, connect, true) end
        if not nearby then
            c:icon("book-action-more", u(20), w-u(32), cy-u(10))
            c:target(d.address.."-actions", w-u(44), y, u(44), h, more)
        end
        y = y+h
    end
    -- Keep the active output first even if another device still has a link.
    for _, d in ipairs(list) do if d.ready then row(d) end end
    for _, d in ipairs(list) do if d.connected and not d.ready then row(d) end end
    for _, d in ipairs(list) do if not d.connected then row(d) end end
    for _i, d in ipairs(list) do
        if d.connected and not d.ready and not d.unverified then
            y = y+link(c, d.address.."-disconnect", _("Disconnect"), nil, 0, y, w, u(44),
                function() p.api.connect(p, d, true) end)
        end
    end
    return y
end

local function state(p)
    local api, plugin = p.api, p.plugin
    local snapshot = api.state(plugin, true)
    p.bt_snapshot = snapshot
    local bt = snapshot.bt
    local model = { settings = true, powered = snapshot.powered }
    local function dismiss()
        p.bt_error, p.bt_device_error, p.bt_discovered, p.bt_scan_failed, p.forgetFailed = nil, nil, nil, nil, nil
        p:refreshSoon()
    end
    local function action(text, run, primary)
        local function selected()
            if p.model == model and not p.closed and not p.hidden then run() end
        end
        local a = primary and W.primary(text, selected) or { label = text, run = selected }
        a.id = primary and "retry" or "dismiss"
        model.buttons = model.buttons or {}
        table.insert(model.buttons, a)
    end
    local function failed(title, hint, retry)
        model.title, model.hint = title, hint
        action(_("Dismiss"), dismiss)
        action(_("Retry"), retry, true)
        return model
    end
    local function wait(title, hint, cancel)
        model.title, model.hint = title, hint
        action(_("Cancel"), cancel)
        return model
    end
    if not bt or not (p.bt_ui and p.bt_ui.names and p.bt_ui.forgetDevice) then
        model.settings = false
        local function retry() p.bt_ui = api.ui(plugin); p:refreshSoon() end
        local result = failed(_("Adapter unavailable"), _("Check that Bluetooth is available."), retry)
        model.buttons[1].run = function() p:close() end
        return result
    end
    local request = api.request(plugin)
    local function power()
        if not current(p) then return end
        p.bt_discovered, p.bt_device_error, p.bt_error, p.bt_scan_failed = nil, nil, nil, nil
        p.forgetFailed = nil
        api.power(plugin, snapshot.powered, p)
    end
    model.toggle = power
    if request and request.pending then
        local function cancel()
            if api.request(plugin) ~= request or not request.pending then return end
            api.cancelPower(plugin, request)
        end
        model.toggle, model.powered = cancel, true
        return wait(_("Turning on Bluetooth…"), nil, cancel)
    end
    if not snapshot.powered then
        if p.bt_error then return failed(_("Couldn’t turn on Bluetooth."), _("Check that the radio is available."), power) end
        model.title, model.hint = _("Bluetooth is off"), _("Turn it on to connect a device.")
        return model
    end
    local function scan()
        if not current(p) then return end
        p.bt_device_error, p.bt_scan_failed, p.forgetFailed = nil, nil, nil
        api.scan(p, plugin, bt, p.bt_ui)
    end
    if p.forgetFailed then
        local device = p.forgetFailed
        model.scan = scan
        return failed(name(p, device), _("Couldn’t forget it. Check that it is still saved."), function()
            if p.forgetFailed ~= device or not current(p) then return end
            p.forgetFailed = nil
            forget(p, device)
        end)
    end
    local scanJob = p.bt_scanning
    if scanJob then
        return wait(_("Searching for devices…"), _("Put the device in pairing mode."), function()
            if not scanJob.cancel or plugin._bt_scan ~= scanJob.cancel then return end
            if scanJob.settings then scanJob.settings.by_user = true end -- as Cancel in Bluetooth settings
            scanJob.cancel()
        end)
    end
    local pending, operation = bt._restore_request, p.bt_operation
    local address = p.bt_connecting or pending and pending.addr
    if address then
        local target = p.bt_pairing or { address = address }
        for _, dev in ipairs(snapshot.devices) do if dev.address == address then target = dev end end
        local step = p.bt_pairing and _("Pairing…") or not operation and _("Reconnecting…")
            or pending and pending.sent and _("Waiting for audio…") or _("Connecting…")
        local attempt = plugin._bt_connect_attempt
        return wait(name(p, target), step, function()
            if not current(p) or operation ~= p.bt_operation or attempt ~= plugin._bt_connect_attempt
                    or not operation and pending ~= bt._restore_request then return end
            if type(attempt) == "table" and p.bt_pairing then attempt.cancel_pair = true end
            if plugin.holdReadAlongBluetooth then plugin:holdReadAlongBluetooth(nil) end
            p.bt_connecting, p.bt_pairing, p.bt_operation = nil, nil, nil
            p:refreshSoon()
        end)
    end
    local failure = p.bt_device_error
    local list = p.bt_discovered
    if failure and not failure.disconnect then
        model.scan = scan
        local pair = failure.kind == "pairing"
        return failed(failure.name, pair and _("Couldn’t pair. Check that pairing mode is on.")
            or _("Couldn’t connect. Check the device is on and nearby."), function()
                if not current(p) or failure ~= p.bt_device_error then return end
                local target = failure.device
                for _, d in ipairs(snapshot.devices) do if d.address == failure.address then target = d end end
                if target then api.connect(p, target, false) else choose(p) end
            end)
    end
    if (p.bt_error and p.bt_scan_failed) or (list and #list == 0) then
        return failed(list and _("No new devices found") or _("Couldn’t search."),
            _("Check that the device is in pairing mode."), scan)
    end
    if failure or p.bt_error then
        model.title = failure and _("Couldn’t disconnect.") or _("Couldn’t turn off Bluetooth.")
        model.hint = _("Try again.")
        for _i, d in ipairs(snapshot.devices) do
            if d.connected then model.hint = _("Still connected. Try again."); break end
        end
        model.dismiss = dismiss
    end
    if list then
        model.nearby, model.list, model.settings = true, list, false
        model.scan, model.saved = scan, dismiss
    elseif #snapshot.devices == 0 then
        model.title = model.title or _("No paired devices")
        model.hint = model.hint or _("Put your headphones in pairing mode.")
        action(_("Pair new device…"), scan, true)
    else
        model.scan, model.list = scan, snapshot.devices
    end
    return model
end

local function popupBody(p, x, top, w, metrics, room)
    local m = p.model
    x, w = x+u(2), w-u(4)
    local y = heading(p, x, top, w, _("Bluetooth"), m.toggle, m.powered)+u(8)
    local foot = m.settings or m.scan
    local fh = foot and u(51) or 0
    local reserved = m.buttons and metrics.top+metrics.height+metrics.bottom or 0
    local bottom = min(room, u(landscape() and 392 or 516)-2*metrics.edge-reserved)
    if m.title then
        local label = p:limitText(p:box(m.title, u(17), w, { bold = true }), u(90))
        p:place(label, x, y+u(11))
        y = y+label:getSize().h+u(22)
        if m.hint then
            local note = p:box(m.hint, u(15), w)
            p:place(note, x, y-u(6))
            y = y+note:getSize().h
        end
    end
    if m.dismiss then
        y = y+link(p, "dismiss", _("Dismiss"), nil, x, y, w, u(44), m.dismiss)
    end
    if m.list then
        y = y+rows(p, x, y, w, max(u(57), bottom-(y-top)-fh-u(8)), function(row)
            return devices(p, row, w, m.list, m.nearby)
        end)
    elseif p[1] then
        if p.scroll then p.scroll:onCloseWidget() end
        p[1]:free()
        p[1], p.list, p.scroll = nil, nil, nil
    end
    y = y+u(8)
    p.footTop = foot and y or nil
    if foot then
        rule(p, x, y, w)
        local half = floor((w-u(8))/2)
        if m.saved then
            fh = max(fh, link(p, "saved", _("Paired devices"), nil, x, y, half, fh, m.saved))
            fh = max(fh, link(p, "scan", _("Scan again"), nil, x+w-half, y, half, fh, m.scan))
        else
            if m.scan then fh = max(fh, link(p, "scan", _("Pair new device…"), "plus", x, y, half, fh, m.scan)) end
            local width = m.scan and half or w
            fh = max(fh, link(p, "settings", _("Bluetooth settings"), "settings", x+w-width, y, width, fh,
                function() p.api.settings(p, "audiobook_bluetooth", p.context.openBluetoothSettings) end))
        end
    end
    p.footHeight = fh
    return y+fh-top
end

-- The status bar owns one live popup. It passes the same native operations
-- that it uses for the first Home tap, the status mark and the wake watcher.
function M.new(options, api)
    local spec = { kind = "status", width = u(372), buildBody = popupBody }
    local first = true
    local function prepare(p)
        p.model = state(p)
        spec.actions = p.model.buttons
    end
    -- Obtain the first model before the shared frame measures its actions.
    options.api = api
    local closed = options.closed
    options.closed = nil
    local win
    spec.onClose = function()
        win.visible = false
        for _, key in ipairs({ "bt_watch", "bt_resume", "queued_refresh" }) do
            if win[key] then UI:unschedule(win[key]); win[key] = nil end
        end
        if closed then closed() end
    end
    local build = spec.buildBody
    spec.buildBody = function(c, ...)
        if first then
            first = false
            for key, value in pairs(options) do if key ~= "build" then c[key] = value end end
            prepare(c)
        end
        return build(c, ...)
    end
    win = W.frame(spec)
    local layout, close = win.layout, win.close
    function win:layout()
        prepare(self)
        layout(self)
        putLinksLast(self)
        if self.returnFocus and self.list and self.list:control(self.returnFocus) then
            self.list.focus, self.returnFocus = self.returnFocus, nil
        end
    end
    function win:close(reason)
        if reason == "retry" or reason == "dismiss" then return end
        return close(self, reason)
    end
    function win:bounds() return self.dimen end
    function win:handOff() self.hand_off = true; self:close() end
    function win:refreshSoon()
        if self.closed or self.queued_refresh then return end
        self.queued_refresh = function()
            self.queued_refresh = nil
            if not self.closed then self:refresh() end
        end
        UI:nextTick(self.queued_refresh)
    end
    function win:chooseDevice() return choose(self) end
    win.visible = true
    if spec.actions then layout(win); putLinksLast(win) end
    return win
end

package.loaded.fern_bluetooth_popup = M
return M
