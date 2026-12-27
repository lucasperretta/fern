-- run-host:
-- covers: forks/audiobook.koplugin/*.lua patches/FernHardcover.lua
-- tier: read-along
-- The cover on the listening lock screen (lockscreen.lua's LockWindow): with Hardcover the shared painter
-- (FernHardcover.lua) binds wide and narrow artwork in either orientation, without it the cover has a plain
-- square border, and each cover buffer lives as long as it is needed and is freed once.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, L = T.check, T.use("lock-screen")()
local Screen, BB, LockScreen = L.Screen, L.BB, L.LockScreen

-- The shared Hardcover painter fits wide and narrow artwork in either orientation.
local dataStorage = package.loaded.datastorage
local readSetting = G_reader_settings.readSetting
function G_reader_settings.readSetting(self, key, ...)
    check(not key:match("^library_grid_radius"), "the cover face has square corners independently of Home")
    return readSetting(self, key, ...)
end
local renderImage = package.loaded["ui/renderimage"]
local originalScale = renderImage.scaleBlitBuffer
local function coverBuffer(w, h)
    return {
        frees = 0,
        getWidth = function(self) assert(self.frees == 0); return w end,
        getHeight = function(self) assert(self.frees == 0); return h end,
        free = function(self) self.frees = self.frees + 1 end,
    }
end
local barStub = { getTallBar = function() return { getSize = function() return { h = 416 } end } end }
local standalonePatches = dataStorage.getPatchesDir
dataStorage.getPatchesDir = function() return T.repo .. "/patches" end
for _, dimensions in ipairs{ { 1264, 1680 }, { 1680, 1264 } } do
    L.W, L.H = unpack(dimensions)
    for _, size in ipairs{ { 930, 600 }, { 440, 1000 } } do
        local cw, ch = unpack(size)
        local window = LockScreen.LockWindow.new{ player = barStub, cover_bb = coverBuffer(cw, ch) }
        local box, r = window.cover_box, window.cover_rect
        check(r.dx > 0 and r.dy > 0 and r.edge == 0, "the shared Hardcover painter supplies the binding")
        local left = r.x - box.x
        local right = box.x + box.w - (r.x + r.w + r.dx)
        check(left >= 0 and right >= 0 and math.abs(left - right) <= 1, "the full binding is centered")
        check(r.y - r.dy == box.y and r.y + r.h <= box.y + box.h, "the binding fits above the bottom player")
        check(math.abs(r.w - r.h * cw / ch) <= 1, "the artwork keeps its aspect ratio")
        for _, night in ipairs{ false, true } do
            Screen.night_mode = night
            local bb = L.canvas()
            window:paintTo(bb, 0, 0)
            local back, face, front
            for i, call in ipairs(bb.calls) do
                if call[1] == "paintRectRGB32" and call[2] == r.x + r.w and not back then
                    back = i
                    check(call[6] == (night and BB.COLOR_WHITE or BB.COLOR_BLACK), "the board follows Night mode")
                elseif call[1] == "blitFrom" and call[2] == window._scaled then
                    face = i
                elseif call[1] == (night and "lightenRect" or "darkenRect")
                        and call[2] == r.x and call[3] == r.y then
                    front = i
                end
            end
            check(back and face and front and back < face and face < front, "paint the binding around the cover face")
        end
        window:free()
    end
end
L.W, L.H = 1264, 1680
Screen.night_mode = false
L.S.k.settings.library_hardcover = false
local flat = LockScreen.LockWindow.new{ player = barStub, cover_bb = coverBuffer(600, 900) }
T.eq(L.coverCorner(flat), 0, "the plain cover border is painted, with square corners")
flat:free()
L.S.k.settings.library_hardcover = nil
dataStorage.getPatchesDir = standalonePatches

-- KOReader can lend back the source in portrait and allocate a new buffer in landscape.
local source = coverBuffer(691, 1036)
local allocated
renderImage.scaleBlitBuffer = function(_, input, w, h, free_orig)
    check(free_orig == false and input.frees == 0, "the scaler borrows a live source buffer")
    if input:getWidth() == w and input:getHeight() == h then return input end
    allocated = coverBuffer(w, h)
    return allocated
end
local window = LockScreen.LockWindow.new{ player = barStub, cover_bb = source }
check(window._scaled == source, "a matching source is reused")
L.W, L.H = 1680, 1264
window:layout()
check(source.frees == 0 and window._scaled == allocated and allocated.frees == 0,
    "rotating retains the source and takes ownership of the resized copy")
L.W, L.H = 1264, 1680
window:layout()
check(source.frees == 0 and window._scaled == source and allocated.frees == 1, "relayout releases the resized copy")
renderImage.scaleBlitBuffer = function() error("scaling unavailable") end
window:layout()
check(not window._scaled and not window.cover_rect and source.frees == 0, "failed scaling leaves a live source")
renderImage.scaleBlitBuffer = originalScale
window:free()
window:free()
check(source.frees == 1 and allocated.frees == 1, "each cover buffer is freed once")

T.finish()
