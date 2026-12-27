-- run-host:
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/mediasync.lua
-- covers: forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- The narration position of a read-along book is on disk before the Kobo sleeps, not only when the narration
-- stops: after a crash or an empty battery during sleep the next Play starts where the reader stopped listening,
-- not where the session began. The real plugin handlers run against a stand-in MediaSync and engine. "Disk" is
-- a deep copy of G_reader_settings taken at every flush, which is what survives a crash.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check = T.check
local k = T.koreader()
local noop = function() end
T.module("ui/widget/infomessage", {})
T.module("audiobook_gettext", function(s) return s end)
package.loaded.logger.warn = function() end -- the plugin's log
local Plugin = dofile(T.plugin() .. "/main.lua")
T.upvalue(Plugin.onSuspend, "Device", k.device)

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

-- Session start: do_start saves the start entry, which flushes.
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
T.eq(saved.position, engine.position, "the saved position after a crash during sleep")
T.eq(saved.fragment_id, "s900", "the saved sentence after a crash during sleep")

-- A save that fails must not skip the release of the paused stream: the
-- radio powers off right after, and the Kobo sleeps.
local released = 0
function engine:releasePausedPulse() released = released + 1 end
ms.state = "playing"
plugin._saveCurrentAlignedProgress = function() error("settings write failed") end
plugin:onSuspend()
T.eq(released, 1, "a failing save still releases the stream")
T.eq(ms.state, "paused", "a failing save still pauses the narration")

-- A stop writes the settings file once for the position in the recording and the aligned one, before the audio
-- ends. The stand-in writes only what changed, as Fern's settings save does.
local Sync = dofile(T.plugin() .. "/mediasync.lua")
local function same(one, other)
    if type(one) ~= "table" or type(other) ~= "table" then return one == other end
    for name, value in pairs(one) do if not same(value, other[name]) then return false end end
    for name in pairs(other) do if one[name] == nil then return false end end
    return true
end
local function stop(state, overlay, change)
    data, disk = {}, {}
    local writes, at_end = 0, nil
    G_reader_settings.flush = function()
        if not same(data, disk) then disk, writes = copy(data), writes + 1 end
    end
    local player = { current_path = part, getPosition = function() return 1234.5 end,
        stop = function() at_end = copy(disk.audiobook_settings) or {} end }
    local sync = setmetatable({ state = state, overlay_mode = overlay, _chain_generation = 0, media_engine = player,
        timing_data = ms.timing_data }, { __index = Sync })
    local reader = setmetatable({ _init_ok = true, media_sync = sync, ui = { document = { file_path = book } },
        _flushSmilXPointerCache = noop }, { __index = Plugin })
    sync.plugin = reader
    if change then change(sync, reader) end
    reader:stopReadAlong()
    local at_rest = disk.audiobook_settings or {}
    local audio = reader:_getAudioPositionKey(part)
    return writes, ((at_end or {}).audio_positions or {})[audio], ((at_end or {}).aligned_positions or {})[key],
        (at_rest.audio_positions or {})[audio]
end
for _, state in ipairs({ "playing", "paused" }) do
    local writes, audio, aligned = stop(state, true)
    T.eq(writes, 1, state .. ": writes of the settings file")
    T.eq(audio and audio.position, 1234.5, state .. ": the position in the recording, on disk before the audio ends")
    T.eq(aligned and aligned.position, 1234.5, state .. ": the aligned position, on disk before the audio ends")
    writes, audio, aligned = stop(state, false)
    check(writes == 1 and audio and audio.position == 1234.5 and not aligned, state .. ": a recording without a book text")
    writes, audio = stop(state, true, function(sync) sync._abs_item_id = "item" end)
    check(writes == 2 and audio and audio.position == 1234.5, state .. ": Audiobookshelf, written before its server is asked")
    local _, _, _, kept = stop(state, true, function(sync) sync.stop = function() error("boom") end end)
    T.eq(kept and kept.position, 1234.5, state .. ": the position after a stop that failed")
end
T.finish()
