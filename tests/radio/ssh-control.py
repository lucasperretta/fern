# run-host:
# covers: ssh/control.sh
# tier: everyday
"""SSH on the Kobo: ssh/control.sh, the script behind Start SSH and Stop SSH in Fern and on Kobo Home.

Runs the whole script under /bin/sh and /bin/dash in a small copy of the Kobo's folders. The SSH server is a
stand-in that notes the options it was started with, and a stand-in takes the place of every signal: no server
starts, no process is signaled and no port opens. The lock is a real one, and waits are counted.
"""
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path[:0] = [str(Path(__file__).resolve().parents[1] / "support"), str(Path(__file__).resolve().parent / "support")]
import core  # tests/radio/support/core.py
from standins import StandIns, run_tests, wait_for  # tests/support/standins.py

t = unittest.TestCase()
_folder = tempfile.TemporaryDirectory()
SCRIPT = (core.REPO / "ssh/control.sh").read_text()
DIGEST = "dd3144c3fa47194bfb8e761ac7ec030b12bf5b04e520e2acff38fa3672d154c8"
ON = "SSH is on at 192.0.2.5:2222.\n"
OFF = "SSH is off. Its listener and connections are closed.\n"
BUSY = "Another SSH control is running. Try again.\n"
SERVER = 4242  # the numbers of processes exist only in this test's own folder


