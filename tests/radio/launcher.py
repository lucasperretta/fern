# run-host:
# covers: nickelmenu/koreader nickelmenu/bluetooth.py nickelmenu/wifi.py
# covers: forks/NickelMenu/src/action_c.c forks/NickelMenu/src/nickelmenu.cc
# covers: nickelmenu/fern-tab/options-ui nickelmenu/usb-recovery/usb-connect
# covers: nickelmenu/fern-tools/tools ssh/local-ssh ssh/.local-ssh-native-actions
# tier: everyday
"""The launcher: from a tap on the Fern tab to the start of Fern.

  Entry      nickelmenu/koreader: its steps in a model of NickelMenu's chain runner, and its launch command, run
             whole under /bin/sh and /bin/dash with stand-in helpers and a stand-in Fern. Also with open files
             and sockets of a stand-in Kobo Home, which Fern must not get
  Bluetooth  nickelmenu/bluetooth.py powers the adapter, on this one device
  Wi-Fi      nickelmenu/wifi.py waits for Kobo Home's connection on a stand-in clock: how long, what counts as
             connected, the extra seconds for an address, the radio fault markers and the trace
  Configs    every NickelMenu config uses actions the installed library has

Every device path of the helpers and the command points into a temporary folder.
"""
import errno
import fcntl
import ipaddress
import os
import re
import shlex
import shutil
import signal
import socket
import stat
import struct
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

sys.path[:0] = [str(Path(__file__).resolve().parents[1] / "support"), str(Path(__file__).resolve().parent / "support")]
import core  # tests/radio/support/core.py
from standins import Clock, Skip, StandIns, run_tests  # tests/support/standins.py

t = unittest.TestCase()
_folder = tempfile.TemporaryDirectory()
ENTRY = core.REPO / "nickelmenu/koreader"
TRACE = "/mnt/onboard/.adds/kobo-launch/wifi-launch.trace"
OPEN_FILES = "/proc/self/fd"
LIBRA = "N000000000000,4.9.77,6.0.279225,4.9.77,4.9.77,00000000-0000-0000-0000-000000000390\n"


def folder():
    return Path(tempfile.mkdtemp(dir=_folder.name))


# ---- Entry: its lines, and the chain they make

OPENING = "chain_success:dbg_toast:Opening Fern…"
FLAGS = {"chain_success": (True, False), "chain_always": (True, True), "chain_failure": (False, True)}


def entry_lines():
    return [line.strip() for line in ENTRY.read_text(encoding="utf-8").splitlines()]


def launch_command():
    launch = [line for line in entry_lines() if "cmd_spawn:" in line]
    t.assertEqual(len(launch), 1)
    kind, command = launch[0].split("quiet:", 1)
    t.assertEqual(kind, "chain_always:cmd_spawn:")
    return command


def test_entry_lines():
    native, *wifi, launch, opening = entry_lines()
    # Kobo Home's Bluetooth first, then its Wi-Fi, unless Fern's Wi-Fi switch is off, then the launch.
    t.assertEqual(native.split(":")[-2:], ["nickel_bluetooth", "enable"])
    t.assertEqual(wifi, ["chain_always:cmd_output:3000:quiet:/usr/bin/python3 -I "
                         "/mnt/onboard/.adds/kobo-launch/wifi.py --keep-off", "chain_success:skip:2",
                         "chain_always:nickel_wifi:enable", "chain_always:nickel_wifi:autoconnect_silent"])
    t.assertTrue(launch.startswith("chain_always:cmd_spawn:quiet:"))
    # The message is the last line, right after the launch.
    t.assertEqual(opening, OPENING)
    t.assertEqual(entry_lines().count(OPENING), 1)
    t.assertTrue(ENTRY.read_text(encoding="utf-8").endswith("\n"))


# The model follows forks/NickelMenu: config.c reads each line (trimmed, '#' comments, menu_item and
# chain_success/chain_always/chain_failure), and nm_menu_item_do in src/nickelmenu.cc runs the actions (success
# flag, skip counts, a toast per toast result, and a dialog for the error of the last action that ran).

def parse(text):
    """Return the entry's actions as (on_success, on_failure, action, argument)."""
    actions = []
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        kind, rest = line.split(":", 1)
        if kind == "menu_item":
            _location, _label, rest = rest.split(":", 2)
            flags = (True, True)
        else:
            flags = FLAGS[kind]
        action, argument = rest.split(":", 1)
        actions.append((*flags, action.strip(), argument.strip()))
    return actions


def run_chain(actions, outcome):
    """nm_menu_item_do: outcome(action, argument) returns ("error", text), ("skip", n),
    ("toast", text) or ("silent",). Returns the actions run, the toasts and the dialog."""
    success, skip, err = True, 0, None
    ran, toasts = [], []
    for on_success, on_failure, action, argument in actions:
        if skip:
            if skip > 0:
                skip -= 1
            continue
        if not ((success and on_success) or (not success and on_failure)):
            continue
        ran.append((action, argument))
        result = outcome(action, argument)
        err = result[1] if result[0] == "error" else None
        if result[0] == "skip":
            skip = result[1]
            continue
        success = err is None
        if result[0] == "toast":
            toasts.append(result[1])
    return ran, toasts, err


def kobo_home(keep_wifi_off=False, spawn_fails=False, bluetooth_reply="Bluetooth is already enabled."):
    """Kobo Home's actions as the fork implements them, with chosen results."""
    def outcome(action, argument):
        if action == "skip":
            return ("skip", int(argument))
        if action == "dbg_toast":
            return ("toast", argument)
        if action == "nickel_bluetooth":
            return ("toast", bluetooth_reply)
        if action == "cmd_output":
            if "wifi.py --keep-off" in argument and not keep_wifi_off:
                return ("error", "could not run process: process exited with status 1")
            return ("silent",)
        if action == "cmd_spawn":
            return ("error", "could not start process") if spawn_fails else ("silent",)
        return ("silent",)
    return outcome


