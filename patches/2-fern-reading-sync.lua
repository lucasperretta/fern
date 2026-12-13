--[[
Fern reading: progress sync rows stay where the reader was and answer on
their own row (U9, R38; gallery QR22 and K4, approved).

In a book's panel, More › Storyteller and More › Libraries & services ›
Progress sync:
- "Sync now", "Push progress now", "Pull progress now" (Storyteller) and
  "Push progress from this device now", "Pull progress from other devices
  now" (Progress sync) keep the panel open. The row says what happened:
  "Checking… · Cancel" while it works (Wi-Fi coming up, the server), then "Pushed",
  "In sync", "Moved to p. N" (the page behind the panel moved) or "None
  saved". The plugin's success boxes ("Progress has been pushed." and the
  like) are dropped: the row is the answer (U2). Errors and the plugin's
  questions (which position to keep) still open over the panel, because
  they need the reader.
- "Link this book" (Storyteller) opens its book list over the kept panel;
  the row's own label then names the linked book, and the "Linked to" box
  is dropped.
- "Sync on open and close" (Storyteller, Fern's own row) no longer covers
  the panel with "Reopen the book to apply this setting.": the row itself
  says "after reopening" while its switch differs from the value the book
  opened with (R17: the condition the reader can't see, next to its
  control).
Tap a waiting row again to cancel; a sent Keep Kobo save says "Saving…"
and is reported, not cancelled. Closing the panel clears its answers,
keeps a queued Push or bookmark worker going, and lets a sent Progress sync
Pull finish for the same book.

Rows are matched by their own label, wherever the plugin puts them, and
only rows with a callback and no sub-menu are touched. A plugin that is
absent or renamed is left as it is. kobo_reader_sheets_off gives stock.
]]
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local M = {}

local function disabled()
    return G_reader_settings and G_reader_settings:isTrue("kobo_reader_sheets_off")
end

-- Plugin name → its rows that stay open and answer on the row, by their
-- (untranslated) label.
M.ROWS = {
    storytellersync = { "Sync now", "Push progress now", "Pull progress now" },
    kosync = { "Push progress from this device now", "Pull progress from other devices now" },
}
M.STAY = M.ROWS -- earlier name, kept for callers
M.LINK_ROW = { "Link this book", "Book Linked (%1)", "Book Linked (%1 %2)" }
M.REOPEN_ROW = "Sync on open and close"
M.REOPEN_MESSAGE = "Reopen the book to apply this setting."
M.REOPEN_VALUE = "after reopening"

-- The plugins' own messages (untranslated) and what the row says instead.
-- "moved" says "Moved to p. N" when the page changed, else "In sync".
-- Anything else (errors, questions, the book list) opens as before.
M.MESSAGES = {
    ["Progress has been pushed."] = "pushed",
    ["Progress pushed."] = "pushed",
    ["Kobo position saved to Storyteller."] = "pushed",
    ["Progress has been synchronized."] = "moved",
    ["Progress synchronized."] = "moved",
    ["The progress has already been synchronized."] = "insync",
    ["Latest progress is coming from this device."] = "insync",
    ["Already in sync."] = "insync",
    ["Position hasn't changed. Skipping sync."] = "insync",
    ["No progress found for this document."] = "none",
    ["No progress found on server."] = "none",
    ["No position data on server."] = "none",
    ["No bookmark on Storyteller yet."] = "none",
    -- The native pull runs first. If it gave an answer, the row is already finished.
    ["Server has a newer position. Pulling newest..."] = "none",
    ["Fetching books from server…"] = "checking",
    ["Linked to: %1"] = "linked",
}
M.VALUES = {
    checking = "Checking…", pushed = "Pushed", insync = "In sync", none = "None saved", moved = "Moved to p. %1",
}
-- An answer waits at most this long (seconds) for the plugin's message.
M.WAIT = 300

local function walk(items, fn, depth)
    if type(items) ~= "table" or (depth or 0) > 6 then return end
    for _i, item in ipairs(items) do
        if type(item) == "table" then
            fn(item)
            walk(item.sub_item_table, fn, (depth or 0) + 1)
        end
    end
end

