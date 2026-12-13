-- Load Fern's shared Undo (KoboUndo.lua) at startup, so every caller finds
-- it as package.loaded.kobo_undo: the reader sheets, the library, the Speed
-- page and the audiobook plugin look it up there and keep their old
-- behavior when it is absent. Loading only defines the module and its input
-- hook; nothing shows until a caller asks.
--
-- Delete this file to stop offering Undo where callers rely on the lookup
-- (Theme & colors still loads it on its own when needed).
local logger = require("logger")

local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
if not package.loaded.kobo_undo then
    local ok, problem = pcall(dofile, directory .. "KoboUndo.lua")
    if not ok then logger.warn("Fern Undo: KoboUndo.lua did not load:", problem) end
end
