-- run-host:
-- covers: forks/audiobook.koplugin/headphonedialog.lua forks/audiobook.koplugin/mediaengine.lua
-- covers: icons/lucide-fine/*.svg
-- covers: patches/*.lua
-- covers: forks/audiobook.koplugin/speeddial.lua icons/lucide-fine/arrow-down-wide-narrow.svg
-- covers: icons/lucide-fine/bluetooth-idle.svg icons/lucide-fine/bluetooth-off.svg
-- covers: icons/lucide-fine/bluetooth.svg icons/lucide-fine/cloud-off.svg icons/lucide-fine/cloud.svg
-- covers: icons/lucide-fine/home.svg icons/lucide-fine/fern-screen.svg
-- covers: icons/lucide-fine/fern-search.svg icons/lucide-fine/fern-up.svg
-- covers: icons/lucide-fine/lock-open.svg icons/lucide-fine/lock.svg icons/lucide-fine/more.svg
-- covers: icons/lucide-fine/refresh-cw.svg icons/lucide-fine/wifi-idle.svg
-- covers: icons/lucide-fine/wifi-off.svg icons/lucide-fine/wifi.svg patches/2-fern-library-browser.lua
-- covers: patches/2-kobo-home-sheets.lua patches/2-kobo-reader-sheets.lua patches/2-local-ssh.lua
-- covers: patches/KoboActionSheet.lua patches/KoboMenuPanel.lua patches/KoboPopup.lua
-- covers: patches/KoboStatusPopups.lua patches/kobo-bottom-panel.lua patches/kobo-menu-screens.lua
-- covers: patches/kobo-status-bar.lua patches/kobo-theme-menu.lua
-- covers: patches/storyteller-home/StorytellerBookActions.lua
-- scans: patches/kobo-menu-icons/ink/*.svg patches/kobo-popup-icons/*.svg
-- covers: forks/audiobook.koplugin/icons/kobo-menu/green/clock-plain.svg
-- covers: patches/FernBluetoothPopup.lua
-- tier: everyday
-- One glyph, one meaning, across Fern's row glyphs. It reads the sources, never loads them, and collects every
-- row glyph with its label:
--   the panel's keyword table (`semantic`), its settings destinations (`group_glyphs`) and its own controls;
--   the Fern panel's rows, the Home sheets, the reader sheets and the status popups;
--   Choose a device and Playback speed of Audiobook Read-Along.
-- Each glyph has one meaning below (CONCEPT). A use counts as that meaning when the glyph's own keywords in the
-- panel's table match its label, or when it is listed in USES. Any other use fails: it is a new meaning for the
-- glyph, or the same one in new words, and then it is added to USES. A glyph with two meanings fails unless it is
-- listed in OVERLAPS, and so does a glyph file without a meaning. GLYPH_DUMP=1 prints every use found.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local repo = T.repo .. "/"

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
-- ink must survive outside a browser.
do
    local icon_dir = repo .. "icons/lucide-fine/"
    local function icon(name) return assert(read(icon_dir .. name .. ".svg"), name .. " ships") end
    for _, name in ipairs{
        "wifi", "wifi-idle", "wifi-off", "bluetooth", "bluetooth-idle", "bluetooth-off",
        "fern-screen", "lock", "lock-open", "fern-search", "fern-up", "more",
        "arrow-down-wide-narrow", "cloud", "cloud-off", "refresh-cw", "home",
    } do
        local svg = icon(name)
        check(svg:match('stroke="#%x+"') and not svg:find("currentColor", 1, true), name .. ": the SVG has explicit ink")
    end
    for _, name in ipairs{ "wifi", "bluetooth" } do
        eq(icon(name .. "-idle"), (icon(name):gsub("#000", "#888")), name .. ": idle and on use the same drawing")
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
check(glyphs.check and glyphs["popup/x"], "the glyph folders")

-- ── One concept per glyph ────────────────────────────────────────────────
local CONCEPT = {
    ["device/clock-plain"] = "waiting for a device",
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
    copy = "copy", crop = "cover cropping", download = "download and transfer", droplet = "color intensity",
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
    type = "type and fonts", volume = "audio and narration", warning = "warning", wifi = "Wi-Fi and network",
    gear = "the Settings tab", -- the rail only (kobo-menu-screens.lua)
    fern = "Fern itself (About Fern)", ["fern-solid"] = "Fern itself (About Fern)", -- KoboAbout.lua
    -- The Storyteller page (FernStorytellerAccount.lua)
    ["sign-out"] = "sign out", ["position-push"] = "send the reading position", ["position-pull"] = "get the reading position",
    done = "it went well",
    -- Panel gallery
    ["actions"] = "actions and profiles",
    ["align"] = "text alignment and typography",
    ["archive"] = "archive",
    ["audioshelf"] = "Audiobookshelf",
    ["bell"] = "notifications",
    ["bolt"] = "shortcuts",
    ["bug"] = "bug report",
    ["clean"] = "cleanup",
    ["computer"] = "computer connection",
    ["cup"] = "keep awake",
    ["dim"] = "dimming",
    ["dots"] = "pixel density",
    ["edit"] = "editing",
    ["eye"] = "visibility",
    ["file"] = "files and saved articles",
    ["focus"] = "fit",
    ["font-size"] = "font size",
    ["footer"] = "reading footer",
    ["globe"] = "language and online references",
    ["goto"] = "go to page",
    ["group"] = "group cues",
    ["half"] = "surrounding text",
    ["half-day"] = "day and night",
    ["hard-drive"] = "storage",
    ["highlight"] = "highlights",
    ["image"] = "images",
    ["keyboard"] = "keyboard",
    ["lock"] = "keep fixed",
    ["map"] = "book navigation",
    ["mark-add"] = "add bookmark",
    ["minified"] = "minified player",
    ["news"] = "catalogs and articles",
    ["offset"] = "narration timing",
    ["patch"] = "patches",
    ["player"] = "player",
    ["plug"] = "USB",
    ["progress"] = "reading progress",
    ["puzzle"] = "plugins",
    ["qr"] = "QR code",
    ["readalong"] = "read-along",
    ["record"] = "session recorder",
    ["redraw"] = "screen refresh",
    ["reflow"] = "reflow",
    ["reopen"] = "reopen book",
    ["repeat"] = "key repeat",
    ["rotate"] = "rotation",
    ["rows"] = "rows",
    ["ruler"] = "measurement",
    ["scroll"] = "scrolling",
    ["server"] = "servers",
    ["sheet"] = "page setup",
    ["shelf"] = "shelves",
    ["slider"] = "skim",
    ["sunset"] = "warmth",
    ["support"] = "support and diagnostics",
    ["terminal"] = "remote shell",
    ["thumbs"] = "page thumbnails",
    ["time"] = "time and date",
    ["topbar"] = "top reading display",
    ["upload"] = "export",
    ["zigzag"] = "direction",
    ["zoom"] = "zoom",
    -- popup set (kobo-popup-icons)
    ["popup/x"] = "close, dismiss or cancel", ["popup/arrow-right"] = "go to a page or a target",
    ["popup/arrow-up"] = "go up a folder", ["popup/chevron-up"] = "move up", ["popup/chevron-down"] = "down or expanded",
    ["popup/arrow-up-to-line"] = "go to the start", ["popup/arrow-down-to-line"] = "go to the end",
    ["popup/image"] = "an image", ["popup/keyboard"] = "show or hide the keyboard",
    ["popup/chevron-right"] = "opens a page or a window", ["popup/file"] = "a file", ["popup/house"] = "Home",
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
    ["popup/filter"] = "filter a list", ["popup/pin"] = "pinned page", ["popup/upload"] = "export",
    ["popup/backspace"] = "delete the last digit",
    ["popup/eye"] = "open a book to read",
    ["popup/ssh-terminal"] = "SSH access",
    ["popup/sync-warning"] = "sync failure",
    ["popup/sync-turned-45"] = "sync", ["popup/sync-turned-90"] = "sync", ["popup/sync-turned-135"] = "sync",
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

own("account", { "API key" })
own("arrow", { "Follow link" })
own("gear", { "Settings" })
own("book", { "Book", "Book details", "Always crop this book" })
own("popup/book-action-book", { "Open book" })
own("book-check", { "Reading status" })
own("brush", { "Accent color", "Where colors apply", "A soft wash of the palette instead of plain white or black" })
own("cloud", { "Download book" })
own("contrast", { "Contrast", "Contrast boost", "Makes tinted text and icons stand out slightly more", "Surrounding text", "Dim text" })
own("droplet", { "Intensity" })
own("ellipsis", { "More", "More actions", "More page options", "Selection & file options" })
own("file-audio", { "Open an audiobook file" })
own("hard-drive", { "Storage" })
own("headphones", { "Headphone buttons" })
own("popup/headphones", { "Pair new device…" })
own("language", { "Dictionary" })
own("library", { "Library" })
own("shelf", { "Wood palettes keep the real wood" })
own("highlight", { "New highlights only; saved ones keep their color" })
own("link", { "Address" })
own("list", { "Show selected files list", "View selected books" })
own("list-checks", { "Select books", "Select files" })
own("mark", { "Bookmarks & highlights", "Browse annotations", "Bookmark this page" })
own("note", { "Instructions" })
own("half-day", { "Set Light and Night separately" })
own("palette", { "Palette", "Theme & colors" })
own("page-button", { "Button press", "Act on button down", "Button hold" })
own("pen", { "Selection actions" })
own("phone", { "Controls" })
own("play", { "Play aligned audiobook from here" })
own("plus", { "Add a color", "Collections…", "Add to collection", "Add to folder shortcuts" })
own("popup/book-action-plus", { "Add to collection" })
-- The Bluetooth popup's per-device actions: Disconnect and Rename… (a
-- Fern nickname for the device); Forget device… keeps its own close glyph.
own("popup/bluetooth", { "Disconnect", "Rename…" })
own("popup/book-action-back", { "Back" })
own("refresh", { "Reset reading progress", "Try again" })
own("popup/book-action-book", { "Reset reading progress" })
own("popup/book-action-check", { "Select books" })
own("popup/book-action-folder", { "Open with…", "Rename…", "Rename", "Cut", "Copy", "Paste" })
own("popup/book-action-info", { "How to sign in" })
-- The file browser's hold sheet (library area) draws the same meanings as
-- Home's book sheet from the menu set: file operations under the folder,
-- the book, selection, reset and bookmarks.
own("folder", { "Rename", "Cut", "Copy", "Paste", "Open with…" })
own("book", { "Book description" })
own("list-checks", { "Checked boxes and choices", "Select" })
own("refresh", { "Reset" })
own("mark", { "Bookmarks" })
-- Remove from queue cancels a download that has not started (the download queue).
own("popup/book-action-x", { "Cancel download", "Remove from queue" })
own("x", { "Remove from queue" })
-- The status sign reuses the glyph of the thing: a failure adds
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
own("tools", { "Maintenance", "Text tools", "Developer tools", "Optional features" })
own("setting", { "Advanced" })
own("type", { "Font", "Size", "Number contrast", "Small titles on cards" })

-- Names on the approved panel pages.
own("actions", { "Profiles" })
own("align", { "Font & typography", "Reflow", "Text alignment", "Typography", "Writing direction" })
own("archive", { "Move to archive" })
own("audioshelf", { "Audiobookshelf" })
own("back", { "Back and Skip on the classic bar", "Back interval", "Navigation", "Previous location" })
own("bell", { "Notifications" })
own("bolt", { "Book shortcuts" })
own("book", { "Book info" })
own("bug", { "Report a bug" })
own("clean", { "Images & cleanup" })
own("clock", { "Last file search results" })
own("computer", { "Calibre" })
own("contrast", { "Minified player opacity" })
own("crop", { "Crop tolerance", "Cropping" })
own("cup", { "Keep device awake" })
own("dim", { "Automatic dimmer" })
own("dots", { "Screen density (dpi)" })
own("droplet", { "Saturation" })
own("edit", { "Text editor" })
own("eye", { "Hide non-linear sections" })
own("file", { "Files & Home folder", "Wallabag" })
own("file-audio", { "Open a separate recording", "Play a separate recording" })
own("focus", { "Fit", "Zoom & fit" })
own("font-size", { "Font size" })
own("footer", { "Keep status bars during read-aloud", "Reading footer" })
own("globe", { "Language support", "System & language", "Wikipedia" })
own("goto", { "Go to page" })
own("grid", { "Home" })
own("group", { "Group short narration cues" })
own("half", { "Surrounding text" })
own("highlight", { "Browse annotations", "Highlight settings", "Narration highlight" })
own("image", { "Home background", "Image quality", "Image scaling", "Skip the book cover", "Styles & images" })
own("info", { "About fallback fonts" })
own("keyboard", { "Keyboard & lists" })
own("library", { "OPDS catalog", "Other books" })
own("list", { "Chapter & bookmark settings", "Chapters", "List settings", "Start a playlist" })
own("list-checks", { "Vocabulary builder" })
own("lock", { "Keep the audiobook bar", "Lock Fern page margins" })
own("map", { "Book map", "Browse pages" })
own("mark", { "Browse by bookmark" })
own("mark-add", { "Bookmark this page" })
own("minified", { "Minified player" })
own("moon", { "Invert document", "Invert images" })
own("news", { "Catalogs & articles", "News downloader" })
own("note", { "Wake message" })
own("offset", { "Narration timing offset" })
own("page-button", { "Page & headphone buttons", "Physical buttons" })
own("pages", { "View mode" })
own("palette", { "Color rendering" })
own("patch", { "Manage patches" })
own("player", { "Open the player", "Player opens as" })
own("plug", { "Device & USB" })
own("progress", { "Reading progress" })
own("puzzle", { "Manage plugins", "Plugins & profiles" })
own("qr", { "QR code from clipboard" })
own("readalong", { "Following the narration", "Play a read-along book" })
own("record", { "Session recorder" })
own("redraw", { "Screen refresh" })
own("reflow", { "Reflow & text" })
own("refresh", { "Restart & power off", "Restart Fern", "Restart Kobo" })
own("reopen", { "Continue reading" })
own("repeat", { "Disable key repeat" })
own("rotate", { "Automatically straighten pages", "Device rotation", "Rotation for this book" })
own("rows", { "Rows" })
own("ruler", { "Cover stretch limit", "Units" })
own("scroll", { "Scrolling" })
own("server", { "Cloud storage", "HTTP inspector" })
own("setting", { "Edit Fern defaults", "Playback behavior", "Wallpaper options" })
own("sheet", { "Page setup" })
own("shelf", { "Covers & shelves", "Show shelves" })
own("skip", { "Next location", "Skip interval" })
own("sleep", { "Put device to sleep when timer ends", "Sleep now", "Sleep screen" })
own("slider", { "Skim book" })
own("sort", { "Change order" })
own("spacing", { "Chinese, Japanese and Korean character width", "Horizontal overlap", "Keep player space", "Page gap", "Vertical overlap", "Word expansion", "Word gap" })
own("speed", { "Playback & recordings" })
own("sun", { "White threshold" })
own("sunset", { "Automatic warmth" })
own("support", { "Support & diagnostics" })
own("terminal", { "SSH" })
own("thumbs", { "Page browser" })
own("time", { "Time and date" })
own("timer", { "Automatic page turns" })
own("tools", { "Audio cache & support", "Network tools", "Other registered tools" })
own("topbar", { "Alternate reading display" })
own("type", { "Choose fallback fonts", "Fallback fonts", "Force text recognition (OCR)" })
own("upload", { "Export highlights" })
own("zigzag", { "Zoom direction" })
own("zoom", { "Zoom (dpi)", "Zoom factor", "Zoom range", "Zoom to" })

-- Overlaps: one glyph, two concepts, recorded and left to the maintainer.
uses("book", "documents", { "Documents" })
uses("book", "reading", { "Reading", "Reading tools", "Read full note" })
uses("clock", "time", { "Language, time & units" })
uses("headphones", "audio and narration", { "Audio" })
uses("layers", "libraries and services", { "Libraries & services" })
uses("layers", "the selected tab and cards", { "Off uses neutral paper grays" })
-- The Selected word and Selected passage headers share the mark; language means words and language only.
uses("mark", "a selection", { "Selected passage", "Selected word", "A bar beside the open tab" })
uses("type", "text and layout", { "Text", "Reflow & columns" })
uses("pages", "page layout and orientation", { "Cropping" })
uses("search", "page layout and orientation", { "Zoom" })
uses("popup/x", "remove a pairing", { "Forget device…" })

uses("book-check", "account state", { "Storyteller" })
uses("brush", "appearance", { "Highlight style", "Background cleanup", "Embedded style", "Shelf style", "Style tweaks" })
uses("cloud", "cloud storage", { "Cloud storage+" })
uses("grid", "pixel grid", { "Hardware dithering" })
uses("grid", "colored icons", { "Icons take the accent color" })
uses("layers", "image layers", { "Custom image fill", "DjVu render mode" })
uses("tap", "touch and gestures", { "Controls", "Double tap a word to play its narration", "Gesture bindings" })
uses("book", "reading", { "Dictionary", "Render mode", "Sleep cover & waking" })
uses("speech", "translation", { "Translation" })
uses("x", "disable or remove", { "Disable external plugins and user patches", "Remove watermarks" })
uses("copy", "defaults", { "Defaults" })
uses("type", "text and layout", { "Layout", "Long-press on text" })

local OVERLAPS = {
    ["copy"] = "defaults in the panel gallery",
    ["x"] = "disable or remove in the panel gallery",
    ["speech"] = "translation in the panel gallery",
    ["tap"] = "touch and gestures in the panel gallery",
    ["cloud"] = "cloud storage in the panel gallery",
    ["brush"] = "appearance in the panel gallery",
    ["book-check"] = "account state in the panel gallery",
    book = "the open book for the book, Documents and Reading tools",
    clock = "history clock on Language, time & units",
    headphones = "the Audio rail and settings group against the Headphone buttons row",
    layers = "Collections, Libraries & services and the theme's selected tab and cards",
    mark = "Selected passage against Browse annotations",
    type = "\"Aa\" for Font and Size and for the Text page",
    grid = "Cover grid layout, Home background, Library settings and the theme's colored icons",
    list = "list on two rows",
    folder = "Library settings and the Folder actions rows",
    pages = "Cropping, a page-layout row the keyword table gives columns",
    search = "Zoom, a page-layout row the keyword table gives columns",
    ["popup/x"] = "Forget device… shows the close glyph",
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
        check(glyphs[glyph], "keyword table: a glyph file for " .. glyph)
    end
    check(next(keywords), "keywords parsed")
end

-- The meanings below come from that table, so a glyph that changes places with another takes its keywords along.
-- These are written here: the glyph each radio has in the panel, in the popups and in the status bar.
do
    local order = {}
    for glyph, words in panel_src:match("local semantic = (%b{})"):gmatch('{%s*"([%w%-]+)",%s*(%b{})%s*}') do
        for word in words:gmatch('"([^"]+)"') do order[#order + 1] = { word, glyph } end
    end
    local function rowGlyph(label)
        for _, entry in ipairs(order) do
            if label:lower():find(entry[1], 1, true) then return entry[2] end
        end
    end
    eq(rowGlyph("Wi-Fi network"), "wifi", "the panel's Wi-Fi row")
    eq(rowGlyph("Bluetooth"), "bt", "the panel's Bluetooth row")
    eq(rowGlyph("Battery"), "battery", "the panel's Battery row")
    -- The plain Wi-Fi popup names its glyph by its kind. The Bluetooth popup draws its own header.
    check(read(repo .. "patches/KoboStatusPopups.lua"):find("options.header_icon = kind", 1, true), "the glyph in the header of the plain Wi-Fi popup")
    eq(read(repo .. "patches/FernBluetoothPopup.lua"):match('local function heading.-c:icon%("([%w%-]+)"'), "bluetooth",
        "the glyph in the header of the Bluetooth popup")
    local bar_src = read(repo .. "patches/kobo-status-bar.lua")
    for _, radio in ipairs({ "wifi", "bluetooth" }) do
        local marks, count = assert(bar_src:match("local " .. radio .. "_icons = (%b{})"), "the status bar's " .. radio .. " marks"), 0
        for state, name in marks:gmatch('(%w+)%s*=%s*"([%w%-]+)"') do
            count = count + 1
            check(name:match("^(%w+)") == radio, "the status bar's " .. radio .. " mark when " .. state .. ", got " .. name)
        end
        check(count >= 4, "the status bar's " .. radio .. " marks were read")
    end
    -- And the drawings themselves are not the same one twice.
    for _, pair in ipairs({ { "icons/lucide-fine/wifi.svg", "icons/lucide-fine/bluetooth.svg" },
        { "patches/kobo-popup-icons/wifi.svg", "patches/kobo-popup-icons/bluetooth.svg" },
        { "patches/kobo-menu-icons/ink/wifi.svg", "patches/kobo-menu-icons/ink/bt.svg" } }) do
        local first, second = read(repo .. pair[1]), read(repo .. pair[2])
        check(first and second and first ~= second, pair[1] .. " and " .. pair[2] .. " are two drawings")
    end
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
local plugin = T.plugin()
-- Choose a device uses its own plain clock for a wait. The panel clock
-- means history and is not a substitute for a missing plugin icon.
if read(plugin .. "/icons/kobo-menu/green/clock-plain.svg") then
    glyphs["device/clock-plain"] = true
end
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

-- Names in these sources that are no row or popup glyph: the footer draws its own menu icon, the Home sheets
-- turn the popup's arrow into the row glyph, and book actions add their name to a prefix.
local OTHER = { ["home-more"] = true, more = true, ["arrow-right"] = true, ["book-action-"] = true }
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
            -- guessed: a string beside the label, which may be no glyph at all.
            local function add(name, popup, guessed)
                local g = name and resolve(name, popup)
                if short == "headphonedialog.lua" and name == "clock-plain" then
                    g = glyphs["device/clock-plain"] and "device/clock-plain"
                end
                if not guessed then check(g or OTHER[name], short .. ":" .. n .. " names a glyph that exists: " .. name) end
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
                        add("book-action-" .. name, true, true)
                    else
                        add(name, src.popup, true)
                    end
                end
                for name in rest:gmatch('[,%(]%s*"([%w%-]+)"') do positional(name) end
                for name in rest:gmatch('and%s+"([%w%-]+)"') do positional(name) end
                for name in rest:gmatch('or%s+"([%w%-]+)"') do positional(name) end
            end
        end
    end
    check(text, "the source " .. src[1])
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
    check(CONCEPT[g], "a meaning in CONCEPT for the glyph file " .. g)
end

-- Every labeled use carries a known concept; collect concepts per glyph.
local concepts, labeled = {}, 0
for _, f in ipairs(found) do
    if f.label and f.label ~= "" then
        labeled = labeled + 1
        local concept = USES[f.glyph .. "|" .. f.label]
        if not concept and keywordMatch(f.glyph, f.label) then concept = CONCEPT[f.glyph] end
        check(concept, ("%s: \"%s\" shows %s (%s), but neither the keyword table nor USES gives it that meaning"):format(
            f.where, f.label, f.glyph, CONCEPT[f.glyph] or "no meaning"))
        if concept then
            concepts[f.glyph] = concepts[f.glyph] or {}
            concepts[f.glyph][concept] = concepts[f.glyph][concept] or {}
            table.insert(concepts[f.glyph][concept], f.label)
        end
    end
end
check(labeled >= 80, "the sources were understood: " .. labeled .. " labeled glyph uses found, at least 80 expected")

-- One concept per glyph, except the named overlaps.
local overlapping = {}
for g, set in pairs(concepts) do
    local names = {}
    for concept, labels in pairs(set) do names[#names + 1] = concept .. " (" .. table.concat(labels, ", ") .. ")" end
    table.sort(names)
    overlapping[g] = #names > 1
    check(#names <= 1 or OVERLAPS[g], ("%s carries one meaning: %s"):format(g, table.concat(names, "; ")))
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

if #resolved > 0 then
    print("NOTE named overlaps not seen in the read sources (runtime keyword rows, or fixed): "
        .. table.concat(resolved, ", "))
end
T.finish()
