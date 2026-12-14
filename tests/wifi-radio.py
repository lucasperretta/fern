"""MediaTek Wi-Fi radio: checked power changes, the restart notice and the launch check.

Covers patches/koreader-v2026.07.1-wifi-radio-fault.patch and the automatic restart in
patches/koreader-v2026.07.1-wifi-auto-restart.patch on top of the other core patches
(applied to the pinned stock tree as release/build-release.py does), and the launcher's
--keep-off check in nickelmenu/wifi.py. Every device path is redirected into a temporary
directory; nothing touches /dev, /sys, /proc, /tmp or /mnt on the host.

Usage: python3 -B tests/wifi-radio.py <repo root> <stock KOReader tree>
"""
# run-host: {repo} {stock}
import importlib.util
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

ROOT = Path(sys.argv.pop(1)).resolve() if len(sys.argv) > 1 and not sys.argv[1].startswith("-") else \
    Path(__file__).resolve().parent.parent
STOCK = Path(sys.argv.pop(1)).resolve() if len(sys.argv) > 1 and not sys.argv[1].startswith("-") else \
    Path(os.environ.get("KOREADER_STOCK", "/private/tmp/kobo-stock-baseline.AYxSSK/koreader"))
# The Kobo runs BusyBox ash. The shell tests run under /bin/sh and again under /bin/dash
# (DashRerunTest), the closer host shell; TEST_SH picks the shell for one run.
SHELL_BIN = os.environ.get("TEST_SH", "/bin/sh")
KOREADER = ".adds/koreader"
FAULT = "/tmp/fern-wifi-radio-fault"
OFF_FAILED = "/tmp/fern-wifi-off-failed"
OFF_RECOVERED = "/tmp/fern-wifi-off-recovered"
DEAF = "/tmp/fern-wifi-radio-deaf"
RADIO_LOG_STATE = "/tmp/fern-wifi-radio-log"
RADIO_LOG_TOOL = "/mnt/onboard/.adds/fern-tools/tools.sh"


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


build = load("build_release", ROOT / "release/build-release.py")
wifi = load("wifi_helper", ROOT / "nickelmenu/wifi.py")


def stage_core(target):
    """Copy the stock files and apply CORE_PATCHES in order, like build-release.py."""
    for name in build.CORE_STOCK:
        destination = target / KOREADER / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(STOCK / name, destination)
    for patch_name, directory, only in build.CORE_PATCHES:
        text = build.patch_sections((ROOT / patch_name).read_text(), only)
        done = subprocess.run(["patch", "-p1", "-N", "-s"], cwd=target / directory, input=text,
                              capture_output=True, text=True)
        if done.returncode:
            raise AssertionError(f"{patch_name} did not apply: {done.stdout}{done.stderr}")
    return target / KOREADER


def stub(directory, name, body):
    path = directory / name
    path.write_text("#!/bin/sh\n" + body + "\n")
    path.chmod(0o755)


class Device:
    """A fake radio: /dev/wmtWifi answers from a queue, the interface appears on cue."""

    def __init__(self, tmp, writes, appears_after_sleeps=None, supplicant_alive=0):
        self.tmp = tmp
        self.bin = tmp / "bin"
        self.net = tmp / "net"
        self.fault = tmp / "fault"
        self.off_failed = tmp / "off-failed"
        self.off_recovered = tmp / "off-recovered"
        self.deaf = tmp / "deaf"
        self.radio_log_state = tmp / "radio-log-state"
        self.tool = tmp / "tools.sh"
        self.log = tmp / "log"
        for folder in (self.bin, self.net):
            folder.mkdir(parents=True, exist_ok=True)
        (tmp / "writes").write_text("".join(f"{result}\n" for result in writes))
        (tmp / "sleeps").write_text("0\n")
        (tmp / "alive").write_text(f"{supplicant_alive}\n")
        appear = ":" if appears_after_sleeps is None else (
            f'[ "$n" -ge {appears_after_sleeps} ] && mkdir -p "{self.net}/wlan0"')
        clock = (f'n=$(cat "{tmp}/sleeps"); n=$((n + 1)); echo "$n" >"{tmp}/sleeps"; '
                 f'echo "$(basename "$0") $1" >>"{self.log}"; {appear}; exit 0')
        stub(self.bin, "sleep", clock)
        stub(self.bin, "usleep", clock)
        # pkill -0 wpa_supplicant: alive for the first N checks.
        stub(self.bin, "pkill", f'n=$(cat "{tmp}/alive"); [ "$n" -gt 0 ] || exit 1; '
                                f'echo $((n - 1)) >"{tmp}/alive"; echo "pkill $*" >>"{self.log}"; exit 0')

    def fake_helper(self, helper_text, radio_log_limit=None):
        """The helper with every device path pointed at this fake device."""
        fake_write = (f'wmt_write() {{\n    echo "write $1" >>"{self.log}"\n'
                      f'    result=$(head -n 1 "{self.tmp}/writes"); sed -i.bak 1d "{self.tmp}/writes"\n'
                      f'    [ "$result" = late ] && return 0\n'
                      f'    [ "$result" = ok ] && {{ [ "$1" = 0 ] || mkdir -p "{self.net}/wlan0"; return 0; }}\n'
                      f'    echo "echo: write error: Input/output error" >&2; return 1\n}}')
        original = 'wmt_write() {\n    echo "${1}" >/dev/wmtWifi\n}'
        assert helper_text.count(original) == 1, "wmt_write changed; update the fake"
        text = helper_text.replace(original, fake_write)
        text = (text.replace("/sys/class/net/", f"{self.net}/").replace(FAULT, str(self.fault))
                .replace(OFF_FAILED, str(self.off_failed)).replace(OFF_RECOVERED, str(self.off_recovered))
                .replace(DEAF, str(self.deaf))
                .replace(RADIO_LOG_STATE, str(self.radio_log_state))
                .replace(RADIO_LOG_TOOL, str(self.tool)))
        # The radio log's watcher waits in real time: the fake sleep above is the radio's clock.
        assert text.count('(sleep "$3"; kill "$job")') == 1, "radio log watcher changed; update the fake"
        text = text.replace('(sleep "$3"; kill "$job")', '(/bin/sleep "$3"; kill "$job")')
        if radio_log_limit is not None:
            assert text.count("RADIO_LOG_LIMIT=20\n") == 1
            text = text.replace("RADIO_LOG_LIMIT=20\n", f"RADIO_LOG_LIMIT={radio_log_limit}\n")
        code = "\n".join(line for line in text.splitlines() if not line.lstrip().startswith("#"))
        # The fake device itself may live under /tmp (Linux runners): mask it first.
        code = code.replace(str(self.tmp), "<fake>").replace("/dev/null", "<null>")
        for device_path in ("/dev/", "/sys/", "/tmp/", "/mnt/"):
            assert device_path not in code, f"unredirected {device_path} in the helper"
        return text

    def run(self, script, *args, cwd=None, env=None):
        environment = dict(os.environ, PATH=f"{self.bin}:{os.environ['PATH']}", INTERFACE="wlan0", **(env or {}))
        return subprocess.run([SHELL_BIN, str(script), *args], cwd=cwd, env=environment,
                              capture_output=True, text=True, timeout=30)

    def events(self):
        return self.log.read_text().splitlines() if self.log.exists() else []


