# run-host:
# covers: patches/koreader-v2026.07.1-wifi-radio-fault.patch patches/koreader-v2026.07.1-wifi-fixes.patch
# covers: patches/koreader-v2026.07.1-radio-log-autosave.patch patches/koreader-v2026.07.1-monza-manual-wifi.patch
# covers: patches/koreader-v2026.07.1-wifi-auto-restart.patch release/build-release.py
# scans: patches/koreader-v2026.07.1-*.patch
# tier: everyday
"""The scripts that switch the Wi-Fi radio: checked, bounded power changes and the fault markers.

Runs the built wmt-wifi-power.sh, enable-wifi.sh and disable-wifi.sh, each under /bin/sh and /bin/dash, with a
stand-in radio: the write to the radio answers from a queue, the interface appears on cue, and every wait is
counted instead of waited. Every device path points into a temporary folder. Real time passes only while a
radio log is saved in the background: the caller has to be back within a second, on the quickest of a few tries.
"""
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.path[:0] = [str(Path(__file__).resolve().parents[1] / "support"), str(Path(__file__).resolve().parent / "support")]
import core  # tests/radio/support/core.py
from standins import StandIns, run_tests, wait_for, within  # tests/support/standins.py

t = unittest.TestCase()
_folder = tempfile.TemporaryDirectory()
built = core.build(Path(_folder.name) / "stage", "enable-wifi.sh", "disable-wifi.sh", "nickel.sh", "wmt-wifi-power.sh")
HELPER = built["wmt-wifi-power.sh"]


