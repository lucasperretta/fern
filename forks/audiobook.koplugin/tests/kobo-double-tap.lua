local root = assert(arg[1])
local function noop() end
local device = {isTouchDevice=function() return true end}
package.loaded["ui/widget/container/widgetcontainer"]={extend=function(_, t) return t end}
package.loaded.logger = {warn=noop}
package.loaded.audiobook_gettext = function(s) return s end
local plugin=dofile(root.."/main.lua")
for i=1,30 do
    local n=debug.getupvalue(plugin.onReaderReady,i)
    if n=="Device" then debug.setupvalue(plugin.onReaderReady,i,device) end
end
local function app(aligned, enabled)
    local document={getXPointer=function() return "/body/DocFragment[1]/body" end}
    local ui={
        document=document, disable_double_tap=true, rolling={},
        view={screenToPageTransform=function(_,p) return p end},
        registerTouchZones=function(self,z) self.zone=z[1] end,
    }
    return setmetatable({
        ui=ui, media_sync={}, _init_ok=true,
        getSetting=function(_,k) return k=="double_tap_aligned_play" and enabled or false end,
        _hasMediaOverlays=function() return aligned end,
        _normalizeSelText=function(_,s) return s or "" end,
    }, {__index=plugin})
end
local plain=app(false,true); plain:onReaderReady(); assert(plain.ui.disable_double_tap and not plain.ui.zone)
local optout=app(true,false); optout:onReaderReady(); assert(optout.ui.disable_double_tap and not optout.ui.zone)
local a=app(true,true); a:onReaderReady()
assert(a.ui.zone and not a.ui.disable_double_tap and a.ui.zone.ges=="double_tap")
local requested
a.startAlignedAudioFromSelection=function(_,s) requested=s end
local parser={_spine_hrefs={"toc.xhtml","chapter001.xhtml","chapter002.xhtml"}}
local xp="/body/DocFragment[2]/body/p[6]/span[1]/em/text().3"
local tap={pos={x=45,y=200,w=0,h=0}}
a.ui.document.getWordFromPosition=function(_,p,undrawn)
    assert(undrawn and p==tap.pos)
    return {word="he",pos0=xp,pos1=xp,sbox={contains=function(_,pos) return pos.x>=44 and pos.x<54 and pos.y>=190 and pos.y<205 end}}
end
assert(a.ui.zone.handler(tap)); assert(requested.tapped_word and requested.pos0==xp)
tap.pos.x=12; requested=nil; assert(not a.ui.zone.handler(tap) and not requested)
local function cue(doc,path,id)
 return {text_doc="OEBPS/xhtml/"..doc,elem_path=path,fragment_id=id,text="he",audio_path="chapter.m4a"}
end
local e1=cue("toc.xhtml","body/p[6]/span","s1")
local e2=cue("chapter001.xhtml","body/p[6]/span","s1")
local e3=cue("chapter001.xhtml","body/p[7]/span","s2")
local all={e1,e2,e3}
local function selectAt(pos,spine)
 return a:_matchSmilEntryFromSelection({pos0=pos,text="he",tapped_word=true},all,spine or parser)
end
assert(selectAt(xp)==e2)
assert(selectAt("/body/DocFragment[2]/body/p[6]/span/text()[2].3")==e2)
assert(selectAt("/body/DocFragment[2]/body/p[7]/span/text().1")==e3)
assert(selectAt("/body/DocFragment[2]/body/p[99]/span/text().1")==nil)
assert(selectAt("/body/DocFragment[3]/body/p[6]/span/text().1")==nil)
assert(selectAt("/body/DocFragment[2]/body/p[99]/span[@id='s1']/text().1")==e2)
assert(selectAt("/body/DocFragment/body/p[6]/span/text().1")==e1)
assert(selectAt(xp,{_spine_hrefs={"chapter001.xhtml","chapter001.xhtml"}})==nil)
all[#all+1]=cue("chapter001.xhtml","body/p[6]/span","s3")
assert(selectAt(xp)==nil)
print("Double-tap: scoped registration, non-drawing hit-test, matching, repeated words, duplicate IDs, ambiguous/no-match cases passed.")
