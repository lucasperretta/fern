local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local IconWidget = require("ui/widget/iconwidget")
local IconButton = require("ui/widget/iconbutton")
local InputText = require("ui/widget/inputtext")
local UIManager = require("ui/uimanager")
local _ = require("gettext")

local Screen = Device.screen
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Press = dofile(directory .. "../KoboPressFeedback.lua")
Press.zone = "library" -- the theme's "Where colors apply"
local Search = {}

local function keyboardHeight(row)
    if row.input:isKeyboardVisible() then
        local size = row.input:getKeyboardDimen()
        return size and size.h or 0
    end
    return 0
end

function Search.showKeyboard(row)
    if row.disposed then return end
    row.input:focus()
    row.input:onShowKeyboard()
end

function Search.hideKeyboard(row)
    row.input:onCloseKeyboard()
    row.input:unfocus()
end

function Search.dispose(row)
    if row.disposed then return end
    row.disposed = true
    UIManager:unschedule(row.apply_query)
    Search.hideKeyboard(row)
    if row.input.keyboard then row.input.keyboard:free() end
    row:free()
end

function Search.new(controller, width, height)
    local parent = controller.chooser.ui
    local unit = height / 43
    local icon_size = math.floor(21 * unit + 0.5)
    local search_width = math.floor(38 * unit + 0.5)
    local close_width = math.floor(42 * unit + 0.5)
    local close_side = math.floor((close_width - icon_size) / 2)
    local close_top = math.floor((height - icon_size) / 2)
    local row
    local close = Press.icon(IconButton, {
        icon = "close",
        width = icon_size,
        height = icon_size,
        padding_left = close_side,
        padding_right = close_width - icon_size - close_side,
        padding_top = close_top,
        padding_bottom = height - icon_size - close_top,
        show_parent = parent,
        allow_flash = false,
        callback = function() controller:toggleSearch() end,
    })
    local input = InputText:new{
        text = controller.query or "",
        hint = _("Title, author, or series"),
        face = Font:getFace("cfont", 16),
        width = math.max(1, width - search_width - close_width),
        height = math.min(Screen:scaleBySize(23), height),
        padding = 0,
        margin = 0,
        bordersize = 0,
        scroll = true,
        focused = false,
        parent = parent,
        enter_callback = function()
            if row and not row.disposed then Search.hideKeyboard(row) end
        end,
    }
    local field = HorizontalGroup:new{
        align = "center",
        CenterContainer:new{
            dimen = Geom:new{w = search_width, h = height},
            IconWidget:new{icon = "lucide-fine/search", width = icon_size, height = icon_size},
        },
        input,
        close,
    }
    row = CenterContainer:new{
        overlap_align = "center",
        dimen = Geom:new{w = width, h = height},
        input = input,
        field,
    }

    row.apply_query = function()
        if not row.disposed then controller:setQuery(input:getText()) end
    end
    input.edit_callback = function(edited)
        if not edited then return end
        UIManager:unschedule(row.apply_query)
        UIManager:scheduleIn(0.12, row.apply_query)
    end

    -- The native keyboard is a modal window. Let uncovered Home touch targets
    -- receive gestures it did not handle, without changing other dialogs.
    local keyboard = input.keyboard
    if keyboard then
        keyboard.active_widgets = keyboard.active_widgets or {}
        table.insert(keyboard.active_widgets, {
            handleEvent = function(_, event)
                if event.handler ~= "onGesture" or row.disposed then return end
                local gesture = event.args[1]
                if gesture and gesture.pos and gesture.pos.y < Screen:getHeight() - keyboardHeight(row)
                        and UIManager:isWidgetShown(parent) then
                    return parent:handleEvent(event)
                end
            end,
        })
    end
    return row
end

return Search
