-- Reads a source patch. build.lua loads this. Returns two functions:
--   sections(path)   the files the patch changes, in order: { name, created, hunks (how
--                    many), and the lines for the patch command }
--   inside(name [, patch])   the name, when it is a plain path inside the folder it is used in; else an
--                    error, with the patch that has the name
-- Some patches name files from the Kobo's storage, others from the KOReader folder: here they all have
-- the name from the KOReader folder.
local function inside(name, patch)
    local ok = not name:find("[%c\\]")
    for part in (name .. "/"):gmatch("([^/]*)/") do ok = ok and part ~= "" and part ~= "." and part ~= ".." end
    if not ok then error(('%s"%s" does not name a file inside the build folder'):format(patch and patch .. ": " or "", name), 0) end
    return name
end

local function sections(path)
    local list, left, right, from = {}, 0, 0, nil
    local file = assert(io.open(path))
    for line in file:lines() do
        local section = list[#list]
        if left > 0 or right > 0 then -- inside a hunk a line may look like a header
            local mark = line:sub(1, 1)
            if mark ~= "+" and mark ~= "\\" then left = left - 1 end
            if mark ~= "-" and mark ~= "\\" then right = right - 1 end
            section[#section + 1] = line
        elseif line:find("^%-%-%- ") then from = line:match("^%-%-%- ([^\t]*)")
        elseif line:find("^%+%+%+ ") then
            local to = line:match("^%+%+%+ b/([^\t]*)")
            assert(to and (from == "/dev/null" or from == "a/" .. to), path .. " does more than change or create a file: " .. line)
            local name = inside(to:gsub("^%.adds/koreader/", ""), path:match("[^/]*$"))
            list[#list + 1] = { from == "/dev/null" and "--- /dev/null" or "--- a/" .. name, "+++ b/" .. name, name = name, hunks = 0 }
        elseif line:find("^@@ ") then
            local a, b = line:match("^@@ %-(%S+) %+(%S+)")
            left, right = tonumber(a:match(",(%d+)") or 1), tonumber(b:match(",(%d+)") or 1)
            section.created = section.created or a == "0,0"
            section.hunks = section.hunks + 1
            section[#section + 1] = line
        elseif line:find("^\\") then section[#section + 1] = line -- "\ No newline at end of file"
        end
    end
    file:close()
    assert(#list > 0, path .. " changes no file")
    return list
end
return sections, inside
