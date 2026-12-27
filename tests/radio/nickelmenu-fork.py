# run-host:
# covers: forks/NickelMenu/src/nickelmenu.cc forks/NickelMenu/src/nickelmenu.h forks/NickelMenu/src/action.h
# covers: forks/NickelMenu/src/openonce.c forks/NickelMenu/src/openonce.h forks/NickelMenu/test/open_once_test.c
# covers: forks/NickelMenu/Makefile forks/NickelMenu/res/doc nickelmenu/fern-tab/options-ui
# tier: everyday
"""Fern's changes to NickelMenu: the notices of the launch, Kobo Home's rotation, the Fern tab, the one-shot open.

The code is C++ inside Kobo Home and needs Qt. Each test cuts the functions under test out of the fork's
nickelmenu.cc and compiles them for this computer with small stand-ins for Qt (tests/radio/support/dispatch.cc and
tests/radio/support/fern-tab.cc). The flag of the one-shot open, plain C, has its own unit test in the fork.
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "tests/support"))
from standins import Skip, run_tests  # tests/support/standins.py

t = unittest.TestCase()
FORK = REPO / "forks/NickelMenu"
FLAG = "/mnt/onboard/.adds/kobo-launch/open-fern-once"
_folder = tempfile.TemporaryDirectory()


def fork(name):
    if not (FORK / "src/nickelmenu.cc").is_file():
        raise Skip("no NickelMenu fork checkout")
    return (FORK / name).read_text(encoding="utf-8")


def compiled(source, start, last, end):
    """Compiles tests/radio/support/<source> around the fork's code: from the text start to the first end after last."""
    code = fork("src/nickelmenu.cc")
    t.assertEqual(code.count(start), 1, start)
    begin = code.index(start)
    folder = Path(tempfile.mkdtemp(dir=_folder.name))
    (folder / "part.inc").write_text(code[begin:code.index(end, code.index(last, begin)) + 2], encoding="utf-8")
    compiler = os.environ.get("CXX") or shutil.which("c++") or shutil.which("g++") or shutil.which("clang++")
    if not compiler:
        raise AssertionError("no C++ compiler (set CXX)")
    done = subprocess.run([compiler, "-std=c++17", "-Wall", "-Wextra", "-Werror", "-DNM_QT_MAJOR=6",
                           "-I", str(FORK / "src"), "-I", str(folder), str(REPO / "tests/radio/support" / source),
                           "-o", str(folder / "program")], capture_output=True, text=True)
    t.assertEqual(done.returncode, 0, done.stderr[-4000:])
    return folder / "program"


def test_launch_notices_and_rotation():
    program = compiled("dispatch.cc", "static int nm_fern_home_rotation() {\n", "\nvoid nm_menu_item_do(", "\n}")
    run = lambda what: subprocess.run([str(program), what], capture_output=True, text=True, check=True,
                                      timeout=60).stdout.splitlines()
    cases = run("notices")
    t.assertEqual(len(cases), 100)
    notice = "notice=Bluetooth is already enabled.|"
    for i, line in enumerate(cases):
        mode, outcome = i // 16, (i % 16) // 4 if i < 96 else i - 96
        t.assertEqual(line.count("bluetooth="), 1, line)
        t.assertEqual(line.count("spawn="), int(mode != 6), line)
        if mode == 6:
            t.assertTrue(line.endswith("feedback=" + [
                "Bluetooth is already enabled.", "Bluetooth change requested.",
                "service unavailable", "Bluetooth is already disabled."][outcome]), line)
            continue
        if mode == 3:
            t.assertNotIn("notice=", line)
            t.assertNotIn("dialog=", line)
            continue
        # A matching message from an earlier action must stay visible.
        t.assertEqual(line.count(notice), int(mode == 5) + int(mode != 0 and outcome == 0), line)
        if outcome == 1:
            t.assertIn("notice=Bluetooth change requested.", line)
        if outcome == 3:
            t.assertIn("notice=Bluetooth is already disabled.", line)
        t.assertEqual("dialog=launch failed" in line, bool(i & 2), line)
    # Kobo Home's rotation replaces the marker of Fern's launch command, and only there. A rotation that cannot be
    # read leaves the marker, which the command itself takes out: Fern opens all the same.
    launch = 'spawn=quiet:export FERN_HOME_ROTATION=%s; start "$FERN_HOME_ROTATION"|action=Opening Fern…|notice=Opening Fern…|'
    other = "spawn=quiet:start @fern_home_rotation@|action=Opening Fern…|notice=Opening Fern…|"
    expected = []
    for value in ("@fern_home_rotation@", "@fern_home_rotation@", 0, 3, 2, 1):  # none, unknown, then as Qt counts them
        expected += [launch % value, other]
    t.assertEqual(run("rotation"), expected)


