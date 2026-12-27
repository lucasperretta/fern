-- Refresh whole pages on entry and exit, and restore the book after a dialog closes.
--
-- Fern's panel, sheets and popups (and most stock dialogs) refresh only the
-- region they covered when they close, which can leave ghosting on the page.
-- When the last window over an open book closes, this patch adds one "full"
-- (flashing) refresh of the whole screen, merged into the frame that repaints
-- the page. It waits through nested dialogs and close-and-replace actions
-- (the panel closing to open a sheet), so the page flashes once, after the
-- last close.
--
-- Never counted as a close: toasts, invisible windows, the sleep screen
-- (stock already refreshes it), the narration player itself (its own show,
-- hide and minimize own their refreshes), and any window that sets
-- `fern_no_close_flash = true`. Timed notices, notices that only tell something
-- (InfoMessage) and the keyboard never start the refresh when code closes them, so
-- progress notices (headphones connecting) close quietly. An
-- untimed notice the reader taps away, and menus, sheets and dialogs that ask for a
-- choice, still flash. A refresh left by a dialog that closed under the sleep screen
-- is dropped on wake, which stock already refreshes in full. The minified player
-- stays on screen over the book and does not block the refresh.
-- Starting narration leaves the same refresh. While Audiobook Read-Along is still
-- changing the page (isNarrationStartPending), whatever is owed is kept, never
-- dropped, and runs once the page is ready, together with the start's own. A
-- notice that goes by itself never runs it for a start that waits in a pause.
-- Sentence changes, seeks and page turns keep their own refresh rules.
--
-- Delete this file to restore stock close refreshes.
local UIManager = require("ui/uimanager")
local logger = require("logger")

-- Fail closed: leave stock behavior in place if the hooked API changed.
for _, name in ipairs({ "close", "setDirty", "topdown_widgets_iter", "isWidgetShown" }) do
    if type(UIManager[name]) ~= "function" then
        logger.warn("Reader close refresh: UIManager." .. name .. " missing, patch disabled")
        return
    end
end

local function isBook(window)
    return window.name == "ReaderUI" and window.document ~= nil and not window.tearing_down
end

-- The narration player window hosts both the minified player and bottom player.
local function isNarrationPlayer(window)
    return window._plugin_chrome and window.ui_widget ~= nil
end

-- Windows that sit over the book without hiding it.
local function passive(window)
    return window.invisible or window.toast or window.fern_no_close_flash
        or (isNarrationPlayer(window) and window._minimized)
end

-- Closing these changes nothing: they own their refreshes.
local function ignored(window)
    return passive(window) or isNarrationPlayer(window)
        or window.name == "ScreenSaver" or window.name == "ScreenSaverLock"
end

-- A notice that only tells something: stock InfoMessage or a subclass.
-- Not loaded yet means no window can be one.
local function isNotice(window)
    local InfoMessage = package.loaded["ui/widget/infomessage"]
    if type(InfoMessage) ~= "table" then return false end
    local class = getmetatable(window)
    for _ = 1, 16 do
        if class == nil then return false end
        if class == InfoMessage then return true end
        class = getmetatable(class)
    end
    return false
end

-- Closing these never starts a refresh, but lets one already pending run.
local function transient(window)
    return window.timeout or window.name == "VirtualKeyboard"
        or (isNotice(window) and not window._fern_user_closed)
end

-- Mark a notice the reader dismissed by tap or key, so its close counts as a dialog's.
local ok, InfoMessage = pcall(require, "ui/widget/infomessage")
if ok and type(InfoMessage) == "table" then
    for _, name in ipairs({ "onTapClose", "onAnyKeyPressed" }) do
        local handler = rawget(InfoMessage, name)
        if type(handler) == "function" then
            InfoMessage[name] = function(self, ...)
                self._fern_user_closed = true
                local result = handler(self, ...)
                self._fern_user_closed = nil
                return result
            end
        end
    end
end

local function visibleWindow()
    for window in UIManager:topdown_widgets_iter() do
        if not passive(window) then return window end
    end
end

-- One pending refresh per open book, kept through nested dialogs and
-- while narration starts.
local pending = setmetatable({}, { __mode = "k" })

