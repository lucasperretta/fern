-- The Home book sheet for one book on the Kobo and one in the Storyteller catalog, over stand-ins for the file
-- manager, stock's book list and the download controller. Ask for it after T.koreader({ ui = "stock" }).
--   local B = T.use("book-sheet")
--   B.files[path]        "opened" or "new"; nothing for a file that is gone. B.path is the book on the Kobo
--   B.openLocal()        its sheet, B.openCloud()  the one of the catalog's book; both return it
--   B.asPopup(fn)        runs fn without Home's sheets: the book actions then use the plain popup
--   B.manager, B.chooser the FileManager and its list; B.ran  what they were asked to do, in order
--   B.controller         resolveBook() answers B.local_path, B.job and B.failure
return function(T)
    local S = T.use("sheets")
    local spec = S.spec
    local B = { path = "/Books/Tides of Verdance.epub", files = {}, ran = {}, cancels = {}, starts = 0,
        catalog = { title = "Tides of Ember", author = "E. L. Fernsby", uuid = "ember" } }
    B.files[B.path] = "opened"
    local function note(...) B.ran[#B.ran + 1] = table.concat({ ... }, " ") end

    local lfs = require("libs/libkoreader-lfs")
    local attributes = lfs.attributes
    function lfs.attributes(path, field)
        if B.files[path] then return field == "mode" and "file" or { mode = "file" } end
        return attributes(path, field)
    end
    T.module("ui/widget/booklist", {
        getBookStatusString = function(status) return ({ reading = "Reading", abandoned = "On hold", complete = "Finished" })[status] end,
        hasBookBeenOpened = function(path) return B.files[path] == "opened" end,
        getDocSettings = function() return { readSetting = function(_, key) return key == "annotations" and { {} } or nil end } end })
    T.module("document/documentregistry", { hasProvider = function() return true end })
    T.module("apps/filemanager/filemanagerconverter", { isSupported = function() return false end })
    T.module("apps/filemanager/filemanagerbookinfo", {
        getDocProps = function() return { title = "Tides of Verdance", authors = "E. L. Fernsby" } end,
        extendProps = function(props) return props or {} end })
    local function button(text) return function() return { text = text, callback = function() note(text) end } end end
    B.util = T.module("apps/filemanager/filemanagerutil", {
        openFile = function(_, path) note("open", path) end,
        genStatusButtonsRow = function(_, done)
            return { { text = "Reading  ✓", enabled = false, callback = done },
                { text = "On hold", callback = function() note("On hold"); done() end },
                { text = "Finished", callback = function() note("Finished"); done() end } }
        end,
        genBookInformationButton = button("Book information"), genBookCoverButton = button("Book cover"),
        genBookDescriptionButton = button("Book description"), genResetSettingsButton = button("Reset"),
        genExecuteScriptButton = button("Execute") })
    T.k.device.canExecuteScript = function() return false end

    B.manager = {
        collections = { genAddToCollectionButton = function() return spec("Collections…") end,
            genExportHighlightsButton = function() return spec("Export highlights") end,
            genBookmarkBrowserButton = function() return spec("Bookmarks") end },
        file_dialog_added_buttons = { function() return { spec("Ignore cover"), spec("Refresh cached book information") } end },
        onToggleSelectMode = function(self) note("select"); self.selected_files = {} end,
        showOpenWithDialog = function(_, path) note("open with", path) end,
        showRenameFileDialog = function(_, path, is_file) note("rename", path, tostring(is_file)) end,
        showDeleteFileDialog = function(_, path, after) note("delete", path); B.after_delete = after end,
        cutFile = function(_, path) note("cut", path) end,
        copyFile = function(_, path) note("copy", path) end,
        pasteFileFromClipboard = function(_, path) note("paste", path) end,
    }
    B.chooser = { ui = B.manager, item_table = {}, updateItems = function() end, refreshPath = function() note("refresh") end }
    B.controller = { state = {}, visible = function() return true end, hideSearchKeyboard = function() end, coverFor = function() end,
        openLocal = function(_, path) note("open from Storyteller", path) end,
        resolveBook = function() return B.catalog, B.local_path, B.job, B.failure end,
        startDownload = function() B.starts = B.starts + 1 end,
        cancelDownload = function(_, _uuid, _account, expected) -- as the real one: only the download that still runs
            if not B.job or B.job ~= expected then return end
            B.cancels[#B.cancels + 1] = expected
            B.job = nil
            return true
        end }
    local folder = T.repo .. "/patches/storyteller-home"
    B.Actions = assert(loadfile(folder .. "/StorytellerBookActions.lua"))(folder)
    B.entry = { is_file = true, path = B.path, text = "Tides of Verdance" }
    B.cloud = { is_file = true, storyteller_book = B.catalog, storyteller_uuid = "ember", text = "Tides of Ember" }
    function B.openLocal() assert(B.Actions.open(B.chooser, B.entry, B.controller)); return S.top() end
    function B.openCloud() assert(B.Actions.open(B.chooser, B.cloud, B.controller)); return S.top() end
    function B.asPopup(fn)
        local sheets = package.loaded.kobo_home_sheets
        package.loaded.kobo_home_sheets = nil
        fn()
        package.loaded.kobo_home_sheets = sheets
    end
    return B
end