class Device:
    """A stand-in radio. writes: what each write to it does, in order. "ok": it works, and the interface is there
    after a power-on; "late": it says it worked, no interface yet; "eio": an error."""

    def __init__(self, shell, writes="", appears_after_sleeps=None, alive=0, marks=(), state=None, tool=None, limit=None):
        self.shell = shell
        self.tmp = tmp = Path(tempfile.mkdtemp(dir=_folder.name))
        self.bin, self.net, self.log = StandIns(tmp / "bin"), tmp / "net", tmp / "log"
        self.fault, self.off_failed, self.off_recovered, self.deaf, self.radio_log_state = (
            tmp / name for name in ("fault", "off-failed", "off-recovered", "deaf", "radio-log-state"))
        self.tool = tmp / "tools.sh"
        self.net.mkdir()
        for mark in marks:
            getattr(self, mark).write_text("")
        if state:
            self.radio_log_state.write_text(state + "\n")
        (tmp / "writes").write_text(writes + "\n")
        (tmp / "sleeps").write_text("0\n")
        (tmp / "alive").write_text(f"{alive}\n")
        appear = "" if appears_after_sleeps is None else (
            f'[ "$n" -lt {appears_after_sleeps} ] || mkdir -p "{self.net}/wlan0"\n')
        for name in ("sleep", "usleep"):
            self.bin.add(name, f'read -r n <"{tmp}/sleeps"; n=$((n + 1)); echo "$n" >"{tmp}/sleeps"\n'
                               f'echo "{name} $1" >>"{self.log}"\n{appear}exit 0\n')
        # pkill -0 wpa_supplicant: alive for the first checks.
        self.bin.add("pkill", f'read -r n <"{tmp}/alive"; [ "$n" -gt 0 ] || exit 1\n'
                              f'echo $((n - 1)) >"{tmp}/alive"; echo "pkill $*" >>"{self.log}"\n')
        # The firmware's setsid; what it starts is the shell that saves the radio log.
        self.bin.add("setsid", f'echo "setsid $1" >>"{tmp}/sessions"\nexec "$@"\n')
        # The limit of that save, in real time. It also ends when the test is over.
        self.bin.add("nap", f'n=0; while [ "$n" -lt $(($1 * 20)) ] && [ -d "{tmp}" ] && [ ! -e "{tmp}/over" ]; do\n'
                            "/bin/sleep 0.05; n=$((n + 1)); done\n")
        if tool:
            self.tool.write_text(f'echo "$*" >>"{tmp}/tool-calls"\necho "$$" >"{tmp}/tool-pid"\n' + {
                # The tool always exits 0 and says on its first line whether it saved. This one works until
                # the test lets it end (30 s at most).
                "ok": f'n=0; until [ -e "{tmp}/go" ] || [ "$n" -ge 600 ]; do /bin/sleep 0.05; n=$((n + 1)); done\n'
                      'echo "Saved radio-log-20261210-120000.txt in .adds/fern-tools: 10 kernel lines."\n',
                "fail": 'echo "Could not save the radio log. Check the free storage."\n',
                "stuck": "exec /bin/sleep 120\n",
            }[tool])
        self.script = tmp / "wmt-wifi-power.sh"
        self.script.write_text(self.fake_helper(limit))

    def fake_helper(self, limit):
        """The built helper with every device path pointed at this radio."""
        write = (f'wmt_write() {{\n    echo "write $1" >>"{self.log}"\n'
                 f'    read -r result rest <"{self.tmp}/writes"; echo "$rest" >"{self.tmp}/writes"\n'
                 f'    [ "$result" = late ] && return 0\n'
                 f'    [ "$result" = ok ] && {{ [ "$1" = 0 ] || mkdir -p "{self.net}/wlan0"; return 0; }}\n'
                 f'    echo "echo: write error: Input/output error" >&2; return 1\n}}')
        original = 'wmt_write() {\n    echo "${1}" >/dev/wmtWifi\n}'
        t.assertEqual(HELPER.count(original), 1, "wmt_write changed; update the stand-in radio")
        # The radio log's watcher waits in real time: the stand-in sleep is the radio's clock.
        t.assertEqual(HELPER.count('(sleep "$3"; kill "$job")'), 1, "radio log watcher changed; update the test")
        t.assertEqual(HELPER.count("RADIO_LOG_LIMIT=20\n"), 1, "a radio log gets 20 s")
        text = core.redirect(HELPER.replace(original, write), {
            "/sys/class/net/": f"{self.net}/", "/tmp/fern-wifi-radio-fault": self.fault,
            "/tmp/fern-wifi-off-failed": self.off_failed, "/tmp/fern-wifi-off-recovered": self.off_recovered,
            "/tmp/fern-wifi-radio-deaf": self.deaf, "/tmp/fern-wifi-radio-log": self.radio_log_state,
            "/mnt/onboard/.adds/fern-tools/tools.sh": self.tool, '(sleep "$3"': '(nap "$3"'})
        if limit is not None:
            text = text.replace("RADIO_LOG_LIMIT=20\n", f"RADIO_LOG_LIMIT={limit}\n")
        core.no_device_paths(text, self.tmp)
        return text

    def run(self, mode, script=None, **env):
        # A background save that kept the output open, or that is waited for, ends in this limit.
        return subprocess.run([self.shell, str(script or self.script), *([mode] if mode else [])], cwd=self.tmp,
                              env=dict(os.environ, PATH=self.bin.path(), INTERFACE="wlan0", **env),
                              capture_output=True, text=True, timeout=25)

    def events(self):
        return self.log.read_text().splitlines() if self.log.exists() else []

    def calls(self):
        path = self.tmp / "tool-calls"
        return path.read_text().splitlines() if path.exists() else []

    def log_state(self):
        return self.radio_log_state.read_text().strip() if self.radio_log_state.exists() else None

    def state_after(self):
        """The result of the save, which runs on after the helper has exited."""
        (self.tmp / "go").write_text("")
        wait_for(lambda: self.log_state() != "running")
        return self.log_state()

    def close(self):
        (self.tmp / "over").write_text("")
        shutil.rmtree(self.tmp, ignore_errors=True)


def radios(cases):
    """Runs cases(radio) for each shell; radio(...) makes a new radio."""
    for shell in core.shells():
        made = []

        def radio(writes="", **options):
            made.append(Device(shell, writes, **options))
            return made[-1]
        try:
            cases(radio)
        except Exception:
            print(f"under {shell}:", flush=True)
            raise
        finally:
            for device in made:
                device.close()


