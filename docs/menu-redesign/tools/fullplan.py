from pathlib import Path
from collections import defaultdict
import json, html,re
p=Path(__file__).resolve().parents[1]
def load(f):return json.loads((p/f).read_text())
inventory=load('inventory.json')
leaves=defaultdict(list)
for f in ['nested.json','supplement.json']:
 if (p/f).exists():
  for n in load(f):leaves[n['key']].append(n['path'])
formats={}
if (p/'format-choices.json').exists():
 for n in load('format-choices.json'):formats[(n['key'],n['format'])]=n
pages={}
def page(host,parts):
    k=(host,*parts)
    if k not in pages:pages[k]={}
    return pages[k]
def add(host,path,label,target=None,note=None):
    rows=page(host,path); current=rows.setdefault(label,{'label':label})
    if target:current['target']=target
    if note:current['note']=note
def chain(host,parts):
    for n in range(1,len(parts)):
        add(host,parts[:n],parts[n],(host,*parts[:n+1]))
def expand(host,parts,items):
    page(host,parts);chain(host,parts)
    for i in items:add(host,parts,i)
for g in inventory['groups']:
 host={'home':'Home panel','reader':'Reader panel'}[g['host']]
 parts=g['destination'].split(' › ')
 # Format-specific pages share the Text rail.
 if parts[0].startswith('Text · '):parts=['Text',parts[0].split(' · ')[1]]
 page(host,parts);chain(host,parts)
 for i in g['items']:
    label=i['label']; key=i['id']; path=parts if label.lower()==parts[-1].lower() else parts+[label]
    if len(path)>len(parts):add(host,parts,label,note=i.get('hold'))
    for raw in leaves.get(key,[]):
        names=list(raw)
        if names and names[0].casefold()==label.casefold():names=names[1:]
        if not names:continue
        full=path+names
        chain(host,full)
    fmt='EPUB' if 'EPUB' in g['destination'] else 'PDF' if 'PDF' in g['destination'] else None
    choice=formats.get((key,fmt))
    if choice:
        add(host,parts,label,(host,*path),note=choice.get('note'))
        expand(host,path,choice['choices'])
expand('Home panel',['Settings','Library','Cover grid layout'],
       ['Portrait or Landscape','Columns','Rows','Cover spacing','Side margins','Crop tolerance',
        'Show current book','Hardcover','Swipe vertically to turn pages'])
for host in ('Home panel','Reader panel'):
    cover=['Live preview','Around the cover','Blur','Blend sides','Cover shadow','Cropping','AI setup']
    if host=='Reader panel':cover.append('Always crop this book')
    expand(host,['Settings','Sleep & power','Sleep screen','Sleep screen cover'],cover)
for g in inventory.get('direct_surfaces',[]):expand('Home shortcuts',g['surface'].split(' › '),g['items'])
# Plain names for the preview states of each context sheet (anchor ids in actions.json).
STATES={
 'text':'passage','textMore':'passage','textTools':'passage','word':'single word','wordMore':'single word',
 'link':'link','handmade':'Handmade TOC editing','note':'saved note','highlight':'saved highlight',
 'savedMore':'saved highlight','savedSelection':'saved highlight','boundaries':'saved highlight',
 'dictionary':'dictionary lookup','dictMore':'dictionary lookup','wiki':'lookup','translation':'lookup',
 'extended':'select mode','plugin':'plugin actions','ready':'narration ready',
 'multi':'several books','collections':'several books','status':'several books','chosen':'several books',
 'bulkMore':'several books','annotations':'several books','bulkFiles':'several books',
 'book':'local book','details':'local book','series':'local book','bookMore':'local book','fileOne':'local book','cover':'local book',
 'clipboard':'file on the clipboard','downloads':'server book','cloudDetails':'server book',
 'downloading':'downloading','transfer':'transfer list',
 'more':'Home footer','folders':'Home footer','sort':'Home footer',
 'sync':'signed in','signedout':'signed out','loginHelp':'signed out','offline':'offline',
 'syncfail':'server unreachable','syncretry':'saved catalog available','syncing':'refreshing','synced':'up to date',
}
# Preview sample titles and words, shown as examples.
SAMPLES={'Tides of Verdance':'Example book','Tides of Ember':'Example server book','Tides of Glass':'Example book 2','shore':'Example word','2 books selected':'N books selected'}
def sample(x):return SAMPLES.get(x,x)
for name,fn in [('Context menus','actions.json'),('Headphone picker','headphones.json')]:
 for g in load(fn)['groups']:
    state=g['anchor'].split('/')[-1]
    title=sample(g['destination'].split(' › ')[-1])
    parts=[('Reader' if g['host']=='reader' else 'Library'),title+' ('+STATES[state]+')'] if name=='Context menus' else ['Choose headphones',title]
    expand(name,parts,[sample(i['label']) for i in g['items']])
    if not g['items']:add(name,parts,'Book or account details',note='Information view. Back returns to the originating popup.')
