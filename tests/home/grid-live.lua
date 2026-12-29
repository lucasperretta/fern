-- run-host:
-- covers: assets/home-backgrounds/*.jpg assets/home-backgrounds/catalog.lua patches/*.lua
-- covers: patches/storyteller-home/*.lua
-- tier: everyday
--[[
Cover grid layout in the panel, over the real Home and its cover grid: a tap on Columns or Rows changes the
number at once, and Home redraws behind the open panel once per pause in the taps.
  1. The wait stays at 0.6 s, and every tap on either control starts it again, also a tap
     at the limit or on the other orientation's values.
  2. The number refreshes only its own row. The redraw sends one full refresh, with the panel drawn above it.
  3. Closing the panel, a rotation, another folder, a book, About Fern and every kind of Sleep screen during
     the wait: Home shows the last values once, and nothing runs on afterwards.
  4. The other orientation's values change nothing behind the panel. Another folder redraws at each tap.
]]
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader({ ui = "stock", settings = { library_home_background = "off", library_show_shelves = false,
    show_parent_folder = false, library_hardcover = false } })
local home = T.use("grid")
local UI, screen, Event, Geom = k.ui.manager, k.screen, require("ui/event"), require("ui/geometry")
-- An icon rendered for a tint is a full square.
local BB = require("ffi/blitbuffer")
local widgets = T.use("widgets")
widgets.TextWidget.use_xtext = false -- stock sets it from the text shaping setting
local IconWidget = widgets.IconWidget
function IconWidget:_render()
    self._bb = BB.new(self.width, self.height, BB.TYPE_BB8A)
    self._bb:fill(BB.Color8A(0, 0xFF))
end
for _, name in ipairs({ "socket", "socket.http", "ssl.https" }) do T.module(name, {}) end
T.module("ui/network/manager", { isWifiOn = function() return false end, isConnected = function() return false end })
home.addBooks(14)
home.addBooks(5, "/library/folder")
home.link("patches")
home.start()
home.show()
local window = home.manager.instance
local Kobo = T.patch("KoboMenuPanel")
local Search = T.upvalue(home.chooser()._storyteller_home.hideSearchKeyboard, "Search")

-- What the screen is sent, and how often the covers are laid out.
local refreshes, drawn, order = {}, {}, {}
for kind, name in pairs({ full = "Full", partial = "Partial", ui = "UI", flashui = "FlashUI" }) do
    screen["refresh" .. name .. "Imp"] = function(_, x, y, w, h)
        refreshes[#refreshes + 1] = { kind = kind, x = x, y = y, w = w, h = h }
    end
end
local FileChooser = require("ui/widget/filechooser")
local updateItems = FileChooser.updateItems
function FileChooser:updateItems(...)
    local result = updateItems(self, ...)
    drawn[#drawn + 1] = self.nb_cols .. "x" .. self.nb_rows
    return result
end
local function settle() for _ = 1, 4 do k.ui.tick(); UI:_repaint() end end
local function wait(seconds) k.ui.advance(seconds); settle() end
local function reset() settle(); refreshes, drawn, order = {}, {}, {} end
local function kinds()
    local names = {}
    for i, refresh in ipairs(refreshes) do names[i] = refresh.kind end
    return table.concat(names, ",")
end
local function draws() return table.concat(drawn, " ") end

local panel
local function entry(label)
    for _, item in ipairs(panel.item_table) do if item.text == label then return item end end
end
local function open()
    local layout = home.menu().library_grid_layout
    local row = { text = layout.text, sub_item_table_func = function() return layout.kobo_panel_sub_item_table_func(Kobo) end }
    local tab = Kobo.tab("settings", "Settings", "gear", "Settings", { row })
    panel = Kobo.Panel:new{ host = "home", ui = window, top = 129, tab_item_table = { tab }, not_shown = true }
    panel.not_shown = nil
    UI:show(panel)
    settle()
    panel:onMenuSelect(panel.item_table[1])
    reset()
end
local function widget(label)
    for _, row in ipairs(panel.widgets) do if row.item and row.item.text == label then return row end end
end
-- A finger on − or +, through the panel's own gesture handling.
local function tap(label, direction)
    local row = T.check(widget(label), label .. " is on the page") and widget(label)
    local box = direction == "+" and row.plus_box or row.minus_box
    local pos = Geom:new{ x = row.dimen.x + box.x + 2, y = row.dimen.y + box.y + 2, w = 0, h = 0 }
    panel:handleEvent(Event:new("Gesture", { ges = "tap", pos = pos, time = 0 }))
    settle()
end
local function orientation(name)
    local row = panel.widgets
    for _, candidate in ipairs(row) do
        if candidate.labels then
            local x = candidate.dimen.x + candidate.width * (name == "Landscape" and 0.75 or 0.25)
            candidate:onTapSelect(nil, { pos = Geom:new{ x = x, y = candidate.dimen.y + 20, w = 0, h = 0 } })
        end
    end
    settle()
end
local function idle(name)
    reset()
    wait(5)
    T.check(#drawn == 0 and #refreshes == 0, name .. ": nothing runs on afterwards: " .. draws() .. " " .. kinds())
end
local function layout(columns, rows)
    home.layout(columns, rows)
    FileChooser.nb_cols_portrait, FileChooser.nb_rows_portrait = columns, rows
    reset()
end

-- ── 1 and 2. One redraw per pause ───────────────────────────────────────
open()
T.eq(#panel.item_table, 9, "Portrait or Landscape, five values and three switches")
T.eq(panel.page_num, 1, "all on one page")
tap("Columns", "+")
T.eq(widget("Columns").shown_value, "5", "the number changes at once")
T.eq(home.cover_settings.nb_cols_portrait, 5, "and is saved at once")
T.eq(draws(), "", "Home waits")
local row = widget("Columns")
T.check(kinds() == "ui" and refreshes[1].h <= row.height + 2 and refreshes[1].w <= row.width + 2,
    "the number refreshes only its own row: " .. kinds())
T.eq(Search.APPLY_DELAY, 0.6, "Cover grid layout keeps its shorter pause")
wait(Search.APPLY_DELAY - 0.05)
T.eq(draws(), "", "Home still waits just before the pause ends")
reset()
local paint_home, paint_panel = window.paintTo, panel.paintTo
function window:paintTo(...) order[#order + 1] = "Home"; return paint_home(self, ...) end
function panel:paintTo(...) order[#order + 1] = "panel"; return paint_panel(self, ...) end
wait(0.1)
T.eq(draws(), "5x3", "Home shows the new grid")
T.eq(kinds(), "full", "with the one full refresh a change of the grid had before")
T.eq(table.concat(order, " "), "Home panel", "the panel is drawn above it, once")
T.check(UI:isWidgetShown(panel), "the panel stays open")
window.paintTo, panel.paintTo = nil, nil
idle("after the redraw")

for i = 1, 10 do -- 5 x 3 → 6 x 4 at the end
    tap(i % 2 == 0 and "Rows" or "Columns", (i <= 4 or i > 8) and "+" or "-")
    wait(Search.APPLY_DELAY - 0.1)
    T.eq(draws(), "", "tap " .. i .. " starts the wait again")
end
wait(0.2)
T.eq(draws(), "6x4", "ten quick taps on both controls give one redraw with the last values")
idle("after ten taps")

local delay = Search.APPLY_DELAY
Search.APPLY_DELAY = 2
tap("Rows", "-")
wait(1.9)
T.eq(draws(), "", "the wait follows the shared default")
wait(0.2)
T.eq(draws(), "6x3", "and ends with it")
Search.APPLY_DELAY = delay
reset()
tap("Columns", "+"); tap("Columns", "-")
wait(2)
T.eq(draws(), "", "there and back leaves the covers as they are")
for _ = 1, 3 do tap("Columns", "+") end
T.eq(widget("Columns").shown_value, "8", "Columns stop at 8")
wait(2)
T.eq(draws(), "8x3", "with one redraw")

-- Taps that change nothing on Home keep a running wait going and start none.
layout(7, 3)
reset()
tap("Columns", "+")
for i = 1, 3 do
    wait(Search.APPLY_DELAY - 0.1)
    tap("Columns", "+")
    T.eq(draws(), "", "tap " .. i .. " on + at the limit starts the wait again")
end
orientation("Landscape")
for _, tapped in ipairs({ { "Columns", "+" }, { "Rows", "+" }, { "Columns", "-" }, { "Rows", "-" } }) do
    wait(Search.APPLY_DELAY - 0.1)
    tap(tapped[1], tapped[2])
    T.eq(draws(), "", "so does a tap on Landscape's " .. tapped[1])
end
wait(Search.APPLY_DELAY - 0.1)
T.eq(draws(), "", "the whole wait follows the last tap")
wait(0.2)
T.eq(draws(), "8x3", "then Home redraws once")
idle("after taps that change nothing")
tap("Columns", "-")
T.eq(panel.end_wait, nil, "with no wait running, a tap on Landscape's Columns starts none")
orientation("Portrait")
tap("Columns", "+")
T.eq(panel.end_wait, nil, "nor does a tap at the limit")
home.cover_settings.nb_cols_landscape, FileChooser.nb_cols_landscape = 5, 5
home.chooser().nb_cols_landscape = 5
idle("after taps with no wait running")

-- The number picker behind the label waits the same way.
reset()
entry("Columns").callback(panel)
local picker = k.ui.windows()[#k.ui.windows()]
picker.value = 4
picker:callback()
UI:close(picker)
reset()
T.eq(widget("Columns").shown_value, "4", "the picker's value shows at once")
wait(2)
T.eq(draws(), "4x3", "and Home follows after the wait")

-- A redraw for another reason already shows the new values.
reset()
tap("Rows", "+")
entry("Show current book").callback()
settle()
wait(2)
T.eq(draws(), "4x4", "one redraw when a switch is tapped during the wait")
entry("Show current book").callback()
panel:closeMenu()
layout(4, 3)

-- ── 3. Closing, turning, leaving and sleep ──────────────────────────────
open()
tap("Columns", "+"); tap("Rows", "+")
reset()
panel:closeMenu()
T.eq(draws(), "5x4", "closing the panel shows the last values at once")
settle()
T.check(not UI:isWidgetShown(panel), "the panel is gone")
T.eq(home.cover_settings.nb_rows_portrait, 4, "the values are saved")
idle("after closing")
layout(4, 3)

open()
tap("Columns", "+")
reset()
home.rotate(true)
panel.reflow_close = true
panel:closeMenu() -- the panel closes after Home was laid out again (2-kobo-menu-panel.lua, reflow)
settle()
T.check(not draws():find("[45]x3"), "a turned Kobo draws no portrait grid: " .. draws())
T.eq(#drawn, 1, "and draws Home once: " .. draws())
idle("after a rotation")
reset()
home.rotate(false)
settle()
T.eq(draws(), "5x3", "Portrait has the value tapped before the turn")
layout(4, 3)

open()
tap("Columns", "+")
reset()
home.show("/library/folder")
settle()
T.eq(draws(), "5x3", "another folder opens with the new values")
wait(2)
T.eq(draws(), "5x3", "and is not drawn again")
panel:closeMenu()
home.show()
layout(4, 3)

open()
tap("Columns", "+")
reset()
window.tearing_down = true -- a book opens (stock, onShowingReader)
panel:closeMenu()
wait(2)
T.eq(draws(), "", "no last redraw when a book opens")
window.tearing_down = nil
layout(4, 3)
open()
tap("Columns", "+")
reset()
panel.host_closing = true -- Exit (2-kobo-menu-panel.lua, FileManager:onClose)
panel:closeMenu()
wait(2)
T.eq(draws(), "", "no last redraw on Exit")
T.eq(home.cover_settings.nb_cols_portrait, 5, "the value is saved all the same")
layout(4, 3)

-- About Fern covers the panel: Home waits for the way back, or for the panel to close.
local About = { page = function()
    return { kobo_title = "About Fern", kobo_about = true, { text = "About" } }
end }
function About.row() return { text = "About Fern", sub_item_table_func = About.page } end
Kobo.about = About
local function about()
    open()
    tap("Columns", "+")
    panel:openAbout()
    settle()
    T.check(panel.item_table.kobo_about, "About Fern is open")
    reset()
    wait(5)
    T.check(#drawn == 0 and #refreshes == 0, "nothing is drawn under About Fern: " .. draws() .. " " .. kinds())
end
about()
panel:backToUpperMenu()
settle()
T.eq(draws() .. " " .. kinds(), "5x3 full", "Back shows the page and the new grid with one refresh")
T.eq(widget("Columns").shown_value, "5", "on the page About Fern covered")
idle("after About Fern")
panel:closeMenu()
layout(4, 3)
about()
panel:closeMenu()
settle()
T.eq(draws() .. " " .. kinds(), "5x3 full", "so does closing the panel from About Fern")
idle("after closing About Fern")
layout(4, 3)
open()
tap("Columns", "+")
panel:openAbout()
settle()
reset()
panel:backToUpperMenu()
settle()
T.eq(draws() .. " " .. kinds(), "5x3 full", "a short look at About Fern ends the wait too")
idle("after a short look")
panel:closeMenu()
layout(4, 3)

-- Sleep, with stock's own Sleep screen. kind: the picture, or the page left as it is; exit: how it goes away.
local SleepScreen = require("ui/screensaver")
k.device.isTouchDevice = function() return true end
T.module("apps/reader/readerui", {}) -- no book is open
k.settings.screensaver_show_message = false
local picture
local show = SleepScreen.show
function SleepScreen:show()
    if self.screensaver_type ~= "disable" then -- a picture's window, without a picture
        k.device.screen_saver_mode = true
        self.screensaver_widget = picture:new{ covers_fullscreen = true, modal = true,
            widget = require("ui/widget/widget"):new{ dimen = screen:getSize(), paintTo = function() end } }
        return UI:show(self.screensaver_widget, "full")
    end
    return show(self)
end
picture = require("ui/widget/screensaverwidget")
local function sleep(kind, exit)
    k.settings.screensaver_type, k.settings.screensaver_delay = kind, exit
    reset()
    SleepScreen:setup()
    SleepScreen:show()
    UI:broadcastEvent(Event:new("Suspend"))
    settle()
    T.check(k.device.screen_saver_mode, "the Kobo sleeps")
    reset()
end
local function wake() -- as Device:onPowerEvent
    SleepScreen:close()
    UI:broadcastEvent(Event:new("Resume"))
end
for _, case in ipairs({ { "random_image", "disable" }, { "random_image", "3" }, { "random_image", "tap" },
        { "disable", "disable" }, { "disable", "gesture" } }) do
    local kind, exit = case[1], case[2]
    for _, slept in ipairs({ 0, 5 }) do
        local name = kind .. ", " .. exit .. ", " .. slept .. " s: "
        open()
        tap("Columns", "+")
        sleep(kind, exit)
        wait(slept)
        T.check(#drawn == 0 and #refreshes == 0, name .. "nothing is drawn asleep: " .. draws() .. " " .. kinds())
        wake()
        if exit == "3" or exit == "tap" or exit == "gesture" then
            T.eq(draws(), "", name .. "nor before the Sleep screen goes away")
            wait(2)
            T.eq(draws(), "", name .. "nor while it stays")
            reset()
            if exit == "3" then wait(1.1)
            elseif exit == "tap" then SleepScreen.screensaver_widget:onClose()
            else SleepScreen.screensaver_lock_widget:onExitScreensaver() end
        end
        T.eq(draws(), "5x3", name .. "the new grid is there as the Sleep screen goes away")
        settle()
        T.eq(draws() .. " " .. kinds(), "5x3 full", name .. "drawn once, with the refresh that removes the Sleep screen")
        T.check(not k.device.screen_saver_mode, name .. "awake")
        idle(name .. "after waking")
        panel:closeMenu()
        layout(4, 3)
    end
end
about()
sleep("disable", "gesture")
wake()
SleepScreen.screensaver_lock_widget:onExitScreensaver()
settle()
T.eq(draws(), "", "waking up under About Fern draws nothing")
panel:backToUpperMenu()
settle()
T.eq(draws(), "5x3", "Back does, once")
panel:closeMenu()
layout(4, 3)

-- ── 4. The other orientation, the other values and another folder ───────
open()
orientation("Landscape")
reset()
tap("Columns", "+"); tap("Rows", "+")
T.eq(home.cover_settings.nb_cols_landscape .. "x" .. home.cover_settings.nb_rows_landscape, "6x3", "Landscape is saved")
T.eq(home.cover_settings.nb_cols_portrait, 5, "Portrait keeps its saved value")
for _, label in ipairs({ "Cover spacing", "Side margins", "Crop tolerance" }) do tap(label, "+") end
wait(2)
T.eq(draws(), "", "Landscape's values redraw nothing behind the panel in Portrait")
T.eq(k.settings.library_grid_gap_landscape .. " " .. k.settings.library_grid_side_margin_landscape .. " "
    .. k.settings.library_grid_crop_tolerance_landscape, "10 18 13", "all three are saved")
orientation("Portrait")
reset()
tap("Cover spacing", "+")
T.eq(draws(), "4x3", "Cover spacing redraws at once, as before")
idle("after Cover spacing")
panel:closeMenu()

home.show("/library/folder")
settle()
open()
tap("Columns", "+")
T.eq(draws(), "5x3", "another folder redraws at once, as before")
tap("Rows", "+")
T.eq(draws(), "5x3 5x4", "and at each tap")
idle("after a tap in another folder")
panel:closeMenu()
T.finish()
