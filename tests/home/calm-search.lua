-- run-host:
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-mono-ledge.png
-- covers: assets/home-backgrounds/shelf-wood.jpg patches/*.lua patches/storyteller-home/*.lua
-- Home uses stock refresh dispatch, with a recorder below the framebuffer driver.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local clock = 1000 * 1000000
local k = T.koreader({ ui = "stock", now = function() clock = clock + 1; return clock end,
    settings = { show_parent_folder = false, library_show_current_book = false } })
local ui, Geom = k.ui.manager, require("ui/geometry")
local home = T.use("grid")
for _, name in ipairs({ "socket", "socket.http", "ssl.https" }) do T.module(name, {}) end
T.module("ui/network/manager", { isWifiOn = function() return false end, isConnected = function() return false end })
local ffi = require("ffi")
local BB = require("ffi/blitbuffer")
local screen = k.screen
k.device.model = "Kobo_monza"
local driver = require("ffi/framebuffer_mxcfb")
require("ffi/mxcfb_kobo_h")
local C = ffi.C
ffi.cdef[[int memcmp(const void *a, const void *b, size_t n);]]
local updates, rejected, attempts, complete_count = {}, 0, 0, 0
local reject_partial, reject_full, reject_wait
local waited = {}
local proxy = setmetatable({ ioctl = function(_, command, data)
    if command == C.HWTCON_SEND_UPDATE then
        attempts = attempts + 1
        if reject_partial and data.waveform_mode == C.HWTCON_WAVEFORM_MODE_GCC16
                and data.update_mode == C.UPDATE_MODE_PARTIAL
                or reject_full and data.update_mode == C.UPDATE_MODE_FULL then
            reject_full = false
            rejected = rejected + 1
            return -1
        end
        local r = data.update_region
        updates[#updates + 1] = { x = r.left, y = r.top, w = r.width, h = r.height,
            waveform = data.waveform_mode, mode = data.update_mode, flags = data.flags, dither = data.dither_mode,
            marker = data.update_marker }
    elseif command == C.HWTCON_WAIT_FOR_UPDATE_COMPLETE then
        complete_count = complete_count + 1
        waited[ffi.cast("uint32_t *", data)[0]] = true
        if reject_wait then return -1 end
    elseif command == C.HWTCON_WAIT_FOR_UPDATE_SUBMISSION then
        -- The controller accepted the update.
    else
        error("unexpected framebuffer ioctl " .. tonumber(command))
    end
    return 0
end }, { __index = function(_, name) return C[name] end })
screen.mech_refresh = T.upvalue(driver.init, "refresh_kobo_mtk")
T.upvalue(screen.mech_refresh, "C", proxy)
screen.mech_wait_update_complete = T.upvalue(driver.init, "kobo_mtk_wait_for_update_complete")
screen.mech_wait_update_submission = T.upvalue(driver.init, "kobo_mtk_wait_for_update_submission")
screen.submission_data = ffi.new("uint32_t[1]")
screen.update_data = ffi.new("struct hwtcon_update_data")
screen.marker_data = ffi.new("uint32_t[1]")
screen.CFA_PROCESSING_FLAG = C.HWTCON_FLAG_CFA_EINK_G2
screen.waveform_ui = C.HWTCON_WAVEFORM_MODE_AUTO
screen.waveform_flashui = screen.waveform_ui
screen.waveform_full = C.HWTCON_WAVEFORM_MODE_GC16
screen.waveform_flashnight = C.HWTCON_WAVEFORM_MODE_GCK16
screen.waveform_color = C.HWTCON_WAVEFORM_MODE_GCC16
screen.waveform_color_reagl = C.HWTCON_WAVEFORM_MODE_GLRC16
screen.waveform_reagl = C.HWTCON_WAVEFORM_MODE_GLR16
screen.waveform_partial = screen.waveform_reagl
screen.waveform_fast = C.HWTCON_WAVEFORM_MODE_DU
screen.waveform_a2 = C.HWTCON_WAVEFORM_MODE_A2
screen.alignment_constraint, screen.dither_alignment_constraint = 16, 16
screen.fd = -1
screen.wait_for_submission_after = true
screen.mech_poweron = function() end
for _, name in ipairs({ "_get_next_marker", "_isFullScreen", "_isFlashUIWaveFormMode", "_isREAGLWaveFormMode",
        "_isFullWaveFormMode", "_isKaleidoWaveFormMode", "_isPartialWaveFormMode", "_isUIWaveFormMode",
        "_isNotFastWaveFormMode", "refreshFullImp", "refreshPartialImp", "refreshFlashPartialImp", "refreshUIImp",
        "refreshFlashUIImp", "refreshFastImp", "refreshA2Imp", "refreshWaitForLastImp" }) do
    screen[name] = driver[name]
end

local ordinary_full = 0
local methods = T.upvalue(ui._repaint, "refresh_methods")
local full = methods.full
function methods.full(...)
    ordinary_full = ordinary_full + 1
    return full(...)
end

local Keyboard = { modal = true, paintTo = function() end, free = function() end }
Keyboard.__index = Keyboard
function Keyboard:handleEvent(event)
    if self[event.handler] then return self[event.handler](self) end
end
function Keyboard:onCloseWidget() self.visible = false end
local InputText = {}
InputText.__index = InputText
function InputText:new(spec)
    spec.keyboard = setmetatable({ visible = false }, Keyboard)
    spec.dimen = Geom:new{ x = 80, y = 30, w = spec.width, h = spec.height }
    return setmetatable(spec, self)
end
function InputText:getText() return self.text end
function InputText:focus() end
function InputText:unfocus() end
function InputText:onShowKeyboard()
    if not self.keyboard.visible then
        self.keyboard.visible = true
        ui:show(self.keyboard)
    end
end
function InputText:onCloseKeyboard()
    if self.keyboard.visible then ui:close(self.keyboard) end
end
function InputText:isKeyboardVisible() return self.keyboard.visible end
function InputText:edit(text)
    self.text = text
    screen.bb:paintRect(80, 30, 16, 16, BB.Color8(#text * 10))
    ui:setDirty(self.parent, "ui", self.dimen)
    self.edit_callback(true)
end
T.module("ui/widget/inputtext", InputText)

require("document/documentregistry").isImageFile = function() return false end
T.module("apps/reader/readerui", {})
home.addBooks(27)
home.addBooks(2, "/library/folder")
home.link("patches")
local bookinfo = require("bookinfomanager")
local setDirty = ui.setDirty
function ui:setDirty(widget, refresh, ...)
    if type(refresh) == "function" then
        local original = refresh
        refresh = function() return original() end
    end
    return setDirty(self, widget, refresh, ...)
end
local driver_refresh = screen.mech_refresh
function screen:mech_refresh(...) return driver_refresh(self, ...) end
local getBookInfo = bookinfo.getBookInfo
function bookinfo:getBookInfo(path, with_cover)
    local info = getBookInfo(self, path, with_cover)
    if info and info.cover_bb then
        local n = tonumber(path:match("(%d+)%.epub$")) or 1
        info.cover_bb:fill(BB.Color8(n * 9))
    end
    return info
end
local renderer = require("ui/renderimage")
local scale = renderer.scaleBlitBuffer
function renderer:scaleBlitBuffer(bb, ...)
    local color = bb:getPixel(0, 0):getColorRGB32()
    local scaled = scale(self, bb, ...)
    scaled:fill(color)
    return scaled
end
home.start()
local chooser = home.show()
local function settle()
    repeat ui:_checkTasks(); ui:_repaint() until not ui._task_queue_dirty
end
local function wait(seconds)
    clock = clock + seconds * 1000000
    settle()
end
local function reset()
    settle()
    updates, ordinary_full, complete_count = {}, 0, 0
end
settle()

-- Compare all native pixels excluded by the driver request, including any
-- pixels left behind by a disappearing cover, shelf, ribbon or page count.
local function coversChanges(before, regions)
    local bb = screen.bb
    local stride = bb.stride
    local a = ffi.cast("const uint8_t *", before.data)
    local b = ffi.cast("const uint8_t *", bb.data)
    table.sort(regions, function(first, second) return first.x < second.x end)
    for y = 0, bb.h - 1 do
        local start, left = y * stride, 0
        for _, rect in ipairs(regions) do
            if rect.y <= y and y < rect.y + rect.h then
                local gap = math.max(0, rect.x - left) * 4
                if C.memcmp(a + start + left * 4, b + start + left * 4, gap) ~= 0 then return false end
                left = math.max(left, rect.x + rect.w)
            end
        end
        if C.memcmp(a + start + left * 4, b + start + left * 4, (bb.w - left) * 4) ~= 0 then return false end
    end
    return true
end

local function fullCount()
    local count = 0
    for _, update in ipairs(updates) do
        if update.mode == C.UPDATE_MODE_FULL and update.w * update.h == screen.bb.w * screen.bb.h then
            count = count + 1
        end
    end
    return count
end

local function regional(before, label)
    T.check(#updates > 0 and fullCount() == 0, label .. " sends partial updates")
    local area = 0
    for _, update in ipairs(updates) do
        T.eq(update.mode, C.UPDATE_MODE_PARTIAL, label .. " uses PARTIAL")
        area = area + update.w * update.h
    end
    T.check(area < screen.bb.w * screen.bb.h, label .. " sends less than the screen")
    T.check(coversChanges(before, updates), label .. " covers all changed pixels")
    before:free()
end

local view, row
local function openSearch()
    view = chooser._storyteller_home
    view.search_open = true
    row = assert(view:attachSearch(chooser, screen:getWidth(), 120))
    settle()
end

reset()
chooser:onNextPage()
settle()
T.eq(fullCount(), 1, "ordinary Home page turn sends one full update")

-- Opening the field leaves the current grid and its scheduled cover poll in place.
local late_book = "/library/book01.epub"
home.covers[late_book] = false
home.cover_settings.flash_ui_cover_images = true
chooser:onPrevPage()
settle()
local poll = assert(chooser.items_update_action)
wait(0.5)
openSearch()
T.eq(chooser.items_update_action, poll, "opening Search keeps the scheduled cover poll")
reset()
home.covers[late_book] = nil
wait(0.45)
T.eq(#updates, 0, "the poll keeps its original delay")
wait(0.1)
T.check(#updates > 0, "a queued cover is drawn at its original deadline")
for _, update in ipairs(updates) do
    T.eq(update.waveform, screen.waveform_color, "a cover queued before Search uses the color waveform")
    T.eq(update.mode, C.UPDATE_MODE_PARTIAL, "a cover queued before Search is drawn without flashing")
end
wait(1.4)
T.eq(fullCount(), 0, "a cover queued before Search waits to clean the screen")
wait(0.15)
T.eq(fullCount(), 1, "a cover queued before Search settles once")
home.cover_settings.flash_ui_cover_images = nil
view:toggleSearch()
settle()

openSearch()
local apply_delay = (view.Search.HOME_DELAY or view.Search.APPLY_DELAY) + 0.05
reset()
row.input:edit("b")
settle()
T.eq(#updates, 1, "letter field redraws immediately")
wait(0.5)
row.input:edit("bo")
wait(0.5)
row.input:edit("boo")
settle()
T.eq(view.query, "", "letters at half-second intervals keep the grid still")
T.eq(#updates, 3, "each letter sends just its field update")
wait(0.5)
row.input:edit("book1")
settle()
local before = screen.bb:copy()
reset()
wait(apply_delay)
regional(before, "first results")
local first_results = #updates
T.eq(view.query, "book1", "results appear after the typing pause")
wait(1.35)
T.eq(fullCount(), 0, "no full update just before the cleanup")
row.input:edit("book2")
settle()
T.eq(#updates, first_results + 1, "late letter field redraws immediately")
wait(0.3)
T.eq(#updates, first_results + 1, "late letter cancels the first cleanup")
wait(apply_delay - 0.3)
T.eq(fullCount(), 0, "late results appear without a full refresh")
wait(1.45)
T.eq(fullCount(), 0, "cleanup waits the full interval")
local prior_full = ordinary_full
ui.refresh_count = 3
wait(0.1)
T.eq(fullCount(), 1, "results settle with exactly one full refresh")
local cleanup = updates[#updates]
T.eq(ordinary_full - prior_full, 1, "cleanup counts as a normal queued full refresh")
T.eq(ui.refresh_count, 0, "cleanup resets the stock refresh counter")
T.check(cleanup and waited[cleanup.marker], "cleanup uses the stock full refresh wait")
wait(3)
T.eq(fullCount(), 1, "cleanup runs once")
reset()
row.input:edit("BOOK2")
reset()
wait(apply_delay)
wait(1.6)
T.eq(#updates, 0, "identical visible results do not refresh or schedule cleanup")

reset()
row.input:edit("book") -- Backspace leaves Search active and spans pages.
wait(apply_delay)
wait(1.35)
local old_page = chooser.page
chooser:onNextPage()
settle()
T.check(chooser.page ~= old_page, "Search result page turned")
wait(0.25)
T.eq(fullCount(), 0, "page turn restarts cleanup")
wait(1.3)
T.eq(fullCount(), 1, "new page settles once")

-- A result arrives from the folders and a cover arrives later through the
-- native Cover browser poll. Both use the same timer as typed results.
local function query(text)
    row.input:edit(text)
    settle()
    reset()
    wait(apply_delay)
end
home.covers["/library/book01.epub"] = false
query("book01")
local first = #updates
local bb_copy = screen.bb.copy
local blitbuffer_c, copies = T.upvalue(bb_copy, "C"), 0
T.upvalue(bb_copy, "C", setmetatable({ malloc = function(bytes)
    if bytes == screen.bb.stride * screen.bb.h then copies = copies + 1 end
    return blitbuffer_c.malloc(bytes)
end }, { __index = function(_, key) return blitbuffer_c[key] end }))
wait(1.05)
T.eq(copies, 0, "an empty cover poll does not copy the framebuffer")
T.eq(#updates, first, "an empty cover poll sends nothing")
home.covers["/library/book01.epub"] = nil
local local_poll = chooser.items_update_action
ui:unschedule(local_poll)
ui:nextTick(local_poll)
wait(0.2)
T.upvalue(bb_copy, "C", blitbuffer_c)
T.eq(copies, 1, "a poll that finds a cover copies once")
T.check(#updates > first, "the late local cover joins the partial updates")
wait(0.55)
T.eq(fullCount(), 0, "late cover restarts cleanup")
wait(1)
T.eq(fullCount(), 1, "late cover settles once")

query("book03")
local results = #view.chooser.item_table
first = #updates
wait(1.2)
home.files["/library/folder/book03.epub"] = "file"
view:readFolders()
wait(0.1)
T.eq(#view.chooser.item_table, results + 1, "a later folder result appears")
T.check(#updates > first, "the later folder result redraws")
wait(0.3)
T.eq(fullCount(), 0, "the later folder result restarts the wait")
wait(1.3)
T.eq(fullCount(), 1, "the later folder result settles once")

query("book0")
clock = clock + 1.6 * 1000000
ui:_checkTasks()
first = #updates
view:setQuery("book02")
settle()
T.check(#updates > first and fullCount() == 0, "a result in the cleanup frame takes its place")
wait(1.6)
T.eq(fullCount(), 1, "the result that replaced the pending cleanup settles once")
query("book1")
screen:refreshFull(0, 0, screen:getWidth(), screen:getHeight(), true)
reset()
wait(2)
T.eq(fullCount(), 0, "an intervening full refresh clears the pending cleanup")
query("no matching title")
T.eq(#chooser.item_table, 0, "the grid has no matching books")
wait(1.6)
T.eq(fullCount(), 1, "the empty grid settles once")
local empty = updates[#updates]
T.check(empty and empty.waveform == C.HWTCON_WAVEFORM_MODE_GCC16,
    "cleanup keeps the colors of the background and shelves without covers")

local function overlay(full)
    local widget = { covers_fullscreen = full, paintTo = function() end, handleEvent = function() end }
    ui:show(widget, "ui", Geom:new{ x = 30, y = 24, w = 100, h = 120 })
    settle()
    ui:close(widget, "ui", Geom:new{ x = 30, y = 24, w = 100, h = 120 })
end
-- Queue the same status bar and download badge requests with and without
-- Search. Finish with a deferred request to exercise the stock callback queue.
local status = Geom:new{ x = 1008, y = 16, w = 48, h = 32 }
local badge = Geom:new{ x = 64, y = 368, w = 32, h = 48 }
local function independent()
    ui:setDirty(chooser.ui, "ui", status, true)
    ui:setDirty(chooser.ui, function() return "ui", badge, true end)
end
reset()
independent()
settle()
local expected = updates
T.eq(#expected, 2, "independent requests send two stock updates")
local function coincident(search_first)
    reset()
    local before_overlap = screen.bb:copy()
    if not search_first then independent() end
    view:setQuery(search_first and "book" or "book2")
    if search_first then independent() end
    settle()
    T.eq(fullCount(), 0, "independent requests and Search do not flash")
    for _, stock in ipairs(expected) do
        local found = 0
        for _, update in ipairs(updates) do
            if update.waveform == stock.waveform and update.mode == stock.mode
                    and update.x == stock.x and update.y == stock.y and update.w == stock.w and update.h == stock.h
                    and update.flags == stock.flags and update.dither == stock.dither then
                found = found + 1
            end
        end
        T.eq(found, 1, "each unrelated update keeps its stock ioctl exactly once")
    end
    local separate = true
    for _, update in ipairs(updates) do
        if update.waveform == screen.waveform_color then
            for _, stock in ipairs(expected) do
                if Geom:new(update):intersectWith(Geom:new(stock)) then separate = false end
            end
        end
    end
    T.check(separate, "Search leaves pixels covered by the other driver requests alone")
    T.check(#updates > #expected and coversChanges(before_overlap, updates),
        "Search still sends the changed pixels outside the unrelated updates")
    before_overlap:free()
    wait(1.45)
    T.eq(fullCount(), 0, "overlapping requests still give Search its full pause")
    wait(0.1)
    T.eq(fullCount(), 1, "overlapping requests still settle with one full refresh")
end
coincident(true)
coincident(false)

for _, search_first in ipairs{ true, false } do
    query(search_first and "book1" or "book")
    reset()
    if search_first then view:setQuery("book") end
    local page = chooser.page
    chooser:onNextPage()
    T.check(chooser.page ~= page, "the coincident page turn changes the page")
    if not search_first then view:setQuery("book2") end
    settle()
    T.check(#updates > 0 and fullCount() == 0, "a result page turn and query share a regional repaint")
    wait(1.6)
    T.eq(fullCount(), 1, "the final page settles with one refresh")
end

local function overResults(popup_first)
    reset()
    local before_popup = screen.bb:copy()
    local region = Geom:new{ x = 32, y = 64, w = 144, h = 128 }
    local popup = { paintTo = function(_, bb) bb:paintRect(region.x, region.y, region.w, region.h, BB.COLOR_BLACK) end,
        handleEvent = function() end }
    if popup_first then ui:show(popup, "ui", region) end
    view:setQuery(popup_first and "book" or "book03")
    if not popup_first then ui:show(popup, "ui", region) end
    settle()
    T.check(#updates > 1 and fullCount() == 0, "results under a popup only send regions")
    for _, update in ipairs(updates) do
        T.check(update.w * update.h < screen.bb.w * screen.bb.h, "no whole-screen update under the popup")
    end
    T.check(coversChanges(before_popup, updates), "the popup frame sends every changed pixel")
    before_popup:free()
    wait(1.6)
    T.eq(fullCount(), 0, "the popup cancels cleanup")
    ui:close(popup, "ui", region)
    settle()
end
overResults(true)
overResults(false)

-- Close other windows before the deadline so checking only when the timer
-- fires cannot pass the lifecycle tests.
local function cancel(label, action, reopen)
    if not chooser._storyteller_home.search_open then openSearch() end
    query(view.query == "book1" and "book2" or "book1")
    T.check(#updates > 0 and fullCount() == 0, label .. " starts with unsettled results")
    action()
    settle()
    if reopen then reopen(); settle() end
    reset()
    wait(2)
    T.eq(fullCount(), 0, label .. " has no late full refresh")
end

cancel("panel", function() overlay(true) end)
cancel("sheet", function() overlay(false) end)
query("book0")
clock = clock + 1.6 * 1000000
ui:_checkTasks() -- the cleanup is due, but this frame has not been sent
overlay(false)
settle()
T.eq(fullCount(), 0, "a sheet opened in the cleanup frame cancels the queued flash")
cancel("sleep", function() chooser.ui:onSuspend() end)
cancel("rotation", function() chooser = home.rotate(true) end)
view = chooser._storyteller_home
if not view.search then openSearch() else row = view.search end
cancel("opening a folder", function() home.show("/library/folder") end, function() chooser = home.show() end)
cancel("opening a book", function() chooser.ui:onShowingReader(); overlay(true) end, function() chooser = home.show() end)
cancel("Exit", function() chooser.ui:onClose() end, function() chooser = home.show() end)
cancel("X", function()
    reset()
    view:toggleSearch()
    settle()
    T.eq(fullCount(), 1, "X restores all books with one full refresh")
end)

openSearch()
query("book2")
wait(1.6)
reset()
row.input:edit("book0")
settle()
local field = updates[1]
T.check(field and field.waveform == screen.waveform_ui and complete_count == 0,
    "the field is sent before Search waits for any earlier update")
reset()
reject_wait = true
wait(apply_delay)
reject_wait = false
T.eq(complete_count, 1, "Search waits at most once for an earlier update even if the wait fails")
T.check(#updates > 0 and fullCount() == 0, "a failed completion wait does not redraw or flash")
for _, update in ipairs(updates) do
    T.eq(update.waveform, screen.waveform_color, "a failed completion wait sends just the Search regions")
end
wait(1.6)
T.eq(fullCount(), 1, "the failed wait leaves the cleanup scheduled")
reject_partial = true
query("book1")
reject_partial = false
T.check(rejected > 0 and #updates > 0, "a rejected color region gets a stock update")
T.eq(fullCount(), 0, "a rejected region gets a regional fallback")
query("book2")
local prior_rejections = rejected
reject_full = true
local prior_attempts = attempts
wait(1.6)
T.eq(rejected, prior_rejections + 1, "cleanup rejection reached the driver")
T.eq(attempts, prior_attempts + 1, "cleanup takes the stock driver's single attempt")
T.eq(ordinary_full, 1, "the rejected cleanup still went through the normal full queue")
T.finish()
