-- run-host:
-- covers: patches/FernTextPage.lua patches/FernWindow.lua patches/FernNumber.lua patches/KoboUndo.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/KoboPopup.lua
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true }
local widgets = T.use("widgets")
local check, eq = T.check, T.eq
local Theme = T.patch("KoboTheme")
Theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
local Text = T.patch("FernTextPage")
local c = { font_size = 22.5, line_spacing = 103, h_page_margins = {13, 29}, t_page_margin = 15, b_page_margin = 16 }
local options = { prefix = "copt", { options = {} } }
local function option(key, event, default)
    table.insert(options[1].options, { name = key, event = event, default_value = default })
end
option("font_size", "SetFontSize", 22)
option("font_fine_tune", "ChangeSize")
options[1].options[2].more_options_param = { value_step = 0.5 }
option("line_spacing", "SetLineSpace", 100)
option("h_page_margins", "SetPageHorizMargins", {10,10})
option("sync_t_b_page_margins", "SyncPageTopBottomMargins", 0)
option("t_page_margin", "SetPageTopMargin", 15)
option("b_page_margin", "SetPageBottomMargin", 15)
local book = { configurable = c, default_font = "Serif" }
local ui = { document = book, config = { options = options }, font = { font_face = "Serif", face_table = {} } }
local count = 0
function ui:handleEvent(ev)
    if ev.handler == "onConfigChange" then c[ev.args[1]] = ev.args[2]
    else count = count + 1 end
end
local ctx = { ui = ui, kind = "cre", native = function(id) return { id = id } end }
local result
local page = Text.open(ctx, function(reason) result = reason end)
local function tap(id, held)
    check(page:control(id), id)
    page:activate(id, held)
