local noop=function() end
package.loaded.device={}
package.loaded["ui/uimanager"]={getTime=function() return 10 end,scheduleIn=noop}
package.loaded.logger=setmetatable({}, {__index=function() return noop end})
package.loaded["ui/time"]={to_ms=function(x) return x*1000 end}
package.loaded.audiobook_gettext=function(x)return x end
package.loaded.ffi={C={kill=noop},cdef=noop}
local orig=dofile
dofile=function(path) if path:match('/utils.lua$') then return {} end return orig(path) end
local M=dofile(assert(arg[2], 'expected patched mediaengine.lua path'))
local m=M:new{}
m.backend=m.BACKENDS.FFMPEG_PIPE
m._isKindle=function()return false end
m._kindleNeedsPipelineRestartOnResume=m._isKindle
m._cleanupIpc=noop
local path=assert(arg[1])
local function feed(data)
 local f=assert(io.open(path,'a'));f:write(data);f:close()
end
m._pulse_clock={path=path,start=20,last=20,speed=1.5}
m._seek_offset=20;m.current_duration=90;m.is_playing=true
assert(m:getPosition()==20)
feed('Time: 0.400 sec; Latency: 800000 usec.\rTime: 2.000 sec; Latency: 250000 usec.\r')
assert(m:getPosition()==23)
m:pause();feed('Time: 2.400 sec; Latency: 0 usec.\r')
assert(m:getPosition()==23)
m:resume();assert(math.abs(m:getPosition()-23.6)<0.001)
m:pause();m:resume();assert(math.abs(m:getPosition()-23.6)<0.001)
m:pause();assert(m:seek(40,'absolute'));assert(m:getPosition()==40)
m.play=function(self) assert(self._seek_offset==40); self.restarted=true end; m:resume();assert(m.restarted);print("startup, buffered pause, repeated resume, speed and paused seek passed")
