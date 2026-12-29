-- Resolve Enter from its owner. The stock dialog loops over its live button
-- list at submission, so check the same list again when the timer fires.
local UI = require("ui/uimanager")
local Input = require("ui/widget/inputtext")
local time = require("ui/time")
local Device = require("device")
local _ = require("gettext")
local F = {}

local function source(fn)
    if type(fn) ~= "function" then return "" end
    return debug.getinfo(fn, "S").source:match("([^/]+)%.lua$") or ""
end

local function privateForm(p)
    return p.title == _("Joplin token") or p.title == _("Readwise token")
        or p.title == _("Set authorization token for Joplin") or p.title == _("Set authorization token for Readwise")
        or p.title == _("Nextcloud Notes") or p.title == _("Setup Nextcloud Notes plugin")
end
function F.sensitive(f)
    return f.is_password_type or f.text_type == "password" or f.fern_sensitive
        or type(f.parent) == "table" and privateForm(f.parent)
end

-- Match UIManager:sendEvent. Toasts see the event but never consume it.
function F.inputWindow()
    for widget in UI:topdown_widgets_iter() do
        if not widget.toast then return widget end
    end
end

function F.prose(f)
    if f.enter_callback or f.readonly or f.min_buffer_size or f.input_type == "number" or F.sensitive(f) then return false end
    local p = f.parent or {}
    local spec = p.spec
    return f.fern_prose or (spec and spec.keyboard == "note" and (spec.title == _("Edit note") or spec.title == _("Add note")))
        or (p.allow_newline and p.title == _("Review") and p.input_hint == _("A few words about the book"))
end

local function evaluate(v)
    if type(v) ~= "function" then return v end
    local ok, result = pcall(v)
    if ok then return result end
    return false
end
local custom = {
    FernMenuSearch = _("Open"), StorytellerHomeSearch = _("Search"),
    FernFindInBook = _("Search"), FernMarks = _("Search"), FernBluetoothPopup = _("Save"),
    FernWifiPopup = _("Connect"), naturallightwidget = _("Set"),
}
local multi = require("ui/widget/multiinputdialog")
function F.singleLine(f)
    local p = f.parent
    return f.enter_callback or (getmetatable(p) == multi and f.idx and p.fields[f.idx]
        and not p.fields[f.idx].allow_newline)
end
function F.action(f)
    local p, handler = f.parent or {}, f.enter_callback
    if f.min_buffer_size then return _("Enter"), true, handler end
    if not handler then
        if F.singleLine(f) then return "", false end
        return "⮠", not f.readonly
    end
    local name = source(handler)
    if name == "inputdialog" and p.enter_callback == handler and p.buttons then
        for i, row in ipairs(p.buttons) do
            for j, b in ipairs(row) do
                if b.is_enter_default then
                    local layout = p.button_table and p.button_table.buttons_layout
                    local live = layout and layout[i] and layout[i][j]
                    local enabled = b.enabled ~= false and (not live or live.enabled ~= false)
                    if b.enabled_func then enabled = not not evaluate(b.enabled_func) end
                    local label = evaluate(b.text_func) or b.text or (live and live.text)
                    if source(b.callback) == "readersearch" then label = _("Find next") end
                    return label or _("Enter"), enabled and b.callback ~= nil, b.callback
                end
            end
        end
        return "", false
    end
    local spec = p.spec or {}
    local actions = spec.actions or (type(spec.footer) == "table" and spec.footer[1])
    for _, action in ipairs(actions or {}) do
        if action.run == handler and action.label then
            return action.label, evaluate(action.enabled) ~= false, handler
        end
    end
    if name == "FernNavigation" then
        if spec.keyboard == "label" then return _("Set"), true, handler end
        if p.inputs and p.inputs.chapters and p.inputs.chapters.input == f then return _("Search"), true, handler end
        local o = require("userpatch").getUpValue(handler, "o")
        if o and o.ok then return o.ok, not o.required or f.text:find("%S") ~= nil, handler end
    end
    if name == "2-fern-collections" then
        return require("userpatch").getUpValue(handler, "enter") and _("Search") or _("Save"), true, handler
    end
    if name == "FernStorytellerAccount" then
        local a = actions and actions[2]
        if a then return a.label, evaluate(a.enabled) ~= false, a.run end
        return f.input_type == "number" and _("Set") or _("OK"), true, handler
    end
    return custom[name] or _("Enter"), true, handler
end

