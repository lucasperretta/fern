-- run-host: {patches} {stock} {fork}
local patches, stock, fork = assert(arg[1]), assert(arg[2]), assert(arg[3])
package.path = stock .. "/frontend/?.lua;" .. stock .. "/?.lua;" .. package.path
package.loaded.logger = { warn = function() end, dbg = function() end }
local gettext = require("gettext")
local brand = dofile(patches .. "/1-fern-brand-text.lua")

assert(gettext("Restart KOReader") == "Restart Fern")
assert(gettext("Exit KOReader?") == "Exit Fern?")
assert(gettext("KOReader memory usage (%1)") == "Fern memory usage (%1)")
assert(gettext("KOReader is reading from koreader/settings/") == "Fern is reading from koreader/settings/")
assert(gettext("![KOReader](resources/koreader.svg)") == "![Fern](resources/koreader.svg)")
assert(gettext("Visit https://github.com/koreader/koreader.") == "Visit https://github.com/lucasperretta/fern.")
assert(gettext("KOReaderはEPUBやPDF/DJVU文書") == "FernはEPUBやPDF/DJVU文書")
assert(gettext("KOReader in .adds/koreader/ and koreader.sh") == "Fern in .adds/koreader/ and koreader.sh")
assert(gettext("https://github.com/koreader/koreader/wiki/User-patches") == "https://github.com/koreader/koreader/wiki/User-patches")
local credit = "Based on KOReader"
assert(gettext(credit) == credit, "the About credit changed")
local report = "Please report bugs to \nhttps://github.com/koreader/koreader/issues\n\nVersion:\n%1\n\nDetected device:\n%2"
local function checkReport(text)
    assert(text:find("https://github.com/lucasperretta/fern/issues", 1, true))
    assert(not text:lower():find("koreader", 1, true) and not text:find("%1", 1, true))
    assert(text:find("%2", 1, true), "keep the detected device")
end
checkReport(gettext(report))

gettext.changeLang("C")
gettext.translation[report] = "Informar en https://github.com/koreader/koreader/issues\nVersión: %1\nDispositivo: %2"
checkReport(gettext(report))
assert(gettext(report):find("Dispositivo", 1, true))
gettext.translation["Restart KOReader"] = "Reinicia KOReader."
gettext.context["Menu"] = { ["KOReader"] = "KOReader" }
assert(gettext("Restart KOReader") == "Reinicia Fern.")
assert(gettext.pgettext("Menu", "KOReader") == "Fern")
assert(gettext.ngettext("KOReader device", "KOReader devices", 2) == "Fern devices")
assert(gettext.npgettext("Menu", "KOReader device", "KOReader devices", 1) == "Fern device")

local audio = dofile(fork .. "/audiobook_gettext.lua")
local restart = "Android audio playback is unavailable.\n\nCould not initialize the system MediaPlayer. Restart KOReader and try again."
for _, lang in ipairs({ "C", "es", "fr", "cs", "sk" }) do
    audio.changeLang(lang)
    local text = audio(restart)
    assert(text:find("Fern", 1, true) and not text:find("KOReader", 1, true), lang .. " plugin restart prompt")
    if lang ~= "C" then assert(text ~= brand.text(restart), lang .. " plugin catalog fell back to English") end
end

local saved
G_reader_settings = { has = function() return saved ~= nil end }
local footer = { init = function(self) self.custom_text = saved or "KOReader" end }
package.loaded["apps/reader/modules/readerfooter"] = footer
dofile(patches .. "/2-fern-brand-footer.lua")
footer:init()
assert(footer.custom_text == "Fern", "the stock footer default was not rebranded")
saved = "KOReader"
footer:init()
assert(footer.custom_text == saved, "a saved custom footer label was overwritten")
-- Use the pinned startup branch and common menu itself. Neither a fresh
-- profile nor an upgrade may load the generator, consult its setting or write.
local loaded = package.loaded
local dialog
gettext.changeLang("C")
loaded.device = {
    screen = { scaleBySize = function(_, px) return px end }, hasOTAUpdates = function() return false end, isAndroid = function() return false end,
    info = function() return "Device fixture" end,
}
loaded["ui/widget/confirmbox"] = { new = function(_, box) return box end }
loaded["ui/uimanager"] = { show = function(_, widget) dialog = widget end }
loaded["ui/menusorter"] = nil
loaded["libs/libkoreader-lfs"] = { attributes = function() return "file" end }
loaded.datastorage = { getDataDir = function() return "." end }
loaded.version = { getShortVersion = function() return "2026.07.01" end,
    getCurrentRevision = function() return "v2026.07.1" end }
loaded["ffi/util"] = { orderedPairs = pairs, template = function(text, ...)
    local args = {...}
    return (text:gsub("%%(%d)", function(i) return args[tonumber(i)] end))
end }
for _, id in ipairs{ "ui/bidi", "ui/event", "ui/widget/infomessage", "ui/widget/notification", "dbg", "userpatch",
    "apps/filemanager/filemanager", "apps/filemanager/filemanagermenu", "apps/reader/modules/readermenu" } do
    loaded[id] = {}
end
loaded["ui/bidi"].ltr = function(value) return value end
loaded["ui/widget/infomessage"].new = loaded["ui/widget/confirmbox"].new
local sorter = require("ui/menusorter")
function sorter:readMSSettings() return {} end
loaded["ui/quickstart"] = nil
package.preload["ui/quickstart"] = function() error("the guide generator loaded") end
G_reader_settings = { isTrue = function(_, key) assert(key == "debug_verbose") return false end }
dofile(patches .. "/2-fern-name.lua")
local file = assert(io.open(stock .. "/reader.lua"))
local source = file:read("*a")
file:close()
local startup = assert(source:match('(local QuickStart = require%("ui/quickstart"%).-)\n    if start_with'))
local start = assert(loadstring("local start_with, last_file = ...\n" .. startup .. "\nreturn start_with, last_file"))
local mode, last = start("filemanager")
assert(mode == "filemanager" and last == nil)
mode, last = start("last", "book.epub")
assert(mode == "last" and last == "book.epub")
for _, prefix in ipairs{ "reader", "filemanager" } do
    local items = dofile(stock .. "/frontend/ui/elements/common_info_menu_table.lua")
    assert(items.quickstart_guide and items.version)
    items["KOMenu:menu_buttons"] = {}
    local menu = sorter:mergeAndSort(prefix, items, {
        ["KOMenu:menu_buttons"] = { "help" },
        help = { "quickstart_guide", "version", "about", "search_menu", "report_bug" },
    })
    assert(not sorter:findById(menu, "quickstart_guide") and not sorter:findById(menu, "version"))
    assert(menu[1].text == "Help" and sorter:findById(menu, "search_menu"))
    assert(not items.about, "stock sorting consumes the raw About row")
    sorter:findById(menu, "about").callback()
    assert(dialog.text:find("Based on KOReader", 1, true) and not dialog.text:find("2026"), "native About credit")
    assert(dialog.text:find("Affero GPL v3", 1, true))
    sorter:findById(menu, "report_bug").callback()
    assert(dialog.text:find("https://github.com/lucasperretta/fern/issues", 1, true))
    assert(dialog.text:find("Device fixture") and dialog.text:find("crash.log") and not dialog.text:find("2026"))
    assert(dialog.other_buttons[1][1].callback, "the verbose logging action was lost")
end
print("OK fern-brand-text")
