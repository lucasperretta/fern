--[[
Fern Undo for the library's reversible removals (R18 rule U1).

- History › hold a book › Remove from history: acts at once, as stock does,
  then shows Fern's Undo ("Removed from history"). Undo puts the book back at
  the time it was read, so it returns to its place in the list.
- A collection › hold a book › Remove from collection: acts at once, as stock
  does, then shows "Removed from collection". Undo puts the entry back with
  its order and dates.

Neither row asked before, so no confirmation is removed; Undo only adds the
way back.

Both holds show their stock buttons as the file browser's Fern sheet
(2-fern-library-browser.lua showAsSheet): one book-hold design outside Home.
Every first-screen row keeps hold + 1 tap; the rarer ones (Book cover, Reset,
highlights, scripts) go to More actions, as in the browser. File deletes keep their confirmation (U1). Undo comes from
patches/KoboUndo.lua (package.loaded.kobo_undo); without it these rows act as
stock. Refresh: the list's own update, plus the Undo bar's own "ui".

Delete this file to restore the stock rows.
]]
local UIManager = require("ui/uimanager")
local _ = require("gettext")

local patch_dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"

local function undo()
    local loaded = package.loaded.kobo_undo
    if loaded then return loaded end
    local load = loadfile(patch_dir .. "KoboUndo.lua")
    local ok, module = pcall(function() return load and load() end)
    return ok and type(module) == "table" and module or nil
end

-- Runs `hold` with the stock ButtonDialog it builds; `wrap(button)` may replace
-- a button's callback before the dialog is made. The dialog then shows as the
-- browser's Fern sheet when that patch is installed.
local function withButtons(hold, wrap)
    local ButtonDialog = require("ui/widget/buttondialog")
    return function(self, item, ...)
        local own = rawget(ButtonDialog, "new")
        ButtonDialog.new = function(class, spec)
            ButtonDialog.new = own
            for _r, row in ipairs(spec and spec.buttons or {}) do
                for _b, button in ipairs(row) do
                    if type(button) == "table" then wrap(self, item, button) end
                end
            end
            local browser = package.loaded.fern_library_browser
            local sheet = browser and browser.showAsSheet and item
                and browser.showAsSheet(self, item, spec or {})
            return sheet or (own or ButtonDialog.new)(class, spec)
        end
        local ok, result = pcall(hold, self, item, ...)
        ButtonDialog.new = own
        if not ok then error(result, 0) end
        return result
    end
end

-- ── History ─────────────────────────────────────────────────────────────
local ok_h, History = pcall(require, "apps/filemanager/filemanagerhistory")
if ok_h and type(History) == "table" and History.onMenuHold and not History._fern_undo then
    History._fern_undo = true
    History.onMenuHold = withButtons(History.onMenuHold, function(self, item, button)
        if button.text ~= _("Remove from history") or not button.callback then return end
        local remove = button.callback
        button.callback = function()
            local file, time = item.file, item.time
            remove()
            local Undo = undo()
            if not (Undo and file and time) then return end
            -- History keeps only files that exist (ReadHistory:addItem drops
            -- a missing one): no Undo that could not bring the entry back.
            if require("libs/libkoreader-lfs").attributes(file, "mode") ~= "file" then return end
            local manager = self._manager
            Undo.show{
                text = _("Removed from history"),
                undo = function()
                    require("readhistory"):addItem(file, time)
                    if manager and manager.updateItemTable and manager.booklist_menu
                            and UIManager:isWidgetShown(manager.booklist_menu) then
                        -- addItem restores the time, but leaves the status uninitialized.
                        if manager.statuses_fetched then manager:fetchStatuses(false) end
                        manager:updateItemTable()
                    end
                end,
            }
        end
    end)
end

-- ── Collections ─────────────────────────────────────────────────────────
local ok_c, Collection = pcall(require, "apps/filemanager/filemanagercollection")
if ok_c and type(Collection) == "table" and Collection.onMenuHold and not Collection._fern_undo then
    Collection._fern_undo = true
    Collection.onMenuHold = withButtons(Collection.onMenuHold, function(self, item, button)
        if button.text ~= _("Remove from collection") or not button.callback then return end
        local remove = button.callback
        button.callback = function()
            local ReadCollection = require("readcollection")
            local name = self.path
            local coll = name and ReadCollection.coll and ReadCollection.coll[name]
            local file = item.file
            local real = file and (require("ffi/util").realpath(file) or file)
            local saved = coll and real and coll[real]
            remove()
            local Undo = undo()
            if not (Undo and saved) then return end
            local manager = self._manager
            Undo.show{
                text = _("Removed from collection"),
                undo = function()
                    local current = ReadCollection.coll and ReadCollection.coll[name]
                    if not current or current[real] then return end
                    current[real] = saved
                    if manager then
                        if manager.updated_collections then manager.updated_collections[name] = true end
                        manager.files_updated = true
                        if manager.updateItemTable and manager.booklist_menu
                                and UIManager:isWidgetShown(manager.booklist_menu) then
                            manager:updateItemTable()
                        end
                    end
                end,
            }
        end
    end)
end

return true
