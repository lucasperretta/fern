-- Install before the UI caches translated labels. The plugin uses its own
-- gettext table and installs the same wrapper after loading its catalog.
local Brand = {}
local app_name = "[Kk][Oo][Rr][Ee][Aa][Dd][Ee][Rr]"
local credit = "%1\n\nA reading app for Kobo e-readers.\n\nBased on KOReader %2.\n\nLicensed under Affero GPL v3. All dependencies are free software.\n\nhttp://koreader.rocks"

-- Msgids that name the real KOReader project (credit, base and license lines),
-- translated without the rename. Shared through package.loaded so a module that
-- loads before this patch (KoboAbout.lua) can add its own.
Brand.keep = package.loaded.fern_brand_keep or {}
package.loaded.fern_brand_keep = Brand.keep
Brand.keep[credit] = true

function Brand.text(text)
    if type(text) ~= "string" or not text:find(app_name) then return text end
    text = text:gsub("!%[[Kk][Oo][Rr][Ee][Aa][Dd][Ee][Rr]%]", "![Fern]")
    return (text:gsub("%S+", function(word)
        -- References to the real install directory, site and file names
        -- have to keep working when followed from help text.
        if word:find("[/\\]") or word:lower():find("koreader%.[%w]") then return word end
        return (word:gsub("%f[%w]" .. app_name, "Fern"))
    end))
end

function Brand.install(gettext)
    local mt = getmetatable(gettext)
    if type(mt) ~= "table" or not mt.__call or mt._fern_brand then return end
    local call = mt.__call
    mt.__call = function(self, msgid)
        local translated = call(self, msgid)
        if Brand.keep[msgid] then return translated end
        return Brand.text(translated)
    end
    for _, name in ipairs{ "pgettext", "ngettext", "npgettext" } do
        local translate = gettext[name]
        if translate then
            gettext[name] = function(...) return Brand.text(translate(...)) end
        end
    end
    mt._fern_brand = true
end

Brand.install(require("gettext"))
package.loaded.fern_brand_text = Brand
return Brand
