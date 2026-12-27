-- run-host:
-- covers: forks/audiobook.koplugin/btui.lua forks/audiobook.koplugin/btnames.lua
-- tier: reproduction
-- BlueZ answered, and the plugin takes it for no answer.
-- FAULT: runInBackground (btui.lua) wants "status=<n>" to be the very last line of the output. When the query is over,
-- the plugin's own shell kills its process group. In rare cases a shell whose `sleep` went first still writes
-- "sh: line 1: 4242 Killed: 9   sleep 7" after the status. Then the exit status is lost: a speaker that is connected
-- counts as one without an answer.
-- ONCE FIXED: this passes. Then it belongs in forks/audiobook.koplugin/tests/kobo-output-loss.lua, where the real query
-- is asked again for such a line (askAnswered); that can go with it.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "..") .. "/support/fern.lua")
local eq = T.eq
T.koreader()
T.module("audiobook_gettext", function(text) return text end)
T.use("widgets").plain("ui/widget/infomessage")
local BtUI = dofile(T.plugin() .. "/btui.lua")

-- The output of the background session, instead of a real one.
local output
T.upvalue(BtUI.runInBackground, "backgroundSession", function(_, _, done)
    done(output)
    return function() end
end)
local plugin = { bt_manager = { getStackType = function() return "bluez" end } }
local function ask(text)
    output = text
    local answer = "none"
    BtUI.queryDeviceProperty(plugin, "AA:00:00:00:00:01", "Connected", function(up) answer = up end)
    return answer
end

local connected = "method return\n   variant       boolean true\n\nstatus=0\n"
eq(ask(connected), true, "the answer alone")
eq(ask("Error org.freedesktop.DBus.Error.NoReply\n\nstatus=1\n"), nil, "an error is no answer")
eq(ask(connected .. "sh: line 1:  4242 Killed: 9               sleep 7\n"), true, "the answer, and a line of the kill after it")

T.finish()
