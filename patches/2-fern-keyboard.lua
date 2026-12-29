-- The English rows and drawing are separate modules.
-- Other languages keep their layouts, key actions and input helpers.
local Keyboard = require("ui/widget/virtualkeyboard")
local Detector = require("device/gesturedetector")
local Device = require("device")
local UI = require("ui/uimanager")
local time = require("ui/time")
local BB = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local patch = require("userpatch")

local function up(fn, name)
    if type(fn) == "function" then return (patch.getUpValue(fn, name)) end
end
-- Fern's shared dialogs may already have wrapped addKeys to style the keys.
local Key = up(Keyboard.addKeys, "VirtualKey") or up(up(Keyboard.addKeys, "addKeys"), "VirtualKey")
if not (Key and Key.onTapSelect and Key.onHoldSelect and Keyboard.handleEvent
    and Keyboard.init and Keyboard._refresh and Keyboard.initLayer and Keyboard.setLayer
    and Keyboard.paintTo and Keyboard.free and Keyboard.addChar and Keyboard.onCloseWidget) then return end

local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local driver, Display = pcall(dofile, dir .. "FernKeyboardDisplay.lua")
local state = up(Key.init, "keyboard_state")
local Popup = up(Key.init, "VirtualKeyPopup")
if not driver or not state or not Keyboard.setKeyboardLayout
    or not Popup or not Popup.onCloseWidget then return end
local ok, English = pcall(dofile, dir .. "FernKeyboardEnglish.lua")
if not ok then return end
local Fields = English.fields

-- Disable only these modules' debug traces. The logger upvalue is shared
-- within a file. Some input methods also log the characters they compose.
local logger = require("logger")
local quiet = setmetatable({ dbg = function() end }, { __index = logger })
local function quietKeys(fn, replacement)
    if type(fn) ~= "function" then return end
    local log, i = patch.getUpValue(fn, "logger")
    if log == logger then patch.replaceUpValue(fn, i, replacement or quiet) end
end
quietKeys(Keyboard.addChar)
-- Input also logs raw contact coordinates before the detector sees them.
-- Plain fields can hold tokens. Keep debug output off in these two modules
-- for the lifetime of any on-screen keyboard.
local visible = setmetatable({}, { __mode = "k" })
local private = setmetatable({ dbg = function(...)
    if not next(visible) then return logger.dbg(...) end
end }, { __index = logger })
quietKeys(Detector.dropContact, private)
local input = package.loaded["device/input"]
quietKeys(input and input.waitEvent or rawget(Device.input, "waitEvent"), private)
local active, sync
local init = Keyboard.init
function Keyboard:init(...)
    init(self, ...)
    if self.visible then
        visible[self] = not self._fern_deferred or nil
        sync(active and self == active.board)
    end
    local layouts = "ui/data/keyboardlayouts/"
    local ja = package.loaded[layouts .. "ja_keyboard"]
    local ko = package.loaded[layouts .. "ko_KR_keyboard"]
    local ime = package.loaded[layouts .. "generic_ime"]
    if ja then quietKeys(up(ja.wrapInputBox, "wrappedAddChars")) end
    if ko then quietKeys(ko.wrapInputBox) end
    if ime then quietKeys(ime.getCandidates) end
end

-- Both taps and swipes reach addChar. Stock releases one-shot Shift only
-- in the tap callback, which checks shiftmode again after this returns.
local addChar = Keyboard.addChar
function Keyboard:addChar(key)
    if key == "\n" and (not self._fern_grid or Fields.singleLine(self.inputbox)) then
        return Fields.key(self.inputbox, addChar, self, key)
    end
    if self._fern_grid then
        English.insert(self, key, addChar)
        return
    end
    return addChar(self, key)
end

