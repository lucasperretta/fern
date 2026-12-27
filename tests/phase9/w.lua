-- run-host:
-- covers: patches/KoboStatusPopups.lua patches/FernConnectionActions.lua patches/FernWifiPopup.lua patches/FernWifiScan.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/KoboPopup.lua
-- covers: patches/FernBluetoothPopup.lua
-- covers: patches/FernLightWindow.lua patches/FernNumber.lua
-- tier: everyday
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true }
local widgets = T.use("widgets")
local check, eq, ui = T.check, T.eq, k.ui.manager
local Theme = T.patch("KoboTheme")
Theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
local W = T.patch("FernWindow")
local A = T.patch("FernConnectionActions")
local devices = { { id = "1", name = "Duplicate" }, { id = "2", name = "Duplicate" } }
local picked, choices
local function choose(list, select) choices = select end
local function pick(item) picked = item.id end
local function list() return devices end
A.resolve(list, "2", choose, pick)
eq(picked, "2")
picked = nil
A.resolve(list, nil, choose, pick)
table.remove(devices, 1)
choices("1")
check(not picked, "a vanished item is never replaced by its namesake")
local function noop() end
local function top() local windows = k.ui.windows(); return windows[#windows] end
local store = { data = {}, readSetting = function(self,key) return self.data[key] end }
local disk_ok = true
function store:flush() return self,disk_ok end
function store:saveSetting(key,value) self.data[key]=value end
function store:delSetting(key) self.data[key]=nil end
local powered, connected, scans, writes, refused = true, nil, 0, 0, false
local q = { generation = 1, radioFault = function() return false end, retryAfterCleanup = noop }
local net = T.module("ui/network/manager",{ quietWifi=q, wpa_supplicant={}, getAllSavedNetworks=function() return store end,
    isWifiOn=function() return powered end, isConnected=function() return connected ~= nil end,
    getCurrentNetwork=function() return connected end, queryNetworkState=noop, getConfiguredNetworks=function() return {} end,
    releaseIP=noop, setWifiTurnedOffByUser=noop, reloadNetworks=noop })
local one, two = "Lake", "Park"
local function save(key)
    store.data[key] = { ssid=key, password="example", flags="[WPA2]" }
end
save(one); save(two)
function net:deleteNetwork(item)
    if refused then return false end
    store.data[item.ssid] = nil
    store:flush()
end
function net:saveNetwork(item)
    writes = writes+1
    store.data[item.ssid] = {ssid=item.ssid,password=item.password,flags=item.flags}
    store:flush()
end
function net:disableWifi(done, interactive)
    if interactive then self:setWifiTurnedOffByUser(true) end
    q.disabling=true; q:cancel()
    powered, connected = false,nil
    self.pending_connection,q.disabling = false,nil
    if done then done() end
end
function net:turnOffWifi() powered, connected = false,nil end
function net:unscheduleConnectivityCheck() self.check,self.pending_connectivity_check=nil,false end
function net:scheduleConnectivityCheck(cb)
    self.pending_connectivity_check = true
    self.check = function()
        cb()
        self.pending_connection,self.pending_connectivity_check=false,false
        local job=q.manual_callbacks
        q.manual_callbacks=nil
        if job then q:runCallbacks(job.callbacks) end
    end
end
function q.enable_radio() powered=true; return true end
function q:cancel() self.generation=self.generation+1; self.connection,self.cleanup,self.manual_callbacks=nil,nil,nil end
function q:start(key,seconds,work,complete)
    check(seconds>0 and seconds<=65 and not self[key],"bounded serialized workers")
    local job = {work=work,complete=complete,callbacks={}}
    function job.cancelScan(done) q.connection=nil; done(); return true end
    self[key] = job
    return true
end
function q:runCallbacks(callbacks) for _,cb in ipairs(callbacks) do cb() end end
local function tick() k.ui.advance(0.01) end
local function finish(key)
    key = key or "connection"
    local job = assert(q[key],key)
    local ok = job.work()
    q[key] = nil
    job.complete(job.callbacks,ok)
    tick()
end
-- Invented networks, named in one place because the export's privacy scan takes a written-out one for a real one.
local NET = { garden = "Garden", hill = "Hill", quarry = "Quarry", field = "Field", river = "River", key = "saved-key" }
local mode
function net:getNetworkList(watch)
    scans = scans+1
    if watch then watch.heard=true; watch.ended=true end
    if mode=="timeout" then if watch then watch.heard=false end; return {} end
    if mode=="empty" then return {} end
    if mode=="failed" then return end
    return { {ssid=NET.garden, flags="[WPA2]", signal_quality=80,bssid="AA:00:00:00:00:01"},
        {ssid=NET.garden,flags="[ESS]",signal_quality=35,bssid="AA:00:00:00:00:02"} }
end
local bssid, selected, prior
local client = {readEvent=function()
    return {msg=mode=="wrong" and "CTRL-EVENT-SSID-TEMP-DISABLED id=9 reason=WRONG_KEY" or "CTRL-EVENT-DISCONNECTED"}
end,readAllEvents=noop, disableNetworkByID=function() return "OK" end,
    enableNetworkByID=function() return "OK" end, setNetwork=function(_,_,_,v) bssid=v; return "OK" end}
T.module("lj-wpaclient/wpaclient",{__index=client,new=function() return {close=noop,
    removeNetwork=function() connected=nil end, enableNetworkByID=function(_,id)
        check(prior and prior.id==id,"restore the exact prior connection")
        connected=prior
    end} end})
function net:authenticateNetwork(entry,quiet)
    check(quiet, "no early password save")
    selected = entry.ssid
    client:enableNetworkByID("9")
    if mode=="wrong" or mode=="drop" or mode=="auth-timeout" then
        client:readEvent()
        return false,mode=="auth-timeout" and "Timed out" or "Failed to authenticate"
    end
    connected = {id="9",ssid=mode=="other" and two or entry.ssid,bssid=bssid}
    return true
end
function net:obtainIP() return mode=="address" and 1 or 0 end
local drops = 0
function net:disconnectNetwork(item)
    drops=drops+1
    if connected and item.wpa_supplicant_id==connected.id then connected=nil end
end
local picker = T.module("ui/widget/networksetting",{ is_network_picker=true,getConnectedItem=noop,
    new=function() error("stock picker bypassed the confirmation") end })
T.module("ui/widget/inputtext",{new=function(_,o)
    o.paintTo=noop
    o.getText=function(self) return self.text end
    function o:initTextBox(_,added)
        self.visible = self.text_type=="text" or added
    end
    o.getKeyboardDimen=function() return {h=480} end
    o.getSize=function() return {h=98,w=o.width} end
    o.onShowKeyboard,o.onCloseKeyboard,o.free,o.handleEvent,o.onCloseWidget=noop,noop,noop,noop,noop
    return o
end})
local native = assert(loadstring("return function() end", "@frontend/ui/network/manager.lua"))()
net.promptWifiOn,net.promptWifiOff,net.promptWifi = native,native,native
local prompted = 0
function net:toggleWifiOn(done) prompted=prompted+1; done() end
function net:toggleWifiOff(done) prompted=prompted-1; done() end
local listener = T.module("ui/network/networklistener",{onShowNetworkInfo=
    assert(loadstring("return function() end", "@frontend/ui/network/networklistener.lua"))()})
local interfaces = {{name="test",wireless="wireless",ssid=NET.hill,mac="example",ipv4="192.0.2.7"}}
T.module("ffi/netinfo",{new=function() return {retrieve=function() return interfaces end,free=noop} end})
k.device.retrieveNetworkInfo = function() return "Interface: test" end
k.device.getDefaultRoute = function() return "192.0.2.1" end
k.device.ping4 = function() return true,3200 end
net.turnOnWifiAndWaitForConnection = native
local Popups = T.patch("KoboStatusPopups")
local function open() local w = Popups.openWifi({}); check(w.spec,"new window"); return w end
local function act(win,id)
    check(win:control(id),"available "..id)
    win:activate(id)
    tick()
end
local function has(win,needle)
    for _, item in ipairs(win.items or {}) do
        if item.widget and item.widget.text == needle then return true end
    end
    return false
end
local function visibility(editor, kind)
    local field = editor.field
    local draft = field:getText()
    check(field.text_type=="password",kind.." opens masked")
    check(editor:control("show_password") and has(editor,"Show password"),kind.." offers Show password")
    if not editor:control("show_password") then return end
    field:initTextBox(nil,true)
    check(not field.visible,kind.." masks even the last typed character")
    for _,show in ipairs({true,false,true}) do
        act(editor,"show_password")
        check((not not field.visible)==show and field:getText()==draft and editor.field==field,
            kind.." changes visibility without replacing the draft")
        check(not q.connection and writes==0,kind.." neither connects nor saves")
    end
end
net:promptWifiOn(noop)
top():onBack()
eq(prompted,0)
net:promptWifiOn(noop)
act(top(),"primary")
eq(prompted,1)
net:promptWifiOff(noop)
act(top(),"primary")
eq(prompted,0)
net.pending_connection=true
net:promptWifi(noop)
top():activate("primary")
eq(prompted,0)
top():onBack()
net.pending_connection=false
local win = open()
eq(win.dimen.w,1120)
win:onNext()
check(win.focus~=nil)
win:activate("name1",true)
check(not q.connection,"holds do not join")
act(win,"more1")
act(win,"forget")
check(has(top(),"Forget Lake?"))
top():onBack()
check(store.data[one]~=nil,"Back retains the network")
act(win,"forget")
save(one)
act(top(),"primary")
check(store.data[one]~=nil,"a replacement record cannot be deleted")
act(win,"dismiss")
act(win,"more1")
act(win,"edit")
local editor = top()
visibility(editor,"saved network")
editor.field.text = "draft"
act(editor,"forget")
top():onBack()
eq(top().field.text,"draft")
eq(top().field.text_type,"password","canceling Forget masks the draft again")
top():onBack()
act(win,"forget")
refused = true
act(top(),"primary")
check(store.data[one] and has(win,"Couldn’t forget it. Check that it is still saved."))
refused = false
act(win,"primary")
act(top(),"primary")
check(not store.data[one])
act(win,"name1")
check(has(win,"Reconnecting…"))
finish()
eq(selected,two)
eq(writes,0)
net.check()
net.pending_connection,q.manual_callbacks = false,nil
win:refresh()
act(win,"action1")
check(not connected and powered,"Disconnect leaves the radio on")
act(win,"scan")
local request = q.connection
win:onBack()
eq(q.connection,request)
win = open()
check(has(win,"Searching for networks…"))
finish()
check(has(win,"Nearby networks"))
act(win,"name1")
editor = top()
act(editor,"primary")
check(has(editor,"Enter a password.") and not q.connection)
editor.field.text = "example"
visibility(editor,"new network")
mode="wrong"
act(editor,"primary")
finish()
finish("cleanup")
eq(top().field.text,"example")
eq(top().field.text_type,"password","a rejected password is masked again")
eq(writes,0)
top():onBack()
mode="other"
act(win,"name2")
finish()
finish("cleanup")
eq(writes,0)
check(has(win,"The network changed. Choose it again."))
act(win,"dismiss")
mode="address"
act(win,"name2")
check(has(win,"Connecting…"))
finish()
finish("cleanup")
check(has(win,"No network address. Check the router."))
eq(writes,0)
act(win,"dismiss")
mode=nil
act(win,"name2")
finish()
eq(bssid,"AA:00:00:00:00:02")
eq(writes,0,"2 no write before the last connection check")
net.check()
eq(writes,1)
net.pending_connection,q.manual_callbacks=false,nil
connected=nil
win:refresh()
prior = { id="5", ssid=two }
connected = prior
mode = nil
win:refresh()
act(win,"name2")
local switching = assert(q.connection)
check(switching.work(),"the child obtained an address before the final tap")
k.ui.advance(0.3)
check(has(win,"Getting an address…"))
act(win,"stop")
finish("cleanup")
switching.complete({},true)
check(connected==prior and powered and net.lease_ssid==two,"Cancel restores the prior lease")
eq(writes,1)
connected,prior = nil,nil
win:refresh()
mode="empty"
local count=scans
act(win,"scan")
finish()
eq(scans,count+2)
check(has(win,"No networks found"))
mode="timeout"
act(win,"primary")
finish()
check(has(win,"Couldn’t search."),"unfinished scan cannot claim no results")
mode="failed"
act(win,"primary")
finish()
check(has(win,"Couldn’t search."))
act(win,"dismiss")
act(win,"scan")
local old = q.connection
local oldStop = win:control("stop").run
act(win,"stop")
old.complete({},true)
check(not q.connection and not has(win,"Nearby networks"))
act(win,"scan")
old=q.connection
oldStop()
eq(q.connection,old)
act(win,"power")
old.complete({},true)
check(not powered and not q.connection)
act(win,"power")
act(win,"stop")
check(not powered and not q.connection,"Cancel during power on returns to Off")
win:onBack()
mode=nil
check(Popups.tapWifi(noop))
finish()
win=top()
check(has(win,"Nearby networks"),"the first tap opens the automatic list")
win:onBack()
tick()
check(not powered and not Popups.tapWifi(noop),"abandon returns power and the next tap opens the popup")
powered=true
local viaManager = picker:new{network_list=net:getNetworkList()}
ui:show(viaManager)
act(viaManager,"saved")
act(viaManager,"more1")
act(viaManager,"edit")
act(top(),"forget")
check(has(top(),"The saved password will be deleted from this Kobo."))
top():onBack()
top():onBack()
viaManager:onBack()
viaManager:onBack()
local canceled = 0
net:fernScan(noop,true,true,function() canceled = canceled+1 end,true)
check(top().spec and top().fern_wifi_scan,"panel uses the shared scan wait")
top():onBack()
eq(canceled,1)
check(not q.fern_scan and not q.connection)
local wep = picker:new{network_list={{ssid=NET.quarry,flags="[WEP]",signal_quality=30}}}
ui:show(wep)
act(wep,"name1")
check(has(wep,"WEP isn’t supported. Choose another network.") and not q.connection)
wep:onBack()
local isConnected = net.isConnected
connected = {ssid=two,id="1"}
net.isConnected = function() return false end
win = open()
check(has(win,"No network address. Check the router."))
act(win,"dismiss")
check(win:control("action1"))
win:onBack()
net.isConnected,connected = isConnected,nil
-- 1. A first tap borrows power, even if an address appears before delivery.
powered,connected=false,nil
check(Popups.tapWifi(noop))
win=open()
local first=q.connection
powered,connected=true,{ssid=two,id="5"}
act(win,"stop")
if q.cleanup then finish("cleanup") end
first.complete({},false)
check(not powered and not connected,"1 canceled first tap leaves Wi-Fi off")
win:onBack()
powered,connected=true,nil

-- 4, 7, 9, 10. Inspect the controls before the next UI turn.
connected={ssid=two,id="5"}
win=open()
for i,part in ipairs(win.items) do
    if part.widget and part.widget.text=="Network settings" then
        local gear=win.items[i-1]
        check(gear.x+gear.widget:getSize().w<part.x,"10 gear and label have separate bounds")
    end
end
win:activate("action1")
win:refresh()
check(not win:control("stop"),"4 no inert Cancel while disconnecting")
tick()
win:onBack()
listener:onShowNetworkInfo()
for _,key in ipairs({"Network","IPv4","Default gateway","MAC","Gateway ping","Hill","3.2 ms"}) do
    check(has(top(),key),"7 network row "..key)
end
top():onBack()
local ping=k.device.ping4
k.device.ping4=function() return false end
listener:onShowNetworkInfo()
for _,key in ipairs({"Network info","Hill","192.0.2.1","Gateway ping","Failed"}) do
    check(has(top(),key),"7 network row without a router's answer "..key)
end
k.device.ping4=ping
top():onBack()
interfaces={}
listener:onShowNetworkInfo()
check(has(top(),"Check that Wi-Fi is on."),"7 advice when no interface is available")
top():onBack()
mode="failed"
net:fernScan(noop,true,true)
finish()
local failed=top()
check(failed and failed.control and failed:control("primary") and has(failed,"Wi-Fi is on. Wait a moment, then tap Retry."),"7 standalone Retry")
if failed and failed.control and failed:control("primary") then
    act(failed,"primary")
    check(q.connection~=nil,"7 Retry restarts the scan")
    top():onBack()
elseif failed then ui:close(failed) end
mode=nil
local originalDisable=net.disableWifi
net.disableWifi=function(_,done) done() end
connected={ssid=two,id="5"}
win=open()
act(win,"power")
check(has(win,"Still connected. Try again."),"7 failed Off preserves current connection")
act(win,"dismiss")
win:onBack()
net.disableWifi=originalDisable
connected=nil

-- 8. The popup created after a first tap needs the live menu owner.
local host={menu={tab_item_table={{id="network"}}}}
T.module("apps/reader/readerui",{instance=host})
local opened
T.module("kobo_menu_panel",{openAt=function(uiHost,id) opened=uiHost==host and id=="network"; return true end})
powered=false
check(Popups.tapWifi(noop))
finish()
win=top()
act(win,"saved")
act(win,"settings")
check(opened,"8 the automatic list opens Network settings")
while top() do ui:close(top()) end
tick()
powered=true

-- 5 and 9. The writer reports a failed flush separately from its return object.
win=open()
act(win,"more1")
act(win,"edit")
editor=top()
editor.field.text="typed"
k.screen:setRotationMode(1)
editor:paintTo(k.screen.bb,0,0)
check(editor.dimen.w==1520 and editor.field.text=="typed","9 rotate on paint, retaining draft")
k.screen:setRotationMode(0)
editor:paintTo(k.screen.bb,0,0)
check(editor.dimen.w==1120 and editor.field.text=="typed","9 rotate back")
editor:onBack()
local original=store.data.Garden
disk_ok=false
act(win,"forget")
act(top(),"primary")
check(store.data.Garden==original and has(win,"Couldn’t forget it. Check that it is still saved."),"5 restore failed Forget")
win:onBack()
store.data.Garden=nil
disk_ok=true

-- 6. A generic authentication failure does not identify a bad password.
for _,password in ipairs({"","example"}) do
    for _,failureMode in ipairs({"drop","auth-timeout","wrong"}) do
        mode=failureMode
        local failure=A.join(net,{ssid=NET.hill,password=password},nil,{})
        eq(failure.failure,password~="" and mode=="wrong" and "password" or "failed",
            "6 only a driver rejection on a protected network identifies a password error")
    end
end
mode=nil
local function switch(beforeCollection)
    prior={ssid=two,id="5"}
    connected=prior
    win=open()
    act(win,"scan")
    finish()
    act(win,"name1")
    top().field.text="draft"
    act(top(),"primary")
    if not beforeCollection then finish() end
end
mode="drop"
switch()
finish("cleanup")
check(has(win,"Couldn’t connect. Check the signal and password."),"6 generic join advice")
act(win,"primary")
eq(top().field.text,"draft","6 Retry keeps the draft")
top():onBack()
win:onBack()
mode=nil
local oldDrops,oldWrites=drops,writes
switch()
local late=net.check
check(drops==oldDrops and writes==oldWrites and not store.data.Garden,"2 defer changes until final check")
act(win,"stop")
if q.cleanup then finish("cleanup") end
late()
check(powered and connected==prior and not store.data.Garden,"2 cancel final check restores original profile")
win:onBack()
powered,connected,store.data.Garden=true,nil,nil
switch()
win:onBack()
Popups.toggleWifiFromPanel({visible=false})
if q.cleanup then finish("cleanup") end
check(powered and connected==prior and not store.data.Garden,"2 Cancel from Connections also restores the old network")
powered,connected=true,nil
disk_ok=false
switch()
net.check()
tick()
check(not store.data.Garden and has(win,"Couldn’t save this network."),"5 save failure rolls back")
check(not win:control("stop"),"2 confirmed join cannot be canceled")
disk_ok=true
win:onBack()
connected,prior=nil,nil

-- 3. Join and failure each settle requests queued during a detached search once.
local function detached(noReopen)
    local n={sync=0,ssh=0,failed=0}
    win=open()
    act(win,"scan")
    win:onBack()
    local job=q.connection
    table.insert(job.callbacks,function() n.sync=n.sync+1 end)
    net.fern_wifi_wait_cancel=function() n.failed=n.failed+1 end
    net:turnOnWifiAndWaitForConnection(function() n.ssh=n.ssh+1 end)
    net.fern_wifi_wait_cancel=nil
    finish()
    if not noReopen then win=open() end
    return n
end
store.data.Garden=nil
local waiting=detached()
act(win,"name2")
finish()
net.check()
tick()
check(waiting.sync==1 and waiting.ssh==1 and waiting.failed==0,"3 waiting requests resume exactly once")
win:onBack()
connected=nil
waiting=detached()
win:onBack()
check(waiting.failed==1 and waiting.ssh==0,"3 abandoning the results releases SSH")
k.ui.advance(46)
eq(waiting.failed,1,"3 failure is not repeated")
waiting=detached(true)
k.ui.advance(46)
check(waiting.failed==1 and waiting.ssh==0,"3 hidden search has a deadline before Start SSH times out")
waiting=detached(true)
q:cancel()
check(waiting.failed==1 and waiting.sync==0,"3 suspended search cannot resume later")
k.ui.advance(46)
eq(waiting.failed,1)
-- The pinned legacy writer returns the store even if no file was written.
local normalFlush=store.flush
store.file=T.folder().."/network.lua"
store.flush=function(self) return self end
save("Garden")
original=store.data.Garden
win=open()
act(win,"more1")
act(win,"forget")
act(top(),"primary")
eq(store.data.Garden,original,"5 missing file cannot confirm Forget")
check(has(win,"Couldn’t forget it. Check that it is still saved."),"5 missing file reports failure")
store.flush=function(self)
    local file=assert(io.open(self.file,"wb"))
    file:write("-- ",self.file,"\nreturn ",require("dump")(self.data,nil,true),"\n")
    file:close()
    return self
end
act(win,"primary")
act(top(),"primary")
check(not store.data.Garden,"5 matching legacy file confirms Forget")
store.flush,store.file=normalFlush,nil
win:onBack()

-- Exit cannot rely on another UI turn to restore the working profile.
switch()
late=net.check
q.exiting=true
q:cancel()
q.exiting=nil
check(not q.cleanup and connected==prior and net.lease_ssid==two,"Exit restores the prior network before returning")
late()
check(connected==prior and not store.data.Garden,"Exit rejects late confirmation and the draft")
win:onBack()
connected,prior=nil,nil

-- Off is a saved choice, independent of the temporary radio state.
local explicitOff, changes
function net:setWifiTurnedOffByUser(off) explicitOff,changes=off,changes+1 end
-- The two switches save On before the worker can answer. Only the icon borrows power.
for _,source in ipairs({"popup","panel"}) do
    for _,result in ipairs({"failed","dismiss","late join","Cancel"}) do
        q:cancel()
        powered,connected,explicitOff,changes=false,nil,true,0
        local label=source.." "..result
        if source=="popup" then act(open(),"power")
        else Popups.toggleWifiFromPanel({visible=true,refreshSoon=noop}) end
        check(q.connection and not explicitOff and changes==1,label.." saves On immediately")
        if result=="late join" then
            local getList=net.getNetworkList
            net.getNetworkList=function() return {{ssid=two,password="example",flags="[WPA2]",signal_quality=70}} end
            finish()
            net.getNetworkList=getList
            local confirm=assert(net.check)
            Popups.stopWifi(true)
            local atOff=changes
            confirm()
            check(explicitOff and changes==atOff and not powered,label.." cannot undo a newer Off")
        else
            if result=="Cancel" then
                if source=="popup" then act(top(),"stop") else top():onBack() end
            else
                mode=result=="failed" and "failed" or nil
                finish()
                mode=nil
                if result=="dismiss" then check(has(top(),"Nearby networks"),label.." offers the list") end
            end
            if q.cleanup then finish("cleanup") end
        end
        if top() then top():onBack() end
        tick()
        if result~="late join" then
            check(not explicitOff and changes==1,label.." keeps On")
            check(powered==(result=="dismiss"),label.." returns power only on failure or Cancel")
        end
    end
end
local function firstTap()
    q:cancel()
    powered,connected,explicitOff,changes=false,nil,true,0
    check(Popups.tapWifi(noop),"first tap starts a scan")
    check(explicitOff and changes==0,"first tap borrows power without changing Off")
end
local function waitForScan()
    local counts={success=0,failure=0}
    local function ready() counts.success=counts.success+1 end
    net.fern_wifi_wait_cancel=function() counts.failure=counts.failure+1 end
    net:turnOnWifiAndWaitForConnection(ready)
    net:turnOnWifiAndWaitForConnection(ready)
    net.fern_wifi_wait_cancel=nil
    return counts
end
for _,reason in ipairs({"Cancel","sleep","Exit","dismiss"}) do
    firstTap()
    local calls=waitForScan()
    if reason=="Cancel" then
        win=open()
        act(win,"stop")
        if q.cleanup then finish("cleanup") end
        win:onBack()
    elseif reason=="dismiss" then
        finish()
        top():onBack()
        tick()
        check(not powered,"dismissing the first tap list returns borrowed power")
    else
        q.suspended,q.exiting=reason=="sleep",reason=="Exit"
        q:cancel()
        q.suspended,q.exiting=nil,nil
    end
    check(explicitOff and changes==0,reason.." leaves the saved Off choice alone")
    check(calls.failure==1 and calls.success==0,reason.." releases Start SSH once")
    k.ui.advance(46)
    eq(calls.failure,1,reason.." has no late duplicate failure")
end
firstTap()
local calls=waitForScan()
local getList=net.getNetworkList
net.getNetworkList=function() return {{ssid=two,password="example",flags="[WPA2]",signal_quality=70}} end
finish()
check(explicitOff and changes==0,"getting an address is too early to clear Off")
net.check()
check(not explicitOff and changes==1,"confirmed automatic join clears Off once")
k.ui.advance(46)
check(calls.success==1 and calls.failure==0,"automatic join settles the wait once")
firstTap()
finish()
late=net.check
win=open()
act(win,"stop")
finish("cleanup")
late()
check(explicitOff and changes==0 and not powered,"Cancel during confirmation keeps Off after a late result")
win:onBack()
powered,connected=true,nil
net:fernScan(noop,true,false)
calls=waitForScan()
finish()
q:cancel()
check(calls.failure==1 and calls.success==0,"a visible scan keeps its wait until confirmation")
if net.pending_connectivity_check then net:unscheduleConnectivityCheck() end
net.pending_connection,q.manual_callbacks=false,nil
net.getNetworkList=getList
connected=nil
net:fernScan(noop,true,true)
calls=waitForScan()
top():onBack()
check(calls.failure==1 and calls.success==0,"visible scan cancellation releases Start SSH")
k.ui.advance(46)
eq(calls.failure,1,"visible scan has no late duplicate failure")

-- First-tap results open over the window in use. A second tap during
-- the search has already opened the Wi-Fi popup, so reuse that one.
do
    local reader = package.loaded["apps/reader/readerui"]
    local labels = {list="Nearby networks",empty="No networks found",failed="Couldn’t connect to Wi-Fi."}
    for _,kind in ipairs({"list","empty","failed"}) do
        mode=kind
        for _,where in ipairs({"dialog","Bluetooth","second tap","another book","Home","sleep"}) do
            local why=kind.." with "..where
            firstTap()
            local other
            if where=="dialog" then other=W.frame{title="Dialog"}; ui:show(other)
            elseif where=="Bluetooth" then other=Popups.openBluetooth({})
            elseif where=="second tap" then
                check(not Popups.tapWifi(noop),why.." opens Wi-Fi")
                other=open()
            elseif where=="another book" then reader.instance={}
            elseif where=="Home" then reader.instance=nil
            else k.device.screen_saver_mode=true end
            finish()
            if q.cleanup then finish("cleanup") end
            reader.instance,k.device.screen_saver_mode=host,false
            local result=top()
            if other then
                check(result and result.kind=="wifi" and has(result,labels[kind]),why.." shows the result immediately")
                if where=="second tap" then
                    check(result==other and #k.ui.windows()==1,why.." reuses the open popup")
                    other=nil
                end
            else
                check(not result,why.." shows no late window")
            end
            if result and result~=other then result:onBack(); tick() end
            check(not powered and explicitOff and changes==0,why.." gives back power without saving Off")
            if other then
                check(top()==other and not other.closed,why.." keeps the same window underneath")
                if ui:isWidgetShown(other) then ui:close(other) end
            end
            if where=="dialog" or where=="Bluetooth" or where=="second tap" then
                check(not Popups.tapWifi(noop),why.." next tap opens the popup")
                if q.fern_scan then q.fern_scan.fern_cancel() end
                if q.cleanup then finish("cleanup") end
                open():onBack()
            end
            tick()
            check(not top() and not q.fern_scan and not q.connection and not q.cleanup
                and not net.pending_connection and #ui._task_queue==0,why.." leaves no work")
        end
    end
    -- The manager forwards Start SSH here when the first-tap list is
    -- already open. Dismiss that list before canceling any later scan.
    mode="list"
    firstTap()
    finish()
    local list, canceled=top(),0
    net:fernScan(noop,false,false,function() canceled=canceled+1 end,true)
    check(top()==list and not q.connection,"Start SSH waits for the open list")
    list:onBack()
    tick()
    if q.fern_scan then q.fern_scan.fern_cancel() end
    if q.cleanup then finish("cleanup") end
    tick()
    check(not powered and canceled==1 and not top() and #ui._task_queue==0,
        "abandoning the list releases Start SSH and borrowed power once")

    firstTap()
    finish()
    local started=0
    local function ready() started=started+1 end
    for _=1,2 do net:fernScan(ready,false,false,function() canceled=canceled+1 end,true) end
    if q.fern_scan then q.fern_scan.fern_cancel() end
    act(top(),"name2")
    finish()
    check(started==0,"Start SSH waits for confirmation")
    net.check()
    top():onBack()
    k.ui.advance(46)
    check(started==1 and canceled==1 and powered and connected,"the confirmed choice starts SSH only once")
    store.data.Garden=nil
end
mode=nil
powered,connected=true,nil
local oldReady,newReady=0,0
local firstPicker=picker:new{network_list={{ssid=NET.field,flags="[ESS]"}},
    connect_callback=function() oldReady=oldReady+1 end}
ui:show(firstPicker)
local secondPicker=picker:new{network_list={{ssid=NET.river,flags="[ESS]"}},
    connect_callback=function() newReady=newReady+1 end}
ui:show(secondPicker)
check(has(secondPicker,"River") and not has(secondPicker,"Field"),"replacement picker owns its own results")
act(secondPicker,"action1")
finish()
net.check()
check(oldReady==0 and newReady==1,"only the replacement picker receives the join")
secondPicker:onBack()
connected,store.data.River=nil,nil

firstTap()
finish()
secondPicker=picker:new{network_list={{ssid=NET.river,flags="[ESS]"}}}
ui:show(secondPicker)
tick()
check(powered and has(secondPicker,"River"),"replacing a first-tap list keeps its temporary power")
secondPicker:onBack()
tick()
check(not powered and explicitOff,"the final picker returns borrowed power on dismissal")
powered=true

-- A saved secret belongs only to the protected network.
save("Garden")
original=store.data.Garden
original.psk=NET.key
local authenticate=net.authenticateNetwork
local sent
function net:authenticateNetwork(entry,quiet)
    sent=entry
    return authenticate(self,entry,quiet)
end
oldWrites=writes
win=picker:new{network_list=net:getNetworkList()}
ui:show(win)
act(win,"name2")
if q.connection then finish(); net.check(); tick() end
check(sent and sent.password=="" and not sent.psk and connected and connected.bssid=="AA:00:00:00:00:02",
    "Join uses the tapped open network without the saved password or key")
check(store.data.Garden==original and original.password=="example" and original.psk=="saved-key"
    and writes==oldWrites,"the protected record stays intact")
win:onBack()
win=open()
check(has(win,"Connected") and win:control("action1") and not win:control("more1")
    and win:control("more2"),"the open connection and protected saved name have separate rows")
if not win:control("more1") and win:control("more2") then
    act(win,"more2")
    check(not win:control("disconnect"),"the saved namesake cannot disconnect the open network")
    win:onBack()
    act(win,"name2")
    check(q.connection and has(win,"Reconnecting…"),"the saved protected network still offers a join")
    act(win,"stop")
    if q.cleanup then finish("cleanup") end
end
connected={ssid=NET.garden,id="10",bssid="AA:00:00:00:00:01"}
win:refresh()
check(win:control("more1") and not win:control("more3"),"a different association retires the open identity")
net.authenticateNetwork=authenticate
win:onBack()
store.data.Garden=nil
for _,active in ipairs({false,true}) do
    connected=active and {ssid=two,id="5"} or nil
    win=open()
    act(win,"more1")
    local firstRow=win:control(active and "disconnect" or "edit")
    local lines=0
    for _,part in ipairs(win.items) do
        if part.h==3 and part.w>500 and part.y<=firstRow.y then lines=lines+1 end
    end
    eq(lines,1,"More actions has only the heading rule")
    win:onBack()
    win:onBack()
end
connected=nil

-- Mirror Kobo:exit when a switch worker has an address but has not been collected.
local disable=net.disableWifi
switch(true)
local uncollected=q.connection
check(uncollected.work() and connected.ssid=="Garden","the worker has the new address before its last poll")
net.lease_ssid=nil
q.exiting=true
if q.connection or q.cleanup then net:disableWifi() else q:cancel() end
q.exiting=nil
check(powered and connected==prior and net.lease_ssid==two and not q.connection and not q.cleanup,
    "Exit reaps the switch worker and restores the earlier network without powering down")
uncollected.complete({},true)
check(connected==prior and not store.data.Garden and not q.fern_scan and net.disableWifi==disable,
    "late collection cannot change the network or keep the temporary shutdown hook")
win:onBack()
connected,prior=nil,nil

for _,sleep in ipairs({false,true}) do
    powered=true
    switch(true)
    check(q.connection.work(),"switch in progress before Off or sleep")
    q.suspended=sleep
    net:disableWifi()
    q.suspended=nil
    check(not powered and not connected and net.disableWifi==disable and not q.fern_scan,
        "Off and sleep keep the native shutdown path during a switch")
    win:onBack()
end
prior=nil

-- Choose network can return both an association and a list in one result.
net.getNetworkList=function() return {{ssid=two,password="example",flags="[WPA2]",signal_quality=70}} end
for _,sleep in ipairs({true,false}) do
    powered,connected=false,nil
    local ready=0
    net:fernScan(function() ready=ready+1 end,true,true)
    calls=waitForScan()
    finish()
    late=net.check
    check(net.pending_connectivity_check and connected and calls.success==0,"Choose network waits for confirmation")
    if sleep then
        q.suspended=true
        q:cancel()
        q.suspended=nil
        check(calls.failure==1 and calls.success==0 and not net.pending_connectivity_check,
            "sleep immediately ends a wait on a list with an association")
        late()
        k.ui.advance(46)
        check(calls.failure==1 and calls.success==0 and ready==0,"late confirmation and timeout cannot answer again")
    else
        late()
        tick()
        check(calls.success==1 and calls.failure==0 and ready==1 and top() and has(top(),"Nearby networks"),
            "confirmation opens the list and answers each waiting request once")
    end
    if top() then top():onBack() end
end
net.getNetworkList=getList
powered,connected=true,nil

for i=1,24 do save("A long invented network name "..i) end
for _,rotation in ipairs({0,1}) do
    k.screen:setRotationMode(rotation)
    win=open()
    check(win.dimen.h<=k.screen:getHeight())
    win:onPageForward()
    check(win.first>1)
    win:onPageBack()
    check(win.first>=1)
    act(win,"scan")
    old=q.connection
    q:cancel()
    win:onSuspend()
    old.complete({},true)
    check(not q.connection and not top())
end
T.finish()
