-- run-host:
-- covers: patches/2-fern-cue-layout.lua forks/audiobook.koplugin/main.lua
-- Run the stock style menu, settings and CSS collector with a temporary user directory.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local id = "Keep_narrated_sentences_on_one_page.css"
local shipped = [[/* Consumed by the local CREngine. Keep the book's inline typography. */
span[type~="storyteller:sentence-span"] {
    -cr-hint: keep-inline-sentence;
}
]]
local engine = "libs/libkoreader-cre"
local function open(opts)
    local old = opts.old
    T.koreader{settings = old and {
        style_tweaks = { [id] = not opts.global_off },
        style_tweaks_in_dispatcher = { [id] = "Old", ["other.css"] = "Other" },
    } or {}}
    T.use("widgets")
    local root = T.folder()
    local dir = root .. "/styletweaks"
    local path = dir .. "/" .. id
    assert(T.run("mkdir " .. T.quote(dir)))
    if opts.file then
        local f = assert(io.open(path, "wb"))
        f:write(opts.file)
        f:close()
    end
    require("datastorage").getDataDir = function() return root end
    local lfs = require("libs/libkoreader-lfs")
    local function exists()
        local f = io.open(path, "rb")
        if f then f:close(); return true end
    end
    lfs.attributes = function(name)
        if name == dir then return "directory" end
        if name == path and exists() then return "file" end
    end
    lfs.symlinkattributes = function(name)
        if opts.link and name == path then return "link" end
        return lfs.attributes(name)
    end
    lfs.dir = function()
        local next_file = exists() and id
        return function() local name = next_file; next_file = nil; return name end
    end
    local actions = {}
    T.module("dispatcher", {registerAction = function(_, key) actions[key] = true end})
    package.preload[engine] = not opts.stock and function() end or nil
    local Style = require("apps/reader/modules/readerstyletweak")
    T.patch("2-fern-cue-layout")
    local probes = 0
    local ui = { menu = { registerToMainMenu = function() end },
        document = { file = opts.path or "sample.EPUB" }, rolling = {},
        audiobook = { _hasMediaOverlays = function()
            probes = probes + 1
            if opts.err then error("unreadable") end
            return not opts.plain
        end } }
    local settings = require("luasettings"):wrap{
        style_tweaks_enabled = not opts.off,
        style_tweaks = old and not opts.inherit and { [id] = opts.book_on or false } or {},
        book_style_tweak = "p { margin: 0; }", book_style_tweak_enabled = true,
    }
    ui.doc_settings = settings
    local style = Style:new{ui = ui}
    style:onReadSettings(settings)
    local css = style:getCssText()
    T.eq(exists() or false, opts.custom or false, "only the exact shipped file is retired")
    T.eq(style.tweaks_by_id[id] ~= nil, opts.custom or false, "only a custom style has a row")
    if old then
        style:onSaveSettings()
        T.eq(G_reader_settings:readSetting("style_tweaks")[id], not opts.global_off, "global choice survives rollback")
        local book = (settings:readSetting("style_tweaks") or {})[id]
        if opts.inherit then
            T.eq(book, nil, "inherited choice stays inherited")
        else
            T.eq(book, opts.book_on or false, "book override survives rollback")
        end
        T.eq(G_reader_settings:readSetting("style_tweaks_in_dispatcher")[id], "Old", "saved action survives rollback")
        if not opts.custom and not opts.off then
            T.eq(style.nb_enabled_tweaks, 1, "only the unrelated book CSS counts")
            T.eq(style.css_text, "p { margin: 0; }", "no stale CSS in user styles")
        end
        T.eq(actions["style_tweak_" .. id], opts.custom or nil, "no stale dispatcher action")
        T.eq(actions["style_tweak_set_" .. id], opts.custom or nil, "no stale dispatcher setter")
        T.check(actions["style_tweak_other.css"], "other actions stay")
    end
    if opts.skip then
        T.eq(css, style.css_text, "ordinary flow keeps the exact stock result")
    else
        T.check((css or ""):find('span[type~="storyteller:sentence-span"]', 1, true)
            and css:find("keep-inline-sentence", 1, true), "hint before Play")
        T.eq((css or ""):find("p { margin: 0; }", 1, true) ~= nil, not opts.off, "respects unrelated styles")
        for _, state in ipairs({"playing", "paused", "resumed", "speed changed"}) do
            ui.audiobook.state = state
            style:updateCssText()
            T.eq(style:getCssText(), css, state .. " keeps layout")
        end
        T.eq(probes, 1, "no repeated archive scan")
    end
    if opts.stock or opts.path then T.eq(probes, 0, "no probe without renderer or outside EPUB") end
