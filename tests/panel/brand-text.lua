-- run-host:
-- covers: forks/audiobook.koplugin/audiobook_gettext.lua forks/audiobook.koplugin/l10n/cs/koreader.po
-- covers: forks/audiobook.koplugin/l10n/es/koreader.po forks/audiobook.koplugin/l10n/fr/koreader.po
-- covers: forks/audiobook.koplugin/l10n/sk/koreader.po forks/audiobook.koplugin/mediaengine.lua
-- covers: patches/FernPlugin.lua
-- tier: everyday
-- The name Fern: every translated string that says KOReader says Fern, in stock's catalog and in Audiobook
-- Read-Along's own, except paths, upstream links and the About credit. Then the reading footer's default
-- label, and stock's startup, Help menu and bug report under 2-fern-name.lua.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader()
local check, stock, loaded = T.check, T.stock(), package.loaded
loaded.logger.warn = function() end
local gettext = require("gettext")
local brand = T.patch("1-fern-brand-text")

for text, want in pairs({
    ["Restart KOReader"] = "Restart Fern",
    ["Exit KOReader?"] = "Exit Fern?",
    ["KOReader memory usage (%1)"] = "Fern memory usage (%1)",
    ["KOReader is reading from koreader/settings/"] = "Fern is reading from koreader/settings/",
    ["![KOReader](resources/koreader.svg)"] = "![Fern](resources/koreader.svg)",
    ["Visit https://github.com/koreader/koreader."] = "Visit https://github.com/lucasperretta/fern.",
    ["KOReaderはEPUBやPDF/DJVU文書"] = "FernはEPUBやPDF/DJVU文書",
    ["KOReader in .adds/koreader/ and koreader.sh"] = "Fern in .adds/koreader/ and koreader.sh",
    ["Logs are in /mnt/onboard/.adds/koreader."] = "Logs are in /mnt/onboard/.adds/koreader.", -- a path that ends in it
    ["KOReader keeps them in C:\\Books\\koreader"] = "Fern keeps them in C:\\Books\\koreader",
    ["https://github.com/koreader/koreader/wiki/User-patches"] = "https://github.com/koreader/koreader/wiki/User-patches",
}) do T.eq(gettext(text), want, text) end
local credit = "Based on KOReader"
check(gettext(credit) == credit, "the About credit stays")
local report = "Please report bugs to \nhttps://github.com/koreader/koreader/issues\n\nVersion:\n%1\n\nDetected device:\n%2"
local function checkReport(text)
    check(text:find("https://github.com/lucasperretta/fern/issues", 1, true), "the report goes to Fern's issues")
    check(not text:lower():find("koreader", 1, true) and not text:find("%1", 1, true), "the report names no upstream project and no empty version")
    check(text:find("%2", 1, true), "keep the detected device")
end
checkReport(gettext(report))

gettext.changeLang("C")
gettext.translation[report] = "Informar en https://github.com/koreader/koreader/issues\nVersión: %1\nDispositivo: %2"
checkReport(gettext(report))
check(gettext(report):find("Dispositivo", 1, true), "the translated report keeps its words")
gettext.translation["Restart KOReader"] = "Reinicia KOReader."
gettext.context["Menu"] = { ["KOReader"] = "KOReader" }
T.eq(gettext("Restart KOReader"), "Reinicia Fern.", "a translated string")
T.eq(gettext.pgettext("Menu", "KOReader"), "Fern", "with a context")
T.eq(gettext.ngettext("KOReader device", "KOReader devices", 2), "Fern devices", "in the plural")
T.eq(gettext.npgettext("Menu", "KOReader device", "KOReader devices", 1), "Fern device", "singular with a context")

local audio = dofile(T.plugin() .. "/audiobook_gettext.lua")
local restart = "Android audio playback is unavailable.\n\nCould not initialize the system MediaPlayer. Restart KOReader and try again."
for _, lang in ipairs({ "C", "es", "fr", "cs", "sk" }) do
    audio.changeLang(lang)
    local text = audio(restart)
    check(text:find("Fern", 1, true) and not text:find("KOReader", 1, true), lang .. " plugin restart prompt")
    if lang ~= "C" then check(text ~= brand.text(restart), lang .. " plugin catalog is translated") end
