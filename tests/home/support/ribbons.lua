-- The ribbons on Home covers, layer by layer: the canvas keeps every mask blitted on it with its color, and
-- text has no font, only a place. Ask for it after T.koreader().
--   R.canvas()            something to paint on; its layers: { mask, x, y, w, h, color }
--   R.at(mask, x, y)      how much a mask covers there, 0 to 255
--   R.color(layer)        "#rrggbb", or the gray level on a grayscale screen
--   R.place(box)          "x/y/w/h"
--   R.texts               { text, x, baseline, bold, adjusted }, every line drawn; R.advance(text, face)  its width
--   R.built               masks made so far; R.outside  pixels written outside a mask, where stock writes past its memory
--   R.Tile, R.Progress    the two modules that paint ribbons, StorytellerHomeTile.lua and Reading progress;
--                         R.Progress loads its patch when first asked for
return function(T)
    local k = assert(T.k, 'call T.koreader() before T.use("ribbons")')
    local BB = require("ffi/blitbuffer")
    local R = { texts = {}, built = 0, outside = 0 }
    local new = BB.new
    function BB.new(w, h, ...)
        R.built = R.built + 1
        local real = new(w, h, ...)
        local mask = setmetatable({}, { __index = function(self, name)
            local function call(_, ...) return real[name](real, ...) end
            rawset(self, name, call)
            return call
        end })
        function mask.setPixel(_, x, y, color)
            if x < 0 or y < 0 or x >= w or y >= h then R.outside = R.outside + 1 else real:setPixel(x, y, color) end
        end
        return mask
    end
    T.atexit(function() BB.new = new end)

    local widgets = T.use("widgets")
    widgets.Font.getAdjustedFace = function(_, face, bold) return setmetatable({ adjusted = true }, { __index = face }), bold end
    function R.advance(text) return 8 * #text end
    local text = require("ui/rendertext")
    text.sizeUtf8Text = function(_, _, _, face, line) return { x = R.advance(line, face) } end
    text.renderUtf8Text = function(_, mask, x, baseline, face, line, _, bold)
        R.texts[#R.texts + 1] = { text = line, x = x, baseline = baseline, bold = bold, adjusted = face.adjusted }
        for column = x, x + 8 * #line - 1 do
            if column < mask:getWidth() then mask:setPixel(column, baseline - 1, BB.Color8(255)) end
        end
    end

    function R.canvas()
        local canvas = { layers = {} }
        local function blit(_, mask, x, y, _, _, w, h, color)
            canvas.layers[#canvas.layers + 1] = { mask = mask, x = x, y = y, w = w, h = h, color = color }
        end
        canvas.colorblitFromRGB32, canvas.colorblitFrom = blit, blit
        return canvas
    end
    function R.at(mask, x, y) return mask:getPixel(x, y).a end
    function R.color(layer)
        if not k.screen:isColorEnabled() then return layer.color.a end
        return ("#%02x%02x%02x"):format(layer.color.r, layer.color.g, layer.color.b)
    end
    function R.place(box) return ("%d/%d/%d/%d"):format(box.x, box.y, box.w, box.h) end

    R.Tile = dofile(T.repo .. "/patches/storyteller-home/StorytellerHomeTile.lua")
    return setmetatable(R, { __index = function(_, name)
        if name ~= "Progress" then return nil end
        T.use("registry")
        rawset(R, "Progress", T.patch("2-fern-home-progress"))
        return rawget(R, "Progress")
    end })
end