-- The alternate's callback and its hold-release handler both close the
-- same popup. Only the first close should request a repaint.
do
    local initPopup, closePopup = Popup.init, Popup.onCloseWidget
    function Popup:init(...)
        local board = self.parent_key.keyboard
        if not board._fern_grid then return initPopup(self, ...) end
        local session = board._fern_session
        if not session then return end
        -- Stock shows the popup inside init. It belongs to this keyboard.
        self.fern_no_close_flash, session.popup = true, self
        local canvas = board[1][1]
        English.popup(canvas, self, initPopup, ...)
        Display.popup(self, "open")
        for _, row in ipairs(self.layout) do
            for _, item in ipairs(row) do
                if item._keyOrigHoldPanHandler then self._fern_choice = item end
                item.flash_keyboard = false
                -- Close before the tap handler forces a repaint, also on
                -- a slide that consumes Shift and replaces the whole page.
                item.callback = function()
                    if active ~= session or session.popup ~= self then return end
                    board:addChar(item.key)
                    if session.popup == self then UI:close(self) end
                end
            end
        end
    end
    local function moveChoice(popup)
        local old, new = popup._fern_choice, popup._fern_next
        popup._fern_next = nil
        if old == new or popup._fern_closed then return end
        Display.popup(popup, "move")
        popup._fern_choice = new
        UI:setDirty(popup, "ui", old[1].dimen)
        UI:setDirty(nil, "ui", new[1].dimen)
    end
    local function follow(popup, pos)
        for _, row in ipairs(popup.layout) do
            for _, item in ipairs(row) do
                if item.dimen:contains(pos) then
                    if not popup._fern_next then
                        if popup._fern_choice == item then return end
                        UI:scheduleIn(.04, moveChoice, popup)
                    end
                    popup._fern_next = item
                    return
                end
            end
        end
    end
    local handle = Popup.handleEvent
    function Popup:handleEvent(event)
        if self.fern_no_close_flash and event.handler == "onGesture" then
            local g = event.args[1]
            if g.ges == "hold_pan" and g.pos then
                follow(self, g.pos)
                return true
            end
            if (g.ges == "tap" or g.ges == "hold_release" or g.ges == "pan_release") and g.pos
                and not (self.box or self.dimen):contains(g.pos) then
                UI:close(self)
                return true
            end
        end
        return handle(self, event)
    end
    function Popup:onCloseWidget(...)
        if self.fern_no_close_flash then
            if self._fern_closed then return end
            if self._fern_next then UI:unschedule(moveChoice) end
            self._fern_closed, self.parent_key.ignore_key_release = true, nil
            Display.popup(self, "close")
        end
        return closePopup(self, ...)
    end
end

local refresh = Keyboard._refresh
function Keyboard:_refresh(_, fullscreen)
    if fullscreen and self._fern_old_height then
        if self._fern_deferred then return end -- the parent will replace the entire field
        local height = math.max(self._fern_old_height, self.height)
        return UI:setDirty("all", "ui", Geom:new{ x = 0, y = Device.screen:getHeight() - height,
            w = self.width, h = height })
    end
    -- onCloseWidget clears our entry before stock resets its visible flag.
    local closing = self.visible and not visible[self]
    if not fullscreen and self._fern_grid and Display.transition(self, closing) then return end
    return refresh(self, false, fullscreen)
end

local function materialize(self)
    self._fern_deferred = nil
    self:addKeys()
end