def test_opening_message_shown_once_the_launch_has_started():
    text = ENTRY.read_text(encoding="utf-8")
    for keep_off in (False, True):
        for reply in ("Bluetooth is already enabled.", "Bluetooth change requested."):
            ran, toasts, dialog = run_chain(parse(text), kobo_home(keep_off, bluetooth_reply=reply))
            t.assertEqual(ran[-2][0], "cmd_spawn")
            t.assertEqual(ran[-1], ("dbg_toast", "Opening Fern…"))
            t.assertEqual(toasts[-1], "Opening Fern…")
            t.assertIsNone(dialog)


def test_earlier_steps_and_their_order_unchanged_by_the_message():
    text = ENTRY.read_text(encoding="utf-8")
    without = "\n".join(line for line in text.splitlines() if line.strip() != OPENING) + "\n"
    for keep_off in (False, True):
        for spawn_fails in (False, True):
            now = run_chain(parse(text), kobo_home(keep_off, spawn_fails))
            before = run_chain(parse(without), kobo_home(keep_off, spawn_fails))
            t.assertEqual(now[0][:len(before[0])], before[0])
            t.assertEqual(now[0][len(before[0]):], [] if spawn_fails else [("dbg_toast", "Opening Fern…")])
            t.assertEqual(now[2], before[2])


def test_wifi_steps_follow_the_wifi_choice():
    def wifi(keep_off):
        ran, _, _ = run_chain(parse(ENTRY.read_text(encoding="utf-8")), kobo_home(keep_off))
        return [step for step in ran if step[0] == "nickel_wifi"]
    t.assertEqual(wifi(False), [("nickel_wifi", "enable"), ("nickel_wifi", "autoconnect_silent")])
    t.assertEqual(wifi(True), [])


def test_failed_launch_keeps_its_error_and_shows_no_message():
    ran, toasts, dialog = run_chain(parse(ENTRY.read_text(encoding="utf-8")), kobo_home(spawn_fails=True))
    t.assertEqual(ran[-1][0], "cmd_spawn")
    t.assertNotIn("Opening Fern…", toasts)
    t.assertEqual(dialog, "could not start process")


def test_chain_model_matches_the_fork():
    source = core.REPO / "forks/NickelMenu/src/nickelmenu.cc"
    actions = core.REPO / "forks/NickelMenu/src/action_c.c"
    if not source.is_file() or not actions.is_file():
        raise Skip("no NickelMenu fork checkout")
    code = source.read_text()
    for needed in ("if (err == NULL && res && res->type == NM_ACTION_RESULT_TYPE_SKIP)",
                   "} else if (!(success = err == NULL)) {",
                   "!((success && cur->on_success) || (!success && cur->on_failure))",
                   # A toast result outside the SSH hold list shows for 1.5 s through one helper.
                   "nm_show_toast(QString::fromUtf8(res->msg));",
                   "static void nm_show_toast(const QString &text, int duration = 1500) {",
                   "MainWindowController_toast(mwc, text, QStringLiteral(\"\"), duration);",
                   "nm_show_dialog(QString::fromUtf8(it->lbl), QString::fromUtf8(err));"):
        t.assertIn(needed, code)
    t.assertIn('NM_ACTION_(dbg_toast) {\n    return nm_action_result_toast("%s", arg);\n}', actions.read_text())


# ---- Entry: the launch command

class Tap:
    """One run of the launch command. bluetooth and wifi: how the two helpers end, as shell; None: missing.
    passed_on: numbers of open files the shell gets from Kobo Home. fern: what the stand-in Fern does more."""

    def __init__(self, shell, bluetooth="exit 0", wifi="exit 0", uptime="123.45 678.90\n", rotation=None,
                 trace_folder=True, wlan0=False, passed_on=(), fern=""):
        root = folder()
        trace = root / "trace-dir/wifi-launch.trace"
        if trace_folder:
            trace.parent.mkdir()
        if uptime is not None:
            (root / "uptime").write_text(uptime)
        (root / "net").mkdir()
        if wlan0:
            (root / "net/wlan0").mkdir()
        standins = StandIns(root / "bin")
        for name, body in (("bluetooth-helper", bluetooth), ("wifi-helper", wifi)):
            if body is not None:
                standins.add(name, f'echo "{name} trace=${{KOBO_APPS_WIFI_TRACE-unset}}" >>"$RESULT"\n{body}\n')
        standins.add("logger", 'echo "logger $*" >>"$RESULT"\n')
        standins.add("koreader.sh", 'echo "Fern trace=${KOBO_APPS_WIFI_TRACE-unset} '
                                    'rotation=${FERN_HOME_ROTATION-unset} words=$#" >>"$RESULT"\n' + fern)
        command = launch_command()
        if rotation is not None:  # NickelMenu puts Kobo Home's rotation in place of the first marker
            command = command.replace("@fern_home_rotation@", rotation, 1)
        command = core.redirect(command, {
            "/usr/bin/python3 -I /mnt/onboard/.adds/kobo-launch/bluetooth.py": "bluetooth-helper",
            "/usr/bin/python3 -I /mnt/onboard/.adds/kobo-launch/wifi.py": "wifi-helper",
            OPEN_FILES: "/dev/fd",  # the same list, which macOS has too
            TRACE: shlex.quote(str(trace)), "/proc/uptime": shlex.quote(str(root / "uptime")),
            "/sys/class/net": shlex.quote(str(root / "net")), "/var/run/wpa_supplicant": shlex.quote(str(root / "wpa")),
            "/mnt/onboard/.adds/koreader/koreader.sh": shlex.quote(str(root / "bin/koreader.sh"))})
        core.no_device_paths(command, root, "/dev/fd")
        env = {name: value for name, value in os.environ.items() if not name.startswith(("KOBO_", "FERN_"))}
        shell = [shell] if isinstance(shell, str) else shell
        done = subprocess.run([*shell, "-c", command], capture_output=True, text=True, timeout=60,
                              pass_fds=passed_on, env=dict(env, PATH=standins.path(), RESULT=str(root / "result")))
        self.code, self.output, self.errors = done.returncode, done.stdout, done.stderr
        self.result = (root / "result").read_text().splitlines()
        self.rows = trace.read_text().splitlines() if trace.exists() else None
        self.mode = stat.S_IMODE(trace.stat().st_mode) if trace.exists() else None


