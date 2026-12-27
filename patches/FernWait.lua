-- One table per request. Only the caller can stop work. Closing a window
-- programmatically must never run the button underneath it.
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local W = package.loaded.fern_window or dofile(dir.."FernWindow.lua")
if not (W and W._row and W.frame and W.primary) then return end
local UI = require("ui/uimanager")
local Screen = require("device").screen
local _ = require("gettext")
local F = {}
local min, max, floor = math.min, math.max, math.floor

local controls = {
    find = "cancel", dict = "cancel", wiki = "cancel", trans = "cancel",
    opdssync = "cancel", wificon = "cancel", btcon = "cancel", btscan = "cancel",
    absdown = "hide", bton = "hide", covers = "pause", task = "pause",
    cloudmany = "pause", wikisave = "pause",
}
local function progress(job)
    local n, total = job.current, job.total
    if type(n) == "number" and type(total) == "number" and n >= 0 and n <= total and total > 0
            and total < math.huge then return n / total, n.." / "..total end
end

-- Automatic preparation uses a stationary strip. The blocking fallback
-- can paint a measured fraction, in addition to its line at the bottom.
local function strip(job)
    if job.strip then job.strip:refresh(); return end
    local bar = W._row(function(row)
        local width = Screen:getWidth()
        row:rect(0,0,width,14,"tint")
        if job.percent and job.percent > 0 then
            row:rect(0,0,floor(job.percent*width/100),14,"accent")
        else
            for x=0,width-14,22 do
                for y=0,13 do row:rect(x+13-y,y,5,1,"accent") end
            end
        end
        return width,14
    end)
    bar.toast = true
    local below = UI:getTopmostVisibleWidget()
    bar.disable_double_tap = below and below.disable_double_tap
    function bar:handleEvent(event)
        if event.handler=="onShow" then return self:onShow() end
        if event.handler=="onCloseWidget" then
            self:free()
            UI:setDirty(nil,"ui",self.dimen)
        end
    end
    job.strip = bar
    UI:show(bar)
end

local function retire(job)
    if job.strip then job.strip:close(); job.strip = nil end
    if job.delay then UI:unschedule(job.delay); job.delay = nil end
    if job.reply then UI:unschedule(job.reply); job.reply = nil end
    local w = job.window
    job.window = nil
    if w then w:close() end
end

local function button(job, id)
    return function()
        if job.finished or job.hidden or not job.window then return end
        if job.valid and not job.valid() then job.finished = true; retire(job); return end
        local action = job.action
        if id == "hide" then job.hidden = true
        elseif id ~= "pause" and id ~= "continue" then job.finished = true end
        retire(job)
        if action then action(id) end
    end
end

