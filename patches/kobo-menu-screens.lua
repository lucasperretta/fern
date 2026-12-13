--[[
First screens of the attached panel (approved gallery and FULL-PLAN "First
screens"): the rows of each rail category. Rows bind to live native items
through the native/group/items helpers supplied by KoboMenuPanel.build.
Shared by 2-kobo-menu-panel.lua.
]]
local InputContainer = require("ui/widget/container/inputcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

return function(Kobo)
local lfs = require("libs/libkoreader-lfs")

-- Theme & colors (Settings, after Screen). Without its file the row is absent.
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local theme_ok, ThemeMenu = pcall(function() return dofile(directory .. "kobo-theme-menu.lua")(Kobo) end)
if not theme_ok then
    require("logger").warn("Kobo menu panel: Theme & colors unavailable:", ThemeMenu)
    ThemeMenu = nil
end
-- About Fern (last in Settings), loaded by the panel; absent without KoboAbout.lua.
local About = Kobo.about

local function modified(path)
    local stamp = path and lfs.attributes(path, "modification")
    return type(stamp) == "number" and stamp or nil
end

-- What the card shows can change without the book file changing: a custom
-- cover or custom metadata (title, authors) set from Book information lives
-- in the book's sidecar folder. Their paths and times join the book's time.
-- (The sidecar's metadata.lua is left out: it is rewritten on every close.)
local function coverStamp(path)
    local parts = { tostring(modified(path)) }
    pcall(function()
        local DocSettings = require("docsettings")
        for _, find in ipairs{ "findCustomCoverFile", "findCustomMetadataFile" } do
            local file = DocSettings[find] and DocSettings[find](DocSettings, path)
            parts[#parts + 1] = file and (file .. "@" .. tostring(modified(file))) or "-"
        end
    end)
    return table.concat(parts, "\0")
end

-- Book info with its decoded cover, kept for the last two books (Home's last
-- book and the open one) instead of decoding a cover on every open. An evicted
-- or replaced cover is freed; the card's image never frees it.
local covers = {}
local function bookInfo(path)
    if not path then return nil end
    local stamp = coverStamp(path)
    for i, entry in ipairs(covers) do
        if entry.path == path then
            if entry.stamp == stamp then
                if i > 1 then table.insert(covers, 1, table.remove(covers, i)) end
                return entry.info
            end
            table.remove(covers, i)
            if entry.info and entry.info.cover_bb and entry.info.cover_bb.free then entry.info.cover_bb:free() end
            break
        end
    end
    local info
    local has_manager, manager = pcall(require, "bookinfomanager")
    if has_manager and manager and manager.getBookInfo then
        local got, result = pcall(manager.getBookInfo, manager, path, true)
        if got and type(result) == "table" then info = result end
    end
    -- A book not indexed yet, or whose cover is still being extracted, is asked again next time.
    if not (info and info.has_cover and info.cover_bb) then return info end
    table.insert(covers, 1, { path = path, stamp = stamp, info = info })
    while #covers > 2 do
        local old = table.remove(covers)
        if old.info and old.info.cover_bb and old.info.cover_bb.free then old.info.cover_bb:free() end
    end
    return info
end

-- The book's info when its cover is already decoded here, else nil (no
-- database read, no decode).
local function cachedBookInfo(path)
    if not path then return nil end
    for _, entry in ipairs(covers) do
        if entry.path == path then
            if entry.stamp == coverStamp(path) then return entry.info end
            return nil
        end
    end
end

-- Shared with the book-opening card (2-book-opening-hourglass.lua), so a
-- cover is decoded once and freed in one place.
package.loaded.kobo_book_info = { get = bookInfo, cached = cachedBookInfo }

-- Whether a book has media overlays. The plugin's check unzips the EPUB, so
-- its answer is kept per file (and modification time).
local overlays = {}
local function hasOverlays(plugin, path)
    local stamp = modified(path)
    local key = path and (path .. "\0" .. tostring(stamp))
    if key and overlays[key] ~= nil then return overlays[key] end
    local ok, has = pcall(plugin._hasMediaOverlays, plugin)
    if not ok then return false end -- not cached: asked again next open
    has = has and true or false
    if key then overlays[key] = has end
    return has
end

-- ── First screens ──────────────────────────────────────────────────────
local function lastBookCard(ui, native)
    local item = native("open_last_document")
    local path = G_reader_settings:readSetting("lastfile")
    -- Without a last file the native row keeps its own text and disabled state.
    if not (item and path) then return item end
    if lfs.attributes(path, "mode") ~= "file" then return item end
    local info = bookInfo(path)
    local title = info and info.title or path:match("([^/]+)%.[^./]+$") or path
    return setmetatable({
        kobo_card = {
            label = _("Continue reading"), title = title, detail = info and info.authors or nil,
            cover = info and info.has_cover and info.cover_bb or nil,
        },
    }, { __index = item })
end

-- Original narration: visible for a book with media overlays. The detail,
-- glyph and action follow the live player state each time they are read.
local function narration(ui)
    local plugin = ui.audiobook
    if not (plugin and plugin._init_ok and plugin._hasMediaOverlays) then return end
    if not hasOverlays(plugin, ui.document and ui.document.file) then return end
    local function state()
        local job = plugin._overlay_job
        if job and not job.prepare_only then return "loading", job end
        local ms = plugin.media_sync
        return ms and ms.state
    end
    local props = ui.doc_props or {}
    local cover
    local info = ui.document and bookInfo(ui.document.file)
    if info and info.has_cover then cover = info.cover_bb end
    local card = setmetatable({
        label = _("Original narration"), title = props.display_title or props.title, cover = cover,
    }, { __index = function(_card, key)
        local current, job = state()
        if key == "action" then
            return job or current
        elseif key == "glyph" then
            if job then return "x" end
            return current == "playing" and "pause" or "play"
        elseif key == "detail" then
            if job then return _("Cancel loading") end
            local detail = current == "playing" and _("Playing") or current == "paused" and _("Paused")
                or current == "loading" and _("Loading") or _("Ready")
            local ms = plugin.media_sync
            local chapter = current ~= "stopped" and ms and ms.playback_bar and ms.playback_bar.chapter_title
            if chapter and chapter ~= "" and not chapter:lower():match("%.x?html?$") then
                detail = T("%1 · %2", detail, chapter)
            end
            return detail
        end
    end })
    return {
        kobo_card = card,
        kobo_narration = true,
        keep_menu_open = true,
        callback = function(menu)
            local current, job = state()
            if current == "playing" or current == "paused" then
                -- R18 U9: Pause and Resume leave the panel where it is; the
                -- card's glyph and "Playing"/"Paused" are the answer.
                plugin:onMediaPlayPause()
                menu:refreshNarrationCard()
            elseif job then
                plugin.media_sync:stop()
                menu:refreshNarrationCard()
            elseif current ~= "loading" then
                plugin:startMediaPlayback{
                    underneath = menu.show_parent,
                    on_state_changed = function()
                        menu:refreshNarrationCard()
                    end,
                }
            end
        end,
    }
end

local function player(ui)
    local plugin = ui.audiobook
    local ms = plugin and plugin.media_sync
    local bar = ms and ms.state ~= "stopped" and ms.playback_bar
    return bar or nil
end

-- Text-to-speech has its own bar (the sync controller's, as the plugin finds
-- it) and its own rate: the narration rows do not drive it.
local function ttsBar(ui)
    local plugin = ui.audiobook
    local sc = plugin and plugin.sync_controller
    return sc and sc.playback_bar or nil
end

-- ── Playback speed ──────────────────────────────────────────────────────
-- The Audio tab's Speed row and the Playback speed page it opens (approved
-- design: docs/menu-redesign/speed.html, "Audio tab" and "Speed page").
-- Narration has one speed for every book. The quick speeds and the corner
-- switch are the audiobook plugin's own (speedprefs.lua in its folder);
-- without that file the row keeps its stepper and opens the player's dialog.
local kit = Kobo.kit
local u, ut, rect, face, icon = kit.u, kit.ut, kit.rect, kit.face, kit.icon
local fill, fillRound, outline, token = kit.fill, kit.fillRound, kit.outline, kit.token
local TextWidget, MEDIUM, Press, insetTint = kit.TextWidget, kit.MEDIUM, kit.Press, kit.insetTint
local Row = Kobo.Row
local floor, max, min = math.floor, math.max, math.min
local SPEED_STEP, SAME_SPEED = 0.05, 0.001

-- The plugin's speedprefs.lua, loaded from its folder as the Status Bar
-- loads btui.lua. nil without the plugin or the file.
local speed_modules = {}
local function speedPrefs(plugin)
    if not plugin then return nil end
    local path = plugin.path or "plugins/audiobook.koplugin"
    if speed_modules[path] == nil then
        local ok, module = pcall(dofile, path .. "/speedprefs.lua")
        speed_modules[path] = ok and type(module) == "table" and type(module.snap) == "function" and module or false
    end
    return speed_modules[path] or nil
end

-- 1×, 1.1×, 1.25×, 2×: as the player's own label.
local function speedText(value)
    return (string.format("%.2f", value):gsub("0+$", ""):gsub("%.$", "")) .. "×"
end

-- Where a speed goes.
--   bar      narration is on screen: its bar changes the label at once and the
--            audio after its short delay, through the player's one speed path
--   legacy   a bar without that (an older plugin): its on_speed, at once,
--            as before
--   sync     narration is stopped: the same player call the bar ends in. The
--            engine reads the saved speed only when it is created, so this
--            both saves the speed and makes the next start use it
--   setting  the plugin has no player: only the saved speed
-- nil while text-to-speech is on: the row is disabled, as before the speed page.
local function speedTarget(ui)
    local plugin = ui.audiobook
    if not plugin or ttsBar(ui) then return nil end
    local bar = player(ui)
    if bar then
        if bar.requestSpeed then return "bar", bar end
        if bar.on_speed then return "legacy", bar end
        return nil
    end
    local ms = plugin.media_sync
    if ms and ms.setSpeed then return "sync", ms end
    if plugin.setSetting and plugin.getSetting then return "setting", plugin end
end

local function currentSpeed(ui)
    local kind, target = speedTarget(ui)
    local value
    if kind == "bar" or kind == "legacy" then
        -- The bar's label is the speed, also while one waits to apply.
        local shown = target._speedText and tostring(target:_speedText()):match("^%d+%.?%d*")
        value = tonumber(shown) or target.playback_speed
    elseif kind == "sync" and target.getSpeed then
        value = target:getSpeed()
    end
    local plugin = ui.audiobook
    if value == nil and plugin and plugin.getSetting then value = plugin:getSetting("playback_speed", 1.0) end
    return tonumber(value) or 1.0
end

-- The player's 0.5–3×.
local function speedLimits(prefs)
    return prefs and prefs.LOW or 0.5, prefs and prefs.HIGH or 3.0
end

-- Sets the speed (on the 0.05 grid, within the limits). True when it was sent.
local function setSpeed(ui, prefs, value)
    local kind, target = speedTarget(ui)
    if not kind then return false end
    local low, high = speedLimits(prefs)
    value = floor(value / SPEED_STEP + 0.5) * SPEED_STEP
    value = floor(max(low, min(high, value)) * 100 + 0.5) / 100
    -- A speed that is already set is not sent again: on the Kobo every change
    -- restarts the audio. (The legacy call is left exactly as it was.)
    if kind ~= "legacy" and math.abs(value - currentSpeed(ui)) < SAME_SPEED then return false end
    local ok, err = pcall(function()
        if kind == "bar" then target:requestSpeed(value)
        elseif kind == "legacy" then target.on_speed(value)
        -- Stopped: saved without a settings write per tap; the player writes
        -- the file once the taps settle (closing the book writes it too).
        elseif kind == "sync" then target:setSpeed(value, true)
        else target:setSetting("playback_speed", value, true) end
    end)
    if not ok then require("logger").warn("Kobo menu panel: speed change failed:", err) end
    return ok
end

-- Theme colors the palette has no name for: the accent, the tint and the
-- dark accent of a selected control.
local function tones()
    local p = kit.palette()
    local theme = package.loaded.kobo_theme
    local r = theme and theme.resolved and theme.resolved()
    if not r then return p, p.mark, p.rail_active, p.ink, p.mark end
    -- The primary fill, by the theme's one rule (shared with the Playback speed sheet
    -- and the picker): the accent mixed toward ink in 5 % steps until white
    -- text on it reaches 5:1, by day and as painted at night with kept hues.
    -- Without that helper, the same day-only loop as before.
    local primary
    if theme.primaryFill then
        primary = theme.primaryFill(r.accent)
    else
        local step = 0
        primary = r.accent
        while step < 20 and theme.contrast(theme.WHITE, primary) < 5 do
            step = step + 1
            primary = theme.mix(r.accent, theme.INK, step * 0.05)
        end
    end
    return p, token(r.accent), token(r.tint), token(r.rail_glyph), token(theme.rounded(primary))
end

-- An ink glyph in white, for the filled button.
local function whiteIcon(name, size)
    local theme = package.loaded.kobo_theme
    if theme and theme.tintedIcon and theme.WHITE then
        local ok, widget = pcall(theme.tintedIcon, directory .. "kobo-menu-icons/ink/" .. name .. ".svg", size,
            theme.WHITE)
        if ok and widget then return widget end
    end
    return icon(name, size, "ink")
end

local function disc(bb, x, y, d, c)
    fillRound(bb, x, y, d, d, c, floor(d / 2))
end

-- A panel row with a small caption under its label; with kobo_chevron, a
-- stepper row that also ends in the chevron of a row that opens a page.
local SpeedRow = Row:extend{}

function SpeedRow:layoutStepper(right, ink)
    -- A stepper beside the Speed row keeps its − value + in the same columns.
    if self.item.kobo_chevron_column then return Row.layoutStepper(self, right - u(14) - u(8), ink) end
    if not self.item.kobo_chevron then return Row.layoutStepper(self, right, ink) end
    local size = u(14)
    local chevron = right - size
    self:place(icon("arrow", size, self.enabled and "soft" or "off"), chevron)
    local left = Row.layoutStepper(self, chevron - u(8), ink)
    -- The + zone ends before the chevron, which opens the page as the name
    -- does; it stays at least 44 design px wide.
    local hit = self.plus_hit
    hit.w = min(self.width, max(chevron - u(4), hit.x + u(44))) - hit.x
    return left
end

function SpeedRow:init()
    Row.init(self)
    local caption = self.item.kobo_caption
    if not caption then return end
    local p = kit.palette()
    local label = self.parts[#self.parts]
    local label_h = label.widget:getSize().h
    local widget = TextWidget:new{ text = caption, face = face(u(13)),
        fgcolor = self.enabled and p.muted or p.disabled, max_width = label.widget.width }
    local top = floor((self.height - label_h - widget:getSize().h) / 2)
    label.y = top
    self.parts[#self.parts + 1] = { widget = widget, x = label.x, y = top + label_h }
end

-- The name of a row that opens a page shows the press, as a callback row does.
function SpeedRow:pressTarget(pos)
    local target, region = Row.pressTarget(self, pos)
    if target then return target, region end
    if self.item.sub_item_table_func then return self, self.dimen:copy() end
end

-- Base of the page's self-drawn rows. A row rebuilds what it shows in place
-- (speedSync) when its state changed, so a speed change repaints only the
-- rows that show it.
local Block = InputContainer:extend{ enabled = false }

function Block:setup(height)
    self.height = height
    kit.rowGestures(self)
    self.parts = {}
end

function Block:add(widget, x, y)
    self.parts[#self.parts + 1] = { widget = widget, x = x, y = y }
    return widget:getSize()
end

function Block:clear()
    for _, part in ipairs(self.parts or {}) do part.widget:free() end
    self.parts = {}
end

function Block:paintParts(bb, x, y)
    for _, part in ipairs(self.parts) do part.widget:paintTo(bb, x + part.x, y + part.y) end
end

function Block:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    self:paintParts(bb, x, y)
    self._painted = true
end

function Block:free()
    self:clear()
end

function Block:onTapSelect() return true end
function Block:onHoldSelect() return true end

function Block:zoneAt(pos, zones)
    local rx, ry = pos.x - self.dimen.x, pos.y - self.dimen.y
    for _, zone in ipairs(zones) do
        local hit = zone.hit or zone
        if rx >= hit.x and rx < hit.x + hit.w and ry >= hit.y and ry < hit.y + hit.h then return zone end
    end
end

function Block:zoneRegion(zone)
    return rect(self.dimen.x + zone.x, self.dimen.y + zone.y, zone.w, zone.h)
end

-- True when the row shows something else now (it has rebuilt itself).
function Block:speedSync()
    if not self.state or self:state() == self.signature then return false end
    self:clear()
    self:build()
    return true
end

-- A small accent caption above a group: the gallery's .label.
local Label = Block:extend{}

function Label:init()
    self:setup(u(32))
    self:add(TextWidget:new{ text = self.text, face = face(u(12)), bold = true, fgcolor = kit.palette().green,
        max_width = self.width }, 0, u(13))
end

-- The speed in large type between round − and + buttons. A tap steps 0.05, a
-- hold 0.1. Under the value: the time left at this speed, or what a change
-- does while narration is stopped. Under a button only "min" / "max" at an
-- end stop (the space is kept, so nothing moves).
local Readout = Block:extend{ enabled = true }

function Readout:init()
    local big = u(60)
    self.pad, self.caption_h = u(10), ut(14)
    self.content_h = max(ut(62) + ut(18), big + 2 * (u(3) + self.caption_h))
    self:setup(self.pad + self.content_h + u(4))
    local top = self.pad + floor((self.content_h - big) / 2)
    local reach = u(14)
    self.zones = {
        { sign = -1, glyph = "minus", x = 0, y = top, w = big, h = big,
            hit = { x = 0, y = 0, w = big + reach, h = self.height } },
        { sign = 1, glyph = "plus", x = self.width - big, y = top, w = big, h = big,
            hit = { x = self.width - big - reach, y = 0, w = big + reach, h = self.height } },
    }
    self:build()
end

function Readout:state()
    local speed = self.model.speed()
    local low, high = self.model.limits()
    return table.concat({ speedText(speed), self.model.status() or "",
        tostring(speed <= low + SAME_SPEED), tostring(speed >= high - SAME_SPEED) }, "\0")
end

function Readout:build()
    local p = kit.palette()
    local speed = self.model.speed()
    local low, high = self.model.limits()
    self.signature = self:state()
    local value = TextWidget:new{ text = speedText(speed), face = face(u(57), true), fgcolor = p.ink }
    local size = value:getSize()
    local status, note = self.model.status(), nil
    local block_h = size.h
    if status then
        note = TextWidget:new{ text = status, face = face(u(13)), fgcolor = p.muted,
            max_width = self.width - 2 * (self.zones[1].w + u(10)) }
        block_h = block_h + note:getSize().h
    end
    local top = self.pad + floor((self.content_h - block_h) / 2)
    self:add(value, floor((self.width - size.w) / 2), top)
    if note then self:add(note, floor((self.width - note:getSize().w) / 2), top + size.h) end
    for _i, zone in ipairs(self.zones) do
        if zone.sign < 0 then zone.off = speed <= low + SAME_SPEED else zone.off = speed >= high - SAME_SPEED end
        local glyph = u(26)
        self:add(icon(zone.glyph, glyph, zone.off and "off" or "ink"), zone.x + floor((zone.w - glyph) / 2),
            zone.y + floor((zone.h - glyph) / 2))
        -- Only at an end stop: the disabled button says why ("min" / "max")
        -- in the same place, size and muted tone as on the Playback speed sheet. The
        -- faded button and outline still show it is off.
        local stop = zone.off and (zone.sign < 0 and _("min") or _("max"))
        if stop then
            local caption = TextWidget:new{ text = stop, face = face(u(11)), fgcolor = p.muted }
            self:add(caption, zone.x + floor((zone.w - caption:getSize().w) / 2), zone.y + zone.h + u(3))
        end
    end
end

function Readout:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local p = kit.palette()
    for _, zone in ipairs(self.zones) do
        local r = floor(zone.w / 2)
        fillRound(bb, x + zone.x, y + zone.y, zone.w, zone.h, p.step, r)
        outline(bb, x + zone.x, y + zone.y, zone.w, zone.h, max(1, u(1.5)), zone.off and p.rail_line or p.step_line, r)
    end
    self:paintParts(bb, x, y)
    self._painted = true
    for _, zone in ipairs(self.zones) do
        if Press.isDown(self.panel, zone) then
            insetTint(bb, x + zone.x, y + zone.y, zone.w, zone.h, floor(zone.w / 2), max(1, u(1.5)))
        end
    end
end

function Readout:pressTarget(pos)
    local zone = self:zoneAt(pos, self.zones)
    if zone and not zone.off then return zone, self:zoneRegion(zone) end
end

function Readout:step(ges, amount)
    if not self._painted then return true end
    local zone = ges and ges.pos and self:zoneAt(ges.pos, self.zones)
    if zone and not zone.off then self.model.step(self.panel, zone.sign, amount) end
    return true
end

function Readout:onTapSelect(_, ges) return self:step(ges, SPEED_STEP) end
function Readout:onHoldSelect(_, ges) return self:step(ges, 2 * SPEED_STEP) end

-- The scale: every 0.05 from the slowest to the fastest speed. A tap sets the
-- speed under it; triangles mark the quick speeds. Measures are the design's
-- (a 1000 × 128 drawing scaled to the row).
local Scale = Block:extend{ enabled = true }

function Scale:init()
    local p = kit.palette()
    local k = self.width / 1000
    local function v(n) return floor(n * k + 0.5) end
    self.v = v
    self.x0, self.track_w = v(24), v(952)
    self.low, self.high = self.model.limits()
    self.steps = floor((self.high - self.low) / SPEED_STEP + 0.5)
    local labels, tallest = {}, 0
    for i = 0, self.steps, 10 do
        local widget = TextWidget:new{ text = speedText(self.low + i * SPEED_STEP),
            face = face(u(10)), fgcolor = p.muted }
        local size = widget:getSize()
        local x = self.x0 + floor(i / self.steps * self.track_w + 0.5) - floor(size.w / 2)
        labels[#labels + 1] = { widget = widget, x = max(0, min(self.width - size.w, x)), h = size.h }
        tallest = max(tallest, size.h)
    end
    local top = v(102)
    self:setup(top + tallest + u(4))
    -- The labels stay; only the marker and the triangles change.
    self.labels = labels
    for _, label in ipairs(labels) do label.y = top + tallest - label.h end
    self:build()
end

function Scale:state()
    return speedText(self.model.speed()) .. "\0" .. table.concat(self.model.quick(), ",")
end

function Scale:build()
    self.signature = self:state()
    self.speed, self.quick = self.model.speed(), self.model.quick()
end

function Scale:offset(speed)
    local share = (max(self.low, min(self.high, speed)) - self.low) / (self.high - self.low)
    return floor(share * self.track_w + 0.5)
end

function Scale:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local p, accent, tint = tones()
    local v = self.v
    local left, track_y, track_h = x + self.x0, y + v(56), max(4, v(10))
    local r, line = floor(track_h / 2), max(1, v(1.5))
    fillRound(bb, left, track_y, self.track_w, track_h, p.step, r)
    outline(bb, left, track_y, self.track_w, track_h, line, p.step_line, r)
    local at = self:offset(self.speed)
    if at > 0 then
        fillRound(bb, left, track_y, max(at, track_h), track_h, tint, r)
        outline(bb, left, track_y, max(at, track_h), track_h, line, accent, r)
    end
    local minor = kit.color(0x8D, 0x91, 0x7F)
    for i = 0, self.steps do
        local tx = left + floor(i / self.steps * self.track_w + 0.5)
        if i % 10 == 0 then
            local w = max(2, v(2.4))
            fill(bb, tx - floor(w / 2), y + v(74), w, v(22), p.ink)
        else
            local w = max(1, v(1.4))
            fill(bb, tx - floor(w / 2), y + v(i % 5 == 0 and 74 or 76), w, v(i % 5 == 0 and 16 or 8), minor)
        end
    end
    -- The marker: a line through the track and a ringed knob on it.
    local cx, stem = left + at, max(2, v(3))
    fill(bb, cx - floor(stem / 2), y + v(22), stem, v(78), accent)
    local knob, dot = max(6, v(17)), max(2, v(6))
    local cy = track_y + floor(track_h / 2)
    disc(bb, cx - knob, cy - knob, 2 * knob, accent)
    disc(bb, cx - knob + stem, cy - knob + stem, 2 * (knob - stem), kit.color(0xFF, 0xFF, 0xFF))
    disc(bb, cx - dot, cy - dot, 2 * dot, accent)
    for _, label in ipairs(self.labels) do label.widget:paintTo(bb, x + label.x, y + label.y) end
    self._painted = true
end

function Scale:free()
    for _, label in ipairs(self.labels or {}) do label.widget:free() end
    Block.free(self)
end

function Scale:onTapSelect(_, ges)
    if not (self._painted and ges and ges.pos) then return true end
    local share = (ges.pos.x - self.dimen.x - self.x0) / self.track_w
    self.model.set(self.panel, self.low + share * (self.high - self.low))
    return true
end

-- The quick speeds as chips (a tap sets the speed) and Edit / Done. While
-- editing, a tap removes the chip, down to the least the plugin keeps.
local Chips = Block:extend{ enabled = true }

function Chips:init()
    self.top, self.chip_h = u(9), u(42)
    self:setup(self.top + self.chip_h + u(5))
    self:build()
end

function Chips:state()
    return table.concat({ table.concat(self.model.quick(), ","), speedText(self.model.speed()),
        tostring(self.model.editing()) }, "\0")
end

function Chips:build()
    local p, _accent, _tint, dark = tones()
    self.signature = self:state()
    local quick, speed, editing = self.model.quick(), self.model.speed(), self.model.editing()
    local least = self.model.counts()
    local gap = u(8)
    local toggle = TextWidget:new{ text = editing and _("Done") or _("Edit"), face = face(u(14)), bold = MEDIUM,
        fgcolor = p.green }
    local toggle_w = max(u(44), toggle:getSize().w + 2 * u(6))
    local count = max(1, #quick)
    local chip_w = floor((self.width - toggle_w - count * gap) / count)
    -- The longest label decides the type size for all chips, in the speed
    -- dial's steps (down to 9 units, as at baseline, for large text), clear of
    -- the pill's rounded ends by 5 units each side.
    local widgets
    for _, size in ipairs({ 15.5, 14, 12.5, 11, 10, 9 }) do
        for _, widget in ipairs(widgets or {}) do widget:free() end
        widgets = {}
        local widest = 0
        for i, value in ipairs(quick) do
            widgets[i] = TextWidget:new{ text = speedText(value), face = face(u(size)), bold = MEDIUM,
                fgcolor = math.abs(value - speed) < SAME_SPEED and dark or p.ink }
            widest = max(widest, widgets[i]:getSize().w)
        end
        if widest <= chip_w - 2 * u(5) then break end
    end
    self.zones = {}
    for i, value in ipairs(quick) do
        local x = (i - 1) * (chip_w + gap)
        local zone = { value = value, x = x, y = self.top, w = chip_w, h = self.chip_h,
            selected = math.abs(value - speed) < SAME_SPEED, removable = editing and #quick > least,
            inert = editing and #quick <= least,
            hit = { x = x - floor(gap / 2), y = 0, w = chip_w + gap, h = self.height } }
        self.zones[i] = zone
        local size = widgets[i]:getSize()
        self:add(widgets[i], x + floor((chip_w - size.w) / 2), self.top + floor((self.chip_h - size.h) / 2))
    end
    local toggle_x = self.width - toggle_w
    self.zones[#self.zones + 1] = { toggle = true, x = toggle_x, y = self.top, w = toggle_w, h = self.chip_h,
        hit = { x = toggle_x - floor(gap / 2), y = 0, w = toggle_w + floor(gap / 2), h = self.height } }
    self:add(toggle, toggle_x + floor((toggle_w - toggle:getSize().w) / 2),
        self.top + floor((self.chip_h - toggle:getSize().h) / 2))
    if editing and not self.cross then self.cross = whiteIcon("x", u(11)) end
end

function Chips:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local p, accent, tint = tones()
    local r = floor(self.chip_h / 2)
    for _, zone in ipairs(self.zones) do
        if not zone.toggle then
            local zx, zy = x + zone.x, y + zone.y
            fillRound(bb, zx, zy, zone.w, zone.h, zone.selected and tint or p.step, r)
            if zone.selected then
                outline(bb, zx, zy, zone.w, zone.h, max(2, u(2)), accent, r)
            else
                outline(bb, zx, zy, zone.w, zone.h, max(1, u(1)), p.step_line, r)
            end
        end
    end
    self:paintParts(bb, x, y)
    for _, zone in ipairs(self.zones) do
        if zone.removable and self.cross then
            local badge = u(18)
            local bx, by = x + zone.x + zone.w - badge + u(4), y + zone.y - u(6)
            disc(bb, bx, by, badge, p.ink)
            local size = self.cross:getSize()
            self.cross:paintTo(bb, bx + floor((badge - size.w) / 2), by + floor((badge - size.h) / 2))
        end
    end
    self._painted = true
    for _, zone in ipairs(self.zones) do
        if Press.isDown(self.panel, zone) then
            insetTint(bb, x + zone.x, y + zone.y, zone.w, zone.h, zone.toggle and u(4) or r, zone.toggle and 0 or nil)
        end
    end
end

function Chips:free()
    if self.cross then self.cross:free() end
    Block.free(self)
end

function Chips:pressTarget(pos)
    local zone = self:zoneAt(pos, self.zones)
    if zone and not zone.inert then return zone, self:zoneRegion(zone) end
end

function Chips:onTapSelect(_, ges)
    if not self._painted then return true end
    local zone = ges and ges.pos and self:zoneAt(ges.pos, self.zones)
    if not zone then return true end
    if zone.toggle then
        self.model.toggleEdit(self.panel)
    elseif self.model.editing() then
        self.model.remove(self.panel, zone.value)
    else
        self.model.set(self.panel, zone.value)
    end
    return true
end

-- "Quick speeds", and on the same line, at its right, the list's actions as
-- text buttons in the Edit's accent: "+ Add 1.15×"; while editing, "↻ Reset
-- to defaults" and "+ Add 1.15×". At a speed already in the list, Add is
-- not drawn: its chip is selected and says it (R17). A full list still says
-- why Add is off. No band of its own under the chips, so nothing is left
-- empty and the rows below never move (U5). One line, 44 units tall: the
-- buttons' touch height.
local Actions = Block:extend{ enabled = true }

function Actions:init()
    self.button_h = u(44)
    self:setup(self.button_h)
    self:build()
end

function Actions:buttons()
    local speed, quick = self.model.speed(), self.model.quick()
    local _least, most = self.model.counts()
    local known, full = self.model.isQuick(speed), #quick >= most
    -- One wording in both modes, as on the Playback speed sheet.
    local add = full and _("Quick speeds are full") or T(_("Add %1"), speedText(speed))
    if not self.model.editing() then
        return { { id = "save", glyph = "plus", off = known or full, hidden = known, text = add } }
    end
    return {
        { id = "reset", glyph = "refresh", off = self.model.isDefault(), text = _("Reset to defaults") },
        { id = "save", glyph = "plus", primary = true, off = known or full, hidden = known, text = add },
    }
end

function Actions:state()
    local parts = {}
    for _, button in ipairs(self:buttons()) do
        parts[#parts + 1] = button.id .. "\1" .. button.text .. "\1" .. tostring(button.off)
            .. "\1" .. tostring(button.hidden)
    end
    return table.concat(parts, "\0")
end

function Actions:build()
    local p = kit.palette()
    self.signature = self:state()
    local h = self.button_h
    local label = TextWidget:new{ text = _("Quick speeds"), face = face(u(12)), bold = true, fgcolor = p.green,
        max_width = floor(self.width * 0.30) }
    local buttons = self:buttons()
    local shown = 0
    for _, button in ipairs(buttons) do if not button.hidden then shown = shown + 1 end end
    local glyph, gap, pad = u(14), u(6), u(8)
    local ls = label:getSize()
    self:add(label, 0, floor((h - ls.h) / 2))
    local room = self.width - ls.w - shown * gap
    local x = self.width
    self.zones = {}
    for i = #buttons, 1, -1 do
        local button = buttons[i]
        if button.hidden then
            -- Off and out of reach: a tap there does nothing.
            button.x, button.y, button.w, button.h = x, 0, 0, h
        else
            local text = TextWidget:new{ text = button.text, face = face(u(14)), bold = MEDIUM,
                fgcolor = button.off and p.disabled or p.green,
                max_width = math.max(1, floor(room / shown) - glyph - u(4) - 2 * pad) }
            local size = text:getSize()
            local w = size.w + glyph + u(4) + 2 * pad
            x = x - w
            button.x, button.y, button.w, button.h = x, 0, w, h
            self:add(icon(button.glyph, glyph, button.off and "off" or "green"), x + pad, floor((h - glyph) / 2))
            self:add(text, x + pad + glyph + u(4), floor((h - size.h) / 2))
            x = x - gap
        end
        table.insert(self.zones, 1, button)
    end
end

function Actions:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local palette = kit.palette()
    local theme = package.loaded.kobo_theme
    local white = token(theme.WHITE)
    for _, button in ipairs(self.zones) do
        if not button.hidden then
            local left, top, height = x + button.x, y + u(4), button.h - u(8)
            fillRound(bb, left, top, button.w, height, white, u(4))
            outline(bb, left, top, button.w, height, math.max(1, u(1)), palette.head_line, u(4))
        end
    end
    self:paintParts(bb, x, y)
    self._painted = true
    for _, button in ipairs(self.zones) do
        if Press.isDown(self.panel, button) then insetTint(bb, x + button.x, y + u(4), button.w, button.h - u(8), u(4)) end
    end
end

function Actions:pressTarget(pos)
    local button = self:zoneAt(pos, self.zones)
    if button and not button.off then return button, self:zoneRegion(button) end
end

function Actions:onTapSelect(_, ges)
    if not self._painted then return true end
    local button = ges and ges.pos and self:zoneAt(ges.pos, self.zones)
    if not button or button.off then return true end
    if button.id == "reset" then self.model.reset(self.panel) else self.model.save(self.panel) end
    return true
end

-- After a change: the rows that show something else rebuild in place and
-- their area repaints once. Nothing else on the panel is touched.
local function repaintSpeed(panel)
    if not (panel and panel.visible) then return end
    local region
    for _, widget in ipairs(panel.widgets or {}) do
        if widget.speedSync and widget:speedSync() then
            region = region and region:combine(widget.dimen) or widget.dimen:copy()
        end
    end
    if region then UIManager:setDirty(panel.show_parent, function() return "ui", region end) end
end

local function sameSpeeds(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do
        if math.abs(a[i] - b[i]) >= SAME_SPEED then return false end
    end
    return true
end

-- "Show on the corner player": the plugin's own setting, changed through the
-- plugin's one handler for it (its General settings switch calls the same),
-- which also lays a minified player on screen out again. A plugin without that
-- handler gets the same two steps from here.
local function cornerSwitch(ui, prefs)
    local plugin = ui.audiobook
    local item
    item = {
        text = _("Show on the corner player"), kobo_icon = false,
        checked_func = function() return prefs.cornerShown(plugin) and true or false end,
        callback = function(panel)
            local shown = not prefs.cornerShown(plugin)
            local ok, err = pcall(function()
                if plugin.setCornerSpeedShown then return plugin:setCornerSpeedShown(shown) end
                prefs.setCornerShown(plugin, shown)
                local bar = plugin.media_sync and plugin.media_sync.playback_bar
                if bar and bar.refreshCornerSpeed then bar:refreshCornerSpeed() end
            end)
            if not ok then require("logger").warn("Kobo menu panel: corner speed switch failed:", err) end
            -- Only this row changes: the panel's update repaints it alone.
            for _, widget in ipairs(panel and panel.widgets or {}) do
                if widget.item == item then panel.refresh_row = widget.index end
            end
        end,
    }
    item.kobo_widget = function(panel, width)
        return SpeedRow:new{ panel = panel, item = item, width = width, height = panel.row_h, indent = false }
    end
    return item
end

local function speedPage(ui, prefs)
    local plugin = ui.audiobook
    local editing = false
    local list = { kobo_title = _("Playback speed") }
    local refill
    local model = {}
    function model.speed() return currentSpeed(ui) end
    function model.limits() return prefs.LOW, prefs.HIGH end
    function model.counts() return prefs.MIN_COUNT, prefs.MAX_COUNT end
    function model.quick() return prefs.list(plugin) end
    function model.editing() return editing end
    function model.isQuick(value)
        for _, quick in ipairs(prefs.list(plugin)) do
            if math.abs(quick - value) < SAME_SPEED then return true end
        end
        return false
    end
    function model.isDefault() return sameSpeeds(prefs.list(plugin), prefs.DEFAULT) end
    -- Under the value: while stopped, when a change applies; while narration
    -- is on, the time left at this speed when the player knows the length.
    function model.status()
        local kind, target = speedTarget(ui)
        if kind == "sync" or kind == "setting" then return _("Used the next time narration starts") end
        if kind == "bar" and target.speedTimeLeftText then
            local ok, text = pcall(target.speedTimeLeftText, target, currentSpeed(ui))
            if ok and type(text) == "string" and text ~= "" then return text end
        end
        return nil
    end
    function model.set(panel, value)
        if setSpeed(ui, prefs, value) then repaintSpeed(panel) end
    end
    function model.step(panel, sign, amount) model.set(panel, currentSpeed(ui) + sign * amount) end
    function model.save(panel)
        if prefs.add(plugin, currentSpeed(ui)) then repaintSpeed(panel) end
    end
    -- Remove and Reset act at once, then offer the shared Undo (R18 U1),
    -- which puts the saved list back and repaints the same rows.
    local function offerUndo(panel, text, before)
        local Undo = package.loaded.kobo_undo
        if not (Undo and Undo.show and prefs.restore) then return end
        Undo.show{
            text = text,
            undo = function()
                if prefs.restore(plugin, before) then repaintSpeed(panel) end
            end,
        }
    end
    function model.remove(panel, value)
        local before = prefs.list(plugin)
        if prefs.remove(plugin, value) then
            repaintSpeed(panel)
            offerUndo(panel, _("Speed removed"), before)
        end
    end
    function model.reset(panel)
        if model.isDefault() then return end
        local before = prefs.list(plugin)
        prefs.reset(plugin)
        repaintSpeed(panel)
        offerUndo(panel, _("Speeds reset"), before)
    end
    -- Edit changes the chips and the "Quick speeds" line's buttons: the page
    -- is laid out again (same heights), as one panel update.
    function model.toggleEdit(panel)
        editing = not editing
        refill()
        if not panel then return end
        panel.refresh_row = nil
        panel:refreshSoon()
    end

    local function block(class, extra)
        return { ignored_by_menu_search = true, kobo_widget = function(panel, width)
            local spec = { panel = panel, width = width, model = model }
            for key, value in pairs(extra or {}) do spec[key] = value end
            return class:new(spec)
        end }
    end
    -- No hints (R17): the × on each chip shows removal, and the player's
    -- speed button answers its own tap and hold. "Speed button" stays as
    -- the label that says what the switch shows.
    local dial = { block(Readout), block(Scale), block(Actions), block(Chips) }
    local button = {
        block(Label, { text = _("Speed button") }),
        cornerSwitch(ui, prefs),
    }
    function refill()
        for i = #list, 1, -1 do list[i] = nil end
        for _, row in ipairs(dial) do list[#list + 1] = row end
        for _, row in ipairs(button) do list[#list + 1] = row end
    end
    refill()
    return list
end

-- Audio tab: − / + step 0.05 in place; the name opens the Playback speed page.
-- The row works while narration is stopped: the speed is saved and the next
-- start uses it.
local function speedRow(ui, get_panel)
    local plugin = ui.audiobook
    local prefs = speedPrefs(plugin)
    local item
    item = {
        text = _("Speed"), kobo_icon = "speed", menu_item_id = "kobo_speed",
        enabled_func = function() return speedTarget(ui) ~= nil end,
        help_text_func = function()
            if ttsBar(ui) then return _("Start narration to use this control.") end
            if not speedTarget(ui) then return _("Playback speed needs the audiobook plugin.") end
            return nil
        end,
        kobo_stepper = {
            value = function()
                local bar = player(ui)
                if bar and bar._speedText then return bar:_speedText() end
                return speedText(currentSpeed(ui))
            end,
            step = function(direction)
                local panel = get_panel and get_panel()
                if setSpeed(ui, prefs, currentSpeed(ui) + (direction == "+" and SPEED_STEP or -SPEED_STEP)) then
                    if panel then panel:refreshSoon() end
                elseif panel then
                    panel.refresh_row = nil -- at a limit: nothing changed, nothing to repaint
                end
            end,
        },
        -- Without the page (no speedprefs.lua): the player's own dialog.
        callback = function(menu)
            local bar = player(ui)
            if not (bar and bar.onSpeed) then return end
            menu:closeMenu()
            bar:onSpeed()
        end,
        keep_menu_open = true,
    }
    if prefs then
        -- No caption: the chevron says the name opens the page.
        item.kobo_chevron = true
        item.sub_item_table_func = function()
            if not speedTarget(ui) then return nil end
            return speedPage(ui, prefs)
        end
    end
    item.kobo_widget = function(panel, width)
        return SpeedRow:new{ panel = panel, item = item, width = width, height = panel.row_h, indent = true }
    end
    return item
end

-- The plugin's focusdim.lua (Surrounding text), loaded as speedprefs.lua is.
local focus_modules = {}
local function focusDim(plugin)
    if not (plugin and plugin.getSetting) then return nil end
    local path = plugin.path or "plugins/audiobook.koplugin"
    if focus_modules[path] == nil then
        local ok, module = pcall(dofile, path .. "/focusdim.lua")
        focus_modules[path] = ok and type(module) == "table" and type(module.step) == "function" and module or false
    end
    return focus_modules[path] or nil
end

-- Audio tab: how visible the text around the narrated sentence is (the
-- plugin's dim setting, shown inverted). − / + step 10 % in place and the
-- sentence repaints at once; 100 % is normal text (no dimming).
local function surroundingRow(ui, get_panel)
    local plugin = ui.audiobook
    local FocusDim = focusDim(plugin)
    if not FocusDim then return nil end
    local item
    item = {
        text = _("Surrounding text"), kobo_icon = "contrast", menu_item_id = "kobo_surrounding_text",
        kobo_chevron_column = speedPrefs(plugin) ~= nil,
        kobo_stepper = {
            value = function() return string.format("%d%%", FocusDim.visible(plugin)) end,
            step = function(direction)
                local panel = get_panel and get_panel()
                if FocusDim.step(plugin, direction == "+" and 1 or -1) then
                    if panel then panel:refreshSoon() end
                elseif panel then
                    panel.refresh_row = nil -- at a limit: nothing changed, nothing to repaint
                end
            end,
        },
    }
    item.kobo_widget = function(panel, width)
        -- The caption says what the value means; at 100 % that it is normal text.
        item.kobo_caption = FocusDim.visible(plugin) >= 100 and _("100% (normal text)")
            or _("Visibility around the narrated sentence")
        return SpeedRow:new{ panel = panel, item = item, width = width, height = panel.row_h, indent = true }
    end
    return item
end

-- The plugin's pagebuttons.lua (the page-button selects), loaded as
-- speedprefs.lua is.
local button_modules = {}
local function pageButtons(plugin)
    local path = plugin.path or "plugins/audiobook.koplugin"
    if button_modules[path] == nil then
        local ok, module = pcall(dofile, path .. "/pagebuttons.lua")
        button_modules[path] = ok and type(module) == "table" and type(module.choice) == "function"
            and type(module.selects) == "table" and module or false
    end
    return button_modules[path] or nil
end

-- A select row: its value is the current choice, and it opens a page of
-- that select's choices (as Theme & colors › Battery style does), each a
-- radio row with a caption saying what it does.
local function selectRow(PB, plugin, name, row, enabled)
    local function choices()
        local page = { kobo_title = row.text }
        for _i, choice in ipairs(PB.selects[name].choices) do
            local item
            item = {
                text = choice.text, radio = true, kobo_caption = choice.caption,
                checked_func = function() return PB.choice(plugin, name).id == choice.id end,
                callback = function() PB.setChoice(plugin, name, choice.id) end,
            }
            item.kobo_widget = function(panel, width)
                return SpeedRow:new{ panel = panel, item = item, width = width, height = panel.row_h }
            end
            page[#page + 1] = item
        end
        return page
    end
    row.enabled_func = enabled
    row.mandatory_func = function() return PB.choice(plugin, name).text end
    row.sub_item_table_func = choices
    return row
end

-- Audio tab: the page buttons drive narration (the plugin's pagebuttons.lua),
-- and two selects under the switch say what a press and a hold do (disabled
-- while the switch is off). Without the selects (an older plugin), the
-- switch alone.
local function pageButtonsRows(ui)
    local plugin = ui.audiobook
    if not (plugin and plugin.getSetting and plugin.setSetting) then return nil end
    local key = "page_buttons_audio"
    local function on() return plugin:getSetting(key, true) ~= false end
    local item
    item = {
        text = _("Page buttons control audio"), kobo_icon = "volume", menu_item_id = "kobo_page_buttons_audio",
        kobo_caption = _("While the player is in front"),
        help_text = _("The upper button (right in landscape) is volume up."),
        checked_func = on,
        callback = function() plugin:setSetting(key, not on()) end,
        keep_menu_open = true,
    }
    item.kobo_widget = function(panel, width)
        return SpeedRow:new{ panel = panel, item = item, width = width, height = panel.row_h, indent = true }
    end
    local PB = pageButtons(plugin)
    if not PB then return item end
    local press = selectRow(PB, plugin, "press", {
        text = _("Button press"), kobo_icon = "page-button", menu_item_id = "kobo_page_buttons_press",
    }, on)
    local hold = selectRow(PB, plugin, "hold", {
        text = _("Button hold"), kobo_icon = "page-button", menu_item_id = "kobo_page_buttons_hold",
    }, on)
    local headphones = PB.selects.headphones and selectRow(PB, plugin, "headphones", {
        text = _("Headphone buttons"), kobo_icon = "headphones", menu_item_id = "kobo_headphone_buttons",
    })
    return item, press, hold, headphones
end

local function audioRows(ui, get_panel)
    local needs = _("Start narration to use this control.")
    local function active() return player(ui) ~= nil end
    -- Each row hands over to the player's own dialog.
    local function open(method)
        return function(menu)
            local bar = player(ui)
            menu:closeMenu()
            if bar then bar[method](bar) end
        end
    end
    local buttons, button_press, button_hold, headphones = pageButtonsRows(ui)
    local rows = {
        speedRow(ui, get_panel),
        surroundingRow(ui, get_panel) or false,
        {
            text = _("Sleep timer"), kobo_icon = "timer", enabled_func = active, help_text = needs,
            mandatory_func = function()
                local plugin = ui.audiobook
                local remaining = plugin and plugin.getSleepTimerRemaining and plugin:getSleepTimerRemaining() or 0
                if remaining and remaining > 0 then
                    return T(_("%1 min"), math.ceil(remaining / 60))
                end
                return _("Off")
            end,
            -- R18 U9: the picker opens over the panel and the row shows the
            -- result when it closes (Set: the new time; Stop timer: "Off",
            -- with the shared Undo). The chevron opens, as on every row.
            callback = function(menu)
                local plugin = ui.audiobook
                if plugin and plugin._showSleepTimerDialog and plugin._stopSleepTimerWithUndo then
                    plugin:_showSleepTimerDialog(menu)
                else
                    open("onSleepTimer")(menu)
                end
            end,
            keep_menu_open = true,
        },
        {
            text = _("Chapters"), kobo_icon = "pages", enabled_func = active, help_text = needs,
            -- R18 U9: the list opens over the panel; closing it without a
            -- pick returns to this row, and a pick closes the panel too (the
            -- page goes to the chapter).
            callback = function(menu)
                local plugin = ui.audiobook
                local ms = plugin and plugin.media_sync
                if ms and ms.showChapterList and player(ui) then
                    local on_pick = function() menu:closeMenu() end
                    local bar = player(ui)
                    if bar._minimized == false and bar.onChapterList then
                        bar:onChapterList{ on_pick = on_pick }
                    else
                        ms:showChapterList{ on_pick = on_pick }
                    end
                else
                    open("onChapterList")(menu)
                end
            end,
            keep_menu_open = true,
        },
        buttons or false,
        button_press or false,
        button_hold or false,
        headphones or false,
    }
    local list = {}
    for _i, row in ipairs(rows) do if row then list[#list + 1] = row end end
    return list
end

local function textRows(ui, native, group, kind, items)
    local rows = {}
    local function add(row) if row then rows[#rows + 1] = row end end
    if kind == "cre" then
        local font = native("change_font", _("Font"), "type")
        if font then
            font = setmetatable({ mandatory_func = function()
                local name = ui.font and ui.font.font_face
                return name or ""
            end }, { __index = font })
        end
        add(font)
        add(native("font_fine_tune", _("Size"), "type"))
        add(native("line_spacing", _("Line spacing"), "spacing"))
        add(native("h_page_margins", _("Margins"), "margin"))
    elseif kind == "kopt" then
        add(native("zoom_mode_type", _("Zoom"), "search"))
        add(native("trim_page", _("Cropping"), "pages"))
        add(native("contrast", _("Contrast"), "contrast"))
        -- The reflow switch, then the reflow and column options.
        local function reflowRows()
            local list = {}
            local wrap = native("text_wrap")
            if wrap then list[1] = wrap end
            for _, row in ipairs(items("Text › Reflow & OCR")) do list[#list + 1] = row end
            return list
        end
        if #reflowRows() > 0 then
            add(Kobo.groupRow(_("Reflow & columns"), "type", reflowRows))
        end
    end
    -- The Text destination's own rows, then each Text › child destination
    -- (items() appends those once).
    local more = Kobo.groupRow(kind == "kopt" and _("More page options") or _("More text options"), "ellipsis",
        function() return items("Text") end)
    add(more)
    return rows
end

-- A gallery row that also holds native rows the gallery does not list on its
-- own: the destination's rows, then the extras. One row opens directly.
local function withExtras(label, name, glyph, items, extras)
    local kept = {}
    for _, row in ipairs(extras) do if row then kept[#kept + 1] = row end end
    local function rows()
        local list = items(name)
        for _, row in ipairs(kept) do list[#list + 1] = row end
        return list
    end
    local count = #rows()
    if count == 0 then return nil end
    if count == 1 then
        return setmetatable({ text = label, text_func = false, kobo_icon = glyph }, { __index = rows()[1] })
    end
    return Kobo.groupRow(label, glyph, rows)
end

local function homeTabs(ui)
    return function(native, group, _kind, items)
        local tabs = {
            Kobo.tab("library", _("Library"), "library", _("Library"), {
                lastBookCard(ui, native),
                native("history", _("Recently opened"), "clock"),
                group(_("Collections & favorites"), "Library › Collections & favorites", "layers"),
                native("bookmark_browser", _("Browse annotations"), "mark"),
                native("statistics", _("Reading statistics"), "stats"),
            }),
            -- The gallery's ten rows, Theme & colors (after Screen) and About
            -- Fern (last), in order, on one page. The native Document and Device menus open from the
            -- matching rows.
            Kobo.tab("settings", _("Settings"), "setting", _("Settings"), {
                group(_("Library"), "Settings › Library", "library"),
                group(_("Screen"), "Settings › Screen", "sun"),
                ThemeMenu and ThemeMenu.row(native) or nil,
                group(_("Connections"), "Settings › Connections", "wifi"),
                group(_("Controls"), "Settings › Controls", "phone"),
                group(_("Sleep & power"), "Settings › Sleep & power", "sleep"),
                group(_("Audio"), "Settings › Audio", "headphones"),
                withExtras(_("Documents"), "Settings › Documents", "book", items,
                    { native("document", _("Document preferences"), "setting") }),
                group(_("Language, time & units"), "Settings › Language, time & units", "clock"),
                withExtras(_("Device"), "Settings › Device", "system", items,
                    { native("device", _("More device settings"), "setting") }),
                group(_("Lookup & search"), "Settings › Lookup & search", "search"),
                About and About.row() or nil,
            }),
            Kobo.tab("more", _("More"), "ellipsis", _("More options"), {
                -- Gallery order and glyphs.
                group(_("Reading tools"), "More › Reading tools", "book"),
                group(_("Libraries & services"), "More › Libraries & services", "layers"),
                group(_("Maintenance"), "More › Maintenance", "tools"),
                group(_("Help & about"), "More › Help & about", "info"),
                group(_("Power options"), "More › Power options", "power"),
            }),
        }
        -- Ten gallery rows fit the panel. Eleven (Theme & colors or About Fern)
        -- need 7 design px more; twelve (both) need 48 under the 117 px Home
        -- status bar on the Libra Colour, so 52 keeps a few px to spare.
        local extra = (ThemeMenu and 1 or 0) + (About and 1 or 0)
        if extra > 0 then tabs[2].kobo_stretch = extra == 2 and 52 or 7 end
        return tabs
    end
end

-- More › Settings in a book: the plan's rows with Theme & colors after Screen,
-- and About Fern last.
local function settingsRow(native, group, items)
    if not (ThemeMenu or About) or #items("More › Settings") == 0 then
        return group(_("Settings"), "More › Settings", "setting")
    end
    local row = Kobo.groupRow(_("Settings"), "setting", function()
        local rows = items("More › Settings")
        if ThemeMenu then rows = ThemeMenu.insert(rows, ThemeMenu.row(native), _("Screen")) end
        if About then rows[#rows + 1] = About.row() end
        return rows
    end)
    row.kobo_destination = "More › Settings"
    return row
end

-- Fixed-layout books (PDF, DjVu, comics) have no aligned narration: the
-- gallery's note and the plugin's own "Play unaligned audiobook" action.
local function openAudioRow(ui)
    local plugin = ui.audiobook
    if not (plugin and plugin.openAudioFile) then return nil end
    return {
        text = _("Open an audiobook file"), kobo_icon = "file-audio",
        enabled_func = function() return (plugin._init_ok and plugin.media_sync ~= nil) or false end,
        keep_menu_open = true,
        callback = function(menu)
            menu:closeMenu()
            plugin:openAudioFile()
        end,
    }
end

-- Gallery QR7 (reading, approved): bookmark the page in one tap from the
-- Book tab. Stock's own toggle (ReaderBookmark:onToggleBookmark, the
-- dog-ear) runs; the panel stays and the row's ✓ shows the page's state (U9).
local function bookmarkRow(ui)
    local bookmark = ui.bookmark
    if not (bookmark and bookmark.onToggleBookmark and bookmark.isPageBookmarked) then return nil end
    return {
        text = _("Bookmark this page"), kobo_icon = "mark",
        checked_func = function() return bookmark:isPageBookmarked() and true or false end,
        callback = function(menu)
            local annotations = package.loaded.fern_reading_annotations
            if annotations and annotations.togglePageBookmark then
                return annotations.togglePageBookmark(bookmark, menu)
            end
            return bookmark:onToggleBookmark()
        end,
    }
end

local function readerTabs(ui, get_panel)
    return function(native, group, kind, items)
        local audio
        if kind == "kopt" then
            audio = {
                Kobo.noteRow(_("Original narration is available for linked, aligned books.")),
                openAudioRow(ui),
            }
        else
            audio = audioRows(ui, get_panel)
        end
        audio[#audio + 1] = native("audiobook_bluetooth", _("Headphones"), "headphones")
        audio[#audio + 1] = native("audiobook", _("Narration settings"), "setting")
        return {
            Kobo.tab("book", _("Book"), "book", _("This book"), {
                narration(ui),
                group(_("Chapters"), "Book › Chapters", "pages"),
                group(_("Bookmarks & highlights"), "Book › Bookmarks & highlights", "mark"),
                bookmarkRow(ui),
                group(_("Find in book"), "Book › Find in book", "search"),
                group(_("Go to page"), "Book › Go to page", "pages"),
                group(_("Navigation tools"), "Book › Navigate", "skip"),
                group(_("Book details"), "Book › Book details", "book"),
            }),
            Kobo.tab("text", _("Text"), "type", _("Text & layout"), textRows(ui, native, group, kind, items)),
            Kobo.tab("audio", _("Audio"), "headphones", _("Audiobook"), audio),
            -- Gallery order: the listed groups first, Storyteller after them.
            Kobo.tab("more", _("More"), "ellipsis", _("More options"), {
                settingsRow(native, group, items),
                group(_("Library"), "More › Library", "library"),
                group(_("Dictionaries & translation"), "More › Reading tools › Dictionaries & translation", "language"),
                group(_("Reading tools"), "More › Reading tools", "book"),
                group(_("Libraries & services"), "More › Libraries & services", "layers"),
                group(_("Maintenance"), "More › Maintenance", "tools"),
                group(_("Help & about"), "More › Help & about", "info"),
                group(_("Power options"), "More › Power options", "power"),
                group(_("Storyteller"), "More › Storyteller", "account"),
            }),
        }
    end
end

return { home = homeTabs, reader = readerTabs }
end
