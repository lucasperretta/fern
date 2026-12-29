-- run-host:
-- covers: patches/storyteller-home/StorytellerHomeSearch.lua
-- covers: patches/FernKeyboardDisplay.lua patches/FernKeyboardFields.lua patches/FernScrollBar.lua
-- covers: patches/2-fern-keyboard.lua patches/FernKeyboardEnglish.lua patches/FernKeyboardLook.lua
-- covers: patches/2-fern-consistency-press.lua patches/2-fern-dialogs-shared.lua patches/FernFields.lua
-- covers: patches/KoboTheme.lua patches/KoboPopup.lua patches/FernWindow.lua patches/FernHardcover.lua patches/FernHardcoverCover.lua
-- covers: patches/FernMenuSearch.lua patches/FernFindInBook.lua patches/FernMarks.lua patches/FernNavigation.lua
-- covers: patches/2-fern-collections.lua patches/FernBluetoothPopup.lua patches/FernWifiPopup.lua patches/FernStorytellerAccount.lua
-- tier: everyday
-- Stock keyboard and text field, including the real window stack and gesture detector.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock" }
local unicode = require("ffi/utf8proc")
unicode.uppercase_dumb = function(s) return (s:upper():gsub("é", "É"):gsub("ñ", "Ñ")) end
unicode.lowercase_dumb = function(s) return (s:lower():gsub("É", "é"):gsub("Ñ", "ñ")) end
local ui, noop = k.ui.manager, function() end
k.device.performHapticFeedback, k.device.startTextInput = noop, noop
local widgets = T.use("widgets")
widgets.TextBoxWidget.getCharPos = function(self) return self.charpos, 1 end
T.use("registry")
T.module("ui/widget/textviewer", widgets.class{})
T.module("ui/network/manager", {})
local Keyboard = require("ui/widget/virtualkeyboard")
local Key = T.upvalue(Keyboard.addKeys, "VirtualKey")
local Input = require("ui/widget/inputtext")
local load_file = dofile
function dofile(path) return load_file(path:match("^frontend/") and T.stock() .. "/" .. path or path) end
local Theme = T.patch("KoboTheme")
Theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
T.patch("KoboPopup")
T.patch("2-fern-consistency-press")
T.patch("2-fern-dialogs-shared")
local Raw = require("device/input")
-- Like the host TextWidget, use rectangular glyphs here. ARM scenes use the
-- real font metrics and check the final pixels.
local renderer = require("ui/rendertext")
T.module("ffi/mupdf", { scaleBlitBuffer = function(bb, w, h) return bb:scale(w, h) end })
function renderer:getGlyph(face)
    local h = math.floor(face.size * .7)
    return { t = h, bb = { getHeight = function() return h end } }
