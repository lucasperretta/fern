-- run-host:
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg
-- covers: patches/2-fern-library-folder.lua patches/FernHills.lua patches/FernHomeColors.lua
-- covers: patches/FernCurrentBook.lua patches/FernHardcover.lua patches/FernHardcoverCover.lua
-- covers: patches/FernRoundedCorners.lua patches/FernScrollBar.lua patches/KoboPopup.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua patches/storyteller-home/*.lua
-- covers: tests/home/support/folder.lua
-- tier: everyday
-- Generated covers in the Home folder view, with long words to exercise hyphenation.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
T.koreader{ ui = "stock", settings = { show_parent_folder = false, library_show_shelves = false } }
local home = T.use("grid")
home.link("patches")
for _, name in ipairs({ "socket", "socket.http", "ssl.https" }) do T.module(name, {}) end
T.module("ui/network/manager", { isWifiOn = function() return false end, isConnected = function() return false end })
local books = require("bookinfomanager")
local get = books.getBookInfo
function books:getBookInfo(path, with_cover)
    local info = get(self, path, false)
    if not info or not path:match("/book%d+%.epub$") then return get(self, path, with_cover) end
    local number = tonumber(path:match("(%d+)%.epub$"))
    local titles = { "Donaudampfschifffahrtsgesellschaft", "Wahrscheinlichkeitsrechnung", "Bundesausbildungsförderungsgesetz" }
    info.title = titles[number % #titles + 1] .. " " .. titles[(number + 1) % #titles + 1]
    info.authors = "Fremdsprachenunterricht"
    info.language = path:match("^/library/Sea/") and "de" or "en"
    info.has_cover = nil
    return info
end
require("util").calcFreeMem = function() return 512 * 1048576 end
local F = T.use("folder")
-- The stock widget stand-in measures characters but does not report splitting a word.
local Box = T.use("widgets").TextBoxWidget
local newBox = Box.new
function Box:new(options)
    local box = newBox(self, options)
    if options.lang and options._updateLayout then
        for word in options.text:gmatch("%S+") do
            local characters = select(2, word:gsub("[^\128-\191]", ""))
            if characters * box.face.size / 2 > box.width then
                box.has_split_inside_word = true
                break
            end
        end
    end
    return box
end
home.addBooks(65, F.SEA)
local open, run = io.open, dofile
local pattern_opens, module_loads = 0, 0
function io.open(path, ...)
    if path:match("^data/hyph/") then
        if path:match("%.pattern$") then pattern_opens = pattern_opens + 1 end
        path = T.stock() .. "/" .. path
    end
    return open(path, ...)
end
function dofile(path) -- luacheck: ignore
    if path:match("/FernHills%.lua$") then module_loads = module_loads + 1 end
    return run(path)
end
local function measure(label, draw)
    pattern_opens, module_loads = 0, 0
    local start = os.clock()
    draw()
    print(("%s: %d pattern opens, %d Hills loads, %.3f ms"):format(label, pattern_opens, module_loads, 1000 * (os.clock() - start)))
    return pattern_opens, module_loads
end

local cold_reads = measure("Folder first page", function() F.open(); F.draw() end)
T.eq(cold_reads, 1, "the folder loads its dictionary once")
local function turn(delta)
    F.panel():turn(delta)
    F.draw()
end
local reads, loads = measure("Folder first visit to page two", function() turn(1) end)
local grid = F.view()
local first = grid.items[grid:pageItems()].path
local face = grid.cache[first].bb
T.check(grid.cache[first].none, "page two contains a generated cover")
T.check(reads == 0, "the first visit reuses the language patterns from page one")
T.check(loads == 0, "the first visit reuses the Hills module")
turn(-1)
reads, loads = measure("Folder return to page two", function() turn(1) end)
T.eq(reads, 0, "a return visit reads no patterns")
T.eq(loads, 0, "a return visit loads no Hills module")
T.check(rawequal(grid.cache[first].bb, face), "a return visit reuses the exact generated bitmap")
for _ = 1, 3 do turn(1) end
local count = 0
for _, cached in pairs(grid.cache) do if cached.none then count = count + 1 end end
T.check(count <= 3 * grid.grid.cols * grid.grid.rows, "keeps generated covers of at most three pages")
T.eq(grid.cache[first], nil, "the least recently viewed page is evicted")
T.eq(face:getAllocated(), 0, "eviction frees the bitmap")
F.panel():close()
F.draw()

home.addBooks(45)
local chooser = home.show()
reads = measure("Home first visit to page two", function() chooser:onGotoPage(2); home.paint() end)
T.check(reads <= 1, "Home loads its dictionary at most once")
local tile = home.tiles()[1]
T.check(tile._underline_container[1][1][1]._fern_hills, "Home paints Hills for the same fixture")
chooser:onGotoPage(1)
home.paint()
reads = measure("Home return to page two", function() chooser:onGotoPage(2); home.paint() end)
T.eq(reads, 0, "Home's next visit needs no dictionary reads")
io.open, dofile = open, run -- luacheck: ignore
T.finish()
