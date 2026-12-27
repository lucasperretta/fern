"""Stand-in commands, a stand-in clock and a runner for Python host tests.

Not a test. A test in tests/<area>/ loads it from tests/support/standins.py:

    REPO = Path(__file__).resolve().parents[2]
    sys.path.insert(0, str(REPO / "tests/support"))
    import standins

StandIns(folder)     a folder of stand-in commands for shell scripts under test
    .add(name, body)     a command written as shell lines; name may be a path below the folder
    .record(name, body)  the same, and it notes the words of every call
    .calls(name)         those calls, one text per call ("" for a call without words)
    .path()              a PATH with the folder first
Clock(now)           time() and sleep() of a clock that moves only when something sleeps; put it
                     in place of a module's `time`. monotonic() follows it
refuse(name, ...)    from here on this process and what it starts cannot run these commands: a start
                     that names one anywhere (after `env`, in a shell's text, as executable=) is an
                     error, and stand-ins that fail come first in PATH for scripts that call one
RefuseCommands(...)  refuse(...), and put it in place of a module's `subprocess`: a test can then
                     replace its `run` or `Popen` for that module alone
wait_for(done)       waits until done() is true, at most `timeout` seconds
within(limit, attempt)   for a real time limit: runs attempt() until one run took less than `limit` seconds,
                     five times at most, and returns (seconds, what it returned) of the quickest. A busy
                     computer only ever adds time, so a command that is slow by itself never gets there
Skip(reason)         raise it in a test that cannot run here
run_tests(names)     runs the test_* functions of a module and prints the result line

Why every stand-in is a link: macOS checks each new executable file at its first start, which
takes about 0.2 s. All stand-ins of a test share one script that is checked once. It reads its
lines from the file "<name>.body" beside the link, which is plain data.
"""
import atexit
import concurrent.futures
import multiprocessing
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import traceback
from pathlib import Path

_shared = None
_refused = set()
# What a refusing stand-in does. It also notes the call, because a script may hide its error.
REFUSAL = """echo "a host test tried to run the real ${0##*/}: ${0##*/} $*" | tee -a "${FERN_TEST_REFUSED:-/dev/null}" >&2
exit 99
"""


def _script():
    """The one executable behind every stand-in of this process."""
    global _shared
    if _shared is None:
        folder = Path(tempfile.mkdtemp(prefix="fern-standins."))
        atexit.register(shutil.rmtree, folder, ignore_errors=True)
        script = folder / "standin"
        script.write_text('#!/bin/sh\n. "$0.body"\n')
        script.chmod(0o555)  # writing through a link would change every stand-in; now it is an error
        (folder / "standin.body").write_text(":\n")
        subprocess.run([str(script)], check=True)
        _shared = script
    return _shared


class StandIns:
    def __init__(self, folder):
        self.folder = Path(folder)

    def add(self, name, body):
        path = self.folder / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.with_name(path.name + ".body").write_text(body)
        if not path.is_symlink():
            path.unlink(missing_ok=True)
            path.symlink_to(_script())
        return path

    def record(self, name, body=":\n"):
        return self.add(name, 'echo "$*" >>"$0.calls"\n' + body)

    def calls(self, name):
        path = self.folder / (name + ".calls")
        return path.read_text().splitlines() if path.exists() else []

    def path(self):
        return "%s:%s" % (self.folder, os.environ.get("PATH", "/usr/bin:/bin"))


class Clock:
    def __init__(self, now=1797000000.0):
        self.now = now

    def time(self):
        return self.now

    monotonic = time

    def sleep(self, seconds):
        self.now += max(0.0, seconds)

    def __getattr__(self, name):  # strftime and the like
        return getattr(time, name)


def _texts(value):
    """Every text in a command, whatever its shape: a word, a list of words, a mix."""
    if isinstance(value, (str, bytes, os.PathLike)):
        yield os.fsdecode(value)
    elif isinstance(value, (list, tuple)):
        for part in value:
            yield from _texts(part)


