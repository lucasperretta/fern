local get_count, writes, scheduled = 0, {}, {}
local connected, logged_in, outcome = true, true, true
local failure, remote, position, after_write
local visible
local now = 27
local mode_enabled = true

local function locator(page)
    return { href = "ch", locations = { totalProgression = page / 100 }, page = page }
end
local function bookmark(page, timestamp)
    return { locator = locator(page), timestamp = timestamp }
end

package.loaded["StorytellerApi"] = {
    getPosition = function()
        get_count = get_count + 1
        if failure then return false, "error", failure end
        if not remote then return false, nil, 404 end
        return true, remote, 200
    end,
    updatePosition = function(_, _, _, _, local_position, timestamp)
        writes[#writes + 1] = local_position.page
        assert(timestamp == 27000)
        if not outcome then return false, nil, 409 end
        remote = bookmark(local_position.page, timestamp)
        if after_write then after_write() end
        return true
    end,
}
package.loaded["StorytellerBookLink"] = { resolveBookUuid = function(_, cb) cb("book") end }
package.loaded["LocatorHelper"] = {
    buildCurrentLocator = function() return locator(position) end,
    locatorsEqual = function(a, b) return a and b and a.page == b.page end,
    createXPathFromLocator = function() end,
    getPageFromLocator = function(value) return value.page end,
}
package.loaded["ui/network/manager"] = {
    isConnected = function() return connected end,
    isOnline = function() error("book sync must not use public DNS") end,
}
package.loaded["ui/uimanager"] = {
    show = function(_, item) if item.buttons then visible = item end end,
    close = function(_, item) if visible == item then visible = nil end end,
    nextTick = function(_, callback) table.insert(scheduled, callback) end,
}
local widget = { new = function(_, settings) return settings end }
package.loaded["ui/widget/buttondialog"] = widget
package.loaded["ui/widget/infomessage"] = widget
package.loaded["logger"] = { warn = function() end }
package.loaded["socket"] = { gettime = function() return now end }
package.loaded["gettext"] = function(text) return text end
package.loaded["ffi/util"] = {
    template = function(text, ...)
        local values = {...}
        return (text:gsub("%%(%d)", function(n) return values[tonumber(n)] end))
    end,
}

local BookSync = dofile(assert(arg[1]))
local function newBook(local_page, remote_bookmark)
    local instance = BookSync:new{
        settings = { sync_on_book_boundaries = mode_enabled },
        ui = {
            document = { getCurrentPage = function() return position end },
            doc_settings = { readSetting = function() return "book" end },
        },
        engine = { syncToRemoteLocator = function(_, value) position = value.page end },
        isLoggedIn = function() return logged_in end,
    }
    position, remote, visible = local_page, remote_bookmark, nil
    get_count, writes, outcome = 0, {}, true
    return instance
end
local function openBook(book)
    book:open()
    table.remove(scheduled, 1)()
end

local book = newBook(10, bookmark(10, 1))
openBook(book)
assert(not visible and get_count == 1 and #writes == 0)
position = 12
book:close()
assert(writes[1] == 12 and #writes == 1)

book = newBook(10, bookmark(40, 1))
openBook(book)
assert(visible.title:find("10.0%", 1, true) and visible.title:find("40.0%", 1, true))
visible.buttons[1][2].callback()
assert(position == 40 and #writes == 0)
book:close()
assert(#writes == 0, "adopting a bookmark is not a new local reading session")

book = newBook(44, bookmark(32, 1))
openBook(book)
visible.buttons[1][1].callback()
assert(position == 44 and #writes == 1 and writes[1] == 44)
position = 45
book:close()
assert(#writes == 2 and writes[2] == 45)

book = newBook(10, bookmark(10, 1))
openBook(book)
position, remote = 18, bookmark(20, 2)
book:close()
assert(#writes == 0 and not visible)
book = newBook(position, remote)
openBook(book)
assert(visible and #writes == 0)
visible.buttons[2][1].callback()
position = 19
book:close()
assert(#writes == 0, "deferring a conflict must keep both bookmarks")

book = newBook(10, bookmark(15, 1))
openBook(book)
remote = bookmark(21, 2)
visible.buttons[1][1].callback()
assert(#writes == 0 and visible.title:find("21.0%", 1, true))
outcome = false
visible.buttons[1][1].callback()
assert(#writes == 1 and remote.locator.page == 21 and position == 10)
book:close()
assert(#writes == 1, "a rejected explicit write must not provoke an automatic retry")

book = newBook(10, bookmark(15, 1))
openBook(book)
after_write = function() remote = bookmark(22, 28000) end
visible.buttons[1][1].callback()
after_write, position = nil, 11
book:close()
assert(#writes == 1 and remote.locator.page == 22, "do not adopt an intervening remote write")

book = newBook(10, nil)
openBook(book)
book.plugin.settings.auth_token = "changed account"
position = 20
book:close()
assert(#writes == 0, "a new account cannot reuse the current session's baseline")

book = newBook(10, nil)
openBook(book)
position = 11
book:close()
assert(#writes == 1 and writes[1] == 11)

book = newBook(10, bookmark(10, 1))
openBook(book)
failure, position = 503, 13
book:close()
assert(#writes == 0)
failure = nil

book = newBook(10, bookmark(10, 1))
connected = false
openBook(book)
connected, position = true, 13
book:close()
assert(get_count == 0 and #writes == 0)

book = newBook(10, bookmark(17, 1))
book:open()
book:close()
table.remove(scheduled, 1)()
assert(not visible and get_count == 0 and #writes == 0)

mode_enabled = false
book = newBook(10, bookmark(12, 1))
openBook(book)
assert(get_count == 0 and #writes == 0)
print("Storyteller book sync: open, close, both conflict choices, deferral, server change and offline checks passed.")
