-- run-host:
-- covers: patches/FernHills.lua
-- covers: icons/lucide-fine/arrow_upward.svg patches/2-kobo-home-sheets.lua patches/FernHardcover.lua
-- covers: patches/FernHardcoverCover.lua patches/FernScrollBar.lua patches/KoboPopup.lua
-- covers: patches/KoboPressFeedback.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- covers: patches/kobo-menu-icons/green/book.svg patches/kobo-menu-icons/green/cloud.svg
-- covers: patches/kobo-menu-icons/green/download.svg patches/kobo-menu-icons/green/ellipsis.svg
-- covers: patches/kobo-menu-icons/green/list-checks.svg patches/kobo-menu-icons/green/list.svg
-- covers: patches/kobo-menu-icons/green/plus.svg patches/kobo-menu-icons/ink/book.svg
-- covers: patches/kobo-menu-icons/ink/x.svg patches/kobo-menu-icons/muted/arrow.svg
-- covers: patches/storyteller-home/StorytellerBookActions.lua patches/kobo-menu-icons/green/book-check.svg
-- tier: everyday
-- The Home book sheet of a Storyteller book that is not on the Kobo: Download book, the running download with its
-- progress and one-tap Cancel, and its place in the download queue. The plain popup offers the same.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ ui = "stock", settings = { kobo_theme_intensity = "medium" } })
local S, B = T.use("sheets"), T.use("book-sheet")
local top, labels, row, tap = S.top, S.labels, S.row, S.tap
local controller, theme = B.controller, package.loaded.kobo_theme
local Sheet = S.Sheets.Sheet
local IDLE, RUNNING = "Download book | Book details", "Cancel download | Book details"
-- A glyph painted in a color needs an image renderer: its file, size and color are recorded instead.
function theme.tintedIcon(file, size, tint)
    local icon = require("ui/widget/iconwidget"):new{ file = file, width = size, height = size }
    icon.tint = tint
    return icon
end

local sheet = B.openCloud()
check(package.loaded.fern_storyteller_book_actions == B.Actions, "Choose another edition finds the sheet")
do -- Download book, then its progress.
    eq(labels(), IDLE, "a book in the catalog can be downloaded")
    eq(sheet.header_detail, "E. L. Fernsby · Storyteller", "the heading says where it is")
    tap("Download book")
    eq(B.starts, 1, "the tap starts it")
    B.job = { progress_label = "36%" }
    sheet:refresh()
    eq(labels(), RUNNING, "a running download can be canceled")
    eq(sheet.header_detail, "Storyteller · Downloading 36%", "and shows its progress in the heading")
    check(row("Cancel download").icon == "download" and not row("Cancel download").arrow, "it acts at once: no arrow")
end

