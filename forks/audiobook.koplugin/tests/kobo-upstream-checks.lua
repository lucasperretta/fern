-- run-host:
-- covers: forks/audiobook.koplugin/dev/test_cache_cleanup.lua forks/audiobook.koplugin/dev/test_page_entry.lua
-- covers: forks/audiobook.koplugin/dev/test_resume_entry.lua
-- covers: forks/audiobook.koplugin/epubmediaoverlay.lua forks/audiobook.koplugin/main.lua
-- tier: read-along
-- Upstream's own checks, run as they are: where narration resumes, which sentence is on the page, and the rules for
-- deleting old narration caches (kobo-narration-timing deletes real ones). Fern changed one of upstream's rules: the
-- saved time alone picks the narration cue, with no second of tolerance around the saved cue. The two checks of that
-- tolerance have to fail.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")

local TOLERANCE = { "saved time 1 s before the line still matches", "saved time 1 s after the line still matches" }
for _, case in ipairs({ { "resume_entry", 6, TOLERANCE }, { "page_entry", 7 }, { "cache_cleanup", 13 } }) do
    local name, count, changed = case[1], case[2], case[3] or {}
    local pipe = assert(io.popen(("cd %s && %s dev/test_%s.lua 2>&1; echo \"exit status $?\""):format(
        T.quote(T.plugin()), T.quote(arg[-1]), name)))
    local text = pipe:read("*a")
    pipe:close()
    local passed = select(2, ("\n" .. text):gsub("\nok ", ""))
    local expected = {}
    for _, check in ipairs(changed) do
        expected["FAIL " .. check] = true
        T.check(text:find("FAIL " .. check, 1, true), name .. ": Fern's own rule, not upstream's: " .. check)
    end
    for line in text:gmatch("[^\n]*FAIL[^\n]*") do T.check(expected[line], name .. ": " .. line) end
    T.eq(text:match("exit status (%d+)%s*$"), #changed > 0 and "1" or "0", name .. ": upstream's check ends well: " .. text:sub(-300))
    T.check(passed >= count, ("%s: %d of its %d checks passed"):format(name, passed, count))
end
T.finish()
