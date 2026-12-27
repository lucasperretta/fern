-- run-host:
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/_meta.lua
-- covers: forks/audiobook.koplugin/utils.lua forks/audiobook.koplugin/focusdim.lua
-- tier: read-along
-- Opening a book looks for narration in its file once: the double tap and the player
-- restored after a break share a listing that found some, within one ReaderReady call.
-- A listing without narration or one that failed is asked for again.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local root = T.plugin()
package.loaded["ui/widget/container/widgetcontainer"] = {extend = function(_, t) return t end}
package.loaded.logger = {warn = function() end}
package.loaded.audiobook_gettext = function(s) return s end
local app = dofile(root .. "/main.lua")
local delay, zones, calls, closed, lines, listing
local stubs = {
    Device = {isTouchDevice = function() return true end},
    UIManager = {scheduleIn = function(_, seconds) delay = seconds end},
}
for i = 1, 20 do
    local name = debug.getupvalue(app.onReaderReady, i)
    if stubs[name] then debug.setupvalue(app.onReaderReady, i, stubs[name]) end
end
local path = "folder with spaces/book.EPUB"
package.loaded.util = {shell_escape = function(args)
    T.check(args[1] == path)
    return "'" .. path .. "'"
end}
local locked, double, keep
local plugin = setmetatable({
    ui = {
        document = {file = path}, rolling = {},
        doc_settings = {readSetting = function() return locked end},
        registerTouchZones = function() zones = zones + 1 end,
    },
    _init_ok = true, media_sync = {},
    getSetting = function(_, key)
        if key == "double_tap_aligned_play" then return double end
        if key == "keep_media_overlay_bar" then return keep end
    end,
}, {__index = app})

local popen = io.popen
local command
io.popen = function(cmd)
    calls, command = calls + 1, cmd
    if not listing then return nil end
    local index = 0
    return {
        read = function(_, mode)
            if mode == "*a" then return table.concat(listing, "\n") end
            T.check(mode == "*l")
            index, lines = index + 1, lines + 1
            return listing[index]
        end,
        close = function() closed = closed + 1 end,
    }
end
local function ready(entries, tap, bar, lock)
    listing, double, keep, locked = entries, tap, bar, lock
    delay, zones, calls, closed, lines = nil, 0, 0, 0, 0
    plugin:onReaderReady()
    T.check(closed == (entries and calls or 0))
end
local aligned = {"chapter.smil.bak", "   17  Chapter 1.SmIl", "tail"}
ready(aligned, true, true, false)
T.check(zones == 1 and delay == 0.9)
T.check(calls == 1, "double tap and player restoration should share a successful listing")
T.check(lines == 2 and not command:find("|", 1, true) and command:find("'" .. path .. "'", 1, true))
ready({"xsmil", "notes.smil.xml", "test.smil/"}, true, true, false)
T.check(calls == 2 and zones == 0 and not delay, "no stale match on the same path")
ready(nil, true, true, false)
T.check(calls == 2 and zones == 0 and not delay, "a failed probe can retry")
ready(aligned, false, true, true)
T.check(calls == 0 and zones == 0 and delay == 0.2)
ready(aligned, false, true, false)
T.check(calls == 1 and zones == 0 and delay == 0.9)
ready(aligned, true, false, false)
T.check(calls == 1 and zones == 1 and not delay)
ready(aligned, false, false, false)
T.check(calls == 0 and zones == 0 and not delay)
T.check(not plugin:_documentHasMediaOverlays("plain.pdf") and calls == 0)
io.popen = popen
T.finish()
