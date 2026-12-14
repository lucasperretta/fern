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
local has_hardcover, hardcoverCover = pcall(dofile, directory .. "FernHardcoverCover.lua")
local Press = dofile(directory .. "KoboPressFeedback.lua")
Press.zone = "panel"
-- Color tokens come from the shared theme (Settings › Theme & colors).
local Theme = package.loaded.kobo_theme or dofile(directory .. "KoboThemeLoad.lua")
local insetTint
local Plan = dofile(directory .. "kobo-menu-plan.lua")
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
            -- "Keep palette hues" in night mode: see KoboTheme.rotate.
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
        sample = color(0x34, 0x3C, 0x2E),
        sample_line = color(0xB9, 0xBA, 0xB3),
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

-- The settings destinations' glyphs, as the gallery's groupIcons gives them
-- and the Home Settings tab draws them. A destination reached as a child row
-- (the book panel's Settings tab) uses the same glyph, not a keyword match.
local group_glyphs = {
    ["Library"] = "library",
    ["Screen"] = "sun",
    ["Connections"] = "wifi",
    ["Controls"] = "phone",
    ["Sleep & power"] = "sleep",
    ["Audio"] = "headphones",
    ["Documents"] = "book",
    ["Language, time & units"] = "clock",
    ["Reading"] = "book",
    ["Advanced"] = "setting",
    ["File browser settings"] = "folder",
    ["Automatic lighting"] = "sun",
    ["Fine display settings"] = "setting",
    ["Wi-Fi behavior"] = "wifi",
    ["Sleep cover & wake"] = "sleep",
    ["Chapters and bookmarks"] = "pages",
    ["Device & USB"] = "system",
    ["Optional features"] = "tools",
    ["Developer tools"] = "tools",
    ["Lookup & search"] = "search",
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
    local stepper, value_name = stepperFor(option)
    local function title() return option_labels[option.name] or optionTitle(option, configurable) end
    local item = {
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
                hold_callback = function()
                    shim:onMakeDefault(option.name, label or title(), stored, shown, i)
                end,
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
-- Measurements follow the approved gallery (panel.html) in design px.
local Row = InputContainer:extend{}

-- Press tint inside a rounded, bordered frame (stepper boxes, the card), or as
-- the gallery's rounded button chip (border 0).
function insetTint(bb, x, y, w, h, radius, border)
    border = border == nil and math.max(1, u(1)) or border
    Press.paintFrame(bb, { width = w - 2 * border, height = h - 2 * border, radius = math.max(0, radius - border),
        bordersize = 0, margin = 0, background = true }, x + border, y + border)
end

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

-- − value + with bordered buttons. The hit zones split the control at the
-- value and are each at least 44 design px wide.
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
    local split = math.min(right + box_w + gap + math.floor(value_w / 2), self.width - u(44))
    local left = math.min(right - u(8), split - u(44))
    self.plus_hit = { x = split, w = self.width - split }
    self.minus_hit = { x = left, w = split - left }
    return right
end

local function rowGlyph(item, text, panel)
    if item.kobo_card or item.kobo_sample then return nil end
    local tab = panel and panel.tab_item_table and panel.tab_item_table[panel.cur_tab]
    local settings = tab and tab.kobo_key == "settings"
    local glyph = item.kobo_icon
    if glyph then return glyph end
    if settings then return semanticIcon(text or getMenuText(item)) or "setting" end
    if glyph == nil and not item.radio then return semanticIcon(text or getMenuText(item)) end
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
    -- One rule for hold hints (TX1): no row tells the reader to hold. Stock's
    -- "(long-press for help)" suffix goes; the row's help still opens on a
    -- hold, as on every panel row.
    local text = getMenuText(item):gsub("%s*%(" .. _("long-press for help"):gsub("%p", "%%%0") .. "%)%s*$", "")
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
    local checkable = item.checked_func ~= nil or item.checked ~= nil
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
    else
        -- Every other row navigates or acts: it ends in a chevron (gallery row()).
        right = right - u(14)
        self:place(icon("arrow", u(14), self.enabled and "soft" or "off"), right)
        right = right - u(3)
    end
    if item._fern_sync_attach then item._fern_sync_attach(self.panel) end
    local detail = item.mandatory_func and item.mandatory_func() or item.mandatory
    if detail and detail ~= "" then
        local widget = TextWidget:new{ text = tostring(detail), face = face(u(14)),
            fgcolor = self.enabled and p.muted or p.disabled, max_width = math.floor(self.width * 0.36) }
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
        fillRound(bb, x + box.x, y + box.y, box.w, box.h, p.step, u(4))
        outline(bb, x + box.x, y + box.y, box.w, box.h, math.max(1, u(1)),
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
    for _, box in ipairs{ self.minus_box, self.plus_box } do
        if Press.isDown(self.panel, box) then insetTint(bb, x + box.x, y + box.y, box.w, box.h, u(4)) end
    end
    if Press.isDown(self.panel, self) then Press.paint(bb, x, y, self.width, self.height) end
end

-- Press feedback target: a stepper button highlights only its box.
function Row:pressTarget(pos)
    if not self.item.kobo_stepper then return self, self.dimen:copy() end
    local rel = pos.x - self.dimen.x
    for _, pair in ipairs{ { self.minus_hit, self.minus_box }, { self.plus_hit, self.plus_box } } do
        local hit, box = pair[1], pair[2]
        if hit and rel >= hit.x and rel < hit.x + hit.w then
            return box, rect(self.dimen.x + box.x, self.dimen.y + box.y, box.w, box.h)
        end
    end
    if self.item.callback then return self, self.dimen:copy() end
end

function Row:free()
    for _, part in ipairs(self.parts or {}) do part.widget:free() end
end

function Row:onTapSelect(_, ges)
    if not self._painted then return true end
    if not self.enabled then return true end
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
        if help then UIManager:show(InfoMessage:new{ text = help }) end
        return true
    end
    self.panel:onMenuHold(item, self.text_truncated)
    return true
end

-- Book card (Continue reading on Home, original narration in a book).
local Card = Row:extend{}

function Card:init()
    rowGestures(self)
    self.enabled = true
    self.last = true
    local card = self.item.kobo_card
    self:buildParts(card.detail, card.glyph)
end

function Card:buildParts(detail, glyph_name)
    local p = palette
    self.parts = {}
    local card = self.item.kobo_card
    self.shown_detail, self.shown_glyph, self.shown_action = detail, glyph_name, card.action
    -- The gallery card: 10 px above, 3 px below, 11 px side padding, cover 0.65 wide.
    self.inset_top, self.inset_bottom = u(10), u(3)
    local box_h = self.height - self.inset_top - self.inset_bottom
    local pad = u(11)
    local cover_h = box_h - 2 * u(9)
    local cover_w = math.floor(cover_h * 0.65)
    local x = pad
    if card.cover then
        local hardcover = has_hardcover and hardcoverCover(card.cover, cover_w, cover_h)
        local image = hardcover or ImageWidget:new{ image = card.cover, image_disposable = false,
            width = cover_w, height = cover_h, scale_factor = 0 }
        self.parts[#self.parts + 1] = { widget = image, x = x, y = self.inset_top + math.floor((box_h - cover_h) / 2),
            framed = not hardcover, w = cover_w, h = cover_h }
    end
    x = x + cover_w + u(18)
    local glyph_size = u(glyph_name and 24 or 22)
    local text_w = self.width - x - pad - glyph_size - u(8)
    local lines = {
        TextWidget:new{ text = card.label, face = face(u(12)), bold = true, fgcolor = p.green, max_width = text_w },
        TextWidget:new{ text = card.title or "", face = face(u(23), true), fgcolor = p.ink, max_width = text_w },
        TextWidget:new{ text = detail or "", face = face(u(13)), fgcolor = p.muted, max_width = text_w },
    }
    -- Line centers measured on the gallery card, from the card's middle: the
    -- label 24.3 px above, the title 1.5 px and the detail 27.8 px below.
    local middle = self.inset_top + box_h / 2
    for i, offset in ipairs{ -24.3, 1.5, 27.8 } do
        local line = lines[i]
        local center = middle + (offset < 0 and -ut(-offset) or ut(offset))
        self.parts[#self.parts + 1] = { widget = line, x = x, y = math.floor(center - line:getSize().h / 2 + 0.5) }
    end
    -- The gallery's pine chevron / play mark: the theme's icon accent.
    local glyph = icon(glyph_name or "arrow", glyph_size, "green")
    self.parts[#self.parts + 1] = { widget = glyph, x = self.width - pad - glyph_size,
        y = self.inset_top + math.floor((box_h - glyph_size) / 2) }
end

function Card:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local p = palette
    local top, h = y + self.inset_top, self.height - self.inset_top - self.inset_bottom
    fillRound(bb, x, top, self.width, h, p.card, u(6))
    outline(bb, x, top, self.width, h, math.max(1, u(1)), p.card_line, u(6))
    for _, part in ipairs(self.parts) do
        part.widget:paintTo(bb, x + part.x, y + part.y)
        if part.framed then
            outline(bb, x + part.x, y + part.y, part.w, part.h, 1, p.ink)
        end
    end
    self._painted = true
    self.painted_action = self.shown_action
    if Press.isDown(self.panel, self) then insetTint(bb, x, top, self.width, h, u(6)) end
end

function Card:onTapSelect(_, ges)
    -- A load can finish between the Cancel label being painted and the tap.
    if self.painted_action ~= self.item.kobo_card.action then return true end
    return Row.onTapSelect(self, nil, ges)
end

function Card:refreshState()
    local card = self.item.kobo_card
    local detail, glyph = card.detail, card.glyph
    if detail == self.shown_detail and glyph == self.shown_glyph then
        -- The job can change while the label and icon stay the same.
        self.shown_action = card.action
        if self._painted then self.painted_action = self.shown_action end
        return
    end
    self:free()
    self:buildParts(detail, glyph)
    if not self._painted then return end
    UIManager:setDirty(self.panel.show_parent, "ui", self.dimen, card.cover and true or nil)
end

-- A card with a cover asks for a dithered refresh.
function Card:pressTarget()
    return self, rect(self.dimen.x, self.dimen.y + self.inset_top, self.width,
        self.height - self.inset_top - self.inset_bottom), self.item.kobo_card.cover ~= nil
end

-- Text sample at the reading font and size (gallery Text tab, reflowable books).
local Sample = InputContainer:extend{}

local function sampleFace(ui, cap)
    local configurable = ui and ui.document and ui.document.configurable
    local size = configurable and tonumber(configurable.font_size) or 22
    local name = ui and ui.font and ui.font.font_face
    local file, index
    if name then
        local ok, cre = pcall(function() return require("document/credocument"):engineInit() end)
        if ok and cre and cre.getFontFaceFilenameAndFaceIndex then
            local got, f, i = pcall(cre.getFontFaceFilenameAndFaceIndex, name)
            if got and f then file, index = f, i end
        end
    end
    -- CRE renders font_size through scaleBySize, as Font:getFace does; cap it to the row.
    local font_scale = Screen:scaleBySize(100) / 100
    size = math.min(size, cap / font_scale)
    local spacing = configurable and tonumber(configurable.line_spacing) or 100
    return Font:getFace(file or serifFile(), size, index), math.max(0.8, math.min(1.8, spacing / 100))
end

function Sample:init()
    self.enabled = false
    local font, spacing = sampleFace(self.ui, ut(26))
    self.text = TextWidget:new{ text = _("A line of text at your reading size."), face = font,
        fgcolor = palette.sample, max_width = self.width - 2 * u(4) }
    local h = self.text:getSize().h
    self.height = math.max(ut(46), math.floor(h * spacing + 0.5) + 2 * u(10))
    self.dimen = rect(0, 0, self.width, self.height)
end

function Sample:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    self.text:paintTo(bb, x + u(4), y + math.floor((self.height - self.text:getSize().h) / 2))
    fill(bb, x, y + self.height - math.max(1, u(1)), self.width, math.max(1, u(1)), palette.sample_line)
end

function Sample:free()
    self.text:free()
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

local function pressPixels(n) return u(n * 568 / 420) end

function RailButton:paintGlyph(bb, x, y)
    self.glyph:paintTo(bb, x, y)
    self.glyph_x, self.glyph_y = x, y
    self._painted = true
    local pressed = Press.region(self.panel, self)
    if pressed then Press.paintRounded(bb, pressed.x, pressed.y, pressed.w, pressed.h, pressPixels(5)) end
end

function RailButton:pressTarget()
    if not self.glyph_ink then
        local glyph = self.glyph
        local dimen = glyph.dimen
        glyph.dimen = nil
        local ok, ink = pcall(Press.inkBounds, glyph)
        glyph.dimen = dimen
        local size = glyph:getSize()
        self.glyph_ink = ok and ink or { left = 0, right = size.w, top = 0, bottom = size.h }
    end
    return self, Geom:new(Press.iconRegion(self.glyph_ink, self.glyph_x, self.glyph_y,
        self.dimen.y, self.dimen.h, pressPixels))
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
    if self._painted then self.callback() end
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
    self.glyph = icon(self.icon_name, u(self.glyph_size or 18), "ink")
end

-- A pager arrow can take taps outside its 44-unit slot. The press follows
-- the glyph's ink within the slot.
function IconButtonArea:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local sx, sw = x + (self.slot_x or 0), self.slot_w or self.width
    local gs = self.glyph:getSize()
    self:paintGlyph(bb, sx + math.floor((sw - gs.w) / 2), y + math.floor((self.height - gs.h) / 2))
end

function IconButtonArea:free()
    self.glyph:free()
end

-- The Fern pill (approved 2026-12-12): the frond and a serif "Fern" left of ×,
-- on every panel page except About Fern, which it opens. `solo` draws the
-- frond alone, for a title that would not fit beside the full pill. Pressed,
-- it takes the press tint and the solid frond. The target spans the header's
-- height and at least 44 design px.
local FernButton = RailButton:extend{}

function FernButton:init()
    self.pill_h = u(31)
    self.glyph_size = u(20)
    self.glyph = icon("fern", self.glyph_size, "green")
    self.glyph_down = icon("fern-solid", self.glyph_size, "green")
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
    local down = Press.isDown(self.panel, self)
    fillRound(bb, px, py, w, h, p.card, r)
    outline(bb, px, py, w, h, math.max(1, u(1)), down and p.mark or p.card_line, r)
    local glyph = down and self.glyph_down or self.glyph
    glyph:paintTo(bb, px + u(6), py + math.floor((h - self.glyph_size) / 2))
    if self.caption then
        local cs = self.caption:getSize()
        self.caption:paintTo(bb, px + u(6) + self.glyph_size + u(5), py + math.floor((h - cs.h) / 2) + u(1))
    end
    self._painted = true
    if down then insetTint(bb, px, py, w, h, r) end
end

function FernButton:pressTarget()
    return self, rect(self.dimen.x + self.pill_x, self.dimen.y + self.pill_y, self.pill_w, self.pill_h)
end

function FernButton:free()
    self.glyph:free()
    self.glyph_down:free()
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
    self.max_h = math.max(self.min_h, math.floor(self.screen_size.h * 0.86) - self.top)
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
    -- Press feedback repaints through the window that is on the stack: the
    -- host's container (show_parent), or the panel when shown alone.
    Press.attach(self, self.show_parent, function(panel, pos)
        if not panel.visible or not pos then return end
        for _, widget in ipairs(panel.widgets) do
            local d = widget.dimen
            if widget._painted and widget.enabled ~= false and d and d:contains(pos) then
                if widget.pressTarget then return widget:pressTarget(pos) end
                return widget, d:copy()
            end
        end
    end)
    self:refinePressRefreshes()
    local index = self.last_index or 1
    if index > #self.tab_item_table then index = 1 end
    self:switchMenuTab(index)
end

-- Two refinements of the shared press refreshes, made around its handler:
-- a press on cover art refreshes dithered, and a release whose action already
-- queued the panel's update (a stepper step) skips the separate untint refresh,
-- since that update repaints the control.
function Panel:refinePressRefreshes()
    local press_handle = self.handleEvent
    function self:handleEvent(event)
        if event.handler ~= "onGesture" then return press_handle(self, event) end
        local release = self._button_press and self._button_press.down and event.args[1].ges ~= "touch"
        local setDirty = UIManager.setDirty
        UIManager.setDirty = function(manager, widget, mode, region, ...)
            local press = self._button_press or self._last_press
            if type(mode) == "string" and press and region == press.region then
                if release and mode == "ui" and (self.queued or (self.applies_pending or 0) > 0) then
                    local row = self.refresh_row and self.parts and self.parts.rows[self.refresh_row]
                    if not self.refresh_row or row and row.widget.dimen and row.widget.dimen:contains(region) then
                        return
                    end
                end
                if press.target and press.target.item and press.target.item.kobo_card
                        and press.target.item.kobo_card.cover then
                    return setDirty(manager, widget, function() return mode, region, true end)
                end
            end
            return setDirty(manager, widget, mode, region, ...)
        end
        self._last_press = self._button_press
        local ok, result = xpcall(function() return press_handle(self, event) end, debug.traceback)
        UIManager.setDirty = setDirty
        self._last_press = nil
        if not ok then error(result, 0) end
        return result
    end
end

-- Opening or closing an attached panel also changes the status bar above it.
function Panel:paintedRegion(dimen)
    local region = (dimen or self.dimen):copy()
    if (self.paints_strip or self.paints_home_strip) and self.top > 0 then
        region = region:combine(rect(0, 0, self.width, self.top))
    end
    return region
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

function Panel:onMenuSelect(item, tap_on_checkmark)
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
    elseif scope == "settings" or item.id == "audiobook" then
        scope = "settings_section"
    end
    self.page_scopes[depth + 1] = scope
    self.pending_title = getMenuText(item)
    local result = TouchMenu.onMenuSelect(self, item, tap_on_checkmark)
    self.pending_title = nil
    return result
end

function Panel:refreshNarrationCard()
    if not self.visible or self.closed then return end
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

-- The Text tab of a reflowable book opens with a reading-size sample
-- (gallery); a tab may also place one itself with { kobo_sample = true }.
function Panel:wantsSample()
    if #self.item_table_stack > 0 then return false end
    local tab = self.tab_item_table[self.cur_tab]
    local document = self.ui and self.ui.document
    return tab and tab.kobo_key == "text" and document ~= nil and document.koptinterface == nil
        and document.configurable ~= nil
end

function Panel:visibleItems()
    local items = {}
    if self:wantsSample() then
        local placed = false
        for _, item in ipairs(self.item_table) do
            if item.kobo_sample then placed = true end
        end
        if not placed then items[1] = { kobo_sample = true } end
    end
    for _, item in ipairs(self.item_table) do
        if item.kobo_card or item.kobo_sample or item.kobo_widget or item.text or item.text_func
                or item.kobo_stepper then
            items[#items + 1] = item
        end
    end
    return items
end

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
    local cancelled_press = Press.cancel(self)
    self:freeWidgets()
    colors()
    local rail_changed = self.rail_fill and (self.rail_fill ~= palette.rail or self.rail_rule ~= palette.rail_line)
    self.rail_fill, self.rail_rule = palette.rail, palette.rail_line
    -- As stock: each row knows its place in item_table (native callbacks
    -- remove a row with table.remove(menu.item_table, item.idx)).
    for i, item in ipairs(self.item_table) do item.idx = i end
    local items = self:visibleItems()
    local samples = {}
    for _, item in ipairs(items) do
        if item.kobo_sample then
            samples[item] = Sample:new{ ui = self.ui, width = self.content_w }
        elseif item.kobo_widget then
            -- A row that draws itself (Theme & colors): item.kobo_widget(panel,
            -- width) returns a widget with a height, paintTo and free.
            samples[item] = item.kobo_widget(self, self.content_w)
        end
    end
    -- Page the rows to the available height; a card is taller than a row.
    -- A first screen may ask for a few more design px (kobo_stretch) to keep its
    -- rows on one page: Home Settings with the Theme & colors row.
    local tab = self.tab_item_table[self.cur_tab]
    local stretch = #self.item_table_stack == 0 and tab and tab.kobo_stretch and u(tab.kobo_stretch) or 0
    local max_h = math.min(self.max_h + stretch, self.screen_size.h - self.top)
    local avail = max_h - self.head_h - u(12)
    local function height(item)
        if samples[item] then return samples[item].height end
        return item.kobo_card and self.card_h or self.row_h
    end
    local total = 0
    for _, item in ipairs(items) do total = total + height(item) end
    local pages, page_h = { {} }, 0
    local limit = total > avail and avail - self.pager_h or avail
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
            callback = function() self:switchMenuTab(i) end,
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
    if M.about and not self.item_table.kobo_about then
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
    for i, item in ipairs(list) do
        local row = samples[item]
        if row then
            samples[item] = nil
            row.index, row.last = i, i == #list
        else
            local class = item.kobo_card and Card or Row
            row = class:new{ panel = self, item = item, width = self.content_w, index = i,
                height = item.kobo_card and self.card_h or self.row_h, last = i == #list, indent = indent }
        end
        rows[#rows + 1] = { widget = row, x = x0, y = y }
        y = y + row.height
        self.widgets[#self.widgets + 1] = row
    end
    for _, sample in pairs(samples) do sample:free() end
    if self.page_num > 1 then
        local label = TextWidget:new{ text = string.format("%d / %d", self.page, self.page_num),
            face = face(u(14)), fgcolor = palette.muted }
        local cx = x0 + math.floor(self.content_w / 2)
        local label_x, label_w = cx - math.floor(label:getSize().w / 2), label:getSize().w
        -- The arrows sit in the gallery's 44 px slots, 40 px either side of
        -- the center. Each one's target runs from its row end to the count,
        -- as on the reader sheets and the picker; never narrower than the slot.
        local prev_slot, next_slot = cx - u(40) - u(44), cx + u(40)
        local prev_x = math.min(x0, prev_slot)
        local prev_r = math.max(prev_slot + u(44), label_x)
        local next_x = math.min(next_slot, label_x + label_w)
        local next_r = math.max(x0 + self.content_w, next_slot + u(44))
        local prev = IconButtonArea:new{ panel = self, width = prev_r - prev_x, height = self.pager_h,
            slot_x = prev_slot - prev_x, slot_w = u(44), icon_name = "back",
            callback = function() self:onPrevPage() end }
        local next_ = IconButtonArea:new{ panel = self, width = next_r - next_x, height = self.pager_h,
            slot_x = next_slot - next_x, slot_w = u(44), icon_name = "skip",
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
    local panel_h = math.max(self.min_h, math.min(max_h, y + u(12)))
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
    self.parts = { rail = rail, head = head, rows = rows, title = title }
    local signatures = {}
    for i, part in ipairs(rows) do
        if i > #list then break end
        signatures[i] = part.widget.signature or "-"
    end
    local covers = false
    for i = 1, #list do
        local card = list[i].kobo_card
        if card and card.cover then covers = true end
    end
    local before, row_only = self.signatures, self.refresh_row
    self.signatures, self.refresh_row = signatures, nil
    local layout = table.concat({ self.cur_tab, #self.item_table_stack, self.page, self.page_num }, ".")
    local same_layout = self.layout_key == layout
    self.layout_key = layout

    local old = self.dimen:copy()
    self.dimen.h = panel_h
    self.ges_events.Swipe[1].range = self.dimen
    self.ges_events.Pan[1].range = self.dimen
    local fresh = self.is_fresh
    self.is_fresh = false
    local region = old:combine(self.dimen)
    local refresh_strip = fresh or rail_changed and (self.paints_strip or self.paints_home_strip)
    if refresh_strip then
        region = self:paintedRegion(region)
        -- Home owns its status bar, so repaint that window in the same frame.
        if self.paints_home_strip then UIManager:setDirty(self.ui) end
    end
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
        end
    end
    -- Refresh both sides of a whole-page transition, never a list step.
    local depth = #self.item_table_stack
    local page = self.page_scopes[depth]
    if self.item_table.kobo_about then page = "about"
    elseif self.item_table.kobo_key == "settings" then page = "settings" end
    if page ~= self.showing_page then
        self.showing_page = page
        UIManager:setDirty("all", "full")
        return
    end
    if cancelled_press and not region:contains(cancelled_press) then
        UIManager:setDirty(nil, "ui", cancelled_press, covers or nil)
    end
    -- Cover art refreshes dithered.
    UIManager:setDirty(panel_h < old.h and "all" or self.show_parent, function()
        return fresh and "flashui" or "ui", region, covers or nil
    end)
end

function Panel:paintTo(bb, x, y)
    local parts = self.parts
    if not parts then return end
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
    for _, part in ipairs(parts.rows) do part.widget:paintTo(bb, x + part.x, top + part.y) end
    fill(bb, x, top + h - u(2), self.width, u(2), p.edge)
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

function Panel:onShow()
    self.visible = true
    -- Shown by a host that created it with not_shown: build (and flash) now.
    if self.pending_build then
        self:updateItems(self.pending_build[1] or 1, self.pending_build[2])
    end
end

function Panel:onCloseWidget()
    Press.cancel(self)
    self.visible = false
    self.closed = true
    if self.queued then UIManager:unschedule(self.queued); self.queued = nil end
    self:freeWidgets()
    -- As stock TouchMenu: no flash while the host is being replaced (opening a
    -- book, reloading); the next window owns that refresh.
    if self.ui and self.ui.tearing_down then return end
    if self.showing_page then
        UIManager:setDirty("all", "full")
    else
        UIManager:setDirty(nil, "flashui", self:paintedRegion())
    end
end

-- Search the panel’s current menu so results open the same Settings pages.
-- Keep the native search dialog and result list.
function Panel:search(query)
    local lowercase = require("ffi/utf8proc").lowercase
    local results, searched_rows = {}, {}
    self.searched_rows = searched_rows
    local function walk(rows, path, breadcrumb, depth)
        if rows.ignored_by_menu_search or depth >= 10 then return end
        for i, item in ipairs(rows) do
            if type(item) == "table" and not item.ignored_by_menu_search then
                local ok, text = pcall(getMenuText, item)
                if ok and type(text) == "string" and text ~= "" then
                    local target = path .. "." .. i
                    local trail = breadcrumb .. "\n→ " .. text
                    searched_rows[target] = { id = item.id, text = text }
                    local old_bluetooth_name = item.id == "audiobook_bluetooth"
                        and (query == "headphones" or query == "headphone")
                    if old_bluetooth_name or lowercase(text):find(query, 1, true) then
                        results[#results + 1] = {text, nil, target, trail}
                    end
                    local children = item.sub_item_table
                    if item.sub_item_table_func then
                        local built, value = pcall(item.sub_item_table_func)
                        children = built and value or nil
                    end
                    if type(children) == "table" then walk(children, target, trail, depth + 1) end
                end
            end
        end
    end
    for i, tab in ipairs(self.tab_item_table) do
        walk(tab, tostring(i), tab.kobo_caption or "", 0)
    end
    return results
end

function Panel:onShowMenuSearch()
    if self.closed then return true end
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
        if expected and (expected.id ~= item.id or expected.text ~= getMenuText(item)) then return end
        if #parts == 0 then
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

    -- A native container keeps the children that are not placed elsewhere.
    local labels = {
        status_bar = _("Reading footer & indicators"),
        filebrowser_settings = _("File browser preferences"),
        advanced_settings = _("Edit KOReader defaults"),
        screen_rotation = _("Rotation"),
        audiobook_bluetooth = _("Bluetooth settings"),
    }
    local function nativeRow(id, label, glyph)
        local item = by_id[id]
        if item then
            used[id] = true
            if id == "search_menu" then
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
            label = label or labels[id]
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
            -- More › Help › About opens the About Fern page (the
            -- stock menus keep 2-fern-name.lua's dialog).
            if id == "about" and M.about then
                return setmetatable({ sub_item_table_func = M.about.page, menu_item_id = "kobo_native:about" },
                    { __index = item })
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
            if item.sub_item_table and not item.sub_item_table_func then
                local kept = {}
                for k, v in pairs(item.sub_item_table) do
                    if type(k) ~= "number" then kept[k] = v end
                end
                for _, child in ipairs(item.sub_item_table) do
                    if not (child.id and placed[child.id] ~= nil and child.id ~= id) then
                        kept[#kept + 1] = child
                    end
                end
                if #kept == 0 then return end
                local changed = #kept ~= #item.sub_item_table
                -- Only the panel copy gets the optional Sleep screen control.
                local crop = id == "screensaver" and package.loaded.fern_sleep_crop
                if crop and M.sleepCropRows then
                    for i, child in ipairs(kept) do
                        if child.text == _("Wallpaper") then
                            local book = host == "reader" and ui.document and ui.doc_settings
                            for offset, row in ipairs(M.sleepCropRows(crop, book)) do
                                table.insert(kept, i + offset, row)
                            end
                            changed = true
                            break
                        end
                    end
                end
                if changed then
                    local proxy = setmetatable({ sub_item_table = kept }, { __index = item })
                    item = proxy
                end
            end
            if id == "report_bug" then glyph = glyph or "note" end
            if label or glyph then
                item = setmetatable({ text = label or nil, text_func = not label and item.text_func or false,
                    kobo_icon = glyph }, { __index = item })
            end
            -- A proxy is new on each rebuild: give it an id that is not.
            if item ~= by_id[id] then rawset(item, "menu_item_id", "kobo_native:" .. tostring(id)) end
            return item
        end
        if id == "bluetooth_settings_shortcut" then
            local bluetooth = by_id.audiobook_bluetooth
            if bluetooth then
                return {
                    text = label or _("Bluetooth settings"),
                    kobo_icon = glyph or "bt",
                    menu_item_id = "kobo_native:bluetooth_settings_shortcut",
                    ignored_by_menu_search = true,
                    sub_item_table = bluetooth.sub_item_table,
                    sub_item_table_func = bluetooth.sub_item_table_func,
                }
            end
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
            return M.optionItem(panel_ref, ui, id, label, glyph)
        end
    end

    -- Rows of a destination: its native items for this format, then its
    -- nonempty child destinations.
    local function groupItems(name)
        local rows = {}
        for _, entry in ipairs(plan.groups[name] or {}) do
            local id, fmt = entry, nil
            if type(entry) == "table" then id, fmt = entry.id, entry.format end
            if not fmt or fmt == kind then
                local row = nativeRow(id)
                if row then rows[#rows + 1] = row end
            end
        end
        local prefix = name .. " › "
        for i, child in ipairs(plan.order) do
            if child:sub(1, #prefix) == prefix and not child:sub(#prefix + 1):find(" › ", 1, true)
                and #groupItems(child) > 0 then
                local leaf = child:sub(#prefix + 1)
                local row = M.groupRow(_(leaf), group_glyphs[leaf], function() return groupItems(child) end)
                row.kobo_destination = child
                rows[#rows + 1] = row
            end
        end
        return rows
    end

    local function group(label, name, glyph)
        local rows = groupItems(name)
        if #rows == 0 then return end
        -- A destination with one row opens or runs that row directly.
        if #rows == 1 then
            return setmetatable({ text = label, text_func = false, kobo_icon = glyph,
                menu_item_id = "kobo_group:" .. name, kobo_destination = name }, { __index = rows[1] })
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
            -- Gallery order: Plugins comes before Help.
            local more = tabs[#tabs]
            local at = #more + 1
            for i, row in ipairs(more) do
                if row.text == _("Help") or row.text == _("Power options") or row.menu_item_id == "kobo_about" then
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
    fillRound = fillRound, outline = outline, insetTint = insetTint, rowGestures = rowGestures,
    TextWidget = TextWidget, MEDIUM = MEDIUM, Press = Press,
    palette = function() return palette end,
    rgb = function() return rgb end,
}
M.semanticIcon = semanticIcon
M.findOption = findOption

-- About Fern (KoboAbout.lua): the header pill, the More rows and the
-- More › Help › About page. Without it the panel has none of them.
local about_ok, About = pcall(function() return dofile(directory .. "KoboAbout.lua")(M) end)
if about_ok and type(About) == "table" then
    M.about = About
else
    require("logger").warn("Kobo menu panel: About Fern unavailable:", About)
end
return M