-- Run fn(...) while UIManager:show drops a widget whose text is `text`.
function M.withoutMessage(text, fn, ...)
    local ok_ui, UIManager = pcall(require, "ui/uimanager")
    if not ok_ui or type(UIManager) ~= "table" or type(UIManager.show) ~= "function" then return fn(...) end
    local show = UIManager.show
    UIManager.show = function(self, widget, ...)
        if type(widget) == "table" and widget.text == text then return end
        return show(self, widget, ...)
    end
    local out = { n = 0 }
    local function keep(...)
        out.n = select("#", ...)
        for i = 1, out.n do out[i] = (select(i, ...)) end
    end
    keep(pcall(fn, ...))
    UIManager.show = show
    if not out[1] then error(out[2], 0) end
    return unpack(out, 2, out.n)
end

-- The kind of a plugin message, or nil.
function M.kindOf(text)
    if type(text) ~= "string" then return nil end
    for message, kind in pairs(M.MESSAGES) do
        local translated = _(message)
        if translated:find("%1", 1, true) then
            local pattern = "^" .. translated:gsub("[%%%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%%%1", ".+") .. "$"
            if text:match(pattern) then return kind end
        elseif text == translated then
            return kind
        end
    end
end

local function currentPage(plugin)
    local ui = plugin and plugin.ui
    if ui and ui.getCurrentPage then
        local ok, page = pcall(ui.getCurrentPage, ui)
        if ok then return page end
    end
end

local UIManager = require("ui/uimanager")

local function waiting()
    return T(_("%1 · Cancel"), _(M.VALUES.checking))
end

function M.repaint(p)
    if p.running or not (p.menu and p.menu.updateItems) then return end
    local ok, err = pcall(p.menu.updateItems, p.menu)
    if not ok then logger.warn("Fern reading sync:", err) end
end

local function finish(p, value)
    if p.timeout then
        if UIManager.unschedule then UIManager:unschedule(p.timeout) end
        p.timeout = nil
    end
    if p.comparison and p.comparison._fern_sync_job == p then
        p.comparison._fern_sync_job = nil
    end
    if p.item._fern_job ~= p then return end
    p.item._fern_job = nil
    p.item._fern_value = value
    M.repaint(p)
end

local function cancel(p)
    p.cancelled = true
    local book_sync = p.plugin.book_sync
    if p.worker and book_sync then
        if book_sync.keep_kobo_job == p.worker then
            book_sync:cancelKeepKobo()
        elseif book_sync.compare_job == p.worker then
            book_sync:cancelComparison()
        end
    end
    finish(p)
end

-- Associate a native callback with the row that started it. No other
-- operation's messages or callbacks can answer this row.
local function run(p, callback, ...)
    local previous, in_network = M.active, p.in_network
    M.active, p.in_network = p, false
    local ok, result = pcall(callback, ...)
    M.active, p.in_network = previous, in_network
    if not ok then error(result, 0) end
    return result
end

local function continuation(p, callback, survives_close, sent_push)
    p.deferred = true
    return function(...)
        if (not p.cancelled or sent_push) and (not p.closed or survives_close) then
            return run(p, callback, ...)
        end
    end
end

local function runNetwork(p, callback, ...)
    local in_network = p.in_network
    p.in_network = true
    local ok, result = pcall(callback, ...)
    p.in_network = in_network
    if not ok then error(result, 0) end
    return result
end

-- Both plugins can resume a manual sync once their native Wi-Fi flow finishes.
local function wrapNetwork()
    local ok, NetworkMgr = pcall(require, "ui/network/manager")
    if not ok then return end
    for _, name in ipairs({ "willRerunWhenOnline", "willRerunWhenWifiReady" }) do
        local native = NetworkMgr[name]
        local marker = "_fern_sync_" .. name
        if native and not NetworkMgr[marker] then
            NetworkMgr[marker] = true
            NetworkMgr[name] = function(self, callback, ...)
                local p = M.active
                if not p or type(callback) ~= "function" then return native(self, callback, ...) end
                local deferred = p.deferred
                local later = runNetwork(p, native, self, continuation(p, callback, p.push), ...)
                if not later then p.deferred = deferred end
                return later
            end
        end
    end
end

-- KOSync uses Turbo HTTP; its callback is delivered outside the menu call.
local function wrapKOSyncClient()
    local ok, Client = pcall(require, "KOSyncClient")
    if not ok or Client._fern_sync then return end
    Client._fern_sync = true
    for name, index in pairs({ update_progress = 9, get_progress = 4 }) do
        local native = Client[name]
        if native then
            Client[name] = function(self, ...)
                local p = M.active
                local callback = select(index, ...)
                if not p or p.plugin.name ~= "kosync" or type(callback) ~= "function" then
                    return native(self, ...)
                end
                local args = { ... }
                -- A sent push can still need to save failed progress for retry.
                local updating = name == "update_progress"
                if updating then
                    args[index] = continuation(p, callback, true, true)
                else
                    local ui = p.plugin.ui
                    local document = ui and ui.document
                    p.kosync_pull = true
                    args[index] = continuation(p, function(...)
                        if document and ui.document == document then return callback(...) end
                    end, true)
                end
                return native(self, unpack(args, 1, select("#", ...)))
            end
        end
    end
