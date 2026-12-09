-- Run with Lua 5.1 and the patched plugin directory as the first argument.
local root = assert(arg[1]) .. "/"
local requests = {}
local noop = function() end
local page, pos = 1, 1
local screen = { getWidth=function() return 16 end, getHeight=function() return 12 end, scaleBySize=function(_,v) return v end }
local manager = {setDirty=function(_,_,mode,rect) requests[#requests+1]={mode=mode,rect=rect} end}
package.loaded.device = {screen=screen}
package.loaded["ffi/blitbuffer"] = {}
package.loaded["ui/geometry"] = {new=function(_,v) return v end}
package.loaded["ui/uimanager"] = manager
package.loaded["audiobook_gettext"] = function(s) return s end
package.loaded.logger = {dbg=noop,info=noop,warn=noop}
package.loaded["ui/time"] = {}
package.loaded["ui/widget/infomessage"] = {}
package.loaded["ui/event"] = {}
local dim = 55
local rects = {}
local doc = {getCurrentPage=function() return page end, getCurrentPos=function() return pos end,
  clearSelection=noop, getTextFromXPointers=function() return "one" end,
  getScreenBoxesFromPositions=function() return rects end}
local docview = {footer_visible=true, footer={getHeight=function() return 2 end},
  registerViewModule=noop}
local hm = dofile(root .. "highlightmanager.lua"):new{
  ui={document=doc, view=docview, rolling={current_header_height=1}, dialog={}},
  style="invert", plugin={getSetting=function(_,k,d) if k=="aligned_focus_dim" then return dim else return d end end}}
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
print("Passed focus mask, wrap, clipping, pause, strength, partial refresh, navigation, reflow, stop and stock style tests.")
