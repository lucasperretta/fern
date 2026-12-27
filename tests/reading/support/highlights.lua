-- A reader's highlights: stock's own ReaderHighlight class with its outgoing calls recorded, on a book
-- with three saved highlights (the second and third with a note) and a passage held on the page.
--   local W = T.use("highlights")   after T.koreader(), before the patch
--   W.highlight(opts)      a reader with stock's selection buttons, the plugins' and two unknown ones.
--                          opts: text, link, hold_pos (false: none), audiobook, hyph, handmade
--   W.release(hl, is_word) the hold ends, on one word or on a passage
--   W.log                  what the buttons and annotation calls did       W.stock  stock windows asked for
--   W.clipboard            false: the device has no clipboard
--   W.narrated, W.plain    a book with original narration and one without
-- Nothing here writes bookmarks or annotations: the annotation table is plain data.
return function(T)
    local k = assert(T.k, "call T.koreader() before T.use(\"highlights\")")
    local UIManager = k.ui.manager
    T.use("widgets")
    T.module("ffi/mupdf", {}) -- a C library: nothing here draws a note as HTML
    local ReaderHighlight = require("apps/reader/modules/readerhighlight")
    ReaderHighlight.__index = ReaderHighlight
    local W = { log = {}, stock = {}, clipboard = true,
        narrated = { _hasMediaOverlays = function() return true end },
        plain = { _hasMediaOverlays = function() return false end } }

    local function record(name, entry, result)
        ReaderHighlight[name] = function(_, index)
            W.stock[#W.stock + 1] = type(entry) == "function" and entry(index) or entry
            return result
        end
    end
    record("onShowHighlightMenu", "menu")
    record("showHighlightDialog", function(i) return "highlight:" .. tostring(i) end)
    record("showHighlightNoteOrDialog", function(i) return "note:" .. tostring(i) end)
    record("showChooseHighlightDialog", "choose")
    record("onHold", "hold", true)
    record("lookupDictWord", "word dictionary")
    record("addNote", "add note")
    ReaderHighlight.onReaderReady = nil -- stock sets up touch zones, which this reader has none of

    function W.highlight(opts)
        opts = opts or {}
        local annotations = {
            { text = "The shore was closer than it had seemed from the hill.", drawer = "lighten",
                pos0 = { page = 1 } },
            { text = "shore", drawer = "invert", note = "Return to this passage.", text_edited = true,
                pos0 = { page = 1 } },
            { text = "long", drawer = "lighten", note = ("x"):rep(200), pos0 = { page = 1 } },
        }
        local hl = setmetatable({
            screen_h = 1680,
            hold_pos = opts.hold_pos == nil and { x = 1 } or opts.hold_pos or nil,
            selected_text = { text = opts.text or "The shore was closer than it had seemed from the hill.",
                sboxes = { { x = 90, y = 300, w = 900, h = 40 } }, pos0 = { page = 1 } },
            selected_link = opts.link,
            view = { highlight = { note_mark = false } },
            ui = {
                annotation = { annotations = annotations },
                bookmark = { display_prefix = { note = "N ", highlight = "H " },
                    showBookmarkDetails = function(_, i) W.log[#W.log + 1] = "details:" .. i end },
                userhyph = { isAvailable = function() return opts.hyph == true end },
                handleEvent = function(_, ev) W.log[#W.log + 1] = "event:" .. ev.handler:sub(3) end,
                document = { file = "/book.epub" },
                audiobook = opts.audiobook,
            },
        }, ReaderHighlight)
        -- As stock's init and the plugins register them: key, label, visibility and state.
        local function mk(key, spec) hl._highlight_buttons[key] = spec end
        hl._highlight_buttons = {}
        mk("01_select", function(this, index) return { text = index and "Extend" or "Select",
            enabled = not (index and this.ui.annotation.annotations[index].text_edited),
            callback = function() W.log[#W.log + 1] = "select:" .. tostring(index) end } end)
        mk("02_highlight", function(this) return { text = "Highlight", enabled = this.hold_pos ~= nil,
            callback = function() W.log[#W.log + 1] = "highlight" end } end)
        mk("03_copy", function() return { text = "Copy", enabled = W.clipboard,
            callback = function() W.log[#W.log + 1] = "copy" end } end)
        mk("04_add_note", function(this) return { text = "Add note", enabled = this.hold_pos ~= nil,
            callback = function() W.log[#W.log + 1] = "add_note" end } end)
        mk("05_wikipedia", function() return { text = "Wikipedia", callback = function() W.log[#W.log + 1] = "wiki" end } end)
        mk("06_dictionary", function(_, index) return { text = "Dictionary",
            callback = function() W.log[#W.log + 1] = "dict:" .. tostring(index) end } end)
        mk("07_translate", function() return { text = "Translate", callback = function() W.log[#W.log + 1] = "translate" end } end)
        mk("09_view_html", function() return { text = "View HTML", callback = function() W.log[#W.log + 1] = "html" end } end)
        mk("10_user_dict", function(this) return { text = "Hyphenate",
            show_in_highlight_dialog_func = function()
                return this.ui.userhyph:isAvailable() and not this.selected_text.text:find("[ ,;-%.\n]") end,
            callback = function() W.log[#W.log + 1] = "hyph" end } end)
        mk("11_follow_link", function(this) return { text = "Follow Link",
            show_in_highlight_dialog_func = function() return this.selected_link ~= nil end,
            callback = function() W.log[#W.log + 1] = "link" end } end)
        mk("12_generate_qr_code", function() return { text = "Generate QR code",
            callback = function() W.log[#W.log + 1] = "qr" end } end)
        mk("12_search", function() return { text = "Search", callback = function() W.log[#W.log + 1] = "search" end } end)
        mk("15_read_aloud", function() return { text = "Read aloud from here",
            callback = function() W.log[#W.log + 1] = "tts" end } end)
        mk("16_play_aligned", function() return { text = "Play aligned audiobook from here",
            callback = function() W.log[#W.log + 1] = "aligned" end } end)
        mk("13_hello_plugin", function() return { text_func = function() return "Hello plugin" end,
            enabled_func = function() return false end,
            callback = function() W.log[#W.log + 1] = "hello" end,
            hold_callback = function() W.log[#W.log + 1] = "hello_hold" end } end)
        mk("14_icon_plugin", function() return { icon = "appbar.pokeball", enabled = false,
            allow_hold_when_disabled = true, callback = function() end,
            hold_callback = function() W.log[#W.log + 1] = "icon_hold" end } end)
        if opts.handmade then
            mk("12_0_make_handmade_toc_item", function() return {
                text_func = function() return "Start TOC chapter" end,
                callback = function() W.log[#W.log + 1] = "toc" end,
                hold_callback = function() W.log[#W.log + 1] = "toc_hold" end } end)
        end
        function hl:clear() W.log[#W.log + 1] = "clear" end
        function hl:onClose()
            if self.highlight_dialog then UIManager:close(self.highlight_dialog); self.highlight_dialog = nil end
        end
        function hl:getHighlightVisibleBoxes() return { { x = 90, y = 300, w = 900, h = 40 } } end
        function hl:updateHighlight(i, side, dir, by_char)
            W.log[#W.log + 1] = ("update:%d:%d:%d:%s"):format(i, side, dir, tostring(by_char)) end
        function hl:deleteHighlight(i) W.log[#W.log + 1] = "delete:" .. i end
        function hl:editNote(i) W.log[#W.log + 1] = "edit_note:" .. i end
        function hl:editHighlightStyle(i) W.log[#W.log + 1] = "style:" .. i end
        function hl:editHighlightColor(i) W.log[#W.log + 1] = "color:" .. i end
        function hl:writePdfAnnotation(what) W.log[#W.log + 1] = "pdf:" .. what end
        return hl
    end
    function W.release(hl, is_word)
        hl.is_word_selection = is_word
        hl:onHoldRelease()
    end
    return W
end
