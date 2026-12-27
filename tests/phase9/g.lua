-- run-host:
-- covers: patches/2-fern-pinch.lua patches/FernWindow.lua patches/KoboTheme.lua
-- tier: read-along
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", color = true }
T.use("widgets")
T.patch("KoboTheme")
local W = T.patch("FernWindow")
local Input = require("ui/widget/container/inputcontainer")
local ui = Input:new{}
local plain = 0
for _, key in ipairs{"fontlist", "apps/filemanager/filemanagerutil", "ui/data/optionsutil",
        "ui/widget/multiconfirmbox", "ui/widget/confirmbox", "ui/widget/infomessage"} do
    T.module(key, {})
end
T.module("ui/widget/notification", {notify = function() plain = plain + 1 end})
local Reader = require("apps/reader/modules/readerfont")
local config = {font_size = 22}
local font = setmetatable({ ui = ui, font_face = "Noto Serif", configurable = config }, {__index = Reader})
ui.font = font
function font:onChangeSize(delta) self.native_delta = delta end
local view = { view_mode = "page", visible_area = {w=160, h=200}, state = { offset={x=0,y=0} } }
local consumed = 0
ui:registerTouchZones{{id = "two_finger_swipe_west", ges = "two_finger_swipe",
    screen_zone = {ratio_x=0,ratio_y=0,ratio_w=1,ratio_h=1},
    handler = function() consumed = consumed + 1; return true end}}
function view:registerViewModule(_, widget) self.notice = widget end
ui.view, ui.dialog = view, ui
ui.gestures = { gestures = {pinch_gesture = {decrease_font = 0}, spread_gesture = {increase_font = 0}} }
local calls, anchor = 0, 121
local doc = {px = k.screen:scaleBySize(22)}
ui.document = doc
local process, util = T.use("process"), require("ffi/util")
local children = 0
function util.runInSubProcess(fn)
    children = children + 1
    return process.runInSubProcess(fn)
end
util.isSubProcessDone, util.terminateSubProcess = process.isSubProcessDone, process.terminateSubProcess
doc.layout = doc.px
function doc:setFontSize(n) self.px = math.min(n, 340) end
function doc:engineInit()
    return {newDocView = function()
        return setmetatable({ adjustFontSizes = function() end, close = function() end }, {__index=doc})
    end, getFontFaceFilenameAndFaceIndex = function() end}
end
function doc:setCallback() self.detached = true end
function doc:getPageFromXPointer(xp) return math.floor((xp-1) / math.max(1, math.floor(800 / self.layout))) end
function doc:drawCurrentViewByPage(bb, x, y, rect, page)
    assert(self.detached and self.layout == self.px and page == self:getPageFromXPointer(anchor))
    local BB = require("ffi/blitbuffer")
    bb:fill(BB.Color8(self.px % 256))
    bb:setPixel(2, 2, BB.Color8(page % 256))
end
function doc:getFontSize() return self.px end
function doc:getCurrentPos()
    self.layout = self.px
    return self:getPageFromXPointer(ui.rolling.xpointer) * self.px
end
ui.rolling = {xpointer = anchor}
function ui.rolling:updatePos()
    T.eq(doc.layout, doc.px)
    calls = calls + 1
    local capacity = math.max(1, math.floor(800 / doc.layout))
    self.page = math.floor((self.xpointer - 1) / capacity)
    T.check(self.page * capacity < anchor and (self.page + 1) * capacity >= anchor, "sentence still visible")
end
T.patch("2-fern-pinch")
font:onReaderReady()
local function move(kind, delta, t, y)
    local ev = {ges = kind, span = 600 + delta, start_span = 600, time = t,
        pos = require("ui/geometry"):new{x = 440, y = y or 400, w = 0, h = 0}}
    if kind == "spread" then return font:onIncreaseFontSize(ev) end
    if kind == "pinch" then return font:onDecreaseFontSize(ev) end
    return ui:onGesture(ev)
