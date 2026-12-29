#!/usr/bin/env python3
# run-host: none
"""Run Fern's host tests, several at a time.

Usage: python3 tests/run_host.py [which tests] [options]

Which tests (one of these; none means every everyday test, plus the tools and read-along
tests whose covered files have uncommitted changes):
  --changed [BASE]  only tests that cover a changed file: uncommitted and untracked files in
                    this repo and in each checkout under forks/, plus the commits since BASE
  --for FILE...     only tests that cover these files
  --only NAME...    these tests, of any tier; * stands for any text. Both rounds of a test of the
                    plugin: --only fork/NAME fork-installed/NAME
  --all             everyday, tools and read-along tests; also checks that each test reads only
                    the Fern files its header names
  --covers NAME     run one test and print the covers: lines it needs

Options:
  --fork          also every Audiobook Read-Along test
  --render        run the render tests that would only be named
  --jobs N        tests side by side [FERN_TEST_JOBS, else 4]
  --repeat N      run each test N times, to find one that fails now and then
  --list          name the tests that would run, and stop
  --summary FILE  write the results as JSON
  --skips FILE    fail unless exactly the skips this file lists happen, one per line: a test's name,
                  or for a skip inside a test its name, ": " and the reason; # starts a comment
  --verbose       print every test's full output, not only failures

A test says what it needs in a header, one line per fact ("--" in Lua, "#" in Python and shell):
  -- run-host: {patches} {stock}      its arguments; empty for none; "none": not a test
  -- covers: patches/2-example.lua    Fern files and patterns it checks (* in one folder, ** in
                                      all below); may repeat; plugin files are written
                                      forks/audiobook.koplugin/...
  -- scans: patches/**                files it only reads through, as a scan of every source does:
                                      a change selects the test, but needs a covers: line elsewhere
  -- tier: everyday                   when it runs, unless it is asked for by name:
                                        everyday      in every run without a choice of tests
                                        tools         when a file it covers changed, and with --all: the
                                                      development tools, and this runner's own test, which
                                                      takes longer than the rest of a run without a choice
                                        read-along    the same, and with --fork
                                        render        with --render
                                        reproduction  never: an open fault
  -- needs: ffmpeg env:NAME file:PATH skipped by name when one is missing
  -- rounds: checkout installed       plugin tests: run again with the Kobo's btmanager.lua
  -- alone: reason                    must not run next to another test
  -- limit: 300                       seconds before it is stopped
Placeholders: {repo} {patches} {stock} {fork} {tmp} (a fresh empty folder) {newtmp} (a fresh
path that does not exist yet).

The header is in the comment block at the top of the file, under a #! line if there is one: its
keys on lines next to each other, "# key: value" with one space. Among them, every line that starts
with "word:" must be a key; elsewhere, one that looks like a key stops the run. A capital starts a
sentence, unless the word looks like a key.

A test passes when it exits 0 and its last line is "N checks, 0 failures", or unittest's
"Ran N tests in N.NNNs" and "OK", with N above zero, and no other line that starts like a result is
wrong or reports a failure. Only what it printed before it ended counts. So a test ends the processes
it started, and waits for them, before its last line: while one of them runs or still holds its
output, the runner cannot always tell whose the last lines were, and then the test fails. What a
process prints later is in the log, under a line of its own. What is left running is ended, unless
it started a group of its own.

For unittest, use verbosity=2 or print "SKIP reason" once per skipped case, alone on its line. One
"SKIP [N] reason" can name N cases together. The count must match the verdict before equal reasons are grouped.

How to read the skips: a skip never fails a run by itself. "Skipped" names each test that did not run,
"Skipped inside tests" the cases left out of a test that passed, both with what they need. A run with
skips is not a full pass. Give --all a list with --skips to have it fail for any skip nobody expected;
without one the run says that its skips were not compared.

What the check of --all and --covers sees: files a Lua or Python test, or a Lua or Python program
it starts, opens, imports or loads by itself. It does not see reads in shell scripts, through C
functions or in a program started without the test's environment. Fern files that only a
command's text names are printed as "Possible reads"; they fail nothing.

Environment (defaults in brackets):
  LUAJIT, KOREADER_STOCK  the pinned LuaJIT and stock KOReader tree [from tests/setup-host.sh]
  STORYTELLERSYNC_SRC     the pinned Storyteller Sync source; optional [from tests/setup-host.sh]
  KOBO_ARM_BUILDER        the render tests' ARM builder, see tests/menu-render/README.md; optional
                          [/private/tmp/kobo-arm-builder*]
  AUDIOBOOK_FORK          Audiobook Read-Along checkout [forks/audiobook.koplugin]
  For tests, or cases inside them, that are skipped by name without it:
    KOBO_CRE_MODULE       a CREngine Lua module (cre.so) built for this computer
    CRENGINE_FORK         CREngine checkout, which also needs CMake [forks/crengine]
    XXHASH_INCLUDE        folder with xxhash.h, to build CREngine [the compiler's own folders]
    PAGINATION_BUILD      keep and reuse CREngine's build here [a temporary folder]
    KOBO_STOCK_NICKEL_HELPERS  folder with the firmware's udev-common.sh and udev-plug.sh
    KOBO_BATCH_FAT_TEST   1: test the USB batch tool on a disk image too (macOS)
    FERN_RELEASE_ZIP      a release package to check
  FERN_TEST_CACHE         tests/setup-host.sh's cache folder [~/.cache/fern-test]
  PYTHON                  Python 3 for the Python tests [python3]

Exit status: 0 no failure, 1 a test failed or a skip differs from --skips, 2 a wrong option, header or
input, or a fault of the runner, 130 stopped by Ctrl-C, 143 stopped by SIGTERM. A stopped run still
prints its totals.
"""
import argparse
import collections
import ctypes
import difflib
import fcntl
import fnmatch
import functools
import glob
import itertools
import json
import os
import posixpath
import queue
import re
import select
import shlex
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import threading
import time
import traceback
import types
from pathlib import Path

TESTS = Path(__file__).resolve().parent
REPO = TESTS.parent
PLUGIN = "forks/audiobook.koplugin"
FORKS = {"audiobook.koplugin", "NickelMenu", "crengine"}         # a copy may lack some of them
# What this folder holds is at the root of the public repo, which has no release/ folder.
PUBLIC_ROOT = "release/public/"
TIERS = ("everyday", "tools", "read-along", "render", "reproduction")
ROUNDS = {"checkout": "fork", "installed": "fork-installed"}     # round: name prefix
KEYS = ("run-host", "covers", "scans", "tier", "needs", "rounds", "alone", "limit")
PLACEHOLDERS = {"repo", "patches", "stock", "fork", "tmp", "newtmp"}
SUFFIXES = {".lua": "--", ".py": "#", ".sh": "#"}                 # test files: comment mark
NOT_TEST_FOLDERS = {"support", "fixtures", "menu-render", "sentence-pagination", "__pycache__"}
DEFAULT_LIMIT = 300
SLOW_EVERYDAY = 2.0

# What the caller's environment may hold and a test must not get. FERN_TEST_ONLY would run one case of
# a file, and PYTHONOPTIMIZE takes the assert lines out of a Python test: both would still pass.
NOT_FOR_TESTS = {"GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "AUDIOBOOK_FORK", "FERN_TRACE", "FERN_LUA_INIT",
                 "FERN_TEST_ONLY", "FERN_TEST_REFUSED", "PYTHONOPTIMIZE", "KOBO_ARM_BUILDER"}

# The runner's own files: never tests, and a change to one can change any result.
RUNNER_FILES = {"tests/run-host.sh", "tests/run_host.py", "tests/setup-host.sh",
                "tests/support/trace.lua", "tests/support/trace/sitecustomize.py"}
INSTALLED_SCRIPT = "tests/installed-btmanager.sh"
NO_PLUGIN = "needs the audiobook fork checkout (set AUDIOBOOK_FORK)"
# Files that need no test unless one names them.
NO_TEST_NEEDED = re.compile(
    r"^docs/|\.(md|markdown|png|jpe?g|gif|svg|webp|ico|pdf)$|(^|/)(LICEN[CS]E|COPYING|NOTICE|OFL)[^/]*$"
    r"|(^|/)\.git(ignore|attributes)$", re.I)


def stop(message):
    print("run-host: " + message, file=sys.stderr)
    sys.exit(2)


READING = []        # the file being read, for the message when the runner itself fails


def reading(file):
    READING[:] = [file]


def warn(message):
    print("run-host: warning: " + message, file=sys.stderr)


# ---- Inputs ------------------------------------------------------------------

def cache_folder():
    return Path(os.environ.get("FERN_TEST_CACHE") or Path.home() / ".cache/fern-test")


def pinned_input(name):
    """A path from the environment, else from the file tests/setup-host.sh writes."""
    if os.environ.get(name):
        return os.environ[name]
    try:
        lines = (cache_folder() / "host-env").read_text().splitlines()
    except OSError:
        return ""
    return next((line[len(name) + 1:] for line in lines if line.startswith(name + "=")), "")


def required_inputs():
    luajit, stock = pinned_input("LUAJIT"), pinned_input("KOREADER_STOCK")
    problem = None
    if not luajit:
        problem = "no LuaJIT (LUAJIT is unset)"
    elif not (os.path.isfile(luajit) and os.access(luajit, os.X_OK)):
        problem = "LUAJIT=%s is not an executable" % luajit
    elif not stock:
        problem = "no stock KOReader tree (KOREADER_STOCK is unset)"
    elif not os.path.isfile(os.path.join(stock, "frontend/ui/widget/titlebar.lua")):
        problem = "KOREADER_STOCK=%s is not an unzipped KOReader v2026.07.1 tree" % stock
    if problem:
        stop(problem + ".\nrun-host: run tests/setup-host.sh once; it fetches the pinned LuaJIT and stock "
             "KOReader\nrun-host: into a cache this runner finds, or prints LUAJIT and KOREADER_STOCK to set.")
    return luajit, stock


def arm_builder():
    """The render harness's ARM builder: the caller's, else one kept in its usual place."""
    return os.environ.get("KOBO_ARM_BUILDER") or next(
        (os.path.dirname(found) for found in sorted(glob.glob("/private/tmp/kobo-arm-builder*/vmrun.py"))), "")


def plugin_folder():
    folder = REPO / (os.environ.get("AUDIOBOOK_FORK") or PLUGIN)
    return folder if (folder / "mediaengine.lua").is_file() else None


# ---- Tests and their headers -------------------------------------------------

