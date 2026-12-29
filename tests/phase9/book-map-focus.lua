-- run-host:
-- covers: patches/FernNavigation.lua patches/FernNumber.lua patches/FernWindow.lua
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local H = T.use("navigation")
for _, landscape in ipairs({false, true}) do
    local k, Nav = H.scene(landscape)
    local toc = {}
    for i = 1, 65 do toc[i] = { tostring(i), i * 4, 1 } end
    local ui = H.book{ page = 4, toc = toc }
    local browser = Nav.pageBrowser(ui.thumbnail, 180)
    H.touch(k, browser, "bar", "hold")
    local map = H.top(k)
    local visible = map:control("line:18045") ~= nil
    print(("Numbered chapter 45 at page 180 visible: %s (%s, map page %d of %d)"):
        format(tostring(visible), landscape and "landscape" or "portrait", map.page, map.pages))
    H.check(visible, "Book map shows the selected numbered chapter")
    k.ui.reset()

    ui = H.book{ page = 1, settings = { book_map_flat = true } }
    map = Nav.bookMap(ui.thumbnail)
    local last_piece = 0
    for _, c in ipairs(map.controls) do
        last_piece = math.max(last_piece, tonumber(c.id:match("^piece:(%d+)$")) or 0)
    end
    H.check(last_piece > 1, "the first map page has several pieces")
    H.touch(k, map, "close")
    browser = Nav.pageBrowser(ui.thumbnail, last_piece)
    H.touch(k, browser, "bar", "hold")
    map = H.top(k)
    print(("Last piece at %d visible: %s (%s, map page %d)"):format(last_piece,
        tostring(map:control("piece:" .. last_piece) ~= nil), landscape and "landscape" or "portrait", map.page))
    H.check(map:control("piece:" .. last_piece), "flat Book map shows the selected piece")
    k.ui.reset()
end

local k, Nav = H.scene()
local toc = {}
for i = 1, 400 do toc[i] = { "Chapter " .. i, i, 1 } end
local ui = H.book{ page = 1, count = 400, toc = toc }
local clean, cleanups = ui.toc.cleanUpTocTitle, 0
function ui.toc:cleanUpTocTitle(...)
    cleanups = cleanups + 1
    return clean(self, ...)
end

local browser = Nav.pageBrowser(ui.thumbnail, 399)
cleanups = 0
H.touch(k, browser, "bar", "hold")
H.check(H.top(k):control("line:399Chapter 399"), "late selected chapter appears")
H.eq(cleanups, #toc, "opening the map visits the chapters once")
H.eq(ui.page, 1, "the selected page does not replace the reading page")
H.finish()
