-- run-host:
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerHomeModel.lua
-- covers: patches/storyteller-home/StorytellerHomeSearch.lua patches/FernStorage.lua
-- covers: patches/FernWindow.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- covers: patches/storyteller*.patch
-- tier: tools
-- Remove download (StorytellerHome.lua) on KOReader's own DocSettings, ReadCollection, ReadHistory, LuaSettings
-- and util, with the sidecar in each of KOReader's locations. The storage is a stand-in in memory that keeps
-- what a power cut would leave, so a cut is tried at every write of a removal and of the download that brings
-- the book back. The server, the worker and the dialogs are stand-ins. Every book is invented. A simulation,
-- not a result on a Kobo.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local directory, stock = T.repo .. "/patches/storyteller-home", T.stock()
local mods, noop = package.loaded, function() end

local context = ""
local function check(ok, message) return T.check(ok, context .. tostring(message)) end
local function eq(got, want, message) return T.eq(got, want, context .. tostring(message)) end
local function section(name, fn)
    context = name .. ": "
    local ok, err = xpcall(fn, debug.traceback)
    if not ok then check(false, "stopped: " .. tostring(err)) end
end

---- Storage ------------------------------------------------------------------------------------
-- disk: path → { data, kept, mtime, atime }; a folder has mode "directory". kept: what a power cut
-- leaves of a file that was written but not synced. unsynced: the renames and removals in folders
-- that were not synced since. A power cut may take them back, so the cuts are tried both ways.
local real = { open = io.open, rename = os.rename, remove = os.remove, dofile = dofile, clock = os.time }
local ROOT, CUT = "/kobo", {}
local disk, wall, steps, cut_at, off = {}, 1000000, 0, nil, false
local writes = {} -- every path changed, in order
local unsynced = {} -- { folder, undo }
local locked -- a file the storage refuses to remove
local full -- path → whether the storage refuses to write it
local failing -- path → whether a lookup there ends in an error
local unflushed -- folder → whether its flush fails
local unsaved -- file → whether its flush fails: it can be read back, but a power cut leaves a part of it
local inWorker = false -- the download's own process runs
local function onDisk(path) return type(path) == "string" and path:sub(1, #ROOT) == ROOT end
local function clean(path) return (path:gsub("/+", "/"):gsub("(.)/$", "%1")) end
local function step(path)
    if off then error(CUT, 0) end
    steps = steps + 1
    if steps == cut_at then off = true; error(CUT, 0) end
    writes[#writes + 1] = path
end
local function parent(path) return path:match("^(.*)/[^/]+$") end
local function sync(entry, path)
    -- As Linux: once a flush was refused, the next one of the same content says it worked and writes nothing.
    if unsaved and unsaved(path) then entry.lost = entry.data; return false, "Input/output error" end
    step(path)
    if entry.lost == entry.data then return true end
    if entry.kept ~= entry.data then entry.kept, entry.synced_by = entry.data, inWorker and "worker" or "Fern" end
    return true
end

io.open = function(path, mode)
    if not onDisk(path) then return real.open(path, mode) end
    path, mode = clean(path), mode or "r"
    if mode:sub(1, 1) == "r" then
        local entry = disk[path]
        if not entry or entry.mode then return nil, "No such file", 2 end
        local at = 0
        return {
            read = function(_, what)
                if type(what) == "number" then
                    if at >= #entry.data then return nil end
                    local part = entry.data:sub(at + 1, at + what)
                    at = at + #part
                    return part
                end
                local rest = entry.data:sub(at + 1)
                at = #entry.data
                return rest
            end,
            seek = function(_, _, offset) at = offset or 0; return at end,
            sync = function() return sync(entry, path) end,
            close = function() return true end,
        }
    end
    if not (disk[parent(path)] or {}).mode then return nil, "No such directory", 2 end
    step(path)
    -- As Linux: opening a file for writing empties it, also on a full disk. Only the write fails.
    local entry = { data = "", kept = "", mtime = wall, atime = wall }
    disk[path] = entry
    return {
        write = function(self, text)
            if full and full(path) then return nil, "No space left on device", 28 end
            step(path)
            entry.data = entry.data .. text
            entry.kept = entry.data:sub(1, math.floor(#entry.data / 2))
            return self
        end,
        flush = function() return true end,
        sync = function() return sync(entry, path) end,
        close = function() return true end,
    }
end
os.rename = function(from, to)
    if not onDisk(from) then return real.rename(from, to) end
    from, to = clean(from), clean(to)
    if not disk[from] then return nil, "No such file", 2 end
    if full and full(to) then return nil, "No space left on device", 28 end
    step(to)
    writes[#writes + 1] = from
    local before, entry = disk[to], disk[from]
    if not entry.mode then
        unsynced[#unsynced + 1] = { folder = parent(to), undo = function()
            if disk[to] == entry then disk[to], disk[from] = before, entry end
        end }
    end
    local moved = {}
    for path in pairs(disk) do
        if path == from or path:sub(1, #from + 1) == from .. "/" then moved[#moved + 1] = path end
    end
    for _, path in ipairs(moved) do disk[to .. path:sub(#from + 1)], disk[path] = disk[path], nil end
    return true
end
local function isEmpty(folder)
    for path in pairs(disk) do if parent(path) == folder then return false end end
    return true
end
os.remove = function(path)
    if not onDisk(path) then return real.remove(path) end
    path = clean(path)
    if not disk[path] then return nil, "No such file", 2 end
    if path == locked then return nil, "Read-only file system", 30 end
    if disk[path].mode and not isEmpty(path) then return nil, "Directory not empty", 39 end
    step(path)
    local entry = disk[path]
    if not entry.mode then
        unsynced[#unsynced + 1] = { folder = parent(path), undo = function() disk[path] = disk[path] or entry end }
    end
    disk[path] = nil
    return true
end
dofile = function(path) -- luacheck: ignore
    if not onDisk(path) then return real.dofile(path) end
    local entry = disk[clean(path)]
    if not entry or entry.mode then error("cannot open " .. path, 0) end
    return assert(loadstring(entry.data, "=" .. path))()
end
os.time = function() return wall end
os.tmpname = function() return ROOT .. "/tmp/worker" end
local lfs = {
    attributes = function(path, name)
        local entry = disk[clean(path)]
        if failing and failing(clean(path)) then return nil, "Input/output error", 5 end
        if not onDisk(path) then
            local file = real.open(path, "rb")
            if file then file:close() end
            return file and "file" or nil
        end
        if not entry then return nil, "No such file", 2 end
        local all = { mode = entry.mode or "file", size = entry.data and #entry.data or 0,
            modification = entry.mtime, access = entry.atime, change = entry.mtime }
        if name then return all[name] end
        return all
    end,
    dir = function(path)
        path = clean(path)
        if not (disk[path] or {}).mode then error("cannot open " .. path, 0) end
        local names = { ".", ".." }
        for file in pairs(disk) do if parent(file) == path then names[#names + 1] = file:match("[^/]+$") end end
        local index = 0
        return function() index = index + 1; return names[index] end, {}
    end,
    mkdir = function(path) step(clean(path)); disk[clean(path)] = { mode = "directory", mtime = wall }; return true end,
    rmdir = function(path)
        if not isEmpty(clean(path)) then return nil, "Directory not empty" end
        step(clean(path)); disk[clean(path)] = nil
        return true
    end,
    touch = function(path, access, modified)
        local entry = disk[clean(path)]
        step(clean(path))
        entry.atime, entry.mtime = access or wall, modified or wall
        return true
    end,
}
mods["libs/libkoreader-lfs"] = lfs

---- KOReader -----------------------------------------------------------------------------------
local ffi = require("ffi")
mods["ffi/utf8proc"] = { lowercase = string.lower }
mods.logger = { dbg = noop, info = noop, warn = noop, err = noop }
mods.gettext = setmetatable({ pgettext = function(_, text) return text end, ngettext = function(one) return one end },
    { __call = function(_, text) return text end })
mods.pluginloader = { getPluginInstance = noop }
mods.dbg = { guard = noop, is_on = false, v = noop }
local workers, ticks, polls, shown = {}, {}, {}, {}
local folder_syncs = {}
local ffiUtil = {
    template = function(text, ...)
        local values = { ... }
        return (text:gsub("%%(%d)", function(i) return tostring(values[tonumber(i)]) end))
    end,
    realpath = function(path) return disk[clean(path)] and clean(path) or nil end,
    basename = function(path) return path:match("[^/]+$") end,
    dirname = function(path) return parent(path) ~= "" and parent(path) or "/" end,
    joinPath = function(a, b) return a .. "/" .. b end,
    fsyncOpenedFile = function(file) return file.sync() end,
    fsyncDirectory = function(path)
        path = clean(path)
        if not disk[path] then return false end
        if not disk[path].mode then path = parent(path) end
        if unflushed and unflushed(path) then return false, "Input/output error" end
        step(path)
        for index = #unsynced, 1, -1 do
            if unsynced[index].folder == path then table.remove(unsynced, index) end
        end
        folder_syncs[#folder_syncs + 1] = { path = path, worker = inWorker }
        return true
    end,
    copyFile = function(from, to)
        local source, problem = io.open(from, "rb")
        if not source then return problem end
        local target = io.open(to, "wb")
        target:write(source:read("*a"))
        target:close()
    end,
    df = function() return 1e12, 1e12 end,
    runInSubProcess = function(task)
        workers[#workers + 1], inWorker = task, true
        local ok, problem = pcall(task)
        inWorker = false
        if not ok then error(problem, 0) end
        return #workers
    end,
    isSubProcessDone = function() return true end,
}
-- The stock helpers that KOReader's serializer needs.
do
    local file = assert(real.open(stock .. "/ffi/util.lua", "rb"))
    local text = file:read("*a")
    file:close()
    local first = assert(text:find("local function __genOrderedIndex(t)", 1, true), "orderedPairs moved")
    local last = assert(text:find("--[[--\nThe util.template function", first, true), "orderedPairs changed")
    assert(loadstring("local util = ...\n" .. text:sub(first, last - 1)))(ffiUtil)
end
mods["ffi/util"] = ffiUtil
mods.datastorage = {
    getDataDir = function() return ROOT .. "/fern" end,
    getSettingsDir = function() return ROOT .. "/fern/settings" end,
    getHistoryDir = function() return ROOT .. "/fern/history" end,
    getDocSettingsDir = function() return ROOT .. "/fern/docsettings" end,
    getDocSettingsHashDir = function() return ROOT .. "/fern/hashdocsettings" end,
}
mods["document/documentregistry"] = { hasProvider = function() return true end }
mods.datetime = { secondsToDateTime = function(seconds) return tostring(seconds) end }
mods["ui/widget/buttondialog"] = { new = function(_, data) return data end }
mods["ui/widget/infomessage"] = { new = function(_, data) data.notice = true; return data end }
mods["ui/network/manager"] = { isConnected = function() return true end, isWifiOn = function() return true end }
mods["ui/uimanager"] = { setDirty = noop, close = noop, unschedule = noop,
    show = function(_, widget) shown[#shown + 1] = widget end,
    nextTick = function(_, fn) ticks[#ticks + 1] = fn end,
    scheduleIn = function(_, _, fn) polls[#polls + 1] = fn end }
-- The stock JSON module needs a compiled library. This one also refuses a file that was cut.
mods.json = {
    encode = function(value) return "return " .. require("dump")(value) end,
    decode = function(text)
        local value = setfenv(assert(loadstring(text)), {})()
        assert(type(value) == "table", "no JSON object")
        return value
    end,
}
local util = require("util")
local sha256 = require("ffi/sha2").sha256
local LuaSettings = require("luasettings")
-- FernStorage.lua asks. Its window is a stand-in that keeps the text and the main action. The stand-ins go again
-- once it is loaded: Home's own notices are plain messages here.
local drawing = {}
for _, name in ipairs{ "ui/font", "ui/widget/textboxwidget", "ui/widget/textwidget", "ui/time", "device", "kobo_theme" } do
    if not mods[name] then mods[name], drawing[name] = {}, true end
end
mods.fern_window, drawing.fern_window = {
    primary = function(label, run) return { label = label, run = run } end,
    frame = function(data)
        return { question = true, text = data.title .. "\n\n" .. data.body,
            ok_text = data.actions[2].label, ok_callback = data.actions[2].run }
    end,
    notice = function(data)
        shown[#shown + 1] = { notice = true, text = data.text }
        return shown[#shown]
    end,
}, true
dofile((arg[0]:match(".*/") or "./") .. "../../patches/FernStorage.lua")
for name in pairs(drawing) do mods[name] = nil end

---- The library --------------------------------------------------------------------------------
local BOOKS = ROOT .. "/Books"
local function uuid(n) return ("%08x-0000-4000-8000-000000000000"):format(n) end
local function epub(n) return ("EPUB invented book %d\n"):format(n):rep(200) end
local books, server = {}, {}
local function catalog(n, title, bytes)
    server[uuid(n)] = bytes
    books[n] = { uuid = uuid(n), title = title, author = "Mara Hallow", series = "", added_at = "",
        format = "readaloud", extension = "epub", file_size = #bytes }
end
local Transport = {
    redact = tostring,
    catalog = function() return nil, "not asked here", "offline" end,
    download = function(_, book, partial)
        local file = assert(io.open(partial, "wb"))
        file:write(server[book.uuid]) -- as the real transport: nothing syncs it here
        file:close()
        file = assert(io.open(partial .. ".resume", "wb"))
        file:write("checkpoint")
        file:close()
        return true, book.extension
    end,
}
local env = setmetatable({
    require = function(name)
        if name == "ffi" then
            return { os = "Other", cast = ffi.cast, cdef = noop, C = { getpid = function() return 1 end, kill = noop } }
        end
        return require(name)
    end,
    dofile = function(path)
        if path:match("HomeTransport.lua$") then return Transport end
        if path:match("HomeSearch.lua$") then return {} end
        return dofile(path)
    end,
}, { __index = _G })

local DocSettings, ReadCollection, ReadHistory, BookList, view, audio
local chooser = { path = BOOKS, ui = {}, path_items = {}, refreshPath = noop }
local settings -- KOReader's global settings, kept across starts
local function runTicks()
    local list = ticks
    ticks = {}
    for _, fn in ipairs(list) do fn() end
end
local function openHome()
    view = env.Home.new(chooser, function() return true end, function() return audio end)
    view.refresh = noop
    view.state.books = books
end
-- Fern starts from what the storage holds.
-- refused: a storage that is still full, see full.
local function start(refused)
    cut_at, off, locked, audio, full, failing, unflushed, unsaved = nil, false, nil, nil, refused, nil, nil, nil
    ticks, polls, shown, workers = {}, {}, {}, {}
    G_reader_settings = LuaSettings:extend{ data = settings } -- luacheck: ignore
    G_reader_settings.flush = noop
    BookList = { book_info_cache = {}, getBookStatus = noop }
    function BookList.resetBookInfoCache(file) BookList.book_info_cache[file] = nil end
    mods["ui/widget/booklist"], mods["apps/reader/readerui"] = BookList, nil
    mods["ui/network/networklistener"] = {}
    mods.docsettings, mods.readcollection, mods.readhistory = nil, nil, nil
    DocSettings, ReadCollection, ReadHistory = require("docsettings"), require("readcollection"), require("readhistory")
    env.Home = setfenv(assert(loadfile(directory .. "/StorytellerHome.lua")), env)(directory)
    openHome()
    runTicks()
end
-- taken_back: the renames and removals the storage had not synced are undone.
-- all_written: the storage had written every file by itself just before. Returns
-- whether Small Weather is there when Fern starts.
local function powerCut(taken_back, all_written)
    for index = taken_back and #unsynced or 0, 1, -1 do unsynced[index].undo() end
    unsynced = {}
    for _, entry in pairs(disk) do
        if all_written then entry.kept = entry.data else entry.data = entry.kept end
    end
    wall = wall + 5
    local here = disk[BOOKS .. "/Small Weather.epub"] ~= nil
    start()
    return here
end
local function put(path, data)
    util.makePath(parent(path))
    disk[path] = { data = data, kept = data, mtime = wall, atime = wall }
end
-- Home's own list, and how it shows a book.
local function onHome(n)
    local items = {}
    for path, entry in pairs(disk) do
        if parent(path) == chooser.path and entry.data and path:match("%.epub$") then
            items[#items + 1] = { text = path:match("[^/]+$"), path = path, is_file = true, attr = lfs.attributes(path) }
        end
    end
    local found
    for _, item in ipairs(view:items(items)) do
        if item.storyteller_uuid == uuid(n) then
            assert(not found, "one book, one cover")
            found = (item.storyteller_book and not item.storyteller_local) and "available" or "here"
        end
    end
    return found
end
local function download(n)
    view:startDownload(uuid(n), view.state)
    local list = polls
    polls = {}
    for _, fn in ipairs(list) do fn() end
end

local SMALL, LARGE = BOOKS .. "/Small Weather.epub", BOOKS .. "/The Quiet Sea.epub"
local ANNOTATIONS = {
    { page = "/body/p[3]", pos0 = "/body/p[3].0", pos1 = "/body/p[3].9", drawer = "lighten", text = "a calm bay" },
    { page = "/body/p[7]", pos0 = "/body/p[7].0", pos1 = "/body/p[7].4", drawer = "underscore", text = "rain",
        note = "Ask Rowan" },
    { page = "/body/p[9]", text = "in Chapter 2" }, -- a bookmark
}
-- "legacy" is KOReader's old history folder, where a book not opened for years still has its sidecar.
-- A fresh Kobo with two Storyteller books downloaded by Home itself, read, marked and collected.
local function library(location, options)
    disk, wall, writes = {}, wall + 1000, {}
    cut_at, off, locked, full, failing, unflushed, unsaved = nil, false, nil, nil, nil, nil, nil
    disk[ROOT] = { mode = "directory" }
    settings = { document_metadata_folder = location ~= "legacy" and location or "doc", storyteller_home_sort = "last_read",
        storyteller_sync = { server_url = "https://fixture.invalid", auth_token = "one", sync_forward = 1 } }
    for key, value in pairs(options or {}) do settings[key] = value end
    for _, folder in ipairs{ BOOKS, ROOT .. "/tmp", ROOT .. "/fern/settings" } do util.makePath(folder) end
    if location == "hash" then util.makePath(ROOT .. "/fern/hashdocsettings") end
    books, server = {}, {}
    catalog(1, "Small Weather", epub(1))
    catalog(2, "The Quiet Sea", epub(2))
    chooser.path = BOOKS
    start()
    download(1)
    download(2)
    for n, path in ipairs{ SMALL, LARGE } do
        assert(disk[path], "Home downloaded the book")
        wall = wall + 100
        ReadHistory:addItem(path, wall)
        local doc = DocSettings:open(path)
        doc:delSetting("storyteller_first_open")
        doc:saveSetting("last_xpointer", "/body/p[" .. n .. "8].0")
        doc:saveSetting("percent_finished", 0.63)
        doc:saveSetting("annotations", ANNOTATIONS)
        doc:saveSetting("summary", { status = n == 1 and "abandoned" or "complete", modified = "2026-12-01" })
        doc:flush()
    end
    put(ROOT .. "/tmp/art.png", "an invented cover")
    assert(DocSettings:flushCustomCover(SMALL, ROOT .. "/tmp/art.png"))
    wall = wall + 100
    ReadHistory:addItem(put(BOOKS .. "/Harbor Letters.epub", epub(9)) or BOOKS .. "/Harbor Letters.epub", wall)
    ReadCollection:addCollection("Winter")
    for _, path in ipairs{ LARGE, SMALL, BOOKS .. "/Harbor Letters.epub" } do ReadCollection:addItem(path, "Winter") end
    ReadCollection:addItem(SMALL, "favorites")
    ReadCollection:addCollection("Tides") -- it never holds the book
    ReadCollection:addItem(LARGE, "Tides")
    ReadCollection:write()
    if location == "legacy" then
        util.makePath(ROOT .. "/fern/history")
        for _, path in ipairs{ SMALL, LARGE } do
            local file = DocSettings:findSidecarFile(path)
            local old = DocSettings:getHistoryPath(path)
            disk[old], disk[file], disk[file .. ".old"] = disk[file], nil, nil
            disk[old].mtime = ReadHistory.hist[ReadHistory:getIndexByFile(path)].time
        end
    end
    for _, entry in pairs(disk) do entry.kept = entry.data end -- long since on the storage
    unsynced = {}
    wall = wall + 100
    start()
    writes = {}
end
local function sidecars()
    local list = {}
    for path, entry in pairs(disk) do
        if path:find("%.sdr/") or path:find("%.sdr$") or path:find("/fern/history/", 1, true) then
            list[path] = entry.mode or entry.data .. "@" .. entry.mtime
        end
    end
    return list
end
local function sameFiles(before, message)
    local now = sidecars()
    for path, value in pairs(before) do eq(now[path], value, message .. ", " .. path) end
    for path in pairs(now) do check(before[path], message .. ": nothing added, " .. path) end
end
local function sidecarWrites()
    for _, path in ipairs(writes) do if path:find("%.sdr") then return path end end
end
local function order(name)
    if not ReadCollection.coll[name] then return "no such collection" end
    local list = {}
    for _, item in ipairs(ReadCollection:getOrderedCollection(name)) do list[#list + 1] = item.text end
    return table.concat(list, " | ")
end
local function history()
    local list = {}
    for _, item in ipairs(ReadHistory.hist) do
        list[#list + 1] = item.file:match("[^/]+$") .. "@" .. item.time .. (item.dim and " (gone)" or "")
    end
    return table.concat(list, " | ")
end
-- Everything the reader made with Small Weather, one check for each.
local function everythingBack(kept, message)
    local doc = DocSettings:open(SMALL)
    check(disk[SMALL] and disk[SMALL].data == server[uuid(1)], message .. ": the whole file")
    eq(doc:readSetting("last_xpointer"), "/body/p[18].0", message .. ": Reading position")
    eq(doc:readSetting("percent_finished"), 0.63, message .. ": Reading position, percent")
    local marks = doc:readSetting("annotations") or {}
    eq(#marks, 3, message .. ": annotations")
    eq((marks[2] or {}).note, "Ask Rowan", message .. ": annotations, the note")
    eq((marks[1] or {}).drawer, "lighten", message .. ": highlights")
    eq((marks[3] or {}).page, "/body/p[9]", message .. ": bookmarks")
    eq((doc:readSetting("summary") or {}).status, "abandoned", message .. ": Reading status")
    eq(doc:readSetting("storyteller_first_open"), nil, message .. ": not a first opening")
    local cover = DocSettings:findCustomCoverFile(SMALL)
    eq(cover and disk[cover] and disk[cover].data, "an invented cover", message .. ": custom cover")
    eq(order("Winter"), "The Quiet Sea.epub | Small Weather.epub | Harbor Letters.epub", message .. ": collections")
    check(ReadCollection:isFileInCollection(SMALL, "favorites"), message .. ": favorites")
    eq(history(), kept.history, message .. ": Recently opened")
    eq(onHome(1), "here", message .. ": on Home")
    eq(disk[ROOT .. "/fern/settings/fern-removed-downloads.json"], nil, message .. ": no note is left")
end
local function ask(path, title)
    shown = {}
    view:removeDownload(path or SMALL, title or "Small Weather")
    return shown[#shown]
end
local function remove()
    local question = ask()
    assert(question and question.question, "Remove download asks first")
    question.ok_callback()
end

local NOTE = ROOT .. "/fern/settings/fern-removed-downloads.json"
local function offered(path) local book = view:downloadedBook(path); return book and book.uuid end

local function syncRemoved(replaced)
    library("hash")
    package.path = T.use("build")("storyteller-sync") .. "/?.lua;" .. package.path
    local saved_catalog, saved_api, saved_link, saved_socket, saved_sync =
        Transport.catalog, mods.StorytellerApi, mods.StorytellerBookLink, mods.socket, mods.StorytellerBookSync
    local function locator(progress)
        return { href = "part.xhtml", locations = { totalProgression = progress } }
    end
    local position = { locator = locator(0.1), timestamp = (wall - 10) * 1000 }
    local sent = 0
    mods.StorytellerApi = {
        getPosition = function() return true, position, 200 end,
        updatePosition = function(_, _, _, id, place, stamp)
            assert(id == uuid(1) and stamp > position.timestamp)
            sent = sent + 1
            position = { locator = place, timestamp = stamp }
            return true, {}, 200
        end,
    }
    local saved_device, saved_job = mods.device, mods.StorytellerBookmarkJob
    mods.device, mods.StorytellerBookmarkJob = {}, {}
    mods.StorytellerBookLink = {}
    mods.socket = { gettime = function() return wall end }
    local Sync = require("StorytellerBookSync")
    local doc = DocSettings:open(SMALL)
    assert(doc:readSetting("storyteller_book_uuid") == uuid(1), "the download has a Book link")
    local xpointer = doc:readSetting("last_xpointer")
    local plugin = { settings = settings.storyteller_sync, ui = { document = { file = SMALL },
        doc_settings = doc, rolling = { xpointer = xpointer } } }
    -- The close has a confirmed earlier bookmark and a new local place it could not send.
    Sync:new(plugin):leavePlace({ account = Sync.accountOf(plugin.settings), uuid = uuid(1),
        position = position.locator, remote = position }, locator(0.63))
    doc:flush()
    assert((settings.storyteller_waiting or {})[uuid(1)] == SMALL, "the close queued its position")
    assert(#Sync.waitingPlaces(plugin.settings, noop) == 1, "the position is eligible before removal")
    remove()
    start()
    assert(disk[NOTE] and not disk[SMALL] and not DocSettings:hasSidecarFile(SMALL),
        "the note protects the hash sidecar, but stock cannot find it by path after restart")
    Transport.catalog = function()
        local raw = {}
        for n, book in ipairs(books) do
            raw[n] = { uuid = book.uuid, title = book.title, ebook = { fileSize = book.file_size } }
        end
        return raw
    end
    local function sync()
        view.refresh = nil
        view:refresh(true)
        for _ = 1, 6 do
            if #polls == 0 then break end
            local pending = polls
            polls = {}
            for _, fn in ipairs(pending) do fn() end
        end
        assert(#polls == 0 and view:catalogStatus() == "ready", "Sync completed")
    end
    sync()
    eq((settings.storyteller_waiting or {})[uuid(1)], SMALL, "Sync retains the waiting position while the book is away")
    eq(sent, 0, "no position is written while the settings are inaccessible")
    if replaced then
        put(SMALL, epub(3))
        start()
        local other = DocSettings:open(SMALL)
        other:saveSetting("storyteller_book_uuid", uuid(3))
        other:flush()
        assert(DocSettings:hasSidecarFile(SMALL))
        sync()
        eq((settings.storyteller_waiting or {})[uuid(1)], SMALL, "a replacement's sidecar cannot clear the waiting position")
        eq(sent, 0, "the replacement sends nothing")
        -- A new sign-in has no download record claiming the occupied path.
        settings.storyteller_sync.auth_token = "two"
        openHome()
    end
    download(1)
    local path = view.state.downloads[uuid(1)].path
    eq(path ~= SMALL, replaced, "only an occupied path needs another name")
    eq(DocSettings:open(path):readSetting("last_xpointer"), xpointer, "the book keeps its local place")
    assert(DocSettings:hasSidecarFile(path))
    settings.storyteller_sync.auth_token = "one"
    start()
    sync()
    sync()
    eq(sent, 1, "Sync saves the waiting position once after downloading the book again")
    eq(position.locator.locations.totalProgression, 0.63, "Storyteller has the newer place")
    Transport.catalog, mods.StorytellerApi, mods.StorytellerBookLink, mods.socket, mods.StorytellerBookSync =
        saved_catalog, saved_api, saved_link, saved_socket, saved_sync
    mods.device, mods.StorytellerBookmarkJob = saved_device, saved_job
end
section("Sync with settings stored by content after Remove download", function() syncRemoved(false) end)
section("Sync with another book at the removed download's path", function() syncRemoved(true) end)

---- A removal and the way back, with the sidecar in each location --------------------------------
for _, location in ipairs{ "doc", "dir", "hash", "legacy" } do
    for _, autoremove in ipairs{ false, true } do
        section("sidecar in " .. location .. (autoremove and ", KOReader forgets deleted books" or ""), function()
            library(location, { autoremove_deleted_items_from_history = autoremove or nil })
            local kept = { history = history() }
            local before = sidecars()
            check(next(before) ~= nil, "there is a sidecar")
            local question = ask()
            eq(question.text, "Remove the download of “Small Weather”?\n\nThis frees about 4\u{A0}kB. "
                .. "Your reading progress, notes, highlights and collections stay. The book stays in Storyteller. "
                .. "Download it again over Wi-Fi (4\u{A0}kB).", "the question")
            eq(question.ok_text, "Remove", "its button")
            check(disk[SMALL] ~= nil and #writes == 0, "nothing happens before the answer")
            question.ok_callback()
            eq(disk[SMALL], nil, "the book file is gone")
            sameFiles(before, "the sidecar while the book is away")
            eq(sidecarWrites(), nil, "nothing wrote to a sidecar")
            eq(onHome(1), "available", "the cover shows it as available for download")
            eq(onHome(2), "here", "the other book stays")
            eq(order("Winter"), "The Quiet Sea.epub | Harbor Letters.epub", "a collection lists no book that is away")
            check(G_reader_settings:readSetting("lastfile") ~= SMALL, "Continue reading does not offer it")
            -- A restart, another folder on screen and a new sign-in, then the download.
            settings.storyteller_sync.auth_token = "two"
            start()
            eq(onHome(1), "available", "after a restart and a new sign-in")
            sameFiles(before, "the sidecar after a restart")
            util.makePath(BOOKS .. "/Other")
            chooser.path = BOOKS .. "/Other"
            wall, writes = wall + 500, {}
            download(1)
            chooser.path = BOOKS
            everythingBack(kept, "downloaded again")
            sameFiles(before, "the sidecar of the returned book")
            eq(sidecarWrites(), nil, "the download wrote to no sidecar")
            eq(disk[BOOKS .. "/Other/Small Weather.epub"], nil, "nothing in the folder on screen")
            for path in pairs(disk) do
                check(not path:find("/.storyteller-", 1, true) and not path:find("/finished-", 1, true),
                    "no partial, checkpoint or finished note is left, " .. path)
            end
            start()
            everythingBack(kept, "after one more restart")
        end)
    end
end

---- An interruption at every write ---------------------------------------------------------------
-- Every file with the book's title, a second copy under another name included.
local function copies()
    local count = 0
    for path in pairs(disk) do if path:find("/Small Weather[^/]*%.epub$") then count = count + 1 end end
    return count
end
-- The collections as the storage has them, not as this session remembers them.
local COLLECTIONS = ROOT .. "/fern/settings/collection.lua"
local function storedOrder(name)
    local ok, saved = pcall(dofile, COLLECTIONS)
    if not ok or type(saved) ~= "table" then return "no readable file" end
    local list, names = saved[name] or {}, {}
    table.sort(list, function(a, b) return a.order < b.order end)
    for _, item in ipairs(list) do names[#names + 1] = item.file:match("[^/]+$") end
    return table.concat(names, " | ")
end
local function collectionsStored(message)
    eq(storedOrder("Winter"), "The Quiet Sea.epub | Small Weather.epub | Harbor Letters.epub", message .. ": Winter on storage")
    eq(storedOrder("favorites"), "Small Weather.epub", message .. ": favorites on storage")
    eq(storedOrder("Tides"), "The Quiet Sea.epub", message .. ": a collection without the book on storage")
end
-- Either the whole file is here with everything, or none is and the next download brings it all.
local function afterCut(kept, here)
    if here then
        eq(view:downloadBadge(uuid(1)), nil, "the file is whole: nothing downloads it again")
        everythingBack(kept, "the file is whole")
    else
        -- The queue may have started it again by itself.
        if view:downloadBadge(uuid(1)) then
            local list = polls
            polls = {}
            for _, fn in ipairs(list) do fn() end
        else
            eq(onHome(1), "available", "no file: available for download")
            download(1)
        end
        everythingBack(kept, "downloaded after the cut")
    end
    eq(copies(), 1, "one copy of the book")
    start() -- from storage alone
    everythingBack(kept, "one more start")
    collectionsStored("one more start")
end
for _, location in ipairs{ "doc", "dir", "hash", "legacy" } do
    for _, autoremove in ipairs{ false, true } do
        section("cut, sidecar in " .. location .. (autoremove and ", KOReader forgets deleted books" or ""), function()
            local options = { autoremove_deleted_items_from_history = autoremove or nil }
            local function fresh()
                library(location, options)
                -- A collection changed just before: KOReader has no second copy of it yet.
                ReadCollection:addCollection("New shelf")
                ReadCollection:addItem(LARGE, "New shelf")
                ReadCollection:write()
            end
            fresh()
            steps = 0
            remove()
            local removal = steps
            steps = 0
            download(1)
            local back = steps
            check(removal > 4 and back > 4, "there are writes to cut")
            local whole, gone, open_work = 0, 0, false
            for turn = 2, 2 * (removal + back) + 1 do
                local cut, taken_back = math.floor(turn / 2), turn % 2 == 1
                context = ("cut at write %d of %d+%d, sidecar in %s%s%s: "):format(cut, removal, back, location,
                    autoremove and ", KOReader forgets deleted books" or "",
                    taken_back and ", unsynced renames and removals taken back" or "")
                if not taken_back or open_work then
                    fresh()
                    local kept, before = { history = history() }, sidecars()
                    if cut > removal then remove() end
                    steps, cut_at = 0, cut > removal and cut - removal or cut
                    if cut > removal then pcall(download, 1) else pcall(remove) end
                    check(off, "the cut happened")
                    open_work = #unsynced > 0
                    local here = powerCut(taken_back)
                    if here then whole = whole + 1 else gone = gone + 1 end
                    sameFiles(before, "the sidecar after the cut")
                    afterCut(kept, here)
                    eq(order("favorites"), "Small Weather.epub", "favorites")
                    eq(order("New shelf"), "The Quiet Sea.epub", "the newest collection")
                    eq(storedOrder("New shelf"), "The Quiet Sea.epub", "the newest collection on storage")
                    eq(disk[LARGE] and disk[LARGE].data, epub(2), "the other book")
                end
            end
            check(whole > 0 and gone > 0, "cuts before and after the file went")
        end)
    end
end

section("the collections file can't be read when a book returns", function()
    local whole
    for what, damage in pairs{
        ["cut off, with a whole second copy"] = function() disk[COLLECTIONS].data = whole:sub(1, math.floor(#whole / 2)) end,
        ["empty, with a whole second copy"] = function() disk[COLLECTIONS].data = "" end,
        ["gone, with a whole second copy"] = function() disk[COLLECTIONS] = nil end,
    } do
        for _, refused in ipairs{ false, true } do
            context = "the collections file is " .. what .. (refused and ", and can't be written: " or ": ")
            library("doc")
            local kept = { history = history() }
            remove()
            whole = disk[COLLECTIONS].data
            put(COLLECTIONS .. ".old", whole)
            damage()
            for _, entry in pairs(disk) do entry.kept = entry.data end
            start()
            if refused then
                full = function(path) return path:find(COLLECTIONS, 1, true) == 1 end
                download(1)
                check(disk[NOTE], "the note stays")
                eq(disk[COLLECTIONS .. ".old"].data, whole, "the good copy stays")
                start()
            else
                download(1)
            end
            everythingBack(kept, "the book is back")
            collectionsStored("the book is back")
            start()
            everythingBack(kept, "one more start")
            collectionsStored("one more start")
        end
    end
end)

section("the power goes a second time, with a collections file cut off by the first", function()
    for _, age in ipairs{ 0, 100 } do -- KOReader keeps a file older than a minute as its second copy, whatever is in it
        local at, more = 0, true
        while more do
            at = at + 1
            for _, taken_back in ipairs{ false, true } do
                context = ("the broken file is %d s old, cut at write %d of the return%s: "):format(age, at,
                    taken_back and ", unsynced renames and removals taken back" or "")
                library("doc")
                local kept = { history = history() }
                remove()
                local whole = disk[COLLECTIONS].data
                put(COLLECTIONS .. ".old", whole)
                put(COLLECTIONS, whole:sub(1, math.floor(#whole / 2)))
                for _, entry in pairs(disk) do entry.kept = entry.data end
                unsynced = {}
                start()
                wall = wall + age
                steps, cut_at = 0, at
                pcall(download, 1)
                more = more and off
                afterCut(kept, powerCut(taken_back))
            end
        end
        check(at > 20, "there were writes to cut")
    end
end)

section("no collections file at all", function()
    for _, broken in ipairs{ false, true } do
        context = (broken and "neither collections file can be read" or "a new Kobo has no collections file") .. ": "
        library("doc")
        remove()
        disk[COLLECTIONS], disk[COLLECTIONS .. ".old"] = nil, nil
        if broken then put(COLLECTIONS, "return {"); put(COLLECTIONS .. ".old", "") end
        start()
        download(1)
        eq(disk[NOTE], nil, "the book is back and its note is gone")
        eq(storedOrder("favorites"), "Small Weather.epub", "favorites on storage")
        start()
        eq(order("favorites"), "Small Weather.epub", "favorites after one more start")
    end
end)

---- A storage that fails without a power cut -------------------------------------------------------
section("a lookup that fails is no free name", function()
    for _, place in ipairs{ "the noted path", "another folder" } do
        context = "a lookup that fails, " .. place .. ": "
        library("doc")
        local before, theirs = sidecars(), SMALL
        if place == "the noted path" then
            remove()
        else -- a first download, to a folder that has the reader's file of that name
            util.makePath(BOOKS .. "/Other")
            theirs, chooser.path = BOOKS .. "/Other/Third Tide.epub", BOOKS .. "/Other"
            catalog(3, "Third Tide", epub(3))
        end
        local n = place == "the noted path" and 1 or 3
        put(theirs, "a file of the reader's own")
        failing, shown = function(path) return path == theirs end, {}
        download(n)
        failing = nil
        eq(disk[theirs] and disk[theirs].data, "a file of the reader's own", "the reader's file")
        eq(shown[#shown] and shown[#shown].text, "Couldn’t save the downloaded book.", "the usual message")
        eq(view.state.downloads[uuid(n)] and view.state.downloads[uuid(n)].path, n == 1 and SMALL or nil, "no new record")
        sameFiles(before, "the sidecars")
        eq(disk[NOTE] ~= nil, n == 1, "the note of a removed book stays")
        local partial = false
        for path in pairs(disk) do partial = partial or path:find("/.storyteller-", 1, true) ~= nil end
        check(partial, "the partial stays for the next tap")
    end
end)

section("the noted folder can't be looked up", function()
    library("doc")
    local kept = { history = history() }
    remove()
    util.makePath(BOOKS .. "/Other")
    chooser.path, books[1].title = BOOKS .. "/Other", "Smaller Weather"
    failing, shown = function(path) return path == BOOKS end, {}
    download(1)
    failing = nil
    eq(shown[#shown] and shown[#shown].text, "Couldn’t save the downloaded book.", "the usual message")
    check(disk[NOTE], "the note stays")
    chooser.path = BOOKS
    download(1)
    everythingBack(kept, "the next tap, at its own path")
end)

section("a list that could not be written is no saved list", function()
    for _, location in ipairs{ "doc", "dir", "hash", "legacy" } do
        for what, file in pairs{ collections = "/settings/collection.lua$", ["Recently opened"] = "/fern/history.lua$" } do
            context = what .. " can't be written, sidecar in " .. location .. ": "
            -- With books in its old history folder, KOReader writes Recently opened itself while it loads the
            -- list, in place and before Fern: a full disk then costs the list without Fern. There, only
            -- Fern's own copy is refused.
            if location == "legacy" and what == "Recently opened" then file = "/fern/history.lua.new$" end
            local function refuse(path) return path:find(file) end
            library(location)
            local kept = { history = history() }
            remove()
            -- Fern stops after the file went to its place, so the next start both finishes
            -- the queue and settles the notes: two tries in one run.
            view:startDownload(uuid(1), view.state)
            check(disk[SMALL] and disk[NOTE], "the file is in its place, not recorded yet")
            start(refuse)
            check(disk[NOTE], "the note stays while a list isn't written")
            eq(offered(SMALL), nil, "no Remove download until the lists of the returned book are saved")
            start()
            everythingBack(kept, "the next start")
            eq(offered(SMALL), uuid(1), "and Remove download is back")
            start()
            everythingBack(kept, "and the one after it")
        end
    end
end)

section("a note whose folder did not reach the storage", function()
    for _, others in ipairs{ false, true } do
        context = "the note's folder can't be flushed" .. (others and ", another book is away: " or ": ")
        library("doc")
        if others then ask(LARGE, "The Quiet Sea").ok_callback() end
        local kept, before = { history = history() }, sidecars()
        local collected = order("Winter")
        unflushed, shown = function(folder) return folder == ROOT .. "/fern/settings" end, {}
        remove()
        eq(shown[#shown].text, "Couldn’t remove the download.", "a plain message")
        unflushed = nil
        eq(disk[SMALL] and disk[SMALL].data, epub(1), "the book file stays")
        sameFiles(before, "the sidecar")
        eq(order("Winter"), collected, "collections")
        eq(history(), kept.history, "Recently opened")
        eq(offered(SMALL), uuid(1), "it can be tried again")
        eq(disk[NOTE] ~= nil, others, "only the note of a book that is away")
        start()
        eq(offered(SMALL), uuid(1), "also after a restart")
        eq(order("Winter"), collected, "collections after a restart")
    end
end)

section("the collections did not reach the storage", function()
    local file, folder = ROOT .. "/fern/settings/collection.lua", ROOT .. "/fern/settings"
    for what, refuse in pairs{
        ["every flush of the collections file fails"] = function() unsaved = function(path) return path == file end end,
        ["only the first flush of the collections file fails"] = function()
            local first = true
            unsaved = function(path)
                if path ~= file then return false end
                local refused = first
                first = false
                return refused
            end
        end,
        ["no flush of the collections or a copy of them succeeds"] = function()
            unsaved = function(path) return path:find(file, 1, true) == 1 end
        end,
        ["the flush of the last copy of the collections fails"] = function()
            unsaved = function(path) return path == file .. ".new" end
        end,
        ["the folder of the collections can't be flushed"] = function()
            unflushed = function(path) return path == folder end
        end,
    } do
        for _, taken_back in ipairs{ false, true } do
            context = what .. ", then a power cut" .. (taken_back and ", unsynced renames and removals taken back: " or ": ")
            library("doc")
            local kept = { history = history() }
            remove()
            refuse()
            download(1)
            check(disk[SMALL], "the book is back on the Kobo")
            powerCut(taken_back)
            everythingBack(kept, "after the power cut")
        end
    end
end)

-- The storage refuses one thing and the power goes at any write: of the removal, or of the way back.
section("refused, and then a power cut", function()
    local list, recent = ROOT .. "/fern/settings/collection.lua", ROOT .. "/fern"
    for what, refuse in pairs{
        ["the collections' own flush"] = function() unsaved = function(path) return path == list end end,
        ["the flush of the collections' copy"] = function() unsaved = function(path) return path == list .. ".new" end end,
        ["writing Recently opened"] = function() full = function(path) return path:find("/fern/history.lua", 1, true) end end,
        ["the flush of Recently opened"] = function() unsaved = function(path) return path:find("/fern/history.lua", 1, true) end end,
        ["the flush of Recently opened's folder"] = function() unflushed = function(path) return path == recent end end,
    } do
        -- In both, the entry leaves Recently opened before the book goes.
        local location = what:find("Recently opened", 1, true) and "legacy" or "doc"
        local options = { autoremove_deleted_items_from_history = location == "doc" or nil }
        for _, way in ipairs{ "removal", "return" } do
            local at, more = 0, true
            while more do
                at = at + 1
                for _, taken_back in ipairs{ false, true } do
                    context = ("%s is refused, cut at write %d of the %s, sidecar in %s%s: "):format(what, at, way, location,
                        taken_back and ", unsynced renames and removals taken back" or "")
                    library(location, options)
                    local kept, before = { history = history() }, sidecars()
                    if way == "return" then remove() end
                    refuse()
                    steps, cut_at = 0, at
                    if way == "return" then pcall(download, 1) else pcall(remove) end
                    more = more and off -- else it ended before this write: the power goes afterwards
                    local here = powerCut(taken_back)
                    sameFiles(before, "the sidecar")
                    afterCut(kept, here)
                    eq(disk[LARGE] and disk[LARGE].data, epub(2), "the other book")
                end
            end
            check(at > 4, "there were writes to cut")
        end
    end
end)

section("Recently opened can't be saved during a removal", function()
    for what, refuse in pairs{
        ["its file can't be written"] = function() full = function(path) return path:find("/fern/history.lua", 1, true) end end,
        ["its folder can't be flushed"] = function() unflushed = function(path) return path == ROOT .. "/fern" end end,
        ["neither it nor the collections can be written"] = function()
            full = function(path) return path:find("/fern/history.lua", 1, true) or path:find("/settings/collection.lua", 1, true) end
        end,
    } do
        -- The entry leaves before the book for a sidecar in a folder of KOReader's own, or with its auto-remove setting.
        for _, location in ipairs{ "doc", "dir", "hash", "legacy" } do
            context = what .. ", sidecar in " .. location .. ": "
            library(location, { autoremove_deleted_items_from_history = location == "doc" or nil })
            local kept, before, collected = { history = history() }, sidecars(), order("Winter")
            shown = {}
            refuse()
            remove()
            full, unflushed = nil, nil
            eq(shown[#shown].text, "Couldn’t remove the download.", "a plain message")
            eq(disk[SMALL] and disk[SMALL].data, epub(1), "the book file stays")
            sameFiles(before, "the sidecar")
            eq(order("Winter"), collected, "collections")
            eq(history(), kept.history, "Recently opened keeps the book")
            eq(offered(SMALL), uuid(1), "Remove download can be tried again")
            start()
            eq(history(), kept.history, "Recently opened after a restart")
            eq(offered(SMALL), uuid(1), "Remove download after a restart")
            remove()
            eq(disk[SMALL], nil, "the next try removes it")
            download(1)
            everythingBack(kept, "downloaded again")
        end
    end
end)

section("Remove download again, before the refused removal is settled", function()
    -- The power went after Recently opened was saved without the book and before its file went. The next
    -- start can't write the collections, so only the note still knows the book's place in both.
    for _, location in ipairs{ "dir", "hash" } do
        context = "a removal that waits to be settled, sidecar in " .. location .. ": "
        library(location)
        local kept, before = { history = history() }, sidecars()
        locked = SMALL
        local rename = os.rename
        os.rename = function(from, to) -- nothing is saved after Recently opened
            local done, problem, errno = rename(from, to)
            if to == ROOT .. "/fern/history.lua" then full = function() return true end end
            return done, problem, errno
        end
        remove()
        os.rename = rename
        local function refuse(path) return path:find("/settings/collection.lua", 1, true) end
        start(refuse)
        check(not history():find("Small Weather", 1, true), "Recently opened lacks the book")
        check(disk[SMALL] and disk[NOTE], "the book and its note are here")
        eq(offered(SMALL), uuid(1), "Remove download is offered")
        remove()
        eq(shown[#shown].text, "Couldn’t remove the download.", "refused again: a plain message")
        check(disk[SMALL] and disk[NOTE], "the book and its note stay")
        full = nil
        remove()
        eq(disk[SMALL], nil, "removed once the storage writes again")
        sameFiles(before, "the sidecar")
        download(1)
        everythingBack(kept, "downloaded again")
    end
end)

---- Refusals -------------------------------------------------------------------------------------
section("refused", function()
    library("doc")
    local function refused(text, message)
        local answer = ask()
        check(answer and answer.notice and not answer.question, message .. ": a plain message, no question")
        eq(answer and answer.text, text, message)
        check(disk[SMALL] ~= nil and #writes == 0, message .. ": nothing changed")
    end
    local open = "This book is open. Close it, then remove the download."
    local playing = "This book is playing. Stop the narration, then remove the download."
    local reader = { instance = { document = { file = SMALL }, doc_settings = DocSettings:open(SMALL) } }
    mods["apps/reader/readerui"] = reader
    refused(open, "the book is open")
    mods["apps/reader/readerui"] = { instance = { document = { file = LARGE } } }
    check(ask().question, "another book is open: it asks")
    mods["apps/reader/readerui"] = nil
    for _, state in ipairs{ "playing", "paused", "loading" } do
        audio = { media_sync = { state = state }, media_engine = {}, _smil_doc_path = SMALL }
        refused(playing, "read-along " .. state)
        audio = { media_sync = { state = state }, media_engine = { current_path = SMALL } }
        refused(playing, "its recording " .. state)
        audio = { media_sync = { state = state, playlist_files = { { path = LARGE }, { path = SMALL } } } }
        refused(playing, "in a playlist " .. state)
        audio = { media_sync = { state = state }, media_engine = { current_path = LARGE } }
        check(ask().question, "another recording " .. state .. ": it asks")
    end
    audio = { media_sync = { state = "stopped" }, media_engine = { current_path = SMALL }, _smil_doc_path = SMALL }
    check(ask().question, "stopped narration: it asks")
    audio = nil
    view.state["download:" .. uuid(1)] = { waiting = true }
    refused("This book is downloading. Remove the download when it has finished.", "the book is downloading")
    view.state["download:" .. uuid(1)] = nil
    -- It opened while the question was on screen.
    local question = ask()
    mods["apps/reader/readerui"] = reader
    question.ok_callback()
    eq(shown[#shown].text, open, "checked again at the answer")
    check(disk[SMALL] ~= nil and #writes == 0, "nothing changed at the answer")
    -- What the Storage page asks, on Home and in a folder, where Home has no controller.
    for name, home in pairs{ Home = view, folder = mods.fern_storyteller_storage(chooser, function() return audio end) } do
        eq(home:removalBlocked(SMALL, uuid(1)), "open", name .. ": why not")
        eq(select(2, home:takeDownload(SMALL)), "open", name .. ": refused without a question too")
        eq(home:removalBlocked(LARGE, uuid(2)), nil, name .. ": the other book can go")
    end
    mods["apps/reader/readerui"] = nil
    local data = disk[SMALL].data
    disk[SMALL].data = data .. "edited"
    eq(select(2, view:takeDownload(SMALL)), "changed", "a changed file is no download")
    disk[SMALL].data = data
    locked = SMALL
    eq(select(2, view:takeDownload(SMALL)), "failed", "the storage refuses")
    locked = nil
    eq(view:takeDownload(SMALL), true, "removed")
    eq(disk[SMALL], nil, "and gone")
end)

---- Which books have the row ---------------------------------------------------------------------
section("only an unchanged download the server still has", function()
    library("doc")
    eq(offered(SMALL), uuid(1), "a download")
    eq(offered(BOOKS .. "/Harbor Letters.epub"), nil, "a book copied over USB")
    put(BOOKS .. "/Sideloaded.epub", epub(3))
    catalog(3, "Sideloaded", epub(3))
    eq(offered(BOOKS .. "/Sideloaded.epub"), nil, "a file with the same size and no link to Storyteller")
    settings.storyteller_sync.auth_token = "two"
    start()
    eq(offered(SMALL), uuid(1), "a download of an earlier sign-in")
    -- Storage asks about every book in a row, with one table for what was read; Remove asks without.
    local opens, open, read = 0, io.open, {}
    io.open = function(path, ...)
        if path:find("/downloads.json", 1, true) then opens = opens + 1 end
        return open(path, ...)
    end
    for _ = 1, 3 do eq((view:downloadedBook(SMALL, read) or {}).uuid, uuid(1), "the same answer") end
    eq(opens, 1, "the earlier sign-in's records are read once")
    for _ = 1, 2 do view:downloadedBook(SMALL) end
    eq(opens, 3, "and afresh for a removal")
    io.open = open
    local listed = table.remove(books, 1)
    eq(offered(SMALL), nil, "the server no longer has it")
    table.insert(books, 1, listed)
    for _, format in ipairs{ "audiobook", "ebook", "readaloud" } do
        books[1].format = format
        eq(offered(SMALL), format ~= "audiobook" and uuid(1) or nil, "an EPUB, and a download would be: " .. format)
    end
    disk[SMALL].data = disk[SMALL].data .. "changed"
    eq(offered(SMALL), nil, "a file changed on the Kobo")
    eq(ask(), nil, "without the row there is no question either")
end)

section("the storage refuses", function()
    for _, autoremove in ipairs{ false, true } do
        library("doc", { autoremove_deleted_items_from_history = autoremove or nil })
        local kept, before = { history = history() }, sidecars()
        locked = SMALL
        remove()
        eq(shown[#shown].text, "Couldn’t remove the download.", "a plain message")
        sameFiles(before, "the sidecar")
        everythingBack(kept, "a file that could not be removed")
    end
end)

---- What changes while a book is away --------------------------------------------------------------
section("the server has a new edition", function()
    for _, location in ipairs{ "doc", "hash" } do
        context = "a new edition, sidecar in " .. location .. ": "
        library(location)
        local kept, before = { history = history() }, sidecars()
        remove()
        server[uuid(1)] = epub(7)
        books[1].file_size = #epub(7)
        download(1)
        everythingBack(kept, "in the same session")
        start() -- KOReader forgets which content it knew
        everythingBack(kept, "after a restart")
        for path, value in pairs(before) do eq(sidecars()[path], value, "the earlier sidecar stays") end
    end
end)

section("the title changed on the server", function()
    library("doc")
    local kept = { history = history() }
    remove()
    books[1].title = "Smaller Weather"
    download(1)
    everythingBack(kept, "back at its own path")
end)

section("collections change", function()
    library("doc")
    remove()
    ReadCollection:renameCollection("Winter", "Cold months")
    ReadCollection:write()
    ReadCollection:removeCollection("favorites")
    ReadCollection:addCollection("favorites")
    ReadCollection:write()
    start()
    download(1)
    eq(order("Cold months"), "The Quiet Sea.epub | Small Weather.epub | Harbor Letters.epub", "a renamed collection")
    eq(order("favorites"), "", "a deleted collection stays without it")
end)

section("the name is taken", function()
    library("doc")
    local before = sidecars()
    remove()
    -- Another server book with the same title does not take over the sidecar.
    catalog(3, "small weather", epub(3))
    download(3)
    local other = view.state.downloads[uuid(3)].path
    check(other ~= SMALL and other:lower() ~= SMALL:lower(), "another book gets a name of its own")
    for path, value in pairs(before) do eq(sidecars()[path], value, "the removed book's sidecar") end
    -- A file the reader put there and opened, and a new sign-in that knows no earlier download: the
    -- returned book gets another name and a copy of its sidecar.
    put(SMALL, "a file of the reader's own")
    wall = wall + 100
    ReadHistory:addItem(SMALL, wall)
    local opened = wall
    settings.storyteller_sync.auth_token = "two"
    openHome()
    download(1)
    local path = view.state.downloads[uuid(1)].path
    check(path ~= SMALL and disk[path], "beside the reader's file")
    eq(disk[SMALL].data, "a file of the reader's own", "which stays")
    local doc = DocSettings:open(path)
    eq(doc:readSetting("last_xpointer"), "/body/p[18].0", "Reading position under the new name")
    eq(#(doc:readSetting("annotations") or {}), 3, "annotations under the new name")
    check(DocSettings:findCustomCoverFile(path), "custom cover under the new name")
    check(ReadCollection:isFileInCollection(path, "Winter"), "collections under the new name")
    check(ReadHistory:getIndexByFile(path), "Recently opened under the new name")
    local theirs = ReadHistory:getIndexByFile(SMALL)
    eq(theirs and ReadHistory.hist[theirs].time, opened, "the reader's file keeps its own entry there")
    for file, value in pairs(before) do eq(sidecars()[file], value, "the first sidecar") end

    -- The reader's file is a backup of the download, with its old time: still no download.
    library("doc")
    local backup = disk[SMALL]
    remove()
    settings.storyteller_sync.auth_token = "two"
    start()
    disk[SMALL] = { data = backup.data, kept = backup.data, mtime = backup.mtime, atime = wall }
    openHome()
    download(1)
    path = view.state.downloads[uuid(1)].path
    check(path ~= SMALL, "the book has another name")
    eq(view:downloadedBook(SMALL), nil, "the reader's backup can't be removed as a download")
    check(view:downloadedBook(path), "the book can")

    -- KOReader takes the newest of several sidecars, also under the new name.
    library("dir")
    settings.document_metadata_folder = "doc"
    local stale = DocSettings:getSidecarDir(SMALL, "doc") .. "/metadata.epub.lua"
    put(stale, 'return { storyteller_book_uuid = "' .. uuid(1) .. '", last_xpointer = "/body/p[1].0" }')
    disk[stale].mtime = 5
    start()
    remove()
    put(SMALL, "a file of the reader's own")
    settings.storyteller_sync.auth_token = "two"
    openHome()
    download(1)
    path = view.state.downloads[uuid(1)].path
    eq(DocSettings:open(path):readSetting("last_xpointer"), "/body/p[18].0", "the newest Reading position")
end)

---- The reader's own files ------------------------------------------------------------------------
-- Another file of the same size as Small Weather.
local function another() return (epub(1):gsub("invented", "borrowed")) end

section("a file Fern did not download", function()
    library("doc")
    local mine = BOOKS .. "/Sideloaded.epub"
    put(mine, epub(3))
    catalog(3, "Sideloaded", epub(3))
    local doc = DocSettings:open(mine)
    doc:saveSetting("storyteller_book_uuid", uuid(3))
    doc:flush()
    eq(offered(mine), nil, "copied over USB, linked and as large as the server's edition")
    eq(ask(mine, "Sideloaded"), nil, "and no question")
    settings.storyteller_sync.auth_token = "two"
    start()
    eq(offered(mine), nil, "nor after a new sign-in")
    -- A file put over the download since: same path, link and size.
    wall = wall + 1000
    put(SMALL, another())
    eq(offered(SMALL), nil, "a file put in the download's place")
    settings.storyteller_sync.auth_token = "one"
    start()
    eq(offered(SMALL), nil, "nor with the record of its own sign-in")
    eq(offered(LARGE), uuid(2), "the other download keeps its row")
end)

section("a download recorded by an earlier version", function()
    library("doc")
    local records = view.state.downloads
    records[uuid(1)].size, records[uuid(1)].modified = nil, nil
    eq(offered(SMALL), uuid(1), "its file was written in the minutes before the record")
    disk[SMALL].mtime = disk[SMALL].mtime + 60
    eq(offered(SMALL), nil, "written after it")
    disk[SMALL].mtime = disk[SMALL].mtime - 4000
    eq(offered(SMALL), nil, "written long before it: a copy that kept its time")
end)

section("another file at a removed book's path", function()
    for _, location in ipairs{ "doc", "hash" } do
        for _, kind in ipairs{ "as large", "the reader's backup of the same file" } do
            context = "another file at the path, " .. kind .. ", sidecar in " .. location .. ": "
            library(location)
            local kept, original = { history = history() }, disk[SMALL]
            remove()
            wall = wall + 1000
            if kind == "as large" then
                put(SMALL, another())
            else
                disk[SMALL] = { data = original.data, kept = original.data, mtime = original.mtime, atime = wall }
            end
            local theirs = disk[SMALL].data
            for _ = 1, 2 do
                start()
                eq(order("Winter"), "The Quiet Sea.epub | Harbor Letters.epub", "it gets none of the book's collections")
                check(disk[NOTE], "the note stays")
                eq(offered(SMALL), nil, "it is no download")
                eq(ask(), nil, "so it can't be removed")
            end
            eq(disk[SMALL].data, theirs, "it is left alone")
            disk[SMALL] = nil -- moved away over USB
            start()
            download(1)
            everythingBack(kept, "the real return")
        end
    end
    -- The removal was interrupted while the file was still there; then the reader replaced it.
    for _, replaced in ipairs{ false, true } do
        context = "a removal interrupted before the file went" .. (replaced and ", then replaced: " or ": ")
        local kept, cut = nil, 0
        repeat
            cut = cut + 1
            library("doc")
            kept = { history = history() }
            steps, cut_at = 0, cut
            pcall(remove)
        until off and disk[NOTE] and disk[SMALL] or cut > 40
        check(cut <= 40, "there is such a cut")
        if replaced then
            wall = wall + 1000
            disk[SMALL] = { data = another(), kept = another(), mtime = wall, atime = wall }
        end
        powerCut()
        if replaced then
            check(disk[NOTE], "the note stays")
            eq(ask(), nil, "the reader's file can't be removed")
        else
            everythingBack(kept, "the file that never went")
        end
    end
end)

---- What stays with a removed book ----------------------------------------------------------------
section("Recently opened changes while the book is away", function()
    local AUTO = "autoremove_deleted_items_from_history"
    for _, location in ipairs{ "doc", "dir", "hash", "legacy" } do
        for what, change in pairs{
            ["the auto-remove setting is turned on"] = function() settings[AUTO] = true; start() end,
            ["the missing entries are cleared"] = function() ReadHistory:clearMissing(); start() end,
            ["the book's folder is deleted"] = location ~= "doc" and function()
                ReadHistory:folderDeleted(SMALL) -- what KOReader does to each book of a deleted folder
                start()
            end or nil,
        } do
            context = what .. ", sidecar in " .. location .. ": "
            library(location)
            local kept, before = { history = history() }, sidecars()
            remove()
            change()
            sameFiles(before, "the sidecar")
            download(1)
            everythingBack(kept, "back")
        end
        context = "the auto-remove setting is turned off, sidecar in " .. location .. ": "
        library(location, { [AUTO] = true })
        local kept, before = { history = history() }, sidecars()
        remove()
        settings[AUTO] = nil
        start()
        sameFiles(before, "the sidecar")
        download(1)
        everythingBack(kept, "back")
    end
    context = "a sidecar beside the book: "
    library("doc")
    remove()
    check(history():find("Small Weather.epub@%d+ %(gone%)"), "Recently opened keeps the entry, dimmed")
end)

section("the sidecar can't be copied", function()
    -- By file content, with a new edition on the server.
    library("hash")
    local kept, before = { history = history() }, sidecars()
    remove()
    server[uuid(1)] = epub(7)
    books[1].file_size = #epub(7)
    full = function(path) return path:find("/hashdocsettings/", 1, true) end
    shown = {}
    download(1)
    eq(shown[#shown] and shown[#shown].text, "Couldn’t save the downloaded book.", "a plain message")
    eq(onHome(1), "available", "the book is not on the Kobo without its sidecar")
    full = nil
    for _ = 1, 2 do
        for path, value in pairs(before) do eq(sidecars()[path], value, "the sidecar") end
        for path in pairs(sidecars()) do
            check(before[path] or not path:find("metadata%.epub%.lua$"), "nothing hides it, " .. path)
        end
        check(disk[NOTE], "the note stays")
        start()
    end
    download(1)
    everythingBack(kept, "the next download")
    start()
    everythingBack(kept, "after a restart")

    -- The book's name is taken, so it needs a copy under another one.
    library("doc")
    remove()
    put(SMALL, "a file of the reader's own")
    settings.storyteller_sync.auth_token = "two"
    openHome()
    full = function(path) return path:find("/Small Weather %(.*%.sdr") end
    download(1)
    eq(copies(), 1, "only the reader's file")
    check(disk[NOTE], "the note stays")
    full = nil
    start()
    openHome()
    download(1)
    local path = view.state.downloads[uuid(1)].path
    eq(#(DocSettings:open(path):readSetting("annotations") or {}), 3, "then its annotations are there")
end)

section("the server goes back to an earlier edition", function()
    library("hash")
    remove()
    server[uuid(1)], books[1].file_size = epub(7), #epub(7)
    download(1)
    wall = wall + 1000
    start()
    local doc = DocSettings:open(SMALL)
    doc:saveSetting("last_xpointer", "/body/p[40].0")
    doc:flush()
    local mark = wall
    wall = wall + 1000
    remove()
    server[uuid(1)], books[1].file_size = epub(1), #epub(1)
    download(1)
    start()
    eq(DocSettings:open(SMALL):readSetting("last_xpointer"), "/body/p[40].0", "the newest Reading position")
    check(mark > 0 and DocSettings:findCustomCoverFile(SMALL), "custom cover")
end)

section("the collections can't be written", function()
    library("doc")
    local kept = { history = history() }
    remove()
    full = function(path) return path:find("/settings/collection.lua$") end
    download(1)
    check(disk[SMALL], "the book is on the Kobo")
    check(disk[NOTE], "the note stays")
    eq(offered(SMALL), nil, "it can't be removed again until it is settled")
    start(full)
    check(disk[NOTE], "nor at a start that can't write them either")
    start()
    everythingBack(kept, "the next start")
    start()
    everythingBack(kept, "and the one after it")
end)

section("a note that can't be read", function()
    library("doc")
    local kept, before = { history = history() }, sidecars()
    remove()
    local whole = disk[NOTE].data
    for _, damaged in ipairs{ whole:sub(1, #whole / 2), "", 'return { books = { x = 1 } }' } do
        disk[NOTE].data = damaged
        start()
        eq(offered(LARGE), nil, "no other book can be removed")
        eq(ask(LARGE, "The Quiet Sea"), nil, "and there is no question")
        ReadCollection:renameCollection("Winter", "Cold months")
        ReadCollection:renameCollection("Cold months", "Winter")
        eq(disk[NOTE] and disk[NOTE].data, damaged, "it is left as it is")
    end
    -- Another book with the title doesn't take the sidecar.
    catalog(3, "Small Weather", epub(3))
    download(3)
    sameFiles((function()
        local other = view.state.downloads[uuid(3)].path
        check(other ~= SMALL, "another name")
        local list = sidecars()
        for path in pairs(before) do list[path] = before[path] end
        return list
    end)(), "the sidecars")
    disk[NOTE].data = whole
    start()
    download(1)
    everythingBack(kept, "with the note readable again")

    -- The book comes back while the note can't be read: its sidecar is as it was.
    library("doc")
    before = sidecars()
    remove()
    disk[NOTE].data = ""
    start()
    download(1)
    check(disk[SMALL], "at its own path")
    sameFiles(before, "the sidecar")
end)

---- The download that brings the book back --------------------------------------------------------
section("the finished file goes to storage in the download's own process", function()
    library("doc")
    remove()
    folder_syncs = {}
    download(1)
    eq(disk[SMALL].kept, disk[SMALL].data, "the whole file is on storage")
    eq(disk[SMALL].synced_by, "worker", "written there by the download's process")
    local last
    for _, item in ipairs(folder_syncs) do
        if item.path == BOOKS then last = item; check(item.worker, "never in the reader's way") end
    end
    check(last, "and the folder with its new name")
end)

section("cut, after a new sign-in", function()
    for _, location in ipairs{ "doc", "hash" } do
        local function away()
            library(location)
            local kept = { history = history() }
            remove()
            settings.storyteller_sync.auth_token = "two"
            start()
            return kept
        end
        away()
        steps = 0
        download(1)
        local back, whole = steps, 0
        for turn = 2, 2 * back + 1 do
            local cut, written = math.floor(turn / 2), turn % 2 == 1
            context = ("cut at write %d of %d after a new sign-in, sidecar in %s%s: "):format(cut, back, location,
                written and ", every file written" or "")
            local kept = away()
            steps, cut_at = 0, cut
            pcall(download, 1)
            local here = powerCut(false, written)
            if here then whole = whole + 1 end
            afterCut(kept, here)
        end
        check(whole > 3, "cuts after the file was in its place")
    end
end)

-- Another copy of Small Weather, that Home would take for the book if it were the only one: its link names a
-- book the server no longer has, or only the dash in its name joins it to the book.
for name, link in pairs{ ["Small-Weather"] = uuid(90), ["Small—Weather"] = false } do
    section("beside a copy named " .. name, function()
        library("doc")
        local kept, other = { history = history() }, BOOKS .. "/" .. name .. ".epub"
        put(other, epub(1))
        if link then
            local doc = DocSettings:open(other)
            doc:saveSetting("storyteller_book_uuid", link)
            doc:flush()
        end
        local before = sidecars()
        eq(onHome(1), "here", "beside the download")
        remove()
        eq(onHome(1), "available", "the removed book can be downloaded again")
        settings.storyteller_sync.auth_token = "two"
        start()
        eq(onHome(1), "available", "after a restart and a new sign-in, which has no record of the download")
        local note = disk[NOTE].data
        disk[NOTE].data = "cut"
        start()
        eq(onHome(1), "available", "while the note can't be read")
        disk[NOTE].data = note
        start()
        download(1)
        everythingBack(kept, "downloaded again")
        sameFiles(before, "both sidecars")
        disk[SMALL], disk[NOTE] = nil, nil
        settings.storyteller_sync.auth_token = "three"
        start()
        eq(onHome(1), "here", "without a note or a record the copy is the book")
    end)
end

section("the download's process is stopped just after it moved the file", function()
    for _, how in ipairs{ "canceled", "killed" } do
        context = "the process is " .. how .. " after it moved the file: "
        library("doc")
        local kept = { history = history() }
        remove()
        view:startDownload(uuid(1), view.state)
        disk[ROOT .. "/tmp/worker"] = nil -- no result
        if how == "canceled" then
            view:cancelDownload(uuid(1), view.state, view.state["download:" .. uuid(1)])
        else
            local list = polls
            polls = {}
            for _, fn in ipairs(list) do fn() end
        end
        everythingBack(kept, "it is finished")
        eq(offered(SMALL), uuid(1), "as a download")
    end
end)

T.finish()
