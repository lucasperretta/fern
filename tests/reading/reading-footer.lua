-- run-host:
-- covers: patches/2-fern-reading-footer.lua
-- tier: everyday
-- The reading footer never shows KOReader's progress bar or its page count, whatever is saved, and nothing
-- offers them (2-fern-reading-footer.lua). panel/reading-footer.lua has its page in the panel.
-- The stock ReaderFooter, its containers and ProgressWidget are the real ones and paint into a real buffer.
-- Only the text widget is a stand-in: it fills its box with one ink, so any other ink in the footer is the
-- bar's. The page count is found by its text, on every look at a footer with the patch. Scenarios first run
-- without the patch and must show the bar or the page count there; that is the check that the test can fail.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local patches, stock = T.repo .. "/patches", T.stock()
local W, H = 1264, 1680
local INK = 0x33 -- the stand-in text; the bar paints black, white and 0x88 or 0x55
local function noop() end
local function identity(v) return v end
local function yes() return true end

-- ── Stand-ins for the device and the parts with native code ─────────────
local screen = { w = W, h = H }
function screen:getWidth() return self.w end
function screen:getHeight() return self.h end
function screen:getSize() return { w = self.w, h = self.h } end
function screen:scaleBySize(n) return math.ceil(n * 2) end
function screen:scaleByDPI(n) return math.ceil(n * 2) end
local power = {
    isFrontlightOn = yes, frontlightIntensity = function() return 40 end, frontlightWarmth = function() return 20 end,
    getCapacity = function() return 72 end, isCharging = noop, isCharged = noop, getBatterySymbol = function() return "B" end,
}
package.loaded.device = setmetatable({ screen = screen, input = {}, getPowerDevice = function() return power end }, {
    __index = function(_, key)
        local has = { isTouchDevice = 1, hasBattery = 1, hasFrontlight = 1, hasNaturalLight = 1, hasFastWifiStatusQuery = 1, isKobo = 1 }
        return has[key] and yes or noop
    end,
})
package.loaded.logger = { dbg = noop, info = noop, warn = noop, err = noop }
package.loaded.dbg = { guard = noop, dassert = noop }
package.loaded.gettext = setmetatable({ pgettext = function(_, s) return s end, ngettext = identity },
    { __call = function(_, s) return s end })
package.loaded["ui/bidi"] = { mirroredUILayout = noop, wrap = identity, auto = identity }
package.loaded["ffi/util"] = { template = function(s, ...)
    local values = { ... }
    return (s:gsub("%%(%d)", function(i) return tostring(values[tonumber(i)]) end))
end }
package.loaded.datetime = { secondsToHour = function() return "9:41" end }
package.loaded["ui/font"] = { getFace = function(_, face, size) return { face = face, size = size } end }
package.loaded["ui/widget/fontchooser"] = { isFontRegistered = yes, getFontNameText = identity }
package.loaded["ui/widget/booklist"] = { setBookInfoCacheProperty = noop }
package.loaded["ui/network/manager"] = { isWifiOn = yes }
local sorter
-- As in KOReader, the class inherits its constructor.
package.loaded["ui/widget/sortwidget"] = setmetatable({}, { __index = { new = function(_, t) sorter = t return t end } })
package.loaded["ui/presets"] = { getPresets = noop, onLoadPreset = noop, genPresetMenuItemTable = noop }
for _, name in ipairs({ "multiinputdialog", "spinwidget", "iconwidget" }) do
    package.loaded["ui/widget/" .. name] = { new = function(_, t) return t end }
