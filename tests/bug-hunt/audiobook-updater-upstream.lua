-- Bug hunt reproduction (audiobook batch): the plugin menu's "Check for
-- updates" (main.lua:1492-1511, reachable in Fern under Settings > Audio)
-- offers the upstream stradichenko/audiobook.koplugin release as an update
-- to Fern's fork, because _meta.lua still reports 0.6.20 and updater.lua:56
-- points at upstream. Accepting copies the upstream zip over the plugin
-- folder (updater.lua:572-574) and deletes the backup (:625).
-- Runs the real Updater.checkForUpdate with the network fetch replaced by a
-- fake upstream release 0.6.21. Run:
--   luajit tests/bug-hunt/audiobook-updater-upstream.lua <audiobook fork>
-- Fails on today's code (exit 1).
local root = assert(arg[1], "pass the audiobook fork dir")
local noop = function() end
local shown = {}
package.loaded['device'] = { isKobo = function() return true end, isAndroid = function() return false end,
    isKindle = function() return false end, isPocketBook = function() return false end }
package.loaded['ui/widget/infomessage'] = { new = function(_, o) o.kind = "info"; return o end }
package.loaded['ui/widget/confirmbox'] = { new = function(_, o) o.kind = "confirm"; return o end }
package.loaded['ui/network/manager'] = { isConnected = function() return true end }
package.loaded['ui/uimanager'] = { show = function(_, w) shown[#shown + 1] = w end, forceRePaint = noop,
    scheduleIn = noop }
package.loaded['logger'] = setmetatable({}, { __index = function() return noop end })
package.loaded['audiobook_gettext'] = function(s) return s end
package.loaded['ffi/util'] = { template = function(s, ...)
    local args = { ... }
    return (s:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
end }
-- _meta.lua requires audiobook_gettext through package.path; it is preloaded above.
local Updater = dofile(root .. '/updater.lua')

local repo
for i = 1, 60 do
    local name = debug.getupvalue(Updater.checkForUpdate, i)
    if not name then break end
    if name == "fetchLatestRelease" then
        debug.setupvalue(Updater.checkForUpdate, i, function()
            return { tag = "v0.6.21", version = "0.6.21", zip_url = "https://example.invalid/upstream.zip" }
        end)
    end
end
local src = io.open(root .. "/updater.lua"):read("*a")
repo = src:match('local REPO = "([^"]+)"')

local performed = false
Updater._performUpdate = function() performed = true end
Updater.checkForUpdate({})
local offer
for _, w in ipairs(shown) do if w.kind == "confirm" then offer = w end end
print("updater source repo: " .. tostring(repo))
print("dialog shown: " .. tostring(offer and offer.text or (shown[#shown] and shown[#shown].text)))
if offer and offer.ok_callback then offer.ok_callback() end
local ok = not offer and not performed
print(ok and "PASS (bug not reproduced)"
    or "BUG REPRODUCED: Fern's fork offers and installs an upstream release over itself (install ran: "
        .. tostring(performed) .. ")")
os.exit(ok and 0 or 1)