-- Pick the most even breaks for the same number of lines. Measure the
-- words once, including the translated labels, only when the line wraps.
local function balanced(row, text, size, width)
    if #text > 512 or text:find("\n") or row:textWidth(text,size) <= width then return text end
    local words, lengths = {}, {}
    local space = row:textWidth("a a",size)-row:textWidth("aa",size)
    for word in text:gmatch("%S+") do
        words[#words+1] = word
        lengths[#words] = row:textWidth(word,size)
    end
    local cost, stop = { [#words+1]=0 }, {}
    for i=#words,1,-1 do
        local used = 0
        for j=i,#words do
            used = used+lengths[j]+(j>i and space or 0)
            if j>i and used>width-12 then break end
            local score = cost[j+1]+(width-used)^2+(j==i and 4 or 2)*width^2
            if not cost[i] or score<cost[i] then cost[i],stop[i]=score,j end
        end
    end
    local lines,i = {},1
    while i<=#words do
        lines[#lines+1]=table.concat(words," ",i,stop[i])
        i=stop[i]+1
    end
    return table.concat(lines,"\n")
end

-- Inspect the already painted page without selecting text or asking the
-- reader to reflow. CREngine draws a single-pixel separator one seventh
-- of a page wide at the left or right text margin (lvdocview.cpp).
function F.clearTop(bb, document, top, width, height, bottom)
    local function shade(x,y) return bb:getPixel(x,y):getColor8().a end
    local function gap(y)
        local paper = shade(0,y)
        for x=1,width-1,2 do
            if math.abs(shade(x,y)-paper)>12 then return false end
        end
        return true
    end
    local first=top
    if not gap(top) and top>0 and not gap(top-1) then
        local blank=0
        for y=top-1,max(0,top-160),-1 do
            blank=gap(y) and blank+1 or 0
            if blank>=5 then first=y+2; break end
        end
    end
    if not (document and document.getPageMargins) then return first end
    local ok,margins=pcall(document.getPageMargins,document)
    if not ok or not margins then return first end
    bottom=min(bottom or height,height-(margins.bottom or 0))
    if top>=bottom then return first end
    -- Only consider an isolated one-pixel rule of the exact width and
    -- alignment drawn by CREngine. A chapter rule is not a footnote.
    local span=floor(width/7)
    local function separator(x,y)
        if x<=0 or x+span>=width then return false end
        local ink=shade(x,y)
        if math.abs(ink-shade(0,y))<12 or ink~=shade(x+span-1,y)
                or shade(x-1,y)==ink or shade(x+span,y)==ink then return false end
        for col=x+1,x+span-2 do if shade(col,y)~=ink then return false end end
        return gap(y-1) and gap(y+1)
    end
    -- Require text directly below the rule, continuing into the actual
    -- wait. Never search through a large blank or into the upper page.
    local function touches(y)
        local blank=0
        for line=y+1,bottom-1 do
            if gap(line) then
                blank=blank+1
                if blank>48 then return false end
            else
                if line>=top then return true end
                blank=0
            end
        end
        return false
    end
    for y=first-1,max(7,floor(height*0.75)),-1 do
        if separator(margins.left or 0,y) or separator(width-(margins.right or 0)-span,y) then
            if touches(y) then return y-7 end
            break
        end
    end
    return first
end

local function makeRoom(w,job,bb,top)
    local width,height=Screen:getWidth(),Screen:getHeight()
    if top<=0 or top>=height or not bb.getPixel then return end
    local player=job.player and job.player()
    local bottom=player and player.y or height
    local first=F.clearTop(bb,job.document,top,width,height,bottom)
    if first>=bottom then return end
    local paint=w.rgb and bb.paintRectRGB32 or bb.paintRect
    paint(bb,0,first,width,bottom-first,w:color("paper"))
    paint(bb,0,top,width,2,w:color("rule"))
    local area=require("ui/geometry"):new{x=0,y=first,w=width,h=bottom-first}
    if not w.cleared or w.cleared.y~=first or w.cleared.w~=width or w.cleared.h~=area.h then
        UI:setDirty(nil,"ui",w.cleared and w.cleared:combine(area) or area)
        w.cleared=area
    end
end

local function restore(w)
    if w.cleared then UI:setDirty(nil,"ui",w.cleared); w.cleared=nil end
end

-- Keep the book and both players interactive. In particular a second Play
-- belongs to the same request. Never cover an existing player or reflow text.
local function startLine(job)
    local fallback = job.kind == "percentage"
    local function placement()
        local w, h = Screen:getWidth(), Screen:getHeight()
        local d = job.player and job.player()
        if d and d.w > 0 and d.h > 0 then
            return w-22, d.y-45
        end
        return w-22, h-45
    end
    local function build(row)
        local right, cy = placement()
        row.right, row.cy = right, cy
        local text = job.reply and _("Still loading…") or job.mark and (job.title or _("Loading audiobook…"))
        if fallback and job.percent and job.percent > 0 then text = text.." "..job.percent.."%" end
        row.message = text or nil
        local label = fallback and _("Can’t be stopped.") or _("Cancel")
        local bw = max(170, row:textWidth(label, 32)+(fallback and 12 or 60))
        local icon = job.mark and 56 or 0
        local room = right-bw-28-icon-24
        local wide = text and (fallback or row:textWidth(text,36)+8 > room)
        local width = wide and min(Screen:getWidth()-44,1220)-icon or room
        if text then width = min(width,row:textWidth(text,wide and 38 or 36)+4) end
        row.wrapped = wide and balanced(row,text,38,width) or text
        if wide then
            local widest=0
            for line in row.wrapped:gmatch("[^\n]+") do widest=max(widest,row:textWidth(line,38)) end
            width=min(width,widest+8)
        end
        local box = text and row:box(row.wrapped, wide and 38 or 36, width, { align = wide and "left" or "right" })
        local height = box and box:getSize().h or 0
        local extra = wide and height+22 or 0
        local y = 45+extra
        row.y = cy-y
        row:rect(0, extra, right+16, 90, "paper")
        if wide then row:rect(0, 0, Screen:getWidth(), extra, "paper") end
        if box then
            local x = (wide and Screen:getWidth()-22 or right-bw-28)-width
            local mid = wide and 12+floor(height/2) or y
            row:place(box, x, mid-height/2)
            if job.mark then
                row:icon("opening-clock", 42, x-56, wide and 14 or mid-21)
            end
        end
        local b = row:box(label,32,bw,{ align = "center", bold = not fallback, fg = fallback and "muted" or "accent" })
        row:place(b,right-bw,y-b:getSize().h/2)
        if not fallback then
            row:rect(right-bw,y-32,bw,64,"accent",32,3)
            row:target("cancel",right-bw-8,y-44,bw+16,88,button(job,"cancel"))
        end
        return wide and Screen:getWidth() or right+16, extra+90
    end
    local row = W._row(build)
    row.dimen.y = row.y
    local previous = UI:getTopmostVisibleWidget()
    row.disable_double_tap = previous and previous.disable_double_tap
    local paint, close = row.paintTo, row.onCloseWidget
    function row:paintTo(bb, x, y)
        local right, cy = placement()
        if not self.closed and (right ~= self.right or cy ~= self.cy) then self:layout() end
        if not self.closed then makeRoom(self,job,bb,self.y-5) end
        paint(self, bb, x, y+self.y)
    end
    function row:refresh()
        if self.closed then return end
        local old = self.dimen
        self:layout()
        self.dimen.y = self.y
        UI:setDirty("all","ui",old:combine(self.dimen))
    end
    function row:onCloseWidget()
        close(self)
        restore(self)
        UI:setDirty(nil,"ui",self.dimen)
    end
    -- Stock sends input to the top window only. Pass the rest to the
    -- same player or reader that had it before Cancel appeared.
    local dispatch = row.handleEvent
    function row:handleEvent(event)
        if dispatch(self,event) then return true end
        local name = event.handler
        if name ~= "onGesture" and name ~= "onKeyPress" and name ~= "onKeyRelease"
                and name ~= "onKeyRepeat" and name ~= "onSetRotationMode" then return end
        local below
        for widget in UI:topdown_widgets_iter() do
            if widget == self then below = true
            elseif below and not widget.toast then
                if not widget.is_always_active then return widget:handleEvent(event) end
                return
            end
        end
    end
    row.key_events.Back = {{ require("device").input.group.Back }}
    function row:onBack()
        if fallback then return true end
        return self:activate("cancel")
    end
    return row
end

local function buttonsOnly(w)
    local gesture = w.onGesture
    function w:onGesture(ev)
        local d,p = self.dimen,ev.pos
        if p.x<d.x or p.x>=d.x+d.w or p.y<d.y or p.y>=d.y+d.h then return true end
        return gesture(self,ev)
    end
    return w
end

-- The window frame, text layout, focus, and primary action are Fern's.
-- A job that cannot be interrupted has no dismiss control.
local function small(job, paused)
    local mode = job.action and controls[job.kind]
    local label = mode == "cancel" and _("Cancel") or mode == "hide" and _("Hide") or _("Pause")
    local actions
    if paused then
        actions = { { id = "stop", label = _("Stop"), run = button(job,"stop") },
            W.primary(_("Continue"), button(job,"continue")) }
    end
    local function body(w,x,y,width,m,room)
        local top = y
        local title = paused and _("Paused") or job.title
        local detail = paused and job.title:gsub("…$", "") or job.detail
        local foot = not paused and (not mode and _("Can’t be stopped.") or mode == "hide"
            and (job.foot or _("It goes on if you hide this.")) or job.foot)
        local v, count = progress(job)
        local bw = max(190,w:textWidth(label,34)+64)
        local inline = not (paused or detail or foot or v) and w:textWidth(title,40)+bw+34 < width-84
        local left, available = x+74, width-84
        y = y+38
        if paused then
            for _,dx in ipairs{16,34} do w:rect(x+dx,y+8,9,38,"accent",3) end
        else
            w:icon("opening-clock",46,x+10,y+(inline and 10 or 4))
        end
        local function line(text,size,pad,style)
            local box = w:box(text,size,available,style)
            box = w:limitText(box, floor((room-320)/3))
            w:place(box,left,y+pad)
            y = y+pad+box:getSize().h
        end
        line(title,40,inline and 6 or 0)
        if detail then line(detail,36,8,{fg="muted"}) end
        if v then
            local n = min(available-80,w:textWidth(count,36)+28)
            local bar = available-n-28
            w:rect(left,y+26,bar,20,"rule",10)
            if floor(v*bar)>0 then w:rect(left,y+26,floor(v*bar),20,"accent",min(10,floor(v*bar/2))) end
            local box = w:box(count,36,n,{bold=true,align="right",fg="accent"})
            w:place(box,left+available-n,y+36-box:getSize().h/2)
            y = y+64
        end
        if foot then line(foot,34,20,{fg="muted"}) end
        if mode and not paused then
            local bx, by = left+available-bw, inline and top+31 or y+26
            local b = w:box(label,34,bw,{align="center",bold=true,fg="accent"})
            w:place(b,bx,by+40-b:getSize().h/2)
            w:rect(bx,by,bw,80,"accent",40,3)
            w:target(mode,bx-8,by-8,bw+16,96,button(job,mode))
            y = by+80
        end
        return inline and 142 or y-top+34
    end
    local w = W.frame{ width=920, buildBody=body, actions=actions }
    function w:onBack()
        if paused then return self:activate("primary") end
        if mode then return self:activate(mode) end
        return true
    end
    return buttonsOnly(w)
end

-- Use the shared row to edit a draft. Its numeric keypad also edits
-- only this draft. Only the outer Set commits the value to the plugin.
function F.editor(N,s)
    local original = s.get()
    if type(original)~="number" or original<s.min or original>s.max then return end
    local draft = original
    local function canSet() return draft~=original and s.get()==original end
    local function body(w,x,y,width,m,room)
        local top=y
        y=y+w:paragraph(s.help,x+8,y+20,width-16,room-200,m.text)+52
        local rm=W.metrics("row")
        local spec = {label="",width=width,valueWidth=width-2*(rm.button+rm.gap)-20,owner=w,format=s.format,
            step=s.step,min=s.min,max=s.max,default=s.default,get=function() return draft end,
            set=function(value) draft=value; w:refresh() end}
        local row=N.row(spec)
        w:place(row,x,y)
        for _,target in ipairs(row.controls) do
            local id=target.id
            w:target(id,x+target.x,y+target.y,target.w,target.h,function()
                if id=="value" then N.edit(setmetatable({label=s.label},{__index=spec}),w)
                else row:activate(id) end
            end,target.enabled)
        end
        return y-top+row.dimen.h+28
    end
    local w=W.frame{title=s.label,width=900,buildBody=body,actions={
        {label=_("Cancel"),cancel=true},
        W.primary(_("Set"),function() if canSet() then s.set(draft) end end,canSet),
    }}
    UI:show(w)
    return w
end

local function resultWindow(job,state)
    local start=job.kind=="start" or job.kind=="percentage"
    local title=state=="complete" and job.result or job.failure or _("No results")
    local function body(w,x,y,width,_,room)
        local left,available=x+76,width-84
        w:icon(state=="failed" and "book-action-warning" or "book-action-info",50,x+5,y+38,"ink")
        local heading=w:box(balanced(w,title,40,available-60),40,available,{bold=true})
        heading=w:limitText(heading,floor(room/2))
        w:place(heading,left,y+36)
        local h=36+max(54,heading:getSize().h)
        if job.help then
            h=h+12
            h=h+w:paragraph(balanced(w,job.help,36,available),left,y+h,available,room-h-12,36)
        end
        return h+10
    end
    local w
    w=W.frame{width=start and 1220 or 960,buildBody=body,
        onClose=function() restore(w) end,
        actions={{label=_("Close"),cancel=true,run=button(job,"close")},
            state=="failed" and job.retry and job.action and W.primary(job.retry_label or _("Retry"),button(job,"retry")) or nil}}
    -- Custom heading uses the smaller face. Keep its text available to
    -- accessibility and diagnostics without drawing a second header.
    w.waitTitle=title
    if start then
        local function position()
            local d=w.dimen
            local player=job.player and job.player()
            local bottom=player and player.y-16 or Screen:getHeight()-22
            d.x=Screen:getWidth()-22-d.w
            d.y=max(0,bottom-d.h)
        end
        local paint,layout=w.paintTo,w.layout
        function w:layout() layout(self); position() end
        function w:paintTo(bb,x,y)
            if self.closed then return end
            position()
            makeRoom(self,job,bb,self.dimen.y-20)
            paint(self,bb,x,y)
        end
        position()
    end
    return buttonsOnly(w)
end

function F.show(job, state, action)
    if job.finished then return end
    if state == "closed" or state == "canceled" or (state == "complete" and not job.result) then
        job.finished = true
        retire(job)
        return
    end
    if job.hidden and state~="failed" and state~="no_results" and state~="complete" then return end
    if job.resultShown and state~=job.state then return end
    job.hidden = nil
    if job.valid and not job.valid() then job.finished = true; retire(job); return end
    job.action = action or job.action
    local w = job.window
    if job.kind == "prepare" then strip(job); return job.strip end
    if state == "again" then
        if not w or job.kind ~= "start" then return end
        local redraw = not job.reply
        if job.reply then UI:unschedule(job.reply) end
        job.reply = function()
            job.reply = nil
            if job.window == w then w:refresh() end
        end
        UI:scheduleIn(3,job.reply)
        if redraw then w:refresh() end
        return w
    end
    if w and job.state == state then
        if job.strip then strip(job) end
        w:refresh()
        return w
    end
    retire(job)
    job.state = state
    if state == "failed" or state == "no_results" or state == "complete" then
        job.resultShown=true
        w=resultWindow(job,state)
    elseif job.kind == "start" or job.kind == "percentage" then
        job.mark = job.kind == "percentage"
        if job.mark then strip(job) end
        w = startLine(job)
        if not job.mark then
            job.delay = function()
                job.delay = nil
                if job.window ~= w then return end
                if job.valid and not job.valid() then return F.show(job,"closed") end
                job.mark = true
                w:refresh()
            end
            UI:scheduleIn(max(0,.7-(job.elapsed or 0)),job.delay)
        end
    else
        w = small(job,state == "paused")
    end
    job.window = w
    UI:show(w)
    return w
end

package.loaded.fern_wait = F
return F
