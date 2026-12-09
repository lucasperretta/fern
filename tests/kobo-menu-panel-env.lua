--[[
Shared host environment for the Kobo menu panel tests (tests/kobo-menu-panel*.lua).

The pinned stock tree supplies the pure-Lua pieces whose behavior the panel
relies on: Widget/InputContainer event dispatch and touch zones, TouchMenu
selection, Back and close, MenuSorter, the menu orders and the CRE/KOPT option
tables. Rendering, fonts and devices are inert stand-ins. A recording UIManager
exposes the window stack, ticks, scheduled tasks and refresh requests.

Usage: local env = dofile(<this file>)(repo_root, stock_koreader_root)
]]
return function(root, stock)
    local frontend = stock .. "/frontend"
    package.path = frontend .. "/?.lua;" .. stock .. "/?.lua;" .. package.path

    -- Lua 5.2 helpers that setupkoenv provides on device.
    table.pack = table.pack or function(...) return { n = select("#", ...), ... } end
    table.unpack = table.unpack or unpack
    local defaults = dofile(stock .. "/defaults.lua")
    G_defaults = { readSetting = function(_, key) return defaults[key] end }
    local settings = {}
    G_reader_settings = {
        readSetting = function(_, key) return settings[key] end,
        saveSetting = function(_, key, value) settings[key] = value end,
        has = function(_, key) return settings[key] ~= nil end,
        isTrue = function(_, key) return settings[key] == true end,
        nilOrTrue = function(_, key) return settings[key] ~= false end,
        flush = function() end,
    }

    -- ── Inert modules ───────────────────────────────────────────────────
    local function inert(name)
        return setmetatable({}, { __index = function(t, k)
            local f = function() return nil end
            rawset(t, k, f)
            return f
        end, __call = function() return nil end, __name = name })
    end

    local W, H = 1264, 1680
    local screen = {
        getWidth = function() return W end, getHeight = function() return H end,
        scaleBySize = function(_, n) return n end, getDPI = function() return 300 end,
        isColorEnabled = function() return false end, getRotationMode = function() return 0 end,
        night_mode = false,
    }
    function screen:getSize() return require("ui/geometry"):new{ x = 0, y = 0, w = W, h = H } end
    function screen.resize(w, h) W, H = w, h end
    local yes = { isTouchDevice = true, canRestart = true, canSuspend = true, isKobo = true, hasFrontlight = true }
    local Device = setmetatable({
        screen = screen,
        input = { group = { Back = { "Back" }, PgFwd = { "RPgFwd" }, PgBack = { "RPgBack" } } },
        model = "Kobo_monza",
    }, { __index = function(_, k)
        if yes[k] then return function() return true end end
        return function() return false end
    end })
    package.loaded.device = Device
    package.loaded.gettext = setmetatable({ ngettext = function(a) return a end, pgettext = function(_, a) return a end },
        { __call = function(_, s) return s end })
    package.loaded.logger = { dbg = function() end, info = function() end, warn = function() end,
        err = function(...) io.stderr:write(table.concat({ ... }, " ") .. "\n") end }
    package.loaded["ffi/util"] = {
        template = function(s, ...)
            local args = { ... }
            return (s:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
        end,
        orderedPairs = function(t)
            local keys = {}
            for k in pairs(t) do keys[#keys + 1] = k end
            table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
            local i = 0
            return function()
                i = i + 1
                if keys[i] ~= nil then return keys[i], t[keys[i]] end
            end
        end,
        realpath = function(p) return p end,
    }
    package.loaded.datastorage = {
        getDataDir = function() return root end,
        getSettingsDir = function() return root .. "/settings" end,
    }
    package.loaded["libs/libkoreader-lfs"] = { attributes = function(path, field)
        local f = io.open(path)
        if not f then return nil end
        f:close()
        if field == "mode" then return "file" end
        return { mode = "file" }
    end }
    package.loaded["ui/bidi"] = setmetatable({
        flipDirectionIfMirroredUILayout = function(d) return d end,
        mirroredUILayout = function() return false end,
    }, { __index = function() return function(...) return ... end end })
    package.loaded.util = setmetatable({ tableDeepCopy = function(t) return t end },
        { __index = function() return function() end end })
    package.loaded["ffi/blitbuffer"] = setmetatable({ Color8 = function(v) return v end,
        ColorRGB32 = function(r) return r end, COLOR_WHITE = 0, COLOR_BLACK = 1 },
        { __index = function() return function() end end })
    package.loaded["ui/font"] = { getFace = function(_, name, size) return { orig_size = size or 16, name = name } end }
    package.loaded["ui/size"] = setmetatable({}, { __index = function(t, k)
        local v = setmetatable({}, { __index = function() return 1 end })
        rawset(t, k, v)
        return v
    end })
    package.loaded.dbg = setmetatable({ is_on = false }, { __index = function() return function() end end })
    package.loaded["ui/widget/notification"] = inert("notification")
    package.loaded.datetime = inert("datetime")
    package.loaded["ffi/utf8proc"] = inert("utf8proc")

    -- ── Recording UIManager ─────────────────────────────────────────────
    local Event = require("ui/event")
    local UI = { stack = {}, ticks = {}, scheduled = {}, dirty = {}, shown = {}, closed = {}, sent = {} }
    function UI:show(widget)
        table.insert(self.stack, { widget = widget })
        self.shown[#self.shown + 1] = widget
        widget:handleEvent(Event:new("Show"))
    end
    function UI:close(widget)
        if not widget then return end
        self.closed[#self.closed + 1] = widget
        widget:handleEvent(Event:new("FlushSettings"))
        widget:handleEvent(Event:new("CloseWidget"))
        for i = #self.stack, 1, -1 do
            if self.stack[i].widget == widget then table.remove(self.stack, i) end
        end
    end
    function UI:isWidgetShown(widget)
        for _, entry in ipairs(self.stack) do if entry.widget == widget then return true end end
        return false
    end
    function UI:getTopmostVisibleWidget()
        for i = #self.stack, 1, -1 do
            local widget = self.stack[i].widget
            if not widget.invisible then return widget end
        end
    end
    function UI:nextTick(action, ...)
        local args = { ... }
        self.ticks[#self.ticks + 1] = { action = action, args = args }
    end
    UI.tickAfterNext = UI.nextTick
    function UI:scheduleIn(delay, action) self.scheduled[#self.scheduled + 1] = { delay = delay, action = action } end
    function UI:unschedule(action)
        for _, list in ipairs{ self.ticks, self.scheduled } do
            for i = #list, 1, -1 do if list[i].action == action then table.remove(list, i) end end
        end
    end
    function UI:setDirty(widget, mode, region)
        if type(mode) == "function" then mode, region = mode() end
        self.dirty[#self.dirty + 1] = { widget = widget, mode = mode, region = region }
    end
    function UI:sendEvent(event)
        self.sent[#self.sent + 1] = event
        local top = self.stack[#self.stack]
        return top and top.widget:handleEvent(event)
    end
    function UI:broadcastEvent(event)
        self.sent[#self.sent + 1] = event
        local seen, handled = {}, false
        local i = #self.stack
        while i > 0 do
            local widget = self.stack[i].widget
            if not seen[widget] then
                seen[widget] = true
                if widget:handleEvent(event) then handled = true end
                i = #self.stack
            else
                i = i - 1
            end
        end
        return handled
    end
    function UI:runTicks()
        local guard = 0
        while #self.ticks > 0 do
            guard = guard + 1
            assert(guard < 100, "tick loop")
            local tick = table.remove(self.ticks, 1)
            tick.action(unpack(tick.args))
        end
    end
    function UI:reset()
        self.stack, self.ticks, self.scheduled, self.dirty, self.shown, self.closed, self.sent = {}, {}, {}, {}, {}, {}, {}
    end
    setmetatable(UI, { __index = function() return function() end end })
    package.loaded["ui/uimanager"] = UI

    -- Real stock widget base classes and TouchMenu.
    local WidgetContainer = require("ui/widget/container/widgetcontainer")
    local Geom = require("ui/geometry")
    local function widgetClass(name)
        local class = WidgetContainer:extend{ kobo_stub = name }
        function class:getSize() return Geom:new{ w = 10, h = 10 } end
        function class:paintTo() end
        function class:free() end
        return class
    end
    for _, name in ipairs{ "button", "checkmark", "confirmbox", "container/centercontainer",
        "container/framecontainer", "container/leftcontainer", "container/rightcontainer",
        "container/underlinecontainer", "horizontalgroup", "horizontalspan", "iconbutton", "inputdialog",
        "linewidget", "menu", "radiomark", "textwidget", "trapwidget", "verticalgroup", "verticalspan",
        "iconwidget", "imagewidget", "textboxwidget", "infomessage" } do
        package.loaded["ui/widget/" .. name] = widgetClass(name)
    end
    -- ConfigDialog: the apply methods the panel's option rows call.
    local applied = {}
    package.loaded["ui/widget/configdialog"] = {
        applied = applied,
        onConfigChoose = function(self, values, name, event, args, position)
            applied[#applied + 1] = { kind = "choose", name = name, position = position,
                value = values and values[position], event = event }
            if values then self.configurable[name] = values[position] end
        end,
        onConfigFineTuneChoose = function(self, values, name, event, args, direction)
            applied[#applied + 1] = { kind = "finetune", name = name, direction = direction }
        end,
        onConfigMoreChoose = function(self, values, default, name)
            applied[#applied + 1] = { kind = "more", name = name }
        end,
    }
    package.loaded["apps/filemanager/filemanager"] = package.loaded["apps/filemanager/filemanager"] or {}
    package.loaded["apps/reader/readerui"] = package.loaded["apps/reader/readerui"] or {}
    local TouchMenu = require("ui/widget/touchmenu")

    -- Stock option tables for both document engines.
    package.loaded["document/credocument"] = setmetatable({}, { __index = function() return function() return {} end end })
    package.loaded["ui/data/isolanguage"] = setmetatable({}, { __index = function() return function() return {} end end })
    package.loaded["ui/data/ocr"] = setmetatable({}, { __index = function() return function() return {} end end })
    local ok_cre, CreOptions = pcall(require, "ui/data/creoptions")
    local ok_kopt, KoptOptions = pcall(require, "ui/data/koptoptions")
    assert(ok_cre, CreOptions)
    assert(ok_kopt, KoptOptions)
    local Configurable = require("configurable")

    local env = {
        root = root, stock = stock, UI = UI, Event = Event, Geom = Geom, TouchMenu = TouchMenu,
        WidgetContainer = WidgetContainer, settings = settings, screen = screen, applied = applied,
        CreOptions = CreOptions, KoptOptions = KoptOptions, Configurable = Configurable,
    }

    function env.document(kind)
        local configurable = Configurable:new()
        local options = kind == "kopt" and KoptOptions or CreOptions
        configurable:loadDefaults(options)
        return {
            document = { configurable = configurable, file = "/book." .. (kind == "kopt" and "pdf" or "epub"),
                koptinterface = kind == "kopt" and {} or nil, info = { has_pages = kind == "kopt" },
                getEmbeddedFontList = function() return {} end },
            config = { options = options },
        }
    end

    -- Every id of a menu order, recursively.
    local function orderIds(order, into)
        into = into or {}
        for key, list in pairs(order) do
            if type(list) == "table" then
                into[key] = true
                for _, id in ipairs(list) do
                    if type(id) == "string" and not id:match("^%-%-") then into[id] = true end
                end
            end
        end
        return into
    end

    -- A live-like menu tree: every id the merged stock and project orders
    -- name for the host, minus the ids the host or format does not register,
    -- plus extra (unknown plugin) items. Returns tabs, items by id and calls.
    function env.tree(prefix, skip, extra)
        package.loaded["ui/elements/" .. prefix .. "_menu_order"] = nil
        package.loaded["ui/menusorter"] = nil
        local order = require("ui/elements/" .. prefix .. "_menu_order")
        local copy = {}
        for k, v in pairs(order) do
            local list = {}
            for i, id in ipairs(v) do list[i] = id end
            copy[k] = list
        end
        local user = dofile(root .. "/settings/" .. prefix .. "_menu_order.lua")
        for k, v in pairs(user) do copy[k] = v end
        local ids = orderIds(copy)
        local tabs = {}
        for _, id in ipairs(copy["KOMenu:menu_buttons"]) do tabs[id] = true end
        local calls, items = {}, { ["KOMenu:menu_buttons"] = {} }
        for id in pairs(ids) do
            if id ~= "KOMenu:menu_buttons" and not (skip and skip[id]) then
                if tabs[id] then
                    items[id] = { icon = id }
                else
                    items[id] = { text = id, callback = function() calls[#calls + 1] = id end }
                end
            end
        end
        for id, item in pairs(extra or {}) do
            item.callback = item.callback or function() calls[#calls + 1] = id end
            items[id] = item
        end
        local sorted = require("ui/menusorter"):mergeAndSort(prefix, items, copy)
        -- MenuSorter rebuilds containers as { id, text, hold_callback, sub_item_table }.
        local by_id = {}
        local function walk(list)
            for _, item in ipairs(list) do
                if type(item) == "table" then
                    if item.id and not by_id[item.id] then by_id[item.id] = item end
                    if item.sub_item_table then walk(item.sub_item_table) end
                end
            end
        end
        for _, tab in ipairs(sorted) do walk(tab) end
        return sorted, by_id, calls
    end

    function env.load(name)
        return dofile(root .. "/patches/" .. name)
    end

    -- The native item behind a panel row (labels and filters are proxies).
    function env.native(item)
        local seen = 0
        while item and rawget(item, "id") == nil do
            local mt = getmetatable(item)
            local index = mt and mt.__index
            if type(index) ~= "table" then return nil end
            item = index
            seen = seen + 1
            if seen > 10 then return nil end
        end
        return item
    end

    function env.text(item)
        if item.text_func then return item.text_func() end
        return item.text
    end

    -- Walk a panel tab tree, opening every group. Returns rows with their paths.
    function env.walk(tabs, visit)
        local function rec(list, path, depth)
            assert(depth < 12, "panel tree too deep at " .. table.concat(path, " › "))
            for _, item in ipairs(list) do
                local label = env.text(item) or (item.kobo_card and item.kobo_card.label) or "?"
                local here = {}
                for i, p in ipairs(path) do here[i] = p end
                here[#here + 1] = label
                visit(item, here)
                local sub = item.sub_item_table_func and item.sub_item_table_func() or item.sub_item_table
                if sub then rec(sub, here, depth + 1) end
            end
        end
        for _, tab in ipairs(tabs) do rec(tab, { tab.kobo_caption or "?" }, 0) end
    end

    return env
end
