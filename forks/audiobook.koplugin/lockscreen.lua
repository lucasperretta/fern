--[[--
The listening lock screen (R75 12.3).

While narration plays, a short press of the power button locks the Kobo
instead of putting it to sleep, and another short press unlocks it. Closing
the sleep cover locks it too, and opening the cover unlocks it. A long
press still reaches KOReader's own power-off hold. When narration isn't
playing, the power button and the cover behave exactly as before.

Locked:
  * the light starts off; the sun toggles it until cover close, unlock or sleep;
  * the screen shows the book's cover large, a small clock and battery at
    the top, and the bottom player in lock-screen mode (no ⌄, always
    expanded; playerbar.lua). Without a cover the screen is black, also in
    Light mode;
  * taps on the sun and bar controls work, every other touch is ignored; the
    page buttons and the speaker's buttons keep working;
  * it is not a real sleep: KOReader's automatic sleep and standby are held
    off, and the paused-sleep timers (pausedsleep.lua) run instead;
  * the book keeps advancing underneath without drawing: refreshes meant
    for the page are dropped while the listening lock screen covers it (narration,
    the highlight state and the position keep moving).

E-ink: locking is one full refresh to the listening lock screen; unlocking is one
full refresh to the page, with the current sentence on it. In between only
the bar's own regional refreshes and the clock's once a minute. A sheet
left open over the book (the chapter list, the Playback speed sheet, a menu) closes
on unlock, so that refresh shows the page; a dialog holding typed text and
its keyboard stay.

Never persisted: every hold (light off, automatic sleep, standby, the
refresh filter, the USB-storage hold) lives in memory only, so a crash or a
restart can never leave the Kobo with the light off or unable to sleep.

Any real sleep while locked (the paused-sleep timers, the sleep timer's
"suspend device") ends the lock quietly at the Suspend event, under the
sleep screen, so the wake shows the book page and never the listening lock screen.

The plugin calls:
  LockScreen.install(plugin) / LockScreen.uninstall(plugin)
  LockScreen.onCoverClosed(plugin) / LockScreen.onCoverOpened(plugin)
    -> true when the listening lock screen took the cover event
And for tests and the Kobo check:
  LockScreen.isLocked(), LockScreen.lock(plugin, by), LockScreen.unlock(reason)

@module koplugin.audiobook.lockscreen
--]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local Screen = Device.screen

local floor, max, min = math.floor, math.max, math.min

local LockScreen = {
    --- The mock (D2, frames 2 and 3) in its CSS px; the mock's 632 px wide
    --- screen is the device's short side (as playerbar.lua scales).
    DP = {
        top_pad = 16, side_pad = 24, top_row = 20, top_font = 14,
        bat_w = 26, bat_h = 13, bat_gap = 6,
        cover_top = 60, cover_w = 350, cover_gap = 52, cover_border = 1,
    },
    palette = {
        muted = { 0x52, 0x58, 0x49 },
        cover_edge = { 0x9a, 0x99, 0x8f },
        charging = { 0x17, 0x63, 0x43 },
    },
    --- The unlock waits this long when the page must first go back to the
    --- narrated sentence (returnToNarration repaints its highlight at 0.3 s
    --- and checks it at 0.35 s), so the page shows once, settled. A try that
    --- fails or doesn't land is followed by the next one (see REFOCUS).
    REFOCUS_DELAY = 0.45,
}

--- Overridable in host tests.
LockScreen.deps = {
    now = function() return os.time() end,
    clockText = function(t)
        local ok, text = pcall(function()
            local datetime = require("datetime")
            return datetime.secondsToHour(t, G_reader_settings:isTrue("twelve_hour_clock"))
        end)
        if ok and type(text) == "string" then return text end
        return os.date("%H:%M", t)
    end,
    pluginShare = function()
        local ok, share = pcall(require, "pluginshare")
        return ok and type(share) == "table" and share or nil
    end,
    pausedSleep = function() return package.loaded["audiobook_pausedsleep"] end,
    --- The book's cover (a custom cover first, as KOReader's book info
    --- does), else the audio's own cover file. A new blitbuffer, or nil.
    coverImage = function(plugin, player)
        local doc = plugin.ui and plugin.ui.document
        if doc then
            local ok, BookInfo = pcall(require, "apps/filemanager/filemanagerbookinfo")
            if ok and BookInfo and BookInfo.getCoverImage then
                local got, bb = pcall(BookInfo.getCoverImage, BookInfo, doc)
                if got and bb then return bb end
            end
        end
        local path = player and player.cover_image_path
        if type(path) == "string" and path ~= "" then
            local ok, bb = pcall(function()
                return require("ui/renderimage"):renderImageFile(path, false)
            end)
            if ok and bb then return bb end
        end
        return nil
    end,
}

-- One listening lock screen for the whole run (one screen, one player).
local owners = {}    -- plugin instances that installed the power hook
local hooks = {}     -- the event handlers we replaced, and ours
local S = nil        -- the current lock, or nil

local U = 2
local function px(n) return floor(n * U + 0.5) end
local function fontSize(n)
    local k = Screen:scaleBySize(1000) / 1000
    return n * U / k - 0.001
end
local function luma(c) return floor(0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3] + 0.5) end

local function windowIndex(widget)
    local stack = UIManager._window_stack
    if type(stack) ~= "table" or widget == nil then return nil end
    for i = #stack, 1, -1 do
        if stack[i].widget == widget then return i end
    end
end

