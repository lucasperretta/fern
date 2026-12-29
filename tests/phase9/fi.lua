-- run-host:
-- covers: patches/FernBookSearch.lua patches/FernFindInBook.lua patches/2-fern-reading-find.lua
-- covers: patches/KoboActionSheet.lua
-- tier: everyday
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local function assert(value, message) return T.check(value, message or "passage match") end
local ffi = require("ffi")
-- The computer has no utf8proc. These are its answers for the characters used
-- here. The render repeats the words below with the real library.
do
    local bit = require("bit")
    local LETTER, MARK, NUMBER, HYPHEN, OTHER = 2, 6, 11, 27, 18
    local known = {[0xAD]={HYPHEN}, [0x153]={LETTER}, [0xFB03]={LETTER,compat={0x66,0x66,0x69}},
        [0x304C]={5,parts={0x304B,0x3099}}, [0x3099]={MARK}, [0x3002]={OTHER}, [0x2010]={13},
        [0xB2]={NUMBER,compat={0x32}}, [0xB9]={NUMBER,compat={0x31}}}
    local lib = {}
    function lib.utf8proc_category(code)
        if known[code] then return known[code][1] end
        assert(code>=0x3041 and code<=0x9FFF, "no answer for this character")
        return 5
    end
    function lib.utf8proc_tolower(code) return code end
    function lib.utf8proc_decompose_char(code, out, _, options)
        local k = known[code] or {}
        local parts = k.parts or bit.band(options,4)~=0 and k.compat or {code}
        for i, part in ipairs(parts) do out[i-1] = part end
        return #parts
    end
    function lib.utf8proc_iterate(from, _, out)
        local lead = from[0]
        local size = lead>=0xF0 and 4 or lead>=0xE0 and 3 or 2
        local code = lead%2^(7-size)
        for i=1,size-1 do code = code*64+from[i]%64 end
        out[0] = code
        return size
    end
    function lib.utf8proc_encode_char(code, out)
        if code<0x80 then out[0]=code; return 1 end
        local size = code<0x800 and 2 or 3
        for i=size-1,1,-1 do out[i]=0x80+code%64; code=math.floor(code/64) end
        out[0] = (size==2 and 0xC0 or 0xE0)+code
        return size
    end
    -- An error for any other, as for a missing one: after a nil the screen would draw with it on Linux.
    ffi.loadlib = function(name) return name=="utf8proc" and lib or error("no library "..tostring(name)) end
end
local Search = dofile("patches/FernBookSearch.lua")
local function run(query, pages, limit)
    local function scan(push, finish)
        for i, text in ipairs(pages) do
            push(text, i)
            if finish() then break end
        end
    end
    return Search.scan(query, scan, limit or 5000, function() end)
