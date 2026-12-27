-- run-host:
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerHomeModel.lua
-- tier: everyday
-- Home's Last read order with the books the reader is reading in Storyteller. The real Home controller and
-- model on an invented library, from the server's list to the order on Home and the saved catalog. The files,
-- the clock, the worker process and the server are stand-ins of this test: each saved value is a copy, so what
-- a catalog holds can be compared with what the server sent. A simulation, not a result on a Kobo.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local directory = T.repo .. "/patches/storyteller-home"
local loaded, noop = package.loaded, function() end

local check, eq = T.check, T.eq
local function section(fn)
    local ok, err = pcall(fn)
    if not ok then check(false, "section stopped: " .. tostring(err)) end
end
local function uuid(n) return ("00000000-0000-4000-8000-%012d"):format(n) end

-- ── Stand-ins ───────────────────────────────────────────────────────────
local files, access, writes = {}, {}, {}
loaded["libs/libkoreader-lfs"] = { attributes = function(path, field)
    if not files[path] then return nil, "No such file", 2 end
    local all = { mode = "file", size = #files[path], access = access[path] or 1, modification = 1, change = 1 }
    if field then return all[field] end
    return all
end, dir = function() return noop end }
local registry, next_key = {}, 0
local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, inner in pairs(value) do result[key] = copy(inner) end
    return result
end
loaded.json = {
    encode = function(value) next_key = next_key + 1; registry["json" .. next_key] = copy(value); return "json" .. next_key end,
    decode = function(text) return copy(registry[text]) end,
}
local fake_io = { open = function(path, mode)
    if mode == "rb" then
        return files[path] and { read = function() return files[path] end, close = function() return true end }
    end
    return {
        write = function(_, text) files[path] = text; return true end,
        close = function() return true end,
    }
end }
local tmp, now = 0, 1000000
local fake_os = setmetatable({
    tmpname = function() tmp = tmp + 1; return "/tmp/job-" .. tmp end,
    remove = function(path) files[path] = nil; return true end,
    rename = function(from, to)
        files[to], files[from] = files[from], nil
        if not to:match("^/tmp/") then writes[#writes + 1] = to end
        return true
    end,
    time = function() now = now + 10; return now end,
}, { __index = os })
local settings = {}
G_reader_settings = { -- luacheck: ignore
    readSetting = function(_, key, default) local value = settings[key]; if value == nil then return default end; return value end,
    saveSetting = function(_, key, value) settings[key] = value end,
    nilOrTrue = function(_, key) return settings[key] ~= false end,
    isTrue = function(_, key) return settings[key] == true end,
    flipNilOrTrue = function(_, key) settings[key] = settings[key] == false end,
    flush = noop,
}
local polls, warnings, sidecar_writes = {}, {}, 0
loaded["ui/uimanager"] = { show = noop, close = noop, setDirty = noop, unschedule = noop,
    nextTick = noop, scheduleIn = function(_, _, fn) polls[#polls + 1] = fn end }
local links = {} -- path → the Storyteller id in its sidecar
loaded.docsettings = {
    hasSidecarFile = function(_, path) return links[path] ~= nil end,
    open = function(_, path) return {
        readSetting = function(_, key) return key == "storyteller_book_uuid" and links[path] or nil end,
        saveSetting = function() sidecar_writes = sidecar_writes + 1 end,
        flush = function() sidecar_writes = sidecar_writes + 1 end,
    } end,
}
local ReadHistory = { hist = {} }
loaded.readhistory = ReadHistory
loaded["ffi/utf8proc"] = { lowercase = string.lower }
local function tableEquals(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for key, value in pairs(a) do if not tableEquals(value, b[key]) then return false end end
    for key in pairs(b) do if a[key] == nil then return false end end
    return true
end
loaded.util = { fixUtf8 = function(value) return value end, makePath = noop, tableEquals = tableEquals }
loaded.datastorage = { getDataDir = function() return "/data" end }
loaded["ffi/sha2"] = { sha256 = function() return "account" end }
loaded["ffi/util"] = {
    runInSubProcess = function(task) task(); return 1 end, isSubProcessDone = function() return true end,
    fsyncOpenedFile = function() return true end, fsyncDirectory = function() return true end,
}
loaded["ui/network/manager"] = { isConnected = function() return true end, isWifiOn = function() return true end }
loaded["ui/network/networklistener"] = {}
loaded.logger = { warn = function(...) warnings[#warnings + 1] = table.concat({ ... }, " ") end, info = noop, dbg = noop }
loaded["ui/widget/buttondialog"], loaded["ui/widget/infomessage"] = {}, {}
loaded["apps/filemanager/filemanagerutil"] = { getHomeFolder = function() return "/Books" end }
loaded.gettext = function(text) return text end

local server, requests = {}, 0
local Transport = { redact = tostring, cover = noop,
    catalog = function() requests = requests + 1; return copy(server) end }
local ffi = require("ffi")
local env = setmetatable({
    io = fake_io, os = fake_os,
    require = function(name)
        if name == "ffi" then return { os = "Other", cast = ffi.cast, cdef = noop, C = { getpid = function() return 1 end } } end
        return require(name)
    end,
    dofile = function(path)
        if path:match("HomeTransport.lua$") then return Transport end
        if path:match("HomeModel.lua$") then return dofile(path) end
        return {}
    end,
}, { __index = _G })

-- ── The library ─────────────────────────────────────────────────────────
-- Hours count from one morning; the server's times are in milliseconds.
local MORNING = 1790000000
local function at(hour) return MORNING + hour * 3600 end
local function position(hour) return { timestamp = at(hour) * 1000 + 250, locator = { href = "invented" } } end
local function status(name, label) return { uuid = uuid(900), name = name, label = label or name } end
local function book(n, title, state, where)
    return { uuid = uuid(n), title = title, authors = { { name = "Mara Hallow" } }, series = {},
        readaloud = { fileSize = 100 + n, status = "ALIGNED", missing = false }, createdAt = "2026-01-0" .. n,
        status = state, position = where }
end
local Home, view, chooser, items, rebuilds
local CATALOG = "/data/cache/storyteller-home/account/catalog.json"
local function names(entries)
    local list = {}
    for _, entry in ipairs(entries) do
        list[#list + 1] = entry.text:gsub("%.epub$", "") .. (entry.storyteller_book and "*" or "")
    end
    return table.concat(list, " | ")
end
local function file(name, hour, link)
    local path = "/Books/" .. name .. ".epub"
    files[path], access[path], links[path] = "EPUB", at(hour), link and uuid(link)
    return { text = name .. ".epub", path = path, is_file = true,
        attr = { size = 4, access = at(hour), change = #items } }
end
local function start(saved)
    Home = setfenv(assert(loadfile(directory .. "/StorytellerHome.lua")), env)(directory)
    if saved then files[CATALOG] = loaded.json.encode(saved) end
    chooser = { path = "/Books", path_items = {} }
    function chooser.refreshPath()
        rebuilds = rebuilds + 1
        chooser.item_table = view:items(items)
    end
    view = Home.new(chooser, function() return true end, noop)
    chooser.item_table = view:items(items)
    rebuilds = 0
end
local function shown() return names(chooser.item_table) end
local function sync()
    writes, rebuilds = {}, 0
    view:refresh(true)
    while polls[1] do table.remove(polls, 1)() end
end
local function reset()
    files, access, links, server, items, polls, warnings = {}, {}, {}, {}, {}, {}, {}
    settings = { storyteller_home_sort = "last_read",
        storyteller_sync = { server_url = "https://fixture.invalid", auth_token = "fixture" } }
    ReadHistory.hist, requests, sidecar_writes = {}, 0, 0
end

-- ── Where the books go ──────────────────────────────────────────────────
section(function()
    reset()
    items = { file("Lanterns", 9), file("Small Weather", 5), file("Harbor", 1) }
    server = {
        book(1, "Amber", status("Reading"), position(7)),
        book(2, "Birch", status("To read"), position(20)),
        book(3, "Cedar", status("Read"), position(21)),
        book(4, "Dune", status("Reading", "Leyendo"), position(3)),
        book(5, "Elm", status("Reading")),
        book(6, "Fjord", nil, position(22)),
        book(7, "Grove"),
        book(8, "Hollow", status("Now reading", "Reading"), position(23)),
    }
    start()
    eq(shown(), "Lanterns | Small Weather | Harbor", "before the first list")
    sync()
    eq(shown(), "Lanterns | Amber* | Small Weather | Dune* | Harbor | Birch* | Cedar* | Elm* | Fjord* | Grove* | Hollow*",
        "books being read sit by time, every other server book last, by title")
    eq(requests, 1, "one request to the server")
    eq(sidecar_writes, 0, "no status and nothing else is written to a book")
    for _, item in ipairs(chooser.item_table) do
        check(item.status == nil and not (item.storyteller_book and item.storyteller_book.status),
            "no server status on an entry: " .. item.text)
    end
    -- After a restart the saved list gives the same order, with no request.
    local before = shown()
    start()
    eq(shown(), before, "the same order from the saved catalog")
    eq(requests, 1, "without asking the server")
    view:toggleServerBooks()
    eq(shown(), "Lanterns | Small Weather | Harbor", "Cloud off hides them wherever they sit")
end)

-- ── Books on the Kobo: the later of the two times ───────────────────────
section(function()
    reset()
    items = { file("Lanterns", 9), file("Small Weather", 5, 1), file("Harbor", 4, 2), file("Quiet Sea", 3, 3) }
    server = {
        book(1, "Small Weather", status("Reading"), position(2)),
        book(2, "Harbor", status("Reading"), position(11)),
        book(3, "Quiet Sea", nil, nil),
    }
    start()
    sync()
    eq(shown(), "Harbor | Lanterns | Small Weather | Quiet Sea",
        "a later time on the server moves a book up, an earlier one never moves it down")
    eq(#chooser.item_table, 4, "each book once")
    -- A download in another folder, listed by its record.
    files["/Shelf/Tern.epub"], access["/Shelf/Tern.epub"] = "EPUB", at(1)
    server[4] = book(4, "Tern", status("Reading"), position(10))
    view.state.downloads[uuid(4)] = { path = "/Shelf/Tern.epub", added_at = 1 }
    sync()
    eq(shown(), "Harbor | Tern* | Lanterns | Small Weather | Quiet Sea", "a download in another folder too")
end)

-- ── The Kobo's exact times ──────────────────────────────────────────────
section(function()
    reset()
    -- After a restart the storage has only the day of an access time: hour 0.
    items = { file("Morning", 0), file("Evening", 0) }
    ReadHistory.hist = { { file = "/Books/Evening.epub", time = at(20) }, { file = "/Books/Morning.epub", time = at(6) } }
    start()
    eq(shown(), "Morning | Evening", "without Storyteller times the order is as before")
    server = { book(1, "Amber", status("Reading"), position(8)) }
    sync()
    eq(shown(), "Evening | Amber* | Morning", "the same day: by the hour in Recently opened")
    -- Read here at 20, saved on the server at 8, then removed from the Kobo.
    files["/data/settings/fern-removed-downloads.json"] = loaded.json.encode({ books = {
        [uuid(1)] = { path = "/Books/Amber.epub", real = "/Books/Amber.epub", collections = {}, opened = at(21) } } })
    start()
    eq(shown(), "Amber* | Evening | Morning", "a removed download keeps its last reading on the Kobo")
end)

-- ── Values no server should send, and older servers and catalogs ────────
section(function()
    reset()
    items = { file("Lanterns", 9) }
    local null = function() end -- a JSON null reaches Lua as a value that isn't nil
    server = {
        book(1, "Amber", null, null), book(2, "Birch", "Reading", 5), book(3, "Cedar", status("Reading"), {}),
        book(4, "Dune", status("Reading"), { timestamp = "soon" }), book(5, "Elm", status("Reading"), { timestamp = -4 }),
        book(6, "Fjord", status(null), { timestamp = null }), book(7, "Grove", status("Reading"), { timestamp = 0 / 0 }),
        book(8, "Hollow", status("Reading"), { timestamp = math.huge }),
    }
    start()
    sync()
    eq(shown(), "Lanterns | Amber* | Birch* | Cedar* | Dune* | Elm* | Fjord* | Grove* | Hollow*",
        "missing and unusable values keep today's place")
    eq(#warnings, 0, "and raise nothing")

    -- The catalog an earlier version saved has neither value.
    reset()
    items = { file("Lanterns", 9) }
    local function old(n, title) return { uuid = uuid(n), title = title, author = "Mara Hallow", series = "",
        added_at = "2026-01-0" .. n, format = "readaloud", extension = "epub", file_size = 100 + n, readaloud_size = 100 + n } end
    start({ books = { old(1, "Amber"), old(2, "Birch") } })
    eq(shown(), "Lanterns | Amber* | Birch*", "an earlier version's catalog reads as before")
    server = { book(1, "Amber"), book(2, "Birch", status("Reading"), position(10)) }
    sync()
    eq(shown(), "Birch* | Lanterns | Amber*", "the first list from the server brings the order")
    eq(rebuilds, 1, "with one repaint")
end)

-- ── Repaints: only when the order on Home changes ───────────────────────
section(function()
    reset()
    items = { file("Lanterns", 9), file("Harbor", 1) }
    server = { book(1, "Amber", status("Reading"), position(7)), book(2, "Birch", status("To read")) }
    start()
    sync()
    local entry = chooser.item_table[2]
    sync()
    eq(rebuilds .. "," .. #writes, "0,0", "the same list: nothing repaints and nothing is saved")
    server[1].position = position(8)
    sync()
    eq(rebuilds, 0, "a new time that moves nothing repaints nothing")
    eq(writes[1], CATALOG, "it is saved")
    check(entry.storyteller_book == view.state.books[1], "Home's covers still hold the catalog's own books")
    server[1].position = position(10)
    sync()
    eq(rebuilds, 1, "a new time that moves a book repaints once")
    eq(shown(), "Amber* | Lanterns | Harbor | Birch*", "in its new place")
    server[1].status = status("Read")
    sync()
    eq(rebuilds .. " " .. shown(), "1 Lanterns | Harbor | Amber* | Birch*", "finished elsewhere: back to the end")
    server[2].title = "Birch Bay"
    sync()
    eq(rebuilds .. " " .. shown(), "1 Lanterns | Harbor | Amber* | Birch Bay*", "any other change repaints as before")
    settings.storyteller_home_sort = "title_asc"
    chooser:refreshPath()
    server[1].status, server[1].position = status("Reading"), position(12)
    sync()
    eq(rebuilds, 0, "another sort order never repaints for a time")
    settings.storyteller_home_sort = "last_read"
    chooser:refreshPath()
    eq(shown(), "Amber* | Lanterns | Harbor | Birch Bay*", "and Last read has it when it is chosen again")
end)

-- ── The other choices of Sort books ─────────────────────────────────────
section(function()
    reset()
    items = { file("Lanterns", 9), file("Harbor", 10) }
    local function orders()
        local list = {}
        for _, mode in ipairs{ "title_asc", "title_desc", "author", "series", "recently_added" } do
            settings.storyteller_home_sort = mode
            chooser:refreshPath()
            list[#list + 1] = mode .. ": " .. shown()
        end
        return table.concat(list, "\n")
    end
    server = { book(1, "Amber"), book(2, "Zephyr") }
    start()
    sync()
    local before = orders()
    eq(before, "title_asc: Harbor | Lanterns | Amber* | Zephyr*\ntitle_desc: Lanterns | Harbor | Zephyr* | Amber*\n"
        .. "author: Harbor | Lanterns | Amber* | Zephyr*\nseries: Harbor | Lanterns | Amber* | Zephyr*\n"
        .. "recently_added: Harbor | Lanterns | Zephyr* | Amber*", "local books first in every other order")
    server = { book(1, "Amber", status("Reading"), position(50)), book(2, "Zephyr", status("Reading"), position(40)) }
    sync()
    eq(orders(), before, "a status and a time change none of them")
end)

T.finish()
