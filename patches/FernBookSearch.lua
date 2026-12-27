-- Ranked passages. Stream the text in reading order. Keep a sliding window,
-- enough words on each side for an excerpt, and at most the native hit limit.
local S = {}
local min, max = math.min, math.max
local ffi = require("ffi")
ffi.cdef[[
int utf8proc_category(int32_t);
int32_t utf8proc_tolower(int32_t);
ptrdiff_t utf8proc_decompose_char(int32_t,int32_t*,ptrdiff_t,int,int*);
ptrdiff_t utf8proc_iterate(const uint8_t*,ptrdiff_t,int32_t*);
ptrdiff_t utf8proc_encode_char(int32_t,uint8_t*);
]]
local utf = ffi.loadlib and ffi.loadlib("utf8proc", "3")
local cp, buf, bytes = ffi.new("int32_t[1]"), ffi.new("int32_t[32]"), ffi.new("uint8_t[4]")
local function length(s) return select(2, s:gsub("[^\128-\191]", "")) end

local function letter(code)
    return ffi.string(bytes,utf.utf8proc_encode_char(code,bytes))
end

-- What one character is to a search, and what it compares as. Accents go.
-- Letters joined into one ("ﬃ") count as the letters they stand for.
local WORD, CJK, RAISED, MARK, SKIP = 1,2,3,4,5
local LIGATURES = {[0xE6]="ae",[0xC6]="ae",[0x153]="oe",[0x152]="oe"}
local function kana(c) return c==0x3099 or c==0x309A or c==0xFF9E or c==0xFF9F end
local function ideograph(c)
    return c>=0x2E80 and (c<=0x2FDF or c>=0x3005 and c<=0x3007 or c>=0x3021 and c<=0x3035
        or c>=0x303B and c<=0x312F or c>=0x31A0 and c<=0x31FF or c>=0x3400 and c<=0x4DBF
        or c>=0x4E00 and c<=0x9FFF or c>=0xF900 and c<=0xFAFF or c>=0xFF66 and c<=0xFF9F
        or c>=0x1B000 and c<=0x1B16F or c>=0x20000 and c<=0x3FFFF)
