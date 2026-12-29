local module_dir = ...
local BookList = require("ui/widget/booklist")
local DocumentRegistry = require("document/documentregistry")
local FileManagerBookInfo = require("apps/filemanager/filemanagerbookinfo")
local ProgressWidget = require("ui/widget/progresswidget")
local RenderImage = require("ui/renderimage")
local FileManagerConverter = require("apps/filemanager/filemanagerconverter")
local Device = require("device")
local UIManager = require("ui/uimanager")
local filemanagerutil = require("apps/filemanager/filemanagerutil")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")

local Actions = {}
local icon = "book-action-"
local T = require("ffi/util").template
-- Join the present parts of a heading line with " · ".
local function joined(...)
    local parts = {}
    for i = 1, select("#", ...) do
        local part = select(i, ...)
        if type(part) == "string" and part:find("%S") then parts[#parts + 1] = part end
    end
    return table.concat(parts, " · ")
end

local Popup

-- The approved Home sheet (2-kobo-home-sheets.lua) when installed, else KoboPopup.
local function popupClass()
    local sheets = package.loaded.kobo_home_sheets
    if sheets and sheets.Sheet then return sheets.Sheet end
    Popup = Popup or dofile(module_dir .. "/../KoboPopup.lua")
    return Popup
end

function Actions.localPath(entry)
    if entry.is_file and (not entry.storyteller_book or entry.storyteller_local)
            and type(entry.path) == "string" and lfs.attributes(entry.path, "mode") == "file" then
        return entry.path
    end
end

function Actions.close(controller)
    if controller.book_popup then controller.book_popup:close() end
end

local function nonempty(text)
    if type(text) == "string" and text:find("%S") then return text end
end

local function hasReadingProgress(doc)
    local summary = doc:readSetting("summary")
    return doc:readSetting("last_xpointer") ~= nil
        or (tonumber((doc:readSetting("last_page"))) or 1) > 1
        or (tonumber((doc:readSetting("last_percent"))) or 0) > 0
        or (tonumber((doc:readSetting("percent_finished"))) or 0) > 0
        or summary and (summary.status == "complete" or summary.status == "abandoned")
end

local function resetReadingProgress(path)
    -- The sheet may have been open while the book's metadata changed.
    if lfs.attributes(path, "mode") ~= "file" then return false end
    local doc = BookList.getDocSettings(path)
    if not doc.source_candidate then return false end
    local summary = {}
    for key, value in pairs(doc:readSetting("summary") or {}) do summary[key] = value end
    summary.status = "reading"
    summary.modified = os.date("%Y-%m-%d")
    doc:saveSetting("summary", summary)
    doc:saveSetting("percent_finished", 0)
    doc:delSetting("last_xpointer")
    doc:delSetting("last_percent")
    doc:delSetting("last_page")
    -- Keep custom cover and metadata files in place, including with a sidecar in a different folder.
    if not doc:flush(nil, true) then return false end
    local saved = BookList.getDocSettings(path)
    local saved_summary = saved:readSetting("summary")
    if not (saved.source_candidate and saved:readSetting("percent_finished") == 0
            and saved_summary and saved_summary.status == "reading" and not hasReadingProgress(saved)) then
        return false
    end
    BookList.setBookInfoCache(path, saved)
    return true
end

local function coverThumbnail(p, path, catalog_cover, cache)
    local image
    if catalog_cover then
        local ok, cover = pcall(RenderImage.renderImageFile, RenderImage, catalog_cover)
        if ok then image = cover end
    end
    local from_catalog = image ~= nil
    if not image and path and not (cache and cache.ignore_cover) then
        if cache and cache.has_cover then
            local manager = require("bookinfomanager")
            local ok, info = pcall(manager.getBookInfo, manager, path, true)
            if ok and info then image = info.cover_bb end
        elseif not (cache and cache.cover_fetched) and DocumentRegistry:hasProvider(path) then
            local ok, cover = pcall(FileManagerBookInfo.getCoverImage, nil, path)
            if ok then image = cover end
        end
    end
    if not image then return end
    local width, height = image:getWidth(), image:getHeight()
    -- The approved sheet's cover slot is 31 × 47 units; the fallback popup's is 44 × 60.
    local slot_w, slot_h = p.kobo_sheet and 31 or 44, p.kobo_sheet and 47 or 60
    local scale = math.min(p:u(slot_w) / width, p:u(slot_h) / height)
    return RenderImage:scaleBlitBuffer(image, math.max(1, math.floor(width * scale)),
        math.max(1, math.floor(height * scale))), from_catalog
end

function Actions.open(chooser, entry, controller)
    if not entry.is_file then return false end
    local manager = chooser.ui
    local uuid = entry.storyteller_book and entry.storyteller_uuid
    local account = controller.state
    local original_path = Actions.localPath(entry)
    if not original_path and not uuid then return true end
    Actions.close(controller)
    controller:hideSearchKeyboard()

    local function current()
        if not controller.visible() or manager.selected_files then return end
        if uuid then return controller:resolveBook(uuid, account) end
        return entry.storyteller_sort or { title = entry.text }, Actions.localPath(entry)
    end

    local Class = popupClass()
    local sheet = Class.kobo_sheet
    -- Sheet rows use the approved evergreen glyphs; the fallback popup keeps its own set.
    local function glyph(sheet_name, popup_name)
        if sheet then return sheet_name end -- nil: no glyph, as in the preview
        return icon .. popup_name
    end
    -- Download next draws the Home footer's Up arrow (Lucide Fine, in KOReader's
    -- user icons folder beside the patches). The approved sheet paints it in its
    -- row glyph tone; the fallback popup reads the same ink drawing from its own
    -- glyph folder, at its row glyph size. Without the file: the download glyph.
    local function upGlyph()
        if sheet then return "arrow-up" end
        local name = "../../icons/lucide-fine/arrow_upward"
        if lfs.attributes(module_dir .. "/../kobo-popup-icons/" .. name .. ".svg", "mode") == "file" then
            return name
        end
        return icon .. "download"
    end
    -- List rows on the approved sheet take the preview's keyword glyph, or none.
    local function keyword(label)
        local sheets = package.loaded.kobo_home_sheets
        return sheets and sheets.semantic and sheets.semantic(label) or nil
    end
    -- Sheet rows show a chevron only when they open further choices; the fallback
    -- popup keeps its previous chevrons (nil).
    local function arrow(opens)
        if sheet then return opens or false end
    end
    local DETAILS, MORE, STATUS = _("Book details"), _("Book actions"), _("Reading status")
    local FILES, COVER = _("File actions"), _("Cover & metadata")
    local SERIES = _("More in this series")
    -- The row that opens each page, by page. Back from a page focuses that row, so
    -- this is the one place a page's row label is spelled (sheet and fallback alike).
    local ROW = {
        [DETAILS] = DETAILS, [MORE] = _("More actions"), [STATUS] = STATUS,
        [FILES] = sheet and _("Files & folders") or FILES, [COVER] = COVER, [SERIES] = SERIES,
    }
    -- The page Back goes to, for each page that is not opened from More actions.
    local PARENT = { [DETAILS] = "book", [MORE] = "book", [STATUS] = "book", [SERIES] = DETAILS }
    local page = "book"
    local reset_failed_path
    local popup
    local thumbnail, cover_path, cover_file, cover_stamp, from_catalog
    local metadata_path, local_metadata, local_info
    local fallback, fallback_key, missed_stamp
    local function fileStamp(file)
        local attr = file and lfs.attributes(file)
        return attr and table.concat({ attr.size or "", attr.modification or "", attr.ino or "" }, ":")
    end
    -- More in this series: its books, name, grid and page while the sheet is open.
    local series = { page = 1 }
    local function metadata(book, path)
        local info = path and manager.coverbrowser and manager.coverbrowser:getBookInfo(path)
        -- Each lookup returns a fresh row. Compare the fields used in the heading.
        local metadata_changed = (not info) ~= (not local_info)
            or info and (info.title ~= local_info.title or info.authors ~= local_info.authors)
        local_info = info
        if metadata_path ~= path or metadata_changed then
            metadata_path = path
            local_metadata = path and FileManagerBookInfo.getDocProps
                and FileManagerBookInfo.getDocProps({ ui = manager }, path, nil, true)
        end
        if local_info and local_info.ignore_meta then return entry.text end
        return nonempty(local_metadata and local_metadata.title) or nonempty(book and book.title)
                or nonempty(local_info and local_info.title) or entry.text,
            nonempty(local_metadata and local_metadata.authors) or nonempty(book and book.author)
                or nonempty(local_info and local_info.authors)
    end
    -- A waiting book's place in the download queue: the books that download
    -- before it, the running one included. Nothing when none is ahead (the
    -- queue waits for Wi-Fi, for example).
    local function booksAhead(job)
        local ahead = controller:queuePlace(job)
        if not ahead or ahead < 1 then return end
        return ahead == 1 and _("1 book ahead") or T(_("%1 books ahead"), ahead)
    end
    -- The heading's transfer line on the approved sheet.
    local function downloadDetail(job)
        if job.waiting then return joined(_("Storyteller"), _("Waiting"), booksAhead(job)) end
        return _("Storyteller") .. " · " .. (job.progress_label
            and T(_("Downloading %1"), job.progress_label) or _("Downloading"))
    end
    -- Whether the catalog has this book now and the Kobo doesn't. Asked only when the file is gone.
    local function onlyInCatalog()
        if uuid then return true end -- current() has just found it there
        local linked = entry.storyteller_cover_book -- a download's own record too: no proof by itself
        local id = entry.storyteller_uuid or linked and linked.uuid
        if not id then return false end
        local book, path = controller:resolveBook(id, account)
        return book and not path -- with a path it can be the record of another copy
    end
    local function header(p)
        p.header_book, p.header_detail, p.header_cover = nil, nil, nil
        p.header_icon = icon .. "info"
        -- Names the page for the sheet, which keeps a scroll position per page.
        p.page = page
        if page ~= "book" then
            p.title = page == SERIES and series.name or page
            return
        end

        local book, path, job = current()
        local title, author = metadata(book, path)
        if title then title = require("util").fixUtf8(title, "") end
        if author then author = require("util").fixUtf8(author, "") end
        p.title = title
        if not book then return end
        -- Only a book that is not on this device says where it is (R17 K2).
        local source = not path and onlyInCatalog() and _("Storyteller") or nil
        local by = author and author:gsub("%s*\n%s*", ", ")
        p.header_book = true
        p.header_detail = by and source and (by .. " · " .. source) or by or source
        if sheet and job and not path then
            -- The transfer's progress belongs in the heading of the approved sheet.
            p.header_detail = downloadDetail(job)
        end
        p.header_icon = icon .. "book"

        local catalog_book = uuid and book or entry.storyteller_cover_book
        local file = catalog_book and controller:coverFor(catalog_book)
        -- A download can replace the file in place between two rebuilds.
        local stamp = fileStamp(file)
        local local_stamp = not thumbnail and fileStamp(path)
        local indexed = local_info and local_info.has_cover and not local_info.ignore_cover
        if cover_file ~= file or stamp ~= cover_stamp or (cover_path ~= path and not from_catalog)
                or not thumbnail and (not fallback or indexed or missed_stamp ~= local_stamp) then
            if thumbnail then thumbnail:free() end
            thumbnail, from_catalog = coverThumbnail(p, path, file, local_info)
            cover_file, cover_stamp, missed_stamp = file, stamp, local_stamp
        end
        cover_path = path
        -- Keep Hills only until the book changes or its picture arrives.
        local lang = local_info and local_info.language or book.language
        local key = not thumbnail and table.concat({ title or "", by or "", lang or "", path or "" }, "\0")
        if key ~= fallback_key then
            if fallback then fallback:free() end
            fallback, fallback_key = nil, key
            if key then
                local hills = dofile(module_dir .. "/../FernHills.lua")
                fallback = hills.slot(title, by, p:u(p.kobo_sheet and 31 or 44), p:u(p.kobo_sheet and 47 or 60), lang, path)
            end
        end
        p.header_cover = thumbnail or fallback
    end

    local function navigate(next_page, focus)
        page = next_page
        popup.focus_id = focus
        -- This rebuild supersedes a refresh queued by the same tap (a cancel's notice).
        if popup.queued_refresh then
            UIManager:unschedule(popup.queued_refresh)
            popup.queued_refresh = nil
        end
        popup:refresh()
    end
    local function valid(path)
        local _, resolved = current()
        return path == resolved
    end
    local function close()
        popup:close()
    end
    local function refresh()
        close()
        if controller.visible() then chooser:refreshPath() end
    end
    local home_stale = false
    local function statusSet()
        home_stale = true
        popup:refresh()
    end
    local function native(p, spec, name, path, label, sheet_name, show_arrow)
        if not spec then return end
        local enabled = spec.enabled ~= false and not (spec.enabled_func and spec.enabled_func() == false)
        -- The approved sheet shows a native disabled button greyed out; the fallback hides it.
        if not enabled and not sheet then return end
        -- An icon-only plugin button keeps a row, named by its id or icon.
        label = label or nonempty(spec.text_func and spec.text_func()) or nonempty(spec.text) or spec.id or spec.icon
        if not label then return end
        local hold = spec.hold_callback and function()
            if valid(path) then spec.hold_callback() else p:refresh() end
        end
        -- A hold-only button gets a no-op tap, as a stock Button without a callback
        -- (the fallback popup calls its callback unchecked). On the sheet a button
        -- with neither callback is greyed out.
        local tap = (spec.callback or hold or not sheet) and function()
            if not valid(path) then p:refresh() elseif spec.callback then spec.callback() end
        end or nil
        p:action(label, glyph(sheet_name or keyword(label), name), tap, arrow(show_arrow),
            { enabled = enabled, hold = hold, native = true, allow_hold_when_disabled = spec.allow_hold_when_disabled })
    end
    -- CoverBrowser's (and other plugins') buttons for this book, flattened.
    local function addedButtons(path, props)
        local specs = {}
        for _, generate in ipairs(manager.file_dialog_added_buttons or {}) do
            for _, spec in ipairs(generate(path, true, props) or {}) do
                if type(spec) == "table" then specs[#specs + 1] = spec end
            end
        end
        return specs
    end
    -- Subpages return through the heading's Back chevron on the approved sheet.
    local function back(p, target, focus)
        local function go() navigate(target, focus) end
        if sheet then p.back = go else p:action(_("Back"), icon .. "back", go) end
    end
    local function opener(p, target, name)
        p:action(ROW[target], name, function() navigate(target) end)
    end
    local function selectBooks(p, path)
        if not valid(path) then return p:refresh() end
        close()
        -- Dim the book first: Home's select-mode hook (2-clean-library-grid)
        -- already redraws the grid on entry, so it is redrawn once.
        for _, item in ipairs(chooser.item_table) do
            if Actions.localPath(item) == path then item.dim = true end
        end
        local redrawn = false
        local own = rawget(chooser, "updateItems")
        local updateItems = chooser.updateItems
        chooser.updateItems = function(...)
            redrawn = true
            manager.selected_files[path] = true -- the footer drawn now counts it
            return updateItems(...)
        end
        local ok, err = pcall(manager.onToggleSelectMode, manager)
        chooser.updateItems = own
        if not ok then error(err, 0) end
        manager.selected_files[path] = true
        if not redrawn then chooser:updateItems(1, true) end
    end
    local function folderBooks()
        local folder = manager._fern_folder
        return folder and folder.books and folder:books()
    end
    local function moreInSeries(p, path, name)
        if not controller.seriesBooks or not controller:seriesBooks(uuid, path, name, folderBooks(), true) then return end
        p:action(SERIES, glyph("library", "book"), function()
            series.items, series.name = controller:seriesBooks(uuid, path, name, folderBooks())
            if series.items then navigate(SERIES) else p:refresh() end
        end)
    end
    -- A server cover, as Home shows it. The grid frees the image after scaling it.
    local function seriesCover(item)
        local book = item.storyteller_cover_book or item.storyteller_book
        local file = book and controller:coverFor(book)
        if not file then return end
        local ok, image = pcall(RenderImage.renderImageFile, RenderImage, file)
        if ok and image then return image, true end
    end
    -- The grid asks for the download badges but keeps Home's own places of them.
    local series_badges = {
        downloadBadge = function(_, id) return controller:downloadBadge(id) end,
        recordBadge = function() end,
    }
    -- As on Home: a tap opens a book, downloads one that is not on the Kobo, or
    -- shows the Home book sheet of one that is downloading or waiting.
    local function chooseSeriesBook(item)
        local id, path, book, job = item.storyteller_uuid, Actions.localPath(item), nil, nil
        if not path and item.storyteller_book then book, path, job = controller:resolveBook(id, account) end
        if path then
            close()
            if item.storyteller_book then controller:openLocal(path) else filemanagerutil.openFile(manager, path) end
        elseif job then
            Actions.open(chooser, item, controller)
        elseif book then
            controller:startDownload(id, account)
            series.changed(id)
        end
    end
    -- Home's cover grid as the Home folder view has it, else one row per book.
    local function buildSeries(p)
        local folder = sheet and package.loaded.fern_library_folder
        if folder and folder.addGrid then
            if series.grid then series.grid:free() end
            series.grid = folder.addGrid(p, {
                title = series.name, items = series.items, page = series.page, back = true,
                manager = manager, grid = folder.homeGrid(chooser), cover_of = seriesCover, badges = series_badges,
                night_covers = true,
            })
            series.page = series.grid.page
        else
            for _, item in ipairs(series.items) do
                p:action(item.text, glyph("book", "book"), function() chooseSeriesBook(item) end, arrow(false))
            end
        end
        back(p, PARENT[SERIES], ROW[SERIES])
    end
    local function buildLocal(p, book, path)
        if page == "book" then
            p:action(_("Open book"), icon .. "book", function()
                if not valid(path) then return p:refresh() end
                close()
                if uuid then controller:openLocal(path) else filemanagerutil.openFile(manager, path) end
            end, false)
            native(p, manager.collections:genAddToCollectionButton(path, close, refresh),
                "plus", path, sheet and _("Add to collection"), "plus", true)
            opener(p, DETAILS, glyph("list", "info"))
            if DocumentRegistry:hasProvider(path) or BookList.hasBookBeenOpened(path) then
                opener(p, STATUS, glyph("book-check", "book"))
            end
            opener(p, MORE, icon .. "more")
            return
        end

        local supported = DocumentRegistry:hasProvider(path)
        local opened = BookList.hasBookBeenOpened(path)
        local props = (supported or opened) and manager.coverbrowser and manager.coverbrowser:getBookInfo(path)
        local doc = opened and BookList.getDocSettings(path) or path
        if opened and not props then
            props = FileManagerBookInfo.extendProps(doc:readSetting("doc_props"), path)
            props.has_cover = true
        end
        if page == DETAILS then
            local title, author = metadata(book, path)
            author = author or props and props.authors
            if sheet then
                local series = book.series and book.series ~= "" and T(_("%1 series"), book.series)
                p:intro(joined(title, author, series))
            else
                p:row(title, author)
                if book.series and book.series ~= "" then p:row(_("Series"), book.series) end
            end
            native(p, filemanagerutil.genBookInformationButton(doc, props, close), "info", path)
            if supported then
                native(p, filemanagerutil.genBookCoverButton(path, props, close), "book", path)
                native(p, filemanagerutil.genBookDescriptionButton(path, props, close), "info", path)
            end
            moreInSeries(p, path, props and props.series)
        elseif page == MORE then
            p:action(_("Select books"), glyph("list-checks", "check"), function() selectBooks(p, path) end,
                sheet and true or false)
            local annotations = opened and doc:readSetting("annotations")
            if annotations and #annotations > 0 then
                native(p, manager.collections:genBookmarkBrowserButton({[path] = true}, close), "book", path,
                    sheet and _("Browse bookmarks"), "mark")
                native(p, manager.collections:genExportHighlightsButton({[path] = true}, close), "book", path, nil, "pen")
            end
            -- Only a Storyteller download the server still has: it can come back.
            if controller.downloadedBook and controller:downloadedBook(path) then
                p:action(_("Remove download"), glyph("download", "download"), function()
                    if not valid(path) then return p:refresh() end
                    local title = metadata(book, path)
                    close()
                    controller:removeDownload(path, title)
                end, arrow(false))
            end
            opener(p, FILES, icon .. "folder")
            -- Only when an enabled plugin (CoverBrowser) supplies buttons for this book.
            if #addedButtons(path, props) > 0 then opener(p, COVER, glyph("grid", "book")) end
        elseif page == STATUS then
            -- U9: a status stays on this page with the check moved to it; Home's
            -- grid (dithered) repaints once, when the sheet closes.
            for _, spec in ipairs(filemanagerutil.genStatusButtonsRow(doc, statusSet)) do
                native(p, spec, "book", path)
            end
            if opened and hasReadingProgress(doc) then
                p:action(_("Reset reading progress"), glyph("refresh", "book"), function()
                    if not popup.visible or controller.book_popup ~= popup or page ~= STATUS then return end
                    if not valid(path) then return p:refresh() end
                    local ok, saved = pcall(resetReadingProgress, path)
                    if ok and saved then
                        home_stale = true
                        close()
                    else
                        reset_failed_path = path
                        p:refresh()
                    end
                end, false)
                if reset_failed_path == path then
                    p:row(_("Couldn’t reset reading progress."), _("Try again."))
                end
            end
        elseif page == COVER then
            for _, spec in ipairs(addedButtons(path, props)) do native(p, spec, "book", path) end
        elseif page == FILES then
            local function fileAction(label, name, action, sheet_name)
                p:action(label, glyph(sheet_name or keyword(label), name), function()
                    if not valid(path) then return p:refresh() end
                    close()
                    action()
                end, arrow(false))
            end
            fileAction(_("Open with…"), "folder", function() manager:showOpenWithDialog(path) end)
            fileAction(sheet and _("Rename…") or _("Rename"), "folder", function()
                manager:showRenameFileDialog(path, true)
            end)
            fileAction(_("Cut"), "folder", function() manager:cutFile(path) end)
            fileAction(_("Copy"), "folder", function() manager:copyFile(path) end)
            if manager.clipboard then
                fileAction(_("Paste"), "folder", function() manager:pasteFileFromClipboard(path) end)
            end
            if Device:canExecuteScript(path) then
                native(p, filemanagerutil.genExecuteScriptButton(path, close), "folder", path)
            end
            if FileManagerConverter:isSupported(path) then
                native(p, FileManagerConverter:genConvertButton(path, close, refresh), "folder", path)
            end
            if supported or opened then
                native(p, filemanagerutil.genResetSettingsButton(doc, refresh), "sync", path,
                    sheet and _("Reset document settings…"))
            end
            fileAction(_("Delete local book…"), "trash", function()
                manager:showDeleteFileDialog(path, refresh)
            end)
        end
        local previous = page
        back(p, PARENT[previous] or MORE, ROW[previous])
    end

    -- What the last build showed: a progress tick that changes nothing else
    -- only rewrites the heading's transfer line.
    local built
    local function build(p)
        local book, path, job, error_message = current()
        built = { page = page, book = book, path = path, job = job, failure = error_message, cover = cover_file,
            waiting = job and job.waiting or false }
        if not book or (not uuid and not path) then
            p:row(_("Book unavailable"), _("Return to Home and choose the book again."))
        elseif page == SERIES then
            buildSeries(p)
        elseif path then
            buildLocal(p, book, path)
        elseif page == DETAILS then
            if sheet then
                local series = book.series and book.series ~= "" and T(_("%1 series"), book.series)
                p:intro(joined(book.title, book.author, series))
            else
                p:row(book.title, book.author)
                if book.series and book.series ~= "" then p:row(_("Series"), book.series) end
            end
            moreInSeries(p, nil, book.series)
            back(p, PARENT[DETAILS], ROW[DETAILS])
        else
            if job and job.waiting then
                -- A book in the download queue. The approved sheet carries its
                -- place in its heading.
                if not sheet then p:row(_("Waiting"), booksAhead(job)) end
                local _ahead, is_next = controller:queuePlace(job)
                if not is_next then
                    p:action(_("Download next"), upGlyph(), function()
                        controller:downloadNext(uuid, account)
                        navigate("book")
                    end, arrow(false))
                end
                p:action(_("Remove from queue"), glyph("x", "x"), function()
                    controller:removeFromQueue(uuid, account)
                    navigate("book")
                end, arrow(false))
            elseif job then
                -- The approved sheet carries the progress in its heading.
                if not sheet then
                    p:row(_("Downloading"), job.progress_label)
                    local progress = job.progress_label and tonumber(job.progress_label:match("^(%d+)%%$"))
                    if progress then
                        p:add(ProgressWidget:new{
                            width = p.body_width, height = p:u(9), percentage = math.min(1, progress / 100),
                        }, nil, 3)
                    end
                end
                -- Cancels only the download this row was built for: a late tap,
                -- after it ended or another replaced it, just shows the current rows.
                p:action(_("Cancel download"), glyph("download", "x"), function()
                    controller:cancelDownload(uuid, account, job)
                    navigate("book")
                end, arrow(false))
            else
                if error_message then p:row(_("Download failed"), error_message) end
                p:action(_("Download book"), glyph("cloud", "download"), function()
                    controller:startDownload(uuid, account)
                    p:refreshSoon()
                end, sheet and true or false)
            end
            -- The preview drops the details glyph while a transfer is running.
            local details_glyph = glyph("list", "info")
            if job then details_glyph = glyph(nil, "info") end
            opener(p, DETAILS, details_glyph)
        end
    end

    popup = Class:new{
        context = { ui = manager },
        before_rebuild = header,
        build = build,
        focus_id = original_path and _("Open book") or _("Download book"),
        closed = function()
            if thumbnail then thumbnail:free() end
            if fallback then fallback:free() end
            if series.grid then series.grid:free() end
            if controller.book_popup == popup then
                controller.book_popup, controller.book_changed = nil, nil
            end
            if chooser.file_dialog == popup then chooser.file_dialog = nil end
            if home_stale and controller.visible() then chooser:refreshPath() end
        end,
    }
    chooser.file_dialog, controller.book_popup = popup, popup

    -- The series grid calls these on the sheet that holds it.
    local folder_view = package.loaded.fern_library_folder
    function popup:select(item) chooseSeriesBook(item) end
    function popup:hold(item) Actions.open(chooser, item, controller) end
    function popup:turn(delta)
        local view = page == SERIES and series.grid
        if view and view.pages > 1 then
            view.page = (view.page - 1 + delta) % view.pages + 1
            series.page = view.page
            folder_view.refreshGrid(self, view, true)
        end
        return true
    end
    -- The page buttons turn a series of several pages; elsewhere they close the sheet.
    if Device:hasKeys() and Device.input.group.PgFwd then
        popup.key_events.SeriesNext = { { Device.input.group.PgFwd }, is_inactive = true }
        popup.key_events.SeriesPrev = { { Device.input.group.PgBack }, is_inactive = true }
    end
    function popup:onSeriesNext() return self:turn(1) end
    function popup:onSeriesPrev() return self:turn(-1) end
    -- The series page takes one update with the covers' waveform, as the Home folder view does.
    local refreshSheet = popup.refresh
    function popup:refresh()
        local covers = page == SERIES and sheet and folder_view and folder_view.addGrid
        if not covers or not self.visible then
            refreshSheet(self)
        else
            if self.queued_refresh then
                UIManager:unschedule(self.queued_refresh)
                self.queued_refresh = nil
            end
            local old = self:bounds()
            self.visible = false -- a visible sheet asks for an update of its own
            self:rebuild()
            self.visible = true
            UIManager:setDirty("all") -- what a smaller sheet uncovers
            folder_view.refreshGrid(self, series.grid, false, old)
        end
        if self.key_events and self.key_events.SeriesNext then
            local inactive = not (covers and series.grid.pages > 1)
            self.key_events.SeriesNext.is_inactive, self.key_events.SeriesPrev.is_inactive = inactive, inactive
        end
    end
    -- A download of a book on the series page began, went on or ended: its tile alone.
    function series.changed(id)
        local view = page == SERIES and series.grid
        if not view or not popup.visible then return end
        local first, last = view:pageItems()
        for index = 1, #view.items do
            local item = view.items[index]
            if item.storyteller_uuid == id and item.storyteller_book and not item.storyteller_local then
                local _, path = controller:resolveBook(id, account)
                local cached = view.cache[item.path]
                if cached and cached.none and (path or controller:coverFor(item.storyteller_book)) then
                    cached.bb:free()
                    cached, view.cache[item.path] = nil, nil
                end
                if path then -- it is on the Kobo now
                    view.cache[path], view.cache[item.path] = cached, nil
                    item.path, item.storyteller_local = path, true
                end
                if index >= first and index <= last then
                    UIManager:setDirty(popup, function() return "ui", view:screenTile(index), view.has_cover end)
                end
            end
        end
    end
    -- The transfer line when only the progress changed since the last build, else nil.
    local function progressOnly()
        if not built or page ~= "book" or built.page ~= "book" then return end
        local book, path, job, error_message = current()
        if not book or path or not job or book ~= built.book or path ~= built.path or job ~= built.job
                or error_message ~= built.failure or job.waiting or built.waiting then
            -- A waiting book's rows change with its place: rebuild.
            return
        end
        local catalog_book = uuid and book or entry.storyteller_cover_book
        if (catalog_book and controller:coverFor(catalog_book)) ~= built.cover then return end
        return downloadDetail(job)
    end
    controller.book_changed = function(changed)
        -- The series page has no line for a failure, so Home's own notice shows it.
        if page == SERIES then return series.changed(changed) end
        if changed ~= uuid then return end
        if not sheet then popup:refreshSoon(); return true end
        -- Coalesced like refreshSoon (and dropped by a rebuild or close), but a
        -- progress tick refreshes only the heading's transfer line.
        if not popup.visible or popup.queued_refresh then return true end
        popup.queued_refresh = function()
            popup.queued_refresh = nil
            local detail = progressOnly()
            if not (detail and popup:updateDetail(detail)) then popup:refresh() end
        end
        UIManager:nextTick(popup.queued_refresh)
        return true
    end
    UIManager:show(popup)
    return true
end

function Actions.tap(chooser, entry, controller)
    if not entry.is_file then return false end
    if chooser.ui.selected_files then
        if Actions.localPath(entry) then chooser:onFileSelect(entry) end
        return true
    end
    if not entry.storyteller_book then return false end
    local uuid, account = entry.storyteller_uuid, controller.state
    local book, path, job = controller:resolveBook(uuid, account)
    if path then controller:openLocal(path)
    elseif job or not book then Actions.open(chooser, entry, controller)
    else controller:startDownload(uuid, account) end
    return true
end

-- Choose another edition (StorytellerHome.lua) opens the chosen book's Home book sheet.
package.loaded.fern_storyteller_book_actions = Actions
return Actions
