--[[
Link this book: the list of the Storyteller account's books, and which of them
is the open book's (its Book link).

- choose(plugin) gets the books in a worker and shows the list, open at the
  linked edition or at this book. Copies with one title say what tells them
  apart, and the copy whose size is the open file's is marked "Your file".
  Unlink this book is in the same window and asks first.
- note(settings, file, books, book) keeps with a link what the page's row says
  about it: the author, and whether another copy is the open file's.
- wrong(plugin) tells what is wrong with the link: "book", "copy" or nil.

An unlinked book stays unlinked: Storyteller Sync otherwise links it again by
its title at the next check (storyteller_book_unlinked,
storyteller-sign-in-landscape.patch).

Without this file the plugin's own list opens. Loaded by
FernStorytellerAccount.lua, which has the window parts.
]]
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template
local floor, min, max = math.floor, math.min, math.max

local M = {}
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"

-- Kept with the book's settings, beside the plugin's own uuid and title.
local UUID, TITLE = "storyteller_book_uuid", "storyteller_book_title"
local AUTHOR, MATCH, UNLINKED = "storyteller_book_author", "storyteller_book_match", "storyteller_book_unlinked"

local function account() return package.loaded.fern_storyteller_account end
local function icon(name) return directory .. "kobo-menu-icons/ink/" .. name .. ".svg" end

local function plain(text)
    local ok, lowered = pcall(function() return require("ffi/utf8proc").lowercase(text) end)
    text = ok and type(lowered) == "string" and lowered or text:lower()
    return (text:gsub("\226\128[\144-\166]", " "):gsub("[%p%s]+", " "):gsub("^ ", ""):gsub(" $", ""))
end

-- One title in two spellings, or with and without its subtitle. A number after it is another volume.
function M.sameTitle(a, b)
    if type(a) ~= "string" or type(b) ~= "string" then return false end
    local x, y = plain(a), plain(b)
    if x == "" or y == "" then return false end
    local function short(text) return plain(text:match("^(.-)%s*[:(]") or text:match("^(.-)%s+[%-\226]") or text) end
    return x == y or short(a) == y or x == short(b)
end

local function sizeOf(file)
    return type(file) == "string" and require("libs/libkoreader-lfs").attributes(file, "size") or nil
end

local function asset(entry, kind)
    local found = type(entry[kind]) == "table" and entry[kind]
    if found and (kind ~= "readaloud" or found.status == "ALIGNED") then return found end
end

