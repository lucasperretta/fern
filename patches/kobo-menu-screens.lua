--[[
First screens of the attached panel (approved gallery and FULL-PLAN "First
screens"): the rows of each rail category. Rows bind to live native items
through the native/group/items helpers supplied by KoboMenuPanel.build.
Shared by 2-kobo-menu-panel.lua.
]]
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template

return function(Kobo)
local lfs = require("libs/libkoreader-lfs")

-- Theme & colors (first in Settings). Without its file the row is absent.
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local theme_ok, ThemeMenu = pcall(function() return dofile(directory .. "kobo-theme-menu.lua")(Kobo) end)
if not theme_ok then
    require("logger").warn("Kobo menu panel: Theme & colors unavailable:", ThemeMenu)
    ThemeMenu = nil
end
-- Layout in a book draws itself (FernTextPage.lua). Without its file the
-- category lists stock's options.
local text_ok, TextPage = pcall(dofile, directory .. "FernTextPage.lua")
if not text_ok then
    require("logger").warn("Kobo menu panel: the Layout page is unavailable:", TextPage)
    TextPage = nil
end
-- About Fern (last in More), loaded by the panel; absent without KoboAbout.lua.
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
    -- The Storyteller cover the card shows instead (2-fern-storyteller-covers.lua),
    -- which can arrive after the card was first drawn.
    local Cover = package.loaded.fern_storyteller_cover
    local cover = Cover and Cover.pathFor(path)
    parts[#parts + 1] = cover and (cover .. "@" .. tostring(modified(cover))) or "-"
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
    -- The cover browser has no record of a book its lists never showed, and
    -- Home draws its own tiles. The card then takes the book's Storyteller
    -- cover, title and author (2-fern-storyteller-covers.lua; without that
    -- patch nothing is filled in).
    if not (info and info.has_cover and info.cover_bb) then
        local Cover = package.loaded.fern_storyteller_cover
        if type(Cover) == "table" and type(Cover.bookInfo) == "function" then
            local got, filled = pcall(Cover.bookInfo, path, info)
            if got and type(filled) == "table" then info = filled end
        end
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
    local meta = info and not info.ignore_meta and info or nil
    local title = meta and meta.title or path:match("([^/]+)%.[^./]+$") or path
    return setmetatable({
        kobo_card = {
            label = _("Continue reading"), title = title, detail = meta and meta.authors,
            file = path, author = meta and meta.authors, language = meta and meta.language,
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
        -- What Play is waiting for, or why it failed. An older plugin has only its loading job.
        local request = plugin.narrationWait and plugin:narrationWait()
        if request then return request.failure and "failed" or "waiting", request end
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
        file = ui.document and ui.document.file, author = props.authors, language = props.language,
    }, { __index = function(_card, key)
        local current, job = state()
        if key == "action" then
            return job or current
        elseif key == "wait" then
            return (current == "failed" or current == "waiting") and job or nil
        elseif key == "count" then
            local n, total = job and job.current, job and job.total
            return current == "waiting" and n and total and total > 0 and n <= total and n .. " / " .. total or nil
        elseif key == "glyph" then
            if job then return "x" end
            return current == "playing" and "pause" or "play"
        elseif key == "detail" then
            if current == "failed" then return job.failure end
            if current == "waiting" then return _("Loading audiobook…") end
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
            if current == "waiting" or current == "failed" then
                job.run(current == "failed" and "retry" or "cancel")
                menu:refreshNarrationCard()
            elseif current == "playing" or current == "paused" then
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
local TextWidget, MEDIUM = kit.TextWidget, kit.MEDIUM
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
--   sync     narration is stopped: the same player call the bar ends in. The
--            engine reads the saved speed only when it is created, so this
--            both saves the speed and makes the next start use it
--   setting  the plugin has no player: only the saved speed
-- nil while text-to-speech is on: the row is disabled, as before the speed page.
local function speedTarget(ui)
    local plugin = ui.audiobook
    if not plugin or ttsBar(ui) then return nil end
    local bar = player(ui)
    if bar then return "bar", bar end
    local ms = plugin.media_sync
    if ms and ms.setSpeed then return "sync", ms end
    if plugin.setSetting and plugin.getSetting then return "setting", plugin end
end

local function currentSpeed(ui)
    local kind, target = speedTarget(ui)
    local value
    if kind == "bar" then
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
    -- restarts the audio.
    if math.abs(value - currentSpeed(ui)) < SAME_SPEED then return false end
    local ok, err = pcall(function()
        if kind == "bar" then target:requestSpeed(value)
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
end

function Chips:free()
    if self.cross then self.cross:free() end
    Block.free(self)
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

local function speedPage(ui, prefs, mini)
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
    local dial = { block(Readout), block(Scale), block(Actions), block(Chips) }
    local button
    if mini then
        -- Enter the same Minified player page from the dial. The normal
        -- menu stack keeps this dial (including its edit state) for Back.
        button = { {
            text = _("Speed button"),
            mandatory_func = function()
                return prefs.cornerShown(plugin) and _("On, in Minified player") or _("Off, in Minified player")
            end,
            sub_item_table_func = mini.sub_item_table_func,
            ignored_by_menu_search = true,
        } }
    else
        -- An older plugin without a Minified player page has just this switch.
        button = { block(Label, { text = _("Speed button") }), cornerSwitch(ui, prefs) }
    end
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
            return speedPage(ui, prefs, item.kobo_minified_player)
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
        if item.kobo_icon == "half" and FocusDim.setVisible then
            local ok, numbers = pcall(function()
                return package.loaded.fern_number or dofile(directory .. "FernNumber.lua")
            end)
            if ok and numbers and numbers.row then
                local widget = numbers.row{
                    label = item.text, width = width, owner = panel, min = 0, max = 100, step = 10,
                    get = function() return FocusDim.visible(plugin) end,
                    format = function(value) return tostring(value) .. "%" end,
                    set = function(value)
                        if panel.visible and not panel.closed and ui.audiobook == plugin then
                            FocusDim.setVisible(plugin, value)
                        end
                    end,
                }
                widget.height = widget.height or widget:getSize().h
                return widget
            end
        end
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

local function captionedRow(item)
    item.kobo_widget = function(panel, width)
        return SpeedRow:new{ panel = panel, item = item, width = width, height = panel.row_h }
    end
    return item
end

-- ── Sleep screen cover ──────────────────────────────────────────────────
-- One page for what the Sleep screen shows around a book cover, its shadow and
-- its cropping: a live preview beside the controls. `crop` is the module of
-- 2-sleep-screen-crop.lua, which also composes the real picture, and `book`
-- the open book's settings (nil on Home). The page's parts are the self-drawn
-- rows above: each rebuilds in place when what it shows changed.

-- A composed picture at its own size; it is freed with the widget.
local function pictureWidget(bb, width, height)
    return require("ui/widget/imagewidget"):new{ image = bb, image_disposable = true,
        width = width, height = height, scale_factor = 1 }
end

local function labelOf(choices, id)
    for _i, choice in ipairs(choices) do
        if choice[1] == id then return choice[2] end
    end
end

-- A text that gets smaller, down to a point, before it would be cut short.
local function fitted(spec, size)
    local widget
    for smaller = 0, 5 do
        if widget then widget:free() end
        spec.face = face(floor(size * (1 - smaller * 0.08)))
        widget = TextWidget:new(spec)
        if not widget:isTruncated() then break end
        local copy = {}
        for _i, name in ipairs{ "text", "bold", "fgcolor", "max_width" } do copy[name] = spec[name] end
        spec = copy
    end
    return widget
end

-- A caption, then the current choice between two round buttons. It wraps around.
local Stepper = Block:extend{ enabled = true }

function Stepper:init()
    self:setup(self.label_h + self.row_h)
    local size, reach = u(34), u(14)
    local top = self.label_h + floor((self.row_h - size) / 2)
    self.zones = {
        { sign = -1, glyph = "back", x = 0, y = top, w = size, h = size,
            hit = { x = 0, y = self.label_h, w = size + reach, h = self.row_h } },
        { sign = 1, glyph = "skip", x = self.width - size, y = top, w = size, h = size,
            hit = { x = self.width - size - reach, y = self.label_h, w = size + reach, h = self.row_h } },
    }
    self:build()
end

function Stepper:state() return self.get() end

function Stepper:build()
    local p = kit.palette()
    self.signature = self:state()
    local index = 1
    for i, choice in ipairs(self.choices) do
        if choice[1] == self.signature then index = i end
    end
    self.at = index -- `index` is the panel's, for a row of its own
    local room, count = self.width, nil
    local remark = self.counted and T(_("%1 of %2"), index, #self.choices) or self.note and self.note()
    if remark then
        count = TextWidget:new{ text = remark, face = face(u(12)), fgcolor = p.muted,
            max_width = floor(self.width * 0.6) }
        room = room - count:getSize().w - u(8)
    end
    local caption = fitted({ text = self.text, bold = true, fgcolor = p.green, max_width = room }, u(12))
    self:add(caption, 0, self.label_h - caption:getSize().h)
    if count then self:add(count, self.width - count:getSize().w, self.label_h - count:getSize().h) end
    local name = fitted({ text = self.choices[index][2], bold = MEDIUM, fgcolor = p.ink,
        max_width = self.width - 2 * (self.zones[1].w + u(6)) }, u(16))
    local size = name:getSize()
    self:add(name, floor((self.width - size.w) / 2), self.label_h + floor((self.row_h - size.h) / 2))
    for _i, zone in ipairs(self.zones) do
        local glyph = u(16)
        self:add(icon(zone.glyph, glyph, "ink"), zone.x + floor((zone.w - glyph) / 2),
            zone.y + floor((zone.h - glyph) / 2))
    end
end

function Stepper:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local p, line = kit.palette(), max(1, u(1))
    for _i, zone in ipairs(self.zones) do
        local r = floor(zone.w / 2)
        fillRound(bb, x + zone.x, y + zone.y, zone.w, zone.h, p.step, r)
        outline(bb, x + zone.x, y + zone.y, zone.w, zone.h, line, p.step_line, r)
    end
    self:paintParts(bb, x, y)
    if not self.last then fill(bb, x, y + self.height - line, self.width, line, p.row_line) end
    self._painted = true
end

function Stepper:onTapSelect(_, ges)
    local zone = self._painted and ges and ges.pos and self:zoneAt(ges.pos, self.zones)
    if zone then
        self.set(self.choices[(self.at - 1 + zone.sign) % #self.choices + 1][1])
        self.changed()
    end
    return true
end

-- A caption and the value, then a track with a knob between round − and + buttons. A
-- tap on the track, or a drag, sets the value when the finger lifts.
local Slider = Stepper:extend{}

function Slider:init()
    Stepper.init(self)
    self.knob = u(9)
    local x = self.zones[1].w + u(12) + self.knob
    self.track = { x = x, w = self.width - 2 * x }
    self.ges_events.Slide = { GestureRange:new{ ges = "pan", range = self.dimen } }
    -- The finger may lift, or a quick drag end, away from the track.
    self.ges_events.EndSlide = { GestureRange:new{ ges = "pan_release", range = self.panel.dimen } }
    self.ges_events.SwipeSlide = { GestureRange:new{ ges = "swipe", range = self.dimen } }
end

function Slider:build()
    local p = kit.palette()
    self.signature = self:state()
    local value = TextWidget:new{ text = T("%1%", self.signature), face = face(u(12)), fgcolor = p.ink }
    local size = value:getSize()
    self:add(value, self.width - size.w, self.label_h - size.h)
    local caption = fitted({ text = self.text, bold = true, fgcolor = p.green, max_width = self.width - size.w - u(8) },
        u(12))
    self:add(caption, 0, self.label_h - caption:getSize().h)
    local glyph = u(16)
    for i, zone in ipairs(self.zones) do
        self:add(icon(i == 1 and "minus" or "plus", glyph, "ink"), zone.x + floor((zone.w - glyph) / 2),
            zone.y + floor((zone.h - glyph) / 2))
    end
end

function Slider:paintTo(bb, x, y)
    Stepper.paintTo(self, bb, x, y)
    local p, accent, tint = tones()
    local h, line = max(4, u(5)), max(1, u(1))
    local cy = y + self.label_h + floor(self.row_h / 2)
    local left, top, r = x + self.track.x, cy - floor(h / 2), floor(h / 2)
    local at = floor((self.signature - self.low) / (self.high - self.low) * self.track.w + 0.5)
    fillRound(bb, left, top, self.track.w, h, p.step, r)
    outline(bb, left, top, self.track.w, h, line, p.step_line, r)
    if at > h then
        fillRound(bb, left, top, at, h, tint, r)
        outline(bb, left, top, at, h, line, accent, r)
    end
    local knob, ring = self.knob, max(2, u(1.5))
    disc(bb, left + at - knob, cy - knob, 2 * knob, accent)
    disc(bb, left + at - knob + ring, cy - knob + ring, 2 * (knob - ring), kit.color(0xFF, 0xFF, 0xFF))
end

function Slider:put(value)
    value = max(self.low, min(self.high, self.low + floor((value - self.low) / self.step + 0.5) * self.step))
    if value ~= self.signature then
        self.set(value)
        self.changed()
    end
    return true
end

function Slider:putAt(x)
    return self:put(self.low + (x - self.dimen.x - self.track.x) / self.track.w * (self.high - self.low))
end

function Slider:onTapSelect(_, ges)
    if not (self._painted and ges and ges.pos) then return true end
    local zone = self:zoneAt(ges.pos, self.zones)
    if zone then return self:put(self.signature + zone.sign * self.step) end
    if ges.pos.y < self.dimen.y + self.label_h then return true end
    return self:putAt(ges.pos.x)
end

function Slider:onSlide(_, ges)
    if not self.sliding then
        if not self._painted or ges.direction ~= "east" and ges.direction ~= "west" then return end
        local from = ges.relative and ges.pos.x - ges.relative.x or ges.pos.x
        if from < self.dimen.x + self.zones[1].w or from > self.dimen.x + self.zones[2].x then return end
        self.sliding = true
    end
    return true
end

function Slider:onEndSlide(_, ges)
    if not self.sliding then return end
    self.sliding = nil
    return self:putAt(ges.pos.x)
end

function Slider:onSwipeSlide(_, ges)
    if not self._painted or ges.direction ~= "east" and ges.direction ~= "west" then return end
    self.sliding = nil
    return self:putAt(ges.end_pos and ges.end_pos.x or ges.pos.x)
end

-- A check row of the panel that saves and repaints without a new page layout.
local CheckRow = Row:extend{}

function CheckRow:speedSync()
    if self.item.checked_func() == self.checked then return false end
    local x, y = self.dimen.x, self.dimen.y
    self:free()
    self:init()
    self.dimen.x, self.dimen.y = x, y
    return true
end

function CheckRow:init()
    self.checked = self.item.checked_func()
    Row.init(self)
end

function CheckRow:onTapSelect()
    if self._painted then
        self.item.callback()
        self.changed()
    end
    return true
end

-- The preview over the whole screen: the picture and one round close button.
local FullPreview = InputContainer:extend{
    name = "fern_sleep_cover_preview",
    covers_fullscreen = true,
    dithered = true,
    modal = true,
    stop_events_propagation = true,
}

function FullPreview:init()
    local Device = require("device")
    local Screen = Device.screen
    local w, h = Screen:getWidth(), Screen:getHeight()
    self.dimen = rect(0, 0, w, h)
    self.picture = pictureWidget(self.image, w, h)
    local size, margin = u(41), u(20)
    self.button = { x = w - margin - size, y = margin, w = size, h = size }
    self.cross = icon("x", u(19), "ink")
    self.ges_events = {
        TapClose = { require("ui/gesturerange"):new{ ges = "tap",
            range = rect(self.button.x - margin, 0, size + 2 * margin, size + 2 * margin) } },
    }
    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } }, Menu = { { "Menu" }, event = "Close" } }
    end
end

function FullPreview:paintTo(bb, x, y)
    self.picture:paintTo(bb, x, y)
    local p, b, line = kit.palette(), self.button, max(1, u(1.5))
    local r = floor(b.w / 2)
    fillRound(bb, x + b.x, y + b.y, b.w, b.h, p.paper, r)
    outline(bb, x + b.x, y + b.y, b.w, b.h, line, p.head_line, r)
    local size = self.cross:getSize()
    self.cross:paintTo(bb, x + b.x + floor((b.w - size.w) / 2), y + b.y + floor((b.h - size.h) / 2))
end

function FullPreview:onTapClose()
    -- Dithered: the small preview comes back with this refresh.
    UIManager:close(self, "full", nil, true)
    return true
end
FullPreview.onClose = FullPreview.onTapClose

-- The Frontlight is off while the preview shows, as in sleep. Nothing here may
-- keep the preview from opening or closing.
function FullPreview:withLight(work)
    local ok, err = pcall(function()
        local Device = require("device")
        local power = Device:hasFrontlight() and Device:getPowerDevice()
        if power then work(power, Device) end
    end)
    if not ok then require("logger").warn("Sleep screen cover: Frontlight:", err) end
end

function FullPreview:onShow()
    self:withLight(function(power)
        if not power:isFrontlightOn() then return end
        -- The power device saves and wakes with this state, so both still see the light on.
        power:updateResumeFrontlightState()
        self.light_off = true
        -- Straight to the hardware: no fade, and the chosen Brightness stays stored.
        power:setIntensityHW(power.fl_min)
        power.is_fl_on = false
    end)
end

-- Whoever turns the light on meanwhile (waking does), or wants it off, now owns it.
function FullPreview:onFrontlightStateChanged()
    self:withLight(function(power)
        if power:isFrontlightOn() then self.light_off = nil end
    end)
end

function FullPreview:onFrontlightTurnedOff()
    self.light_off = nil
end

function FullPreview:restoreLight()
    if not self.light_off then return end
    self.light_off = nil
    self:withLight(function(power, Device)
        -- Asleep, the light stays off: waking turns it on.
        if power:isFrontlightOn() or Device.screen_saver_mode then return end
        power:setIntensityHW(power.fl_intensity)
        power.is_fl_on = true
        power:updateResumeFrontlightState()
        -- Sent while the preview still covers the screen, so nothing refreshes for it.
        power:stateChanged()
    end)
end

function FullPreview:onCloseWidget()
    self:restoreLight()
    self.picture:free()
    self.cross:free()
    if self.closed_callback then self.closed_callback() end
end

-- A row that does something, or opens a page, and shows in a few words how it stands.
-- `read` gives its text, caption, value and whether it can be tapped.
local StateRow = SpeedRow:extend{}

function StateRow:init()
    local text, caption, value, on = self.read()
    self.shown = table.concat({ text, caption or "", value or "", tostring(on) }, "\0")
    self.item = { text = text, kobo_caption = caption, kobo_sample = true, enabled = on ~= false,
        mandatory = value, sub_item_table_func = self.opens }
    SpeedRow.init(self)
end

function StateRow:speedSync()
    local text, caption, value, on = self.read()
    if table.concat({ text, caption or "", value or "", tostring(on) }, "\0") == self.shown then return false end
    local x, y = self.dimen.x, self.dimen.y
    self:free()
    self:init()
    self.dimen.x, self.dimen.y = x, y
    return true
end

function StateRow:onTapSelect(...)
    if self.opens then return SpeedRow.onTapSelect(self, ...) end
    if self._painted and self.enabled then
        self.act()
        self.changed()
    end
    return true
end

-- The small live preview, or a short note without a cover to show.
local Preview = Block:extend{ enabled = true, dithers = true }

function Preview:init()
    self.border = max(1, u(1))
    self.box_h = self.picture_h + 2 * self.border
    self.top = u(14)
    -- Its press repaints cover art, so it is dithered as a book card's is.
    self.zone = { item = { kobo_card = { cover = true } }, x = 0, y = self.top, w = self.width, h = self.box_h }
    self:setup(self.top + self.box_h + ut(28))
    self:build()
end

function Preview:state()
    local crop = self.model.crop
    local fill = crop.fill()
    return table.concat({ crop.choice(), tostring(crop.shadow()), crop.mode(), crop.canBlend() and crop.blend() or 0,
        crop.canBlur() and crop.blur() or 0, fill == "ai" and crop.ai and crop.ai.stamp() or "",
        tostring(self.model.book and crop.forced(self.model.book)) }, "\0")
end

function Preview:build()
    local p = kit.palette()
    self.signature = self:state()
    local bb = self.model.picture(self.width - 2 * self.border, self.picture_h)
    self.shown = bb ~= nil
    if bb then
        self:add(pictureWidget(bb, self.width - 2 * self.border, self.picture_h), self.border,
            self.top + self.border)
        local note = TextWidget:new{ text = _("Tap for full screen"), face = face(u(12)), fgcolor = p.muted,
            max_width = self.width }
        self:add(note, floor((self.width - note:getSize().w) / 2), self.top + self.box_h + u(5))
    else
        local width = self.width - 2 * u(14)
        local note = TextBoxWidget:new{ text = self.model.note(), face = face(u(14)), fgcolor = p.muted,
            bgcolor = p.paper, width = width, alignment = "center" }
        self:add(note, u(14), self.top + floor((self.box_h - note:getSize().h) / 2))
    end
end

function Preview:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    self:paintParts(bb, x, y)
    outline(bb, x, y + self.top, self.width, self.box_h, self.border, kit.palette().step_line, 0)
    self._painted = true
end

function Preview:onTapSelect(_, ges)
    if self._painted and self.shown and ges and ges.pos and self:zoneAt(ges.pos, { self.zone }) then
        self.model.openFull()
    end
    return true
end

-- The page's one item: the preview on the left, the controls on the right.
local SleepCover = InputContainer:extend{ enabled = true }

function SleepCover:init()
    local panel, model = self.panel, self.model
    local screen = require("device").screen
    local short, long = min(screen:getWidth(), screen:getHeight()), max(screen:getWidth(), screen:getHeight())
    local border = max(1, u(1))
    local picture_w = u(196)
    local left, gap = picture_w + 2 * border, u(20)
    self.left, self.controls_w = left + gap, self.width - left - gap
    -- Landscape has the width for two columns beside the preview, and not the height for one.
    self.columns = screen:getWidth() > screen:getHeight() and 2 or 1
    self.column_w = self.columns == 2 and floor((self.controls_w - gap) / 2) or self.controls_w
    self.label_h, self.row_h = ut(26), panel.row_h
    -- The height holds the most rows there can be, so that the panel keeps its size when
    -- rows come and go. The largest text makes them a little lower in portrait.
    local function tallest()
        local stepper, checks = self.label_h + self.row_h, (model.book and 2 or 1) * self.row_h
        return self.columns == 2 and max(3 * stepper, stepper + checks) or 4 * stepper + checks
    end
    local room = min(panel.max_h, panel.screen_size.h - panel.top) - panel.head_h - u(12)
    local share = room / tallest()
    if share < 1 then self.label_h, self.row_h = floor(self.label_h * share), floor(self.row_h * share) end
    self[1] = Preview:new{ panel = panel, model = model, width = left,
        picture_h = floor(picture_w * long / short + 0.5) }
    self.places = { { x = 0, y = 0 } }
    self:addControls()
    self.height = max(self[1].height, tallest())
    self.dimen = rect(0, 0, self.width, self.height)
    local ai = model.crop.ai
    if ai then
        -- A picture that arrives, or a check that ends, shows while the page is open.
        self.listener = function() self:changed() end
        ai.listener = self.listener
    end
    -- Cover art refreshes dithered: this joins the refresh that shows the page.
    UIManager:setDirty(nil, function()
        if not self.freed then return "ui", self[1].dimen:copy(), true end
    end)
end

-- The rows that apply to the choices in use, in order, and the column of each in landscape.
function SleepCover:wanted()
    local crop = self.model.crop
    local list = { "fill" }
    if crop.fill() == "ai" then
        list[2] = "again"
        if crop.ai.hasPrevious() then list[3] = "previous" end
        list.second = #list + 1
        list[#list + 1] = "setup"
    else
        if crop.canBlur() then list[#list + 1] = "blur" end
        if crop.canBlend() then list[#list + 1] = "blend" end
        list.second = #list + 1
        list[#list + 1] = "shadow"
    end
    list[#list + 1] = "crop"
    if self.model.book then list[#list + 1] = "book" end
    list.text = table.concat(list, " ")
    return list
end

function SleepCover:control(key, last)
    local crop, book, ai, panel = self.model.crop, self.model.book, self.model.crop.ai, self.panel
    local spec = { key = key, last = last, panel = panel, width = self.column_w, height = self.row_h,
        label_h = self.label_h, row_h = self.row_h, changed = function() self:changed() end }
    local function check(text, get, set)
        -- kobo_sample: no leading glyph, as the narrow column has no room for one.
        spec.item = { text = text, kobo_sample = true, checked_func = get, callback = function() set(not get()) end }
        return CheckRow:new(spec)
    end
    if key == "fill" then
        spec.text, spec.counted, spec.choices = _("Around the cover"), true, crop.FILLS
        spec.get, spec.set = crop.choice, crop.setFill
        return Stepper:new(spec)
    elseif key == "crop" then
        spec.text, spec.choices, spec.get, spec.set = _("Cropping"), crop.MODES, crop.mode, crop.setMode
        return Stepper:new(spec)
    elseif key == "blur" then
        spec.text, spec.get, spec.set = _("Blur"), crop.blur, crop.setBlur
        spec.low, spec.high, spec.step = crop.BLUR_MIN, crop.BLUR_MAX, 25
        return Slider:new(spec)
    elseif key == "blend" then
        spec.text, spec.get, spec.set = _("Blend sides"), crop.blend, crop.setBlend
        spec.low, spec.high, spec.step = 0, crop.BLEND_MAX, 1
        return Slider:new(spec)
    elseif key == "shadow" then
        return check(_("Cover shadow"), crop.shadow, crop.setShadow)
    elseif key == "book" then
        return check(_("Always crop this book"), function() return crop.forced(book) end,
            function(on) crop.setForced(book, on) end)
    elseif key == "again" then
        function spec.read()
            return ai.hasPicture() and _("Make this one again") or _("Make this one now"), ai.note(), nil, ai.canMake()
        end
        spec.act = ai.again
        return StateRow:new(spec)
    elseif key == "previous" then
        function spec.read() return _("Previous version"), nil, nil, ai.canPrevious() end
        spec.act = ai.previous
        return StateRow:new(spec)
    end
    function spec.read() return _("AI setup"), nil, ai.status() end
    function spec.opens() return Kobo.aiSetupPage(ai) end
    return StateRow:new(spec)
end

function SleepCover:addControls()
    local wanted, x, y = self:wanted(), self.left, 0
    self.shown = wanted.text
    for i, key in ipairs(wanted) do
        local column_ends = self.columns == 2 and i + 1 == wanted.second
        if self.columns == 2 and i == wanted.second then x, y = self.left + self.controls_w - self.column_w, 0 end
        local part = self:control(key, column_ends or i == #wanted)
        self[#self + 1] = part
        self.places[#self] = { x = x, y = y }
        y = y + part.height
    end
end

function SleepCover:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    for i, part in ipairs(self) do part:paintTo(bb, x + self.places[i].x, y + self.places[i].y) end
    self._painted = true
end

-- After a change: only the parts that show something else repaint, each in its own area.
-- When rows come or go, all controls do, together.
function SleepCover:changed()
    local panel = self.panel
    if self.freed or not (panel and panel.visible) then return end
    local last = #self
    if self:wanted().text ~= self.shown then
        for i = #self, 2, -1 do
            self[i]:free()
            self[i], self.places[i] = nil, nil
        end
        self:addControls()
        local region = rect(self.dimen.x + self.left, self.dimen.y, self.controls_w, self.height)
        UIManager:setDirty(panel.show_parent, function() return "ui", region end)
        last = 1
    end
    for i = 1, last do
        local part = self[i]
        if part:speedSync() then
            local region, dithers = part.dimen:copy(), part.dithers
            UIManager:setDirty(panel.show_parent, function() return "ui", region, dithers end)
        end
    end
end

function SleepCover:free()
    if self.freed then return end
    self.freed = true
    local ai = self.model.crop.ai
    if ai and ai.listener == self.listener then ai.listener = nil end
    for _i, part in ipairs(self) do part:free() end
    -- A page update builds the page again and keeps the cover; leaving lets it go.
    if self.panel.closed or self.panel.item_table ~= self.model.page then self.model.release() end
end

local function sleepCoverPage(crop, book)
    local page = { kobo_title = _("Sleep screen cover") }
    local model = { crop = crop, book = book, page = page }
    local source, why, full, failed
    local function guarded(work, ...)
        local ok, result, extra = pcall(work, ...)
        if ok then return result, extra end
        if not failed then require("logger").warn("Sleep screen cover: no preview:", result) end
        failed = true
    end
    -- The cover is read once, when the page is first drawn, and kept while it is open.
    function model.picture(width, height)
        if source == nil then
            source, why = guarded(crop.source)
            source = source or false
        end
        return source and guarded(crop.picture, source, width, height) or nil
    end
    function model.note()
        if why == "off" then return _("The Sleep screen is not set to show a book cover.") end
        if why == "none" then return _("No book cover to show.") end
        return _("No preview for this cover.")
    end
    function model.openFull()
        if full then return end
        local screen = require("device").screen
        local w, h = screen:getWidth(), screen:getHeight()
        local bb = model.picture(min(w, h), max(w, h))
        if not bb then return end
        local mode = screen:getRotationMode()
        if w > h and mode % 2 == 1 then
            -- Sleep turns the screen to portrait: show the same pixels in place.
            local turned = guarded(bb.rotatedCopy, bb, 90 * mode)
            bb:free()
            bb = turned
            if not bb then return end
        end
        full = FullPreview:new{ image = bb, closed_callback = function() full = nil end }
        UIManager:show(full, "full")
    end
    function model.release()
        if full then UIManager:close(full, "full") end
        if source then source:free() end
        source = nil
    end
    page[1] = { ignored_by_menu_search = true, kobo_widget = function(panel, width)
        return SleepCover:new{ panel = panel, width = width, model = model }
    end }
    return page
end

-- That row while AI sides need the reader: the caption says so, after a warning sign.
local WarnedRow = SpeedRow:extend{}

function WarnedRow:init()
    self.item = setmetatable({ kobo_caption = self.caption }, { __index = self.item })
    SpeedRow.init(self)
    local caption, size = self.parts[#self.parts], u(15)
    self.parts[#self.parts + 1] = { widget = icon("warning", size, "ink"), x = caption.x,
        y = caption.y + floor((caption.widget:getSize().h - size) / 2) }
    caption.x = caption.x + size + u(4)
end

-- The Sleep screen page's one row for all of it, after Wallpaper.
function Kobo.sleepCropRows(crop, book)
    local item = {
        text = _("Sleep screen cover"), kobo_icon = "grid", menu_item_id = "kobo_sleep_cover",
        mandatory_func = function() return labelOf(crop.FILLS, crop.choice()) end,
        sub_item_table_func = function() return sleepCoverPage(crop, book) end,
    }
    function item.kobo_widget(panel, width)
        local wrong = crop.ai and crop.ai.warning()
        return (wrong and WarnedRow or Row):new{ panel = panel, item = item, width = width, height = panel.row_h,
            caption = crop.whole() and _("AI whole cover is not working") or _("AI sides are not working") }
    end
    return { item }
end

-- ── AI setup ────────────────────────────────────────────────────────────
-- The service that paints AI sides (`ai`, FernAiSides.lua). The API key is never shown:
-- only whether there is one.

-- What is wrong, beside the warning sign, or a plain remark without it.
local Remark = Block:extend{}

function Remark:init()
    local p, pad = kit.palette(), u(12)
    local left = self.warns and u(24) + u(12) or 0
    local text = TextBoxWidget:new{ text = self.text, face = face(u(14)), fgcolor = self.warns and p.ink or p.muted,
        bgcolor = p.paper, width = self.width - left }
    self:setup(text:getSize().h + 2 * pad)
    if self.warns then self:add(icon("warning", u(24), "ink"), 0, pad) end
    self:add(text, left, pad)
end

local function editText(spec)
    local InputDialog = require("ui/widget/inputdialog")
    local dialog
    local function close()
        UIManager:close(dialog)
    end
    local function save(text)
        local wrong = spec.save(text)
        if wrong then
            UIManager:show(require("ui/widget/infomessage"):new{ text = wrong })
            return
        end
        close()
        spec.done()
    end
    local buttons = { { text = _("Cancel"), id = "close", callback = close } }
    if spec.extra then
        buttons[2] = { text = spec.extra, callback = function() spec.extra_action(dialog, save) end }
    end
    buttons[#buttons + 1] = { text = _("Save"), is_enter_default = not spec.multiline,
        callback = function() save(dialog:getInputText()) end }
    dialog = InputDialog:new{ title = spec.title, input = spec.input or "", input_hint = spec.hint,
        description = spec.description, text_type = spec.secret and "password" or nil,
        allow_newline = spec.multiline, use_available_height = spec.multiline, add_scroll_buttons = spec.multiline,
        buttons = { buttons } }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Kobo.aiSetupPage(ai)
    local page = { kobo_title = _("AI setup") }
    local panel_shown
    local fill
    local function update()
        fill()
        local panel = panel_shown
        if panel and not panel.closed and panel.item_table == page then panel:updateItems() end
    end
    -- `refill`: the choice brings or removes another row.
    local function stepper(text, choices, get, set, note, refill)
        return { ignored_by_menu_search = true, kobo_widget = function(panel, width)
            local widget
            widget = Stepper:new{ panel = panel, width = width, label_h = ut(26), row_h = panel.row_h, text = text,
                choices = choices, get = get, set = set, note = note, changed = function()
                    if refill and refill() then return update() end
                    widget:speedSync()
                    local region = widget.dimen:copy()
                    UIManager:setDirty(panel.show_parent, function() return "ui", region end)
                end }
            return widget
        end }
    end
    function fill()
        for i = #page, 1, -1 do page[i] = nil end
        local warning, detail = ai.warning(), ai.detail()
        page[1] = { text = _("Status"), kobo_icon = "info", kobo_widget = function(panel, width)
            panel_shown, ai.listener = panel, update
            return Row:new{ panel = panel, item = page[1], width = width, height = panel.row_h }
        end, mandatory_func = function() return ai.checking() and _("Checking…") or ai.status() end,
            callback = function() end, keep_menu_open = true }
        if warning or detail then
            page[#page + 1] = { ignored_by_menu_search = true, kobo_widget = function(panel, width)
                return Remark:new{ panel = panel, width = width, warns = warning ~= nil, last = true,
                    text = warning and T(_("%1 Covers without a picture show Blurred cover until this works."), warning)
                        or detail }
            end }
            page[#page + 1] = { text = _("Try again"), kobo_icon = "refresh", keep_menu_open = true,
                callback = function()
                    ai.try()
                    update()
                end }
        end
        page[#page + 1] = { text = _("API key"), kobo_icon = "account", keep_menu_open = true,
            mandatory_func = function() return ai.hasKey() and _("Set") or _("Not set") end,
            callback = function()
                editText{ title = _("API key"), secret = true, done = update, save = function(text)
                        if text:match("^%s*$") then return _("Enter the API key of your account with the service.") end
                        return ai.setKey(text)
                    end,
                    description = _("From your account with the service. Each picture is charged there. Anybody who holds this Kobo can read the key."),
                    extra = ai.hasKey() and _("Remove") or nil,
                    extra_action = function(dialog)
                        ai.setKey("")
                        UIManager:close(dialog)
                        update()
                    end }
            end }
        page[#page + 1] = { text = _("Address"), kobo_icon = "link", keep_menu_open = true,
            mandatory_func = function() return ai.address():match("^%a+://([^/]+)") end,
            callback = function()
                editText{ title = _("Address"), input = ai.address(), save = ai.setAddress, done = update,
                    description = _("The service gets the covers and the API key.") }
            end }
        page[#page + 1] = stepper(_("Model"), ai.types(), ai.type, ai.setType, function()
            local instead = ai.instead()
            return instead and T(_("Uses %1 for now"), instead)
        end)
        page[#page + 1] = stepper(_("Quality"), ai.QUALITIES, ai.quality, ai.setQuality)
        -- A model looks at each new picture, and it is painted again if its sides don't fit.
        local checks = ai.check() ~= "off"
        page[#page + 1] = stepper(_("Check the result"), ai.CHECKS, ai.check, ai.setCheck, nil,
            function() return checks ~= (ai.check() ~= "off") end)
        if checks then
            page[#page + 1] = stepper(_("Checked by"), ai.checkers(), ai.checker, ai.setChecker, function()
                local instead = ai.checkerInstead()
                return instead and T(_("Uses %1 for now"), instead)
            end)
        end
        page[#page + 1] = { text = _("Instructions"), kobo_icon = "note", keep_menu_open = true,
            mandatory_func = function() return ai.ownInstructions() and _("Your own") or _("Default") end,
            callback = function()
                editText{ title = _("Instructions"), input = ai.instructions(), multiline = true, done = update,
                    save = ai.setInstructions, extra = _("Reset to default"),
                    extra_action = function(dialog) dialog:setInputText(ai.defaultInstructions(), true) end }
            end }
    end
    fill()
    ai.refresh()
    return page
end

-- A select row: its value is the current choice, and it opens a page of
-- that select's choices (as Theme & colors › Battery style does), each a
-- radio row with a caption saying what it does.
local function selectRow(PB, plugin, name, row, enabled)
    local function choices()
        local page = { kobo_title = row.text }
        for _i, choice in ipairs(PB.selects[name].choices) do
            page[#page + 1] = captionedRow{
                text = choice.text, radio = true, kobo_caption = choice.caption,
                checked_func = function() return PB.choice(plugin, name).id == choice.id end,
                callback = function() PB.setChoice(plugin, name, choice.id) end,
            }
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
-- while the switch is off). Above the hold, Act on button down, which also
-- governs page turns without narration: on, a hold does nothing and its row is
-- disabled. Without the selects (an older plugin), the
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
    -- An older plugin has no such setting.
    local on_down = PB.actsOnDown and function() return PB.actsOnDown(plugin) end
    local down = on_down and captionedRow{
        text = _("Act on button down"), kobo_icon = "page-button", menu_item_id = "kobo_page_buttons_on_down",
        kobo_caption = _("When on, holding a button does nothing"),
        help_text = _("Page turns and audio, without waiting for a hold."),
        checked_func = on_down,
        callback = function() plugin:setSetting(PB.DOWN_KEY, not on_down()) end,
        keep_menu_open = true,
    }
    local hold = selectRow(PB, plugin, "hold", {
        text = _("Button hold"), kobo_icon = "page-button", menu_item_id = "kobo_page_buttons_hold",
    }, function() return on() and not (on_down and on_down()) end)
    local headphones = PB.selects.headphones and selectRow(PB, plugin, "headphones", {
        text = _("Headphone buttons"), kobo_icon = "headphones", menu_item_id = "kobo_headphone_buttons",
    })
    return item, press, hold, headphones, down
end

local function audioRows(ui, get_panel)
    local needs = _("Start narration to use this control.")
    local function active() return player(ui) ~= nil end
    local function timerLeft()
        local plugin = ui.audiobook
        return plugin and plugin.getSleepTimerRemaining and plugin:getSleepTimerRemaining() or 0
    end
    -- Each row hands over to the player's own dialog.
    local function open(method)
        return function(menu)
            local bar = player(ui)
            menu:closeMenu()
            if bar then bar[method](bar) end
        end
    end
    local buttons, button_press, button_hold, headphones, button_down = pageButtonsRows(ui)
    local focus = focusDim(ui.audiobook)
    local dim = focus and focus.selects and focus.selects.mode and selectRow(focus, ui.audiobook, "mode", {
        text = _("Dim text"), kobo_icon = "contrast", menu_item_id = "kobo_focus_mode",
    })
    local rows = {
        speedRow(ui, get_panel),
        surroundingRow(ui, get_panel) or false,
        dim or false,
        {
            text = _("Sleep timer"), kobo_icon = "timer", help_text = needs, kobo_chevron = true,
            -- A timer started on Home runs before narration starts: it can be stopped here then too.
            enabled_func = function() return active() or timerLeft() > 0 end,
            mandatory_func = function()
                local remaining = timerLeft()
                if remaining > 0 then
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
            text = _("Chapters"), kobo_icon = "list", enabled_func = active, help_text = needs,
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
        button_down or false,
        button_hold or false,
        headphones or false,
    }
    return rows
end

local function proxy(row, fields)
    if row then return setmetatable(fields, { __index = row }) end
end

local function destination(row, name)
    if row then return proxy(row, { kobo_page = name }) end
end

local function page(label, glyph, rows)
    local visible = {}
    for i = 1, table.maxn(rows) do
        if rows[i] then visible[#visible + 1] = rows[i] end
    end
    if #visible > 0 then return Kobo.groupRow(label, glyph, function() return visible end) end
end

-- Project the grid editor without copying a setting or keeping an old
-- orientation alive after switching layouts. Leave the stock menu intact.
local function gridRows(native, items)
    local grid = native("library_grid_layout")
    local current, hardcover
    local covers = items("Home › Covers & shelves")
    if grid and grid.kobo_panel_sub_item_table_func then
        local function split(rows)
            local out = { kobo_title = _("Rows & columns") }
            for _i, row in ipairs(rows) do
                if row.text == _("Show current book") then current = row
                elseif row.text == _("Hardcover") then hardcover = row
                else
                    if row.text == _("Rows") then row.kobo_icon = "rows"
                    elseif row.text == _("Crop tolerance") then row.kobo_icon = "crop" end
                    out[#out + 1] = row
                end
            end
            if rows.refresh_func then out.refresh_func = function() return split(rows.refresh_func()) end end
            return out
        end
        local build = grid.sub_item_table_func
        split(build())
        grid = proxy(grid, { sub_item_table_func = function() return split(build()) end })
    end
    if hardcover then table.insert(covers, math.min(2, #covers + 1), hardcover) end
    return grid, current, page(_("Covers & shelves"), "shelf", covers)
end

local function settingsRows(native, group, home)
    return {
        -- Night mode is on Theme & colors. Without that page it keeps its own row.
        destination(ThemeMenu and ThemeMenu.row(native) or native("night_mode"), "theme"),
        group(_("Screen & light"), "Settings › Screen & light", "sun"),
        native("screensaver"),
        group(_("Connections"), "Settings › Connections", "wifi"),
        not home and group(_("Reading"), "Settings › Reading", "book"),
        group(_("Document preferences"), "Settings › Document preferences", "setting"),
        group(_("Controls"), "Settings › Controls", "tap"),
        group(_("Sleep & power"), "Settings › Sleep & power", "power"),
        group(_("System & language"), "Settings › System & language", "globe"),
    }
end

-- Fixed-layout books (PDF, DjVu, comics) have no aligned narration: the
-- gallery's note and the plugin's own "Play unaligned audiobook" action.
local function openAudioRow(ui)
    local plugin = ui.audiobook
    if not (plugin and plugin.openAudioFile) then return nil end
    return {
        text = _("Open a separate recording"), kobo_icon = "file-audio",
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
        text = _("Bookmark this page"), kobo_icon = "mark-add",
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

-- Audiobook Read-Along supplies anonymous children. Match the actual
-- translated names, never positions. Unrecognized additions remain reachable.
local function audioMenu(ui, native, kind, get_panel)
    local source = native("audiobook", _("Narration settings"), "setting")
    local children = source and source.sub_item_table
    local tr = package.loaded.audiobook_gettext or _
    local settings
    for _, row in ipairs(children or {}) do
        if row.text == tr("General settings") then settings = row end
    end
    local live = audioRows(ui, get_panel)
    if not (settings and settings.sub_item_table) then
        -- The plugin's diagnostic menu, or an older installation.
        local fallback = {}
        if not source and not ui.audiobook then
            fallback[1] = Kobo.noteRow(_("Audio needs Audiobook Read-Along. Enable it in Manage plugins."))
        elseif kind == "cre" then
            fallback[1] = narration(ui)
            for i, row in ipairs(live) do fallback[i + 1] = row end
        elseif kind == "kopt" then
            fallback[1] = Kobo.noteRow(_("Original narration is available for linked, aligned books."))
            fallback[2] = openAudioRow(ui)
        end
        fallback[12] = source
        return Kobo.tab("audio", _("Audio"), "headphones", _("Audio"), fallback)
    end
    live[1].text, live[5].text = _("Playback speed"), _("Audio chapters")
    local chapters = live[5]
    chapters.kobo_plain_action = true
    chapters.mandatory_func = function()
        if not chapters.enabled_func() then return chapters.help_text end
    end
    local named, rest, support = {}, {}, {}
    local function take(label, title, icon)
        local row = named[label]
        named[label] = nil
        if not row then return end
        if not title then return row end
        return proxy(row, { text = title, text_func = false, kobo_icon = icon })
    end
    local function command(row)
        return proxy(row, { kobo_plain_action = true })
    end
    local function add(row)
        if row == settings then return end
        local name = row.text
        if row.text_func then
            local ok, value = pcall(row.text_func)
            if ok then name = value end
        end
        if type(name) ~= "string" then rest[#rest + 1] = row return end
        if name == tr("Highlight words") or name == tr("Pause reading when a menu opens")
                or name == tr("Allow speaker playback without Bluetooth")
                or name:find(tr("Audio output (PocketBook): %1"):match("^(.-)%%1") or "Audio output (PocketBook)", 1, true) == 1
                or name == tr("Highlight sentences") or name == tr("Auto-advance pages") then return end
        for _, key in ipairs{ "Corner player: Back", "Corner player: Skip", "Page buttons: press",
                "Page buttons: hold", "Headphone buttons" } do
            local prefix = tr(key) .. " ("
            if name:find(prefix, 1, true) == 1 then
                local read = row.text_func
                if read then
                    row = proxy(row, { mandatory_func = function() return read():sub(#prefix + 1, -2) end })
                end
                name = tr(key)
                break
            end
        end
        for _, key in ipairs{ "Highlight style: %1", "Surrounding text: %1", "Player opens as: %1",
                "Corner player opacity: %1%", "Overlay sync offset: %1 s" } do
            local prefix = tr(key):match("^(.-)%%1")
            if row.text_func and prefix and prefix ~= "" and name:find(prefix, 1, true) == 1 then
                local read = row.text_func
                row = proxy(row, { text = prefix:gsub(":%s*$", ""), text_func = false,
                    mandatory_func = function() return read():sub(#prefix + 1) end })
                name = tr(key)
                break
            end
        end
        if named[name] then rest[#rest + 1] = row else named[name] = row end
    end
    -- The cache name reads storage. Keep it lazy until its page opens, also for the search.
    for _, row in ipairs(children) do
        if row.text_func and row.keep_menu_open and not row.enabled_func and row.callback then
            support[#support + 1] = proxy(row, { kobo_search_name = tr("Audiobook cache") })
        else add(row) end
    end
    for _, row in ipairs(settings.sub_item_table) do add(row) end
    local shelf = take(tr("Audiobookshelf"), _("Audiobookshelf"), "audioshelf")
    if shelf then
        shelf.kobo_chevron = true
        shelf.ignored_by_menu_search = true -- its page makes a folder when it is built
    end
    local margins = take(tr("Lock Fern page margins"), _("Lock Fern page margins"), "lock")
    local recorder = page(_("Session recorder"), "record", {
        command(take(tr("Start session recorder")) or take(tr("Stop session recorder"))), take(tr("Session recorder settings")),
    })
    -- The plugin has one command whose meaning changes during playback.
    -- Recheck the registration even between a tap and the next UI tick.
    local function mediaCommand(name, title, glyph)
        local original = take(tr(name))
        if not original then return end
        return proxy(original, {
            text = title, text_func = false, kobo_icon = glyph, kobo_plain_action = true,
            kobo_current = function()
                return not original.text_func or original.text_func() == tr(name)
            end,
        })
    end
    local play = mediaCommand("Play aligned/enriched audiobook", _("Play a read-along book"), "readalong")
    local open = mediaCommand("Open the player", _("Open the player"), "player")
    local plugin = ui.audiobook
    if open and plugin and plugin.openNarrationPlayer then
        -- The stock command also starts narration when expansion fails.
        -- This row is only Open, even if the player vanishes during close.
        open.keep_menu_open = true
        open.callback = function(menu)
            menu:closeMenu()
            plugin:openNarrationPlayer()
        end
    end
    local separate = command(take(tr("Play unaligned audiobook"), _("Play a separate recording"), "file-audio"))
    local playlist = command(take(tr("Start music playlist"), _("Start a playlist"), "list"))
    local behavior = page(_("Playback behavior"), "setting", { take(tr("Keep playing when lid is closed")) })
    local buttonRows = {}
    for i, name in ipairs{ "Page buttons control audio", "Page buttons: press", "Page buttons: act on button down",
            "Page buttons: hold", "Headphone buttons" } do
        local row = take(tr(name))
        buttonRows[i] = live[i + 5] or row
    end
    local captions = { _("Off keeps them for page turns"), _("A short press"),
        _("When on, holding a button does nothing"), _("A long press"), _("What next and previous do") }
    local glyphs = { "page-button", "tap", "page-button", "timer", "headphones" }
    for i, row in pairs(buttonRows) do
        if row then
            row = proxy(row, { kobo_caption = captions[i], kobo_icon = glyphs[i] })
            buttonRows[i] = captionedRow(row)
        end
    end
    local timer = take(tr("Sleep timer"))
    if timer then
        local remaining = timer.mandatory_func
        timer = proxy(timer, { kobo_icon = "timer", kobo_plain_action = true, mandatory_func = function()
            return remaining and remaining() or _("Off")
        end })
    end
    local suspend = take(tr("Put device to sleep when timer ends"), _("Put device to sleep when timer ends"), "sleep")
    local surround = take(tr("Surrounding text: %1"), _("Surrounding text"), "half")
    if live[2] then live[2].kobo_icon = "half" end
    if live[3] then live[3].kobo_icon = "dim" end
    local highlight = page(_("Narration highlight"), "highlight", {
        take(tr("Highlight style: %1"), _("Highlight style"), "brush"), live[3], live[2] or surround,
    })
    if highlight then
        local captions = {
            [_("Highlight style")] = _("How the sentence is marked"),
            [_("Dim text")] = _("Around the sentence, or only after it"),
        }
        for _i, row in ipairs(highlight.sub_item_table_func()) do
            if captions[row.text] then
                row.kobo_caption = captions[row.text]
                captionedRow(row)
            end
        end
    end
    local follow = page(_("Following the narration"), "readalong", {
        take(tr("Follow narration page (aligned)"), _("Follow narration page (aligned)"), "pages"),
        take(tr("Double tap a word to play its narration"), _("Double tap a word to play its narration"), "tap"),
        take(tr("Group short cues (e-ink)"), _("Group short narration cues"), "group"),
        take(tr("Overlay sync offset: %1 s"), _("Narration timing offset"), "offset"),
    })
    local playerSettings = page(_("Player settings"), "setting", {
        take(tr("Player opens as: %1"), _("Player opens as"), "player"),
        take(tr("Keep player space"), _("Keep player space"), "spacing"),
        take(tr("Keep the audiobook bar"), _("Keep the audiobook bar"), "lock"),
        take(tr("Keep status bars during read-aloud"), _("Keep status bars during read-aloud"), "footer"),
        take(tr("Back and Skip on the classic bar"), _("Back and Skip on the classic bar"), "back"),
    })
    if playerSettings then
        local captions = {
            [_("Player opens as")] = _("What shows when playback starts"),
            [_("Keep player space")] = _("Before playback starts"),
            [_("Keep the audiobook bar")] = _("After playback stops"),
            [_("Keep status bars during read-aloud")] = _("The status bar and the reading footer stay on the page"),
            [_("Back and Skip on the classic bar")] = _("Outside read-along only"),
        }
        for _i, row in ipairs(playerSettings.sub_item_table_func()) do
            row.kobo_caption = captions[row.text]
            captionedRow(row)
        end
    end
    local speedButton = take(tr("Corner player: Speed button"), _("Speed button"), "speed")
    local mini = page(_("Minified player"), "minified", {
        speedButton,
        take(tr("Corner player: Back"), _("Back interval"), "back"),
        take(tr("Corner player: Skip"), _("Skip interval"), "skip"),
        take(tr("Corner player opacity: %1%"), _("Minified player opacity"), "contrast"),
    })
    if speedButton then live[1].kobo_minified_player = mini end
    support[#support + 1] = command(take(tr("Generate bug report")))
    support[#support + 1] = command(take(tr("About / Debug info")))
    for _, row in ipairs(rest) do support[#support + 1] = row end
    local keys = {}
    for key in pairs(named) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do support[#support + 1] = named[key] end
    local pdf = kind == "kopt"
    local file = pdf and (proxy(separate, { text = _("Open a separate recording") }) or openAudioRow(ui))
    local playback = page(_("Playback & recordings"), "speed", {
        kind and live[1], not pdf and play, not file and separate, playlist, behavior,
        page(_("Audio cache & support"), "tools", support),
    })
    if file then file.kobo_plain_action = true end
    live[4].kobo_plain_action = true
    local audio = Kobo.tab("audio", _("Audio"), "headphones", _("Audio"), {
        kind == "cre" and narration(ui), open, file, kind == "cre" and live[5],
        playback, not pdf and highlight, not pdf and follow, page(_("Page & headphone buttons"), "page-button", buttonRows),
        destination(kind == "cre" and player(ui) and live[4] or timer or live[4], "timer"), suspend, playerSettings, mini,
    })
    local active = player(ui) ~= nil
    local media = open or play
    audio.kobo_playback = playback
    audio.kobo_audio_changed = function()
        return active ~= (player(ui) ~= nil) or (media and not media.kobo_current())
    end
    return audio, shelf, margins, recorder
end

local function signedIn()
    local account = G_reader_settings:readSetting("storyteller_sync")
    return type(account) == "table" and type(account.server_url) == "string" and account.server_url ~= ""
        and type(account.auth_token) == "string" and account.auth_token ~= ""
end

local function sharedTabs(tabs, ui, native, group, kind, items, get_panel)
    local audio, shelf, margins, recorder = audioMenu(ui, native, kind, get_panel)
    tabs[#tabs + 1] = audio
    local story = native("storyteller_sync", _("Storyteller"), "book-check")
    local function status()
        if signedIn() then return _("Signed in") end
        if (ui.storytellersync and ui.storytellersync.device_auth_polling)
                or (Kobo.storyteller and Kobo.storyteller.waiting and Kobo.storyteller.waiting(ui)) then
            return _("Waiting for approval…")
        end
        return _("Signed out")
    end
    tabs[#tabs + 1] = Kobo.tab("accounts", _("Accounts"), "account", _("Accounts"), {
        proxy(story, { mandatory_func = status, kobo_mark_func = signedIn, kobo_page = "storyteller" }), native("progress_sync"), shelf, native("calibre"),
        native("cloudstorage"), native("cloud_storage"), native("find_book_in_calibre_catalog"),
        group(_("Catalogs & articles"), "Accounts › Catalogs & articles", "news"),
    })
    local settings = settingsRows(native, group, not kind)
    if margins then
        local docs = items("Settings › Document preferences")
        table.insert(docs, 1, margins)
        settings[6] = page(_("Document preferences"), "setting", docs)
    end
    tabs[#tabs + 1] = Kobo.tab("settings", _("Settings"), "gear", _("Settings"), settings)
    local support = items("More › Support & diagnostics")
    support[#support + 1] = recorder
    tabs[#tabs + 1] = Kobo.tab("more", _("More"), "ellipsis", _("More"), {
        native("search_menu"), native("statistics"), native("read_timer"),
        group(_("Annotations & files"), "More › Annotations & files", "folder"),
        group(_("Words & translation"), "More › Words & translation", "language"),
        group(_("Plugins & profiles"), "More › Plugins & profiles", "puzzle"),
        page(_("Support & diagnostics"), "support", support),
        native("about") or About and About.row(),
    })
    return tabs
end

local function homeTabs(ui, get_panel)
    local storage_unavailable
    return function(native, group, kind, items)
        local grid, current, covers = gridRows(native, items)
        local storage = native("storage")
        local pages = package.loaded.fern_panel_pages
        if not storage and pages and pages.storage and pages.storage.open
                and not storage_unavailable then
            storage = { text = _("Storage"), kobo_icon = "hard-drive", menu_item_id = "fern_storage",
                mandatory_func = pages.storage.status,
                kobo_provider_only = function() storage_unavailable = true end }
        end
        local home = Kobo.tab("home", _("Home"), "grid", _("Home"), {
            lastBookCard(ui, native), native("history"), destination(native("collections"), "collections"), grid, current,
            native("library_reading_progress"), covers,
            group(_("File browser settings"), "Home › File browser settings", "folder"),
            destination(storage, "storage"),
        })
        return sharedTabs({ home }, ui, native, group, kind, items, get_panel)
    end
end

local function layoutTab(ui, native, kind, items, get_panel)
    local function scoped(id, label, glyph)
        local row = native(id, label, glyph)
        -- "New books too…" below these pages sets the default instead of a hold.
        if row and row.kobo_option then row.kobo_scoped = true end
        return row
    end
    -- The rows are built before their panel is.
    local ctx = setmetatable({ ui = ui, kind = kind, native = scoped }, { __index = function(_self, key)
        if key == "panel" then return get_panel and get_panel() end
    end })
    local rows = TextPage and TextPage.list(ctx)
    local tab = Kobo.tab("text", _("Layout"), "type", _("Layout"), rows or items("Layout"))
    if rows then
        tab.mount_text = function(panel) return TextPage.mount(panel, scoped, kind) end
        tab.text_strip = function(panel, width)
            return TextPage.scopeRow({ ui = ui, kind = kind, native = scoped, panel = panel, owner = panel.show_parent }, width)
        end
        tab.text_cut = function(edge, width, paint) return TextPage.cutLine(ui, edge, width, paint) end
    end
    return tab
end

local function readerTabs(ui, get_panel)
    return function(native, group, kind, items)
        local other = items("Book › Other books")
        for i, row in ipairs(other) do
            if row.id == "collections" then other[i] = destination(row, "collections") end
        end
        local find = group(_("Find in book"), "Book › Find in book", "search")
        local adapter = package.loaded.fern_reading_find
        if adapter and adapter.group then find = adapter.group(ui, find) end
        local book = Kobo.tab("book", _("Book"), "book", _("Book"), {
            native("table_of_contents"), native("go_to"),
            find,
            destination(group(_("Bookmarks & highlights"), "Book › Bookmarks & highlights", "mark"), "marks"),
            bookmarkRow(ui), group(_("Browse pages"), "Book › Browse pages", "map"),
            group(_("Book details"), "Book › Book details", "info"),
            page(_("Other books"), "library", other),
        })
        return sharedTabs({ book, layoutTab(ui, native, kind, items, get_panel) }, ui, native, group, kind, items, get_panel)
    end
end

return { home = homeTabs, reader = readerTabs }
end
