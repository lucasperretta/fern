-- run-host:
-- covers: patches/storyteller-home/StorytellerHome.lua
-- covers: patches/FernStorage.lua patches/FernWindow.lua
-- covers: patches/*.lua settings/filemanager_menu_order.lua
-- covers: patches/storyteller-home/StorytellerHomeSearch.lua
-- tier: everyday
-- The Storage page (FernStorage.lua) in the real panel, over an invented library in a storage kept in memory. The
-- Storyteller Home controller and Audiobook Read-Along are stand-ins: what a removal does with the book's file, its
-- sidecar and its collections is tested on the real one in home/remove-download. Not a result on a Kobo.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local env = T.use("panel")
local H, k = env.hosts(), env.k
local check, eq, loaded = T.check, T.eq, package.loaded
local MB, NB = 1000000, "\u{A0}"

---- The storage ----------------------------------------------------------------------------------
-- files: path → bytes; a folder is every path above a file.
local HOME, PLUGIN = "/library", "/plugins/audiobook"
local DATA = loaded.datastorage.getDataDir()
local files, readable, total, free = {}, true, 0, 0
local contents = {} -- path → the text of a sidecar file
local changes = 0 -- calls that would change the storage
local function isFolder(path)
    for file in pairs(files) do if file:sub(1, #path + 1) == path .. "/" then return true end end
    return path == HOME and readable
end
local lfs, reads = loaded["libs/libkoreader-lfs"], loaded["libs/libkoreader-lfs"].attributes
local function invented(path) return path:sub(1, #HOME) == HOME or path:sub(1, 8) == "/plugins" or path:find("/cache", 1, true) end
function lfs.attributes(path, field)
    if not invented(path) then return reads(path, field) end
    if path:sub(1, #HOME) == HOME and not readable then return nil end
    local found = files[path] and { mode = "file", size = files[path], modification = 1 } or isFolder(path) and { mode = "directory", size = 0 }
    if field then return found and found[field] or nil end
    return found or nil
end
lfs.symlinkattributes = lfs.attributes
function lfs.dir(path)
    if not isFolder(path) or path:sub(1, #HOME) == HOME and not readable then error("cannot open " .. path) end
    local names, seen = { ".", ".." }, {}
    for file in pairs(files) do
        local name = file:sub(1, #path + 1) == path .. "/" and file:sub(#path + 2):match("^[^/]+")
        if name and not seen[name] then seen[name], names[#names + 1] = true, name end
    end
    local i = 0
    return function() i = i + 1; return names[i] end
end
local function removeUnder(path)
    for file in pairs(files) do
        if file == path or file:sub(1, #path + 1) == path .. "/" then free, files[file] = free + files[file], nil end
    end
end
loaded["ffi/util"].df = function() return total, free end
loaded["ffi/util"].realpath = function(path) return path end
loaded["apps/filemanager/filemanagerutil"] = { getHomeFolder = function() return HOME .. "/" end }
loaded["document/documentregistry"] = {
    hasProvider = function(_, name) return name:match("%.epub$") or name:match("%.pdf$") or name:match("%.png$") end,
    isImageFile = function(_, name) return name:match("%.png$") ~= nil end,
}
local os_remove, os_execute, os_rename, run = os.remove, os.execute, os.rename, dofile
os.remove = function(path)
    changes = changes + 1
    if not files[path] then return os_remove(path) end
    files[path], contents[path] = nil, nil
    return true
end
os.execute = function(...) changes = changes + 1; return os_execute(...) end
os.rename = function(...) changes = changes + 1; return os_rename(...) end
dofile = function(path) -- luacheck: ignore
    if not contents[path] then return run(path) end
    return assert(loadstring(contents[path], "=sidecar"))()
end
-- KOReader's own sidecar code reads these files; it removes every one it can't read.
local DocSettings = require("docsettings")
local function sidecar(path, text, suffix)
    local at = path:gsub("%.epub$", ".sdr/metadata.epub.lua") .. (suffix or "")
    files[at], contents[at] = #text, text
    return at
end

---- The narration plugin and the controller ------------------------------------------------------
local audio
local function narration()
    return { path = PLUGIN, _overlayCacheModule = function()
            return { _simpleHash = function(_, path) return (path:gsub("%W", "")) end }
        end,
        _removeOverlayCacheFor = function(self, path)
            changes = changes + 1
            if not self.stuck then removeUnder(PLUGIN .. "/cache/overlays/" .. path:gsub("%W", ""))
            else removeUnder(PLUGIN .. "/cache/overlays/" .. path:gsub("%W", "") .. "/audio") end
        end }
end
loaded.pluginloader = { getPluginInstance = function(_, name) return name == "audiobook" and audio or nil end }

local controller, asked
local function newController()
    asked = {}
    local home = { state = { books = {}, downloads = {} }, eligible = {}, busy = {}, reads = {}, rebuilt = 0 }
    function home:downloadedBook(path, earlier)
        home.reads[#home.reads + 1] = earlier or "fresh"
        if DocSettings:hasSidecarFile(path) then DocSettings:open(path) end -- as the real one
        return files[path] and self.eligible[path] or nil
    end
    function home:removalBlocked(path) return self.busy[path] end
    function home:takeDownload(path)
        asked[#asked + 1] = path
        if not self:downloadedBook(path) then return nil, "changed" end
        if self.busy[path] then return nil, self.busy[path] end
        if self.breaks then self.breaks(path) end
        if self.refuses then return nil, "failed" end
        removeUnder(path)
        return true
    end
    function home:rebuild() self.rebuilt = self.rebuilt + 1 end
    return home
end
-- Puts a book on the Kobo. how: "download" (unchanged), "edited" or nil (not from Storyteller).
local function book(title, mb, how, copy, folder)
    local path = HOME .. (folder or "") .. "/" .. title .. ".epub"
    files[path], free = mb * MB, free - mb * MB
    if how then
        local entry = { uuid = "id-" .. title, title = title, format = "readaloud" }
        table.insert(controller.state.books, entry)
        controller.state.downloads[entry.uuid] = { path = path, book = entry }
        if how == "download" then controller.eligible[path] = entry end
    end
    if copy then
        local at = PLUGIN .. "/cache/overlays/" .. path:gsub("%W", "")
        files[at .. "/audio/1.mp4"], files[at .. "/timing"] = (copy - 1) * MB, MB
        free = free - copy * MB
    end
    return path
end
local paper, small, field, amber
local function library()
    files, readable, total, free, changes = {}, true, 29000 * MB, 29000 * MB, 0
    audio, controller, contents = narration(), newController(), {}
    paper = book("Paper Mountains", 1300, "download", 1200)
    small = book("Small Weather", 1100, "download", nil, "/Winter")
    field = book("A Field Guide to Silence", 900, nil, 800)
    amber = book("The Amber House", 400, "edited")
    files[HOME .. "/cover.png"], files[HOME .. "/.hidden/other.epub"] = MB, 5 * MB
    files[DATA .. "/cache/pages"] = 100 * MB
    free = free - 106 * MB - 1894 * MB -- the last: Kobo's own files
end

---- The page -------------------------------------------------------------------------------------
local Storage = T.patch("FernStorage")
local Kobo = T.patch("KoboMenuPanel")
local Screens = T.patch("kobo-menu-screens")(Kobo)
local UI = env.UI
local panel, host
local function page()
    for _, widget in ipairs(panel.widgets) do if widget.controls and widget.items then return widget end end
end
local bookinfo -- what the file browser knows of the books
local function open(keep)
    if not keep then
        host = H.home_window("/home")
        host.bookinfo = bookinfo or host.bookinfo
        host.file_chooser._storyteller_home = controller
        panel = env.showPanel(Kobo, Screens, "home", host, 1)
    end
    eq(Storage.open(panel), true, "the page opens")
end
local function measured() k.ui.advance(2); panel:paintTo(env.canvas, 0, 0) end
local function texts(widget)
    local list = {}
    for _, item in ipairs((widget or page()).items) do if item.widget and item.widget.text then list[#list + 1] = item.widget.text end end
    return list
end
local function says(text, widget)
    for _, line in ipairs(texts(widget)) do if line == text then return true end end
    return false
end
local function index(text) for i, line in ipairs(texts()) do if line == text then return i end end return 0 end
local function offers(path) return page():control("remove:" .. path) ~= nil end
local function top() return UI._window_stack[#UI._window_stack].widget end
local function tapRemove(path) page():activate("remove:" .. path); return top() end
local function body(window) return table.concat(texts(window), "\n") end
local function inside(widget)
    for _, item in ipairs(widget.items) do
        local w = item.w or item.widget.getSize and item.widget:getSize().w or 0
        local h = item.h or item.widget.getSize and item.widget:getSize().h or 0
        -- Stock's box is as high as its lines; the stand-in's as the height it was given.
        if item.widget and item.widget.getAllLineCount then h = math.min(h, item.widget:getAllLineCount() * item.widget:getLineHeight()) end
        if item.x < 0 or item.y < 0 or item.x + w > widget.width + 1 or item.y + h > widget.height + 1 then
            return false, (item.widget and item.widget.text or "shape") .. " " .. item.x .. "+" .. w .. "," .. item.y .. "+" .. h
                .. " in " .. widget.width .. "x" .. widget.height
        end
    end
    return true
end

---- Opening only reads ---------------------------------------------------------------------------
eq(loaded.fern_panel_pages.storage, Storage, "the panel finds the page")
library()
eq(Storage.status(), "21.3" .. NB .. "GB available", "the value of the Storage row")
Storage.STEP = 0 -- every file is a step of its own
open()
check(says("Measuring…") and says("21.3" .. NB .. "GB") and says("7.7" .. NB .. "GB of 29.0" .. NB .. "GB used"),
    "free and used are there at once: " .. table.concat(texts(), " | "))
check(not says("Storyteller books") and not offers(paper), "no total and no Remove before the books are measured")
local steps = 0
while says("Measuring…") and steps < 200 do k.ui.advance(0.01); steps = steps + 1 end
check(steps > 5 and steps < 200, "measuring runs in steps: " .. steps)
Storage.STEP = 0.01
eq(changes, 0, "opening and measuring change nothing")
for name, size in pairs{ ["Storyteller books"] = "2.8" .. NB .. "GB", ["Other books"] = "900" .. NB .. "MB",
        ["Temporary copies"] = "2.1" .. NB .. "GB", ["Everything else"] = "1.9" .. NB .. "GB" } do
    eq(texts()[index(name) + 1], size, name)
end
check(says("About 3.6" .. NB .. "GB can be freed by removing Storyteller downloads."), "what can go, copies included")
check(index("Paper Mountains") < index("Small Weather") and index("Small Weather") < index("A Field Guide to Silence")
    and index("A Field Guide to Silence") < index("The Amber House") and index("Paper Mountains") > 0, "the largest first")
check(offers(paper) and offers(small), "an unchanged download can be removed, in a folder too")
check(not offers(field) and not offers(amber), "another book and an edited download cannot")
check(says("Not from Storyteller") and says("Storyteller, with narration"), "where each one is from")
check(not says("other") and not says("cover"), "hidden folders and pictures are no books")
check(inside(page()))

---- Sidecars that can't be read ------------------------------------------------------------------
-- KOReader's own code removes them when it opens the book. Opening the page must not.
library()
local GOOD = 'return { storyteller_book_uuid = "id-kept", doc_props = { title = "The Kept Title" } }'
local kept = {
    sidecar(field, ""), sidecar(field, GOOD, ".old"),                        -- an empty one, its copy holds
    sidecar(amber, "return { cut"), sidecar(amber, "return {}", ".old"),     -- neither holds
    sidecar(paper, "-- nothing"), sidecar(small, "return { cut"),
}
bookinfo = { getDocProps = function(_, path) -- as stock's, for a book Cover browser has no record of
    local props = DocSettings:open(path):readSetting("doc_props")
    return props and { display_title = props.title }
end }
local remove = os.remove
open()
measured()
bookinfo = nil
eq(changes, 0, "opening and measuring remove no sidecar")
for _, path in ipairs(kept) do check(files[path] and contents[path], "stays: " .. path) end
check(says("The Kept Title") and says("Storyteller") and not says("Not from Storyteller"), "the copy's link and title are read: "
    .. table.concat(texts(), " | "))
check(offers(small), "and the other books are measured")
eq(os.remove, remove, "removing works again afterward")
library()
open()
measured()

---- Cancel, an outside tap and Back --------------------------------------------------------------
for name, answer in pairs{ Cancel = function(q) q:activate("cancel") end, Back = function(q) q:onBack() end,
        outside = function(q) q:onGesture{ ges = "tap", pos = { x = 1, y = 1 } } end,
        hold = function(q) q:activate("primary", true); q:onBack() end } do
    local question = tapRemove(paper)
    check(body(question):find("Paper Mountains", 1, true) and body(question):find("This frees about 2.5" .. NB .. "GB: the book (1.3"
        .. NB .. "GB) and its temporary copies (1.2" .. NB .. "GB). Your reading progress, notes, highlights and collections stay. "
        .. "The book stays in Storyteller. Download it again over Wi-Fi (1.3" .. NB .. "GB).", 1, true), name .. ": the question: " .. body(question))
    page():activate("remove:" .. paper)
    eq(top(), question, name .. ": a second tap opens no second question")
    answer(question)
    check(question.closed and #asked == 0 and changes == 0 and files[paper] and offers(paper), name .. " changes nothing")
end

---- A removal ------------------------------------------------------------------------------------
local question = tapRemove(paper)
question:activate("primary")
eq(#asked, 1, "one removal")
check(not files[paper] and files[small] and files[field] and files[amber], "only that book goes")
check(files[PLUGIN .. "/cache/overlays/" .. field:gsub("%W", "") .. "/timing"], "another book's copies stay")
check(says("Removed. About 2.5" .. NB .. "GB freed.") and says("Paper Mountains"), "what went, and its title")
check(says("23.8" .. NB .. "GB") and says("About 1.1" .. NB .. "GB can be freed by removing Storyteller downloads."), "measured again")
eq(texts()[index("Temporary copies") + 1], "900" .. NB .. "MB", "its copies are not counted")
eq(texts()[index("Everything else") + 1], "1.9" .. NB .. "GB", "the rest is what it was")
eq(controller.rebuilt, 1, "Home shows it")
question:activate("primary")
eq(#asked, 1, "an answered question does nothing more")
page():onGesture{ ges = "tap", pos = { x = page().dimen.x + 5, y = page().dimen.y + 5 } }
check(not says("Paper Mountains") and says("Small Weather"), "the card goes with the next tap")

---- Refusals ------------------------------------------------------------------------------------
local REASONS = {
    open = { "This book is open. Close it, then remove the download.", "Open" },
    playing = { "This book is playing. Stop the narration, then remove the download.", "Playing" },
    downloading = { "This book is downloading. Remove the download when it has finished.", "Downloading" },
}
for why, words in pairs(REASONS) do
    -- Already so when the page is drawn: the row says it, without a button.
    library()
    controller.busy[paper] = why
    open()
    measured()
    check(says(words[2]) and not offers(paper) and offers(small), why .. ": the row says so")
    check(says("About 1.1" .. NB .. "GB can be freed by removing Storyteller downloads."), why .. ": it does not count as recoverable")
    -- So since the page was drawn, and so since the question was asked.
    for _, late in ipairs{ "page", "question" } do
        library()
        open()
        measured()
        local window
        if late == "page" then
            controller.busy[paper] = why
            window = tapRemove(paper)
        else
            tapRemove(paper)
            controller.busy[paper] = why
            top():activate("primary")
            window = top()
        end
        eq(body(window), words[1] .. "\nClose", why .. " since the " .. late)
        check(files[paper] and changes == 0, why .. ": nothing changed")
        check(offers(paper), why .. ": the page waits for the notice")
        window:onBack()
        check(says(words[2]) and not offers(paper), why .. ": then the row says so")
    end
end

---- A changed file, a failure and a removal that breaks off --------------------------------------
library()
open()
measured()
tapRemove(paper)
controller.eligible[paper] = nil
files[paper] = files[paper] + MB
top():activate("primary")
eq(body(top()), "Couldn’t remove the download.\nClose", "a file changed since the question stays")
top():onBack()
check(files[paper] and not offers(paper) and says("Paper Mountains") and changes == 0, "and can no longer be removed")
controller.eligible[small], files[small] = nil, nil
page():activate("remove:" .. small)
top():onBack()
check(not says("Small Weather"), "a book that is gone leaves the list")

library()
open()
measured()
controller.refuses = true
tapRemove(paper)
top():activate("primary")
eq(body(top()), "Couldn’t remove the download.\nClose", "a failure says so")
check(files[paper] and changes == 0, "the book and its copies stay")
top():onBack()
check(offers(paper) and not says("Removed. About 2.5" .. NB .. "GB freed."), "it can be tried again")
controller.refuses, controller.breaks = nil, function() error("stopped") end
tapRemove(paper)
top():activate("primary")
eq(body(top()), "Couldn’t remove the download.\nClose", "an error before the file went is a failure")
top():onBack()
controller.breaks = function(path) removeUnder(path); error("stopped") end
audio.stuck = true
tapRemove(paper)
top():activate("primary")
check(says("Removed. About 2.5" .. NB .. "GB freed.") and not files[paper], "an error after it went is a removal: "
    .. table.concat(texts(), " | "))
eq(texts()[index("Temporary copies") + 1], "901" .. NB .. "MB", "a copy that stays is still counted")

---- Nothing to read, nothing to remove -----------------------------------------------------------
library()
readable = false
eq(Storage.status(), nil, "no number in the Storage row")
open()
eq(table.concat(texts(), "|"), "Couldn’t read the storage.|Retry", "no number is better than a wrong one")
page():activate("retry")
eq(table.concat(texts(), "|"), "Couldn’t read the storage.|Retry", "still not")
readable = true
page():activate("retry")
measured()
check(offers(paper), "Retry reads it")
library()
open()
local dir = lfs.dir
lfs.dir = function(path) if path == HOME then error("cannot open " .. path) end return dir(path) end
measured()
eq(table.concat(texts(), "|"), "Couldn’t read the storage.|Retry", "a Home folder that can't be listed is not an empty one")
lfs.dir = dir
free = total + 1
eq(Storage.status(), nil, "more free than there is: no number")

library()
files = { [DATA .. "/cache/pages"] = MB }
open()
measured()
check(says("No Storyteller downloads to remove.") and says("Books, largest first"), "no books")
library()
controller.busy[paper], controller.busy[small] = "open", "playing"
open()
measured()
check(says("No downloads can be removed right now."), "none can go now")
library()
controller.takeDownload = nil
open()
measured()
check(not offers(paper) and not offers(small), "no Remove without the checked removal")

---- A running download, a linked copy and little space -------------------------------------------
library()
sidecar(field, 'return { storyteller_book_uuid = "id-field" }')
files["/library/.part"] = 400 * MB
controller.state["download:id-tides"] = { book = { uuid = "id-tides", title = "A Map of Tides" }, partial = "/library/.part",
    expected_size = 700 * MB }
controller.state["download:id-next"] = { book = { uuid = "id-next", title = "Hours of Glass" }, partial = "/library/.none", waiting = true }
free = 900 * MB
open()
measured()
check(says("A Map of Tides") and says("Storyteller, 400" .. NB .. "MB of 700" .. NB .. "MB") and says("Downloading"), "what it has so far")
check(not says("Hours of Glass"), "a waiting one takes no space")
check(says("Storyteller") and not says("Not from Storyteller"), "a book linked to Storyteller is not called foreign")
check(says("Almost full. When it starts, Fern clears prepared narration, except the open book’s."), "little space")
audio = nil
open()
measured()
check(not says("Almost full. When it starts, Fern clears prepared narration, except the open book’s."), "without the plugin nothing clears it")

---- A download that changes while the page is open -----------------------------------------------
-- The controller calls transferChanged when a download starts, and when it ended, failed or was canceled.
local PART = "/library/.part"
local function downloading()
    library()
    files[PART], free = 400 * MB, free - 400 * MB
    controller.state["download:id-tides"] = { book = { uuid = "id-tides", title = "A Map of Tides" }, partial = PART,
        expected_size = 700 * MB }
    open()
    measured()
    check(says("A Map of Tides") and says("Downloading"), "it is downloading")
end
local function ended() controller.state["download:id-tides"] = nil end
local function published()
    ended()
    files[PART], free = nil, free + 400 * MB
    return book("A Map of Tides", 700, "download")
end
downloading()
eq(#UI:scheduled(), 0, "nothing asks again and again while it runs")
local tides = published()
Storage.transferChanged()
Storage.transferChanged() -- the next one started
panel:updateItems(panel.page) -- as any tap does
check(not says("Measuring…") and says("A Map of Tides"), "the list stays while it is measured again")
local drawn = #UI.dirty
measured()
check(says("700" .. NB .. "MB") and not says("Downloading") and offers(tides), "a finished download is a book: "
    .. table.concat(texts(), " | "))
local updates = 0
for i = drawn + 1, #UI.dirty do if UI.dirty[i].widget == panel then updates = updates + 1 end end
check(updates <= 1, "drawn once: " .. updates)
eq(#UI:scheduled(), 0, "and measured once")

for name, partial in pairs{ failed = true, canceled = false } do
    downloading()
    ended()
    if not partial then files[PART], free = nil, free + 400 * MB end
    Storage.transferChanged()
    measured()
    check(not says("A Map of Tides") and not says("Downloading") and offers(paper), name .. ": its row goes")
end

library()
open()
measured()
files[PART], free = 1 * MB, free - 1 * MB
controller.state["download:id-tides"] = { book = { uuid = "id-tides", title = "A Map of Tides" }, partial = PART }
Storage.transferChanged()
measured()
check(says("A Map of Tides") and says("Downloading"), "one that starts gets its row")

-- A removal while one runs: what it received meanwhile is its own, not Everything else.
downloading()
files[PART], free = 500 * MB, free - 100 * MB
tapRemove(paper)
top():activate("primary")
check(says("500" .. NB .. "MB") and says("Storyteller, 500" .. NB .. "MB of 700" .. NB .. "MB"), "its row has the new size")
eq(texts()[index("Everything else") + 1], "1.9" .. NB .. "GB", "the rest is what it was")
eq(texts()[index("Storyteller books") + 1], "2.0" .. NB .. "GB", "the bytes count as Storyteller's")

-- While the question is open, and while the page is being measured again.
downloading()
question = tapRemove(paper)
published()
Storage.transferChanged()
measured()
check(not question.closed and top() == question, "a question stays open")
question:activate("primary")
check(not files[paper] and not offers(paper) and says("A Map of Tides") and not says("Downloading"), "and removes its book")
downloading()
Storage.STEP = 0
published()
Storage.transferChanged()
k.ui.advance(0.12)
check(#UI:scheduled() > 0, "still measuring")
tapRemove(paper)
top():activate("primary")
Storage.STEP = 0.01
measured()
check(not offers(paper) and offers(tides), "a book removed meanwhile does not come back")

---- Earlier sign-ins' records -------------------------------------------------------------------
-- One measuring gives the controller one place to keep what it read; the tap and the answer give none.
library()
open()
measured()
local reads = controller.reads
check(#reads == 4 and type(reads[1]) == "table", "measuring gives a place to keep them")
for i = 2, #reads do eq(reads[i], reads[1], "the same one for every book") end
controller.reads = {}
tapRemove(paper)
top():activate("primary")
for _, read in ipairs(controller.reads) do eq(read, "fresh", "the tap and the answer read again") end
check(#controller.reads > 0, "they did ask")
controller.reads = {}
Storage.transferChanged()
measured()
check(type(controller.reads[1]) == "table" and controller.reads[1] ~= reads[1], "and so does the next measuring")

---- The Sleep screen ----------------------------------------------------------------------------
-- Nothing is drawn under it. SleepScreen is KOReader's own, as far as every way out of it goes.
local SleepScreen = { cleanup = function() k.device.screen_saver_mode = false end }
loaded["ui/screensaver"] = SleepScreen
local draws, update = 0, Kobo.Panel.updateItems
function Kobo.Panel:updateItems(...) draws = draws + 1; return update(self, ...) end
for name, wake in pairs{
    -- With no delay the Sleep screen goes first, then the panel hears of the wake.
    ["at once"] = function() SleepScreen:cleanup(); panel:refreshSoon() end,
    -- With a delay, a tap or a gesture to leave it, the wake comes first.
    ["later"] = function() panel:refreshSoon(); k.ui.advance(1); draws = 0; SleepScreen:cleanup() end,
} do
    library()
    open()
    draws, k.device.screen_saver_mode = 0, true
    k.ui.advance(2)
    eq(draws, 0, name .. ": measured under the Sleep screen, not drawn")
    wake()
    k.ui.advance(0.01)
    eq(draws, 1, name .. ": drawn once after the wake")
    check(offers(paper) and not says("Measuring…"), name .. ": and up to date")

    downloading()
    draws, k.device.screen_saver_mode = 0, true
    ended()
    Storage.transferChanged()
    k.ui.advance(2)
    eq(draws, 0, name .. ": a download that ends draws nothing either")
    wake()
    k.ui.advance(0.01)
    check(draws == 1 and not says("Downloading"), name .. ": its row is gone after the wake")
end
SleepScreen:cleanup()
k.ui.advance(1)
eq(draws, 1, "a sleep without a change draws nothing more")
Kobo.Panel.updateItems = update
k.device.screen_saver_mode = nil

---- Leaving the page ----------------------------------------------------------------------------
-- Whichever way, nothing keeps its list, which holds the panel, Home's window and the books.
for name, leave in pairs{
    Back = function() panel:backToUpperMenu() end,
    ["another category"] = function() panel:switchMenuTab(2) end,
    ["closing the panel"] = function() UI:close(panel) end,
    ["closing it from a page above"] = function()
        panel:onMenuSelect({ text = "About", sub_item_table = { { text = "A row" } } })
        UI:close(panel)
    end,
    ["closing it under the Sleep screen"] = function()
        k.device.screen_saver_mode = true
        Storage.transferChanged()
        k.ui.advance(2)
        UI:close(panel)
        SleepScreen:cleanup()
        k.device.screen_saver_mode = nil
        k.ui.advance(1)
    end,
} do
    downloading()
    local left = setmetatable({ panel.item_table }, { __mode = "v" })
    leave()
    if panel.closed then panel, host = nil, nil end
    UI:reset()
    collectgarbage()
    collectgarbage()
    check(left[1] == nil, name .. ": the page is let go")
end

downloading()
UI:close(panel)
Storage.transferChanged()
eq(#UI:scheduled(), 0, "after closing nothing is measured")
downloading()
panel:backToUpperMenu()
Storage.transferChanged()
eq(#UI:scheduled(), 0, "nor after Back")

---- A folder outside Home ------------------------------------------------------------------------
library()
loaded.fern_storyteller_storage = function() return controller end
host = H.home_window("/elsewhere", 150)
panel = env.showPanel(Kobo, Screens, "home", host, 1)
open(true)
measured()
check(offers(paper), "the page knows the downloads there too")
loaded.fern_storyteller_storage = nil

---- Closing --------------------------------------------------------------------------------------
library()
Storage.STEP = 0
open()
k.ui.advance(0.01)
UI:close(panel)
eq(#UI:scheduled(), 0, "closing the panel stops measuring")
library()
open()
k.ui.advance(0.01)
panel:backToUpperMenu()
k.ui.advance(0.05)
eq(#UI:scheduled(), 0, "so does Back")
Storage.STEP = 0.01
library()
open()
measured()
question = tapRemove(paper)
UI:close(panel)
check(question.closed and files[paper] and #asked == 0, "a question closes with the panel, unanswered")

---- Pages of books, long text, both orientations -------------------------------------------------
local LONG = "The Cartographer’s Daughters and the Island That Would Not Hold Still, Not Even for the Census Takers of the "
    .. "Northern Harbors, With a Preface, Two Afterwords and the Complete Correspondence of Its Eleven Lighthouse Keepers"
local scaled = k.screen.scaleBySize
for _, case in ipairs{ { false, 1 }, { true, 1 }, { false, 1.3 }, { true, 1.3 } } do
    local wide, larger = unpack(case)
    local name = (wide and "landscape, " or "upright, ") .. (larger == 1 and "usual text: " or "larger text: ")
    k.screen.scaleBySize = function(self, size) return math.floor(scaled(self, size) * larger + 0.5) end
    k.screen.getWidth = function() return wide and 1680 or 1264 end
    k.screen.getHeight = function() return wide and 1264 or 1680 end
    k.screen.getSize = function() return env.Geom:new{ x = 0, y = 0, w = wide and 1680 or 1264, h = wide and 1264 or 1680 } end
    library()
    local long = book(LONG, 2000, "download")
    for i = 1, 14 do book("Invented Book " .. i, 100 + i, "download") end
    open()
    measured()
    local widget = page()
    check(inside(widget))
    check(widget.height + panel.head_h <= panel.max_h, name .. "the page fits the panel")
    eq(panel.page_num, 1, name .. "the panel adds no pages of its own")
    local pages = 0
    for _, line in ipairs(texts()) do pages = tonumber(line:match("^1 / (%d+)$")) or pages end
    check(pages > 1, name .. "the books have pages")
    widget:onPageBack()
    check(says("1 / " .. pages), name .. "nothing before the first page")
    local seen = {}
    for at = 1, pages do
        check(says(at .. " / " .. pages), name .. "page " .. at)
        check(inside(page()))
        for _, control in ipairs(page().controls) do
            local path = control.id:match("^remove:(.*)")
            if path then
                seen[path] = (seen[path] or 0) + 1
                check(control.h >= 100 and control.w >= 130, name .. "a large target")
            end
        end
        if at == 1 then page():onPageForward()
        else
            local d = page().dimen
            page():onGesture{ ges = "swipe", direction = "west", pos = { x = d.x + 200, y = d.y + 200 } }
        end
    end
    check(says(pages .. " / " .. pages), name .. "nothing after the last page")
    local count = 0
    for _, times in pairs(seen) do count = count + times end
    eq(count, 17, name .. "each download has its Remove once")
    page():onGesture{ ges = "swipe", direction = "east", pos = { x = page().dimen.x + 200, y = page().dimen.y + 200 } }
    check(says((pages - 1) .. " / " .. pages), name .. "and back")
    while page():control("prev") and page():control("prev").enabled do page():onPageBack() end
    question = tapRemove(long)
    check(not question.textViews and body(question):find("“" .. LONG .. "”", 1, true), name .. "the question shows the whole title")
    check(question.dimen.h <= k.screen:getHeight(), name .. "and fits")
    question:onBack()
end
-- Run the actual download verifier. Count UUID reads on catalog rows
-- and opens of sidecars with no link, before any title lookup.
do
    local dir = T.repo .. "/patches/storyteller-home"
    local fake = { ["ui/uimanager"] = { nextTick = function() end }, ["ui/network/networklistener"] = {},
        ["ui/network/manager"] = {}, ["ui/widget/buttondialog"] = {}, ["ui/widget/infomessage"] = {},
        ["ffi/sha2"] = {}, json = {}, userpatch = {} }
    local scope = setmetatable({ dofile = function() return {} end,
        require = function(name) return fake[name] or require(name) end }, { __index = _G })
    local Home = setfenv(assert(loadfile(dir .. "/StorytellerHome.lua")), scope)(dir)
    library()
    files, contents, controller = {}, {}, newController()
    local state, active = controller.state, controller.state
    controller.downloadedBook, controller.takeDownload = Home.downloadedBook, Home.takeDownload
    T.upvalue(Home.downloadedBook, "accountState", function() return active end)
    T.upvalue(Home.downloadedBook, "removedBooks", function() return {} end)
    local probes, opens, original = 0, 0, DocSettings.open
    local function row(id)
        return setmetatable({ title = id }, { __index = function(_, field)
            if field == "uuid" then probes = probes + 1; return id end
        end })
    end
    for i = 1, 1000 do state.books[i] = row("item" .. i) end
    for i = 1, 100 do sidecar(book("local" .. i, 1), 'return { page = 1 }') end
    function DocSettings:open(...)
        opens = opens + 1
        return original(self, ...)
    end
    open()
    measured()
    DocSettings.open = original
    eq(opens, 100, "one open per sidecar even without a link")
    eq(probes, 1000, "one pass over catalog rows for all files")
    local path = HOME .. "/local1.epub"
    state.downloads.item1 = { path = path, size = MB, modified = 40 }
    state.downloads.item2 = { path = path, size = MB, modified = 1 }
    state.downloads.item3 = { path = path, size = MB, modified = 1 }
    open()
    measured()
    check(offers(path) and says("item2"), "first matching record in catalog order after a stale one")
    tapRemove(path)
    sidecar(path, 'return { storyteller_book_uuid = "other" }')
    top():activate("primary")
    check(files[path] and changes == 0 and body(top()):find("Couldn’t remove", 1, true),
        "a different link after the question prevents removal")
    top():onBack()
    active = {}
    open()
    measured()
    check(not offers(path), "another account cannot remove the download")
end
T.finish()