end
tap("font_size.plus")
eq(c.font_size, 23.5)
eq(count, 1)
tap("line_spacing.minus")
eq(c.line_spacing, 98)
tap("h_page_margins.plus")
eq(c.h_page_margins[1], 15)
eq(c.h_page_margins[2], 31)
eq(c.t_page_margin, 15)
eq(c.b_page_margin, 16)
local function top() return k.ui.windows()[#k.ui.windows()] end
tap("font_size.value")
local pad = top()
eq(pad.spec.title,"Size")
pad:activate("2")
pad:activate("7")
pad:onBack()
eq(c.font_size,23.5)
c.font_size = 22
page:refresh()
tap("font_size.value")
pad = top()
for _, key in ipairs{"2", "3", ".", "5", "primary"} do
    check(pad:control(key), "fine adjustment from a whole size")
    pad:activate(key)
end
eq(c.font_size, 23.5)
do
    c.font_size = 24
    local bookSettings = Text.rows(ctx)[6].sub_item_table_func()
    local size
    for _, row in ipairs(bookSettings) do
        if row.menu_item_id == "text:font_size" then size = row; break end
    end
    assert(size, "This book’s settings includes Size")
    size.callback()
    pad = top()
    check(pad:control("."), "This book’s settings offers a decimal key at a whole size")
    for _, key in ipairs{"2", "4", ".", "5", "primary"} do pad:activate(key) end
    eq(c.font_size, 24.5)
    size.kobo_stepper.step("+")
    eq(c.font_size, 25.5)
    size.kobo_stepper.step("-")
    eq(c.font_size, 24.5)
    c.font_size = 23.5
    page:refresh()
end
tap("line_spacing.value")
pad = top()
pad:activate("9")
pad:activate("7")
pad:activate("primary")
eq(c.line_spacing,97)
tap("h_page_margins.value")
pad = top()
pad:activate("plus2")
pad:onBack()
eq(c.h_page_margins[2],31)
tap("h_page_margins.value")
pad = top()
pad:activate("plus2")
pad:activate("primary")
eq(c.h_page_margins[1],15)
eq(c.h_page_margins[2],32)
c.h_page_margins = {12,139}
page:refresh()
tap("h_page_margins.plus")
eq(c.h_page_margins[1],13)
eq(c.h_page_margins[2],140)
tap("h_page_margins.plus")
eq(c.h_page_margins[1],13)
tap("scope")
top():onBack()
eq(G_reader_settings:readSetting("copt_line_spacing"),nil)
tap("scope")
local question = top()
question:activate("all")
question:activate("primary")
check(not question.closed)
question:activate("font_size")
question:activate("primary")
eq(G_reader_settings:readSetting("copt_font_size"),23.5)
eq(G_reader_settings:readSetting("copt_line_spacing"),nil)
tap("scope")
question = top()
c.line_spacing=114
question:activate("primary")
eq(G_reader_settings:readSetting("copt_line_spacing"),nil)
question:close()
c.font_size,c.line_spacing=12,200
page:refresh()
local old=count
tap("font_size.minus")
tap("line_spacing.plus")
eq(count,old)
tap("font_size.plus",true)
eq(c.font_size,12,"A hold never changes a number")
c.font_size=255
page:refresh()
tap("font_size.plus")
eq(c.font_size,255)
tap("font_size.value")
pad=top()
pad:activate("1")
pad:activate("2")
ui.document={}
pad:activate("primary")
eq(c.font_size,255)
pad:close()
ui.document=book
for i=1,12 do
    ui.font.face_table[i]={radio=true,menu_item_id="Face "..i,callback=function() ui.font.font_face="Face "..i end}
end
ui.font.font_face="Face 11"
local faceDraws=0
ui.font.face_table[11].font_func=function(size)
    faceDraws=faceDraws+1
    return require("ui/font"):getFace("cfont",size)
end
G_reader_settings:saveSetting("cre_font","Face 1")
page:refresh()
eq(faceDraws,1,"Font name uses the active font")
tap("font")
check(page:control("default"))
local tint
for _,draw in ipairs(page.items) do
    if draw.color and draw.h==110 and draw.w>540 then tint=true end
end
check(tint,"The selected font has its own fill")
G_reader_settings:delSetting("cre_font")
check(page:control("face.11"))
tap("prev")
tap("face.1",true)
eq(ui.font.font_face,"Face 11")
tap("face.1")
eq(ui.font.font_face,"Face 1")
check(page:control("face.1"))
page:onBack()
check(page:control("font"))
page:onBack()
eq(result,"back")
tap("close")
eq(result,"close")
local groups=Text.rows(ctx)
eq(#groups,6)
for _,item in ipairs(groups) do check(item.text~="Text button after a pinch") end
local ids={}
for i=1,5 do
    for _,row in ipairs(groups[i].sub_item_table_func()) do
        if row.id then check(not ids[row.id]); ids[row.id]=true end
    end
end
check(ids.word_expansion and ids.word_spacing and ids.style_tweaks)
check(ids.sync_t_b_page_margins, "Page keeps the switch for linked margins")
c.sync_t_b_page_margins = 1
local strip = Text.scopeRow({ui=ui, kind="cre", page="sync_t_b_page_margins"}, 1100)
strip:activate("scope")
local choices = top()
check(choices:control("sync_t_b_page_margins"), "New books too… offers the link")
choices:activate("all")
choices:activate("sync_t_b_page_margins")
choices:activate("primary")
eq(G_reader_settings:readSetting("copt_sync_t_b_page_margins"), 1)
G_reader_settings:delSetting("copt_sync_t_b_page_margins")
c.sync_t_b_page_margins = nil
strip:free()
check(not ids.speed_reading_module_perception_expander and not ids.h_page_margins and not ids.font_size)
local panel = {configChanged=function() end}
groups[2].sub_item_table_func()[1].callback(panel)
top():activate("plus")
top():activate("primary")
eq(c.t_page_margin,16)
eq(c.b_page_margin,16)
eq(c.h_page_margins[1],13)
local own = groups[6].sub_item_table_func()
own[#own].callback(panel)
top():onBack()
eq(c.line_spacing,200)
own[#own].callback(panel)
top():activate("primary")
eq(c.line_spacing,100)
eq(c.h_page_margins[1],10)
eq(c.t_page_margin,15)
eq(c.b_page_margin,15)
eq(c.font_size,255)
eq(ui.font.font_face,"Face 1")
local hyph = false
ctx.native=function(id)
    if id == "typography" then
        return {sub_item_table={{sub_item_table={
            {text="Enable hyphenation",checked_func=function() return hyph end,
             callback=function() hyph=not hyph end},
            {text="Limits"},
        }}}}
    end
    return {id=id}
end
local language=groups[5].sub_item_table_func()
eq(#language,1)
language[1].callback()
eq(#language.refresh_func(),2)
local actions=Text.editor({old_hyph_lowercase="har-bor",buttons={{
    {id="close"},{text="Remove"},{text="Save"}}}},
    {checkHyphenation=function(_,value,word) return value=="har-bor" and word=="harbor" end},"harbor")
eq(actions.buttons[1].text,"Remove")
eq(actions.validate("ha--rbor"),"Invalid hyphenation!")
eq(actions.validate("har bor"),nil)
local calls=0
local style=Text.editor({title="Edit book-specific style tweak",buttons={
    {{id="css_suggestions_button_id"},{id="save",callback=function() calls=calls+1 end},{id="close"}},
    {{text="Find"},{id="bottom"}}}})
eq(style.buttons[1].text,"Suggestions")
eq(style.buttons[2].text,"Find")
eq(style.buttons[3].text,"Apply")
style.buttons[3].callback()
eq(calls,1)
eq(style.more[1].id,"bottom")
eq(Text.editor({_fern_style=true, buttons={{{id="save",text="Save"}, {id="close"},
    {id="css_suggestions_button_id"}, {text="Find"}}}}).buttons[3].text,"Save")
check(not Text.editor({buttons={}}))
local spin={title_text="Set footnote popup font size",value=-2,value_min=-10,value_max=5,
    extra_text="Set an absolute font size instead",extra_callback=function() calls=calls+1 end,
    callback=function() calls=calls+1 end}
local function live() return ui.document==book end
local f=Text.footnote(spin,live)
f:activate("plus")
G_reader_settings:saveSetting("footnote_popup_absolute_font_size",32)
f:activate("primary")
eq(calls,1,"A changed footnote mode invalidates the draft")
f:close()
G_reader_settings:delSetting("footnote_popup_absolute_font_size")
f=Text.footnote(spin,live)
f:activate("plus")
f:onBack()
eq(spin.value,-2)
f=Text.footnote(spin,live)
f:activate("minus")
f:activate("primary")
eq(spin.value,-3)
eq(calls,2)
f=Text.footnote(spin,live)
f:activate("switch")
eq(calls,3)
f=Text.footnote(spin,live)
ui.document=nil
f:activate("primary")
eq(calls,3)
f:close()
ui.document=book
page:free()
-- The real reader font handlers send UpdatePos without a seek or a reload.
T.module("apps/filemanager/filemanagerutil", {})
T.module("ui/widget/notification", {notify=function() end})
T.module("fontlist", {})
T.module("ui/data/optionsutil", {})
local ReaderFont=require("apps/reader/modules/readerfont")
local receiver={ui=ui,configurable=c}
local events, before = {}, ui.handleEvent
local scaled, spacing
book.setFontSize=function(_,n) scaled=n end
book.setInterlineSpacePercent=function(_,n) spacing=n end
function ui:handleEvent(event)
    events[#events+1]=event.handler
    if event.handler=="onConfigChange" then return before(self,event) end
    if ReaderFont[event.handler] then return ReaderFont[event.handler](receiver,unpack(event.args)) end
end
local host={ui=ui,show_parent={},widgets={},top=117,item_table_stack={},item_table={kobo_key="text"},
    dimen=require("ui/geometry"):new{x=0,y=117,w=1264,h=872},ges_events={Swipe={{}},Pan={{}}}}
function host:switchMenuTab(i) self.tab=i end
function host:onMenuSelect(row) self.selected=row end
function host:closeMenu() self.closed=true end
check(Text.mount(host,ctx.native,"cre"))
page=host.parts.text
eq(host.dimen.h,552)
eq(page.dimen.y,117)
tap("font_size.minus")
eq(scaled,require("device").screen:scaleBySize(254))
tap("line_spacing.plus")
eq(spacing,105)
eq(table.concat(events,","),"onConfigChange,onSetFontSize,onUpdatePos,onConfigChange,onSetLineSpace,onUpdatePos")
tap("font")
eq(host.dimen.h,758)
page:onBack()
eq(host.dimen.h,552)
tap("more")
eq(host.selected.text,"More text options")
page:onBack()
eq(host.tab,1)
page:onNext()
eq(page.focus,"back")
tap("close")
check(host.closed)
page:free()
ui.handleEvent=before
-- Use the pinned position, font and margin handlers. The document doubles
-- expose a different page number after each change. ReaderRolling must
-- resolve the original DOM position again, including on the next open.
do
    local function noop() end
    local ffi=require("ffi")
    local memory=ffi.new("uint32_t[3]")
    -- Only the unrelated background rendering process uses this mapping.
    T.module("ffi",setmetatable({C={PROT_READ=1,PROT_WRITE=2,MAP_SHARED=1,MAP_ANONYMOUS=2,
        mmap=function() return memory end,getpid=function() return 1 end}},{__index=ffi}))
    local Rolling=require("apps/reader/modules/readerrolling")
    T.module("ffi",ffi)
    local Typeset=require("apps/reader/modules/readertypeset")
    local anchor="/body/section[2]/p[3]/text().17"
    local saved={last_xpointer=anchor,cre_dom_version=1}
    local settings={
        isTrue=function(_,key) return saved[key]==true end,
        has=function(_,key) return saved[key]~=nil end,hasNot=function(_,key) return saved[key]==nil end,
        readSetting=function(_,key) return saved[key] end,
        saveSetting=function(_,key,v) saved[key]=v end,delSetting=function(_,key) saved[key]=nil end}
    local generation=1
    local pageNo,landed
    local function changed() generation=generation+1 end
    local function openBook()
        local doc={configurable=c,default_font="Serif",getCurrentPos=noop,isBuiltDomStale=noop,getHeaderHeight=function() return 0 end,
            requestDomVersion=noop,setVisiblePageCount=noop,setHideNonlinearFlows=noop,setCallback=noop,
            getDocumentRenderingHash=function() return generation end,isRerenderingDelayed=function() return false end,
            resetCallCache=noop,_readMetadata=noop,getVisiblePageCount=function() return 1 end,
            getPageFromXPointer=function(_,xp) eq(xp,anchor); return generation*3 end,
            gotoPage=function(_,p) pageNo=p end,getCurrentPage=function() return pageNo end,
            gotoXPointer=function(_,xp) landed=xp end,setPageMargins=changed,setFontSize=changed,
            setInterlineSpacePercent=changed}
        local reader={document=doc,font={font_face="Serif",face_table={}},config={options=options},doc_settings=settings}
        local view={dialog=reader,view_mode="page",footer={reclaim_height=true,percent_finished=0.34}}
        local rolling=setmetatable({ui=reader,view=view,configurable=c,batched_update_count=0},{__index=Rolling})
        local typeset=setmetatable({ui=reader,view=view,configurable=c,unscaled_margins={10,15,10,15}},{__index=Typeset})
        local font=setmetatable({ui=reader,configurable=c},{__index=ReaderFont})
        function reader:handleEvent(ev)
            local h=ev.handler
            if h=="onConfigChange" then c[ev.args[1]]=ev.args[2]
            elseif h=="onUpdatePos" then rolling:onUpdatePos()
            elseif h=="onSetPageHorizMargins" or h=="onSetPageMargins" then typeset[h](typeset,unpack(ev.args))
            elseif h=="onSetFontSize" or h=="onSetLineSpace" then font[h](font,unpack(ev.args)) end
        end
        rolling:onReadSettings(settings)
        rolling.setupXpointer()
        return reader,rolling
    end
    T.module("document/credocument",{engineInit=function() return {getDomVersionWithNormalizedXPointers=function() return 1 end} end})
    k.device.input.inhibitInput=noop
    k.device.input.inhibitInputUntil=noop
    k.device.setIgnoreInput=noop
    local reader,rolling=openBook()
    page=Text.open({ui=reader,kind="cre"},noop)
    for i,key in ipairs({"font_size.minus","line_spacing.plus","h_page_margins.plus"}) do
        tap(key)
        eq(pageNo,(i+1)*3)
        eq(rolling.xpointer,anchor)
    end
    page:free()
    rolling:onSaveSettings()
    eq(saved.last_xpointer,anchor)
    pageNo,landed=nil,nil
    reader,rolling=openBook()
    eq(landed,anchor)
    eq(pageNo,12)
end
local Undo=T.patch("KoboUndo")
local function hasText(w,text)
    for _,item in ipairs(w.items) do
        if item.widget and item.widget.text == text then return true end
    end
end
local function ownRows()
    local rows=Text.rows(ctx)
    return rows[#rows].sub_item_table_func()
end
local function reset()
    local rows=ownRows()
    eq(rows[#rows].text,"Reset the rest…")
    rows[#rows].callback(panel)
    top():activate("primary")
end
local function add(key,default,event)
    option(key,event,default)
    local opt=options[1].options[#options[1].options]
    opt.name_text=key
    c[key]=default
    return opt
end
function ui:registerModule(name,module) self[name]=module end
c.h_page_margins={10,10}
c.font_size,c.line_spacing,ui.font.font_face=22,100,"Serif"
G_reader_settings:delSetting("copt_font_size")
add("block_rendering_mode",2,"SetBlockRenderingMode")
c.block_rendering_mode=3
page=Text.open(ctx,function() end)
check(not page:control("scope"),"Web is the new-book mode")
eq(ownRows()[1].text,"This book has no settings of its own.")
G_reader_settings:saveSetting("copt_block_rendering_mode",2)
page:refresh()
check(page:control("scope"))
G_reader_settings:delSetting("copt_block_rendering_mode")
page:refresh()
local originalFaces=ui.font.face_table
local settingsPage
ui.font.face_table={{sub_item_table={{text="Show font names"},{text="Recently selected"},{text="Fallbacks"}}},
    {text="Families"},originalFaces[1]}
ctx.push=function(item) settingsPage=item.sub_item_table_func() end
tap("font")
tap("more")
eq(settingsPage[1].mandatory_func(),"All books")
eq(settingsPage[3].text,"Families")
ui.font.face_table=originalFaces
page:onBack()
local probe={document={getNearestWordAndBoxFromPosition=function() return {sbox={y=655,h=40}} end}}
eq(Text.cutLine(probe,669,1264),26)
eq(Text.cutLine(probe,695,1264),0)
probe.document.getNearestWordAndBoxFromPosition=function() return {sbox={y=610,h=650}} end
eq(Text.cutLine(probe,669,1264),0)
-- The cut under one column must not reach the next line of its neighbor.
do
    local fills={}
    local function paint(x,w,h) fills[#fills+1]=table.concat({x,w,h},":") end
    probe.document.getVisiblePageCount=function() return 2 end
    probe.document.getNearestWordAndBoxFromPosition=function(_,pos)
        return {sbox={y=pos.x<632 and 657 or 632,h=40}}
    end
    eq(Text.cutLine(probe,669,1264,paint),28)
    eq(table.concat(fills,","),"0:632:28,632:632:3","mask each column only to its own line end")
    fills={}
    book.getVisiblePageCount=probe.document.getVisiblePageCount
    book.getNearestWordAndBoxFromPosition=probe.document.getNearestWordAndBoxFromPosition
    page:refresh()
    for _,item in ipairs(page.items) do
        if item.y==552 and item.w then paint(item.x,item.w,item.h) end
    end
    eq(table.concat(fills,","),"0:632:28,632:632:3","grid paints both columns separately")
    book.getVisiblePageCount,book.getNearestWordAndBoxFromPosition=nil,nil
    fills={}
    probe.document.getNearestWordAndBoxFromPosition=function(_,pos)
        return {sbox={y=pos.x<632 and 670 or 650,h=40}}
    end
    eq(Text.cutLine(probe,669,1264,paint),21)
    eq(table.concat(fills,","),"632:632:21","leave a whole left line untouched")
end
local function boxes() return {{{x0=4,x1=12,y0=650,y1=710}}} end
probe={paging=true,view={screenToPageTransform=function() return {page=2,y=669} end,
    pageToScreenTransform=function(_,_,box) return box end},document={configurable={text_wrap=0},
        getPageTextBoxes=boxes,koptinterface={getReflowedTextBoxes=boxes}}}
eq(Text.cutLine(probe,669,1264),41)
probe.document.configurable.text_wrap=1
eq(Text.cutLine(probe,669,1264),41)
add("embedded_css",0,"ToggleEmbeddedStyleSheet")
add("embedded_fonts",0,"ToggleEmbeddedFonts").enabled_func=function() return c.embedded_css==1 end
c.embedded_css,c.embedded_fonts=1,1
reset()
eq(c.embedded_css,0)
eq(c.embedded_fonts,0,"Reset both even after the first disables the second")
check(Undo.current())
Undo.current():runUndo()
eq(c.embedded_css,1)
eq(c.embedded_fonts,1)
c.embedded_css,c.embedded_fonts=0,0
c.t_page_margin,c.b_page_margin=12,17
local vertical=Text.rows(ctx)[2].sub_item_table_func()[1]
eq(Text.rows(ctx)[2].mandatory_func(),"1 change")
eq(#ownRows(),2)
ownRows()[1].kobo_stepper.step("+")
eq(c.t_page_margin,15)
eq(c.b_page_margin,20)
c.t_page_margin,c.b_page_margin=12,17
vertical.kobo_stepper.step("+")
eq(c.t_page_margin,15)
eq(c.b_page_margin,20)
c.t_page_margin,c.b_page_margin=15,15
ui.typography={text_lang_tag="es",book_lang_tag="en",hyphenation=false}
ui.font.font_family_fonts={serif="Other"}
book.default_css="auto"
ui.typeset={css="book.css",setStyleSheet=function(self,v) self.css=v end}
ui.styletweak={enabled=true,doc_tweaks={indent=false},global_tweaks={indent=true},updateCssText=function() end}
ui.typography.onSetTypographyLanguage=function(self,v) self.text_lang_tag=v end
book.setTextHyphenation=function() end
ui.font.updateFontFamilyFonts=function() end
page:free()
page=Text.open(ctx,function() end)
check(page:control("scope"))
eq(#ownRows(),6)
eq(Text.rows(ctx)[5].mandatory_func(),"2 changes")
eq(Text.rows(ctx)[3].mandatory_func(),"2 changes")
tap("scope")
question=top()
check(hasText(question,"5 of 5 checked"))
question:activate("primary")
eq(G_reader_settings:readSetting("text_lang_default"),"es")
eq(G_reader_settings:readSetting("hyphenation"),false)
eq(G_reader_settings:readSetting("cre_font_family_fonts").serif,"Other")
eq(G_reader_settings:readSetting("copt_css"),"book.css")
eq(ui.styletweak.global_tweaks.indent,nil)
check(not page:control("scope"))
Undo.current():runUndo()
eq(G_reader_settings:readSetting("hyphenation"),nil)
eq(G_reader_settings:readSetting("cre_font_family_fonts"),nil)
eq(ui.styletweak.global_tweaks.indent,true)
reset()
eq(ui.typography.hyphenation,true)
eq(ui.typography.text_lang_tag,"en")
eq(ui.typeset.css,"auto")
eq(ui.font.font_family_fonts.serif,nil)
eq(ui.styletweak.doc_tweaks.indent,nil)
Undo.current():runUndo()
eq(ui.font.font_family_fonts.serif,"Other")
eq(ui.styletweak.doc_tweaks.indent,false)
eq(ui.typography.hyphenation,false)
c.font_size=26
local inner=Text.scopeRow({ui=ui,kind="cre",page="language"},1100)
inner:activate("scope")
question=top()
eq(question.controls[2].id,"text_lang")
question:onBack()
inner:free()
page:refresh()
tap("scope")
top():activate("primary")
eq(Undo.current().timeout,7)
k.ui.advance(7.1)
check(not Undo.current())
c.line_spacing=109
page:refresh()
tap("scope")
top():activate("primary")
local bar=Undo.current()
bar:handleEvent(require("ui/event"):new("Gesture",{ges="tap",pos={x=0,y=0}}))
check(not Undo.current())
eq(G_reader_settings:readSetting("copt_line_spacing"),109)
c.line_spacing=110
page:refresh()
tap("scope")
top():activate("primary")
ui.fern_text_undo:onCloseDocument()
check(not Undo.current())
page:free()
ui.typography,ui.typeset,ui.styletweak=nil,nil,nil
-- Undo is conditional per changed value, even if the settings table itself
-- is still the one the action wrote.
do
    c.line_spacing,c.h_page_margins=117,{14,23}
    reset()
    eq(c.line_spacing,110)
    c.line_spacing=126
    c.h_page_margins[2]=38
    Undo.current():runUndo()
    eq(c.line_spacing,126,"keep a later Line spacing")
    eq(c.h_page_margins[1],14,"undo the other setting")
    eq(c.h_page_margins[2],38,"keep a later edit to one side")
    c.line_spacing,c.h_page_margins=110,{10,10}

    T.module("dispatcher",{})
    local Style=require("apps/reader/modules/readerstyletweak")
    local tweaks={}
    local function collect(group)
        for _,item in ipairs(group) do
            if item.id then tweaks[item.id]=item else collect(item) end
        end
    end
    collect(require("ui/data/css_tweaks"))
    local first,second="text_align_all_left","text_align_all_justify"
    check(tweaks[first] and tweaks[second])
    local st=setmetatable({enabled=true,global_tweaks={[first]=true},doc_tweaks={[first]=false,[second]=true},
        tweaks_by_id=tweaks,updateCssText=function() end},{__index=Style})
    ui.styletweak=st
    G_reader_settings:saveSetting("style_tweaks",st.global_tweaks)
    G_reader_settings:saveSetting("cre_font_family_fonts",{serif="One",emoji="Symbols"})
    ui.font.font_family_fonts={serif="Two",monospace="Mono"}
    page=Text.open(ctx,function() end)
    tap("scope")
    question=top()
    -- Promote only the new alignment. Stock must evict its global conflict
    -- even though the reader left the old alignment unchecked.
    question:activate("tweak."..first)
    question:activate("primary")
    eq(st.global_tweaks[first],nil,"stock alignment conflict")
    eq(st.global_tweaks[second],true)
    eq(st.doc_tweaks[first],false,"preserve explicit book overrides")
    local families=G_reader_settings:readSetting("cre_font_family_fonts")
    eq(families.serif,"Two")
    families.serif,families.emoji="Three","New symbols"
    st.global_tweaks.later=true
    Undo.current():runUndo()
    families=G_reader_settings:readSetting("cre_font_family_fonts")
    eq(families.serif,"Three","later edit to a selected family survives")
    eq(families.emoji,"New symbols","unselected family survives")
    eq(families.monospace,nil,"undo an unchanged family")
    eq(st.global_tweaks.later,true,"later tweak survives")
    eq(st.global_tweaks[first],true)
    eq(st.global_tweaks[second],nil)
    eq(G_reader_settings:readSetting("style_tweaks"),st.global_tweaks)
    page:refresh()
    tap("scope")
    top():activate("primary")
    st.global_tweaks[second]=nil
    st.global_tweaks.text_align_most_left=true
    G_reader_settings:saveSetting("cre_font_family_fonts",{serif="Four",monospace="Mono"})
    Undo.current():runUndo()
    eq(st.global_tweaks.text_align_most_left,true,"preserve a later alignment")
    eq(st.global_tweaks[first],nil,"Undo cannot reintroduce a conflict")
    eq(G_reader_settings:readSetting("cre_font_family_fonts").serif,"Four")
    eq(G_reader_settings:readSetting("cre_font_family_fonts").monospace,nil)
    page:free()
    ui.styletweak=nil
end
local pdf = {prefix="kopt",{options={}}}
options=pdf
for key,value in pairs({zoom_mode_type=1,zoom_mode_genus=4,zoom_range_number=2,trim_page=1,
        rotation_mode=0,contrast=1,text_wrap=0,line_spacing=1.2,font_size=1,max_columns=2}) do
    c[key]=value
    option(key,key=="text_wrap" and "ReflowUpdated" or "DefineZoom",value)
end
ui.config.options=pdf
ctx.kind="kopt"
page=Text.open(ctx,function() end)
check(not page:control("font") and not page:control("font_size.plus"))
check(page:control("zoom_mode_type") and page:control("zoom_range_number"))
tap("text_wrap")
check(page:control("line_spacing") and page:control("max_columns"))
check(not page:control("zoom_mode_type"))
tap("font_size.plus")
eq(c.font_size,1.05)
tap("text_wrap")
check(not page:control("font_size.plus"))
local pushed
ctx.push=function(item) pushed=item end
add("zoom_direction",7,"DefineZoom").enabled_func=function() return c.zoom_mode_genus<3 end
add("writing_direction",0).enabled_func=function() return c.text_wrap==1 end
c.zoom_mode_genus,c.zoom_direction=2,0
page:free()
page=Text.open(ctx,function() end)
page:refresh()
tap("zoom_mode_type")
local zoom=pushed.sub_item_table_func()
eq(#zoom,3)
eq(zoom[1].text,"Fit the width")
eq(zoom[2].text,"Fit the height")
eq(zoom[3].text,"By hand")
zoom[2].callback()
eq(c.zoom_mode_genus,1)
eq(c.zoom_range_number,2)
zoom[1].callback()
eq(c.zoom_mode_genus,2)
reset()
eq(c.zoom_mode_genus,4)
eq(c.zoom_direction,7)
eq(pushed.sub_item_table_func()[3].text,"Whole page")
Undo.current():runUndo()
eq(c.zoom_mode_genus,2)
eq(c.zoom_direction,0)
c.zoom_mode_genus,c.rotation_mode=1,1
page:refresh()
check(hasText(page,"Rows"))
check(hasText(page,"Turned right"))
c.rotation_mode=3
tap("text_wrap")
check(hasText(page,"Turned left"))
local lang=Text.rows(ctx)[3].sub_item_table_func()
for _,item in ipairs(lang) do
    if item.menu_item_id=="text:writing_direction" then pushed=item end
end
eq(pushed.sub_item_table_func()[3].text,"Top to bottom, right to left")
page:free()
-- A split mode stores type 2 even though Fit is hidden. Reproduce with
-- the real ReaderZooming events, including its normalization on SetZoomMode.
do
    T.module("document/doccache",{})
    local Zoom=require("apps/reader/modules/readerzooming")
    local values={zoom_mode_genus=2,zoom_mode_type=2,zoom_range_number=2,zoom_direction=0,
        zoom_overlap_h=36,zoom_overlap_v=36,trim_page=3,rotation_mode=0,contrast=1,
        text_wrap=0,line_spacing=1.2,font_size=1,max_columns=2,page_margin=8,zoom_factor=1.5}
    local opts={prefix="kopt",{options={}}}
    local defaults={zoom_mode_genus=4,zoom_mode_type=1,zoom_direction=7}
    for _,name in ipairs({"page_margin","zoom_mode_type","zoom_mode_genus","zoom_range_number","zoom_direction",
            "trim_page","rotation_mode","contrast","text_wrap","line_spacing","font_size","max_columns"}) do
        local o={name=name,name_text=name,default_value=defaults[name] or values[name],
            event=name:match("^zoom_") and "DefineZoom" or nil}
        if name=="zoom_mode_type" then o.show_func=function(v) return v.zoom_mode_genus>2 end end
        if name=="zoom_direction" then o.enabled_func=function(v) return v.zoom_mode_genus<3 end end
        table.insert(opts[1].options,o)
    end
    local doc={configurable=values,getNativePageDimensions=function() return {w=600,h=800} end}
    local view={onBBoxUpdate=function() end}
    local settings={}
    local reader={document=doc,view=view,config={options=opts},dimen={w=1264,h=1680},
        doc_settings={saveSetting=function(_,key,v) settings[key]=v end,readSetting=function(_,key) return settings[key] end}}
    local zooming=setmetatable({ui=reader,view=view,document=doc,zoom_mode="columns",dimen=reader.dimen},{__index=Zoom})
    function reader:handleEvent(ev)
        if ev.handler=="onConfigChange" then values[ev.args[1]]=ev.args[2]
        elseif ev.handler=="onDefineZoom" or ev.handler=="onSetZoomMode" or ev.handler=="onSetZoomPan" then
            Zoom[ev.handler](zooming,unpack(ev.args))
        end
    end
    ctx.ui=reader
    values.page_margin=12
    page=Text.open(ctx,function() end)
    tap("scope")
    eq(top().controls[2].id,"zoom_mode_genus","Zoom mode precedes the margin on the PDF grid")
    top():onBack()
    reset()
    eq(zooming.zoom_mode,"pagewidth","reset restores the hidden Fit default")
    eq(values.zoom_mode_type,1)
    eq(values.zoom_direction,7)
    eq(values.page_margin,8)
    eq(ownRows()[1].text,"This book has no settings of its own.")
    Undo.current():runUndo()
    eq(zooming.zoom_mode,"columns")
    eq(values.zoom_mode_type,2)
    eq(values.zoom_direction,0)
    eq(values.page_margin,12)
    reset()
    zooming:onSetZoomMode("pageheight")
    Undo.current():runUndo()
    eq(zooming.zoom_mode,"pageheight","Undo keeps a later Fit change")
    eq(values.page_margin,12)
    page:free()
    ctx.ui=ui
end
eq(#k.ui.windows(),0)
T.finish()
