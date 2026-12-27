-- run-host:
-- covers: patches/2-fern-remove-cover-export.lua
-- tier: everyday
-- KOReader's Cover image plugin is not in Fern: stock's plugin loader neither loads nor lists it, whether it was
-- on or off before, and no setting changes.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")

local function start(was_disabled, patched)
    T.koreader({ settings = { plugins_disabled = { statistics = true, coverimage = was_disabled } } })
    T.use("widgets").plain("ui/widget/confirmbox", "ui/widget/infomessage", "ui/widget/buttondialog")
    local lfs = require("libs/libkoreader-lfs")
    lfs.attributes = function() return "directory" end
    lfs.dir = function(folder)
        local names = folder == "plugins" and { "coverbrowser.koplugin", "coverimage.koplugin", "statistics.koplugin" } or {}
        return function() return table.remove(names, 1) end
    end
    local read = {}
    G_reader_settings.saveSetting = function(_, key) read["a write of " .. key] = true end
    package.loaded.pluginloader = nil
    -- The loader reads each plugin's files: here all of them only have a name.
    local env = setmetatable({ dofile = function(path)
        local name, file = path:match("([^/]+)%.koplugin/(.+)$")
        read[name .. "/" .. file] = true
        return { fullname = name .. " plugin", description = name }
    end }, { __index = _G })
    local loader = T.module("pluginloader", setfenv(assert(loadfile(T.stock() .. "/frontend/pluginloader.lua")), env)())
    if patched then T.patch("2-fern-remove-cover-export") end
    local names = {}
    local enabled, disabled = loader:loadPlugins()
    for _, plugin in ipairs(enabled) do names[#names + 1] = plugin.name end
    for _, plugin in ipairs(disabled) do names[#names + 1] = plugin.name .. " (off)" end
    local listed = {}
    for _, row in ipairs(loader:genPluginManagerSubItem()[1].sub_item_table) do listed[#listed + 1] = row.text end
    return table.concat(names, ", "), table.concat(listed, ", "), read
end

for _, was_disabled in ipairs({ true, false }) do
    local before = was_disabled and "off before: " or "on before: "
    local found, listed, read = start(was_disabled, false)
    T.check(found:find("coverimage", 1, true) and listed:find("coverimage", 1, true) and read["coverimage/_meta.lua"],
        before .. "stock finds the plugin")
    T.eq(read["coverimage/main.lua"], not was_disabled or nil, before .. "and runs it only when it is on")
    found, listed, read = start(was_disabled, true)
    T.eq(found, "coverbrowser, statistics (off)", before .. "with Fern it is neither on nor off")
    T.eq(listed, "coverbrowser plugin, statistics plugin", before .. "nor listed under Plugin management")
    T.check(not read["coverimage/main.lua"] and not read["coverimage/_meta.lua"], before .. "none of its files is read")
    local saved = T.k.settings.plugins_disabled
    T.check(saved.coverimage == was_disabled and saved.statistics and not read["a write of plugins_disabled"],
        before .. "the saved choices stay")
end

-- On a loader with other functions the patch does nothing.
T.koreader()
local other = T.module("pluginloader", {})
T.patch("2-fern-remove-cover-export")
T.eq(next(other), nil, "a loader the patch does not know is left as it is")
T.finish()
