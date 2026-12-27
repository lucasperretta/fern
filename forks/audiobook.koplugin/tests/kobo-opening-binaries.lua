-- run-host:
-- covers: forks/audiobook.koplugin/ttsengine.lua forks/audiobook.koplugin/androidtts.lua
-- covers: forks/audiobook.koplugin/piperqueue.lua forks/audiobook.koplugin/utils.lua
-- covers: forks/audiobook.koplugin/wavutils.lua
-- tier: read-along
-- Opening a book looks for the optional speech programs without a shell on a Kobo.
-- A bundle that is new or was updated is still found at the next open. The real
-- choice of a program runs, without a look at this computer's PATH.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local root, dir = T.plugin(), T.folder()
local kobo = true
package.loaded.device = {
    isAndroid = function() return false end,
    isKindle = function() return false end,
    isKobo = function() return kobo end,
}
package.loaded.logger = {warn = function() end, dbg = function() end}
package.loaded.audiobook_gettext = function(s) return s end
for _, name in ipairs({"ui/widget/infomessage", "ui/uimanager", "ui/time", "ffi/util"}) do
    package.loaded[name] = {}
end
local Engine = dofile(root .. "/ttsengine.lua")
local function detect()
    return Engine:new{
        plugin_dir = dir,
        commandExists = function(_, cmd) return cmd == "piper" end,
    }
end

local binary = dir .. "/espeak-ng/bin/espeak-ng"
assert(os.execute("mkdir -p '" .. dir .. "/espeak-ng/bin'") == 0)
local tests, chmod = 0, 0
os.execute = function(cmd)
    if cmd == "chmod +x '" .. binary .. "' 2>/dev/null" then
        chmod = chmod + 1
        return 0
    end
    T.check(cmd:match("^test %-f "), cmd)
    tests = tests + 1
    return 1
end
T.check(detect().backend_cmd == "piper")
T.check(tests == 0, "missing optional files started " .. tests .. " shell checks on Kobo")

-- Other devices and errors other than a missing file keep their fallback.
kobo = false
T.check(detect().backend_cmd == "piper" and tests > 0)
kobo, tests = true, 0
local open = io.open
io.open = function(path, ...)
    if path == binary then return nil, "denied", 13 end
    return open(path, ...)
end
T.check(detect().backend_cmd == "piper" and tests > 0)
io.open, tests = open, 0

-- New and updated bundles must still be detected on the next open.
for _, contents in ipairs({"first", "replacement"}) do
    local update = assert(io.open(binary .. ".bin", "w"))
    assert(update:write(contents))
    update:close()
    T.check(detect().backend_cmd == binary)
    local file = assert(io.open(binary, "r"))
    T.check(file:read("*a") == contents)
    file:close()
end
T.check(detect().backend_cmd == binary and chmod == 2 and tests == 0)
T.finish()
