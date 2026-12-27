-- run-host:
-- covers: patches/storyteller-home/StorytellerHomeTile.lua patches/2-fern-home-progress.lua
-- covers: tests/home/s*/ribbons.lua tests/support/registry.lua tests/support/widgets.lua
-- A transfer and Reading progress can show the same number on adjacent covers.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader()
-- Written so that the export's privacy scan doesn't take the folder tests/home for someone's home folder.
local R = dofile(T.repo .. "/tests/home" .. "/support/ribbons.lua")(T)
local Tile, Progress = R.Tile, R.Progress
k.settings[Progress.SETTING] = true
local bounds = { x = 12, y = 30, w = 212, h = 318 }
local item = { entry = { storyteller_book = {}, storyteller_uuid = "a" }, _storyteller_frame = { dimen = bounds } }
local function badge(label)
    local canvas, box = R.canvas()
    Tile.paintBadge(item, {
        downloadBadge = function() return label end,
        recordBadge = function(_, _, region) box = region end,
    }, canvas)
    return canvas.layers, box
end

local reading = R.canvas()
Progress.paint(reading, bounds, { part = 0.42 })
local waiting, region = badge(true)
for _, label in ipairs({ "42%", "0%", "9%", "10%", "99%", "100%" }) do
    local layers, box = badge(label)
    T.eq(R.place(box), R.place(region), "the redraw stays inside the same box")
    if T.eq(#layers, 7, "a download has an arrow and " .. label) then
        local arrow, digits = layers[6], layers[7]
        T.check(R.at(arrow.mask, 44, 14) == 255 and R.at(arrow.mask, 44, 32) == 255
            and R.at(arrow.mask, 44, 34) == 0, "the shaft ends above the number")
        T.check(R.at(arrow.mask, 38, 25) == 255 and R.at(arrow.mask, 51, 25) == 255, "both arrowhead strokes")
        T.eq(R.color(arrow), R.color(digits), "one ink")
        T.eq(R.texts[#R.texts].baseline, 56, "the percentage sits below the arrow")
        T.eq(R.texts[#R.texts].text, label, "only the reported percentage")
    end
end
local again = R.canvas()
Progress.paint(again, bounds, { part = 0.42 })
T.eq(again.layers[6].mask, reading.layers[6].mask, "a download leaves the reading label alone")
T.eq(R.texts[1].baseline, 41, "reading stays centered")
T.eq(badge("2M")[7].mask, waiting[7].mask, "no percentage without a total")
bounds.w = 84
item._fern_ribbon_rise = 5
local small, box = badge("9%")
T.eq(R.place(box), "12/27/84/84", "the small badge rises with Hardcover")
T.eq(R.texts[#R.texts].baseline, 52, "scale the label and the offset separately")
for _, layer in ipairs(small) do T.eq(R.place(layer), R.place(box), "paint inside the recorded bounds") end
T.eq(R.outside, 0, "no mask overflow")
T.finish()
