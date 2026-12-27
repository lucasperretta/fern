-- run-host:
-- covers: patches/FernWait.lua patches/FernWindow.lua patches/FernNumber.lua patches/KoboTheme.lua patches/2-reader-close-refresh.lua
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/mediaengine.lua forks/audiobook.koplugin/mediasync.lua forks/audiobook.koplugin/utils.lua
-- tier: read-along
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true }
local widgets = T.use("widgets")
local check, eq, ui = T.check, T.eq, k.ui.manager
local Theme = T.patch("KoboTheme")
Theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
local F = T.patch("FernWait")
local N = T.patch("FernNumber")
local function top() local a = k.ui.windows(); return a[#a] end
local hits = {}
local function hit(id) hits[#hits+1] = id end
local job = { kind = "start" }
local row = F.show(job, "waiting", hit)
check(row:control("cancel"))
eq(row.message, nil)
k.ui.advance(.699)
eq(row.message, nil)
k.ui.advance(.001)
eq(row.message, "Loading audiobook…")
local draws = #k.ui.refreshes
k.ui.advance(4)
k.ui.advance(10)
eq(#k.ui.refreshes, draws)
F.show(job, "again")
eq(row.message, "Still loading…")
k.ui.advance(3)
eq(row.message, "Loading audiobook…")
eq(top(), row)
row:activate("cancel", true)
eq(#hits, 0)
row:activate("cancel")
row:activate("cancel")
eq(hits[1], "cancel")
eq(#hits, 1)
eq(top(), nil)
F.show(job, "waiting", hit)
eq(top(), nil)
for _, kind in ipairs{ "find", "findslow", "dict", "wiki", "trans", "abslib", "abssearch", "absdown",
    "absprog", "opdsdown", "opdssync", "opdslists", "cloudmany", "wikisave", "dictdown", "wificon",
    "wifisign", "bton", "btcon", "btscan", "covers", "clock", "task" } do
    local request = { kind = kind, title = "Checking…", current = 2, total = 12 }
    local w = F.show(request, "waiting", hit)
    local n = #hits
    w:onGesture{ ges = "tap", pos = { x = w.dimen.x+10, y = w.dimen.y+10 } }
    eq(#hits, n)
    if w:control("cancel") then
        w:onBack()
        eq(hits[n+1], "cancel")
    elseif w:control("hide") then
        w:activate("hide")
        eq(hits[n+1], "hide")
        eq(F.show(request, "waiting", hit), nil)
    elseif w:control("pause") then
        w:activate("pause")
        eq(hits[n+1], "pause")
        F.show(request, "paused", hit):activate("primary")
        eq(hits[n+2], "continue")
        F.show(request, "paused", hit):activate("stop")
        eq(hits[n+3], "stop")
    else
        w:onBack()
        eq(top(), w)
        eq(#hits, n)
    end
    F.show(request, "complete")
    eq(top(), nil)
end
local failed = F.show({ kind = "wiki", failure = "Could not connect.", help = "Check Wi-Fi.", retry = true }, "failed", hit)
failed:activate("primary")
failed:activate("primary")
eq(hits[#hits], "retry")
eq(top(), nil)
T.module("audiobook_gettext", function(s) return s end)
local app = dofile(T.plugin().."/main.lua")
T.upvalue(app._startReaderAudiobook, "UIManager", ui)
local ready, power, plays, copy, removed = true, nil, 0, nil, 0
local radio = {
    supportsAutoReadAlongBluetooth = function() return true end,
    readAlongPulseSink = function() return ready end,
    isPowered = function() return false end,
    powerOnReadAlong = function(_, active, done) power = { active, done } end,
}
local doc = {file = "fixture.epub"}
local plugin = setmetatable({ui={document=doc},bt_manager=radio,getSetting=function() end,
    media_sync = {STATE={PLAYING="playing",PAUSED="paused"},state="stopped",overlay_mode=true,media_engine={}},
    _smil_doc_path=doc.file, _smil_parser={partReady=function() return true end},
    _startPartCopy=function(_,_,_,_,done) copy = done; return true end,
    _stopPartCopy=function() removed=removed+1 end,
}, {__index=app})
local function play() plays=plays+1 end
local function start() plugin:_waitForFirstPart("part",nil,play) end
plugin:_startReaderAudiobook(play,true)
k.ui.advance(0)
eq(plays,1)
eq(top(),nil)
ready=false
plugin:_startReaderAudiobook(play,true)
k.ui.advance(0)
top():onBack()
check(not power[1]())
power[2](true)
eq(top(),nil)
eq(plays,1)
ready=true
plugin:_startReaderAudiobook(start,true)
k.ui.advance(.3)
local first = top()
eq(first.message,nil)
local late = copy
first:activate("cancel")
eq(plugin._overlay_job,nil)
eq(top(),nil)
check(removed>0)
plugin:_startReaderAudiobook(start,true)
k.ui.advance(.7)
late()
eq(plays,1)
eq(top().message,"Loading audiobook…")
plugin:_startReaderAudiobook(start,true)
eq(top().message,"Still loading…")
copy()
copy()
eq(plays,2)
k.ui.advance(4)
eq(top(),nil)
for _,why in ipairs{"closed","switch","sleep","stopped"} do
    plugin:_startReaderAudiobook(start,true)
    k.ui.advance(.3)
    if why=="switch" then plugin.ui.document={file="other.epub"}
    elseif why=="closed" then plugin._bt_closed=true
    elseif why=="sleep" then plugin._bt_suspended=true
    else plugin:_cancelOverlayLoad("stopped") end
    copy()
    eq(top(),nil)
    eq(plays,2)
    plugin._bt_closed,plugin._bt_suspended,plugin.ui.document=nil,nil,doc
end
for _,state in ipairs{"playing","paused"} do
    plugin.media_sync.media_engine.current_path="part"
    plugin.media_sync.state=state
    plugin:_startReaderAudiobook(play,true)
    eq(top(),nil)
    k.ui.advance(1)
    eq(top(),nil)
end
eq(plays,4)
-- A large part during playback has no mark, even with a lost route.
local parser = plugin._smil_parser
parser.partReady = function() return false end
parser._part_sizes = {chapter=50*1024*1024}
parser.copyPart = function() eq(top(),nil); return true end
check(plugin:_takePart("chapter"))
ready=false
plugin:_startReaderAudiobook(play,true)
k.ui.advance(1)
eq(top(),nil)
check(power[1]())
plugin:_closeAudiobookStartNotice()
power[2](true)
eq(plays,4)
ready=true
plugin.media_sync.state="stopped"
parser.partReady=function() return true end
-- The stale picker must not restart a cancelled sentence on a later connection.
local connected, pickerOptions
T.upvalue(app._startReaderAudiobook, "BtUI", {
    showPlaybackDevicePicker=function(_,cb,options) connected,pickerOptions=cb,options end,
})
radio.isPowered=function() return true end
ready=false
plugin:_startReaderAudiobook(play,true)
k.ui.advance(1)
eq(top(),nil)
check(pickerOptions.valid())
pickerOptions.on_dismissed()
connected("ignored")
eq(plays,4)
ready=true
local attempts=0
plugin:_startReaderAudiobook(function()
    attempts=attempts+1
    if attempts==1 then error("start failed") end
    play()
end,true)
k.ui.advance(0)
local retry=top()
eq(retry.waitTitle,"Could not start the audiobook.")
retry:activate("primary")
retry:activate("primary")
k.ui.advance(1)
eq(plays,5)
eq(attempts,2)
eq(top(),nil)

-- A new selection replaces the outstanding start. The new part owns Cancel.
plugin:_startReaderAudiobook(start,true)
k.ui.advance(.3)
local stale, staleRow = copy, top()
plugin:_startReaderAudiobook(start,true,nil,nil,nil,true)
k.ui.advance(.3)
staleRow:onBack()
stale()
eq(plays,5)
check(top()~=staleRow)
copy()
eq(plays,6)
eq(top(),nil)
-- Existing player controls still receive taps. A long label wraps above them.
local event = require("ui/event")
local player = require("ui/widget/widget"):new{ disable_double_tap=false }
local taps=0
function player:onGesture() taps=taps+1; return true end
ui:show(player)
local waiting = {kind="start",title=("Longer text "):rep(7),
    player=function() return {x=840,y=1592,w=414,h=84} end}
local line=F.show(waiting,"waiting",hit)
k.ui.advance(.7)
check(line.dimen.h>90)
ui:sendEvent(event:new("Gesture",{ges="tap",pos={x=1200,y=1635}}))
eq(taps,1)
local cancel=line:control("cancel")
ui:sendEvent(event:new("Gesture",{ges="tap",pos={x=cancel.x+12,y=line.dimen.y+cancel.y+8}}))
eq(taps,1)
eq(top(),player)
ui:close(player)
-- A stale response and an unmeasured total cannot advance the UI.
local current=true
local obsolete={kind="wiki",title="Searching…",valid=function() return current end}
local old=F.show(obsolete,"waiting",hit)
current=false
local count=#hits
old:onBack()
eq(#hits,count)
eq(top(),nil)
local fallback={kind="percentage"}
local line1=F.show(fallback,"waiting")
local tick=plugin:_smilProgressUi(fallback)
local repaint=ui.forceRePaint
ui.forceRePaint=function() end
tick{phase="smil",current=1,total=0}
eq(line1.message,"Loading audiobook…")
tick{phase="smil",current=4,total=10}
eq(line1.message,"Loading audiobook… 40%")
tick{phase="smil",current=8,total=10}
eq(line1.message,"Loading audiobook… 80%")
ui.forceRePaint=repaint
F.show(fallback,"closed")
eq(top(),nil)
local prep={kind="prepare"}
local strip=F.show(prep,"waiting")
check(strip.toast)
eq(strip.dimen.h,14)
F.show(prep,"closed")
eq(top(),nil)

-- The panel owns its own card. No second dialog or timer competes.
local panel = {visible=true,refreshNarrationCard=function() end}
plugin.ui._kobo_panel=panel
plugin:_startReaderAudiobook(start,true,nil,nil,panel)
k.ui.advance(1)
eq(top(),nil)
local request=plugin:narrationWait()
request.run("cancel")
copy()
eq(plays,6)
eq(plugin:narrationWait(),nil)
plugin.ui._kobo_panel=nil
-- Stock close handling requests one full refresh of the clean book on
-- cancellation, and none when a prepared start does not show anything.
T.patch("2-reader-close-refresh")
local book = require("ui/widget/widget"):new{ name="ReaderUI", document=doc, covers_fullscreen=true, audiobook=plugin }
plugin.ui=book
ui:show(book)
local function fullCount()
    local full=0
    for _,d in ipairs(k.ui.refreshes) do
        if d.widget==book and type(d.mode)=="function" and d.mode()=="full" then full=full+1 end
    end
    return full
end
local baseline=#k.ui.refreshes
plugin:_startReaderAudiobook(play,true)
k.ui.advance(.3)
eq(#k.ui.refreshes,baseline)
plugin:_startReaderAudiobook(start,true)
k.ui.advance(.3)
eq(top().message,nil)
top():onBack()
k.ui.advance(1)
eq(top(),book)
eq(fullCount(),1)
ui:close(book)
-- Cancel and a stale From start never clear saved progress. Resume and a
-- fresh From start use the native file callbacks with the correct time.
T.upvalue(app._playAudioFile,"PLUGIN_PATH","/fixture/")
T.upvalue(app._playAudioFile,"T",function(fmt,arg) return (fmt:gsub("%%1",arg)) end)
T.module("ui/widget/confirmbox",{})
local saved, cleared, starts = 4360, 0, {}
plugin._getSavedPosition=function() return saved end
plugin._clearPosition=function() cleared=cleared+1 end
plugin._doPlayAudioFile=function(_,_,_,at) starts[#starts+1]=at end
for _,id in ipairs{"cancel","stale","primary","action2"} do
    plugin:_playAudioFile("fixture.m4b")
    local w=top()
    eq(w.spec.title,"Resume from 1:12:40?")
    if id=="stale" then
        book.document={}
        w:activate("action2")
        book.document=doc
    elseif id=="cancel" then w:onBack()
    else w:activate(id) end
    eq(top(),nil)
end
eq(cleared,0,"choosing From start alone must not discard progress")
eq(#starts,2)
eq(starts[1],4360)
eq(starts[2],0)
-- Limits, Cancel, the sign key and a stale draft on the shared keypad.
for _,spec in ipairs{{min=-60,max=60,step=.5},{min=0,max=100,step=5}} do
    local v=0
    spec.get=function() return v end
    spec.set=function(n) v=n end
    spec.label="Value"
    local w=N.edit(spec)
    w:activate("9"); w:activate("9"); w:activate("9"); w:activate("primary")
    eq(v,0)
    w:onBack()
    local edit=N.edit(spec)
    edit:activate("5")
    if spec.min<0 then edit:activate("sign") end
    edit:activate("primary")
    eq(v,spec.min<0 and -5 or 5)
    local changed=N.edit(spec)
    changed:activate("2")
    v=10
    changed:activate("primary")
    eq(v,10)
    changed:onBack()
end
-- A cold Play keeps the same request from parsing through the first
-- part. A canceled parser cannot pass its result to the next Play.
local worker, startsOfWorker, stops = {}, 0, 0
local load = app._loadOverlayInBackground
local env = getfenv(load)
setfenv(load,setmetatable({dofile=function(path)
    assert(path=="/fixture/overlayloader.lua")
    return {available=function() return true end,
        start=function(_,_,_,progress,finish)
            startsOfWorker=startsOfWorker+1
            worker={progress=progress,finish=finish}
            return {cancel=function() stops=stops+1 end}
        end}
end},{__index=env}))
plugin._removeOverlayCacheFor=function() end
plugin._openDocPath=function() return doc.file end
local function cold()
    check(plugin:_loadOverlayInBackground(doc.file,parser,{},start))
end
local before=plays
plugin:_startReaderAudiobook(cold,true)
k.ui.advance(.3)
local firstJob = worker
top():onBack()
eq(stops,1)
plugin:_startReaderAudiobook(cold,true)
k.ui.advance(.3)
local w=top()
firstJob.finish({})
eq(top(),w)
worker.progress(1,3)
worker.finish({})
k.ui.advance(.4)
eq(top(),w)
eq(w.message,"Loading audiobook…")
plugin:_startReaderAudiobook(cold,true)
eq(startsOfWorker,2)
copy()
eq(top(),nil)
eq(plays,before+1)
plugin:_loadOverlayInBackground(doc.file,parser,{prepare_only=true},function() error("old preparation ran") end)
check(top().toast)
plugin:_startReaderAudiobook(cold,true)
k.ui.advance(.3)
eq(startsOfWorker,3)
eq(#k.ui.windows(),1)
worker.finish(nil,"fixture failure")
eq(top().waitTitle,"Could not load the built-in audiobook.")
top():activate("primary")
k.ui.advance(.3)
eq(startsOfWorker,4)
worker.finish({})
copy()
eq(plays,before+2)
eq(top(),nil)
setfenv(load,env)
-- Repairs 1-5. Run each race on the stock UI clock, without sleeping.
plugin._doPlayAudioFile=nil
plugin.startAlignedAudioFromSelection=play
local function beginCopy()
    plugin:_startReaderAudiobook(start,true)
    k.ui.advance(0)
    return copy
end
for _,how in ipairs{"play-cancel","cancel","finish","finish-after-play"} do
    local n=plays
    local done=beginCopy()
    plugin:_playAfterSelectionCloses({})
    if how:find("play") then plugin:_startReaderAudiobook(play,true) end
    if how:find("cancel") then top():onBack() end
    done()
    k.ui.advance(.31)
    eq(plays,n+(how:find("cancel") and 0 or 1),"1 queued selection "..how)
end
local n=plays
local pending=beginCopy()
plugin._smil_by_file={ready={timing={}}}
plugin.media_sync.start=function() play(); return true end
plugin:_playAudioFile("ready")
pending()
eq(plays,n+1)
eq(plugin:narrationWait(),nil,"2 a jump retires the first wait")
plugin:_closeAudiobookStartNotice()
plugin._smil_by_file=nil

local fileStarts, accepted=0,false
local Engine=dofile(T.plugin().."/mediaengine.lua")
local ms=plugin.media_sync
local engine=ms.media_engine
engine.heardFrom=Engine.heardFrom
plugin._startAudioFile=function(_,path)
    fileStarts=fileStarts+1
    ms._chain_generation=fileStarts
    engine.current_path=path
    engine._pulse_clock={start=0,last=0}
    ms.state=accepted and "playing" or "stopped"
    return accepted
end
radio.isPowered=function() return false end
ready=false
plugin:_playAudioFile("fixture.m4b")
top():activate("action2")
k.ui.advance(0)
top():onBack()
power[2](true)
eq(cleared,0,"3 Cancel while Bluetooth is starting")
eq(fileStarts,0)
ready=true
plugin:_playAudioFile("fixture.m4b")
top():activate("action2")
k.ui.advance(4)
eq(cleared,0,"3 a failed start preserves the time")
check(top() and top():control("primary"),"6 false start must offer Retry")
accepted=true
if top() then top():activate("primary") end
k.ui.advance(0)
eq(cleared,0,"accepted From start is still silent")
engine._pulse_clock.last=.2
k.ui.advance(.3)
eq(cleared,1,"3 the first heard sample clears just once")
eq(fileStarts,2)
-- Audiobookshelf clears the item's key, even if it starts in another file.
plugin.setSetting=function() end
plugin._resolveAbsPlaylistStart=function() return "missing-part",1 end
local itemPath
plugin._clearPosition=function(_,path) itemPath=path end
for _,available in ipairs{false,true} do
    ready=available
    plugin:_playAbsItem("example","fixture.m4b",{},{{path="part-a"},{path="part-b"}})
    top():activate("action2")
    k.ui.advance(0)
    if not ready then top():onBack(); power[2](true) end
    eq(itemPath,nil,"Audiobookshelf waits for sound")
    engine._pulse_clock.last=.2
    k.ui.advance(.3)
    eq(itemPath,available and "fixture.m4b" or nil,"3 Audiobookshelf From start")
end
itemPath=nil
plugin:_doPlayAudioFile("silent.m4b",nil,0,nil,nil,"silent.m4b")
k.ui.advance(0)
ms.state="stopped"
ms._chain_generation=ms._chain_generation+1
engine._pulse_clock.last=1
k.ui.advance(.3)
eq(itemPath,nil,"a decoder that fails before sound keeps the old mark")

local stopped=0
plugin._sleep_timer_check=function()
    stopped=stopped+1
    plugin._sleep_timer_end=nil
    plugin:_cancelOverlayLoad("stopped")
end
n=plays
pending=beginCopy()
plugin._sleep_timer_end=os.time()-1
pending()
eq(plays,n,"4 expired timer before its next tick")
eq(stopped,1)
plugin._sleep_timer_end=nil
plugin._sleep_timer_check=nil
local probes=0
radio.cancelReadAlongBluetooth=function() end
radio.readAlongPulseSink=function() probes=probes+1; return ready end
radio.isPowered=function() return true end
n=plays
pending=beginCopy()
plugin:holdReadAlongBluetooth(false)
pending()
eq(probes,2,"5 route checked again on a manual switch")
eq(plays,n+1)
connected=nil
pending=beginCopy()
ready=false
pending()
pending()
eq(plays,n+1,"5 a lost route cannot play")
check(connected,"5 hand off to Choose a device")
ready=true
if connected then connected("new"); connected("new") end
k.ui.advance(0)
eq(plays,n+2,"5 connected once")
eq(top(),nil)
pending=beginCopy()
plugin._smil_by_file={ready={timing={}}}
ready=false
connected=nil
plugin:_playAudioFile("ready")
pending()
eq(plays,n+2,"5 jump after output loss")
check(connected)
ready=true
connected("replacement")
k.ui.advance(0)
eq(plays,n+3)
plugin._smil_by_file=nil
n=plays
-- 6. The blocking path must also close its strip before offering Retry.
local theme=package.loaded.kobo_theme
package.loaded.kobo_theme=nil
plugin._loadOverlayInBackground=function() return false end
local noTiming={hasTimingCache=function() return false end,loadFromEpub=function() return nil,"Unreadable timing" end}
ui.forceRePaint=function() end
plugin:_startReaderAudiobook(function() plugin:_loadOverlayTiming(doc.file,noTiming,{},play) end,true)
k.ui.advance(5)
check(top() and top():control("primary"),"6 percentage failure")
if top() then
    check(plugin._start_failure.help=="Unreadable timing","5 percentage failure shows parser cause")
    top():onBack()
end
local retried
plugin:_loadOverlayTiming(doc.file,noTiming,{prepare_only=true},function(prepare,loaded)
    check(prepare and loaded.parser==noTiming)
    retried=loaded.timing
end)
check(top() and top():control("primary"),"6 prepare only failure")
noTiming.loadFromEpub=function() return {"ready"} end
top():activate("primary")
check(retried and retried[1]=="ready")
eq(top(),nil)
package.loaded.kobo_theme=theme
ui.forceRePaint=repaint
plugin._loadOverlayInBackground=nil
check(type(plugin.showAudioFailure)=="function","6 audio error adapter")
if plugin.showAudioFailure then
    plugin:showAudioFailure("Output failed",play)
    k.ui.advance(4)
    check(top() and top():control("primary"))
    top():activate("primary")
    k.ui.advance(0)
    eq(plays,n+1)
end
-- 7-8. Outside is inert, Hide leaves the result available.
for _,case in ipairs{{"wiki","waiting"},{"task","paused"}} do
    local request={kind=case[1],title="Working…"}
    local count=#hits
    local window=F.show(request,case[2],hit)
    window:onGesture{ges="tap",pos={x=0,y=0}}
    eq(#hits,count,"7 outside cannot change the job")
    eq(top(),window,"7 outside cannot dismiss")
    F.show(request,"closed")
end
for _,state in ipairs{"failed","complete","no_results"} do
    local request={kind="absdown",title="Downloading…",failure="Could not download.",result="Saved.",retry=true}
    F.show(request,"waiting",hit):activate("hide")
    eq(F.show(request,"waiting"),nil)
    local result=F.show(request,state,hit)
    check(result and result==top(),"8 after Hide: "..state)
    if result then result:onBack() end
end
-- 9. The separator belongs to the whole footnote, not to its last line.
local fixture={ getPageMargins=function() return {left=42,right=42} end }
local pixels={}
local color={getColor8=function(self) return self end}
function pixels:getPixel(x,y)
    color.a=((y==1390 and x>=42 and x<222) or (x>=60 and x<=560 and y>=1560 and y<1610)
        or (x>=60 and x<=560 and y>=1400 and y<1560 and (y-1400)%40<26)) and 0 or 255
    return color
end
check(F.clearTop and F.clearTop(pixels,fixture,1590,1264,1680)<1390,"9 clear through footnote separator")
check(F.clearTop and F.clearTop(pixels,nil,1590,1264,1680)<1560,"9 clear the whole line")
local long={kind="start",title="Preparando la narración original del capítulo seleccionado del audiolibro…",
    player=function() return {x=840,y=1592,w=414,h=84} end}
local line2=F.show(long,"waiting",hit)
k.ui.advance(.71)
check(line2.wrapped and line2.wrapped:find("\n") and not line2.wrapped:match("\n%S+$"),"9 balance Spanish")
F.show(long,"closed")
local problem=F.show({kind="start",failure="Could not start the audiobook.",retry=true,help="Try again."},"failed",hit)
eq(problem.dimen.y+problem.dimen.h,1658,"10 low failure")
eq(problem.spec.actions[1].label,"Close")
problem:onBack()
check(F.editor,"10 shared number row")
if F.editor then
    local value=40
    local edit=F.editor(N,{label="Surrounding text",help="100% keeps normal text.",min=0,max=100,step=5,
        get=function() return value end,set=function(v) value=v end,format=function(v) return v.." %" end})
    edit:activate("plus")
    eq(value,40)
    edit:onBack()
    eq(value,40)
    edit=F.editor(N,{label="Narration timing offset",help="+ delays the highlight.",min=-60,max=60,step=.5,
        get=function() return value end,set=function(v) value=v end,format=function(v) return v.." s" end})
    edit:activate("minus")
    edit:activate("primary")
    eq(value,39.5)
    local spec={label="Surrounding text",help="100% keeps normal text.",min=0,max=100,step=5,
        get=function() return value end,set=function(v) value=v end,format=function(v) return v.." %" end}
    value=100
    edit=F.editor(N,spec)
    edit:activate("plus")
    edit:activate("primary")
    eq(top(),edit)
    edit:activate("value")
    local keypad=top()
    eq(keypad.spec.title,spec.label)
    keypad:activate("5"); keypad:activate("primary")
    eq(top(),edit)
    eq(value,100)
    value=60
    edit:activate("primary")
    eq(value,60)
    edit:onBack()
end
-- A failed jump must retry the new file including its requested offset.
local oldStarts, restarted = 0,nil
local oldCopy
local function oldPart()
    plugin:_waitForFirstPart("old",nil,function() oldStarts=oldStarts+1 end)
    oldCopy=copy
end
local copied=false
parser.partReady=function(_,path) return path=="old" or copied end
parser.copyPart=function() return false end
plugin._smil_by_file={latest={timing={{fragment_id="chosen"}}}}
plugin._smil_playlist={{path="latest"}}
ms.start=function(_,path,_,_,_,_,_,at) restarted={path,at}; return true end
plugin:_startReaderAudiobook(oldPart,true)
k.ui.advance(0)
plugin:_playAudioFile("latest",nil,nil,{start_at=42})
copied=true
top():activate("primary")
k.ui.advance(0)
oldCopy()
eq(oldStarts,0,"1 replaced copy cannot come back")
check(restarted and restarted[1]=="latest" and restarted[2]==42,"1 retry keeps the jump")
plugin:_closeAudiobookStartNotice()
plugin._smil_by_file=nil
-- A real selected start must not write the requested sentence at acceptance.
local writes={}
plugin._saveAlignedPosition=function(_,book,path,at) writes[#writes+1]={book,path,at} end
plugin._isFinishedMark=function() return false end
plugin._hideReturnToReadAloudButton=function() end
plugin._smilChapterTitle=function() return "Chapter" end
plugin._readerXPointer=function() return false end
plugin._ensureBtMediaControl=function() end
T.upvalue(app._startSmilPlayback,"Device",k.device)
ms.start=function(_,path,timing,_,_,_,_,at)
    ms._chain_generation=ms._chain_generation+1
    ms.timing_data=timing
    engine.current_path=path
    engine._pulse_clock={start=at,last=at}
    engine.getPosition=function(e) return e._pulse_clock.last end
    ms.state="playing"
    return true
end
ms.navigateToSentenceEntry=function() end
local cue={audio_path="chosen",start_time=25,end_time=30,fragment_id="chosen",text_doc="section"}
plugin:_startSmilPlayback(doc.file,cue,false,{}, {parser=parser,timing={cue}})
eq(#writes,0,"2 no mark on acceptance")
plugin:_saveCurrentAlignedProgress()
eq(#writes,0,"2 no checkpoint before sound")
engine._pulse_clock.last=25.4
plugin:_replaceFinishedMark(engine:heardFrom())
plugin:_replaceFinishedMark(engine:heardFrom())
eq(#writes,1,"2 one heard sentence")
check(writes[1] and writes[1][2]=="chosen" and writes[1][3]==25,"2 first audible mark")
ms.state="stopped"
-- Both forms reserve their own full control rectangle.
for _,bar in ipairs{
    {visible=true,dimen={x=0,y=1260,w=1264,h=420},isExpanded=function() return true end,
        getTallBar=function() return {dimen={x=0,y=1200,w=1264,h=480}} end},
    {visible=true,_minimized=true,dimen={x=840,y=1592,w=414,h=84}},
} do
    ms.playback_bar=bar
    beginCopy()
    k.ui.advance(.8)
    local wait=top()
    local d=bar.getTallBar and bar:getTallBar().dimen or bar.dimen
    check(wait.dimen.y+wait.dimen.h<=d.y,"3 no overlap with the player")
    wait:onBack()
end
ms.playback_bar=nil
-- A rule at the wrong place, the wrong width, or without a note cannot erase content.
local function pageRule(y0,length,lines)
    return {getPixel=function(_,x,y)
        local ink=y==y0 and x>=42 and x<42+length
        for _,line in ipairs(lines) do ink=ink or (x>=60 and x<560 and y>=line and y<line+34) end
        color.a=ink and 0 or 255
        return color
    end}
end
for _,page in ipairs{pageRule(700,180,{1560}),pageRule(1450,1150,{1560}),pageRule(1450,180,{}),
        pageRule(1450,180,{1470,1520})} do
    check(F.clearTop(page,fixture,1590,1264,1680)>=1550,"4 unrelated line remains")
end
local foot=pageRule(1450,180,{1470,1520,1570,1620})
check(F.clearTop(foot,fixture,1590,1264,1680)<1450,"4 touched note makes room")
-- An unavailable output offers the native device choice, never a blind start.
local choices=0
plugin.openHeadphonePicker=function() choices=choices+1 end
for i,message in ipairs{"No Bluetooth audio device connected.",
        "Turning Bluetooth on. Connect a device, then press Play.",
        "Reconnecting the audio device. Try Play again once connected."} do
    plugin:showAudioFailure(message,function() choices=choices-1 end)
    eq(top().spec.actions[2].label,"Choose a device","5 choose an output")
    top():activate("primary")
    k.ui.advance(0)
    eq(choices,i)
end
-- Exercise the real backend only as far as sink selection. No process is started.
local output,queries=nil,0
local backend=setmetatable({plugin=plugin,current_path="chosen",_attachDeviceVolume=function(_,sink)
    output=sink; error("test reached output")
end},{__index=Engine})
radio.hasNativePulse=function() return true end
radio.readAlongPulseSink=function() queries=queries+1; return "output"..queries end
local function backendStart() pcall(backend._playFfmpegPipe,backend,1) end
plugin:_startReaderAudiobook(function() plugin:_waitForFirstPart("chosen",nil,backendStart) end,true)
k.ui.advance(0)
copy()
eq(queries,2,"6 initial and post-copy route only")
eq(output,"output2")
backendStart()
eq(queries,3,"6 no old output left")
eq(output,"output3")
-- The decoder failure handoff sees Stop change the engine and the generation.
check(plugin.decoderFailed,"7 decoder failure handoff")
if plugin.decoderFailed then
    local retried
    ms.STATE.STOPPED="stopped"
    ms.stop=function()
        plugin:_cancelOverlayLoad("stopped")
        plugin:_saveCurrentAlignedProgress()
        ms.state="stopped"
        ms._chain_generation=ms._chain_generation+1
        engine.current_path=nil
        engine._pulse_clock=nil
    end
    local startAudio=ms.start
    ms.playlist_files={{path="first"},{path="original"}}
    ms.current_playlist_idx=2
    for _,last in ipairs{25,28,29,30} do
        startAudio(ms,"chosen",{cue},nil,nil,nil,nil,25)
        engine._pulse_clock.last=last
        local m=#writes
        retried=nil
        ms.start=function(_,path,timing,_,_,list,original,at)
            eq(timing[1],cue,"7 timing kept")
            eq(original,"original","7 playlist key")
            eq(list[2].path,"original","7 playlist kept")
            retried={path,at}
            return true
        end
        engine.getPosition=function() return 0 end -- worker has stopped, the clock holds the last sample
        check(not plugin:decoderFailed(ms,ms._chain_generation-1,"Obsolete"),"7 ignore an earlier decoder")
        check(plugin:decoderFailed(ms,ms._chain_generation,"Decoder stopped"))
        eq(#writes,m+(last>25 and 1 or 0),"7 save only heard progress")
        if last>25 then eq(writes[#writes][3],last,"7 keep the final sample") end
        if last==29 then ms._chain_generation=ms._chain_generation+1 end
        top():activate("primary")
        if last==30 then ms._chain_generation=ms._chain_generation+1 end
        k.ui.advance(0)
        if last>=29 then eq(retried,nil,"7 newer generation")
        else check(retried and retried[1]=="chosen" and retried[2]==last,"7 exact retry") end
    end
    -- A decoder can reject From start synchronously, before start() returns.
    local originalStart=plugin._startAudioFile
    plugin._startAudioFile=function()
        startAudio(ms,"part-b",{},nil,nil,nil,nil,0)
        plugin:decoderFailed(ms,ms._chain_generation,"Decoder stopped")
        return false
    end
    ms.start=startAudio
    plugin:_doPlayAudioFile("part-b",nil,0,nil,nil,"original")
    k.ui.advance(0)
    eq(itemPath,nil,"7 no From start write on synchronous failure")
    top():activate("primary")
    k.ui.advance(0)
    engine._pulse_clock.last=.3
    k.ui.advance(.2)
    eq(itemPath,"original","7 Retry still owns From start after immediate failure")
    plugin._startAudioFile=originalStart
end
-- Pause before sound. Run the actual pause, resume, sync tick and Stop
-- against a clock whose first sample advances only when the test says so.
local Sync=dofile(T.plugin().."/mediasync.lua")
local function idle() end
local polls,clears=0,0
local stream={BACKENDS=Engine.BACKENDS,pause=idle,resume=idle,stop=idle,
    getPosition=function(e) return e._pulse_clock.last end,
    heardFrom=function(e) polls=polls+1; return Engine.heardFrom(e) end}
local session=Sync:new{plugin=plugin,media_engine=stream,_startPositionPoller=idle,
    _refreshPlaybackTimeUi=idle,_updateHighlightAtTime=idle,_checkAutoAdvance=idle,
    _releaseMiniBarSpace=idle,refreshCueForView=idle,navigateToSentenceEntry=idle}
plugin.media_sync=session
plugin.getSetting=function(_,_,default) return default end
plugin.bt_manager=nil
plugin._copyPartsBehind=idle
plugin._clearPosition=function(_,path) eq(path,"from-start"); clears=clears+1 end
function session:start(path,timing,_,_,_,_,at)
    self._chain_generation=self._chain_generation+1
    self.timing_data=timing
    self.overlay_mode=path=="chosen"
    stream.current_path=path
    stream._pulse_clock={start=at,last=at}
    self:_setState(self.STATE.PLAYING)
    self:_startSyncLoop(self._chain_generation)
    self:_publishPlayState(true)
    return true
end
plugin._startAudioFile=function(_,path) return session:start(path,{},nil,nil,nil,nil,0) end
for _,kind in ipairs{"file","sentence"} do
    for _,how in ipairs{"resume","stop","cancel","replace","close"} do
        local saved,clearedBefore=#writes,clears
        local before=saved+clearedBefore
        local what=kind.." / pause before sound / "..how
        if kind=="file" then
            plugin:_doPlayAudioFile("file",nil,0,nil,nil,"from-start")
        else
            plugin:_startSmilPlayback(doc.file,cue,false,{}, {parser=parser,timing={cue}})
        end
        session:pause()
        local paused=polls
        k.ui.advance(2)
        eq(polls,paused,what.." never polls while paused")
        eq(#writes+clears,before,what.." keeps the old time")
        if how=="stop" then session:stop()
        elseif how=="cancel" then plugin:_cancelOverlayLoad("canceled")
        elseif how=="replace" then session:start(stream.current_path,session.timing_data,nil,nil,nil,nil,stream._pulse_clock.start)
        elseif how=="close" then plugin._bt_closed=true; plugin:_cancelOverlayLoad("document closed") end
        session:resume()
        k.ui.advance(.25)
        eq(#writes+clears,before,what.." no sound yet")
        stream._pulse_clock.last=stream._pulse_clock.start+.2
        k.ui.advance(.6)
        eq(clears,clearedBefore+(how=="resume" and kind=="file" and 1 or 0),what.." clears only From start")
        eq(#writes,saved+(how=="resume" and kind=="sentence" and 1 or 0),what.." saves only the requested sentence")
        if how=="resume" and kind=="sentence" then eq(writes[#writes][3],25,what.." keeps the sentence") end
        plugin._bt_closed=nil
        session:stop()
    end
end
T.finish()
