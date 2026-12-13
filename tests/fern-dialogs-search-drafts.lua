-- run-host: {patches}/2-fern-dialogs-quiet.lua
-- Host test: Find in book, bookmark search and file search keep what was
-- typed when closed with Cancel (gallery finding K6, rule U3). Each stock
-- method builds its InputDialog inside the method, as stock's does
-- (readersearch.lua:294, readerbookmark.lua:1525, filemanagerfilesearcher.lua:65):
-- Cancel keeps a draft, the next open shows it, a search clears it. Find in
-- book and bookmark search keep one draft per book.
local quiet_patch = assert(arg[1], "pass the dialogs quiet patch path")
local failures, checks = 0, 0
local function check(cond, msg)
    checks = checks + 1
    if not cond then failures = failures + 1; print("FAIL " .. msg) end
end
local function eq(a, b, msg) check(a == b, ("%s: expected %q, got %q"):format(msg, tostring(b), tostring(a))) end

package.loaded.logger = { warn = function() end }
package.loaded.gettext = setmetatable({}, { __call = function(_, t) return t end })
G_reader_settings = { hasNot = function() return true end, isTrue = function() return false end }

-- InputDialog: new runs init; close runs onCloseWidget, as UIManager:close does.
local InputDialog = {}
InputDialog.__index = InputDialog
function InputDialog:new(o)
    o = setmetatable(o or {}, self)
    o:init()
    return o
end
function InputDialog:init()
    local this = self
    self.button_table = { getButtonById = function(_, id)
        for _, b in ipairs(this.buttons[1]) do if b.id == id then return b end end
    end }
end
function InputDialog:getInputText() return self.input end
function InputDialog:onCloseWidget() end
package.loaded["ui/widget/inputdialog"] = InputDialog
local function close(dialog) dialog:onCloseWidget() end

local opened
local function dialogWith(input, on_search)
    local dialog
    dialog = InputDialog:new{ input = input, buttons = { {
        { text = "Cancel", id = "close", callback = function() close(dialog) end },
        { text = "Search", callback = function() if on_search then on_search(dialog) end; close(dialog) end },
    } } }
    opened = dialog
    return dialog
end

local ReaderSearch = {}
function ReaderSearch:onShowFulltextSearchInput(search_string)
    self.input_dialog = dialogWith(search_string or self.last_search_text or "")
end
local ReaderBookmark = {}
function ReaderBookmark:onSearchBookmark() dialogWith(nil) end
local FileSearcher = {}
function FileSearcher:onShowFileSearch(search_string) dialogWith(search_string or FileSearcher.search_string) end
package.loaded["apps/reader/modules/readersearch"] = ReaderSearch
package.loaded["apps/reader/modules/readerbookmark"] = ReaderBookmark
package.loaded["apps/filemanager/filemanagerfilesearcher"] = FileSearcher

local Q = dofile(quiet_patch)
check(type(Q.withDraftKey) == "function", "shared drafts loaded")

local function reader(file)
    local ui = { document = { file = file } }
    return setmetatable({ ui = ui }, { __index = ReaderSearch }),
        setmetatable({ ui = ui }, { __index = ReaderBookmark })
end
local search, bookmarks = reader("/books/a.epub")
local search_b = reader("/books/b.epub")

-- Find in book: typed, Cancel, reopened.
search:onShowFulltextSearchInput()
opened.input = "harbo"
opened.button_table:getButtonById("close").callback()
search:onShowFulltextSearchInput()
eq(opened.input, "harbo", "Find in book: Cancel keeps the typed text")
-- Explicit queries take precedence when the draft started empty or
-- the selected text happens to start with the draft's original query.
search:onShowFulltextSearchInput("shore")
eq(opened.input, "shore", "explicit selection does not append to a draft from empty")
search:onShowFulltextSearchInput()
eq(opened.input, "harbo", "opening a different query leaves the draft available")
-- Another book has its own field.
search_b:onShowFulltextSearchInput()
eq(opened.input, "", "Find in book: another book starts empty")
opened.button_table:getButtonById("close").callback()
-- A search uses the text: no draft afterwards.
search:onShowFulltextSearchInput()
opened.buttons[1][2].callback()
search.last_search_text = "harbo"
search:onShowFulltextSearchInput()
eq(opened.input, "harbo", "Find in book: after a search, stock's last search")
opened.input = ""
opened.button_table:getButtonById("close").callback()
search:onShowFulltextSearchInput()
eq(opened.input, "", "Find in book: a cleared field stays cleared")
-- Opened from a selection: the selected text wins over an older draft.
search:onShowFulltextSearchInput("shore")
eq(opened.input, "shore", "Find in book from a selection: the selection")

-- Bookmark search.
bookmarks:onSearchBookmark()
opened.input = "storm"
opened.button_table:getButtonById("close").callback()
bookmarks:onSearchBookmark()
eq(opened.input, "storm", "bookmark search: Cancel keeps the typed text")
opened.buttons[1][2].callback()
bookmarks:onSearchBookmark()
eq(opened.input, "", "bookmark search: a search clears the draft")

-- File search.
local fs = setmetatable({}, { __index = FileSearcher })
fs:onShowFileSearch()
opened.input = "tide"
opened.button_table:getButtonById("close").callback()
fs:onShowFileSearch()
eq(opened.input, "tide", "file search: Cancel keeps the typed text")

fs:onShowFileSearch("new query")
eq(opened.input, "new query", "explicit file search does not append to a draft from empty")
-- Without a book (no document), the stock method runs with no draft.
local nobook = setmetatable({ ui = {} }, { __index = ReaderSearch })
nobook:onShowFulltextSearchInput()
check(opened.draft_key == nil, "no book: no draft key")

print(("%d checks, %d failures"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
