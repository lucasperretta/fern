-- run-host:
-- covers: patches/storyteller-book-sync.patch patches/storyteller-keep-kobo-responsive-v2.patch
-- covers: patches/storyteller-suspend-sync.patch patches/storyteller-session-fixes.patch
-- covers: patches/storyteller-auto-sync-default.patch patches/storyteller-sign-in-landscape.patch
-- covers: patches/storyteller-home-sync.patch
-- covers: patches/storyteller-continuous-sync.patch
-- tier: everyday
-- Storyteller Sync's workers as real child processes, in real time: the result comes back, one that hangs is killed
-- and collected in time, and no result file stays. The other tests run the same workers on the scene's clock.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local W = T.use("sync-world")
W.fork()
local check, eq, server = T.check, T.eq, W.server
local Job, now = require("StorytellerBookmarkJob"), T.use("process").now

local results, name = {}, os.tmpname
os.tmpname = function() results[#results + 1] = name(); return results[#results] end -- luacheck: ignore
local function filesLeft()
    local left = 0
    for _, path in ipairs(results) do
        local file = io.open(path, "rb")
        if file then file:close(); left = left + 1 end
    end
    return left
end
local function newest() return W.workers[#W.workers] end

-- ── The reader waits for it, behind the Sleep screen ────────────────────
local value = 1
local result = Job.run(function() value = 2; return { value = 7 } end, 2)
check(result and result.value == 7, "the result comes back")
eq(value, 1, "what the worker changes in its memory stays there")
local reason
result, reason = Job.run(function() end, 2)
check(result == nil and reason == "backend", "a worker without a result says so")
local began = now()
result, reason = Job.run(function() W.sleep(5) end, 0.2)
local took = (now() - began) / 1000000
check(result == nil and reason == "network", "a worker that hangs gives no result")
check(took >= 0.2 and took < 1.5, "and the reader waits no longer than it said, not " .. took)
eq(W.state(newest()), "collected", "the worker is gone when the reader goes on")
eq(filesLeft(), 0, "no result file stays")

-- ── The reader goes on meanwhile ────────────────────────────────────────
server.put(10, 1)
local book = W.open()
book:open()
W.wait(function() return book.session ~= nil end)
server.put(40, 2)
server.hang(true)
book:compareAsync()
local worker = newest()
W.wait(function() return server.requests() == 2 end)
check(W.running(worker) and book.compare_job, "Sync now waits for a slow server in a worker")
book:cancelComparison()
check(W.collects(worker), "the plugin collects the worker it cancelled, which is " .. W.state(worker))
eq(filesLeft(), 0, "and removes its result file")
check(not book.compare_job and not book.dialog and W.page == 10, "cancel stops that worker and shows no choice")
server.hang(false)
book:compareAsync()
W.wait(function() return not book.compare_job end)
check(book.dialog ~= nil, "the next one offers the choice")
eq(filesLeft(), 0, "and leaves no result file")
book:dismiss()
T.finish()