# ---- wmt-wifi-power.sh: bounded, checked writes and the fault markers

def test_power_on_ok_clears_stale_fault():
    def cases(radio):
        device = radio("ok", marks=["fault"])
        done = device.run("on")
        t.assertEqual(done.returncode, 0, done.stderr)
        t.assertEqual(device.events(), ["write 1"])
        t.assertFalse(device.fault.exists())
    radios(cases)


def test_failed_write_then_interface_counts_as_on():
    def cases(radio):
        for writes, sleeps in (("eio", 1), ("eio eio", 2)):  # after the first write, after the retry
            device = radio(writes, appears_after_sleeps=sleeps, marks=["fault"])
            done = device.run("on")
            t.assertEqual(done.returncode, 0, done.stderr)
            t.assertEqual(device.events(), ["write 1", "sleep 1"] * sleeps)
            t.assertFalse(device.fault.exists())
    radios(cases)


def test_retry_succeeds():
    def cases(radio):
        device = radio("eio ok")
        done = device.run("on")
        t.assertEqual(done.returncode, 0, done.stderr)
        t.assertEqual(device.events(), ["write 1", "sleep 1", "write 1"])
        t.assertIn("retrying once", done.stderr)
        t.assertFalse(device.fault.exists())
    radios(cases)


def test_wedged_radio_records_fault_and_stops():
    def cases(radio):
        device = radio("eio eio ok")
        done = device.run("on")
        t.assertEqual(done.returncode, 3)
        # Two writes and two one-second waits, then it gives up.
        t.assertEqual(device.events(), ["write 1", "sleep 1", "write 1", "sleep 1"])
        t.assertTrue(device.fault.exists())
        t.assertIn("needs a restart", done.stderr)
    radios(cases)


def test_power_off_waits_for_supplicant_bounded():
    def cases(radio):
        device = radio("ok", alive=2)
        done = device.run("off")
        t.assertEqual(done.returncode, 0, done.stderr)
        t.assertEqual(device.events(), ["pkill -0 wpa_supplicant", "usleep 250000",
                                        "pkill -0 wpa_supplicant", "usleep 250000", "write 0"])
        device = radio("ok", alive=99)
        done = device.run("off")
        t.assertEqual(done.returncode, 0, done.stderr)
        t.assertEqual(device.events().count("usleep 250000"), 12)  # 3 s at most
        t.assertEqual(device.events()[-1], "write 0")
    radios(cases)


def test_power_off_retry_and_failure():
    def cases(radio):
        device = radio("eio ok")
        done = device.run("off")
        t.assertEqual(done.returncode, 0, done.stderr)
        t.assertEqual(device.events(), ["write 0", "sleep 1", "write 0"])
        t.assertFalse(device.fault.exists())
        device = radio("eio eio ok")
        done = device.run("off")
        t.assertEqual(done.returncode, 2)
        t.assertEqual(device.events(), ["write 0", "sleep 1", "write 0"])
        # Recorded for the next power-on, which repeats the off first.
        t.assertTrue(device.off_failed.exists())
        t.assertFalse(device.fault.exists())
        # An off that works, at once or on the second try, leaves nothing of an earlier failure.
        for writes in ("ok", "eio ok"):
            device = radio(writes, marks=["off_failed", "off_recovered"])
            done = device.run("off")
            t.assertEqual(done.returncode, 0, done.stderr)
            t.assertFalse(device.off_failed.exists())
            t.assertFalse(device.off_recovered.exists())
        # A new failed off supersedes the evidence of an earlier one.
        device = radio("eio eio", marks=["off_recovered"])
        t.assertEqual(device.run("off").returncode, 2)
        t.assertTrue(device.off_failed.exists())
        t.assertFalse(device.off_recovered.exists())
    radios(cases)


