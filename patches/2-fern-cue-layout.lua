-- Apply the layout hint before the first render. Play, pause and speed changes
-- must never change the page breaks. The early loader selects Fern's renderer.
local ok, Style = pcall(require, "apps/reader/modules/readerstyletweak")
if not ok or type(Style) ~= "table" or type(Style.getCssText) ~= "function"
        or type(Style.onReadSettings) ~= "function"
        or type(Style.onDispatcherRegisterActions) ~= "function" then return end

local hint = [[span[type~="storyteller:sentence-span"] {
    -cr-hint: keep-inline-sentence;
}
]]
local legacy = "Keep_narrated_sentences_on_one_page.css"
local shipped = "/* Consumed by the local CREngine. Keep the book's inline typography. */\n" .. hint

-- Remove only Fern's exact old file, before the stock menu scans the folder.
-- A modified copy or another file of the same name in a subfolder owns its ID.
local lfs = require("libs/libkoreader-lfs")
local dir = require("datastorage"):getDataDir() .. "/styletweaks"
local path = dir .. "/" .. legacy
if lfs.symlinkattributes(dir, "mode") == "directory" and lfs.symlinkattributes(path, "mode") == "file" then
    local file = io.open(path, "rb")
    if file then
        local bytes = file:read(#shipped + 1)
        file:close()
        if bytes == shipped and not os.remove(path) then
            require("logger").warn("Fern: could not retire the old narration style")
        end
    end
end

local register = Style.onDispatcherRegisterActions
function Style:onDispatcherRegisterActions(...)
    -- The stock CSS collector already ignores missing styles. Only the
    -- dispatcher needs a filtered view. Keep all saved choices for rollback.
    if not self.tweaks_by_id[legacy] and self.tweaks_in_dispatcher[legacy] then
        local active = {}
        for id, title in pairs(self.tweaks_in_dispatcher) do
            if id ~= legacy then active[id] = title end
        end
        return register(setmetatable({ tweaks_in_dispatcher = active }, { __index = self }), ...)
    end
    return register(self, ...)
end

local function epub(ui)
    local doc = ui.document
    local book = doc.file_path or doc.file
    if package.preload["libs/libkoreader-cre"] and ui.rolling
            and book and book:lower():match("%.epub$") then return book end
end

-- Text-only copies can retain sentence tags. Like Audiobook Read-Along,
-- look for a SMIL file. Only a complete listing can establish its absence.
local function scan(book)
    local archive = require("ffi/archiver").Reader:new()
    if not archive:open(book) then return end
    local found = false
    for entry in archive:iterate() do
        if entry.mode == "file" and entry.path:lower():match("%.smil$") then
            found = true
            break
        end
    end
    local err = archive.err
    archive:close()
    if not err then return found end
end

-- The style module gets DocSettingsLoad before Keep player space checks
-- the book. Share one listing through ReadSettings and ReaderReady. On
-- failure leave the plugin's own lookup in place so it can retry.
if not Style.onDocSettingsLoad then
    function Style:onDocSettingsLoad()
        local ui = self.ui
        local app, book = ui.audiobook, epub(ui)
        if not (book and app and type(app._documentHasMediaOverlays) == "function"
                and type(ui.registerPostReaderReadyCallback) == "function") then return end
        local ok, found = pcall(scan, book)
        if not ok or found == nil then return end
        if found then
            -- Preserve the plugin's file identity check and warm cache for Play.
            local attr = lfs.attributes(book)
            if attr and attr.size and attr.modification then
                app._narrated_file = table.concat({ attr.size, attr.modification, book }, " ")
                return
            end
        end
        local lookup = app._documentHasMediaOverlays
        local own = rawget(app, "_documentHasMediaOverlays")
        local function duringOpen(plugin, file)
            if file == book then return found end
            return lookup(plugin, file)
        end
        app._documentHasMediaOverlays = duringOpen
        ui:registerPostReaderReadyCallback(function()
            if app._documentHasMediaOverlays == duringOpen then app._documentHasMediaOverlays = own end
        end)
    end
end

local read = Style.onReadSettings
function Style:onReadSettings(config)
    self.fern_cue_layout = false
    local app, book = self.ui.audiobook, epub(self.ui)
    if book then
        local success, narrated
        if app and app._hasMediaOverlays then
            success, narrated = pcall(app._hasMediaOverlays, app)
        else
            success, narrated = pcall(scan, book)
        end
        self.fern_cue_layout = success and narrated == true
    end
    return read(self, config)
end

-- ReaderTypeset asks here both on open and after a style change, even when
-- user tweaks are disabled. Leave the user's CSS and the menu count alone.
local css = Style.getCssText
function Style:getCssText()
    local text = css(self)
    if self.fern_cue_layout then return (text or "") .. "\n" .. hint end
    return text
end