end

-- Preserve the native 409 fallback for the open row. A queued Push can
-- still send after close or after a newer Push, without moving the reader.
local function wrapStorytellerPull(plugin)
    local engine = plugin.engine
    if not engine or not engine.pullProgress or engine._fern_sync_pull then return end
    local pull = engine.pullProgress
    engine._fern_sync_pull = true
    engine.pullProgress = function(self, ...)
        local p = M.active
        if p and p.plugin == plugin and p.push
                and (p.closed or (p.menu and p.menu_items ~= p.menu._fern_sync_items)
                    or (p.expired and p.item._fern_job ~= p)) then return end
        return pull(self, ...)
    end
end

local function wrapBookmarkJob()
    local ok, Job = pcall(require, "StorytellerBookmarkJob")
    if not ok or Job._fern_sync or not Job.start then return end
    Job._fern_sync = true
    local start = Job.start
    Job.start = function(work, done, ...)
        local p = M.active
        if not p or p.plugin.name ~= "storytellersync" then return start(work, done, ...) end
        local worker = start(work, continuation(p, function(...)
            p.deferred = false
            done(...)
            if not p.deferred then finish(p) end
        end, true), ...)
        p.worker = worker
        if worker and p.comparison then p.comparison._fern_sync_job = p end
        -- Cancel stops the Keep Kobo check. Once the write is sent, the row
        -- waits for Storyteller's answer instead.
        p.observing_save = worker and p.comparison and p.comparison.keep_kobo_saving and true or nil
        local value = p.observing_save and _("Saving…") or waiting()
        if worker and p.item._fern_job == p and p.item._fern_value ~= value then
            p.item._fern_value = value
            M.repaint(p)
        end
        return worker
    end
end

-- Turning Wi-Fi on continues the row's existing job. It is not the
-- reading-position choice and must not clear the pending request.
local function trackWifiPrompt(p, widget)
    local accept, dismiss = widget.ok_callback, widget.cancel_callback
    widget.ok_callback = function(...)
        if not p.cancelled and (not p.closed or p.push) then
            return run(p, runNetwork, p, accept, ...)
        end
    end
    widget.cancel_callback = function(...)
        cancel(p)
        if dismiss then return dismiss(...) end
    end
end

local function trackChoice(p, widget)
    p.deferred = true
    p.choice = true
    p.choice_widget = widget
    p.item._fern_value = nil
    if p.timeout and UIManager.unschedule then UIManager:unschedule(p.timeout) end
    M.repaint(p)
    local dismiss = widget.tap_close_callback
    widget.tap_close_callback = function(...)
        finish(p)
        if dismiss then return dismiss(...) end
    end
    for _, row in ipairs(widget.buttons or {}) do
        for _, button in ipairs(row) do
            if button.callback then
                local callback = button.callback
                button.callback = function(...)
                    if p.cancelled or p.closed then return end
                    p.choice = false
                    p.choice_widget = nil
                    p.deferred = false
                    local result = run(p, callback, ...)
                    if not p.deferred then finish(p) end
                    return result
                end
            end
        end
    end
    for _, field in ipairs({ "ok_callback", "cancel_callback" }) do
        if widget[field] then
            local callback = widget[field]
            widget[field] = function(...)
                if p.cancelled or p.closed then return end
                p.choice = false
                p.choice_widget = nil
                p.deferred = false
                local result = run(p, callback, ...)
                if not p.deferred then finish(p) end
                return result
            end
        end
    end
end

local show = UIManager.show
function UIManager:show(widget, ...)
    local p = M.active
    if p and p.cancelled then return end
    if p and type(widget) == "table" and not disabled() then
        local kind = M.kindOf(widget.text)
        if kind == "moved" then
            local page = currentPage(p.plugin)
            local value = page and p.page and page ~= p.page and T(_(M.VALUES.moved), page) or _(M.VALUES.insync)
            finish(p, value)
            return
        elseif kind then
            if kind ~= "checking" then
                finish(p, M.VALUES[kind] and _(M.VALUES[kind]))
            end
            return
        elseif p.closed and p.kosync_pull then
            return
        elseif p.in_network then
            if widget.ok_callback then trackWifiPrompt(p, widget) end
        elseif widget.tag ~= "NetworkMgr" then
            if widget.buttons or widget.ok_callback then
                if p.closed then
                    local book_sync = p.plugin.book_sync
                    -- The dialog never reached the window stack. Closing it
                    -- through UIManager would queue a flash for its frame.
                    if book_sync and book_sync.dialog == widget then book_sync.dialog = nil end
                    return
                end
                trackChoice(p, widget)
            elseif type(widget.text) == "string" then
                finish(p)
            end
        end
    end
    return show(self, widget, ...)
