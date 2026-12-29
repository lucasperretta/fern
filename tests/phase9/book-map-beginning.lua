-- run-host:
-- covers: patches/FernNavigation.lua patches/FernNumber.lua patches/FernWindow.lua
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local H = T.use("navigation")
local k, Nav = H.scene()
local ui = H.book{ page = 1, count = 101, toc = {{"Part", 12, 1}, {"First chapter", 12, 2}} }
local grid = Nav.bookMap(ui.thumbnail)
local beginning = grid:control("line:1Beginning")
H.touch(k, grid, "line:12First chapter")
H.check(H.top(k):control("page:12"), "the first chapter still begins at page 12")
H.touch(k, H.top(k), "close")
H.touch(k, grid, "line:1Beginning")
H.check(H.top(k):control("page:1"), "Beginning opens the first page in Page browser")
H.touch(k, H.top(k), "close")
H.touch(k, grid, "close")
local overview = Nav.bookMap(ui.thumbnail, true)
local first, eleventh = overview:control("piece:1"), overview:control("piece:11")
print(("Book map Beginning: %s, overview page 1: %s, page 11: %s, page 12: %s"):format(
    tostring(beginning ~= nil), tostring(first ~= nil), tostring(eleventh ~= nil),
    tostring(overview:control("piece:12") ~= nil)))
H.check(beginning, "grid covers the pages before the first group")
H.check(first, "overview covers the first ten pages")
H.check(eleventh, "overview covers page 11")
H.check(overview:control("piece:12"), "overview still covers the first chapter")
H.touch(k, overview, "piece:11")
H.check(H.top(k):control("page:11"), "the last page before the group opens in Page browser")
H.eq(ui.page, 1, "the preview leaves the book at the first page")
H.finish()
