--[[
Storyteller's account: the panel's Accounts › Storyteller page on Home and in
a book, and the windows for the server address, Sign in and Sign out, which
Home's own windows open too. FernBookLink.lua has Link this book.

The page draws itself and works through the plugin's own rows: a tap runs the
row's own action, and what a row answers comes from 2-fern-reading-sync.lua.
Without this file, or with an error in it, the panel lists the plugin's rows
and the plugin's own dialogs open.

A sign-in lives as long as its window: closing it in any way ends it, and a
late approval is dropped. Its code is kept in memory only, never in a file.

On Home there is no book. KOReader makes a Storyteller Sync instance only with an open book (the plugin
is is_doc_only), so Home has no instance and no menu entry of it, and a new
Kobo with no book had no place to set the server address or sign in. This
module gives Home the plugin's own rows that work without a book:

    Server URL · Login / Logout · Automatically sync · Sync every # pages

They are the rows the plugin builds (getSubMenuItems), with its stored values. They run on a stand-in for the instance: an object
of the plugin's class that is never initialized and is in no window, holding
the plugin's stored settings (G_reader_settings, storyteller_sync) and no
book. The plugin's files, its class and its behavior in a book are untouched.

Rows are kept by their own label; every other row (Sync now, Push progress
now, Pull progress now, Link this book, Sync on open and close, anything a
later plugin version adds) needs a book and stays out. The stored settings are
read the way the plugin's init reads them, and only when the page is opened:
building the panel stores nothing.

A new server address, a sign-in or a sign-out reaches the stand-in through
the plugin's own accountChanged call. Home's catalog reads the same stored
sign-in, so the stand-in then asks Home's controller for the refresh it runs
when Home comes back from a book (Home:refresh(false)).

A sign-in waits for approval on a timer the plugin keeps on its instance and
stops in its onCloseWidget. The stand-in is in no window, so the panel that
built it calls panelClosed when it closes, and the wait stops there the same
way.

Fail closed: without the plugin (absent, disabled, renamed), without its
Server URL and Login rows, or on any error, homeRow returns nil and the page
has no Storyteller row. Loaded by KoboMenuPanel.lua; without this file the
Home panel has no Storyteller row either.
]]
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")

local M = {}

M.PLUGIN = "storytellersync"
M.SETTINGS = "storyteller_sync"
M.TITLE = "Storyteller"
-- The plugin's rows that work without a book, by their (untranslated) label.
-- Server URL and Login / Logout are the Account part: without both, no page.
M.ROWS = {
    server = { "Server URL" },
    auth = { "Login", "Logout" },
    auto = { "Automatically sync" },
    period = { "Sync every # pages (%1)", "Sync every # pages (disabled)" },
}

-- The rest of them, in a book.
M.BOOK_ROWS = {
    boundary = { "Sync on open and close" },
    sync = { "Sync now" },
    push = { "Push progress now" },
    pull = { "Pull progress now" },
    link = { "Link this book", "Book Linked (%1)", "Book Linked (%1 %2)" },
}

local function noop() end

-- The stand-ins made so far, each with the ui of the panel that built it. Weak:
-- a stand-in lives as long as its panel's rows or a waiting sign-in hold it.
local live = setmetatable({}, { __mode = "kv" })

-- The plugin's class as KOReader loaded it, or nil. Read from the loader's
-- list as it is: asking the loader to load would run every plugin's files.
function M.pluginClass()
    local ok, PluginLoader = pcall(require, "pluginloader")
    if not ok or type(PluginLoader) ~= "table" or type(PluginLoader.enabled_plugins) ~= "table" then return nil end
    for _i, plugin in ipairs(PluginLoader.enabled_plugins) do
        if type(plugin) == "table" and plugin.name == M.PLUGIN then
            if type(plugin.getSubMenuItems) == "function" then return plugin end
            return nil
        end
    end
end

local function labelOf(item)
    if type(item.text) == "string" then return item.text end
    if type(item.text_func) == "function" then
        -- A row about the open book fails here: it has no label on Home.
        local ok, text = pcall(item.text_func)
        if ok and type(text) == "string" then return text end
    end
end

local function matches(label, form)
    local translated = _(form)
    if label == translated then return true end
    if not translated:find("%1", 1, true) then return false end
    local pattern = "^" .. translated:gsub("[%%%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%%%%d", ".+") .. "$"
    return label:match(pattern) ~= nil
end

local function kindOf(label, rows)
    if not label then return nil end
    for kind, forms in pairs(rows or M.ROWS) do
        for _i, form in ipairs(forms) do
            if matches(label, form) then return kind end
        end
    end
end

-- Home's refresh for a changed sign-in, as when Home comes back from a book.
-- Outside Home (another folder) there is no controller: Home makes one, with
-- the stored sign-in, when it is shown again.
function M.refreshHome(ui)
    local chooser = type(ui) == "table" and ui.file_chooser
    local home = type(chooser) == "table" and chooser._storyteller_home
    if type(home) ~= "table" or type(home.refresh) ~= "function" then return false end
    local ok, err = pcall(home.refresh, home, false)
    if not ok then logger.warn("Fern Storyteller account: Home refresh failed:", err) end
    return ok
end

-- The stand-in for the plugin's instance on Home.
function M.standIn(Class, ui)
    local account = {
        ui = ui,
        -- Until the page is opened: nothing stored, signed out.
        settings = {},
        -- No book: nothing to compare, save or cancel. Any call the plugin
        -- makes on it (cancelKeepKobo, cancelAuto, dismiss, a later one) does nothing.
        book_sync = setmetatable({ active = false }, { __index = function() return noop end }),
        device_auth_polling = false,
    }
    live[account] = ui
    -- The plugin calls this after it stores a server address or a sign-in
    -- change. Its own part first (queued automatic work; none on Home).
    function account:accountChanged()
        if type(Class.accountChanged) == "function" then
            local ok, err = pcall(Class.accountChanged, self)
            if not ok then logger.warn("Fern Storyteller account:", err) end
        end
        if G_reader_settings and G_reader_settings.flush then pcall(G_reader_settings.flush, G_reader_settings) end
        M.refreshHome(self.ui)
    end
    -- No book, so no reader events to register: only the stored value the
    -- plugin works out for "Automatically sync".
    function account:registerEvents()
        if type(Class.applyAutoSync) == "function" then Class.applyAutoSync(self) end
    end
    return setmetatable(account, { __index = Class })
end

-- Stops a sign-in still waiting for approval, as the plugin's onCloseWidget does,
-- and closes its window.
local sign_in -- the one under way
function M.stopSignIn(account)
    if sign_in and sign_in.plugin == account then sign_in.stop() end
    local task = account.device_auth_poll_task
    if not task then return end
    UIManager:unschedule(task)
    account.device_auth_polling = false
    account.device_auth_poll_task = nil
end

-- The Home panel of this ui closed: the sign-ins started from it stop waiting.
function M.panelClosed(ui)
    for account, owner in pairs(live) do
        if owner == ui then
            local ok, err = pcall(M.stopSignIn, account)
            if not ok then logger.warn("Fern Storyteller account: sign-in not stopped:", err) end
        end
    end
end

-- The stored settings, as StorytellerSync:init reads them: the plugin's
-- defaults on a new install, then its own migration of "Automatically sync".
function M.adopt(account, Class)
    local upgraded = G_reader_settings:readSetting(M.SETTINGS) ~= nil
    local settings = G_reader_settings:readSetting(M.SETTINGS, Class.default_settings)
    if type(settings) ~= "table" then
        -- A settings store without stored defaults.
        settings = {}
        for key, value in pairs(type(Class.default_settings) == "table" and Class.default_settings or {}) do
            settings[key] = value
        end
        G_reader_settings:saveSetting(M.SETTINGS, settings)
    end
    account.settings = settings
    if type(Class.migrateAutoSync) == "function" then Class.migrateAutoSync(account, upgraded) end
    if type(Class.applyAutoSync) == "function" then Class.applyAutoSync(account) end
    account.adopted = true