# Explicit first screens and book-supplied rows, which stock order identifiers do
# not enumerate until a particular document or audio track is open.
expand('Reader panel',['Book','Chapters'],['Current chapter marker','Chapter list from the open book','Select a chapter to jump','No table of contents available'])
for dest,labels in [('Speed',['Current speed, − and + by 0.05× (hold: 0.1×)','Scale from 0.5× to 3× in 0.05× steps','Quick speeds (tap to set; the page stays open)','Save the current speed as a quick speed','Edit quick speeds (two to eight; reset to defaults)','Time left at this speed (when the book length is known)','Show on the corner player']),('Sleep timer',['Hours','Minutes','Start timer','Cancel active timer']),('Chapters',['Current track','Tracks or chapters from the active audiobook','Select a track to seek'])]:
    expand('Reader panel',['Audio',dest],labels)
add('Reader panel',['Audio'],'Speed',note='Inline − / + by 0.05×; usable while narration is stopped. The name opens the Playback speed page.')
add('Reader panel',['Audio'],'Surrounding text',note='Inline − / + by 10 %: how visible the text around the narrated sentence is.')
add('Reader panel',['Audio'],'Dim text',note='All around (default) or Only ahead. Both use the visibility set by Surrounding text.')
add('Reader panel',['Audio'],'Page buttons control audio',note='On by default: while the player is in front, a page button runs the Button press action as it goes down, Sentence by default; a hold runs the Button hold action only with Act on button down off.')
add('Reader panel',['Book'],'Play or pause original narration',note='Visible for a linked, playable audiobook. Resume the current passage or select headphones if required.')
for dest,rows in [('Library',['Continue reading','Recently opened','Collections & favorites','Browse annotations','Reading statistics']),('Book',['Play or pause original narration','Chapters','Bookmarks & highlights','Find in book','Go to page','Navigate','Book details']),('Audio',['Speed','Surrounding text','Dim text','Sleep timer','Chapters','Page buttons control audio','Audiobook'])]:
    entries=page('Home panel' if dest=='Library' else 'Reader panel',[dest])
    entries.update({}) 
    ordered={k:entries[k] for k in rows if k in entries}
    ordered.update(entries)
    entries.clear();entries.update(ordered)
# Stock labels that read as truncated out of their menu.
LABELS={'except on the second page of a new chapter':('Except on the second page of a new chapter','refines Always flash on chapter boundaries'),
 'Stretch to fit screen (with limit':('Stretch to fit screen (with limit: N %)',None)}
for rows in pages.values():
 if any(old in rows for old in LABELS):
  items=list(rows.items());rows.clear()
  for label,r in items:
   if label in LABELS:
    label,note=LABELS[label];r['label']=label
    if note:r['note']=note
   rows[label]=r
# Leaves at the end of a path are rows, not one-control empty pages.
for rows in pages.values():
 for r in rows.values():
    if r.get('target') not in pages:r.pop('target',None)
