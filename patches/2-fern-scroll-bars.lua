--[[
Fern scroll bars (R84): loads patches/FernScrollBar.lua at start-up, which
paints every vertical scroll bar in the theme's colors (accent thumb on a
tint track, grays without color and at night). The Fern popups and sheets
also put their bar on the frame's side edge through the same module.
Delete this file and FernScrollBar.lua for stock's black bars.
]]
local logger = require("logger")
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local ok, bars = pcall(dofile, directory .. "FernScrollBar.lua")
if not ok or type(bars) ~= "table" then
    logger.warn("Fern scroll bars: FernScrollBar.lua did not load:", bars)
    return
end
if bars.stock_windows then return bars end
bars.stock_windows = true

local function after(name, method, adjust)
    local found, class = pcall(require, "ui/widget/" .. name)
    if not found or type(class) ~= "table" or type(class[method]) ~= "function" then return end
    local stock = class[method]
    class[method] = function(self, ...)
        local result = stock(self, ...)
        local done, err = pcall(adjust, self)
        if not done then logger.warn("Fern scroll bars:", name, err) end
        return result
    end
end

-- These stock lists already fill the frame or screen horizontally.
local function listEdge(window)
    local box = window.cropping_widget
    if box and type(box.initState) == "function" then bars.edge(box) end
end
after("keyboardlayoutdialog", "init", listEdge)
after("fontchooser", "init", listEdge)
after("bookmapwidget", "init", listEdge)

-- Full entry and Wikipedia reuse the definition frame, but switching
-- between text and HTML replaces its child. Transfer the same padding
-- into each new row, keeping the text and the frame at their old widths.
local function definitionEdge(window)
    local frame = window.definition_widget
    if not frame or frame[1] ~= window.text_widget then return end
    local room = frame._fern_room or frame.padding_right
    if bars.push(frame[1], room) then
        frame._fern_room, frame.padding_right = room, 0
    end
end
after("dictquicklookup", "init", definitionEdge)
after("dictquicklookup", "update", definitionEdge)
return bars
