-- The Book panel owns the heading, rail, navigation and Exit. This one
-- kobo_widget owns the field, keyboard, result viewport and its search job.
local dir = debug.getinfo(1,"S").source:match("^@(.*/)") or "./"
local ffi = require("ffi")
local BB = require("ffi/blitbuffer")
local W = package.loaded.fern_window or dofile(dir.."FernWindow.lua")
local Search = dofile(dir.."FernBookSearch.lua")
local Sheet = package.loaded.fern_reading_find.sheet()
local UI = require("ui/uimanager")
local Screen = require("device").screen
local Font = require("ui/font")
local Box = require("ui/widget/textboxwidget")
local Input = require("ui/widget/inputtext")
local time = require("ui/time")
local _ = require("gettext")
local T = require("ffi/util").template
local floor,min,max = math.floor,math.min,math.max
local M = {}
local View = {}
View.__index = View

local function u(n)
    return floor(n*min(Screen:getWidth(),Screen:getHeight())/420+0.5)
end

local function face(n,bold)
    return Font:getFace(bold and "tfont" or "cfont",floor(u(n)*100/Screen:scaleBySize(100)+0.5))
end

local function available(ui)
    local doc,s=ui.document,ui.search
    if not (doc and s and s.gotoResultsItem and s.restorePageView and s.onShowFulltextSearchInput
            and s.onShowFindAllResults and Sheet and W and W._row and time.monotonic) then return false end
    if ui.rolling then
        return doc.getHTMLFromXPointer and doc.getDomVersionWithNormalizedXPointers
            and doc.getPageXPointer and doc.getXPointer and doc.getPageFromXPointer
    end
    return ui.paging and doc.getPageCount and doc.getPageTextBoxes and doc.nativeToPageRectTransform
end

function View:live()
    return not self.closed and not self.panel.closed and not self.ui.tearing_down
        and not self.search._fern_suspended and self.ui.document==self.doc and self.ui.search==self.search
end

-- With `keep`, for a query that takes over, the first reading of the book
-- goes on. While editing, keep its callback too, until the query takes over.
function View:stop(keep,editing)
    if self.delay then UI:unschedule(self.delay); self.delay=nil end
    if self.warm and not (keep and editing) then self.warm(keep); self.warm=nil end
    if self.cancel then self.cancel(keep); self.cancel=nil end
    if not keep then Search.halt(self.state) end
    if self.preparing then self.preparing:free(); self.preparing=nil end
    self.state.pending=nil
    self.typing=nil
end

-- The list belongs to the query in the field. When a search ends without
-- results of its own, the field goes back to the query of the list.
local function settle(state)
    if state.result then state.query=state.result.query end
end

function View:drop()
    self:stop()
    settle(self.state)
end