def test_power_on_after_failed_off_repeats_the_off():
    def cases(radio):
        # The driver still counts Wi-Fi as on, so "1" alone would be a silent no-op.
        device = radio("ok ok", marks=["off_failed"])
        done = device.run("on")
        t.assertEqual(done.returncode, 0, done.stderr)
        t.assertEqual(device.events(), ["write 0", "write 1"])
        t.assertFalse(device.off_failed.exists())
        t.assertFalse(device.fault.exists())
        # Kept until enable-wifi.sh knows whether wlan0 registered.
        t.assertTrue(device.off_recovered.exists())
        # Only this power-on's own repeated off counts: a leftover goes.
        device = radio("ok", marks=["off_recovered"])
        done = device.run("on")
        t.assertEqual(done.returncode, 0, done.stderr)
        t.assertFalse(device.off_recovered.exists())
        device = radio("eio ok", marks=["off_failed"])
        t.assertEqual(device.run("on").returncode, 3)
        t.assertEqual(device.events(), ["write 0"])
        t.assertTrue(device.fault.exists())
    radios(cases)


def test_unregistered():
    def cases(radio):
        device = radio()
        t.assertEqual((device.run("unregistered").returncode, device.events()), (1, []))
        t.assertFalse(device.fault.exists())
        device = radio(marks=["off_failed"])
        t.assertEqual((device.run("unregistered").returncode, device.events()), (3, []))
        t.assertTrue(device.fault.exists())
        # The power-on that repeated a failed off: the same fault.
        device = radio(marks=["off_recovered"])
        t.assertEqual((device.run("unregistered").returncode, device.events()), (3, []))
        t.assertTrue(device.fault.exists())
        t.assertFalse(device.off_recovered.exists())
    radios(cases)


def test_registered():
    def cases(radio):
        device = radio(marks=["off_recovered"])
        t.assertEqual((device.run("registered").returncode, device.events()), (0, []))
        t.assertFalse(device.off_recovered.exists())
        t.assertFalse(device.fault.exists())
    radios(cases)


def test_deaf():
    def cases(radio):
        # Fern's quiet connection found wlan0 registered but its scan never finished.
        device = radio()
        done = device.run("deaf")
        t.assertEqual((done.returncode, device.events()), (3, []))
        t.assertTrue(device.deaf.exists())
        t.assertFalse(device.fault.exists())
        t.assertIn("scan never finished; Wi-Fi needs a restart", done.stderr)
        # A power cycle of the Wi-Fi function didn't clear it on the Kobo: "on" keeps it.
        device = radio("ok", marks=["deaf"])
        t.assertEqual(device.run("on").returncode, 0)
        t.assertTrue(device.deaf.exists())
    radios(cases)


def test_usage():
    def cases(radio):
        device = radio()
        t.assertEqual((device.run("toggle").returncode, device.events()), (1, []))
    radios(cases)


# ---- The radio log it saves by itself when it first records a fault

def back_at_once(new_radio, mode):
    """Runs the helper on a new radio whose tool is at work: its caller (enable-wifi.sh, the Wi-Fi worker, the
    UI) must be back within a second."""
    def attempt():
        device = new_radio()
        return device, device.run(mode)
    took, (device, done) = within(1, attempt)
    t.assertLess(took, 1, "the caller waited for the radio log")
    # A wait would be a call of the stand-in sleep, which takes no time: only those of the radio itself are there.
    plain = new_radio(None)
    plain.run(mode)
    t.assertEqual(device.events(), plain.events(), "waits before the caller is back")
    return device, done


def test_first_fault_saves_in_the_background():
    def cases(radio):
        device, done = back_at_once(lambda tool="ok": radio("eio eio", tool=tool), "on")
        t.assertEqual(done.returncode, 3)
        t.assertTrue(device.fault.exists())
        t.assertIn("saving a radio log in the background", done.stderr)
        # It is back while the tool still works, and the tool holds none of its output.
        t.assertEqual(device.log_state(), "running")
        t.assertEqual(device.state_after(), "saved")
        t.assertEqual(device.calls(), ["radio-log"])
        t.assertFalse((device.tmp / "radio-log-state.out").exists())
        # In a session of its own, so that stopping a Wi-Fi worker does not stop the save.
        t.assertEqual((device.tmp / "sessions").read_text(), "setsid /bin/sh\n")
    radios(cases)