BLUETOOTH_WARNING = "logger -t koreader-launch Bluetooth power was not confirmed before starting KOReader"
WIFI_WARNING = "logger -t koreader-launch Wi-Fi connection was not confirmed before starting KOReader"


def test_launches_whatever_the_helpers_say():
    for shell in core.shells():
        for bluetooth, status in (("exit 0", 0), ("exit 1", 1), ("kill -ALRM $$", 128 + signal.SIGALRM), (None, 127)):
            for wifi in (0, 1):
                tap = Tap(shell, bluetooth, f"exit {wifi}")
                t.assertEqual(tap.code, 0)
                t.assertEqual(tap.result, ["bluetooth-helper trace=1"] * (bluetooth is not None)
                              + [BLUETOOTH_WARNING] * (status != 0) + ["wifi-helper trace=1"] + [WIFI_WARNING] * wifi
                              + ["Fern trace=1 rotation=unset words=0"], (shell, bluetooth, wifi))
                t.assertEqual(tap.rows, ["123.45 tap", "123.45 after_native_actions iface=0 socket=0",
                                         f"123.45 bluetooth_helper status={status}"])
                t.assertEqual(tap.mode, 0o600)


def test_trace_says_whether_the_interface_is_there():
    for shell in core.shells():
        t.assertEqual(Tap(shell, wlan0=True).rows[1], "123.45 after_native_actions iface=1 socket=0")


def test_unreadable_uptime_still_traces_and_launches():
    for shell in core.shells():
        tap = Tap(shell, uptime=None)
        t.assertEqual((tap.code, tap.result[-1]), (0, "Fern trace=1 rotation=unset words=0"))
        t.assertEqual(tap.rows, ["unknown tap", "unknown after_native_actions iface=0 socket=0",
                                 "unknown bluetooth_helper status=0"])


def test_unwritable_trace_disables_tracing_only():
    for shell in core.shells():
        tap = Tap(shell, "exit 1", trace_folder=False)
        t.assertEqual((tap.code, tap.rows), (0, None))
        t.assertEqual(tap.result, ["bluetooth-helper trace=unset", BLUETOOTH_WARNING, "wifi-helper trace=unset",
                                   "Fern trace=unset rotation=unset words=0"])


def test_kobo_homes_rotation_reaches_fern():
    t.assertTrue(launch_command().startswith("export FERN_HOME_ROTATION=@fern_home_rotation@; "))
    for shell in core.shells():
        for given, expected in ((None, "unset"), ("0", "0"), ("1", "1"), ("2", "2"), ("3", "3"),
                                ("4", "unset"), ("-1", "unset")):
            t.assertEqual(Tap(shell, rotation=given).result[-1], f"Fern trace=1 rotation={expected} words=0",
                          (shell, given))


# Kobo Home passes 17 open files on at each of its starts. Without a stop they pile up from trip to trip, in Fern
# and in the next Kobo Home (docs/firmware-launcher.md).

class HomeFiles:
    """Open files as Kobo Home passes them on, from file number `first` up: for each start 7 files, 7 sockets
    (a pair, two whose other end is gone, one unbound, two connected to a service), a pipe and a watcher."""

    def __init__(self, starts=1, first=3):
        self.numbers, self.services, self.first = [], [], first
        for _start in range(starts):
            for _file in range(7):
                self.add(os.open(ENTRY, os.O_RDONLY))
            self.add(*(end.detach() for end in socket.socketpair()))
            for _end in range(2):
                kept, gone = socket.socketpair()
                gone.close()
                self.add(kept.detach())
            self.add(socket.socket(socket.AF_INET, socket.SOCK_DGRAM).detach())
            for _connection in range(2):
                home, service = socket.socketpair()
                self.services.append(service)
                self.add(home.detach())
            self.add(*os.pipe())
            self.add(os.open("/dev/null", os.O_RDONLY))

    def add(self, *numbers):
        for number in numbers:
            self.numbers.append(fcntl.fcntl(number, fcntl.F_DUPFD_CLOEXEC, self.first))
            os.close(number)

    def close(self):
        for number in self.numbers:
            os.close(number)
        self.numbers = []


# The stand-in Fern names its open files. It reads them without opening one.
LIST_FILES = f"""exec {shlex.quote(sys.executable)} -I -S -c '
import os
there = []
for number in range(1024):
    try:
        os.fstat(number)
    except OSError:
        continue
    there.append(str(number))
print(*there)
os.write(2, b"Fern can report an error")
'
"""