end

local saved
function G_reader_settings:has() return saved ~= nil end
local footer = T.module("apps/reader/modules/readerfooter", { init = function(self) self.custom_text = saved or "KOReader" end })
T.patch("2-fern-brand-footer")
footer:init()
check(footer.custom_text == "Fern", "stock's default label reads Fern")
saved = "KOReader"
footer:init()
check(footer.custom_text == saved, "a saved label stays")

-- Use the pinned startup branch and common menu itself. Neither a fresh
-- profile nor an upgrade may load the generator, consult its setting or write.
gettext.changeLang("C")
k.device.hasOTAUpdates = function() return false end
k.device.info = function() return "Device fixture" end
local dialog
function k.ui.manager:show(widget) dialog = widget end
local function box() return { new = function(_, options) return options end } end
T.module("ui/widget/confirmbox", box())
T.module("ui/widget/infomessage", box())
for _, name in ipairs({ "ui/widget/notification", "apps/filemanager/filemanager", "apps/filemanager/filemanagermenu",
        "apps/reader/modules/readermenu" }) do T.module(name, {}) end
T.module("version", { getShortVersion = function() return "2026.07.01" end, getCurrentRevision = function() return "v2026.07.1" end })
loaded["libs/libkoreader-lfs"].attributes = function() return "file" end -- crash.log is there
local sorter = require("ui/menusorter")
function sorter:readMSSettings() return {} end
package.preload["ui/quickstart"] = function() error("the guide generator loaded") end
G_reader_settings = { isTrue = function(_, key) assert(key == "debug_verbose") return false end }
T.use("registry") -- stock's menu table loads userpatch
T.patch("2-fern-name")
local file = assert(io.open(stock .. "/reader.lua"))
local source = file:read("*a")
file:close()
local startup = assert(source:match('(local QuickStart = require%("ui/quickstart"%).-)\n    if start_with'))
local start = assert(loadstring("local start_with, last_file = ...\n" .. startup .. "\nreturn start_with, last_file"))
local mode, last = start("filemanager")
check(mode == "filemanager" and last == nil, "a start on Home goes on without the Quickstart guide")
mode, last = start("last", "book.epub")
check(mode == "last" and last == "book.epub", "a start in the last book goes on without the Quickstart guide")
for _, prefix in ipairs{ "reader", "filemanager" } do
    local items = dofile(stock .. "/frontend/ui/elements/common_info_menu_table.lua")
    check(items.quickstart_guide and items.version, "stock still has the guide and version rows")
    items["KOMenu:menu_buttons"] = {}
    local menu = sorter:mergeAndSort(prefix, items, {
        ["KOMenu:menu_buttons"] = { "help" },
        help = { "quickstart_guide", "version", "about", "search_menu", "report_bug" },
    })
    check(not sorter:findById(menu, "quickstart_guide") and not sorter:findById(menu, "version"), "Help has no guide or version row")
    check(menu[1].text == "Help" and sorter:findById(menu, "search_menu"), "Help keeps menu search")
    check(not items.about, "stock sorting consumes the raw About row")
    sorter:findById(menu, "about").callback()
    check(dialog.text:find("Based on KOReader", 1, true) and not dialog.text:find("2026"), "native About credit")
    check(dialog.text:find("Affero GPL v3", 1, true), "About names the license")
    sorter:findById(menu, "report_bug").callback()
    check(dialog.text:find("https://github.com/lucasperretta/fern/issues", 1, true), "Report a bug goes to Fern's issues")
    check(dialog.text:find("Device fixture") and dialog.text:find("crash.log") and not dialog.text:find("2026"), "the report names the device and the log, not the upstream version")
    check(dialog.other_buttons[1][1].callback, "the verbose logging action stays")
end

T.finish()
