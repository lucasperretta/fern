-- Plugin and stock files with Fern's source patches applied, as the release builds them.
--   local folder = T.use("build")(set, files [, last])
-- set:   "storyteller-sync"  Storyteller Sync, from the pinned plugin source in STORYTELLERSYNC_SRC (else
--                            the one tests/setup-host.sh fetched). Always built whole: a source with other
--                            files than the pinned ones, or a list without one of its patches, stops the test
--        "koreader"          stock KOReader files, named from the KOReader folder
-- files: the ones wanted; left out (storyteller-sync only): all of it
-- last:  stop after this patch, for a test about one step; left out: what ships
-- Returns a folder that holds the files under the same names. A patch that does not apply exactly stops
-- the test with its name: hunks that fail, need another context or fit at another line than in the pinned
-- source, a patch that is in the source already, a file to change that is missing, a file to create that
-- is there, more or fewer hunks than offsets on record.
return function(T)
    local sections, inside = dofile(T.repo .. "/tests/support/patch-file.lua")
    local SETS = dofile(T.repo .. "/tests/support/patch-sets.lua")(T)
    local quote, run, open = T.quote, T.run, io.open

    local function exists(path)
        local file = open(path)
        if file then file:close() end
        return file ~= nil
    end

    -- Every offset on record belongs to a hunk: one left over says that the patch lost a hunk.
    local function recorded(patch)
        for file, list in pairs(patch.offsets or {}) do
            local hunks = 0
            for _, section in ipairs(patch.sections) do if section.name == file then hunks = hunks + section.hunks end end
            if hunks ~= #list then
                error(("%s.patch has %d hunks for %s, and patch-sets.lua has offsets for %d"):format(patch.name, hunks, file, #list))
            end
        end
    end
    -- What patch says of each hunk: nothing when all fit where the set says, else what is wrong with one.
    local function misfit(report, patch)
        local said = {}
        for line in io.lines(report) do
            local number, rest = line:match("^Hunk #(%d+) succeeded at %d+(.*)")
            if number then said[#said + 1] = { tonumber(number), rest == "." and 0 or tonumber(rest:match("^ %(offset (%-?%d+) lines?%)%.$")) } end
        end
        local at = 0
        for _, section in ipairs(patch.sections) do
            local expected = patch.offsets and patch.offsets[section.name] or {}
            for number = 1, section.hunks do
                at = at + 1
                local found = said[at] or {}
                if found[1] ~= number then return ("%s, hunk %d: patch says nothing about it"):format(section.name, number) end
                if found[2] ~= (expected[number] or 0) then
                    return ("%s, hunk %d is %s lines off, not %d"):format(section.name, number, tostring(found[2]), expected[number] or 0)
                end
            end
        end
        if #said > at then return ("patch says something about %d hunks, not %d"):format(#said, at) end
    end

    -- The pinned source of a set, in the folder: the copies are what is compared, so nothing can change after it.
    local function copyPinned(set, name, folder)
        local source, list, names = set.base(), {}, {}
        for file in pairs(set.source) do list[#list + 1] = file end
        table.sort(list)
        for number, file in ipairs(list) do names[number] = quote("./" .. file) end
        local report = T.folder() .. "/sums"
        local all = table.concat(names, " ")
        run(("{ (cd %s && cp %s %s/); cd %s && if command -v sha256sum; then sha256sum %s; else shasum -a 256 %s; fi; } >%s 2>/dev/null")
            :format(quote(source), all, quote(folder), quote(folder), all, all, quote(report)))
        local found = {}
        for line in io.lines(report) do
            local sum, file = line:match("^(%x+)%s+%*?%./(.+)$")
            if sum then found[file] = sum end
        end
        for _, file in ipairs(list) do
            if found[file] ~= set.source[file] then
                error(("%s is not the pinned source of the set %s: %s is %s. Run tests/setup-host.sh"):format(source, name, file, found[file] and "another one" or "missing"), 0)
            end
        end
    end
    -- Every patch in patches/ that belongs to the set is in its list.
    local function complete(set, name)
        local listed, pipe = {}, io.popen(("cd %s && ls"):format(quote(T.repo .. "/patches")))
        for _, patch in ipairs(set.patches) do listed[patch] = true end
        for file in pipe:lines() do
            local patch = file:match("^(.*)%.patch$")
            if patch and patch:sub(1, #set.all) == set.all and not listed[patch] then
                error(("patches/%s belongs to the set %s and is not in its list in patch-sets.lua"):format(file, name), 0)
            end
        end
        pipe:close()
    end

    local build
    local function buildWhole(name, files, last)
        local whole, folder, command = build(name, nil, last), T.folder(), {}
        for _, file in ipairs(files) do
            assert(exists(whole .. "/" .. inside(file)), "the set " .. name .. " has no " .. file)
            command[#command + 1] = ("mkdir -p %s && cp %s %s"):format(quote(folder .. "/" .. (file:match("^(.*)/") or "")),
                quote(whole .. "/" .. file), quote(folder .. "/" .. file))
        end
        assert(run(table.concat(command, " && ")))
        return folder
    end
    function build(name, files, last)
        if files and SETS[name] and SETS[name].source then return buildWhole(name, files, last) end
        local set, folder, scratch = assert(SETS[name], "no such patch set: " .. name), T.folder(), T.folder()
        local wanted, created, stopped = {}, {}, last == nil
        for _, file in ipairs(files or {}) do wanted[inside(file)] = true end
        assert(files or set.source, "name the files wanted from the set " .. name)
        if set.all then complete(set, name) end
        if set.source then copyPinned(set, name, folder) end
        local patches = {}
        local given, source = pcall(set.base) -- not given: fine as long as the patches create all that is wanted
        for _, patch in ipairs(set.patches) do
            patches[#patches + 1] = { name = patch, sections = sections(T.repo .. "/patches/" .. patch .. ".patch"),
                offsets = set.offsets and set.offsets[patch] }
            recorded(patches[#patches])
            for _, section in ipairs(patches[#patches].sections) do
                if section.created then
                    created[section.name] = true
                    if given and exists(source .. "/" .. section.name) then
                        error(("%s.patch creates %s, and the source has it already"):format(patch, section.name))
                    end
                end
            end
            if patch == last then stopped = true; break end
        end
        assert(stopped, "no patch " .. tostring(last) .. " in the set " .. name)
        local command = { "cd " .. quote(folder) } -- one shell for all of it
        for _, file in ipairs(files or {}) do
            command[#command + 1] = "mkdir -p " .. quote("./" .. (file:match("^(.*)/") or ""))
            if not created[file] then
                local path = set.base() .. "/" .. file
                assert(exists(path), "the set " .. name .. " has no " .. file)
                command[#command + 1] = ("cp %s %s"):format(quote(path), quote(file))
            end
        end
        -- As the release applies them (-N: never in reverse), and without fuzz. The files are looked up first
        -- and there is no input: patch has nothing to ask. --verbose, so that it tells where each hunk fits, comes
        -- first: after -N, macOS's patch forgets the -N.
        for number, patch in ipairs(patches) do
            local parts, checks, used = {}, {}, {}
            for _, section in ipairs(patch.sections) do
                if not files or wanted[section.name] then
                    used[#used + 1] = section
                    parts[#parts + 1] = table.concat(section, "\n") .. "\n"
                    checks[#checks + 1] = (section.created and "[ ! -e %s ]" or "[ -f %s ]"):format(quote(section.name))
                end
            end
            patch.sections = used
            if #parts > 0 then
                local path = ("%s/%d-%s"):format(scratch, number, patch.name)
                patch.report = path .. ".report"
                local input = assert(open(path, "wb")); input:write(table.concat(parts)); input:close()
                command[#command + 1] = ("{ { %s && LC_ALL=C patch --verbose -p1 -N -F0 -i %s </dev/null >%s 2>&1 && [ -z \"$(find . -name '*.rej')\" ]; } || { cat %s >&2; exit %d; }; }")
                    :format(table.concat(checks, " && "), quote(path), quote(patch.report), quote(patch.report), 100 + number)
            end
        end
        command[#command + 1] = "find . -name '*.orig' -exec rm -f {} +"
        local built, status = run(table.concat(command, " && "))
        for number, patch in ipairs(patches) do -- the first that does not fit is the one to name
            local wrong
            if patch.report and not exists(patch.report) then wrong = "a file it changes is missing, or one it creates is there"
            elseif number == status - 100 then wrong = "patch says why on standard error"
            elseif patch.report then wrong = misfit(patch.report, patch)
            end
            if wrong then error(("%s.patch does not apply cleanly in the set %s: %s"):format(patch.name, name, wrong)) end
        end
        assert(built, "could not build the set " .. name)
        for file in pairs(wanted) do assert(exists(folder .. "/" .. file), "the set " .. name .. " did not build " .. file) end
        return folder
    end
    return setmetatable({ sets = SETS }, { __call = function(_, ...) return build(...) end }) -- sets: for the library's test
end
