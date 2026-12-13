--[[--
MediaEngine -- Audio file playback with seeking for pre-recorded audiobooks.
Supports mpv (JSON IPC), mplayer (slave mode), gst-play-1.0, aplay fallbacks,
and Kindle-specific backends (LIPC playermgr, bundled gst-play).

@module koplugin.audiobook.mediaengine
--]]

local Device = require("device")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local time = require("ui/time")
local _ = require("audiobook_gettext")

local _plugin_root = (debug.getinfo(1, "S").source or ""):match("^@(.*/)")
local Utils = dofile(_plugin_root .. "utils.lua")

local ffi = require("ffi")
pcall(function() ffi.cdef[[ int kill(int pid, int sig); ]] end)
pcall(function() ffi.cdef[[ int mkfifo(const char *pathname, unsigned int mode); ]] end)
-- Live speed control FIFO (see "Live speed" below). One declaration per
-- call: KOReader may already declare some of them.
pcall(function() ffi.cdef[[ int open(const char *pathname, int flags, ...); ]] end)
pcall(function() ffi.cdef[[ long write(int fd, const void *buf, unsigned long count); ]] end)
pcall(function() ffi.cdef[[ int getpid(void); ]] end)
pcall(function() ffi.cdef[[
    int socket(int domain, int type, int protocol);
    int connect(int sockfd, const struct sockaddr *addr, unsigned int addrlen);
    int send(int sockfd, const void *buf, unsigned long len, int flags);
    long recv(int sockfd, void *buf, unsigned long len, int flags);
    int setsockopt(int sockfd, int level, int optname, const void *optval, unsigned int optlen);
    int close(int fd);
    struct sockaddr_un { unsigned short sun_family; char sun_path[108]; };
    struct timeval { long tv_sec; long tv_usec; };
]] end)
-- After the block above, so it cannot change what that block declares.
pcall(function() ffi.cdef[[ int close(int fd); ]] end)

local MediaEngine = {}

-- One shell word, single-quoted: the shell expands nothing in it (W1).
local function shellQuote(s)
    return "'" .. (tostring(s):gsub("'", "'\\''")) .. "'"
end

MediaEngine.BACKENDS = {
    MPV = "mpv",
    MPLAYER = "mplayer",
    FFMPEG_PIPE = "ffmpeg-pipe",
    GST_PLAY = "gst-play",
    GST_PIPELINE = "gst-pipeline",
    APLAY = "aplay",
    WAV_PLAY = "wav-play",
    KINDLE_LIPC = "kindle-lipc",
    KINDLE_GST_PLAY = "kindle-gst-play",
    ANDROID = "android",
}

function MediaEngine:new(o)
    o = o or {}
    setmetatable(o, self)
    self.__index = self
    o.backend = nil
    o.backend_cmd = nil
    o.audio_pid = nil
    o.play_generation = 0
    o.current_path = nil
    o.current_duration = nil
    o.is_playing = false
    o.is_paused = false
    o._socket_path = nil
    o._fifo_path = nil
    o._ipc_file = nil
    o._pending_callbacks = {}
    o._position_timer = nil
    o._on_complete = nil
    o._on_fail = nil
    o._seek_target = nil
    o._plugin_dir = o.plugin_dir or "."
    -- Elapsed-time tracking for backends without IPC (gst-play, aplay)
    o._play_start_time = nil
    o._pause_start_time = nil
    o._total_pause_ms = 0
    o._seek_offset = 0
    -- Android live-seek health (session-only): set when the one-shot probe
    -- finds MediaPlayer.seekTo is a no-op, switching seeks to seek-by-restart.
    o._seek_probe_done = false
    o._seek_to_broken = false
    -- Kindle-specific state
    o._gst_play_cmd = nil
    o._lipc_fallback_tried = false
    -- True when playback routes through the audioout daemon instead of the
    -- one-shot backend chain (the daemon owns its pipeline internally).
    o._use_persistent_pipeline = false
    -- Digital playback volume (0.0..1.0).  Applied as an ffmpeg `volume`
    -- filter in the decode pipeline, so it works without depending on
    -- Amazon's (model-specific) LIPC volume property.  1.0 = unchanged.
    -- On the Kobo PulseAudio path the device volume replaces it (see
    -- "Device volume" below) and the decode runs at unity.
    o._volume = 1.0
    -- Restore last-used playback speed (persisted in setSpeed() through the
    -- plugin's settings, so it survives restarts and applies to the next
    -- book).
    o._playback_speed = tonumber(o.plugin
        and o.plugin.getSetting
        and o.plugin:getSetting("playback_speed", 1.0)) or 1.0
    return o
end

-- ---------------------------------------------------------------------------
-- Utility
-- ---------------------------------------------------------------------------

function MediaEngine:commandExists(cmd)
    local handle = io.popen("command -v " .. cmd .. " 2>/dev/null")
    if not handle then return false end
    local result = handle:read("*l")
    handle:close()
    return result ~= nil and result ~= ""
end

--- Take audiomgrd 'Music' focus once per KOReader session.
-- Every setFocus makes audiomgrd re-ramp gain to its stored level, which
-- resets the headset volume on each call -- so seeks and track switches
-- must not re-issue it.  New streams inherit focus from audiomgrd's cache.
-- Exception: Apple AirPods often drop the A2DP audio session after a short
-- blip; forcing Music focus again on recovery is required to resume sound.
function MediaEngine._takeMusicFocusOnce(force)
    if MediaEngine._focus_taken and not force then return end
    os.execute("lipc-set-prop com.lab126.audiomgrd setFocus 'Music' 2>/dev/null")
    MediaEngine._focus_taken = true
end

function MediaEngine._clearMusicFocusFlag()
    MediaEngine._focus_taken = false
end

--- Best-effort connected headset name from Kindle btfd (for AirPods heuristics).
function MediaEngine:_kindleConnectedHeadsetName()
    if not self:_isKindle() then return nil end
    local h = io.popen("lipc-hash-prop com.lab126.btfd ListConnected 2>/dev/null")
    if not h then return nil end
    local out = h:read("*a") or ""
    h:close()
    -- Prefer the first non-empty bd_name.
    for name in out:gmatch('bd_name%s*=%s*"(.-)"') do
        if name ~= "" then return name end
    end
    return nil
end

function MediaEngine:_isAppleAirPodsHeadset()
    local name = self:_kindleConnectedHeadsetName()
    if not name then return false end
    name = name:lower()
    return name:find("airpods", 1, true) ~= nil
        or name:find("beats", 1, true) ~= nil
end

function MediaEngine:_kindleA2dpRouteUp()
    if not self:_isKindle() then return true end
    local h = io.popen("lipc-get-prop com.lab126.audiomgrd audioOutputConnected 2>/dev/null")
    if not h then return false end
    local v = h:read("*a") or ""
    h:close()
    return v:match("^%s*1") ~= nil
end

function MediaEngine:_kindleConnectedHeadsetMac()
    if not self:_isKindle() then return nil end
    -- Prefer ListConnected; fall back to ListPaired when A2DP is stale and
    -- the headset no longer appears in the connected list (common after
    -- audiomgrd drops the idle AirPods session).  Finally reuse the last
    -- MAC we successfully saw this session — cycle was skipping with
    -- "no connected MAC" even though AirPods were still paired.
    for _, prop in ipairs({ "ListConnected", "ListPaired" }) do
        local h = io.popen("lipc-hash-prop com.lab126.btfd " .. prop .. " 2>/dev/null")
        if h then
            local out = h:read("*a") or ""
            h:close()
            -- Kindle prints "34:0E:22:..." — accept hex + colon only.
            local mac = out:match('bd_address%s*=%s*"([%x:]+)"')
            if mac and #mac >= 11 then
                self._kindle_last_headset_mac = mac
                return mac
            end
        end
    end
    return self._kindle_last_headset_mac
end

--- Kindle A2DP (esp. AirPods): SIGSTOP/SIGCONT leaves the pipeline frozen while
--- audiomgrd drops the idle headset session — resume must re-attach Music focus
--- and restart the gst pipeline at the pause position.
function MediaEngine:_kindleNeedsPipelineRestartOnResume()
    if not self:_isKindle() then return false end
    return self.backend == self.BACKENDS.KINDLE_GST_PLAY
        or self.backend == self.BACKENDS.GST_PLAY
        or self.backend == self.BACKENDS.GST_PIPELINE
        or self.backend == self.BACKENDS.FFMPEG_PIPE
end

--- Silence stream that keeps audiomgrd's A2DP datapath awake while paused
--- (same trick as TTSEngine:_ensureKindleKeepalive). Without this, pause
--- suspends A2DP and resume-restart plays into a dead route until the user
--- manually Disconnect/Connect the headset.
function MediaEngine:_startKindleA2dpKeepalive(reason)
    if not self:_isKindle() then return end
    if self._keepalive_pid then
        local f = io.open("/proc/" .. self._keepalive_pid .. "/status", "r")
        if f then f:close(); return end
        self._keepalive_pid = nil
    end
    MediaEngine._takeMusicFocusOnce(true)
    -- Tag the cmdline with abk-keepalive so content-only cleanup can spare it.
    -- Prefer the 0.10 binary; newer firmware ships 1.0 only, with raw caps
    -- under a different element namespace (see _playSystemGstLaunch).
    local keepalive_pipeline
    if self:commandExists("gst-launch-0.10") then
        keepalive_pipeline =
            "gst-launch-0.10 filesrc location=/dev/zero"
            .. " ! 'audio/x-raw-int,rate=22050,channels=1,width=16,depth=16,signed=true,endianness=1234'"
            .. " ! mixersink stream-type=Music sync=true"
    else
        keepalive_pipeline =
            "gst-launch-1.0 filesrc location=/dev/zero"
            .. " ! 'audio/x-raw,format=S16LE,rate=22050,channels=1,layout=interleaved'"
            .. " ! mixersink stream-type=Music sync=true"
    end
    local h = io.popen(keepalive_pipeline
        .. " >/tmp/abk-keepalive.log 2>&1 & echo $!")
    local pid_str = h and h:read("*a") or ""
    if h then h:close() end
    self._keepalive_pid = tonumber(pid_str:match("(%d+)"))
    self._keepalive_reason = reason or "?"
    logger.warn("MediaEngine: Kindle A2DP keepalive started (", self._keepalive_reason,
        ") PID=", self._keepalive_pid)
end

function MediaEngine:_stopKindleA2dpKeepalive(only_if_reason)
    if only_if_reason and self._keepalive_reason ~= only_if_reason then
        return
    end
    local pid = self._keepalive_pid
    self._keepalive_pid = nil
    self._keepalive_reason = nil
    if not pid then return end
    os.execute("kill -9 " .. tostring(pid) .. " 2>/dev/null")
    -- Fallback in case $! was a wrapper shell: match the gst-launch argv.
    -- (abk-keepalive only appears in the log redirection, never in cmdline.)
    os.execute("pkill -9 -f 'filesrc location=/dev/zero' 2>/dev/null")
    logger.warn("MediaEngine: Kindle A2DP keepalive stopped PID=", pid)
end

--- Bridge A2DP across a Storyteller/playlist file boundary.
--- Always starts silence keepalive. Optionally Disconnect→Connect the headset
--- when opts.cycle_bt is true (plugin setting kindle_bt_reconnect_on_track).
--- @param callback function|nil  callback(ok)
--- @param opts table|nil  { cycle_bt = boolean }
function MediaEngine:prepareKindleTrackAdvance(callback, opts)
    opts = opts or {}
    if not self:_isKindle() then
        if callback then callback(true) end
        return
    end
    self:_startKindleA2dpKeepalive("track-advance")
    if not opts.cycle_bt then
        logger.warn("MediaEngine: prepareKindleTrackAdvance — keepalive only (BT cycle off)")
        if callback then callback(true) end
        return
    end
    logger.warn("MediaEngine: prepareKindleTrackAdvance — cycling BT before next file")
    self:_cycleKindleA2dpRoute(function(ok)
        logger.warn("MediaEngine: track-advance A2DP cycle ok=", ok and "yes" or "no")
        -- Keep keepalive running across the subsequent MediaSync:start/play gap.
        if callback then callback(ok) end
    end)
end

--- Public: cycle BT A2DP and restart content at the current position.
--- Used by the player "Fix audio" button when AirPods go silent mid-play.
--- @param on_done function|nil  optional callback(ok, reason)
---   reason: "started" | "no_path" | "no_mac" | "route_up" | "route_down"
function MediaEngine:fixKindleA2dpAudio(on_done)
    if not self:_isKindle() then
        if on_done then on_done(false, "not_kindle") end
        return false
    end
    if not self.current_path then
        if on_done then on_done(false, "no_path") end
        return false
    end
    local pos = 0
    pcall(function() pos = self:getPosition() or 0 end)
    if pos <= 0 then pos = self._seek_offset or 0 end
    local complete = self._on_complete
    local fail = self._on_fail
    local gen = self.play_generation
    self._seek_offset = math.max(0, pos)
    logger.warn("MediaEngine: fixKindleA2dpAudio at", self._seek_offset)
    local mac = self:_kindleConnectedHeadsetMac()
    if not mac then
        logger.warn("MediaEngine: fixKindleA2dpAudio aborted (no headset MAC)")
        if on_done then on_done(false, "no_mac") end
        return false
    end
    self:_startKindleA2dpKeepalive("fix-audio")
    self:_cycleKindleA2dpRoute(function(ok)
        if self.play_generation ~= gen and not self.is_playing then
            -- superseded
        end
        logger.warn("MediaEngine: fixKindleA2dpAudio route ok=", ok and "yes" or "no")
        self.is_paused = false
        self:play(complete, fail)
        UIManager:scheduleIn(1.5, function()
            self:_stopKindleA2dpKeepalive("fix-audio")
        end)
        if on_done then on_done(ok, ok and "route_up" or "route_down") end
    end)
    return true
end

--- Disconnect/Connect cycle that re-arms A2DP (same as BTManager:connect).
--- Non-blocking: invokes callback(ok) when done.
function MediaEngine:_cycleKindleA2dpRoute(callback)
    local mac = self:_kindleConnectedHeadsetMac()
    if not mac then
        logger.warn("MediaEngine: A2DP cycle skipped (no connected MAC)")
        if callback then callback(false) end
        return
    end
    logger.warn("MediaEngine: cycling Kindle A2DP for", mac)
    os.execute(string.format(
        "lipc-set-prop com.lab126.btfd Disconnect '%s' 2>/dev/null", mac))
    UIManager:scheduleIn(2.5, function()
        os.execute(string.format(
            "lipc-set-prop com.lab126.btfd Connect '%s' 2>/dev/null", mac))
        local attempts = 0
        local function wait_route()
            attempts = attempts + 1
            local up = self:_kindleA2dpRouteUp()
            if up or attempts >= 10 then
                MediaEngine._clearMusicFocusFlag()
                MediaEngine._takeMusicFocusOnce(true)
                logger.warn("MediaEngine: A2DP cycle done up=", up and "yes" or "no",
                    "attempts=", attempts)
                if callback then callback(up) end
                return
            end
            UIManager:scheduleIn(1.0, wait_route)
        end
        UIManager:scheduleIn(1.0, wait_route)
    end)
end

--- Ensure A2DP is up before resume/play. Uses keepalive/focus first, cycles BT if needed.
function MediaEngine:_ensureKindleA2dpRoute(callback)
    MediaEngine._clearMusicFocusFlag()
    MediaEngine._takeMusicFocusOnce(true)
    if self:_kindleA2dpRouteUp() then
        if callback then callback(true) end
        return
    end
    -- Keepalive may still be attaching; brief retry before a full BT cycle.
    UIManager:scheduleIn(0.8, function()
        if self:_kindleA2dpRouteUp() then
            MediaEngine._takeMusicFocusOnce(true)
            if callback then callback(true) end
            return
        end
        self:_cycleKindleA2dpRoute(callback)
    end)
end

--- Halt the Kindle ffmpeg|gst pipeline without clearing pause/callbacks.
function MediaEngine:_haltKindlePipelineForPause(reason)
    self:_nextGeneration() -- cancel completion / position watchers
    if self._position_timer then
        UIManager:unschedule(self._position_timer)
        self._position_timer = nil
    end
    local pid = self.audio_pid
    self.audio_pid = nil
    if pid and ffi.C.kill then
        pcall(function() ffi.C.kill(-pid, 15) end) -- SIGTERM group
        pcall(function() ffi.C.kill(pid, 15) end)
        pcall(function() ffi.C.kill(-pid, 9) end)
        pcall(function() ffi.C.kill(pid, 9) end)
    end
    if self:_isKindle() then
        -- Kill content pipelines only; keepalive is started right after.
        -- This is also what catches the decoder by name when setsid is
        -- missing (or the PID was not captured yet) and the group kill above
        -- reached only the wrapper shell: the "pause does nothing" half of
        -- issue #85.
        self:_killOrphanKindleGstPipelines(reason or "pause-halt", 120000, { content_only = true })
    end
    if self._progress_file then
        os.remove(self._progress_file)
        self._progress_file = nil
    end
    self._use_progress_position = false
end

--[[--
Build an ffmpeg atempo filter string for the given playback speed.
atempo accepts 0.5..2.0; chain multiple filters for speeds outside that range.
@return string  Filter string suitable for -filter:a, or empty string for 1.0x.
--]]
function MediaEngine:_atempoFilterString(speed)
    speed = tonumber(speed) or 1.0
    if math.abs(speed - 1.0) < 0.01 then return "" end
    local filters = {}
    local remaining = speed
    while remaining > 2.0 + 0.001 do
        table.insert(filters, "atempo=2.0")
        remaining = remaining / 2.0
    end
    while remaining < 0.5 - 0.001 do
        table.insert(filters, "atempo=0.5")
        remaining = remaining / 0.5
    end
    table.insert(filters, string.format("atempo=%.3f", remaining))
    return " -filter:a \"" .. table.concat(filters, ",") .. "\""
end

--[[--
Probe for ffmpeg binaries in the plugin's bin/ directory or PATH, in
preference order.  On 2007-2011 speaker Kindles the bundled armhf ffmpeg
cannot run (soft-float userland, VFPv3 FPU, kernel 2.6.x), so the static
musl ffmpeg-legacy binary built for those devices comes first there; on
every other platform the list is unchanged.  The release zip may ship ELF
binaries with a .bin extension so they survive Windows zip extractors;
rename .bin back to the original name if needed.
@return table  ordered list of usable ffmpeg binary paths (may be empty)
--]]
function MediaEngine:_findFfmpegCandidates()
    -- Bundled ffmpeg is a glibc Linux binary. Spawning it on Android (Bionic)
    -- hard-crashes KOReader — never touch it on this platform.
    if Device.isAndroid and Device:isAndroid() then
        return {}
    end
    local candidates = {}
    local names = { "ffmpeg" }
    if Utils.isLegacyKindleModel() then
        -- Legacy speaker Kindles: the static soft-float-era decoder first,
        -- the regular bundled binary kept as a fallback candidate.
        names = { "ffmpeg-legacy", "ffmpeg" }
    end
    for _, name in ipairs(names) do
        if self._plugin_dir then
            local plugin_ffmpeg = self._plugin_dir .. "/bin/" .. name
            -- Release zip ships binaries as <name>.bin; rename on first use.
            -- If both files exist (e.g. after a plugin update), replace the old
            -- binary with the freshly shipped .bin so updates actually take effect.
            local bin_path = plugin_ffmpeg .. ".bin"
            local b = io.open(bin_path, "r")
            if b then
                b:close()
                os.remove(plugin_ffmpeg)
                local ok, err = os.rename(bin_path, plugin_ffmpeg)
                if ok then
                    logger.warn("MediaEngine: renamed", bin_path, "to", plugin_ffmpeg)
                else
                    logger.warn("MediaEngine: failed to rename", bin_path, ":", err)
                    -- Use the .bin path as a fallback so playback can still work.
                    table.insert(candidates, bin_path)
                end
            end
            local f = io.open(plugin_ffmpeg, "r")
            if f then
                f:close()
                table.insert(candidates, plugin_ffmpeg)
            end
        end
    end
    local h = io.popen("command -v ffmpeg 2>/dev/null")
    if h then
        local result = h:read("*l")
        h:close()
        if result and result ~= "" then table.insert(candidates, result) end
    end
    return candidates
end

--[[--
First usable ffmpeg from the candidate list (see _findFfmpegCandidates).
@return string|nil  absolute path to ffmpeg binary, or nil
--]]
function MediaEngine:_findFfmpeg()
    local candidates = self:_findFfmpegCandidates()
    return candidates[1]
end

function MediaEngine:_getTempDir()
    if Device.isAndroid and Device:isAndroid() then
        -- Prefer Android app cache. Never use /tmp on Android — often not
        -- writable for the KOReader sandbox.
        if self._android_cache_dir then
            return self._android_cache_dir
        end
        local ok, android = pcall(require, "android")
        if ok and android then
            local cache = android.jni:context(android.app.activity.vm, function(jni)
                local cache_file = jni:callObjectMethod(
                    android.app.activity.clazz,
                    "getCacheDir",
                    "()Ljava/io/File;"
                )
                if cache_file == nil then return nil end
                local abs_path = jni:callObjectMethod(
                    cache_file, "getAbsolutePath", "()Ljava/lang/String;"
                )
                jni.env[0].DeleteLocalRef(jni.env, cache_file)
                if abs_path == nil then return nil end
                local result = jni:to_string(abs_path)
                jni.env[0].DeleteLocalRef(jni.env, abs_path)
                return result
            end)
            if cache then
                self._android_cache_dir = cache .. "/audiobook"
                local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
                if ok_lfs and lfs then
                    lfs.mkdir(self._android_cache_dir)
                end
                return self._android_cache_dir
            end
        end
    end
    return os.getenv("TMPDIR") or "/tmp"
end

--- Direct MediaPlayer via JNI (no dex, no ffmpeg). Preferred for EPUB overlays.
function MediaEngine:_ensureAndroidPlayer()
    if self._android_player then return self._android_player end
    if not (Device.isAndroid and Device:isAndroid()) then return nil end
    local ok, AndroidPlayer = pcall(dofile, self._plugin_dir .. "/androidplayer.lua")
    if not ok or not AndroidPlayer then
        logger.err("MediaEngine: androidplayer.lua failed:", AndroidPlayer)
        return nil
    end
    local player = AndroidPlayer:new()
    if player:init() then
        self._android_player = player
        return player
    end
    return nil
end

--- Reuse the plugin's AndroidTts bridge (shared with TTSEngine when available).
--- Kept for TTS sentence playback only — audiobooks use AndroidPlayer.
function MediaEngine:_ensureAndroidTts()
    if self._android_tts then return self._android_tts end
    local plugin = self.plugin
    if plugin and plugin.tts_engine and plugin.tts_engine._android_tts then
        self._android_tts = plugin.tts_engine._android_tts
        return self._android_tts
    end
    local ok, AndroidTts = pcall(dofile, self._plugin_dir .. "/androidtts.lua")
    if not ok or not AndroidTts then return nil end
    local atts = AndroidTts:new{ plugin_dir = self._plugin_dir }
    if atts:init() then
        self._android_tts = atts
        return atts
    end
    return nil
end

function MediaEngine:_fileExists(path)
    local f = io.open(path, "r")
    if f then f:close() return true end
    return false
end

function MediaEngine:_nextGeneration()
    self.play_generation = self.play_generation + 1
    return self.play_generation
end

--[[--
Detect whether the MTK Bluetooth audio sink is available.
This sink holds an exclusive abstract socket, so we must use a persistent
pipeline instead of killing and restarting the player on seek/pause.
@return boolean true if mtkbtmwrpcaudiosink is available
--]]
function MediaEngine:_hasMtkSink()
    if not self:commandExists("gst-launch-1.0") then return false end
    local h = io.popen("gst-inspect-1.0 mtkbtmwrpcaudiosink >/dev/null 2>&1 && echo yes || echo no")
    if not h then return false end
    local result = h:read("*l") == "yes"
    h:close()
    return result
end

-- ---------------------------------------------------------------------------
-- Backend detection
-- ---------------------------------------------------------------------------

function MediaEngine:detectBackend()
    if self.backend then
        return self.backend, self.backend_cmd
    end

    -- 1) mpv -- best seeking, JSON IPC, handles all formats
    if self:commandExists("mpv") then
        self.backend = self.BACKENDS.MPV
        self.backend_cmd = "mpv"
        logger.warn("MediaEngine: selected mpv backend")
        return self.backend, self.backend_cmd
    end

    -- 2) mplayer -- slave mode, reasonable seeking
    if self:commandExists("mplayer") then
        self.backend = self.BACKENDS.MPLAYER
        self.backend_cmd = "mplayer"
        logger.warn("MediaEngine: selected mplayer backend")
        return self.backend, self.backend_cmd
    end

    -- 3) Android: direct MediaPlayer via JNI (Boox / KOReader Android).
    -- Never fall through to ffmpeg-pipe: the bundled glibc ffmpeg SIGSEGVs
    -- under Android Bionic, and aplay does not exist.
    if Device.isAndroid and Device:isAndroid() then
        local player = self:_ensureAndroidPlayer()
        if player then
            self.backend = self.BACKENDS.ANDROID
            self.backend_cmd = "android-mediaplayer"
            logger.warn("MediaEngine: selected Android MediaPlayer backend (direct JNI)")
            return self.backend, self.backend_cmd
        end
        self.backend_error = _(
            "Android audio playback is unavailable.\n\n" ..
            "Could not initialize the system MediaPlayer. Restart KOReader and try again.")
        logger.err("MediaEngine: Android MediaPlayer unavailable; refusing CLI fallbacks")
        return nil, nil
    end

    -- 4) Kindle backends FIRST on Kindle hardware: there is no ALSA and no
    -- aplay, so the ffmpeg-pipe backend (which pipes WAV to aplay) can
    -- never produce sound here; audio must go through Amazon's
    -- mixersink → audiomgrd → BT pipeline.  The kindle-gst-play backend
    -- decodes non-WAV formats by streaming bundled-ffmpeg output into the
    -- system GStreamer (see _playSystemGstLaunch).
    if self:_isKindle() then
        local gst_play_detected = self:_detectKindleGstPlay()
        if gst_play_detected then
            self.backend = self.BACKENDS.KINDLE_GST_PLAY
            self.backend_cmd = self._gst_play_cmd
            logger.warn("MediaEngine: selected kindle-gst-play backend")
            return self.backend, self.backend_cmd
        end

        local lipc_detected = self:_detectKindleLipc()
        if lipc_detected then
            self.backend = self.BACKENDS.KINDLE_LIPC
            self.backend_cmd = "lipc"
            logger.warn("MediaEngine: selected kindle-lipc backend")
            return self.backend, self.backend_cmd
        end
    end

    -- 4) ffmpeg pipe -- decodes any format ffmpeg supports (m4b, aac, ogg,
    -- flac, etc.) and pipes raw WAV to aplay.  Preferred over gst-play on
    -- devices where gstreamer lacks AAC decoders (common on Kobo).
    local ffmpeg_candidates = self:_findFfmpegCandidates()
    local ffmpeg_cmd = ffmpeg_candidates[1]
    if ffmpeg_cmd then
        self.backend = self.BACKENDS.FFMPEG_PIPE
        self.backend_cmd = ffmpeg_cmd
        -- Second candidate is the crash fallback (e.g. ffmpeg-legacy first
        -- on legacy Kindles, with the regular bundled binary as rescue).
        self._ffmpeg_alt_cmd = ffmpeg_candidates[2]
        if self:_hasMtkSink() then
            self._use_persistent_pipeline = true
            logger.warn("MediaEngine: selected ffmpeg-pipe backend with persistent pipeline (MTK)")
        else
            logger.warn("MediaEngine: selected ffmpeg-pipe backend")
        end
        return self.backend, self.backend_cmd
    end

    -- 4) gst-play-1.0 -- preferred over gst-launch because playbin handles
    -- URI fragments (#t=) for time-offset seeking, which uridecodebin does not.
    if self:commandExists("gst-play-1.0") then
        self.backend = self.BACKENDS.GST_PLAY
        self.backend_cmd = "gst-play-1.0"
        if self:_hasMtkSink() then
            self._use_persistent_pipeline = true
            logger.warn("MediaEngine: selected gst-play-1.0 backend with persistent pipeline (MTK)")
        else
            logger.warn("MediaEngine: selected gst-play-1.0 backend")
        end
        return self.backend, self.backend_cmd
    end

    -- 4) gst-launch-1.0 -- build custom pipeline (fallback)
    if self:commandExists("gst-launch-1.0") then
        self.backend = self.BACKENDS.GST_PIPELINE
        self.backend_cmd = "gst-launch-1.0"
        if self:_hasMtkSink() then
            self._use_persistent_pipeline = true
            logger.warn("MediaEngine: selected gst-launch-1.0 backend with persistent pipeline (MTK)")
        else
            logger.warn("MediaEngine: selected gst-launch-1.0 backend")
        end
        return self.backend, self.backend_cmd
    end

    -- 6) aplay -- WAV only, no seeking
    if self:commandExists("aplay") then
        self.backend = self.BACKENDS.APLAY
        self.backend_cmd = "aplay"
        logger.warn("MediaEngine: selected aplay backend (WAV only, no seek)")
        return self.backend, self.backend_cmd
    end

    -- 7) bundled wav-play -- WAV only, no seeking
    local wav_play_path = self._plugin_dir .. "/wav-play"
    local f = io.open(wav_play_path, "r")
    if f then
        f:close()
        self.backend = self.BACKENDS.WAV_PLAY
        self.backend_cmd = wav_play_path
        logger.warn("MediaEngine: selected bundled wav-play backend (WAV only, no seek)")
        return self.backend, self.backend_cmd
    end

    logger.err("MediaEngine: no audio backend found")
    return nil, nil
