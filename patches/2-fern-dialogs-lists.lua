--[[
Fern restyle of the stock lists (Menu rows), done once for every caller:
contents, bookmarks, find results, history, collections, the audiobook
chapters and every other stock Menu list. The row keeps stock's layout,
taps, holds, pager and refresh; only its look changes to the panel row:
- the title in ink, the detail on the right (page, time, count) in the
  UI sans (not stock's monospace), the `muted` token's gray and never
  bold; a caller that dims some details (bookmarks after the current
  page) keeps two tones: dimmed muted, the others ink;
- the current row marked by the theme's tint and the one check (✓, in the
  selection color, after the detail), not by bold (CS4);
- full-width row rules in the one row-rule color (`Lists.ruleColor`), not
  stock's dark gray.
The file browser's rows (FileChooser and its subclasses, the library
area's) are left alone.

Per-caller detail (API, see `Lists` below): a caller says what the right
column shows and which row is current, without touching the row code.

    local Lists = package.loaded.fern_lists        -- this patch
    -- 1. A Menu the caller creates: a constructor field.
    Menu:new{ ..., fern_list = { detail = fn, current = fn } }
    -- 2. A Menu stock creates inside a function: every Menu created while
    --    `fn(...)` runs takes the options.
    Lists.during({ detail = fn, current = fn }, fn, ...)
    -- 3. A Menu already built: set the options and redraw its page.
    Lists.style(menu, { detail = fn, current = fn })

    detail(item, menu)  -> string: the right column for this row;
                           nil: keep the caller's own `mandatory`;
                           false: no right column.
    current(item, menu) -> true for the current row (default: stock's
                           item_table.current).
    page = true         -> full page with a serif heading and paper behind the rows.
    fern_list = false   -> this Menu keeps the stock look.
]]
local Blitbuffer = require("ffi/blitbuffer")
local logger = require("logger")

local Lists = { CHECK = "\u{2713}" }

local function isA(object, class)
    if type(class) ~= "table" then return false end
    local mt = getmetatable(object)
    local guard = 0
    while mt and guard < 32 do
        if mt == class then return true end
        mt = getmetatable(mt)
        guard = guard + 1
    end
    return false
end

local function shared() return package.loaded.fern_dialogs_shared end

local function gray(name, floor)
    local M = shared()
    if M and M.gray then return M.gray(name, floor) end
    return floor
end

local function muted() return gray("muted", Blitbuffer.Color8(0x55)) end

-- The rule between rows: the one row-rule token the consistency area
-- publishes for lists and file rows (KoboPopup.rowRule), else the
-- popups' row rules' COLOR_GRAY.
function Lists.ruleColor()
    local Popup = package.loaded.kobo_popup
    local ok, rule = pcall(function() return type(Popup) == "table" and Popup.rowRule and Popup.rowRule() end)
    if ok and type(rule) == "table" and type(rule.color) == "table" then return rule.color end
    return Blitbuffer.COLOR_GRAY
end
local function ink() return gray("ink", Blitbuffer.COLOR_BLACK) end

-- The theme's color for the current row, as in the shared windows.
local function tone(name, floor)
    local Fields = package.loaded.fern_fields
    return type(Fields) == "table" and Fields.tone(name) or floor
end

-- The options of this menu: a table, or false for the stock look.
local function optionsOf(menu)
    if type(menu) ~= "table" then return false end
    local FileChooser = package.loaded["ui/widget/filechooser"]
    if FileChooser and isA(menu, FileChooser) then return false end
    -- The library's own rows (2-fern-library-browser.lua) mark their menu.
    if menu._fern_rows then return false end
    local opts = menu.fern_list
    if opts == false then return false end
    return type(opts) == "table" and opts or {}
end
Lists.optionsOf = optionsOf

