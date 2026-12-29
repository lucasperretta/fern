-- run-host:
-- covers: patches/FernHills.lua
-- covers: assets/home-backgrounds/catalog.lua patches/2-clean-library-grid.lua patches/FernCurrentBook.lua
-- covers: patches/FernHardcover.lua patches/KoboTheme.lua
-- covers: patches/KoboThemeLoad.lua patches/storyteller-home/StorytellerBookActions.lua
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerHomeModel.lua
-- covers: patches/storyteller-home/StorytellerHomeSearch.lua patches/storyteller-home/StorytellerHomeTile.lua
-- covers: patches/storyteller-home/StorytellerHomeTransport.lua
-- covers: patches/FernRoundedCorners.lua
-- covers: patches/FernHomeColors.lua
-- tier: everyday
--[[
Search on Home: when results update and how the screen refreshes. Home, its Storyteller controller and the
Search field are the real ones; only the input field and the keyboard are stand-ins.
  1. Results update once per pause in typing, never per letter. The enter key and closing the keyboard apply
     waiting text without the rest of the pause; closing Search drops it.
  2. Without the color framebuffer, Cover browser sends one "ui" refresh. The keyboard's own close refresh
     stays in its own frame. The driver path is exercised in calm-search.lua.
  3. First paint, page turns, sort, Cloud, a catalog rebuild and closing Search each still send one full
     refresh, and the keyboard keeps its own.
  4. Home's window keeps its dithering flag while its page shows a cover, whatever Search does; a page with no
     cover is not dithered. Night mode and a grayscale screen follow the same rule. A Home closing for a book
     keeps stock's cleared flag.
]]
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")

-- The clock moves a little on every read, as a real one does, so a task scheduled while tasks run waits for
-- the next pass of the loop.
local clock = 1000 * 1000000
local k = T.koreader({ ui = "stock", now = function() clock = clock + 1; return clock end,
    settings = { library_home_background = "off", library_show_shelves = false, show_parent_folder = false } })
local home = T.use("grid")
local ui, screen, prefs, Geom = k.ui.manager, k.screen, k.settings, require("ui/geometry")

