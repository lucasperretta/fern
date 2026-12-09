local settings = {}
local Config = {
    isTrue = function(_, key) return settings[key] == true end,
    has = function(_, key) return settings[key] ~= nil end,
    delSetting = function(_, key) settings[key] = nil end,
    saveSetting = function(_, key, value) settings[key] = value end,
}
local orientation = 0
local reader = {
    ui = {},
    onReadSettings = function(_, config) return config == Config and settings.copt_rotation_mode end,
}
package.loaded.device = { isKobo = function() return true end,
    screen = { getRotationMode = function() return orientation end } }
package.loaded["apps/reader/modules/readerview"] = reader
dofile(assert(arg[1]))
settings.storyteller_first_open = true
assert(reader:onReadSettings(Config) == 0 and not settings.storyteller_first_open)
orientation = 1
assert(reader:onReadSettings(Config) == 0, "ordinary open keeps the book's saved rotation")
settings = { storyteller_first_open = true, copt_rotation_mode = 3 }
assert(reader:onReadSettings(Config) == 3, "existing book rotation wins")
settings = { storyteller_first_open = true }
assert(reader:onReadSettings(Config) == 1, "new books follow the current orientation")
print("Storyteller first-open orientation passed")
