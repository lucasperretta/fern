--[[
The reading footer without its progress bar and page count.

KOReader's reading footer can draw a progress bar, for the whole book or for
the chapter, and the page count (its "Current page"). Fern never shows either
(maintainer, 2026-12-22). The footer's other indicators, their order and
settings, and its on and off stay KOReader's own.

- While Fern runs, the footer reads its saved settings through a view that
  always answers "no bar" and "no page count". The saved choices are neither
  read nor changed, so KOReader without this patch shows both again if they
  were on. Presets keep their own choices in the same way.
- A footer that stood at the page count shows the first of its other
  indicators. One that nobody has set up, as on a new install, starts off.
- A footer with nothing else to show is hidden, so no empty strip stays.
  It comes back as soon as there is an indicator to show.
- The Progress bar page and the page count's row leave the settings, and with
  them the panel and Menu search. Arrange items doesn't list the page count.
  The gesture action for the chapter bar is no longer offered or run.
  The setting for chapter ticks stays without naming a bar in the footer.

With a different ReaderFooter, nothing here is installed.
]]
local ReaderFooter = require("apps/reader/modules/readerfooter")
local _ = require("gettext")
local util = require("util")
local T = require("ffi/util").template

if ReaderFooter._fern_no_bar then return end

local BAR = "disable_progress_bar"
local COUNT = "page_progress"
local stock = {}
for _i, name in ipairs({
    "init", "set_has_no_mode", "applyFooterMode", "refreshFooter", "buildPreset", "loadPreset",
    "addAdditionalFooterContent", "removeAdditionalFooterContent", "addToMainMenu", "TapFooter",
    "onToggleFooterMode", "onEnterFlippingMode", "onExitFlippingMode", "updateFooterTextGenerator",
    "textOptionTitles",
}) do
    stock[name] = ReaderFooter[name]
    if type(stock[name]) ~= "function" then stock = nil break end
end
if not stock or type(ReaderFooter.default_settings) ~= "table" or ReaderFooter.default_settings[BAR] == nil
        or type(ReaderFooter.textGeneratorMap) ~= "table" then
    require("logger").warn("Fern reading footer: unknown ReaderFooter, it is left as it is")
    return
end
ReaderFooter._fern_no_bar = true

-- ── A footer nobody has set up ──────────────────────────────────────────
-- On a new install the saved table is this same one, so keep a copy.
local shipped = util.tableDeepCopy(ReaderFooter.default_settings)

local function savedMode()
    return G_reader_settings:readSetting("reader_footer_mode") or ReaderFooter.mode
end

-- One item at a time, at the page count, with KOReader's own choice of items.
local function asShipped(footer, mode)
    local item = footer.order and footer.order[mode] or mode == ReaderFooter.mode and COUNT
    if footer.all_at_once or item ~= COUNT then return false end
    for name in pairs(ReaderFooter.textGeneratorMap) do
        -- A plugin turns on additional content, not the reader.
        if name ~= "additional_content" and (footer[name] or false) ~= (shipped[name] or false) then return false end
    end
    return true
end

-- ── Settings without the bar and the page count ─────────────────────────
local function withoutBar(saved)
    return setmetatable({}, {
        saved = saved,
        __index = function(_t, key)
            if key == BAR then return true end
            if key == COUNT then return false end
            return saved[key]
        end,
        __newindex = function(_t, key, value)
            if key ~= BAR and key ~= COUNT then saved[key] = value end
        end,
    })
end

local function savedSettings(settings)
    local view = getmetatable(settings)
    return view and view.saved or settings
end

-- Stock init and loadPreset take the saved table and lay the footer out at
-- once. The saved choices are put back before anything else can read them.
local function layOut(self, saved, call, ...)
    local bar, count = saved[BAR], saved[COUNT]
    saved[BAR], saved[COUNT] = true, false
    local ok, err = pcall(call, self, ...)
    saved = savedSettings(self.settings or saved)
    saved[BAR], saved[COUNT] = bar, count
    self.settings = withoutBar(saved)
    if not ok then error(err, 0) end
end

