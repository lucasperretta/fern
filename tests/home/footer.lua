-- run-host:
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg
-- covers: icons/lucide-fine/*.svg patches/2-clean-library-grid.lua patches/2-kobo-home-sheets.lua
-- covers: patches/2-material-library-icons.lua patches/FernCurrentBook.lua patches/FernHardcover.lua
-- covers: patches/FernHardcoverCover.lua patches/FernScrollBar.lua patches/KoboBatteryIcon.lua
-- covers: patches/KoboPopup.lua patches/KoboPressFeedback.lua patches/KoboStatusPopups.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua patches/kobo-bottom-panel.lua
-- covers: patches/kobo-menu-icons/ink/back.svg patches/kobo-menu-icons/ink/check.svg
-- covers: patches/kobo-menu-icons/ink/folder.svg patches/kobo-menu-icons/ink/list-checks.svg
-- covers: patches/kobo-menu-icons/ink/sort.svg patches/kobo-menu-icons/ink/sun.svg
-- covers: patches/kobo-menu-icons/ink/wifi.svg patches/kobo-menu-icons/ink/x.svg
-- covers: patches/kobo-menu-icons/muted/arrow.svg patches/kobo-menu-icons/muted/folder-off.svg
-- covers: patches/kobo-status-bar.lua patches/kobo-status-popups.lua
-- covers: patches/storyteller-home/StorytellerBookActions.lua patches/storyteller-home/StorytellerHome.lua
-- covers: patches/storyteller-home/StorytellerHomeModel.lua
-- covers: patches/storyteller-home/StorytellerHomeSearch.lua
-- covers: patches/storyteller-home/StorytellerHomeTile.lua
-- covers: patches/storyteller-home/StorytellerHomeTransport.lua
-- covers: assets/home-backgrounds/shelf-mono-ledge.png
-- covers: patches/FernBluetoothPopup.lua patches/FernConnectionActions.lua patches/FernLightWindow.lua
-- covers: patches/FernNumber.lua patches/FernWindow.lua
-- covers: patches/FernRoundedCorners.lua
-- covers: patches/FernHomeColors.lua
-- tier: everyday
-- The Home footer: the place of its buttons, the page count that opens Go to page, More, Sort, Cloud, and what
-- it shows while selecting books and in the folders above Home.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ ui = "stock", settings = { flash_ui = true } })
-- It is always the same minute: the status bar's clock would draw its own update when the minute changes.
local now, realTime, realDate = os.time({ year = 2026, month = 6, day = 15, hour = 10 }), os.time, os.date
os.time = function(at) return at and realTime(at) or now end
os.date = function(format, at) return realDate(format, at or now) end
local H = T.use("bars")
local home, manager = H.home, k.ui.manager
T.module("ui/widget/textviewer", {}) -- the page a long value opens in; it needs the PDF library
T.patch("2-fern-consistency-press")
local chooser = H.start()
local S = T.use("sheets")
local HEIGHT, pixels = H.chrome.StatusBar.height(), H.chrome.StatusBar.pixels
local shelf = { books_on = true, -- its state is its own: a call on anything else finds none
    sort_modes = { { "last_read", "Last read" }, { "title_asc", "Title A–Z" } },
    attachSearch = function() end, searchSnapshot = function() end, hideSearchKeyboard = function() end,
    serverBooksVisible = function(self) return self.books_on end, toggleServerBooks = function(self) self.books_on = not self.books_on end,
    sortMode = function() return "last_read" end, setSortMode = function(self, mode) self.sorted = mode end,
    catalogStatus = function() return "ready" end, dispose = function() end,
    useCurrentAccount = function() end, items = function(_, items) return items end, refresh = function() end,
    visible = function() return false end }
local function show(landscape) -- built from nothing: a turn away and back
    home.rotate(not landscape)
    chooser = home.rotate(landscape)
    H.storyteller(shelf)
    home.paint()
end
local function update() -- the page count changed; the footer may be a new one, so draw it where it can be tapped
    chooser:updatePageInfo()
    manager:setDirty(home.manager.instance, "ui")
    home.paint()
end
local function footer() return chooser._kobo_bottom_panel end
local function middle() local part = footer()[1][2]; return part[1] or part end
local function has(...)
    local buttons = H.buttons()
    for _, name in ipairs({ ... }) do if not buttons[name] then return false end end
    return true
end

do -- Without Storyteller: Up and More. With it: Sort, Cloud and Sync too.
    H.storyteller(nil)
    check(has("fern-up", "more") and not (has("refresh-cw") or has("cloud") or has("arrow-down-wide-narrow")),
        "without Storyteller the footer has Up and More")
    H.storyteller(shelf)
    check(has("fern-up", "more", "refresh-cw", "cloud", "arrow-down-wide-narrow"), "with it, Sort, Cloud and Sync")
    check(chooser._library_bottom_active and not chooser._library_footer, "one footer, not the older one too")
end

for _, landscape in ipairs({ false, true }) do -- Places, measured on the screen, in both reading directions.
    for _, mirrored in ipairs({ false, true }) do
        H.mirrored = mirrored
        show(landscape)
        local width, height = k.screen:getWidth(), k.screen:getHeight()
        local where = (landscape and "landscape" or "portrait") .. (mirrored and ", right to left" or "")
        for name, inset in pairs({ ["fern-up"] = 110, more = 244, ["arrow-down-wide-narrow"] = -378, cloud = -244, ["refresh-cw"] = -110 }) do
            local button = H.buttons()[name]
            local center = button.image.dimen.x + button.width / 2
            if mirrored then center = width - center end
            check(math.abs(center - (inset > 0 and inset or width + inset)) <= 1, where .. ": " .. name .. " is in its place")
            check(button.width == 59 and button.height == 59 and button.image.alpha, where .. ": " .. name .. " is drawn on the background")
            check(button.dimen.w >= pixels(39) and button.dimen.h == HEIGHT and button.dimen.y == height - HEIGHT,
                where .. ": " .. name .. " is easy to hit")
            check(math.abs(button.dimen.x + button.dimen.w / 2 - width / 2) > 146 + button.dimen.w / 2, where .. ": " .. name .. " is clear of the page count")
        end
    end
end
H.mirrored = false
show(false)

do -- The page count.
    local parts = middle().label_container[1]
    eq(middle().text, "1 of 3", "it says the page and how many there are")
    check(parts[1].text == "1" and parts[1].bold and parts[3].text == "of" and parts[5].text == "3", "the page in bold")
    check(parts[3].face.size < parts[1].face.size, "and a small of")
    local BB = require("ffi/blitbuffer")
    check(parts[1].fgcolor == BB.COLOR_GRAY_1 and parts[3].fgcolor == BB.COLOR_GRAY_5 and parts[5].fgcolor == BB.COLOR_GRAY_4, "each in its own gray")
    check(middle().dimen.w == 292 and middle().dimen.h == HEIGHT, "over a wide touch area")
    local jumps = 0
    chooser.page_info_text.onInput = function(self, input)
        check(input == self.hold_input, "with stock's own dialog")
        jumps = jumps + 1
    end
    local inverted, repaint = {}, manager.widgetRepaint
    home.paint()
    local asked = #k.ui.refreshes
    function manager.widgetRepaint(self, widget, ...) inverted[#inverted + 1] = widget.invert or false; return repaint(self, widget, ...) end
    H.tap(k.screen:getWidth() / 2, k.screen:getHeight() - HEIGHT / 2)
    k.ui.tick()
    manager.widgetRepaint = repaint
    eq(jumps, 1, "a tap asks for a page")
    eq(#inverted, 0, "and marks nothing at the tap, with stock's own switch for it on")
    eq(#k.ui.refreshes, asked, "nor refreshes anything")
    local control = middle()
    update()
    eq(middle(), control, "drawn again, nothing is built again")
    chooser.page, chooser.page_num = 128, 342
    update()
    eq(middle().text, "128 of 342", "three digits fit")
    control = middle()
    chooser.page, chooser.page_num = 1, 1
    update()
    check(middle().text == "" and not middle().callback, "one page has no count and no tap")
    control.callback()
    eq(jumps, 1, "a late tap, when one page is left, asks nothing")
    chooser.page, chooser.page_num = 1, 3
    update()
end

do -- More.
    H.press("more")
    local sheet = S.top()
    check(sheet.kobo_sheet and sheet.title == "More", "More opens a sheet")
    eq(sheet:icon(sheet.header_icon, 21).icon, H.buttons().more.icon, "with the footer's own glyph")
    eq(S.labels(), "Select books | Folder actions | Screen settings | Network settings", "and these rows")
    check(S.row("Select books").arrow and S.row("Folder actions").arrow and not S.row("Screen settings").arrow, "arrows lead somewhere")
    check(S.row("Screen settings").icon == "sun" and S.row("Network settings").icon == "wifi", "each row has its glyph")
    local popups, opened = H.chrome.StatusPopups, {}
    local open, settings = popups.open, popups.networkSettings
    popups.open = function(name, host) opened[#opened + 1] = name; check(host == home.manager.instance, name .. " opens for Home") end
    popups.networkSettings = function(p) opened[#opened + 1] = "network"; p:close() end
    S.tap("Screen settings")
    check(opened[1] == "screen" and not home.manager.instance._kobo_more_sheet, "Screen settings takes the sheet's place")
    H.press("more")
    S.tap("Network settings")
    eq(opened[2], "network", "Network settings opens too")
    popups.open, popups.networkSettings = open, settings
    H.press("more")
    S.tap("Folder actions")
    check(S.top().title == "Folder actions" and home.manager.instance.plus_dialog == S.top(), "Folder actions opens")
    S.back()
    check(S.top().title == "More" and S.focused() == "Folder actions", "and Back returns to its row")
    check(home.manager.instance._kobo_more_sheet == S.top(), "Home knows the sheet that is open")
    S.Sheets.closeAll(home.manager.instance)
    check(S.top() == home.manager.instance and not home.manager.instance._kobo_more_sheet, "and closes it with itself")
    H.press("more")
    S.tap("Select books")
    check(home.manager.instance.selected_files and footer().selecting, "Select books starts a selection")
    home.manager.instance:onToggleSelectMode(true)
    update()

    local sheets = package.loaded.kobo_home_sheets
    package.loaded.kobo_home_sheets = nil
    H.press("more")
    local popup = S.top()
    check(not popup.kobo_sheet and popup:icon(popup.header_icon, 21).icon == H.buttons().more.icon, "the plain popup has the same glyph")
    check(popup:icon("book-action-more", 21).file:match("/book%-action%-more%.svg$"), "and its own three dots elsewhere")
    popup:close()
    package.loaded.kobo_home_sheets = sheets
end

do -- Sort and Cloud.
    home.paint()
    H.press("arrow-down-wide-narrow")
    check(S.top().title == "Sort books" and #S.rows() == 2, "Sort lists the orders")
    S.tap("Title A–Z")
    eq(shelf.sorted, "title_asc", "and applies one")
    home.paint()
    H.press("cloud")
    check(not shelf.books_on, "Cloud hides the books that are not on the Kobo")
    update()
    check(H.buttons()["cloud-off"] and not H.buttons().cloud, "and shows that")
    home.paint()
    H.press("cloud-off")
    check(shelf.books_on, "another tap shows them")
    update()
end

do -- Selecting books.
    local status = H.status()
    home.manager.instance.selected_files = { ["/library/book01.epub"] = true }
    update()
    check(footer().selecting and middle().text == "1 selected", "the footer counts the books")
    check(not next(H.buttons()), "in place of its buttons")
    eq(H.status(), status, "under the same status bar")
    home.manager.instance.selected_files = nil
    update()
    check(not footer().selecting and has("cloud"), "and they return")
end

do -- Touching a button marks nothing: nothing is refreshed before the tap acts.
    show(false)
    for name, button in pairs(H.buttons()) do
        local d = button.dimen
        local asked = #k.ui.refreshes
        button:handleEvent(require("ui/event"):new("Gesture", { ges = "touch", time = 0,
            pos = require("ui/geometry"):new{ x = d.x + math.floor(d.w / 2), y = d.y + math.floor(d.h / 2), w = 0, h = 0 } }))
        k.ui.advance(0.2)
        eq(#k.ui.refreshes, asked, "touching " .. name)
    end
end

do -- A folder above Home keeps Up and the count.
    chooser:changeToPath("/library/Sea/Deep")
    home.paint()
    check(chooser._library_bottom_active and not footer().at_home and not footer().controller, "its footer is not Home's")
    check(has("arrow_upward") and not (has("more") or has("refresh-cw") or has("cloud") or has("cloud-off") or has("arrow-down-wide-narrow")),
        "with Up only")
    check(footer().up_label == "Sea" and middle().text:match("^1 / %d+$"), "that names the folder it leads to, and the pages")
    H.press("arrow_upward")
    eq(chooser.path, "/library/Sea", "a tap goes up")
    home.paint()
    eq(footer().up_label, "Home", "then to Home")
    local selected = { [chooser.path .. "/book01.epub"] = true }
    home.manager.instance.selected_files = selected
    update()
    check(not has("arrow_upward"), "while selecting, the list has its own row to go up")
    k.settings.show_parent_folder = false
    update()
    if check(has("arrow_upward"), "unless that row is switched off") then H.press("arrow_upward") end
    check(chooser.path == "/library" and home.manager.instance.selected_files == selected, "going up keeps the selection")
end
T.eq(table.concat(H.events, " "):gsub("FlushSettings ?", ""), "", "beside the saving, no button of it sends an event")
T.eq(table.concat(H.missing_icons, " "), "", "every icon it asked for ships with Fern")
T.finish()
