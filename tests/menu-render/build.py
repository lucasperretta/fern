import gzip,stat,subprocess,sys,re,os
from pathlib import Path
B=Path(os.environ.get('KOBO_ARM_BUILDER') or sys.exit('build.py: set KOBO_ARM_BUILDER (run.sh does)')); K=Path(os.environ.get('KOREADER_STOCK', '/private/tmp/koreader-v2026.07.1'))
K=Path(os.environ.get('KOREADER_STOCK') or K)  # tests/setup-host.sh prints it; the path above is the local fallback
if not (K/'luajit').is_file(): sys.exit(f"build.py: no stock KOReader v2026.07.1 tree at {K}: set KOREADER_STOCK (tests/setup-host.sh prints it)")
here=Path(__file__).resolve().parent; P=Path(os.environ.get('KOBO_PATCHES', here.parent.parent/'patches')); A=Path(os.environ.get('KOBO_RENDER_ASSETS', here/'assets'))
sysr=B/'stock/x-tools/arm-kobov5-linux-gnueabihf/arm-kobov5-linux-gnueabihf/sysroot'
elf=os.environ.get('KOBO_LLVM_READELF', os.path.expanduser('~/Library/Android/sdk/ndk/27.0.12077973/toolchains/llvm/prebuilt/darwin-x86_64/bin/llvm-readelf'))
entries={}
def d(n): entries[n]=(stat.S_IFDIR|0o755,b'')
def f(n,src,mode=0o755): entries[n]=(stat.S_IFREG|mode,Path(src).read_bytes())
def tree(src,dst,skip=()):
    for root,dirs,files in os.walk(src):
        rel=os.path.relpath(root,src); base=dst if rel=='.' else dst+'/'+rel
        if any(s in base for s in skip): continue
        d(base)
        for x in files: f(base+'/'+x, os.path.join(root,x))
for n in ['proc','dev','tmp','lib','data','cache','mnt']: d(n)
f('init',B/'field/init'); f('luajit',K/'luajit')
for n in ['common','ffi','frontend','resources','libs','jit']: tree(K/n,n)
d('fonts'); tree(K/'fonts/noto','fonts/noto')
for n in ['defaults.lua','datastorage.lua','setupkoenv.lua','git-rev']: f(n,K/n)
tree(K/'data','data',skip=('dict','tessdata','hyph'))
tree(P,'patches')
for v in ('KOBO_RENDER_ICONS','KOBO_RENDER_SHELVES'):  # run.sh changes directory: a relative or wrong path would render without the art
    if os.environ.get(v) and not (Path(os.environ[v]).is_absolute() and Path(os.environ[v]).is_dir()): sys.exit(f"build.py: {v}={os.environ[v]} is not an absolute path to a directory")
if os.environ.get('KOBO_RENDER_ICONS'): tree(os.environ['KOBO_RENDER_ICONS'],'icons')  # user icons, e.g. the repo's icons/
if os.environ.get('KOBO_RENDER_SHELVES'): d('assets'); tree(os.environ['KOBO_RENDER_SHELVES'],'assets/home-backgrounds')  # Home shelf art, e.g. the repo's assets/home-backgrounds/
f('check.lua',Path(os.environ.get('KOBO_RENDER_SCRIPT', here/'render.lua'))); f('labels.lua',here/'labels.lua'); f('shelf.jpg',A/'shelf.jpg'); f('cover.jpg',A/'cover.jpg')
todo=[K/'luajit']+list((K/'libs').glob('*.so*'))+list((K/'common').glob('*.so*')); seen=set(); dirs=[K/'libs',sysr/'lib',sysr/'usr/lib']
while todo:
    cur=todo.pop()
    try: out=subprocess.check_output([elf,'-d',str(cur)],text=True,stderr=subprocess.DEVNULL)
    except Exception: continue
    for n in re.findall(r'Shared library: \[(.+?)\]',out):
        if n in seen: continue
        seen.add(n)
        path=next((x/n for x in dirs if (x/n).exists()),None)
        if path is None: print('missing',n); continue
        f('lib/'+n,path); todo.append(path)
f('lib/ld-linux-armhf.so.3',sysr/'lib/ld-linux-armhf.so.3')
entries['TRAILER!!!']=(0,b''); buf=bytearray()
for i,(n,(m,data)) in enumerate(entries.items()):
    nm=n.encode()+b'\0'; fields=[i+1,m,0,0,1,0,len(data),0,0,0,0,len(nm),0]
    buf.extend(('070701'+''.join(f'{v:08x}' for v in fields)).encode()+nm); buf.extend(b'\0'*(-len(buf)%4)); buf.extend(data); buf.extend(b'\0'*(-len(buf)%4))
(Path(os.environ.get('KOBO_RENDER_OUT', here))/'render.gz').write_bytes(gzip.compress(bytes(buf),compresslevel=1)); print('image',len(buf)//1048576,'MB',len(seen),'libs')