-- ── Nothing to show ─────────────────────────────────────────────────────
-- Some items never show anything themselves: the filler, and external
-- content while no plugin provides any.
local function shows(self, name)
    return self.settings[name] and name ~= "dynamic_filler"
        and (name ~= "additional_content" or #self.additional_footer_content > 0)
end

-- Stock calls this after every change of the order, but goes on looking up
-- positions in the order the book was opened with. One item at a time, it also
-- moves a hidden footer to its first item, and a later change then shows it.
function ReaderFooter:updateFooterTextGenerator(...)
    for i = 0, #self.mode_index do self.mode_list[self.mode_index[i]] = i end
    local off = self.mode == self.mode_list.off
    local result = stock.updateFooterTextGenerator(self, ...)
    if off then self.mode = self.mode_list.off end
    return result
end

-- Stock returns the first enabled item and notes whether there is one.
function ReaderFooter:set_has_no_mode()
    for i, name in ipairs(self.mode_index) do
        if shows(self, name) then
            self.has_no_mode = false
            return i
        end
    end
    self.has_no_mode = true
end

local function hasContent(self, mode)
    if mode == self.mode_list.off or self.has_no_mode then return false end
    -- A preset picks its item right after the footer is switched on.
    return self.settings.all_at_once or self._fern_loading_preset or shows(self, self.mode_index[mode])
end

-- `_fern_idle` is the mode of a footer that is on with nothing to show.
function ReaderFooter:applyFooterMode(mode)
    mode = mode or self.mode
    self._fern_idle = nil
    if mode ~= self.mode_list.off and not hasContent(self, mode) then
        self._fern_idle = mode
        mode = self.mode_list.off
    end
    return stock.applyFooterMode(self, mode)
end

-- Hide the footer when its last item is gone, or show another item of it.
-- Bring a hidden one back when it has something to show again.
local function settle(self)
    local first = self:set_has_no_mode()
    if self.view.footer_visible then
        if hasContent(self, self.mode) then return end
        self:applyFooterMode(first or self.mode_list.page_progress)
    elseif self._fern_idle and hasContent(self, self._fern_idle) then
        self:applyFooterMode(self._fern_idle)
    end
end

function ReaderFooter:init(...)
    local saved, mode = G_reader_settings:readSetting("footer", self.default_settings), savedMode()
    layOut(self, saved, stock.init, ...)
    local start
    if asShipped(saved, mode) then
        start = self.mode_list.off
    elseif self.has_no_mode then
        if mode ~= self.mode_list.off then self._fern_idle = mode end
    elseif self._fern_idle then
        -- It stood at the page count, or at an item that is off: show the first that is on.
        start = self:set_has_no_mode()
    end
    if start then
        self.view.footer_visible = nil -- no change to lay out for, as in stock init
        self:applyFooterMode(start)
    end
end

function ReaderFooter:refreshFooter(...)
    settle(self)
    return stock.refreshFooter(self, ...)
end

-- Before the book is ready there is no layout to refresh yet.
local function refreshIfReady(self)
    if self.updateFooterText == self._updateFooterText then self:refreshFooter(true, true) end
end

function ReaderFooter:addAdditionalFooterContent(...)
    stock.addAdditionalFooterContent(self, ...)
    local first = self:set_has_no_mode()
    if self._fern_idle and first then
        self:applyFooterMode(self.settings.all_at_once and self._fern_idle or first)
        refreshIfReady(self)
    end
end

function ReaderFooter:removeAdditionalFooterContent(...)
    stock.removeAdditionalFooterContent(self, ...)
    local visible, mode = self.view.footer_visible, self.mode
    settle(self)
    if self.view.footer_visible ~= visible or self.mode ~= mode then refreshIfReady(self) end
end

-- A tap that cycles through the items passes over one with nothing to show.
function ReaderFooter:onToggleFooterMode(...)
    local result = stock.onToggleFooterMode(self, ...)
    if result and self._fern_idle and not self.has_no_mode then
        self.mode = self._fern_idle
        return self:onToggleFooterMode(...)
    end
    return result
end

-- ── Page flipping ───────────────────────────────────────────────────────
-- Stock brings up the page count, with the bar to tap on. Without them, one
-- item at a time stays as it is. All at once, the other items still come up.
function ReaderFooter:onEnterFlippingMode(...)
    if not self.settings.all_at_once or self.has_no_mode then return end
    stock.onEnterFlippingMode(self, ...)
    -- Stock fills in the text on the next page turn; until then only the bar showed.
    self:onUpdateFooter()
end

function ReaderFooter:onExitFlippingMode(...)
    if not self.orig_mode then return end
    stock.onExitFlippingMode(self, ...)
    self.orig_mode = nil
end

-- With no bar to seek on, the tap goes on to the page below.
function ReaderFooter:TapFooter(ges, ...)
    if self.view.flipping_visible and ges then return end
    return stock.TapFooter(self, ges, ...)
end

-- ── Presets ─────────────────────────────────────────────────────────────
function ReaderFooter:buildPreset(...)
    local view = self.settings
    self.settings = savedSettings(view)
    local ok, preset = pcall(stock.buildPreset, self, ...)
    self.settings = view
    if not ok then error(preset, 0) end
    -- Stock turns a hidden footer on in the preset, for the bar's sake.
    preset.reader_footer_mode = self._fern_idle or self.mode
    return preset
end

function ReaderFooter:loadPreset(preset, ...)
    local copy = util.tableDeepCopy(preset)
    if asShipped(copy.footer, copy.reader_footer_mode) then copy.reader_footer_mode = self.mode_list.off end
    self._fern_loading_preset = true
    local ok, err = pcall(layOut, self, copy.footer, stock.loadPreset, copy, ...)
    self._fern_loading_preset = nil
    if not ok then error(err, 0) end
    G_reader_settings:saveSetting("reader_footer_mode", preset.reader_footer_mode)
end

-- ── Settings page and gestures ──────────────────────────────────────────
-- The first enabled item as stock counts them, in the settings as saved.
local function stockFirst(self)
    local has_no_mode, view = self.has_no_mode, self.settings
    self.settings = savedSettings(view)
    local first = stock.set_has_no_mode(self)
    self.has_no_mode, self.settings = has_no_mode, view
    return first
end

-- Once the reader has changed the items in Fern, the footer is one they have set
-- up: a saved choice that still stands at the page count becomes what shows now.
local function keepShown(self)
    if self.mode_index[savedMode()] == COUNT and not self._fern_idle then
        G_reader_settings:saveSetting("reader_footer_mode", self.mode)
    end
end

-- With its last item off, one item at a time, stock keeps the footer on for
-- the bar alone. Save what it would, so KOReader without this patch agrees.
local function wrapItem(self, row)
    local callback = row.callback
    row.callback = function(...)
        local before, mode = stockFirst(self), self._fern_idle or self.mode
        -- Stock turns the footer on with its first item. To it, a saved page
        -- count is one already, so a footer the reader switched off stays off.
        if before and not self._fern_idle then self.has_no_mode = false end
        callback(...)
        if self.has_no_mode and not self.settings.all_at_once then
            local first, off = stockFirst(self), self.mode_list.off
            if mode ~= off or (before == nil) ~= (first == nil) then
                mode = first or savedSettings(self.settings)[BAR] and off or self.mode_list.page_progress
                self._fern_idle = mode ~= off and mode or nil
                G_reader_settings:saveSetting("reader_footer_mode", mode)
            end
        end
        keepShown(self)
    end
end

-- Arrange items lists every item, on or off. The page count is left out of the
-- list and keeps its place in the saved order, for KOReader without this patch.
local function wrapArrange(row)
    local callback = row.callback
    row.callback = function(...)
        local SortWidget = require("ui/widget/sortwidget")
        local new = rawget(SortWidget, "new")
        SortWidget.new = function(class, options)
            SortWidget.new = new
            local list, save = options.item_table, options.callback
            for i, item in ipairs(list) do
                if item.label == COUNT then
                    table.remove(list, i)
                    options.callback = function(...)
                        table.insert(list, i, item)
                        save(...)
                        table.remove(list, i)
                    end
                    break
                end
            end
            return class:new(options)
        end
        local ok, err = pcall(callback, ...)
        SortWidget.new = new
        if not ok then error(err, 0) end
    end
end

function ReaderFooter:addToMainMenu(menu_items, ...)
    local result = stock.addToMainMenu(self, menu_items, ...)
    local rows = menu_items.status_bar and menu_items.status_bar.sub_item_table or {}
    for i = #rows, 1, -1 do
        local text, items = rows[i].text, rows[i].sub_item_table
        if text == _("Progress bar") then
            table.remove(rows, i)
        elseif text == _("Status bar items") then
            for j = #items, 1, -1 do
                if items[j].text_func() == self:textOptionTitles(COUNT) then
                    table.remove(items, j)
                else
                    wrapItem(self, items[j])
                end
            end
        elseif text == _("Configure items") then
            for _i, row in ipairs(items) do
                if row.text == _("Arrange items in status bar") then
                    wrapArrange(row)
                elseif row.text_func and row.text_func() == self:textOptionTitles("all_at_once") then
                    local callback = row.callback
                    row.callback = function(...)
                        callback(...)
                        keepShown(self)
                    end
                end
            end
        end
    end
    return result
end

-- "Progress bars: 12 ticks" also serves skimming and chapter navigation.
local ok_toc, ReaderToc = pcall(require, "apps/reader/modules/readertoc")
local addTocToMainMenu = ok_toc and ReaderToc.addToMainMenu
if addTocToMainMenu then
    function ReaderToc:addToMainMenu(menu_items, ...)
        local result = addTocToMainMenu(self, menu_items, ...)
        local row = menu_items.toc_ticks_level_ignore
        local text = row and row.text_func
        if text then
            row.text_func = function() return T(_("Chapter ticks: %1"), text():match("%d+") or 1) end
            row.help_text = _("The progress bar in the skim dialog can become cramped when the table of contents is complex. This allows you to restrict the number of tick marks.")
        end
        return result
    end
end

-- Keep old gesture assignments readable without offering or running them.
-- On the first UI tick, so the action list doesn't load ahead of the patches.
require("ui/uimanager"):nextTick(function()
    local ok, Dispatcher = pcall(require, "dispatcher")
    if not ok or not Dispatcher.removeAction or not Dispatcher.registerAction then return end
    Dispatcher:removeAction("toggle_chapter_progress_bar")
    Dispatcher:registerAction("toggle_chapter_progress_bar", {
        category = "none", title = _("Chapter progress bar (removed)"), condition = false,
    })
end)