local function powerd()
    local ok, p = pcall(Device.getPowerDevice, Device)
    return ok and p or nil
end

local function hasFrontlight()
    return Device.hasFrontlight and Device:hasFrontlight() and true or false
end

-- Kobo's toggle ramps asynchronously. Suspend can cancel it halfway, and a
-- second tap can miss a pending first step. Set only the hardware level,
-- keeping the saved intensity, warmth and wake state intact.
local function setLockLight(p, on)
    if on == nil then on = not p:isFrontlightOn() end
    if Device:isKobo() and p.setIntensityHW then
        -- setIntensityHW stops running ramps, but not starts queued for next tick.
        if p._startRampUp then UIManager:unschedule(p._startRampUp) end
        if p._startRampDown then UIManager:unschedule(p._startRampDown) end
        p:setIntensityHW(on and p.fl_intensity or p.fl_min)
    elseif on then
        p:turnOnFrontlight()
    else
        p:turnOffFrontlight()
    end
end

-- ── Who can lock ────────────────────────────────────────────────────────

--- The narration player of `plugin` when its narration plays and the bottom
--- player can open on the listening lock screen, else nil. Text-to-speech
--- keeps the normal power button and sleep cover behavior.
local function lockablePlayer(plugin)
    if not (plugin and plugin._init_ok) then return nil end
    local ms = plugin.media_sync
    if not (ms and ms.isPlaying) then return nil end
    local ok, playing = pcall(ms.isPlaying, ms)
    if not (ok and playing) then return nil end
    local p = ms.playback_bar
    if not (p and p.visible and not p.tts_mode and p.setLockScreenMode and p.getTallBar) then return nil end
    if not p:getTallBar() then return nil end
    if not windowIndex(p) then return nil end
    return p
end

local function lockableOwner()
    for plugin in pairs(owners) do
        if lockablePlayer(plugin) then return plugin end
    end
end

function LockScreen.isLocked()
    return S ~= nil
end

function LockScreen.state() return S end

-- How the last browsed-away unlock ended: true (back on the narrated
-- sentence), false (no way back: shown as browsed away), nil (no refocus).
local last_refocus = nil
function LockScreen.lastRefocus() return last_refocus end

-- ── The window ──────────────────────────────────────────────────────────
-- A screen-sized window under the player: paper, the clock and battery row,
-- the cover. Only the sun takes taps here; page keys go on to the reader.

local function loadHardcover()
    local ok, hardcover = pcall(function()
        local patches = require("datastorage"):getPatchesDir()
        return dofile(patches .. "/FernHardcover.lua")
    end)
    if ok and type(hardcover) == "table" and type(hardcover.depth) == "function"
            and type(hardcover.back) == "function" and type(hardcover.front) == "function" then
        return hardcover
    end
end

local LockWindow = {
    name = "audiobook_lock_screen",
    covers_fullscreen = true,
}
LockWindow.__index = LockWindow

function LockWindow.new(o)
    o = setmetatable(o, LockWindow)
    o.hardcover = o.cover_bb and G_reader_settings:nilOrTrue("library_hardcover") and loadHardcover()
    o:layout()
    return o
end

function LockWindow:getSize()
    return Geom:new{ w = self.dimen.w, h = self.dimen.h }
end

function LockWindow:layout()
    local w, h = Screen:getWidth(), Screen:getHeight()
    U = min(w, h) / 632
    local D = LockScreen.DP
    self.dimen = Geom:new{ x = 0, y = 0, w = w, h = h }
    local row_y, row_h = px(D.top_pad), px(D.top_row)
    self.top_row = { x = px(D.side_pad), y = row_y, w = w - 2 * px(D.side_pad), h = row_h }
    if hasFrontlight() then
        self.light = { x = floor(w / 2), y = row_y + floor(row_h / 2), radius = px(20.5) }
    end
    -- The bar's height decides the cover's room.
    local bar_h = 0
    local player = self.player
    local bar = player and player.getTallBar and player:getTallBar()
    if bar and bar.getSize then bar_h = bar:getSize().h end
    local top = px(D.cover_top)
    local bottom = h - bar_h - px(D.cover_gap)
    self.cover_box = { x = floor((w - px(D.cover_w)) / 2), y = top, w = px(D.cover_w), h = max(0, bottom - top) }
    self:_fitCover()
    self:_layoutTop()
    -- Nothing to show but the controls: black, as Night mode shows them. The bar reads it too.
    self.dark = not self.cover_rect and bar and bar.paintDark or nil
    if player then player.lock_screen_dark = self.dark ~= nil end
end

function LockWindow:_freeScaledCover()
    -- KOReader returns the source itself when its size already matches.
    if self._scaled and not rawequal(self._scaled, self.cover_bb) then self._scaled:free() end
    self._scaled = nil
end

