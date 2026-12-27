#!/usr/bin/env python3
# run-host: {tmp}
# covers: release/*.py renderer/build/README.md renderer/build/color-conversion.patch
# covers: release/public/renderer/build/README.md docs/sentence-pagination.md
# scans: renderer/**
# tier: everyday
# needs: git
"""Check that every file naming the renderer patches and library names the current ones.

The third CREngine patch ends at the tip of the fork's branch. With a new commit there, the
library has to be built again and the last revision and the hashes replaced in the export, the
package builder, the build notes and this test, which fails until all of them agree.

In the working repo it writes the patches with release/export-public.py's own code, compares
the build commands in renderer/build/README.md with them, and applies them in order to
upstream CREngine: the result has to be the tree of the branch's tip.
The fork is only read. In the public repo, which has neither, it checks renderer/patches/.

  python3 -B tests/renderer-pins.py SCRATCH
"""
import hashlib
import importlib.machinery
import importlib.util
import os
import re
import subprocess
import sys
from pathlib import Path

sys.dont_write_bytecode = True
REPO = Path(__file__).resolve().parent.parent
SCRATCH = Path(sys.argv[1]).resolve()

PATCHES = {
    "0001-storyteller-pagination.patch": "fc4dca0b598e9325b077385f0c72dce31202261aefc09485f9696334f565bad2",
    "0002-arm-glyph-cache-alignment.patch": "26ee447792ce4dfd807004405ebf9b5a3ac0ddc4dcd38c6009c4dbbbc8666a2d",
    "0003-sentence-pagination-fixes.patch": "c1e30bdc795cf9a0b10dd2c9d743dbbe29dfa1dffc4cf5ec17102bd5d38f9742",
}
# The library built from exactly those three and renderer/build/color-conversion.patch. Replace it only with the hash of a new build.
LIBRARY = "a81540131fca401bc39c5cc04d9d2ee214e1da30e5eb1a2e46020309b03613cc"

BRANCH = "kobo/storyteller-pagination"
EXPORTER = REPO / "release/export-public.py"
WORKING_REPO = EXPORTER.is_file()
checks = 0


def check(passed, message):
    """Count one check; the first that fails ends the test."""
    global checks
    checks += 1
    if not passed:
        sys.exit("FAILED: %s\n%d checks, 1 failures" % (message, checks))


def load(name, path):
    loader = importlib.machinery.SourceFileLoader(name, str(path))
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader(name, loader))
    loader.exec_module(module)
    return module


def table_hash(path, label):
    """The hash in the one table row of path whose first cell contains label."""
    rows = [line for line in path.read_text(encoding="utf-8").splitlines()
            if line.startswith("|") and label in line.split("|")[1]]
    hashes = [found[1] for found in (re.search(r"`([0-9a-f]{64})`", row) for row in rows) if found]
    check(len(hashes) == 1, "%s: %d hashes in rows for %r" % (path.relative_to(REPO), len(hashes), label))
    return hashes[0]


def same(actual, expected, where):
    check(actual == expected, "%s has %s, the current one is %s" % (where, actual, expected))


def git(engine, *args, **env):
    result = subprocess.run(["git", "--no-optional-locks", "-C", str(engine), *args],
                            capture_output=True, text=True, env={**os.environ, **env})
    if result.returncode:
        sys.exit("git %s: %s" % (" ".join(args), result.stderr.strip()))
    return result.stdout.strip()


def test_library_is_named_everywhere():
    same(load("build_release", REPO / "release/build-release.py").RENDERER_SHA256, LIBRARY, "build-release.py")
    same(table_hash(REPO / "docs/sentence-pagination.md", "(current;"), LIBRARY, "docs/sentence-pagination.md")
    if WORKING_REPO:
        same(table_hash(REPO / "renderer/build/README.md", "(the current library)"), LIBRARY,
             "renderer/build/README.md")


