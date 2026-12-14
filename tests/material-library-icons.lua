-- LuaJIT <test> <home-icons patch> <KOReader directory> <installed lucide-fine asset directory>
local patch, reader, assets = assert(arg[1]), assert(arg[2]), assert(arg[3])
local base = {}
function base:extend(o)
    self.__index = self
    return setmetatable(o or {}, self)
end
function base:new(o)
    local w = self:extend(o)
    if w.init then w:init() end
    return w
end
function base:getSize() return self.dimen or {w=self.width, h=self.height} end
function base:free() end
function base:clear() while table.remove(self) do end end
function base:handleEvent() return true end
function base:resetLayout() self.layout_reset = true end
function base:paintTo() end

local mods = package.loaded
local function stock(module)
    local path = reader .. "/frontend/" .. module .. ".lua"
    local f = assert(io.open(path))
    for source in f:lines() do
        local name = source:match('^local [%w_]+ = require%("([^"]+)"%)')
        if name and not mods[name] then mods[name] = base:extend{} end
    end
    f:close()
    mods[module] = dofile(path)
    return mods[module]
end
local screen = {getWidth=function() return 1264 end,getHeight=function() return 1680 end,scaleBySize=function(_, n) return math.ceil(n*1264/600) end}
local level, charging, charged = 99, false, false
local power = {
    getCapacity=function() return level end,
    isCharging=function() return charging end,
    isCharged=function() return charged end,
}
mods.device={screen=screen,getPowerDevice=function() return power end}; G_defaults={readSetting=function()return 40 end}
local function px(n) return screen:scaleBySize(n) end
-- Minimal 8-bit buffer for the shared Status Bar's ink measurement and press feedback.
local bb_class = {}
bb_class.__index = bb_class
function bb_class:fill() end
function bb_class:free() end
function bb_class:paintRect() end
function bb_class:darkenRect() end
function bb_class:getPixel() return {a=255} end
-- The battery mark is composed into its own buffer and blitted to the bar.
function bb_class:getType() return 1 end
function bb_class:setPixel() end
function bb_class:blitFrom(source, x, y) self.blits = self.blits or {}; self.blits[#self.blits+1] = {source, x, y} end
mods["ffi/blitbuffer"] = {COLOR_WHITE=255,COLOR_BLACK=0,COLOR_GRAY_4=68,COLOR_GRAY_5=85,TYPE_BB8=1,TYPE_BBRGB32=5,
    Color8=function(v) return v end,
    new=function(w,h) return setmetatable({w=w,h=h},bb_class) end}
-- The patch resolves its helpers from <data>/patches/ and the Home path through realpath.
local data = (patch:match("^(.*)/[^/]+$") or ".") .. "/.."
mods.datastorage = {getDataDir=function() return data end}
mods["ffi/util"] = {realpath=function(path) return path end, template=function(s) return s end}
local home = "/mnt/onboard/Books"
mods["apps/filemanager/filemanagerutil"] = {getHomeFolder=function()return home end}
mods["libs/libkoreader-lfs"] = {attributes=function(path, field)
    assert(field == "mode")
    if path:sub(1, #home) == home then return "directory" end
end}
local mirror = false
mods["ui/bidi"]={directory=function(s)return s end, wrap=function(s)return s end,
    mirroredUILayout=function() return mirror end}
mods.gettext=function(s)return s end
local clock="19:42"
mods.datetime={secondsToHour=function()return clock end, secondsToDate=function()return "date" end}
mods["ui/event"]={new=function(_,n)return {name=n} end}
mods["ui/font"] = {
    FORCE_SYNTHETIZED_BOLD="synth-bold",
    getFace=function(_,name,size)return {name=name,size=size or 24} end,
    getAdjustedFace=function(_,face,bold)return face,face.name=="tfont" or bold end,
}
mods["ui/widget/textwidget"]=base:extend{
    init=function(self)self.dimen={w=#(self.text or "")*12,h=px(self.face.size+5)} end,
    setText=function(self,s)self.text=s;self:init() end,
    isTruncated=function() return false end,
}
mods["ui/widget/verticalgroup"]=base:extend{getSize=function(self)
    local w,h=0,0
    for _,v in ipairs(self) do local a=v:getSize();w=math.max(w,a.w or 0);h=h+(a.h or 0) end
    return {w=w,h=h}
end}
mods["ui/widget/verticalspan"]=base:extend{getSize=function(self)return {w=0,h=self.width} end}
mods["ui/widget/overlapgroup"]=base:extend{init=function() end,paintTo=function() end}
mods["ui/widget/container/centercontainer"]=base:extend{}
mods["ui/widget/horizontalspan"]=base:extend{getSize=function(self)return {w=self.width,h=0} end}
local rotation_lock, accelerometer_off, flushes = false, false, 0
local hide_parent
mods.device.hasGSensor = function() return true end
G_reader_settings={
    isFalse=function(_, key) return key == "show_parent_folder" and hide_parent == true end,
    readSetting=function() end,
    isTrue=function(_, key)
        return (key == "input_lock_gsensor" and rotation_lock)
            or (key == "input_ignore_gsensor" and accelerometer_off)
    end,
    flush=function() flushes = flushes + 1 end,
}
mods["ui/widget/horizontalgroup"]=base:extend{}
mods["ui/geometry"]={new=function(_,d)return d end}
local exits,light_dialogs,add_menus,theme=0,0,0,0
local queue, dirty, shown = {}, {}, {}
local startup, visible, full_refreshes = nil, nil, 0
mods["ui/uimanager"] = {
    -- The Status Bar wakes on the next minute boundary: 60 - os.date("%S") seconds.
    scheduleIn=function(_,seconds,fn) assert(seconds>=1 and seconds<=60 and not queue[fn]);queue[fn]=true end,
    isWidgetShown=function(_,w) return w ~= nil and w == visible end,
    show=function(_,w) shown[#shown+1]=w end,
    unschedule=function(_,fn) queue[fn]=nil end,
    nextTick=function(_,fn) assert(not startup); startup=fn end,
    getTopmostVisibleWidget=function()return visible end,
    setDirty=function(_,window,mode,region)
        dirty[#dirty+1]={window,mode,region}
        if mode=="full" then
            assert(window==visible and not region)
            full_refreshes=full_refreshes+1
        end
    end,
    broadcastEvent=function(_,e)
        if e.name=="ShowFlDialog" then light_dialogs=light_dialogs+1
        elseif e.name=="ToggleNightMode" then theme=theme+1
        elseif e.name=="LockGSensor" then rotation_lock=not rotation_lock
        elseif e.name=="ToggleGSensor" then accelerometer_off=not accelerometer_off
        else assert(e.name=="Exit");exits=exits+1 end
    end,
}
mods["ui/size"]={padding={button=px(7),large=px(10)},border={button=1},radius={button=1}}
mods["ui/widget/container/framecontainer"] = base:extend{
    getSize = function(self)
        local dim = self[1]:getSize()
        return {w=dim.w+self.padding_left+self.padding_right, h=dim.h+self.padding_top+self.padding_bottom}
    end
}
local icons = base:extend{}
function icons:getSize() return {w=self.width, h=self.height} end
function icons:init()
    self.dimen = {w=self.width, h=self.height}
    -- Every icon file and every icon the patches request from the installed Lucide Fine set must exist.
    if self.file then
        local f = assert(io.open(self.file)); f:close()
    elseif self.icon:match("^lucide%-fine/") then
        local f = assert(io.open(assets.."/"..self.icon:match("/(.+)")..".svg")); f:close()
    end
end
mods["ui/widget/iconwidget"] = icons
local btn = stock("ui/widget/button")
local headerBtn = stock("ui/widget/iconbutton")
local title = stock("ui/widget/titlebar")
local fc = base:extend{}
mods["ui/widget/filechooser"] = fc
local calls = 0
function fc:updatePageInfo()
    calls = calls + 1
    if self.page_info_text then
        self.page_info_text:setText(#self.item_table > 0 and "stock label" or "No items")
        self.page_info_text.enabled = self.page_num > 1
    end
end
function fc:init() end
function fc:_recalculateDimen() return self.page_info:getSize().h end
-- Modules the shared Status Bar, popups and reader menu require at load time.
mods["ui/network/manager"] = {isConnected=function() return false end, isWifiOn=function() return false end}
mods["ui/widget/networksetting"] = base:extend{}
mods.util = mods.util or {}
for _, name in ipairs({"ui/widget/container/widgetcontainer", "ui/widget/container/inputcontainer",
        "ui/gesturerange", "apps/reader/modules/readermenu", "ui/widget/infomessage",
        "ui/widget/container/bottomcontainer", "ui/widget/focusmanager", "ui/widget/container/scrollablecontainer",
        "ui/widget/imagewidget"}) do
    if not mods[name] then mods[name] = base:extend{} end
end
dofile(patch)
-- The swipe panel shares the Status Bar and Home navigation through this export.
local chrome = assert(package.loaded.kobo_reader_chrome, "kobo_reader_chrome must be exported")
assert(chrome.StatusBar and chrome.StatusPopups and type(chrome.goHome) == "function")
assert(chrome.homePath() == home and chrome.isHome({path=home.."/"}) and not chrome.isHome({path=home.."/Sub"}))
do
    -- A reader close that throws in the next tick must not block later Home taps.
    local ui_manager = mods["ui/uimanager"]
    local stock_tick, ticks = ui_manager.nextTick, {}
    ui_manager.nextTick = function(_, fn) ticks[#ticks + 1] = fn end
    local closes = 0
    local reader = { document = {}, onClose = function() closes = closes + 1; error("close failed") end }
    chrome.goHome(reader)
    chrome.goHome(reader)
    assert(#ticks == 1, "a pending Home navigation ignores a second tap")
    local ok, err = pcall(ticks[1])
    assert(not ok and tostring(err):find("close failed") and closes == 1, "the close error propagates")
    chrome.goHome(reader)
    assert(#ticks == 2, "a failed close clears the pending Home navigation")
    ui_manager.nextTick = stock_tick
end
local function makeButton(icon, cb)
    return btn:new{icon=icon, bordersize=0, callback=cb}
end
local function barButton(icon, left)
    return headerBtn:new{icon=icon,width=px(40),height=px(40),padding=px(5),
        padding_right=left and px(80) or nil,padding_left=not left and px(80) or nil,padding_bottom=px(40)}
end
local function build(name, mirrored)
    local up = makeButton("chevron.up", function() return "parent" end)
    local manager = {}
    local bar = title:new{show_parent=manager,fullscreen=true,title="KOReader",subtitle="☆ Home",align="center",
        title_top_padding=px(6),button_padding=px(5),left_icon_size_ratio=1,right_icon_size_ratio=1,
        left_icon="home",right_icon="plus",left_icon_tap_callback=function()return "navigate home" end,
        left_icon_hold_callback=function()return "folders" end,
        right_icon_tap_callback=function() add_menus=add_menus+1 end}
    local inner = {w=screen:getWidth(), h=500, copy=function(self) return {w=self.w, h=self.h} end}
    return fc:new{name=name,path=home,ui=manager,custom_title_bar=bar, page_info=base:new{}, inner_dimen=inner,
        return_button=base:new{{width=px(5)},up}, page_info_spacer={width=px(32)},
        page_return_arrow=makeButton("back.top"), page_info_first_chev=makeButton(mirrored and "chevron.last" or "chevron.first"),
        page_info_last_chev=makeButton(mirrored and "chevron.first" or "chevron.last"),
        page_info_left_chev=makeButton(mirrored and "chevron.right" or "chevron.left"),
        page_info_right_chev=makeButton(mirrored and "chevron.left" or "chevron.right")}
end
-- Home uses the shared Status Bar (patches/kobo-status-bar.lua) in place of the title row.
local StatusBar = chrome.StatusBar
local BACK, BATTERY, WIFI, BLUETOOTH, CLOCK, SCREEN, ROTATION, SEARCH = 1, 2, 3, 4, 5, 6, 7, 8
local status_h, folder_h = StatusBar.height(), px(46)
assert(status_h == 117, "Home header is the 39-unit Status Bar height")
local function buffer(w, h) return mods["ffi/blitbuffer"].new(w, h) end
local function slotCenter(status, i)
    local r = status.slots[i].region
    return {x = status.dimen.x + r.x + math.floor(r.w / 2), y = status.dimen.y + math.floor(r.h / 2)}
end
local function tap(status, i) assert(status:onStatusTap(nil, {pos = slotCenter(status, i)})) end
local popup_actions, host_events, file_searches = {}, {}, 0
local suspected, folder_height_reported = {}, false
-- Record which popup each slot opens; keep the installed popups' radio status.
local popup_recorder = {
    status = chrome.StatusPopups.status,
    open = function(action, host, done) popup_actions[#popup_actions + 1] = {action = action, host = host, done = done} end,
}
for _,rtl in ipairs({false,true}) do
    mirror=rtl
    local menu=build("filemanager",rtl)
    local bar=menu.custom_title_bar
    menu.ui.handleEvent=function(_, e) host_events[#host_events+1]=e.name end
    menu.ui.filesearcher={onShowFileSearch=function() file_searches=file_searches+1 end}
    menu.page_return_arrow:hide()
    menu.page_info_left_chev:disable()
    local original_w,original_h = menu.return_button[2].dimen.w,menu.return_button[2].dimen.h
    local header_w=bar.left_button.dimen.w
    menu:updatePageInfo()
    local status=assert(bar._home_controls, "Home must mount the shared Status Bar")
    assert(getmetatable(status)==StatusBar and bar[#bar]==status)
    assert(status.width==bar.width and status.host==menu.ui and status.show_parent==menu.ui)
    assert(status.popups==chrome.StatusPopups and not status.reader)
    -- Home starts at the battery: the back slot exists only in the reader menu.
    assert(status.first_slot==BATTERY and not status.slots[BACK].icon)
    assert(status.back==bar._library_exit and status.back_hold==bar.left_icon_hold_callback)
    assert(bar:getHeight()==status_h and bar:getSize().h==status_h and bar:getSize().w==bar.width)
    visible=menu.ui; menu.ui.file_chooser=menu
    bar:paintTo(buffer(bar.width, status_h), 0, 0)
    assert(status.active and bar.dimen.h==status_h and status.dimen.h==status_h)
    -- Slot order: battery, Wi-Fi, Bluetooth | centered clock | screen, rotation, search.
    local s=status.slots
    -- The battery is one painted mark with the percentage inside: no icon file, no label beside it.
    local mark=s[BATTERY].icon
    assert(mark.look.label=="99" and mark.look.tone=="ink" and mark.look.style=="inside" and mark.look.contrast=="split")
    assert(not s[BATTERY].icon_name and not s[BATTERY].label)
    assert(s[WIFI].icon_name=="wifi-off" and s[BLUETOOTH].icon_name=="bluetooth-off")
    assert(s[CLOCK].label.text==clock and not s[CLOCK].icon)
    assert(s[SCREEN].icon_name=="fern-screen" and s[ROTATION].icon_name=="lock-open" and s[SEARCH].icon_name=="fern-search")
    assert(s[CLOCK].label.face.name=="noto/NotoSerif-Bold.ttf" and px(s[CLOCK].label.face.size)==51,
        "the clock uses a 51 px bold serif")
    assert(s[BATTERY].icon_size==54 and s[SEARCH].icon_size==59)
    assert(mark.height==s[BATTERY].icon_size and mark.width > mark.height and mark.width <= StatusBar.pixels(62),
        "the battery keeps the old icon-and-label width budget")
    local marks={s[BATTERY].icon_x, s[BATTERY].icon_x+mark.width, s[WIFI].icon_x, s[BLUETOOTH].icon_x, s[CLOCK].label_x,
        s[SCREEN].icon_x, s[ROTATION].icon_x, s[SEARCH].icon_x}
    for i=2,#marks do assert(marks[i-1] < marks[i], "status marks keep their order") end
    local function checkCenters()
        for i, inset in pairs({[BATTERY]=110,[WIFI]=266,[BLUETOOTH]=378,[SCREEN]=-378,[ROTATION]=-244,[SEARCH]=-110}) do
            local slot = s[i]
            local center = slot.icon_x + (slot.icon_ink.left + slot.icon_ink.right) / 2
            local expected = inset > 0 and inset or bar.width + inset
            assert(math.abs(center - expected) <= 1 and center >= slot.region.x and center < slot.region.x+slot.region.w)
        end
    end
    checkCenters()
    status.popups = { status = function() return {wifi="idle",bluetooth="idle"} end }
    status:refreshRadios(false)
    assert(s[WIFI].icon_name=="wifi-idle" and s[BLUETOOTH].icon_name=="bluetooth-idle")
    checkCenters()
    status.popups.status = function() return {wifi="connected",bluetooth="linked"} end
    status:refreshRadios(false)
    assert(s[WIFI].icon_name=="wifi" and s[BLUETOOTH].icon_name=="bluetooth")
    checkCenters()
    assert(math.abs(2*s[CLOCK].label_x + s[CLOCK].label:getSize().w - bar.width) <= 1, "clock is centered")
    -- Touch regions tile each side group; the clock region stays clear of both groups.
    assert(s[BATTERY].region.x==0 and s[SEARCH].region.x+s[SEARCH].region.w==bar.width)
    for _, pair in ipairs({{BATTERY, WIFI}, {WIFI, BLUETOOTH}, {SCREEN, ROTATION}, {ROTATION, SEARCH}}) do
        assert(s[pair[1]].region.x+s[pair[1]].region.w==s[pair[2]].region.x)
    end
    assert(s[BLUETOOTH].region.x+s[BLUETOOTH].region.w < s[CLOCK].region.x)
    assert(s[CLOCK].region.x+s[CLOCK].region.w < s[SCREEN].region.x)
    for i=BATTERY,SEARCH do assert(s[i].region.h==status_h-1 and s[i].region.w >= StatusBar.pixels(24)) end
    -- Each slot opens its own control.
    status.popups=popup_recorder
    tap(status, BATTERY); assert(host_events[#host_events]=="ShowBatteryStatistics")
    for _, pair in ipairs({{WIFI, "wifi"}, {BLUETOOTH, "bluetooth"}, {SCREEN, "screen"}}) do
        local n=#popup_actions; tap(status, pair[1])
        assert(#popup_actions==n+1 and popup_actions[n+1].action==pair[2] and popup_actions[n+1].host==menu.ui)
    end
    local n=#shown
    tap(status, CLOCK)
    assert(#shown==n and s[9].label.text=="date", "the clock shows the date in the bar")
    tap(status, 9)
    assert(not s[9].label, "tapping the date clears it")
    tap(status, ROTATION); assert(rotation_lock and s[ROTATION].icon_name=="lock")
    tap(status, ROTATION); assert(not rotation_lock and s[ROTATION].icon_name=="lock-open")
    n=file_searches; tap(status, SEARCH); assert(file_searches==n+1, "Search opens the file search without Storyteller")
    assert(status:onStatusHold(nil, {pos=slotCenter(status, BATTERY)}) and not status:onStatusHold(nil, {pos=slotCenter(status, SEARCH)}))
    assert(status.back_hold()=="folders")
    screen.night_mode=true; bar:paintTo(buffer(bar.width, status_h), 0, 0); assert(s[SCREEN].icon_name=="moon")
    screen.night_mode=nil; bar:paintTo(buffer(bar.width, status_h), 0, 0); assert(s[SCREEN].icon_name=="fern-screen")
    -- Folders keep the stock title row with Home and Add.
    menu.path=home.."/Sci-Fi"; bar:setSubTitle("☆ Old shortcut")
    assert(not bar._home_controls and not status.active and not next(queue), "leaving Home stops the Status Bar")
    assert(bar.title_widget.text=="Sci-Fi" and bar.left_button.icon=="lucide-fine/home" and bar.right_button.icon=="lucide-fine/add")
    -- tfont is KOReader's bold UI face; no synthesized bold is added on top.
    assert(bar.title_widget.face.name=="tfont" and bar.title_widget.face.size==22 and not bar.title_widget.bold)
    -- Suspected regression, reported at the end so the remaining checks still run: FileChooser:init
    -- still sizes the title padding for a cfont 17 line, but c276bfa made tfont 22 the title face.
    if bar:getHeight()~=folder_h and not folder_height_reported then
        folder_height_reported=true
        suspected[#suspected+1]=string.format("folder title bar is %d px, not the 46-unit %d px it had before c276bfa:"
            .." the title padding is computed for a cfont 17 line while the folder title uses tfont 22", bar:getHeight(), folder_h)
    end
    assert(bar.left_button.padding_left==px(16) and bar.right_button.padding_right==px(16))
    assert(bar.left_button.width==px(26) and bar.right_button.width==px(26) and bar.left_button.padding_top==px(10))
    assert(bar.left_button.dimen.w==header_w and bar.right_button.dimen.w==header_w)
    assert(bar.left_button.callback()=="navigate home" and bar.left_button.hold_callback()=="folders")
    menu.path=home.."/Home"; bar:setSubTitle("Home"); assert(bar.title_widget.text=="Home" and not bar._home_controls)
    assert(bar.title_widget.face.name=="tfont")
    menu.ui.selected_files={}
    bar:setRightIcon("check")
    assert(bar.right_button.icon=="lucide-fine/check" and bar.left_button.icon=="lucide-fine/home" and bar.left_button.callback()=="navigate home")
    menu.ui.selected_files=nil
    bar:setRightIcon("plus"); assert(bar.right_button.icon=="lucide-fine/add")
    menu.path=home.."/"; bar:setSubTitle("☆ Home")
    local again=assert(bar._home_controls, "returning Home remounts the Status Bar")
    assert(again~=status and bar:getHeight()==status_h)
    menu.ui.selected_files={}
    bar:setRightIcon("check"); assert(bar._home_controls==again, "selection keeps the Home Status Bar")
    menu.ui.selected_files=nil
    bar:setRightIcon("plus"); assert(bar._home_controls==again)
    assert(menu.return_button[2].dimen.w >= original_w and menu.return_button[2].dimen.h >= original_h)
    assert(menu.return_button[2].callback()=="parent" and menu.return_button[2].icon=="lucide-fine/arrow_upward")
    assert(menu.return_button[1].width + menu.return_button[2].padding_h == px(16))
    assert(menu.page_return_arrow.hidden and menu.page_return_arrow.label_widget.hide)
    assert(menu.page_info_first_chev.hidden and menu.page_info_last_chev.hidden)
    assert(menu.page_info_left_chev.hidden and menu.page_info_right_chev.hidden)
    assert(menu.page_info_right_chev:handleEvent({}) == false)
    local pad = menu.return_button[2].padding_h
    menu:updatePageInfo()
    assert(menu.return_button[2].padding_h==pad and menu.page_info_spacer.width==px(12))
    menu.return_button[2] = menu.page_return_arrow
    menu:updatePageInfo()
    assert(menu.return_button[2].icon=="lucide-fine/keyboard_return")
    again:stop()
end
mirror=false
assert(exits==0 and theme==0 and light_dialogs==0, "Home slots open popups, not the old Exit/theme/light events")
visible=nil
local other = build("collections", false)
other:updatePageInfo()
assert(other.custom_title_bar.left_button.icon=="home" and other.page_info_left_chev.icon=="chevron.left")
assert(calls==7)
local counter=build("filemanager", false)
counter.title_bar=counter.custom_title_bar
counter.title_bar.dimen.h=status_h-20
counter.page_info.getSize=function() return {w=100,h=75} end
counter.page_info_text={}
assert(counter:_recalculateDimen()==status_h)
assert(counter.title_bar.dimen.h==status_h,"reserve the full Home status bar before its first paint")
counter.path=home.."/Sub"
-- Folders above Home keep Home's footer (kobo-bottom-panel.lua), so they reserve its height.
assert(counter:_recalculateDimen()==status_h)
assert(counter.title_bar.dimen.h==counter.title_bar:getHeight())
counter.path=home
assert(counter:_recalculateDimen()==status_h)
assert(counter.title_bar.dimen.h==status_h,"restore the status bar measurement on returning Home")
counter.page_info_text={
    setText=function(self,t) self.text=t end,
    disableWithoutDimming=function(self) self.enabled=false end,
}
counter.item_table={1,2,3}
counter.page=2;counter.page_num=3
counter:updatePageInfo()
assert(counter.page_info_text.text=="2 of 3" and counter.page_info_text.enabled)
counter.page=1;counter.page_num=1
counter:updatePageInfo()
assert(counter.page_info_text.text=="" and not counter.page_info_text.enabled)
-- Above Home one page shows no count (the one pager: no "1 / 1").
counter.path=home.."/Sub"
pcall(counter.updatePageInfo,counter)
assert(counter.page_info_text.text=="","above Home a single page shows no count")
counter.path=home
counter:updatePageInfo()
counter.item_table={}
counter:updatePageInfo()
assert(counter.page_info_text.text=="No items")

-- Run the callback scheduled at patch load with the windows KOReader may open into.
-- The stub keeps the callback callable so each invocation can represent a fresh launch.
local callback = assert(startup)
startup = nil
visible = counter.ui
visible.file_chooser = counter
callback()
assert(full_refreshes == 1)
counter.path = home .. "/Sci-Fi"
counter:updatePageInfo()
assert(not startup and full_refreshes == 1, "navigation must not schedule another full refresh")
for _, window in ipairs({{}, {file_chooser=counter}, {file_chooser=other}, false}) do
    visible = window
    callback()
    assert(full_refreshes == 1, "a book, modal, other view or empty stack must not refresh")
end

-- Exercise the Status Bar battery, clock and visibility lifecycle with the stock groups.
local groups = stock("ui/widget/horizontalgroup")
mods.util.arrayReverse = function(g)
    for i=1,math.floor(#g/2) do local j=#g+1-i;g[i],g[j]=g[j],g[i] end
end
stock("ui/widget/overlapgroup")
stock("ui/widget/container/centercontainer")
-- Use the stock Button and HorizontalGroup for the Home footer as well.
do
    local panel = dofile(data .. "/patches/kobo-bottom-panel.lua")
    local jumps = 0
    local page = { hold_input = {}, onInput = function(self, input)
        assert(input == self.hold_input)
        jumps = jumps + 1
    end }
    for _, width in ipairs{1264, 1680} do
        local shelf = { { {} }, ui = {}, page_info_text = page, page = 1, page_num = 1,
            inner_dimen = { copy = function() return {w=width, h=1680} end } }
        local options = {at_home=true, browser=true, width=width, height=117,
            button=function(_, _, w) return base:new{width=w, height=117} end}
        local function middle()
            assert(panel.attach(shelf, options))
            return shelf._kobo_bottom_panel[1][2][1]
        end
        local one = middle()
        assert(one.text == "" and not one.callback, "one page has no count or tap")
        shelf.page, shelf.page_num = 4, 18
        local control = middle()
        local parts = control.label_container[1]
        assert(middle() == control and control.text == "4 of 18")
        assert(parts[1].text == "4" and parts[1].bold and parts[3].text == "of" and parts[5].text == "18")
        assert(parts[3].face.size < parts[1].face.size and parts[3].fgcolor == 85 and parts[5].fgcolor == 68)
        assert(control.dimen.w == 292 and control.dimen.h == 117, "page jump keeps its touch area")
        local ui, paints = mods["ui/uimanager"], {}
        ui.widgetRepaint = function(_, frame) paints[#paints + 1] = frame.invert end
        ui.forceRePaint, ui.yieldToEPDC = function() end, function() end
        control.frame.dimen = control.dimen
        control:onTapSelectButton()
        assert(#paints == 2 and paints[1] and not paints[2], "press and release invert the whole label")
        ui.widgetRepaint, ui.forceRePaint, ui.yieldToEPDC = nil, nil, nil
        shelf.page, shelf.page_num = 128, 342
        assert(middle().label_container[1][1].text == "128")
        options.at_home = false
        assert(middle().text == "128 / 342", "folders keep their separator")
        options.at_home = true
        shelf.page, shelf.page_num = 1, 1
        assert(middle().text == "")
        control.callback()
        shelf.ui.selected_files = {book=true}
        assert(middle().text == "1 selected")
    end
    assert(jumps == 2, "one jump per tap and none after filtering to a single page")
end
-- Use the stock groups' paint and measurement methods, capturing child positions.
function base:paintTo(_,x,y) self.last_x,self.last_y=x,y end
local main = build("filemanager",false)
local bar = main.custom_title_bar
main.ui.file_chooser=main
main:updatePageInfo()
local status=assert(bar._home_controls)
local slots=status.slots
local function tick()
    local callback=assert(next(queue))
    queue[callback]=nil
    callback()
end
-- tests/kobo-status-bar-battery.lua covers the mark's pixels, colors and settings.
local function battery(mode, text, bolt)
    local look=slots[BATTERY].icon.look
    return look.mode==mode and look.label==text and look.bolt==bolt
end
visible=main.ui
level=99
bar:paintTo(buffer(bar.width, status_h), 0, 0)
assert(battery("normal", "99") and next(queue), "a visible Home schedules the minute tick")
local n=#dirty
tick(); assert(#dirty==n, "an unchanged minute repaints nothing")
clock="19:43"; tick()
local last=dirty[#dirty]
assert(slots[CLOCK].label.text==clock and #dirty==n+1 and last[1]==main.ui and last[2]=="ui")
local clock_ink = slots[CLOCK].ink_region
assert(last[3].x==clock_ink.x and last[3].y==clock_ink.y and last[3].w==clock_ink.w and last[3].h==clock_ink.h
    and clock_ink.h < status_h-1, "a clock tick repaints only the clock ink")
level=98; tick(); last=dirty[#dirty]
assert(battery("normal", "98") and last[3].x==0 and last[3].w==slots[BATTERY].region.w and last[3].h==status_h-1,
    "a level change repaints only the battery region")
local wifi_x=slots[WIFI].icon_x
charging=true; status:onCharging(); assert(battery("charging", "98", "lead"))
assert(queue[status.charge_recheck], "a charge event rechecks the battery shortly after"); queue[status.charge_recheck]=nil
charging=false
for _,sample in ipairs({{0,"low"}, {1,"low"}, {14,"low"}, {15,"normal"}, {43,"normal"}, {99,"normal"}, {100,"normal"}}) do
    level=sample[1]; tick(); assert(battery(sample[2], tostring(level)))
    assert(slots[BATTERY].icon.look.fill==level/100, "the fill follows the real level")
end
assert(slots[WIFI].icon_x==wifi_x, "the battery width is fixed, so the radio marks do not move")
charging=true;charged=true;status:onCharging();assert(battery("charged", "100", "lead"))
queue[status.charge_recheck]=nil
charging=false;charged=false
level=nil; tick(); assert(battery("unknown", "?"))
visible={}; n=#dirty; tick(); assert(not next(queue) and #dirty==n and not status.active, "a hidden Home stops polling")
visible=main.ui; level=100
bar:paintTo(buffer(bar.width, status_h), 0, 0)
assert(status.active and battery("normal", "100") and next(queue))
status:onSuspend(); assert(not next(queue))
status:onResume(); assert(next(queue) and startup==status.radio_update, "wake reschedules and rereads the radios")
local resume=startup; startup=nil; resume()
main.path=home.."/Sub";bar:setSubTitle("")
assert(not bar._home_controls and not next(queue) and not status.active)
main.path=home;bar:setSubTitle("");assert(bar._home_controls and bar._home_controls~=status)
assert(not other.custom_title_bar._home_controls)
local old_controls=bar._home_controls
main:init();main:updatePageInfo()
assert(bar._home_controls~=old_controls and bar._home_controls and bar._material_library==bar.right_button)
assert(bar:getHeight()==status_h and bar.title_face.name=="tfont" and bar.title_face.size==22)
bar._home_controls:stop()

print("Verified Home Status Bar slots, heights, faces, battery and clock lifecycle, startup refresh, folder title row, footer, Up, current selection, hit bounds, dim/hidden states, repeated updates and non-library scope.")


-- Check Storyteller Home: the shared Status Bar search, rotation and the bottom panel controls.
stock("ui/widget/container/bottomcontainer")
local refreshes, searches, cloud_toggles, sorts = 0, 0, 0, 0
local controller, server_visible, search
controller = {
    refresh = function(self, force)
        assert(self == controller and force == true)
        refreshes = refreshes + 1
    end,
    toggleSearch = function(self)
        assert(self == controller)
        searches = searches + 1
        self.search_open = not self.search_open
    end,
    attachSearch = function(self, _, w, h)
        assert(self == controller and w > 0 and h > 0)
        if not self.search_open then return end
        search = search or base:new{dimen = {w = w, h = h}}
        assert(search.dimen.w == w and search.dimen.h == h)
        return search
    end,
    toggleServerBooks = function(self)
        assert(self == controller)
        cloud_toggles = cloud_toggles + 1
        server_visible = not server_visible
    end,
    showSortMenu = function(self)
        assert(self == controller)
        sorts = sorts + 1
    end,
    serverBooksVisible = function(self)
        assert(self == controller)
        return server_visible
    end,
    catalogStatus = function() return "ok" end,
}
local function findIcons(widget, found)
    found = found or {}
    if type(widget) ~= "table" then return found end
    if widget.icon and widget.callback then found[widget.icon] = widget end
    for _, child in ipairs(widget) do findIcons(child, found) end
    return found
end
-- Exercise the full Search mask with the stock blitter, including its
-- pure Lua path when native acceleration is unavailable.
package.path = reader .. "/?.lua;" .. package.path
mods["ffi/util"].idiv = function(a,b) return math.floor(a/b) end
local BB = dofile(reader .. "/ffi/blitbuffer.lua")
local flushes_before = flushes
for _, width in ipairs({1264, 1680}) do
    screen.getWidth = function() return width end
    screen.getHeight = function() return width == 1264 and 1680 or 1264 end
    local bar_h = StatusBar.height()
    assert(bar_h == 117, "rotation keeps the status bar height")
    for _, rtl in ipairs({false, true}) do
        mirror = rtl
        server_visible, search, controller.search_open = true, nil, nil
        local shelf = build("filemanager", rtl)
        local shelf_bar = shelf.custom_title_bar
        local content = base:new{}
        shelf[1] = base:new{content}
        shelf.inner_dimen = {w = width, h = 500, copy = function(self) return {w = self.w, h = self.h} end}
        shelf.ui.file_chooser = shelf
        shelf.page, shelf.page_num = 1, 1
        visible = shelf.ui
        shelf:updatePageInfo()
        local status_bar = assert(shelf_bar._home_controls)
        assert(shelf._library_bottom_active and shelf._kobo_bottom_panel and not shelf._library_footer,
            "the Home footer is the shared bottom panel")
        assert(not findIcons(shelf._kobo_bottom_panel)["lucide-fine/refresh-cw"])
        shelf._storyteller_home = controller
        shelf:updatePageInfo()
        assert(shelf_bar._home_controls == status_bar, "Storyteller keeps the same Home Status Bar")
        local strips = 0
        mods.kobo_home_background = {paintStrip = function(bb,x,y,w,h,bottom)
            assert(x==0 and y==0 and w==width and h==bar_h and bottom==false)
            strips = strips + 1
            bb:fill(BB.Color8(174))
            return true
        end}
        shelf_bar:paintTo(buffer(width, bar_h), 0, 0)
        assert(strips==1)
        assert(status_bar.width == width and status_bar.slots[SEARCH].region.x + status_bar.slots[SEARCH].region.w == width)
        -- Rotation lives in the Status Bar.
        tap(status_bar, ROTATION)
        assert(rotation_lock and status_bar.slots[ROTATION].icon_name == "lock")
        tap(status_bar, ROTATION)
        assert(not rotation_lock and status_bar.slots[ROTATION].icon_name == "lock-open")
        -- Search opens the Storyteller field over the full Status Bar.
        tap(status_bar, SEARCH)
        local overlay = assert(shelf._library_search_overlay)
        assert(controller.search_open and overlay[1] == search and content[#content] == overlay)
        assert(search.dimen.w == width and search.dimen.h == bar_h)
        assert(overlay.dimen.w == width and overlay.dimen.h == bar_h)
        local mock = mods["ffi/blitbuffer"]
        local new, white, black = mock.new, mock.COLOR_WHITE, mock.COLOR_BLACK
        mock.new, mock.COLOR_WHITE, mock.COLOR_BLACK = BB.new, BB.COLOR_WHITE, BB.COLOR_BLACK
        function search:paintTo(bb,x,y)
            self.last_x,self.last_y=x,y
            bb:fill(BB.COLOR_WHITE)
            bb:paintRect(10,12,40,18,BB.COLOR_BLACK)
        end
        local search_bar = BB.new(width, bar_h, rtl and BB.TYPE_BB8 or BB.TYPE_BBRGB32)
        overlay:paintTo(search_bar, 0, 0)
        assert(strips==2 and search_bar:getPixel(10,12):getColor8().a==0)
        assert(search_bar:getPixel(width-1,bar_h-1):getColor8().a==174, "Search leaves the paper visible")
        local mask = assert(overlay.mask)
        overlay:paintTo(search_bar, 0, 0)
        assert(mask == overlay.mask, "typing reuses the mask")
        search_bar:free()
        mock.new, mock.COLOR_WHITE, mock.COLOR_BLACK = new, white, black
        mods.kobo_home_background = nil
        assert(search.last_x == 0 and search.last_y == 0)
        shelf:updatePageInfo()
        assert(shelf._library_search_overlay == overlay, "repeated updates keep the open search")
        tap(status_bar, SEARCH)
        assert(not controller.search_open)
        shelf:updatePageInfo()
        assert(not shelf._library_search_overlay and content[#content] ~= overlay and not overlay.mask)
        -- Sort, cloud and Sync sit in the bottom panel.
        local footer = findIcons(shelf._kobo_bottom_panel)
        local sort, cloud = footer["lucide-fine/arrow-down-wide-narrow"], footer["lucide-fine/cloud"]
        assert(sort and cloud and footer["lucide-fine/refresh-cw"] and footer["lucide-fine/more"])
        -- Measure the actual icon buttons with stock group layout in both directions.
        local panel = shelf._kobo_bottom_panel[1]
        for i, insets in pairs({[1]={110,244}, [3]={378,244,110}}) do
            local group = setmetatable(panel[i], groups)
            local w = group:getSize().w
            local x = ((i==1) ~= rtl) and 0 or width-w
            group:paintTo(buffer(width,bar_h), x, 0)
            local n = 0
            for _,button in ipairs(group) do
                if button.icon then
                    n = n + 1
                    local center = button.last_x + (rtl and button.padding_right or button.padding_left) + button.width/2
                    local inset = insets[n]
                    assert(math.abs(center - (x==0 and inset or width-inset))<=1, button.icon)
                    assert(button.width == 59 and button.height == 59, button.icon)
                    assert(button.dimen.w>=StatusBar.pixels(39) and button.dimen.h==bar_h and button.image.alpha)
                    assert(button.last_x >= x and button.last_x + button.dimen.w <= x+w)
                end
            end
            assert(n==#insets and w < (width-292)/2, "buttons stay clear of the page count")
        end
        sort.callback()
        cloud.callback()
        assert(not server_visible)
        shelf:updatePageInfo()
        assert(cloud.icon == "lucide-fine/cloud-off")
        shelf.ui.selected_files = {}
        shelf:updatePageInfo()
        assert(shelf_bar._home_controls == status_bar and shelf._kobo_bottom_panel.selecting)
        assert(not findIcons(shelf._kobo_bottom_panel)["lucide-fine/cloud-off"])
        shelf.ui.selected_files = nil
        shelf:updatePageInfo()
        assert(shelf_bar._home_controls == status_bar and not shelf._kobo_bottom_panel.selecting)
        shelf.path = home .. "/Sub"
        shelf_bar:setSubTitle("")
        assert(not shelf_bar._home_controls, "folders above Home keep the folder title bar")
        -- Folders above Home keep Home's footer: Up and the page count; More, Sort, Cloud and Sync stay Home's.
        local above = shelf._kobo_bottom_panel
        assert(above and shelf._library_bottom_active and not above.at_home and not above.controller)
        local above_icons = findIcons(above)
        assert(above_icons["lucide-fine/arrow_upward"] and not above_icons["lucide-fine/more"]
            and not above_icons["lucide-fine/refresh-cw"] and not above_icons["lucide-fine/cloud"]
            and not above_icons["lucide-fine/cloud-off"] and not above_icons["lucide-fine/arrow-down-wide-narrow"])
        local selected = {[shelf.path .. "/Sample.epub"] = true}
        shelf.ui.selected_files = selected
        shelf:updatePageInfo()
        assert(not findIcons(shelf._kobo_bottom_panel)["lucide-fine/arrow_upward"],
            "selection uses the visible parent row")
        hide_parent = true
        shelf.onFolderUp = function(self)
            assert(self.ui.selected_files == selected, "going up preserves selection")
            self.path = home
        end
        shelf:updatePageInfo()
        local up = assert(findIcons(shelf._kobo_bottom_panel)["lucide-fine/arrow_upward"],
            "selected files do not hide Up when the parent row is off")
        up.callback()
        assert(shelf.path == home and shelf.ui.selected_files == selected)
        hide_parent = false
        assert(not status_bar.active and not next(queue))
    end
end
mirror = false
assert(flushes - flushes_before == 8)
assert(refreshes == 0 and searches == 4 and cloud_toggles == 4 and sorts == 4)
print("Verified Storyteller Status Bar search overlay and rotation, bottom panel sort, cloud and Sync, selection, Home-only shortcuts and the footer above Home.")
assert(#suspected==0, "suspected regressions:\n- "..table.concat(suspected, "\n- "))
