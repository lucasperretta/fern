"""Collect submenu labels from the pinned KOReader snapshot for the design directory."""
import re,json
from pathlib import Path
from collections import defaultdict
OUT=Path(__file__).resolve().parents[1]
import argparse
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('stock', type=Path, help='Extracted pinned KOReader directory containing frontend and plugins')
STOCK=parser.parse_args().stock.resolve()
if not (STOCK/'frontend/ui/elements/reader_menu_order.lua').is_file():
    parser.error('Expected the pinned KOReader tree')
AUDIO=OUT.parents[1]/'forks/audiobook.koplugin'
# Menus built in their own factories retain their registered parent.
factories={'screen_rotation_menu_table':'screen_rotation','screen_dpi_menu_table':'screen_dpi','screen_eink_opt_menu_table':'screen_eink_opt','refresh_menu_table':'screen_eink_opt','waveform_level':'screen_eink_opt','screen_notification_menu_table':'screen_notification','screen_color_menu_table':'color_rendering','screensaver_menu':'screensaver','physical_buttons':'physical_buttons_setup','page_turns':'page_turns','menu_activate':'menu_activate','font_ui_fallbacks':'font_ui_fallbacks','page_overlap':'page_overlap','menu_keyboard_layout':'keyboard_layout','mass_storage':'mass_storage_settings','font_settings':'change_font'}
token=re.compile(r'''--\[(=*)\[.*?\]\1\]|--[^\n]*|\[(=*)\[.*?\]\2\]|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[{}]''',re.S)
assignment=re.compile(r'(?:menu_items|common_settings|common_info|common_exit)\.([A-Za-z_0-9]+)\s*=\s*$')
field=re.compile(r'^\s*([a-z_]+)\s*=',re.M)
quoted=r'"((?:[^"\\]|\\.)*)"'
def label(raw):
    m=re.search(r'(?:^|[,;\n])\s*text\s*=\s*(?:T\()?\s*(?:_\('+quoted+r'|C_\("[^"]+",\s*'+quoted+r')',raw)
    if not m and re.search(r'^\s*text_func\s*=',raw,re.M):
        body=re.split(r'(?:^|\n)\s*(?:help_text|callback|enabled_func|checked_func|hold_callback|sub_item_table)\s*=',raw.split('text_func',1)[1],1)[0]
        m=re.search(r'return\s+(?:T\()?\s*_\('+quoted,body)
    if not m:return None
    s=next((v for v in m.groups() if v is not None),'').replace(r'\"','"').replace('…','…').strip()
    if '\\n' in s or len(s)>120 or not s or s in ['Cancel','OK','Close']:return None
    return re.sub(r'\s*[:(]?\s*%[1-9].*$','',s).strip() or None
out=[]
def scan(p,root):
    s=p.read_text();stack=[];nodes=[]
    for m in token.finditer(s):
        t=m.group()
        if t=='{':
            scope=assignment.search(s[max(0,m.start()-110):m.start()])
            node={'begin':m.end(),'end':None,'parent':stack[-1] if stack else None,'scope':scope[1] if scope else None,'kids':[]}
            if stack: stack[-1]['kids'].append(node)
            nodes.append(node);stack.append(node)
        elif t=='}' and stack:
            stack.pop()['end']=m.start()
    for n in nodes:
        if n['end'] is None: continue
        pos=n['begin'];chunks=[]
        for k in n['kids']:
            if k['end'] is None:continue
            chunks.append(s[pos:k['begin']]);chunks.append('}');pos=k['end']+1
        chunks.append(s[pos:n['end']]); raw=''.join(chunks)
        n['name']=None
        if re.search(r'\b(?:callback|sub_item_table|sub_item_table_func|checked_func|hold_callback|enabled_func)\s*=',raw):
            n['name']=label(raw)
        if not n['name']:continue
        parent=n; names=[]; group=None
        while parent:
            if parent['scope']:
                group=parent['scope'];break
            if parent.get('name'):names.insert(0,parent['name'])
            parent=parent['parent']
        if not group and p.parent.name=='elements':group=factories.get(p.stem)
        if not group:
            line=s.count('\n',0,n['begin'])+1
            spans={'readerfooter':[(1079,2015,'status_bar')],'readertypography':[(60,580,'typography')],'readerfont':[(38,161,'change_font'),(659,890,'change_font')],'readerdictionary':[(506,615,'dictionary_settings')],'translator':[(346,435,'translation_settings')],'readerhighlight':[(886,935,'panel_zoom_options')],'manager':[(1006,1046,'network_before_wifi_action'),(1047,1080,'network_after_wifi_action')]}
            group=next((key for begin,end,key in spans.get(p.stem,[]) if begin<=line<=end),None)
        if not group or not names:continue
        if any(re.search(r'Android|Kindle|PocketBook|Cervantes|Kobo Elipsa|D-pad',x,re.I) for x in names):continue
        out.append(dict(key=group,path=names,source=str(p.relative_to(root)),line=s.count('\n',0,n['begin'])+1))
