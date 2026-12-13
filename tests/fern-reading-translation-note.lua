-- run-host: {patches}/2-fern-reading-annotations.lua {patches}/2-fern-dialogs-quiet.lua
-- Host test: the translator's "Save to note" with a kept note draft
-- (feasibility R3-7). The reading wrapper passes the note's draft key also
-- when text is handed in, so the shared drafts (2-fern-dialogs-quiet.lua)
-- give back the draft with the translation after it: neither is lost. The
-- editor is built as stock's setBookmarkNote builds it (readerbookmark.lua:
-- 1375-1400: a saved note, a blank line, the handed-in text).
local reading_patch = assert(arg[1], "pass the reading annotations patch path")
local quiet_patch = assert(arg[2], "pass the dialogs quiet patch path")
local failures, checks = 0, 0
local function check(cond, msg)
    checks = checks + 1
    if not cond then failures = failures + 1; print("FAIL " .. msg) end
end
local function eq(a, b, msg) check(a == b, ("%s: expected %q, got %q"):format(msg, tostring(b), tostring(a))) end

package.loaded["ui/uimanager"] = { show = function() end, setDirty = function() end }
package.loaded["ui/event"] = { new = function(_, name, args) return { name = name, args = args } end }
package.loaded.logger = { warn = function() end }
package.loaded.gettext = setmetatable({}, { __call = function(_, t) return t end })
local settings = {}
G_reader_settings = {
    isTrue = function(_, k) return settings[k] == true end,
    hasNot = function(_, k) return settings[k] == nil end,
}

-- InputDialog with an inherited new that runs init, as KOReader's.
local InputDialog = {}
InputDialog.__index = InputDialog
function InputDialog:extend(o) o = o or {}; o.__index = o; return setmetatable(o, self) end
function InputDialog:new(o)
    o = setmetatable(o or {}, self)
    o:init()
    return o
end
function InputDialog:init()
    self.button_table = { getButtonById = function(_, id)
        if id == "close" then return self.cancel_button end
    end }
end
function InputDialog:getInputText() return self.input end
function InputDialog:onCloseWidget() end
package.loaded["ui/widget/inputdialog"] = InputDialog
package.loaded["ui/widget/textviewer"] = setmetatable({}, { __index = { new = function(_, o) return o end } })

local opened
local ReaderBookmark = {}
function ReaderBookmark:setBookmarkNote(index, _is_new, new_note)
    local annotation = self.ui.annotation.annotations[index]
    local input_text = annotation.note
    if new_note then
        input_text = input_text and (input_text .. "\n\n" .. new_note) or new_note
    end
    local dialog
    dialog = { title = "Edit note", input = input_text }
    dialog.cancel_button = { callback = function() dialog.cancelled = true end }
    opened = InputDialog:new(dialog)
    return opened
end
package.loaded["apps/reader/modules/readerbookmark"] = ReaderBookmark

local Q = dofile(quiet_patch)
local M = dofile(reading_patch)
check(type(Q.restore) == "function", "shared drafts loaded")
check(type(M.joinHandedIn) == "function", "reading join published")

local function reader(note)
    local a = { drawer = "lighten", text = "shore", note = note, page = "/body/p[3]", pos0 = "/p[3].1", pos1 = "/p[3].6" }
    local ui = { document = { file = "/books/sea.epub" }, annotation = { annotations = { a } } }
    ui.bookmark = setmetatable({ ui = ui }, { __index = ReaderBookmark })
    return ui
end

-- 1. No saved note, a draft typed and cancelled, then a translation saved.
local ui = reader(nil)
ui.bookmark:setBookmarkNote(1)
opened.input = "my thought"
opened.button_table:getButtonById("close").callback()
eq(opened.cancelled, true, "draft: stock Cancel ran")
ui.bookmark:setBookmarkNote(1, false, "la orilla")
eq(opened.input, "my thought\n\nla orilla", "no saved note: the draft, a blank line, the translation")