end

-- The plugin's rows for Home, in the plugin's order, or nil without the
-- Account rows.
function M.rows(account)
    local all = account:getSubMenuItems()
    if type(all) ~= "table" then return nil end
    local rows, found = {}, {}
    for _i, item in ipairs(all) do
        if type(item) == "table" and not item.sub_item_table and not item.sub_item_table_func then
            local kind = kindOf(labelOf(item))
            if kind and not found[kind] then
                found[kind] = true
                rows[#rows + 1] = item
            end
        end
    end
    if not (found.server and found.auth) then return nil end
    return rows
end

-- The Storyteller row for Home's More › Libraries & services, or nil.
function M.homeRow(ui, label, glyph)
    local ok, row = pcall(function()
        local Class = M.pluginClass()
        if not Class then return nil end
        local account = M.standIn(Class, ui)
        -- Checked now, on the empty settings: a plugin without these rows gets no page.
        if not M.rows(account) then return nil end
        local title = label or _(M.TITLE)
        local page
        local function build()
            if not page then
                if not account.adopted then M.adopt(account, Class) end
                page = M.rows(account) or {}
                page.kobo_title = title
            end
            return page
        end
        return {
            text = title,
            kobo_icon = glyph or "account",
            menu_item_id = "kobo_native:" .. M.SETTINGS,
            ignored_by_menu_search = true,
            sub_item_table_func = function()
                local built, rows = pcall(build)
                if built then return rows end
                logger.warn("Fern Storyteller account: page unavailable:", rows)
                return { kobo_title = title }
            end,
        }
    end)
    if ok then return row end
    logger.warn("Fern Storyteller account: no Home row:", row)
end

-- The page and the windows. Without them the plugin's rows and dialogs stay.
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local function stopSignIn(account) if sign_in and (not account or sign_in.plugin == account) then sign_in.stop() end end
local function setSignIn(attempt) sign_in = attempt end
local floor, min, max = math.floor, math.min, math.max
local T = require("ffi/util").template

local function network() return require("ui/network/manager") end
local function screen() return require("device").screen end
local function landscape() return screen():getWidth() > screen():getHeight() end
local function windows() return package.loaded.fern_window or dofile(directory .. "FernWindow.lua") end
local function icon(name) return directory .. "kobo-menu-icons/ink/" .. name .. ".svg" end
M.icon = icon

-- ── Drawing ─────────────────────────────────────────────────────────────
-- The drawings use the Kobo's own pixels, 1264 on the short side.
local function px(n) return floor(n * min(screen():getWidth(), screen():getHeight()) / 1264 + 0.5) end
-- KOReader's larger text: the rows grow with it, as the panel's own (KoboMenuPanel.lua).
local function boost()
    local base = math.ceil(1000 * min(screen():getWidth(), screen():getHeight()) / 600)
    return max(0.85, min(1.6, screen():scaleBySize(1000) / base))
end
local function face(size, bold)
    return require("ui/font"):getFace(bold and "tfont" or "cfont", max(8, floor(size * 100 / screen():scaleBySize(100) + 0.5)))
end
local function textWidth(text, size, bold)
    local label = require("ui/widget/textwidget"):new{ text = text, face = face(size, bold) }
    local width = label:getSize().w
    label:free()
    return width
end
-- Text in lines o.pitch apart, at most o.lines of them.
local function textBox(canvas, text, size, w, o)
    local font, pitch = face(size, o.bold), o.pitch or size * 1.25
    return require("ui/widget/textboxwidget"):new{ text = text, width = max(1, floor(w)), alignment = o.align or "left",
        face = font, bold = o.medium and (require("ui/font").FORCE_SYNTHETIZED_BOLD or true) or nil, line_height = pitch / font.size - 1,
        height = o.lines and floor(pitch * o.lines + 0.5), height_adjust = true,
        height_overflow_show_ellipsis = o.lines and true or nil,
        fgcolor = canvas:color(o.fg or "ink"), bgcolor = canvas:color(o.bg or "paper") }
end
local function lineCount(box) return max(1, min(box:getVisLineCount(), box:getAllLineCount())) end
M.draw = { px = px, box = textBox, width = textWidth, lines = lineCount }

-- ── Windows ─────────────────────────────────────────────────────────────
-- What Home's window of Sync looks like (StorytellerHome.lua): lines, the
-- important one bold, and up to three buttons, the main one last.
local function drawLines(win, lines, x, y, inner, m, room)
    local used = m.top
    for index, line in ipairs(lines) do
        local size = floor(m.text * (line.bold and 0.92 or 0.8))
        local left = line.icon and size + m.gap or 0
        local box = win:box(line.text, size, inner - left, { bold = line.bold, fg = line.muted and "muted" or "ink" })
        -- A long address scrolls in its place: the rest and the buttons stay in view.
        local limit = room - used - (#lines - index) * 3 * size
        if line.long then limit = min(limit, 6 * size) end
        box = win:limitText(box, max(limit, 2 * size))
        if line.icon then win:icon(line.icon, size, x, y + used + floor(size * 0.2)) end
        win:place(box, x + left, y + used)
        used = used + box:getSize().h + (index < #lines and floor(m.gap * 0.4) or 0)
    end
    return used
end

-- o: title, icon, lines, actions (the main one last), onClose, parent, body: a
-- body of its own in place of the lines, width. The window's state changes with
-- win:become(o).
function M.window(o)
    local W, stacked = windows(), nil
    local win, spec
    local function take(state)
        o = state
        spec.title, spec.icon, spec.width = o.title, o.icon, o.width
        spec.actions = {}
        for i, action in ipairs(o.actions) do
            if #o.actions == 3 and i == 2 then stacked = action else table.insert(spec.actions, action) end
        end
        if #o.actions ~= 3 then stacked = nil end
    end
    spec = { kind = "status", parent = o.parent, onClose = function(reason) if o.onClose then o.onClose(reason) end end }
    function spec.buildBody(canvas, x, y, inner, m, room)
        if o.body then return o.body(canvas, x, y, inner, m, room) end
        local used = drawLines(canvas, o.lines, x, y, inner, m, room - (stacked and m.height + m.top or 0))
        if not stacked then return used end
        local top = y + used + m.top
        local label = canvas:box(stacked.label, m.button, inner - 36, { align = "center" })
        canvas:rect(x, top, inner, m.height, "outline", m.corner, m.line)
        canvas:place(label, x + 18, top + (m.height - label:getSize().h) / 2)
        canvas:target(stacked.id, x, top, inner, m.height, function()
            win:close(stacked.id)
            stacked.run()
        end)
        -- The shared window leaves its own space above the two buttons.
        return used + m.top + m.height - (m.top - m.gap)
    end
    take(o)
    win = W.frame(spec)
    function win.become(_, state)
        take(state)
        win.cancel, win.focus = nil, nil
        win:refresh()
    end
    UIManager:show(win)
    return win
end
local function way_out(label, run) return { label = label, cancel = true, id = "cancel", run = run } end
local function main(id, label, run)
    local action = windows().primary(label, run)
    action.id = id
    return action
end
function M.closing(run) return way_out(_("Close"), run) end
function M.canceling(run) return way_out(_("Cancel"), run) end
M.main = main

-- The engine asks this question only with Sync on open and close off.
function M.positionQuestion(question, use, finish)
    return M.window{ title = _("Reading position"), icon = icon("position-pull"),
        lines = { { text = question, bold = true } },
        actions = { M.canceling(), main("primary", _("Use Storyteller"), use) },
        onClose = function(reason) if reason ~= "primary" then finish() end end }
end

-- fn answers whether it opened a window of Fern's; an error in it is a no.
local function guarded(name, fn)
    M[name] = function(...)
        local ok, opened = pcall(fn, ...)
        if ok then return opened end
        logger.warn("Fern Storyteller account:", name, opened)
        return false
    end
end

-- ── The open pages ──────────────────────────────────────────────────────
-- The panel owns its page. A strong page here would hold the panel and its book.
local pages = setmetatable({}, { __mode = "k" })
-- The page of this plugin instance, on screen or under another of the panel's.
function M.pageOf(plugin)
    for page in pairs(pages) do
        if not page.panel.closed and page.plugin == plugin then return page end
    end
end
function M.redraw()
    for page in pairs(pages) do if not page.panel.closed then page.redraw() end end
end
-- Another account, server or linked edition: what the rows answered was about the earlier one.
function M.forget(plugin)
    local page = M.pageOf(plugin)
    for _i, item in pairs(page and page.items or {}) do
        if not item._fern_job then item._fern_answer, item._fern_value = nil, nil end
    end
end
-- How the last Sign in or Sign out went, until the panel closes.
local function answer(plugin, result)
    local page = M.pageOf(plugin)
    M.forget(plugin)
    if page then page.result = result end
    M.redraw()
end

-- ── Wi-Fi at once ───────────────────────────────────────────────────────
-- For a Sync the reader asked for, and only for that: Wi-Fi goes on without a
-- question. connected() runs once it is there. ended(reason), when it isn't:
-- "failed", "radio" (only a restart brings the radio back) or "stopped"
-- (sleep, Exit, or Wi-Fi turned off meanwhile). Returns the attempt, or nil
-- when Fern's quiet Wi-Fi isn't there or can't start now. Cancel also
-- stops Wi-Fi started by the opening book, until another caller joins.
M.CONNECT, M.CONNECT_LIMIT = 45, 80 -- seconds: of the connection, of all
function M.connect(connected, ended, inherited)
    local NetworkMgr = network()
    local quiet = NetworkMgr.quietWifi
    if not (quiet and quiet.request) or quiet.suspended or quiet.exiting or quiet.disabling then return nil end
    local attempt = { own = inherited or not quiet.connection and not NetworkMgr.pending_connection }
    local restore_off = inherited or not NetworkMgr:isWifiOn()
    local generation, asked, waited = quiet.generation, false, 0
    local tick
    local function finish(report, reason)
        if attempt.over then return end
        attempt.over = true
        UIManager:unschedule(tick)
        report(reason)
    end
    local function failed() finish(ended, quiet:radioFault() and "radio" or "failed") end
    -- What was before this attempt still powers the radio off: wait for it.
    local function ask()
        if quiet.cleanup then return end
        asked = true
        if quiet:request(function() finish(connected) end, {
            silent = true, timeout = M.CONNECT, on_failure = failed, sync_owner = attempt,
        }) == false then
            failed()
        end
    end
    function tick()
        if attempt.over then return end
        waited = waited + 1
        if quiet.generation ~= generation or quiet.suspended or quiet.exiting then return finish(ended, "stopped") end
        if waited >= M.CONNECT_LIMIT then
            if NetworkMgr:isConnected() then return finish(connected) end
            return failed()
        end
        if not asked then ask() end
        if not attempt.over then UIManager:scheduleIn(1, tick) end
    end
    function attempt.cancel(_, force)
        if attempt.over then return end
        attempt.over = true
        UIManager:unschedule(tick)
        -- Not the reader's own choice of Wi-Fi off: the next wake restores it as before.
        if (force or attempt.own) and quiet.generation == generation and quiet.connection
                and quiet.connection.sync_owner == attempt then
            if restore_off then return NetworkMgr:disableWifi() end
            -- Disconnect left Wi-Fi on. Stop just this worker before a failed join powers it off.
            if quiet.connection.cancelScan(function() quiet:retryAfterCleanup() end) then
                NetworkMgr.pending_connection = false
            end
        end
    end
    UIManager:scheduleIn(1, tick)
    ask()
    return attempt
end

-- ── The server address ──────────────────────────────────────────────────
-- What is wrong with an address: bad = it can't be saved. The rest are what
-- Home's catalog can't use (StorytellerHomeTransport.lua); sign-in and the
-- reading position can.
function M.addressProblem(raw)
    local text = raw:gsub("^%s+", ""):gsub("%s+$", ""):gsub("/+$", "")
    if text == "" or text:lower():match("^https?:/*$") then return nil end
    local rest = text:match("^[Hh][Tt][Tt][Pp][Ss]?://(.*)$") or ""
    local authority = rest:match("^[^/?#]*")
    local place = authority:gsub("^.*@", "")
    local host, port = place:match("^(%b[])(.*)$")
    if not host then host, port = place:match("^([^:]*)(.*)$") end
    if host == "" or text:find("%s") or host:find("[\"<>\\^`{|}]")
            or port ~= "" and (not port:match("^:%d%d?%d?%d?%d?$") or tonumber(port:sub(2)) > 65535) then
        return { bad = true, text = _("This address isn’t valid. Use the form https://books.example") }
    end
    for _i, sign in ipairs({ "?", "#" }) do
        if text:find(sign, 1, true) then
            return { bad = true, text = T(_("Remove everything from the “%1” on. Fern adds its own path there."), sign) }
        end
    end
    if authority ~= place then
        return { text = _("Home can’t show your Storyteller books with a password in the address.") }
    end
    if not text:lower():find("^https:") then return { text = _("Home can’t show your Storyteller books without HTTPS.") } end
    if host:find("[^%w.%%%-]") or rest:find(";", 1, true) then
        return { text = _("Home can’t show your Storyteller books with this kind of address.") }
    end
end

local function shownAddress(url)
    return url and (url:gsub("^(%a+://)[^/?#]*@", "%1"))
end

local function keepQueue(settings)
    local replace = package.loaded.storyteller_home_replace_sign_in
    if replace and settings.auth_token then replace(settings) end
end

local function fieldHeader(canvas, x, y, inner, width, glyph, label)
    -- The head of the status windows, lower: the keyboard leaves little room in landscape.
    local wide = landscape()
    local head, tile = px(wide and 104 or 133), px(wide and 76 or 94)
    local tile_y = y + (head - tile) / 2
    canvas:rect(x + px(8), tile_y, tile, tile, "tint", px(15))
    canvas:rect(x + px(8), tile_y, tile, tile, "edge", px(15), px(3))
    canvas:icon(icon(glyph), tile - px(34), x + px(25), tile_y + px(17))
    local size, room = px(wide and 50 or 56), inner - tile - px(40)
    size = floor(size * min(1, room / (textWidth(label, size, true) * 1.05))) -- on one line, also a longer translation
    local title = canvas:limitText(canvas:box(label, size, room, { bold = true }), head)
    canvas:place(title, x + tile + px(34), y + (head - title:getSize().h) / 2)
    canvas:rect(px(4), y + head - px(3), width - 2 * px(4), px(3), "line")
    return head
end

local function showWithKeyboard(win, field, spec, submit, resize)
    local layout, handle, free = win.layout, win.handleEvent, win.free
    -- Keep both actions above the keyboard.
    local function adjust()
        local status, keyboard = px(116), field:getKeyboardDimen().h
        local free_h = screen():getHeight() - keyboard - win.dimen.h
        -- With the largest text it rather covers some of the status bar than its buttons.
        win.dimen.y = max(0, min(status + floor((free_h - status) / 2), free_h - px(10)))
        if submit then win:control("primary").run = submit end
    end
    function win:layout()
        if self.screen_w ~= screen():getWidth() or self.screen_h ~= screen():getHeight() then
            spec.width = px(landscape() and 1420 or 1128)
            if resize then resize() end
            if field.keyboard and field.keyboard.init then field.keyboard:init() end
        end
        layout(self)
        adjust()
    end
    function win:handleEvent(event)
        -- Close the keyboard before its field frees it.
        if event.handler == "onCloseWidget" then return self:onCloseWidget() end
        return handle(self, event)
    end
    function win:free()
        if self.closed then return end
        field:onCloseKeyboard()
        self:clearItems()
        self[1] = nil
        field:onCloseWidget()
        free(self)
    end
    win.onCloseDialog = win.onBack
    adjust()
    windows().routeKeyboardGestures(field)
    UIManager:show(win)
    field:onShowKeyboard()
end

-- o.resume: goes on from here once an address is saved (a sign-in); o.hint: what the window says before any typing.
guarded("serverAddress", function(plugin, o)
    o = o or {}
    local W, Input = windows(), require("ui/widget/inputtext")
    local wide = landscape()
    local win, field, tried, touched, long, measuring, shown_note, shown_lines
    local spec = {}
    local function text() return field:getText() end
    local function note()
        local problem = M.addressProblem(text())
        if problem and (tried or not problem.bad) then return problem.text, problem.bad and "bad" or "warning" end
        if o.hint and not touched then return o.hint, "hint" end
    end
    -- The field is as tall as its text, up to six lines or, in landscape, two. A longer
    -- address scrolls, with two arrows beside it.
    local function measure()
        measuring = true
        local most, width = wide and 2 or 6, spec.width - 2 * px(43) - px(24)
        -- With larger text the keyboard leaves room for fewer.
        local m = W.metrics("status")
        local room = screen():getHeight() - field:getKeyboardDimen().h - px(116) - px(wide and 104 or 133) - px(wide and 16 or 28)
            - px(24) - (note() and px(112) or 0) - m.gap - m.height - m.bottom
        most = max(1, min(most, floor(room / field:getLineHeight())))
        local function count(w)
            field.width, field.height = w, px(50)
            field:initTextBox()
            return field.text_widget.text_widget:getAllLineCount()
        end
        local lines = count(width)
        long = lines > most
        if long then lines = count(width - px(wide and 212 or 112)) end
        field.height = min(lines, most) * field:getLineHeight()
        field:initTextBox()
        measuring, shown_lines = nil, lines
        return lines
    end
    local function submit()
        if win.closed then return end
        local problem = M.addressProblem(text())
        if problem and problem.bad then
            tried = true
            measure()
            return win:refresh()
        end
        local url = text():gsub("^%s+", ""):gsub("%s+$", ""):gsub("/+$", "")
        if url == "" or url:lower():match("^https?:/*$") then url = nil end
        if not url and o.resume then return end -- nothing typed yet
        win:close("primary")
        if url ~= plugin.settings.server_url then
            plugin.book_sync:cancelKeepKobo(true)
            keepQueue(plugin.settings)
            plugin.settings.auth_token, plugin.settings.server_url = nil, url
            plugin:accountChanged()
            plugin:registerEvents()
            M.forget(plugin)
        end
        M.redraw()
        if o.resume then o.resume() end
    end
    local function edited(changed)
        if measuring or not field then return end
        touched = touched or changed
        local before = shown_lines
        if measure() ~= before or note() ~= shown_note then win:refresh() end
    end
    function spec.buildBody(canvas, x, y, inner)
        if not field then
            win, measuring = canvas, true
            field = Input:new{ parent = canvas, text = plugin.settings.server_url or "https://", input_type = "text",
                face = face(px(38)), width = spec.width - 2 * px(43) - px(24), height = px(50), scroll = true,
                padding = 0, margin = 0, bordersize = 0, enter_callback = submit, edit_callback = edited }
            canvas[1], canvas.field = field, field
            measure()
        end
        local head = fieldHeader(canvas, x, y, inner, spec.width, "server", _("Storyteller server URL"))
        local gap = px(wide and 16 or 28)
        local left, top = px(43), y + head + gap
        local message, kind = note()
        shown_note = message
        local fw, fh = field:getSize().w + px(24), field:getSize().h + px(24)
        canvas.colors.field = { 255, 255, 255 }
        canvas:rect(left, top, fw, fh, "field", px(12))
        canvas:rect(left, top, fw, fh, kind == "bad" and "ink" or "accent", px(12), kind == "bad" and px(5) or px(3))
        canvas:place(field, left + px(12), top + px(12))
        if long then
            local view = field.text_widget
            local low, high = view.text_widget:getVisibleHeightRatios()
            local bw, bh = px(96), wide and fh or floor((fh - px(12)) / 2)
            for i, turn in ipairs({ "scrollUp", "scrollDown" }) do
                local bx = spec.width - left - (wide and (3 - i) * bw + (2 - i) * px(12) or bw)
                local by = top + (wide and 0 or (i - 1) * (bh + px(12)))
                local can = i == 1 and low > 0 or i == 2 and high < 1
                canvas:rect(bx, by, bw, bh, can and "muted" or "rule", px(14), px(3))
                local mark = canvas:box(i == 1 and "▲" or "▼", px(36), bw - px(8), { align = "center", fg = can and "accent" or "disabled" })
                canvas:place(mark, bx + px(4), by + (bh - mark:getSize().h) / 2)
                canvas:target(turn, bx - px(6), by - px(6), bw + px(12), bh + px(12), function()
                    -- The caret stays where it is: typing goes on from there.
                    view.text_widget:unfocus()
                    view[turn](view)
                    win:refresh()
                end, can)
            end
        end
        local bottom = top + fh
        if message then
            local sign = kind ~= "hint" and px(56) or 0
            local label = canvas:box(message, px(34), inner - px(16) - sign, { bold = sign > 0, fg = sign > 0 and "ink" or "muted" })
            canvas:place(label, x + px(12) + sign, bottom + px(12))
            if sign > 0 then canvas:icon("book-action-warning", px(42), x + px(10), bottom + px(13), "ink") end
            bottom = bottom + px(12) + label:getSize().h
        end
        return bottom - y
    end
    spec.actions = { M.canceling(), main("primary", _("OK"), submit) }
    spec.width = px(wide and 1420 or 1128)
    win = W.frame(spec)
    showWithKeyboard(win, field, spec, submit, function()
        wide = landscape()
        measure()
    end)
    return true
end)

-- ── Sign in ─────────────────────────────────────────────────────────────
-- The work in a child process, its answer through a pipe: the code of a
-- sign-in is never in a file. Returns what stops it, or nil.
local function inChild(work, done, seconds)
    local FFIUtil, json = require("ffi/util"), require("json")
    local pid, fd = FFIUtil.runInSubProcess(function(_pid, write_fd)
        local ok, result = pcall(work)
        local encoded, text = pcall(json.encode, ok and result or {})
        FFIUtil.writeToFD(write_fd, encoded and text or "{}", true)
    end, true)
    if not pid then return nil end
    local over, waited = false, 0
    local function collect()
        if not FFIUtil.isSubProcessDone(pid) then return UIManager:scheduleIn(0.25, collect) end
        FFIUtil.readAllFromFD(fd)
    end
    local function stop()
        if over then return end
        over = true
        FFIUtil.terminateSubProcess(pid)
        collect()
    end
    local function poll()
        if over then return end
        if FFIUtil.isSubProcessDone(pid) then
            over = true
            local ok, result = pcall(json.decode, FFIUtil.readAllFromFD(fd))
            return done(ok and type(result) == "table" and result or {})
        end
        waited = waited + 0.25
        if waited >= seconds then
            stop()
            return done({})
        end
        UIManager:scheduleIn(0.25, poll)
    end
    UIManager:scheduleIn(0.25, poll)
    return stop
end

-- The approval: where to go, the code, and the same as a picture to scan.
-- Portrait: one below the other. Landscape: the picture at the right.
local function approvalBody(address, link, code)
    return function(win, x, y, inner, m, room)
        local wide = landscape()
        local QR = require("ui/widget/qrwidget")
        local quiet = px(56) -- the white edge a scanner needs
        local size = min(px(475), wide and room - m.top or px(475)) - 2 * quiet
        local picture = QR:new{ text = link, width = size }
        local side = picture.image and picture:getSize().w + 2 * quiet or 0
        local w = wide and side > 0 and inner - side - px(50) or inner
        local align = wide and "left" or "center"
        local top = y + m.top
        local function line(text, points, o, gap, limit)
            local box = win:box(text, px(points), w, { bold = o.bold, fg = o.fg, align = align })
            if limit then box = win:limitText(box, limit) end
            win:place(box, x, top)
            top = top + box:getSize().h + px(gap)
        end
        line(_("Go to:"), 35, { fg = "muted" }, 6)
        -- A long address gives way first: the code, its picture and Cancel stay on the screen.
        local taken = px(35 + 6 + 28 + 35 + 6 + 71 + 28 + 42) * 1.4 + (wide and 0 or side + px(24))
        line(address, 36, { bold = true }, 28, max(px(100), floor(room - taken - 2 * m.top)))
        line(_("Enter code:"), 35, { fg = "muted" }, 6)
        line(code, 71, { bold = true, fg = "accent" }, 24)
        local function square(sx, sy)
            if side == 0 then return end
            -- White on the screen in Night mode too, as the picture itself: only then can a phone read it.
            local white = screen().night_mode and 0 or 255
            win.colors.scan = { white, white, white }
            win:rect(sx, sy, side, side, "scan", px(8))
            win:place(picture, sx + quiet, sy + quiet)
        end
        if not wide and side > 0 then
            square(x + floor((inner - side) / 2), top)
            top = top + side + px(24)
        end
        local wait = _("Waiting for approval…")
        local mark = px(42)
        local ww = floor(min(w - mark - px(16), win:textWidth(wait, px(36)) * 1.15))
        local wx = wide and x or x + floor((w - ww - mark - px(16)) / 2)
        local box = win:box(wait, px(36), ww, { bold = true })
        win:icon("opening-clock", mark, wx, top + (box:getSize().h - mark) / 2)
        win:place(box, wx + mark + px(16), top)
        top = top + box:getSize().h
        if wide then
            square(x + inner - side, y + m.top + max(0, floor((max(side, top - y - m.top) - side) / 2)))
            top = max(top, y + m.top + side)
        end
        return top - y
    end
end

local SIGN_IN = _("Sign in to Storyteller")

guarded("signIn", function(plugin)
    stopSignIn() -- one at a time, whoever started the other
    local NetworkMgr = network()
    local function again() M.signIn(plugin) end
    local settings, address = plugin.settings, plugin.settings.server_url
    if not address then
        return M.serverAddress(plugin, { resume = again, hint = _("Type the address first. Sign-in follows.") })
    end
    local WARNING, PERSON = "book-action-warning", icon("account")
    local attempt, win, stop_request = { plugin = plugin }, nil, nil
    local function live() return sign_in == attempt end
    -- However its window closes, the sign-in ends with it.
    local function over()
        if not live() then return end
        setSignIn(nil)
        if stop_request then stop_request() end
        local task = plugin.device_auth_poll_task
        plugin.device_auth_polling, plugin.device_auth_poll_task = false, nil
        if task then UIManager:unschedule(task) end
    end
    function attempt.stop()
        over()
        if win then win:close("stopped") end
    end
    local function show(state)
        state.title, state.onClose = SIGN_IN, over
        if win and not win.closed then win:become(state) else win = M.window(state) end
    end
    local function problem(kind)
        if not live() then return end
        over()
        local texts = {
            unreachable = { { text = _("Couldn’t reach Storyteller."), bold = true }, { text = _("No answer from this address:") },
                { text = shownAddress(address), muted = true, long = true } },
            offline = { { text = _("There is no Wi-Fi connection."), bold = true }, { text = _("Turn on Wi-Fi, then choose Retry.") } },
            denied = { { text = _("Sign-in was refused on the other device."), bold = true }, { text = _("Nothing changed on your Kobo.") } },
            expired = { { text = _("The code expired before it was approved."), bold = true }, { text = _("Nothing changed on your Kobo.") } },
        }
        if kind == "unreachable" and not NetworkMgr:isConnected() then kind = "offline" end
        local retry = main("retry", (kind == "denied" or kind == "expired") and _("Get a new code") or _("Retry"), again)
        local actions = { M.closing(), retry }
        if kind == "unreachable" then
            table.insert(actions, 2, { label = _("Server URL"), id = "server", run = function()
                M.serverAddress(plugin, { resume = again })
            end })
        end
        show{ icon = WARNING, lines = texts[kind], actions = actions }
    end
    setSignIn(attempt)
    if not NetworkMgr:isConnected() then
        problem("offline")
        return true
    end

    local Api = require("StorytellerApi")
    local function approved(token)
        if settings.server_url ~= address then return attempt.stop() end -- the code was for another server
        plugin.book_sync:cancelKeepKobo(true)
        if token ~= settings.auth_token then keepQueue(settings) end
        settings.auth_token = token
        plugin:accountChanged()
        plugin:registerEvents()
        attempt.stop()
        answer(plugin, "in")
    end
    local function wait(data)
        local interval, expires_in = tonumber(data.interval) or 5, tonumber(data.expires_in) or 600
        -- The server may name itself wrongly in these (0.0.0.0): only their path counts.
        local fixUri, base = require("StorytellerAuth").fixUri, address:gsub("/$", "")
        local place = fixUri(data.verification_uri, base) or base
        local link = fixUri(data.verification_uri_complete, base) or place
        show{ icon = PERSON, width = px(landscape() and 1370 or 1150), actions = { M.canceling() },
            body = approvalBody(shownAddress(place), shownAddress(link), data.user_code or "????") }
        local elapsed = 0
        plugin.device_auth_polling = true
        plugin.device_auth_poll_task = function()
            if not live() or not plugin.device_auth_polling then return end
            elapsed = elapsed + interval
            if elapsed > expires_in then return problem("expired") end
            -- Like the code request, poll through a pipe. Cancel must still
            -- reach the window while the server is preparing its answer.
            stop_request = inChild(function()
                local ok, result = Api:pollDeviceToken(address, data.device_code)
                if ok and type(result) == "table" then return { token = result.access_token } end
                local reason = tostring(result or ""):lower()
                for _, state in ipairs{ "authorization_pending", "slow_down", "denied", "expired" } do
                    if reason:find(state, 1, true) then return { state = state } end
                end
                return {}
            end, function(result)
                stop_request = nil
                if not live() then return end
                if settings.server_url ~= address then return attempt.stop() end
                if type(result.token) == "string" and result.token ~= "" then return approved(result.token) end
                if result.state ~= "authorization_pending" and result.state ~= "slow_down" then
                    return problem(result.state or "unreachable")
                end
                UIManager:scheduleIn(interval, plugin.device_auth_poll_task)
            end, 40)
            if not stop_request then problem("unreachable") end
        end
        UIManager:scheduleIn(interval, plugin.device_auth_poll_task)
    end

    show{ icon = PERSON, actions = { M.canceling() }, lines = {
        { text = _("Getting a code…"), bold = true, icon = "opening-clock" }, { text = shownAddress(address), muted = true, long = true } } }
    stop_request = inChild(function()
        local ok, data = Api:startDeviceAuth(address)
        if not ok or type(data) ~= "table" then return {} end
        local found = {}
        for _i, key in ipairs({ "user_code", "device_code", "verification_uri", "verification_uri_complete", "interval", "expires_in" }) do
            local value = data[key]
            if type(value) == "string" or type(value) == "number" then found[key] = value end
        end
        return found
    end, function(data)
        stop_request = nil
        if not live() then return end
        if settings.server_url ~= address then return attempt.stop() end
        if type(data.device_code) ~= "string" then return problem("unreachable") end
        wait(data)
    end, 40)
    if not stop_request then problem("unreachable") end
    return true
end)

-- ── Sign out ────────────────────────────────────────────────────────────
guarded("signOut", function(plugin)
    local settings = plugin.settings
    local token = settings.auth_token
    local function out()
        if settings.auth_token ~= token then return end
        require("StorytellerAuth").logout(plugin, nil, true)
        answer(plugin, "out")
    end
    -- Storyteller refused this sign-in: its download queue is kept out of sight, not emptied, so there is nothing to ask.
    local refused = package.loaded.storyteller_home_refused
    if refused and refused(token) then
        out()
        return true
    end
    M.window{ title = _("Sign out of Storyteller?"), icon = icon("sign-out"), lines = {
        { text = shownAddress(settings.server_url) or "", bold = true, long = true },
        { text = _("The download queue will be emptied. Downloaded books stay on your Kobo.") },
    }, actions = { M.canceling(), main("primary", _("Sign out"), out) } }
    return true
end)

-- ── The page ────────────────────────────────────────────────────────────
-- The rows as they are now, for one drawing of the page.
local WAITING = "opening-clock"

-- The same field and keyboard as Server URL, on the number layer.
-- Changes here belong to the draft until Set. The controls on the row save at once.
local function pagesBeforeSync(page, initial, set)
    local settings = page.plugin.settings
    local win, field
    local function value()
        local text = field and field:getText() or tostring(initial)
        return text:match("^%d%d?%d?$") and tonumber(text)
    end
    local function valid()
        return value() ~= nil and (settings.pages_before_update or 0) == initial
            and settings.auto_sync and page.plugin:isLoggedIn() and true or false
    end
    local function save()
        if valid() and value() ~= initial then set(value()) end
    end
    local function enter()
        if valid() then win:activate("primary") end
    end
    local spec = { kind = "number",
        width = px(landscape() and 1420 or 1128), actions = { M.canceling(), windows().primary(_("Set"), save, valid) } }
    spec.actions[2].id = "primary"
    function spec.buildBody(canvas, x, y, inner)
        local gap, h, button, width = px(landscape() and 18 or 34), px(landscape() and 96 or 112), px(134), px(300)
        local head = fieldHeader(canvas, x, y, inner, spec.width, "pages", _("Pages before sync"))
        local help = canvas:box(_("Page turns between saves. Set to 0 to turn this off."), px(34), inner, { fg = "muted" })
        canvas:place(help, x, y + head + gap)
        local top = y + head + gap * 2 + help:getSize().h
        if not field then
            field = require("ui/widget/inputtext"):new{ parent = canvas, text = tostring(initial), input_type = "number",
                face = face(px(50), true), alignment = "center", width = width - px(24), height = px(72), scroll = true,
                padding = 0, margin = 0, bordersize = 0, enter_callback = enter,
                edit_callback = function() if win and not win.closed then win:refresh() end end }
            canvas[1], canvas.field = field, field
        end
        local n = value()
        local function change(nextValue)
            field:setText(tostring(nextValue))
        end
        local left = x + button + px(18)
        canvas:rect(left, top, width, h, "white", px(12))
        canvas:rect(left, top, width, h, n and "accent" or "ink", px(12), px(3))
        canvas:place(field, left + px(12), top + (h - field:getSize().h) / 2)
        local right = left + width + px(18)
        for _, delta in ipairs{ -1, 1 } do
            local id, bx = delta < 0 and "minus" or "plus", delta < 0 and x or right
            local can = n and n + delta >= 0 and n + delta <= 999 or false
            canvas:rect(bx, top, button, h, can and "muted" or "rule", px(18), px(4))
            canvas:icon(icon(id), px(48), bx + (button - px(48)) / 2, top + (h - px(48)) / 2, can and "ink" or "disabled")
            canvas:target(id, bx, top, button, h, function() change(n + delta) end, can,
                function() change(max(0, min(999, n + 10 * delta))) end)
        end
        if n ~= 5 then
            local start = right + button + px(12)
            local label = canvas:box(T(_("Reset to %1"), 5), px(37), x + inner - start,
                { align = "right", bold = true, fg = "accent" })
            canvas:place(label, start, top + (h - label:getSize().h) / 2)
            canvas:target("reset", start, top, x + inner - start, h, function() change(5) end)
        end
        return top + h + gap - y
    end
    win = windows().frame(spec)
    page:own(win)
    showWithKeyboard(win, field, spec)
end

local function pageRows(page)
    local plugin, items = page.plugin, page.items
    local settings, rows = plugin.settings, {}
    local signed_in = plugin:isLoggedIn() and true or false
    local function add(kind, row)
        if not items[kind] then return end
        row.id = kind
        -- What depends on the account is gray without one.
        if row.account and not signed_in then row.off = true end
        rows[#rows + 1] = row
    end
    local function tap(kind)
        return function()
            local item = items[kind]
            local callback = item.callback_func and item.callback_func() or item.callback
            if callback then callback(page.panel) end
            page.redraw()
        end
    end
    page.tap = tap
    local address = shownAddress(settings.server_url)
    add("server", { label = _("Server URL"), icon = "server", url = address, value = not address and _("Not set") or nil, run = tap("server") })
    if signed_in then
        local new = page.result == "in"
        add("auth", { label = _("Sign out"), icon = "sign-out", value = _("Signed in"), strong = new, tint = new, done = new, run = tap("auth") })
    else
        local left = page.result == "out"
        add("auth", { label = _("Sign in"), icon = "account", accent = true, tint = true, strong = true, done = left,
            value = left and _("Signed out") or nil,
            sub = page.home and _("To see your books and sync") or _("To sync or link this book"), run = tap("auth") })
    end
    if items.boundary then
        local on = items.boundary.checked_func()
        add("boundary", { label = _("Sync on open and close"), icon = "book", check = on, run = tap("boundary"),
            sub = on ~= (plugin.book_sync.active and true or false) and _("After you reopen the book") or nil })
    end
    local auto = items.auto and items.auto.checked_func()
    add("auto", { label = _("Automatically sync"), icon = "sync", check = auto, run = tap("auto") })
    local every = settings.pages_before_update or 0
    local usable = signed_in and settings.auto_sync
    local function set(value)
        settings.pages_before_update = value > 0 and value or nil
        page.redraw()
    end
    add("period", { label = _("Sync every # pages"), icon = "pages", number = every > 0 and tostring(every) or _("0 · Off"), account = true,
        off = not usable, sub = signed_in and not usable and _("Turn on Automatically sync first.") or nil,
        minus = every > 0 and function() set(every - 1) end, plus = every < 999 and function() set(every + 1) end,
        run = function() pagesBeforeSync(page, every, set) end })
    for _i, action in ipairs({ { "sync", _("Sync now"), "sync" }, { "push", _("Push progress now"), "position-push" },
            { "pull", _("Pull progress now"), "position-pull" } }) do
        local kind, item = action[1], items[action[1]]
        local row = { label = action[2], icon = action[3], account = true, run = tap(kind) }
        local said = signed_in and item and item._fern_answer
        if said then
            row.value, row.strong, row.sub = said.value, true, said.text
            local state = said.kind
            row.bad = state == "failed" or state == "denied" or state == "unlinked"
            row.tint = not row.bad
            if state == "wait" then row.icon, row.stop = WAITING, true end
            if state == "saving" then row.icon, row.still = WAITING, true end
            row.done, row.none = state == "done" or state == "none", state == "none"
            if state == "denied" then row.run = function() M.signIn(plugin) end end
        end
        add(kind, row)
    end
    if items.link then
        local book = plugin.ui.doc_settings
        local link = package.loaded.StorytellerBookLink
        local uuid = book:readSetting("storyteller_book_uuid")
        if link and link.cached then uuid = link.cached(plugin) end
        local title = uuid and book:readSetting("storyteller_book_title")
        local said = signed_in and items.link._fern_answer
        if said and said.kind == "wait" then
            add("link", { label = title and _("Linked edition") or _("Link this book"), icon = WAITING, account = true, stop = true,
                tint = true, strong = true, value = said.value, run = tap("link") })
        elseif title then
            local Link = package.loaded.fern_book_link
            local wrong = signed_in and Link and Link.wrong(plugin)
            add("link", { label = _("Linked edition"), icon = "link", account = true, run = tap("link"), bad = wrong and true or nil,
                pair = { title, book:readSetting("storyteller_book_author") }, warn = wrong == "book" and _("Doesn’t match your book")
                    or wrong and _("Another copy matches your file") or nil })
        else
            add("link", { label = _("Link this book"), icon = "link", account = true, run = tap("link"),
                sub = signed_in and _("To share its reading position") or nil })
        end
    end
    return rows
end

local function drawPage(self, page, width, limit, fill)
    local wide = landscape()
    local grown = boost()
    local function tx(n) return floor(px(n) * grown + 0.5) end
    local left, right = px(78), width - px(60)
    local LINE = tx(42)

    -- What each row holds and how tall that makes it.
    local rows = pageRows(page)
    for _i, row in ipairs(rows) do
        local fg, soft = row.off and "disabled" or "ink", row.off and "disabled" or "muted"
        local bg = row.tint and "tint" or "paper"
        local function text(string, size, w, o)
            o.bg, o.pitch = bg, o.pitch or LINE
            return textBox(self, string, tx(size), w, o)
        end
        local seal = row.done and px(48) or 0
        if row.stop then row.stop_w = textWidth(_("Cancel"), tx(33), true) + px(56) end
        if row.number then row.cells = px(84) * 2 + floor(px(180) * grown) end
        local room = right - left - (row.stop and row.stop_w - px(24) or row.cells and row.cells - px(24) or 0)
        local label_w = textWidth(row.label, tx(36)) + px(6)
        local strong = row.strong and (row.bad and "ink" or "accent") or soft
        local value = row.url or row.value
        local value_w = value and textWidth(value, tx(33), row.strong) + px(6) or 0
        row.lines = {}
        local function sub(string, o, lead)
            local indent = lead and px(48) or 0
            local box = text(string, 33, room - indent, o)
            row.lines[#row.lines + 1] = { box = box, count = lineCount(box), sign = lead }
        end
        if value and label_w + value_w + seal + px(30) <= room then
            row.value_box = text(value, 33, value_w, { bold = row.strong, fg = row.off and "disabled" or row.url and "muted" or strong, lines = 1 })
            row.value_w = value_w
        elseif value then
            -- Too wide beside its label: below it, a long address with its beginning.
            sub(value, { bold = row.strong, fg = row.off and "disabled" or row.url and "muted" or strong, lines = 2 },
                row.done and (row.none and "info" or "done") or nil)
        end
        if row.pair then
            local one = row.pair[2] and row.pair[1] .. "  ·  " .. row.pair[2] or row.pair[1]
            if textWidth(one, tx(33)) + px(6) <= room then
                sub(one, { fg = soft, lines = 1 })
            else
                sub(row.pair[1], { fg = soft, lines = 2 })
                if row.pair[2] then sub(row.pair[2], { fg = soft, lines = 1 }) end
            end
        end
        if row.sub then sub(row.sub, { fg = soft, lines = 4 }) end
        if row.warn then sub(row.warn, { bold = true, fg = "ink", lines = 2 }, "warning") end
        row.label_box = text(row.label, 36, value and row.value_box and label_w or room,
            { medium = true, fg = row.accent and not row.off and "accent" or fg, lines = 2, pitch = tx(44) })
        row.count = 0
        for _j, line in ipairs(row.lines) do row.count = row.count + line.count end
        row.more = lineCount(row.label_box) - 1
        row.tall = (row.count > 0 or row.more > 0) and tx(104) + row.count * LINE + row.more * tx(44) or 0
    end

    -- In landscape a book's rows take two pages, as drawn. Otherwise only what doesn't fit goes on.
    local pager = px(98)
    local lists = { {} }
    if wide and not page.home and #rows > 5 then
        lists[2] = {}
        for i, row in ipairs(rows) do
            table.insert(lists[i <= 5 and 1 or 2], row)
        end
    else
        lists[1] = rows
    end
    local least = tx(page.home and 118 or wide and 112 or 104)
    local cap = max(least, tx(page.home and 135 or wide and 123 or 107))
    local function base(list, room)
        local plain, tall = 0, 0
        for _i, row in ipairs(list) do
            if row.tall == 0 then plain = plain + 1 end
            tall = tall + row.tall
        end
        return plain == 0 and cap or max(least, min(cap, floor((room - tall) / plain)))
    end
    local function paged(room)
        local all = {}
        for _i, list in ipairs(lists) do
            local now, h = {}, 0
            all[#all + 1] = now
            for _j, row in ipairs(list) do
                local height = max(row.tall, least)
                if h + height > room and #now > 0 then now, h = {}, 0; all[#all + 1] = now end
                now[#now + 1] = row
                h = h + height
            end
        end
        return all
    end
    local all = paged(#lists > 1 and limit - pager or limit)
    if #all > 1 and #lists == 1 then all = paged(limit - pager) end
    page.at = max(1, min(page.at or 1, #all))
    local many = #all > 1
    local height = 0
    for _i, list in ipairs(all) do
        local each, h = base(list, fill - (many and pager or 0)), 0
        for _j, row in ipairs(list) do
            row.h = max(row.tall, each)
            h = h + row.h
        end
        height = max(height, h)
    end
    height = min(limit, max(height + (many and pager or 0), 1))
    for i, list in ipairs(all) do -- what isn't on screen
        if i ~= page.at then
            for _j, row in ipairs(list) do
                row.label_box:free()
                if row.value_box then row.value_box:free() end
                for _k, line in ipairs(row.lines) do line.box:free() end
            end
        end
    end

    local y, before = 0, nil
    for _i, row in ipairs(all[page.at]) do
        local h, middle = row.h, y + floor(row.h / 2)
        local plain = not row.tint and not row.bad
        if row.tint then self:rect(0, y + px(4), width, h - px(8), "tint", px(16)) end
        if row.bad then self:rect(0, y + px(6), width, h - px(12), "ink", px(15), px(4)) end
        if before and plain and before == "plain" then self:rect(0, y - px(1), width, px(2), "rule") end
        before = plain and "plain" or "marked"
        local tone = row.off and "disabled" or row.bad and "ink" or "accent"
        local text_h = (1 + row.more) * tx(44) + row.count * LINE + (row.count > 0 and tx(4) or 0)
        local top = middle - floor(text_h / 2)
        local first = top + tx(22) -- the middle of the label's first line
        local glyph = px(45)
        self:icon(row.icon == WAITING and WAITING or icon(row.bad and not row.warn and "warning" or row.icon), glyph, px(31) - glyph / 2, first - glyph / 2, tone)
        self:place(row.label_box, left, top)
        local mark = px(38)
        if row.value_box then
            local edge = left + right - left - (row.stop and row.stop_w - px(24) or 0)
            self:place(row.value_box, edge - row.value_w, first - LINE / 2)
            if row.done then
                self:icon(icon(row.none and "info" or "done"), mark, edge - row.value_w - px(10) - mark, first - mark / 2, "accent")
            end
        end
        local ly = top + (1 + row.more) * tx(44) + tx(4)
        for _j, line in ipairs(row.lines) do
            if line.sign then
                self:icon(icon(line.sign), mark, left, ly + (LINE - mark) / 2, line.sign == "warning" and "ink" or "accent")
            end
            self:place(line.box, left + (line.sign and px(48) or 0), ly)
            ly = ly + line.count * LINE
        end
        if row.stop then
            local bw, bh = row.stop_w, max(px(78), tx(66))
            local bx = width - px(10) - bw
            self:rect(bx, middle - bh / 2, bw, bh, "paper", px(16))
            self:rect(bx, middle - bh / 2, bw, bh, "muted", px(16), px(3))
            local label = textBox(self, _("Cancel"), tx(33), bw - px(8), { bold = true, align = "center", lines = 1, pitch = LINE })
            self:place(label, bx + px(4), middle - LINE / 2)
            self:target("cancel:" .. row.id, bx - px(12), y, bw + px(22), h, row.run)
        elseif row.number then
            local cell, bh = px(84), px(72)
            local minus, plus = width - px(10) - row.cells, width - px(10) - cell
            for _j, part in ipairs({ { "minus", minus }, { "plus", plus } }) do
                local name, bx = part[1], part[2]
                local run = not row.off and row[name]
                self:rect(bx, middle - bh / 2, cell, bh, run and "muted" or "rule", px(16), px(3))
                self:icon(icon(name), mark, bx + (cell - mark) / 2, middle - mark / 2, run and "ink" or "disabled")
                if run then self:target(name, bx - px(name == "minus" and 20 or 4), y, px(108), h, run) end
            end
            local nw = plus - minus - cell
            local number = textBox(self, row.number, tx(38), nw - px(8), { bold = true, align = "center", lines = 1, pitch = tx(48),
                fg = row.off and "disabled" or "ink" })
            self:place(number, minus + cell + px(4), middle - tx(24))
        elseif row.check ~= nil then
            local side = px(34)
            self:rect(width - px(47), middle - side / 2, side, side, "accent", px(6), px(3))
            if row.check then self:icon(icon("check"), px(31), width - px(47) + (side - px(31)) / 2, middle - px(31) / 2, "accent") end
        elseif not row.off and not row.still then
            local arrow = px(32)
            self:icon(icon("arrow"), arrow, width - px(19) - arrow / 2, middle - arrow / 2, row.bad and "ink" or row.tint and "accent" or "muted")
        end
        if not row.off then self:target(row.id, 0, y, width, h, row.still and noop or row.run) end
        y = y + h
    end

    if many then
        local top, center, glyph = height - pager, floor(width / 2), px(45)
        local function turn(id, name, target, x, from, to)
            local active = target >= 1 and target <= #all
            self:icon(icon(name), glyph, x - glyph / 2, top + (pager - glyph) / 2, active and "ink" or "rule")
            self:target(id, from, top, to - from, pager, function()
                page.at = target
                page.redraw()
            end, active)
        end
        turn("prev", "back", page.at - 1, center - px(138), 0, center - px(50))
        turn("next", "skip", page.at + 1, center + px(138), center + px(50), width)
        local count = textBox(self, page.at .. " / " .. #all, tx(31), px(100), { fg = "muted", align = "center", lines = 1, pitch = LINE })
        self:place(count, center - px(50), top + (pager - LINE) / 2)
    end
    return width, height
end

-- The plugin's rows by kind, on Home without a book, or nil without the account's.
local function pageItems(plugin, home)
    local all
    if home then
        all = plugin:getSubMenuItems()
    else
        local menu = {}
        plugin:addToMainMenu(menu)
        all = menu.storyteller_sync and menu.storyteller_sync.sub_item_table
    end
    if type(all) ~= "table" then return nil end
    local items = {}
    for _i, item in ipairs(all) do
        local label = labelOf(item)
        local kind = kindOf(label) or not home and kindOf(label, M.BOOK_ROWS)
        if kind and not items[kind] then items[kind] = item end
    end
    return items.server and items.auth and items
end
M.pageItems = pageItems

local function openPage(panel)
    local ui, page = panel.ui, panel._fern_storyteller_page
    if not page then
        local Class = M.pluginClass()
        if not Class then return false end
        local home = not ui.document
        local plugin = ui.storytellersync
        if home then
            plugin = M.standIn(Class, ui)
            M.adopt(plugin, Class)
        end
        local items = plugin and pageItems(plugin, home)
        if not items then return false end
        page = { panel = panel, plugin = plugin, home = home, items = items }
        for _i, item in pairs(items) do item._fern_inline = true end -- its answer is drawn here
        local list = { kobo_title = _(M.TITLE) }
        page.list = list
        function page.redraw()
            if panel.closed or panel.item_table ~= list then return end
            if require("device").screen_saver_mode then return panel:refreshSoon() end
            panel:updateItems(panel.page)
        end
        -- A window opened from the page goes with the panel.
        function page.own(_, window) page.window = window end
        list[1] = { ignored_by_menu_search = true, kobo_widget = function(owner, width)
            if items.sync and items.sync._fern_sync_attach then items.sync._fern_sync_attach(owner) end
            local limit = screen():getHeight() - owner.top - owner.head_h - px(27)
            local fill = owner.min_h - owner.head_h - px(27)
            local row = windows()._row(function(self) return drawPage(self, page, width, limit, fill) end, owner.show_parent)
            row.width, row.height = width, row.dimen.h
            local Device = require("device")
            local group = Device.input.group
            if Device:hasKeys() and group.PgFwd and group.PgBack then
                row.key_events.PageForward = { { group.PgFwd } }
                row.key_events.PageBack = { { group.PgBack } }
            end
            local gesture, free = row.onGesture, row.free
            function row:onGesture(ges)
                local pos, d = ges.pos, self.dimen
                if ges.ges == "swipe" and pos.x >= d.x and pos.x < d.x + d.w and pos.y >= d.y and pos.y < d.y + d.h then
                    local direction = require("ui/bidi").flipDirectionIfMirroredUILayout(ges.direction)
                    if direction == "west" and self:control("next") then return self:activate("next") end
                    if direction == "east" and self:control("prev") then return self:activate("prev") end
                    return
                end
                return gesture(self, ges)
            end
            function row:free()
                if panel.closed and page.window and not page.window.closed then page.window:close() end
                free(self)
            end
            return row
        end }
        panel._fern_storyteller_page = page
        pages[page] = true
    end
    panel:onMenuSelect({ text = _(M.TITLE), menu_item_id = "fern_storyteller", sub_item_table = page.list })
    return true
end
package.loaded.fern_panel_pages = package.loaded.fern_panel_pages or {}
package.loaded.fern_panel_pages.storyteller = { open = openPage }

local link_ok, link_problem = pcall(dofile, directory .. "FernBookLink.lua")
if not link_ok then logger.warn("Fern Storyteller account: Link this book unavailable:", link_problem) end


package.loaded.fern_storyteller_account = M
return M
