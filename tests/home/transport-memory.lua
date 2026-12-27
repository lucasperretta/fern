-- run-host:
-- covers: patches/storyteller-home/StorytellerHomeTransport.lua
-- tier: everyday
--[[
A worker's memory stays bounded whatever the book's size. The worker is a fork of Fern, so it carries Fern's
Lua heap: with that much to mark, LuaJIT's own collector lets the strings of the receive loop pile up to about
twice the heap, and frees none of the 128 KB strings a hash loop reads.

The guard under test looks at the heap every GUARD_INTERVAL bytes and collects once it has grown by
GUARD_GROWTH_KB. Its count may start on a heap that already holds that much garbage, so a worker can hold twice
the growth plus one interval: 36 MB. This runs at a sixteenth of the size, for the guard as for the heap and the
books, and with books of several sizes, since how much garbage is left at the end depends on it. Books of a real
size are in transport-memory-full.lua.
]]
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
T.koreader()
local M = T.use("memory")
local SCALE, MB = 16, 1024 * 1024
M.start(48 * 1024 / SCALE)
local guard = T.upvalue(T.upvalue(M.transport.download, "receiveDownload"), "memoryGuard")
local interval, growth = T.upvalue(guard, "GUARD_INTERVAL"), T.upvalue(guard, "GUARD_GROWTH_KB")
T.check(interval / 1024 + 2 * growth <= 36 * 1024, "the guard's own limits keep a worker's garbage under 36 MB")
T.upvalue(guard, "GUARD_INTERVAL", interval / SCALE)
T.upvalue(guard, "GUARD_GROWTH_KB", growth / SCALE)
local limit = (interval / 1024 + 2 * growth) / SCALE + 256 -- KB; the rest is what one look at the heap can miss
local sizes = { 2.5 * MB, 3 * MB, 4 * MB, 8 * MB }

-- ── Receiving ───────────────────────────────────────────────────────────
for _, size in ipairs(sizes) do
    local done, problem = M.download(size, "ebook")
    T.check(not done and problem == "Storyteller did not return an EPUB.", "the whole book was received")
    T.check(not M.present(M.file) and not M.present(M.file .. ".resume"), "and nothing of it is kept")
    T.check(M.peak < limit, ("receiving %.1f MB grew the heap by %d KB, more than %d"):format(size / MB, M.peak, limit))
end

-- ── Hashing ─────────────────────────────────────────────────────────────
-- With the system's digest and with KOReader's Lua one. Both are stand-ins that know the answer: what counts is
-- what the loop hands them.
for _, digest in ipairs({ "system", "Lua" }) do
    M.system = digest == "system"
    for _, size in ipairs(sizes) do
        local done, format = M.download(size, "readaloud", { ["x-storyteller-hash"] = M.CHECKSUM })
        T.check(done and format == "epub", "the book passes its checksum: " .. tostring(format))
        T.eq(M.hashed, size, "the " .. digest .. " digest got the whole file")
        T.check(M.peak < limit, ("hashing %.1f MB with the %s digest grew the heap by %d KB, more than %d"):format(
            size / MB, digest, M.peak, limit))
        if M.system then
            T.check(M.strings == 0 and M.buffers == 1, "the system digest reads one reused buffer and no strings")
        end
    end
end
T.eq(M.library, "crypto 57", "the system's digest library")
T.check(M.live(), "Fern's heap was live all along")
T.finish()
