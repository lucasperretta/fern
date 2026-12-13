"""Uptime prefix on every Apps → KOReader launch trace row, with launch behavior unchanged.

Usage: [TEST_SH=/bin/dash] python3 -B tests/launcher-trace.py [repo root]
"""
# run-host: {repo}
import importlib.util
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = (Path(sys.argv.pop(1)).resolve() if len(sys.argv) > 1 and not sys.argv[1].startswith("-")
        else Path(__file__).resolve().parent.parent)
# The Kobo runs BusyBox ash; set TEST_SH=/bin/dash for a closer host shell than bash in sh mode.
SHELL_BIN = os.environ.get("TEST_SH", "/bin/sh")
TRACE = "/mnt/onboard/.adds/kobo-launch/wifi-launch.trace"
PATCH = ROOT / "patches/koreader-v2026.07.1-wifi-launch-trace.patch"
spec = importlib.util.spec_from_file_location("wifi_helper", ROOT / "nickelmenu/wifi.py")
wifi = importlib.util.module_from_spec(spec)
spec.loader.exec_module(wifi)


def added_block(start, end):
    """Return the patch's added lines from the one matching start up to the one matching end."""
    lines = [line[1:] for line in PATCH.read_text().splitlines() if line.startswith("+") and not line.startswith("+++")]
    first = next(i for i, line in enumerate(lines) if start in line)
    last = next(i for i in range(first, len(lines)) if end in lines[i])
    return "\n".join(lines[first:last + 1]) + "\n"


