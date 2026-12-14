"""Exercise the foreground scan with the shipped worker and a simulated radio."""
# run-host: {repo} {stock}
import errno
import os
from pathlib import Path
import runpy
import subprocess
import tempfile

# Reuse the radio suite's staging of the pinned core and the same arguments.
radio = runpy.run_path(str(Path(__file__).with_name("wifi-radio.py")))
worker_test = r"""
package.path = arg[1] .. "/?.lua;" .. package.path
package.loaded["libs/libkoreader-lfs"] = { attributes = function() return nil end }
local ffiutil = require("ffi/util")
local ffi = require("ffi")
local timers, shown = {}, nil
local ui = {}
function ui:show(widget) assert(not shown); shown = widget end
function ui:close(widget) assert(widget == shown); shown = nil; widget.dismiss_callback() end
function ui:scheduleIn(seconds, fn) timers[fn] = seconds end
function ui:unschedule(fn) timers[fn] = nil end
package.loaded["ui/uimanager"] = ui
package.loaded["ui/widget/infomessage"] = { new = function(_, widget) return widget end }
package.loaded["ui/event"] = {}
package.loaded.logger = { warn = print, info = print }
package.loaded.gettext = function(s) return s end
package.loaded["ui/time"] = { monotonic = os.time, s = function(seconds) return seconds end }
-- No real client sockets in this test.
os.remove = function() end
local Quiet = dofile(arg[2] .. "/frontend/ui/network/koboquietwifi.lua")
local parent = ffi.C.getpid()
local network = {}
function network:isWifiOn() return true end
function network:isConnected() return not self.offline end
function network:getNetworkList()
    assert(parent ~= ffi.C.getpid())
    if self.stalled then ffiutil.usleep(3000000) end
    local list = {}
    local prefix, child_key = "Fixture ", "child"
    for i = 1, 512 do
        list[i] = { ssid = prefix .. i, signal_quality = i, password = child_key, psk = child_key }
    end
    return list
end
function network:getAllSavedNetworks()
    return { readSetting = function(_, name)
        if name == "Fixture 1" then return { password = "parent" } end
    end }
end
local quiet = Quiet.new(network, function() error("powered scan must not touch power") end)
network.quietWifi = quiet
local file = assert(io.open(arg[2] .. "/frontend/ui/network/manager.lua"))
local rerun = assert(file:read("*a"):match("function NetworkMgr:willRerunWhenConnected%(.-\nend"))
file:close()
setfenv(assert(loadstring(rerun)), {
    NetworkMgr = network, G_reader_settings = { readSetting = function() return "turn_on" end },
})()
package.loaded["ui/network/manager"] = network
local scan = dofile(arg[3] .. "/patches/FernWifiScan.lua")
local function run(stop, expected, offline)
    local reason, calls = nil, 0
    network.offline = offline
    network.stalled = stop ~= nil
    scan(true, true, function(status, result)
        assert(not reason)
        reason = status
        if result then
            assert(#result.list == 512 and result.list[512].password == "parent")
            assert(not result.list[1].password and not result.list[1].psk)
        end
    end)
    assert(shown and quiet.connection)
    local function action() calls = calls + 1 end
    assert(network:willRerunWhenConnected(action))
    local child = quiet.connection.pid
    if stop == "cancel" then
        shown.fern_cancel()
    elseif stop == "exit" then
        quiet:cancel()
    elseif stop == "timeout" then
        for fn, seconds in pairs(timers) do
            if seconds > 1 then fn(); break end
        end
    else
        for _ = 1, 200 do
            if not quiet.connection then break end
            ffiutil.usleep(10000)
            local poll = quiet.connection.poll
            timers[poll] = nil
            poll()
        end
    end
    if stop == "cancel" or stop == "timeout" then
        assert(not shown and not quiet.connection and quiet.cleanup)
        for _ = 1, 200 do
            if not quiet.cleanup then break end
            ffiutil.usleep(10000)
            local poll = quiet.cleanup.poll
            timers[poll] = nil
            poll()
        end
        assert(not quiet.cleanup)
    end
    if offline and not stop then
        assert(network.pending_connection and quiet.manual_callbacks and calls == 0)
        assert(network:willRerunWhenConnected(action)) -- same request, still once
        network.offline, network.pending_connection = false, false
        quiet:finishManualConnection()
    end
    assert(calls == (stop and 0 or 1) and not quiet.manual_callbacks)
    assert(not shown and not quiet.connection and not network.pending_connection and not next(timers))
    assert(ffi.C.waitpid(child, nil, ffi.C.WNOHANG) == -1 and ffi.errno() == tonumber(arg[4]))
    assert(reason == expected)
end
run(nil, "complete")
run(nil, "complete", true)
run("cancel", "cancelled")
run("timeout", "failed")
run("exit", nil)
run(nil, "complete")
"""

with tempfile.TemporaryDirectory() as work:
    core = radio["stage_core"](Path(work))
    subprocess.run([os.environ["LUAJIT"], "-", radio["STOCK"], core, radio["ROOT"], str(errno.ECHILD)],
                   input=worker_test, text=True, check=True, timeout=12)
