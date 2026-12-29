-- run-host:
-- covers: patches/FernWifiScan.lua patches/koreader-v2026.07.1-radio-recovery.patch
-- scans: patches/koreader-v2026.07.1-*.patch
-- Exercise the two nested scan catches and a failure after DHCP. Error text,
-- chunk paths and even a broken logger must be safe in the child.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local session = T.use("wifi-world")
local function noop() end
local network_name = "Fixture"
local secret = "SET_NETWORK 5 psk PrivateKey\nssid=SecretName 192.0.2.1\nreply=PrivateReply"
local fail = assert(loadstring("return function(s) error(s) end", "@SecretName/wpaclient.lua"))()

for _, mode in ipairs{"scan", "watched", "verify", "ordinary"} do
    local W = session{}
    local n = W.network
    T.module("ffi/crypto", {})
    T.module("ffi/sha2", {bin_to_hex=noop})
    local client = {readAllEvents=noop, scanThenGetResults=function() fail(secret) end}
    T.module("lj-wpaclient/wpaclient",{__index=client,new=function() return client end})
    local backend = {}
    require("ui/network/wpa_supplicant").init(backend, {ctrl_interface="fixture"})
    function W.enable() W.radio.on=true; return true end
    function n:getNetworkList(watch)
        if mode=="scan" then fail(secret) end
        if mode=="ordinary" then return end
        if mode=="watched" then
            if not watch then return {} end
            return backend:getNetworkList(watch)
        end
        return {{ssid=network_name,signal_quality=80}}
    end
    function n:obtainIP() W.radio.connected=true; return 0 end
    function n:getCurrentNetwork()
        if W.radio.connected then
            local missing
            return missing.ssid
        end
        return {ssid=network_name}
    end
    local reason
    T.patch("FernWifiScan")(false,true,function(r) reason=r end,{report_empty=true})
    W.pass(1)
    T.eq(reason,"failed",mode.." still reports failure")
    T.eq(W.workers[1].status,1,mode.." exit")
    local warning
    for _,row in ipairs(W.rows) do
        if row:find("background connection failed",1,true) then
            T.check(not warning,mode.." one diagnostic")
            warning=row
        end
    end
    if mode=="ordinary" then
        T.check(not warning,"ordinary failure stays quiet")
    else
        warning=warning or ""
        local early=mode~="verify"
        T.check(warning:find(early and "failed scan " or "failed verify ",1,true),mode.." stage")
        T.check(warning:find(early and "Lua error" or "attempt to index",1,true),mode.." safe category")
        T.check(warning:match("FernWifiScan%.lua:%d+"),mode.." scan file and line")
        if early then T.check(warning:match("wpaclient%.lua:1"),mode.." original frame survives inner catches") end
        T.check(#warning<400 and not warning:find("[\r\n]") and not warning:find("Private")
            and not warning:find("SecretName") and not warning:find("SET_NETWORK")
            and not warning:find("192.0.2.1",1,true),mode.." one bounded line without private values")
    end
end

local W = session{}
require("logger").warn = function() error("closed log") end
for status=0,2 do
    local function work()
        if status==1 then error({}) end
        return status==0, status==2
    end
    W.quiet:start("connection", 65, work, noop)
    W.pass(0.5)
    T.eq(W.workers[status+1].status,status,"worker exit with unavailable logging")
end
T.finish()
