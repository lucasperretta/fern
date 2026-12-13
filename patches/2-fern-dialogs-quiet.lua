--[[
Fern keeps the shared dialogs out of the reader's way (R18, U2 and U3).

1. No setting-changed toasts by default. Stock shows a top toast after a
   value set from its bottom menu's "more" editor or from a gesture
   ("Font size set to: 22.", "Frontlight intensity set to: 12."): the
   change is its own feedback, and each toast costs two refreshes over the
   page. While the reader hasn't chosen a level in Settings › Notifications,
   only the notices stock marks "always show" appear, plus the few whose
   result nothing on screen shows (`M.KEPT`: touch input off, a setting that
   works in the background, a long wait starting). A level chosen there
   still applies as in stock.

2. Closing a text field keeps what was typed, for the field it was typed in.
   A caller that knows what the field edits passes `draft_key` (any string,
   one per edited thing: the reading tools pass one per annotation) to
   InputDialog or MultiInputDialog. Cancel, or the second tap outside (which
   stock maps to Cancel), keeps the changed text as a draft for the session;
   the next dialog with the same key opens with it. Saving clears it.
   Without a key no draft is kept: a title and a starting text don't say
   which note or file a field belongs to, so a draft could reappear on
   another one. Password fields are never kept.
   For a field stock creates inside a function (Rename, New folder):
       M.withDraftKey(key, fn, ...)  -- the dialogs fn opens take `key`
]]
local logger = require("logger")

local M = { drafts = {} }

-- 1. Toasts
do
    local ok, Notification = pcall(require, "ui/widget/notification")
    if ok and type(Notification) == "table" and Notification.notify then
        local KEY = "notification_sources_to_show_mask"
        -- Stock messages (their gettext ids) whose result nothing on screen
        -- shows, so the toast is the only answer (K2): they stay.
        M.KEPT = {
            "Disabled touch input", "Restored touch input",
            "Current location added to history.", "Page pinned",
            "RTL page turning.", "LTR page turning.",
            "Increasing font size…", "Decreasing font size…",
            "Auto progress sync: on", "Auto progress sync: off",
            "Statistics enabled", "Statistics disabled",
            "Ignore long-press on corners: on", "Ignore long-press on corners: off",
            "Annotations exported", "Book metadata saved.", "Book added to download list",
        }
        local kept
        local function isKept(text)
            if not kept then
                kept = {}
                local okg, gettext = pcall(require, "gettext")
                for _, id in ipairs(M.KEPT) do
                    kept[id] = true
                    if okg then kept[gettext(id)] = true end
                end
            end
            return type(text) == "string" and kept[text] == true
        end
        local notify = Notification.notify
        function Notification:notify(text, source, refresh_after)
            if G_reader_settings:hasNot(KEY) then
                source = source or self.notify_source
                if source ~= Notification.SOURCE_ALWAYS_SHOW and not isKept(text) then return false end
            end
            return notify(self, text, source, refresh_after)
        end
        -- The Settings › Notifications page reads this default to mark the
        -- current level: it now shows "no notifications" until one is chosen.
        Notification.SOURCE_DEFAULT = Notification.SOURCE_NONE
    end
end

