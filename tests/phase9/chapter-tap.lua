-- run-host:
-- covers: patches/FernNavigation.lua patches/FernNumber.lua patches/FernWindow.lua
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local H = T.use("navigation")
local k, Nav = H.scene()
for _, browser in ipairs({false, true}) do
    G_reader_settings:saveSetting("book_map_tap_to_page_browser", browser)
    local ui = H.book{ toc = {{"12", 1, 1}, {"2", 11, 1}} }
    local map = Nav.bookMap(ui.thumbnail)
    local rows = {}
    for _, c in ipairs(map.controls) do
        if c.id:match("^line:") then rows[#rows + 1] = c end
    end
    table.sort(rows, function(a, b) return a.y < b.y end)
    H.eq(#rows, 2, "the map displays both chapter rows")
    H.touch(k, map, assert(rows[2]))
    if browser then
        local pages = H.top(k)
        H.check(pages ~= map, "the row opens Page browser")
        local first = pages:control("page:1") and 1 or pages:control("page:11") and 11
        print("Second row opens thumbnails containing page " .. tostring(first))
        H.check(pages:control("page:11"), "the browser opens at the second chapter")
        H.eq(ui.page, 34, "previewing the chapter leaves the reading page alone")
    else
        print("Second row opens page " .. ui.page)
        H.eq(ui.page, 11, "the second row opens the second chapter")
    end
    k.ui.reset()
end
H.finish()