end
local pages = {
    "We carry the brass key to the harbor.",
    "In a boat we found a key hung on a brass hook.",
    "The harbor light went out beyond the lighthouse.",
    "The harbour master.", "That old light in the harbor.",
}
local function order(query, expected)
    local found, parts = run(query, pages), {}
    for _, item in ipairs(found) do parts[#parts+1] = item.start end
    assert(table.concat(parts, ",") == expected, query .. " got " .. table.concat(parts, ","))
end
order("key brass", "2,1")
order("harobr", "1,3,5")
order("harb", "1,3,5,4")
order("harbor light", "3,5")
order("lighth", "3,3,5")
order("harbor harbor", "")
order("harbor", "1,3,5,4")
order("!!!", "")
assert(#run("harbor", {"harbor harbor"}) == 2)
assert(#run("brass key", {"key "..("or "):rep(11).."brass"}) == 0)
assert(#run("harbor", {"har"}) == 0)
assert(#run("lighhtoues", {"lighthouse"}) == 1)
assert(#run("house", {"lighthouse"}) == 1)
local phrase="the little boat slipped past the breakwater"
assert(#run(phrase, {"At dawn "..phrase.." and landed at the foot of the hill."})==1)
assert(#run("key brass",{"brass key brass"})==1)
local limited, stop = run("harbor", pages, 2)
assert(stop and #limited == 2)
local item = run("harobr", {("before "):rep(40).."harbor, "..("after "):rep(40)})[1]
assert(item.text:match("^… .*harbor, .*…$") and item.text:sub(unpack(item.marks[1])) == "harbor")
assert(item.group == 4 and item.score == 24)
local too_long, why = run(("a "):rep(65), pages)
assert(not too_long and why=="long")
local pending,done
local scheduler={}
function scheduler:scheduleIn(delay,fn) if delay<=0 then error("busy loop") end; pending=fn end
function scheduler:unschedule(fn) if pending==fn then pending=nil end end
local function many(check)
    for _=1,1000 do check() end
    return true
end
local function complete() done=true end
local function zero() return 0 end
local function yes() return true end
local cancel=Search.start(scheduler,zero,yes,many,complete)
pending()
local late=pending
cancel()
late()
assert(not done and not pending)
local live=true
Search.start(scheduler,zero,function() return live end,many,complete)
pending()
live=false
pending()
assert(not done)
local best, capped=run("cafe",{("came "):rep(5010).."cafe"})
assert(capped and #best==5000 and best[1].score==0,"late literal wins")
local remembered=run("the copper lantern beside the window",{
    "the silver lantern beside the window","the copper lantern beside the window",
    "the bell rang beside the door","the"})
assert(#remembered==2 and remembered[1].start==2 and remembered[2].score>0,"one wrong word")
assert(#run("a small lighthouse",{"a","a on a","in a box"})==0)
local proc=T.use("process")
local k=T.koreader{ui="stock",width=1264,height=1680,color=true}
local util=require("ffi/util")
for _,name in ipairs{"runInSubProcess","terminateSubProcess","isSubProcessDone"} do util[name]=proc[name] end
local widgets=T.use("widgets")
local box=widgets.TextBoxWidget
box.PTF_HEADER,box.PTF_BOLD_START,box.PTF_BOLD_END="\u{FFF1}","\u{FFF2}","\u{FFF3}"
local ui=k.ui.manager
local RS={}
T.module("apps/reader/modules/readersearch",RS)
local theme=T.patch("KoboTheme")
theme.tintedIcon=function(file,size) return widgets.IconWidget:new{file=file,width=size,height=size} end
-- The field with its text and no more. The render types on the real keyboard.
local Field={}
Field.__index=Field
T.module("ui/widget/inputtext",Field)
function Field:new(o) o.keyboard={onShow=function() end,onCloseWidget=function() end}; return setmetatable(o,self) end
function Field:getText() return self.text end
function Field:type(text) self.text=text; self.edit_callback() end
function Field:isKeyboardVisible() return false end
function Field:paintTo() end
for _,name in ipairs{"onShowKeyboard","onCloseKeyboard","onCloseWidget"} do Field[name]=function() end end
local Find=T.patch("2-fern-reading-find")
T.patch("FernWindow")
local advanced,native,jump,origin,returned
local search=setmetatable({last_search_text="harbor",findall_max_hits=5000},{__index=RS})
local parent=ffi.C.getpid()
function search:onShowFulltextSearchInput(q) advanced=q end
function search:onShowFindAllResults() native=true end
function search:restorePageView() end
function search:gotoResultsItem(i)
    jump=self.result_menu.item_table[i]
    self.findall_results_item_index=i
    self:onShowFindAllResults()
end
function search:onGoToStartPage() origin=self.start_page end
local book={paging=true,search=search,document={},toc={},getCurrentPage=function() return 3 end}
function book.document:getPageCount() return #pages end
function book.document:nativeToPageRectTransform() end
function book.document:getPageTextBoxes(page)
    if ffi.C.getpid()==parent then error("reader touched PDF text") end
    local line={}
    for w in pages[page]:gmatch("%S+") do line[#line+1]={word=w,x0=0,y0=1,x1=4,y1=5} end
    return {line}
end
function book.toc:getTocTitleByPage(i) return "Chapter "..i end
function book.toc:getTocIndexByPage(i) return i%2 end
function book.toc:getFullTocTitleByPage() return {"Part","Chapter"} end
local fallback={}
local group=Find.group(book,{sub_item_table_func=function() return fallback end})
local panel={top=117,head_h=126,ui=book,show_parent={}}
local function open()
    panel.closed=false
    local rows=group.sub_item_table_func()
    assert(rows.fern_find)
    local row=rows[1].kobo_widget(panel,1022)
    function panel:closeMenu() self.closed=true; row:free() end
    return row
end
local function option(row,id)
    row:activate("options")
    local sheet=ui:getTopmostVisibleWidget()
    for _,entry in ipairs(sheet.rows) do
        if entry.id==id then entry.callback(); return entry end
    end
    error("missing option "..id)
end
local function settle()
    k.ui.wait(function() return not search._fern_passages.pending end,5)
end
group.sub_item_table_func()
k.ui.advance(1)
assert(not search._fern_passages,"listing the commands prepares nothing")
local row=open()
option(row,"advanced")
assert(advanced==nil,"native field must receive nil without a Passages query")
row=open()
search._fern_passages.query="harbor"
assert(option(row,"last").enabled==false)
ui:close(ui:getTopmostVisibleWidget())
row:activate("search")
row:activate("cancel")
k.ui.advance(1)
assert(not search._fern_passages.result)
row:activate("search")
row:free()
row=open()
settle()
local result=search._fern_passages.result
assert(result and #result.items==4)
assert(result.items[1].boxes[1].w==4 and result.items[1].boxes[1].h==4)
row:activate("hit1",true)
local detail=ui:getTopmostVisibleWidget()
assert(detail.spec.title=="Page: 1" and detail.spec.body=="Part\nChapter")
detail:close()
local read=book.document.getPageTextBoxes
function book.document:getPageTextBoxes() error("extra extraction") end
option(row,"chapter")
settle()
assert(#result.items==3)
option(row,"all")
assert(#result.items==4)
option(row,"current")
k.ui.advance(1)
assert(result.items[result.index].start==3)
option(row,"origin")
assert(origin==3)
row=open()
option(row,"advanced")
assert(advanced==nil,"reopening must use native history")
row=open()
option(row,"native")
assert(native)
row=open()
T.module("kobo_menu_panel",{show=function(_,host,_,resolve)
    returned=host==book and resolve({{group}})=="1.1.1"
    return true
end})
-- A visible result remains actionable during the next query.
search._fern_passages.query="a different search"
search._fern_passages.view:submit(true)
assert(row:control("hit2") and search._fern_passages.pending,"old results still available")
row:activate("hit2")
assert(jump and jump.start==3 and returned)
assert(not search.result_menu)
local document=book.document
row=open()
option(row,"last")
assert(search._fern_passages.result==result)
local prior=result.index
row:onGesture{ges="swipe",direction="south",pos=require("ui/geometry"):new{x=5,y=80,w=1,h=1}}
assert(result.index<prior)
row:activate("options")
local sheet=ui:getTopmostVisibleWidget()
local callback=sheet.rows[1].callback
row:free()
advanced=nil
callback()
assert(not advanced)

row=open()
local state=search._fern_passages
state.query="brass"
row:activate("search")
settle()
assert(#state.result.all==2,"warm query")
option(row,"advanced")
assert(advanced=="brass","send an explicit query to Fulltext search")
row=open()
search:onDocumentRerendered()
assert(not state.data and state.result.query=="brass","only what the process read goes after a new layout")
document.getPageTextBoxes=read
row:free()
row=open()
state=search._fern_passages
state.query="harbor"
search.findall_max_hits=1
row:activate("search")
settle()
assert(#state.result.all==1)
ui:getTopmostVisibleWidget():close()
function book.toc:getTocIndexByPage(i) return i end
option(row,"chapter")
settle()
assert(#state.result.items==1 and state.result.items[1].start==3,"chapter before cap")
row:free()
row=open()
state.query="boat"
local real_spawn,child_pid=util.runInSubProcess
util.runInSubProcess=function(fn)
    child_pid=real_spawn(function() proc.usleep(1000000); fn() end)
    return child_pid
end
row:activate("search")
k.ui.wait(function() return child_pid end,2)
assert(state.pending and not proc.isSubProcessDone(child_pid),"child running")
util.runInSubProcess=real_spawn
search:onCloseDocument()
row:free()
k.ui.advance(1)
assert(not search._fern_passages and not state.data,"close drops positions")
assert(ffi.C.kill(child_pid,0)~=0,"child gone and collected")
local spawn=util.runInSubProcess
util.runInSubProcess=function() return false end
row=open()
local long=("over the water "):rep(10).."end"
search._fern_passages.query=long
row:refresh()
local field=row.items[2].widget
assert(field.text==long and field.truncate_left,"show the typed end in portrait")
search._fern_passages.query="native fallback"
row:activate("search")
settle()
assert(advanced=="native fallback","failed fork")
util.runInSubProcess=spawn
search:onCloseDocument()

-- Words as they are written.
local function one(query,text,marked,group)
    local found=run(query,{text})
    assert(#found==1,query.." in "..text..": "..#found)
    local hit=found[1]
    local parts={}
    for _,mark in ipairs(hit.marks) do parts[#parts+1]=hit.text:sub(mark[1],mark[2]) end
    assert(table.concat(parts,"|")==marked,query.." marks "..table.concat(parts,"|"))
    assert(hit.group==(group or 0) and (hit.score>0)==(hit.group>0),query.." in group "..hit.group)
    return hit
end
local function soft_hyphens_and_joined_letters()
    assert(one("harbor","The har\u{AD}bor light.","harbor").text=="The harbor light.")
    one("har\u{AD}bor","The harbor light.","harbor")
    one("office","The o\u{FB03}ce door.","o\u{FB03}ce")
    one("o\u{FB03}ce","The office door.","office")
    one("phoenix","A ph\u{153}nix rose.","ph\u{153}nix")
end
local function chinese_and_japanese()
    local found=run("\u{6D77}",{"\u{5F7C}\u{306F}\u{6D77}\u{8FBA}\u{306E}\u{753A}\u{3067}\u{6D77}\u{3092}\u{898B}\u{305F}\u{3002}"})
    assert(#found==2,"every place in the clause: "..#found)
    for _,hit in ipairs(found) do
        assert(#hit.marks==1 and hit.text:sub(unpack(hit.marks[1]))=="\u{6D77}","only the word is marked")
    end
    one("\u{6D77}\u{8FBA}","\u{5F7C}\u{306F}\u{6D77}\u{8FBA}\u{306E}\u{753A}\u{3067}\u{6D77}\u{3092}\u{898B}\u{305F}\u{3002}","\u{6D77}\u{8FBA}")
    assert(#run("\u{304B}",{"\u{304C}"})==0,"a voiced letter is another letter")
end
local function one_word_or_two()
    one("lighthouse","The light-house door.","light|house",1)
    one("lighthouse","The light house door.","light|house",1)
    one("light house","The lighthouse door.","lighthouse",1)
    one("light-house","The lighthouse door.","lighthouse",1)
    one("old lighthouse door","The old light house door.","old|light|house|door",1)
    one("old light-house door","The old lighthouse door.","old|lighthouse|door",1)
    local found=run("lighthouse",{"The light-house.","The lighthouse."})
    assert(#found==2 and found[1].start==2,"the plain word comes first")
    -- A reused position must forget a previous two-word match.
    local repeated=run("lighthouse",{("light house "):rep(180)..("lighthouse door "):rep(180)})
    assert(#repeated==360 and #repeated[1].marks==1 and #repeated[360].marks==2,"each hit has its own span")
    assert(#run("lighthousekeeper",{"The light house keeper."})==0,"three neighbors")
    assert(#run("lighthouse",{"The light. House rules."})==0,"two sentences")
end

-- A reflowable book as CREngine writes it. Only its first line and its page
-- starts can be asked for: a place found by counting paragraphs is an error.
local function novel(paragraphs,starts)
    local doc={file="invented.epub",here="/body/DocFragment[1]/body[1]/p[1]/text()[1].0"}
    function doc:lay(list) starts=list end
    function doc:getPageCount() return #starts end
    function doc:getPageXPointer(n) return starts[n] end
    function doc:getDomVersionWithNormalizedXPointers() return 20200223 end
    function doc:getXPointer() return self.here end
    function doc:getHTMLFromXPointer(xp)
        if ffi.C.getpid()==parent then error("reader touched the text") end
        if xp~="/body/DocFragment" then return end
        for i,text in ipairs(paragraphs) do
            if not text:find("⟪") then paragraphs[i]="⟪"..text.."⟫" end
        end
        return "<DocFragment ~B><body ~B><p ~F>"..table.concat(paragraphs,"</p><p ~F>").."</p></body></DocFragment>"
    end
    function doc:getPageFromXPointer(xp)
        if ffi.C.getpid()~=parent then error("counted the paragraphs again") end
        local function key(place)
            local p,at=place:match("/p%[?(%d*)%]?/.*%.(%d+)$")
            return (tonumber(p) or 1)*10000+tonumber(at)
        end
        for n=#starts,1,-1 do if key(starts[n])<=key(xp) then return n end end
    end
    return doc
end
local function place(p,at) return "/body/DocFragment/body/p["..p.."]/text()."..(at or 0) end
local function reader(doc,dom)
    local s=setmetatable({findall_max_hits=5000},{__index=search})
    local toc={toc={}}
    function toc:getTocTitleByPage() return "Low tide" end
    function toc:getTocIndexByPage() return 1 end
    function toc:getFullTocTitleByPage() return {"Low tide"} end
    book={document=doc,search=s,toc=toc,rolling={getLastProgress=function() return doc.here end},getCurrentPage=function() return 1 end,
        doc_settings={readSetting=function(_,name) return name=="cre_dom_version" and (dom or 20240114) or nil end}}
    s.ui=book
    panel.ui=book
    group=Find.group(book,{sub_item_table_func=function() return fallback end})
    row=open()
    return s,s._fern_passages
end
local function settle_book()
    k.ui.wait(function() return not book.search._fern_passages.pending end,5)
end
local function look(query)
    book.search._fern_passages.query=query
    row:activate("search")
    settle_book()
    return book.search._fern_passages.result
end
local function leave()
    panel:closeMenu()
    book.search:onCloseDocument()
end
local function timers() return #ui._task_queue end
local function gone(pid) return ffi.C.kill(pid,0)~=0 end
-- A child that is still reading: it waits before it starts.
local function reading(seconds,start)
    local pid
    util.runInSubProcess=function(fn)
        pid=spawn(function() proc.usleep(seconds*1000000); fn() end)
        return pid
    end
    start()
    k.ui.wait(function() return pid end,2)
    util.runInSubProcess=spawn
    assert(not gone(pid),"the child is reading")
    return pid
end
local plain={"The sea was calm.","A light on the harbor.","The bridge.","Beyond the harbor, the sea."}
local first={place(1),place(3)}

local function prepare_on_open()
    local before=timers()
    local s,state
    local pid=reading(5,function() s,state=reader(novel(plain,first)) end)
    assert(not state.pending and not state.result and not row:control("cancel"),"quiet until a query")
    panel:closeMenu()
    assert(gone(pid) and timers()==before,"leaving Find in book stops preparation")
    pid=reading(5,function() row=open() end)
    s:onSuspend()
    assert(gone(pid) and timers()==before,"sleep stops preparation")
    s:onResume()
    leave()

    local doc=novel(plain,first)
    pid=reading(0.1,function() s,state=reader(doc) end)
    function doc:getHTMLFromXPointer() error("prepared a second time") end
    row:activate("field")
    state.view.input:type("harb")
    assert(not gone(pid),"typing keeps the first reading")
    -- Finish reading without moving the typing timer on a busy host.
    assert(proc.isSubProcessDone(pid,true))
    k.ui.advance(0.02)
    assert(not state.view.warm and state.view.delay and not state.pending and not state.result,
        "ready text still waits for the next letter")
    state.view.input:type("harbor")
    k.ui.advance(0.349)
    assert(not state.pending and not state.result,"wait 350 ms after the last edit")
    k.ui.advance(0.002)
    assert(state.pending,"search after the typing delay")
    settle_book()
    assert(gone(pid) and state.result.query=="harbor" and #state.result.items==2,"latest query on prepared text")
    leave()

    pid=reading(5,function() s,state=reader(novel(plain,first)) end)
    row:activate("field")
    state.view.input:type("sea")
    k.ui.advance(0.36)
    assert(state.pending and not gone(pid),"typing delay ends while the same process still reads")
    s:onCloseDocument()
    assert(gone(pid) and timers()==before and not state.data,"closing the book stops both jobs")
    leave()

    pid=reading(5,function() s,state=reader(novel(plain,first)) end)
    state.query="sea"
    row:activate("search")
    assert(not gone(pid),"Search takes over the first reading")
    row:activate("cancel")
    assert(gone(pid) and timers()==before,"Cancel stops it immediately")
    leave()

    doc=novel(plain,first)
    local read=doc.getHTMLFromXPointer
    function doc:getHTMLFromXPointer() error("temporary extraction error") end
    s,state=reader(doc)
    k.ui.wait(function() return not state.view.warm end,2)
    doc.getHTMLFromXPointer=read
    assert(not state.large and #look("sea").items==2,"try again after an extraction error")
    leave()
end

local function rebuild_preparation()
    local s,state
    local doc=novel(plain,first)
    local pid=reading(0.1,function() s,state=reader(doc) end)
    row:free()
    row=open()
    assert(not gone(pid) and not row:control("cancel"),"a rebuild keeps the first reading")
    local forks=0
    util.runInSubProcess=function(fn) forks=forks+1; return spawn(fn) end
    k.ui.wait(function() return not state.view.warm end,2)
    util.runInSubProcess=spawn
    assert(forks==0 and gone(pid) and Search.prepared(state),"one reading across a rebuild")
    leave()

    pid=reading(5,function() s,state=reader(novel(plain,first)) end)
    row:activate("field")
    state.view.input:type("harb")
    k.ui.advance(0.2)
    row:free()
    row=open()
    k.ui.advance(0.149)
    assert(not gone(pid) and not state.pending,"a rebuild keeps the typing delay too")
    k.ui.advance(0.002)
    assert(state.pending and not gone(pid),"the original deadline still applies")
    row:free()
    k.ui.tick()
    assert(gone(pid),"leaving the page ends the reading")
    leave()
end

local function sleep_after_layout()
    local s,state=reader(novel(plain,first))
    local pid=reading(5,function() state.query="sea"; row:activate("search") end)
    s:onDocumentRerendered()
    s:onSuspend()
    local forks=0
    util.runInSubProcess=function() forks=forks+1; return false end
    k.ui.advance(1)
    assert(gone(pid) and forks==0 and not state.pending and not state.data,"no layout restart during sleep")
    if not panel.closed then row:free() end
    row=open()
    k.ui.advance(1)
    assert(forks==0 and not state.data,"no preparation during sleep")
    util.runInSubProcess=spawn
    s:onResume()
    row:activate("field")
    state.view.input:type("harbor")
    s:onDocumentRerendered()
    k.ui.advance(0.2)
    assert(not state.pending and not state.result,"a layout change keeps the typing delay")
    s:onSuspend()
    s:onResume()
    k.ui.advance(1)
    assert(not state.pending and not state.result,"a canceled query stays canceled on wake")
    assert(#look("sea").items==2,"search works again on wake")
    leave()
end

local function ends_at_once()
    local ways={
        cancel=function() row:activate("cancel") end,
        close=function() panel:closeMenu() end,
        sleep=function(s) s:onSuspend() end,
        empty=function(s) s._fern_passages.query=""; row:activate("search") end,
        book=function(s) s:onCloseDocument() end,
    }
    for name,way in pairs(ways) do
        local before=timers()
        local s=reader(novel(plain,first))
        local pid=reading(5,function() s._fern_passages.query="harbor"; row:activate("search") end)
        way(s)
        assert(gone(pid),name.." leaves the child")
        assert(timers()==before,name.." leaves a timer")
        if name=="sleep" then
            s:onResume()
            assert(not s._fern_passages.pending and row:control("cancel")==nil,"nothing goes on after sleep")
        end
        leave()
    end
end
local function one_letter_more()
    local s,state=reader(novel(plain,first))
    local pid=reading(0.4,function() state.query="harb"; row:activate("search") end)
    row:activate("cancel")
    assert(gone(pid))
    pid=reading(0.4,function() state.query="harb"; state.view:submit(true) end)
    row:activate("field")
    state.view.input:type("harbo")
    assert(state.query=="harbo" and not gone(pid),"the reading goes on")
    k.ui.wait(function() return not state.view.delay end,2)
    settle_book()
    assert(state.result.query=="harbo" and #state.result.items==2)
    assert(gone(pid))
    -- The panel is closed before the next search starts.
    s:onDocumentRerendered()
    pid=reading(5,function() state.query="harb"; state.view:submit(true) end)
    row:activate("field")
    state.view.input:type("harbor")
    panel:closeMenu()
    assert(gone(pid),"nothing holds the child any more")
    leave()
end
local function places_are_counted_along()
    -- The page starts in the middle of the third paragraph.
    reader(novel({"⟪The ⟫<i ~i>⟪har⟫</i>⟪bor.⟫","The bridge.",
        "The sea &amp; the harbor. The harbor light."},{place(1),place(3,20)}))
    local result=look("harbor")
    assert(#result.items==3,"three whole words")
    assert(result.items[1].start=="/body/DocFragment[1]/body[1]/p[1]/i[1]/text()[1].0" and result.items[1].page==1)
    assert(result.items[1]["end"]=="/body/DocFragment[1]/body[1]/p[1]/text()[2].3")
    local item=result.items[2]
    assert(item.start=="/body/DocFragment[1]/body[1]/p[3]/text()[1].14" and item.page==1,item.start)
    assert(result.items[3].start=="/body/DocFragment[1]/body[1]/p[3]/text()[1].26" and result.items[3].page==2)
    leave()
end
local function note_numbers()
    reader(novel({"⟪The sea⟫<sup ~i>⟪12⟫</sup>⟪ was calm.⟫","⟪The bay⟫<a href=\"#n\" ~i>⟪3⟫</a>⟪ too.⟫",
        "⟪H⟫<sub ~i>⟪2⟫</sub>⟪O on the 1⟫<sup ~i>⟪st⟫</sup>⟪.⟫"},{place(1)}))
    for query,expected in pairs{sea="sea",bay="bay",h2o="H2O",["1st"]="1st"} do
        local result=look(query)
        assert(#result.items==1 and result.items[1].score==0,query.." is a word of its own")
        local item=result.items[1]
        assert(item.text:sub(unpack(item.marks[1]))==expected,query.." marks "..item.text:sub(unpack(item.marks[1])))
    end
    assert(#look("sea12").items==0 or look("sea12").items[1].score>0,"the number is no part of the word")
    leave()
    one("sea","The sea\u{B9}\u{B2} was calm.","sea")
end
local function annotations()
    -- A page begins with the second word of the paragraph that has one above
    -- it. CREngine names the annotation.
    local function ruby(word,above) return "<ruby ~i>⟪"..word.."⟫<rt ~i>⟪"..above.."⟫</rt></ruby>" end
    reader(novel({ruby("harbor","port").."⟪ and ⟫"..ruby("wall","side").."⟪ of stone⟫","Another wall."},
        {"/body/DocFragment/body/p[1]/ruby[1]/text().0","/body/DocFragment/body/p[1]/ruby[2]/rt/text().0",place(2)}))
    for query,pages in pairs{harbor="1",port="1",wall="2,3",side="2",stone="2"} do
        local found={}
        for i,hit in ipairs(look(query).items) do found[i]=hit.page end
        assert(table.concat(found,",")==pages,query.." on "..table.concat(found,","))
    end
    local hit=look("port").items[1]
    assert(hit.text:sub(unpack(hit.marks[1]))=="port" and hit["end"]:find("/ruby[1]/rt[1]/text()[1].4",1,true),
        "annotations of two words are apart: "..hit["end"])
    leave()
    -- Those of one word in parts stay together.
    reader(novel({"<ruby ~i>⟪har⟫<rt ~i>⟪po⟫</rt>⟪bor⟫<rt ~i>⟪rt⟫</rt></ruby>"},{"/body/DocFragment/body/p[1]/ruby[1]/text().0"}))
    for _,query in ipairs{"port","harbor"} do
        assert(#look(query).items==1 and look(query).items[1].score==0,query.." in one ruby")
    end
    leave()
end
local function table_rows()
    -- The left cell goes on on page 2. The right one begins on page 1 again.
    local doc=novel({"<table ~T><tr ~TR><td ~F>⟪calm sea harbor⟫</td><td ~F>⟪harbor wall⟫</td></tr></table>",
        "After the harbor."},{"/body/DocFragment/body/p[1]/table/tr/td[1]/text().0","/body/DocFragment/body/p[1]/table/tr/td[1]/text().5",place(2)})
    function doc:getPageFromXPointer(xp)
        assert(xp:find("/table",1,true),"only for tables")
        return xp:find("/td[1]",1,true) and 2 or 1
    end
    reader(doc)
    local found={}
    for i,hit in ipairs(look("harbor").items) do found[i]=hit.page end
    assert(table.concat(found,",")=="2,1,3","harbor on "..table.concat(found,","))
    leave()
end
local function too_large()
    local huge=("harbor"):rep(3000000)
    local doc={file="invented.pdf"}
    function doc:getPageCount() return 1 end
    function doc:nativeToPageRectTransform() end
    function doc:getPageTextBoxes() return {{{word=huge,x0=0,y0=1,x1=4,y1=5}}} end
    local s,state=reader(novel(plain,first))
    book.rolling,book.paging,book.document=nil,true,doc
    leave()
    s._fern_passages=nil
    row=open()
    advanced=nil
    look("harbor")
    assert(advanced=="harbor","Fulltext search opens")
    assert(not s._fern_passages.data,"a failed search releases oversized text")
    local forks=0
    util.runInSubProcess=function() forks=forks+1; return false end
    advanced=nil
    row=open()
    s._fern_passages.query="sea"
    row:activate("search")
    assert(advanced=="sea" and forks==0,"and at once the next time")
    -- Not in the middle of a word. Search and Enter lead on.
    for _,press in ipairs{function() row:activate("search") end,function() s._fern_passages.view.input.enter_callback() end} do
        advanced=nil
        row=open()
        row:activate("field")
        s._fern_passages.view.input:type("harb")
        k.ui.advance(1)
        assert(advanced==nil and not panel.closed and forks==0,"nothing opens while typing")
        s._fern_passages.view.input:type("harbor")
        press()
        assert(advanced=="harbor" and panel.closed)
        s._fern_passages.query=""
    end
    util.runInSubProcess=spawn
    s:onCloseDocument()
    advanced=nil
    row=open()
    k.ui.wait(function() return s._fern_passages.large end,5)
    assert(not s._fern_passages.data and not advanced,"oversized text released before leaving the page")
    panel:closeMenu()
    assert(not s._fern_passages.data,"no oversized text retained")
    s:onCloseDocument()
    -- The first reading finds out while someone types.
    advanced=nil
    row=open()
    row:activate("field")
    s._fern_passages.view.input:type("harb")
    k.ui.wait(function() return s._fern_passages.large end,5)
    assert(advanced==nil and not panel.closed and not s._fern_passages.pending,"the first time neither")
    row:activate("search")
    assert(advanced=="harb")
    s:onCloseDocument()
end
local function boxes_are_small()
    local function size() return tonumber(ffi.cast("uint32_t*",book.search._fern_passages.data)[0])-32 end
    local line=("over the quiet water "):rep(100)
    local paragraphs,starts={},{}
    for i=1,20 do paragraphs[i],starts[i]=line,place(i) end
    reader(novel(paragraphs,starts))
    look("water")
    local epub=size()
    leave()
    reader(novel(paragraphs,starts))
    leave()
    local doc={file="invented.pdf"}
    function doc:getPageCount() return 20 end
    function doc:nativeToPageRectTransform() end
    function doc:getPageTextBoxes()
        local words={}
        for word in line:gmatch("%S+") do
            local n=#words
            words[n+1]={word=word,x0=72.125+n%10*40.3,y0=100.75+math.floor(n/10)*14.2,
                x1=72.125+n%10*40.3+31.7,y1=100.75+math.floor(n/10)*14.2+11.9}
        end
        return {words}
    end
    book.rolling,book.paging,book.document=nil,true,doc
    book.search._fern_passages=nil
    row=open()
    local result=look("water")
    local pdf=size()
    assert(pdf<epub*1.6,"PDF "..pdf.." bytes, EPUB "..epub)
    local near=result.items[1].boxes[1] -- the fourth word
    local function close(a,b) return math.abs(a-b)<0.05 end
    assert(close(near.x,72.125+3*40.3) and close(near.y,100.75) and close(near.w,31.7) and close(near.h,11.9),
        "the box keeps its place")
    leave()
end
local function list_and_field()
    local s,state=reader(novel(plain,first))
    look("harbor")
    local function agree(what)
        assert(not state.pending and state.result.query==state.query and #state.result.items==2,
            what..": "..state.query.." over the list of "..state.result.query)
    end
    state.query="sea"
    row:activate("search")
    row:activate("cancel")
    agree("Cancel")
    reading(5,function() state.query="sea calm"; row:activate("search") end)
    row:activate("cancel")
    agree("Cancel while it searches")
    -- The options cover a search. They don't end it.
    state.query="bridge"
    row:activate("search")
    row:activate("options")
    ui:close(ui:getTopmostVisibleWidget())
    settle_book()
    assert(state.result.query=="bridge" and #state.result.items==1,"the search goes on under the options")
    look("harbor")
    for _,id in ipairs{"all","current"} do
        state.query="sea"
        row:activate("search")
        option(row,id)
        k.ui.advance(1)
        agree(id)
    end
    state.query="sea"
    row:activate("search")
    panel:closeMenu()
    row=open()
    agree("a closed panel")
    state.query="sea"
    row:activate("search")
    s:onSuspend()
    s:onResume()
    agree("sleep")
    leave()
end
local function another_text_size()
    local doc=novel(plain,first)
    local s,state=reader(doc)
    look("sea")
    doc.here=place(4)
    local result=look("harbor")
    local function pages(expected,origin)
        local titles={}
        for i=1,2 do
            row:activate("hit"..i,true)
            local detail=ui:getTopmostVisibleWidget()
            titles[i]=detail.spec.title
            detail:close()
        end
        assert(table.concat(titles,",")==expected,table.concat(titles,","))
        row:activate("options")
        local sheet,found=ui:getTopmostVisibleWidget(),nil
        for _,entry in ipairs(sheet.rows) do if entry.id=="origin" then found=entry.text end end
        ui:close(sheet)
        assert(found=="Go back to original page: "..origin,tostring(found))
    end
    pages("Page: 1,Page: 2","2")
    doc:lay{place(1),place(2),place(3),place(4)}
    s:onDocumentRerendered()
    k.ui.advance(0.1)
    assert(state.result==result and state.last==result,"results and Last results stay")
    pages("Page: 2,Page: 4","4")
    -- A search that was on its way starts again on the new pages.
    reading(5,function() state.query="sea"; row:activate("search") end)
    s:onDocumentRerendered()
    k.ui.advance(0.1)
    settle_book()
    assert(state.result.query=="sea" and state.result.items[2].page==4,"started again")
    -- The reader may open the book again for it.
    look("harbor")
    local function again(dom,file,quiet)
        panel:closeMenu()
        if not quiet then s:onPreserveCurrentSession() end
        s:onCloseDocument()
        local next_doc=novel(plain,{place(1),place(1,8),place(2),place(3),place(4)})
        next_doc.file=file or next_doc.file
        s,state=reader(next_doc,dom)
        return state.result
    end
    assert(again() and state.query=="harbor" and state.last==state.result,"the book was opened again")
    pages("Page: 3,Page: 5","5")
    assert(not again(20180101),"places have other names")
    look("harbor")
    assert(not again(20180101,"another.epub"),"another book")
    look("harbor")
    assert(not again(20180101,"another.epub",true),"closed and opened later")
    leave()
end
local function too_many_hits()
    local s,state=reader(novel(plain,first))
    s.findall_max_hits=1
    state.query="harbor"
    state.view:submit(true)
    settle_book()
    assert(#state.result.items==1 and not state.view.notice,"no notice while typing")
    look("harbor")
    local notice=ui:getTopmostVisibleWidget()
    assert(state.view.notice==notice and notice.spec.body=="Too many hits","after Search")
    notice:close()
    leave()
end
local function publisher_pages()
    local labels={}
    local make=box.new
    function box:new(o) labels[#labels+1]=o.text; return make(self,o) end
    reader(novel(plain,first))
    book.annotation={getPageRef=function(_,at,number)
        assert(type(at)=="string" and type(number)=="number",tostring(at).." "..tostring(number))
        return ({"xi","xii"})[number]
    end}
    look("harbor")
    labels={}
    row:refresh()
    assert(table.concat(labels,"\n"):find("Low tide · p. xi\n",1,true),"in the list")
    row:activate("hit2",true)
    local detail=ui:getTopmostVisibleWidget()
    assert(detail.spec.title=="Page: xii",detail.spec.title)
    detail:close()
    row:activate("options")
    local sheet,texts=ui:getTopmostVisibleWidget(),{}
    for _,entry in ipairs(sheet.rows) do texts[entry.id]=entry.text end
    ui:close(sheet)
    assert(texts.current=="Current page: xi" and texts.origin=="Go back to original page: xi","in the options")
    box.new=make
    leave()
end
for _,test in ipairs{prepare_on_open,rebuild_preparation,sleep_after_layout,ends_at_once,one_letter_more,places_are_counted_along,too_large,boxes_are_small,
    soft_hyphens_and_joined_letters,chinese_and_japanese,one_word_or_two,note_numbers,annotations,table_rows,list_and_field,
    another_text_size,too_many_hits,publisher_pages} do test() end
T.finish()
