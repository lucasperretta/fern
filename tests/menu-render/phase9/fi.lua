-- KOBO_RENDER_SCRIPT=phase9/fi.lua. Use the panel and reader widgets with invented text.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = xpcall(function()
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
local lfs=require("libs/libkoreader-lfs")
local Font = require("ui/font")
step("env")

-- Fonts: the stock monospace (keyboard keys, list page numbers) and symbol
-- fonts, when staged; otherwise Noto Sans stands in.
do
    local dir = "/patches/fern-render-fonts/"
    if lfs.attributes(dir .. "DroidSansMono.ttf", "mode") == "file" then
        local rel = "../patches/fern-render-fonts/"
        for _, key in ipairs({ "scfont", "hpkfont", "infont", "smallinfont" }) do
            Font.fontmap[key] = rel .. "DroidSansMono.ttf"
        end
        for i, name in pairs(Font.fallbacks) do
            if name == "nerdfonts/symbols.ttf" and lfs.attributes(dir .. "symbols.ttf", "mode") == "file" then
                Font.fallbacks[i] = rel .. "symbols.ttf"
            elseif name:match("^freefont/") and lfs.attributes(dir .. name:sub(10), "mode") == "file" then
                Font.fallbacks[i] = rel .. name:sub(10)
            end
        end
        step("fonts: stock monospace and symbol fonts staged")
    else
        for _, key in ipairs({ "scfont", "hpkfont", "infont", "smallinfont" }) do
            Font.fontmap[key] = "NotoSans-Regular.ttf"
        end
        step("fonts: DroidSansMono not staged, Noto Sans stands in for monospace text")
    end
end
local Theme = dofile("/patches/KoboTheme.lua")
local Panel=dofile("/patches/KoboMenuPanel.lua")
local Find=dofile("/patches/2-fern-reading-find.lua")
local Search=dofile("/patches/FernBookSearch.lua")
local source={
    "On the morning the tide went out for good, Nell took a brass key down to the harbor. A gull stood on the lock gate with one foot tucked inside its feathers.",
    "The baker left the harbor before dawn. He carried a paper bag in each hand and tucked a folded map under his arm. At the corner he stopped to watch the lamps go out.",
    "Halfway across the bridge she heard music. It came from a radio in the little green boat tied to the harbor wall. Someone had left a coat on the seat.",
    "A stone stair led down from the café to the water. The bottom step was dark with weed, and from there she could see the harbor lights reflected in the cabin windows.",
    "The harbour master walked across the pier.",
}
local function noop() end
local function search(query,book)
    return Search.scan(query,function(push,finish)
        for i,s in ipairs(book) do push(s,({3,7,14,16,41})[i]); finish() end
    end,5000,noop)
end
assert(#search("cafe",source)==2)
assert(#search("café",{"CAFÉ","CAFÉ"})==2)
assert(#search("дождь",{"Дождь"})==1)
-- The words of the host test, with the reader's own utf8proc.
for _,case in ipairs{
    {"harbor","The har\u{AD}bor light.","harbor",0},{"har\u{AD}bor","The harbor light.","harbor",0},
    {"office","The o\u{FB03}ce door.","o\u{FB03}ce",0},{"o\u{FB03}ce","The office door.","office",0},
    {"phoenix","A ph\u{153}nix rose.","ph\u{153}nix",0},
    {"\u{6D77}","\u{5F7C}\u{306F}\u{6D77}\u{8FBA}\u{306E}\u{753A}\u{3067}\u{6D77}\u{3092}\u{898B}\u{305F}\u{3002}","\u{6D77}",0,2},
    {"\u{6D77}\u{8FBA}","\u{5F7C}\u{306F}\u{6D77}\u{8FBA}\u{306E}\u{753A}\u{3067}\u{6D77}\u{3092}\u{898B}\u{305F}\u{3002}","\u{6D77}\u{8FBA}",0},
    {"\u{304B}","\u{304C}",nil,nil,0},
    {"lighthouse","The light-house door.","light|house",1},{"lighthouse","The light\u{2010}house door.","light|house",1},
    {"light house","The lighthouse door.","lighthouse",1},
    {"sea","The sea\u{B9}\u{B2} was calm.","sea",0},
} do
    local found=search(case[1],{case[2]})
    assert(#found==(case[5] or 1),case[1].." in "..case[2]..": "..#found)
    for _,hit in ipairs(found) do
        local parts={}
        for _,mark in ipairs(hit.marks) do parts[#parts+1]=hit.text:sub(mark[1],mark[2]) end
        assert(table.concat(parts,"|")==case[3] and hit.group==case[4],case[1].." marks "..table.concat(parts,"|"))
    end
end
local clock=require("ui/time").monotonic
local ffi=require("ffi")
local util=require("ffi/util")
local function memory(pid)
    local file=io.open("/proc/"..pid.."/status")
    if not file then return 0 end
    local text=file:read("*a")
    file:close()
    return tonumber(text:match("VmHWM:%s+(%d+)")) or 0
end
local function open(name,html,layout)
    local file=assert(io.open("/tmp/"..name,"w"))
    file:write(html)
    assert(file:close())
    local doc=require("document/credocument"):new{file="/tmp/"..name}
    if layout then doc:setupDefaultView() end
    assert(doc:loadDocument())
    if layout then doc:setBlockRenderingFlags(layout) end
    doc:setStatusLineProp("1")
    doc:render()
    doc:gotoPage(1)
    return doc
end
-- One search from start to end, in a child as on the Kobo, without the page.
local function ranked(doc,query,done)
    local state,queue,hits={layout=0},{},nil
    local schedule={scheduleIn=function(_,seconds,fn) queue[#queue+1]={fn,seconds} end,unschedule=function() end}
    local book={document=doc,rolling=true,toc={getTocIndexByPage=noop,getTocTitleByPage=function() return "" end}}
    local t=clock()
    local stop=Search.request(state,book,schedule,clock,query,5000,nil,function() return true end,
        function(_,found) hits=found or false end)
    while hits==nil do
        local action=assert(table.remove(queue,1),"lost callback")
        util.usleep(math.floor(action[2]*1000000))
        action[1]()
        if done and done(state,stop,queue) then return end
    end
    local elapsed=clock()-t
    Search.release(state)
    return hits,elapsed
end
local function places()
    local doc=open("places.html",[[<html><head><style>.d{float:left} .h{display:none}</style></head><body>
<p>The sea<sup>12</sup> was <i>har</i>bor &amp; &lt;light-<b>house</b>&gt;. H<sub>2</sub>O on the 1<sup>st</sup>.</p>
<p><span class="d">O</span>nce a har&#173;bor<br/>line o&#xFB03;ce</p><p class="h">secret</p>
<p><ruby>&#26481;<rt>&#12392;&#12358;</rt>&#20140;<rt>&#12365;&#12423;&#12358;</rt></ruby>&#12391;</p>
<table><tr><td>gull</td><td>anchor</td></tr></table></body></html>]])
    for query,expected in pairs{sea="sea",harbor="har,har",lighthouse="light",once="O",office="o\u{FB03}ce",
            ["1st"]="1",h2o="H",["\u{6771}\u{4EAC}"]="\u{6771}",anchor="anchor"} do
        local texts={}
        for _,hit in ipairs((ranked(doc,query))) do
            local text=assert(doc:getTextFromXPointer(hit.start))
            local at=tonumber(hit.start:match("%d+$"))
            local letters={}
            for letter in text:gmatch("[^\128-\191][\128-\191]*") do letters[#letters+1]=letter end
            local word=table.concat(letters,"",at+1):match("^[%w\128-\255]+"):gsub("\194\173.*","")
            texts[#texts+1]=word
            assert(hit.page==doc:getPageFromXPointer(hit.start))
        end
        assert(table.concat(texts,",")==expected,query.." at "..table.concat(texts,","))
    end
    assert(#ranked(doc,"secret")==0,"text that is not shown")
    doc=open("ruby.html","<html><body><p>The <ruby>harbor<rt>port</rt></ruby> beside a <ruby>wall<rt>side</rt></ruby>.</p></body></html>")
    local port=ranked(doc,"port")
    assert(#port==1 and doc:getTextFromXPointers(port[1].start,port[1]["end"])=="port","annotations apart")
    step("places verified")
end
-- Pages that begin with an annotation, and table rows that go on on the next
-- page: each result is on the page CREngine gives for it.
local function begins()
    local WEB=0x7FFFFFFF -- the reader's own layout mode for a new book
    local parts={}
    for i=1,120 do
        local p={}
        for j=1,20+i%50 do
            p[j]=j%3==1 and "<ruby>\u{6D77}<rt>\u{3046}\u{307F}</rt></ruby>\u{3068}" or "\u{6E2F}\u{306E}\u{706F}\u{3092}"
        end
        parts[i]="<p>"..table.concat(p).."</p>"
    end
    local function right(doc,query,least)
        local hits=ranked(doc,query)
        assert(#hits>=least,query.." "..#hits)
        for _,hit in ipairs(hits) do
            local page=doc:getPageFromXPointer(hit.start)
            assert(hit.page==page,query.." on "..tostring(hit.page)..", not "..page..": "..hit.start)
        end
    end
    local doc=open("annotations.html","<html><body>"..table.concat(parts).."</body></html>",WEB)
    local found=0
    for n=2,doc:getPageCount() do if doc:getPageXPointer(n):find("/rt",1,true) then found=found+1 end end
    assert(found>1,"no page begins with an annotation")
    for _,query in ipairs{"\u{6D77}","\u{6E2F}","\u{3046}\u{307F}"} do right(doc,query,1000) end
    local function cell(count)
        return "<td>"..("<p>calm seas and a soft breeze at the harbor carried the boats</p>"):rep(count).."</td>"
    end
    doc=open("table.html","<html><body><p>first</p><table>"..("<tr>"..cell(100)..cell(20)..cell(120).."</tr>"):rep(4)
        .."</table><p>"..("The harbor. "):rep(300).."</p></body></html>",WEB)
    assert(doc:getPageCount()>4)
    right(doc,"harbor",1260)
    step("page starts verified")
end
-- Paragraphs side by side. Four and ten times as many take about four and
-- ten times as long.
local function growth()
    local times={}
    for _,count in ipairs{2000,8000,20000} do
        local parts={"<html><body>"}
        for i=1,count do
            parts[#parts+1]="<p>Calm seas and a soft breeze carried the boats home as the lights came on beside the old stone "
                ..(i%100==0 and "harbor" or "bridge").." .</p>"
        end
        parts[#parts+1]="</body></html>"
        local doc=open("side-"..count..".html",table.concat(parts))
        local hits,elapsed=ranked(doc,"harbor")
        -- The faster of two runs, for other work on the same computer.
        elapsed=math.min(elapsed,(select(2,ranked(doc,"harbor"))))
        assert(#hits==count/100)
        for _,hit in ipairs(hits) do assert(hit.page==doc:getPageFromXPointer(hit.start),"page") end
        step(string.format("paragraphs %d, %d pages: %d us",count,doc:getPageCount(),elapsed))
        times[#times+1]=elapsed
        if count==20000 then
            local ticks,pid=0,nil
            ranked(doc,"harbor",function(state,stop,queue)
                ticks=ticks+1
                if ticks<20 then return end
                local children=io.open("/proc/self/task/"..ffi.C.getpid().."/children")
                pid=children and tonumber(children:read("*a"):match("%d+"))
                if children then children:close() end
                local t=clock()
                stop()
                step("cancel "..(clock()-t).." us, child "..tostring(pid))
                assert(ffi.C.waitpid(-1,nil,1)==-1,"the child is not collected")
                local before=#queue
                for _,action in ipairs(queue) do action[1]() end
                assert(#queue==before,"woken after cancel")
                Search.release(state)
                return true
            end)
            assert(ticks==20)
        end
    end
    assert(times[2]<times[1]*6 and times[3]<times[1]*16,"grows faster than the book")
end
local function measure(panel,row,ui)
    -- Closing the books above takes 100 ms and more. Not during a callback.
    collectgarbage()
    collectgarbage()
    local parts={}
    local file={write=function(_,...) for _,part in ipairs{...} do parts[#parts+1]=part end end}
    file:write("<html><body><p>harbor at dawn. Star<i>board</i> tonight.</p>")
    for i=1,9999 do
        if i%100==1 then file:write("<div>") end
        file:write("<p>Calm seas and a soft breeze carried the boats home as the lights came on beside the old stone ",
            i%100==0 and "harbor" or "bridge"," .</p>")
        if i%100==0 or i==9999 then file:write("</div>") end
    end
    file:write("<p>A brass key by the harbour. We came to the café by the wharf outside.</p></body></html>")
    local doc=open("sample.html",table.concat(parts))
    step("page count "..doc:getPageCount().." "..tostring(doc:getPageXPointer(1)))
    local old=ui.document
    ui.document,ui.rolling,ui.paging=doc,true,nil
    local start=doc:getXPointer()
    local probe=doc:findAllText("^[\\s\\S]+",false,0,5,true,1)
    step("probe "..tostring(probe and probe[1].matched_text))
    local sample=probe[1]
    local function pixels()
        local bb=BB.new(W,H,BB.TYPE_BB8)
        doc._document:drawCurrentPage(bb,false,false,false,false)
        local data=BB.tostring(bb)
        bb:free()
        return data
    end
    doc:clearSelection()
    local plain=pixels()
    assert(doc:getTextFromXPointers(sample.start,sample["end"],true)==sample.matched_text)
    local highlighted=pixels()
    local changed={}
    for i=1,#plain do
        if plain:byte(i)~=highlighted:byte(i) then changed[#changed+1]=i end
    end
    step("changed pixels "..#changed)
    assert(#changed>100,"highlight not drawn")
    step("measuring "..doc:getPageCount().." pages, selection visible")
    panel:updateItems()
    row=panel.parts.rows[1].widget
    -- Linux maps its framebuffer MAP_SHARED. A heap buffer instead incurs
    -- copy-on-write faults on the first repaint after every fork.
    local C=ffi.C
    local bytes=W*H*4
    local fb=C.mmap(nil,bytes,bit.bor(C.PROT_READ,C.PROT_WRITE),
        bit.bor(C.MAP_SHARED,C.MAP_ANONYMOUS),-1,0)
    assert(fb~=ffi.cast("void *",-1))
    local display=BB.new(W,H,BB.TYPE_BBRGB32,fb)
    display:fill(BB.COLOR_WHITE)
    local state=ui.search._fern_passages
    local schedule,spawn=UIManager.scheduleIn,util.runInSubProcess
    local queue,pid={},nil
    UIManager.scheduleIn=function(_,seconds,fn) queue[#queue+1]={fn,seconds} end
    local fork_us
    util.runInSubProcess=function(fn)
        local t=clock()
        pid=spawn(fn)
        fork_us=clock()-t
        return pid
    end
    local position=doc.getTextFromXPointers
    function doc:getTextFromXPointers() error("reader selection touched") end
    local root=ffi.C.getpid()
    local find=doc.getHTMLFromXPointer
    function doc:getHTMLFromXPointer(...)
        assert(ffi.C.getpid()~=root)
        return find(self,...)
    end
    local function run(query)
        local peak,high,polls=0,0,0
        state.query=query
        local before=memory("self")
        local t=clock()
        row:activate("search")
        local submit=clock()-t
        local last
        while state.pending do
            local action=assert(table.remove(queue,1),"lost callback")
            util.usleep(math.floor(action[2]*1000000))
            local t0=clock()
            action[1]()
            last=clock()-t0
            high=math.max(high,last)
            polls=polls+1
            if pid and polls%5==0 then peak=math.max(peak,memory(pid)) end
            if pid and polls==10 then
                local score=io.open("/proc/"..pid.."/oom_score_adj")
                local stat=io.open("/proc/"..pid.."/stat")
                assert(score and stat,"child already gone")
                assert(score:read("*n")==1000,"not the first to go")
                assert(stat:read("*a"):match("%) %S (.*)"):match("^"..("%S+ "):rep(15).."(%S+)")=="19","priority")
                score:close()
                stat:close()
                step("child stands back")
            end
            if polls%5000==0 then step("still running "..(clock()-t).." us") end
            assert(clock()-t<120000000,"timeout")
        end
        local result=state.result
        local elapsed=clock()-t
        local t0=clock()
        row:paintTo(display,190,243)
        local paint=clock()-t0
        local again=clock()
        row:paintTo(display,190,243)
        local repeat_time=clock()-again
        local private=clock()
        row:paintTo(screen.bb,190,243)
        step("repeat paint "..repeat_time.." us, private buffer "..(clock()-private).." us")
        step(string.format("%s hits %d elapsed %d submit %d fork %d longest %d final %d paint %d reader %d->%d child %d KiB",
            query,result and #result.items or -1,elapsed,submit,fork_us or -1,high,last,paint,before,memory("self"),peak))
        assert(result and result.query==query,"worker failed")
        assert(row:control("hit1") and row:control("options") and row:control("search"))
        assert(row.items[1].widget and row.items[1].widget.info,"layout was not prepared by the child")
        local after=pixels()
        local kept=0
        for _,i in ipairs(changed) do
            if after:byte(i)==highlighted:byte(i) then kept=kept+1 end
        end
        step("selection pixels retained "..kept.."/"..#changed)
        assert(doc:getXPointer()==start and kept==#changed,"selection changed")
        local data=ffi.cast("uint32_t*",state.data)
        step("cache "..data[0].." bytes, results "..(data[1]-16777216))
        return result.items
    end
    local first=run("harbor")
    assert(#first==101)
    function doc:getHTMLFromXPointer() error("read twice") end
    local second=run("harborx")
    assert(#second==100)
    local star=run("starboard")
    assert(#star==1)
    local late=run("cafe")
    assert(#late==5000 and late[1].score==0)
    assert(position(doc,star[1].start,star[1]["end"])=="Starboard")
    display:free()
    C.munmap(fb,bytes)
    UIManager.scheduleIn,util.runInSubProcess=schedule,spawn
    Find.passages.event(ui.search,"onCloseDocument")
    ui.document,ui.rolling,ui.paging=old,nil,true
    panel:updateItems()
    step("selection and formatted word verified")
end
local top
UIManager.show=function(_,w) top=w; if w.onShow then w:onShow() end end
UIManager.close=function(_,w) if w.onCloseWidget then w:onCloseWidget() end; top=nil end
UIManager.setDirty=noop
UIManager.getNthTopWidget=noop
local s={gotoResultsItem=noop,restorePageView=noop,onShowFulltextSearchInput=noop,onShowFindAllResults=noop}
local toc={ getTocIndexByPage=function(_,page) return (type(page)=="string" or page<=7) and 1 or 2 end,
    getTocTitleByPage=function(_,page) return (type(page)=="string" or page<=7) and "Low tide" or "The crossing" end,
    getFullTocTitleByPage=function() return {"The coast","Low tide"} end }
local ui={search=s,toc=toc,paging=true,document={getPageCount=noop,getPageTextBoxes=noop,nativeToPageRectTransform=noop},
    getCurrentPage=function() return 3 end}
local screens=dofile("/patches/kobo-menu-screens.lua")(Panel)
local tabs=Panel.build("reader",ui,{{{id="fulltext_search",text="Fulltext search"},
    {id="fulltext_search_findall_results",text="Results"}}},{tabs=screens.reader(ui)})
local group
for _,item in ipairs(tabs[1]) do if item.fern_find then group=item end end
assert(group, "Book opens Find in book")
for _,land in ipairs({false,true}) do
    W,H=land and 1680 or 1264,land and 1264 or 1680
    screen.bb:free()
    screen.bb=BB.new(W,H,BB.TYPE_BBRGB32)
    for _,night in ipairs({false,true}) do
        screen.night_mode=night
        screen.bb:setInverse(night and 1 or 0)
        Theme.set("palette","sage")
        Theme.invalidate()
        local prefix=(land and "land-" or "up-")..(night and "night-" or "light-")
        local panel=Panel.Panel:new{host="reader",ui=ui,top=117,tab_item_table=tabs,exit_item={text="Exit"}}
        panel:onMenuSelect(group)
        local row=panel.parts.rows[1].widget
        local function scene(name)
            screen.bb:fill(BB.COLOR_WHITE)
            panel:paintTo(screen.bb,0,0)
            if top then top:paintTo(screen.bb,0,0) end
            screen.bb:setInverse(0)
            emit(prefix..name)
            screen.bb:setInverse(night and 1 or 0)
        end
        local function set(query,book)
            local items=search(query,book or source)
            local state=s._fern_passages
            state.query=query
            state.result=query~="" and {query=query,index=1,offset=0,origin=3,all=items,items=items} or nil
            state.last=state.result
            row:refresh()
        end
        if not land and not night then
            places()
            begins()
            growth()
            measure(panel,row,ui)
            row=panel.parts.rows[1].widget
        end
        set("harb")
        row:activate("field")
        assert(row:control("options")==nil == land)
        assert(#panel.parts.rail==(land and 4 or 7))
        local keyboard=top
        local height=keyboard.dimen.h
        keyboard.dimen.h=height+66
        assert(keyboard.inputbox.parent.onKeyboardHeightChanged,"missing keyboard message")
        keyboard.inputbox.parent:onKeyboardHeightChanged()
        if land then scene("height") else panel:paintTo(screen.bb,0,0) end
        local exit=panel.parts.rail[#panel.parts.rail].widget
        assert(exit.dimen.y+exit.dimen.h<=H-top.dimen.h)
        if land then
            local old=panel.parts.rail[1].widget
            row:onGesture{ges="swipe",direction="north",pos=Geom:new{x=10,y=200,w=1,h=1}}
            assert(panel.parts.rail[1].widget~=old)
        end
        local previous=s._fern_passages.result
        top.inputbox:addChars("or")
        assert(s._fern_passages.result==previous,"old passages inactive")
        assert(s._fern_passages.query=="harbor")
        top.inputbox:addChars((" on the water"):rep(7).."END")
        assert(top.inputbox.top_line_num>1,"hidden cursor")
        assert(row:control("hit1"),"old result lost its target")
        if not land then scene("typing-end") end
        row:activate("search")
        assert(#panel.parts.rail==7)
        row:activate("cancel")
        panel:onCloseWidget()
    end
end
end,debug.traceback)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR "..tostring(err)))