@functools.lru_cache(maxsize=None)
def pattern_regex(pattern):
    """* stays inside one folder, ** crosses folders; a folder's name covers what it holds."""
    out = []
    for part in re.split(r"(\*\*/|\*\*|\*|\?)", pattern.rstrip("/")):
        out.append({"**/": "(?:.*/)?", "**": ".*", "*": "[^/]*", "?": "[^/]"}.get(part, re.escape(part)))
    return re.compile("".join(out) + "(?:/.*)?")


# A comment line that starts with "word:", in any case and after any space.
WORD_LINE = re.compile(r"(?:--|#)([ \t]*)(run host|[A-Za-z][\w-]*)([ \t]*):(?!:|//)(.*)")


class WordLine:
    """One such line, and what it seems to mean."""

    def __init__(self, number, line, found):
        self.number, self.line = number, line
        before, self.word, after, self.value = found.groups()
        self.key = self.word if self.word in KEYS else None
        self.exact = bool(self.key and before in (" ", "\t") and not after and self.value[:1] in ("", " ", "\t"))
        word = self.word.lower()
        near = difflib.get_close_matches(re.sub("[ _]", "-", word), KEYS, 1, 0.8)
        near = near or [key for key in KEYS if sorted(key) == sorted(word)]
        self.meant = near[0] if near else None
        self.shown = self.word + after + ":"

    @property
    def is_a_mistake_in_prose(self):
        """Away from the keys, a word like a key is a mistake. With a capital it may start a
        sentence, as in "Covers: what happens after a nap"; then the value has to look right too."""
        values = self.value.split()
        fits = {"tier": values[:1] and values[0] in TIERS, "rounds": values[:1] and values[0] in ROUNDS,
                "limit": values[:1] and values[0].isdigit(), "needs": len(values) == 1 or "env:" in self.value,
                "covers": all(re.search(r"[/*.]\S", value) for value in values),
                "scans": all(re.search(r"[/*.]\S", value) for value in values)}
        return bool(self.meant and (self.word[0].islower() or fits.get(self.meant, True)))

    def fault(self):
        if self.key and not self.exact:
            mark = "--" if self.line[0] == "-" else "#"
            return "%s is not written as \"%s %s: value\"" % (self.shown, mark, self.key)
        return "unknown header key %s%s" % (self.shown, " (%s:?)" % self.meant if self.meant else "")


class Test:
    def __init__(self, path, file, name, plugin):
        self.path, self.file, self.name, self.plugin = path, file, name, plugin
        self.args = None            # None: no run-host: line
        self.helper = False         # run-host: none
        self.header = False         # whether it has any header line
        self.covers, self.scans, self.needs, self.rounds = [], [], [], []
        self.tier = "read-along" if plugin else "everyday"
        self.alone, self.limit = "", DEFAULT_LIMIT
        self.uses = set()           # files reached through the support library
        self.faults, self.at = [], {}           # at: the line of a key, or of a key's pattern
        reading(file)
        try:
            self.read_header(path.read_bytes())
        except OSError as error:
            self.fault("cannot read it: %s" % error.strerror)

    def fault(self, message, number=1):
        self.faults.append("line %d: %s" % (number, message))

    def read_header(self, data):
        mark = SUFFIXES[self.path.suffix]
        lines = [line.rstrip("\r") for line in data.decode("utf-8", "replace").split("\n")]
        if lines[0].startswith("\ufeff"):
            self.fault("starts with a byte order mark, which bash and LuaJIT cannot read; save it without")
            lines[0] = lines[0][1:]
        start = 1 if lines[0].startswith("#!") else 0
        if mark == "#" and re.match(r"#[^:=]*coding[:=]", lines[start:start + 1][0] if lines[start:] else ""):
            start += 1
        end = start
        while end < len(lines) and lines[end].startswith(mark):
            end += 1
        for number, line in enumerate(lines[:max(end, 1)], 1):
            if re.search("[\0\ufffd]", line):
                self.fault("is not UTF-8 text", number)
        # The keys stand on lines next to each other. Where one of them is right, every line of
        # that kind has to be a key; the rest of the block is prose, which may hold a colon too.
        found = [(number, WORD_LINE.match(line)) for number, line in enumerate(lines[start:end], start + 1)]
        header = collections.OrderedDict()
        for is_line, group in itertools.groupby(found, lambda each: bool(each[1])):
            words = [WordLine(number, lines[number - 1], match) for number, match in group] if is_line else []
            among_keys = any(word.exact for word in words)
            for word in words:
                if word.exact:
                    self.add(header, word)
                elif word.is_a_mistake_in_prose or among_keys and (word.word[0].islower() or word.meant):
                    self.fault(word.fault(), word.number)
        self.look_further(lines, end, mark)
        self.apply(header)

    def add(self, header, word):
        if word.key in header and word.key not in ("covers", "scans"):
            self.fault("a second %s: line" % word.key, word.number)
        header.setdefault(word.key, []).extend(word.value.split())
        self.at.setdefault(word.key, word.number)
        for value in word.value.split():
            self.at.setdefault((word.key, value), word.number)

    def look_further(self, lines, end, mark):
        """Report header lines below the block that is the header."""
        at_top = True
        for number, line in enumerate(lines[end:], end + 1):
            found = WORD_LINE.match(line) if line.startswith(mark) else None
            word = found and WordLine(number, line, found)
            if word and word.key and (at_top or found[1] in (" ", "\t") and word.exact):
                self.fault("%s stands apart from the header" % word.shown, number)
            elif word and at_top and word.is_a_mistake_in_prose:
                self.fault(word.fault(), number)
            at_top = at_top and (not line.strip() or line.startswith(mark))

    def apply(self, header):
        def fault(message, key, value=None):
            self.fault(message, self.at.get((key, value), self.at.get(key, 1)))
        self.header = bool(header)
        if "run-host" in header:
            self.helper = header["run-host"] == ["none"]
            self.args = header["run-host"]
            for name in re.findall(r"\{([^}]*)\}", " ".join(self.args)):
                if name not in PLACEHOLDERS:
                    fault("unknown placeholder {%s}" % name, "run-host")
        self.covers, self.scans = header.get("covers", []), header.get("scans", [])
        for key in ("covers", "scans", "tier", "needs", "rounds", "alone", "limit"):
            if key in header and not header[key]:
                fault("empty %s: line" % key, key)
        for key in ("covers", "scans"):
            for pattern in header.get(key, []):
                if pattern.startswith("/") or ".." in pattern.split("/"):
                    fault("%s: %s is not a path inside the repo" % (key, pattern), key, pattern)
        if header.get("tier"):
            self.tier = " ".join(header["tier"])
            if self.tier not in TIERS:
                fault("unknown tier %s (%s)" % (self.tier, ", ".join(TIERS)), "tier")
        self.needs = header.get("needs", [])
        self.rounds = header.get("rounds", [])
        if self.rounds and not self.plugin:
            fault("rounds: is for the plugin's tests", "rounds")
        if [r for r in self.rounds if r not in ROUNDS]:
            fault("unknown round in rounds: %s (checkout, installed)" % " ".join(self.rounds), "rounds")
        self.alone = " ".join(header.get("alone", []))
        if header.get("limit"):
            text = " ".join(header["limit"])
            if re.fullmatch("0*[1-9][0-9]{0,8}", text):
                self.limit = int(text)
            else:
                fault("limit: %s is not a number of seconds" % text, "limit")

    def covers_file(self, file):
        """Whether this test checks the file, so that a change to it is covered."""
        return file == self.file or file in self.uses or any(pattern_regex(p).fullmatch(file)
                                                             for p in self.covers)

    def reads_file(self, file):
        """Whether its header names the file at all, also as one it only scans."""
        return self.covers_file(file) or any(pattern_regex(p).fullmatch(file) for p in self.scans)


class Files:
    """Finds every file that can be a test, each once. A link counts only when it is the only way
    to a file. What would be left out in silence is a fault: a link to nothing, and a test's header in
    a file that lies too deep."""

    def __init__(self, plugin):
        self.found, self.ignored, self.faults = [], [], []
        self.seen, self.folders = {}, set()
        places = [(TESTS, "tests", "", False)]
        places += [(d, "tests/" + d.name, d.name + "/", False) for d in self.below(TESTS)]
        for top in ("tools", "nickelmenu"):
            for folder in [REPO / top] + (self.below(REPO / top) if top == "nickelmenu" else []):
                name = folder.relative_to(REPO).as_posix()
                places.append((folder, name, name + "/", False))
        if plugin:
            places.append((plugin / "tests", PLUGIN + "/tests", "", True))
        places = [place for place in places if place[0].is_dir()]
        for links in (False, True):         # the files themselves first, so that their own names count
            for folder, name, prefix, in_plugin in places:
                if folder.is_symlink() == links and self.is_new_folder(folder, name):
                    self.search(folder, name, prefix, in_plugin, False)
        for folder, name, prefix, in_plugin in places:
            self.search(folder, name, prefix, in_plugin, True)
        self.look_deeper(REPO, "")
        if plugin:
            self.look_deeper(plugin, PLUGIN + "/")
        self.found.sort(key=lambda each: ([place[1] for place in places].index(each[1].rpartition("/")[0]), each[1]))

    def below(self, folder):
        if not folder.is_dir():
            return []
        return [d for d in sorted(folder.iterdir()) if d.name not in NOT_TEST_FOLDERS and d.name[0] != "."
                and d.is_dir()]

    @staticmethod
    def leads_nowhere(path):
        return path.is_symlink() and not os.path.exists(str(path))

    def dangling(self, path, name):
        fault = "%s is a link to %s, which does not exist" % (name, os.readlink(str(path)))
        if fault not in self.faults:
            self.faults.append(fault)

    def is_new_folder(self, folder, name):
        real = os.path.realpath(str(folder))
        if real in self.folders:
            self.ignored.append("%s is a link to %s" % (name, os.readlink(str(folder))))
            return False
        self.folders.add(real)
        return True

    def search(self, folder, name, prefix, in_plugin, links):
        for path in sorted(folder.iterdir()):
            file = "%s/%s" % (name, path.name)
            if path.is_symlink() != links or path.name[0] == ".":
                continue
            if self.leads_nowhere(path):
                self.dangling(path, file)
            elif path.suffix in SUFFIXES and path.is_file() and self.is_new_file(path, file):
                self.found.append((path, file, prefix + path.stem, in_plugin))

    def is_new_file(self, path, name):
        first = self.seen.setdefault(self.identity(path), name)
        if first != name:
            self.ignored.append("%s is a link to %s" % (name, os.readlink(str(path))) if path.is_symlink() else
                                "%s is the same file as %s" % (name, first))
        return first == name

    @staticmethod
    def identity(path):
        status = path.stat()
        return status.st_dev, status.st_ino

    def look_deeper(self, top, prefix):
        """Report the headers of tests in every other folder; nobody would miss those tests."""
        skipped = {"forks", "private"} if not prefix else set()
        for folder, inside, files in os.walk(str(top)):
            inside[:] = [d for d in inside if d[0] != "." and d not in {"node_modules", "fixtures", "__pycache__"}
                         and not (folder == str(top) and d in skipped)]
            for name in files:
                path = Path(folder, name)
                file = prefix + path.relative_to(top).as_posix()
                if path.suffix not in SUFFIXES or file in RUNNER_FILES or path.is_symlink() \
                        or not path.is_file() or self.identity(path) in self.seen:
                    continue
                number = self.line_of_a_header(path, file)
                if number:
                    self.faults.append("%s: line %d: a run-host: line where the runner looks for no test; it looks "
                                       "in tests/, tests/<area>/, tools/, nickelmenu/, nickelmenu/<folder>/ and "
                                       "the plugin's tests/"
                                       % (file, number))

    @staticmethod
    def line_of_a_header(path, file):
        reading(file)
        try:
            with open(str(path), encoding="utf-8", errors="replace") as text:
                for number, line in enumerate(text, 1):
                    if not line.startswith(("#!", SUFFIXES[path.suffix])):
                        return None
                    if re.match(r"(?:--|#)[ \t]*run-host:(?![ \t]*none[ \t]*$)", line):
                        return number
        except OSError:
            return None