-- 2. A saved note, a changed draft, then a translation saved.
Q.drafts = Q.drafts or {}
for k in pairs(Q.drafts) do Q.drafts[k] = nil end
ui = reader("a note")
ui.bookmark:setBookmarkNote(1)
opened.input = "a note, longer"
opened.button_table:getButtonById("close").callback()
ui.bookmark:setBookmarkNote(1, false, "la orilla")
eq(opened.input, "a note, longer\n\nla orilla", "saved note: the draft, then stock's blank line and the translation")

-- 3. No draft: the translation as stock builds it.
for k in pairs(Q.drafts) do Q.drafts[k] = nil end
ui = reader(nil)
ui.bookmark:setBookmarkNote(1, false, "la orilla")
eq(opened.input, "la orilla", "no draft: the translation alone")
ui = reader("a note")
ui.bookmark:setBookmarkNote(1, false, "la orilla")
eq(opened.input, "a note\n\nla orilla", "no draft, saved note: stock's text")

-- 4. A plain Edit note still gets its draft back.
for k in pairs(Q.drafts) do Q.drafts[k] = nil end
ui = reader(nil)
ui.bookmark:setBookmarkNote(1)
opened.input = "half a thought"
opened.button_table:getButtonById("close").callback()
ui.bookmark:setBookmarkNote(1)
eq(opened.input, "half a thought", "plain Edit note: the draft back")

-- 5. Blocking V2: a saved note with an unsaved draft, then Translate ›
--    Save to note and Cancel. The next plain Edit note still shows the draft
--    (before: the saved note, the draft hidden behind it).
for k in pairs(Q.drafts) do Q.drafts[k] = nil end
ui = reader("a note")
ui.bookmark:setBookmarkNote(1)
opened.input = "a note, my draft"
opened.button_table:getButtonById("close").callback()
ui.bookmark:setBookmarkNote(1, false, "la orilla")
eq(opened.input, "a note, my draft\n\nla orilla", "V2: Save to note shows the draft and the translation")
opened.button_table:getButtonById("close").callback()
ui.bookmark:setBookmarkNote(1)
eq(opened.input, "a note, my draft", "V2: Cancel, then Edit note: the draft, not the saved note")
-- The same with an edit in the translation editor: that edit is the draft,
-- and the plain editor finds it.
ui.bookmark:setBookmarkNote(1, false, "la orilla")
opened.input = "a note, my draft\n\nthe shore"
opened.button_table:getButtonById("close").callback()
ui.bookmark:setBookmarkNote(1)
eq(opened.input, "a note, my draft\n\nthe shore", "V2: an edited translation editor's text is kept")
-- No saved note: the same, from an empty start.
for k in pairs(Q.drafts) do Q.drafts[k] = nil end
ui = reader(nil)
ui.bookmark:setBookmarkNote(1)
opened.input = "my thought"
opened.button_table:getButtonById("close").callback()
ui.bookmark:setBookmarkNote(1, false, "la orilla")
opened.button_table:getButtonById("close").callback()
ui.bookmark:setBookmarkNote(1)
eq(opened.input, "my thought", "V2, no saved note: Cancel, then Edit note: the draft")

-- 6. Blocking K6: all the text of a saved note deleted, then Cancel. The
--    next Edit note opens empty (the change kept), not with the old text.
for k in pairs(Q.drafts) do Q.drafts[k] = nil end
ui = reader("a note")
ui.bookmark:setBookmarkNote(1)
opened.input = ""
opened.button_table:getButtonById("close").callback()
ui.bookmark:setBookmarkNote(1)
eq(opened.input, "", "K6: an emptied note reopens empty")
-- An unchanged note leaves no draft behind.
for k in pairs(Q.drafts) do Q.drafts[k] = nil end
ui.bookmark:setBookmarkNote(1)
opened.button_table:getButtonById("close").callback()
check(next(Q.drafts) == nil, "K6: Cancel without a change keeps no draft")

-- 7. Off: stock, no draft involved.
ui = reader(nil)
settings.kobo_reader_sheets_off = true
ui.bookmark:setBookmarkNote(1, false, "la orilla")
eq(opened.input, "la orilla", "off: stock text")
check(opened.draft_key == nil, "off: no draft key")

print(("%d checks, %d failures"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
