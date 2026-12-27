-- Stand-in for stock's InputText, whose text box the host cannot lay out. It keeps the text and says when the
-- reader changed it, as stock's does: `write(view, id, text)` is the typing.
return function(T)
    -- A search in the text compares lower case letters.
    require("ffi/utf8proc").lowercase = string.lower
    local Geom = require("ui/geometry")
    local Field = {}
    Field.__index = Field
    function Field:new(o)
        o.dimen = Geom:new{ x = 0, y = 0, w = o.width, h = o.height }
        return setmetatable(o, self)
    end
    function Field:getText() return self.text end
    function Field:setText(text) self.text = text end
    function Field:addChars(text)
        self.text = self.text .. text
        self.edit_callback(true)
    end
    function Field:goToEnd() end
    function Field:onShowKeyboard() self.shown = true end
    function Field:onCloseKeyboard() self.shown = false end
    function Field:isKeyboardVisible() return self.shown or false end
    function Field:getKeyboardDimen() return Geom:new{ x = 0, y = 0, w = 0, h = self.shown and 500 or 0 } end
    function Field:onCloseWidget() self.shown = false end
    function Field:getSize() return self.dimen end
    function Field:handleEvent() return false end
    function Field:paintTo() end
    T.module("ui/widget/inputtext", Field)
    return function(view, id, text)
        view.inputs[id].input.text = text
        view.inputs[id].input.edit_callback(true)
    end
end