class AppsEntryTest(unittest.TestCase):
    """The NickelMenu shell: tap, native and Bluetooth rows, and the unchanged launch chain."""

    def run_entry(self, tmp, uptime, probe_status, wifi_status, trace_dir=True):
        launch = [line for line in (ROOT / "nickelmenu/koreader").read_text().splitlines() if "cmd_spawn:" in line]
        self.assertEqual(len(launch), 1)
        command = launch[0].split("quiet:", 1)[1]
        trace = tmp / "trace-dir" / "wifi-launch.trace"
        for device, host in (("/usr/bin/python3 -I /mnt/onboard/.adds/kobo-launch/bluetooth.py", tmp / "probe"),
                             ("/usr/bin/python3 -I /mnt/onboard/.adds/kobo-launch/wifi.py", tmp / "wifi"),
                             (TRACE, trace),
                             ("/proc/uptime", tmp / "uptime"),
                             ("/mnt/onboard/.adds/koreader/koreader.sh", tmp / "reader")):
            self.assertIn(device, command)
            command = command.replace(device, shlex.quote(str(host)))
        self.assertNotIn("/mnt/onboard", command)
        self.assertNotIn("/proc", command)
        shutil.rmtree(tmp / "trace-dir", ignore_errors=True)
        if trace_dir:
            (tmp / "trace-dir").mkdir()
        (tmp / "uptime").unlink(missing_ok=True)
        if uptime is not None:
            (tmp / "uptime").write_text(uptime)
        for name, script in (("probe", "exit %d" % probe_status), ("wifi", "exit %d" % wifi_status),
                             ("reader", 'echo "reader trace=${KOBO_APPS_WIFI_TRACE:-unset}" >> "$RESULT"'),
                             ("logger", 'echo warning >> "$RESULT"')):
            (tmp / name).write_text("#!/bin/sh\n" + script + "\n")
            (tmp / name).chmod(0o755)
        (tmp / "result").unlink(missing_ok=True)
        env = dict(os.environ, PATH=str(tmp) + ":" + os.environ["PATH"], RESULT=str(tmp / "result"))
        env.pop("KOBO_APPS_WIFI_TRACE", None)
        done = subprocess.run([SHELL_BIN, "-c", command], env=env, capture_output=True)
        rows = trace.read_text().splitlines() if trace.exists() else None
        return done.returncode, (tmp / "result").read_text().splitlines(), rows

    def test_rows_prefixed_and_chain_unchanged(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            for probe_status in (0, 1):
                for wifi_status in (0, 1):
                    code, result, rows = self.run_entry(tmp, "123.45 678.90\n", probe_status, wifi_status)
                    self.assertEqual(code, 0)
                    warnings = ["warning"] * (probe_status + wifi_status)
                    self.assertEqual(result, warnings + ["reader trace=1"])
                    self.assertEqual(rows, ["123.45 tap",
                                            "123.45 after_native_actions iface=0 socket=0",
                                            "123.45 bluetooth_helper status=%d" % probe_status])

    def test_unreadable_uptime_still_traces_and_launches(self):
        with tempfile.TemporaryDirectory() as tmp:
            code, result, rows = self.run_entry(Path(tmp), None, 0, 0)
            self.assertEqual((code, result), (0, ["reader trace=1"]))
            self.assertEqual(rows, ["unknown tap", "unknown after_native_actions iface=0 socket=0",
                                    "unknown bluetooth_helper status=0"])

    def test_unwritable_trace_disables_tracing_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            code, result, rows = self.run_entry(Path(tmp), "1.00 2.00\n", 1, 0, trace_dir=False)
            self.assertEqual((code, result, rows), (0, ["warning", "reader trace=unset"], None))


class FakeClock:
    def __init__(self):
        self.now = 100.0
        self.sleeps = []

    def monotonic(self):
        return self.now

    def sleep(self, delay):
        self.sleeps.append(round(delay, 6))
        self.now += delay


class FakeSocketPath:
    def __init__(self, clock, appears_at):
        self.clock, self.appears_at = clock, appears_at

    def __truediv__(self, _):
        return self

    def is_socket(self):
        return self.clock.now >= self.appears_at

    def stat(self):
        raise OSError("not a real socket")


class WifiHelperTest(unittest.TestCase):
    """The helper's polling, deadlines and result are identical with tracing on or off."""

    def scenario(self, tmp, traced, uptime, socket_at, ready_at, associated):
        clock = FakeClock()
        statuses = []

        def read_status(_interface, timeout):
            statuses.append((round(clock.now, 6), round(timeout, 6)))
            if associated and clock.now >= ready_at:
                return {b"wpa_state": b"COMPLETED", b"ip_address": b"192.0.2.20", b"bssid": b"b",
                        b"id": b"0", b"ssid": b"s"}
            if associated:
                return {b"wpa_state": b"COMPLETED", b"bssid": b"b", b"id": b"0", b"ssid": b"s"}
            return {b"wpa_state": b"SCANNING"}

        (tmp / "uptime").unlink(missing_ok=True)
        if uptime is not None:
            (tmp / "uptime").write_text(uptime)
        (tmp / "trace").unlink(missing_ok=True)
        env = {"KOBO_APPS_WIFI_TRACE": "1"} if traced else {}
        with patch.dict(os.environ, env, clear=False), \
                patch.object(wifi, "time", clock), \
                patch.object(wifi, "read_status", read_status), \
                patch.object(wifi, "CONTROL_DIR", FakeSocketPath(clock, socket_at)), \
                patch.object(wifi, "TRACE", tmp / "trace"), \
                patch.object(wifi, "UPTIME", tmp / "uptime"), \
                patch.object(wifi, "supported_grace", lambda _interface: False):
            if not traced:
                os.environ.pop("KOBO_APPS_WIFI_TRACE", None)
            result = wifi.wait_for_wifi("wlan0")
        rows = (tmp / "trace").read_text().splitlines() if (tmp / "trace").exists() else []
        return (result, clock.sleeps, statuses, round(clock.now, 6)), rows

    def test_timing_and_result_unchanged_by_trace(self):
        cases = {
            "ready immediately": (0, 0, True),
            "socket at 7.8 s, ready": (7.8, 7.8, True),
            "socket at 7.8 s, never ready": (7.8, 99, False),
            "no socket": (99, 99, False),
        }
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            for name, (socket_at, ready_at, associated) in cases.items():
                with self.subTest(name):
                    plain, no_rows = self.scenario(tmp, False, "5.00 1.00\n", socket_at, ready_at, associated)
                    self.assertEqual(no_rows, [])
                    for uptime in ("4321.09 88.00\n", None, "garbage\n", ""):
                        traced, rows = self.scenario(tmp, True, uptime, socket_at, ready_at, associated)
                        self.assertEqual(traced, plain)
                        self.assertTrue(rows)
                        prefix = {"4321.09 88.00\n": "4321.09"}.get(uptime, "unknown")
                        for row in rows:
                            self.assertRegex(row, r"^%s native_[a-z_]+ iface=" % re.escape(prefix))
            ready, _ = self.scenario(tmp, False, None, 7.8, 7.8, True)
            self.assertTrue(ready[0])
            late, _ = self.scenario(tmp, False, None, 7.8, 99, False)
            self.assertFalse(late[0])


def luajit():
    for candidate in (os.environ.get("LUAJIT"), shutil.which("luajit"),
                      "/private/tmp/kobo-paused-exit.0Kh6OI/LuaJIT-2.1/src/luajit"):
        if candidate and os.access(candidate, os.X_OK):
            return candidate


class ReaderRowsTest(unittest.TestCase):
    """The KOReader shell and Lua trace rows from the patch use the same prefix."""

    def test_shell_handoff_rows(self):
        function = added_block("trace_wifi_handoff() {", "    }")
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            for stub in ("ip", "pkill"):
                (tmp / stub).write_text("#!/bin/sh\nexit 1\n")
                (tmp / stub).chmod(0o755)
            for uptime, prefix in (("77.10 3.00\n", "77.10"), (None, "unknown")):
                (tmp / "uptime").unlink(missing_ok=True)
                if uptime:
                    (tmp / "uptime").write_text(uptime)
                (tmp / "trace").unlink(missing_ok=True)
                script = (function.replace("/proc/uptime", shlex.quote(str(tmp / "uptime")))
                          .replace(TRACE, shlex.quote(str(tmp / "trace")))
                          + "trace_wifi_handoff before_nickel_stop\ntrace_wifi_handoff after_nickel_wait\necho done\n")
                env = dict(os.environ, PATH=str(tmp) + ":" + os.environ["PATH"], KOBO_APPS_WIFI_TRACE="1")
                done = subprocess.run([SHELL_BIN, "-c", script], env=env, capture_output=True, text=True)
                self.assertEqual(done.stdout, "done\n")
                self.assertEqual((tmp / "trace").read_text().splitlines(),
                                 ["%s %s iface=0 socket=0 ipv4=0 nickel=stopped" % (prefix, stage)
                                  for stage in ("before_nickel_stop", "after_nickel_wait")])
            env.pop("KOBO_APPS_WIFI_TRACE")
            (tmp / "trace").unlink()
            subprocess.run([SHELL_BIN, "-c", script], env=env, check=True, capture_output=True)
            self.assertFalse((tmp / "trace").exists())

    def test_lua_rows(self):
        lua = luajit()
        if not lua:
            self.skipTest("LuaJIT unavailable")
        block = added_block('local uptime = "unknown"', ":format(uptime")
        text = PATCH.read_text()
        self.assertEqual(text.count('local uptime = "unknown"'), 2)
        self.assertIn('("%s reader_before_cleanup ', text)
        self.assertIn('("%s reader_startup ', text)
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            program = tmp / "check.lua"
            for uptime, prefix in (("9.50 1.25\n", "9.50"), ("", "unknown"), (None, "unknown")):
                (tmp / "uptime").unlink(missing_ok=True)
                if uptime is not None:
                    (tmp / "uptime").write_text(uptime)
                program.write_text(
                    "local real_open = io.open\n"
                    "io.open = function(path, mode) if path == '/proc/uptime' then path = %r end"
                    " return real_open(path, mode) end\n"
                    "local out = {}\nlocal trace = {write = function(_, s) out[#out + 1] = s end}\n"
                    "local wifi_on, connected = false, false\n%s\n"
                    "io.write(out[1] or 'none')\n" % (str(tmp / "uptime"), block))
                done = subprocess.run([lua, str(program)], capture_output=True, text=True)
                self.assertEqual(done.returncode, 0, done.stderr)
                self.assertEqual(done.stdout,
                                 "%s reader_before_cleanup iface=false usable_address=false cleanup=false\n" % prefix)


if __name__ == "__main__":
    unittest.main()
