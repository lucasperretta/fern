-- Live size changes for the reader's default, paired pinch and spread
-- gestures. Removing this patch restores the release-only actions.
local ok, ReaderFont = pcall(require, "apps/reader/modules/readerfont")
if not ok or type(ReaderFont) ~= "table" or ReaderFont.onReaderReady
        or ReaderFont.onBack or ReaderFont.onSuspend or ReaderFont.onCloseDocument
        or type(ReaderFont.gesToFontSize) ~= "function"
        or type(ReaderFont.onIncreaseFontSize) ~= "function"
        or type(ReaderFont.onDecreaseFontSize) ~= "function"
        or type(ReaderFont.onSetDimensions) ~= "function" then return end
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local W = package.loaded.fern_window
if not W then
    local loaded, window = pcall(dofile, dir .. "FernWindow.lua")
    if not loaded then return end
    W = window
end
if type(W) ~= "table" or not W._row or not W.metrics then return end
local UI = require("ui/uimanager")
local ffi = require("ffi")
local C = ffi.C
local bit = require("bit")
local util = require("ffi/util")
local PREVIEW_DELAY = 0.1 -- wait for a stable size, never delay the notice
local Device = require("device")
local Screen = Device.screen
local BB = require("ffi/blitbuffer")
local Font = require("ui/font")
local Text = require("ui/widget/textwidget")
local _ = require("gettext")
local floor, min, max = math.floor, math.min, math.max

local function face(name, pixels, index)
    return Font:getFace(name, floor(pixels * 100 / Screen:scaleBySize(100) + 0.5), index)
end

local function sample(document, name)
    if document.engineInit then
        local engine = document:engineInit()
        local file, index = engine.getFontFaceFilenameAndFaceIndex(name)
        if file then return face(file, 56, index) end
    end
end

-- TextWidget reduces colored glyphs to gray. Use its alpha mask as the
-- clock popup does, preserving the selected typeface and the Palette hue.
local function paintSample(self, bb, x, y)
    if BB.isColor8(self.fgcolor) then return Text.paintTo(self, bb, x, y) end
    local size, accent = self:getSize(), self.fgcolor
    local mask = BB.new(size.w, size.h, BB.TYPE_BB8)
    mask:fill(BB.COLOR_BLACK)
    self.fgcolor = BB.COLOR_WHITE
    Text.paintTo(self, mask, 0, 0)
    self.fgcolor = accent
    bb:colorblitFromRGB32(mask, x, y, 0, 0, size.w, size.h, accent)
    mask:free()
end

local function notice(name, size, sample_face, maximum)
    return W._row(function(row)
        local m = W.metrics("volume")
        local h, gap = m.pillHeight, m.pillGap
        local function label(value, font, color, limit)
            return Text:new{ text = value, face = font, fgcolor = row:color(color), max_width = limit }
        end
        local glyph = label("Aa", sample_face, "accent", m.icon)
        glyph.paintTo = paintSample
        local number = label(tostring(size), face("tfont", m.title), "ink")
        local bound = size == 12 and _("min") or size == maximum and _("max")
        local suffix = bound and label(bound, face("cfont", 34), "ink")
        local left = m.edge + m.pillLeft
        local fixed = left + m.icon + gap * 2 + number:getSize().w + m.inset + m.edge
        if suffix then fixed = fixed + floor(gap/2) + suffix:getSize().w end
        local title = label(name, face("cfont", 28), "ink", min(660, Screen:getWidth() - fixed - 2*m.inset))
        local width = fixed + title:getSize().w
        row:rect(0, 0, width, h, "paper", m.radius)
        row:rect(0, 0, width, h, "ink", m.radius, m.edge)
        local function put(widget, x)
            local d = widget:getSize()
            row:place(widget, x, (h - d.h)/2)
            return x + d.w
        end
        put(glyph, left + (m.icon - glyph:getSize().w)/2)
        local x = put(title, left + m.icon + gap)
        x = put(number, x + gap)
        if suffix then put(suffix, x + floor(gap/2)) end
        return width, h
    end)
end