-- 2. Drafts, by the caller's `draft_key` only.
do
    local ok, InputDialog = pcall(require, "ui/widget/inputdialog")
    if ok and type(InputDialog) == "table" and InputDialog.init then
        local pending = {}
        -- Every InputDialog created while fn(...) runs, without a key of its
        -- own, takes `key`.
        function M.withDraftKey(key, fn, ...)
            pending[#pending + 1] = key
            local results = { n = 0 }
            local function keep(...)
                results.n = select("#", ...)
                for i = 1, results.n do results[i] = (select(i, ...)) end
            end
            keep(pcall(fn, ...))
            table.remove(pending)
            if not results[1] then error(results[2], 0) end
            return unpack(results, 2, results.n)
        end
        -- The text a dialog opens with, given the kept draft and the caller's
        -- starting text. A draft is kept with the text it started from:
        -- - the caller starts from that same text: the draft comes back;
        -- - a note caller adds to it (a translation saved to the note): the
        --   draft comes back with the caller's addition after it;
        -- - anything else: the caller's text wins (the draft was about an
        --   older text), and nothing the caller brings is dropped.
        -- The second result, when the draft came back, is the text the draft
        -- started from: a draft kept from this dialog stays tied to it, so
        -- the plain editor (which starts from that text) still finds it.
        function M.restore(draft, input, search)
            if type(draft) == "string" then draft = { text = draft, from = input } end
            if type(draft) ~= "table" or type(draft.text) ~= "string" then return input end
            local from = draft.from or ""
            if input == from then return draft.text, from end
            if not search and #input > #from and input:sub(1, #from) == from then
                return draft.text .. input:sub(#from + 1), from
            end
            return input
        end

        local function keyOf(dialog)
            if dialog.draft_key == nil and #pending > 0 then dialog.draft_key = pending[#pending] end
            local key = dialog.draft_key
            if key == nil or key == false or key == "" then return nil end
            return tostring(key)
        end
        M.keyOf = keyOf
        -- What the dialog holds now, in the shape a draft is kept: a string
        -- for one field, a list for several (password fields left out); nil
        -- when nothing changed.
        local function snapshot(dialog)
            if dialog.fields then
                local okf, texts = pcall(dialog.getFields, dialog)
                if not okf or type(texts) ~= "table" then return nil end
                local copy, changed = {}, false
                for i, field in ipairs(dialog.fields) do
                    if field.text_type ~= "password" then
                        copy[i] = texts[i]
                        if texts[i] ~= (dialog._fern_draft_from[i] or "") then changed = true end
                    end
                end
                return changed and copy or nil
            end
            local okt, text = pcall(dialog.getInputText, dialog)
            if not (okt and type(text) == "string") then return nil end
            -- Opened with a kept draft and left as it opened: that draft
            -- stays as it was (a translation handed in and cancelled does
            -- not replace it).
            if dialog._fern_draft_opened ~= nil and text == dialog._fern_draft_opened then
                return dialog._fern_draft_prev
            end
            -- Any change counts, an emptied field too: a note whose text was
            -- all deleted reopens empty, not with the old text.
            local from = dialog._fern_draft_from or ""
            if text ~= from then return { text = text, from = from } end
        end

        local init = InputDialog.init
        function InputDialog:init(...)
            -- init runs again on every re-layout (keyboard height, rotation):
            -- the draft is looked up once, on the first build. MultiInputDialog
            -- runs this too; its fields are filled in its own init, below.
            if not self._fern_draft_seen then
                self._fern_draft_seen = true
                local key = keyOf(self)
                if key and not self.fields and self.text_type ~= "password" then
                    self._fern_draft_key = key
                    self._fern_draft_from = self.input or ""
                    local draft = M.drafts[key]
                    local search = key == "file-search" or key:sub(1, 5) == "find\0"
                        or key:sub(1, 16) == "bookmark-search\0"
                    local restored, base = M.restore(draft, self.input or "", search)
                    self.input = restored
                    if base ~= nil then
                        self._fern_draft_from = base
                        self._fern_draft_prev = draft
                        self._fern_draft_opened = restored
                    end
                end
            end
            local result = init(self, ...)
            local key = self._fern_draft_key
            local close = key and self.button_table and self.button_table.getButtonById
                and self.button_table:getButtonById("close")
            if close and close.callback and not close._fern_draft then
                local cancel = close.callback
                close._fern_draft = true
                close.callback = function(...)
                    M.drafts[key] = snapshot(self)
                    self._fern_cancelled = true
                    return cancel(...)
                end
            end
            return result
        end
        local onCloseWidget = InputDialog.onCloseWidget
        function InputDialog:onCloseWidget(...)
            -- Closed any other way (a Save, Search or Go button): the text was
            -- used, so no draft is left behind.
            if self._fern_draft_key and not self._fern_cancelled then
                M.drafts[self._fern_draft_key] = nil
            end
            return onCloseWidget(self, ...)
        end

        local okm, MultiInputDialog = pcall(require, "ui/widget/multiinputdialog")
        if okm and type(MultiInputDialog) == "table" and MultiInputDialog.init then
            local multi_init = MultiInputDialog.init
            function MultiInputDialog:init(...)
                if not self._fern_draft_multi then
                    self._fern_draft_multi = true
                    local key = keyOf(self)
                    if key and type(self.fields) == "table" then
                        -- Copies: the caller's field tables stay as given.
                        local fields, from = {}, {}
                        local draft = M.drafts[key]
                        for i, field in ipairs(self.fields) do
                            local copy = {}
                            for k, v in pairs(field) do copy[k] = v end
                            from[i] = field.text or ""
                            if type(draft) == "table" and draft[i] ~= nil and field.text_type ~= "password" then
                                copy.text = draft[i]
                            end
                            fields[i] = copy
                        end
                        self.fields = fields
                        self._fern_draft_key = key
                        self._fern_draft_from = from
                    end
                end
                return multi_init(self, ...)
            end
        end

        -- Search fields stock opens inside a method keep a draft too: Find
        -- in book and bookmark search one per book, file search one in all.
        local function bookKey(kind, ui)
            local doc = ui and ui.document
            local file = doc and (doc.file or doc.file_path)
            return file and (kind .. "\0" .. file) or nil
        end
        M.SEARCHES = {
            { "apps/reader/modules/readersearch", "onShowFulltextSearchInput",
                function(self) return bookKey("find", self.ui) end },
            { "apps/reader/modules/readerbookmark", "onSearchBookmark",
                function(self) return bookKey("bookmark-search", self.ui) end },
            { "apps/filemanager/filemanagerfilesearcher", "onShowFileSearch",
                function() return "file-search" end },
        }
        for _, spec in ipairs(M.SEARCHES) do
            local okc, class = pcall(require, spec[1])
            local method = okc and type(class) == "table" and rawget(class, spec[2])
            if type(method) == "function" then
                local keyFor = spec[3]
                class[spec[2]] = function(self, ...)
                    local okk, key = pcall(keyFor, self)
                    if not (okk and key) then return method(self, ...) end
                    return M.withDraftKey(key, method, self, ...)
                end
            end
        end
    else
        logger.warn("Fern dialogs: no InputDialog")
    end
end

package.loaded.fern_dialogs_quiet = M
return M
