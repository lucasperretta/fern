-- run-host:
-- covers: patches/kobo-menu-icons/fern.svg
-- covers: patches/FernPlugin.lua
-- tier: everyday
-- The Fern name in stock's windows and menus: the file browser's title, the Restart row, stock's About with the
-- frond, its credit and license, and the upstream version, updater and guide rows that go.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader()
local check, eq = T.check, T.eq

local shown = {}
T.module("ui/bidi", { ltr = function(text) return text end })
function k.ui.manager:show(widget) shown[#shown + 1] = widget end
T.module("ui/widget/infomessage", { new = function(_, o) return o end })
T.module("userpatch", { registerPatchPluginFunc = function() end }) -- its use: no-koreader-logo.lua
T.module("version", { getCurrentRevision = function() return "v2026.07.1" end })
local RenderImage = T.module("ui/renderimage", { renderSVGImageFile = function(_, file, w, h) return { file = file, w = w, h = h } end })
local FileManager = T.module("apps/filemanager/filemanager", { title = "KOReader" })
local MenuSorter = T.module("ui/menusorter", { mergeAndSort = function(_, _, items) return items end })
local function menuClass(prefix)
    local Menu = {}
    function Menu:setUpdateItemTable()
        self.menu_items = {
            about = { text = "About", keep_menu_open = true, callback = function() error("stock About") end },
            restart_koreader = { text = "Restart KOReader", callback = function() return "stock restart" end },
        }
        MenuSorter:mergeAndSort(prefix, self.menu_items)
        return "built"
    end
    return Menu
end
local HomeMenu, ReaderMenu = menuClass("filemanager"), menuClass("reader")
T.module("apps/filemanager/filemanagermenu", HomeMenu)
T.module("apps/reader/modules/readermenu", ReaderMenu)
local Fern = T.patch("2-fern-name")
for _, prefix in ipairs{ "reader", "filemanager", "other" } do
    local items = MenuSorter:mergeAndSort(prefix, { ota_update = {}, version = {}, quickstart_guide = {}, report_bug = {}, about = {} })
    check((items.quickstart_guide ~= nil) == (prefix == "other"), prefix .. ": no guide in the menu or search")
    check((items.version ~= nil) == (prefix == "other"), prefix .. ": hide only the upstream version row")
    check((items.ota_update ~= nil) == (prefix == "other"), prefix .. ": keep the upstream updater hidden")
    check(items.about and items.report_bug, prefix .. ": retain About and Report a bug")
end
local guide = require("ui/quickstart")
check(guide:isShown() and not guide.getQuickStart and guide.quickstart_filename == "", "no guide access on startup or upgrade")
eq(FileManager.title, "Fern", "file browser title")
for label, Menu in pairs({ Home = HomeMenu, reader = ReaderMenu }) do
    local menu = setmetatable({}, { __index = Menu })
    eq(menu:setUpdateItemTable(), "built", label .. ": the menu is built as before")
    local about = menu.menu_items.about
    check(about.text == "About" and about.keep_menu_open == true, label .. ": the About row is the stock row")
    shown = {}
    about.callback()
    eq(#shown, 1, label .. ": About opens one dialog")
    local text = shown[1].text
    check(text:match("^Fern\n"), label .. ": About is titled Fern")
    check(text:find("\nBased on KOReader\n", 1, true), label .. ": About credits the upstream project")
    check(text:find("Licensed under Affero GPL v3. All dependencies are free software.", 1, true),
        label .. ": About keeps the AGPL notice")
    check(not text:find("2026", 1, true) and select(2, text:lower():gsub("koreader", "")) == 1, label .. ": one unversioned credit")
    check(shown[1].image and shown[1].image.file == T.repo .. "/patches/kobo-menu-icons/fern.svg" and shown[1].alpha == true,
        label .. ": About shows the frond")
    local size = k.screen:scaleBySize(2 * G_defaults:readSetting("DGENERIC_ICON_SIZE"))
    eq(shown[1].image_width, size, label .. ": the frond is twice the stock icon size")
    eq(shown[1].image_height, size, label .. ": the frond is square")
    local restart = menu.menu_items.restart_koreader
    eq(restart.text, "Restart Fern", label .. ": the Restart row names Fern")
    eq(restart.callback(), "stock restart", label .. ": Restart keeps the stock action")
end
local logo = io.open(Fern.logo)
check(logo ~= nil, "the frond file ships with the patches")
if logo then logo:close() end
function RenderImage.renderSVGImageFile() error("no renderer") end
shown = {}
Fern.showAbout()
check(shown[1] and shown[1].image == nil and shown[1].icon == nil, "without the frond, About asks for no KOReader icon")

T.finish()
