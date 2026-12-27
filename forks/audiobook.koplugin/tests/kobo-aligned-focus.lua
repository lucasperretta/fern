-- run-host:
-- covers: forks/audiobook.koplugin/focusdim.lua forks/audiobook.koplugin/highlightmanager.lua
-- covers: forks/audiobook.koplugin/mediasync.lua forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- Surrounding text around the narrated sentence, on the real HighlightManager and focusdim.lua, on a screen of
-- 16 x 12 pixels:
--   * the mask covers every pixel of the page but the sentence: wrapped, overlapping and clipped lines, a
--     shifted view, the header and a visible footer; "Only ahead" dims only what comes after it;
--   * a sentence change refreshes only the pixels that change and never counts toward the periodic full
--     refresh; the first paint, a new strength, page, scroll position or layout refreshes the whole page;
--   * the mask goes when the view under it moved, and the strength is stored as the old dim: shown as
--     visibility, unset reads 60 (40 % visible), and a change repaints the narrated sentence at once.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader{ width = 16, height = 12, scale = function(v) return v end }
package.loaded.logger.warn = function() end -- the plugin's log
T.module("audiobook_gettext", function(s) return s end)
T.module("ffi/blitbuffer", {})
T.module("ui/widget/infomessage", {})
k.device.model = false -- the narration refresh below is for the Kobo Libra Colour only
local noop = function() end
local screen, manager = k.screen, k.ui.manager
local requests = {}
local page, pos = 1, 1
-- Nothing repaints here, so what is asked for goes on waiting, as in stock. The same cue on a screen where nothing waits:
-- reading/narration-cue-refresh.
manager._dirty, manager._refresh_stack, manager._refresh_func_stack = {}, {}, {}
function manager:setDirty(_, mode, rect)
  self._dirty.page = true
  check(self.refresh_counted, "a sentence refresh must never advance the periodic flash counter")
  requests[#requests + 1] = { mode = mode, rect = rect }
end
local dim, mode = 55, nil
local rects = {}
local doc = {getCurrentPage=function() return page end, getCurrentPos=function() return pos end,
  clearSelection=noop, getTextFromXPointers=function() return "one" end,
  getScreenBoxesFromPositions=function() return rects end}
local docview = {footer_visible=true, footer={getHeight=function() return 2 end},
  registerViewModule=noop}
local hm = dofile(T.plugin() .. "/highlightmanager.lua"):new{
  ui={document=doc, view=docview, rolling={current_header_height=1}, dialog={}},
  style="invert", plugin={getSetting=function(_,k,d)
    if k=="aligned_focus_dim" then return dim end
    if k=="aligned_focus_mode" then return mode end
    return d
  end}}
hm._fragmentTextRange = function() return "p1", "p2", "one" end
hm._fragmentOnCurrentDoc = function() return false end
local cue={fragment_id="s-3",text="one"}
local function highlight(boxes)
  rects=boxes
  return hm:highlightSentence(cue,{sentences={cue}})
end
local boxes={{x=8,y=1,w=10,h=2},{x=2,y=3,w=11,h=3},{x=4,y=4,w=4,h=3},{x=-3,y=7,w=7,h=5}}
check(highlight(boxes), "the sentence is highlighted")
check(requests[#requests].mode=="partial" and not requests[#requests].rect, "the first mask refreshes the whole page")
-- Pixel union check, including clipped ends, two wrapped lines, partial
-- overlap, shifted view origin, and header/visible footer exclusion.
local cells = {}
local function check_paint(darkness)
  cells = {}
  local bb = {lightenRect=function(_,x,y,w,h,strength)
    check(w>0 and h>0 and x>=4 and y>=3 and x+w<=20 and y+h<=12, "a piece of the mask stays on the page")
    check(strength==darkness/100, "the mask has the chosen strength")
    for row=y,y+h-1 do for col=x,x+w-1 do
      local key=col..","..row; check(not cells[key], "no pixel is dimmed twice: " .. key); cells[key]=true
    end end
  end}
  hm:_paintOverlay(bb,4,2)
  for row=0,11 do for col=0,15 do
    local faded=darkness>0 and row>=1 and row<10
    for _,b in ipairs(rects) do
      if col>=b.x and col<b.x+b.w and row>=b.y and row<b.y+b.h then faded=false end
    end
    check(faded==not not cells[(col+4)..","..(row+2)],col..","..row)
  end end
end
check_paint(55)
check(highlight({{x=5,y=4,w=2,h=2}}), "the next sentence is highlighted")
check(requests[#requests].rect and requests[#requests].mode=="partial", "it refreshes a part of the page")
local ms=dofile(T.plugin() .. "/mediasync.lua"):new{highlight_manager=hm}
ms.state=ms.STATE.PLAYING
ms._current_sentence_idx=1
ms._findSentenceAtTime=function() return 1 end
ms._publishPlayState=noop
ms._refreshPlaybackTimeUi=noop
ms:pause()
check(ms.state==ms.STATE.PAUSED, "narration pauses")
check_paint(55)
dim=85
check(highlight(rects), "a new strength")
check(not requests[#requests].rect, "a new strength refreshes the whole page")
check_paint(85)
page=2
hm:_paintOverlay({lightenRect=function() error("stale mask") end},0,0)
check(not hm._pending_boxes and not requests[#requests].rect, "a mask of another page is dropped, not painted")
check(highlight(boxes), "the sentence on the new page")
check(not requests[#requests].rect, "a new page is refreshed whole")
check_paint(85)
pos=pos+2
hm:_paintOverlay({lightenRect=function() error("stale scroll position") end},0,0)
check(not hm._pending_boxes, "a mask of another scroll position is dropped")
check(highlight(boxes), "the sentence at the new position")
hm.ui.rolling.rendering_hash=42
hm:_paintOverlay({lightenRect=function() error("stale layout") end},0,0)
check(not hm._pending_boxes, "a mask of another layout is dropped")
check(highlight(boxes), "the sentence in the new layout")
check(not highlight({{x=35,y=20,w=2,h=4}}), "a sentence outside the page is not highlighted")
check(not hm._pending_boxes and not requests[#requests].rect, "and leaves no mask")
check(highlight(boxes), "back on the page")
hm:clearHighlights()
check(not hm._pending_boxes and not hm._aligned_sentence and not requests[#requests].rect, "clearing drops the mask and refreshes the page")
dim=0
check(highlight(boxes), "strength 0")
check(hm._selection_active and not hm._pending_boxes, "strength 0 is the usual highlight, no mask")

-- Exact rectangles and ordering recorded from the original All around mask.
local wrapped = {{x=6,y=0,w=8,h=3}, {x=1,y=4,w=5,h=2}, {x=8,y=4,w=3,h=2}}
local low = {{x=6,y=8,w=8,h=5}}
local previous = {}
local function frame(lines, expected, refresh)
  check(highlight(lines), "the sentence is highlighted")
  local request = requests[#requests]
  local region = request.rect
  check(request.mode == "partial" and not manager.refresh_counted, "a partial refresh that does not count")
  local actual = region and table.concat({region.x,region.y,region.w,region.h}, ",") or "whole"
  check(actual == refresh, "refresh: " .. actual .. " instead of " .. refresh)
  local mask, pixels = {}, {}
  hm:_paintOverlay({lightenRect=function(_,x,y,w,h,opacity)
    check(opacity == dim/100 and w>0 and h>0 and y>=3 and y+h<=12, "a piece of the mask: strength and page")
    x, y = x-4, y-2
    mask[#mask+1] = table.concat({x,y,w,h}, ",")
    for row=y,y+h-1 do for col=x,x+w-1 do
      local key = row*16+col
      check(not pixels[key], "no pixel is dimmed twice")
      pixels[key] = true
    end end
  end},4,2)
  check(table.concat(mask," ") == expected, "mask: " .. table.concat(mask," "))
  if region then
    for y=0,11 do for x=0,15 do
      local key = y*16+x
      if previous[key] ~= pixels[key] then
        check(x>=region.x and x<region.x+region.w and y>=region.y and y<region.y+region.h,
          "stale dim at " .. x .. "," .. y)
      end
    end end
  end
  previous = pixels
end
dim = 55
local golden = "0,1,6,2 14,1,2,2 0,3,16,1 0,6,16,4 0,4,1,2 6,4,2,2 11,4,5,2"
for _, saved in ipairs{"around","unknown"} do
  mode = saved
  hm:clearHighlights()
  frame(wrapped, golden, "whole")
  frame(low, "0,1,16,7 0,8,6,2 14,8,2,2", "1,0,13,12")
end
mode = "ahead"
frame(low, "14,8,2,2", "whole")
frame(wrapped, "11,4,5,2 0,6,16,4", "0,4,16,6")
frame({{x=5,y=0,w=3,h=3}}, "8,1,8,2 0,3,16,7", "0,1,16,5")
frame(low, "14,8,2,2", "0,1,16,9")
frame({{x=14,y=8,w=6,h=3}}, "", "14,8,2,2")
page = page+1
frame(wrapped, "11,4,5,2 0,6,16,4", "whole")
pos = pos+1
frame(wrapped, "11,4,5,2 0,6,16,4", "whole")

-- On the Kobo Libra Colour the same region is marked for the narration
-- refresh, which asks again after the new paint.
k.device.model = "Kobo_monza"
screen.alignment_constraint = 16 -- stock sets it at start
package.loaded["ffi/blitbuffer"].TYPE_BBRGB32 = 1
local ffi = require("ffi")
local pixels = ffi.new("uint32_t[?]", 16 * 12, 0xFF808080) -- gray, a pixel a word
screen.bb = {getWidth=function() return 16 end, getHeight=function() return 12 end, getType=function() return 1 end, getPixelP=function(_,x,y) return pixels + y * 16 + x end,
  getBoundedRect=function(_,x,y,w,h) return x,y,w,h end, getPhysicalRect=function(_,...) return ... end}
docview.state, docview.highlight, docview.img_count, docview.view_mode = {drawn=true}, {}, 0, "page"
local marked
manager._window_stack = {{widget=hm.ui.dialog}}
manager.refreshChangedPixels = function(_,region,ask,waveform,first) marked={region=region,check=ask,waveform=waveform,first=first} end
frame({{x=1,y=4,w=3,h=2}}, "4,4,12,2 0,6,16,4", "4,4,7,2")
cue = {fragment_id="s-4",text="one"}
frame({{x=4,y=4,w=4,h=2}}, "8,4,8,2 0,6,16,4", "4,4,4,2")
check(marked and marked.region == requests[#requests].rect and marked.check(), "the refreshed region is marked")
check(marked.waveform == 3, "for GL16")
check(marked.first() == nil, "no first part when no pixel turned black")
pixels[4 * 16 + 5] = 0xFF000000
local area, waveform, finish = marked.first()
check(area.x == 4 and area.y == 4 and area.w == 4 and area.h == 2 and waveform == 1, "the new cue goes first, with DU, when one did")
finish()
check(pixels[4 * 16 + 5] == 0xFF000000, "and the new pixel is there after it")
mode = "around"
frame(wrapped, golden, "whole")
check(not marked.check(), "a new paint ends what the last one asked for")
mode = "ahead"
frame(wrapped, "11,4,5,2 0,6,16,4", "whole")
dim = 0
check(highlight(wrapped) and hm._selection_active and not hm._pending_boxes, "Only ahead at strength 0 is the usual highlight")
check(not hm._last_ahead and not requests[#requests].rect, "and refreshes the whole page")

-- The setting: Surrounding text -------------------------------------------------
local FocusDim = dofile(T.plugin() .. "/focusdim.lua")

local function store(values)
    local s = { values = values or {}, writes = 0 }
    function s:getSetting(k, d) if self.values[k] ~= nil then return self.values[k] end return d end
    function s:setSetting(k, v) self.values[k] = v; self.writes = self.writes + 1 end
    return s
end

-- Default and inversion.
local p = store()
check(FocusDim.dim(p) == 60 and FocusDim.visible(p) == 40, "unset: dim 60, 40 % visible")
check(FocusDim.label(p) == "40%", "unset: the label says 40%")
check(p.writes == 0, "reading writes nothing")

-- Saved values keep their meaning (migration is a no-op on the stored key).
for stored, shown in pairs{ [0] = "100% (normal text)", [5] = "95%", [55] = "45%", [100] = "0%" } do
    local s = store{ aligned_focus_dim = stored }
    check(FocusDim.visible(s) == 100 - stored and FocusDim.label(s) == shown, "stored dim " .. stored)
end
check(FocusDim.visible(store{ aligned_focus_dim = 140 }) == 0, "out of range clamps")
check(FocusDim.visible(store{ aligned_focus_dim = -5 }) == 100, "below the range clamps too")

-- Setting stores 100 − visible; the narrated sentence repaints at once.
local repaints = {}
local narrated = { fragment_id = "s-2" }
p.highlight_manager = { _aligned_sentence = narrated,
    highlightSentence = function(_, c, parsed) repaints[#repaints + 1] = { c, parsed, p.values.aligned_focus_dim } end }
check(FocusDim.setVisible(p, 70) and p.values.aligned_focus_dim == 30, "70 % visible is stored as dim 30")
check(#repaints == 1 and repaints[1][1] == narrated and repaints[1][2].sentences[1] == narrated and repaints[1][3] == 30, "the narrated sentence repaints once, after the write")
check(not FocusDim.setVisible(p, 70) and #repaints == 1, "same value: nothing")
check(FocusDim.setVisible(store(), 40), "the default written explicitly counts as a change")
p.highlight_manager._aligned_sentence = nil
check(FocusDim.setVisible(p, 100) and p.values.aligned_focus_dim == 0, "100 %: dim 0, the usual highlight")
check(#repaints == 1, "no sentence on screen: no repaint")

-- Steps go to the next multiple of 10 and stop at the ends.
local s = store{ aligned_focus_dim = 55 }
check(FocusDim.step(s, 1) and FocusDim.visible(s) == 50, "45 % up: 50 %")
check(FocusDim.step(s, -1) and FocusDim.visible(s) == 40, "50 % down: 40 %")
s = store{ aligned_focus_dim = 55 }
check(FocusDim.step(s, -1) and FocusDim.visible(s) == 40, "45 % down: 40 %")
s = store{ aligned_focus_dim = 0 }
check(not FocusDim.step(s, 1) and s.writes == 0, "100 % is the top")
check(FocusDim.step(s, -1) and FocusDim.visible(s) == 90, "100 % down: 90 %")
s = store{ aligned_focus_dim = 100 }
check(not FocusDim.step(s, -1) and FocusDim.step(s, 1) and FocusDim.visible(s) == 10, "0 % is the bottom, up from it is 10 %")

-- highlightmanager.lua reads an unset key as the same default.
rects = {{x=2,y=3,w=5,h=2}}
local function dimFor(values)
    hm.plugin = store(values)
    hm:clearHighlights()
    highlight(rects)
    return hm._focus_dim
end
check(dimFor({}) == FocusDim.DEFAULT_DIM, "highlightmanager: unset is dim 60, got " .. tostring(dimFor({})))
check(dimFor({ aligned_focus_dim = 0 }) == 0, "highlightmanager: a saved 0 stays off")
check(dimFor({ aligned_focus_dim = 35 }) == 35, "highlightmanager: a saved 35 is 35")


T.finish()
