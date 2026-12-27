-- KOBO_RENDER_SCRIPT=phase9/t.lua. Layout over sample text with the reader status bar.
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
local Text = dofile("/patches/FernTextPage.lua")
local StatusBar = dofile("/patches/kobo-status-bar.lua")
local Font = require("ui/font")
local Box = require("ui/widget/textboxwidget")
local shown
UIManager.show = function(_, w) shown = w end
UIManager.setDirty = function() end
local function noop() end
local function paintBook(size,columns)
    screen.bb:fill(BB.COLOR_WHITE)
    local starts,lineHeight={},nil
    for i=1,columns do
        local body = Box:new{ width=W/columns-180/columns, height=H-160, face=Font:getFace("NotoSerif-Regular.ttf",size),
            text=string.rep("The tide had turned. Along the harbor wall the little boats were moving, each with its own small shadow on the water. ",12) }
        lineHeight=body:getLineHeight()
        starts[i]=144
        if columns==2 then
            -- The two lines end at different depths below the grid.
            starts[i]=669+math.floor(lineHeight*(i==1 and 0.85 or 0.15))-math.ceil((669-144)/lineHeight)*lineHeight
        end
        body:paintTo(screen.bb,(i-1)*W/columns+90/columns,starts[i])
        body:free()
    end
    local host = { handleEvent=noop }
    local bar = StatusBar:new{ width=W,host=host,show_parent=host,reader=true,back=noop,search=noop,
        popups={status=function() return {wifi="connected",bluetooth="ready"} end,open=noop} }
    bar:paintTo(screen.bb,0,0)
    bar:free()
    return lineHeight,starts
