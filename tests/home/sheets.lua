-- run-host:
-- covers: patches/2-kobo-home-sheets.lua patches/FernHardcover.lua patches/FernHardcoverCover.lua
-- covers: patches/FernScrollBar.lua patches/KoboPopup.lua patches/KoboPressFeedback.lua patches/KoboTheme.lua
-- covers: patches/KoboThemeLoad.lua patches/kobo-menu-icons/green/check.svg
-- covers: patches/kobo-menu-icons/green/folder.svg patches/kobo-menu-icons/green/sort.svg
-- covers: patches/kobo-menu-icons/ink/x.svg patches/kobo-menu-icons/muted/arrow.svg
-- tier: everyday
-- What every Home sheet shares: the cover in its heading, closing with a tap outside, a row that acts while the
-- sheet stays open, and closing together with Home. And the shortest of them, Sort books.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ ui = "stock", settings = { kobo_theme_intensity = "medium" } })
local S = T.use("sheets")
local Sheets, Sheet, UIManager = S.Sheets, S.Sheets.Sheet, k.ui.manager
local Event, Geom = require("ui/event"), require("ui/geometry")

do -- A wide cover fits the heading's slot, with Hardcover on or off, on a sheet and on the plain popup.
    T.module("ui/widget/imagewidget", T.use("widgets").class{ getSize = function(self) return { w = self.width, h = self.height } end })
    local source = { getWidth = function() return 90 end, getHeight = function() return 45 end }
    local Popup = T.patch("KoboPopup")
    local function slot(class, name)
        local window = class:new{ title = "Example book", header_book = true, header_cover = source,
            build = function(p) p:action("More actions", name == "popup" and "book-action-more" or nil, function() end) end }
        return window.frame[1][1][2], window
    end
    for name, class in pairs({ sheet = Sheet, popup = Popup }) do
        k.settings.library_hardcover = true
        local found, window = slot(class, name)
        local w, h = window:u(name == "sheet" and 31 or 44), window:u(name == "sheet" and 47 or 60)
        local cover = found[1]
        check(cover.dimen.w == w and cover.dimen.h == h and cover[1].image == source, name .. ": the cover fills its slot")
        check(cover[1].width + cover.depth <= w and cover[1].height + cover.rise <= h, name .. ": with the binding inside it")
        check(math.abs(cover[1].width - 2 * cover[1].height) <= 1, name .. ": and keeps its shape")
        k.settings.library_hardcover = false
        found = slot(class, name)
        check(found.dimen.w == w and found.dimen.h == h and found[1].image == source,
            name .. ": without Hardcover, the flat cover in the same slot")
    end
    k.settings.library_hardcover = nil
end

