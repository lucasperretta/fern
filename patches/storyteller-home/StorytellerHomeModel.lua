local utf8proc = require("ffi/utf8proc")
local util = require("util")
local Model = {}

local audio_extensions = { m4b = true, m4a = true, mp3 = true, ogg = true, opus = true, flac = true, wav = true }

local function lower(text)
    return type(text) == "string" and utf8proc.lowercase(util.fixUtf8(text, "?")) or ""
end

local function words(text)
    return text:gsub("[%p%c]", " "):gsub("%s+", " "):match("^%s*(.-)%s*$")
end

-- What [%p] leaves out: every apostrophe counts as the straight one, the other
-- curly quotation marks, the dashes and the ellipsis as any punctuation.
local marks = { ["‘"] = "'", ["’"] = "'", ["‛"] = "'", ["‚"] = " ", ["“"] = " ", ["”"] = " ", ["„"] = " ", ["‟"] = " ",
    ["‐"] = " ", ["‑"] = " ", ["‒"] = " ", ["–"] = " ", ["—"] = " ", ["―"] = " ", ["…"] = " " }

-- For Search, joined: an apostrophe inside a word doesn't split it.
local function fold(text, joined)
    text = lower(text)
    if text:find("\226\128", 1, true) then text = text:gsub("\226\128[\144-\166]", marks) end -- their bytes in UTF-8
    if joined and text:find("'", 1, true) then text = text:gsub("([^%p%s%c])'%f[^%p%s%c]", "%1") end
    return words(text)
end

-- Two spellings of one series name compare equal.
Model.seriesKey = fold

-- The one series a catalog book counts for: the first, if it is in several.
function Model.firstSeries(book)
    local name = book.first_series or book.series
    return type(name) == "string" and name ~= "" and name or nil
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

-- When the signed-in reader last read a catalog book, on any device, in seconds.
-- The server gives milliseconds; an older one gives no position.
local function readAt(position)
    local time = type(position) == "table" and position.timestamp
    if type(time) == "number" and time > 0 and time < math.huge then return math.floor(time / 1000) end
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
                    -- Only when there are several: series then joins their names.
                    first_series = type(entry.series) == "table" and #entry.series > 1
                        and type(entry.series[1]) == "table" and type(entry.series[1].name) == "string"
                        and entry.series[1].name or nil,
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
                    -- For the Last read order only, never a book's Reading status on the Kobo.
                    -- The name is fixed; a status's label can be edited on the server.
                    reading = type(entry.status) == "table" and entry.status.name == "Reading" or nil,
                    read_at = readAt(entry.position),
                }
                seen[entry.uuid] = true
            end
        end
    end
    local keys = {}
    for _, book in ipairs(result) do keys[book] = fold(book.title) end
    table.sort(result, function(a, b)
        local x, y = keys[a], keys[b]
        if x ~= y then return x < y end
        return a.uuid < b.uuid
    end)
    return result
end

-- A new catalog that differs from the one in use only in what the reader read:
-- the books in use take that over and stay the same tables. Returns whether so.
local function sameBook(a, b)
    for key, value in pairs(a) do
        if key ~= "reading" and key ~= "read_at" and b[key] ~= value then return false end
    end
    return true
end
function Model.takeReading(books, fresh)
    if #books ~= #fresh then return false end
    for index, book in ipairs(books) do
        if not (sameBook(book, fresh[index]) and sameBook(fresh[index], book)) then return false end
    end
    for index, book in ipairs(books) do
        book.reading, book.read_at = fresh[index].reading, fresh[index].read_at
    end
    return true
end

local function hasParts(needle, haystack)
    for token in needle:gmatch("%S+") do
        if not haystack:find(token, 1, true) then return false end
    end
    return true
end

-- What Search looks through: a book's texts, ready to compare.
function Model.searchText(...)
    local values = {}
    for i = 1, select("#", ...) do values[i] = fold((select(i, ...)), true) end
    return table.concat(values, " ")
end

function Model.matchText(query, ...)
    local needle = fold(query)
    if needle == "" then return true end
    return hasParts(needle, Model.searchText(...))
end

