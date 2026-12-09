-- LuaJIT <this file> <path to the patch> <path to stock installed KOReader>
local patch, reader, data = assert(arg[1]), assert(arg[2]), assert(arg[3])
local class = {}
function class:extend(o)
    self.__index = self
    return setmetatable(o or {}, self)
end
function class:new(o)
    local w = self:extend(o)
    if w.init then w:init() end
    return w
end
function class:free() end
function class:copy() return self:extend{w=self.w,h=self.h} end
function class:getSize() return self.dimen or {w=self.width or 0,h=self.height or 22} end
function class:resetLayout() end
local mods=package.loaded
mods.datastorage={getDataDir=function()return data end}
mods["libs/libkoreader-lfs"]={attributes=function(path)
    local file=io.open(path)
    if file then file:close();return "file" end
end}
mods["apps/filemanager/filemanagerutil"]={getHomeFolder=function()return "/home/" end}
for _,n in ipairs({"ui/widget/container/bottomcontainer","ui/widget/container/centercontainer","ui/widget/container/framecontainer","ui/widget/container/inputcontainer","ui/widget/container/leftcontainer","ui/widget/container/underlinecontainer","ui/widget/horizontalgroup","ui/widget/horizontalspan","ui/widget/iconwidget","ui/widget/imagewidget","ui/widget/overlapgroup","ui/widget/progresswidget","ui/widget/textboxwidget","ui/widget/verticalgroup","ui/widget/verticalspan","ui/widget/button","ui/geometry","ui/gesturerange","ui/widget/filechooser"}) do
    mods[n] = class:extend{}
end
local fc = mods["ui/widget/filechooser"]
local screen = { w=1264,h=1680, scaleBySize=function(self,n)return math.ceil(n*1264/600)end,
                  getWidth=function(self)return self.w end,getHeight=function(self)return self.h end }
mods.device = {screen=screen}
mods["ui/size"] = {padding={default=12,tiny=2},line={focus_indicator=2},border={thin=1,thick=4,default=2}}
mods["ui/bidi"] = {mirroredUILayout=function()return false end,directory=function(t)return t end,filename=function(t)return t end,auto=function(t)return t end}
mods["ui/font"] = {getFace=function() return {} end}
mods["ui/widget/menu"]={getMenuText=function(entry)return entry.text end}
mods["ffi/util"]={template=function(s)return s end}
mods["ffi/blitbuffer"]={COLOR_WHITE=255,COLOR_BLACK=0}
mods.logger={err=error}
mods.util={}
mods.gettext=function(s)return s end
local getUpValue=function(fn,name)
    for i=1,100 do
        local k,v=debug.getupvalue(fn,i)
        if not k then return end
        if k==name then return v end
    end
