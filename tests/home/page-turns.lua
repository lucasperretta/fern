-- run-host:
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg
-- covers: patches/2-clean-library-grid.lua patches/2-physical-page-hold.lua
-- covers: patches/FernCurrentBook.lua patches/FernHardcover.lua
-- covers: patches/KoboPressFeedback.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- covers: patches/storyteller-home/StorytellerBookActions.lua patches/storyteller-home/StorytellerHome.lua
-- covers: patches/storyteller-home/StorytellerHomeModel.lua
-- covers: patches/storyteller-home/StorytellerHomeSearch.lua patches/storyteller-home/StorytellerHomeTile.lua
-- covers: patches/storyteller-home/StorytellerHomeTransport.lua
-- covers: assets/home-backgrounds/shelf-mono-ledge.png
-- covers: patches/FernRoundedCorners.lua
-- covers: patches/FernHomeColors.lua
-- tier: everyday
-- Page-button presses made while Home still draws a page are read together: they draw the final page once,
-- with the last of them. Any other input (tap, hold, swipe) first gets the page drawn, so nothing reaches the
-- previous page's tiles. A lone press, swipes, a turn outside input and every turn off Home are the stock ones.
-- With Act on button down (the page-hold patch, on by default) each press still turns one page and a repeat none.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader({ ui = "stock", settings = { show_parent_folder = false } })
local home = T.use("grid")
local Event, Key, Geom = require("ui/event"), require("device/key"), require("ui/geometry")
for _, name in ipairs({ "socket", "socket.http", "ssl.https" }) do T.module(name, {}) end
T.module("ui/network/manager", { isWifiOn = function() return false end, isConnected = function() return false end })
home.addBooks(108) -- nine pages of 4 × 3
home.addBooks(108, "/library/More")
home.link("patches")
local input, manager = k.device.input, k.ui.manager
function input.waitEvent(_, batch) return batch end -- what the test says was read together
home.start()

local chooser = home.show() -- Cover browser sets its own updateItems here
local window = home.manager.instance