end

-- Storyteller defers the book picker fetch before presenting the list.
local schedule = UIManager.scheduleIn
if schedule then
    function UIManager:scheduleIn(delay, callback, ...)
        local p = M.active
        if p and p.link and not p.deferred then callback = continuation(p, callback) end
        return schedule(self, delay, callback, ...)
    end
end

local function hasComparisonWorker(p)
    local book_sync = p.comparison
    return book_sync and p.worker and (book_sync.compare_job == p.worker or book_sync.keep_kobo_job == p.worker)
end

local function attach(p, item, menu)
    p.item, p.menu, p.closed = item, menu, false
    item._fern_job = p
    item._fern_menu = menu
    item._fern_value = p.observing_save and _("Saving…") or waiting()
    if not menu then return end
    if not menu._fern_sync_items then
        menu._fern_sync_items = {}
        local close = menu.onCloseWidget
        menu.onCloseWidget = function(m, ...)
            for it in pairs(m._fern_sync_items) do
                local job = it._fern_job
                if job and job.menu == m then
                    job.closed = true
                    job.menu = nil
                    if hasComparisonWorker(job) then
                        it._fern_job = nil
                    else
                        finish(job)
                    end
                    local choice = job.choice_widget
                    local book_sync = job.plugin.book_sync
                    if choice and book_sync and book_sync.dialog == choice then
                        book_sync:dismiss()
                    end
                end
                if it._fern_menu == m then
                    it._fern_menu = nil
                    it._fern_value = nil
                end
            end
            m._fern_sync_items = {}
            if close then return close(m, ...) end
        end
    end
    p.menu_items = menu._fern_sync_items
    p.menu_items[item] = true
end

function M.answering(item, plugin, link)
    local callback = item.callback
    item._fern_sync = true
    item.keep_menu_open = true
    local value_of = item.mandatory_func
    item.mandatory_func = function()
        if item._fern_value then return item._fern_value end
        if value_of then return value_of() end
    end
    if plugin.name == "storytellersync" and item.text == _("Sync now") then
        -- Stock TouchMenu draws the label but does not read mandatory_func.
        local text_of = item.text_func
        item.text_func = function()
            if not disabled() and G_reader_settings and G_reader_settings:isTrue("kobo_menu_panel_off")
                    and (item._fern_value == waiting() or item._fern_value == _("Saving…")) then
                return item._fern_value
            end
            return text_of and text_of() or item.text
        end
        item._fern_sync_attach = function(menu)
            if type(menu) ~= "table" or disabled() then return end
            local book_sync = plugin.book_sync
            local job = book_sync and book_sync._fern_sync_job
            if job and job.closed and hasComparisonWorker(job) then
                attach(job, item, menu)
                return job
            end
        end
    end
    item.callback = function(menu, ...)
        if disabled() then return callback(menu, ...) end
        local pending = item._fern_job
        if pending and not pending.expired then
            if not pending.observing_save then cancel(pending) end
            return
        end
        -- Stock has no attach hook when it draws the row. Reveal a hidden
        -- check on the first tap so Cancel can only act on a visible check.
        local reattached = item._fern_sync_attach and item._fern_sync_attach(menu)
        if reattached then
            M.repaint(reattached)
            return
        end
        wrapNetwork()
        if plugin.name == "kosync" then
            wrapKOSyncClient()
        else
            wrapBookmarkJob()
            wrapStorytellerPull(plugin)
        end

        local push = item.text == _("Push progress now") or item.text == _("Push progress from this device now")
        local p = { plugin = plugin, page = currentPage(plugin), running = true, link = link, push = push }
        attach(p, item, type(menu) == "table" and menu or nil)

        local action = callback
        local book_sync = plugin.book_sync
        if item._fern_sync_attach and book_sync and book_sync.active and book_sync.compareAsync then
            p.comparison = book_sync
            if book_sync.keep_kobo_job then
                -- An automatic Keep Kobo save already owns the worker.
                p.observing_save, p.running = true, false
                item._fern_value = _("Saving…")
                if schedule then
                    p.timeout = function()
                        if book_sync.keep_kobo_job then
                            schedule(UIManager, 0.25, p.timeout)
                        else
                            p.timeout = nil
                            finish(p)
                        end
                    end
                    schedule(UIManager, 0.25, p.timeout)
                end
                M.repaint(p)
                return
            end
            action = function()
                return book_sync:compareAsync(function() return not p.closed end)
            end
        end
        local ok, result = pcall(run, p, action, menu, ...)
        if not ok or not p.deferred then
            finish(p)
        end
        if item._fern_job == p and schedule and not p.choice then
            p.timeout = function()
                if p.push then
                    -- Clear the wait, keeping the row available for a late
                    -- answer until the panel closes or a new Push starts.
                    p.timeout, p.expired = nil, true
                    if item._fern_job == p then
                        item._fern_value = nil
                        M.repaint(p)
                    end
                else
                    cancel(p)
                end
            end
            schedule(UIManager, M.WAIT, p.timeout)
        end
        p.running = false
        M.repaint(p)
        if not ok then error(result, 0) end
        return result
    end
