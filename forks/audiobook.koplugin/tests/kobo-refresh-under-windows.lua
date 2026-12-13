-- run-host: {fork} {stock}
-- Sentence and word highlight refreshes leave out the windows open over the
-- page (HighlightManager:_refreshReader). With nothing open the refresh is the
-- same single call as before. A window over part of the changed region: the
-- uncovered rest only, as rectangles stock UIManager will not merge back over
-- the window (it merges queued refreshes that share an edge). Wholly covered:
-- no refresh. The narration player keeps its own rule (it is not a window to
-- clip). Geometry is stock KOReader's.
-- Arguments: the plugin dir and the stock KOReader tree.
local root = assert(arg[1], "pass the plugin dir"):gsub("/?$", "/")
local stock = assert(arg[2], "pass the stock KOReader tree"):gsub("/?$", "/") .. "frontend/"
local noop = function() end
local SW, SH = 1264, 1680

local function quiet() return setmetatable({}, { __index = function() return noop end }) end
local function stockModule(name, modules)
    local chunk = assert(loadfile(stock .. name .. ".lua"))
    setfenv(chunk, setmetatable({ require = function(n)
        if modules[n] ~= nil then return modules[n] end
        return require(n)
    end }, { __index = _G }))
    return chunk()
end
local dbg = quiet()
local Geom = stockModule("ui/geometry", { optmath = stockModule("optmath", { dbg = dbg }), dbg = dbg })

