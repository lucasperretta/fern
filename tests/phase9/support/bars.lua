-- Home with its bars, as for the tests of Home, whose support files ask for each other.
return function(T)
    local home = T.repo .. "/tests/home" .. "/support/"
    T.upvalue(T.use, "own", home)
    return dofile(home .. "bars.lua")(T)
end