-- Everything the screen is sent. The Search field's own refreshes ("ui", exactly its box) are kept apart, so
-- `refreshes` and `frames` hold everything else.
local refreshes, field_box, field_refreshes = {}, nil, {}
for kind, name in pairs{ full = "Full", partial = "Partial", ui = "UI", flashui = "FlashUI",
        flashpartial = "FlashPartial", fast = "Fast", a2 = "A2", ["[ui]"] = "NoMergeUI", ["[partial]"] = "NoMergePartial" } do
    screen["refresh" .. name .. "Imp"] = function(_, x, y, w, h, dither)
        local own = kind == "ui" and field_box and x == field_box.x and y == field_box.y and w == field_box.w
            and h == field_box.h
        local list = own and field_refreshes or refreshes
        list[#list + 1] = { kind = kind, x = x, y = y, w = w, h = h, dither = dither or false }
    end
end
-- The Kobo Libra Colour in Light mode, here without the color driver.
local function libraColour()
    k.device.model, screen.hw_dithering = "Kobo_monza", true
    screen.night_mode, prefs.color_rendering, prefs.avoid_flashing_ui = false, nil, nil
end
libraColour()

-- One pass of the stock loop (UIManager:handleInput): the tasks that are due, then a repaint. `frames` gets
-- the refreshes each repaint sent, if any.
local frames = {}
local function settle()
    repeat
        ui:_checkTasks()
        local before = #refreshes
        ui:_repaint()
        if #refreshes > before then
            local sent = {}
            for i = before + 1, #refreshes do sent[#sent + 1] = refreshes[i] end
            frames[#frames + 1] = sent
        end
    until not ui._task_queue_dirty
end
local function wait(seconds)
    clock = clock + seconds * 1000000
    settle()
end
local function reset()
    settle()
    refreshes, frames, field_refreshes = {}, {}, {}
end
local function kinds(list)
    local names = {}
    for i, refresh in ipairs(list or refreshes) do names[i] = refresh.kind end
    return table.concat(names, ",")
end
local function fullScreen(refresh)
    return refresh.x == 0 and refresh.y == 0 and refresh.w == screen:getWidth() and refresh.h == screen:getHeight()
end

-- ── The input field and keyboard stand-ins ──────────────────────────────
-- Keyboard: stock virtualkeyboard.lua, onClose to hideKeyboard (a flashing
-- refresh of its own box on show and on close).
local Keyboard = { name = "VirtualKeyboard", modal = true, paintTo = function() end, free = function() end }
Keyboard.__index = Keyboard
function Keyboard:handleEvent(event)
    if self[event.handler] then return self[event.handler](self) end
end
function Keyboard:onClose() ui:close(self); return true end
function Keyboard:_refresh()
    ui:setDirty(self, function() return "flashui", self.dimen end)
end
function Keyboard:onShow() self:_refresh(); self.visible = true; return true end
function Keyboard:onCloseWidget() self:_refresh(); self.visible = false end
function Keyboard:isVisible() return self.visible end
function Keyboard:showKeyboard() if not self.visible then ui:show(self) end end
function Keyboard:hideKeyboard() if self.visible then self:onClose() end end
-- The stock text box. Stock inputtext.lua gives it the field's parent window
-- as `dialog` (initTextBox), and each render of a box without an image ends in
-- _renderImage, which writes `dialog.dithered = false`.
local TextBox = dofile(T.stock() .. "/frontend/ui/widget/textboxwidget.lua")
do
    local file = assert(io.open(T.stock() .. "/frontend/ui/widget/inputtext.lua"))
    local _, boxes = file:read("*a"):gsub("dialog = self%.parent,", "")
    file:close()
    local probe = { dithered = true }
    TextBox._renderImage({ dialog = probe }, 1)
    T.check(boxes == 2 and probe.dithered == false,
        "the stock text box turns off the dithering flag of the field's parent window at a render")
end
-- Input field: stock inputtext.lua. A change calls edit_callback(true); the
-- enter key runs enter_callback 0.3 s later (addChars). The text box renders
-- where stock renders it:
--   new and every edit (initTextBox): a new box, then a "ui" refresh of the field;
--   focus (TextBoxWidget:focus): the box again, then the cursor's "ui" refresh
--     (moveCursorToCharPos), here of the whole field;
--   unfocus (TextBoxWidget:unfocus): the box again, and no refresh.
local InputText = {}
InputText.__index = InputText
local function renderBox(field) TextBox._renderImage({ dialog = field.parent }, 1) end
local function refreshField(field)
    ui:setDirty(field.parent, function() return "ui", field.dimen end)
end
function InputText:new(spec)
    spec.keyboard = setmetatable({ visible = false,
        dimen = Geom:new{ x = 0, y = screen:getHeight() - 600, w = screen:getWidth(), h = 600 } }, Keyboard)
    spec.dimen = Geom:new{ x = 80, y = 30, w = spec.width, h = spec.height }
    field_box = spec.dimen
    local field = setmetatable(spec, self)
    renderBox(field)
    refreshField(field)
    return field
end
function InputText:getText() return self.text end
function InputText:focus() renderBox(self); refreshField(self) end
function InputText:unfocus() renderBox(self) end
function InputText:onShowKeyboard() self.keyboard:showKeyboard(); return true end
function InputText:onCloseKeyboard() self.keyboard:hideKeyboard() end
function InputText:isKeyboardVisible() return self.keyboard:isVisible() end
function InputText:getKeyboardDimen() return self.keyboard.dimen end
function InputText:addChars(chars)
    if self.enter_callback and chars == "\n" then
        self.submit_action = function() self.enter_callback() end
        ui:scheduleIn(0.3, self.submit_action)
        return
    end
    self.text = self.text .. chars
    renderBox(self)
    refreshField(self)
    self.edit_callback(true)
end
T.module("ui/widget/inputtext", InputText)

-- ── Home on screen ──────────────────────────────────────────────────────
-- Fourteen books, more than a 4 × 3 page: seven "Alpha" and seven "Beta". No Storyteller account.
for _, name in ipairs({ "socket", "socket.http", "ssl.https" }) do T.module(name, {}) end
T.module("ui/network/manager", { isWifiOn = function() return false end, isConnected = function() return false end })
for i = 1, 14 do home.files[("/library/%s %02d.pdf"):format(i % 2 == 1 and "Alpha" or "Beta", i)] = "file" end
home.link("patches")
home.start()
local grid = home.show()
local window, view = home.manager.instance, grid._storyteller_home
T.check(view ~= nil, "Home has its Storyteller controller")
T.check(home.plugins.functions.autosuspend ~= nil, "Home registers its hold on the automatic sleep timer")
local Search = T.upvalue(view.hideSearchKeyboard, "Search")
local function shown() return #grid.item_table end

-- ── 3. First paint, page turn, sort, Cloud, catalog rebuild ─────────────
settle()
T.check(kinds() == "full" and fullScreen(refreshes[1]) and refreshes[1].dither == true,
    "the first paint sends one full color refresh: " .. kinds())
T.check(shown() == 14 and grid.page_num == 2, "all fourteen books on two pages")
local function fullOnce(name, action)
    reset()
    action()
    settle()
    T.check(kinds() == "full" and fullScreen(refreshes[1]), name .. " sends one full refresh: " .. kinds())
end
fullOnce("a page turn", function() grid:onNextPage() end)
fullOnce("a sort change", function() view:setSortMode("title_asc") end)
fullOnce("Cloud", function() view:toggleServerBooks() end)
fullOnce("a catalog rebuild", function() view:rebuild(false) end)

-- ── Opening Search: the field, then the keyboard's own refresh ──────────
-- As syncSearchOverlay in 2-material-library-icons.lua does on the Search tap.
local function openSearch()
    view.search_open = true
    local row = assert(view:attachSearch(grid, screen:getWidth(), 120))
    settle()
    return row, row.input
end
reset()
local row, input = openSearch()
T.check(input:isKeyboardVisible(), "opening Search shows the keyboard")
do -- Touching the × beside the field marks nothing.
    local function find(widget)
        if type(widget) ~= "table" then return end
        if widget.icon and widget.callback and widget.handleEvent then return widget end
        for _, child in ipairs(widget) do local found = find(child); if found then return found end end
    end
    local button = find(row)
    button:paintTo(screen.bb, 0, 0)
    -- As stock's image: it remembers where it was painted.
    button.image.dimen = Geom:new{ x = button.padding_left, y = button.padding_top, w = button.width, h = button.height }
    if T.check(button and button.dimen and button.dimen.w > 0, "the field has its button") then
        local before, d = #refreshes + #field_refreshes, button.dimen
        button:handleEvent(require("ui/event"):new("Gesture", { ges = "touch", time = 0,
            pos = Geom:new{ x = d.x + math.floor(d.w / 2), y = d.y + math.floor(d.h / 2), w = 0, h = 0 } }))
        clock = clock + 200000
        settle()
        T.eq(#refreshes + #field_refreshes, before, "touching it refreshes nothing")
    end
end
T.check(kinds() == "flashui" and refreshes[1].h == 600, "the keyboard shows with its own refresh only: " .. kinds())

-- ── 1. One search per pause ─────────────────────────────────────────────
local searches = 0
local setQuery = view.setQuery
function view:setQuery(...)
    searches = searches + 1
    return setQuery(self, ...)
end
local function typeText(text, gap)
    for letter in text:gmatch(".") do
        input:addChars(letter)
        wait(gap)
    end
end
reset()
typeText("alph", 0.7)
T.check(searches == 0 and #refreshes == 0 and shown() == 14,
    "letters 0.7 s apart start no search and no Home refresh: " .. searches .. " searches, " .. kinds())
input:addChars("a")
wait(1.4)
T.check(searches == 0 and #refreshes == 0 and #field_refreshes == 5, "only the field updates until the pause ends")
wait(0.1)
T.check(searches == 1 and view.query == "alpha" and shown() == 7,
    "one search 1.5 s after the last letter, with the whole text: " .. searches)

-- ── 2. One refresh without a flash ──────────────────────────────────────
T.check(#frames == 1 and kinds() == "ui", "Cover browser sends one UI refresh: " .. kinds())
T.check(refreshes[1] and refreshes[1].dither == true, "Cover browser keeps the dithering hint")
-- The stock partial-refresh counter leaves these UI refreshes alone.
reset()
for i = 1, 8 do
    input.text = ""
    typeText(i % 2 == 1 and "b" or "l", 1.5)
end
T.check(searches == 9 and #frames == 8, "eight more pauses make eight searches, one refresh each: " .. #frames)
T.check(kinds() == string.rep("ui", 8, ","), "none of them is promoted to a flash: " .. kinds())
-- A rebuild that is not a search result update keeps its full refresh, also during Search.
fullOnce("a page turn during Search", function() view:setQuery(""); settle(); reset(); grid:onNextPage() end)
fullOnce("a sort change during Search", function() view:setSortMode("last_read") end)
searches = 0

-- Cover browser also sends its UI refresh with these screen settings.
for name, change in pairs{
    ["Night mode"] = function() screen.night_mode = true end,
    ["another device"] = function() k.device.model = "Kobo_other" end,
    ["no hardware dithering"] = function() screen.hw_dithering = false end,
    ["Avoid mandatory black flashes in UI"] = function() prefs.avoid_flashing_ui = true end,
} do
    input.text = ""
    view:setQuery("")
    reset()
    change()
    typeText("b", 1.5)
    T.check(#frames == 1 and kinds() == "ui" and shown() == 7, name .. ": one stock ui refresh: " .. kinds())
    libraColour()
end
input.text = ""
view:setQuery("")
searches = 0

-- ── 1 and 2. The enter key and closing the keyboard ─────────────────────
-- The keyboard's close keeps its own flashing refresh of its box; the results
-- follow in the next frame with their UI refresh, so nothing merges into
-- a flash of the whole screen.
local function closedThenResults(name)
    T.check(searches == 1 and shown() == 7, name .. " applies the waiting text once: " .. searches)
    T.check(#frames == 2 and kinds(frames[1]) == "flashui" and frames[1][1].h == 600,
        name .. ": the keyboard closes with its own refresh: " .. kinds(frames[1]))
    T.check(kinds(frames[2]) == "ui", name .. ": then the results, without a flash: " .. kinds(frames[2]))
    reset()
    wait(2)
    T.check(searches == 1 and #refreshes == 0, name .. ": no second search when the pause ends")
end
reset()
input:addChars("b")
wait(1.4)
input:addChars("\n")
wait(0.25)
T.check(searches == 0 and #refreshes == 0 and input:isKeyboardVisible(),
    "the Search key stops the typing timer before the stock keyboard close")
wait(0.1)
T.check(not input:isKeyboardVisible(), "the enter key closes the keyboard")
closedThenResults("the enter key")

-- A dialog can interrupt the keyboard's delayed submit without closing it.
input.text = ""
view:setQuery("")
searches = 0
Search.showKeyboard(row)
reset()
input:addChars("b")
wait(1.4)
input:addChars("\n")
assert(ui:unschedule(input.submit_action))
wait(1.4)
T.check(searches == 0 and #refreshes == 0 and input:isKeyboardVisible(),
    "interrupted submit waits through a new typing pause")
wait(0.2)
T.check(searches == 1 and view.query == "b" and kinds() == "ui",
    "an interrupted submit still applies the text once")
input.keyboard:onClose()
settle()

input.text = ""
view:setQuery("")
searches = 0
Search.showKeyboard(row)
reset()
input:addChars("b")
input.keyboard:onClose() -- the keyboard's own close
settle()
closedThenResults("closing the keyboard")

input.text = ""
view:setQuery("")
searches = 0
Search.showKeyboard(row)
reset()
input:addChars("b")
view:hideSearchKeyboard() -- a book's sheet opening
settle()
closedThenResults("hiding the keyboard")

-- Reopening and editing before the close callback runs starts a fresh wait.
Search.showKeyboard(row)
reset()
searches = 0
input:addChars("e")
input.keyboard:onClose()
Search.showKeyboard(row)
input:addChars("t")
wait(1.3)
T.eq(searches, 0, "an old close callback cannot shorten the new pause")
wait(0.2)
T.check(searches == 1 and view.query == "bet", "the latest edit reaches Home once")
input.keyboard:onClose()
settle()
view:setQuery("b")

-- Nothing waiting: closing the keyboard is only the keyboard's refresh.
Search.showKeyboard(row)
reset()
searches = 0
input.keyboard:onClose()
wait(2)
T.check(searches == 0 and kinds() == "flashui", "closing the keyboard with nothing waiting starts no search: " .. kinds())

-- Typing again before the pause ends starts the pause again.
Search.showKeyboard(row)
reset()
input.text = ""
input:addChars("b")
wait(1.3)
input:addChars("e")
wait(1.3)
T.check(searches == 0, "a letter before the pause ends starts the pause again")
wait(0.2)
T.check(searches == 1 and view.query == "be", "one search for both letters")

T.eq(kinds(), "ui", "a changed query rebuilds the results even if the same books match")
reset()
searches = 0
for i = 1, 2 do
    input.text = input.text:sub(1, -2)
    renderBox(input)
    refreshField(input)
    input.edit_callback(true)
    wait(0.7)
end
T.check(searches == 0 and #refreshes == 0 and #field_refreshes == 2, "deleting also waits for the pause")
wait(0.8)
T.check(searches == 1 and #refreshes == 1 and view.query == "" and shown() == 14, "empty Search shows all books once")
reset()
input:addChars("a")
wait(1.5)
T.check(view.query == "a" and shown() == 14 and kinds() == "ui", "all books still match on the same page")
grid:onNextPage()
reset()
input:addChars(" ")
wait(1.5)
T.check(grid.page == 1 and #refreshes == 1, "the same books on a different page still need a refresh")

-- A query can remove just one book from the next page.
home.files["/library/Zebra.epub"] = "file"
view:setSortMode("title_asc")
T.eq(shown(), 15, "an extra book on the second page")
reset()
input:addChars("pdf")
wait(1.5)
T.check(shown() == 14 and kinds() == "ui", "a change on the next page still rebuilds the results")
grid:onNextPage()
settle()
T.eq(#home.tiles(), 2, "the page turn uses the new results")
home.files["/library/Zebra.epub"] = nil
view:setSortMode("last_read")
input.text = "a"
view:setQuery(input.text)

-- The last Storyteller cover in a batch can arrive between two edits.
reset()
local book = {}
view.cover_on_screen[book] = false
function view:coverFor(candidate) if candidate == book then return "arrived" end end
input:addChars(" ")
view:updateVisibleCovers()
wait(0.7)
view:updateVisibleCovers()
wait(0.7)
T.eq(#refreshes, 0, "a changed cover waits, even when reported twice")
wait(0.1)
T.eq(kinds(), "ui", "the changed cover joins the results once, even for the same books")
view.coverFor = nil

-- ── 3. Closing Search ───────────────────────────────────────────────────
-- Waiting text is dropped, and the grid returns with one full refresh, as before.
reset()
searches = 0
input:addChars("t")
view:toggleSearch()
settle()
T.check(kinds() == "full" and #frames == 1, "closing Search sends one full refresh: " .. kinds())
T.check(refreshes[1] and refreshes[1].dither == true, "and it is dithered: Home shows its covers again")
T.check(shown() == 14 and view.query == "" and not view.search, "closing Search shows every book again")
reset()
wait(2)
T.check(searches == 0 and #refreshes == 0, "text waiting when Search closes is never applied")

-- ── 4. Home keeps its dithering flag ────────────────────────────────────
-- Stock sets the flag on Home's window from the page it built: on while the
-- page shows a cover. A full refresh of Home, as the one after a window closes
-- over it (2-clean-library-grid.lua), is dithered when the flag is on.
local function homeRefresh()
    reset()
    ui:setDirty(window, function() return "full" end)
    settle()
    return refreshes[1] and refreshes[1].kind == "full" and refreshes[1].dither
end
local function dithered(name)
    T.check(window.dithered == true, name .. ": Home's window is dithered: " .. tostring(window.dithered))
    T.check(homeRefresh() == true, name .. ": a full refresh of Home is dithered")
end
reset()
dithered("Home with covers")

-- Search opens: the field is built, then focused as the keyboard shows.
reset()
row, input = openSearch()
T.check(input:isKeyboardVisible() and kinds() == "flashui", "Search opens with the keyboard's refresh only: " .. kinds())
T.check(#field_refreshes > 0, "and the field's own ui refreshes")
dithered("Search open")

-- Typing: each letter renders the text box again.
reset()
input:addChars("a")
wait(0.25)
T.check(#refreshes == 0 and #field_refreshes == 1, "a letter refreshes the field only, as before")
dithered("Search open, a letter typed")
typeText("lph", 0.1)
wait(1.5)
T.check(view.query == "alph" and shown() == 7, "the results update")
dithered("Search open with results")

-- No results: the page shows no cover, so it is not dithered, as stock sets
-- it for a page it built without one. The result update keeps its refresh.
reset()
typeText("zzz", 0.1)
wait(1.5)
T.check(shown() == 0 and #frames == 1 and kinds() == "ui", "no results: one UI refresh: " .. kinds())
T.check(window.dithered == false, "Search open with no results: no cover, not dithered: " .. tostring(window.dithered))
T.check(homeRefresh() == false, "Search open with no results: a full refresh of Home is not dithered")
input.text = ""
typeText("b", 1.5)
T.check(shown() == 7, "results again")
dithered("Search open, results after none")

-- The field loses focus with the keyboard already closed (a book's sheet
-- opening): the text box renders and nothing repaints Home.
input.keyboard:onClose()
reset()
view:hideSearchKeyboard()
T.check(window.dithered == true, "the field losing focus leaves Home's flag on: " .. tostring(window.dithered))
settle()
T.check(#refreshes == 0 and #field_refreshes == 0, "and sends no refresh")
dithered("Search open, field not focused")

-- Night mode and a grayscale screen follow the same rule as their first paint.
for name, change in pairs{
    ["Night mode"] = function() screen.night_mode = true end,
    ["a grayscale screen"] = function() prefs.color_rendering = false end,
} do
    change()
    fullOnce(name .. ": a catalog rebuild", function() view:rebuild(false) end)
    T.check(refreshes[1].dither == true, name .. ": that refresh is dithered, as a first paint with covers")
    Search.showKeyboard(row)
    settle()
    dithered(name .. ", Search open")
    reset()
    input.text = ""
    typeText("l", 1.5)
    T.check(#frames == 1 and kinds() == "ui" and refreshes[1].dither == true,
        name .. ": the results keep their one stock ui refresh: " .. kinds())
    input.text = "b"
    view:setQuery("b")
    input.keyboard:onClose()
    libraColour()
end

-- Search closes right after the field took focus: one full refresh, dithered.
Search.showKeyboard(row)
reset()
view:toggleSearch()
settle()
T.check(kinds() == "full" and #frames == 1 and refreshes[1].dither == true,
    "closing Search sends one full refresh, dithered: " .. kinds())
T.check(shown() == 14 and not view.search, "every book again")
dithered("Search closed")

-- Fresh metadata must reach the actual hold handler even at the same slot.
do
    local path = "/library/Alpha 03.pdf"
    local manager = require("bookinfomanager")
    local getBookInfo = manager.getBookInfo
    row, input = openSearch()
    typeText("alpha", 0.1)
    wait(1.5)
    local slot = assert(home.tile(path)).entry.idx
    function manager:getBookInfo(file, ...)
        local info = getBookInfo(self, file, ...)
        if file == path then info.title, info.series = "Alpha Remembers", "Morning Tales" end
        return info
    end
    input:addChars(" ")
    wait(1.5)
    local tile = assert(home.tile(path))
    T.eq(tile.entry.idx, slot, "the same book stays in its slot")
    local hold, held = grid.onMenuHold
    function grid:onMenuHold(entry) held = entry.storyteller_sort end
    tile:onHoldSelect()
    grid.onMenuHold = hold
    T.check(held and held.title == "Alpha Remembers" and held.series == "Morning Tales",
        "holding the same book passes its newly learned title and series")
    manager.getBookInfo = getBookInfo
    view:toggleSearch()
    settle()
end

-- A late tile without a cover (stock covermenu.lua, its scheduled update):
-- stock turns the flag off for the whole window, while the other covers show.
local info = require("bookinfomanager")
local getBookInfo = info.getBookInfo
local late = "/library/Alpha 03.pdf"
local found = false
function info:getBookInfo(file_path, ...)
    if file_path ~= late then return getBookInfo(self, file_path, ...) end
    if found then return { cover_fetched = true, has_cover = false, title = "No cover" } end
end
function info:extractInBackground() return true end
reset()
view:rebuild(false)
settle()
T.check(#grid.items_to_update == 1, "one tile waits for its book's information")
dithered("a tile still waiting")
found = true
reset()
wait(1.1)
T.check(#grid.items_to_update == 0 and kinds() == "ui" and #frames == 1,
    "the late tile is drawn with its one ui refresh: " .. kinds())
T.check(refreshes[1] and refreshes[1].dither == true, "that refresh is dithered: the other covers still show")
dithered("after a late tile without a cover")
info.getBookInfo = getBookInfo

-- Home closing for a book (stock FileManager:onSetupShowReader): stock clears
-- the flag so the closing Home adds no refresh, and a paint leaves it cleared.
window.tearing_down, window.dithered = true, nil
T.check(homeRefresh() == false and window.dithered == nil, "a Home closing for a book keeps stock's cleared flag")
window.tearing_down = nil

T.finish()
