local utf8proc = require("ffi/utf8proc")
local util = require("util")
local Model = {}

local audio_extensions = { m4b = true, m4a = true, mp3 = true, ogg = true, opus = true, flac = true, wav = true }

local function fold(text)
    if type(text) ~= "string" then return "" end
    return utf8proc.lowercase(util.fixUtf8(text, "?")):gsub("[%p%c]", " "):gsub("%s+", " "):match("^%s*(.-)%s*$")
end

local function asset(book, format)
    local entry = book[format]
    if type(entry) == "table" and not entry.missing
            and type(entry.fileSize) == "number" and entry.fileSize > 0 then
        return entry
    end
end

local function names(values)
    local result = {}
    for _, value in ipairs(type(values) == "table" and values or {}) do
        if type(value) == "table" and type(value.name) == "string" then
            result[#result + 1] = value.name
        end
    end
    return table.concat(result, ", ")
end

function Model.normalize(entries, allow_audio)
    local result, seen = {}, {}
    for _, entry in ipairs(entries) do
        if type(entry) == "table" and type(entry.uuid) == "string" and entry.uuid:match("^[%x%-]+$")
                and #entry.uuid == 36 and type(entry.title) == "string" and not seen[entry.uuid] then
            local chosen, format, extension = asset(entry, "readaloud"), "readaloud", "epub"
            if not chosen or chosen.status ~= "ALIGNED" then
                chosen, format = asset(entry, "ebook"), "ebook"
            end
            if not chosen and allow_audio then
                local audio = asset(entry, "audiobook")
                local ext = audio and type(audio.filepath) == "string" and audio.filepath:lower():match("%.([%a%d]+)$")
                if ext and audio_extensions[ext] then chosen, format, extension = audio, "audiobook", ext end
            end
            if chosen then
                local cover = chosen.cover
                local hash = type(cover) == "table" and cover.sha256
                if type(hash) ~= "string" or #hash ~= 64 or not hash:match("^%x+$") then hash = nil end
                result[#result + 1] = {
                    uuid = entry.uuid,
                    title = entry.title,
                    author = names(entry.authors),
                    series = names(entry.series),
                    series_index = type(entry.series) == "table" and type(entry.series[1]) == "table"
                        and tonumber(entry.series[1].position) or nil,
                    added_at = type(entry.createdAt) == "string" and entry.createdAt or "",
                    format = format,
                    extension = extension,
                    file_size = chosen.fileSize,
                    cover_hash = hash and hash:lower(),
                    -- A local ebook may already exist when the selected server edition is a read-aloud.
                    ebook_size = asset(entry, "ebook") and entry.ebook.fileSize,
                    readaloud_size = asset(entry, "readaloud") and entry.readaloud.status == "ALIGNED"
                        and entry.readaloud.fileSize or nil,
                }
                seen[entry.uuid] = true
            end
        end
    end
    table.sort(result, function(a, b)
        local x, y = fold(a.title), fold(b.title)
        if x ~= y then return x < y end
        return a.uuid < b.uuid
    end)
    return result
end

function Model.matchText(query, ...)
    local needle = fold(query)
    if needle == "" then return true end
    local values = {}
    for i = 1, select("#", ...) do values[i] = fold(select(i, ...)) end
    local haystack = table.concat(values, " ")
    for token in needle:gmatch("%S+") do
        if not haystack:find(token, 1, true) then return false end
    end
    return true
end

-- Only strong matches, or an unambiguous title + exact Storyteller asset length.
-- A plain title alone cannot hide a distinct edition or another author's book.
function Model.matchLocal(entries, candidates, read_local)
    local by_title, matched = {}, {}
    for _, book in ipairs(candidates) do
        local key = fold(book.title)
        by_title[key] = by_title[key] or {}
        table.insert(by_title[key], book)
    end
    for _, item in ipairs(entries) do
        if item.is_file and item.attr then
            local uuid, title, author = read_local(item)
            if uuid then
                matched[uuid] = item.path
                item.storyteller_uuid = uuid
            end
            if not uuid then
                local candidates_for_title = by_title[fold(title)]
                    or by_title[fold(item.text:gsub("%.[^.]+$", ""))]
                local match, count = nil, 0
                for _, book in ipairs(candidates_for_title or {}) do
                    local size = item.attr.size
                    if (size == book.file_size or size == book.readaloud_size or size == book.ebook_size)
                            and (not author or author == "" or book.author == "" or Model.matchText(author, book.author)) then
                        match, count = book, count + 1
                    end
                end
                if count == 1 then
                    matched[match.uuid] = item.path
                    item.storyteller_uuid = match.uuid
                end
            end
        end
    end
    return matched
end

-- Sort each group independently so a sort never puts cloud books above local books.
function Model.sort(items, mode, is_downloaded)
    if mode == "last_read" then
        if not is_downloaded then return end
        for index, item in ipairs(items) do item.storyteller_sort.order = index end
        table.sort(items, function(a, b)
            local left, right = a.storyteller_sort, b.storyteller_sort
            if left.last_read ~= right.last_read then return left.last_read > right.last_read end
            return left.order < right.order
        end)
        return
    end
    for _, item in ipairs(items) do
        local fields = item.storyteller_sort
        fields.title_key = fold(fields.title)
        fields.author_key = fold(fields.author)
        fields.series_key = fold(fields.series)
    end
    table.sort(items, function(a, b)
        local left, right = a.storyteller_sort, b.storyteller_sort
        if mode == "recently_added" and left.added_at ~= right.added_at then
            return left.added_at > right.added_at
        end
        if mode == "author" and left.author_key ~= right.author_key then
            return right.author_key == "" or (left.author_key ~= "" and left.author_key < right.author_key)
        end
        if mode == "series" then
            if left.series_key ~= right.series_key then
                return right.series_key == "" or (left.series_key ~= "" and left.series_key < right.series_key)
            end
            local left_index, right_index = left.series_index or math.huge, right.series_index or math.huge
            if left_index ~= right_index then return left_index < right_index end
        end
        if left.title_key ~= right.title_key then
            if mode == "title_desc" then return left.title_key > right.title_key end
            return left.title_key < right.title_key
        end
        return a.path < b.path
    end)
end

function Model.filename(title)
    local cleaned = title:gsub('[%z\1-\31<>:"/\\|?*]', " "):gsub("%s+", " "):match("^%s*(.-)[%.%s]*$")
    if not cleaned or cleaned == "" or cleaned == "." or cleaned == ".." then return "Storyteller book" end
    -- FAT's file-name limit is in UTF-16 units, but limiting UTF-8 bytes is safer.
    if #cleaned > 160 then
        local limit = 161
        while limit > 1 and cleaned:byte(limit) >= 128 and cleaned:byte(limit) < 192 do limit = limit - 1 end
        cleaned = cleaned:sub(1, limit - 1):gsub("[%.%s]+$", "")
    end
    return cleaned
end

return Model
