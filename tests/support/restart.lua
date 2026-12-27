-- What T.koreader() takes back when it is called again. fern.lua loads this before anything else.
-- Every module loads anew, the tables of Lua's own libraries get their fields back, and require()
-- searches where and how it did. Global names a test adds stay: they are its helpers.
return function()
    -- Stock modules declare C types when they load, and a type cannot be declared twice: skip repeats.
    local ffi = require("ffi")
    local cdef, declared = ffi.cdef, {}
    function ffi.cdef(text, ...)
        if declared[text] then return end
        cdef(text, ...)
        if select("#", ...) == 0 then declared[text] = true end
    end

    local restore, seen = {}, {}
    -- Puts the fields of a table back. inside: also those of the tables in it. keep_new: added ones stay.
    local function remember(object, inside, keep_new)
        if seen[object] then return end
        seen[object] = true
        local fields = {}
        for name, value in pairs(object) do
            fields[name] = value
            if inside and type(value) == "table" then remember(value, true) end
        end
        restore[#restore + 1] = function()
            for name in pairs(object) do -- type(): a color cannot be compared with nil
                if type(fields[name]) == "nil" and not keep_new then object[name] = nil end
            end
            for name, value in pairs(fields) do object[name] = value end
        end
    end
    remember(package.loaded); remember(package.preload); remember(package.loaders); remember(getmetatable(""))
    for _, library in pairs(package.loaded) do
        if type(library) == "table" then remember(library, false, library == _G) end
    end
    local global = getmetatable(_G)

    local stay = {}
    local R = {}
    function R.keeps(object) remember(object, true) end -- a table of the library that a scene may change
    -- For a module that gives C types their methods, which works only once: it stays loaded, and its
    -- fields and those of its tables are put back.
    function R.stays(name)
        if stay[name] then return end
        stay[name] = package.loaded[name]
        remember(stay[name], true)
    end
    function R.restart()
        for _, fn in ipairs(restore) do fn() end
        setmetatable(_G, global)
        for name, module in pairs(stay) do package.loaded[name] = module end
    end
    return R
end