for f in [*(STOCK/'frontend').rglob('*.lua'),*(STOCK/'plugins').glob('*.koplugin/*.lua')]:
    if f.parent.name=='elements' or f.stem in ('translator','manager','readertypography','readerfooter') or 'menu_items.' in f.read_text():scan(f,STOCK)
# Explicit destinations for custom audiobook options assembled by several menu builders.
def audio(dest,labels,src='main.lua',line=719):
    for lab in labels.split('|'):
        out.append(dict(key='audiobook',path=[dest,lab],source='audiobook.koplugin/'+src,line=line))
audio('Playback','Play aligned/enriched audiobook|Play unaligned audiobook|Start music playlist|Start text-to-speech from current page|Audiobookshelf')
audio('Playback behavior','Keep playing when lid is closed|Pause reading when a menu opens',line=937)
audio('Narration focus','Highlight style|Dim text outside narrated sentence|Daytime narration refresh trial|Auto-advance pages|Highlight sentences|Highlight words|Group short cues|Double tap a word to play its narration|Follow narration page|Overlay sync offset',line=992)
audio('Player layout','Hide control bar while playing|Hide progress bar during read-along|Corner player opacity|Keep the audiobook bar|Lock KOReader page margins|Keep status bars during read-aloud|Large player bar|Arrange the bar’s buttons|Line-by-line view in the full-screen player',line=957)
audio('Sleep timer','Off|15 min|30 min|45 min|60 min|1 hour|2 hours|3 hours|Custom duration|Put device to sleep when timer ends',line=1198)
audio('Speech & voices','Engine|Voice|Language|Speech rate|Pitch|Volume|Word gap|Clause pause|Sentence pause|Paragraph pause|Download voices|Engine-specific settings','menubuilder.lua',58)
audio('Session recorder','Start or stop recording|Video FPS|Video scale|Video quality|Include audio in video file|Save separate audio files|Maximum screenshot interval',line=804)
audio('Maintenance','Generate bug report|Run device benchmark|Audiobook cache|Check for updates|About / Debug info',line=1385)
audio('Audiobookshelf','Server settings|Sign in|Browse libraries|Search library|Downloaded items|Play downloaded item|Remove download|Manual position sync','absbrowse.lua',94)
out=[row for row in out if row['key']!='ssh']
for label in ('Start SSH','Stop SSH','SSH status'):
    out.append(dict(key='ssh',path=[label],source='patches/2-local-ssh.lua',line=169))
seen=set();unique=[]
for row in out:
    key=(row['key'],tuple(row['path']))
    if key not in seen:unique.append(row);seen.add(key)
(OUT/'nested.json').write_text(json.dumps(unique,ensure_ascii=False))
print(len(unique),'named child paths')