def test_fern_tab():
    program = compiled("fern-tab.cc", "// Fern: hold time that turns a press on the NickelMenu tab",
                       "\nstatic void nm_tab_open_once(", "\n}")
    done = subprocess.run([str(program)], capture_output=True, text=True, timeout=60)
    print(done.stdout, end="")
    t.assertEqual(done.returncode, 0, done.stdout + done.stderr)
    # The colors come from Kobo Home's own function; a firmware without it is fine.
    t.assertRegex(fork("src/nickelmenu.cc"), r'\{\.name = "_ZN13MainNavButton13defaultColorsEv", *'
                  r'\.out = nh_symoutptr\(MainNavButton_defaultColors\),.*\.optional = true\}')


def test_open_once_flag():
    fork("src/openonce.c")
    compiler = os.environ.get("CC") or shutil.which("cc") or shutil.which("gcc") or shutil.which("clang")
    if not compiler:
        raise AssertionError("no C compiler (set CC)")
    folder = Path(tempfile.mkdtemp(dir=_folder.name))
    done = subprocess.run([compiler, "-std=gnu11", "-Wall", "-Wextra", "-Werror", "-I", str(FORK / "src"),
                           str(FORK / "src/openonce.c"), str(FORK / "test/open_once_test.c"),
                           "-o", str(folder / "open_once_test")], capture_output=True, text=True)
    t.assertEqual(done.returncode, 0, "helper and unit test compile with -Wall -Wextra -Werror\n" + done.stderr)
    (folder / "flags").mkdir()
    done = subprocess.run([str(folder / "open_once_test"), str(folder / "flags")], capture_output=True, text=True,
                          timeout=60)
    print(done.stdout, end="")
    t.assertEqual(done.returncode, 0, done.stdout + done.stderr)
    t.assertGreater(done.stdout.count("ok "), 20, "the unit test made its checks")


def test_open_once_is_built_called_and_configured():
    t.assertRegex(fork("Makefile"), re.compile(r"^override SOURCES\s*\+=.*\bsrc/openonce\.c\b", re.M),
                  "Makefile builds src/openonce.c into libnm.so")
    tab = fork("src/nickelmenu.cc")
    t.assertIn("nm_tab_open_once(sh, btn, gesture);", tab[tab.index("void _nm_menu_hook2("):],
               "the open-once check runs when Nickel builds the tab")
    t.assertIn("open_once", fork("res/doc"), "res/doc documents open_once")
    options = (REPO / "nickelmenu/fern-tab/options-ui").read_text(encoding="utf-8")
    lines = [line.strip() for line in options.splitlines() if line.strip().startswith("experimental:")]
    t.assertIn(f"experimental:menu_main_15505_open_once:{FLAG}", lines, "the Fern tab config sets open_once")
    t.assertTrue(any(line.startswith("experimental:menu_main_15505_tap_item:") for line in lines),
                 "the Fern tab config sets tap_item, which open_once runs")


if __name__ == "__main__":
    status = run_tests(globals(), workers=3)
    _folder.cleanup()
    sys.exit(status)
