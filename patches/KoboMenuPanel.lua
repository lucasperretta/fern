--[[
Attached swipe panel for KOReader Home and the reader (approved Kobo redesign).

The panel is a TouchMenu subclass. Item selection, holds, checkmarks, radio
rows, keep_menu_open, sub-menus, Back and closing all run through the stock
TouchMenu methods, so every native callback receives a touchmenu instance and
keeps its behavior. Only the layout differs: a narrow captioned rail on the
left with Exit at its foot, a serif heading with Back, the Fern pill (About Fern)
and ×, and full-width rows.

Destinations come from kobo-menu-plan.lua (generated from the design
inventory). Native items are looked up by id in the host's live menu tree.
Registered items that the plan does not place stay reachable under More.
]]
local BD = require("ui/bidi")
local BB = require("ffi/blitbuffer")
local ConfigDialog = require("ui/widget/configdialog")
local Device = require("device")
local Event = require("ui/event")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local IconWidget = require("ui/widget/iconwidget")
local ImageWidget = require("ui/widget/imagewidget")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local TouchMenu = require("ui/widget/touchmenu")
local UIManager = require("ui/uimanager")
-- Plain label: stock Menu.getMenuText appends a sub-menu glyph the rows draw as a chevron.
local function getMenuText(item)
    -- A native label may include a state the panel draws in its own column.
    if item.kobo_panel_label then return item.kobo_panel_label end
    local text = item.text
    if item.text_func then text = item.text_func() end
    return text or ""
end
local _ = require("gettext")
local Screen = Device.screen

-- Stock TextWidget blits glyphs with colorblitFrom, which turns a color
-- into its gray equivalent (TextBoxWidget keeps it). On a color screen,
-- colored text here is blitted as RGB32 so the gallery's green survives.
do
    local RenderText = require("ui/rendertext")
    local StockText = TextWidget
    TextWidget = StockText:extend{}
    function TextWidget:paintTo(bb, x, y)
        if BB.isColor8(self.fgcolor) or not self.use_xtext or not Screen:isColorEnabled()
                or not bb.colorblitFromRGB32 then
            return StockText.paintTo(self, bb, x, y)
        end
        self:updateSize()
        if self._is_empty then return end
        if not self._xshaping then
            self._xshaping = self._xtext:shapeLine(self._shape_start, self._shape_end,
                self._shape_idx_to_substitute_with_ellipsis)
        end
        local text_width = bb:getWidth() - x
        if self.max_width and self.max_width < text_width then text_width = self.max_width end
        local pen_x, baseline = 0, self.forced_baseline or self._baseline_h
        for _, xglyph in ipairs(self._xshaping) do
            if pen_x >= text_width then break end
            local glyph_face = self.face.getFallbackFont(xglyph.font_num)
            local glyph = RenderText:getGlyphByIndex(glyph_face, xglyph.glyph, self.bold)
            bb:colorblitFromRGB32(glyph.bb, x + pen_x + glyph.l + xglyph.x_offset,
                y + baseline - glyph.t - xglyph.y_offset, 0, 0,
                glyph.bb:getWidth(), glyph.bb:getHeight(), self.fgcolor)
            pen_x = pen_x + xglyph.x_advance
        end
    end
end

local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local has_rounded, roundedBuffer = pcall(dofile, directory .. "FernRoundedCorners.lua")
local has_hardcover, hardcoverCover = pcall(dofile, directory .. "FernHardcoverCover.lua")
-- Color tokens come from the shared theme (Settings › Theme & colors).
local Theme = package.loaded.kobo_theme or dofile(directory .. "KoboThemeLoad.lua")
local Plan = dofile(directory .. "kobo-menu-plan.lua")
local has_settings_glyphs, SettingsGlyphs = pcall(dofile, directory .. "KoboSettingsGlyphs.lua")
local icon_dir = directory .. "kobo-menu-icons/"

local M = {}

-- ── Geometry, color and type ────────────────────────────────────────────
-- Design units are CSS pixels of the approved 568 px wide preview.
local function scale()
    return math.min(Screen:getWidth(), Screen:getHeight()) / 568
end

local function u(n)
    return math.floor(n * scale() + 0.5)
end

-- Larger UI text (a screen DPI override) enlarges type and the rows that hold
-- it; the rail and panel frame keep their geometry.
local function textBoost()
    local base = math.ceil(1000 * math.min(Screen:getWidth(), Screen:getHeight()) / 600)
    local boost = Screen:scaleBySize(1000) / base
    return math.max(0.85, math.min(1.6, boost))
end

-- Text-bearing heights: design units scaled with the type.
local function ut(n)
    return math.floor(n * scale() * textBoost() + 0.5)
end

local function rect(x, y, w, h)
    return Geom:new{ x = x, y = y, w = w, h = h }
end

local rgb, keep_hues = false, false
local function color(r, g, b)
    if rgb then
        if keep_hues then
            -- Night mode keeps the hue through inversion. See KoboTheme.rotate.
            local sum = math.max(r, g, b) + math.min(r, g, b)
            r, g, b = sum - r, sum - g, sum - b
        end
        return BB.ColorRGB32(r, g, b, 0xFF)
    end
    return BB.Color8(math.floor(0.299 * r + 0.587 * g + 0.114 * b + 0.5))
end

local function token(c)
    return color(c[1], c[2], c[3])
end

-- Fills and outlines in either color mode.
local function fill(bb, x, y, w, h, c)
    if rgb then bb:paintRectRGB32(x, y, w, h, c) else bb:paintRect(x, y, w, h, c) end
end

local function fillRound(bb, x, y, w, h, c, r)
    if rgb then bb:paintRoundedRectRGB32(x, y, w, h, c, r) else bb:paintRoundedRect(x, y, w, h, c, r) end
end

local function outline(bb, x, y, w, h, bw, c, r)
    if rgb then bb:paintBorderRGB32(x, y, w, h, bw, c, r) else bb:paintBorder(x, y, w, h, bw, c, r) end
end

