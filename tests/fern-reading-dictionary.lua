-- run-host: {patches}/2-kobo-reader-sheets.lua
-- Host test for the dictionary close in patches/2-kobo-reader-sheets.lua (no
-- KOReader frontend). Opened from the word sheet, the dictionary's × goes to
-- the page as stock (the word is cleared after stock's delay); its "Close"
-- button becomes "Back to word", which shows the word sheet again with the
-- word still marked; the Back key does the same, and an outside tap goes to
-- the page as ×. The gallery option kobo_dict_close_to_sheet keeps round
-- 2's behavior (every close returns to the sheet, stock's Close kept).
-- Wikipedia, nested lookups and lookups not from the word sheet are stock.
local patch = assert(arg[1], "pass the reader sheets patch path")
local failures, checks = 0, 0
local function check(cond, msg)
    checks = checks + 1
    if not cond then failures = failures + 1; print("FAIL " .. msg) end
end
local function eq(a, b, msg) check(a == b, ("%s: expected %s, got %s"):format(msg, tostring(b), tostring(a))) end

local stack, ticks = {}, {}
local UIManager = {
    show = function(_, w) stack[#stack + 1] = w end,
    close = function(_, w)
        for i = #stack, 1, -1 do if stack[i] == w then table.remove(stack, i) end end
        if w.onCloseWidget then w:onCloseWidget() end
    end,
    nextTick = function(_, fn) ticks[#ticks + 1] = fn end,
    setDirty = function() end,
    getNthTopWidget = function(_, n) return stack[#stack - n + 1] end,
    getTopmostVisibleWidget = function() return stack[#stack] end,
}
local function runTicks()
    local list = ticks
    ticks = {}
    for _, fn in ipairs(list) do fn() end
end
package.loaded["ui/uimanager"] = UIManager
package.loaded.device = { isTouchDevice = function() return true end, screen = { scaleBySize = function(_, v) return v end } }
package.loaded["ui/event"] = { new = function(_, name, args) return { name = name, args = args } end }
package.loaded.logger = { warn = function() end }
package.loaded.util = { cleanupSelectedText = function(t) return t end, tableDeepCopy = function(t) return t end }
package.loaded.gettext = setmetatable({ pgettext = function(_, t) return t end }, { __call = function(_, t) return t end })
local settings = { kobo_word_menu_default = true }
G_reader_settings = {
    isTrue = function(_, k) return settings[k] == true end,
    has = function(_, k) return settings[k] ~= nil end,
    saveSetting = function(_, k, v) settings[k] = v end,
}

local Sheet = {}
Sheet.__index = Sheet
function Sheet:new(o) return setmetatable(o, Sheet) end
package.loaded.kobo_action_sheet = Sheet

local ReaderHighlight = {}
ReaderHighlight.__index = ReaderHighlight
package.loaded["apps/reader/modules/readerhighlight"] = ReaderHighlight

-- DictQuickLookup: the parts the patch wraps, as stock behaves.
local cleared = {}
local DQL = { window_list = {} }
DQL.__index = DQL
function DQL:_getButtonPool()
    return { close = { id = "close", text = "Close", callback = function() self:onClose() end,
        hold_callback = function() self.held = true end }, search = { id = "search" } }
end
function DQL:new(o)
    o = setmetatable(o, DQL)
    o.pool = o:_getButtonPool()
    table.insert(DQL.window_list, o)
    UIManager:show(o)
    return o
end
function DQL:onCloseWidget()
    for i = #DQL.window_list, 1, -1 do if DQL.window_list[i] == self then table.remove(DQL.window_list, i) end end
end
function DQL:onClose(no_clear)
    UIManager:close(self)
    if self.highlight and not no_clear then
        local id = self.highlight:getClearId()
        cleared[#cleared + 1] = id -- stock: highlight:clear(id) after a delay
    end
    return true
end
-- stock dictquicklookup.lua:1651-1663: Back first leaves find-in-definition.
function DQL:onCloseWithKeys(no_clear)
    if self.in_definition_search then
        self.in_definition_search = nil
        return true
    end
    self:onClose(no_clear)
    return true
end
package.loaded["ui/widget/dictquicklookup"] = DQL

local M = dofile(patch)
check(package.loaded.kobo_reader_sheets == M, "module published")

-- A reader with a pending one-word selection and the word sheet's Dictionary row.
local page = { name = "page" }
local function reader()
    stack = { page }
    ticks = {}
    local hl = setmetatable({ selected_text = { text = "shore" }, clear_id = 0, menus = 0 }, ReaderHighlight)
    function hl:getClearId() self.clear_id = self.clear_id + 1; return self.clear_id end
    function hl:onShowHighlightMenu() self.menus = self.menus + 1 end
    local row = M.returnAfterLookup(hl, { id = "06_dictionary", callback = function()
        hl.dict = DQL:new{ highlight = hl }
    end })
    return hl, row
end

-- 1. × (title bar) goes to the page: stock's delayed clear, no sheet.
local hl, row = reader()
row.callback()
eq(hl.dict.pool.close.text, "Back to word", "Close becomes Back to word")
hl.dict.pool.close.hold_callback()
check(hl.dict.held, "Back to word keeps stock Close's hold (close all)")
hl.dict:onClose()
runTicks()
eq(#cleared, 1, "×: stock's delayed clear runs")
eq(hl.menus, 0, "×: no word sheet, back to the page")
check(M._word_return == nil, "×: the pending return is dropped")

-- 2. Back to word: the sheet again, the word kept marked.
hl, row = reader()
cleared = {}
row.callback()
hl.dict.pool.close.callback()
eq(#cleared, 0, "Back to word: no delayed clear")
runTicks()
eq(hl.menus, 1, "Back to word: the word sheet again")
eq(hl.clear_id, 1, "Back to word: a new clear id drops any pending clear")

-- 2b. The Back key does what "Back to word" does (U9).
hl, row = reader()
cleared = {}
row.callback()
check(hl.dict:onCloseWithKeys() == true, "Back key: handled")
eq(#cleared, 0, "Back key: no delayed clear")
runTicks()
eq(hl.menus, 1, "Back key: the word sheet again")
-- Back inside find-in-definition only leaves that search; a later × still
-- goes to the page.
hl, row = reader()
cleared = {}
row.callback()
hl.dict.in_definition_search = true
hl.dict:onCloseWithKeys()
check(stack[#stack] == hl.dict, "Back in find-in-definition: the window stays")
check(hl.dict._fern_back_requested == nil, "Back in find-in-definition: no pending request")
hl.dict:onClose()
runTicks()
eq(hl.menus, 0, "× after that: back to the page")
eq(#cleared, 1, "× after that: stock's delayed clear")

-- 3. Something else opened meanwhile: no sheet.
hl, row = reader()
row.callback()
local other = { name = "search" }
hl.dict.pool.close.callback()
UIManager:show(other)
runTicks()
eq(hl.menus, 0, "another window on top: no word sheet")

-- 4. A nested lookup inside the definition keeps stock's Close; the return
--    happens once the last window closes.
hl, row = reader()
row.callback()
local first = hl.dict
local nested = DQL:new{ highlight = hl }
eq(nested.pool.close.text, "Close", "nested lookup: stock Close")
nested:onClose()
check(M._word_return ~= nil, "nested close: still pending")
first.pool.close.callback()
runTicks()
eq(hl.menus, 1, "first window's Back to word: the word sheet")

-- 5. Wikipedia and lookups not from the word sheet: stock.
hl, row = reader()
row.callback()
hl.dict:onClose()
local wiki = DQL:new{ highlight = hl, is_wiki = true }
eq(wiki.pool.close.text, "Close", "not from the word sheet: stock Close")
wiki:onClose()
M._word_return = { hl = hl, selected = hl.selected_text, before = {} }
local w2 = DQL:new{ highlight = hl, is_wiki = true }
eq(w2.pool.close.text, "Close", "Wikipedia: stock Close")
w2:onClose()
runTicks()
M._word_return = nil

-- 6. Gallery option (Q17): every close returns to the sheet; stock Close kept.
settings.kobo_dict_close_to_sheet = true
hl, row = reader()
row.callback()
eq(hl.dict.pool.close.text, "Close", "option: stock Close")
hl.dict:onClose()
runTicks()
eq(hl.menus, 1, "option: × returns to the word sheet")
hl, row = reader()
row.callback()
hl.dict:onCloseWithKeys()
runTicks()
eq(hl.menus, 1, "option: the Back key returns to the word sheet")
settings.kobo_dict_close_to_sheet = nil

-- 7. Off: stock.
settings.kobo_reader_sheets_off = true
hl, row = reader()
row.callback()
eq(hl.dict.pool.close.text, "Close", "off: stock Close")
hl.dict:onClose()
runTicks()
eq(hl.menus, 0, "off: no word sheet")
hl, row = reader()
row.callback()
hl.dict:onCloseWithKeys()
runTicks()
eq(hl.menus, 0, "off: the Back key goes to the page")
settings.kobo_reader_sheets_off = nil

-- 8. Copy (panel-actions R2): stock's "Selection copied to clipboard." toast
--    is dropped while no notification level is chosen; the copy runs.
eq(M.KNOWN["03_copy"].quiet, "Selection copied to clipboard.", "Copy: the toast it drops")
local copied
local copy = M.quietly("Selection copied to clipboard.", function()
    copied = true
    UIManager:show({ text = "Selection copied to clipboard." })
    return "done"
end)
stack = { page }
eq(copy(), "done", "Copy: stock's callback and its result")
check(copied, "Copy: copied")
eq(#stack, 1, "Copy: no toast over the page")
UIManager:show({ text = "other" })
eq(#stack, 2, "Copy: UIManager.show restored")
settings.notification_sources_to_show_mask = 1
stack = { page }
copy()
eq(#stack, 2, "Copy: a chosen notification level shows stock's toast")
settings.notification_sources_to_show_mask = nil
local failing = M.quietly("x", function() error("boom") end)
check(not pcall(failing), "Copy: errors pass through")
stack = { page }
UIManager:show({ text = "x" })
eq(#stack, 2, "Copy: UIManager.show restored after an error")

print(("%d checks, %d failures"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
