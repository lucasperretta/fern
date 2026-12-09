import base64,re,pathlib
import os
here=pathlib.Path(os.environ.get('KOBO_RENDER_OUT', pathlib.Path(__file__).resolve().parent))
log=(here/'render.log').read_text(errors='replace')
for line in log.splitlines():
    if line.startswith('KOBO_STEP') or line.startswith('KOBO_ERROR') or line.startswith('KOBO_TEST') or 'Error' in line or 'error' in line[:80]:
        print(line[:400])
(here/'out').mkdir(exist_ok=True)
for m in re.finditer(r'KOBO_PNG_BEGIN (\S+)\n(.*?)\nKOBO_PNG_END',log,re.S):
    data=re.sub(r'\s','',m.group(2))
    (here/'out'/(m.group(1)+'.png')).write_bytes(base64.b64decode(data)); print('png',m.group(1))