class CoreTree(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls._tmp = tempfile.TemporaryDirectory()
        cls.core = stage_core(Path(cls._tmp.name) / "stage")
        cls.helper = (cls.core / "wmt-wifi-power.sh").read_text()

    @classmethod
    def tearDownClass(cls):
        cls._tmp.cleanup()


class PowerHelperTest(CoreTree):
    """wmt-wifi-power.sh: bounded, checked writes and the fault marker."""

    def helper_run(self, tmp, mode, writes, appears_after_sleeps=None, alive=0, stale_fault=False,
                   off_failed=False, off_recovered=False):
        device = Device(tmp, writes, appears_after_sleeps, alive)
        if stale_fault:
            device.fault.write_text("")
        if off_failed:
            device.off_failed.write_text("")
        if off_recovered:
            device.off_recovered.write_text("")
        script = tmp / "wmt-wifi-power.sh"
        script.write_text(device.fake_helper(self.helper))
        done = device.run(script, mode)
        return done, device

    def test_power_on_ok_clears_stale_fault(self):
        with tempfile.TemporaryDirectory() as tmp:
            done, device = self.helper_run(Path(tmp), "on", ["ok"], stale_fault=True)
            self.assertEqual(done.returncode, 0, done.stderr)
            self.assertEqual(device.events(), ["write 1"])
            self.assertFalse(device.fault.exists())

    def test_failed_write_then_interface_counts_as_on(self):
        with tempfile.TemporaryDirectory() as tmp:
            done, device = self.helper_run(Path(tmp), "on", ["eio"], appears_after_sleeps=1)
            self.assertEqual(done.returncode, 0, done.stderr)
            self.assertEqual(device.events(), ["write 1", "sleep 1"])
            self.assertFalse(device.fault.exists())

    def test_retry_succeeds(self):
        with tempfile.TemporaryDirectory() as tmp:
            done, device = self.helper_run(Path(tmp), "on", ["eio", "ok"])
            self.assertEqual(done.returncode, 0, done.stderr)
            self.assertEqual(device.events(), ["write 1", "sleep 1", "write 1"])
            self.assertIn("retrying once", done.stderr)
            self.assertFalse(device.fault.exists())

    def test_wedged_radio_records_fault_and_stops(self):
        with tempfile.TemporaryDirectory() as tmp:
            done, device = self.helper_run(Path(tmp), "on", ["eio", "eio", "ok"])
            self.assertEqual(done.returncode, 3)
            # Two writes and two one-second waits, then it gives up.
            self.assertEqual(device.events(), ["write 1", "sleep 1", "write 1", "sleep 1"])
            self.assertTrue(device.fault.exists())
            self.assertIn("needs a restart", done.stderr)

    def test_power_off_waits_for_supplicant_bounded(self):
        with tempfile.TemporaryDirectory() as tmp:
            done, device = self.helper_run(Path(tmp), "off", ["ok"], alive=2)
            self.assertEqual(done.returncode, 0, done.stderr)
            self.assertEqual(device.events(), ["pkill -0 wpa_supplicant", "usleep 250000",
                                               "pkill -0 wpa_supplicant", "usleep 250000", "write 0"])
        with tempfile.TemporaryDirectory() as tmp:
            done, device = self.helper_run(Path(tmp), "off", ["ok"], alive=99)
            self.assertEqual(done.returncode, 0, done.stderr)
            events = device.events()
            self.assertEqual(events.count("usleep 250000"), 12)  # 3 s at most
            self.assertEqual(events[-1], "write 0")

    def test_power_off_retry_and_failure(self):
        with tempfile.TemporaryDirectory() as tmp:
            done, device = self.helper_run(Path(tmp), "off", ["eio", "ok"])
            self.assertEqual(done.returncode, 0, done.stderr)
            self.assertEqual(device.events(), ["write 0", "sleep 1", "write 0"])
            self.assertFalse(device.fault.exists())
        with tempfile.TemporaryDirectory() as tmp:
            done, device = self.helper_run(Path(tmp), "off", ["eio", "eio", "ok"])
            self.assertEqual(done.returncode, 2)
            self.assertEqual(device.events(), ["write 0", "sleep 1", "write 0"])
            # Recorded for the next power-on, which repeats the off first.
            self.assertTrue(device.off_failed.exists())
            self.assertFalse(device.fault.exists())
        with tempfile.TemporaryDirectory() as tmp:
            done, device = self.helper_run(Path(tmp), "off", ["ok"], off_failed=True, off_recovered=True)
            self.assertEqual(done.returncode, 0, done.stderr)
            self.assertFalse(device.off_failed.exists())
            self.assertFalse(device.off_recovered.exists())
        # A new failed off supersedes the evidence of an earlier one.
        with tempfile.TemporaryDirectory() as tmp:
            done, device = self.helper_run(Path(tmp), "off", ["eio", "eio"], off_recovered=True)
            self.assertEqual(done.returncode, 2)
            self.assertTrue(device.off_failed.exists())
            self.assertFalse(device.off_recovered.exists())

    def test_power_on_after_failed_off_repeats_the_off(self):
        # The driver still counts Wi-Fi as on, so "1" alone would be a silent no-op.
        with tempfile.TemporaryDirectory() as tmp:
            done, device = self.helper_run(Path(tmp), "on", ["ok", "ok"], off_failed=True)
            self.assertEqual(done.returncode, 0, done.stderr)
            self.assertEqual(device.events(), ["write 0", "write 1"])
            self.assertFalse(device.off_failed.exists())
            self.assertFalse(device.fault.exists())
            # Kept until enable-wifi.sh knows whether wlan0 registered.
            self.assertTrue(device.off_recovered.exists())
        # Only this power-on's own repeated off counts: a leftover goes.
        with tempfile.TemporaryDirectory() as tmp:
            done, device = self.helper_run(Path(tmp), "on", ["ok"], off_recovered=True)
            self.assertEqual(done.returncode, 0, done.stderr)
            self.assertFalse(device.off_recovered.exists())
        with tempfile.TemporaryDirectory() as tmp:
            done, device = self.helper_run(Path(tmp), "on", ["eio", "ok"], off_failed=True)
            self.assertEqual(done.returncode, 3)
            self.assertEqual(device.events(), ["write 0"])
            self.assertTrue(device.fault.exists())

    def test_unregistered(self):
        with tempfile.TemporaryDirectory() as tmp:
            done, device = self.helper_run(Path(tmp), "unregistered", [])
            self.assertEqual((done.returncode, device.events()), (1, []))
            self.assertFalse(device.fault.exists())
        with tempfile.TemporaryDirectory() as tmp:
            done, device = self.helper_run(Path(tmp), "unregistered", [], off_failed=True)
            self.assertEqual((done.returncode, device.events()), (3, []))
            self.assertTrue(device.fault.exists())
        # The power-on that repeated a failed off: the same fault.
        with tempfile.TemporaryDirectory() as tmp:
            done, device = self.helper_run(Path(tmp), "unregistered", [], off_recovered=True)
            self.assertEqual((done.returncode, device.events()), (3, []))
            self.assertTrue(device.fault.exists())
            self.assertFalse(device.off_recovered.exists())

    def test_registered(self):
        with tempfile.TemporaryDirectory() as tmp:
            done, device = self.helper_run(Path(tmp), "registered", [], off_recovered=True)
            self.assertEqual((done.returncode, device.events()), (0, []))
            self.assertFalse(device.off_recovered.exists())
            self.assertFalse(device.fault.exists())

    def test_deaf(self):
        # Fern's quiet connection found wlan0 registered but its scan never finished.
        with tempfile.TemporaryDirectory() as tmp:
            done, device = self.helper_run(Path(tmp), "deaf", [])
            self.assertEqual((done.returncode, device.events()), (3, []))
            self.assertTrue(device.deaf.exists())
            self.assertFalse(device.fault.exists())
            self.assertIn("scan never finished; Wi-Fi needs a restart", done.stderr)
        # A power cycle of the Wi-Fi function didn't clear it on the Kobo: "on" keeps it.
        with tempfile.TemporaryDirectory() as tmp:
            device = Device(Path(tmp), ["ok"])
            device.deaf.write_text("")
            script = Path(tmp) / "wmt-wifi-power.sh"
            script.write_text(device.fake_helper(self.helper))
            self.assertEqual(device.run(script, "on").returncode, 0)
            self.assertTrue(device.deaf.exists())

    def test_usage(self):
        with tempfile.TemporaryDirectory() as tmp:
            done, device = self.helper_run(Path(tmp), "toggle", [])
            self.assertEqual((done.returncode, device.events()), (1, []))


class RadioLogAutoSaveTest(CoreTree):
    """wmt-wifi-power.sh saves a radio log by itself when it first records a fault."""

    TOOLS = {
        # The tool always exits 0 and says on its first line whether it saved.
        "ok": 'sleep 1\necho "Saved radio-log-20261210-120000.txt in .adds/fern-tools: 10 kernel lines."',
        "fail": 'echo "Could not save the radio log. Check the free storage."',
        "stuck": "sleep 30",
    }

    def run_helper(self, tmp, mode, writes, tool="ok", stale_fault=False, off_failed=False, state=None,
                   limit=None):
        device = Device(tmp, writes)
        if stale_fault:
            device.fault.write_text("")
        if off_failed:
            device.off_failed.write_text("")
        if state:
            device.radio_log_state.write_text(state + "\n")
        if tool:
            device.tool.write_text(f'echo "$*" >>"{tmp}/tool-calls"\n{self.TOOLS[tool]}\n')
        script = tmp / "wmt-wifi-power.sh"
        script.write_text(device.fake_helper(self.helper, limit))
        started = time.monotonic()
        done = device.run(script, mode)
        return done, device, time.monotonic() - started

    def state_after(self, device, seconds=10):
        # The save runs on after the helper has exited: wait for its result.
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            state = device.radio_log_state.read_text().strip() if device.radio_log_state.exists() else None
            if state != "running":
                return state
            time.sleep(0.1)
        return "running"

    def calls(self, tmp):
        path = tmp / "tool-calls"
        return path.read_text().splitlines() if path.exists() else []

    def test_first_fault_saves_in_the_background(self):
        with tempfile.TemporaryDirectory() as name:
            tmp = Path(name)
            done, device, elapsed = self.run_helper(tmp, "on", ["eio", "eio"])
            self.assertEqual(done.returncode, 3)
            self.assertTrue(device.fault.exists())
            self.assertIn("saving a radio log in the background", done.stderr)
            # The caller (enable-wifi.sh, the Wi-Fi worker, the UI) never waits for the tool.
            self.assertLess(elapsed, 1)
            self.assertEqual(device.radio_log_state.read_text().strip(), "running")
            self.assertEqual(self.state_after(device), "saved")
            self.assertEqual(self.calls(tmp), ["radio-log"])
            self.assertFalse((tmp / "radio-log-state.out").exists())

    def test_unregistered_fault_saves_too(self):
        with tempfile.TemporaryDirectory() as name:
            tmp = Path(name)
            done, device, _ = self.run_helper(tmp, "unregistered", [], off_failed=True)
            self.assertEqual(done.returncode, 3)
            self.assertEqual(self.state_after(device), "saved")
            self.assertEqual(self.calls(tmp), ["radio-log"])

    def test_known_fault_saves_nothing_more(self):
        with tempfile.TemporaryDirectory() as name:
            tmp = Path(name)
            done, device, _ = self.run_helper(tmp, "on", ["eio", "eio"], stale_fault=True, state="saved")
            self.assertEqual(done.returncode, 3)
            self.assertNotIn("radio log", done.stderr)
            time.sleep(0.5)
            self.assertEqual(self.calls(tmp), [])
            self.assertEqual(device.radio_log_state.read_text().strip(), "saved")

    def test_new_fault_replaces_an_old_state(self):
        with tempfile.TemporaryDirectory() as name:
            tmp = Path(name)
            done, device, _ = self.run_helper(tmp, "on", ["eio", "eio"], state="failed")
            self.assertEqual(done.returncode, 3)
            self.assertEqual(self.state_after(device), "saved")
            self.assertEqual(self.calls(tmp), ["radio-log"])

    def test_missing_tools_save_nothing(self):
        with tempfile.TemporaryDirectory() as name:
            tmp = Path(name)
            done, device, _ = self.run_helper(tmp, "on", ["eio", "eio"], tool=None, state="saved")
            self.assertEqual(done.returncode, 3)
            self.assertIn("no radio log saved: the Fern tools are not installed", done.stderr)
            self.assertFalse(device.radio_log_state.exists())

    def test_failed_save_is_recorded(self):
        with tempfile.TemporaryDirectory() as name:
            tmp = Path(name)
            done, device, _ = self.run_helper(tmp, "on", ["eio", "eio"], tool="fail")
            self.assertEqual(done.returncode, 3)
            self.assertEqual(self.state_after(device), "failed")

    def test_stuck_save_is_stopped(self):
        with tempfile.TemporaryDirectory() as name:
            tmp = Path(name)
            started = time.monotonic()
            done, device, elapsed = self.run_helper(tmp, "on", ["eio", "eio"], tool="stuck", limit=1)
            self.assertEqual(done.returncode, 3)
            self.assertLess(elapsed, 1)
            self.assertEqual(self.state_after(device), "failed")
            self.assertLess(time.monotonic() - started, 6)

    def test_deaf_radio_saves_once(self):
        with tempfile.TemporaryDirectory() as name:
            tmp = Path(name)
            done, device, elapsed = self.run_helper(tmp, "deaf", [])
            self.assertEqual(done.returncode, 3)
            self.assertLess(elapsed, 1)
            self.assertEqual(self.state_after(device), "saved")
            self.assertEqual(self.calls(tmp), ["radio-log"])
            # Recorded already: nothing more.
            done = device.run(tmp / "wmt-wifi-power.sh", "deaf")
            self.assertEqual(done.returncode, 3)
            time.sleep(0.5)
            self.assertEqual(self.calls(tmp), ["radio-log"])

    def test_deaf_radio_keeps_its_log_across_a_power_on(self):
        # 11.5 Y5: a Wi-Fi On that powers the radio without connecting used to clear the log
        # state but not the deaf marker, so the next wake saved a second log for one fault.
        with tempfile.TemporaryDirectory() as name:
            tmp = Path(name)
            done, device, _ = self.run_helper(tmp, "deaf", ["ok"])
            self.assertEqual(self.state_after(device), "saved")
            done = device.run(tmp / "wmt-wifi-power.sh", "on")
            self.assertEqual(done.returncode, 0, done.stderr)
            self.assertTrue(device.deaf.exists())
            self.assertEqual(device.radio_log_state.read_text().strip(), "saved")
            self.assertEqual(self.calls(tmp), ["radio-log"])

    def test_power_on_clears_the_state(self):
        with tempfile.TemporaryDirectory() as name:
            tmp = Path(name)
            done, device, _ = self.run_helper(tmp, "on", ["ok"], stale_fault=True, state="saved")
            self.assertEqual(done.returncode, 0, done.stderr)
            self.assertFalse(device.fault.exists())
            self.assertFalse(device.radio_log_state.exists())
            self.assertEqual(self.calls(tmp), [])


class EnableScriptTest(CoreTree):
    """The patched enable-wifi.sh --monza-manual with the fake radio."""

    def enable(self, tmp, writes, appears_after_sleeps=None, manual=True, off_failed=False, off_recovered=False):
        device = Device(tmp, writes, appears_after_sleeps)
        if off_failed:
            device.off_failed.write_text("")
        if off_recovered:
            device.off_recovered.write_text("")
        work = tmp / "koreader"
        work.mkdir()
        (work / "wmt-wifi-power.sh").write_text(device.fake_helper(self.helper))
        (work / "wmt-wifi-power.sh").chmod(0o755)
        modules = tmp / "modules"
        modules.write_text("wmt_drv 1 0\nwmt_chrdev_wifi 1 0\nwmt_cdev_bt 1 0\nwlan_drv_gen4m 1 0\n")
        sockets = tmp / "wpa"
        sockets.mkdir()
        text = (self.core / "enable-wifi.sh").read_text()
        for device_path, host in (("/proc/modules", modules), ("/proc/driver/wmt_dbg", tmp / "wmt_dbg"),
                                  ("/sys/class/net/", f"{device.net}/"), ("/var/run/wpa_supplicant", sockets),
                                  ("/mnt/onboard/.kobo/wpa_supplicant.conf", tmp / "absent.conf"),
                                  ('for fd in /proc/"$$"/fd/*; do', "for fd in; do")):
            self.assertIn(device_path, text)
            text = text.replace(device_path, str(host))
        self.assertIn("echo 1 >/dev/wmtWifi", text)  # the stock path stays for other callers
        for name in ("insmod", "ifconfig"):
            stub(device.bin, name, f'echo "{name} $*" >>"{device.log}"')
        stub(device.bin, "wpa_supplicant", f'echo "wpa_supplicant" >>"{device.log}"')
        stub(device.bin, "wpa_cli", "echo PONG")
        socket = sockets / "wlan0"
        script = work / "enable-wifi.sh"
        script.write_text(text)
        env = {"WIFI_MODULE": "wlan_drv_gen4m", "PLATFORM": "mt8113t-ntx"}
        # [ -S ] needs a real socket; the test only checks it is reached.
        done = device.run(script, *(["--monza-manual"] if manual else []), cwd=work, env=env)
        return done, device, socket

    def test_wedged_radio_exits_3_before_supplicant(self):
        with tempfile.TemporaryDirectory() as tmp:
            done, device, _ = self.enable(Path(tmp), ["eio", "eio"])
            self.assertEqual(done.returncode, 3, done.stderr)
            events = device.events()
            self.assertNotIn("wpa_supplicant", events)
            self.assertFalse(any(event.startswith("ifconfig") for event in events))
            self.assertTrue(device.fault.exists())
            self.assertEqual(sum(event == "write 1" for event in events), 2)

    def test_slow_interface_gets_five_seconds(self):
        # Power-on succeeds but registration lags (as after the refused suspends). Three
        # sleeps precede the poll; the interface shows up on the tenth 250 ms poll.
        with tempfile.TemporaryDirectory() as tmp:
            done, device, _ = self.enable(Path(tmp), ["late"], appears_after_sleeps=13)
            self.assertIn("wpa_supplicant", device.events(), done.stderr)
            self.assertNotIn("did not come up", done.stderr)
            # The fake supplicant has no control socket, so the PING check reports it.
            self.assertEqual(done.returncode, 1)
            self.assertIn("did not answer PING", done.stderr)

    def test_missing_interface_gives_up_after_five_seconds(self):
        with tempfile.TemporaryDirectory() as tmp:
            done, device, _ = self.enable(Path(tmp), ["late"])
            self.assertEqual(done.returncode, 1)
            self.assertIn("did not come up", done.stderr)
            self.assertNotIn("wpa_supplicant", device.events())
            self.assertEqual(device.events().count("usleep 250000"), 1 + 20)
            self.assertFalse(device.fault.exists())
            self.assertFalse(device.off_recovered.exists())

    def test_leftover_off_evidence_never_makes_a_fault(self):
        # A bring-up stopped between its power-on and the interface check (a killed worker)
        # can leave the evidence behind. A later ordinary failure stays ordinary: exit 1, no
        # fault marker, so no restart notice and no automatic restart.
        with tempfile.TemporaryDirectory() as tmp:
            done, device, _ = self.enable(Path(tmp), ["late"], off_recovered=True)
            self.assertEqual(done.returncode, 1, done.stderr)
            self.assertIn("did not come up", done.stderr)
            self.assertFalse(device.fault.exists())
            self.assertFalse(device.off_recovered.exists())

    def test_failed_off_before_enable(self):
        # The earlier exit's power-off failed twice; this bring-up repeats the off first.
        with tempfile.TemporaryDirectory() as tmp:
            done, device, _ = self.enable(Path(tmp), ["ok", "ok"], off_failed=True)
            writes = [event for event in device.events() if event.startswith("write ")]
            self.assertEqual(writes, ["write 0", "write 1"])
            self.assertIn("wpa_supplicant", device.events(), done.stderr)
            self.assertFalse(device.off_failed.exists())
            # wlan0 registered: nothing is left that a later failure could count.
            self.assertFalse(device.off_recovered.exists())
            self.assertFalse(device.fault.exists())
        # Still failing: a recorded fault, no supplicant.
        with tempfile.TemporaryDirectory() as tmp:
            done, device, _ = self.enable(Path(tmp), ["eio"], off_failed=True)
            self.assertEqual(done.returncode, 3)
            self.assertNotIn("wpa_supplicant", device.events())
            self.assertTrue(device.fault.exists())

    def test_failed_off_then_interface_never_registers(self):
        # docs/wifi-radio.md, Interface wait: the repeated "0" and the "1" both succeed, but
        # wlan0 never registers. That is the same fault (exit 3, marker recorded).
        with tempfile.TemporaryDirectory() as tmp:
            done, device, _ = self.enable(Path(tmp), ["ok", "late"], off_failed=True)
            writes = [event for event in device.events() if event.startswith("write ")]
            self.assertEqual(writes, ["write 0", "write 1"])
            self.assertIn("did not come up", done.stderr)
            self.assertNotIn("wpa_supplicant", device.events())
            self.assertTrue(device.fault.exists(), f"no fault marker (exit {done.returncode})")
            self.assertEqual(done.returncode, 3, done.stderr)
            self.assertFalse(device.off_failed.exists() or device.off_recovered.exists())


class PatchedFilesTest(CoreTree):
    """Call sites in the staged core files, and the package lists."""

    def test_call_sites(self):
        enable = (self.core / "enable-wifi.sh").read_text()
        self.assertIn('./wmt-wifi-power.sh on || exit $?', enable)
        self.assertIn("./wmt-wifi-power.sh unregistered\n        exit $?", enable)
        self.assertIn("    fi\n    # Registered: an earlier failed power-off no longer matters.\n"
                      "    ./wmt-wifi-power.sh registered\nelse", enable)
        self.assertIn('[ "${attempts}" -lt 20 ]', enable)
        disable = (self.core / "disable-wifi.sh").read_text()
        self.assertIn("./wmt-wifi-power.sh off", disable)
        self.assertNotIn("echo 0 >/dev/wmtWifi", disable)
        nickel = (self.core / "nickel.sh").read_text()
        self.assertIn('"${KOREADER_DIR}"/wmt-wifi-power.sh off', nickel)
        self.assertNotIn("echo 0 >/dev/wmtWifi", nickel)
        self.assertIn("obtain-ip.sh wmt-wifi-power.sh", nickel)

    def test_package_lists(self):
        self.assertIn("wmt-wifi-power.sh", build.CORE_NEW)
        self.assertEqual(build.sha256_file(STOCK / "disable-wifi.sh"), build.CORE_STOCK["disable-wifi.sh"])
        # The radio patch, then the restart patch, after every other Wi-Fi patch they build on.
        names = [entry[0] for entry in build.CORE_PATCHES]
        radio = names.index("patches/koreader-v2026.07.1-wifi-radio-fault.patch")
        self.assertEqual(names[radio + 1], "patches/koreader-v2026.07.1-wifi-auto-restart.patch")
        for earlier in ("monza-manual-wifi", "wifi-launch-trace", "quiet-wake"):
            self.assertLess(names.index(f"patches/koreader-v2026.07.1-{earlier}.patch"), radio)
        # The bug fixes build on the radio log patch, the last of those.
        fixes = names.index("patches/koreader-v2026.07.1-wifi-fixes.patch")
        self.assertEqual(names[fixes - 1], "patches/koreader-v2026.07.1-radio-log-autosave.patch")


class DashRerunTest(unittest.TestCase):
    """The shell tests again under /bin/dash, closer to the Kobo's BusyBox ash."""

    def test_shell_tests_under_dash(self):
        if os.environ.get("TEST_SH"):
            self.skipTest("this run already picked its shell")
        if not os.access("/bin/dash", os.X_OK):
            self.skipTest("no /bin/dash")
        done = subprocess.run([sys.executable, "-B", __file__, str(ROOT), str(STOCK),
                               "PowerHelperTest", "RadioLogAutoSaveTest", "EnableScriptTest"],
                              env=dict(os.environ, TEST_SH="/bin/dash"), capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stderr[-3000:])
        self.assertIn("OK", done.stderr)


def luajit():
    # As run-host.sh: the pinned build from LUAJIT, nothing machine-local.
    candidate = os.environ.get("LUAJIT")
    if candidate and os.access(candidate, os.X_OK):
        return candidate


LUA_HARNESS = r'''
local core, stock, scenario, settings_out, work, options = ...
-- "auto" scenarios: the automatic restart. Options, comma-separated, set up the session.
local has = {}
for option in (options or ""):gmatch("[^,]+") do has[option] = true end
local auto = scenario == "auto"
local now = 0              -- seconds on the monotonic clock
local kernel_slept = has.earliersleep and 120 or 0 -- seconds the kernel slept: the boot-time
                           -- clock is now + this ("earliersleep": 120 s before this session's sleep)
-- The clocks as stock time.lua reads them: one buffer for every read, and the read's result
-- ignored, so a failed read returns the clock read before it (11.5 Y15). "clockfail": the
-- monotonic read when the Kobo goes to sleep fails.
local clock_buffer = 0
local fail_monotonic = false
local function read_clock(clock)
    if clock == "monotonic" and fail_monotonic then
        fail_monotonic = false
        return nil
    end
    clock_buffer = clock == "boottime" and now + kernel_slept or now
    return clock_buffer
end
local real_getenv = os.getenv
os.getenv = function(name)
    if name == "FERN_HOME_LAUNCH" then return has.home and "1" or nil end
    return real_getenv(name)
end
package.path = core .. "/frontend/?.lua;" .. stock .. "/frontend/?.lua;" .. package.path
local ffi = require("ffi")
ffi.cdef[[
int kill(int pid, int sig);
int waitpid(int pid, int *status, int options);
int setpgid(int pid, int pgid);
int fork(void);
void _exit(int status);
static const int WNOHANG = 1;
static const int EINTR = 4;
static const int PROT_READ = 1, PROT_WRITE = 2, MAP_SHARED = 1;
void *mmap(void *, size_t, int, int, int, int64_t);
int munmap(void *, size_t);
]]
ffi.cdef("static const int MAP_ANONYMOUS = " .. (ffi.os == "OSX" and "4096" or "32") .. ";")
local C = ffi.C
local out = {}
local function note(s) out[#out + 1] = s end
local fault = false        -- /tmp/fern-wifi-radio-fault, as wmt-wifi-power.sh writes it
local deaf = false         -- /tmp/fern-wifi-radio-deaf (wmt-wifi-power.sh deaf)
local wifi_on = false      -- wlan0 present
local connected = false
local worker_exit = 1      -- exit status of background workers (real forked children)
local settings = { wifi_was_on = not (auto and has.wifioff), wifi_enable_action = "turn_on",
                   auto_restore_wifi = scenario == "startup-fault" or scenario == "background-fault" or auto }
if has.explicitoff then settings.fern_wifi_user_off = true end
G_reader_settings = {
    readSetting = function(_, k) return settings[k] end,
    isTrue = function(_, k) return settings[k] == true end,
    makeTrue = function(_, k) settings[k] = true end,
    makeFalse = function(_, k) settings[k] = false end,
    delSetting = function(_, k) settings[k] = nil end,
    has = function(_, k) return settings[k] ~= nil end,
    flush = function() note("flush reader settings") end,
}
G_defaults = { readSetting = function() end }
local function file_exists(path)
    local f = io.open(path, "rb")
    if f then f:close() end
    return f ~= nil
end
local real_open = io.open
local paths = {}
local state_path, state_reads = nil, 0
local scheduled, later = {}, {}
local input_hooks = {}     -- UIManager.event_hook's InputEvent: once per input batch
local function page_turn()
    note("page turn")
    for _, f in ipairs(input_hooks) do f() end
end
io.open = function(path, mode)
    if mode == "wb" and paths[path] then note("write " .. paths[path]) end
    if path == state_path then
        -- wmt-wifi-power.sh's radio log, still running: it ends after a few checks, or
        -- never ("autosave-stuck", where the restart's 9 s pass instead).
        state_reads = state_reads + 1
        if has.autosaving and state_reads == 3 then
            local f = real_open(path, "wb"); f:write("saved\n"); f:close()
        elseif has["autosave-stuck"] and state_reads == 5 then
            for _, f in ipairs(later) do scheduled[#scheduled + 1] = f end
            later = {}
        end
    end
    return real_open(path, mode)
end
local real_execute = os.execute
os.execute = function(command)
    if command == "sync" then note("sync"); return 0 end
    return real_execute(command)
end
local real_remove = os.remove
os.remove = function(path)
    if path == "/tmp/fern-wifi-radio-fault" then fault = false; note("remove fault"); return true end
    if path == "/tmp/fern-wifi-radio-deaf" then deaf = false; note("remove deaf"); return true end
    if path == "/tmp/fern-wifi-radio-log" then note("remove radio log state"); return true end
    return real_remove(path)
end
local function inert()
    return setmetatable({}, { __index = function(t, k) local f = function() end; rawset(t, k, f); return f end })
end
local zeromqs = {}        -- UIManager:insertZMQ's message queues
local function drain(limit)
    for _ = 1, limit or 50 do
        local f = table.remove(scheduled, 1)
        if not f then
            -- Nothing due: the loop runs its message queues, then polls input (stock handleInput).
            if not zeromqs[1] then return end
            for _, zeromq in ipairs({ unpack(zeromqs) }) do
                for _ in zeromq.waitEvent, zeromq do end
            end
            f = table.remove(scheduled, 1)
            if not f then return end
        end
        f()
    end
end
local nm
local UIManager = {
    show = function(_, w)
        if w and w.text then note("show " .. tostring(w.text)) end
        if has.tapduring and w and w.text == "Wi-Fi isn’t responding. Restarting the Kobo…" then
            -- The user taps the notice away and taps Wi-Fi On while the radio log is saved.
            table.insert(scheduled, 1, function() note("tap"); nm:enableWifi(nil, true) end)
        end
        if has.usedduring and w and w.text == "Wi-Fi isn’t responding. Restarting the Kobo…" then
            -- The reader turns a page while the radio log is saved.
            table.insert(scheduled, 1, page_turn)
        end
    end,
    scheduleIn = function(_, s, f)
        -- Auto scenarios: a long timer (the radio log's fallback, connectFor's limit) runs
        -- only once the short work in flight has settled, as it would in real time.
        if auto and s >= 5 then later[#later + 1] = f else scheduled[#scheduled + 1] = f end
    end,
    nextTick = function(_, f) scheduled[#scheduled + 1] = f end,
    insertZMQ = function(_, zeromq) zeromqs[#zeromqs + 1] = zeromq; return zeromq end,
    removeZMQ = function(_, zeromq)
        for i = #zeromqs, 1, -1 do if zeromqs[i] == zeromq then table.remove(zeromqs, i) end end
    end,
    unschedule = function(_, f)
        for _, list in ipairs{ scheduled, later } do
            for i = #list, 1, -1 do if list[i] == f then table.remove(list, i) end end
        end
    end,
    broadcastEvent = function(_, e) note("event " .. tostring(e and e.name)) end,
    topdown_widgets_iter = function() return function() end end,
    close = function(_, w) if auto and w and w.text then note("close " .. tostring(w.text)) end end,
    forceRePaint = function() end, setDirty = function() end,
    flushSettings = function() note("flush settings") end,
    event_hook = {
        register = function(_, name, f) if name == "InputEvent" then input_hooks[#input_hooks + 1] = f end end,
        unregister = function() end,
    },
}
UIManager.reboot_action = function()
    note("reboot radio-log=" .. tostring(file_exists(work .. "/radio-log.calls")))
end
package.loaded["ui/uimanager"] = UIManager
package.loaded["ui/event"] = { new = function(_, name) return { name = name } end }
package.loaded["libs/libkoreader-lfs"] = { attributes = function(path, what)
    if path == "/tmp/fern-wifi-radio-fault" then return fault and "file" or nil end
    if path == "/tmp/fern-wifi-radio-deaf" then return deaf and "file" or nil end
    if what == "modification" and path == state_path and file_exists(path) then
        -- A save left "running" by a caller killed half a minute ago, or a fresh one.
        return has["autosave-stale"] and os.time() - 30 or os.time()
    end
    if path:sub(1, 1) == "/" and path:sub(1, #work) == work and file_exists(path) then return "file" end
end }
-- Read-along as the audiobook plugin exposes it.
local function narrate(paused)
    package.loaded["apps/reader/readerui"] = { instance = { audiobook = { media_engine = {
        isPlaying = function() return true end, isPaused = function() return paused end } } } }
end
if auto then
    -- The restart's decisions, as the crash log shows them.
    local function log(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
        note("log " .. table.concat(parts, " "))
    end
    package.loaded["logger"] = { info = log, warn = log, dbg = function() end, err = log }
else
    package.loaded["logger"] = inert()
end
package.loaded["ui/time"] = { monotonic = function() return read_clock("monotonic") or clock_buffer end,
    s = function(x) return x end, boottime_or_realtime = function() return read_clock("boottime") or clock_buffer end }
package.loaded["gettext"] = function(s) return s end
package.loaded["ffi/posix_h"] = true
-- Workers exit at once with worker_exit; the radio log worker really runs its command.
local run_next_worker = false
package.loaded["ffi/util"] = { template = function(s) return s end,
    runInSubProcess = function(work_function)
        note("worker")
        local run = run_next_worker
        run_next_worker = false
        local pid = C.fork()
        if pid == 0 then
            if run then work_function() end
            C._exit(worker_exit)
        end
        return pid
    end }
package.loaded["ui/widget/infomessage"] = { new = function(_, o) return o end }
for _, name in ipairs{ "ui/bidi", "ui/widget/confirmbox", "datastorage", "luasettings",
        "ui/widget/multiconfirmbox" } do
    package.loaded[name] = inert()
end
package.loaded["util"] = setmetatable({ fixUtf8 = function(s) return s end }, getmetatable(inert()))
local Device = {
    hasWifiRestore = function() return true end, hasWifiToggle = function() return true end,
    hasSeamlessWifiToggle = function() return true end, isKindle = function() return false end,
    hasWifiManager = function() return true end,
    total_suspend_time = 0,  -- grows only while the kernel really sleeps (Kobo:_doSuspend)
}
-- The synchronous bring-up (enable-wifi.sh): "fault" records a radio fault like
-- wmt-wifi-power.sh exit 3; "nonetwork" fails without one (no known network); "works"
-- connects.
local enable_result = "fault"
Device.initNetworkManager = function(_, nm)
    nm.isWifiOn = function() return wifi_on end
    nm.isConnected = function() return connected end
    nm.getNetworkInterfaceName = function() return "wlan0" end
    nm.getCurrentNetwork = function() return connected and { ["ssid"] = "test" } or nil end
    nm.turnOffWifi = function(_, cb) note("turnOff"); wifi_on, connected = false, false; if cb then cb() end end
    nm.turnOnWifi = function()
        note("enable attempt")
        if enable_result == "works" then wifi_on, connected = true, true; return true end
        if enable_result == "fault" then fault = true end
        return false
    end
    local QuietWifi = dofile(core .. "/frontend/ui/network/koboquietwifi.lua")
    -- Its own clock reads (11.5 Y15): the same clocks, nil when the read fails.
    QuietWifi.readClock = function(clock)
        return read_clock(clock == "CLOCK_BOOTTIME" and "boottime" or "monotonic")
    end
    if auto then
        local missing = work .. "/missing/"
        QuietWifi.restart_guard_path = (has["guard-fail"] and missing or work .. "/") .. "guard"
        QuietWifi.open_once_path = (has["flag-fail"] and missing or work .. "/") .. "open-fern-once"
        QuietWifi.restart_spent_path = work .. "/spent"
        QuietWifi.radio_log_tool = work .. "/tools.sh"
        QuietWifi.radio_log_state_path = work .. "/radio-log-state"
        state_path = QuietWifi.radio_log_state_path
        local state = has.autosaved and "saved"
            or (has.autosaving or has["autosave-stuck"] or has["autosave-stale"]) and "running"
            or has["autosave-failed"] and "failed"
        if state then
            local f = real_open(state_path, "wb"); f:write(state .. "\n"); f:close()
        end
        paths[QuietWifi.restart_guard_path] = "guard"
        paths[QuietWifi.open_once_path] = "flag"
        local start = QuietWifi.start
        QuietWifi.start = function(self, kind, ...)
            if kind == "radiolog" and has["narration-starts"] then
                narrate(false)            -- play tapped while the log is saved
            end
            if kind == "radiolog" and has["log-stuck"] then
                note("stuck worker")      -- a worker that is never reaped: its job never ends
                return true
            end
            run_next_worker = kind == "radiolog" or (kind == "connection" and has.checkprobe)
            return start(self, kind, ...)
        end
        if has.checkprobe then
            -- The connection worker records whether it may run the scan check.
            QuietWifi.connect = function(_, check_radio)
                local f = real_open(work .. "/connect.calls", "ab")
                f:write(tostring(check_radio), "\n")
                f:close()
            end
        end
    end
    nm.quietWifi = QuietWifi.new(nm, function()
        note("radio attempt"); return false
    end)
end
package.loaded["device"] = Device

-- NetworkListener (the Toggle Wi-Fi action) on top of the harness's manager.
local function listener()
    settings.auto_standby_timeout_seconds = -1
    package.loaded["ui/network/manager"] = nm
    package.loaded["ui/widget/eventlistener"] = { extend = function(_, o) return o end }
    package.loaded["ui/font"] = inert()
    return dofile(core .. "/frontend/ui/network/networklistener.lua")
end

local function save()
    local f = assert(io.open(settings_out, "w"))
    f:write("-- settings\nreturn ", require("dump")(settings), "\n")
    f:close()
end
local function checkpoint(label)
    save()
    note("checkpoint " .. label .. " " .. tostring(settings.wifi_was_on) .. " "
        .. tostring(settings.fern_wifi_user_off))
    -- The Python side reads settings_out at each checkpoint.
    io.write(table.concat(out, "\n"), "\n")
    io.flush()
    out = {}
    io.read("*l")
end
local function reap()
    -- Let forked workers exit before their poll runs.
    os.execute("sleep 0.2")
end
local function settle()
    for _ = 1, 100 do
        if #scheduled == 0 then
            if #later == 0 then return end
            scheduled[1] = table.remove(later, 1)   -- time passes
        end
        os.execute("sleep 0.05")
        drain(20)
    end
    error("still scheduled: " .. #scheduled)
end

if scenario == "startup-fault" then
    fault = true
    nm = dofile(core .. "/frontend/ui/network/manager.lua")
    note("scheduled " .. #scheduled)
    drain()
    nm.quietWifi:restore()           -- a later wake: still no attempt, no second notice
    note("scheduled " .. #scheduled)
elseif scenario == "background-fault" then
    -- A launch restore whose bring-up hits the wedge: enable-wifi.sh exits 3 and
    -- writes the marker inside the worker.
    nm = dofile(core .. "/frontend/ui/network/manager.lua")
    fault = true
    reap()
    drain()
    note("wifi_was_on " .. tostring(settings.wifi_was_on))
elseif scenario == "tap-fault" then
    nm = dofile(core .. "/frontend/ui/network/manager.lua")
    note("wifi_was_on " .. tostring(settings.wifi_was_on))
    nm:enableWifi(nil, true)
    note("wifi_was_on " .. tostring(settings.wifi_was_on))
elseif scenario == "ordered-wake" then
    nm = dofile(core .. "/frontend/ui/network/manager.lua")
    settings.auto_restore_wifi = true
    local q = nm.quietWifi
    local cycles, starts, callbacks, failures, restores = 0, 0, 0, 0, 0
    local action, powered, manual_off, worker = 0, true, false, nil
    local radio = {
        hasNativePulse = function() return not has.no_pulse end,
        supportsAutoReadAlongBluetooth = function() return true end,
        isPowered = function() assert(worker); return powered and not has.unpowered end,
        powerOff = function()
            assert(worker == "bluetooth" and manual_off)
            powered = false
            return true
        end, powerOnReadAlong = function() end,
        powerOn = function(_, wait)
            assert(worker == "bluetooth" and (not manual_off or has.on_after) and wait)
            restores = restores + 1
            powered = not has.restore_failed
            return powered
        end,
    }
    local player = {
        bt_manager = radio, _init_ok = true, _bt_off_for_sleep = "native",
        allowReadAlongBluetooth = function() return not (manual_off or has.held or has.disconnect and action > 0) end,
        bluetoothTurnedOffByUser = function() return manual_off end,
        currentReadAlongBluetoothAction = function() return action end,
        _powerOffRadio = function()
            assert(worker == "connection" and not wifi_on and not connected and powered and starts == 1)
            powered = false
            cycles = cycles + 1
            if has.throw_off then error("driver error") end
            return not has.failed_off, "native"
        end,
        _restoreBluetoothAfterSleep = function(_, how)
            assert(not worker and how == "native" and has.restore_fork_failed)
            restores = restores + 1
            powered = true
        end,
    }
    package.loaded["apps/filemanager/filemanager"] = { instance = { audiobook = player } }
    local log = package.loaded["logger"]
    log.info = function(...) note(table.concat({...}, " ")) end
    log.warn = log.info
    local fs = package.loaded["libs/libkoreader-lfs"]
    local attributes = fs.attributes
    fs.attributes = function(path, what)
        if path == "/sys/class/bluetooth/hci0" then return powered and "directory" or nil end
        if path == "/tmp/fern-wifi-off-failed" then return has.marker and "file" or nil end
        return attributes(path, what)
    end
    local open = io.open
    io.open = function(path, mode)
        if path == "/sys/class/net/wlan0" or path == "/tmp/fern-wifi-off-failed" or path == "/sys/class/bluetooth/hci0" then
            if has.stat_error then return nil, "unknown", 5 end
            if fs.attributes(path) then return {close = function() end} end
            return nil, "absent", 2
        end
        return open(path, mode)
    end
    os.execute = function(command)
        assert(worker and command == "test -c /dev/wmtBluetooth")
        return has.no_driver and 1 or 0
    end
    local link_probes = 0
    io.popen = function(command)
        -- Both workers have a deadline. The Kobo has no external timeout utility.
        assert((worker == "cleanup" or worker == "connection") and command == "/usr/bin/hcitool con 2>&1 && echo checked")
        if worker == "connection" then
            link_probes = link_probes + 1
            if has.final_picker and link_probes == 2 then player._headphone_picker = {} end
        end
        if has.no_pipe then return end
        local state = (has.link or has.late_link and worker == "connection") and "Connections:\n private-name\nchecked\n"
            or has.warning and "warning\nConnections:\nchecked\n"
            or has.unknown and "Connections:\n" or "Connections:\nchecked\n"
        return { read = function() return state end, close = function() return not has.bad_close end }
    end
    package.loaded["ffi/util"].usleep = function(us)
        assert(worker == "connection")
        if us == 25000 then
            if has.missed_check then return end
            if has.during_picker then player._headphone_picker = {} end
            if has.during_connect then player._bt_connect_attempt = {} end
            q.connection.confirmIdle()
            return
        end
        now = now + us/1000000
    end
    q:sleeping()
    assert(not q:woke())
    local before = now
    q:waitForBluetooth()
    assert(now == before)
    q:sleeping()
    kernel_slept = kernel_slept + 90
    assert(q:woke())
    player._bt_off_for_sleep = nil
    for k in pairs(has) do
        if k:sub(1, 1) == "_" then
            if k == "_restore_request" or k == "_readalong_power" then radio[k] = {} else player[k] = {} end
        end
    end
    if has.no_restore then radio.powerOnReadAlong = nil end
    if has.speech then player.tts_engine = { isSpeaking = function() return true end } end
    if has.playing or has.paused or has.uncertain_audio then
        player.media_engine = {
            isPlaying = function() if has.uncertain_audio then error("unknown") end; return has.playing == true end,
            isPaused = function() return has.paused == true end,
        }
    end
    function nm:turnOffWifi()
        assert(worker == "cleanup")
        wifi_on, connected = has.still_on == true, false
        if has.unknown_wifi then wifi_on = nil end
        if has.no_status then return end
        return has.shutdown_failed and 2 or 0
    end
    function q:start(kind, seconds, work_fn, done)
        assert(not self[kind] and not worker)
        if kind == "cleanup" then assert(seconds <= 15) end
        if kind == "bluetooth" then
            assert(seconds <= 20)
            if has.restore_fork_failed then return false end
        elseif kind == "connection" and starts > 0 and has.refused then return false end
        self[kind] = { callbacks = {}, seen = {}, work = work_fn, done = done }
        return true
    end
    function q:connect(check, wake)
        starts = starts + 1
        assert(worker == "connection" and starts <= 2)
        wifi_on = true
        if starts == 1 then
            assert(check and wake and powered and now - before == 6)
            return false, not has.not_empty
        end
        assert(not check and not wake and restores == 0)
        if cycles == 1 then
            assert(now - before == 8 and not powered)
        else
            assert(now - before == 6 and powered)
        end
        if has.failed or has.second_empty then return false, has.second_empty end
        connected = not has.lost_lease
        return true
    end
    local function run(kind)
        local job = assert(q[kind])
        worker = kind
        local ok, success, empty = pcall(job.work)
        worker = nil
        if not ok then error(success) end
        return function()
            assert(q[kind] == job)
            q[kind] = nil
            job.done(job.callbacks, ok and success == true, ok and empty == true)
        end
    end
    local function complete(kind) run(kind)() end
    local function success() callbacks = callbacks + 1 end
    q:restore({ wake = true })
    q:request(success, { on_failure = function() failures = failures + 1 end })
    complete("connection")
    local cleaned = run("cleanup")
    if has.late_picker then player._headphone_picker = {} end
    if has.late_play then player._audiobook_start_notice = {} end
    if has.late_action then action = action + 1 end
    if has.wifi_off then settings.fern_wifi_user_off = true end
    if has.queued then q:request(function() callbacks = callbacks + 2 end) end
    cleaned()
    assert(cycles == 0 and callbacks == 0)
    if has.no_retry then
        assert(not q.connection and not q.recovery and failures == 1 and starts == 1)
    else
        local connected_result = run("connection")
        assert(restores == 0 and callbacks == 0)
        local protected = has.late_link or has.during_picker or has.during_connect or has.missed_check or has.final_picker
        if protected then
            assert(cycles == 0 and powered and starts == 2)
        elseif has.skip then
            assert(cycles == 0 and not q.recovery)
        else
            assert(cycles == 1 and q.recovery and player._bt_restore_pending == "native")
        end
        if has.off then manual_off, action = true, action + 1 end
        if has.disconnect then action = action + 1 end
        if has.play then radio._readalong_power = {} end
        local function openBook()
            player._bt_closed = true
            local new_radio = {}
            for k, v in pairs(radio) do if type(v) == "function" then new_radio[k] = v end end
            radio = new_radio
            local next_player = {bt_manager = radio, bluetoothTurnedOffByUser = player.bluetoothTurnedOffByUser}
            package.loaded["apps/reader/readerui"] = { instance = { audiobook = next_player } }
            return next_player
        end
        if has.new_book then
            openBook()
            has.join = true
        end
        if has.cancel_restore then radio._restore_request = {} end
        if has.timeout then
            now = now + 40
            drain()
            assert(q.connection and q.recovery and not q.bluetooth)
            now = now + 25
            -- A worker killed and reaped at its deadline reports failure.
            local job = q.connection
            connected_result = function()
                q.connection = nil
                job.done(job.callbacks, false, false)
            end
        end
        if has.cancel or has.sleep or has.exit then
            -- The child has already been reaped but its result has not been delivered.
            q.connection = nil
            q.suspended, q.exiting = has.sleep, has.exit
            q:cancel()
            if has.sleep then
                assert(player._bt_restore_pending == "native")
                -- The network listener may run before the player's suspend handler.
                q:sleeping()
                kernel_slept = kernel_slept + 90
                assert(q:woke() and q.radio_ready_at == now + 6)
            end
            assert(callbacks == 0 and failures == 0)
        else
            connected_result()
            if has.cancel_restore then radio._restore_request = nil end
            if has.failed or has.second_empty or has.lost_lease or has.timeout then
                assert(not nm.lease_ssid and failures == 1 and callbacks == 0)
                complete("cleanup")
            else
                assert(nm.lease_ssid == "test" and callbacks == (has.queued and 3 or 1) and failures == 0)
            end
        end
        if has.off_during_power then
            local returned = run("bluetooth")
            manual_off, action = true, action + 1
            local on = function()
                local current = action
                table.insert(radio._readalong_power, {
                    active = function() return action == current end,
                    done = function(ok) if ok then manual_off = false end end,
                })
            end
            if has.on_before then on() end
            if has.stale then action = action + 1 end
            returned()
            if has.on_after then on() end
            if q.bluetooth then complete("bluetooth") end
            if q.bluetooth then complete("bluetooth") end
            assert(powered == ((has.on_before or has.on_after) and not has.stale or false))
            assert(manual_off ~= powered and not radio._readalong_power and not player._bt_restore_pending)
        elseif has.change_at_restore then
            local old = radio
            local live = openBook()
            if q.joinBluetoothPower then q:joinBluetoothPower(radio) end
            assert(old._readalong_power and radio._readalong_power == old._readalong_power)
            live._bt_suspended = has.player_first
            -- Let the real stop() reap a child belonging to this test.
            q.bluetooth.pid = C.fork()
            if q.bluetooth.pid == 0 then C._exit(0) end
            assert(q.bluetooth.pid > 0)
            q.suspended = true
            q:sleeping()
            q:cancel()
            assert(not player._bt_restore_pending and not old._readalong_power and not radio._readalong_power)
            assert((has.player_first and live._bt_off_for_sleep or live._bt_restore_pending) == "native")
            kernel_slept = kernel_slept + 90
            assert(q:woke() and q.radio_ready_at == now + 6)
        elseif protected then
            if q.bluetooth then complete("bluetooth") end
            assert(not radio._readalong_power and restores == 0 and powered)
        elseif has.play or has.off or has.sleep or has.exit or has.skip then
            assert(not q.bluetooth and restores == 0)
        else
            local joined = 0
            local old = radio
            if has.join_after_switch then
                openBook()
                if q.joinBluetoothPower then q:joinBluetoothPower(radio) end
                assert(old._readalong_power and radio._readalong_power == old._readalong_power)
                has.join = true
            end
            if has.join then
                table.insert(radio._readalong_power, {active = function() return true end,
                    done = function(ok) if ok then joined = joined + 1 end end})
                table.insert(radio._readalong_power, {active = function() return false end,
                    done = function() joined = joined + 100 end})
            end
            if q.bluetooth then
                local owner = player
                if player._bt_closed then owner = package.loaded["apps/reader/readerui"].instance.audiobook end
                local refreshed
                function owner:_bt_refresh_settings(waking) refreshed = self == owner and waking end
                complete("bluetooth")
                assert(refreshed)
            end
            assert(restores == 1 and powered == not has.restore_failed)
            assert(joined == (has.join and 1 or 0) and not player._bt_restore_pending
                and not radio._readalong_power and not old._readalong_power)
        end
    end
    assert(not q.connection and not q.cleanup and not q.recovery and not q.bluetooth and not q.restarting)
    assert(not scheduled[1] and settings.wifi_was_on and settings.auto_restore_wifi)
    note("ordered wake passed")
elseif scenario == "lease-switch" then
    nm = dofile(core .. "/frontend/ui/network/manager.lua")
    wifi_on, connected = true, true
    nm.lease_ssid = "previous"
    nm.quietWifi.manual_callbacks = { expected_ssid = "previous", callbacks = {} }
    nm:connectivityCheck(1, function() error("stale lease accepted") end)
    assert(nm.lease_ssid == "previous" and #scheduled == 1)
    nm.lease_ssid, nm.quietWifi.manual_callbacks.expected_ssid = "test", "test"
    nm:connectivityCheck(2, function() note("matched") end)
elseif scenario == "native-scan" then
    nm = dofile(core .. "/frontend/ui/network/manager.lua")
    local ready, cancel = function() end, function() end
    function nm:fernScan(callback, interactive, choose, cancel_wait, keep_choice)
        assert(callback == ready)
        assert((keep_choice == true) == (cancel_wait ~= nil))
        if cancel_wait then assert(cancel_wait == cancel) end
        note(cancel_wait and "wait" or choose and "hold" or interactive and "gesture" or "prompt")
        self.wifi_toggle_long_press = nil
        return true
    end
    nm:enableWifi(ready, true)
    nm:toggleWifiOn(ready)
    nm.fern_wifi_wait_cancel = cancel
    nm:turnOnWifiAndWaitForConnection(ready)
    nm.quietWifi.connection, nm.pending_connection = {}, true
    nm:toggleWifiOn(ready, true, true)
    assert(nm.quietWifi.connection and nm.pending_connection)
elseif scenario == "user-choice" then
    nm = dofile(core .. "/frontend/ui/network/manager.lua")
    enable_result = "nonetwork"
    -- Away from home: a popup-style (non-interactive) On finds no known network.
    nm:enableWifi(nil, false)
    checkpoint("failed-on")
    nm:disableWifi(nil, true)         -- the user's explicit Off
    checkpoint("user-off")
    -- Background work (e.g. a sync at lock) brings Wi-Fi up and down again.
    worker_exit = 0
    nm.quietWifi:connectFor(10, function(ok, why) note("connectFor " .. tostring(ok) .. " " .. tostring(why)) end)
    reap()
    wifi_on, connected = true, true   -- what the worker's enable-wifi.sh and DHCP left behind
    drain()
    nm:disableWifi()
    checkpoint("background")
    nm:toggleWifiOn(nil, nil, true)   -- the user's explicit On (fails here, still explicit)
    checkpoint("user-on")
    nm:disableWifi(nil, true)
    checkpoint("user-off-again")
    if not package.loaded["ui/network/manager"] then package.loaded["ui/network/manager"] = nm end
    -- The Fern popup's On is non-interactive but explicit.
    local real_dofile = dofile
    local popup_rows
    local FakePopup = {}
    FakePopup.__index = FakePopup
    function FakePopup:new(o) return setmetatable(o, FakePopup) end
    function FakePopup:row(title, subtitle, controls) popup_rows[#popup_rows + 1] = { title = title, controls = controls } end
    function FakePopup:action() end
    function FakePopup:bounds() end
    function FakePopup:close() end
    function FakePopup:refreshSoon() end
    dofile = function(path)
        if path:match("KoboPopup%.lua$") then return FakePopup end
        return real_dofile(path)
    end
    local Popups = real_dofile(core:gsub("/stage/.adds/koreader$", "") .. "/popups/KoboStatusPopups.lua")
    local popup = Popups.openWifi({})
    local function build()
        popup_rows = {}
        popup.build(popup)
        return popup_rows
    end
    enable_result = "fault"
    local rows = build()
    rows[1].controls[1].run()         -- the Wi-Fi switch: On
    for _, row in ipairs(build()) do note("row " .. tostring(row.title)) end
    checkpoint("popup-on")
elseif scenario == "connectfor-fault" then
    nm = dofile(core .. "/frontend/ui/network/manager.lua")
    fault = true
    nm.quietWifi:connectFor(10, function(ok, why) note("connectFor " .. tostring(ok) .. " " .. tostring(why)) end)
    drain()
elseif scenario == "connectfor-fail" then
    nm = dofile(core .. "/frontend/ui/network/manager.lua")
    settings.wifi_was_on = false
    nm.quietWifi:connectFor(10, function(ok, why) note("connectFor " .. tostring(ok) .. " " .. tostring(why)) end)
    reap()
    drain()
    note("wifi_was_on " .. tostring(settings.wifi_was_on))
elseif scenario == "whenonline-fault" then
    nm = dofile(core .. "/frontend/ui/network/manager.lua")
    fault = true
    nm:runWhenOnline(function() note("action ran") end)
    drain()
elseif auto then
    if has.flag then assert(io.open(work .. "/open-fern-once", "w")):close() end
    if has.guard then assert(io.open(work .. "/guard", "w")):close() end
    if has.spent then assert(io.open(work .. "/spent", "w")):close() end
    if has.narration or has.paused then narrate(has.paused == true) end
    if has.known then fault = true end
    if has.deafknown then deaf = true end
    if has.connected then wifi_on, connected = true, true end
    if has.works then worker_exit = 0 end
    nm = dofile(core .. "/frontend/ui/network/manager.lua")
    note("opened")
    -- In the 3 s before the restart runs: sleep and wake (NetworkListener:onSuspend with
    -- Wi-Fi off, then onResume), the user's Off, or the user's Wi-Fi On.
    if has.sleepdelay then
        nm.quietWifi.suspended = true; nm.quietWifi:cancel(); note("slept")
        settle()
        nm.quietWifi.suspended = false; note("woke"); nm.quietWifi:restore()
    end
    if has.offduring then
        note("off"); nm:disableWifi(nil, true)
    end
    if has.tapdelay then
        note("restarting " .. tostring(nm.quietWifi.restarting))
        if has.recovered then
            -- The interface came back before the restart runs; the next bring-up connects.
            wifi_on, enable_result = true, "works"; note("radio answered")
        end
        note("tap"); nm:enableWifi(nil, true)
    end
    if has.late then now = 31 end
    if has.discover then
        fault = true                  -- what the startup bring-up's wmt-wifi-power.sh recorded
        reap()
        if has.toggleduring or has.menuduring then
            -- The user's Toggle Wi-Fi, or the menu's Wi-Fi switch, while the failed bring-up
            -- powers the radio off and the restart waits for it.
            for _ = 1, 50 do
                if nm.quietWifi.cleanup and nm.quietWifi.restarting then break end
                drain(1)
            end
            note("restarting " .. tostring(nm.quietWifi.restarting) .. " cleanup "
                .. tostring(nm.quietWifi.cleanup ~= nil))
            note("toggle")
            if has.toggleduring then
                listener():onToggleWifi()
            else
                nm:getWifiToggleMenuTable().callback({ updateItems = function() end })
            end
        end
    elseif has.works then
        wifi_on, connected = true, true
        reap()
    end
    settle()
    -- Would a startup fault restart now? (Shows that only the path decides below.)
    local quiet = nm.quietWifi
    note("blocker " .. (quiet.restartBlocker and tostring((quiet:restartBlocker())) or "unavailable"))
    fault = fault or (has.wake and not has.deaf) or has.connectfor
    if has.wake then
        -- The wake restore: NetworkListener:onSuspend, a real sleep (or, on the cable, Fern
        -- skipping the suspend: the kernel's sleep time doesn't grow), then onResume with
        -- Wi-Fi on before the sleep.
        local network_listener = listener()
        fail_monotonic = has.clockfail == true
        network_listener:onSuspend()
        fail_monotonic = false
        if has.refused then
            -- The kernel refused the suspend after 1.2 s: stock still adds the time the write
            -- took to Device.total_suspend_time, but nothing slept (11.5 Y11).
            Device.total_suspend_time = Device.total_suspend_time + 1.2
            now = now + 1.2
        elseif not has.cable then
            Device.total_suspend_time = Device.total_suspend_time + 120
            kernel_slept = kernel_slept + 120
        end
        nm.wifi_was_on = true
        note("woke")
        network_listener:onResume()
        if has.wakeresume or has.wakeresumed or has.wakepaused then
            -- The audiobook's own onResume (11.5 Y7): narration playing at the sleep waits for
            -- the headset to reconnect (its wake request), or resumes without Bluetooth;
            -- narration paused at the sleep doesn't resume.
            package.loaded["apps/reader/readerui"] = { instance = { audiobook = {
                _bt_wake_request = has.wakeresume and {} or nil, _paused_by_suspend = true,
                _suspend_was_playing = has.wakeresumed or nil } } }
        end
        if has.deaf then
            -- The wake's bring-up (2026-12-11): wlan0 registered, but its scan never finished
            -- (wmt-wifi-power.sh deaf, inside the worker).
            wifi_on, deaf = true, true
            reap()
        end
        if has.wakelate then now = now + 31 end
        if has.used then
            -- The reader turns a page before the restart runs (12 s after the wake, 11.5 Y1).
            page_turn()
        end
        settle()
    elseif has.tap then
        nm:enableWifi(nil, true)      -- a Wi-Fi tap
        settle()
    elseif has.connectfor then
        nm.quietWifi:connectFor(10, function(ok, why) note("connectFor " .. tostring(ok) .. " " .. tostring(why)) end)
        settle()
    elseif has.pluginsync then
        -- A plugin's own network request with Wi-Fi off, as KOSync's sync at a wake with
        -- "turn on" as the network action (willRerunWhenOnline, 11.5 Y9).
        nm:willRerunWhenOnline(function() note("plugin sync") end)
        settle()
    elseif has["connectfor-discover"] then
        -- Background work whose own bring-up finds the wedge.
        nm.quietWifi:connectFor(10, function(ok, why) note("connectFor " .. tostring(ok) .. " " .. tostring(why)) end)
        fault = true
        reap()
        settle()
    end
    if has.toggleduring or has.menuduring then note("user off " .. tostring(settings.fern_wifi_user_off)) end
    if has.recovered then note("connected " .. tostring(connected)) end
    if has.checkprobe then
        local f = real_open(work .. "/connect.calls", "rb")
        note("connect check=" .. (f and f:read("*a"):gsub("\n", " ") or "none"))
        if f then f:close() end
    end
    local calls = io.open(work .. "/radio-log.calls", "rb")
    note(("files guard=%s flag=%s spent=%s radio-log=%s"):format(tostring(file_exists(work .. "/guard")),
        tostring(file_exists(work .. "/open-fern-once")), tostring(file_exists(work .. "/spent")),
        calls and calls:read("*l") or "none"))
    if calls then calls:close() end
elseif scenario == "deaf-with-interface" then
    deaf = true
    wifi_on = true
    nm = dofile(core .. "/frontend/ui/network/manager.lua")
    note("fault " .. tostring(nm.quietWifi:radioFault()))
elseif scenario == "clear-on-interface" then
    fault = true
    wifi_on = true
    nm = dofile(core .. "/frontend/ui/network/manager.lua")
    note("fault " .. tostring(nm.quietWifi:radioFault()))
end
io.write(table.concat(out, "\n"), "\n")
'''

NOTICE = "show Wi-Fi isn’t responding. Restart the Kobo to fix it."
RESTARTING = "Wi-Fi isn’t responding. Restarting the Kobo…"


class LuaHarness(CoreTree):
    """Runs LUA_HARNESS scenarios against the staged core Lua."""

    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        # KoboStatusPopups.lua loads KoboPopup.lua from its own folder; the harness fakes it.
        popups = Path(cls._tmp.name) / "popups"
        popups.mkdir()
        shutil.copyfile(ROOT / "patches/KoboStatusPopups.lua", popups / "KoboStatusPopups.lua")

    def run_lua(self, scenario, on_checkpoint=None, options="", before=None):
        lua = luajit()
        if not lua:
            self.skipTest("LuaJIT unavailable (set LUAJIT)")
        with tempfile.TemporaryDirectory() as tmp:
            harness = Path(tmp) / "harness.lua"
            harness.write_text(LUA_HARNESS)
            settings = Path(tmp) / "settings.reader.lua"
            work = Path(tmp) / "work"
            work.mkdir()
            if before:
                before(work)
            rows = []
            with subprocess.Popen([lua, str(harness), str(self.core), str(STOCK), scenario, str(settings),
                                   str(work), options],
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                  text=True) as process:
                for line in process.stdout:
                    line = line.rstrip("\n")
                    rows.append(line)
                    if line.startswith("checkpoint "):
                        if on_checkpoint:
                            on_checkpoint(line.split()[1], settings)
                        process.stdin.write("\n")
                        process.stdin.flush()
                errors = process.stderr.read()
                process.wait(timeout=60)
            self.assertEqual(process.returncode, 0, errors)
            return [row for row in rows if row]


class QuietWifiFaultTest(LuaHarness):
    """The patched KOReader Lua: no silent retries, one notice, the user's choice kept."""

    def test_startup_with_known_fault(self):
        rows = self.run_lua("startup-fault")
        self.assertNotIn("worker", rows)
        self.assertNotIn("radio attempt", rows)
        self.assertEqual(rows, ["scheduled 1", NOTICE, "scheduled 0"])

    def test_background_bring_up_records_fault(self):
        rows = self.run_lua("background-fault")
        self.assertEqual(rows.count("worker"), 2)  # the connection, then the cleanup
        self.assertEqual(rows.count(NOTICE), 1)
        self.assertEqual(rows[-1], "wifi_was_on true")

    def test_explicit_tap_keeps_choice_and_says_restart(self):
        rows = self.run_lua("tap-fault")
        self.assertEqual(rows[0], "wifi_was_on true")
        self.assertIn("enable attempt", rows)
        self.assertIn(NOTICE, rows)
        self.assertEqual(rows[-1], "wifi_was_on true")

    def test_bluetooth_first_after_real_sleep_and_one_empty_scan_retry(self):
        self.assertIn("ordered wake passed", self.run_lua("ordered-wake"))

    def test_empty_wake_protects_headphones_and_audio(self):
        for state in ("_headphone_picker", "_bt_scan", "_bt_connect_attempt", "_bt_disconnect_attempt",
                      "_bt_wake_request", "_wake_route", "_bt_restore_pending", "_bt_pending_scan_power",
                      "_bt_settings_scan", "_bt_quick_scan", "_bt_closed", "_bt_suspended", "_wake_restart",
                      "_audiobook_pending_start", "_audiobook_start_notice", "_pending_aligned_start",
                      "_restore_request", "_readalong_power", "playing", "paused", "uncertain_audio",
                      "no_restore", "no_pulse", "no_driver", "unpowered", "held", "link", "unknown",
                      "bad_close", "no_pipe", "warning", "late_picker", "late_action", "late_play", "marker",
                      "shutdown_failed", "no_status", "speech", "stat_error"):
            with self.subTest(state=state):
                rows = self.run_lua("ordered-wake", options="skip," + state)
                self.assertIn("ordered wake passed", rows)
                self.assertNotIn("private-name", " ".join(rows))
                self.assertIn("without Bluetooth cycle", " ".join(rows))

    def test_empty_wake_rechecks_wifi_choice_and_availability(self):
        for state in ("not_empty", "refused", "still_on", "unknown_wifi", "wifi_off"):
            with self.subTest(state=state):
                self.assertIn("ordered wake passed", self.run_lua("ordered-wake", options="no_retry," + state))

    def test_empty_wake_bluetooth_restore_and_handoff(self):
        for state in ("queued", "failed", "second_empty", "lost_lease", "failed_off", "throw_off", "cancel",
                      "off", "play", "join", "disconnect", "sleep", "exit", "timeout", "restore_fork_failed",
                      "restore_failed", "new_book", "cancel_restore", "late_link",
                      "change_at_restore", "change_at_restore,player_first",
                      "during_picker", "during_connect", "missed_check", "join_after_switch", "final_picker",
                      "off_during_power", "off_during_power,on_before", "off_during_power,on_after",
                      "off_during_power,on_before,stale"):
            with self.subTest(state=state):
                rows = self.run_lua("ordered-wake", options=state)
                self.assertIn("ordered wake passed", rows)
                if state in ("join_after_switch", "restore_failed"):
                    self.assertEqual(rows.count("event FernBluetoothPowerChanged"), 1)
                self.assertNotIn("reboot", " ".join(rows))

    def test_lease_switch(self):
        self.assertIn("matched", self.run_lua("lease-switch"))

    def test_native_scan_routes(self):
        rows = self.run_lua("native-scan")
        self.assertEqual([r for r in rows if r in ("gesture", "prompt", "wait", "hold")],
                         ["gesture", "prompt", "wait", "hold"])
        self.assertNotIn("enable attempt", rows)

    def test_launcher_follows_only_explicit_choices(self):
        # Regression: a failed On away from home must not keep Wi-Fi off at later launches.
        seen = {}

        def checkpoint(label, settings):
            with patch.object(wifi, "SETTINGS", settings):
                seen[label] = wifi.kept_off()

        rows = self.run_lua("user-choice", checkpoint)
        self.assertIn("checkpoint failed-on true nil", rows)    # retry on the next wake
        self.assertIn("checkpoint user-off false true", rows)
        self.assertIn("connectFor true nil", rows)
        self.assertIn("worker", rows)  # a real background bring-up, not an early return
        self.assertIn("checkpoint background false true", rows)  # background work changes nothing
        self.assertIn("checkpoint user-on true nil", rows)
        self.assertIn("checkpoint popup-on true nil", rows)     # the popup's On is explicit too
        self.assertEqual(seen, {"failed-on": False, "user-off": True, "background": True,
                                "user-on": False, "user-off-again": True, "popup-on": False})
        # The popup's failure row tells the user to restart.
        self.assertIn("row Wi-Fi isn’t responding. Restart the Kobo to fix it.", rows)

    def test_connect_for_background_work(self):
        self.assertEqual(self.run_lua("connectfor-fault"), ["connectFor false radio_fault"])
        rows = self.run_lua("connectfor-fail")
        self.assertIn("connectFor false failed", rows)
        self.assertFalse(any(row.startswith("show ") for row in rows))
        self.assertEqual(rows[-1], "wifi_was_on false")

    def test_online_action_fails_cleanly(self):
        rows = self.run_lua("whenonline-fault")
        self.assertIn("action ran", rows)
        self.assertNotIn("worker", rows)
        self.assertEqual(rows.count(NOTICE), 1)

    def test_interface_present_clears_fault(self):
        # The radio log state of the fault goes with it.
        self.assertEqual(self.run_lua("clear-on-interface")[-3:],
                         ["remove fault", "remove radio log state", "fault false"])


class AutoRestartTest(LuaHarness):
    """The automatic restart: only for a fault found when Fern opens from Kobo Home, once."""

    RESTART = ["flush settings", "flush reader settings", "show " + RESTARTING, "worker",
               "write guard", "write flag", "sync", "reboot radio-log=true"]

    def auto(self, options, tool="ok"):
        def before(work):
            if tool != "missing":
                (work / "tools.sh").write_text(
                    f'#!/bin/sh\necho "$*" >>"{work}/radio-log.calls"\nexit {0 if tool == "ok" else 1}\n')
        return self.run_lua("auto", options=options, before=before)

    def assertInOrder(self, rows, expected):
        position = 0
        for row in expected:
            self.assertIn(row, rows[position:], f"{row!r} missing or out of order in {rows}")
            position = rows.index(row, position) + 1

    def assertRestarted(self, rows):
        self.assertInOrder(rows, self.RESTART)
        self.assertEqual(sum(row.startswith("reboot") for row in rows), 1, rows)
        self.assertNotIn(NOTICE, rows)
        self.assertEqual(rows[-1], "files guard=true flag=true spent=false radio-log=radio-log")

    def assertMessageOnly(self, rows, files="files guard=false flag=false spent=false radio-log=none"):
        self.assertFalse(any(row.startswith("reboot") for row in rows), rows)
        self.assertNotIn("show " + RESTARTING, rows)
        self.assertEqual(rows.count(NOTICE), 1, rows)
        self.assertEqual(rows[-1], files)

    def test_startup_known_fault_restarts_once(self):
        rows = self.auto("home,known")
        self.assertRestarted(rows)
        self.assertNotIn("radio attempt", rows)

    def test_first_power_on_failure_at_startup_restarts(self):
        rows = self.auto("home,discover")
        self.assertRestarted(rows)
        # The failed bring-up's own power-off finishes before the restart starts.
        self.assertLess(rows.index("event NetworkDisconnected"), rows.index("flush settings"))

    def test_wake_with_radio_fault_restarts(self):
        # A fault the wake's restore finds restarts the Kobo too: the 30 s count from the
        # wake (here long after Fern opened), and Fern needn't have been opened from Home.
        for options in ("home,wifioff,wake", "home,wifioff,late,wake", "wifioff,wake"):
            with self.subTest(options):
                rows = self.auto(options)
                self.assertInOrder(rows, ["woke", "show " + RESTARTING])
                self.assertIn("log Kobo Wi-Fi: the radio is not responding after the wake; restarting the Kobo", rows)
                self.assertRestarted(rows)

    def test_deaf_radio_after_a_real_sleep_restarts(self):
        # 2026-12-11: after a real sleep wlan0 registered but its scans never finished, so
        # nothing joined. The wake's restore said only "background connection did not
        # complete", powered the radio off, and nothing restarted the Kobo.
        rows = self.auto("home,wifioff,late,wake,deaf")
        self.assertInOrder(rows, ["woke", "worker", "log Kobo Wi-Fi: background connection did not complete",
                                  "log Kobo Wi-Fi: the radio is not responding after the wake; restarting the Kobo"])
        self.assertRestarted(rows)
        # Still deaf after that restart: the message, no second restart.
        rows = self.auto("wifioff,wake,deaf,guard")
        self.assertMessageOnly(rows, "files guard=false flag=false spent=true radio-log=none")
        # Later than 30 s after the wake, or narration playing: the message instead.
        rows = self.auto("home,wifioff,wake,deaf,wakelate")
        self.assertIn("log Kobo Wi-Fi: no automatic restart: more than 30 s since the wake", rows)
        self.assertMessageOnly(rows)
        rows = self.auto("home,wifioff,wake,deaf,narration")
        self.assertIn("log Kobo Wi-Fi: no automatic restart: narration is playing", rows)
        self.assertMessageOnly(rows)

    def test_no_wake_restart_while_narration_resumes(self):
        # 11.5 Y7: narration playing at the sleep resumes only once the headset reconnects
        # (the audiobook's wake request, about 15 s): the restart used to cut it.
        for options in ("home,wifioff,wake,wakeresume", "home,wifioff,late,wake,deaf,wakeresume",
                        "home,wifioff,wake,wakeresumed"):
            with self.subTest(options):
                rows = self.auto(options)
                self.assertIn("log Kobo Wi-Fi: no automatic restart: narration is playing", rows)
                self.assertMessageOnly(rows)
        # Narration paused at the sleep doesn't resume: it doesn't hold the restart.
        self.assertRestarted(self.auto("home,wifioff,wake,wakepaused"))

    def test_explicit_off_beats_a_previous_temporary_connection(self):
        rows = self.auto("home,known,explicitoff,wake")
        self.assertIn("woke", rows)
        self.assertFalse(any(row.startswith(("worker", "reboot", "show ")) for row in rows), rows)

    def test_no_wake_restart_once_the_kobo_was_used(self):
        # 11.5 Y1: a page turn after the wake, before the restart runs, used to reboot the
        # Kobo mid-page. Now the message only, and the fault stays for the next opening.
        for options in ("home,wifioff,wake,used", "home,wifioff,late,wake,deaf,used"):
            with self.subTest(options):
                rows = self.auto(options)
                self.assertInOrder(rows, ["woke", "page turn",
                                          "log Kobo Wi-Fi: no automatic restart: the Kobo was used since the wake"])
                self.assertMessageOnly(rows)
        # A page turn while the radio log is saved (the notice tapped away): no reboot either.
        rows = self.auto("home,wifioff,wake,usedduring")
        self.assertInOrder(rows, ["show " + RESTARTING, "page turn",
                                  "log Kobo Wi-Fi: no automatic restart: the Kobo was used since the wake",
                                  "close " + RESTARTING, NOTICE])
        self.assertFalse(any(row.startswith("reboot") for row in rows), rows)
        self.assertEqual(rows[-1], "files guard=false flag=false spent=false radio-log=radio-log")

    def test_input_while_the_notice_shows_stops_the_restart(self):
        # 11.5 Y6: with the radio log already saved, the notice, the last check and the reboot
        # ran in one UI callback, so a page turn queued while the notice showed came after the
        # reboot. Now the last check comes a second later, after that input.
        for options in ("home,wifioff,wake,usedduring,autosaved", "home,wifioff,late,wake,deaf,usedduring,autosaved"):
            with self.subTest(options):
                rows = self.auto(options)
                self.assertInOrder(rows, ["show " + RESTARTING, "page turn",
                                          "log Kobo Wi-Fi: no automatic restart: the Kobo was used since the wake",
                                          "close " + RESTARTING, NOTICE])
                self.assertFalse(any(row.startswith("reboot") for row in rows), rows)
                self.assertNotIn("write guard", rows)
        # Without input the December 11 case still restarts, the saved log serving.
        rows = self.auto("home,wifioff,late,wake,deaf,autosaved")
        self.assertInOrder(rows, ["show " + RESTARTING,
                                  "log Kobo Wi-Fi: the radio log of this fault was saved when it was recorded",
                                  "write guard", "write flag", "sync", "reboot radio-log=false"])
        self.assertNotIn(NOTICE, rows)
        self.assertEqual(rows[-1], "files guard=true flag=true spent=false radio-log=none")

    def test_wake_restart_needs_a_real_sleep(self):
        # 11.5 Y3: on the cable Fern skips the suspend, so nothing slept: no wake restart.
        for options in ("home,wifioff,wake,cable", "home,wifioff,late,wake,deaf,cable"):
            with self.subTest(options):
                rows = self.auto(options)
                self.assertNotIn("log Kobo Wi-Fi: the radio is not responding after the wake; restarting the Kobo",
                                 rows)
                self.assertMessageOnly(rows)
        # 11.5 Y11: a suspend the kernel refused after 1.2 s isn't a sleep either.
        for options in ("home,wifioff,wake,refused", "home,wifioff,late,wake,deaf,refused"):
            with self.subTest(options):
                rows = self.auto(options)
                self.assertNotIn("log Kobo Wi-Fi: the radio is not responding after the wake; restarting the Kobo",
                                 rows)
                self.assertMessageOnly(rows)
        # 11.5 Y15: nor is a refused suspend after an earlier real sleep whose clock read failed
        # when the Kobo went to sleep (the stock reads share one buffer and ignore the result,
        # so the earlier 120 s counted again). Unknown counts as no sleep.
        for options in ("home,wifioff,wake,refused,earliersleep,clockfail",
                        "home,wifioff,late,wake,deaf,refused,earliersleep,clockfail"):
            with self.subTest(options):
                rows = self.auto(options)
                self.assertNotIn("log Kobo Wi-Fi: the radio is not responding after the wake; restarting the Kobo",
                                 rows)
                self.assertMessageOnly(rows)
        # An earlier sleep alone changes nothing: a real sleep still counts.
        self.assertRestarted(self.auto("home,wifioff,late,wake,deaf,earliersleep"))

    def test_scan_check_only_for_the_users_wifi(self):
        # 11.5 Y3: background work (a sync at lock, the user's Wi-Fi Off) never records a
        # radio that doesn't hear; the restores of the user's Wi-Fi do.
        rows = self.auto("home,wifioff,connectfor-discover,checkprobe")
        self.assertIn("connect check=false ", rows)
        rows = self.auto("home,checkprobe")
        self.assertIn("connect check=true ", rows)
        # 11.5 Y9: nor a plugin's own network request (KOSync's sync at a wake) with Wi-Fi off;
        # the wake's restore of Wi-Fi that was on does.
        rows = self.auto("home,wifioff,pluginsync,checkprobe")
        self.assertIn("connect check=false ", rows)
        rows = self.auto("home,wifioff,late,wake,deaf,checkprobe")
        self.assertIn("connect check=true ", rows)

    def test_deaf_radio_cleared_only_by_a_connection(self):
        # wlan0 being there doesn't clear it (unlike the power fault); a connection does.
        self.assertEqual(self.run_lua("deaf-with-interface")[-1], "fault true")
        rows = self.auto("home,deafknown,connected")
        self.assertIn("remove deaf", rows)

    # In the next two, a fault found by the startup restore would restart ("blocker nil"):
    # only the path keeps these from restarting.

    def test_wifi_tap_shows_message(self):
        rows = self.auto("home,wifioff,tap")
        self.assertIn("blocker nil", rows)
        self.assertIn("enable attempt", rows)
        self.assertMessageOnly(rows)

    def test_wifi_tap_while_restart_pending_restarts(self):
        # The tap used to cancel the pending restart with nothing shown (break attempt A):
        # in the 3 s before it runs, and while it saves the radio log.
        rows = self.auto("home,known,tapdelay")
        self.assertInOrder(rows, ["restarting true", "tap",
                                  "log NetworkMgr:enableWifi: the automatic restart is pending; leaving Wi-Fi to it"])
        self.assertNotIn("enable attempt", rows)
        self.assertRestarted(rows)
        rows = self.auto("home,known,autosaving,tapduring")
        self.assertInOrder(rows, ["show " + RESTARTING, "tap",
                                  "log NetworkMgr:enableWifi: the automatic restart is pending; leaving Wi-Fi to it",
                                  "write guard", "write flag", "sync", "reboot radio-log=false"])
        self.assertNotIn("enable attempt", rows)
        self.assertNotIn("close " + RESTARTING, rows)
        self.assertEqual(sum(row.startswith("reboot") for row in rows), 1, rows)
        self.assertEqual(rows[-1], "files guard=true flag=true spent=false radio-log=none")

    def test_wifi_tap_after_radio_answered_connects(self):
        # The interface came back before the pending restart ran: the tap used to be held
        # back, and the restart then found the radio answering, so nothing connected (11.5 W1).
        rows = self.auto("home,known,tapdelay,recovered")
        self.assertInOrder(rows, ["restarting true", "radio answered", "tap",
                                  "log NetworkMgr:enableWifi: the radio answered; cancelling the automatic restart",
                                  "enable attempt", "connected true"])
        self.assertNotIn("log NetworkMgr:enableWifi: the automatic restart is pending; leaving Wi-Fi to it", rows)
        self.assertFalse(any(row.startswith("reboot") for row in rows), rows)
        self.assertNotIn("show " + RESTARTING, rows)
        self.assertNotIn(NOTICE, rows)
        self.assertEqual(rows[-1], "files guard=false flag=false spent=false radio-log=none")

    def test_toggle_during_startup_power_off_keeps_restart(self):
        # Toggle Wi-Fi, or the menu's Wi-Fi switch, while the failed startup bring-up powers
        # the radio off: it used to take the Off branch, save the user's Off and drop the
        # restart with nothing shown (11.5 W2).
        for options in ("home,discover,toggleduring", "home,discover,menuduring"):
            with self.subTest(options):
                rows = self.auto(options)
                self.assertInOrder(rows, ["restarting true cleanup true", "toggle",
                                          "log NetworkMgr:enableWifi: the automatic restart is pending; leaving Wi-Fi to it"])
                self.assertNotIn("show Wi-Fi off.", rows)
                self.assertIn("user off nil", rows)
                self.assertRestarted(rows)

    def test_sleep_or_off_before_restart_drops_it(self):
        # Sleep in the 3 s before the restart: none, and one message after the wake.
        rows = self.auto("home,known,sleepdelay")
        self.assertInOrder(rows, ["slept", "woke", NOTICE])
        self.assertMessageOnly(rows)
        # The user's Off: no restart and no message.
        rows = self.auto("home,known,offduring")
        self.assertFalse(any(row.startswith(("reboot", "show ")) for row in rows), rows)
        self.assertEqual(rows[-1], "files guard=false flag=false spent=false radio-log=none")

    def test_background_work_stays_silent(self):
        for options in ("home,wifioff,connectfor", "home,wifioff,connectfor-discover"):
            with self.subTest(options):
                rows = self.auto(options)
                self.assertIn("blocker nil", rows)
                self.assertIn("connectFor false radio_fault", rows)
                self.assertFalse(any(row.startswith(("reboot", "show ")) for row in rows), rows)

    def test_narration_playing_shows_message(self):
        rows = self.auto("home,known,narration")
        self.assertMessageOnly(rows)
        self.assertIn("log Kobo Wi-Fi: no automatic restart: narration is playing", rows)
        self.assertRestarted(self.auto("home,known,paused"))  # paused narration doesn't hold it

    def test_narration_started_during_radio_log_shows_message(self):
        rows = self.auto("home,known,narration-starts")
        self.assertNotIn("write guard", rows)
        self.assertNotIn("sync", rows)
        self.assertInOrder(rows, ["show " + RESTARTING, "worker", "log Kobo Wi-Fi: no automatic restart: narration is playing",
                                  "close " + RESTARTING, NOTICE])
        self.assertMessageOnly([row for row in rows if row != "show " + RESTARTING],
                               "files guard=false flag=false spent=false radio-log=radio-log")

    def test_late_fault_shows_message(self):
        for options in ("home,known,late", "home,discover,late"):
            with self.subTest(options):
                rows = self.auto(options)
                self.assertMessageOnly(rows)
                self.assertIn("log Kobo Wi-Fi: no automatic restart: more than 30 s since Fern opened", rows)

    def test_not_opened_from_home_shows_message(self):
        # KOReader restarting itself in place (koreader.sh unsets FERN_HOME_LAUNCH).
        rows = self.auto("known")
        self.assertMessageOnly(rows)
        self.assertIn("log Kobo Wi-Fi: no automatic restart: Fern was not opened from Kobo Home", rows)

    def test_guard_with_fault_shows_message_and_clears(self):
        rows = self.auto("home,known,guard")
        self.assertMessageOnly(rows, "files guard=false flag=false spent=true radio-log=none")
        # A second launch in the same boot: still no restart.
        self.assertMessageOnly(self.auto("home,known,spent"), "files guard=false flag=false spent=true radio-log=none")

    def test_guard_cleared_when_wifi_works(self):
        for options in ("home,guard,connected", "home,guard,works"):
            with self.subTest(options):
                rows = self.auto(options)
                self.assertIn("log Kobo Wi-Fi: Wi-Fi works; clearing the automatic restart guard", rows)
                self.assertEqual(rows[-1], "files guard=false flag=false spent=false radio-log=none")

    def test_guard_kept_until_checked(self):
        # Wi-Fi off by the user: no fault and no Wi-Fi result yet.
        rows = self.auto("home,guard,wifioff")
        self.assertIn("blocker this fault already had its automatic restart", rows)
        self.assertEqual(rows[-1], "files guard=true flag=false spent=false radio-log=none")

    def test_failed_guard_or_flag_write_shows_message(self):
        for options in ("home,known,guard-fail", "home,known,flag-fail"):
            with self.subTest(options):
                rows = self.auto(options)
                self.assertNotIn("sync", rows)
                self.assertInOrder(rows, ["show " + RESTARTING, "write guard", "close " + RESTARTING, NOTICE])
                self.assertMessageOnly([row for row in rows if row != "show " + RESTARTING],
                                       "files guard=false flag=false spent=false radio-log=radio-log")

    def test_flag_deleted_at_every_start(self):
        for options in ("flag,wifioff", "home,flag,connected"):
            with self.subTest(options):
                self.assertEqual(self.auto(options)[-1], "files guard=false flag=false spent=false radio-log=none")

    def test_radio_log_never_blocks_the_restart(self):
        rows = self.auto("home,known", tool="fail")
        self.assertRestarted(rows)
        self.assertIn("log Kobo Wi-Fi: the radio log before the restart failed or timed out", rows)
        rows = self.auto("home,known", tool="missing")
        self.assertInOrder(rows, [row for row in self.RESTART if row != "worker"][:-1] + ["reboot radio-log=false"])
        self.assertTrue(any("no radio log before the restart" in row for row in rows), rows)
        self.assertEqual(rows[-1], "files guard=true flag=true spent=false radio-log=none")

    def test_radio_log_saved_with_the_fault_is_not_saved_again(self):
        rows = self.auto("home,known,autosaved")
        self.assertInOrder(rows, ["show " + RESTARTING,
                                  "log Kobo Wi-Fi: the radio log of this fault was saved when it was recorded",
                                  "write guard", "write flag", "sync", "reboot radio-log=false"])
        self.assertNotIn("worker", rows[rows.index("show " + RESTARTING):])
        self.assertEqual(rows[-1], "files guard=true flag=true spent=false radio-log=none")

    def test_radio_log_still_saving_is_waited_for(self):
        rows = self.auto("home,discover,autosaving")
        self.assertInOrder(rows, ["show " + RESTARTING,
                                  "log Kobo Wi-Fi: the radio log of this fault was saved when it was recorded",
                                  "write guard", "write flag", "sync", "reboot radio-log=false"])
        self.assertNotIn("worker", rows[rows.index("show " + RESTARTING):])
        # Bounded: a save that never ends holds the restart for the same 9 s at most.
        rows = self.auto("home,known,autosave-stuck")
        self.assertInOrder(rows, ["show " + RESTARTING,
                                  "log Kobo Wi-Fi: the radio log before the restart did not end; going on",
                                  "write guard", "write flag", "sync", "reboot radio-log=false"])
        self.assertEqual(sum(row.startswith("reboot") for row in rows), 1, rows)

    def test_failed_radio_log_of_the_fault_is_saved_again(self):
        rows = self.auto("home,known,autosave-failed")
        self.assertRestarted(rows)

    def test_radio_log_left_running_is_saved_again(self):
        # Without setsid, a cancelled Wi-Fi worker can stop the save before its result:
        # a "running" older than the save's limit plus 5 s counts as failed.
        rows = self.auto("home,known,autosave-stale")
        self.assertIn("log Kobo Wi-Fi: the radio log of this fault stopped without a result", rows)
        self.assertRestarted(rows)
        self.assertNotIn("log Kobo Wi-Fi: the radio log before the restart did not end; going on", rows)

    def test_stuck_radio_log_still_restarts(self):
        # A worker that is never reaped: the 9 s fallback still goes on to the restart.
        rows = self.auto("home,known,log-stuck")
        self.assertInOrder(rows, ["show " + RESTARTING, "stuck worker",
                                  "log Kobo Wi-Fi: the radio log before the restart did not end; going on",
                                  "write guard", "write flag", "sync", "reboot radio-log=false"])
        self.assertEqual(sum(row.startswith("reboot") for row in rows), 1, rows)
        self.assertEqual(rows[-1], "files guard=true flag=true spent=false radio-log=none")

    def test_home_launch_marked_for_the_first_session_only(self):
        script = (self.core / "koreader.sh").read_text()
        export = script.index("export FERN_HOME_LAUNCH=1")
        # Set where koreader.sh has stopped Kobo Home, unset after the first reader.lua run.
        self.assertLess(script.index("rm -f /tmp/nickel-hardware-status"), export)
        reader = script.index('./reader.lua "$@"')
        self.assertLess(export, reader)
        self.assertLess(reader, script.index("unset FERN_HOME_LAUNCH"))
        self.assertLess(script.index("unset FERN_HOME_LAUNCH"), script.index("# Did we crash?"))


class LauncherTest(unittest.TestCase):
    """nickelmenu/wifi.py --keep-off and its early returns; the NickelMenu chain."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp = Path(self._tmp.name)
        self.settings = self.tmp / "settings.reader.lua"
        self.fault = self.tmp / "fault"
        self.trace = self.tmp / "trace"
        patches = (patch.object(wifi, "SETTINGS", self.settings), patch.object(wifi, "RADIO_FAULT", self.fault),
                   patch.object(wifi, "TRACE", self.trace))
        for item in patches:
            item.start()
            self.addCleanup(item.stop)

    def tearDown(self):
        self._tmp.cleanup()

    def test_kept_off_only_for_an_explicit_off(self):
        cases = {
            None: False,
            # KOReader also writes wifi_was_on = false after failed connections.
            'return {\n    ["wifi_was_on"] = false,\n}\n': False,
            'return {\n    ["fern_wifi_user_off"] = false,\n}\n': False,
            'return {\n    ["wifi_was_on"] = false,\n    ["fern_wifi_user_off"] = true,\n}\n': True,
            'return {\n    ["other"] = {\n        ["x_fern_wifi_user_off"] = true,\n    },\n}\n': False,
        }
        for text, expected in cases.items():
            with self.subTest(text):
                self.settings.unlink(missing_ok=True)
                if text is not None:
                    self.settings.write_text(text)
                self.assertIs(wifi.kept_off(), expected)

    def test_radio_fault_needs_marker_without_interface(self):
        self.assertFalse(wifi.radio_fault("wlan0"))
        self.fault.write_text("")
        with patch.object(wifi, "Path", side_effect=lambda *parts: self.tmp.joinpath(*parts[1:])
                          if parts and parts[0] == "/sys/class/net" else Path(*parts)):
            self.assertTrue(wifi.radio_fault("wlan0"))
            (self.tmp / "wlan0").mkdir()
            self.assertFalse(wifi.radio_fault("wlan0"))

    def test_wait_returns_at_once(self):
        def no_status(*_):
            raise AssertionError("polled Nickel")
        with patch.object(wifi, "read_status", no_status), patch.dict(os.environ, {"KOBO_APPS_WIFI_TRACE": "1"}):
            self.settings.write_text('    ["fern_wifi_user_off"] = true,\n')
            self.assertTrue(wifi.wait_for_wifi("wlan0"))
            self.settings.unlink()
            self.fault.write_text("")
            with patch.object(wifi, "radio_fault", lambda _interface: True):
                self.assertFalse(wifi.wait_for_wifi("wlan0"))
        stages = [row.split()[1] for row in self.trace.read_text().splitlines()]
        self.assertEqual(stages, ["native_kept_off", "native_radio_fault"])

    def test_keep_off_command(self):
        # The module's main block: exercise it through a copy with the paths swapped.
        source = (ROOT / "nickelmenu/wifi.py").read_text()
        for device_path, host in (('"/mnt/onboard/.adds/koreader/settings.reader.lua"', self.settings),
                                  ('"/tmp/fern-wifi-radio-fault"', self.fault),
                                  ('"/sys/class/net"', self.tmp)):
            self.assertIn(device_path, source)
            source = source.replace(device_path, repr(str(host)))
        copy = self.tmp / "wifi.py"
        copy.write_text(source)
        keep_off = lambda: subprocess.run([sys.executable, "-I", "-B", str(copy), "--keep-off"]).returncode
        self.assertEqual(keep_off(), 1)
        self.settings.write_text('    ["wifi_was_on"] = false,\n')
        self.assertEqual(keep_off(), 1)
        self.settings.write_text('    ["fern_wifi_user_off"] = true,\n')
        self.assertEqual(keep_off(), 0)
        self.settings.write_text('    ["wifi_was_on"] = true,\n')
        # A recorded radio fault still lets Nickel try: only an explicit Off keeps it off.
        self.fault.write_text("")
        self.assertEqual(keep_off(), 1)
        (self.tmp / "wlan0").mkdir()
        self.assertEqual(keep_off(), 1)

    def test_nickelmenu_chain(self):
        lines = [line.strip() for line in (ROOT / "nickelmenu/koreader").read_text().splitlines()]
        self.assertEqual(lines[1:5], [
            "chain_always:cmd_output:3000:quiet:/usr/bin/python3 -I /mnt/onboard/.adds/kobo-launch/wifi.py --keep-off",
            "chain_success:skip:2",
            "chain_always:nickel_wifi:enable",
            "chain_always:nickel_wifi:autoconnect_silent",
        ])
        self.assertTrue(lines[5].startswith("chain_always:cmd_spawn:quiet:"))


if __name__ == "__main__":
    unittest.main()
