-- run-host:
-- covers: patches/*.lua settings/filemanager_menu_order.lua settings/reader_menu_order.lua
-- tier: everyday
-- Theme & colors in the real panel, on Home and in a book: Night mode's one place, its way in Menu search,
-- the two columns in landscape, and the color editor in the shared window with the shared number rows.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local env = T.use("panel")
local check, eq, UI = T.check, T.eq, env.UI
UI.handleInputEvent = function(self, event) return self:sendEvent(event) end -- KoboUndo.lua wraps it
local H = env.hosts()
local Kobo = T.patch("KoboMenuPanel")
Kobo.plan = T.patch("kobo-menu-plan")
local Screens = T.patch("kobo-menu-screens")(Kobo)
local Theme = package.loaded.kobo_theme
local SETTINGS = { home = 4, reader = 5 }

local function byText(list, text)
    for _, item in ipairs(list) do if env.text(item) == text then return item end end
end
local function turn(landscape)
    local w, h = landscape and 1680 or 1264, landscape and 1264 or 1680
    env.screen.getWidth, env.screen.getHeight = function() return w end, function() return h end
    env.screen.getSize = function() return env.Geom:new{ x = 0, y = 0, w = w, h = h } end
end
local function ids(tabs, id)
    local found = {}
    env.walk(tabs, function(entry)
        local item = entry.item or entry
        if item.id == id then found[#found + 1] = entry.path end
    end)
    return found
end
local function open(host, screens)
    local panel = env.showPanel(Kobo, screens or Screens, host, host == "home" and H.home_window() or H.reader("cre"), SETTINGS[host])
    eq(panel:pageTitle(), "Settings", host .. ": Settings")
    return panel
end
local function theme(panel)
    panel:onMenuSelect(byText(panel.item_table, "Theme & colors"))
    panel:paintTo(env.canvas, 0, 0)
    return panel
end
-- The rows of the page shown, without the pager.
local function placed(panel)
    local rows = {}
    for _, part in ipairs(panel.parts.rows) do
        if not part.plain and not part.widget.pager_label then rows[#rows + 1] = part end
    end
    return rows
end
local function apart(panel, where)
    local rows = placed(panel)
    for i, a in ipairs(rows) do
        check(a.x + a.widget.width <= panel.width and a.y + a.widget.height <= panel.dimen.h, where .. ": inside the panel")
        for j = i + 1, #rows do
            local b = rows[j]
            check(a.x + a.widget.width <= b.x or b.x + b.widget.width <= a.x or a.y + a.widget.height <= b.y
                or b.y + b.widget.height <= a.y, where .. ": rows " .. i .. " and " .. j .. " stand apart")
        end
    end
    local exit = panel.parts.rail[#panel.parts.rail]
    check(exit.widget.caption_text == "Exit" and exit.y + exit.widget.height <= panel.dimen.h, where .. ": Exit in reach")
    return rows
end
local function columns(rows)
    local seen, count = {}, 0
    for _, part in ipairs(rows) do if not seen[part.x] then seen[part.x], count = true, count + 1 end end
    return count
end

for _, host in ipairs({ "home", "reader" }) do
    turn(false)
    local panel = open(host)
    panel:onMenuSelect(byText(panel.item_table, "Screen & light"))
    check(not byText(panel.item_table, "Night mode"), host .. ": Screen & light has no second Night mode")
    check(byText(panel.item_table, "Color rendering"), host .. ": Color rendering stays there")
    panel:backToUpperMenu()

    -- Menu search leads to the buttons and to the squares.
    for query, name in pairs({ ["night mode"] = "Night mode", ["palette"] = "Palette" }) do
        local hits = {}
        for _, hit in ipairs(panel:search(query)) do if hit[1] == name then hits[#hits + 1] = hit[4] end end
        eq(#hits, 1, host .. ": one hit for " .. name)
        check(hits[1] and hits[1]:find("Theme & colors", 1, true), host .. ": " .. name .. " is on Theme & colors")
    end

    theme(panel)
    eq(#placed(panel), panel.perpage, host .. ": upright, every row of the page is drawn")
    eq(columns(apart(panel, host .. " upright")), 1, host .. ": one column upright")
    eq(panel.page_num, 1, host .. ": upright, the squares and every row share one page")
    -- A look of your own adds "Restore the default look". On the Kobo the page is then a few pixels too tall for
    -- the usual room below the last row: up to 5 units of that room give way before a second page comes.
    Theme.choose("lavender")
    local least, height = math.huge, 1680
    repeat
        env.screen.getHeight = function() return height end
        env.screen.getSize = function() return env.Geom:new{ x = 0, y = 0, w = 1264, h = height } end
        panel:closeMenu()
        panel = theme(open(host))
        local rows = placed(panel)
        local last = rows[#rows]
        if panel.page_num == 1 then
            eq(env.text(last.widget.item), "Restore the default look", host .. ": the reset is on the same page")
            least = math.min(least, height - panel.top - last.y - last.widget.height)
        end
        height = height - 2
    until panel.page_num > 1 or height < 1300
    check(least >= 14 and least <= 18, host .. ": the last row keeps " .. least .. " px below it")
    Theme.reset()
    turn(false)
    panel:closeMenu()
    panel = theme(open(host))

    -- The buttons change the display mode through the same event as before.
    local head = panel.parts.rows[1]
    eq(head.widget.zones[2].on, false, host .. ": Light is chosen")
    UI.sent = {}
    local zone = head.widget.zones[2]
    env.gesture(panel, "tap", head.x + zone.x + 5, panel.top + head.y + zone.y + 5)
    local asked
    for _, event in ipairs(UI.sent) do if event.handler == "onSetNightMode" then asked = event.args[1] end end
    eq(asked, true, host .. ": Night asks for Night mode")
    panel:closeMenu()

    -- Landscape: the rows stand in two columns under the squares, each with its own target.
    turn(true)
    panel = theme(open(host))
    local rows = apart(panel, host .. " landscape")
    eq(columns(rows), 2, host .. ": two columns in landscape")
    eq(panel.page_num, 1, host .. ": and one page")
    local lead = 0
    while rows[lead + 1].widget.width == panel.content_w do lead = lead + 1 end
    eq(lead, 1 + math.ceil(#Theme.grid() / 6), host .. ": the buttons and the squares keep the whole width")
    eq(panel.parts.divider_y, rows[lead + 1].y, host .. ": the line between the columns starts under the squares")
    local separate, battery
    for _, part in ipairs(rows) do
        local text = part.widget.item and env.text(part.widget.item)
        if text == "Set Light and Night separately" then separate = part elseif text == "Battery style" then battery = part end
    end
    check(separate.x < battery.x, host .. ": read down the left column first")
    -- Values stand whole beside their labels, as upright.
    for _, part in ipairs(rows) do
        for _, piece in ipairs(part.widget.item and part.widget.parts or {}) do
            local most = piece.widget.max_width
            if most then
                local whole = require("ui/widget/textwidget"):new{ text = piece.widget.text, face = piece.widget.face }
                check(whole:getSize().w <= most, host .. ": the value is whole: " .. piece.widget.text)
            end
        end
    end
    env.gesture(panel, "tap", separate.x + separate.widget.width - 5, panel.top + separate.y + 5)
    eq(Theme.separate(), true, host .. ": a tap at the end of the left column is the left row's")
    eq(#panel.item_table_stack, 1, host .. ": and opens nothing")
    Theme.setSeparate(false)
    panel:updateItems()
    panel:paintTo(env.canvas, 0, 0)
    for _, part in ipairs(placed(panel)) do
        if part.widget.item and env.text(part.widget.item) == "Battery style" then battery = part end
    end
    env.gesture(panel, "tap", battery.x + 5, panel.top + battery.y + 5)
    eq(panel:pageTitle(), "Battery style", host .. ": the right column opens its own page")
    eq(Theme.separate(), false, host .. ": and leaves the left row alone")
    panel:backToUpperMenu()

    -- Where colors apply: ten captioned rows in two columns, both of a line equally tall.
    panel:onMenuSelect(byText(panel.item_table, "Where colors apply"))
    rows = apart(panel, host .. " scopes")
    eq(#rows .. "|" .. columns(rows) .. "|" .. panel.page_num, "10|2|1", host .. ": ten rows, two columns, one page")
    for i = 1, 5 do
        eq(rows[i].y .. "|" .. rows[i].widget.height, rows[i + 5].y .. "|" .. rows[i + 5].widget.height,
            host .. ": line " .. i .. " is level")
    end
    panel:paintTo(env.canvas, 0, 0)
    local before = Theme.get("contrast")
    env.gesture(panel, "tap", rows[10].x + 5, panel.top + rows[10].y + 5)
    eq(Theme.get("contrast"), not before, host .. ": a tap in the right column changes that row")
    Theme.reset()
    panel:closeMenu()
end

-- The color editor, in the shared window and with the shared number rows.
do
    turn(false)
    local panel = theme(open("home"))
    local first = Theme.activePalette()
    local function tapHead(n)
        panel:paintTo(env.canvas, 0, 0)
        local head = panel.parts.rows[1]
        local zone = head.widget.zones[n]
        env.gesture(panel, "tap", head.x + zone.x + 5, panel.top + head.y + zone.y + 5)
        local window = env.top()
        check(window ~= panel and window.spec, "the shared window opens")
        window:paintTo(env.canvas, 0, 0)
        return window
    end
    local function press(window, id) window:activate(id); UI:runTicks() end
    local window = tapHead(3)
    eq(window.spec.title, "Add a color", "Add a color opens")
    local start = {}
    for i = 2, 4 do start[i] = window.spec.body[i] end
    eq(#window.spec.body, 4, "the name and three numbers")
    press(start[2], "plus1")
    eq(Theme.activePalette(), first, "a step changes only the draft")
    press(window, "action1")
    eq(Theme.activePalette() .. #Theme.customColors(), first .. 0, "Cancel leaves no color")
    check(env.top() == panel.show_parent, "and goes back to the page")

    window = tapHead(3)
    window:paintTo(env.canvas, 0, 0)
    local name = window.spec.body[1]
    name:onTapSelect()
    local input = env.top()
    eq(input.title .. "|" .. input.input, "Name|My color 1", "a tap on the name asks for one")
    function input.getInputText() return "Moss" end
    input.buttons[1][2].callback()
    press(window.spec.body[2], "plus1")
    press(window, "primary")
    local id = Theme.activePalette()
    eq(#Theme.customColors() .. "|" .. Theme.palettes[id].name, "1|Moss", "Save keeps the color, chosen, with its name")
    eq(panel.parts.rows[1].widget.panel, panel, "on the page it was opened from")

    window = tapHead(4)
    eq(window.spec.title, "Edit color", "Edit color opens for a color of your own")
    press(window, "delete")
    eq(#Theme.customColors() .. Theme.activePalette(), 0 .. first, "Delete goes back to the choice before")
    local undo = env.top()
    check(undo.runUndo, "with an Undo")
    undo:runUndo()
    eq(Theme.activePalette() .. #Theme.customColors(), id .. 1, "that brings the color back, chosen")
    Theme.deleteColor(id)
    panel:closeMenu()
end

-- Many colors of your own: ordinary pages in one column, and the last color is reached.
do
    turn(true)
    for i = 1, 12 do Theme.saveColor(nil, ("#%02x4477"):format(i * 16), "Own " .. i) end
    local panel = theme(open("reader"))
    check(panel.page_num > 1, "twelve colors more need a second page")
    local seen = 0
    for page = 1, panel.page_num do
        panel:onGotoPage(page)
        panel:paintTo(env.canvas, 0, 0)
        eq(columns(apart(panel, "colors, page " .. page)), 1, "one column on page " .. page)
        for _, part in ipairs(placed(panel)) do seen = seen + (part.widget.ids and #part.widget.ids or 0) end
    end
    eq(seen, #Theme.grid(), "every square is on a page")
    panel:closeMenu()
end

-- Without the theme's page, Night mode keeps a row of its own.
do
    turn(false)
    local real = dofile
    dofile = function(path) -- luacheck: ignore
        if path:find("kobo-theme-menu.lua", 1, true) then error("no such file") end
        return real(path)
    end
    local plain = T.patch("kobo-menu-screens")(Kobo)
    dofile = real -- luacheck: ignore
    for _, host in ipairs({ "home", "reader" }) do
        local panel = open(host, plain)
        check(not byText(panel.item_table, "Theme & colors"), host .. ": no theme page")
        local row
        for _, item in ipairs(panel.item_table) do if item.id == "night_mode" then row = item end end
        check(row and not row.kobo_widget, host .. ": Night mode stands in Settings as its own row")
        panel:closeMenu()
    end
end

T.finish()
