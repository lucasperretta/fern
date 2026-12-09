local root = assert(arg[1])
local tick, events, route, powered, power_ok, supported, connected, visible
local UI = {
    show = function(_, widget) visible = widget; events[#events + 1] = widget.text end,
    close = function(_, widget)
        visible = nil
        events[#events + 1] = "close " .. widget.text
        if widget.dismiss_callback then widget.dismiss_callback() end
    end,
    tickAfterNext = function(_, job) assert(not tick); tick = job end,
}
local message = { new = function(_, options) return options end }
local btui = { showPlaybackDevicePicker = function(_, callback, opts)
    connected = callback
    -- A radio power failure opens the picker in its power state, without a queued sentence.
    events[#events + 1] = opts and opts.initial == "power" and "picker power: " .. opts.failure or "picker"
end }
package.loaded["ui/widget/container/widgetcontainer"] = { extend = function(_, data) return data end }
package.loaded.logger = { warn = function() end }
package.loaded.audiobook_gettext = function(s) return s end
local app = dofile(root .. "/main.lua")
local upvalues = {UIManager = UI, InfoMessage = message, BtUI = btui}
for i = 1, 20 do
    local name = debug.getupvalue(app._startReaderAudiobook, i)
    if upvalues[name] then debug.setupvalue(app._startReaderAudiobook, i, upvalues[name]) end
end
local radio = {
    supportsAutoReadAlongBluetooth = function() return supported end,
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

local function setup()
    tick, events, route, powered, power_ok, supported, connected, visible = nil, {}, true, true, true, true, nil, nil
    return setmetatable({
        ui = {document = {}},
        bt_manager = radio,
        getSetting = function() end,
    }, {__index = app})
end
local function step()
    local run = assert(tick)
    tick = nil
    run()
end
local function launch(self)
    self:_startReaderAudiobook(function() events[#events + 1] = "play" end)
end
local function check(...)
    assert(table.concat(events, "|") == table.concat({...}, "|"), table.concat(events, "|"))
end

local self = setup()
launch(self)
launch(self)
check("Loading audiobook…")
step()
check("Loading audiobook…", "probe route", "play", "close Loading audiobook…")

self = setup()
route = false
launch(self)
step()
check("Loading audiobook…", "probe route", "close Loading audiobook…", "picker")

self = setup()
route, powered = false, false
launch(self)
step()
check("Loading audiobook…", "probe route", "power on")
step()
check("Loading audiobook…", "probe route", "power on", "close Loading audiobook…", "picker")

self = setup()
route, powered, power_ok = false, false, false
launch(self)
step()
step()
check("Loading audiobook…", "probe route", "power on", "close Loading audiobook…",
    "picker power: Could not turn Bluetooth on. Check Bluetooth on Kobo Home and try again.")
assert(connected == nil, "power failure must not queue the sentence")

self = setup()
launch(self)
self.ui.document = {}
step()
check("Loading audiobook…", "close Loading audiobook…")

self = setup()
launch(self)
self:_closeAudiobookStartNotice()
step()
check("Loading audiobook…", "close Loading audiobook…")

self = setup()
supported = false
launch(self)
check("play")

local function requestSentence(self, sentence)
    self:_startReaderAudiobook(function() events[#events + 1] = sentence end, true)
end
self = setup()
route = false
requestSentence(self, "tapped sentence")
step()
assert(connected)
check("Loading audiobook…", "probe route", "close Loading audiobook…", "picker")
route = true
assert(connected())
assert(not connected(), "a duplicate success must not play again")
step()
assert(events[#events - 1] == "tapped sentence")

self = setup()
route = false
requestSentence(self, "old sentence")
step()
local old = connected
requestSentence(self, "new sentence")
step()
route = true
assert(not old())
assert(connected())
step()
assert(events[#events - 1] == "new sentence")

for _, invalidate in ipairs({
    function(app) app.ui.document = {} end,
    function(app) app._bt_suspended = true end,
    function(app) app:stopReadAlong() end,
    function(app) app:_cancelOverlayLoad("stopped") end,
}) do
    self = setup()
    route = false
    requestSentence(self, "stale sentence")
    step()
    invalidate(self)
    route = true
    assert(not connected() and not tick)
end

print("Reader startup waits for the audio route, resumes the exact queued tap once, and ignores stale requests.")

self = setup()
route, powered = false, false
launch(self)
self:holdReadAlongBluetooth(true)
step()
check("Loading audiobook…", "close Loading audiobook…")

-- A fresh manual Play can turn the radio back on. Dismissing its notice
-- while the adapter starts cancels the pending playback and picker.
self = setup()
route, powered = false, false
launch(self)
step()
assert(visible.dismissable)
UI:close(visible)
step()
check("Loading audiobook…", "probe route", "power on", "close Loading audiobook…")

self = setup()
self.ui.document, self.media_sync = nil, {}
route, powered = false, false
self._startAudioFile = function(_, path, files, position)
    assert(path == "track.m4b" and files[1] == path and position == 26)
    events[#events + 1] = "play file"
end
self:_doPlayAudioFile("track.m4b", {"track.m4b"}, 26)
step()
step()
assert(connected)
route = true
assert(connected("12:34:56:78:9A:BC"))
step()
assert(events[#events - 1] == "play file")
print("Newer manual Off cancels queued Play. Cold Play can be dismissed, and standalone Play enables audio on demand.")
