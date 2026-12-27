-- run-host:
-- covers: patches/2-fern-clock-format.lua
-- tier: everyday
-- A new install starts with the 12-hour clock. An install that has settings, or their backup, keeps its own
-- format, and a choice made later survives every restart.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")

for _, case in ipairs({
    { "a new install", expected = true },
    { "an existing install", existing = true, expected = false },
    { "an install with only the settings' backup", backup = true, expected = false },
    { "an existing install on the 12-hour clock", existing = true, initial = true, expected = true },
    { "an existing install on the 24-hour clock", existing = true, initial = false, expected = false },
}) do
    T.koreader({ settings = { twelve_hour_clock = case.initial } })
    local file = "/data/settings.reader.lua"
    G_reader_settings.file = file
    local there = { [file] = case.existing, [file .. ".old"] = case.backup }
    -- As the library answers: the one value named, or without a name a table of them all.
    package.loaded["libs/libkoreader-lfs"].attributes = function(path, field)
        local file = there[path] and { mode = "file", size = 1, modification = 1 } or nil
        if file and field then return file[field] end
        return file
    end
    T.patch("2-fern-clock-format")
    T.eq(G_reader_settings:isTrue("twelve_hour_clock"), case.expected, case[1])
    for i = 1, 3 do
        local previous = G_reader_settings:isTrue("twelve_hour_clock")
        G_reader_settings:flipNilOrFalse("twelve_hour_clock") -- the switch in Time and date
        T.patch("2-fern-clock-format") -- Fern starts again
        T.eq(G_reader_settings:isTrue("twelve_hour_clock"), not previous, case[1] .. ": change " .. i .. " stays")
    end
end
T.finish()
