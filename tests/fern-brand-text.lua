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
assert(gettext("Visit https://github.com/koreader/koreader.") == "Visit https://github.com/koreader/koreader.")
local credit = "%1\n\nA reading app for Kobo e-readers.\n\nBased on KOReader %2.\n\nLicensed under Affero GPL v3. All dependencies are free software.\n\nhttp://koreader.rocks"
assert(gettext(credit) == credit, "the About credit or licence changed")

gettext.changeLang("C")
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
print("OK fern-brand-text")