--- Fit the artwork and its binding or square border inside the same box.
function LockWindow:_fitCover()
    local box = self.cover_box
    self.cover_rect = nil
    self:_freeScaledCover()
    local bb = self.cover_bb
    if not (bb and bb.getWidth and box.w > 0 and box.h > 0) then return end
    local cw, ch = bb:getWidth(), bb:getHeight()
    if not (cw and ch and cw > 0 and ch > 0) then return end
    local scale = min(box.w / cw, box.h / ch)
    local dx, dy, edge = 0, 0, 0
    if self.hardcover then dx, dy = self.hardcover.depth(cw * scale, ch * scale) end
    if dx <= 0 or dy <= 0 then
        dx, dy = 0, 0
        edge = min(px(LockScreen.DP.cover_border), floor((min(box.w, box.h) - 1) / 2))
    end
    scale = min((box.w - dx - 2 * edge) / cw, (box.h - dy - 2 * edge) / ch)
    local w, h = max(1, floor(cw * scale + 0.5)), max(1, floor(ch * scale + 0.5))
    local ok, scaled = pcall(function()
        local RenderImage = require("ui/renderimage")
        return RenderImage:scaleBlitBuffer(bb, w, h, false)
    end)
    if ok and scaled then
        self._scaled = scaled
        self.cover_rect = {
            x = box.x + floor((box.w - w - dx) / 2), y = box.y + dy + edge, w = w, h = h,
            dx = dx, dy = dy, edge = edge,
        }
    else
        logger.warn("LockScreen: cannot scale the cover", scaled)
    end
end

function LockWindow:_clockText()
    return LockScreen.deps.clockText(LockScreen.deps.now())
end

function LockWindow:_battery()
    local p = powerd()
    if not p then return nil, false end
    local ok, level = pcall(p.getCapacity, p)
    local charging = false
    if p.isCharging then
        local got, c = pcall(p.isCharging, p)
        charging = got and c and true or false
    end
    level = ok and tonumber(level) or nil
    return level, charging
end

local function text(str, size, color)
    local TextWidget = require("ui/widget/textwidget")
    return TextWidget:new{
        text = str, face = Font:getFace("cfont", fontSize(size)),
        fgcolor = color or Blitbuffer.COLOR_BLACK,
    }
end