-- matchText for many books: the query is read once. Each word can be in either
-- searchText; more is optional.
function Model.finder(query)
    local parts = {}
    for part in fold(query):gmatch("%S+") do parts[#parts + 1] = part end
    return function(text, more)
        for _, part in ipairs(parts) do
            if not text:find(part, 1, true) and not (more and more:find(part, 1, true)) then return false end
        end
        return true
    end
end

-- Whether a catalog book names every author of a copy, in whole words and any
-- order, or has the same text but for spaces and marks: "A. B. Lee" is "AB Lee".
-- Marks alone name nobody.
local function sameAuthor(author, book_author)
    local here, there = fold(author), fold(book_author)
    if here == "" then return author == book_author end
    if here:gsub(" ", "") == there:gsub(" ", "") then return true end
    there = " " .. there .. " "
    for word in here:gmatch("%S+") do
        if not there:find(" " .. word .. " ", 1, true) then return false end
    end
    return true
end

-- The plain spelling: neither the marks nor whole words count.
local function spelling(text) return words(lower(text)) end
local function authorParts(author, book_author) return hasParts(spelling(author), spelling(book_author)) end

-- Only strong matches, or an unambiguous title + exact Storyteller asset length.
-- A plain title alone cannot hide a distinct edition or another author's book.
-- A copy without a link is the one book its plain spelling names, if whole words
-- accept the author. Any other copy, also one whose link no candidate has, as after
-- a book was added anew on the server, is matched last, by title and author as Home
-- compares them, and only to what it can stand for: it needs the size of the edition
-- Home offers, and never takes a book another item has, or one that is
-- taken(uuid, path): Home would no longer offer it.
function Model.matchLocal(entries, candidates, read_local, taken)
    local by_spelling, by_title, matched, known, later = {}, {}, {}, {}, {}
    local function add(index, key, book)
        index[key] = index[key] or {}
        table.insert(index[key], book)
    end
    for _, book in ipairs(candidates) do
        local key = spelling(book.title)
        add(by_spelling, key, book)
        if key:find("\226\128", 1, true) then key = fold(book.title) end -- without a mark they are the same
        if key ~= "" then add(by_title, key, book) end -- marks alone name no book
        known[book.uuid] = true
    end
    local function accepts(same, author, book)
        return not author or author == "" or book.author == "" or same(author, book.author)
    end
    local function compare(item, title, author, index, key, same)
        local candidates_for_title = index[key(title)] or index[key((item.text:gsub("%.[^.]+$", "")))]
        local match, count = nil, 0
        for _, book in ipairs(candidates_for_title or {}) do
            local size = item.attr.size
            if (size == book.file_size or size == book.readaloud_size or size == book.ebook_size)
                    and accepts(same, author, book) then
                match, count = book, count + 1
            end
        end
        return count == 1 and match or nil
    end
    for _, item in ipairs(entries) do
        if item.is_file and item.attr then
            local uuid, title, author = read_local(item)
            if uuid then
                matched[uuid] = item.path
                item.storyteller_uuid = uuid
            end
            local match = not uuid and compare(item, title, author, by_spelling, spelling, authorParts)
            if match and fold(match.title) ~= "" and accepts(sameAuthor, author, match) then
                matched[match.uuid] = item.path
                item.storyteller_uuid = match.uuid
            elseif not uuid or not known[uuid] then
                match = compare(item, title, author, by_title, fold, sameAuthor)
                if match and match.file_size == item.attr.size then later[#later + 1] = { item, match } end
            end
        end
    end
    for _, copy in ipairs(later) do
        local item, match = copy[1], copy[2]
        if not matched[match.uuid] and not (taken and taken(match.uuid, item.path)) then
            matched[match.uuid] = item.path
            item.storyteller_uuid = match.uuid
        end
    end
    return matched
end

-- Last read, by the latest activity on either device: the books on the Kobo and,
-- among them, the server's books the reader is reading. The server's other books
-- follow in catalog order, as do those without a time. Returns a new list.
-- opened: exact times the Kobo knows itself, by path, or by uuid for a book that
-- is not here now.
function Model.byLastRead(here, server, by_uuid, opened)
    local ordered, rest = {}, {}
    local function place(item, time)
        local fields = item.storyteller_sort
        ordered[#ordered + 1] = item
        fields.latest, fields.order = time, #ordered
    end
    for _, item in ipairs(here) do
        local book = by_uuid[item.storyteller_uuid]
        place(item, math.max(item.storyteller_sort.last_read, opened[item.path] or 0, book and book.read_at or 0))
    end
    for _, item in ipairs(server) do
        local book = by_uuid[item.storyteller_uuid]
        if book and book.reading and book.read_at then
            place(item, math.max(book.read_at, opened[book.uuid] or 0))
        else
            rest[#rest + 1] = item
        end
    end
    table.sort(ordered, function(a, b)
        local left, right = a.storyteller_sort, b.storyteller_sort
        if left.latest ~= right.latest then return left.latest > right.latest end
        return left.order < right.order
    end)
    for _, item in ipairs(rest) do ordered[#ordered + 1] = item end
    return ordered
end

-- Every other order. Each group is sorted on its own, so cloud books stay below local books.
function Model.sort(items, mode)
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
