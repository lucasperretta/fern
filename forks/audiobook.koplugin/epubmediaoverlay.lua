--[[--
EPUB Media Overlay Parser -- Detect, parse, and extract timing data from EPUB 3 Media Overlays.
Uses unzip and KOReader's archive reader to extract EPUB parts.
Caches extracted audio to persistent storage (not /tmp, to avoid RAM exhaustion).

@module koplugin.audiobook.epubmediaoverlay
--]]

local logger = require("logger")
local _ = require("audiobook_gettext")

-- Lua patterns: `.` does not match newlines. Storyteller (and many OPF
-- producers) pretty-print SMIL/OPF with line breaks inside elements.
local RE_ANY_LAZY = "([%z\1-\255]-)"

local EpubMediaOverlay = {}

function EpubMediaOverlay:new(o)
    o = o or {}
    setmetatable(o, self)
    self.__index = self
    o._cache_dir = nil
    o._epub_path = nil
    return o
end

-- ---------------------------------------------------------------------------
-- Utility
-- ---------------------------------------------------------------------------

function EpubMediaOverlay:_fileExists(path)
    local f = io.open(path, "r")
    if f then f:close() return true end
    return false
end

function EpubMediaOverlay:_runCommand(cmd)
    local h = io.popen(cmd .. " 2>&1")
    if not h then return nil end
    local out = h:read("*a") or ""
    h:close()
    return out
end

--- Info-ZIP unzip treats [], ?, * as wildcards in archive member names.
-- Storyteller titles often include bracketed series tags, e.g.
-- "Author-[Series-1]Title(1955).html". Without escaping, unzip -p returns
-- nothing even though unzip -l lists the SMIL files (which is why overlay
-- detection passes but timing extraction yields zero entries).
function EpubMediaOverlay:_escapeUnzipMember(path)
    if not path then return path end
    -- Info-ZIP: literal '[' is written as '[[]'. Do not escape ']' — doing so
    -- corrupts the '[[]' token (']' inside it would become '[]]').
    return path:gsub("%[", "[[]")
end

--- Percent-decode %HH sequences in a URI-style path.  OPF hrefs and SMIL
-- srcs are URIs, so re-save tools (Calibre, Readest) write
-- "MediaOverlays/005%20-%20PROLOGUE.smil" while the zip member keeps the
-- literal space; unzip then misses every SMIL and we report "no built-in
-- audiobook" even though detection (unzip -l) still sees them.  Decoding
-- is only ever tried as a FALLBACK: members genuinely named with percent
-- signs keep working because the raw path is always tried first.
function EpubMediaOverlay:_urlDecode(path)
    -- plain find: "%" is one percent.  A "%%" pattern here would search
    -- for two consecutive percent signs and skip every real %20 / %2C.
    if not path or not path:find("%", 1, true) then
        return path
    end
    return (path:gsub("%%(%x%x)", function(hex)
        return string.char(tonumber(hex, 16))
    end))
end

