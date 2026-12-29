-- run-host:
-- covers: patches/*.lua patches/storyteller-home/*.lua patches/fern-shelf-icons/*.svg
-- covers: patches/kobo-menu-icons/*/*.svg assets/home-backgrounds/* icons/lucide-fine/*.svg
-- covers: tests/support/*.lua tests/home/s*/*.lua tests/phase9/support/*.lua
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local lists = T.use("lists")
for _, show in ipairs{ false, true } do
    local L = lists{ books = 1 }
    local path = L.path .. "/book01.epub"
    G_reader_settings:saveSetting("library_show_current_book", show)
    require("readhistory"):addItem(path)
    L.home.chooser():refreshPath()
    L.paint()
    local manager = L.manager()
    manager.history:onShowHist()
    L.paint()
    L.hold("book01")
    L.sheets.tap("More actions")
    L.sheets.tap("Select books")
    L.tap("actions")
    L.row("Selection & file options")
    L.row("Select in file browser")
    L.paint()
    local grid = L.home.chooser()
    local tile = assert(L.home.tile(path))
    local check = false
    local Icon = require("ui/widget/iconwidget")
    local paint = Icon.paintTo
    function Icon:paintTo(bb, x, y)
        if self.icon == "lucide-fine/check" then check = true end
        return paint(self, bb, x, y)
    end
    tile:paintTo(L.k.screen.bb, tile.dimen.x, tile.dimen.y)
    Icon.paintTo = paint
    T.check(check, "the Home tile draws the selection mark")
    T.eq(manager.selected_files[path], true, "the handoff includes the visible book")
    T.eq(tile.entry.dim, true, "Show current book=" .. tostring(show) .. " first paint has a check")
    grid:onMenuSelect(tile.entry)
    T.eq(not manager.selected_files or manager.selected_files[path] == nil, true,
        "Show current book=" .. tostring(show) .. " first tap deselects the book")
end
T.finish()
