-- Stock's buttons, icon buttons, rows, checkboxes and keys draw no brief mark
-- on a tap or a hold: each mark cost the screen one refresh on touch and
-- another on release. Stock has a way without the mark for all of them, behind
-- two settings. Values saved for them stay in the file, unread.
local MenuSorter = require("ui/menusorter")
local UIManager = require("ui/uimanager")
local userpatch = require("userpatch")
local _ = require("gettext")

local unread = { flash_ui = true, flash_keyboard = true }
local settings = G_reader_settings
local isFalse, nilOrTrue = settings.isFalse, settings.nilOrTrue
function settings:isFalse(key) return unread[key] or isFalse(self, key) end
function settings:nilOrTrue(key) return not unread[key] and nilOrTrue(self, key) end

-- Their two switches in E-ink settings have nothing left to switch.
local gone = { [_("Flash buttons and menu items")] = true, [_("Flash keyboard")] = true }
local mergeAndSort = MenuSorter.mergeAndSort
function MenuSorter:mergeAndSort(prefix, items, order)
    local rows = items.screen_eink_opt and items.screen_eink_opt.sub_item_table
    for i = rows and #rows or 0, 1, -1 do
        if gone[rows[i].text] then table.remove(rows, i) end
    end
    return mergeAndSort(self, prefix, items, order)
end

-- With its mark, stock also repaints as soon as the action returns. A message
-- shown just before slow work that waits for the next tick ("Fetching
-- bookmarks…") is drawn by that repaint only, so it stays. It shows what the
-- action changed and nothing else.
local function repaintAfter(class, method, unmarked)
    local run = class and class[method]
    if type(run) ~= "function" then return end
    class[method] = function(self, ...)
        local skip = unmarked and unmarked(self)
        local result = run(self, ...)
        if not skip then UIManager:forceRePaint() end
        return result
    end
end

-- A class stock keeps inside its file, through the function that makes its
-- widgets. Another patch may have wrapped that function.
local function classIn(fn, name, depth)
    if type(fn) ~= "function" then return end
    local class = userpatch.getUpValue(fn, name)
    if class or depth == 0 then return class end
    for i = 1, math.huge do
        local key, value = debug.getupvalue(fn, i)
        if not key then return end
        class = classIn(value, name, depth - 1)
        if class then return class end
    end
end

repaintAfter(require("ui/widget/button"), "onTapSelectButton")
repaintAfter(require("ui/widget/checkbutton"), "onTapCheckButton")
-- Fern's own icon buttons never had stock's mark, nor this repaint.
repaintAfter(require("ui/widget/iconbutton"), "onTapIconButton", function(button) return not button.allow_flash end)
for _i, made in ipairs({
    { "ui/widget/menu", "updateItems", "MenuItem", "onTapSelect", "onHoldSelect" },
    { "ui/widget/keyvaluepage", "_populateItems", "KeyValueItem", "onTap" },
    { "ui/widget/touchmenu", "updateItems", "TouchMenuItem", "onTapSelect", "onHoldSelect" },
    { "ui/widget/virtualkeyboard", "addKeys", "VirtualKey", "onTapSelect", "onHoldSelect", "onSwipeKey" },
}) do
    local class = classIn(require(made[1])[made[2]], made[3], 2)
    for i = 4, #made do repaintAfter(class, made[i]) end
end
