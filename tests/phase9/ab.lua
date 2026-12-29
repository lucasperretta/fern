-- run-host:
-- covers: forks/audiobook.koplugin/absbrowse.lua forks/audiobook.koplugin/absclient.lua
-- covers: forks/audiobook.koplugin/abscache.lua forks/audiobook.koplugin/abssync.lua
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/m4bparser.lua
-- covers: patches/FernWindow.lua patches/FernWait.lua patches/FernHardcover.lua patches/FernHardcoverCover.lua
-- covers: forks/audiobook.koplugin/mediaengine.lua forks/audiobook.koplugin/mediasync.lua
-- covers: forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- Audiobookshelf's screens above the plugin's own client, index and sync. Only the network answers
-- from a table here: an invented server, with invented books.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true }
T.use("widgets")
local check, eq, UI, noop = T.check, T.eq, k.ui.manager, function() end
T.module("audiobook_gettext", function(s) return s end)
T.patch("KoboTheme").tintedIcon = function(file)
    return { file = file, getSize = noop, paintTo = noop, free = noop }
end
local W = T.patch("FernWindow")
T.patch("FernWait")
local drawn, freed = 0, 0
package.loaded["ui/renderimage"] = { renderImageFile = function(_, path)
    if not io.open(path) then return end
    drawn = drawn + 1
    return { getWidth = function() return 300 end, getHeight = function() return 300 end, free = function() freed = freed + 1 end }
end }
package.loaded["ui/widget/imagewidget"] = { new = function(_, o)
    o.picture, o.getSize, o.paintTo, o.free = true, function() return { w = o.width, h = o.height } end, noop, noop
    return o
end }

