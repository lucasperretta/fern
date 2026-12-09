-- Load the local EPUB renderer only for the release it was built against.
-- An update, a missing library, or disabling this patch leaves the stock loader in place.
local revision = io.open("git-rev", "r")
if not revision then return end
local version = revision:read("*l")
revision:close()
if version ~= "v2026.07.1" then return end

local module_name = "libs/libkoreader-cre"
if package.loaded[module_name] or package.preload[module_name] then return end
local open, err = package.loadlib("patches/storyteller/libkoreader-cre.so", "luaopen_cre")
if open then
    package.preload[module_name] = open
else
    require("logger").warn("Storyteller pagination: using stock EPUB renderer", err)
end