-- ReaderView paints the notice with the book. It never takes focus, opens
-- a window or intercepts the player's buttons.
local function paint(self, bb, x, y)
    if not self.pill then return end
    if self.preview and self.preview.anchor == self.ui.rolling.xpointer then
        local offset = self.ui.view.state.offset
        local page = self.preview.bb
        bb:blitFrom(page, x + offset.x, y + offset.y, 0, 0, page.w, page.h)
    end
    local d = self.pill.dimen
    local sync = self.ui.audiobook and self.ui.audiobook.media_sync
    local bar = sync and sync.playback_bar
    local bottom = Screen:getHeight() - 104
    if bar and bar.visible and not bar.suppressed and bar._minimized and bar.dimen then
        local gap = Screen:scaleBySize(12)
        bottom = bar.dimen.y - gap
        -- A volume change repaints only the player. Keep its strip clear
        -- even when the volume change arrives after the last book paint.
        if not (bar.isExpanded and bar:isExpanded()) then
            bottom = bottom - W.metrics("volume").pillHeight - gap
        end
    end
    local top = self.low and bottom - d.h or 104
    self.pill:paintTo(bb, x + floor((Screen:getWidth() - d.w)/2), y + max(0, top))
    self.painted = self.pill.dimen
end

-- The detector can emit an inward/outward pan while it still considers
-- the other contact a stationary rotation pivot. Wait for both to move.
local function pivot()
    local detector = Device.input.gesture_detector
    if not detector or not detector.active_contacts then return false end
    for _, contact in pairs(detector.active_contacts) do
        if contact.mt_gesture == "rotate" and contact.mt_immobile then return true end
    end
    return false
end

local function defaultPair(ui)
    local bindings = ui.gestures and ui.gestures.gestures
    local function only(action, key)
        return type(action) == "table" and action[key] == 0 and next(action, key) == nil and next(action) == key
    end
    return bindings and only(bindings.pinch_gesture, "decrease_font")
        and only(bindings.spread_gesture, "increase_font") and not G_reader_settings:isTrue("gestures_migrated")
end

-- Ask a blank view for this engine's limit at the current DPI. Probing
-- the open book itself would invalidate its layout even on a canceled pinch.
local function upperBound(doc)
    local probe = doc:engineInit().newDocView(Screen:getWidth(), Screen:getHeight(), 1)
    probe:adjustFontSizes(Screen:getDPI())
    probe:setFontSize(Screen:scaleBySize(255))
    local pixels = probe:getFontSize()
    probe:close()
    local limit = 255
    while limit > 12 and Screen:scaleBySize(limit) > pixels do limit = limit - 1 end
    return limit
end

