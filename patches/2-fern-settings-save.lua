-- Saves KOReader's global settings (settings.reader.lua) a few seconds after the last change,
-- so a crash or a dead battery takes back the last seconds instead of a whole setup session.
-- A change that a plugin makes on its own inside a stored table, without a touch, is seen at the
-- next touch.
--
-- Stock KOReader keeps a changed setting in memory until sleep, Exit, USB storage, or opening or
-- closing a book. Those saves still happen at the same moments; each one drops the timer here.
-- Only global settings: single books and plugins with their own files keep their ways of saving.
--
-- Every save of that file, stock ones included, now writes a new file beside it and swaps it in.
-- The current file is never moved away or written over, because the launcher reads only that one.
-- Stock does both, and its next save can move a file that was cut halfway over the good backup.
--
-- Remove this file to go back to the stock saves. The settings file keeps the stock format.
local Device = require("device")
local LuaSettings = require("luasettings")
local UIManager = require("ui/uimanager")
local dump = require("dump")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local time = require("ui/time")

local QUIET = 3 -- seconds without a change or a touch before a save
local LIMIT = 12 -- a series of changes is saved this long after its first one
local LATEST = 15 -- the longest wait after the first unsaved change, whatever else happens
local SETTLE = 1 -- wait after a page turn or while the screen is about to be drawn
local RETRY = 60 -- pause after a save that failed (a full disk)

local settings = G_reader_settings
local stock_flush = LuaSettings.flush

-- Leave stock saving alone if KOReader no longer works the way this patch expects.
local function supported()
    if type(settings) ~= "table" or type(settings.data) ~= "table" or type(settings.file) ~= "string" then return false end
    for _, name in ipairs{ "saveSetting", "delSetting", "reset", "flush" } do
        if type(LuaSettings[name]) ~= "function" or settings[name] ~= LuaSettings[name] then return false end
    end
    return type(ffiUtil.fsyncOpenedFile) == "function" and type(ffiUtil.fsyncDirectory) == "function"
        and type(UIManager._refresh_func_stack) == "table" and type(UIManager._refresh_stack) == "table"
        and type(UIManager._window_stack) == "table" and type(UIManager._dirty) == "table"
        and type(UIManager._task_queue) == "table" and type(UIManager.schedule) == "function"
        and type(UIManager.forceRePaint) == "function" and UIManager.event_hook ~= nil
end
if not supported() then
    logger.warn("Fern settings save: KOReader changed; settings are saved as stock does")
    return
end

---- What is on storage ----------------------------------------------------------------

-- Whether the settings file can hold this value. The stock writer turns anything else into text
-- that makes the whole file unreadable. `path` holds the tables above it (a loop is left out).
local function storable(value, path)
    local kind = type(value)
    if kind == "number" then return value == value and value ~= math.huge and value ~= -math.huge end
    return kind == "string" or kind == "boolean" or (kind == "table" and not path[value])
end

local function keep(key, value, path)
    return type(key) ~= "table" and storable(key, path) and storable(value, path)
end

local function copy(source, path)
    local out = {}
    path[source] = true
    for key, value in pairs(source) do
        if keep(key, value, path) then
            if type(value) == "table" then value = copy(value, path) end
            out[key] = value
        end
    end
    path[source] = nil
    return out
end

-- Compares values, not references: many screens change a table inside the settings in place.
local function same(live, stored, path)
    local extra = 0
    path[live] = true
    for key, value in pairs(live) do
        if keep(key, value, path) then
            local old = stored[key]
            if type(value) == "table" then
                if type(old) ~= "table" or not same(value, old, path) then return false end
            elseif value ~= old then
                return false
            end
            extra = extra + 1
        end
    end
    path[live] = nil
    for _ in pairs(stored) do extra = extra - 1 end
    return extra == 0
end

---- The safe write --------------------------------------------------------------------

-- The text of a settings file that still loads as LuaSettings:open loads it, else nil. A file cut
-- to nothing loads too, but holds no table.
local function readable(file)
    local input = io.open(file, "rb")
    if not input then return end
    local text = input:read("*a")
    input:close()
    local ok, stored = pcall(loadstring(text or "") or error)
    if ok and type(stored) == "table" then return text end
end

-- Writes a file of its own and forces it to storage. A write that fails leaves nothing behind.
local function writeNew(new, text)
    local out, err = io.open(new, "wb")
    if not out then return nil, err end
    local ok
    ok, err = out:write(text)
    if ok then ok, err = out:flush() end
    if ok then ok, err = ffiUtil.fsyncOpenedFile(out) end
    local closed, close_err = out:close()
    if ok and closed then return true end
    os.remove(new)
    return nil, err or close_err
end

-- `file` is complete at every moment: the old text until the rename, the new one after it.
local function swapIn(new, file)
    local ok, err = os.rename(new, file)
    if ok then
        ffiUtil.fsyncDirectory(file)
        return true
    end
    os.remove(new)
    return nil, err