local palette
local function colors()
    -- Recomputed per update so a color-rendering toggle or a theme change takes effect.
    rgb = Screen.isColorEnabled and Screen:isColorEnabled() and true or false
    -- The theme's tokens; Sage at Medium reproduces the gallery's constants (the default is Strong).
    local t = Theme.resolved()
    keep_hues = rgb and t.hues and true or false
    -- The panel's fixed neutrals (lines, edge, muted text) are warm grays and
    -- invert with the rest of the screen at night, as on the other sheets.
    local neutral = color
    palette = {
        paper = token(t.paper),
        rail = token(t.rail),
        rail_active = token(t.rail_active),
        rail_line = token(t.rail_line),
        green = token(t.label), -- card labels
        accent = token(t.accent),
        fill = token(Theme.primaryFill and Theme.primaryFill(t.accent) or t.accent),
        mark = token(t.rail_mark),
        ink = token(t.ink),
        -- Ink, muted text (#525849), disabled gray, the row rule and the
        -- outline are the theme's shared tokens, as on the sheets and popups.
        muted = token(t.muted),
        disabled = token(t.disabled),
        row_line = neutral(t.row_line[1], t.row_line[2], t.row_line[3]),
        -- Deliberately darker than the sheets' shared header rule (#8e9486):
        -- the panel's header sits on the tinted rail and card (CR3).
        head_line = neutral(0x74, 0x7D, 0x6E),
        edge = neutral(t.edge[1], t.edge[2], t.edge[3]),
        card = token(t.card),
        card_line = token(t.card_line),
        exit_line = neutral(0xA9, 0xB2, 0xA0),
        step = token(t.step),
        step_line = token(t.step_line),
    }
    return palette
end

-- The gallery's medium (500–550) weight: Noto ships Regular and Bold only,
-- so medium text uses KOReader's synthesized bold of the regular face.
local MEDIUM = Font.FORCE_SYNTHETIZED_BOLD or true

-- The bundled serif lives in fonts/noto/ (as stock's fontmap names it); a bare
-- file name makes Font:getFace scan every font folder. Without the bundled copy,
-- fall back to that search by bare name.
local serif_file
local function serifFile()
    if serif_file then return serif_file end
    serif_file = "NotoSerif-Regular.ttf"
    local ok, FontList = pcall(require, "fontlist")
    local dir = ok and type(FontList) == "table" and rawget(FontList, "fontdir")
    if type(dir) == "string" then
        local lfs_ok, lfs = pcall(require, "libs/libkoreader-lfs")
        if lfs_ok and lfs.attributes(dir .. "/noto/NotoSerif-Regular.ttf", "mode") == "file" then
            serif_file = "noto/NotoSerif-Regular.ttf"
        end
    end
    return serif_file
end
M.serifFile = serifFile

-- px is a device size for the reference type; Font:getFace rescales by
-- scaleBySize, so divide it out and apply the larger-text boost instead.
local function face(px, serif, file)
    local font_scale = Screen:scaleBySize(100) / 100
    local size = math.max(8, math.floor(px * textBoost() / font_scale + 0.5))
    return Font:getFace(file or (serif and serifFile() or "cfont"), size)
end

-- Tones: green (rows), check (check marks and boxes), ink, soft (row chevrons,
-- #51594c), rail and rail-active (rail icons), off (disabled, #999:
-- muted/<name>-off.svg as in the sheets).
-- The generated green, rail and rail-active sets are the default Sage look. For
-- any other palette the theme paints the ink glyph in the accent at runtime.
local function icon(name, size, tone)
    tone = tone or "green"
    -- With color rendering off the pre-tinted green glyphs would still paint in
    -- color on a 32bpp screen: use the ink set instead.
    if not rgb and (tone == "green" or tone == "check" or tone == "rail" or tone == "rail-active") then
        tone = "ink"
    end
    local tint
    tone, tint = Theme.iconTone(tone)
    if tint then return Theme.tintedIcon(icon_dir .. "ink/" .. name .. ".svg", size, tint) end
    local file = tone == "off" and (icon_dir .. "muted/" .. name .. "-off.svg")
        or (icon_dir .. tone .. "/" .. name .. ".svg")
    return IconWidget:new{ file = file, width = size, height = size, alpha = true }
end

-- Semantic row icons, as in the approved preview (label keyword → glyph).
local semantic = {
    { "wifi", { "wi-fi", "wifi", "wireless", "network", "connection" } },
    { "system", { "proxy", "terminal", "ssh", "developer", "http" } },
    { "battery", { "battery" } },
    { "power", { "power", "standby", "suspend", "shutdown" } },
    -- "Sync T/B Margins" links two margins; it is a margin row, not a sync.
    { "margin", { "t/b margin" } },
    -- Syncing (progress, Storyteller, the clock) is the footer Sync's glyph.
    { "sync", { "sync" } },
    { "refresh", { "restore", "reconnect", "refresh", "update" } },
    { "sun", { "brightness", "frontlight", "warmth", "light", "screen", "night" } },
    { "bt", { "bluetooth", "headphone" } },
    { "pages", { "page", "chapter", "table of contents" } },
    { "type", { "font", "typograph", "size", "style", "render" } },
    { "timer", { "timer", "clock", "time", "sleep" } },
    { "language", { "language", "translat", "wikipedia", "dictionar", "voice", "vocabulary" } },
    { "folder", { "folder", "browse", "file", "storage" } },
    { "grid", { "grid", "shelf", "layout", "cover", "thumbnail", "background" } },
    { "spacing", { "line spacing", "paragraph", "line height", "spacing" } },
    { "margin", { "margin" } },
    { "columns", { "crop", "column", "orientation", "rotat", "zoom", "fit", "overlap" } },
    { "speed", { "speed", "rate", "pace" } },
    { "download", { "download", "export", "transfer", "usb", "calibre", "opds", "cloud" } },
    { "trash", { "delete", "remove", "archive" } },
    { "account", { "sign in", "login", "account", "profile", "storyteller" } },
    { "copy", { "copy", "clipboard", "qr" } },
    { "speech", { "speech", "speak" } },
    { "volume", { "volume", "audio", "narration", "audiobook" } },
    { "pen", { "highlight", "note", "annotation", "bookmark", "edit" } },
    { "link", { "link" } },
    { "stats", { "statistic" } },
    { "search", { "search", "find", "lookup" } },
    { "clock", { "history", "recent" } },
    { "layers", { "collection", "favorite" } },
    { "info", { "about", "help", "version", "info", "detail", "status" } },
    { "setting", { "setting", "preference", "gesture", "control", "keyboard", "navigation" } },
}

-- Shared destination glyphs in the Home, folder and book panels.
local group_glyphs = {
    ["Home"] = "grid",
    ["Rows & columns"] = "columns",
    ["Covers & shelves"] = "shelf",
    ["Book"] = "book",
    ["Browse pages"] = "map",
    ["Book details"] = "info",
    ["Other books"] = "library",
    ["Layout"] = "type",
    ["Font & typography"] = "align",
    ["Page setup"] = "sheet",
    ["Styles & images"] = "image",
    ["Zoom & fit"] = "focus",
    ["Reflow & text"] = "reflow",
    ["Images & cleanup"] = "clean",
    ["Defaults"] = "copy",
    ["Audio"] = "headphones",
    ["Player settings"] = "setting",
    ["Minified player"] = "minified",
    ["Playback & recordings"] = "speed",
    ["Following the narration"] = "readalong",
    ["Narration highlight"] = "highlight",
    ["Page & headphone buttons"] = "page-button",
    ["Accounts"] = "account",
    ["Catalogs & articles"] = "news",
    ["Settings"] = "gear",
    ["Screen & light"] = "sun",
    ["Refresh & density"] = "refresh",
    ["Sleep screen"] = "sleep",
    ["Connections"] = "wifi",
    ["Reading"] = "book",
    ["Controls"] = "tap",
    ["Sleep & power"] = "power",
    ["Restart & power off"] = "refresh",
    ["System & language"] = "globe",
    ["More"] = "ellipsis",
    ["Annotations & files"] = "folder",
    ["Words & translation"] = "language",
    ["Plugins & profiles"] = "puzzle",
    ["Support & diagnostics"] = "support",
    ["Device & USB"] = "plug",
    ["Keyboard & lists"] = "keyboard",
    ["Developer tools"] = "tools",
    ["Chapter & bookmark settings"] = "list",
    ["Sleep cover & waking"] = "book",
    ["Navigation"] = "back",
    ["Gesture bindings"] = "tap",
    ["Wi-Fi"] = "wifi",
}
M.group_glyphs = group_glyphs

local function semanticIcon(text)
    local lower = (text or ""):lower()
    for _, entry in ipairs(semantic) do
        for _, word in ipairs(entry[2]) do
            if lower:find(word, 1, true) then return entry[1] end
        end
    end
end

-- ── Configuration rows (ReaderConfig options) ───────────────────────────
-- A stand-in for ConfigDialog: the stock apply methods run unchanged with the
-- panel in place of the bottom dialog, so events, defaults and the native
-- value editors behave exactly as in the bottom menu.
--
-- Refreshes: stock defers each apply with tickAfterNext, then repaints its own
-- dialog frame with "ui" (a numeric hide_on_apply delays that with scheduleIn).
-- Here the panel defers the apply itself and drops the dialog-frame refresh:
-- a value change costs the document's own re-render plus the panel's single
-- regional "ui" refresh from update(). hide_on_apply only hides the bottom
-- dialog during a re-render, so the panel passes nil and nothing is delayed.
-- A deferred apply runs only while the panel that scheduled it is visible.
local function deferApply(shim, get_panel, method, ...)
    local panel = get_panel()
    if not panel then return method(shim, ...) end -- no panel: the stock behavior
    if not panel.visible then return end
    local deferred
    local tickAfterNext = UIManager.tickAfterNext
    UIManager.tickAfterNext = function(_, action) deferred = action end
    local ok, err = pcall(method, shim, ...)
    UIManager.tickAfterNext = tickAfterNext
    if not ok then error(err, 0) end
    if not deferred then return end -- the method applied synchronously
    panel.applies_pending = (panel.applies_pending or 0) + 1
    UIManager:tickAfterNext(function()
        panel.applies_pending = math.max(0, (panel.applies_pending or 1) - 1)
        if not panel.visible then return end
        local setDirty = UIManager.setDirty
        UIManager.setDirty = function(manager, widget, ...)
            if widget == shim then return end -- the bottom dialog's own repaint
            return setDirty(manager, widget, ...)
        end
        local done, failure = pcall(deferred)
        UIManager.setDirty = setDirty
        if not done then error(failure, 0) end
    end)
end

local function same(a, b)
    if type(a) == "number" and type(b) == "number" then return math.abs(a - b) < 1e-6 end
    if type(a) == "table" and type(b) == "table" then
        if #a ~= #b then return false end
        for i = 1, #a do if not same(a[i], b[i]) then return false end end
        return true
    end
    return a == b
end

-- A − / + step within the native value editor's limits, rounded to its
-- precision. Stock's bottom-dialog step only stops at 0; its spin widgets
-- keep value_min..value_max (left/right for two-value options, the
-- value_table index range for gamma).
local function stepLimits(param, name, index)
    local low, high
    if param.value_min or param.value_max then
        low, high = param.value_min, param.value_max
    elseif param.left_min or param.right_min then
        local right = index == 2 or (index == nil and param.names and param.names[2] == name)
        if right then low, high = param.right_min, param.right_max
        else low, high = param.left_min, param.left_max end
    elseif param.value_table then
        local shift = param.value_table_shift or 0
        low, high = 1 - shift, #param.value_table - shift
    end
    return low or 0, high
end

local function stepDigits(param, step)
    local precision = type(param.precision) == "string" and param.precision or nil
    local digits = precision and precision:match("%.(%d+)f")
    if digits then return tonumber(digits) end
    if precision and precision:match("%%[-+ #0]*%d*d") then return 0 end
    local fraction = tostring(step):match("%.(%d+)$")
    return fraction and #fraction or 0
end

local function stepValue(value, direction, step, low, high, digits)
    local v = value + (direction == "-" and -step or step)
    if high and v > high then v = high end
    if v < low then v = low end
    local m = 10 ^ digits
    return math.floor(v * m + 0.5) / m
end

-- The value a fine-tune step sets, or nil at a limit (nothing to apply).
function M.fineTuneTarget(configurable, values, name, direction, params)
    params = params or {}
    local current = configurable[name]
    if current == nil then current = direction == "-" and values[1] or values[#values] end
    local step = params.value_step or 1
    local digits = stepDigits(params, step)
    local target
    if type(current) == "table" then
        target = {}
        for i, v in ipairs(current) do
            local low, high = stepLimits(params, name, i)
            target[i] = stepValue(v, direction, step, low, high, digits)
        end
    elseif type(current) == "number" then
        local low, high = stepLimits(params, name)
        target = stepValue(current, direction, step, low, high, digits)
    else
        return nil
    end
    if same(target, configurable[name]) then return nil end
    return target
end

local function configShim(get_panel, ui)
    local shim = {
        ui = ui, document = ui.document, configurable = ui.document.configurable,
        config_options = ui.config.options, is_fresh = false,
        -- Native value editors refresh "the dialog" after they apply: the panel.
        dialog_frame = setmetatable({}, { __index = function(_, key)
            if key ~= "dimen" then return nil end
            local panel = get_panel()
            return panel and panel.dimen:copy() or rect(0, 0, 0, 0)
        end }),
        -- After an apply: rows may appear, vanish or change (show_func), so the
        -- current page is rebuilt and the pages under it on their way back.
        update = function()
            local panel = get_panel()
            if panel and panel.visible then panel:configChanged() end
        end,
    }
    function shim:onConfigChoose(values, name, event, args, position)
        deferApply(self, get_panel, ConfigDialog.onConfigChoose, values, name, event, args, position, nil)
    end
    function shim:onConfigFineTuneChoose(values, name, event, args, direction, _hide_on_apply, params)
        if values then
            -- Stock's step sets configurable[name] and sends it as the event
            -- argument; choosing the clamped target does exactly that.
            local target = M.fineTuneTarget(self.configurable, values, name, direction, params)
            if target == nil then return end
            return deferApply(self, get_panel, ConfigDialog.onConfigChoose, { target }, name, event,
                event and { target } or nil, 1, nil)
        end
        deferApply(self, get_panel, ConfigDialog.onConfigFineTuneChoose, values, name, event, args, direction,
            nil, params)
    end
    function shim:onConfigMoreChoose(...)
        deferApply(self, get_panel, ConfigDialog.onConfigMoreChoose, ...)
    end
    return setmetatable(shim, { __index = ConfigDialog })
end

local function findOption(options, name)
    for _, tab in ipairs(options) do
        for _, option in ipairs(tab.options or {}) do
            if option.name == name then return option end
        end
    end
end

local function optionShown(option, configurable, document)
    if option.show == false then return false end
    if option.show_func and not option.show_func(configurable, document) then return false end
    return true
end

local function optionEnabled(option, configurable, document)
    if option.enabled_func then return option.enabled_func(configurable, document) ~= false end
    return option.enabled ~= false
end

local function optionTitle(option, configurable)
    local text = option.name_text_func and option.name_text_func(configurable) or option.name_text
        or option.alt_name_text
    -- A few stock options (PDF reflow font_size) have no title: show the name as words.
    if not text then text = tostring(option.name):gsub("_", " ") end
    return (tostring(text):gsub("^%l", string.upper))
end

local function optionLabels(option, configurable)
    local labels = option.toggle or option.labels or option.item_text
    if option.item_icons_func or option.item_icons then
        labels = labels or {}
    end
    if option.labels_func then labels = option.labels_func(configurable) end
    return labels or {}
end

local function formatValue(option, value)
    if value == nil then return "" end
    local param = option.more_options_param or {}
    -- name_text_unit may be `true` (stock: "use the dimension_units setting"); only a string is a suffix.
    local unit = param.unit or option.name_text_unit
    if type(unit) ~= "string" then unit = "" end
    if param.value_table and type(value) == "number" then
        -- Stored as an index (e.g. contrast/gamma); stock shows value_table[index + shift].
        local shown = param.value_table[value + (param.value_table_shift or 0)]
        if shown then return (string.format("%.2f", shown):gsub("(%.%d)0$", "%1")) .. unit end
    end
    if type(value) == "table" then
        -- Equal left/right margins read as one value, as in the gallery.
        local parts, equal = {}, true
        for i, v in ipairs(value) do
            parts[i] = tostring(v)
            if i > 1 and not same(v, value[1]) then equal = false end
        end
        if equal and #parts > 0 then return parts[1] .. unit end
        return table.concat(parts, " / ") .. unit
    end
    if option.show_true_value_func then
        -- Stock puts a narrow no-break space before "%"; the gallery reads "100%".
        return (tostring(option.show_true_value_func(value)):gsub("\226\128\175%%", "%%"))
    end
    if type(value) == "number" and value % 1 ~= 0 then
        local precision = option.more_options_param and option.more_options_param.precision or "%.1f"
        return string.format(precision, value) .. unit
    end
    return tostring(value) .. unit
end

-- The current value as the bottom dialog reads it: a runtime value
-- (current_func, e.g. Rotation) before the stored one.
local function optionCurrent(option, configurable)
    return option.current_func and option.current_func() or configurable[option.name]
end

local function optionValue(option, configurable)
    local value = optionCurrent(option, configurable)
    local labels = optionLabels(option, configurable)
    for i, candidate in ipairs(option.values or {}) do
        if same(candidate, value) and labels[i] then return tostring(labels[i]) end
    end
    return formatValue(option, value)
end

-- Fine-tune controls (− / +) in the bottom menu.
local function stepperFor(option)
    if option.name == "font_fine_tune" then
        return function(shim, direction)
            shim:onConfigChoose(option.values, option.name, option.event, option.args,
                direction == "-" and 1 or 2, option.hide_on_apply)
        end, "font_size"
    end
    if option.buttonprogress and option.more_options then
        return function(shim, direction)
            shim:onConfigFineTuneChoose(option.values, option.name, option.event, option.args,
                direction, option.hide_on_apply, option.more_options_param)
        end, option.name
    end
end

-- Stock titles both font-size controls "Font Size" (and the PDF presets have no
-- title): tell them apart, in the panel's sentence case (as Line spacing, which
-- sits beside them).
local option_labels = {
    font_size = _("Font size presets"),
    font_fine_tune = _("Font size"),
    line_spacing = _("Line spacing"),
}

-- The native custom value editor, called as the bottom dialog calls it: a
-- two-setting option passes both defaults, and the option's display function
-- reaches the editor through more_options_param.
local function openMoreOptions(shim, options, option)
    local param = option.more_options_param or {}
    if option.show_true_value_func and option.more_options_param
            and not option.more_options_param.show_true_value_func then
        option.more_options_param.show_true_value_func = option.show_true_value_func
    end
    local default_value = option.default_value
    if param.names then
        local first, second = findOption(options, param.names[1]), findOption(options, param.names[2])
        default_value = { first and first.default_value, second and second.default_value }
    end
    shim:onConfigMoreChoose(option.values, default_value, option.name, option.event, option.args,
        option.name_text, option.more_options_param)
end

function M.optionItem(get_panel, ui, name, label, icon_name)
    if not (ui.config and ui.config.options and ui.document and ui.document.configurable) then return end
    local option = findOption(ui.config.options, name)
    if not option then return end
    local configurable, document = ui.document.configurable, ui.document
    if not optionShown(option, configurable, document) then return end
    local shim = configShim(get_panel, ui)
    if name == "font_fine_tune" and not document.koptinterface and option.event == "ChangeSize"
            and option.args and option.args[1] == -0.5 and option.args[2] == 0.5 then
        option = setmetatable({ args = { -1, 1 } }, { __index = option })
    end
    local stepper, value_name = stepperFor(option)
    local function title() return option_labels[option.name] or optionTitle(option, configurable) end
    local item = {
        kobo_option = true,
        kobo_icon = icon_name or semanticIcon(title()),
        -- Stable across rebuilds, so Back returns to the page holding the row.
        menu_item_id = "kobo_option:" .. tostring(option.name),
        text_func = function() return label or title() end,
        enabled_func = function() return optionEnabled(option, configurable, document) end,
        hold_callback = option.name_text_hold_callback and function()
            option.name_text_hold_callback(configurable, option, ui.config.options.prefix, ui.document)
        end or nil,
        -- As the bottom dialog's option name: its hold works while disabled.
        allow_hold_when_disabled = option.name_text_hold_callback ~= nil,
    }
    if stepper then
        item.kobo_stepper = {
            value = function()
                local value_option = value_name ~= option.name and findOption(ui.config.options, value_name) or option
                return formatValue(value_option, configurable[value_name])
            end,
            step = function(direction) stepper(shim, direction) end,
        }
        -- A tap on the label opens the native custom value editor.
        if option.more_options then
            item.callback = function() openMoreOptions(shim, ui.config.options, option) end
            item.keep_menu_open = true
        end
        return item
    end
    -- Stock labels are lowercase toggles ("width", "auto"); rows show them capitalized.
    item.mandatory_func = function() return (optionValue(option, configurable):gsub("^%l", string.upper)) end
    local function choiceList()
        local choices = { kobo_title = label or title(), refresh_func = choiceList }
        local labels = optionLabels(option, configurable)
        local stored = option.values or option.args or {}
        -- What "Set default … to …?" names: the label, else the value (icon choices).
        local shown = {}
        for i, value in ipairs(stored) do shown[i] = labels[i] ~= nil and labels[i] or value end
        for i, value in ipairs(stored) do
            local text = labels[i] and tostring(labels[i]) or formatValue(option, value)
            choices[#choices + 1] = {
                text = text:gsub("^%l", string.upper),
                radio = true,
                checked_func = function() return same(optionCurrent(option, configurable), value) end,
                -- The apply's own update repaints the panel once (no second refresh here).
                check_callback_updates_menu = true,
                callback = function()
                    shim:onConfigChoose(option.values, option.name, option.event, option.args, i,
                        option.hide_on_apply)
                end,
                -- As a hold on a bottom-dialog choice: offer it as the default,
                -- named as the row that opened the choices.
                hold_callback = not item.kobo_scoped and function()
                    shim:onMakeDefault(option.name, label or title(), stored, shown, i)
                end or nil,
            }
        end
        if option.more_options then
            choices[#choices + 1] = {
                text = _("Custom value…"),
                keep_menu_open = true,
                callback = function() openMoreOptions(shim, ui.config.options, option) end,
            }
        end
        return choices
    end
    item.sub_item_table_func = choiceList
    return item
end

-- ── Rows ────────────────────────────────────────────────────────────────
-- One rule for hold hints (TX1): no row tells the reader to hold. Stock's
-- "(long-press for help)" suffix goes; the row's help still opens on a
-- hold, as on every panel row.
local function rowText(text)
    return (text:gsub("%s*%(" .. _("long-press for help"):gsub("%p", "%%%0") .. "%)%s*$", ""))
end

-- Measurements follow the approved gallery (panel.html) in design px.
local Row = InputContainer:extend{}

local function rowGestures(self)
    self.dimen = rect(0, 0, self.width, self.height)
    self.ges_events = {
        TapSelect = { GestureRange:new{ ges = "tap", range = self.dimen } },
        HoldSelect = { GestureRange:new{ ges = "hold", range = self.dimen } },
    }
end

function Row:place(widget, left, top)
    local size = widget:getSize()
    self.parts[#self.parts + 1] = { widget = widget, x = left,
        y = top or math.floor((self.height - size.h) / 2) }
    return size.w
end

-- − value + with bordered buttons. Only rows with a value editor
-- reserve the number for the same action as the label.
function Row:layoutStepper(right, ink)
    local stepper = self.item.kobo_stepper
    local tone = self.enabled and "ink" or "off"
    local box_w, box_h, gap, glyph = ut(25), ut(26), u(5), ut(14)
    local top = math.floor((self.height - box_h) / 2)
    self.shown_value = tostring(stepper.value() or "")
    local value = TextWidget:new{ text = self.shown_value, face = face(u(15)), fgcolor = ink }
    -- The value's slot is as wide as the widest value it is likely to show
    -- ("100%", or the stepper's own `widest`), so − stays put as the value
    -- changes and the − boxes of a page's steppers line up. The reserved width
    -- keeps 3 units of side room, so at 1.6× text "100%" does not touch the boxes.
    local widest = TextWidget:new{ text = stepper.widest or "100%", face = face(u(15)) }
    local value_w = math.max(u(26), value:getSize().w, widest:getSize().w + u(3))
    widest:free()
    right = right - box_w
    self.plus_box = { x = right, y = top, w = box_w, h = box_h }
    self:place(icon("plus", glyph, tone), right + math.floor((box_w - glyph) / 2))
    right = right - gap - value_w
    self:place(value, right + math.floor((value_w - value:getSize().w) / 2))
    right = right - gap - box_w
    self.minus_box = { x = right, y = top, w = box_w, h = box_h }
    self:place(icon("minus", glyph, tone), right + math.floor((box_w - glyph) / 2))
    -- Speed opens Playback speed or the player's controls, never a Set window.
    if self.item.callback and self.item.menu_item_id ~= "kobo_speed" then
        -- Leave the entire value slot to onMenuSelect. Reach into the
        -- panel's right padding for + without moving either button.
        local minus_end, plus_start = right + box_w + gap, self.plus_box.x - gap
        local left = math.min(right - u(8), minus_end - u(44))
        local padding = self.width == self.panel.content_w and self.panel.pad_r or 0
        self.dimen.w = math.min(self.width + padding, math.max(self.width, plus_start + u(44)))
        self.minus_hit = { x = left, w = minus_end - left }
        self.plus_hit = { x = plus_start, w = self.dimen.w - plus_start }
        return right
    end
    local split = math.min(right + box_w + gap + math.floor(value_w / 2), self.width - u(44))
    local left = math.min(right - u(8), split - u(44))
    self.plus_hit = { x = split, w = self.width - split }
    self.minus_hit = { x = left, w = split - left }
    return right
end

local function settingsGlyphPage(panel)
    if not has_settings_glyphs then return end
    local depth = #panel.item_table_stack
    if depth == 0 then return SettingsGlyphs.roots[panel.host] end
    return panel.settings_glyph_pages[depth]
end

-- The glyph page of the submenu that item opens.
local function submenuGlyphPage(panel, item, title)
    local tab = panel.tab_item_table[panel.cur_tab]
    if not (has_settings_glyphs and tab and tab.kobo_key == "settings") then return end
    local page = SettingsGlyphs.open(settingsGlyphPage(panel), item, title)
    local alias = item.kobo_group_alias
    if page and alias then page = SettingsGlyphs.open(page, alias, alias.kobo_panel_label or alias.text) end
    return page
end

local function rowGlyph(item, text, panel)
    if item.kobo_card or item.kobo_sample then return nil end
    local tab = panel and panel.tab_item_table and panel.tab_item_table[panel.cur_tab]
    local settings = tab and tab.kobo_key == "settings"
    if item.kobo_icon and (not settings or item.kobo_destination or item.id or #panel.item_table_stack == 0) then
        return item.kobo_icon
    end
    if settings and has_settings_glyphs then
        local override = SettingsGlyphs.glyph(settingsGlyphPage(panel), item, text)
        if override then return override end
    end
    if item.kobo_icon then return item.kobo_icon end
    if settings then return semanticIcon(text or getMenuText(item)) or "setting" end
    if not item.radio then return semanticIcon(text or getMenuText(item)) end
end

function Row:init()
    local item = self.item
    rowGestures(self)
    local enabled = item.enabled
    if item.enabled_func then enabled = item.enabled_func() end
    self.enabled = enabled ~= false
    local p = palette
    local ink = self.enabled and p.ink or p.disabled
    local gap = u(13)
    local x = 0
    self.parts = {}
    local text = rowText(getMenuText(item))
    local glyph = rowGlyph(item, text, self.panel)
    if glyph then
        x = x + self:place(icon(glyph, u(21), self.enabled and "green" or "off"), 0) + gap
    elseif not self.enabled then
        x = x + self:place(icon("minus", u(21), "off"), 0) + gap
    elseif self.indent then
        -- Rows without a glyph share the text column of the iconed rows beside them.
        x = u(21) + gap
    end
    -- Right side, laid out from the right edge.
    local right = self.width
    local checkable = item.checked_func or item.checked ~= nil
    if item.kobo_stepper then
        right = self:layoutStepper(right, ink) - gap
    elseif checkable then
        local checked = item.checked
        if item.checked_func then checked = item.checked_func() end
        -- Radio choices show only the ✓ on the chosen row; checkboxes always show a box.
        local name
        if item.radio then
            name = checked and "check" or nil
        else
            name = checked and "boxcheck" or "box"
        end
        right = right - u(20)
        if name then self:place(icon(name, u(20), self.enabled and "check" or "off"), right) end
        -- A tap on the drawn box reaches a checkmark_callback, as stock TouchMenu's
        -- checkmark area does; the zone is at least 44 design px wide.
        if not item.radio then
            local hit = math.min(right - math.floor(gap / 2), self.width - u(44))
            self.check_hit = { x = hit, w = self.width - hit }
        end
        right = right - gap
    elseif not item.kobo_plain_action and (item.sub_item_table or item.sub_item_table_func
            or item.kobo_page or item.kobo_destination or item.kobo_chevron) then
        -- Page links have a chevron. Direct commands on the first page do not.
        right = right - u(14)
        self:place(icon("arrow", u(14), self.enabled and "soft" or "off"), right)
        right = right - u(3)
    end
    if item.kobo_mark_func and item.kobo_mark_func() then
        right = right - u(20)
        self:place(icon("check", u(20), "check"), right)
        right = right - u(5)
    end
    if item._fern_sync_attach then item._fern_sync_attach(self.panel) end
    local detail = item.mandatory_func and item.mandatory_func() or item.mandatory
    if detail and detail ~= "" then
        local hint = not self.enabled and detail == item.help_text
        local most = math.floor(self.width * (hint and 0.5 or 0.36))
        if self.whole_value then
            -- A narrow column: the value takes the room that the label leaves.
            local label = TextWidget:new{ text = text, face = face(u(16)), bold = MEDIUM }
            most = math.max(most, right - u(10) - x - label:getSize().w - u(4))
            label:free()
        end
        local widget = TextWidget:new{ text = tostring(detail), face = face(u(hint and 12 or 14)),
            fgcolor = self.enabled and p.muted or p.disabled, max_width = most }
        right = right - widget:getSize().w
        self:place(widget, right)
        -- A color swatch before the value (Theme & colors): the item paints it.
        if item.kobo_swatch then
            right = right - u(6) - u(18)
            self.swatch = { x = right, y = math.floor((self.height - u(18)) / 2), size = u(18) }
        end
        right = right - u(10)
    end
    local font, bold = face(u(16)), MEDIUM
    if item.font_func then
        local custom = item.font_func(font.orig_size)
        if custom then font, bold = custom, nil end
    end
    local label = TextBoxWidget:new{
        text = text, face = font, bold = bold, width = math.max(u(40), right - x), fgcolor = ink, bgcolor = p.paper,
        height = math.floor(self.height * 0.92), height_adjust = true,
        height_overflow_show_ellipsis = true, line_height = 0.12,
    }
    -- What the row shows: a stepper tap repaints only its row when nothing else changed.
    self.signature = table.concat({ tostring(self.enabled), text, tostring(detail), tostring(self.shown_value),
        tostring(item.checked_func and item.checked_func() or item.checked) }, "\0")
    self.text_truncated = label.vertical_string_list and label.lines_per_page
        and #label.vertical_string_list > label.lines_per_page or false
    self:place(label, x)
end

function Row:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local p = palette
    for _, box in ipairs{ self.minus_box, self.plus_box } do
        local corners = rgb and has_rounded and roundedBuffer(bb) or bb
        fillRound(corners, x + box.x, y + box.y, box.w, box.h, p.step, u(4))
        outline(corners, x + box.x, y + box.y, box.w, box.h, math.max(1, u(1)),
            self.enabled and p.step_line or p.rail_line, u(4))
    end
    for _, part in ipairs(self.parts) do
        part.widget:paintTo(bb, x + part.x, y + part.y)
    end
    if self.swatch then
        self.item.kobo_swatch(bb, x + self.swatch.x, y + self.swatch.y, self.swatch.size)
    end
    if not self.last then
        fill(bb, x, y + self.height - math.max(1, u(1)), self.width, math.max(1, u(1)), p.row_line)
    end
    self._painted = true
end

function Row:free()
    for _, part in ipairs(self.parts or {}) do part.widget:free() end
end

function Row:onTapSelect(_, ges)
    if not self._painted then return true end
    if not self.enabled then return true end
    -- Only a row that opens a page surely changes nothing under the panel (Panel:updateItems).
    if not (self.item.sub_item_table or self.item.sub_item_table_func) then self.panel.may_change_below = true end
    local stepper = self.item.kobo_stepper
    if stepper and ges and ges.pos then
        local rel = ges.pos.x - self.dimen.x
        if self.minus_hit and rel >= self.minus_hit.x and rel < self.minus_hit.x + self.minus_hit.w then
            self.panel.refresh_row = self.index
            stepper.step("-")
            return true
        elseif self.plus_hit and rel >= self.plus_hit.x and rel < self.plus_hit.x + self.plus_hit.w then
            self.panel.refresh_row = self.index
            stepper.step("+")
            return true
        end
        if not self.item.callback then return true end
    end
    local on_check = false
    if self.check_hit and ges and ges.pos then
        local rel = ges.pos.x - self.dimen.x
        on_check = rel >= self.check_hit.x and rel < self.check_hit.x + self.check_hit.w
    end
    self.panel:onMenuSelect(self.item, on_check)
    return true
end

function Row:onHoldSelect()
    if not self._painted then return true end
    local item = self.item
    if not self.enabled and not item.allow_hold_when_disabled then
        local help = item.help_text_func and item.help_text_func(self) or item.help_text
        if help then
            local ok, window = pcall(function()
                return package.loaded.fern_window or dofile(directory .. "FernWindow.lua")
            end)
            if ok and window and window.notice then window.notice{ text = help }
            else UIManager:show(InfoMessage:new{ text = help }) end
        end
        return true
    end
    self.panel.may_change_below = true
    self.panel:onMenuHold(item, self.text_truncated)
    return true
end

-- Book card (Continue reading on Home, original narration in a book).
local Card = Row:extend{}

function Card:init()
    rowGestures(self)
    self.enabled = true
    self.last = true
    self:buildParts()
end

-- What the card says and offers now. A wait has its own button, and may have a count.
function Card:says()
    local card = self.item.kobo_card
    local wait = card.wait
    local button = wait and (wait.failure and (wait.retry_label or _("Retry")) or _("Cancel")) or nil
    return card.detail, not wait and card.glyph or nil, button, wait and card.count or nil
end

function Card:buildParts()
    local p = palette
    self.parts = {}
    local card = self.item.kobo_card
    local detail, glyph_name, button, count = self:says()
    self.shown = { detail, glyph_name, button, count }
    self.shown_action = card.action
    -- The gallery card: 10 px above, 3 px below, 11 px side padding, cover 0.65 wide.
    self.inset_top, self.inset_bottom = u(10), u(3)
    local box_h = self.height - self.inset_top - self.inset_bottom
    local pad = u(11)
    local cover_h = box_h - 2 * u(9)
    local cover_w = math.floor(cover_h * 0.65)
    local x = pad
    if card.cover or card.file then
        local cover = card.cover or dofile(directory .. "FernHills.lua").slot(card.title, card.author,
            cover_w, cover_h, card.language, card.file)
        local hardcover = has_hardcover and hardcoverCover(cover, cover_w, cover_h)
        local image = hardcover or ImageWidget:new{ image = cover, image_disposable = not card.cover,
            width = cover_w, height = cover_h, scale_factor = 0 }
        self.parts[#self.parts + 1] = { widget = image, x = x, y = self.inset_top + math.floor((box_h - cover_h) / 2),
            framed = not hardcover, w = cover_w, h = cover_h }
    end
    x = x + cover_w + u(18)
    local glyph_size = u(glyph_name and 24 or 22)
    local text_w = self.width - x - pad - glyph_size - u(8)
    local detail_x, detail_w = x, text_w
    self.button, self.button_hit = nil, nil
    if button then
        -- The gallery's pill at the card's right end, and a 34 px sign before the detail.
        local failed = card.wait.failure and true or false
        local h = u(28.75)
        local label = TextWidget:new{ text = button, face = face(u(14.4)), bold = true,
            fgcolor = failed and BB.COLOR_WHITE or p.accent, max_width = math.floor(self.width * 0.4) }
        local w = math.max(u(76.4), label:getSize().w + u(24))
        local left = self.width - pad - w
        local top = self.inset_top + math.floor((box_h - h) / 2)
        self.button = { x = left, y = top, w = w, h = h, solid = failed }
        self.button_hit = { x = left - u(4), y = top - u(5.5), w = w + pad + u(4), h = h + u(11) }
        self.parts[#self.parts + 1] = { widget = label, x = left + math.floor((w - label:getSize().w) / 2),
            y = top + math.floor((h - label:getSize().h) / 2) }
        text_w = left - u(8) - x
        detail_x, detail_w = x + u(19.8), self.width - pad - x - u(19.8)
        local size = u(15.3)
        self.parts[#self.parts + 1] = { widget = icon(failed and "warning" or "time", size, failed and "ink" or "green"),
            x = x, y = math.floor(self.inset_top + box_h / 2 + ut(27.8) - size / 2 + 0.5) }
    end
    local number = count and TextWidget:new{ text = count, face = face(u(14)), bold = true, fgcolor = p.accent }
    if number then detail_w = detail_w - number:getSize().w - u(9) end
    local lines = {
        TextWidget:new{ text = card.label, face = face(u(12)), bold = true, fgcolor = p.green, max_width = text_w },
        TextWidget:new{ text = card.title or "", face = face(u(23), true), fgcolor = p.ink, max_width = text_w },
        TextWidget:new{ text = detail or "", face = face(u(button and 14.4 or 13)),
            fgcolor = card.wait and card.wait.failure and p.ink or p.muted, max_width = detail_w },
    }
    -- Line centers measured on the gallery card, from the card's middle: the
    -- label 24.3 px above, the title 1.5 px and the detail 27.8 px below.
    local middle = self.inset_top + box_h / 2
    for i, offset in ipairs{ -24.3, 1.5, 27.8 } do
        local line = lines[i]
        local center = middle + (offset < 0 and -ut(-offset) or ut(offset))
        self.parts[#self.parts + 1] = { widget = line, x = i == 3 and detail_x or x,
            y = math.floor(center - line:getSize().h / 2 + 0.5) }
        if number and i == 3 then
            self.parts[#self.parts + 1] = { widget = number, x = detail_x + line:getSize().w + u(9),
                y = math.floor(center - number:getSize().h / 2 + 0.5) }
        end
    end
    if button then return end
    -- The gallery's pine chevron / play mark: the theme's icon accent.
    local glyph = icon(glyph_name or "arrow", glyph_size, "green")
    self.parts[#self.parts + 1] = { widget = glyph, x = self.width - pad - glyph_size,
        y = self.inset_top + math.floor((box_h - glyph_size) / 2) }
end

function Card:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local p = palette
    local top, h = y + self.inset_top, self.height - self.inset_top - self.inset_bottom
    local corners = rgb and has_rounded and roundedBuffer(bb) or bb
    fillRound(corners, x, top, self.width, h, p.card, u(6))
    outline(corners, x, top, self.width, h, math.max(1, u(1)), p.card_line, u(6))
    local button = self.button
    if button then
        local radius = math.floor(button.h / 2)
        if button.solid then fillRound(corners, x + button.x, y + button.y, button.w, button.h, p.fill, radius)
        else outline(corners, x + button.x, y + button.y, button.w, button.h, 3, p.accent, radius) end
    end
    for _, part in ipairs(self.parts) do
        part.widget:paintTo(bb, x + part.x, y + part.y)
        if part.framed then
            outline(bb, x + part.x, y + part.y, part.w, part.h, 1, p.ink)
        end
    end
    self._painted = true
    self.painted_action = self.shown_action
    -- The reader has seen why Play failed: closing the panel does not tell it again.
    local request = self.shown_action
    if type(request) == "table" and request.failure then request.seen = true end
end

function Card:onTapSelect(_, ges)
    -- A load can finish between the Cancel label being painted and the tap.
    if self.painted_action ~= self.item.kobo_card.action then return true end
    -- While it waits, only its button acts.
    local hit = self.button_hit
    if hit and ges and ges.pos then
        local x, y = ges.pos.x - self.dimen.x, ges.pos.y - self.dimen.y
        if x < hit.x or x >= hit.x + hit.w or y < hit.y or y >= hit.y + hit.h then return true end
    end
    return Row.onTapSelect(self, nil, ges)
end

function Card:refreshState()
    local card = self.item.kobo_card
    local now, same = { self:says() }, true
    for i = 1, 4 do same = same and now[i] == self.shown[i] end
    if same then
        -- The job can change while the label and icon stay the same.
        self.shown_action = card.action
        if self._painted then self.painted_action = self.shown_action end
        return
    end
    self:free()
    self:buildParts()
    if not self._painted then return end
    UIManager:setDirty(self.panel.show_parent, "ui", self.dimen, (card.cover or card.file) and true or nil)
end

-- The first and last rows of a widget that hold ink (its visible top and
-- bottom), measured once on a white canvas; nil when nothing is drawn.
local function inkRows(widget)
    local size = widget:getSize()
    if size.w <= 0 or size.h <= 0 then return nil end
    local canvas = BB.new(size.w, size.h, BB.TYPE_BB8)
    canvas:fill(BB.COLOR_WHITE)
    widget:paintTo(canvas, 0, 0)
    local top, bottom
    for row = 0, size.h - 1 do
        for col = 0, size.w - 1 do
            if canvas:getPixel(col, row).a < 200 then
                top = top or row
                bottom = row
                break
            end
        end
    end
    canvas:free()
    if top then return { top = top, bottom = bottom } end
end

-- Rail button (category) and the Exit control.
local RailButton = InputContainer:extend{}

function RailButton:init()
    self.dimen = rect(0, 0, self.width, self.height)
    self.ges_events = { TapSelect = { GestureRange:new{ ges = "tap", range = self.dimen } } }
    local size = u(self.small and 18 or 23)
    self.glyph = icon(self.icon_name, size, self.active and "rail-active" or "rail")
    -- Larger text enlarges the caption but not the rail: shrink it until it fits.
    local fit, px = self.width - u(4), u(self.small and 10 or 10.5)
    local caption
    repeat
        if caption then caption:free() end
        caption = TextWidget:new{ text = self.caption_text, face = face(px), bold = self.active and true or MEDIUM,
            fgcolor = palette.ink }
        px = px - 1
    until caption:getSize().w <= fit or px < u(7)
    if caption:getSize().w > fit then
        -- Still too wide at the smallest size: truncate as before.
        caption:free()
        caption = TextWidget:new{ text = self.caption_text, face = face(px + 1), bold = self.active and true or MEDIUM,
            fgcolor = palette.ink, max_width = fit }
    end
    self.caption = caption
    -- Exit centers its visible ink: the caption's text box has empty space
    -- under the letters, which left the pair sitting high in its space.
    if self.center_ink then
        -- Measuring is best effort: without it the pair keeps the box layout.
        local ok, glyph_ink, caption_ink = pcall(function() return inkRows(self.glyph), inkRows(caption) end)
        if ok and glyph_ink and caption_ink then self.ink = { top = glyph_ink.top, bottom = caption_ink.bottom } end
    end
end

function RailButton:paintGlyph(bb, x, y)
    self.glyph:paintTo(bb, x, y)
    self._painted = true
end

function RailButton:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local p = palette
    if self.active then
        fill(bb, x, y, self.width, self.height, p.rail_active)
        fill(bb, x, y, u(3), self.height, p.mark)
    end
    if self.separated then
        fill(bb, x, y, self.width - math.max(1, u(1)), math.max(1, u(1)), p.exit_line)
    end
    local gs, cs = self.glyph:getSize(), self.caption:getSize()
    local top = y + math.floor((self.height - gs.h - u(3) - cs.h) / 2)
    if self.ink then
        local ink_bottom = gs.h + u(3) + self.ink.bottom
        top = y + math.floor((self.height - self.ink.top - ink_bottom) / 2 + 0.5)
    end
    self:paintGlyph(bb, x + math.floor((self.width - gs.w) / 2), top)
    self.caption:paintTo(bb, x + math.floor((self.width - cs.w) / 2), top + gs.h + u(3))
end

function RailButton:onTapSelect()
    if self._painted and not self.disabled then self.callback() end
    return true
end

function RailButton:free()
    self.glyph:free()
    self.caption:free()
end

-- Heading and pager icon buttons. The glyph keeps its place; the hit area
-- is at least 44 design px wide around it.
local IconButtonArea = RailButton:extend{}

function IconButtonArea:init()
    self.dimen = rect(0, 0, self.width, self.height)
    self.ges_events = { TapSelect = { GestureRange:new{ ges = "tap", range = self.dimen } } }
    if self.pager_label then
        self.glyph = TextWidget:new{ text = self.pager_label, face = face(u(15)),
            max_width = self.width - u(4), fgcolor = self.disabled and palette.disabled or palette.ink }
    else
        self.glyph = icon(self.icon_name, u(self.glyph_size or 18), "ink")
    end
end

-- A pager arrow can take taps outside its 44-unit slot.
function IconButtonArea:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local gs = self.glyph:getSize()
    local offset = math.floor((self.width - gs.w) / 2)
    if self.pager_label then offset = self.next_page and self.width - gs.w - u(6) or u(6) end
    self:paintGlyph(bb, x + offset, y + math.floor((self.height - gs.h) / 2))
end

function IconButtonArea:free()
    self.glyph:free()
end

-- The Fern pill (approved 2026-12-12): the frond and a serif "Fern" left of ×,
-- on every panel page except About Fern, which it opens. `solo` draws the
-- frond alone, for a title that would not fit beside the full pill. The target
-- spans the header's height and at least 44 design px.
local FernButton = RailButton:extend{}

function FernButton:init()
    self.pill_h = u(44)
    self.glyph_size = u(20)
    self.glyph = icon("fern", self.glyph_size, "green")
    local w = u(6) + self.glyph_size
    if self.solo then
        w = w + u(6)
    else
        local glyph = Theme.resolved().rail_glyph
        self.caption = TextWidget:new{ text = "Fern", face = face(u(16), true), fgcolor = token(glyph) }
        w = w + u(5) + self.caption:getSize().w + u(10)
    end
    self.pill_w = w
    -- The pill's place inside the target: `right` is the pill's right edge.
    self.width = math.max(u(44), w + u(8))
    self.height = self.height or u(56.6)
    self.pill_x = self.width - u(2) - w
    self.pill_y = math.floor((self.height - self.pill_h) / 2)
    self.dimen = rect(0, 0, self.width, self.height)
    self.ges_events = { TapSelect = { GestureRange:new{ ges = "tap", range = self.dimen } } }
end

function FernButton:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local p = palette
    local px, py, w, h = x + self.pill_x, y + self.pill_y, self.pill_w, self.pill_h
    local r = math.floor(h / 2)
    local corners = rgb and has_rounded and roundedBuffer(bb) or bb
    fillRound(corners, px, py, w, h, p.card, r)
    outline(corners, px, py, w, h, math.max(1, u(1)), p.card_line, r)
    self.glyph:paintTo(bb, px + u(6), py + math.floor((h - self.glyph_size) / 2))
    if self.caption then
        local cs = self.caption:getSize()
        self.caption:paintTo(bb, px + u(6) + self.glyph_size + u(5), py + math.floor((h - cs.h) / 2) + u(1))
    end
    self._painted = true
end

function FernButton:free()
    self.glyph:free()
    if self.caption then self.caption:free() end
end

-- ── Panel ───────────────────────────────────────────────────────────────
local Panel = TouchMenu:extend{
    covers_header = true,
    is_fresh = true,
}
M.Panel = Panel

function Panel:init()
    colors()
    self.screen_size = Screen:getSize()
    self.show_parent = self.show_parent or self
    self.item_table_stack = {}
    self.page_scopes = {}
    self.settings_glyph_pages = {}
    self.layout = {}
    self.top = self.top or 0
    self.width = self.screen_size.w
    local chrome = package.loaded.kobo_reader_chrome
    self.paints_home_strip = self.host == "home" and chrome and chrome.hasHomeStatusBar
        and chrome.hasHomeStatusBar(self.ui)
    -- Gallery at 568 px: an 11% rail (61 px with its rule), a 10cqw header
    -- (56.6 px) whose divider the first row meets directly.
    self.rail_w = u(61)
    self.rail_line_w = math.max(1, u(1))
    self.head_h = u(56.6)
    -- Gallery: 8.4cqw rows (48 px), a 102 px card with 10/3 px margins, 44 px targets.
    self.row_h = math.max(u(44), ut(48))
    self.card_h = ut(102) + u(13)
    self.pager_h = u(44)
    self.pad_l = math.floor((self.width - self.rail_w) * 0.05)
    self.pad_r = math.floor((self.width - self.rail_w) * 0.045)
    self.content_w = self.width - self.rail_w - self.pad_l - self.pad_r
    -- Gallery minimum heights: 362 px on Home, 392 px in a book.
    self.min_h = math.min(u(self.host == "reader" and 392 or 362), self.screen_size.h - self.top)
    self.standard_max_h = math.max(self.min_h, math.floor(self.screen_size.h * 0.86) - self.top)
    self.max_h = self.standard_max_h
    self.dimen = rect(0, self.top, self.width, self.min_h)
    if not self.close_callback then
        self.close_callback = function() UIManager:close(self.show_parent) end
    end
    self.ges_events = {
        TapCloseAllMenus = { GestureRange:new{ ges = "tap", range = rect(0, 0, self.screen_size.w, self.screen_size.h) } },
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
        Pan = { GestureRange:new{ ges = "pan", range = self.dimen } },
    }
    self.key_events = {}
    if Device:hasKeys() then
        self.key_events.Back = { { Device.input.group.Back } }
        self.key_events.Close = { { "Menu" } }
        self.key_events.NextPage = { { Device.input.group.PgFwd } }
        self.key_events.PrevPage = { { Device.input.group.PgBack } }
    end
    self.widgets = {}
    local index = self.last_index or 1
    if index > #self.tab_item_table then index = 1 end
    self:switchMenuTab(index)
end

-- Opening or closing an attached panel also changes the status bar above it.
function Panel:paintedRegion(dimen)
    local region = (dimen or self.dimen):copy()
    region.h = region.h + (self.cut_h or 0)
    if (self.paints_strip or self.paints_home_strip) and self.top > 0 then
        region = region:combine(rect(0, 0, self.width, self.top))
    end
    return region
end

-- Home's status bar, when the panel can paint it over the Home already on screen: no other window lies
-- over the panel or between the two, and the Search field does not cover the bar.
function Panel:homeStatusBar()
    local find = package.loaded.kobo_reader_chrome.homeStatusBar
    if find and UIManager:getNthTopWidget() == self.show_parent and UIManager:getNthTopWidget(2) == self.ui then
        return find(self.ui)
    end
end

function Panel:refreshSoon()
    if self.queued then return end
    self.queued = function()
        self.queued = nil
        if not self.visible then return end
        if self.rebuild_pending then
            self.rebuild_pending = nil
            self:rebuildCurrent()
        end
        self:updateItems()
    end
    UIManager:nextTick(self.queued)
end

function Panel:onFernSSHStatusChanged()
    if self.item_table.fern_ssh then
        self:refreshSoon()
        return
    end
    for _, item in ipairs(self.item_table) do
        if item.id == "ssh" then
            self:refreshSoon()
            return
        end
    end
end

-- A reader setting changed: rebuild the page on screen with the next refresh,
-- and the pages under it when Back returns to them (stock needs_refresh).
function Panel:configChanged()
    for _, list in ipairs(self.item_table_stack) do
        if list.refresh_func then list.needs_refresh = true end
    end
    -- Every tab's first screen too: the rail returns to it without Back.
    for _, list in ipairs(self.tab_item_table or {}) do
        if list.refresh_func then list.needs_refresh = true end
    end
    self.rebuild_pending = true
    self:refreshSoon()
end

-- A page built again by its refresh_func (when marked, or forced), else as it was.
local function rebuilt(list, force)
    if not ((force or list.needs_refresh) and list.refresh_func) then return list end
    local ok, fresh = pcall(list.refresh_func)
    if ok and type(fresh) == "table" then return fresh end
    if not ok then require("logger").warn("Kobo menu panel: page rebuild failed:", fresh) end
    return list
end

-- Stock switchMenuTab reinstalls the tab's first screen as it was; build a
-- marked one again first (rail taps and openMenu both come through here).
function Panel:switchMenuTab(tab_num)
    self.settings_glyph_pages = {}
    -- The rail and Menu search start Layout again on its own page, not on Font.
    self.return_to_fonts = nil
    if self.parts and self.parts.text then self:freeWidgets() end
    local tab = self.tab_item_table[tab_num]
    if tab and tab.needs_refresh then
        local fresh = rebuilt(tab)
        tab.needs_refresh = nil
        if fresh ~= tab then
            fresh.needs_refresh = nil
            self.tab_item_table[tab_num] = fresh
        end
    end
    return TouchMenu.switchMenuTab(self, tab_num)
end

function Panel:rebuildCurrent()
    if self.item_table then self:setPage(rebuilt(self.item_table, true)) end
end

-- The page shown at the current depth; a first screen is also its tab.
function Panel:setPage(list)
    self.item_table = list
    if #self.item_table_stack == 0 then self.tab_item_table[self.cur_tab] = list end
end

-- Stock backToUpperMenu, with the first screen kept as the tab when it is rebuilt.
function Panel:backToUpperMenu(no_close)
    if #self.item_table_stack == 0 then
        if not no_close then self:closeMenu() end
        return
    end
    -- About Fern opened from the header pill returns to the page it covered,
    -- and that page's own Back still finds its row.
    local leaving = self.item_table or {}
    self.settings_glyph_pages[#self.item_table_stack] = nil
    self:setPage(rebuilt(table.remove(self.item_table_stack)))
    if leaving.kobo_return_page then
        self:updateItems(leaving.kobo_return_page)
        self.parent_id = leaving.kobo_return_parent
        return
    end
    self:updateItems(1, self.parent_id)
    self.parent_id = nil
end

-- The header pill: About Fern as a subpage over the page on screen.
function Panel:openAbout()
    local about = M.about
    if not about or self.closed or (self.item_table and self.item_table.kobo_about) then return end
    local page, parent, depth = self.page or 1, self.parent_id, #self.item_table_stack
    self:onMenuSelect(about.row())
    if #self.item_table_stack > depth and self.item_table.kobo_about then
        self.item_table.kobo_return_page, self.item_table.kobo_return_parent = page, parent
    end
end

-- Stay where the reader was (U9): stock closes the panel after any plain
-- action row (no check, no keep_menu_open). Rows that act in place and
-- whose answer is not a new screen stay open instead; their own message, if
-- any, opens over the panel and closing it returns here. Listed by their
-- stock text (plugins' rows have no id). Fern's own rows set keep_menu_open
-- themselves; rows that go somewhere (a book, a list, a settings screen)
-- still close.
Panel.STAYS = {
    [_("Push progress from this device now")] = true, -- Progress sync (KOSync)
    [_("Pull progress from other devices now")] = true,
}

-- Page providers are optional. A missing provider (or an explicit false)
-- leaves selection to the native action, including its holds and conditions.
function Panel:openPage(key)
    local pages = package.loaded.fern_panel_pages
    local page = pages and pages[key]
    if not (page and type(page.open) == "function") or self.closed then return false end
    local request = {}
    self.page_request = request
    local function onReturn()
        if self.closed or self.page_request ~= request then return end
        self.page_request = nil
        self:configChanged()
    end
    local ok, opened = pcall(page.open, self, onReturn)
    if ok and opened ~= false then return true end
    if not ok then require("logger").warn("Panel page failed:", key, opened) end
    self.page_request = nil
    return false
end

function Panel:onMenuSelect(item, tap_on_checkmark)
    if self.closed then return true end
    if item and item.kobo_current and not item.kobo_current() then
        self:refreshNarrationCard()
        return true
    end
    if item and item.kobo_page and not item.kobo_search_path then
        if self:openPage(item.kobo_page) then return true end
        if item.kobo_provider_only then
            item.kobo_provider_only()
            self:rebuildCurrent()
            self:updateItems()
            return true
        end
    end
    if type(item) == "table" and not item.keep_menu_open and not (item.checked or item.checked_func)
            and not (item.sub_item_table or item.sub_item_table_func)
            and (item.kobo_stays or Panel.STAYS[getMenuText(item)]) then
        item.keep_menu_open = true
    end
    -- A selection can push one level. Keep the enclosing page through
    -- ordinary choice lists, even when stock rebuilds their parent on Back.
    local depth = #self.item_table_stack
    local scope = self.page_scopes[depth]
    if self.item_table.kobo_key == "settings" then scope = "settings" end
    if item.id == "statistics" then
        scope = "statistics"
    elseif scope == "settings" then
        scope = "settings_section"
    elseif item.id == "audiobook" and not scope then
        scope = "narration_settings"
    end
    self.page_scopes[depth + 1] = scope
    self.pending_title = getMenuText(item)
    self.settings_glyph_pages[depth + 1] = submenuGlyphPage(self, item, self.pending_title)
    local tools = package.loaded.fern_extensions
    if tools and tools.arrangeGesture and item.keep_menu_open and item.callback then
        local arrange = tools.arrangeGesture(item.callback)
        if arrange then item = setmetatable({ callback = arrange }, { __index = item }) end
    end
    local result = TouchMenu.onMenuSelect(self, item, tap_on_checkmark)
    if #self.item_table_stack <= depth then self.settings_glyph_pages[depth + 1] = nil end
    self.pending_title = nil
    return result
end

-- Whether the card of Original narration is on the page shown.
function Panel:showsNarrationCard()
    for _, part in ipairs(self.parts and self.parts.rows or {}) do
        local item = part.widget.item
        if item and item.kobo_narration and item.kobo_card then return true end
    end
    return false
end

function Panel:refreshNarrationCard()
    if not self.visible or self.closed then return end
    -- Pause and resume only change the card. Start and stop can move the
    -- plugin command between Audio and Playback & recordings. Replace both,
    -- including the pages Back will return to, without leaving a deeper page.
    for i, tab in ipairs(self.tab_item_table) do
        if tab.kobo_audio_changed and tab.kobo_audio_changed() then
            local fresh = rebuilt(tab, true)
            self.tab_item_table[i] = fresh
            if self.cur_tab ~= i then return end
            local function replace(list)
                if list == tab then return fresh end
                if tab.kobo_playback and fresh.kobo_playback and list.kobo_title == tab.kobo_playback.text then
                    return fresh.kobo_playback.sub_item_table_func()
                end
                return list
            end
            for j, list in ipairs(self.item_table_stack) do self.item_table_stack[j] = replace(list) end
            local list = replace(self.item_table)
            if list ~= self.item_table then
                self.item_table = list
                self:updateItems(self.page)
            end
            return
        end
    end
    for _, widget in ipairs(self.widgets) do
        if widget.item and widget.item.kobo_narration then
            widget:refreshState()
            return
        end
    end
end

function Panel:freeWidgets()
    for _, widget in ipairs(self.widgets) do widget:free() end
    self.widgets = {}
end

function Panel:pageTitle()
    local table_ = self.item_table
    if not table_.kobo_title and #self.item_table_stack > 0 and self.pending_title then
        table_.kobo_title = self.pending_title
    end
    if #self.item_table_stack == 0 then
        return self.tab_item_table[self.cur_tab].kobo_title or self.tab_item_table[self.cur_tab].kobo_caption
    end
    return table_.kobo_title or ""
end

function Panel:visibleItems()
    local items = {}
    for _, item in ipairs(self.item_table) do
        if item.kobo_card or item.kobo_widget or item.text or item.text_func
                or item.kobo_stepper then
            items[#items + 1] = item
        end
    end
    return items
end

-- Pages without a full refresh of their own (updateItems).
local QUIET = { none = true, settings = true, settings_section = true }

function Panel:updateItems(target_page, target_item_id)
    -- A native callback may close the panel and TouchMenu then asks it to
    -- update: a closed panel neither rebuilds nor refreshes.
    if self.closed then return end
    -- Not on screen yet (init): onShow builds it once, on the page asked for here.
    if self.not_shown then
        self.pending_build = { target_page or self.pending_build and self.pending_build[1], target_item_id }
        return
    end
    self.pending_build = nil
    -- The native stretch dialog calls updateItems after each choice.
    if self.item_table.kobo_wallpaper_options then self:rebuildCurrent() end
    local mount, page_on = self.item_table.mount_text, self.parts and self.parts.text
    if mount and page_on and not page_on.closed then
        self.may_change_below = true
        page_on.update()
        return
    end
    self:freeWidgets()
    colors()
    -- Layout takes the place of the rail, the heading and the rows (FernTextPage.lua).
    local opening, shown_page = self.is_fresh, self.showing_page
    if mount and mount(self) then
        self.showing_page = nil
        if shown_page == "about" and self.end_wait then self.end_wait() end
        if opening then UIManager:setDirty(self.show_parent, "flashui", self:paintedRegion())
        elseif shown_page and not QUIET[shown_page] then UIManager:setDirty("all", "full") end
        return
    end
    local rail_changed = self.rail_fill and (self.rail_fill ~= palette.rail or self.rail_rule ~= palette.rail_line)
    self.rail_fill, self.rail_rule = palette.rail, palette.rail_line
    -- As stock: each row knows its place in item_table (native callbacks
    -- remove a row with table.remove(menu.item_table, item.idx)).
    for i, item in ipairs(self.item_table) do item.idx = i end
    local items = self:visibleItems()
    local samples = {}
    -- In landscape Settings, Where colors apply and the rows under the squares
    -- of Theme & colors can stand in two columns.
    local theme_grid = self.item_table.kobo_theme_grid
    local wide = self.width > self.screen_size.h
    local may_pair = wide and #items > 1 and (theme_grid or self.item_table.kobo_key == "settings"
        or self.item_table.kobo_title == _("Where colors apply"))
    local gap = u(25)
    local column_w = math.floor((self.content_w - gap) / 2)
    -- The rows that draw themselves and open the theme page keep the whole width.
    local lead = 0
    while theme_grid and items[lead + 1] and items[lead + 1].kobo_widget do lead = lead + 1 end
    local function drawSamples(pair)
        for i, item in ipairs(items) do
            if item.kobo_widget then
                if samples[item] then samples[item]:free() end
                -- A row that draws itself (Theme & colors): item.kobo_widget(panel,
                -- width) returns a widget with a height, paintTo and free.
                samples[item] = item.kobo_widget(self, pair and i > lead and column_w or self.content_w)
            end
        end
    end
    drawSamples(may_pair)
    -- Page the rows to the available height; a card is taller than a row.
    local max_h = math.min(self.max_h, self.screen_size.h - self.top)
    -- Custom pages measure themselves against the existing height. New
    -- lists can use the rest of the screen without resizing those pages.
    if self.max_h == self.standard_max_h and not self.item_table.kobo_about
            and self.item_table.kobo_title ~= _("Sleep screen cover")
            and self.item_table.kobo_title ~= _("Bluetooth")
            and self.item_table.kobo_title ~= _("Bluetooth settings") then
        max_h = self.screen_size.h - self.top
    end
    -- The pages under Layout end with its "This book only" strip, beside the rail.
    local tab_now = #self.item_table_stack > 0 and not self.item_table.kobo_about and self.tab_item_table[self.cur_tab]
    local strip = tab_now and tab_now.text_strip and tab_now.text_strip(self, self.width - self.rail_w)
    local strip_h = strip and strip.dimen.h or 0
    max_h = max_h - strip_h
    local avail = max_h - self.head_h - u(12)
    local line_h = self.row_h
    local function height(item)
        if samples[item] then return samples[item].height end
        return item.kobo_card and self.card_h or line_h
    end
    local function sum(from, to)
        local h = 0
        for i = from, to do h = h + height(items[i]) end
        return h
    end
    -- Read the left column first. Keep the single column if large type or
    -- a folder header would push the last control below the screen.
    local half = lead + math.ceil((#items - lead) / 2)
    local paired, lines, lines_h = may_pair, {}, 0
    if may_pair then
        for i = lead + 1, half do
            lines[i] = math.max(height(items[i]), items[i + half - lead] and height(items[i + half - lead]) or 0)
            lines_h = lines_h + lines[i]
        end
        paired = sum(1, lead) + lines_h <= avail and not (theme_grid and sum(1, #items) <= avail)
        if not paired and not theme_grid then drawSamples(false) end
    end
    -- One column under the squares: lower rows, so that more of them share the page.
    -- Less room below the last row keeps all of them, "Restore the default look" too, on one upright page.
    local fits = theme_grid and avail + u(5) or avail
    if theme_grid and not paired and sum(1, #items) > avail then line_h = math.min(line_h, math.max(u(44), ut(44))) end
    local total = sum(1, #items)
    local pages, page_h = { {} }, 0
    local limit = paired and total or total > fits and avail - self.pager_h or fits
    for _, item in ipairs(items) do
        if page_h + height(item) > limit and #pages[#pages] > 0 then
            pages[#pages + 1] = {}
            page_h = 0
        end
        table.insert(pages[#pages], item)
        page_h = page_h + height(item)
    end
    if target_item_id then
        for p, list in ipairs(pages) do
            for _, item in ipairs(list) do
                if item.menu_item_id == target_item_id then target_page = p end
            end
        end
    end
    self.page_num = #pages
    self.page = math.max(1, math.min(target_page or self.page or 1, self.page_num))
    self.perpage = #pages[self.page]
    -- Live menu watchers need the actual offset, even on a short last page.
    self.kobo_first_row = self.perpage > 0 and pages[self.page][1].idx or nil

    -- Rail
    local rail_y, rail = 0, {}
    for i, tab in ipairs(self.tab_item_table) do
        local button = RailButton:new{
            panel = self, width = self.rail_w, height = u(52), icon_name = tab.kobo_icon,
            caption_text = tab.kobo_caption, active = i == self.cur_tab,
            callback = function()
                self:switchMenuTab(i)
            end,
        }
        rail[#rail + 1] = { widget = button, y = u(7) + rail_y }
        rail_y = rail_y + u(52) + u(3)
        self.widgets[#self.widgets + 1] = button
    end

    -- Heading
    local head = {}
    local x0 = self.rail_w + self.pad_l
    local title_x = x0
    if #self.item_table_stack > 0 then
        -- Glyph centered where it always was (x0 + 10); 44 px wide target.
        local back = IconButtonArea:new{ panel = self, width = u(44), height = self.head_h, icon_name = "back",
            glyph_size = 19, callback = function() self:backToUpperMenu() end }
        head[#head + 1] = { widget = back, x = x0 - u(12), y = 0 }
        self.widgets[#self.widgets + 1] = back
        title_x = x0 + u(30)
    end
    local close = IconButtonArea:new{ panel = self, width = u(44), height = self.head_h, icon_name = "x",
        glyph_size = 19, callback = function() self:closeMenu() end }
    head[#head + 1] = { widget = close, x = self.width - self.pad_r - u(38), y = 0 }
    -- The hit area reaches the panel's right edge; the glyph and its press
    -- chip stay where they are (header geometry is fixed).
    local reach = self.width - (self.width - self.pad_r - u(38) + close.width)
    if reach > 0 then close.dimen.w = close.width + reach end
    self.widgets[#self.widgets + 1] = close
    local title_text = self:pageTitle()
    local title_right = self.width - self.pad_r - u(40)
    -- The Fern pill ends where the title used to (40 design px left of the
    -- content edge); its target meets ×'s. A title that would not fit beside
    -- the full pill gets the frond alone.
    if M.about and not self.item_table.kobo_about and self.item_table.kobo_key ~= "more" then
        local function pill(solo)
            return FernButton:new{ panel = self, height = self.head_h, solo = solo,
                callback = function() self:openAbout() end }
        end
        local fern = pill(false)
        local natural = TextWidget:new{ text = title_text, face = face(u(27), true) }
        if natural:getSize().w > title_right - fern.pill_w - u(8) - title_x then
            fern:free()
            fern = pill(true)
        end
        natural:free()
        local fern_x = title_right + u(2) - fern.width
        head[#head + 1] = { widget = fern, x = fern_x, y = 0 }
        self.widgets[#self.widgets + 1] = fern
        title_right = fern_x + fern.pill_x - u(8)
    end
    local title = TextWidget:new{ text = title_text, face = face(u(27), true), fgcolor = palette.ink,
        max_width = title_right - title_x }
    -- Approved 2026-12-09: the title text sits 4 design px below the gallery's centered
    -- baseline. Centering the text box already lands it 0.9 px lower than the gallery
    -- (measured on the renders), so the box moves 3.1 px. Only the text moves; header
    -- height, divider, controls and rows keep their positions.
    head[#head + 1] = { widget = title, x = title_x,
        y = math.floor((self.head_h - title:getSize().h) / 2) + u(3.1), plain = true }

    -- Rows
    local rows, y = {}, self.head_h
    local list = pages[self.page]
    local indent = false
    for _, item in ipairs(list) do
        if not samples[item] and rowGlyph(item, nil, self) then indent = true break end
    end
    local pair_y = self.head_h + (paired and sum(1, lead) or 0)
    for i, item in ipairs(list) do
        local right = paired and i > half
        if paired and i == half + 1 then y = pair_y end
        local line = paired and lines[right and i - half + lead or i]
        local last = i == #list or paired and i == half
        local row = samples[item]
        if row then
            samples[item] = nil
            row.index, row.last = i, last
            -- Both rows of a line are as tall as the taller one.
            if line and row.grow then row:grow(line) end
        else
            local class = item.kobo_card and Card or Row
            row = class:new{ panel = self, item = item, width = line and column_w or self.content_w, index = i,
                height = item.kobo_card and self.card_h or line or line_h, last = last, indent = indent,
                whole_value = theme_grid and paired }
        end
        rows[#rows + 1] = { widget = row, x = right and x0 + column_w + gap or x0, y = y }
        y = y + (line or row.height)
        self.widgets[#self.widgets + 1] = row
    end
    for _, sample in pairs(samples) do sample:free() end
    if paired then y = pair_y + lines_h end
    if self.page_num > 1 then
        -- Keep the count and both targets level on a short final page.
        y = max_h - self.pager_h - u(12)
        local label = TextWidget:new{ text = string.format("%d / %d", self.page, self.page_num),
            face = face(u(14)), fgcolor = palette.muted }
        local cx = x0 + math.floor(self.content_w / 2)
        local label_x, label_w = cx - math.floor(label:getSize().w / 2), label:getSize().w
        local prev_x = x0
        local next_x = label_x + label_w + u(10)
        local prev = IconButtonArea:new{
            panel = self, width = label_x - u(10) - prev_x, height = self.pager_h,
            pager_label = _("‹ Previous"), disabled = self.page == 1,
            callback = function() self:onPrevPage() end }
        local next_ = IconButtonArea:new{
            panel = self, width = x0 + self.content_w - next_x, height = self.pager_h,
            pager_label = _("Next ›"), next_page = true, disabled = self.page == self.page_num,
            callback = function() self:onNextPage() end }
        rows[#rows + 1] = { widget = prev, x = prev_x, y = y }
        rows[#rows + 1] = { widget = label, x = label_x,
            y = y + math.floor((self.pager_h - label:getSize().h) / 2), plain = true }
        rows[#rows + 1] = { widget = next_, x = next_x, y = y }
        self.widgets[#self.widgets + 1] = prev
        self.widgets[#self.widgets + 1] = next_
        y = y + self.pager_h
    end
    -- 10 px content padding and the 2 px bottom edge, as in the gallery.
    local panel_h = math.max(self.min_h, math.min(max_h, y + u(12)) + strip_h)
    -- A line of the book that the lower edge would cut in half is covered whole.
    local cut, cut_before = 0, self.cut_h or 0
    if strip then
        strip.dimen.x, strip.dimen.y = self.rail_w, self.top + panel_h - strip_h
        self.widgets[#self.widgets + 1] = strip
        cut = tab_now.text_cut(self.top + panel_h, self.width)
    end
    self.cut_h = cut
    local exit_item = self.exit_item
    if exit_item then
        -- Its space runs from the separator down to the panel's bottom edge.
        local exit = RailButton:new{ panel = self, width = self.rail_w, height = u(44) + u(7), icon_name = "exit",
            caption_text = _("Exit"), small = true, separated = true, center_ink = true,
            callback = function() self:onMenuSelect(exit_item) end }
        -- The gallery rail's 7 px bottom padding above the panel's 2 px edge.
        rail[#rail + 1] = { widget = exit, y = panel_h - u(44) - u(9) }
        self.widgets[#self.widgets + 1] = exit
    end
    self.parts = { rail = rail, head = head, rows = rows, title = title,
        strip = strip, strip_y = panel_h - strip_h, cut = strip and tab_now.text_cut,
        divider_y = pair_y, divider_h = paired and lines_h, pager_y = self.page_num > 1 and y - self.pager_h }
    local signatures = {}
    for i, part in ipairs(rows) do
        if i > #list then break end
        signatures[i] = part.widget.signature or "-"
    end
    local covers = false
    for i = 1, #list do
        local card = list[i].kobo_card
        if card and (card.cover or card.file) then covers = true end
    end
    local before, row_only = self.signatures, self.refresh_row
    self.signatures, self.refresh_row = signatures, nil
    local layout = table.concat({ self.cur_tab, #self.item_table_stack, self.page, self.page_num }, ".")
    local same_layout = self.layout_key == layout
    self.layout_key = layout
    -- Built again in place: a setting changed, maybe one that shows under the panel.
    if same_layout then self.may_change_below = true end

    local old = self.dimen:copy()
    self.dimen.h = panel_h
    self.ges_events.Swipe[1].range = self.dimen
    self.ges_events.Pan[1].range = self.dimen
    local fresh = self.is_fresh
    self.is_fresh = false
    local region = old:combine(self.dimen)
    if cut > 0 or cut_before > 0 then
        region = region:combine(rect(0, self.top, self.width, math.max(old.h + cut_before, panel_h + cut)))
    end
    local refresh_strip = fresh or rail_changed and (self.paints_strip or self.paints_home_strip)
    if refresh_strip then
        region = self:paintedRegion(region)
        -- Home owns its status bar. On opening, only the bar changes: this window's paint draws it (paintTo),
        -- and Home stays as it is. Otherwise repaint Home in the same frame.
        if self.paints_home_strip then
            self.home_bar_due = fresh and self:homeStatusBar() ~= nil
            if not self.home_bar_due then UIManager:setDirty(self.ui) end
        end
    end
    local over_home = self.home_bar_due
    -- A stepper tap that changed only its own row refreshes that row.
    if row_only and not refresh_strip and same_layout and old.h == panel_h and before and #before == #signatures then
        local changed
        for i = 1, #signatures do
            if before[i] ~= signatures[i] and i ~= row_only then changed = true break end
        end
        local part = rows[row_only]
        if not changed and part then
            region = rect(self.dimen.x + part.x, self.dimen.y + part.y, part.widget.width, part.widget.height)
            covers = part.widget.item ~= nil and part.widget.item.kobo_card ~= nil and covers
            if strip then region = region:combine(strip.dimen) end
        end
    end
    -- About Fern, a statistics page and Narration settings get a full refresh on entry and return, never at a list
    -- step. Settings changes without a flash, like the other categories (docs/display.md says why).
    local depth = #self.item_table_stack
    local page = self.page_scopes[depth]
    if self.item_table.kobo_about then page = "about"
    elseif self.item_table.kobo_key == "settings" then page = "settings" end
    local paint_all = panel_h + cut < old.h + cut_before
    local step = page ~= self.showing_page
    -- The windows below may look different: this step paints them and refreshes the whole screen. Within one kind
    -- of page that happens only when they are painted anyway.
    if (self.may_change_below or rail_changed) and (step or paint_all) then
        self.may_change_below = nil
        paint_all, region = true, rect(0, 0, self.screen_size.w, self.screen_size.h)
    end
    if step then
        local quiet = QUIET[page or "none"] and QUIET[self.showing_page or "none"]
        -- A redraw of Home left waiting under About Fern shares this refresh.
        if self.showing_page == "about" and self.end_wait then self.end_wait() end
        self.showing_page = page
        -- The windows below are painted again only when they may look different or the panel uncovers part of
        -- them. A window over the panel, as the minified player can be, may be see-through, so it needs them too.
        paint_all = paint_all or UIManager:getNthTopWidget() ~= self.show_parent
        if not quiet then
            -- Folders always paint them.
            if paint_all or self.host == "home" and not self.paints_home_strip then
                UIManager:setDirty("all", "full")
            else
                UIManager:setDirty(self.show_parent)
                UIManager:setDirty(nil, "full") -- dithered when any window is, as with "all"
            end
            return
        end
    end
    -- Cover art refreshes dithered, and so does the opening over a Home that shows covers.
    UIManager:setDirty(paint_all and "all" or self.show_parent, function()
        return fresh and "flashui" or "ui", region, covers or over_home and self.ui.dithered or nil
    end)
end

function Panel:paintTo(bb, x, y)
    local parts = self.parts
    if not parts then return end
    if parts.text then return parts.text:paintTo(bb, x, y + self.top) end
    if self.home_bar_due then
        self.home_bar_due = nil
        local bar = package.loaded.kobo_reader_chrome.homeStatusBar(self.ui)
        if bar then
            -- A mark that changed since Home's last paint asks for its refresh and a paint of Home. The refresh
            -- stays; this paint is the one it asked for, so only a request from before it stays too.
            local waiting = UIManager._dirty[self.ui]
            bar:paintTo(bb, bar.dimen.x, bar.dimen.y)
            UIManager._dirty[self.ui] = waiting
        end
    end
    local p = palette
    local top = y + self.top
    local h = self.dimen.h
    self.dimen.x = x
    fill(bb, x, top, self.width, h, p.paper)
    fill(bb, x, top, self.rail_w, h, p.rail)
    fill(bb, x + self.rail_w - self.rail_line_w, top, self.rail_line_w, h, p.rail_line)
    for _, part in ipairs(parts.rail) do part.widget:paintTo(bb, x, top + part.y) end
    for _, part in ipairs(parts.head) do part.widget:paintTo(bb, x + part.x, top + part.y) end
    local line = math.max(1, u(1.5))
    fill(bb, x + self.rail_w + self.pad_l, top + self.head_h - line, self.content_w, line, p.head_line)
    local left = x + self.rail_w + self.pad_l
    if parts.divider_h then
        fill(bb, left + math.floor(self.content_w / 2), top + parts.divider_y, u(1), parts.divider_h, p.row_line)
    end
    if parts.pager_y then fill(bb, left, top + parts.pager_y, self.content_w, u(1), p.row_line) end
    for _, part in ipairs(parts.rows) do part.widget:paintTo(bb, x + part.x, top + part.y) end
    if parts.strip then parts.strip:paintTo(bb, x + self.rail_w, top + parts.strip_y) end
    fill(bb, x, top + h - u(2), self.width, u(2), p.edge)
    if parts.cut then
        parts.cut(top + h, self.width, function(left, span, height)
            bb:paintRect(x + left, top + h, span, height, BB.COLOR_WHITE)
        end)
    end
end

function Panel:propagateEvent(event)
    for _, widget in ipairs(self.widgets) do
        if widget:handleEvent(event) then return true end
    end
end

function Panel:onTapCloseAllMenus(_, ges)
    if ges.pos:notIntersectWith(self.dimen) then
        if self.forward_outside and self.forward_outside(ges) then return true end
        self:closeMenu()
    end
    return true
end

function Panel:onSwipe(_, ges)
    local direction = BD.flipDirectionIfMirroredUILayout(ges.direction)
    if direction == "west" then
        self:onNextPage()
    elseif direction == "east" then
        self:onPrevPage()
    elseif direction == "north" then
        self:closeMenu()
    end
    return true
end

-- Layout's Font page turns its own pages.
function Panel:turnPage(target)
    local page = self.parts and self.parts.text
    if not page then return false end
    if page:control(target) then page:activate(target) end
    return true
end

function Panel:onNextPage()
    return self:turnPage("next") or TouchMenu.onNextPage(self)
end

function Panel:onPrevPage()
    return self:turnPage("prev") or TouchMenu.onPrevPage(self)
end

-- Opens a setting drawn on Layout, from wherever the panel is.
function Panel:openTextSetting(key)
    for i, tab in ipairs(self.closed and {} or self.tab_item_table) do
        if tab.mount_text then
            self:switchMenuTab(i)
            if self.parts and self.parts.text then self.parts.text:openSetting(key) end
            return
        end
    end
end

function Panel:onShow()
    self.visible = true
    -- Shown by a host that created it with not_shown: build (and flash) now.
    if self.pending_build then
        self:updateItems(self.pending_build[1] or 1, self.pending_build[2])
    end
end

-- Closed: a narration that still waits shows its clock and Cancel in the book from here on, and a failure that was not
-- seen shows its window. `returns`: a panel that comes back after a rotation tells that failure itself.
function Panel:leaveNarration(returns)
    local plugin = self.ui and self.ui.audiobook
    local request = plugin and plugin.narrationWait and plugin:narrationWait()
    if request and request.reveal and not self.host_closing
            and (request.panel == self or request.failure and not returns) then request.reveal() end
end

function Panel:onCloseWidget()
    self.visible = false
    self.page_request = nil
    self.closed = true
    -- A redraw of Home that waits for a pause in the taps (2-clean-library-grid.lua) comes now.
    if self.end_wait then self.end_wait(self.host_closing) end
    if self.queued then UIManager:unschedule(self.queued); self.queued = nil end
    -- Storyteller on Home: a sign-in started from this panel and still waiting
    -- for approval stops with it (FernStorytellerAccount.lua; the plugin's own
    -- onCloseWidget does this in a book). A close for a rotation leaves it
    -- waiting: the code dialog stays up, and the panel that comes back, or
    -- the next one, stops it when the reader closes that.
    if self.host == "home" and not self.reflow_close and M.storyteller and M.storyteller.panelClosed then
        pcall(M.storyteller.panelClosed, self.ui)
    end
    self:freeWidgets()
    self:leaveNarration(self.returns)
    -- As stock TouchMenu: no flash while the host is being replaced (opening a
    -- book, reloading); the next window owns that refresh.
    if self.ui and self.ui.tearing_down then return end
    if self.showing_page then
        UIManager:setDirty("all", "full")
    else
        UIManager:setDirty(nil, "flashui", self:paintedRegion())
    end
end

-- Building these pages changes or asks something: the fallback fonts forget
-- saved ones, News downloader makes its folder and file, and Bluetooth
-- settings ask the radio. Search lists their rows and leaves the pages alone.
local unbuilt = { font_ui_fallbacks = true, news_downloader = true, audiobook_bluetooth = true }

-- A label that takes work to make has a plain name for the search, which so
-- never asks for the label.
local function searchText(item) return item.kobo_search_name or getMenuText(item) end

-- Search the panel’s current menu so results open the same Settings pages.
-- A row that asks not to be searched is listed too, without its page.
-- FernMenuSearch.lua shows them; self.searched_rows has how each row looks.
function Panel:search(query)
    local lowercase = require("ffi/utf8proc").lowercase
    local results, searched_rows = {}, {}
    self.searched_rows = searched_rows
    local place -- where the walk is, as far as rowGlyph asks a panel
    local function walk(rows, path, breadcrumb, depth)
        if rows.ignored_by_menu_search or depth >= 10 then return end
        for i, item in ipairs(rows) do
            if type(item) == "table" then
                local ok, text = pcall(searchText, item)
                -- As the page shows it: a card has a label, not a row's text.
                local shown = item.kobo_card and item.kobo_card.label or ok and type(text) == "string" and rowText(text)
                if shown and shown ~= "" then
                    local target = path .. "." .. i
                    local trail = breadcrumb .. "\n→ " .. shown
                    local enabled = item.enabled
                    if item.enabled_func then
                        local asked, value = pcall(item.enabled_func)
                        if asked then enabled = value end
                    end
                    searched_rows[target] = { id = item.id, text = text, glyph = rowGlyph(item, shown, place),
                        off = enabled == false, choice = item.radio }
                    if lowercase(shown):find(query, 1, true) then
                        results[#results + 1] = {shown, nil, target, trail}
                    end
                    -- A disabled row itself can be shown. Its children cannot
                    -- be reached by openMenu, nor can a text input be entered.
                    if (item.sub_item_table or item.sub_item_table_func) and item.enabled ~= false
                            and not item.ignored_by_menu_search and not unbuilt[item.id]
                            and not item.tap_input and not item.tap_input_func then
                        local allowed, enabled = true, true
                        if item.enabled_func then allowed, enabled = pcall(item.enabled_func) end
                        if allowed and enabled ~= false then
                            local children = item.sub_item_table
                            if item.sub_item_table_func then
                                local built, value = pcall(item.sub_item_table_func)
                                children = built and value or nil
                            end
                            if type(children) == "table" then
                                place.settings_glyph_pages[depth + 1] = submenuGlyphPage(place, item, text)
                                place.item_table_stack[depth + 1] = rows
                                walk(children, target, trail, depth + 1)
                                place.item_table_stack[depth + 1] = nil
                            end
                        end
                    end
                end
            end
        end
    end
    for i, tab in ipairs(self.tab_item_table) do
        place = { host = self.host, tab_item_table = self.tab_item_table, cur_tab = i,
            item_table_stack = {}, settings_glyph_pages = {} }
        walk(tab, tostring(i), tab.kobo_caption or "", 0)
    end
    return results
end

function Panel:onShowMenuSearch()
    if self.closed then return true end
    if self:openPage("search") then return true end
    TouchMenu.onShowMenuSearch(self)
    return true
end

-- Stock openMenu animates TouchMenu's tab bar and item widgets, which the
-- panel does not have. Walk a search path ("tab.item.item…") through the
-- panel instead: enter each sub-menu and show the page holding the last item.
function Panel:openMenu(path, _, before_show)
    if self.closed then return end
    if self.not_shown and not before_show then UIManager:show(self.show_parent) end
    local parts = {}
    for part in tostring(path or ""):gmatch("[^.]+") do parts[#parts + 1] = tonumber(part) end
    local tab = table.remove(parts, 1)
    if not (tab and self.tab_item_table[tab]) then return end
    self:switchMenuTab(tab)
    local prefix = tostring(tab)
    while #parts > 0 do
        local index = table.remove(parts, 1)
        local item = self.item_table[index]
        if type(item) ~= "table" then return end
        prefix = prefix .. "." .. index
        local expected = self.searched_rows and self.searched_rows[prefix]
        if expected and (expected.id ~= item.id or expected.text ~= searchText(item)) then return end
        if #parts == 0 then
            if item.fern_font_settings and self.parts and self.parts.text then
                self.parts.text:openSetting("font")
                return true
            end
            item.menu_item_id = item.menu_item_id or tostring(item)
            self:updateItems(nil, item.menu_item_id)
            return true
        end
        if item.enabled == false or (item.enabled_func and item.enabled_func() == false)
                or item.tap_input or item.tap_input_func then return end
        local children = item.sub_item_table_func and item.sub_item_table_func() or item.sub_item_table
        if type(children) ~= "table" or #children == 0 then return end
        item.menu_item_id = item.menu_item_id or tostring(item)
        -- The projected path only enters a menu. A changed submenu cannot
        -- fall through to a row action while opening search results.
        local link = setmetatable({
            kobo_search_path = true,
            sub_item_table = children,
            sub_item_table_func = false,
        }, { __index = item })
        local depth = #self.item_table_stack
        self:onMenuSelect(link)
        if #self.item_table_stack == depth or self.closed then return end
    end
end

-- ── Tree builder ────────────────────────────────────────────────────────
local function collect(tab_item_table)
    local by_id, order = {}, {}
    local function walk(list)
        for _, item in ipairs(list) do
            if type(item) == "table" then
                if item.id and not by_id[item.id] then
                    by_id[item.id] = item
                    order[#order + 1] = item
                end
                if item.sub_item_table then walk(item.sub_item_table) end
            end
        end
    end
    for _, tab in ipairs(tab_item_table) do walk(tab) end
    return by_id, order
end

local function documentKind(ui)
    if not ui.document then return end
    return ui.document.koptinterface ~= nil and "kopt" or "cre"
end

-- Register once with the panel, before a reader opens it. The native
-- submenus and their file reads stay lazy.
local function optionalTools(key, file)
    local ok, tools = pcall(function() return package.loaded[key] or dofile(directory .. file) end)
    if ok and type(tools) == "table" and tools.decorate then return tools end
end
local extensions = optionalTools("fern_extensions", "FernExtensions.lua")
local languages = optionalTools("fern_language_tools", "FernLanguageTools.lua")
local toolsFor = { plugin_management = extensions, patch_management = extensions, profiles = extensions,
    language = languages, language_support = languages, font_ui_fallbacks = languages,
    hotkeys = languages, external_keyboard = languages }

local presentation = {
    doc_setting_tweak = { _("Folder defaults"), "folder" },
    advanced_settings = { _("Edit Fern defaults"), "setting" },
    audiobook_bluetooth = { _("Bluetooth settings"), "bt" },
    auto_straighten = { _("Automatically straighten pages"), "rotate" },
    autodim = { _("Automatic dimmer"), "dim" },
    autoshutdown = { _("Power off after"), "power" },
    autosuspend = { _("Sleep after"), "timer" },
    autoturn = { _("Automatic page turns"), "timer" },
    autowarmth = { _("Automatic warmth"), "sunset" },
    b_page_margin = { _("Bottom margin"), "margin" },
    background_cleanup = { _("Background cleanup"), "brush" },
    battery_statistics = { _("Battery statistics"), "battery" },
    block_rendering_mode = { _("Render mode"), "book" },
    book_info = { _("Book info"), "book" },
    book_map = { _("Book map"), "map" },
    book_shortcuts = { _("Book shortcuts"), "bolt" },
    book_status = { _("Book status"), "info" },
    bookmark_browser = { _("Browse annotations"), "highlight" },
    bookmark_browsing_mode = { _("Browse by bookmark"), "mark" },
    calibre = { _("Calibre"), "computer" },
    change_font = { _("Font"), "type" },
    cjk_width_scaling = { _("Chinese, Japanese and Korean character width"), "spacing" },
    cloud_storage = { _("Cloud storage"), "server" },
    cloudstorage = { _("Cloud storage+"), "cloud" },
    collections = { _("Collections & favorites"), "layers" },
    color_rendering = { _("Color rendering"), "palette" },
    contrast = { _("Contrast"), "contrast" },
    dictionary_lookup = { _("Dictionary"), "book" },
    dictionary_settings = { _("Dictionary settings"), "setting" },
    djvu_render_mode = { _("DjVu render mode"), "layers" },
    embedded_css = { _("Embedded style"), "brush" },
    embedded_fonts = { _("Embedded fonts"), "type" },
    exporter = { _("Export highlights"), "upload" },
    file_search = { _("File search"), "search" },
    file_search_results = { _("Last file search results"), "clock" },
    filebrowser_settings = { _("Files & Home folder"), "file" },
    follow_links = { _("Links"), "link" },
    font_base_weight = { _("Font weight"), "type" },
    font_fine_tune = { _("Font size"), "font-size" },
    font_gamma = { _("Contrast"), "contrast" },
    font_hinting = { _("Font hinting"), "type" },
    font_kerning = { _("Font kerning"), "type" },
    forced_ocr = { _("Force text recognition (OCR)"), "type" },
    fulltext_search_settings = { _("Find in book settings"), "search" },
    go_to = { _("Go to page"), "goto" },
    go_to_next_location = { _("Next location"), "skip" },
    go_to_previous_location = { _("Previous location"), "back" },
    h_page_margins = { _("Left and right margins"), "margin" },
    hide_nonlinear_flows = { _("Hide non-linear sections"), "eye" },
    highlight_options = { _("Highlight settings"), "highlight" },
    history = { _("Recently opened"), "clock" },
    httpremote = { _("HTTP inspector"), "server" },
    hw_dithering = { _("Hardware dithering"), "grid" },
    justification = { _("Text alignment"), "align" },
    keep_alive = { _("Keep device awake"), "cup" },
    language = { _("Language"), "language" },
    language_support = { _("Language support"), "globe" },
    library_grid_layout = { _("Rows & columns"), "columns" },
    library_home_background = { _("Home background"), "image" },
    library_list_settings = { _("List settings"), "list" },
    library_reading_progress = { _("Reading progress"), "progress" },
    library_shelf_style = { _("Shelf style"), "brush" },
    library_show_shelves = { _("Show shelves"), "shelf" },
    line_spacing = { _("Line spacing"), "spacing" },
    long_press = { _("Long-press on text"), "type" },
    max_columns = { _("Document columns"), "columns" },
    more_tools = { _("Other registered tools"), "tools" },
    move_to_archive = { _("Move to archive"), "archive" },
    network = { _("Network tools"), "tools" },
    network_wifi = { _("Wi-Fi"), "wifi" },
    news_downloader = { _("News downloader"), "news" },
    nightmode_document = { _("Invert document"), "moon" },
    nightmode_images = { _("Invert images"), "moon" },
    opds = { _("OPDS catalog"), "library" },
    physical_buttons_setup = { _("Physical buttons"), "page-button" },
    font_ui_fallbacks = { _("Fallback fonts"), "type" },
    open_previous_document = { _("Continue reading"), "reopen" },
    page_browser = { _("Page browser"), "thumbs" },
    page_gap_height = { _("Page gap"), "spacing" },
    page_margin = { _("Page margin"), "margin" },
    page_opt = { _("Remove watermarks"), "x" },
    page_scroll = { _("View mode"), "pages" },
    page_turns = { _("Page turns"), "pages" },
    patch_management = { _("Manage patches"), "patch" },
    plugin_management = { _("Manage plugins"), "puzzle" },
    plugins_disable_external = { _("Disable external plugins and user patches"), "x" },
    poweroff = { _("Power off Kobo"), "power" },
    profiles = { _("Profiles"), "actions" },
    progress_sync = { _("Progress sync"), "sync" },
    qrclipboard = { _("QR code from clipboard"), "qr" },
    quality = { _("Image quality"), "image" },
    read_timer = { _("Reading timer"), "timer" },
    reboot = { _("Restart Kobo"), "refresh" },
    render_dpi = { _("Zoom (dpi)"), "zoom" },
    report_bug = { _("Report a bug"), "bug" },
    restart_koreader = { _("Restart Fern"), "refresh" },
    rotation_mode = { _("Rotation for this book"), "rotate" },
    saturation = { _("Saturation"), "droplet" },
    screen = { _("Display settings provided by extensions"), "setting" },
    screen_dpi = { _("Screen density (dpi)"), "dots" },
    screen_eink_opt = { _("Screen refresh"), "redraw" },
    screen_notification = { _("Notifications"), "bell" },
    screen_rotation = { _("Device rotation"), "rotate" },
    screensaver = { _("Sleep screen"), "sleep" },
    scrolling = { _("Scrolling"), "scroll" },
    search_menu = { _("Menu search"), "search" },
    set_render_style = { _("Render style"), "type" },
    skim_to = { _("Skim book"), "slider" },
    sleep = { _("Sleep now"), "sleep" },
    smooth_scaling = { _("Image scaling"), "image" },
    ssh = { _("SSH"), "terminal" },
    statistics = { _("Reading statistics"), "stats" },
    status_bar = { _("Reading footer"), "footer" },
    status_line = { _("Alternate reading display"), "topbar" },
    storage = { _("Storage"), "hard-drive" },
    storyteller_sync = { _("Storyteller"), "book-check" },
    style_tweaks = { _("Style tweaks"), "brush" },
    sync_t_b_page_margins = { _("Link top and bottom margins"), "link" },
    synchronize_time = { _("Synchronize clock"), "sync" },
    t_page_margin = { _("Top margin"), "margin" },
    table_of_contents = { _("Chapters"), "list" },
    text_editor = { _("Text editor"), "edit" },
    text_wrap = { _("Reflow"), "align" },
    time = { _("Time and date"), "time" },
    translate_current_page = { _("Translate current page"), "language" },
    translation_settings = { _("Translation"), "speech" },
    trim_page = { _("Cropping"), "crop" },
    typography = { _("Typography"), "align" },
    units = { _("Units"), "ruler" },
    view_mode = { _("View mode"), "pages" },
    visible_pages = { _("Two columns"), "columns" },
    vocabbuilder = { _("Vocabulary builder"), "list-checks" },
    wallabag = { _("Wallabag"), "file" },
    white_threshold = { _("White threshold"), "sun" },
    wikipedia_lookup = { _("Wikipedia"), "globe" },
    wikipedia_settings = { _("Wikipedia settings"), "setting" },
    word_expansion = { _("Word expansion"), "spacing" },
    word_spacing = { _("Word gap"), "spacing" },
    writing_direction = { _("Writing direction"), "align" },
    zoom_direction = { _("Zoom direction"), "zigzag" },
    zoom_factor = { _("Zoom factor"), "zoom" },
    zoom_mode_genus = { _("Zoom to"), "zoom" },
    zoom_mode_type = { _("Fit"), "focus" },
    zoom_overlap_h = { _("Horizontal overlap"), "spacing" },
    zoom_overlap_v = { _("Vertical overlap"), "spacing" },
    zoom_range_number = { _("Zoom range"), "zoom" },
}

local function project(item, fields)
    return setmetatable(fields, { __index = item })
end

local function filterPreferences(rows)
    local out = {}
    for _i, child in ipairs(rows) do
        if child.text == _("History settings") and child.sub_item_table then
            local history = {}
            for _i, action in ipairs(child.sub_item_table) do
                if action.text ~= _("Clear history of deleted files") then history[#history + 1] = action end
            end
            child = project(child, { sub_item_table = history })
        end
        if child.text ~= _("List settings") then out[#out + 1] = child end
    end
    return out
end

-- Keep the native order editor (including Fern's hidden page-count guard)
-- next to the switches it orders. Do not change the saved footer or presets.
local function footerRows(rows)
    local toggles, configure, arrange
    for _i, row in ipairs(rows) do
        if row.text == _("Status bar items") then toggles = row end
        if row.text == _("Configure items") then configure = row end
    end
    if not (toggles and toggles.sub_item_table and configure and configure.sub_item_table) then return end
    local appearance = {}
    for _i, row in ipairs(configure.sub_item_table) do
        if row.text == _("Arrange items in status bar") then arrange = row
        else appearance[#appearance + 1] = row end
    end
    if not arrange then return end
    local choices = { project(arrange, { text = _("Change order"), kobo_icon = "sort" }) }
    for _i, row in ipairs(toggles.sub_item_table) do
        local read = row.text_func
        if read then
            -- Keep the live symbol supplied by ReaderFooter for this indicator.
            row = project(row, { text_func = function()
                local text = read()
                local symbol = text:match("^%S+ memory usage (%(.*%))$")
                return symbol and _("Fern memory usage") .. " " .. symbol or text
            end })
        end
        choices[#choices + 1] = row
    end
    for i, row in ipairs(rows) do
        if row == toggles then rows[i] = project(row, { text = _("Reading footer items"), sub_item_table = choices })
        elseif row == configure then
            rows[i] = project(row, { text = _("Reading footer appearance"), sub_item_table = appearance })
        end
    end
end

-- Only look for an image when opening Wallpaper options or searching.
-- Use the same non-recursive scan and file cap as the native random picker.
local function hasCustomImage()
    local mode = G_reader_settings:readSetting("screensaver_type")
    if mode == "document_cover" then
        local path = G_reader_settings:readSetting("screensaver_document_cover")
        return type(path) == "string" and path ~= "" and require("libs/libkoreader-lfs").attributes(path, "mode") == "file"
    elseif mode == "random_image" then
        local dir = G_reader_settings:readSetting("screensaver_dir")
        if type(dir) ~= "string" or dir == "" then return false end
        local registry = require("document/documentregistry")
        local found = false
        require("util").findFiles(dir, function(path, name)
            if not found and name:sub(1, 2) ~= "._" then found = registry:isImageFile(path) end
        end, false, G_reader_settings:readSetting("screensaver_max_files") or 256)
        return found
    end
end

-- Move the existing fill choices only. Stretch, rotation and every cover
-- control still use their own callbacks. Re-evaluate after changing Wallpaper.
local function wallpaperRows(rows, crop, book)
    for i, row in ipairs(rows) do
        if row.text == _("Wallpaper") and row.sub_item_table then
            local choices, options, border = {}, {}, nil
            for _i, child in ipairs(row.sub_item_table) do
                if child.text == _("Border fill, rotation, and fit") then border = child
                elseif child.radio then choices[#choices + 1] = child
                else options[#options + 1] = child end
            end
            local fields = border and border.sub_item_table
            if fields and #choices > 0 and fields[1] and fields[1].text == _("Black fill")
                    and fields[2] and fields[2].text == _("White fill")
                    and fields[3] and fields[3].text == _("No fill") then
                rows[i] = project(row, { kobo_icon = "image", sub_item_table = choices })
                local function build()
                    local result = { kobo_wallpaper_options = true }
                    local tail = {}
                    for _i, option in ipairs(options) do
                        if option.text == _("Ignore book cover") then
                            result[#result + 1] = project(option, { text = _("Skip the book cover"), kobo_icon = "image", checked_func = false })
                        elseif option.text == _("Postpone screen update after wake-up") then
                            tail[#tail + 1] = project(option, { text = _("Wake message"), kobo_icon = "note" })
                        else
                            tail[#tail + 1] = option
                        end
                    end
                    for j = 4, #fields do
                        local field = fields[j]
                        local function enabled()
                            return (not border.enabled_func or border.enabled_func()) and field.enabled ~= false
                                and (not field.enabled_func or field.enabled_func())
                        end
                        if j == 4 and field.text_func then
                            result[#result + 1] = project(field, {
                                text = _("Cover stretch limit"), text_func = false, kobo_icon = "ruler",
                                enabled_func = enabled, checked_func = false, keep_menu_open = true,
                                mandatory_func = function()
                                    if G_reader_settings:readSetting("screensaver_stretch_images") == false then return _("Off") end
                                    local limit = G_reader_settings:readSetting("screensaver_stretch_limit_percentage")
                                    return limit and tostring(limit) .. "%" or _("Full stretch")
                                end,
                            })
                        else
                            result[#result + 1] = project(field, { enabled_func = enabled, kobo_icon = "image" })
                        end
                    end
                    local full = G_reader_settings:readSetting("screensaver_stretch_images") ~= false
                        and not G_reader_settings:readSetting("screensaver_stretch_limit_percentage")
                    if not full and hasCustomImage() then
                        result[#result + 1] = project(border, {
                            text = _("Custom image fill"), kobo_icon = "layers",
                            sub_item_table = { fields[1], fields[2], fields[3] },
                            mandatory_func = function()
                                for j = 1, 3 do
                                    if fields[j].checked_func and fields[j].checked_func() then return fields[j].text end
                                end
                            end,
                        })
                    end
                    for _, option in ipairs(tail) do result[#result + 1] = option end
                    return result
                end
                table.insert(rows, i + 1, M.groupRow(_("Wallpaper options"), "setting", build))
            end
            if crop and M.sleepCropRows then
                for offset, control in ipairs(M.sleepCropRows(crop, book)) do table.insert(rows, i + offset - 1, control) end
            end
            break
        end
    end
end

-- Build the rail tabs for a host from the live menu tree.
-- extras.tabs(native, group, kind, items) returns the rail tabs: native(id) binds
-- one live item (or a ReaderConfig option), group(label, destination) one plan
-- destination, items(destination) the rows of a destination.
function M.build(host, ui, tab_item_table, extras)
    local plan = Plan[host]
    local by_id, all = collect(tab_item_table)
    local placed, used = {}, {}
    for _, ids in pairs(plan.groups) do
        for _, entry in ipairs(ids) do placed[type(entry) == "table" and entry.id or entry] = true end
    end
    for _, id in ipairs(plan.excluded) do placed[id] = placed[id] or false end
    local kind = documentKind(ui)
    local panel_ref = extras.panel_ref

    -- The nearest registered container of each live item.
    local parent = {}
    local function walk(list, owner)
        for _, item in ipairs(list) do
            if type(item) == "table" then
                if owner and parent[item] == nil then parent[item] = owner end
                if item.sub_item_table then walk(item.sub_item_table, item.id and item or owner) end
            end
        end
    end
    for _, tab in ipairs(tab_item_table) do walk(tab, nil) end

    -- MenuSorter marks items outside the menu order as NEW; a placed one has a home.
    local orphan = require("ui/menusorter").orphaned_prefix

    -- Native values, holds and enable predicates belong to the original row.
    -- Change only its presentation in the panel.
    -- A few registrations open their own page through a callback.
    local pages = { history = true, collections = true, statistics = true, read_timer = true,
        calibre = true, cloudstorage = true, opds = true, storage = true, plugin_management = true, patch_management = true }
    local direct = { open_previous_document = true, cloud_storage = true, search_menu = true, table_of_contents = true, go_to = true,
        change_font = true, zoom_mode_genus = true, trim_page = true }
    local function nativeRow(id, label, glyph, probe)
        local style = presentation[id]
        if style then
            glyph = glyph or style[2]
            if id == "open_previous_document" or not (by_id[id] and by_id[id].text_func) then label = label or style[1] end
        end
        local item = by_id[id]
        if item then
            used[id] = true
            if id == "open_previous_document" and item.text_func then
                local previous = item.text_func
                item = project(item, { mandatory_func = function()
                    local name = previous()
                    if name ~= _("Open previous document") then return name end
                end })
            elseif id == "change_font" then
                label = _("Font")
                item = project(item, { mandatory_func = function() return ui.font and ui.font.font_face or "" end })
            elseif id == "search_menu" then
                item = setmetatable({
                    keep_menu_open = true,
                    callback = function(menu) return menu:onShowMenuSearch() end,
                }, { __index = item })
            elseif id == "library_grid_layout" and item.kobo_panel_sub_item_table_func then
                local build = item.kobo_panel_sub_item_table_func
                item = setmetatable({
                    sub_item_table_func = function() return build(M) end,
                    sub_item_table = false,
                }, { __index = item })
            end
            if id == "network_wifi" and Device:isKobo() then
                local chrome = package.loaded.kobo_reader_chrome
                local popups = chrome and chrome.StatusPopups
                if popups and popups.toggleWifiFromPanel then
                    return setmetatable({
                        callback = popups.toggleWifiFromPanel,
                        mandatory_func = popups.wifiRowValue,
                        check_callback_updates_menu = true,
                        keep_menu_open = true,
                    }, { __index = item })
                end
            end
            -- More › About Fern opens the protected page (the
            -- stock menus keep 2-fern-name.lua's dialog).
            if id == "about" and M.about then
                local about = M.about.row()
                about.kobo_plain_action = true
                return project(item, about)
            end
            if id == "frontlight" then
                return setmetatable({ callback = function(menu)
                    local chrome = package.loaded.kobo_reader_chrome
                    if chrome and chrome.StatusPopups and chrome.StatusPopups.open then
                        menu:closeMenu()
                        chrome.StatusPopups.open("screen", ui)
                    elseif item.callback then
                        item.callback(menu)
                    end
                end }, { __index = item })
            end
            local text = rawget(item, "text")
            if item.new and orphan and type(text) == "string" and text:sub(1, #orphan) == orphan then
                item = setmetatable({ text = text:sub(#orphan + 1) }, { __index = item })
            end
            local tools = toolsFor[id]
            if probe and tools then
                if id == "hotkeys" and not (Device:hasKeyboard() or Device:hasScreenKB()) then return end
                if item.sub_item_table and not item.sub_item_table_func and #item.sub_item_table == 0 then return end
                return item
            end
            if item.sub_item_table and not item.sub_item_table_func then
                local kept = {}
                for k, v in pairs(item.sub_item_table) do
                    if type(k) ~= "number" then kept[k] = v end
                end
                for _i, child in ipairs(item.sub_item_table) do
                    if not (child.id and placed[child.id] ~= nil and child.id ~= id)
                            and not (id == "menu_activate" and child.text == _("Auto-show bottom menu")) then
                        kept[#kept + 1] = child
                    end
                end
                if #kept == 0 then return end
                local changed = #kept ~= #item.sub_item_table
                if id == "dictionary_settings" then
                    -- Manage dictionaries has no ID. Only this callback has
                    -- both a live count and an availability check.
                    for i, child in ipairs(kept) do
                        if child.text_func and child.enabled_func and child.keep_menu_open and child.callback then
                            kept[i] = project(child, { kobo_chevron = true })
                            changed = true
                        end
                    end
                elseif id == "screensaver" then
                    wallpaperRows(kept, package.loaded.fern_sleep_crop, host == "reader" and ui.doc_settings)
                    changed = true
                elseif id == "status_bar" then
                    footerRows(kept)
                    changed = true
                elseif id == "filebrowser_settings" then
                    kept, changed = filterPreferences(kept), true
                end
                if changed then
                    local proxy = setmetatable({ sub_item_table = kept }, { __index = item })
                    item = proxy
                end
            end
            if tools then
                item = tools.decorate(id, item, ui)
                if not item then return end
            end
            if label or glyph then
                item = setmetatable({ text = label or nil, text_func = not label and item.text_func or false,
                    kobo_icon = glyph, kobo_plain_action = direct[id], kobo_chevron = pages[id] }, { __index = item })
            end
            -- A proxy is new on each rebuild: give it an id that is not.
            if item ~= by_id[id] then rawset(item, "menu_item_id", "kobo_native:" .. tostring(id)) end
            return item
        end
        if id == "cloud_storage" and host == "reader" and ui.menu and ui.menu.onShowCloudStorage then
            return { text = label, kobo_icon = glyph, kobo_plain_action = true,
                menu_item_id = "kobo_native:cloud_storage",
                callback = function() return ui.menu:onShowCloudStorage() end }
        end
        -- Home has no Storyteller Sync instance (the plugin loads with a book):
        -- FernStorytellerAccount.lua builds the page from the plugin's own rows
        -- that work without a book, or gives no row.
        if id == "storyteller_sync" and host == "home" then
            return M.storyteller and M.storyteller.homeRow(ui, label, glyph) or nil
        end
        if id == "choose_network" then
            local chrome = package.loaded.kobo_reader_chrome
            local popups = chrome and chrome.StatusPopups
            if popups and popups.chooseNetworkFromPanel then
                return {
                    text = _("Choose network…"),
                    kobo_icon = "wifi",
                    menu_item_id = "kobo_native:choose_network",
                    keep_menu_open = true,
                    callback = popups.chooseNetworkFromPanel,
                }
            end
        end
        -- A ReaderConfig option of the open document.
        if kind and panel_ref then
            local option = M.optionItem(panel_ref, ui, id, label, glyph)
            if option and direct[id] then option.kobo_plain_action = true end
            return option
        end
    end

    -- Rows of a destination: its native items for this format, then its
    -- nonempty child destinations.
    local order = {
        ["Settings › Connections"] = { "Wi-Fi", "audiobook_bluetooth", "Device & USB", "network", "ssh" },
        ["Settings › Controls"] = { "Gesture bindings", "physical_buttons_setup", "Navigation" },
        ["Settings › Sleep & power"] = { "sleep", "autosuspend", "autoshutdown", "keep_alive", "Sleep cover & waking" },
        ["Settings › System & language"] = { "language", "language_support", "Keyboard & lists" },
        ["Settings › Reading"] = { "status_bar", "status_line", "highlight_options", "Chapter & bookmark settings" },
        ["More › Support & diagnostics"] = { "report_bug", "Developer tools" },
    }
    -- MenuSorter can wrap the button controls in a second Physical buttons
    -- page. Present the controls at their parent's position in Controls.
    local function expandButtons(rows, at, parent)
        local invert, repeatKey, others = nil, nil, {}
        local function collectButtons(children)
            for _i, child in ipairs(children) do
                if child.text == _("Physical buttons") and child.sub_item_table then
                    collectButtons(child.sub_item_table)
                elseif child.text == _("Invert page-turn buttons") then
                    invert = child
                elseif child.text == _("Disable key repeat") then
                    repeatKey = child
                else
                    others[#others + 1] = child
                end
            end
        end
        collectButtons(parent.sub_item_table)
        if not invert then return end
        -- Preserve the registered item's identity and the control's callbacks.
        local fields = { sub_item_table = false, sub_item_table_func = false, text_func = false, kobo_icon = "page-button" }
        for k, v in pairs(invert) do fields[k] = v end
        rows[at] = project(parent, fields)
        for j, child in ipairs(others) do table.insert(rows, at + j, child) end
        if repeatKey then table.insert(rows, at + 1, project(repeatKey, { kobo_icon = "repeat" })) end
    end

    -- Font discovery is expensive. Ask stock only when opening the picker
    -- or the explanation, never on the way into the panel.
    local function expandFonts(rows, at, parent)
        local build = parent.sub_item_table_func
        local function split()
            local all = build()
            if not (all and all[1] and all[1].text == _("About additional UI fallback fonts")) then return all end
            local choices = { kobo_title = _("Choose fallback fonts") }
            for i = 2, #all do choices[i - 1] = all[i] end
            return choices, all[1]
        end
        rows[at] = project(parent, {
            text = _("Choose fallback fonts"), kobo_plain_action = true, sub_item_table_func = split,
        })
        table.insert(rows, at + 1, {
            text = _("About fallback fonts"), kobo_icon = "info", keep_menu_open = true,
            callback = function(menu)
                local choices, about = split()
                if about and about.callback then about.callback(menu) end
            end,
        })
    end
    local function groupItems(name, probe)
        local rows = {}
        for _, entry in ipairs(plan.groups[name] or {}) do
            local id, fmt = entry, nil
            if type(entry) == "table" then id, fmt = entry.id, entry.format end
            if not fmt or fmt == kind then
                local row = nativeRow(id, nil, nil, probe)
                if row then rows[#rows + 1] = row end
            end
        end
        local prefix = name .. " › "
        for i, child in ipairs(plan.order) do
            if child:sub(1, #prefix) == prefix and not child:sub(#prefix + 1):find(" › ", 1, true)
                and #groupItems(child, true) > 0 then
                local leaf = child:sub(#prefix + 1)
                local row = M.groupRow(_(leaf), group_glyphs[leaf], function() return groupItems(child) end)
                row.kobo_destination = child
                rows[#rows + 1] = row
            end
        end
        -- Interleave pages with actions. Unknown extensions retain native order.
        local at = 1
        for _, key in ipairs(order[name] or {}) do
            for i = at, #rows do
                local row = rows[i]
                if row.id == key or row.menu_item_id == "kobo_option:" .. key or row.kobo_destination == prefix .. key then
                    table.insert(rows, at, table.remove(rows, i))
                    at = at + 1
                    break
                end
            end
        end
        if name == "Settings › Controls" or name == "Settings › System & language" then
            for i, row in ipairs(rows) do
                if row.id == "physical_buttons_setup" and row.sub_item_table then
                    expandButtons(rows, i, row)
                    break
                elseif row.id == "font_ui_fallbacks" and row.sub_item_table_func then
                    expandFonts(rows, i, row)
                    break
                end
            end
        end
        return rows
    end

    local function group(label, name, glyph)
        -- A group only needs to know whether its entry exists. Decorate
        -- its rows when opening it or walking into it in Menu search.
        local rows = groupItems(name, true)
        if #rows == 0 then return end
        -- Keep Settings pages stable for links from the status bar.
        if #rows == 1 and not name:match("^Settings › ") then
            if toolsFor[rows[1].id] then
                local original = rows[1]
                rows[1] = project(original, { sub_item_table = false, sub_item_table_func = function()
                    local row = nativeRow(original.id)
                    return row.sub_item_table_func and row.sub_item_table_func() or row.sub_item_table
                end })
            end
            return setmetatable({ text = label, text_func = false, kobo_icon = glyph,
                menu_item_id = "kobo_group:" .. name, kobo_destination = name, kobo_group_alias = rows[1] },
                { __index = rows[1] })
        end
        local row = M.groupRow(label, glyph, function() return groupItems(name) end)
        row.kobo_destination = name
        return row
    end
    extras.native = nativeRow
    extras.group = group
    extras.items = groupItems

    -- Registered items the plan does not place (new plugins) stay reachable
    -- under More → Plugins (FULL-PLAN), unless a placed or listed container
    -- already holds them. Decided on the first build.
    local others
    local function findOthers()
        others = {}
        for _, item in ipairs(all) do
            local id = item.id
            if id and placed[id] == nil and not used[id] and id ~= "exit" and (item.text or item.text_func) then
                local reachable = false
                local owner = parent[item]
                while owner do
                    if placed[owner.id] ~= false then reachable = true break end
                    owner = parent[owner]
                end
                if not reachable then others[#others + 1] = item end
            end
        end
    end

    -- The rail tabs. Each first screen can be built again (refresh_func) when
    -- a reader setting shows or hides one of its rows.
    local buildTabs
    function buildTabs()
        local tabs = extras.tabs(nativeRow, group, kind, groupItems)
        if not others then findOthers() end
        if #others > 0 then
            -- Gallery order: Plugins comes before Support & diagnostics.
            local more = tabs[#tabs]
            local at = #more + 1
            for i, row in ipairs(more) do
                if row.text == _("Support & diagnostics") or row.menu_item_id == "kobo_about" then
                    at = i
                    break
                end
            end
            table.insert(more, at, M.groupRow(_("Plugins"), "system", function()
                local list = {}
                for i, item in ipairs(others) do list[i] = item end
                return list
            end))
        end
        for i, tab in ipairs(tabs) do
            local key = tab.kobo_key or i
            tab.refresh_func = function()
                for j, fresh in ipairs(buildTabs()) do
                    if (fresh.kobo_key or j) == key then return fresh end
                end
            end
        end
        return tabs
    end
    local tabs = buildTabs()
    -- Without a restart action the stock tree registers Exit as exit_menu.
    local exit_item = by_id.exit
    if not exit_item and by_id.exit_menu and by_id.exit_menu.callback then exit_item = by_id.exit_menu end
    return tabs, exit_item
end

function M.groupRow(label, glyph, build)
    local function rows()
        local list = build()
        list.kobo_title = label
        -- Built again after a setting changes (Panel:configChanged).
        list.refresh_func = rows
        return list
    end
    return {
        text = label,
        kobo_icon = glyph,
        -- Stable across rebuilds, so Back returns to the page holding the row.
        menu_item_id = "kobo_group:" .. label,
        sub_item_table_func = rows,
    }
end

-- A paragraph of muted text between rows (gallery `.note`): 12 px above and below.
local Note = InputContainer:extend{}

function Note:init()
    self.enabled = false
    self.text = TextBoxWidget:new{ text = self.note, face = face(u(15)), fgcolor = palette.muted,
        bgcolor = palette.paper, width = self.width }
    self.height = self.text:getSize().h + 2 * u(12)
    self.dimen = rect(0, 0, self.width, self.height)
end

function Note:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    self.text:paintTo(bb, x, y + u(12))
end

function Note:free()
    self.text:free()
end

function M.noteRow(text)
    return { kobo_widget = function(_, width) return Note:new{ note = text, width = width } end }
end

-- Rows may be nil (an absent native item); keep the others in order.
function M.tab(key, caption, glyph, title, rows)
    local tab = { kobo_key = key, kobo_caption = caption, kobo_icon = glyph, kobo_title = title, icon = glyph }
    for i = 1, table.maxn(rows) do
        if rows[i] then tab[#tab + 1] = rows[i] end
    end
    return tab
end

M.u = u
-- Drawing helpers for rows that draw themselves (kobo-theme-menu.lua).
M.Row = Row
M.kit = {
    u = u, ut = ut, rect = rect, face = face, icon = icon, color = color, token = token, fill = fill,
    fillRound = fillRound, outline = outline, rowGestures = rowGestures,
    TextWidget = TextWidget, MEDIUM = MEDIUM,
    palette = function() return palette end,
    rgb = function() return rgb end,
}
M.semanticIcon = semanticIcon
M.findOption = findOption

-- The pill and More both open the same About Fern page.
local about_ok, About = pcall(function() return dofile(directory .. "KoboAbout.lua")(M) end)
if about_ok and type(About) == "table" then
    M.about = About
else
    require("logger").warn("Kobo menu panel: About Fern unavailable:", About)
end
-- Storyteller on Home (FernStorytellerAccount.lua): the Storyteller row of
-- Accounts. Without it Home has no such row.
local account_ok, Account = pcall(dofile, directory .. "FernStorytellerAccount.lua")
if account_ok and type(Account) == "table" then
    -- Only this panel's private copy of the Home adapter. Observe the same
    -- short-lived sign-in across tab rebuilds and rotation without owning it.
    local accounts = setmetatable({}, { __mode = "kv" })
    local standIn = Account.standIn
    function Account.standIn(class, ui)
        local account = standIn(class, ui)
        accounts[account] = ui
        return account
    end
    function Account.waiting(ui)
        for account, owner in pairs(accounts) do
            if owner == ui and account.device_auth_polling then return true end
        end
        return false
    end
    M.storyteller = Account
else
    require("logger").warn("Panel: Storyteller on Home unavailable:", Account)
end
return M