-- Only a recognized hold takes the spacebar away from ordinary typing.
-- Keep the newest point between paints and finish it before the next tap.
local function holdSpace(board, finger, origin)
    local session, field = finger.fern_owner, board.inputbox
    board._fern_shift_time, field._fern_space = nil, nil
    local x, y, due = origin.x, origin.y, 0
    local point, pending, column
    local function move()
        pending = nil
        if active ~= session or finger.overlapped or field.readonly or not field.focused
            or not field.charlist or #field.charlist == 0 then return end
        local dx, dy = math.modf((point.x - x) / 32), math.modf((point.y - y) / 48)
        local target = field.charpos
        if dx == 0 and dy == 0 then return end
        if math.abs(dx) >= math.abs(dy) then
            x, y, column = x + dx * 32, point.y, nil
            target = math.max(1, math.min(#field.charlist + 1, target + dx))
        else
            x, y = point.x, y + dy * 48
            -- Use the same coordinates as the arrow keys, retaining the
            -- column across short lines and skipping intermediate paints.
            local box = field.scroll and field.text_widget.text_widget or field.text_widget
            if not box._getXYForCharPos or not box.getAllLineCount or not box.getCharPosAtXY then return end
            local cx, cy = box:_getXYForCharPos()
            column = column or cx
            dy = math.max(1 - box.current_line_num, math.min(dy, box:getAllLineCount() - box.current_line_num))
            if dy == 0 then return end
            target = box:getCharPosAtXY(column, cy + dy * box.line_height_px)
        end
        if target == field.charpos then return end
        due = time.now() + time.ms(80)
        local top = field.top_line_num
        field:moveCursorToCharPos(target)
        if active == session and session.paintCursor and field.top_line_num == top then session.paintCursor() end
    end
    finger.cursor = function(g)
        point = g.pos
        if g.ges == "hold_release" or time.now() >= due then
            if pending then UI:unschedule(move) end
            move()
        elseif not pending then
            pending = true
            UI:schedule(due, move)
        end
    end
end

local dispatch = Keyboard.handleEvent
function Keyboard:handleEvent(event)
    if event.handler == "onShow" then
        if self._fern_grid then English.arm(self) end
        if self._fern_deferred then materialize(self) end
        visible[self] = true
    elseif event.handler == "onGesture" and self._fern_grid then
        local finger = event.args[1].fern_finger
        if not finger or finger.fern_owner ~= self._fern_session then return end
        if finger.handled then return true end
        local g = event.args[1]
        if finger.cursor then
            finger.cursor(g)
            return true
        elseif g.ges == "hold" and finger.start and finger.start.key == " "
            and not finger.overlapped and not self.inputbox.min_buffer_size then
            holdSpace(self, finger, g.pos)
            return true
        end
    end
    return dispatch(self, event)
end

local Input = require("ui/widget/inputtext")
local initTextBox = Input.initTextBox
function Input:initTextBox(...)
    return Display.edit(initTextBox, self, ...)
end
-- A password can stay visible with the keyboard hidden. Tapping a
-- field can also restore its focus directly, without calling focus().
for _, name in ipairs{ "init", "focus", "onTapTextBox", "unfocus" } do
    local original = Input[name]
    if original then
        Input[name] = function(self, ...)
            local result = original(self, ...)
            visible[self] = not self.for_measurement_only and (Fields.sensitive(self)
                or self.focused and not self.readonly and Device:hasKeyboard()) or nil
            if name == "unfocus" then Fields.cancel(self) end
            if name ~= "init" then sync() end
            return result
        end
    end
end
local retired = Input.onCloseWidget
function Input:onCloseWidget(...)
    visible[self] = nil
    return retired(self, ...)
end
local tap, hold = Key.onTapSelect, Key.onHoldSelect
function Key:onTapSelect(skip, ...)
    local board = self.keyboard
    if board._fern_grid and self.key == "Hide" and not English.canHide(board) then return true end
    if not self.shift then board._fern_shift_time = nil end
    if board._fern_grid and self.key ~= " " then board.inputbox._fern_space = nil end
    local gesture = ...
    if type(gesture) == "table" then
        board._fern_next_letter = gesture.fern_next_letter
    end
    local ok, result = pcall(tap, self, skip, ...)
    board._fern_next_letter = nil
    if not ok then error(result, 0) end
    return result
end
function Key:onHoldSelect(...)
    self.keyboard._fern_shift_time = nil
    if self.keyboard._fern_grid then self.keyboard.inputbox._fern_space = nil end
    -- Stock calls hold_callback without the gesture. Hand Backspace the
    -- original contact even when another finger has since taken its slot.
    if self.delete then
        local _, gesture = ...
        self._fern_hold = gesture and gesture.fern_finger
    end
    return hold(self, ...)
end

-- UIManager paints the keyboard again whenever the window containing the
-- field paints underneath it. Restore its opaque rectangle in one copy.
local function discard(self)
    if self._fern_keys then
        self._fern_keys.image:free()
        self._fern_keys = nil
    end
end
-- Take a view of the physical rows so rotation never needs a per-pixel
-- conversion. Only the view changes orientation, never the screen itself.
local function rows(bb, d)
    local view = bb:viewport(d.x, d.y, d.w, d.h)
    view:setRotation(0)
    return view
end
local paint = Keyboard.paintTo
local function paintKeys(self, bb, x, y, dirty)
    local cache, d = self._fern_keys, self.dimen
    local restore = self._fern_restore
    self._fern_restore = nil
    local screen = Device.screen
    local can_cache = bb == screen.bb and self.visible and x == 0 and y == 0 and not Device:hasDPad()
    if can_cache and cache and (not dirty or restore) and cache.frame == self[1]
        and cache.night == screen.night_mode and cache.generation == package.loaded.kobo_theme.generation
        and cache.rotation == bb:getRotation()
        and cache.image:getInverse() == bb:getInverse() and cache.image:getType() == bb:getType()
        and d.x == 0 and d.y >= 0 and d.w == bb:getWidth() and d.y + d.h == bb:getHeight() then
        rows(bb, d):blitFrom(cache.image)
        return
    end
    discard(self)
    paint(self, bb, x, y, dirty)
    if not can_cache or self.release_shift and self.shiftmode and not self.symbolmode
        or d.x ~= 0 or d.y < 0 or d.w ~= bb:getWidth() or d.y + d.h ~= bb:getHeight() then return end
    local view = rows(bb, d)
    local ok, image = pcall(BB.new, view:getWidth(), view:getHeight(), bb:getType())
    if not ok then return end
    image:setInverse(bb:getInverse())
    image:blitFrom(view)
    self._fern_keys = { image = image, frame = self[1], night = screen.night_mode,
        generation = package.loaded.kobo_theme.generation, rotation = bb:getRotation() }
end

function Keyboard:paintTo(bb, x, y, dirty)
    if self._fern_deferred and (self._fern_session or not self[1]) then materialize(self) end
    if not self._fern_grid then return paint(self, bb, x, y, dirty) end
    local action, hide = English.updateAction(self), English.updateHide(self)
    if action or hide then discard(self) end
    if action then UI:setDirty(nil, function() return "ui", action[1].dimen end) end
    if hide then UI:setDirty(nil, function() return "ui", hide[1].dimen end) end
    paintKeys(self, bb, x, y, dirty)
end

-- Cache visited key trees for this opening only. Shift and Caps share
-- a layer number but draw different labels. A layout change or rotation
-- starts over even if the selected language is still the same.
local function forget(self)
    discard(self)
    self._fern_restore = nil
    for _, saved in pairs(self._fern_layers or {}) do
        discard(saved)
        saved.frame:free()
    end
    self._fern_layers = nil
end
local close, free = Keyboard.onCloseWidget, Keyboard.free
function Keyboard:onCloseWidget(...)
    visible[self] = nil
    sync()
    forget(self)
    return close(self, ...)
end
function Keyboard:free(...)
    forget(self)
    return free(self, ...)
end
local stock = Keyboard.addKeys
function Keyboard:addKeys(...)
    if self._fern_deferred then
        self.dimen = Geom:new{ x = 0, y = Device.screen:getHeight() - self.height, w = self.width, h = self.height }
        return
    end
    self._fern_deferred = nil
    if not self._fern_grid then return stock(self, ...) end
    local one_shot = self.release_shift and self.shiftmode and not self.symbolmode
    local id = one_shot and -self.keyboard_layer or self.keyboard_layer
    local last = self._fern_layer
    self._fern_layer = id
    if not last or last == id or not self[1] or not self.visible or Device:hasDPad() then
        return English.build(self, Key, state, Popup)
    end

    -- Stock frees the old tree inside addKeys. Detach it for reuse first.
    local layers = self._fern_layers or {}
    local old = { frame = self[1], layout = self.layout, dimen = self.dimen }
    local next_layer = layers[id]
    self[1], self._fern_layers = nil, nil
    layers[last], layers[id] = old, nil
    -- Keep just one image. A single capital immediately needs the old one.
    if one_shot then old._fern_keys, self._fern_keys = self._fern_keys, nil end
    if last < 0 then
        for _, saved in pairs(layers) do discard(saved) end
    end
    if next_layer then
        discard(self)
        self[1], self.layout, self.dimen = next_layer.frame, next_layer.layout, next_layer.dimen
        self._fern_keys, self._fern_restore = next_layer._fern_keys, true
        for _, row in ipairs(self.layout) do
            for _, key in ipairs(row) do key.ignore_key_release = nil end
        end
    else
        English.build(self, Key, state, Popup)
    end
    self._fern_layers = layers
end
-- Stock builds keys just before the dialog discards the whole field and
-- asks again. Give that first call only the new dimensions. Its last flash
-- becomes the union of the two frames and keyboards, after layout.
local switch = Keyboard.setKeyboardLayout
function Keyboard:setKeyboardLayout(layout)
    local dialog = self.inputbox and self.inputbox.parent
    if not self.visible or not self.dimen then return switch(self, layout) end
    self._fern_old_height = self.dimen.h
    local dirty = UI.setDirty
    if dialog and dialog.onKeyboardHeightChanged and dialog.dialog_frame and dialog.dialog_frame.dimen then
        local keyboard = self
        local old = self.dimen:combine(dialog.dialog_frame.dimen)
        self._fern_replacing = true
        function UI:setDirty(widget, mode, ...)
            -- InputText also queues a rectangle for the temporary field at (0, 0).
            if widget == dialog and type(mode) == "function" and keyboard._fern_deferred then
                return dirty(self, widget)
            end
            if widget == "all" and mode == "flashui" and self == UI and
                debug.getinfo(2, "f").func == dialog.onKeyboardHeightChanged then
                return dirty(self, "all", function()
                    local region = old:combine(dialog.dialog_frame.dimen)
                    local kb = dialog._input_widget.keyboard
                    if kb and kb.visible then region = region:combine(kb.dimen) end
                    return "ui", region
                end)
            end
            return dirty(self, widget, mode, ...)
        end
    end
    local ok, result = pcall(switch, self, layout)
    UI.setDirty = dirty
    self._fern_old_height, self._fern_replacing = nil, nil
    if not ok then state.force_current_layout = false; error(result, 0) end
    return result
end
local layer = Keyboard.initLayer
function Keyboard:initLayer(number)
    Display.finish(self)
    if number then
        self._fern_layer = nil
        self._fern_padding = self._fern_padding or self.key_padding
        self.key_padding = self._fern_padding
        English.prepare(self)
        -- Hidden fields only need a height. Keep eager construction for
        -- standalone boards that callers may inspect without showing.
        local field = self.inputbox
        self._fern_deferred = field and (self._fern_replacing and self.height ~= self._fern_old_height or field.for_measurement_only or
            not self.visible and not self[1] and field.initKeyboard ~= nil)
    end
    return layer(self, number)
end

-- Let the detector recognize each key independently, including bounce
-- suppression, swipes and cancelled taps. Queue contacts, not slots: one
-- thumb may lift and start another key while the first thumb is still down.
local function onKey(detector, board, t)
    local g = { ges = "touch", pos = Geom:new{ x = t.x, y = t.y, w = 0, h = 0 } }
    detector:adjustGesCoordinate(g)
    return English.hit(board, g.pos), g.pos
end

-- A hold needs its finger alone at the timer, with no queued result.
local function switchState(finger, state, arg)
    if state == finger.holdState then
        local session = finger.fern_owner
        if session.detector.contact_count > 1 then return end
        for _, other in ipairs(session) do
            if other.result then return end
        end
    end
    local g = finger.fern_switch(finger, state, arg)
    if g and g.ges == "hold" then g.fern_finger = finger end
    return g
end

local feed = Detector.feedEvent
local function split(session, detector, frame)
    local gestures, board = {}, session.board
    for _, t in ipairs(frame) do
        local finger = detector:getContact(t.slot)
        local g
        -- A toast can replace the input settings, too. Restore the keyboard's
        -- for its own tap only, leaving all other gestures to stock.
        if t.id == -1 and finger and finger.fern_owner == session and UI:getNthTopWidget().toast then
            local input = detector.input
            local interval, disabled = input.tap_interval_override, input.disable_double_tap
            input.tap_interval_override, input.disable_double_tap = (finger.popup or board).tap_interval_override, true
            local ok, events = pcall(feed, detector, { t })
            input.tap_interval_override, input.disable_double_tap = interval, disabled
            if not ok then error(events, 0) end
            g = events[1]
        else
            g = feed(detector, { t })[1]
        end
        if g and g.ges == "touch" then
            finger = detector:getContact(t.slot)
            local key = onKey(detector, board, t)
            local buddy = finger.buddy_contact
            -- Two outside touches keep their stock two-finger gestures.
            if buddy and (key or session.popup or buddy.fern_owner) then
                buddy.buddy_contact, finger.buddy_contact = nil, nil
            end
            if key or session.popup then
                finger.fern_owner, finger.start, finger.popup = session, key, session.popup
                finger.fern_switch, finger.switchState = finger.switchState, switchState
                if not session.popup then
                    if key.delete then finger.word_at = time.now() + time.ms(1500) end
                    session[#session+1] = finger
                end
            end
            -- A swipe must be alone from down to lift, even if the
            -- other thumb lifts before the detector reports the swipe.
            if detector.contact_count > 1 then
                for _, contact in pairs(detector.active_contacts) do
                    if contact.fern_owner == session then contact.overlapped = true end
                end
            end
        end
        if session.repeat_delete and (detector.contact_count ~= 1 or t.id == -1
            or onKey(detector, board, t) ~= finger.start) then English.stop(session) end
        -- Stock stops reporting hold_pan within the starting key's pan
        -- threshold. A slide back still moves the cursor or the outline.
        if not g and finger and t.id ~= -1
            and (finger.cursor or session.popup and finger.start == session.popup.parent_key) then
            g = { ges = "hold_pan", pos = Geom:new{ x = t.x, y = t.y, w = 0, h = 0 }, time = t.timev }
        end
        if finger and finger.fern_owner == session and g then
            g.fern_finger = finger
            if t.id == -1 and finger.cursor then
                finger.result, g = g, nil -- finish even outside the keyboard
            elseif t.id == -1 and not session.popup then
                local last, pos = onKey(detector, board, t)
                local start = finger.start
                -- Keep a typed character through thumb drift, including
                -- onto a control. The detector rotates the tap on dispatch.
                if start.printable and (finger.overlapped or g.ges == "tap") then
                    if board.dimen:contains(pos) then
                        if g.ges ~= "tap" then
                            g = { ges = "tap", pos = g.pos, time = g.time, fern_finger = finger }
                        end
                        g.pos.x, g.pos.y = finger.initial_tev.x, finger.initial_tev.y
                        finger.result = g
                    end
                elseif last then
                    local tap = g.ges == "tap" and last.cell == start.cell
                    local solo = not finger.overlapped and (not start.guarded or start.delete and g.ges == "swipe")
                    if tap or solo then finger.result = g end
                end
                g = nil
            end
        end
        if g then gestures[#gestures+1] = g end
        while session[1] do
            local first = session[1]
            if detector:getContact(first.slot) == first then break end
            if first.result then
                local second = session[2]
                -- Both thumbs can lift in this frame. The contact count
                -- will already be zero when the first tap is dispatched.
                first.result.fern_next_letter = first.result.ges == "tap" and first.start.printable
                    and second and second.result and second.result.ges == "tap" and second.start.printable
                gestures[#gestures+1] = first.result
            end
            table.remove(session, 1)
        end
    end
    return gestures
end

-- Visibility protects logs independently of focus. Only the top keyboard
-- (including its own accent popup) can own contacts and pending work.
sync = function(reset)
    local top, old = Fields.inputWindow(), active
    local board = old and old.popup and top == old.popup and old.board or top
    local field = visible[board] and board.inputbox
    if not field or field.keyboard ~= board or field.focused == false then board = nil end
    if old then
        if not reset and old.board == board and old.field == field then return end
        active, old.board._fern_session = nil, nil
        Fields.cancel(old.field)
        English.stop(old)
        Display.close(old.board)
        local d = old.detector
        if d then
            for _, finger in pairs(d.active_contacts) do
                if finger.fern_owner == old then
                    d._fern_lifting = d._fern_lifting or {}
                    d._fern_lifting[finger.slot] = finger.id
                    d:dropContact(finger)
                end
            end
        end
        if old.popup then UI:close(old.popup); return end
    end
    if not board then return end
    active = { board = board, field = field }
    board._fern_session = active
    if not board._fern_grid then return end
    active.detector = rawget(Device.input, "gesture_detector")
    Display.open(board)
end

-- A move repeats the tracking id. After dismissal, discard only that
-- contact until lift or slot reuse, even if the destination is a dialog.
function Detector:feedEvent(frame)
    local lifting = self._fern_lifting
    if lifting then
        local keep = {}
        for _, t in ipairs(frame) do
            if not lifting[t.slot] or lifting[t.slot] ~= t.id then
                lifting[t.slot], keep[#keep+1] = nil, t
            end
        end
        if not next(lifting) then self._fern_lifting = nil end
        frame = keep
    end
    if active and active.detector == self and (self.input.disable_double_tap or UI:getNthTopWidget().toast) then
        return split(active, self, frame)
    end
    return feed(self, frame)
end

local show, closeWindow, send = UI.show, UI.close, UI.sendEvent
function UI:show(...)
    show(self, ...)
    sync()
end
function UI:close(widget, ...)
    closeWindow(self, widget, ...)
    local popup = active and widget and active.popup == widget
    if popup then active.popup = nil end
    sync(popup)
end
-- A single frame can return several gestures. The first may dismiss
-- the keyboard before the next even gets to the window stack.
function UI:sendEvent(event)
    local finger = event.handler == "onGesture" and event.args[1].fern_finger
    if finger then
        sync()
        if finger.fern_owner ~= active then return true end
        if active.popup and not finger.popup and finger.start ~= active.popup.parent_key then return true end
    end
    return send(self, event)
end
local cancel = Detector.dropContacts
function Detector:dropContacts(...)
    self._fern_lifting = nil
    cancel(self, ...)
    if active and self == active.detector then sync(true) end
end
local rotate = Device.screen.setRotationMode
function Device.screen:setRotationMode(...)
    if active then sync(true) end
    return rotate(self, ...)
end