end
local function shown(size)
    k.ui.wait(function()
        local pill = view.notice.pill
        local picture = view.notice.preview
        return pill and pill.items[5].widget.text == tostring(size) and picture
            and picture.bb:getPixel(1, 1):getColor8().a == k.screen:scaleBySize(size) % 256
    end, 2)
    T.eq(doc.layout, k.screen:scaleBySize(config.font_size), "the live document keeps its own layout")
    view.notice:paintTo(k.screen.bb, 0, 0)
    local pill = view.notice.pill
    if not T.check(pill, "preview appeared") then return end
    T.eq(k.screen.bb:getPixel(1, 1):getColor8().a, k.screen:scaleBySize(size) % 256, "the preview shows the requested size")
    T.eq(pill.dimen.h, W.metrics("volume").pillHeight)
    T.check(pill.dimen.w < k.screen:getWidth())
    local mark = pill.items[3]
    T.eq(mark.widget.text, "Aa")
    local rgb = k.screen.bb:getPixel(pill.dimen.x + mark.x + 4,
        pill.dimen.y + mark.y + math.floor(mark.widget:getSize().h / 2)):getColorRGB32()
    local accent = W.colors().accent
    T.check(rgb.r == accent[1] and rgb.g == accent[2] and rgb.b == accent[3], "Aa keeps the Palette color")
    T.eq(pill.items[4].widget.text, font.font_face)
    T.eq(pill.items[5].widget.text, tostring(size))
end
move("outward_pan", 12, 1)
T.eq(calls, 0)
local function immediate(size)
    local pill = view.notice.pill
    T.check(pill and pill.items[5].widget.text == tostring(size), "immediate notice for size " .. size)
