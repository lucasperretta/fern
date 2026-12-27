-- KOBO_RENDER_SCRIPT=phase9/l.lua. Narration and other waits on the shared widgets.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = pcall(function()
require("setupkoenv")
step("env")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
KOBO_COLOR = true
local BB = require("ffi/blitbuffer")
local W, H = 1264, 1680
local fakeDevice = { display_dpi = 300, model = "Kobo_monza" }
local screen = require("ffi/framebuffer_dummy"):new{ device = fakeDevice, debug = function() end }
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
screen.bb:fill(BB.COLOR_WHITE)
screen.isColorEnabled = function() return KOBO_COLOR end
fakeDevice.screen = screen
local power = { getCapacity = function() return 72 end, isCharging = function() return false end,
    isCharged = function() return false end, getBatterySymbol = function() return "" end }
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, hasFrontlight = true,
    canUseWAL = true, isKobo = true, hasGSensor = true }
setmetatable(fakeDevice, { __index = function(_, k)
    if k == "input" then return { group = { Back = { "Back" }, PgFwd = { "RPgFwd" }, PgBack = { "RPgBack" },
        Cursor = {}, Any = {}, }, fake_event_args = {} } end
    if k == "getPowerDevice" then return function() return power end end
    if yes[k] then return function() return true end end
    return function() return false end
end })
package.loaded.device = fakeDevice
step("device"); require("document/canvascontext"):init(fakeDevice)
local Geom = require("ui/geometry")
screen.getSize = function() return Geom:new{ w = W, h = H } end
local UIManager = require("ui/uimanager")
local b64chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function b64(data)
    local out = {}
    for i = 1, #data, 3 do
        local a, b, c = data:byte(i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        local s = ""
        for j = 3, 0, -1 do
            local idx = math.floor(n / 64 ^ j) % 64
            s = s .. b64chars:sub(idx + 1, idx + 1)
        end
        if not b then s = s:sub(1, 2) .. "==" elseif not c then s = s:sub(1, 3) .. "=" end
        out[#out + 1] = s
    end
    return table.concat(out)
end
local function emit(name, bb)
    local path = "/tmp/" .. name .. ".png"
    (bb or screen.bb):writePNG(path)
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    os.remove(path)
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
    step("rendered " .. name)
end
local Theme = dofile("/patches/KoboTheme.lua")
local Window = dofile("/patches/FernWindow.lua")
local Number = dofile("/patches/FernNumber.lua")
local Wait = dofile("/patches/FernWait.lua")
local function noop() end
UIManager.show, UIManager.setDirty = noop, noop
UIManager.close = function(_,win) win:onCloseWidget() end
local cases = {
    {"find","Searching…","No results in the document"}, {"findslow","Searching…","The expression has an error."},
    {"dict","Looking up “harbor”…","No results"}, {"wiki","Searching Wikipedia…","Couldn’t search Wikipedia."},
    {"trans","Translating…","Translation failed."}, {"abslib","Loading items…","Failed to load items."},
    {"abssearch","Searching for “tide”…","Search failed."}, {"absdown","Downloading…","Download failed for file 2."},
    {"absprog","Syncing progress…","Sync failed."}, {"opdsdown","Downloading…","Could not save the file."},
    {"opdssync","Downloading…","Some books were not downloaded."}, {"opdslists","Synchronizing lists…","Couldn’t sync the lists."},
    {"cloudmany","Downloading files…","1 of 3 files was not downloaded."}, {"wikisave","Saving the article…","The article was not saved."},
    {"dictdown","Downloading…","Download failed."}, {"wificon","Connecting to Wi-Fi…","Couldn’t connect to Wi-Fi."},
    {"wifisign","Signing in…","Couldn’t connect to Wi-Fi."}, {"bton","Turning Bluetooth on…","Couldn’t turn Bluetooth on."},
    {"btcon","Connecting…","Couldn’t connect to the device."}, {"btscan","Looking for devices…","Couldn’t scan for devices."},
    {"covers","Reading book details…","Extraction didn’t start."}, {"clock","Synchronizing time…","Couldn’t get the time."},
    {"task","Working…","The task didn’t finish."},
}
for _,land in ipairs{false,true} do
    W,H = land and 1680 or 1264, land and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W,H,BB.TYPE_BBRGB32)
    for _,night in ipairs{false,true} do
        screen.night_mode = night
        screen.bb:setInverse(night and 1 or 0)
        Theme.invalidate()
        local prefix = (land and "land-" or "up-")..(night and "night-" or "light-")
        step(prefix)
        local function paint(name,win,job)
            if SECOND_REPAIRS and not (name=="long-en" or name=="long-es" or name=="bottom"
                    or name=="rule" or name=="note" or name=="parser" or name:match("^audio")) then
                if job then Wait.show(job,"closed") else win:free() end
                return
            end
            if LAYOUT_CHECK and not (name=="long-en" or name=="long-es" or name=="audio"
                    or name=="dim" or name=="offset") then
                if job then Wait.show(job,"closed") else win:free() end
                return
            end
            local page=job and (job.kind=="start" or job.kind=="percentage")
            screen.bb:fill(BB.COLOR_WHITE)
            if page then
                local Text=require("ui/widget/textwidget")
                local Font=require("ui/font")
                local function line(text,y,size)
                    local t=Text:new{face=Font:getFace("NotoSerif-Regular.ttf",size),text=text,max_width=W-84}
                    t:paintTo(screen.bb,42,y)
                    t:free()
                end
                local foot=name=="long-es" or name=="p40" or name=="note"
                local bottom=job.player and job.player().y or H
                job.document={getPageMargins=function() return {left=42,right=42,bottom=10} end}
                for i=0,10 do
                    local y=H-111-i*64
                    if y<bottom-56 and (not foot or y<H-330) then line("The lantern cast a circle of light across the wooden pier.",y,18) end
                end
                if name=="rule" then screen.bb:paintRect(42,H-510,math.floor(W/7),1,BB.COLOR_BLACK) end
                if foot then
                    screen.bb:paintRect(42,H-278,math.floor(W/7),1,BB.COLOR_BLACK)
                    for i=1,5 do
                        local y=H-306+i*48
                        if y<bottom-40 then line("A note about the tide and the lights at the harbor.",y,14) end
                    end
                end
            end
            if job and job.strip and job.strip~=win then job.strip:paintTo(screen.bb,0,0) end
            win:paintTo(screen.bb,0,0)
            local d = win.dimen
            assert(d.x>=0 and d.y>=0 and d.x+d.w<=W and d.y+d.h<=H, name.." off screen")
            for _,c in ipairs(win.controls) do
                assert(c.x>=0 and c.x+c.w<=d.w and c.y>=0 and c.y+c.h<=d.h, name.." "..c.id)
            end
            screen.bb:setInverse(0)
            if page then
                if name=="long-es" or name=="p40" or name=="note" then
                    assert(win.cleared.y<H-278,"footnote partly visible")
                end
                if name=="rule" then assert(win.cleared.y>H-180,"unrelated rule removed") end
                if job.player then
                    assert(win.cleared.y+win.cleared.h==job.player().y and d.y+d.h<=job.player().y,"player covered")
                end
                local crop=BB.new(W,700,BB.TYPE_BBRGB32)
                crop:blitFrom(screen.bb,0,0,0,H-700,W,700)
                emit(prefix..name,crop)
                crop:free()
            else
                local crop=BB.new(d.w,d.h,BB.TYPE_BBRGB32)
                crop:blitFrom(screen.bb,0,0,d.x,d.y,d.w,d.h)
                emit(prefix..name,crop)
                crop:free()
            end
            screen.bb:setInverse(night and 1 or 0)
            if job then Wait.show(job,"closed") else win:free() end
        end
        local states=SECOND_REPAIRS and {"long-en","long-es","bottom","rule","note"} or REPAIRS_ONLY and {"mark","long-en","long-es","p40"} or
            {"quiet","mark","again","long-en","long-es","prepare","p0","p40","p80"}
        for _,id in ipairs(states) do
            local percent = tonumber(id:match("^p(%d+)"))
            local job = {kind=percent and "percentage" or id=="prepare" and "prepare" or "start",percent=percent}
            if id=="bottom" then
                job.player=function() return {x=0,y=H-395,w=W,h=395} end
            elseif id:find("long") then
                job.title=id=="long-en" and "Loading the original narration for the selected chapter of the audiobook…"
                    or "Preparando la narración original del capítulo seleccionado del audiolibro…"
                job.player=function() return {x=W-420,y=H-88,w=410,h=84} end
            end
            local win=Wait.show(job,"waiting",noop)
            if job.delay and id~="quiet" then
                UIManager:unschedule(job.delay)
                job.delay()
            end
            if id=="again" then Wait.show(job,"again") end
            paint(id,win,job)
        end
        for i,c in ipairs(cases) do
            for _,state in ipairs(REPAIRS_ONLY and {"failed"} or {"waiting","count","failed","paused"}) do
                if state~="paused" or c[1]=="task" or c[1]=="covers" or c[1]=="wikisave" or c[1]=="cloudmany" then
                    local job = {kind=c[1],title=c[2],failure=c[3],retry=i>3 and i~=21,
                        help=i<=3 and "Try fewer words." or "Check Wi-Fi, then tap Retry."}
                    if state=="count" or state=="paused" then
                        job.current,job.total=2,12
                        job.detail=land and "Los días más largos del año en el faro de la costa sur"
                            or "The longest days of the year at the lighthouse on the southern shore"
                    end
                    local which = state=="count" and "waiting" or state
                    if state=="failed" and (i==1 or i==3) then which="no_results" end
                    local win = Wait.show(job,which,noop)
                    paint(c[1].."-"..state,win,job)
                end
            end
        end
        local failure={kind="start",failure="Could not start the audiobook.",help="Try again.",retry=true}
        paint("failure",Wait.show(failure,"failed",noop),failure)
        local parser={kind="start",failure="Could not load the built-in audiobook.",help="Unreadable timing",retry=true}
        paint("parser",Wait.show(parser,"failed",noop),parser)
        for _,problem in ipairs{
            {"audio","Audio playback failed: No Bluetooth audio device connected.","Choose a device to listen."},
            {"audio-reconnect","The audio device isn’t connected.","Fern is reconnecting it for you. Play works again once it’s connected."},
            {"audio-on","No audio device chosen yet.","Fern is turning Bluetooth on. Choose a device to listen."},
        } do
            local audio={kind="start",failure=problem[2],help=problem[3],retry=true,retry_label="Choose a device",
                player=function() return {x=W-420,y=H-88,w=410,h=84} end}
            paint(problem[1],Wait.show(audio,"failed",noop),audio)
        end
        local hidden={kind="absdown",title="Downloading…",result="Saved."}
        Wait.show(hidden,"waiting",noop):activate("hide")
        paint("complete",Wait.show(hidden,"complete",noop),hidden)
        if not REPAIRS_ONLY then
        paint("resume",Window.frame{title="Resume from 1:12:40?",body="Tide Tables and Other Observations at Sea\nChapter 4",
            actions={{label="Cancel",cancel=true},{label="From start"},Window.primary("Resume",noop)}})
        paint("wake",Window.question{title="Read-along is off",consequence="No audio device connected.",
            cancel={label="Close"},primary=Window.primary("Choose a device",noop)})
        end
        paint("plugin",Window.question{icon="book-action-warning",title="Audiobook Read-Along did not start",consequence="bridge.lua:41",
            cancel={label="Close"},primary=Window.primary("Generate bug report",noop)})
        if not REPAIRS_ONLY then
        paint("unavailable",Window.notice{title="No narration in this book",text="Use Play unaligned audiobook to play a separate audio file."})
        paint("stripped",Window.notice{title="This copy has no narration",text="Download the book again from Storyteller to get the full copy."})
        paint("word",Window.notice{title="No aligned narration at this word",text="Hold another word nearby."})
        end
        paint("book",Window.notice{title="Could not open the book",text="Along the Coast.epub",
            icon="book-action-warning",cancel={label="Close"}})
        paint("offset",Wait.editor(Number,{label="Narration timing offset",get=function() return 0 end,set=noop,
            step=.5,min=-60,max=60,default=0,help="+ delays the highlight.",format=function(v) return string.format("%+.1f s",v) end}))
        paint("dim",Wait.editor(Number,{label="Surrounding text",get=function() return 40 end,set=noop,
            step=5,min=0,max=100,help="100% keeps normal text.",format=function(v) return v.." %" end}))
    end
end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR "..tostring(err)))
