-- Install before the UI caches translated labels. The plugin uses its own
-- gettext table and installs the same wrapper after loading its catalog.
local Brand = {}
local app_name = "[Kk][Oo][Rr][Ee][Aa][Dd][Ee][Rr]"
local credit = "Based on KOReader"
local repository = "https://github.com/lucasperretta/fern"
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"

-- Keep the same single credit in either About view, in either load order.
Brand.keep = package.loaded.fern_brand_keep or {}
package.loaded.fern_brand_keep = Brand.keep
Brand.keep[credit] = true

local function releaseVersion()
    local file = io.open(directory .. "fern-version.txt", "r")
    if not file then return "Development build" end
    local version = file:read("*l")
    file:close()
    return version and version:match("^%w[%w.+-]*$") or "Development build"
end

function Brand.text(text)
    if type(text) ~= "string" or not text:find(app_name) then return text end
    -- Redirect the project and its issue tracker, but keep specific upstream
    -- documentation links, such as the user-patches wiki, intact.
    text = text:gsub("https://github%.com/koreader/koreader/issues%f[^%w/]", repository .. "/issues")
    text = text:gsub("https://github%.com/koreader/koreader%f[^%w/]", repository)
    -- Look only at the characters next to the name. A slash much later in
    -- the same sentence (e.g. Japanese text about PDF/DJVU) is not a path.
    return (text:gsub("()%f[%w]" .. app_name .. "()", function(first, after)
        local prev = first > 1 and text:sub(first - 1, first - 1) or ""
        local tail = text:sub(after, after + 1)
        if prev == "/" or prev == "\\" or tail:find("^[/\\]") or tail:find("^%.[%w]") then
            return text:sub(first, after - 1)
        end
        return "Fern"
    end))
end

function Brand.install(gettext)
    local mt = getmetatable(gettext)
    if type(mt) ~= "table" or not mt.__call or mt._fern_brand then return end
    local call = mt.__call
    mt.__call = function(self, msgid)
        local translated = call(self, msgid)
        if Brand.keep[msgid] then return translated end
        -- Keep the stock report dialog, its device slot and logging actions.
        -- Fill the version slot before the stock callback can insert git-rev.
        if type(msgid) == "string" and msgid:find("https://github.com/koreader/koreader/issues", 1, true)
                and msgid:find("%%1") and msgid:find("%%2") then
            translated = Brand.text(translated)
            if not translated:find(repository .. "/issues", 1, true) then translated = Brand.text(msgid) end
            return (translated:gsub("%%1", releaseVersion()))
        end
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
