-- run-host:
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerBookActions.lua
-- covers: patches/*.lua patches/kobo-menu-icons/ink/book.svg patches/kobo-menu-icons/ink/download.svg
-- covers: patches/kobo-menu-icons/ink/x.svg patches/kobo-menu-icons/muted/arrow.svg
-- covers: patches/storyteller-home/StorytellerHomeModel.lua
-- covers: patches/storyteller-home/StorytellerHomeSearch.lua
-- A Cancel download row already on screen still cancels its worker if Sync drops the edition.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
T.koreader({ ui = "stock" })
local H, Q = T.use("controller"), T.use("queue")
local S = T.use("sheets")
local B = T.use("book-sheet")
function package.loaded.kobo_theme.tintedIcon(file, size)
    return require("ui/widget/iconwidget"):new{ file = file, width = size, height = size }
end
Q.freshFern()
Q.tap(1)
Q.tap(2)
Q.view.refresh = nil
Q.view:refresh(true)
local first = assert(Q.handle(1))
assert(Q.running(1) and Q.waiting(2))
assert(B.Actions.open(Q.chooser, { is_file = true, storyteller_book = Q.books[1],
    storyteller_uuid = Q.books[1].uuid, text = Q.books[1].title }, Q.view))
assert(S.has("Cancel download"), "the live transfer has a Cancel download row")
local pending = assert(Q.state.catalog_job)
H.files[H.workers[pending.pid].output] = H.json({ books = { Q.books[2] },
    on_server = { [Q.books[2].uuid] = true } })
H.workers[pending.pid].ended = true
Q.poll()
assert(#Q.state.books == 1 and Q.state.books[1].uuid == Q.books[2].uuid, "Sync published the smaller catalog")
S.tap("Cancel download")
T.check(H.workers[first.pid].ended, "Cancel download stops the running worker")
T.check(Q.running(2), "Cancel download lets the next book start")
T.finish()
