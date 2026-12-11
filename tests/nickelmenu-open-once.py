#!/usr/bin/env python3
"""Host test for the NickelMenu fork's one-shot open (menu_main_15505_open_once).

Builds the fork's flag helper (src/openonce.c) with the host C compiler and runs its
unit test (test/open_once_test.c) in a scratch folder: absent, fresh, stale and
future-dated flags, the once-per-process latch, bad paths, a directory or symlink at
the flag path, and a flag that can't be moved. Then checks that the library builds the
helper, that the tab code calls it, and that the Fern tab config sets the option.

Usage: tests/nickelmenu-open-once.py [NickelMenu checkout] [scratch folder]
"""
# run-host: {repo}/forks/NickelMenu {tmp}
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
FLAG = '/mnt/onboard/.adds/kobo-launch/open-fern-once'

failures = 0


def check(ok, message):
    global failures
    print(('ok    ' if ok else 'FAIL  ') + message)
    if not ok:
        failures += 1


def main():
    fork = Path(sys.argv[1]) if len(sys.argv) > 1 else REPO / 'forks' / 'NickelMenu'
    scratch = Path(sys.argv[2]) if len(sys.argv) > 2 else Path(tempfile.mkdtemp(prefix='nm-open-once-'))
    helper, unit = fork / 'src' / 'openonce.c', fork / 'test' / 'open_once_test.c'
    if not helper.is_file() or not unit.is_file():
        print(f'FAIL  {fork} has no src/openonce.c or test/open_once_test.c (NickelMenu fork without the open-once change)')
        return 1

    compiler = os.environ.get('CC') or shutil.which('cc') or shutil.which('gcc') or shutil.which('clang')
    if not compiler:
        print('FAIL  no C compiler (set CC)')
        return 1
    binary = scratch / 'open_once_test'
    build = subprocess.run([compiler, '-std=gnu11', '-Wall', '-Wextra', '-Werror', '-I', str(fork / 'src'),
                            str(helper), str(unit), '-o', str(binary)], capture_output=True, text=True)
    check(build.returncode == 0, 'helper and unit test compile with -Wall -Wextra -Werror'
          + ('' if build.returncode == 0 else ':\n' + build.stderr))
    if build.returncode == 0:
        work = scratch / 'flags'
        work.mkdir()
        run = subprocess.run([str(binary), str(work)], capture_output=True, text=True)
        sys.stdout.write(''.join('      ' + line + '\n' for line in run.stdout.splitlines()))
        check(run.returncode == 0, 'unit test passes' + ('' if run.returncode == 0 else ':\n' + run.stderr))

    makefile = (fork / 'Makefile').read_text()
    check(re.search(r'^override SOURCES\s*\+=.*\bsrc/openonce\.c\b', makefile, re.M) is not None,
          'Makefile builds src/openonce.c into libnm.so')

    tab = (fork / 'src' / 'nickelmenu.cc').read_text()
    check('nm_open_once_consume(&nm_tab_open_once_state' in tab, 'the tab code consumes the flag with the process latch')
    check(re.search(r'nm_global_config_experimental\("menu_main_15505_open_once"\);\s*if \(!path\)\s*return;', tab)
          is not None, 'without the option the tab code returns before touching any file')
    hook = tab[tab.find('void _nm_menu_hook2('):]
    check('nm_tab_open_once(sh, btn, gesture);' in hook, 'the open-once check runs when Nickel builds the tab')
    for guard in ('activePopupWidget()', 'activeModalWidget()', 'activeWindow()', 'tab_uncovered()',
                  'touched()', 'tap_item_guarded()', '!btn->isVisible()'):
        check(guard in tab[tab.find('static void nm_tab_open_once('):tab.find('void _nm_menu_hook2(')],
              f'the delayed launch checks {guard}')

    doc = (fork / 'res' / 'doc').read_text(encoding='utf-8')
    check('open_once' in doc, 'res/doc documents open_once')

    options = (REPO / 'nickelmenu' / 'fern-tab' / 'options-ui').read_text(encoding='utf-8')
    lines = [line.strip() for line in options.splitlines() if line.strip().startswith('experimental:')]
    check(f'experimental:menu_main_15505_open_once:{FLAG}' in lines, f'the Fern tab config sets open_once to {FLAG}')
    check(any(line.startswith('experimental:menu_main_15505_tap_item:') for line in lines),
          'the Fern tab config sets tap_item, which open_once runs')

    print(f'{"PASS" if failures == 0 else "FAIL"}: {failures} failed')
    return 1 if failures else 0


if __name__ == '__main__':
    sys.exit(main())
