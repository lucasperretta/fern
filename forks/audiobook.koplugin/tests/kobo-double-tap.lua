-- run-host:
-- covers: forks/audiobook.koplugin/main.lua
-- tier: read-along
-- Double tap a word to play its narration: the touch zone is there only for a read-along book with the setting on,
-- the tap must be on the word itself, and the word's place in the book picks the cue: its document and element,
-- never the same word elsewhere, and none when the place is not certain.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check = T.check
T.koreader()
package.loaded.logger.warn = function() end -- the plugin's log
T.module("audiobook_gettext", function(s) return s end)
local plugin = dofile(T.plugin() .. "/main.lua")
T.upvalue(plugin.onReaderReady, "Device", {isTouchDevice=function() return true end})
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
local plain=app(false,true); plain:onReaderReady(); check(plain.ui.disable_double_tap and not plain.ui.zone, "a book without narration: no zone")
local optout=app(true,false); optout:onReaderReady(); check(optout.ui.disable_double_tap and not optout.ui.zone, "the setting off: no zone")
local a=app(true,true); a:onReaderReady()
check(a.ui.zone and not a.ui.disable_double_tap and a.ui.zone.ges=="double_tap", "a read-along book: a double tap zone")
local requested
a.startAlignedAudioFromSelection=function(_,s) requested=s end
local parser={_spine_hrefs={"toc.xhtml","chapter001.xhtml","chapter002.xhtml"}}
local xp="/body/DocFragment[2]/body/p[6]/span[1]/em/text().3"
local tap={pos={x=45,y=200,w=0,h=0}}
a.ui.document.getWordFromPosition=function(_,p,undrawn)
    check(undrawn and p==tap.pos, "the word is looked up without drawing a selection")
    return {word="he",pos0=xp,pos1=xp,sbox={contains=function(_,pos) return pos.x>=44 and pos.x<54 and pos.y>=190 and pos.y<205 end}}
end
check(a.ui.zone.handler(tap), "a double tap on a word"); check(requested.tapped_word and requested.pos0==xp, "plays from that word")
tap.pos.x=12; requested=nil; check(not a.ui.zone.handler(tap) and not requested, "beside the word: nothing")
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
check(selectAt(xp)==e2, "the paragraph in the tapped document, not the same one in another")
check(selectAt("/body/DocFragment[2]/body/p[6]/span/text()[2].3")==e2, "a later text node of the element")
check(selectAt("/body/DocFragment[2]/body/p[7]/span/text().1")==e3, "the next paragraph")
check(selectAt("/body/DocFragment[2]/body/p[99]/span/text().1")==nil, "a paragraph without a cue")
check(selectAt("/body/DocFragment[3]/body/p[6]/span/text().1")==nil, "a document without cues")
check(selectAt("/body/DocFragment[2]/body/p[99]/span[@id='s1']/text().1")==e2, "an id wins over the position")
check(selectAt("/body/DocFragment/body/p[6]/span/text().1")==e1, "no number: the first document")
check(selectAt(xp,{_spine_hrefs={"chapter001.xhtml","chapter001.xhtml"}})==nil, "a document listed twice is not certain")
local twice={"OEBPS/xhtml/chapter001.xhtml","OEBPS/xhtml/chapter001.xhtml"}
check(selectAt(xp,{_spine_hrefs={"chapter001.xhtml","chapter001.xhtml"},_spine_paths=twice})==nil, "nor with its path, listed twice too")
local folders={"OEBPS/other/chapter001.xhtml","OEBPS/xhtml/chapter001.xhtml"}
check(selectAt(xp,{_spine_hrefs={"chapter001.xhtml","chapter001.xhtml"},_spine_paths=folders})==e2, "another file of that name in another folder")
all[#all+1]=cue("chapter001.xhtml","body/p[6]/span","s3")
check(selectAt(xp)==nil, "two cues on one element are not certain")
T.finish()
