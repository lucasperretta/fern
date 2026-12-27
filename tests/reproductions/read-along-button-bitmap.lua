-- run-host:
-- covers: forks/audiobook.koplugin/btmediacontrol.lua
-- tier: reproduction
-- A headset whose button node has a name Fern does not know is not found by its keys.
-- FAULT: the kernel lists the keys of an input device with the highest word first (/proc/bus/input/devices, KEY=).
-- btmediacontrol.lua, `_keyBitmapHasCode`, reads the first word as the lowest, so a node that has Play and Pause is not
-- seen to have them, and the headset's buttons do nothing. Nodes with AVRCP or a word such as "headset" in their name
-- are found by that, as BlueZ names them.
-- ONCE FIXED: this passes. Then it belongs in forks/audiobook.koplugin/tests/kobo-output-loss.lua.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "..") .. "/support/fern.lua")
local eq = T.eq
T.koreader()
T.module("audiobook_gettext", function(text) return text end)
require("logger").warn = function() end
local Media = dofile(T.plugin() .. "/btmediacontrol.lua")

-- One word per 32 keys, as a 32-bit program sees it: `key` alone.
local function bitmap(key)
    local words = {}
    for word = math.floor(767 / 32), 0, -1 do
        local value = math.floor(key / 32) == word and 2 ^ (key % 32) or 0
        if value > 0 or #words > 0 then words[#words + 1] = ("%x"):format(value) end -- leading zeros are left out
    end
    return table.concat(words, " ")
end
local list
local open = io.open
io.open = function(path, mode)
    if path ~= Media.INPUT_DEVICES then return open(path, mode) end
    return { read = function() return list end, close = function() end }
end
for key, name in pairs({ [164] = "Play/Pause", [200] = "Play (CD)", [201] = "Pause (CD)", [207] = "Play", [119] = "Pause" }) do
    list = "I: Bus=0005\nN: Name=\"Test Speaker\"\nH: Handlers=kbd event7\nB: EV=3\nB: KEY=" .. bitmap(key) .. "\n\n"
    eq(Media._findAvrcpEvdevDevice(), "/dev/input/event7", "found by its key " .. name)
end
list = "N: Name=\"Test Keyboard\"\nH: Handlers=kbd event8\nB: KEY=" .. bitmap(30) .. "\n\n"
eq(Media._findAvrcpEvdevDevice(), nil, "a node without such a key is not taken")

T.finish()
