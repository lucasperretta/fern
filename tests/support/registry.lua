-- The registry user patches use to change a plugin (stock's userpatch module), open to any plugin.
--   local plugins = T.use("registry")      after T.koreader(), before the patch loads
--   plugins.run("coverbrowser", plugin)    runs what was registered for that plugin, in order, as
--                                          stock does when it makes one; nothing registered is an error
--   plugins.functions.coverbrowser         the list of functions; plugins.names in order of registration
return function(T)
    local R = { functions = {}, names = {} }
    local lfs = package.loaded["libs/libkoreader-lfs"]
    assert(lfs and package.loaded.datastorage, "call T.koreader() before T.use(\"registry\")")
    local currentdir = lfs.currentdir
    lfs.currentdir = function() return "/koreader" end
    local userpatch = require("userpatch")
    lfs.currentdir = currentdir
    -- Some Home tests also load real stock plugins. Leave those to userpatch.
    local register = userpatch.registerPatchPluginFunc
    function userpatch.registerPatchPluginFunc(name, fn)
        if R.stock and R.stock[name] then return register(name, fn) end
        if not R.functions[name] then
            R.functions[name] = {}
            R.names[#R.names + 1] = name
        end
        table.insert(R.functions[name], fn)
    end
    function R.run(name, plugin)
        for _, fn in ipairs(R.functions[name] or error("no patch registered a function for the plugin " .. name, 2)) do fn(plugin) end
        return plugin
    end
    return R
end