end

local function replaceFile(file, text)
    local new, backup = file .. ".new", file .. ".old"
    local backup_new = backup .. ".new"
    -- With storage almost full, the settings get the room before the backup does: also the room
    -- of a copy that a cut left behind.
    os.remove(backup_new)
    local ok, err = writeNew(new, text)
    if not ok then return nil, err end
    -- The backup moves on when stock would move it, and only to a file that still reads. It gets a
    -- copy. If that fails, the older backup stays and the save goes on.
    local mtime = lfs.attributes(file, "modification")
    local current = mtime and mtime < os.time() - 60 and readable(file)
    if current and writeNew(backup_new, current) then swapIn(backup_new, backup) end
    return swapIn(new, file)
end

---- When to save ----------------------------------------------------------------------

local saved = copy(settings.data, {})
local written -- the text that the last save forced to storage
-- `first`: the first touch or change since the settings were last known to be on storage.
local first, last, retry_at, page
local check

local function currentPage()
    local reader = package.loaded["apps/reader/readerui"]
    local view = reader and reader.instance and reader.instance.view
    local state = view and view.state
    return state and (state.page or state.pos)
end

local function cancel()
    UIManager:unschedule(check)
    first = nil
end

-- Asks the task queue itself: KOReader can drop the whole queue, and a late timer is still in it.
local function scheduled()
    for _, task in ipairs(UIManager._task_queue) do
        if task.action == check then return true end
    end
    return false
end

local function dueAt()
    local due = math.min(last + time.s(QUIET), first + time.s(LIMIT))
    return retry_at and math.max(due, retry_at) or due
end

-- A setting may have changed. Asleep, the settings were just saved and nothing may wait; what
-- changes then is seen at the first touch after wake.
local function touched()
    if Device.screen_saver_mode then return end
    last = time.now()
    if not first then first, page = last, currentPage() end
    -- One timer for a whole series. Not scheduleIn: the position sheet's patch wraps the tasks
    -- that go through it, and this one would not be found again.
    if not scheduled() then UIManager:schedule(dueAt(), check) end
end

-- True while a repaint is waiting. A window under a full-screen one can stay in _dirty for long;
-- UIManager doesn't draw it, so it doesn't count.
local function repaintWaits()
    if next(UIManager._refresh_func_stack) or next(UIManager._refresh_stack) then return true end
    for i = #UIManager._window_stack, 1, -1 do
        local widget = UIManager._window_stack[i].widget
        if UIManager._dirty[widget] then return true end
        if widget.covers_fullscreen then break end
    end
    return false
end

-- True while a repaint is waiting, or when the page turned since the last look.
local function drawing()
    if repaintWaits() then return true end
    local shown = currentPage()
    if shown == page then return false end
    page = shown
    return true
end

-- `repainted`: the longest wait is over, and UIManager was given its turn to repaint.
check = function(repainted)
    if Device.screen_saver_mode then return end
    local now = time.now()
    local due = dueAt()
    if now < due then return UIManager:schedule(due, check) end
    if same(settings.data, saved, {}) then
        first = nil
        return
    end
    local latest = first + time.s(LATEST)
    if now < latest then
        if drawing() then return UIManager:schedule(math.min(now + time.s(SETTLE), latest), check) end
    elseif repaintWaits() then
        -- The repaint goes first and the save follows it, before the next touch is read. If
        -- another one is waiting by then, it is drawn here, so that the save can't be put off again.
        if not repainted then return UIManager:schedule(now, check, true) end
        UIManager:forceRePaint()
    end
    settings:flush()
end

---- Hooks, on the global settings only --------------------------------------------------

for _, name in ipairs{ "saveSetting", "delSetting", "reset" } do
    local stock = LuaSettings[name]
    settings[name] = function(self, ...)
        touched()
        return stock(self, ...)
    end
end

-- Settings changed in place (the reading footer, Storyteller Sync) call none of the above.
UIManager.event_hook:register("InputEvent", touched)

-- Every save goes through here: this patch's, and stock's at sleep, Exit, restart and USB storage.
function settings:flush()
    -- A child of these settings inherits this method.
    if self ~= settings then return stock_flush(self) end
    cancel()
    -- The file still holds, byte for byte, what the last save forced to storage, and no setting changed.
    if written and same(self.data, saved, {}) and readable(self.file) == written then
        retry_at = nil
        return self, true
    end
    local content = copy(self.data, {})
    local text = table.concat{ "-- ", self.file, "\nreturn ", dump(content, nil, true), "\n" }
    local ok, err = replaceFile(self.file, text)
    if ok then
        saved, written, retry_at = content, text, nil
    else
        retry_at = time.now() + time.s(RETRY)
        logger.warn("Fern settings save: could not write", self.file, err)
    end
    return self, ok == true
end