do -- Sort books.
    local mode, applied = "title_desc", {}
    local home = { sort_modes = { { "last_read", "Last read" }, { "title_asc", "Title A–Z" }, { "title_desc", "Title Z–A" },
        { "author", "Author A–Z" }, { "series", "Series order" }, { "recently_added", "Recently added" } } }
    function home:sortMode() return mode end
    function home:setSortMode(new) applied[#applied + 1] = new end
    local checks, icon = {}, Sheet.icon
    function Sheet:icon(name, size, tone)
        if name == "check" then checks[#checks + 1] = tostring(tone) .. "@" .. size end
        return icon(self, name, size, tone)
    end
    local sheet = Sheets.showSort(home)
    Sheet.icon = icon
    check(#checks > 0, "the chosen order has a check")
    for _, drawn in ipairs(checks) do eq(drawn, "check@18", "in the panel's tone and size") end
    eq(S.labels(), "Last read | Recently added | Title A–Z | Title Z–A | Author A–Z | Series order", "the six orders")
    check(sheet.title == "Sort books" and S.top() == sheet, "under their heading")
    local bounds, size = sheet:bounds(), sheet.frame:getSize()
    check(bounds.w == size.w and bounds.h == size.h + sheet:u(2), "a sheet's area includes its shadow")
    eq(sheet.colors.shadow and sheet.colors.shadow.a, math.floor(0.299 * 0xC9 + 0.587 * 0xCB + 0.114 * 0xC2 + 0.5),
        "which has the reader sheets' color")
    for _, row in ipairs(S.rows()) do
        check((row.checked == true) == (row.label == "Title Z–A") and not row.arrow, row.label .. ": checked only when chosen")
    end
    S.tap("Author A–Z")
    check(#applied == 1 and applied[1] == "author" and S.top() == nil and home.sort_sheet == nil, "a tap applies it and closes the sheet")
    eq(#UIManager._task_queue, 0, "nothing is left to do later")
end

local function open(build)
    local sheet = Sheet:new{ title = "A sheet", build = build or function(p) p:action("Row", nil, function() end) end }
    UIManager:show(sheet)
    UIManager:_repaint()
    return sheet
end
do -- A tap outside closes a sheet, a tap inside does not.
    local sheet = open()
    local function tapAt(x, y)
        UIManager:sendEvent(Event:new("Gesture", { ges = "tap", time = 0, pos = Geom:new{ x = x, y = y, w = 0, h = 0 } }))
    end
    local bounds = sheet:bounds()
    tapAt(bounds.x + bounds.w / 2, bounds.y + 20)
    check(sheet.visible and S.top() == sheet, "a tap on the heading leaves it open")
    tapAt(bounds.x + bounds.w / 2, bounds.y - 20)
    check(not sheet.visible and S.top() == nil, "a tap above it closes it")
end

do -- A button that says false for "no callback" counts as having none.
    local held = 0
    local sheet = open(function(p)
        p:action("False tap", nil, false, false, { hold = function() held = held + 1 end })
        p:action("False only", nil, false)
    end)
    check(S.row("False tap").enabled and not S.row("False only").enabled, "gray only when it has no hold either")
    S.tap("False tap")
    S.hold("False tap")
    eq(held, 1, "its hold works")
    sheet:close()
end

do -- A row acts and the sheet stays: stock's own close is skipped, and lists under it wait.
    local ran, closed, builds = {}, 0, 0
    local list = { refreshPath = function(_, argument) ran[#ran + 1] = argument end }
    local sheet = open(function(p) builds = builds + 1; p:action("Row", nil, function() end) end)
    function sheet.closed() closed = closed + 1 end
    local other = T.use("widgets").class{}:new{}
    UIManager:show(other)
    local close, before = UIManager.close, builds
    Sheets.stay(sheet, function()
        UIManager:close(sheet) -- as stock's callback does
        UIManager:close(other)
        list:refreshPath("after")
    end, { { list, "refreshPath" } })
    eq(UIManager.close, close, "closing windows works as before again")
    check(sheet.visible and S.top() == sheet and builds == before + 1, "the sheet stays, built once more, and the other window closes")
    eq(#ran, 0, "the list under it waits")
    sheet:close()
    check(ran[1] == "after" and #ran == 1 and closed == 1, "and is refreshed once when the sheet closes")
    list:refreshPath("later")
    eq(ran[2], "later", "later refreshes are its own again")
end

do -- A sheet scrolls only when its rows do not fit.
    for rows, scrolls in pairs({ [3] = false, [40] = true }) do
        local sheet = open(function(p) for i = 1, rows do p:action("Row " .. i, nil, function() end) end end)
        T.eq(sheet.scroll ~= nil, scrolls, "does a sheet of " .. rows .. " rows scroll")
        sheet:close()
    end
end

do -- What closes with Home, as when a book opens.
    local manager = { file_chooser = {}, folder_shortcuts = {}, getPlusDialogButtons = function() return "/Books", { { S.spec("New folder") } } end }
    Sheets.showPlus(manager)
    check(manager.plus_dialog and manager.plus_dialog == S.top(), "Folder actions is open")
    Sheets.closeAll(manager)
    check(S.top() == nil and manager.plus_dialog == nil, "it closes with Home")
    local stock = { closed = 0, close = function(self) self.closed = self.closed + 1 end }
    manager.plus_dialog = stock
    Sheets.closeAll(manager)
    check(stock.closed == 0 and manager.plus_dialog == stock, "stock's own dialog is left to stock")
    local closed = 0
    manager.plus_dialog, manager._fern_folder = nil, { close = function() closed = closed + 1 end }
    Sheets.closeAll(manager)
    check(closed == 1 and manager._fern_folder == nil, "so does an open folder")
    Sheets.closeAll(nil)
    eq(closed, 1, "without a Home there is nothing to close")
end
T.eq(#S.delays, 0, "no sheet waits for a time of its own")
T.finish()