def check_command(*parts):
    """An error if a refused command is named anywhere in parts, with or without its folder."""
    for text in _texts(parts):
        for word in re.findall(r"[\w.+/-]+", text + " " + re.sub(r"[\\\\'\"]", "", text)):
            name = os.path.basename(word).lower()  # the Mac's drive takes ADB for adb
            if name in _refused:
                raise AssertionError("a host test tried to run the real %s" % name)


def _on_start(event, details):
    """Python reports every start of a program here, before it happens."""
    if event == "subprocess.Popen":
        check_command(details[0], details[1])
    elif event in ("os.exec", "os.posix_spawn"):
        check_command(details[0], details[1])
    elif event == "os.system":
        check_command(details[0])


def refuse(*names):
    if not _refused:
        sys.addaudithook(_on_start)
        folder = _script().parent
        os.environ["FERN_TEST_REFUSED"] = str(folder / "refused.calls")
        os.environ["PATH"] = "%s:%s" % (folder / "refused", os.environ.get("PATH", "/usr/bin:/bin"))
    _refused.update(names)
    add_refusals(StandIns(_script().parent / "refused"))


def add_refusals(standins):
    """For a folder that comes first in a PATH of its own."""
    for name in _refused:
        standins.add(name, REFUSAL)


class RefuseCommands:
    def __init__(self, *names):
        refuse(*names)

    def __getattr__(self, name):
        value = getattr(subprocess, name)
        if name not in ("run", "Popen", "call", "check_call", "check_output", "getoutput", "getstatusoutput"):
            return value

        def checked(*args, **kwargs):
            check_command(args, kwargs.get("args"), kwargs.get("executable"))
            return value(*args, **kwargs)
        return checked


def wait_for(done, timeout=60):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        if done():
            return True
        time.sleep(0.02)
    return False


def within(limit, attempt, tries=5):
    quickest = None
    for _ in range(tries):
        started = time.monotonic()
        result = attempt()
        took = time.monotonic() - started
        if quickest is None or took < quickest[0]:
            quickest = took, result
        if took < limit:
            break
    return quickest


class Skip(Exception):
    pass


_tests = {}


def _run(name):
    started = time.monotonic()
    try:
        _tests[name]()
        outcome = ""
    except Skip as reason:
        outcome = "SKIP %s: %s" % (name, reason)
    except Exception:
        outcome = "FAIL %s\n%s" % (name, traceback.format_exc())
    return name, outcome, time.monotonic() - started


def run_tests(names, workers=1):
    """names: the module's globals(). workers: tests side by side, each in a process of its own.
    FERN_TEST_ONLY=text runs only the tests with that text in their name, and says how many it left
    out; the runner takes it out of the environment. Returns the exit status."""
    if not __debug__:
        print("FAIL Python runs without assert lines (-O or PYTHONOPTIMIZE), so nothing would be checked")
        return 1
    chosen = os.environ.get("FERN_TEST_ONLY", "")
    left_out = sum(name.startswith("test_") and callable(value) and chosen not in name for name, value in names.items())
    _tests.update((name, value) for name, value in sorted(names.items())
                  if name.startswith("test_") and callable(value) and chosen in name)
    failed = ran = 0
    if workers > 1:
        _script()  # here, so that this process removes it
        pool = concurrent.futures.ProcessPoolExecutor(workers, multiprocessing.get_context("fork"))
        results = pool.map(_run, _tests)
    else:
        results = map(_run, _tests)
    for name, outcome, seconds in results:
        print(outcome or "ok %s (%.1f s)" % (name, seconds), flush=True)
        failed += outcome.startswith("FAIL")
        ran += not outcome.startswith("SKIP")
    refused = Path(os.environ.get("FERN_TEST_REFUSED", os.devnull))
    if refused.is_file():
        failed += 1
        print("FAIL a script asked for a command that a host test must not run\n" + refused.read_text(), flush=True)
    if left_out:
        print("SKIP %d tests of this file: FERN_TEST_ONLY=%s" % (left_out, chosen), flush=True)
    print("%d checks, %d failures" % (ran, failed), flush=True)
    return 1 if failed or not ran else 0
