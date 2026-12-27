-- Frontlight on the Libra Colour. The power device owns the saved levels,
-- wake state and mixer. Auto warmth owns its timers and Night mode rules.
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local W = package.loaded.fern_window or dofile(dir.."FernWindow.lua")
local N = package.loaded.fern_number or dofile(dir.."FernNumber.lua")
if type(W) ~= "table" or type(W.frame) ~= "function" or type(N) ~= "table"
        or type(N.edit) ~= "function" then return nil end
local Device = require("device")
local UI = require("ui/uimanager")
local Event = require("ui/event")
local datetime = require("datetime")
local _ = require("gettext")
local T = require("ffi/util").template
local floor, min, max = math.floor, math.min, math.max
local Light = {}

local function px(n)
    return floor(n * min(Device.screen:getWidth(), Device.screen:getHeight()) / 420 + 0.5)
end

-- The same stroke in device pixels on every symbol, including the page.
local rays = 'M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.4 1.4m11.2 11.2L19 19M5 19l1.4-1.4M17.6 6.4L19 5'
local page = '<rect x="4" y="1.5" width="16" height="21" rx="2"/><path d="M7.5 16h9m-9 3h6"/>'
local shapes = {
    dim = '<circle cx="12" cy="12" r="3"/><path d="'..rays..'"/>',
    sun = '<circle cx="12" cy="12" r="5"/><path d="'..rays..'"/>',
    cool = '<path d="M12 2v20M3.4 7l17.2 10M3.4 17 20.6 7M9.5 4 12 6.5 14.5 4M9.5 20 12 17.5 14.5 20M3.5 10.5 7 9.5 6 6M18 18 17 14.5 20.5 13.5M3.5 13.5 7 14.5 6 18M18 6 17 9.5 20.5 10.5"/>',
    warm = '<path d="M11 2c1 4 8 6.5 8 12a7 7 0 0 1-14 0c0-2 1-4 2.5-5.5.3 1.6 1.4 2.8 2.5 3.2C9 8 10 4 11 2ZM12 21q-5-2.6 0-7.5 5 4.9 0 7.5Z"/>',
    day = page..'<circle cx="12" cy="8.5" r="2.2"/><path d="M12 4v.5m0 8v.5M7.5 8.5H8m8 0h.5M9 5.5l.3.3m5.4 5.4.3.3m-6 0 .3-.3m5.4-5.4.3-.3"/>',
    night = page..'<path d="M16 10a4.2 4.2 0 1 1-5-5 3.8 3.8 0 0 0 5 5Z"/>',
    close = '<path d="M5 5l14 14M5 19 19 5"/>',
    next = '<path d="M9 5l7 7-7 7"/>',
}
local masks = {}
local function mask(name, size)
    local key = name..size
    if not masks[key] then
        -- Rasterize once, without temporary files. A white stroke on a
        -- black square is a grayscale coverage mask for the theme color.
        local svg = string.format([[<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">
            <rect width="24" height="24" fill="black"/>
            <g stroke="white" fill="none" stroke-width="%f" stroke-linecap="round" stroke-linejoin="round">%s</g></svg>]],
            24*px(1.6)/size, shapes[name])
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
    local n, key, size = field.get(), field.key, px(21)
    local value = n.."%"
    if n == 0 and key == "brightness" then value = _("Off").." · 0%" end
    local right = x+width
    local vw = px(111)
    local label = win:box(field.label, px(15), width-vw-px(4), { bold = true })
    label = win:limitText(label, px(44))
    local style = { align = "right", bold = true, fg = "accent" }
    local number = win:box(value, size, vw, style)
    -- Keep the normal line height when a translated Off needs smaller
    -- type, so the ruler stays put as the level crosses zero.
    local line = number:getSize().h - (number:getAllLineCount()-1)*number:getLineHeight()
    local fontSize = size
    while number:getAllLineCount() > 1 and fontSize > Device.screen:scaleBySize(8) do
        number:free()
        fontSize = fontSize-px(1)
        number = win:box(value, fontSize, vw, style)
    end
    local h = max(px(28), label:getSize().h, line)
    center(win, label, x, y, h)
    center(win, number, right-vw, y, h)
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
    -- the step targets start exactly where the percentage ends.
    local hitTop = valueTop+valueHeight
    local cy, button = y+px(24), px(44)
    for _, sign in ipairs({ -1, 1 }) do
        local bx = sign < 0 and x or right-button
        local to = n+sign*field.step
        if field.values then
            to = (sign < 0 and math.ceil(n/10)-1 or floor(n/10)+1)*10
        end
        icon(win, sign < 0 and field.less or field.more, size, bx+button/2, cy)
        win:target(key..(sign < 0 and "-minus" or "-plus"), bx, hitTop, button, button,
            function()
                if field.get() ~= n then return end
                -- The first step up from Off turns the light back on as it was.
                field.set(n == 0 and sign > 0 and field.last and field.last() or to)
            end, to >= 0 and to <= 100)
    end
    local start, length = x+px(48), width-2*px(48)
    local diameter, stroke, track = px(23), px(4), px(7)
    local thumb = floor((length-diameter)*n/100+0.5)
    local split = thumb+floor(diameter/2)
    win:rect(start, cy-floor(track/2), split, track, "accent")
    win:rect(start+split, cy-floor(track/2), length-split, track, "rule")
    win:rect(start+thumb, cy-floor(diameter/2), diameter, diameter, "ink", floor(diameter/2))
    local hole = diameter-2*stroke
    win:rect(start+thumb+stroke, cy-floor(hole/2), hole, hole, "paper", floor(hole/2))
    win.tracks[key] = { value = n, x = start, y = hitTop, w = length, h = px(48),
        apply = function(pos)
            local fraction = (pos-start-diameter/2)/(length-diameter)
            field.set(max(0, min(100, floor(fraction*100/field.step+0.5)*field.step)))
        end }
    return y+px(48)
