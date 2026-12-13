-- One chrome for the stock windows (CS2): every stock title bar with a ×
-- takes the popup family's header (title left in the UI sans bold, the one
-- × at its shared size, place and 9 mm target, the header rule), and every
-- stock Menu list and KeyValuePage takes the one pager ("← 1 / 2 →", first
-- and last page on a hold of the arrows, Back as the sheets' ‹). Both come
-- from KoboPopup.lua (styleTitleBar, styleMenuPager); see its "One chrome"
-- notes for the metrics.
--
-- Look only: the callbacks, keys, refreshes and the go-to-page input stay
-- stock's. Left alone: title bars without a × (the file manager's), the
-- file browser and its pickers (FileChooser, styled by the library area),
-- Menus that keep the stock look
-- (fern_list = false) and title bars or Menus marked _fern_header = false
-- or _fern_pager = false.
local logger = require("logger")

local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Popup = package.loaded.kobo_popup
if type(Popup) ~= "table" then
    local ok, loaded = pcall(dofile, directory .. "KoboPopup.lua")
    if not ok then
        logger.warn("Fern chrome: KoboPopup.lua did not load:", loaded)
        return
    end
    Popup = package.loaded.kobo_popup or loaded
end

local function isA(object, class)
    if type(class) ~= "table" then return false end
    local mt, guard = getmetatable(object), 0
    while mt and guard < 32 do
        if mt == class then return true end
        mt, guard = getmetatable(mt), guard + 1
    end
    return false
end

local ok_bar, TitleBar = pcall(require, "ui/widget/titlebar")
if ok_bar and type(TitleBar) == "table" and TitleBar.init and not TitleBar._fern_chrome then
    TitleBar._fern_chrome = true
    local init = TitleBar.init
    TitleBar.init = function(self, ...)
        pcall(Popup.styleTitleBar, self, "before")
        local result = init(self, ...)
        local ok, err = pcall(Popup.styleTitleBar, self, "after")
        if not ok then logger.warn("Fern chrome: title bar:", err) end
        return result
    end
end

local ok_menu, Menu = pcall(require, "ui/widget/menu")
if ok_menu and type(Menu) == "table" and Menu.init and Menu.updatePageInfo and not Menu._fern_chrome then
    Menu._fern_chrome = true
    local function styled(menu)
        if menu._fern_pager == false or menu.fern_list == false then return false end
        local FileChooser = package.loaded["ui/widget/filechooser"]
        if FileChooser and isA(menu, FileChooser) then return false end
        return true
    end
    local function style(menu)
        if not styled(menu) then return end
        local ok, err = pcall(Popup.styleMenuPager, menu)
        if not ok then
            menu._fern_pager = false
            logger.warn("Fern chrome: pager:", err)
        end
    end
    local init = Menu.init
    Menu.init = function(self, ...)
        local result = init(self, ...)
        style(self)
        return result
    end
    local updatePageInfo = Menu.updatePageInfo
    Menu.updatePageInfo = function(self, ...)
        if not self._fern_pager or not styled(self) then return updatePageInfo(self, ...) end
        local result = Popup.quietPager(self, updatePageInfo, ...)
        style(self)
        return result
    end
end

-- KeyValuePage (book information, statistics, plugin key/value lists) has
-- its own copy of Menu's footer: the same pager, drawn after each page fill.
local ok_kv, KeyValuePage = pcall(require, "ui/widget/keyvaluepage")
if ok_kv and type(KeyValuePage) == "table" and KeyValuePage.init and KeyValuePage._populateItems
        and not KeyValuePage._fern_chrome then
    KeyValuePage._fern_chrome = true
    local function style(page)
        if page._fern_pager == false or page._plugin_chrome then return end
        local ok, err = pcall(Popup.styleMenuPager, page)
        if not ok then
            page._fern_pager = false
            logger.warn("Fern chrome: key/value pager:", err)
        end
    end
    local init = KeyValuePage.init
    KeyValuePage.init = function(self, ...)
        local result = init(self, ...)
        style(self)
        return result
    end
    local populate = KeyValuePage._populateItems
    KeyValuePage._populateItems = function(self, ...)
        if not self._fern_pager then return populate(self, ...) end
        local result = Popup.quietPager(self, populate, ...)
        style(self)
        return result
    end
end