-- One tap cancels the download shown. A late tap, after it ended or another took its place, cancels nothing.
local function cancels(how, view, rows, tapRow)
    local shown, count = B.job, #B.cancels
    tapRow("Cancel download")
    check(#B.cancels == count + 1 and B.cancels[#B.cancels] == shown, how .. ": one tap cancels the download shown")
    check(top() == view and view.title == "Tides of Ember" and not view.back, how .. ": no other page opens")
    eq(rows(), IDLE, how .. ": it can be downloaded again")
    count = #B.cancels
    B.job = { progress_label = "36%" }
    view:refresh()
    local other = { progress_label = "40%" }
    B.job = other
    tapRow("Cancel download")
    check(#B.cancels == count and B.job == other, how .. ": a late tap leaves the download that replaced it")
    eq(rows(), RUNNING, how .. ": which is now shown")
    B.job, B.failure = nil, "Couldn’t reach the server."
    tapRow("Cancel download")
    eq(#B.cancels, count, how .. ": a late tap after a failure cancels nothing")
    eq(rows(), IDLE, how .. ": and offers the download again")
    B.job, B.failure = { progress_label = "99%" }, nil
    view:refresh()
    B.job, B.local_path = nil, B.path
    tapRow("Cancel download")
    eq(#B.cancels, count, how .. ": a late tap after the download finished cancels nothing")
    check(rows():find("^Open book | "), how .. ": the book can be opened")
    B.local_path = nil
    view:refresh()
end
cancels("the sheet", sheet, labels, tap)
sheet:close()
B.asPopup(function()
    B.job = { progress_label = "36%" }
    local popup = B.openCloud()
    check(not popup.kobo_sheet, "without Home's sheets, the plain popup opens")
    local taps, order = {}, {}
    local action, rebuild = popup.action, popup.rebuild
    function popup:rebuild(...) taps, order = {}, {}; return rebuild(self, ...) end
    function popup:action(label, icon, callback, ...)
        taps[label], order[#order + 1] = callback, label
        if label == "Cancel download" then eq(icon, "book-action-x", "its Cancel has a cross") end
        return action(self, label, icon, callback, ...)
    end
    popup:refresh()
    cancels("the popup", popup, function() return table.concat(order, " | ") end, function(label) taps[label]() end)
    popup:close()
end)

do -- A book that waits in the download queue.
    local ahead, is_next, moved, removed = 2, false, 0, 0
    function controller:queuePlace(job)
        eq(job, B.job, "the place is asked for this book's download")
        return ahead, is_next
    end
    function controller:downloadNext(uuid, account)
        check(uuid == "ember" and account == self.state, "Download next names the book")
        moved, ahead, is_next = moved + 1, 1, true
        return true
    end
    function controller:removeFromQueue(uuid, account)
        check(uuid == "ember" and account == self.state, "Remove from queue names the book")
        removed, B.job = removed + 1, nil
        return true
    end
    B.job = { waiting = true }
    sheet = B.openCloud()
    local WAITING = "Download next | Remove from queue | Book details"
    eq(labels(), WAITING, "it can move ahead or leave the queue")
    eq(sheet.header_detail, "Storyteller · Waiting · 2 books ahead", "the heading says its place")
    check(not row("Download next").arrow and not row("Remove from queue").arrow, "both act at once: no arrow")
    check(row("Download next").icon == "arrow-up" and row("Remove from queue").icon == "x", "with their glyphs")

    -- Download next has the Home footer's Up arrow, in the size and color of the other glyphs.
    local function glyph(label) return row(label).button[1][1][1][1] end
    local function tinted(color, when)
        local tint = glyph("Download next").tint
        check(tint and tint[1] == color[1] and tint[2] == color[2] and tint[3] == color[3], when)
    end
    local up, cross = glyph("Download next"), glyph("Remove from queue")
    check(up.file:match("/icons/lucide%-fine/arrow_upward%.svg$"), "the footer's arrow")
    check(up.width == cross.width and up.height == cross.height and up.width == sheet:u(18), "in the row's size")
    local accent = theme.resolved().icon
    tinted(accent, "the accent color by day")
    k.screen.night_mode = true
    sheet:refresh()
    tinted(theme.resolved().icon, "the accent color at night")
    k.screen.night_mode, k.settings.color_rendering = false, false
    sheet:refresh()
    local gray = theme.luma(accent)
    tinted({ gray, gray, gray }, "the accent's gray without color")
    k.settings.color_rendering = nil
    sheet:refresh()

    tap("Download next")
    check(moved == 1 and sheet.title == "Tides of Ember", "the sheet stays on the book")
    eq(labels(), "Remove from queue | Book details", "the book that is already next has no Download next")
    eq(sheet.header_detail, "Storyteller · Waiting · 1 book ahead", "one book is ahead")
    ahead = 0
    sheet:refresh()
    eq(sheet.header_detail, "Storyteller · Waiting", "with none ahead, as without Wi-Fi, it only waits")
    B.job.waiting, B.job.progress_label = nil, "5%"
    sheet:refresh()
    eq(labels(), RUNNING, "its turn comes, and it is a running download")
    eq(sheet.header_detail, "Storyteller · Downloading 5%", "with its progress")
    B.job.waiting, B.job.progress_label, ahead = true, nil, 3
    sheet:refresh()
    eq(sheet.header_detail, "Storyteller · Waiting · 3 books ahead", "back in the queue")
    local canceled = #B.cancels
    tap("Remove from queue")
    check(removed == 1 and #B.cancels == canceled, "removed from the queue, not canceled")
    check(sheet.title == "Tides of Ember" and labels() == IDLE, "it can be downloaded again")
    eq(sheet.header_detail, "E. L. Fernsby · Storyteller", "and waits no more")
    sheet:close()

    B.job, ahead, is_next = { waiting = true }, 2, false
    local starts = B.starts
    check(B.Actions.tap(B.chooser, B.cloud, controller), "a tap on a waiting book's cover")
    check(removed == 1 and B.starts == starts and labels() == WAITING, "opens its sheet and changes nothing")
    S.close()

    B.asPopup(function()
        local popup = B.openCloud()
        local drawn, icon = {}, popup.icon
        function popup:icon(name, size) drawn[name] = icon(self, name, size); return drawn[name] end
        popup:refresh()
        local arrow, x = drawn["../../icons/lucide-fine/arrow_upward"], drawn["book-action-x"]
        check(arrow and x and not drawn["book-action-download"], "the plain popup's Download next has the same arrow")
        check(arrow and io.open(arrow.file), "its file is there")
        check(arrow and x and arrow.width == x.width and arrow.height == x.height, "in the size of its other glyphs")
        popup:close()
    end)
    B.job = nil
end

do -- Progress redraws one line of the heading. Anything else that changes rebuilds the sheet once.
    B.job = { progress_label = "10%" }
    sheet = B.openCloud()
    local rebuilds = 0
    function sheet:rebuild() rebuilds = rebuilds + 1; return Sheet.rebuild(self) end
    local box = sheet.title_group[sheet.detail_index]
    local line = require("ui/geometry"):new{ x = 5, y = 6, w = box:getSize().w, h = box:getSize().h }
    box.dimen = line -- where stock's text box was painted; the stand-in does not keep it
    local before = #k.ui.refreshes
    B.job.progress_label = "11%"
    controller.book_changed("ember")
    controller.book_changed("ember")
    eq(#k.ui.manager._task_queue, 1, "two changes at once are one redraw")
    k.ui.tick()
    check(rebuilds == 0 and sheet.header_detail == "Storyteller · Downloading 11%", "progress rewrites the heading's line")
    local refresh = k.ui.refreshes[#k.ui.refreshes]
    check(#k.ui.refreshes == before + 1 and refresh.widget == sheet and refresh.region.x == 5 and refresh.region.y == 6 and refresh.region.h == line.h,
        "and refreshes nothing but it")
    local first = B.job
    B.job = { progress_label = "12%" }
    controller.book_changed("ember")
    k.ui.tick()
    check(rebuilds == 1 and sheet.header_detail == "Storyteller · Downloading 12%", "another download rebuilds the sheet")
    local cancelDownload, shown = controller.cancelDownload, B.job
    function controller:cancelDownload(uuid, account, expected)
        cancelDownload(self, uuid, account, expected)
        self.book_changed(uuid)
    end
    rebuilds = 0
    tap("Cancel download")
    check(B.cancels[#B.cancels] == shown and first ~= shown, "the download shown is canceled")
    check(rebuilds == 1 and #k.ui.manager._task_queue == 0, "with one rebuild, although the cancel is told too")
    sheet:close()

    B.job = { waiting = true }
    function controller.queuePlace() return 2, false end
    sheet = B.openCloud()
    rebuilds = 0
    function sheet:rebuild() rebuilds = rebuilds + 1; return Sheet.rebuild(self) end
    function controller.queuePlace() return 1, true end
    controller.book_changed("ember")
    k.ui.tick()
    check(rebuilds == 1 and sheet.header_detail == "Storyteller · Waiting · 1 book ahead", "a new place in the queue rebuilds it")
    eq(labels(), "Remove from queue | Book details", "with the rows for that place")
    B.job.waiting, B.job.progress_label = nil, "1%"
    controller.book_changed("ember")
    k.ui.tick()
    check(rebuilds == 2 and labels() == RUNNING, "and so does the start of the download")
    eq(sheet.header_detail, "Storyteller · Downloading 1%", "with its progress")
    sheet:close()
end
T.eq(#S.delays, 0, "no sheet waits for a time of its own")
T.finish()
