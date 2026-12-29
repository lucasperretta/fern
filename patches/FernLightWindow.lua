-- Frontlight on the Libra Colour. The power device owns the saved levels,
-- wake state and mixer. Auto warmth owns its timers and Night mode rules.
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local W = package.loaded.fern_window or dofile(dir.."FernWindow.lua")
local N = package.loaded.fern_number or dofile(dir.."FernNumber.lua")
if type(W) ~= "table" or type(W.frame) ~= "function" or type(N) ~= "table"
        or type(N.edit) ~= "function" then return nil end
local Device = require("device")
local UI = require("ui/uimanager")
local Geom = require("ui/geometry")
local Event = require("ui/event")
local datetime = require("datetime")
local _ = require("gettext")
local T = require("ffi/util").template
local floor, min, max = math.floor, math.min, math.max
local clock = require("ui/time")
local GL16 = 3
local Light = {}

-- The pinned framebuffer aligns outward in logical coordinates, then rotates.
-- Both native dimensions are multiples of 16 on the Libra Colour.
local alignment = 16
local function nearestGrid(n)
    return floor(n/alignment+0.5)*alignment
end

local function px(n)
    return floor(n * min(Device.screen:getWidth(), Device.screen:getHeight()) / 420 + 0.5)
end

-- The small sun has longer rays to balance its smaller center.
local dimRays = 'M12 2v3.4m0 13.2V22M2 12h3.4m13.2 0H22'
    ..'M4.93 4.93 7.33 7.33M16.67 16.67 19.07 19.07M4.93 19.07 7.33 16.67M16.67 7.33 19.07 4.93'
local rays = 'M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.4 1.4m11.2 11.2L19 19M5 19l1.4-1.4M17.6 6.4L19 5'
local page = '<rect x="4" y="1.5" width="16" height="21" rx="2"/><path d="M7.5 16h9m-9 3h6"/>'
local shapes = {
    dim = '<circle cx="12" cy="12" r="3.2"/><path d="'..dimRays..'"/>',
    sun = '<circle cx="12" cy="12" r="5"/><path d="'..rays..'"/>',
    cool = '<path d="M12 9 12 2M10.4 4.4 12 5.6 13.6 4.4'
        ..'M14.6 10.5 20.66 7M17.78 6.81 17.54 8.8 19.38 9.59'
        ..'M14.6 13.5 20.66 17M19.38 14.41 17.54 15.2 17.78 17.19'
        ..'M12 15 12 22M13.6 19.6 12 18.4 10.4 19.6'
        ..'M9.4 13.5 3.34 17M6.22 17.19 6.46 15.2 4.62 14.41'
        ..'M9.4 10.5 3.34 7M4.62 9.59 6.46 8.8 6.22 6.81"/>',
    warm = '<path d="M10.8 2.1C12.1 6.8 19.1 8.2 19.1 14.1a7.1 7.1 0 0 1-14.2 0'
        ..'c0-2.4 1.1-4.6 2.7-6.1.3 2.3 1.9 3.9 3.8 4.7C9.6 9.4 9.4 5 10.8 2.1Z"/>',
    day = page..'<circle cx="12" cy="8.5" r="2.2"/><path d="M12 4v.5m0 8v.5M7.5 8.5H8m8 0h.5M9 5.5l.3.3m5.4 5.4.3.3m-6 0 .3-.3m5.4-5.4.3-.3"/>',
    night = page..'<path d="M16 10a4.2 4.2 0 1 1-5-5 3.8 3.8 0 0 0 5 5Z"/>',
    close = '<path d="M5 5l14 14M5 19 19 5"/>',
    next = '<path d="M9 5l7 7-7 7"/>',
}
-- Leave the center of the snowflake open. Its forks and the flame's continuous
-- outline need less stroke in the 24-unit viewBox than the suns' separate rays.
shapes.bright = shapes.sun
local stroke = { dim = 1.68, bright = 1.68, cool = 1.48, warm = 1.55 }
local masks = {}
local function mask(name, size)
    local key = name..size
    if not masks[key] then
        -- Rasterize once, without temporary files. A white stroke on a
        -- black square is a grayscale coverage mask for the theme color.
        local svg = string.format([[<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">
            <rect width="24" height="24" fill="black"/>
            <g stroke="white" fill="none" stroke-width="%f" stroke-linecap="round" stroke-linejoin="round">%s</g></svg>]],
            stroke[name] or 24*px(1.6)/size, shapes[name])
        local doc = require("ffi/mupdf").openDocumentFromText(svg, "image/svg+xml")
        local p = doc:openPage(1)
        local dc = require("ffi/drawcontext").new()
        local width = p:getSize(dc)
        dc:setZoom(size/width)
        masks[key] = p:draw_new(dc, size, size, 0, 0)
        p:close()
        doc:close()
    end
    return masks[key]