end
local function fold(code)
    local category = utf.utf8proc_category(code)
    local kind = false
    if kana(code) then kind=MARK
    elseif category==27 then kind = code~=0x200B and SKIP or false
    elseif category<1 or category>11 then return false
    elseif category>=6 and category<=8 then kind=MARK
    elseif code==0xB2 or code==0xB3 or code==0xB9 or code==0x2070 or code>=0x2074 and code<=0x2079 then kind=RAISED
    elseif ideograph(code) then kind=CJK
    else kind=WORD end
    if not kind or kind==SKIP then return kind,"" end
    if LIGATURES[code] then return kind,LIGATURES[code] end
    -- Canonical decomposition, compatible letters, and STRIPMARK. The voiced
    -- sound marks of Japanese are no accents, they make another letter.
    local voiced = kind==CJK or kana(code)
    local options = 16 + (category~=11 and 4 or kind==RAISED and 4 or 0) + (voiced and 0 or 8192)
    local count,key = utf.utf8proc_decompose_char(utf.utf8proc_tolower(code),buf,32,options,nil),{}
    for i=0,tonumber(count)-1 do key[#key+1]=letter(utf.utf8proc_tolower(buf[i])) end
    return kind,table.concat(key)
end
local kinds,keys = {},{}

-- Preserve source byte ranges. Fold only comparison keys. The host runner
-- can supply its own utf8proc through ffi.loadlib just as the reader does.
-- Chinese and Japanese don't mark their words, so there each character is
-- emitted on its own.
local function words(text, emit, check)
    if not text:find("[\128-\255]") then
        for a,w,b in text:gmatch("()(%w+)()") do emit(a,b-1,w:lower()) end
        return
    end
    local p, first, last, sort, key = 1, nil, nil, nil, {}
    local function finish()
        if #key > 0 then emit(first,last,table.concat(key),sort) end
        first, sort, key = nil, nil, {}
    end
    local source = ffi.cast("const uint8_t*", text)
    while p <= #text do
        local code,n = source[p-1],1
        local kind,part = false,nil
        if code<128 then
            if code>=48 and code<=57 or code>=97 and code<=122 then kind,part = WORD,string.char(code)
            elseif code>=65 and code<=90 then kind,part = WORD,string.char(code+32) end
        else
            n = tonumber(utf.utf8proc_iterate(source+p-1,#text-p+1,cp))
            if n>0 then
                code = cp[0]
                kind = kinds[code]
                if kind==nil then
                    kind,keys[code] = fold(code)
                    kinds[code] = kind
                end
                part = keys[code]
            end
            n = max(1,n)
        end
        if kind==MARK then
            if first then key[#key+1],last = part,p+n-1 end
        elseif not kind then
            finish()
        elseif kind~=SKIP then
            if kind~=sort or kind==CJK then finish() end
            first,sort,last = first or p,kind,p+n-1
            key[#key+1] = part
        end
        p = p + n
        check()
    end
    finish()
end

-- A soft hyphen shows only where a line breaks there.
local function plain(s) return s:find("\194",1,true) and s:gsub("\194\173","") or s end

-- Two neighbors that are also written as one word: "light-house", "light house".
local function joint(gap,a,b)
    gap = plain(gap)
    if gap=="" or gap=="-" or gap=="\u{2010}" or gap=="\u{2011}" then return true end
    return a>1 and b>1 and (gap==" " or gap=="- " or gap=="\u{2010} ")
end

local function chars(word)
    local c = {}
    for letter in word:gmatch("[^\128-\191][\128-\191]*") do c[#c+1] = letter end
    return c
end

-- Restricted Damerau-Levenshtein within a band of one or two edits.
local function cost(q, w, check)
    if q.parts then return end -- several characters, see below
    if q.key == w.key then return 0 end
    if q.exact then return end
    if q.n >= 2 and w.key:sub(1,#q.key) == q.key then return 2 end
    if q.n >= 3 and w.key:find(q.key,1,true) then return 3 end
    local limit = q.n >= 8 and 2 or q.n >= 4 and 1 or 0
    if limit == 0 or math.abs(q.n-w.n) > limit then return end
    local a,b = q.chars,chars(w.key)
    local prev,older = {},{}
    for j=0,limit do prev[j] = j end
    for i=1,#a do
        local row, low = {[0]=i}, 99
        for j=max(1,i-limit),min(#b,i+limit) do
            local d = min((row[j-1] or 99)+1,(prev[j] or 99)+1,
                (prev[j-1] or 99)+(a[i] == b[j] and 0 or 1))
            if i>1 and j>1 and a[i] == b[j-1] and b[j] == a[i-1] then
                d = min(d,(older[j-2] or 99)+1)
            end
            row[j], low = d, min(low,d)
        end
        if low > limit then return end
        older,prev = prev,row
        if i%16 == 0 then check() end
    end
    if prev[#b] <= limit then return 3+prev[#b] end
end

local function better(a,b)
    if a.group ~= b.group then return a.group < b.group end
    if a.extra ~= b.extra then return a.extra < b.extra end
    if a.score ~= b.score then return a.score < b.score end
    return a.order < b.order -- source order also breaks ties on the same page
end

-- The root is the worst retained match. A better late hit replaces it.
local function keep(heap, hit, limit)
    local i = #heap + 1
    if i > limit then
        if not better(hit,heap[1]) then return end
        i = 1
        while 2*i <= limit do
            local child = 2*i
            if child<limit and better(heap[child],heap[child+1]) then child=child+1 end
            if not better(hit,heap[child]) then break end
            heap[i],i = heap[child],child
        end
    else
        while i>1 do
            local parent = math.floor(i/2)
            if not better(heap[parent],hit) then break end
            heap[i],i = heap[parent],parent
        end
    end
    heap[i] = hit
end

-- One term can take two neighbors, or several characters of Chinese or
-- Japanese: spans then holds how many words of the text it covers.
local function align(q, t, start, stop, fixed, check)
    local order,counts,absent = {},{},0
    for i=1,#q do
        order[i] = i
        if not fixed then
            local n,id = 0,q[i].id
            for k=start,stop do if t[k].costs[id] then n=n+1 end end
            if n==0 then
                absent=absent+1
                if #q<3 or absent>1 then return end
            end
            counts[i]=n
        end
        check()
    end
    if not fixed then
        table.sort(order,function(i,j)
            return counts[i]<counts[j] or counts[i]==counts[j] and i<j
        end)
    end
    local positions, used = {},{}
    local sum, worst, extra, wide, first,last = 0,0,0,0,stop,start
    local at = start
    for _,i in ipairs(order) do
        local id = q[i].id
        local pos,price
        if fixed then
            pos = at
            price = t[pos] and t[pos].costs[id]
        else
            for k=start,stop do
                local c = t[k].costs[id]
                if c and not used[k] and (not price or c<price or c==2 and price==2 and t[k].n<t[pos].n) then
                    local free,spans = true,t[k].spans
                    for n=1,(spans and spans[id] or 1)-1 do free=free and not used[k+n] end
                    if free then pos,price = k,c end
                end
            end
        end
        if not price then
            if fixed or #q<3 or positions.missing then return end
            positions.missing=true
        else
            local span = t[pos].spans and t[pos].spans[id] or 1
            at = pos+span
            first,last = min(first,pos),max(last,at-1)
            positions[i] = pos
            for k=pos,at-1 do used[k]=true end
            sum,worst,wide = sum+price,max(worst,price),wide+span-1
            extra = extra+max(0,t[pos].n-q[i].n)
        end
        check()
    end
    -- One forgotten word is allowed only with two substantive anchors.
    -- A short article or a spelling suggestion cannot stand in for either.
    local previous, anchors, backwards = nil,0,0
    for i=1,#q do
        local p=positions[i]
        if p then
            if previous and p<previous then backwards=backwards+1 end
            if q[i].n>=3 and t[p].costs[q[i].id]<=2 then anchors=anchors+1 end
            previous=p
        end
    end
    if positions.missing and anchors<2 then return end
    local score=sum*6 + last-first+1-#q-wide + backwards*5 + (positions.missing and 61 or 0)
    local group = positions.missing and 5 or worst>=4 and 4 or worst>0 and worst or score>0 and 1 or 0
    return {group=group,score=score,extra=group==2 and extra or 0,order=first,last=last,used=used}
end

-- Offsets in a CREngine text run count codepoints. A run boundary can
-- fall in the middle of a word, so start and end resolve independently.
local function position(w, ending)
    local block = w.block
    if not block or not block.runs then return ending and w.finish or w.start end
    local index = ending and w.b or w.a
    local runs = block.runs
    local i = #runs
    while i>1 and runs[i][1]>index do i=i-1 end
    local run = runs[i]
    local part = block.text:sub(run[1],ending and index or index-1)
    local offset = block.ascii and #part or length(part)
    local path = ""
    for i=2,#run do path=run[i]..path end
    return path.."."..offset
end

-- The page a word starts on, from where the pages begin in its block. The
-- cells of a table row stand side by side, only CREngine knows their pages.
local function page(w)
    local pages = w.block and not w.block.cell and w.block.pages
    if not pages then return end
    local n
    for i=1,#pages,2 do
        if pages[i]>w.a then break end
        n = pages[i+1]
    end
    return n
end

-- A page's boxes are packed, four 16-bit numbers for each word.
local function box(w)
    local b = w.block.box
    local p = ffi.cast("const uint16_t*",w.block.boxes)+4*(w.index-1)
    return {x=b[1]+p[0]*b[3],y=b[2]+p[1]*b[3],w=(p[2]-p[0])*b[3],h=(p[3]-p[1])*b[3]}
end

local function excerpt(hit,t,count,tail)
    local a,b = hit.order,hit.last
    local first,last = a,b
    local size = t[b].offset + t[b].len - t[a].offset
    while size < 132 and (a>1 or b<count) do
        if a>1 and (first-a<=b-last or b==count) then a=a-1 else b=b+1 end
        size = t[b].offset + t[b].len - t[a].offset
    end
    local text,marks = a>1 and "… " or plain(t[a].gap),{}
    hit.start, hit["end"] = position(t[first]),position(t[last],true)
    hit.page = page(t[first])
    local boxed = t[first].block and t[first].block.boxes
    if boxed then hit.boxes={} end
    for i=a,b do
        local w = t[i]
        local gap,word = plain(w.gap),plain(w.text)
        if i>a then text=text..gap end
        if hit.used[i] then
            local mark = marks[#marks]
            if i>a and gap=="" and hit.used[i-1] then mark[2]=#text+#word
            else marks[#marks+1]={#text+1,#text+#word} end
            if boxed then hit.boxes[#hit.boxes+1]=box(w) end
        end
        text=text..word
    end
    hit.text,hit.marks = text..(b<count and " …" or tail),marks
    hit.used,hit.last = nil,nil
end

local function noop() end

-- The terms of a query. A run of Chinese or Japanese is one term. Every two
-- neighbors that may also be one word give one more way to read the query.
local function terms(query,check)
    local q,variants = {},{}
    local ending,joins = nil,{}
    words(query,function(a,b,key,kind)
        local last = q[#q]
        local gap = last and query:sub(ending+1,a-1)
        ending = b
        if kind==CJK then
            if last and last.exact and gap=="" then
                last.parts = last.parts or {last.key}
                last.parts[#last.parts+1] = key
                last.key = last.key..key
                last.n = last.n+length(key)
                return
            end
        elseif last and not last.exact and joint(gap,last.n,length(key)) then
            joins[#q+1] = last.key..key
        end
        q[#q+1]={id=#q+1,key=key,n=length(key),chars=chars(key),exact=kind==CJK}
    end,check)
    for i=2,#q do
        if joins[i] then
            local v = {key=joins[i],id=#q+#variants+1}
            for j=1,#q do
                if j==i-1 then v[#v+1]={id=v.id,key=v.key,n=length(v.key)}
                elseif j~=i then v[#v+1]=q[j] end
            end
            variants[#variants+1]=v
        end
    end
    return q,variants
end

function S.scan(query, source, limit, check, accept)
    if #query>4096 then return nil,"long" end
    local q,variants = terms(query,check)
    local hits = {}
    if #q==0 then return hits end
    if #q>64 then return nil,"long" end
    local long,whole = {},{}
    for _,term in ipairs(q) do
        if term.parts then
            if #term.parts>64 then return nil,"long" end
            long[#long+1]=term
        elseif not term.exact then whole[#whole+1]=term end
    end
    local t,pending,cache = {},{},{}
    local joined,head = {},1
    local count,start,offset,tail,serial = 0,1,0,"",0
    local prior,prior_end,total,order = nil,0,0,0
    local function commit()
        if not prior then return end
        total=total+1
        keep(hits,prior,limit)
        prior=nil
    end
    local function offer(h)
        if not h then return end
        local previous=pending[h.order]
        if not previous or better(h,previous) then pending[h.order]=h end
    end
    local function try(v,stop)
        if t[start].costs[v[1].id] then offer(align(v,t,start,stop,true,check)) end
        if #v>1 then offer(align(v,t,start,stop,false,check)) end
    end
    local spare
    local function step()
        local stop = min(count,start+#q+9)
        if t[start].candidate then
            if start+#q-1<=count then try(q,stop) end
            while joined[head] and joined[head][1]<start do joined[head],head=nil,head+1 end
            local i=head
            while joined[i] and joined[i][1]<=stop do
                try(joined[i][2],stop)
                i=i+1
            end
        end
        local hit=pending[start]
        if hit then
            pending[start]=nil
            if start>prior_end then commit() end
            local first=hit.order
            hit.order=order+1
            if (not prior or better(hit,prior)) and (not accept or accept(t[start])) then
                prior_end = hit.last
                order=order+1
                if #hits<limit or better(hit,hits[1]) then
                    hit.order=first
                    excerpt(hit,t,count,tail)
                    hit.order=order
                    prior=hit
                end
            end
        end
        -- The excerpt has copied everything it needs from this end of the
        -- window. Reuse the record for the next word.
        spare,t[start-132]=t[start-132],nil
        start=start+1
        check()
    end
    -- Costs are shared by all places of a word. These belong to one place.
    local function span(w,id,price,size)
        if not w.spans then
            local costs={}
            for i=1,#q+#variants do costs[i]=w.costs[i] end
            w.costs,w.spans=costs,{}
        end
        if w.costs[id] and w.costs[id]<=price then return end
        w.costs[id],w.spans[id],w.candidate=price,size,true
    end
    local function neighbors(w)
        for _,term in ipairs(long) do
            local n=#term.parts
            local k=0
            while k<n do
                local other=t[count-k]
                if not other or other.block~=w.block or other.key~=term.parts[n-k]
                        or k<n-1 and other.gap:find("%S") and plain(other.gap):find("%S") then break end
                k=k+1
            end
            if k==n then span(t[count-n+1],term.id,0,n) end
        end
        local previous=t[count-1]
        if not previous or previous.block~=w.block then return end
        for _,term in ipairs(whole) do
            if #term.key==#previous.key+#w.key and term.key:sub(#previous.key+1)==w.key
                    and term.key:sub(1,#previous.key)==previous.key and joint(w.gap,previous.n,w.n) then
                span(previous,term.id,1,2)
            end
        end
    end
    local function push(text,location,finish,block)
        local prev=1
        local ascii=block and block.ascii
        local function token(a,b,key,index)
            local word=text:sub(a,b)
            key=key or word
            local gap=tail..text:sub(prev,a-1)
            if gap~=" " and gap~="" then gap=gap:gsub("%s+"," ") end
            tail,prev="",b+1
            local match=cache[key]
            if not match then
                match={key=key,n=length(key),costs={}}
                for i=1,#q do
                    local c=cost(q[i],match,check)
                    if c then match.costs[i]=c; match.candidate=true end
                end
                for _,v in ipairs(variants) do
                    if v.key==key then
                        match.costs[v.id],match.candidate=1,true
                        match.variants=match.variants or {}
                        table.insert(match.variants,v)
                    end
                end
                if serial==8192 then cache,serial={},0 end
                cache[key],serial=match,serial+1
            end
            local w=spare or {}
            spare=nil
            w.gap,w.text,w.start,w.finish,w.index=gap,word,location,finish,index
            w.key,w.n,w.costs,w.candidate=key,match.n,match.costs,match.candidate
            w.block,w.a,w.b,w.spans=block,a,b,nil
            w.len=ascii and #word or word==key and match.n or length(word)
            w.offset=offset+((ascii or gap==" " or gap=="") and #gap or length(gap))
            offset=w.offset+w.len
            count=count+1
            t[count]=w
            if match.variants then
                for _,v in ipairs(match.variants) do joined[#joined+1]={count,v} end
            end
            neighbors(w)
            if count>=start+#q+10+132 then step() end
        end
        if block and block.tokens then
            local tok=block.tokens
            for i=1,#tok,3 do
                token(tok[i],tok[i+1],tok[i+2],(i+2)/3)
            end
        else
            words(text,token,check)
        end
        tail=(tail..text:sub(prev)):gsub("%s+"," ")
        if #tail>512 then tail=" " end
        if block then tail=tail.." " end
    end
    local function finish()
        while start<=count do step() end
        commit()
        prior_end=0
        count,start,offset,tail,t=0,1,0,"",{}
        joined,head={},1
    end
    source(push,finish,check)
    finish()
    table.sort(hits,better)
    return hits,total>=limit
end

-- A suspended coroutine owns no timer after Cancel. Even a callback already
-- removed from the scheduler's queue has to recheck the document identity.
function S.start(ui,clock,valid,work,done)
    local live,deadline,ticks=true,0,0
    local co=coroutine.create(function()
        return work(function()
            ticks=ticks+1
            if ticks>=256 or clock()>=deadline then coroutine.yield() end
        end)
    end)
    local function advance()
        if not live or not valid() then co=nil; return end
        deadline,ticks=clock()+2500,0
        local ok,result,status=coroutine.resume(co)
        if not ok or coroutine.status(co)=="dead" then
            live,co=false,nil
            if valid() then done(ok,result,status) end
        else
            ui:scheduleIn(result or 0.001,advance)
        end
    end
    ui:scheduleIn(0.001,advance)
    return function()
        live,co=false,nil
        ui:unschedule(advance)
    end
end

-- Only the child touches the text layer. An anonymous mapping holds
-- length-prefixed blocks and a separate, replaceable set of ranked hits.
-- MAP_SHARED commits pages on demand. Nothing is written to the book.
local C = ffi.C
local buffer = require("string.buffer")
local HEAD, DATA, SIZE = 32, 16*1024*1024, 24*1024*1024
local coder,reader = buffer.new(),buffer.new()
local function put(data, offset, limit, record)
    -- No string is made of it: see walk().
    local encoded,size = coder:reset():encode(record):ref()
    local next_offset = math.floor((offset+size+7)/4)*4
    if next_offset>limit then error("too large") end
    ffi.cast("uint32_t*",data+offset)[0]=size
    ffi.copy(data+offset+4,encoded,size)
    return next_offset
end

-- Keep the ranked list compact. Opening one item materializes only
-- that item, without keeping the whole previous shared buffer alive.
local packed = {__index=function(item,key)
    local hit=buffer.decode(item[1])
    item[1]=nil
    setmetatable(item,nil)
    for k,v in pairs(hit) do item[k]=v end
    return item[key]
end}
local function get(data,offset,limit,lazy)
    assert(offset+4<=limit)
    local size=ffi.cast("uint32_t*",data+offset)[0]
    assert(offset+4+size<=limit)
    local following,from=math.floor((offset+size+7)/4)*4,data+offset+4
    if lazy then return following,setmetatable({ffi.string(from,size)},packed) end
    return following,reader:set(from,size):decode()
end

-- Tokens keep a comparison key only where it differs from the text.
local function tokenize(text,cuts)
    local tokens,from = {},1
    local function part(to)
        words(text:sub(from,to),function(a,b,key)
            local j=#tokens
            a,b=a+from-1,b+from-1
            tokens[j+1],tokens[j+2],tokens[j+3]=a,b,key~=text:sub(a,b) and key
        end,noop)
        from=to+1
    end
    for _,cut in ipairs(cuts) do part(cut-1) end
    part(#text)
    return tokens
end

-- CREngine's own functions find a place such as p[7999] by counting its
-- neighbors again, for every step. Its HTML writer walks the book once, so
-- the places are counted along with it here. The flags ask for the way each
-- element is laid out, after the attributes, and for a mark around texts.
-- A place stays in steps, inner ones first: the reader's LuaJIT compares each
-- new string with all others of the same length, start and end, which for a
-- book full of whole places takes longer than all the rest.
local HTML = 0x0400+0x0002
local ENTITIES = {amp="&",lt="<",gt=">"}
local NAMES = setmetatable({},{__index=function(names,name) -- without a namespace
    names[name] = "/"..name:gsub("^.*:","")
    return names[name]
end})
local function walk(html,frame,boxed,begins,text,split,annotated)
    local pos,serial = 1,0
    local open,close = "\u{27EA}","\u{27EB}"
    while pos<=#html do
        local first,second = html:byte(pos,pos+1)
        if first==0xE2 and html:find(open,pos,true)==pos then
            local from,ending = pos+3,pos+3
            repeat
                ending = assert(html:find(close,ending,true))+3
                local after = html:byte(ending)
            until not after or after==0x3C or after==0xE2 and html:find(open,ending,true)==ending
            pos = ending
            local run = html:sub(from,ending-4)
            if run:find("&",1,true) then run = run:gsub("&(%a+);",ENTITIES) end
            local base = frame.base
            local n = (base[1] or 0)+1
            base[1] = n
            if not frame.hidden then
                local step = "/text()["..n.."]"
                text(run,frame,step,base.starts and base.starts[n>1 and step or "/text()"])
            end
        elseif first==0x3C and second==0x2F then -- </
            frame = frame.parent
            pos = assert(html:find(">",pos,true))+1
        elseif first==0x3C then
            local _,ending,step,layout,empty = html:find("^<(%S+).- ~([%a?]-)([?/]?)>",pos)
            step = NAMES[assert(step)]
            local name = step:sub(2)
            local box = boxed[name]
            local base = frame.base
            local own = base
            if not box then
                local n = (base[step] or 0)+1
                base[step] = n
                local full = step.."["..n.."]"
                own = {up=base,step=full,starts=base.starts and base.starts[n>1 and full or step]}
            end
            local child = {parent=frame,base=own,hidden=frame.hidden or layout=="X",
                ruby=frame.ruby or name=="ruby",aside=frame.aside or name=="rt" or name=="rp",
                raised=frame.raised,sub=frame.sub or name=="sub",box=name=="inlineBox"}
            child.cell = frame.cell or not child.ruby and layout:sub(1,1)=="T" or nil
            if name=="sup" or name=="a" then
                serial = serial+1
                child.raised = serial
            end
            if not child.hidden then
                if name=="br" or layout~="i" and not frame.box and not child.ruby then split() end
                if name=="ruby" and not frame.ruby then annotated() end
                if not box and own.starts then begins(own.starts) end
            end
            if empty=="" then frame=child end
            pos = ending+1
        else
            pos = html:find("[<\226]",pos+1) or #html+1
        end
    end
end

local BOXES = {autoBoxing=true,tabularBox=true,rubyBox=true,mathBox=true,floatBox=true,inlineBox=true}
local function prepareText(book,doc,data,offset)
    -- Where each page begins, by the steps to the place CREngine gives for it.
    local starts,last = {},doc:getPageCount()
    local top
    for n=1,last do
        local xp = doc:getPageXPointer(n)
        if xp then
            top = top or xp
            local path,at = xp:match("^(.*)%.(%d+)$")
            local node = starts
            for step in (path or xp):gmatch("/[^/]+") do
                step = step:gsub("%[1%]$","")
                node[step] = node[step] or {}
                node = node[step]
            end
            node[#node+1] = {tonumber(at) or 0,n}
        end
    end
    local current,unsure,due = nil,{},nil
    local function reached(n)
        if current and n~=current+1 then unsure[current]=true end
        current = n
    end
    local function block()
        return {parts={},runs={},size=0,cuts={}}
    end
    -- The words above the text are blocks of their own, one for each ruby.
    local main,asides = block(),{}
    local function write(b)
        if b.size==0 then return end
        local text = table.concat(b.parts)
        offset = put(data,offset,DATA,{text=text,runs=b.runs,tokens=tokenize(text,b.cuts),
            pages=b.pages,cell=b.cell,ascii=not text:find("[\128-\255]")})
    end
    local function flush()
        if main.size>0 then write(main); main=block() end
        for _,aside in ipairs(asides) do write(aside) end
        asides = {}
    end
    local function annotated() asides[#asides+1],main.base = block(),nil end
    local function begins(found)
        for _,start in ipairs(found) do
            if start[1]==0 then due=due or {}; due[#due+1]=start[2] end
        end
    end
    local function text(run,frame,step,found)
        if frame.aside and #asides==0 then annotated() end
        local b = frame.aside and asides[#asides] or main
        b.cell = b.cell or frame.cell
        if not b.pages then b.pages,b.page = current and {1,current} or {},current end
        local function mark(to,byte)
            to.pages[#to.pages+1],to.pages[#to.pages+2],to.page = byte,current,current
        end
        local function start(byte,n)
            reached(n)
            mark(b,b.size+byte)
            -- The page begins with the text below the annotation as well.
            if b~=main and main.size>0 then
                mark(main,max(main.base or main.size+1,main.pages[#main.pages-1] or 1))
            end
        end
        if current and b.page~=current then mark(b,b.size+1) end
        for _,n in ipairs(due or {}) do start(1,n) end
        due = nil
        for _,place in ipairs(found or {}) do
            local byte = 1
            for _=1,place[1] do byte = (run:find("[^\128-\191]",byte+1) or #run+1) end
            start(byte,place[2])
        end
        if b~=main then main.under = true
        elseif frame.ruby and (main.under or not main.base) then main.base,main.under = b.size+1,nil end
        -- The raised number of a note is not a part of the word beside it.
        local other = b.frame
        if other and other~=frame then
            local number,before = run:find("^%d+$"),b.parts[#b.parts]
            if number and (frame.raised and frame.raised~=other.raised
                        or not frame.sub and before:find("[%a\128-\255]$"))
                    or before:find("^%d+$") and other.raised and other.raised~=frame.raised then
                b.cuts[#b.cuts+1] = b.size+1
            end
        end
        b.frame = frame
        b.parts[#b.parts+1] = run
        local steps,base = {b.size+1,step},frame.base
        while base do
            steps[#steps+1] = base.step
            base = base.up
        end
        b.runs[#b.runs+1] = steps
        b.size = b.size+#run
        if b.size>DATA then error("too large") end
    end
    -- Books made before CREngine left its own boxes out of a place name them.
    local settings = book.doc_settings
    local dom = settings and settings:readSetting("cre_dom_version")
    local boxed = dom and dom<doc:getDomVersionWithNormalizedXPointers() and {} or BOXES
    local function part(parent,name,before)
        local step = "/"..name
        local html = doc:getHTMLFromXPointer(parent..step..(before>0 and "["..(before+1).."]" or ""),HTML)
        if not html then return end
        local base = {step=parent,starts=parent=="" and starts or starts[parent],[step]=before}
        walk(html,{base=base},boxed,begins,text,flush,annotated)
        flush()
        return true
    end
    assert(top)
    if top:find("^/body/DocFragment") then
        local n=0
        while part("/body","DocFragment",n) do n=n+1 end
        assert(n>0)
    else
        assert(part("",top:match("^/([^/%[%.]+)"),0))
    end
    if current~=last then unsure[current or 0]=true end
    return offset,unsure
end

local function preparePages(doc,data,offset)
    for number=1,doc:getPageCount() do
        local parts,tokens,boxes,n={},{},{},0
        local x,y,right,bottom=math.huge,math.huge,-math.huge,-math.huge
        local cjk
        for _,line in ipairs(doc:getPageTextBoxes(number) or {}) do
            for _,word in ipairs(line) do
                local text,first,final=word.word,nil,nil
                local j=#tokens
                words(text,function(a,b,key,kind)
                    first=first or a==1 and kind
                    final=b==#text and kind
                    tokens[#tokens+1],tokens[#tokens+2],tokens[#tokens+3]=a,b,key~=text:sub(a,b) and key
                    boxes[#boxes+1]=word
                end,noop)
                -- Each Chinese character comes as a word of its own.
                if n>0 and not (cjk and first==CJK) then parts[#parts+1]=" "; n=n+1 end
                for i=j+1,#tokens,3 do tokens[i],tokens[i+1]=tokens[i]+n,tokens[i+1]+n end
                parts[#parts+1]=text
                n,cjk=n+#text,final==CJK
                x,y=min(x,word.x0),min(y,word.y0)
                right,bottom=max(right,word.x1),max(bottom,word.y1)
            end
        end
        local size=max(right-x,bottom-y,1e-6)/65535
        local small=ffi.new("uint16_t[?]",#boxes*4+1)
        for i,word in ipairs(boxes) do
            for k,at in ipairs{word.x0-x,word.y0-y,word.x1-x,word.y1-y} do
                small[4*i-5+k]=min(65535,math.floor(at/size+0.5))
            end
        end
        offset=put(data,offset,DATA,{page=number,text=table.concat(parts),tokens=tokens,
            box={x,y,size},boxes=ffi.string(small,#boxes*8)})
    end
    return offset,{}
end

if ffi.os=="Linux" then pcall(ffi.cdef,"int prctl(int option, ...);") end
local function isolate(parent)
    if ffi.os~="Linux" then return end
    -- As for the chapter page and the Sleep screen cover: this process comes
    -- last for the processor and is the first to go when memory runs out.
    local score=io.open("/proc/self/oom_score_adj","w")
    if score then
        score:write("1000")
        score:close()
    end
    C.setpriority(C.PRIO_PROCESS,0,19)
    local zero=ffi.cast("unsigned long",0)
    assert(C.prctl(1,ffi.cast("unsigned long",9),zero,zero,zero)==0 and C.getppid()==parent)
    local lfs=require("libs/libkoreader-lfs")
    local files={}
    for name in lfs.dir("/proc/self/fd") do
        local fd=tonumber(name)
        local mode=fd and lfs.attributes("/proc/self/fd/"..name,"mode")
        if mode=="socket" or mode=="named pipe" then
            C.close(fd)
        elseif mode=="file" and fd>2 then
            files[#files+1]=fd
        end
    end
    for _,fd in ipairs(files) do
        local at=C.lseek(fd,0,C.SEEK_CUR)
        local own=C.open("/proc/self/fd/"..fd,bit.bor(C.O_RDONLY,C.O_CLOEXEC))
        assert(at>=0 and own>=0 and C.lseek(own,at,C.SEEK_SET)==at and C.dup2(own,fd)==fd)
        C.close(own)
    end
end

-- Titles by page number are quick. Only on a page where a chapter begins
-- does the place on the page count too.
local function chapters(toc)
    toc:getTocIndexByPage(1) -- fills the list
    local begins,titles,numbers = {},{},{}
    for _,entry in ipairs(toc.toc or {}) do begins[entry.page]=true end
    local function by(name,known)
        return function(number,start)
            if not number or begins[number] or not toc.toc then return toc[name](toc,start) end
            if known[number]==nil then known[number]=toc[name](toc,number) or false end
            return known[number]
        end
    end
    return by("getTocTitleByPage",titles),by("getTocIndexByPage",numbers)
end

local READY, LONG, CAPPED, LARGE = 1,2,3,4
local function child(state,book,data,query,limit,chapter,parent,layout)
    isolate(parent)
    local doc=book.document
    if book.rolling and doc.setCallback then doc:setCallback() end
    local header=ffi.cast("volatile uint32_t*",data)
    if header[0]==0 then
        local ok,offset,unsure
        if book.rolling then ok,offset,unsure=pcall(prepareText,book,doc,data,HEAD)
        else ok,offset,unsure=pcall(preparePages,doc,data,HEAD) end
        if ok then
            header[4]=offset
            ok,offset=pcall(put,data,offset,DATA,unsure)
        end
        if not ok then
            if tostring(offset):find("too large",1,true) then header[2]=LARGE end
            error(offset)
        end
        header[0]=header[4]
    end
    if not query or header[3]~=0 then return end
    local _,unsure=get(data,header[4],DATA)
    local function source(push,finish)
        local offset,block=HEAD
        while offset<header[0] do
            offset,block=get(data,offset,header[0])
            push(block.text,block.page,nil,block)
            if block.page then finish() end
        end
    end
    local title,number=chapters(book.toc)
    local function known(n) return n and not unsure[n] and n or nil end
    local function inside(w)
        if w.block.page then return number(w.block.page,w.block.page)==chapter.index end
        return number(known(page(w)),position(w))==chapter.index
    end
    local hits,capped=S.scan(query,source,limit,noop,chapter and inside)
    if not hits then header[2]=LONG; return end
    local offset=DATA
    for _,hit in ipairs(hits) do
        hit.page=not book.rolling and hit.start or known(hit.page) or doc:getPageFromXPointer(hit.start)
        hit.chapter=title(hit.page,hit.start) or nil
        hit.at=state.layout
        offset=put(data,offset,SIZE,hit)
    end
    if layout then put(data,offset,SIZE,layout.render(hits)) end
    header[1]=offset
    header[2]=capped and CAPPED or READY
end

-- The slot stays occupied until waitpid has collected the child.
local active
local function collect(job)
    if active~=job then return true end
    if not job.util.isSubProcessDone(job.pid) then return false end
    active=nil
    return true
end

-- Killed and collected here, a few milliseconds, so that nothing has to come
-- back for it. If it takes longer, the next search collects it.
local function kill(job)
    job.util.terminateSubProcess(job.pid)
    if collect(job) then return end
    C.kill(job.pid,9) -- process group may not have been created yet
    for _=1,100 do
        if collect(job) then return end
        C.usleep(1000)
    end
end

local function unmap(state)
    if state.data then
        ffi.gc(state.data,nil)
        C.munmap(state.data,SIZE)
        state.data=nil
    end
end

-- A request or a close can take over before the first reading reports back.
local function tooLarge(state)
    if state.data and ffi.cast("volatile uint32_t*",state.data)[2]==LARGE then
        state.large=true
        unmap(state)
    end
    return state.large
end

function S.halt(state)
    if active and active.owner==state then kill(active) end
    tooLarge(state)
end

function S.release(state)
    S.halt(state)
    unmap(state)
end

function S.prepared(state)
    return state.data and ffi.cast("volatile uint32_t*",state.data)[0]~=0
end

-- A nil query only prepares the text. The returned function ends the search.
-- With `keep`, a child still reading the book finishes preparing the text
-- for the next query.
function S.request(state,book,ui,clock,query,limit,chapter,valid,done,layout)
    local util=require("ffi/util")
    local job
    local cancel=S.start(ui,clock,function()
        if valid() then return true end
        S.halt(state)
        return false
    end,function(check)
        while active and not collect(active) do coroutine.yield(0.016) end
        if tooLarge(state) then return nil,"large" end
        -- A rebuilt page may just have collected the original reading.
        if not query and S.prepared(state) then return true end
        if not state.data then
            require("ffi/posix_h")
            local mem=C.mmap(nil,SIZE,bit.bor(C.PROT_READ,C.PROT_WRITE),
                bit.bor(C.MAP_SHARED,C.MAP_ANONYMOUS),-1,0)
            if mem==ffi.cast("void *",-1) then return nil,"fallback" end
            state.data=ffi.gc(ffi.cast("uint8_t*",mem),function(p) C.munmap(p,SIZE) end)
        end
        local data=state.data
        local header=ffi.cast("volatile uint32_t*",data)
        header[1],header[2],header[3]=0,0,0
        coroutine.yield()
        local parent=C.getpid()
        local ok,pid=pcall(util.runInSubProcess,function()
            pcall(child,state,book,data,query,limit,chapter,parent,layout)
        end)
        if not ok or not pid then return nil,"fallback" end
        job={owner=state,pid=pid,util=util,header=header}
        active=job
        repeat coroutine.yield(0.016) until collect(job)
        if header[2]==LONG then return nil,"long" end
        if tooLarge(state) then return nil,"large" end
        if not query then return S.prepared(state) end
        if header[2]==0 then return nil,"fallback" end
        local hits,offset={},DATA
        while offset<header[1] do
            offset,hits[#hits+1]=get(data,offset,header[1],true)
            check()
        end
        if layout then
            local _,info=get(data,offset,SIZE)
            hits.layout=info
            layout:touch(check)
        end
        coroutine.yield()
        return hits,header[2]==CAPPED
    end,done)
    return function(keep)
        cancel()
        if not keep then S.halt(state)
        elseif job and active==job then
            if job.header[0]==0 then job.header[3]=1 else kill(job) end
        end
    end
end

return S