def test_unregistered_fault_saves_too():
    def cases(radio):
        device = radio(tool="ok", marks=["off_failed"])
        t.assertEqual(device.run("unregistered").returncode, 3)
        t.assertEqual(device.state_after(), "saved")
        t.assertEqual(device.calls(), ["radio-log"])
    radios(cases)


def test_known_fault_saves_nothing_more():
    def cases(radio):
        device = radio("eio eio", tool="ok", marks=["fault"], state="saved")
        done = device.run("on")
        t.assertEqual(done.returncode, 3)
        t.assertNotIn("radio log", done.stderr)
        time.sleep(0.3)  # for a save that should not be there
        t.assertEqual(device.calls(), [])
        t.assertEqual(device.log_state(), "saved")
    radios(cases)


def test_new_fault_replaces_an_old_state():
    def cases(radio):
        device = radio("eio eio", tool="ok", state="failed")
        t.assertEqual(device.run("on").returncode, 3)
        t.assertEqual(device.state_after(), "saved")
        t.assertEqual(device.calls(), ["radio-log"])
    radios(cases)


def test_missing_tools_save_nothing():
    def cases(radio):
        device = radio("eio eio", state="saved")
        done = device.run("on")
        t.assertEqual(done.returncode, 3)
        t.assertIn("no radio log saved: the Fern tools are not installed", done.stderr)
        t.assertFalse(device.radio_log_state.exists())
    radios(cases)


def test_failed_save_is_recorded():
    def cases(radio):
        device = radio("eio eio", tool="fail")
        t.assertEqual(device.run("on").returncode, 3)
        t.assertEqual(device.state_after(), "failed")
    radios(cases)


def test_stuck_save_is_stopped():
    def cases(radio):
        device, done = back_at_once(lambda tool="stuck": radio("eio eio", tool=tool, limit=1), "on")
        t.assertEqual(done.returncode, 3)
        t.assertEqual(device.state_after(), "failed")

        def stopped():
            stuck = radio("eio eio", tool="stuck", limit=1)
            stuck.run("on")
            return stuck.state_after()
        took, state = within(6, stopped)
        t.assertEqual(state, "failed")
        t.assertGreaterEqual(took, 1, "the save had its second")
        t.assertLess(took, 6, "a save past its limit goes on")
        t.assertEqual(device.calls(), ["radio-log"])
        pid = int((device.tmp / "tool-pid").read_text())
        t.assertTrue(wait_for(lambda: gone(pid), 10), "the tool was stopped")
    radios(cases)


