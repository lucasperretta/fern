-- The native 12-hour clock switch deletes its key for 24-hour time.
-- An existing settings file without the key already uses 24-hour time.
local settings = G_reader_settings
if not settings:isTrue("fern_clock_format_initialized") then
    local lfs = require("libs/libkoreader-lfs")
    local file = settings.file
    if file and lfs.attributes(file, "mode") ~= "file"
            and lfs.attributes(file .. ".old", "mode") ~= "file"
            and settings:readSetting("twelve_hour_clock") == nil then
        settings:saveSetting("twelve_hour_clock", true)
    end
    settings:saveSetting("fern_clock_format_initialized", true)
end
