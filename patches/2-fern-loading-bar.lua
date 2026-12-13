--[[
Fern's in-book loading bar (R72). Loads patches/FernLoadingBar.lua as
package.loaded.fern_loading_bar, and moves the book's own waits onto it:

- CREngine's load and re-render progress (stock ReaderRolling
  showEngineProgress): stock drew a black third-of-the-screen bar near the
  top-left corner, below the top status bar when shown, with a tick at 50 %,
  and left it for the page repaint to cover. It is now the full-width bar on
  the screen's top edge, same values (loading, then layout, then the cache
  save unfilling it), same 2 s delay before it appears, at most one strip
  refresh a second, and a clearing refresh of the strip once it is done.
  A load error clears it too. "cre_show_progress" = false still hides it.
- The audiobook plugin's background load shows it from its player
  (AudiobookPlayer:setLoadingText), through the lookup.
- Closing the reader drops the bar, so it never lingers over Home.
- While the book-opening card is up, the engine leaves its reading progress
  untouched. Later re-renders and cache saves use the top edge as usual.

Delete this file (FernLoadingBar.lua may stay) to get stock's engine bar
back; the audiobook player then shows only its loading line.
]]
local logger = require("logger")

local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Bar = package.loaded.fern_loading_bar
if not Bar then
    local ok, loaded = pcall(dofile, directory .. "FernLoadingBar.lua")
    if not ok or type(loaded) ~= "table" then
        logger.warn("Fern loading bar: FernLoadingBar.lua did not load:", loaded)
        return
    end
    Bar = loaded
end

local ok_rolling, ReaderRolling = pcall(require, "apps/reader/modules/readerrolling")
if ok_rolling and type(ReaderRolling) == "table" then
    local time = require("ui/time")
    local INITIAL_DELAY = time.s(2)    -- as stock: only waits longer than this show
    local UPDATE_DELAY = time.s(1)     -- stock: 500 ms; one strip refresh a second at most

    function ReaderRolling:showEngineProgress(percent)
        -- The load is over: the card's slot (if any) is gone, even with the bar off.
        if not percent then Bar.setDirectTarget(nil) end
        if G_reader_settings and G_reader_settings:isFalse("cre_show_progress") then return end
        if percent then
            local now = time.now()
            if self.engine_progress_update_not_before and now < self.engine_progress_update_not_before then
                return
            end
            if not self.engine_progress_update_not_before then
                self.engine_progress_update_not_before = now + INITIAL_DELAY
                return
            end
            -- The UI loop is blocked until the engine is done: paint straight
            -- to the screen, and only when the fill moved.
            local target = Bar.directTarget()
            local width = target and target.w or Bar.strip().w
            local filled = select(2, Bar.span(width, percent))
            if filled ~= self._fern_bar_filled then
                self._fern_bar_filled = filled
                if target then Bar.paintTarget(percent) else Bar.paintDirect(percent) end
            end
            self.engine_progress_update_not_before = now + UPDATE_DELAY
        else
            self.engine_progress_update_not_before = nil
            self._fern_bar_filled = nil
            -- Only a top-edge paint is cleared: a fill in the card needs nothing.
            Bar.clearDirect()
        end
    end

    -- The reader is ready: later engine work (a partial re-render) uses the top edge.
    local onReaderReady = ReaderRolling.onReaderReady
    function ReaderRolling:onReaderReady(...)
        Bar.setDirectTarget(nil)
        if onReaderReady then return onReaderReady(self, ...) end
    end

    local handleEngineCallback = ReaderRolling.handleEngineCallback
    if type(handleEngineCallback) == "function" then
        function ReaderRolling:handleEngineCallback(ev, ...)
            local result = handleEngineCallback(self, ev, ...)
            -- Stock leaves its bar up after a load error; clear ours.
            if ev == "OnLoadFileError" then self:showEngineProgress() end
            return result
        end
    end
else
    logger.warn("Fern loading bar: ReaderRolling not found; the engine keeps its own bar")
end

local ok_ui, ReaderUI = pcall(require, "apps/reader/readerui")
if ok_ui and type(ReaderUI) == "table" and type(ReaderUI.onClose) == "function" then
    local onClose = ReaderUI.onClose
    function ReaderUI:onClose(...)
        -- The next screen repaints in full: no clearing refresh of its own.
        Bar.stopAll(true)
        -- The cache save on close never paints into an opening card's slot.
        Bar.setDirectTarget(nil)
        return onClose(self, ...)
    end
end