def gone(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return True
    return False


def test_deaf_radio_saves_once():
    def cases(radio):
        device, done = back_at_once(lambda tool="ok": radio(tool=tool), "deaf")
        t.assertEqual(done.returncode, 3)
        t.assertEqual(device.log_state(), "running")
        t.assertEqual(device.state_after(), "saved")
        t.assertEqual(device.calls(), ["radio-log"])
        # Recorded already: nothing more.
        t.assertEqual(device.run("deaf").returncode, 3)
        time.sleep(0.3)  # for a save that should not be there
        t.assertEqual(device.calls(), ["radio-log"])
    radios(cases)


def test_deaf_radio_keeps_its_log_across_a_power_on():
    # 11.5 Y5: a Wi-Fi On that powers the radio without connecting used to clear the log
    # state but not the deaf marker, so the next wake saved a second log for one fault.
    def cases(radio):
        device = radio("ok", tool="ok")
        device.run("deaf")
        t.assertEqual(device.state_after(), "saved")
        done = device.run("on")
        t.assertEqual(done.returncode, 0, done.stderr)
        t.assertTrue(device.deaf.exists())
        t.assertEqual(device.log_state(), "saved")
        t.assertEqual(device.calls(), ["radio-log"])
    radios(cases)


def test_power_on_clears_the_state():
    def cases(radio):
        device = radio("ok", tool="ok", marks=["fault"], state="saved")
        done = device.run("on")
        t.assertEqual(done.returncode, 0, done.stderr)
        t.assertFalse(device.fault.exists())
        t.assertFalse(device.radio_log_state.exists())
        t.assertEqual(device.calls(), [])
    radios(cases)


# ---- enable-wifi.sh --monza-manual on that radio

def enable(device, manual=True, supplicant_answers=False, answer="PONG"):
    tmp = device.tmp
    (tmp / "modules").write_text("wmt_drv 1 0\nwmt_chrdev_wifi 1 0\nwmt_cdev_bt 1 0\nwlan_drv_gen4m 1 0\n")
    sockets = tmp / "wpa"
    sockets.mkdir()
    text = built["enable-wifi.sh"]
    t.assertIn("echo 1 >/dev/wmtWifi", text)  # the stock path stays for other callers
    text = core.redirect(text, {
        "/proc/modules": tmp / "modules", "/proc/driver/wmt_dbg": tmp / "wmt_dbg",
        "/sys/class/net/": f"{device.net}/", "/var/run/wpa_supplicant": sockets, "/dev/wmtWifi": tmp / "stock-write",
        "/mnt/onboard/.kobo/wpa_supplicant.conf": tmp / "absent.conf",
        'for fd in /proc/"$$"/fd/*; do': "for fd in; do"})
    for name in ("insmod", "ifconfig"):
        device.bin.add(name, f'echo "{name} $*" >>"{device.log}"\n')
    device.bin.add("wpa_supplicant", f'echo "wpa_supplicant" >>"{device.log}"\n')
    device.bin.add("wpa_cli", f'echo "wpa_cli $*" >>"{device.log}"; echo "{answer}"\n')
    if supplicant_answers:  # the script looks for a real socket
        os.chdir(sockets)  # a socket's path must be short
        with socket.socket(socket.AF_UNIX) as control:
            control.bind("wlan0")
        os.chdir(core.REPO)
    # The helper as the script starts it, under the shell of this run.
    device.script.rename(tmp / "helper.sh")
    StandIns(tmp).add("wmt-wifi-power.sh", f'exec {device.shell} "{tmp}/helper.sh" "$@"\n')
    script = tmp / "enable-wifi.sh"
    script.write_text(text)
    return device.run("--monza-manual" if manual else "", script, WIFI_MODULE="wlan_drv_gen4m", PLATFORM="mt8113t-ntx")


def writes(device):
    return [event for event in device.events() if event.startswith("write ")]


def test_enable_connects_the_supplicant():
    def cases(radio):
        device = radio("ok")
        done = enable(device, supplicant_answers=True)
        t.assertEqual(done.returncode, 0, done.stderr)
        t.assertEqual(writes(device), ["write 1"])
        t.assertEqual(device.events()[-3:], ["ifconfig wlan0 up", "wpa_supplicant",
                                              f"wpa_cli -p {device.tmp / 'wpa'} -i wlan0 ping"])
        t.assertFalse((device.tmp / "stock-write").exists(), "the unchecked power-on is not for this caller")
    radios(cases)


def test_a_supplicant_that_does_not_answer_is_a_failure():
    def cases(radio):
        for case in ({"supplicant_answers": False}, {"supplicant_answers": True, "answer": "FAIL"}):
            device = radio("ok")
            done = enable(device, **case)
            t.assertEqual(done.returncode, 1, case)
            t.assertIn("did not answer PING", done.stderr)
            asked = [event for event in device.events() if event.startswith("wpa_cli")]
            t.assertEqual(len(asked), 5 if case["supplicant_answers"] else 0, "at most five questions")
            t.assertEqual(device.events()[-1], "wpa_cli -p %s -i wlan0 ping" % (device.tmp / "wpa") if asked else "usleep 250000")
            t.assertEqual(device.events().count("usleep 250000"), 1 + 4, "and 1 s more")
            t.assertFalse(device.fault.exists(), "not a fault of the radio")
    radios(cases)


def test_wedged_radio_exits_3_before_supplicant():
    def cases(radio):
        device = radio("eio eio")
        done = enable(device)
        t.assertEqual(done.returncode, 3, done.stderr)
        t.assertNotIn("wpa_supplicant", device.events())
        t.assertFalse(any(event.startswith("ifconfig") for event in device.events()))
        t.assertTrue(device.fault.exists())
        t.assertEqual(sum(event == "write 1" for event in device.events()), 2)
    radios(cases)


def test_slow_interface_gets_five_seconds():
    # Power-on succeeds but registration lags (as after the refused suspends). Three
    # sleeps precede the poll; the interface shows up on the tenth 250 ms poll.
    def cases(radio):
        device = radio("late", appears_after_sleeps=13)
        done = enable(device)
        t.assertIn("wpa_supplicant", device.events(), done.stderr)
        t.assertNotIn("did not come up", done.stderr)
        # The stand-in supplicant has no control socket, so the PING check reports it.
        t.assertEqual(done.returncode, 1)
        t.assertIn("did not answer PING", done.stderr)
    radios(cases)


def test_missing_interface_gives_up_after_five_seconds():
    def cases(radio):
        device = radio("late")
        done = enable(device)
        t.assertEqual(done.returncode, 1)
        t.assertIn("did not come up", done.stderr)
        t.assertNotIn("wpa_supplicant", device.events())
        t.assertEqual(device.events().count("usleep 250000"), 1 + 20)
        t.assertFalse(device.fault.exists())
        t.assertFalse(device.off_recovered.exists())
    radios(cases)


def test_leftover_off_evidence_never_makes_a_fault():
    # A bring-up stopped between its power-on and the interface check (a killed worker)
    # can leave the evidence behind. A later ordinary failure stays ordinary: exit 1, no
    # fault marker, so no restart notice and no Wi-Fi restart.
    def cases(radio):
        device = radio("late", marks=["off_recovered"])
        done = enable(device)
        t.assertEqual(done.returncode, 1, done.stderr)
        t.assertIn("did not come up", done.stderr)
        t.assertFalse(device.fault.exists())
        t.assertFalse(device.off_recovered.exists())
    radios(cases)


def test_failed_off_before_enable():
    def cases(radio):
        # The earlier exit's power-off failed twice; this bring-up repeats the off first.
        device = radio("ok ok", marks=["off_failed"])
        done = enable(device)
        t.assertEqual(writes(device), ["write 0", "write 1"])
        t.assertIn("wpa_supplicant", device.events(), done.stderr)
        t.assertFalse(device.off_failed.exists())
        # wlan0 registered: nothing is left that a later failure could count.
        t.assertFalse(device.off_recovered.exists())
        t.assertFalse(device.fault.exists())
        # Still failing: a recorded fault, no supplicant.
        device = radio("eio", marks=["off_failed"])
        t.assertEqual(enable(device).returncode, 3)
        t.assertNotIn("wpa_supplicant", device.events())
        t.assertTrue(device.fault.exists())
    radios(cases)


def test_failed_off_then_interface_never_registers():
    # docs/wifi-radio.md, Interface wait: the repeated "0" and the "1" both succeed, but
    # wlan0 never registers. That is the same fault (exit 3, marker recorded).
    def cases(radio):
        device = radio("ok late", marks=["off_failed"])
        done = enable(device)
        t.assertEqual(writes(device), ["write 0", "write 1"])
        t.assertIn("did not come up", done.stderr)
        t.assertNotIn("wpa_supplicant", device.events())
        t.assertTrue(device.fault.exists(), f"no fault marker (exit {done.returncode})")
        t.assertEqual(done.returncode, 3, done.stderr)
        t.assertFalse(device.off_failed.exists() or device.off_recovered.exists())
    radios(cases)


# ---- disable-wifi.sh on that radio

def disable(device):
    tmp = device.tmp
    (tmp / "resolv.conf").write_text("nameserver 192.0.2.1\n")
    text = core.redirect(built["disable-wifi.sh"], {
        "/etc/resolv.conf": tmp / "resolv.conf", "/tmp/resolv.ko": tmp / "resolv.ko", "/sbin/dhcpcd": tmp / "no-dhcpcd"})
    for name in ("killall", "wpa_cli", "ifconfig", "rmmod"):
        device.bin.add(name, f'echo "{name} $*" >>"{device.log}"\n')
    device.bin.add("md5sum", "echo same\n")
    device.script.rename(tmp / "helper.sh")
    StandIns(tmp).add("wmt-wifi-power.sh", f'exec {device.shell} "{tmp}/helper.sh" "$@"\n')
    script = tmp / "disable-wifi.sh"
    script.write_text(text)
    return device.run("", script, WIFI_MODULE="wlan_drv_gen4m", PLATFORM="mt8113t-ntx")


def test_disable_powers_off_last_and_reports_a_failure():
    def cases(radio):
        device = radio("ok")
        done = disable(device)
        t.assertEqual(done.returncode, 0, done.stderr)
        # The supplicant and the interface go first, the modules stay loaded.
        t.assertEqual(device.events(), ["killall -q -TERM udhcpc default.script dhcpcd", "wpa_cli -i wlan0 terminate",
                                        "ifconfig wlan0 down", "write 0"])
        device = radio("eio eio")
        t.assertEqual(disable(device).returncode, 2)
        t.assertEqual(device.events()[-3:], ["write 0", "sleep 1", "write 0"])
        t.assertTrue(device.off_failed.exists())
    radios(cases)


# ---- Where the built scripts call the helper, and what the release package says about it

def test_call_sites():
    enable = built["enable-wifi.sh"]
    t.assertIn('./wmt-wifi-power.sh on || exit $?', enable)
    t.assertIn("./wmt-wifi-power.sh unregistered\n        exit $?", enable)
    t.assertIn("    fi\n    # Registered: an earlier failed power-off no longer matters.\n"
               "    ./wmt-wifi-power.sh registered\nelse", enable)
    t.assertIn('[ "${attempts}" -lt 20 ]', enable)
    t.assertIn("./wmt-wifi-power.sh off", built["disable-wifi.sh"])
    t.assertNotIn("echo 0 >/dev/wmtWifi", built["disable-wifi.sh"])
    t.assertIn('"${KOREADER_DIR}"/wmt-wifi-power.sh off', built["nickel.sh"])
    t.assertNotIn("echo 0 >/dev/wmtWifi", built["nickel.sh"])
    t.assertIn("obtain-ip.sh wmt-wifi-power.sh", built["nickel.sh"])


def test_package_lists():
    release = core.release()
    t.assertIn("wmt-wifi-power.sh", release.CORE_NEW)
    t.assertEqual(release.sha256_file(core.stock() / "disable-wifi.sh"), release.CORE_STOCK["disable-wifi.sh"])
    # The radio patch, then the restart patch, after every other Wi-Fi patch they build on.
    names = [entry[0] for entry in release.CORE_PATCHES]
    radio = names.index("patches/koreader-v2026.07.1-wifi-radio-fault.patch")
    t.assertEqual(names[radio + 1], "patches/koreader-v2026.07.1-wifi-auto-restart.patch")
    for earlier in ("monza-manual-wifi", "wifi-launch-trace", "quiet-wake"):
        t.assertLess(names.index(f"patches/koreader-v2026.07.1-{earlier}.patch"), radio)
    # The bug fixes build on the radio log patch, the last of those.
    fixes = names.index("patches/koreader-v2026.07.1-wifi-fixes.patch")
    t.assertEqual(names[fixes - 1], "patches/koreader-v2026.07.1-radio-log-autosave.patch")


if __name__ == "__main__":
    status = run_tests(globals(), workers=4)
    _folder.cleanup()
    sys.exit(status)
