-- run-host: {patches}/storyteller-home
-- LuaJIT tests/storyteller-home-full-covers.lua <patches/storyteller-home>
-- Host checks for Home's full-size covers (StorytellerHome.lua, startFullCovers
-- and pruneFullCovers). The grid keeps its small covers; large screens use a
-- full-size copy, covers/full/<cover_hash>.<ext>, kept only for downloaded books.
-- - After the small covers, a refresh fetches the original (Transport.cover with
--   full) for each download whose file is on the Kobo, once per cover_hash, and
--   only on connected Wi-Fi.
-- - A finished download fetches its full-size copy.
-- - Books linked by their sidecar: FernStorytellerCover leaves a marker
--   (covers/full/<hash>.want with the book's path); Home fetches for it when
--   asked, when Wi-Fi connects and when a book opens, never offline.
-- - The refresh removes copies no download uses (file gone, cover_hash changed),
--   and nothing else in the folder.
-- - Three failures in a row end a batch; a cover the server refused is not asked
--   again in this session.
-- The file system, the worker process and the server are stand-ins.
local directory = assert(arg[1], "usage: luajit tests/storyteller-home-full-covers.lua patches/storyteller-home")
local loaded = package.loaded

local failures, checks = 0, 0
local function check(ok, message)
    checks = checks + 1
    if not ok then failures = failures + 1; print("FAIL " .. tostring(message)) end
end
local function eq(a, b, message)
    check(a == b, ("%s: got %s, want %s"):format(message, tostring(a), tostring(b)))
end

-- ── A file system in memory ─────────────────────────────────────────────
local files = {}
loaded["libs/libkoreader-lfs"] = {
    attributes = function(path, field)
        if not files[path] then return nil end
        if field == "mode" then return "file" end
        if field == "size" then return #files[path] end
        return { mode = "file" }
    end,
    dir = function(folder)
        if folder:sub(-1) ~= "/" then folder = folder .. "/" end
        local names = {}
        for path in pairs(files) do
            local name = path:sub(1, #folder) == folder and path:sub(#folder + 1)
            if name and name ~= "" and not name:find("/", 1, true) then names[#names + 1] = name end
        end
        table.sort(names)
        local index = 0
        return function()
            index = index + 1
            return names[index]
        end
    end,
}
-- JSON stand-in: values pass through a registry.
local registry, next_key = {}, 0
loaded["json"] = {
    encode = function(value) next_key = next_key + 1; registry["json" .. next_key] = value; return "json" .. next_key end,
    decode = function(text) return registry[text] end,
}
local fake_io = { open = function(path, mode)
    if mode == "rb" then
        if not files[path] then return nil end
        return { read = function() return files[path] end, close = function() return true end }
    end
    local parts = {}
    return {
        write = function(_, text) parts[#parts + 1] = text; return true end,
        close = function() files[path] = table.concat(parts); return true end,
    }
end }
local tmp_count = 0
local fake_os = setmetatable({
    tmpname = function() tmp_count = tmp_count + 1; return "/tmp/job-" .. tmp_count end,
    remove = function(path) files[path] = nil; return true end,
    rename = function(from, to)
        if not files[from] then return nil end
        files[to], files[from] = files[from], nil
        return true
    end,
    time = function() return 1000 end,
}, { __index = os })

-- ── KOReader stand-ins ──────────────────────────────────────────────────
local stored = { storyteller_sync = { server_url = "https://fixture.invalid", auth_token = "fixture" } }
G_reader_settings = { -- luacheck: ignore
    readSetting = function(_, key) return stored[key] end,
    saveSetting = function(_, key, value) stored[key] = value end,
    nilOrTrue = function(_, key) return stored[key] ~= false end,
    flush = function() end,
}
local connected = true
loaded["ui/network/manager"] = {
    isConnected = function() return connected end,
    isWifiOn = function() return true end,
    willRerunWhenConnected = function() end,
}
loaded["ui/network/networklistener"] = {}
local polls = {}
loaded["ui/uimanager"] = {
    show = function() end, close = function() end, setDirty = function() end,
    nextTick = function(_, fn) polls[#polls + 1] = fn end,
    unschedule = function() end,
    scheduleIn = function(_, _, fn) polls[#polls + 1] = fn end,
}
loaded["ui/widget/buttondialog"] = { new = function(_, data) return data end }
loaded["ui/widget/infomessage"] = loaded["ui/widget/buttondialog"]
loaded["datastorage"] = { getDataDir = function() return "/data" end }
local links = {}
local sidecar_writes = 0
loaded["docsettings"] = { hasSidecarFile = function(_, path) return links[path] ~= nil end, open = function(_, path)
    return { readSetting = function() return links[path] end, saveSetting = function() end, flush = function() sidecar_writes = sidecar_writes + 1 end }
end }
loaded["logger"] = { warn = function() end, info = function() end, dbg = function() end }
loaded["ffi/sha2"] = { sha256 = function() return "account" end }
loaded["util"] = {
    makePath = function() return true end,
    tableEquals = function(a, b) return a == b end,
}
loaded["gettext"] = function(text) return text end
local ffi = require("ffi")
loaded["ffi/util"] = {
    runInSubProcess = function(task) task(); return 1 end,
    isSubProcessDone = function() return true end,
    df = function() return 1e12, 1e12 end,
}
-- Run the scheduled job polls until none are left.
local function settle()
    while #polls > 0 do
        local list = polls
        polls = {}
        for _, fn in ipairs(list) do fn() end
    end
end

-- The server: every cover request is recorded; scripted answers by hash.
local requests, answers = {}, {}
local catalog_books
local Transport = {
    redact = function(text) return tostring(text) end,
    catalog = function() return catalog_books end,
    cover = function(_, book, _, partial, full)
        requests[#requests + 1] = (full and "full:" or "small:") .. book.cover_hash:sub(1, 1)
        local answer = full and answers[book.cover_hash]
        if answer then return nil, answer.message, answer.failure end
        files[partial] = full and "FULL" or "SMALL"
        return true, { extension = "webp" }
    end,
    download = function(_, _, partial)
        files[partial] = "EPUB"
        return true, "epub"
    end,
}
local Model = {
    normalize = function(raw) return raw end,
    filename = function(title) return title end,
    matchLocal = function() return {} end,
}
local env = setmetatable({
    os = fake_os, io = fake_io,
    require = function(name)
        if name == "ffi" then
            return { os = "Other", cast = ffi.cast, cdef = function() end,
                C = { getpid = function() return 1 end, getppid = function() return 1 end,
                    kill = function() end } }
        end
        return require(name)
    end,
    dofile = function(path)
        if path:match("HomeModel.lua$") then return Model end
        if path:match("HomeTransport.lua$") then return Transport end
        return {}
    end,
}, { __index = _G })
local Home = setfenv(assert(loadfile(directory .. "/StorytellerHome.lua")), env)(directory)

-- ── The library ─────────────────────────────────────────────────────────
local function hash(letter) return string.rep(letter, 64) end
local dir = "/data/cache/storyteller-home/account/"
local function book(n, letter) return { uuid = "uuid-" .. n, title = "Book " .. n, cover_hash = hash(letter), file_size = 10 } end
local A, B, C = book(1, "a"), book(2, "b"), book(3, "c")
catalog_books = { A, B, C }
for _, letter in ipairs({ "a", "b", "c", "d", "e" }) do files[dir .. "covers/" .. hash(letter) .. ".webp"] = "SMALL" end
files["/Books/one.epub"] = "EPUB"
files["/Books/four.epub"] = "EPUB"
local chooser = { path = "/Books", path_items = {}, refreshPath = function() end }
local view = Home.new(chooser, function() return true end, function() end)
local state = assert(view.state, "signed in")
state.books = { A, B, C }
state.downloads = {
    ["uuid-1"] = { path = "/Books/one.epub", book = A },
    ["uuid-2"] = { path = "/Books/two.epub", book = B }, -- its file was deleted
    ["uuid-4"] = { path = "/Books/four.epub", book = book(4, "d") }, -- no longer in the catalog
}
-- Leftovers: a deleted book's copy, an older cover's copy, and files Home never wrote.
files[dir .. "covers/full/" .. hash("b") .. ".webp"] = "FULL"
files[dir .. "covers/full/" .. hash("9") .. ".jpg"] = "FULL"
files[dir .. "covers/full/notes.txt"] = "keep"
files[dir .. "covers/full/" .. hash("a"):sub(2) .. ".webp"] = "keep" -- not a cover_hash name

local function refresh()
    requests = {}
    state.last_access = nil
    view:refresh(true)
    settle()
end

-- ── A refresh: prune, then the full-size copies of downloaded books ─────
refresh()
eq(table.concat(requests, " "), "full:a full:d", "only downloads still on the Kobo get a full-size copy, after the small covers")
eq(files[dir .. "covers/full/" .. hash("a") .. ".webp"], "FULL", "the copy is named by its cover_hash")
eq(files[dir .. "covers/full/" .. hash("d") .. ".webp"], "FULL", "a download the catalog no longer lists keeps its record's cover")
eq(files[dir .. "covers/full/" .. hash("b") .. ".webp"], nil, "a deleted book's copy is removed")
eq(files[dir .. "covers/full/" .. hash("9") .. ".jpg"], nil, "a copy no download uses is removed")
eq(files[dir .. "covers/full/notes.txt"], "keep", "other files are left alone")
eq(files[dir .. "covers/full/" .. hash("a"):sub(2) .. ".webp"], "keep", "names that are not a cover_hash are left alone")
eq(files[dir .. "covers/" .. hash("b") .. ".webp"], "SMALL", "the small covers are never removed")
eq(files[dir .. "covers/full/.download"], nil, "no partial file is left")

refresh()
eq(#requests, 0, "a copy already saved is not fetched again")

-- ── A changed cover: the small cover first, then the new full-size copy ──
local A2 = book(1, "f")
catalog_books = { A2, B, C }
refresh()
eq(table.concat(requests, " "), "small:f full:f", "a changed cover gets its small cover, then its full-size copy")
eq(files[dir .. "covers/full/" .. hash("a") .. ".webp"], nil, "the old cover's copy is removed at the refresh")
eq(files[dir .. "covers/full/" .. hash("f") .. ".webp"], "FULL", "the new cover's copy is saved")

-- ── No Wi-Fi, no request ────────────────────────────────────────────────
fake_os.remove(dir .. "covers/full/" .. hash("f") .. ".webp")
connected = false
refresh()
eq(#requests, 0, "nothing is fetched without a connection")
connected = true

-- ── Failures ────────────────────────────────────────────────────────────
-- Three network failures in a row end the batch; the next refresh tries again.
local extra = {}
for i, letter in ipairs({ "1", "2", "3", "4" }) do
    local b = book(10 + i, letter)
    extra[#extra + 1] = b
    files["/Books/extra" .. i .. ".epub"] = "EPUB"
    files[dir .. "covers/" .. hash(letter) .. ".webp"] = "SMALL"
    state.downloads[b.uuid] = { path = "/Books/extra" .. i .. ".epub", book = b }
    answers[hash(letter)] = { message = "Storyteller network request failed.", failure = "offline" }
end
answers[hash("f")] = { message = "Storyteller network request failed.", failure = "offline" }
refresh()
eq(table.concat(requests, " "), "full:1 full:2 full:3", "three failures in a row end the batch")
answers[hash("1")] = { message = "Storyteller returned an invalid response body.", failure = "error" }
answers[hash("2")], answers[hash("3")], answers[hash("4")], answers[hash("f")] = nil, nil, nil, nil
refresh()
eq(table.concat(requests, " "), "full:1 full:2 full:3 full:4 full:f", "the next refresh tries again")
refresh()
eq(#requests, 0, "a cover the server refused is not asked again in this session")

-- ── A finished download fetches its full-size copy ──────────────────────
local E = book(5, "e")
state.books = { A2, B, C, E }
catalog_books = state.books
requests = {}
local signs = {}
loaded.kobo_status_sign = { show = function(sign) signs[#signs + 1] = sign end }
view:startDownload(E.uuid, state)
eq(#signs, 0, "starting a download does not show a completion sign")
settle()
check(state.downloads[E.uuid] and files[state.downloads[E.uuid].path] == "EPUB", "the download finished")
eq(#signs, 1, "the completed download shows one sign")
eq(signs[1].kind, "download", "the sign indicates a download")
eq(signs[1].detail, E.title, "tapping the sign can identify the downloaded book")
eq(table.concat(requests, " "), "full:e", "the finished download gets its full-size copy")
eq(files[dir .. "covers/full/" .. hash("e") .. ".webp"], "FULL", "and keeps it")

-- ── Sidecar-linked books: markers ───────────────────────────────────────
local G, H = book(6, "6"), book(7, "7")
links["/Books/sideloaded.epub"] = G.uuid
links["/Books/sideloaded-2.epub"] = H.uuid
state.books = { A2, B, C, E, G, H }
catalog_books = state.books
files["/Books/sideloaded.epub"] = "EPUB"
for _, letter in ipairs({ "6", "7" }) do files[dir .. "covers/" .. hash(letter) .. ".webp"] = "SMALL" end
files["/Books/sideloaded-2.epub"] = "EPUB"
local function mark(letter, path) files[dir .. "covers/full/" .. hash(letter) .. ".want"] = path end
local request = package.loaded.storyteller_home_full_covers
check(type(request) == "function", "Home offers FernStorytellerCover a way to ask")
mark("6", "/Books/sideloaded.epub")
requests = {}
connected = false
request()
settle()
eq(#requests, 0, "a marker fetches nothing offline")
connected = true
request()
request() -- asked twice in one moment: one fetch
settle()
eq(table.concat(requests, " "), "full:6", "a marked sidecar-linked book gets its full-size copy")
eq(files[dir .. "covers/full/" .. hash("6") .. ".webp"], "FULL", "and keeps it")
-- Wi-Fi connecting, and a book opening, start the fetch outside Home.
mark("7", "/Books/sideloaded-2.epub")
requests = {}
loaded["ui/network/networklistener"].onNetworkConnected({})
settle()
eq(table.concat(requests, " "), "full:7", "Wi-Fi connecting fetches a marked cover")
fake_os.remove(dir .. "covers/full/" .. hash("7") .. ".webp")
requests = {}
Home.stopCatalog()
settle()
eq(table.concat(requests, " "), "full:7", "opening a book fetches a marked cover")
-- Markers for a cover the catalog no longer lists, or a book no longer here.
mark("8", "/Books/sideloaded.epub") -- not a catalog cover
mark("5", "/Books/gone.epub") -- book removed (E's hash is also a download, so its copy stays)
files[dir .. "covers/full/" .. hash("8") .. ".webp"] = "FULL"
requests = {}
request()
settle()
eq(#requests, 0, "a marker for a cover the catalog doesn't list fetches nothing")
fake_os.remove("/Books/sideloaded-2.epub")
catalog_books = state.books
refresh()
eq(files[dir .. "covers/full/" .. hash("6") .. ".want"], "/Books/sideloaded.epub", "a live marker stays")
eq(files[dir .. "covers/full/" .. hash("6") .. ".webp"], "FULL", "and so does its copy")
eq(files[dir .. "covers/full/" .. hash("7") .. ".want"], nil, "a removed book's marker is dropped")
eq(files[dir .. "covers/full/" .. hash("7") .. ".webp"], nil, "and its copy")
eq(files[dir .. "covers/full/" .. hash("8") .. ".want"], nil, "a marker for a cover no longer listed is dropped")
eq(files[dir .. "covers/full/" .. hash("8") .. ".webp"], nil, "and its copy")
eq(files[dir .. "covers/full/" .. hash("5") .. ".want"], nil, "a marker whose book is gone is dropped")
eq(files[dir .. "covers/full/" .. hash("e") .. ".webp"], "FULL", "a download's copy stays without a marker")
links["/Books/sideloaded.epub"] = H.uuid
mark("7", "/Books/sideloaded.epub")
refresh()
eq(files[dir .. "covers/full/" .. hash("6") .. ".want"], nil, "relinking drops the old marker")
eq(files[dir .. "covers/full/" .. hash("6") .. ".webp"], nil, "the previous cover is gone even when still in the catalog")
eq(files[dir .. "covers/full/" .. hash("7") .. ".webp"], "FULL", "the new link keeps its cover")

-- A download record can still name the previous edition after Book link changes.
links["/Books/one.epub"] = B.uuid
refresh()
eq(files[dir .. "covers/full/" .. hash("f") .. ".webp"], nil, "relinking a download removes the previous cover")
eq(files[dir .. "covers/full/" .. hash("b") .. ".webp"], "FULL", "the downloaded book uses the new link")
fake_os.remove(dir .. "covers/full/" .. hash("f") .. ".webp")
refresh()
eq(#requests, 0, "the old download record never fetches the previous cover again")

loaded["apps/reader/readerui"] = { instance = { document = {file = "/Books/one.epub"}, doc_settings = {
    readSetting = function(_, key) if key == "storyteller_book_uuid" then return C.uuid end end,
} } }
refresh()
eq(files[dir .. "covers/full/" .. hash("c") .. ".webp"], "FULL", "an unsaved Book link is used for downloads")
eq(files[dir .. "covers/full/" .. hash("b") .. ".webp"], nil, "the previous link is no longer wanted")
loaded["apps/reader/readerui"] = nil

print(("storyteller-home-full-covers: %d checks, %d failures"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
