-- Bug hunt reproduction (pass 1, lifecycle N3): the narration position of a read-along
-- (aligned overlay) session is written only when the session stops, never on sleep or on
-- KOReader's settings flush. After a crash or power loss while asleep, the saved mark is
-- the one from the session start.
--   main.lua:2760       do_start saves the start entry (the only other writer)
--   main.lua:3317-3346  _saveCurrentAlignedProgress (snapshot of the current sentence)
--   mediasync.lua:968   its only runtime caller, inside MediaSync:stop()
--   main.lua:4956-5011  onSuspend pauses and releases Pulse, saves nothing
--   main.lua:5888-5894  onFlushSettings / onSaveSettings flush only the SMIL xpointer cache
-- The real plugin handlers run against a stand-in MediaSync and engine. "Disk" is a deep
-- copy of G_reader_settings taken at every flush, which is what survives a crash.
-- Run: luajit tests/bug-hunt/pass1-narration-checkpoint.lua <audiobook fork>
-- Fails on today's code (exit 1).
local root = assert(arg[1], "pass the audiobook fork dir")
local noop = function() end

local UI = { scheduleIn = noop, nextTick = noop, unschedule = noop, setDirty = noop }
local Device = {
    isKobo = function() return true end, isAndroid = function() return false end,
    isKindle = function() return false end,
}
package.loaded['ui/uimanager'] = UI
package.loaded['ui/time'] = { to_ms = function(v) return v * 1000 end }
package.loaded['logger'] = setmetatable({}, { __index = function() return noop end })
package.loaded['device'] = Device
for _, k in ipairs({ 'ui/event', 'ui/geometry', 'ui/widget/infomessage' }) do package.loaded[k] = {} end
package.loaded['ui/widget/container/widgetcontainer'] = { extend = function(_, t) return t end }
package.loaded['audiobook_gettext'] = function(s) return s end
local original_dofile = dofile
dofile = function(path) if path:match('/utils.lua$') then return {} end return original_dofile(path) end
local Plugin = dofile(root .. '/main.lua')
for _, fn in ipairs({ Plugin.onSuspend }) do
    for i = 1, 60 do
        local name = debug.getupvalue(fn, i)
        if not name then break end
        if name == "UIManager" then debug.setupvalue(fn, i, UI) end
        if name == "Device" then debug.setupvalue(fn, i, Device) end
    end
end

-- G_reader_settings with a flush that snapshots what would be on disk.
local function copy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for k, v in pairs(value) do out[k] = copy(v) end
    return out
end
local data, disk = {}, {}
G_reader_settings = {
    readSetting = function(_, key) return data[key] end,
    saveSetting = function(_, key, value) data[key] = value end,
    flush = function() disk = copy(data) end,
}

local book = "/mnt/onboard/Books/book.epub"
local part = "/tmp/book/audio/part01.mp3"
local engine = { current_path = part, position = 0 }
function engine:getPosition() return self.position end
function engine:releasePausedPulse() end
local ms = { overlay_mode = true, state = "playing", media_engine = engine,
    timing_data = { { fragment_id = "s1", text_doc = "ch01.xhtml" }, { fragment_id = "s900", text_doc = "ch07.xhtml" } },
    _current_sentence_idx = 1 }
function ms:isPlaying() return self.state == "playing" end
function ms:isPaused() return self.state == "paused" end
function ms:pause() if self.state == "playing" then self.state = "paused" end end
function ms:getCurrentChapter() return { title = self._current_sentence_idx == 1 and "Chapter 1" or "Chapter 7" } end

local plugin = setmetatable({ _init_ok = true, media_sync = ms,
    ui = { document = { file_path = book } },
    _closeHeadphonePicker = noop, _closeAudiobookStartNotice = noop, _cancelBluetoothWork = noop,
    _flushSmilXPointerCache = noop },
    { __index = Plugin })

-- Session start: do_start saves the start entry (main.lua:2760), which flushes.
plugin:_saveAlignedPosition(book, part, 12.0, "Chapter 1")
-- Listen for an hour: narration is now in chapter 7.
engine.position, ms._current_sentence_idx = 3600.0, 2
-- Lock: the Suspend event, then the FlushSettings broadcast KOReader sends before sleep.
plugin:onSuspend()
plugin:onFlushSettings()
G_reader_settings:flush() -- KOReader writes its settings file before the kernel suspend
-- The Kobo now loses power or KOReader is killed: CloseDocument and MediaSync:stop never run.

local key = plugin:_getAudioPositionKey(book)
local saved = ((disk.audiobook_settings or {}).aligned_positions or {})[key] or {}
print(string.format("narration at %.0f s (%s, sentence %s); saved mark after the crash: %s s (%s, sentence %s)",
    engine.position, "Chapter 7", "s900", tostring(saved.position), tostring(saved.chapter_title),
    tostring(saved.fragment_id)))
local ok = saved.position == engine.position and saved.fragment_id == "s900"
print(ok and "PASS (bug not reproduced)"
    or "BUG REPRODUCED: sleep and FlushSettings left the session-start mark on disk; the next open restores it")
os.exit(ok and 0 or 1)
