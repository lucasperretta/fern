-- LuaJIT on macOS or Linux; pass an empty temporary directory in arg[1].
-- Uses two real processes that hold files and increment counters until paused or killed.
local ffi = require('ffi')
local dir = assert(arg[1], 'pass a temporary directory')
local root = arg[2] ~= "fixture" and arg[2] or assert(arg[0]:match('^(.*)/tests/'))
local noop = function() end
ffi.cdef[[int fork(void); int getpid(void); int setpgid(int,int); int kill(int,int);
typedef void (*term_handler)(int); term_handler signal(int, term_handler);
int open(const char*,int,...); int close(int); int flock(int,int); int waitpid(int,int*,int); int usleep(unsigned int); int execl(const char*, const char*, ...); void _exit(int);]]
local C = ffi.C
if arg[2] == 'fixture' then
    -- Like an audio client with a graceful quit handler, act on TERM in user space.
    C.signal(15, C._exit)
    local path=dir..'/'..assert(arg[3])
    local beat=assert(io.open(path, 'w'))
    local lock=C.open(path,2);assert(lock>=0 and C.flock(lock,2)==0)
    local count=0
    while true do
        count=count+1;beat:seek('set');beat:write(string.format('%010d\n',count));beat:flush();C.usleep(10000)
    end