def closing_shells():
    """The shells that can close a file numbered 10 or more, as the Kobo's can, and those that can't, as dash."""
    closing, others = [], []
    candidates = [*core.shells(), "/bin/bash"] + [shell for shell in [shutil.which("busybox")] if shell]
    for shell in dict.fromkeys(shell for shell in candidates if os.access(shell, os.X_OK)):
        shell = [shell, "sh"] if shell.endswith("busybox") else [shell]
        able = subprocess.run([*shell, "-c", "exec 12</dev/null; exec 12>&-; echo closed"],
                              capture_output=True, text=True)
        (closing if able.stdout == "closed\n" else others).append(shell)
    return closing, others


def test_fern_gets_none_of_kobo_homes_open_files():
    closing, _others = closing_shells()
    if not closing:
        raise Skip("no shell here can close a file numbered 10 or more")
    for shell in closing:
        for starts, first in ((0, 3), (1, 3), (3, 3), (1, 100)):
            home = HomeFiles(starts, first)
            try:
                t.assertEqual(len(home.numbers), 17 * starts)
                tap = Tap(shell, passed_on=home.numbers, fern=LIST_FILES)
                # Fern keeps input, output and errors, and nothing on the way printed a line.
                t.assertEqual((tap.code, tap.output, tap.errors), (0, "0 1 2\n", "Fern can report an error"),
                              (shell, starts, first))
                t.assertEqual(tap.result, ["bluetooth-helper trace=1", "wifi-helper trace=1",
                                           "Fern trace=1 rotation=unset words=0"])
                # Kobo Home still runs: its own files and connections stay as they are.
                for number in home.numbers:
                    os.fstat(number)
                for service in home.services:
                    service.setblocking(False)
                    t.assertRaises(BlockingIOError, service.recv, 1)
            finally:
                home.close()
            # And once Kobo Home closes, the services see it leave.
            t.assertEqual([service.recv(1) for service in home.services], [b""] * 2 * starts)
            for service in home.services:
                service.close()


def test_a_shell_that_cannot_close_them_still_opens_fern():
    _closing, others = closing_shells()
    if not others:
        raise Skip("every shell here can close a file numbered 10 or more")
    for shell in others:
        home = HomeFiles()
        try:
            tap = Tap(shell, passed_on=home.numbers, fern=LIST_FILES)
            t.assertEqual((tap.code, tap.errors), (0, "Fern can report an error"), shell)
            t.assertEqual(tap.output.split(), [str(number) for number in [0, 1, 2, *sorted(home.numbers)]], shell)
            t.assertEqual(tap.result[-1], "Fern trace=1 rotation=unset words=0")
        finally:
            home.close()


# ---- Bluetooth: nickelmenu/bluetooth.py

class Adapter:
    """bluetooth.py with a stand-in radio, D-Bus and clock."""

    def __init__(self):
        self.radio = radio = core.load("prelaunch", "nickelmenu/bluetooth.py")
        replaced = {}
        for name, options in (("VERSION", {}), ("RADIO", {}), ("HCI", {}), ("time", {}), ("os", {"wraps": os}),
                              ("subprocess", {"wraps": subprocess})):
            replaced[name] = patch.object(radio, name, **options).start()
        self.version, self.node, self.hci = replaced["VERSION"], replaced["RADIO"], replaced["HCI"]
        self.io, self.cmd, self.time = replaced["os"], replaced["subprocess"], replaced["time"]
        self.version.read_text.return_value = "serial,unused,6.0.279225,other,model,00000390\n"
        self.node.is_char_device.return_value = True
        self.hci.is_dir.return_value = True
        self.io.O_WRONLY, self.io.O_NONBLOCK, self.io.O_NOFOLLOW = os.O_WRONLY, os.O_NONBLOCK, os.O_NOFOLLOW
        self.io.open.return_value = 9
        self.io.close.return_value = None
        self.io.write.return_value = 1
        self.io.fstat.return_value = SimpleNamespace(st_mode=stat.S_IFCHR, st_rdev=os.makedev(156, 0))
        self.cmd.run.return_value = SimpleNamespace(returncode=0, stdout="  variant    boolean true\n")

    def power(self):
        return self.radio.power_radio()

    def power_requests(self):
        return sum("variant:boolean:true" in call.args[0] for call in self.cmd.run.call_args_list)


def test_bluetooth_ready():
    a = Adapter()
    t.assertIs(a.power(), True)
    a.io.open.assert_not_called()
    a.time.sleep.assert_not_called()
    t.assertIn("org.freedesktop.DBus.Properties.Get", a.cmd.run.call_args.args[0])


def test_kobo_home_finishes_bluetooth_during_the_grace():
    a = Adapter()
    a.hci.is_dir.side_effect = [False, True, True]
    t.assertIs(a.power(), True)
    a.io.write.assert_not_called()


