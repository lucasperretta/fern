#!/usr/bin/env python3
# run-host:
# covers: tests/run_host.py tests/run-host.sh tests/setup-host.sh
# covers: tests/support/trace.lua tests/support/trace/sitecustomize.py
# tier: tools
# limit: 900
"""Checks the host test runner, tests/run_host.py, against small made-up trees.

Each tree is a temporary folder with its own copy of the runner, a few tiny tests, a stand-in for
stock KOReader and, where the selection matters, its own Git history.
"""
import contextlib
import functools
import io
import json
import os
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import types
import unittest
from pathlib import Path
from unittest import mock

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.dont_write_bytecode = True
import run_host  # noqa: E402

LUAJIT = run_host.pinned_input("LUAJIT")
OK = 'echo "3 checks, 0 failures"\n'
PLUGIN = "forks/audiobook.koplugin"


class Tree:
    """A made-up repo. Its folders: repo/, stock/, cache/, tmp/ (the runner's TMPDIR), shared/."""

    def __init__(self, case):
        self.top = Path(os.path.realpath(tempfile.mkdtemp(prefix="run-host-test.")))
        case.addCleanup(shutil.rmtree, str(self.top), True)
        self.repo = self.top / "repo"
        for name in ("cache", "tmp", "shared", "home"):
            (self.top / name).mkdir()
        self.file("frontend/ui/widget/titlebar.lua", "", self.top / "stock")
        source = (HERE / "run_host.py").read_text()
        self.file("tests/run_host.py", source.replace("SLOW_EVERYDAY = 2.0", "SLOW_EVERYDAY = 0.5"))
        for name in ("tests/support/trace.lua", "tests/support/trace/sitecustomize.py"):
            self.file(name, (HERE.parent / name).read_text())
        self.env = {k: v for k, v in os.environ.items() if not k.startswith(("GIT_", "FERN_", "AUDIOBOOK_"))}
        self.env.update(LUAJIT=LUAJIT, KOREADER_STOCK=str(self.top / "stock"), TMPDIR=str(self.top / "tmp"),
                        FERN_TEST_CACHE=str(self.top / "cache"), SHARED=str(self.top / "shared"),
                        HOME=str(self.top / "home"), GIT_CONFIG_NOSYSTEM="1")

    def file(self, name, text, base=None):
        path = (base or self.repo) / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(text.encode("utf-8", "surrogateescape"))
        return path

    def test(self, name, body=OK, args="", covers="patches/a.lua", **more):
        """A test file with its header; covers=None leaves that line out."""
        mark = "--" if name.endswith(".lua") else "#"
        lines = [("run-host", args), ("covers", covers)] + sorted(more.items())
        header = "".join("%s %s: %s\n" % (mark, key.replace("_", "-"), value) for key, value in lines
                         if value is not None)
        return self.file(name, header + body)

    def git(self, *args, at=None):
        return subprocess.run(["git", "-C", str(at or self.repo), "-c", "user.name=Test", "-c", "user.email=t@example.org",
                               *args], env=self.env, check=True, stdout=subprocess.PIPE, universal_newlines=True).stdout

    def commit(self, at=None):
        at = at or self.repo
        if not (at / ".git").exists():
            self.git("init", "-q", at=at)
            self.git("checkout", "-q", "-b", "start", at=at)
        self.git("add", "-A", at=at)
        self.git("commit", "-q", "--allow-empty", "-m", "step", at=at)

    def command(self, *args):
        return [sys.executable, "-B", str(self.repo / "tests/run_host.py"), *args]

    def run(self, *args, **env):
        done = subprocess.run(self.command(*args), env=dict(self.env, **env), stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True, timeout=600)
        self.output, self.status = done.stdout, done.returncode
        return done.stdout

    def results(self, *args, **env):
        """The run's JSON summary, its tests by the label of each run."""
        file = self.top / "summary.json"
        if file.exists():
            file.unlink()
        self.run("--summary", str(file), *args, **env)
        assert file.exists(), self.output
        self.summary = json.loads(file.read_text())
        return {row["run"]: row for row in self.summary["tests"]}

    def listed(self, *args):
        """The names of the tests a run would pick."""
        self.run("--list", *args)
        assert self.status == 0, self.output
        return sorted(line.split()[0] for line in self.output.splitlines()
                      if re.match(r"\S+ +(%s) " % "|".join(run_host.TIERS), line))


def alive(pid):
    """Whether a process runs. One that has ended but that nobody collected (Z) does not."""
    state = subprocess.run(["ps", "-o", "stat=", "-p", str(pid)], stdout=subprocess.PIPE, universal_newlines=True).stdout
    return bool(state.strip()) and not state.strip().startswith("Z")


def wait_until(condition, seconds=300):
    """The time is only there to end a run that hangs; a busy computer may need a good part of it."""
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if condition():
            return True
        time.sleep(0.02)
    return bool(condition())


def bare_runner():
    """A runner to call execute() on, without a suite."""
    runner = run_host.Runner.__new__(run_host.Runner)
    runner.lock, runner.running, runner.stopping, runner.workers = threading.Lock(), set(), False, []
    runner.processes = run_host.Processes()
    return runner


def wait_for(name, then=""):
    """Shell: wait until a file of this name is in the shared folder. The count only ends a wait
    for something that never comes."""
    return ('n=0; until ls "$SHARED"/%s >/dev/null 2>&1; do n=$((n + 1)); [ $n -lt ${TRIES:-9000} ] || exit 9; '
            'sleep 0.02; done\n' % name) + then