end
function renderer:sizeUtf8Text(_, _, face, text)
    return { x = math.ceil(#text * face.size / 2), y_top = self:getGlyph(face).t, y_bottom = 0 }
end
function renderer:renderUtf8Text(bb, x, y, face, text, _, _, color)
    local size = self:sizeUtf8Text(0, nil, face, text)
    bb:paintRect(x, y - size.y_top, size.x, size.y_top, color)
end
T.patch("2-fern-keyboard")

local board, field
local function open(kind, height, scroll)
    k.ui.reset()
    local parent = require("ui/widget/container/inputcontainer"):new{}
    field = Input:new{ parent = parent, text = "", text_type = kind, width = 800, height = height or 90, scroll = scroll or false }
    parent[1], board = field, field.keyboard
    ui:show(parent)
    field:onShowKeyboard()
    ui:forceRePaint()
end
local function key(label, layout)
    if board._fern_grid and label == "⌥" then label = board.symbolmode and "ABC" or "123" end
    if board._fern_grid and label == "" then label = "⇧" end
    if board._fern_grid and label == "" then label = "⇪" end
    for _, row in ipairs(layout or board.layout) do
        for _, item in ipairs(row) do
            if item.label == label then return item end
        end
    end
    error("missing key")
end

local made, painted, build, paint
local new, draw, discarded = Key.new, Key.paintTo, 0
function Key:new(spec)
    made = made + 1
    local key = new(self, spec)
    if key.cell and key[1] then discarded = discarded + 1 end
    return key
end
function Key:paintTo(...) painted = painted + 1; return draw(self, ...) end
local addKeys, paintTo = Keyboard.addKeys, Keyboard.paintTo
function Keyboard:addKeys(...)
    local start = os.clock()
    addKeys(self, ...)
    build = build + os.clock() - start
end
function Keyboard:paintTo(...)
    local start = os.clock()
    paintTo(self, ...)
    paint = paint + os.clock() - start
end
local refresh, queue = ui._refresh
function ui:_refresh(mode, ...)
    if not mode then return refresh(self, mode, ...) end
    local start = os.clock()
    refresh(self, mode, ...)
    queue = queue + os.clock() - start
end
local stats = {}
local function measure(name, run)
    local n = #k.screen_refreshes
    made, painted, build, paint, queue = 0, 0, 0, 0, 0
    local start = os.clock()
    run()
    ui:forceRePaint()
    local elapsed = os.clock() - start
    local modes = {}
    for i = name == "open" and 1 or n + 1, #k.screen_refreshes do
        modes[#modes + 1] = k.screen_refreshes[i].mode
    end
    local s = stats[name] or { {}, {}, {}, {} }
    stats[name] = s
    for i, v in ipairs{ elapsed, build, paint, queue } do table.insert(s[i], v * 1000) end
    s.counts = ("%d/%d %s"):format(made, painted, table.concat(modes, "+"))
end
local openings = setmetatable({}, { __mode = "k" })
for i = 1, 51 do
    measure("open", open)
    openings[board] = i
    measure("letter", function() key("a"):onTapSelect() end)
    measure("shift", function() key(""):onTapSelect() end)
    measure("return", function() key("A"):onTapSelect() end)
    measure("shift_again", function() key(""):onTapSelect() end)
    key("A"):onTapSelect()
    measure("layer", function() key("⌥"):onTapSelect() end)
    key("⌥"):onTapSelect()
    measure("layer_again", function() key("⌥"):onTapSelect() end)
    measure("delete", function() key(""):onHoldSelect() end)
    measure("close", function() field:onCloseKeyboard() end)
    T.check(field:getText() == "aA", "held delete starts with one character")
    T.check(not board._fern_keys and not board._fern_layers, "close releases both the image and the saved layout")
end
-- Compiled traces can root a callback from the first opening. Release
-- only the test VM's code cache before checking application references.
jit.flush()
collectgarbage()
collectgarbage()
local retained = 0
for item, n in pairs(openings) do
    if item ~= board then print("retained earlier board", n) end
    retained = retained + 1
end
T.eq(retained, 1, "the preceding 50 keyboards are collectible")
print(("first open %.3f ms"):format(stats.open[1][1]))
for name, s in pairs(stats) do
    for i = 1, 4 do table.sort(s[i]) end
    print(("%s %.3f ms (build %.3f paint %.3f queue %.3f) %s"):format(name, s[1][26], s[2][26], s[3][26], s[4][26], s.counts))
end
T.eq(discarded, 0, "main keys skip the throwaway stock label and frame")
T.eq(stats.open.counts, "42/42 UI+UI", "one set of keys, one field and one keyboard refresh")
T.eq(stats.close.counts, "0/0 UI", "non-flashing close")
T.eq(stats.letter.counts, "0/0 UI", "field only")
T.eq(stats["return"].counts, "0/0 UI+UI", "one capital returns to the same lowercase keys")
T.eq(stats.delete.counts, "0/0 UI", "held delete paints the field alone")
local timers = {}
local input = k.device.input
input.main_finger_slot = 0
function input:setTimeout(slot, kind, run)
    T.eq(kind, "hold", "no double tap wait")
    timers[slot] = run
end
function input:clearTimeout(slot) timers[slot] = nil end
local detector = require("device/gesturedetector"):new{ screen = k.screen, input = input,
    active_contacts = {}, contact_count = 0, previous_tap = {}, clock_id = 1 }
input.gesture_detector = detector
local Event = require("ui/event")
local slots = { [0] = { slot = 0 }, { slot = 1 }, { slot = 2 } }
local function touch(slot, label)
    local t = slots[slot]
    if label then
        local d = key(label).dimen
        t.x, t.y = d.x + math.floor(d.w/2), d.y + math.floor(d.h/2)
        if k.screen:getTouchRotation() == 1 then t.x, t.y = t.y, k.screen:getWidth() - t.x end
    end
    k.clock = k.clock + 10000
    t.id, t.timev = label and slot + 1 or -1, k.clock
    return t
end
local function send(...)
    for _, g in ipairs(detector:feedEvent{...}) do
        ui:sendEvent(Event:new("Gesture", detector:adjustGesCoordinate(g)))
    end
end
open()
send(touch(0, "a"))
T.eq(field:getText(), "", "touch leaves the hold available")
send(touch(1, "e"))
send(touch(1))
send(touch(0))
T.check(field:getText() == "ae", "reversed lifts keep both letters in order")
send(touch(1, "e"), touch(0, "a"))
send(touch(0))
send(touch(0, "a"))
send(touch(0), touch(1))
T.check(field:getText() == "aeeaa", "same-frame contacts, then another tap while the first thumb is still down")
send(touch(1, ""))
send(touch(0, "e"))
send(touch(1), touch(0))
T.check(field:getText() == "aeeaaE" and board.keyboard_layer == 2, "overlap with Shift")
send(touch(0, "e"))
ui:sendEvent(Event:new("Gesture", detector:adjustGesCoordinate(timers[0]())))
local popup = ui:getNthTopWidget()
T.check(popup.parent_key == key("e"), "hold opens the accent popup")
timers[0] = nil
local accent = key("é", popup.layout).dimen
slots[0].x, slots[0].y = accent.x + 12, accent.y + 12
local start = #k.screen_refreshes
send(touch(0))
ui:forceRePaint()
T.eq(#k.screen_refreshes - start, 2, "one refresh for the field, one to remove the accent popup")
T.check(field:getText() == "aeeaaEé" and ui:getNthTopWidget() == board, "slide and release inserts only the accent")
key(""):onTapSelect()
key("E"):onSwipeKey(nil, { direction = "north" })
T.check(board.keyboard_layer == 2 and field:getText():sub(-1) == "e", "a swipe consumes one-shot Shift")
key(""):onTapSelect()
key("E"):onHoldSelect()
popup = ui:getNthTopWidget()
key("É", popup.layout):onTapSelect()
T.check(board.keyboard_layer == 2 and field:getText():sub(-2) == "É", "a popup accent consumes one-shot Shift")
send(touch(0, "⇧"))
ui:sendEvent(Event:new("Gesture", detector:adjustGesCoordinate(timers[0]())))
timers[0] = nil
send(touch(0))
key("E"):onSwipeKey(nil, { direction = "north" })
T.check(board.shiftmode and not board.release_shift, "a swipe keeps Caps on")
key(""):onTapSelect()
key("⌥"):onTapSelect()
made = 0
key("⌥"):onTapSelect()
key(""):onTapSelect()
key("A"):onTapSelect()
key("⌥"):onTapSelect()
T.eq(made, 0, "no rebuilding a visited layer")
key("⌥"):onTapSelect()
send(touch(0, ""))
ui:sendEvent(Event:new("Gesture", detector:adjustGesCoordinate(timers[0]())))
timers[0] = nil
local after_delete = field:getText()
send(touch(0, "m"))
send(touch(0))
T.check(field:getText() == after_delete, "lifting off held delete over a letter inserts nothing")
field:onCloseKeyboard()
local function pairOutside()
    local a, b = touch(0, "a"), touch(1, "e")
    a.y, b.y = 35, 35
    detector:feedEvent{a,b}
    local events = detector:feedEvent{touch(1), touch(0)}
    T.check(#events == 1 and events[1].ges == "two_finger_tap", "outside the keys the gesture stays paired")
end
pairOutside()
open()
pairOutside()
local expected = ""
local down, overlap, lift = 0, 0, 0
for i = 1, 250 do
    k.settings.keyboard_swipes_enabled = i <= 125
    local first, second = i % 2, 1 - i % 2
    local a, b = i % 3 == 0 and "a" or "n", i % 5 == 0 and "n" or "m"
    local start = os.clock()
    send(touch(first, a))
    down = math.max(down, os.clock() - start)
    start = os.clock()
    send(touch(second, b))
    overlap = math.max(overlap, os.clock() - start)
    start = os.clock()
    send(touch(0))
    send(touch(1))
    lift = math.max(lift, os.clock() - start)
    expected = expected .. a .. b
    T.check(field:getText() == expected, "two thumbs in order at pair " .. i)
end
k.settings.keyboard_swipes_enabled = nil
print(("max host ms for first touch %.3f, overlapping touch %.3f, both lifts %.3f"):format(down*1000, overlap*1000, lift*1000))
send(touch(0, "a"))
detector:dropContacts()
send(touch(0))
T.check(field:getText() == expected, "a canceled contact leaves no edit")
T.check(detector.contact_count == 0 and not next(timers), "all slots and timers released")
field:onCloseKeyboard()

-- A new layout or orientation must never resurrect old positions or colors.
local function checkPixels()
    local bb, d = k.screen.bb, board.dimen
    local before = bb:copy()
    bb:paintRect(0, d.y, d.w, d.h, require("ffi/blitbuffer").COLOR_BLACK)
    painted = 0
    key("a"):onTapSelect()
    T.eq(painted, 0, "the field may overpaint the board without repainting individual keys")
    local same = true
    for y = d.y, d.y + d.h - 1, 5 do
        for x = 0, d.w - 1, 5 do
            if bb:getPixel(x,y) ~= before:getPixel(x,y) then same = false end
        end
    end
    before:free()
    T.check(same, "the keyboard image restores the covered pixels")
end
open()
checkPixels()
k.screen.night_mode = true
key("e"):onTapSelect()
T.check(painted > 0, "Night mode repaints the keys")
checkPixels()
k.screen:setRotationMode(1)
k.settings.keyboard_key_font_size = 32
board:init()
ui:setDirty(board, "ui", board.dimen)
ui:forceRePaint()
checkPixels()
send(touch(0, "q"))
send(touch(1, "w"))
send(touch(0), touch(1))
T.check(field:getText():sub(-2) == "qw", "two thumbs in landscape")
local lower = board.layout
key("⌥"):onTapSelect()
key("⌥"):onTapSelect()
T.check(board.layout == lower, "symbols return to the same keyboard")
key("⌥"):onTapSelect()
board:setKeyboardLayout("es")
ui:forceRePaint()
key("⌥"):onTapSelect()
key("ñ"):onTapSelect()
T.check(field:getText():sub(-2) == "ñ", "language change discards the old keys")
board:setKeyboardLayout("en")
ui:forceRePaint()
field:onCloseKeyboard()
k.screen:setRotationMode(0)
k.screen.night_mode, k.settings.keyboard_key_font_size = false, nil
open()
key("e"):onTapSelect()
field:onCloseKeyboard()
ui:sendEvent(Event:new("TextInput", "w"))
T.check(field:getText() == "ew" and not board:isVisible(), "physical text input with the keyboard hidden")
field:onShowKeyboard()
ui:forceRePaint()
ui:sendEvent(Event:new("KeyPress", require("device/key"):new("RPgFwd", {})))
T.check(board:isVisible() and field:getText() == "ew", "a page button inserts nothing")
field:onCloseKeyboard()
open("password")
local logger, leaked = require("logger"), false
function logger.dbg(tag)
    if tag == "add char" or tag == "update key" or tag == "input event" or tostring(tag):find("tap detected") then leaked = true end
end
send(touch(0, "e")); send(touch(0))
T.upvalue(Raw.waitEvent, "logger").dbg("input event")
T.check(not leaked and field.text_widget.text == "*", "password masked, no debug trace")
field:onCloseKeyboard()
do
    open("password")
    local other = Input:new{ parent = field.parent, text = "", width = 800, height = 70, scroll = false }
    other:onShowKeyboard()
    other:onCloseKeyboard()
    leaked = false
    send(touch(0, "⇧")); send(touch(0)); send(touch(0, "E")); send(touch(0))
    T.upvalue(Raw.waitEvent, "logger").dbg("input event")
    T.check(not leaked, "an uncovered password field stays private")
    T.check(not board.shiftmode and field.text_widget.text == "*", "the uncovered keyboard consumes Shift")
    field:onCloseKeyboard()
    leaked = false
    T.upvalue(Raw.waitEvent, "logger").dbg("input event")
    T.check(not leaked, "a visible password field stays private with the keyboard hidden")
end
made = 0
local dummy = Keyboard:new{ inputbox = { for_measurement_only = true } }
T.eq(dummy.dimen.h, board.dimen.h, "the measuring field gets the actual height")
T.eq(made, 0, "the measuring field builds no keys")
dummy:free()
local hidden = Input:new{ parent = {}, text = "", width = 800, height = 90, scroll = false, focused = false }
T.eq(made, 0, "the hidden field waits for first show")
hidden:onShowKeyboard()
ui:forceRePaint()
T.eq(made, 42, "the first show builds once")
hidden:onCloseKeyboard()
hidden:onShowKeyboard()
ui:forceRePaint()
T.eq(made, 42, "showing the same field reuses its keyboard")
hidden:onCloseKeyboard()
for lang in pairs(Keyboard.lang_to_keyboard_layout) do
    k.settings.keyboard_layout = lang
    open()
    local layout = board.layout
    local root = "ui/data/keyboardlayouts/"
    if lang == "ko_KR" or lang == "ja" or lang == "zh" then
        local fn
        if lang == "ko_KR" then fn = field.addChars
        elseif lang == "ja" then fn = T.upvalue(package.loaded[root.."ja_keyboard"].wrapInputBox, "wrappedAddChars")
        else fn = package.loaded[root.."generic_ime"].getCandidates end
        local log = T.upvalue(fn, "logger")
        T.check(log and log ~= logger and log.dbg ~= logger.dbg, "no debug trace in " .. lang)
    end
    board:setLayer("Shift")
    ui:forceRePaint()
    board:setLayer("Shift")
    ui:forceRePaint()
    if lang == "en" then
        T.check(board.layout == layout, "English reuses the same keys")
    else
        T.check(not board._fern_keys and not board._fern_layers and not rawget(detector,"feedEvent"), "stock " .. lang)
    end
    field:onCloseKeyboard()
end

k.settings.keyboard_layout = "en"
local function paintedPixels(clean, d)
    local bb = k.screen.bb
    local changed = 0
    for y = d.y, d.y + d.h - 1 do
        for x = d.x, d.x + d.w - 1 do
            if bb:getPixel(x,y) ~= clean:getPixel(x,y) then changed = changed + 1 end
        end
    end
    return changed
end
local function hold(label)
    send(touch(0, label))
    local run = timers[0]
    timers[0] = nil
    ui:sendEvent(Event:new("Gesture", detector:adjustGesCoordinate(run())))
end
local function click(label) send(touch(0, label)); send(touch(0)) end
do
    open()
    send(touch(0, "a")); send(touch(1, "Space"))
    send(touch(1)); send(touch(0))
    send(touch(0, "Space"))
    local t = touch(0, "Space")
    t.x = t.x + 12
    send(t); send(touch(0))
    T.eq(field:getText(), "a  ", "quick overlap and short slip still type spaces")
    hold("Space"); send(touch(0))
    T.eq(field:getText(), "a  ", "holding still never types a space")
    field:onCloseKeyboard()
end
do
    for _, during in ipairs{false, true} do
        open()
        local notice = require("ui/widget/container/inputcontainer"):new{ modal = true, toast = true, disable_double_tap = not during }
        if during then send(touch(0, "e")) end
        ui:show(notice)
        if not during then send(touch(0, "e")) end
        send(touch(0))
        T.eq(field:getText(), "e", "a toast leaves typing alone")
        local interval = detector.ges_tap_interval
        detector.ges_tap_interval = 70000
        click("e")
        detector.ges_tap_interval = interval
        T.eq(field:getText(), "ee", "the toast cannot replace the keyboard tap interval")
        T.eq(input.disable_double_tap, not during, "the keyboard leaves the outside gesture settings alone")
        ui:close(notice)
        field:onCloseKeyboard()
    end

    for _, lifted in ipairs{false, true} do
        open()
        field:addChars("abc")
        send(touch(0, "")); send(touch(1, "n"))
        if lifted then send(touch(1)) end
        local g = timers[0]()
        if g then ui:sendEvent(Event:new("Gesture", detector:adjustGesCoordinate(g))) end
        k.ui.advance(.4)
        if not lifted then send(touch(1)) end
        T.eq(field:getText(), "abc", "Backspace has not lifted yet")
        send(touch(0))
        T.eq(field:getText(), "abn", "an overlapping Backspace is one tap before the letter")
        field:onCloseKeyboard()
    end

    open()
    field:addChars("one\nété threeabcdefghijTAIL")
    field.charpos = #field.charlist - 3
    hold("")
    k.ui.advance(1.49)
    T.eq(field:getText(), "one\nété threeTAIL", "the first ten ticks delete letters")
    k.ui.advance(.01)
    T.eq(field:getText(), "one\nété TAIL", "the next tick deletes the word before the caret")
    k.ui.advance(.299)
    T.eq(field:getText(), "one\nété TAIL", "word repeats wait 300 ms")
    k.clock = k.clock + 1000000
    k.ui.tick()
    send(touch(0)); k.ui.advance(1)
    T.eq(field:getText(), "one\nTAIL", "one word with its trailing space, no catch-up or extra deletion")
    field:undoLastDeletion()
    T.eq(field:getText(), "one\nété TAIL", "Undo restores the last word")
    field:onCloseKeyboard()

    open()
    local letters = k.screen.bb:copy()
    hold("e")
    local pop = ui:getNthTopWidget()
    local function outside()
        local box, d = pop.box, board.dimen
        T.eq(paintedPixels(letters, d), paintedPixels(letters, d:intersect(box)),
            "holding e changes no keyboard pixel beyond the actual popup")
    end
    outside()
    local function move(item)
        local r, t = item.dimen, touch(0, "e")
        t.x, t.y = r.x + math.floor(r.w/2), r.y + math.floor(r.h/2)
        send(t)
    end
    local origin, target, other = key("e", pop.layout), key("é", pop.layout)
    for _, row in ipairs(pop.layout) do
        for _, item in ipairs(row) do
            if item ~= target and item ~= origin then other = item end
        end
    end
    local n = #k.screen_refreshes
    local clean = k.screen.bb:copy()
    move(other); move(target)
    k.ui.advance(.08); ui:forceRePaint()
    T.eq(#k.screen_refreshes - n, 2, "only the old and latest accent cells change")
    for _, item in ipairs{origin, target} do
        local found = false
        for i = n+1, #k.screen_refreshes do
            local r = k.screen_refreshes[i]
            if r.mode == "UI" and item[1].dimen:contains(r) and paintedPixels(clean, r) > 0 then found = true end
        end
        T.check(found, "non-flashing refresh confined to the choice")
    end
    outside()
    letters:free()
    T.eq(paintedPixels(clean, other[1].dimen), 0, "the intermediate choice never paints")
    n = #k.screen_refreshes
    move(target); k.ui.advance(.08); ui:forceRePaint()
    T.eq(#k.screen_refreshes, n, "staying on one accent sends nothing")
    move(origin); k.ui.advance(.08); ui:forceRePaint()
    T.eq(paintedPixels(clean, pop.box), 0, "sliding back restores the original outline")
    clean:free()
    move(other); move(target); send(touch(0)); ui:forceRePaint()
    n = #k.screen_refreshes
    k.ui.advance(.2); ui:forceRePaint()
    T.check(#k.screen_refreshes == n and field:getText() == "é", "release uses the last cell and retires its paint")
    field:onCloseKeyboard()
end

open()
click("⇧")
click("2")
click("A")
T.check(field:getText() == "2A" and board.keyboard_layer == 2, "digits preserve Shift until a letter")
click("⇧")
field.readonly = true
click("A")
field.readonly = false
T.check(board.shiftmode, "a rejected edit keeps Shift")
click("⬆")
hold("⇧")
send(touch(0))
click("123")
click("#+=")
click("ABC")
T.check(board.shiftmode and not board.release_shift, "Caps survives both symbol pages")
field:onCloseKeyboard()
field:onShowKeyboard()
ui:forceRePaint()
T.check(board.shiftmode and not board.release_shift, "Caps survives reopen on this field")
click("⇪")
click("e")
local text = field:getText()
hold("a")
popup = ui:getNthTopWidget()
send(touch(0))
T.check(ui:getNthTopWidget() == popup and field:getText() == text, "edge popup guards lift")
ui:close(popup)
ui:forceRePaint()
for _, pair in ipairs{ {"n", "ñ"}, {"N", "Ñ"} } do
    if pair[1] == "N" then click("⇧") end
    hold(pair[1])
    popup = ui:getNthTopWidget()
    send(touch(0))
    key(pair[2], popup.layout):onTapSelect()
    click("e")
    text = text .. pair[2] .. "e"
    T.check(field:getText() == text, "alternate and immediate next letter")
end
hold("123")
send(touch(0))
local chooser = ui:getNthTopWidget()
T.check(chooser ~= board and not board.symbolmode, "hold opens the layout chooser")
ui:close(chooser)
ui:forceRePaint()
field:onCloseKeyboard()
open()
field:addChars("abcdef")
hold("")
T.check(field:getText() == "abcde", "one deletion at threshold")
k.ui.advance(.149)
T.check(field:getText() == "abcde", "no early repeat")
k.ui.advance(.001)
T.check(field:getText() == "abcd", "one deletion per tick")
k.clock = k.clock + 900000
k.ui.tick()
T.check(field:getText() == "abc", "a stalled frame never catches up")
send(touch(0))
k.ui.advance(.6)
T.check(field:getText() == "abc" and not (board._fern_session and board._fern_session.repeat_delete), "release stops repeat")
hold("")
k.ui.advance(.6)
send(touch(0))
T.check(field:getText() == "" and not (board._fern_session and board._fern_session.repeat_delete), "repeat ends at field start")
for _, stop in ipairs{ "slide", "focus", "close", "rotate", "second" } do
    field:addChars("abcdef")
    hold("")
    local prev = field:getText()
    if stop == "slide" then send(touch(0, "m"))
    elseif stop == "focus" then field.focused = false
    elseif stop == "close" then field:onCloseKeyboard()
    elseif stop == "rotate" then board:init()
    else send(touch(1, "n")) end
    k.ui.advance(.5)
    T.check(field:getText() == prev and not (board._fern_session and board._fern_session.repeat_delete), "repeat stopped by " .. stop)
    detector:dropContacts()
    timers = {}
    field:onCloseKeyboard()
    open()
end
field:addChars("one\nétéabc")
field.charpos = 8
key(""):onSwipeKey(nil, { direction = "west" })
T.check(field:getText() == "one\nabc", "west swipe keeps the suffix and preceding newline")
field:undoLastDeletion()
T.check(field:getText() == "one\nétéabc", "Undo restores a word")
key(""):onSwipeKey(nil, { direction = "north" })
T.check(field:getText() == "one\n", "north swipe deletes the whole word")
field:onCloseKeyboard()
k.settings.ges_tap_interval_on_keyboard_ms = 70
detector.previous_tap = {}
open()
click("a")
click("a")
T.check(field:getText() == "a", "explicit tap interval still suppresses a bounce")
k.ui.advance(.1)
click("a")
T.check(field:getText() == "aa", "tap after interval")
field:onCloseKeyboard()
k.settings.ges_tap_interval_on_keyboard_ms = nil

do
    local painter = T.patch("FernKeyboardLook")
    unicode.lowercase = unicode.lowercase_dumb
    Theme.saveColor(nil, "#fffada", "Pale")
    local function shown(c, night)
        local v = c:getColorRGB32()
        if night then return {255-v.r,255-v.g,255-v.b} end
        return {v.r,v.g,v.b}
    end
    for id in pairs(Theme.palettes) do
        Theme.set("palette", id)
        for _, night in ipairs{true,false} do
            k.screen.night_mode = night
            for _, rgb in ipairs{true,false} do
                local colors = painter.colors(rgb)
                local fill = shown(colors.fill, night)
                T.check(fill[1] == fill[2] and fill[2] == fill[3], id .. " neutral keys")
                T.check(Theme.contrast(shown(colors.ink, night), fill) >= 4.5, id .. " typing contrast")
                T.check(Theme.contrast(shown(colors.action_ink, night), shown(colors.action, night)) >= 5,
                    id .. " action contrast")
            end
        end
    end
    Theme.reset()
end
local Look = T.patch("FernKeyboardLook")
local function sweep()
    for _, row in ipairs(board.layout) do
        for i, item in ipairs(row) do
            local c = item.cell
            local function owner(x, y) return Look.hit(board, { x = x, y = board.dimen.y + y }) end
            T.check(owner(c.x + c.w/2, c.y + c.h/2) == item, "the face owns its center")
            for delta = -1, 1 do
                for _, x in ipairs{ c.x - 1, c.x, c.x + 1, c.x + c.w - 1, c.x + c.w, c.x + c.w + 1 } do
                    for _, y in ipairs{ c.y + delta, c.y + c.h + delta } do
                        local got = owner(x, y)
                        T.check(not got or not got.guarded, "corners cannot submit or delete")
                    end
                end
                if i > 1 and item.guarded then
                    for dx = -5, 4 do
                        T.eq(owner(c.x + dx, c.y + c.h/2), row[i-1], "no dead strip beside a guarded key")
                    end
                end
                if i > 1 and not item.guarded then
                    T.check(owner(c.x + delta, c.y + c.h/2) == (delta < 0 and row[i-1] or item), "one seam owner")
                end
            end
        end
    end
    T.check(not Look.hit(board, {x = 0, y = board.dimen.y + 80}), "outside margin")
end
for _, rotation in ipairs{0, 1} do
    k.screen:setRotationMode(rotation)
    open()
    T.eq(board.height, rotation == 0 and 610 or 590, "keyboard height")
    local g = board._fern_grid
    for i, label in ipairs{"Hide", "123", "Space", "⮠"} do
        T.eq(board.layout[5][i].label, label, "fixed bottom row")
    end
    T.eq(key("Space").cell.w, 6*g.unit, "six units for Space")
    for r, letters in ipairs{"1234567890","qwertyuiop","asdfghjkl","zxcvbnm"} do
        local start = ({0,0,.5,1.5})[r]
        for j = 1, #letters do
            local c = key(letters:sub(j,j)).cell
            T.check(c.x == g.left+(start+j-1)*g.unit and c.y == g.top+(r-1)*g.pitch,
                "number and letter positions stay fixed")
        end
    end
    sweep()
    local reachable = {}
    local function collect(item)
        if item then reachable[type(item) == "table" and item.key or item] = true end
    end
    for _, control in ipairs{ "⇧", "123", "#+=", "ABC" } do
        if board.symbolmode then
            for i, label in ipairs{"Hide", "ABC", "←", "→", "Space", "⮠"} do
                T.eq(board.layout[5][i].label, label, "both symbol pages have the same controls")
            end
            T.eq(key("Space").cell.w, 4*g.unit, "arrows share the letters spacebar area")
        end
        if control == "#+=" then
            for i, label in ipairs{".", ",", "?", "!", "'", "↑", "↓"} do
                T.eq(board.layout[4][i+1].label, label, "punctuation and arrows on 123")
            end
        end
        for i, item in ipairs(board.layout[1]) do T.eq(item.key, tostring(i%10), "digits stay in place") end
        for _, row in ipairs(board.layout) do
            for _, item in ipairs(row) do
                if item.printable and item.key_chars then
                    item:onHoldSelect()
                    local choices = ui:getNthTopWidget()
                    ui:forceRePaint()
                    T.check(choices.parent_key == item and k.screen:getSize():contains(choices.box), "hold fits on screen")
                    ui:close(choices)
                    ui:forceRePaint()
                end
                collect(item.key)
                for _, value in pairs(item.key_chars or {}) do collect(value) end
            end
        end
        click(control)
        sweep()
    end
    for _, c in ipairs(require("util").splitToChars([=[.,@#$%&-+()/:;'"!?_=*[]<>^~`|\{}€£¥¢°±×÷•…–—«»]=])) do
        T.check(reachable[c], "every earlier punctuation mark and symbol stays reachable")
    end
    for _, row in ipairs(board.KEYS) do
        for _, spec in ipairs(row) do
            for _, entry in ipairs(spec) do
                local values = type(entry) == "table" and entry or {entry}
                for slot, value in pairs(values) do
                    if slot ~= "alt_label" and slot ~= "label" and slot ~= "width" then
                        T.check(reachable[type(value) == "table" and value.key or value], "stock alternative reachable")
                    end
                end
            end
        end
    end
    field:onCloseKeyboard()
end
k.screen:setRotationMode(0)
do
    local screen, original = k.screen, ui._refresh
    screen.wait_for_submission_after = true
    for _, outer in ipairs{false, true} do
        for _, hideFirst in ipairs{false, true} do
            if outer then open() end
            local prior = ui._refresh
            local function wrapper(...) return prior(...) end
            ui._refresh = wrapper
            if not outer then open() end
            local saved = ui._refresh
            local function remove()
                if ui._refresh == wrapper then ui._refresh = prior end
            end
            if not hideFirst then remove() end
            field:onCloseKeyboard()
            if hideFirst then remove() end
            for _, fn in ipairs{saved, ui._refresh} do
                ui._refresh_stack = {}
                local ok = pcall(fn, ui, "ui", field.dimen, true)
                T.check(ok and #ui._refresh_stack == 1 and ui._refresh_stack[1].dither, "retired refresh forwards unchanged")
            end
            ui._refresh = original
        end
    end
    screen.wait_for_submission_after = nil
end
-- At an 80 ms cadence the old 170 ms wait exhausts a finite input
-- queue. Model 102 complete contacts, not a claim about kernel capacity.
local screen = k.screen
local stockUI = screen.refreshUIImp
-- Service timers between input frames, including a field submission
-- that falls between two taps at the faster cadence.
local function untilTime(at)
    while k.clock < at do
        local task = ui._task_queue[#ui._task_queue]
        k.clock = math.max(k.clock, math.min(task and task.time or at, at))
        k.ui.tick(); ui:forceRePaint()
    end
end
local function rapid(paced, send_us, spacing)
    local ordinary = spacing == 200000
    local total = ordinary and 10 or 500
    local lifts, delays, worst = {}, {}, 0
    screen.wait_for_submission_after = true
    local sent, shown, waits = 0, 0, 0
    function screen:refreshUIImp(x, y, w, h, ...)
        if self.wait_for_submission_after then
            waits, k.clock = waits + 1, k.clock + 170000
        end
        if field and field.dimen and field.dimen.y == y and field.dimen.w == w then
            for j = shown+1, #field:getText() do
                delays[j] = k.clock - lifts[j]
                worst = math.max(worst, delays[j])
            end
            sent, shown = sent + 1, #field:getText()
        end
        k.clock = k.clock + send_us
        return stockUI(self, x, y, w, h, ...)
    end
    local driver = screen.refreshUIImp
    if not paced then k.device.model = "baseline" end
    -- Match stock's fixed viewport. The host box normally reports the
    -- entire document height to the scroll bar as the text wraps.
    local height = widgets.TextBoxWidget.getTextHeight
    function widgets.TextBoxWidget:getTextHeight() return self.shown_lines * self.line_height_px end
    open(nil, 90, true) -- ScrollTextWidget and InputText both request a refresh.
    k.device.model = "Kobo_monza"
    k.ui.advance(.3)
    local then_waits = waits
    ui:setDirty(nil, "ui", field.dimen:copy())
    ui:forceRePaint()
    T.eq(waits, then_waits+1, "even identical coordinates from another widget keep their wait")
    sent, waits = 0, 0
    local start, i, expected = k.clock, 1, ""
    while i <= total do
        local arrived = math.min(total, math.floor((k.clock-start)/spacing)+1)
        if arrived - i + 1 > 102 then i = arrived end
        local at = start + (i-1)*spacing
        untilTime(at)
        local letter = i%2 == 0 and "n" or "e"
        expected = expected .. letter
        -- The processor can be resting between isolated taps. Charge
        -- that delay to the edit, separately from the display cost.
        local elapsed = k.clock
        local down = touch(0, letter)
        down.timev = at
        k.clock = elapsed
        send(down)
        untilTime(at + 30000)
        elapsed = k.clock
        local up = touch(0)
        up.timev = at + 30000
        lifts[#expected] = up.timev
        k.clock = elapsed + (ordinary and 110000 or 17000)
        send(up)
        k.ui.tick(); ui:forceRePaint()
        i = i + 1
    end
    untilTime(k.clock + 160000)
    T.check(field:getText() == expected and shown == #expected, "last submitted frame includes every accepted edit")
    print(("driver simulation (%.1f ms, %d ms spacing): %d of %d taps, %d sends, %d waits, %.1f ms worst")
        :format(send_us/1000, spacing/1000, #expected, total, sent, waits, worst/1000))
    if paced then
        T.check(#expected == total and #delays == total and waits == 0, "no lost taps or blocking submission")
        if spacing >= 80000 then T.eq(sent, total, "one submission per letter when the cadence allows") end
    else T.check(#expected < 500 and waits == #expected, "the old driver loses taps") end
    field:onCloseKeyboard()
    widgets.TextBoxWidget.getTextHeight = height
    T.check(screen.refreshUIImp == driver, "normal driver restored")
    screen.refreshUIImp, screen.wait_for_submission_after = stockUI, nil
end
rapid(false, 22000, 80000)
rapid(true, 4500, 200000)
for _, cost in ipairs{4500, 22000, 40000} do
    rapid(true, cost, 80000)
    rapid(true, cost, 70000)
end

-- Alternate lift order and slots. A single field send can contain both
-- edits. Charge the time waiting for the older finger to the earlier lift.
local function twoThumbs(send_us)
    local lifts, shown, expected, worst, waits = {}, 0, "", 0, 0
    screen.wait_for_submission_after = true
    function screen:refreshUIImp(x, y, w, h, ...)
        if #lifts > shown and y == field.dimen.y and w == field.dimen.w then
            if self.wait_for_submission_after then waits = waits+1 end
            local text = field:getText()
            T.eq(text, expected:sub(1, #text), "each submission is an ordered prefix")
            for j = shown+1, #text do worst = math.max(worst, k.clock-lifts[j]) end
            shown = #text
        end
        k.clock = k.clock + send_us
        return stockUI(self, x, y, w, h, ...)
    end
    open()
    k.ui.advance(.4)
    -- The shared press handler paints before send() returns.
    field.edit_callback = function() k.clock = k.clock + 17000 end
    local start = k.clock
    local function frame(at, slot, label)
        untilTime(at)
        local now = k.clock
        local t = touch(slot, label)
        k.clock, t.timev = now, at
        send(t)
        k.ui.tick(); ui:forceRePaint()
    end
    for i = 1, 250 do
        local a, b = i%2, 1-i%2
        local first, second = i%3 == 0 and "n" or "e", i%4 == 0 and "e" or i%3 == 0 and "m" or "r"
        expected = expected .. first .. second
        local at = start + (i-1)*160000
        frame(at, a, first); frame(at+30000, b, second)
        local reverse = i%4 < 2
        lifts[2*i-1], lifts[2*i] = at+(reverse and 85000 or 65000), at+(reverse and 65000 or 85000)
        frame(at+65000, reverse and b or a)
        frame(at+85000, reverse and a or b)
    end
    untilTime(k.clock + 200000)
    print(("two thumbs: %d of 500, max lift to submission %.1f ms, %d waits"):format(shown, worst/1000, waits))
    T.check(shown == 500 and field:getText() == expected and worst <= 100000 and waits == 0, "500 overlapping taps meet the deadline")
    field:onCloseKeyboard()
    screen.refreshUIImp, screen.wait_for_submission_after = stockUI, nil
end
twoThumbs(4500)
twoThumbs(22000)

open()
local calls = 0
key("⮠").callback = function() calls = calls + 1 end
send(touch(0, "⮠")); send(touch(1, "e"))
T.eq(calls, 0, "second thumb cannot submit")
send(touch(1)); send(touch(0))
T.check(calls == 1 and field:getText() == "e", "each control waits for its own lift")
send(touch(0, "⇧")); send(touch(1, "e")); send(touch(1))
T.check(not board.shiftmode and field:getText() == "e", "Shift waits too")
send(touch(0))
T.check(field:getText() == "eE", "Shift before letter with reversed lifts")
click("⇧"); click("⬆")
T.check(board.shiftmode and not board.release_shift, "quick second Shift locks")
click("⇪"); click("⇧"); k.ui.advance(.8); click("⬆")
T.check(not board.shiftmode, "a slow second Shift cancels")
hold("")
send(touch(1, "n")); send(touch(1)); k.ui.advance(.6); send(touch(0))
T.check(field:getText() == "en", "the second thumb stops repeat and inserts its letter")
field.charpos = 1
for dx = -4, 3 do
    local gap = touch(0, "⮠")
    gap.x = key("⮠").cell.x + dx
    send(gap); send(touch(0))
end
T.check(field.charpos == 9 and calls == 1, "the spacebar owns the gap beside the action")
send(touch(0, "a"))
field:onCloseKeyboard()
T.check(not rawget(detector,"feedEvent"), "no detector hook while hidden")
open(); send(touch(0))
T.check(field:getText() == "", "late lift cannot reach a new field")
send(touch(0, "a")); board:init(); ui:setDirty(board, "ui", board.dimen); ui:forceRePaint(); send(touch(0))
T.check(field:getText() == "", "late lift after rotation")
hold("e")
slots[0].x, slots[0].y = 10, 10
send(touch(0))
T.check(ui:getNthTopWidget() == board and field:getText() == "", "outside lift closes accents")
hold("e"); field:onCloseKeyboard(); send(touch(0))
T.check(not ui:getNthTopWidget().parent_key, "closing also closes the popup")
open()
local bad = key("e")
bad.callback = function() error("action failed") end
local ok, why = pcall(bad.onTapSelect, bad, false, { fern_next_letter = true })
T.check(not ok and why:find("action failed") and not board._fern_next_letter, "callback error propagates after cleanup")
T.check(not bad.flash_keyboard, "no dependency on the other press patch")
field:onCloseKeyboard()
k.device.stopTextInput = noop
widgets.TextBoxWidget.focus, widgets.TextBoxWidget.unfocus = noop, noop
k.ui.reset()
local dialog = require("ui/widget/multiinputdialog"):new{ title = "Example", fields = {{text = "first"}, {text = "other"}},
    focused_field_idx = 2, buttons = {{{ text = "OK", callback = noop }}} }
ui:show(dialog); dialog:onShowKeyboard(); ui:forceRePaint()
for _, lang in ipairs{"es", "en"} do
    local before = #k.screen_refreshes
    made = 0
    dialog._input_widget.keyboard:setKeyboardLayout(lang)
    ui:forceRePaint()
    local current = dialog._input_widget.keyboard
    local count = 0
    for _, row in ipairs(current.layout) do count = count + #row end
    T.check(made == count and dialog._input_widget.idx == 2 and dialog._input_widget:getText() == "other", "one build, current field retained")
    T.check(#k.screen_refreshes == before + 1 and k.screen_refreshes[before+1].mode == "UI"
        and k.screen_refreshes[before+1].y > 0, "one bounded layout refresh")
end
field, board = dialog._input_widget, dialog._input_widget.keyboard
local original = board[1]
dialog:onSwitchFocus(field)
T.check(original == board[1] and board.visible, "tapping current field leaves the board in place")
send(touch(0, "a"))
dialog:onSwitchFocus(dialog.input_fields[1])
field, board = dialog._input_widget, dialog._input_widget.keyboard
ui:forceRePaint(); send(touch(0)); click("e")
T.check(field:getText() == "firste" and dialog.input_fields[2]:getText() == "other", "new focus receives only the new tap")
dialog:onCloseKeyboard()
local function form(spec)
    k.ui.reset()
    dialog = require("ui/widget/inputdialog"):new(spec)
    ui:show(dialog)
    dialog:onShowKeyboard()
    ui:forceRePaint()
    field = dialog._input_widget
    board = field.keyboard
end
local function action() return board.layout[5][#board.layout[5]] end
local function settle() k.ui.advance(.31); ui:forceRePaint() end
do
    open()
    local owner, moves = field.parent, 0
    function owner:onKeyboardHeightChanged()
        T.check(not board.visible, "reposition the window after hiding")
        moves = moves + 1
    end
    click("Hide")
    T.eq(moves, 1, "notify the window that moves with the keyboard")
    field:onShowKeyboard()
    ui:forceRePaint()
    function owner:keyboardShown() return field end
    function owner:hideKeyboard()
        moves = moves + 1
        field:onCloseKeyboard()
    end
    click("Hide")
    T.check(not board.visible and moves == 2, "the navigation window hides and redraws itself once")
    for page = 1, 3 do
        local submits = 0
        form{ title = "Example", input = "kept", buttons = {{
            {text = "Send", is_enter_default = true, callback = function() submits = submits + 1 end}}} }
        if page > 1 then click("123") end
        if page == 3 then click("#+=") end
        click("Hide")
        settle()
        T.check(not board.visible and field:getText() == "kept" and submits == 0
            and ui:getNthTopWidget() == dialog, "hide does not submit or close the dialog")
        field.text_widget.moveCursorToXY = noop
        field:onTapTextBox(nil, {pos = {x=10,y=10}})
        ui:forceRePaint()
        T.check(board.visible and ui:getNthTopWidget() == board and field:getText() == "kept",
            "a field tap brings the keyboard back")
        local enabled = k.screen.bb:copy()
        dialog.deny_keyboard_hiding = true
        ui:setDirty(board)
        ui:forceRePaint()
        T.check(key("Hide")[1].spec.disabled and paintedPixels(enabled, key("Hide").dimen) > 0,
            "Hide looks switched off when the dialog requires the keyboard")
        T.eq(paintedPixels(enabled, key("⌥").dimen), 0, "disabling Hide leaves the layer key alone")
        click("Hide")
        T.check(board.visible, "a dialog can require its keyboard")
        dialog.deny_keyboard_hiding = false
        board:lockVisibility(true)
        ui:setDirty(board)
        ui:forceRePaint()
        T.check(key("Hide")[1].spec.disabled and paintedPixels(enabled, key("Hide").dimen) > 0,
            "Hide looks switched off under the visibility lock")
        field._fern_space, board._fern_shift_time = true, 7
        click("Hide")
        T.check(board.visible and field._fern_space and board._fern_shift_time == 7,
            "tapping switched-off Hide leaves typing state alone")
        board:lockVisibility(false)
        ui:setDirty(board)
        ui:forceRePaint()
        T.eq(paintedPixels(enabled, key("Hide").dimen), 0, "unlocking restores the usual Hide face")
        enabled:free()
        field:onCloseKeyboard()
    end

    open()
    local parent, toggles = field.parent, 0
    parent.deny_keyboard_hiding, parent.fullscreen, parent.add_nav_bar = true, true, true
    function parent:toggleKeyboard() toggles = toggles + 1 end
    ui:setDirty(board)
    ui:forceRePaint()
    T.check(not key("Hide")[1].spec.disabled, "Hide stays available with a keyboard button")
    click("Hide")
    T.eq(toggles, 1, "Hide calls the fullscreen navigation toggle")
    field:onCloseKeyboard()
end
local function prose()
    form{ title = "Review", input = "", input_hint = "A few words about the book", allow_newline = true,
        buttons = {{{text = "Save", callback = noop}}} }
end
prose()
T.check(board.shiftmode and key("A").label == "A", "visible capitals at start of review")
local edits = 0
field.edit_callback = function() edits = edits + 1 end
click("A"); click("Space")
T.check(field:getText() == "A " and not board.shiftmode, "space immediate")
click("Space")
T.check(field:getText() == "A. " and board.shiftmode and edits == 3, "one edit for double space")
click("B"); click("123"); click("."); click("ABC"); click("Space")
T.check(board.shiftmode, "next sentence")
click("⬆"); click("i"); click("⮠"); click("⮠"); click("A")
T.check(field:getText() == "A. B. i\n\nA", "manual override and two paragraphs")
click("Space"); k.ui.advance(.9); click("Space")
T.check(field:getText():sub(-3) == "A  ", "slow spaces stay literal")
click("b"); click("Space"); field:resyncPos(); click("Space")
T.check(field:getText():sub(-3) == "b  ", "caret movement cancels substitution")
click("e"); click("Space"); field:onCloseKeyboard(); field:onShowKeyboard(); ui:forceRePaint(); click("Space")
T.check(field:getText():sub(-3) == "e  ", "hide cancels substitution")
click("123"); click("?"); click("Space"); click("ABC")
T.check(board.shiftmode, "sentence case follows question mark from symbols")
click("⬆")
field:setText("aX"); field.charpos = 2
click("Space"); click("Space")
T.check(field:getText() == "a  X", "mid-line spaces stay literal")
field:onCloseKeyboard()
open()
click("a"); click("Space"); click("Space")
T.check(field:getText() == "a  " and not board.shiftmode, "unknown field stays literal")
field:onCloseKeyboard()

local submitted = 0
local function submit() submitted = submitted + 1 end
do
    local result = {}
    local function enabled() return field and field:getText() == "e" end
    local function search() result[#result+1] = field:getText() end
    form{ title = "Example", input = "", buttons = {{{ text = "Search", callback = search,
        enabled_func = enabled, is_enter_default = true }}} }
    T.check(not action().enabled, "Search begins disabled")
    send(touch(0, "e")); send(touch(1, "Search")); send(touch(1)); send(touch(0))
    settle()
    T.check(#result == 1 and result[1] == "e", "the queued letter enables Search before paint")
    field:onCloseKeyboard()
end
for _, label in ipairs{ "Search", "Open", "Find next", "Dictionary", "Wikipedia", "Home folder", "Current folder",
    "Connect", "Save", "Set", "Continue", "Log in", "Create", "Rename", "Apply", "OK", "Go", "Stream" } do
    local button = { text = label, callback = submit, is_enter_default = true }
    form{ title = "Example", input = "", buttons = {{{text = "Cancel", callback = noop}, button}} }
    T.check(action().label == label and action().enabled, "live default label " .. label)
    click("123"); click("#+=")
    T.check(action().label == label, "second symbol page uses the default")
    click("ABC"); click("a"); click("Space"); click("Space")
    T.check(field:getText() == "a  ", "no prose shortcuts in a command field")
    submitted = 0
    click(label); click(label)
    T.eq(submitted, 0, "Enter waits")
    settle()
    T.eq(submitted, 1, "one callback")
    click(label); click("e"); settle()
    T.eq(submitted, 1, "edit cancels the pending action")
    click(label); button.callback = function() submitted = submitted+2 end; settle()
    T.eq(submitted, 1, "destination change cancels the pending action")
    click(label); field:onCloseKeyboard(); settle()
    T.eq(submitted, 1, "hide cancels the pending action")
end
submitted = 0
local first = {text = "Dictionary", is_enter_default = true, callback = submit}
local second = {text = "Wikipedia", callback = submit}
form{ title = "Retry", input = "", buttons = {{ first, second }} }
click("Dictionary")
first.is_enter_default, second.is_enter_default = false, true
ui:setDirty(dialog, "ui", field.dimen); ui:forceRePaint()
settle()
T.check(action().label == "Wikipedia" and submitted == 0, "retry tracks the current default")
second.enabled = false
ui:setDirty(dialog, "ui", field.dimen); ui:forceRePaint()
click("Wikipedia"); settle()
T.check(not action().enabled and submitted == 0, "disabled action stays inactive")
second.enabled = true
ui:setDirty(dialog, "ui", field.dimen); ui:forceRePaint()
click("Wikipedia"); settle()
T.eq(submitted, 1, "retry after rejected input")
field:addChars("\n"); field:addChars("a\nb"); settle()
T.check(submitted == 1 and field:getText() == "\na\nb", "paste is literal even for newline alone")
field:onCloseKeyboard()
form{ title = "Rename", input = "", buttons = {{{ text = "Rename", callback = submit }}} }
click(""); settle()
T.check(action().label == "" and not action().enabled and submitted == 1 and field:getText() == "", "button-only form")
field:onCloseKeyboard()
form{ title = "Page", input = "", input_type = "number", buttons = {{{text = "Go", callback = submit, is_enter_default = true}}} }
T.check(board.symbolmode and action().label == "Go", "number starts on symbols")
click("-"); click("2"); click("."); click("1")
T.check(field:getText() == "-2.1", "signed decimal")
field:onCloseKeyboard()
for _, title in ipairs{"Server URL", "Email"} do
    form{ title = title, input = "", buttons = {{{text = "OK", callback = noop, is_enter_default = true}}} }
    click("a"); click("123"); click(title == "Email" and "@" or "/"); click("ABC")
    click("b"); click("123"); click("."); click("ABC"); click("c"); click("Space"); click("Space")
    T.eq(field:getText(), title == "Email" and "a@b.c  " or "a/b.c  ", "addresses keep punctuation and spaces literal")
    field:onCloseKeyboard()
end
for _, name in ipairs{"Joplin token","Readwise token","Nextcloud Notes"} do
    form{title = name, draft_key = "example", input = "", buttons = {{{text = "Save", callback = noop}}}}
    click("⇧"); click("E"); click("e"); click("Space"); click("Space")
    T.check(not dialog.draft_key and not board.shiftmode and #field:getText() == 4, "sensitive field")
    field:onCloseKeyboard()
end
open("password")
click("e"); click("e"); click("Space")
local masked = field.text_widget.text == "***"
field._password_toggle.checked = true
field._password_toggle.callback()
click("a")
T.check(masked and field.text_widget.text == field:getText(), "password reveal")
field._password_toggle.checked = false
field._password_toggle.callback()
field:addChars("aa")
T.check(field.text_widget.text == "******", "mask restored")
local reads = 0
field.clipboard_settings = {}
input.hasClipboardText = function() return true end
input.getClipboardText = function() reads = reads + 1; return "aa" end
field:holdTextBox()
local clipboard = ui:getNthTopWidget()
T.check(reads == 0 and clipboard ~= board and not clipboard.text, "sensitive field skips clipboard preview")
clipboard.buttons[1][2].callback()
T.check(reads == 1 and field.text_widget.text == "********", "explicit Paste into sensitive field")
field:onCloseKeyboard()
-- Physical input, real page key dispatch and the same hidden-field preference
-- used by the external keyboard plugin.
local physical = k.device.hasKeyboard
k.device.hasKeyboard = function() return true end
k.settings.virtual_keyboard_enabled = false
form{ title = "Example", scroll = false, input = "", buttons = {{{text = "Save", callback = submit, is_enter_default = true}}} }
T.check(not board.visible and dialog[1].dimen.h == k.screen:getHeight(), "physical keyboard reserves no screen space")
local KeyEvent = require("device/key")
local function press(name, modifiers)
    ui:sendEvent(Event:new("KeyPress", KeyEvent:new(name, modifiers or {})))
end
ui:sendEvent(Event:new("TextInput", "ab.,  "))
press("Backspace")
T.check(field:getText() == "ab., ", "physical punctuation, spaces and Backspace")
submitted = 0
press("Press"); settle()
T.eq(submitted, 1, "physical Enter runs the same callback")
k.settings.virtual_keyboard_enabled = true
field:onShowKeyboard(); ui:forceRePaint()
ui:sendEvent(Event:new("TextInput", "!"))
T.check(board.visible and field:getText() == "ab., !", "keyboard visible, physical input once")
widgets.TextBoxWidget.vertical_string_list = { "line" }
for _, name in ipairs{"RPgFwd", "RPgBack"} do
    for _, kind in ipairs{"KeyPress", "KeyRepeat", "KeyRelease"} do
        ui:sendEvent(Event:new(kind, KeyEvent:new(name, {})))
    end
end
T.check(field:getText() == "ab., !", "page buttons never type")
field:onCloseKeyboard()
k.device.hasKeyboard, k.settings.virtual_keyboard_enabled = physical, nil
local Box = widgets.TextBoxWidget
function Box:moveCursorLeft() self.charpos = self.charpos - 1 end
function Box:moveCursorRight() self.charpos = self.charpos + 1 end
function Box:moveCursorToCharPos(i) self.charpos = i end
open()
field:addChars("été")
click("123"); click("←"); click("ABC"); click("a")
T.check(field:getText() == "étaé", "accented suffix survives")
click("123"); click("→")
T.eq(field.charpos, 5, "right moves one character")
hold("←"); send(touch(0))
T.eq(field.charpos, 1, "hold left moves to line start")
hold("→"); send(touch(0))
T.eq(field.charpos, 5, "hold right moves to line end")
do
    local calls = {}
    for _, method in ipairs{ "upLine", "downLine", "scrollUp", "scrollDown" } do
        field[method] = function() calls[#calls+1] = method end
    end
    click("↑"); click("↓")
    hold("↑"); send(touch(0))
    hold("↓"); send(touch(0))
    T.eq(table.concat(calls, " "), "upLine downLine scrollUp scrollDown", "symbol arrows call each action once")
end
field:onCloseKeyboard()
k.settings.keyboard_key_compact = true
open()
T.eq(board.height, 460, "compact board measured")
field:onCloseKeyboard()
k.settings.keyboard_key_compact = nil
k.ui.reset()
T.module("document/documentregistry", {})
local Search = T.patch("storyteller-home/StorytellerHomeSearch")
local parent = require("ui/widget/container/inputcontainer"):new{}
local controller = { chooser = {ui = parent}, calls = 0 }
function controller:setQuery(query)
    self.calls, self.query = self.calls + 1, query
end
for _, order in ipairs{"usual", "reversed", "hold timer", "slide out", "notice", "twice"} do
    local row = Search.new(controller, 1100, 120)
    parent[1] = row
    field, board = row.input, row.input.keyboard
    ui:show(parent); Search.showKeyboard(row); ui:forceRePaint()
    send(touch(0, "e")); send(touch(1, "Search"))
    if order == "slide out" then send(touch(1, "m")) end
    if order ~= "usual" then send(touch(1)) end
    if order == "hold timer" then
        local g = timers[0]()
        if g then ui:sendEvent(Event:new("Gesture", detector:adjustGesCoordinate(g))) end
    end
    send(touch(0))
    if order == "usual" then send(touch(1)) end
    if order == "twice" then click("Search") end
    if order == "notice" then
        ui:show(require("ui/widget/container/inputcontainer"):new{ modal = true, toast = true })
    end
    settle()
    if order == "slide out" then
        T.check(board.visible and controller.calls == 0, "sliding off Search cancels the action")
    else
        T.check(not board.visible and controller.calls == 1 and controller.query == "e", "overlapping Search: " .. order)
    end
    Search.dispose(row); ui:close(parent); k.ui.reset()
    controller.calls, controller.query = 0, nil
end
local row = Search.new(controller, 1100, 120)
parent[1] = row
field, board = row.input, row.input.keyboard
ui:show(parent); Search.showKeyboard(row); ui:forceRePaint()
click("e")
k.ui.advance(.25)
T.check(row.pending and controller.calls == 0, "Home keeps the pending query")
click("Search"); settle()
T.check(not board.visible and controller.query == "e" and controller.calls == 1, "Search applies once")
Search.showKeyboard(row); ui:forceRePaint()
click("a"); Search.hideKeyboard(row); settle()
T.check(controller.calls == 2 and controller.query == "ea", "hide applies pending edits")
Search.dispose(row)
-- A terminal provides its own override. Its next-tick callback is inert here.
local terminal = dofile(T.stock() .. "/plugins/terminal.koplugin/terminputtext.lua")
open()
field.min_buffer_size, field.addChars = 1, terminal.addChars
local sent = 0
field.enter_callback = function() sent = sent + 1 end
ui:setDirty(board, "ui", board.dimen); ui:forceRePaint()
click("Enter"); k.ui.tick()
T.eq(sent, 1, "Terminal retains its own Enter handling")
field:onCloseKeyboard()
open()
field.enter_callback = function() sent = sent+1 end
ui:setDirty(board, "ui", board.dimen); ui:forceRePaint()
send(touch(0, "a")); touch(0, "Enter"); send(touch(0)); settle()
T.eq(sent, 1, "a slide onto Enter never submits")
click("Enter"); field:unfocus(); settle()
T.eq(sent, 1, "unfocus cancels the pending action")
field:onCloseKeyboard()
open()
field.enter_callback = function() sent = sent + 1 end
ui:setDirty(board, "ui", board.dimen); ui:forceRePaint()
click("Enter"); field:onCloseWidget(); settle()
T.check(sent == 1 and not board.visible, "field retirement cancels submission and removes the old board")
-- Simulate the stock default independently of the shared press patch.
local nilOrTrue = G_reader_settings.nilOrTrue
function G_reader_settings:nilOrTrue(name)
    if name == "flash_keyboard" then return true end
    return nilOrTrue(self, name)
end
open()
T.check(not key("e").flash_keyboard, "keyboard owns its press behavior")
hold("e")
popup = ui:getNthTopWidget()
T.check(not key("é", popup.layout).flash_keyboard, "popup owns its press behavior")
send(touch(0)); field:onCloseKeyboard()
G_reader_settings.nilOrTrue = nilOrTrue

do
    local function cover()
        local window = require("ui/widget/container/inputcontainer"):new{ modal = true }
        ui:show(window)
        return window
    end
    for _, reason in ipairs{"dialog", "cancel", "refocus", "rotation"} do
        open()
        send(touch(1, "a")); click("e")
        if reason == "dialog" then
            local window = cover()
            send(touch(1)); ui:close(window)
        elseif reason == "cancel" then detector:dropContacts()
        elseif reason == "rotation" then screen:setRotationMode(1); screen:setRotationMode(0)
        else field:unfocus(); field:focus() end
        send(touch(1)); click("n")
        T.eq(field:getText(), "n", "no queued letter after " .. reason)
        field:onCloseKeyboard()
    end
    open()
    local escaped = 0
    function field.parent:handleEvent(event)
        if event.handler == "onGesture" and event.args[1].ges == "tap" then escaped = escaped + 1 end
    end
    field.edit_callback = function() field:onCloseKeyboard() end
    send(touch(1, "a")); click("e"); send(touch(1))
    T.check(escaped == 0 and field:getText() == "a", "no tap reaches the window below a retired keyboard")

    open()
    field:addChars("abcd")
    hold("")
    ui:close(cover())
    k.ui.advance(.2)
    send(touch(0))
    T.eq(field:getText(), "abc", "a brief overlay stops repeat")
    send(touch(0,"a"))
    ui:close(cover())
    send(touch(0,"e")); send(touch(0))
    T.eq(field:getText(), "abc", "a canceled finger cannot start again by moving")
    hold("")
    detector:dropContact(detector:getContact(0))
    k.ui.advance(.2)
    T.eq(field:getText(), "ab", "a vanished contact cannot trigger the next tick")
    field.enter_callback, submitted = submit, 0
    field:onTextInput("\n")
    ui:close(cover()); settle()
    T.eq(submitted, 0, "a brief overlay cancels Enter")
    field:onCloseKeyboard()

    open()
    local function outside()
        local t = touch(1, "q")
        t.y = board.dimen.y + 9
        return t
    end
    local passed = 0
    field.parent.is_always_active = true
    function field.parent:onGesture(g)
        if g.ges == "tap" then passed = passed+1 end
    end
    local above = outside()
    above.y = board.dimen.y - 50
    send(above); send(touch(1))
    T.eq(passed, 1, "an active dialog above the keys receives the tap")
    send(outside()); slots[1].y = slots[1].y + 3; send(touch(1))
    T.eq(field:getText(), "", "a touch starting in the margin cannot type")
    send(outside()); click("e"); send(touch(1))
    send(touch(0,"a")); send(outside()); send(touch(0)); send(touch(1))
    T.eq(field:getText(), "ea", "an outside contact never pairs with a key")
    local near = touch(1, "e")
    near.x = key("e").dimen.x + 1
    send(near); near.x = near.x - 3; send(touch(1))
    T.eq(field:getText(), "eae", "a tap belongs to its starting key across a seam")
    near = touch(1, "e")
    near.x = key("e").dimen.x + 1
    send(near); click("n"); near.x = near.x - 3; send(touch(1))
    T.eq(field:getText(), "eaeen", "an overlapping tap keeps its starting letter across a seam")
    field:onCloseKeyboard()

    open()
    field:unfocus()
    field:onTapTextBox(nil, {pos = {x=10,y=10}})
    click("a")
    T.eq(field:getText(), "a", "tapping the field can restore focus without showing another keyboard")
    field:onCloseKeyboard()

    open()
    hold("e")
    local pop = ui:getNthTopWidget()
    T.check(pop.fern_no_close_flash, "English accents close without a flash")
    local d = key("é", pop.layout).dimen
    local t = touch(1,"e")
    t.x, t.y = d.x + 12, d.y + 12
    send(t); send(touch(1)); send(touch(0))
    T.check(field:getText() == "é" and ui:getNthTopWidget() == board, "a second thumb can choose an accent")
    if ui:getNthTopWidget() == pop then ui:close(pop) end
    field:onCloseKeyboard()
    k.settings.keyboard_layout = "es"
    open()
    key("e"):onHoldSelect()
    pop = ui:getNthTopWidget()
    T.check(pop.parent_key == key("e") and not pop.fern_no_close_flash, "other languages keep stock popup close")
    ui:close(pop); field:onCloseKeyboard()
    k.settings.keyboard_layout = "en"
end

-- Contact order survives reusing the second slot while the first stays down.
open()
send(touch(1, "⇧"))
click("e"); click("a")
T.eq(field:getText(), "", "letters wait behind Shift")
send(touch(1))
T.eq(field:getText(), "Ea", "both queued letters follow Shift")
field:onCloseKeyboard()
open()
send(touch(1, "Space")); click("e"); send(touch(1))
T.eq(field:getText(), " e", "Space precedes the second thumb")
field:onCloseKeyboard()
open()
send(touch(1, "a")); send(touch(0, "e"))
slots[1].y = board.dimen.y - 80
send(touch(1)); send(touch(0))
T.eq(field:getText(), "e", "leaving the board cancels only that finger")
field:onCloseKeyboard()
open()
field.enter_callback = submit
ui:setDirty(board, "ui", board.dimen); ui:forceRePaint()
submitted = 0
send(touch(1, "a")); click("Enter"); settle()
T.check(submitted == 0 and field:getText() == "", "Enter waits for earlier input")
send(touch(1)); settle()
T.check(submitted == 1 and field:getText() == "a", "Enter follows earlier input")
field:onCloseKeyboard()
open()
send(touch(1, "Space"))
send(touch(0, "e")); send(touch(0, "3")); send(touch(0))
T.eq(field:getText(), "", "the overlapping letter waits for Space")
send(touch(1))
T.eq(field:getText(), " e", "the swipe becomes a tap on the original letter")
field:onCloseKeyboard()

-- Fire the actual timer before, between or after the two lifts. Keep
-- stale callbacks to prove they cannot revive a contact after its lift.
do
    local function fire(timer)
        local g = timer()
        if g then ui:sendEvent(Event:new("Gesture", detector:adjustGesCoordinate(g))) end
    end
    local function pair(case, first, together, when)
        open()
        field.enter_callback, submitted = submit, 0
        field:addChars("xy")
        ui:forceRePaint()
        send(touch(0, "e")); send(touch(1, case.key))
        local timer = timers[case.timer]
        local name = case.name.." lift "..first..(together and " together" or "").." timer "..when
        if case.move_first then send(touch(1, "m")) end
        if when == 0 then
            fire(timer)
            if case.both then fire(timers[1-case.timer]) end
        end
        if case.off and not case.move_first then
            -- A slow slide off is distinct from the deliberate word swipe.
            if when ~= 0 then k.ui.advance(detector.ges_swipe_interval / 1e6) end
            send(touch(1, "m"))
        end
        if case.drift and when == 0 then send(touch(0, "3")) end
        T.eq(field:getText(), "xy", name.." before lift")
        -- A canceled second touch leaves no result. An earlier first
        -- lift also frees the remaining key to start its own hold.
        local accent
        if when == 1 and first == 1 and case.timer == 0 and case.off then accent = "é" end
        if when == 1 and first == 0 and case.timer == 1 and case.key == "n" then accent = "ñ" end
        local repeat_delete = when == 1 and first == 0 and case.key == "" and case.timer == 1 and not case.off
        if together then
            send(touch(first), touch(1-first))
        else
            send(touch(first))
            if when == 1 then fire(timer) end
            k.ui.advance(.2)
            local mid = first == 1 and "xy" or repeat_delete and "x" or "xye"
            T.eq(field:getText(), mid, name.." between lifts")
            T.eq(ui:getNthTopWidget().parent_key, accent and key(accent == "é" and "e" or "n"), name.." popup")
            send(touch(1-first))
        end
        if when == 2 then fire(timer) end
        local pop = ui:getNthTopWidget()
        if accent and pop.parent_key then key(accent, pop.layout):onTapSelect()
        elseif pop.parent_key then ui:close(pop) end
        settle()
        local expected = case.text
        if accent then expected = accent == "é" and "xyé" or "xyeñ"
        elseif repeat_delete then expected = "x" end
        T.eq(field:getText(), expected, name.." text")
        T.eq(submitted, case.submit or 0, name.." action")
        field:onCloseKeyboard()
    end
    for _, case in ipairs{
        {name="Enter", key="Enter", timer=0, text="xye", submit=1},
        {name="Enter slid off", key="Enter", timer=0, off=true, text="xye"},
        {name="Enter already outside", key="Enter", timer=0, off=true, move_first=true, text="xye"},
        {name="letter with Backspace", key="", timer=0, text="xy"},
        {name="Backspace", key="", timer=1, text="xy"},
        {name="Backspace slid off", key="", timer=1, off=true, text="xye"},
        {name="Backspace swipe before timer", key="", timer=1, off=true, move_first=true, text="xye"},
        {name="two letters", key="n", timer=0, drift=true, text="xyen"},
        {name="second letter", key="n", timer=1, both=true, text="xyen"},
    } do
        for first = 0, 1 do
            for when = 0, 2 do
                pair(case, first, false, when)
                if when ~= 1 then pair(case, first, true, when) end
            end
        end
    end
    -- Start just inside m and cross onto a guarded face by three pixels.
    for _, target in ipairs{ "", "Enter" } do
        for _, order in ipairs{"alone", "first", "held second"} do
            open()
            field.enter_callback, submitted = submit, 0
            field:addChars("a"); ui:forceRePaint()
            if order == "held second" then send(touch(1, "n")) end
            local m, face = key("m").dimen, key(target).dimen
            local t = touch(0, "m")
            if target == "Enter" then t.x, t.y = m.x + m.w - 2, face.y - 1
            else t.x = face.x - 1 end
            T.eq(Look.hit(board, t), key("m"), "starts on m")
            send(t)
            if order == "first" then send(touch(1, "n")) end
            if order ~= "alone" then send(touch(1)) end
            local move = touch(0, "m")
            if target == "Enter" then move.x, move.y = m.x + m.w - 2, face.y + 2
            else move.x = face.x + 2 end
            T.eq(Look.hit(board, move), key(target), "ends on "..target)
            send(move)
            if order == "held second" then fire(timers[0]) end
            send(touch(0)); settle()
            local expected = order == "alone" and "am" or order == "first" and "amn" or "anm"
            T.eq(field:getText(), expected, "drift onto "..target.." preserves m")
            T.eq(submitted, 0, "drift cannot submit")
            field:onCloseKeyboard()
        end
    end
    for _, label in ipairs{"8", ","} do
        open()
        if label == "," then click("123") end
        send(touch(0, label)); send(touch(1, "1"))
        local t = touch(0, label)
        t.x = t.x + detector.PAN_THRESHOLD + 5
        send(t); send(touch(0))
        T.eq(field:getText(), label, "movement beyond tap distance keeps the starting character")
        send(touch(1))
        T.eq(field:getText(), label.."1", "one insertion per finger")
        field:onCloseKeyboard()
    end
    open()
    send(touch(0, "e")); send(touch(1, "n")); send(touch(1))
    slots[0].x = 1
    send(touch(0))
    T.eq(field:getText(), "en", "the keyboard margin is still inside the keyboard")
    field:onCloseKeyboard()

    -- A swipe may begin on either side of the overlap, or never overlap.
    for _, order in ipairs{"alone", "early", "late", "neighbor"} do
        open()
        field:addChars("one two")
        send(touch(0, ""))
        if order == "alone" or order == "early" then send(touch(0, "m")) end
        if order ~= "alone" then send(touch(1, "e")); send(touch(1)) end
        if order == "late" then send(touch(0, "m")) end
        if order == "neighbor" then touch(0, "m") end
        send(touch(0))
        T.eq(field:getText(), order == "alone" and "one " or "one twoe", "Backspace swipe "..order)
        field:onCloseKeyboard()
    end

    -- If the first tap changes case before the second timer, hold the
    -- current letter or Backspace in that cell. Slide and lift for real.
    for _, case in ipairs{
        { first="⇧", second="e", current="E", choice="É", text="xyzÉ" },
        { first="A", second="E", current="e", choice="é", text="xyzAé" },
        { first="⇧", second="", text="x" },
        { first="A", second="", text="xy" },
    } do
        for slot = 0, 1 do
            open()
            field:addChars("xyz")
            if case.first == "A" then click("⇧") end
            local name = case.first.." before "..case.second.." slot "..slot
            send(touch(1-slot, case.first)); send(touch(slot, case.second))
            send(touch(1-slot))
            fire(timers[slot])
            if case.choice then
                local pop = ui:getNthTopWidget()
                T.eq(pop.parent_key, key(case.current), name.." uses the visible case")
                if pop.parent_key then
                    local target = key(case.choice, pop.layout)
                    local d, t = target.dimen, touch(slot, case.current)
                    t.x, t.y = d.x + math.floor(d.w/2), d.y + math.floor(d.h/2)
                    send(t); k.ui.advance(.08); ui:forceRePaint()
                    T.eq(pop._fern_choice, target, name.." follows the slide")
                end
            else
                send(touch(slot, ""))
                k.ui.advance(.16)
            end
            send(touch(slot)); settle()
            T.eq(field:getText(), case.text, name.." lift")
            T.eq(ui:getNthTopWidget(), board, name.." no remaining popup")
            field:onCloseKeyboard()
        end
    end

    for _, after in ipairs{false, true} do
        open()
        send(touch(1, "a")); send(touch(0, ""))
        if not after then fire(timers[0]) end
        send(touch(2, "n")); send(touch(2))
        if after then fire(timers[0]) end
        send(touch(0)); send(touch(1)); k.ui.advance(.4)
        T.eq(field:getText(), "n", "three contacts still tap in order")
        field:onCloseKeyboard()
    end
end

open()
click("⇧")
field.edit_callback = function() field:onCloseWidget() end
made = 0
click("A")
T.check(not board.visible and made == 0, "no new keys after an edit closes its field")
open()
click("⇧")
field.edit_callback = function() field:onCloseKeyboard() end
click("A")
field.edit_callback = nil
field:onShowKeyboard(); ui:forceRePaint()
T.check(not board.shiftmode, "hiding during an accepted capital spends Shift on reopen")
field:onCloseKeyboard()
open()
field.parent.spec = { keyboard = "note", title = "Edit note" }
field.parent.inputs = { note = { input = field } }
click("⇧")
local replacement
field.edit_callback = function()
    local parent = field.parent
    field:onCloseWidget()
    replacement = Input:new{ parent = parent, text = field:getText(), width = 800, height = 70, scroll = false }
    parent[1], parent.inputs.note.input = replacement, replacement
    ui:nextTick(function() replacement:onShowKeyboard() end)
end
made = 0
click("A")
T.check(not board.visible and made == 0, "Edit note replaces its field without rebuilding the old keys")
settle()
T.check(ui:getNthTopWidget() == replacement.keyboard and not replacement.keyboard.shiftmode, "new field inherits spent Shift")
replacement:onCloseWidget()

-- Showing another field can detach the old keyboard before its window
-- gets the close event. Its edit must not request a new layer behind it.
open()
click("⇧")
local nextField = Input:new{ parent = field.parent, text = "", width = 800, height = 70, scroll = false }
field.edit_callback = function() nextField:onShowKeyboard() end
local oldLayout = board.layout
click("A")
T.check(board.layout == oldLayout and ui:getNthTopWidget() == nextField.keyboard, "no layer change behind a replacement")
nextField:onCloseWidget()
field:onCloseWidget()

do
    local hw, sends = screen.hw_dithering, {}
    screen.wait_for_submission_after, screen.hw_dithering = true, true
    function screen:refreshUIImp(x,y,w,h,dither)
        sends[#sends+1] = { wait = self.wait_for_submission_after, dither = dither, x=x, w=w, y=y, h=h }
        return stockUI(self,x,y,w,h,dither)
    end
    local function update(rect)
        ui:setDirty(nil, "ui", rect)
        ui:forceRePaint()
    end
    local function edit(hint)
        field:addChars("e")
        if hint then ui:setDirty(nil, function() return "ui", field.dimen:copy(), true end) end
        ui:forceRePaint()
    end
    open()
    k.ui.advance(.5); ui:forceRePaint()
    sends = {}
    update(board.dimen)
    T.check(#sends == 1 and sends[1].wait, "the keyboard itself keeps its wait")
    sends = {}
    edit()
    edit(true)
    T.eq(#sends, 1, "the second update waits")
    k.ui.advance(.079); ui:forceRePaint()
    T.eq(#sends, 1, "edits inside 80 ms share a send")
    k.ui.advance(.001); ui:forceRePaint()
    T.check(#sends == 2 and sends[2].dither, "the deferred update keeps its dither hint")
    send(touch(0, "e"))
    k.ui.advance(.6); ui:forceRePaint()
    T.eq(#sends, 2, "no final wait during a touch")
    send(touch(0))
    k.ui.advance(.6); ui:forceRePaint()
    T.check(sends[#sends].wait, "last edit takes the ordinary path")
    sends = {}
    edit()
    edit(true)
    update(field.dimen:copy())
    k.ui.advance(.6); ui:forceRePaint()
    T.check(#sends == 2 and sends[2].wait and sends[2].dither, "a covering update takes the hint and cancels the timer")
    sends = {}
    edit()
    edit(true)
    local saved = field.dimen:copy()
    field.dimen.x = saved.x + 30
    k.ui.advance(.2); ui:forceRePaint()
    T.check(#sends == 2 and sends[2].x == saved.x and sends[2].dither, "the deferred region is a snapshot")
    field.dimen.x = saved.x
    k.ui.advance(.5); ui:forceRePaint()
    T.check(#sends == 2 and sends[2].wait, "moving the field settles the snapshot once")
    sends = {}
    edit()
    edit(true)
    ui:setDirty(nil, "partial", screen:getSize())
    ui:forceRePaint()
    local covered = #k.screen_refreshes
    k.ui.advance(.6); ui:forceRePaint()
    T.check(#k.screen_refreshes == covered and #sends == 1, "a partial refresh covers the field")
    edit()
    edit(true)
    local n = #sends
    for _, event in ipairs{"PageUpdate","PageBack","PageForward"} do
        ui:broadcastEvent(Event:new(event, 2))
        T.eq(#sends, n, "no field wait before " .. event)
    end
    k.ui.advance(.2); ui:forceRePaint(); k.ui.advance(.4)
    for _, transition in ipairs{"symbols", "rotation", "language", "retire"} do
        sends = {}
        edit()
        edit(true)
        if transition == "symbols" then click("123")
        elseif transition == "rotation" then screen:setRotationMode(1); screen:setRotationMode(0)
        elseif transition == "language" then board:setKeyboardLayout("es")
        else field:onCloseWidget() end
        T.check(sends[2] and sends[2].wait and sends[2].dither, "ordinary field update before " .. transition)
        if transition == "language" then board:setKeyboardLayout("en") end
        ui:forceRePaint(); k.ui.advance(.6); ui:forceRePaint()
    end
    open()
    k.ui.advance(.5); ui:forceRePaint()
    sends = {}
    edit()
    edit(true)
    k.ui.advance(.7); ui:forceRePaint()
    k.ui.advance(.7); ui:forceRePaint()
    T.check(#sends == 3 and not sends[2].wait and sends[3].wait, "a delayed repaint cannot send after the final wait")
    sends = {}
    edit()
    edit(true)
    local original = field.dimen
    field.dimen = original:copy()
    field.dimen.y = original.y + original.h + 10
    update(field.dimen)
    T.check(#sends == 3 and sends[2].wait and sends[2].dither, "moving the field settles the old rectangle")
    k.ui.advance(.6); ui:forceRePaint()
    field.dimen = original
    sends = {}
    edit()
    field:onCloseKeyboard()
    ui:forceRePaint()
    T.check(sends[2] and sends[2].wait and sends[2].w == field.dimen.w, "hide also settles an unconfirmed send")
    open("password")
    settle()
    edit()
    edit(true)
    sends = {}
    field._password_toggle.checked = true
    field._password_toggle.callback()
    k.ui.advance(.1) -- the pending timer falls due before the next paint
    ui:forceRePaint()
    settle()
    T.check(#sends == 1 and sends[1].wait and sends[1].dither, "Show password settles pending edits normally")
    field:onCloseKeyboard()
    open()
    settle()
    local notice = require("ui/widget/container/inputcontainer"):new{ modal = true, toast = true }
    ui:show(notice)
    ui:forceRePaint()
    sends = {}
    edit()
    T.check(#sends == 1 and sends[1].wait, "a window above the keyboard keeps the wait")
    ui:close(notice)
    settle()
    sends = {}
    field:addChars("e")
    ui:setDirty(nil, function() return "flashui", field.dimen:copy() end)
    ui:forceRePaint()
    settle()
    T.check(#sends == 0 and k.screen_refreshes[#k.screen_refreshes].mode == "FlashUI",
        "a flash merged with the edit keeps its mode and has no delayed send")
    field:onCloseKeyboard()
    -- Stand in for the text widget's own rendered lines, caret included.
    local init, free, paint = Box.init, Box.free, Box.paintTo
    local BB = require("ffi/blitbuffer")
    local rows
    function Box:init()
        init(self)
        if not self.editable or self.for_measurement_only then return end
        self.line_height_px = 64
        self.dimen = self:getSize()
        self._bb = BB.new(self.width, self.dimen.h, BB.TYPE_BB8)
        self._bb:fill(BB.COLOR_WHITE)
        for i, x in ipairs(rows) do self._bb:paintRect(x, (i-1)*64, 2, 64, BB.COLOR_BLACK) end
        -- As in TextBoxWidget:moveCursorToCharPos, the caret also queues a
        -- smaller rectangle before InputText asks for the enclosing field.
        ui:setDirty(self.dialog, function()
            return "ui", require("ui/geometry"):new{ x = self.dimen.x+rows[2], y = self.dimen.y+64, w = 2, h = 64 }
        end)
    end
    function Box:paintTo(bb, x, y)
        if self._bb then self.dimen.x, self.dimen.y = x, y end
        return paint(self, bb, x, y)
    end
    function Box:free(...)
        if self._bb then self._bb:free(); self._bb = nil end
        return free(self, ...)
    end
    for _, scroll in ipairs{false, true} do
        rows = { 1,2,3,4,5,6,7,8,9 }
        open(nil, 592, scroll)
        k.ui.advance(.5); ui:forceRePaint()
        sends = {}
        rows[2] = 12
        click("a")
        T.check(#sends == 1 and not sends[1].wait and sends[1].h == 64, "only the changed line goes out immediately")
        rows[2], rows[3] = 11, 50
        click("e")
        rows[4] = 10
        click("n")
        k.ui.advance(.04); ui:forceRePaint()
        T.check(#sends == 2 and not sends[2].wait and sends[2].h == 192, "wrap and another edit share all changed lines")
        k.ui.advance(.3)
        T.check(#sends == 3 and sends[3].wait and sends[3].h == 192, "one ordinary update covers the burst")
        rows = {2,3,4,5,6,7,8,9,10}
        click("a")
        T.check(#sends == 4 and sends[4].h >= 576, "scroll includes every changed line")
        k.ui.advance(.4)
        sends = {}
        rows[2] = 20
        field:addChars("e")
        rows[3] = 23
        field:addChars("a")
        ui:forceRePaint()
        T.check(#sends == 1 and not sends[1].wait and sends[1].h == 128, "two edits before paint share one bounded send")
        settle()
        sends = {}
        field.edit_callback = function() ui:forceRePaint() end
        rows[7] = 32
        field:addChars("a")
        settle()
        T.check(#sends == 2 and sends[1].h == field.dimen.h and sends[2].wait and sends[2].h == field.dimen.h,
            "an edit callback painting before comparison must send and settle the entire field")
        field:onCloseWidget()
    end
    -- A wrapper can intercept each deferred request. The caret, scroll widget
    -- and field must still merge in stock UIManager, even without a self upvalue.
    rows = { 1, 2, 3 }
    form{ title = "Example", input = "", text_height = 192, save_callback = noop }
    settle()
    local dirty = ui.setDirty
    function ui:setDirty(widget, mode, ...)
        if type(mode) == "function" then
            local callback = mode
            mode = function(...) return callback(...) end
        end
        return dirty(self, widget, mode, ...)
    end
    sends = {}
    -- As in Edit note, queue the new form bounds before the deferred
    -- callbacks run. Stock also refreshes the form as Save becomes active.
    local edited = field.edit_callback
    field.edit_callback = function(...)
        ui:setDirty(dialog, "ui", dialog.dialog_frame.dimen:copy())
        return edited(...)
    end
    rows[1] = 10
    click("a")
    field.edit_callback = edited
    T.check(#sends == 1 and sends[1].wait and sends[1].h > field.dimen.h, "enabling Save updates the form normally")
    sends = {}
    rows[2] = 20
    click("e")
    local y = field.text_widget.text_widget.dimen.y + 64
    T.check(#sends == 1 and not sends[1].wait and sends[1].h == 64 and sends[1].y == y,
        "the merged field skips the wait and excludes the previous form update")
    rows[3] = 30
    click("n")
    k.ui.advance(.08); ui:forceRePaint()
    T.check(#sends == 2 and not sends[2].wait and sends[2].h == 128 and sends[2].y == y,
        "the second send covers both the caret on line two and the edit on line three")
    settle()
    T.check(#sends == 3 and sends[3].wait and sends[3].h == 128, "the final update covers both lines")
    ui.setDirty = dirty
    dialog:onCloseKeyboard()
    Box.init, Box.free, Box.paintTo = init, free, paint
    screen.refreshUIImp, screen.wait_for_submission_after, screen.hw_dithering = stockUI, nil, hw
end
form{ title = "Example", input = "", buttons = {{{text = "Save", callback = submit, is_enter_default = true}}} }
submitted = 0
field:onTextInput("\n"); settle()
T.check(submitted == 1 and field:getText() == "", "a text input Enter invokes its action")
local composed = false
field.addChars = function(_, text) composed = text == "\n" end
field:onTextInput("\n"); settle()
T.check(composed and submitted == 1, "a composing input helper can consume Enter")
field.addChars = nil
field:onCloseKeyboard()
k.ui.reset()
-- Open the bundled OPDS form without a service or writable catalog.
for _, dependency in ipairs{ "opdsparser", "opdspse", "ui/trapper", "socket.http", "socket",
    "socketutil", "socket.url", "ltn12", "ui/widget/spinwidget" } do T.module(dependency, {}) end
T.module("cache", { new = noop })
local OPDS = dofile(T.stock() .. "/plugins/opds.koplugin/opdsbrowser.lua")
OPDS.addEditCatalog({ editCatalogFromInput = submit })
ui:forceRePaint()
dialog = ui:getNthTopWidget().inputbox.parent
T.eq(#dialog.input_fields, 4, "OPDS catalog fields")
for _, f in ipairs(dialog.input_fields) do
    dialog:onSwitchFocus(f); ui:forceRePaint()
    field, board = f, f.keyboard
    T.check(action().label == "" and not action().enabled, "OPDS button-only field " .. f.idx)
    action():onTapSelect(); settle()
    T.check(f:getText() == "" and submitted == 1, "the empty slot does nothing")
    -- The stock dialog normally supplies a no-op default handler. A form
    -- without that handler still has no action and no multiline fields.
    f.enter_callback = nil
    ui:setDirty(board, "ui", board.dimen); ui:forceRePaint()
    T.check(action().label == "" and not action().enabled, "no implicit newline without an Enter handler")
    f:onTextInput("\n"); settle()
    T.check(f:getText() == "" and submitted == 1, "a button-only field ignores Enter")
end
dialog:onCloseKeyboard()

-- Inert counterparts of the single and multi-field callers. Callers that
-- share a dialog, field kind and default share a case. A blank label means
-- the form has buttons but none is an Enter default.
local function checkAction(place, expected)
    submitted = 0
    local before = field:getText()
    local function face()
        T.check(action().label == expected and action().enabled == (expected ~= ""), place .. " action")
    end
    face()
    if board.symbolmode then click("ABC") end
    click("123"); face(); click("#+="); face(); click("ABC"); face()
    action():onTapSelect(); settle()
    T.check(submitted == ((expected == "" or expected == "⮠") and 0 or 1)
        and field:getText() == before .. (expected == "⮠" and "\n" or ""), place .. " result")
end
local function sample(kind)
    return { text = "", input_type = kind == "number" and "number" or "text",
        text_type = kind == "password" and "password" or nil, allow_newline = kind == "lines" }
end
for _, row in ipairs{
    { "Menu, bookmarks, History, OPDS and vocabulary search", "Search" },
    { "Annotation browser, Chapters and generic pager", "" },
    { "Edit note, highlights, review, Sleep screen message, Instructions and styles", "Save", "lines" },
    { "Dictionary and lookup result", "Search dictionary" }, { "Wikipedia and lookup result", "Search Wikipedia" },
    { "Dictionary retry", "Fuzzy search" }, { "Preset retry", "Search with preset" },
    { "Wikipedia languages, chapter, hyphenation, shortcut, AI address", "Save" },
    { "Chapter, preset, local and remote folder", "Create" }, { "Rename preset", "Rename" },
    { "Page and percent, numeric list, sort, vocabulary and statistics pagers", "Go to page", "number" },
    { "File search", "Home folder" }, { "Current folder fallback", "Current folder" },
    { "Book folder fallback", "Book folder" },
    { "Rename, collection name, types and search, title, series, language, renamed action", "" },
    { "Series index", "", "number" }, { "Authors, keywords, description", "", "lines" },
    { "Document password, retry and Calibre password", "", "password" },
    { "Network password", "Connect", "password" }, { "Manual network", "Connect" },
    { "Proxy, advanced string, Storyteller fallback, Progress sync server and calendar month", "OK" },
    { "API key and feed password", "Save", "password" }, { "Palette", "Set" },
    { "Text viewer and editor", "Find next" }, { "Line", "Go to line", "number" },
    { "Number picker, date, time and advanced number", "OK", "number" },
    { "Keyboard appearance", "Apply" }, { "Cloud storage and OPDS download", "Set filename" },
    { "Audiobookshelf address, FIFO, command, subcatalog, sync types, tags and shell", "Save" },
    { "OPDS page", "Stream", "number" }, { "Calibre query, profiles and filters", "" },
    { "Article count and HTTP inspector port", "", "number" }, { "Wallabag timeout", "Set timeout", "number" },
    { "Feed address, age, selectors and user", "Save" }, { "Feed limit and SSH port", "Save", "number" },
    { "Feed file, editor, Folder defaults and Reading timer", "Save", "lines" },
    { "Token, XMNote, editor filename, location and cover suffix", "" },
    { "Vocabulary title", "Add" }, { "Change vocabulary title", "Change title" },
    { "Calendar day", "Go" }, { "Statistics query", "Find" },
} do
    local place, label = row[1], row[2]
    local spec = sample(row[3])
    spec.title, spec.input = "Example", ""
    spec.buttons = {{{ text = label == "" and "Save" or label, callback = submit, is_enter_default = label ~= "" }}}
    form(spec)
    checkAction(place, spec.allow_newline and "⮠" or label)
    field:onCloseKeyboard()
end
for _, row in ipairs{
    { "Reading footer", "", "text", "number" }, { "Clipboard snippet", "", "lines", "text" },
    { "Advanced pairs", "OK", "text", "number" },
    { "FTP and WebDAV in both versions", "", "text", "text", "text", "password", "text" },
    { "Dropbox in both versions", "", "text", "password", "password", "text" },
    { "Audiobookshelf", "Log in", "text", "password" }, { "Calibre and Joplin", "", "text", "number" },
    { "Progress sync", "", "text", "password" },
    { "Wallabag", "", "text", "text", "password", "text", "password" },
    { "Export filenames and terminal alias", "", "text", "text" },
    { "Nextcloud Notes", "", "text", "text", "text", "text" },
    { "Coordinates", "Save", "number", "number" },
    { "Perception expander", "", "number", "number", "number", "number" },
} do
    local place, label, fields = row[1], row[2], {}
    for i = 3, #row do fields[#fields+1] = sample(row[i]) end
    k.ui.reset()
    dialog = require("ui/widget/multiinputdialog"):new{ title = place, fields = fields,
        buttons = {{{text = label == "" and "Save" or label, callback = submit, is_enter_default = label ~= ""}}} }
    ui:show(dialog); dialog:onShowKeyboard(); ui:forceRePaint()
    for i, f in ipairs(dialog.input_fields) do
        dialog:onSwitchFocus(f); ui:forceRePaint()
        field, board = f, f.keyboard
        checkAction(place .. " field " .. i, fields[i].allow_newline and "⮠" or label)
    end
    dialog:onCloseKeyboard()
end

-- The recorder opens without showing a keyboard. Its Save button never
-- becomes an implicit request to start typing.
k.ui.reset()
dialog = require("ui/widget/inputdialog"):new{ title = "Multiswipe recorder",
    buttons = {{{ text = "Save", is_enter_default = true, callback = submit }}} }
ui:show(dialog); ui:forceRePaint()
dialog:setInputText("Gesture")
T.check(not dialog:isKeyboardVisible(), "a gesture fills the field without opening a keyboard")
ui:close(dialog)
local forward = assert(loadstring("local submit = ...; return function() submit() end", "@fixtures/readersearch.lua"))
form{ title = "Example", input = "", buttons = {{{text = "→", is_enter_default = true, callback = forward(submit)}}} }
checkAction("Stock full text", "Find next")
field:onCloseKeyboard()

-- Direct handlers have no stock button table. Give inert closures the
-- same source names and captured options used to resolve their labels.
for _, row in ipairs{
    { "FernMenuSearch", "Open" }, { "FernFindInBook", "Search" }, { "FernMarks", "Search" },
    { "FernNavigation", "Search", "chapters" }, { "FernNavigation", "Set", "label" },
    { "FernNavigation", "Add", "text" }, { "2-fern-collections", "Save" },
    { "2-fern-collections", "Search" }, { "FernBluetoothPopup", "Save" }, { "FernWifiPopup", "Connect" },
    { "FernStorytellerAccount", "OK" }, { "FernStorytellerAccount", "Set", "number" },
    { "naturallightwidget", "Set", "number" }, { "unknown", "Enter" },
} do
    open()
    local name, label, kind = unpack(row)
    field.parent.spec = { keyboard = kind }
    if kind == "chapters" then field.parent.inputs = { chapters = { input = field } } end
    if kind == "number" then field.input_type = "number" end
    local handler = assert(loadstring([[
        local submit, o, enter = ...
        return function() if o and enter then return enter() end return submit() end
    ]], "@fixtures/" .. name .. ".lua"))
    field.enter_callback = handler(submit, { ok = "Add" }, label == "Search" and submit or nil)
    local button = { label = label, run = field.enter_callback }
    if kind == "label" then field.parent.spec.footer = {{button}}
    elseif name == "FernStorytellerAccount" then field.parent.spec.actions = {{}, button} end
    ui:setDirty(board, "ui", board.dimen); ui:forceRePaint()
    checkAction(name, label)
    if kind == "label" or name == "FernStorytellerAccount" then
        button.label = "Changed"
        ui:setDirty(board, "ui", board.dimen); ui:forceRePaint()
        T.eq(action().label, "Changed", "follow the visible button")
    end
    field:onCloseKeyboard()
end
-- Catch a file or handler moving out from under the source-name mapping.
for _, path in ipairs{
    "FernMenuSearch", "FernFindInBook", "FernNavigation", "2-fern-collections", "FernBluetoothPopup",
    "FernWifiPopup", "FernStorytellerAccount", "storyteller-home/StorytellerHomeSearch", "FernMarks",
    "ui/widget/naturallightwidget", "ui/widget/inputdialog", "apps/reader/modules/readersearch",
} do
    local stock = path:match("^ui/") or path:match("^apps/")
    local file = assert(io.open((stock and T.stock() .. "/frontend/" or T.repo .. "/patches/") .. path .. ".lua"))
    local source = file:read("*a")
    file:close()
    local pattern = path == "FernMarks" and "enter%s*=%s*find" or path:match("readersearch$") and "is_enter_default%s*=%s*true" or "enter_callback%s*="
    T.check(source:find(pattern), path .. " still supplies its handler")
end

-- Use stock's text layout, caret painting and refreshes with the
-- rectangular glyphs above. One panel gets every submission. Another
-- drops unacknowledged edits.
do
    local ffi = require("ffi")
    local RealBox
    function widgets.Font:getAdjustedFace(face, bold)
        face.ftsize = { getHeightAndAscender = function() return face.size, math.floor(face.size * .8) end }
        return face, bold
    end
    function Box:new(spec)
        spec.use_xtext = false
        return RealBox:new(spec)
    end
    -- Match the text buffer format so stock can copy rows directly.
    local BB, original = require("ffi/blitbuffer"), screen.bb
    local frame, panel, confirmed = BB.new(screen:getWidth(), screen:getHeight(), BB.TYPE_BB8)
    screen.bb = frame
    local methods, waits = {}, 0
    for _, mode in ipairs{ "UI", "Partial", "FlashUI", "Full", "FlashPartial" } do
        local name = "refresh" .. mode .. "Imp"
        methods[name] = screen[name]
        screen[name] = function(self, x, y, w, h, ...)
            if panel then
                if self.wait_for_submission_after then waits = waits + 1 end
                panel:blitFrom(frame, x, y, x, y, w, h)
                if self.wait_for_submission_after then
                    confirmed:blitFrom(frame, x, y, x, y, w, h)
                end
            end
            return methods[name](self, x, y, w, h, ...)
        end
    end
    screen.wait_for_submission_after = true
    local function matches(bb)
        return ffi.C.memcmp(bb.data, frame.data, frame.h * frame.stride) == 0
    end
    local function check(why)
        ui:forceRePaint()
        k.ui.advance(.09); ui:forceRePaint()
        T.check(matches(panel), why .. " reaches the panel")
        settle()
        T.check(matches(panel) and matches(confirmed), why .. " survives cleanup")
    end
    local function exercise(scroll, deferred, seed)
        math.randomseed(seed)
        k.settings.ui_cursor_use_refresh_funcs = deferred
        RealBox = dofile("frontend/ui/widget/textboxwidget.lua")
        open(nil, 180, scroll)
        field.padding, field.margin, field.bordersize = deferred and 0 or 8, 0, 0
        field:setText("abcdef\nxyz")
        field:moveCursorToCharPos(#field.charlist + 1)
        settle()
        panel, confirmed = frame:copy(), frame:copy()
        local function slide(dx, dy)
            local t = touch(0, "Space")
            t.x, t.y = t.x + dx, t.y + dy
            send(t)
            ui:forceRePaint()
        end
        hold("Space")
        local count, before = #k.screen_refreshes, waits
        slide(-18, -12)
        T.eq(field.charpos, 11, "thumb drift stays still")
        for step = 1, 13 do
            slide(-32 * (step % 2), 0)
            T.eq(field.charpos, 11 - step % 2, "one letter every 80 ms, including the return")
            k.ui.advance(.07) -- touch advances another 10 ms
        end
        T.eq(#k.screen_refreshes - count, 13, "13 cursor updates in 960 ms")
        T.eq(waits, before, "no submission wait during the slide")
        for i = count + 1, #k.screen_refreshes do
            local r = k.screen_refreshes[i]
            T.check(r.mode == "UI" and r.w < 100 and r.h < 90, "only the old and new cursor")
        end
        slide(-32, -48)
        T.eq(field.charpos, 3, "up one line")
        slide(-32, 0)
        T.eq(field.charpos, 3, "rapid motion waits for the next update")
        send(touch(0))
        T.eq(field.charpos, 10, "lift finishes the pending line move")
        T.eq(field:getText(), "abcdef\nxyz", "no space or neighboring key on lift")
        check("held spacebar")
        hold("Space")
        slide(-256, -118)
        send(touch(0))
        T.eq(field:getText(), "abcdef\nxyz", "crossing another key never types it")
        field:moveCursorToCharPos(11)
        check("return after slide")
        field:addChars("a")
        field:onKeyPress(KeyEvent:new("Up", {}))
        T.eq(field.text_widget:getCharPos(), 5, "the physical Up key moves to the first line")
        check("edit then Up before paint")
        field:downLine()
        check("Down")
        click("e"); click("e")
        k.ui.advance(.08)
        field:upLine()
        check("Up between the timer and paint")
        local function tapLine(line)
            local box = scroll and field.text_widget.text_widget or field.text_widget
            field:onTapTextBox(nil, { pos = { x = box.dimen.x + 10, y = box.dimen.y + line * box.line_height_px + 5 } })
        end
        field:downLine()
        check("move back")
        click("e"); click("n")
        k.ui.advance(.08)
        tapLine(0)
        T.eq(field.charpos, 1, "the tap moves the caret to the first line")
        check("tap after the timer")
        field:setText("abc\nd")
        field:moveCursorToCharPos(#field.charlist + 1)
        check("two lines")
        hold("")
        k.ui.advance(.16); send(touch(0))
        k.ui.advance(.16) -- idle timer before the repeated deletion is painted
        field:addChars("e")
        T.eq(field:getText(), "abce", "the repeat removed the line break")
        check("repeat before cleanup")
        field:setText("abcdef\ntext\nfirst\nsecond\nlast")
        field:moveCursorToCharPos(1)
        check("long text")
        click("123")
        field:addChars("a"); click("↓")
        check("on-screen arrow and edit")
        field:moveCursorToCharPos(1)
        check("return to start")
        for batch = 1, 40 do
            for i = 1, 5 do
                local op = math.random(12)
                if op == 3 then click(board.layout[2][math.random(1, 10)].label)
                elseif op <= 3 then field:addChars(op == 1 and "\n" or "e")
                elseif op == 4 then field:delChar()
                elseif op == 5 then field:upLine()
                elseif op == 6 then field:downLine()
                elseif op == 7 then tapLine(math.random(0, 1))
                elseif op == 8 then click(math.random(2) == 1 and "↑" or "↓")
                elseif op == 9 then hold(""); k.ui.advance(.16); send(touch(0))
                elseif op == 10 and scroll then field:scrollUp()
                elseif op == 11 and scroll then field:scrollDown()
                else ui:forceRePaint() end
                k.ui.advance(math.random(0, 100) / 1000)
            end
            check(("seed %d batch %d"):format(seed, batch))
        end
        panel:free(); confirmed:free()
        panel, confirmed = nil, nil
        field:setText("abcd")
        field:moveCursorToCharPos(5)
        settle()
        hold("Space")
        slide(-32, 0); slide(-64, 0); slide(-96, 0)
        k.ui.advance(.06)
        T.eq(field.charpos, 2, "timer follows the newest point")
        slide(0, 0)
        field:onCloseWidget()
        send(touch(0)); settle()
        T.eq(field.charpos, 2, "a pending slide cannot move a closed field")
    end
    exercise(false, true, 539)
    exercise(true, true, 5731)
    exercise(false, false, 10539)
    exercise(true, false, 15731)
    for name, method in pairs(methods) do screen[name] = method end
    screen.wait_for_submission_after, screen.bb = nil, original
    frame:free()
end
for _, pair in ipairs{
    { page = "123", key = "a", layer = 4 },
    { page = "123", key = "n", layer = 4 },
    { page = "123", key = "m", layer = 4 },
    { page = "ABC", key = "#", layer = 2, symbols = true },
    { page = "#+=", key = "#", layer = 3, symbols = true },
    { page = "123", key = "€", layer = 4, symbols = true, more = true },
    { page = "⇧", key = "e" },
} do
    for modifier = 0, 1 do
        for first_lift = 0, 1 do
            open()
            if pair.symbols then
                key("123"):onTapSelect()
                if pair.more then key("#+="):onTapSelect() end
                ui:forceRePaint()
            end
            local moves = 0
            board.upLine = function() moves = moves + 1 end
            board.downLine = board.upLine
            local labels = { [modifier] = pair.page, [1-modifier] = pair.key }
            send(touch(0, labels[0]))
            send(touch(1, labels[1]))
            send(touch(first_lift))
            send(touch(1-first_lift))
            local why = ("%s with %s, modifier down %d, first lift %d"):format(
                pair.page, pair.key, modifier, first_lift)
            local expected = pair.page == "⇧" and modifier == 0 and "E" or pair.key
            T.eq(field:getText(), expected, why .. " inserts one character")
            if pair.layer then T.eq(board.keyboard_layer, pair.layer, why .. " selects the requested page") end
            T.eq(moves, 0, why .. " leaves the arrow actions alone")
            field:onCloseKeyboard()
        end
    end
end
-- Exercise the pinned Kobo framebuffer with in-memory ioctls. Its alignment,
-- rotation, waveform selection and waits all run as on the reader.
do
    local ffi, BB = require("ffi"), require("ffi/blitbuffer")
    local calls, submitted, completed = {}, {}, {}
    local C = setmetatable({}, { __index = function(_, name) return ffi.C[name] end })
    function C.ioctl(_, command, data)
        if command == C.HWTCON_SEND_UPDATE then
            local d = data.update_region
            calls[#calls+1] = { x=d.left, y=d.top, w=d.width, h=d.height,
                wave=data.waveform_mode, full=data.update_mode, id=data.update_marker }
        elseif command == C.HWTCON_WAIT_FOR_UPDATE_COMPLETE then
            T.check(not completed[data[0]], "only one wait per marker")
            completed[data[0]] = #calls
        elseif command == C.HWTCON_WAIT_FOR_UPDATE_SUBMISSION then
            submitted[data[0]] = true
        else error("unexpected framebuffer request") end
        return 0
    end
    package.loaded["ffi/framebuffer_linux"] = require("ffi/framebuffer"):extend{ init = noop }
    local file = assert(io.open(T.stock() .. "/ffi/framebuffer_mxcfb.lua"))
    local source, n = file:read("*a"):gsub("local C = ffi%.C\n", "local C = ...\n", 1)
    file:close()
    T.eq(n, 1, "substitute the ioctl recorder")
    local class = assert(loadstring(source, "@ffi/framebuffer_mxcfb.lua"))(C)
    local fb = setmetatable({ device=k.device, fd=3, fb_bpp=32, debug=noop,
        getMxcWaitForBypass=function() return false end, noCFAPostProcess=function() return false end },
        { __index = class })
    class.init(fb)
    for _, from in ipairs{class, fb} do
        for name, value in pairs(from) do if name ~= "init" then screen[name] = value end end
    end
    screen.mech_poweron = noop
    local original = screen.bb
    screen.bb = BB.new(screen:getWidth(), screen:getHeight(), BB.TYPE_BB8)
    local function checkBoard(first, why, closing)
        local d, bb = board.dimen, screen.bb
        local x,y,w,h = bb:getPhysicalRect(bb:getBoundedRect(d.x,d.y,d.w,d.h,screen.alignment_constraint))
        local count = 0
        for i = first+1, #calls do
            local r = calls[i]
            if r.x < x+w and r.y < y+h and x < r.x+r.w and y < r.y+r.h then
                count = count + 1
                T.check(r.x == x and r.y == y and r.w == w and r.h == h, why .. " covers the board once")
                if closing then
                    local wave = closing == "quiet" and 3
                        or (screen.night_mode and screen.waveform_night or screen.waveform_partial)
                    T.check(r.full == (closing == "quiet" and 0 or 1) and r.wave == wave and completed[r.id],
                        why .. " completes the regional clear")
                else
                    T.check(r.wave == 3 and r.full == 0 and submitted[r.id] and not completed[r.id],
                        why .. " sends GL16 and only waits for submission")
                end
            end
        end
        T.eq(count, 1, why .. " has no separate key update")
    end
    for _, rotation in ipairs{0,1} do
        screen:setRotationMode(rotation)
        for _, night in ipairs{false,true} do
            screen.night_mode = night
            screen:refreshUI(0, 0, screen:getWidth(), screen:getHeight())
            local first = #calls
            open()
            T.eq(completed[calls[first].id], first, "opening waits for an overlapping update")
            local clean, area = screen.bb:copy(), board.dimen:copy()
            checkBoard(first, "opening")
            local space, confirm = key("Space").dimen, action().dimen
            T.check(area.y + area.h == screen:getHeight() and board.layout[1][1].dimen.y == area.y + 10
                and area:contains(space) and area:contains(confirm) and space.w == board._fern_grid.unit * 6,
                "the top margin, wide spacebar and action all lie in the updated area")
            local once
            for i, label in ipairs{"⇧", "⬆", "⇪"} do
                first = #calls
                click(label)
                checkBoard(first, "Shift tap " .. i)
                T.check((not not board.shiftmode) == (i ~= 3) and (not not board.release_shift) == (i == 1),
                    "Shift, Caps, then lowercase")
                local d = board.layout[4][1].dimen
                if i == 1 then
                    T.check(paintedPixels(clean, d) > 0, "Shift changes the arrow")
                    once = screen.bb:copy()
                elseif i == 2 then
                    T.check(paintedPixels(once, d) > 0, "Caps differs from Shift")
                    once:free()
                else
                    T.eq(paintedPixels(clean, d), 0, "the original arrow returns")
                end
            end
            for i = 1, 20 do
                first = #calls
                ui:setDirty(nil, "ui", key(i % 2 == 1 and "n" or "↑").dimen:copy())
                click("⌥")
                checkBoard(first, "page " .. i)
                T.check(completed[calls[first].id] == first, "finish the previous board before replacing it")
                if i % 2 == 0 then
                    local x,y,w,h = clean:getPhysicalRect(area.x,area.y,area.w,area.h)
                    local same = true
                    for row = y,y+h-1 do
                        if ffi.C.memcmp(clean:getPixelP(x,row), screen.bb:getPixelP(x,row), w) ~= 0 then
                            same = false
                            break
                        end
                    end
                    T.check(same, "no arrow pixels on the letters page")
                else
                    T.check(key("↑") and key("↓"), "arrows page")
                end
            end
            clean:free()
            first = #calls
            click("n")
            T.check(field:getText() == "n" and #calls == first+1 and not completed[calls[first].id]
                and not submitted[calls[#calls].id], "the field goes out while the board is still updating")
            local previous = #calls
            hold("e")
            local popup = ui:getNthTopWidget()
            local opening = calls[#calls]
            T.check(#calls == previous+1 and opening.wave == 3 and opening.full == 0,
                "the popup opens with one GL16 update")
            local accent = key("é", popup.layout).dimen
            slots[0].x, slots[0].y = accent.x+12, accent.y+12
            if rotation == 1 then slots[0].x, slots[0].y = slots[0].y, screen:getWidth()-slots[0].x end
            send(touch(0))
            ui:forceRePaint()
            T.eq(field:getText(), "né", "hold and slide inserts the alternate once")
            local popupErase = calls[#calls].id
            T.check(completed[opening.id] and completed[popupErase] and calls[#calls].wave == 3,
                "the popup finishes before erasure and erasure finishes before typing")
            click("m")
            click("n")
            first = #calls
            click("⌥")
            checkBoard(first, "change with typing pending")
            T.check(field:getText() == "némn" and completed[popupErase],
                "the new board retires the popup and preserves pending text")
            first = #calls
            settle()
            T.eq(#calls, first, "no late key or field refresh")
            click("ABC")
            hold("Space")
            local slide = touch(0, "Space")
            if rotation == 1 then slide.y = slide.y + 32 else slide.x = slide.x - 32 end
            send(slide)
            send(touch(0))
            first = #calls
            click("123")
            checkBoard(first, "change immediately after moving the cursor")
            first = #calls
            settle()
            T.check(field.charpos == 4 and field:getText() == "némn" and #calls == first,
                "the page change keeps the cursor and leaves no pending edit")
            local parent, paint = field.parent, field.parent.paintTo
            function parent:paintTo(bb, ...)
                paint(self, bb, ...)
                bb:paintRect(area.x, area.y, area.w, area.h, BB.COLOR_BLACK)
            end
            click("Hide")
            ui:forceRePaint()
            checkBoard(first, "closing", "default")
            T.check(not board.visible and field:getText() == "némn", "hide keeps the text")
            T.check(screen.bb:getPixel(0,area.y) == BB.COLOR_BLACK
                and screen.bb:getPixel(area.w-1,area.y+area.h-1) == BB.COLOR_BLACK,
                "the underlying window repaints both edges")
            parent.paintTo = paint
            first = #calls
            field:onShowKeyboard()
            ui:forceRePaint()
            checkBoard(first, "opening does not flash")
            first = #calls
            click("ABC")
            checkBoard(first, "a page change does not flash")
            for _, quiet in ipairs{false, true} do
                k.settings.avoid_flashing_ui = quiet
                hold("e")
                local pop = ui:getNthTopWidget()
                local bx, by, bw, bh = screen.bb:getPhysicalRect(screen.bb:getBoundedRect(
                    pop.box.x, pop.box.y, pop.box.w, pop.box.h, screen.alignment_constraint))
                local shown = calls[#calls]
                T.check(shown.wave == 3 and shown.full == 0, "holding a letter does not flash")
                first = #calls
                send(touch(1, "m")); send(touch(1)); send(touch(0))
                ui:forceRePaint()
                local closed = calls[#calls]
                T.check(ui:getNthTopWidget() == board and field:getText() == "némn", "tap beside dismisses without typing")
                T.check(#calls == first+1 and closed.x == bx and closed.y == by and closed.w == bw and closed.h == bh
                    and closed.wave == 3 and closed.full == 0
                    and completed[closed.id], "only the fitted popup is cleared on dismissal")
                first = #calls
                click("Hide")
                checkBoard(first, "hide after a popup", quiet and "quiet" or "default")
                field:onShowKeyboard()
                ui:forceRePaint()
            end
            k.settings.avoid_flashing_ui = nil
            first = #calls
            ui:setDirty(nil, "full")
            field:onCloseKeyboard()
            ui:forceRePaint()
            T.check(#calls == first+1 and calls[#calls].full == 1
                and calls[#calls].w == screen.bb.w and calls[#calls].h == screen.bb.h,
                "a separate full refresh wins without another keyboard request")
        end
    end
    screen:setRotationMode(0)
    screen.night_mode = false
    open()
    click("⇧")
    hold("E")
    local held = ui:getNthTopWidget()
    local function slideTo(label)
        local d, t = key(label, held.layout).dimen, touch(0, "E")
        t.x, t.y = d.x + math.floor(d.w/2), d.y + math.floor(d.h/2)
        send(t)
        k.ui.advance(.05)
        ui:forceRePaint()
    end
    local shown = calls[#calls].id
    local before = #calls
    slideTo("É")
    T.check(#calls == before+2 and completed[shown] == before, "the popup finishes before sliding")
    local first, last = calls[before+1], calls[before+2]
    T.check(first.wave == screen.waveform_ui and last.wave == screen.waveform_ui
        and first.full == 0 and last.full == 0, "only ordinary cell updates while sliding")
    before = #calls
    send(touch(0))
    ui:forceRePaint()
    T.check(completed[first.id] == before and completed[last.id] == before,
        "both slide cells finish before release")
    local changes = 0
    for i = before+1, #calls do
        local r = calls[i]
        if r.y+r.h > board.dimen.y then
            changes = changes+1
            T.check(r.wave == 3 and r.full == 0 and r.y <= held.box.y and r.x == 0
                and r.w == board.dimen.w and r.y+r.h == screen:getHeight() and completed[r.id],
                "the popup and consumed Shift clear in one GL16 update")
        end
    end
    T.check(changes == 1 and field:getText() == "É" and not board.shiftmode,
        "an uppercase accent never sends an intermediate page with a popup")
    click("a")
    settle()
    T.eq(field:getText(), "Éa", "the next key goes to the new page")
    before = #calls
    ui:setDirty(nil, "ui")
    click("123")
    checkBoard(before, "page switch with a screen-wide update")
    local ordinary, keyboard = calls[before+1], calls[before+2]
    T.check(#calls == before+2 and ordinary.wave == screen.waveform_ui and ordinary.full == 0
        and ordinary.x == 0 and ordinary.y == 0 and ordinary.w == screen:getWidth()
        and ordinary.h == keyboard.y, "the rest of the screen gets its ordinary regional update")
    field:onCloseKeyboard()
    ui:forceRePaint()
    before = #calls
    ui:setDirty(field.parent, "ui", require("ui/geometry"):new{
        x = 0, y = board.dimen.y - 120, w = board.dimen.w, h = 120,
    })
    field:onShowKeyboard()
    ui:forceRePaint()
    local joined = calls[before+1]
    local _, top = screen.bb:getBoundedRect(0, board.dimen.y - 120, board.dimen.w,
        board.dimen.h + 120, screen.alignment_constraint)
    T.check(#calls == before+1 and joined.wave == 3 and joined.full == 0
        and joined.y == top and joined.y+joined.h == screen:getHeight(),
        "the field and keyboard open in one non-flashing GL16 update")
    screen.bb:free()
    screen.bb = original
end
T.finish()
