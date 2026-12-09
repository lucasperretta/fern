"""Compare the candidate's public and runtime interfaces with the official module."""
from pathlib import Path
import os
import re
import subprocess
import sys

WORK = Path(__file__).resolve().parent
STOCK = WORK / 'release/koreader'
TOOLCHAIN = WORK / 'stock/x-tools/arm-kobov5-linux-gnueabihf/arm-kobov5-linux-gnueabihf'
LIB_DIRS = [STOCK / 'libs', TOOLCHAIN / 'sysroot/lib', TOOLCHAIN / 'lib']
READELF = Path(os.environ['KOBO_LLVM_BIN']) / 'llvm-readelf'


def readelf(path, *arguments):
    return subprocess.check_output([READELF, *arguments, path], text=True)


def symbols(path):
    exports, imports = set(), set()
    for row in readelf(path, '--dyn-symbols', '-W').splitlines():
        fields = row.split()
        if len(fields) < 8 or not fields[0].rstrip(':').isdigit():
            continue
        bind, section, name = fields[4], fields[6], fields[7].replace('@@', '@')
        if section == 'UND' and bind != 'WEAK':
            imports.add(name)
        if section != 'UND' and bind in ('WEAK', 'GLOBAL'):
            exports.update((name, name.partition('@')[0]))
    return exports, imports


def fingerprint(path):
    exports, imports = symbols(path)
    dynamic = readelf(path, '-d')
    dependencies = re.findall(r'Shared library: \[(.+?)\]', dynamic)
    assert 'libkoreader-cre.so' in re.search(r'Library soname: \[(.+?)\]', dynamic)[1]
    assert 'Library rpath: [$ORIGIN:$ORIGIN/libs]' in dynamic
    header = readelf(path, '-h')
    elf_flags = int(re.search(r'Flags:\s+(0x[0-9a-f]+)', header)[1], 16)
    assert 'ELF32' in header and 'ARM' in header and (elf_flags & 0xff000600) == 0x05000400
    providers = set(symbols(STOCK / 'luajit')[0])
    for soname in dependencies:
        provider = next((base / soname for base in LIB_DIRS if (base / soname).exists()), None)
        if not provider:
            raise RuntimeError(f'Missing Kobo library {soname}')
        providers.update(symbols(provider)[0])
    unresolved = imports - providers
    if unresolved:
        raise RuntimeError(f'{path}: symbols unavailable on the Kobo: {sorted(unresolved)}')
    version = max(tuple(map(int, symbol.split('@GLIBC_')[1].split('.'))) for symbol in imports if '@GLIBC_' in symbol)
    print(f'{path}: {len(dependencies)} dependencies, {len(exports)} exports, glibc {version}, all symbols resolved')
    return dependencies, exports, version


if __name__ == '__main__':
    expected = fingerprint(STOCK / 'libs/libkoreader-cre.so')
    for name in sys.argv[1:]:
        if fingerprint(Path(name)) != expected:
            raise SystemExit(f'{name} differs from the official public or runtime interface')