-- As for the chapter page, the child must not move a shared file offset
-- or write the reader's cache. Only the finished pixels cross back.
local function isolateFiles()
    if ffi.os ~= "Linux" then return end
    local lfs = require("libs/libkoreader-lfs")
    local files = {}
    for name in lfs.dir("/proc/self/fd") do
        local fd = tonumber(name)
        local mode = fd and lfs.attributes("/proc/self/fd/" .. name, "mode")
        -- Only the mapping is shared. Never prolong an audio, Bluetooth
        -- or network connection after the reader closes its end.
        if mode == "socket" or mode == "named pipe" then
            C.close(fd)
        elseif mode == "file" and fd > 2 then
            files[#files+1] = fd
        end
    end
    for _, fd in ipairs(files) do
        local at = C.lseek(fd, 0, C.SEEK_CUR)
        local own = C.open("/proc/self/fd/" .. fd, bit.bor(C.O_RDONLY, C.O_CLOEXEC))
        assert(at >= 0 and own >= 0 and C.lseek(own, at, C.SEEK_SET) == at and C.dup2(own, fd) == fd)
        C.close(own)
    end
end

-- Collection outlives the book. Keep the slot until the killed child
-- exits, without waiting in the reader or retaining its page buffer.
local retiring
local function collect()
    if util.isSubProcessDone(retiring) then
        retiring = nil
    else
        UI:scheduleIn(0.025, collect)
    end
end

local function release(page)
    if not page then return end
    if page.pid then
        util.terminateSubProcess(page.pid)
        -- The child may not have established its process group yet.
        if not util.isSubProcessDone(page.pid) then
            C.kill(page.pid, 9)
            retiring = page.pid
            collect()
        end
    end
    C.munmap(page.data, page.bytes)
end

local function preview(ui, size)
    local doc, view, anchor = ui.document, ui.view, ui.rolling.xpointer
    local area = view.visible_area
    local bytes = area.w * area.h * (doc.render_color and 4 or 1) + 1
    local data = C.mmap(nil, bytes, bit.bor(C.PROT_READ, C.PROT_WRITE),
        bit.bor(C.MAP_SHARED, C.MAP_ANONYMOUS), -1, 0)
    if data == ffi.cast("void *", -1) then return end
    local page = {data = data, bytes = bytes, anchor = anchor}
    page.bb = BB.new(area.w, area.h, doc.render_color and BB.TYPE_BBRGB32 or BB.TYPE_BB8, data)
    page.ready = ffi.cast("uint8_t *", data) + bytes - 1
    local started, pid = pcall(util.runInSubProcess, function()
        isolateFiles()
        doc:setCallback()
        local px = Screen:scaleBySize(size)
        doc:setFontSize(px)
        doc:getCurrentPos()
        if doc:getFontSize() ~= px then return end
        if view.view_mode == "scroll" then
            doc:drawCurrentViewByPos(page.bb, 0, 0, area, doc:getPosFromXPointer(anchor))
        else
            local n = doc:getPageFromXPointer(anchor)
            doc:drawCurrentViewByPage(page.bb, 0, 0, area, n)
            -- The first paint can complete a delayed partial reflow.
            if doc.isRerenderingDelayed then
                doc:resetCallCache()
                local actual = doc:getPageFromXPointer(anchor)
                if actual ~= n then doc:drawCurrentViewByPage(page.bb, 0, 0, area, actual) end
            end
        end
        page.ready[0] = 1
    end)
    if not started or not pid then release(page); return end
    page.pid = pid
    return page
end

local function contacts()
    local detector = Device.input.gesture_detector
    return detector and detector.active_contacts
end

local function fingers()
    local held = {}
    for _, contact in pairs(contacts() or {}) do held[contact] = true end
    return held
end

function ReaderFont:onReaderReady()
    local ui = self.ui
    local doc, rolling = ui.document, ui.rolling
    if not (doc and doc.engineInit and doc.setFontSize and doc.getFontSize and doc.getCurrentPos
            and rolling and rolling.updatePos and ui.view and ui.view.registerViewModule
            and ui.registerTouchZones and ui.gestures) then return end
    local overlay = { paintTo = paint, ui = ui }
    ui.view:registerViewModule("fern_pinch", overlay)
    local active, expire, blocked, closed, lastLift
    local function clear()
        if expire then UI:unschedule(expire); expire = nil end
        if overlay.pill then
            overlay.pill:free()
            overlay.pill = nil
            if not closed and overlay.painted then
                if overlay.preview then UI:setDirty(ui.dialog, "partial")
                else UI:setDirty(ui.dialog, "ui", overlay.painted) end
            end
            overlay.painted = nil
        end
        release(overlay.preview)
        overlay.preview = nil
    end
    local function stop(g)
        active = nil
        UI:unschedule(g.poll)
        release(g.job)
        g.job = nil
    end
    local function cancel()
        local g = active
        if g then
            blocked = fingers()
            stop(g)
        end
        clear()
        if g then return true end
    end
    local function current(g)
        return ui.document == doc and self.configurable.font_size == g.saved
            and doc:getFontSize() == g.pixels and defaultPair(ui)
    end
    local function show(g)
        if overlay.pill then overlay.pill:free() end
        if not g.face then g.face = sample(doc, self.font_face) or face("NotoSerif-Regular.ttf", 56) end
        overlay.pill = notice(self.font_face, g.size, g.face, g.maximum)
    end
    local function poll(g)
        if g ~= active then return end
        if not current(g) then return cancel() end
        local slots = contacts()
        if slots then
            local count = 0
            for _, finger in pairs(slots) do
                if not g.fingers[finger] then return cancel() end
                count = count + 1
            end
            if count ~= 2 then return cancel() end
        end
        -- A preview can take seconds on a long book. A missing picture
        -- leaves the last page in place and never decides the gesture.
        if overlay.pill and g.anchor ~= rolling.xpointer then
            -- Narration can turn the page without another finger movement.
            release(g.job)
            g.job, g.anchor, g.pending = nil, rolling.xpointer, true
            if overlay.preview then
                release(overlay.preview)
                overlay.preview = nil
                UI:setDirty(ui.dialog, "partial")
            end
        end
        local job = g.job
        if g.pending and not retiring and g.anchor then
            g.pending = nil
            g.job = preview(ui, g.size)
        elseif job and util.isSubProcessDone(job.pid) then
            g.job, job.pid = nil, nil
            if job.ready[0] == 1 then
                release(overlay.preview)
                overlay.preview = job
                UI:setDirty(ui.dialog, "partial")
            else
                release(job)
            end
        end
        UI:scheduleIn(g.job and 0.025 or 0.1, g.poll)
    end
    local function move(ev, lifting)
        if closed or ui.document ~= doc then return end
        if blocked or (lastLift and ev.time and ev.time <= lastLift) then return true end
        if not (ev.span and ev.start_span and ev.pos) then return end
        if not active then
            if not defaultPair(ui) or not rolling.xpointer or not ui.view.visible_area then return end
            if not lifting and pivot() then return end
            clear()
            local saved = self.configurable.font_size
            local maximum = upperBound(doc)
            local base = min(maximum, saved)
            local g = {base = base, saved = saved, anchor = rolling.xpointer, pixels = doc:getFontSize(), maximum = maximum,
                size = base, step = 0, start = ev.start_span, time = ev.time, fingers = fingers()}
            active = g
            g.poll = function() poll(g) end
            overlay.low = (ev.start_pos or ev.pos).y < Screen:getHeight()/2
            UI:scheduleIn(0.1, g.poll)
        end
        local g = active
        if not current(g) then return cancel() end
        if ev.start_span ~= g.start or (ev.time and g.time and ev.time < g.time) then return true end
        g.time = ev.time or g.time
        local distance = (ev.span - g.start) / (min(Screen:getWidth(), Screen:getHeight()) * 0.064)
        if math.abs(distance - g.step) <= 0.6 then return true end
        g.step = max(-5, min(5, floor(distance + 0.5)))
        local size = max(12, min(g.maximum, g.base + g.step))
        if size == g.size then return true end
        g.size = size
        if not lifting then
            local old = overlay.painted
            show(g)
            UI:setDirty(ui.dialog, function()
                -- The new width and placement are known only after painting.
                if active == g and overlay.painted then
                    return "ui", old and old:combine(overlay.painted) or overlay.painted
                end
            end)
            release(g.job)
            g.job, g.pending = nil, true
            UI:unschedule(g.poll)
            UI:scheduleIn(PREVIEW_DELAY, g.poll)
        end
        return true
    end
    local function lift(ev)
        if closed or blocked or (lastLift and ev.time and ev.time <= lastLift) then return true end
        if active and ((ev.time and active.time and ev.time < active.time)
                or (ev.start_span and ev.start_span ~= active.start)) then return true end
        -- Use the release span only when no live step was shown.
        if ev.ges ~= "two_finger_pan_release" and not (active and overlay.pill) then
            if not move(ev, true) then return end
            if blocked then return true end
        end
        local g = active
        if not g then return end
        if not current(g) then return cancel() end
        lastLift = ev.time
        stop(g)
        clear()
        if g.size == g.base then return true end
        -- The one ordinary reflow, at the reader's current anchor. Never
        -- rewind narration to the sentence that was playing at touch-down.
        local px = Screen:scaleBySize(g.size)
        doc:setFontSize(px)
        if doc:getFontSize() ~= px then
            doc:setFontSize(g.pixels)
            return true
        end
        self.configurable.font_size = g.size
        doc:getCurrentPos()
        rolling:updatePos()
        show(g)
        local function hide() if expire == hide then clear() end end
        expire = hide
        UI:scheduleIn(1.2, hide)
        return true
    end
    local function touch(ev)
        if active then return cancel() end
        local detector = Device.input.gesture_detector
        if detector and (detector.contact_count or 0) > 2 and defaultPair(ui) then
            blocked = fingers()
            clear()
            return true
        end
        if blocked then
            for _, contact in pairs(contacts() or {}) do
                if blocked[contact] then blocked = fingers(); return true end
            end
        end
        blocked, lastLift = nil, ev.time
    end
    local function abandon()
        if active then return cancel() end
    end
    local zones = {}
    for kind, handler in pairs{ touch = touch, inward_pan = move, outward_pan = move,
            two_finger_pan_release = lift, rotate = abandon, two_finger_swipe = abandon } do
        local overrides = {}
        if handler == abandon or handler == touch then
            for id, zone in pairs(ui._zones or {}) do
                if zone.def.ges == kind then overrides[#overrides+1] = id end
            end
        end
        zones[#zones+1] = { id = "fern_size_" .. kind, ges = kind, handler = handler,
            overrides = overrides, screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 } }
    end
    ui:registerTouchZones(zones)
    -- A quick lift is dispatched as pinch/spread, a slow one as pan release.
    -- Leave numeric shortcuts, profiles and custom gesture assignments alone.
    for method, kind in pairs{ onIncreaseFontSize = "spread", onDecreaseFontSize = "pinch" } do
        local original = self[method]
        self[method] = function(font, ev)
            if type(ev) == "table" and ev.ges == kind and defaultPair(ui) and lift(ev) then return true end
            return original(font, ev)
        end
    end
    local dimensions = self.onSetDimensions
    function self:onSetDimensions(...)
        cancel()
        return dimensions(self, ...)
    end
    function self:onBack() return cancel() end
    function self:onSuspend() cancel() end
    function self:onCloseDocument()
        closed = true
        cancel()
    end
end
