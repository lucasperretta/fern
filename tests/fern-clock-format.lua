-- run-host: {patches} {stock}
local patch = arg[1] .. "/2-fern-clock-format.lua"
package.path = arg[2] .. "/frontend/?.lua;" .. package.path
package.loaded["logger"] = {}
package.loaded["util"] = {}
local settings_files = {}
package.loaded["libs/libkoreader-lfs"] = {
    attributes = function(path, field)
        assert(field == "mode")
        return settings_files[path] and "file" or nil
    end,
}
local Settings = require("luasettings")
for _, case in ipairs{
    { expected = true },
    { existing = true, expected = false },
    { backup = true, expected = false },
    { existing = true, initial = true, expected = true },
    { existing = true, initial = false, expected = false },
} do
    G_reader_settings = Settings:wrap({})
    local settings = G_reader_settings
    settings.file = "settings.reader.lua"
    settings_files[settings.file] = case.existing
    settings_files[settings.file .. ".old"] = case.backup
    settings:saveSetting("twelve_hour_clock", case.initial)
    dofile(patch)
    assert(settings:isTrue("twelve_hour_clock") == case.expected)
    for i = 1, 3 do
        local previous = settings:isTrue("twelve_hour_clock")
        settings:flipNilOrFalse("twelve_hour_clock")
        dofile(patch)
        assert(settings:isTrue("twelve_hour_clock") ~= previous)
    end
end
print("PASS 12-hour clock default and changes across restarts")