def test_cold_bluetooth_with_stopped_daemon():
    a = Adapter()
    a.hci.is_dir.side_effect = [False, False, False, True, True]
    started = []

    def run(args, **_options):
        if args[0] == "pidof":
            return SimpleNamespace(returncode=1)
        if args[0] == "/etc/init.d/bluetooth":
            started.append(args[1])
            return SimpleNamespace(returncode=0)
        if args[-1] == "variant:boolean:true":
            return SimpleNamespace(returncode=0, stdout="")
        return SimpleNamespace(returncode=0, stdout="variant boolean " + ("true" if a.cmd.run.call_count >= 5 else "false"))
    a.cmd.run.side_effect = run
    t.assertIs(a.power(), True)
    t.assertEqual(started, ["start"])
    a.io.open.assert_called_once_with(a.node, os.O_WRONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
    a.io.write.assert_called_once_with(9, b"1")
    a.io.close.assert_called_once_with(9)
    t.assertEqual(a.power_requests(), 1)


def test_bluetooth_on_another_firmware_or_model():
    a = Adapter()
    for bad in ("other", "serial,unused,6.0.279225,other,model,00000391", "serial,unused,7,other,model,00000390"):
        a.version.read_text.return_value = bad
        t.assertIs(a.power(), True)
    a.io.open.assert_not_called()
    a.cmd.run.assert_not_called()


def test_missing_or_wrong_bluetooth_device():
    a = Adapter()
    a.node.is_char_device.return_value = False
    t.assertIs(a.power(), False)
    a.io.open.assert_not_called()
    a.node.is_char_device.return_value = True
    a.hci.is_dir.return_value = False
    for kind, device in ((stat.S_IFREG, 0), (stat.S_IFCHR, os.makedev(1, 3))):
        a.io.fstat.return_value = SimpleNamespace(st_mode=kind, st_rdev=device)
        t.assertIs(a.power(), False)
    t.assertEqual(a.io.close.call_count, 2)
    a.io.write.assert_not_called()
    a.cmd.run.assert_not_called()


def test_delayed_and_never_confirmed_bluetooth_power():
    a = Adapter()
    for ok, output in ((1, "variant boolean true"), (0, "variant boolean false")):
        a.cmd.run.return_value = SimpleNamespace(returncode=ok, stdout=output)
        t.assertIs(a.power(), False)
        t.assertEqual(a.power_requests(), int(ok == 0))
        a.cmd.run.reset_mock()


def test_bluetooth_helper_never_holds_the_launch():
    # As the launcher starts it, on real time: a read that never returns ends with the helper's own alarm.
    root = folder()
    os.mkfifo(root / "version")
    source = (core.REPO / "nickelmenu/bluetooth.py").read_text()
    t.assertEqual(source.count("signal.alarm(8)\n"), 1)
    source = core.redirect(source, {"/mnt/onboard/.kobo/version": root / "version", "/dev/wmtBluetooth": root / "radio",
                                    "/sys/class/bluetooth/hci0": root / "hci0", "signal.alarm(8)": "signal.alarm(1)"})
    (root / "bluetooth.py").write_text(source)
    started = time.monotonic()
    done = subprocess.run([sys.executable, "-I", "-B", str(root / "bluetooth.py")], timeout=60)
    t.assertEqual(done.returncode, -signal.SIGALRM)
    t.assertGreaterEqual(time.monotonic() - started, 0.9)
    (root / "version").unlink()  # without the file: no confirmation, an ordinary end
    t.assertEqual(subprocess.run([sys.executable, "-I", "-B", str(root / "bluetooth.py")], timeout=60).returncode, 1)


# ---- Wi-Fi: nickelmenu/wifi.py

NETWORK = {b"wpa_state": b"COMPLETED", b"bssid": b"aa:00:00:00:00:01", b"id": b"0", b"ssid": b"a=b"}
ADDRESS = "192.0.2.20"


def wifi_source(root):
    """The helper with every device path in root."""
    source = core.redirect((core.REPO / "nickelmenu/wifi.py").read_text(), {
        '"/mnt/onboard/.kobo/version"': repr(str(root / "version")), f'"{TRACE}"': repr(str(root / "trace")),
        '"/proc/uptime"': repr(str(root / "uptime")), '"/var/run/wpa_supplicant"': repr(str(root / "wpa")),
        '"/mnt/onboard/.adds/koreader/settings.reader.lua"': repr(str(root / "settings.reader.lua")),
        '"/tmp/fern-wifi-radio-fault"': repr(str(root / "fern-wifi-radio-fault")),
        '"/tmp/fern-wifi-off-failed"': repr(str(root / "fern-wifi-off-failed")),
        '"/sys/class/net"': repr(str(root / "net")), '"/proc/net/route"': repr(str(root / "route")),
        '"/sys/module/wlan_drv_gen4m"': repr(str(root / "module")), '"/sys/class/bluetooth/hci0"': repr(str(root / "hci0"))})
    core.no_device_paths(source, root)
    return source


class SocketAt:
    """The supplicant's control folder: its socket is there from a time on."""

    def __init__(self, clock, at):
        self.clock, self.at = clock, at

    def __truediv__(self, _interface):
        return self

    def is_socket(self):
        return self.clock.now >= self.at

    def stat(self):
        raise OSError("not a real socket")

    def __str__(self):
        return "control-folder"


class Launch:
    """wifi.py on a clock that starts at 100. The network and the kernel answer as the test's functions say:
    status(now) the supplicant's state, address(now) the interface's own address or None."""

    def __init__(self, status=lambda now: {}, address=lambda now: None, socket_at=0, traced=True, uptime="5.00 1.00\n"):
        self.root = root = folder()
        self.start = 100.0
        self.clock = Clock(self.start)
        self.sleeps, self.asked, self.requests = [], [], []
        self.wifi = wifi = type(sys)("wifi_helper")
        exec(compile(wifi_source(root), "nickelmenu/wifi.py", "exec"), wifi.__dict__)
        wifi.CONTROL_DIR = SocketAt(self.clock, self.start + socket_at)
        wifi.time = SimpleNamespace(monotonic=self.clock.monotonic, sleep=self.sleep)
        self.status, self.address = status, address
        wifi.subprocess = SimpleNamespace(run=self.run, TimeoutExpired=subprocess.TimeoutExpired)
        wifi.fcntl = SimpleNamespace(ioctl=self.ioctl)
        self.traced = traced
        self.put("version", LIBRA)
        self.put("net/wlan0/operstate", "up\n")
        self.route()
        if uptime is not None:
            self.put("uptime", uptime)

    def put(self, name, text=""):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def there(self, name):
        return (self.root / name).exists()

    @property
    def now(self):
        return round(self.clock.now - self.start, 6)

    def sleep(self, seconds):
        self.sleeps.append(round(seconds, 6))
        self.clock.sleep(seconds)

    def run(self, command, capture_output, timeout):
        t.assertEqual(command, ["wpa_cli", "-p", "control-folder", "-i", "wlan0", "status"])
        t.assertTrue(capture_output)
        self.asked.append((self.now, round(timeout, 6)))
        status = self.status(self.now)
        if status is None:  # no answer in time
            self.clock.sleep(timeout)
            raise subprocess.TimeoutExpired(command, timeout)
        if status == "error":
            return SimpleNamespace(returncode=255, stdout=b"wpa_state=COMPLETED\nip_address=192.0.2.20\n")
        return SimpleNamespace(returncode=0, stdout=b"Selected interface\n" + b"".join(
            name + b"=" + value + b"\n" for name, value in status.items()))

    def ioctl(self, sock, request, packed):
        t.assertEqual((sock.family, request, packed), (socket.AF_INET, 0x8915, b"wlan0".ljust(40, b"\0")))
        address = self.address(self.now)
        if address is None:
            raise OSError(errno.EADDRNOTAVAIL, "no address")
        if isinstance(address, OSError):
            raise address
        return packed[:20] + ipaddress.IPv4Address(address).packed + bytes(16)

    def route(self, destination="192.0.2.0", mask="255.255.255.0", flags=1, name="wlan0"):
        kernel = lambda text: "%08X" % struct.unpack("=I", ipaddress.IPv4Address(text).packed)
        self.put("route", "Iface\tDestination\tGateway\tFlags\tRefCnt\tUse\tMetric\tMask\tMTU\tWindow\tIRTT\n"
                 f"wlan0\t00000000\t{kernel('192.0.2.1')}\t0003\t0\t0\t0\t00000000\t0\t0\t0\n"
                 f"{name}\t{kernel(destination)}\t00000000\t{flags:04X}\t0\t0\t0\t{kernel(mask)}\t0\t0\t0\n")

    def wait(self, interface="wlan0"):
        with patch.dict(os.environ):
            os.environ.pop("KOBO_APPS_WIFI_TRACE", None)
            if self.traced:
                os.environ["KOBO_APPS_WIFI_TRACE"] = "1"
            return self.wifi.wait_for_wifi(interface)

    def rows(self):
        return (self.root / "trace").read_text().splitlines() if self.there("trace") else []

    def stages(self):
        return [row.split()[1] for row in self.rows()]


def connected(since=0, changes={}):
    """The supplicant: associated from the start, with an address from a time on."""
    return lambda now: {**NETWORK, **({b"ip_address": ADDRESS.encode()} if now >= since else {}), **changes}


def test_kept_off_only_for_an_explicit_off():
    for text, expected in {
        None: False,
        # KOReader also writes wifi_was_on = false after failed connections.
        'return {\n    ["wifi_was_on"] = false,\n}\n': False,
        'return {\n    ["fern_wifi_user_off"] = false,\n}\n': False,
        'return {\n    ["wifi_was_on"] = false,\n    ["fern_wifi_user_off"] = true,\n}\n': True,
        'return {\n    ["other"] = {\n        ["x_fern_wifi_user_off"] = true,\n    },\n}\n': False,
    }.items():
        launch = Launch()
        if text is not None:
            launch.put("settings.reader.lua", text)
        t.assertIs(launch.wifi.kept_off(), expected, text)


def test_radio_fault_needs_marker_without_interface():
    launch = Launch()
    t.assertIs(launch.wifi.radio_fault("wlan0"), False)
    launch.put("fern-wifi-radio-fault")
    t.assertIs(launch.wifi.radio_fault("wlan0"), False)
    launch.put("other/file")
    (launch.root / "net/wlan0/operstate").unlink()
    (launch.root / "net/wlan0").rmdir()
    t.assertIs(launch.wifi.radio_fault("wlan0"), True)
    (launch.root / "fern-wifi-radio-fault").unlink()
    t.assertIs(launch.wifi.radio_fault("wlan0"), False)


def test_wait_returns_at_once():
    launch = Launch(status=connected())
    launch.put("settings.reader.lua", '    ["fern_wifi_user_off"] = true,\n')
    t.assertIs(launch.wait(), True)
    (launch.root / "settings.reader.lua").unlink()
    launch.put("fern-wifi-radio-fault")
    (launch.root / "net/wlan0/operstate").unlink()
    (launch.root / "net/wlan0").rmdir()
    t.assertIs(launch.wait(), False)
    t.assertEqual(launch.stages(), ["native_kept_off", "native_radio_fault"])
    t.assertEqual((launch.asked, launch.sleeps), ([], []), "polled Nickel")
    t.assertTrue(launch.there("fern-wifi-radio-fault"), "the fault stays on record")


def test_keep_off_command():
    # As NickelMenu runs it: a copy of the file with the paths swapped.
    root = folder()
    (root / "net").mkdir()
    (root / "wifi.py").write_text(wifi_source(root))
    env = {name: value for name, value in os.environ.items() if name not in ("INTERFACE", "KOBO_APPS_WIFI_TRACE")}
    run = lambda *words: subprocess.run([sys.executable, "-I", "-B", str(root / "wifi.py"), *words], env=env,
                                        timeout=60).returncode
    settings, fault = root / "settings.reader.lua", root / "fern-wifi-radio-fault"
    t.assertEqual(run("--keep-off"), 1)
    settings.write_text('    ["wifi_was_on"] = false,\n')
    t.assertEqual(run("--keep-off"), 1)
    settings.write_text('    ["fern_wifi_user_off"] = true,\n')
    t.assertEqual(run("--keep-off"), 0)
    t.assertEqual(run(), 0, "the wait: nothing to wait for")
    settings.write_text('    ["wifi_was_on"] = true,\n')
    # A recorded radio fault still lets Nickel try: only an explicit Off keeps it off.
    fault.write_text("")
    t.assertEqual(run("--keep-off"), 1)
    t.assertEqual(run(), 1, "the wait: a radio that needs a restart does not connect")
    (root / "net/wlan0").mkdir()
    t.assertEqual(run("--keep-off"), 1)


def test_timing_and_result_unchanged_by_trace():
    never = lambda now: {b"wpa_state": b"SCANNING"}
    for name, (socket_at, status, expected, seconds) in {
        "ready immediately": (0, connected(), True, 0),
        "ready at 3.1 s": (0, connected(3.1), True, 3.25),
        "socket at 7.8 s, ready": (7.8, connected(7.8), True, 7.9),
        "socket at 7.8 s, never ready": (7.8, never, False, 8),
        "no socket": (99, never, False, 8),
    }.items():
        def run(traced, uptime):
            launch = Launch(status, socket_at=socket_at, traced=traced, uptime=uptime)
            launch.put("version", "another firmware")
            return (launch.wait(), launch.sleeps, launch.asked, launch.now), launch.rows()
        plain, rows = run(False, "5.00 1.00\n")
        t.assertEqual(rows, [], name)
        t.assertIs(plain[0], expected, name)
        t.assertAlmostEqual(plain[3], seconds, 5, name)
        for uptime, prefix in (("4321.09 88.00\n", "4321.09"), (None, "unknown"), ("garbage\n", "unknown"),
                               ("", "unknown")):
            traced, rows = run(True, uptime)
            t.assertEqual(traced, plain, name)
            t.assertTrue(rows, name)
            for row in rows:
                t.assertRegex(row, r"^%s native_[a-z_]+ iface=" % re.escape(prefix))


def test_supplicant_requests_are_bounded():
    # Two requests a second at most, none longer than half a second; an answer that never comes ends the wait too.
    launch = Launch(lambda now: None)
    t.assertIs(launch.wait(), False)
    t.assertEqual(launch.now, 8)
    t.assertTrue(all(limit <= 0.5 for _, limit in launch.asked), launch.asked)
    t.assertGreater(len(launch.asked), 5)
    # A supplicant that reports an error is not connected, whatever it prints.
    launch = Launch(lambda now: "error")
    t.assertIs(launch.wait(), False)


def test_connection_clears_the_fault_markers():
    launch = Launch(connected(2))
    for marker in ("fern-wifi-radio-fault", "fern-wifi-off-failed", "fern-wifi-off-recovered"):
        launch.put(marker)
    t.assertIs(launch.wait(), True)
    t.assertFalse(launch.there("fern-wifi-radio-fault"), "the radio works after all")
    t.assertFalse(launch.there("fern-wifi-off-failed"))
    t.assertTrue(launch.there("fern-wifi-off-recovered"), "not the launcher's")
    # The row that says so tells what is there, never the network's name or its address.
    t.assertEqual(launch.rows()[-1], "5.00 native_ready iface=1 module=0 hci=0 socket=0 operstate=up ipv4=absent "
                                     "wpa=COMPLETED reported_ip=present")
    # One of them alone, and none.
    for marker in ("fern-wifi-off-failed", None):
        launch = Launch(connected())
        if marker:
            launch.put(marker)
        t.assertIs(launch.wait(), True)
        t.assertFalse(launch.there("fern-wifi-off-failed"))
    # No connection: they stay for Fern.
    launch = Launch(connected(99))
    launch.put("fern-wifi-radio-fault")
    launch.put("fern-wifi-off-failed")
    t.assertIs(launch.wait(), False)
    t.assertTrue(launch.there("fern-wifi-radio-fault") and launch.there("fern-wifi-off-failed"))


def test_address_grace():
    # Kobo Home joined the network but has no address after 8 s: up to 4 more seconds for it.
    launch = Launch(connected(9.6), lambda now: ADDRESS if now >= 9.6 else None)
    t.assertIs(launch.wait(), True)
    t.assertEqual(launch.now, 9.75)
    t.assertEqual(launch.stages(), ["native_probe_start", "native_probe_timeout", "native_grace_ready"])
    # It ends 4 s later without one, and an address that comes after that is too late.
    for since in (99, 12.1):
        launch = Launch(connected(since), lambda now: ADDRESS if now >= since else None)
        t.assertIs(launch.wait(), False)
        t.assertEqual(launch.now, 12)
        t.assertEqual(launch.stages()[1:], ["native_probe_timeout", "native_grace_failed"])
        t.assertTrue(all(limit <= 0.5 for _, limit in launch.asked))


def test_address_grace_only_for_a_joined_network_on_this_kobo():
    address = lambda now: ADDRESS if now >= 9 else None
    for name, version in {
        "another firmware": LIBRA.replace("6.0.279225", "6.0.279226"),
        "another model": LIBRA.replace("0390", "0391"),
        "an unknown record": LIBRA.strip() + ",more\n",
        "an empty record": "",
    }.items():
        launch = Launch(connected(9), address)
        launch.put("version", version)
        t.assertIs(launch.wait(), False, name)
        t.assertEqual(launch.now, 8, name)
        t.assertEqual(launch.stages()[-1], "native_probe_timeout", name)
    launch = Launch(connected(9), address)
    (launch.root / "version").unlink()
    t.assertIs(launch.wait(), False)
    t.assertEqual((launch.now, launch.stages()[-1]), (8, "native_probe_error"))
    # Not joined after 8 s.
    for changes in ({b"wpa_state": b"SCANNING"}, {b"bssid": b""}):
        launch = Launch(connected(99, changes), address)
        t.assertIs(launch.wait(), False)
        t.assertEqual(launch.now, 8)
    t.assertIs(Launch().wifi.supported_grace("wlan0"), True)
    t.assertIs(Launch().wifi.supported_grace("eth0"), False)


def test_address_grace_needs_the_same_network_and_a_usable_address():
    since_9 = lambda now: ADDRESS if now >= 9 else None

    def grace(status, address=since_9, prepare=lambda launch: None):
        launch = Launch(status, address)
        prepare(launch)
        return launch.wait(), launch.now
    t.assertEqual(grace(connected(9)), (True, 9))
    other = b"aa:00:00:00:00:02"
    # Kobo Home moved to another network, or lost this one: over at once.
    t.assertEqual(grace(lambda now: {**connected(9)(now), **({b"bssid": other} if now >= 8.5 else {})}), (False, 8.5))
    t.assertEqual(grace(lambda now: {b"wpa_state": b"SCANNING"} if now >= 8.5 else connected(9)(now)), (False, 8.5))
    # The kernel had an address before the supplicant reported one: not what this wait is for.
    t.assertEqual(grace(connected(9), lambda now: ADDRESS), (False, 8))
    # The kernel cannot say.
    t.assertEqual(grace(connected(9), lambda now: OSError(errno.ENODEV, "no such device")), (False, 8))
    # An address only one of the two knows, or two different ones, never counts.
    t.assertEqual(grace(connected(99)), (False, 12))
    t.assertEqual(grace(connected(9), lambda now: None), (False, 12))
    t.assertEqual(grace(connected(9), lambda now: "192.0.2.21" if now >= 9 else None), (False, 12))
    # Nor does one without a route on this link, or with the link down.
    t.assertEqual(grace(connected(9), prepare=lambda launch: launch.route(destination="198.51.100.0")), (False, 12))
    t.assertEqual(grace(connected(9), prepare=lambda launch: launch.put("net/wlan0/operstate", "dormant\n")), (False, 12))


def test_address_grace_rechecks_before_it_says_ready():
    # The association and both addresses are read once more after the route: a change there is not ready.
    for name, second in {
        "another network": {b"bssid": b"aa:00:00:00:00:02"}, "another address": {b"ip_address": b"192.0.2.21"},
    }.items():
        launch = Launch(address=lambda now: ADDRESS if now >= 9 else None)

        def status(now):
            again = launch.asked.count((9, 0.5)) > 1
            return {**connected(9)(now), **(second if again else {})}
        launch.status = status
        t.assertIs(launch.wait(), False, name)
        t.assertEqual(launch.now, 9, name)


def test_on_link_route():
    launch = Launch()
    has = lambda address=ADDRESS: launch.wifi.has_on_link_route("wlan0", ipaddress.IPv4Address(address))
    t.assertIs(has(), True)
    for address in ("0.0.0.0", "127.0.0.1", "169.254.10.20", "224.0.0.1", "198.51.100.7"):
        t.assertIs(has(address), False, address)
    launch.route(destination="0.0.0.0", mask="0.0.0.0")
    t.assertIs(has(), False, "a default route")
    launch.route(flags=3)
    t.assertIs(has(), False, "through a gateway")
    launch.route(flags=0)
    t.assertIs(has(), False, "a route that is down")
    launch.route(name="usb0")
    t.assertIs(has(), False, "another interface")
    launch.route(destination="192.0.2.16", mask="255.255.255.240")
    t.assertIs(has(), True)
    t.assertIs(has("192.0.2.40"), False, "outside a smaller network")


# ---- Configs

# Qt6 actions of the installed NickelMenu, the fern.12 build made from 8f5387e (docs/nickelmenu-fork.md), from its
# src/action.h. A list of its own, so that an action added to the fork cannot hide a config the Kobo cannot run.
INSTALLED_ACTIONS = set("""
    cmd_spawn cmd_output dbg_syslog dbg_error dbg_msg dbg_toast kfmon kfmon_id
    nickel_setting nickel_browser nickel_misc nickel_open nickel_wifi
    nickel_bluetooth nickel_orientation nickel_screenshot power power_confirm fern_ssh skip uninstall
""".split())
CONFIGS = ("nickelmenu/koreader", "nickelmenu/fern-tab/options-ui",
           "nickelmenu/fern-tools/tools", "nickelmenu/usb-recovery/usb-connect", "ssh/local-ssh",
           "ssh/.local-ssh-native-actions")


def actions_of(text):
    for number, line in enumerate(text.splitlines(), 1):
        fields = [field.strip() for field in line.split(":", 4)]
        if fields[0] == "menu_item":
            yield number, fields[3]
        elif fields[0] in FLAGS:
            yield number, fields[1]


def unknown_actions(text):
    return [(number, action) for number, action in actions_of(text) if action not in INSTALLED_ACTIONS]


def test_configs_use_installed_actions():
    for config in CONFIGS:
        text = (core.REPO / config).read_text(encoding="utf-8")
        t.assertEqual(unknown_actions(text), [], f"{config}: the installed NickelMenu cannot run these")
        t.assertEqual(any(actions_of(text)), not config.endswith("options-ui"), f"{config}: its actions are found")
    # The look itself finds one, also with the spaces the configs have.
    t.assertEqual(unknown_actions("# menu_item:main:A:no:x\nmenu_item :main :A :nickel_wifi :enable\n"
                                  "  chain_success :nickel_extras :web\nmenu_item:main:B:later:x\n"),
                  [(3, "nickel_extras"), (4, "later")])


if __name__ == "__main__":
    status = run_tests(globals(), workers=4)
    _folder.cleanup()
    sys.exit(status)