-- A book of the server as the list needs it.
function M.edition(entry)
    if type(entry) ~= "table" or type(entry.uuid) ~= "string" then return nil end
    local names = {}
    for _i, author in ipairs(type(entry.authors) == "table" and entry.authors or {}) do
        local name = type(author) == "table" and author.name or author
        if type(name) == "string" and name ~= "" then names[#names + 1] = name end
    end
    local aligned, ebook = asset(entry, "readaloud"), asset(entry, "ebook")
    local sizes = {}
    for _i, file in ipairs({ aligned or false, ebook or false }) do
        if file and type(file.fileSize) == "number" then sizes[#sizes + 1] = file.fileSize end
    end
    return { uuid = entry.uuid, title = type(entry.title) == "string" and entry.title ~= "" and entry.title or entry.uuid,
        author = #names > 0 and table.concat(names, ", ") or nil, narration = aligned ~= nil and aligned ~= false,
        size = sizes[1], sizes = sizes, added = type(entry.createdAt) == "string" and entry.createdAt or nil }
end

local function isFile(book, size)
    for _i, other in ipairs(size and book.sizes or {}) do if other == size then return true end end
    return false
end

-- books: every book the server gave, book: the linked one, as the server gave them.
function M.note(settings, file, books, book)
    local size, linked, match = sizeOf(file), M.edition(book), nil
    if linked and size then
        if isFile(linked, size) then match = "file" end
        for _i, entry in ipairs(books) do
            local other = not match and entry.title == book.title and entry.uuid ~= book.uuid and M.edition(entry)
            if other and isFile(other, size) then match = "other" end
        end
    end
    settings:saveSetting(AUTHOR, linked and linked.author)
    settings:saveSetting(MATCH, match)
end

local function ownTitle(plugin, title)
    local document = plugin.ui.document
    local ok, props = pcall(document.getProps, document)
    if ok and props and M.sameTitle(props.title, title) then return true end
    local name = type(document.file) == "string" and document.file:match("([^/]+)$")
    return name and M.sameTitle(name:match("(.+)%..+$") or name, title) or false
end

function M.wrong(plugin)
    local settings = plugin.ui.doc_settings
    local title, match = settings:readSetting(TITLE), settings:readSetting(MATCH)
    if not title or match == "file" then return nil end
    if match == "other" then return "copy" end
    return not ownTitle(plugin, title) and "book" or nil
end

-- What was queued or running for the earlier link goes; nothing is written to the new one by itself.
local function forget(plugin)
    if plugin.engine and plugin.engine.cancelQuestion then plugin.engine:cancelQuestion() end
    plugin.fern_sync_target = {} -- even if this edition is chosen again before Wi-Fi connects
    local page = account().pageOf(plugin)
    local sync = page and page.items.sync
    if sync and sync._fern_job then sync.callback(page.panel) end -- the row's Cancel
    plugin.book_sync:cancelKeepKobo()
    if plugin.book_sync.forgetEdition then plugin.book_sync:forgetEdition() end
    if plugin.book_sync.cancelAuto then plugin.book_sync:cancelAuto() end
    if plugin.book_sync.cancelComparison then plugin.book_sync:cancelComparison() end
    if plugin.engine and plugin.engine.cancelAuto then plugin.engine:cancelAuto() end
end

local function save(plugin, books, book)
    local settings = plugin.ui.doc_settings
    if settings:readSetting(UUID) ~= book.uuid then forget(plugin) end
    require("StorytellerBookLink").select(plugin)
    settings:saveSetting(UUID, book.uuid)
    settings:saveSetting(TITLE, book.title)
    settings:saveSetting(UNLINKED, nil)
    local size, match = sizeOf(plugin.ui.document.file), nil
    if isFile(book, size) then match = "file" end
    for _i, other in ipairs(books) do
        if not match and other ~= book and other.title == book.title and isFile(other, size) then match = "other" end
    end
    settings:saveSetting(AUTHOR, book.author)
    settings:saveSetting(MATCH, match)
    account().forget(plugin)
    account().redraw()
end

local function unlink(plugin)
    forget(plugin)
    local settings = plugin.ui.doc_settings
    require("StorytellerBookLink").select(plugin)
    for _i, key in ipairs({ UUID, TITLE, AUTHOR, MATCH }) do settings:saveSetting(key, nil) end
    settings:saveSetting(UNLINKED, true)
    account().forget(plugin)
    account().redraw()
end

-- "2027-03-12T…" as Mar 12, with its year when it isn't this one.
local function added(book)
    local year, month, day = (book.added or ""):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)")
    if not year then return nil end
    local names = require("datetime").shortMonthTranslation
    local name = os.date("%b", os.time{ year = year, month = month, day = day, hour = 12 })
    local text = (names and names[name] or name) .. " " .. tonumber(day)
    return year == os.date("%Y") and text or text .. ", " .. year
end

local function facts(book, twin)
    local parts = { book.author }
    if twin then
        parts[#parts + 1] = book.narration and _("With narration") or _("Text only")
        if book.size then parts[#parts + 1] = require("util").getFriendlySize(book.size) end
        local day = added(book)
        if day then parts[#parts + 1] = T(_("Added %1"), day) end
    end
    return table.concat(parts, "  ·  ")
end

-- Neither a late list nor a tap in an open list may change another sign-in.
local function stillCurrent(plugin)
    local settings, document, doc = plugin.settings, plugin.ui.document, plugin.ui.doc_settings
    local target, server, token = plugin.fern_sync_target, settings.server_url, settings.auth_token
    return function()
        return not plugin.book_sync.closed and plugin.ui.document == document and plugin.ui.doc_settings == doc
            and plugin.fern_sync_target == target and plugin.settings.server_url == server and plugin.settings.auth_token == token
    end
end

function M.list(plugin, books)
    local A, W = account(), package.loaded.fern_window or dofile(directory .. "FernWindow.lua")
    local Screen = require("device").screen
    local D = A.draw
    local px = D.px
    local settings = plugin.ui.doc_settings
    local currentList = stillCurrent(plugin)
    local size, linked = sizeOf(plugin.ui.document.file), settings:readSetting(UUID)
    local Link = package.loaded.StorytellerBookLink
    if Link and Link.verify then linked = Link.verify(plugin, books) end
    local titles, current, own, mine = {}, nil, nil, nil
    for _i, book in ipairs(books) do titles[book.title] = (titles[book.title] or 0) + 1 end
    for _i, book in ipairs(books) do
        book.twin = titles[book.title] > 1
        book.facts = facts(book, book.twin)
        if book.uuid == linked then current = book end
        local titled, same = ownTitle(plugin, book.title), isFile(book, size)
        if titled and (not own or same and not isFile(own, size)) then own = book end
        if same and (not mine or titled and not ownTitle(plugin, mine.title)) then mine = book end
    end
    own = own or mine
    -- Two copies nothing on the screen can tell apart.
    local alike
    for _i, book in ipairs(books) do
        for _j, other in ipairs(books) do
            if own and book ~= other and book.title == own.title and other.title == own.title and book.facts == other.facts then alike = true end
        end
    end
    local warning, sign
    if alike then
        warning, sign = _("These two copies look the same. If the pages don’t match later, come back and choose the other one."), "book-action-info"
    elseif current and not isFile(current, size) then
        if mine and mine.title == current.title then
            warning = _("Another copy matches the file on your Kobo.")
        elseif not ownTitle(plugin, current.title) then
            warning = _("The linked book isn’t the one you’re reading.")
        end
    end
    -- With a wrong link the list opens at the open book, otherwise at the link.
    local focus = (warning and not alike or not current) and own or current

    local win
    local function body(canvas, x, y, inner, _m, room)
        local w, top = inner + 2 * x, y
        local text_w = inner - px(96)
        local function box(text, points, pitch, width, o)
            o.pitch = px(pitch)
            return D.box(canvas, text, px(points), width, o)
        end
        if warning then
            local label = box(warning, 35, 46, inner - px(72), { lines = 5 })
            canvas:icon(sign or "book-action-warning", px(46), x, y + px(20), "ink")
            canvas:place(label, x + px(66), y + px(20))
            y = y + D.lines(label) * px(46) + px(42)
            canvas:rect(px(4), y - px(3), w - px(8), px(3), "line")
        end
        local wide = Screen:getWidth() > Screen:getHeight()
        local foot = px(126)
        local limit = min(px(wide and 750 or 900) - (y - top), room - (y - top) - foot)
        local function measured(book)
            if book.width == text_w then return book.tall end
            local title = box(book.title, 40, 50, text_w, { bold = true, lines = 4 })
            local under = book.facts ~= "" and box(book.facts, 33, 42, text_w, { lines = 3 })
            book.title_lines, book.fact_lines = D.lines(title), under and D.lines(under) or 0
            title:free()
            if under then under:free() end
            book.width, book.tall = text_w, px(50) + book.title_lines * px(50) + book.fact_lines * px(42) + (book == mine and not alike and px(44) or 0)
            return book.tall
        end
        -- Copies of one title stay on one page.
        local all, h = { {} }, 0
        for i, book in ipairs(books) do
            local need, j = measured(book), i + 1
            if not (books[i - 1] and books[i - 1].title == book.title) then
                while books[j] and books[j].title == book.title do need, j = need + measured(books[j]), j + 1 end
            end
            if #all[#all] > 0 and h + (need <= limit and need or book.tall) > limit then all[#all + 1], h = {}, 0 end
            table.insert(all[#all], book)
            h = h + book.tall
        end
        if not canvas.page then
            canvas.page = 1
            for number, list in ipairs(all) do for _i, book in ipairs(list) do if book == focus then canvas.page = number end end end
        end
        canvas.page = max(1, min(canvas.page, #all))
        local shown, start, used = all[canvas.page], y, 0
        for _i, book in ipairs(shown) do used = used + book.tall end
        local stretch = #all > 1 and max(0, min(px(24), floor((limit - used) / #shown))) or px(4)
        for i, book in ipairs(shown) do
            local pitch, chosen = book.tall + stretch, book.uuid == linked
            if chosen then canvas:rect(px(25), y + px(4), w - px(50), pitch - px(8), "tint", px(20)) end
            if i > 1 and not chosen and shown[i - 1].uuid ~= linked then canvas:rect(px(42), y, w - px(84), px(2), "rule") end
            local bg, ty = chosen and "tint" or "paper", y + floor(stretch / 2) + px(25)
            canvas:place(box(book.title, 40, 50, text_w, { bold = true, lines = 4, bg = bg }), x + px(6), ty)
            ty = ty + book.title_lines * px(50)
            if book.fact_lines > 0 then
                canvas:place(box(book.facts, 33, 42, text_w, { fg = "muted", lines = 3, bg = bg }), x + px(6), ty)
                ty = ty + book.fact_lines * px(42)
            end
            if book == mine and not alike then
                canvas:icon(icon("book"), px(36), x + px(6), ty + px(3), "accent")
                canvas:place(box(_("Your file"), 33, 42, text_w - px(50), { bold = true, fg = "accent", lines = 1, bg = bg }), x + px(54), ty)
            end
            if chosen then canvas:icon(icon("check"), px(52), w - px(106), y + (pitch - px(52)) / 2, "accent") end
            canvas:target("edition:" .. book.uuid, px(20), y, w - px(40), pitch, function()
                win:close("edition")
                if currentList() then save(plugin, books, book) end
            end)
            y = y + pitch
        end
        if #all > 1 then y = start + limit end
        if #all == 1 and not linked then return y - top + px(8) end
        canvas:rect(px(4), y, w - px(8), px(3), "line")
        local count_x = w / 2
        if linked then
            local bw, bh = min(w - px(540), px(720)), px(90)
            if #all == 1 then bw = w - px(88) end
            canvas:rect(px(44), y + px(18), bw, bh, "outline", px(15), px(3))
            local label = box(_("Unlink this book"), 38, 46, bw - px(24), { bold = true, align = "center", lines = 1 })
            canvas:place(label, px(56), y + px(18) + (bh - px(46)) / 2)
            canvas:target("unlink", px(44), y + px(10), bw, bh + px(16), function() M.askUnlink(plugin, win, current, currentList) end)
            count_x = w - px(250)
        end
        if #all > 1 then
            local label = box(canvas.page .. " / " .. #all, 33, 42, px(130), { fg = "muted", align = "center", lines = 1 })
            canvas:place(label, count_x - px(65), y + px(42))
            for _i, turn in ipairs({ { "prev", "back", -1 }, { "next", "skip", 1 } }) do
                local target, cx = canvas.page + turn[3], count_x + turn[3] * px(120)
                local can = target >= 1 and target <= #all
                canvas:icon(icon(turn[2]), px(45), cx - px(22), y + px(40), can and "ink" or "disabled")
                canvas:target(turn[1], cx - px(60), y + px(4), px(120), px(118), function()
                    canvas.page = target
                    canvas:refresh()
                end, can)
            end
        end
        return y + foot - top
    end
    local spanish = type(_) == "table" and (_.current_lang or ""):match("^es")
    win = W.frame{ title = spanish and "Elige la edición" or _("Select the matching book"), icon = icon("link"), kind = "status",
        width = px(Screen:getWidth() > Screen:getHeight() and 1290 or 1200), buildBody = body }
    function win:onGesture(ges)
        if ges.ges == "swipe" then
            local direction = require("ui/bidi").flipDirectionIfMirroredUILayout(ges.direction)
            if direction == "west" and self:control("next") then return self:activate("next") end
            if direction == "east" and self:control("prev") then return self:activate("prev") end
            return true
        end
        return getmetatable(self).__index.onGesture(self, ges)
    end
    UIManager:show(win)
    return win
end

-- Cancel goes back to the list, at the same page.
function M.askUnlink(plugin, list, book, currentList)
    local A = account()
    local settings = plugin.ui.doc_settings
    A.window{ parent = list, title = _("Unlink this book?"), icon = icon("link"), lines = {
        { text = book and book.title or settings:readSetting(TITLE) or "", bold = true, long = true },
        { text = book and book.author or settings:readSetting(AUTHOR) or "", muted = true },
        { text = _("Only the link on this Kobo is removed. Both reading positions are kept.") },
    }, actions = { A.canceling(), A.main("primary", _("Unlink"), function()
        list:close("unlink")
        if currentList() then unlink(plugin) end
    end) } }
end

local function failed(plugin, lines)
    local A = account()
    A.window{ title = _("Link this book"), icon = "book-action-warning", lines = lines, actions = { A.closing(),
        A.main("retry", _("Retry"), function() M.again(plugin) end) } }
end

-- Once more, on the page's own row when it is there: the row shows the wait.
function M.again(plugin)
    if plugin.book_sync.closed then return end
    local page = account().pageOf(plugin)
    if page and page.tap and page.items.link then return page.tap("link")() end
    M.choose(plugin)
end

local function covered()
    local LockScreen = package.loaded["audiobook_lockscreen"]
    return require("device").screen_saver_mode or LockScreen and LockScreen.isLocked()
end

-- Whether Fern shows the list; false leaves it to the plugin's own.
function M.choose(plugin)
    if not account() then return false end
    local ok, opened = pcall(function()
        local currentList = stillCurrent(plugin)
        local server, token = plugin.settings.server_url, plugin.settings.auth_token
        local NetworkMgr = require("ui/network/manager")
        local offline = { { text = _("Failed to fetch books."), bold = true }, { text = _("There is no Wi-Fi connection.") } }
        if not NetworkMgr:isConnected() then
            failed(plugin, offline)
            return true
        end
        local Api, A = require("StorytellerApi"), account()
        local job, window
        -- The page's row shows the wait. Without the page a window does.
        if not A.pageOf(plugin) then
            window = A.window{ title = _("Link this book"), icon = icon("link"), actions = { A.canceling() },
                lines = { { text = _("Checking…"), bold = true, icon = "opening-clock" } },
                onClose = function() if job then job() end end }
        end
        job = require("StorytellerBookmarkJob").start(function()
            local fetched, books, code = Api:getBooks(server, token, true)
            if not fetched or type(books) ~= "table" then return { code = tonumber(code) or 0 } end
            local list = {}
            for _i, entry in ipairs(books) do list[#list + 1] = M.edition(entry) end
            return { books = list }
        end, function(result)
            job = nil
            if window then window:close() end
            if not currentList() or covered() then return end
            if not (result and result.books) then
                local lines = offline
                if NetworkMgr:isConnected() then
                    local denied = result and (result.code == 401 or result.code == 403)
                    lines = { offline[1], { text = denied and _("Storyteller denied access.") or _("Couldn’t reach Storyteller.") } }
                end
                return failed(plugin, lines)
            end
            if #result.books == 0 then
                local Link = package.loaded.StorytellerBookLink
                if Link and Link.verify then Link.verify(plugin, result.books) end
                return failed(plugin, { { text = _("No books found on the server."), bold = true },
                    { text = _("Add one there, then choose Retry.") } })
            end
            local key = {}
            for _i, book in ipairs(result.books) do key[book] = plain(book.title) end
            table.sort(result.books, function(a, b)
                if key[a] ~= key[b] then return key[a] < key[b] end
                if a.title ~= b.title then return a.title < b.title end
                if (a.added or "") ~= (b.added or "") then return (a.added or "") < (b.added or "") end
                return a.uuid < b.uuid
            end)
            M.list(plugin, result.books)
        end, 22)
        if not job then
            if window then window:close() end
            failed(plugin, { offline[1] })
        end
        return true
    end)
    if ok then return opened end
    logger.warn("Fern book link: the list did not open:", opened)
    return false
end

package.loaded.fern_book_link = M
return M
