from pathlib import Path
import re, hashlib, tarfile, concurrent.futures, subprocess
work = Path(__file__).resolve().parent
base_dir = work / 'base/thirdparty'
dependencies = ['freetype2', 'harfbuzz', 'libunibreak', 'fribidi', 'libjpeg-turbo', 'libpng', 'libwebp', 'lunasvg', 'md4c', 'utf8proc', 'xxhash', 'zlib', 'zstd', 'luajit']

def get(dependency):
    target = work / 'sources' / dependency
    if target.is_dir():
        return
    target.parent.mkdir(exist_ok=True)
    recipe = (base_dir / dependency / 'CMakeLists.txt').read_text()
    method, pin, url = re.search('DOWNLOAD (URL|GIT) (\\S+)\\s+(https?://\\S+)', recipe).groups()
    if method == 'GIT':
        repo = url.rstrip('/').removesuffix('.git').removeprefix('https://github.com/')
        url = f'https://codeload.github.com/{repo}/tar.gz/{pin}'
    archive = work / (dependency + '.tar')
    subprocess.run(['curl', '-fsSL', '--retry', '2', '--max-time', '90', url, '-o', str(archive)], check=True)
    if method == 'URL' and hashlib.md5(archive.read_bytes()).hexdigest() != pin:
        raise RuntimeError(dependency + ' checksum')
    target.mkdir()
    subprocess.run(['tar', '-xf', str(archive), '-C', str(target), '--strip-components', '1'], check=True)
    print(dependency, pin, flush=True)
with concurrent.futures.ThreadPoolExecutor(6) as pool:
    list(pool.map(get, dependencies))
