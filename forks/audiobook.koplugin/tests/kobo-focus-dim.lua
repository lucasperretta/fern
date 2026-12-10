-- Surrounding text (focusdim.lua): shown as visibility, stored as the old dim
-- (aligned_focus_dim), unset reads dim 60 (40 % visible) in the module and in
-- highlightmanager.lua, saved values keep their meaning, 100 % is normal text,
-- and a change repaints the narrated sentence at once.
-- Usage: luajit tests/kobo-focus-dim.lua <audiobook.koplugin>
local root = assert(arg[1]):gsub("/?$", "/")
local noop = function() end
package.loaded.audiobook_gettext = function(s) return s end

local FocusDim = dofile(root .. "focusdim.lua")

local function store(values)
    local s = { values = values or {}, writes = 0 }
    function s:getSetting(k, d) if self.values[k] ~= nil then return self.values[k] end return d end
    function s:setSetting(k, v) self.values[k] = v; self.writes = self.writes + 1 end
    return s
end

-- Default and inversion.
local p = store()
assert(FocusDim.dim(p) == 60 and FocusDim.visible(p) == 40, "unset: dim 60, 40 % visible")
assert(FocusDim.label(p) == "40%")
assert(p.writes == 0, "reading writes nothing")

-- Saved values keep their meaning (migration is a no-op on the stored key).
for dim, shown in pairs{ [0] = "100% (normal text)", [5] = "95%", [55] = "45%", [100] = "0%" } do
    local s = store{ aligned_focus_dim = dim }
    assert(FocusDim.visible(s) == 100 - dim and FocusDim.label(s) == shown, "stored dim " .. dim)
end
assert(FocusDim.visible(store{ aligned_focus_dim = 140 }) == 0, "out of range clamps")
assert(FocusDim.visible(store{ aligned_focus_dim = -5 }) == 100)

-- Setting stores 100 − visible; the narrated sentence repaints at once.
local repaints = {}
local cue = { fragment_id = "s-2" }
p.highlight_manager = { _aligned_sentence = cue,
    highlightSentence = function(_, c, parsed) repaints[#repaints + 1] = { c, parsed, p.values.aligned_focus_dim } end }
assert(FocusDim.setVisible(p, 70) and p.values.aligned_focus_dim == 30)
assert(#repaints == 1 and repaints[1][1] == cue and repaints[1][2].sentences[1] == cue and repaints[1][3] == 30)
assert(not FocusDim.setVisible(p, 70) and #repaints == 1, "same value: nothing")
assert(FocusDim.setVisible(store(), 40), "the default written explicitly counts as a change")
p.highlight_manager._aligned_sentence = nil
assert(FocusDim.setVisible(p, 100) and p.values.aligned_focus_dim == 0, "100 %: dim 0, the usual highlight")
assert(#repaints == 1, "no sentence on screen: no repaint")

-- Steps go to the next multiple of 10 and stop at the ends.
local s = store{ aligned_focus_dim = 55 }
assert(FocusDim.step(s, 1) and FocusDim.visible(s) == 50)
assert(FocusDim.step(s, -1) and FocusDim.visible(s) == 40)
s = store{ aligned_focus_dim = 55 }
assert(FocusDim.step(s, -1) and FocusDim.visible(s) == 40)
s = store{ aligned_focus_dim = 0 }
assert(not FocusDim.step(s, 1) and s.writes == 0, "100 % is the top")
assert(FocusDim.step(s, -1) and FocusDim.visible(s) == 90)
s = store{ aligned_focus_dim = 100 }
assert(not FocusDim.step(s, -1) and FocusDim.step(s, 1) and FocusDim.visible(s) == 10)

-- highlightmanager.lua reads an unset key as the same default.
local screen = { getWidth = function() return 16 end, getHeight = function() return 12 end,
    scaleBySize = function(_, v) return v end }
package.loaded.device = { screen = screen }
package.loaded["ffi/blitbuffer"] = {}
package.loaded["ui/geometry"] = { new = function(_, v) return v end }
package.loaded["ui/uimanager"] = { setDirty = noop, avoidFlashOnNextRepaint = noop }
package.loaded.logger = { dbg = noop, info = noop, warn = noop }
package.loaded["ui/time"] = {}
package.loaded["ui/widget/infomessage"] = {}
package.loaded["ui/event"] = {}
local doc = { getCurrentPage = function() return 1 end, getCurrentPos = function() return 1 end,
    clearSelection = noop, getTextFromXPointers = function() return "one" end,
    getScreenBoxesFromPositions = function() return { { x = 2, y = 3, w = 5, h = 2 } } end }
local view = { footer_visible = false, registerViewModule = noop }
local function dimFor(values)
    local plugin = store(values)
    local hm = dofile(root .. "highlightmanager.lua"):new{
        ui = { document = doc, view = view, rolling = { current_header_height = 0 }, dialog = {} },
        style = "invert", plugin = plugin }
    hm._fragmentTextRange = function() return "p1", "p2", "one" end
    hm._fragmentOnCurrentDoc = function() return false end
    hm:highlightSentence({ fragment_id = "s-1", text = "one" }, { sentences = {} })
    return hm._focus_dim
end
assert(dimFor({}) == FocusDim.DEFAULT_DIM, "highlightmanager: unset is dim 60, got " .. tostring(dimFor({})))
assert(dimFor({ aligned_focus_dim = 0 }) == 0, "highlightmanager: a saved 0 stays off")
assert(dimFor({ aligned_focus_dim = 35 }) == 35)

print("OK: Surrounding text default 40 % (dim 60), inversion, saved values, steps, live repaint, reader default")
