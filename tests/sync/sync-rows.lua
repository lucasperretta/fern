-- run-host:
-- covers: patches/2-fern-reading-sync.lua
-- tier: everyday
-- The rows that sync a reading position (Sync now, Push, Pull, Link this book) keep the panel open and answer on
-- their own row: "Checking… · Cancel", then "Pushed", "In sync", "Moved to p. N" or "None saved". The plugins'
-- success boxes are dropped; errors and questions still show. "Sync on open and close" says "after reopening" on
-- its row in place of the box that covered the panel. Rows are matched by label inside the plugin's own entries
-- only; switched off, or in a plugin not listed, they are stock.
-- The plugin stand-ins use the plugins' own messages: stock's kosync.koplugin main.lua (133-150, 764-768, 853-923),
-- and Storyteller Sync's main module, engine and book link with Fern's patches.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader()
local check, eq = T.check, T.eq
local UIManager, settings = k.ui.manager, k.settings
T.use("widgets").plain("ui/widget/infomessage")

-- Every window shown since the test last emptied the list.
local shown = {}
local show = UIManager.show
function UIManager.show(self, window, ...) shown[#shown + 1] = window; return show(self, window, ...) end

local pending_request, retry_saved = {}, 0
local online, wifi_prompt -- false: off; "ask": a prompt; then the function to call once connected
T.module("ui/network/manager", {
    isConnected = function() return true end,
    willRerunWhenOnline = function(_, callback)
        if online == "ask" then
            wifi_prompt = {
                ok_callback = function()
                    online = callback
                    UIManager:show({ text = "Connecting to Wi-Fi…" })
                end,
                cancel_callback = function() end,
            }
            UIManager:show(wifi_prompt)
            return true
        end
        if online == false then online = callback; return true end
        return false
    end,
})
T.module("LocatorHelper", { locatorsEqual = function(a, b) return a == b end })
T.module("KOSyncClient", {
    update_progress = function(_, _, _, _, _, _, _, _, _, callback) pending_request.push = callback end,
    get_progress = function(_, _, _, _, callback) pending_request.pull = callback end,
})
local worker_done, worker_work
local stopped = 0
T.module("StorytellerBookmarkJob", {
    start = function(work, done)
        worker_work, worker_done = work, done
        return function() stopped = stopped + 1 end
    end,
})
local PluginLoader = T.module("pluginloader", {})
function PluginLoader:createPluginInstance(plugin) return true, setmetatable({}, { __index = plugin }) end

local M = T.patch("2-fern-reading-sync")
-- As KOReader opens a book: it makes the instance, then registers it under another name.
local register = T.use("registered")
local function open(class)
    local _, instance = PluginLoader:createPluginInstance(class)
    return register(class.ui or {}, class, instance)
end
check(package.loaded.fern_reading_sync == M, "module published")

-- The Storyteller plugin as Fern ships it (main.lua and storyteller-book-sync.patch).
local function storyteller()
    local plugin = { name = "storytellersync", settings = { sync_on_book_boundaries = true },
        ui = { page = 62, getCurrentPage = function(ui) return ui.page end } }
    plugin.book_sync = { cancelKeepKobo = function(self)
        self.keep_kobo_job()
        self.keep_kobo_job = nil
    end, localPosition = function() return plugin.ui.page end }
    plugin.engine = { pullProgress = function(_, interactive, ensure_networking)
        assert(interactive and ensure_networking == false, "the native 409 fallback pulls interactively")
        if plugin.settings.sync_backward == "disable" then return end
        plugin.ui.page = 77
        UIManager:show({ text = "Progress synchronized.", timeout = 3 })
    end }
    function plugin:addToMainMenu(menu_items)
        local st = self
        menu_items.storyteller_sync = { text = "Storyteller sync", sub_item_table = {
            { text = "Sync on open and close",
              checked_func = function() return st.settings.sync_on_book_boundaries ~= false end,
              callback = function()
                  st.settings.sync_on_book_boundaries = st.settings.sync_on_book_boundaries == false
                  UIManager:show({ text = "Reopen the book to apply this setting.", timeout = 3 })
              end },
            { text = "Reading position", sub_item_table = {
                { text = "Sync now", callback = function()
                    st.synced = true
                    if st.compare then
                        UIManager:show({ buttons = {{ { callback = function()
                            st.book_sync.keep_kobo_job = package.loaded.StorytellerBookmarkJob.start(function() end, function()
                                UIManager:show({ text = "Kobo position saved to Storyteller.", timeout = 3 })
                            end)
                        end } }} })
                    else
                        UIManager:show({ text = "Already in sync.", timeout = 3 })
                    end
                end },
                { text = "Push progress now", callback = function()
                    local function push()
                        if package.loaded["ui/network/manager"]:willRerunWhenOnline(push) then return end
                        st.pushed = true
                        if st.conflict then
                            st.engine:pullProgress(true, false)
                            UIManager:show({ text = "Server has a newer position. Pulling newest..." })
                        else
                            UIManager:show({ text = "Progress pushed.", timeout = 3 })
                        end
                    end
                    push()
                end },
                { text = "Pull progress now", callback = function()
                    st.pulled = true
                    st.ui.page = 120 -- the plugin moves the reader
                    UIManager:show({ text = "Progress synchronized.", timeout = 3 })
                end },
                { text_func = function()
                      return st.linked and ("Book Linked (" .. st.linked .. ")") or "Link this book"
                  end,
                  callback = function()
                      UIManager:show({ text = "Fetching books from server…", timeout = 1 })
                      UIManager:scheduleIn(0.5, function()
                          UIManager:show({ title = "Select the matching book", buttons = {{
                              { callback = function()
                                  st.linked = "1234abcd"
                                  UIManager:show({ text = "Linked to: A book", timeout = 3 })
                              end },
                          }} })
                      end)
                  end },
            } },
        } }
    end
    return plugin
end
local function kosync()
    local plugin = { name = "kosync", ui = {
        page = 62, document = {}, getCurrentPage = function(ui) return ui.page end,
    } }
    function plugin:push()
        local network = package.loaded["ui/network/manager"]
        if network:willRerunWhenOnline(function() self:push() end) then return end
        package.loaded.KOSyncClient:update_progress(nil, nil, nil, nil, nil, nil, nil, nil, function(failed)
            if failed then retry_saved = retry_saved + 1 end
            UIManager:show({ text = "Progress has been pushed.", timeout = 3 })
        end)
    end
    function plugin:addToMainMenu(menu_items)
        local ko = self
        menu_items.progress_sync = { text = "Progress sync", sub_item_table = {
            -- Wi-Fi comes up first: the answer arrives later (runWhenOnline).
            { text = "Push progress from this device now", callback = function()
                ko:push()
            end },
            { text = "Pull progress from other devices now", callback = function()
                local function pull()
                    if ko.fail then
                        UIManager:show({ text = "Something went wrong when syncing progress, please check your network connection and try again later." })
                    else
                        package.loaded.KOSyncClient:get_progress(nil, nil, nil, function(page)
                            ko.ui.page = page
                            UIManager:show({ text = "Progress has been synchronized.", timeout = 3 })
                        end)
                    end
                end
                if not package.loaded["ui/network/manager"]:willRerunWhenOnline(pull) then pull() end
            end },
        } }
    end
    return plugin
end
-- The panel (a TouchMenu): passes itself to the callback, repaints on updateItems.
local function panel()
    local m = { repaints = 0 }
    function m:updateItems() self.repaints = self.repaints + 1 end
    function m:onCloseWidget() self.closed = true end
    return m
end

local function find(items, text)
    for _, item in ipairs(items) do
        if item.text == text then return item end
        if item.sub_item_table then
            local found = find(item.sub_item_table, text)
            if found then return found end
        end
    end
end

-- Storyteller.
local plugin = storyteller()
local st = open(plugin)
-- Another menu that happens to carry the same label is not touched.
local menu_items = { other = { sub_item_table = { { text = "Push progress now", callback = function() end } } } }
st:addToMainMenu(menu_items)
local rows = menu_items.storyteller_sync.sub_item_table
eq(menu_items.other.sub_item_table[1].keep_menu_open, nil, "another plugin's row: untouched")
for _, label in ipairs({ "Sync now", "Push progress now", "Pull progress now" }) do
    eq(find(rows, label).keep_menu_open, true, "Storyteller " .. label .. ": panel stays")
end
-- Push: one tap, the panel stays, "Pushed" on the row, no box.
local menu = panel()
local push = find(rows, "Push progress now")
shown = {}
push.callback(menu)
check(st.pushed, "Push: the plugin's own callback runs")
eq(#shown, 0, "Push: no success box (K4)")
eq(push.mandatory_func(), "Pushed", "Push: the row says Pushed")
eq(menu.repaints, 1, "Push: one row repaint")
-- The native 409 fallback still runs while the panel is open.
st.conflict = true
push.callback(menu)
eq(st.ui.page, 77, "409 with the panel open runs the native pull")
eq(push.mandatory_func(), "Moved to p. 77", "409 answers on the Push row")
eq(#shown, 0, "409 uses the row without an added popup")
-- Backward sync can refuse the older page even though it has a newer save.
st.settings.sync_backward, st.ui.page = "disable", 80
push.callback(menu)
eq(st.ui.page, 80, "409 with backward sync disabled keeps the reader on its page")
eq(push.mandatory_func(), "None saved", "a 409 with no pull result says the Push did not save")
eq(#shown, 0, "a 409 with no pull result stays on the row")
st.settings.sync_backward = nil

-- Confirming Wi-Fi after the wait expires still answers an open Push row.
online, st.ui.page = "ask", 78
push.callback(menu)
k.ui.advance(M.WAIT)
eq(push.mandatory_func(), nil, "expired Push clears the waiting label")
wifi_prompt.ok_callback()
local delayed_push = online
online, shown = true, {}
delayed_push()
eq(st.ui.page, 77, "a 409 after delayed Wi-Fi confirmation still pulls")
eq(push.mandatory_func(), "Moved to p. 77", "a delayed 409 answers the open Push row")
eq(#shown, 0, "a delayed 409 uses the row without an added popup")

-- A newer Push owns the row even if it finishes before the expired one.
online, st.ui.page = false, 81
push.callback(menu)
delayed_push = online
k.ui.advance(M.WAIT)
online, st.conflict = true, false
push.callback(menu)
st.conflict = true
delayed_push()
eq(st.ui.page, 81, "an expired 409 cannot turn the page after a newer Push")
eq(push.mandatory_func(), "Pushed", "an expired 409 cannot replace the newer Push answer")
eq(#shown, 0, "a superseded 409 stays quiet")

-- A submitted Push survives leaving the panel; its fallback cannot turn the page.
st.pushed, online, st.ui.page = false, false, 78
push.callback(menu)
local deferred_conflict = online
menu:onCloseWidget()
online = true
deferred_conflict()
check(st.pushed, "the 409 Push was still submitted after closing the panel")
eq(st.ui.page, 78, "409 after panel close skips the pull")
eq(#shown, 0, "409 after panel close is quiet")
-- Even an expired row can have a pending Push when the reader closes the panel.
shown = {}
st.pushed, online, st.ui.page = false, false, 79
menu = panel()
push.callback(menu)
deferred_conflict = online
k.ui.advance(M.WAIT)
menu:onCloseWidget()
online = true
deferred_conflict()
check(st.pushed, "an expired waiting label does not discard the Push")
eq(st.ui.page, 79, "409 after timeout and panel close skips the pull")
eq(#shown, 0, "timeout and subsequent conflict stay quiet")
st.conflict = false
shown = {}
menu = panel()

-- Sync now: "In sync" on the row.
local sync = find(rows, "Sync now")
sync.callback(menu)
eq(sync.mandatory_func(), "In sync", "Sync now: the row says In sync")
eq(#shown, 0, "Sync now: no box")
-- Pull moves the page behind the panel: the row says where.
local pull = find(rows, "Pull progress now")
pull.callback(menu)
eq(pull.mandatory_func(), "Moved to p. 120", "Pull: the row says the page moved")
-- Link this book: the list opens over the kept panel, the label updates.
local link
for _, r in ipairs(rows[2].sub_item_table) do if r.text_func then link = r end end
eq(link.keep_menu_open, true, "Link this book: panel stays")
shown = {}
link.callback(menu)
eq(#shown, 0, "Link: no Fetching box over the panel")
eq(link.mandatory_func(), "Checking… · Cancel", "Link: Cancel while the list loads")
k.ui.advance(0.5)
eq(#shown, 1, "Link: the book list opens (a choice)")
local before = menu.repaints
shown[1].buttons[1][1].callback()
eq(#shown, 1, "Link: selecting a book does not show a success box")
eq(link.mandatory_func(), nil, "Link: no value once linked")
eq(link.text_func(), "Book Linked (1234abcd)", "Link: the row names the linked book")
eq(menu.repaints, before + 1, "Link: the row repaints once linked")
-- A native Keep Kobo choice can start another worker under the same row.
st.compare = true
shown = {}
sync.callback(menu)
shown[1].buttons[1][1].callback()
eq(sync.mandatory_func(), "Checking… · Cancel", "Keep Kobo exposes Cancel while its worker runs")
sync.callback(menu)
eq(stopped, 1, "Cancel stops the exact Keep Kobo worker")
worker_done()
eq(#shown, 1, "no success box after cancelling Keep Kobo")
eq(sync.mandatory_func(), nil, "Cancel clears the Keep Kobo wait")
-- A comparison returns to the event loop with Cancel visible. Worker
-- startup uses the already visible waiting label without repainting it.
local reads = 0
st.book_sync.active = true
function st.book_sync:compareAsync()
    if self.compare_job or self.keep_kobo_job then return end
    self.compare_job = package.loaded.StorytellerBookmarkJob.start(function() reads = reads + 1 end, function()
        self.compare_job = nil
        if st.chain_worker then
            st.chain_worker = false
            self:compareAsync()
        elseif st.conflicting_worker then
            self.dialog = { buttons = {{ { callback = function() st.ui.page = 77 end } }} }
            UIManager:show(self.dialog)
        else
            UIManager:show({ text = "Already in sync." })
        end
    end)
end
function st.book_sync:cancelComparison()
    self.compare_job()
    self.compare_job = nil
end
st.synced = false
shown = {}
before = menu.repaints
sync.callback(menu)
eq(st.synced, false, "Sync now does not call the blocking comparison")
eq(reads, 0, "Sync now returns before its server work")
eq(sync.mandatory_func(), "Checking… · Cancel", "Cancel is visible before server work")
eq(menu.repaints, before + 1, "worker start only paints the waiting row once")
worker_work()
worker_done()
eq(reads, 1, "the worker performs the comparison")
eq(sync.mandatory_func(), "In sync", "completed worker answers on the row")
st.chain_worker = true
sync.callback(menu)
before = menu.repaints
worker_done()
eq(menu.repaints, before, "a follow-up worker does not repaint the same waiting label")
sync.callback(menu)
eq(stopped, 2, "explicit Cancel stops the comparison worker")
sync.callback(menu)
menu:onCloseWidget()
eq(stopped, 2, "closing the panel keeps the comparison worker running")
worker_done()
eq(#shown, 0, "worker success after panel close is quiet")
local closed_menu = panel()
st.conflicting_worker = true
sync.callback(closed_menu)
closed_menu:onCloseWidget()
worker_done()
check(#shown == 1 and shown[1] == st.book_sync.dialog, "a late choice opens over the book")
eq(sync.mandatory_func(), nil, "the row of the closed panel stays clear")
eq(st.ui.page, 120, "only the reader's answer moves the page")
st.book_sync.dialog, shown = nil, {}

-- Reopening may rebuild the plugin's row. It must show the existing worker.
st.conflicting_worker = false
local first_menu = panel()
sync.callback(first_menu)
local original_worker = st.book_sync.compare_job
local cancelled_worker_result = worker_done
first_menu:onCloseWidget()
local rebuilt_rows = {}
st:addToMainMenu(rebuilt_rows)
local rebuilt_sync = find(rebuilt_rows.storyteller_sync.sub_item_table, "Sync now")
local reopened_menu = panel()
rebuilt_sync._fern_sync_attach(reopened_menu)
eq(rebuilt_sync.mandatory_func(), "Checking… · Cancel", "reopened row shows Cancel before any tap")
eq(st.book_sync.compare_job, original_worker, "reopening keeps the original comparison worker")
local previous_stops = stopped
rebuilt_sync.callback(reopened_menu)
eq(stopped, previous_stops + 1, "the first tap on the reopened row cancels the original worker")
eq(st.book_sync.compare_job, nil, "the cancelled worker leaves the check idle")
eq(rebuilt_sync.mandatory_func(), nil, "Cancel clears the reattached row")
cancelled_worker_result()
eq(#shown, 0, "a cancelled worker result stays quiet")

first_menu = panel()
sync.callback(first_menu)
first_menu:onCloseWidget()
rebuilt_sync._fern_sync_attach(reopened_menu)
worker_done()
eq(rebuilt_sync.mandatory_func(), "In sync", "a worker can answer the reopened row")
eq(sync.mandatory_func(), nil, "the original row stays clear")
reopened_menu:onCloseWidget()
eq(rebuilt_sync.mandatory_func(), nil, "closing the reopened panel clears its answer")

-- Stock TouchMenu uses text_func instead of mandatory_func and has no row attach hook.
settings.kobo_menu_panel_off = true
first_menu = panel()
sync.callback(first_menu)
original_worker = st.book_sync.compare_job
first_menu:onCloseWidget()
local stock_menu = panel()
local function stockLabel(item)
    return item.text_func and item.text_func() or item.text
end
eq(stockLabel(rebuilt_sync), "Sync now", "the reopened stock row starts with its idle label")
previous_stops = stopped
rebuilt_sync.callback(stock_menu)
eq(stopped, previous_stops, "tapping the idle stock row does not cancel a hidden worker")
eq(st.book_sync.compare_job, original_worker, "the first stock tap reveals the existing worker")
eq(stockLabel(rebuilt_sync), "Checking… · Cancel", "the stock row visibly offers Cancel")
rebuilt_sync.callback(stock_menu)
eq(stopped, previous_stops + 1, "tapping the visible stock Cancel stops that worker")
eq(stockLabel(rebuilt_sync), "Sync now", "the stock row restores Sync now after Cancel")
stock_menu:onCloseWidget()
settings.kobo_menu_panel_off = nil

-- Closing the panel clears the answers.
menu:onCloseWidget()
eq(push.mandatory_func(), nil, "panel closed: answers cleared")
check(menu.closed, "panel closed: the panel's own close runs")

local reopen = find(rows, "Sync on open and close")
eq(reopen.mandatory_func(), nil, "reopen row: no value while unchanged")
shown = {}
reopen.callback()
eq(#shown, 0, "reopen row: no box over the panel")
eq(st.settings.sync_on_book_boundaries, false, "reopen row: the switch still flips")
eq(reopen.mandatory_func(), "after reopening", "reopen row: the condition in the row")
reopen.callback()
eq(reopen.mandatory_func(), nil, "reopen row: back to the opening value, no value")
UIManager:show({ text = "other" })
eq(#shown, 1, "UIManager.show restored after the callback")

-- The class is wrapped once, however many books open.
menu_items = nil
local st2 = open(plugin)
local items2 = {}
st2:addToMainMenu(items2)
eq(find(items2.storyteller_sync.sub_item_table, "Push progress now").keep_menu_open, true, "second book: same")

-- Progress sync (KOSync).
local ko = open(kosync())
local ko_items = {}
ko:addToMainMenu(ko_items)
local ko_push = find(ko_items.progress_sync.sub_item_table, "Push progress from this device now")
local ko_pull = find(ko_items.progress_sync.sub_item_table, "Pull progress from other devices now")
eq(ko_push.keep_menu_open, true, "Progress sync Push: panel stays")
eq(ko_pull.keep_menu_open, true, "Progress sync Pull: panel stays, as Storyteller's (K1)")
menu = panel()
shown = {}
ko_push.callback(menu)
eq(ko_push.mandatory_func(), "Checking… · Cancel", "Push while waiting: Cancel on the row")
eq(menu.repaints, 1, "Push: the row repaints once at the tap")
UIManager:show({ text = "Another tool is working." })
eq(ko_push.mandatory_func(), "Checking… · Cancel", "unrelated progress does not answer the pending row")
eq(#shown, 1, "unrelated progress is displayed")
shown = {}
pending_request.push()
eq(#shown, 0, "Push: no Progress has been pushed box (K4)")
eq(ko_push.mandatory_func(), "Pushed", "Push: the answer on the row")
eq(menu.repaints, 2, "Push: one more repaint with the answer")
ko_pull.callback(menu)
pending_request.pull(62)
eq(ko_pull.mandatory_func(), "In sync", "Pull, page unchanged: In sync")

-- A second operation can finish before the first. Its message must answer
-- only its own row, with the first still cancellable.
ko_push.callback(menu)
ko_pull.callback(menu)
pending_request.pull(86)
eq(ko_pull.mandatory_func(), "Moved to p. 86", "overlap: the Pull row gets the Pull result")
eq(ko_push.mandatory_func(), "Checking… · Cancel", "overlap: the Push row still waits")
pending_request.push()
eq(ko_push.mandatory_func(), "Pushed", "overlap: the Push row gets the Push result")
eq(#shown, 0, "overlap: neither completion opens a popup")

ko_pull.callback(menu)
ko_pull.callback(menu)
pending_request.pull(88)
eq(ko.ui.page, 86, "Cancel prevents an in-flight Pull from moving the reader")
eq(ko_pull.mandatory_func(), nil, "Cancel clears the waiting value")

menu = panel()
ko_pull.callback(menu)
menu:onCloseWidget()
pending_request.pull(87)
eq(ko.ui.page, 87, "an already-sent manual Pull still moves the same book after panel close")
eq(ko_pull.mandatory_func(), nil, "a late Pull does not answer a closed row")
eq(#shown, 0, "a late Pull stays quiet")

menu = panel()
ko_pull.callback(menu)
menu:onCloseWidget()
ko.ui.document = {}
pending_request.pull(89)
eq(ko.ui.page, 87, "a pending Pull cannot move a replacement document")

menu = panel()
online = false
pending_request.push = nil
ko_push.callback(menu)
local reconnect = online
assert(type(reconnect) == "function", "the Push waits for Wi-Fi")
ko_push.callback(menu)
online = true
reconnect()
eq(pending_request.push, nil, "Cancel before reconnect prevents the request")

-- Closing the panel while an explicit Push is waiting for Wi-Fi
-- detaches the row but preserves the request and quiet completion.
online = false
pending_request.push = nil
ko_push.callback(menu)
reconnect = online
menu:onCloseWidget()
online = true
reconnect()
check(pending_request.push, "Push is submitted when Wi-Fi returns after closing the panel")
if pending_request.push then pending_request.push() end
k.ui.advance(M.WAIT)
eq(#shown, 0, "the resumed Push finishes without a success box or late timeout")

-- An unconfirmed Push must never interrupt reading five minutes later.
-- The end of the row's wait does not discard the continuation.
menu = panel()
online, pending_request.push = false, nil
ko_push.callback(menu)
reconnect = online
menu:onCloseWidget()
k.ui.advance(M.WAIT)
eq(#shown, 0, "an unanswered Push does not interrupt reading after close")
shown = {}
online = true
reconnect()
check(pending_request.push, "a Push whose wait ended is still sent when Wi-Fi returns")
if pending_request.push then pending_request.push() end
eq(#shown, 0, "a late successful Push stays quiet")

menu = panel()
online = "ask"
pending_request.pull = nil
ko_pull.callback(menu)
wifi_prompt.ok_callback()
reconnect = online
eq(ko_pull.mandatory_func(), "Checking… · Cancel", "Turn on keeps the Pull tracked")
menu:onCloseWidget()
online = true
reconnect()
eq(pending_request.pull, nil, "an unsent Pull is dropped with the panel")
if pending_request.pull then pending_request.pull(88) end
eq(ko.ui.page, 87, "Turn on then closing the panel prevents an unsent Pull")

shown = {}
menu = panel()
ko_push.callback(menu)
local old_result = pending_request.push
menu:onCloseWidget()
menu = panel()
ko_push.callback(menu)
local new_result = pending_request.push
old_result(true)
eq(retry_saved, 1, "a sent push can still record a failed delivery for retry")
eq(#shown, 0, "a late success after panel close does not open a popup")
eq(ko_push.mandatory_func(), "Checking… · Cancel", "a late success does not answer a reopened panel's row")
new_result()
eq(ko_push.mandatory_func(), "Pushed", "the reopened panel gets its own result")
-- An error still needs the reader: it shows, and the row is left alone.
ko.fail = true
ko_pull.callback(menu)
eq(#shown, 1, "Pull error: the error shows")
-- Unrelated messages are never taken.
shown = {}
UIManager:show({ text = "Progress has been pushed." })
eq(#shown, 1, "no row waiting: the message shows as before")
menu:onCloseWidget()

-- A plugin not listed: untouched.
local other = { name = "other", addToMainMenu = function(_, items)
    items.x = { sub_item_table = { { text = "Push progress now", callback = function() end } } } end }
local oi = open(other)
local o_items = {}
oi:addToMainMenu(o_items)
eq(o_items.x.sub_item_table[1].keep_menu_open, nil, "unlisted plugin: untouched")

-- Off: stock.
settings.kobo_reader_sheets_off = true
local off = open(storyteller())
local off_items = {}
off:addToMainMenu(off_items)
eq(find(off_items.storyteller_sync.sub_item_table, "Push progress now").keep_menu_open, nil, "off: stock")
shown = {}
find(off_items.storyteller_sync.sub_item_table, "Push progress now").callback(panel())
eq(#shown, 1, "off: stock box after Push")
shown = {}
find(off_items.storyteller_sync.sub_item_table, "Sync on open and close").callback()
eq(#shown, 1, "off: stock box")

T.finish()
