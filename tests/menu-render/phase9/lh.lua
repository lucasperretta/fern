-- Run with p.lua, which supplies the panel, real status bar and framebuffer.
local Device = require("device")
local UI = require("ui/uimanager")
local Info = require("ui/widget/infomessage")
local Font = require("ui/font")
package.loaded.deinflector = { new = function() return { genMenuItems = function()
    return {
        { text = "Text conversions: 1 enabled", sub_item_table = {
            { text = "Halfwidth to fullwidth kana", checked = true },
            { text = "Hiragana to katakana", checked = false },
        } },
        { text = "Deinflector information", callback = function()
            UI:show(Info:new{ text = "Deinflector has 12 rules and 24 variants loaded." })
        end },
    }
end } end }
package.loaded.languagesupport = {}
package.loaded["apps/reader/modules/readerdictionary"] = {}
local Japanese = dofile("/patches/japanese.koplugin/main.lua")
local provider = setmetatable({ max_scan_length = 20, deinflector = package.loaded.deinflector:new() },
    { __index = Japanese })

return function(L, panel, draw, open, top)
    if not EXTRA_ONLY then
        G_reader_settings:saveSetting("language", "uk")
        local options = L.decorate("language", require("ui/language"):getLangMenuTable())
        open("Language", options.sub_item_table)
        assert(panel.page > 1)
        draw("language")
        G_reader_settings:delSetting("language")
        local providers = {}
        for i = 1, 21 do providers[i] = {
            text = "Diccionario de variantes regionales del español y del portugués " .. i,
            checked = i == 19, help_text = "Additional language information",
        } end
        providers[20] = provider:genMenuItem()
        local languages = L.decorate("language_support", { sub_item_table = providers }).sub_item_table
        open("Language support", languages)
        assert(panel.page > 1)
        draw("languages")
        local jp = languages[20].sub_item_table
        assert(jp[1].kobo_widget)
        open("Japanese", jp)
        draw("japanese")
        jp[3].callback(panel)
        draw("info")
        top():onBack()
        open("Text conversions", jp[2].sub_item_table)
        draw("conversions")
        local function limit()
            UI:show(Info:new{ text = require("ffi/util").template(
                "The number of allowed additional fallback fonts is limited to %1.\nUncheck some of them if you want to add this one.",
                Font.additional_fallback_max_nb) })
        end
        local fonts = L.decorate("font_ui_fallbacks", { sub_item_table = {
            { text = "Noto Sans Arabic UI", checked = true, enabled = false },
            { text = "Noto Sans Thai", checked = false, callback = limit },
        } }).sub_item_table
        open("Choose fallback fonts", fonts)
        fonts[2].callback(panel)
        draw("limit")
        top():onBack()
        Device.hasKeyboard = function() return false end
    end
    local keys = {}
    for i, key in ipairs{ "Shift + Up", "Shift + Down", "Shift + Left", "Shift + Right",
            "Ctrl + Up", "Ctrl + Down", "Ctrl + Left", "Ctrl + Right" } do
        local action = ({"Table of contents", "Book map", "Bookmarks", "Toggle bookmark"})[i] or "No action"
        keys[i] = { text_func = function() return key .. ": (" .. action .. ")" end,
            sub_item_table_func = function() return {
                { text = "Table of contents (default)", radio = true, checked = true },
                { text = "No action", radio = true, callback = function()
                    UI:show(require("ui/widget/confirmbox"):new{ text = "2 actions will be removed.", ok_callback = function() end })
                end },
                { text = "General" }, { text = "Reader" }, { text = "Arrange actions" },
            } end }
    end
    local root = { text = "Keyboard shortcuts", sub_item_table = { { text = "Cursor keys", sub_item_table = keys } } }
    for _, label in ipairs{ "Page-turn buttons", "Function keys", "Alphabet keys", "Alphabet keys (single key)" } do
        if panel.host == "reader" or label ~= "Alphabet keys (single key)" then
            local group = {}
            for i = 1, (label:find("Alphabet") and 26 or 8) do group[i] = {text=tostring(i)} end
            table.insert(root.sub_item_table, {text=label, sub_item_table=group})
        end
    end
    if not EXTRA_ONLY then
        assert(not L.decorate("hotkeys", root))
        assert(not L.decorate("language_support", nil))
        open("Keyboard & lists", { { text = "Keyboard layout" }, {text = "External keyboard"} })
        draw("absent")
    end
    Device.hasKeyboard = function() return true end
    local groups = L.decorate("hotkeys", root).sub_item_table
    open("Keyboard shortcuts", groups)
    draw("groups")
    if not EXTRA_ONLY then
        open("Cursor keys", groups[1].sub_item_table)
        draw("keys")
        open("Shift + Up", panel.item_table[1].sub_item_table_func())
        panel.item_table[2].callback(panel)
        draw("removal")
        top():onBack()
    end
    keys[2].text_func = function() return "Shift + Down: (Table of contents)" end
    groups = L.decorate("hotkeys", root).sub_item_table
    open("Cursor keys", groups[1].sub_item_table)
    draw("duplicate")
    Device.hasKeyboard = nil
end
