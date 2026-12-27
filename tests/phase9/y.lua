-- run-host:
-- covers: patches/KoboTheme.lua patches/kobo-theme-menu.lua patches/2-kobo-theme.lua
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader()
local Theme = T.patch("KoboTheme")
local store, screen, eq, check = k.settings, k.screen, T.eq, T.check
for _, key in ipairs{ "bars", "shelves", "highlight" } do
    eq(Theme.get(key), true, "fresh " .. key)
    eq(store["kobo_theme_" .. key], nil, "no write on read")
    store["kobo_theme_" .. key] = false
    eq(Theme.get(key), false, "saved Off " .. key)
end
do
    store.highlight_color = "blue"
    store.kobo_theme_highlight = nil
    eq(Theme.get("highlight"), false, "respect a saved default before the first switch choice")
    eq(Theme.highlightDefault(nil, "blue"), "blue", "new book without a local highlight color")
    eq(Theme.highlightDefault("blue", "blue"), "blue", "global highlight color wins over an unset switch")
    Theme.set("highlight", true)
    eq(store.kobo_theme_highlight, true, "explicit On overrides the saved color")
    eq(Theme.highlightDefault(nil, "blue"), "fern-sage", "explicit On for a new book")
    eq(Theme.highlightDefault("blue", "blue"), "fern-sage", "explicit On follows the palette")
    local on = Theme.snapshot()
    Theme.reset()
    check(Theme.isDefault() and not Theme.get("highlight"), "Restore respects the global highlight color")
    Theme.restore(on)
    eq(Theme.get("highlight"), true, "Undo restores explicit On")
    Theme.set("highlight", false)
    Theme.set("bars", false)
    local off = Theme.snapshot()
    Theme.reset()
    Theme.restore(off)
    store.highlight_color = nil
    eq(Theme.get("highlight"), false, "explicit Off survives Undo and clearing the global default")
    store.kobo_theme_bars, store.kobo_theme_shelves = false, false
end
local saved = Theme.snapshot()
check(Theme.reset(), "reset explicit opt-outs")
check(Theme.resolved().bar and Theme.get("shelves"), "reset colors bars and shelves")
eq(Theme.highlightDefault("yellow", "yellow"), "fern-sage", "new highlight follows Sage")
eq(Theme.highlightDefault("blue", "yellow"), "blue", "book pick wins")
eq(Theme.highlightDefault("yellow", "yellow", true), "yellow", "explicit stock pick wins")
Theme.restore(saved)
for _, key in ipairs{ "bars", "shelves", "highlight" } do
    eq(store["kobo_theme_" .. key], false, "Undo restores Off " .. key)
end
Theme.reset()
eq(table.concat(Theme.grid(), " "), "sage pistachio lavender rose ochre sky berry teal walnut pumpkin indigo oak",
    "one grid in the chosen order")
