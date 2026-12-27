#!/usr/bin/env python3
# run-host:
# covers: release/build-release.py
# tier: tools
"""Check the package paths and the instructions shipped in the ZIP."""
import contextlib
import io
from pathlib import Path
import runpy
import tempfile
import unittest

builder = runpy.run_path(str(Path(__file__).resolve().parents[2] / "release/build-release.py"))


class InstallText(unittest.TestCase):
    def test_release_instructions(self):
        with tempfile.TemporaryDirectory() as folder:
            text = builder["install_text"]("1.2.3-rc1", builder["Package"](folder), [], {})
        self.assertIn("Compatible with the " + builder["DEVICE"], text)
        self.assertNotIn("Tested only", text)
        for page in ("SAFETY.md", "docs/install.md", "docs/agent-install.md"):
            self.assertIn("https://github.com/lucasperretta/fern/blob/v1.2.3-rc1/" + page, text)
        self.assertIn("koreader-kobov5-" + builder["KOREADER_VERSION"] + ".zip", text)
        self.assertIn("Audiobook Read-Along " + builder["AUDIOBOOK_BASE"] + " release bundle", text)
        self.assertLess(text.index("Back up"), text.index("Install stock KOReader"))
        self.assertIn("ExcludeSyncFolders", text)
        self.assertIn(".adds/nm/uninstall", text)
        self.assertIn("owner-only", text)
        order = ("Merge .adds", "Stop on any error", "Check .adds against SHA256SUMS",
                 "Copy .kobo/Kobo.tgz last", "Check its SHA-256", "Eject safely")
        positions = [text.index(step) for step in order]
        self.assertEqual(positions, sorted(positions))
        self.assertNotIn("Restore your backup of .adds/ over", text)


class PackagePaths(unittest.TestCase):
    def test_forbidden_paths(self):
        paths = (".git/config", ".DS_Store", "._chapter", "private/notes", "settings.reader.lua",
                 "opds.lua", "authorized_keys", "hostkey", "dropbear", "open.trace", "read.log",
                 "chapter.sdr/info", "story.epub", "source.bundle", "copy.orig", "tests/example", "fix.patch")
        with tempfile.TemporaryDirectory() as folder:
            package = builder["Package"](folder)
            package.add(".adds/example/read.lua", b"", "example")
            builder["check_package"](package, None)
            for name in paths:
                with self.subTest(name=name):
                    path = ".adds/example/" + name
                    candidate = builder["Package"](folder)
                    candidate.files = {**package.files, path: "example"}
                    error = io.StringIO()
                    with contextlib.redirect_stderr(error), self.assertRaises(SystemExit):
                        builder["check_package"](candidate, None)
                    self.assertIn(path + " must never ship", error.getvalue())
            self.assertEqual(len(paths), len(builder["NEVER_SHIP"]))


if __name__ == "__main__":
    unittest.main()