-- Every page drawn: in the handler of a turn, or at the end of what was read together.
local FileChooser = require("ui/widget/filechooser")
local builds, in_turn = {}, false
local updateItems, onNextPage = FileChooser.updateItems, FileChooser.onNextPage
function FileChooser:updateItems(...)
    builds[#builds + 1] = { page = self.page, in_turn = in_turn }
    return updateItems(self, ...)
end
function FileChooser:onNextPage(...)
    in_turn = true
    local result = onNextPage(self, ...)
    in_turn = false
    return result
end
T.check(chooser._storyteller_home and chooser.page_num == 10, "Home shows its books on ten pages, with its folder")

-- What each other input finds when it reaches Home: the page drawn last, and the page Home is on.
local reached
local handleEvent = window.handleEvent
function window:handleEvent(event)
    if event.handler == "onGesture" and event.args[1].ges ~= "swipe" then
        reached = { drawn = builds[#builds].page, page = chooser.page, waiting = chooser._fern_turn_pending ~= nil }
        return true
    end
    return handleEvent(self, event)
end
local function press(name) return Event:new("KeyPress", Key:new(name or "RPgFwd", {})) end
local function release(name) return Event:new("KeyRelease", Key:new(name or "RPgFwd", {})) end
local function gesture(ges, direction)
    return Event:new("Gesture", { ges = ges, direction = direction, distance = 400, time = 0,
        pos = Geom:new{ x = 600, y = 800, w = 0, h = 0 } })
end
-- One pass of the UI loop from this page: what was read together, each event on its own.
local function read(page, ...)
    home.paint()
    chooser.page, builds, reached = page, {}, nil
    for _, event in ipairs(input:waitEvent({ ... })) do manager:handleInputEvent(event) end
end
local function pages()
    local list = {}
    for i, build in ipairs(builds) do list[i] = build.page .. (build.in_turn and "" or " at the end") end
    return table.concat(list, ", ")
end

read(1, press())
T.eq(pages(), "2", "a lone turn draws in its own handler")
read(2, press(), press(), press())
T.eq(pages(), "5", "three page-button turns read together draw the final page once, with the last of them")
read(5, press(), release(), press("LPgFwd"), release("LPgFwd"))
T.eq(pages(), "7 at the end", "press and release pairs of both page buttons merge the same way")
for _, ges in ipairs({ "tap", "hold", "double_tap" }) do
    read(1, press(), press(), gesture(ges))
    T.check(reached and not reached.waiting and reached.drawn == 3 and reached.page == 3,
        "a " .. ges .. " after merged turns reaches the grid of the page shown")
end
read(1, press(), gesture("tap"))
T.check(pages() == "2" and reached and reached.drawn == 2 and not reached.waiting,
    "a turn followed by a tap draws at once, in its own handler")

-- Input from elsewhere, between two presses read together.
home.paint()
chooser.page, reached = 1, nil
local together = input:waitEvent({ press(), press() })
manager:handleInputEvent(together[1])
manager:handleInputEvent(gesture("tap"))
T.check(reached and not reached.waiting and reached.drawn == 2, "input from elsewhere also finds the page drawn")
manager:handleInputEvent(together[2])
T.eq(chooser.page, 3, "and the press after it still turns")

-- Swipes are the stock ones, alone, together or mixed with page buttons.
read(1, gesture("swipe", "west"), gesture("swipe", "west"))
T.eq(pages(), "2, 3", "two swipes read together draw two pages, each in its own handler")
read(1, press(), gesture("swipe", "west"))
T.eq(pages(), "2, 3", "a page-button turn before a swipe is drawn before the swipe draws its own")
read(1, gesture("swipe", "west"), press(), press())
T.eq(pages(), "2, 4", "the page-button turns after a swipe merge")

-- A page-button event that turns nothing still leaves the page drawn at the end.
read(1, press(), release())
T.eq(pages(), "2 at the end", "nothing read together ends with a page still waiting to be drawn")
-- Another build draws the page first: the waiting turn is dropped.
local other = press()
local handle = window.handleEvent
function window:handleEvent(event)
    if event == other then chooser:updateItems(); return true end
    return handle(self, event)
end
read(1, press(), other)
k.ui.tick()
T.eq(#builds, 1, "a waiting turn already drawn by another build is not drawn again")
window.handleEvent = handle

read(10)
chooser:onNextPage()
T.check(pages() == "1" and chooser.page == 1, "a turn outside input handling is the stock one, and wraps to page 1")

home.show("/library/More")
read(1, press(), press(), press())
T.eq(pages(), "2, 3, 4", "turns outside Home are the stock ones")

-- ── Act on button down, on Home ─────────────────────────────────────────
home.show()
function input.handlePowerManagementOnlyEv() end
function input.handleKeyBoardEv(_, raw) return raw.event end
T.patch("2-physical-page-hold")
local at = 0
local function key(kind, ms)
    at = at + ms
    return input:handleKeyBoardEv{ code = 194, time = { sec = math.floor(at / 1000), usec = at % 1000 * 1000 },
        event = Event:new(kind, Key:new("RPgFwd", {})) }
end
local function down() return key("KeyPress", 500) end
local function held(ms) return key("KeyRepeat", ms) end
local function up(ms) return key("KeyRelease", ms) end
local function on(value) G_reader_settings:saveSetting("audiobook_settings", { page_buttons_on_down = value }) end
on(nil)
read(1, down())
T.eq(pages(), "2", "on down: the press draws the next page, before the release")
read(2, held(400), held(80), up(600))
T.check(#builds == 0 and chooser.page == 2, "on down: repeats and a late release turn nothing")
read(2, up(10), down(), up(80), down(), up(80))
T.eq(pages(), "4 at the end", "on down: two presses that waited turn two pages, drawn once")
read(4, down(), held(400), held(80), up(80), down(), up(80))
T.check(chooser.page == 6 and builds[#builds].page == 6, "on down: repeats among waiting presses turn nothing")
read(6, down(), up(80), gesture("tap"))
T.check(reached and not reached.waiting and reached.drawn == 7, "on down: a tap after the press finds the page drawn")
on(false)
read(1, down())
T.check(#builds == 0 and chooser.page == 1, "off: nothing before the release")
read(1, up(80))
T.eq(pages(), "2", "off: a tap turns on its release")
read(2, down(), up(900))
T.eq(chooser.page, chooser.page_num, "off: a hold goes to the last page")
T.finish()
