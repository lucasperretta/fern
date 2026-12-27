-- run-host:
-- covers: patches/2-storyteller-first-rotation.lua
-- tier: everyday
-- A Storyteller book opens the first time as the Kobo is held, and from then on in its own rotation.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader()
-- Stock's page view, as far as rotation goes: it takes the one saved with the book.
local view = T.module("apps/reader/modules/readerview", { ui = {},
    onReadSettings = function(_, config) return config:readSetting("copt_rotation_mode") end })
T.patch("2-storyteller-first-rotation")
local function book(saved) return require("luasettings"):wrap(saved) end

local config = book({ storyteller_first_open = true })
T.eq(view:onReadSettings(config), 0, "a new book follows how the Kobo is held")
T.check(not config:has("storyteller_first_open"), "only once")
k.screen:setRotationMode(1)
T.eq(view:onReadSettings(config), 0, "later it keeps its saved rotation")
T.eq(view:onReadSettings(book({ storyteller_first_open = true })), 1, "another new book follows how the Kobo is held now")
T.eq(view:onReadSettings(book({ storyteller_first_open = true, copt_rotation_mode = 3 })), 3, "a rotation the book already has wins")
T.eq(view:onReadSettings(book({})), nil, "a book not from Storyteller is left to stock")
view.ui.paging = true
config = book({ storyteller_first_open = true })
T.eq(view:onReadSettings(config), nil, "so is a book with fixed pages")
T.check(not config:has("storyteller_first_open") and not config:has("copt_rotation_mode"), "with nothing left to do later")
T.finish()