end
local dirty = #k.ui.refreshes
move("outward_pan", 81, 2)
immediate(23)
T.check(#k.ui.refreshes > dirty, "notice requests paint without waiting for a picture")
T.eq(children, 0, "first step starts no child until stable")
view.notice:paintTo(k.screen.bb, 0, 0)
local mode, region = k.ui.refreshes[#k.ui.refreshes].mode()
T.eq(mode, "ui")
T.eq(region, view.notice.pill.dimen, "only the notice refreshes while the page is pending")
shown(23)
T.eq(config.font_size, 22, "no intermediate save")
local jobs = children
move("outward_pan", 89, 3)
T.eq(children, jobs, "same step does no work")
k.ui.advance(5)
T.eq(calls, 0, "a held preview sends no page or narration update")
T.eq(doc:getCurrentPos(), math.floor((anchor-1)/17)*47, "automatic save still reads the initial position")
T.eq(doc:getFontSize(), k.screen:scaleBySize(22), "autosave sees the real position and size")
local bar = {visible=true, _minimized=true, _tiny=true, dimen={y=1580}}
ui.audiobook = {media_sync={playback_bar=bar}}
view.notice:paintTo(k.screen.bb, 0, 0)
local d = view.notice.pill.dimen
T.check(d.y+d.h < bar.dimen.y - k.screen:scaleBySize(12) - W.metrics("volume").pillHeight,
    "a volume press after the last paint cannot cover the pinch notice")
ui.audiobook = nil
move("outward_pan", 161, 4)
immediate(24)
view.notice:paintTo(k.screen.bb, 0, 0)
local _, changed = k.ui.refreshes[#k.ui.refreshes].mode()
T.check(changed.y <= d.y and changed.y + changed.h >= view.notice.pill.dimen.y + d.h,
    "refresh includes both old and new notice positions")
shown(24)
move("inward_pan", -82, 5)
shown(21)
move("pinch", -82, 6)
T.eq(config.font_size, 21)
T.eq(calls, 1, "only one update on lift")
move("pinch", -82, 6)
T.eq(config.font_size, 21, "duplicate lift ignored")
k.ui.advance(0.7)
move("outward_pan", 82, 7)
shown(22)
k.ui.advance(0.6)
shown(22)
move("two_finger_pan_release", 0, 8)
T.eq(config.font_size, 22)
k.ui.advance(1.3)
T.check(not view.notice.pill)
local page = ui.rolling.page
move("inward_pan", -240, 9)
shown(19)
T.check(font:onBack())
T.eq(ui.rolling.page, page)
T.eq(calls, 2, "cancel has no events")
T.eq(doc.layout, k.screen:scaleBySize(22))
move("pinch", -240, 10)
T.eq(config.font_size, 22)
T.check(not view.notice.pill)
move("touch", 0, 11)
move("outward_pan", 165, 12)
font:onSetDimensions(k.screen:getSize())
move("spread", 165, 13)
T.eq(config.font_size, 22)
T.eq(doc.layout, k.screen:scaleBySize(22))
T.eq(plain, 0)
T.eq(font.dimen.w, k.screen:getWidth())
-- Feed both real slots through the pinned gesture detector, including
-- its intermediate rotate candidate while only one finger has moved.
local input = k.device.input
input.main_finger_slot, input.tap_interval_override, input.disable_double_tap = 0, false, true
function input:setTimeout() end
function input:clearTimeout() end
local detector = require("device/gesturedetector"):new{ screen = k.screen, input = input }
input.gesture_detector = detector
local function contact(slot, x)
    local ev = detector:getContact(slot)
    local touch = ev and ev.current_tev or {slot = slot}
    k.clock = k.clock + 12000
    touch.id, touch.x, touch.y, touch.timev = x and slot or -1, x or touch.x, 400, k.clock
    for _, event in ipairs(detector:feedEvent({touch})) do
        if event.ges == "spread" then font:onIncreaseFontSize(event)
        elseif event.ges == "pinch" then font:onDecreaseFontSize(event)
        else ui:onGesture(event) end
    end
end
contact(0, 300)
contact(1, 900)
contact(0, 218)
T.check(not view.notice.pill, "a stationary pivot can still mean rotation")
contact(1, 982)
contact(0, 216)
shown(24)
contact(1, 818)
contact(0, 382)
shown(20)
contact(0)
contact(1)
T.eq(config.font_size, 20, "quick release")
k.ui.advance(1.3)
T.check(not view.notice.pill)
-- A third finger may land even before the first size step.
local unchanged = children
contact(0, 300)
contact(1, 900)
contact(2, 600)
contact(0, 218)
contact(1, 982)
contact(0, 216)
contact(2)
contact(0)
contact(1)
T.eq(children, unchanged, "three contacts cannot start a preview")
T.eq(config.font_size, 20, "dropping the third contact cannot start a pinch on release")
config.font_size = 20
doc:setFontSize(k.screen:scaleBySize(20)); doc:getCurrentPos()
local function start()
    contact(0, 300)
    contact(1, 900)
    contact(0, 218)
    contact(1, 982)
    contact(0, 216)
    shown(22)
end
start()
move("two_finger_swipe", 0, k.clock)
T.check(not view.notice.pill, "swipe ends the preview before its assigned gesture")
T.eq(consumed, 0, "a failed pinch cannot trigger the swipe action")
detector:dropContacts()
start()
contact(2, 600)
contact(0, 186)
contact(2)
contact(0, 182)
k.ui.advance(0.2)
T.check(not view.notice.pill, "third finger cancels until all contacts leave")
contact(0)
contact(1)
T.eq(config.font_size, 20, "third finger prevents a late commit")
config.font_size = 20
doc:setFontSize(k.screen:scaleBySize(20)); doc:getCurrentPos()
start()
detector:dropContacts()
k.ui.advance(0.3)
T.check(not view.notice.pill, "lost contacts discard the preview")
start()
config.font_size = 26
doc:setFontSize(k.screen:scaleBySize(26)); doc:getCurrentPos()
contact(0)
contact(1)
T.eq(config.font_size, 26, "an external change wins")
T.eq(doc.px, k.screen:scaleBySize(26))
T.check(not view.notice.pill, "no stale preview on the external layout")
input.gesture_detector = nil
-- No picture, no finished pixels, or a long-running child: the number
-- stays live. Only the lift updates the actual book.
local launch = util.runInSubProcess
local function failedPicture(launchPreview, delay, reason)
    local started, updates = 0, calls
    util.runInSubProcess = function(fn)
        started = started + 1
        return launchPreview(fn)
    end
    local base = config.font_size
    move("touch", 0, 5)
    move("inward_pan", -82, 6)
    immediate(base - 1)
    k.ui.advance(delay)
    T.eq(started, 1, reason .. ": exactly one launch attempt")
    immediate(base - 1)
    T.check(not view.notice.preview, reason .. ": no unfinished picture")
    T.eq(calls, updates, reason .. ": no early commit")
    move("pinch", -82, 7)
    T.eq(config.font_size, base - 1, reason .. ": lift accepts the shown value")
    T.eq(calls, updates + 1, reason .. ": one ordinary update")
    k.ui.advance(1.3)
    T.check(not view.notice.pill and not view.notice.preview)
    util.runInSubProcess = launch
end
failedPicture(function() return false end, 0.3, "cannot fork")
failedPicture(function() error("launch error") end, 0.3, "launch exception")
failedPicture(function()
    local pid = process.runInSubProcess(function() end)
    process.isSubProcessDone(pid, true)
    return pid
end, 0.4, "no pixels")
local slow
local function slowPicture()
    slow = process.runInSubProcess(function() process.usleep(20000000) end)
    return slow
end
failedPicture(slowPicture, 6, "six seconds and still pending")
k.ui.wait(function() return process.isSubProcessDone(slow) end, 2)
k.ui.advance(0.1)

-- Delay delivery of a real result beyond the old deadline.
local last = config.font_size
util.isSubProcessDone = function() return false end
move("touch", 0, 7)
move("outward_pan", 81, 8)
k.ui.advance(6)
immediate(last + 1)
T.check(not view.notice.preview)
util.isSubProcessDone = process.isSubProcessDone
shown(last + 1)
T.check(font:onBack())
T.eq(config.font_size, last, "cancel after late completion still discards the draft")

-- Move through several sizes within the settling delay. An older child
-- must be gone before the next one can begin.
local base, updates = config.font_size, calls
local launched = 0
util.runInSubProcess = function(fn)
    launched = launched + 1
    if launched == 1 then return slowPicture() end
    T.check(process.isSubProcessDone(slow), "at most one preview process")
    return launch(fn)
end
move("touch", 0, 8)
move("outward_pan", 81, 9)
immediate(base + 1)
k.ui.advance(0.11)
T.eq(launched, 1, "first stable size starts")
for step = 2, 4 do
    move("outward_pan", 81*step, 9+step)
    immediate(base + step)
    k.ui.advance(0.04)
    T.eq(launched, 1, "rapid movements start no intermediate layout")
end
k.ui.advance(0.07)
k.ui.wait(function() return launched >= 2 end, 2)
T.eq(launched, 2, "only the newest size starts after the pause")
util.runInSubProcess = launch
shown(base + 4)
local old = view.notice.preview
move("outward_pan", 405, 14)
immediate(base + 5)
T.eq(view.notice.preview, old, "last complete page stays behind the new value")
local started = children
move("spread", 292, 15) -- release jitter must not select a size the notice never showed
k.ui.advance(1.3)
T.eq(children, started, "early lift removes queued work")
T.eq(config.font_size, base + 5, "lift takes newest size before its picture")
T.eq(calls, updates + 1)
T.check(not view.notice.pill and not view.notice.preview)
-- The live reader turns while both fingers stay put. Even a repaint before
-- the next poll must show the new page, never the old picture over it.
move("touch", 0, 16)
move("inward_pan", -81, 17)
shown(base + 4)
local original, turns = view.notice.preview, children
anchor = anchor + 200
ui.rolling.xpointer = anchor
k.screen.bb:fill(require("ffi/blitbuffer").COLOR_BLACK)
view.notice:paintTo(k.screen.bb, 0, 0)
T.eq(k.screen.bb:getPixel(1, 1):getColor8().a, 0, "a page turn hides the old picture immediately")
k.ui.advance(0.11)
T.check(view.notice.preview ~= original, "discard the old page without another size step")
shown(base + 4)
T.eq(children, turns + 1, "one new picture for the new place")
local function checkPage()
    local capacity = math.floor(800 / k.screen:scaleBySize(base + 4))
    T.eq(view.notice.preview.bb:getPixel(2, 2):getColor8().a, math.floor((anchor-1)/capacity),
        "picture follows the latest page")
end
checkPage()
-- Another turn while a picture is still in progress supersedes it.
local spawned, allow, blockedWait = 0, false, false
util.runInSubProcess = function(fn)
    spawned = spawned + 1
    if spawned == 1 then return slowPicture() end
    T.check(allow and process.isSubProcessDone(slow), "no replacement until the old child is collected")
    return launch(fn)
end
util.isSubProcessDone = function(pid, wait)
    if wait then blockedWait = true end
    return allow and process.isSubProcessDone(pid)
end
anchor = anchor + 200
ui.rolling.xpointer = anchor
k.ui.advance(0.15)
T.eq(spawned, 1, "next page starts drawing")
anchor = anchor + 200
ui.rolling.xpointer = anchor
k.ui.advance(0.25)
T.eq(spawned, 1, "pending collection prevents a second child")
allow = true
shown(base + 4)
T.check(not blockedWait, "the reader must never wait for a child")
T.eq(spawned, 2, "redraw only the latest page")
checkPage()
util.runInSubProcess, util.isSubProcessDone = launch, process.isSubProcessDone
T.eq(calls, updates + 1, "following the page in a preview never moves the reader")
font:onBack()
k.screen:setRotationMode(1)
font.font_face = ("A very long Font name con un nombre larguísimo "):rep(3)
for _, limit in ipairs{12,161} do
    local sign = limit == 12 and -1 or 1
    local pan = sign < 0 and "inward_pan" or "outward_pan"
    config.font_size = limit - sign
    doc:setFontSize(k.screen:scaleBySize(config.font_size)); doc:getCurrentPos()
    move("touch", 0, 14)
    move(pan, sign * 160, 15, 1020)
    shown(limit)
    T.check(view.notice.pill.dimen.y < 400)
    local before, job_count = calls, children
    move(pan, sign * 330, 16)
    T.eq(calls, before)
    T.eq(children, job_count, "no extra preview beyond the bound")
    move("two_finger_pan_release", 0, 17)
    T.eq(config.font_size, limit)
end
font:onIncreaseFontSize(2)
T.eq(font.native_delta, 2)
ui.gestures.gestures.spread_gesture = {increase_font = 3}
local before = calls
move("outward_pan", 100, 19)
move("spread", 100, 20)
T.eq(plain, 2, "native actions preserved")
T.eq(calls, before)
ui.gestures.gestures.spread_gesture = {increase_font = 0}
move("touch", 0, 21)
move("inward_pan", -88, 22)
move("spread", 160, 20)
shown(160)
font:onSuspend()
T.eq(doc.layout, 340)
T.check(not view.notice.pill)
move("touch", 0, 24)
move("inward_pan", -81, 25)
util.runInSubProcess = slowPicture
k.ui.advance(0.11)
local closing, collected, retries = true, false, 0
util.isSubProcessDone = function(pid, wait)
    if wait then blockedWait = true end
    if closing then return false end
    retries = retries + 1
    collected = process.isSubProcessDone(pid)
    return collected
end
font:onCloseDocument()
ui.document = nil
closing = false
k.ui.advance(1)
T.check(not blockedWait, "close must never block on the child")
T.check(retries > 0, "collection retries after the book closes")
k.ui.wait(function() return collected end, 2)
T.check(collected, "the scheduled callback collected the child")
local done = retries
k.ui.advance(1)
T.eq(retries, done, "no timer after collection")
T.check(not view.notice.pill and not view.notice.preview, "no late drawing after close")
T.eq(doc.layout, 340, "close left the book untouched")
move("pinch", -88, 23)
T.eq(config.font_size, 161)
T.finish()