end
open{}
open{old = true, file = shipped, off = true}
open{old = true, global_off = true}
open{old = true, book_on = true}
open{old = true, inherit = true}
open{old = true, file = shipped .. "/* custom */", custom = true}
open{old = true, file = shipped, link = true, custom = true}
open{old = true, plain = true, skip = true}
open{plain = true, off = true, skip = true}
open{err = true, skip = true}
open{path = "book.pdf", skip = true}
open{stock = true, skip = true}
-- Stock sends DocSettingsLoad to the style module before the plugin, then
-- ReadSettings to the style module. Count both possible ZIP readers.
local function opening(narrated, failure)
    T.koreader{}
    T.use("widgets")
    local path = "a folder/book.epub"
    local lfs = require("libs/libkoreader-lfs")
    lfs.symlinkattributes = function() end
    lfs.attributes = function(name)
        if name == path then return { size = 123, modification = 45 } end
    end
    T.module("dispatcher", {})
    T.module("audiobook_gettext", function(s) return s end)
    local plugin = dofile(T.plugin() .. "/main.lua")
    local Style = require("apps/reader/modules/readerstyletweak")
    package.preload[engine] = function() end
    T.patch("2-fern-cue-layout")
    local scans, closed = 0, 0
    local function begin()
        scans = scans + 1
        return scans == 1 and failure
    end
    T.module("ffi/archiver", { Reader = { new = function()
        local a = {}
        function a:open() return begin() ~= "open" end
        function a:iterate()
            return function()
                if scans == 1 and failure == "read" then self.err = "read failed"; return end
                if narrated then return {mode = "file", path = "chapter.SmIl"} end
            end
        end
        function a:close() closed = closed + 1; self.err = nil end
        return a
    end } })
    local popen = io.popen
    io.popen = function()
        if begin() then return nil end
        return { read = function() if narrated then return "    17 chapter.SmIl" end end,
            close = function() closed = closed + 1 end }
    end
    local ready = {}
    local settings = require("luasettings"):wrap{ copt_b_page_margin = 10 }
    settings.flush = function() end
    local ui = { menu = { registerToMainMenu = function() end }, document = {file = path},
        rolling = {}, doc_settings = settings,
        registerPostReaderReadyCallback = function(_, fn) ready[#ready + 1] = fn end }
    local app = setmetatable({ui = ui, getSetting = function(_, key) return key == "keep_player_space" end,
        _getSavedAlignedPosition = function() end, _defaultOverlayBottomUnscaled = function() return 70 end},
        { __index = plugin })
    ui.audiobook = app
    local style = Style:new{ui = ui}
    if style.onDocSettingsLoad then style:onDocSettingsLoad(settings, ui.document) end
    app:onDocSettingsLoad(settings, ui.document)
    style:onReadSettings(settings)
    T.eq(scans, failure and 2 or 1, "one listing for Keep player space and layout, retry on failure")
    T.eq((style:getCssText() or ""):find("keep-inline-sentence", 1, true) ~= nil, narrated, "layout follows overlay")
    T.eq(settings:readSetting("copt_b_page_margin"), narrated and 70 or 10, "only narration reserves space")
    T.eq(app:_hasMediaOverlays(), narrated, "same answer at ReaderReady")
    T.eq(scans, failure and 2 or 1, "no new listing at ReaderReady")
    for _, callback in ipairs(ready) do callback() end
    T.eq(app._documentHasMediaOverlays, plugin._documentHasMediaOverlays, "original lookup after opening")
    local before = scans
    if narrated then
        T.check(app:_hasMediaOverlays(), "still narrated at Play")
        T.eq(scans, before, "Play keeps the plugin's positive cache")
    else
        narrated = true
        T.check(app:_hasMediaOverlays(), "a negative answer ends with this opening")
        T.eq(scans, before + 1, "a later lookup reads the book again")
    end
    T.eq(closed, scans - (failure == "open" and 1 or 0), "each open listing closed")
    io.popen = popen
end
opening(false)
opening(true)
opening(true, "open")
opening(true, "read")
T.finish()
