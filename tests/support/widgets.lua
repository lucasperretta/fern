-- The widgets that need fonts or images, as sized boxes: a character is half the font size wide, and
-- text paints as a dark bar. Stock's own buttons, dialogs, menus and title bars load on top of them;
-- typing in a text field does not work.
--   local widgets = T.use("widgets")   after T.koreader(), before the code that needs them
--   widgets.class(fields)              a widget class; extend, new and init work as in stock's Widget
--   widgets.plain(module, …)           new(options) of these modules returns the options themselves, for
--                                      tests that ask which window was shown and not how it looks
--   widgets.Font, .TextWidget, .TextBoxWidget, .IconWidget   the stand-ins, to change one function
return function(T)
    local k = assert(T.k, "call T.koreader() before T.use(\"widgets\")")
    local BB, Geom, Size = require("ffi/blitbuffer"), require("ui/geometry"), require("ui/size")
    local Widget, W = require("ui/widget/widget"), {}

    function W.class(fields) return Widget:extend(fields or {}) end
    function W.plain(...)
        for _, name in ipairs({ ... }) do T.module(name, { new = function(_, options) return options or {} end }) end
    end
    -- A stand-in for stock's widget owner; more: the files and classes stock's one inherits from and it does not.
    local function box(name, owner, class, ...)
        W[owner] = k.strict(class, owner, "frontend/ui/widget/" .. name .. ".lua", owner, ...)
        return T.module("ui/widget/" .. name, W[owner])
    end
    -- The largest font size whose scaled size still fits.
    local function unscale(pixels)
        local size = 1
        while k.screen:scaleBySize(size + 1) <= pixels do size = size + 1 end
        return size
    end
    local function characters(text) return select(2, tostring(text or ""):gsub("[^\128-\191]", "")) end

    -- Font names and sizes are stock's own tables, read from its source.
    local file = assert(io.open(T.stock() .. "/frontend/ui/font.lua")); local source = file:read("*a"); file:close()
    local function stockTable(name) return assert(loadstring("return " .. source:match("\n    " .. name .. " = (%b{})")))() end
    W.Font = T.module("ui/font", k.strict({ fontmap = stockTable("fontmap"), sizemap = stockTable("sizemap"), faces = {} },
        "font", "frontend/ui/font.lua", "Font"))
    function W.Font:getFace(font, size)
        font = font or self.fontmap.cfont
        size = size or self.sizemap[font]
        return { orig_font = font, realname = self.fontmap[font] or font, orig_size = size, size = k.screen:scaleBySize(size) }
    end
    T.module("ui/rendertext", k.strict({}, "text renderer", "frontend/ui/rendertext.lua", "RenderText"))
    T.module("ui/renderimage", k.strict({}, "image renderer", "frontend/ui/renderimage.lua", "RenderImage"))

    local Text = box("textwidget", "TextWidget", W.class{ fgcolor = BB.COLOR_BLACK, padding = Size.padding.small })
    function Text:getSize()
        local width = math.ceil(characters(self.text) * self.face.size / 2)
        self.truncated = self.max_width and width > self.max_width
        return Geom:new{ w = self.truncated and self.max_width or width,
            h = self.forced_height or math.ceil(self.face.size * 1.36) + 2 * self.padding }
    end
    function Text:getFontSizeToFitHeight(_font, height, padding)
        return unscale((height - 2 * (padding or self.padding)) / 1.36)
    end
    function Text:getWidth() return self:getSize().w end
    function Text:isTruncated() self:getSize(); return self.truncated end
    function Text:getBaseline() return self.forced_baseline or math.ceil(self.face.size * 1.07) + self.padding end
    function Text:setText(text) self.text = text end
    function Text:setMaxWidth(width) self.max_width = width end
    function Text:paintTo(bb, x, y)
        local size = self:getSize()
        bb:paintRect(x, y + math.floor(size.h * 0.3), size.w, math.floor(size.h * 0.4), self.fgcolor)
    end
    function Text:free() end
    Text.onCloseWidget = Text.free

    local Box = box("textboxwidget", "TextBoxWidget", require("ui/widget/container/inputcontainer"):extend{
        text = "", fgcolor = BB.COLOR_BLACK, bgcolor = BB.COLOR_WHITE, width = k.screen:scaleBySize(400) })
    function Box:init()
        self.line_height_px = math.floor((1 + self.line_height) * self.face.size + 0.5)
        self.lines = 0
        for line in (self.text .. "\n"):gmatch("(.-)\n") do
            self.lines = self.lines + math.max(1, math.ceil(characters(line) * self.face.size / 2 / self.width))
        end
        self.shown_lines = self.height and math.max(1, math.floor(self.height / self.line_height_px)) or self.lines
        if self.height_adjust then self.shown_lines = math.min(self.lines, self.shown_lines) end -- as stock's: no empty lines
    end
    function Box:getSize()
        return Geom:new{ w = self.width, h = self.height and not self.height_adjust and self.height or self.shown_lines * self.line_height_px }
    end
    function Box:getFontSizeToFitHeight(height, lines, line_height)
        return unscale(height / (lines or 1) / (1 + (line_height or self.line_height)))
    end
    function Box:getVisibleHeightRatios() return 0, math.min(1, self.shown_lines / self.lines) end
    function Box:getLineHeight() return self.line_height_px end
    function Box:getTextHeight() return self.lines * self.line_height_px end
    function Box:getAllLineCount() return self.lines end
    function Box:getVisLineCount() return self.shown_lines end
    function Box:getBaseline() return math.ceil(self.face.size * 1.07) end
    function Box:setText(text) self.text = text; self:init() end
    function Box:paintTo(bb, x, y)
        for line = 0, math.min(self.lines, self.shown_lines) - 1 do
            bb:paintRect(x, y + line * self.line_height_px + math.floor(self.line_height_px * 0.3), self.width,
                math.floor(self.line_height_px * 0.4), self.fgcolor)
        end
    end
    Box.free, Box.onCloseWidget = Text.free, Text.free

    local icon_size = k.screen:scaleBySize(G_defaults:readSetting("DGENERIC_ICON_SIZE"))
    local Icon = box("iconwidget", "IconWidget", W.class{ icon = "notice-warning", width = icon_size, height = icon_size },
        "frontend/ui/widget/imagewidget.lua", "ImageWidget")
    function Icon:init() end
    function Icon:getSize() return Geom:new{ w = self.width, h = self.height } end
    function Icon:paintTo(bb, x, y)
        local inset = math.floor(self.width / 8)
        bb:paintRect(x + inset, y + inset, self.width - 2 * inset, self.height - 2 * inset, BB.COLOR_BLACK)
    end
    Icon.free, Icon.onCloseWidget = Text.free, Text.free
    return W
end
