-- "Loading audiobook…" belongs to the first start of a reading session only.
-- Re-positioning (double tap / play from here) while this book's session is
-- playing or paused re-probes the route silently.
local root = assert(arg[1])
local tick, events, route, powered, power_ok, connected
local UI = {
    show = function(_, widget) events[#events + 1] = widget.text end,
    close = function(_, widget)
        events[#events + 1] = "close " .. widget.text
        if widget.dismiss_callback then widget.dismiss_callback() end
    end,
    tickAfterNext = function(_, job) assert(not tick); tick = job end,
}
local message = { new = function(_, options) return options end }
local btui = { showPlaybackDevicePicker = function(_, callback)
    connected = callback
    events[#events + 1] = "picker"
end }
package.loaded["ui/widget/container/widgetcontainer"] = { extend = function(_, data) return data end }
package.loaded.logger = { warn = function() end }
package.loaded.audiobook_gettext = function(s) return s end
local app = dofile(root .. "/main.lua")
local upvalues = {UIManager = UI, InfoMessage = message, BtUI = btui}
for _, fn in ipairs({app._startReaderAudiobook, app._closeAudiobookStartNotice}) do
    for i = 1, 30 do
        local name = debug.getupvalue(fn, i)
        if upvalues[name] then debug.setupvalue(fn, i, upvalues[name]) end
    end
end
local radio = {
    supportsAutoReadAlongBluetooth = function() return true end,
    readAlongPulseSink = function()
        events[#events + 1] = "probe route"
        return route
    end,
    isPowered = function() return powered end,
    cancelReadAlongBluetooth = function() end,
    powerOnReadAlong = function(_, active, done)
        events[#events + 1] = "power on"
        UI:tickAfterNext(function() if active() then done(power_ok) end end)
    end,
}
local STATE = { STOPPED = 0, PLAYING = 1, PAUSED = 2 }

local function setup(state)
    tick, events, route, powered, power_ok, connected = nil, {}, true, true, true, nil
    local ms = { STATE = STATE, state = state or STATE.STOPPED, overlay_mode = true,
        media_engine = { current_path = "/book/audio/part1.mp3" } }
    return setmetatable({
        ui = { document = { file = "/books/a.epub" } },
        bt_manager = radio,
        media_sync = ms,
        _smil_doc_path = "/books/a.epub",
        getSetting = function() end,
    }, {__index = app})
end
local function step()
    local run = assert(tick)
    tick = nil
    run()
end
local function tapSentence(self, name)
    self:_startReaderAudiobook(function() events[#events + 1] = name or "play" end, true)
end
local function check(...)
    local got, want = table.concat(events, "|"), table.concat({...}, "|")
    assert(got == want, "\n got: " .. got .. "\nwant: " .. want)
end

-- First start of the session (nothing playing yet; also an armed restore).
local self = setup(STATE.STOPPED)
tapSentence(self)
step()
check("Loading audiobook…", "probe route", "play", "close Loading audiobook…")
assert(self._audiobook_start_notice == nil)

-- Re-position while playing: no notice, no close, nothing painted.
self = setup(STATE.PLAYING)
tapSentence(self)
check()
tapSentence(self, "ignored")   -- same-tick duplicate stays guarded
step()
check("probe route", "play")
assert(self._audiobook_start_notice == nil, "quiet start must not leave a token behind")
tapSentence(self, "next")      -- and the next tap goes through
step()
check("probe route", "play", "probe route", "next")

-- Re-position while paused: same as playing.
self = setup(STATE.PAUSED)
tapSentence(self)
step()
check("probe route", "play")

-- Headphones gone mid-session: straight to the picker, no notice flash;
-- the queued sentence still plays once the route comes back.
self = setup(STATE.PAUSED)
route = false
tapSentence(self, "queued")
step()
check("probe route", "picker")
route = true
assert(connected("AA:BB"))
step()
check("probe route", "picker", "probe route", "queued")

-- Radio off mid-session is a genuine wait: the notice appears for it and
-- paints before the first (blocking) power-on step.
self = setup(STATE.PLAYING)
route, powered = false, false
tapSentence(self)
step()
check("probe route", "Loading audiobook…")
step()
check("probe route", "Loading audiobook…", "power on")
step()
check("probe route", "Loading audiobook…", "power on", "close Loading audiobook…", "picker")
assert(self._audiobook_start_notice == nil)

-- The deferred power-on is still guarded: a book change in between drops it.
self = setup(STATE.PLAYING)
route, powered = false, false
tapSentence(self)
step()
self.ui.document = { file = "/books/b.epub" }
step()
check("probe route", "Loading audiobook…", "close Loading audiobook…")
assert(self._audiobook_start_notice == nil)

-- A quiet start is invalidated by a book change like a loud one.
self = setup(STATE.PLAYING)
tapSentence(self)
self.ui.document = { file = "/books/b.epub" }
step()
check()
assert(self._audiobook_start_notice == nil)

-- After a hard stop the notice is back.
self = setup(STATE.PLAYING)
self.media_sync.state = STATE.STOPPED
tapSentence(self)
step()
check("Loading audiobook…", "probe route", "play", "close Loading audiobook…")

-- After a book change (session for another book still referenced) it shows.
self = setup(STATE.PLAYING)
self.ui.document = { file = "/books/b.epub" }
tapSentence(self)
step()
check("Loading audiobook…", "probe route", "play", "close Loading audiobook…")

-- Not a read-along session (plain audio file) keeps the notice.
self = setup(STATE.PLAYING)
self.media_sync.overlay_mode = false
tapSentence(self)
step()
check("Loading audiobook…", "probe route", "play", "close Loading audiobook…")

-- A different plain audio file started during a live read-along session is a real load.
self = setup(STATE.PLAYING)
self:_startReaderAudiobook(function() events[#events + 1] = "play file" end, true, nil, true)
step()
check("Loading audiobook…", "probe route", "play file", "close Loading audiobook…")

-- A route probe that throws must not strand the quiet token: the next tap still plays.
self = setup(STATE.PLAYING)
local probe = radio.readAlongPulseSink
radio.readAlongPulseSink = function() error("dbus gone") end
tapSentence(self)
step()
radio.readAlongPulseSink = probe
assert(self._audiobook_start_notice == nil, "a failing probe must clear the quiet token")
events = {}
tapSentence(self, "after error")
step()
check("probe route", "after error")

print("Loading notice shows on first start, hard stop, book change and radio power-on; re-position mid-session stays quiet.")
