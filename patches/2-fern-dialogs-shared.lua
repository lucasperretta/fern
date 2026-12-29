--[[
Fern's form for the shared stock dialogs, done once for every caller.

Messages, confirmations, choices, pickers, text fields and the text viewer
take the shared window of FernWindow.lua: paper, one line around it and no
shadow, a serif title, wide buttons with one filled main action, choices as
rows, and long text on pages. FernFields.lua draws them. This file attaches
it to the stock classes and keeps the rules every caller relies on:
- callbacks, labels, holds, timeouts and the ways out stay the
  caller's. When a hook can't attach, the stock dialog opens in a Fern frame;
- a page button turns a page of long text or rows. Otherwise it leaves a
  dialog that a tap outside would leave, the same way (stock binds only a
  Back key, which the Libra Colour doesn't have);
- a page press that closes a window does only that: its repeats and release
  don't go on to the page under it;
- a message that waits for a tap has a visible way out, a × or Close;
- the book-information cover shows a × (other image views stay full-bleed).

The Wi-Fi network list has its own design and keeps the status popups' frame
and shadow here. Windows the audiobook plugin
marks as its own (`_plugin_chrome`) and full-screen windows (no window
radius) are left as they are.
]]
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local _ = require("gettext")
local Screen = Device.screen

local M = {}

-- Units on the popups' 420 base of the screen's short side (KoboPopup:u).
local function unit(n)
    return math.floor(n * math.min(Screen:getWidth(), Screen:getHeight()) / 420 + 0.5)
end
M.unit = unit

-- Sizes the reader sheets and the panel set at base 500.
local function sheet(n)
    return math.floor(n * math.min(Screen:getWidth(), Screen:getHeight()) / 500 + 0.5)
end
M.sheet = sheet

-- The status popup module: the copy the status popups use when it is
-- loaded, else this patch's own.
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local own_popup
local function popup()
    local shared = package.loaded.kobo_popup
    if type(shared) == "table" then return shared end
    if own_popup == nil then
        local ok, Popup = pcall(dofile, directory .. "KoboPopup.lua")
        own_popup = ok and type(Popup) == "table" and Popup or false
    end
    return own_popup or nil
end

-- The popup family's frame, read at each build so a theme change applies.
-- Without KoboPopup, the popup's own numbers.
local function frameStyle()
    local Popup = popup()
    local ok, style = pcall(function() return Popup and Popup.frameStyle and Popup.frameStyle() end)
    if ok and type(style) == "table" then return style end
    return { border = math.max(1, unit(2)), radius = unit(8), offset = math.max(1, unit(1.7)),
        color = Blitbuffer.COLOR_LIGHT_GRAY, edge = Blitbuffer.COLOR_BLACK, fill = Blitbuffer.COLOR_WHITE }
end
M.frameStyle = frameStyle

-- A token's gray (KoboPopup.tokenGray), never lighter than `floor`.
local function gray(name, floor)
    local Popup = popup()
    local ok, c = pcall(function() return Popup and Popup.tokenGray and Popup.tokenGray(name, floor) end)
    c = ok and c or floor
    if type(c) == "table" and c.a and floor.a and c.a > floor.a then return floor end
    return c
end
M.gray = gray

local function paintShadow(bb, x, y, w, h, style)
    local Popup = popup()
    if Popup and Popup.paintShadow then return Popup.paintShadow(bb, x, y, w, h, style) end
    bb:paintRoundedRect(x, y + style.offset, w, h, style.color, style.radius)
end

-- The shadow is painted by the frame itself, and both places stock takes a
-- dialog's refresh region from include it, so a show paints it and a close
-- clears it: the frame's own dimen (pickers, input, text viewer) grows by
-- the offset, and `Shadowed` reserves the offset below the frame in the
-- movable container (messages, confirmations, choice dialogs).
local Shadowed = WidgetContainer:extend{ style = nil, _fern_shadow = true }
function Shadowed:getSize()
    local size = self[1]:getSize()
    return Geom:new{ w = size.w, h = size.h + self.style.offset }
end
function Shadowed:paintTo(bb, x, y)
    local size = self[1]:getSize()
    self.dimen = Geom:new{ x = x, y = y, w = size.w, h = size.h + self.style.offset }
    self[1]:paintTo(bb, x, y)
end

local function shadowFrame(frame, st)
    if frame._fern_shadow_paint then return end
    local paint = frame.paintTo
    frame._fern_shadow_paint = true
    frame.paintTo = function(f, bb, x, y)
        local size = f:getSize()
        paintShadow(bb, x, y, size.w, size.h, st)
        paint(f, bb, x, y)
        if f.dimen then f.dimen.h = size.h + st.offset end
    end
end
M.Shadowed = Shadowed
-- FernWindow's drawing for stock dialogs. Without it, stock's own widgets in
-- the popups' frame.
local function fields()
    local loaded = package.loaded.fern_fields
    if loaded == nil then
        local ok, module = pcall(dofile, directory .. "FernFields.lua")
        loaded = ok and type(module) == "table" and module or false
        if not loaded then logger.warn("Fern dialogs: no FernFields:", module) end
        package.loaded.fern_fields = loaded
    end
    return loaded or nil
end
local Fields = fields()
local function window(frame)
    return frame.radius ~= nil and frame.radius > 0 and frame.radius == Size.radius.window
end

-- Depth-first: the first window frame of a dialog, its parent and index.
-- The movable container and the centering container hold it a level or
-- two down.
local function findFrame(widget, depth, test)
    if type(widget) ~= "table" or depth > 6 then return end
    for i = 1, #widget do
        local child = widget[i]
        if type(child) == "table" then
            if child.radius ~= nil and child.bordersize ~= nil and test(child) then return child, widget, i end
            local found, parent, index = findFrame(child, depth + 1, test)
            if found then return found, parent, index end
        end
    end
end

-- Style one frame as a popup, and put the shadow under it.
local function style(frame, parent, index, st)
    frame.radius = st.radius
    frame.bordersize = st.border
    if st.edge then frame.color = st.edge end
    if st.fill then frame.background = st.fill end
    if st.offset and st.offset > 0 then
        shadowFrame(frame, st)
        if parent and index and not parent._fern_shadow then
            parent[index] = Shadowed:new{ style = st, frame }
        end
    end
end
-- FernWindow's frame around a dialog that keeps its stock widgets.
function M.frame(dialog)
    if dialog._plugin_chrome then return end
    local frame, parent, index = findFrame(dialog, 0, window)
    if not frame then return end
    if Fields then Fields.frame(frame) else style(frame, parent, index, frameStyle()) end
    return frame
end
-- The shared scroll bar (FernScrollBar.lua, R84): the theme's colors, and
-- the bar on the frame's side edge instead of inside the text's padding.
-- Without it, stock's bar and place.
local function scrollBars()
    local module = package.loaded.fern_scroll_bar
    if not module then
        local ok, loaded = pcall(dofile, directory .. "FernScrollBar.lua")
        module = ok and loaded or nil
    end
    return type(module) == "table" and type(module.edge) == "function" and type(module.push) == "function"
        and module or nil
end

-- The text viewer: stock wraps its text in `textw` with a padding and a
-- margin on every side; the right side's room moves into the gap before the
-- bar, so the bar meets the frame and the text keeps its place.
function M.viewerBar(viewer)
    local bars = scrollBars()
    local sw, textw = viewer.scroll_widget, viewer.textw
    if not (bars and type(sw) == "table" and sw.v_scroll_bar and type(textw) == "table") then return end
    if textw.padding_left or textw.padding_right or textw.padding_top or textw.padding_bottom then return end
    local room = (textw.padding or 0) + (textw.margin or 0)
    if bars.push(sw, room) then
        textw.margin = 0
        textw.padding_left, textw.padding_top, textw.padding_bottom, textw.padding_right = room, room, room, 0
        return true
    end
end
-- Page buttons close the dialog the way a tap outside does. Only dialogs
-- that stock already lets the reader dismiss (a Close key binding exists).
-- The mark is on the binding itself: a re-init builds a new one.
function M.pageKeys(dialog)
    if dialog._plugin_chrome or not Device:hasKeys() then return end
    local close = dialog.key_events and dialog.key_events.Close
    local group = Device.input and Device.input.group
    if type(close) ~= "table" or not group or close._fern_page_keys then return end
    close._fern_page_keys = true
    if group.PgFwd then close[#close + 1] = { group.PgFwd } end
    if group.PgBack then close[#close + 1] = { group.PgBack } end
end

-- A page-button press that closes a dialog, sheet or popup is that press's
-- whole action: its key repeats and its release are dropped until the
-- button is let go, so holding it doesn't go on to turn the page or Home's
-- page under the closed window (feasibility minor 2).
-- Only a window that consumed the press counts. A toast (a stock
-- Notification, the Undo bar) closes on any key and passes the press on, so
-- the reader already turned the page: its repeats and release must reach the
-- reader too. So the press is kept to itself only when a window that is not
-- a toast left the stack during it.
M.PAGE_KEYS = { LPgBack = true, LPgFwd = true, RPgBack = true, RPgFwd = true }
function M.closedDialog(before, stack)
    local after = {}
    for _, entry in ipairs(stack or {}) do after[entry.widget] = true end
    for _, widget in ipairs(before) do
        if not after[widget] and not (type(widget) == "table" and widget.toast) then return true end
    end
    return false
end
do
    local okui, UIManager = pcall(require, "ui/uimanager")
    if okui and type(UIManager) == "table" and UIManager.handleInputEvent then
        local swallowed = {}
        M._swallowed = swallowed
        local handle = UIManager.handleInputEvent
        function UIManager:handleInputEvent(event, ...)
            local key = type(event) == "table" and type(event.args) == "table" and event.args[1]
            local name = type(key) == "table" and key.key
            if not (name and M.PAGE_KEYS[name]) then return handle(self, event, ...) end
            if event.handler == "onKeyRepeat" and swallowed[name] then return end
            if event.handler == "onKeyRelease" and swallowed[name] then
                swallowed[name] = nil
                return
            end
            if event.handler ~= "onKeyPress" then return handle(self, event, ...) end
            swallowed[name] = nil
            local before = {}
            for i, entry in ipairs(self._window_stack or {}) do before[i] = entry.widget end
            local results = { n = 0 }
            local function keep(...)
                results.n = select("#", ...)
                for i = 1, results.n do results[i] = (select(i, ...)) end
            end
            keep(handle(self, event, ...))
            if M.closedDialog(before, self._window_stack) then swallowed[name] = true end
            return unpack(results, 1, results.n)
        end
    end
end

-- While a restyled dialog builds: its title rule takes the header-rule
-- gray (TitleBar), and the text viewer's Close button goes (ButtonTable).
local building, viewer = 0, 0
-- A window over the whole screen, and a picture's, keep their white ground.
local function onWhite(form) return type(form) == "table" and (form.fullscreen or form._fern_white) and true or false end
local function during(fn, counter, self, ...)
    if counter == "viewer" then viewer = viewer + 1 else building = building + 1 end
    local paper = Fields and not onWhite(self) and 1 or 0
    if Fields then Fields.paper = Fields.paper + paper end
    local results = { n = 0 }
    local function keep(...)
        results.n = select("#", ...)
        for i = 1, results.n do results[i] = (select(i, ...)) end
    end
    keep(pcall(fn, self, ...))
    if counter == "viewer" then viewer = viewer - 1 else building = building - 1 end
    if Fields then Fields.paper = Fields.paper - paper end
    if not results[1] then error(results[2], 0) end
    return unpack(results, 2, results.n)
end

local function wrap(path, after, counter)
    local ok, class = pcall(require, path)
    if not ok or type(class) ~= "table" or type(class.init) ~= "function" then
        logger.warn("Fern dialogs: no", path)
        return
    end
    local init = class.init
    class.init = function(self, ...)
        if self._plugin_chrome then return init(self, ...) end
        local result = during(init, counter, self, ...)
        if after then
            local done, err = pcall(after, self)
            if not done then logger.warn("Fern dialogs:", path, err) end
        end
        return result
    end
    return class
end

local function headRule()
    return gray("head_line", Blitbuffer.COLOR_GRAY)
end

do
    local ok, TitleBar = pcall(require, "ui/widget/titlebar")
    if ok and type(TitleBar) == "table" and TitleBar.init then
        local init = TitleBar.init
        TitleBar.init = function(self, ...)
            local form = self.show_parent
            if building + viewer > 0 and self.with_bottom_line and not self._fern_title then
                self._fern_title = true
                -- A long title builds the bar twice, and a color can't be
                -- compared with nil: the second time the color is set already.
                if not self.bottom_line_color then self.bottom_line_color = headRule() end
                if Fields and (not onWhite(form) or form._fern_style) then Fields.title(self, viewer > 0) end
            end
            if form and form._fern_style then
                self.close_callback = function() form:onCloseDialog() end
            end
            local result = init(self, ...)
            if form and form._fern_style and self.right_button then
                local close = self.right_button
                close.padding_left = close.padding
                close:update()
                local size = close.width
                local more = require("ui/widget/iconbutton"):new{
                    icon = "appbar.menu", width = size, height = size, padding = close.padding,
                    show_parent = form, allow_flash = false,
                    overlap_offset = { self.width - 2 * (size + 2 * close.padding), 0 },
                    callback = function() form:showStyleTools() end,
                }
                more.image:free()
                more.image = require("ui/widget/iconwidget"):new{
                    file = directory .. "kobo-menu-icons/ink/ellipsis.svg", width = size, height = size }
                more.horizontal_group[2] = more.image
                more:update()
                self[#self+1] = more
            end
            return result
        end
    end
end

-- Dialog buttons: FernWindow's buttons, a plain "Reset to …" for the pickers'
-- default value, and the text viewer's pager. The stock Buttons stay, so
-- callers keep their ids, labels, enabled state and taps.
do
    local ok, ButtonTable = pcall(require, "ui/widget/buttontable")
    if ok and type(ButtonTable) == "table" and ButtonTable.init then
        local init = ButtonTable.init
        local template = require("ffi/util").template
        local function resetLabel(parent, first)
            if parent.default_value ~= nil and parent.value_widget then
                local value = parent.default_text or
                    (parent.value_table and parent.value_table[parent.default_value] or parent.default_value)
                if value == nil then return end
                local unit = parent.unit or ""
                if unit ~= "" and unit ~= "°" then unit = "\u{202F}" .. unit end
                if not parent.default_text and parent.precision then value = string.format(parent.precision, value) end
                if first.text == template(_("Default value: %1%2"), value, unit) then
                    first.text = template(_("Reset to %1%2"), value, unit)
                end
            elseif parent.left_default and parent.right_default
                and parent.left_widget and parent.right_widget and not parent.default_text then
                first.text = _("Reset")
            end
        end
        ButtonTable.init = function(self, ...)
            local parent = type(self.show_parent) == "table" and self.show_parent
            local first = self.buttons and self.buttons[1] and self.buttons[1][1]
            if parent and first then resetLabel(parent, first) end
            if parent then parent._fern_table = self end
            local drawn = Fields and building + viewer > 0 and not (parent and parent._fern_embeds)
            if drawn then
                if viewer > 0 then Fields.viewerButtons(self) end
                if not onWhite(parent) or parent._fern_style or parent._fern_editor then Fields.prepare(self) end
            end
            local result = init(self, ...)
            if parent and parent._fern_tools and self.buttons[1][1].id == "css_suggestions_button_id" then
                -- Keep stock's live button objects for its edit, scroll and
                -- keyboard callbacks, outside the visible button row.
                local hidden = ButtonTable:new{ width = self.width, buttons = parent._fern_tools }
                for id, button in pairs(hidden.button_by_id) do self.button_by_id[id] = button end
                local free = self.free
                self.free = function(buttons)
                    hidden:free()
                    return free(buttons)
                end
            end
            if drawn then
                local done, err = pcall(Fields.dress, self)
                if not done then logger.warn("Fern dialogs: buttons:", err) end
            end
            return result
        end
    end
end

-- ── Messages ────────────────────────────────────────────────────────────
-- Run stock's init with a short text, so it neither measures nor shrinks a
-- text it won't draw. A dialog that can't be drawn is built again in full.
local function embed(dialog, init, draw, ...)
    local text = dialog.text
    if not Fields or dialog._plugin_chrome or type(text) ~= "string" then return false, init(dialog, ...) end
    dialog.text, dialog._fern_embeds = " ", true
    local results = { pcall(init, dialog, ...) }
    dialog.text, dialog._fern_embeds = text, nil
    if not results[1] then error(results[2], 0) end
    local done, err = pcall(draw, dialog)
    if done then return true end
    logger.warn("Fern dialogs: window:", err)
    return false, init(dialog, ...)
end

-- The first row of a stock message: its mark, a gap and its text.
local function messageRow(dialog)
    local frame = dialog.movable and dialog.movable[1]
    return type(frame) == "table" and frame[1]
end
do
    local ok, InfoMessage = pcall(require, "ui/widget/infomessage")
    if ok and InfoMessage.init then
        local init = InfoMessage.init
        -- A timed notice left its outline on Home. Upgrade only stock's own dismissal
        -- when it still stands alone after paint. A replacement window keeps its refresh.
        local closeMessage = InfoMessage.onCloseWidget
        if closeMessage and Device.model == "Kobo_monza" then
            function InfoMessage:onCloseWidget(...)
                local result = closeMessage(self, ...)
                local chrome = package.loaded.kobo_reader_chrome
                if self.timeout and not self.invisible and not self.no_refresh_on_close and not self._plugin_chrome
                        and not Screen.night_mode and not G_reader_settings:isTrue("avoid_flashing_ui")
                        and chrome and chrome.hasHomeStatusBar then
                    local ui = require("ui/uimanager")
                    local box = self.movable and self.movable.dimen
                    local function clearNotice()
                        local queue = ui._refresh_stack
                        if not box or type(queue) ~= "table" or getmetatable(queue)
                                or not chrome.hasHomeStatusBar(ui:getTopmostVisibleWidget()) then return end
                        -- Inspect the entire queue before changing anything. A different layout stays stock.
                        local target, count = nil, 0
                        for index, entry in pairs(queue) do
                            if type(index) ~= "number" or index < 1 or index > #queue or index % 1 ~= 0
                                    or type(entry) ~= "table" or getmetatable(entry)
                                    or type(entry.mode) ~= "string" or type(entry.region) ~= "table"
                                    or type(entry.dither) ~= "boolean" then return end
                            count = count + 1
                            if entry.mode == "ui" and rawequal(entry.region, box) then target = entry end
                        end
                        if count == #queue and target then target.mode = "full" end
                    end
                    -- Run after the other refresh callbacks. KOReader replaces the rectangle on a merge.
                    ui:setDirty(nil, function()
                        ui:setDirty(nil, function() pcall(clearNotice) end)
                    end)
                end
                return result
            end
        end
        local PICTURE = 40 -- FernWindow's space at the sides
        -- Stock's widget frees its picture with itself, also when stock builds
        -- the message again with smaller text. Here the picture stays until
        -- the message closes.
        local okp, ImageWidget = pcall(require, "ui/widget/imagewidget")
        local function keeping(self, ...)
            if not okp then return init(self, ...) end
            local before = rawget(ImageWidget, "image_disposable")
            ImageWidget.image_disposable = false
            local done, err = pcall(init, self, ...)
            ImageWidget.image_disposable = before
            if not done then error(err, 0) end
            local shown = self.movable[1][1][1]
            if shown.image == self.image then
                shown.image_disposable = false
                local close = shown.onCloseWidget
                function shown.onCloseWidget(widget, ...)
                    local result = close and close(widget, ...)
                    if self.image and self.image.free then self.image:free() end
                    self.image = nil
                    return result
                end
            end
        end
        -- A picture keeps the stock widgets: other code decorates it.
        local function picture(self, ...)
            if Fields and not self.width then -- the text's and the picture's: room for the × and the padding
                self.width = Fields.width() - 2 * PICTURE - Size.span.horizontal_default - M.closeInfo(self, true)
            end
            if Fields then Fields.onPaper(keeping, self, ...) else keeping(self, ...) end
            local done, err = pcall(function()
                M.closeInfo(self)
                local frame = M.frame(self)
                if frame then
                    frame.padding_left, frame.padding_right = PICTURE, PICTURE
                    frame.padding_top, frame.padding_bottom = PICTURE, PICTURE
                end
            end)
            if not done then logger.warn("Fern dialogs: picture message:", err) end
        end
        local function freeMessageView(self, row)
            self:free()
            row:free()
            self.movable:onCloseWidget()
        end
        local function plainMessage(self, columns, ...)
            if Fields then self.width = math.min(self.width or math.huge, Fields.width() - 80) end
            if columns then self.face = Fields.fitColumns(columns, self.face, self.width) end
            local done, err
            repeat
                if Fields then Fields.onPaper(init, self, ...) else init(self, ...) end
                local row = messageRow(self)
                done, err = pcall(function() Fields.embedMessage(self, row, true) end)
                local high = done and columns and self.movable[1].tight and self.face.orig_size > 10
                if high then
                    self.face = Fields.smaller(self.face)
                    freeMessageView(self, row)
                end
            until not high
            if not done then logger.warn("Fern dialogs: message:", err); M.frame(self) end
            return done
        end
        local paint = InfoMessage.paintTo
        local function fitColumnsOnTurn(self, columns, face, width)
            local w, h = Screen:getWidth(), Screen:getHeight()
            local function paintColumns(message, ...)
                if not message.invisible and (w ~= Screen:getWidth() or h ~= Screen:getHeight()) then
                    w, h = Screen:getWidth(), Screen:getHeight()
                    local movable = message.movable
                    local offset, alpha = movable:getMovedOffset(), movable.alpha
                    -- Refit the text from its original type without closing the message.
                    freeMessageView(message, messageRow(message))
                    message.face, message.width = face, width
                    local fitted = plainMessage(message, columns)
                    message.invisible = false
                    message.movable:setMovedOffset(offset)
                    message.movable.alpha = alpha
                    message.paintTo = fitted and paintColumns or paint
                end
                return paint(message, ...)
            end
            self.paintTo = paintColumns
        end
        InfoMessage.init = function(self, ...)
            if self._plugin_chrome then return init(self, ...) end
            if self.image then return picture(self, ...) end
            if self._fern_own_face == nil then self._fern_own_face = self.face ~= nil end -- stock sets one below
            local columns = Fields and self._fern_own_face and Fields.columns(self.text)
            local plain = self.monospace_font or self.height ~= nil or columns
            if self.icon == nil or self.icon == "notice-info" then self.show_icon = false end
            if plain then
                local face, width = self.face, self.width
                if plainMessage(self, columns, ...) and columns and not self.height then
                    fitColumnsOnTurn(self, columns, face, width)
                end
            elseif not embed(self, init, function() Fields.embedMessage(self, messageRow(self)) end, ...) then
                M.frame(self)
            end
            -- Any key closes a message, through this handler.
            local network = self.text == _("Connecting to Wi-Fi…") and package.loaded["ui/network/manager"]
            if self.fern_wifi_scan and self.fern_cancel then
                -- The scan owns its notice and closes it on cancellation.
                -- A tap outside or a page button must stop the same work.
                function self:onTapClose()
                    self.fern_cancel()
                    return true
                end
                self.onAnyKeyPressed = self.onTapClose
                self._fern_wireless = true
            elseif network and network._abortWifiConnection then
                self.fern_close = true
                self._fern_wireless = true
                local cancel_wait = network.fern_wifi_wait_cancel
                self.fern_cancel = function()
                    if network.pending_connection then network:_abortWifiConnection() end
                    if cancel_wait then cancel_wait() end
                end
                local tap = InfoMessage.onTapClose
                function self:onTapClose(...)
                    self.fern_cancel()
                    return tap(self, ...)
                end
                self.onAnyKeyPressed = self.onTapClose
            end
            local view = self.movable and self.movable[1]
            if self.fern_cancel and type(view) == "table" and view.signature then view.stale = true end
        end
    end
end

-- The ×'s tap zone when the shared close button isn't there: at least 9 mm
-- square around the glyph (UT1), reaching the dialog's right edge, never
-- below the title block (so it never takes a tap meant for the first button
-- row). Above the dialog a tap closes it anyway.
local function closeZone(button, title_block, frame)
    local dpi = Screen.getDPI and Screen:getDPI() or 160
    local side = math.ceil(9 * dpi / 25.4)
    return function()
        local d = button.dimen
        if not (d and d.x) then return d end
        local cx, cy = d.x + math.floor(d.w / 2), d.y + math.floor(d.h / 2)
        local x = cx - math.floor(side / 2)
        local right = math.max(x + side, frame and frame.dimen and frame.dimen.x
            and frame.dimen.x + frame.dimen.w or x + side)
        local y = cy - math.floor(side / 2)
        local bottom = y + side
        local block = title_block and title_block.dimen
        if block and block.y then bottom = math.min(bottom, block.y + block.h) end
        return Geom:new{ x = x, y = y, w = right - x, h = math.max(d.h, bottom - y) }
    end
end

-- The × of a choice dialog: the consistency area's one close button
-- (KoboPopup.closeButton: the Fern ×, its size and place, a 9 mm target),
-- else the title bars' stock "close" glyph with the zone above. Returns the
-- width to reserve and a builder.
local function closeParts(dialog)
    -- A message has no onClose: its own tap handler closes it.
    local function close()
        if dialog.onClose then return dialog:onClose() end
        if dialog.onTapClose then return dialog:onTapClose() end
    end
    local Popup = popup()
    if Popup and Popup.closeButton and Popup.closeMetrics then
        local okm, m = pcall(Popup.closeMetrics)
        if okm and type(m) == "table" and m.hit_w then
            return m.hit_w, 0, function(height)
                return Popup.closeButton{ callback = close, show_parent = dialog,
                    height = height }
            end
        end
    end
    local IconWidget = require("ui/widget/iconwidget")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local GestureRange = require("ui/gesturerange")
    local size = Screen:scaleBySize(DGENERIC_ICON_SIZE and DGENERIC_ICON_SIZE * 0.6 or 24)
    return size, unit(4), function()
        local button = InputContainer:new{ IconWidget:new{ icon = "close", width = size, height = size } }
        local zone = closeZone(button, dialog.title_group, findFrame(dialog, 0, window))
        button.ges_events = { TapFernClose = { GestureRange:new{ ges = "tap", range = zone } } }
        function button:onTapFernClose()
            close()
            return true
        end
        return button
    end
end
-- The header face: the popup family's (KoboPopup.headerMetrics: the UI
-- sans bold at the header size), else the title bars' x_smalltfont.
local function headerFace()
    local Font = require("ui/font")
    local Popup = popup()
    local okh, h = pcall(function() return Popup and Popup.headerMetrics and Popup.headerMetrics() end)
    if okh and type(h) == "table" and h.size then
        local font_scale = Screen:scaleBySize(100) / 100
        return Font:getFace("tfont", math.max(8, math.floor(h.size / font_scale + 0.5)))
    end
    return Font:getFace("x_smalltfont")
end
function M.radioIcon(name)
    local Frame = require("ui/widget/container/framecontainer")
    local Icon = require("ui/widget/iconwidget")
    local theme = package.loaded.kobo_theme
    local rgb = Screen.isColorEnabled and Screen:isColorEnabled()
    local colors = theme and theme.resolved()
    return Frame:new{
        radius = unit(8), padding = unit(6), bordersize = math.max(1, unit(1)),
        background = colors and theme.color(colors.tint, rgb) or Blitbuffer.COLOR_LIGHT_GRAY,
        color = colors and theme.color(colors.accent, rgb) or Blitbuffer.COLOR_BLACK,
        Icon:new{ file = directory .. "kobo-popup-icons/" .. name .. ".svg",
            width = unit(25), height = unit(25), alpha = true },
    }
end
-- A picture message that waits for a tap has a × beside its text.
-- `measure`: only the width it takes.
function M.closeInfo(dialog, measure)
    if dialog.timeout or dialog.dismissable == false or dialog.fern_close == false then return 0 end
    local size, gap, makeButton = closeParts(dialog)
    if measure then return size + gap end
    local group = messageRow(dialog)
    if type(group) ~= "table" or group._fern_closed_mark then return end
    group._fern_closed_mark = true
    local HorizontalSpan = require("ui/widget/horizontalspan")
    group[#group + 1] = HorizontalSpan:new{ width = gap }
    group[#group + 1] = makeButton(M.target())
    if group.resetLayout then group:resetLayout() end
end

-- ── Questions and choices ───────────────────────────────────────────────
local function question(path, prepare)
    local ok, class = pcall(require, path)
    if not ok or type(class) ~= "table" or type(class.init) ~= "function" then
        logger.warn("Fern dialogs: no", path)
        return
    end
    local init = class.init
    function class:init(...)
        if self._plugin_chrome then return init(self, ...) end
        if prepare then prepare(self) end
        -- Stock calls the first answer on any dismissal. Only an
        -- explicit choice may discard a draft or remove a file.
        local window = package.loaded.fern_window
        local separate_cancel
        for _i, row in ipairs(self.other_buttons or {}) do
            for _j, button in ipairs(row) do
                if button.text == _("Cancel") then separate_cancel = button end
            end
        end
        if separate_cancel or window and window.explicitAnswer and window.explicitAnswer(self.cancel_text) then
            self.onClose = function(dialog)
                if separate_cancel and separate_cancel.callback then separate_cancel.callback() end
                require("ui/uimanager"):close(dialog)
                return true
            end
        end
        local drawn = embed(self, init, function() Fields.embedQuestion(self, self.movable or self[1][1]) end, ...)
        if drawn then self.text_widget_width = Fields.width() - 80 else M.frame(self) end
        if self.dismissable then M.pageKeys(self) end
    end
end
question("ui/widget/confirmbox")
-- Match the native Wi-Fi choices and keep their existing callbacks.
question("ui/widget/multiconfirmbox", function(self)
    if self.choice1_text == _("Turn Wi-Fi off") and self.choice2_text == _("Connect") then
        local ask = "\n" .. _("How would you like to proceed?")
        if self.text:sub(-#ask) == ask then self.text = self.text:sub(1, -#ask - 1) end
        self.choice1_text = _("Turn off")
        self.cancel_text = _("Cancel")
    end
end)
-- ButtonSelector is a ButtonDialog and inherits all of this.
do
    local ok, ButtonDialog = pcall(require, "ui/widget/buttondialog")
    if ok and type(ButtonDialog) == "table" and type(ButtonDialog.init) == "function" then
        local init, setTitle = ButtonDialog.init, ButtonDialog.setTitle
        function ButtonDialog:setTitle(...)
            self._fern_area = nil -- stock paints every window again
            return setTitle(self, ...)
        end
        function ButtonDialog:init(...)
            if self._plugin_chrome then return init(self, ...) end
            self._fern_embeds = Fields and true or nil
            local result = init(self, ...)
            self._fern_embeds = nil
            local done, err = pcall(function()
                Fields.embedChoice(self)
                self.title_group_width = Fields.width() - 80
                self.cropping_widget = nil
            end)
            if not done then
                logger.warn("Fern dialogs: choice:", err)
                M.frame(self)
            end
            if self.dismissable then M.pageKeys(self) end
            return result
        end
    end
end

-- ── Windows that keep stock's widgets ───────────────────────────────────
do
    local ok, TextViewer = pcall(require, "ui/widget/textviewer")
    if ok and type(TextViewer) == "table" and type(TextViewer.init) == "function" then
        for method, name in pairs({ onShowMenu = "viewerMenu", findDialog = "viewerFind" }) do
            local stock = TextViewer[method]
            if Fields and stock then
                TextViewer[method] = function(self, ...)
                    if self._plugin_chrome then return stock(self, ...) end
                    return Fields[name](stock, self, ...)
                end
            end
        end
        local new = TextViewer.new
        function TextViewer:new(o)
            if Fields and type(o) == "table" and o.title == _("Clipboard") and o.modal and o.buttons_table then
                local done, dialog = pcall(Fields.clipboard, o)
                if done then return dialog end
                logger.warn("Fern dialogs: clipboard:", dialog)
            end
            return new(self, o)
        end
        local init = TextViewer.init
        function TextViewer:init(...)
            if self._plugin_chrome then return init(self, ...) end
            self._fern_find, self._fern_page = nil, nil
            if Fields then
                Fields.pageText()
                Fields.startViewer(self)
            end
            local result = during(init, "viewer", self, ...)
            local done, err = pcall(function()
                M.frame(self)
                if not self._fern_find then M.viewerBar(self) end
                if Fields then Fields.viewer(self) end
            end)
            if not done then logger.warn("Fern dialogs: text viewer:", err) end
            return result
        end
    end
end
-- ReaderLink shows the object its constructor returns. The switch in
-- that window creates the other size in the same way.
do
    local ok, Spin = pcall(require, "ui/widget/spinwidget")
    if ok and Spin.new then
        local new = Spin.new
        function Spin:new(options, ...)
            local text = package.loaded.fern_text_page
            if text and options and options.title_text == _("Set footnote popup font size") then
                local reader = package.loaded["apps/reader/readerui"]
                local ui = reader and reader.instance
                local book = ui and ui.document
                local function live()
                    return reader.instance == ui and not ui.tearing_down and ui.document == book
                end
                if book then
                    local window = text.footnote(options, live, true)
                    if window then return window end
                end
            end
            return new(self, options, ...)
        end
    end
end

-- Each new value builds a picker's window again, through these methods.
for path, method in pairs({ ["ui/widget/spinwidget"] = "update", ["ui/widget/doublespinwidget"] = "update",
    ["ui/widget/datetimewidget"] = "createLayout", ["ui/widget/radiobuttonwidget"] = "update" }) do
    local ok, class = pcall(require, path)
    if ok and type(class) == "table" and type(class[method]) == "function" then
        local make, init = class[method], class.init
        class[method] = function(self, ...)
            if self._plugin_chrome then return make(self, ...) end
            if Fields then self.width = math.max(rawget(self, "_fern_picker_width") or 0, Fields.width()) end
            local result = during(make, "build", self, ...)
            local done, err = pcall(M.frame, self)
            if not done then logger.warn("Fern dialogs:", path, err) end
            return result
        end
        class.init = function(self, ...)
            local given = rawget(self, "width")
            self._fern_picker_width = given and math.min(given, Screen:getWidth() - 64) or nil
            return init(self, ...)
        end
    end
end
for _i, path in ipairs({ "ui/widget/inputdialog", "ui/widget/qrmessage", "ui/widget/openwithdialog" }) do
    wrap(path, M.frame, "build")
end
do -- the typefaces of Item font: stock sizes this list itself
    local ok, Chooser = pcall(require, "ui/widget/fontchooser")
    if ok and type(Chooser) == "table" and type(Chooser.init) == "function" then
        local init = Chooser.init
        function Chooser:init(...)
            self.width = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.8) -- as stock's, for its buttons
            return init(self, ...)
        end
        wrap("ui/widget/fontchooser", function(self)
            local list = M.frame(self) and Fields and self.cropping_widget and self.cropping_widget[1]
            if not list then return end
            local paint = list.paintTo
            function list:paintTo(bb, x, y) -- the scrolling box starts out white
                local size = self:getSize()
                Fields.draw(bb, x, y, size.w, size.h, "paper")
                return paint(self, bb, x, y)
            end
        end, "build")
    end
end
-- The pickers keep stock's page keys: on the Libra Colour they step the value
-- (SpinWidget, DateTimeWidget), so a press isn't trapped there.

-- Kept toasts sit where the Undo does (consistency C8, gallery QD5): bottom
-- center, above Home's footer and the minimized player, so short notices
-- have one place. A second toast stacks above the first, and a toast shown
-- while an Undo is up sits just above it. Only the RectSpan above the frame
-- changes: the toast refreshes its own box, wherever it is.
function M.placeToast(toast)
    local Undo = package.loaded.kobo_undo
    local column = toast[1]
    local span = type(column) == "table" and column[1]
    if not (Undo and Undo.place and toast.frame and type(span) == "table" and span.height) then return end
    local box = column[2] and column[2].getSize and column[2]:getSize() or toast.frame:getSize()
    local _, y = Undo.place(box.w, box.h)
    local bar = Undo.current and Undo.current()
    local d = type(bar) == "table" and (bar.dimen or (bar[1] and bar[1].dimen))
    if d and d.y then y = math.min(y, d.y - box.h - unit(4)) end
    for _, entry in ipairs(require("ui/uimanager")._window_stack or {}) do
        local widget = entry.widget
        local placed = widget and widget._fern_toast_y
        if placed then y = math.min(y, placed - box.h - unit(4)) end
    end
    toast._fern_toast_y = math.max(0, y)
    span.height = toast._fern_toast_y
    if column.resetLayout then column:resetLayout() end
end

-- Toasts: a rounded outline without a shadow, in the Undo's place (above).
do
    local ok, Notification = pcall(require, "ui/widget/notification")
    if ok and type(Notification) == "table" and Notification.init then
        local init = Notification.init
        Notification.init = function(self, ...)
            local result = init(self, ...)
            pcall(function()
                local frame, column = self.frame, self[1]
                if Fields then return Fields.frame(frame, 22) end
                for i = 1, #column do
                    if column[i] == frame then style(frame, column, i, frameStyle()) end
                end
            end)
            local placed, err = pcall(M.placeToast, self)
            if not placed then logger.warn("Fern dialogs: toast place:", err) end
            return result
        end
    end
end

-- One stock Button drawn as the panel stepper box: step fill, step line,
-- the sheets' 5-unit corner. Taps and holds stay the
-- Button's. Re-applied after a setText that rebuilds the frame.
function M.stepBox(button)
    local frame = type(button) == "table" and button.frame
    if not frame or frame._fern_step then return end
    frame._fern_step = true
    local fill = gray("step", Blitbuffer.COLOR_WHITE)
    frame.color = gray("step_line", Blitbuffer.COLOR_DARK_GRAY)
    if (frame.bordersize or 0) < 1 then frame.bordersize = math.max(1, sheet(1)) end
    -- Stock paints a frame's background over its margin too, which would
    -- show as a halo: the fill goes inside the outline only. The corner is
    -- never more than half the box, so a small box (a DPI override) can't
    -- ask the painter for an impossible radius.
    local paint = frame.paintTo
    frame.background = nil
    frame.paintTo = function(f, bb, x, y)
        local size, m = f:getSize(), f.margin or 0
        local w, h = size.w - 2 * m, size.h - 2 * m
        local r = math.max(0, math.min(sheet(5), math.floor(math.min(w, h) / 2) - 1))
        f.radius = r
        if Fields then
            Fields.draw(bb, x + m, y + m, w, h, "paper", r)
            paint(f, bb, x, y)
            Fields.draw(bb, x + m, y + m, w, h, "edge", r, f.bordersize)
            return
        end
        bb:paintRoundedRect(x + m, y + m, w, h, fill, r)
        paint(f, bb, x, y)
    end
end

-- A wider tap zone for a Button: `zone()` returns the Geom, or nil to keep
-- the button's own (before its first paint).
local function widen(button, zone)
    for _, name in ipairs({ "TapSelectButton", "HoldSelectButton", "HoldReleaseSelectButton" }) do
        local event = button.ges_events and button.ges_events[name]
        local range = event and event[1]
        if range then
            range.range = function() return zone() or button.dimen end
        end
    end
end

-- The smallest tap target, 9 mm (UT1), in pixels.
local function target()
    local dpi = Screen.getDPI and Screen:getDPI() or 160
    return math.ceil(9 * dpi / 25.4)
end
M.target = target

-- Pickers: the vertical ▲ value ▼ becomes the panel stepper's − value +
-- across (MN2): two small step boxes beside the value, each side of the
-- picker a tap zone from its edge to the value, as on the panel rows. The
-- value keeps its own tap (typing a number). Same buttons, callbacks, hold
-- repeat and key navigation (the focus order stays stock's).
-- Each side zone is at least 9 mm wide and the row at least 9 mm tall (Q22,
-- answered by widening): an invisible margin outside each box, so the boxes
-- still sit beside the value. A picker whose caller didn't set a width (the
-- Spin and DoubleSpin dialogs) grows to fit. A date or time picker grows
-- only up to its share of its dialog's width (never past what the dialog
-- holds); any other caller's width is kept as given. When − value + can't
-- reach 9 mm in that width, the picker stays stacked: + above the value, −
-- below, each a step box across the picker's width and at least 9 mm tall
-- (feasibility F4: rows never outgrow their caller).
-- The sign of a step box, in the size FernWindow gives its own.
local function sign(button, text, width)
    if not Fields then return button:setText(text, width) end
    button.text_font_size, button.text_font_bold = Fields.face(46).orig_size, false
    button.text, button.width = text, width
    button.label_widget:free()
    button:init()
end
function M.steppers(picker, measure, layout)
    layout = layout or picker.layout
    if type(layout) ~= "table" or #layout < 2 or picker._fern_steppers then return end
    local up, down, value = layout[1][1], layout[#layout][1], picker.text_value
    if not (type(up) == "table" and up.text == "▲" and type(down) == "table" and down.text == "▼"
            and type(value) == "table" and value.setText) then return end
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local TextWidget = require("ui/widget/textwidget")
    -- Up to two pickers get FernWindow's large boxes. More share the row.
    local many = picker._fern_dt and (picker._fern_dt.nb_pickers or 0) > 2
    local box_w, box_h, gap = sheet(many and 25 or 38) + 2 * (up.margin or 0), sheet(many and 30 or 34), sheet(5)
    -- The value's slot is as wide as its widest likely value, so − and +
    -- stay put as it changes; never narrower than stock's share.
    if Fields and value.text_font_face ~= picker.fern_value_font and picker.fern_value_font then
        value.text_font_face, value.background = picker.fern_value_font, Fields.tone("paper")
        value.label_widget:free()
        value:init()
    end
    local face = value.label_widget and value.label_widget.face
    local widest = 0
    if face then
        local samples = { tostring(value.text) }
        local fmt = picker.precision or "%d"
        for _, v in ipairs({ picker.value_min, picker.value_max }) do
            if type(v) == "number" then samples[#samples + 1] = (pcall(string.format, fmt, v))
                and string.format(fmt, v) .. (picker.unit and picker.unit ~= "" and (" " .. picker.unit) or "") end
        end
        for _, v in ipairs(type(picker.value_table) == "table" and picker.value_table or {}) do
            samples[#samples + 1] = tostring(v)
        end
        for _, s in ipairs(samples) do
            if type(s) == "string" then
                local t = TextWidget:new{ text = s, face = face }
                widest = math.max(widest, t:getSize().w)
                t:free()
            end
        end
    end
    local side = target()
    local pad = picker.frame and picker.frame.padding or 0
    -- Outside each box, enough margin that the zone (frame padding, margin,
    -- box, gap) reaches 9 mm.
    local outer = math.max(0, side - pad - box_w - gap)
    local value_w = widest > 0 and widest + sheet(6) or picker.width - 2 * (box_w + gap)
    local row_w = value_w + 2 * (box_w + gap + outer)
    local center = picker.frame and picker.frame[1]
    if not center then return end
    local limit = picker._fern_max_width or math.huge
    local needs_stack = row_w > limit
    if measure then return needs_stack end
    picker._fern_steppers = true
    local dt = picker._fern_dt
    if needs_stack or (dt and dt._fern_stacked) then
        -- Stacked: the caller's width can't hold − value + at 9 mm.
        for _, b in ipairs({ up, down }) do
            b.height = math.max(side, b:getSize().h)
        end
        sign(up, "+", picker.width)
        sign(down, "\u{2212}", picker.width)
        M.stepBox(up)
        M.stepBox(down)
        local stack = center[1]
        if stack and stack.resetLayout then stack:resetLayout() end
        center.dimen = Geom:new{ w = stack:getSize().w, h = stack:getSize().h }
        picker.dimen = picker.frame:getSize()
        return
    end
    -- Across. A picker may grow up to its limit; any spare width goes to the
    -- value, so the row fills what the caller gave.
    if row_w < picker.width then
        value_w = value_w + picker.width - row_w
    else
        picker.width = row_w
    end
    up.height, down.height = box_h, box_h
    sign(up, "+", box_w)
    sign(down, "\u{2212}", box_w)
    M.stepBox(up)
    M.stepBox(down)
    -- The value keeps its slot: stock's update passes the picker's width.
    value.width = value_w
    if value.label_widget and value.label_widget.free then value.label_widget:free() end
    value:init()
    -- A number that opens a field on a tap has a line under it.
    if Fields and value.callback then
        local paint = value.paintTo
        function value:paintTo(bb, x, y)
            paint(self, bb, x, y)
            local text, size = self.label_widget:getSize(), self:getSize()
            local w = math.min(size.w, text.w)
            Fields.draw(bb, x + math.floor((size.w - w) / 2), y + math.floor((size.h + text.h) / 2) - 2, w, 4, "accent")
        end
    end
    local set = value.setText
    value.setText = function(b, text) return set(b, text, value_w) end
    local row = HorizontalGroup:new{ align = "center", HorizontalSpan:new{ width = outer }, down,
        HorizontalSpan:new{ width = gap }, value, HorizontalSpan:new{ width = gap }, up,
        HorizontalSpan:new{ width = outer } }
    local CenterContainer = require("ui/widget/container/centercontainer")
    local row_h = math.max(row:getSize().h, side - 2 * pad)
    center[1] = CenterContainer:new{ dimen = Geom:new{ w = row:getSize().w, h = row_h }, row }
    center.dimen = Geom:new{ w = row:getSize().w, h = row_h }
    picker.dimen = picker.frame:getSize()
    -- Each half of the picker is a tap zone, split at the value's edges.
    local function half(side)
        return function()
            local p, v = picker.dimen, value.dimen
            if not (p and p.x and v and v.x) then return nil end
            if side < 0 then return Geom:new{ x = p.x, y = p.y, w = v.x - p.x, h = p.h } end
            return Geom:new{ x = v.x + v.w, y = p.y, w = p.x + p.w - v.x - v.w, h = p.h }
        end
    end
    widen(down, half(-1))
    widen(up, half(1))
end
do
    -- How far a picker may grow: no limit when its caller took stock's
    -- default width (Spin, DoubleSpin); its share of the dialog inside a
    -- date and time dialog (90 % of the width over the pickers, the rest for
    -- the separators and padding); else the caller's width as given. Read
    -- before stock fills the width in.
    local building_dt = {}
    local okd, DateTime = pcall(require, "ui/widget/datetimewidget")
    if okd and type(DateTime) == "table" and type(DateTime.init) == "function" then
        local dinit = DateTime.init
        DateTime.init = function(self, ...)
            building_dt[#building_dt + 1] = self
            self._fern_stacked = false
            self._fern_pickers = {}
            local results = { pcall(dinit, self, ...) }
            self._fern_pickers = nil
            table.remove(building_dt)
            if not results[1] then error(results[2], 0) end
            return unpack(results, 2, table.maxn(results))
        end
    end
    local ok, Picker = pcall(require, "ui/widget/numberpickerwidget")
    if ok and type(Picker) == "table" and type(Picker.init) == "function" then
        local init = Picker.init
        Picker.init = function(self, ...)
            local given = rawget(self, "width")
            local dt = building_dt[#building_dt]
            if Fields and not (self.show_parent and self.show_parent._plugin_chrome) then
                self.fern_value_font = "NotoSerif-Bold.ttf"
                self.spinner_face = Fields.face(58, self.fern_value_font)
            end
            self._fern_dt = dt
            if given == nil then
                self._fern_max_width = nil
            elseif dt and type(dt.width) == "number" and (dt.nb_pickers or 0) > 0 then
                self._fern_max_width = math.floor(dt.width * 0.9 / dt.nb_pickers) - 2 * Size.padding.default
            else
                self._fern_max_width = given
            end
            return init(self, ...)
        end
    end
end
wrap("ui/widget/numberpickerwidget", function(picker)
    local dt = picker._fern_dt
    if not dt then return M.steppers(picker) end
    local pickers = dt._fern_pickers
    -- The parent takes focus ownership as each picker is added and clears
    -- its layout. Keep the button references until all widths are known.
    pickers[#pickers + 1] = { picker = picker, layout = picker.layout }
    if #pickers == dt.nb_pickers then
        for _, member in ipairs(pickers) do
            if M.steppers(member.picker, true, member.layout) then dt._fern_stacked = true end
        end
        for _, member in ipairs(pickers) do M.steppers(member.picker, false, member.layout) end
    end
end)

-- Password fields mask each character immediately. The explicit Show
-- password control still works through the native text_type toggle.
do
    local ok, InputText = pcall(require, "ui/widget/inputtext")
    if ok and type(InputText.initTextBox) == "function" then
        local init = InputText.initTextBox
        function InputText:initTextBox(text, char_added)
            if self.text_type == "password" then char_added = false end
            -- A field that a Fern window was built with keeps its paper.
            local editor = type(self.parent) == "table" and self.parent._fern_editor
            if Fields and (Fields.paper > 0 or editor) then self._fern_paper = true end
            local result
            if self._fern_paper then
                Fields.onPaper(function() result = init(self, text, char_added) end)
            else
                result = init(self, text, char_added)
            end
            local frame = self._frame_textwidget
            if frame and frame.bordersize > 0 then
                local border = math.min(frame.bordersize, math.max(1, sheet(1)))
                frame.padding = frame.padding + frame.bordersize - border
                frame.bordersize, frame.radius = border, sheet(7)
                -- Stock's own focus colors stay: the field typed in is black.
                if editor and Fields then
                    frame.background, frame.color = Fields.tone("paper"), Fields.tone("edge", true)
                elseif type(self.parent) == "table" and self.parent.fullscreen then
                    frame.radius, frame.color = sheet(5), gray("step_line", Blitbuffer.COLOR_DARK_GRAY)
                end
            end
            -- A multi-line field owns its bar. Keep its outer margin and
            -- move only the padding inside the field border on each rebuild.
            local sw = self.text_widget
            if frame and sw and sw.v_scroll_bar and sw.v_scroll_bar.enable then
                local bars = scrollBars()
                if bars and bars.push(sw, frame.padding) then frame.padding_right = 0 end
            end
            return result
        end
    end
end

-- ── Text fields ─────────────────────────────────────────────────────────
-- FernFields lays them out: title, fields, options and buttons, with the
-- buttons beside the title in landscape. Typed text, options, focus and the
-- keyboard stay stock's. An error leaves stock's one column.
local function startForm(form)
    if Fields and not form._plugin_chrome then Fields.startForm(form) end
end
local function finishForm(form)
    if not Fields or form._plugin_chrome then return end
    if form._fern_editor and form.dialog_frame then
        form.dialog_frame.background = Fields.tone("paper")
        return
    end
    local ok, err = pcall(Fields.onPaper, Fields.arrange, form)
    if not ok then
        logger.warn("Fern dialogs: form:", err)
        local rows = form.dialog_frame and form.dialog_frame[1]
        if rows and rows.resetLayout then
            rows.getSize, rows.paintTo = nil, nil
            rows:resetLayout()
        end
    end
end

do
    local ok, Multi = pcall(require, "ui/widget/multiinputdialog")
    if ok and type(Multi) == "table" and type(Multi.init) == "function" and type(Multi.addWidget) == "function" then
        local init, addWidget = Multi.init, Multi.addWidget
        function Multi:init(...)
            local result = init(self, ...)
            local framed, err = pcall(M.frame, self) -- stock makes a second frame here
            if not framed then logger.warn("Fern dialogs: form:", err) end
            finishForm(self)
            return result
        end
        function Multi:addWidget(...)
            local result = addWidget(self, ...)
            finishForm(self)
            return result
        end
    end
end

-- The compact dialog stays above the keyboard when the keyboard closes.
local InputDialog = package.loaded["ui/widget/inputdialog"]
if InputDialog and type(InputDialog.reinit) == "function" then
    local init, reinit = InputDialog.init, InputDialog.reinit
    -- InputDialog adds Save, Close, Find and navigation itself. Keep the
    -- actual buttons and their ids, including the anchor for Suggestions.
    local scroll = InputDialog._addScrollButtons
    if scroll then
        function InputDialog:_addScrollButtons(...)
            scroll(self, ...)
            if not self._fern_style then return end
            local spec = package.loaded.fern_text_page.editor(self)
            if not spec then return end
            self.title = spec.title
            self._fern_tools = {{spec.close}}
            for _, button in ipairs(spec.more) do
                self._fern_tools[#self._fern_tools+1] = {button}
            end
            spec.buttons[3].is_enter_default = true
            self.buttons = { spec.buttons }
        end
        function InputDialog:showStyleTools()
            local ui, menu = require("ui/uimanager")
            local names = { top = _("Go to beginning"), bottom = _("Go to end"), up = _("Scroll up"),
                down = _("Scroll down"), go = _("Go to line"),
                keyboard = self.keyboard_visible and _("Hide keyboard") or _("Show keyboard") }
            local buttons = {}
            for i = 2, #self._fern_tools do
                local spec = self._fern_tools[i][1]
                local button = self.button_table:getButtonById(spec.id)
                buttons[#buttons+1] = {{ text = names[spec.id] or button.text, enabled = button.enabled,
                    callback = function()
                        ui:close(menu)
                        if ui:isWidgetShown(self) then spec.callback() end
                    end }}
            end
            menu = require("ui/widget/buttondialog"):new{ title = _("More actions"), buttons = buttons, modal = true }
            ui:show(menu)
        end
    end
    function InputDialog:init(...)
        local text = Fields and package.loaded.fern_text_page
        if text and self.fullscreen and self.add_nav_bar and self.title == _("Edit book-specific style tweak") then
            self._fern_style = true
            self.title = _("Book style tweak")
        end
        if text and self.old_hyph_lowercase and not self._fern_hyphenate then
            local spec = text.editor(self)
            if spec and spec.validate then
                self._fern_hyphenate = true
                local save = spec.buttons[#spec.buttons]
                local apply = save.callback
                save.callback = function(...)
                    local err = spec.validate(self:getInputText())
                    if err then return Fields.fail(self, err) end
                    return apply(...)
                end
                self.title, self.buttons = spec.title, {spec.buttons}
            end
        end
        startForm(self)
        local result
        if self._fern_header then
            -- Stock takes the height of one column from the field. With the
            -- keyboard left out of that sum, the field keeps its line.
            local visible = self.keyboard_visible
            self.keyboard_visible = false
            result = init(self, ...)
            visible = visible and not self.readonly
            self.keyboard_visible = visible
            local keyboard = visible and self._input_widget:getKeyboardDimen()
            if keyboard then self[1].dimen.h = self.screen_height - keyboard.h end
        else
            result = init(self, ...)
        end
        if not self.fields then finishForm(self) end
        self._fern_input_height = nil
        local input = self._input_widget
        if not (self.fullscreen or self.use_available_height) and input and input.keyboard then
            local keyboard = input:getKeyboardDimen()
            local outer = self[1]
            if keyboard and keyboard.h > 0 and keyboard.w == self.screen_width and outer and outer.dimen then
                local height = self.screen_height - keyboard.h
                if height >= self.dialog_frame:getSize().h then
                    self._fern_input_height = height
                    outer.dimen.h = height
                end
            end
        end
        return result
    end

    if type(InputDialog.addWidget) == "function" then
        local addWidget = InputDialog.addWidget
        function InputDialog:addWidget(...)
            local result = addWidget(self, ...)
            -- The keyboard fit check already measured the group before callers added options.
            if self.vgroup and self.vgroup.resetLayout then self.vgroup:resetLayout() end
            finishForm(self)
            return result
        end
    end

    function InputDialog:reinit(...)
        if not self._fern_input_height or not self.dialog_frame.dimen
            or self.screen_width ~= Screen:getWidth() or self.screen_height ~= Screen:getHeight() then
            return reinit(self, ...)
        end
        local dialog = self
        local old = self.dialog_frame.dimen:copy()
        local function coverKeyboard(region)
            local height = dialog._fern_input_height
            if dialog:isKeyboardVisible() then
                return region:combine(Geom:new{ x = 0, y = height, w = dialog.screen_width,
                    h = dialog.screen_height - height })
            end
            return region
        end
        old = coverKeyboard(old)
        local ui = require("ui/uimanager")
        local dirty = ui.setDirty
        function ui:setDirty(widget, mode, ...)
            if widget == "all" and mode == "flashui" and dialog._fern_input_height then
                local frame = dialog.dialog_frame:getSize()
                local region = Geom:new{
                    x = math.floor((dialog.screen_width - frame.w) / 2),
                    y = math.floor((dialog._fern_input_height - frame.h) / 2),
                    w = frame.w, h = frame.h,
                }
                return dirty(self, nil, "ui", old:combine(coverKeyboard(region)))
            end
            return dirty(self, widget, mode, ...)
        end
        local ok, result = pcall(reinit, self, ...)
        ui.setDirty = dirty
        if not ok then error(result, 0) end
        return result
    end
end

-- A held globe key opens the list of layouts, also with several in use: with
-- few of them stock does so by itself, so it is told of none.
function M.globe(key)
    local hold = key.hold_callback
    if not hold or key._fern_globe then return end
    key._fern_globe = true
    function key.hold_callback(...)
        local chars = key.key_chars
        key.key_chars = {}
        local results = { pcall(hold, ...) }
        key.key_chars = chars
        if not results[1] then error(results[2], 0) end
        return unpack(results, 2)
    end
end

-- Square, borderless native keys keep their positions and hit targets.
do
    local ok, Keyboard = pcall(require, "ui/widget/virtualkeyboard")
    if ok and type(Keyboard.addKeys) == "function" then
        local addKeys = Keyboard.addKeys
        local function styleKeys(self, is_popup)
            local board = self[1] and self[1][1]
            if board then board.background = Blitbuffer.COLOR_WHITE end
            for _, row in ipairs(self.layout or {}) do
                for _, key in ipairs(row) do
                    local frame = key[1]
                    if frame then
                        frame.radius, frame.bordersize = 0, 0
                        -- Stock puts this release handler only on the original
                        -- key. Bold labels already tint every other key.
                        local held = is_popup and key._keyOrigHoldPanHandler
                        if key.bold or key.icon or held then
                            local tint = held and key.bold and "step_line" or "pair"
                            frame.background = gray(tint, Blitbuffer.COLOR_WHITE)
                        end
                        if Fields and self.utf8mode_keys and self.utf8mode_keys[key.label] then M.globe(key) end
                        if self.symbolmode_keys and self.symbolmode_keys[key.label] then
                            local label = frame[1] and frame[1][1]
                            if label and label.setText then
                                label:setText(self.symbolmode and "ABC" or "123")
                                frame.background = gray("pair", Blitbuffer.COLOR_WHITE)
                            end
                        end
                    end
                end
            end
        end
        function Keyboard:addKeys(...)
            local result = addKeys(self, ...)
            styleKeys(self)
            return result
        end

        -- The popup builds its own keys. Find its class once, before any
        -- typing. Stock positions it and guards the first release at an edge.
        local function classIn(fn, name)
            if type(fn) ~= "function" then return end
            for i = 1, math.huge do
                local k, value = debug.getupvalue(fn, i)
                if not k then break end
                if k == name and type(value) == "table" then return value end
            end
        end
        local Key = classIn(addKeys, "VirtualKey")
        local Popup = Key and classIn(Key.init, "VirtualKeyPopup")
        if Popup and type(Popup.init) == "function" then
            local init = Popup.init
            function Popup:init(...)
                local result = init(self, ...)
                styleKeys(self, true)
                return result
            end
        end
    end
end

-- The held globe key's list: the layouts in use, the active one first and checked,
-- then every other layout behind "More layouts". A tap switches, as stock's
-- "Switch to layout" does. Without FernFields, stock's own dialog opens.
do
    local ok, Chooser = pcall(require, "ui/widget/keyboardlayoutdialog")
    if ok and type(Chooser) == "table" and Fields then
        local new = Chooser.new
        local function layouts(parent, state)
            local known = parent.keyboard.lang_to_keyboard_layout
            state.force_current_layout = true
            local current = parent.keyboard:getKeyboardLayout()
            state.force_current_layout = false
            local used, others, seen = {}, {}, {}
            local function add(id)
                if id and known[id] and not seen[id] then
                    seen[id] = true
                    used[#used + 1] = id
                end
            end
            add(current)
            for _i, id in ipairs(G_reader_settings:readSetting("keyboard_layouts", {})) do add(id) end
            add(G_reader_settings:readSetting("keyboard_layout_default"))
            for id in require("ffi/util").orderedPairs(known) do
                if not seen[id] then others[#others + 1] = id end
            end
            return used, others, current
        end
        local function list(parent, state, all)
            local UIManager = require("ui/uimanager")
            local Language = require("ui/language")
            local used, others, current = layouts(parent, state)
            local dialog, buttons = nil, {}
            for _i, id in ipairs(all and others or used) do
                buttons[#buttons + 1] = { {
                    text = Language:getLanguageName(id),
                    checked_func = id == current and function() return true end or nil,
                    callback = function()
                        UIManager:close(dialog)
                        if id ~= current then parent.keyboard:setKeyboardLayout(id) end
                    end,
                } }
            end
            if not all and #others > 0 then
                buttons[#buttons + 1] = { { text = _("More layouts"), callback = function()
                    UIManager:close(dialog)
                    parent.keyboard_layout_dialog = list(parent, state, true)
                    UIManager:show(parent.keyboard_layout_dialog)
                end } }
            end
            dialog = require("ui/widget/buttondialog"):new{
                title = all and _("More layouts") or _("Keyboard layout"), buttons = buttons,
                modal = true, -- the keyboard under it is
                stop_events_propagation = true, -- a second hold on the key opens no second list
            }
            if not all and #others > 0 then
                local rows = dialog._fern_table.buttons_layout
                rows[#rows][1]._fern_opens = true
                dialog.movable[1].stale = true
            end
            local board, outer = parent.keyboard.dimen, dialog[1]
            local above = board and Screen:getHeight() - board.h
            if above and dialog.movable:getSize().h <= above then outer.dimen.h = above end
            return dialog
        end
        function Chooser:new(o)
            local done, dialog = pcall(function() return list(o.parent, o.keyboard_state) end)
            if done then return dialog end
            logger.warn("Fern dialogs: keyboard layouts:", dialog)
            return new(self, o)
        end
    end
end

-- The frontlight dialog's − and + and the skim dialog's −10 −1 +1 +10 take
-- the same step box (CS3: one control per role). Labels use the minus sign.
wrap("ui/widget/frontlightwidget", function(self)
    M.frame(self)
    for _, name in ipairs({ "fl_minus", "fl_plus", "nl_minus", "nl_plus" }) do M.stepBox(self[name]) end
end)
do
    local ok, Button = pcall(require, "ui/widget/button")
    local ok_s, Skim = pcall(require, "ui/widget/skimtowidget")
    if ok and ok_s and type(Skim) == "table" and type(Skim.init) == "function" then
        local STEP = { ["-1"] = "\u{2212}1", ["-10"] = "\u{2212}10", ["+1"] = "+1", ["+10"] = "+10" }
        local init = Skim.init
        Skim.init = function(self, ...)
            local result = init(self, ...)
            pcall(function()
                local function walk(w, depth)
                    if type(w) ~= "table" or depth > 10 then return end
                    if getmetatable(w) and w.frame and type(w.text) == "string" and STEP[w.text]
                            and w.setText and w.init == Button.init then
                        if w.text ~= STEP[w.text] then w:setText(STEP[w.text], w.width) end
                        M.stepBox(w)
                        return
                    end
                    for i = 1, #w do walk(w[i], depth + 1) end
                end
                walk(self, 0)
            end)
            return result
        end
    end
end

-- The book-information cover (stock opens it with no title bar) shows the ×
-- of every other image view: its title bar, with no "Viewing image" title.
-- Only that cover: other image views without a title bar (a picture in a
-- book, an image file, the screenshot preview, the archive and OPDS
-- viewers) chose to be full-bleed and stay so.
local covers = 0
do
    local ok, BookInfo = pcall(require, "apps/filemanager/filemanagerbookinfo")
    if ok and type(BookInfo) == "table" and type(BookInfo.onShowBookCover) == "function" then
        local show = BookInfo.onShowBookCover
        BookInfo.onShowBookCover = function(self, ...)
            covers = covers + 1
            local results = { pcall(show, self, ...) }
            covers = covers - 1
            if not results[1] then error(results[2], 0) end
            return unpack(results, 2, table.maxn(results))
        end
    end
end
do
    local ok, ImageViewer = pcall(require, "ui/widget/imageviewer")
    if ok and type(ImageViewer) == "table" and ImageViewer.init then
        local init = ImageViewer.init
        ImageViewer.init = function(self, ...)
            if covers > 0 and rawget(self, "with_title_bar") == false and not self._fern_titled
                    and not self._plugin_chrome then
                self._fern_titled = true
                self.with_title_bar = true
                if rawget(self, "title_text") == nil then self.title_text = "" end
            end
            self._fern_white = true
            return during(init, "build", self, ...)
        end
    end
end


-- The Wi-Fi network list (S38), look only (Wi-Fi is protected): the popup
-- frame and shadow, the popup family's header ("Wi-Fi networks", left, sans
-- bold) with the one × (it closes the list as a tap outside does, through
-- the same UIManager:close, so stock's onCloseWidget runs unchanged), white
-- rows with the shared row rule instead of the gray zebra, and rows at
-- least 9 mm tall (UT1). The header's height comes out of the list's, so
-- the window keeps stock's height. Taps, connect, edit, disconnect, the
-- page progress bar and its refresh stay stock's.
local function styleNetworkRow(item)
    local box = item[1]
    if type(box) ~= "table" or not item._fern_wifi_rule then return end
    local rule, rule_h = item._fern_wifi_rule, item._fern_wifi_rule_h
    box.background = Blitbuffer.COLOR_WHITE
    if item._fern_wifi_last or box._fern_rule then return end
    box._fern_rule = true
    local paint = box.paintTo
    box.paintTo = function(f, bb, x, y)
        paint(f, bb, x, y)
        local size = f:getSize()
        bb:paintRect(x, y + size.h - rule_h, size.w, rule_h, rule)
    end
end

function M.networkList(setting)
    if setting._plugin_chrome or setting._fern_network then return end
    local popup_frame = setting.popup
    local column = popup_frame and popup_frame[1]
    if type(column) ~= "table" then return end
    setting._fern_network = true
    local list
    for i = 1, #column do
        if type(column[i]) == "table" and type(column[i].items) == "table" then list = column[i] end
    end
    local Popup = popup()
    local rule = gray("row_line", Blitbuffer.COLOR_GRAY)
    local rule_h = math.max(1, math.floor(unit(0.5)))
    if Popup and Popup.rowRule then
        local okr, r = pcall(Popup.rowRule)
        if okr and type(r) == "table" then rule, rule_h = r.color or rule, r.h or rule_h end
    end
    for i, item in ipairs(list and list.items or {}) do
        item._fern_wifi_rule = rule
        item._fern_wifi_rule_h = rule_h
        item._fern_wifi_last = i == #list.items
        styleNetworkRow(item)
    end
    -- The page bar: nothing on a single page (it was a full gray band under
    -- the header); on more pages a thin muted progress line in its slot.
    local bar = setting.pagination
    if type(bar) == "table" and bar.paintTo and list then
        local muted = gray("muted", Blitbuffer.COLOR_DARK_GRAY)
        bar.paintTo = function(b, bb, x, y)
            b.dimen = b:getSize()
            b.dimen.x, b.dimen.y = x, y
            if (list.pages or 1) <= 1 then return end
            local line_h = math.max(1, 2 * rule_h)
            local ly = y + math.floor((b.dimen.h - line_h) / 2)
            bb:paintRect(x, ly, b.dimen.w, line_h, rule)
            bb:paintRect(x, ly, math.ceil(b.dimen.w * (b.progress or 0)), line_h, muted)
        end
    end
    -- The header, from the shared metrics.
    local okg, gettext = pcall(require, "gettext")
    local TextWidget = require("ui/widget/textwidget")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local LeftContainer = require("ui/widget/container/leftcontainer")
    local OverlapGroup = require("ui/widget/overlapgroup")
    local RightContainer = require("ui/widget/container/rightcontainer")
    local LineWidget = require("ui/widget/linewidget")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local okh, h = pcall(function() return Popup and Popup.headerMetrics and Popup.headerMetrics() end)
    if not okh or type(h) ~= "table" then h = nil end
    local pad = h and h.pad or unit(15)
    local size, _, makeButton = closeParts({ onClose = function()
        local UIManager = require("ui/uimanager")
        UIManager:close(setting)
    end })
    local width = setting.width
    local title = TextWidget:new{
        text = okg and gettext("Wi-Fi networks") or "Wi-Fi networks",
        face = h and h.title_face or headerFace(), bold = h == nil,
        max_width = width - pad - size,
    }
    local row_h = math.max(h and h.min_h or 0, title:getSize().h, size)
    local dimen = Geom:new{ w = width, h = row_h }
    local header = VerticalGroup:new{
        align = "left",
        OverlapGroup:new{
            dimen = dimen,
            LeftContainer:new{ dimen = dimen, HorizontalGroup:new{ HorizontalSpan:new{ width = pad }, title } },
            RightContainer:new{ dimen = dimen, makeButton(row_h) },
        },
        LineWidget:new{ dimen = Geom:new{ w = width, h = h and h.rule_h or math.max(1, unit(1)) },
            background = h and h.rule or headRule() },
    }
    table.insert(column, 1, header)
    -- Keep the window's height: the list gives up the header's.
    if list and list.height then
        list.height = math.max(1, list.height - header:getSize().h)
        if list.init then
            pcall(list.init, list)
        end
    end
    if column.resetLayout then column:resetLayout() end
    style(popup_frame, setting[1], 1, frameStyle())
end
do
    local ok, NetworkSetting = pcall(require, "ui/widget/networksetting")
    if ok and type(NetworkSetting) == "table" and type(NetworkSetting.init) == "function" then
        -- Rows at least 9 mm tall: NetworkItem is local to the stock file,
        -- reached through NetworkSetting.init's upvalue.
        local init = NetworkSetting.init
        local i = 1
        while debug.getupvalue(init, i) do
            local name, value = debug.getupvalue(init, i)
            if name == "NetworkItem" and type(value) == "table" and type(value.height) == "number" then
                value.height = math.max(value.height, target())
                local rowInit = value.init
                function value:init(...)
                    local result = rowInit(self, ...)
                    styleNetworkRow(self)
                    return result
                end
                break
            end
            i = i + 1
        end
        NetworkSetting.init = function(self, ...)
            local result = init(self, ...)
            local done, err = pcall(M.networkList, self)
            if not done then logger.warn("Fern dialogs: Wi-Fi list:", err) end
            return result
        end
    end
end

package.loaded.fern_dialogs_shared = M
return M
