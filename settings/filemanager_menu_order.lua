-- Keep the remaining stock entries in order on every menu rebuild.
local stock = require("ui/elements/filemanager_menu_order")
local function promote(original, first, omitted)
    local ordered, moved = {}, {}
    if omitted then moved[omitted] = true end
    for _, id in ipairs(first) do
        ordered[#ordered + 1] = id
        moved[id] = true
    end
    for _, id in ipairs(original) do
        if not moved[id] then ordered[#ordered + 1] = id end
    end
    if ordered[#ordered] == "----------------------------" then table.remove(ordered) end
    return ordered
end

return {
    filemanager_settings = promote(stock.filemanager_settings, { "library_grid_layout", "library_home_background",
        "library_show_shelves", "library_shelf_style", "library_reading_progress" }),
    tools = promote(stock.tools, { "ssh", "audiobook_bluetooth", "audiobook", "storyteller_sync" }),
    main = promote(stock.main, { "exit", "exit_menu" }),
    exit_menu = stock.exit_menu and promote(stock.exit_menu, {}, "exit"),
}