store.kobo_theme_palette, store.kobo_theme_night_color = "mint", "cherry"
Theme.invalidate()
check(Theme.separate(), "existing Night palette is separate")
eq(#Theme.grid(), 14, "both older choices still available")
screen.night_mode = true
eq(Theme.activePalette(), "cherry", "saved Night choice")
check(Theme.resolved().wood, "wood stays wood")
Theme.choose("rose")
Theme.set("night_intensity", "vivid")
eq(Theme.resolved().level, "vivid", "Night intensity")
Theme.setSeparate(false)
eq(Theme.activePalette(), "mint", "shared again")
eq(Theme.resolved().level, "strong", "shared strength")
Theme.setSeparate(true)
eq(Theme.activePalette(), "rose", "separate again")
eq(Theme.resolved().level, "vivid", "Night strength retained")
screen.night_mode = false
Theme.choose("teal")
eq(#Theme.grid(), 14, "keep previous non-grid choices")
eq(Theme.activePalette(), "teal", "Light independent")
Theme.reset()
-- Utf8Proc is a native library. The fixture only needs ASCII case folding here.
require("util").stringLower = string.lower
check(not Theme.saveColor(nil, "#114477", "  "), "empty name")
check(not Theme.saveColor(nil, "#114477", "sAgE"), "standard name")
check(not Theme.saveColor(nil, "#114477", string.rep("A", 25)), "overlong name")
check(not Theme.saveColor(nil, "wrong", "Ocean"), "invalid color")
Theme.choose("teal")
check(Theme.saveColor(nil, "#114477", "Ocean"), "new color")
eq(Theme.activePalette(), "#114477", "select after Save")
check(not Theme.saveColor(nil, "#445577", "ocean"), "duplicate name")
check(not Theme.saveColor(nil, "#114477", "Sea"), "duplicate RGB")
local pastel = Theme.highlightHex("#114477")
Theme.setSeparate(true)
local night = Theme.batterySoft
local _, soft = night()
check(Theme.luma(soft) < 130, "custom Soft fill at night")
check(Theme.saveColor("#114477", "#556633", "Fern green"), "edit")
eq(Theme.activePalette(true), "#556633", "edit updates Night")
eq(store.kobo_theme_pastels["#114477"], pastel, "saved highlights retain exact pastel")
local restore = Theme.deleteColor("#556633")
eq(Theme.activePalette(), "teal", "delete goes back to previous choice")
check(restore(), "undo")
eq(Theme.activePalette(), "#556633", "undo restores day")
eq(Theme.activePalette(true), "#556633", "undo restores night")
check(not restore(), "no late repeat")
Theme.reset()
eq(Theme.palettes["#556633"].name, "Fern green", "reset keeps custom colors")
for i = 2, 12 do
    check(Theme.saveColor(nil, string.format("#%06x", i), "Own " .. i), "custom color " .. i)
end
check(not Theme.saveColor(nil, "#456789", "One too many"), "limit")
local undo = Theme.deleteColor("#00000c")
Theme.choose("rose")
check(not undo(), "late undo cannot overwrite another change")
Theme.reset()

local Base = {}
function Base:extend(o) self.__index = self; return setmetatable(o or {}, self) end
Base.new = Base.extend
T.module("ui/widget/container/inputcontainer", Base:extend{})
T.module("ui/widget/textboxwidget", Base:extend{})
local function unit(n) return n end
local kit = { u = unit, ut = unit, rowGestures = function(block) block.dimen = { x = 0, y = 0 } end }
local menu = T.patch("kobo-theme-menu")({ kit = kit, Row = Base:extend{} })
local row = menu.row()
local function find(list, label)
    for _, item in ipairs(list) do if item.text == label then return item end end
end
local main = row.sub_item_table_func()
local where = find(main, "Where colors apply")
local scope = where.sub_item_table_func()
local panel = { item_table = scope, item_table_stack = { main } }
eq(where.mandatory_func(), "8 on", "combined summary")
eq(#scope, 10, "all scopes on one page")
check(not find(scope, "Press highlight") and not find(main, "More color"), "retired rows")
store.kobo_theme_press = "everywhere"
for _, item in ipairs(scope) do
    local before = tonumber(where.mandatory_func():match("%d+"))
    local delta = item.checked_func() and -1 or 1
    item.callback(panel)
    eq(where.mandatory_func(), tostring(before + delta) .. " on", "live count " .. item.text)
    item.callback(panel)
end
eq(where.mandatory_func(), "8 on", "legacy press setting ignored")
Theme.batterySet("style", "icon")
main.kobo_refill()
check(not find(main, "Number contrast"), "Icon only hides Number contrast")
Theme.batterySet("style", "inside")
main.kobo_refill()
check(find(main, "Number contrast"), "Percentage inside shows Number contrast")
local separate = find(main, "Set Light and Night separately")
separate.callback(panel)
check(separate.checked_func(), "select separate")
check(find(main, "Intensity for Light only"), "Light scope in the row")
screen.night_mode = true
Theme.choose("indigo")
main.kobo_refill()
check(find(main, "Intensity for Night only"), "Night scope in the row")
eq(row.mandatory_func(), "Indigo", "Night name")
separate.callback(panel)
eq(row.mandatory_func(), "Sage", "shared again")
-- A grid tap commits only on a painted live row. A hold, gutter or
-- second tap on the retired widget does nothing.
local strip = main[2].kobo_widget(panel, 460)
strip.zones = { { id = "rose", x = 0, y = 0, w = 115, h = 88 } }
strip.dimen = { x = 70, y = 90 }
local tap = { pos = { x = 100, y = 150 } }
strip:onTapSelect(nil, tap)
eq(Theme.activePalette(), "sage", "no pre-paint tap")
strip._painted = true
strip:onHoldSelect(nil, tap)
strip:onTapSelect(nil, { pos = { x = 69, y = 150 } })
eq(Theme.activePalette(), "sage", "no hold or gutter action")
panel.host, panel.ui = "reader", { view = { footer_visible = false } }
local function repaintCount(action)
    local n = #k.ui.refreshes
    action()
    local count = 0
    for i = n + 1, #k.ui.refreshes do if k.ui.refreshes[i].widget == "all" then count = count + 1 end end
    return count
end
eq(repaintCount(function() strip:onTapSelect(nil, tap) end), 0, "a book without its reading footer stays put")
eq(Theme.activePalette(), "rose", "tap anywhere in cell")
local function toggle(label) return repaintCount(function() find(scope, label).callback(panel) end) end
eq(toggle("Shelves follow the palette"), 0, "shelves never repaint the book")
eq(toggle("Color the top and bottom bars"), 0, "hidden reading footer")
panel.ui.view.footer_visible = true
eq(toggle("Color the top and bottom bars"), 1, "visible reading footer")
panel.host = "home"
eq(toggle("Shelves follow the palette"), 1, "Home still repaints the ledges")
Theme.choose("teal")
strip:onTapSelect(nil, tap)
eq(Theme.activePalette(), "teal", "stale tap ignored")
screen.night_mode = false

-- The window contract closes first, and only then invokes the selected
-- action. Exercise the editor's draft without loading the ARM widgets.
local editor = T.upvalue(T.upvalue(main[1].kobo_widget, "Header").init, "editColor")
local active
T.module("ui/widget/verticalgroup", Base:extend{})
T.module("fern_number", { row = unit })
T.module("fern_window", {
    metrics = function() return { width = 400, inset = 12, edge = 2 } end,
    primary = function(label, run) return { label = label, run = run } end,
    frame = function(spec) spec.refresh = function() end; return spec end,
})
local manager = require("ui/uimanager")
manager.show = function(_, window) active = window end
local function save()
    active.onClose("primary")
    active.actions[#active.actions].run()
end
editor(panel)
local original = Theme.activePalette()
active.body[2].set(100)
eq(Theme.activePalette(), original, "Hue changes draft only")
active.onClose("cancel")
active.actions[#active.actions].run()
eq(Theme.activePalette(), original, "Cancel and late Save")
editor(panel)
panel.closed = true
save()
eq(Theme.activePalette(), original, "dismissed panel rejects Save")
panel.closed = false
panel.item_table, panel.item_table_stack = main, {}
local target
function panel:updateItems(_, id) target = id end
editor(panel)
active.body[2].set(70)
save()
check(Theme.palettes[Theme.activePalette()].custom, "Save selects draft")
eq(#Theme.customColors(), 12, "exactly one new color")
local persisted = Theme.activePalette()
check(target and target == main[7].menu_item_id, "save opens the page containing the last custom square")
package.loaded.kobo_theme = nil
local reopened = T.patch("KoboTheme")
eq(reopened.activePalette(), persisted, "reopened palette")
eq(reopened.palettes[persisted].name, Theme.palettes[persisted].name, "reopened name")
store.kobo_theme_palette, store.kobo_theme_night_color = "#111122", "#223344"
package.loaded.kobo_theme = nil
reopened = T.patch("KoboTheme")
eq(reopened.palettes["#111122"].name, "Custom 1", "unnamed Light color")
eq(reopened.palettes["#223344"].name, "Custom 2", "distinct unnamed Night color")
-- Night colors. Compare the buffer after inversion with the drawing's
-- lightness flip, independently of the production rotation function.
local function start(profile)
    for key in pairs(store) do store[key] = nil end
    for key, value in pairs(profile) do store["kobo_theme_" .. key] = value end
    screen.night_mode = true
    package.loaded.kobo_theme = nil
    return T.patch("KoboTheme")
end
local function restart()
    package.loaded.kobo_theme = nil
    return T.patch("KoboTheme")
end
local function pixel(c) return ("%02x%02x%02x"):format(c[1], c[2], c[3]) end
for _, id in ipairs{ "sage", "indigo", "oak" } do
    local theme = start({ palette = id })
    local t = theme.resolved()
    check(t.night and t.hues and not theme.separate(), id .. " shared Night")
    for _, key in ipairs{ "accent", "tint", "bar", "icon", "check", "label", "rail", "card" } do
        local c = t[key]
        local delta = 255 - math.max(unpack(c)) - math.min(unpack(c))
        local shown = theme.display(c)
        for channel = 1, 3 do
            eq(255 - shown[channel], c[channel] + delta, id .. " one Night conversion " .. key)
        end
    end
    check(not theme.set("night_hues", false) and theme.defaults.night_hues == nil, "no inversion option")
    eq(store.kobo_theme_night_color, nil, "no default migration")
    screen.night_mode = false
    eq(pixel(theme.display(t.accent)), pixel(t.accent), "Light unchanged")
end
local kept = start({ palette = "walnut", night_palette = "sky", night_hues = true })
eq(kept.activePalette(), "sky", "kept Sky")
eq(#kept.customColors(), 0, "no duplicate for retained hue")
check(kept.separate(), "legacy separate palette stays separate")
eq(store.kobo_theme_night_hues, true, "older version can still read its choice")
for _, level in ipairs{ "medium", "strong", "vivid" } do
    local theme = start({ palette = "walnut", night_palette = "sky", intensity = level })
    local id = theme.activePalette()
    local old = theme.tokens("sky", level).accent
    local p = theme.palettes[id]
    eq(p.name, "Sky at night", level .. " former inverted Sky becomes a named color")
    check(p.custom and theme.separate(), "separate custom Night")
    eq(pixel(theme.display(p.square or p.accent)), pixel(old), "same pixels after display inversion")
    eq(theme.activePalette(false), "walnut", "Light unchanged")
    eq(theme.activeLevel(), level, "existing strength")
    eq(store.kobo_theme_night_palette, "sky", "old Night value kept for rollback")
    theme = restart()
    eq(#theme.customColors(), 1, "one migration")
    theme.choose("indigo")
    eq(restart().activePalette(), "indigo", "later choice retained")
    theme.setSeparate(false)
    eq(restart().activePalette(), "walnut", "sharing survives a restart")
    theme.reset()
    eq(restart().activePalette(), "sage", "reset cannot revive the old Night palette")
    eq(store.kobo_theme_night_palette, "sky", "reset leaves rollback value")
end
local wood = start({ night_palette = "oak" })
check(wood.resolved().wood and restart().resolved().wood, "converted wood remains wood")
wood = restart()
local oakId = wood.activePalette()
local originalName = wood.palettes[oakId].name
local oakMenu = T.patch("kobo-theme-menu")({ kit = kit, Row = Base:extend{} })
local oakMain = oakMenu.row().sub_item_table_func()
local editOak = T.upvalue(T.upvalue(oakMain[1].kobo_widget, "Header").init, "editColor")
panel.item_table = oakMain
editOak(panel, oakId)
local hue = active.body[2].get()
active.body[2].set(hue + 5)
active.body[2].set(hue)
save()
eq(wood.activePalette(), oakId, "back to the original Hue retains exact RGB")
check(wood.resolved().wood, "round trip retains wood")
local function inGrid(theme, id)
    for _, key in ipairs(theme.grid()) do if key == id then return true end end
    return false
end
local keptBoth = start({ palette = "mint", night_palette = "cherry", night_hues = true })
keptBoth.setSeparate(false)
keptBoth.reset()
keptBoth = restart()
check(inGrid(keptBoth, "mint") and inGrid(keptBoth, "cherry"), "sharing then reset retains both earlier colors")
local inactive = start({})
inactive.setSeparate(true)
inactive.setSeparate(false)
check(inactive.isDefault(), "inactive memory alone does not offer Restore")
local full = {}
for i = 1, 12 do full[i] = { id = string.format("#%06x", i), name = "Custom " .. i } end
local limit = start({ colors = full, palette = "#334455", night_palette = "oak" })
eq(#limit.customColors(), 12, "no thirteenth color")
check(not inGrid(limit, oakId) and limit.activePalette() == oakId, "overflow stays selected outside grid")
check(limit.palettes["#334455"].name ~= "Custom 1", "loose color avoids occupied names")
limit = restart()
eq(limit.palettes[limit.activePalette()].name, originalName, "overflow name survives restart")
check(limit.resolved().wood, "overflow wood survives restart")
for i = 1, 12 do eq(limit.customColors()[i].id, full[i].id, "kept existing slot " .. i) end
check(not limit.saveColor(full[1].id, full[1].id, originalName), "overflow name remains reserved")
check(limit.deleteColor(full[1].id), "free one square")
check(limit.saveColor(oakId, "#234567", originalName), "promote the edited color")
eq(store.kobo_theme_night_extra, nil, "drop the converted entry when promoted")
limit = restart()
check(limit.saveColor("#234567", "#324567", originalName), "edit the same name again after restart")
check(limit.saveColor("#324567", "#324567", "Oak renamed"), "rename after promotion")
eq(#limit.customColors(), 12, "promotion fills only the freed square")
local extra = start({ colors = full, night_palette = "oak" })
check(extra.saveColor(oakId, oakId, "Oak renamed"), "rename while all slots are occupied")
extra = restart()
check(extra.resolved().wood and extra.palettes[oakId].name == "Oak renamed", "overflow rename preserves wood")
check(extra.saveColor(oakId, "#234567", "Oak renamed"), "edit while all slots are occupied")
extra = restart()
eq(extra.activePalette(), "#234567", "edited overflow survives restart")
check(#extra.customColors() == 12 and not inGrid(extra, "#234567"), "edit adds no thirteenth square")
local oldExtra = start({ colors = { {id = "#234567", name = originalName} }, night_color = "#234567",
    night_extra = { id = oakId, name = originalName, wood = true } })
check(oldExtra.saveColor("#234567", "#324567", originalName), "stale saved overflow cannot reserve the promoted name")
local upper = start({ colors = { { id = oakId:upper(), name = "Already mine" } }, night_palette = "oak" })
check(upper.resolved().wood and #upper.customColors() == 1, "same RGB in uppercase reuses the slot")
local long = start({ colors = { { id = "#224455", name = "Deep autumn maple leaves" } }, night_palette = "#224455" })
eq(long.palettes[long.activePalette()].name, "Deep autumn map at night", "converted name fits the editor")
local collision = start({ colors = { { id = oakId, name = "Already mine" } }, night_palette = "oak", palette = oakId })
check(collision.resolved().wood and restart().resolved().wood, "same RGB keeps Oak wood in Night mode")
screen.night_mode = false
check(not collision.resolved().wood, "matching Light color stays unchanged")
local named = start({ colors = { { id = "#123456", name = "oak AT NIGHT" } }, night_palette = "oak" })
check(named.palettes[oakId].name:lower() ~= "oak at night", "migrated name is unique")
eq(#named.customColors(), 2, "use an empty slot")
for _, id in ipairs{ "#ffffff", "#00ff00", "#0000ff", "#ffff00", "#01fe02", "#eeeeee", "#ff00ff" } do
    for _, level in ipairs{ "medium", "strong", "vivid" } do
        local t = start({ palette = id, intensity = level, background = true })
        local r = t.resolved()
        local function visible(c)
            local x = t.display(c)
            return { 255-x[1], 255-x[2], 255-x[3] }
        end
        for _, base in ipairs{ r.paper, r.card } do
            check(t.contrast(visible(r.rail_active), visible(base)) >= 1.2, "selected fill " .. id .. level)
        end
        for _, key in ipairs{ "accent", "icon", "check", "rail_mark", "rail_icon", "rail_glyph" } do
            for _, base in ipairs{ r.paper, r.card, r.rail, r.rail_active } do
                check(t.contrast(visible(r[key]), visible(base)) >= 3, "Night mark " .. key .. id .. level)
            end
        end
    end
end
do
    local built = start({})
    for _, id in ipairs(built.order) do
        built.set("palette", id)
        for _, level in ipairs(built.levels) do
            built.set("intensity", level.id)
            for _, night in ipairs{ false, true } do
                screen.night_mode = night
                local r = built.resolved()
                local function shown(c)
                    if not night then return c end
                    local x = built.display(c)
                    return { 255-x[1], 255-x[2], 255-x[3] }
                end
                local function ratio(c)
                    return math.min(built.contrast(shown(c), shown(r.paper)), built.contrast(shown(c), shown(r.card)))
                end
                local raw = built.tokens(id, level.id).tint
                local where = id .. " " .. level.id .. (night and " Night" or " Light")
                if night then check(ratio(r.rail_active) >= 1.2, where .. " selected fill " .. ratio(r.rail_active)) end
                if not night or ratio(raw) >= 1.2 then eq(pixel(r.rail_active), pixel(raw), where .. " unchanged fill") end
            end
        end
    end
end
local plain = start({ palette = "#0000ff" })
plain.setAccent("icons", false)
local glyph, tint = plain.iconTone("green")
check(glyph == "ink" and tint == nil, "contrast keeps the ink glyph when icons are off")
local earlier = start({ night_palette = "sky", night_hues = false, colors = {
    { id = "#223344", name = "Ocean" },
} })
eq(earlier.customColors()[1].name, "Ocean", "migration leaves saved colors intact")
eq(earlier.palettes[earlier.activePalette()].name, "Sky at night", "explicit former inversion")
-- Native mode changes reapply the selection color even outside the grid.
local live = start({ palette = "sage", night_palette = "indigo", night_hues = true })
screen.night_mode = false
T.module("apps/reader/modules/readerfooter", {})
local highlighter = T.module("apps/reader/modules/readerhighlight", {
    highlight_colors = {}, view = { highlight = { saved_color = "yellow" } },
    ui = {}, document = {}, _fallback_color = "yellow",
    onReadSettings = function() end,
    setSelectionColor = function(self) self.actual = self.view.highlight.saved_color end,
})
local toggles = 0
manager.ToggleNightMode = function() toggles = toggles + 1 end
T.module("apps/reader/readerui", { instance = { highlight = highlighter } })
store.highlight_color = "blue"
highlighter.view.highlight.saved_color = "blue"
T.patch("2-kobo-theme")
highlighter:onReadSettings()
eq(highlighter.view.highlight.saved_color, "blue", "saved default in a new book")
eq(#highlighter.highlight_colors, 0, "picker has no automatic palette entry with a saved default")
live.set("highlight", true)
eq(highlighter.view.highlight.saved_color, "fern-sage", "explicit switch overrides blue in the book")
check(live.saveColor(nil, "#114477", "Ocean"), "make a custom highlight")
local oldMark = live.highlightName()
eq(highlighter:getHighlightColorString(oldMark), "Theme: Ocean", "active custom highlight")
live.saveColor("#114477", "#224466", "Sea")
eq(highlighter:getHighlightColorString(oldMark), "Own color", "bookmark after a color edit")
local mark = live.highlightName()
live.deleteColor("#224466")
eq(highlighter:getHighlightColorString(mark), "Own color", "filter after a color deletion")
store.highlight_color = nil
highlighter.view.highlight.saved_color = "yellow"
highlighter:onReadSettings()
eq(highlighter.actual, "fern-sage", "day selection")
local bb = require("ffi/blitbuffer")
local old = bb.HIGHLIGHT_COLORS["fern-sage"]
screen.night_mode = true
highlighter:setSelectionColor()
eq(highlighter.actual, "fern-indigo", "follow the separate Night color on a native toggle")
eq(highlighter.highlight_colors[1][2], "fern-indigo", "picker follows Night")
eq(bb.HIGHLIGHT_COLORS["fern-sage"], old, "earlier marks keep their RGB")
eq(bb.HIGHLIGHT_COLORS["fern-indigo"], live.highlightHex("indigo"), "stock receives the unrotated pastel")
highlighter.view.highlight.saved_color = "blue"
highlighter:setSelectionColor()
screen.night_mode = false
highlighter:setSelectionColor()
eq(highlighter.actual, "blue", "explicit book color survives another toggle")
eq(highlighter.highlight_colors[1][2], "fern-sage", "picker follows Light")
-- PDF skips setSelectionColor in the native mode listener.
highlighter.view.highlight.saved_color = "fern-sage"
highlighter:setSelectionColor()
highlighter.ui.paging = true
screen.night_mode = true
manager:ToggleNightMode(true)
eq(highlighter.view.highlight.saved_color, "fern-indigo", "PDF follows the mode event")
eq(highlighter.highlight_colors[1][2], "fern-indigo", "PDF picker follows the mode event")
highlighter.view.highlight.saved_color = "blue"
highlighter:setSelectionColor()
screen.night_mode = false
manager:ToggleNightMode(false)
eq(highlighter.view.highlight.saved_color, "blue", "PDF explicit choice unchanged")
eq(toggles, 2, "native mode action ran once per toggle")
T.finish()
