--[[
First screens of the attached panel (approved gallery and FULL-PLAN "First
screens"): the rows of each rail category. Rows bind to live native items
through the native/group/items helpers supplied by KoboMenuPanel.build.
Shared by 2-kobo-menu-panel.lua.
]]
local _ = require("gettext")
local T = require("ffi/util").template

return function(Kobo)
local lfs = require("libs/libkoreader-lfs")

-- Theme & colors (Settings, after Screen). Without its file the row is absent.
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local theme_ok, ThemeMenu = pcall(function() return dofile(directory .. "kobo-theme-menu.lua")(Kobo) end)
if not theme_ok then
    require("logger").warn("Kobo menu panel: Theme & colors unavailable:", ThemeMenu)
    ThemeMenu = nil
end

local function modified(path)
    local stamp = path and lfs.attributes(path, "modification")
    return type(stamp) == "number" and stamp or nil
end

-- What the card shows can change without the book file changing: a custom
-- cover or custom metadata (title, authors) set from Book information lives
-- in the book's sidecar folder. Their paths and times join the book's time.
-- (The sidecar's metadata.lua is left out: it is rewritten on every close.)
local function coverStamp(path)
    local parts = { tostring(modified(path)) }
    pcall(function()
        local DocSettings = require("docsettings")
        for _, find in ipairs{ "findCustomCoverFile", "findCustomMetadataFile" } do
            local file = DocSettings[find] and DocSettings[find](DocSettings, path)
            parts[#parts + 1] = file and (file .. "@" .. tostring(modified(file))) or "-"
        end
    end)
    return table.concat(parts, "\0")
end

-- Book info with its decoded cover, kept for the last two books (Home's last
-- book and the open one) instead of decoding a cover on every open. An evicted
-- or replaced cover is freed; the card's image never frees it.
local covers = {}
local function bookInfo(path)
    if not path then return nil end
    local stamp = coverStamp(path)
    for i, entry in ipairs(covers) do
        if entry.path == path then
            if entry.stamp == stamp then
                if i > 1 then table.insert(covers, 1, table.remove(covers, i)) end
                return entry.info
            end
            table.remove(covers, i)
            if entry.info and entry.info.cover_bb and entry.info.cover_bb.free then entry.info.cover_bb:free() end
            break
        end
    end
    local info
    local has_manager, manager = pcall(require, "bookinfomanager")
    if has_manager and manager and manager.getBookInfo then
        local got, result = pcall(manager.getBookInfo, manager, path, true)
        if got and type(result) == "table" then info = result end
    end
    -- A book not indexed yet, or whose cover is still being extracted, is asked again next time.
    if not (info and info.has_cover and info.cover_bb) then return info end
    table.insert(covers, 1, { path = path, stamp = stamp, info = info })
    while #covers > 2 do
        local old = table.remove(covers)
        if old.info and old.info.cover_bb and old.info.cover_bb.free then old.info.cover_bb:free() end
    end
    return info
end

-- Whether a book has media overlays. The plugin's check unzips the EPUB, so
-- its answer is kept per file (and modification time).
local overlays = {}
local function hasOverlays(plugin, path)
    local stamp = modified(path)
    local key = path and (path .. "\0" .. tostring(stamp))
    if key and overlays[key] ~= nil then return overlays[key] end
    local ok, has = pcall(plugin._hasMediaOverlays, plugin)
    if not ok then return false end -- not cached: asked again next open
    has = has and true or false
    if key then overlays[key] = has end
    return has
end

-- ── First screens ──────────────────────────────────────────────────────
local function lastBookCard(ui, native)
    local item = native("open_last_document")
    local path = G_reader_settings:readSetting("lastfile")
    -- Without a last file the native row keeps its own text and disabled state.
    if not (item and path) then return item end
    if lfs.attributes(path, "mode") ~= "file" then return item end
    local info = bookInfo(path)
    local title = info and info.title or path:match("([^/]+)%.[^./]+$") or path
    return setmetatable({
        kobo_card = {
            label = _("Continue reading"), title = title, detail = info and info.authors or nil,
            cover = info and info.has_cover and info.cover_bb or nil,
        },
    }, { __index = item })
end

-- Original narration: visible for a book with media overlays. The detail,
-- glyph and action follow the live player state each time they are read.
local function narration(ui)
    local plugin = ui.audiobook
    if not (plugin and plugin._init_ok and plugin._hasMediaOverlays) then return end
    if not hasOverlays(plugin, ui.document and ui.document.file) then return end
    local function state()
        local ms = plugin.media_sync
        return ms and ms.state
    end
    local props = ui.doc_props or {}
    local cover
    local info = ui.document and bookInfo(ui.document.file)
    if info and info.has_cover then cover = info.cover_bb end
    local card = setmetatable({
        label = _("Original narration"), title = props.display_title or props.title, cover = cover,
    }, { __index = function(_card, key)
        local current = state()
        if key == "glyph" then
            return current == "playing" and "pause" or "play"
        elseif key == "detail" then
            local detail = current == "playing" and _("Playing") or current == "paused" and _("Paused")
                or current == "loading" and _("Loading") or _("Ready")
            local ms = plugin.media_sync
            local chapter = current ~= "stopped" and ms and ms.playback_bar and ms.playback_bar.chapter_title
            if chapter and chapter ~= "" and not chapter:lower():match("%.x?html?$") then
                detail = T("%1 · %2", detail, chapter)
            end
            return detail
        end
    end })
    return {
        kobo_card = card,
        keep_menu_open = true,
        callback = function(menu)
            menu:closeMenu()
            local current = state()
            if current == "playing" or current == "paused" then
                plugin:onMediaPlayPause()
            elseif current ~= "loading" then
                -- The plugin's own start path asks for headphones when needed.
                plugin:startMediaPlayback()
            end
        end,
    }
end

local function player(ui)
    local plugin = ui.audiobook
    local ms = plugin and plugin.media_sync
    local bar = ms and ms.state ~= "stopped" and ms.playback_bar
    return bar or nil
end

local function audioRows(ui, get_panel)
    local needs = _("Start narration to use this control.")
    local function active() return player(ui) ~= nil end
    -- Each row hands over to the player's own dialog.
    local function open(method)
        return function(menu)
            local bar = player(ui)
            menu:closeMenu()
            if bar then bar[method](bar) end
        end
    end
    return {
        {
            text = _("Speed"), kobo_icon = "speed", enabled_func = active, help_text = needs,
            kobo_stepper = {
                value = function()
                    local bar = player(ui)
                    return bar and bar:_speedText() or "1×"
                end,
                -- The limits and rounding of the player's own speed dialog.
                step = function(direction)
                    local bar = player(ui)
                    if not (bar and bar.on_speed) then return end
                    local low, high = bar.tts_mode and 0.25 or 0.5, bar.tts_mode and 2.0 or 3.0
                    local speed = (bar.playback_speed or 1.0) + (direction == "+" and 0.05 or -0.05)
                    speed = math.floor(math.max(low, math.min(high, speed)) * 100 + 0.5) / 100
                    bar.on_speed(speed)
                    local panel = get_panel and get_panel()
                    if panel then panel:refreshSoon() end
                end,
            },
            callback = open("onSpeed"),
            keep_menu_open = true,
        },
        {
            text = _("Sleep timer"), kobo_icon = "clock", enabled_func = active, help_text = needs,
            mandatory_func = function()
                local plugin = ui.audiobook
                local remaining = plugin and plugin.getSleepTimerRemaining and plugin:getSleepTimerRemaining() or 0
                if remaining and remaining > 0 then
                    return T(_("%1 min"), math.ceil(remaining / 60))
                end
                return _("Off")
            end,
            callback = open("onSleepTimer"),
            keep_menu_open = true,
        },
        {
            text = _("Chapters"), kobo_icon = "pages", enabled_func = active, help_text = needs,
            callback = open("onChapterList"),
            keep_menu_open = true,
        },
    }
end

local function textRows(ui, native, group, kind, items)
    local rows = {}
    local function add(row) if row then rows[#rows + 1] = row end end
    if kind == "cre" then
        local font = native("change_font", _("Font"), "type")
        if font then
            font = setmetatable({ mandatory_func = function()
                local name = ui.font and ui.font.font_face
                return name or ""
            end }, { __index = font })
        end
        add(font)
        add(native("font_fine_tune", _("Size"), "type"))
        add(native("line_spacing", _("Line spacing"), "spacing"))
        add(native("h_page_margins", _("Margins"), "margin"))
    elseif kind == "kopt" then
        add(native("zoom_mode_type", _("Zoom"), "search"))
        add(native("trim_page", _("Cropping"), "pages"))
        add(native("contrast", _("Contrast"), "contrast"))
        -- The reflow switch, then the reflow and column options.
        local function reflowRows()
            local list = {}
            local wrap = native("text_wrap")
            if wrap then list[1] = wrap end
            for _, row in ipairs(items("Text › Reflow & OCR")) do list[#list + 1] = row end
            return list
        end
        if #reflowRows() > 0 then
            add(Kobo.groupRow(_("Reflow & columns"), "type", reflowRows))
        end
    end
    -- The Text destination's own rows, then each Text › child destination
    -- (items() appends those once).
    local more = Kobo.groupRow(kind == "kopt" and _("More page options") or _("More text options"), "ellipsis",
        function() return items("Text") end)
    add(more)
    return rows
end

-- A gallery row that also holds native rows the gallery does not list on its
-- own: the destination's rows, then the extras. One row opens directly.
local function withExtras(label, name, glyph, items, extras)
    local kept = {}
    for _, row in ipairs(extras) do if row then kept[#kept + 1] = row end end
    local function rows()
        local list = items(name)
        for _, row in ipairs(kept) do list[#list + 1] = row end
        return list
    end
    local count = #rows()
    if count == 0 then return nil end
    if count == 1 then
        return setmetatable({ text = label, text_func = false, kobo_icon = glyph }, { __index = rows()[1] })
    end
    return Kobo.groupRow(label, glyph, rows)
end

local function homeTabs(ui)
    return function(native, group, _kind, items)
        local tabs = {
            Kobo.tab("library", _("Library"), "library", _("Library"), {
                lastBookCard(ui, native),
                native("history", _("Recently opened"), "clock"),
                group(_("Collections & favorites"), "Library › Collections & favorites", "layers"),
                native("bookmark_browser", _("Browse annotations"), "mark"),
                native("statistics", _("Reading statistics"), "stats"),
            }),
            -- The gallery's ten rows and Theme & colors (after Screen), in order,
            -- on one page. The native Document and Device menus open from the
            -- matching rows.
            Kobo.tab("settings", _("Settings"), "setting", _("Settings"), {
                group(_("Library"), "Settings › Library", "library"),
                group(_("Screen"), "Settings › Screen", "sun"),
                ThemeMenu and ThemeMenu.row(native) or nil,
                group(_("Connections"), "Settings › Connections", "wifi"),
                group(_("Controls"), "Settings › Controls", "phone"),
                group(_("Sleep & power"), "Settings › Sleep & power", "sleep"),
                group(_("Audio"), "Settings › Audio", "headphones"),
                withExtras(_("Documents"), "Settings › Documents", "book", items,
                    { native("document", _("Document preferences"), "setting") }),
                group(_("Language, time & units"), "Settings › Language, time & units", "clock"),
                withExtras(_("Device"), "Settings › Device", "system", items,
                    { native("device", _("More device settings"), "setting") }),
                group(_("Lookup & search"), "Settings › Lookup & search", "search"),
            }),
            Kobo.tab("more", _("More"), "ellipsis", _("More options"), {
                -- Gallery order and glyphs.
                group(_("Reading tools"), "More › Reading tools", "book"),
                group(_("Libraries & services"), "More › Libraries & services", "layers"),
                group(_("Maintenance"), "More › Maintenance", "tools"),
                group(_("Help & about"), "More › Help & about", "info"),
                group(_("Power options"), "More › Power options", "power"),
            }),
        }
        -- Eleven rows with Theme & colors: 7 design px more keep them on one page.
        if ThemeMenu then tabs[2].kobo_stretch = 7 end
        return tabs
    end
end

-- More › Settings in a book: the plan's rows with Theme & colors after Screen.
local function settingsRow(native, group, items)
    if not ThemeMenu or #items("More › Settings") == 0 then
        return group(_("Settings"), "More › Settings", "setting")
    end
    return Kobo.groupRow(_("Settings"), "setting", function()
        return ThemeMenu.insert(items("More › Settings"), ThemeMenu.row(native), _("Screen"))
    end)
end

-- Fixed-layout books (PDF, DjVu, comics) have no aligned narration: the
-- gallery's note and the plugin's own "Play unaligned audiobook" action.
local function openAudioRow(ui)
    local plugin = ui.audiobook
    if not (plugin and plugin.openAudioFile) then return nil end
    return {
        text = _("Open an audiobook file"), kobo_icon = "headphones",
        enabled_func = function() return (plugin._init_ok and plugin.media_sync ~= nil) or false end,
        keep_menu_open = true,
        callback = function(menu)
            menu:closeMenu()
            plugin:openAudioFile()
        end,
    }
end

local function readerTabs(ui, get_panel)
    return function(native, group, kind, items)
        local audio
        if kind == "kopt" then
            audio = {
                Kobo.noteRow(_("Original narration is available for linked, aligned books.")),
                openAudioRow(ui),
            }
        else
            audio = audioRows(ui, get_panel)
        end
        audio[#audio + 1] = native("audiobook_bluetooth", _("Headphones"), "headphones")
        audio[#audio + 1] = native("audiobook", _("Narration settings"), "setting")
        return {
            Kobo.tab("book", _("Book"), "book", _("This book"), {
                narration(ui),
                group(_("Chapters"), "Book › Chapters", "pages"),
                group(_("Bookmarks & highlights"), "Book › Bookmarks & highlights", "mark"),
                group(_("Find in book"), "Book › Find in book", "search"),
                group(_("Go to page"), "Book › Go to page", "pages"),
                group(_("Navigation tools"), "Book › Navigate", "skip"),
                group(_("Book details"), "Book › Book details", "book"),
            }),
            Kobo.tab("text", _("Text"), "type", _("Text & layout"), textRows(ui, native, group, kind, items)),
            Kobo.tab("audio", _("Audio"), "headphones", _("Audiobook"), audio),
            -- Gallery order: the listed groups first, Storyteller after them.
            Kobo.tab("more", _("More"), "ellipsis", _("More options"), {
                settingsRow(native, group, items),
                group(_("Library"), "More › Library", "library"),
                group(_("Dictionaries & translation"), "More › Reading tools › Dictionaries & translation", "language"),
                group(_("Reading tools"), "More › Reading tools", "book"),
                group(_("Libraries & services"), "More › Libraries & services", "layers"),
                group(_("Maintenance"), "More › Maintenance", "tools"),
                group(_("Help & about"), "More › Help & about", "info"),
                group(_("Power options"), "More › Power options", "power"),
                group(_("Storyteller"), "More › Storyteller", "account"),
            }),
        }
    end
end

return { home = homeTabs, reader = readerTabs }
end