class Kobo:
    def __init__(self, shell):
        self.shell = shell
        self.root = root = Path(tempfile.mkdtemp(dir=_folder.name)).resolve()
        self.state, self.usb = root / "home/root/.local-ssh", root / "mnt/onboard/.adds/local-ssh"
        self.marker, self.server = self.state / "stopped", self.state / "dropbear"
        self.bin = StandIns(root / "bin")
        (root / "home/root").mkdir(parents=True)
        (root / "proc/net").mkdir(parents=True)
        (root / "sys/class/net/wlan0").mkdir(parents=True)
        self.put("proc/mounts", f"devpts {root}/dev/pts devpts rw 0 0\n")
        self.put("mnt/onboard/.adds/local-ssh/dropbear", "the pinned server\n")
        self.put("mnt/onboard/.adds/local-ssh/authorized_keys", "ssh-ed25519 AAAAclient test\n")
        self.put("mnt/onboard/.adds/local-ssh/hostkey.import", "a host key\n")
        self.put("behavior", "listens\n")
        self.address("192.0.2.5")
        self.sockets()
        self.put("user", "0\n")
        self.bin.add("id", f'cat "{root}/user"\n')
        self.bin.record("sync")
        self.bin.add("ip", f'read -r address <"{root}/address" && [ "$*" = "-4 addr show dev wlan0" ] || exit 1\n'
                           'echo "    inet $address/24 brd 192.0.2.255 scope global wlan0"\n')
        self.bin.add("sha256sum", 'read -r text <"$1"; case "$text" in "the pinned server") sum=%s ;; *) sum=0bad ;; esac\n'
                                  'echo "$sum  $1"\n' % DIGEST)
        self.bin.add("flock", f"""exec "{sys.executable}" -I -S -c '
import fcntl, sys
assert sys.argv[1:] == ["-n", "9"]
try: fcntl.flock(9, fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError: sys.exit(1)' "$@"\n""")
        # A wait: for the server this script just started, for the test, or for nothing. None outlives the test.
        self.bin.record("sleep", f"""until [ ! -d "{root}" ]; do
            if [ "$ACTION" != stop ] && [ -e "{root}/starting" ]; then
                if [ -e "{root}/started" ] && [ ! -e "{root}/gate" ]; then rm -f "{root}/starting" "{root}/started"; break; fi
            elif [ -z "$WAITS_FOR" ] || [ -e "$WAITS_FOR" ]; then break; fi
            /bin/sleep 0.02
        done\n""")
        # The server: a process with the file it runs, its socket and its number in the file -P names.
        # It asks for the lock in a shell of its own, because dash ends the whole script when ":" cannot be redirected.
        self.bin.record("setsid", f"""if (: >&9) 2>/dev/null; then echo "the server holds the lock" >>"{root}/faults"; fi
            read -r behavior <"{root}/behavior"
            if [ "$behavior" != dies ]; then
                mkdir -p "{root}/proc/{SERVER}/fd"; ln -s "$1" "{root}/proc/{SERVER}/exe"
                while [ $# -gt 1 ]; do case "$1" in -P) pidfile=$2 ;; -p) endpoint=$2 ;; esac; shift; done
                echo {SERVER} >"$pidfile"
            fi
            if [ "$behavior" = listens ]; then
                ln -s "socket:[777]" "{root}/proc/{SERVER}/fd/4"; echo "${{endpoint%:*}}" >"{root}/bound"
                cat "{root}/row-${{endpoint%:*}}" >>"{root}/proc/net/tcp"
            fi
            : >"{root}/started"\n""")
        # A signal: the process ends, unless it is one that takes only KILL, or none.
        self.bin.record("send-signal", f"""hard=
            if [ -e "{root}/proc/$2/hard" ]; then read -r hard <"{root}/proc/$2/hard" || :; fi
            case "$hard$1" in never*|KILL-TERM) exit 0 ;; esac
            [ -d "{root}/proc/$2" ] || exit 1
            rm -rf "{root}/proc/$2"
            if [ "$2" = {SERVER} ]; then rm -f "{root}/bound"; head -n 1 "{root}/proc/net/tcp" >"{root}/rest"
                cat "{root}/rest" >"{root}/proc/net/tcp"; fi\n""")
        text = core.redirect(SCRIPT, {
            "PATH=/usr/sbin:/usr/bin:/sbin:/bin\n": "PATH=$STAND_INS\n",
            'kill -TERM "$listener"': 'send-signal -TERM "$listener"', 'kill "-$signal"': 'send-signal "-$signal"'})
        t.assertNotRegex(text, r"(^|[;|&\s])kill\s", "a signal that would reach a real process")
        # This test's own folder comes after the Kobo's paths: under /tmp it would be taken for one of them.
        text = core.redirect(core.sandbox(text, root), {
            'setsid "$bin" -F': f': >"{root}/starting"; setsid "$bin" -F'})
        self.script = self.put("control.sh", text)

    def put(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        return path

    def address(self, address):
        self.put("address", address + "\n" if address else "")

    @staticmethod
    def endpoint(address, port=2222):
        return "".join("%02X" % int(part) for part in reversed(address.split("."))) + ":%04X" % port

    def sockets(self, *rows):
        """/proc/net/tcp. A row: local address, state, and the number of the socket."""
        line = "   0: %s 00000000:0000 %s 00000000:00000000 00:00000000 00000000     0        0 %d 1\n"
        self.put("proc/net/tcp", "  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid\n"
                 + "".join(line % (self.endpoint(address), state, inode) for address, state, inode in rows))
        for address in ("192.0.2.5", "192.0.2.6"):
            self.put("row-" + address, line % (self.endpoint(address), "0A", 777))

    def process(self, pid, runs=None, hard=""):
        """One more process. runs: its program, else the server's own file, as a connection has."""
        (self.root / f"proc/{pid}").mkdir()
        (self.root / f"proc/{pid}/exe").symlink_to(runs or self.server)
        self.put(f"proc/{pid}/hard", hard + "\n")

    def start(self, *words, waits_for=""):
        return subprocess.Popen([self.shell, str(self.script), *words], cwd=self.root, text=True, stdin=subprocess.DEVNULL,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                env=dict(os.environ, STAND_INS=self.bin.path(), ACTION=" ".join(words),
                                         WAITS_FOR=str(waits_for)))

    def end(self, process):
        output, _ = process.communicate(timeout=60)
        t.assertNotIn("not found", output)
        t.assertFalse((self.root / "faults").exists(), "the server inherits the script's lock")
        return process.returncode, output

    def run(self, *words):
        return self.end(self.start(*words))

    @property
    def bound(self):
        path = self.root / "bound"
        return path.read_text().strip() if path.exists() else None

    @property
    def running(self):
        return sorted(int(path.name) for path in (self.root / "proc").iterdir() if path.name.isdigit())

    def starts(self):
        return self.bin.calls("setsid")

    def signals(self):
        return self.bin.calls("send-signal")

    def waits(self):
        calls = self.bin.calls("sleep")
        t.assertLessEqual(set(calls), {"1"}, "each wait is one second")
        return len(calls)


def kobos(cases):
    for shell in core.shells():
        made = []

        def kobo():
            made.append(Kobo(shell))
            return made[-1]
        try:
            cases(kobo)
        except Exception:
            print(f"under {shell}:", flush=True)
            raise
        finally:
            for device in made:
                shutil.rmtree(device.root, ignore_errors=True)


def mode(path):
    return stat.S_IMODE(path.stat().st_mode)


# ---- What Start SSH does

def test_start_runs_the_server_with_its_options():
    def cases(kobo):
        device = kobo()
        t.assertEqual(device.run("start"), (0, ON))
        s = device.state
        # Keys only, never a password (-s), no forwarding (-j -k), this app's own keys, one address of one interface.
        t.assertEqual(device.starts(), [
            f"{s}/dropbear -F -s -j -k -r {s}/settings/SSH/dropbear_ed25519_host_key -D {s}/settings/SSH "
            f"-P {s}/listener.pid -l wlan0 -p 192.0.2.5:2222"])
        t.assertEqual(device.waits(), 1)
        # The keys and the server come from the storage a computer can write: copied once, private to root.
        t.assertEqual((s / "settings/SSH/dropbear_ed25519_host_key").read_text(), "a host key\n")
        t.assertFalse((device.usb / "hostkey.import").exists(), "the staged host key does not stay on the storage")
        t.assertEqual((s / "settings/SSH/authorized_keys").read_text(), "ssh-ed25519 AAAAclient test\n")
        for name, expected in (("settings/SSH/dropbear_ed25519_host_key", 0o600), ("settings/SSH/authorized_keys", 0o600),
                               ("dropbear", 0o700), ("settings/SSH", 0o700), ("settings", 0o700), (".", 0o700)):
            t.assertEqual(mode(s / name), expected, name)
        # On already: nothing starts.
        t.assertEqual(device.run("start"), (0, ON))
        t.assertEqual(len(device.starts()), 1)
        t.assertEqual(device.signals(), [])
    kobos(cases)


def test_start_refuses_what_is_not_as_installed():
    def cases(kobo):
        def refused(message, change, installed=False):
            device = kobo()
            if installed:
                t.assertEqual(device.run("start")[0], 0)
                t.assertEqual(device.run("stop"), (0, OFF))
            change(device)
            before = len(device.starts())
            t.assertEqual(device.run("start"), (1, message + "\n"))
            t.assertEqual(len(device.starts()), before, message)
            t.assertIsNone(device.bound, message)
            return device
        usb = "mnt/onboard/.adds/local-ssh/"
        refused("The staged SSH host key is empty.", lambda d: d.put(usb + "hostkey.import", ""))
        refused("SSH host key is missing. Restore the USB import.", lambda d: (d.usb / "hostkey.import").unlink())
        refused("Staged host key differs from the installed key.",
                lambda d: d.put(usb + "hostkey.import", "another host key\n"), installed=True)
        refused("USB client public key is missing.", lambda d: (d.usb / "authorized_keys").unlink())
        device = refused("USB client public key differs from the installed key.",
                         lambda d: d.put(usb + "authorized_keys", "ssh-ed25519 AAAAother test\n"), installed=True)
        t.assertEqual((device.state / "settings/SSH/authorized_keys").read_text(), "ssh-ed25519 AAAAclient test\n")
        device = refused("Dropbear checksum mismatch.", lambda d: d.put(usb + "dropbear", "another server\n"))
        t.assertFalse(device.server.exists(), "a server with other contents is not installed")
        refused("The Kobo terminal filesystem is unavailable.", lambda d: d.put("proc/mounts", "proc /proc proc rw 0 0\n"))
        refused("Connect the Kobo to Wi-Fi, then tap Start SSH.", lambda d: d.address(""))
    kobos(cases)


def test_a_changed_server_file_is_replaced():
    def cases(kobo):
        device = kobo()
        device.run("start")
        device.run("stop")
        device.server.write_text("a damaged server\n")
        t.assertEqual(device.run("start"), (0, ON))
        t.assertEqual(device.server.read_text(), "the pinned server\n")
        t.assertEqual(mode(device.server), 0o700)
    kobos(cases)


def test_a_server_that_does_not_listen_is_stopped():
    def cases(kobo):
        for behavior, signals in (("runs", ["-TERM 4242"]), ("dies", [])):
            device = kobo()
            device.put("behavior", behavior + "\n")
            t.assertEqual(device.run("start"),
                          (1, "SSH could not listen at 192.0.2.5:2222. Check the Kobo system log.\n"))
            t.assertEqual(len(device.starts()), 1)
            t.assertGreaterEqual(device.waits(), 3, "it gets 3 s")
            t.assertEqual((device.running, device.signals()), ([], signals), behavior)
    kobos(cases)


# ---- Stop, pause, and the restart after a wake

def test_one_after_another():
    def cases(kobo):
        device = kobo()
        t.assertEqual(device.run("stop"), (0, OFF))
        t.assertTrue(device.marker.exists(), "Stop writes its marker")
        t.assertEqual(device.run("resume"), (3, "SSH was stopped.\n"), "a restart obeys a Stop")
        t.assertIsNone(device.bound)
        t.assertEqual(device.run("pause"), (0, OFF))
        t.assertEqual(device.run("resume")[0], 3, "a pause is not a Start")
        t.assertEqual(device.run("start"), (0, ON))
        t.assertFalse(device.marker.exists(), "Start clears it")
        t.assertEqual(device.bound, "192.0.2.5")
        t.assertEqual(device.run("resume"), (0, ON))
        t.assertEqual(len(device.starts()), 1, "it was on: nothing starts")
        t.assertEqual(device.run("pause"), (0, OFF))
        t.assertFalse(device.marker.exists(), "a pause is not a Stop")
        t.assertIsNone(device.bound)
        t.assertEqual(device.run("resume"), (0, ON))
        t.assertEqual(device.bound, "192.0.2.5")
    kobos(cases)


def test_a_new_address():
    def cases(kobo):
        device = kobo()
        device.run("start")
        device.address("192.0.2.6")
        t.assertEqual(device.run("start"), (1, "Tap Stop SSH, then Start SSH to use the current Wi-Fi address.\n"))
        t.assertEqual(device.bound, "192.0.2.5")
        t.assertEqual(device.run("resume"), (0, "SSH is on at 192.0.2.6:2222.\n"), "a stale listener makes way")
        t.assertEqual(device.bound, "192.0.2.6")
        device.address("")
        t.assertEqual(device.run("resume"), (1, "Connect the Kobo to Wi-Fi, then tap Start SSH.\n"))
    kobos(cases)


def test_stop_ends_the_server_and_its_connections_only():
    def cases(kobo):
        device = kobo()
        device.run("start")
        device.process(4300)
        device.process(4301, hard="KILL")
        device.process(4400, runs=device.put("usr/bin/dropbear", "someone else's server\n"))
        t.assertEqual(device.run("stop"), (0, OFF))
        t.assertEqual(device.running, [4400], "a program with the same name runs on")
        signals = device.signals()
        t.assertEqual(signals[0], "-TERM 4242", "the listener first, so no new connection comes")
        t.assertEqual(sorted(signals[1:]), ["-KILL 4301", "-TERM 4300", "-TERM 4301", "-TERM 4301"])
        t.assertFalse((device.state / "listener.pid").exists())
        # A process that nothing ends is reported.
        device = kobo()
        device.run("start")
        device.process(4300, hard="never")
        t.assertEqual(device.run("stop"), (1, "A dedicated SSH process is still running.\n"))
        # A number left in the file belongs to another program by now: it gets no signal.
        device = kobo()
        device.run("stop")
        device.process(4400, runs=device.put("usr/bin/other", "a program\n"))
        (device.state / "listener.pid").write_text("4400\n")
        t.assertEqual(device.run("stop"), (0, OFF))
        t.assertEqual(device.signals(), [])
    kobos(cases)


def test_a_stop_during_a_start_wins():
    # Kobo Home's Stop while Fern's restart holds the lock with its listener bound.
    def cases(kobo):
        for action in ("resume", "start"):
            device = kobo()
            t.assertEqual(device.run("pause")[0], 0)
            before = device.waits()
            device.put("gate", "")
            running = device.start(action)
            t.assertTrue(wait_for(lambda: device.bound), action + " binds")
            stop = device.start("stop", waits_for=device.root / "ended")
            t.assertTrue(wait_for(lambda: device.waits() == before + 2), "the Stop waits for the lock")
            t.assertTrue(device.marker.exists(), "a Stop counts before it has the lock")
            (device.root / "gate").unlink()
            code, output = device.end(running)
            (device.root / "ended").write_text("")
            t.assertEqual(device.end(stop), (0, OFF), "a Stop during " + action + " waits for it instead of failing")
            t.assertIsNone(device.bound, "a Stop during " + action + " ends with the access off")
            t.assertTrue(device.marker.exists())
            t.assertEqual((code, output), (3, "SSH was stopped.\n") if action == "resume" else (0, ON),
                          "the restart reports the Stop it obeyed")
    kobos(cases)


def test_only_one_control_at_a_time():
    def cases(kobo):
        device = kobo()
        device.put("gate", "")
        running = device.start("start")
        t.assertTrue(wait_for(lambda: device.bound))
        t.assertTrue(wait_for(lambda: device.waits() == 1))
        for action in ("start", "pause", "resume"):
            t.assertEqual(device.run(action), (1, BUSY), action)
        t.assertEqual(device.waits(), 1, "they do not wait")
        # A Stop waits up to 6 s for it, no longer: Kobo Home shows the answer for 9.5 s.
        t.assertEqual(device.run("stop"), (1, BUSY))
        t.assertEqual(device.waits(), 1 + 6)
        t.assertTrue(device.marker.exists(), "and still counts")
        t.assertEqual(device.run("status"), (0, "192.0.2.5:2222 idle\n"), "a look needs no lock")
        (device.root / "gate").unlink()
        t.assertEqual(device.end(running), (0, ON))
    kobos(cases)


# ---- The looks, and who may use the script

def test_status_and_ownership():
    def cases(kobo):
        device = kobo()
        t.assertEqual(device.run("status"), (1, ""))
        t.assertEqual(device.run("ownership"), (0, "off\n"))
        t.assertFalse(device.state.exists(), "a look changes nothing")
        device.run("start")
        t.assertEqual(device.run("status"), (0, "192.0.2.5:2222 idle\n"))
        t.assertEqual(device.run("ownership"), (0, "owned\n"))
        # A server started from Kobo Home holds hundreds of open files. The answer stays the same and no
        # command runs once for each file: a readlink per file kept Fern's status check busy for seconds.
        device.bin.record("readlink", 'exec /usr/bin/readlink "$@"\n')
        for number in range(10, 310):
            os.symlink("/usr/share/resources/a-file", device.root / "proc" / str(SERVER) / "fd" / str(number))
        t.assertEqual(device.run("status"), (0, "192.0.2.5:2222 idle\n"))
        t.assertEqual(device.bin.calls("readlink"), [])
        device.sockets(("192.0.2.5", "0A", 777), ("192.0.2.5", "01", 778))
        t.assertEqual(device.run("status"), (0, "192.0.2.5:2222 connected\n"))
        # Another program on that port, or this one at another address, is not this server.
        device.sockets(("192.0.2.5", "0A", 999))
        t.assertEqual(device.run("status"), (1, ""))
        device.sockets(("192.0.2.6", "0A", 777))
        t.assertEqual(device.run("status"), (1, ""))
        t.assertEqual(device.run("ownership"), (0, "owned\n"))
        device.address("")
        t.assertEqual(device.run("status")[0], 1)
    kobos(cases)


def test_refuses_other_words_and_other_users():
    def cases(kobo):
        device = kobo()
        for words in ((), ("restart",)):
            t.assertEqual(device.run(*words), (1, "Use start, stop, pause, resume, status or ownership.\n"))
        device.put("user", "1000\n")
        for action in ("start", "stop", "status"):
            t.assertEqual(device.run(action), (1, "These controls need the Kobo root account.\n"))
        t.assertFalse(device.state.exists())
    kobos(cases)


if __name__ == "__main__":
    status = run_tests(globals(), workers=4)
    _folder.cleanup()
    sys.exit(status)
