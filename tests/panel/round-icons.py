#!/usr/bin/env python3
# run-host: {fork}
# scans: icons/lucide-fine/* patches/**/*.lua forks/audiobook.koplugin/*.lua
# tier: everyday
"""The Round icons in icons/lucide-fine, as far as the code writes their names in full.

Each name written with its folder ("lucide-fine/NAME") is there, and each drawing there has its name somewhere in the
code as a whole string. A name joined to the folder in the code ("lucide-fine/" .. name) is not checked: a missing
drawing goes unseen there. And a string that only happens to match keeps an unused drawing.

Audiobook Read-Along takes some of them from Fern too, such as the sun on the listening lock screen, so its code counts.
"""
import re
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FORK = Path(sys.argv.pop(1))
STRING = re.compile(r"--\[(=*)\[.*?\]\1\]|--[^\n]*|\"((?:\\.|[^\"\\\n])*)\"|'((?:\\.|[^'\\\n])*)'", re.S)
NAMED = re.compile(r"(?:^|/)lucide-fine/([\w-]+)(?:\.svg)?$")

STRINGS = {match[2] or match[3] or "" for path in [*(ROOT / "patches").rglob("*.lua"), *FORK.glob("*.lua")]
           for match in STRING.finditer(path.read_text(encoding="utf-8"))}
THERE = {path.stem for path in (ROOT / "icons/lucide-fine").glob("*.svg")}
WITH_FOLDER = {match[1] for match in map(NAMED.search, STRINGS) if match}


class RoundIcons(unittest.TestCase):
    def test_every_named_icon_is_there(self):
        self.assertIn("light_mode", WITH_FOLDER, "the listening lock screen's sun is found")
        self.assertEqual(WITH_FOLDER - THERE, set(), "named in the code, but not in icons/lucide-fine")

    def test_every_icon_is_named(self):
        self.assertEqual(THERE - WITH_FOLDER - STRINGS, set(), "in icons/lucide-fine, but not named in the code")


if __name__ == "__main__":
    unittest.main()
