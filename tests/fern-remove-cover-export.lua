-- run-host: {patches} {stock}
local patches, stock = assert(arg[1]), assert(arg[2])
local noop = function() end
package.loaded.gettext = function(s) return s end
package.loaded.dbg = {}
package.loaded.logger = {info = noop, dbg = noop, warn = noop}
package.loaded["ffi/util"] = {}
package.loaded["ui/uimanager"] = {}
package.loaded["ui/widget/buttondialog"] = {}
package.loaded["ui/widget/confirmbox"] = {}
package.loaded["ui/widget/infomessage"] = {}
package.loaded["libs/libkoreader-lfs"] = {
    dir = function()
        return coroutine.wrap(function()
            for _, entry in ipairs({"coverbrowser.koplugin", "coverimage.koplugin", "statistics.koplugin"}) do
                coroutine.yield(entry)
            end
        end)
    end,
    attributes = function() return "directory" end,
}

local plugins = {
    coverbrowser = {fullname = "Cover browser", description = "Browse book covers"},
    coverimage = dofile(stock .. "/plugins/coverimage.koplugin/_meta.lua"),
    statistics = {fullname = "Statistics", description = "Track reading statistics"},
}

local function startup(previously_disabled, patched)
    local config = {plugins_disabled = {statistics = true, coverimage = previously_disabled}, extra_plugin_paths = {}}
    G_reader_settings = {
        readSetting = function(_, key, default) return config[key] or default end,
        isTrue = function(_, key) return config[key] == true end,
        saveSetting = function() error("Filtering discovery must not write settings") end,
    }
    local reads = {}
    local loader_env = setmetatable({
        dofile = function(path)
            local name, file = path:match("/(.-)%.koplugin/(.+)$")
            reads[name .. "/" .. file] = true
            local plugin = plugins[name]
            return {fullname = plugin.fullname, description = plugin.description}
        end,
    }, {__index = _G})
    local loader = setfenv(assert(loadfile(stock .. "/frontend/pluginloader.lua")), loader_env)()
    package.loaded.pluginloader = loader
    if patched then dofile(patches .. "/2-fern-remove-cover-export.lua") end

    local enabled, disabled = loader:loadPlugins()
    assert(enabled[1].name == "coverbrowser")
    assert(disabled[#disabled].name == "statistics")
    local builtins = loader:genPluginManagerSubItem()[1].sub_item_table
    if patched then
        assert(#enabled == 1 and #disabled == 1)
        assert(#builtins == 2 and builtins[1].text == "Cover browser" and builtins[2].text == "Statistics")
        assert(not reads["coverimage/main.lua"] and not reads["coverimage/_meta.lua"])
    else
        assert(#builtins == 3 and builtins[2].text == plugins.coverimage.fullname)
        assert(reads["coverimage/_meta.lua"] and reads["coverimage/main.lua"] == (not previously_disabled or nil))
    end
    assert(config.plugins_disabled.coverimage == previously_disabled and config.plugins_disabled.statistics)
end

for _, previously_disabled in ipairs({true, false}) do
    startup(previously_disabled, false)
    startup(previously_disabled, true)
end

-- On a different loader interface, the patch must leave it usable.
package.loaded.pluginloader = {}
dofile(patches .. "/2-fern-remove-cover-export.lua")
assert(next(package.loaded.pluginloader) == nil)
print("Cover export is absent from plugin discovery and Plugin management.")
