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
    -- Reread on confirmation. The sheet may have been open while metadata changed.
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
    -- List rows on the approved sheet take the preview's keyword glyph, or none.
    local function keyword(label)
        local sheets = package.loaded.kobo_home_sheets
        return sheets and sheets.semantic and sheets.semantic(label) or nil
    end
    -- A short muted line under the heading on the sheet; a row in the fallback popup.
    local function intro(p, text, detail)
        if sheet then p:intro(detail and (text .. " · " .. detail) or text) else p:row(text, detail) end
    end
    -- Sheet rows show a chevron only when they open further choices; the fallback
    -- popup keeps its previous chevrons (nil).
    local function arrow(opens)
        if sheet then return opens or false end
    end
    local DETAILS, MORE, STATUS = _("Book details"), _("Book actions"), _("Reading status")
    local ANNOTATIONS, FILES, COVER = _("Highlights & bookmarks"), _("File actions"), _("Cover & metadata")
    local CANCEL = _("Cancel this download?")
    local RESET = _("Reset reading progress?")
    local RESET_PROGRESS = _("Reset reading progress…")
    -- The row that opens each page, by page. Back from a page focuses that row, so
    -- this is the one place a page's row label is spelled (sheet and fallback alike).
    local ROW = {
        [DETAILS] = DETAILS, [MORE] = _("More actions"), [STATUS] = STATUS, [ANNOTATIONS] = ANNOTATIONS,
        [FILES] = sheet and _("Files & folders") or FILES, [COVER] = COVER,
    }
    local page, expected = "book", nil
    local reset_path, reset_linked, reset_failed
    local popup
    local thumbnail, cover_path, cover_file, cover_initialized, from_catalog
    local metadata_path, local_metadata, local_info
    local function metadata(book, path)
        if metadata_path ~= path then
            metadata_path = path
            local_info = path and manager.coverbrowser and manager.coverbrowser:getBookInfo(path)
            local_metadata = path and FileManagerBookInfo.getDocProps
                and FileManagerBookInfo.getDocProps({ ui = manager }, path, nil, true)
        end
        return nonempty(local_metadata and local_metadata.title) or nonempty(book and book.title)
                or nonempty(local_info and local_info.title) or entry.text,
            nonempty(local_metadata and local_metadata.authors) or nonempty(book and book.author)
                or nonempty(local_info and local_info.authors)
    end
    -- The heading's transfer line on the approved sheet.
    local function downloadDetail(job)
        return _("Storyteller") .. " · " .. (job.progress_label
            and T(_("Downloading %1"), job.progress_label) or _("Downloading"))
    end
    local function header(p)
        p.header_book, p.header_detail, p.header_cover = nil, nil, nil
        p.header_icon = icon .. "info"
        -- Names the page for the sheet, which keeps a scroll position per page.
        p.page = page
        if page ~= "book" then
            p.title = page
            -- The download finished or stopped while the question was open:
            -- the page no longer asks it.
            if page == CANCEL then
                local _book, path, job = current()
                if not (job == expected and not path) then p.title = _("Download ended") end
            end
            return
        end

        local book, path, job = current()
        local title, author = metadata(book, path)
        p.title = title
        if not book then return end
        -- Only a book that is not on this device says where it is (R17 K2).
        local source = not path and _("Storyteller") or nil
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
        if not cover_initialized or cover_file ~= file or (cover_path ~= path and not from_catalog) then
            if thumbnail then thumbnail:free() end
            thumbnail, from_catalog = coverThumbnail(p, path, file, local_info)
            cover_file, cover_initialized = file, true
        end
        cover_path = path
        p.header_cover = thumbnail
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
            p:action(_("Select books"), glyph("list-checks", "check"), function()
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
                    return updateItems(...)
                end
                local ok, err = pcall(manager.onToggleSelectMode, manager)
                chooser.updateItems = own
                if not ok then error(err, 0) end
                manager.selected_files[path] = true
                if not redrawn then chooser:updateItems(1, true) end
            end, sheet and true or false)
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
        elseif page == MORE then
            if supported or opened then
                opener(p, STATUS, glyph("book-check", "book"))
            end
            local annotations = opened and doc:readSetting("annotations")
            if annotations and #annotations > 0 then
                opener(p, ANNOTATIONS, glyph("pen", "book"))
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
                p:action(RESET_PROGRESS, glyph("refresh", "book"), function()
                    if not valid(path) then return p:refresh() end
                    reset_path, reset_failed = path, false
                    reset_linked = entry.storyteller_uuid or doc:readSetting("storyteller_book_uuid")
                    navigate(RESET, _("Keep progress"))
                end, arrow(true))
            end
        elseif page == ANNOTATIONS then
            native(p, manager.collections:genBookmarkBrowserButton({[path] = true}, close), "book", path,
                sheet and _("Browse bookmarks"))
            native(p, manager.collections:genExportHighlightsButton({[path] = true}, close), "book", path)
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
        back(p, (previous == DETAILS or previous == MORE) and "book" or MORE, ROW[previous])
    end

    -- What the last build showed: a progress tick that changes nothing else
    -- only rewrites the heading's transfer line.
    local built
    local function build(p)
        local book, path, job, error_message = current()
        built = { page = page, book = book, path = path, job = job, failure = error_message, cover = cover_file }
        if not book or (not uuid and not path) then
            p:row(_("Book unavailable"), _("Return to Home and choose the book again."))
        elseif page == RESET then
            if path == reset_path then
                intro(p, _("Start this book from the beginning on this Kobo. Highlights and bookmarks are kept."))
                if reset_linked then
                    intro(p, _("A synced reading position may be restored from Storyteller."))
                end
                if reset_failed then p:row(_("Couldn’t reset reading progress."), _("Try again.")) end
                p:action(_("Keep progress"), glyph("back", "back"), function()
                    navigate(STATUS, RESET_PROGRESS)
                end, arrow(false))
                p:action(_("Reset reading progress"), glyph("check", "check"), function()
                    if not popup.visible or controller.book_popup ~= popup or page ~= RESET then return end
                    if not valid(reset_path) then return p:refresh() end
                    local ok, saved = pcall(resetReadingProgress, reset_path)
                    if ok and saved then
                        home_stale = true
                        close()
                    else
                        reset_failed = true
                        p:refresh()
                    end
                end, arrow(false))
                if sheet then p.back = function() navigate(STATUS, RESET_PROGRESS) end end
            else
                p:row(_("Book unavailable"), _("Return to Home and choose the book again."))
                back(p, "book")
            end
        elseif page == CANCEL then
            if job == expected and not path then
                intro(p, sheet and T(_("The partial download of %1 will be discarded."), book.title)
                    or _("Canceling discards this transfer’s partial download."))
                -- The approved gallery (actions.html) gives both answers the
                -- download glyph and a chevron.
                p:action(_("Keep downloading"), glyph("download", "back"), function()
                    navigate("book", _("Cancel download…"))
                end)
                p:action(_("Cancel download"), glyph("download", "check"), function()
                    controller:cancelDownload(uuid, account, expected)
                    navigate("book")
                end)
                if sheet then p.back = function() navigate("book", _("Cancel download…")) end end
            else
                p:row(_("This download already finished or stopped."))
                back(p, "book")
            end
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
            back(p, "book", ROW[DETAILS])
        else
            if job then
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
                p:action(_("Cancel download…"), glyph("download", "x"), function()
                    expected = job
                    navigate(CANCEL, _("Keep downloading"))
                end)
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
            if controller.book_popup == popup then
                controller.book_popup, controller.book_changed = nil, nil
            end
            if chooser.file_dialog == popup then chooser.file_dialog = nil end
            if home_stale and controller.visible() then chooser:refreshPath() end
        end,
    }
    chooser.file_dialog, controller.book_popup = popup, popup
    -- The transfer line when only the progress changed since the last build, else nil.
    local function progressOnly()
        if not built or page ~= "book" or built.page ~= "book" then return end
        local book, path, job, error_message = current()
        if not book or path or not job or book ~= built.book or path ~= built.path or job ~= built.job
                or error_message ~= built.failure then
            return
        end
        local catalog_book = uuid and book or entry.storyteller_cover_book
        if (catalog_book and controller:coverFor(catalog_book)) ~= built.cover then return end
        return downloadDetail(job)
    end
    controller.book_changed = function(changed)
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

return Actions
