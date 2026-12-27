-- The host supplies one stock folder at a time. Let KOReader name, load
-- and sandbox it, then let userpatch run after each real constructor.
return function(T)
    local lfs = require("libs/libkoreader-lfs")
    local current = lfs.currentdir
    if T then lfs.currentdir = function() return "/data" end end
    require("userpatch")
    lfs.currentdir = current
    local loader = require("pluginloader")
    loader.enabled_plugins = loader.enabled_plugins or {}
    loader.disabled_plugins = loader.disabled_plugins or {}
    loader.loaded_plugins = loader.loaded_plugins or {}
    local P = {}
    function P.find(name, root)
        root = root or T.stock() .. "/plugins"
        local folder = name .. ".koplugin"
        local dir, attributes = lfs.dir, lfs.attributes
        lfs.dir = function(path)
            if path == "plugins" then return string.gmatch(folder, ".+") end
            return function() end
        end
        lfs.attributes = function(path, what)
            if path == "plugins/" .. folder then return "directory" end
            return attributes(path, what)
        end
        local ok, found = pcall(loader._discover, loader)
        lfs.dir, lfs.attributes = dir, attributes
        assert(ok, found)
        local entry = assert(found[1])
        for _, field in ipairs{ "main", "meta", "path" } do
            entry[field] = root .. entry[field]:sub(#"plugins" + 1)
        end
        local count = #loader.enabled_plugins
        loader:_load(found)
        local class = loader.enabled_plugins[count+1]
        if not class then return end
        package.path = package.path .. ";" .. class.path .. "/?.lua"
        return class
    end

    function P.load(name, root)
        local class = P.find(name, root)
        assert(class, name .. " did not load")
        return class
    end

    function P.new(class, ui)
        local handlers = {}
        for key, value in pairs(class) do
            if type(value) == "table" and value.context == class and key == value.fname then handlers[key] = value end
        end
        local ok, instance = loader:createPluginInstance(class, {
            ui = ui, view = ui.view, document = ui.document, dialog = ui.dialog,
        })
        assert(ok, instance)
        for key, value in pairs(handlers) do assert(class[key] == value, key .. " lost its sandbox") end
        return instance
    end
    -- Run the registered guard against deliberately incomplete plugin versions.
    function P.changed(name, class)
        class = class or {}
        class.name, class.new = name, function() return {} end
        P.new(class, {})
    end
    return P
end
