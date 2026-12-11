"""Libra Colour exit to Kobo Home: Bluetooth is handed over switched off.

Covers patches/koreader-v2026.07.1-monza-bt-handoff.patch on top of the other core patches
(applied to the pinned stock tree as release/build-release.py does). The hand-off block is
cut out of the staged nickel.sh and run against a fake /dev/wmtBluetooth and a fake hci0
in a temporary directory; nothing touches /dev, /sys or /mnt on the host.

Usage: python3 -B tests/bluetooth-handoff.py <repo root> <stock KOReader tree>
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

ROOT = Path(sys.argv.pop(1)).resolve() if len(sys.argv) > 1 and not sys.argv[1].startswith("-") else \
    Path(__file__).resolve().parent.parent
STOCK = Path(sys.argv.pop(1)).resolve() if len(sys.argv) > 1 and not sys.argv[1].startswith("-") else \
    Path(os.environ.get("KOREADER_STOCK", "/private/tmp/kobo-stock-baseline.AYxSSK/koreader"))
os.environ.setdefault("KOREADER_STOCK", str(STOCK))
# The Kobo runs BusyBox ash; /bin/dash is the closer host shell when present.
SHELLS = [shell for shell in ("/bin/sh", "/bin/dash") if os.access(shell, os.X_OK)]
PATCH = "patches/koreader-v2026.07.1-monza-bt-handoff.patch"
START = "    # Hand Bluetooth to Home switched off"
LOG = "/mnt/onboard/.adds/koreader/crash.log"


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


build = load("build_release", ROOT / "release/build-release.py")


def staged_nickel(target):
    """nickel.sh after the stock files get every CORE_PATCHES entry, like build-release.py."""
    for name in build.CORE_STOCK:
        destination = target / build.KOREADER / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(STOCK / name, destination)
    for patch_name, directory, only in build.CORE_PATCHES:
        text = build.patch_sections((ROOT / patch_name).read_text(), only)
        done = subprocess.run(["patch", "-p1", "-N", "-s"], cwd=target / directory, input=text,
                              capture_output=True, text=True)
        if done.returncode:
            raise AssertionError(f"{patch_name} did not apply: {done.stdout}{done.stderr}")
    return (target / build.KOREADER / "nickel.sh").read_text()


def handoff_block(nickel):
    lines = nickel.splitlines(keepends=True)
    start = next(i for i, line in enumerate(lines) if line.startswith(START))
    end = next(i for i in range(start, len(lines)) if lines[i] == "    fi\n" and lines[i - 1].startswith(
        "        echo \"Libra Colour: ${bt_handoff}\""))
    return "".join(lines[start:end + 1])


class Staged(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls._tmp = tempfile.TemporaryDirectory()
        cls.nickel = staged_nickel(Path(cls._tmp.name) / "stage")
        cls.block = handoff_block(cls.nickel)

    @classmethod
    def tearDownClass(cls):
        cls._tmp.cleanup()


class HandoffTest(Staged):
    """The hand-off block, run against a fake driver node and adapter."""

    def run_block(self, shell, driver, hci0=True, node=True):
        """driver: what the fake write does. unregisters | stays | hangs | fails."""
        tmp = Path(tempfile.mkdtemp(dir=self._tmp.name))
        hci = tmp / "hci0"
        if hci0:
            hci.mkdir()
        node_path = tmp / "wmtBluetooth"
        if node:
            node_path.write_text("")
        log, events, bin_dir = tmp / "crash.log", tmp / "events", tmp / "bin"
        bin_dir.mkdir()
        # Short real waits, so a background write gets its turn as on the Kobo.
        (bin_dir / "usleep").write_text(f'#!/bin/sh\necho "usleep $1" >>"{events}"\nsleep 0.05\n')
        (bin_dir / "usleep").chmod(0o755)
        write = {
            "unregisters": f'rmdir "{hci}"',
            "stays": ":",
            "hangs": "sleep 30",
            "fails": "return 1",
        }[driver]
        fake = (f'fake_bt_write() {{\n    echo "write $(cat)" >>"{events}"\n    {write}\n}}\n')
        code = self.block.replace("echo 0 >/dev/wmtBluetooth", "echo 0 | fake_bt_write")
        code = (code.replace("-c /dev/wmtBluetooth", f'-e "{node_path}"')
                .replace("/sys/class/bluetooth/hci0", str(hci)).replace(LOG, str(log)))
        masked = code.replace(str(tmp), "<fake>").replace("/dev/null", "<null>")
        for device_path in ("/dev/", "/sys/", "/mnt/"):
            self.assertNotIn(device_path, masked, "unredirected device path in the hand-off")
        script = tmp / "handoff.sh"
        script.write_text(fake + code)
        started = time.monotonic()
        with open(tmp / "out", "w") as out:
            done = subprocess.run([shell, str(script)], stdout=out, stderr=subprocess.STDOUT, timeout=20,
                                  env=dict(os.environ, PATH=f"{bin_dir}:{os.environ['PATH']}"))
        elapsed = time.monotonic() - started
        text = lambda path: path.read_text() if path.exists() else ""
        return done.returncode, elapsed, text(events).splitlines(), text(log), hci.exists()

    def each_shell(self, check):
        for shell in SHELLS:
            with self.subTest(shell=shell):
                check(shell)

    def test_adapter_present_is_switched_off(self):
        def check(shell):
            code, _, events, log, hci = self.run_block(shell, "unregisters")
            self.assertEqual(code, 0)
            self.assertIn("write 0", events)
            self.assertFalse(hci)
            self.assertEqual(log, "Libra Colour: Bluetooth off for Home\n")
        self.each_shell(check)

    def test_adapter_absent_changes_nothing(self):
        def check(shell):
            code, _, events, log, _ = self.run_block(shell, "unregisters", hci0=False)
            self.assertEqual((code, events, log), (0, [], ""))
        self.each_shell(check)

    def test_no_bluetooth_node_changes_nothing(self):
        def check(shell):
            code, _, events, log, hci = self.run_block(shell, "unregisters", node=False)
            self.assertEqual((code, events, log, hci), (0, [], "", True))
        self.each_shell(check)

    def test_adapter_that_stays_is_waited_for_at_most_3_s(self):
        def check(shell):
            code, _, events, log, hci = self.run_block(shell, "stays")
            self.assertEqual(code, 0)
            self.assertTrue(hci)
            self.assertEqual([e for e in events if e.startswith("usleep")], ["usleep 250000"] * 12)
            self.assertIn("still registered after 3 s", log)
        self.each_shell(check)

    def test_stuck_write_never_holds_up_home(self):
        def check(shell):
            code, elapsed, events, log, _ = self.run_block(shell, "hangs")
            self.assertEqual(code, 0)
            self.assertLess(elapsed, 10, "Home waited for the stuck write")
            self.assertIn("still registered after 3 s", log)
        self.each_shell(check)

    def test_failed_write_is_logged(self):
        def check(shell):
            code, _, _, log, _ = self.run_block(shell, "fails")
            self.assertEqual(code, 0)
            self.assertIn("still registered after 3 s", log)
        self.each_shell(check)


class PlacementTest(Staged):
    """Where the hand-off sits in the staged nickel.sh."""

    def test_after_wifi_off_and_before_home_starts(self):
        nickel = self.nickel
        wifi_off = nickel.index('"${KOREADER_DIR}"/wmt-wifi-power.sh off')
        branch = nickel.index('elif [ "${PRODUCT}" = "monzaKobo" ]')
        handoff = nickel.index(START)
        home = nickel.index("/usr/local/Kobo/nickel -platform kobo &")
        self.assertLess(wifi_off, branch)
        self.assertLess(branch, handoff)
        self.assertLess(handoff, home)
        # Only the Libra Colour firmware 6 branch: the next branch starts after Home.
        self.assertLess(home, nickel.index("\nelse\n", handoff))

    def test_listed_after_the_radio_patch(self):
        names = [entry[0] for entry in build.CORE_PATCHES]
        self.assertIn(PATCH, names)
        self.assertGreater(names.index(PATCH), names.index("patches/koreader-v2026.07.1-wifi-radio-fault.patch"))
        self.assertGreater(names.index(PATCH), names.index("patches/koreader-v2026.07.1-monza-exit.patch"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