end
local callback
mods.userpatch = {getUpValue=getUpValue,registerPatchPluginFunc=function(plugin,fn) assert(plugin=="coverbrowser");callback=fn end}
local stored={}
mods["ui/widget/container/framecontainer"].margin=0
mods["ui/widget/container/framecontainer"].padding=0
local shapes = { {625,1000}, {600,900}, {700,1000}, {750,1000}, {900,900}, {1200,600} }
local missing = {}
local decoded, freed, crops = {}, 0, {}
local missing_ledge = false
mods.bookinfomanager = {
    getSetting=function(_,k)return stored[k] end,
    getBookInfo=function(_,path)
        if missing[path] then return end
        local shape = shapes[(tonumber(path:match("%d+$")) - 1) % #shapes + 1]
        return {cover_fetched=true,has_cover=true,cover_w=shape[1],cover_h=shape[2],cover_bb=shape,title="Test title"}
    end,
    isCachedCoverInvalid=function()return false end,
    getCachedCoverSize=function(w,h,maxw,maxh)
        local width = math.floor(maxh*w/h+.5)
        if maxw >= width then return width,maxh,width/w end
        local height = math.floor(maxw*h/w+.5)
        return maxw,height,height/h
    end,
}
local imgs=mods["ui/widget/imagewidget"]
function imgs:paintTo() end
function imgs:_render()
    self.width=math.floor(self.image[1]*self.scale_factor)
    self.height=math.floor(self.image[2]*self.scale_factor)
    self._bb={w=self.width,h=self.height}
end
mods["ui/renderimage"]={scaleBlitBuffer=function(_,bb,w,h)
    assert(bb and w>=bb.w and h>=bb.h)
    if bb.background then
        assert(math.abs(bb.w - bb.h * w / h) < 2)
        crops[#crops+1]=bb
        return {w=w,h=h,free=function()freed=freed+1 end}
    end
    return {w=w,h=h}
end,renderImageFile=function(_,path,_,width,height)
    decoded[#decoded+1]={path,width,height}
    if path:match("m9%-4") or (missing_ledge and path:match("%-ledge.png$")) then return nil end
    local file=assert(io.open(path))
    local signature=path:match("%.png$") and "\137P" or "\255\216"
    assert(file:read(2)==signature)
    file:close()
    return {
        free=function()freed=freed+1 end,
        getWidth=function()return 768 end,getHeight=function()return 912 end,
        viewport=function(_,x,y,w,h)
            assert(x>=0 and y>=0 and w+x<=768 and h+y<=912)
            assert(math.abs(x - (768-w)/2)<1 and math.abs(y - (912-h)/2)<1)
            return {x=x,y=y,w=w,h=h,background=true}
        end,
    }
end}
local paints,lookups=0,0
mods.readcollection={isFileInCollections=function()lookups=lookups+1;return false end}
local input=mods["ui/widget/container/inputcontainer"]
function input:paintTo()paints=paints+1;self[1][1][1].dimen={x=0,y=0,w=10,h=12}end
local bg={paintRect=function()end,paintBorder=function()end}
local icons=mods["ui/widget/iconwidget"]
function icons:paintTo()end
function fc:updatePageInfo() self.originalInfo=true end
function fc:onFolderUp() self.goUp=(self.goUp or 0)+1 end
local menuclass=dofile(reader.."/plugins/coverbrowser.koplugin/mosaicmenu.lua")
mods.mosaicmenu=menuclass
fc._recalculateDimen=menuclass._recalculateDimen
fc._updateItemsBuildUI=menuclass._updateItemsBuildUI
fc.nb_cols_portrait,fc.nb_rows_portrait,fc.nb_cols_landscape,fc.nb_rows_landscape=3,3,4,2
fc._do_cover_images=true;fc.display_mode_type="mosaic"
local prefs={show_parent_folder=false,home_dir="/home"}
G_reader_settings={isFalse=function(_,k)return prefs[k]==false end,isTrue=function(_,k)return prefs[k]==true end,readSetting=function(_,k,d)return prefs[k] == nil and d or prefs[k] end,saveSetting=function(_,k,v)prefs[k]=v end}
local stock_swipe=0
local fm={onSwipeFM=function()stock_swipe=stock_swipe+1 end}
mods["apps/filemanager/filemanager"]=fm
G_reader_settings.nilOrTrue=function(_,k)return prefs[k]~=false end
local plugin={addToMainMenu=function()end,ui={}}
dofile(patch);callback(plugin);callback(plugin)
local function make(name,count,path)
    local menu=fc:extend{name=name,path=path or "/home/child",_do_hint_opened=true,page=1,inner_dimen={w=screen.w,h=screen.h},
                  title_bar={dimen={h=140}},page_info={getSize=function()return {h=110}end},
                  is_borderless=true,items_to_update={},layout={},item_group={paintTo=function()end},item_table={},
                  page_return_arrow={},return_button=class:new{},getBookInfo=function()return {been_opened=true,status="reading"}end}
    for i=1,count do menu.item_table[i]={path="/book"..i,text="Cover",is_file=true} end
    function menu:updateItems()
        for i = #self.item_group, 1, -1 do self.item_group[i] = nil end
        self.layout = {}
        self:_recalculateDimen()
        self:_updateItemsBuildUI()
    end
    menu:updateItems()
    return menu
end
mods["ui/widget/container/widgetcontainer"] = class
local underline_widget=dofile(reader.."/frontend/ui/widget/container/underlinecontainer.lua")
local center_widget=dofile(reader.."/frontend/ui/widget/container/centercontainer.lua")
mods["ui/widget/container/centercontainer"].paintTo=center_widget.paintTo
assert(fc.nb_cols_portrait==4 and fc.nb_rows_portrait==3, "portrait grid should default to four by three")
fc.nb_rows_portrait=2
for columns=3,8 do
    fc.nb_cols_portrait=columns
    local grid=make("filemanager",columns*2+1)
    assert(grid.item_margin==screen:scaleBySize(8))
    assert(grid.perpage==columns*2 and grid.page_num==2 and #grid.layout[1]==columns)
    assert(grid.item_width*columns+grid.item_margin*(columns+1)<=grid.inner_dimen.w)
    local rail=grid.inner_dimen.w-grid.item_width*columns-grid.item_margin*(columns-1)
    assert(math.abs(rail-2*grid._library_grid_left)<=1)
    assert(grid.item_group[2][1][1].width==grid._library_grid_left)
    local free=grid.inner_dimen.h-grid.others_height-grid.item_height*2-grid.item_margin
    assert(math.abs(free-2*grid.item_group[1].width)<=1)
end
fc.nb_cols_portrait=3
local m=make("filemanager",7)
local tile=m.layout[1][1]
assert(m.perpage==6 and m.page_num==2 and #m.layout==2 and #m.layout[1]==3)
assert(m.item_margin==17 and m.item_width==387 and m.item_height==580)
local box=tile._underline_container[1];local frame=box[1]
local covers=0
frame[1]:paintTo({paintRect=function(_, x, y, w, h)
    assert(x>=10 and y>=20 and x+w<=10+frame.width and y+h<=20+frame.height)
    covers=covers+1
end},10,20)
assert(covers>0, "default rounding should paint corner cutouts")
local menu_items, opened = {}, nil
plugin.ui.file_chooser=m
plugin:addToMainMenu(menu_items)
mods["ui/widget/spinwidget"]=class
local home_refreshes = 0
mods["ui/uimanager"] = {
    show = function(_, v) opened = v end,
    setDirty = function(_, ui, mode)
        assert(ui == plugin.ui and mode == "full")
        home_refreshes = home_refreshes + 1
    end,
    isWidgetShown = function() return true end,
}
local menu=menu_items.library_grid_layout
assert(menu.text=="Grid layout" and #menu.sub_item_table==3)
local portrait, landscape = menu.sub_item_table[1], menu.sub_item_table[2]
assert(portrait.text=="Portrait" and landscape.text=="Landscape")
m.updateItems=function() end
mods.bookinfomanager.saveSetting=function(_,k,v) stored[k]=v end
portrait.sub_item_table[1].callback()
assert(opened.value_min==3 and opened.value_max==8)
m.nb_cols_portrait=3
local replacement=make("filemanager",5)
replacement.updateItems=function() end
plugin.ui.file_chooser=replacement
opened.value=5;opened:callback()
assert(stored.nb_cols_portrait==5 and replacement.nb_cols_portrait==5 and m.nb_cols_portrait==3)
fc.nb_cols_portrait=3
portrait.sub_item_table[3].callback()
opened.value=6;opened:callback()
assert(make("filemanager",3).item_margin==screen:scaleBySize(6))
prefs.library_grid_gap=nil
portrait.sub_item_table[4].callback()
opened.value=0;opened:callback()
assert(make("filemanager",1).layout[1][1]._underline_container[1][1][1].paintTo==imgs.paintTo)
prefs.library_grid_radius=nil
portrait.sub_item_table[5].callback()
opened.value=32;opened:callback()
assert(make("filemanager",3)._library_grid_left>=screen:scaleBySize(32))
assert(make("filemanager",3).item_margin==screen:scaleBySize(8))
prefs.library_grid_side_margin=nil
portrait.sub_item_table[6].callback()
assert(opened.value == 12 and opened.value_min == 0 and opened.value_max == 30)
opened.value = 8
opened:callback()
local tolerance_grid = make("filemanager", 4)
local artwork = tolerance_grid.layout[2][1]._underline_container[1][1][1]
assert(artwork._offset_x == nil and artwork._offset_y == nil)
prefs.library_grid_crop_tolerance = nil
landscape.sub_item_table[3].callback()
opened.value=12;opened:callback()
assert(prefs.library_grid_gap_landscape == 12 and not prefs.library_grid_gap)
screen.w,screen.h=1680,1264
assert(make("filemanager",3).item_margin==screen:scaleBySize(12))
screen.w,screen.h=1264,1680
assert(make("filemanager",3).item_margin==screen:scaleBySize(8))
prefs.library_grid_gap_landscape=nil
local next_page,prev_page=0,0
m.onNextPage=function()next_page=next_page+1 end
m.onPrevPage=function()prev_page=prev_page+1 end
local manager=setmetatable({file_chooser=m},{__index=fm})
manager:onSwipeFM{direction="north"};manager:onSwipeFM{direction="south"};manager:onSwipeFM{direction="west"}
assert(next_page==1 and prev_page==1 and stock_swipe==1)
prefs.library_grid_vertical_swipe=false
manager:onSwipeFM{direction="north"}
assert(next_page==1 and stock_swipe==2)
prefs.library_grid_vertical_swipe=nil
manager.file_chooser=make("filemanager",0)
manager:onSwipeFM{direction="south"}
assert(prev_page==1 and stock_swipe==3)

assert(frame.bordersize==0 and frame.width==frame[1].width and box.dimen.h==m.item_height and box.ignore=="height")
for i,shape in ipairs(shapes) do
    local it=m.layout[math.ceil(i/3)][(i-1)%3+1]
    local viewport=it._underline_container[1]
    local art=viewport[1][1]
    assert(art.width<=m.item_width and art.height<=m.item_height)
    if i<=4 then
        assert(art.width==math.floor(m.item_height*2/3) and art.height==m.item_height, "nearby portrait ratio did not fill")
        assert(art._offset_x>=0 and art._offset_y>=0)
        assert(math.abs(art._bb.w-art._bb.h*shape[1]/shape[2])<3, "cover was stretched")
    else
        assert(math.abs(art.width-art.height*shape[1]/shape[2])<2, "outlier cover aspect changed")
        assert(art._offset_x==nil and art._offset_y==nil, "outlier cover was cropped")
    end
    assert(viewport.ignore=="height" and viewport.dimen.h==m.item_height, "cover top alignment changed")
    it:onFocus()
    assert(it._underline_container.linesize==0 and it._underline_container.padding==0, "focused cover has a bar")
    -- Exercise the same stock painters as the Kobo. Check the rendered origin
    -- and catch any non-zero line, even at the moment the cover has focus.
    local container=it._underline_container
    local cover_frame=viewport[1]
    local x, y
    cover_frame.paintTo=function(_,_,left,top) x,y=left,top end
    viewport.paintTo=center_widget.paintTo
    container.getSize=underline_widget.getSize
    underline_widget.paintTo(container, {paintRect=function(_,_,_,_,h) assert(h==0, "visible underline") end}, 9, 17)
    assert(x==9+math.floor((m.item_width-art.width)/2) and y==17, "cover origins are not aligned")
    it:onUnfocus()
end
missing["/book1"]=true
local loading=make("filemanager",1).layout[1][1]
assert(not loading.bookinfo_found and loading._underline_container.linesize==0, "loading cover has a bar")
missing["/book1"]=nil
loading:update()
assert(loading.bookinfo_found and loading._underline_container.linesize==0
       and loading._underline_container[1].ignore=="height", "asynchronous cover changed layout")
loading.entry.dim=true
loading:update()
assert(loading._underline_container[1][1].dim,"selected file lost dim feedback")
local selected=false; m.onMenuSelect=function(_,entry)selected=entry.path end
tile:onTapSelect();assert(selected=="/book1")
tile:paintTo(bg,12,22);assert(paints==1 and lookups==0)
tile:update();assert(tile._underline_container[1][1].bordersize==0,"cache refresh restored decoration")
m:updatePageInfo();assert(m.originalInfo and m.return_button[2].icon=="chevron.up");m.return_button[2].callback();assert(m.goUp==1)
m.path="/";m:updatePageInfo();assert(m.return_button[2]==m.page_return_arrow)
prefs.lock_home_folder=true;m.path="/home";m:updatePageInfo();assert(m.return_button[2]==m.page_return_arrow)
m.path="/home/nested";m:updatePageInfo();assert(m.return_button[2].icon=="chevron.up")
prefs.show_parent_folder=true;m:updatePageInfo();assert(m.return_button[2]==m.page_return_arrow)
screen.w,screen.h=1680,1264
local land=make("filemanager",12);assert(land.nb_cols==5 and land.nb_rows==2 and land.page_num==2)
local history=make("history",1);local histitem=history.layout[1][1]
assert(history.item_margin==screen:scaleBySize(10));assert(histitem._underline_container[1][1].bordersize==1)
histitem:paintTo(bg,0,0);assert(lookups==1)
local dir=land.item_table[1];dir.is_file=false;dir.text="Folder/";dir.mandatory="3"
local diritem=land.layout[1][1];diritem:update();assert(diritem.is_directory and diritem._underline_container[1].bordersize==0)
print("PASS actual v2026.07.1 mosaic, clean image and folder, six cover ratios, zero focus underline, async image update, selection, scope, portrait/landscape, footer Up, root/Home lock")

local background = menu_items.library_home_background
assert(background.text=="Home background")
local groups=background.sub_item_table
assert(#groups==4 and groups[1].text=="Off" and groups[1].checked_func())
assert(#groups[2].sub_item_table==9 and #groups[3].sub_item_table==9)
assert(#groups[4].sub_item_table==9)
for i=2,3 do
    for _,style in ipairs(groups[i].sub_item_table) do assert(#style.sub_item_table==4) end
end
local before_home = home_refreshes
local refreshed = make("filemanager", 13, "/home")
refreshed.ui = plugin.ui
refreshed:updateItems()
assert(home_refreshes == before_home + 1)
refreshed.page = 2
refreshed:updateItems()
assert(home_refreshes == before_home + 2)
local grid=make("filemanager",7)
local commands={}
local function recordBlit(_,image,x,y,sx,sy,w,h)
    assert(image and sx>=0 and sy>=0)
    commands[#commands+1]={x,y,w,h}
end
local buffer={
    blitFrom=recordBlit,
    pmulalphablitFrom=recordBlit,
    paintRect=function()error("cover cutouts should restore artwork")end,
}
local paper=groups[2].sub_item_table[1].sub_item_table[1]
paper.callback()
assert(paper.checked_func())
grid.item_group:paintTo(buffer,0,140)
assert(#commands==0 and #decoded==0,"no wallpaper in folders")
grid.path="/home"
grid.item_group:paintTo(buffer,0,140)
grid.item_group:paintTo(buffer,0,140)
assert(#commands==2 and #decoded==1,"reuse one selected backdrop")
local first_cover=grid.layout[1][1]._underline_container[1][1][1]
first_cover:paintTo(buffer,40,180)
assert(#commands>2,"restore backdrop in rounded corners")
local wood=groups[4].sub_item_table[3]
plugin.ui.file_chooser=grid
wood.callback()
commands={}
grid.item_group:paintTo(buffer,0,140)
assert(#decoded==3 and freed==3 and #commands==1+grid.nb_rows)
for row=1,grid.nb_rows do
    assert(commands[row+1][2]==140+grid._library_grid_top+row*grid.item_height+(row-1)*grid._library_row_gap)
end
screen.night_mode=true
commands={}
grid.item_group:paintTo(buffer,0,140)
assert(#commands==0 and freed==5,"dark mode keeps the default background")
screen.night_mode=false
prefs.library_home_background="m9-4"
grid.item_group:paintTo(buffer,0,140)
grid.item_group:paintTo(buffer,0,140)
assert(#commands==0 and #decoded==4,"missing asset gracefully falls back without repeated decode")
groups[1].callback()
assert(groups[1].checked_func())
assert(#crops==2, "both full-shelf artworks should fit without stretching")
local roomy=groups[4].sub_item_table[4]
shapes[6]={6000,600}
for _,orientation in ipairs({"portrait","landscape"}) do
    if orientation=="landscape" then screen.w,screen.h=1680,1264 else screen.w,screen.h=1264,1680 end
    for cols=3,8 do
        fc["nb_cols_"..orientation]=cols
        for rows=2,8 do
            fc["nb_rows_"..orientation]=rows
            wood.callback()
            local standard=make("filemanager",6,"/home")
            commands={}
            standard.item_group:paintTo(buffer,0,140)
            local standard_ledge=assert(commands[2])
            roomy.callback()
            local wider=make("filemanager",6,"/home")
            assert(wider._library_grid_left==standard._library_grid_left and wider.item_width==standard.item_width)
            local book_row=math.floor(5/cols)+1
            local book=wider.layout[book_row][(5%cols)+1]
            local box=book._underline_container[1]
            local frame=box[1]
            assert(frame.height < wider.item_height,"use a short cover")
            local bottom
            frame.paintTo=function(_,_,_,y)bottom=y+frame.height end
            commands={}
            wider.item_group:paintTo(buffer,0,140)
            assert(#commands==1+rows)
            local ledge=commands[2]
            assert(wider._library_row_gap == 2 * ledge[4], "clear space must equal the ledge height")
            assert(wider.item_height + 2 * ledge[4] == commands[3][2] - ledge[2])
            if #wider.item_group >= 5 then
                assert(wider.item_group[3].width == wider._library_row_gap, "stock row span must match the painted ledges")
            end
            local last = commands[#commands]
            local bottom_space = 140 + wider.inner_dimen.h - wider.others_height - last[2] - last[4]
            assert(bottom_space >= 0 and math.abs(bottom_space - wider._library_grid_top) <= 1)
            local folder = make("filemanager",6,"/home/subfolder")
            assert(folder._library_row_gap == folder.item_margin)
            assert(folder.item_width == wider.item_width and folder._library_grid_left == wider._library_grid_left)
            assert(ledge[1]>standard_ledge[1] and ledge[3]<standard_ledge[3],
                "only the ledges should gain extra side space")
            assert(ledge[1]<wider._library_grid_left and ledge[1]*2+ledge[3]==screen.w,
                "ledge must remain centered and reach the outer covers")
            assert(bottom==nil)
            local book_top=140+wider._library_grid_top+(book_row-1)*(wider.item_height+wider._library_row_gap)
            box:paintTo(buffer,45,book_top)
            assert(bottom==commands[book_row+1][2],"short book must sit on its ledge")
            wider.path="/home/subfolder"
            wider.item_group:paintTo(buffer,0,140)
            box:paintTo(buffer,45,book_top)
            assert(bottom==book_top+frame.height,"other folders keep standard book alignment")
        end
    end
end
prefs.library_grid_side_margin=0
commands={}
local tight=make("filemanager",6,"/home")
tight.item_group:paintTo(buffer,0,140)
assert(commands[2][1]<=tight._library_grid_left, "inset reduces safely when side margins are narrow")
commands={}
missing_ledge=true
local missing_shelf=make("filemanager",6,"/home")
missing_shelf.item_group:paintTo(buffer,0,140)
assert(#commands==0 and not missing_shelf._library_background.image,"missing edge restores plain Home")
missing_ledge=false
local white
for _, preset in ipairs(groups[4].sub_item_table) do
    if preset.text == "Wood shelves · white" then white = preset end
end
assert(white, "white wood preset is listed")
prefs.library_grid_side_margin = 16
roomy.callback()
local inset_wood = make("filemanager", 6, "/home")
commands = {}
inset_wood.item_group:paintTo(buffer,0,140)
local wood_ledge = commands[2]
white.callback()
local white_wood = make("filemanager", 6, "/home")
commands = {}
white_wood.item_group:paintTo(buffer,0,140)
local white_ledge = commands[2]
assert(white.checked_func())
assert(white_wood._library_grid_top == inset_wood._library_grid_top
    and white_wood.item_height == inset_wood.item_height)
assert(white_ledge[1] == wood_ledge[1] and white_ledge[2] == wood_ledge[2]
    and white_ledge[3] == wood_ledge[3] and white_ledge[4] == wood_ledge[4])
assert(decoded[#decoded - 1][1]:match("/shelf%-wood%-white%.jpg$")
    and decoded[#decoded][1]:match("/shelf%-wood%-ledge%.png$"))
local mono, mono_inset = groups[4].sub_item_table[1], groups[4].sub_item_table[2]
for _, preset in ipairs(groups[4].sub_item_table) do
    preset.callback()
    assert(grid._library_row_gap == 2 * grid._library_shelf_ledge_height)
end
groups[1].callback()
assert(grid._library_row_gap == grid.item_margin and not grid._library_shelf_ledge_height)
paper.callback()
assert(grid._library_row_gap == grid.item_margin and not grid._library_shelf_ledge_height)
print("Verified 81 choices and shelf-height clearances across 84 grid configurations")

-- Shelves follow the palette (Settings › Theme & colors, KoboTheme.lua).
local Theme = dofile(patch:match("^(.*/)") .. "KoboTheme.lua")
local BBstub = mods["ffi/blitbuffer"]
BBstub.TYPE_BBRGB32 = 5
BBstub.ColorRGB32 = function(r, g, b) return { r, g, b } end
local tones = {}
local function tonable(image)
    if image then
        local w, h = image.w or 768, image.h or 912
        image.getWidth = image.getWidth or function() return w end
        image.getHeight = image.getHeight or function() return h end
        image.getType = function() return BBstub.TYPE_BBRGB32 end
        image.multiplyRectRGB = function(_, x, y, tw, th, c)
            assert(x == 0 and y == 0 and tw == w and th == h, "the whole image is toned")
            tones[#tones + 1] = c
        end
    end
    return image
end
local renderer = mods["ui/renderimage"]
local scale, decode = renderer.scaleBlitBuffer, renderer.renderImageFile
renderer.scaleBlitBuffer = function(...) return tonable(scale(...)) end
renderer.renderImageFile = function(...) return tonable(decode(...)) end
screen.isColorEnabled = function() return true end
local function shelves(choice)
    if choice then choice.callback() end
    local before = #decoded
    tones, commands = {}, {}
    grid.item_group:paintTo(buffer, 0, 140)
    local files = {}
    for i = before + 1, #decoded do files[#files + 1] = decoded[i][1]:match("([^/]+)$") end
    return table.concat(files, " ")
end
local function hex(c) return ("%02x%02x%02x"):format(c[1], c[2], c[3]) end

assert(shelves(mono) == "shelf-mono.jpg shelf-mono-ledge.png" and #tones == 0, "option off: the chosen shelf, untouched")
assert(Theme.set("palette", "rose"))
assert(shelves() == "" and #tones == 0, "option off: a palette change leaves the shelves alone")
assert(Theme.set("shelves", true))
assert(shelves() == "shelf-mono.jpg shelf-mono-ledge.png", "a palette tones the grayscale shelf")
local rose = Theme.resolved().shelf
assert(#tones == 2 and hex(tones[1]) == hex(rose) and hex(tones[2]) == hex(rose), "panel and ledge take the palette tone")
assert(#commands == 1 + grid.nb_rows, "the toned shelf paints like any shelf")
assert(shelves() == "" and #tones == 0, "the toned shelf is cached")
assert(shelves(wood) == "shelf-mono.jpg shelf-mono-ledge.png" and #tones == 2,
    "a non-wood palette replaces the wood shelf with its own tone")
assert(Theme.set("palette", "sky"))
assert(shelves() == "shelf-mono.jpg shelf-mono-ledge.png" and hex(tones[1]) == hex(Theme.resolved().shelf)
    and hex(tones[1]) ~= hex(rose), "a palette change repaints the shelves in the new tone")
assert(Theme.set("intensity", "vivid"))
assert(shelves() ~= "" and hex(tones[1]) == hex(Theme.resolved().shelf), "the intensity changes the tone")
for _, id in ipairs({ "oak", "walnut", "cherry", "birch" }) do
    assert(Theme.set("palette", id))
    local drawn = shelves(id == "oak" and mono or nil)
    if id == "oak" then
        assert(drawn == "shelf-wood.jpg shelf-wood-ledge.png", "a wood palette draws the wood shelf: " .. drawn)
    else
        assert(drawn == "", "wood palettes share the one real wood shelf")
    end
    assert(#tones == 0, "wood palettes keep the real wood colors: " .. id)
end
assert(shelves(white) == "shelf-wood-white.jpg shelf-wood-ledge.png" and #tones == 0, "the chosen wood variant is kept")
assert(Theme.set("palette", "teal"))
screen.isColorEnabled = function() return false end
assert(shelves(mono) == "shelf-mono.jpg shelf-mono-ledge.png")
assert(tones[1][1] == tones[1][2] and tones[1][2] == tones[1][3], "without color the tone is a gray")
screen.isColorEnabled = function() return true end
groups[1].callback()
assert(shelves() == "" and #tones == 0 and #commands == 0, "no shelves chosen: nothing to tone")
screen.night_mode = true
assert(shelves(mono) == "" and #commands == 0, "night mode keeps the default background")
screen.night_mode = false
Theme.reset()
assert(shelves(mono) == "shelf-mono.jpg shelf-mono-ledge.png" and #tones == 0, "reset: the plain grayscale shelf again")
groups[1].callback()
print("Verified shelves following the palette: tone, cache, wood palettes, grayscale and reset")