def is_product_file(test):
    """tools/ and nickelmenu/ hold Fern's own programs; only a file named as a test must be one."""
    return (test.file.startswith(("tools/", "nickelmenu/")) and test.args is None
            and not re.search(r"(^|/)test[-_]|[-_]test$", test.name))


# Lua source in the pieces that matter here: comments, strings, and calls of the support library
# with the name they are given. A call spelled out inside a string is part of that string.
LUA_STRING = r"""(?:"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')"""
LUA_PIECES = re.compile(r'''(?P<comment>--\[(=*)\[.*?\]\2\]|--[^\n]*)|(?P<string>%s|\[(=*)\[.*?\]\4\])
    |(?P<definition>function\s+T\.\w+)
    |(?<![\w.])T\.(?P<call>use|patch)\b\s*(?P<open>\()?\s*(?P<name>%s)?(?P<sum>\s*\.\.)?''' % (LUA_STRING, LUA_STRING),
                        re.S | re.X)


class Library:
    """Follows T.use("name"), T.patch("name") and support/<name> from file to file."""

    def __init__(self, paths):
        self.paths, self.seen = paths, {}

    def references(self, file):
        """The files one file names directly, and what is wrong with its names."""
        if file in self.seen:
            return self.seen[file]
        reading(file)
        path = self.paths.real(file)
        text = path.read_text(encoding="utf-8", errors="replace")
        own = self.own_support(file)
        found, faults = set(), []
        if path.suffix == ".lua":
            for call in LUA_PIECES.finditer(text):
                kind = call["call"]
                if not kind or not (call["open"] or call["name"]):
                    continue        # something else, or the function itself passed on
                where = "line %d: " % (text.count("\n", 0, call.start("call")) + 1)
                if not call["name"] or call["sum"]:
                    faults.append(where + "T.%s() needs its name written out" % kind)
                    continue
                name = call["name"][1:-1]
                names = (["patches/%s.lua" % name] if kind == "patch" else
                         ["%s/%s.lua" % (place, name) for place in (own, "tests/support")])
                target = next((n for n in names if self.paths.real(n).is_file()), None)
                if target:
                    found.add(target)
                else:
                    faults.append(where + "T.%s(\"%s\") names no file" % (kind, name))
            text = LUA_PIECES.sub(lambda piece: " " if piece["comment"] else piece[0], text)
        for name in re.finditer(r"\bsupport/([\w./-]*\w)", text):
            before = re.search(r"[\w./${}~@-]*$", text[max(0, name.start() - 200):name.start()])[0]
            found |= self.written_path(file, before, name[1])
        self.seen[file] = found, faults
        return self.seen[file]

    @staticmethod
    def own_support(file):
        folder = file.rsplit("/", 1)[0]
        return folder if folder.split("/")[-1] == "support" else folder + "/support"

    def file_at(self, name):
        """The file of this name, which may leave the ending out."""
        name = posixpath.normpath(name)
        return next((name + end for end in ("", *SUFFIXES) if not name.startswith("..")
                     and self.paths.real(name + end).is_file()), None)

    def written_path(self, file, before, name):
        """The files meant by a path that names support/. A test starts in the repo root, so a path is
        first of all relative to that; but many are put behind a variable that holds the test's own
        folder, or the text is not a path to open at all. So every file it can be counts."""
        own, plugins = self.own_support(file), PLUGIN + "/tests/support"
        variable = re.match(r"(?:\$?[\w{}]*[$}]\w*|~)?/|\$[\w{}]*", before)
        before = before[variable.end():] if variable else before
        if before:
            bases = ["", file.rsplit("/", 1)[0] + "/"] if before.startswith(".") else [""]
            exact = {self.file_at(base + before + "support/" + name) for base in bases} - {None}
            places = [] if exact else [own, "tests/support", plugins]
            if exact and file.startswith(PLUGIN + "/") and before == "tests/":
                places = [plugins]      # the plugin's tests write its own folder like this too
            return exact | {self.file_at("%s/%s" % (place, name)) for place in places} - {None}
        return {self.file_at("%s/%s" % (place, name)) for place in ("support", own, "tests/support")} - {None}

    def follow(self, test):
        waiting = [test.file]
        while waiting:
            file = waiting.pop()
            found, faults = self.references(file)
            test.faults += faults if file == test.file else ["%s: %s" % (file, fault) for fault in faults]
            for target in found - test.uses - {test.file}:
                test.uses.add(target)
                if Path(target).suffix in SUFFIXES and not target.startswith("patches/"):
                    waiting.append(target)


# ---- Paths and Git -----------------------------------------------------------

class Paths:
    """Repo-relative names, with every checkout under forks/ counted as part of the repo."""

    def __init__(self, plugin):
        self.forks = {}
        if (REPO / "forks").is_dir():
            self.forks = {"forks/" + d.name: d for d in sorted((REPO / "forks").iterdir())
                          if d.is_dir() and any(d.iterdir())}
        if plugin:
            self.forks[PLUGIN] = plugin
        self.roots = [(os.path.realpath(d), name) for name, d in self.forks.items()]
        self.roots.append((os.path.realpath(REPO), ""))

    def real(self, name):
        for fork, folder in self.forks.items():
            if name == fork or name.startswith(fork + "/"):
                return folder / name[len(fork) + 1:]
        return REPO / name

    def name(self, path):
        """The repo-relative name of a path, or None when it is outside the repo."""
        path = os.path.realpath(path)
        for root, prefix in self.roots:
            if path.startswith(root + os.sep):
                return (prefix + "/" if prefix else "") + path[len(root) + 1:]
        return None

    def in_public_copy(self, pattern):
        """In the public repo, a pattern under release/public/ without that prefix."""
        moved = pattern[len(PUBLIC_ROOT):]
        real = pattern.startswith(PUBLIC_ROOT) and not self.exists(pattern) and self.exists(moved)
        return moved if real else pattern

    def matches_something(self, pattern):
        """Also true below a folder this copy leaves out on purpose: there is nothing to compare."""
        parts = pattern.split("/")
        if parts[0] == "forks" and parts[1:] and parts[1] in FORKS and "/".join(parts[:2]) not in self.forks:
            return True
        if parts[0] == "release" and not pattern.startswith(PUBLIC_ROOT) and not (REPO / "release").is_dir():
            return True
        return self.exists(pattern)

    def exists(self, pattern):
        real = str(self.real(pattern))
        if not re.search(r"[*?]", pattern):
            return os.path.exists(real)
        return any(os.path.exists(path) for path in glob.iglob(real, recursive=True))