-- KOReader marks full-screen reports (including statistics and calendars)
-- explicitly. Leave smaller windows and the reader, library, player and
-- sleep screens with their own refresh policies.
local function wholePage(widget)
    if not widget or (widget.file_chooser and widget.file_chooser.ui == widget) then return false end
    -- The statistics day timeline fills the screen without setting covers_fullscreen.
    local timeline = widget.reader_statistics and widget.day_ts and widget.refreshTimeline
    return (widget.covers_fullscreen or timeline) and not ignored(widget) and not transient(widget)
        and widget.name ~= "ReaderUI" and widget.name ~= "FileManager" and widget.name ~= "filemanager"
        and widget.name ~= "audiobook_lock_screen"
end

local showWindow = UIManager.show
if showWindow then
    function UIManager:show(widget, refreshtype, region, ...)
        if wholePage(widget) and not self:isWidgetShown(widget) then
            refreshtype, region = "full", nil
        end
        return showWindow(self, widget, refreshtype, region, ...)
    end
end

-- Audiobook Read-Along is still changing the page. Asked after paint: a
-- dialog may close just before the worker is registered, or the selection
-- just before Play is scheduled. With `or_paused`, also a start that waits
-- in a pause.
local function changing(book, or_paused)
    local plugin = book.audiobook
    return plugin and plugin.isNarrationStartPending and plugin:isNarrationStartPending(or_paused)
end

-- Run what the book is owed after the next paint, if it is ready by then.
local function refreshBook(book)
    local refresh = pending[book]
    if not refresh or refresh.queued or visibleWindow() ~= book then return end

    refresh.queued = true
    UIManager:setDirty(book, function()
        refresh.queued = false
        if pending[book] ~= refresh then return end
        if not isBook(book) or not UIManager:isWidgetShown(book) then
            pending[book] = nil
        elseif visibleWindow() == book then
            -- Still owed: the plugin calls fernPayRefresh when it is done.
            if changing(book) then return end
            pending[book] = nil
            -- Runs after paint and merges with the closing window's own refresh.
            return "full"
        end
    end)
end

-- For Audiobook Read-Along, which works without them. Owe: narration started.
-- With `paid`, repaint and run the player's own full refresh in this frame:
-- nothing is owed after it, also for a dialog that closes in the same frame.
-- What is owed under another window (a message) stays owed until that goes,
-- and this frame gets no flash of its own.
function UIManager:fernOweRefresh(book, paid)
    if not book then return end
    if paid then
        self:setDirty("all", function()
            if pending[book] and isBook(book) and UIManager:isWidgetShown(book)
                    and visibleWindow() ~= book then return "ui" end
            if not changing(book) then pending[book] = nil end
            return "full"
        end)
    elseif isBook(book) and self:isWidgetShown(book) then
        pending[book] = pending[book] or {}
    end
end

-- Pay: the page may be ready. Does nothing when no refresh is owed.
function UIManager:fernPayRefresh(book)
    if book then refreshBook(book) end
end

local closeWindow = UIManager.close
function UIManager:close(widget, refreshtype, region, ...)
    if wholePage(widget) and visibleWindow() == widget then
        refreshtype, region = "full", nil
    end
    if widget and (widget.name == "ScreenSaver" or widget.name == "ScreenSaverLock") then
        -- The wake refreshes the whole screen: drop a refresh left by a close under the sleep screen.
        for book in pairs(pending) do pending[book] = nil end
    end
    -- The first full-screen window under the closing one: the book, if it is open there.
    local book
    if widget and not ignored(widget) then
        local found
        for window in self:topdown_widgets_iter() do
            if found and window.covers_fullscreen then
                if isBook(window) then book = window end
                break
            end
            found = found or window == widget
        end
    end
    local result = closeWindow(self, widget, refreshtype, region, ...)
    if not book or not self:isWidgetShown(book) then return result end
    if refreshtype == "full" then
        -- The close already flashes the whole screen.
        pending[book] = nil
        return result
    end

    if not transient(widget) then
        pending[book] = pending[book] or {}
    elseif not widget._fern_user_closed and changing(book, true) then
        -- It went by itself: a start that waits in a pause is paid by Play.
        return result
    end
    refreshBook(book)
    return result
end