end
local ticks, actions = {}, nil
local UIManager = {
    nextTick = function(_, fn) ticks[#ticks + 1] = fn end,
    getTopmostVisibleWidget = function() return { name = "ReaderUI" } end,
    setDirty = noop, widgetRepaint = noop, scheduleIn = noop, unschedule = noop, show = noop,
}
package.loaded["ui/uimanager"] = UIManager
package.loaded.dispatcher = {
    removeAction = function(_, name) actions[name] = nil end,
    registerAction = function(_, name, value) actions[name] = actions[name] or value end,
}
-- util needs native modules at load; the footer only copies tables with it.
local function deepCopy(v)
    if type(v) ~= "table" then return v end
    local copy = {}
    for k, item in next, v do copy[k] = deepCopy(item) end
    return copy
end
package.loaded.util = { tableDeepCopy = deepCopy }
package.loaded["apps/reader/modules/readertoc"] = {} -- its row: panel/reading-footer.lua
G_defaults = { readSetting = function(_, key)
    return key == "DMINIBAR_CONTAINER_HEIGHT" and 14 or { x = 0, y = 12 / 13, w = 1, h = 1 / 13 }
end }
local store
G_reader_settings = {
    readSetting = function(_, key, default)
        if store[key] == nil then store[key] = default end
        return store[key]
    end,
    saveSetting = function(_, key, value) store[key] = value end,
    has = function(_, key) return store[key] ~= nil end,
    isTrue = function(_, key) return store[key] == true end,
}
local BB = require("ffi/blitbuffer")
local Widget = require("ui/widget/widget")
local TextWidget = Widget:extend{}
function TextWidget:setText(text) self.text = text end
function TextWidget:setMaxWidth(w) self.max_width = w end
function TextWidget:getSize() return { w = math.min(self.max_width or math.huge, 12 * #(self.text or "")), h = 20 } end
function TextWidget:getFittedText() return self.text end
function TextWidget:free() end
function TextWidget:paintTo(bb, x, y)
    local size = self:getSize()
    bb:paintRect(x, y, size.w, size.h, BB.Color8(INK))
end
package.loaded["ui/widget/textwidget"] = TextWidget

-- ── One opened book ─────────────────────────────────────────────────────
local COUNT, PAGE = "Current page (/)", "50 / 200" -- its row, and what it shows on page 50
-- `fern`: with the patch. `settings`: saved footer settings over stock's own.
local function open(fern, settings, mode, keep)
    if not keep then store = {} end
    package.loaded["apps/reader/modules/readerfooter"] = nil
    ticks, actions = {}, { toggle_chapter_progress_bar = { title = "Toggle chapter progress bar", reader = true } }
    local Footer = require("apps/reader/modules/readerfooter")
    Footer._stock_tap = Footer.TapFooter
    if fern then dofile(patches .. "/2-fern-reading-footer.lua") end
    for _, tick in ipairs(ticks) do tick() end
    if settings then
        store.footer = deepCopy(Footer.default_settings)
        for key, value in pairs(settings) do store.footer[key] = value end
    end
    if mode then store.reader_footer_mode = mode end
    local events = {}
    local ui = {
        document = {
            file = "book.epub", provider = "crengine", info = {}, configurable = { b_page_margin = 10, h_page_margins = { 10, 10 } },
            hasHiddenFlows = noop, getPageCount = function() return 200 end,
            getTotalPagesLeft = function(_, page) return 200 - page end,
        },
        toc = {
            getChapterPagesLeft = function() return 7 end, getChapterPagesDone = function() return 11 end,
            getChapterPageCount = function() return 19 end, getTocTicksFlattened = function() return { 20, 80, 140 } end,
            getTocTitleByPage = function() return "The Harbor" end,
        },
        annotation = { getNumberOfAnnotations = function() return 3 end },
        statistics = { getTimeForPages = function(_, pages) return pages .. "m" end },
        bookinfo = { expandString = function(_, text) return text end },
        doc_props = { authors = "A. Writer", display_title = "Tides" },
        menu = { registerToMainMenu = noop },
        rolling = {}, registerTouchZones = noop,
        handleEvent = function(_, event) events[#events + 1] = event.handler end,
    }
    local view = { view_mode = "page" }
    local footer = Footer:new{ ui = ui, view = view }
    view.footer = footer
    footer:onReaderReady()
    footer:onPageUpdate(50)
    return footer, events, Footer
end

-- What the footer paints: does it draw the bar, its text, and its height.
-- As ReaderView does, nothing is painted while the footer is off.
local function look(footer)
    local bb = BB.new(screen.w, screen.h)
    bb:fill(BB.COLOR_WHITE)
    local visible = footer.view.footer_visible
    if visible then footer:paintTo(bb, 0, 0) end
    local bar, text = false, false
    for y = visible and screen.h - footer:getHeight() or screen.h, screen.h - 1 do
        for x = 0, screen.w - 1 do
            local a = bb:getPixel(x, y).a
            if a == INK then text = true elseif a ~= 0xFF then bar = true end
        end
    end
    bb:free()
    if visible and footer.TapFooter ~= footer._stock_tap then -- with the patch
        local shows = footer.footer_text.text
        T.check(not shows:gsub("↣ 150 / 200", ""):find(" / ", 1, true), "the page count shows: " .. shows)
    end
    return { on = visible, bar = bar, text = text and footer.footer_text.text:find("%S") and footer.footer_text.text or "", h = visible and footer:getHeight() or 0 }
end

local eq = T.eq
-- The bar is there without the patch and gone with it.
local function gone(message, run)
    T.check(look((run(false))).bar, message .. ": the stock footer should draw the bar, or this proves nothing")
    local footer = run(true)
    local seen = look(footer)
    T.check(not seen.bar, message .. ": the bar is drawn")
    T.check(not seen.on or seen.text ~= "", message .. ": an empty strip is left")
    return seen, footer
end

local ITEMS = { "page_progress", "pages_left_book", "time", "pages_left", "battery", "percentage", "book_time_to_read",
    "chapter_time_to_read", "frontlight", "mem_usage", "wifi_status", "book_title", "book_chapter", "bookmark_count",
    "chapter_progress", "frontlight_warmth", "custom_text", "book_author", "page_turning_inverted" }
local function only(...)
    local settings = {}
    for _, name in ipairs(ITEMS) do settings[name] = false end
    for _, name in ipairs({ ... }) do settings[name] = true end
    return settings
end
local function with(settings, more)
    for key, value in pairs(more) do settings[key] = value end
    return settings
end

-- ── 1. A fresh install ──────────────────────────────────────────────────
do
    local seen = gone("empty settings", function(fern) return open(fern) end)
    eq(seen.on, false, "a fresh install starts with the footer off")
    eq(seen.h, 0, "and no strip")
    eq(store.footer.disable_progress_bar, false, "stock's own default is what is saved")
    eq(store.footer.page_progress, true, "for the page count too")
    eq(store.reader_footer_mode, nil, "and for the footer")
end

-- ── 2. Every form of a saved bar ────────────────────────────────────────
for _, thin in ipairs({ false, true }) do
    for _, chapter in ipairs({ false, true }) do
        for _, position in ipairs({ "above", "alongside", "below" }) do
            for _, all in ipairs({ false, true }) do
                local name = table.concat({ position, thin and "thin" or "thick", chapter and "chapter" or "book",
                    all and "all items" or "one item" }, ", ")
                local settings = { disable_progress_bar = false, progress_bar_position = position, progress_style_thin = thin,
                    chapter_progress_bar = chapter, all_at_once = all, initial_marker = false, toc_markers = true }
                local seen = gone(name, function(fern) return open(fern, settings, 3) end)
                -- The same reader with the bar and the page count switched off in KOReader.
                local plain = look((open(false, { disable_progress_bar = true, page_progress = false,
                    progress_bar_position = position, all_at_once = all }, 3)))
                T.check(seen.on and not seen.text:find("50 / 200", 1, true), name .. ": the time, without the page count")
                eq(seen.h, plain.h, name .. ": height without the bar")
                eq(seen.text, plain.text, name .. ": the same items")
                for key, value in pairs(settings) do
                    open(true, settings)
                    eq(store.footer[key], value, name .. ": the saved " .. key .. " is kept")
                end
            end
        end
    end
end
do
    -- Landscape, and a rotation while the book is open.
    local footer = open(true, { disable_progress_bar = false, progress_bar_position = "above" }, 3)
    screen.w, screen.h = H, W
    footer:onSetDimensions()
    local seen = look(footer)
    screen.w, screen.h = W, H
    T.check(seen.on and not seen.bar and seen.text ~= "", "no bar after a rotation")
end

-- ── 3. A footer that had only the bar ───────────────────────────────────
for _, all in ipairs({ false, true }) do
    local settings = with(only(), { all_at_once = all })
    local seen, footer = gone("only the bar", function(fern) return open(fern, settings, 1) end)
    eq(seen.on, false, "nothing to show: the footer is off")
    eq(seen.h, 0, "nothing to show: no strip")
    eq(store.reader_footer_mode, 1, "the saved footer choice is kept")
    eq(footer:TapFooter({ pos = { x = 600, y = 1660 } }), nil, "a tap at the foot goes to the page")
    eq(footer:onToggleFooterMode(), nil, "the footer gesture has nothing to turn on")
    eq(look(footer).on, false, "still off after both")
end
gone("only the bar and the filler", function(fern)
    return open(fern, with(only("dynamic_filler"), { all_at_once = true }), 1)
end)
gone("only the bar and external content without a provider", function(fern)
    return open(fern, with(only("additional_content"), { all_at_once = true }), 1)
end)
-- One item at a time, and the saved item is no longer enabled: only the bar showed.
eq(gone("only the bar, other items enabled", function(fern) return open(fern, only("time"), 1) end).text, "⌚ 9:41",
    "the item that is enabled takes its place")

-- ── 4. The other indicators ─────────────────────────────────────────────
do
    local Footer = select(3, open(false))
    local index = {}
    for i, name in ipairs(open(false).mode_index) do index[name] = i end
    for _, name in ipairs(ITEMS) do
        T.check(index[name], "unknown item " .. name)
        if name ~= "mem_usage" and name ~= "page_progress" then -- the page count: section 12 on
            local stock_look = look((open(false, only(name), index[name])))
            local fern_look = look((open(true, only(name), index[name])))
            T.check(stock_look.bar and stock_look.text ~= "" and fern_look.on and not fern_look.bar, name)
            eq(fern_look.text, stock_look.text, name .. " is unchanged")
        end
    end
    local all = with(only("time", "percentage", "page_progress", "battery", "book_title"), { all_at_once = true,
        disable_progress_bar = true, item_prefix = "letters", items_separator = "bullet",
        order = { [0] = "off", "percentage", "book_title", "time", "battery", "page_progress" } })
    local stock_look, fern_look = look((open(false, all))), look((open(true, all)))
    T.check(stock_look.text:find(" • 50 / 200$"), "the page count is the last item in KOReader")
    eq(fern_look.text .. " • " .. PAGE, stock_look.text, "all items: the same items, order, symbols and separators")
    eq(fern_look.h, stock_look.h, "at the same height")
    T.check(fern_look.text:find("^R: 25%% • Tides • 9:41"), fern_look.text)
    T.check(Footer.default_settings)
end

-- ── 5. On and off ───────────────────────────────────────────────────────
do
    local footer = open(true, { all_at_once = true, disable_progress_bar = false })
    footer:TapFooter({ pos = { x = 600, y = 1660 } })
    eq(look(footer).on, false, "a tap turns the footer off"); eq(store.reader_footer_mode, 0, "and saves it")
    footer:onToggleFooterMode()
    local seen = look(footer)
    T.check(seen.on and seen.text ~= "" and not seen.bar, "the gesture turns it on, without the bar")
    eq(footer.settings.lock_tap, false, "settings read through")
    footer.settings.lock_tap = true
    eq(store.footer.lock_tap, true, "a changed setting is saved")
    footer:TapFooter({ pos = { x = 600, y = 1660 } })
    eq(look(footer).on, true, "Lock status bar still stops the tap")
end
do
    -- The maintainer's settings: footer off. The players and the page stay where they are.
    for _, fern in ipairs({ false, true }) do
        local footer = open(fern, { lock_tap = true, reclaim_height = true }, 0)
        eq(look(footer).on, false, "a hidden footer stays hidden"); eq(footer.reclaim_height, true, "overlap is kept")
    end
end
do
    -- One item at a time: the same tour of items as stock, and never the bar alone.
    local function tour(fern)
        local footer = open(fern, with(only("time", "book_author", fern and "page_progress" or nil), { additional_content = true, disable_progress_bar = true,
            order = { [0] = "off", "page_progress", "additional_content", "time", "book_author" } }), 3)
        local texts, off = {}, 0
        for _ = 1, 12 do
            local seen = look(footer)
            if not seen.on then off = off + 1 end
            if seen.on and seen.text ~= "" then texts[#texts + 1] = seen.text end
            if fern then T.check(not seen.bar and (not seen.on or seen.text ~= ""), "tour: bar or empty strip") end
            footer:onToggleFooterMode()
        end
        return texts, off
    end
    local before = tour(false)
    local after, off = tour(true)
    eq(off, 4, "off once per round: a tap passes over external content without a provider")
    for i = 1, 6 do eq(after[i], before[i], "tour, item " .. i) end
end

-- ── 6. Presets ──────────────────────────────────────────────────────────
do
    local Footer = select(3, open(false))
    local function preset(settings, mode)
        local footer = deepCopy(Footer.default_settings)
        for key, value in pairs(settings) do footer[key] = value end
        return { footer = footer, reader_footer_mode = mode, reader_footer_custom_text = "x", reader_footer_custom_text_repetitions = 1 }
    end
    local function load(what)
        return function(fern)
            local footer = open(fern, { disable_progress_bar = true, all_at_once = true })
            footer:loadPreset(what)
            return footer
        end
    end
    for _, chapter in ipairs({ false, true }) do
        for _, position in ipairs({ "above", "alongside", "below" }) do
            local saved = preset({ chapter_progress_bar = chapter, progress_bar_position = position, all_at_once = true }, 1)
            local seen, footer = gone("a preset with the bar, " .. position, load(saved))
            T.check(seen.on, "the preset's items show")
            eq(saved.footer.disable_progress_bar, false, "the preset itself is unchanged")
            eq(store.footer.disable_progress_bar, false, "its choice is saved for KOReader")
            footer:refreshFooter(true, true)
            eq(look(footer).bar, false, "no bar after the next refresh")
            T.check(not look((open(true, nil, nil, true))).bar, "no bar when the next book opens")
        end
    end
    eq(gone("a preset with only the bar", load(preset(only(), 1))).on, false, "nothing to show: off")
    -- Stock shows the first enabled item after such a preset.
    local stale = preset(only("time"), 1)
    local stock_text = look((load(stale)(false))).text
    eq(gone("a preset saved while only the bar showed", load(stale)).text, stock_text, "its item shows")

    -- A preset saved in Fern.
    local footer = open(true, { disable_progress_bar = false, all_at_once = true }, 0)
    local built = footer:buildPreset()
    eq(built.reader_footer_mode, 0, "a hidden footer is saved as hidden")
    eq(built.footer.disable_progress_bar, false, "with the reader's own choice of the bar")
    eq(built.footer.text_font_size, 14, "and every other setting")
    eq(getmetatable(built.footer), nil, "as a plain table")
    footer = open(true, with(only(), { all_at_once = true }), 1)
    eq(footer:buildPreset().reader_footer_mode, 1, "only the bar: saved as on, as in KOReader")

    -- Saved hidden, one item at a time: loaded and overwritten, it stays hidden.
    footer = open(true, only("time"), 0)
    built = footer:buildPreset()
    for _ = 1, 2 do
        footer:loadPreset(built)
        eq(look(footer).on, false, "a preset saved hidden stays hidden")
        built = footer:buildPreset()
        eq(built.reader_footer_mode, 0, "also when it is overwritten unchanged")
    end
    footer:TapFooter({ pos = { x = 600, y = 1660 } })
    eq(look(footer).text, "⌚ 9:41", "the first tap after loading it shows the footer")
end

-- ── 7. Switching indicators ─────────────────────────────────────────────
local function rows(footer)
    local menu = {}
    footer:addToMainMenu(menu)
    return menu.status_bar.sub_item_table
end
local function find(list, label)
    for _, row in ipairs(list) do
        if (row.text or row.text_func and row.text_func()) == label then return row end
        local found = row.sub_item_table and find(row.sub_item_table, label)
        if found then return found end
    end
end
for _, all in ipairs({ false, true }) do
    local footer = open(true, with(only("time"), { all_at_once = all }), 3)
    local list = rows(footer)
    find(list, "Current time (⌚)").callback()
    eq(look(footer).on, false, "the last item off: no empty strip")
    find(list, "Book title").callback()
    local seen = look(footer)
    T.check(seen.on and seen.text == "Tides" and not seen.bar, "an item on: the footer is back with it")
end
-- The last item off: what is saved is what KOReader saves, so it agrees without the patch.
for _, case in ipairs({
    { "the bar on", {}, 3 }, { "the bar off", { disable_progress_bar = true }, 3 },
    { "all at once", { all_at_once = true }, 1 }, { "the footer off", {}, 0 },
    { "the footer and the bar off", { disable_progress_bar = true }, 0 },
    { "the filler left", { dynamic_filler = true }, 3 }, { "the filler left, the footer off", { dynamic_filler = true }, 0 },
}) do
    local saved, footer = {}, nil
    for _, fern in ipairs({ false, true }) do
        footer = open(fern, with(only("time"), case[2]), case[3])
        find(rows(footer), "Current time (⌚)").callback()
        saved[fern] = store.reader_footer_mode
    end
    eq(saved[true], saved[false], "the last item off, " .. case[1] .. ": the saved footer choice")
    eq(look(footer).on, false, "and no empty strip")
    if case[1] == "the bar on" then
        T.check(look((open(false, nil, nil, true))).bar, "KOReader without the patch shows its bar")
    end
end
do
    -- One item at a time, then all items at once.
    local footer = open(true, only("time", "book_title"), 3)
    find(rows(footer), "Show all selected items at once").callback()
    eq(look(footer).text, "⌚ 9:41 | Tides", "all enabled items show")
end

-- ── 8. External content ─────────────────────────────────────────────────
for _, all in ipairs({ false, true }) do
    local function timer() return "timer" end
    local footer, events = open(true, with(only(), { all_at_once = all }), 1)
    footer:addAdditionalFooterContent(timer)
    local seen = look(footer)
    T.check(seen.on and seen.text == "timer" and not seen.bar, "a plugin's content brings the footer back")
    eq(events[#events], "onSetPageBottomMargin", "and the page makes room")
    footer:removeAdditionalFooterContent(timer)
    eq(look(footer).on, false, "without it the footer goes again")
end

-- ── 9. Page flipping in fixed layout ────────────────────────────────────
do
    local footer = open(true, { all_at_once = true })
    footer:onEnterFlippingMode()
    footer.view.flipping_visible = true
    look(footer)
    local jumped
    footer.ui.handleEvent = function(_, event) jumped = event.handler end
    eq(footer:TapFooter({ pos = { x = 600, y = 1660 } }), nil, "with no bar to seek on, the tap goes to the page")
    eq(jumped, nil, "and jumps nowhere")
    footer.view.flipping_visible = false
    footer:onExitFlippingMode()
    T.check(look(footer).on and not look(footer).bar, "the footer is as before")

    gone("flipping with the footer off", function(fern)
        local hidden = open(fern, { all_at_once = true }, 0)
        hidden:onEnterFlippingMode()
        return hidden
    end)
    -- One item at a time, KOReader brings up the page count. Here the item in use stays.
    for _, mode in ipairs({ 3, 1 }) do
        local settings = with(only("time", "page_progress"), { disable_progress_bar = true })
        footer = open(false, settings, mode)
        footer:onEnterFlippingMode()
        footer:onUpdateFooter()
        eq(look(footer).text, PAGE, "KOReader shows the page count while flipping")
        footer = open(true, settings, mode)
        for _ = 1, 2 do
            footer:onEnterFlippingMode()
            footer:onPageUpdate(50)
            eq(look(footer).text, "⌚ 9:41", "the item in use stays while flipping")
            footer:onExitFlippingMode()
            eq(look(footer).text, "⌚ 9:41", "also afterwards")
        end
    end
    footer = open(true, only("time", "page_progress"), 0)
    footer:onEnterFlippingMode()
    eq(look(footer).on, false, "a footer that is off stays off while flipping")
    footer:onExitFlippingMode()
    -- All at once, the other items come up as in KOReader, and go again.
    footer = open(true, with(only("time", "page_progress"), { all_at_once = true }), 0)
    footer:onEnterFlippingMode()
    eq(look(footer).text, "⌚ 9:41", "all at once: the other items while flipping")
    footer:onExitFlippingMode()
    eq(look(footer).on, false, "off again afterwards")
    find(rows(footer), "Show all selected items at once").callback()
    footer:TapFooter({ pos = { x = 600, y = 1660 } })
    footer:onEnterFlippingMode(); footer:onExitFlippingMode()
    eq(look(footer).text, "⌚ 9:41", "an earlier round of flipping leaves nothing behind")
    -- Hidden for want of an item before flipping: the next item still brings it back.
    for _, all in ipairs({ false, true }) do
        footer = open(true, with(only("page_progress"), { all_at_once = all }), 1)
        footer:onEnterFlippingMode()
        eq(look(footer).on, false, "nothing to show while flipping")
        footer:onExitFlippingMode()
        find(rows(footer), "Current time (⌚)").callback()
        eq(look(footer).text, "⌚ 9:41", "the next item after flipping")
    end
    -- An item switched on while flipping, in a footer that is off: it is saved as off.
    footer = open(true, with(only("time", "page_progress"), { all_at_once = true }), 0)
    footer:onEnterFlippingMode()
    find(rows(footer), "Book title").callback()
    eq(store.reader_footer_mode, 0, "still saved as off")
    footer = open(true, only(), 1)
    footer:onEnterFlippingMode()
    eq(look(footer).on, false, "nothing to show while flipping: no strip")
end

-- ── 10. The settings page and the gesture ───────────────────────────────
do
    local function labels(list, out)
        for _, row in ipairs(list) do
            out[#out + 1] = row.text or row.text_func and row.text_func()
            if row.sub_item_table then labels(row.sub_item_table, out) end
        end
        return out
    end
    local settings = { all_at_once = true, disable_progress_bar = false }
    local before = labels(rows((open(false, settings))), {})
    local stock_actions = actions.toggle_chapter_progress_bar
    local footer = open(true, settings)
    local after = labels(rows(footer), {})
    local removed, i = {}, 1
    for _, label in ipairs(before) do
        if after[i] == label then i = i + 1 else removed[#removed + 1] = label end
    end
    eq(i, #after + 1, "the other rows keep their order")
    eq(removed[1], "Progress bar", "the page itself"); eq(removed[2], "Show progress bar", "its switch")
    eq(removed[#removed - 1], "Thick", "to its last row, Chapter marker width")
    eq(removed[#removed], COUNT, "and the page count's row under Status bar items")
    for _, label in ipairs(after) do
        T.check(not label:lower():find("progress bar") and not label:lower():find("chapter%-progress")
            and not label:lower():find("chapter marker"), "still offered: " .. label)
    end
    T.check(find(rows(footer), "Alignment: center").enabled_func(), "Alignment works, as without the bar in KOReader")

    T.check(stock_actions.reader, "stock offers the gesture action")
    eq(actions.toggle_chapter_progress_bar.condition, false, "Fern neither offers nor runs it")
    eq(actions.toggle_chapter_progress_bar.event, nil, "it has no event")
    footer:onToggleChapterProgressBar()
    eq(look(footer).bar, false, "the event draws no bar")
    local source = assert(io.open(stock .. "/frontend/dispatcher.lua")):read("*a")
    T.check(source:find('toggle_chapter_progress_bar = {category="none", event="ToggleChapterProgressBar"', 1, true),
        "the action has another name in this KOReader")
end

-- ── 11. Taking the patch away, and an unknown KOReader ──────────────────
do
    local settings = { disable_progress_bar = false, progress_bar_position = "below", chapter_progress_bar = true, toc_markers = false }
    local before = look((open(false, settings)))
    local footer = open(true, settings)
    footer:refreshFooter(true, true)
    footer.settings.disable_progress_bar = not footer.settings.disable_progress_bar
    eq(store.footer.disable_progress_bar, false, "nothing in Fern changes the saved choice")
    footer = open(true, { disable_progress_bar = true })
    footer.settings.disable_progress_bar = false
    eq(store.footer.disable_progress_bar, true, "nor a saved choice without the bar")
    open(true, settings):refreshFooter(true, true)
    local after = look((open(false, nil, nil, true)))
    T.check(after.bar and before.bar, "KOReader shows the bar again")
    eq(after.h, before.h, "at the same height"); eq(after.text, before.text, "with the same items")
end

-- ── 12. The page count ──────────────────────────────────────────────────
local BAR_ROW, TIME, TITLE, ALL = "Show progress bar", "Current time (⌚)", "Book title", "Show all selected items at once"
local foot = { pos = { x = 600, y = 1660 } }
local function reopen() return (open(true, nil, nil, true)) end
-- As after a restart, or an update of Fern: the settings come back from the file.
local function restart()
    store = deepCopy(store)
    return reopen()
end
local function shown(footer, want, message)
    local seen = look(footer)
    eq(seen.text, want, message)
    eq(seen.on, want ~= "", message .. ", footer")
    eq(seen.bar, false, message .. ", bar")
end
-- What KOReader shows without the patch: the same as if Fern had never run.
local function untouched(settings, mode, message)
    local want = look((open(false, settings, mode)))
    open(true, settings, mode)
    restart():refreshFooter(true, true)
    local got = look((open(false, nil, nil, true)))
    eq(got.bar, want.bar, message .. ": KOReader's bar")
    eq(got.text, want.text, message .. ": and its items"); eq(got.h, want.h, message .. ": at its height")
end
do
    -- A new install and one nobody has set up. The settings are KOReader's own.
    for _, case in ipairs({ { "a new install" }, { "saved defaults", {} }, { "saved defaults, footer on", {}, 1 },
        { "saved defaults, the bar off", { disable_progress_bar = true }, 1 },
        { "a plugin's content", { additional_content = true }, 1 } }) do
        local name, settings, mode = case[1], case[2], case[3]
        eq(look((open(false, settings, mode))).text, PAGE, name .. ": KOReader shows the page count")
        local footer = open(true, settings, mode)
        shown(footer, "", name)
        footer:refreshFooter(true, true)
        shown(footer, "", name .. ", refreshed")
        shown(restart(), "", name .. ", after a restart")
        untouched(settings, mode, name)

        -- Off like any footer: it opens with a tap, at the first other item, and stays.
        footer = open(true, settings, mode)
        find(rows(footer), TITLE).callback()
        shown(footer, "", name .. ": another item switched on")
        footer = restart()
        shown(footer, "", name .. ": and after a restart")
        footer:onEnterFlippingMode()
        shown(footer, "", name .. ": page flipping")
        footer:onExitFlippingMode()
        footer:TapFooter(foot)
        shown(footer, "⌚ 9:41", name .. ": the first tap")
        footer = restart()
        shown(footer, "⌚ 9:41", name .. ": and after a restart")
        for _ = 1, 20 do
            footer:TapFooter(foot)
            look(footer) -- never the page count
        end
    end
end
do
    -- Switched off for good in KOReader's settings.
    eq(look((open(true, { disabled = true }))).on, false, "a disabled footer")
    -- All items at once, chosen while off: a tap shows them, page flipping leaves it off.
    local footer = open(true)
    find(rows(footer), ALL).callback()
    shown(footer, "", "all at once chosen while off")
    footer:onEnterFlippingMode(); footer:onExitFlippingMode()
    footer = restart()
    shown(footer, "", "all at once, after page flipping and a restart")
    footer:TapFooter(foot)
    local text = look(footer).text
    T.check(text:find("9:41", 1, true), "the tap: " .. text)
    footer = restart()
    eq(look(footer).text, text, "and after a restart")
    -- One at a time again: the first item, also in the next book. The footer is one the reader has set up.
    find(rows(footer), ALL).callback()
    shown(footer, "⌚ 9:41", "one item at a time again")
    shown(restart(), "⌚ 9:41", "and after a restart")
    -- Every item switched off, then one on: still off, until a tap.
    footer = open(true)
    for _, row in ipairs(find(rows(footer), "Status bar items").sub_item_table) do
        if row.checked_func() then row.callback() end
    end
    shown(footer, "", "every item off in a footer that starts off")
    find(rows(footer), TIME).callback()
    shown(footer, "", "the next item on")
    footer = restart()
    footer:TapFooter(foot)
    shown(footer, "⌚ 9:41", "and a tap")
    -- A plugin's content does not turn on a footer that starts off.
    footer = open(true)
    footer:addAdditionalFooterContent(function() return "timer" end)
    shown(footer, "", "a plugin's content")
end
for _, all in ipairs({ false, true }) do
    -- Chosen by the reader, with the bar or without it, alone and with the time.
    for _, no_bar in ipairs({ false, true }) do
        local name = (all and "all at once" or "one at a time") .. (no_bar and ", the bar off" or ", the bar on")
        local settings = with(only("page_progress"), { all_at_once = all, disable_progress_bar = no_bar })
        eq(look((open(false, settings, 1))).text, PAGE, name .. ": KOReader shows the page count")
        local footer = open(true, settings, 1)
        shown(footer, "", name .. ", nothing else")
        shown(restart(), "", name .. ", nothing else, after a restart")
        eq(footer:onToggleFooterMode(), nil, name .. ": a tap has nothing to turn on")
        untouched(settings, 1, name)
        open(true, settings, 1)
        footer = restart()
        find(rows(footer), TIME).callback()
        shown(footer, "⌚ 9:41", name .. ": another item brings the footer back")
        shown(restart(), "⌚ 9:41", name .. ": and after a restart")

        settings = with(only("page_progress", "time"), { all_at_once = all, disable_progress_bar = no_bar })
        for mode = 1, 3, 2 do
            local events
            footer, events = open(true, settings, mode)
            shown(footer, "⌚ 9:41", name .. ", with the time")
            footer:onUpdateFooter(true)
            for _, event in ipairs(events) do T.check(event ~= "onReaderFooterVisibilityChange", "the page is not laid out twice") end
            shown(restart(), "⌚ 9:41", name .. ", with the time, after a restart")
            eq(store.reader_footer_mode, mode, "the saved footer choice is kept")
            untouched(settings, mode, name .. ", with the time")
        end
        -- Off stays off, and the first tap shows the time.
        footer = open(true, settings, 0)
        shown(footer, "", name .. ": a footer that was off")
        footer:TapFooter(foot)
        shown(footer, "⌚ 9:41", name .. ": its first tap")
    end
end
do
    -- Switched on, off and on: with KOReader's own items again it is still one the reader has set up.
    local footer = open(true, { book_title = true }, 1)
    shown(footer, "⌚ 9:41", "KOReader's own items and the title")
    find(rows(footer), TITLE).callback()
    shown(footer, "⌚ 9:41", "the title off")
    shown(restart(), "⌚ 9:41", "and after a restart")
    -- The last other item off: what is saved is what KOReader saves.
    for _, mode in ipairs({ 0, 3 }) do
        local saved = {}
        for _, fern in ipairs({ false, true }) do
            find(rows((open(fern, only("page_progress", "time"), mode))), TIME).callback()
            saved[fern] = store.reader_footer_mode
        end
        eq(saved[true], saved[false], "the last other item off, from " .. mode)
    end
end
do
    -- Nothing in Fern reads or changes the saved choice.
    for _, saved in ipairs({ true, false }) do
        local footer = open(true, with(only("time"), { page_progress = saved }), 3)
        for _, value in ipairs({ true, false }) do
            footer.settings.page_progress = value
            eq(footer.settings.page_progress, false, "it reads as off")
            footer:refreshFooter(true, true)
            shown(footer, "⌚ 9:41", "written by other code")
            eq(store.footer.page_progress, saved, "the saved choice stays")
        end
    end
    -- Marks an earlier version of the patch left in the saved footer and in presets.
    for _, mark in ipairs({ "kept", "hidden", "off" }) do
        for _, case in ipairs({ { {}, "" }, { only("page_progress"), "" }, { only("page_progress", "time"), "⌚ 9:41" } }) do
            local settings = with(deepCopy(case[1]), { fern_page_count = mark, fern_off_choices = "1, one, page_progress, " })
            shown(open(true, settings, 1), case[2], "a mark: " .. mark)
            shown(restart(), case[2], "a mark: " .. mark .. ", after a restart")
            local footer = open(true, only("book_title"), 12)
            footer:loadPreset({ footer = with(deepCopy(footer.default_settings), settings), reader_footer_mode = 1,
                reader_footer_custom_text = "x", reader_footer_custom_text_repetitions = 1 })
            shown(footer, case[2], "a mark in a preset: " .. mark)
        end
    end
end
do
    -- Presets saved in KOReader, loaded over a footer that shows the title.
    local Footer = select(3, open(false))
    local function load(items, mode, fern)
        local settings = deepCopy(Footer.default_settings)
        for key, value in pairs(items) do settings[key] = value end
        local footer = open(fern ~= false, only("book_title"), 12)
        footer:loadPreset({ footer = settings, reader_footer_mode = mode, reader_footer_custom_text = "x", reader_footer_custom_text_repetitions = 1 })
        return footer
    end
    for _, case in ipairs({
        { "a preset with KOReader's own items", {}, "" },
        { "a preset with the bar and the page count", only("page_progress"), "" },
        { "a preset with the page count only", with(only("page_progress"), { disable_progress_bar = true }), "" },
        { "a preset with the time too", only("page_progress", "time"), "⌚ 9:41" },
        { "a preset with the time, without the bar", with(only("page_progress", "time"), { disable_progress_bar = true }), "⌚ 9:41" },
        { "a preset, all at once", with(only("page_progress", "time"), { all_at_once = true }), "⌚ 9:41" },
    }) do
        T.check(look(load(case[2], 1, false)).text:find(PAGE, 1, true), case[1] .. ": KOReader shows the page count")
        shown(load(case[2], 1), case[3], case[1])
        eq(store.reader_footer_mode, 1, case[1] .. ": its footer choice is saved for KOReader")
        eq(store.footer.page_progress, true, case[1] .. ": and its page count")
        shown(restart(), case[3], case[1] .. ", after a restart")
    end
    -- On a new install, after changing its items.
    local own = deepCopy(Footer.default_settings)
    local fresh = open(true)
    find(rows(fresh), TITLE).callback()
    fresh:loadPreset({ footer = own, reader_footer_mode = 1, reader_footer_custom_text = "x", reader_footer_custom_text_repetitions = 1 })
    shown(fresh, "", "KOReader's own items on a new install")
    -- Saved in Fern: the reader's own choice for KOReader, never shown here.
    local footer = open(true, only("page_progress", "time"), 1)
    local built = footer:buildPreset()
    eq(built.footer.page_progress, true, "a preset saved in Fern keeps KOReader's page count")
    footer = open(true, only("book_title"), 12)
    footer:loadPreset(built)
    shown(footer, "⌚ 9:41", "a preset saved in Fern")
    shown(restart(), "⌚ 9:41", "a preset saved in Fern, after a restart")
end

-- ── 13. Arrange items ───────────────────────────────────────────────────
local function swap(footer, a, b) -- the reader swaps two items under Arrange items
    find(rows(footer), "Arrange items in status bar").callback()
    local list = sorter.item_table
    for i, item in ipairs(list) do
        if item.label == a then a = i elseif item.label == b then b = i end
    end
    list[a], list[b] = list[b], list[a]
    sorter.callback()
end
do
    local function listed()
        for i, item in ipairs(sorter.item_table) do
            if item.label == "page_progress" then return i end
        end
    end
    find(rows((open(false))), "Arrange items in status bar").callback()
    eq(listed(), 1, "KOReader lists the page count")
    local all = #sorter.item_table
    -- One item at a time and all at once, from KOReader's order and from the reader's own.
    for _, order in ipairs({ false, { [0] = "off", "battery", "book_title", "page_progress", "time" } }) do
        for _, at_once in ipairs({ false, true }) do
            local settings = with(only("page_progress", "time", "book_title"), { order = order or nil, all_at_once = at_once })
            local footer = open(true, settings, 3)
            find(rows(footer), "Arrange items in status bar").callback()
            eq(listed(), nil, "Fern does not"); eq(#sorter.item_table, all - 1, "and lists every other item")
            eq(next(package.loaded["ui/widget/sortwidget"]), nil, "the list widget is as it was")
            swap(footer, "time", "book_title")
            eq(listed(), nil, "nor after saving the order")
            local time_first = order and true or false
            local want = time_first and "⌚ 9:41" or "Tides"
            if at_once then want = time_first and "⌚ 9:41 | Tides" or "Tides | ⌚ 9:41" end
            shown(footer, want, "rearranged")
            -- The saved order is complete: each item once, the page count where it was.
            local seen = {}
            for i = 1, all do seen[store.footer.order[i]] = i end
            local count = 0
            for _ in pairs(seen) do count = count + 1 end
            eq(count, all, "every item is in the saved order"); eq(#store.footer.order, all, "once")
            eq(seen.page_progress, order and 3 or 1, "the page count keeps its place for KOReader")
            if at_once then shown(restart(), want, "rearranged, after a restart") end
        end
    end
    -- The item on screen switched off after rearranging: the next one takes its place.
    local footer = open(true, only("page_progress", "time", "book_title"), 3)
    swap(footer, "time", "book_title")
    find(rows(footer), TITLE).callback()
    shown(footer, "⌚ 9:41", "the item on screen off")
    -- Only the page count and one more: nothing to arrange.
    eq(find(rows((open(true, only("page_progress", "time"), 3))), "Arrange items in status bar").enabled_func(), false, "one item")
    -- A footer that starts off stays off.
    footer = open(true)
    swap(footer, "battery", "time")
    shown(footer, "", "a new install, rearranged")
    shown(restart(), "", "and after a restart")
    -- A preset with another order, standing at the page count.
    local settings = deepCopy(select(3, open(false)).default_settings)
    settings.order = { [0] = "off", "time", "battery", "page_progress" }
    footer = open(true)
    footer:loadPreset({ footer = settings, reader_footer_mode = 3, reader_footer_custom_text = "x", reader_footer_custom_text_repetitions = 1 })
    shown(footer, "", "a preset with another order, standing at the page count")
    shown(restart(), "", "and after a restart")
end

-- ── 14. Choices made in KOReader without the patch, after Fern ──────────
do
    local function tap(footer) footer:TapFooter(foot) end
    local function row(label) return function(footer) find(rows(footer), label).callback() end end
    local both = only("page_progress", "time")
    for _, case in ipairs({
        -- what was saved before Fern, what the reader does in KOReader, what Fern then shows
        { "a new install, the bar off", nil, { row(BAR_ROW) }, "" },
        { "a new install, on to the time", nil, { tap }, "⌚ 9:41" },
        { "a new install, the bar off, on to the time", nil, { row(BAR_ROW), tap }, "⌚ 9:41" },
        { "a new install, the page count off", nil, { row(COUNT) }, "⌚ 9:41" },
        { "a new install, the page count off and on", nil, { row(COUNT), row(COUNT) }, "⌚ 9:41" },
        { "a new install, another item on", nil, { row(TITLE) }, "⌚ 9:41" },
        { "a new install, the time in the page count's place", nil,
            { function(footer) swap(footer, "page_progress", "time") end }, "⌚ 9:41" },
        { "a new install, nothing changed", nil, {}, "" },
        { "the bar and the page count, the bar off", only("page_progress"), { row(BAR_ROW) }, "" },
        { "the time, the page count on", only("time"), { row(COUNT) }, "⌚ 9:41", 3 },
        { "with the time, the bar off", both, { row(BAR_ROW) }, "⌚ 9:41" },
        { "with the time, nothing changed", both, {}, "⌚ 9:41" },
    }) do
        for _, as_preset in ipairs({ false, true }) do
            local name = case[1] .. (as_preset and ", as a preset" or "")
            open(true, case[2], case[2] and (case[5] or 1))
            restart()
            store = deepCopy(store)
            local footer = open(false, nil, nil, true)
            for _, act in ipairs(case[3]) do act(footer) end
            if as_preset then
                local preset = deepCopy(footer:buildPreset())
                footer = open(true, only("book_author"), 18)
                footer:loadPreset(preset)
            else
                footer = restart()
            end
            shown(footer, case[4], name)
            shown(restart(), case[4], name .. ", after a restart")
        end
    end
    -- All at once in KOReader.
    open(true)
    row(ALL)(open(false, nil, nil, true))
    local text = look(restart()).text
    T.check(text:find("9:41", 1, true), "all at once in KOReader: " .. text)
    -- Changed in Fern, a footer that starts off stays off, also through a preset.
    for _, act in ipairs({ row(TITLE), row(ALL), function(footer) swap(footer, "battery", "time") end }) do
        local footer = open(true)
        act(footer)
        local preset = deepCopy(footer:buildPreset())
        shown(restart(), "", "changed in Fern")
        footer = open(true, only("book_author"), 18)
        footer:loadPreset(preset)
        shown(footer, "", "changed in Fern, as a preset")
        shown(restart(), "", "changed in Fern, as a preset, after a restart")
    end
end

-- ── 15. Switched off by the reader ──────────────────────────────────────
for _, all in ipairs({ false, true }) do
    local settings = with(only("page_progress"), { all_at_once = all })
    local footer
    for _, fern in ipairs({ false, true }) do
        footer = open(fern, settings, 0)
        find(rows(footer), TIME).callback()
        eq(look(footer).on, false, "the time on, in a footer the reader switched off")
        eq(store.reader_footer_mode, 0, "saved as off")
    end
    shown(restart(), "", "the time on, after a restart")
    footer = restart()
    footer:TapFooter(foot)
    shown(footer, "⌚ 9:41", "the next tap shows it")
    -- Off and on again, still off. One that is on comes back.
    footer = open(true, with(only("page_progress", "time"), { all_at_once = all }), 0)
    find(rows(footer), TIME).callback(); find(rows(footer), TIME).callback()
    shown(footer, "", "the time off and on in a footer that is off")
    footer = open(true, settings, 1)
    find(rows(footer), TIME).callback()
    shown(footer, "⌚ 9:41", "the time on in a footer that is on")
end
-- With no item on at all, the first one turns it on, as in KOReader.
for _, fern in ipairs({ false, true }) do
    local footer = open(fern, only(), 0)
    find(rows(footer), TIME).callback()
    eq(look(footer).text, "⌚ 9:41", "the first item of all in a footer that is off")
end
-- All at once and back leaves it off for the rows that follow, as in KOReader.
for _, fern in ipairs({ false, true }) do
    local footer = open(fern, with(only("page_progress", "time", "book_title"), { all_at_once = true }), 0)
    for _, label in ipairs({ ALL, TIME }) do find(rows(footer), label).callback() end
    eq(look(footer).on, false, "one item at a time again, then the time off, in a footer that is off")
    eq(store.reader_footer_mode, 0, "saved as off")
end
do
    package.loaded["apps/reader/modules/readerfooter"] = { init = noop, default_settings = {} }
    ticks = {}
    dofile(patches .. "/2-fern-reading-footer.lua")
    local other = package.loaded["apps/reader/modules/readerfooter"]
    T.check(other.init == noop and not other._fern_no_bar and #ticks == 0, "an unknown footer is left alone")
end
T.finish()
