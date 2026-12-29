-- run-host:
-- covers: patches/storyteller-home/StorytellerHome.lua patches/FernStorytellerAccount.lua
-- covers: patches/storyteller-auto-sync-default.patch patches/storyteller-book-sync.patch
-- covers: patches/storyteller-keep-kobo-responsive-v2.patch patches/storyteller-session-fixes.patch
-- covers: patches/storyteller-suspend-sync.patch patches/storyteller-sign-in-landscape.patch
-- covers: patches/storyteller-home-sync.patch
-- covers: patches/FernBookLink.lua patches/storyteller-home/StorytellerHomeModel.lua
-- covers: patches/storyteller-continuous-sync.patch
-- A catalog request sent before Sign out may finish, but it must start no cover requests afterward.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local H = T.use("controller")
local requests = {}
local Home = H.start({
    catalog = function()
        return { { uuid = "00000000-0000-4000-8000-000000000001", title = "Invented",
            ebook = { fileSize = 10, cover = { sha256 = ("a"):rep(64) } } } }
    end,
    cover = function(settings)
        requests[#requests + 1] = settings.auth_token
        return nil, "fixture refused cover", "missing"
    end,
})
local chooser = { path = "/Books", ui = {}, path_items = {}, refreshPath = function() end }
local view = Home.new(chooser, function() return true end, function() end)
chooser._storyteller_home = view
local Account = T.patch("FernStorytellerAccount")
view:refresh(true)
local state = assert(view.state)
assert(state.catalog_job and #H.workers == 1)
-- The child has produced its successful reply, and Home has yet to poll it.
H.workers[1].task()
H.workers[1].ended = true
local reply = H.value(H.workers[1].output)
assert(reply.books[1].cover_hash, "the catalog reply includes a cover")
H.settings.storyteller_sync = nil
assert(Account.refreshHome({ file_chooser = chooser }))
assert(not view.state and H.connected, "Home is signed out with Wi-Fi still connected")
H.run(1)
if #H.workers > 1 then H.finish() end
T.eq(#requests, 0, "cover requests started after sign-out")

-- Sign out from the file browser, where there is no Home controller to refresh.
for _, name in ipairs({ "LocatorHelper", "StorytellerAuth", "StorytellerBookLink", "StorytellerBookSync",
        "StorytellerSuspendSync", "StorytellerSyncEngine" }) do T.module(name, {}) end
T.use("widgets").plain("ui/widget/inputdialog")
local Class = dofile(T.use("build")("storyteller-sync", { "main.lua" }) .. "/main.lua")
local file_browser = Account.standIn(Class, { file_chooser = {} })

for _, full in ipairs{ false, true } do
    H.settings.storyteller_sync = H.sign_in
    local seen, books = {}, {}
    for i, letter in ipairs{ "b", "c" } do
        books[i] = { uuid = ("00000000-0000-4000-8000-%012d"):format(i), title = "Fixture " .. i,
            ebook = { fileSize = 10, cover = { sha256 = letter:rep(64) } } }
    end
    local staging
    local controller = H.start({
        catalog = function() return books end,
        cover = function(settings, _, _, partial, is_full)
            assert(settings.auth_token == H.sign_in.auth_token and (is_full == true) == full)
            seen[#seen + 1] = settings.auth_token
            staging = partial
            H.files[partial] = "cover"
            if #seen == 1 then coroutine.yield() end -- the first response is held
            return true, { extension = "webp" }
        end,
    })
    local home = controller.new(chooser, function() return true end, function() end)
    if full then
        for i, book in ipairs(books) do
            local path = "/Books/Fixture " .. i .. ".epub"
            H.files[path] = "EPUB"
            home.state.downloads[book.uuid] = { path = path, book = { cover_hash = book.ebook.cover.sha256 } }
        end
        package.loaded.storyteller_home_full_covers()
        H.run(0)
    else
        home:refresh(true)
        H.finish() -- the catalog starts the small-cover batch
    end
    local kind = full and "full_covers_job" or "covers_job"
    local batch = H.workers[assert(home.state[kind]).pid]
    local request = coroutine.create(batch.task)
    assert(coroutine.resume(request))
    assert(coroutine.status(request) == "suspended" and #seen == 1 and H.files[staging])
    home:dispose()
    H.settings.storyteller_sync = nil
    file_browser:accountChanged()
    T.check(batch.ended and batch.reaped and not H.files[staging], kind .. ": sign-out ends the batch and clears its staging file")
    if not batch.ended then
        assert(coroutine.resume(request)) -- a live worker can get the first response now
        batch.ended = true
    end
    H.run(1)
    T.eq(#seen, 1, kind .. ": no second request uses the old sign-in")
end
T.finish()
