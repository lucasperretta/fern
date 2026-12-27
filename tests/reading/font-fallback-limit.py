#!/usr/bin/env python3
# run-host:
# covers: forks/crengine/crengine/include/** forks/crengine/crengine/qimagescale/* forks/crengine/crengine/src/*
# covers: tests/reading/support/page_layout.py tests/reading/support/font-fallback-limit/*
# covers: tests/sentence-pagination/*
# tier: tools
# limit: 900
"""Measuring a text whose first characters only the fallback font has, under a width limit (Fern's
CREngine). When nothing fits, there is no last fitting character, and its width must not be read:
that is the element before the caller's array. What fits is measured as it is without a limit.

CREngine is built here with the compiler's address checker and without optimization, because an
optimizing compiler can drop the read. These cases are skipped by name without what
tests/reading/page-layout.py needs."""

import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent / "support"))
import page_layout  # noqa: E402

FONTS = Path(os.environ["KOREADER_STOCK"]) / "fonts"
MAIN, FALLBACK = FONTS / "noto/NotoSerif-Regular.ttf", FONTS / "freefont/FreeSerif.ttf"
PROJECT = Path(__file__).resolve().parent / "support/font-fallback-limit"
MISSING, THEN_FOUND, FOUND_FIRST = "שלום", "★ harbor", "A★ harbor"  # what the main font lacks: Hebrew, the star
unavailable = page_layout.missing()


def fitting(answer):
    """The widths of the characters that fit, from the probe's answer. Anything but a whole answer raises."""
    whole = re.fullmatch(r"fits=(\d+) widths=((?:\d+(?:,\d+)*)?)\n", answer)
    widths = [int(width) for width in whole[2].split(",") if width] if whole else []
    if not whole or len(widths) != int(whole[1]):
        raise ValueError(f"not a whole answer: {answer!r}")
    return widths


class ProbeAnswers(unittest.TestCase):
    """Runs without the engine."""
    def test_only_a_whole_answer_is_read(self):
        self.assertEqual(fitting("fits=2 widths=21,40\n"), [21, 40])
        self.assertEqual(fitting("fits=0 widths=\n"), [])
        for answer in ("", "fits=2 widths=21\n", "fits=2 widths=21,40", "fits=-1 widths=\n", "fits=1 widths=\n"):
            with self.subTest(answer), self.assertRaises(ValueError):
                fitting(answer)


class FontFallbackLimit(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if unavailable:
            return
        scratch = tempfile.TemporaryDirectory()
        cls.addClassCleanup(scratch.cleanup)
        page_layout.run(["cmake", "-S", PROJECT, "-B", scratch.name, "-DCMAKE_BUILD_TYPE=Debug",
                         f"-DCRENGINE_DIR={page_layout.ENGINE.resolve()}", f"-DXXHASH_INCLUDE={page_layout.xxhash_folder()}"])
        page_layout.run(["cmake", "--build", scratch.name, "--target", "limit-probe", f"-j{max(2, (os.cpu_count() or 4) // 2)}"])
        cls.probe = Path(scratch.name) / "limit-probe"

    def setUp(self):
        if unavailable:
            self.skipTest(f"the cases that measure text: {unavailable}")

    def ask(self, text, limit):
        return subprocess.run([self.probe, MAIN, FALLBACK, text, limit], capture_output=True, text=True,
                              env=dict(os.environ, ASAN_OPTIONS="detect_leaks=0:abort_on_error=0"))

    def measure(self, text, limit):
        """The widths of the characters that fit."""
        done = self.ask(text, limit)
        if done.returncode:
            report = re.findall(r"AddressSanitizer: \S+|(?:READ|WRITE) of size \d+|is located .*|#[01] .*", done.stderr)
            self.fail("\n".join([f"exit code {done.returncode} {done.stdout.strip()}", *report[:5]]))
        return fitting(done.stdout)

    def test_the_checker_sees_a_read_before_an_array(self):
        done = self.ask(MISSING, "outside")
        self.assertNotEqual(done.returncode, 0, done.stdout)
        self.assertIn("heap-buffer-overflow", done.stderr)
        self.assertIn("2 bytes before", done.stderr)

    def test_what_fits(self):
        for text in (MISSING, THEN_FOUND, FOUND_FIRST):
            whole = self.measure(text, "wide")
            self.assertEqual(len(whole), len(text), "everything fits without a limit")
            for limit, fits in (("none", 0), ("almost", 0), ("first", 1)):
                with self.subTest(text=text, limit=limit):
                    self.assertEqual(self.measure(text, limit), whole[:fits])


if __name__ == "__main__":
    unittest.main(verbosity=2)