local logged, logger = {}, require("logger")
for _, level in ipairs({ "dbg", "info", "warn", "err" }) do
    logger[level] = function(...)
        for i = 1, select("#", ...) do logged[#logged + 1] = tostring((select(i, ...))) end
    end
end

-- The plugin's folder: the real modules, and an empty index.
local signs = {}
package.loaded.kobo_status_sign = { show = function(o) signs[#signs + 1] = o.kind .. ": " .. o.detail end }
local dir = os.tmpname()
os.remove(dir)
assert(os.execute("mkdir -p '" .. dir .. "'"))
for _, name in ipairs({ "absbrowse", "absclient", "abscache", "abssync", "m4bparser" }) do
    os.execute(("cp '%s/%s.lua' '%s/'"):format(T.plugin(), name, dir))
end
local function exists(path) local f = io.open(path); if f then f:close() end return f ~= nil end

-- ── The server ──────────────────────────────────────────────────────────
local JSON = require("json")
local server, asked = {}, {}
local offline, headers, full, trace
local util = require("util")
util.diskUsage = function() return { available = full and 4096 or 2 ^ 32 } end
T.module("socketutil", { FILE_BLOCK_TIMEOUT = 15, set_timeout = noop, reset_timeout = noop })
T.module("ltn12", { source = { string = function(s) return s end }, sink = {
    table = function(t) return function(s) t[#t + 1] = s end end,
    file = function(f) return function(s) if s then f:write(s) end; f:close() end end } })
T.module("socket", { skip = function(n, ...) return select(n + 1, ...) end })
T.module("socket.http", { request = function(r)
    local path = r.url:gsub("^https://audio%.example", "")
    asked[#asked + 1], headers = path, r.headers
    if trace then
        if r.source then eq(tonumber(r.headers["Content-Length"]), #r.source, "body byte count") end
        trace[#trace+1] = {url=r.url, method=r.method, headers=r.headers, body=r.source and JSON.decode(r.source)}
    end
    if offline then r.sink(nil); return nil, "timeout" end
    -- The write fails halfway, and the client closes nothing.
    if full == "write" and path:find("/download$") then return nil, "No space left on device" end
    local answer = server[path] or server[path:match("^[^?]*")] or 404
    if type(answer) == "function" then answer = answer(r) end
    if type(answer) == "number" then r.sink(""); return 1, answer, {} end
    r.sink(type(answer) == "table" and JSON.encode(answer) or answer)
    return 1, 200, {}
end })
local function item(id, title, author, hours)
    return { id = id, libraryId = "lib", size = 212 * 1048576,
        media = { duration = hours * 3600, metadata = { title = title, authorName = author } } }
end
local books = { item("a", "A Hollow Sky", "Sasha Wren", 8.2), item("b", "Nine Quiet Kettles", "Ivo Marrash", 20 / 3) }
server["/api/libraries"] = { libraries = { { id = "lib", name = "Audiobooks" }, { id = "pod", name = "Podcasts" } } }
server["/api/libraries/lib/items"] = function() return { results = books, total = #books } end
server["/api/items/b"] = { id = "b", media = { duration = 24000, metadata = { title = "Nine Quiet Kettles", authorName = "Ivo Marrash" },
    chapters = { { start = 0, ["end"] = 60, title = "One" } },
    audioFiles = { { ino = "1", duration = 100, metadata = { filename = "one.mp3" } },
        { ino = "2", duration = 100, metadata = { filename = "two.mp3" } } } } }
server["/api/items/b/file/1/download"], server["/api/items/b/file/2/download"] = "first", "second"
server["/api/items/b/cover"], server["/api/items/a/cover"] = "picture", "picture"

-- ── What the reader sees ────────────────────────────────────────────────
local function top() return UI:getTopmostVisibleWidget() end
local function texts(win)
    local list = { win.waitTitle }
    for _, i in ipairs(win.items or {}) do
        if i.widget and i.widget.text then list[#list + 1] = i.widget.text:gsub("\n", " ") end
    end
    return "|" .. table.concat(list, "|") .. "|"
end
local function says(text, message)
    check(texts(top()):find(text, 1, true), (message or "") .. ": “" .. text .. "” in " .. texts(top()))
end
local function silent(text) check(not texts(top()):find(text, 1, true), "no “" .. text .. "” in " .. texts(top())) end
local function icons(win)
    local n = {}
    for _, i in ipairs(win.items) do
        local name = i.widget and i.widget.file and i.widget.file:match("([^/]+)%.svg$")
        if name then n[name] = (n[name] or 0) + 1 end
    end
    return n
end
local function on(id) local c = top():control(id); return c and c.enabled ~= false end
local function tap(id) assert(top():control(id), "no control " .. id .. " in " .. texts(top())); top():activate(id) end
local function answer() k.ui.advance(0.2) end
local forms = {}
for name, fields in pairs({ inputdialog = false, multiinputdialog = true }) do
    T.module("ui/widget/" .. name, { new = function(_, o)
        o.handleEvent, o.paintTo, o.onShowKeyboard = noop, noop, function(self) self.keyboard = true end
        o.typed = fields and { o.fields[1].text, o.fields[2].text } or o.input
        o.getFields, o.getInputText = function(self) return self.typed end, function(self) return self.typed end
        o.press = function(_, label)
            for _, b in ipairs(o.buttons[1]) do if b.text == label then return b.callback() end end
            error("no button " .. label)
        end
        forms[#forms + 1] = o
        return o
    end })
end

local store = { abs_server_url = "https://audio.example", abs_api_token = "token" }
local panel
local function newPlugin()
    local ui = { handleEvent = noop, paintTo = noop, dimen = { x = 0, y = 0, w = 1264, h = 1680 } }
    UI:show(ui)
    local played = {}
    return { path = dir, ui = ui, _init_ok = true, media_sync = {}, played = played,
        getSetting = function(_, key, default) if store[key] == nil then return default end return store[key] end,
        setSetting = function(_, key, value) store[key] = value end,
        _playAbsItem = function(_, id, path, meta, list) played[#played + 1] = { id = id, path = path, meta = meta, list = list } end }
end
local plugin = newPlugin()
local Browse = dofile(dir .. "/absbrowse.lua")
local function row(text)
    for _, r in ipairs(Browse.buildMainMenu(plugin)) do
        local label = r.text or r.text_func()
        if label:find(text, 1, true) then return r, label end
    end
end
local function open(text)
    panel = { updates = 0, updateItems = function(s) s.updates = s.updates + 1 end, closeMenu = function(s) s.closed = true end }
    row(text).callback(panel)
end
local function closeAll()
    Browse._closeLists(plugin)
    while top() ~= plugin.ui do UI:close(top()) end
end

-- 1. Libraries, behind a wait card that has nothing to press.
open("Browse libraries")
says("Loading libraries…"); says("Can’t be stopped.")
top():onBack()
says("Loading libraries…", "Back leaves the card")
answer()
says("|Libraries|"); says("|Audiobooks|"); says("|Podcasts|")
eq(icons(top()).headphones, 2); eq(icons(top()).arrow, 2)
eq(headers.Authorization, "Bearer token")
check(top().covers_fullscreen and top().dimen.w == 1264 and top().dimen.h == 1680, "the list covers the screen")
silent("|2|")

-- 2. A library's items: Back returns to the list below it, with the count that is known now.
tap("row:1")
says("Loading items…")
answer()
says("|Audiobooks|"); says("|A Hollow Sky|"); says("Sasha Wren · 8 h 12 min"); says("Ivo Marrash · 6 h 40 min")
check(on("search") and on("refresh") and not top():control("next"), "one page needs no pager")
top():onBack()
says("|Libraries|"); says("|2|", "the library's count")
local requests = #asked
tap("row:1")
says("|A Hollow Sky|", "a part already seen needs no wait")
eq(#asked, requests)
tap("refresh")
says("Loading items…"); answer()
eq(#asked, requests + 1, "Refresh list asks again")
tap("close")
check(top() == plugin.ui and panel.updates > 0, "× closes every list and refreshes the panel page")

-- 3. One item. Its window asks the server for nothing. Download saves it file by file.
open("Browse libraries"); answer(); tap("row:1"); tap("row:2")
says("|Nine Quiet Kettles|"); says("|Ivo Marrash|"); says("|6 h 40 min · 212 MB|")
local function cover()
    for _, i in ipairs(top().items) do
        if i.widget and (i.widget.picture or i.widget[1] and i.widget[1].picture) then return i.widget end
    end
end
requests = #asked
answer(); k.ui.advance(20)
eq(#asked, requests, "the reader never waits for a cover")
check(not cover(), "no cover that isn't on the Kobo")
top():onBack()
says("|Audiobooks|", "Back from the item")
tap("row:2")
eq(top():control("primary").run ~= nil, true)
tap("primary")
says("Downloading…"); says("Nine Quiet Kettles"); says("|Hide|"); says("It goes on if you hide this.")
k.ui.advance(0.1); says("0 / 2")
k.ui.advance(0.1); says("1 / 2")
-- A second download of the same item, and one that is hidden.
tap("hide")
says("|Audiobooks|", "hidden")
tap("row:2"); tap("primary")
says("This item is already downloading.")
UI:close(top())
k.ui.advance(1)
eq(table.concat(signs, "|"), "download: Nine Quiet Kettles", "a hidden download ends with the sign of Fern's downloads")
says("|Audiobooks|", "which covers nothing")
eq(#plugin.played, 0, "nothing starts to play")
eq(icons(top()).check, 1, "the list marks the item")
local index = JSON.decode(io.open(dir .. "/abs_cache/index.json"):read("*a"))
eq(#index.items.b.audio_files, 2); eq(index.items.b.title, "Nine Quiet Kettles"); eq(index.items.b.library_id, "lib")
eq(#index.items.b.chapters, 1)
eq(io.open(index.items.b.audio_files[2]):read("*a"), "second", "the files keep their order")
check(exists(index.items.b.cover_path))

-- 4. A saved item: Play or Delete. Playing closes the lists and the panel.
tap("row:2")
says("|6 h 40 min|"); check(cover() and top():control("delete"))
check(cover().depth and cover().depth > 0, "the cover has the depth of Fern's covers")
eq(cover():getSize().h, 230)
tap("primary")
check(top() == plugin.ui and panel.closed, "nothing covers the book")
eq(plugin.played[1].id, "b"); eq(#plugin.played[1].list, 2); eq(plugin.played[1].meta.chapters[1].end_time, 60)
eq(store.abs_last_item_id, "b")

eq(freed, drawn, "no picture stays in memory"); check(drawn > 0)
local setting = G_reader_settings.nilOrTrue
G_reader_settings.nilOrTrue = function(self, key) if key == "library_hardcover" then return false end return setting(self, key) end
open("Browse libraries"); answer(); tap("row:1"); tap("row:2")
check(cover() and not cover().depth, "flat, as the reader's own setting says")
closeAll(); eq(freed, drawn)
G_reader_settings.nilOrTrue = setting

-- 5. A failed transfer stops at its file. Retry goes on from there.
server["/api/items/a"] = { id = "a", media = { duration = 29520, metadata = { title = "A Hollow Sky", authorName = "Sasha Wren" },
    audioFiles = { { ino = "1", metadata = { filename = "1.mp3" } }, { ino = "2", metadata = { filename = "2.mp3" } } } } }
server["/api/items/a/file/1/download"] = "one"
server["/api/items/a/file/2/download"] = 500
open("Browse libraries"); answer(); tap("row:1"); tap("row:1"); tap("primary")
k.ui.advance(1)
says("Download failed for file 2."); says("The server has a problem (error 500). Try again later.")
check(not exists(dir .. "/abs_cache/a/audio/1.mp3"), "no file has its name before all are complete")
offline = true
tap("primary"); k.ui.advance(1)
says("No response from the server. Check Wi-Fi, then tap Retry.")
offline = false
server["/api/items/a/file/2/download"] = "two"
requests = #asked
tap("primary"); says("1 / 2"); k.ui.advance(1)
says("|Downloaded|")
eq(asked[requests + 1], "/api/items/a/file/2/download", "the first file is not asked for again")
eq(#asked, requests + 2, "one file and the cover")
tap("action1")
-- An index changed elsewhere is not written over.
local other = dofile(dir .. "/abscache.lua"):new{ plugin_dir = dir }
other.index.items.c = { id = "c", title = "Lanterns for Otters", author = "Pell Arrowin", duration = 39900, audio_files = { dir .. "/gone.mp3" }, downloaded_at = 1 }
other:_saveIndex()
tap("row:1"); tap("delete")
says("Delete “A Hollow Sky”?"); says("removes the downloaded audio files")
top():onBack()
check(exists(dir .. "/abs_cache/a/audio/1.mp3"), "Cancel deletes nothing")
tap("row:1"); tap("delete"); tap("primary")
says("Item deleted."); UI:close(top())
eq(icons(top()).check, 1, "the mark is gone")
check(not exists(dir .. "/abs_cache/a/audio/1.mp3"))
closeAll()

-- 6. Downloaded items: a tap plays, a hold asks to delete, a missing file says so.
open("Downloaded items (2)")
says("|Downloaded items|"); says("|Lanterns for Otters|"); says("Pell Arrowin · 11 h 5 min")
tap("row:2")
says("Audio file missing"); says("Download it again.")
tap("close")
top():activate("row:1", true)
tap("primary"); UI:close(top())
eq(store.abs_last_item_id, "", "nothing left to continue")
top():activate("row:1", true); tap("primary"); UI:close(top())
says("|No downloaded items|"); says("Choose an item in a library to save it."); eq(icons(top()).download, 1)
top():onBack()
check(top() == plugin.ui and panel.updates == 1, "the panel page follows")

-- 7. Search: accents and capitals do not matter, and Search again keeps the words.
open("Browse libraries"); answer(); tap("row:1"); tap("search")
local form = forms[#forms]
eq(form.title, "Search"); check(form.keyboard)
form.typed = "  "; form:press("Search")
eq(top(), form, "empty words search nothing")
form.typed = " Kéttles "; form:press("Search")
says("Searching for “Kéttles”…"); answer()
says("|Search|"); says("“Kéttles”"); says("|Nine Quiet Kettles|"); silent("|A Hollow Sky|")
top():onBack(); says("|Audiobooks|")
tap("search"); form = forms[#forms]; form.typed = "Zebra"; form:press("Search")
says("|No results.|", "the library is asked once"); eq(icons(top()).search, 1)
tap("again"); form = forms[#forms]
eq(form.typed, "Zebra")
form:press("Cancel"); says("|No results.|", "Cancel returns to the results")
tap("again"); form = forms[#forms]; form.typed = "wren"; form:press("Search")
says("|A Hollow Sky|"); top():onBack(); says("|Audiobooks|", "the empty results are gone")
closeAll()

-- 8. A long library: the server's parts are one list with one count.
local many = {}
for i = 1, 230 do many[i] = item("m" .. i, ("Marker %03d"):format(i), "Ivo Marrash", 1) end
server["/api/libraries/lib/items"] = function(r)
    local limit, page = tonumber(r.url:match("limit=(%d+)")), tonumber(r.url:match("page=(%d+)"))
    local out = {}
    for i = page * limit + 1, math.min(#many, (page + 1) * limit) do out[#out + 1] = many[i] end
    return { results = out, total = #many }
end
plugin._abs_page_cache, plugin._abs_all_items = nil, nil
open("Browse libraries"); answer(); tap("row:1"); answer()
says("|1 / 23|"); says("|Marker 010|"); silent("|Marker 011|"); check(not on("prev"))
top():onPageForward(); says("|2 / 23|"); says("|Marker 011|")
top():onGesture{ ges = "swipe", direction = "east", pos = { x = 600, y = 800 } }; says("|1 / 23|")
for _ = 1, 9 do tap("next") end
says("|10 / 23|"); tap("next"); answer()
says("|11 / 23|"); says("|Marker 101|")
eq(store.abs_browse_page, "1")
tap("prev"); says("|10 / 23|"); says("|Marker 100|", "back to the end of the part before")
tap("next")
for _ = 1, 10 do tap("next") end; answer(); says("|21 / 23|")
tap("next"); tap("next"); says("|23 / 23|"); says("|Marker 230|"); check(not on("next"))
top():onPageForward(); says("|23 / 23|", "a page button never leaves the list")
closeAll()
open("Browse libraries"); answer(); tap("row:1"); says("|21 / 23|", "a new visit returns to the part read last")
-- The library became shorter on the server.
many = { many[1] }
tap("refresh"); answer(); answer(); says("|Marker 001|"); check(not top():control("next"))
many = {}
tap("refresh"); answer(); says("|No items in this library.|")
closeAll()

-- 9. Both orientations, and keys.
many = {}
for i = 1, 30 do many[i] = item("m" .. i, "The Keeper of the Ninth Marker Counts Every Boat That Never Came Back " .. i, "Ivo Marrash", 1) end
plugin._abs_page_cache = nil
open("Browse libraries"); answer(); tap("row:1"); answer()
for _, wide in ipairs({ false, true }) do
    k.screen:setRotationMode(wide and 1 or 0)
    top():onSetDimensions()
    eq(top().dimen.w, wide and 1680 or 1264)
    for _, c in ipairs(top().controls) do
        check(c.x >= 0 and c.x + c.w <= top().dimen.w and c.y + c.h <= top().dimen.h and c.h >= 90, c.id .. " is inside and large enough")
    end
end
k.screen:setRotationMode(0); top():onSetDimensions()
top().focus = nil
for _ = 1, 3 do top():onNext() end
eq(top().focus, "row:1"); top():onActivate()
check(top():control("primary"), "an item opened with the keys")
closeAll()

-- 10. Offline, a sign-in that ended, and a book that closed meanwhile.
offline = true
open("Browse libraries"); answer()
says("Failed to load libraries."); says("Check Wi-Fi, then tap Retry."); check(on("primary"))
offline = false
tap("primary"); says("Loading libraries…"); answer(); says("|Audiobooks|")
offline, plugin._abs_page_cache = true, nil
tap("row:1"); answer(); says("Failed to load items."); tap("action1"); says("|Libraries|", "Close stays at the libraries")
offline = false
closeAll()
server["/api/libraries"], books = 401, server["/api/libraries"]
open("Browse libraries"); answer()
says("|Not connected|"); says("Log in to Audiobookshelf first."); eq(icons(top()).cloud, 1)
server["/api/libraries"] = books
server["/login"] = function(r)
    local sent = JSON.decode(r.source)
    return sent.password == "opensesame" and { user = { id = "u", token = "fresh" } } or 401
end
tap("login")
form = forms[#forms]
eq(form.title, "Audiobookshelf"); eq(form.fields[1].description, "Username"); eq(form.fields[2].text_type, "password")
form.typed = { "reader", "wrong" }; form:press("Log in"); form:press("Log in")
requests = #asked
says("Logging in…"); answer()
eq(#asked, requests + 1, "two taps ask once")
says("Login failed: wrong name or password."); UI:close(top())
eq(top(), form, "the form stays, with what was typed")
offline = true; form:press("Log in"); answer(); says("no response from the server"); UI:close(top()); offline = false
form.typed = { name or "reader", "opensesame" }; form:press("Log in"); k.ui.advance(0.1)
eq(store.abs_api_token, "fresh"); says("Loading libraries…", "straight to the libraries"); answer(); says("|Audiobooks|")
closeAll()
-- With the dialogs' own error line, the form shows it.
local line
package.loaded.fern_fields = { fail = function(which, text) line = { which, text } end }
store.abs_api_token = ""
open("Log in…"); form = forms[#forms]; form.typed = { "reader", "wrong" }; form:press("Log in"); answer()
check(line[1] == form and line[2] == "Login failed: wrong name or password." and top() == form)
package.loaded.fern_fields = nil
form.typed = { name or "reader", "opensesame" }; form:press("Log in"); answer()
check(panel.updates == 1); says("Logged in successfully."); closeAll()
check(#logged > 10 and not table.concat(logged, "\n"):find("opensesame", 1, true), "the password is never logged")

open("Browse libraries")
UI:close(top()); UI:close(plugin.ui)
local old = plugin
plugin = newPlugin()
answer()
check(top() == plugin.ui, "a late answer opens nothing in the next book")
old = nil

-- 11. The address.
open("Server:")
form = forms[#forms]
eq(form.title, "Server URL"); eq(form.input, "https://audio.example")
form.typed = " https://audio.example/ "; form:press("Save")
eq(store.abs_server_url, "https://audio.example"); says("Server URL saved."); closeAll()

-- 12. Sync says what happened, also when nothing waited to be sent.
other:_loadIndex(); other.index.items.c = { id = "c", title = "Lanterns for Otters", audio_files = {}, downloaded_at = 1 }; other:_saveIndex()
offline = true
open("Sync progress now"); says("Syncing progress…"); answer()
says("Sync failed."); says("Check Wi-Fi, then tap Retry.")
offline = false
tap("primary"); answer(); says("Progress synced successfully.", "an item new to the server is no failure"); silent("server"); tap("action1")
check(top() == plugin.ui)

-- 13. Log out forgets the lists.
plugin._abs_page_cache = {}
open("Log out")
eq(store.abs_api_token, ""); eq(plugin._abs_page_cache, nil); says("Logged out from Audiobookshelf."); closeAll()

-- 14. An old window never empties a saved item, and shows when its download ended.
local function read(path) local f = assert(io.open(path)); local text = f:read("*a"); f:close(); return text end
local function parts(id)
    local f = io.popen("find '" .. dir .. "/abs_cache/" .. id .. "' -name '*.part*' | wc -l")
    local n = tonumber(f:read("*a")); f:close()
    return n
end
store.abs_api_token = "token"
server["/api/libraries/lib/items"] = function() return { results = { item("a", "A Hollow Sky", "Sasha Wren", 8.2) }, total = 1 } end
open("Browse libraries"); answer(); tap("row:1"); answer(); tap("row:1"); tap("primary"); tap("hide")
tap("row:1")
local old_window = top()
local again = old_window:control("primary").run
k.ui.advance(1)
eq(top(), old_window); check(on("delete"), "the open window offers Play and Delete"); check(cover())
silent("212 MB")
local first = dir .. "/abs_cache/a/audio/1.mp3"
eq(read(first), "one")
-- The tap that was meant for Download, while the server fails.
server["/api/items/a/file/1/download"], requests = 500, #asked
again(); k.ui.advance(1)
eq(read(first), "one", "the saved file is whole"); eq(#asked, requests)
check(on("delete"), "it shows the item as saved")
closeAll()
-- One of its files is missing: the item is downloaded again, and the others stay until all are there.
os.remove(dir .. "/abs_cache/a/audio/2.mp3")
server["/api/items/a/file/1/download"], server["/api/items/a/file/2/download"] = "new one", 503
local function download()
    open("Browse libraries"); answer(); tap("row:1"); if top().waitTitle or not top():control("row:1") then answer() end
    tap("row:1"); tap("primary"); k.ui.advance(1)
end
download()
says("(error 503)"); check(on("primary"))
eq(read(first), "one", "a failed download changes no saved file"); check(parts("a") > 0)
tap("action1"); eq(parts("a"), 0, "Close leaves nothing behind"); eq(read(first), "one")
closeAll(); download()
server["/api/items/a/file/2/download"] = "new two"
local staged_first = dir .. "/abs_cache/a/download/1.part.mp3"
os.remove(exists(staged_first) and staged_first or dir .. "/abs_cache/a/audio/1.part.mp3")
tap("primary"); k.ui.advance(1)
says("|Downloaded|"); eq(read(first), "new one", "Retry fetches again what has gone"); eq(parts("a"), 0)
closeAll()

-- 15. What failed: no room on the Kobo, the sign-in, the server's refusal. Retry shows only where it can help.
os.remove(first)
full = "write"
download()
says("Download failed for file 1."); says("There is not enough space on the Kobo."); silent("Wi-Fi")
check(not on("primary"), "Retry can't help"); eq(parts("a"), 0, "what came is gone, to make room")
closeAll()
local listed = read(dir .. "/abs_cache/index.json")
full = true
download()
says("There is not enough space on the Kobo."); eq(read(dir .. "/abs_cache/index.json"), listed, "the list of saved items stays whole")
full = nil
closeAll()
for _, c in ipairs({ { 401, "Log out, then log in to Audiobookshelf again." }, { 403, "The server refused it (error 403)." },
    { 404, "The server could not find it." }, { 503, "The server has a problem (error 503).", true } }) do
    server["/api/items/a/file/1/download"] = c[1]
    download()
    says(c[2]); silent("Wi-Fi")
    eq(on("primary") or false, c[3] or false, "Retry after " .. c[1])
    closeAll()
end
server["/api/items/a/file/1/download"] = "one"
other:_loadIndex(); other.index.items.c = { id = "c", title = "Lanterns for Otters", audio_files = {}, downloaded_at = 1 }; other:_saveIndex()
server["/api/me/progress/c"] = 500
open("Sync progress now"); answer()
says("Sync failed."); says("The server has a problem (error 500)."); closeAll()
server["/api/me/progress/c"] = nil

-- 16. Downloaded items, open since before the download ended, shows the book. Deleting waits.
open("Browse libraries"); answer(); tap("row:1"); tap("row:1"); tap("primary"); tap("hide")
closeAll()
open("Downloaded items (2)")
top():activate("row:1", true)
says("This item is downloading. You can delete it when that ends."); UI:close(top())
top():activate("row:2", true); says("Delete “Lanterns for Otters”?"); tap("primary"); UI:close(top())
silent("|Lanterns for Otters|")
k.ui.advance(1)
says("|A Hollow Sky|"); eq(read(first), "one", "the download went on, untouched")
-- A new item too, and the question that was open when its download began.
top():activate("row:1", true); says("Delete “A Hollow Sky”?")
local question = top()
package.loaded.fern_abs.saving.a = true
question:activate("primary"); says("This item is downloading."); UI:close(top())
package.loaded.fern_abs.saving.a = nil
check(exists(first), "nothing was deleted")
top():activate("row:1", true); tap("primary"); UI:close(top())
says("|No downloaded items|")
closeAll()
other:_loadIndex(); other.index.items.c = { id = "c", title = "Lanterns for Otters", audio_files = {}, downloaded_at = 1 }; other:_saveIndex()
open("Browse libraries"); answer(); tap("row:1"); tap("row:1"); tap("primary"); tap("hide"); closeAll()
open("Downloaded items (1)")
silent("|A Hollow Sky|"); k.ui.advance(1)
says("|A Hollow Sky|", "a hidden download that ends shows in the open list")
closeAll()

-- 17. The lists belong to one user of one server.
local function seen() return plugin._abs_page_cache ~= nil or store.abs_browse_library_id ~= "" or store.abs_browse_page ~= "0" end
local function visit() open("Browse libraries"); answer(); tap("row:1"); if top():control("hide") or not top():control("row:1") then answer() end; closeAll() end
local function login(user, name, token)
    server["/login"] = { user = { id = user, token = token or "token" } }
    store.abs_api_token = ""
    open("Log in…"); form = forms[#forms]; form.typed = { name or "reader", "opensesame" }; form:press("Log in"); answer(); closeAll()
end
login("u"); visit(); check(seen())
login("u"); check(seen(), "the same user finds the lists again after the sign-in ended")
login("v"); check(not seen(), "another user doesn't"); eq(store.abs_user_id, "v")
visit(); check(seen())
open("Server:"); form = forms[#forms]; form:press("Save"); closeAll(); check(seen(), "the same address keeps them")
open("Server:"); form = forms[#forms]; form.typed = "https://other.example"; form:press("Save"); closeAll()
check(not seen(), "another server doesn't")
store.abs_server_url = "https://audio.example"

-- 18. A download that fails at the very end changes nothing that is saved.
local audio, list_file = dir .. "/abs_cache/a/audio/", dir .. "/abs_cache/index.json"
local function lookFor(id)
    closeAll(); plugin._abs_page_cache = nil
    open("Browse libraries"); answer(); tap("row:1"); answer()
    if id == "b" then tap("row:2") else tap("row:1") end
end
local function write(path, text) local f = assert(io.open(path, "w")); f:write(text); f:close() end
local function left(id)
    local f = io.popen("find '" .. dir .. "/abs_cache/" .. id .. "' -name '*.part*' -o -name '*.old' | wc -l")
    local n = tonumber(f:read("*a")); f:close()
    return n
end
store.abs_api_token, offline, full = "token", false, nil
books = { item("a", "A Hollow Sky", "Sasha Wren", 8.2), item("b", "Nine Quiet Kettles", "Ivo Marrash", 20 / 3) }
server["/api/libraries/lib/items"] = function() return { results = books, total = #books } end
server["/api/items/a/file/1/download"], server["/api/items/a/file/2/download"] = "saved one", "saved two"
lookFor("a"); if on("delete") then tap("delete"); tap("primary"); UI:close(top()); lookFor("a") end
tap("primary"); k.ui.advance(1); says("|Downloaded|"); closeAll()
eq(read(audio .. "1.mp3"), "saved one")
server["/api/items/a/file/1/download"], server["/api/items/a/file/2/download"] = "later one", "later two"
server["/api/items/a/cover"] = "later picture"
listed = read(list_file)
-- The second rename fails.
os.remove(audio .. "2.mp3")
local rename, fopen = os.rename, io.open
os.rename = function(from, to)
    if to == audio .. "2.mp3" then return nil, to .. ": Input/output error", 5 end
    return rename(from, to)
end
lookFor("a"); tap("primary"); k.ui.advance(1)
os.rename = rename
says("Download failed for file 2."); says("The Kobo could not save the file.")
check(not on("primary"), "Retry can't help"); tap("action1")
eq(read(audio .. "1.mp3"), "saved one", "the first saved track is still the saved one")
eq(read(dir .. "/abs_cache/a/cover.jpg"), "picture", "so is the cover"); eq(read(list_file), listed); eq(left("a"), 0)
-- The index can't be written: it can't be opened, or the write breaks off in the middle.
for _, case in ipairs({ "opened", "written" }) do
    os.remove(audio .. "2.mp3")
    io.open = function(path, mode)
        if mode ~= "w" or not path:find("index.json", 1, true) then return fopen(path, mode) end
        if case == "opened" then return nil, path .. ": Read-only file system", 30 end
        local f = assert(fopen(path, mode))
        return { write = function(_, text) f:write(text:sub(1, 40)); return nil, "No space left on device", 28 end,
            close = function() return f:close() end }
    end
    lookFor("a"); tap("primary"); k.ui.advance(1)
    io.open = fopen
    says("Could not save the list of downloaded items.", case); silent("|Downloaded|")
    says(case == "opened" and "The Kobo could not save the file." or "There is not enough space on the Kobo.")
    closeAll()
    eq(read(list_file), listed, "the list is as it was"); check(not exists(list_file .. ".new"))
    eq(read(audio .. "1.mp3"), "saved one"); eq(left("a"), 0)
    other:_loadIndex(); check(other:getItem("a") and other:getItem("c"), "every item is still listed")
end
lookFor("a"); tap("primary"); k.ui.advance(1); says("|Downloaded|"); closeAll()
eq(read(audio .. "1.mp3"), "later one", "a download that ends well takes the place of the saved one"); eq(left("a"), 0)
eq(read(dir .. "/abs_cache/a/cover.jpg"), "later picture")
-- Two discs with a track of the same name.
server["/api/items/b"].media.audioFiles = { { ino = "1", metadata = { filename = "01.mp3" } }, { ino = "2", metadata = { filename = "01.mp3" } },
    { ino = "1", metadata = { filename = "2 - 01.MP3" } } }
lookFor("b"); if on("delete") then tap("delete"); tap("primary"); UI:close(top()); lookFor("b") end
tap("primary"); k.ui.advance(1); says("|Downloaded|"); closeAll()
other:_loadIndex()
local tracks = {}
for i, path in ipairs(other:getItem("b").audio_files) do tracks[i] = read(path) end
eq(table.concat(tracks, "|"), "first|second|first", "every track keeps its own file, in order")

-- 19. A download hidden before its book closed: the next book is not covered. A failure opens its window.
for _, fails in ipairs({ false, true }) do
    os.remove(audio .. "2.mp3")
    server["/api/items/a/file/2/download"] = fails and 503 or "two"
    lookFor("a"); tap("primary"); tap("hide"); closeAll()
    UI:close(plugin.ui); plugin = newPlugin(); signs = {}
    k.ui.advance(1)
    if fails then
        check(top() ~= plugin.ui, "a failure shows"); if top() ~= plugin.ui then says("Download failed for file 2."); UI:close(top()) end
    else
        eq(top(), plugin.ui, "the next book stays uncovered"); eq(table.concat(signs, "|"), "download: A Hollow Sky")
    end
    closeAll()
end

-- 20. A long author is shortened, the length after it never.
local long = item("l", ("The Unabridged Chronicle of Every Lighthouse "):rep(3), ("Sasha Wren, Ivo Marrash, Pell Arrowin, "):rep(4), 8.2)
books = { long, item("a", "A Hollow Sky", "Sasha Wren", 8.2) }
closeAll(); plugin._abs_page_cache = nil
open("Browse libraries"); answer(); tap("row:1"); answer()
local lengths, names = 0, 0
for _, i in ipairs(top().items) do
    local text = i.widget and i.widget.text or ""
    if text:find("8 h 12 min", 1, true) then
        lengths = lengths + 1
        check(not i.widget:isTruncated(), "the length is whole: " .. text)
        check(i.x + i.widget:getSize().w <= 1264 - 52, "and on the row")
    elseif text == long.media.metadata.authorName or text == long.media.metadata.title then
        names = names + 1; check(i.widget:isTruncated(), "the rest is shortened")
    end
end
eq(lengths, 2); eq(names, 2); says("|Sasha Wren · 8 h 12 min|", "a short author stands with its length")
closeAll()

-- 21. A sign-in goes to its own server only.
store.abs_user_id = "u"
open("Server:"); form = forms[#forms]; form.typed = "https://audio.example/ "; form:press("Save"); closeAll()
eq(store.abs_api_token, "token", "the same address keeps the sign-in")
local browse = row("Browse libraries") -- the panel page that is open keeps this row
open("Server:"); form = forms[#forms]; form.typed = "https://other.example"; form:press("Save"); closeAll()
headers, requests = nil, #asked
browse.callback(panel); answer()
says("|Not connected|"); says("Log in to Audiobookshelf first.")
eq(#asked, requests, "nothing was asked of the new server"); eq(headers and headers.Authorization, nil)
closeAll()
check(select(2, row("Server:")):find("(not logged in)", 1, true))
os.remove(audio .. "2.mp3"); write(audio .. "2.mp3", "two")
open("Downloaded items (")
other:_loadIndex()
for i, saved in ipairs(other:listCachedItems()) do if saved.id == "a" then tap("row:" .. i); break end end
eq(#plugin.played, 1, "a downloaded item still plays"); closeAll()
store.abs_server_url = "https://audio.example"

-- 22. A position goes to the server and the user it was recorded for, and to nobody else.
local Sync, sent = dofile(dir .. "/abssync.lua"), {}
for _, path in ipairs({ "/api/session/local", "/api/session/local-all" }) do
    server[path] = function(r)
        local body = JSON.decode(r.source)
        for _, one in ipairs(body[1] and body or { body }) do
            sent[#sent + 1] = ("%s %s %d"):format(r.headers.Authorization:match("%S+$"), one.libraryItemId, one.currentTime)
        end
        return {}
    end
end
local function account(user) store.abs_user_id, store.abs_api_token = user or store.abs_user_id, user and "of-" .. user or "" end
local now = os.time
local function record(id, at)
    os.time = function() return 1000000 + at end
    Sync:new{ plugin = plugin, plugin_dir = dir }:recordProgress(id, "/audio/" .. id, at, 3600, false)
    os.time = now
end
local function sync()
    sent = {}
    if row("Sync progress now") then open("Sync progress now"); answer(); closeAll() end
    table.sort(sent)
    return table.concat(sent, "|")
end
os.remove(dir .. "/abs_sync_journal.json")
account("anna"); record("a", 120)
account("ben"); eq(sync(), "", "Ben's sign-in never sends Anna's position")
for i = 1, 150 do record("a", 1000 + 5 * i) end
eq(sync(), "of-ben a 1750")
eq(Sync:new{ plugin = plugin, plugin_dir = dir }:getLocalPosition("a"), 1750)
account("anna"); eq(Sync:new{ plugin = plugin, plugin_dir = dir }:getLocalPosition("a"), 120)
store.abs_server_url = "https://elsewhere.example"
eq(sync(), "", "nor does another server get it")
store.abs_server_url = "https://audio.example/"
eq(sync(), "of-anna a 120", "it was kept, and goes out when Anna is back"); eq(sync(), "", "once")
store.abs_server_url = "https://audio.example"
-- Recorded after Log out, it waits for the user who was signed in last.
open("Log out"); closeAll(); record("a", 130); eq(sync(), "")
account("ben"); eq(sync(), ""); account("anna"); eq(sync(), "of-anna a 130")
-- Positions of an earlier version have no owner.
local function earlier()
    write(dir .. "/abs_sync_journal.json", JSON.encode({ { item_id = "a", position = 140, duration = 3600, is_finished = false,
        local_timestamp = 5, synced = false } }))
end
earlier(); Sync:new{ plugin = plugin, plugin_dir = dir }
account("ben"); eq(sync(), "", "they belong to who is signed in when this version first runs")
account("anna"); eq(sync(), "of-anna a 140")
account(); store.abs_user_id = ""
earlier(); Sync:new{ plugin = plugin, plugin_dir = dir }
account("ben"); eq(sync(), "", "with nobody signed in they wait")
account("anna"); eq(sync(), "")
eq(JSON.decode(read(dir .. "/abs_sync_journal.json"))[1].position, 140, "and are kept")

-- A track can have a temporary filename, including after a transfer is interrupted.
do
    local original_books = books
    books = { item("a", "A Hollow Sky", "Sasha Wren", 8.2), item("b", "Nine Quiet Kettles", "Ivo Marrash", 20 / 3) }
    local files = server["/api/items/b"].media.audioFiles
    server["/api/items/b"].media.audioFiles = {
        { ino = "1", metadata = { filename = "1.part" } },
        { ino = "2", metadata = { filename = "second.mp3" } },
    }
    server["/api/items/b/file/1/download"], server["/api/items/b/file/2/download"] = "first", "second"
    lookFor("b"); tap("delete"); tap("primary"); UI:close(top())
    lookFor("b"); tap("primary"); k.ui.advance(1); says("|Downloaded|"); closeAll()
    local saved = dir .. "/abs_cache/b/audio/1.part"
    local legacy = dir .. "/abs_cache/b/audio/2.part.mp3"
    write(legacy, "left by an old download")
    os.remove(dir .. "/abs_cache/b/audio/second.mp3")
    server["/api/items/b"].media.audioFiles[1].metadata.filename = "track"
    server["/api/items/b/file/1/download"], server["/api/items/b/file/2/download"] = "replacement", 503
    local advance = #asked
    lookFor("b"); tap("primary"); k.ui.advance(1)
    check(#asked > advance, "the transfer was attempted"); says("(error 503)")
    check(exists(saved) and read(saved) == "first", "the failed transfer did not overwrite 1.part")
    tap("action1")
    check(not exists(dir .. "/abs_cache/b/download/1.part"), "Close removed the new partial file")
    check(exists(saved) and read(saved) == "first", "Close did not remove 1.part")
    check(not exists(legacy), "a new attempt cleaned up an old partial file")
    closeAll()
    books = original_books
    server["/api/items/b"].media.audioFiles = files
    server["/api/items/b/file/1/download"], server["/api/items/b/file/2/download"] = "first", "second"
end

-- The periodic save uses the sign-in in effect when playback actually began.
do
    os.remove(dir .. "/abs_sync_journal.json")
    account("anna")
    local App = dofile(T.plugin() .. "/main.lua")
    T.upvalue(App._startAudioFile, "PLUGIN_PATH", dir .. "/")
    T.upvalue(App._startAbsSyncTimer, "UIManager", UI)
    local engine = { current_path = audio .. "1.mp3", getPosition = function() return 120 end, probeDuration = function() return 3600 end }
    local playing = setmetatable({
        path = dir, getSetting = plugin.getSetting, _startExpired = noop, _savePosition = noop,
        media_engine = engine,
        media_sync = { start = function() return true end, isPlaying = function() return true end, media_engine = engine },
    }, { __index = App })
    playing._abs_sync = Sync:new{ plugin = playing, plugin_dir = dir }
    local previous_log = logged
    logged = {}
    check(playing:_startAudioFile(engine.current_path, nil, 0, "a", {}), "Audiobookshelf playback begins")
    logged = previous_log
    account("ben")
    sent = {}
    playing:_startAbsSyncTimer()
    k.ui.advance(60)
    eq(table.concat(sent, "|"), "", "the periodic save never sends Anna's position to Ben")
    playing._abs_sync_timer_running = false
    UI:unschedule(playing._abs_sync_tick)
    account("anna")
    local Client = dofile(dir .. "/absclient.lua")
    sent = {}
    playing._abs_sync:flush(Client:new{ server_url = store.abs_server_url, token = "of-ben" })
    eq(table.concat(sent, "|"), "", "a client with the previous token cannot send Anna's position")
    eq(sync(), "of-anna a 120", "Anna gets the position after she signs back in")
end

-- Without an ID, the name supplied at sign-in identifies the account.
os.remove(dir .. "/abs_sync_journal.json")
login(nil, "reader-one", "of-reader-one"); record("a", 210)
login(nil, "reader-two", "of-reader-two"); eq(sync(), "", "two names without IDs are different accounts")
login(nil, "reader-one", "new-token"); eq(sync(), "new-token a 210", "the name survives a fresh token")
store.abs_user_id, store.abs_username, store.abs_api_token = "", "", "nameless"
record("a", 220); eq(sync(), "", "a sign-in without an ID or a name sends no position")
eq(JSON.decode(read(dir .. "/abs_sync_journal.json"))[2].position, 220, "the position waits on the Kobo")

-- A parser invocation and a failed cache write disclose no file paths.
do
    local previous_log = logged
    logged = {}
    local Parser = dofile(dir .. "/m4bparser.lua")
    local parser = Parser:new{ plugin_dir = dir .. "/private-parser-dir" }
    parser:parse(dir .. "/private-parser-source.mp3")
    io.open = function(path, mode)
        if path == list_file .. ".new" and mode == "w" then return nil, path .. ": Read-only file system", 30 end
        return fopen(path, mode)
    end
    check(not other:_saveIndex(), "the cache index write was refused")
    io.open = fopen
    local private_log = table.concat(logged, "\n")
    check(not private_log:find("private-parser", 1, true), "the parser's log contains no source or plugin path")
    check(not private_log:find(list_file, 1, true), "the cache error contains no index path")
    logged = previous_log
end

-- 23. The log of all of this names no item and no file.
local log = table.concat(logged, "\n")
for _, text in ipairs({ "Hollow", "Kettles", "Lanterns", "Marker", "Wren", ".mp3", ".part", "/audio" }) do
    check(not log:find(text, 1, true), "“" .. text .. "” is in the log")
end

-- 24. Download, resume, timer and Stop. The engine opens the real file paths
-- but never starts a decoder or an audio device.
do
    local id, journal = "parts", dir .. "/abs_sync_journal.json"
    local tracks = {}
    for i, d in ipairs({120.25, 180.5, 299.25}) do
        tracks[i] = { ino = i, duration = d, metadata = { filename = i .. ".mp3" } }
        server["/api/items/parts/file/" .. i .. "/download"] = "track" .. i
    end
    account("reader")
    local client = dofile(dir .. "/absclient.lua"):new{ server_url = store.abs_server_url, token = store.abs_api_token }
    local book = { id = id, media = { duration = 600, tracks = tracks, audioFiles = {
        tracks[3], { ino = 4, exclude = true, duration = 10 }, tracks[2], tracks[1] } } }
    server["/api/items/parts/file/4/download"] = "excluded"
    Browse._downloadItem(plugin, client, other, book)
    k.ui.advance(1)
    says("|Downloaded|"); closeAll()
    other:_loadIndex()
    local cached = other:getItem(id)
    eq(#cached.audio_files, 3, "playable tracks only")
    eq(read(cached.audio_files[1]), "track1", "server playback order")
    -- An expanded response can have no tracks yet and still list playable files.
    server["/api/items/raw"] = {id="raw", media={tracks={}, audioFiles={tracks[1], tracks[2]}}}
    server["/api/items/raw/file/1/download"], server["/api/items/raw/file/2/download"] = "one", "two"
    Browse._downloadItem(plugin, client, other, {id="raw"})
    k.ui.advance(1)
    closeAll()
    other:_loadIndex()
    local raw = other:getAudioPaths("raw")
    eq(raw and #raw, 2, "empty tracks falls back to audioFiles")
    eq(raw and read(raw[2]), "two", "usable files are downloaded")
    local files = {}
    for i = 1, 3 do files[i] = other:getItemAudioDir(id) .. "/" .. i .. ".mp3" end
    local lengths = { .12025, .1805, .29925 }
    local function index(paths, durations, total)
        cached.audio_files, cached.audio_durations, cached.duration = paths, durations, total or 600
        other.index.items[id] = cached
        assert(other:_saveIndex())
    end
    local aligned = { {start=0}, {start=120.25}, {start=300.75} }
    local progress
    server["/api/me/progress/parts"] = function()
        return progress == "none" and 404 or {currentTime=progress, lastUpdate=1700000000123}
    end
    local app, engine, ms
    local function play(at, expected, seconds, root)
        root = root or T.plugin()
        local App = dofile(root .. "/main.lua")
        T.upvalue(App.init, "Utils", dofile(root .. "/utils.lua"))
        T.upvalue(App._startAudioFile, "PLUGIN_PATH", dir .. "/")
        T.upvalue(App._startAbsSyncTimer, "UIManager", UI)
        T.upvalue(App._playAbsItem, "T", function(fmt, v) return (fmt:gsub("%%1", v)) end)
        T.upvalue(App._playAbsItem, "resumeRecording", function(_, _, _, _, resume) resume(); return true end)
        app = setmetatable({path=dir, _init_ok=true, ui=plugin.ui, getSetting=plugin.getSetting,
            setSetting=plugin.setSetting, notifyAudioPlaying=noop, _refreshNarrationCard=noop}, {__index=App})
        app._abs_sync = Sync:new{plugin=app, plugin_dir=dir}
        engine = dofile(root .. "/mediaengine.lua"):new{plugin=app, detectBackend=noop, probeDuration=noop,
            _durationOf=noop, setVolume=noop, stop=noop, closeDeviceVolume=noop, play=function(self)
                self.is_playing, self._play_start_time = true, UI:getTime()
                return true
            end}
        engine.backend = "silent"
        ms = dofile(root .. "/mediasync.lua"):new{plugin=app, media_engine=engine, showPlaybackBar=noop,
            _startSyncLoop=noop, _startPositionPoller=noop, _waitForStartPage=noop}
        app.media_sync, app.media_engine = ms, engine
        progress, offline = at, at == nil
        other:_loadIndex()
        k.ui.tick()
        dofile(root .. "/absbrowse.lua")._playCachedItem(app, other, id)
        eq(ms.current_playlist_idx, expected, "file on reopen")
        eq(engine._seek_offset, seconds, "seconds in the file")
    end
    local function tick()
        app:_startAbsSyncTimer()
        k.ui.advance(60)
        UI:unschedule(app._abs_sync_tick)
    end
    local function stop(at)
        if at then engine.getPosition = function() return at end end
        app:stopReadAlong()
        store = JSON.decode(JSON.encode(store))
    end
    local function reset()
        os.remove(journal)
        store.audio_positions, store.abs_resume_parts, store.bt_media_control = {}, {}, false
        store.playback_speed = 1
        account("reader")
    end
    reset()
    play(172.5, 2, 52.25) -- fresh download
    cached.chapters = { {start=0}, {start=145}, {start=410} }
    index(files, lengths, 600.001)
    local before = read(list_file)
    play(172.5, 2, 52.25)
    play(300.75, 3, 0)
    play(432, 3, 131.25)
    eq(read(list_file), before, "earlier index unchanged")
    offline = true
    stop(140)
    eq(app:_getSavedPosition(files[1]), nil, "never store a book time in file one")
    eq(app:_getSavedPosition(files[3]), 140, "file seconds for the old reader")
    play(nil, 3, 140)
    play("none", 3, 140)
    play(0, 1, 0)
    play(30, 1, 0)
    play(445, 3, 144.25)
    play(500.75, 3, 200)
    play(172.5, 2, 52.25)
    account("another"); play(nil, 1, 0)
    account("reader"); account(); play(nil, 3, 140)
    account("reader"); play(nil, 3, 140)
    store.abs_server_url = "https://other.example"
    play(nil, 1, 0)
    store.abs_server_url = "https://audio.example"
    index(files, { .10025, .2005, .29925 }); play(nil, 1, 0)
    index({files[2],files[1],files[3]}, lengths); play(nil, 1, 0)
    index({files[1],files[3]}, {.30075,.29925}); play(nil, 1, 0)
    index(files, lengths)
    os.remove(files[3]); play(nil, 1, 0); write(files[3], "restored")
    play(nil, 3, 140)
    offline, progress = false, 172.5
    app._abs_sync:syncAllLocalItems(client, { listCachedItems=function() return {cached} end })
    eq(app:_getSavedPosition(files[1]), 172.5, "pull uses the original first-file key")
    play(nil, 2, 52.25)
    -- Set FERN_AB_BASE to a clean copy of 74b8a98 to compare rollback and HTTP requests.
    local baseline = os.getenv("FERN_AB_BASE")
    if baseline then play(nil, 2, 27.5, baseline) end -- earlier chapter-count rule
    reset()
    index(files, {})
    play(172.5, 2, 27.5) -- the earlier chapter rule when lengths are missing
    offline = true
    stop(64)
    eq(app:_getSavedPosition(files[2]), 64)
    app:_savePosition(files[1], 60)
    play(nil, 1, 60)
    reset()
    cached.chapters = aligned
    index(files, lengths)
    play(432, 3, 131.25)
    account("another")
    offline = true
    stop(142)
    play(nil, 1, 0)
    account("reader"); play(nil, 3, 142)
    offline, progress = false, 172.5
    app._abs_sync:syncAllLocalItems(client, { listCachedItems=function() return {cached} end })
    play(nil, 2, 52.25)
    if baseline then play(nil, 2, 52.25, baseline) end
    reset()
    account()
    play(nil, 1, 0)
    ms:_onPlaybackComplete(ms._chain_generation)
    stop(66)
    play(nil, 2, 66) -- last known account after Log out
    account("another"); play(nil, 1, 0)
    reset()
    for _, durations in ipairs({ {}, {.12025,.1805}, {.1,.2,.2} }) do
        index(files, durations)
        play(172.5, 2, 52.25)
        offline = true
        stop(55)
        eq(app:_getSavedPosition(files[2]), 55, "legacy save with uncertain lengths")
        play(nil, 1, 0)
    end
    index({files[1]}, {.12025}, 120.25)
    play(75, nil, 75)
    offline = true
    stop(89)
    play(nil, nil, 89)
    reset()
    index(files, {120.25,180.5,299.25})
    play(172.5, 2, 52.25)
    offline = true
    engine:setSpeed(1.5)
    tick()
    eq(app:_getSavedPosition(files[2]), 142.25)
    play(nil, 2, 142.25)
    local skip
    engine.seek = function(_, n) skip=n end
    ms:skipForward(30); eq(skip,30)
    ms:skipBack(15); eq(skip,-15)
    ms:seekToChapter(3)
    eq(engine.current_path, files[3])
    eq(engine._seek_offset, 0)
    eq(ms._abs_item_id, nil, "a chapter change starts no new sync")
    stop(88)
    play(nil, 3, 88)
    app:_clearPosition(files[1])
    play(nil, 1, 0)
    ms:_onPlaybackComplete(ms._chain_generation)
    eq(engine.current_path, files[2])
    eq(ms._abs_item_id, nil, "automatic advance starts no new sync")
    stop(67)
    play(nil, 2, 67)
    if baseline then play(nil, 1, 0, baseline) end

    local function same(a, b)
        if type(a) ~= "table" or type(b) ~= "table" then return eq(a, b, "request field") end
        for k, v in pairs(a) do same(v, b[k]) end
        for k in pairs(b) do check(a[k] ~= nil, "request field " .. k) end
    end
    -- Compare the decision and next Stop with the installed plugin on the same index.
    local function anotherDevice(root, remote)
        reset()
        play(200, 2, 79.75, root)
        offline = true
        os.time = function() return 1700000000 end
        stop(79.75)
        trace = {}
        play(remote, 2, remote - 120.25, root)
        k.ui.advance(8)
        k.ui.tick()
        os.time = function() return 1700000008 end
        stop()
        os.time = now
        eq(#trace, 2, "one GET and one Stop")
        eq(trace[2] and trace[2].body.currentTime, remote + 8, "Stop follows the server")
        local requests = trace
        trace = nil
        return requests
    end
    for _, remote in ipairs({170, 230}) do
        local actual = anotherDevice(nil, remote)
        if baseline then same(actual, anotherDevice(baseline, remote)) end
    end
    reset()
    app:_savePosition(files[1], 60)
    play(200, 2, 79.75)
    offline = true
    stop(79.75)
    play(nil, 2, 79.75) -- file one has not changed since the later Stop
    play("none", 2, 79.75)
    local first = store.audio_positions[app:_getAudioPositionKey(files[1])]
    first.timestamp = first.timestamp + 1
    play(nil, 1, 60) -- same time in the book, newer record
    first.timestamp = first.timestamp - 1
    first.position = 61
    play(nil, 1, 61) -- different place at the same timestamp
    first.position = 60
    play(90, 1, 60) -- the original first-file time still wins within a minute
    play(120, 1, 60)
    play(121, 2, .75)

    -- A later Stop supersedes the timer save in the starting file.
    local function transition(root, how, start)
        reset()
        trace = {}
        local target = how == "automatic" and start + 1 or 3
        if start == 1 then play("none", 1, 0, root) else play(172.5, 2, 52.25, root) end
        app:_startAbsSyncTimer()
        k.ui.advance(60)
        eq(#trace, 2, "one GET and one timer request")
        if start == 1 then eq(app:_getSavedPosition(files[1]), 60, "timer saved file one") end
        if how == "automatic" then ms:_onPlaybackComplete(ms._chain_generation) else ms:seekToChapter(3) end
        eq(engine.current_path, files[target], how)
        k.ui.advance(60)
        k.ui.advance(60)
        UI:unschedule(app._abs_sync_tick)
        stop()
        eq(#trace, 2, "no new timer or Stop request after " .. how)
        eq(app:_getSavedPosition(files[target]), 120, "later file after " .. how)
        local requests = trace
        trace = nil
        if not root then play(nil, target, 120) end
        return requests
    end
    for start = 1, 2 do
        for _, how in ipairs({"automatic", "chapters"}) do
            local actual = transition(nil, how, start)
            if baseline then same(actual, transition(baseline, how, start)) end
        end
    end

    -- Playing file one again and stopping there replaces the later place.
    transition(nil, "automatic", 1)
    play(90, 1, 60)
    offline = true
    k.ui.advance(8)
    k.ui.tick()
    stop()
    play(nil, 1, 68)

    -- The optional clean plugin runs the identical course through the same HTTP recorder.
    local function course(root, durations)
        reset()
        index(files, durations)
        trace = {}
        play(172.5, 2, 52.25, root)
        engine.getPosition = function() return 83 end
        tick()
        eq(#trace, 2, "open and timer only")
        stop(95)
        eq(#trace, 3, "one Stop request")
        app._abs_sync:recordProgress("b", "other", 86, 3600, false)
        app._abs_sync:recordProgress("c", "another", 102, 720, false)
        app._abs_sync:flush(client)
        local requests = trace
        trace = nil
        eq(#requests, 4, "open, timer, Stop, batch")
        eq(requests[1].method, "GET")
        eq(requests[2].method, "POST")
        eq(requests[3].method, "POST")
        eq(requests[4].url, "https://audio.example/api/session/local-all")
        eq(#requests[4].body, 2, "unchanged batch form")
        return requests
    end
    local actual = course(nil, lengths)
    eq(actual[2].body.currentTime, 203.25, "timer in whole seconds")
    eq(actual[3].body.currentTime, 215.25, "stop in whole seconds")
    eq(actual[3].body.duration, 600, "book duration")
    if baseline then
        local previous = course(baseline, lengths)
        -- Only the two corrected numbers and their encoded byte count can differ.
        for i = 2, 3 do
            local a, b = actual[i], previous[i]
            eq(b.body.currentTime, (i == 2 and 83 or 95) + .12025)
            check(math.abs(b.body.duration - .6) < 1e-9)
            eq(a.body.duration, 600)
            a.body.duration, a.body.currentTime = b.body.duration, b.body.currentTime
            a.headers["Content-Length"] = b.headers["Content-Length"]
        end
        same(actual, previous)
        for _, ds in ipairs({{}, {.1,.2,.2}, {120.25,180.5,299.25}}) do
            same(course(nil, ds), course(baseline, ds))
        end
    end
    offline = false
end

-- 25. Without Fern's window the plugin's screens still work, on KOReader's own widgets.
package.loaded.fern_window, package.loaded.fern_wait = nil, nil
books = { item("a", "A Hollow Sky", "Sasha Wren", 8.2) }
local menu
T.module("ui/widget/menu", { new = function(_, o)
    o.handleEvent, o.paintTo, menu = noop, noop, o
    o.switchItemTable = function(self, _, list) self.item_table = list end
    return o
end })
store.abs_api_token = "token"
open("Browse libraries"); answer()
eq(menu.item_table[1].text, "Audiobooks"); menu.item_table[1].callback(); answer()
eq(menu.item_table[1].text, "Search"); eq(#menu.item_table, 3)
menu.close_callback()
eq(plugin._abs_lists[1] ~= nil and #plugin._abs_lists, 1, "Back to the libraries")
closeAll()

os.execute("rm -rf '" .. dir .. "'")
T.finish()
