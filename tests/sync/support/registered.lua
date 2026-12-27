-- What KOReader does with a plugin's instance when a book opens: stock's own ReaderUI:registerModule, which also
-- gives the instance another name. Returns register(ui, class, instance), which returns the instance.
return function(T)
    -- readerui.lua asks for most of KOReader before it defines the function: blanks do for that.
    local blank = {}
    setmetatable(blank, { __index = function() return blank end, __call = function() return blank end })
    local load = assert(loadfile(T.stock() .. "/frontend/apps/reader/readerui.lua"))
    local ReaderUI = setfenv(load, setmetatable({ require = function() return blank end }, { __index = _G }))()
    local register = assert(rawget(ReaderUI, "registerModule"), "stock's ReaderUI has registerModule")
    return function(ui, class, instance)
        register(ui, class.name, instance)
        return instance
    end
end
