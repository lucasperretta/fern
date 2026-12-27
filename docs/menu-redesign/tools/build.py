from pathlib import Path
import base64,json,re
p=Path(__file__).resolve().parents[1]
groups=json.loads((p/'inventory.json').read_text())['groups']
nested=json.loads((p/'nested.json').read_text())+json.loads((p/'supplement.json').read_text())
removed={'Hide progress bar during read-along','Hide control bar while playing',
         'Run device benchmark','Check for updates'}
nested=[row for row in nested if row['key']!='audiobook' or row['path'][-1] not in removed]
for row in nested:
    if row['key']=='audiobook' and row['path'][-1]=='Lock KOReader page margins':
        row['path'][-1]='Lock Fern page margins'
for group in groups:
    for item in group['items']:
        if item['label'] == 'Exit KOReader':
            item['label'] = 'Exit'
formats=json.loads((p/'format-choices.json').read_text())
for g in groups:
    for i in g['items']:
        paths=[' › '.join(x['path']) for x in nested if x['key']==i['id']]
        for spec in formats:
            if spec['key']==i['id'] and spec['format'] in g['destination']:paths.extend(spec['choices'])
        if paths:i['children']=list(dict.fromkeys(paths))
def context(file):
    if not (p/file).is_file():return []
    d=json.loads((p/file).read_text())
    return [dict(g,host='context') for g in d.get('groups',[])]
groups+=context('actions.json')+context('headphones.json')
frames={k:base64.b64encode((p/(k+'.html')).read_bytes()).decode() for k in ('panel','actions','headphones') if (p/(k+'.html')).exists()}
js=re.search(r'\bscenes\s*=\s*\{(.*?)\}',(p/'actions.html').read_text(),re.S)[1]
scenes=[[v,'view='+k] for k,v in re.findall(r"(\w+):\s*'([^']+)'",js)]
def j(x):return json.dumps(x,ensure_ascii=False,separators=(',',':')).replace('</','<\\/')
s=(p/'tools/gallery-template.html').read_text().replace('FRAME_BYTES',j(frames)).replace('DESIGN_GROUPS',j(groups)).replace('CONTEXT_NAMES',j(scenes))
(p/'gallery.html').write_text(s)