end

local function icon(win, name, size, x, y, tone)
    local color = win:color(tone or "ink")
    win:place({ paintTo = function(_, bb, left, top)
        local blit = win.rgb and bb.colorblitFromRGB32 or bb.colorblitFrom
        blit(bb, mask(name, size), left, top, 0, 0, size, size, color)
    end }, x-size/2, y-size/2)
end

-- The plugin points to the next interpolated event. Values above 100
-- request Night mode and maximum Warmth. Never advance the index here.
local function schedule(host)
    local a = host and host.autowarmth
    if not a or not a.activate or a.activate == 0 or not a.control_warmth then return end
    local i = a.sched_warmth_index
    local seconds = a.sched_times_s and a.sched_times_s[i]
    local level = a.sched_warmths and a.sched_warmths[i]
    if not seconds or not level then return end
    local date = os.date("*t")
    date.hour, date.min, date.sec, date.isdst = 0, 0, floor(seconds), nil
    return datetime.secondsToHour(os.time(date), G_reader_settings:isTrue("twelve_hour_clock")), min(level, 100)
end

local function center(win, box, x, y, h)
    win:place(box, x, y+(h-box:getSize().h)/2)
end

local warmthSteps = { 0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100 }
local function ruler(win, x, y, width, field)
    local firstItem, firstControl = #win.items+1, #win.controls+1
    local key, size = field.key, px(21)
    local right, vw = x+width, px(111)
    local label = win:box(field.label, px(15), width-vw-px(4), { bold = true })
    label = win:limitText(label, px(44))
    local start, length = x+px(48), width-2*px(48)
    local track = px(7)
    local n, h
    local row = W._row(function(row)
        n = field.get()
        local number = row:box(n.."%", size, vw, { align = "right", bold = true, fg = "accent" })
        h = max(px(28), label:getSize().h, number:getSize().h)
        row:rect(right-start-vw, 0, vw, h, "paper")
        center(row, number, right-start-vw, 0, h)
        local cy = h+px(24)
        local split = floor(length*n/100+0.5)
        if split > 0 then row:rect(0, cy-floor(track/2), split, track, "accent") end
        if split < length then row:rect(split, cy-floor(track/2), length-split, track, "rule") end
        return right-start, cy+math.ceil(track/2)
    end, win)
    center(win, label, x, y, h)
    win:place(row, start, y)
    local top = y
    local valueTop, valueHeight = y-px(8), h+px(16)
    win:target(key, right-vw, valueTop, vw, valueHeight, function()
        if win.closed or field.get() ~= n then return end
        -- An existing schedule can supply an intermediate percentage. Let
        -- the editor show it unchanged, but only accept new mixer steps.
        local edit = field
        if field.values and n%field.step ~= 0 then
            local values = { unpack(field.values) }
            table.insert(values, floor(n/field.step)+2, n)
            edit = setmetatable({ values = values }, { __index = field })
        end
        N.edit(edit, win)
    end)
    y = y+h
    -- Use the padding below the ruler for its touch area. Its top and
    -- the icon targets start exactly where the percentage ends.
    local hitTop = valueTop+valueHeight
    local cy, button = y+px(24), px(44)
    local function endpoint(id, name, bx, level)
        -- Line up the ink with the outer text edges. Keep the full touch target.
        local inset = px(12)+0.5
        local cx = bx + (level == 0 and inset or button-inset)
        -- The odd-width bar centers on a pixel. The flame's weight sits low and left.
        local centerY = cy+0.5
        if name == "warm" then cx, centerY = cx+1, centerY-1 end
        icon(win, name, px(25), cx, centerY)
        win:target(key..id, bx, hitTop, button, button, function()
            if field.get() == n then field.set(level) end
        end, function() return field.get() ~= level end)
    end
    endpoint("-minus", field.less, x, field.min)
    endpoint("-plus", field.more, right-button, field.max)
    win.tracks[key] = { value = n, x = start, y = hitTop, w = length, h = px(48),
        row = row, top = top, field = field,
        level = function(pos)
            local fraction = (pos-start)/length
            return max(0, min(100, floor(fraction*100/field.step+0.5)*field.step))
        end }
    return y+px(48), {
        firstItem = firstItem, lastItem = #win.items,
        firstControl = firstControl, lastControl = #win.controls,
    }