local active = {}
function Lists.during(opts, fn, ...)
    active[#active + 1] = opts
    local results = { n = 0 }
    local function keep(...)
        results.n = select("#", ...)
        for i = 1, results.n do results[i] = (select(i, ...)) end
    end
    keep(pcall(fn, ...))
    table.remove(active)
    if not results[1] then error(results[2], 0) end
    return unpack(results, 2, results.n)
end

function Lists.style(menu, opts)
    menu.fern_list = opts
    if menu.updateItems then menu:updateItems() end
end

-- Whether any row of this list dims its detail (stock's mandatory_dim),
-- read once per item table.
function Lists.twoTone(menu)
    local t = type(menu) == "table" and menu.item_table
    if type(t) ~= "table" then return false end
    if menu._fern_two_tone_of ~= t then
        local any = false
        for _, item in ipairs(t) do
            if type(item) == "table" and (item.mandatory_dim or item.mandatory_dim_func or item.dim) then any = true break end
        end
        menu._fern_two_tone_of, menu._fern_two_tone = t, any
    end
    return menu._fern_two_tone
end

local function isCurrent(item, menu, opts)
    if opts.current then
        local ok, yes = pcall(opts.current, item, menu)
        return ok and yes == true
    end
    local t = menu.item_table
    return t ~= nil and t.current ~= nil and t[t.current] == item
end

-- The detail TextWidget: the one MenuItem made from `text` in its info face.
local function findDetail(widget, text, face, depth)
    if type(widget) ~= "table" or depth > 10 then return end
    for i = 1, #widget do
        local child = widget[i]
        if type(child) == "table" then
            if child.text == text and child.face == face and child.getWidth then return child, widget, i end
            local found, parent, index = findDetail(child, text, face, depth + 1)
            if found then return found, parent, index end
        end
    end
end

local ok_menu, Menu = pcall(require, "ui/widget/menu")
if ok_menu and type(Menu) == "table" and Menu.init then
    local init = Menu.init
    Menu.init = function(self, ...)
        if rawget(self, "fern_list") == nil and #active > 0 then self.fern_list = active[#active] end
        -- Keep Menu's paging, result line limits, focus and live item updates.
        local fields = package.loaded.fern_fields
        local opts = optionsOf(self)
        if not (opts and opts.page == true and fields and fields.face and fields.onPaper) then return init(self, ...) end
        self.width, self.height = nil, nil
        self.is_borderless, self.is_popout = true, false
        self.title_face = fields.face(54, "NotoSerif-Bold.ttf")
        self.with_bottom_line, self.bottom_line_color = true, fields.tone("line", true)
        self.items_font_size = G_reader_settings:readSetting("items_font_size") or fields.face(38).orig_size
        self.items_mandatory_font_size = fields.face(33).orig_size
        local result = fields.onPaper(init, self, ...)
        self[1].background = fields.tone("paper")
        for _, button in ipairs{ self.page_info_left_chev, self.page_info_text, self.page_info_right_chev } do
            if button.frame then
                button.frame.background, button.frame.orig_background = self[1].background, self[1].background
            end
        end
        return result
    end
else
    logger.warn("Fern lists: no Menu")
end

-- MenuItem is local to menu.lua; it is read from Menu.updateItems's
-- upvalues once, below.
local function restyleItemClass(class)
    if class._fern_list_wrapped then return end
    class._fern_list_wrapped = true
    local item_init = class.init
    class.init = function(self, ...)
        local menu = self.menu
        local opts = optionsOf(menu)
        if not opts then return item_init(self, ...) end
        local entry = self.entry or {}
        local detail = self.mandatory_func and self.mandatory_func() or self.mandatory
        if opts.detail then
            local okd, d = pcall(opts.detail, entry, menu)
            if okd and d == false then detail = nil elseif okd and d ~= nil then detail = tostring(d) end
        end
        local current = isCurrent(entry, menu, opts)
        local tint = current and not self.text_bgcolor and tone("tint") or nil
        if current then self.bold = entry.bold == true end
        if tint then self.text_bgcolor = tint end
        -- A caller that dims some details (bookmarks after the current page)
        -- keeps that difference in Fern's two text tones: the dimmed details
        -- muted, the others ink (stock: dark gray and black).
        local dim_func, dim = self.mandatory_dim_func, self.mandatory_dim
        local okdim, dimmed = pcall(function() return dim_func and dim_func() or dim end)
        dimmed = okdim and dimmed and true or false
        local two_tone = dimmed or Lists.twoTone(menu)
        self.mandatory_func, self.mandatory_dim_func, self.mandatory_dim = nil, nil, nil
        self.line_color = Lists.ruleColor()
        if opts.page == true and package.loaded.fern_fields then
            self.text_bgcolor = self.text_bgcolor or tone("paper")
            self.line_color = package.loaded.fern_fields.tone("rule", true)
        end
        -- The detail in the UI sans, as on the panel and the file rows, not
        -- stock's monospace.
        self.infont = "smallinfofont"
        local spaced = detail and detail ~= "" and (detail .. "\u{2002}") or ""
        self.mandatory = current and (spaced .. Lists.CHECK) or detail
        local result = item_init(self, ...)
        if tint and self[1] then self[1].background = tint end
        pcall(function()
            if not self.mandatory then return end
            local widget, parent, index = findDetail(self._underline_container or self, self.mandatory, self.info_face, 0)
            if not widget then return end
            widget.bold = false
            widget.fgcolor = (two_tone and not dimmed) and ink() or muted()
            if current then
                local TextWidget = require("ui/widget/textwidget")
                local HorizontalGroup = require("ui/widget/horizontalgroup")
                local group = HorizontalGroup:new{ align = "center" }
                if spaced ~= "" then
                    group[#group + 1] = TextWidget:new{ text = spaced, face = widget.face, fgcolor = muted(),
                        forced_height = widget.forced_height, forced_baseline = widget.forced_baseline }
                end
                group[#group + 1] = TextWidget:new{ text = Lists.CHECK, face = widget.face, fgcolor = tone("selection", ink()),
                    forced_height = widget.forced_height, forced_baseline = widget.forced_baseline }
                parent[index] = group
                widget:free()
                if parent.resetLayout then parent:resetLayout() end
            end
        end)
        return result
    end
end

if ok_menu and type(Menu) == "table" and Menu.updateItems then
    -- menu.lua keeps MenuItem local; read it from its upvalues once.
    local found
    local i = 1
    while true do
        local name, value = debug.getupvalue(Menu.updateItems, i)
        if not name then break end
        if name == "MenuItem" and type(value) == "table" then found = value break end
        i = i + 1
    end
    if found then
        restyleItemClass(found)
        Lists.MenuItem = found
    else
        logger.warn("Fern lists: no MenuItem")
    end
end

package.loaded.fern_lists = Lists
return Lists
