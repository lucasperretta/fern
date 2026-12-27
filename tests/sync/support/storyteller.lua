-- Storyteller Sync as Fern ships it, found by require(): the build of the whole plugin, see tests/support/build.lua.
--   T.use("storyteller")()         all of the plugin
--   T.use("storyteller")(files)    only these files
-- Returns the folder.
return function(T)
    return function(files)
        local folder = T.use("build")("storyteller-sync", files)
        package.path = folder .. "/?.lua;" .. package.path
        return folder
    end
end
