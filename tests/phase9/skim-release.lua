-- run-host:
-- covers: patches/FernNavigation.lua patches/FernNumber.lua patches/FernWindow.lua
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local H = T.use("navigation")
local k, Nav = H.scene()
G_reader_settings:saveSetting("skim_dialog_position", "top")
local input = k.device.input
input.main_finger_slot, input.tap_interval_override, input.disable_double_tap = 0, false, true
function input:setTimeout() end
function input:clearTimeout() end
local detector = require("device/gesturedetector"):new{ screen = k.screen, input = input }
input.gesture_detector = detector
for _, mirrored in ipairs({ false, true }) do
    for _, right in ipairs({ true, false }) do
        local ui = H.book{ count = 2001, page = 1001, mirrored = mirrored }
        local skim = Nav.skim(ui.gotopage)
        local bar = skim:control("bar")
        local left, width = skim.dimen.x + bar.slide.x, bar.slide.w
        local edge = right and left + width or left
        local near = edge + (right and -7 or 7)
        local y = skim.dimen.y + bar.y + bar.h / 2
        local release
        local function contact(x, up)
            local ev = detector:getContact(0)
            local touch = ev and ev.current_tev or { slot = 0 }
            k.clock = k.clock + 350000
            touch.id, touch.x, touch.y, touch.timev = up and -1 or 0, x, y, k.clock
            for _, gesture in ipairs(detector:feedEvent({touch})) do
                release = gesture
                H.emit(k, gesture)
            end
        end
        contact(left + width / 2)
        contact(near)
        contact(edge)
        contact(edge, true)
        H.eq(release and release.ges, "pan_release", "the slow drag ends in a pan release")
        H.eq(release and release.pos.x, edge, "stock reports the true lift coordinate")
        local expected = right ~= mirrored and 2001 or 1
        print(("Track %d px, right %s, mirrored %s: page %d, wanted %d"):
            format(width, tostring(right), tostring(mirrored), ui.page, expected))
        H.eq(ui.page, expected, "lifting at the edge opens the end page")
        H.eq(ui.jumps, 1, "the drag makes one jump")
        k.ui.reset()
    end
end
local ui = H.book{ count = 2001, page = 1001 }
local skim = Nav.skim(ui.gotopage)
local bar = skim:control("bar")
local edge, y = skim.dimen.x + bar.slide.x, skim.dimen.y + bar.y + bar.h / 2
H.gesture(k, "hold_pan", edge + 7, y)
H.gesture(k, "hold_release", edge, y)
H.eq(ui.page, 1, "a held drag also uses the lift position")
H.eq(ui.jumps, 1, "a held drag makes one jump")
k.ui.reset()

ui = H.book{ count = 2001, page = 1001 }
local browser = Nav.pageBrowser(ui.thumbnail)
bar = browser:control("bar")
edge, y = browser.dimen.x + bar.slide.x, browser.dimen.y + bar.y + bar.h / 2
H.gesture(k, "pan", edge + 7, y)
H.gesture(k, "pan_release", edge, y)
H.check(browser:control("page:1"), "Page browser previews the first page at the edge")
H.eq(ui.jumps, 0, "a preview does not move the book")
H.finish()
