--[[--
Audiobookshelf: the panel's rows, and the screens for libraries, items, downloads and sign-in.

The lists cover the screen and stay open below what a tap opens, so Back returns to the same place.
They, the item's window, the questions and the notices are drawn with Fern's window, and a request
shows Fern's wait card. Without Fern's patches KOReader's own widgets stand in for them.

@module absbrowse
--]]

local _ = require("audiobook_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local logger = require("logger")
local Screen = require("device").screen

local ABSBrowse = {}
local floor, max, min = math.floor, math.max, math.min

-- As in main.lua: the plugin also runs without Fern's patches.
local function fernModule(name)
    local key = "fern_" .. name:lower()
    if package.loaded[key] then return package.loaded[key] end
    local ok, module = pcall(function()
        return dofile(require("datastorage"):getDataDir() .. "/patches/Fern" .. name .. ".lua")
    end)
    if ok and type(module) == "table" then return module end
end

local function load(plugin, name)
    local ok, module = pcall(dofile, (plugin.path and plugin.path .. "/" or "./") .. name .. ".lua")
    return ok and module or nil
end

-- What the plugin's restarts share: the items being saved, because a hidden download goes on in the
-- next book, and the open lists and item windows, which show it when one ends.
local shared = package.loaded.fern_abs or { saving = {}, views = setmetatable({}, { __mode = "k" }) }
package.loaded.fern_abs = shared

local function newCache(plugin)
    local ABSCache = load(plugin, "abscache")
    return ABSCache and ABSCache:new{ plugin_dir = plugin.path or "." }
end

-- ---------------------------------------------------------------------------
-- Notices, questions and waits
-- ---------------------------------------------------------------------------

local function tell(text, timeout)
    local W = fernModule("Window")
    if W then return W.notice{ text = text, timeout = timeout or 3 } end
    UIManager:show(InfoMessage:new{ text = text, timeout = timeout or 3 })
end

-- A problem that stays until the reader has read it.
local function warn(title, text)
    local W = fernModule("Window")
    if W then
        UIManager:show(W.frame{ title = title, icon = "book-action-warning", body = text,
            actions = { { label = _("Close"), cancel = true, id = "close" } } })
    else UIManager:show(InfoMessage:new{ text = title .. "\n\n" .. text }) end
end

local function ask(title, text, label, run)
    local W = fernModule("Window")
    if W then return W.question{ title = title, consequence = text, primary = W.primary(label, run) } end
    UIManager:show(require("ui/widget/confirmbox"):new{ text = title .. "\n" .. text, ok_text = label, ok_callback = run })
end

local function signedOut(err) return err == _("Authentication failed. Please log in again.") end

local NO_SPACE = "No space left on device" -- the system's words, which the client passes on

-- What went wrong, for the reader, and whether trying again can help.
local function trouble(err)
    local function starts(text) return err:find(text, 1, true) == 1 end
    if err and err:find(NO_SPACE, 1, true) then
        return _("There is not enough space on the Kobo. Free some, then download it again."), false
    elseif not err or starts(_("Network error: ")) then
        return _("No response from the server. Check Wi-Fi, then tap Retry."), true
    elseif signedOut(err) or err == _("Authentication failed.") then
        return _("Log out, then log in to Audiobookshelf again."), false
    elseif starts(_("Cannot open destination file: ")) or starts(_("Cannot reopen destination file: ")) then
        return _("The Kobo could not save the file."), false
    end
    local code = tonumber(err:match("HTTP.-(%d%d%d)")) or 0
    if code >= 500 or code == 408 or code == 429 then
        return T(_("The server has a problem (error %1). Try again later."), code), true
    elseif code == 404 then
        return _("The server could not find it. Refresh the list, or check the server URL."), false
    elseif code >= 400 then return T(_("The server refused it (error %1)."), code), false end
    return err, true
end

-- The book or Home the request was made from. Its answer opens nothing once that one closed.
local function opened(plugin)
    local ui = plugin.ui
    local document, shown = ui and ui.document, ui and UIManager:isWidgetShown(ui)
    return function()
        return plugin.ui == ui and (ui and ui.document) == document and (not shown or UIManager:isWidgetShown(ui))
    end
end

-- The wait card of one job: { kind, title, detail }. Returns show(state, o), which draws it as
-- "waiting", "failed" (o.title, o.err, o.retry, o.close) or "complete" (o.result), or takes it away.
-- Retry shows only where trying again can help.
local function wait(job)
    local Wait = fernModule("Wait")
    if Wait then
        return function(state, o)
            o = o or {}
            job.current, job.total = o.current or job.current, o.total or job.total
            -- Hidden, it says that it is done as Fern's other downloads do, over whatever is open by now.
            if state == "complete" and job.hidden then
                Wait.show(job, "closed")
                local Sign = package.loaded.kobo_status_sign
                if Sign and Sign.show then return Sign.show{ kind = "download", detail = job.detail } end
                return tell(o.result)
            end
            job.failure, job.result, job.help, job.retry = o.title, o.result, nil, false
            if state == "failed" then
                job.help, job.retry = trouble(o.err)
                job.retry = job.retry and o.retry ~= nil
            end
            Wait.show(job, state, function(id) if o[id] then o[id]() end end)
        end
    end
    local busy
    return function(state, o)
        if busy then UIManager:close(busy); busy = nil end
        if state == "waiting" then
            local text = job.title .. (job.detail and "\n" .. job.detail or "")
            if o and o.total then text = text .. "\n" .. o.current .. " / " .. o.total end
            busy = InfoMessage:new{ text = text }
            UIManager:show(busy)
        elseif state == "failed" then
            local help, again = trouble(o.err)
            local text = o.title .. "\n" .. help
            UIManager:show(again and require("ui/widget/confirmbox"):new{ text = text, ok_text = _("Retry"),
                ok_callback = o.retry, cancel_callback = o.close } or InfoMessage:new{ text = text })
        elseif state == "complete" then UIManager:show(InfoMessage:new{ text = o.result, timeout = 3 }) end
    end
end

-- Ask the server behind a wait card. The request blocks, so it starts once the card is drawn.
-- answer(err) may take a failure for itself by returning true.
local function request(plugin, job, failure, work, done, answer)
    local alive = opened(plugin)
    local function run()
        local show = wait{ kind = job.kind, title = job.title }
        show("waiting")
        UIManager:scheduleIn(0.1, function()
            if not alive() then return show("closed") end
            local value, err = work()
            if value then
                show("closed")
                return done(value)
            end
            logger.warn("ABSBrowse:", job.kind, err)
            if answer and answer(err) then return show("closed") end
            show("failed", { title = failure, err = err, retry = run })
        end)
    end
    run()
end

-- ---------------------------------------------------------------------------
-- Lists
-- ---------------------------------------------------------------------------

local function points(px) return max(8, floor(px * 100 / Screen:scaleBySize(100) + 0.5)) end

-- The plugin's open lists, the first one opened below, and in "menu" the panel page they came from.
local function lists(plugin)
    plugin._abs_lists = plugin._abs_lists or {}
    return plugin._abs_lists
end

function ABSBrowse._closeLists(plugin)
    local open = lists(plugin)
    plugin._abs_lists = nil
    for i = #open, 1, -1 do open[i]:close() end
    if open.menu then open.menu:updateItems() end
    return open.menu
end

-- Whatever shows once something changed: the list on top, or the panel page.
local function refreshTop(plugin)
    local open = lists(plugin)
    if open[#open] then open[#open]:refresh()
    elseif open.menu then
        open.menu:updateItems()
        open.menu = nil
    end
end

-- An item was saved or deleted. Every open list and item window shows it.
local function itemsChanged(plugin)
    for view in pairs(shared.views) do view:reload() end
    if #lists(plugin) == 0 then refreshTop(plugin) end
end

-- Remember an open list. The index may have been written by a download of another book.
local function keep(view, s, open)
    open[#open + 1], shared.views[view] = view, true
    function view:reload()
        if s.cache then s.cache:_loadIndex() end
        if open[#open] == view then view:refresh() end
    end
end

local HEAD, FOOT = 143, 127

local function draw(view)
    local s, w, h = view.spec, Screen:getWidth(), Screen:getHeight()
    local Text = require("ui/widget/textwidget")
    local Font = require("ui/font")
    local ink = (debug.getinfo(view.W.frame, "S").source:match("^@(.*/)") or "./") .. "kobo-menu-icons/ink/"
    local function line(text, size, x, y, width, o) -- one line; a longer one ends in "…"
        local label = Text:new{ text = text, face = Font:getFace(o.face or "cfont", points(size)), max_width = width,
            fgcolor = view:color(o.fg or "ink") }
        local size_ = label:getSize()
        view:place(label, o.right and x + width - size_.w or o.center and x + (width - size_.w) / 2 or x, y - size_.h / 2)
        return size_.w
    end
    view:rect(0, 0, w, h, "paper")

    line("←", 46, 20, HEAD / 2, 96, { center = true })
    view:target("back", 20, 22, 96, 96, function() view:onBack() end)
    line(s.title, 54, 136, s.sub and 52 or HEAD / 2, w - 276, { face = "NotoSerif-Bold.ttf" })
    if s.sub then line(s.sub, 31, 136, 108, w - 276, { fg = "muted" }) end
    view:icon("x", 48, w - 96, 46, "ink")
    view:target("close", w - 120, 22, 96, 96, function() ABSBrowse._closeLists(s.plugin) end)
    view:rect(0, HEAD - 3, w, 3, "line")

    local items, buttons = s.items(), s.buttons and s.buttons() or {}
    local tall = s.tall or 109
    local each = max(1, floor((h - HEAD - FOOT) / tall))
    local before, after = 0, 0 -- pages of the server's other parts
    if s.parts then before, after = s.parts(each) end
    local pages = max(1, math.ceil(#items / each))
    view.page = max(1, min(pages, view.page or 1))
    local total = before + pages + after

    local y = HEAD
    for i = (view.page - 1) * each + 1, min(#items, view.page * each) do
        local row = s.row(items[i])
        local left, right = 52, w - 52
        if row.icon then
            view:icon(ink .. row.icon .. ".svg", 48, left, y + (tall - 51) / 2, "accent")
            left = left + 74
        end
        if row.arrow then
            view:icon(ink .. "arrow.svg", 34, right - 34, y + (tall - 37) / 2, "muted")
            right = right - 46
        end
        if row.tick then
            view:icon(ink .. "check.svg", 44, right - 44, y + (tall - 47) / 2, "accent")
            right = right - 58
        end
        if row.count then right = right - 24 - line(tostring(row.count), 33, right - 160, y + (tall - 3) / 2, 160, { fg = "muted", right = true }) end
        local middle = y + (tall - 3) / 2
        line(row.text, 38, left, row.sub and row.sub ~= "" and middle - 23 or middle, right - left - 24, {})
        if row.sub and row.sub ~= "" then
            -- A long author is shortened, never the length after it.
            local room, author, length = right - left - 24, row.author, row.length
            if author and length and view:textWidth(row.sub, 31) > room then
                length = " · " .. length
                local used = line(author, 31, left, middle + 27, room - view:textWidth(length, 31), { fg = "muted" })
                line(length, 31, left + used, middle + 27, room, { fg = "muted" })
            else line(row.sub, 31, left, middle + 27, room, { fg = "muted" }) end
        end
        if i < #items and i < view.page * each then view:rect(44, y + tall - 3, w - 88, 3, "rule") end
        view:target("row:" .. i, 44, y, w - 88, tall, row.run, true, row.hold)
        y = y + tall
    end

    if #items == 0 then
        local e = s.empty()
        local middle = HEAD + (h - HEAD - (#buttons > 0 and FOOT or 0)) / 2
        view:icon(ink .. e.icon .. ".svg", 96, (w - 96) / 2, middle - 126, "accent")
        line(e.title, 48, 60, middle + 24, w - 120, { face = "NotoSerif-Bold.ttf", center = true })
        if e.text then
            local box = view:box(e.text, 38, w - 200, { align = "center", fg = "muted" })
            view:place(box, 100, middle + 64)
        end
    end

    if #buttons == 0 and total == 1 then return w, h end
    view:rect(0, h - FOOT, w, 3, "line")
    local x = 30
    for _i, b in ipairs(buttons) do
        local label = Text:new{ text = b.label, face = Font:getFace(b.primary and "tfont" or "cfont", points(35)),
            fgcolor = view:color(b.primary and "white" or "ink") }
        local width = label:getSize().w + 58
        view:rect(x, h - 108, width, 92, b.primary and "fill" or "edge", 18, not b.primary and 3 or nil)
        view:place(label, x + 29, h - 62 - label:getSize().h / 2)
        view:target(b.id, x, h - 108, width, 92, b.run)
        x = x + width + 18
    end
    if total > 1 then
        local at = before + view.page
        local left = #buttons > 0 and w - 30 - 330 or floor(w / 2) - 165
        line(at .. " / " .. total, 33, left + 96, h - 62, 138, { fg = "muted", center = true })
        for i, id in ipairs({ "prev", "next" }) do
            local step = i == 1 and -1 or 1
            local active = at + step >= 1 and at + step <= total
            local px = i == 1 and left or left + 234
            line(i == 1 and "←" or "→", 46, px, h - 62, 96, { center = true, fg = active and "muted" or "disabled" })
            view:target(id, px, h - 110, 96, 96, function()
                local to = view.page + step
                if to < 1 or to > pages then return s.turn(step) end
                view.page = to
                view:refresh()
            end, active)
        end
    end
    return w, h
end

--- Open a list over the whole screen.
-- @param s table  plugin, cache, title, sub, items(), row(item) with { text, sub, author, length, count, icon, arrow, tick, run,
--   hold }, empty() with { icon, title, text }, buttons() with { id, label, primary, run }, tall. For a list
--   the server sends in parts: parts(rows a page) returns the pages before and after this one, and
--   turn(-1 or 1) asks for the next part.
local function openList(s)
    local W = fernModule("Window")
    local open = lists(s.plugin)
    if not W then
        -- KOReader's menu, built again whenever something changed. The buttons come first, as rows.
        local view = { spec = s }
        local function items()
            local list = {}
            for _i, b in ipairs(s.buttons and s.buttons() or {}) do list[#list + 1] = { text = b.label, callback = b.run } end
            local found = s.items()
            local before, after = 0, 0
            if s.parts then before, after = s.parts(100) end
            if before > 0 then list[#list + 1] = { text = _("← Previous page"), callback = function() s.turn(-1) end } end
            for _i, item in ipairs(found) do
                local row = s.row(item)
                list[#list + 1] = { text = row.text .. (row.tick and " ✓" or ""), mandatory = row.sub, callback = row.run, hold_run = row.hold }
            end
            if #found == 0 then list[#list + 1] = { text = s.empty().title } end
            if after > 0 then list[#list + 1] = { text = _("Next page →"), callback = function() s.turn(1) end } end
            return list
        end
        local menu
        menu = require("ui/widget/menu"):new{ title = s.title, item_table = items(), is_borderless = true,
            width = Screen:getWidth(), height = Screen:getHeight(), close_callback = function() view:close() end }
        function menu:onMenuHold(item) if item.hold_run then item.hold_run() end; return true end
        function view:refresh() menu:switchItemTable(s.title, items()) end
        function view:close()
            for i = #open, 1, -1 do if open[i] == view then table.remove(open, i) end end
            UIManager:close(menu)
            if s.plugin._abs_lists == open then refreshTop(s.plugin) end
        end
        keep(view, s, open)
        UIManager:show(menu)
        return view
    end

    local group = require("device").input.group
    local view = W._row(function() return Screen:getWidth(), Screen:getHeight() end)
    view.W, view.spec, view.build = W, s, draw
    view.covers_fullscreen, view.covers_header = true, true
    view.key_events = { Back = {{ group.Back }}, Next = {{ "Tab" }, { "Right" }, { "Down" }},
        Previous = {{ "Shift", "Tab" }, { "Left" }, { "Up" }}, Activate = {{ "Press" }, { "Enter" }} }
    if group.PgFwd then view.key_events.PageForward = {{ group.PgFwd }} end
    if group.PgBack then view.key_events.PageBack = {{ group.PgBack }} end
    function view:onBack() return self:close() end
    function view:onPageForward() return self:activate("next") end
    function view:onPageBack() return self:activate("prev") end
    function view:onSetDimensions() self:refresh() end
    local tap = view.onGesture
    function view:onGesture(ev)
        if ev.ges ~= "swipe" then tap(self, ev)
        elseif ev.direction == "west" then self:activate("next")
        elseif ev.direction == "east" then self:activate("prev") end
        return true
    end
    local close = view.onCloseWidget
    function view:onCloseWidget()
        if self.closed then return end
        close(self)
        UIManager:setDirty(nil, "ui", self.dimen)
        for i = #open, 1, -1 do if open[i] == self then table.remove(open, i) end end
        -- The list below shows again. A download or a deletion may have changed its marks.
        if s.plugin._abs_lists == open then refreshTop(s.plugin) end
    end
    view:layout()
    keep(view, s, open)
    UIManager:show(view)
    return view
end

-- The lists belong to one user of one server. Another sign-in starts without them.
local function forget(plugin)
    plugin._abs_page_cache, plugin._abs_all_items = nil, nil
    plugin:setSetting("abs_browse_library_id", "")
    plugin:setSetting("abs_browse_page", "0")
end

-- ---------------------------------------------------------------------------
-- Main menu builder
-- ---------------------------------------------------------------------------

--[[--
Build the Audiobookshelf submenu for addToMainMenu().
This is a factory function called each time the menu opens (sub_item_table_func).
@param plugin Audiobook instance
@return table  Menu item array
--]]
function ABSBrowse.buildMainMenu(plugin)
    local menu = {}

    local is_logged_in = plugin:getSetting("abs_api_token", "") ~= ""
    local cache = newCache(plugin)

    -- ── Server status / settings ──
    table.insert(menu, {
        text_func = function()
            local server_url = plugin:getSetting("abs_server_url", "")
            if not server_url or server_url == "" then
                return _("Server: not configured")
            end
            if plugin:getSetting("abs_api_token", "") ~= "" then
                return T(_("Server: %1 (connected)"), server_url)
            else
                return T(_("Server: %1 (not logged in)"), server_url)
            end
        end,
        keep_menu_open = true,
        callback = function(touchmenu_instance)
            ABSBrowse._showServerSettings(plugin, touchmenu_instance)
        end,
    })

    -- ── Sync now ──
    if is_logged_in and cache and cache:count() > 0 then
        table.insert(menu, {
            text = _("Sync progress now"),
            keep_menu_open = true,
            callback = function()
                ABSBrowse._manualSync(plugin)
            end,
        })
    end

    -- ── Log in ──
    if not is_logged_in then
        table.insert(menu, {
            text = _("Log in…"),
            enabled_func = function()
                return plugin:getSetting("abs_server_url", "") ~= ""
            end,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                ABSBrowse._showLoginDialog(plugin, touchmenu_instance)
            end,
        })
    end

    -- ── Browse libraries ──
    if is_logged_in then
        table.insert(menu, {
            text = _("Browse libraries…"),
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                ABSBrowse._browseLibraries(plugin, cache, touchmenu_instance)
            end,
        })
    end

    -- ── Downloaded items ──
    table.insert(menu, {
        text_func = function()
            local n = cache and cache:count() or 0
            if n == 0 then
                return _("Downloaded items (none)")
            end
            return T(_("Downloaded items (%1)"), n)
        end,
        enabled_func = function()
            return cache and cache:count() > 0
        end,
        keep_menu_open = true,
        callback = function(touchmenu_instance)
            ABSBrowse._showDownloadedItems(plugin, cache, touchmenu_instance)
        end,
    })

    -- ── Continue listening ──
    table.insert(menu, {
        text = _("Continue listening"),
        enabled_func = function()
            local lid = plugin:getSetting("abs_last_item_id", "")
            return lid ~= "" and cache and cache:isDownloaded(lid)
        end,
        callback = function(touchmenu_instance)
            if touchmenu_instance then touchmenu_instance:closeMenu() end
            local lid = plugin:getSetting("abs_last_item_id", "")
            if lid ~= "" then
                ABSBrowse._playCachedItem(plugin, cache, lid)
            end
        end,
    })

    -- ── Log out ──
    if is_logged_in then
        table.insert(menu, {
            text = _("Log out"),
            keep_menu_open = true,
            callback = function()
                -- The user's id stays: a position recorded from now on waits for that user (abssync.lua).
                plugin:setSetting("abs_api_token", "")
                forget(plugin)
                tell(_("Logged out from Audiobookshelf."), 2)
            end,
        })
    end

    -- ── Cache info ──
    if cache then
        table.insert(menu, {
            text_func = function()
                local size = cache:getTotalSize()
                return T(_("Cache size: %1"), cache:formatSize(size))
            end,
            enabled = false,
        })
    end

    return menu
end

-- ---------------------------------------------------------------------------
-- Server address and login
-- ---------------------------------------------------------------------------

local function address(text) return (text:gsub("^%s+", ""):gsub("[/%s]+$", "")) end

function ABSBrowse._showServerSettings(plugin, touchmenu_instance)
    local dialog
    dialog = require("ui/widget/inputdialog"):new{
        title = _("Server URL"),
        input = plugin:getSetting("abs_server_url", ""),
        input_hint = "http://192.168.1.100:13378",
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Save"), is_enter_default = true, callback = function()
                local url = address(dialog:getInputText())
                -- The sign-in belongs to the former server and never goes to another one.
                if url ~= address(plugin:getSetting("abs_server_url", "") or "") then
                    plugin:setSetting("abs_api_token", "")
                    plugin:setSetting("abs_user_id", "")
                    plugin:setSetting("abs_username", "")
                    forget(plugin)
                end
                plugin:setSetting("abs_server_url", url)
                UIManager:close(dialog)
                if touchmenu_instance then touchmenu_instance:updateItems() end
                tell(_("Server URL saved."), 2)
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Why a login failed, for the line below the fields.
local function loginError(err)
    if signedOut(err) then return _("Login failed: wrong name or password.") end
    if err and err:find(_("Network error: "), 1, true) == 1 then
        return _("Login failed: no response from the server. Check Wi-Fi.")
    end
    return _("Login failed: ") .. (err or _("unknown error"))
end

--- Ask for the name and the password. The form stays open until the server accepts them.
-- @param done function|nil  runs once logged in
function ABSBrowse._showLoginDialog(plugin, touchmenu_instance, done)
    local server_url = plugin:getSetting("abs_server_url", "")
    if not server_url or server_url == "" then return tell(_("Please configure the server URL first.")) end
    local ABSClient = load(plugin, "absclient")
    if not ABSClient then return tell(_("Could not load ABS client module.")) end

    local dialog, asking
    local function login()
        if asking then return end
        asking = true
        local fields = dialog:getFields()
        local alive = opened(plugin)
        local show = wait{ kind = "login", title = _("Logging in…") }
        show("waiting")
        UIManager:scheduleIn(0.1, function()
            asking = nil
            if not (alive() and UIManager:isWidgetShown(dialog)) then return show("closed") end
            local token, user, err = ABSClient:new{ server_url = server_url }:login(fields[1] or "", fields[2] or "")
            show("closed")
            if not token then
                local text, Fields = loginError(err), package.loaded.fern_fields
                if not (Fields and Fields.fail and pcall(Fields.fail, dialog, text)) then tell(text, 5) end
                return
            end
            UIManager:close(dialog)
            local id = user and user.id or ""
            if id == "" or id ~= plugin:getSetting("abs_user_id", "") then forget(plugin) end
            plugin:setSetting("abs_user_id", id, true)
            plugin:setSetting("abs_username", fields[1] or "", true)
            plugin:setSetting("abs_api_token", token)
            -- "Log in" becomes "Log out", and the libraries appear.
            if touchmenu_instance then touchmenu_instance:updateItems() end
            if done then return done() end
            tell(_("Logged in successfully."), 2)
        end)
    end
    dialog = require("ui/widget/multiinputdialog"):new{
        title = _("Audiobookshelf"),
        fields = {
            { description = _("Username"), text = "" },
            { description = _("Password"), text = "", text_type = "password" },
        },
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Log in"), is_enter_default = true, callback = login },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- ---------------------------------------------------------------------------
-- Libraries
-- ---------------------------------------------------------------------------

local function notConnected(plugin, cache)
    openList{ plugin = plugin, title = _("Libraries"), items = function() return {} end,
        empty = function()
            return { icon = "cloud", title = _("Not connected"), text = _("Log in to Audiobookshelf first.") }
        end,
        buttons = function()
            return { { id = "login", label = _("Log in"), primary = true, run = function()
                ABSBrowse._showLoginDialog(plugin, nil, function()
                    ABSBrowse._browseLibraries(plugin, cache, ABSBrowse._closeLists(plugin))
                end)
            end } }
        end }
end

function ABSBrowse._browseLibraries(plugin, cache, touchmenu_instance)
    lists(plugin).menu = touchmenu_instance
    local server_url = plugin:getSetting("abs_server_url", "")
    local token = plugin:getSetting("abs_api_token", "")
    if not server_url or server_url == "" or not token or token == "" then return notConnected(plugin, cache) end
    local ABSClient = load(plugin, "absclient")
    if not ABSClient then return tell(_("Could not load ABS client module.")) end
    cache = cache or newCache(plugin)
    if cache then cache:_loadIndex() end -- a hidden download may have ended since the panel page was built

    local client = ABSClient:new{ server_url = server_url, token = token }
    request(plugin, { kind = "abslib", title = _("Loading libraries…") }, _("Failed to load libraries."), function()
        return client:getLibraries()
    end, function(libraries)
        openList{ plugin = plugin, cache = cache, title = _("Libraries"),
            empty = function() return { icon = "headphones", title = _("No libraries found on this server.") } end,
            items = function() return libraries end,
            row = function(lib)
                local first = plugin._abs_page_cache and plugin._abs_page_cache[lib.id .. ":0"]
                return { text = lib.name or _("Unnamed Library"), icon = "headphones", arrow = true,
                    -- The server names a library's size only with its items.
                    count = first and first.total, run = function()
                        -- The remembered part, so a new visit returns to where the reader was.
                        local page = plugin:getSetting("abs_browse_library_id", "") == lib.id
                            and tonumber(plugin:getSetting("abs_browse_page", "0")) or 0
                        ABSBrowse._showLibraryItems(plugin, client, cache, lib.id, lib.name, page)
                    end }
            end }
    end, function(err)
        if not signedOut(err) then return end
        notConnected(plugin, cache)
        return true
    end)
end

-- ---------------------------------------------------------------------------
-- Items of a library
-- ---------------------------------------------------------------------------

local PART = 100 -- items the server sends at a time

local function itemRow(plugin, client, cache, item)
    local media = item.media or {}
    local meta = media.metadata or {}
    local author, length = meta.authorName or "", ABSBrowse._formatDuration(media.duration)
    if author == "" then author = nil end
    if length == "" then length = nil end
    return { text = meta.title or _("Untitled"), author = author, length = length,
        sub = author and length and author .. " · " .. length or author or length,
        tick = cache and cache:isDownloaded(item.id) or false,
        run = function() ABSBrowse._showItemDetail(plugin, client, cache, item) end }
end

function ABSBrowse._showLibraryItems(plugin, client, cache, library_id, library_name, page)
    local view, data
    -- Parts already seen are kept until the list is refreshed or the reader logs out.
    local function part(number, use)
        plugin._abs_page_cache = plugin._abs_page_cache or {}
        local key = library_id .. ":" .. number
        local function take(found)
            plugin._abs_page_cache[key] = found
            -- The library may have become shorter than the remembered part.
            if #(found.results or {}) == 0 and number > 0 then return part(0, use) end
            page, data = number, found
            plugin:setSetting("abs_browse_library_id", library_id)
            plugin:setSetting("abs_browse_page", tostring(number))
            use()
        end
        if plugin._abs_page_cache[key] then return take(plugin._abs_page_cache[key]) end
        request(plugin, { kind = "abslib", title = _("Loading items…") }, _("Failed to load items."), function()
            return client:getLibraryItems(library_id, PART, number)
        end, take)
    end
    local function show(at)
        return function()
            view.page = at
            view:refresh()
        end
    end
    part(page or 0, function()
        view = openList{ plugin = plugin, cache = cache, title = library_name or _("Library Items"), tall = 140,
            empty = function() return { icon = "headphones", title = _("No items in this library.") } end,
            items = function() return data.results or {} end,
            row = function(item) return itemRow(plugin, client, cache, item) end,
            parts = function(each)
                local rest = max(0, (tonumber(data.total) or 0) - (page + 1) * PART)
                local full = math.ceil(PART / each)
                return page * full, floor(rest / PART) * full + math.ceil(rest % PART / each)
            end,
            turn = function(step) part(page + step, show(step > 0 and 1 or math.huge)) end,
            buttons = function()
                return {
                    { id = "search", label = _("Search"), primary = true, run = function()
                        ABSBrowse._showSearchDialog(plugin, client, cache, library_id)
                    end },
                    { id = "refresh", label = _("Refresh list"), run = function()
                        plugin._abs_page_cache, plugin._abs_all_items = nil, nil
                        part(page, show(view.page))
                    end },
                }
            end }
    end)
end

-- ---------------------------------------------------------------------------
-- Library search
-- ---------------------------------------------------------------------------

-- Fold common Latin-1 accented characters to their base letter so that
-- "José" matches a query for "jose".  Keys are the two-byte UTF-8 pairs
-- (this file is UTF-8 encoded, so "á" is the byte pair C3 A1).
local DIACRITICS = {
    ["Á"]="a", ["À"]="a", ["Â"]="a", ["Ä"]="a", ["Ã"]="a", ["Å"]="a",
    ["á"]="a", ["à"]="a", ["â"]="a", ["ä"]="a", ["ã"]="a", ["å"]="a",
    ["É"]="e", ["È"]="e", ["Ê"]="e", ["Ë"]="e",
    ["é"]="e", ["è"]="e", ["ê"]="e", ["ë"]="e",
    ["Í"]="i", ["Ì"]="i", ["Î"]="i", ["Ï"]="i",
    ["í"]="i", ["ì"]="i", ["î"]="i", ["ï"]="i",
    ["Ó"]="o", ["Ò"]="o", ["Ô"]="o", ["Ö"]="o", ["Õ"]="o",
    ["ó"]="o", ["ò"]="o", ["ô"]="o", ["ö"]="o", ["õ"]="o",
    ["Ú"]="u", ["Ù"]="u", ["Û"]="u", ["Ü"]="u",
    ["ú"]="u", ["ù"]="u", ["û"]="u", ["ü"]="u",
    ["Ñ"]="n", ["ñ"]="n", ["Ç"]="c", ["ç"]="c", ["Ý"]="y", ["ý"]="y", ["ÿ"]="y",
}

--- Lowercase and strip Latin diacritics for accent-insensitive matching.
local function fold_text(s)
    if not s or s == "" then
        return ""
    end
    s = s:lower()
    s = s:gsub("(\195[\128-\191])", DIACRITICS)
    return s
end

--- Filter and rank library items client-side (issue #65).
-- Matches title, author, or series as a case- and accent-insensitive
-- substring.  Items whose title STARTS with the query come first, so
-- searching "The" lists "The Hobbit" before "Mother Night".  Items arrive
-- sorted by title from the server, so each group stays alphabetical.
function ABSBrowse._filterLibraryItems(items, query)
    local q = fold_text(query)
    if q == "" then
        return {}
    end
    local prefix_matches, other_matches = {}, {}
    for _, item in ipairs(items) do
        local meta = item.media and item.media.metadata or {}
        local title = fold_text(meta.title)
        local author = fold_text(meta.authorName)
        local series = fold_text(meta.seriesName)
        if title:find(q, 1, true) or author:find(q, 1, true) or series:find(q, 1, true) then
            if title:sub(1, #q) == q then
                table.insert(prefix_matches, item)
            else
                table.insert(other_matches, item)
            end
        end
    end
    local out = {}
    for _, it in ipairs(prefix_matches) do table.insert(out, it) end
    for _, it in ipairs(other_matches) do table.insert(out, it) end
    return out
end

--- Search a library: fetch it whole once per session, then filter here. The server's own quick
-- search stops at 12 fuzzy matches, which hid most results on large libraries (issue #65). The
-- whole list also fills the parts the item list shows.
function ABSBrowse._runSearch(plugin, client, cache, library_id, query)
    local all = plugin._abs_all_items
    if all and all.library_id == library_id then
        return ABSBrowse._showSearchResults(plugin, client, cache, library_id, query, all.items)
    end
    request(plugin, { kind = "abssearch", title = T(_("Searching for “%1”…"), query) }, _("Search failed."), function()
        return client:getAllLibraryItems(library_id)
    end, function(data)
        local items = data.results or {}
        local total = tonumber(data.total) or 0
        if total <= 0 then total = #items end
        plugin._abs_all_items = { library_id = library_id, items = items, total = total }
        plugin._abs_page_cache = plugin._abs_page_cache or {}
        for first = 1, #items, PART do
            local slice = {}
            for i = first, min(first + PART - 1, #items) do slice[#slice + 1] = items[i] end
            plugin._abs_page_cache[library_id .. ":" .. (first - 1) / PART] = { results = slice, total = total }
        end
        ABSBrowse._showSearchResults(plugin, client, cache, library_id, query, items)
    end)
end

--- Ask what to look for.
-- @param before table|nil  the results that asked again: { query, view }. They close once a new search starts.
function ABSBrowse._showSearchDialog(plugin, client, cache, library_id, before)
    local dialog
    dialog = require("ui/widget/inputdialog"):new{
        title = _("Search"),
        input = before and before.query or "",
        input_hint = _("Title, author, or series"),
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            { text = _("Search"), is_enter_default = true, callback = function()
                local query = (dialog:getInputText() or ""):match("^%s*(.-)%s*$")
                if query == "" then return end
                UIManager:close(dialog)
                if before then before.view:close() end
                ABSBrowse._runSearch(plugin, client, cache, library_id, query)
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function ABSBrowse._showSearchResults(plugin, client, cache, library_id, query, items)
    local results = ABSBrowse._filterLibraryItems(items, query)
    local view
    view = openList{ plugin = plugin, cache = cache, title = _("Search"), sub = "“" .. query .. "”", tall = 140,
        empty = function() return { icon = "search", title = _("No results.") } end,
        items = function() return results end,
        row = function(item) return itemRow(plugin, client, cache, item) end,
        buttons = function()
            return #results == 0 and { { id = "again", label = _("Search again"), primary = true, run = function()
                ABSBrowse._showSearchDialog(plugin, client, cache, library_id, { query = query, view = view })
            end } } or {}
        end }
end

-- ---------------------------------------------------------------------------
-- One item
-- ---------------------------------------------------------------------------

-- The cover a window shows: { widget, width } at its height, or nil. Audiobook covers are often square.
-- It has the depth of Fern's covers, unless the reader turned that off.
local function coverImage(W, path, height)
    local ok, widget, width = pcall(function()
        local picture = require("ui/renderimage"):renderImageFile(path, false)
        if not picture then return end
        local wide = max(60, min(300, floor(height * picture:getWidth() / picture:getHeight())))
        local bound, fit = pcall(dofile, (debug.getinfo(W.frame, "S").source:match("^@(.*/)") or "./") .. "FernHardcoverCover.lua")
        local cover = bound and fit(picture, wide, height)
            or require("ui/widget/imagewidget"):new{ image = picture, image_disposable = false, width = wide, height = height, scale_factor = 0 }
        local free = cover.free
        function cover:free(...)
            free(self, ...)
            picture:free()
        end
        return cover, wide
    end)
    if ok and widget then return widget, width end
end

function ABSBrowse._showItemDetail(plugin, client, cache, item)
    local media = item.media or {}
    local meta = media.metadata or {}
    local title, author = meta.title or _("Untitled"), meta.authorName or ""
    local here, about, cover
    local function look()
        here = cache and cache:isDownloaded(item.id) or false
        cover = here and cache:getCoverPath(item.id) or nil
        local facts = { ABSBrowse._formatDuration(media.duration) }
        if facts[1] == "" then facts[1] = nil end
        local size = tonumber(item.size or media.size)
        if size and size > 0 and not here then facts[#facts + 1] = ABSBrowse._formatSize(size) end
        about = table.concat(facts, " · ")
    end
    look()

    local function play() ABSBrowse._playCachedItem(plugin, cache, item.id) end
    local function delete() ABSBrowse._deleteCachedItem(plugin, cache, item.id) end
    local function download() ABSBrowse._downloadItem(plugin, client, cache, item) end

    local W = fernModule("Window")
    if not W then
        local dialog
        local function button(text, run)
            return { text = text, callback = function() UIManager:close(dialog); if run then run() end end }
        end
        dialog = require("ui/widget/buttondialog"):new{ title = table.concat({ title, author, about }, "\n"),
            buttons = { here and { button(_("Delete"), delete), button(_("Play"), play) }
                or { button(_("Close")), button(_("Download"), download) } } }
        return UIManager:show(dialog)
    end

    local function actions()
        if here then return { { label = _("Delete"), id = "delete", run = delete }, W.primary(_("Play"), play) } end
        return { { label = _("Close"), id = "cancel", cancel = true }, W.primary(_("Download"), download) }
    end
    -- Only a cover that is on the Kobo: the reader would wait, and the narration highlight stop, for
    -- one from the server.
    local win = W.frame{ title = title, actions = actions(),
        buildBody = function(self, x, y, width, m)
            local left, picture, wide = x + 8, nil, nil
            if cover then picture, wide = coverImage(W, cover, 230) end
            if picture then
                self:place(picture, left, y + 30)
                left = left + wide + 36
            end
            local room = x + width - 8 - left
            local name = author ~= "" and self:box(author, m.text, room, { height = 150 })
            local facts = about ~= "" and self:box(about, m.text, room, { fg = "muted" })
            local tall = (name and name:getSize().h or 0) + (facts and facts:getSize().h or 0)
            local height = max(picture and 230 or 0, tall)
            local top = y + 30 + (height - tall) / 2
            if name then
                self:place(name, left, top)
                top = top + name:getSize().h
            end
            if facts then self:place(facts, left, top) end
            return height + 60
        end }
    -- A download that ends, or a deletion, changes what the open window offers.
    function win:reload()
        if self.closed then return end
        local before = here
        if cache then cache:_loadIndex() end
        look()
        if here == before then return end
        self.spec.actions = actions()
        self:refresh()
    end
    shared.views[win] = true
    UIManager:show(win)
end

-- ---------------------------------------------------------------------------
-- Downloaded items
-- ---------------------------------------------------------------------------

function ABSBrowse._showDownloadedItems(plugin, cache, touchmenu_instance)
    if not cache then return end
    cache:_loadIndex()
    lists(plugin).menu = touchmenu_instance
    openList{ plugin = plugin, cache = cache, title = _("Downloaded items"), tall = 140,
        empty = function()
            return { icon = "download", title = _("No downloaded items"), text = _("Choose an item in a library to save it.") }
        end,
        items = function() return cache:listCachedItems() end,
        row = function(item)
            local row = itemRow(plugin, nil, nil, { id = item.id,
                media = { duration = item.duration, metadata = { title = item.title, authorName = item.author } } })
            row.run = function() ABSBrowse._playCachedItem(plugin, cache, item.id) end
            row.hold = function() ABSBrowse._deleteCachedItem(plugin, cache, item.id) end
            return row
        end }
end

-- ---------------------------------------------------------------------------
-- Download logic
-- ---------------------------------------------------------------------------

-- Audio files live in different fields depending on the server's version and the item's type. The
-- list of a library often leaves them out.
local function audioFiles(media)
    if media.tracks and #media.tracks > 0 then return media.tracks end
    local files = {}
    local parts = media.audioFiles and #media.audioFiles > 0 and {media} or media.parts
    for _, part in ipairs(parts or {}) do
        for _, file in ipairs(part.audioFiles or {}) do
            if not file.exclude then files[#files + 1] = file end
        end
    end
    return files
end

-- /api/items/{id}/file/{ino}/download needs the Bearer token, which ABSClient sends.
local function fileUrl(client, item_id, af)
    local path = af.path or af.metadata and af.metadata.path
    if af.ino then return client.server_url .. "/api/items/" .. item_id .. "/file/" .. af.ino .. "/download"
    elseif af.contentUrl then return client.server_url .. af.contentUrl
    elseif af.url then return client.server_url .. af.url
    elseif path then return client.server_url .. "/s/item/" .. item_id .. "/" .. path:gsub(".*/", "") end
end

local function exists(path)
    local f = io.open(path, "rb")
    if f then f:close() end
    return f ~= nil
end

-- An error for the log, without the path of the file.
local function unnamed(err) return (tostring(err):gsub(": /.-: ", ": ")) end

-- Whether nothing fits on the Kobo any more. The index and the end of a file are then lost without an error.
local function full(dir)
    local ok, usage = pcall(function() return require("util").diskUsage(dir) end)
    return ok and usage.available and usage.available < 1048576 or false
end

--- Save an item's audio on the Kobo, one file at a time.
-- Each file blocks until it is there, so the wait card is drawn before it. Between two files the
-- reader can hide the card. Nothing starts playing at the end.
-- A file gets its name only once all are complete, and a failure after that puts back what was saved.
function ABSBrowse._downloadItem(plugin, client, cache, item)
    if not cache then return tell(_("Cache manager not available.")) end
    local media = item.media or {}
    local title = media.metadata and media.metadata.title or _("item")
    local files = audioFiles(media)
    local dir, item_dir, staging, names, begin

    -- The names on the Kobo. Two tracks of the same name, as on two discs, each keep their file. The
    -- Kobo's disk takes capitals and small letters for the same.
    local function nameFiles()
        local taken = {}
        names = {}
        for index, af in ipairs(files) do
            local filename = af.metadata and af.metadata.filename or af.path or ""
            local one = filename:match("[^/\\]+$")
            if not one or one == "." or one == ".." then one = "track_" .. index .. ".mp3" end
            while taken[one:lower()] do one = index .. " - " .. one end
            taken[one:lower()], names[index] = true, one
        end
    end
    local function partName(index)
        return index .. ".part" .. (names[index]:match("%.%w+$") or "")
    end
    local function part(index) return staging .. "/" .. partName(index) end

    -- Remove parts from the former layout, except paths listed as saved tracks.
    local function discardLegacyParts()
        local saved = {}
        for _, path in ipairs(cache:getAudioPaths(item.id) or {}) do saved[path:lower()] = true end
        for index = 1, #files do
            local path = dir .. "/" .. partName(index)
            if not saved[path:lower()] then os.remove(path) end
        end
        os.remove(item_dir .. "/cover.jpg.part")
    end

    -- Take away what an unfinished download left.
    local function discard()
        if shared.saving[item.id] then return end -- another one writes there now
        collectgarbage() -- a full disk leaves its file open, and an open file keeps its space
        for index = 1, #files do os.remove(part(index)) end
        os.remove(staging .. "/cover.jpg.part")
        os.remove(staging)
    end

    local function failed(show, index, text, err)
        shared.saving[item.id] = nil
        logger.err("ABSBrowse: download failed:", item.id, text, unnamed(err))
        local _help, again = trouble(err)
        if not again then discard() end
        show("failed", { title = text, err = err, close = discard, retry = function() begin(index) end })
    end

    local function stop(show, text, why)
        shared.saving[item.id] = nil
        discard()
        show("closed")
        warn(text, why)
    end

    local function finish(show)
        local cover = item_dir .. "/cover.jpg"
        local new = staging .. "/cover.jpg.part"
        local ok, err = client:downloadFile(client:getCoverUrl(item.id), new)
        if not ok then
            os.remove(new)
            logger.err("ABSBrowse: cover download failed:", item.id, unnamed(err))
        end
        if full(dir) then
            os.remove(new)
            return failed(show, #files, T(_("Download failed for file %1."), #files), NO_SPACE)
        end
        media.chapters = media.chapters or {}
        if #media.chapters == 0 then
            local MetadataParser = load(plugin, "m4bparser")
            local parsed, chapters = pcall(function()
                return MetadataParser:new{ plugin_dir = plugin.path }:parse(part(1))
            end)
            media.chapters = parsed and chapters or {}
        end

        -- What was saved steps aside until the index names the new files.
        local moves = {}
        local function move(from, to)
            local one = { from = from, to = to }
            if exists(to) then
                local backup = staging .. "/" .. (#moves + 1) .. ".old"
                local aside, why = os.rename(to, backup)
                if not aside then return nil, why end
                one.old = backup
            end
            moves[#moves + 1] = one
            local done, why = os.rename(from, to)
            one.new = done
            return done, why
        end
        local function undo(index, text, why)
            for i = #moves, 1, -1 do
                local one = moves[i]
                if one.new then os.rename(one.to, one.from) end
                if one.old then os.rename(one.old, one.to) end
            end
            os.remove(new)
            why = tostring(why)
            if not why:find(NO_SPACE, 1, true) then why = _("Cannot open destination file: ") .. why:match("[^:]*$") end
            failed(show, index, text, why)
        end

        local paths, durations = {}, {}
        for index, af in ipairs(files) do
            paths[index] = dir .. "/" .. names[index]
            ok, err = move(part(index), paths[index])
            if not ok then return undo(index, T(_("Download failed for file %1."), index), err) end
            -- Preserve the index for rollback and for chapter navigation.
            -- Verified playlists use seconds in memory.
            table.insert(durations, af.duration and af.duration / 1000 or nil)
        end
        if exists(new) then
            ok, err = move(new, cover)
            if not ok then return undo(#files, _("Could not save the cover."), err) end
        end
        -- The index is written whole. Read it again, so a change made elsewhere meanwhile stays.
        cache:_loadIndex()
        ok, err = cache:addItem(setmetatable({ media = media }, { __index = item }), paths, exists(cover) and cover or nil, durations)
        if not ok then return undo(#files, _("Could not save the list of downloaded items."), err) end
        for _i, one in ipairs(moves) do if one.old then os.remove(one.old) end end
        os.remove(staging)
        shared.saving[item.id] = nil
        itemsChanged(plugin)
        show("complete", { result = _("Downloaded"), current = #files })
    end

    -- From file number "index" on. Retry comes back to the one that failed.
    local function step(show, index)
        if #files == 0 then
            local whole, err = client:getItemDetails(item.id)
            if not whole then return failed(show, index, _("Could not fetch item details."), err) end
            media = whole.media or media
            files = audioFiles(media)
            nameFiles()
            cache:_loadIndex()
            discardLegacyParts()
            if #files == 0 then
                return stop(show, _("No audio files available for this item."),
                    _("The server may not have scanned this book yet, or the files may be missing."))
            end
        elseif index > #files then return finish(show)
        else
            local url = fileUrl(client, item.id, files[index])
            if not url then
                return stop(show, T(_("Download failed for file %1."), index), _("The server gives no address for this file."))
            end
            local ok, err = client:downloadFile(url, part(index))
            if not ok then return failed(show, index, T(_("Download failed for file %1."), index), err) end
            logger.warn("ABSBrowse: downloaded", item.id, index)
            index = index + 1
        end
        show("waiting", { current = index - 1, total = #files })
        UIManager:scheduleIn(0.1, function() step(show, index) end)
    end

    function begin(index)
        if shared.saving[item.id] then return tell(_("This item is already downloading.")) end
        -- The window may be older than a download that ended.
        cache:_loadIndex()
        if cache:isDownloaded(item.id) then return ABSBrowse._showItemDetail(plugin, client, cache, item) end
        shared.saving[item.id] = true
        dir = cache:getItemAudioDir(item.id)
        item_dir = cache:getItemCacheDir(item.id)
        staging = item_dir .. "/download"
        discardLegacyParts()
        os.execute("mkdir -p '" .. staging:gsub("'", "'\\''") .. "'")
        -- The files before it may have gone since they came.
        for i = index - 1, 1, -1 do if not exists(part(i)) then index = i end end
        local show = wait{ kind = "absdown", title = _("Downloading…"), detail = title }
        show("waiting", #files > 0 and { current = index - 1, total = #files } or nil)
        UIManager:scheduleIn(0.1, function() step(show, index) end)
    end
    nameFiles()
    begin(1)
end

-- ---------------------------------------------------------------------------
-- Play cached item
-- ---------------------------------------------------------------------------

-- The server reports seconds. Earlier indexes may contain seconds or
-- thousandths. Accept only a complete list with exactly one matching scale.
local function resumeParts(item)
    local paths, lengths, total = item.audio_files, item.audio_durations, tonumber(item.duration)
    if not lengths or #lengths ~= #paths or not total or total <= 0 then return end
    local sum = 0
    for i = 1, #paths do
        local d = lengths[i]
        if type(d) ~= "number" or not (d > 0 and d < math.huge) then return end
        sum = sum + d
    end
    local tolerance = math.min(total * 0.01, (#paths + 1) * 0.001)
    local seconds = math.abs(sum - total) <= tolerance
    local old = math.abs(sum * 1000 - total) <= tolerance
    if seconds == old then return end
    local durations, parts, start = {}, {}, 0
    for i, path in ipairs(paths) do
        if parts[path] then return end
        durations[i] = lengths[i] * (old and 1000 or 1)
        parts[path] = {start = start, duration = durations[i]}
        start = start + durations[i]
    end
    return { first = paths[1], parts = parts, durations = durations, total = start,
        signature = require("json").encode({paths, durations}) }
end

-- Play an item that is on the Kobo. The lists, and the panel page they came from, close.
function ABSBrowse._playCachedItem(plugin, cache, item_id)
    if not cache or not plugin then
        return
    end

    -- The media player can fail to initialize on some firmware.  Surfacing
    -- the error here lets the user know why playback is unavailable instead
    -- of silently doing nothing.
    if not plugin._init_ok or not plugin.media_sync then
        tell(_("Playback unavailable. The media player failed to initialize. Please restart Fern and, if the problem persists, generate a bug report."), 5)
        return
    end

    local item = cache:getItem(item_id)
    if not item then
        tell(_("Item not found in cache."))
        return
    end

    local audio_path = cache:getFirstAudioPath(item_id)
    if not audio_path then
        tell(_("No audio file available for this item."))
        return
    end

    -- Check if file exists
    local f = io.open(audio_path, "r")
    if not f then
        warn(_("Audio file missing"), _("Download it again."))
        return
    end
    f:close()

    local menu = ABSBrowse._closeLists(plugin)
    if menu then menu:closeMenu() end

    -- Update "last played" settings
    plugin:setSetting("abs_last_item_id", item_id)
    plugin:setSetting("abs_last_library_id", item.library_id or "")

    -- Normalize chapter format: cache stores start/end but MediaSync expects
    -- start_time/end_time.
    local normalized_chapters = {}
    if item.chapters then
        for cidx, ch in ipairs(item.chapters) do
            table.insert(normalized_chapters, {
                start_time = ch.start or ch.start_time or 0,
                end_time = ch["end"] or ch.end_time or 0,
                title = ch.title or (""),
            })
        end
    end

    -- Build metadata for playback
    local metadata = {
        title = item.title,
        author = item.author,
        narrator = item.narrator,
        duration = item.duration,
        chapters = normalized_chapters,
        cover_path = item.cover_path,
    }

    -- Multi-file items play as one continuous playlist: every cached audio
    -- file in the order the server lists them (the book's own order; do not
    -- re-sort).  The playback method resolves which part holds the resume
    -- position.
    local playlist = nil
    local audio_paths = cache:getAudioPaths(item_id)
    if audio_paths and #audio_paths > 1 then
        playlist = { abs_resume = resumeParts(item) }
        for _, p in ipairs(audio_paths) do
            table.insert(playlist, { name = p:gsub(".*/", ""), path = p })
        end
    end

    -- Use the plugin's playback method
    if plugin._playAbsItem then
        plugin:_playAbsItem(item_id, audio_path, metadata, playlist)
    else
        -- Fallback: play directly
        local cover = item.cover_path
        if cover then
            local cf = io.open(cover, "r")
            if not cf then
                cover = nil
            else
                cf:close()
            end
        end

        -- Reuse existing _doPlayAudioFile but with ABS metadata
        if plugin._doPlayAudioFile then
            plugin:_doPlayAudioFile(audio_path, nil, 0, item_id, metadata)
        else
            tell(_("Playback not available."))
        end
    end
end

-- ---------------------------------------------------------------------------
-- Delete cached item
-- ---------------------------------------------------------------------------

function ABSBrowse._deleteCachedItem(plugin, cache, item_id)
    if not cache then return end
    local function busy()
        if not shared.saving[item_id] then return false end
        tell(_("This item is downloading. You can delete it when that ends."))
        return true
    end
    if busy() then return end
    local item = cache:getItem(item_id)
    ask(T(_("Delete “%1”?"), item and item.title or _("this item")), _("This removes the downloaded audio files from the Kobo."),
        _("Delete"), function()
            if busy() then return end -- it may have started below the question
            cache:_loadIndex()
            cache:deleteItem(item_id)
            -- "Continue listening" has nothing to continue.
            if plugin:getSetting("abs_last_item_id", "") == item_id then plugin:setSetting("abs_last_item_id", "") end
            itemsChanged(plugin)
            tell(_("Item deleted."), 2)
        end)
end

-- ---------------------------------------------------------------------------
-- Manual sync
-- ---------------------------------------------------------------------------

function ABSBrowse._manualSync(plugin)
    local server_url = plugin:getSetting("abs_server_url", "")
    local token = plugin:getSetting("abs_api_token", "")
    if not server_url or server_url == "" or not token or token == "" then
        return tell(_("Not connected to an Audiobookshelf server."))
    end
    local ABSClient, ABSSync, cache = load(plugin, "absclient"), load(plugin, "abssync"), newCache(plugin)
    if not ABSClient or not ABSSync or not cache then return tell(_("Could not load ABS modules.")) end

    local function run()
        local show = wait{ kind = "absprog", title = _("Syncing progress…") }
        show("waiting")
        UIManager:scheduleIn(0.1, function()
            local client = ABSClient:new{ server_url = server_url, token = token }
            -- abssync answers "some items" to any failure, and "synced" when it could not even ask.
            -- An item the server doesn't know yet is no failure.
            local lost
            local ask_server = client._request
            function client:_request(...)
                local data, err, more = ask_server(self, ...)
                if not data and err and err ~= _("Not found (HTTP 404).") then lost = err end
                return data, err, more
            end
            local ok, err = ABSSync:new{ plugin = plugin, plugin_dir = plugin.path or "." }:syncAllLocalItems(client, cache)
            if ok and not lost then show("complete", { result = _("Progress synced successfully.") })
            else show("failed", { title = _("Sync failed."), err = lost or err, retry = run }) end
        end)
    end
    run()
end

-- ---------------------------------------------------------------------------
-- Utilities
-- ---------------------------------------------------------------------------

function ABSBrowse._formatDuration(seconds)
    local minutes = floor((tonumber(seconds) or 0) / 60)
    local hours = floor(minutes / 60)
    if minutes < 1 then return "" end
    if hours == 0 then return T(_("%1 min"), minutes) end
    if minutes % 60 == 0 then return T(_("%1 h"), hours) end
    return T(_("%1 h %2 min"), hours, minutes % 60)
end

function ABSBrowse._formatSize(bytes)
    local mb = bytes / 1048576
    if mb >= 1000 then return T(_("%1 GB"), ("%.1f"):format(mb / 1024)) end
    return T(_("%1 MB"), max(1, floor(mb + 0.5)))
end

return ABSBrowse