--- The clock on the left and "72% ▭" on the right, each with its own rect
--- (a minute's refresh covers only what changed).
function LockWindow:_layoutTop()
    local D = LockScreen.DP
    local muted = Blitbuffer.Color8(luma(LockScreen.palette.muted))
    local row = self.top_row
    self._clock_str = self:_clockText()
    if self._clock then self._clock:free() end
    self._clock = text(self._clock_str, D.top_font, muted)
    local cs = self._clock:getSize()
    -- Room for the widest clock, so a refresh covers any old text.
    self.clock_rect = { x = row.x, y = row.y, w = max(cs.w, px(80)), h = row.h }

    local level, charging = self:_battery()
    self._bat_level, self._bat_charging = level, charging
    if self._bat_text then self._bat_text:free() end
    self._bat_text = text(level and string.format("%d%%", level) or "", D.top_font, muted)
    local bw, bh = px(D.bat_w), px(D.bat_h)
    local tw = self._bat_text:getSize().w
    local w = max(tw, px(44)) + px(D.bat_gap) + bw
    self.battery_rect = { x = row.x + row.w - w, y = row.y, w = w, h = row.h }
    self._bat_icon = { x = row.x + row.w - bw, y = row.y + floor((row.h - bh) / 2), w = bw, h = bh }
end

function LockWindow:_paper()
    local p = self.player
    if p and p._getThemeBackground and not self.dark then -- black is black on any page color
        local ok, c = pcall(p._getThemeBackground, p)
        if ok and c then return c end
    end
    return Blitbuffer.COLOR_WHITE
end

local function paintColor(bb, x, y, w, h, c)
    if w <= 0 or h <= 0 then return end
    local color = Screen.isColorEnabled and Screen:isColorEnabled() and bb.paintRectRGB32
    if color then
        bb:paintRectRGB32(x, y, w, h, Blitbuffer.ColorRGB32(c[1], c[2], c[3], 0xFF))
    else
        bb:paintRect(x, y, w, h, Blitbuffer.Color8(luma(c)))
    end
end

function LockWindow:_paintBattery(bb)
    local r, icon = self.battery_rect, self._bat_icon
    local muted = LockScreen.palette.muted
    local ts = self._bat_text:getSize()
    self._bat_text:paintTo(bb, icon.x - px(LockScreen.DP.bat_gap) - ts.w, r.y + floor((r.h - ts.h) / 2))
    -- The mock's icon: a 22 x 12 body, a 2 x 5 nub, the fill inside.
    local s = icon.w / 26
    local line = max(1, floor(s + 0.5))
    local bw, bh = floor(22.5 * s), icon.h
    bb:paintBorder(icon.x, icon.y, bw, bh, line, Blitbuffer.Color8(luma(muted)), floor(2.5 * s))
    paintColor(bb, icon.x + bw, icon.y + floor(3.5 * s), floor(2 * s + 0.5), floor(5 * s + 0.5), muted)
    local level = self._bat_level
    if level then
        local inner = bw - floor(4 * s)
        local fw = floor(inner * max(0, min(100, level)) / 100 + 0.5)
        paintColor(bb, icon.x + floor(2 * s), icon.y + floor(2 * s), fw, bh - floor(4 * s),
            self._bat_charging and LockScreen.palette.charging or muted)
    end
end

function LockWindow:_paintLight(bb)
    local light = self.light
    local radius, half = light.radius, px(13)
    local x, y, side = light.x - radius, light.y - radius, 2 * radius
    if Screen.isColorEnabled and Screen:isColorEnabled() then
        bb:paintRoundedRectRGB32(x, y, side, side, Blitbuffer.ColorRGB32(240, 245, 240, 255), radius)
        bb:paintBorderRGB32(x, y, side, side, px(1), Blitbuffer.ColorRGB32(126, 151, 135, 255), radius, true)
    else
        bb:paintRoundedRect(x, y, side, side, Blitbuffer.Color8(242), radius)
        bb:paintBorder(x, y, side, side, px(1), Blitbuffer.Color8(144), radius, true)
    end
    local icon = require("ui/widget/iconwidget"):new{
        icon = "lucide-fine/light_mode", width = 2 * half, height = 2 * half, alpha = true,
    }
    icon:paintTo(bb, light.x - half, light.y - half)
    icon:free()
end

function LockWindow:paintTo(bb, x, y)
    -- A rotation: lay out again for the new screen.
    if Screen:getWidth() ~= self.dimen.w or Screen:getHeight() ~= self.dimen.h then self:layout() end
    if self.dark and not Screen.night_mode then
        self.dark(bb, x, y, self.dimen.w, self.dimen.h, function(layer) self:_paint(layer, 0, 0) end)
    else
        self:_paint(bb, x, y)
    end
end

function LockWindow:_paint(bb, x, y)
    local d = self.dimen
    bb:paintRect(x, y, d.w, d.h, self:_paper())
    -- Clock and battery.
    local cr = self.clock_rect
    local cs = self._clock:getSize()
    self._clock:paintTo(bb, cr.x, cr.y + floor((cr.h - cs.h) / 2))
    self:_paintBattery(bb)
    if self.light then self:_paintLight(bb) end
    local r = self.cover_rect
    if r then
        local hardcover = r.dx > 0 and self.hardcover
        if hardcover then hardcover.back(bb, r.x, r.y, r.w, r.h, r.dx, r.dy) end
        bb:blitFrom(self._scaled, r.x, r.y, 0, 0, r.w, r.h)
        if hardcover then
            hardcover.front(bb, r.x, r.y, r.w, r.h, r.dx, r.dy)
        elseif r.edge > 0 then
            local edge = r.edge
            bb:paintBorder(r.x - edge, r.y - edge, r.w + 2 * edge, r.h + 2 * edge, edge,
                Blitbuffer.Color8(luma(LockScreen.palette.cover_edge)))
        end
    end
    self.painted = d
end

--- Once a minute: the clock, and the battery when it changed. Each repaints
--- only its own rectangle. Returns how many rectangles it repainted.
function LockWindow:tick()
    local old_clock, old_bat = self.clock_rect, self.battery_rect
    local clock = self:_clockText()
    local level, charging = self:_battery()
    local clock_changed = clock ~= self._clock_str
    local bat_changed = level ~= self._bat_level or charging ~= self._bat_charging
    if not (clock_changed or bat_changed) then return 0 end
    self:_layoutTop()
    local regions = {}
    if clock_changed then
        regions[#regions + 1] = Geom:new{ x = old_clock.x, y = old_clock.y,
            w = max(old_clock.w, self.clock_rect.w), h = old_clock.h }
    end
    if bat_changed then
        local new = self.battery_rect
        local x = min(old_bat.x, new.x)
        regions[#regions + 1] = Geom:new{ x = x, y = old_bat.y,
            w = max(old_bat.x + old_bat.w, new.x + new.w) - x, h = old_bat.h }
    end
    for _, r in ipairs(regions) do
        UIManager:setDirty(self, function() return "ui", r end)
    end
    return #regions
end

--- The battery right now (a charger plugged in or out).
function LockWindow:updateBattery()
    local level, charging = self:_battery()
    if level == self._bat_level and charging == self._bat_charging then return false end
    local old = self.battery_rect
    self:_layoutTop()
    local new = self.battery_rect
    local x = min(old.x, new.x)
    local r = Geom:new{ x = x, y = old.y, w = max(old.x + old.w, new.x + new.w) - x, h = old.h }
    UIManager:setDirty(self, function() return "ui", r end)
    return true
end

local PAGE_KEYS = { RPgFwd = true, RPgBack = true, LPgFwd = true, LPgBack = true }

function LockWindow:handleEvent(event)
    local handler = event and event.handler
    if handler == "onGesture" then
        local ges = event.args and event.args[1]
        local pos = ges and ges.ges == "tap" and ges.pos
        local light = self.light
        if light and pos and pos.x and pos.y and S and S.win == self and not S.unlocking
                and not S.cover_closed and not S.closing and S.light_was_on ~= nil
                and (pos.x - light.x)^2 + (pos.y - light.y)^2 < light.radius^2 then
            local p = powerd()
            if p then pcall(setLockLight, p) end
        end
        return true
    end
    if handler == "onKeyPress" or handler == "onKeyRepeat" or handler == "onKeyRelease" then
        local key = event.args and event.args[1]
        local ui = self.plugin and self.plugin.ui
        if type(key) == "table" and ui and ui.handleEvent then
            for name in pairs(PAGE_KEYS) do
                if key[name] then
                    -- What a page key does today: the reader turns the page
                    -- (it draws nothing while the listening lock screen covers it).
                    ui:handleEvent(event)
                    return true
                end
            end
        end
        return true
    end
    if handler == "onSuspend" then
        LockScreen._onSuspend()
        return false
    end
    if handler == "onCloseWidget" then
        -- Closed by someone else (KOReader exiting, a reader close).
        if S and S.win == self and not S.closing then LockScreen.unlock("window closed", { window_gone = true }) end
        return false
    end
    return false
end

function LockWindow:free()
    self:_freeScaledCover()
    self.cover_rect = nil
    if self.cover_bb and self.cover_bb.free then self.cover_bb:free() end
    self.cover_bb = nil
    if self.player then self.player.lock_screen_dark = nil end
    if self._clock then self._clock:free(); self._clock = nil end
    if self._bat_text then self._bat_text:free(); self._bat_text = nil end
end

LockScreen.LockWindow = LockWindow

-- ── Refresh filter ──────────────────────────────────────────────────────
-- While locked the reader under the listening lock screen keeps changing (page
-- turns, the highlight, the footer clock). UIManager never paints a window
-- under one that covers the screen, but it still sends their refreshes to
-- the panel. Those are dropped here; the reader stays marked dirty, so the
-- unlock repaints it once. The listening lock screen, the player and anything above
-- them (the Playback speed sheet, the chapter list, toasts) refresh as usual.

local function filteredSetDirty(um, widget, refreshtype, region, dither)
    local orig = hooks.setDirty
    if not (S and S.filter) then return orig(um, widget, refreshtype, region, dither) end
    if S.quiet then return end -- ending under the sleep screen: nothing to show
    local idx = windowIndex(S.win)
    if not idx then return orig(um, widget, refreshtype, region, dither) end
    -- A rotation: the whole screen is laid out again, once.
    local rotation = Screen.getRotationMode and Screen:getRotationMode()
    if rotation ~= S.rotation then
        S.rotation = rotation
        if S.win then S.win:layout() end
        return orig(um, widget, refreshtype, region, dither)
    end
    LockScreen._checkPlayer()
    if widget == "all" then
        if type(refreshtype) == "function" or region then
            -- A bounded refresh (the player's form change): repaint what is
            -- on screen, never the covered reader.
            local stack = UIManager._window_stack
            for i = idx, #stack do orig(um, stack[i].widget) end
            return orig(um, nil, refreshtype, region, dither)
        end
        S.dropped = (S.dropped or 0) + 1
        return
    end
    if widget ~= nil then
        local wi = windowIndex(widget)
        if wi and wi < idx then
            orig(um, widget)
            S.dropped = (S.dropped or 0) + 1
            return
        end
    end
    return orig(um, widget, refreshtype, region, dither)
end

local function installFilter()
    if UIManager.setDirty ~= filteredSetDirty then
        hooks.setDirty = UIManager.setDirty
        UIManager.setDirty = filteredSetDirty
    end
    S.filter = true
end

local function removeFilter()
    if S then S.filter = false end
    -- Someone wrapped it after us: leave theirs; ours passes through.
    if UIManager.setDirty == filteredSetDirty and hooks.setDirty then
        UIManager.setDirty = hooks.setDirty
        hooks.setDirty = nil
    end
end

-- ── USB while locked ────────────────────────────────────────────────────
-- A cable plugged in while locked would offer USB storage in a popup over
-- the dark listening lock screen, where a pocket tap could accept it (and close
-- Fern). While locked the plug events only do their charging part, as they
-- do over KOReader's sleep screen.

local function wrapUsb(name)
    local handlers = UIManager.event_handlers
    local orig = handlers and handlers[name]
    if not orig then return end
    local function locked(...)
        if S then
            local was = Device.screen_saver_lock
            Device.screen_saver_lock = true
            local ok, err = pcall(orig, ...)
            Device.screen_saver_lock = was
            if not ok then logger.warn("LockScreen:", name, err) end
            if S and S.win then S.win:updateBattery() end
            return
        end
        return orig(...)
    end
    S.usb = S.usb or {}
    S.usb[name] = { orig = orig, ours = locked }
    handlers[name] = locked
end

local function unwrapUsb(state)
    local handlers = UIManager.event_handlers
    for name, h in pairs(state.usb or {}) do
        if handlers and handlers[name] == h.ours then handlers[name] = h.orig end
    end
    state.usb = nil
end

-- ── Lock and unlock ─────────────────────────────────────────────────────

local function scheduleClock()
    if not S then return end
    local t = LockScreen.deps.now()
    local sec = tonumber(os.date("%S", t)) or 0
    UIManager:scheduleIn(60 - sec + 0.05, S.clock_task)
end

--- Put the lock window above every window but toasts, and the player right
--- above it: a sheet or menu that was open stays under the listening lock screen
--- until the unlock. Remembers where the player was.
local function stackLockScreen(state, win)
    local stack = UIManager._window_stack
    local pidx = windowIndex(state.player)
    local entry = table.remove(stack, pidx)
    state.player_above = pidx > 1 and stack[pidx - 1].widget or nil
    local top = #stack
    while top > 0 and stack[top].widget.toast do top = top - 1 end
    table.insert(stack, top + 1, { x = 0, y = 0, widget = win })
    table.insert(stack, top + 2, entry)
end

--- Put the player back where it was (above the same window), if it moved.
local function restackPlayer(state)
    local stack = UIManager._window_stack
    local pidx = windowIndex(state.player)
    if not pidx then return end
    local above = state.player_above
    local aidx = above and windowIndex(above)
    if not aidx or aidx == pidx - 1 then return end
    local entry = table.remove(stack, pidx)
    aidx = windowIndex(above)
    table.insert(stack, aidx + 1, entry)
end

--- Undo every hold. `opts.quiet` or `opts.sleep_draw`: no light (the device
--- is going to sleep; its wake restores the light).
local function release(state, opts)
    opts = opts or {}
    if state.clock_task then UIManager:unschedule(state.clock_task) end
    if state.timers then
        local PS = LockScreen.deps.pausedSleep()
        if PS and PS.stop then pcall(PS.stop, opts.reason or "unlock") end
        state.timers = nil
    end
    unwrapUsb(state)
    if state.share then
        state.share.pause_auto_suspend = state.prev_pause
        state.share = nil
    end
    if state.standby then
        state.standby = nil
        pcall(UIManager.allowStandby, UIManager)
    end
    local p = hasFrontlight() and powerd() or nil
    if p and state.light_was_on ~= nil then
        p.fl_was_on = state.light_was_on
        -- Not while KOReader powers off (the long press): the light stays
        -- off; fl_was_on lets its save keep the user's light for the boot.
        local on = state.light_was_on and not (opts.quiet or opts.sleep_draw or UIManager._entered_poweroff_stage)
        pcall(setLockLight, p, on)
        state.light_was_on = nil
    end
    -- Activity now: KOReader's automatic sleep counts from the unlock.
    if not (opts.quiet or opts.sleep_draw) and UIManager.event_hook and UIManager.event_hook.execute then
        pcall(UIManager.event_hook.execute, UIManager.event_hook, "InputEvent")
    end
end

--- A dialog holding typed text, or its keyboard: never closed for the user.
local function holdsInput(w)
    return w._input_widget ~= nil or w.name == "VirtualKeyboard"
end

--- Close the sheets over the book (the chapter list, the Playback speed sheet, a
--- menu, opened before the lock or from the listening lock screen), so the unlock
--- shows the page and the wake after a real sleep too. Their own closers go
--- first: they clear the references they keep. Returns how many closed.
local function closeSheets(state)
    local plugin, player = state.plugin, state.player
    local reader = plugin and plugin.ui
    if not windowIndex(reader) then return 0 end
    local ms = plugin.media_sync
    if ms and ms._chapter_menu_window and ms._closeModalMenu then pcall(ms._closeModalMenu, ms) end
    if player and player._speed_dialog then
        local dialog = player._speed_dialog
        player._speed_dialog = nil
        pcall(UIManager.close, UIManager, dialog)
    end
    if player and player._speed_dial and player._closeSpeedDial then pcall(player._closeSpeedDial, player) end
    local stack = UIManager._window_stack
    local sheets = {}
    for i = windowIndex(reader) + 1, #stack do
        local w = stack[i].widget
        -- KOReader's sleep screen (a sleep ends the lock under it), and
        -- whatever is above it, stay.
        if w.name == "ScreenSaver" or w.name == "ScreenSaverLock" then break end
        if w ~= state.win and w ~= player and not w.toast and not holdsInput(w) then sheets[#sheets + 1] = w end
    end
    for i = #sheets, 1, -1 do
        if windowIndex(sheets[i]) then pcall(UIManager.close, UIManager, sheets[i]) end
    end
    return #sheets
end

--- End the lock. opts.quiet: going to sleep (nothing drawn, light left to
--- the wake). opts.no_draw: the reader is closing (light back, nothing
--- drawn: the next screen draws itself). opts.window_gone: the window was
--- already closed by someone else.
local function reveal(state, opts)
    opts = opts or {}
    if S ~= state then return end
    state.closing = true
    local quiet = opts.quiet
    if quiet or opts.no_draw then state.quiet = true end
    -- The unlock and any wake show the page, not a sheet left over it. Not
    -- when the reader is closing, KOReader took the window away, or the
    -- lock never finished (the stock sleep follows, as before).
    if not (opts.no_draw or opts.window_gone or opts.keep_sheets) then
        local ok, n = pcall(closeSheets, state)
        if not ok then logger.warn("LockScreen: closing sheets", n) end
    end
    -- The player back to the form it had (the filter keeps this off the
    -- screen when quiet; else it merges into the unlock's full refresh).
    local player = state.player
    if player and player.setLockScreenMode then
        local ok, err = pcall(player.setLockScreenMode, player, false)
        if not ok then logger.warn("LockScreen: player mode", err) end
    end
    pcall(restackPlayer, state)
    removeFilter()
    S = nil
    release(state, opts)
    local win = state.win
    if win then
        local idx = not opts.window_gone and windowIndex(win)
        if idx then
            if quiet or opts.no_draw then
                -- Under the sleep screen, or a reader that is closing:
                -- leave quietly, with no repaint and no refresh.
                table.remove(UIManager._window_stack, idx)
            else
                -- One full refresh to the page.
                UIManager:close(win, "full")
            end
        end
        win:free()
    end
    logger.info("LockScreen: unlocked", opts.reason or "")
end

local function doLock(state, plugin)
    local player = state.player
    -- Light off, the user's level kept for the unlock and for any wake.
    local p = hasFrontlight() and powerd() or nil
    if p then
        local ok, on = pcall(p.isFrontlightOn, p)
        state.light_was_on = ok and on and true or false
        p.fl_was_on = state.light_was_on
        pcall(setLockLight, p, false)
    end
    -- No automatic sleep or standby while locked (memory only).
    local share = LockScreen.deps.pluginShare()
    if share then
        state.share = share
        state.prev_pause = share.pause_auto_suspend
        share.pause_auto_suspend = true
    end
    if UIManager.preventStandby then
        UIManager:preventStandby()
        state.standby = true
    end
    wrapUsb("UsbPlugIn")
    wrapUsb("UsbPlugOut")
    wrapUsb("Charging")
    wrapUsb("NotCharging")
    -- The bar opens in lock-screen mode first: the window's layout needs
    -- its height.
    installFilter()
    player:setLockScreenMode(true)
    local ok, bb = pcall(LockScreen.deps.coverImage, plugin, player)
    local win = LockWindow.new{ plugin = plugin, player = player, cover_bb = ok and bb or nil }
    state.win = win
    stackLockScreen(state, win)
    -- One full refresh draws the listening lock screen and the bar together.
    UIManager:setDirty(win, "full")
    state.clock_task = function()
        if not (S == state and state.win == win) then return end
        win:tick()
        scheduleClock()
    end
    scheduleClock()
    local PS = LockScreen.deps.pausedSleep()
    if PS and PS.start then
        if PS.consumeWake then pcall(PS.consumeWake) end
        pcall(PS.start, plugin, { before_sleep = LockScreen._beforeSleep })
        state.timers = true
    end
end

--- Lock (by "power" or "cover"). Returns true when locked.
function LockScreen.lock(plugin, by)
    if S then return true end
    local player = lockablePlayer(plugin)
    if not player then return false end
    local state = { plugin = plugin, player = player, by = by or "power", rotation = Screen:getRotationMode() }
    S = state
    local ok, err = pcall(doLock, state, plugin)
    if not ok then
        -- Never leave a half lock: undo whatever was held.
        logger.warn("LockScreen: lock failed", err)
        reveal(state, { reason = "lock failed", keep_sheets = true })
        return false
    end
    logger.info("LockScreen: locked by", state.by)
    return true
end

--- The other way to the narrated sentence when returnToNarration fails:
--- the sentence at the audio's own time (a stale index can't hold it), by
--- MediaSync's entry navigation, which also takes a sentence already on
--- the page without moving.
local function jumpToCurrentSentence(ms)
    if not (ms.navigateToSentenceEntry and type(ms.timing_data) == "table") then return false end
    local idx
    local engine = ms.media_engine
    if engine and engine.getPosition and ms._findSentenceAtTime then
        local ok, pos = pcall(engine.getPosition, engine)
        if ok and tonumber(pos) then idx = ms:_findSentenceAtTime(tonumber(pos)) end
    end
    idx = idx or ms._current_sentence_idx
    local entry = idx and ms.timing_data[idx]
    if not entry then return false end
    return ms:navigateToSentenceEntry(entry) == true
end

local function returnToNarration(ms)
    return ms.returnToNarration and ms:returnToNarration() == true
end

--- The ways back to the narrated sentence, in order: returnToNarration,
--- once more, then the other way. Each that reports success is checked
--- after REFOCUS_DELAY: the reader must no longer be browsing away.
LockScreen.REFOCUS = { returnToNarration, returnToNarration, jumpToCurrentSentence }

local function cancelRefocus(state)
    if state.refocus_task then UIManager:unschedule(state.refocus_task) end
    state.refocus_task, state.unlocking = nil, nil
end

local function finishUnlock(state)
    last_refocus = state.refocused
    state.refocus_task, state.unlocking = nil, nil
    reveal(state, state.reveal_opts)
end

local function refocusFrom(state, step)
    if S ~= state or not state.unlocking then return end
    local plugin = state.plugin
    local ms = plugin and plugin.media_sync
    local ways = LockScreen.REFOCUS
    while ms and step <= #ways do
        local ok, res = pcall(ways[step], ms)
        if not ok then logger.warn("LockScreen: refocus", step, res) end
        if ok and res then
            local this = step
            state.refocus_task = function()
                state.refocus_task = nil
                if S ~= state or not state.unlocking then return end
                -- The other way doesn't reconcile on its own: ask the view.
                if ways[this] == jumpToCurrentSentence and ms.refreshCueForView then
                    pcall(ms.refreshCueForView, ms)
                end
                if not plugin._readaloud_browsing_away then
                    state.refocused = true
                    finishUnlock(state)
                else
                    refocusFrom(state, this + 1)
                end
            end
            UIManager:scheduleIn(LockScreen.REFOCUS_DELAY, state.refocus_task)
            return
        end
        step = step + 1
    end
    -- No way back: show the page as it is, as browsed away (the return
    -- target up), never as if it followed narration.
    logger.warn("LockScreen: unlock without refocus")
    state.refocused = false
    if plugin then
        plugin._readaloud_browsing_away = true
        if plugin._showReturnToReadAloudButton then pcall(plugin._showReturnToReadAloudButton, plugin) end
    end
    finishUnlock(state)
end

--- Unlock. `reason` for the log. Returns true when it was locked.
function LockScreen.unlock(reason, opts)
    local state = S
    if not state then return false end
    opts = opts or {}
    opts.reason = reason
    if opts.quiet or opts.no_draw or opts.window_gone or opts.sleep_draw then
        -- A sleep or a close (also during the refocus wait): everything at
        -- once, and the scheduled reveal is dropped.
        cancelRefocus(state)
        reveal(state, opts)
        return true
    end
    if state.unlocking then return false end
    -- The page shows the narrated sentence: when the reader was browsed
    -- away, go back first (still covered) and show the page once settled.
    local plugin = state.plugin
    if plugin and plugin._readaloud_browsing_away and plugin.media_sync then
        state.unlocking = true
        state.reveal_opts = opts
        refocusFrom(state, 1)
        return true
    end
    reveal(state, opts)
    return true
end

--- The paused-sleep timers are about to sleep the device: clear the lid
--- block (a cover-open wake must run the normal resume) and make sure the
--- wake restores the user's light. The lock itself ends at the Suspend
--- event, under the sleep screen (_onSuspend).
function LockScreen._beforeSleep()
    local state = S
    if not state then return end
    local plugin = state.plugin
    if plugin then
        plugin._prevented_lid_suspend = false
        plugin._lid_watchdog_blip = false
        if plugin._lid_watchdog_tick then UIManager:unschedule(plugin._lid_watchdog_tick) end
    end
    local p = hasFrontlight() and powerd() or nil
    if p and state.light_was_on ~= nil then p.fl_was_on = state.light_was_on end
end

--- Any real sleep while locked: end the lock without drawing, so the wake
--- shows the book page and never the listening lock screen.
function LockScreen._onSuspend()
    local state = S
    if not state then return end
    LockScreen._beforeSleep()
    -- KOReader has already drawn its sleep screen over everything: leave
    -- under it without a trace. With no sleep screen (the "leave the screen
    -- as it is" choice), draw the page now, light off, so the device
    -- sleeps on the book page and wakes to it.
    local stack, idx = UIManager._window_stack, windowIndex(state.win)
    local hidden = false
    for i = (idx or #stack) + 1, #stack do
        local w = stack[i].widget
        if w ~= state.player and w.covers_fullscreen then hidden = true end
    end
    LockScreen.unlock("sleep", hidden and { quiet = true } or { sleep_draw = true })
end

--- The player left (✕ with no kept bar, the reader closing, a new
--- session's player): nothing to control, so unlock.
function LockScreen._checkPlayer()
    local state = S
    if not state or state.unlocking or state.closing or state.check_queued then return end
    local plugin, player = state.plugin, state.player
    local ms = plugin and plugin.media_sync
    if player.visible and windowIndex(player) and ms and ms.playback_bar == player then return end
    state.check_queued = true
    UIManager:nextTick(function()
        state.check_queued = nil
        if S ~= state then return end
        local m = plugin.media_sync
        if player.visible and windowIndex(player) and m and m.playback_bar == player then return end
        LockScreen.unlock("player closed")
    end)
end

-- ── Power button and cover ──────────────────────────────────────────────

local function onPowerRelease(...)
    local orig = hooks.PowerRelease
    if not UIManager._entered_poweroff_stage and not Device.screen_saver_mode then
        if S then
            -- The cover is closed over it: the press can't be meant to
            -- show the screen.
            if not S.cover_closed and not S.unlocking then
                UIManager:unschedule(UIManager.poweroff_action)
                LockScreen.unlock("power")
                return
            end
            UIManager:unschedule(UIManager.poweroff_action)
            return
        end
        local plugin = lockableOwner()
        if plugin then
            UIManager:unschedule(UIManager.poweroff_action)
            if LockScreen.lock(plugin, "power") then return end
        end
    end
    if orig then return orig(...) end
end

--- The cover closed. Returns true when the listening lock screen took it: narration
--- playing (it locks) or already locked (it stays locked).
function LockScreen.onCoverClosed(_plugin)
    if S then
        -- Closed again during an unlock's refocus wait: stay locked.
        cancelRefocus(S)
        S.cover_closed = true
        local p = S.light_was_on ~= nil and powerd()
        if p then pcall(setLockLight, p, false) end
        if Device.is_cover_closed ~= nil then Device.is_cover_closed = true end
        return true
    end
    local plugin = lockableOwner()
    if not plugin then return false end
    if Device.is_cover_closed ~= nil then Device.is_cover_closed = true end
    if not LockScreen.lock(plugin, "cover") then return false end
    S.cover_closed = true
    return true
end

--- The cover opened. Returns true when it unlocked the listening lock screen.
function LockScreen.onCoverOpened(_plugin)
    if not S then return false end
    if Device.is_cover_closed ~= nil then Device.is_cover_closed = false end
    S.cover_closed = false
    LockScreen.unlock("cover")
    return true
end

--- Hook the power button's release. Its press is KOReader's own, so a 2 s
--- hold powers off exactly as stock, locked or not: the power-off runs
--- during the hold and the release that follows is left to KOReader
--- (_entered_poweroff_stage). Once per run; every plugin instance registers.
function LockScreen.install(plugin)
    owners[plugin] = true
    local handlers = UIManager.event_handlers
    if not handlers or hooks.PowerRelease then return end
    if not handlers.PowerRelease then return end
    hooks.PowerRelease = handlers.PowerRelease
    handlers.PowerRelease = onPowerRelease
end

--- A plugin instance goes away (book closed, Fern exiting): a lock it owns
--- ends, restoring the light and the automatic sleep.
function LockScreen.uninstall(plugin)
    if S and S.plugin == plugin then LockScreen.unlock("closed", { no_draw = true }) end
    owners[plugin] = nil
    if next(owners) then return end
    local handlers = UIManager.event_handlers
    if handlers and hooks.PowerRelease then
        if handlers.PowerRelease == onPowerRelease then handlers.PowerRelease = hooks.PowerRelease end
        hooks.PowerRelease = nil
    end
end

--- Host tests: forget everything.
function LockScreen._reset()
    if S then
        local state = S
        cancelRefocus(state)
        removeFilter()
        S = nil
        release(state, { quiet = true })
    end
    owners = {}
    local handlers = UIManager.event_handlers
    if handlers and hooks.PowerRelease and handlers.PowerRelease == onPowerRelease then
        handlers.PowerRelease = hooks.PowerRelease
    end
    hooks = {}
end

return LockScreen
