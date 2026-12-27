#!/usr/bin/env python3
# run-host:
# scans: patches/*.lua patches/storyteller-home/*.lua forks/audiobook.koplugin/*.lua
# tier: everyday
"""No sheet or popup shows the words "Scroll for more": a scroll bar says it instead.
Reads every Lua source Fern installs, and first proves the scan finds the words in a planted file."""

import os
from pathlib import Path
import sys
import tempfile

REPO = Path(__file__).resolve().parents[2]
CUE = "scroll for more"
NOT_INSTALLED = {"dev", "tests"}  # folders of the plugin that stay on the computer


def scan(root):
    """The places the words appear under `root`, and how many sources were read."""
    found, read = [], 0
    for path in sorted(root.rglob("*.lua")):
        inside = path.relative_to(root)
        if inside.parts[0] in NOT_INSTALLED:
            continue
        read += 1
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if CUE in line.casefold():
                found.append(f"{inside}:{number}")
    return found, read


checks = failures = 0


def check(ok, message):
    global checks, failures
    checks += 1
    if not ok:
        failures += 1
        print(f"FAIL {message}")


with tempfile.TemporaryDirectory() as folder:
    root = Path(folder)
    for name, text in {
        "2-sheet.lua": 'local a = 1\nlocal hint = _("Scroll for more")\n',
        "parts/hint.lua": "-- SCROLL FOR MORE\n",
        "tests/hint.lua": 'local hint = "Scroll for more"\n',
        "clean.lua": 'local bar = "Scroll bar"\n',
    }.items():
        (root / name).parent.mkdir(exist_ok=True)
        (root / name).write_text(text, encoding="utf-8")
    check(scan(root) == (["2-sheet.lua:2", "parts/hint.lua:1"], 3),
          f"the scan finds the words in any case and folder, and skips the plugin's own tests: {scan(root)}")

plugin = Path(os.environ.get("AUDIOBOOK_FORK") or "forks/audiobook.koplugin")
for name, root in (("patches", REPO / "patches"), ("Audiobook Read-Along", REPO / plugin)):
    found, read = scan(root)
    check(read > 20, f"{name}: the sources are there to read, {read} found")
    check(not found, f"{name}: \"Scroll for more\" in {', '.join(found)}")

print(f"{checks} checks, {failures} failures")
sys.exit(failures > 0)
