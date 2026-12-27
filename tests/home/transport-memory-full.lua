-- run-host:
-- covers: patches/storyteller-home/StorytellerHomeTransport.lua
-- tier: everyday
-- A worker's memory with a book of a real size: 128 MB received and 48 MB hashed, with a heap as large as Fern's
-- and the guard as it ships. Growth that only starts after many megabytes shows here and not in
-- transport-memory.lua. The slow test of this folder: it moves this much data on purpose.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
T.koreader()
local M = T.use("memory")
local MB = 1024 * 1024
local LIMIT = 28 -- MB: the guard's 16 MB of growth, its 4 MB interval and slack
M.start(48 * 1024)

local done, problem = M.download(128 * MB, "ebook")
T.check(not done and problem == "Storyteller did not return an EPUB.", "the whole book was received")
T.check(not M.present(M.file) and not M.present(M.file .. ".resume"), "and nothing of it is kept")
T.check(M.peak < LIMIT * 1024, ("receiving 128 MB grew the heap by %d MB, more than %d"):format(M.peak / 1024, LIMIT))
for _, digest in ipairs({ "system", "Lua" }) do
    M.system = digest == "system"
    local format
    done, format = M.download(48 * MB, "readaloud", { ["x-storyteller-hash"] = M.CHECKSUM })
    T.check(done and format == "epub" and M.hashed == 48 * MB, "the " .. digest .. " digest got the whole book")
    T.check(M.peak < LIMIT * 1024, ("hashing 48 MB with the %s digest grew the heap by %d MB, more than %d"):format(digest, M.peak / 1024, LIMIT))
end
T.check(M.live(), "Fern's heap was live all along")
T.finish()