end
local signals = { [19] = ffi.os == 'OSX' and 17 or 19, [18] = ffi.os == 'OSX' and 19 or 18 }
local calls = 0
local scopedC = setmetatable({WNOHANG=1, EINTR=4, kill=function(pid, sig)
    calls = calls + 1
    return C.kill(pid, signals[sig] or sig)
end}, {__index = C})
package.loaded.ffi = setmetatable({C=scopedC},{__index=ffi})
local timers={}
package.loaded['ui/uimanager']={getTime=function() return 1 end,unschedule=noop,
    scheduleIn=function(_,delay,fn) timers[#timers+1]={delay,fn}; return fn end}
package.loaded['ui/time']={to_ms=function(v) return v*1000 end}
package.loaded['logger']=setmetatable({}, {__index=function() return noop end})
package.loaded['device']={}
for _,k in ipairs({'ui/event','ui/geometry','ui/widget/infomessage'}) do package.loaded[k]={} end
package.loaded['ui/widget/container/widgetcontainer']={extend=function(_,t) return t end}
package.loaded['audiobook_gettext']=function(s) return s end
package.loaded['ffi/util']={runInSubProcess=function(fn)
    local pid=C.fork(); assert(pid>=0)
    if pid==0 then C.setpgid(0,0); fn(); C._exit(0) end
    return tonumber(pid)
end}
local original_dofile=dofile
dofile=function(path)
    if path:match('/utils.lua$') then return {} end
    local module=original_dofile(path)
    -- Keep the device volume's pactl output files in this test's directory.
    if path:match('/devicevolume.lua$') then module.TMP=dir end
    -- And the audio worker record (startup cleanup) and live-speed files.
    if path:match('/mediaengine.lua$') then
        module.PULSE_WORKER_FILE=dir..'/koreader-pulse-worker.pid'; module.PULSE_TMP=dir
    end
    return module
end
local Engine=dofile(root..'/mediaengine.lua')
local Sync=dofile(root..'/mediasync.lua')
local Plugin=dofile(root..'/main.lua')
local function newSession()
    local engine=Engine:new{}
    engine.backend=engine.BACKENDS.FFMPEG_PIPE
    engine._isKindle=function() return false end
    engine._kindleNeedsPipelineRestartOnResume=engine._isKindle
    engine._cleanupIpc=noop
    engine.getPosition=function() return 2 end
    local sync=setmetatable({ state=Sync.STATE.PAUSED, _chain_generation=0,
        media_engine=engine },{__index=Sync})
    local plugin=setmetatable({_init_ok=true,media_sync=sync},{__index=Plugin})
    sync.plugin=plugin
    return engine,plugin
end
local function quote(s) return "'"..s:gsub("'","'\\''").."'" end
local function stage(label)
    return quote(arg[-1])..' '..quote(arg[0])..' '..quote(dir)..' fixture '..quote(label)
end
local function heartbeat(label)
    local f=io.open(dir..'/'..label)
    if f then local counter=tonumber(f:read('*l'));f:close();return counter end
end
local function ready(label)
    for _=1,150 do if heartbeat(label) then return end;C.usleep(10000) end
    error('fixture did not start: '..label)
end
local function unlocked(label)
    local fd=C.open(dir..'/'..label,2);assert(fd>=0)
    local got=C.flock(fd,2+4)==0;C.close(fd);return got
end
local function released(label)
    for _=1,100 do if unlocked(label) then return end;C.usleep(10000) end
    error('worker still holds '..label)
end
local function collected(pid)
    for _=1,100 do if C.waitpid(pid,nil,1)~=0 then return end;C.usleep(10000) end
    error('worker shell still alive')
end
local function closeTest(hook, label)
    local m,p=newSession(); m.is_playing=true
    local uid=label..'-unrelated';local bystander=package.loaded['ffi/util'].runInSubProcess(function() C.execl('/bin/sh','sh','-c','exec '..stage(uid),nil);C._exit(127) end)
    ready(uid)
    local ok, failure=pcall(function()
        local left,right=label..'-decode',label..'-play'
        assert(m:_spawnPulseWorker(stage(left)..' | '..stage(right),m.play_generation))
        local leader=m.audio_pid;ready(left);ready(right)
        assert(not unlocked(left) and not unlocked(right))
        m:pause();C.usleep(30000);local a,b=heartbeat(left),heartbeat(right);C.usleep(60000)
        assert(heartbeat(left)==a and heartbeat(right)==b,'worker pair did not pause')
        m:resume();C.usleep(60000)
        assert(heartbeat(left)>a and heartbeat(right)>b,'worker pair did not resume')
        m:pause()
        p[hook](p)
        if hook=='onCloseWidget' then
            timers={} -- The real whole-app exit drops every queued timer.
            released(left);released(right);collected(leader)
        else
            released(left);released(right)
            for _=1,100 do
                local pending=timers;timers={}
                for _,timer in ipairs(pending) do timer[2]() end
                if #timers==0 then break end
                C.usleep(10000)
            end
            assert(C.waitpid(leader,nil,1)==-1,'book close left a zombie in KOReader')
        end
        assert(not unlocked(uid),'unrelated worker died')
        local old_calls=calls; p[hook](p);assert(calls==old_calls,'duplicate close signaled a PID')
    end)
    if m._pulse_worker then m:stop() end
    C.kill(bystander,9);C.waitpid(bystander,nil,0)
    assert(ok,failure)
end
closeTest('onCloseDocument','exit');closeTest('onCloseWidget','widget')
-- A manually paused player can enter suspend with both Pulse children
-- stopped. Suspend must release them even when MediaSync:pause is a no-op.
local dev = package.loaded.device
dev.isAndroid = function() return false end
for i = 1, 30 do
    if debug.getupvalue(Plugin.onSuspend, i) == "Device" then
        debug.setupvalue(Plugin.onSuspend, i, dev)
        break
    end
end
local paused, sleeping = newSession()
paused.getPosition = nil
paused.is_playing = true
paused._pulse_clock = {path = dir .. "/sleep-clock", start = 20, last = 20, speed = 1.5}
local clock = assert(io.open(paused._pulse_clock.path, "w"))
clock:write("Time: 4.000 sec;")
clock:close()
assert(paused:_spawnPulseWorker(stage("sleep-decode") .. " | " .. stage("sleep-play"), paused.play_generation))
local sleep_pid = paused.audio_pid
ready("sleep-decode"); ready("sleep-play")
paused:pause()
local complete, fail = function() end, function() end
paused._on_complete, paused._on_fail = complete, fail
sleeping:onSuspend()
assert(sleeping._paused_by_suspend and not sleeping._media_was_playing)
assert(paused.is_paused and paused:getPosition() == 26 and not paused._pulse_clock)
assert(not paused.audio_pid and not paused._pulse_worker)
released("sleep-decode"); released("sleep-play"); collected(sleep_pid)
local sync = sleeping.media_sync
local published, picker
sleeping.getSetting = function() return "12:34:56:78:9A:BC" end
sleeping._startReaderAudiobook = function(_, cb, resume_after_connect) assert(resume_after_connect); picker = cb end
local sink
sleeping.bt_manager = {
    supportsAutoReadAlongBluetooth = function() return true end,
    readAlongPulseSink = function() return sink end,
}
sync._publishPlayState = function(_, playing) published = playing end
sync._startSyncLoop = noop
sync._startPositionPoller = noop
paused.play = function(m, on_complete, on_fail)
    assert(m._seek_offset == 26 and on_complete == complete and on_fail == fail)
    m.is_paused = false
    return true
end
sync:resume(true)
assert(sync:isPaused() and not published and not picker, "wake must stay quiet when there is no route")
sync:resume()
assert(sync:isPaused() and not published and picker, "manual resume waits for the picker")
sink = "bluez_sink.12_34_56_78_9A_BC.a2dp_sink"
picker()
assert(sync:isPlaying() and published and not paused.is_paused)
print("Suspend releases a stopped Pulse group and explicit resume restarts at the frozen clock mark.")

-- Lose the route after MediaSync's preflight and exercise the real engine
-- resume path. The normal failure callback would stop and clear MediaSync.
dev.isKobo = function() return true end
local retry, player = newSession()
local retry_sync = player.media_sync
retry.getPosition = nil
retry.plugin = player
retry.is_playing, retry.is_paused, retry._pulse_seek_paused = true, true, true
retry._paused_position, retry._seek_offset = 26, 26
retry.current_path, retry.backend_cmd = "test.m4b", "fake-ffmpeg"
retry.commandExists = function() return false end
local probes, always_ready, spawned, failures = 0, false, 0, 0
local retry_picker
retry._on_complete = complete
local on_fail = function(reason)
    failures = failures + 1
    retry_sync:_onPlaybackFail(retry_sync._chain_generation, reason)
end
retry._on_fail = on_fail
player.getSetting = sleeping.getSetting
player._startReaderAudiobook = function(_, callback) retry_picker = callback end
player.bt_manager = {
    supportsAutoReadAlongBluetooth = function() return true end,
    hasNativePulse = function() return true end,
    readAlongPulseSink = function()
        probes = probes + 1
        if always_ready or probes == 1 then return sink end
    end,
}
retry_sync._publishPlayState = noop
retry_sync._startSyncLoop = noop
retry_sync._startPositionPoller = noop
retry._spawnPulseWorker = function(_, command)
    assert(command:find("-ss 26.000", 1, true) and command:find(sink, 1, true))
    spawned = spawned + 1
    return true
end
for _, automatic in ipairs({true, false}) do
    probes = 0
    retry_sync:resume(automatic)
    assert(retry_sync:isPaused() and retry.is_paused and retry._pulse_seek_paused)
    assert(retry:getPosition() == 26 and retry._on_fail == on_fail and retry._on_complete == complete)
    assert(probes == 2 and failures == 0 and spawned == 0)
    assert((retry_picker == nil) == automatic)
end
always_ready, probes = true, 0
retry_picker()
assert(retry_sync:isPlaying() and not retry.is_paused and not retry._pulse_seek_paused)
assert(probes == 2 and spawned == 1 and failures == 0)
retry:stop()
print("Route loss between preflight and restart preserves the paused session and retries from the same mark.")

local m,p=newSession();assert(m:_spawnPulseWorker('sleep 60 | sleep 60',m.play_generation));local pid=m.audio_pid
p:onCloseDocument();timers={};collected(pid)
local exited=newSession();assert(exited:_spawnPulseWorker('exit 0',exited.play_generation));local old=exited.audio_pid
C.waitpid(old,nil,0);local before=calls;exited:stop();assert(calls==before,'unowned PID was signaled')
local function testEndOfStream(command, expected_failure)
    timers={}
    local engine=newSession()
    engine.is_playing=true
    local completed,failed=0,nil
    engine._on_complete=function() completed=completed+1 end
    engine._on_fail=function(message) failed=message end
    assert(engine:_spawnPulseWorker(command,engine.play_generation))
    local pid=engine.audio_pid
    for _=1,100 do
        local pending=timers
        timers={}
        for _,timer in ipairs(pending) do timer[2]() end
        if completed > 0 or failed then break end
        C.usleep(10000)
    end
    if expected_failure then
        assert(completed==0 and failed and failed:find(expected_failure,1,true),'failed worker advanced the book')
    else
        assert(completed==1 and not failed,'natural completion failed')
    end
    assert(not engine.audio_pid and not engine._pulse_worker)
    assert(C.waitpid(pid,nil,1)==-1,'completion left a zombie')
end

testEndOfStream('exit 0')
testEndOfStream('exit 126','could not start audio worker')
testEndOfStream('exit 127','could not start audio worker')
testEndOfStream('exit 1','audio worker exited unexpectedly')
print('natural completion, startup failure and child collection passed')
print('paused book-close and widget exit, resume, early exit, duplicate close, child ownership and unrelated process passed')
