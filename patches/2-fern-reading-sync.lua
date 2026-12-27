--[[
Fern reading: progress sync rows stay where the reader was and answer on
their own row (U9, R38; gallery QR22 and K4, approved).

In a book's panel, Accounts › Storyteller and Accounts › Progress sync:
- "Sync now", "Push progress now", "Pull progress now" (Storyteller) and
  "Push progress from this device now", "Pull progress from other devices
  now" (Progress sync) keep the panel open. The row says what happened:
  "Checking…" with Cancel while it works, then "Pushed", "In sync", "Moved to
  p. N" (the page behind the panel moved) or "None saved". The plugin's
  success boxes are dropped: the row is the answer (U2). The plugin's
  questions (which position to keep) still open over the panel, because they
  need the reader.
- What goes wrong with a Storyteller row stands on the row too, with Retry or
  Sign in. Only without the row (the panel is closed, or the stock list shows)
  a window says it. Progress sync's errors open as KOReader draws them.
- "Link this book" waits on its row and opens its list over the kept panel.
- "Sync on open and close" (Storyteller, Fern's own row) no longer covers the
  panel with "Reopen the book to apply this setting.": the row says so while
  its switch differs from the value the book opened with (R17: the condition
  the reader can't see, next to its control).
Tap a waiting row again to cancel; a sent Keep Kobo save says "Saving…" and is
reported, not cancelled. Closing the panel clears its answers, keeps a queued
Push or bookmark worker going, and lets a sent Progress sync Pull finish for
the same book.
"Sync now" checks in a worker, so the reader stays usable. When Storyteller
holds another place, its question opens even with the panel closed meanwhile,
over the book; in sync, nothing opens then. A check whose page was turned
meanwhile, as narration does, runs again for the new page: three checks in
all, then the plugin's own. A check in the worker opens nothing over the Sleep
screen or the listening lock screen: the next "Sync now" asks.
Without Wi-Fi "Sync now" turns it on at once and then checks; Cancel turns it
off again. Nothing else here starts Wi-Fi.
What the plugin says of a save or a check nobody waits for on a row, when it
went well, is dropped: only problems open a window.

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
-- Checks in a worker for one tap on Sync now, in all, while the page keeps turning.
M.CHECKS = 3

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

-- What went wrong, as the plugin says it, and how Fern does: the kind of the row's answer and its text.
local FAILED, UNSAVED = "Could not check Storyteller. Check Wi-Fi and the book link.",
    "Could not confirm the Storyteller save. The Kobo position was kept."
M.PROBLEMS = {
    [FAILED] = "failed",
    ["Could not check Storyteller. The Kobo position was kept."] = "failed",
    [UNSAVED] = "failed",
    ["Storyteller denied access. The Kobo position was kept."] = "denied",
    ["This book is not linked to a Storyteller book. Use 'Link this book' from the menu."] = "unlinked",
    ["Please login first."] = "signed_out",
}
M.NOT_LINKED = "This book is not linked to a Storyteller book. Link it in the last row."
-- What a check of the plugin's own, with no row, says when all is well. The page or the sync icon shows it.
M.QUIET = {}
for _i, text in ipairs({ "Kobo position saved to Storyteller.", "Progress synchronized.", "Progress pushed.", "Already in sync.",
        "No bookmark on Storyteller yet.", "Saving the Kobo position to Storyteller…" }) do M.QUIET[text] = true end

-- push: the message answers Push progress now.
function M.problemOf(text, push)
    if type(text) ~= "string" then return nil end
    for message, kind in pairs(M.PROBLEMS) do
        if text == _(message) then return kind, kind == "unlinked" and _(M.NOT_LINKED) or text end
    end
    local before = _("Sync error: %1"):match("^(.-)%%1")
    if before and before ~= "" and text:sub(1, #before) == before then return "failed", _(push and UNSAVED or FAILED) end
end

local function account() return package.loaded.fern_storyteller_account end

local function currentPage(plugin)
    local ui = plugin and plugin.ui
    if ui and ui.getCurrentPage then
        local ok, page = pcall(ui.getCurrentPage, ui)
        if ok then return page end
    end
end

local Device = require("device")
local UIManager = require("ui/uimanager")

local function waiting()
    return T(_("%1 · Cancel"), _(M.VALUES.checking))
end

function M.repaint(p)
    if p.running or not (p.menu and p.menu.updateItems) then return end
    local ok, err = pcall(p.menu.updateItems, p.menu)
    if not ok then logger.warn("Fern reading sync:", err) end
end

-- The Sleep screen or Audiobook Read-Along's listening lock screen is up.
local function covered()
    local LockScreen = package.loaded["audiobook_lockscreen"]
    return Device.screen_saver_mode or LockScreen and LockScreen.isLocked()
end

-- What the Storyteller page draws for the row (FernStorytellerAccount.lua). The stock list draws _fern_value.
local function setAnswer(item, kind, value, text)
    item._fern_answer = kind and { kind = kind, value = value, text = text } or nil
end

local function saving(p)
    p.item._fern_value = _("Saving…")
    setAnswer(p.item, "saving", _("Saving…"), _("Already sent. It can’t be canceled."))
end

-- text: "Checking…" or "Waiting for Wi-Fi…".
local function wait(p, text)
    p.item._fern_value = T(_("%1 · Cancel"), text or _(M.VALUES.checking))
    setAnswer(p.item, "wait", text or _(M.VALUES.checking))
end

-- The sync icon belongs to the request, even after its panel goes away.
-- Closing the book can stop its worker without delivering a result.
local function turnBook(p)
    local sign, plugin = package.loaded.kobo_status_sign, p.plugin
    if type(sign) ~= "table" or not sign.turnBook or not (plugin.ui and plugin.ui.document) then return end
    if plugin._fern_end_turn then plugin._fern_end_turn() end
    local active = true
    local ok, stop = pcall(sign.turnBook, function()
        return active and not p.cancelled and not plugin.book_sync.closed and not Device.screen_saver_mode
    end)
    if not ok or type(stop) ~= "function" then active = false; return end
    local restore = {}
    local function done()
        if not active then return end
        active = false
        p.end_turn, plugin._fern_end_turn = nil, nil
        for _, undo in pairs(restore) do undo() end
        pcall(stop)
    end
    p.end_turn, plugin._fern_end_turn = done, done
    local function watch(event)
        local native, original = plugin[event], rawget(plugin, event)
        local function handle(...)
            if event == "registerEvents" then
                -- Changing Automatically sync replaces these two handlers.
                native(...)
                watch("onSuspend")
                watch("onCloseDocument")
                return
            end
            done()
            if native then return native(...) end
        end
        plugin[event] = handle
        restore[event] = function()
            if plugin[event] == handle then plugin[event] = original end
        end
    end
    watch("onSuspend")
    watch("onCloseDocument")
    watch("onCloseWidget")
    if plugin.registerEvents then watch("registerEvents") end
end

local function finish(p, value, kind, text)
    if p.end_turn then p.end_turn() end
    if p.timeout then
        if UIManager.unschedule then UIManager:unschedule(p.timeout) end
        p.timeout = nil
    end
    if p.comparison and p.comparison._fern_sync_job == p then
        p.comparison._fern_sync_job = nil
    end
    local kept = p.plugin.book_sync
    if kept and kept._fern_sync_job == p then kept._fern_sync_job = nil end
    if p.item._fern_job ~= p then return end
    p.item._fern_job = nil
    p.item._fern_value = value
    setAnswer(p.item, kind or value and "done", value, text)
    M.repaint(p)
end

-- A problem of a Storyteller row, on the row.
local function fail(p, kind, text)
    local value = kind == "failed" and _("Retry") or kind == "denied" and _("Sign in") or nil
    finish(p, value, kind, text)
end

local function cancel(p)
    p.cancelled = true
    if p.connection then p.connection:cancel() end
    if p.link and p.worker then p.worker() end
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

-- A problem no row can say, because none asked or its page is gone: one window, with what to do next. Nothing opens
-- over the Sleep screen or the listening lock screen. Returns whether that is settled here.
local window
function M.notice(plugin, kind, text)
    local Account = account()
    if not (Account and Account.window and plugin) then return false end
    if covered() or window and not window.closed then return true end
    local lines, button, icon = { { text = text, bold = true } }, nil, "book-action-warning"
    if kind == "failed" then
        button = Account.main("retry", _("Retry"), function() M.syncNow(plugin) end)
    elseif kind == "denied" then
        lines[2] = { text = _("Sign in with an account that can open this book.") }
        button = Account.main("signin", _("Sign in"), function() Account.signIn(plugin) end)
    elseif kind == "unlinked" then
        lines, icon = { { text = _("Link this book to share its reading position."), bold = true } }, Account.icon("link")
        button = Account.main("link", _("Link this book"), function()
            local Link = package.loaded.fern_book_link
            if Link then Link.again(plugin) else require("StorytellerBookLink").showBookLinkDialog(plugin) end
        end)
    else
        lines, icon = { { text = _("Sign in to share your reading position."), bold = true } }, Account.icon("account")
        button = Account.main("signin", _("Sign in"), function() Account.signIn(plugin) end)
    end
    window = Account.window{ title = _("Reading position"), icon = icon, lines = lines,
        actions = { Account.closing(), button }, onClose = function() window = nil end }
    return true
end

-- A problem of a Storyteller row: on the row while its page is there, else in a window.
local function problem(p, kind, text)
    if p.menu and not p.closed and p.item._fern_inline and p.item._fern_job == p and kind ~= "signed_out" then
        fail(p, kind, text)
        return true
    end
    finish(p)
    return M.notice(p.plugin, kind, text)
end

-- Associate a native callback with the row that started it. No other
-- operation's messages or callbacks can answer this row.
local function run(p, callback, ...)
    local previous, in_network = M.active, p.in_network
    M.active, p.in_network = p, false
    local ok, result = pcall(callback, ...)
    M.active, p.in_network = previous, in_network
    if not ok then
        if p.end_turn then p.end_turn() end
        error(result, 0)
    end
    return result
end

-- What a check of Sync now is about. The plugin drops the answer, without a
-- word, when any of it changed meanwhile.
local function subject(p)
    local ui, settings = p.plugin.ui or {}, p.plugin.settings or {}
    return { ui.document or false, ui.doc_settings or false, settings.server_url or false, settings.auth_token or false,
        p.plugin.fern_sync_target or false,
        ui.doc_settings and ui.doc_settings.readSetting and ui.doc_settings:readSetting("storyteller_book_uuid") or false }
end

local function sameSubject(p, target)
    for i, value in ipairs(subject(p)) do if value ~= target[i] then return false end end
    return true
end

local function continuation(p, callback, survives_close, sent_push)
    p.deferred = true
    return function(...)
        if (not p.cancelled or sent_push) and (not p.closed or survives_close) then
            -- A tap waiting for Wi-Fi belongs to this edition and sign-in.
            -- A write already sent still gets its answer.
            if p.push_target and not sameSubject(p, p.push_target) then return finish(p) end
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
                if p.name == "storytellersync" and p.push then p.push_target = subject(p) end
                local deferred = p.deferred
                local later = runNetwork(p, native, self, continuation(p, callback, p.push), ...)
                if not later then p.deferred = deferred end
                return later
            end
        end
    end
end

-- With KOReader's DUSE_TURBO_LIB on, KOSync's answer comes after the menu call.
-- Off, as KOReader ships it, the request holds the reader until it is answered.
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
                if not p or p.name ~= "kosync" or type(callback) ~= "function" then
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

local function startCheck(p)
    local book_sync = p.comparison
    p.checks = (p.checks or 0) + 1
    -- The plugin's own check, when the page turns faster than Storyteller
    -- answers, or without Wi-Fi: there it returns at once and asks when Wi-Fi
    -- is back, which the check in a worker would not.
    if p.checks > M.CHECKS or not require("ui/network/manager"):isConnected() then return book_sync:compare(true) end
    p.check = { subject = subject(p), position = book_sync:localPosition() }
    return book_sync:compareAsync(function() return not covered() end)
end

-- The answer is about a page that was turned since, in the same book and account.
local function pageTurned(p, check)
    if not check or p.comparison.closed then return false end
    if not sameSubject(p, check.subject) then return false end
    return not require("LocatorHelper").locatorsEqual(p.comparison:localPosition(), check.position)
end

local function wrapBookmarkJob()
    local ok, Job = pcall(require, "StorytellerBookmarkJob")
    if not ok or Job._fern_sync or not Job.start then return end
    Job._fern_sync = true
    local start = Job.start
    Job.start = function(work, done, ...)
        local p = M.active
        if not p or p.name ~= "storytellersync" then return start(work, done, ...) end
        local worker = start(work, continuation(p, function(result, ...)
            local turned = pageTurned(p, p.check)
            p.deferred, p.check = false, nil
            done(result, ...)
            if turned and not covered() then
                if result and result.remote then
                    startCheck(p)
                else
                    UIManager:show(require("ui/widget/infomessage"):new{
                        text = _("Could not check Storyteller. Check Wi-Fi and the book link."), timeout = 3 })
                end
            end
            if not p.deferred then finish(p) end
        end, not p.link), ...)
        p.worker = worker
        if worker and p.comparison then p.comparison._fern_sync_job = p end
        -- Cancel stops the Keep Kobo check. Once the write is sent, the row
        -- waits for Storyteller's answer instead.
        p.observing_save = worker and p.comparison and p.comparison.keep_kobo_saving and true or nil
        local value = p.observing_save and _("Saving…") or waiting()
        if worker and p.item._fern_job == p and p.item._fern_value ~= value then
            if p.observing_save then saving(p) else wait(p) end
            M.repaint(p)
        end
        return worker
    end
end

-- Sync now without Wi-Fi turns it on at once, without a question. Only this row does: Push and Pull keep KOReader's
-- own question, and the automatic path is unchanged. go() is the check. Returns false when it can't be started here.
local function connectFirst(p, go)
    local Account, NetworkMgr = account(), require("ui/network/manager")
    local book_sync = p.plugin.book_sync
    local inherited = book_sync.takeWifi and book_sync:takeWifi()
    if not (Account and Account.connect) or not inherited and NetworkMgr:isConnected() then return false end
    p.deferred = true
    local target = subject(p)
    local attempt = Account.connect(function()
        p.connection = nil
        if p.cancelled then return end
        if book_sync.closed or not sameSubject(p, target) then return finish(p) end
        p.deferred, p.page = false, currentPage(p.plugin)
        if p.item._fern_job == p then
            wait(p)
            M.repaint(p)
        end
        local ok, err = pcall(run, p, go)
        if not ok then logger.warn("Fern reading sync:", err) end
        if not ok or not p.deferred then finish(p) end
    end, function(reason)
        p.connection = nil
        if p.cancelled then return end
        if reason == "failed" and not book_sync.closed and sameSubject(p, target) then return problem(p, "failed", _(FAILED)) end
        finish(p)
        if reason == "radio" then NetworkMgr.quietWifi:noticeRadioFault(true) end
    end, inherited)
    if not attempt then
        p.deferred = false
        return false
    end
    if not attempt.over then
        p.connection = attempt
        book_sync._fern_sync_job = p
        wait(p, _("Waiting for Wi-Fi…"))
    end
    return true
end

-- An automatic save that is being sent goes first: the check then reads what it wrote.
local function afterSave(p, go)
    p.deferred, p.waiting_save = true, true
    p.comparison._fern_sync_job = p
    local target = subject(p)
    local left = 100 -- 25 s, as StorytellerBookSync.lua waits for it
    local function step()
        if p.cancelled or p.comparison._fern_sync_job ~= p then return end
        if p.comparison.closed or covered() or not require("ui/network/manager"):isConnected() then return finish(p) end
        if not sameSubject(p, target) then return finish(p) end
        left = left - 1
        if p.comparison.auto_job_writes and left > 0 then return UIManager:scheduleIn(0.25, step) end
        p.waiting_save = nil
        if p.comparison.auto_job_writes then return problem(p, "failed", _(FAILED)) end
        p.deferred = false
        local ok, err = pcall(run, p, go)
        if not ok then logger.warn("Fern reading sync:", err) end
        if not ok or not p.deferred then finish(p) end
    end
    UIManager:scheduleIn(0.25, step)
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
    setAnswer(p.item)
    if p.timeout and UIManager.unschedule then UIManager:unschedule(p.timeout) end
    M.repaint(p)
    local dismiss = widget.tap_close_callback
    widget.tap_close_callback = function(...)
        finish(p)
        if dismiss then return dismiss(...) end
    end
    for _i, row in ipairs(widget.buttons or {}) do
        for _j, button in ipairs(row) do
            if button.callback then
                local callback = button.callback
                button.callback = function(...)
                    if p.cancelled or p.closed then return end
                    p.choice = false
                    p.choice_widget = nil
                    p.deferred = false
                    local before = currentPage(p.plugin)
                    local result = run(p, callback, ...)
                    local page = currentPage(p.plugin)
                    if not p.deferred then
                        finish(p, before and page and page ~= before and T(_(M.VALUES.moved), page) or nil)
                    end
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
    if (not p or p.name == "storytellersync") and type(widget) == "table" and type(widget.text) == "string" and not disabled() then
        local trouble, text = M.problemOf(widget.text, p and p.push)
        if trouble then
            if p then
                if problem(p, trouble, text) then return end
            else
                local reader = package.loaded["apps/reader/readerui"]
                if M.notice(reader and reader.instance and reader.instance.storytellersync, trouble, text) then return end
            end
        elseif not p and account() then
            for message in pairs(M.QUIET) do if widget.text == _(message) then return end end
        end
    end
    if p and type(widget) == "table" and not disabled() then
        local kind = M.kindOf(widget.text)
        if kind == "moved" then
            local page = currentPage(p.plugin)
            local value = page and p.page and page ~= p.page and T(_(M.VALUES.moved), page) or _(M.VALUES.insync)
            finish(p, value)
            return
        elseif kind then
            if kind ~= "checking" then
                finish(p, M.VALUES[kind] and _(M.VALUES[kind]), kind == "none" and "none" or nil)
            end
            return
        elseif p.closed and p.kosync_pull then
            return
        elseif p.in_network then
            if widget.ok_callback then trackWifiPrompt(p, widget) end
        elseif widget.tag ~= "NetworkMgr" then
            if widget.buttons or widget.ok_callback then
                if p.end_turn then p.end_turn() end -- the position sheet is the result
                if not p.closed then
                    trackChoice(p, widget)
                elseif not p.comparison then
                    return
                end
                -- Sync now's question opens over the book when the panel is closed.
            elseif type(widget.text) == "string" then
                finish(p)
                -- A check that fails because the Kobo went to sleep, or while it is locked.
                if p.comparison and p.choice == nil and covered() then return end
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
    if p.observing_save then saving(p) else wait(p, p.connection and _("Waiting for Wi-Fi…")) end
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
                    -- Sync now belongs to the book, even while waiting for a write or for Wi-Fi.
                    if job.connection or job.waiting_save or hasComparisonWorker(job) then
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
                    setAnswer(it)
                end
            end
            m._fern_sync_items = {}
            if close then return close(m, ...) end
        end
    end
    p.menu_items = menu._fern_sync_items
    p.menu_items[item] = true
end

-- Retry uses the open page first. Keep the fallback on its plugin because
-- the row's callbacks hold that plugin and, through it, the reader.
function M.syncNow(plugin)
    local Account = account()
    local page = Account and Account.pageOf and Account.pageOf(plugin)
    local item = page and page.items.sync or plugin and plugin._fern_sync_item
    if item then return item.callback(page and page.panel) end
end

-- name: the plugin's own. KOReader changes plugin.name when it registers the
-- instance ("readerkosync" in a book).
function M.answering(item, plugin, name, link)
    local callback = item.callback
    item._fern_sync = true
    item.keep_menu_open = true
    local value_of = item.mandatory_func
    item.mandatory_func = function()
        if item._fern_value then return item._fern_value end
        if value_of then return value_of() end
    end
    if name == "storytellersync" and item.text == _("Sync now") then
        -- Stock TouchMenu draws the label but does not read mandatory_func.
        local text_of = item.text_func
        item.text_func = function()
            if not disabled() and G_reader_settings and G_reader_settings:isTrue("kobo_menu_panel_off")
                    and (item._fern_value == waiting() or item._fern_value == _("Saving…")) then
                return item._fern_value
            end
            return text_of and text_of() or item.text
        end
        plugin._fern_sync_item = item
        item._fern_sync_attach = function(menu)
            if type(menu) ~= "table" or disabled() then return end
            local book_sync = plugin.book_sync
            local job = book_sync and book_sync._fern_sync_job
            if job and job.closed and (job.connection or job.waiting_save or hasComparisonWorker(job)) then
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
        if name == "kosync" then
            wrapKOSyncClient()
        else
            wrapBookmarkJob()
            wrapStorytellerPull(plugin)
        end

        local push = item.text == _("Push progress now") or item.text == _("Push progress from this device now")
        local p = { plugin = plugin, name = name, page = currentPage(plugin), running = true, link = link, push = push }
        attach(p, item, type(menu) == "table" and menu or nil)

        local action = callback
        local book_sync = plugin.book_sync
        if item._fern_sync_attach and book_sync and book_sync.active and book_sync.compareAsync then
            p.comparison = book_sync
            if book_sync.keep_kobo_job then
                -- An automatic Keep Kobo save already owns the worker.
                p.observing_save, p.running = true, false
                saving(p)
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
            action = function() return startCheck(p) end
            if book_sync.auto_job_writes and book_sync.settleAuto then
                action = function() return afterSave(p, function() return startCheck(p) end) end
            end
        end
        if item._fern_sync_attach and book_sync and plugin.isLoggedIn and plugin:isLoggedIn() then
            turnBook(p)
            local go, args = action, { n = select("#", ...), ... }
            action = function(m)
                local function check() return go(m, unpack(args, 1, args.n)) end
                if not connectFirst(p, check) then return check() end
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
                        setAnswer(item)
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
            M.answering(item, plugin, name)
        elseif name == "storytellersync" and not item.checked_func and isLinkRow(item) then
            M.answering(item, plugin, name, true)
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
