-- The cover export plugin saves a separate file. Sleep screen covers use
-- KOReader's own painter and do not need this plugin.
local ok, PluginLoader = pcall(require, "pluginloader")
if not ok or type(PluginLoader) ~= "table" or type(PluginLoader._discover) ~= "function" then return end

-- Filter before the loader reads main.lua or _meta.lua. An absent plugin
-- cannot export covers or appear in Plugin management or Menu search.
local discover = PluginLoader._discover
function PluginLoader:_discover()
    local plugins = discover(self)
    for i = #plugins, 1, -1 do
        if plugins[i].name == "coverimage" then table.remove(plugins, i) end
    end
    return plugins
end