class RunHost(unittest.TestCase):
    maxDiff = None

    def tree(self):
        tree = Tree(self)
        tree.file("patches/a.lua", "return 1\n")
        return tree

    # 1 and 2: what counts as passed

    def test_a_pass_needs_exit_0_and_a_result_line_with_checks(self):
        tree = self.tree()
        unit = "import unittest\nclass T(unittest.TestCase):\n%s\nprint('printed first')\nunittest.main()\n"
        case = "    def test_%d(self): %s\n"
        wanted = {
            "pass": (OK, "PASS", "", 3),
            "one": ('echo "1 check, 0 failures"\n', "PASS", "", 1),
            "fail": ('echo "FAIL x.sh:3: colour"; echo "3 checks, 1 failures"; exit 1\n', "FAIL", "exit 1", 3),
            "fail-exit-0": ('echo "3 checks, 1 failures"\n', "FAIL", "1 failures, but exit 0", 3),
            "silent-exit-1": ("exit 1\n", "FAIL", "exit 1", None),
            "signal": ("kill -9 $$\n", "FAIL", "killed by signal 9", None),
            "limit": ('trap "" TERM\n' + OK + "sleep 600\n", "FAIL", "stopped after 1 s", 3),
            "silent": ("exit 0\n", "FAIL", "no checks", 0),
            "zero": ('echo "0 checks, 0 failures"\n', "FAIL", "no checks", 0),
            "words": ('echo "3 checks passed"\n', "FAIL", "not a right result line: 3 checks passed", None),
            "no-result": ('echo "all fine"\n', "FAIL", "ended before its result", None),
            "early": ('echo "case one"; exit 0\n' + OK, "FAIL", "ended before its result", None),
            "not-last": (OK + 'echo "and one more"\n', "FAIL", "ended before its result", None),
            "unit": (unit % (case % (1, "pass") + case % (2, "pass")), "PASS", "", 2),
            "unit-fails": (unit % (case % (1, "self.fail()")), "FAIL", "exit 1", 1),
            "unit-all-skipped": (unit % (case % (1, "self.skipTest('no wire')")), "FAIL",
                                 "no checks, every case skipped", 0),
            "unit-skip-told": ((unit % (case % (1, "self.skipTest('no wire')"))).replace("main()", "main(verbosity=2)"),
                               "FAIL", "no checks, every case skipped: no wire", 0),
            "unit-expected": (unit.replace("main()", "main(verbosity=2)") % ("    @unittest.expectedFailure\n" + case % (1, "self.fail()") + case % (2, "pass")
                                      + case % (3, "self.skipTest('x')")), "PASS", "", 2),
            "unit-untold": (unit % (case % (1, "pass") + case % (2, "self.skipTest('x')")), "FAIL",
                            "unittest skip count is 1 but reasons account for 0", 1),
            "bad-then-good": ('echo "3 checks, 1 failures"\n' + OK, "FAIL", "1 failures, but exit 0", 3),
            "unit-odd": ("print('Ran 1 test in 0.1s\\n\\nOK (skipped=2)')\n", "FAIL",
                         "a unittest summary that skips more than it ran", 0),
            "unit-exit-0": ("print('Ran 1 test in 0.1s\\n\\nFAILED (failures=1)')\n", "FAIL",
                            "a failed unittest run, but exit 0", 1),
            "unit-apart": ("print('Ran 2 tests in 0.1s\\nand more\\nOK')\n", "FAIL", "a unittest run without its verdict", None),
        }
        for name, (body, _, _, _) in wanted.items():
            tree.test("tests/%s.%s" % (name, "py" if name.startswith("unit") else "sh"), body,
                      **({"limit": 1} if name == "limit" else {}))
        rows = tree.results("--jobs", "8")
        got = {name: (row["status"], row["reason"], row["checks"]) for name, row in rows.items()}
        # On a busy computer the limit may pass before the test printed its result.
        self.assertIn(rows["limit"]["checks"], (3, None))
        got["limit"] = got["limit"][:2] + (3,)
        self.assertEqual(got, {name: row[1:] for name, row in wanted.items()})
        self.assertEqual(tree.status, 1)
        self.assertRegex(tree.output, r"(?m)^FAIL  fail {40} exit 1, \d\.\ds, log .+/\d+-fail\.log\n"
                                      r"      FAIL x\.sh:3: colour\n      command: bash tests/fail\.sh$")
        log = re.search(r"log (.+-fail\.log)", tree.output)[1]
        self.assertIn("1 failures", Path(log).read_text())
        self.assertIn("Run them again: python3 tests/run_host.py --only ", tree.output)

    def test_a_line_that_starts_like_a_result_has_to_be_one(self):
        wrong = ("4 checks, x failures", "4 checks 0 failures", "4 checks", "4checks, 0 failures", "x checks, 0 failures",
                 "4 checks, 0 failures.", "4 Checks, 0 failures", "Ran 3 tests", "Ran 3 tests in 0.05s", "Ran x tests in 0.1s",
                 "Ran 3 tests in 0.05s\nOK (failures=1)", "Ran 3 tests in 0.05s\nOK (errors=1, skipped=1)",
                 "Ran 3 tests in 0.05s\nOK (unexpected successes=1)", "Ran 3 tests in 0.05s\nOK (all good)",
                 "Ran 3 tests in 0.05s\nOKAY", "Ran 3 tests in 0.05s\nNO TESTS RAN", "Ran 3 tests\nOK",
                 "  4 checks, 0 failures", "\t4 checks, 1 failures", " Ran 3 tests in 0.05s\n OK", "Ran 3 tests in 0.05s\n  OK (skipped=1)",
                 # A wrong line before the last one, which is right.
                 "  4 checks, 1 failures\n4 checks, 0 failures", "\tRan 3 tests in 0.05s\n\tFAILED (failures=1)\n4 checks, 0 failures")
        right = ("4 checks, 0 failures", "Ran 3 tests in 0.05s\n\nOK", "Ran 3 tests in 0.05s\nOK (skipped=1)",
                 "Ran 4 tests in 1.5s\nOK (skipped=1, expected failures=1)", "Ran 1 test in 0.000s\nOK (expected failures=1)")
        for text in wrong:
            with self.subTest(text):
                self.assertFalse(run_host.judge(text + "\n", "", 0, 0)[0])
        for text in right:
            with self.subTest(text):
                self.assertTrue(run_host.judge("words\n" + text + "\n", "", 0, 0)[0])

    def test_a_test_that_cannot_start_fails(self):
        tree = self.tree()
        tree.test("tests/first.sh", 'rm tests/second.sh\n' + OK)
        tree.test("tests/second.sh")
        tree.test("tests/third.py", "print('1 check, 0 failures')\n")
        rows = tree.results("--jobs", "1", PYTHON="no-such-python")
        self.assertEqual({n: (r["status"], r["reason"]) for n, r in rows.items()},
                         {"first": ("PASS", ""), "second": ("FAIL", "exit 127"), "third": ("FAIL", "exit 127")})
        self.assertIn("could not start no-such-python", tree.output)

    def test_two_tests_never_share_a_log_or_a_result(self):
        tree = self.tree()
        # One prints the result; the others wait for that, then end without one of their own.
        wait = wait_for("printed") + 'echo >"$SHARED/seen-$$"\n'
        tree.test("tests/a/b.sh", OK + 'touch "$SHARED/printed"\n' + wait_for("seen-*"))
        tree.test("tests/a_b.sh", wait)
        tree.test("tests/a b.sh", wait)
        rows = tree.results("--jobs", "3")
        self.assertEqual({n: r["status"] for n, r in rows.items()}, {"a/b": "PASS", "a_b": "FAIL", "a b": "FAIL"})
        self.assertEqual(len(set(re.findall(r"log (.+)", tree.output))), 2, tree.output)
        # The command to run them again can be pasted.
        words = shlex.split(re.search(r"Run them again: python3 (.*)", tree.output)[1])
        self.assertEqual((words[:2], sorted(words[2:])), (["tests/run_host.py", "--only"], ["a b", "a_b"]))
        self.assertIn("\n      command: bash 'tests/a b.sh'\n", tree.output)

    def test_a_child_that_outlives_its_test_cannot_supply_the_result(self):
        tree = self.tree()
        late = """import os, sys, time
parent, (reader, writer), (ready, told) = os.getpid(), os.pipe(), os.pipe()
if os.fork() == 0:
    os.close(writer)
    if MODE == "group":
        os.setsid()
        open(os.environ["SHARED"] + "/group", "w").write(str(os.getpid()))
    os.write(told, b"x")
    if MODE == "closed":
        os.read(reader, 1)
    while os.getppid() == parent:
        pass
    try:
        os.write(1, b"3 checks, 0 failures\\n")
    except OSError:         # nobody reads any more
        pass
    time.sleep(0 if MODE in ("spins", "closed") else 600)
    os._exit(0)
os.read(ready, 1)           # the child is there
os._exit(0)
"""
        for mode in ("spins", "closed", "stays"):
            tree.test("tests/%s.py" % mode, late.replace("MODE", repr(mode)))
        rows = tree.results("--jobs", "4", "--repeat", "8")
        self.assertEqual({r["status"] for r in rows.values()}, {"FAIL"}, tree.output)
        # Nor does one with a group of its own, which the runner cannot end, hold up the run.
        tree.test("tests/group.py", late.replace("MODE", "'group'"))
        row = tree.results("--only", "group")["group"]
        child = int((tree.top / "shared/group").read_text())
        self.addCleanup(lambda: alive(child) and os.kill(child, signal.SIGKILL))
        self.assertEqual(row["status"], "FAIL", tree.output)
        # Much output, and the result at its very end.
        tree.test("tests/loud.sh", 'head -c 3000000 /dev/zero | tr "\\0" "\\n"\n' + OK)
        self.assertEqual(tree.results("--only", "loud")["loud"]["checks"], 3)

    def test_the_order_of_events_tells_whose_output_it_is(self):
        # The runner is held up where a child can still print: before it reads what came with the
        # test's end, and before it ends what is left of the group. The same on every system.
        top, runner, shared = self.tree().top, bare_runner(), None
        real = {name: getattr(run_host.Output, name) for name in ("until_the_end", "copy", "what_came_with_the_end")}
        for name, function in real.items():
            self.addCleanup(setattr, run_host.Output, name, function)
        good, bad = "3 checks, 0 failures", "7 checks, 1 failures"

        def run(own, child="", dies=False, read_in_time=False, at_the_signal=False):
            """The verdict on a test that prints own, while its child prints something after the end."""
            nonlocal shared
            shared = Path(tempfile.mkdtemp(dir=str(top)))
            script = ""
            if child is not None:
                script = '(%s[ -z "%s" ] || echo "%s"; %s) & echo $! >"$SHARED/child"\n' % (
                    wait_for("go"), child, child, "exit 0" if dies else 'touch "$SHARED/said"; exec sleep 600')
            script += '[ -z "%s" ] || echo "%s"\n' % (own, own) + (wait_for("read") if read_in_time else "")

            def let_the_child_print():
                (shared / "go").touch()
                if child is not None and dies:
                    pid = int((shared / "child").read_text())
                    self.assertTrue(wait_until(lambda: not alive(pid)))
                elif child is not None:
                    self.assertTrue(wait_until((shared / "said").exists))

            def until_the_end(output, *args):
                if not read_in_time:        # the runner sleeps through it all
                    self.assertTrue(wait_until(lambda: not output.processes.runs(output.pid)))
                real["until_the_end"](output, *args)

            def copy(output):
                copied = real["copy"](output)
                if copied and read_in_time:
                    (shared / "read").touch()
                return copied

            def what_came_with_the_end(output):
                if not at_the_signal:
                    let_the_child_print()
                real["what_came_with_the_end"](output)
                if at_the_signal:
                    let_the_child_print()
            run_host.Output.until_the_end, run_host.Output.copy = until_the_end, copy
            run_host.Output.what_came_with_the_end = what_came_with_the_end
            done = runner.execute(["bash", "-c", script], dict(os.environ, SHARED=str(shared)), top / "log", 600)
            return run_host.judge(done.output, done.doubtful, done.status, 0)
        unclear = (False, run_host.CANNOT_TELL, None)
        for wanted, args in (
                # A child cannot supply a result: neither one that stays nor one that has come and gone.
                (unclear, dict(own="", child=good)),
                (unclear, dict(own="", child=good, dies=True)),
                (unclear, dict(own="words", child=good)),
                # Nor can it take one away that was there in time.
                ((True, "", 3), dict(own=good, child="late words", read_in_time=True)),
                ((True, "", 3), dict(own=good, child="late words", read_in_time=True, dies=True)),
                ((True, "", 3), dict(own=good, child="9 checks, 0 failures", read_in_time=True)),
                ((True, "", 3), dict(own=good, child=bad, read_in_time=True, at_the_signal=True)),
                # A bad result may be the test's own.
                (unclear, dict(own=good, child=bad, read_in_time=True)),
                # A result that came with the end counts when no other process can have printed it.
                ((True, "", 3), dict(own=good, child=None)),
                (unclear, dict(own=good)),
                ((False, "7 failures, but exit 0", 7), dict(own="7 checks, 7 failures", child=None)),
                ((False, "ended before its result", None), dict(own="words", child="more words"))):
            with self.subTest(**args):
                self.assertEqual(run(**args), wanted, (top / "log").read_text())
        # What came later is in the log, under its own heading.
        run(good, "late words", read_in_time=True, at_the_signal=True)
        self.assertEqual((top / "log").read_text(), good + "\n" + run_host.LATE_HEADING + "late words\n")
        run(good, None)
        self.assertEqual((top / "log").read_text(), good + "\n")

    def test_an_orphan_that_ended_is_gone_while_the_test_runs(self):
        # On Linux an orphan becomes the runner's child, so it is there until the runner collects it.
        top = self.tree().top
        script = """( sleep 0.1 >/dev/null 2>&1 & echo $! >"$SHARED/orphan" )
until ! kill -0 "$(cat "$SHARED/orphan")" 2>/dev/null; do sleep 0.02; done
""" + OK
        done = bare_runner().execute(["bash", "-c", script], dict(os.environ, SHARED=str(top / "shared")), top / "log", 60)
        self.assertEqual(run_host.judge(done.output, done.doubtful, done.status, 0), (True, "", 3), done.output)

    def test_every_sign_of_another_writer_makes_the_last_lines_doubtful(self):
        # One sign often hides that another is not looked at, so here each stands alone.
        first, last = "words\n3 checks, 0 failures", "\nmore\n"
        whole, doubtful = (first + last, ""), ("words\n", "3 checks, 0 failures" + last)
        # collected: whether orphans were collected in the look before the test's end, and in the one with it.
        none = (False, False)
        for closes, others, collected, wanted in (
                (True, [False], none, whole), (False, [False], none, doubtful), (True, [True], none, doubtful),
                (True, [True, False], none, doubtful), (True, [False, True], none, doubtful),
                (True, [False], (True, False), whole), (True, [False], (False, True), doubtful)):
            with self.subTest(closes=closes, others=others, collected=collected), tempfile.TemporaryFile() as log:
                reader, writer = os.pipe()
                answers, ends, orphans = list(others), iter((True, False)), iter(collected)

                def runs(_):
                    if next(ends):
                        return True         # what is there by now is the test's for certain
                    os.write(writer, last.encode())
                    if closes:
                        os.close(writer)
                    return False
                system = types.SimpleNamespace(
                    runs=runs, collect_orphans=lambda _: next(orphans),
                    others=lambda *_: answers.pop(0) if len(answers) > 1 else answers[0])
                os.write(writer, first.encode())
                output = run_host.Output(reader, log, 0, system)
                output.until_the_end(time.monotonic() + 600, None)
                output.what_came_with_the_end()
                log.seek(0)
                self.assertEqual(output.split(log.read()), wanted)
                for end in [reader] + [writer] * (not closes):
                    os.close(end)

    def test_what_linux_and_macos_tell_about_processes(self):
        # Made-up answers of both systems, so that each one's rules are checked on the other too.
        processes = run_host.Processes.__new__(run_host.Processes)
        processes.linux = True
        listed = {5: "S 1 5 5 0 -1 1077936384", 6: "R 1 5 5 0 -1 4194308", 7: "Z 1 5 5 0 -1 4194304",
                  8: "S 1 8 8 0 -1 4194304", 9: "X 1 9 9 0 -1 0"}

        def opened(name, mode):
            pid = int(name.split("/")[2])
            if pid not in listed:
                raise FileNotFoundError(name)
            return io.BytesIO(("%d (a) R 1 (b)) %s 0 0" % (pid, listed[pid])).encode())
        with mock.patch.object(run_host, "open", opened, create=True), \
                mock.patch.object(os, "listdir", lambda _: ["self", "stat"] + [str(pid) for pid in listed]):
            self.assertEqual([pid for pid in range(4, 10) if processes.runs(pid)], [5, 8])
            # One that has ended but is not collected may have printed something.
            self.assertTrue(processes.others(5, None))
            del listed[6]
            self.assertTrue(processes.others(5, None))
            del listed[7]
            self.assertFalse(processes.others(5, None))
            self.assertFalse(processes.others(8, None))

        # Orphans are collected as they end, up to the group's first process, which stays.
        # Without an ended one, waitid says None while others run and raises when there are none.
        for before, runs_on, left, wanted in (([6, 7], True, [], True), ([6, 7], False, [], True), ([], True, [], False),
                                              ([], False, [], False), ([6, 5, 7], True, [5, 7], True), ([5], True, [5], False)):
            ended = list(before)

            def waitid(kind, group, options):
                self.assertEqual((kind, group, options), ("group", 5, 1 | 2 | 4))
                if not ended and not runs_on:
                    raise ChildProcessError
                return types.SimpleNamespace(si_pid=ended[0]) if ended else None
            with self.subTest(ended=before), mock.patch.multiple(
                    os, create=True, P_PGID="group", WEXITED=1, WNOHANG=2, WNOWAIT=4, waitid=waitid,
                    waitpid=lambda pid, _: self.assertEqual(ended.pop(0), pid)):
                self.assertEqual((processes.collect_orphans(5), ended), (wanted, left))

        processes.linux, flags = False, {5: 0x4000, 6: 0x4004, 7: 0x10}       # 6 has begun to end

        def proc_pidinfo(pid, _, __, info, size):
            info[0] = flags.get(pid, 0)
            return size if pid in flags else 0

        def proc_listpids(_, __, found, ___):
            found[:len(group)] = group
            return 4 * len(group)
        processes.system = types.SimpleNamespace(proc_pidinfo=proc_pidinfo, proc_listpids=proc_listpids)
        self.assertEqual([pid for pid in range(4, 9) if processes.runs(pid)], [5, 7])
        with tempfile.TemporaryFile() as pipe:
            written = os.fstat(pipe.fileno()).st_mtime_ns
            for group, ended, wanted in (([5, 7], written, True), ([5], written, False), ([5, 6, 8], written, False),
                                         ([], written - 40000, False), ([], written - 60000, True), ([], None, False)):
                processes.time_of_end = lambda _: ended
                self.assertEqual(processes.others(5, pipe.fileno()), wanted, (group, ended and written - ended))

    def test_a_result_line_counts_only_at_the_end(self):
        tree = self.tree()
        tree.test("tests/silent.sh", "exit 0\n")
        for name, text in (("bad", "2 checks, 1 failures"), ("none", "0 checks, 0 failures"), ("good", "2 checks, 0 failures"),
                           ("unit", "Ran 0 tests in 0.0s"), ("words", "OK, everything holds")):
            tree.test("tests/%s-then-text.sh" % name, 'echo "%s"; echo "and more"\n' % text)
        tree.test("tests/worker.sh", '(sleep 0.3) &\necho "all fine"\n')
        rows = tree.results("--jobs", "8")
        self.assertEqual({r["status"] for r in rows.values()}, {"FAIL"}, tree.output)
        self.assertEqual({n: rows[n]["reason"] for n in ("silent", "good-then-text", "words-then-text")},
                         {"silent": "no checks", "good-then-text": "ended before its result",
                          "words-then-text": "ended before its result"})

    def test_a_test_without_a_needed_header_line_stops_the_run(self):
        tree = self.tree()
        tree.test("tests/good.sh")
        for text, wanted in (("echo no header at all\n", "line 1: no run-host: line"),
                             ("# covers: patches/a.lua\n" + OK, "line 1: no run-host: line"),
                             ("# run-host:\n" + OK, "line 1: no covers: line"),
                             ("# covers: patches/a.lua\n# run_host: {repo}\n" + OK,
                              "line 2: unknown header key run_host: (run-host:?)")):
            tree.file("tests/bare.sh", text)
            tree.run()
            self.assertEqual(tree.status, 2, tree.output)
            self.assertIn("tests/bare.sh: " + wanted, tree.output)
            self.assertNotIn("PASS", tree.output)

    # 3: headers

    def test_headers(self):
        tree = self.tree()
        tree.test("tests/args.sh", 'echo "$#"\n' + OK)
        tree.test("tests/values.sh", '[ "$1" = "$PWD" ] && [ "$2" = "$PWD/patches/a.lua" ] && [ -f "$3/frontend/ui/widget/'
                  'titlebar.lua" ] && [ -d "$4" ] && [ -z "$(ls "$4")" ] && [ ! -e "$5" ] && [ -d "${5%/*}" ] || exit 1\n'
                  'case $4 in "$TMPDIR"*) exit 2 ;; esac; read line && exit 3\n' + OK,
                  args="{repo} {patches}/a.lua {stock} {tmp} {newtmp}")
        tree.file("tests/helper.sh", "# run-host: none\nexit 1\n")
        tree.file("tests/run-host.sh", "exit 1\n")         # the command itself needs no header
        tree.test("nickelmenu/usb/test-control.sh")
        tree.file("tools/program.py", "raise SystemExit(1)\n")
        # Other ways to write a right header, and prose that only looks like one.
        header = "# run-host:\n# covers: patches/a.lua\n# limit: 7\n"
        tree.file("tests/tabs.sh", header.replace(" ", "\t") + OK)
        tree.file("tests/crlf.py", "#!/usr/bin/env python3\r\n# -*- coding: utf-8 -*-\r\n" + header.replace("\n", "\r\n")
                  + "print('3 checks, 0 failures')\r\n")
        tree.file("tests/prose.sh", "#!/bin/sh\n# What it does. Covers: all.\n" + header + "# Usage: prose.sh\n#\n"
                  "# Covers: what happens after a nap\n# object:method() and std::string\n# Checks:\n"
                   "#   set: a value\n# running: the others\n# https://example.org\n\n# label: x\n" + OK)
        rows = tree.results("--verbose")
        self.assertEqual({n: r["status"] for n, r in rows.items()},
                         dict.fromkeys(("args", "values", "nickelmenu/usb/test-control", "tabs", "crlf", "prose"),
                                       "PASS"), tree.output)
        self.assertIn("\n      0\n", tree.output)

        # Each wrong header, all found by one run.
        for name in ("tabs.sh", "crlf.py", "prose.sh"):
            (tree.repo / "tests" / name).unlink()
        good, use = "# run-host:\n# covers: patches/a.lua\n", "-- run-host:\n-- covers: patches/a.lua\n"
        wrong = (
            ("tests/bare.sh", "echo no header\n", "line 1: no run-host: line"),
            ("tests/area/bare.py", "print(1)\n", "line 1: no run-host: line"),
            ("tools/bare-test.py", "print(1)\n", "line 1: no run-host: line"),
            ("tests/no-arguments.sh", "# covers: patches/a.lua\n", "line 1: no run-host: line"),
            ("tests/no-covers.sh", "# run-host:\n", "line 1: no covers: line"),
            ("tests/key.sh", good + "# teir: tools\n", "line 3: unknown header key teir:"),
            ("tests/cover.sh", good + "# cover: patches/a.lua\n", "line 3: unknown header key cover: (covers:?)"),
            ("tests/before.sh", "# need: ffmpeg\n" + good, "line 1: unknown header key need: (needs:?)"),
            ("tests/space.sh", good + "# tier : tools\n", 'line 3: tier : is not written as "# tier: value"'),
            ("tests/capital.sh", good + "# Tier: tools\n", "line 3: unknown header key Tier: (tier:?)"),
            ("tests/other.sh", good + "# speed: high\n", "line 3: unknown header key speed:"),
            ("tests/blank.sh", good + "\n# rounds : checkout\n# scan: patches/**\n", "line 5: unknown header key scan: (scans:?)"),
            ("tests/above.sh", "# Covers: patches/a.lua\n" + good, "line 1: unknown header key Covers: (covers:?)"),
            ("tests/tight.sh", good + "# speed:fast\n", "line 3: unknown header key speed:"),
            ("tests/before-all.sh", "# speed:fast\n" + good, "line 1: unknown header key speed:"),
            ("tests/two-spaces.sh", good + "#  tier: tools\n", 'line 3: tier: is not written as "# tier: value"'),
            ("tests/no-space.sh", good + "# tier:tools\n", 'line 3: tier: is not written as "# tier: value"'),
            ("tests/close.sh", good + "#tier: tools\n", 'line 3: tier: is not written as "# tier: value"'),
            ("tests/lua.lua", use + "--  tier: tools\n", 'line 3: tier: is not written as "-- tier: value"'),
            ("tests/below-prose.sh", good + "# Words.\n#  tier: tools\n", 'line 4: tier: is not written as "# tier: value"'),
            ("tests/capital-below.sh", good + "# Words.\n# Tier: tools\n", "line 4: unknown header key Tier: (tier:?)"),
            ("tests/spaces-apart.sh", good + "\n#  tier: tools\n", "line 4: tier: stands apart from the header"),
            ("tests/tight-apart.sh", good + "\n# tier:tools\n", "line 4: tier: stands apart from the header"),
            ("tests/order-mark.sh", "\ufeff" + good, "line 1: starts with a byte order mark"),
            ("tests/order-mark.py", "\ufeff" + good, "line 1: starts with a byte order mark"),
            ("tests/square.sh", good + "# limit: \u00b2\n", "line 3: limit: \u00b2 is not a number of seconds"),
            ("tests/no-limit.sh", good + "# limit: 0\n", "line 3: limit: 0 is not a number of seconds"),
            ("tests/late.sh", "echo code\n" + good, "line 2: run-host: stands apart from the header"),
            ("tests/after-blank.sh", "\n" + good, "line 2: run-host: stands apart from the header"),
            ("tests/again.sh", good + "echo code\n# run-host: {repo}\n", "line 4: run-host: stands apart from the header"),
            ("tests/latin.sh", good + "# \udce9t\udce9\n", "line 3: is not UTF-8 text"),
            ("tests/fork.sh", good + "# covers: forks/crengin/a.c\n", "line 3: covers: forks/crengin/a.c matches no file"),
            ("tests/apart.sh", good + "\n# tier: tools\n", "line 4: tier: stands apart from the header"),
            ("tests/twice.sh", good + "# limit: 3\n# limit: 4\n", "line 4: a second limit: line"),
            ("tests/tier.sh", good + "# tier: slow\n", "line 3: unknown tier slow"),
            ("tests/alone.sh", good + "# alone:\n", "line 3: empty alone: line"),
            ("tests/limit.sh", good + "# limit: long\n", "line 3: limit: long is not a number of seconds"),
            ("tests/rounds.sh", good + "# rounds: checkout\n", "line 3: rounds: is for the plugin's tests"),
            ("tests/word.sh", "# run-host: {rep}\n# covers: patches/a.lua\n", "line 1: unknown placeholder {rep}"),
            ("tests/gone.sh", good + "# covers: patches/gone.lua\n", "line 3: covers: patches/gone.lua matches no file"),
            ("tests/none.sh", good + "# covers: patches/z*.lua\n", "line 3: covers: patches/z*.lua matches no file"),
            ("tests/scan.sh", good + "# scans: icons/**\n", "line 3: scans: icons/** matches no file"),
            ("tests/outside.sh", good + "# covers: ../a.lua\n", "line 3: covers: ../a.lua is not a path inside the repo"),
            ("tests/use.lua", use + "T.use(name)\n", "line 3: T.use() needs its name written out"),
            ("tests/sum.lua", use + '\nT.use("a" .. b)\n', "line 4: T.use() needs its name written out"),
            ("tests/patch.lua", use + 'T.patch("b")\n', 'line 3: T.patch("b") names no file'),
            ("tests/args.py", good, "another test is called args too"),
            ("tools/deep/nested-test.py", good, "line 1: a run-host: line where the runner looks for no test"),
            ("tests/a/b/far.sh", "# words\n" + good, "line 2: a run-host: line where the runner looks for no test"),
            ("tests/support/lost.sh", good, "line 1: a run-host: line where the runner looks for no test"),
            ("release/lost.py", good, "line 1: a run-host: line where the runner looks for no test"))
        for name, text, _ in wrong:
            tree.file(name, text)
        tree.run()
        self.assertEqual(tree.status, 2, tree.output)
        for name, _, message in wrong:
            self.assertRegex(tree.output, r"(?m)^  %s: %s" % (re.escape(name), re.escape(message)))
        self.assertNotIn("PASS", tree.output)
        for name, _, _ in wrong:
            (tree.repo / name).unlink()
        (tree.repo / "release").rmdir()
        # The public copy has no release/ folder; release/public/ is its root. A fork may be absent.
        tree.test("tests/public.sh", covers="release/build.py forks/crengine/a.c release/public/hooks/typo.py")
        tree.file("hooks/one.py", "")
        (tree.repo / "forks/crengine").mkdir(parents=True)
        tree.run("--list")
        self.assertEqual(re.findall(r"\S+ matches no file", tree.output), ["release/public/hooks/typo.py matches no file"])
        tree.test("tests/public.sh", covers="release/build.py forks/crengine/a.c release/public/hooks/one.py")
        self.assertEqual(tree.listed("--for", "hooks/one.py"), ["public"])
        tree.file("release/other.py", "")
        tree.run("--list")
        self.assertIn("covers: release/build.py matches no file", tree.output)
        self.assertNotIn("one.py matches", tree.output)
        tree.file("forks/crengine/b.c", "")
        tree.run("--list")
        self.assertIn("covers: forks/crengine/a.c matches no file", tree.output)
        tree.file("forks/crengine/a.c", "")
        tree.file("release/build.py", "")
        tree.file("release/public/hooks/one.py", "")
        self.assertEqual(tree.listed("--for", "release/public/hooks/one.py"), ["public"])
        (tree.repo / "tests/public.sh").unlink()

        path = tree.file("tests/bad.sh", "echo no header\n")
        rows = tree.results("--only", "args")       # someone else's unfinished file is only named
        self.assertEqual((list(rows), tree.status), (["args"], 0), tree.output)
        self.assertIn("warning: tests/bad.sh: line 1: no run-host: line", tree.output)
        tree.run("--only", "bad")
        self.assertEqual((tree.status, "tests/bad.sh: line 1: no run-host: line" in tree.output), (2, True), tree.output)

    def test_a_fault_of_the_runner_is_told_in_a_line(self):
        def broken(_):
            run_host.reading("tests/odd.sh")
            raise ValueError("what is this")
        self.addCleanup(setattr, run_host, "Suite", run_host.Suite)
        self.addCleanup(run_host.READING.clear)
        for number in run_host.STOPS:
            self.addCleanup(signal.signal, number, signal.getsignal(number))
        run_host.Suite = broken
        told, out = io.StringIO(), io.TextIOWrapper(io.BytesIO())
        with contextlib.redirect_stderr(told), contextlib.redirect_stdout(out):
            self.assertEqual(run_host.main(["--list"]), 2)
        self.assertRegex(told.getvalue(), r"^run-host: a fault of the runner itself, while it read tests/odd\.sh: "
                                          r"ValueError: what is this \(run-host-test\.py:\d+\)\n$")

    def test_a_link_counts_when_it_is_the_only_way_to_a_test(self):
        tree = self.tree()
        real = tree.test("tests/area/real.sh")
        tree.file(PLUGIN + "/mediaengine.lua", "")
        tree.test(PLUGIN + "/tests/kobo-one.sh")
        (tree.repo / "tests/alias.sh").symlink_to(real)
        (tree.repo / "tests/other").symlink_to(real.parent)
        (tree.repo / PLUGIN / "tests/kobo-two.sh").symlink_to("kobo-one.sh")
        os.link(str(real), str(tree.repo / "tests/area/same.sh"))
        # Two links to one file, and one to a folder, that nothing else leads to.
        away = tree.test("away/far.sh")
        for name in ("only.sh", "twice.sh"):
            (tree.repo / "tests" / name).symlink_to(away)
        tree.test("beside/inside.sh")
        (tree.repo / "tests/linked").symlink_to(tree.repo / "beside")
        self.assertEqual(tree.listed("--all"), ["area/real", "fork/kobo-one", "linked/inside", "only"])
        self.assertEqual(sorted(line.split(" ignored: ")[1].split()[0] for line in tree.output.splitlines()
                                if "ignored" in line),
                         [PLUGIN + "/tests/kobo-two.sh", "tests/alias.sh", "tests/area/same.sh", "tests/other", "tests/twice.sh"])
        rows = tree.results("--all")
        self.assertEqual({r["status"] for r in rows.values()}, {"PASS"}, tree.output)
        # In the plugin too, a test in a folder that nobody looks in is told.
        deep = tree.test(PLUGIN + "/tests/deep/nested.sh")
        tree.run("--list")
        self.assertEqual(tree.status, 2, tree.output)
        self.assertIn("\n  %s/tests/deep/nested.sh: line 1: a run-host: line where the runner looks" % PLUGIN, tree.output)
        deep.unlink()
        # A link to nothing may have been a test.
        for name in ("tests/gone.sh", "tests/gone", "tools/gone.py", PLUGIN + "/tests/gone.lua"):
            path = tree.repo / name
            path.parent.mkdir(exist_ok=True)
            path.symlink_to("no-such-file")
            for args in ([], ["--list"]):
                tree.run(*args)
                self.assertEqual(tree.status, 2, tree.output)
                self.assertIn("\n  %s is a link to no-such-file, which does not exist\n" % name, tree.output)
            tree.run("--only", "only")
            self.assertEqual((tree.status, "warning: %s is a link" % name in tree.output), (0, True), tree.output)
            path.unlink()

    # 4: the support library

    def library_tree(self):
        tree = self.tree()
        tree.file("patches/b.lua", "return 2\n")
        tree.file("tests/support/fern.lua", "function T.use(name) return dofile(name) end -- T.use(any)\n")
        tree.file("tests/support/panel.lua", 'local p = T.use("process")\n-- see support/unused.lua\n'
                  'error("call T.use(\\"it\\") first") print([[T.use(any)]])\n')
        tree.file("tests/support/process.lua", "exit(1)\n")
        tree.file("tests/support/fake.py", "raise SystemExit(1)\n")
        tree.file("tests/support/unused.lua", "exit(1)\n")
        tree.file(PLUGIN + "/mediaengine.lua", "")
        tree.file(PLUGIN + "/player.lua", "")
        tree.file(PLUGIN + "/tests/support/panel.lua", "-- the plugin's own\n")
        tree.test("tests/none.sh")
        tree.test("tests/one.lua", 'local T = dofile("support/fern.lua")\nlocal P = T.use("panel")\n')
        tree.test("tests/home/two.lua", "local T = dofile('../support/fern.lua')\nT.patch('b')\n")
        tree.test("tests/three.py", 'open("tests/support/fake.py")\n')
        tree.test(PLUGIN + "/tests/kobo-four.lua", 'T.use("panel") T.use("process")\n', covers=PLUGIN + "/player.lua")
        return tree

    def test_support_files_never_run_and_select_the_tests_that_use_them(self):
        tree = self.library_tree()
        self.assertEqual(tree.listed("--all"), ["fork/kobo-four", "home/two", "none", "one", "three"])
        for file, tests in (("tests/support/process.lua", ["fork/kobo-four", "one"]),
                            ("tests/support/panel.lua", ["one"]),
                            (PLUGIN + "/tests/support/panel.lua", ["fork/kobo-four"]),
                            ("tests/support/fern.lua", ["home/two", "one"]),
                            ("tests/support/fake.py", ["three"]),
                            ("patches/b.lua", ["home/two"])):
            with self.subTest(file):
                self.assertEqual(tree.listed("--for", file), tests)
        self.assertEqual(tree.listed("--for", "tests/support/unused.lua"), ["home/two", "none", "one", "three"])

    def test_a_path_to_a_support_file_is_taken_as_written(self):
        tree = self.tree()
        for name in ("support/real.py", "tests/support/real.py", "tests/area/support/real.py", "tests/area/support/own.py"):
            tree.file(name, "this is %s\n" % name)
        for name, path in (("full", '"tests/support/real.py"'), ("up", '"../support/real.py"'), ("bare", '"support/real.py"'),
                           ("own", '"tests/area/support/own.py"')):
            tree.test("tests/area/%s.py" % name, "open(%s)\n" % path, tier="tools")
        tree.test("tests/area/shell.sh", 'cat "$FERN_TESTS/support/real.py" "$HERE/support/own.py"\n', tier="tools")
        # A test starts in the repo root, so that is where a bare path leads; the others may be meant.
        tree.test("tests/area/bare.py", 'print(open("support/real.py").read() + "1 check, 0 failures")\n', tier="tools")
        self.assertIn("\n      this is support/real.py\n", tree.run("--only", "area/bare", "--verbose"))
        for file, tests in (("support/real.py", ["area/bare", "area/shell"]),
                            ("tests/support/real.py", ["area/bare", "area/full", "area/shell", "area/up"]),
                            ("tests/area/support/real.py", ["area/bare", "area/shell"]),
                            ("tests/area/support/own.py", ["area/own", "area/shell"])):
            with self.subTest(file):
                self.assertEqual(tree.listed("--for", file), tests)

    # 5: selection

    def selection_tree(self):
        tree = self.tree()
        for name in ("b", "tool", "free", "drawn", "moving"):
            tree.file("patches/%s.lua" % name, "return 1\n")
        tree.file("patches/icons/one.svg", "")
        tree.file("docs/notes.md", "")
        tree.file(".gitignore", "/forks/\n__pycache__/\n")
        tree.file(PLUGIN + "/mediaengine.lua", "")
        tree.test("tests/a.sh")
        tree.test("tests/b.sh", covers="patches/b.lua patches/mov*.lua")
        tree.test("tests/icons.sh", covers="patches/icons/**")
        tree.test("tests/tool.sh", covers="patches/tool.lua", tier="tools")
        tree.test("tests/render/draw.sh", covers="patches/drawn.lua", tier="render")
        tree.test("tests/reproductions/bug.sh", 'exit 1\n', tier="reproduction")
        tree.test(PLUGIN + "/tests/kobo-play.sh", covers=PLUGIN + "/mediaengine.lua")
        tree.commit()
        tree.commit(tree.repo / PLUGIN)
        return tree

    def test_selection_by_changed_files(self):
        tree = self.selection_tree()
        everyday = ["a", "b", "icons"]
        plugin = tree.repo / PLUGIN
        self.assertEqual(tree.listed(), everyday + ["render/draw"])
        self.assertIn("Not run: 1 tools, 1 read-along (none of their files changed", tree.output)
        self.assertIn("Not run: 1 reproduction of open bugs", tree.output)
        self.assertEqual(tree.listed("--all"), sorted(everyday + ["tool", "render/draw", "fork/kobo-play"]))
        self.assertEqual(tree.listed("--fork"), sorted(everyday + ["render/draw", "fork/kobo-play"]))
        self.assertEqual(tree.listed("--only", "reproductions/*", "a"), ["a", "reproductions/bug"])
        tree.run("--changed")
        self.assertEqual(tree.status, 0, tree.output)
        self.assertIn("Nothing to run: nothing changed", tree.output)
        tree.run("--only", "nothing")
        self.assertEqual(tree.status, 2, tree.output)

        def after(change, tests, *args, uncovered="", at=None):
            """What --changed picks after one change, which is then taken back."""
            change()
            with self.subTest(tests=tests, args=args):
                self.assertEqual(tree.listed("--changed", *args), tests)
                self.assertEqual(re.findall(r"(?m)^UNCOVERED (.*)$", tree.output), uncovered.split())
            for folder in (tree.repo, plugin):
                tree.git("reset", "-q", "--hard", "start", at=folder)
                tree.git("clean", "-q", "-fd", at=folder)

        def write(name):
            return lambda: tree.file(name, "return 3\n")
        after(write("patches/b.lua"), ["b"])
        after(write("patches/icons/new/two.svg"), ["icons"])
        after(write("patches/tool.lua"), ["tool"])
        after(write("patches/drawn.lua"), ["render/draw"])
        after(lambda: tree.test("tests/new.sh"), ["new"])
        after(lambda: (tree.repo / "patches/b.lua").unlink(), ["b"])
        after(lambda: tree.git("mv", "patches/moving.lua", "patches/free2.lua"), everyday, uncovered="patches/free2.lua")
        after(lambda: tree.git("mv", "tests/a.sh", "tests/area.sh"), ["area"])
        after(write(PLUGIN + "/mediaengine.lua"), ["fork/kobo-play"])
        after(write("docs/notes.md"), [])
        after(write("patches/free.lua"), everyday, uncovered="patches/free.lua")
        after(lambda: tree.file("tests/setup-host.sh", "# run-host: none\n"), everyday)
        tree.listed("--for", "patches/b.lua")
        self.assertIn("Not run: 1 render (none covers the files given; --all --render runs them)", tree.output)

        tree.file("patches/free.lua", "return 3\n")
        tree.results("--changed")
        self.assertIn("\nUNCOVERED patches/free.lua\n", tree.output)
        self.assertIn("\nUncovered: patches/free.lua (ran every everyday test)\n", tree.output)
        self.assertEqual(tree.summary["uncovered"], ["patches/free.lua"])
        tree.git("checkout", "-q", "patches/free.lua")

        # A base: the commits since it count too, in a fork only where that branch exists.
        tree.git("checkout", "-q", "-b", "work")
        tree.file("patches/b.lua", "return 4\n")
        tree.commit()
        self.assertEqual(tree.listed("--changed"), [])
        self.assertEqual(tree.listed("--changed", "start"), ["b"])
        self.assertRegex(tree.output, r"(?m)^Note: %s: compared with its own start, from [0-9a-f]{12}$" % PLUGIN)
        self.assertEqual(tree.listed("--changed", "HEAD"), [])
        # Nobody can say what changed in a fork without that branch, or that is no checkout of its
        # own while this repo ignores it: then all of its tests run.
        tree.git("branch", "early", "start")
        tree.git("checkout", "-q", "--detach", at=plugin)
        tree.test(PLUGIN + "/tests/kobo-far.sh")        # also one that names no file of the plugin
        tree.commit(plugin)
        for prepare, base, why in ((lambda: None, "early", "has no branch early"),
                                   (lambda: (plugin / ".git").rename(tree.top / "away"), "start",
                                    "is no Git checkout and this repo ignores it")):
            prepare()
            self.assertEqual(tree.listed("--changed", base), ["b", "fork/kobo-far", "fork/kobo-play"], tree.output)
            self.assertIn("Note: %s %s: what changed in it is unknown, so --changed runs every test of it" % (PLUGIN, why),
                          tree.output)
        (tree.top / "away").rename(plugin / ".git")
        tree.git("checkout", "-q", "start", at=plugin)
        tree.run("--changed", "nowhere")
        self.assertEqual(tree.status, 2, tree.output)

        # A path that the commits since the base removed or renamed still selects its tests, and the
        # headers that name it are not wrong yet.
        tree.git("checkout", "-q", "-b", "removed", "start")
        (tree.repo / "patches/b.lua").unlink()
        tree.git("mv", "patches/tool.lua", "docs/tool.md")
        tree.commit()
        self.assertEqual(tree.listed("--changed", "start"), ["b", "tool"])
        self.assertNotIn("UNCOVERED", tree.output)
        tree.git("checkout", "-q", "work")

        # A failed answer from Git is not "nothing changed".
        real = shutil.which("git")
        tree.file("bin/git", '#!/bin/sh\ncase " $* " in *" $BROKEN "*) echo "fatal: no such luck" >&2; exit 128 ;; esac\n'
                  'exec "%s" "$@"\n' % real, tree.top).chmod(0o755)
        path = "%s:%s" % (tree.top / "bin", os.environ["PATH"])
        for broken, args in (("status", ["--changed"]), ("status", []), ("diff", ["--changed", "start"]),
                             ("merge-base", ["--changed", "start"])):
            tree.run("--list", *args, PATH=path, BROKEN=broken)
            self.assertEqual(tree.status, 2, tree.output)
            self.assertRegex(tree.output, r"git %s failed in .+ \(exit 128\): fatal: no such luck" % broken)

        # The default run takes tools and read-along tests along when their files changed.
        tree.file("patches/tool.lua", "return 5\n")
        self.assertEqual(tree.listed(), sorted(everyday + ["render/draw", "tool"]))

    def test_a_shallow_clone_says_what_it_cannot_reach(self):
        tree = self.selection_tree()
        for name in ("one", "two"):
            tree.file("patches/b.lua", "return '%s'\n" % name)
            tree.commit()
        tree.git("branch", "old", "HEAD~2")
        full = tree.repo.rename(tree.top / "full")
        tree.git("clone", "-q", "--depth", "1", "--branch", "start", "file://%s" % full, str(tree.repo), at=tree.top)
        self.assertEqual(tree.listed("--changed", "HEAD"), [])
        tree.git("fetch", "-q", "--depth", "1", "origin", "old:old")
        for base, why in (("HEAD~1", "HEAD~1 is not a commit of this repo; "),
                          ("old", "Git finds no common start of old and HEAD in ")):
            tree.run("--changed", base, "--list")
            self.assertEqual(tree.status, 2, tree.output)
            self.assertIn(why, tree.output)
            self.assertIn('this clone is shallow: run "git -C %s fetch --unshallow", or every test with --all' % tree.repo,
                          tree.output)

    def test_patterns(self):
        for pattern, right, wrong in (
                ("patches/**/icon.lua", ("patches/icon.lua", "patches/one/icon.lua", "patches/one/two/icon.lua"),
                 ("patches/one/icon.lua.txt", "other/icon.lua", "patches/my-icon.lua")),
                ("patches/*.lua", ("patches/a.lua",), ("patches/one/a.lua",)),
                ("icons", ("icons/a.svg", "icons/b/c.svg"), ("icons2/a.svg",))):
            for file in right + wrong:
                with self.subTest(pattern, file=file):
                    self.assertEqual(bool(run_host.pattern_regex(pattern).fullmatch(file)), file in right)

    def test_a_plugin_file_that_nothing_covers_runs_the_plugins_tests(self):
        tree = self.rounds_tree()
        radio = tree.repo / PLUGIN / "tests/kobo-radio.sh"
        radio.write_text(radio.read_text().replace("# covers", "# rounds: checkout installed\n# covers"))
        tree.test("tests/a.sh")
        tree.file(PLUGIN + "/new.lua", "")
        every = ["fork-installed/kobo-radio", "fork/kobo-page", "fork/kobo-radio"]
        self.assertEqual(tree.listed("--for", PLUGIN + "/new.lua"), every)
        self.assertIn("UNCOVERED %s/new.lua" % PLUGIN, tree.output)
        tree.run("--for", PLUGIN + "/new.lua")
        self.assertIn("\nUncovered: %s/new.lua (ran every Audiobook Read-Along test)\n" % PLUGIN, tree.output)
        # A test that is asked for twice still runs once.
        self.assertEqual(tree.listed("--only", "fork/kobo-radio", "a", "--fork"), ["a"] + every)

    def test_the_runners_own_files_select_this_test(self):
        header = run_host.Test(HERE / "run-host-test.py", "tests/run-host-test.py", "run-host-test", False)
        self.assertEqual(([f for f in run_host.RUNNER_FILES if not header.covers_file(f)], header.tier), ([], "tools"))
        # Not in every run, for it takes longer than the rest: only after a change to them, and in the full run.
        tree = self.selection_tree()
        for file in header.covers:
            if not (tree.repo / file).exists():
                tree.file(file, "")
        tree.test("tests/run-host-test.sh", covers=" ".join(header.covers), tier="tools")
        tree.commit()
        self.assertNotIn("run-host-test", tree.listed())
        self.assertIn("run-host-test", tree.listed("--all"))
        for file in header.covers:
            text = (tree.repo / file).read_text()
            tree.file(file, text + "\n")
            self.assertIn("run-host-test", tree.listed(), file)
            tree.file(file, text)
        self.assertNotIn("run-host-test", tree.listed())

    def test_a_scan_is_selected_but_covers_nothing(self):
        tree = self.selection_tree()
        tree.test("tests/scan.sh", scans="patches/*.lua docs/**", covers=None)
        tree.commit()
        for file, tests, uncovered in (("patches/b.lua", ["b", "scan"], []),
                                       ("patches/free.lua", ["a", "b", "icons", "scan"], ["patches/free.lua"]),
                                       ("docs/notes.md", ["scan"], [])):
            with self.subTest(file):
                tree.file(file, "new\n")
                self.assertEqual(tree.listed("--changed"), tests)
                self.assertEqual(re.findall(r"(?m)^UNCOVERED (.*)$", tree.output), uncovered)
                self.assertEqual(tree.listed("--for", file), tests)
                tree.git("checkout", "-q", file)

    def test_only_docs_changed_runs_nothing(self):
        tree = self.selection_tree()
        tree.file("docs/notes.md", "new\n")
        tree.run("--changed")
        self.assertEqual(tree.status, 0, tree.output)
        self.assertIn("Nothing to run: no test is needed for the changed files", tree.output)
        self.assertIn("Summary: 0 passed, 0 failed, 0 skipped", tree.output)

    # 6: side by side

    def test_side_by_side_alone_and_nothing_left_behind(self):
        tree = self.tree()
        for own, other in (("one", "two"), ("two", "one")):
            tree.test("tests/meet-%s.sh" % own, 'touch "$SHARED/%s"\n' % own + wait_for(other, OK))
        # An alone test takes the only turn: all the others have ended when the first one starts.
        busy = 'touch "$SHARED/began-$$"; mv "$SHARED/began-$$" "$SHARED/ended-$$"\n' + OK
        lonely = 'mkdir "$SHARED/turn" || exit 1\nset -- "$SHARED"/began-*; [ ! -e "$1" ] || exit 2\n' \
                 'set -- "$SHARED"/ended-*; [ $# = 8 ] || exit 3\n[ -e "$SHARED/one" ] && [ -e "$SHARED/two" ] || exit 4\n' \
                 'for n in 1 2 3 4 5; do ls / >/dev/null; done; rmdir "$SHARED/turn"\n' + OK
        for n in range(3):
            tree.test("tests/alone-%d.sh" % n, lonely, alone="it takes the only turn")
        for n in range(8):
            tree.test("tests/busy-%d.sh" % n, busy)
        tree.test("tests/shut.sh", 'mkdir "$TMPDIR/shut"; touch "$TMPDIR/shut/file"; chmod 500 "$TMPDIR/shut"\n' + OK)
        # The scratch folder may have a space in its name.
        (tree.top / "tmp").rename(tree.top / "tmp dir")
        tree.env["TMPDIR"] = str(tree.top / "tmp dir")
        rows = tree.results("--jobs", "4")
        self.assertEqual({r["status"] for r in rows.values()}, {"PASS"}, tree.output)
        self.assertEqual(os.listdir(str(tree.top / "tmp dir")), [])

        for name in ("one", "two"):
            (tree.top / "shared" / name).unlink()
        rows = tree.results("--jobs", "1", "--only", "meet-*", TRIES="5")
        self.assertIn("FAIL", {r["status"] for r in rows.values()}, "one job must not run two tests at once")

        # Whatever a test leaves running is ended.
        tree = self.tree()
        # It goes on for a moment after its result, so that the result is certainly its own.
        tree.test("tests/stray.sh", 'sleep 300 & echo $! >"$SHARED/stray"\n' + OK + "sleep 1\n")
        self.assertEqual(tree.results()["stray"]["status"], "PASS", tree.output)
        stray = int((tree.top / "shared/stray").read_text())
        self.assertTrue(wait_until(lambda: not alive(stray)), "the stray child is still running")
        self.assertEqual(os.listdir(str(tree.top / "tmp")), [])

    def test_a_group_is_only_signaled_while_its_leader_has_its_id(self):
        # Once the leader is collected, the system may give its ID, and so the group's, to a stranger.
        top = self.tree().top
        runner = bare_runner()
        signaled, real = [], os.killpg

        def killpg(group, number):
            state = subprocess.run(["ps", "-o", "stat=", "-p", str(group)], stdout=subprocess.PIPE).stdout.strip()
            signaled.append((bool(state), runner.lock.locked()))
            real(group, number)
        self.addCleanup(setattr, run_host.os, "killpg", real)
        run_host.os.killpg = killpg
        for script, limit, status in (("sleep 300 & exit 0", 60, 0), ("exit 3", 60, 3), ("sleep 600", 0.3, -signal.SIGKILL)):
            ended = runner.execute(["bash", "-c", script], os.environ, top / "log", limit)
            self.assertEqual((ended.status, ended.late, runner.running), (status, limit < 1, set()))
        self.assertEqual(set(signaled), {(True, True)})
        self.assertGreaterEqual(len(signaled), 3)

    def test_a_stopped_run_tells_its_totals_and_leaves_nothing(self):
        for number, status, name in ((signal.SIGINT, 130, "Ctrl-C"), (signal.SIGTERM, 143, "SIGTERM")):
            tree = self.tree()
            shared, summary = tree.top / "shared", tree.top / "summary.json"
            tree.test("tests/done.sh")
            tree.test("tests/long.sh", 'sleep 300 & echo "$$ $!" >"$SHARED/part"\nmv "$SHARED/part" "$SHARED/long"\nwait\n')
            tree.test("tests/never.sh")
            tree.file("run-host-times.json", '{"done": 9, "long": 5, "never": 1}', tree.top / "cache")
            # A shell starts a command with "&" so that it ignores Ctrl-C, and the runner keeps to
            # that. This one has to listen, however the self-test itself was started.
            runner = subprocess.Popen(tree.command("--jobs", "1", "--summary", str(summary)), env=tree.env,
                                      stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                      universal_newlines=True,
                                      preexec_fn=functools.partial(signal.signal, number, signal.SIG_DFL))
            try:
                self.assertTrue(wait_until((shared / "long").exists))
                runner.send_signal(number)
                output = runner.communicate(timeout=300)[0]
            finally:
                runner.kill()
            self.assertEqual(runner.returncode, status, output)
            self.assertIn("\nSummary: 1 passed, 0 failed, 0 skipped\n"
                          "Stopped by %s: 1 ended before their result, 1 never started\n" % name, output)
            told = json.loads(summary.read_text())
            self.assertEqual((told["stopped"], told["never_started"], [r["run"] for r in told["tests"]]),
                             (name, ["never"], ["done"]))
            for pid in map(int, (shared / "long").read_text().split()):
                self.assertTrue(wait_until(lambda: not alive(pid)), "process %d is still running" % pid)
            self.assertEqual(os.listdir(str(tree.top / "tmp")), [])

    def test_results_that_wait_when_a_run_is_stopped_are_told(self):
        runner = bare_runner()
        runner.finished, runner.results, told = ["one", "two", "three"], ["one"], []
        runner.report = told.append
        runner.report_the_rest()
        self.assertEqual(told, ["two", "three"])
        # The stop comes right after a result was fetched and before it was printed.
        tree = self.tree()
        tree.test("tests/done.sh")
        program = ("import signal, sys\nsys.path.insert(0, sys.argv[1])\nimport run_host\n"
                   "get = run_host.queue.Queue.get\n"
                   "def fetch(queue):\n    get(queue)\n    raise run_host.Interrupted(signal.SIGINT)\n"
                   "run_host.queue.Queue.get = fetch\nsys.exit(run_host.main([]))\n")
        done = subprocess.run([sys.executable, "-B", "-c", program, str(tree.repo / "tests")], env=tree.env,
                              stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              universal_newlines=True, timeout=600)
        self.assertEqual(done.returncode, 130, done.stdout)
        self.assertRegex(done.stdout, r"\nPASS  done .*\n\nSummary: 1 passed, 0 failed, 0 skipped\n"
                         r"Stopped by Ctrl-C: 0 ended before their result, 0 never started\n")

    def test_pinned_inputs_reach_the_tests(self):
        # From the environment, else from the file tests/setup-host.sh writes; an optional one may be missing.
        tree = self.tree()
        tree.test("tests/told.sh", 'echo "sync=${STORYTELLERSYNC_SRC-unset} stock=$KOREADER_STOCK"\n' + OK)
        tree.test("tests/needs.sh", needs="env:STORYTELLERSYNC_SRC")
        saved = tree.file("host-env", "", tree.top / "cache")
        stock, told = tree.env["KOREADER_STOCK"], "sync=%s stock=%s\n"
        lines = "LUAJIT=%s\nKOREADER_STOCK=%s\n" % (tree.env.pop("LUAJIT"), tree.env.pop("KOREADER_STOCK"))
        tree.env.pop("STORYTELLERSYNC_SRC", None)
        for text, given, value in ((lines, {}, "unset"), (lines, {"STORYTELLERSYNC_SRC": ""}, ""),
                                   (lines + "STORYTELLERSYNC_SRC=/from the/file\n", {}, "/from the/file"),
                                   (lines + "STORYTELLERSYNC_SRC=/from the/file\n", {"STORYTELLERSYNC_SRC": "/given"}, "/given")):
            saved.write_text(text)
            rows = tree.results("--verbose", **given)
            self.assertIn(told % (value, stock), tree.output)
            self.assertEqual((rows["told"]["status"], rows["needs"]["status"], rows["needs"]["reason"]),
                             ("PASS", "PASS", "") if value.startswith("/") else
                             ("PASS", "SKIP", "needs STORYTELLERSYNC_SRC (set it)"), tree.output)

    def test_the_callers_settings_cannot_hollow_a_test(self):
        tree = self.tree()
        tree.test("tests/told.py", "import os\nprint('one case only:', os.environ.get('FERN_TEST_ONLY'))\n"
                  "print('asserts:', __debug__)\nprint('1 check, 0 failures')\n")
        tree.run("--verbose", FERN_TEST_ONLY="one_case", PYTHONOPTIMIZE="1")
        self.assertEqual(tree.status, 0, tree.output)
        self.assertIn("one case only: None", tree.output)
        self.assertIn("asserts: True", tree.output)

    def test_repeat_and_longest_first(self):
        tree = self.tree()
        for name in ("short", "long", "new"):
            tree.test("tests/%s.sh" % name, 'echo %s >>"$SHARED/order"\n' % name + OK)
        times = tree.top / "cache/run-host-times.json"
        times.write_text('{"short": 1, "long": 9}')
        rows = tree.results("--jobs", "1", "--repeat", "2")
        self.assertEqual((tree.top / "shared/order").read_text().split(), ["new", "long", "short"] * 2)
        self.assertEqual(sorted(rows), ["long", "long#2", "new", "new#2", "short", "short#2"])
        self.assertEqual(sorted(json.loads(times.read_text())), ["long", "new", "short"])
        # Another run saves its times while this one is at work: both sets stay.
        tree.test("tests/new.sh", 'echo \'{"elsewhere": 5}\' >"$FERN_TEST_CACHE/run-host-times.json"\n' + OK)
        tree.run("--only", "new", "short", "--jobs", "1")
        self.assertEqual(sorted(json.loads(times.read_text())), ["elsewhere", "new", "short"])
        tree.test("tests/Mixed-Case.sh")
        tree.run("--only", "Mixed-Case")
        self.assertIn("Mixed-Case", json.loads(times.read_text()))
        tree.test("tests/new.sh", '[ -e "$SHARED/seen" ] && exit 1\ntouch "$SHARED/seen"\n' + OK)
        tree.run("--jobs", "1", "--repeat", "3", "--only", "new")
        self.assertIn("\nSummary: 1 passed, 2 failed, 0 skipped\nFailed: new(x2)\n", tree.output)

    def test_no_test_reaches_a_device(self):
        tree = self.tree()
        tree.test("tests/reach.sh", 'for tool in adb ssh scp; do $tool 2>&1; echo "$tool $?"; done\n' + OK)
        output = tree.run("--verbose")
        for tool in ("adb", "ssh", "scp"):
            self.assertIn("run-host: a test called the real %s; refused\n      %s 97\n" % (tool, tool), output)

    # 7: skips

    def test_needs_and_skips_inside(self):
        tree = self.tree()
        for name, need in (("command", "no-such-command-here"), ("variable", "env:NO_SUCH_VARIABLE"),
                           ("file", "file:patches/none"), ("have", "sh env:HOME file:patches/a.lua")):
            tree.test("tests/%s.sh" % name, needs=need)
        tree.test("tests/plugin.sh", args="{fork}")
        tree.test("tests/inner.sh", 'echo "SKIP the case with a FAT image"\n' + OK)
        tree.test("tests/render/draw.sh", tier="render")
        tree.test("tests/unit.py", "import unittest\nclass T(unittest.TestCase):\n    def test_a(self): pass\n"
                  "    @unittest.skip('no wire')\n    def test_b(self): pass\nunittest.main(verbosity=2)\n")
        rows = tree.results("--jobs", "8")
        self.assertEqual({n: r["reason"] for n, r in rows.items() if r["status"] == "SKIP"},
                         {"command": "needs the command no-such-command-here", "variable": "needs NO_SUCH_VARIABLE (set it)",
                          "file": "needs the file patches/none", "render/draw": "a render test; pass --render",
                          "plugin": "needs the audiobook fork checkout (set AUDIOBOOK_FORK)"})
        self.assertRegex(tree.output, r"(?m)^SKIP  variable {36} needs NO_SUCH_VARIABLE \(set it\)$")
        self.assertRegex(tree.output, r"(?m)^Skipped inside tests: (inner \(the case with a FAT image\)|"
                                      r"unit \(no wire\)|, ){3}$")
        self.assertEqual((rows["have"]["status"], rows["unit"]["checks"], tree.status), ("PASS", 1, 0))
        self.assertIn("\nSummary: 3 passed, 0 failed, 5 skipped\n", tree.output)
        # A missing plugin is one skip, printed and counted.
        self.assertEqual(tree.results("--fork")["fork tests"]["reason"],
                         "needs the audiobook fork checkout (set AUDIOBOOK_FORK)")
        printed = re.findall(r"(?m)^SKIP  (fork tests|\S+)", tree.output)
        self.assertRegex(tree.output, r"\nSummary: 3 passed, 0 failed, %d skipped\n" % len(printed))
        self.assertEqual((tree.summary["skipped"], len(printed)), (6, 6))
        self.assertRegex(tree.output, r"(?m)^Skipped: .*fork tests")
        self.assertEqual(tree.results("--render", "--only", "render/*")["render/draw"]["status"], "PASS")
        self.assertEqual(tree.results("--render")["render/draw"]["status"], "PASS")

    def test_unittest_must_account_for_every_skip(self):
        tree = self.tree()
        listed = str(tree.file("skips.txt", "example: no wire\n"))
        for report, count, named in (("SKIP no wire", 2, 1), ("SKIP [3] no wire", 2, 3),
                                     ("SKIP [2] no wire", 2, 2), ("SKIP no wire\nSKIP no wire", 2, 2),
                                     ("SKIP no wire", 0, 1)):
            verdict = f"OK (skipped={count})" if count else "OK"
            tree.test("tests/example.sh", f"echo '{report}\nRan 3 tests in 0.1s\n{verdict}'\n")
            for args in ((), ("--skips", listed)):
                with self.subTest(report=report, count=count, args=args):
                    row = tree.results(*args)["example"]
                    self.assertEqual(tree.status, int(count != named), tree.output)
                    self.assertEqual(row["inner_skips"], ["no wire"])
                    self.assertEqual(row["checks"], 3 - count)
                    if count != named:
                        self.assertIn(f"unittest skip count is {count} but reasons account for {named}", tree.output)

    def test_a_skip_counts_wherever_it_starts(self):
        tree = self.tree()
        listed = str(tree.file("skips.txt", "inner: no wire\n"))
        none = str(tree.file("none.txt", "# no skip is expected\n"))
        for before in ("", " ", "      ", r"\t", r" \t "):
            for body in ("printf '%sSKIP no wire\\n'\n" % before + OK,
                         "printf 'words\\n%sSKIP: [2] no wire\\nRan 3 tests in 0.1s\\nOK (skipped=2)\\n'\n" % before,
                         "printf '%stest_a (T) ... skipped \"no wire\"\\nRan 2 tests in 0.1s\\nOK (skipped=1)\\n'\n" % before):
                tree.test("tests/inner.sh", body)
                with self.subTest(body=body):
                    self.assertEqual((tree.results("--skips", listed)["inner"]["inner_skips"], tree.status), (["no wire"], 0), tree.output)
                    self.assertIn("\nSkipped inside tests: inner (no wire)\n", tree.output)
                    tree.run("--skips", none)
                    self.assertEqual(tree.status, 1, tree.output)
                    self.assertIn("\nUnexpected skip: inner: no wire\n", tree.output)
        # Words that only hold the word are no skip.
        tree.test("tests/inner.sh", "echo 'nothing to SKIP here'; echo '  SKIPPED is another word'\n" + OK)
        self.assertEqual((tree.results("--skips", none)["inner"]["inner_skips"], tree.status), ([], 0), tree.output)

    def test_the_skips_are_exactly_the_expected_ones(self):
        tree = self.tree()
        tree.test("tests/later.sh", needs="env:NO_SUCH_VARIABLE")
        tree.test("tests/inner.sh", 'echo "SKIP the case: with a FAT image"\n' + OK)
        both = "# why\nlater\n\n  inner: the case: with a FAT image\n"
        for listed, status, told in (
                (both, 0, []),
                ("later\n", 1, ["Unexpected skip: inner: the case: with a FAT image"]),
                ("inner: the case: with a FAT image\n", 1, ["Unexpected skip: later"]),
                (both + "fork tests\n", 1, ["Expected to be skipped, but was not: fork tests"]),
                (both.replace("FAT", "fat"), 1, ["Expected to be skipped, but was not: inner: the case: with a fat image",
                                                 "Unexpected skip: inner: the case: with a FAT image"]),
                ("", 1, ["Unexpected skip: inner: the case: with a FAT image", "Unexpected skip: later"])):
            tree.run("--skips", str(tree.file("skips.txt", listed)))
            self.assertEqual((tree.status, sorted(re.findall("(?m)^(?:Unexpected|Expected).*", tree.output))),
                             (status, told), listed)
        untold = "Skips not compared with a list of the expected ones"
        tree.run("--all", "--skips", str(tree.file("skips.txt", both + "fork tests\n")))
        self.assertEqual((tree.status, untold in tree.output), (0, False))
        tree.run("--all")
        self.assertEqual((tree.status, untold in tree.output), (0, True))
        tree.run("--skips", str(tree.repo / "none.txt"))
        self.assertEqual(tree.status, 2)
        self.assertIn("/none.txt: ", tree.output)
        self.assertNotIn("PASS", tree.output)

    def test_the_command_of_the_guide_is_this_runner(self):
        tree = self.tree()
        command = tree.repo / "tests/run-host.sh"
        shutil.copy(str(HERE / "run-host.sh"), str(command))
        tree.test("tests/one.sh")
        tree.test("tests/draw.sh", tier="render")
        tree.test("tests/bad.sh", "exit 3\n", tier="tools")
        tree.test(PLUGIN + "/tests/kobo-a.sh", args="{fork}", tier="read-along")
        tree.file(PLUGIN + "/mediaengine.lua", "")
        for args, status, ran in (([], 0, "one"), (["--fork"], 0, "fork/kobo-a one"), (["--render"], 0, "draw one"),
                                  (["--fork", "--render"], 0, "draw fork/kobo-a one"), (["--only", "bad"], 1, "bad"),
                                  (["--no such option"], 2, "")):
            done = subprocess.run([str(command), *args], cwd="/", env=dict(tree.env, PYTHON=sys.executable),
                                  stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                  universal_newlines=True, timeout=600)
            self.assertEqual((done.returncode, " ".join(sorted(re.findall(r"(?m)^(?:PASS|FAIL)  (\S+)", done.stdout)))),
                             (status, ran), done.stdout)

    def test_the_totals_hold_every_reason_and_name(self):
        tree = self.tree()
        tree.test("tests/turns.sh", 'n=$(ls "$SHARED" | wc -l); touch "$SHARED/turn-$$"; echo "SKIP reason $((n % 3))"\n' + OK)
        rows = tree.results("--jobs", "1", "--repeat", "4", "--only", "turns")
        self.assertIn("\nSkipped inside tests: turns (reason 0; reason 1; reason 2)\n", tree.output)
        self.assertEqual([rows[name]["inner_skips"] for name in ("turns", "turns#2", "turns#3", "turns#4")],
                         [["reason 0"], ["reason 1"], ["reason 2"], ["reason 0"]])
        self.assertIsNone(tree.summary["stopped"])

    def test_the_command_line_says_what_to_do(self):
        tree = self.tree()
        for name in ("one", "two", "other"):
            tree.test("tests/%s.sh" % name)
        tree.run("--all", "--only", "one")
        self.assertEqual(tree.status, 2)
        self.assertIn("both rounds of a test of the plugin: --only fork/NAME fork-installed/NAME", tree.output)
        self.assertIn("--only fork/NAME fork-installed/NAME", tree.run("--help"))
        tree.run("--covers", "o*")
        self.assertEqual(tree.status, 2)
        self.assertIn("--covers takes one test, and o* names 2: one other\n", tree.output)
        self.assertIn("\ntwo reads:\n", tree.run("--covers", "t*"))
        for jobs in ("0", "\u00b2", "x"):
            tree.run("--jobs", jobs)
            self.assertEqual(tree.status, 2)
            self.assertIn("%s is not a number above zero" % jobs, tree.output)

    # 8: the two rounds of the plugin's tests

    def rounds_tree(self):
        tree = self.tree()
        tree.file(PLUGIN + "/mediaengine.lua", "")
        tree.file(PLUGIN + "/btmanager.lua", "checkout\n")
        tree.file("patches/one.patch", "")
        tree.file("tests/installed-btmanager.sh", "# run-host: none\nset -e\n: patches/one.patch\nmkdir \"$1\"\n"
                  "[ -d \"$AUDIOBOOK_FORK\" ]\necho made >>\"$SHARED/builds\"\necho installed >\"$1/btmanager.lua\"\n")
        body = 'echo "$(cat "$1/btmanager.lua") $([ "$1" = "$AUDIOBOOK_FORK" ] && echo same) $FERN_TESTS"\n' + OK
        tree.test(PLUGIN + "/tests/kobo-radio.sh", body, args="{fork}", covers=PLUGIN + "/btmanager.lua")
        tree.test(PLUGIN + "/tests/kobo-page.sh", body, args="{fork}", covers=PLUGIN + "/btmanager.lua")
        return tree

    def radio_in_both_rounds(self):
        tree = self.rounds_tree()
        radio = PLUGIN + "/tests/kobo-radio.sh"
        text = (tree.repo / radio).read_text()
        tree.file(radio, text.replace("# covers", "# rounds: checkout installed\n# covers"))
        return tree

    def the_installed_round_fails(self, tree, why):
        rows = tree.results("--fork")
        self.assertEqual({n: r["status"] for n, r in rows.items()},
                         {"fork-installed/build": "FAIL", "fork-installed/kobo-radio": "FAIL", "fork/kobo-radio": "PASS",
                          "fork/kobo-page": "PASS"}, tree.output)
        self.assertIn(why, rows["fork-installed/build"]["reason"])
        self.assertEqual((tree.status, tree.summary["skipped"]), (1, 0))
        self.assertEqual("no such commit" in tree.output, why == "exit 3")

    @unittest.skipIf(os.geteuid() == 0, "the round with a plugin file that cannot be read: root reads every file")
    def test_a_plugin_file_that_cannot_be_read_fails_the_round(self):
        tree = self.radio_in_both_rounds()
        tree.file(PLUGIN + "/shut.lua", "").chmod(0)
        self.the_installed_round_fails(tree, "cannot copy the plugin's shut.lua: Permission denied")

    def test_both_rounds_get_the_right_plugin(self):
        tree = self.radio_in_both_rounds()
        tests = str(tree.repo / "tests")
        output = tree.run("--fork", "--verbose", "--jobs", "1")
        self.assertRegex(output, r"PASS  fork/kobo-radio .*\n      checkout same %s\n" % re.escape(tests))
        self.assertRegex(output, r"PASS  fork-installed/kobo-radio .*\n      installed same %s\n" % re.escape(tests))
        self.assertIn("\nAudiobook fork rounds:\n  fork (fork btmanager.lua): 2 passed, 0 failed, 0 skipped\n"
                      "  fork-installed (Kobo's installed btmanager.lua): 1 passed, 0 failed, 0 skipped\n", output)
        self.assertEqual((tree.repo / PLUGIN / "btmanager.lua").read_text(), "checkout\n")
        self.assertEqual(tree.listed("--for", "patches/one.patch"), ["fork-installed/kobo-radio", "fork/kobo-radio"])
        tree.results("--only", "fork/*")
        self.assertEqual((tree.top / "shared/builds").read_text(), "made\n", "built only when a test needs it")

        # A link in the checkout stays as it is, and so does the file it leads to.
        source = tree.repo / PLUGIN
        (source / "btmanager.lua").rename(source / "linked.lua")
        (source / "btmanager.lua").symlink_to(source / "linked.lua")
        output = tree.run("--only", "fork-installed/*", "--verbose")
        self.assertRegex(output, r"PASS  fork-installed/kobo-radio .*\n      installed same ")
        self.assertEqual(((source / "linked.lua").read_text(), (source / "btmanager.lua").is_symlink()), ("checkout\n", True))

        # So does everything else a link leads to: the copy holds files of its own.
        away = tree.file("away/data.txt", "away\n", tree.top)
        (source / "linked-data").symlink_to(source / "linked.lua")
        (source / "linked-folder").symlink_to(tree.file(PLUGIN + "/sound/a.txt", "sound\n").parent)
        (source / "far").symlink_to(away)
        write = tree.test(PLUGIN + "/tests/kobo-write.sh", 'cat "$1/linked-data" "$1/linked-folder/a.txt" "$1/far"\n'
                          'for name in linked-data linked-folder/a.txt far; do echo new >"$1/$name"; done\n' + OK,
                          args="{fork}", covers=PLUGIN + "/btmanager.lua", rounds="installed")
        rows = tree.results("--only", "fork-installed/kobo-write", "--verbose")
        self.assertEqual({n: r["status"] for n, r in rows.items()}, {"fork-installed/kobo-write": "PASS"}, tree.output)
        self.assertIn("\n      checkout\n      sound\n      away\n", tree.output)
        self.assertEqual([(path.read_text()) for path in (source / "linked.lua", source / "sound/a.txt", away)],
                         ["checkout\n", "sound\n", "away\n"])
        # A test that finds its way to the checkout all the same is told.
        write.write_text(write.read_text().replace('echo new >"$1/$name"', 'echo checkout | tee "%s/sound/new.txt" >"%s"'
                                                   % (source, source / "linked.lua")))
        rows = tree.results("--only", "fork-installed/kobo-write")
        self.assertEqual({n: r["status"] for n, r in rows.items()},
                         {"fork-installed/kobo-write": "PASS", "fork-installed/checkout": "FAIL"}, tree.output)
        self.assertEqual(tree.status, 1, tree.output)
        self.assertIn("\n      %s/linked.lua\n      %s/sound/new.txt\n" % (PLUGIN, PLUGIN), tree.output)
        self.assertNotIn("a.txt", tree.output)
        self.assertNotIn("Run them again", tree.output)
        write.unlink()
        (source / "linked-folder").unlink()
        for name, target, why in (("lost", "nowhere", "lost: it is a link to nowhere, which does not exist"),
                                  ("sound/up", "../sound", "sound/up: it is a link to a folder it is in")):
            (source / name).symlink_to(target)
            rows = tree.results("--only", "fork-installed/*")
            self.assertEqual(rows["fork-installed/build"]["reason"], "cannot copy the plugin's " + why)
            (source / name).unlink()

        # Whatever goes wrong while the round is prepared, the run fails and says why.
        script = (tree.repo / "tests/installed-btmanager.sh").read_text()
        for text, why in (("# run-host: none\necho 'no such commit'; exit 3\n", "exit 3"),
                          ("# run-host: none\nmkdir \"$1\"\n", "left no btmanager.lua"),
                          (script + ": >\"$1/btmanager.lua\"\n", "left no btmanager.lua")):
            tree.file("tests/installed-btmanager.sh", text)
            self.the_installed_round_fails(tree, why)
        # Every test of the round then fails, each time it was to run, whatever else it lacks.
        tree.test(PLUGIN + "/tests/kobo-lacks.sh", args="{fork}", covers=PLUGIN + "/btmanager.lua", rounds="installed",
                  needs="env:NO_SUCH_VARIABLE")
        tree.file("tests/installed-btmanager.sh", "# run-host: none\nexit 3\n")
        rows = tree.results("--only", "fork-installed/*", "--repeat", "2")
        self.assertEqual({n: r["status"] for n, r in rows.items()}, dict.fromkeys(
            ["fork-installed/" + n for n in ("build", "kobo-lacks", "kobo-lacks#2", "kobo-radio", "kobo-radio#2")], "FAIL"),
                         tree.output)
        # Without a failure it is skipped for what it lacks.
        tree.file("tests/installed-btmanager.sh", script)
        rows = tree.results("--only", "fork-installed/*")
        self.assertEqual({n: r["status"] for n, r in rows.items()},
                         {"fork-installed/kobo-lacks": "SKIP", "fork-installed/kobo-radio": "PASS"}, tree.output)

    # 9: the end of the output, the JSON and the read trace

    def test_the_end_of_a_run(self):
        tree = self.tree()
        tree.test("tests/good.sh")
        tree.test("tests/slow.sh", "sleep 0.6\n" + OK)
        tree.test("tests/bad.sh", "exit 1\n")
        tree.test("tests/later.sh", needs="env:NO_SUCH_VARIABLE")
        rows = tree.results("--jobs", "2")
        end = tree.output[tree.output.index("\nSummary: "):]
        end = re.sub(r"\d+\.\ds", "Ns", end)
        end = re.sub(r"Time: \d+s at 2 jobs, \d+s of tests", "Time: Ns", end)
        end = re.sub(r"/kobo-host-tests\.\w+/logs\n", "/kobo-host-tests.N/logs\n", end)
        # Which is slowest, and what is slow, depends on how busy the computer is.
        slowest = re.search(r"(?m)^Slowest: (.*) \(\* an everyday test over 0\.5 s\)$", tree.output)[1]
        slowest = [(name, float(took), mark) for name, took, mark in re.findall(r"(\w+) (\S+)s(\*?)", slowest)]
        self.assertEqual(sorted(name for name, _, _ in slowest), ["bad", "good", "slow"])
        self.assertEqual(slowest, sorted(slowest, key=lambda each: -each[1]))
        for name, took, mark in slowest:
            if took != 0.5:     # rounded, so it may be either
                self.assertEqual(mark, "*" if took > 0.5 else "", name)
        end = re.sub(r"(?m)^Slowest: .* \(\*", "Slowest: three (*", end)
        self.assertEqual(end, "\nSummary: 2 passed, 1 failed, 1 skipped\nFailed: bad\nSkipped: later\n"
                              "Slowest: three (* an everyday test over 0.5 s)\nTime: Ns\n"
                              "Run them again: python3 tests/run_host.py --only bad\n"
                              "Logs kept in %s/tmp/kobo-host-tests.N/logs\n" % tree.top)
        self.assertEqual({k: v for k, v in rows["good"].items() if k != "seconds"},
                         dict(name="good", run="good", file="tests/good.sh", tier="everyday", round=None, status="PASS",
                              reason="", checks=3, inner_skips=[], possible_reads=[]))
        self.assertGreater(rows["slow"]["seconds"], 0.5)
        self.assertEqual([tree.summary[k] for k in ("jobs", "passed", "failed", "skipped", "changed", "uncovered")],
                         [2, 2, 1, 1, [], []])

    def test_a_read_outside_covers_fails_in_the_complete_run(self):
        tree = self.tree()
        for name in ("b", "c", "d"):
            tree.file("patches/%s.lua" % name, "return 1\n")
        read = 'dofile("patches/a.lua")\nio.open("patches/none.lua")\n%s\nprint("1 checks, 0 failures")\n'
        tree.test("tests/true.lua", read % "")
        tree.test("tests/lua.lua", read % 'io.open(arg[1] .. "/patches/b.lua"):close()\n'
                  'package.path = "./patches/?.lua"; require("c"); os.execute("cat patches/d.lua >/dev/null")', args="{repo}")
        tree.test("tests/scan.lua", read % 'io.open("patches/b.lua"):close()', scans="patches/*.lua", covers=None)
        # The commands in TMPDIR name its own file, not Fern's of the same name.
        tree.test("tests/python.py", 'import os, subprocess\nopen("patches/b.lua").close()\n'
                  'os.mkdir(os.environ["TMPDIR"] + "/patches")\n'
                  'subprocess.run(["touch", "patches/d.lua"], cwd=os.environ["TMPDIR"])\n'
                  'subprocess.run(["git", "-C", os.environ["TMPDIR"], "hash-object", "patches/d.lua"])\n'
                  'subprocess.run("cd $TMPDIR && cat patches/d.lua", shell=True)\n'
                  'subprocess.run(["cat", "patches/c.lua"], stdout=subprocess.DEVNULL)\nprint("1 checks, 0 failures")\n')
        tree.test("tests/plain.sh")
        self.assertEqual({r["status"] for r in tree.results().values()}, {"PASS"},
                         "only the complete run traces\n" + tree.output)
        rows = tree.results("--all")
        self.assertEqual({n: r["status"] for n, r in rows.items()},
                         {"true": "PASS", "scan": "PASS", "lua": "FAIL", "python": "FAIL", "plain": "PASS",
                          "fork tests": "SKIP"}, tree.output)
        self.assertEqual(rows["lua"]["reason"], "reads files its header does not name")
        self.assertIn("\n      add to tests/lua.lua:\n      -- covers: patches/b.lua patches/c.lua\n",
                      tree.output)
        self.assertIn("\n      # covers: patches/b.lua\n", tree.output)
        self.assertEqual((rows["lua"]["possible_reads"], rows["python"]["possible_reads"]), (["patches/d.lua"], ["patches/c.lua"]))
        output = tree.run("--covers", "lua")
        self.assertEqual(tree.status, 0, output)
        self.assertIn("\nlua reads:\n-- covers: patches/a.lua patches/b.lua patches/c.lua\n", output)
        self.assertIn("\n      Possible reads (only named in a command, not checked): patches/d.lua\n", output)

    def test_the_read_trace_follows_folders_and_does_not_guess(self):
        tree = self.tree()
        for name in ("b", "c", "a name"):
            tree.file("patches/%s.lua" % name, "return 1\n")
        ends = 'print("1 checks, 0 failures")\n'
        tree.test("tests/moved-lua.lua", 'local ffi = require("ffi"); ffi.cdef("int chdir(const char *); '
                  'char *getcwd(char *, size_t);")\nffi.C.chdir("patches"); io.open("b.lua"):close()\n' + ends)
        tree.test("tests/moved-py.py", 'import os\nos.chdir("patches"); open("b.lua").close()\n' + ends)
        # dir_fd= names the folder; the current one has a file of that name too.
        tree.file("c.lua", "")
        tree.test("tests/folder.py", 'import os, pathlib, shutil\nat = os.open("patches", os.O_RDONLY)\n'
                  'os.close(os.open("c.lua", os.O_RDONLY, dir_fd=at))\npathlib.Path(os.environ["TMPDIR"], "x").touch()\n'
                  'os.mkdir(os.environ["TMPDIR"] + "/deep"); shutil.rmtree(os.environ["TMPDIR"] + "/deep")\n'
                  'assert os.open in os.supports_dir_fd\n' + ends)
        # Through links, which the test may remove again, and opens that read as well as write.
        for name in ("d", "e", "f", "one/g"):
            tree.file("patches/%s.lua" % name, "return 1\n")
        link = 'import os, threading, sys\nat = os.environ["TMPDIR"] + "/link"; os.symlink(os.path.abspath("patches/one"), at)\n'
        tree.test("tests/up.py", link + 'open(at + "/../d.lua").close(); os.unlink(at)\n' + ends)
        tree.test("tests/both.py", 'import os\nos.close(os.open("patches/e.lua", os.O_RDWR | os.O_CREAT))\n'
                  'open("patches/f.lua", "r+").close()\nopen("patches/new.lua", "w").close()\n'
                  'os.close(os.open("patches/a.lua", os.O_WRONLY))\nos.unlink("patches/new.lua")\n' + ends, covers="patches/b.lua")
        tree.test("tests/both-lua.lua", 'io.open("patches/e.lua", "r+"):close(); io.open("patches/f.lua", "a+"):close()\n'
                  'io.open(os.getenv("TMPDIR") .. "/x", "w"):close()\n' + ends)
        tree.test("tests/link.lua", 'local at = os.getenv("TMPDIR") .. "/link"; os.execute("ln -s $PWD/patches/one " .. at)\n'
                  'dofile(at .. "/g.lua"); io.open(at .. "/../d.lua"):close(); os.remove(at)\n' + ends)
        # While one thread is inside an open with dir_fd=, another opens a file of its own.
        tree.test("tests/threads.py", 'import os, sys, threading\nat, busy = os.open("patches", os.O_RDONLY), []\n'
                  'def other():\n    os.close(os.open("patches/f.lua", os.O_RDONLY))\n'
                  'def hook(event, args):\n    if event == "open" and args[0] == "e.lua" and not busy:\n        busy.append(1)\n'
                  '        thread = threading.Thread(target=other); thread.start(); thread.join()\n'
                  'sys.addaudithook(hook)\nos.close(os.open("e.lua", os.O_RDONLY, dir_fd=at))\nassert busy\n' + ends)
        tree.test("tests/child.py",
                  'import subprocess, sys\nsubprocess.run([sys.executable, "tools/program.py"], check=True)\n' + ends)
        tree.file("tools/program.py", "")
        # Only named in a command: told, never a failure.
        tree.test("tests/names.py", 'import subprocess\nsubprocess.run(["echo", "patches/b.lua"])\n'
                  'subprocess.run(["cat", "patches/a name.lua"])\n' + ends)
        rows = tree.results("--all")
        wrong = {name: re.search(r"add to tests/%s:\n +\S+ covers: (.*)" % name, tree.output)
                 for name in ("moved-lua.lua", "moved-py.py", "folder.py", "child.py", "up.py", "both.py", "both-lua.lua",
                              "link.lua", "threads.py")}
        self.assertEqual({name: found and found[1] for name, found in wrong.items()},
                         {"moved-lua.lua": "patches/b.lua", "moved-py.py": "patches/b.lua", "folder.py": "patches/c.lua",
                          "child.py": "tools/program.py", "up.py": "patches/d.lua", "both.py": "patches/e.lua patches/f.lua",
                          "both-lua.lua": "patches/e.lua patches/f.lua", "link.lua": "patches/d.lua patches/one/g.lua",
                          "threads.py": "patches/e.lua patches/f.lua"}, tree.output)
        self.assertEqual((rows["names"]["status"], rows["names"]["possible_reads"]),
                         ("PASS", ["patches/a name.lua", "patches/b.lua"]), tree.output)
        # The trace leaves Lua as a test finds it without: the same modules loaded, the same globals.
        tree.test("tests/state.lua", 'local all = {}\nfor name, from in pairs({ loaded = package.loaded, preload = '
                  'package.preload, global = _G }) do\n    for key, value in pairs(from) do all[#all + 1] = '
                  'name .. " " .. tostring(key) .. " " .. type(value) end\nend\ntable.sort(all)\n'
                  'print("state: " .. table.concat(all, ", "))\nlocal ffi = require("ffi")\n'
                  'assert(package.loaded.ffi == ffi and require("ffi") == ffi and ffi.sizeof("int") == 4)\n' + ends)
        plain, traced = (re.search("state: .*", tree.run(*args, "--verbose"))[0]
                         for args in (["--only", "state"], ["--covers", "state"]))
        self.assertEqual(traced, plain)
        self.assertIn("preload ffi function", plain)
        # The caller's LUA_INIT reaches the tests, with the trace and without it.
        tree.test("tests/init.lua", 'assert(started == 1, "no LUA_INIT")\n' + ends)
        start = tree.file("start.lua", "started = (started or 0) + 1\n")
        for init in ("started = (started or 0) + 1", "@%s" % start):
            for args in (["--only", "init"], ["--covers", "init"]):
                self.assertEqual(tree.results(*args, LUA_INIT=init)["init"]["status"], "PASS", tree.output)

    def test_missing_inputs_stop_the_run(self):
        tree = self.tree()
        tree.test("tests/good.sh")
        for name, message in (("LUAJIT", "no LuaJIT (LUAJIT is unset)"),
                              ("KOREADER_STOCK", "no stock KOReader tree (KOREADER_STOCK is unset)")):
            tree.run(**{name: ""})
            self.assertEqual(tree.status, 2, tree.output)
            self.assertIn(message, tree.output)
            self.assertIn("tests/setup-host.sh", tree.output)
        # A tree without KOReader's own files, or one that is not there, is refused by its path.
        empty = tree.file("elsewhere/readme.txt", "no KOReader\n", tree.top).parent
        for folder in (empty, tree.top / "nowhere"):
            tree.run(KOREADER_STOCK=str(folder))
            self.assertEqual(tree.status, 2, tree.output)
            self.assertIn("KOREADER_STOCK=%s is not an unzipped KOReader v2026.07.1 tree" % folder, tree.output)
            self.assertNotIn("PASS", tree.output)
        tree.run(LUAJIT=str(empty / "readme.txt"))
        self.assertEqual(tree.status, 2, tree.output)
        self.assertIn("LUAJIT=%s is not an executable" % (empty / "readme.txt"), tree.output)


if __name__ == "__main__":
    unittest.main(verbosity=2)      # it names each case it skips, as the runner wants