def git(folder, *args, may_fail=False):
    """Git's output. Never writes, not even the index. A failure stops the run, because "nothing
    changed" would be a wrong answer; with may_fail an answer of "no" (status 1) is None."""
    env = {k: v for k, v in os.environ.items() if k not in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE")}
    try:
        done = subprocess.run(["git", "--no-optional-locks", "-C", str(folder), *args], env=env,
                              stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    except OSError as error:
        stop("cannot run git: %s" % error)
    if done.returncode == 0:
        return done.stdout.decode("utf-8", "surrogateescape")
    if may_fail and done.returncode == 1:
        return None
    stop("git %s failed in %s (exit %d): %s" % (args[0], folder, done.returncode,
                                                done.stderr.decode("utf-8", "replace").strip() or "no message"))


class Changes:
    """The files changed in this repo and in the checkouts under forks/."""

    def __init__(self, paths, base=None):
        self.files, self.notes = {}, []         # file: where its old text is
        self.unknown = []           # forks of which nobody can say what changed
        self.known = self.add(REPO, "", base)
        for name, folder in paths.forks.items():
            if not self.add(folder, name + "/", base) and self.known and self.is_hidden(name, folder):
                self.cannot_tell(name, "is no Git checkout and this repo ignores it")

    @staticmethod
    def is_hidden(name, folder):
        """Whether this repo's Git says nothing about a folder that is no checkout of its own."""
        return folder != REPO / name or git(REPO, "check-ignore", "-q", name, may_fail=True) is not None

    def cannot_tell(self, name, why):
        self.unknown.append(name)
        self.notes.append("%s %s: what changed in it is unknown, so --changed runs every test of it" % (name, why))

    def add(self, folder, prefix, base):
        if not (folder / ".git").exists():
            return False            # not a checkout of its own
        for entry in filter(None, git(folder, "status", "--porcelain", "-z", "--no-renames",
                                      "--untracked-files=all").split("\0")):
            self.files[prefix + entry[3:]] = (folder, "HEAD", entry[3:])
        if base:
            # In a fork only a branch of that name counts: an upstream tag may share the name.
            # HEAD is each checkout's own.
            wanted = [base] if not prefix or base == "HEAD" else ["refs/heads/" + base, "refs/remotes/origin/" + base]
            is_shallow = git(folder, "rev-parse", "--is-shallow-repository").strip() == "true"
            fetch = "; this clone is shallow: run \"git -C %s fetch --unshallow\", or every test with --all" % folder
            commit = next(filter(None, (git(folder, "rev-parse", "--verify", "--quiet", name + "^{commit}",
                                            may_fail=True) for name in wanted)), None)
            if commit is None and not prefix:
                stop("%s is not a commit of this repo%s" % (base, fetch if is_shallow else ""))
            if commit is None:
                self.cannot_tell(prefix[:-1], "has no branch %s" % base)
                return True
            commit = commit.strip()
            start = git(folder, "merge-base", commit, "HEAD", may_fail=True)
            if start is None and is_shallow:
                stop("Git finds no common start of %s and HEAD in %s%s" % (base, folder, fetch))
            start = (start or commit).strip()
            if prefix:
                self.notes.append("%s: compared with its own %s, from %s" % (prefix[:-1], base, start[:12]))
            names = git(folder, "diff", "--name-only", "-z", "--no-renames", start, "HEAD")
            for name in filter(None, names.split("\0")):
                self.files[prefix + name] = (folder, start, name)
        return True

    def was_a_test(self, file):
        """Whether a file that is gone was a test: then nothing is left to run for it."""
        folder, commit, name = self.files.get(file, (None, None, None))
        mark = SUFFIXES.get(Path(file).suffix)
        was_there = folder and mark and git(folder, "ls-tree", "--name-only", commit, "--", name)
        text = git(folder, "show", "%s:%s" % (commit, name)) if was_there else None
        line = re.search(r"^%s run-host:[ \t]*(.*?)[ \t]*$" % mark, text, re.M) if text else None
        return line is not None and line[1] != "none"


# ---- The suite: every test, and which of them to run -------------------------

class Entry:
    """One test in one round."""

    def __init__(self, test, round_name="checkout"):
        self.test, self.round, self.key = test, round_name, (test.file, round_name)
        self.name = "%s/%s" % (ROUNDS[round_name], test.name) if test.plugin else test.name
        self.skip = ""


def runner_entry(name, file, in_plugin):
    """A row of the run that is no test: something the runner itself did or could not do."""
    row = types.SimpleNamespace(name=name, file=file, tier="read-along", plugin=in_plugin)
    return Entry(row, "installed" if in_plugin else "checkout")


class Suite:
    def __init__(self, plugin):
        self.plugin, self.paths = plugin, Paths(plugin)
        files = Files(plugin)
        self.ignored, self.lost = files.ignored, files.faults
        found = [Test(*each) for each in files.found]
        found = [t for t in found if t.file not in RUNNER_FILES and not is_product_file(t)]
        for test in found:
            for key, patterns in (("covers", test.covers), ("scans", test.scans)):
                for n, pattern in enumerate(patterns):
                    patterns[n] = self.paths.in_public_copy(pattern)
                    test.at.setdefault((key, patterns[n]), test.at[key, pattern])
        self.tests = [t for t in found if t.args is not None and not t.helper]
        self.installed_inputs = {INSTALLED_SCRIPT}
        if (REPO / INSTALLED_SCRIPT).is_file():
            self.installed_inputs |= set(re.findall(r"patches/[\w.-]+\.patch", (REPO / INSTALLED_SCRIPT).read_text()))
        library = Library(self.paths)
        for test in self.tests:
            library.follow(test)
        self.found = found

    def check(self, gone, only=None):
        """Stop on a wrong header. gone: files a change removed, which a line may still name.
        only: the tests asked for by name; a fault elsewhere is then a warning."""
        faults = [(None, text) for text in self.lost]
        for test in self.found:
            for key, patterns in (("covers", test.covers), ("scans", test.scans)):
                for pattern in patterns:
                    if not self.paths.matches_something(pattern) and not any(
                            pattern_regex(pattern).fullmatch(file) for file in gone):
                        test.fault("%s: %s matches no file" % (key, pattern), test.at[key, pattern])
            if test.args is None:
                test.fault("no run-host: line (a helper script says run-host: none)")
            if test in self.tests and not test.covers and not test.scans:
                test.fault("no covers: line")
            faults += [(test, "%s: %s" % (test.file, fault)) for fault in test.faults]
        names = collections.Counter(Entry(t).name for t in self.tests)
        names.update(Entry(t, "installed").name for t in self.tests if t.plugin)
        faults += [(t, "%s: another test is called %s too" % (t.file, Entry(t).name))
                   for t in self.tests if names[Entry(t).name] > 1]
        faults = in_order(faults)       # this can be asked twice, for two sets of tests
        fatal = [text for test, text in faults if only is None or test in only]
        for text in [text for test, text in faults if only is not None and test not in only]:
            warn(text)
        if fatal:
            stop("wrong test headers:\n  " + "\n  ".join(fatal))

    @staticmethod
    def entries(tests):
        """The tests with their rounds."""
        return [Entry(test, name) for test in tests for name in ROUNDS if name in (test.rounds or ["checkout"])]

    def covering(self, file):
        return [t for t in self.tests if t.covers_file(file)
                or file in self.installed_inputs and "installed" in t.rounds]

    def reading(self, file):
        """The tests a change to this file selects: those that cover it or scan it."""
        covering = self.covering(file)
        return covering + [t for t in self.tests if t not in covering and t.reads_file(file)]

    def uncovered(self, files, changes):
        helpers = {t.file for t in self.found if t.args is None}
        return [f for f in files if f not in RUNNER_FILES and f not in helpers and not self.covering(f)
                and not NO_TEST_NEEDED.search(f)
                and not (changes and not self.paths.real(f).exists() and changes.was_a_test(f))]


class Selection:
    """What an invocation runs, names or leaves out."""

    def __init__(self, suite, options):
        self.suite, self.notes = suite, []
        self.changed, self.uncovered = [], []
        changes = Changes(suite.paths, options.changed or None)
        gone = {f for f in changes.files if not suite.paths.real(f).exists()}
        wanted = options.only or ([options.covers] if options.covers else None)
        by_tier = collections.defaultdict(list)
        for test in suite.tests:
            by_tier[test.tier].append(test)

        if wanted:
            every = suite.entries(suite.tests)
            entries = [e for e in every if any(self.called(e, name) for name in wanted)]
            for name in wanted:
                if not any(self.called(e, name) for e in every):
                    # Perhaps it is there, but its header is wrong: then say what is wrong.
                    suite.check(gone, {t for t in suite.found if t.args is None and self.called(Entry(t), name)})
                    near = [e.name for e in every if name.strip("*").split("/")[-1] in e.name][:5]
                    stop("no test is called %s%s" % (name, "; near it: " + ", ".join(near) if near else ""))
            suite.check(gone, {e.test for e in entries})
            if options.covers and len(entries) > 1:
                stop("--covers takes one test, and %s names %d: %s"
                     % (options.covers, len(entries), " ".join(e.name for e in entries)))
            tests = []
        else:
            suite.check(gone)
            entries, tests = [], []
            selective = options.changed is not None or bool(options.for_files)
            if options.all:
                tests = by_tier["everyday"] + by_tier["tools"] + by_tier["read-along"]
            elif options.for_files:
                self.changed = [self.named_file(f) for f in options.for_files]
            else:
                if options.changed is not None and not changes.known:
                    stop("--changed needs a Git checkout")
                self.changed, self.notes = sorted(changes.files), changes.notes
            unknown = changes.unknown if options.changed is not None else []
            if self.changed:
                reads = {t for file in self.changed for t in suite.reading(file)}
                tests = [t for t in suite.tests if t.tier != "reproduction" and t in reads]
                self.uncovered = suite.uncovered(self.changed, None if options.for_files else changes)
            in_plugin = [f for f in self.uncovered if f.startswith(PLUGIN + "/")]
            if not options.all and (not selective or len(in_plugin) < len(self.uncovered)
                                    or RUNNER_FILES & set(self.changed)):
                tests = tests + by_tier["everyday"]
            if in_plugin or PLUGIN in unknown:
                tests = tests + by_tier["read-along"]
            for fork in unknown:
                tests = tests + [t for t in suite.tests if t.tier != "reproduction"
                                 and any(p.startswith(fork + "/") for p in t.covers + t.scans)]
            if not selective:
                tests = tests + by_tier["render"]
        if options.fork:
            tests = tests + by_tier["read-along"]
        chosen = {t.file for t in tests}
        tests = [t for t in suite.tests if t.file in chosen]
        entries += suite.entries(tests)
        self.entries = list(collections.OrderedDict((e.key, e) for e in entries).values())      # each once
        for entry in self.entries:
            if entry.test.tier == "render" and not wanted and not options.render:
                entry.skip = "a render test; pass --render"
        running = {e.test.file for e in self.entries}
        self.left_out = collections.OrderedDict(
            (tier, len([t for t in by_tier[tier] if t.file not in running])) for tier in TIERS)
        if wanted:
            self.left_out.clear()
        self.why_left_out = "none covers the files given" if options.for_files else "none of their files changed"

    @staticmethod
    def called(entry, name):
        return entry.name == name or fnmatch.fnmatchcase(entry.name, name)

    def fallback(self):
        """What the files no test covers made run."""
        in_plugin = [f for f in self.uncovered if f.startswith(PLUGIN + "/")]
        return " and ".join(["every everyday test"] * (len(in_plugin) < len(self.uncovered))
                            + ["every Audiobook Read-Along test"] * bool(in_plugin))

    def named_file(self, given):
        """A file given to --for: relative to where the runner was started, or to the repo."""
        for path in (Path(given), REPO / given):
            if path.exists():
                name = self.suite.paths.name(path)
                if name:
                    return name
        if self.suite.reading(given):
            return given            # gone, but a test names it
        stop("--for %s: no such file in this repo" % given)


# ---- Running -----------------------------------------------------------------

class Interrupted(BaseException):
    def __init__(self, number):
        super().__init__(number)
        self.number = number


# seconds: None for a test that did not run. reads and possible_reads: the Fern files its trace shows.
Result = collections.namedtuple("Result", "entry label status reason seconds checks inner_skips log "
                                          "detail command reads possible_reads",
                                defaults=(None, None, (), "-", (), "", frozenset(), frozenset()))
# late: stopped at its limit. output: what the test printed. doubtful: what was there when the runner
# saw that the test had ended, if another process may have printed it.
Ended = collections.namedtuple("Ended", "status seconds late output doubtful")
LATE_HEADING = "\n---- printed by another process after the test had ended ----\n"
CANNOT_TELL = "a process the test started was still running when it ended, so the last lines cannot be told apart"


def remove_folder(path):
    """Remove a folder, also when a test left one inside it shut."""
    shutil.rmtree(str(path), ignore_errors=True)
    for folder, inside, _ in os.walk(str(path)):
        for name in inside:
            if not os.path.islink(os.path.join(folder, name)):
                os.chmod(os.path.join(folder, name), stat.S_IRWXU)
    shutil.rmtree(str(path), ignore_errors=True)


OUR_RESULT = re.compile(r"([0-9]+) checks?, ([0-9]+) failures?")
UNITTEST_RAN = re.compile(r"Ran ([0-9]+) tests? in [0-9.]+s")
UNITTEST_COUNT = r"(?:skipped|expected failures)=[0-9]+"
UNITTEST_OK = re.compile(r"OK(?: \((%s(?:, %s)*)\))?" % (UNITTEST_COUNT, UNITTEST_COUNT))
# A line that starts like a result is one, right or wrong. With spaces before it, it is a wrong one.
LIKE_A_RESULT = re.compile(r"\s*(?:[0-9]+ *checks?\b|\S+ checks?,? \S+ failures?\b|Ran [0-9]+ *tests?\b)", re.I)


def result_lines(lines):
    """(line number, checks, what is wrong) for every line that is, or tries to be, a test's result."""
    out = []
    for number, line in enumerate(lines):
        if not LIKE_A_RESULT.match(line):
            continue
        ours, ran = OUR_RESULT.fullmatch(line), UNITTEST_RAN.fullmatch(line)
        if ours:
            checks, failures = int(ours[1]), int(ours[2])
            out.append((number, checks, "%d failures, but exit 0" % failures if failures else
                        "" if checks else "no checks"))
            continue
        verdict = (lines[number + 1:] or [""])[0]       # unittest prints it on the next line
        good = ran and UNITTEST_OK.fullmatch(verdict)
        skipped = re.search(r"skipped=([0-9]+)", good and good[1] or "")
        checks = int(ran[1]) - (int(skipped[1]) if skipped else 0) if ran else 0
        if good:
            wrong = ("a unittest summary that skips more than it ran" if checks < 0 else
                     "" if checks else "no checks, every case skipped" if skipped else "no checks")
        elif ran and re.match(r"FAILED\b", verdict):
            wrong = "a failed unittest run, but exit 0"
        elif ran and re.match(r"(OK|NO TESTS RAN)\b", verdict):
            wrong = "not a right result line: " + verdict
        else:
            wrong = "a unittest run without its verdict" if ran else "not a right result line: " + line
        out.append((number + bool(good or ran and re.match("FAILED|OK|NO TESTS", verdict)),
                    max(checks, 0) if ran else None, wrong))
    return out


def judge(text, doubtful, status, stopped_after):
    """(passed, reason, checks) for a finished test's output and exit status."""
    lines, rest = ([line.rstrip() for line in part.splitlines() if line.strip()] for part in (text, doubtful))
    results, unsure = result_lines(lines), result_lines(rest)
    checks = results[-1][1] if results and results[-1][0] == len(lines) - 1 else None
    if stopped_after:
        return False, "stopped after %d s" % stopped_after, checks
    if status < 0:
        return False, "killed by signal %d" % -status, checks
    if status:
        return False, "exit %d" % status, checks
    wrong = next((why for _, _, why in results if why), "")
    if wrong:
        return False, wrong, checks
    # A result among the doubtful lines cannot stand for a missing one, nor may a bad one be missed.
    if unsure and (checks is None or any(why for _, _, why in unsure)):
        return False, CANNOT_TELL, None
    if not lines + rest:
        return False, "no checks", 0
    if checks is None:
        return False, "ended before its result", None
    return True, "", checks


def skips_inside(text):
    """Count cases before grouping equal reasons. A shared reason can say SKIP [N] reason. Spaces before
    SKIP change nothing."""
    reasons = []
    named = 0
    problem = ""
    previous = ""
    for raw in text.splitlines():
        line = raw.rstrip()
        if not line:
            continue
        skip = re.match(r"\s*SKIP\b[ \t:-]*(?:\[([1-9][0-9]*)\]\s+)?(.*)$", line)
        verbose = re.search(r"""\.\.\. skipped (['"])(.*)\1$""", line)
        if skip or verbose:
            reason = (skip or verbose)[2].strip()
            if not reason:
                problem = "skip without a reason"
            reasons.append(reason or "no reason given")
            named += int(skip[1]) if skip and skip[1] else 1
        elif UNITTEST_RAN.fullmatch(previous) and UNITTEST_OK.fullmatch(line):
            counts = re.findall(r"\bskipped=([0-9]+)", line)
            total = sum(map(int, counts))
            if len(counts) > 1 or total != named:
                problem = f"unittest skip count is {total} but reasons account for {named}"
            named = 0
        previous = line
    return in_order(reasons), problem


def in_order(names):
    """Each name once, in the order it first came."""
    return list(collections.OrderedDict.fromkeys(names))


def failure_detail(text):
    """The FAIL lines of a failed test, else the end of its output."""
    lines = [line for line in text.splitlines() if not line.startswith("\tno file '")]
    # unittest's "FAIL: test_x (case)" only names the case; its message follows further down.
    fails = [line for line in lines if re.match(r"\s*FAIL\b(?!: \w+ \()", line)]
    if len(fails) > 12:
        return fails[:12] + ["... and %d more FAIL lines in the log" % (len(fails) - 12)]
    return fails or lines[-12:]


class Processes:
    """What the system tells about processes: the same questions on Linux and on macOS."""

    def __init__(self):
        self.linux = os.path.isdir("/proc/self")
        self.system = ctypes.CDLL(None)
        if self.linux:
            # A process that outlives its parent becomes the runner's child, not init's. So it stays
            # in the list after its own end, until the runner collects it: nobody else does.
            self.system.prctl(36, 1, 0, 0, 0)       # PR_SET_CHILD_SUBREAPER

    def details(self, pid):
        """(state, process group) from Linux's /proc, or None when there is no such process."""
        try:
            with open("/proc/%d/stat" % pid, "rb") as file:
                fields = file.read().rpartition(b")")[2].split()
        except OSError:
            return None
        ending = fields[0] in (b"Z", b"X", b"x") or int(fields[6]) & 0x4        # PF_EXITING
        return "ending" if ending else "running", int(fields[2])

    def runs(self, pid):
        """Whether a process has not begun to end. The system notes that first of all, before it
        closes the process's files and before any other process can learn of it."""
        if self.linux:
            details = self.details(pid)
            return bool(details) and details[0] == "running"
        info = (ctypes.c_uint32 * 34)()         # proc_bsdinfo; its first field holds the flags
        size = self.system.proc_pidinfo(pid, 3, ctypes.c_uint64(0), info, ctypes.sizeof(info))
        return size > 0 and not info[0] & 0x4   # PROC_FLAG_INEXIT

    def others(self, group, reader):
        """Whether another process than the group's first can have printed something just now: one
        that is there, or one that has come and gone since the first one ended. Of the second kind
        Linux keeps the process until collect_orphans, and macOS keeps the times: of the pipe's last
        write and of the end."""
        if self.linux:
            pids = [int(name) for name in os.listdir("/proc") if name.isdigit()]
            return any(pid != group and (self.details(pid) or ("", 0))[1] == group for pid in pids)
        found = (ctypes.c_int32 * 4096)()
        size = self.system.proc_listpids(2, group, found, ctypes.sizeof(found))     # PROC_PGRP_ONLY
        if any(pid and pid != group and self.runs(pid) for pid in found[:max(size, 0) // 4]):
            return True
        written, ended = os.fstat(reader).st_mtime_ns, self.time_of_end(group)
        return bool(ended) and written > ended + 50000      # the two clocks agree within microseconds

    def time_of_end(self, pid):
        """When a process that is not collected yet began to end on macOS, in the clock of files."""
        self.system.mach_absolute_time.restype = ctypes.c_uint64
        ratio, usage = (ctypes.c_uint32 * 2)(), (ctypes.c_uint64 * 12)()     # rusage_info_v0
        self.system.mach_timebase_info(ratio)
        for _ in range(1000):
            if self.system.proc_pid_rusage(pid, 0, usage) or usage[11]:
                break                   # ri_proc_exit_abstime, in ticks of the system's own clock
            time.sleep(0.001)
        if not usage[11]:
            return None
        # Read both clocks together; the closest of a few tries, in case the runner was held up.
        tries = [(self.system.mach_absolute_time(), time.time_ns(), self.system.mach_absolute_time()) for _ in range(5)]
        before, now, after = min(tries, key=lambda each: each[2] - each[0])
        return now - ((before + after) // 2 - usage[11]) * ratio[0] // ratio[1]

    def collect_orphans(self, group):
        """On Linux, let go of the ended processes of a group that outlived their parent. Returns whether
        there were any. Never collects the group's first process: its number has to stay taken."""
        collected = False
        while self.linux:
            try:
                ended = os.waitid(os.P_PGID, group, os.WEXITED | os.WNOHANG | os.WNOWAIT)
            except ChildProcessError:
                break
            if not ended or ended.si_pid == group:
                break
            os.waitpid(ended.si_pid, 0)
            collected = True
        return collected


class Output:
    """Copies what a test prints into its log, and knows which of it is certainly the test's.

    A child may print the same words to the same place, so only the order tells. After each piece it
    reads, the runner asks the system whether the test has begun to end. If not, the piece was there
    before, and so before any process could react to the end: it is sure. What comes with the end is
    the test's only if nobody else can have printed it: no other process of its group is there, none
    came and went since the end, and the other end of the pipe is closed. What comes later is late.

    On Linux the runner collects ended orphans meanwhile, as init does for a test that runs by itself:
    a test may wait until one is gone."""

    PIPE = 65536            # what a pipe holds: more than this cannot have been waiting in it

    def __init__(self, reader, log, pid, processes):
        self.reader, self.log, self.pid, self.processes = reader, log, pid, processes
        os.set_blocking(reader, False)
        self.waiting = select.poll()
        self.waiting.register(reader, select.POLLIN)
        self.sure = self.size = self.end = 0
        self.closed = self.others = False

    def copy(self):
        """Move one piece to the log. False when none is there now, or none will come any more."""
        try:
            piece = b"" if self.closed else os.read(self.reader, self.PIPE)
        except BlockingIOError:
            return False
        self.closed = self.closed or not piece
        self.log.write(piece)
        self.size += len(piece)
        return bool(piece)

    def until_the_end(self, deadline, too_late):
        """Read until the test has begun to end; call too_late once when the time is up."""
        while True:
            copied = self.copy()
            collected = self.processes.collect_orphans(self.pid)
            if not self.processes.runs(self.pid):
                self.others = collected     # those may have printed after the test's end
                return
            self.sure = self.size
            left = deadline - time.monotonic()
            if left <= 0:
                too_late()
                deadline = float("inf")
            elif not copied:
                # A test can leave a process that holds the pipe, so its end has to be looked for.
                pause = min(0.05, left)
                time.sleep(pause) if self.closed else self.waiting.poll(pause * 1000)

    def what_came_with_the_end(self):
        """Read what was waiting when the runner saw the end."""
        self.others = self.others or self.processes.others(self.pid, self.reader)
        patience = time.monotonic() + 1     # for a process outside the group that holds the pipe
        while not self.closed and self.size - self.sure <= self.PIPE:
            if self.copy() or self.closed:
                continue
            if self.others or time.monotonic() > patience:
                break
            self.waiting.poll(20)           # the test itself is still closing it
            self.others = self.processes.others(self.pid, self.reader)
        # Once more: a process may have been replaced by its own child while they were listed.
        self.others = self.others or self.processes.others(self.pid, self.reader)
        self.end = self.size

    def what_came_later(self):
        """Read what others printed until now. It is only kept to be looked at."""
        heading = self.log.tell()
        self.log.write(LATE_HEADING.encode())
        while self.size - self.end <= self.PIPE and self.copy():
            pass
        if self.size == self.end:
            self.log.seek(heading)
            self.log.truncate()

    def split(self, text):
        """(the test's own output, the doubtful rest) of the log's bytes."""
        sure = self.end
        if self.others or not self.closed:
            sure = text.rfind(b"\n", 0, self.sure) + 1      # a line that was not whole goes with the rest
        return text[:sure].decode("utf-8", "replace"), text[sure:self.end].decode("utf-8", "replace")


class Runner:
    def __init__(self, suite, luajit, stock, options, trace):
        self.suite, self.luajit, self.stock, self.options, self.trace = suite, luajit, stock, options, trace
        self.python = os.environ.get("PYTHON") or "python3"
        self.lock, self.running, self.stopping = threading.Lock(), set(), False
        self.processes = Processes()
        self.installed = None
        self.results, self.workers = [], []
        self.planned, self.started, self.finished = [], [], []      # labels, labels, results
        self.scratch = Path(tempfile.mkdtemp(prefix="kobo-host-tests."))
        self.logs = self.scratch / "logs"
        self.logs.mkdir()
        self.count = 0
        self.env = self.base_environment()

    def base_environment(self):
        # A Kobo may be connected to this computer: a test that calls one of these by mistake
        # must not reach it.
        guard = self.scratch / "guard"
        guard.mkdir()
        for name in ("adb", "ssh", "scp"):
            (guard / name).write_text("#!/bin/sh\necho 'run-host: a test called the real %s; refused' >&2\n"
                                      "exit 97\n" % name)
            (guard / name).chmod(0o755)
        env = {k: v for k, v in os.environ.items() if k not in NOT_FOR_TESTS}
        # Tests that can do without this one look for the name, so it is only there with a value.
        sync = pinned_input("STORYTELLERSYNC_SRC")
        env.update({"STORYTELLERSYNC_SRC": sync} if sync else {})
        env.update({"KOBO_ARM_BUILDER": arm_builder()} if arm_builder() else {})
        env.update(LUAJIT=self.luajit, KOREADER_STOCK=self.stock, FERN_TESTS=str(TESTS),
                   PYTHONDONTWRITEBYTECODE="1", PATH="%s:%s" % (guard, os.environ.get("PATH", os.defpath)))
        if self.suite.plugin:
            env["AUDIOBOOK_FORK"] = str(self.suite.plugin)
        return env

    def log_file(self, label):
        """A log of its own: the number tells apart names that differ only in "/", "_" or a space."""
        with self.lock:
            self.count += 1
            return self.logs / ("%d-%s.log" % (self.count, re.sub(r"[^\w.#-]", "_", label)[:100]))

    # -- one process group --

    def execute(self, command, env, log, limit):
        """Run a command in its own process group, its output in its own log. Returns None when the
        whole run is being stopped, else Ended."""
        with open(log, "w+b") as out:
            with self.lock:
                if self.stopping:
                    return None
                start = time.monotonic()
                # Under the lock, no other test starts, so none inherits this pipe.
                reader, writer = os.pipe()
                try:
                    process = subprocess.Popen(command, cwd=str(REPO), env=env, stdin=subprocess.DEVNULL,
                                               stdout=writer, stderr=subprocess.STDOUT, start_new_session=True)
                except OSError as error:
                    os.close(reader)
                    text = "could not start %s: %s\n" % (command[0], error)
                    out.write(text.encode("utf-8", "replace"))
                    return Ended(127, 0.0, False, text, "")
                finally:
                    os.close(writer)
                self.running.add(process)
            late = []
            output = Output(reader, out, process.pid, self.processes)
            try:
                output.until_the_end(start + limit, lambda: self.stop_late(process, late))
                output.what_came_with_the_end()
            finally:
                self.collect(process)
                seconds = time.monotonic() - start
                output.what_came_later()
                os.close(reader)
            out.seek(0)
            text, doubtful = output.split(out.read())
        if self.stopping:
            return None
        return Ended(process.returncode, seconds, bool(late) and process.returncode < 0, text, doubtful)

    # A group is only signaled under the lock and before its leader is collected. Until then the
    # leader, also a dead one, keeps its process ID, which is the group's, so the signal cannot
    # reach a stranger that was given the same ID.

    def signal_group(self, process):
        """For a caller that holds the lock."""
        if process.returncode is None:
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except OSError:         # nothing alive is left in it
                pass

    def stop_late(self, process, late):
        with self.lock:
            if process.returncode is None:
                late.append(True)
                self.signal_group(process)

    def collect(self, process):
        """End what is left of a test's group, then collect the test."""
        with self.lock:
            self.signal_group(process)
            process.wait()
            self.running.discard(process)
            self.processes.collect_orphans(process.pid)

    def stop_everything(self):
        with self.lock:
            self.stopping = True
            for process in self.running:
                self.signal_group(process)
        for worker in self.workers:
            worker.join(5)

    def start_worker(self, work):
        """Tests run in these threads only, so a signal, which Python handles in the main
        thread, never lands between starting a process and noting it."""
        worker = threading.Thread(target=work, daemon=True)
        self.workers.append(worker)
        worker.start()
        return worker

    # -- the plugin with the Kobo's installed btmanager.lua --

    def build_installed(self):
        """Make a copy of the plugin with the btmanager.lua the Kobo runs, or report why not."""
        folder, log = self.scratch / "installed", self.log_file("fork-installed/build")
        text, seconds = "", 0.0
        try:
            folder.mkdir()
            done = self.execute(["bash", str(REPO / INSTALLED_SCRIPT), str(folder / "build")],
                                dict(self.env, TMPDIR=str(folder)), log, DEFAULT_LIMIT)
            if done is None:
                return
            text, seconds = done.output, done.seconds
            problem = "exit %d" % done.status if done.status else ""
            if done.late:
                problem = "stopped after %d s" % DEFAULT_LIMIT
            if not problem:
                self.copy_plugin(folder / "plugin", folder / "build/btmanager.lua")
                self.suite.paths.roots.insert(0, (os.path.realpath(str(folder / "plugin")), PLUGIN))
                self.installed = folder / "plugin"
                return
        except Exception as error:
            problem = str(error) or type(error).__name__
        entry = runner_entry("build", INSTALLED_SCRIPT, True)
        self.report(Result(entry, entry.name, "FAIL", problem, seconds, log=str(log),
                           detail=["could not prepare the plugin with the installed btmanager.lua",
                                   *failure_detail(text)],
                           command=shell_line(["bash", INSTALLED_SCRIPT, str(folder / "build")])))

    def copy_plugin(self, copy, installed):
        """Copy the plugin and put the installed btmanager.lua in the copy. A link becomes the file
        or folder it leads to: through a link in the copy, a test would write to the checkout."""
        if not installed.is_file() or not installed.stat().st_size:
            raise RuntimeError("%s left no btmanager.lua" % INSTALLED_SCRIPT)
        plugin = self.suite.plugin
        self.copy_folder(plugin, copy, plugin, ())
        target = copy / "btmanager.lua"
        if target.exists():
            target.unlink()
        with open(str(target), "xb") as out:
            out.write(installed.read_bytes())

    def copy_folder(self, source, copy, plugin, above):
        def stop_at(path, why):
            raise RuntimeError("cannot copy the plugin's %s: %s" % (os.path.relpath(str(path), str(plugin)), why))
        real = os.path.realpath(str(source))
        if real in above:
            stop_at(source, "it is a link to a folder it is in")
        path = source
        try:
            copy.mkdir()
            inside = [each for each in sorted(source.iterdir()) if source != plugin or each.name != ".git"]
            for path in inside:
                if not path.exists():
                    stop_at(path, "it is a link to %s, which does not exist" % os.readlink(str(path)))
                elif path.is_dir():
                    self.copy_folder(path, copy / path.name, plugin, above + (real,))
                else:
                    shutil.copy2(str(path), str(copy / path.name))
        except OSError as error:
            stop_at(path, error.strerror or error)

    def plugin_files(self):
        """What tells whether a file of the plugin's checkout changed, for each of them."""
        listed, plugin = {}, str(self.suite.plugin)
        for folder, inside, files in os.walk(plugin):
            inside[:] = [d for d in inside if d not in (".git", "__pycache__")]
            for path in (os.path.join(folder, name) for name in files + inside):
                try:
                    status = os.lstat(path)
                except OSError:
                    continue            # gone meanwhile
                if not stat.S_ISDIR(status.st_mode):
                    listed[os.path.relpath(path, plugin)] = status.st_ino, status.st_size, status.st_mtime_ns
        return listed

    def check_plugin_files(self, before):
        """The installed round works on a copy, so the checkout has to be as it was."""
        after = self.plugin_files()
        changed = sorted(name for name in set(before) | set(after) if before.get(name) != after.get(name))
        if changed:
            entry = runner_entry("checkout", PLUGIN, True)
            self.report(Result(entry, entry.name, "FAIL", "files of the plugin's checkout changed during the round",
                               0.0, detail=["%s/%s" % (PLUGIN, name) for name in changed]
                               + ["A test wrote there, or somebody was at work in it."]))

    # -- one test --

    def missing(self, entry):
        """Why this test cannot run here, or an empty string."""
        test = entry.test
        if entry.skip:
            return entry.skip
        if not self.suite.plugin and "{fork}" in " ".join(test.args):
            return NO_PLUGIN
        for need in test.needs:
            kind, _, name = need.partition(":")
            if kind == "env" and name:
                if not self.env.get(name):
                    return "needs %s (set it)" % name
            elif kind == "file" and name:
                if not os.path.exists(os.path.expanduser(os.path.join(str(REPO), name))):
                    return "needs the file %s" % name
            elif not shutil.which(need):
                return "needs the command %s" % need
        return ""

    def command(self, entry, folder):
        test = entry.test
        plugin = self.installed if entry.round == "installed" else self.suite.plugin
        values = {"repo": str(REPO), "patches": str(REPO / "patches"), "stock": self.stock, "fork": str(plugin)}

        def fill(found):
            if found[1] not in ("tmp", "newtmp"):
                return values[found[1]]
            fresh = tempfile.mkdtemp(prefix="", dir=str(folder))
            return fresh if found[1] == "tmp" else fresh + "/new"
        args = [re.sub(r"\{(\w+)\}", fill, word) for word in test.args]
        script = str(test.path) if test.plugin else test.file
        if test.path.suffix == ".lua":
            start = [self.luajit]
        elif test.path.suffix == ".py":
            start = [self.python, "-B", "-u"]       # unbuffered, so the result line comes last
        else:
            try:
                with open(str(test.path), "rb") as source:
                    start = ["sh" if source.readline().rstrip().endswith(b"/sh") else "bash"]
            except OSError:         # gone since the run began; bash says so
                start = ["bash"]
        return start + [script] + args, plugin

    def run_test(self, entry, label):
        test, log = entry.test, self.log_file(label)
        folder = self.scratch / log.name.split("-")[0]
        folder.mkdir()
        (folder / "tmp").mkdir()
        command, plugin = self.command(entry, folder)
        env = dict(self.env, TMPDIR=str(folder / "tmp"))
        if plugin:
            env["AUDIOBOOK_FORK"] = str(plugin)
        if self.trace:
            helpers = TESTS / "support"
            env.update(FERN_TRACE=str(folder / "trace"), LUA_INIT="@%s" % (helpers / "trace.lua"),
                       FERN_LUA_INIT=env.get("LUA_INIT", ""),
                       PYTHONPATH=os.pathsep.join(filter(None, [str(helpers / "trace"), env.get("PYTHONPATH")])))
        done = self.execute(command, env, log, test.limit)
        if done is None:
            return None
        text = done.output + done.doubtful
        opened, named = self.fern_files_read(folder / "trace") if self.trace else (set(), set())
        passed, reason, checks = judge(done.output, done.doubtful, done.status, test.limit if done.late else 0)
        skips, skip_problem = skips_inside(text)
        if passed and skip_problem:
            passed, reason = False, skip_problem
        if reason == "no checks, every case skipped" and skips:
            reason += ": " + "; ".join(skips)
        detail = [] if passed else failure_detail(text)
        own = {test.file, self.suite.paths.name(str(test.path))}       # the second when it is a link
        reads = {f for f in opened if f not in own and f not in test.uses and f not in RUNNER_FILES}
        possible = {f for f in named - opened if not test.reads_file(f) and f not in RUNNER_FILES}
        if passed and not self.options.covers:
            unnamed = sorted(f for f in reads if not test.reads_file(f))
            if unnamed:
                passed, reason = False, "reads files its header does not name"
                detail = ["add to %s:" % test.file] + covers_lines(unnamed, SUFFIXES[test.path.suffix])
        if passed:
            remove_folder(folder)
        return Result(entry, label, "PASS" if passed else "FAIL", reason, done.seconds, checks, skips,
                      str(log), detail, shell_line(command), reads, possible)

    def fern_files_read(self, trace):
        """The Fern files in a trace, as (opened, named in a command). A line is the path of a file
        the test opened, or "$", a folder, a tab and a command run there. A command's words may be
        paths, but only its text is known: "cd FOLDER" and "-C FOLDER" (git, make, tar) move the
        rest of it. The words of a list of arguments each follow a "\x1f"."""
        opened, named = set(), set()
        if trace.is_file():
            for line in set(trace.read_text(encoding="utf-8", errors="surrogateescape").split("\n")):
                folder, tab, command = line[1:].partition("\t")
                if not (line.startswith("$") and tab):
                    opened.add(os.path.join(str(REPO), line))
                    continue
                words = [command] if "\x1f" not in command else command.split("\x1f")[1:]
                pieces = [piece for word in words for piece in
                          ([word] if len(words) > 1 else []) + (re.findall(r"[\w@%+=:,.~/-]+", word)
                                                                if len(words) == 1 or " " in word else [])]
                at, moves = os.path.join(str(REPO), folder), False
                for word in pieces:
                    path = os.path.join(at, word)
                    if moves:
                        at = path
                    else:
                        named.add(path)
                    moves = word in ("cd", "-C")
        return self.fern_files(opened), self.fern_files(named)

    def fern_files(self, paths):
        found = set()
        for path in paths:
            # Python opens the compiled copy of a module when there is one.
            compiled = re.fullmatch(r"(.*/)__pycache__/([^/.]+)\.[^/]*\.pyc", path)
            path = compiled[1] + compiled[2] + ".py" if compiled else path
            name = self.suite.paths.name(path) if "\0" not in path and os.path.isfile(path) else None
            if name and not re.search(r"(^|/)(\.git|__pycache__)(/|$)|^private/|^STATE\.md$", name):
                found.add(name)
        return found

    # -- the whole run --

    def run(self, entries, times):
        def is_installed(entry):
            return entry.round == "installed"
        reasons = [(entry, self.missing(entry)) for entry in entries]
        ready = [entry for entry, reason in reasons if not reason]
        build = any(is_installed(entry) for entry in ready)
        before = self.plugin_files() if build else {}
        for entry, reason in reasons:
            if reason and not (build and is_installed(entry)):
                self.report(Result(entry, entry.name, "SKIP", reason))
        if build:
            self.start_worker(self.build_installed).join()
        for entry, reason in reasons:
            if build and is_installed(entry) and (reason or not self.installed):
                if self.installed:
                    self.report(Result(entry, entry.name, "SKIP", reason))
                else:           # the round was asked for and did not run: a failure, never a skip
                    for label in self.labels(entry):
                        self.report(Result(entry, label, "FAIL", "not run: fork-installed/build failed", 0.0))
        if not self.installed:
            ready = [entry for entry in ready if not is_installed(entry)]
        # Longest first, so that no long test starts when the others are done; unknown ones lead.
        ready.sort(key=lambda e: -times.get(e.name, float("inf")))
        items = [(entry, label) for labels in zip(*([(e, label) for label in self.labels(e)] for e in ready))
                 for entry, label in labels]
        self.planned = [label for _, label in items]
        self.run_batch([i for i in items if not i[0].test.alone], self.options.jobs)
        self.run_batch([i for i in items if i[0].test.alone], 1)
        if self.installed:
            self.check_plugin_files(before)

    def labels(self, entry):
        """A name for each time a test runs."""
        return [entry.name if n == 1 else "%s#%d" % (entry.name, n) for n in range(1, self.options.repeat + 1)]

    def run_batch(self, items, jobs):
        waiting, done = collections.deque(items), queue.Queue()

        def work():
            while not self.stopping:
                try:
                    entry, label = waiting.popleft()
                except IndexError:
                    return
                self.started.append(label)
                try:
                    result = self.run_test(entry, label)
                except Exception:
                    result = Result(entry, label, "FAIL", "the runner could not run it", 0.0,
                                    detail=traceback.format_exc().splitlines())
                self.finished += [result] if result else []
                done.put(result)
        for _ in range(min(jobs, len(items))):
            self.start_worker(work)
        for _ in items:
            result = done.get()
            if result:
                self.report(result)

    def report_the_rest(self):
        """After a stop: the results that nobody has printed yet."""
        for result in self.finished:
            if not any(result is told for told in self.results):
                self.report(result)

    def report(self, result):
        self.results.append(result)
        if result.status == "SKIP":
            print("SKIP  %-44s %s" % (result.label, result.reason))
        elif result.status == "PASS":
            checks = "" if result.checks is None else "  %d checks" % result.checks
            print("PASS  %-44s %.1fs%s" % (result.label, result.seconds, checks))
            if self.options.verbose:
                self.print_indented(Path(result.log).read_text(errors="replace").splitlines())
        else:
            print("FAIL  %-44s %s, %.1fs, log %s" % (result.label, result.reason, result.seconds, result.log))
            full = self.options.verbose and os.path.isfile(result.log)
            self.print_indented(Path(result.log).read_text(errors="replace").splitlines() if full else result.detail)
            self.print_indented(["command: " + result.command] if result.command else [])
        if result.possible_reads:
            self.print_indented(["Possible reads (only named in a command, not checked): "
                                 + " ".join(sorted(result.possible_reads))])

    @staticmethod
    def print_indented(lines):
        for line in lines:
            print("      " + line)


# ---- Reporting ---------------------------------------------------------------

def shell_line(words):
    """Words as a command line that can be pasted into a shell."""
    return " ".join(shlex.quote(word) for word in words)


def covers_lines(files, mark):
    """covers: lines for these files; six or more of a kind in one folder become a pattern."""
    kinds = collections.defaultdict(list)
    for file in files:
        folder, _, name = file.rpartition("/")
        kinds[folder, os.path.splitext(name)[1]].append(file)
    patterns = []
    for (folder, suffix), names in kinds.items():
        patterns += ["%s/*%s" % (folder, suffix)] if len(names) > 5 and folder and suffix else names
    lines = []
    for pattern in sorted(patterns):
        if lines and len(lines[-1]) + len(pattern) < 110:
            lines[-1] += " " + pattern
        else:
            lines.append("%s covers: %s" % (mark, pattern))
    return lines


def names_with_counts(results):
    """Each test's name once; with --repeat, how many of its runs these were."""
    counts = collections.OrderedDict()
    for result in results:
        counts[result.entry.name] = counts.get(result.entry.name, 0) + 1
    return " ".join(name if n == 1 else "%s(x%d)" % (name, n) for name, n in counts.items())


def cut_short(runner):
    """The runs a stop took away: (those it ended, those that never started)."""
    finished = {result.label for result in runner.finished}
    return [label for label in runner.started if label not in finished], [
        label for label in runner.planned if label not in runner.started]


def print_summary(selection, runner, wall, stopped=None):
    results = runner.results
    by_status = {s: [r for r in results if r.status == s] for s in ("PASS", "FAIL", "SKIP")}

    def counts(rows):
        return "%d passed, %d failed, %d skipped" % tuple(
            sum(r.status == s for r in rows) for s in ("PASS", "FAIL", "SKIP"))
    print()
    print("Summary: " + counts(results))
    if stopped:
        ended, never = cut_short(runner)
        print("Stopped by %s: %d ended before their result, %d never started" % (stopped, len(ended), len(never)))
    rounds = [("fork", "fork (fork btmanager.lua)"),
              ("fork-installed", "fork-installed (Kobo's installed btmanager.lua)")]
    rounds = [(title, [r for r in results if r.entry.name.startswith(prefix + "/")]) for prefix, title in rounds]
    if any(rows for _, rows in rounds):
        print("Audiobook fork rounds:")
        for title, rows in rounds:
            print("  %s: %s" % (title, counts(rows)))
    if by_status["FAIL"]:
        print("Failed: " + names_with_counts(by_status["FAIL"]))
    if by_status["SKIP"]:
        print("Skipped: " + names_with_counts(by_status["SKIP"]))
    inner = collections.OrderedDict()
    for result in results:
        if result.inner_skips:
            inner.setdefault(result.entry.name, []).extend(result.inner_skips)
    if inner:
        print("Skipped inside tests: " + ", ".join("%s (%s)" % (n, "; ".join(in_order(why)))
                                                   for n, why in inner.items()))
    if selection.uncovered:
        print("Uncovered: %s (ran %s)" % (" ".join(selection.uncovered), selection.fallback()))
    print_left_out(selection)
    timed = sorted((r for r in results if r.seconds is not None), key=lambda r: -r.seconds)
    if timed:
        slow = [r for r in timed[:10] if r.entry.test.tier == "everyday" and r.seconds > SLOW_EVERYDAY]
        print("Slowest: " + ", ".join("%s %.1fs%s" % (r.label, r.seconds, "*" if r in slow else "")
                                      for r in timed[:10])
              + (" (* an everyday test over %g s)" % SLOW_EVERYDAY if slow else ""))
    print("Time: %.0fs at %d jobs, %.0fs of tests" % (wall, runner.options.jobs, sum(r.seconds for r in timed)))
    if by_status["FAIL"]:
        names = shell_line(in_order(r.entry.name for r in by_status["FAIL"] if isinstance(r.entry.test, Test)))
        if names:
            print("Run them again: python3 tests/run_host.py --only " + names)
        if not stopped:
            print("Logs kept in %s" % runner.logs)


def expected_skips(file):
    try:
        lines = [line.strip() for line in Path(file).read_text(encoding="utf-8").splitlines()]
    except (OSError, UnicodeDecodeError) as error:
        stop("--skips %s: %s" % (file, error))
    return {line for line in lines if line and not line.startswith("#")}


def print_wrong_skips(expected, results):
    """Whether the skips differ from the expected ones, either way. Each difference is printed."""
    skipped = {r.entry.name for r in results if r.status == "SKIP"}
    skipped |= {"%s: %s" % (r.entry.name, reason) for r in results for reason in r.inner_skips}
    for name in sorted(skipped - expected):
        print("Unexpected skip: " + name)
    for name in sorted(expected - skipped):
        print("Expected to be skipped, but was not: " + name)
    return skipped != expected


def print_left_out(selection):
    left = [(tier, n) for tier, n in selection.left_out.items() if n]
    waiting = ", ".join("%d %s" % (n, tier) for tier, n in left if tier not in ("render", "reproduction"))
    if waiting:
        print("Not run: %s (%s; --all runs them)" % (waiting, selection.why_left_out))
    if dict(left).get("render"):
        print("Not run: %d render (%s; --all --render runs them)" % (dict(left)["render"], selection.why_left_out))
    open_bugs = dict(left).get("reproduction")
    if open_bugs:
        print("Not run: %d reproduction%s of open bugs (run by name with --only)"
              % (open_bugs, "" if open_bugs == 1 else "s"))


def write_summary(file, selection, runner, wall, stopped=None):
    rows = [dict(name=r.entry.name, run=r.label, file=r.entry.test.file, tier=r.entry.test.tier,
                 round=r.entry.round if r.entry.test.plugin else None, status=r.status, reason=r.reason,
                 seconds=None if r.seconds is None else round(r.seconds, 2), checks=r.checks,
                 inner_skips=list(r.inner_skips), possible_reads=sorted(r.possible_reads)) for r in runner.results]
    data = dict(command=sys.argv, jobs=runner.options.jobs, wall_seconds=round(wall, 2),
                passed=sum(r["status"] == "PASS" for r in rows), failed=sum(r["status"] == "FAIL" for r in rows),
                skipped=sum(r["status"] == "SKIP" for r in rows), changed=selection.changed,
                uncovered=selection.uncovered, not_run=selection.left_out,
                stopped=stopped,
                never_started=cut_short(runner)[1], tests=rows)
    Path(file).write_text(json.dumps(data, indent=1) + "\n")


class Times:
    """Each test's seconds in its last passing run, kept in the setup cache to order the next one."""

    def __init__(self):
        self.file = cache_folder() / "run-host-times.json"
        self.seconds = self.read()

    def read(self):
        try:
            return {str(k): float(v) for k, v in json.loads(self.file.read_text()).items()}
        except (OSError, ValueError, AttributeError, TypeError):
            return {}

    def save(self, results):
        new = {r.entry.name: round(r.seconds, 2) for r in results if r.status == "PASS"}
        try:
            self.file.parent.mkdir(parents=True, exist_ok=True)
            # Another run may have saved since this one started: read again, one run at a time.
            with open(str(self.file) + ".lock", "w") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                partial = self.file.with_name(self.file.name + ".new")
                partial.write_text(json.dumps(dict(self.read(), **new), indent=0, sort_keys=True) + "\n")
                partial.replace(self.file)
        except OSError:
            pass                    # only the order of the next run depends on it


# ---- Command line ------------------------------------------------------------

def parse(argv):
    def positive(text):
        if not re.fullmatch("0*[1-9][0-9]{0,8}", text):
            raise argparse.ArgumentTypeError("%s is not a number above zero" % text)
        return int(text)

    class Parser(argparse.ArgumentParser):
        def error(self, message):
            if "not allowed with argument" in message and "--only" in message:
                message += ("\nrun-host: --only alone runs a test of any tier; both rounds of a test of the "
                            "plugin: --only fork/NAME fork-installed/NAME")
            super().error(message)
    parser = Parser(add_help=False, usage="tests/run_host.py [options] (see --help)", allow_abbrev=False)
    which = parser.add_mutually_exclusive_group()
    which.add_argument("--changed", nargs="?", const="", metavar="BASE")
    which.add_argument("--for", nargs="+", dest="for_files", metavar="FILE")
    which.add_argument("--only", nargs="+", metavar="NAME")
    which.add_argument("--all", action="store_true")
    which.add_argument("--covers", metavar="NAME")
    for name in ("--fork", "--render", "--list"):
        parser.add_argument(name, action="store_true")
    parser.add_argument("--verbose", "-v", action="store_true")
    parser.add_argument("--help", "-h", action="store_true")
    parser.add_argument("--jobs", type=positive)
    parser.add_argument("--repeat", type=positive, default=1)
    parser.add_argument("--summary", metavar="FILE")
    parser.add_argument("--skips", metavar="FILE")
    options = parser.parse_args(argv)
    if options.jobs is None:
        try:
            options.jobs = positive(os.environ.get("FERN_TEST_JOBS") or "4")
        except argparse.ArgumentTypeError as error:
            stop("FERN_TEST_JOBS: %s" % error)
    if options.covers and options.fork:
        stop("--covers takes one test's name")
    return options


def print_list(selection):
    for note in selection.notes:
        print("Note: " + note)
    for file in selection.uncovered:
        print("UNCOVERED %s" % file)
    for entry in selection.entries:
        note = "  (%s)" % entry.skip if entry.skip else ""
        print("%-52s %-12s %s%s" % (entry.name, entry.test.tier, entry.test.file, note))
    print("\n%d tests" % len(selection.entries))
    print_left_out(selection)


STOPS = {signal.SIGINT: "Ctrl-C", signal.SIGTERM: "SIGTERM", signal.SIGHUP: "SIGHUP"}


def interrupt(number, _):
    for each in STOPS:              # once is enough: nothing disturbs what follows
        signal.signal(each, signal.SIG_IGN)
    raise Interrupted(number)


def main(argv):
    options = parse(argv)
    if options.help:
        print(__doc__.strip())
        return 0
    sys.stdout.reconfigure(line_buffering=True, errors="replace")
    for number in STOPS:
        if signal.getsignal(number) != signal.SIG_IGN:
            signal.signal(number, interrupt)
    try:
        return run(options)
    except Interrupted as error:    # before the first test, or a second time
        print("\nrun-host: stopped", file=sys.stderr)
        return 128 + error.number
    except Exception as error:
        at = traceback.extract_tb(error.__traceback__)[-1]
        print("run-host: a fault of the runner itself%s: %s: %s (%s:%s)" % (
            ", while it read " + READING[0] if READING else "", type(error).__name__, error,
            os.path.basename(at.filename), at.lineno), file=sys.stderr)
        return 2


def run(options):
    plugin = plugin_folder()
    suite = Suite(plugin)
    for ignored in suite.ignored:
        warn("ignored: " + ignored)
    selection = Selection(suite, options)
    READING.clear()
    if options.list:
        print_list(selection)
        return 0
    expected = expected_skips(options.skips) if options.skips else None
    luajit, stock = required_inputs()
    print("LuaJIT: %s\nStock KOReader: %s\nAudiobook fork: %s" % (luajit, stock, plugin or "missing"))
    for note in selection.notes:
        print("Note: " + note)
    for file in selection.uncovered:
        print("UNCOVERED %s" % file)
    no_plugin = not plugin and (options.fork or options.all)
    if not selection.entries and not no_plugin:
        print("\nNothing to run: %s" % ("no test is needed for the changed files" if selection.changed
                                        else "nothing changed"))
    print()

    start, times, stopped, runner = time.monotonic(), Times(), None, None
    try:
        runner = Runner(suite, luajit, stock, options, trace=bool(options.all or options.covers))
        try:
            if no_plugin:
                row = runner_entry("fork tests", PLUGIN, False)
                runner.report(Result(row, row.name, "SKIP", NO_PLUGIN))
            runner.run(selection.entries, times.seconds)
        except Interrupted as error:
            stopped = error
            runner.stop_everything()
            runner.report_the_rest()
        wall = time.monotonic() - start
        if options.covers and not stopped:
            for result in runner.results:
                print("\n%s reads:" % result.label)
                print("\n".join(covers_lines(result.reads, SUFFIXES[result.entry.test.path.suffix])
                                or ["no Fern file beyond itself and what it names with T.use and T.patch"]))
        name = STOPS[stopped.number] if stopped else None
        print_summary(selection, runner, wall, name)
        times.save(runner.results)
        if options.summary:
            write_summary(options.summary, selection, runner, wall, name)
        failed = any(r.status == "FAIL" for r in runner.results)
        wrong_skips = expected is not None and not stopped and print_wrong_skips(expected, runner.results)
        if options.all and expected is None and any(r.status == "SKIP" or r.inner_skips for r in runner.results):
            print("Skips not compared with a list of the expected ones: give one with --skips FILE")
        if stopped:
            print("\nrun-host: stopped; its tests and its scratch folder are gone", file=sys.stderr)
        elif failed:
            runner.scratch = None       # its logs are kept
        return 128 + stopped.number if stopped else 1 if failed or wrong_skips else 0
    finally:
        if runner:
            runner.stop_everything()
            if runner.scratch:
                remove_folder(runner.scratch)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