end

local function labelOf(item)
    if item.text then return item.text end
    if type(item.text_func) == "function" then
        local ok, text = pcall(item.text_func)
        if ok then return text end
    end
end

local function isLinkRow(item)
    local label = labelOf(item)
    if type(label) ~= "string" then return false end
    for _i, form in ipairs(M.LINK_ROW) do
        local translated = _(form)
        local pattern = "^" .. translated:gsub("[%%%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%%%%d", ".+") .. "$"
        if label == translated or label:match(pattern) then return true end
    end
    return false
end

-- Adjust one plugin's menu rows in place.
function M.adjust(name, items, plugin)
    local rows = {}
    for _i, label in ipairs(M.ROWS[name] or {}) do rows[_(label)] = true end
    walk(items, function(item)
        if item._fern_sync or item.sub_item_table or type(item.callback) ~= "function" then return end
        local text = item.text
        if rows[text] and not item.checked_func then
            M.answering(item, plugin)
        elseif name == "storytellersync" and not item.checked_func and isLinkRow(item) then
            M.answering(item, plugin, true)
        elseif name == "storytellersync" and text == _(M.REOPEN_ROW) and type(item.checked_func) == "function" then
            item._fern_sync = true
            local ok, at_open = pcall(item.checked_func)
            local callback = item.callback
            item.callback = function(...)
                return M.withoutMessage(_(M.REOPEN_MESSAGE), callback, ...)
            end
            item.mandatory_func = function()
                local okc, now_on = pcall(item.checked_func)
                if ok and okc and now_on ~= at_open then return _(M.REOPEN_VALUE) end
            end
        end
    end)
end

-- Wrap a plugin class's addToMainMenu once, before its instance is made.
function M.wrapPlugin(plugin)
    if type(plugin) ~= "table" or plugin._fern_sync_wrapped then return end
    local name = plugin.name
    if not M.ROWS[name] or type(plugin.addToMainMenu) ~= "function" then return end
    plugin._fern_sync_wrapped = true
    local add = plugin.addToMainMenu
    plugin.addToMainMenu = function(self, menu_items, ...)
        -- Only the entries this plugin adds are adjusted, not other menus'.
        local before = {}
        if type(menu_items) == "table" then
            for key, entry in pairs(menu_items) do before[key] = entry end
        end
        local result = add(self, menu_items, ...)
        if not disabled() and type(menu_items) == "table" then
            for key, entry in pairs(menu_items) do
                if before[key] ~= entry and type(entry) == "table" and type(entry.sub_item_table) == "table" then
                    local ok, err = pcall(M.adjust, name, entry.sub_item_table, self)
                    if not ok then logger.warn("Fern reading sync:", err) end
                end
            end
        end
        return result
    end
end

local ok_pl, PluginLoader = pcall(require, "pluginloader")
if ok_pl and type(PluginLoader) == "table" and type(PluginLoader.createPluginInstance) == "function" then
    local create = PluginLoader.createPluginInstance
    PluginLoader.createPluginInstance = function(self, plugin, ...)
        pcall(M.wrapPlugin, plugin)
        return create(self, plugin, ...)
    end
else
    logger.warn("Fern reading sync: no PluginLoader")
end

package.loaded.fern_reading_sync = M
return M