--- Zip member names to try, in order: exactly as written, then
-- percent-decoded.  Call sites validate each candidate AFTER decoding:
-- "%2e%2e%2f" decodes to "../" and must hit the validator, not unzip.
function EpubMediaOverlay:_zipMemberCandidates(path)
    local list = { path }
    local decoded = self:_urlDecode(path)
    if decoded and decoded ~= path then
        list[#list + 1] = decoded
    end
    return list
end

--- Quote an argument for POSIX sh: single quotes make the whole string
-- literal, with the standard '\'' escape for embedded quotes. Never build
-- a shell command with double-quote-and-escape: $(), backticks and friends
-- stay live inside double quotes, and archive member paths come straight
-- from book content.
function EpubMediaOverlay:_quoteShell(arg)
    return "'" .. tostring(arg or ""):gsub("'", "'\\''") .. "'"
end

--- Archive member paths reach shell commands (unzip -p/-o) as arguments.
-- A malicious EPUB could otherwise smuggle shell metacharacters or ".."
-- traversal into the SMIL audio/text src values, and on Kindle KOReader
-- runs as root. Reject anything that is not a plain relative path.
function EpubMediaOverlay:_validateZipMember(path)
    if not path or path == "" then return false end
    if path:sub(1, 1) == "/" then return false end
    -- No control characters at all (covers newlines, $() separators, etc.)
    if path:find("%c") then return false end
    -- No "." or ".." path segments
    for segment in path:gmatch("[^/]+") do
        if segment == "." or segment == ".." then return false end
    end
    return true
end

--- Pretty-printed XML puts newlines inside elements; collapse tag boundaries
-- so legacy `(.-)` patterns still work if RE_ANY_LAZY ever fails on-device.
function EpubMediaOverlay:_compactXml(xml)
    if not xml or xml == "" then return xml end
    return xml:gsub(">%s+<", "><")
end

--- Fingerprint an EPUB so we invalidate extracted audio when the file is
-- replaced in-place (same path, new Storyteller export). Path-only cache
-- keys reused stale MP3/MP4 against fresh SMIL timings — highlights then
-- tracked the new alignment while the old audio played (Readest was fine
-- because it streams from the EPUB directly).
function EpubMediaOverlay:_epubFingerprint(epub_path)
    if not epub_path then return nil end
    -- LuaFileSystem may be unavailable; fall back to shell stat.
    local ok, lfs = pcall(require, "libs/libkoreader-lfs")
    if ok and lfs and lfs.attributes then
        local attr = lfs.attributes(epub_path)
        if attr and attr.size and attr.modification then
            return string.format("%d:%d", attr.size, attr.modification)
        end
    end
    local out = self:_runCommand(string.format(
        'stat -c "%%s:%%Y" %s 2>/dev/null || stat -f "%%z:%%m" %s 2>/dev/null',
        self:_quoteShell(epub_path), self:_quoteShell(epub_path)))
    if out then
        local fp = out:match("(%d+:%d+)")
        if fp then return fp end
    end
    return nil
end

--- Same EPUB? Fingerprints are "size:mtime". FAT/exFAT (the Kobo's book
--- storage) keeps mtimes to 2 s, and a time cached in memory before the
--- write reached the disk can read 1 s off afterwards: a real case wiped a
--- 1 GB audio cache and re-extracted it. Same size, mtime within 2 s.
function EpubMediaOverlay.sameFingerprint(a, b)
    if a == b then return true end
    if type(a) ~= "string" or type(b) ~= "string" then return false end
    local sa, ta = a:match("^(%d+):(%d+)$")
    local sb, tb = b:match("^(%d+):(%d+)$")
    if not (sa and sb) or sa ~= sb then return false end
    return math.abs(tonumber(ta) - tonumber(tb)) <= 2
end

function EpubMediaOverlay:_ensureCacheDir(plugin_dir, epub_path)
    -- Use a hash of the epub path to create a stable cache directory
    local hash = self:_simpleHash(epub_path)
    local cache = plugin_dir .. "/cache/overlays/" .. hash
    os.execute("mkdir -p '" .. cache:gsub("'", "'\\''") .. "'")

    local fp = self:_epubFingerprint(epub_path)
    local meta_path = cache .. "/.epub_fingerprint"
    local cached_fp
    local f = io.open(meta_path, "r")
    if f then
        cached_fp = (f:read("*l") or ""):gsub("%s+$", "")
        f:close()
    end
    if fp and cached_fp and cached_fp ~= "" and not EpubMediaOverlay.sameFingerprint(cached_fp, fp) then
        logger.warn("EpubMediaOverlay: EPUB changed (", cached_fp, "->", fp,
            ") — wiping stale overlay cache", cache)
        os.execute("rm -rf '" .. cache:gsub("'", "'\\''") .. "'")
        os.execute("mkdir -p '" .. cache:gsub("'", "'\\''") .. "'")
    end
    if fp then
        local wf = io.open(meta_path, "w")
        if wf then
            wf:write(fp)
            wf:close()
        end
    end
    -- Rewritten on every open: its mtime is the book's "last used" for
    -- cleanupCaches, and the path tells cleanup when the EPUB is gone.
    local pf = io.open(cache .. "/.epub_path", "w")
    if pf then
        pf:write(epub_path)
        pf:close()
    end
    return cache
end

function EpubMediaOverlay:_simpleHash(str)
    -- DJB2 hash -> hex string.
    -- hash * 33 == (hash << 5) + hash, written arithmetically because
    -- LuaJIT is Lua 5.1: the 5.3 bitwise operators do not parse and a
    -- bare `<<` makes this whole module fail to load ("Failed to load
    -- EPUB Media Overlay parser").  Doubles stay exact here: hash is
    -- kept below 2^32, so hash*33 + byte < 2^38, well under 2^53.
    local hash = 5381
    for i = 1, #str do
        hash = (hash * 33 + str:byte(i)) % 4294967296
    end
    return string.format("%08x", hash)
end

function EpubMediaOverlay:_parseTimeToSeconds(time_str)
    -- SMIL clock values: "hh:mm:ss.ms", "mm:ss.ms", "ss.ms", or timecounts
    -- with a metric suffix: "25.180s", "300ms", "2.5min", "1.5h"
    -- (Storyteller emits the "...s" form for clipBegin/clipEnd).
    if not time_str then return 0 end
    time_str = time_str:gsub("^%s*", ""):gsub("%s*$", "")

    -- Timecount with metric suffix
    local num, suffix = time_str:match("^([%d%.]+)(m?s?i?n?h?)$")
    if num and suffix and suffix ~= "" then
        local n = tonumber(num)
        if n then
            if suffix == "s" then return n end
            if suffix == "ms" then return n / 1000 end
            if suffix == "min" then return n * 60 end
            if suffix == "h" then return n * 3600 end
        end
    end

    -- ss.ms format
    local secs = tonumber(time_str:match("^([%d%.]+)$"))
    if secs then return secs end

    -- mm:ss.ms format
    local mm, ss = time_str:match("^(%d+):([%d%.]+)$")
    if mm and ss then
        return tonumber(mm) * 60 + tonumber(ss)
    end

    -- hh:mm:ss.ms format
    local hh, mm2, ss2 = time_str:match("^(%d+):(%d+):([%d%.]+)$")
    if hh and mm2 and ss2 then
        return tonumber(hh) * 3600 + tonumber(mm2) * 60 + tonumber(ss2)
    end

    logger.warn("EpubMediaOverlay: could not parse time:", time_str)
    return 0
end

-- ---------------------------------------------------------------------------
-- EPUB container / OPF parsing
-- ---------------------------------------------------------------------------

function EpubMediaOverlay:_extractFromZip(epub_path, internal_path)
    -- Extract a single file from the EPUB using unzip.  Paths arrive as
    -- URIs (OPF hrefs, SMIL srcs): try each as written first, then
    -- percent-decoded, so re-saved books (encoded hrefs over literal-space
    -- members) extract while raw-named members keep working.
    local member = self._texts and self:_listedMember(self._archive, internal_path)
    if member and self._texts[member] then return self._texts[member] end
    local last_unsafe
    for _, path in ipairs(self:_zipMemberCandidates(internal_path)) do
        if not self:_validateZipMember(path) then
            last_unsafe = path
        else
            local zip_member = self:_escapeUnzipMember(path)
            local cmd = string.format(
                'unzip -p %s %s',
                self:_quoteShell(epub_path),
                self:_quoteShell(zip_member)
            )
            local out = self:_runCommand(cmd)
            -- _runCommand merges stderr, so a missed member surfaces as
            -- "filename not matched" text instead of a nil return.
            if out and out ~= ""
                and not out:find("filename not matched", 1, true) then
                return out
            end
        end
    end
    if last_unsafe then
        logger.warn("EpubMediaOverlay: refusing unsafe archive member path",
            tostring(last_unsafe))
    end
    return nil
end

--- Read many text files with one unzip instead of one each. It writes them
-- one after the other in the archive's order, so the listed sizes tell them
-- apart. What doesn't fit is left out, and _extractFromZip reads it alone.
-- @param names  every name in the archive, in its order (_listArchive)
-- @param paths  the files wanted, as the book writes them
function EpubMediaOverlay:_readTogether(epub_path, names, paths)
    self._texts = {}
    local wanted = {}
    for _, path in ipairs(paths) do
        local member = self:_listedMember(self._archive, path)
        if member then wanted[member] = true end
    end
    local members, args, length = {}, {}, 0
    local function run()
        if #members == 0 then return end
        local h = io.popen("exec unzip -p " .. self:_quoteShell(epub_path) .. " " .. table.concat(args, " ") .. " 2>/dev/null")
        local texts, whole = {}, h ~= nil
        for _, member in ipairs(members) do
            local text = whole and h:read(self._archive[member])
            -- Every one of them is XML: any other cut is seen here.
            whole = text and #text == self._archive[member]
                and text:find("^[\239\187\191%s]*<") and text:sub(-64):find(">%s*$")
            if not whole then break end
            texts[member] = text
        end
        if whole and not h:read(1) then
            for member, text in pairs(texts) do self._texts[member] = text end
        end
        if h then h:close() end
        members, args, length = {}, {}, 0
    end
    for _, name in ipairs(names) do
        if wanted[name] and self._archive[name] > 0 then
            members[#members + 1] = name
            args[#args + 1] = self:_quoteShell(self:_escapeUnzipMember(name))
            length = length + #args[#args] + 1
            if length > 60000 then run() end -- one argument of sh holds 128 KB
        end
    end
    run()
end

function EpubMediaOverlay:_findOpfPath(epub_path)
    -- Read META-INF/container.xml to find the OPF path
    local container_xml = self:_extractFromZip(epub_path, "META-INF/container.xml")
    if not container_xml or container_xml == "" then
        logger.warn("EpubMediaOverlay: could not read container.xml")
        return nil
    end

    -- Parse container.xml for full-path attribute
    local opf_path = container_xml:match('full%-path%s*=%s*"([^"]+)"')
    if not opf_path then
        -- Try without escaping the hyphen
        opf_path = container_xml:match('full%-path%s*=%s*"([^"]+)"')
    end
    if not opf_path then
        -- Fallback: look for any .opf reference
        opf_path = container_xml:match('href%s*=%s*"([^"]-%.opf)"')
    end

    return opf_path
end

function EpubMediaOverlay:_parseOpfManifest(opf_xml)
    opf_xml = self:_compactXml(opf_xml)
    -- Extract manifest items from OPF.
    -- We need: items with media-overlay attributes, and the smil files they reference.
    local manifest = {}
    local manifest_items = {}

    -- Find the manifest section
    local manifest_block = opf_xml:match("<manifest[^>]*>" .. RE_ANY_LAZY .. "</manifest>")
    if not manifest_block then
        logger.warn("EpubMediaOverlay: no manifest found in OPF")
        return nil
    end

    -- Parse each item in the manifest.
    -- The character class must allow '/' inside the capture: hrefs are
    -- paths ("text/part0007.html", "MediaOverlays/part0007.smil"), and a
    -- class of [^/>] silently dropped every such item, leaving the
    -- overlay map empty ("no media overlays found") on real books.
    for item_str in manifest_block:gmatch("<item([^>]-)/>") do
        local id = item_str:match('id%s*=%s*"([^"]+)"')
        local href = item_str:match('href%s*=%s*"([^"]+)"')
        local media_type = item_str:match('media%-type%s*=%s*"([^"]+)"')
        local media_overlay = item_str:match('media%-overlay%s*=%s*"([^"]+)"')

        if id and href then
            manifest_items[id] = {
                id = id,
                href = href,
                media_type = media_type,
                media_overlay = media_overlay,
            }
        end
    end

    -- Build overlay mapping: content file -> smil file
    for id, item in pairs(manifest_items) do
        if item.media_overlay then
            local overlay_item = manifest_items[item.media_overlay]
            if overlay_item then
                manifest[id] = {
                    content_id = id,
                    content_href = item.href,
                    smil_href = overlay_item.href,
                }
            end
        end
    end

    return manifest, manifest_items
end

-- ---------------------------------------------------------------------------
-- SMIL parsing
-- ---------------------------------------------------------------------------

--- text:match(pattern), begun at the first `word`, the pattern's own start: a
-- plain search gets there much faster than the pattern does.
local function matchFrom(text, word, pattern)
    local at = text:find(word, 1, true)
    return at and text:match(pattern, at)
end

--- matchFrom inside text[from, to] only. A miss may search on to the text's end.
local function matchIn(text, word, pattern, from, to)
    local at = text:find(word, from, true)
    if not at then return nil end
    local _s, last, found = text:find(pattern, at)
    return last and last <= to and found or nil
end

function EpubMediaOverlay:_parseSmil(smil_xml, smil_base_path)
    -- Parse a SMIL file and return timing_data entries.
    -- SMIL structure:
    --   <smil>
    --     <body>
    --       <seq epub:textref="chapter.xhtml">
    --         <par>
    --           <text src="chapter.xhtml#id1"/>
    --           <audio src="audio.mp3" clipBegin="0:00:00.000" clipEnd="0:00:05.234"/>
    --         </par>
    --       </seq>
    --     </body>
    --   </smil>
    local timing_data = {}
    -- smil_base_path is already the SMIL file's directory (the caller
    -- strips the filename); taking another dirname here emptied the base
    -- and broke every relative audio src.
    local audio_base = smil_base_path or ""

    local resolved = {} -- each audio src of this file, as a path in the archive

    -- Find all <par> elements. Plain searches: this runs for every sentence of
    -- the book, and a pattern over a whole <par> is slow on the Kobo.
    -- Each cue is read where it stands: KOReader's LuaJIT hashes only a few bytes
    -- of a string, so the blocks cut out of a book would nearly all share a hash.
    -- From the first cue written another way on, a file is read block by block:
    -- a miss in every cue would search a long file again and again.
    local in_place = true
    local pos = 1
    while true do
        local par = smil_xml:find("<par", pos, true)
        local open_end = par and smil_xml:find(">", par + 4, true)
        local par_end = open_end and smil_xml:find("</par>", open_end + 1, true)
        if not par_end then break end
        local from, to = open_end + 1, par_end - 1
        pos = par_end + 6
        local text_src, audio_src, clip_begin, clip_end
        if in_place then
            text_src = matchIn(smil_xml, "<text", '<text[^>]-src%s*=%s*"([^"]+)"', from, to)
            local tag = text_src and smil_xml:find("<audio", from, true)
            local tag_end = tag and smil_xml:find(">", tag, true)
            if tag_end and tag_end <= to and smil_xml:byte(tag_end - 1) == 47 then -- "/>"
                audio_src = matchIn(smil_xml, "src", 'src%s*=%s*"([^"]+)"', tag, tag_end)
                clip_begin = audio_src and matchIn(smil_xml, "clipBegin", 'clipBegin%s*=%s*"([^"]+)"', tag, tag_end)
                clip_end = clip_begin and matchIn(smil_xml, "clipEnd", 'clipEnd%s*=%s*"([^"]+)"', tag, tag_end)
            end
            in_place = audio_src and clip_begin and clip_end
        end
        local par_block = not in_place and smil_xml:sub(from, to)
        -- Extract text src (match the <text> element specifically; a bare
        -- src= match would also hit <audio src=...>)
        text_src = text_src or matchFrom(par_block, "<text", '<text[^>]-src%s*=%s*"([^"]+)"')
            or par_block:match('src%s*=%s*"([^"]+)"')
        if text_src and text_src:find("<", 1, true) then text_src = self:_compactXml(text_src) end
        -- Extract audio attributes ('/' must stay allowed in the capture:
        -- src paths contain slashes)
        local audio_block = in_place or matchFrom(par_block, "<audio", "<audio([^>]-)/>")
        if not audio_block then
            audio_block = par_block:match("<audio" .. RE_ANY_LAZY .. "</audio>")
        end

        if audio_block then
            audio_src = audio_src or matchFrom(audio_block, "src", 'src%s*=%s*"([^"]+)"')
            clip_begin = clip_begin or matchFrom(audio_block, "clipBegin", 'clipBegin%s*=%s*"([^"]+)"')
            clip_end = clip_end or matchFrom(audio_block, "clipEnd", 'clipEnd%s*=%s*"([^"]+)"')

            if audio_src then
                -- Resolve relative paths
                local resolved_audio = resolved[audio_src]
                if not resolved_audio then
                    resolved_audio = self:_compactXml(audio_src)
                    if audio_src:sub(1, 1) ~= "/" and audio_base ~= "" then
                        resolved_audio = audio_base .. "/" .. resolved_audio
                    end
                    -- Collapse "dir/../" segments: SMIL audio srcs are written
                    -- relative to the SMIL dir ("../Audio/x.mp3"), but zip
                    -- member names ("Audio/x.mp3") contain no dot-dots, so
                    -- unzip would find nothing.
                    local prev
                    repeat
                        prev = resolved_audio
                        resolved_audio = resolved_audio:gsub("[^/]+/%.%./", "", 1)
                    until resolved_audio == prev
                    resolved_audio = resolved_audio:gsub("^%./", "")
                    resolved[audio_src] = resolved_audio
                end

                local start_time = self:_parseTimeToSeconds(clip_begin)
                local end_time = self:_parseTimeToSeconds(clip_end)

                table.insert(timing_data, {
                    text = text_src or "",
                    text_ref = text_src,
                    audio_src = resolved_audio,
                    start_time = start_time,
                    end_time = end_time,
                })
            end
        end
    end

    return timing_data
end

--- Extract sentence texts from a content document.
-- Storyteller (and other overlay producers) wrap each narrated sentence in
-- an element carrying the SMIL fragment id, e.g. <span id="id12-s0">…</span>.
-- Returns a map fragment_id -> plain text, which gives timing entries real
-- sentence text so HighlightManager can find them on screen (it matches by
-- text, not by DOM position).
function EpubMediaOverlay:_extractSentenceTexts(epub_path, html_zip_path)
    local html = self:_extractFromZip(epub_path, html_zip_path)
    if not html or html == "" then return nil end
    -- Stack-based scan so nested <span> (Storyteller wraps text in
    -- <span id=sN><i><span lang=FR>…</span></i></span>) does not truncate
    -- at the first inner </span>.
    local map = {}
    local stack = {} -- { id=string|nil, parts={} }
    local i = 1
    local n = #html
    -- The next opening and closing tag: looked for again only once passed.
    local s, e, attrs = 0, nil, nil
    local cs, ce = 0, nil
    while i <= n do
        if s and s < i then
            s = html:find("<span", i, true)
            e = s and html:find(">", s + 5, true)
            if e then attrs = html:sub(s + 5, e - 1) else s = nil end
        end
        if cs and cs < i then cs, ce = html:find("</span>", i, true) end
        if s and (not cs or s < cs) then
            if s > i and #stack > 0 then
                table.insert(stack[#stack].parts, html:sub(i, s - 1))
            end
            -- Self-closing spans (e.g. <span epub:type="pagebreak" id="pgN"/>,
            -- anchor targets <span id="..."/>) have no matching </span>.
            -- Pushing them as an opening tag would make the NEXT real
            -- </span> -- belonging to the enclosing sentence -- close the
            -- phantom frame instead, corrupting that sentence's text. Same
            -- idiom as _extractSentencePaths below.
            if attrs and attrs:match("/%s*$") then
                i = e + 1
            else
                local id = attrs and attrs:match('id%s*=%s*"([^"]+)"')
                table.insert(stack, { id = id, parts = {} })
                i = e + 1
            end
        elseif cs then
            if cs > i and #stack > 0 then
                table.insert(stack[#stack].parts, html:sub(i, cs - 1))
            end
            local finished = table.remove(stack)
            i = ce + 1
            if finished then
                local body = table.concat(finished.parts)
                -- Pass inner HTML up so parents keep nested text.
                if #stack > 0 then
                    table.insert(stack[#stack].parts, body)
                end
                if finished.id and not map[finished.id] then
                    local txt = body
                    if txt:find("<", 1, true) then txt = txt:gsub("<[^>]->", "") end
                    if txt:find("&", 1, true) then
                        txt = txt:gsub("&amp;", "&"):gsub("&lt;", "<"):gsub("&gt;", ">")
                            :gsub("&quot;", '"'):gsub("&#39;", "'"):gsub("&apos;", "'")
                            :gsub("&nbsp;", " "):gsub("&#160;", " ")
                    end
                    txt = txt:gsub("%s+", " ")
                    if txt:sub(1, 1) == " " then txt = txt:sub(2) end
                    if txt:sub(-1) == " " then txt = txt:sub(1, -2) end
                    if txt ~= "" then map[finished.id] = txt end
                end
            end
        else
            if #stack > 0 and i <= n then
                table.insert(stack[#stack].parts, html:sub(i))
            end
            break
        end
    end
    return map, self:_extractSentencePaths(html)
end

--- Extract the crengine-style element path of every id-bearing element.
-- Internal CRe xpointers address nodes with a child-index path like
-- "body/p[3]/span" (the "[n]" suffix is omitted for a first child).  The
-- same path appears in selection xpointers, so recording it per fragment id
-- lets a selection be resolved by structure, which stays correct when
-- several sentences repeat the same words and text matching cannot tell
-- them apart (issue #64).
-- Returns a map id -> path string.
function EpubMediaOverlay:_extractSentencePaths(html)
    local paths = {}
    -- frames: { step = "p[3]", counters = { [tag] = n }, path = once asked for }.
    -- crengine usually writes a child index for every element
    -- ("body/p[1]/span") but may omit "[1]" for first children;
    -- normalizing both sides keeps the comparison style-blind.
    local stack = {}
    local pos, n = 1, #html
    while pos <= n do
        local lt = html:find("<", pos)
        if not lt then break end
        local is_close = html:sub(lt + 1, lt + 1) == "/"
        local s, e, tag, attrs
        if is_close then
            s, e, tag = html:find("^</([a-zA-Z][%w:]*)", lt)
        else
            s, e, tag, attrs = html:find("^<([a-zA-Z][%w:]*)%s*([^>]*)>", lt)
        end
        if not s then
            pos = lt + 1
        elseif is_close then
            if #stack > 0 then table.remove(stack) end
            pos = e + 1
        else
            tag = tag:lower()
            local self_close = attrs and attrs:match("/%s*$") ~= nil
            local parent = stack[#stack]
            local idx = 1
            if parent then
                parent.counters[tag] = (parent.counters[tag] or 0) + 1
                idx = parent.counters[tag]
            end
            local frame = { step = tag, counters = {} }
            if tag == "body" then
                -- CRe paths start at the document's <body> with no index.
                stack = { frame }
            elseif not self_close then
                if idx > 1 then frame.step = tag .. "[" .. idx .. "]" end
                table.insert(stack, frame)
            end
            local id = attrs and attrs:match('id%s*=%s*"([^"]+)"')
            if id and not self_close and #stack > 0 and frame ~= stack[1]
                and not paths[id] then
                -- Many sentences share a parent: its path is joined once.
                if not parent.path then
                    local steps = {}
                    for j = 1, #stack - 1 do steps[j] = stack[j].step end
                    parent.path = table.concat(steps, "/")
                end
                paths[id] = parent.path .. "/" .. frame.step
            end
            pos = e + 1
        end
    end
    return paths
end

--- A file's path in the EPUB, from the folder of the file that names it,
-- without "./", "../" and doubled slashes. Escaped characters stay: that is
-- how the archive is read.
local function memberPath(folder, href)
    local path = href:sub(1, 1) == "/" and href or folder .. "/" .. href
    local parts = {}
    for part in path:gmatch("[^/]+") do
        if part == ".." then
            table.remove(parts)
        elseif part ~= "." then
            parts[#parts + 1] = part
        end
    end
    return table.concat(parts, "/")
end

--- The one form of a content document's path: the only one that is compared.
local function docPath(folder, href)
    local function plain(path) return EpubMediaOverlay:_urlDecode((path:gsub("&amp;", "&"))) end
    return memberPath(plain(folder), plain(href))
end

--- A timing cache from an earlier build has the paths as the book spells them.
local function toOneForm(cached)
    local forms = {}
    local function form(path)
        forms[path] = forms[path] or type(path) == "string" and docPath("", path) or path
        return forms[path]
    end
    for _, e in ipairs(cached.timing) do e.text_doc = e.text_doc and form(e.text_doc) end
    for _, list in ipairs{cached.spine_hrefs or {}, cached.spine_paths or {}} do
        for i, path in ipairs(list) do list[i] = form(path) end
    end
    local titles = {}
    for path, title in pairs(cached.chapter_titles or {}) do titles[form(path)] = title end
    cached.chapter_titles = titles
end

--- Whether a timing cache can say which chapter file each sentence is in. An
-- earlier build saved no paths: names do, unless two chapter files share one.
local function tellsFilesApart(cached)
    if cached.spine_paths then return true end
    local seen = {}
    for _, name in ipairs(cached.spine_hrefs or {}) do
        if seen[name] then return false end
        seen[name] = true
    end
    return true
end

--- Load chapter titles from the NCX table of contents.
-- Returns a map of content-document basename -> title. A second document of
-- that name in another folder has its title under its path in the EPUB.
function EpubMediaOverlay:_loadChapterTitles(epub_path, opf_xml, opf_base)
    local ncx_href = opf_xml:match('<item[^>]-href="([^"]-)"[^>]-media%-type="application/x%-dtbncx%+xml"')
        or opf_xml:match('<item[^>]-media%-type="application/x%-dtbncx%+xml"[^>]-href="([^"]-)"')
        or "toc.ncx"
    local p = ncx_href
    if p:sub(1, 1) ~= "/" and opf_base ~= "" then
        p = opf_base .. "/" .. p
    end
    local ncx = self:_extractFromZip(epub_path, p)
    if not ncx or ncx == "" then return {} end
    local titles, named = {}, {}
    -- Each navPoint declares its content before any nested navPoints.
    for block in ncx:gmatch("(<navPoint%f[%s>].-<content%s[^>]*>)") do
        local label = block:match("<text>" .. RE_ANY_LAZY .. "</text>")
        local src = block:match('<content%s[^>]-src="([^"#]+)')
        if label and src then
            local path = docPath(p:match("^(.*)/") or "", src)
            local base = path:match("([^/]+)$")
            if base and not titles[base] then
                titles[base], named[base] = label, path
            elseif base and named[base] ~= path and not titles[path] then
                titles[path] = label
            end
        end
    end
    return titles
end

-- ---------------------------------------------------------------------------
-- Audio extraction
-- ---------------------------------------------------------------------------

function EpubMediaOverlay:_extractAudioFile(epub_path, internal_path, cache_dir)
    -- unzip -d preserves directory structure, so the extracted file lives
    -- at cache_dir/internal_path.  Check THAT path first: this function is
    -- called once per SMIL par entry (thousands of times per book, with a
    -- handful of distinct audio files), and the old check against only the
    -- flattened name made every single entry re-extract its multi-MB audio
    -- file from the zip.  Paths arrive as URIs, so each candidate (as
    -- written, then percent-decoded) gets its own cache lookup, validation
    -- and unzip pass.
    for _, path in ipairs(self:_zipMemberCandidates(internal_path)) do
        if not self:_validateZipMember(path) then
            logger.warn("EpubMediaOverlay: refusing unsafe audio path",
                tostring(path))
        else
            local extracted = cache_dir .. "/" .. path
            if self:_fileExists(extracted) then
                return extracted
            end

            local cache_path = cache_dir .. "/" .. path:gsub("/", "_")
            if self:_fileExists(cache_path) then
                return cache_path
            end

            -- Extract the file
            local zip_member = self:_escapeUnzipMember(path)
            local cmd = string.format(
                'unzip -o %s %s -d %s >/dev/null 2>&1',
                self:_quoteShell(epub_path),
                self:_quoteShell(zip_member),
                self:_quoteShell(cache_dir)
            )
            os.execute(cmd)

            -- unzip preserves the directory structure, so the file lands
            -- at cache_dir/<member>; the flat name is the legacy fallback.
            if self:_fileExists(extracted) then
                return extracted
            end
            if self:_fileExists(cache_path) then
                return cache_path
            end
        end
    end

    logger.warn("EpubMediaOverlay: failed to extract", internal_path)
    return nil
end

-- ---------------------------------------------------------------------------
-- Audio files copied one by one
-- ---------------------------------------------------------------------------
-- Reading the book copies no audio: narration starts once its own part is
-- there, and the other parts follow behind it (main.lua, _takePart and
-- _copyPartsBehind). A part gets its name only when it is whole and written
-- to storage. Its size, kept beside the timing, tells a damaged one.
local PARTS_NAME = ".parts.v1"
local PARTS_END = "end" -- the list's last line
local PART_TMP_NAME = ".part.tmp" -- one for all: the next copy writes over it
local COPY_CHUNK = 256 * 1024
local COPY_FLUSH = 1024 * 1024

--- The archive's files and their sizes, as `unzip -l` lists them, and their
-- names in its order.
function EpubMediaOverlay:_listArchive(epub_path)
    local sizes, names = {}, {}
    local h = io.popen("exec unzip -l " .. self:_quoteShell(epub_path) .. " 2>/dev/null")
    if not h then return sizes, names end
    for line in h:lines() do
        local size, name = line:match("^%s*(%d+)%s+%S+%s+%d+:%d+%s+(.+)$")
        -- A name listed twice has no one size.
        if name then
            sizes[name] = sizes[name] == nil and tonumber(size)
            names[#names + 1] = name
        end
    end
    h:close()
    return sizes, names
end

--- The archive's own name and size for a path in the book, or nil when it
-- isn't listed like that, or unzip would read it as a pattern.
function EpubMediaOverlay:_listedMember(sizes, internal_path)
    for _, path in ipairs(self:_zipMemberCandidates(internal_path)) do
        if path:find("[*?\\]") then return nil end
        if sizes[path] and self:_validateZipMember(path) then return path, sizes[path] end
    end
end

--- Where a part goes in the cache. One that isn't listed is copied at once.
function EpubMediaOverlay:_partPath(epub_path, internal_path)
    local member, size = self:_listedMember(self._archive, internal_path)
    if not member then return self:_extractAudioFile(epub_path, internal_path, self._cache_dir) end
    local path = self._cache_dir .. "/" .. member
    self._part_sizes[path] = size
    return path
end

function EpubMediaOverlay:_savePartSizes()
    -- As a part: it gets its name once it is whole and on storage.
    local path = self._cache_dir .. "/" .. PARTS_NAME
    local f = io.open(path .. ".tmp", "wb")
    if not f then return end
    local ok = true
    for part, size in pairs(self._part_sizes) do
        ok = ok and f:write(size, " ", part:sub(#self._cache_dir + 2), "\n")
    end
    ok = ok and f:write(PARTS_END, "\n") and f:flush() and require("ffi/util").fsyncOpenedFile(f, true)
    if f:close() and ok and os.rename(path .. ".tmp", path) then return true end
    os.remove(path .. ".tmp")
end

--- The parts' sizes, or nil without a whole list of them.
-- @return sizes, and true when there is a list that isn't whole
function EpubMediaOverlay:_loadPartSizes()
    local f = io.open(self._cache_dir .. "/" .. PARTS_NAME, "rb")
    if not f then return nil end
    local sizes, whole = {}, false
    for line in f:lines() do
        local size, member = line:match("^(%d+) (.+)$")
        if size then sizes[self._cache_dir .. "/" .. member] = tonumber(size) end
        whole = line == PARTS_END
    end
    f:close()
    return whole and sizes or nil, not whole
end

--- Without a list of sizes (an earlier build's cache, or a list that a power
-- loss cut): ask the archive for them once a part is missing. False when `needed` isn't in it, or no book is being opened.
function EpubMediaOverlay:_sizeEarlierParts(paths, needed)
    if self._part_sizes or not self._epub_path then return false end
    local sizes, folder = self:_listArchive(self._epub_path), self._cache_dir .. "/"
    if not next(sizes) then return false end
    self._part_sizes = {}
    for _, path in ipairs(paths) do
        local member, size
        if path:sub(1, #folder) == folder then member, size = self:_listedMember(sizes, path:sub(#folder + 1)) end
        if member and folder .. member == path then self._part_sizes[path] = size end
    end
    pcall(self._savePartSizes, self)
    return self._part_sizes[needed] ~= nil
end

--- Whether a part is there, whole. One without a known size (an earlier
-- build's cache) only has to be there.
function EpubMediaOverlay:partReady(path)
    local ok, lfs = pcall(require, "libs/libkoreader-lfs")
    if not (ok and lfs and lfs.attributes) then return self:_fileExists(path) end
    local attr = lfs.attributes(path)
    local size = self._part_sizes and self._part_sizes[path]
    return attr ~= nil and attr.mode == "file" and (not size or attr.size == size)
end

local function zipUInt(bytes, start, length)
    local value = 0
    for i = start + length - 1, start, -1 do value = value * 256 + bytes:byte(i) end
    return value
end

-- Bound the directory scan before opening libarchive. Unzip handles large
-- directories, split archives, ZIP64 and archives with comments as before.
local function smallZipDirectory(epub)
    local file = io.open(epub, "rb")
    if not file then return false end
    local offset = file:seek("end", -22)
    local footer = offset and file:read(22)
    file:close()
    if not footer or #footer ~= 22 or footer:sub(1, 8) ~= "PK\005\006\000\000\000\000"
            or footer:sub(21) ~= "\000\000" then return false end
    local entries = zipUInt(footer, 11, 2)
    local size = zipUInt(footer, 13, 4)
    return entries > 0 and entries <= 512 and entries == zipUInt(footer, 9, 2)
        and size <= 128 * 1024 and zipUInt(footer, 17, 4) + size == offset
end

-- Only bypass unzip for one regular member with the exact name and size.
local function openPart(epub, member, size, ffi)
    if not smallZipDirectory(epub) then return end
    local ok, archiver = pcall(require, "ffi/archiver")
    if not ok then return end
    local loaded, lib = pcall(ffi.loadlib, "archive", "13")
    if not loaded then return end
    local reader = archiver.Reader:new()
    if not reader:open(epub) then return end
    local found = false
    for entry in reader:iterate() do
        if reader.index > 512 then
            reader:close()
            return
        end
        if entry.path == member then
            if found or entry.mode ~= "file" or tonumber(entry.size) ~= size then
                reader:close()
                return
            end
            found = true
        end
    end
    if found and not reader.err and reader:seek(member) then
        -- Reader:seek reopens the archive and keeps its cached entry list.
        -- Verify the header actually opened before using that stream.
        local entry = reader.archive_entry
        local name = lib.archive_entry_pathname(entry)
        if name ~= nil and ffi.string(name) == member and lib.archive_entry_size(entry) == size
                and lib.archive_entry_filetype(entry) == lib.AE_IFREG then return reader, lib end
    end
    reader:close()
end

-- Nil leaves the part untouched for unzip to try. Once a read or write fails
-- keep the temporary file unpublished, including a CRC error at EOF.
local function copyPartDirect(epub, member, size, buffer, to, go_on, ffi)
    local reader, lib = openPart(epub, member, size, ffi)
    if not reader then return nil end
    local got, complete = 0, false
    while not go_on or go_on() do
        local count = tonumber(lib.archive_read_data(reader.archive, buffer, COPY_CHUNK))
        if count == 0 then
            complete = got == size
            break
        end
        if count < 0 then
            local err = lib.archive_error_string(reader.archive)
            if got == 0 and err ~= nil and ffi.string(err):find("Unsupported ZIP compression method", 1, true) == 1 then
                complete = nil
            end
            break
        end
        if got + count > size or tonumber(ffi.C.fwrite(buffer, 1, count, to)) ~= count then break end
        got = got + count
    end
    reader:close()
    return complete
end

--- Copy one part out of the EPUB: in a child process (overlayloader.lua), or
-- in Fern's own for a jump to a part that isn't there yet.
-- @param gentle    write in small pieces, for the copy behind the narration
-- @param go_on     asked at every piece; false ends the copy
-- @return true when the part is there, whole
function EpubMediaOverlay:copyPart(path, gentle, go_on)
    local size = self._part_sizes and self._part_sizes[path]
    if not size then return false end
    local ffiutil = require("ffi/util")
    local tmp = self._cache_dir .. "/" .. PART_TMP_NAME
    os.execute("mkdir -p " .. self:_quoteShell(path:match("^(.*)/")))
    os.remove(tmp) -- a copy just ended may still hold the old file
    -- Without room for it, don't fill the storage first: Play tries it again.
    if select(2, ffiutil.df(self._cache_dir)) < size then return false end
    local to = io.open(tmp, "wb")
    if not to then return false end
    -- One buffer for all of it. A Lua string for each piece would pile up: the
    -- child has Fern's whole heap, and the collector falls behind with that.
    local ffi = require("ffi")
    require("ffi/posix_h")
    local buffer = ffi.new("char[?]", COPY_CHUNK)
    local member = path:sub(#self._cache_dir + 2)
    local complete
    if not gentle and size >= 32 * 1024 * 1024 and not member:find("[^%w_.%/-]")
            and self:_validateZipMember(member) then
        complete = copyPartDirect(self._epub_path, member, size, buffer, to, go_on, ffi)
    end
    if complete == nil then
        local from = io.popen("exec unzip -p " .. self:_quoteShell(self._epub_path) .. " "
            .. self:_quoteShell(self:_escapeUnzipMember(member)) .. " 2>/dev/null")
        local got, flushed = 0, 0
        while from and not (go_on and not go_on()) do
            local count = tonumber(ffi.C.fread(buffer, 1, COPY_CHUNK, from))
            if count == 0 or tonumber(ffi.C.fwrite(buffer, 1, count, to)) ~= count then break end
            got = got + count
            if gentle and got - flushed >= COPY_FLUSH then
                ffiutil.fsyncOpenedFile(to)
                flushed = got
            end
        end
        if from then from:close() end
        complete = got == size
    end
    -- On storage before it gets its name: a power loss leaves no part that
    -- only looks whole.
    local whole = complete and to:flush() and ffiutil.fsyncOpenedFile(to, true)
    whole = to:close() and whole and os.rename(tmp, path)
    if not whole then os.remove(tmp) end
    return whole and true or false
end

-- ---------------------------------------------------------------------------
-- Public API
-- ---------------------------------------------------------------------------

function EpubMediaOverlay:loadFromEpub(epub_path, plugin_dir, progress_callback, cache_only)
    if not epub_path or not plugin_dir then
        return nil, "missing path or plugin_dir"
    end

    local function report(phase, current, total, detail)
        if progress_callback then
            pcall(progress_callback, {
                phase = phase,
                current = current,
                total = total,
                detail = detail,
            })
        end
    end

    if cache_only and not self:hasTimingCache(epub_path, plugin_dir) then return nil end
    self._epub_path = epub_path
    self._cache_dir = self:_ensureCacheDir(plugin_dir, epub_path)

    -- Fast path: the parse of this exact EPUB from an earlier session.
    local epub_fp = self:_epubFingerprint(epub_path)
    local cached = self:_loadTimingCache(epub_fp)
    if cached and not cached.one_form then toOneForm(cached) end
    if cached and not tellsFilesApart(cached) then
        logger.warn("EpubMediaOverlay: two chapter files of one name in a cache without paths, reparsing")
        cached = nil
    end
    if cached then
        self._chapter_titles = cached.chapter_titles
        self._spine_hrefs = cached.spine_hrefs or {}
        self._spine_paths = cached.spine_paths -- nil in an older build's cache
        report("done", #cached.timing, 0,
            string.format("%d timing (cached)", #cached.timing))
        logger.warn("EpubMediaOverlay: loaded", #cached.timing,
            "timing entries from cache,", #(cached.audio_paths or {}), "audio files")
        return cached.timing, nil, epub_fp
    end
    if cache_only then return nil end

    -- Step 1: Find OPF path
    local opf_path = self:_findOpfPath(epub_path)
    if not opf_path then
        return nil, "could not find OPF"
    end
    logger.dbg("EpubMediaOverlay: OPF path =", opf_path)

    -- Step 2: Parse OPF manifest
    local opf_xml = self:_extractFromZip(epub_path, opf_path)
    if not opf_xml or opf_xml == "" then
        return nil, "could not read OPF"
    end

    local overlay_manifest, manifest_items = self:_parseOpfManifest(opf_xml)
    if not overlay_manifest or not next(overlay_manifest) then
        return nil, "no media overlays found"
    end

    logger.dbg("EpubMediaOverlay: found", self:_tableCount(overlay_manifest), "overlay entries")

    local all_timing_data = {}
    local opf_base = opf_path:match("^(.*)/") or ""
    self._chapter_titles = self:_loadChapterTitles(epub_path, opf_xml, opf_base)
    -- Spine order: crengine numbers DocFragments in spine order, so this
    -- maps the reader's current position to a content document (used to
    -- start narration from the page the user is on). Also drives SMIL
    -- parse order — string-sorting SMIL hrefs breaks when filenames are
    -- not zero-padded the same way as the spine.
    self._spine_hrefs, self._spine_paths = {}, {}
    local spine_ids = {}
    local spine_block = opf_xml:match("<spine[^>]*>" .. RE_ANY_LAZY .. "</spine>") or ""
    for idref in spine_block:gmatch('<itemref[^>]-idref="([^"]+)"') do
        local it = manifest_items[idref]
        if it and it.href then
            local path = docPath(opf_base, it.href)
            table.insert(self._spine_hrefs, path:match("([^/]+)$") or path)
            table.insert(self._spine_paths, path)
            table.insert(spine_ids, idref)
        end
    end

    -- Step 3: Parse SMIL files in spine order (fallback: SMIL href sort).
    local ordered_overlays = {}
    local seen = {}
    for _, id in ipairs(spine_ids) do
        local info = overlay_manifest[id]
        if info and not seen[info] then
            table.insert(ordered_overlays, info)
            seen[info] = true
        end
    end
    for _, info in pairs(overlay_manifest) do
        if not seen[info] then
            table.insert(ordered_overlays, info)
        end
    end
    if #ordered_overlays > 1 and #self._spine_hrefs == 0 then
        table.sort(ordered_overlays, function(a, b)
            return (a.smil_href or "") < (b.smil_href or "")
        end)
    end

    local names, texts = nil, {}
    self._archive, names = self:_listArchive(epub_path)
    self._part_sizes = {}
    for _, info in ipairs(ordered_overlays) do
        texts[#texts + 1] = memberPath(opf_base, info.smil_href or "")
        texts[#texts + 1] = memberPath(opf_base, info.content_href)
    end
    self:_readTogether(epub_path, names, texts)

    local html_text_cache = {}
    local audio_path_cache = {}
    local total_smils = #ordered_overlays

    for smil_idx, overlay_info in ipairs(ordered_overlays) do
        report("smil", smil_idx, total_smils, overlay_info.smil_href)
        local smil_href = overlay_info.smil_href
        if not smil_href then goto continue end

        -- Resolve SMIL path relative to OPF
        local smil_path = smil_href
        if smil_href:sub(1, 1) ~= "/" and opf_base ~= "" then
            smil_path = opf_base .. "/" .. smil_href
        end

        local smil_xml = self:_extractFromZip(epub_path, smil_path)
        if not smil_xml or smil_xml == "" then
            logger.warn("EpubMediaOverlay: could not read SMIL", smil_path)
            goto continue
        end

        local smil_base = smil_path:match("^(.*)/") or ""
        local timing_data = self:_parseSmil(smil_xml, smil_base)
        local doc_paths = {} -- each chapter file this one names, in its one form

        -- Resolve audio paths once per distinct audio_src (Storyteller books
        -- reference the same MP4 from thousands of <par> entries).
        for _, entry in ipairs(timing_data) do
            if entry.audio_src then
                local ap = audio_path_cache[entry.audio_src]
                if not ap then
                    ap = self:_partPath(epub_path, entry.audio_src)
                    audio_path_cache[entry.audio_src] = ap or false
                elseif ap == false then
                    ap = nil
                end
                if ap then
                    entry.audio_path = ap
                end
            end
            -- "../text/part0007.html#id12-s0" -> content doc + fragment id,
            -- then real sentence text from the doc's sentence spans.
            local tref = entry.text_ref or ""
            local doc_part, frag = tref:match("^([^#]+)#(.+)$")
            if doc_part and frag then
                local doc_path = doc_paths[doc_part]
                if not doc_path then
                    doc_path = docPath(smil_base, doc_part)
                    doc_paths[doc_part] = doc_path
                end
                entry.fragment_id = frag
                entry.text_doc = doc_path
                local cached = html_text_cache[doc_path]
                if cached == nil then
                    local tmap, pmap = self:_extractSentenceTexts(epub_path, memberPath(smil_base, doc_part))
                    cached = { text = tmap or false, paths = pmap }
                    html_text_cache[doc_path] = cached
                end
                local txt = cached.text and cached.text[frag]
                if txt then entry.text = txt end
                if cached.paths then
                    entry.elem_path = cached.paths[frag]
                end
            end
            table.insert(all_timing_data, entry)
        end

        ::continue::
    end

    self._texts = nil
    if #all_timing_data == 0 then
        return nil, "no timing data extracted"
    end

    -- NOTE: entries are deliberately NOT globally sorted by start_time:
    -- clip times restart at zero for every audio file, so a global sort
    -- interleaves chapters.  Order here is narrative (SMIL) order; the
    -- caller groups by audio file and each group is internally monotonic.

    local unique_audio = 0
    for _ in pairs(audio_path_cache) do unique_audio = unique_audio + 1 end
    report("done", #all_timing_data, total_smils,
        string.format("%d timing, %d audio", #all_timing_data, unique_audio))

    logger.warn("EpubMediaOverlay: loaded", #all_timing_data, "timing entries,",
        unique_audio, "audio files")
    local listed, sizes = pcall(self._savePartSizes, self)
    local ok, saved = pcall(self._saveTimingCache, self, epub_fp, all_timing_data)
    -- Without the sizes the timing can't be read back: its audio is missing.
    self._timing_saved = listed and sizes and ok and saved
    return all_timing_data, nil, epub_fp
end

-- ---------------------------------------------------------------------------
-- Parsed timing cache
-- ---------------------------------------------------------------------------
-- Parsing a long book's overlays pattern-matches every sentence of every
-- content document, on every first play after KOReader starts. The result
-- only depends on the EPUB, so it is stored next to the extracted
-- audio. That directory is already wiped when the EPUB's size or mtime
-- changes (_ensureCacheDir), so a stale file cannot outlive its book.
-- Bump TIMING_CACHE_VERSION whenever the parse output changes shape.
local TIMING_CACHE_VERSION = 2
local TIMING_CACHE_NAME = ".timing.v" .. TIMING_CACHE_VERSION .. ".bin"

local function stringBuffer()
    local ok, buf = pcall(require, "string.buffer")
    return ok and buf or nil
end

--- Load the cached parse for this EPUB, or nil.
function EpubMediaOverlay:_loadTimingCache(epub_fp)
    local sb = stringBuffer()
    if not (sb and self._cache_dir and epub_fp) then return nil end
    local f = io.open(self._cache_dir .. "/" .. TIMING_CACHE_NAME, "rb")
    if not f then return nil end
    local blob = f:read("*a")
    f:close()
    local ok, c = pcall(sb.decode, blob)
    if not ok or type(c) ~= "table" or c.version ~= TIMING_CACHE_VERSION
            or not EpubMediaOverlay.sameFingerprint(c.epub_fp, epub_fp)
            or type(c.timing) ~= "table" or #c.timing == 0 then
        logger.warn("EpubMediaOverlay: timing cache unusable, reparsing")
        return nil
    end
    -- The audio files live in the same directory. One with a known size is
    -- copied when narration needs it; if any other went missing, reparse
    -- rather than play a hole.
    local cut
    self._part_sizes, cut = self:_loadPartSizes()
    if cut then self:_sizeEarlierParts(c.audio_paths or {}) end
    local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
    if ok_lfs and lfs and lfs.attributes then
        for _, p in ipairs(c.audio_paths or {}) do
            if not (self._part_sizes and self._part_sizes[p]) and lfs.attributes(p, "mode") ~= "file"
                    and not self:_sizeEarlierParts(c.audio_paths, p) then
                logger.warn("EpubMediaOverlay: cached audio missing", p, "; reparsing")
                return nil
            end
        end
    end
    return c
end

--- Store the parse result for this EPUB. Failures only cost the speed-up.
-- @return true when the whole file is there
function EpubMediaOverlay:_saveTimingCache(epub_fp, timing)
    local sb = stringBuffer()
    if not (sb and self._cache_dir and epub_fp) then return end
    local seen, audio_paths = {}, {}
    for _, e in ipairs(timing) do
        if e.audio_path and not seen[e.audio_path] then
            seen[e.audio_path] = true
            table.insert(audio_paths, e.audio_path)
        end
    end
    local ok, blob = pcall(sb.encode, {
        version = TIMING_CACHE_VERSION,
        epub_fp = epub_fp,
        timing = timing,
        chapter_titles = self._chapter_titles,
        spine_hrefs = self._spine_hrefs,
        spine_paths = self._spine_paths,
        one_form = true, -- the paths, see docPath
        audio_paths = audio_paths,
    })
    if not ok then
        logger.warn("EpubMediaOverlay: timing cache encode failed:", blob)
        return
    end
    -- Write then rename, so an interrupted write never leaves a torn file.
    local path = self._cache_dir .. "/" .. TIMING_CACHE_NAME
    local f = io.open(path .. ".tmp", "wb")
    if not f then return end
    local written = f:write(blob)
    if not (f:close() and written and os.rename(path .. ".tmp", path)) then
        os.remove(path .. ".tmp")
        return
    end
    logger.warn("EpubMediaOverlay: saved timing cache,", #blob, "bytes")
    return true
end

--- True when this exact EPUB already has a stored parse, so loadFromEpub
--- takes the fast path. Read-only: no directories are made or wiped.
function EpubMediaOverlay:hasTimingCache(epub_path, plugin_dir)
    if not (epub_path and plugin_dir and stringBuffer()) then return false end
    local cache = plugin_dir .. "/cache/overlays/" .. self:_simpleHash(epub_path)
    local f = io.open(cache .. "/.epub_fingerprint", "r")
    if not f then return false end
    local cached_fp = (f:read("*l") or ""):gsub("%s+$", "")
    f:close()
    local fp = self:_epubFingerprint(epub_path)
    if not fp or not EpubMediaOverlay.sameFingerprint(cached_fp, fp) then return false end
    return self:_fileExists(cache .. "/" .. TIMING_CACHE_NAME)
end

--- Remaining narration at a saved listening position, using the timing cache.
-- This lookup neither extracts audio nor updates the cache's last-used date.
function EpubMediaOverlay:cachedSecondsLeft(epub_path, plugin_dir, audio_path, position)
    if not (epub_path and plugin_dir and type(audio_path) == "string"
            and type(position) == "number" and position >= 0 and position < math.huge) then return end
    local fp = self:_epubFingerprint(epub_path)
    if not fp then return end
    local reader = self:new()
    reader._cache_dir = plugin_dir .. "/cache/overlays/" .. reader:_simpleHash(epub_path)
    local cache = reader:_loadTimingCache(fp)
    if not cache then return end

    -- Playback groups cues by file and plays files in first-appearance order.
    local files, ends = {}, {}
    for _, cue in ipairs(cache.timing) do
        if type(cue) ~= "table" then return end
        local path, ending = cue.audio_path, cue.end_time
        if type(path) ~= "string" or type(ending) ~= "number" or not (ending > 0 and ending < math.huge) then
            return
        end
        if not ends[path] then files[#files + 1] = path end
        ends[path] = math.max(ends[path] or 0, ending)
    end
    if not ends[audio_path] or position > ends[audio_path] then return end
    local pending, seconds = false, -position
    for _, path in ipairs(files) do
        pending = pending or path == audio_path
        if pending then seconds = seconds + ends[path] end
    end
    if seconds > 0 then return seconds end
end

function EpubMediaOverlay:getCacheDir()
    return self._cache_dir
end

-- ---------------------------------------------------------------------------
-- Self-cleaning cache
-- ---------------------------------------------------------------------------
-- Each book's overlay cache holds its extracted audio (~250 MB for a long
-- audiobook) plus the parsed timing. Rules, in order:
--   1. the EPUB recorded in .epub_path no longer exists -> delete;
--   2. not opened for max_age_days -> delete;
--   3. while the caches together exceed max_total_mb, or the card has
--      less than min_free_mb free, delete the least recently opened.
-- The book in keep_path is never deleted. "Last opened" is the mtime of
-- .epub_fingerprint, which _ensureCacheDir rewrites on every open. A
-- deleted book is simply extracted again the next time it is opened.

local function dirSizeBytes(lfs, dir)
    local total = 0
    for name in lfs.dir(dir) do
        if name ~= "." and name ~= ".." then
            local p = dir .. "/" .. name
            local a = lfs.attributes(p)
            if a and a.mode == "directory" then
                total = total + dirSizeBytes(lfs, p)
            elseif a and a.size then
                total = total + a.size
            end
        end
    end
    return total
end

local function freeMb(path)
    local h = io.popen("df -k '" .. path:gsub("'", "'\\''") .. "' 2>/dev/null | tail -1")
    if not h then return nil end
    local line = h:read("*l") or ""
    h:close()
    -- Filesystem 1K-blocks Used Available Use% Mounted
    local avail = line:match("^%S+%s+%d+%s+%d+%s+(%d+)")
    return avail and math.floor(tonumber(avail) / 1024) or nil
end

--- Delete overlay caches by the rules above. Returns a summary table.
-- @tparam string plugin_dir
-- @tparam table opts max_age_days (60), max_total_mb (2048),
--   min_free_mb (1024), keep_path (EPUB currently open), dry_run
function EpubMediaOverlay.cleanupCaches(plugin_dir, opts)
    opts = opts or {}
    local max_age_s = (tonumber(opts.max_age_days) or 60) * 86400
    local max_total = (tonumber(opts.max_total_mb) or 2048) * 1024 * 1024
    local min_free_mb = tonumber(opts.min_free_mb) or 1024
    local keep_hash = opts.keep_path and EpubMediaOverlay:_simpleHash(opts.keep_path)
    local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
    if not ok_lfs or not lfs then return { error = "no lfs" } end
    local root = plugin_dir .. "/cache/overlays"
    if lfs.attributes(root, "mode") ~= "directory" then return { books = 0 } end

    local now = os.time()
    local books = {}
    for name in lfs.dir(root) do
        local dir = root .. "/" .. name
        if name ~= "." and name ~= ".." and lfs.attributes(dir, "mode") == "directory" then
            local fp_attr = lfs.attributes(dir .. "/.epub_fingerprint")
            local dir_attr = lfs.attributes(dir)
            local epub_path
            local f = io.open(dir .. "/.epub_path", "r")
            if f then
                epub_path = f:read("*l")
                f:close()
            end
            table.insert(books, {
                hash = name, dir = dir, epub_path = epub_path,
                used = (fp_attr and fp_attr.modification)
                    or (dir_attr and dir_attr.modification) or now,
                size = dirSizeBytes(lfs, dir),
            })
        end
    end

    local summary = { books = #books, deleted = {}, freed_mb = 0 }
    local function delete(b, why)
        if b.hash == keep_hash or b.deleted then return false end
        if not opts.dry_run then
            os.execute("rm -rf '" .. b.dir:gsub("'", "'\\''") .. "'")
            -- Only count what actually went away; a read-only card or a
            -- failed rm must not inflate the freed figure.
            if lfs.attributes(b.dir, "mode") == "directory" then
                logger.warn("EpubMediaOverlay: cache cleanup: could not remove", b.dir)
                return false
            end
        end
        b.deleted = true
        logger.warn("EpubMediaOverlay: cache cleanup:", why, b.hash,
            b.epub_path or "(path unknown)", math.floor(b.size / 1048576), "MB")
        table.insert(summary.deleted, { hash = b.hash, why = why, path = b.epub_path })
        summary.freed_mb = summary.freed_mb + math.floor(b.size / 1048576)
        return true
    end

    for _, b in ipairs(books) do
        if b.epub_path and lfs.attributes(b.epub_path, "mode") ~= "file" then
            delete(b, "EPUB gone")
        elseif now - b.used > max_age_s then
            delete(b, "unused for " .. math.floor((now - b.used) / 86400) .. " days")
        end
    end

    -- Least recently opened first.
    table.sort(books, function(a, b) return a.used < b.used end)
    local total = 0
    for _, b in ipairs(books) do
        if not b.deleted then total = total + b.size end
    end
    local free = freeMb(plugin_dir)
    for _, b in ipairs(books) do
        local over = total > max_total
        local low = free and free < min_free_mb
        if not (over or low) then break end
        if not b.deleted and b.hash ~= keep_hash then
            if delete(b, over and "over the size cap" or "card low on space") then
                total = total - b.size
                if free then free = free + math.floor(b.size / 1048576) end
            end
        end
    end
    summary.total_mb = math.floor(total / 1048576)
    logger.warn("EpubMediaOverlay: cache cleanup: kept", summary.books - #summary.deleted,
        "book(s),", summary.total_mb, "MB; freed", summary.freed_mb, "MB")
    return summary
end

--- Sum the overlay caches for the menu: total bytes and book count.
function EpubMediaOverlay.cacheUsage(plugin_dir)
    local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
    if not ok_lfs or not lfs then return nil end
    local root = plugin_dir .. "/cache/overlays"
    if lfs.attributes(root, "mode") ~= "directory" then
        return { bytes = 0, books = 0 }
    end
    local bytes, books = 0, 0
    for name in lfs.dir(root) do
        if name ~= "." and name ~= ".." then
            local dir = root .. "/" .. name
            if lfs.attributes(dir, "mode") == "directory" then
                books = books + 1
                bytes = bytes + dirSizeBytes(lfs, dir)
            end
        end
    end
    return { bytes = bytes, books = books }
end

function EpubMediaOverlay:_tableCount(t)
    local count = 0
    for _ in pairs(t) do count = count + 1 end
    return count
end

return EpubMediaOverlay
