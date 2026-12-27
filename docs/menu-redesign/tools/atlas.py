import json,re
from pathlib import Path
p=Path(__file__).resolve().parents[1]
s=(p/'tools/subscreens-base.html').read_text();ix=s.index('const pages=')+12
old,n=json.JSONDecoder().raw_decode(s[ix:]);d=json.loads((p/'full-plan-data.json').read_text())
worked=old[:20]
sheets=[
 ['Home','Library','Library',['Continue reading~Tides of Verdance','Recently opened','Collections & favorites','Browse annotations','Reading statistics'],'panel','','','Sort, Cloud and Sync are already in the footer.'],
 ['Reader','Book','This book',['Read aloud~Play','Chapters','Bookmarks & highlights','Find in book','Go to page','Navigation tools','Book details'],'panel','','','Home is in the status bar. Exit at the foot of the rail uses KOReader’s quit action.']
]+worked
for x in d['screens']:
 loc=list(x['path'])
 if loc==['Panel rail']:
  # Document the control once per host; the diagram displays it on the rail.
  host='Home' if x['host'].startswith('Home') else 'Reader'
  sheets.append([host,'Panel rail','Exit',['Return to native Kobo Home','× dismisses this panel'], 'panel','','','Exit uses the native quit action.'])
  continue
 panel='panel' in x['host'];host='Home' if x['host'].startswith('Home') or (x['host']=='Context menus' and loc[0]=='Library') else 'Reader'
 if x['host']=='Context menus' and len(loc)>1:loc[0]='Selection or book actions' if host=='Home' else 'Reader actions'
 title=loc[-1]
 rows=[r['label'] for r in x['rows']]
 if 'Audiobook' in loc:
  removed={'Hide progress bar during read-along','Hide control bar while playing',
           'Run device benchmark','Check for updates'}
  rows=['Lock Fern page margins' if row=='Lock KOReader page margins' else row
        for row in rows if row not in removed]
 if not rows:continue
 note=next((r['note'] for r in x['rows'] if r.get('note') and 'Hold' in r['note']), '')
 sheets.append([host,' › '.join(loc),title,rows,'panel' if panel else 'popup','','',note])
# Some source tree roots are indexes for the review, not additional device menus.
# Render their launch surface or real initial state rather than a menu of test cases.
for card in sheets:
    host, route, title, rows, kind, sample_type, sample, note = card
    if route in ('Home footer','Home status bar') and kind=='popup':
        card[5]='surface'
    elif route==title=='Library' and kind=='popup':
        card[5]='surface'
        card[7]='Long-press a book or enter selection mode to open its contextual actions.'
    elif route==title=='Reader' and kind=='popup':
        card[5]='surface'
        card[7]='Select text or tap a saved annotation to open its contextual actions.'
    elif route=='Panel rail':
        card[3]=['Continue reading~Tides of Verdance','Recently opened','Collections & favorites'] if host=='Home' else ['Read aloud~Play','Chapters','Bookmarks & highlights']
        card[2]='Library' if host=='Home' else 'This book'
        card[7]='Exit stays at the foot of the rail.'
    elif route.startswith('Choose headphones'):
        state=route.split(' › ')[-1]
        screens={
          'Choose headphones':('Choose headphones',['AirPods Max~Paired','AirPods Pro~Paired','Scan for headphones'],'Select a pair to play this sentence.'),
          'Play this sentence':('Choose headphones',['AirPods Max~Paired','AirPods Pro~Paired','Scan for headphones'],'Select a pair to play this sentence.'),
          'Connection in progress':('Connecting headphones',['Cancel'],'AirPods Max · Checking the stereo audio connection…'),
          'Stereo unavailable':('Stereo audio unavailable',['Retry','Choose another pair','Cancel'],'AirPods Max · No usable stereo route.'),
          'No known devices':('Choose headphones',['Scan for headphones'],'No headphones found. Put your headphones in pairing mode.'),
          'Manual playback entry':('Choose headphones',['AirPods Max~Paired','AirPods Pro~Paired','Scan for headphones'],'Connect headphones, then press Play when you’re ready.'),
          'Bluetooth unavailable':('Bluetooth unavailable',['Close'],'Could not turn on Bluetooth. Check the radio in Kobo Home.'),
        }
        if state in screens:
            card[2],card[3],card[6]=screens[state]
            card[5]='message'
# Truly identical paths/actions get one card even when two flows reuse them.
seen=set();cards=[]
for card in sheets:
 k=(card[0],card[1],card[2],tuple(card[3]),card[4])
 if k not in seen:seen.add(k);cards.append(card)
# Use the same icon paths and image assets as the earlier interactive reader.
import base64
import io
from PIL import Image,ImageDraw
panel=(p/'panel.html').read_text()
def take_json(source,token):
    return json.JSONDecoder().raw_decode(source.split(token,1)[1])[0]
assets=take_json(panel,'const assets=')
def decode_image(url):
    return Image.open(io.BytesIO(base64.b64decode(url.split(',',1)[1]))).convert('RGB')
grain=Image.open(p.parents[1]/'assets/home-backgrounds/shelf-wood-grain.jpg').convert('RGB').resize((680,774))
shelves=Image.blend(Image.new('RGB',grain.size,'#eee8d8'),grain,.5)
draw=ImageDraw.Draw(shelves)
for shelf in range(4):
    y=(shelf+1)*193-2
    draw.rectangle((0,y,680,y+3),fill='#987c5d')
for i,url in enumerate(assets['covers']):
    cover=decode_image(url)
    cover.thumbnail((113,171),Image.Resampling.LANCZOS)
    col,row=i%5,i//5
    shelves.paste(cover,(int((col+.5)*136-cover.width/2), (row+1)*193-cover.height-2))
buf=io.BytesIO()
shelves.save(buf,'WEBP',quality=84,method=6)
shelf_url='data:image/webp;base64,'+base64.b64encode(buf.getvalue()).decode()
variables={'shelves':shelf_url,'status-home':assets['home'],'status-reader':assets['reader'],'footer':assets['footer'],'cover':assets['covers'][0]}
css=':root{'+''.join('--'+k+':url("'+v+'");' for k,v in variables.items())+'}\n'+(p/'tools/atlas-visual.css').read_text()
icon_code=panel[panel.index('const paths = '):panel.index('const assets=')]+panel[panel.index('const extra='):panel.index('const esc=')]
s=s[:ix]+json.dumps(cards,ensure_ascii=False,separators=(',',':'))+s[ix+n:]
s=re.sub(r', art=\{.*?\}; const \$=', ';const $=',s,count=1,flags=re.S)
s=s[:s.index('const railPaths=')]+icon_code+(p/'tools/atlas-visual.js').read_text()+s[s.index('function render()'):]
s=s.replace('Subscreen design sheets','Kobo menu plan').replace('Browse the screens together.', 'Open a design to inspect its controls.').replace('the remaining sheets lay out the known menu groups and their named children','the remaining sheets show the menu groups, nested settings, format choices and contextual states')
s=s.replace('</style>',css+'</style>')
(p/'complete-preview.html').write_text(s)
print(len(cards), 'illustrated screens')
