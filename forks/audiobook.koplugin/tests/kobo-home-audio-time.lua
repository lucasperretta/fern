-- run-host:
-- covers: forks/audiobook.koplugin/epubmediaoverlay.lua
-- tier: read-along
-- Home's time left: how much narration follows the Reading position, from the timing cache alone. Nothing without a
-- complete, current cache.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check = T.check
local k = T.koreader()
local tmp = T.folder()
T.module("audiobook_gettext", function(s) return s end)
package.loaded.logger.warn = function() end -- the plugin's log
local overlay = dofile(T.plugin() .. "/epubmediaoverlay.lua")
local path, audio = "/home/narrated.epub", "/audio/"
local cache_dir = tmp .. "/cache/overlays/" .. overlay:_simpleHash(path)
T.run("mkdir -p " .. T.quote(cache_dir))
local size = 120
require("libs/libkoreader-lfs").attributes = function(file, field)
    if file == path then return { size = size, modification = 123 } end
    if file == audio .. "missing" then return nil end
    T.eq(field, "mode", "the lookup only asks whether a file is there")
    return "file"
end
local function cue(part, ending)
    return { audio_path = audio .. part, end_time = ending }
end
local function timing(cues, files)
    local file = assert(io.open(cache_dir .. "/.timing.v2.bin", "wb"))
    file:write(require("string.buffer").encode({
        version = 2, epub_fp = "120:123", timing = cues, audio_paths = files,
    }))
    file:close()
end
local function left(part, position)
    return overlay:cachedSecondsLeft(path, tmp, audio .. part, position)
end
check(left("A", 10) == nil)
timing({ cue("A", 40), cue("A", 42), cue("A", 41), cue("B", 100), cue("B", 150), cue("C", 120) })
check(left("A", 20) == 292)
check(left("B", 50) == 220)
check(left("C", 110) == 10)
check(left("C", 120) == nil and left("C", 121) == nil)
check(left("D", 5) == nil and left("C", -1) == nil and left("C", 0/0) == nil)
timing({ cue("A", 40), cue("B", 150), cue("A", 42), cue("C", 120) })
check(left("A", 20) == 292)
check(left("B", 50) == 220, "later cues for a previously played part add no time")
size = 121
check(left("B", 30) == nil, "the cache belongs to the previous EPUB")
size = 120
timing({ cue("A", 42), cue("missing", 110) }, { audio .. "A", audio .. "missing" })
check(left("A", 12) == nil, "a missing audio part invalidates the cache")
timing({ cue("A", 42), cue("B", false) })
check(left("A", 12) == nil, "a malformed endpoint does not produce an estimate")
check(overlay:getCacheDir() == nil, "the lookup leaves the active parser alone")
T.finish()
