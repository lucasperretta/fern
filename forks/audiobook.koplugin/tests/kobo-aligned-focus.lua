-- Run with Lua 5.1 and the patched plugin directory as the first argument.
local root = assert(arg[1]) .. "/"
local requests = {}
local noop = function() end
local page, pos = 1, 1
local screen = { getWidth=function() return 16 end, getHeight=function() return 12 end, scaleBySize=function(_,v) return v end }
local manager = {setDirty=function(self,_,mode,rect)
  assert(self.refresh_counted, "a sentence refresh must never advance the periodic flash counter")
  requests[#requests+1]={mode=mode,rect=rect}
end}
package.loaded.device = {screen=screen}
package.loaded["ffi/blitbuffer"] = {}
package.loaded["ui/geometry"] = {new=function(_,v) return v end}
package.loaded["ui/uimanager"] = manager
package.loaded["audiobook_gettext"] = function(s) return s end
package.loaded.logger = {dbg=noop,info=noop,warn=noop}
package.loaded["ui/time"] = {}
package.loaded["ui/widget/infomessage"] = {}
package.loaded["ui/event"] = {}
local dim, mode = 55, nil
local rects = {}
local doc = {getCurrentPage=function() return page end, getCurrentPos=function() return pos end,
  clearSelection=noop, getTextFromXPointers=function() return "one" end,
  getScreenBoxesFromPositions=function() return rects end}
local docview = {footer_visible=true, footer={getHeight=function() return 2 end},
  registerViewModule=noop}
local hm = dofile(root .. "highlightmanager.lua"):new{
  ui={document=doc, view=docview, rolling={current_header_height=1}, dialog={}},
  style="invert", plugin={getSetting=function(_,k,d)
    if k=="aligned_focus_dim" then return dim end
    if k=="aligned_focus_mode" then return mode end
    if k=="aligned_focus_day_waveform_trial" then return true end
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
assert(highlight(boxes))
assert(requests[#requests].mode=="partial" and not requests[#requests].rect)
-- Pixel union check, including clipped ends, two wrapped lines, partial
-- overlap, shifted view origin, and header/visible footer exclusion.
local cells = {}
local function check_paint(darkness)
  cells = {}
  local bb = {lightenRect=function(_,x,y,w,h,strength)
    assert(w>0 and h>0 and x>=4 and y>=3 and x+w<=20 and y+h<=12)
    assert(strength==darkness/100)
    for row=y,y+h-1 do for col=x,x+w-1 do
      local key=col..","..row; assert(not cells[key]); cells[key]=true
    end end
  end}
  hm:_paintOverlay(bb,4,2)
  for row=0,11 do for col=0,15 do
    local faded=darkness>0 and row>=1 and row<10
    for _,b in ipairs(rects) do
      if col>=b.x and col<b.x+b.w and row>=b.y and row<b.y+b.h then faded=false end
    end
    assert(faded==not not cells[(col+4)..","..(row+2)],col..","..row)
  end end
end
check_paint(55)
assert(highlight({{x=5,y=4,w=2,h=2}}))
assert(requests[#requests].rect and requests[#requests].mode=="partial")
local ms=dofile(root.."mediasync.lua"):new{highlight_manager=hm}
ms.state=ms.STATE.PLAYING
ms._current_sentence_idx=1
ms._findSentenceAtTime=function() return 1 end
ms._publishPlayState=noop
ms._refreshPlaybackTimeUi=noop
ms:pause()
assert(ms.state==ms.STATE.PAUSED)
check_paint(55)
dim=85
assert(highlight(rects))
assert(not requests[#requests].rect)
check_paint(85)
page=2
hm:_paintOverlay({lightenRect=function() error("stale mask") end},0,0)
assert(not hm._pending_boxes and not requests[#requests].rect)
assert(highlight(boxes))
assert(not requests[#requests].rect)
check_paint(85)
pos=pos+2
hm:_paintOverlay({lightenRect=function() error("stale scroll position") end},0,0)
assert(not hm._pending_boxes)
assert(highlight(boxes))
hm.ui.rolling.rendering_hash=42
hm:_paintOverlay({lightenRect=function() error("stale layout") end},0,0)
assert(not hm._pending_boxes)
assert(highlight(boxes))
assert(not highlight({{x=35,y=20,w=2,h=4}}))
assert(not hm._pending_boxes and not requests[#requests].rect)
assert(highlight(boxes))
hm:clearHighlights()
assert(not hm._pending_boxes and not hm._aligned_sentence and not requests[#requests].rect)
dim=0
assert(highlight(boxes))
assert(hm._selection_active and not hm._pending_boxes)

-- Exact rectangles and ordering recorded from the original All around mask.
local wrapped = {{x=6,y=0,w=8,h=3}, {x=1,y=4,w=5,h=2}, {x=8,y=4,w=3,h=2}}
local low = {{x=6,y=8,w=8,h=5}}
local previous = {}
local function frame(lines, expected, refresh)
  assert(highlight(lines))
  local request = requests[#requests]
  local region = request.rect
  assert(request.mode == "partial" and not manager.refresh_counted)
  local actual = region and table.concat({region.x,region.y,region.w,region.h}, ",") or "whole"
  assert(actual == refresh, "refresh: " .. actual .. " instead of " .. refresh)
  local mask, pixels = {}, {}
  hm:_paintOverlay({lightenRect=function(_,x,y,w,h,opacity)
    assert(opacity == dim/100 and w>0 and h>0 and y>=3 and y+h<=12)
    x, y = x-4, y-2
    mask[#mask+1] = table.concat({x,y,w,h}, ",")
    for row=y,y+h-1 do for col=x,x+w-1 do
      local key = row*16+col
      assert(not pixels[key])
      pixels[key] = true
    end end
  end},4,2)
  assert(table.concat(mask," ") == expected, "mask: " .. table.concat(mask," "))
  if region then
    for y=0,11 do for x=0,15 do
      local key = y*16+x
      if previous[key] ~= pixels[key] then
        assert(x>=region.x and x<region.x+region.w and y>=region.y and y<region.y+region.h,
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

-- The optional grayscale trial gets the same region, and validates the
-- new paint before it can switch the waveform.
package.loaded.device.model = "Kobo_monza"
package.loaded["ffi/blitbuffer"].TYPE_BBRGB32 = 1
local gray = setmetatable({}, {__index=function() return {r=1,g=1,b=1} end})
screen.bb = {getType=function() return 1 end, getPixelP=function() return gray end,
  getBoundedRect=function(_,x,y,w,h) return x,y,w,h end, getPhysicalRect=function(_,...) return ... end}
docview.state, docview.highlight, docview.img_count, docview.view_mode = {drawn=true}, {}, 0, "page"
local trial
manager.getNthTopWidget = function() return hm.ui.dialog end
manager.preferUIForRegionalPartial = function(_,region,check) trial={region=region,check=check} end
frame({{x=1,y=4,w=3,h=2}}, "4,4,12,2 0,6,16,4", "4,4,7,2")
cue = {fragment_id="s-4",text="one"}
frame({{x=4,y=4,w=4,h=2}}, "8,4,8,2 0,6,16,4", "4,4,4,2")
assert(trial and trial.region == requests[#requests].rect and trial.check())
mode = "around"
frame(wrapped, golden, "whole")
assert(not trial.check())
mode = "ahead"
frame(wrapped, "11,4,5,2 0,6,16,4", "whole")
dim = 0
assert(highlight(wrapped) and hm._selection_active and not hm._pending_boxes)
assert(not hm._last_ahead and not requests[#requests].rect)
print("Passed focus mask, wrap, clipping, pause, strength, partial refresh, navigation, reflow, stop and stock style tests.")