# Include overview cards that show the quick controls encountered before the detailed menu tree.
overview=[
('Home panel','Library','Continue reading · Recently opened · Collections & favorites · Browse annotations · Reading statistics'),
('Home panel','Settings','Library · Screen · Connections · Audio · Theme & colors · Controls · Sleep & power · Language, time & units · Advanced'),
('Home panel','More','Reading tools · Libraries & services · Maintenance · Plugins (when present) · Help & about · Power options'),
('Reader panel','Book','Play or pause original narration · Chapters · Bookmarks & highlights · Find in book · Go to page · Navigation tools · Book details'),
('Reader panel','Text','EPUB: font, size, line spacing and margins. PDF: zoom, cropping, contrast and reflow. Advanced controls follow the active format.'),
('Reader panel','Audio','Speed · Surrounding text · Dim text · Sleep timer · Chapters · Page buttons control audio · Narration settings'),
('Reader panel','Settings','Screen · Reading · Connections · Theme & colors · Controls · Sleep & power · Language, time & units · Advanced'),
('Reader panel','More','Library · Dictionaries & translation · Reading tools · Libraries & services · Maintenance · Plugins (when present) · Help & about · Power options'),
]
# Root groups without direct stock entries still have visible parent pages.
for host,root,_ in overview:page(host,[root])
descriptions={
 'Home panel':'Swiping from either edge on Home opens the panel. Its left rail stays attached to the status bar. Continue reading opens the book directly. Sort, Cloud and Sync stay in the footer.',
 'Reader panel':'Either edge (tap or swipe) and the Menu key open this top-attached panel; it replaces the stock top menu and bottom dialog gestures. The status-bar Home control closes the reader once and returns to Home. A panel Back changes one level.',
 'Home shortcuts':'Home footer and status actions retain their existing positions. Sort applies the chosen order and closes. Cloud toggles server books. Folder commands retain the current folder as their target.',
 'Context menus':'A long press acts on the touched passage or book. Floating sheets retain the selection, and reveal only actions supported by the current file, selection, account and plugins.',
 'Headphone picker':'A ready stereo route plays the double-tapped sentence directly. Otherwise one sheet offers saved headphones, Scan and Cancel. Retry uses the selected pair. Choosing another pair returns to the list. Manual Bluetooth management never starts narration.',
}
host_order=list(descriptions)
def idof(k):return 'p'+str(keys.index(k))
keys=sorted(pages,key=lambda k:(host_order.index(k[0]),k[1:]))
out=[{'id':idof(k),'host':k[0],'path':k[1:],'rows':[dict(r,**({'target':idof(r['target'])} if 'target'in r else {})) for r in v.values()]} for k in keys for v in [pages[k]]]
def esc(x):return html.escape(x)
md=['# Kobo menu redesign','', '## Entry points and controls','','The narrow rail pairs each category icon with a small caption below it. The active category also has a visible selection mark, and the panel heading names the current screen. The icon and caption share one full-width tap target. **Exit** is a compact, labeled control at the foot of the attached rail on Home and in the reader, including subscreens. It invokes the existing native Exit action and preserves any configured confirmation. The × dismisses only the panel. The reader’s status-bar Home returns to the library through the normal book-close path.','']
for h in host_order:md+=['**'+('Choose a device' if h=='Headphone picker' else h)+'.** '+descriptions[h],'']
md+=['## First screens','']+[f'- **{h} → {s}.** {a}' for h,s,a in overview]
md+=['','## Complete destination tree','', 'Each path below is a screen or submenu. The bullets are its controls. Repeated destinations under Home and Reader show the two entry paths to the same setting. Values supplied by the device, book or account use live lists.','']
for d in out:
 md+=['### '+' → '.join([d['host'],*d['path']]),'']+['- '+r['label']+(' — '+r['note'] if r.get('note') else '') for r in d['rows']]+['']
md+=['## How the plan is wired','','1. The panel binds this hierarchy to the registered KOReader actions (`patches/KoboMenuPanel.lua` with the generated `patches/kobo-menu-plan.lua`) and keeps their enabled, visible, hold and per-book default behavior. Registered actions the plan does not place, such as a newly installed plugin\'s, appear under More → Plugins with their native children.','2. Panel branches render in place, attached to the existing status bar. The panel replaces the stock top menu at Home and in a book; the direct footer controls stay.','3. The contextual sheets keep their originating selection, book, download job or headset, and each row keeps the native callback, enabled state, hold action and confirmation.','4. Before installing a panel change, run the checks and install steps in *Before installing a panel change* in the [menu redesign README](README.md#-changing-the-panel).','', '## Availability','','The installed book, dictionaries, voices, networks, devices and plugins supply live lists. Those entries vary. Native value editors retain their range, custom values and long-press defaults. The catalog records source-backed screens; it is not a physical-device test.','','## Outside the Libra Colour menu','','These upstream controls were excluded or are conditional in the source audit:','']
for x in inventory['excluded']:md.append('- '+x['host']+' · '+x['id']+' · '+x['reason'])
(p/'FULL-PLAN.md').write_text('\n'.join(md)+'\n')
(p/'full-plan-data.json').write_text(json.dumps({'screens':out,'overview':overview,'descriptions':descriptions},ensure_ascii=False,separators=(',',':')))
print(len(out),'screens and nested paths;',sum(len(x['rows']) for x in out),'rows')
