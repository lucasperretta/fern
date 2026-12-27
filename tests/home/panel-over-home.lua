-- run-host:
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg icons/lucide-fine/*.svg
-- covers: patches/*.lua patches/storyteller-home/*.lua settings/filemanager_menu_order.lua
-- covers: settings/reader_menu_order.lua
-- covers: assets/home-backgrounds/shelf-mono-ledge.png
-- tier: everyday
-- The panel paints what it changes and leaves what lies under it: Home or a page of a book is not painted again
-- when the panel opens or goes through Settings. Each picture is the one a paint of every window gives. A step
-- through Settings is one update of the panel without a flash, and its area holds every pixel that changed.
-- Whatever may look different under the panel is painted.
-- Room for every compiled loop. LuaJIT otherwise runs out at times, starts over and takes up to four times as long.
require("jit.opt").start("maxtrace=8000", "sizemcode=128", "maxmcode=65536")
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ ui = "stock" })
local ffi, BB = require("ffi"), require("ffi/blitbuffer")
local H = T.use("bars")
local home, manager, screen = H.home, k.ui.manager, k.screen
for _, name in ipairs({ "document/credocument", "ui/data/ocr" }) do
    T.module(name, setmetatable({}, { __index = function() return function() return {} end end }))
end
local Widgets = T.use("widgets")
T.module("ui/widget/imagewidget", Widgets.IconWidget)
local icon = Widgets.IconWidget.init
function Widgets.IconWidget:init() self.icon = self.icon or self.file; return icon(self) end
local FileManagerMenu = require("apps/filemanager/filemanagermenu")
for _, name in ipairs({ "onSetDimensions", "onTapShowMenu", "onSwipeShowMenu", "initGesListener" }) do FileManagerMenu[name] = function() end end
H.start()
T.patch("2-kobo-menu-panel")
Widgets.TextWidget.use_xtext = false -- the panel's titles
local api, Theme = package.loaded.kobo_menu_panel, package.loaded.kobo_theme

-- What reaches the screen, with its dithering.
local updates = {}
for _, mode in ipairs({ "UI", "Partial", "FlashUI", "Full", "Fast" }) do
    screen["refresh" .. mode .. "Imp"] = function(_, x, y, w, h, dither)
        updates[#updates + 1] = ("%s %d,%d %dx%d%s"):format(mode, x, y, w, h, dither and " dithered" or "")
    end
end

-- A native menu with every item of the host's menu orders.
local function tree(host)
    local rows, seen = {}, {}
    local prefix = host == "home" and "filemanager" or "reader"
    for _, order in ipairs({ dofile(T.repo .. "/settings/" .. prefix .. "_menu_order.lua"),
            require("ui/elements/" .. prefix .. "_menu_order") }) do
        for _, list in pairs(order) do
            for _, id in ipairs(type(list) == "table" and list or {}) do
                if type(id) == "string" and not id:match("^%-") and not seen[id] then
                    seen[id] = true
                    rows[#rows + 1] = { id = id, text = id, callback = function() end }
                end
            end
        end
    end
    table.sort(rows, function(a, b) return a.id < b.id end)
    return { tab_item_table = { rows } }
end

local host, ui, panel, below -- below counts the paints of the window under the panel
local function watch(window)
    below = 0
    local paint = window.paintTo
    function window:paintTo(...) below = below + 1; return paint(self, ...) end
    return function() window.paintTo = paint end
end
local function frame() updates, below = {}, 0; manager:_repaint(); return table.concat(updates, "; ") end
local function open(tab)
    api.show(host, ui, ui.test_menu)
    panel = assert(ui._kobo_panel, "the panel opens")
    if tab and panel.cur_tab ~= tab then
        panel:switchMenuTab(tab); panel:closeMenu(); frame()
        api.show(host, ui, ui.test_menu)
        panel = ui._kobo_panel
    end
end
local function picture()
    local size = screen.bb.stride * screen.bb.h -- as stored: all of it, also sideways
    local copy = ffi.new("uint8_t[?]", size)
    ffi.copy(copy, screen.bb.data, size)
    return copy
end
local function shows(copy) return ffi.C.memcmp(copy, screen.bb.data, ffi.sizeof(copy)) == 0 end
-- The picture on screen is the one that painting every window gives. Returns how often the window below was painted.
local function whole(what)
    local shown, painted = picture(), below
    manager:setDirty("all", "ui")
    manager:_repaint()
    check(shows(shown), what .. ": the same picture")
    return painted
end
local function tabOf(key)
    for i, tab in ipairs(panel.tab_item_table) do if tab.kobo_key == key then return i end end
end
local function row(wanted)
    for _, item in ipairs(panel.item_table) do if wanted(item) then return item end end
end
local function page(item) return item.sub_item_table_func ~= nil or item.sub_item_table ~= nil end
local function touch(ges, item)
    for _, widget in ipairs(panel.widgets) do
        if widget.item == item then
            local d = widget.dimen
            manager:sendEvent(require("ui/event"):new("Gesture", { ges = ges, time = 0,
                pos = require("ui/geometry"):new{ x = d.x + 20, y = d.y + 10, w = 0, h = 0 } }))
            return
        end
    end
    error("the row is not on this page")
end

-- The first line of the buffer that changed since `before` outside the area of the last update, or nil.
local function missed(before)
    local x, y, w, h = updates[#updates]:match("(%d+),(%d+) (%d+)x(%d+)")
    local bb, stride = screen.bb, tonumber(screen.bb.stride)
    x, y, w, h = bb:getPhysicalRect(tonumber(x), tonumber(y), tonumber(w), tonumber(h)) -- as stored, also sideways
    local pixel = stride / bb.w
    local now = ffi.cast("uint8_t*", bb.data)
    for line = 0, bb.h - 1 do
        local inside = line >= y and line < y + h
        local parts = inside and { { 0, x * pixel }, { (x + w) * pixel, stride } } or { { 0, stride } }
        for _, part in ipairs(parts) do
            local from, size = line * stride + part[1], part[2] - part[1]
            if size > 0 and ffi.C.memcmp(before + from, now + from, size) ~= 0 then return line end
        end
    end
end

-- Whatever may look different below is painted with the next step, once. Settings is taller than the first
-- category, so a step into it has no other reason to paint below.
local function changes(what, step, settings)
    local function into() panel:switchMenuTab(settings) end
    local function out() panel:switchMenuTab(1) end
    local function changed(name, act)
        act()
        step("into Settings after " .. name, into, "changed")
        step("out again", out)
        step("into Settings again", into)
        step("and out", out)
    end
    out(); frame()
    for ges, name in pairs({ tap = "a row that acts", hold = "a held row" }) do
        changed(name, function()
            local acted
            local function act() acted = true end
            local item = { text = "Act", keep_menu_open = true, callback = act, hold_callback = act }
            table.insert(panel.item_table, 1, item)
            panel:updateItems(1); frame()
            panel.may_change_below = nil -- only the tap or the hold counts
            touch(ges, item)
            check(acted, name .. " does its work")
            table.remove(panel.item_table, 1)
        end)
    end
    changed("a page built again in place", function() panel:refreshSoon(); k.ui.tick(); frame() end)
    local surfaces = Theme.get("surfaces")
    changed("other colors of the rail", function() Theme.set("surfaces", not surfaces) end)
    changed("the first colors", function() Theme.set("surfaces", surfaces) end)
    local over = Widgets.class{ toast = true, paintTo = function() end }:new{}
    manager:show(over); frame()
    step("into Settings under another window", into, "covered") -- it may be see-through
    manager:close(over); out(); frame()
    step("into Settings with that window gone", into)
end

local moved = 0 -- how far the stripes of the window below have moved: a change that asks for no refresh

-- Steps between two deeper pages, which are of one kind. The page above is the shorter one.
local function deeper(step, settings)
    local acted
    local function eight()
        local rows = {}
        for i = 1, 8 do rows[i] = { text = "Row " .. i, keep_menu_open = true, callback = function() acted = true end } end
        return rows
    end
    local rows = eight()
    local list = { text = "A list", sub_item_table = rows }
    local function into() panel:onMenuSelect(list) end
    local function back() panel:backToUpperMenu() end
    local function act()
        acted = false
        touch("tap", rows[1])
        frame()
        check(acted, "the row does its work")
    end
    for _, place in ipairs({ { "Settings", settings }, { "another category", 1 }, { "Narration settings", 1, "audiobook" } }) do
        local where = " in " .. place[1]
        panel:switchMenuTab(place[2]); frame()
        panel:onMenuSelect({ id = place[3], text = "A page", sub_item_table = { list } }); frame()
        panel.may_change_below = nil -- only the row counts
        step("one page deeper" .. where, into)
        step("back to the shorter page" .. where, back)
        step("deeper again" .. where, into)
        act()
        moved = 25 - moved
        step("back after a row that acted" .. where, back, "changed")
        step("deeper once that is settled" .. where, into)
        step("and back" .. where, back)
        step("deeper once more" .. where, into)
        act()
        step("fewer rows in place" .. where, function()
            for _ = 1, 4 do table.remove(rows) end
            panel:updateItems(1)
        end, "changed")
        act()
        step("to a taller page after a row that acted" .. where, function()
            panel:onMenuSelect({ text = "Another list", sub_item_table = eight() })
        end)
        step("back from it" .. where, back, "changed")
        rows = eight()
        list.sub_item_table = rows
        back(); frame()
        back(); frame()
    end
    panel.may_change_below, moved = nil, 0
    manager:setDirty("all", "ui"); frame()
end

-- Opening, every step through Settings, and the pages with a full refresh of their own. `dither` is the hint of
-- the window below.
local function steps(what, dither, thorough)
    local full = ("Full 0,0 %dx%d%s"):format(screen:getWidth(), screen:getHeight(), dither)
    open(1)
    check(panel.cur_tab == 1 and frame() == ("FlashUI 0,0 %dx%d%s"):format(screen:getWidth(), panel.top + panel.dimen.h, dither),
        what .. ": opening is one flashing update of the bar and the panel: " .. table.concat(updates, "; "))
    eq(whole(what .. ", opened"), 0, what .. ": opening paints nothing below")
    local settings = assert(tabOf("settings"))
    -- below: the step has to paint what lies below, which may have "changed" or lies under a window over the panel
    -- ("covered"). own: a page with a full refresh of its own.
    local function step(name, act, below_, own)
        local before, old = picture(), panel.dimen.h
        act()
        local shorter = panel.dimen.h < old
        local due = (below_ or shorter) and 1 or 0
        local area = below_ == "changed" and ("0,0 %dx%d"):format(screen:getWidth(), screen:getHeight())
            or ("0,%d %dx%d"):format(panel.top, screen:getWidth(), math.max(old, panel.dimen.h))
        eq(frame(), own and full or "UI " .. area .. (due == 1 and dither or ""),
            what .. ", " .. name .. (own and ": one full refresh" or ": one update without a flash"))
        eq(missed(before), nil, what .. ", " .. name .. ": it covers all that changed")
        eq(whole(what .. ", " .. name), due, what .. ", " .. name .. ": paints of the window below")
    end
    local function back() panel:backToUpperMenu() end
    local function out() panel:switchMenuTab(1) end
    local function narration() -- Narration settings; Audio in Home's Settings is the same native item
        panel:onMenuSelect({ id = "audiobook", text = "Narration settings", sub_item_table = { { text = "One" } } })
    end
    step("into Settings", function() panel:switchMenuTab(settings) end)
    local first = assert(row(page))
    step("into a page", function() touch("tap", first) end)
    step("back", back)
    step("into Audio", narration)
    step("back from Audio", back)
    step("into About Fern from Settings", function() panel:openAbout() end, nil, true)
    step("back to Settings", function() panel:onBack() end, nil, true)
    step("out of Settings", out)
    step("into About Fern", function() panel:openAbout() end, nil, true)
    step("back from About Fern", function() panel:onBack() end, nil, true)
    step("into Narration settings", narration, nil, true)
    step("back from Narration settings", back, nil, true)
    panel:switchMenuTab(settings); frame()
    panel:closeMenu()
    eq(frame(), full, what .. ": closing on Settings is one full refresh")
    check(below > 0, what .. ": and paints what lies below")
    api.show(host, ui, ui.test_menu)
    panel = ui._kobo_panel
    eq(panel.cur_tab, 1, "the panel opens on its first category, not on its last")
    eq(frame(), ("FlashUI 0,0 %dx%d%s"):format(screen:getWidth(), panel.top + panel.dimen.h, dither),
        what .. ": opening after Settings is one update")
    eq(whole(what .. ", opened again"), 0, what .. ": and paints nothing below")

    local over = Widgets.class{ toast = true, paintTo = function() end }:new{}
    panel:closeMenu(); manager:show(over); frame()
    api.show(host, ui, ui.test_menu)
    panel = ui._kobo_panel
    eq(frame(), ("FlashUI 0,0 %dx%d%s"):format(screen:getWidth(), panel.top + panel.dimen.h, dither),
        what .. ": opening under another window is the same update")
    -- In a book the first category is painted whole here, as it always was on that category.
    eq(whole(what .. ", opened under another window"), host == "home" and 1 or 0, what .. ": paints of the window below")
    panel:switchMenuTab(settings)
    manager:close(over); frame()

    deeper(step, settings)
    if thorough then changes(what, step, settings) end
    panel:closeMenu()
    frame()
    check(below > 0, what .. ": closing paints what lies below")
end

local function stripes(_, bb, _, top)
    local width = bb:getWidth()
    for y = top, bb:getHeight() - 200, 50 do bb:paintRect(80 + moved, y, width - 160 - y % 300, 20, BB.COLOR_BLACK) end
end

-- Each mode and each orientation once: neither changes what the other does.
local function scenes(run)
    for _, other in ipairs({ false, true }) do
        if screen.night_mode ~= other then screen:toggleNightMode() end
        Theme.invalidate()
        if host == "home" then
            home.rotate(other)
            home.chooser().item_group.paintTo = stripes -- the covers' pixels take long and matter little here
        else screen:setRotationMode(other and 1 or 0) end
        home.paint()
        run(other and "Night, landscape" or "Light, portrait")
    end
end

-- ── Home ────────────────────────────────────────────────────────────────
host = "home"
scenes(function(what)
    ui = home.manager.instance
    ui.test_menu = tree("home")
    ui.menu = { ui = ui }
    ui.dithered = true
    local before = picture()
    local restore = watch(ui)
    steps("Home, " .. what, " dithered", what == "Light, portrait")

    open(1); panel:closeMenu(); frame() -- the next opening is on this category, in one go
    -- A change of Home that waits for a paint shows with the opening.
    manager:setDirty(ui, "ui", H.status().dimen)
    open(1)
    frame()
    eq(whole(what .. ", with a change"), 1, "a Home that waits for a paint gets it with the opening")
    -- One that comes while the panel is open shows at once.
    manager:setDirty(ui, "ui", H.status().dimen)
    frame()
    eq(whole(what .. ", a late change"), 1, "and so does one behind the open panel")
    panel:closeMenu(); frame()

    -- A mark of the status bar that changed since Home's last paint shows with the opening, and asks for no
    -- other paint of Home.
    open(1)
    local usual = frame()
    panel:closeMenu(); frame()
    local function mark(name, change)
        change()
        open(1)
        eq(frame(), usual, what .. ", " .. name .. ": the opening is the usual update")
        eq(below, 0, what .. ", " .. name .. ": and paints nothing below")
        eq(frame(), "", what .. ", " .. name .. ": no update follows")
        whole(what .. ", " .. name)
        panel:closeMenu(); frame()
    end
    mark("a locked rotation", function() G_reader_settings:saveSetting("input_lock_gsensor", true) end)
    mark("a free rotation", function() G_reader_settings:delSetting("input_lock_gsensor") end)
    mark("another Bluetooth manager", function()
        ui.audiobook = { bt_manager = { restoreReadAlongBluetooth = function() end, clearAudioDeviceCache = function() end } }
        H.radios.bluetooth = "ready"
    end)
    mark("no Bluetooth manager", function() ui.audiobook, H.radios.bluetooth = nil, "off" end)
    -- A paint Home still waits for when the bar is painted stays due.
    open(1)
    manager:setDirty(ui)
    panel.show_parent:paintTo(screen.bb, 0, 0)
    frame()
    eq(below, 1, what .. ": the bar's paint leaves Home's own request")
    panel:closeMenu(); frame()

    -- A window between Home and the panel: both are painted, as ever.
    local between = Widgets.class{ paintTo = function() end }:new{}
    manager:show(between); frame()
    open(1)
    frame()
    eq(whole(what .. ", a window between"), 1, "a window between Home and the panel: Home is painted")
    panel:closeMenu()
    manager:close(between)
    -- So is a Home with the Search field over its status bar.
    ui.file_chooser._library_search_overlay = {}
    check(H.chrome.homeStatusBar(ui) == nil, "the Search field covers the status bar")
    open(1)
    frame()
    eq(below, 1, "Search on Home: Home is painted")
    ui.file_chooser._library_search_overlay = nil
    panel:closeMenu(); frame()
    check(shows(before), what .. ": Home is back as it was")
    restore()
end)

do -- A Home without covers is not dithered. A folder gets its paint when it is uncovered and with About Fern.
    home.rotate(false)
    ui = home.manager.instance
    ui.test_menu, ui.menu = tree("home"), { ui = ui }
    home.paint()
    ui.dithered = nil
    ui.file_chooser._has_cover_images = nil
    open(1)
    check(not frame():find("dithered"), "a Home without covers opens the panel without dithering")
    panel:closeMenu()
    home.show("/library/Sea")
    home.paint()
    local restore = watch(ui)
    open(1); frame()
    local more = tabOf("more") -- taller than Home, which is as tall as Settings
    panel:switchMenuTab(more)
    eq(frame(), ("UI 0,%d %dx%d"):format(panel.top, screen:getWidth(), panel.dimen.h), "in a folder More does not flash")
    eq(whole("a folder, into More"), 0, "and the folder is not painted")
    local tall = panel.dimen.h
    panel:switchMenuTab(1)
    eq(frame():match("^UI 0,%d+ %d+x%d+"), ("UI 0,%d %dx%d"):format(panel.top, screen:getWidth(), tall), "nor on the way out")
    eq(whole("a folder, out of More"), 1, "the folder is painted where the panel uncovers it")
    panel:openAbout(); frame()
    eq(below, 1, "a folder is painted when About Fern opens")
    panel:closeMenu(); frame()
    restore()
    home.show("/library")
end

-- ── A book ──────────────────────────────────────────────────────────────
host = "reader"
manager:close(home.manager.instance)
local Configurable, options = require("configurable"), require("ui/data/creoptions")
scenes(function(what)
    local configurable = Configurable:new()
    configurable:loadDefaults(options)
    ui = Widgets.class{ name = "ReaderUI", covers_fullscreen = true }:new{ config = { options = options },
        document = { configurable = configurable, file = "/book.epub", info = {}, getEmbeddedFontList = function() return {} end } }
    function ui.paintTo(_, bb)
        bb:fill(BB.COLOR_WHITE)
        stripes(nil, bb, nil, 100)
    end
    ui.test_menu = tree("reader")
    manager:show(ui, "full")
    frame()
    local restore = watch(ui)
    steps("A book, " .. what, "", what == "Light, portrait")
    restore()
    manager:close(ui)
    frame()
end)
T.finish()