end

local function alignRuler(win, r, contents, section, oldTop, oldBottom)
    -- Split the change in blank space between the top and bottom padding.
    local dy = section.y-oldTop+floor((section.h-(oldBottom-oldTop))/2)
    for i = contents.firstItem, contents.lastItem do
        local item = win.items[i]
        item.y = item.y+dy
    end
    for i = contents.firstControl, contents.lastControl do
        local control = win.controls[i]
        local y = control.y+dy
        control.y = max(y, section.y)
        control.h = min(y+control.h, section.y+section.h)-control.y
    end
    r.top, r.y = r.top+dy, r.y+dy
    r.h = min(r.h, section.y+section.h-r.y)
    r.section = section
end

local function build(win, left, top, inner, m)
    if win.drag then
        win:stopDrag(true)
        UI:setDirty(nil, "ui", win.dimen)
    end
    local s = win.spec
    local padding = px(2)-(px(372)-s.width)/2
    local x, width = left+padding, inner-2*padding
    local right, button = x+width, px(44)
    local title = win:box(_("Frontlight"), px(18), width-px(87), { bold = true })
    title = win:limitText(title, px(39))
    local h = max(px(55), title:getSize().h+px(16))
    icon(win, "sun", px(23), x+px(11.5), top+h/2, "accent")
    center(win, title, x+px(33), top, h)
    icon(win, "close", px(18), right-button/2, top+h/2)
    win:target("close", right-button, top+(h-button)/2, button, button, function() win:onBack() end)
    local y = top+h
    local brightnessTop = y
    win:rect(x, y-m.line, width, m.line, "rule")
    local headerRule = win.items[#win.items]
    win.rotation, win.screenNight = Device.screen:getRotationMode(), Device.screen.night_mode
    win.tracks = {}
    local brightnessBottom, brightnessItems = ruler(win, x, y+px(16), width, s.brightness)
    brightnessBottom = brightnessBottom+px(8)
    win:rect(x, brightnessBottom, width, m.line, "rule")
    local middleRule = win.items[#win.items]
    local warmthTop = brightnessBottom+m.line
    local warmthEnd, warmthItems = ruler(win, x, warmthTop+px(8), width, s.warmth)
    y = warmthEnd+px(8)
    local time, warmth = schedule(s.host)
    local warmthBottom = y+(time and 0 or px(8))
    local lowerRule
    if time then
        win:rect(x, y, width, m.line, "rule")
        lowerRule = win.items[#win.items]
        local label = win:box(T(_("Warmth at %1"), time), px(14), width-px(68))
        local level = win:box(warmth.."%", px(14), px(64), { align = "right", bold = true })
        label = win:limitText(label, button)
        h = max(button, label:getSize().h, level:getSize().h)
        center(win, label, x, y, h)
        center(win, level, right-px(64), y, h)
        win:target("schedule", x, y, width, h, function()
            if not win.closed and schedule(s.host) then s.advanced(win, "autowarmth") end
        end)
        y = y+h
    end
    y = y+px(8)
    win:rect(x, y, width, m.line, "rule")
    lowerRule = lowerRule or win.items[#win.items]
    local night = G_reader_settings:isTrue("night_mode")
    win.night, win.nextTime, win.nextWarmth = night, time, warmth
    local mode = win:box(_("Night mode").." · "..(night and _("On") or _("Off")), px(14), width-px(169))
    local link = win:box(_("Advanced"), px(14), px(106), { align = "right", fg = "accent", bold = true })
    mode, link = win:limitText(mode, px(45)), win:limitText(link, px(45))
    h = max(px(51), mode:getSize().h+px(6), link:getSize().h+px(6))
    icon(win, night and "night" or "day", px(22), x+px(11), y+h/2, "accent")
    center(win, mode, x+px(30), y, h)
    center(win, link, right-px(131), y, h)
    icon(win, "next", px(18), right-px(9), y+h/2, "accent")
    win:target("night", x, y, width-px(139), h, function()
        if not win.closed and night == G_reader_settings:isTrue("night_mode") then
            UI:broadcastEvent(Event:new("SetNightMode", not night))
            s.changed()
        end
    end)
    win:target("advanced", right-px(131), y, px(131), h, function()
        if not win.closed then s.advanced(win, "screen") end
    end)
    -- FernWindow centers the measured popup. Align in screen pixels.
    local origin = floor((Device.screen:getHeight()-(y+h+m.edge))/2)
    local function snap(localY) return nearestGrid(origin+localY)-origin end
    -- The two sections share a 16 px divider band. Keep the original
    -- stroke centered in that band and its surrounding padding blank.
    local inset = floor((alignment-m.line)/2)
    local first = snap(brightnessTop)
    local divider = snap(brightnessBottom-inset)
    local last = snap(warmthBottom)
    headerRule.y, middleRule.y, lowerRule.y = first-m.line, divider+inset, last
    local sectionWidth = width+2*(x-m.edge)
    alignRuler(win, win.tracks.brightness, brightnessItems,
        Geom:new{ x=m.edge, y=first, w=sectionWidth, h=divider-first },
        brightnessTop, brightnessBottom)
    alignRuler(win, win.tracks.warmth, warmthItems,
        Geom:new{ x=m.edge, y=divider+alignment, w=sectionWidth, h=last-divider-alignment },
        warmthTop, warmthBottom)
    return y+h-top
end

local function rulerAt(win, pos, relative)
    local x, y = pos.x-win.dimen.x, pos.y-win.dimen.y
    if relative then x, y = x-relative.x, y-relative.y end
    for key, r in pairs(win.tracks) do
        if x >= r.x and x < r.x+r.w and y >= r.y and y < r.y+r.h then return key end
    end
end

local function screenChanged(win)
    return Device.screen:getRotationMode() ~= win.rotation
        or Device.screen.night_mode ~= win.screenNight
        or G_reader_settings:isTrue("night_mode") ~= win.night
end

-- Stock counts a visible toast as the top widget but passes touches through it.
local function topWindow()
    local top = UI:getTopmostVisibleWidget()
    if not top or not top.toast then return top end
    for widget in UI:topdown_widgets_iter() do
        if not widget.invisible and not widget.toast then return widget end
    end
end

local function sectionArea(win, r)
    local section = r.section
    return Geom:new{ x = win.dimen.x+section.x, y = win.dimen.y+section.y,
        w = section.w, h = section.h }
end

-- Keep the last live marker even if a notice or the reading footer takes
-- the next one. Never wait twice on an update stock has already finished.
local function bindDrag(win)
    local screen = Device.screen
    local pending, live, nextSample, marker
    local queued = {}
    local function drain()
        local id = marker
        marker = nil
        if not id or id == screen.dont_wait_for_marker then return true end
        local result = screen:mech_wait_update_complete(id)
        if id == screen.marker then screen.dont_wait_for_marker = id end
        return result ~= -1
    end

    local function waitForOverlap(d)
        -- A notice may still be arriving or disappearing above the row.
        -- The driver stores its last request in physical coordinates.
        if not screen.marker or screen.marker == 0 or screen.marker == screen.dont_wait_for_marker then return end
        local data = rawget(screen, "update_data")
        if not data then return end
        local a = data.update_region
        local x, y, w, h = screen.bb:getPhysicalRect(d.x, d.y, d.w, d.h)
        if x < a.left+a.width and x+w > a.left and y < a.top+a.height and y+h > a.top then
            UI:waitForVSync()
        end
    end

    local function send(d, final, draw)
        -- The pinned framebuffer increments marker *before* SEND_UPDATE
        -- and reports failure only through debug. Observe just this call,
        -- forwarding writes to the screen without replacing its methods.
        local last, rejected = screen.marker, false
        local fb = setmetatable({
            debug = function(message, ...)
                if message == "MXCFB_SEND_UPDATE ioctl failed:" then
                    rejected = true
                    screen.dont_wait_for_marker = screen.marker
                end
                screen.debug(message, ...)
            end,
        }, { __index = screen, __newindex = screen })
        fb:mech_refresh(false, GL16, d.x, d.y, d.w, d.h, false)
        if rejected or screen.marker == last then return false end
        marker = screen.marker
        -- Stock dispatches its own queued updates immediately after us.
        local callbacks = UI._refresh_func_stack
        if final or UI._refresh_stack[1] or callbacks[#callbacks] ~= draw then return drain() end
        return true
    end

    function win:updateRow(key, final, rebuilding)
        local r = self.tracks[key]
        if not rebuilding then
            r.row:layout()
            r.value = r.field.get()
        end
        -- Merge only within this item. A lift replaces a queued sample.
        local job = queued[key]
        if job then
            job.final = job.final or final
            return
        end
        job = { final = final }
        queued[key] = job
        local function draw()
            queued[key] = nil
            if self.closed or self.suspended then return end
            if screenChanged(self) then
                self:refreshSoon()
                UI:nextTick(function()
                    if not self.closed and not self.suspended and not screenChanged(self) then
                        self:updateRow(key, true)
                    end
                end)
                return
            end
            local current = self.tracks[key]
            local d = sectionArea(self, current)
            drain()
            waitForOverlap(d)
            -- Recompose the notice above the new bar without requesting
            -- a second refresh or leaving a dirty window for the next frame.
            if UI:getTopmostVisibleWidget() ~= self then
                for widget in UI:topdown_widgets_iter() do
                    if widget == self then break end
                    if widget.covers_fullscreen then return end
                end
                local redraw = false
                for _, layer in ipairs(UI._window_stack) do
                    if layer.widget == self then redraw = true end
                    if redraw and not layer.widget.invisible then
                        UI:widgetRepaint(layer.widget, layer.x, layer.y)
                    end
                end
            else
                UI:widgetRepaint(current.row, self.dimen.x+current.x, self.dimen.y+current.top)
            end
            if screen.viewport or not screen.mech_refresh or not screen.mech_wait_update_complete
                    or screen:getMxcWaitForBypass() then return "ui", d end
            local retry = current.undrawn
            current.undrawn = not send(d, job.final, draw)
            if current.undrawn and not retry then
                -- One retry even if the finger stopped. A lasting failure
                -- waits for the next input rather than spinning.
                UI:nextTick(function()
                    if not self.closed and not self.suspended and self.tracks[key] == current
                            and current.undrawn then self:updateRow(key, job.final) end
                end)
            end
            if not job.final then nextSample = clock.now()+clock.ms(450) end
        end
        UI:setDirty(nil, draw)
    end
    local function sample()
        UI:unschedule(sample)
        local r = win.tracks[win.drag]
        if not r or win.closed or win.suspended then return end
        if win:interruptedDrag() then return win:refreshSoon() end
        if live == r.value and not r.undrawn then return end
        if nextSample and clock.now() < nextSample then
            UI:schedule(nextSample, sample)
        else
            win:updateRow(win.drag, false)
        end
    end
    function win:interruptedDrag()
        local r = self.tracks[self.drag]
        if not r then return false end
        local detector = Device.input.gesture_detector
        return topWindow() ~= self
            or screenChanged(self)
            or (detector and (detector.contact_count or 0) > 1)
            or r.field.get() ~= (live or r.value)
    end
    local function apply(final)
        local level = pending
        pending = nil
        local r = win.tracks[win.drag]
        if win.closed or not r then return end
        if win:interruptedDrag() then return win:refreshSoon() end
        r.field.set(level, true)
        live = r.field.get()
        if not final then sample() end
    end
    function win:stopDrag(rebuilding)
        UI:unschedule(sample)
        if pending then UI:unschedule(apply) end
        pending = nil
        drain()
        if self.drag and not self.closed and not self.suspended then
            self:updateRow(self.drag, true, rebuilding)
        end
        if self.drag then self.drag = false end
        self.moved, live, nextSample = false, nil, nil
    end
    function win:moveLight(level, pan)
        if pan then
            if not pending then
                local r = self.tracks[self.drag]
                if level == (live or r.value) and not r.undrawn then return end
                UI:nextTick(apply)
            end
            pending = level
        else
            -- Never replay an older pan after the exact lift or swipe.
            if pending then UI:unschedule(apply) end
            pending = level
            apply(true)
            self:stopDrag()
            self.drag = nil
        end
    end
end

-- Keep the key across redraws. A touch outside both rulers must not
-- acquire one later, even when a pan crosses it.
local function gesture(self, ev)
    if self.closed or self.suspended then return true end
    local kind = ev.ges
    local pan = kind == "pan" or kind == "hold_pan"
    local swipe = kind == "swipe" or kind == "multiswipe"
    -- The second contact starts with another ordinary touch. Do not let
    -- it transfer the drag or let a later pan pick a ruler back up.
    if kind == "cancel" or kind == "pan_cancel" or kind:match("^two_finger")
            or kind == "inward_pan" or kind == "outward_pan" or kind == "rotate"
            or kind == "pinch" or kind == "spread" or (kind == "touch" and self.drag) then
        self:stopDrag()
        self.drag = false
        return true
    elseif kind == "touch" then
        self.drag, self.moved = rulerAt(self, ev.pos) or false, false
    elseif kind == "tap" or pan or swipe or kind == "pan_release" or kind == "hold_release" then
        -- Some callers send only the pan or swipe. A swipe reports the
        -- contact point in pos and the final position in end_pos.
        if self.drag == nil and (pan or swipe or kind == "tap") then
            self.drag = rulerAt(self, ev.start_pos or ev.pos, not ev.start_pos and pan and ev.relative)
        end
        local r = self.tracks[self.drag]
        if kind == "hold_release" and not self.moved then r = nil end
        if r then
            if pan then self.moved = true end
            local pos = swipe and ev.end_pos or ev.pos
            self:moveLight(r.level(pos.x-self.dimen.x), pan)
            return true
        end
        if not pan then self.drag, self.moved = nil, nil end
    end
    return self.baseGesture(self, ev)
end

function Light.open(context, advanced, closed)
    local win
    context = context or {}
    local power = Device:getPowerDevice()
    local function changed()
        if win.closed then return end
        win:refresh()
        if context.onChanged then context.onChanged("screen") end
    end
    local function field(key, label, step, less, more, get, apply)
        local function active() return win and not win.closed end
        return { key = key, label = label, step = step, less = less, more = more, get = get,
            min = 0, max = 100, values = step == 10 and warmthSteps or nil, enabled = active,
            set = function(n, dragging)
                if not active() or n == get() or n < 0 or n > 100 or n%step ~= 0 then return end
                win.setting = true
                apply(n)
                win.setting = nil
                if not dragging then win:updateRow(key, true) end
            end }
    end
    local brightness = field("brightness", _("Brightness"), 1, "dim", "bright",
        function() return power:frontlightIntensity() end, function(n)
            -- setIntensityHW stops a running fade but not its queued start.
            -- At zero, keep PowerD's last nonzero level for the native toggle.
            if n == 0 or power.hw_intensity == 0 or power:frontlightIntensity() == 0 then
                if power._startRampUp then UI:unschedule(power._startRampUp) end
                if power._startRampDown then UI:unschedule(power._startRampDown) end
            end
            if n == 0 then
                power:setIntensityHW(power.fl_min)
                power:stateChanged()
            else
                power:setIntensity(n)
            end
            power:updateResumeFrontlightState()
        end)
    local warmth = field("warmth", _("Warmth"), 10, "cool", "warm",
        function() return power:frontlightWarmth() end, function(n) power:setWarmth(n) end)
    -- Several notices can describe one schedule step. Compare what the
    -- window shows after they settle, including the formatted time.
    local function refresh()
        if win.closed then return end
        local time, level = schedule(win.spec.host)
        if screenChanged(win)
                or time ~= win.nextTime or level ~= win.nextWarmth
                or brightness.get() ~= win.tracks.brightness.value
                or warmth.get() ~= win.tracks.warmth.value then
            win:refresh()
        end
    end
    local width = px(372)
    local screenWidth, edge = Device.screen:getWidth(), W.metrics("status").edge
    local innerLeft = nearestGrid(floor((screenWidth-width)/2)+edge)
    width = screenWidth-2*(innerLeft-edge)
    -- CloseDocument goes only to the reader's own modules.
    local host = context.ui
    if host and host.document and host.registerModule and not host.fern_light then
        local listener = require("ui/widget/eventlistener"):new{}
        function listener:onCloseDocument()
            if self.window then self.window:close() end
        end
        host:registerModule("fern_light", listener)
    end
    local listener = host and host.fern_light
    win = W.frame{ kind = "status", width = width, host = context.ui, buildBody = build,
        advanced = advanced, changed = changed, brightness = brightness, warmth = warmth,
        onClose = function()
            win:stopDrag()
            UI:unschedule(refresh)
            if listener and listener.window == win then listener.window = nil end
            if closed then closed() end
        end }
    bindDrag(win)
    if listener then listener.window = win end
    win.kind, win.context = "screen", context
    win.baseGesture, win.onGesture = win.onGesture, gesture
    function win:handOff()
        self.hand_off = true
        self:close()
    end
    -- The listening lock screen can cover a drag and switch the
    -- lamp without a notice. Recheck the levels when this window resurfaces.
    function win.changed()
        if win:interruptedDrag() then return true end
        if win.drag then return false end
        return screenChanged(win)
            or brightness.get() ~= win.tracks.brightness.value
            or warmth.get() ~= win.tracks.warmth.value
    end
    function win:onSuspend()
        self.suspended = true
        self:stopDrag()
        UI:unschedule(refresh)
    end
    function win:refreshSoon()
        if self.closed or self.suspended or self.setting then return end
        if self.drag then self:stopDrag() end
        UI:unschedule(refresh)
        UI:nextTick(refresh)
    end
    win.onFrontlightStateChanged = win.refreshSoon
    win.onAutoWarmthActivated = win.refreshSoon
    win.onAutoNightModeActivated = win.refreshSoon
    function win:onResume()
        self.suspended = nil
        self:refreshSoon()
    end
    UI:show(win)
    return win
end

-- Install at popup registration, before the first gesture. Only replace
-- the pinned forwarding method. The original remains for other devices.
function Light.install(open)
    if Device.model ~= "Kobo_monza" or not Device:hasNaturalLightMixer() then return false end
    local listener = require("device/devicelistener")
    local original = listener.onShowFlDialog
    if type(original) ~= "function" then return false end
    local info = debug.getinfo(original, "S")
    if not info.source:match("device/devicelistener%.lua$") or info.linedefined ~= 194
            or info.lastlinedefined ~= 196 then return false end
    function listener:onShowFlDialog()
        if not self.ui then return original(self) end
        open{ ui = self.ui }
    end
    return true
end

return Light
