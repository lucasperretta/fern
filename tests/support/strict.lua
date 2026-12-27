-- Stand-ins that know what stock has: strict(stand_in, label, file, owners [, file, owners …] [, at_start]).
-- A name the stand-in lacks is looked up in stock's source, in the tables named by the owners (a later
-- owner extends the ones before it; the most specific file first):
--   a function          fails the test: T.gap
--   a field             its value when that is written out (true, 5, "left"), else fails the test
--   yes or no           a capability: a function that answers so
--   nil, or not there   nil, as on the Kobo
-- Names count when stock writes them in the table itself, as function Owner:name() or as Owner.name =.
-- at_start: names stock gives a value only when it starts, each with the line that does it: these fail the test.
-- A stand-in that extends a class keeps the class, for the names stock's own table leaves to it: the class's
-- function in place of one stock overrides would be another behavior, without a word.
return function(T)
    local known, open = {}, io.open
    local function stockNames(file, owners)
        local key = file .. owners
        if known[key] then return known[key] end
        local input = assert(open(T.stock() .. "/" .. file)); local source = "\n" .. input:read("*a"); input:close()
        local names = {}
        known[key] = names
        for owner in owners:gmatch("%S+") do
            local fields = assert(source:match("\nlocal " .. owner .. " = [^\n{]*(%b{})"), file .. " has no table " .. owner)
            for name, value in fields:gmatch("\n    ([%a_][%w_]*) = ([^\n]*)") do
                value = value:gsub("%s*%-%-.*$", ""):gsub(",?%s*$", "")
                local text = value:match('^"([^"\\]*)"$')
                if value == "yes" or value == "no" then names[name] = { answer = function() return value == "yes" end }
                elseif value == "true" or value == "false" then names[name] = { answer = value == "true" }
                elseif text or tonumber(value) then names[name] = { answer = text or tonumber(value) }
                else names[name] = value ~= "nil" and {} or nil end
            end
            for name in source:gmatch("%f[%w]function " .. owner .. "[.:]([%w_]+)") do names[name] = {} end
            for name in source:gmatch("\n" .. owner .. "%.([%w_]+) *=") do names[name] = {} end
        end
        return names
    end
    return function(stand_in, label, ...)
        local defined, class = { ... }, getmetatable(stand_in)
        local at_start = type(defined[#defined]) == "table" and table.remove(defined) or {}
        return setmetatable(stand_in, { __index = function(_, name)
            if at_start[name] then
                T.gap(("the %s stand-in has no %s, stock sets one at start (%s)"):format(label, name, at_start[name]))
            end
            for i = 1, #defined, 2 do
                local found = stockNames(defined[i], defined[i + 1])[name]
                if found and found.answer ~= nil then return found.answer end
                if found then T.gap(("the %s stand-in has no %s, stock has one"):format(label, tostring(name))) end
            end
            return class and class[name]
        end })
    end
end
