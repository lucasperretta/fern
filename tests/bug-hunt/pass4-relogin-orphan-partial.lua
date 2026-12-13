-- Bug hunt reproduction (pass 4, P4R1-4): Storyteller Home names a resumable partial download
-- after the account key, sha256(server_url .. "\0" .. auth_token). Signing in again gives a new
-- token, so the next download of the same book uses a new hidden name and starts from zero.
-- The old ".storyteller-<uuid>-<old key>.part" and its ".resume" checkpoint are never read or
-- removed again, and they keep taking space: the free-space check can then refuse the book
-- while most of it sits hidden in the same folder.
--
-- Usage: luajit tests/bug-hunt/pass4-relogin-orphan-partial.lua <repo root> <stock KOReader tree> <tmp dir>
--
-- Loads patches/storyteller-home/StorytellerHome.lua with stubbed KOReader modules and an
-- in-memory folder whose free space is a 140 MiB capacity minus the files in it. Steps: the
-- user starts a 100 MiB download; KOReader quits after 90 MiB (Home.stopWorkers keeps the
-- partial and its checkpoint); the user signs in again (new token) and taps the book again.
-- Expected: the earlier checkpoint is reused, or the orphan is removed, and the download
-- starts. Before the fix: "There is not enough space to download this book." and the 90 MiB
-- hidden partial stayed. Control: the same sign-in resumes, and other files stay.
-- run-host: {repo} {stock} {tmp}
local repo = assert(arg[1], "repo root")
local directory = repo .. "/patches/storyteller-home"
local ffi = require("ffi")
pcall(ffi.cdef, "int getpid(void);")
local loaded = package.loaded
local MiB = 1024 * 1024

-- An in-memory book folder: path -> size.
local disk, capacity = {}, 140 * MiB
local function used()
    local total = 0
    for _, size in pairs(disk) do total = total + size end
    return total
end
loaded["libs/libkoreader-lfs"] = {
    attributes = function(path, field)
        local size = disk[path]
        if not size then return nil end
        if field == "mode" then return "file" elseif field == "size" then return size end
        return { mode = "file", size = size }
    end,
    dir = function(folder)
        local names = {}
        for path in pairs(disk) do
            local parent, name = path:match("^(.*)/([^/]+)$")
            if parent == folder then names[#names + 1] = name end
        end
        local i = 0
        return function() i = i + 1; return names[i] end
    end,
}

local stored = { storyteller_sync = { server_url = "https://fixture.invalid", auth_token = "token-one" } }
G_reader_settings = {
    readSetting = function(_, key, default) local value = stored[key]; if value == nil then return default end; return value end,
    saveSetting = function(_, key, value) stored[key] = value end,
    flush = function() end,
}
local shown = {}
loaded["ui/uimanager"] = {
    show = function(_, widget) shown[#shown + 1] = widget end,
    close = function() end, scheduleIn = function() end, unschedule = function() end,
    nextTick = function() end, setDirty = function() end,
}
loaded["ui/widget/buttondialog"] = { new = function(_, data) return data end }
loaded["ui/widget/infomessage"] = loaded["ui/widget/buttondialog"]
loaded["datastorage"] = { getDataDir = function() return "/fixture-data" end }
loaded["docsettings"] = {}
local started = {}
loaded["ffi/util"] = {
    df = function() return capacity, capacity - used() end,
    runInSubProcess = function() started[#started + 1] = true; return 4242 end,
    isSubProcessDone = function() return true end,
}
loaded["ui/network/manager"] = { isConnected = function() return true end }
loaded["ui/network/networklistener"] = {}
loaded["json"] = { decode = function() end, encode = function() return "{}" end }
loaded["logger"] = { warn = function() end, info = function() end, dbg = function() end }
-- Stand-in for sha256: like the real hash, its first 12 characters differ per token.
loaded["ffi/sha2"] = { sha256 = function(text) return (text:reverse():gsub("%W", "")) .. "000000000000" end }
loaded["util"] = { makePath = function() end }
loaded["gettext"] = function(text) return text end

local env = setmetatable({
    os = setmetatable({
        tmpname = function() return "/fixture-tmp/job" end,
        remove = function(path) disk[path] = nil end,
    }, { __index = os }),
    io = setmetatable({ open = function() return nil end }, { __index = io }),
    dofile = function() return {} end, -- Model, Transport and Search aren't used before the worker runs
}, { __index = _G })
local Home = setfenv(assert(loadfile(directory .. "/StorytellerHome.lua")), env)(directory)

local book = { uuid = "00000000-0000-0000-0000-000000000001", title = "Big Readaloud", file_size = 100 * MiB }
local chooser = { path = "/Books", ui = {} }
local function view()
    local home = Home.new(chooser, function() return true end, function() end)
    home.state.books = { book }
    return home
end
local function lastText() return shown[#shown] and shown[#shown].text or "nothing" end
local failures = 0
local function check(condition, message)
    print((condition and "OK:   " or "FAIL: ") .. message)
    if not condition then failures = failures + 1 end
end

-- First login: start the download; it stops at 90 MiB when KOReader quits.
local first = view()
first:startDownload(book.uuid, first.state)
local job = first.state["download:" .. book.uuid]
assert(job and job.partial, "the first download started")
local old_partial = job.partial
Home.stopWorkers() -- keeps a download's partial and checkpoint
disk[old_partial], disk[old_partial .. ".resume"] = 90 * MiB, 200
print("interrupted partial: " .. old_partial)

-- Sign in again (new device token) and tap the book again.
stored.storyteller_sync = { server_url = "https://fixture.invalid", auth_token = "token-two" }
local second = view()
assert(second.state ~= first.state, "a new login is a new account state")
local count = #shown
second:startDownload(book.uuid, second.state)
local again = second.state["download:" .. book.uuid]
print(string.format("after a new login: %s; new partial %s; old partial %s",
    #shown > count and lastText() or "no message", again and again.partial or "none",
    disk[old_partial] and "still on disk" or "gone"))
check(again ~= nil, "the download starts after a new login (shown: "
    .. (#shown > count and lastText() or "nothing") .. ")")
check(not disk[old_partial] or (again and again.partial == old_partial),
    "the earlier hidden partial is reused or removed")
Home.stopWorkers()

-- Control: the same sign-in resumes from its checkpoint, and other files stay.
for path in pairs(disk) do disk[path] = nil end
local other_book = "/Books/.storyteller-00000000-0000-0000-0000-000000000002-abcdef123456.part"
disk[other_book], disk["/Books/A book.epub"] = 5 * MiB, 1 * MiB
local same = view()
local current = "/Books/.storyteller-" .. book.uuid .. "-" .. same.state.key:sub(1, 12) .. ".part"
disk[current], disk[current .. ".resume"] = 90 * MiB, 200
count = #shown
same:startDownload(book.uuid, same.state)
local resumed = same.state["download:" .. book.uuid]
check(resumed and resumed.partial == current and disk[current] == 90 * MiB,
    "control: the same sign-in keeps and resumes its checkpoint (shown: "
        .. (#shown > count and lastText() or "nothing") .. ")")
check(disk[other_book] and disk["/Books/A book.epub"], "control: other books' files stay")
Home.stopWorkers()
os.exit(failures == 0 and 0 or 1)
