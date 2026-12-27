-- run-host:
-- covers: patches/koreader-v2026.07.1-daytime-narration.patch
-- scans: patches/koreader-v2026.07.1-*.patch
-- tier: everyday
-- The narration refresh in KOReader's UI manager: a partial refresh whose region is marked for it goes out as an update
-- of the pixels that differ with the waveform it names, once, after the update before it ended and only when it stands
-- alone. A part of the change can go first with a waveform of its own. Everything else keeps the waveform it asked for,
-- and the screen's own come back after it. The UI manager is the built one, the requests reach the panel of
-- tests/support/screen.lua.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local eq = T.eq
local built = T.use("build")("koreader", { "frontend/ui/uimanager.lua" })

-- One repaint. requests: { mode, x, marked = what the region's check answers, dither, first = the part that goes first }.
local function scene(settings)
    local k = T.koreader{ settings = settings }
    package.loaded["ui/uimanager"] = nil
    local UIManager = dofile(built .. "/frontend/ui/uimanager.lua")
    package.loaded["ui/uimanager"] = UIManager
    UIManager.FULL_REFRESH_COUNT = 0 -- no flash after a few pages, but in the last case
    k.screen.waveform_ui = 257 -- AUTO, as stock sets it at start
    k.screen.waveform_fast = 1 -- DU
    local s_fail = settings and settings.fail
    function k.screen:refreshWaitForLastImp() table.insert(k.screen_refreshes, { mode = "wait" }) end
    local send = k.screen.refreshUIImp
    function k.screen:refreshUIImp(...)
        send(self, ...)
        local sent = k.screen_refreshes[#k.screen_refreshes]
        sent.waveform = self.waveform_ui
        sent.fast = rawget(self, "waveform_fast")
        if s_fail then error("the screen refuses") end
    end
    local Geom = require("ui/geometry")
    local painted = 0
    local page = { dimen = Geom:new{ x = 0, y = 0, w = 1264, h = 1680 }, paintTo = function() painted = painted + 1 end, handleEvent = function() end }
    UIManager:show(page)
    UIManager:forceRePaint()
    local s = { asked = 0, screen = k.screen, paints = function() return painted end }
    function s.repaint(requests)
        k.screen_refreshes = {}
        for _, request in ipairs(requests) do
            local region = request.whole ~= true and Geom:new{ x = request.x or 0, y = 100, w = 50, h = 20 } or nil
            if request.marked ~= nil then
                UIManager:refreshChangedPixels(region, function()
                    s.asked = s.asked + 1
                    if request.marked == "error" then error("a check that fails") end
                    return request.marked
                end, 3, request.first or function() end)
            end
            s.region = region
            UIManager:setDirty(page, function() return request[1], region, request.dither end)
        end
        UIManager:forceRePaint()
        local modes = {}
        for i, refresh in ipairs(k.screen_refreshes) do
            modes[i] = refresh.x and refresh.mode .. "@" .. refresh.x or refresh.mode
        end
        s.sent = k.screen_refreshes
        return table.concat(modes, " ")
    end
    function s.again() -- the same region once more
        k.screen_refreshes = {}
        UIManager:setDirty(page, function() return "partial", s.region end)
        UIManager:forceRePaint()
        return k.screen_refreshes[1].mode
    end
    return s
end

local s = scene()
eq(s.repaint{ { "partial" } }, "Partial@0", "a partial refresh stays one")
eq(s.repaint{ { "partial", marked = true } }, "wait UI@0", "a marked one goes out once, after the update before it")
eq(s.sent[2].waveform, 3, "with the waveform it names")
eq(s.sent[2].x .. " " .. s.sent[2].y .. " " .. s.sent[2].w .. " " .. s.sent[2].h, "0 100 50 20", "and its own area")
eq(s.screen.waveform_ui .. " " .. s.screen.waveform_fast, "257 1", "then the screen's own waveforms are back")
eq(s.asked, 1, "its check is asked once")
eq(s.again(), "Partial", "and the mark is gone afterwards")
eq(s.asked, 1, "so the check is not asked again")
eq(s.repaint{ { "partial", marked = false } }, "Partial@0", "a check that says no keeps the partial refresh")

-- Only a partial refresh is replaced.
for mode, name in pairs{ full = "Full", flashui = "FlashUI", flashpartial = "FlashPartial", ui = "UI", fast = "Fast", a2 = "A2" } do
    s = scene()
    eq(s.repaint{ { mode, marked = true } }, name .. "@0", "a " .. mode .. " refresh stays one")
    eq(s.asked, 0, "and its check is not asked: " .. mode)
    eq(s.region.changed_pixels, nil, "its mark is gone too: " .. mode)
end

-- Not when something else is refreshed with it.
s = scene()
eq(s.repaint{ { "partial", marked = true }, { "partial", x = 500 } }, "Partial@0 Partial@500", "two refreshes keep their waveform")
eq(s.repaint{ { "partial" }, { "partial", x = 500, marked = true } }, "Partial@0 Partial@500", "in either order")
eq(s.region.changed_pixels, nil, "and the mark is gone")
eq(s.repaint{ { "partial", marked = true }, { "partial", x = 500, marked = true } }, "Partial@0 Partial@500", "two marked ones too")
eq(s.repaint{ { "partial", marked = true }, { "partial", x = 20 } }, "Partial@0", "a refresh merged with another keeps it")
eq(s.repaint{ { "partial", marked = true, dither = true } }, "Partial@0", "a dithered refresh keeps it")
eq(s.asked, 0, "and none of them asks the check")

-- An error on the way to the driver.
s = scene{ fail = true }
eq(s.repaint{ { "partial", marked = true } }, "wait UI@0 Partial@0", "an error: the partial refresh of the same area")
eq(s.screen.waveform_ui, 257, "and the screen's own waveform is back")
eq(s.screen.waveform_fast, 1, "with the fast one")

-- A part of the change that goes first.
s = scene()
local steps = {}
local function part(finish)
    return function()
        steps[1] = "first"
        return require("ui/geometry"):new{ x = 300, y = 90, w = 40, h = 40 }, 1, finish or function() steps[2] = "finish" end
    end
end
eq(s.repaint{ { "partial", marked = true, first = part() } }, "wait UI@300 UI@0", "the first part, then the whole area, with no wait between")
eq(s.sent[2].waveform .. " " .. s.sent[3].waveform, "1 3", "each with its waveform")
eq(s.sent[2].fast, nil, "the framebuffer code waits until the driver has read the first part")
eq(table.concat(steps, " "), "first finish", "before the rest is put back")
eq(s.screen.waveform_fast, 1, "the screen's own fast waveform is back")
eq(s.repaint{ { "partial", marked = true, first = function() error("a first part that fails") end } }, "wait Partial@0",
    "a first part that fails: the partial refresh")
local paints = s.paints()
eq(s.repaint{ { "partial", marked = true, first = part(function() error("the rest stays away") end) } }, "wait UI@300 Partial@0",
    "the rest is not put back: the partial refresh")
eq(s.paints() - paints, 2, "after one more paint, which brings it back")

-- A check that fails is a no.
eq(s.repaint{ { "partial", marked = "error" } }, "Partial@0", "a check that fails keeps the partial refresh")

-- A regular full refresh of the reader comes when it is due.
s = scene()
local UIManager = require("ui/uimanager")
UIManager.FULL_REFRESH_COUNT, UIManager.refresh_count = 6, 4
eq(s.repaint{ { "partial", marked = true } }, "FlashUI@0", "the refresh that is due after a few pages still flashes")
T.finish()
