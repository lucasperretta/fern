local Device = require("device")
if not Device:isKobo() or Device.model ~= "Kobo_monza" then return end

local Event = require("ui/event")
local FileManagerUtil = require("apps/filemanager/filemanagerutil")
local UIManager = require("ui/uimanager")
local logger = require("logger")

local hold_microseconds = 550000
local page_directions = { LPgBack = -1, RPgBack = -1, LPgFwd = 1, RPgFwd = 1 }
local pending = {}

local function activeView()
    if Device.screen_saver_mode then return end
    local covered_reader
    for widget in UIManager:topdown_widgets_iter() do
        if not widget.invisible and not widget.toast then
            if not covered_reader and widget._plugin_chrome and widget._minimized and widget.ui_widget then
                -- The compact audiobook bar already forwards normal page keys to ReaderUI.
                -- Only skip that bar when the next real window is its own reader.
                covered_reader = widget.ui_widget
            else
                if widget.tearing_down or (covered_reader and widget ~= covered_reader) then return end
                if widget.name == "ReaderUI" and widget.document then return widget, widget.document end
                local chooser = widget.file_chooser
                if chooser and chooser.ui == widget and chooser.name == "filemanager"
                        and not widget.selected_files and chooser.path
                        and chooser.path:gsub("/+$", "") == FileManagerUtil.getHomeFolder():gsub("/+$", "") then
                    return widget, chooser
                end
                return
            end
        end
    end
end

local function activeFor(press)
    local view, target = activeView()
    return view == press.view and target == press.target
        and Device.screen:getRotationMode() == press.rotation
end

local readKey = Device.input.handleKeyBoardEv
function Device.input:handleKeyBoardEv(raw_event, ...)
    local event = readKey(self, raw_event, ...)
    local key = type(event) == "table" and event.args and event.args[1]
    if type(key) == "table" and page_directions[key.key] then
        -- Normalization already applied KOReader's button inversion and screen rotation.
        -- Remember the hardware code to pair release with press even if the screen rotates.
        event._kobo_page_button = raw_event.code
        if raw_event.time then
            event._kobo_page_time = raw_event.time.sec * 1000000 + raw_event.time.usec
        end
    end
    return event
end

local handleInputEvent = UIManager.handleInputEvent
function UIManager:handleInputEvent(event, ...)
    local code = type(event) == "table" and event._kobo_page_button
    if not code then return handleInputEvent(self, event, ...) end

    local press = pending[code]
    if event.handler == "onKeyPress" then
        pending[code] = nil
        local key = event.args[1]
        for _, pressed in pairs(key.modifiers) do
            if pressed then return handleInputEvent(self, event, ...) end
        end
        local view, target = activeView()
        if not view then return handleInputEvent(self, event, ...) end

        pending[code] = { view = view, target = target, stock_event = event, rotation = Device.screen:getRotationMode() }
        return
    end

    if not press then return handleInputEvent(self, event, ...) end
    if event.handler == "onKeyRelease" then
        pending[code] = nil
        if not activeFor(press) then return end
        local down = press.stock_event._kobo_page_time
        local up = event._kobo_page_time
        -- A repaint can delay input dispatch beyond a UI timer's deadline.
        -- Classify holds on release using the physical event timestamps.
        if not (down and up and up - down >= hold_microseconds) then
            handleInputEvent(self, press.stock_event, ...)
            return handleInputEvent(self, event, ...)
        end

        local backwards = page_directions[press.stock_event.args[1].key] < 0
        local view, target = press.view, press.target
        logger.info("Physical page hold:", backwards and "first" or "last", up - down, "us")
        if view.file_chooser == target then
            if target.page_num and target.page_num > 0 then
                if backwards then target:onFirstPage() else target:onLastPage() end
            end
        else
            view:handleEvent(Event:new(backwards and "GoToBeginning" or "GoToEnd"))
        end
    end
    -- Suppress repeats so the release performs exactly one navigation action.
end
