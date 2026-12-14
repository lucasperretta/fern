-- run-host: {repo}
-- Glyph meanings (IC2): one glyph, one concept, across Fern's row glyphs.
--
-- Reads the sources (never loads them) and collects every row glyph with its
-- label:
--   * the top panel's keyword table (`semantic`) and settings destinations
--     (`group_glyphs`) in KoboMenuPanel.lua, and its own chrome;
--   * the Fern panel rows (kobo-menu-screens.lua, kobo-theme-menu.lua);
--   * the Home sheet rows (2-kobo-home-sheets.lua, kobo-bottom-panel.lua,
--     storyteller-home/StorytellerBookActions.lua);
--   * the reader sheet row specs (2-kobo-reader-sheets.lua, KoboActionSheet.lua);
--   * the status popups (KoboStatusPopups.lua, KoboPopup.lua) and the
--     headphone picker and speed dial (the audiobook plugin, when present).
--
-- Each glyph has one concept below (CONCEPT). A use counts as that concept
-- when its label is matched by the glyph's own keywords in the panel's table,
-- or when it is listed in USES. Any other use fails: either it is a new
-- meaning for the glyph (IC2 forbids it), or it is the same meaning in new
-- words, and then it is added to USES. A glyph whose uses carry two concepts
-- fails unless it is a named exception (OVERLAPS: Decision 3's list, present
-- at baseline and left to the maintainer). A new glyph file without a concept
-- fails too.
--
-- Usage: luajit tests/kobo-glyph-meanings.lua <repo>
local repo = assert(arg[1], "pass the repository root") .. "/"
local failures, checks = {}, 0
local function fail(msg) failures[#failures + 1] = msg end

local function read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function list(dir)
    local names = {}
    local p = io.popen("ls '" .. dir .. "' 2>/dev/null")
    if p then
        for name in p:lines() do names[#names + 1] = name end
        p:close()
    end
    return names
end

-- The status bar and Home footer load SVGs through KOReader. Their explicit
-- ink must survive outside the browser that showed the design gallery.
do
    local icon_dir = repo .. "icons/lucide-fine/"
    local function icon(name) return assert(read(icon_dir .. name .. ".svg"), name .. " ships") end
    for _, name in ipairs{
        "wifi", "wifi-idle", "wifi-off", "bluetooth", "bluetooth-idle", "bluetooth-off",
        "fern-screen", "lock", "lock-open", "fern-search", "fern-up", "more",
        "arrow-down-wide-narrow", "cloud", "cloud-off", "refresh-cw", "fern-return",
    } do
        local svg = icon(name)
        checks = checks + 1
        if not svg:match('stroke="#%x+"') or svg:find("currentColor", 1, true) then
            fail(name .. ": the SVG needs explicit ink")
        end
    end
    for _, name in ipairs{ "wifi", "bluetooth" } do
        checks = checks + 1
        if icon(name .. "-idle") ~= icon(name):gsub("#000", "#888") then
            fail(name .. ": idle and on must use the same drawing")
        end
    end
end

-- ── Glyph files ──────────────────────────────────────────────────────────
-- Row glyphs (patches/kobo-menu-icons/ink) by name; popup glyphs
-- (patches/kobo-popup-icons) as "popup/<name>", since a popup's "settings"
-- (a gear) is not the panel's "setting" (sliders).
local glyphs = {}
for _, name in ipairs(list(repo .. "patches/kobo-menu-icons/ink")) do
    local g = name:match("^(.-)%.svg$")
    if g then glyphs[g] = true end
end
for _, name in ipairs(list(repo .. "patches/kobo-popup-icons")) do
    local g = name:match("^(.-)%.svg$")
    if g then glyphs["popup/" .. g] = true end
end
assert(glyphs.check and glyphs["popup/x"], "the glyph folders")

-- ── One concept per glyph ────────────────────────────────────────────────
local CONCEPT = {
    -- chrome
    x = "close, dismiss or cancel", back = "go back", skip = "go forward or navigate",
    arrow = "go to a page or a target", ["chevron-left"] = "go back", check = "chosen or confirmed",
    box = "not chosen", boxcheck = "chosen or confirmed", plus = "add or more", minus = "less",
    ellipsis = "more actions", ["sheet-more"] = "more actions", exit = "leave the panel",
    menu = "a list's own actions", -- a title bar's ☰ (fern.menu), never a row glyph
    -- rows
    account = "account and sign-in", battery = "battery", ["book-check"] = "reading status",
    book = "the book", brush = "accent color", bt = "Bluetooth", clock = "history",
    cloud = "not downloaded", columns = "page layout and orientation", contrast = "contrast",
    copy = "copy", download = "download and transfer", droplet = "color intensity",
    ["file-audio"] = "audiobook file", folder = "folders and files", grid = "cover grid",
    headphones = "headphones", info = "information and help", language = "words and language",
    layers = "collections", library = "library", link = "link", ["list-checks"] = "select several",
    list = "list of items", margin = "margins", mark = "bookmarks and annotations", moon = "night",
    note = "note", ["sheet-note"] = "note", pages = "pages and chapters", palette = "theme",
    ["page-button"] = "the page buttons",
    pause = "pause", play = "play", pen = "highlight and annotate", phone = "controls", power = "power",
    refresh = "refresh or restore", search = "search", setting = "settings", sleep = "sleep",
    sort = "sort", spacing = "spacing", speech = "text to speech", speed = "speed",
    stats = "statistics", sun = "screen and light", sync = "sync", system = "device, system and plugins",
    tap = "where colors apply", timer = "timer", tools = "tools", trash = "delete",
    type = "type and fonts", volume = "audio and narration", wifi = "Wi-Fi and network",
    gear = "the Settings tab", -- the rail only (kobo-menu-screens.lua)
    fern = "Fern itself (About Fern)", ["fern-solid"] = "Fern itself (About Fern)", -- KoboAbout.lua
    -- popup set (kobo-popup-icons)
    ["popup/x"] = "close, dismiss or cancel", ["popup/arrow-right"] = "go to a page or a target",
    ["popup/plus"] = "add or more", ["popup/minus"] = "less", ["popup/ellipsis"] = "more actions",
    ["popup/settings"] = "settings", ["popup/sun"] = "screen and light",
    ["popup/wifi"] = "Wi-Fi and network", ["popup/bluetooth"] = "Bluetooth",
    ["popup/headphones"] = "headphones", ["popup/book-action-back"] = "go back",
    ["popup/book-action-book"] = "the book", ["popup/book-action-check"] = "chosen or confirmed",
    ["popup/book-action-download"] = "download and transfer",
    ["popup/book-action-folder"] = "folders and files", ["popup/book-action-info"] = "information and help",
    ["popup/book-action-more"] = "more actions", ["popup/book-action-plus"] = "add or more",
    ["popup/book-action-sync"] = "sync", ["popup/book-action-trash"] = "delete",
    ["popup/book-action-warning"] = "warning", ["popup/book-action-x"] = "close, dismiss or cancel",
    ["popup/usb-data"] = "USB storage sharing",
    ["popup/ssh-terminal"] = "SSH access",
    ["popup/sync-warning"] = "sync failure",
    ["popup/opening-clock"] = "a book is opening", -- the corner of the Opening book card (2-book-opening-hourglass.lua)
}

-- Uses whose label the keyword table does not match, with the concept they
-- carry. Keyed "glyph|label". Most name the glyph's own concept in other
-- words; the rest are the named overlaps (OVERLAPS).
local USES = {}
local function uses(glyph, concept, labels)
    for _, label in ipairs(labels) do USES[glyph .. "|" .. label] = concept end
end
local function own(glyph, labels) uses(glyph, CONCEPT[glyph], labels) end

own("arrow", { "Follow link" })
own("gear", { "Settings" })
own("book", { "Book", "Book details", "Always crop this book" })
own("popup/book-action-book", { "Open book" })
own("book-check", { "Reading status" })
own("brush", { "Accent color" })
own("cloud", { "Download book" })
own("contrast", { "Contrast", "Contrast boost", "Number contrast", "Surrounding text", "Dim text" })
own("droplet", { "Intensity" })
own("ellipsis", { "More", "More actions", "More page options", "Selection & file options" })
own("file-audio", { "Open an audiobook file" })
own("headphones", { "Devices", "Headphone buttons" })
own("popup/headphones", { "Pair new device…" })
own("language", { "Dictionary" })
own("library", { "Library" })
own("list", { "Show selected files list", "View selected books" })
own("list-checks", { "Select books", "Select files" })
own("mark", { "Bookmarks & highlights", "Browse annotations", "Bookmark this page" })
own("moon", { "Grayscale & night" })
own("palette", { "Palette", "Theme & colors" })
own("page-button", { "Button press", "Button hold" })
own("pen", { "Selection actions" })
own("phone", { "Controls" })
own("play", { "Play aligned audiobook from here" })
own("plus", { "Collections…", "Add to collection", "Add to folder shortcuts" })
own("popup/book-action-plus", { "Add to collection" })
-- The Bluetooth popup's per-device actions: Disconnect and Rename… (R82, a
-- Fern nickname for the device); Forget device… keeps its own close glyph.
own("popup/bluetooth", { "Disconnect", "Rename…" })
own("back", { "Keep progress" })
own("popup/book-action-back", { "Back", "Keep downloading", "Keep progress" })
own("check", { "Reset reading progress" })
own("popup/book-action-check", { "Select books", "Cancel download", "Reset reading progress" })
own("popup/book-action-folder", { "Open with…", "Rename…", "Rename", "Cut", "Copy", "Paste" })
own("popup/book-action-info", { "How to sign in" })
-- The file browser's hold sheet (library area) draws the same meanings as
-- Home's book sheet from the menu set: file operations under the folder,
-- the book, selection, reset and bookmarks.
own("folder", { "Rename", "Cut", "Copy", "Paste", "Open with…" })
own("book", { "Book description" })
own("list-checks", { "Select" })
own("refresh", { "Reset" })
own("mark", { "Bookmarks" })
own("popup/book-action-x", { "Cancel download…" })
-- The status-bar sign reuses the glyph of the thing (IC2): a failure adds
-- the warning glyph as a badge on the sync arrows.
own("popup/book-action-warning", { "Sync failed" })
own("popup/usb-data", { "USB connected" })
own("popup/ssh-terminal", { "SSH on" })
own("popup/sync-warning", { "Sync failed" })
own("refresh", { "Reset to defaults" })
own("sheet-note", { "Edit note", "Add note" })
own("skip", { "Navigation tools" })
own("sleep", { "Sleep & power", "Sleep cover & wake" })
own("sort", { "Sort books" })
own("speech", { "Read aloud from here" })
own("system", { "Device", "Device & USB", "Plugins" })
own("tap", { "Where colors apply" })
own("tools", { "Maintenance", "Text tools", "Developer tools", "Optional features" })
own("setting", { "Advanced" })
own("type", { "Font", "Size" })

-- Overlaps: one glyph, two concepts, recorded and left to the maintainer.
-- Decision 3's list (present at baseline) plus those this test found.
uses("book", "documents", { "Documents" })
uses("book", "reading", { "Reading", "Reading tools", "Read full note" })
uses("clock", "time", { "Language, time & units" })
uses("headphones", "audio and narration", { "Audio" })
uses("layers", "libraries and services", { "Libraries & services" })
uses("layers", "extra colors", { "More color" })
-- R-C2 (reading): the Selected word header moves from language to mark,
-- joining Selected passage; language then means words and language only.
uses("mark", "a selection", { "Selected passage", "Selected word" })
uses("type", "text and layout", { "Text", "Reflow & columns" })
uses("pages", "page layout and orientation", { "Cropping" })
uses("search", "page layout and orientation", { "Zoom" })
uses("popup/x", "remove a pairing", { "Forget device…" })

local OVERLAPS = {
    -- Decision 3 (baseline)
    book = "Decision 3: the open book for the book, Documents and Reading tools",
    clock = "Decision 3: history clock on Language, time & units (MP6: language is the option)",
    headphones = "Decision 3: the Audio rail and settings group against the Devices row",
    layers = "Decision 3: Collections, Libraries & services and More color",
    mark = "Decision 3: Selected passage against Browse annotations",
    type = "Decision 3: \"Aa\" for Font and Size and for the Text page",
    grid = "Decision 3: Cover grid layout, Home background and Library settings",
    list = "Decision 3: list on two rows",
    folder = "Decision 3: Library settings and the Folder actions rows",
    -- Found by this test (Decision 140)
    pages = "Decision 140: Cropping, a page-layout row the keyword table gives columns",
    search = "Decision 140: Zoom, a page-layout row the keyword table gives columns",
    -- Decision 50
    ["popup/x"] = "Decision 50: Forget device… shows the close glyph",
}

-- ── Reading the sources ──────────────────────────────────────────────────
-- The panel's keyword table: glyph → its keywords (a label holding one of
-- them carries the glyph's own concept).
local panel_src = assert(read(repo .. "patches/KoboMenuPanel.lua"), "KoboMenuPanel.lua")
local keywords = {}
do
    local body = assert(panel_src:match("local semantic = (%b{})"), "the panel's keyword table")
    for glyph, words in body:gmatch('{%s*"([%w%-]+)",%s*(%b{})%s*}') do
        keywords[glyph] = keywords[glyph] or {}
        for word in words:gmatch('"([^"]+)"') do table.insert(keywords[glyph], word) end
        checks = checks + 1
        if not glyphs[glyph] then fail("keyword table: no glyph file for " .. glyph) end
    end
    assert(next(keywords), "keywords parsed")
end

-- popup/<name> and book-action-<name> read the row glyph's keywords.
local base_of = { ["popup/settings"] = "setting", ["popup/bluetooth"] = "bt", ["popup/arrow-right"] = "arrow" }
local function baseGlyph(g)
    if base_of[g] then return base_of[g] end
    return (g:gsub("^popup/", ""):gsub("^book%-action%-", ""))
end

local function keywordMatch(glyph, label)
    local words = keywords[baseGlyph(glyph)]
    if not words then return false end
    local lower = label:lower()
    for _, w in ipairs(words) do
        if lower:find(w, 1, true) then return true end
    end
    return false
end

-- Sources, and whether a bare name is a popup glyph there (status popups
-- draw from kobo-popup-icons; everything else from kobo-menu-icons).
local plugin = os.getenv("AUDIOBOOK_FORK") or (repo .. "forks/audiobook.koplugin")
local SOURCES = {
    { "patches/KoboMenuPanel.lua" },
    { "patches/kobo-menu-screens.lua" },
    { "patches/kobo-theme-menu.lua" },
    { "patches/2-kobo-home-sheets.lua" },
    -- The file browser's hold sheet and folder sheet (library area).
    { "patches/2-fern-library-browser.lua" },
    { "patches/kobo-bottom-panel.lua" },
    -- Its plain names are popup names (glyph(sheet, popup), fileAction).
    { "patches/storyteller-home/StorytellerBookActions.lua", book_actions = true },
    { "patches/2-kobo-reader-sheets.lua" },
    { "patches/KoboActionSheet.lua" },
    { "patches/KoboStatusPopups.lua", popup = true },
    { "patches/KoboPopup.lua", popup = true },
    { "patches/kobo-status-bar.lua", popup = true },
    { "patches/2-local-ssh.lua", popup = true },
    { plugin .. "/headphonedialog.lua", absolute = true },
    { plugin .. "/speeddial.lua", absolute = true },
}

local found = {} -- list of { glyph, label, where }
local function resolve(name, popup)
    if name:match("^book%-action%-") then name = "popup/" .. name
    elseif name == "header-back" then name = "back"
    elseif popup then name = "popup/" .. name end
    if glyphs[name] then return name end
end

local function labelOf(line)
    local l = line:match('_%(%s*"(.-)"%s*%)')
    if l then return l, line:find('_%(%s*"', 1) end
    for _, key in ipairs({ "label", "text", "native", "title" }) do
        l = line:match(key .. '%s*=%s*"(.-)"')
        if l then return l, 1 end
    end
end

for _, src in ipairs(SOURCES) do
    local path = src.absolute and src[1] or (repo .. src[1])
    local text = read(path)
    if text then
        -- Block comments become blank lines (line numbers are kept).
        text = text:gsub("%-%-%[(=*)%[.-%]%1%]", function(c) return (c:gsub("[^\n]", "")) end)
        local short = path:match("([^/]+)$")
        local n = 0
        for line in (text .. "\n"):gmatch("(.-)\n") do
            n = n + 1
            local code = line:gsub("^%s*%-%-.*$", "")
            local label, from = labelOf(code)
            local seen = {}
            local function add(name, popup)
                local g = name and resolve(name, popup)
                if g and not seen[g] then
                    seen[g] = true
                    found[#found + 1] = { glyph = g, label = label, where = short .. ":" .. n }
                end
            end
            for name in code:gmatch('[%w_]*icon[%w_]*%s*=%s*"([%w%-]+)"') do add(name, src.popup) end
            for name in code:gmatch('glyph%s*=%s*"([%w%-]+)"') do add(name, src.popup) end
            -- The sign names a row glyph as "menu/<name>" and its failure badge by name.
            for name in code:gmatch('glyph%s*=%s*"menu/([%w%-]+)"') do add(name, false) end
            for name in code:gmatch('badge%s*=%s*"([%w%-]+)"') do add(name, src.popup) end
            for name in code:gmatch('icon%(%s*"([%w%-]+)"') do add(name, src.popup) end
            for a, b in code:gmatch('glyph%(%s*"([%w%-]+)"%s*,%s*"([%w%-]+)"%s*%)') do
                add(a, false); add("book-action-" .. b, true)
            end
            for b in code:gmatch('glyph%(%s*nil%s*,%s*"([%w%-]+)"%s*%)') do add("book-action-" .. b, true) end
            for name in code:gmatch('icon%s*%.%.%s*"([%w%-]+)"') do add("book-action-" .. name, true) end
            if label and from then
                local rest = code:sub(from):gsub('^_%(%s*".-"%s*%)', ""):gsub("glyph%b()", "")
                local function positional(name)
                    if src.book_actions and not name:match("^book%-action%-") then
                        add("book-action-" .. name, true)
                    else
                        add(name, src.popup)
                    end
                end
                for name in rest:gmatch('[,%(]%s*"([%w%-]+)"') do positional(name) end
                for name in rest:gmatch('and%s+"([%w%-]+)"') do positional(name) end
                for name in rest:gmatch('or%s+"([%w%-]+)"') do positional(name) end
            end
        end
    elseif not src.absolute then
        fail("missing source " .. src[1])
    end
end

-- The settings destinations' glyphs (group_glyphs).
do
    local body = assert(panel_src:match("local group_glyphs = (%b{})"), "group_glyphs")
    for label, g in body:gmatch('%["([^"]+)"%]%s*=%s*"([%w%-]+)"') do
        found[#found + 1] = { glyph = g, label = label, where = "KoboMenuPanel.lua group_glyphs" }
    end
end


-- ── Checks ───────────────────────────────────────────────────────────────
-- Every glyph file has a concept.
for g in pairs(glyphs) do
    checks = checks + 1
    if not CONCEPT[g] then fail("glyph file without a concept: " .. g .. " (add it to CONCEPT)") end
end

-- Every labeled use carries a known concept; collect concepts per glyph.
local concepts, labeled = {}, 0
for _, f in ipairs(found) do
    if f.label and f.label ~= "" then
        labeled = labeled + 1
        checks = checks + 1
        local concept = USES[f.glyph .. "|" .. f.label]
        if not concept and keywordMatch(f.glyph, f.label) then concept = CONCEPT[f.glyph] end
        if not concept then
            fail(("%s: \"%s\" shows %s (%s), but neither the keyword table nor USES gives it that concept;"
                .. " a new meaning for the glyph breaks IC2, or add it to USES"):format(
                f.where, f.label, f.glyph, CONCEPT[f.glyph] or "no concept"))
        else
            concepts[f.glyph] = concepts[f.glyph] or {}
            concepts[f.glyph][concept] = concepts[f.glyph][concept] or {}
            table.insert(concepts[f.glyph][concept], f.label)
        end
    end
end
assert(labeled >= 80, "too few labeled glyph uses found (" .. labeled .. "); the reader needs updating")

-- One concept per glyph, except the named overlaps.
local overlapping = {}
for g, set in pairs(concepts) do
    local names = {}
    for concept, labels in pairs(set) do names[#names + 1] = concept .. " (" .. table.concat(labels, ", ") .. ")" end
    table.sort(names)
    checks = checks + 1
    if #names > 1 then
        overlapping[g] = true
        if not OVERLAPS[g] then
            fail(("%s carries %d concepts: %s"):format(g, #names, table.concat(names, "; ")))
        end
    end
end
-- An exception that no longer overlaps is reported, not failed, so a cleanup
-- needs no test change first.
local resolved = {}
for g in pairs(OVERLAPS) do
    if not overlapping[g] then resolved[#resolved + 1] = g end
end
table.sort(resolved)

if os.getenv("GLYPH_DUMP") then
    for _, f in ipairs(found) do
        print(("%-28s %-40s %s %s"):format(f.glyph, f.label or "-", f.where,
            f.label and (keywordMatch(f.glyph, f.label) and "kw" or "") or ""))
    end
end

if #failures > 0 then
    for _, msg in ipairs(failures) do print("FAIL " .. msg) end
    os.exit(1)
end
print(("PASS glyph meanings: %d labeled uses, %d checks, one concept per glyph except %d named overlaps"):format(
    labeled, checks, #(function() local t = {} for g in pairs(OVERLAPS) do if overlapping[g] then t[#t + 1] = g end end return t end)()))
if #resolved > 0 then
    print("NOTE named overlaps not seen in the read sources (runtime keyword rows, or fixed): "
        .. table.concat(resolved, ", "))
end