end

local function build(win, left, top, inner, m)
    local s = win.spec
    local x, width = left+px(2), inner-2*px(2)
    local right, button = x+width, px(44)
    local title = win:box(_("Frontlight"), px(18), width-px(87), { bold = true })
    title = win:limitText(title, px(39))
    local h = max(px(55), title:getSize().h+px(16))
    icon(win, "sun", px(23), x+px(11.5), top+h/2, "accent")
    center(win, title, x+px(33), top, h)
    icon(win, "close", px(18), right-button/2, top+h/2)
    win:target("close", right-button, top+(h-button)/2, button, button, function() win:onBack() end)
    local y = top+h
    win:rect(x, y-m.line, width, m.line, "rule")
    win.tracks = {}
    y = ruler(win, x, y+px(16), width, s.brightness)+px(8)
    win:rect(x, y, width, m.line, "rule")
    y = ruler(win, x, y+m.line+px(8), width, s.warmth)+px(8)
    local time, warmth = schedule(s.host)
    if time then
        win:rect(x, y, width, m.line, "rule")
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
    return y+h-top
end

local function rulerAt(win, pos, relative)
    local x, y = pos.x-win.dimen.x, pos.y-win.dimen.y
    if relative then x, y = x-relative.x, y-relative.y end
    for key, r in pairs(win.tracks) do
        if x >= r.x and x < r.x+r.w and y >= r.y and y < r.y+r.h then return key end
    end
end

-- Keep the key across redraws. A touch outside both rulers must not
-- acquire one later, even when a pan crosses it.
local function gesture(self, ev)
    if self.closed then return true end
    local kind = ev.ges
    local pan = kind == "pan" or kind == "hold_pan"
    local swipe = kind == "swipe" or kind == "multiswipe"
    if kind == "touch" then
        self.drag, self.moved = rulerAt(self, ev.pos) or false, false
    elseif kind == "tap" or pan or swipe or kind == "pan_release" or kind == "hold_release" then
        -- Some callers send only the pan or swipe. A swipe reports the
        -- contact point in pos and the final position in end_pos.
        if self.drag == nil and (pan or swipe or kind == "tap") then
            self.drag = rulerAt(self, ev.start_pos or ev.pos, not ev.start_pos and pan and ev.relative)
        end
        local r = self.tracks[self.drag]
        if kind == "hold_release" and not self.moved then r = nil end
        if pan then self.moved = true else self.drag, self.moved = nil, nil end
        if r then
            local pos = swipe and ev.end_pos or ev.pos
            r.apply(pos.x-self.dimen.x)
            return true
        end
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
            set = function(n)
                if not active() or n == get() or n < 0 or n > 100 or n%step ~= 0 then return end
                win.setting = true
                apply(n)
                win.setting = nil
                changed()
            end }
    end
    local brightness = field("brightness", _("Brightness"), 1, "dim", "sun",
        function() return power:frontlightIntensity() end, function(n)
            -- Off keeps the last nonzero level for the native toggle and wake.
            if n == 0 then power:turnOffFrontlight() else power:setIntensity(n) end
            power:updateResumeFrontlightState()
        end)
    brightness.last = function() return max(1, power.fl_intensity or 1) end
    local warmth = field("warmth", _("Warmth"), 10, "cool", "warm",
        function() return power:frontlightWarmth() end, function(n) power:setWarmth(n) end)
    -- Several notices can describe one schedule step. Compare what the
    -- window shows after they settle, including the formatted time.
    local function refresh()
        if win.closed then return end
        local time, level = schedule(win.spec.host)
        if time ~= win.nextTime or level ~= win.nextWarmth
                or brightness.get() ~= win.tracks.brightness.value
                or warmth.get() ~= win.tracks.warmth.value
                or G_reader_settings:isTrue("night_mode") ~= win.night then
            win:refresh()
        end
    end
    win = W.frame{ kind = "status", width = px(372), host = context.ui, buildBody = build,
        advanced = advanced, changed = changed, brightness = brightness, warmth = warmth,
        onClose = function()
            UI:unschedule(refresh)
            if closed then closed() end
        end }
    win.kind, win.context = "screen", context
    win.baseGesture, win.onGesture = win.onGesture, gesture
    function win:handOff()
        self.hand_off = true
        self:close()
    end
    function win:refreshSoon()
        if self.closed or self.setting then return end
        UI:unschedule(refresh)
        UI:nextTick(refresh)
    end
    win.onFrontlightStateChanged = win.refreshSoon
    win.onAutoWarmthActivated = win.refreshSoon
    win.onAutoNightModeActivated = win.refreshSoon
    win.onResume = win.refreshSoon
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
