-- pluginloader wraps event handlers before userpatch sees the class.
-- Keep that same sandbox (and any references to it) around the new code.
local M = {}

function M.get(plugin, name)
    local handler = type(plugin) == "table" and plugin[name]
    if type(handler) == "function" then return handler end
    if type(handler) ~= "table" then return end
    local mt = getmetatable(handler)
    if type(mt) == "table" and type(rawget(mt, "__call")) == "function"
            and rawget(handler, "context") == plugin and rawget(handler, "fname") == name
            and type(rawget(handler, "f")) == "function" then
        return handler.f
    end
end

function M.replace(plugin, name, fn)
    if not M.get(plugin, name) then return end
    if type(plugin[name]) == "table" then
        plugin[name].f = fn
    else
        plugin[name] = fn
    end
end

return M