-- The keyboard covers the bottom of the rail. Move the actual Exit
-- control above it, and scroll the existing categories in landscape.
function View:rail(step)
    local panel = self.panel
    local parts = panel.parts
    if not (parts and parts.rail and panel.exit_item) then return end
    if self.input and self.input:isKeyboardVisible() then
        self.normal_rail = self.normal_rail or parts.rail
        local rail = self.normal_rail
        local exit = rail[#rail].widget
        local bottom = Screen:getHeight()-self.input:getKeyboardDimen().h-panel.top
        local y = bottom-exit.height
        local limit = min(#rail-1, max(1,floor(y/u(37))))
        self.first_tab = min(#rail-limit,max(1,(self.first_tab or 1)+(step or 0)))
        local visible = {}
        for i=1,#rail-1 do
            local control = rail[i].widget
            if i>=self.first_tab and i<self.first_tab+limit then
                visible[#visible+1] = {widget=control,y=floor(#visible*min(u(40.6),y/limit))}
            else
                control.dimen.y = -control.height
            end
        end
        visible[#visible+1] = {widget=exit,y=y}
        parts.rail = visible
    elseif self.normal_rail then
        parts.rail = self.normal_rail
        self.normal_rail,self.first_tab = nil,nil
    end
    if not self.closed then UI:setDirty(panel.show_parent,"ui",panel.dimen) end
end

function View:blur()
    local input=self.input
    if not input then return end
    self.input=nil
    if input.parent.onKeyboardHeightChanged==input.onVisibility then
        input.parent.onKeyboardHeightChanged=self.previousHeight
    end
    input.onVisibility=nil
    input:onCloseKeyboard()
    input:onCloseWidget()
    self:rail()
end

function View:close()
    if self.closed then return end
    -- A panel rebuild frees and constructs its rows in the same turn.
    -- Transfer the unfinished request only to that same panel.
    local state=self.state
    if (state.pending or self.delay or self.warm) and not self.panel.closed then
        state.restart={panel=self.panel,request=state.pending,due=self.delay and self.due}
        local restart=state.restart
        UI:nextTick(function()
            if state.restart~=restart then return end
            state.restart=nil
            if state.pending then return end
            Search.halt(state)
            settle(state)
        end)
        self:stop(true)
    else
        self:drop()
    end
    self.closed=true
    if state.view==self then state.view=nil end
    self:blur()
    for _,label in pairs(self.labels or {}) do label:free() end
    self.labels=nil
    if self.spare then self.spare:free(); self.spare=nil end
    if self.sheet then UI:close(self.sheet) end
    if self.notice then self.notice:close() end
end

-- A rebuild or a layout change keeps the deadline of the last edit.
function View:defer(due)
    local function later()
        if self.delay~=later or not self:live() then return end
        self.delay=nil
        self:submit(true)
    end
    local now=time.monotonic()
    self.delay,self.due=later,due or now+350000
    UI:scheduleIn(max(0,self.due-now)/1000000,later)
end

function View:edit()
    if not self:live() then return end
    if self.input then self.input:onShowKeyboard(); return end
    local input=Input:new{
        parent=self.panel.show_parent, width=self.field_w-u(20),height=u(23),
        face=face(15),text=self.state.query,hint=_("Find in book"),padding=0,
        bordersize=0,margin=0,scroll=true,cursor_at_end=true,
    }
    self.input=input
    input.enter_callback=function()
        if self.input==input then self:submit() end
    end
    input.edit_callback=function()
        if self.input~=input or not self:live() then return end
        local query=input:getText()
        if query==self.state.query then return end
        self:stop(query:find("%S")~=nil,true)
        self.state.query=query
        self.entered=true
        self:defer()
    end
    W.routeKeyboardGestures(input)
    local keyboard = input.keyboard
    local show,close = keyboard.onShow,keyboard.onCloseWidget
    function keyboard:onShow(...)
        local result = show(self,...)
        if input.onVisibility then input.onVisibility() end
        return result
    end
    function keyboard:onCloseWidget(...)
        close(self,...)
        if input.onVisibility then input.onVisibility() end
    end
    input.onVisibility = function()
        if self.input==input and self:live() then
            self:rail()
            self.row:refresh()
        end
    end
    self.previousHeight=input.parent.onKeyboardHeightChanged
    input.parent.onKeyboardHeightChanged=input.onVisibility
    input:onShowKeyboard()
    self.row:refresh()
end

-- Shape and paint the initial viewport beside the reader. The previous
-- viewport can still be tapped while this one is being prepared. Only
-- geometry crosses back, never callbacks or the child's widget objects.
local function viewport(view)
    if ffi.os~="Linux" then return end
    if view.spare then
        local image=view.spare
        view.spare=nil
        if image.bb:getRotation()==Screen.bb:getRotation() and image.bb:getType()==Screen.bb:getType() then
            image.bb:setInverse(Screen.bb:getInverse())
            return image
        end
        image:free(true)
    end
    local w,h=view.width,view.height
    local C=ffi.C
    local size=w*h*4
    local mem=C.mmap(nil,size,bit.bor(C.PROT_READ,C.PROT_WRITE),
        bit.bor(C.MAP_SHARED,C.MAP_ANONYMOUS),-1,0)
    if mem==ffi.cast("void *",-1) then return end
    local image={data=ffi.gc(mem,function(p) C.munmap(p,size) end)}
    local rotation=Screen.bb:getRotation()
    local sideways=rotation%2==1
    image.bb=BB.new(sideways and h or w,sideways and w or h,Screen.bb:getType(),mem)
    image.bb:setRotation(rotation)
    image.bb:setInverse(Screen.bb:getInverse())
    function image:free(discard)
        if not discard and not view.closed and not view.spare then
            view.spare=self
            self.info=nil
            return
        end
        if self.data then
            self.bb:free()
            C.munmap(ffi.gc(self.data,nil),size)
            self.data=nil
        end
    end
    function image:touch(check)
        -- Fault in the child's pages over several ticks before the paint.
        local pixels=ffi.cast("volatile uint8_t*",self.data)
        for offset=0,size-1,4096 do
            local byte=pixels[offset]
            check()
        end
    end
    function image:paintTo(bb,x,y)
        local src=self.bb
        if bb:getType()==BB.TYPE_BBRGB32 and src:getType()==BB.TYPE_BBRGB32
                and bb:getInverse()==src:getInverse() and bb:getRotation()==rotation
                and x>=0 and y>=0 and x+w<=bb:getWidth() and y+h<=bb:getHeight() then
            local dx,dy,pw,ph=bb:getPhysicalRect(x,y,w,h)
            local dst=ffi.cast("uint8_t*",bb.data)+dy*bb.stride+dx*4
            local from=ffi.cast("uint8_t*",src.data)
            for i=0,ph-1 do ffi.copy(dst+i*bb.stride,from+i*src.stride,pw*4) end
        else
            bb:blitFrom(src,x,y,0,0,w,h)
        end
    end
    function image.render(hits)
        view.state.result={items=hits,index=1,offset=0}
        view.cancel,view.typing=nil,nil
        local canvas=W._row(function(row)
            row:rect(0,0,w,h,"paper")
            return view:draw(row)
        end)
        canvas:paintTo(image.bb,0,0)
        local info={next_index=view.next_index,next_offset=view.next_offset,list_h=view.list_h,
            keyboard=view.input and view.input:isKeyboardVisible() and view.input:getKeyboardDimen().h or 0}
        for _,c in ipairs(canvas.controls) do
            info[#info+1]={c.id,c.x,c.y,c.w,c.h}
        end
        return info
    end
    return image
end

function View:restoreViewport(row,image)
    local info=image.info
    self.next_index,self.next_offset,self.list_h=info.next_index,info.next_offset,info.list_h
    row:place(image,0,0)
    if self.input then
        local input=self.input
        row:place({paintTo=function(_,bb,x,y) input:paintTo(bb,x,y) end},u(10),u(9)+u(7))
    end
    for _,c in ipairs(info) do
        local id=c[1]
        local i=tonumber(id:match("^hit(%d+)$"))
        local function tap()
            if i then self:jump(i)
            elseif id=="field" then self:edit()
            elseif id=="search" then self:submit()
            elseif id=="options" then self:options() end
        end
        row:target(id,c[2],c[3],c[4],c[5],tap,true,
            i and function() self:details(self.state.result.items[i]) end)
    end
end

function View:submit(typing,chapter)
    if not self:live() then return end
    self:stop(true)
    if not typing then self:blur() end
    local state,doc=self.state,self.doc
    local previous=state.result
    if chapter then settle(state) end
    local query=state.query
    if not query:find("%S") then
        self:stop()
        state.result=nil
        self.row:refresh()
        return
    end
    local function fulltext()
        self.panel:closeMenu()
        self.search:onShowFulltextSearchInput(query)
    end
    -- While typing nothing opens: Search or Enter leads on.
    if state.large then return not typing and fulltext() or nil end
    local origin=chapter and previous.origin or (self.ui.rolling and doc:getXPointer() or self.ui:getCurrentPage())
    local image=viewport(self)
    self.preparing=image
    local request={typing=typing,chapter=chapter}
    state.pending=request
    self.entered=true
    self.typing=typing and previous~=nil
    local function valid() return self:live() and state.pending==request end
    self.cancel=Search.request(state,self.ui,UI,time.monotonic,query,
        self.search.findall_max_hits or 5000,chapter,valid,function(ok,hits,limit)
        self.cancel,self.typing,state.pending=nil,nil,nil
        self.preparing=nil
        if image then
            local keyboard=self.input and self.input:isKeyboardVisible() and self.input:getKeyboardDimen().h or 0
            if ok and hits and hits.layout and hits.layout.keyboard==keyboard
                    and self.row.theme==package.loaded.kobo_theme.resolved() then
                self.ready,image.info,hits.layout=image,hits.layout,nil
            else
                image:free()
            end
        end
        if ok and hits then
            if chapter then
                previous.items,previous.index,previous.offset=hits,1,0
            else
                local result={query=query,all=hits,items=hits,origin=origin,index=1,offset=0}
                state.result=result
                if #hits>0 then state.last=result end
            end
            -- While typing, the next letter will narrow it down.
            if limit and not typing then self.notice=W.notice{text=_("Too many hits"),timeout=4} end
        elseif limit=="long" then
            state.result=nil
            self.notice=W.notice{title=_("Find in book"),text=_("Try a shorter passage or use Fulltext search.")}
        else
            state.large=limit=="large"
            if not typing then return fulltext() end
            state.result=nil
        end
        self.row:refresh()
    end,image)
    if not self.typing then self.row:refresh() end
end

local function returnPath(tabs)
    for i,tab in ipairs(tabs) do
        for j,item in ipairs(tab) do
            if item.fern_find then return i.."."..j..".1" end
        end
    end
end

function View:jump(index)
    if not self:live() then return end
    local ui,doc,s,result=self.ui,self.doc,self.search,self.state.result
    if not result or not result.items[index] then return end
    -- Use the reader's own jump, highlight, history, skim mode and bar. A
    -- private results menu keeps the last native expression and hits intact.
    local session=setmetatable({
        result_menu={item_table=result.items}, last_search_text=result.query,
        start_page=result.origin,
    },{__index=s})
    local function current() return ui.document==doc and not ui.tearing_down and ui.search==s end
    function session:onShowFindAllResults()
        if not current() then return end
        result.index,result.offset=self.findall_results_item_index or index,0
        local state=s._fern_passages
        if state then state.result,state.query=result,result.query end
        local menu=package.loaded.kobo_menu_panel
        if not (menu and menu.show("reader",ui,ui.menu,returnPath)) then
            s:onShowFulltextSearchInput(result.query)
        end
    end
    function session:gotoResultsItem(i)
        if current() and result.items[i] then s.gotoResultsItem(self,i) end
    end
    self.panel:closeMenu()
    session:gotoResultsItem(index)
end

-- Places stay the same when the text size changes, their pages don't.
function View:page(hit)
    if not hit.page or hit.at~=self.state.layout then
        hit.page=self.ui.rolling and self.doc:getPageFromXPointer(hit.start) or hit.start
        hit.at,hit.chapter=self.state.layout,nil
    end
    return hit.page
end

-- The publisher's page numbers where the book shows them, as Fulltext search does.
function View:pageLabel(hit)
    local annotation,number=self.ui.annotation,self:page(hit)
    return annotation and annotation:getPageRef(hit.start,number) or number
end

function View:details(hit)
    if not self:live() then return end
    local titles=self.ui.toc:getFullTocTitleByPage(hit.start)
    self.notice=W.notice{title=T(_("Page: %1"),self:pageLabel(hit)),text=table.concat(titles,"\n")}
end

function View:filter(chapter)
    self:drop()
    local r=self.state.result
    if not r then self.row:refresh(); return end
    if not chapter then
        r.items,r.index,r.offset=r.all,1,0
        self.row:refresh()
        return
    end
    local toc=self.ui.toc
    local here=toc:getTocIndexByPage(self.ui.rolling and self.doc:getXPointer() or self.ui:getCurrentPage())
    self:submit(false,{index=here})
end

function View:options()
    if not self:live() then return end
    self:blur()
    self.row:refresh()
    local s,state=self.search,self.state
    local r=state.result
    local sheet,rows=nil,{}
    local function add(id,text,action,enabled)
        rows[#rows+1]={id=id,text=text,enabled=enabled,callback=function()
            if self.sheet~=sheet or not self:live() or enabled==false then return end
            UI:close(sheet)
            action()
        end}
    end
    add("advanced",_("Fulltext search"),function()
        local query=self.entered and state.query~="" and state.query or nil
        self.panel:closeMenu()
        s:onShowFulltextSearchInput(query)
    end)
    add("native",_("Last fulltext search results"),function()
        self.panel:closeMenu()
        s:onShowFindAllResults()
    end)
    add("last",_("Last results"),function()
        self:stop()
        state.result,state.query=state.last,state.last.query
        self.row:refresh()
    end,state.last~=nil)
    if r and #r.all>0 then
        add("all",_("All results"),function() self:filter(false) end)
        add("chapter",_("Results in current chapter"),function() self:filter(true) end)
        -- A search that was still running may bring other results meanwhile.
        local current=self.ui:getCurrentPage()
        local rolling=self.ui.rolling
        local here=rolling and rolling.getLastProgress and rolling:getLastProgress() or current
        add("current",T(_("Current page: %1"),self:pageLabel{start=here,page=current,at=state.layout}),function()
            self:drop()
            local r=state.result
            if not r then self.row:refresh(); return end
            -- Ranked results are not in page order.
            self.cancel=Search.start(UI,time.monotonic,function() return self:live() end,function(check)
                local best,dist=1,math.huge
                for i,h in ipairs(r.items) do
                    local d=math.abs(self:page(h)-current)
                    if d<dist then best,dist=i,d end
                    if d==0 then break end
                    check()
                end
                return best
            end,function(ok,i)
                self.cancel=nil
                if ok then r.index,r.offset=i,0 end
                self.row:refresh()
            end)
            self.row:refresh()
        end,#r.items>0)
        add("origin",T(_("Go back to original page: %1"),self:pageLabel{start=r.origin}),function()
            self.panel:closeMenu()
            s.onGoToStartPage(setmetatable({start_page=r.origin},{__index=s}))
        end)
    end
    sheet=Sheet:new{title=_("Find in book"),rows=rows,close_callback=function() self.sheet=nil end}
    self.sheet=sheet
    UI:show(sheet)
end

local function text(row,label,size,width,bold,tone,align,bg)
    return Box:new{text=label,face=face(size,bold),width=width,line_height=0.35,
        alignment=align or "left",fgcolor=row:color(tone or "ink"),bgcolor=row:color(bg or "paper")}
end

-- Let the actual line shaper place the marks (including bidirectional text).
local function passage(row,item,width)
    local parts,pos={Box.PTF_HEADER},1
    for _,span in ipairs(item.marks) do
        parts[#parts+1]=item.text:sub(pos,span[1]-1)..Box.PTF_BOLD_START
            ..item.text:sub(span[1],span[2])..Box.PTF_BOLD_END
        pos=span[2]+1
    end
    parts[#parts+1]=item.text:sub(pos)
    local box=Box:new{text=table.concat(parts),face=face(13),width=width,line_height=0.42,
        fgcolor=row:color("ink"),bgcolor=row:color("paper")}
    local draw=box.paintTo
    function box:paintTo(bb,x,y)
        draw(self,bb,x,y)
        local active=self._ptf_char_is_bold
        if not active then return end
        local rects=self.use_xtext and self.getXtextHighlightRects or self.getNonXtextHighlightRects
        for _,span in ipairs(item.marks) do
            local prefix=item.text:sub(1,span[1]-1)
            local word=item.text:sub(span[1],span[2])
            local first=select(2,prefix:gsub("[^\128-\191]",""))+1
            local last=first+select(2,word:gsub("[^\128-\191]",""))-1
            for _,r in ipairs(rects(self,first,last,1,#self.vertical_string_list)) do
                -- Multiplying inverted ink would darken the letters too.
                -- Work in the same day colors as the rest of the panel.
                local inverse = bb:getInverse()==1
                if inverse then
                    bb:setInverse(0)
                    bb:invertRect(x+r.x,y+r.y,r.w,r.h)
                end
                bb:multiplyRectRGB(x+r.x,y+r.y,r.w,r.h,row:color("tint"))
                if inverse then
                    bb:invertRect(x+r.x,y+r.y,r.w,r.h)
                    bb:setInverse(1)
                end
                bb:paintRect(x+r.x,y+r.y+r.h-u(2),r.w,u(1),row:color("ink"))
            end
        end
    end
    return box
end

function View:scroll(forward)
    local r=self.state.result
    if not r or self.cancel and not self.typing then return true end
    if forward and self.next_index then
        r.index,r.offset=self.next_index,self.next_offset
    elseif not forward and (r.index>1 or r.offset>0) then
        if r.offset>0 then r.offset=max(0,r.offset-self.list_h)
        else r.index=max(1,r.index-1) end
    else return true end
    self.row:refresh()
    return true
end

-- Only shape the rows in the viewport. A clipped last row starts the
-- following view. A passage taller than the list can itself be scrolled.
function View:list(row,w,y,h,r)
    self.next_index,self.list_h=nil,h
    local top,bottom=y,y+h
    local parts={}
    row:place({
        paintTo=function(_,bb,x0,y0)
            local view=bb:viewport(x0,y0,w,h)
            for _,p in ipairs(parts) do p.box:paintTo(view,0,p.y) end
            view:free()
        end,
        free=function() for _,p in ipairs(parts) do p.box:free() end end,
    },0,y)
    local function line(box)
        parts[#parts+1]={box=box,y=y-top}
        y=y+box:getSize().h
    end
    y=y-r.offset
    for i=r.index,#r.items do
        local hit=r.items[i]
        local begin=y
        y=y+u(self.input and Screen:getWidth()>Screen:getHeight() and 4 or 10)
        if hit.group==4 and (i==1 or r.items[i-1].group~=4) then
            line(text(row,_("Similar words"),13,w,true,"accent"))
            y=y+u(10)
        end
        local label=T(_("p. %1"),self:pageLabel(hit))
        local chapter=hit.chapter or self.ui.toc:getTocTitleByPage(hit.start)
        hit.chapter=chapter
        if chapter~="" then label=chapter.." · "..label end
        if hit.score>0 then label=label.." · ".._("Near match") end
        line(text(row,label,12,w,true,"accent"))
        y=y+u(4)
        line(passage(row,hit,w))
        y=y+u(10)
        if y<bottom then row:rect(0,y,w,u(1),"rule") end
        y=y+u(1)
        local index=i
        row:target("hit"..i,0,max(top,begin),w,min(y,bottom)-max(top,begin),
            function() self:jump(index) end,true,function() self:details(hit) end)
        if y>=bottom then
            if y-u(11)>bottom then
                self.next_index,self.next_offset=i,i==r.index and r.offset+h or 0
            elseif i<#r.items then self.next_index,self.next_offset=i+1,0 end
            break
        end
    end
end

-- Reuse the fixed button and wait labels. Opening a query should not
-- reshape these strings on the same tick as the keyboard closes.
function View:label(row,key,...)
    if self.label_theme~=row.theme then
        for _,label in pairs(self.labels or {}) do label:free() end
        self.labels,self.label_theme={},row.theme
    end
    local label=self.labels[key]
    if not label then
        label=text(row,...)
        self.labels[key]=label
    end
    return {paintTo=function(_,bb,x,y) label:paintTo(bb,x,y) end,
        getSize=function() return label:getSize() end}
end

function View:draw(row)
    local w,h=self.width,self.height
    if self.ready then
        local image=self.ready
        self.ready=nil
        self:restoreViewport(row,image)
        return w,h
    end
    local y,bh=u(9),u(38)
    local land=Screen:getWidth()>Screen:getHeight()
    local active=self.input and self.input:isKeyboardVisible()
    if active then
        h=min(h,Screen:getHeight()-self.input:getKeyboardDimen().h-self.panel.top-self.panel.head_h)
    end
    local state=self.state
    local action=W.primary(_("Search"),function() self:submit() end)
    local bw=self.button_w or max(u(71),row:textWidth(action.label,u(14))+u(22))
    self.button_w=bw
    local fw=w-bw-u(7)
    self.field_w=fw
    row:rect(0,y,fw,bh,self.input and "accent" or "muted",u(6),u(1.4))
    if self.input then
        local input=self.input
        row:place({paintTo=function(_,bb,x0,y0) input:paintTo(bb,x0,y0) end},u(10),y+u(7))
    else
        local label=state.query~="" and state.query or _("Find in book")
        local field=require("ui/widget/textwidget"):new{text=label,face=face(15),max_width=fw-u(20),truncate_left=true,
            fgcolor=row:color(state.query=="" and "muted" or "ink")}
        row:place(field,u(10),y+(bh-field:getSize().h)/2)
    end
    row:target("field",0,y,fw,bh,function() self:edit() end)
    row:rect(w-bw,y,bw,bh,"fill",u(6))
    local button=self:label(row,"button",action.label,14,bw,true,"white","center","fill")
    row:place(button,w-bw,y+(bh-button:getSize().h)/2)
    row:target("search",w-bw,y,bw,bh,action.run)
    y=y+bh
    local r=state.result
    if not (active and land) then
        local n=r and #r.items or 0
        local label=self.cancel and not self.typing and _("Searching…") or not r and _("All chapters")
            or n==1 and _("1 match") or T(_("%1 matches"),n)
        local count=self.cancel and not self.typing and self:label(row,"busy",label,13,w-u(55),false,"muted")
            or text(row,label,13,w-u(55),false,"muted")
        row:place(count,0,y+(bh-count:getSize().h)/2)
        for i=-1,1 do row:rect(w-u(24)+i*u(6),y+u(18),u(3),u(3),"muted",u(1.5)) end
        row:target("options",w-u(48),y,u(48),bh,function() self:options() end)
        y=y+bh
        row:rect(0,y-u(1),w,u(1),"rule")
    end
    if self.cancel and not self.typing then
        local cancel=self:label(row,"cancel",_("Cancel"),14,w,true,"accent","center")
        row:place(cancel,0,y+u(10))
        row:target("cancel",0,y,w,u(44),function() self:drop(); row:refresh() end)
    elseif r and #r.items>0 and h>y then
        self:list(row,w,y,h-y,r)
    elseif h-y>=u(60) then
        local title=r and _("No matches") or _("Find a passage")
        local help=r and _("Try fewer words or a shorter spelling.") or _("Enter a word or part of a sentence.")
        row:place(text(row,title,15,w,true),0,y+u(14))
        row:place(text(row,help,15,w,false,"muted"),0,y+u(38))
    end
    return w,self.height
end

-- KOReader opens the same book again after some changes of its text, such as
-- the size. The results go along, unless places in the book are named anew.
local kept
local function places(ui)
    local settings=ui.doc_settings
    return settings and settings:readSetting("cre_dom_version")
end

local function resume(ui)
    local was=kept
    kept=nil
    local state=was and was.state
    if state and was.file==ui.document.file and state.places==places(ui) and state.rolling==(ui.rolling~=nil) then
        state.layout=state.layout+1
        return state
    end
    return {query="",layout=0,places=places(ui),rolling=ui.rolling~=nil}
end

function M.widget(panel,width)
    local ui=panel.ui
    local s=ui.search
    if not s._fern_passages then s._fern_passages=resume(ui) end
    local state=s._fern_passages
    local restart=state.restart
    state.restart=nil
    if restart and (restart.panel~=panel or state.large) then
        Search.halt(state)
        settle(state)
        restart=nil
    end
    local inset = panel.pad_l and u(18)-panel.pad_l or 0
    width = width-inset+(panel.pad_r or u(15))-u(15)
    local view=setmetatable({ui=ui,doc=ui.document,search=s,panel=panel,state=state,
        width=width,height=u(Screen:getWidth()>Screen:getHeight() and 405 or 458)-panel.top-panel.head_h-u(2)},View)
    local row=W._row(function(c) return view:draw(c) end,panel.show_parent)
    view.row=row
    view:label(row,"busy",_("Searching…"),13,width-u(55),false,"muted")
    view:label(row,"cancel",_("Cancel"),14,width,true,"accent","center")
    -- The panel adds 12 of its 568 units below the last widget, including
    -- the edge. The scrolling list runs to the edge itself.
    row.width,row.height=width,view.height+u(2)-floor(12*min(Screen:getWidth(),Screen:getHeight())/568+0.5)
    local paint = row.paintTo
    function row:paintTo(bb,x,y) paint(self,bb,x+inset,y) end
    local free,gesture=row.free,row.onGesture
    function row:free()
        view:close()
        free(self)
    end
    function row:onGesture(ev)
        if not view:live() then return end
        if view.input and view.input:onGesture(ev) then return true end
        if ev.ges=="swipe" and view.normal_rail and ev.pos.x<panel.rail_w
                and ev.pos.y>=panel.top and (ev.direction=="north" or ev.direction=="south") then
            view:rail(ev.direction=="north" and 1 or -1)
            return true
        end
        if ev.ges=="swipe" and self.dimen:contains(ev.pos) then
            if ev.direction=="north" then return view:scroll(true) end
            if ev.direction=="south" then return view:scroll(false) end
        end
        return gesture(self,ev)
    end
    state.view=view
    if not view:live() then return row end
    if restart and restart.due then view:defer(restart.due) end
    if restart and restart.request then
        view:submit(restart.request.typing,restart.request.chapter)
    elseif not state.large and (restart or not Search.prepared(state)) then
        -- Only the typing timer or an explicit action starts a search.
        view.warm=Search.request(state,ui,UI,time.monotonic,nil,nil,nil,
            function() return view:live() and state.view==view end,
            function() view.warm=nil end)
    end
    return row
end

-- The reader tells ReaderSearch what happens to the book, by these names.
function M.event(search,name)
    local state=search._fern_passages
    local view=state and state.view
    if name=="onSuspend" then search._fern_suspended=true
    elseif name=="onResume" then search._fern_suspended=nil end
    if name=="onPreserveCurrentSession" then
        search._fern_reopens=true
    elseif name=="onCloseDocument" then
        if view then view:drop(); view:close() end
        if state then Search.release(state) end
        search._fern_passages=nil
        if not search._fern_reopens then
            kept=nil
        elseif state then
            state.restart=nil
            kept={state=state,file=search.ui.document.file}
        end
    elseif not state then
        return
    elseif name=="onSuspend" then
        -- The page is put in order at wake. A refresh now would show.
        state.restart=nil
        state.slept=view and (state.pending or view.delay) and true
        if view then view:stop() end
        Search.halt(state)
    elseif name=="onResume" then
        local slept=state.slept
        state.slept=nil
        if slept and view and view:live() then
            if state.result then view:blur() end
            view:drop()
            view.row:refresh()
        end
    else -- another layout of the same text
        local request=state.pending
        local due=view and view.delay and view.due
        if view then view:stop() end
        Search.release(state)
        state.layout=state.layout+1
        for _,name in ipairs{"result","last"} do
            if state[name] then state[name].offset=0 end
        end
        if not view or not view:live() then return end
        if due then view:defer(due) end
        -- Keep the queued request cancelable, including across sleep and wake.
        state.pending=request
        UI:nextTick(function() -- when the chapters are renewed as well
            if state.view~=view or not view:live() then return end
            if request and state.pending==request then view:submit(request.typing,request.chapter)
            else view.row:refresh() end
        end)
    end
end

function M.rows(ui)
    if available(ui) then return {fern_find=true,{kobo_widget=M.widget}} end
end

return M
