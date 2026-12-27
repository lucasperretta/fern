-- Insert before the final look() in scene-theme.lua with KOBO_THEME_PARTS = {}.
-- Draw all pages, including spillover from long custom names, on the live panel.
assert(Shelves, "Home shelf painter missing")
local ReaderView = require("apps/reader/modules/readerview")
local bind = dofile("/patches/FernHardcoverCover.lua")
local function marksScene(name, dark)
    mode{ night = dark }
    look{ palette = "teal" }
    local original = lines[1]
    if W < H then lines[1] = "The shore was closer than it had seemed." end
    readerUnderlay()
    lines[1] = original
    local view = setmetatable({ highlight = { lighten_factor = 0.2 }, ui = {} }, { __index = ReaderView })
    for i, key in ipairs{ "yellow", "blue", Theme.highlightName("sky"), Theme.highlightDefault("yellow", "yellow") } do
        local row = 1 + (i - 1) * 4
        local box = boxFor(row)
        local text = TextWidget:new{ text = lines[row % #lines + 1], face = body_face }
        box.w = math.min(W - box.x, text:getSize().w)
        text:free()
        view:drawHighlightRect(screen.bb, 0, 0, box, "lighten", assert(BB.colorFromName(key)))
        local pixel = screen.bb:getPixel(box.x, box.y)
        assert(pixel.r ~= pixel.g or pixel.b ~= pixel.g, "missing color for " .. key)
    end
    screen.bb:setInverse(0)
    emit(name)
end

local samples = {}
local function coversScene(name, dark, wide, palette)
    mode{ night = dark }
    look{ palette = palette }
    screen.bb:fill(BB.COLOR_WHITE)
    local rows, cols = wide and 2 or 3, wide and 5 or 4
    local ledge, top, left = screen:scaleBySize(12), screen:scaleBySize(14), screen:scaleBySize(30)
    local height, gap = H - BAR_H, 2 * ledge
    local item_h = math.floor((height - top - (rows - 1) * gap - ledge - screen:scaleBySize(10)) / rows)
    G_reader_settings:saveSetting("library_home_background", "shelf-wood-grain")
    G_reader_settings:saveSetting("library_show_shelves", true)
    local chooser = { name = "filemanager", display_mode_type = "mosaic", _do_cover_images = true, path = "/home",
        inner_dimen = Geom:new{ w = W, h = height }, others_height = 0, nb_rows = rows,
        _library_shelf_ledge_height = ledge, _library_grid_left = left, _library_grid_top = top,
        item_height = item_h, _library_row_gap = gap }
    Shelves.paint(chooser, screen.bb, 0, BAR_H)
    local layer = assert(chooser._library_background)
    if layer.image then layer.image:free() end
    if layer.ledge then layer.ledge:free() end
    local cw, ch = cover_bb:getWidth(), cover_bb:getHeight()
    local span = math.floor((W - 2 * left - cols * cw) / (cols - 1))
    local book = assert(bind(cover_bb, cw, ch))
    assert(book[1].original_in_nightmode)
    for row = 0, rows - 1 do
        for col = 0, cols - 1 do
            book:paintTo(screen.bb, left + col * (cw + span), BAR_H + top + row * (item_h + gap) + item_h - ch)
        end
    end
    book:free()
    statusBar(false)
    screen.bb:setInverse(0)
    -- Sample the art away from the binding and its shadow.
    for i = 1, 7 do
        local px = screen.bb:getPixel(left + i * 30, BAR_H + top + item_h - i * 45)
        local rgb = px.r * 65536 + px.g * 256 + px.b
        if dark then assert(samples[i] == rgb, "cover changed in Night mode") else samples[i] = rgb end
    end
    emit(name)
end

for _, wide in ipairs{ false, true } do
    if wide then W, H, text_top, line_h = 1680, 1264, 145, 64 end
    for _, dark in ipairs{ false, true } do
        local prefix = (wide and "wide" or "portrait") .. (dark and "-night-" or "-light-")
        local function show(id, settings, page, gray, icon_only)
            mode{ night = dark, color = not gray }
            look(settings)
            if icon_only then Theme.batterySet("style", "icon") end
            local panel = openPanel("home", "settings", page and themePath(page) or THEME)
            for i = 1, panel.page_num do
                if i > 1 then panel:onNextPage() end
                screen.bb:fill(BB.COLOR_WHITE)
                statusBar(false)
                panel:paintTo(screen.bb, 0, 0)
                for _, part in ipairs(panel.parts.rows) do
                    local row = part.widget
                    if row.ids and wide then
                        for _, z in ipairs(row.zones) do assert(z.label.lines_per_page <= 2, "long grid name") end
                    elseif row.zones and not row.ids and Theme.separate() then
                        assert(row.zones[1].dot and row.zones[2].dot, "missing mode dots")
                    end
                end
                assert(panel.dimen.h + BAR_H <= H, "panel taller than the screen")
                screen.bb:setInverse(0)
                emit(prefix .. id .. (i == 1 and "" or "-" .. i))
                screen.bb:setInverse(dark and 1 or 0)
            end
            if id == "custom" then
                panel:updateItems(nil, "fern_theme_selected")
                local found = false
                for _, part in ipairs(panel.parts.rows) do
                    if part.widget.ids then
                        for _, z in ipairs(part.widget.zones) do
                            if z.selected and z.id == Theme.activePalette() then found = true end
                        end
                    end
                end
                assert(found, "Save did not return to the page with the chosen color")
            end
            panel:freeWidgets()
        end
        show("fresh")
        show("separate", { palette = "oak", night_palette = "indigo", night_intensity = "vivid" })
        show("shared", { palette = "oak", night_kept = "indigo", night_intensity = "vivid" })
        show("gray", { palette = "rose", bars = false, shelves = false, highlight = false }, nil, true)
        show("apply", {}, "Where colors apply")
        show("intensity", {}, "Intensity")
        show("battery", {}, "Battery style")
        show("contrast", {}, "Number contrast")
        assert(Theme.saveColor(nil, "#7a4737", "Deep autumn maple leaves"))
        assert(Theme.saveColor(nil, "#0000ff", "Azul del cielo de otoño"))
        show("custom", { palette = "#7a4737", night_palette = "#0000ff" }, nil, false, true)
        assert(Theme.deleteColor("#0000ff"))
        assert(Theme.deleteColor("#7a4737"))
        scene(prefix .. "marks", marksScene, dark)
        scene(prefix .. "shelves", coversScene, dark, wide, "teal")
        scene(prefix .. "wood", coversScene, dark, wide, "oak")
    end
end
