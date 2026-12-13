-- run-host: {repo} {stock} {tmp}
--[[
About Fern with Fern's renaming installed, as on the Kobo: 1-fern-brand-text.lua
renames KOReader to Fern in translated strings and 2-fern-name.lua renames the
file browser and Restart item. tests/kobo-about.lua runs without them, so it
missed the page reading "Based on Fern", "The Fern contributors", "like Fern"
and "Not affiliated with Fern" (final install, 2026-12-11).

Usage: luajit tests/kobo-about-brand.lua <repo root> <stock koreader root> <empty temp dir>

Runs every tests/kobo-about.lua check with the renaming in place, then checks
the single KOReader credit on the page and that the renaming still works elsewhere.
]]
local root = assert(arg[1], "repo root")

local failures = 0
local function check(cond, msg)
    if not cond then
        failures = failures + 1
        io.stderr:write("FAIL: " .. msg .. "\n")
    end
end

local page, gettext, Brand
function KOBO_ABOUT_BEFORE_PANEL(env, tmp)
    Brand = dofile(tmp .. "/patches/1-fern-brand-text.lua")
    gettext = require("gettext")
    check(getmetatable(gettext)._fern_brand, "the renaming wraps gettext")
    package.loaded["ui/widget/infomessage"] = package.loaded["ui/widget/infomessage"] or { new = function() end }
    env.load("2-fern-name.lua")
end
function KOBO_ABOUT_PAGE_TEXTS(texts) page = page or texts end

dofile(root .. "/tests/kobo-about.lua")

check(Brand and page, "the About page was drawn with the renaming installed")
page = page or ""
check(page:find("\nBased on KOReader\n", 1, true), "the credit survives renaming without a version")
check(Brand and Brand.keep == package.loaded.fern_brand_keep and Brand.keep["Based on KOReader"],
    "the exact credit uses the shared exemption")
for _, wrong in ipairs{ "Based on Fern", "The Fern contributors", "like Fern", "Not affiliated with Fern" } do
    check(not page:find(wrong, 1, true), "About does not read: " .. wrong)
end

-- The rest of the renaming still works.
if gettext then
    check(gettext("Based on KOReader version %1") == "Based on Fern version %1", "the exemption is exact")
    check(gettext("Restart KOReader") == "Restart Fern", "stock strings still read Fern")
    check(gettext("KOReader memory usage (%1)") == "Fern memory usage (%1)", "stock strings still read Fern")
    check(gettext("About Fern") == "About Fern", "the page title")
end
local name = package.loaded.kobo_fern_name
check(name and name.name == "Fern", "2-fern-name.lua loaded")
check(require("apps/filemanager/filemanager").title == "Fern", "the file browser title reads Fern")
check(name and name.aboutText():find("Based on KOReader", 1, true), "the stock About dialog keeps its KOReader credit")

if failures > 0 then
    io.stderr:write(failures .. " failure(s)\n")
    os.exit(1)
end
print("About Fern with the renaming: ok")