local calls = {}
local UI = { _window_stack = {} }
function UI:setDirty(widget, mode, region, dither)
    calls[#calls + 1] = { widget = widget, mode = mode, region = region, dither = dither }
end
UI.scheduleIn, UI.nextTick, UI.unschedule = noop, noop, noop
package.loaded["ui/uimanager"] = UI
package.loaded["ui/geometry"] = Geom
package.loaded.device = setmetatable({
    screen = { getWidth = function() return SW end, getHeight = function() return SH end, scaleBySize = function(_, n) return n end },
}, { __index = function() return function() return false end end })
package.loaded.logger = quiet()
package.loaded["ffi/blitbuffer"] = {}
package.loaded.audiobook_gettext = function(s) return s end
local HighlightManager = dofile(root .. "highlightmanager.lua")

local reader = { name = "ReaderUI" }
local bar = { name = "bar", dimen = Geom:new{ x = 0, y = 1600, w = SW, h = 80 }, _minimized = false }
local plugin = { media_sync = { playback_bar = bar }, getSetting = function(_, _k, d) return d end }
local function manager()
    local hm = HighlightManager:new{ plugin = plugin }
    hm.ui = { dialog = reader }
    hm.current_style = "background"
    return hm
end
-- A window as KOReader builds a dialog: a screen-sized container whose one
-- child is the dialog's box.
local function dialog(x, y, w, h)
    return { dimen = Geom:new{ x = 0, y = 0, w = SW, h = SH },
        { dimen = Geom:new{ x = x, y = y, w = w, h = h }, {}, {} } }
end
local function sheet(y, h) return { dimen = Geom:new{ x = 0, y = y, w = SW, h = h } } end
local function stack(...)
    local s = { { widget = reader } }
    for _, w in ipairs{ ... } do s[#s + 1] = { widget = w } end
    UI._window_stack = s
end
-- Two lines of a sentence, then the next one below: the union is
-- x 100..1100, y 400..640.
local old = { { x = 100, y = 400, w = 1000, h = 50 }, { x = 100, y = 460, w = 600, h = 50 } }
local new = { { x = 700, y = 460, w = 400, h = 50 }, { x = 100, y = 520, w = 1000, h = 120 } }
local REGION = { x = 100, y = 400, w = 1000, h = 240 }

local function refresh(hm)
    calls = {}
    hm._last_boxes, hm._last_boxes_page = old, 5
    hm._last_focus_dim = 0
    hm:_refreshHighlight(new, 5)
    return calls
end
local function same(r, t) return r.x == t.x and r.y == t.y and r.w == t.w and r.h == t.h end
local function inside(r, t) return r.x >= t.x and r.y >= t.y and r.x + r.w <= t.x + t.w and r.y + r.h <= t.y + t.h end
local function area(r) return r.w * r.h end

local passed = 0
local function case(name, fn) fn(); passed = passed + 1; print("ok    " .. name) end

case("1. nothing open: one refresh of the changed region, as before", function()
    stack(bar)
    local c = refresh(manager())
    assert(#c == 1 and c[1].widget == reader and c[1].mode == "ui" and same(c[1].region, REGION),
        "one ui refresh of the union")
end)

case("2. a window away from the region: unchanged", function()
    stack(sheet(1200, 400), bar)
    local c = refresh(manager())
    assert(#c == 1 and same(c[1].region, REGION), "the sheet does not reach the region")
end)

case("3. a bottom sheet over part of the region: the strip above it", function()
    stack(sheet(500, 1180))
    local c = refresh(manager())
    assert(#c == 1 and c[1].widget == reader and c[1].mode == "ui"
        and same(c[1].region, { x = 100, y = 400, w = 1000, h = 100 }), "only above the sheet")
end)

case("4. a centered dialog inside the region: the rest, in pieces that never merge over it", function()
    local box = { x = 400, y = 450, w = 400, h = 100 }
    stack(dialog(box.x, box.y, box.w, box.h))
    local c = refresh(manager())
    assert(#c == 4, "top, bottom, left and right: " .. #c)
    local total = 0
    local box_geom = Geom:new(box)
    for i, call in ipairs(c) do
        local r = call.region
        assert(call.widget == reader and call.mode == "ui", "the reader, as before")
        assert(inside(r, REGION) and not r:intersectWith(box_geom), "piece " .. i .. " stays off the dialog")
        for j = i + 1, #c do
            assert(not r:openIntersectWith(c[j].region), "pieces " .. i .. " and " .. j .. " would merge")
        end
        total = total + area(r)
    end
    -- Only the 1 px seams beside the dialog are left out.
    local seams = 2 * (REGION.w - box.w)
    assert(total == area(REGION) - area(box) - seams, "covers the rest but the seams: " .. total)
end)

case("5. wholly under a window: no refresh now", function()
    stack(sheet(300, 1380))
    local c = refresh(manager())
    assert(#c == 0, "nothing reaches the screen")
end)

case("6. the focus mask changes under a sheet: the page above it, partial", function()
    stack(sheet(1000, 680))
    local hm = manager()
    hm._focus_dim = 0.5
    calls = {}
    hm._last_boxes, hm._last_boxes_page, hm._last_focus_dim = old, 5, 0
    hm:_refreshHighlight(new, 5)
    assert(#calls == 1 and calls[1].mode == "partial" and same(calls[1].region, { x = 0, y = 0, w = SW, h = 1000 }),
        "the screen above the sheet")
    stack(bar)
    calls = {}
    hm._last_focus_dim = 0
    hm:_refreshHighlight(new, 5)
    assert(#calls == 1 and calls[1].region == nil and calls[1].mode == "partial", "nothing open: the whole screen, as before")
end)

case("7. the narration player is not a window to clip", function()
    bar._minimized = false
    bar.dimen = Geom:new{ x = 0, y = 300, w = SW, h = 1380 }
    stack(bar)
    local c = refresh(manager())
    assert(#c == 1 and same(c[1].region, REGION), "the expanded player does not clip")
    bar.dimen = Geom:new{ x = 0, y = 1600, w = SW, h = 80 }
end)

case("8. the word highlight is clipped the same way", function()
    stack(sheet(470, 1210))
    local hm = manager()
    calls = {}
    hm._last_word_boxes, hm._last_word_boxes_page = { { x = 200, y = 400, w = 80, h = 50 } }, 5
    hm:_refreshWordHighlight({ { x = 300, y = 460, w = 80, h = 50 } }, 5)
    assert(#calls == 1 and calls[1].mode == "ui" and same(calls[1].region, { x = 200, y = 400, w = 180, h = 70 }),
        "the word strip above the sheet")
end)

case("9. a window below the reader (or the reader missing) changes nothing", function()
    UI._window_stack = { { widget = sheet(400, 300) }, { widget = reader } }
    local c = refresh(manager())
    assert(#c == 1 and same(c[1].region, REGION), "only windows above the reader count")
    UI._window_stack = { { widget = sheet(400, 300) } }
    c = refresh(manager())
    assert(#c == 1 and same(c[1].region, REGION), "no reader in the stack: as before")
end)

-- Fern's action sheet: a screen-sized window with no single child that
-- records the box it painted (KoboActionSheet.lua).
local function fernSheet(painted)
    return { dimen = Geom:new{ x = 0, y = 0, w = SW, h = SH }, painted = painted and Geom:new(painted) }
end

case("10. a Fern sheet: the page outside its painted box keeps refreshing", function()
    stack(fernSheet{ x = 0, y = 500, w = SW, h = 1180 }, bar)
    local c = refresh(manager())
    assert(#c == 1 and c[1].widget == reader and c[1].mode == "ui"
        and same(c[1].region, { x = 100, y = 400, w = 1000, h = 100 }), "only above the painted box")
    -- Not painted yet: its box is unknown, so the refresh is the one before.
    stack(fernSheet(nil), bar)
    c = refresh(manager())
    assert(#c == 1 and same(c[1].region, REGION), "an unknown screen-sized window is not a cover")
    -- A popup's painted_bounds counts the same way.
    stack({ dimen = Geom:new{ x = 0, y = 0, w = SW, h = SH }, painted_bounds = Geom:new{ x = 0, y = 300, w = SW, h = 1380 } })
    c = refresh(manager())
    assert(#c == 0, "wholly under the popup's box")
end)

case("11. a screen-sized window covers the page only when it says so", function()
    local full = { dimen = Geom:new{ x = 0, y = 0, w = SW, h = SH }, {}, {} }
    stack(full)
    local c = refresh(manager())
    assert(#c == 1 and same(c[1].region, REGION), "several children, no hint: unknown, refreshed as before")
    full.covers_fullscreen = true
    c = refresh(manager())
    assert(#c == 0, "a full-screen menu (covers_fullscreen): nothing now")
end)

-- Stock InputDialog with its keyboard: self[1] is a full-width CenterContainer
-- as tall as the screen above the keyboard, centering the dialog_frame
-- (inside `movable`); the keyboard is a window of its own at the bottom.
local KB = Geom:new{ x = 0, y = 1180, w = SW, h = 500 }
local function inputDialog(box)
    local frame = { dimen = box and Geom:new(box) }
    local movable = { dimen = box and Geom:new(box), frame }
    return { movable = movable, dialog_frame = frame,
        { dimen = Geom:new{ x = 0, y = 0, w = SW, h = SH - KB.h }, movable } }
end
local keyboard = { dimen = KB }

case("12. an input dialog with the keyboard: the page beside the dialog keeps refreshing", function()
    -- The dialog sits above the changed region; the keyboard is below it.
    local box = { x = 200, y = 100, w = 864, h = 250 }
    stack(inputDialog(box), keyboard, bar)
    local c = refresh(manager())
    assert(#c == 1 and c[1].widget == reader and c[1].mode == "ui" and same(c[1].region, REGION),
        "the whole changed region, not the full-width box above the keyboard: " .. #c)
    -- A dialog over part of the region: the rest, never over the dialog or keyboard.
    box = { x = 200, y = 450, w = 864, h = 300 }
    stack(inputDialog(box), keyboard, bar)
    c = refresh(manager())
    assert(#c > 0, "the page beside the dialog still refreshes")
    for i, call in ipairs(c) do
        local r = call.region
        assert(inside(r, REGION) and not r:intersectWith(Geom:new(box)) and not r:intersectWith(KB),
            "piece " .. i .. " stays off the dialog and the keyboard")
    end
    -- Not painted yet: unknown, so the refresh is the one before 4.1.
    stack(inputDialog(nil), keyboard, bar)
    c = refresh(manager())
    assert(#c == 1 and same(c[1].region, REGION), "an unpainted dialog is not a cover")
    -- A full-screen input dialog: no movable, a screen-sized frame.
    local full = inputDialog{ x = 0, y = 0, w = SW, h = SH }
    full.movable = nil
    stack(full)
    c = refresh(manager())
    assert(#c == 1 and same(c[1].region, REGION), "screen-sized frame without the hint: unknown")
    full.covers_fullscreen = true
    c = refresh(manager())
    assert(#c == 0, "a full-screen input dialog (covers_fullscreen): nothing now")
end)

print(("refresh under windows: %d passed"):format(passed))