def test_color_conversion_patch():
    """The patch the build adds to KOReader's cre.cpp is the one both build notes record."""
    current = hashlib.sha256((REPO / "renderer/build/color-conversion.patch").read_bytes()).hexdigest()
    notes = ["renderer/build/README.md"] + ["release/public/renderer/build/README.md"] * WORKING_REPO
    for name in notes:
        same(table_hash(REPO / name, "color-conversion.patch"), current, name)


def test_public_build_notes():
    readme = REPO / ("release/public" if WORKING_REPO else ".") / "renderer/build/README.md"
    for name, recorded in PATCHES.items():
        same(table_hash(readme, name), recorded, "public build notes, " + name)
    same(table_hash(readme, "with all three patches"), LIBRARY, "public build notes, library")


def test_public_patches():
    folder = REPO / "renderer/patches"
    check(sorted(p.name for p in folder.glob("*.patch")) == sorted(PATCHES), "renderer/patches holds other files")
    for name, recorded in PATCHES.items():
        same(hashlib.sha256((folder / name).read_bytes()).hexdigest(), recorded, "renderer/patches/" + name)


def test_export_writes_the_current_patches():
    export = load("export_public", EXPORTER)
    engine = REPO / "forks/crengine"
    if not (engine / "crengine").is_dir():
        sys.exit("needs the CREngine checkout in forks/crengine, as the export does")
    check([(Path(target).name, recorded) for target, _, _, recorded in export.CRENGINE_PATCHES] ==
          list(PATCHES.items()), "export-public.py records other patches")
    pinned = git(engine, "rev-parse", export.CRENGINE_PATCHES[-1][2])
    tip = git(engine, "rev-parse", "refs/heads/" + BRANCH)
    check(pinned == tip, "the CREngine branch %s is at %s, but the last patch ends at %s. Build the library "
          "again from the tip (renderer/build/README.md), then replace the last revision, the hash of the "
          "third patch and the hash of the library everywhere this test looks, and in the test"
          % (BRANCH, tip[:12], pinned[:12]))
    report = []
    export.export_crengine_patches(SCRATCH, report)
    for line in report:
        check(line.endswith("matches the recorded hash"), line.strip())

    notes = (REPO / "renderer/build/README.md").read_text(encoding="utf-8")
    for label, recorded in zip(("Full-index pagination patch", "Full-index ARM font cache patch",
                                "Full-index third patch"), PATCHES.values()):
        same(table_hash(REPO / "renderer/build/README.md", label), recorded, "renderer/build/README.md, " + label)
    commands = re.findall(r"diff --full-index (\S+) (\S+) >", notes)
    check([[git(engine, "rev-parse", r) for r in pair] for pair in commands] ==
          [[git(engine, "rev-parse", r) for r in (start, end)] for _, start, end, _ in export.CRENGINE_PATCHES],
          "renderer/build/README.md builds from other revisions than the export")

    # Apply in an index and object folder of our own, so nothing is written to the fork.
    objects = SCRATCH / "objects"
    objects.mkdir()
    base = next(fork["base"] for fork in export.FORKS if fork["name"] == "crengine")
    shared = (engine / git(engine, "rev-parse", "--git-path", "objects")).resolve()
    env = dict(GIT_INDEX_FILE=str(SCRATCH / "index"), GIT_OBJECT_DIRECTORY=str(objects),
               GIT_ALTERNATE_OBJECT_DIRECTORIES=str(shared))
    git(engine, "read-tree", base, **env)
    for target, _, _, _ in export.CRENGINE_PATCHES:
        git(engine, "apply", "--cached", str(SCRATCH / target), **env)
    same(git(engine, "write-tree", **env), git(engine, "rev-parse", tip + "^{tree}"),
         "upstream with the three patches")


if __name__ == "__main__":
    test_library_is_named_everywhere()
    test_public_build_notes()
    test_color_conversion_patch()
    if WORKING_REPO:
        test_export_writes_the_current_patches()
    else:
        test_public_patches()
    print("the renderer patches and library are the current ones everywhere")
    print("%d checks, 0 failures" % checks)