function F.interval()
    local detector = rawget(Device.input, "gesture_detector")
    return detector and detector.ges_double_tap_interval or time.ms(G_reader_settings:readSetting("ges_double_tap_interval_ms", 300))
end

function F.cancel(f)
    if f._fern_submit then UI:unschedule(f._fern_submit); f._fern_submit = nil end
    f._fern_space = nil
    if f.keyboard then f.keyboard._fern_shift_time = nil end
end

local function submit(f)
    local label, enabled, destination = F.action(f)
    if f._fern_submit or not enabled or not f.focused or f.readonly then return end
    local parent, callback, board = f.parent, f.enter_callback, f.keyboard
    local shown = board and board.visible
    local function run()
        if f._fern_submit ~= run then return end
        f._fern_submit = nil
        if f.parent ~= parent or f.enter_callback ~= callback or f.keyboard ~= board
            or not f.focused or f.readonly or (parent and parent.closed)
            or (shown and (not board.visible or F.inputWindow() ~= board)) then return end
        local current, active, target = F.action(f)
        if active and label == current and target == destination then callback() end
    end
    f._fern_submit = run
    UI:scheduleIn(.3, run)
end

-- Let a composing layout consume Enter first. Only a key that reaches
-- InputText is a command. A pasted newline remains literal text.
function F.key(field, fn, ...)
    local previous = field._fern_press
    field._fern_press = true
    local ok, result = pcall(fn, ...)
    field._fern_press = previous
    if not ok then error(result, 0) end
    return result
end
local add, press, textInput = Input.addChars, Input.onKeyPress, Input.onTextInput
function Input:onTextInput(text)
    if text == "\n" then return F.key(self, textInput, self, text) end
    return textInput(self, text)
end
function Input:onKeyPress(key)
    if key.Press then return F.key(self, press, self, key) end
    return press(self, key)
end
function Input:addChars(chars)
    if chars == "\n" and not self.min_buffer_size and F.singleLine(self) then
        if self._fern_press then return submit(self) end
        chars = { "\n" }
    end
    return add(self, chars)
end

local initBox, pos = Input.initTextBox, Input.resyncPos
function Input:initTextBox(text, added)
    F.cancel(self)
    return initBox(self, text, added and self.text_type ~= "password")
end
function Input:resyncPos(...)
    self._fern_space = nil
    return pos(self, ...)
end
local close = Input.onCloseWidget
function Input:onCloseWidget(...)
    F.cancel(self)
    -- A changing field height can retire the field while its board is
    -- still on the window stack (for example Edit note in landscape).
    if self.keyboard and self.keyboard._fern_grid and self.keyboard.visible then self:onCloseKeyboard() end
    return close(self, ...)
end

-- The service forms predate password fields. Treat the whole form as
-- sensitive without changing the caller's stored values or reveal setting.
for _, name in ipairs{ "inputdialog", "multiinputdialog" } do
    local Dialog = require("ui/widget/" .. name)
    local init = Dialog.init
    function Dialog:init(...)
        if privateForm(self) then self.draft_key, self._fern_draft_seen = false, true end
        local result = init(self, ...)
        if not self.keyboard_visible and self._fern_input_height and self[1] and self[1].dimen
            and (Device:hasKeyboard() or Device:hasScreenKB()) and G_reader_settings:nilOrFalse("virtual_keyboard_enabled") then
            self._fern_input_height, self[1].dimen.h = nil, self.screen_height
        end
        return result
    end
end
local focus = multi.onSwitchFocus
function multi:onSwitchFocus(f)
    if f == self._input_widget and f.focused and f.keyboard and f.keyboard.visible and f.keyboard._fern_grid then return end
    return focus(self, f)
end
local hold = Input.holdTextBox
function Input:holdTextBox(...)
    if not F.sensitive(self) then return hold(self, ...) end
    if not self.clipboard_settings then self._hold_handled = true; return end
    if self.parent and self.parent.onSwitchFocus then self.parent:onSwitchFocus(self) end
    self._hold_handled = true
    local dialog
    local function dismiss() UI:close(dialog) end
    dialog = require("ui/widget/buttondialog"):new{ modal = true, buttons = {{
        { text = _("Cancel"), callback = dismiss },
        { text = _("Paste"), enabled = not self.readonly and Device.input.hasClipboardText(), callback = function()
            dismiss()
            if self.focused and not self.readonly then self:addChars(Device.input.getClipboardText()) end
        end },
    }} }
    UI:show(dialog)
    return true
end

return F
