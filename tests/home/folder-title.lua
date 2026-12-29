-- run-host:
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg
-- covers: icons/lucide-fine/*.svg patches/2-clean-library-grid.lua patches/2-kobo-home-sheets.lua
-- covers: patches/2-material-library-icons.lua patches/FernCurrentBook.lua patches/FernHardcover.lua
-- covers: patches/FernHardcoverCover.lua patches/KoboBatteryIcon.lua patches/KoboPopup.lua
-- covers: patches/KoboPressFeedback.lua patches/KoboStatusPopups.lua patches/KoboTheme.lua
-- covers: patches/KoboThemeLoad.lua patches/kobo-bottom-panel.lua patches/kobo-status-bar.lua
-- covers: patches/kobo-status-popups.lua patches/storyteller-home/StorytellerBookActions.lua
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerHomeModel.lua
-- covers: patches/storyteller-home/StorytellerHomeSearch.lua
-- covers: patches/storyteller-home/StorytellerHomeTile.lua
-- covers: patches/storyteller-home/StorytellerHomeTransport.lua
-- covers: assets/home-backgrounds/shelf-mono-ledge.png
-- covers: patches/FernBluetoothPopup.lua patches/FernConnectionActions.lua patches/FernLightWindow.lua
-- covers: patches/FernNumber.lua patches/FernWindow.lua
-- covers: patches/FernRoundedCorners.lua
-- covers: patches/FernHomeColors.lua
-- tier: everyday
-- The title row of a folder above Home: its name, after the folders that lead to it, Home and Add beside it, the
-- same height as always. The first Home of a launch gets one full refresh. Collections keep stock's look.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ ui = "stock" })
local H = T.use("bars")
local home, manager, px = H.home, k.ui.manager, nil
function px(n) return k.screen:scaleBySize(n) end
local chooser = H.start()

do -- A launch: the clean refresh comes with the first Home, and with nothing else.
    local function planned() -- what the patch that asks for it has waiting
        local tasks = {}
        for _, task in ipairs(manager._task_queue) do
            if debug.getinfo(task.action, "S").source:match("2%-material%-library%-icons%.lua$") then tasks[#tasks + 1] = task end
        end
        return tasks
    end
    local tasks = planned()
    eq(#tasks, 1, "a launch plans it once")
    check(tasks[1].time <= require("ui/time").now() and tasks[1].args.n == 0, "for the next tick, with nothing passed on")
    -- The cover grid asks for its own refresh in the same tick, so only what this task asks for is counted.
    local action, running, fulls, asked = tasks[1].action, false, 0, nil
    local function first() running = true; action(); running = false end
    tasks[1].action = first
    local setDirty = manager.setDirty
    function manager.setDirty(self, widget, mode, ...)
        if mode == "full" and running then
            fulls = fulls + 1
            asked = widget == home.manager.instance and select("#", ...) == 0
        end
        return setDirty(self, widget, mode, ...)
    end
    home.paint()
    check(fulls == 1 and asked, "the first Home gets one full refresh, of the whole screen")
    eq(#planned(), 0, "and no other is planned")
    local Widget = T.use("widgets").class{}
    for what, window in pairs({ ["a book"] = Widget:new{}, ["another window with this list"] = Widget:new{ file_chooser = chooser },
            ["a list that is not the file browser"] = Widget:new{ file_chooser = { name = "collections" } } }) do
        manager:show(window)
        first()
        manager:close(window)
        eq(fulls, 1, what .. " gets none")
    end
    k.ui.tick()
    chooser:changeToPath("/library/Sea"); chooser:changeToPath("/library")
    eq(#planned(), 0, "also not by going through folders")
    manager.setDirty = setDirty
end

do -- The row of a folder.
    local bar = chooser.custom_title_bar
    chooser:changeToPath("/library/Sea")
    home.paint()
    eq(bar.title_widget.text, "Sea", "it has the folder's name")
    check(bar.left_button.icon == "lucide-fine/home" and bar.right_button.icon == "lucide-fine/add", "Home and Add beside it")
    check(bar.title_widget.face.orig_font == "tfont" and bar.title_widget.face.orig_size == 22 and not bar.title_widget.bold,
        "in the bold interface font, not made bolder")
    eq(bar:getHeight(), px(46), "46 units high")
    check(bar.left_button.padding_left == px(16) and bar.right_button.padding_right == px(16)
        and bar.left_button.width == px(26) and bar.right_button.width == px(26) and bar.left_button.padding_top == px(10),
        "the icons stand at the same margins")
    local held = 0
    home.manager.instance.onShowFolderMenu = function() held = held + 1 end
    H.gesture("hold", bar.left_button.dimen.x + 30, bar.left_button.dimen.y + 30)
    eq(held, 1, "a hold on Home opens the list of folders to go to")
    home.files["/library/Home"] = "directory"
    chooser:changeToPath("/library/Home")
    check(bar.title_widget.text == "Home" and not H.status(), "a folder that is called Home is a folder like any other")

    local home_tap = bar.left_button.callback
    home.manager.instance.selected_files = {}
    bar:setRightIcon("check")
    check(bar.right_button.icon == "lucide-fine/check" and bar.left_button.icon == "lucide-fine/home", "selecting shows a check for Add")
    eq(bar.left_button.callback, home_tap, "and Home still goes there")
    home.manager.instance.selected_files = nil
    bar:setRightIcon("plus")
    eq(bar.right_button.icon, "lucide-fine/add", "and Add again")
    home.paint()
    local button = bar.left_button.dimen
    H.tap(button.x + button.w / 2, button.y + button.h / 2)
    k.ui.tick()
    check(chooser.path == "/library" and H.status(), "a tap on Home goes there")
end

do -- The folders that lead to it, in front of its name.
    local long = "/library/" .. ("A folder with quite a long name"):rep(2) .. "/Another folder with a long name/Last"
    home.files[long], home.files["/mnt/card"] = "directory", "directory"
    for folder, want in pairs({ ["/library/Sea"] = "^Home / Sea$", ["/library/Sea/Deep"] = "^Home / Sea / Deep$", [long] = "^… / .* / Last$",
            ["/mnt/card"] = "^mnt / card$" }) do
        home.manager.instance:setupLayout()
        chooser = home.show(folder)
        local bar, text = chooser.custom_title_bar, ""
        for _, part in ipairs(bar.title_group[2]) do text = text .. part.text end
        check(text:match(want), "the title of " .. folder:match("[^/]+$") .. " reads " .. text)
        eq(bar:getHeight(), px(46), "at the same height")
    end
    -- One title row, going from folder to folder: only the folders that lead to the one on screen.
    home.manager.instance:setupLayout()
    chooser = home.show("/library")
    local wide = "/library/" .. ("Long folder name "):rep(8)
    for _, folder in ipairs({ "/library/Sea/Deep/Trench", "/library/Sky", "/mnt/onboard/Other", "/mnt/onboard", wide .. "/Deep", wide .. "/Sea/Deep" }) do
        home.files[folder] = "directory"
    end
    for _, step in ipairs({ { "/library/Sea", "Home / Sea" }, { "/library/Sea/Deep", "Home / Sea / Deep" },
            { "/library/Sea/Deep/Trench", "Home / Sea / Deep / Trench" }, { "/library/Sea/Deep", "Home / Sea / Deep" },
            { "/library/Sea/Deep", "Home / Sea / Deep" }, { "/library/Sea", "Home / Sea" }, { "/library/Sky", "Home / Sky" },
            { "/mnt/onboard/Other", "mnt / onboard / Other" }, { wide .. "/Deep", "Deep" }, -- no room for the folder before it
            { wide .. "/Sea/Deep", "… / Sea / Deep" }, { "/", "/" }, { "/library" }, { "/library/Sea/Deep", "Home / Sea / Deep" } }) do
        chooser:changeToPath(step[1])
        local bar = chooser.custom_title_bar
        local row = bar.title_group[2]
        if step[2] then
            local text = row.text or row[1].text .. row[2].text
            eq(text, step[2], "the same title row, in " .. step[1]:sub(-20))
            check(row == bar.title_widget or #row == 2 and row[2] == bar.title_widget, "and the folder's own name ends it")
        end
    end
    chooser:changeToPath("/library")
end

do -- The list of files is as tall as the bars leave it, before anything is drawn.
    local HEIGHT = H.chrome.StatusBar.height()
    chooser.title_bar.dimen.h = HEIGHT - 20
    chooser:_recalculateDimen()
    eq(chooser.title_bar.dimen.h, HEIGHT, "Home leaves room for the status bar")
    eq(chooser.page_info:getSize().h, HEIGHT, "and for the footer")
    chooser:changeToPath("/library/Sea")
    chooser:_recalculateDimen()
    check(chooser.title_bar.dimen.h == px(46) and chooser.page_info:getSize().h == HEIGHT, "a folder for its title row and the same footer")
    chooser:changeToPath("/library")
    eq(chooser.title_bar.dimen.h, HEIGHT, "back at Home, for the status bar again")
end

do -- Stock's own page controls: hidden at Home, whose footer has them, and stock's elsewhere.
    local label = chooser.page_info_text
    check(chooser.page_info_first_chev.hidden and chooser.page_info_last_chev.hidden and chooser.page_info_left_chev.hidden
        and chooser.page_info_right_chev.hidden, "Home hides stock's page arrows")
    eq(chooser.page_info_right_chev:handleEvent({}), false, "and a tap where they were does nothing")
    check(label.text == "1 of 3" and label.enabled ~= false, "the page count reads as in the footer")
    local books = chooser.item_table
    chooser.item_table = {}
    chooser:updatePageInfo()
    eq(label.text, "No items", "an empty list keeps stock's words")
    chooser.item_table = books
    chooser:updatePageInfo()
    -- The row stock would draw where the footer is, for when there is no footer.
    local up = chooser.return_button
    local pad = up[2].padding_h
    check(up[1].width + pad == px(16) and chooser.page_info_spacer.width == px(12), "stock's row keeps the header's margin")
    chooser:updatePageInfo()
    eq(up[2].padding_h, pad, "and does not grow with each page")
    local painted = 0
    for _, widget in ipairs{ chooser.page_info, up } do
        for _, part in ipairs(widget) do part.paintTo = function() painted = painted + 1 end end
        widget:paintTo(k.screen.bb, 0, 0)
    end
    eq(painted, 0, "with the footer there, none of it is drawn")
    chooser:changeToPath("/library/Sea")
    chooser.page_num = 1
    chooser:updatePageInfo()
    eq(label.text, "", "one page has no count")
    chooser:changeToPath("/library")
    local FileChooser = require("ui/widget/filechooser")
    local other = { name = "collections" }
    local touched = false
    setmetatable(other, { __index = function(_, name)
        if name == "custom_title_bar" then touched = true end
        return FileChooser[name]
    end })
    -- The folder on screen becomes the Home folder, as Set as HOME folder does.
    chooser:changeToPath("/library/Sea")
    check(chooser.page_return_arrow.hidden and not chooser.page_info_left_chev.hidden, "a folder has stock's page arrows, and no return arrow")
    local refreshed, refreshPath = 0, chooser.refreshPath
    function chooser.refreshPath(...) refreshed = refreshed + 1; return refreshPath(...) end
    k.settings.home_dir = "/library/Sea"
    home.manager.instance:updateTitleBarPath("/library/Sea")
    check(H.status() and refreshed == 1, "a folder that becomes the Home folder gets the status bar and its books again")
    k.settings.home_dir = "/library"
    home.manager.instance:updateTitleBarPath("/library/Sea")
    check(not H.status() and refreshed == 2 and chooser.custom_title_bar.title_widget.text == "Sea", "and is a folder again with another Home folder")
    chooser.refreshPath = nil
    chooser:changeToPath("/library")
    T.upvalue(FileChooser.updatePageInfo, "updatePageInfo", function() end)
    FileChooser.updatePageInfo(other)
    check(not touched, "a list that is not the file browser is left alone")
end
T.eq(table.concat(H.missing_icons, " "), "", "every icon it asked for ships with Fern")
T.finish()