end

-- ---------------------------------------------------------------------------
-- Kindle-specific backend detection
-- Mirrors the logic in TTSEngine:findAudioPlayer() for LIPC playermgr
-- and bundled kindle/gst-play backends.
-- ---------------------------------------------------------------------------

--- Check if the device is a Kindle via KOReader's Device module or
--- fallback heuristics.
-- @treturn bool
function MediaEngine:_isKindle()
    return Device.isKindle and Device:isKindle()
end

--- 2007-2011 speaker Kindles (K2/K3/DXG, K4, Touch, PW1): a real ALSA
--- codec and no Bluetooth hardware at all.  The A2DP machinery below
--- (pause keepalive, resume route cycling) has nothing to act on there
--- and only delays or muddles pause/resume, so every Kindle-specific
--- branch asks this first (issue #85).
-- @treturn bool
function MediaEngine:_isSpeakerKindle()
    return self:_isKindle() and Utils.isLegacyKindleModel()
end

--- Probe whether Kindle playermgr (LIPC) is available: lipc-set-prop,
--- lipc-get-prop exist, and com.lab126.playermgr InPlayback property
--- can be read (returns a digit).
-- @treturn string|nil "kindle-lipc" if available, nil otherwise
function MediaEngine:_detectKindleLipc()
    if not self:_isKindle() then return nil end

    local h = io.popen("command -v lipc-set-prop 2>/dev/null && command -v lipc-get-prop 2>/dev/null")
    if not h then return nil end
    local out = h:read("*a") or ""
    h:close()
    if out == "" then return nil end

    local ph = io.popen("lipc-get-prop com.lab126.playermgr InPlayback 2>&1")
    if not ph then return nil end
    local val = ph:read("*a") or ""
    ph:close()
    val = val:match("^%s*(%d+)")
    if val then
        -- playermgr service exists and responds.
        -- Check for wavparse in GStreamer plugins: if present, playermgr
        -- can decode WAV files via GStreamer natively.  If absent, audio
        -- files need-- to be transcoded to WAV and played via kindle-gst-play.
        local has_wavparse = false
        local gst_dirs = {"/usr/lib/gstreamer-1.0", "/usr/lib/gstreamer-0.10"}
        for _, dir in ipairs(gst_dirs) do
            local lsh = io.popen("ls " .. dir .. "/libgstwav* 2>/dev/null")
            if lsh then
                local ls_out = lsh:read("*a") or ""
                lsh:close()
                if ls_out:match("libgstwav") then
                    has_wavparse = true
                    break
                end
            end
        end
        if not has_wavparse then
            -- No wavparse -- playermgr cannot decode WAV natively.
            -- Only use kindle-lipc if we can detect the bundled gst-play
            -- as a fallback player for plain WAV files.
            -- If gst-play exists, we prefer KINDLE_GST_PLAY; if not,
            -- try kindle-lipc anyway (the file may be MP3 which playermgr
            -- handles natively via decodebin).
            local plugin_dir = self._plugin_dir or "."
            local gst_play_bin = plugin_dir .. "/kindle/gst-play"
            local gf = io.open(gst_play_bin, "r")
            if not gf then
                -- No gst-play available; skip LIPC if wavparse is absent
                -- because playermgr will fail silently on WAV files.
                -- MP3 files may still work, but we can't be sure.
                logger.warn("MediaEngine: Kindle LIPC available but no wavparse and no gst-play -- will try LIPC for non-WAV files")
            else
                gf:close()
                logger.warn("MediaEngine: Kindle LIPC available but no wavparse -- gst-play present for WAV fallback")
            end
        end
        logger.warn("MediaEngine: Found Kindle LIPC playermgr service, InPlayback=", val,
            "wavparse=", has_wavparse)
        return "kindle-lipc"
    end
    logger.warn("MediaEngine: lipc-get-prop playermgr InPlayback returned:", val)
    return nil
end

--- Probe for the bundled kindle/gst-play binary and verify that
--- GStreamer mixersink is available.  gst-play feeds raw PCM to
--- mixersink → audiomgrd → BT headphones.
-- @treturn string|nil "kindle-gst-play" if available, nil otherwise
function MediaEngine:_detectKindleGstPlay()
    if not self:_isKindle() then return nil end

    local plugin_dir = self._plugin_dir or "."
    local gst_play_bin = plugin_dir .. "/kindle/gst-play"
    local gf = io.open(gst_play_bin, "r")
    if not gf then
        logger.dbg("MediaEngine: kindle/gst-play not bundled")
        -- System pipelines alone are enough (see comment below).
        if self:commandExists("gst-launch-0.10")
                or self:commandExists("gst-launch-1.0") then
            self._gst_play_cmd = nil
            return "kindle-gst-play"
        end
        return nil
    end
    gf:close()

    -- The bundled binary may need the bundled dynamic linker: builds from
    -- the Nix cross toolchain carry a /nix/store ELF interpreter that does
    -- not exist on the device, so bare execution fails with "not found".
    -- Probe bare first, then wrapped (mirroring ttsengine).
    local linker = plugin_dir .. "/espeak-ng/lib/ld-linux-armhf.so.3"
    local lf = io.open(linker, "r")
    local candidates = { gst_play_bin }
    if lf then
        lf:close()
        table.insert(candidates, string.format(
            "%s --library-path %s/espeak-ng/lib:/usr/lib/tts:/usr/lib:/lib %s",
            linker, plugin_dir, gst_play_bin))
    end

    -- KinAMP-parity fallback (audio-less PW4-class Kindles): a native-glibc
    -- gst-play built with koxtoolchain runs under the SYSTEM linker -- no glibc
    -- mixing -- so it can load the device's old-glibc libgstmixersink.so where
    -- the compat candidates above crash.  Run bare: its ELF interpreter is the
    -- device's system linker and it dlopens libgstreamer by absolute path, so
    -- no linker wrapper or LD_LIBRARY_PATH is needed (KinAMP parity).
    -- Tried LAST: the loop breaks on the first candidate that reports
    -- mixersink=found, so devices where the compat binary works never reach this
    -- and cannot regress.
    --
    -- Soft-float kindlepw2 variant first (firmware < 5.16.3), then hard-float
    -- kindlehf variant (firmware >= 5.16.3).
    local native_bins = {
        plugin_dir .. "/kindle/gst-play-native-pw2",
        plugin_dir .. "/kindle/gst-play-native",
    }
    for _, native_bin in ipairs(native_bins) do
        local nf = io.open(native_bin, "r")
        if nf then
            nf:close()
            table.insert(candidates, native_bin)
        end
    end

    local gst_play_cmd = nil
    for _, cand in ipairs(candidates) do
        local ph = io.popen(cand .. " --probe 2>&1")
        if ph then
            local probe = ph:read("*a") or ""
            ph:close()
            -- Accept the binary as long as mixersink is present and usable.
            -- GStreamer warnings about unrelated plugins (e.g. ttssrc failing
            -- to load because libIvonaEInkAPI.so is stripped on newer
            -- firmware) do not affect our WAV playback path.
            if probe:match("mixersink=found")
                and not probe:match("mixersink=broken")
                and not probe:match("gstreamer=not_found") then
                gst_play_cmd = cand
                break
            end
        end
    end

    if gst_play_cmd then
        logger.warn("MediaEngine: Found bundled kindle-gst-play with mixersink")
        self._gst_play_cmd = gst_play_cmd
        return "kindle-gst-play"
    end

    -- Bundled binary unusable, but the kindle-gst-play backend can still
    -- play everything through the system GStreamer: WAV via raw PCM
    -- filesrc, other formats via bundled-ffmpeg streaming (see
    -- _playSystemGstLaunch*).  Selecting kindle-lipc here instead used to
    -- strand PW5 on the dead playermgr ("none of 4 strategies got
    -- InPlayback=1").
    if self:commandExists("gst-launch-0.10")
            or self:commandExists("gst-launch-1.0") then
        logger.warn("MediaEngine: bundled gst-play unusable, using system gst-launch pipelines")
        self._gst_play_cmd = nil
        return "kindle-gst-play"
    end

    logger.warn("MediaEngine: kindle-gst-play probe failed and no system gst-launch binary")
    return nil
end

-- ---------------------------------------------------------------------------
-- Duration probing
-- ---------------------------------------------------------------------------

function MediaEngine:_findFfprobe()
    if Device.isAndroid and Device:isAndroid() then
        return nil
    end
    -- Check bundled binary first (release zip may ship it as ffprobe.bin).
    if self._plugin_dir then
        local plugin_ffprobe = self._plugin_dir .. "/bin/ffprobe"
        local bin_path = plugin_ffprobe .. ".bin"
        local b = io.open(bin_path, "r")
        if b then
            b:close()
            os.remove(plugin_ffprobe)
            local ok = os.rename(bin_path, plugin_ffprobe)
            if ok then
                logger.warn("MediaEngine: renamed", bin_path, "to", plugin_ffprobe)
            else
                return bin_path
            end
        end
        local f = io.open(plugin_ffprobe, "r")
        if f then f:close() return plugin_ffprobe end
    end
    -- Fall back to PATH.
    local h = io.popen("command -v ffprobe 2>/dev/null")
    if h then
        local result = h:read("*l")
        h:close()
        if result and result ~= "" then return result end
    end
    return nil
end

function MediaEngine:_probeDurationFfprobe(path)
    local ffprobe = self:_findFfprobe()
    if not ffprobe then return nil end

    local cmd = string.format(
        '%s -v error -show_entries format=duration -of csv=p=0 %s 2>/dev/null',
        shellQuote(ffprobe), shellQuote(path)
    )
    local h = io.popen(cmd)
    if not h then return nil end
    local out = h:read("*a") or ""
    h:close()
    local secs = tonumber(out:match("^%s*([%d%.]+)"))
    if secs and secs > 0 then
        logger.dbg("MediaEngine: ffprobe duration =", secs)
        return secs
    end
    return nil
end

function MediaEngine:_probeDurationGstDiscoverer(path)
    local cmd = string.format(
        'gst-discoverer-1.0 %s 2>/dev/null | grep -i "^  Duration:"',
        shellQuote(path)
    )
    local h = io.popen(cmd)
    if not h then return nil end
    local out = h:read("*a") or ""
    h:close()
    -- Parse "  Duration: 0:11:36.163265306"
    local hh, mm, ss = out:match("Duration:%s*(%d+):(%d+):([%d%.]+)")
    if hh and mm and ss then
        local secs = tonumber(hh) * 3600 + tonumber(mm) * 60 + tonumber(ss)
        if secs and secs > 0 then
            logger.dbg("MediaEngine: gst-discoverer duration =", secs)
            return secs
        end
    end
    return nil
end

function MediaEngine:_probeDurationMpv(path)
    -- Quick probe via mpv --no-video --frames=0
    local cmd = string.format(
        "mpv --no-video --frames=0 --really-quiet --term-playing-msg='${=duration}' %s 2>/dev/null",
        shellQuote(path)
    )
    local h = io.popen(cmd)
    if not h then return nil end
    local out = h:read("*a") or ""
    h:close()
    local secs = tonumber(out:match("([%d%.]+)"))
    if secs and secs > 0 then
        logger.dbg("MediaEngine: mpv probe duration =", secs)
        return secs
    end
    return nil
end

function MediaEngine:_probeDurationWav(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    -- WAV header: byte 22-23 = channels, 24-27 = sample rate, 28-31 = byte rate,
    -- 40-43 = data chunk size
    f:seek("set", 22)
    local channels_data = f:read(2)
    local rate_data = f:read(4)
    f:seek("set", 40)
    local data_size_data = f:read(4)
    f:close()
    if not channels_data or not rate_data or not data_size_data then return nil end
    local channels = channels_data:byte(1) + channels_data:byte(2) * 256
    local rate = rate_data:byte(1) + rate_data:byte(2) * 256 +
                 rate_data:byte(3) * 65536 + rate_data:byte(4) * 16777216
    local data_size = data_size_data:byte(1) + data_size_data:byte(2) * 256 +
                      data_size_data:byte(3) * 65536 + data_size_data:byte(4) * 16777216
    if channels > 0 and rate > 0 and data_size > 0 then
        local secs = data_size / (rate * channels * 2)
        logger.dbg("MediaEngine: WAV header duration =", secs)
        return secs
    end
    return nil
end

function MediaEngine:probeDuration(path)
    local ext = path:match("%.([^.]+)$") or ""
    ext = ext:lower()

    -- ffprobe is most reliable for all formats
    local dur = self:_probeDurationFfprobe(path)
    if dur then return dur end

    -- Bundled ffmpeg (no ffprobe shipped): parse "Duration: HH:MM:SS.cc"
    -- from its banner output.
    local ffmpeg = self:_findFfmpeg()
    if ffmpeg then
        local h = io.popen(string.format(
            "%s -i '%s' 2>&1", ffmpeg:gsub("'", "'\\''"), path:gsub("'", "'\\''")))
        if h then
            local out = h:read("*a") or ""
            h:close()
            local hh, mm, ss = out:match("Duration:%s*(%d+):(%d+):([%d%.]+)")
            if hh then
                return tonumber(hh) * 3600 + tonumber(mm) * 60 + tonumber(ss)
            end
        end
    end

    -- gst-discoverer-1.0 fallback (Kobo, etc.)
    dur = self:_probeDurationGstDiscoverer(path)
    if dur then return dur end

    -- mpv can also probe
    if self.backend == self.BACKENDS.MPV then
        dur = self:_probeDurationMpv(path)
        if dur then return dur end
    end

    -- WAV fallback: parse header directly
    if ext == "wav" then
        dur = self:_probeDurationWav(path)
        if dur then return dur end
    end

    logger.warn("MediaEngine: could not probe duration for", path)
    return nil
end

-- ---------------------------------------------------------------------------
-- IPC helpers (mpv)
-- ---------------------------------------------------------------------------

function MediaEngine:_hasLuaSocket()
    local ok, socket = pcall(require, "socket")
    return ok and socket ~= nil
end

--- True when the FFI AF_UNIX client can run.  KOReader's LuaSocket is
--- built without socket.unix, so on desktop Linux this client is the
--- only working mpv IPC channel (issue #101).
function MediaEngine:_mpvFfiIpcAvailable()
    return pcall(function()
        return ffi.C.socket and ffi.C.connect
            and ffi.C.send and ffi.C.recv and ffi.C.close
    end)
end

--- IPC client ready: a socket server was requested and we have a client
--- for it (LuaSocket's socket.unix or the FFI fallback).
function MediaEngine:_mpvIpcUsable()
    return self._socket_path ~= nil
        and (self:_hasLuaSocket() or self:_mpvFfiIpcAvailable())
end

function MediaEngine:_mpvSendIpc(cmd_table, timeout_ms)
    timeout_ms = timeout_ms or 500
    if not self._socket_path then return nil end

    -- Try LuaSocket first
    if self:_hasLuaSocket() then
        local ok, socket = pcall(require, "socket")
        if ok then
            local unix = socket.unix and socket.unix()
            if unix then
                unix:settimeout(timeout_ms / 1000)
                local connected, err = unix:connect(self._socket_path)
                if connected then
                    local ok_json, json = pcall(require, "json")
                    if ok_json and json then
                        local payload = json.encode(cmd_table) .. "\n"
                        unix:send(payload)
                        local response = unix:receive("*l")
                        unix:close()
                        if response then
                            local ok2, decoded = pcall(json.decode, response)
                            if ok2 then return decoded end
                        end
                    end
                else
                    logger.dbg("MediaEngine: LuaSocket connect failed:", err)
                end
            end
        end
    end

    -- Fallback: raw AF_UNIX client via FFI.  KOReader's LuaSocket has no
    -- socket.unix and open(2) can never connect to a socket file, so this
    -- is what makes pause/seek/quit/time-pos work at all on desktop
    -- Linux (issue #101).
    if self:_mpvFfiIpcAvailable() then
        local ok_json, json = pcall(require, "json")
        if ok_json and json then
            local AF_UNIX, SOCK_STREAM = 1, 1
            local SOL_SOCKET, SO_RCVTIMEO = 1, 20
            local fd = ffi.C.socket(AF_UNIX, SOCK_STREAM, 0)
            if fd >= 0 then
                local addr = ffi.new("struct sockaddr_un")
                addr.sun_family = AF_UNIX
                ffi.copy(addr.sun_path, self._socket_path:sub(1, 107))
                local rc = ffi.C.connect(fd,
                    ffi.cast("struct sockaddr *", addr), ffi.sizeof(addr))
                if rc == 0 then
                    -- Bound the wait so a wedged mpv cannot freeze the UI.
                    local tv = ffi.new("struct timeval")
                    tv.tv_sec = 0
                    tv.tv_usec = timeout_ms * 1000
                    pcall(function()
                        ffi.C.setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO,
                            tv, ffi.sizeof(tv))
                    end)
                    local payload = json.encode(cmd_table) .. "\n"
                    ffi.C.send(fd, payload, #payload, 0)
                    local buf = ffi.new("char[4096]")
                    local n = ffi.C.recv(fd, buf, 4096, 0)
                    ffi.C.close(fd)
                    if n and n > 0 then
                        -- Skip any interleaved event lines; return the
                        -- first real command response.
                        for line in ffi.string(buf, n):gmatch("[^\r\n]+") do
                            local ok2, decoded = pcall(json.decode, line)
                            if ok2 and decoded and decoded.event == nil then
                                return decoded
                            end
                        end
                    end
                else
                    ffi.C.close(fd)
                    logger.dbg("MediaEngine: FFI IPC connect failed")
                end
            end
        end
    end

    return nil
end

function MediaEngine:_mpvSendFifo(command_str)
    if not self._fifo_path then return false end
    local f = io.open(self._fifo_path, "w")
    if f then
        f:write(command_str .. "\n")
        f:close()
        return true
    end
    return false
end

function MediaEngine:_setupMpvIpc()
    local tmpdir = self:_getTempDir()
    local gen = self.play_generation

    -- Try Unix socket first
    self._socket_path = string.format("%s/mpv-audiobook-%d.sock", tmpdir, gen)
    -- Remove stale socket
    os.remove(self._socket_path)

    -- Also prepare FIFO fallback
    self._fifo_path = string.format("%s/mpv-fifo-%d", tmpdir, gen)
    os.remove(self._fifo_path)
    if ffi.C.mkfifo then
        ffi.C.mkfifo(self._fifo_path, 384) -- 0600 octal = 384 decimal
    else
        os.execute("mkfifo '" .. self._fifo_path:gsub("'", "'\\''") .. "'")
    end
end

function MediaEngine:_cleanupIpc()
    if self._socket_path then
        os.remove(self._socket_path)
        self._socket_path = nil
    end
    if self._fifo_path then
        os.remove(self._fifo_path)
        self._fifo_path = nil
    end
    if self._ipc_file then
        os.remove(self._ipc_file)
        self._ipc_file = nil
    end
end

-- ---------------------------------------------------------------------------
-- Playback control
-- ---------------------------------------------------------------------------

function MediaEngine:load(path)
    if not path or path == "" then
        logger.err("MediaEngine: load() called with empty path")
        return false
    end

    self:detectBackend()
    if not self.backend then
        logger.err("MediaEngine: no backend available")
        return false
    end

    self.current_path = path
    self.current_duration = self:probeDuration(path)
    self.is_playing = false
    self.is_paused = false
    self._seek_offset = 0
    self._use_progress_position = false
    self._progress_file = nil

    logger.warn("MediaEngine: loaded", path,
        "backend=", self.backend,
        "duration=", self.current_duration)
    return true
end

-- Kobo MTK: the Bluetooth daemon can be left in a nonstop discovery loop
-- (10 s on / 4 s off) that starves the A2DP stream: AirPods drop audio
-- after ~10 s. Stop any discovery before playback. Fire-and-forget so it
-- can never block the UI.
function MediaEngine:_stopMtkDiscovery()
    if not self._use_persistent_pipeline then return end
    os.execute("dbus-send --system --print-reply --reply-timeout=3000 "
        .. "--dest=com.kobo.mtk.bluedroid /org/bluez/hci0 "
        .. "org.bluez.Adapter1.StopDiscovery >/dev/null 2>&1 &")
    logger.warn("MediaEngine: requested MTK StopDiscovery before playback")
end

-- Restart playback at pos, keeping the caller's callbacks.
function MediaEngine:_restartAt(pos, reason)
    local saved_on_complete = self._on_complete
    local saved_on_fail = self._on_fail
    logger.warn("MediaEngine: restart at", pos, "reason=", reason)
    self._seek_offset = pos
    self:stop()
    local restart_gen = self.play_generation
    UIManager:scheduleIn(1.0, function()
        if self.play_generation ~= restart_gen then return end
        self:play(saved_on_complete, saved_on_fail)
    end)
end

-- How long a play pressed without a headset waits for one. Real pairing and
-- walking-back delays are seconds to a couple of minutes; after this, fail
-- cleanly instead of leaving the app claiming to play with no audio.
local BT_WAIT_GIVE_UP_S = 30 * 60

-- MTK: playback started before the headset connected goes to a dead route
-- and never re-attaches. Poll for a connected audio device and restart from
-- where play was pressed (nothing was heard). A fallback pipeline that is
-- already running gives up after two minutes; a play held for a headset
-- waits up to BT_WAIT_GIVE_UP_S.
function MediaEngine:_startBtReattachWatcher(gen, from_pos)
    local bt = self.plugin and self.plugin.bt_manager
    if not bt then return end
    local tried_at = UIManager:getTime()
    local tries, seen = 0, false
    local function check()
        if self.play_generation ~= gen or not self.is_playing then return end
        -- A headset that never arrives must not leave a silent "playing"
        -- state, and must not start audio behind the user much later.
        if self._waiting_for_bt
                and UIManager:getTime() - tried_at > time.s(BT_WAIT_GIVE_UP_S) then
            logger.warn("MediaEngine: no headset after", BT_WAIT_GIVE_UP_S,
                "s; giving up")
            self._waiting_for_bt = nil
            self.is_playing = false
            local fail = self._on_fail
            if fail then
                pcall(fail, "Bluetooth audio device did not connect")
            end
            return
        end
        -- Paused while waiting: don't start audio behind the user's back.
        if self.is_paused then
            UIManager:scheduleIn(3, check)
            return
        end
        if seen then
            self:_restartAt(self._waiting_for_bt and (self._seek_offset or from_pos)
                or from_pos, "bt device connected")
            return
        end
        tries = tries + 1
        if tries > 40 and not self._waiting_for_bt then
            logger.warn("MediaEngine: reattach watcher gave up")
            return
        end
        pcall(bt.clearAudioDeviceCache, bt)
        local ok, up = pcall(bt.anyAudioDeviceConnected, bt)
        -- Give A2DP a few seconds to come up after the link connects.
        if ok and up then seen = true end
        -- Nothing is running while we wait, so keep waiting, just less often.
        UIManager:scheduleIn(tries > 40 and 10 or 3, check)
    end
    UIManager:scheduleIn(3, check)
end

-- MTK: the A2DP stream sometimes never starts (daemon clock stuck at
-- ~0.2 s, no "PSM setting: 0" in dmesg): silence and a frozen highlight.
-- Restart from the start point up to twice, then tell the user.
function MediaEngine:_startAudiooutStallWatchdog(gen)
    local start_pos = self._seek_offset or 0
    local last_pos, still, good = nil, 0, 0
    local function check()
        if self.play_generation ~= gen or not self.is_playing
                or not self._audioout_external then return end
        if self.is_paused then
            UIManager:scheduleIn(2, check)
            return
        end
        local ok, st = pcall(function()
            return self._audioout_client:status(300)
        end)
        local pos = ok and st and st.pos_ms and st.pos_ms / 1000 or nil
        -- A seek inside the same stream (soft epoch) moves the clock either
        -- way; a jump back is progress too, not a stall.
        if pos and last_pos and math.abs(pos - last_pos) > 0.5 then
            still = 0
            good = good + 1
            if good >= 5 then
                self._stall_retries = 0
                return
            end
        else
            still = still + 1
            good = 0
        end
        last_pos = pos or last_pos
        if still >= 4 then
            self._stall_retries = (self._stall_retries or 0) + 1
            if self._stall_retries <= 2 then
                -- Restart where the stream is now, not where play() began:
                -- seeks since then (line skips, page skips) do not start a
                -- new play() and left start_pos stale (a seek back to 654 s
                -- restarted at 751 s).
                local here = pos
                if not here then
                    local ok_p, p = pcall(self.getPosition, self)
                    here = ok_p and tonumber(p) or nil
                end
                logger.warn("MediaEngine: audioout stalled at", pos,
                    "retry", self._stall_retries)
                self:_restartAt(here or start_pos, "audio stalled")
            else
                self._stall_retries = 0
                logger.warn("MediaEngine: audioout still stalled; giving up")
                local InfoMessage = require("ui/widget/infomessage")
                UIManager:show(InfoMessage:new{
                    text = _("Bluetooth audio isn't starting.\nTurn Bluetooth off and on, then press play again."),
                })
            end
            return
        end
        UIManager:scheduleIn(2, check)
    end
    UIManager:scheduleIn(4, check)
end

function MediaEngine:play(on_complete, on_fail, pulse_sink)
    if not self.current_path then
        logger.err("MediaEngine: play() called without load()")
        if on_fail then on_fail("no file loaded") end
        return false
    end
    pcall(self._stopMtkDiscovery, self)

    -- Kindle A2DP (AirPods): any stop→play gap (seek, track advance, resume)
    -- lets audiomgrd suspend the datapath.  Park silence first so orphan-kill
    -- never leaves the mixer empty.
    if self:_isKindle() and self:_kindleNeedsPipelineRestartOnResume() then
        -- Speaker Kindles have no A2DP datapath: the keepalive stream there
        -- is a gst-launch that cannot render and only needs cleaning up.
        if not self._keepalive_pid and not self:_isSpeakerKindle() then
            self:_startKindleA2dpKeepalive("play-bridge")
        end
        self:_killOrphanKindleGstPipelines("play-preflight", 100000, { content_only = true })
    elseif self:_isKindle() then
        self:_killOrphanKindleGstPipelines("play-preflight", 300000)
    end

    self:stop()
    local gen = self:_nextGeneration()
    self._on_complete = on_complete
    self._on_fail = on_fail
    self.is_playing = false
    self.is_paused = false
    self._android_playback_confirmed = false

    if self._use_persistent_pipeline then
        -- This pipeline feeds the A2DP sink, so this playback is going over
        -- Bluetooth.  With no device connected it is silence, and the media
        -- path had no advisory at all: the read-aloud path started the
        -- disconnect watcher, this one never did.  See BtUI.warnIfBtRouteSilent.
        if self.plugin and self.plugin.bt_ui then
            self.plugin.bt_ui.startWatcher(self.plugin)
            self.plugin.bt_ui.warnIfBtRouteSilent(self.plugin, true)
        end
        local ok = self:_playPersistentPipeline(gen)
        if ok then
            self.is_playing = true
            self._play_start_time = UIManager:getTime()
            self._pause_start_time = nil
            self._total_pause_ms = 0
            return true
        end
        local bt = self.plugin and self.plugin.bt_manager
        if bt and bt.anyAudioDeviceConnected and not bt:anyAudioDeviceConnected() then
            -- No headset yet (Bluetooth still coming up). Keep the persistent
            -- path and restart once a device connects, instead of playing on
            -- into a dead route for the rest of the session.
            -- Don't start the fallback ffmpeg|gst pipeline: it feeds the MTK
            -- sink with no headset attached (nothing is heard) and was running
            -- while the headset reconnected right before a full device reset.
            -- Hold the position and start for real once a device connects.
            logger.warn("MediaEngine: no BT audio device at play; waiting for headset")
            self._waiting_for_bt = true
            self.is_playing = true
            self._play_start_time = UIManager:getTime()
            self._pause_start_time = nil
            self._total_pause_ms = 0
            self:_startBtReattachWatcher(gen, self._seek_offset or 0)
            return true
        else
            logger.warn("MediaEngine: persistent pipeline play failed, falling back to standard backend")
            self._use_persistent_pipeline = false
            self._reattach_from = nil
        end
    end

    local ok = false
    if self.backend == self.BACKENDS.MPV then
        ok = self:_playMpv(gen)
    elseif self.backend == self.BACKENDS.MPLAYER then
        ok = self:_playMplayer(gen)
    elseif self.backend == self.BACKENDS.FFMPEG_PIPE then
        ok = self:_playFfmpegPipe(gen, pulse_sink)
    elseif self.backend == self.BACKENDS.GST_PLAY then
        ok = self:_playGstPlay(gen)
    elseif self.backend == self.BACKENDS.GST_PIPELINE then
        ok = self:_playGstPipeline(gen)
    elseif self.backend == self.BACKENDS.APLAY or self.backend == self.BACKENDS.WAV_PLAY then
        ok = self:_playAplay(gen)
    elseif self.backend == self.BACKENDS.KINDLE_GST_PLAY then
        ok = self:_playKindleGstPlay(gen)
    elseif self.backend == self.BACKENDS.KINDLE_LIPC then
        ok = self:_playKindleLipc(gen)
    elseif self.backend == self.BACKENDS.ANDROID then
        ok = self:_playAndroid(gen)
    else
        logger.err("MediaEngine: unknown backend", self.backend)
        if on_fail then on_fail("unknown backend") end
        return false
    end

    if ok then
        self.is_playing = true
        self.is_paused = false
        self._play_start_time = UIManager:getTime()
        self._pause_start_time = nil
        self._total_pause_ms = 0
        if self._reattach_from then
            self:_startBtReattachWatcher(self.play_generation, self._reattach_from)
            self._reattach_from = nil
        end
    else
        self.is_playing = false
        self.is_paused = false
    end
    return ok
end

--[[--
Spawn a backend command in the background, capture its PID, and start the
position poller + completion watcher.  Every spawning backend shares this
boilerplate; only the command string and a few shell knobs differ.

@param cmd   string  the shell command to run inside `sh -c`
@param gen   number  the play generation guarding the deferred PID read
@param opts  table   optional:
  name   string   label for the temp PID file and logs (default "audio")
  exec   bool     prefix the command with `exec` (default true).  Use false
                  for pipelines: `exec a | b` would replace the shell with the
                  last stage, losing the PID we just echoed.
  setsid bool     run under setsid so kill(-pid) reaches the whole group
                  (needed for ffmpeg|gst pipelines)
  quiet  bool     redirect the wrapper's stdout/stderr to /dev/null
  delay  number   seconds to wait before reading the PID file (default 0.3)
@return true
--]]
function MediaEngine:_spawnTracked(cmd, gen, opts)
    opts = opts or {}
    local name = opts.name or "audio"
    local pid_file = self:_getTempDir() .. "/" .. name .. "-pid-" .. gen
    os.remove(pid_file)

    local setsid = ""
    if opts.setsid and self:commandExists("setsid") then setsid = "setsid " end
    local exec = (opts.exec ~= false) and "exec " or ""
    local redirect = opts.quiet and " >/dev/null 2>&1" or ""
    local wrapper = string.format(
        "%ssh -c 'echo $$ > %s; %s%s'%s &",
        setsid, pid_file, exec, cmd:gsub("'", "'\\''"), redirect)
    os.execute(wrapper)

    -- Retry PID capture a few times: on slow Kindle devices the wrapper shell
    -- may not have written the PID file within the first 0.3 s, leaving the
    -- old pipeline untracked.  An untracked pipeline keeps playing across seeks
    -- and sounds like audio looping/stuttering.
    local function try_capture_pid(attempt)
        if self.play_generation ~= gen then return end
        local pf = io.open(pid_file, "r")
        local pid
        if pf then
            local pid_str = pf:read("*l")
            pf:close()
            pid = tonumber(pid_str)
        end
        if pid then
            self.audio_pid = pid
            logger.warn("MediaEngine: " .. name .. " PID =", self.audio_pid)
            os.remove(pid_file)
            self:_startPositionPoller(gen)
            self:_startCompletionWatcher(gen)
        elseif attempt < 5 then
            -- Kindle + AirPods: PID file can lag >0.3s while A2DP renegotiates.
            -- Retry longer before giving up — never orphan-kill here: that was
            -- murdering the just-started stream (brief sound, then silence).
            UIManager:scheduleIn(0.25, function()
                try_capture_pid(attempt + 1)
            end)
        else
            logger.warn("MediaEngine: " .. name .. " PID capture failed after retries")
            -- Last resort: recover PID from the abk-progress ffmpeg cmdline
            -- without killing anything.
            if name == "kindle-gst" and self:_isKindle() then
                local ph = io.popen("pgrep -f 'abk-progress-" .. tostring(gen) .. "' 2>/dev/null")
                if ph then
                    local recovered = tonumber((ph:read("*l") or ""):match("%d+"))
                    ph:close()
                    if recovered then
                        self.audio_pid = recovered
                        logger.warn("MediaEngine: recovered kindle-gst PID via pgrep =", recovered)
                    end
                end
            end
            os.remove(pid_file)
            self:_startPositionPoller(gen)
            self:_startCompletionWatcher(gen)
        end
    end
    UIManager:scheduleIn(opts.delay or 0.3, function()
        try_capture_pid(1)
    end)

    return true
end

-- The native Kobo Pulse pipeline is a direct child. Until waitpid collects
-- it, its PID stays reserved, including while its whole group is stopped.
local function pulseWorkerRunning(worker)
    if worker.collected then return false end
    local result
    repeat
        result = ffi.C.waitpid(worker.pid, worker.status, ffi.C.WNOHANG)
    until result >= 0 or ffi.errno() ~= ffi.C.EINTR
    worker.collected = result ~= 0
    if result < 0 then worker.status[0] = -1 end
    return not worker.collected
end

local function signalPulseWorker(worker, signal)
    if not pulseWorkerRunning(worker) then return false end
    return ffi.C.kill(-worker.pid, signal) == 0 or ffi.C.kill(worker.pid, signal) == 0
end

function MediaEngine:_spawnPulseWorker(cmd, gen)
    local util = require("ffi/util")
    local pid, err = util.runInSubProcess(function()
        if ffi.C.setpgid(0, 0) ~= 0 then ffi.C._exit(126) end
        ffi.C.execl("/bin/sh", "sh", "-c", cmd, nil)
        ffi.C._exit(127)
    end)
    if not pid then
        logger.warn("MediaEngine: failed to start Kobo Pulse worker", err)
        if self._on_fail then self._on_fail("Could not start the Kobo audio worker") end
        return false
    end
    -- Set the group on both sides of fork so a tap on Pause or Exit can
    -- address it immediately, even before the child has been scheduled.
    ffi.C.setpgid(pid, pid)
    self:_recordPulseWorker(pid)
    self._pulse_worker = { pid = pid, status = ffi.new("int[1]") }
    if self._device_volume then self._device_volume:setStreamGroup(pid) end
    self.audio_pid = pid
    self:_startCompletionWatcher(gen)
    return true
end

local function stopPulseWorker(worker)
    -- SIGTERM stays pending on SIGSTOP. Kill the private group now, before
    -- KOReader clears its UI task queue. Only collecting the child can wait.
    if not signalPulseWorker(worker, 9) then return end
    local function reap()
        if pulseWorkerRunning(worker) then UIManager:scheduleIn(0.1, reap) end
    end
    reap()
end

-- ---------------------------------------------------------------------------
-- Android MediaPlayer playback (Boox, KOReader Android)
-- ---------------------------------------------------------------------------

function MediaEngine:_playAndroid(gen)
    local player = self:_ensureAndroidPlayer()
    if not player then
        logger.err("MediaEngine: Android MediaPlayer unavailable")
        if self._on_fail then self._on_fail("android mediaplayer unavailable") end
        return false
    end

    pcall(function() player:stop() end)

    -- Store rate on the player before play(); JNI applies it after prepare().
    pcall(function()
        player:setSpeed(self._playback_speed or 1.0)
    end)

    local offset = self._seek_offset or 0
    local seek_ms = math.floor(offset * 1000)
    local ok = player:play(self.current_path, seek_ms)
    if not ok then
        logger.err("MediaEngine: Android play failed for", self.current_path)
        if self._on_fail then self._on_fail("android playback failed") end
        return false
    end

    local dur_ms = player:getDurationMs()
    if dur_ms and dur_ms > 0 then
        self.current_duration = dur_ms / 1000
    end

    self._android_playback_confirmed = false
    -- Match Readest-style SMIL sync: highlight at the Media Overlay clock
    -- (clipBegin), not an artificial delay.  BT/e-ink micro-skew is handled
    -- by the Overlay sync offset setting / mini-player −/+ nudge (100 ms).
    -- The old 0.25 s default made sentence underlines visibly lag the narration.
    self.position_latency_s = 0

    logger.warn("MediaEngine: Android play", self.current_path,
        "offset=", offset, "duration=", self.current_duration)

    -- Apply saved media volume (♪ buttons) as MediaPlayer gain.
    pcall(function()
        player:setVolume(self._volume or 1.0)
    end)

    self:_startAndroidCompletionWatcher(gen)
    return true
end

function MediaEngine:_startAndroidCompletionWatcher(gen)
    local player = self._android_player
    if not player then return end
    local poll_count = 0
    -- Slow playback needs proportionally more 0.1 s polls to reach the end.
    local max_polls = math.max(600,
        math.floor((self.current_duration or 300) * 10
            / math.min(1.0, math.max(0.25, self._playback_speed or 1.0))))
    local function poll()
        if self.play_generation ~= gen then return end
        if not self.is_playing then return end
        if self.is_paused then
            UIManager:scheduleIn(0.25, poll)
            return
        end
        poll_count = poll_count + 1
        if poll_count == 15 and not self._android_playback_confirmed then
            if player._ever_confirmed_playing or player._audio_started then
                self._android_playback_confirmed = true
            else
                -- Only fail if MediaPlayer never produced a progressing position.
                local pos_ms = player:getPositionMs() or 0
                local start_ms = math.floor((self._seek_offset or 0) * 1000)
                if pos_ms <= start_ms + 100 then
                    logger.err("MediaEngine: Android playback failed to start")
                    self.is_playing = false
                    if self._on_fail then
                        local cb = self._on_fail
                        self._on_fail = nil
                        cb("android playback failed to start")
                    end
                    return
                end
                self._android_playback_confirmed = true
            end
        end
        if player:isPlaying() or player._ever_confirmed_playing then
            self._android_playback_confirmed = true
        end
        if player:isPlaybackDone() then
            self.is_playing = false
            self.is_paused = false
            if self._on_complete then
                local cb = self._on_complete
                self._on_complete = nil
                cb()
            end
            return
        end
        if poll_count >= max_polls then
            logger.warn("MediaEngine: Android playback timed out")
            pcall(function() player:stop() end)
            self.is_playing = false
            if self._on_fail then
                local cb = self._on_fail
                self._on_fail = nil
                cb("android playback timeout")
            end
            return
        end
        UIManager:scheduleIn(0.2, poll)
    end
    UIManager:scheduleIn(0.4, poll)
end

function MediaEngine:_playMpv(gen)
    self:_setupMpvIpc()

    -- IPC: --input-ipc-server whenever we have a client for it (LuaSocket's
    -- socket.unix or the FFI fallback).  The --input-file FIFO needs its
    -- reader to exist before writers open it, so it is the last resort.
    local ipc_arg
    self._mpv_ipc_ok = self:_hasLuaSocket() or self:_mpvFfiIpcAvailable()
    if self._mpv_ipc_ok then
        ipc_arg = string.format('--input-ipc-server="%s"', self._socket_path)
    else
        ipc_arg = string.format('--input-file="%s"', self._fifo_path)
    end

    -- Start at the requested offset: chapter jumps and "read from here"
    -- launch with _seek_offset set and the position estimate adds it, so
    -- playback must begin there or the highlight leads the audio by
    -- exactly that margin (issue #101).
    local start_arg = ""
    if self._seek_offset and self._seek_offset > 0 then
        start_arg = string.format(" --start=%.3f", self._seek_offset)
    end

    -- NOTE: no trailing "&" inside the wrapper command.  The wrapper is
    -- already backgrounded; an inner "&" detaches mpv from the shell and
    -- the pidfile then records a shell that exits immediately, so the
    -- completion watcher believes every clip finished at once and the
    -- next one starts while the last is still playing (issue #101).
    local cmd = string.format(
        '%s %s%s --no-video --really-quiet --idle=no --keep-open=no "%s"',
        self.backend_cmd,
        ipc_arg,
        start_arg,
        self.current_path:gsub('"', '\\"')
    )

    logger.warn("MediaEngine: mpv launch gen=", gen, "cmd=", cmd:sub(1, 200))

    -- Spawn in background and capture PID; exec replaces the shell, so
    -- the recorded PID is mpv's.
    local pid_file = self:_getTempDir() .. "/mpv-pid-" .. gen
    os.remove(pid_file)
    local wrapper = string.format("sh -c 'echo $$ > %s; exec %s' &", pid_file, cmd)
    os.execute(wrapper)

    -- Wait briefly for PID file
    UIManager:scheduleIn(0.2, function()
        if self.play_generation ~= gen then return end
        local pf = io.open(pid_file, "r")
        if pf then
            local pid_str = pf:read("*l")
            pf:close()
            self.audio_pid = tonumber(pid_str)
            logger.warn("MediaEngine: mpv PID =", self.audio_pid)
        end
        os.remove(pid_file)
        self:_startPositionPoller(gen)
        self:_startCompletionWatcher(gen)
    end)

    return true
end

function MediaEngine:_playMplayer(gen)
    self._ipc_file = self:_getTempDir() .. "/mplayer-fifo-" .. gen
    os.remove(self._ipc_file)
    os.execute("mkfifo '" .. self._ipc_file:gsub("'", "'\\''") .. "'")

    local cmd = string.format(
        '%s -slave -input file="%s" -really-quiet -novideo "%s" &',
        self.backend_cmd,
        self._ipc_file,
        self.current_path:gsub('"', '\\"')
    )

    logger.warn("MediaEngine: mplayer launch gen=", gen)
    os.execute(cmd)

    UIManager:scheduleIn(0.3, function()
        if self.play_generation ~= gen then return end
        self:_startPositionPoller(gen)
        self:_startCompletionWatcher(gen)
    end)

    return true
end

--- Build the BlueALSA aplay command for the ffmpeg-pipe sink on a
-- BlueZ Kobo, or nil when BT audio should not be used (different stack,
-- no connected audio device, BlueALSA unavailable).  Ensures the
-- BlueALSA daemon is running first; may block for a few seconds while
-- it starts.  The returned string includes the env prefix the aplay
-- invocation needs.
-- @treturn string|nil
function MediaEngine:_bluealsaSinkCommand()
    local bt = self.plugin.bt_manager
    if bt:getStackType() ~= "bluez" then return nil end
    local connected = false
    for _, dev in ipairs(bt:listAudioDevices() or {}) do
        if dev.connected then
            connected = true
            break
        end
    end
    if not connected then return nil end
    if not bt:hasBluealsaAvailable() then return nil end
    -- ensureBluealsa also replaces a daemon that started while the
    -- controller was not answering: it is alive but registered no A2DP
    -- endpoints, so every PCM open fails (issue #93).
    if not bt:ensureBluealsa() and not bt:isBluealsaRunning() then
        logger.warn("MediaEngine: BlueALSA did not start, falling back to aplay")
        return nil
    end
    return bt:getBluealsaEnv()
        .. "aplay -f S16_LE -r 44100 -c 2 -D " .. bt:getBluealsaDevice()
end

function MediaEngine:_playFfmpegPipe(gen, pulse_sink)
    -- ffmpeg decodes to raw PCM; on Kobo we pipe through gstreamer
    -- to the MTK Bluetooth sink because aplay has no ALSA soundcards.
    -- We use raw s16le instead of WAV because wavparse chokes on piped
    -- WAV streams with incomplete headers.
    -- Seeking is done via process restart with -ss offset.
    -- Pause/resume uses SIGSTOP/SIGCONT on the shell PID.
    local offset = self._seek_offset or 0
    local path = self.current_path:gsub('"', '\\"')
    local ffmpeg = self.backend_cmd
    self._used_bluealsa_sink = false

    -- Detect whether to use gstreamer + mtkbtmwrpcaudiosink or fall back to aplay
    local has_mtk_sink = false
    local has_gst_launch = self:commandExists("gst-launch-1.0")
    if has_gst_launch then
        local h = io.popen("gst-inspect-1.0 mtkbtmwrpcaudiosink >/dev/null 2>&1 && echo yes || echo no")
        if h then
            has_mtk_sink = h:read("*l") == "yes"
            h:close()
        end
    end

    -- Raw PCM format: s16le, 44100 Hz, stereo.
    -- gstreamer pipeline uses audio/x-raw caps instead of wavparse.
    local player_cmd
    local bt = self.plugin and self.plugin.bt_manager
    local pulse = pulse_sink or (Device:isKobo() and bt and bt:hasNativePulse())
    self._pulse_error_file = nil
    if pulse then
        local server = "unix:/run/pulse/native"
        local addr = self.plugin:getSetting("bt_device_addr", "")
        local sink = pulse_sink or bt:readAlongPulseSink(addr)
        if not sink then
            local message = "Kobo audio service has no connected Bluetooth headphone output."
            if bt:supportsAutoReadAlongBluetooth() and self.plugin:allowReadAlongBluetooth()
                    and bt:autoReadAlongBluetoothEnabled(self.plugin)
                    and bt:restoreReadAlongBluetooth(self.plugin, nil, nil, true) then
                message = addr ~= "" and "Reconnecting headphones. Try Play again once connected."
                    or "Turning Bluetooth on. Select your headphones in Tools → Bluetooth, then press Play."
            end
            logger.warn("MediaEngine:", message)
            if self._on_fail then self._on_fail(message) end
            return false
        end
        self._pulse_sink = sink
        self:_attachDeviceVolume(sink)
        self._pulse_error_file = "/tmp/koreader-pulse-failure-" .. gen
        os.remove(self._pulse_error_file)
        -- paplay reports the server's stream time, already adjusted for output latency.
        self._pulse_clock = self:_newPulseClock("/tmp/koreader-pulse-time-" .. gen, offset)
        os.remove(self._pulse_clock.path)
        -- Watch the output (BtUI.watchActiveOutput): a drop of these headphones
        -- pauses, and their buttons are re-attached whenever their node is new.
        -- A non-Bluetooth output retires any earlier watch.
        local bt_ui = self.plugin.bt_ui
        if bt_ui and bt_ui.watchActiveOutput then
            local ok, err = pcall(bt_ui.watchActiveOutput, self.plugin, self)
            if not ok then logger.warn("MediaEngine: output watch failed:", err) end
        end
        self.position_latency_s = 0
        -- Stream volume: the new stream starts at the level held, not at the
        -- server's default (the write that follows sets the same level).
        local start_volume = self:_pulseStartVolume()
        player_cmd = "LC_ALL=C /usr/bin/paplay --verbose --latency-msec=100 --server=" .. server .. " --device=" .. sink
            .. (start_volume and (" --volume=" .. start_volume) or "")
            .. " --raw --format=s16le --rate=44100 --channels=2 2>" .. self._pulse_clock.path
    elseif has_mtk_sink then
        player_cmd = 'gst-launch-1.0 fdsrc fd=0 ! audio/x-raw,format=S16LE,rate=44100,channels=2 ! audioconvert ! audioresample ! mtkbtmwrpcaudiosink'
    else
        player_cmd = 'aplay -f S16_LE -r 44100 -c 2'
        -- On BlueZ Kobo devices (Libra 2, Sage fw >= 4.38, ...), route to
        -- the connected Bluetooth device through the BlueALSA PCM.  Bare
        -- aplay plays to the default ALSA device: the internal speaker
        -- where one exists, and nothing at all on MTK hardware, which
        -- exposes no ALSA card under KOReader (issue #93).
        if Device.isKobo and Device:isKobo()
                and self.plugin and self.plugin.bt_manager then
            local bt = self.plugin.bt_manager
            local bt_cmd = self:_bluealsaSinkCommand()
            -- audioout daemon (Tier 2): ffmpeg feeds the daemon's fifo and
            -- the daemon owns the bluealsa PCM (real hardware-delay clock,
            -- keepalive on pause).  Falls back to aplay on any refusal.
            if bt_cmd and self.plugin.getSetting
                    and self.plugin:getSetting("audioout_enabled", true) then
                local ao = self:_getAudioOut()
                local addr = self.plugin:getSetting("bt_device_addr", nil)
                local dev = (ao and addr)
                    and ("plug:" .. bt:getBluealsaDevice(addr)) or nil
                local r = dev and ao:externalStart(44100, 2, dev) or nil
                if r and r.ok then
                    self._audioout_external = true
                    self._audioout_client = ao
                    player_cmd = string.format('cat > "%s"', ao:fifoPath())
                    self._used_bluealsa_sink = true
                    logger.warn("MediaEngine: bluealsa via audioout daemon")
                else
                    logger.warn("MediaEngine: audioout external refused;",
                        "falling back to aplay")
                end
            end
            if bt_cmd and not self._audioout_external then
                -- Capture the sink's stderr: a PCM open failure is how a
                -- missing A2DP transport shows up, and the completion
                -- watcher reads it to trigger the recovery (issue #93).
                self._media_err_file = self:_getTempDir() .. "/media-err-" .. gen
                os.remove(self._media_err_file)
                player_cmd = bt_cmd .. " 2>>" .. self._media_err_file
                self._used_bluealsa_sink = true
            end
        end
    end

    local atempo = self:_atempoFilterString(self._playback_speed)
    -- Splice the digital volume gain into the audio filter chain.
    local vol = self:_decodeGain()
    if math.abs(vol - 1.0) >= 0.001 then
        local vf = string.format("volume=%.3f", vol)
        if atempo == "" then
            atempo = ' -filter:a "' .. vf .. '"'
        else
            atempo = atempo:gsub('"$', "," .. vf .. '"')
        end
    end

    -- If a session recording is active, also write decoded audio to a WAV file.
    local wav_out, wav_path = "", nil
    if self.plugin and self.plugin.session_recorder
            and self.plugin.session_recorder:isRecording() then
        local audio_dir = self.plugin.session_recorder._session_dir .. "/audio"
        os.execute('mkdir -p "' .. audio_dir:gsub('"', '\\"') .. '" 2>/dev/null')
        wav_path = audio_dir .. "/playback.wav"
        wav_out = string.format(' -f wav "%s"', wav_path:gsub('"', '\\"'))
    end

    local cmd
    if offset > 0 then
        cmd = string.format(
            'nice -n 10 "%s" -ss %d -i "%s"%s -ar 44100 -ac 2 -f s16le -%s 2>/dev/null | %s',
            ffmpeg, math.floor(offset), path, atempo, wav_out, player_cmd
        )
    else
        cmd = string.format(
            'nice -n 10 "%s" -i "%s"%s -ar 44100 -ac 2 -f s16le -%s 2>/dev/null | %s',
            ffmpeg, path, atempo, wav_out, player_cmd
        )
    end

    if pulse then
        local offset_arg = offset > 0 and string.format(" -ss %.3f", offset) or ""
        cmd = string.format(
            '("%s" -loglevel error%s -i "%s"%s -ar 44100 -ac 2 -f s16le -%s || echo decoder > %s) | (%s || echo headphones > %s)',
            ffmpeg, offset_arg, path, atempo, wav_out, self._pulse_error_file, player_cmd, self._pulse_error_file)
        -- Change speed without a pause (live_speed_player): its own command,
        -- or the one above when its control FIFO cannot be made.
        self:_closeSpeedControl()
        local live = self:_liveSpeedEnabled() and self:_openSpeedControl(gen)
        if live then
            self._speed_ctl = live
            self:_startLiveClock(self._pulse_clock)
            cmd = self:_livePulseCommand{
                ffmpeg = ffmpeg, offset = offset, path = self.current_path, wav_path = wav_path,
                sink = self._pulse_sink, error_file = self._pulse_error_file,
                clock = self._pulse_clock.path, ctl = live,
            }
        end
        logger.warn("MediaEngine: player=", live and "live" or "restart",
            "lead=", live and self:_liveLeadSeconds() or "-")
    end
    logger.warn("MediaEngine: ffmpeg-pipe launch gen=", gen,
        "offset=", offset,
        "sink=", pulse and "PulseAudio" or player_cmd:match("bluealsa") and "bluealsa"
            or (has_mtk_sink and "mtkbtmwrpcaudiosink" or "aplay"),
        "wav_out=", wav_out ~= "" and "yes" or "no",
        "cmd=", cmd:sub(1, 220))

    if pulse then return self:_spawnPulseWorker(cmd, gen) end

    -- Kill any stale ffmpeg/gst-launch processes before starting.
    -- Previous crashes can leave zombie processes that hold the MTK
    -- Bluetooth socket, causing "Address already in use" errors.
    os.execute("killall -9 ffmpeg ffmpeg-legacy gst-launch-1.0 2>/dev/null")

    -- Legacy speaker Kindles route codec output through audiomgrd's mixer on
    -- fw 5.x; claim Music focus once per session so the mixer stays open.
    -- Harmless no-op where the service does not exist.
    if Utils.isLegacyKindleModel() and not self._legacy_focus_set then
        self._legacy_focus_set = true
        os.execute("lipc-set-prop com.lab126.audiomgrd setFocus 'Music' 2>/dev/null")
    end

    -- exec=false: `exec a | b` would replace the shell with the last pipeline
    -- stage (gst-launch), losing the PID we capture.
    return self:_spawnTracked(cmd, gen, { name = "ffmpeg", exec = false, setsid = true })
end

function MediaEngine:_playGstPlay(gen)
    -- gst-play-1.0 has limited seeking; we use it for playback and
    -- implement seek via process restart at new position.
    -- On Kobo with MTK Bluetooth, force the correct audio sink.
    local sink_arg = ""
    if Device:isKobo() and os.execute("gst-inspect-1.0 mtkbtmwrpcaudiosink >/dev/null 2>&1") == 0 then
        sink_arg = " --audiosink=mtkbtmwrpcaudiosink"
    end
    -- Best-effort time offset for seeking: append #t=<seconds> URI fragment
    local path = self.current_path:gsub('"', '\\"')
    if self._seek_offset and self._seek_offset > 0 then
        path = string.format("file://%s#t=%d", path, math.floor(self._seek_offset))
    end
    local cmd = string.format(
        '%s --quiet%s "%s"',
        self.backend_cmd,
        sink_arg,
        path
    )

    logger.warn("MediaEngine: gst-play launch gen=", gen,
        "seek_offset=", self._seek_offset or 0,
        "sink=", sink_arg ~= "" and "mtkbtmwrpcaudiosink" or "auto")

    return self:_spawnTracked(cmd, gen, { name = "gst-play" })
end

function MediaEngine:_playGstPipeline(gen)
    -- Build a decodebin pipeline for generic audio playback.
    -- Use uridecodebin when a time offset is set so GStreamer can
    -- attempt to start from that position via URI fragment (#t=).
    local sink = "autoaudiosink"
    if Device:isKobo() and os.execute("gst-inspect-1.0 mtkbtmwrpcaudiosink >/dev/null 2>&1") == 0 then
        sink = "mtkbtmwrpcaudiosink"
    end

    local cmd
    local path = self.current_path:gsub('"', '\\"')
    if self._seek_offset and self._seek_offset > 0 then
        -- uridecodebin supports #t= URI fragments for some formats
        local uri = string.format("file://%s#t=%d", path, math.floor(self._seek_offset))
        cmd = string.format(
            '%s uridecodebin uri="%s" ! audioconvert ! audioresample ! ' ..
            '"audio/x-raw,format=S16LE,rate=48000,channels=2" ! %s',
            self.backend_cmd,
            uri,
            sink
        )
    else
        cmd = string.format(
            '%s filesrc location="%s" ! decodebin ! audioconvert ! audioresample ! ' ..
            '"audio/x-raw,format=S16LE,rate=48000,channels=2" ! %s',
            self.backend_cmd,
            path,
            sink
        )
    end

    logger.warn("MediaEngine: gst-pipeline launch gen=", gen,
        "seek_offset=", self._seek_offset or 0)

    return self:_spawnTracked(cmd, gen, { name = "gst-pipe" })
end

function MediaEngine:_playAplay(gen)
    local cmd = string.format(
        '%s "%s"',
        self.backend_cmd,
        self.current_path:gsub('"', '\\"')
    )

    logger.warn("MediaEngine: aplay/wav-play launch gen=", gen)

    -- Set aplay start time for elapsed-time tracking
    self._aplay_start_time = UIManager:getTime()

    return self:_spawnTracked(cmd, gen, { name = "aplay" })
end

-- ---------------------------------------------------------------------------
-- Kindle-specific playback methods
-- ---------------------------------------------------------------------------

--[[--
Kill any previous audiobook pipeline spawned for the Kindle system-gst
backends (gst-launch-0.10, or gst-launch-1.0 on firmware that dropped it).
The ffmpeg path is identifiable by its -progress file path
containing "abk-progress", and every audiobook pipeline ends in
"mixersink stream-type=Music".  Calling this before starting a new stream
prevents two streams from mixing in mixersink, which the user hears as an
echo/loop.
--]]
function MediaEngine:_killOrphanKindleGstPipelines(name, wait_us, opts)
    name = name or "kindle-gst"
    opts = opts or {}
    local content_only = opts.content_only
    logger.warn("MediaEngine: killing orphan Kindle audiobook pipelines (", name,
        content_only and ", content_only" or "", ")")
    -- ffmpeg side of the ffmpeg|gst-launch pipeline.  Use multiple patterns
    -- because busybox pkill on some firmwares matches the full command line
    -- differently than procps pkill.
    os.execute("pkill -9 -f 'abk-progress' 2>/dev/null")
    os.execute("pkill -9 -f 'ffmpeg.*abk-progress' 2>/dev/null")
    -- The decoder is ffmpeg-legacy on 2007-2011 speaker Kindles, and
    -- killall "ffmpeg" does not match that process name.  Without the
    -- second name every pause/stop on those devices left the decoder
    -- running and the speaker kept playing (issue #85).
    os.execute("killall -9 ffmpeg ffmpeg-legacy 2>/dev/null")
    os.execute("pkill -9 -f 'ffmpeg-legacy' 2>/dev/null")
    -- Content gst side (fdsrc → mixersink).  Keep /dev/zero keepalive alive
    -- when content_only so pause→resume does not drop the A2DP datapath.
    os.execute("pkill -9 -f 'gst-launch-0.10 fdsrc' 2>/dev/null")
    -- 1.0 content pipelines carry do-timestamp on fdsrc; the /dev/zero
    -- keepalive uses filesrc and the MTK BT wrapper plain "fdsrc fd=0", so
    -- this pattern spares both of those.
    os.execute("pkill -9 -f 'gst-launch-1.0 fdsrc do-timestamp' 2>/dev/null")
    os.execute("pkill -9 -f 'kindle-gst-pid-' 2>/dev/null")
    if not content_only then
        -- Full cleanup: every Music mixersink, including TTS/audiobook keepalive.
        os.execute("pkill -9 -f 'mixersink stream-type=Music' 2>/dev/null")
        os.execute("killall -9 gst-launch-0.10 gst-launch-1.0 2>/dev/null")
        self._keepalive_pid = nil
    end

    -- Give the mixer a moment to release the old stream before the new one
    -- attaches; without this the new stream can still overlap the tail of the
    -- dying one.
    wait_us = wait_us or 300000
    if wait_us and wait_us > 0 then
        os.execute("usleep " .. tostring(wait_us))
    end

    if not content_only then
        -- Verify: on some firmwares pkill/killall silently fail.  Poll until
        -- no audiobook gst-launch process (either generation) remains, up to
        -- a short timeout.
        local deadline = UIManager:getTime() + 1.5
        while UIManager:getTime() < deadline do
            local count = 0
            for _, binary in ipairs({ "gst-launch-0.10", "gst-launch-1.0" }) do
                local h = io.popen("pgrep -c '" .. binary .. "' 2>/dev/null")
                if h then
                    local n = tonumber(h:read("*a"))
                    h:close()
                    if n then count = count + n end
                end
            end
            if count == 0 then break end
            logger.warn("MediaEngine:", count, "gst-launch still alive; re-killing")
            os.execute("killall -9 gst-launch-0.10 gst-launch-1.0 2>/dev/null")
            os.execute("pkill -9 -f 'mixersink stream-type=Music' 2>/dev/null")
            os.execute("usleep 100000")
        end
    end
    logger.warn("MediaEngine: orphan Kindle audiobook pipeline cleanup done (", name, ")")
end

--[[--
Play a WAV through the system gst-launch pipeline (0.10, or 1.0 on
firmware that dropped 0.10) with the pipeline verified
working on PW5/PW6 firmware:

    filesrc ! caps ! mixersink stream-type=Music sync=true

mixersink needs stream-type=Music (the only playback stream type audiomgrd
accepts) and sync=true: with the element's default sync=false the commit
vfunc is handed mismatched in/out sample counts, rejects every buffer
("MixerSink:Commit:in != out" in syslog) and the pipeline hangs silently.
audiomgrd must also be focused on 'Music' before the stream attaches.

Seeking is done by skipping bytes when stripping the WAV header.

@treturn boolean|nil true on launch, nil if the file is not a plain PCM WAV
    (caller should fall back to the bundled gst-play binary)
--]]
function MediaEngine:_playSystemGstLaunch(gen)
    local fh = io.open(self.current_path, "rb")
    if not fh then return nil end
    local header = fh:read(44)
    fh:close()
    if not header or #header < 44
        or header:sub(1, 4) ~= "RIFF" or header:sub(9, 12) ~= "WAVE" then
        -- Not a plain PCM WAV (mp3/m4b/etc.): stream bundled-ffmpeg output
        -- straight into the same mixersink pipeline.
        return self:_playSystemGstLaunchFfmpeg(gen)
    end
    local function le_u16(off)
        return string.byte(header, off) + string.byte(header, off + 1) * 256
    end
    local function le_u32(off)
        return le_u16(off) + le_u16(off + 2) * 65536
    end
    local fmt = le_u16(21)
    local channels = le_u16(23)
    local rate = le_u32(25)
    local bits = le_u16(35)
    if fmt ~= 1 or channels < 1 or channels > 2 or rate == 0
        or (bits ~= 8 and bits ~= 16) then
        return nil
    end

    -- Strip header (+ seek offset) into a raw PCM temp file.
    -- tail -c +N is 1-indexed; frame-align the seek so we never start
    -- mid-sample.
    local frame_bytes = channels * (bits / 8)
    local seek_frames = math.floor((self._seek_offset or 0) * rate)
    local skip = 44 + seek_frames * frame_bytes
    if self._system_raw_file then
        os.remove(self._system_raw_file)
    end
    local raw_file = self:_getTempDir() .. "/kindle-gst-raw-" .. gen .. ".pcm"
    -- Lead-in: audiomgrd suspends the A2DP datapath while idle and resume
    -- takes a few hundred ms after the stream attaches, swallowing the
    -- start of the clip; half a second of silence up front absorbs that.
    -- Tail: at EOS the pipeline tears down while the ring buffer and BT
    -- chain still hold ~1 s of audio, cutting off the end.
    local rc = os.execute(string.format(
        "( dd if=/dev/zero bs=%d count=1 2>/dev/null;"
        .. " tail -c +%d '%s';"
        .. " dd if=/dev/zero bs=%d count=1 2>/dev/null ) > '%s' 2>/dev/null",
        -- whole frames only: a non-frame-aligned pad byte count shifts all
        -- following 16-bit samples and turns the payload into white noise
        math.floor(rate / 2) * frame_bytes,
        skip + 1,
        self.current_path:gsub("'", "'\\''"),
        rate * frame_bytes,
        raw_file:gsub("'", "'\\''")))
    if rc ~= 0 and rc ~= true then
        os.remove(raw_file)
        return nil
    end
    self._system_raw_file = raw_file
    -- Plain filesrc playback has no filter stage: speed changes cannot apply.
    self._speed_via_atempo = false
    -- What the user hears lags wall-clock position by the lead-in pad plus
    -- the mixer ring (~0.9 s) and BT chain (~0.3 s); the sync loop
    -- subtracts this so highlights match the audible audio.
    self.position_latency_s = 1.7

    -- Sweep shm stream files orphaned by pipelines killed mid-play
    -- (pause/seek), then take audio focus before the stream attaches.
    os.execute("for f in /dev/shm/mstream*; do p=${f#/dev/shm/mstream}; p=${p%%_*};"
        .. " [ -d /proc/$p ] || rm -f \"$f\"; done 2>/dev/null")
    local apple = self:_isAppleAirPodsHeadset()
    if apple and not self:_kindleA2dpRouteUp() then
        MediaEngine._clearMusicFocusFlag()
        MediaEngine._takeMusicFocusOnce(true)
    else
        MediaEngine._takeMusicFocusOnce()
    end
    if apple then
        self.position_latency_s = 2.2
    end

    -- Nuke any previous audiobook gst-launch pipeline before attaching
    -- a new stream to mixersink.  If the old pipeline is still draining its
    -- ring buffer while the new one starts, the user hears both streams as an
    -- echo/loop ("this is this is an an example example").
    self:_killOrphanKindleGstPipelines("kindle-gst-wav", 150000,
        self._keepalive_pid and { content_only = true } or nil)

    local caps, gst_cmd
    if self:commandExists("gst-launch-0.10") then
        gst_cmd = "gst-launch-0.10"
        caps = string.format(
            "audio/x-raw-int,endianness=1234,signed=true,width=%d,depth=%d,rate=%d,channels=%d",
            bits, bits, rate, channels)
    else
        -- Newer firmware ships GStreamer 1.0 only: raw caps moved from
        -- x-raw-int to x-raw with a named format.  8-bit WAV PCM is
        -- unsigned, so it maps to U8 (the old signed=true caps were
        -- wrong for it anyway).
        gst_cmd = "gst-launch-1.0"
        caps = string.format(
            "audio/x-raw,format=%s,rate=%d,channels=%d,layout=interleaved",
            bits == 16 and "S16LE" or "U8", rate, channels)
    end
    local cmd = string.format(
        "%s filesrc location='%s' ! capsfilter caps='%s'"
        .. " ! mixersink stream-type=Music sync=true",
        gst_cmd, raw_file:gsub("'", "'\\''"), caps)
    logger.warn("MediaEngine: system gst-launch gen=", gen,
        "rate=", rate, "ch=", channels, "seek_offset=", self._seek_offset or 0,
        "apple_airpods=", apple and "yes" or "no")

    local ok = self:_spawnTracked(cmd, gen, { name = "kindle-gst", quiet = true })
    if ok then
        self:_startA2dpWatchdog(gen)
    end
    return ok
end

--[[--
Play a non-WAV file (mp3/m4b/aac/...) on Kindle by streaming bundled-ffmpeg
output into the system GStreamer:

    ffmpeg -ss <seek> -i file -f s16le -ar 22050 -ac 1 -af apad=pad_dur=1 -
      | gst-launch fdsrc ! caps ! mixersink stream-type=Music sync=true

Runs under gst-launch-0.10 where it exists; on firmware that ships
GStreamer 1.0 only, the same shape runs under gst-launch-1.0 with x-raw
caps and "fdsrc do-timestamp=true" (1.0's fdsrc does not timestamp its
buffers by default, and a sync=true sink cannot pace untimed buffers).

Verified on PW5 against Storyteller EPUB audio.  No temp files, instant
start, seeking via ffmpeg -ss.  22050/mono is deliberate: audiomgrd's
output record is mono and resamples to 48 kHz anyway, and the lower input
rate keeps the decode cheap on this CPU.  apad appends the 1 s tail that
would otherwise be swallowed by the ring/BT chain at EOS.

@treturn boolean|nil true on launch, nil when ffmpeg or gst-launch are
    unavailable (caller falls back to the bundled gst-play binary)
--]]
function MediaEngine:_playSystemGstLaunchFfmpeg(gen)
    local ffmpeg = self:_findFfmpeg()
    if not ffmpeg then
        return nil
    end
    local gst_cmd, raw_caps, fdsrc_args
    if self:commandExists("gst-launch-0.10") then
        gst_cmd = "gst-launch-0.10"
        raw_caps = "audio/x-raw-int,rate=22050,channels=1,width=16,depth=16,signed=true,endianness=1234"
        fdsrc_args = "fdsrc"
    elseif self:commandExists("gst-launch-1.0") then
        -- Newer firmware ships GStreamer 1.0 only: use the 1.0 binary with
        -- x-raw caps and explicit buffer timestamps for the sync=true sink.
        gst_cmd = "gst-launch-1.0"
        raw_caps = "audio/x-raw,format=S16LE,rate=22050,channels=1,layout=interleaved"
        fdsrc_args = "fdsrc do-timestamp=true"
    else
        return nil
    end

    -- Guarantee a single audiobook pipeline: kill any still-running ffmpeg
    -- stream before starting a new one.  PID capture is asynchronous, so a
    -- rapid restart (seek / volume change) that lands inside that window never
    -- tracks the freshly spawned pipeline; stop() then can't kill it and it
    -- keeps playing -> overlapping audio.
    self:_killOrphanKindleGstPipelines("kindle-gst-ffmpeg", 150000,
        self._keepalive_pid and { content_only = true } or nil)

    -- Take focus after the old pipeline has had a moment to tear down.
    -- AirPods: if the A2DP route is down, force a fresh Music focus so
    -- audiomgrd re-binds the headset (once-per-session is not enough).
    local apple = self:_isAppleAirPodsHeadset()
    if apple and not self:_kindleA2dpRouteUp() then
        MediaEngine._clearMusicFocusFlag()
        MediaEngine._takeMusicFocusOnce(true)
    else
        MediaEngine._takeMusicFocusOnce()
    end

    local seek = self._seek_offset or 0

    -- Position is read from ffmpeg's own -progress feed (out_time) instead of
    -- wall-clock.  Because the downstream mixersink (sync=true) throttles
    -- consumption to realtime, ffmpeg is back-pressured to realtime and its
    -- out_time reflects exactly how far the decoded stream has been pushed --
    -- immune to the variable spawn/decode startup delay and to CPU stalls
    -- (if ffmpeg stalls, out_time freezes and the highlight waits instead of
    -- creeping ahead).  See getPosition() / _readLastOutTime().
    local progress_file = self:_getTempDir() .. "/abk-progress-" .. gen
    os.remove(progress_file)
    self._progress_file = progress_file
    self._use_progress_position = true
    -- The ffmpeg decode carries atempo: speed changes restart this pipeline.
    self._speed_via_atempo = true

    -- adelay lead-in absorbs A2DP datapath resume (otherwise swallows start);
    -- apad covers ring/BT buffers at EOS.  AirPods Pro need a longer lead-in
    -- before the AAC/SBC sink is ready to accept PCM.
    local adelay_ms = apple and 900 or 500
    local apad_s = apple and 1.5 or 1.0
    -- adelay prepends silence inside the decoded stream; getPosition() subtracts it.
    self._progress_adelay_s = adelay_ms / 1000

    -- :all=1 is required because the input may be stereo: without it adelay
    -- would delay only channel 0 and -ac 1 would mix delayed left with
    -- undelayed right, producing a persistent echo.
    local pipeline = string.format(
        "%s -loglevel error -progress '%s' -nostats -ss %.3f -i '%s'"
        .. " -f s16le -ar 22050 -ac 1"
        .. " -af adelay=%d:all=1%s,apad=pad_dur=%.1f - 2>/dev/null"
        .. " | %s %s"
        .. " ! '%s'"
        .. " ! mixersink stream-type=Music sync=true",
        ffmpeg:gsub("'", "'\\''"), progress_file:gsub("'", "'\\''"), seek,
        self.current_path:gsub("'", "'\\''"), adelay_ms, self:_volumeFilterPart(), apad_s,
        gst_cmd, fdsrc_args, raw_caps)
    -- out_time is the PRODUCER side: it leads what the listener hears by the
    -- whole downstream buffer -- OS pipe (~1.5 s when full) + gst/mixersink
    -- ring (~0.9 s) + BT chain (~0.3 s) ~= 2.7 s.  AirPods buffer a bit more.
    self.position_latency_s = apple and 3.2 or 2.7
    logger.warn("MediaEngine: system gst-launch (ffmpeg stream) gen=", gen,
        "seek_offset=", seek, "progress=", progress_file,
        "apple_airpods=", apple and "yes" or "no",
        "adelay_ms=", adelay_ms)

    -- setsid: the wrapper shell becomes a process-group leader so stop()'s
    -- kill(-pid) takes down ffmpeg AND gst-launch; without it the pipeline
    -- would be orphaned and keep playing.  exec=false: it's a pipeline.
    local ok = self:_spawnTracked(pipeline, gen,
        { name = "kindle-gst", setsid = true, exec = false, quiet = true })
    if ok then
        self:_startA2dpWatchdog(gen)
        -- Drop transitional keepalive once content is attached (not pause keepalive).
        UIManager:scheduleIn(1.5, function()
            if self.play_generation ~= gen then return end
            if not self.is_playing or self.is_paused then return end
            local reason = self._keepalive_reason
            if reason == "play-bridge" or reason == "seek-bridge"
                or reason == "track-advance" or reason == "fix-audio"
                or reason == "route-recovery" then
                self:_stopKindleA2dpKeepalive(reason)
            end
        end)
    end
    return ok
end
function MediaEngine:_persistentFilterChain()
    local filter_arg = self:_atempoFilterString(self._playback_speed or 1.0)
    local filter_chain = filter_arg:match('-filter:a%s*"(.-)"') or ""
    local vol_part = self:_volumeFilterPart()
    if vol_part ~= "" then
        if filter_chain ~= "" then
            filter_chain = filter_chain .. vol_part
        else
            filter_chain = vol_part:sub(2) -- drop leading comma
        end
    end
    return filter_chain
end

--[[--
Client for the audioout daemon on the media path (Tier 2, gated by the
same `audioout_enabled` setting as the TTS path). The daemon owns the
pipeline; this engine keeps its per-track ffmpeg decoder and writes the
decoded PCM into the daemon's fifo (external stream mode).
--]]
function MediaEngine:_getAudioOut()
    if self._audioout_client then return self._audioout_client end
    local dir = self._plugin_dir or ""
    if dir ~= "" and not dir:match("/$") then dir = dir .. "/" end
    local bin = dir .. "audioout/audioout"
    local f = io.open(bin, "r")
    if f then
        f:close()
    else
        os.execute("test -f '" .. bin .. ".bin' && mv '" .. bin .. ".bin' '"
            .. bin .. "' && chmod +x '" .. bin .. "' 2>/dev/null")
        f = io.open(bin, "r")
        if not f then return nil end
        f:close()
    end
    local ok_util, util = pcall(require, "ffi/util")
    if ok_util and util and util.realpath then
        local abs = util.realpath(bin)
        if abs then bin = abs end
    end
    local ok_load, AudioOut = pcall(dofile, dir .. "audioout.lua")
    if not ok_load or not AudioOut then return nil end
    self._audioout_client = AudioOut:new{ daemon_path = bin }
    return self._audioout_client
end

function MediaEngine:_useAudioOut()
    local plugin = self.plugin
    if not (plugin and plugin.getSetting
            and plugin:getSetting("audioout_enabled", true)) then
        return false
    end
    if not self._use_persistent_pipeline then return false end
    -- No connected peer: the vendor sink stalls its init for tens of
    -- seconds; the legacy wrapper path serves the Play-anyway flow.
    local bt = plugin.bt_manager
    if bt and bt.anyAudioDeviceConnected
            and not bt:anyAudioDeviceConnected() then
        return false
    end
    return true
end

function MediaEngine:_killAudiooutFeeder()
    local pid = self._audioout_ffmpeg_pid
    self._audioout_ffmpeg_pid = nil
    if pid then
        os.execute(string.format("kill -9 %d 2>/dev/null", pid))
    end
end

-- Spawn the per-track ffmpeg decoder straight into the daemon's fifo,
-- same decode semantics as the shell wrapper (offset, filter chain,
-- optional session wav tee).
function MediaEngine:_spawnAudiooutFeeder(offset, filter_chain, wav_out)
    local ao = self._audioout_client
    if not ao then return nil end
    local ffmpeg = self.backend_cmd or "ffmpeg"
    local filter_arg = ""
    if filter_chain and filter_chain ~= "" then
        filter_arg = string.format('-filter:a "%s"', filter_chain)
    end
    local log = "/tmp/audiobook_audioout_feeder.log"
    local cmd = string.format(
        '%s -ss %s -i "%s" %s -f s16le -ar 44100 -ac 2 - %s > "%s" 2>> "%s" & echo $!',
        ffmpeg, tostring(offset or 0), self.current_path, filter_arg,
        wav_out or "", ao:fifoPath(), log)
    local pid_f = io.popen(cmd)
    local pid = pid_f and tonumber(pid_f:read("*l") or "")
    if pid_f then pid_f:close() end
    self._audioout_ffmpeg_pid = pid
    logger.warn("MediaEngine: audioout feeder pid=", pid, "offset=", offset)
    return pid
end

function MediaEngine:_playAudiooutExternal(gen)
    local ao = self:_getAudioOut()
    if not ao then
        logger.warn("MediaEngine: audioout unavailable")
        return false
    end
    if not ao:isRunning() and not ao:start() then
        logger.warn("MediaEngine: audioout daemon did not start")
        return false
    end
    -- In-process decode (Tier 5b): at 1.0x speed the daemon demuxes and
    -- decodes the file itself -- no ffmpeg feeder process at all. Speed
    -- changes fall back to the feeder, whose filter chain carries atempo.
    local use_dec = ao:hasDecoder() and (self._playback_speed or 1.0) == 1.0
    local function ext_start()
        return ao:externalStart(44100, 2, nil,
            (self._seek_offset or 0) * 1000,
            (self.current_duration or 0) * 1000,
            use_dec and self.current_path or nil)
    end
    local resp = ext_start()
    if not resp then
        -- A wedged daemon (e.g. left paused by a previous KOReader run) still
        -- answers ping but holds the single-instance mtk sink: falling back
        -- now makes every clip fail instantly and races through the book.
        logger.warn("MediaEngine: audioout not answering; respawning daemon")
        ao:killDaemon()
        os.execute("usleep 300000")
        if ao:start() then
            use_dec = ao:hasDecoder() and (self._playback_speed or 1.0) == 1.0
            resp = ext_start()
        end
    end
    if not resp or not resp.ok then
        logger.warn("MediaEngine: audioout external start refused:",
            resp and resp.error or "timeout")
        return false
    end
    self._audioout_ext_dec = use_dec or nil
    self._audioout_external = true
    self:_killAudiooutFeeder()

    -- Session recording tee, same as the wrapper path.
    local wav_out = ""
    if self.plugin and self.plugin.session_recorder
            and self.plugin.session_recorder:isRecording()
            and self.plugin.session_recorder._session_dir then
        local audio_dir = self.plugin.session_recorder._session_dir .. "/audio"
        os.execute('mkdir -p "' .. audio_dir:gsub('"', '\"') .. '" 2>/dev/null')
        wav_out = string.format('-f wav "%s/audio/playback.wav"',
            self.plugin.session_recorder._session_dir:gsub('"', '\"'))
    end

    self:_spawnAudiooutFeeder(self._seek_offset or 0,
        self:_persistentFilterChain(), wav_out)
    self._play_start_time = UIManager:getTime()
    self._pause_start_time = nil
    self._total_pause_ms = 0
    self.is_playing = true
    self.is_paused = false
    self:_startPositionPoller(gen)
    if self.current_duration and self.current_duration > 0 then
        self:_startPersistentCompletionWatcher(gen, self.current_duration)
    end
    self:_startAudiooutStallWatchdog(gen)
    return true
end

function MediaEngine:_playPersistentPipeline(gen)
    -- The daemon is the only implementation of this path; a failure here
    -- falls through to the standard backends at the caller.
    if self:_useAudioOut() then
        return self:_playAudiooutExternal(gen)
    end
    return false
end
function MediaEngine:_startPersistentCompletionWatcher(gen, duration)
    duration = duration or 0
    local pipe_delay_ms = self._pipe_buffer_delay_ms or 400
    local engine = self
    local status_failures = 0
    local function complete()
        logger.warn("MediaEngine: persistent pipeline playback complete")
        engine.is_playing = false
        engine.is_paused = false
        if engine._on_complete then
            local cb = engine._on_complete
            engine._on_complete = nil
            cb()
        end
    end
    local function check()
        if engine.play_generation ~= gen then return end
        if not engine.is_playing then return end
        if engine.is_paused then
            UIManager:scheduleIn(0.5, check)
            return
        end
        -- The daemon's audible clock decides completion (the latched
        -- external_done flag, or the position reaching the end). Intake and
        -- wall clocks both run ahead on the firehose mtk sink and completed
        -- tracks that were still playing; see
        -- dev/audioout/FINDING-2026-10-19-instant-completion.md.
        local ao = engine._audioout_client
        if ao then
            local ok_st, st = pcall(function() return ao:status(300) end)
            if ok_st and st then
                status_failures = 0
                if st.external_done == 1
                        or (duration > 0
                            and (st.pos_ms or 0) >= duration * 1000 - 250) then
                    complete()
                    return
                end
                UIManager:scheduleIn(0.5, check)
                return
            end
            status_failures = status_failures + 1
            if status_failures < 8 then
                UIManager:scheduleIn(0.5, check)
                return
            end
        end
        -- Wall-clock backstop: the daemon is unreachable (or absent). The
        -- old pure-wall behavior, kept for that failure case only.
        if engine._play_start_time then
            local wall_ms = time.to_ms(UIManager:getTime() - engine._play_start_time)
            local real_ms = wall_ms - (engine._total_pause_ms or 0)
            local needed_ms = duration * 1000 + pipe_delay_ms + 500
            if real_ms < needed_ms then
                local wait_s = (needed_ms - real_ms) / 1000
                if wait_s < 0.2 then wait_s = 0.2 end
                UIManager:scheduleIn(wait_s, check)
                return
            end
        end
        complete()
    end
    UIManager:scheduleIn(0.5, check)
end

function MediaEngine:_playKindleGstPlay(gen)
    -- Prefer the system gst-launch pipeline (verified working on PW5/PW6,
    -- see _playSystemGstLaunch; newer firmware ships 1.0 only).  The
    -- bundled gst-play binary sets neither stream-type nor sync on
    -- mixersink and hangs on these firmwares.  Fall back to it only for
    -- non-PCM-WAV input or when no system gst-launch binary exists.
    if self:commandExists("gst-launch-0.10")
            or self:commandExists("gst-launch-1.0") then
        local ok = self:_playSystemGstLaunch(gen)
        if ok then return ok end
    end

    if not (self._gst_play_cmd or self.backend_cmd) then
        -- Diagnose the most common Kindle failure: the file is not a plain
        -- PCM WAV and the bundled ffmpeg decoder is missing.  The system
        -- GStreamer on these devices has no mp3/aac/wavparse plugins, so
        -- without ffmpeg there is no way to decode Audiobookshelf tracks.
        local is_wav = false
        local fh = io.open(self.current_path, "rb")
        if fh then
            local header = fh:read(12)
            fh:close()
            is_wav = header and #header >= 12
                and header:sub(1, 4) == "RIFF"
                and header:sub(9, 12) == "WAVE"
        end
        local has_ffmpeg = self:_findFfmpeg() ~= nil
        logger.err("MediaEngine: no bundled gst-play and system pipeline failed",
            "is_wav=", is_wav, "has_ffmpeg=", has_ffmpeg)
        if self._on_fail then
            if not is_wav and not has_ffmpeg then
                self._on_fail(_("Cannot play this audio file. Kindle's GStreamer can only play raw PCM WAV files; MP3/M4B/AAC files need the bundled ffmpeg decoder. Please install the release .zip (not 'Source code') from GitHub so plugins/audiobook.koplugin/bin/ffmpeg is present."))
            else
                self._on_fail("no usable Kindle audio pipeline")
            end
        end
        return false
    end

    -- kindle/gst-play: a custom binary that feeds raw PCM to GStreamer's
    -- mixersink element, bypassing the missing wavparse on stripped firmware.
    -- The binary reads WAV files, strips the header, and pipes PCM to
    -- mixersink → audiomgrd → BT headphones.
    --
    -- Seeking: use the --seek=<seconds> argument.  Re-launch on seek.
    local gst_cmd = self._gst_play_cmd or self.backend_cmd

    -- Add seek offset if present
    local args = ""
    if self._seek_offset and self._seek_offset > 0 then
        args = string.format(" --seek=%d", math.floor(self._seek_offset))
    end

    local path = self.current_path:gsub('"', '\\"')
    local cmd = string.format(
        '%s%s "%s"',
        gst_cmd,
        args,
        path
    )
    logger.warn("MediaEngine: kindle-gst-play launch gen=", gen,
        "seek_offset=", self._seek_offset or 0)
    -- The bundled wrapper plays raw PCM only: no filter stage for speed.
    self._speed_via_atempo = false

    return self:_spawnTracked(cmd, gen, { name = "kindle-gst" })
end

function MediaEngine:_playKindleLipc(gen)
    -- Kindle LIPC: use Amazon's playermgr service via lipc-set-prop
    -- to play audio files.  playermgr uses GStreamer internally and
    -- routes audio through audiomgrd → BT headphones.
    --
    -- Seeking: seek-by-restart using Open + Play with the requested
    -- time offset approximated by InPlayback polling.
    --
    -- Supported file formats: MP3, AAC, possibly WAV (depends on
    -- wavparse availability in the device's GStreamer installation).

    local file_path = self.current_path

    -- Stop any previous playback first
    os.execute("lipc-set-prop com.lab126.playermgr Stop '' 2>/dev/null")

    -- Request audio focus from audiomgrd
    os.execute("lipc-set-prop com.lab126.audiomgrd setFocus 'audiobook' 2>/dev/null")

    -- Enable GStreamer debug logging
    os.execute("lipc-set-prop com.lab126.playermgr gstLogLevel 2 2>/dev/null")

    -- Helper to run LIPC commands and capture output
    local function lipc_cmd(cmd)
        local h = io.popen(cmd .. " 2>&1")
        local out = ""
        if h then out = h:read("*a") or ""; h:close() end
        return out
    end

    -- Try multiple strategies to start playback:
    local file_uri = "file://" .. file_path
    local started = false
    local strategies = {
        {name = "Open(URI)+Play", cmd1 = string.format(
            "lipc-set-prop com.lab126.playermgr Open '%s'", file_uri),
            cmd2 = "lipc-set-prop com.lab126.playermgr Play ''"},
        {name = "Open(path)+Play", cmd1 = string.format(
            "lipc-set-prop com.lab126.playermgr Open '%s'", file_path),
            cmd2 = "lipc-set-prop com.lab126.playermgr Play ''"},
        {name = "Play(URI)", cmd1 = "", cmd2 = string.format(
            "lipc-set-prop com.lab126.playermgr Play '%s'", file_uri)},
        {name = "Play(path)", cmd1 = "", cmd2 = string.format(
            "lipc-set-prop com.lab126.playermgr Play '%s'", file_path)},
    }

    for _, s in ipairs(strategies) do
        if started then break end
        os.execute("lipc-set-prop com.lab126.playermgr Stop '' 2>/dev/null")
        if s.cmd1 ~= "" then
            local out1 = lipc_cmd(s.cmd1)
            logger.warn("MediaEngine: kindle-lipc", s.name, "Open:", out1)
        end
        local out2 = lipc_cmd(s.cmd2)
        logger.warn("MediaEngine: kindle-lipc", s.name, "Play:", out2)

        -- Check if playback started
        local in_play = lipc_cmd("lipc-get-prop com.lab126.playermgr InPlayback")
        started = in_play:match("^%s*(%d+)") == "1"
        logger.warn("MediaEngine: kindle-lipc InPlayback:", in_play, "for strategy:", s.name)
    end

    if not started then
        logger.err("MediaEngine: Kindle LIPC -- none of 4 strategies got InPlayback=1")
        -- Try fallback to gst-play once
        if self._gst_play_cmd and not self._lipc_fallback_tried then
            self._lipc_fallback_tried = true
            logger.warn("MediaEngine: kindle-lipc failed, falling back to kindle-gst-play")
            self.backend = self.BACKENDS.KINDLE_GST_PLAY
            self.backend_cmd = self._gst_play_cmd
            return self:_playKindleGstPlay(gen)
        end
        self.is_playing = false
        if self._on_fail then
            local cb = self._on_fail
            self._on_fail = nil
            cb("kindle-lipc playback failed")
        end
        return false
    end

    self._lipc_fallback_tried = false
    self._audio_launched_at = UIManager:getTime()
    logger.warn("MediaEngine: kindle-lipc playback started")

    self:_startPositionPoller(gen)

    -- For Kindle LIPC, completion is detected by polling the InPlayback
    -- property instead of PID-based process watcher (playermgr is a
    -- system daemon, not a child process we spawned).
    local engine = self
    local poll_count = 0
    local dur_ms = (self.current_duration or 3600) * 1000
    local max_polls = math.max(300, math.floor(dur_ms * 3 / 100))
    local startup_polls = 5
    local ever_playing = false
    local function pollLipcDone()
        if engine.play_generation ~= gen then return end
        if not engine.is_playing then return end
        if engine.is_paused then
            UIManager:scheduleIn(0.3, pollLipcDone)
            return
        end
        poll_count = poll_count + 1
        if poll_count > startup_polls then
            local h = io.popen("lipc-get-prop com.lab126.playermgr InPlayback 2>/dev/null")
            if h then
                local val = h:read("*a") or ""
                h:close()
                val = val:match("(%d+)")
                if val and tonumber(val) == 1 then
                    ever_playing = true
                elseif val and tonumber(val) == 0 then
                    local elapsed_ms = 0
                    if engine._audio_launched_at then
                        elapsed_ms = time.to_ms(UIManager:getTime() - engine._audio_launched_at)
                            - (engine._total_pause_ms or 0)
                    end
                    if ever_playing then
                        -- Was playing, now stopped → playback completed normally
                        logger.warn("MediaEngine: Kindle LIPC playback complete, elapsed=",
                            elapsed_ms, "ms")
                        engine.is_playing = false
                        if engine._on_complete then
                            local cb = engine._on_complete
                            engine._on_complete = nil
                            cb()
                        end
                        return
                    elseif elapsed_ms > 5000 then
                        -- Never started playing after 5 seconds → failure
                        logger.err("MediaEngine: Kindle LIPC playback never started, elapsed=",
                            elapsed_ms, "ms")
                        engine.is_playing = false
                        if engine._on_fail then
                            local cb = engine._on_fail
                            engine._on_fail = nil
                            cb("playback never started")
                        end
                        return
                    end
                end
            end
        end
        if poll_count > max_polls then
            logger.warn("MediaEngine: Kindle LIPC max polls reached, forcing stop")
            engine.is_playing = false
            if engine._on_complete then
                local cb = engine._on_complete
                engine._on_complete = nil
                cb()
            end
            return
        end
        UIManager:scheduleIn(0.1, pollLipcDone)
    end
    UIManager:scheduleIn(0.1, pollLipcDone)
    return true
end

-- ---------------------------------------------------------------------------
-- Position polling
-- ---------------------------------------------------------------------------

function MediaEngine:_startPositionPoller(gen)
    if self._position_timer then
        UIManager:unschedule(self._position_timer)
        self._position_timer = nil
    end

    local function poll()
        if self.play_generation ~= gen or not self.is_playing then
            return
        end
        -- Poll at 1Hz for position updates (e-ink friendly rate)
        self._position_timer = UIManager:scheduleIn(1.0, poll)
    end

    self._position_timer = UIManager:scheduleIn(1.0, poll)
end

--- Kindle A2DP watchdog: if audiomgrd drops the output route mid-play
--- (common with AirPods Pro renegotiating AAC), re-take Music focus and
--- soft-restart once at the current position.
function MediaEngine:_startA2dpWatchdog(gen)
    if not self:_isKindle() then return end
    if self._a2dp_watchdog_gen == gen then return end
    self._a2dp_watchdog_gen = gen
    local misses = 0
    local function tick()
        if self.play_generation ~= gen then return end
        if not self.is_playing or self.is_paused then return end
        if self:_kindleA2dpRouteUp() then
            misses = 0
            -- Healthy play lasting a few ticks clears one-shot recovery flags.
            self._a2dp_auto_retry_done = nil
            self._a2dp_route_restart_done = nil
        else
            misses = misses + 1
            logger.warn("MediaEngine: A2DP route down (miss=", misses, ")")
            if misses >= 2 then
                MediaEngine._clearMusicFocusFlag()
                MediaEngine._takeMusicFocusOnce(true)
                if not self._a2dp_route_restart_done then
                    self._a2dp_route_restart_done = true
                    local pos = 0
                    pcall(function() pos = self:getPosition() or 0 end)
                    local complete_cb = self._on_complete
                    local fail_cb = self._on_fail
                    self._seek_offset = math.max(0, pos)
                    logger.warn("MediaEngine: A2DP route recovery — BT cycle + restart at",
                        self._seek_offset)
                    -- Park keepalive while cycling so we do not go fully idle.
                    self:_startKindleA2dpKeepalive("route-recovery")
                    self:_cycleKindleA2dpRoute(function(ok)
                        if self.play_generation ~= gen then return end
                        logger.warn("MediaEngine: route recovery cycle ok=", ok and "yes" or "no")
                        self:play(complete_cb, fail_cb)
                        UIManager:scheduleIn(1.2, function()
                            self:_stopKindleA2dpKeepalive()
                        end)
                    end)
                    return
                end
                misses = 0
            end
        end
        UIManager:scheduleIn(1.5, tick)
    end
    UIManager:scheduleIn(2.0, tick)
end

function MediaEngine:_startCompletionWatcher(gen)
    -- Watch for process exit via PID polling
    local function check()
        if self.play_generation ~= gen then return end
        if not self.is_playing then return end

        -- Check if process is still alive
        if self.audio_pid then
            local alive
            if self._pulse_worker then
                alive = pulseWorkerRunning(self._pulse_worker)
            else
                local h = io.open("/proc/" .. self.audio_pid .. "/status", "r")
                if h then h:close(); alive = true end
            end
            if not alive then
                local worker_status = self._pulse_worker and tonumber(self._pulse_worker.status[0])
                if self._pulse_worker then self:_forgetPulseWorker() end
                self._pulse_worker = nil
                -- Live speed: nothing reads the control any more (F6).
                self:_closeSpeedControl()
                -- Process exited.  Distinguish EOS from a premature A2DP drop
                -- (AirPods Pro often kill the stream after a short blip).
                local pos = 0
                pcall(function() pos = self:getPosition() or 0 end)
                local dur = tonumber(self.current_duration) or 0
                -- Avoid false positives on short SMIL clips (1–3 s): only treat
                -- as premature when clearly far from natural EOS.
                local premature = false
                if dur > 4 then
                    premature = pos < (dur - 1.5)
                elseif dur > 0 then
                    premature = pos < (dur * 0.45)
                else
                    premature = pos < 1.0
                end

                self.is_playing = false
                self.is_paused = false
                self.audio_pid = nil

                -- BlueALSA with no A2DP transport: the sink exits at once
                -- and the pipeline dies with "Couldn't get BlueALSA PCM:
                -- PCM not found".  The device is connected, but its audio
                -- profile was never negotiated, usually because it
                -- attached before the daemon registered its endpoints or
                -- the daemon never reached the controller at all
                -- (issue #93).  Cycle the connection once and restart at
                -- the same position, with a cooldown so a gone headset
                -- cannot cause a reconnect per clip.
                if self._used_bluealsa_sink
                        and (UIManager:getTime() - (self._pcm_recovery_at or 0)) > 30
                        and self.plugin and self.plugin.bt_manager then
                    local sink_err = ""
                    local ef = self._media_err_file and io.open(self._media_err_file, "r")
                    if ef then
                        sink_err = ef:read("*a") or ""
                        ef:close()
                    end
                    if sink_err:find("PCM not found", 1, true)
                            or sink_err:find("audio open error", 1, true)
                            or (premature and pos < 1.0) then
                        local fail_cb = self._on_fail
                        local complete_cb = self._on_complete
                        self._on_fail = nil
                        self._on_complete = nil
                        self._pcm_recovery_at = UIManager:getTime()
                        logger.warn("MediaEngine: BlueALSA sink failed (",
                            sink_err:gsub("\n", " "):sub(1, 160),
                            "), cycling the BT connection and retrying")
                        self.plugin.bt_manager:recoverMissingPcm()
                        self._seek_offset = math.max(0, pos)
                        UIManager:scheduleIn(0.5, function()
                            if self.play_generation ~= gen then return end
                            self:play(complete_cb, fail_cb)
                        end)
                        return
                    end
                end

                local failure = self._pulse_error_file and io.open(self._pulse_error_file, "r")
                if failure or (worker_status and worker_status ~= 0) then
                    local reason = "audio worker exited unexpectedly"
                    if failure then
                        reason = failure:read("*l") or "output"
                        failure:close()
                        os.remove(self._pulse_error_file)
                    elseif worker_status == 126 * 256 or worker_status == 127 * 256 then
                        reason = "could not start audio worker"
                    end
                    local message = "Kobo audio playback failed: " .. reason
                    logger.warn("MediaEngine:", message)
                    if self._on_fail then self._on_fail(message) end
                    return
                end
                if premature and self:_isKindle() then
                    logger.warn("MediaEngine: premature pipeline exit at", pos,
                        "dur=", dur, "— treating as fail (A2DP recovery)")
                    MediaEngine._clearMusicFocusFlag()
                    MediaEngine._takeMusicFocusOnce(true)
                    local fail_cb = self._on_fail
                    local complete_cb = self._on_complete
                    self._on_fail = nil
                    self._on_complete = nil
                    -- ffmpeg-pipe rescue: if the primary decoder binary died
                    -- (e.g. the wrong build for this CPU/kernel), retry once
                    -- with the alternate binary from the candidate list
                    -- before reporting failure.  Session-only flag.
                    if self.backend == self.BACKENDS.FFMPEG_PIPE
                        and self._ffmpeg_alt_cmd
                        and not self._ffmpeg_alt_tried
                        -- On 2007-2011 speaker Kindles the alternate is the
                        -- regular glibc decoder, which cannot run on that
                        -- CPU/kernel at all: retrying with it turns one
                        -- premature exit into a guaranteed failure.
                        and not self:_isSpeakerKindle() then
                        self._ffmpeg_alt_tried = true
                        local failed_cmd = self.backend_cmd
                        self.backend_cmd = self._ffmpeg_alt_cmd
                        self._seek_offset = math.max(0, pos)
                        logger.warn("MediaEngine: ffmpeg", failed_cmd,
                            "died prematurely; retrying with", self._ffmpeg_alt_cmd,
                            "at", self._seek_offset)
                        UIManager:scheduleIn(0.6, function()
                            if self.play_generation ~= gen then return end
                            self:play(complete_cb, fail_cb)
                        end)
                        return
                    end
                    -- One automatic restart for Apple headsets / Kindle GST.
                    if not self._a2dp_auto_retry_done
                        and (self:_isAppleAirPodsHeadset()
                            or self.backend == self.BACKENDS.KINDLE_GST_PLAY) then
                        self._a2dp_auto_retry_done = true
                        self._seek_offset = math.max(0, pos)
                        UIManager:scheduleIn(0.6, function()
                            if self.play_generation ~= gen then return end
                            logger.warn("MediaEngine: A2DP auto-retry at", self._seek_offset)
                            self:play(complete_cb, fail_cb)
                        end)
                        return
                    end
                    if fail_cb then
                        fail_cb("premature pipeline exit")
                    elseif complete_cb then
                        -- No fail handler: avoid advancing SMIL as if EOS.
                        logger.warn("MediaEngine: premature exit, no on_fail; not completing")
                    end
                    return
                end

                self._a2dp_auto_retry_done = nil
                if self._on_complete then
                    local cb = self._on_complete
                    self._on_complete = nil
                    cb()
                end
                return
            end
        end

        -- For backends without IPC, estimate completion from elapsed time.
        -- Skip this on the ffmpeg -progress path: out_time is the producer
        -- side and reaches the end while ~the downstream buffer is still
        -- draining, so a position>=duration test would clip each chapter's
        -- tail.  There, completion is driven purely by PID exit above (the
        -- wrapper shell lives until gst-launch finishes actual playout).
        if (self.backend == self.BACKENDS.APLAY or self.backend == self.BACKENDS.WAV_PLAY
            or self.backend == self.BACKENDS.GST_PLAY or self.backend == self.BACKENDS.GST_PIPELINE
            or self.backend == self.BACKENDS.KINDLE_GST_PLAY or self.backend == self.BACKENDS.ANDROID)
            and not self._use_progress_position
            and self._play_start_time and self.current_duration then
            local pos = self:getPosition()
            if pos >= self.current_duration then
                self.is_playing = false
                self.is_paused = false
                if self._on_complete then
                    local cb = self._on_complete
                    self._on_complete = nil
                    cb()
                end
                return
            end
        end

        -- Live speed: the control log is otherwise trimmed only while a
        -- command is checked.
        local ctl = self._speed_ctl
        if ctl and ctl.trim then ctl:trim() end

        UIManager:scheduleIn(0.5, check)
    end

    UIManager:scheduleIn(1.0, check)
end

-- ---------------------------------------------------------------------------
-- Pause / Resume / Stop
-- ---------------------------------------------------------------------------

function MediaEngine:pause()
    -- Pause inside a seek-by-restart gap (skip, volume or speed change): no
    -- stream runs yet, but the scheduled restart would start audio under a
    -- paused UI. Cancel it and hold its target the way a paused seek does,
    -- so Play starts there (resume() restarts a killed stream).
    local pending = self._pending_restart
    if not self.is_playing and pending and pending.gen == self.play_generation then
        self._pending_restart = nil
        self:_nextGeneration() -- the scheduled restart sees a new generation
        self.is_playing, self.is_paused = true, true
        self._seek_offset, self._paused_position = pending.target, pending.target
        self._on_complete, self._on_fail = pending.on_complete, pending.on_fail
        self._play_start_time = UIManager:getTime()
        self._pause_start_time = self._play_start_time
        self._total_pause_ms = 0
        -- (Kindle A2DP: the seek's "seek-bridge" keepalive keeps running, as
        -- its pause keepalive would; its resume branch restarts at the mark.)
        if pending.released then self._pulse_seek_paused = true end
        logger.warn("MediaEngine: paused during a seek restart, holding", pending.target)
        return
    end
    if not self.is_playing or self.is_paused then return end
    -- Snapshot while the pipeline is still live.  Reading the position after
    -- is_paused is set hits the "hold the saved pause mark" path in
    -- getPosition() and re-saves the PREVIOUS pause's position, so a second
    -- pause/resume cycle jumped back to the old mark.
    local live_pos = 0
    pcall(function() live_pos = self:getPosition() or 0 end)
    if not live_pos or live_pos < 0 then live_pos = 0 end
    -- A held output-loss mark was just taken as the pause position.
    self._output_lost = nil

    if self._pulse_clock then
        self._paused_position = live_pos
    end
    self.is_paused = true
    self._pause_start_time = UIManager:getTime()

    if self._audioout_external and self._audioout_client then
        -- Remember where we paused: the daemon's status while paused reports
        -- the stream's start epoch, so resume restarted the section from
        -- where play was first pressed.
        self._paused_position = math.max(0, live_pos)
        self._seek_offset = self._paused_position
        -- Kill the ffmpeg feeder; the daemon feeds keepalive silence so
        -- the A2DP link stays up, exactly like the wrapper path.
        self:_killAudiooutFeeder()
        self._audioout_client:pause()
        if self._use_persistent_pipeline then
            -- MTK sink: a paused daemon cannot restart its stream (the resume
            -- rebuild never reaches PLAYING, so resume is silent). Release the
            -- daemon and the sink; resume() starts a fresh daemon here.
            self._audioout_client:killDaemon()
            self._audioout_external = false
            self._audioout_ext_dec = nil
            self._audioout_released_on_pause = true
            logger.warn("MediaEngine: paused audioout: daemon released at", self._paused_position)
            return
        end
        logger.warn("MediaEngine: paused audioout external stream")
        return
    end
    if self.backend == self.BACKENDS.ANDROID and self._android_player then
        -- Query/re-anchor via AndroidPlayer BEFORE trusting getPosition():
        -- is_paused is already true here, and a leftover _paused_position from
        -- the previous pause would otherwise be returned as a stale SMIL mark.
        self._paused_position = nil
        local ap_pos = nil
        pcall(function() ap_pos = self._android_player:pause() end)
        local pos = 0
        if ap_pos and ap_pos > 0 then
            pos = ap_pos / 1000
        else
            pcall(function()
                pos = (self._android_player:getPositionMs() or 0) / 1000
            end)
        end
        self._paused_position = math.max(0, pos)
        self._seek_offset = self._paused_position
        logger.warn("MediaEngine: Android pause at", self._paused_position)
        return
    end

    if self.backend == self.BACKENDS.MPV then
        if self:_mpvIpcUsable() then
            self:_mpvSendIpc({command = {"set_property", "pause", true}})
        elseif self._fifo_path then
            self:_mpvSendFifo("set pause yes")
        end
        -- Park the position for the UI hold and for an exact restart
        -- after a stop (same contract as the Android branch).  Only on
        -- the IPC path: with the FIFO fallback the wall-clock estimate
        -- keeps its own pause accounting and must not double-count.
        if self._mpv_ipc_ok then
            self._paused_position = math.max(0, live_pos)
        end
        return
    elseif self.backend == self.BACKENDS.MPLAYER then
        if self._ipc_file then
            local f = io.open(self._ipc_file, "w")
            if f then
                f:write("pause\n")
                f:close()
            end
        end
        return
    end

    -- Kindle gst/AirPods: do NOT SIGSTOP.  Idle A2DP is torn down by
    -- audiomgrd within seconds; SIGCONT then produces a silent "playing"
    -- pipeline.  Halt content, park a silence keepalive so A2DP stays up.
    if self:_kindleNeedsPipelineRestartOnResume() then
        self._paused_position = math.max(0, live_pos)
        self._seek_offset = self._paused_position
        logger.warn("MediaEngine: Kindle A2DP pause-halt at", self._paused_position,
            "apple=", self:_isAppleAirPodsHeadset() and "yes" or "no")
        self:_haltKindlePipelineForPause("pause-halt")
        -- Speaker Kindles have no A2DP datapath to keep awake; the keepalive
        -- would only spawn a gst-launch that cannot render anywhere.
        if not self:_isSpeakerKindle() then
            self:_startKindleA2dpKeepalive("pause")
        end
        return
    end

    if self._pulse_worker then
        signalPulseWorker(self._pulse_worker, 19) -- SIGSTOP
    elseif self.audio_pid and ffi.C.kill then
        -- Signal the whole process group: for the ffmpeg|gst-launch
        -- pipeline audio_pid is a setsid'd wrapper shell, and stopping
        -- only the shell leaves both pipeline halves playing.
        ffi.C.kill(-self.audio_pid, 19) -- SIGSTOP group
        ffi.C.kill(self.audio_pid, 19)  -- SIGSTOP pid (non-leader case)
    end
end

-- Suspend releases the paused stream. The next Play rebuilds it with the
-- same track and callbacks at the frozen PulseAudio position.
function MediaEngine:releasePausedPulse()
    if not self.is_paused or not self._pulse_clock then return end
    local position = self:getPosition()
    self._seek_offset, self._paused_position = position, position
    self._pulse_seek_paused = true
    self:_nextGeneration()
    if self._pulse_worker then
        stopPulseWorker(self._pulse_worker)
        self:_forgetPulseWorker()
    end
    self._pulse_worker, self.audio_pid, self._pulse_sink = nil, nil, nil
    -- Sleep stops the watcher. Retry a write that had not completed.
    self:closeDeviceVolume(true)
    self:_closeSpeedControl()
    os.remove(self._pulse_clock.path)
    self._pulse_clock = nil
    if self._pulse_error_file then
        os.remove(self._pulse_error_file)
        self._pulse_error_file = nil
    end
end

function MediaEngine:resume()
    if not self.is_playing or not self.is_paused then return end

    if self._pulse_worker and not pulseWorkerRunning(self._pulse_worker) then
        self:releasePausedPulse()
    end
    if self._pulse_seek_paused then
        local bt = self.plugin and self.plugin.bt_manager
        local sink
        if bt and bt:supportsAutoReadAlongBluetooth() then
            -- Check again before play() stops the paused session.
            sink = bt:readAlongPulseSink(self.plugin:getSetting("bt_device_addr"))
            if not sink then return false, "no_pulse_sink" end
        end
        return self:play(self._on_complete, self._on_fail, sink)
    end
    if self._pulse_clock then self._paused_position = nil end

    if self._audioout_released_on_pause then
        self._audioout_released_on_pause = nil
        local pos = self._paused_position or 0
        self:_killAudiooutFeeder()
        if self._pause_start_time then
            self._total_pause_ms = self._total_pause_ms + time.to_ms(UIManager:getTime() - self._pause_start_time)
            self._pause_start_time = nil
        end
        self.is_paused = false
        self._paused_position = nil
        self._seek_offset = pos
        logger.warn("MediaEngine: resume via fresh daemon at", pos)
        return self:play(self._on_complete, self._on_fail)
    end

    if self._audioout_external and self._audioout_client then
        local resume_pos = self._paused_position or self:getPosition()
        self:_killAudiooutFeeder()
        self._paused_position = nil
        self.is_paused = false
        if self._pause_start_time then
            self._total_pause_ms = self._total_pause_ms + time.to_ms(UIManager:getTime() - self._pause_start_time)
            self._pause_start_time = nil
        end
        self._resume_hold_pos = resume_pos or 0
        self._resume_hold_until = UIManager:getTime() + time.s(2)
        self._audioout_client:resume((resume_pos or 0) * 1000)
        if not self._audioout_ext_dec then
            self:_spawnAudiooutFeeder(resume_pos, self:_persistentFilterChain(), "")
        end
        logger.warn("MediaEngine: resumed audioout external stream at", resume_pos)
        return
    end
    if self.backend == self.BACKENDS.ANDROID and self._android_player then
        local resume_pos = self._paused_position
        if resume_pos == nil then
            pcall(function() resume_pos = self:getPosition() or 0 end)
        end
        resume_pos = math.max(0, tonumber(resume_pos) or 0)
        self._seek_offset = resume_pos
        -- Keep pause mark until after a successful resume so seek-restart and
        -- SMIL highlight can still read it if MediaPlayer start fails.
        self._paused_position = resume_pos

        self.is_paused = false
        if self._pause_start_time then
            self._total_pause_ms = self._total_pause_ms + time.to_ms(UIManager:getTime() - self._pause_start_time)
            self._pause_start_time = nil
        end

        local player = self._android_player
        local has_player = player and player._mp_ref
        local resumed = false
        if has_player then
            -- Force AndroidPlayer's resume seek target from our SMIL mark.
            player._last_mp_pos_ms = math.floor(resume_pos * 1000)
            local ok, result = pcall(function() return player:resume() end)
            resumed = ok and result ~= false
        end

        if not resumed then
            -- MediaPlayer was released / HAL dropped the session: seek-restart
            -- at the saved pause position instead of the original start offset.
            logger.warn("MediaEngine: Android resume via seek-restart at", resume_pos)
            local complete = self._on_complete
            local fail = self._on_fail
            self:play(complete, fail)
            return
        end

        self._play_start_time = UIManager:getTime()
        self._total_pause_ms = 0
        logger.warn("MediaEngine: Android resume at", resume_pos)
        return
    end

    if self._pause_start_time then
        self._total_pause_ms = self._total_pause_ms + time.to_ms(UIManager:getTime() - self._pause_start_time)
        self._pause_start_time = nil
    end

    -- Kindle A2DP: ensure route (keepalive / BT cycle), then restart content.
    if self:_kindleNeedsPipelineRestartOnResume() then
        local pos = self._paused_position
        if pos == nil then
            pcall(function() pos = self:getPosition() or 0 end)
        end
        pos = math.max(0, tonumber(pos) or 0)
        local complete = self._on_complete
        local fail = self._on_fail
        local resume_gen = self.play_generation
        self.is_paused = false
        self._paused_position = nil
        self._seek_offset = pos
        -- Speaker Kindles: nothing to route.  Going through the A2DP
        -- machinery cost a ~1-2 s "no connected MAC" cycle per resume and
        -- could leave the old stream alive (issue #85).
        if self:_isSpeakerKindle() then
            logger.warn("MediaEngine: speaker Kindle resume-restart at", pos)
            self:play(complete, fail)
            return
        end
        logger.warn("MediaEngine: Kindle A2DP resume-restart at", pos,
            "route_up=", self:_kindleA2dpRouteUp() and "yes" or "no",
            "keepalive=", self._keepalive_pid or "none")
        self:_ensureKindleA2dpRoute(function(ok)
            if self.play_generation ~= resume_gen and self.is_playing and not self.is_paused then
                -- Another stop/seek superseded this resume.
            end
            logger.warn("MediaEngine: resume route ready ok=", ok and "yes" or "no")
            self:play(complete, fail)
            -- Drop keepalive after content is attached so it does not mix.
            UIManager:scheduleIn(1.2, function()
                self:_stopKindleA2dpKeepalive()
            end)
        end)
        return
    end

    self.is_paused = false

    if self.backend == self.BACKENDS.MPV then
        if self:_mpvIpcUsable() then
            self:_mpvSendIpc({command = {"set_property", "pause", false}})
        elseif self._fifo_path then
            self:_mpvSendFifo("set pause no")
        end
    elseif self.backend == self.BACKENDS.MPLAYER then
        if self._ipc_file then
            local f = io.open(self._ipc_file, "w")
            if f then
                f:write("pause\n")
                f:close()
            end
        end
    elseif self.backend == self.BACKENDS.KINDLE_LIPC then
        -- Kindle playermgr: Resume (set Play again)
        os.execute("lipc-set-prop com.lab126.playermgr Play '' 2>/dev/null")
    elseif self.backend == self.BACKENDS.GST_PLAY
        or self.backend == self.BACKENDS.GST_PIPELINE
        or self.backend == self.BACKENDS.KINDLE_GST_PLAY then
        -- After a paused seek the process was killed; restart it.
        if self.audio_pid and ffi.C.kill then
            ffi.C.kill(-self.audio_pid, 18) -- SIGCONT group
            ffi.C.kill(self.audio_pid, 18)  -- SIGCONT pid
        else
            self:play(self._on_complete, self._on_fail)
        end
    elseif self._pulse_worker then
        signalPulseWorker(self._pulse_worker, 18) -- SIGCONT
    elseif self.audio_pid and ffi.C.kill then
        ffi.C.kill(-self.audio_pid, 18) -- SIGCONT group
        ffi.C.kill(self.audio_pid, 18)  -- SIGCONT pid
    end
end

function MediaEngine:stop()
    self._pulse_sink = nil
    self._output_lost = nil
    if self._pulse_clock then
        os.remove(self._pulse_clock.path)
        self._pulse_clock = nil
        self._paused_position = nil
    end
    if self._pulse_seek_paused then self._paused_position = nil end
    self._pulse_seek_paused = nil
    self:_nextGeneration()
    self.is_playing = false
    self.is_paused = false
    self._audioout_released_on_pause = nil
    self._waiting_for_bt = nil

    if self._position_timer then
        UIManager:unschedule(self._position_timer)
        self._position_timer = nil
    end

    if self.backend == self.BACKENDS.ANDROID and self._android_player then
        pcall(function() self._android_player:stop() end)
    end

    if self._audioout_external then
        self:_killAudiooutFeeder()
        if self._audioout_client then
            self._audioout_client:stop()
            -- MTK: a stopped daemon does not answer the next externalStart
            -- (9 s stall, then respawn). Release it so every start is fresh.
            if self._use_persistent_pipeline then
                self._audioout_client:killDaemon()
            end
        end
        self._audioout_external = false
    end
    -- Kill audio process (for most backends).
    -- Kill the process group first so ffmpeg/gst-launch children inside
    -- the shell pipeline also receive the signal.  Fall back to the
    -- individual PID if the group kill fails.
    local dying_pid = self.audio_pid
    self:_closeSpeedControl()
    if self._pulse_worker then
        stopPulseWorker(self._pulse_worker)
        self:_forgetPulseWorker()
        self._pulse_worker = nil
        self.audio_pid = nil
    elseif dying_pid then
        if ffi.C.kill then
            ffi.C.kill(-dying_pid, 15) -- SIGTERM to process group
            ffi.C.kill(dying_pid, 15)  -- SIGTERM to shell itself
            UIManager:scheduleIn(0.3, function()
                local h = io.open("/proc/" .. dying_pid .. "/status", "r")
                if h then
                    h:close()
                    ffi.C.kill(-dying_pid, 9) -- SIGKILL to group
                    ffi.C.kill(dying_pid, 9)  -- SIGKILL to shell
                end
            end)
        end
        self.audio_pid = nil
    end

    -- Fallback for slow Kindle boots where PID capture failed: nuke any orphan
    -- pipelines we may have spawned, otherwise seek-by-restart leaves the old
    -- audio running and the user hears overlapping/looping audio.
    -- Run unconditionally on Kindle hardware even if the current backend was
    -- not (yet) detected as KINDLE_GST_PLAY.
    -- Spare the pause keepalive unless the caller requested a hard stop
    -- (user Stop / end of book) via _kill_keepalive_on_stop.
    if self:_isKindle() then
        if not dying_pid and not ffi.C.kill then
            logger.warn("MediaEngine: ffi.C.kill unavailable; relying on pkill fallback for Kindle gst")
        end
        local spare_keepalive = self._keepalive_pid and not self._kill_keepalive_on_stop
        self:_killOrphanKindleGstPipelines("stop", spare_keepalive and 100000 or 300000,
            spare_keepalive and { content_only = true } or nil)
        if not spare_keepalive then
            self:_stopKindleA2dpKeepalive()
        end
        self._kill_keepalive_on_stop = nil
    end

    -- Remove the raw PCM temp file created by _playSystemGstLaunch
    if self._system_raw_file then
        os.remove(self._system_raw_file)
        self._system_raw_file = nil
    end

    -- Remove the BlueALSA sink stderr capture from the last play.
    if self._media_err_file then
        os.remove(self._media_err_file)
        self._media_err_file = nil
    end

    -- Remove the ffmpeg -progress feed and disable progress-based position
    -- tracking; the next play() re-enables it if it takes that path.
    if self._progress_file then
        os.remove(self._progress_file)
        self._progress_file = nil
    end
    self._use_progress_position = false

    -- For mplayer, also send quit command
    if self.backend == self.BACKENDS.MPLAYER and self._ipc_file then
        local f = io.open(self._ipc_file, "w")
        if f then
            f:write("quit\n")
            f:close()
        end
    end

    -- For mpv, send quit via IPC
    if self.backend == self.BACKENDS.MPV then
        if self:_mpvIpcUsable() then
            pcall(function()
                self:_mpvSendIpc({command = {"quit"}})
            end)
        elseif self._fifo_path then
            self:_mpvSendFifo("quit")
        end
    end

    -- For Kindle LIPC, tell playermgr to stop
    if self.backend == self.BACKENDS.KINDLE_LIPC then
        os.execute("lipc-set-prop com.lab126.playermgr Stop '' 2>/dev/null")
    end

    self:_cleanupIpc()
    self._on_complete = nil
    self._on_fail = nil
    self._play_start_time = nil
    self._aplay_start_time = nil
    self._pause_start_time = nil
    self._total_pause_ms = 0
    -- NOTE: do NOT reset _seek_offset here.
    -- GST backends use seek-by-restart: seek() sets _seek_offset, calls stop(),
    -- then schedules play().  If we zero it here, the restart loses its target.
    -- _seek_offset is reset in load() when a new file is loaded.
end

-- ---------------------------------------------------------------------------
-- Seeking
-- ---------------------------------------------------------------------------

-- force: restart even at the current position (a speed change must reach the
-- decoder; see setSpeed).
function MediaEngine:seek(seconds, mode, force)
    mode = mode or "absolute"

    -- Non-seekable backends
    if self.backend == self.BACKENDS.APLAY or self.backend == self.BACKENDS.WAV_PLAY then
        logger.warn("MediaEngine: seek not supported on", self.backend)
        return false
    end

    -- Remember whether we were actually playing (not paused) so we can stay
    -- paused after a seek.  is_playing stays true when paused; is_paused is
    -- the real indicator.
    local was_playing = self.is_playing and not self.is_paused
    -- Inside a seek-by-restart gap (skip, volume or speed change) nothing
    -- runs, but the listener is playing: a pause there cancels the restart
    -- (see pause()), so a live pending restart means "playing". Replace it
    -- with one at the new target; staying paused here left narration silent
    -- under a playing UI.
    local gap = self._pending_restart
    if not (gap and not self.is_playing and gap.gen == self.play_generation) then
        gap = nil
    end
    if gap then was_playing = true end

    if self.backend == self.BACKENDS.ANDROID then
        local target = seconds
        if mode == "relative" then
            target = self:getPosition() + seconds
        end
        target = math.max(0, target)
        if self.current_duration and self.current_duration > 0 then
            target = math.min(target, self.current_duration)
        end
        self._seek_offset = target
        self._paused_position = target
        local player = self._android_player
        if self.is_paused then
            -- Stay paused; resume() plays from _paused_position / _last_mp_pos_ms.
            if player then
                pcall(function()
                    player._last_mp_pos_ms = math.floor(target * 1000)
                    player:seekToMs(math.floor(target * 1000))
                end)
            end
            logger.warn("MediaEngine: Android seek while paused", target)
            return true
        end
        if not player then
            return false
        end
        if self._seek_to_broken then
            -- Live MediaPlayer.seekTo is a no-op on this device (probe below
            -- detected it).  play() seeks before start(), which does work —
            -- same seek-by-restart as the GST backends.
            logger.warn("MediaEngine: Android seek-by-restart", target)
            local complete = self._on_complete
            local fail = self._on_fail
            return self:play(complete, fail)
        end
        local target_ms = math.floor(target * 1000)
        player:seekToMs(target_ms)
        self._play_start_time = UIManager:getTime()
        self._total_pause_ms = 0
        if not self._seek_probe_done then
            -- One-shot probe: on some Boox HALs live seekTo is a no-op (UI
            -- jumps, audio keeps the old timeline).  Verify the position
            -- actually moved; if not, switch this session to seek-by-restart.
            self._seek_probe_done = true
            local gen = self.play_generation
            UIManager:scheduleIn(0.35, function()
                if self.play_generation ~= gen then return end
                if not self.is_playing or self.is_paused then return end
                if self._seek_to_broken then return end
                local pos_ms = tonumber(player:getPositionMs()) or 0
                if math.abs(pos_ms - target_ms) > 1000 then
                    logger.warn("MediaEngine: Android live seek ignored",
                        "wanted=", target_ms, "got=", pos_ms,
                        "-- switching to seek-by-restart")
                    self._seek_to_broken = true
                    local complete = self._on_complete
                    local fail = self._on_fail
                    self:play(complete, fail)
                end
            end)
        end
        return true
    end

    if self.backend == self.BACKENDS.MPV then
        local mode_str = mode == "relative" and "relative" or "absolute"
        if self:_mpvIpcUsable() then
            self:_mpvSendIpc({command = {"seek", seconds, mode_str}})
            return true
        elseif self._fifo_path then
            local cmd = string.format("seek %f %s", seconds, mode_str)
            return self:_mpvSendFifo(cmd)
        end
    elseif self.backend == self.BACKENDS.MPLAYER then
        local cmd
        if mode == "relative" then
            cmd = string.format("seek %f 0", seconds) -- 0 = relative seconds
        else
            cmd = string.format("seek %f 2", seconds) -- 2 = absolute seconds
        end
        if self._ipc_file then
            local f = io.open(self._ipc_file, "w")
            if f then
                f:write(cmd .. "\n")
                f:close()
                return true
            end
        end
    elseif self.backend == self.BACKENDS.GST_PLAY
        or self.backend == self.BACKENDS.GST_PIPELINE
        or self.backend == self.BACKENDS.KINDLE_GST_PLAY
        or self.backend == self.BACKENDS.FFMPEG_PIPE then
        -- For relative seeks, compute target from current position.
        local target = seconds
        if mode == "relative" then
            target = self:getPosition() + seconds
        end
        target = math.max(0, target)

        -- Kindle A2DP (esp. AirPods): a no-op seek-by-restart right after play
        -- tears down a healthy pipeline → brief sound, then silence.
        -- Skip when we are already at/near the requested offset.
        do
            local current = self:getPosition() or 0
            local started_at = self._seek_offset or 0
            local near_current = math.abs(current - target) < 0.6
            local near_start = math.abs(started_at - target) < 0.25
            local just_started = false
            if self._play_start_time then
                local ok_ms, age_ms = pcall(function()
                    return time.to_ms(UIManager:getTime() - self._play_start_time)
                end)
                if ok_ms and type(age_ms) == "number" then
                    just_started = age_ms < 2500
                elseif near_start and was_playing then
                    just_started = true
                end
            end
            -- In a restart gap nothing runs to keep: always take the new target.
            if was_playing and not force and not gap and (near_current or (near_start and just_started)) then
                logger.warn("MediaEngine: skip no-op seek-by-restart",
                    "req=", seconds, "target=", target,
                    "current=", current, "seek_offset=", started_at)
                return true
            end
        end

        -- Keep pause-resume position in sync when seeking while paused.
        if self.is_paused then
            self._paused_position = target
        end

        if self._audioout_external and self._audioout_client then
            logger.warn("MediaEngine: audioout seek mode=", mode,
                "target=", target, "was_playing=", was_playing)
            self._seek_offset = target
            self._paused_position = target
            self:_killAudiooutFeeder()
            -- The daemon drops the old stream's bytes and re-epochs its
            -- clock; the pipeline and the A2DP link stay up and the
            -- stop/play generation churn is gone. In decode mode there is
            -- no feeder to respawn at all: the seek re-positions the
            -- decoder in-place (the Tier 5b payoff).
            local ok_seek = self._audioout_client:seek(target * 1000,
                (self.current_duration or 0) * 1000)
            if ok_seek and ok_seek.ok then
                local new_gen = self.play_generation
                if was_playing then
                    self._play_start_time = UIManager:getTime()
                    self._total_pause_ms = 0
                    self._pause_start_time = nil
                    self.is_playing = true
                    self.is_paused = false
                    if not self._audioout_ext_dec then
                        self:_spawnAudiooutFeeder(target,
                            self:_persistentFilterChain(), "")
                    end
                else
                    -- Seeking while paused must not start audio; the daemon
                    -- stays paused at the new position and resume() will
                    -- restart the feeder from it.
                    self.is_playing = true
                    self.is_paused = true
                    self._pause_start_time = UIManager:getTime()
                end
                self:_startPersistentCompletionWatcher(new_gen, self.current_duration)
                return true
            end
            logger.warn("MediaEngine: audioout seek refused:",
                ok_seek and ok_seek.error or "timeout", "; falling back to restart")
            -- fall through to the generic seek-by-restart below
        end
        -- Seek via process restart with time offset.
        logger.warn("MediaEngine: seek-by-restart mode=", mode, "req=", seconds,
            "current=", self:getPosition(), "target=", target,
            "was_playing=", was_playing, "backend=", self.backend)
        -- Preserve callbacks before stop() nils them.
        -- (In a restart gap the earlier stop() already did: take the pending
        -- restart's.)
        local saved_on_complete = gap and gap.on_complete or self._on_complete
        local saved_on_fail = gap and gap.on_fail or self._on_fail
        -- A paused seek kills the stream, so Play must start a new one at the
        -- mark: resume() does that for a released stream (_pulse_seek_paused,
        -- also used by MediaSync's start_paused on every output). The
        -- ffmpeg-pipe outputs without PulseAudio need it too: resume() had no
        -- other way to restart them, so Play after a paused skip or speed
        -- change was silent there.
        local paused_pulse = not was_playing and (self._pulse_clock or self._pulse_seek_paused
            or self.backend == self.BACKENDS.FFMPEG_PIPE)
        self._seek_offset = target
        self._play_start_time = UIManager:getTime()
        self._total_pause_ms = 0
        self._pause_start_time = nil
        -- Bridge A2DP across the stop→play gap (AirPods go silent otherwise).
        if was_playing and self:_kindleNeedsPipelineRestartOnResume() then
            self:_startKindleA2dpKeepalive("seek-bridge")
        end
        self:stop()
        -- Capture the generation AFTER stop() (stop bumps it).  The scheduled
        -- restart fires unless something else supersedes it in the 0.5 s gap
        -- (another seek/stop/play, which bumps the generation again).  NOTE:
        -- capturing before stop() made this guard always true -> the restart
        -- was always cancelled, so seeks (and volume changes, which seek to
        -- re-apply the gain) silently killed playback.
        local restart_gen = self.play_generation
        if paused_pulse then
            self._pulse_seek_paused = true
            self._paused_position = target
        end
        -- Only restart playback if we were actually playing before the seek.
        -- When paused, restore the paused state so resume() can restart us.
        if was_playing then
            -- pause() during the gap holds this target instead (see pause()).
            self._pending_restart = {gen = restart_gen, target = target,
                on_complete = saved_on_complete, on_fail = saved_on_fail,
                -- Released the way a paused seek does (see paused_pulse above).
                released = self.backend == self.BACKENDS.FFMPEG_PIPE}
            UIManager:scheduleIn(0.5, function()
                if self.play_generation ~= restart_gen then
                    logger.dbg("MediaEngine: seek restart cancelled (generation changed)")
                    return
                end
                if self:_kindleNeedsPipelineRestartOnResume() then
                    self:_ensureKindleA2dpRoute(function()
                        if self.play_generation ~= restart_gen then return end
                        self:play(saved_on_complete, saved_on_fail)
                    end)
                else
                    self:play(saved_on_complete, saved_on_fail)
                end
            end)
        else
            self.is_playing = true
            self.is_paused = true
            self._on_complete = saved_on_complete
            self._on_fail = saved_on_fail
            self._play_start_time = UIManager:getTime()
            self._pause_start_time = UIManager:getTime()
        end
        return true
    elseif self.backend == self.BACKENDS.KINDLE_LIPC then
        -- Seek via re-open at new position.  Kindle playermgr does not
        -- support direct seeking; we stop and restart via Open+Play.
        local target = seconds
        if mode == "relative" then
            target = self:getPosition() + seconds
        end
        target = math.max(0, target)
        logger.warn("MediaEngine: Kindle LIPC seek mode=", mode, "req=", seconds,
            "current=", self:getPosition(), "target=", target,
            "was_playing=", was_playing)
        local saved_on_complete = self._on_complete
        local saved_on_fail = self._on_fail
        self._seek_offset = target
        self._play_start_time = UIManager:getTime()
        self._total_pause_ms = 0
        self._pause_start_time = nil
        self:stop()
        -- Capture generation AFTER stop() (see the GST branch above for why).
        local lipc_restart_gen = self.play_generation
        -- Restart playback at new position
        if was_playing then
            UIManager:scheduleIn(0.5, function()
                if self.play_generation ~= lipc_restart_gen then
                    logger.dbg("MediaEngine: Kindle LIPC seek restart cancelled")
                    return
                end
                self:play(saved_on_complete, saved_on_fail)
            end)
        else
            self.is_playing = true
            self.is_paused = true
            self._on_complete = saved_on_complete
            self._on_fail = saved_on_fail
            self._play_start_time = UIManager:getTime()
            self._pause_start_time = UIManager:getTime()
        end
        return true
    end

    return false
end

-- ---------------------------------------------------------------------------
-- Position / Duration queries
-- ---------------------------------------------------------------------------

--- Read the latest out_time from ffmpeg's -progress feed (see
--- _playSystemGstLaunchFfmpeg).  Tails the file so it stays cheap even for a
--- multi-hour book.  Returns seconds into the decoded stream, or nil if the
--- feed has not produced a numeric timestamp yet.
function MediaEngine:_readLastOutTime()
    local path = self._progress_file
    if not path then return nil end
    local f = io.open(path, "rb")
    if not f then return nil end
    local size = f:seek("end")
    if not size or size == 0 then f:close(); return nil end
    local back = (size > 4096) and 4096 or size
    f:seek("set", size - back)
    local tail = f:read("*a") or ""
    f:close()
    -- ffmpeg emits "out_time=HH:MM:SS.ffffff" per progress block (and
    -- "out_time=N/A" before the first frame, which the numeric pattern skips).
    -- Take the LAST match.
    local last
    for h, m, s in tail:gmatch("out_time=(%d+):(%d+):([%d%.]+)") do
        last = tonumber(h) * 3600 + tonumber(m) * 60 + tonumber(s)
    end
    return last
end

-- Media position at paplay stream time T. A live-speed clock is piecewise:
-- segs = {{t = stream time, p = media position, s = speed}, ...} in order
-- (see "Live speed"); every other clock has one speed.
local function clockAt(clock, T)
    local segs = clock.segs
    if not segs then return clock.start + T * clock.speed end
    local seg = segs[1]
    for i = 2, #segs do
        if segs[i].t <= T then seg = segs[i] else break end
    end
    return seg.p + (T - seg.t) * seg.s
end

-- A live clock file is opened for appending (2>>), so it can be emptied
-- while paplay writes to it (M3): clock.last keeps the position.
local CLOCK_FILE_LIMIT = 64 * 1024

local function pulsePosition(clock, duration)
    local f = io.open(clock.path, "rb")
    if f then
        local size = f:seek("end") or 0
        f:seek("set", math.max(0, size - 512))
        local tail = f:read("*a") or ""
        f:close()
        for sample in tail:gmatch("Time:%s*(%d+%.%d+)%s+sec;") do
            local T = tonumber(sample)
            if clock.t and T > clock.t then clock.t = T end
            clock.last = math.max(clock.last, clockAt(clock, T))
        end
        if clock.append and size > CLOCK_FILE_LIMIT then
            local w = io.open(clock.path, "w")
            if w then w:close() end
        end
    end
    return math.min(clock.last, duration or math.huge)
end

-- Active Bluetooth output. When the headphones or speaker a PulseAudio stream
-- plays on go away (powered off, out of range), PulseAudio moves the stream to
-- another sink and paplay keeps its clock running into nothing, so narration
-- and highlight ran on unheard; the stream moved back when the speaker
-- returned. paplay --verbose logs the stream's route in the clock file
-- ("Connected to device X", "Stream moved to device X"). A move off the
-- Bluetooth device the stream plays on is only a suspicion: BtUI asks BlueZ,
-- and only a device confirmed gone is a loss (a move the user made to another
-- output, or a profile change on the same device, is not; a failed query is
-- no answer). On a loss playback pauses at what was heard on this stream, a
-- little before it so the sentence starts again in context (phones do the
-- same). BtUI's watch also covers a drop PulseAudio logged no move for.
local OUTPUT_LOSS_REWIND_S = 2.5
MediaEngine.OUTPUT_LOSS_REWIND_S = OUTPUT_LOSS_REWIND_S
-- BlueZ answers "still connected" this many times (about a second apart)
-- before a move off the device counts as the user's: a link that drops a
-- moment after its audio is still caught.
MediaEngine.OUTPUT_MOVE_CONFIRMS = 3
-- A stall longer than this many bytes of log (minutes) is read from its tail.
local MOVE_SCAN_LIMIT = 1024 * 1024

--- The Bluetooth address of a PulseAudio sink name, or nil.
local function sinkAddress(name)
    local mac = type(name) == "string" and (name:match("^bluez_sink%.(%x%x_%x%x_%x%x_%x%x_%x%x_%x%x)")
        or name:match("^bluez_output%.(%x%x_%x%x_%x%x_%x%x_%x%x_%x%x)"))
    return mac and (mac:gsub("_", ":"):upper()) or nil
end
MediaEngine.sinkAddress = sinkAddress

--- The address of the Bluetooth device this stream plays on (its route as
--- paplay last reported it, or, while a move off it waits for BlueZ, that
--- device), or nil (not a Bluetooth output, or no PulseAudio stream).
function MediaEngine:activeBluetoothAddress()
    local clock = self._pulse_clock
    if not clock then return nil end
    local move = clock.move
    return sinkAddress(clock.route or self._pulse_sink) or (move and move.address) or nil
end

-- Reads paplay's log lines written since the last call and follows the
-- stream's route. Returns a new move off the Bluetooth device the stream was
-- on: { address, heard (the clock at the last time line before the move), to },
-- or nil. One move waits at a time; a move back onto its device withdraws it.
-- A partial last line is left for the next call.
local function scanPulseRoute(clock, launch_sink)
    local f = io.open(clock.path, "rb")
    if not f then return nil end
    local size = f:seek("end") or 0
    local at = clock.scan_at or 0
    if size < at then at = 0 end -- emptied (live clock)
    if size - at > MOVE_SCAN_LIMIT then at = size - MOVE_SCAN_LIMIT end
    if size <= at then f:close(); return nil end
    f:seek("set", at)
    local chunk = f:read(size - at) or ""
    f:close()
    local cut = chunk:match(".*()[\r\n]")
    if not cut then return nil end
    clock.scan_at = at + cut
    clock.route = clock.route or launch_sink
    local T, found = clock.scan_T, nil
    for line in chunk:sub(1, cut):gmatch("[^\r\n]+") do
        local t = tonumber(line:match("Time:%s*(%d+%.%d+)%s+sec;"))
        if t then
            T = t
        else
            local first = line:match("Connected to device (%S+)")
            local moved = line:match("Stream moved to device (%S+)")
            if first then
                clock.route = first
            elseif moved then
                local from, to, move = sinkAddress(clock.route), sinkAddress(moved), clock.move
                if move and to == move.address then
                    clock.move = nil
                    logger.warn("MediaEngine: stream back on", moved)
                elseif move then
                    move.to = moved
                elseif from and to ~= from then
                    clock.move = { address = from, to = moved,
                        heard = T and clockAt(clock, T) or clock.last }
                    found = clock.move
                end
                clock.route = moved
            end
        end
    end
    clock.scan_T = T
    return found
end

--- The stream's Bluetooth output went away while playing: hold the position at
--- `heard` minus the rewind (what getPosition reports until the pause takes it)
--- and ask BtUI to pause. Once per loss; a stream that is paused, or not on a
--- Bluetooth sink, is left alone.
function MediaEngine:_outputLost(heard, how)
    if self._output_lost or not self.is_playing or self.is_paused
            or not self._pulse_clock or not self:activeBluetoothAddress() then
        return false
    end
    heard = math.min(math.max(0, tonumber(heard) or 0), self.current_duration or math.huge)
    local target = math.max(0, heard - OUTPUT_LOSS_REWIND_S)
    self._output_lost = { pos = target, heard = heard, how = how }
    logger.warn("MediaEngine: Bluetooth output lost (" .. tostring(how) .. ") heard at", heard,
        "holding", target)
    local gen = self.play_generation
    UIManager:scheduleIn(0, function()
        if self.play_generation ~= gen or not self._output_lost then return end
        local ui = self.plugin and self.plugin.bt_ui
        local ok, paused = false, false
        if ui and ui.onOutputLost then ok, paused = pcall(ui.onOutputLost, self.plugin, self) end
        if not (ok and paused) then
            -- Nobody paused: let the clock run again rather than freeze it.
            if not ok then logger.warn("MediaEngine: output loss pause failed:", paused) end
            self._output_lost = nil
        end
    end)
    return true
end

--- BtUI's BlueZ answer for this stream's device while playing: true
--- connected, false gone (an unknown answer is never reported). Every sample
--- belongs to this stream (a track change, seek or speed restart starts a new
--- one). Returns "recheck" when BtUI should ask again in a second, "lost"
--- when playback is pausing, else nil.
function MediaEngine:outputLinkReport(up)
    local clock = self._pulse_clock
    if not clock or self._output_lost or not self.is_playing or self.is_paused then return nil end
    local move = clock.move
    if up then
        clock.miss_pos = nil
        if move then
            move.up = (move.up or 0) + 1
            if move.up < MediaEngine.OUTPUT_MOVE_CONFIRMS then return "recheck" end
            logger.warn("MediaEngine: stream moved to", move.to, "while", move.address,
                "stays connected: not a loss")
            clock.move = nil
            return nil
        end
        clock.connected_pos = self:getPosition()
        return nil
    end
    if move then return self:_outputLost(move.heard, "stream moved") and "lost" or nil end
    -- Gone with no move logged: confirm once, then take what was heard.
    local pos = self:getPosition()
    if not clock.miss_pos then
        clock.miss_pos = pos
        return "recheck"
    end
    local heard
    if pos - clock.miss_pos < 0.25 then
        heard = pos -- the clock stopped with the sound
    else
        -- The clock runs on into nothing: the last position heard with the
        -- device connected on this stream, or where this stream started.
        heard = clock.connected_pos or clock.start
    end
    return self:_outputLost(heard, "link lost") and "lost" or nil
end

function MediaEngine:getPosition()
    -- During a seek gap (after stop, before play restarts), return the seek
    -- offset so the UI doesn't flicker back to zero.
    if not self.is_playing then
        -- Hold the paused/seek target so the UI doesn't flicker back to zero.
        local held = tonumber(self._paused_position) or tonumber(self._seek_offset) or 0
        -- Inside a seek-restart gap the target is where the listener will
        -- continue; report it the way the restarted stream will (see the
        -- lead-in floor below), since callers subtract position_latency_s.
        local pending = self._pending_restart
        if pending and pending.gen == self.play_generation then
            held = pending.target + (self.position_latency_s or 0)
        end
        return math.max(0, held)
    end

    -- Waiting for the headset: nothing is playing yet, hold the start point.
    if self._waiting_for_bt then
        return math.max(0, tonumber(self._seek_offset) or 0)
    end

    -- Kindle A2DP pause-halt: pipeline is gone; hold the saved pause position.
    if self.is_paused and self._paused_position ~= nil then
        return self._paused_position
    end

    if self._pulse_clock then
        local clock = self._pulse_clock
        -- Live speed: a change sent and not yet placed. ffmpeg reports where it
        -- landed before it is heard; read that before the clock goes past it,
        -- and before a move is mapped to a media position.
        local ctl = self._speed_ctl
        if ctl and not ctl.broken and (ctl.waiting or 0) > 0 then self:_applyLiveLandings() end
        if not self._output_lost and not self.is_paused then
            local move = scanPulseRoute(clock, self._pulse_sink)
            if move then
                logger.warn("MediaEngine: stream moved off", move.address, "to", move.to,
                    "heard at", move.heard)
                local ui = self.plugin and self.plugin.bt_ui
                if ui and ui.checkOutputSoon then
                    local ok, err = pcall(ui.checkOutputSoon, self.plugin)
                    if not ok then logger.warn("MediaEngine: output check failed:", err) end
                end
            end
        end
        -- Bluetooth output gone: hold what was heard until the pause takes it.
        if self._output_lost then return self._output_lost.pos end
        return pulsePosition(clock, self.current_duration)
    end

    -- Android: MediaPlayer position; while paused prefer the saved pause mark.
    if self.backend == self.BACKENDS.ANDROID and self._android_player then
        if self.is_paused and self._paused_position ~= nil then
            return self._paused_position
        end
        local pos_ms = self._android_player:getPositionMs()
        if pos_ms then
            local pos = pos_ms / 1000
            -- Keep seek_offset fresh so STOPPED→play restarts from here.
            if not self.is_paused then
                self._seek_offset = pos
            end
            return pos
        end
    end

    -- ffmpeg -progress backed position (EPUB read-along path): anchored to the
    -- actual decoded-stream progress rather than wall-clock, so startup jitter
    -- and stalls don't leak into the highlight.
    if self._use_progress_position then
        local ot = self:_readLastOutTime()
        if ot then
            return (self._seek_offset or 0)
                + math.max(0, ot - (self._progress_adelay_s or 0))
        end
        -- No numeric out_time yet.  Hold at seek_offset during the brief
        -- intro/startup (mirrors the iPad sitting on the first line until
        -- narration begins).  If ffmpeg never produces a feed (e.g. a build
        -- without -progress), fall through to the wall-clock estimate after a
        -- grace period so the UI never freezes permanently.
        local ok, elapsed_ms = pcall(function()
            return time.to_ms(UIManager:getTime()
                - (self._play_start_time or UIManager:getTime()))
        end)
        if not (ok and elapsed_ms and elapsed_ms > 3000) then
            return self._seek_offset or 0
        end
        -- else: fall through to wall-clock below
    end

    -- Android: use the same wall-clock path as other non-IPC backends.
    -- Do NOT trust MediaPlayer.getCurrentPosition() alone via JNI (often
    -- stuck at 0 on Boox).  MediaEngine._play_start_time is real wall time.

    -- audioout daemon (media external mode): the daemon's audible clock,
    -- anchored on what the listener actually hears (intake and wall clocks
    -- both run ahead on the firehose mtk sink; see
    -- dev/audioout/FINDING-2026-10-19-instant-completion.md). Serves the
    -- UI, the sync engine and the completion watcher alike.
    if self._audioout_external and self._audioout_client then
        local ok_st, st = pcall(function()
            return self._audioout_client:status(300)
        end)
        if ok_st and st and st.pos_ms then
            local pos = st.pos_ms / 1000
            -- Right after resume the daemon's first status adds its
            -- accumulated play time to the resume point; hold the resume mark.
            if self._resume_hold_until then
                if UIManager:getTime() < self._resume_hold_until then
                    if pos > (self._resume_hold_pos or 0) + 5 then
                        pos = self._resume_hold_pos
                    end
                else
                    self._resume_hold_until = nil
                end
            end
            if not self.is_paused then
                self._seek_offset = pos
            end
            return pos
        end
        -- status unreachable: fall through to the wall-clock estimate
    end

    -- mpv answers time-pos over IPC: the real decoder clock, which
    -- accounts for pause, seek and speed natively.  It must be consulted
    -- BEFORE the wall-clock estimate below: play() always sets
    -- _play_start_time, so an estimate placed first made this branch
    -- unreachable (issue #101).
    if self.backend == self.BACKENDS.MPV and self:_mpvIpcUsable() then
        local resp = self:_mpvSendIpc({command = {"get_property", "time-pos"}}, 300)
        if resp and resp.data then
            local pos = tonumber(resp.data)
            if pos then return pos end
        end
    end

    -- For backends without IPC (gst-play, aplay, ffmpeg-pipe, android), estimate from elapsed time.
    -- Scale elapsed real time by playback speed so the reported position tracks the
    -- actual audio position when atempo / speed filters are in use.
    if self._play_start_time then
        local ok, elapsed_ms = pcall(function()
            if self.is_paused and self._pause_start_time then
                return time.to_ms(self._pause_start_time - self._play_start_time) - self._total_pause_ms
            else
                return time.to_ms(UIManager:getTime() - self._play_start_time) - self._total_pause_ms
            end
        end)
        if ok and elapsed_ms then
            local speed = self._playback_speed or 1.0
            local pos = math.max(0, elapsed_ms / 1000) * speed + (self._seek_offset or 0)
            -- Callers subtract position_latency_s for what is heard, but a
            -- fresh stream is heard from _seek_offset after its lead-in: the
            -- first position_latency_s of content is still in flight. Without
            -- this floor, every restart (seek, volume, speed) showed the
            -- sentence that long before the restart point, and a second
            -- restart in that window replayed it. No-op when the latency is 0.
            pos = math.max(pos, (self._seek_offset or 0) + (self.position_latency_s or 0))
            pos = math.min(pos, self.current_duration or pos)
            logger.dbg("MediaEngine: getPosition elapsed=", elapsed_ms, "offset=", self._seek_offset,
                "speed=", speed, "pos=", pos)
            return pos
        else
            logger.warn("MediaEngine: getPosition elapsed-time failed, ok=", ok, "err=", elapsed_ms)
        end
        -- Fall through to other methods if elapsed-time fails
    end

    -- For aplay legacy fallback
    if (self.backend == self.BACKENDS.APLAY or self.backend == self.BACKENDS.WAV_PLAY)
        and self._aplay_start_time then
        local ok, elapsed = pcall(function()
            return time.to_ms(UIManager:getTime() - self._aplay_start_time) / 1000
        end)
        if ok and elapsed then
            return math.min(elapsed, self.current_duration or elapsed)
        end
    end

    -- Try mplayer slave mode
    if self.backend == self.BACKENDS.MPLAYER and self._ipc_file then
        local f = io.open(self._ipc_file, "w")
        if f then
            f:write("get_time_pos\n")
            f:close()
        end
        -- Response comes asynchronously; we'd need a reader thread.
        -- For now, return estimated position.
    end

    return 0
end

function MediaEngine:getDuration()
    return self.current_duration or 0
end

function MediaEngine:isPlaying()
    return self.is_playing
end

function MediaEngine:isPaused()
    return self.is_paused
end

-- ---------------------------------------------------------------------------
-- Playback speed (mpv / mplayer / Android; pipeline backends restart)
-- ---------------------------------------------------------------------------

--- @param no_flush boolean|nil  save the speed without writing the settings
---   file now (the caller flushes once the changes settle)
function MediaEngine:setSpeed(speed, no_flush)
    speed = tonumber(speed) or 1.0
    if speed < 0.5 then speed = 0.5 end
    if speed > 3.0 then speed = 3.0 end
    local old_speed = self._playback_speed or 1.0
    -- Read the restart position at the OLD speed: the elapsed-time clock
    -- scales all of its elapsed time by _playback_speed, so reading it after
    -- the change jumped the restart by elapsed x (new - old).
    local old_pos = 0
    if self.is_playing then
        pcall(function() old_pos = self:getPosition() or 0 end)
    end
    self._playback_speed = speed

    -- Persist so it survives restarts and applies to the next book.  The
    -- threshold skips no-op calls (re-applying the same speed after seek)
    -- so they never hit disk.
    if self.plugin and self.plugin.setSetting
            and math.abs(speed - old_speed) >= 0.01 then
        self.plugin:setSetting("playback_speed", speed, no_flush)
    end

    if self.backend == self.BACKENDS.ANDROID then
        -- MediaPlayer applies the rate live via PlaybackParams (also stored
        -- for the next play(), which re-applies it after prepare()).
        if self._android_player then
            pcall(function() self._android_player:setSpeed(speed) end)
        end
        return
    end

    if not self.is_playing then return end

    if self.backend == self.BACKENDS.MPV then
        if self:_hasLuaSocket() and self._socket_path then
            self:_mpvSendIpc({command = {"set_property", "speed", speed}})
        elseif self._fifo_path then
            self:_mpvSendFifo(string.format("set speed %f", speed))
        end
    elseif self.backend == self.BACKENDS.MPLAYER then
        if self._ipc_file then
            local f = io.open(self._ipc_file, "w")
            if f then
                f:write(string.format("speed_set %f\n", speed))
                f:close()
            end
        end
    elseif self.backend == self.BACKENDS.FFMPEG_PIPE
        or self.backend == self.BACKENDS.GST_PLAY
        or self.backend == self.BACKENDS.GST_PIPELINE
        or self.backend == self.BACKENDS.KINDLE_GST_PLAY then
        -- ffmpeg-pipe, the persistent MTK pipeline, and the Kindle system
        -- pipelines support speed only via the atempo filter baked into the
        -- decode command, so restart to apply a change.  Mirror setVolume:
        -- restart at the AUDIBLE position (the decode position leads the
        -- listener by position_latency_s).  Raw-WAV Kindle playback has no
        -- filter stage, so there is nothing to restart for.
        -- While paused, the paused stream still carries the old speed (Play
        -- only continues it), so release it the way a paused skip does: the
        -- seek below stays paused and Play restarts at the mark, new speed.
        -- While playing, force the restart: the position barely moves, so
        -- the no-op guard in seek() would otherwise drop it (PulseAudio,
        -- where position_latency_s is 0, never heard the change).
        -- Change speed without a pause updates the running stream.
        if math.abs(speed - old_speed) >= 0.01 and self:_liveSpeedChange(speed) then return end
        if math.abs(speed - old_speed) >= 0.01 and self._speed_via_atempo ~= false then
            -- A held pause mark is already where to continue; only a live
            -- (playing or SIGSTOPped) stream's clock leads the listener.
            local held = self.is_paused and self._paused_position ~= nil
            local pos = old_pos - (held and 0 or (self.position_latency_s or 0))
            logger.warn("MediaEngine: restarting pipeline for speed change",
                old_speed, "->", speed, "at pos", pos, "paused=", self.is_paused)
            self:seek(math.max(0, pos), "absolute", true)
        end
    end
    -- aplay / wav-play / Kindle LIPC do not support speed control
end

function MediaEngine:getSpeed()
    return self._playback_speed or 1.0
end

-- ---------------------------------------------------------------------------
-- Playback volume (digital gain)
-- ---------------------------------------------------------------------------

--- Comma-prefixed ffmpeg `volume` filter fragment, or "" at unity gain.
-- Meant to be spliced into an existing -af / -filter:a chain.
function MediaEngine:_volumeFilterPart()
    local v = self._volume or 1.0
    if math.abs(v - 1.0) < 0.001 then return "" end
    return string.format(",volume=%.3f", v)
end

--- Set playback volume as a percentage (0..100).
-- On the Kobo PulseAudio path this is the device volume (live, see below).
-- Otherwise mpv/mplayer adjust live and the pipeline backends
-- (ffmpeg/gst/kindle) restart at the current position so the new gain takes
-- effect (_applyGainVolume), mirroring how speed changes are handled.
-- initial: the saved level before a start; it only records the decoder
-- gain, which the next spawn carries (and device volume ignores).
function MediaEngine:setVolume(pct, initial)
    pct = tonumber(pct) or 100
    if pct < 0 then pct = 0 end
    if pct > 100 then pct = 100 end
    if initial then
        self._volume = pct / 100
        return
    end
    -- Device volume (and before the first PulseAudio spawn): a change is a
    -- step from the level shown, applied to a fresh read of the sink.
    if self._volume_mode ~= "gain" then
        self._device_step = (self._device_step or 0) + pct - self:getVolume()
        self._device_shown = pct
        if self._volume_mode == "device" then return self:_driveDeviceVolume() end
    end
    local v = pct / 100
    if math.abs(v - (self._volume or 1.0)) < 0.001 then return end
    self._volume = v

    -- Android: MediaPlayer.setVolume is a live per-stream gain (0..1) on top
    -- of the system/AirPods volume — no seek-restart, and independent of
    -- Spotify/YouTube Music's own level.
    if self.backend == self.BACKENDS.ANDROID and self._android_player then
        pcall(function() self._android_player:setVolume(v) end)
        logger.warn("MediaEngine: Android volume=", pct)
        return
    end

    if not self.is_playing then return end

    if self.backend == self.BACKENDS.MPV then
        if self:_hasLuaSocket() and self._socket_path then
            self:_mpvSendIpc({command = {"set_property", "volume", pct}})
        elseif self._fifo_path then
            self:_mpvSendFifo(string.format("set volume %d", pct))
        end
    elseif self.backend == self.BACKENDS.MPLAYER then
        if self._ipc_file then
            local f = io.open(self._ipc_file, "w")
            if f then f:write(string.format("volume %d 1\n", pct)); f:close() end
        end
    else
        self:_applyGainVolume()
    end
end

--- Applies a changed decoder gain to the running stream. ffmpeg-pipe / gst /
--- kindle bake the gain into the decode pipeline, so this restarts it at the
--- AUDIBLE position: getPosition() is the producer/decode position, which
--- leads the listener by position_latency_s, so seeking to the raw value
--- would skip the audio still in flight (~2.7 s jump forward every change).
--- As in setSpeed: force the restart (on PulseAudio the position barely
--- moves, so seek()'s no-op guard dropped it), and while paused release the
--- paused stream so Play continues at the new volume. A player that can
--- change its gain live overrides this.
function MediaEngine:_applyGainVolume()
    if self:_liveGainChange() then return end
    local held = self.is_paused and self._paused_position ~= nil
    local pos = (self:getPosition() or 0) - (held and 0 or (self.position_latency_s or 0))
    self:seek(math.max(0, pos), "absolute", true)
end

function MediaEngine:getVolume()
    if self._volume_mode == "device" then
        local shown = self._device_shown or self._device_level
        if shown then return shown end
    end
    return math.floor((self._volume or 1.0) * 100 + 0.5)
end

--- True when a volume change is heard at once (no restart), so the player
--- applies it without waiting for more presses.
function MediaEngine:isVolumeLive()
    return self._volume_mode == "device" or self.backend == self.BACKENDS.ANDROID
        or self:_gainIsLive()
end

--- True when the narration volume is the device's (not the saved gain).
function MediaEngine:usesDeviceVolume()
    return self._volume_mode == "device"
end

-- ---------------------------------------------------------------------------
-- Device volume (Kobo PulseAudio path)
-- ---------------------------------------------------------------------------
-- There the narration volume is the PulseAudio volume of the headphone sink
-- (devicevolume.lua): set live with no restart, read back, and followed when
-- the headset changes it. _volume_mode is nil until the first PulseAudio
-- spawn, then "device"; "gain" once the device volume failed (the decoder
-- gain again, applied by _applyGainVolume). The saved gain is not used in
-- device mode, so an old level below 100 % cannot leave the audio quieter
-- than every control shows.
--
-- Hooks for any player on this path:
--   _decodeGain()          the gain its decode carries (1.0 in device mode)
--   _applyGainVolume()     applies a changed decoder gain (fallback only)
--   setVolumeListener(fn)  fn(pct, why): levels the device reports. why:
--                          "start" (read at the first spawn), "set" (read
--                          back after a change), "device" (changed outside
--                          Fern, e.g. the headset's buttons), "gain"
--                          (decoder gain took over after device failure)
--   closeDeviceVolume()    ends the watcher and any pactl call in flight
--   setDeviceVolumeIdle(b) true while paused: the watcher stops waking the UI

function MediaEngine:_decodeGain()
    if self._volume_mode == "device" then return 1.0 end
    return self._volume or 1.0
end

function MediaEngine:setVolumeListener(fn)
    self._on_volume_report = fn
end

function MediaEngine:_reportVolume(pct, why)
    if self._volume_mode == "device" then self._device_level, self._device_shown = pct, pct end
    if self._on_volume_report then
        local ok, err = pcall(self._on_volume_report, pct, why)
        if not ok then logger.warn("MediaEngine: volume listener failed:", err) end
    end
end

function MediaEngine:_newDeviceVolume(sink)
    local DeviceVolume = dofile(_plugin_root .. "devicevolume.lua")
    return DeviceVolume.new{ sink = sink }
end

-- How a change reaches the sink. A press is never an absolute level: the
-- presses not yet applied (_device_step, relative to the level shown) are
-- applied to a level this sink has just reported (a fresh read, or the
-- read-back of our own write), never to one remembered from a watcher that
-- may be behind or from a device volume released for sleep. A write cut
-- short (sleep, headphones gone) stays bound to its sink
-- (_device_set_pending: from, pct) and is finished only while a fresh read
-- of that sink shows it still at the level it was written over, or on the
-- way to the new one. Presses and cut writes are dropped when another sink
-- (_device_sink) takes over. One read or write runs at a time
-- (_device_busy); presses meanwhile add to the step.
--
-- Stream volume (devicevolume.lua's fallback when the sink cannot be set)
-- is Fern's own level, like the decoder gain: nothing outside Fern changes
-- the paplay stream, and each new stream (a seek, the next part) starts at
-- the server's default. There the presses go on top of the level held, and
-- every new stream is written with it; a stream not there yet (released
-- while paused) keeps the level for the next one. Sleep keeps the mode for
-- the same sink (_device_stream_sink): the device volume made at the wake
-- writes the level held to the new stream instead of reading the sink,
-- whose level is not the one heard. A write whose read-back was lost is
-- read once, never written again.

local function clampPct(pct) return math.max(0, math.min(100, pct)) end

--- Applies what waits (presses, a write cut short) to a fresh read.
function MediaEngine:_driveDeviceVolume()
    local dv = self._device_volume
    if not dv or self._device_busy then return end
    local level = self._device_level
    if dv.mode == "input" and level then
        self._device_stream_new = nil
        local target = clampPct(level + (self._device_step or 0))
        self._device_step, self._device_set_pending = nil, nil
        return self:_writeDeviceLevel(dv, level, target)
    end
    self:_readDeviceLevel(dv, true)
end

-- A failed read writes nothing: the presses are dropped and the level last
-- confirmed shows again; a write cut short waits for the next read (one
-- whose read-back was lost waited for this read only).
function MediaEngine:_readDeviceLevel(dv, retry)
    self._device_busy = dv
    dv:read(function(pct)
        if self._device_volume ~= dv then return end
        local step = self._device_step or 0
        if not pct and retry and (step ~= 0 or self._device_set_pending) then
            return self:_readDeviceLevel(dv, false)
        end
        self._device_busy = nil
        if pct then return self:_applyDeviceLevel(dv, pct, "start") end
        if self._device_set_pending and self._device_set_pending.lost then self._device_set_pending = nil end
        self._device_step = nil
        if step ~= 0 then
            self._device_shown = nil
            self:_reportVolume(self:getVolume(), "start")
        end
    end)
end

--- level: what the sink just reported. Writes the step (and a write cut
--- short on this sink) on top of it, or shows it.
function MediaEngine:_applyDeviceLevel(dv, level, why)
    local base = level
    -- A sink that rounds (39 for 40) would hold the next step back.
    local known = self._device_level
    if known and math.abs(level - known) <= 2 then base = known end
    local finish
    local cut = self._device_set_pending
    self._device_set_pending = nil
    if cut and cut.sink == dv.sink then
        if math.abs(level - cut.pct) <= 2 then
            base = cut.pct
        elseif level >= math.min(cut.from, cut.pct) - 2 and level <= math.max(cut.from, cut.pct) + 2 then
            base, finish = cut.pct, true
        end
        -- Otherwise the level moved on its own since (the headset's
        -- buttons): it wins.
    end
    local target = clampPct(base + (self._device_step or 0))
    self._device_step = nil
    if finish or target ~= base then return self:_writeDeviceLevel(dv, level, target) end
    self:_reportVolume(base, why)
end

function MediaEngine:_writeDeviceLevel(dv, from, pct)
    self._device_level = pct
    self._device_set_at = time.now()
    local pending = { sink = dv.sink, from = from, pct = pct }
    self._device_set_pending, self._device_busy = pending, dv
    dv:set(pct, function(ok, actual, why)
        if self._device_volume ~= dv or self._device_set_pending ~= pending then return end
        self._device_busy = nil
        if ok and actual then
            self._device_set_pending = nil
            -- A sink that rounds (39 for 40) would hold the next step back.
            if math.abs(actual - pct) <= 2 then actual = pct end
            -- A new stream started meanwhile (stream volume): it gets the level too.
            if self._device_stream_new then return self:_driveDeviceVolume() end
            -- Presses during the write: on top of its read-back.
            return self:_applyDeviceLevel(dv, actual, "set")
        elseif why ~= "missing" and dv.mode == "failed" then
            return self:_deviceVolumeFailed(true, clampPct(pct + (self._device_step or 0)))
        end
        -- Headphones (or the stream) gone: the write waits for this sink
        -- (Play, a spawn on it, or the watcher seeing it again).
        if why == "missing" then
            if self._device_stream_new then self:_driveDeviceVolume() end
            return
        end
        -- The read-back was lost: a fresh read now tells where the write
        -- landed. The write waits for that read only, so a later change
        -- with the headset's own buttons is never taken for it.
        pending.lost = true
        if dv.mode == "input" then return self:_confirmStreamLevel(dv, pct) end
        self:_driveDeviceVolume()
    end)
end

--- Stream volume, a write that went through with its read-back lost: one
--- fresh read shows the level heard; a failed one keeps the level written.
--- Nothing is written again, unless presses or a new stream wait.
function MediaEngine:_confirmStreamLevel(dv, pct)
    self._device_set_pending, self._device_busy = nil, dv
    dv:read(function(level)
        if self._device_volume ~= dv or self._device_busy ~= dv then return end
        self._device_busy = nil
        if level and math.abs(level - pct) > 2 then pct = level end
        self._device_level = pct
        if self._device_stream_new or (self._device_step or 0) ~= 0 then
            return self:_driveDeviceVolume()
        end
        self:_reportVolume(pct, "set")
    end)
end

--- Stream volume: the level a new paplay stream starts at (PulseAudio's
--- linear scale, 65536 = 100 %), or nil to start at the server's default.
function MediaEngine:_pulseStartVolume()
    local dv, level = self._device_volume, self._device_level
    if self._volume_mode ~= "device" or not (dv and dv.mode == "input" and level) then return end
    return math.floor(clampPct(level) * 65536 / 100 + 0.5)
end

--- At a PulseAudio spawn: the device volume for this sink, kept across
--- restarts on the same sink. A new one reads the level (applying presses
--- and a write cut short meant for this sink) and starts watching.
function MediaEngine:_attachDeviceVolume(sink)
    if self._volume_mode == "gain" then return end
    self._volume_mode = "device"
    local dv = self._device_volume
    if dv and dv.sink == sink then
        -- Stream volume: the new stream starts at the server's default.
        if dv.mode == "input" then self._device_stream_new = true end
        if self._device_stream_new or self._device_set_pending or (self._device_step or 0) ~= 0 then
            self:_driveDeviceVolume()
        end
        return
    end
    self:closeDeviceVolume(true)
    if self._device_sink and self._device_sink ~= sink then
        -- Other headphones: what was meant for the last ones stays there.
        self._device_step, self._device_set_pending = nil, nil
    end
    if self._device_stream_sink ~= sink then self._device_stream_sink = nil end
    if self._device_set_pending and self._device_set_pending.sink ~= sink then
        self._device_set_pending = nil
    end
    self._device_sink = sink
    local ok, made = pcall(self._newDeviceVolume, self, sink)
    if not (ok and made) then
        logger.warn("MediaEngine: device volume unavailable:", made)
        self:_deviceVolumeFailed(false)
        return
    end
    dv = made
    self._device_volume = dv
    if self._device_volume_idle and dv.setIdle then dv:setIdle(true) end
    if self._device_stream_sink == sink and self._device_level then
        -- Stream volume before the sleep: it stays, and the new stream gets
        -- the level held (with the presses made meanwhile).
        dv.mode = "input"
        self._device_stream_new = true
        self:_driveDeviceVolume()
    else
        self:_readDeviceLevel(dv, true)
    end
    dv:watch(function(pct)
        if self._device_volume ~= dv or self._device_busy == dv then return end
        -- Something waits: apply it to a fresh read rather than show this.
        if self._device_set_pending or (self._device_step or 0) ~= 0 then
            return self:_driveDeviceVolume()
        end
        -- A headset with absolute volume answers our set with its own
        -- rounded level (39 for 40); taken as a change, it would hold the
        -- next step back.
        local level, at = self._device_level, self._device_set_at
        if level and at and math.abs(pct - level) <= 2 and time.now() - at < time.s(2) then return end
        self:_reportVolume(pct, "device")
    end)
end

--- Back to the decoder gain, at pct when given (the level just asked for).
function MediaEngine:_deviceVolumeFailed(apply, pct)
    logger.warn("MediaEngine: device volume failed; using the decoder gain")
    self._volume_mode = "gain"
    self._device_level = nil
    self:closeDeviceVolume()
    if pct then
        self._volume = pct / 100
        self:_reportVolume(pct, "gain")
    end
    if apply and self.is_playing and math.abs((self._volume or 1.0) - 1.0) >= 0.001 then
        self:_applyGainVolume()
    end
end

--- Narration paused (true) or playing again (false). Playing again applies
--- what waits (a write cut short while the headphones were gone).
function MediaEngine:setDeviceVolumeIdle(idle)
    self._device_volume_idle = idle and true or nil
    local dv = self._device_volume
    if not dv then return end
    if dv.setIdle then dv:setIdle(idle) end
    if not idle and (self._device_set_pending or (self._device_step or 0) ~= 0) then
        self:_driveDeviceVolume()
    end
end

--- keep_pending (sleep): presses and a write cut short wait for the sink.
function MediaEngine:closeDeviceVolume(keep_pending)
    local dv = self._device_volume
    self._device_volume, self._device_busy, self._device_stream_new = nil, nil, nil
    if not keep_pending then
        self._device_set_pending, self._device_step, self._device_shown, self._device_sink = nil, nil, nil, nil
        self._device_stream_sink = nil
    elseif dv and dv.mode == "input" then
        self._device_stream_sink = dv.sink
    end
    if keep_pending and self._device_set_pending then
        -- Cut short by sleep now: it waits for the next read on this sink.
        self._device_set_pending.lost = nil
    end
    if dv then pcall(dv.close, dv) end
end

-- ---------------------------------------------------------------------------
-- Chapter support (via m4bparser integration)
-- ---------------------------------------------------------------------------

function MediaEngine:setChapters(chapters)
    -- chapters: array of {title, start_time, end_time}
    self._chapters = chapters
end

function MediaEngine:getChapters()
    return self._chapters or {}
end

function MediaEngine:seekToChapter(index)
    local chapters = self._chapters
    if not chapters or not chapters[index] then return false end
    return self:seek(chapters[index].start_time, "absolute")
end

-- ---------------------------------------------------------------------------
-- Kobo PulseAudio worker record (startup cleanup after a crash)
-- ---------------------------------------------------------------------------
-- The worker runs in its own process group, so it outlives a killed KOReader
-- (E1). Each spawn records the group; the next start kills a group that is
-- still there and is not this process's own child.

MediaEngine.PULSE_WORKER_FILE = "/tmp/koreader-pulse-worker.pid"
MediaEngine.PULSE_TMP = "/tmp"
-- What every Pulse worker command contains (both players).
local PULSE_WORKER_MARK = "paplay --verbose --latency-msec=100"

function MediaEngine:_recordPulseWorker(pid)
    local f = io.open(MediaEngine.PULSE_WORKER_FILE, "w")
    if f then
        f:write(tostring(pid), "\n")
        f:close()
    end
end

function MediaEngine:_forgetPulseWorker()
    os.remove(MediaEngine.PULSE_WORKER_FILE)
end

--- Reads /proc/<pid>/<name> ("" when absent). Tests replace it.
function MediaEngine._readProc(pid, name)
    local f = io.open("/proc/" .. pid .. "/" .. name, "rb")
    if not f then return "" end
    local s = f:read("*a") or ""
    f:close()
    return s
end

--- Startup, once per process: kill the Pulse worker group a killed KOReader
--- left, and remove the live player's FIFOs and both players' logs.
function MediaEngine.cleanupPulseLeftovers()
    local file = MediaEngine.PULSE_WORKER_FILE
    local f = io.open(file, "r")
    local pid = f and tonumber(f:read("*l"))
    if f then f:close() end
    if pid and pid > 1 then
        local cmdline = MediaEngine._readProc(pid, "cmdline"):gsub("%z", " ")
        local ppid = tonumber(MediaEngine._readProc(pid, "stat"):match(".*%)%s+%S+%s+(%d+)"))
        local ok_own, own = pcall(function() return tonumber(ffi.C.getpid()) end)
        if cmdline:find(PULSE_WORKER_MARK, 1, true) and not (ok_own and ppid == own) then
            pcall(function() ffi.C.kill(-pid, 9) end)
            logger.warn("MediaEngine: startup cleanup killed the audio worker group", pid)
        end
    end
    os.remove(file)
    local dir = shellQuote(MediaEngine.PULSE_TMP)
    os.execute("rm -f " .. dir .. "/koreader-ffctl-* " .. dir .. "/koreader-ffmpeg-* "
        .. dir .. "/koreader-pulse-time-* " .. dir .. "/koreader-pulse-failure-* 2>/dev/null")
end

-- ---------------------------------------------------------------------------
-- Live speed (Kobo PulseAudio path; setting live_speed_player)
-- ---------------------------------------------------------------------------
-- One ffmpeg per stream reads commands from a control FIFO on its stdin. A
-- speed change while playing writes "Catempo -1 tempo <s>": ffmpeg switches
-- its single atempo filter where its decoder is when it takes the command,
-- so nothing restarts and nothing goes silent. Where that is, ffmpeg itself
-- reports: an ashowinfo probe just before atempo logs each frame's media
-- time, and the first frame logged after the command's reply is where the
-- new speed starts (the landing). The clock is piecewise (clockAt): each
-- landing adds a segment whose stream time follows exactly from the one
-- before. Until ffmpeg reports a landing the clock keeps the old speed, which
-- is still what plays. (Timed commands sent a fixed lead ahead were assumed
-- to land on time; on the Kobo with Bluetooth some landed seconds late and
-- the text ran ahead of the voice until the next stream.) Seeks, part
-- changes, pauses and sleep use standard playback. Every failure,
-- a landing never reported included, falls back to a restart, and a command
-- ffmpeg does not take turns live speed off until the book closes.
-- The design: workflow notes, live-speed-design.md.

-- About how far the decoder runs ahead of what is heard, in output seconds:
-- only to see whether a change would still land before the part ends.
local LIVE_LEAD_MS = 1500
local CONTROL_LOG_LIMIT = 64 * 1024
-- Playing seconds to wait for ffmpeg to report where a change landed. The
-- clock is right while it waits (the old speed still plays), so this only
-- bounds how long a lost report can go unnoticed.
local LANDING_WAIT_S = 10
-- Playing seconds from ffmpeg's reply to a speed change to the probe's next
-- frame line, normally the very next line of its log.
local PROBE_WAIT_S = 2

function MediaEngine:_liveSpeedEnabled()
    if self._live_speed_broken then return false end
    local plugin = self.plugin
    return (plugin and plugin.getSetting and plugin:getSetting("live_speed_player", false) == true) or false
end

function MediaEngine:_liveLeadSeconds()
    local plugin = self.plugin
    local ms = tonumber(plugin and plugin.getSetting and plugin:getSetting("live_speed_lead_ms", LIVE_LEAD_MS))
        or LIVE_LEAD_MS
    return math.max(300, math.min(5000, ms)) / 1000
end

function MediaEngine:_newPulseClock(path, offset)
    return {path = path, start = offset, last = offset, speed = self._playback_speed or 1}
end

--- Makes a PulseAudio clock piecewise, its file appended to (2>>).
function MediaEngine:_startLiveClock(clock)
    clock.segs = {{t = 0, p = clock.start, s = clock.speed}}
    clock.t = 0
    clock.append = true
    return clock
end

-- The control: a FIFO ffmpeg reads as stdin, and its stderr log, where it
-- prints a prompt for every command it reads and any refusal.
local SpeedControl = {}
SpeedControl.__index = SpeedControl
MediaEngine._SpeedControl = SpeedControl -- for tests

local function controlOpenFlags()
    -- O_RDWR | O_NONBLOCK | O_CLOEXEC: holding a read end means a write can
    -- never raise SIGPIPE; a full pipe fails the write instead of blocking.
    if ffi.os == "OSX" then return 0x2 + 0x4 + 0x1000000 end
    return 0x2 + 0x800 + 0x80000
end

--- Writes one command. what: a speed change's record (its landing is
--- reported), or a word for any other command; replies come in this order.
function SpeedControl:send(line, what)
    if not self.fd or self.fd < 0 then return false end
    local ok, n = pcall(function() return ffi.C.write(self.fd, line, #line) end)
    if not ok or tonumber(n) ~= #line then return false end
    self.sent = self.sent + 1
    self.due = self.due or {}
    self.due[#self.due + 1] = what or "other"
    return true
end

--- True while a reply or a landing is still to come: the log is kept whole.
function SpeedControl:pending()
    return (self.due ~= nil and #self.due > 0) or self.awaiting ~= nil
end

--- One line of the log: a prompt, a refusal, a reply, or a probe frame.
function SpeedControl:_line(line)
    if line:find("Enter command:", 1, true) then self.prompts = self.prompts + 1 end
    if line:find("Queuing command", 1, true) or line:find("Parse error", 1, true) then
        self.failed = "queue"
    end
    local ret = line:match("Command reply for stream %-?%d+: ret:(%-?%d+)")
    if ret then
        local what = self.due and table.remove(self.due, 1)
        if tonumber(ret) < 0 then
            self.failed = self.failed or "reply"
        elseif type(what) == "table" then
            self.awaiting = what
        end
    end
    -- The first frame atempo gets after a speed change's reply: the landing.
    local pts = self.awaiting and line:match("pts_time:(%-?[%d%.]+)")
    if pts then
        local rec = self.awaiting
        self.awaiting = nil
        rec.pts = tonumber(pts)
        self.landed = self.landed or {}
        self.landed[#self.landed + 1] = rec
    end
end

--- Reads new complete lines of the log: prompts, refusals, replies and,
--- after a speed change's reply, where it landed.
function SpeedControl:poll()
    local f = io.open(self.log, "rb")
    if not f then return end
    local size = f:seek("end") or 0
    if size < self.read_at then self.read_at = 0 end
    f:seek("set", self.read_at)
    local chunk = f:read("*a") or ""
    f:close()
    local cut = chunk:match(".*()\n")
    if cut then
        chunk = chunk:sub(1, cut)
        self.read_at = self.read_at + cut
        if self:pending() or chunk:find("Command reply", 1, true) then
            for line in chunk:gmatch("[^\n]*\n") do self:_line(line) end
        else
            -- Nothing awaited: the probe's frames only, read in one go.
            for _ in chunk:gmatch("Enter command:") do self.prompts = self.prompts + 1 end
            if chunk:find("Queuing command", 1, true) or chunk:find("Parse error", 1, true) then
                self.failed = "queue"
            end
        end
    end
    -- Emptied only between commands, so no reply or landing is lost; past
    -- four times the limit anyway (the wait for a landing then ends in a restart).
    if size > CONTROL_LOG_LIMIT and (not self:pending() or size > 4 * CONTROL_LOG_LIMIT) then
        local w = io.open(self.log, "w")
        if w then w:close() end
        self.read_at = 0
    end
end

--- Keeps the log small between commands too (decode errors on a damaged
--- file): past the limit, reads what is new as poll does and empties it.
function SpeedControl:trim()
    local f = io.open(self.log, "rb")
    if not f then return end
    local size = f:seek("end") or 0
    f:close()
    if size > CONTROL_LOG_LIMIT then self:poll() end
end

--- ffmpeg's own messages at the end of the control log (its stderr),
--- without the prompts and the successful replies; nil when there are none.
function SpeedControl:errors()
    local f = io.open(self.log, "rb")
    if not f then return nil end
    local size = f:seek("end") or 0
    f:seek("set", math.max(0, size - 2048))
    local tail = f:read("*a") or ""
    f:close()
    local keep = {}
    for line in tail:gmatch("[^\r\n]+") do
        if not line:find("^Enter command:") and not line:find("ret:0 res:", 1, true)
                and not line:find("pts_time:", 1, true) then
            keep[#keep + 1] = line
        end
    end
    return #keep > 0 and table.concat(keep, "\n") or nil
end

function SpeedControl:close()
    local ok, err = pcall(self.errors, self)
    if ok and err then logger.warn("MediaEngine: ffmpeg:", err) end
    if self.fd and self.fd >= 0 then pcall(function() ffi.C.close(self.fd) end) end
    self.fd = -1
    os.remove(self.path)
    os.remove(self.log)
end

--- The control FIFO for the stream of generation gen, or nil (F1: that
--- stream then uses standard playback).
function MediaEngine:_openSpeedControl(gen)
    local dir = MediaEngine.PULSE_TMP
    local path, log = dir .. "/koreader-ffctl-" .. gen, dir .. "/koreader-ffmpeg-" .. gen
    os.remove(path)
    os.remove(log)
    local ok, fd = pcall(function()
        if ffi.C.mkfifo(path, 384) ~= 0 then return -1 end -- 0600
        return ffi.C.open(path, controlOpenFlags())
    end)
    fd = ok and tonumber(fd) or -1
    if fd < 0 then
        os.remove(path)
        logger.warn("MediaEngine: live speed off for this stream: fifo", ok and "" or fd)
        return nil
    end
    return setmetatable({fd = fd, path = path, log = log, sent = 0, prompts = 0, read_at = 0}, SpeedControl)
end

function MediaEngine:_closeSpeedControl()
    local ctl = self._speed_ctl
    self._speed_ctl = nil
    if ctl then pcall(ctl.close, ctl) end
end

--- The live worker command. Every path is single-quoted (W1); exactly one
--- atempo, as a command reaches every filter of that name, with the
--- ashowinfo probe right before it (its frame lines, at info level, say where
--- each change lands); a volume filter only when the device volume is not in
--- use, so the fallback gain can change live too. Not while recording: the
--- WAV output has no volume filter and answers cvolume with an error, so the
--- gain restarts there.
function MediaEngine:_livePulseCommand(o)
    local filter = string.format("ashowinfo,atempo=%.4f", self._playback_speed or 1)
    if self._volume_mode ~= "device" then
        filter = filter .. string.format(",volume=%.3f", self:_decodeGain())
        o.ctl.has_volume = not o.wav_path
    end
    return table.concat{
        "(", shellQuote(o.ffmpeg), " -nostats -hide_banner -loglevel info -stats_period 0.1",
        o.offset > 0 and string.format(" -ss %.3f", o.offset) or "",
        " -i ", shellQuote(o.path), " -filter:a ", shellQuote(filter), " -ar 44100 -ac 2 -f s16le -",
        o.wav_path and (" -f wav " .. shellQuote(o.wav_path)) or "",
        " 0<>", shellQuote(o.ctl.path), " 2>>", shellQuote(o.ctl.log),
        " || echo decoder > ", shellQuote(o.error_file), ")",
        " | (LC_ALL=C /usr/bin/", PULSE_WORKER_MARK, " --server=unix:/run/pulse/native",
        " --device=", shellQuote(o.sink), " --raw --format=s16le --rate=44100 --channels=2",
        " 2>>", shellQuote(o.clock), " || echo headphones > ", shellQuote(o.error_file), ")",
    }
end

--- A playing stream's speed change, in place. Returns false when this
--- change must restart instead (paused, no control, a failed write).
function MediaEngine:_liveSpeedChange(speed)
    local ctl, clock = self._speed_ctl, self._pulse_clock
    if not (ctl and not ctl.broken and clock and clock.segs) then return false end
    if not self.is_playing or self.is_paused or self._waiting_for_bt then return false end
    if self._pulse_worker and not pulseWorkerRunning(self._pulse_worker) then return false end
    pulsePosition(clock, self.current_duration)
    self:_applyLiveLandings()
    -- About where the decoder is now: a change that would land after the
    -- part's end waits for the next part, which starts at the new speed.
    local soon = clockAt(clock, clock.t + self:_liveLeadSeconds())
    local dur = tonumber(self.current_duration) or 0
    if dur > 0 and soon >= dur - 0.3 then
        logger.warn("MediaEngine: live speed: this part ends first; the next starts at", speed)
        return true
    end
    -- Applied where ffmpeg's decoder is when it takes it; the clock follows
    -- once ffmpeg reports that point (_applyLiveLandings).
    local rec = {speed = speed, n = ctl.sent + 1}
    if not ctl:send(string.format("Catempo -1 tempo %.4f\n", speed), rec) then
        ctl.broken = true -- F2: restart now, and for later changes on this stream
        logger.warn("MediaEngine: live speed: control write failed; restarting")
        return false
    end
    ctl.waiting = (ctl.waiting or 0) + 1
    logger.warn("MediaEngine: live speed", speed, "sent at", clockAt(clock, clock.t), "stream time", clock.t)
    self:_watchSpeedControl()
    return true
end

--- Moves the clock onto the landings ffmpeg reported: each speed change
--- starts at the media time of the first frame atempo took after it. A
--- landing at or before the last boundary (two changes taken together)
--- only changes that boundary's speed.
function MediaEngine:_applyLiveLandings()
    local ctl, clock = self._speed_ctl, self._pulse_clock
    if not (ctl and clock and clock.segs) then return end
    pcall(ctl.poll, ctl)
    local landed = ctl.landed
    if not (landed and #landed > 0) then return end
    ctl.landed = {}
    local segs = clock.segs
    for _, rec in ipairs(landed) do
        ctl.waiting = math.max(0, (ctl.waiting or 1) - 1)
        local last = segs[#segs]
        local p = clock.start + (tonumber(rec.pts) or 0)
        -- A landing far past anything decoded is not a media time this
        -- clock can use (a different timestamp origin): restart instead.
        local heard = clockAt(clock, clock.t or 0)
        if p > heard + 60 * math.max(1, last.s, rec.speed) then
            if not self._live_failing then
                self:_liveSpeedFailed(string.format("landing %.3f out of range at %.3f", p, heard))
            end
            return
        end
        if p <= last.p + 0.001 then
            last.s, last.n = rec.speed, rec.n
        else
            segs[#segs + 1] = {t = last.t + (p - last.p) / last.s, p = p, s = rec.speed, n = rec.n}
        end
        logger.warn("MediaEngine: live speed", rec.speed, "landed at", p, "stream time", segs[#segs].t)
    end
end

--- True when the fallback gain can change live now (no restart).
function MediaEngine:_gainIsLive()
    local ctl = self._speed_ctl
    return (ctl and ctl.has_volume and not ctl.broken and self.is_playing and not self.is_paused) and true or false
end

--- The fallback gain, changed live while playing (volume-design fallback 3).
function MediaEngine:_liveGainChange()
    local ctl = self._speed_ctl
    if not self:_gainIsLive() then return false end
    if not ctl:send(string.format("cvolume -1 volume %.3f\n", self:_decodeGain()), "volume") then
        ctl.broken = true
        return false
    end
    self:_watchSpeedControl()
    return true
end

--- Checks that ffmpeg reads every command (F3) and takes it (F4): its log
--- must show a prompt per command within 1 s of playing time. Each speed
--- change must also be reported as landed (L) within LANDING_WAIT_S of
--- playing time; meanwhile the clock is moved onto every landing reported.
function MediaEngine:_watchSpeedControl()
    local ctl = self._speed_ctl
    if not ctl or ctl.watching then return end
    ctl.watching = true
    local seen, waited, settled = ctl.sent, 0, false
    local landing_wait, probe_wait = 0, 0
    local function tick()
        if self._speed_ctl ~= ctl or ctl.broken then return end
        if ctl.sent ~= seen then seen, waited, settled = ctl.sent, 0, false end
        local playing = self.is_playing and not self.is_paused
        if playing then waited = waited + 0.25 end
        local before = ctl.waiting or 0
        self:_applyLiveLandings()
        if self._speed_ctl ~= ctl or ctl.broken then return end
        if ctl.failed then return self:_liveSpeedFailed("ffmpeg refused a command") end
        local left = ctl.waiting or 0
        if left < before then landing_wait, probe_wait = 0, 0 end
        if left > 0 and playing then
            landing_wait = landing_wait + 0.25
            -- ffmpeg took the change (its reply came) but the probe shows no
            -- frame after it: the landing is unknown, so stop guessing soon.
            if ctl.awaiting then probe_wait = probe_wait + 0.25 else probe_wait = 0 end
            if landing_wait >= LANDING_WAIT_S or probe_wait >= PROBE_WAIT_S then
                local clock = self._pulse_clock
                local dur = tonumber(self.current_duration) or 0
                if clock and dur > 0 and clockAt(clock, clock.t or 0) >= dur - 3 then
                    -- The part ends first; the next one starts at the new speed.
                    ctl.watching = false
                    return
                end
                return self:_liveSpeedFailed("ffmpeg did not report where a speed change landed")
            end
        end
        if ctl.prompts >= ctl.sent and left == 0 then
            -- One more look for a refusal printed after the prompt.
            if settled then
                ctl.confirmed = seen
                ctl.watching = false
                return
            end
            settled = true
        elseif ctl.prompts < ctl.sent and waited >= 1.0 then
            return self:_liveSpeedFailed("ffmpeg reads no commands")
        end
        UIManager:scheduleIn(0.25, tick)
    end
    UIManager:scheduleIn(0.25, tick)
end

--- Live speed is off until the book closes. Keeps the landings ffmpeg
--- reported, then restarts where the listener is, at the speed asked for.
function MediaEngine:_liveSpeedFailed(reason)
    local ctl, clock = self._speed_ctl, self._pulse_clock
    logger.warn("MediaEngine: live speed off until the book closes:", reason)
    self._live_speed_broken = true
    if ctl and not self._live_failing then
        self._live_failing = true
        pcall(self._applyLiveLandings, self)
        self._live_failing = nil
    end
    if ctl then ctl.broken = true end
    if not (clock and clock.segs) then return end
    local pos = math.min(clockAt(clock, clock.t), tonumber(self.current_duration) or math.huge)
    clock.last = pos
    if self.is_playing then
        if self.is_paused then self._paused_position = pos end
        self:seek(pos, "absolute", true)
    end
end

return MediaEngine
