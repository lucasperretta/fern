-- run-host:
-- covers: forks/audiobook.koplugin/audiobookplayer.lua forks/audiobook.koplugin/icons/lucide-fine/*.svg
-- covers: forks/audiobook.koplugin/miniicon.lua
-- tier: read-along
-- The minified player and the classic bar, painted with stock's own drawing code:
-- the play circle's outline, the corner's opacity over the page, taps, holds and
-- seek controls, the leading Return to narration control, its guard against a quick
-- second tap, and the classic bar's title and clock through stock's TextWidget.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local stock = T.stock()
local S = T.use("player"){ width = 600, height = 800, scale = function(n) return n end, bb = "stock" }
local BB, Widget, Geom, dirty, scheduled = S.BB, S.Widget, S.Geom, S.dirty, S.scheduled
local icon=S.load("miniicon.lua")
local btn=icon("play_arrow",30,30,nil,true,BB.COLOR_WHITE,21,15)
T.check(btn[1].dimen.w==28 and btn[1][1].width==21)
T.check(btn.radius==15 and btn.circle, "play/pause sits in a circle")
T.check(icon("pause",57,57,nil,true,nil,21,28).circle, "an odd size (half rounded down) is still a circle")
T.check(icon("add",30,30,nil,true).radius==6 and not icon("add",30,30).radius, "default frame radius, none unframed")
local initial=btn[1][1];btn:setSymbol("play_arrow");T.check(btn[1][1]==initial)
btn:setSymbol("pause");T.check(btn[1][1]~=initial and initial.freed)
T.check(btn[1][1].file:match("/icons/lucide%-fine/pause%.svg$"))
local f=assert(io.open(btn[1][1].file));T.check(f:read("*a"):find("<svg"));f:close()
do
    -- The circle's outline is closed at every size and border, in night
    -- mode and with a theme color inside: nothing outside it reaches the
    -- center without crossing black (a 4-connected flood), and from 2 px
    -- up there is black a degree at a time halfway through its thickness.
    local theme=BB.ColorRGB32(250,240,220,255)
    for _,d in ipairs{24,30,31,56,57,84} do
        for _,bw in ipairs{1,2,3} do
            for _,night in ipairs{false,true} do
                local ring=icon("pause",d,d,nil,true,night and BB.COLOR_WHITE or theme,21,math.floor(d/2))
                ring.bordersize=bw
                local bb=BB.new(d+4,d+4,BB.TYPE_BBRGB32)
                bb:paintRect(0,0,d+4,d+4,BB.Color8(0x88))
                if night then bb:setInverse(1) end
                ring:paintTo(bb,2,2)
                local where=("ring %d/%d%s"):format(d,bw,night and " night" or "")
                local seen,todo,n={},{{0,0}},d+4
                while #todo>0 do
                    local q=table.remove(todo)
                    local x,y=q[1],q[2]
                    if x>=0 and y>=0 and x<n and y<n and not seen[y*n+x] and bb:getPixel(x,y):getColor8().a~=0 then
                        seen[y*n+x]=true
                        todo[#todo+1]={x+1,y};todo[#todo+1]={x-1,y};todo[#todo+1]={x,y+1};todo[#todo+1]={x,y-1}
                    end
                end
                local c=math.floor(2+d/2)
                T.check(not seen[c*n+c], where..": the outline has a gap")
                for deg=0,bw>1 and 359 or -1 do
                    local a=math.rad(deg)
                    local px=math.floor(2+d/2+(d/2-bw/2)*math.cos(a))
                    local py=math.floor(2+d/2+(d/2-bw/2)*math.sin(a))
                    T.check(bb:getPixel(px,py):getColor8().a==0, where..": gap at "..deg.." degrees")
                end
                if night then
                    T.check(bb:getPixel(c,c):getColor8().a==0xFF, where..": filled inside")
                else
                    T.check(bb:getPixel(c,c):getColorRGB32().r==250, where..": theme color inside")
                end
                T.check(bb:getPixel(2,2):getColor8().a==(night and 0x77 or 0x88), where..": corners outside untouched")
                ring:free();bb:free()
            end
        end
    end
end
local Player=S.load("audiobookplayer.lua")
local opts,pauses,behind,focus={},0,{},0
local p=setmetatable({width=600,height=800,dimen=Geom:new{x=0,y=756,w=600,h=44},visible=true,_minimized=true,
    _mini_height=44,start_minimized=true,_tiny=false,is_playing=true,_corner_button=btn,
    plugin={getSetting=function(_,k,default) return opts[k] or default end, setSetting=function(_,k,v) opts[k]=v end}, on_refocus=function()focus=focus+1 end,
    on_play_pause=function()pauses=pauses+1 end,
    _mini_play_pause=icon("pause",30,30),_mini_refocus=icon("expand_more",30,30),
    _mini_bar=Widget:new{},_isEink=function()return true end,
    _dispatchGestureBelow=function(_,e) behind[#behind+1]=e.args[1].ges;return true end,
},Player)
local function gesture(type,x,y)
    return S.gesture(p,type,x,y)
end
T.check(p:_miniCornerActionIcon()=="expand_more")
p:_onMiniCornerAction()
T.check(p._tiny and opts.corner_audio_player and p.dimen.x==564 and p.dimen.y==764 and p.dimen.w==30 and p.alpha==0.4)
T.check(dirty[#dirty].region.w==600 and dirty[#dirty].region.h==44)
local canvas=BB.new(600,800,BB.TYPE_BBRGB32)
canvas:paintRectRGB32(0, 0, 600, 800, BB.ColorRGB32(100,150,200,255))
function btn:paintTo(bb,x,y)
    self.last_paint={x,y}
    bb:paintRect(x+1,y+1,1,1,BB.COLOR_BLACK)
end
p:paintTo(canvas,0,0)
T.check(btn.last_paint[1]==0 and btn.last_paint[2]==0 and not p._mini_bar.last_paint)
do
    local pixel=canvas:getPixel(565,765)
    T.check(pixel.r==60 and pixel.g==90 and pixel.b==120, "40% black over RGB background")
    T.check(canvas:getPixel(564,764).b==200 and canvas:getPixel(563,764).r==100, "preserve corners and outside pixels")
end
opts.corner_player_opacity=100
p:refreshCornerOpacity();p:paintTo(canvas,0,0)
T.check(p.alpha==1 and btn.last_paint[1]==564 and btn.last_paint[2]==764)
opts.corner_player_opacity=40;p:refreshCornerOpacity()
canvas:free()
T.check(gesture("tap",10,790) and pauses==0 and behind[1]=="tap")
T.check(gesture("double_tap",20,100) and pauses==0 and behind[2]=="double_tap")
T.check(gesture("tap",580,785) and pauses==1 and p._tiny)
T.check(gesture("double_tap",580,785) and pauses==2 and p._tiny)
p:setPlaying(false)
local glyph=dirty[#dirty].region
T.check(btn.symbol=="play_arrow" and dirty[#dirty].mode=="ui" and p.alpha==0.4)
T.check(glyph.x==570 and glyph.y==770 and glyph.w==17 and glyph.h==17)
p:setPlaying(true);T.check(btn.symbol=="pause" and dirty[#dirty].region.h==glyph.h)
local before_loading=#dirty
-- Fern's loading bar (R72) follows the loading line: sliding without a
-- count, filled from the count (the line's or the caller's), gone with it.
local loading_bar={}
package.loaded.fern_loading_bar={
    set=function(key,value) loading_bar[#loading_bar+1]={"set",key,value} end,
    stop=function(key) loading_bar[#loading_bar+1]={"stop",key} end,
}
p:setLoadingText("Loading")
T.check(btn.symbol=="hourglass" and #dirty==before_loading+1 and p.alpha==0.4)
T.check(loading_bar[1][1]=="set" and loading_bar[1][2]=="audiobook" and loading_bar[1][3]==nil)
p:setLoadingText("Loading 2 / 8")
T.check(btn.symbol=="hourglass" and #dirty==before_loading+1, "Loading counts should not flash the corner")
T.check(loading_bar[2][1]=="set" and loading_bar[2][3]==0.25)
p:setLoadingText("Loading 2 / 8",3,4)
T.check(loading_bar[3][3]==0.75)
p:setLoadingText(nil)
T.check(btn.symbol=="pause" and #dirty==before_loading+2 and p.alpha==0.4)
T.check(loading_bar[4][1]=="stop" and loading_bar[4][2]=="audiobook" and #loading_bar==4)
package.loaded.fern_loading_bar=nil
before_loading=#dirty
p:setReturnHint(true);T.check(p._return_hint_active and #dirty==before_loading)
p:setReturnHint(false);T.check(not p._return_hint_active and #dirty==before_loading)
local n=#dirty;p:setPlaying(true);T.check(#dirty==n)
p.width,p.height=800,600;p:_applyMinimizedGeometry()
T.check(p.dimen.x==764 and p.dimen.y==564)
T.check(gesture("hold",779,579) and not p._tiny and opts.corner_audio_player==false and p.alpha==nil)
T.check(gesture("hold_pan",220,200) and #behind==2)
T.check(gesture("hold_release",220,200) and #behind==2 and not p._hold_on_bar)
p:paintTo({},0,0); T.check(p._mini_bar.last_paint[1]==0 and p._mini_bar.last_paint[2]==556)
p._return_hint_active=true;T.check(p:_miniCornerActionIcon()=="my_location");p:_onMiniCornerAction();T.check(focus==1)
-- The corner button stays at its original coordinates when seek controls are
-- present: they sit in one pill left of it (4 end padding, two 32 segments,
-- a 6 gap to the circle).
local back = icon("seek-back-15",32,30,nil,false,nil,21)
local forward = icon("seek-forward-15",32,30,nil,false,nil,21)
p._corner_seek = Widget:new{ { back, forward } }
p._corner_seek_width, p._corner_pad, p._corner_gap = 64, 4, 6
local jumps = {}
p.on_skip_back = function(seconds) jumps[#jumps+1] = -seconds end
p.on_skip_forward = function(seconds) jumps[#jumps+1] = seconds end
p:_setTiny(true)
T.check(p.dimen.x==686 and p.dimen.w==108 and p:_cornerButtonX()==764 and p.alpha==0.4)
opts.corner_skip_back = 30
p:refreshCornerSkipIcons()
T.check(back.symbol=="seek-back-30" and forward.symbol=="seek-forward-15")
for _, dir in ipairs{"back","forward"} do
    for _, seconds in ipairs{15,30} do
        local svg = assert(io.open(T.plugin().."/icons/lucide-fine/seek-"..dir.."-"..seconds..".svg"))
        T.check(svg:read("*a"):find("<path"))
        svg:close()
    end
end
T.check(gesture("tap",710,580) and jumps[1]==-30)
T.check(gesture("double_tap",730,580) and jumps[2]==15 and #jumps==2)
T.check(gesture("tap",762,580) and #jumps==2 and #behind==3, "the gap before the circle passes through")
T.check(gesture("tap",688,580) and jumps[3]==-30, "the pill's rounded end belongs to its first segment")
table.remove(jumps)
local chapters, timers = 0, 0
p.onChapterList = function() chapters = chapters + 1 end
p.onSleepTimer = function() timers = timers + 1 end
T.check(gesture("hold",710,580) and p._tiny and chapters == 1 and timers == 0)
T.check(gesture("hold_release",710,580) and not p._hold_on_bar and #jumps == 2)
T.check(gesture("hold",730,580) and p._tiny and chapters == 1 and timers == 1)
T.check(gesture("hold_release",730,580) and not p._hold_on_bar and #jumps == 2)
p.onChapterList, p.onSleepTimer = nil, nil
p:setLoadingText("Loading")
for _, kind in ipairs{"tap","double_tap"} do
    T.check(gesture(kind,710,580) and #jumps==2, "Back does nothing while it loads")
    T.check(gesture(kind,730,580) and #jumps==2, "Skip does nothing while it loads")
end
-- Play is the one control that answers then: its tap still reaches
-- main.lua, which calls off or answers a start.
T.check(btn.symbol=="hourglass", "the button shows the hourglass while it loads")
do
    local taps=pauses
    T.check(gesture("tap",779,579) and pauses==taps+1, "a tap on Play counts while it loads")
    T.check(gesture("double_tap",779,579) and pauses==taps+2, "a double tap on it too")
    p:setLoadingText(nil)
    T.check(gesture("tap",779,579) and pauses==taps+3, "and Play afterwards")
end
p:setPlaying(false)
T.check(dirty[#dirty].region.x==770 and dirty[#dirty].region.w==17)
local combined=BB.new(800,600,BB.TYPE_BBRGB32)
combined:paintRectRGB32(0,0,800,600,BB.ColorRGB32(100,150,200,255))
p:paintTo(combined,0,0)
T.check(btn.last_paint[1]==78 and p._corner_seek.last_paint[1]==4)
do
    local pixel=combined:getPixel(765,565)
    T.check(pixel.r==60 and pixel.g==90 and pixel.b==120)
end
combined:free()
T.check(gesture("hold",779,579) and not p._tiny)
-- The one-row bar's own Back and Skip: nothing while it loads either. Its
-- Play answers, as on the corner form.
do
    local row, y = 0, p:_miniBarY() + 10
    local function button(x)
        return {dimen={x=x,y=y,w=30,h=20}, callback=function() row = row + 1 end}
    end
    p._mini_back, p._mini_forward = button(200), button(240)
    p:setLoadingText("Loading")
    local waiting=#scheduled
    for _, kind in ipairs{"tap","double_tap"} do
        T.check(gesture(kind,210,y+5) and row==0, "Back: a "..kind.." does nothing while it loads")
        T.check(gesture(kind,250,y+5) and row==0, "Skip: a "..kind.." does nothing while it loads")
    end
    T.check(#scheduled==waiting, "and nothing is left for later")
    local play, was, taps = p._mini_play_pause, p._mini_play_pause.dimen, pauses
    play.dimen = Geom:new{x=280,y=y,w=30,h=20}
    T.check(gesture("tap",295,y+5) and pauses==taps+1, "a tap on Play counts while it loads")
    T.check(gesture("double_tap",295,y+5) and pauses==taps+2, "a double tap on it too")
    play.dimen = was
    p:setLoadingText(nil)
    T.check(row==0, "the taps do not count once it has loaded")
    T.check(gesture("tap",210,y+5) and gesture("tap",250,y+5) and row==2, "and back afterwards")
    T.check(gesture("double_tap",210,y+5) and gesture("double_tap",250,y+5) and row==4, "a double tap too")
    p._mini_back, p._mini_forward = nil, nil
end
-- Leading Return to narration control in the fully minimized player.
p._return_hint_active=false
local ret=icon("my_location",30,30,nil,false,nil,21)
p._corner_return=ret
p:_setTiny(true)
T.check(p.dimen.x==686 and p.dimen.w==108, "no leading control while the page shows the narration")
local before=#dirty
p:setReturnHint(true)
T.check(p.dimen.x==656 and p.dimen.w==138 and p:_cornerButtonX()==764, "control grows leftward, transport stays")
T.check(#dirty==before+1 and dirty[#dirty].mode=="ui" and dirty[#dirty].obj=="all")
local r=dirty[#dirty].region
T.check(r.x==656 and r.w==138 and r.y==564 and r.h==30, "repaint covers old and new bounds")
p:setReturnHint(true);T.check(#dirty==before+1, "unchanged state requests no refresh")
local c2=BB.new(800,600,BB.TYPE_BBRGB32)
p:paintTo(c2,0,0)
T.check(ret.last_paint[1]==4 and p._corner_seek.last_paint[1]==34 and btn.last_paint[1]==108)
-- The pill: one frame behind the segments, a thin divider between each two,
-- stopping short of the top and bottom edges; the circle stands apart.
local lines={}
p._corner_pill=Widget:new{}
p._corner_divider=Widget:new{dimen={w=1,h=14}}
function p._corner_divider:paintTo(_,x,y) lines[#lines+1]={x,y} end
p._corner_divider_inset=8
p:paintTo(c2,0,0)
T.check(p._corner_pill.width==102 and p._corner_pill.last_paint[1]==0 and p._corner_pill.last_paint[2]==0)
T.check(#lines==2 and lines[1][1]==34 and lines[2][1]==66 and lines[1][2]==8 and lines[2][2]==8,
    "dividers between return, back and forward, inset from the edges")
T.check(btn.last_paint[1]==108 and btn.last_paint[1]>p._corner_pill.width, "play/pause outside the pill")
p._corner_pill,p._corner_divider=nil,nil
c2:free()
local f0,j0,b0,pz=focus,#jumps,#behind,pauses
T.check(gesture("tap",670,580) and focus==f0+1 and pauses==pz and #jumps==j0, "tap returns without touching playback")
T.check(gesture("double_tap",680,580) and focus==f0+2)
T.check(gesture("tap",760,580) and #behind==b0+1, "gap passes through to the page")
T.check(gesture("tap",710,580) and #jumps==j0+1 and jumps[#jumps]==-30, "seek still works beside the control")
T.check(gesture("tap",779,579) and pauses==pz+1)
T.check(gesture("hold",670,580) and p._tiny and p._hold_on_bar)
T.check(gesture("hold_release",670,580) and not p._hold_on_bar)
p:setPlaying(not p.is_playing);T.check(dirty[#dirty].region.x==770, "play glyph region unchanged")
before=#dirty
p:setReturnHint(false)
T.check(p.dimen.x==686 and #dirty==before+1 and dirty[#dirty].region.x==656 and dirty[#dirty].region.w==138, "hiding repaints the exposed page")
p:setReturnHint(false);T.check(#dirty==before+1, "idle matched page requests no refresh")
p.visible=false;p:setReturnHint(true);T.check(#dirty==before+1 and p.dimen.x==656, "hidden player updates layout without refresh")
p.visible=true;p:setReturnHint(false)
-- A quick second tap after the control hid on its own tap stays with the player.
p:setReturnHint(true)
local hide_on_refocus=p.on_refocus
p.on_refocus=function() focus=focus+1 p:setReturnHint(false) end
f0,b0=focus,#behind
T.check(gesture("tap",670,580) and focus==f0+1 and p.dimen.x==686)
T.check(gesture("tap",670,580) and focus==f0+1 and #behind==b0, "second tap is not a page turn")
local j1=#jumps
T.check(gesture("tap",688,580) and #behind==b0 and #jumps==j1, "a quick tap where the control was is not a skip")
T.check(#scheduled==1);scheduled[1].fn();table.remove(scheduled,1)
T.check(gesture("tap",670,580) and #behind==b0+1, "the page gets taps again after the guard")
p:setReturnHint(true);T.check(gesture("tap",670,580) and p.on_refocus and focus==f0+2)
p:onCloseWidget();T.check(#scheduled==0 and not p._return_swallow, "closing drops the guard")
-- A failed return keeps the control and arms no guard.
local f1=focus;p.on_refocus=function() focus=focus+1 end;p:setReturnHint(true)
T.check(gesture("tap",670,580) and focus==f1+1 and p.dimen.x==656 and #scheduled==0 and not p._return_swallow)
p:_swallowReturnTaps({x=0,y=0,w=1,h=1});p:_dropReturnSwallow()
T.check(#scheduled==0 and not p._return_swallow, "rotation and resize drop the guard")
p:setReturnHint(false)
p.on_refocus=hide_on_refocus

do
    -- Use stock's TextWidget and its real paint/layout path. Only the font
    -- metrics and glyph painter stand in for the Kobo's native libraries.
    local frontend = stock .. "/frontend/"
    local function loadStock(name)
        package.loaded[name] = dofile(frontend .. name .. ".lua")
        return package.loaded[name]
    end
    S.k.settings.use_xtext = false
    S.Screen.getWidth = function() return 800 end
    package.loaded["ui/size"].padding.small = 1
    package.loaded["ui/bidi"] = { mirroredUILayout = function() return false end }
    package.loaded.dbg = { guard = function() end }
    package.loaded.util = {}
    package.loaded["ui/font"] = { getAdjustedFace = function(_, face, bold) return face, bold end }
    local painted = {}
    package.loaded["ui/rendertext"] = {
        sizeUtf8Text = function(_, _, _, _, text) return { x = #text * 6 } end,
        renderUtf8Text = function(_, _, x, baseline, _, text, _, _, _, width)
            painted[text] = { x = x, y = baseline - 9, w = width, h = 14 }
        end,
    }
    loadStock("optmath")
    loadStock("ui/widget/eventlistener")
    loadStock("ui/widget/widget")
    loadStock("ui/widget/container/widgetcontainer")
    local Center = loadStock("ui/widget/container/centercontainer")
    local VerticalGroup = loadStock("ui/widget/verticalgroup")
    local TextWidget = loadStock("ui/widget/textwidget")
    local face = { ftsize = { getHeightAndAscender = function() return 12, 8 end } }

    p._tiny, p._minimized = false, true
    p._mini_height, p.height = 44, 600
    p:_applyMinimizedGeometry()
    p._mini_title = TextWidget:new{ text = "Chapter", face = face }
    p._mini_time = TextWidget:new{ text = "0:01 / 3:40", face = face }
    p._mini_bar = Center:new{
        dimen = Geom:new{ w = p.width, h = p._mini_height },
        p:_keepMiniCenter(VerticalGroup:new{ align = "center", p._mini_title, p._mini_time }),
    }
    local opened = 0
    p._restore = function() opened = opened + 1 end
    local function tapText(text)
        local d = assert(painted[text], text .. " was painted")
        return gesture("tap", d.x + math.floor(d.w / 2), d.y + math.floor(d.h / 2))
    end
    p:paintTo({}, 0, 0)
    T.check(gesture("tap", 470, 580) and opened == 0, "empty classic bar space does not expand")
    T.check(tapText("Chapter") and opened == 1, "title expands in one tap")
    T.check(tapText("0:01 / 3:40") and opened == 2, "clock expands in one tap")
    local classic_focus = focus
    p._return_hint_active = true
    p:_fitMiniTitle("Return to read-aloud")
    p:paintTo({}, 0, 0)
    T.check(tapText("0:01 / 3:40") and opened == 3, "clock still expands with the return hint showing")
    T.check(tapText("Return to read-aloud") and focus == classic_focus + 1 and opened == 3,
        "tapping the painted return title refocuses without opening the player")
end
T.finish()
