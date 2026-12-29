-- English keyboard. Other layouts still go through VirtualKeyboard:addKeys.
local time = require("ui/time")
local UI = require("ui/uimanager")
local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local Input = require("ui/widget/inputtext")
local Container = require("ui/widget/container/widgetcontainer")
local Bottom = require("ui/widget/container/bottomcontainer")
local Chooser = require("ui/widget/keyboardlayoutdialog")
local unicode = require("ffi/utf8proc")
local util = require("util")
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Look = dofile(dir .. "FernKeyboardLook.lua")
local Fields = dofile(dir .. "FernKeyboardFields.lua")
local E = { popup = Look.popup, hit = Look.hit, fields = Fields }
local symbols = {
    { [[-/:;()$&@"]], [[#%*+=_^\|]], ".,?!'↑↓" },
    { "~`|\\{}[]<>", "€£¥¢°±×÷•", "…–—«»↑↓" },
}
local slots = { 1, "north", "west", "east", "south", "northwest", "northeast", "southwest", "southeast", 2, 3, 4 }
local alternatives

-- Start with each key's own alternatives. Put displaced punctuation and
-- symbols into free slots on the symbol pages. Leave the stock data intact.
local function popups(keys)
    local by_key, seen, all = {}, {}, {}
    local function remember(item)
        local text = type(item) == "table" and item.key or item
        if text and not seen[text] then
            seen[text] = true
            all[#all+1] = item
        end
    end
    for _, row in ipairs(keys) do
        for _, spec in ipairs(row) do
            for _, layer in ipairs{ 2, 1, 4, 3 } do
                local entry = spec[layer]
                if type(entry) == "table" then
                    if not by_key[entry[1]] then by_key[entry[1]] = entry end
                    for _, slot in ipairs(slots) do remember(entry[slot]) end
                else remember(entry) end
            end
        end
    end
    local free, available = {}, {}
    local function include(chars, extra)
        for _, c in ipairs(util.splitToChars(chars)) do
            if not available[c] then
                available[c] = true
                local popup = { c }
                for _, slot in ipairs(slots) do
                    local v = by_key[c] and by_key[c][slot] or popup[slot]
                    if v then
                        popup[slot] = v
                        seen[type(v) == "table" and v.key or v] = nil
                    elseif extra then free[#free+1] = { popup, slot } end
                end
                by_key[c] = popup
            end
        end
    end
    include("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890,. \n←→↑↓")
    for _, page in ipairs(symbols) do include(table.concat(page), true) end
    local n = 0
    for _, v in ipairs(all) do
        if seen[type(v) == "table" and v.key or v] then
            n = n + 1
            local pair = free[n]
            pair[1][pair[2]] = v
        end
    end
    for c, popup in pairs(by_key) do
        if util.tableSize(popup) == 1 then by_key[c] = nil end
    end
    return by_key
end

function E.prepare(board)
    local en = package.loaded["ui/data/keyboardlayouts/en_keyboard"]
    board._fern_grid = nil
    if en and board.KEYS == en.keys then
        board._fern_grid = Look.metrics(board)
        board.height = board._fern_grid.height
    end
end

local function isLetter(s)
    if type(s) ~= "string" then return false end
    if #s == 1 then return s:match("%a") ~= nil end
    return unicode.lowercase_dumb(s) ~= unicode.uppercase_dumb(s)
end
function E.arm(board)
    local f = board.inputbox
    if not Fields.prose(f) or not f.charlist then return end
    if board.symbolmode then
        if board._fern_upper then return end
    elseif board.shiftmode then return end
    local i, chars = f.charpos or 1, f.charlist
    if i == 1 or chars[i-1] == "\n" or chars[i-1] == " " and (chars[i-2] or ""):match("^[.!?]$") then
        board.release_shift = true
        if board.symbolmode then
            board._fern_upper = true
        elseif board._fern_deferred then
            board.shiftmode, board.keyboard_layer = true, 1
        else
            board:setLayer("Shift")
        end
    end
end

local function live(board, field)
    return board.visible and board._fern_session and board.inputbox == field and field.keyboard == board
        and field.focused ~= false and not (field.parent and field.parent.closed)
end

function E.insert(board, ch, add)
    local field, session = board.inputbox, board._fern_session
    local before = field.charpos
    local prose = Fields.prose(field)
    local space = prose and ch == " " and before and time.now()
    local chars = field.charlist
    local last = field._fern_space
    local at_end = space and (not chars[before] or chars[before] == "\n")
    local replace = at_end and last and last.pos == before and space - last.time < Fields.interval()
        and chars[before-1] == " " and isLetter(chars[before-2]) and field:isTextEditable()
    -- Replace the previous space in the character list. The stock append
    -- commits both changes in one edit and one notification.
    if replace then chars[before-1] = "." end
    add(board, ch)
    if before and field.charpos == before then
        if replace then chars[before-1] = " " end
        return
    end
    -- The edit callback may have rebuilt its window. A replacement arms
    -- itself from its own text on show. Never rebuild the retired keys.
    local spent = board.shiftmode and not board.symbolmode and board.release_shift and isLetter(ch)
    if board._fern_session ~= session or not live(board, field) then
        if spent then
            board.shiftmode, board.release_shift, board.keyboard_layer = false, false, 2
            board._fern_deferred = true
        end
        return
    end
    if at_end and not replace and isLetter(chars[before-1]) then
        field._fern_space = { time = space, pos = field.charpos }
    end
    if prose and (space or ch == "\n") and board.visible then E.arm(board) end
    if spent then board:setLayer("Shift") end
    return true
end

function E.stop(session)
    if session.repeat_delete then
        UI:unschedule(session.repeat_delete)
        session.repeat_delete = nil
    end
end
-- A left swipe removes the word prefix. On repeat, include trailing
-- blanks in the same Undo without crossing a newline to find a word.
local function deleteWord(board, field)
    if field.delWord ~= Input.delWord then return board:delWord(true) end
    local pos, chars = field.charpos, field.charlist
    while pos > 1 and chars[pos-1]:find("[ \t]") do pos = pos-1 end
    if pos == field.charpos then return board:delWord(true) end
    local start = Input.getStringPos({ charpos = pos, charlist = chars }, true, true)
    field:delSelection(start, field.charpos-1)
end

local function repeatDelete(key)
    local board, finger = key.keyboard, key._fern_hold
    key._fern_hold = nil
    local session, field = board._fern_session, board.inputbox
    if not session or field.readonly then return end
    E.stop(session)
    local detector = session.detector
    local function held()
        return finger and finger.start == key and detector.contact_count == 1
            and detector:getContact(finger.slot) == finger and finger.current_tev.id ~= -1
    end
    local function tick()
        if session.repeat_delete ~= tick then return end
        session.repeat_delete = nil
        if not live(board, field) or field.readonly or field.charpos <= 1 or finger and not held() then return end
        local before = field.charpos
        local word = finger and finger.word_at and time.now() >= finger.word_at
        if word then deleteWord(board, field) else board:delChar() end
        if board._fern_session == session and held() and field.charpos > 1 and field.charpos < before then
            session.repeat_delete = tick
            UI:scheduleIn(word and .3 or .15, tick)
        end
    end
    session.repeat_delete = tick
    tick()
end

function E.canHide(board)
    if board.lock_visibility then return false end
    local parent = board.inputbox.parent
    if parent and parent.deny_keyboard_hiding then
        -- Fullscreen editors with a navigation bar have a button to reopen it.
        return not not (parent.fullscreen and parent.add_nav_bar and parent.toggleKeyboard)
    end
    return true
end

-- Close only the input's keyboard. A window that moves as it closes
-- also owns the redraw of its old and new positions.
local function hide(board)
    if not E.canHide(board) then return end
    local field = board.inputbox
    local parent = field.parent
    if parent and parent.deny_keyboard_hiding then
        parent:toggleKeyboard()
    elseif parent and parent.keyboardShown and parent.hideKeyboard and parent:keyboardShown() == field then
        parent:hideKeyboard()
    elseif parent and parent._input_widget == field and parent.onCloseKeyboard then
        parent:onCloseKeyboard()
    else
        field:onCloseKeyboard()
        -- Find in book already notifies its owner from onCloseWidget.
        if parent and parent.onKeyboardHeightChanged and not field.onVisibility and not board.visible then
            parent:onKeyboardHeightChanged()
        end
    end
end

local function toggle(board)
    if board.symbolmode then
        board.shiftmode, board.symbolmode = board._fern_upper or false, false
    else
        board._fern_upper, board.shiftmode, board.symbolmode = board.shiftmode, false, true
    end
    board:initLayer()
    board:_refresh(false)
end

local Canvas = Container:extend{}
function Canvas:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    Look.paint(self.board, bb, x, y)
end
function Canvas:propagateEvent(event)
    if event.handler ~= "onGesture" then return Container.propagateEvent(self, event) end
    local g, board = event.args[1], self.board
    if not g.pos then return end
    local key = Look.hit(board, g.pos)
    if g.ges == "touch" then return key ~= nil end
    if not key then return board.dimen:contains(g.pos) end
    -- Shift can replace the entire layer. Keep the contact on the live
    -- key in its cell so repeats and popup gestures have the same owner.
    local finger = g.fern_finger
    if not finger.start then return end
    -- Symbol pages change which character a cell represents. Letter case
    -- still follows Shift in the order the fingers went down.
    if g.ges == "tap" and finger.start.printable and finger.start.symbol_layer ~= key.symbol_layer then
        return finger.start:handleEvent(event)
    end
    if finger.start.cell == key.cell then finger.start = key end
    local start = finger.start
    if (key.guarded or g.ges == "hold") and start ~= key then return true end
    if g.ges == "tap" and start ~= key then
        if not key.printable or not start.printable then return true end
        key = Look.hit(board, start.dimen) or start
    end
    if key.action and g.ges ~= "tap" then return true end
    if g.ges == "hold" and not key.printable and key.key ~= " " then
        finger.handled = true
    end
    return key:handleEvent(event)
end

local function labels(board)
    local page = board.symbolmode and symbols[board.shiftmode and 2 or 1]
    local rows = { "1234567890", "qwertyuiop", "asdfghjkl", "zxcvbnm" }
    for i = 2, 4 do
        rows[i] = page and page[i-1] or board.shiftmode and rows[i]:upper() or rows[i]
    end
    for i, s in ipairs(rows) do rows[i] = util.splitToChars(s) end
    local shift = board.shiftmode and (board.release_shift and "⬆" or "⇪") or "⇧"
    table.insert(rows[4], 1, page and (board.shiftmode and "123" or "#+=") or shift)
    rows[4][9] = ""
    local label = Fields.action(board.inputbox)
    rows[5] = page and { "Hide", "ABC", "←", "→", "Space", label }
        or { "Hide", "123", "Space", label }
    return rows
end

-- The selected dictionary or button can change while a layer is cached.
-- Redraw this one face only when the visible label or enabled state changes.
function E.updateAction(board)
    local row = board.layout[5]
    local key = row[#row]
    local label, enabled = Fields.action(board.inputbox)
    if key.label == label and key.enabled == enabled then return end
    key.label, key.enabled = label, enabled
    Look.face(board[1][1], key, 5, #row)
    return key
end

function E.updateHide(board)
    local key = board.layout[5][1]
    local enabled = E.canHide(board)
    if key.enabled == enabled then return end
    key.enabled, key[1].spec.disabled = enabled, not enabled
    return key
end

local arrows = {
    ["←"] = { "leftChar", "goToStartOfLine" }, ["→"] = { "rightChar", "goToEndOfLine" },
    ["↑"] = { "upLine", "scrollUp" }, ["↓"] = { "downLine", "scrollDown" },
}

function E.build(board, Key, state, Popup)
    board:free()
    local canvas = Canvas:new{ board = board, dimen = Geom:new{ w = board.width, h = board.height } }
    board[1] = Bottom:new{ dimen = Device.screen:getSize(), canvas }
    board.dimen, board.layout = canvas.dimen, {}
    alternatives = alternatives or popups(board.KEYS)
    local rows = labels(board)
    local symbol_layer = board.symbolmode and board.keyboard_layer or nil
    Look.start(canvas, rows[5][#rows[5]])
    -- Canvas already chooses the owner. Keep VirtualKey's event handlers,
    -- with one set of position-independent gesture ranges for this layer.
    local gestures = {
        TapSelect = { GestureRange:new{ ges = "tap" } },
        HoldSelect = { GestureRange:new{ ges = "hold" } },
        HoldReleaseKey = { GestureRange:new{ ges = "hold_release" } },
        PanReleaseKey = { GestureRange:new{ ges = "pan_release" } },
        SwipeKey = { GestureRange:new{ ges = "swipe" } },
    }
    for r, row in ipairs(rows) do
        local start = 0
        board.layout[r] = {}
        for i, label in ipairs(row) do
            local cell
            cell, start = Look.cell(canvas, r, i, start)
            local value = label == "Space" and " " or r == 5 and i == #row and "\n" or label
            local chars = alternatives[value]
            -- Skip VirtualKey:init. Its fitted label and frame would be
            -- discarded by Look.face before the very first paint.
            local key = Key:new{ init = false, ges_events = gestures, flash_keyboard = false,
                keyboard = board, key = value, label = label, key_chars = chars, symbol_layer = symbol_layer,
                width = cell.w, height = cell.h - 10, cell = cell, dimen = cell:copy() }
            if r == 4 and i == 1 then
                key.shift = not board.symbolmode
                key.callback = function()
                    if not board.symbolmode then
                        local now, last = time.now(), board._fern_shift_time
                        local interval = Fields.interval()
                        if board.shiftmode and board.release_shift and last and now - last < interval then
                            board.shiftmode, board.release_shift = false, false
                        else
                            board.release_shift = not board.shiftmode
                        end
                        board._fern_shift_time = board.release_shift and now or nil
                    end
                    board:setLayer("Shift")
                end
                key.hold_callback = function()
                    if board.symbolmode then return end
                    board.release_shift = false
                    board.shiftmode = false
                    board:setLayer("Shift")
                end
            elseif r == 5 and i == 1 then
                key.enabled = E.canHide(board)
                key.callback = function() hide(board) end
            elseif r == 5 and i == 2 then
                key.callback = function() toggle(board) end
                key.hold_callback = function()
                    local field = board.inputbox
                    board:onSwitchingKeyboardLayout()
                    if not live(board, field) then return end
                    key.keyboard_layout_dialog = Chooser:new{ parent = key, keyboard_state = state }
                    UI:show(key.keyboard_layout_dialog)
                end
            elseif r == 4 and i == 9 then
                key.guarded, key.delete = true, true
                key.callback = function() board:delChar() end
                key.hold_callback = function() repeatDelete(key) end
                key.swipe_callback = function(ges)
                    if ges.direction == "west" then board:delWord(true)
                    elseif ges.direction == "north" then board:delWord() end
                end
            elseif arrows[value] then
                local move = arrows[value]
                key.callback = function() board[move[1]](board) end
                key.hold_callback = function()
                    key.ignore_key_release = true
                    board[move[2]](board)
                end
            else
                key.action = value == "\n"
                key.guarded = key.action
                key.printable = not key.action and value ~= " "
                if key.action then key.enabled = select(2, Fields.action(board.inputbox)) end
                key.callback = function()
                    if not key.action or key.enabled then board:addChar(value) end
                end
                if chars then
                    key.hold_callback = function() Popup:new{ parent_key = key } end
                    key.swipe_callback = function(ges)
                        local alternate = chars[ges.direction] or value
                        board:addChar(type(alternate) == "table" and alternate.key or alternate)
                    end
                end
            end
            Look.face(canvas, key, r, i)
            canvas[#canvas+1], board.layout[r][i] = key, key
        end
    end
end
return E