end
local function render(prefix,state)
    local pdf = state == "pdf" or state=="pdf-scope" or state == "reflow" or state=="rows" or state=="zoom"
    local opts = require(pdf and "ui/data/koptoptions" or "ui/data/creoptions")
    local c = {}
    for _, tab in ipairs(opts) do
        for _, o in ipairs(tab.options) do c[o.name] = o.default_value end
    end
    local font = { font_face="Noto Serif",face_table={} }
    local long = "Una familia tipográfica con un nombre especialmente largo"
    for _, name in ipairs({"Alegreya","Bitter","Charis SIL","Crimson","FreeSerif","Gentium",
            "Lora","Merriweather","Noto Sans","Noto Serif",long,"Source Serif"}) do
        table.insert(font.face_table,{radio=true,menu_item_id=name,callback=noop,
            font_func=function(size)
                if name=="Noto Serif" then return Font:getFace("NotoSerif-Regular.ttf",size) end
            end})
    end
    local ui = {font=font,config={options=opts},document={configurable=c,default_font="Noto Serif",is_pdf=pdf,getEmbeddedFontList=function() return {} end}}
    if pdf then
        c.text_wrap = state == "reflow" and 1 or 0
        if state=="pdf-scope" then
            c.zoom_mode_genus,c.zoom_mode_type,c.zoom_range_number=2,2,2
            c.page_margin=c.page_margin+0.1
        end
        if state=="zoom" then c.zoom_mode_genus,c.zoom_range_number=2,2 end
        if state=="rows" then c.zoom_mode_genus,c.zoom_range_number=1,3 end
    else
        c.block_rendering_mode=3
        if state=="fonts" then font.font_face="Bitter" end
        c.font_size,c.line_spacing,c.h_page_margins = 22,100,{10,10}
        G_reader_settings:saveSetting("copt_font_size",22)
        G_reader_settings:saveSetting("copt_line_spacing",100)
        G_reader_settings:saveSetting("copt_h_page_margins",{10,10})
        if state == "minimum" then c.font_size=12 end
        if state == "long" then font.font_face=long end
        if state == "margins" or state == "pair" then c.h_page_margins={12,140} end
        if state == "own" or state == "scope" then c.font_size,font.font_face=26,"FreeSerif" end
    end
    if state=="settings" or state=="more" then
        c.t_page_margin,c.b_page_margin,c.font_size,c.line_spacing=10,20,24,105
    end
    local columns=state=="columns" and 2 or 1
    local lineHeight,starts=paintBook(pdf and 22 or c.font_size,columns)
    function ui.document:getVisiblePageCount() return columns end
    -- The fixture under the widget is a TextBox, so supply the bounds
    -- of its actual line in place of the reader's word query.
    function ui.document:getNearestWordAndBoxFromPosition(pos)
        local start=starts[1+math.floor(pos.x*columns/W)]
        local y=start+math.floor((pos.y-start)/lineHeight)*lineHeight
        return {sbox={y=y,h=lineHeight}}
    end
    shown=nil
    local pushed
    local ctx={ui=ui,kind=pdf and "kopt" or "cre",push=function(item) pushed=item end}
    local page = assert(Text.open(ctx,noop))
    if state == "fonts" then page:activate("font") end
    if state == "scope" or state=="pdf-scope" then page:activate("scope") end
    if state == "undo" then
        local undo=dofile("/patches/KoboUndo.lua")
        undo.show{text="Settings saved for new books",undo=noop}
    end
    if state == "number" then page:activate("font_size.value") end
    if state == "pair" then page:activate("h_page_margins.value") end
    if state == "footnote" then
        Text.footnote({title_text="Set footnote popup font size", value=-2, value_min=-10, value_max=5,
            callback=noop, extra_text="Set an absolute font size instead", extra_callback=noop},function() return true end)
    end
    if state=="more" or state=="settings" or state=="empty" or state=="zoom" then
        local Kobo=dofile("/patches/KoboMenuPanel.lua")
        local tabs={}
        for i,tab in ipairs({{"Book","book"},{"Text","type"},{"Audio","headphones"},{"Settings","gear"},{"More","ellipsis"}}) do
            tabs[i]=Kobo.tab(tab[1]:lower(),tab[1],tab[2],tab[1],{})
        end
        local panel=Kobo.Panel:new{host="reader",ui=ui,top=117,tab_item_table=tabs,exit_item={},last_index=2,not_shown=true}
        ctx.panel=panel
        ctx.native=function(key,name) return Kobo.optionItem(function() return panel end,ui,key,name) end
        page:activate(state=="zoom" and "zoom_mode_type" or "more")
        if state=="settings" or state=="empty" then pushed=pushed.sub_item_table_func()[6] end
        panel.item_table_stack={tabs[2]}
        panel.item_table=pushed.sub_item_table_func()
        panel.not_shown=nil
        panel.visible=true
        panel.min_h=math.max(panel.min_h,panel.head_h+#panel.item_table*panel.row_h+150)
        panel:updateItems(1)
        panel:paintTo(screen.bb,0,0)
        local strip=Text.scopeRow(ctx,W-panel.rail_w)
        local y=117+panel.dimen.h-strip.dimen.h
        strip:paintTo(screen.bb,panel.rail_w,y)
        local edge=y+strip.dimen.h
        assert(edge<=H)
        Text.cutLine(ui,edge,W,function(x,w,h)
            screen.bb:paintRect(x,edge,w,h,BB.COLOR_WHITE)
        end)
        strip:free()
        panel:freeWidgets()
    elseif state ~= "closed" then page:paintTo(screen.bb,0,117) end
    assert(page.dimen.h+117 < H)
    if shown then
        assert(shown.dimen.h <= H and shown.dimen.w <= W)
        shown:paintTo(screen.bb,0,0)
        shown:free()
    end
    screen.bb:setInverse(0)
    emit(prefix..state)
    screen.bb:setInverse(screen.night_mode and 1 or 0)
    page:free()
end
for _,land in ipairs({false,true}) do
    W,H = land and 1680 or 1264,land and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W,H,BB.TYPE_BBRGB32)
    for _,night in ipairs({false,true}) do
        screen.night_mode = night
        screen.bb:setInverse(night and 1 or 0)
        Theme.invalidate()
        for _,state in ipairs(TEXT_STATES or {"grid","fonts","own","long","scope","rows","undo","more","settings","empty","zoom","columns","pdf-scope"}) do
            render((land and "land-" or "up-")..(night and "night-" or "light-"),state)
        end
    end
end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR "..tostring(err)))
