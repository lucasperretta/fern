local patch = assert(arg[1], "pass the page-button patch path")
local function equal(actual, expected)
    assert(actual == expected, ("expected %s, got %s"):format(tostring(expected), tostring(actual)))
end

local normal = {}
local windows, scheduled = {}, {}
local ui = {}
function ui:topdown_widgets_iter()
    local i = #windows + 1
    return function() i = i - 1; return windows[i] end
end
function ui:handleInputEvent(event)
    normal[#normal+1] = event.handler .. ":" .. event.args[1].key
end
function ui:scheduleIn(_, callback) scheduled[callback] = true end
function ui:unschedule(callback) scheduled[callback] = nil end
local function runDueTimers()
    for callback in pairs(scheduled) do
        scheduled[callback] = nil
        callback()
    end
end

local rotation, inverse = 0, false
local device = {
    model = "Kobo_monza", isKobo = function() return true end,
    screen = { getRotationMode = function() return rotation end },
    input = {},
}
function device.input:handleKeyBoardEv(event)
    local forward = (event.code == 194) ~= inverse
    local direction = forward and "RPgFwd" or "RPgBack"
    return { handler = event.handler, args = {{ key = direction, modifiers = event.modifiers or {} }} }
end
package.loaded["ui/uimanager"] = ui
package.loaded.device = device
package.loaded["ui/event"] = { new = function(_, name) return { handler = "on"..name } end }
package.loaded["apps/filemanager/filemanagerutil"] = { getHomeFolder = function() return "/Books/" end }
package.loaded.logger = { info = function() end }
dofile(patch)

local chooser = { name = "filemanager", path = "/Books", page = 3, page_num = 7 }
local home = { file_chooser = chooser }
chooser.ui = home
function chooser:onFirstPage() self.page = 1 end
function chooser:onLastPage() self.page = self.page_num end

local reader = { name = "ReaderUI", document = {} }
function reader:handleEvent(event) self.endpoint = event.handler end

local function emit(code, name, modifiers, time)
    local event = device.input:handleKeyBoardEv{ code = code, handler = "on"..name, modifiers = modifiers, time = time }
    if event then ui:handleInputEvent(event) end
end
local function press(code, modifiers)
    emit(code, "KeyPress", modifiers, { sec = 123, usec = 100000 })
end
local function release(code, duration_us)
    local us = 100000 + duration_us
    emit(code, "KeyRelease", nil, { sec = 123 + math.floor(us / 1000000), usec = us % 1000000 })
end

-- A quick tap with a delayed dispatch, including an unexpected repeat, must turn one page.
windows = { home }
press(194)
equal(#normal, 0)
emit(194, "KeyRepeat")
equal(#normal, 0)
runDueTimers()
release(194, 80000)
equal(chooser.page, 3)
equal(#normal, 2)
equal(normal[1], "onKeyPress:RPgFwd")
equal(normal[2], "onKeyRelease:RPgFwd")

-- Holds jump once on release, including across the seconds boundary.
press(194); equal(chooser.page, 3)
emit(194, "KeyRepeat"); release(194, 550000); equal(chooser.page, 7)
press(193); release(193, 1200000); equal(chooser.page, 1)
equal(#normal, 2)

-- Logical direction is preserved even when buttons are inverted.
inverse = true
press(193); release(193, 600000); equal(chooser.page, 7)
inverse = false

-- Open book with the compact audiobook overlay still jumps via stock reader actions.
local compact = { _plugin_chrome = true, _minimized = true, ui_widget = reader }
windows = { reader, compact, { toast = true } }
press(194); release(194, 600000); equal(reader.endpoint, "onGoToEnd")
press(193); release(193, 600000); equal(reader.endpoint, "onGoToBeginning")
equal(#normal, 2)

-- Modifiers, subfolders, and dialogs retain stock behavior.
press(194, { Shift = true }); equal(#normal, 3)
windows = { reader, { name = "dialog" }, compact }
press(194); equal(#normal, 4)
windows = { home }; chooser.path = "/Books/Subfolder"
press(193); equal(#normal, 5)
chooser.path = "/Books"

-- Ignore a release after the view or rotation changes.
chooser.page = 3
press(194); windows = { home, { name = "dialog" } }; release(194, 600000)
equal(chooser.page, 3); equal(#normal, 5)
windows = { home }
press(194); rotation = 1; inverse = true; release(194, 100000)
equal(#normal, 5)
rotation, inverse = 0, false
press(194); windows = { reader }; release(194, 600000)
equal(reader.endpoint, "onGoToBeginning"); equal(#normal, 5)

-- An event without timing can still turn a page but cannot trigger a jump.
windows = { home }
emit(194, "KeyPress"); emit(194, "KeyRelease")
equal(chooser.page, 3); equal(#normal, 7)

print("OK: delayed taps, physical hold times, reader and Home jumps, compact player, dialog and rotation guards")
