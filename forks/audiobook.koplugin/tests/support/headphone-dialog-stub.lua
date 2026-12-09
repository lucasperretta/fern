-- Headless stand-in for headphonedialog.lua in host tests: no KOReader widgets.
-- It records the controller state and keeps the stock Menu surface
-- (item_table / onMenuSelect) that older fixtures use to pick a row.
return function(UI, log)
    local Stub = {}
    function Stub:new(o)
        o.renders = 0
        o.update = function(self)
            self.renders = self.renders + 1
            if log then log(self.picker.state) end
        end
        o.dismiss = function(self)
            if self.closed then return end
            self.closed = true
            UI:close(self)
        end
        o.onMenuSelect = function(self, item) return self.picker:onMenuSelect(item) end
        return o
    end
    return Stub
end
