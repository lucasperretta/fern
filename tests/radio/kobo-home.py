# run-host:
# covers: patches/koreader-v2026.07.1-monza-entry.patch patches/koreader-v2026.07.1-monza-exit.patch
# covers: patches/koreader-v2026.07.1-monza-bt-handoff.patch patches/koreader-v2026.07.1-home-rotation.patch
# covers: patches/koreader-v2026.07.1-wifi-launch-trace.patch patches/koreader-v2026.07.1-wifi-auto-restart.patch
# covers: patches/koreader-v2026.07.1-fern-brand.patch patches/koreader-v2026.07.1-wifi-radio-fault.patch
# covers: release/build-release.py patches/kobo-menu-icons/fern-usb-session.png
# scans: patches/koreader-v2026.07.1-*.patch
# tier: everyday
"""Fern opens from Kobo Home, and Exit goes back to it: the built koreader.sh and nickel.sh, run whole.

Every device path of the two scripts points into a small copy of the Kobo's folders, every command that would touch
the Kobo is a stand-in that notes its call, and waits are counted. Each script runs under /bin/sh and /bin/dash.
"""
import os
import shutil
import signal
import subprocess
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path

sys.path[:0] = [str(Path(__file__).resolve().parents[1] / "support"), str(Path(__file__).resolve().parent / "support")]
import core  # tests/radio/support/core.py
from standins import StandIns, run_tests, wait_for  # tests/support/standins.py

t = unittest.TestCase()
_folder = tempfile.TemporaryDirectory()
built = core.build(Path(_folder.name) / "stage", "koreader.sh", "nickel.sh")

LIBRA = "N000000000000,4.9.77,6.0.279225,4.9.77,4.9.77,00000000-0000-0000-0000-000000000390"
OTHERS = {  # firmware and model that keep KOReader's own way
    "another firmware": LIBRA.replace("6.0.279225", "6.0.279226"),
    "another model": LIBRA.replace("0390", "0391"),
    "an older reader": "N000000000000,4.9.77,4.38.23171,4.9.77,4.9.77,00000000-0000-0000-0000-000000000388",
}
HOME_PROCESSES = ("nickel hindenburg sickel fickel strickel fontickel adobehost foxitpdf iink dhcpcd-dbus dhcpcd "
                  "fmon nanoclock.lua memorylogger QtWebEngineProcess")
HOME_LOG = "Libra Colour: requested normal firmware 6 Home startup"


class Kobo:
    def __init__(self, shell, version=LIBRA):
        self.shell = shell
        self.root = root = Path(tempfile.mkdtemp(dir=_folder.name)).resolve()
        self.koreader = root / "mnt/onboard/.adds/koreader"
        self.log = root / "events"
        self.bin = StandIns(root / "bin")
        for folder in ("tmp", "proc", "etc", "sbin", "dev", "run/kobo/udev", "mnt/onboard/.adds/koreader",
                       "mnt/onboard/.adds/kobo-launch", "sys/class/graphics/fb0"):
            (root / folder).mkdir(parents=True)
        self.put("mnt/onboard/.kobo/version", version + "\n")
        self.put("home-runs", "")
        for name in ("sync", "logger", "killall", "sleep", "usleep", "rmmod", "mount", "umount", "reboot", "poweroff",
                     "killall", "wpa_cli", "ifconfig", "dhcpcd", "wlarm_le", "udevadm"):
            self.note(name)
        self.note("reboot", folder=root / "sbin")
        self.bin.add("ip", "exit 1\n")

    def put(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        return path

    def read(self, name):
        path = self.root / name
        return path.read_text() if path.exists() else None

    def note(self, name, more="", folder=None, words="$*"):
        (StandIns(folder) if folder else self.bin).add(
            name, f'echo "{Path(name).name}{" " if words else ""}{words}" >>"{self.log}"\n{more}')

    def run(self, script, *words, **env):
        kept = {name: value for name, value in os.environ.items() if not name.startswith(("KOBO_", "FERN_", "QT_"))}
        kept.pop("LD_LIBRARY_PATH", None)
        # Into a file: what the script leaves running on purpose keeps the output it inherited.
        with (self.root / "output").open("w+") as output:
            done = subprocess.run([self.shell, str(script), *words], cwd=self.root, timeout=60,
                                  stdin=subprocess.DEVNULL, stdout=output, stderr=output,
                                  env=dict(kept, PATH=self.bin.path(), WIFI_MODULE="wlan_drv_gen4m",
                                           INTERFACE="wlan0", PLATFORM="mt8113t-ntx", **env))
            output.seek(0)
            done.stderr = output.read()
        t.assertNotIn("not found", done.stderr, "a command without a stand-in")
        return done

    def events(self, *starts):
        rows = self.log.read_text().splitlines() if self.log.exists() else []
        return [row for row in rows if not starts or row.startswith(starts)]


def kobos(cases):
    for shell in core.shells():
        try:
            cases(lambda version=LIBRA: Kobo(shell, version))
        except Exception:
            print(f"under {shell}:", flush=True)
            raise


# ---- Opening Fern: koreader.sh

def opening(kobo, exits=(0,), replaying=0):
    """exits: how each run of reader.lua ends. replaying: how many times Kobo Home's event replay is still found."""
    root = kobo.root
    kobo.put("sys/devices/system/cpu/cpufreq/policy0/scaling_governor", "interactive\n")
    kobo.put("sys/class/graphics/fb0/rotate", "2\n")
    kobo.put("sys/class/graphics/fb0/bits_per_pixel", "32\n")
    kobo.put("sys/devices/platform/bt/rfkill/rfkill0/state", "1\n")
    kobo.put("proc/modules", "sdio_bt_pwr 1 0\nwlan_drv_gen4m 1 0\n")
    kobo.put("proc/mounts", "")
    kobo.put("etc/resolv.conf", "nameserver 192.0.2.1\n")
    kobo.put("tmp/nickel-hardware-status", "")
    kobo.put("exits", "".join(f"{code}\n" for code in exits))
    kobo.put("replaying", f"{replaying}\n")
    kobo.bin.add("pidof", "exit 1\n")
    kobo.bin.add("pkill", f'''case "$*" in
        "-0 nickel") [ -e "{root}/home-runs" ] ;;
        "-0 -x udev-sync.sh") read -r n <"{root}/replaying"; [ "$n" -gt 0 ] || exit 1; echo $((n - 1)) >"{root}/replaying" ;;
        *) exit 1 ;;
        esac\n''')
    kobo.note("killall", f'case " $* " in *" nickel "*) rm -f "{root}/home-runs" ;; esac\n')
    for name in ("fbdepth", "luajit", "tar", "nickel.sh"):
        kobo.note(name, folder=kobo.koreader)
    StandIns(kobo.koreader).add("fbink", 'echo "hasColorPanel=1;"\n')
    kobo.note("reader.lua", f'''[ ! -e "{root}/home-runs" ] || echo "Kobo Home still runs" >>"{kobo.log}"
        [ ! -e "{root}/tmp/nickel-hardware-status" ] || echo "Kobo Home's FIFO is still there" >>"{kobo.log}"
        read -r code <"{root}/exits"; sed 1d "{root}/exits" >"{root}/rest"; mv "{root}/rest" "{root}/exits"
        exit "$code"\n''', kobo.koreader,
              "home=${FERN_HOME_LAUNCH-unset} rotation=${FERN_HOME_ROTATION-unset} trace=${KOBO_APPS_WIFI_TRACE-unset}: $*")
    text = core.sandbox(built["koreader.sh"], root)
    start = f'exec "{root}/tmp/koreader.sh" "$@"'
    t.assertIn(start, text)  # it goes on from a copy outside the storage: the same shell runs that
    script = kobo.koreader / "koreader.sh"
    script.write_text(text.replace(start, start.replace("exec ", f"exec {kobo.shell} ")))
    return script


def open_fern(kobo, *words, env=(), **options):
    return kobo.run(opening(kobo, **options), *words, PRODUCT="monzaKobo", NICKEL_HOME="/home", **dict(env))


def test_a_session_from_kobo_home():
    def cases(kobo):
        device = kobo()
        done = open_fern(device, "a-book", exits=(85, 85, 0),
                         env={"FERN_HOME_ROTATION": "2", "KOBO_APPS_WIFI_TRACE": "1"})
        t.assertEqual(done.returncode, 0, done.stderr)
        # Kobo Home is stopped before Fern starts. What belongs to this opening holds for the first run only:
        # after a restart in place, Fern may not restart the Kobo by itself or take over Home's rotation.
        t.assertEqual(device.events("reader", "Kobo Home"), [
            "reader.lua home=1 rotation=2 trace=1: a-book", "reader.lua home=unset rotation=unset trace=unset: a-book",
            "reader.lua home=unset rotation=unset trace=unset: a-book"])
        # Exit: the screen goes back to how Kobo Home had it, then Kobo Home starts, once.
        t.assertTrue(wait_for(lambda: device.events("nickel.sh")))
        t.assertEqual(device.events("fbdepth", "nickel.sh")[-2:], ["fbdepth -d 32 -r 2", "nickel.sh "])
        t.assertEqual(len(device.events("nickel.sh")), 1)
        t.assertEqual(device.events("reboot", "poweroff"), [])
    kobos(cases)


def test_a_session_from_elsewhere_is_not_a_home_launch():
    def cases(kobo):
        device = kobo()
        (device.root / "home-runs").unlink()
        open_fern(device)
        t.assertEqual(device.events("reader", "Kobo Home"), [
            "reader.lua home=unset rotation=unset trace=unset: ", "Kobo Home's FIFO is still there"])
        t.assertEqual(device.events("nickel.sh", "reboot"), ["reboot "], "no Kobo Home to go back to")
    kobos(cases)


def test_bluetooth_stays_up_on_the_libra_colour():
    def cases(kobo):
        device = kobo()
        open_fern(device)
        # Firmware 6 owns the Bluetooth service: neither it nor the adapter is stopped.
        t.assertEqual(device.events("killall"), ["killall -q -TERM " + HOME_PROCESSES])
        t.assertEqual(device.events("rmmod", "luajit"), [])
        t.assertEqual(device.read("sys/devices/platform/bt/rfkill/rfkill0/state"), "1\n")
        for name, version in OTHERS.items():
            device = kobo(version)
            open_fern(device)
            t.assertEqual(device.events("killall"),
                          ["killall -q -TERM bluealsa bluetoothd", "killall -q -TERM " + HOME_PROCESSES], name)
            t.assertEqual(device.events("rmmod", "luajit"),
                          ["luajit frontend/device/kobo/ntx_io.lua 126 0", "rmmod sdio_bt_pwr"], name)
            t.assertEqual(device.read("sys/devices/platform/bt/rfkill/rfkill0/state"), "0\n", name)
    kobos(cases)


def test_hardware_events_go_to_the_backlog():
    def cases(kobo):
        for backlog in (None, "an earlier event\n"):
            device = kobo()
            fifo = device.root / "run/kobo/udev/fifo"
            os.mkfifo(fifo)
            if backlog:
                device.put("run/kobo/udev/backlog", backlog)
            t.assertEqual(open_fern(device).returncode, 0)
            t.assertEqual(os.readlink(fifo), "backlog")
            t.assertEqual(device.events("sleep", "logger"), [])
            with fifo.open("a") as events:  # what udev does while Fern runs
                events.write("a new event\n")
            t.assertEqual(device.read("run/kobo/udev/backlog"), (backlog or "") + "a new event\n")
            t.assertEqual(sorted(os.listdir(fifo.parent)), ["backlog", "fifo"])
        # Redirected already, or no FIFO: nothing to do, also while the replay runs.
        for make in (lambda path: path.symlink_to("backlog"), lambda path: None):
            device = kobo()
            make(device.root / "run/kobo/udev/fifo")
            before = os.listdir(device.root / "run/kobo/udev")
            t.assertEqual(open_fern(device, replaying=99).returncode, 0)
            t.assertEqual(os.listdir(device.root / "run/kobo/udev"), before)
            t.assertEqual(device.events("sleep"), [])
        # Another firmware has no such queue: its files stay.
        device = kobo(OTHERS["another firmware"])
        os.mkfifo(device.root / "run/kobo/udev/fifo")
        t.assertEqual(open_fern(device).returncode, 0)
        t.assertTrue((device.root / "run/kobo/udev/fifo").is_fifo())
    kobos(cases)


PICTURE = "patches/kobo-menu-icons/fern-usb-session.png"
UNPACKED = "the picture that was unpacked"


def share_storage(kobo, picture=True, tar=0, copies=True, language=None):
    """A USB storage session, then Exit. Returns the picture KoboUSBMS showed, or None when it did not start."""
    script = opening(kobo, exits=(86, 0))
    session = kobo.root / "mnt/usbms"
    if picture:
        kept = kobo.koreader / PICTURE
        kept.parent.mkdir(parents=True)
        kept.write_bytes((core.REPO / PICTURE).read_bytes())
    if language:
        kobo.put("mnt/onboard/.adds/koreader/settings.reader.lua", f'    ["language"] = "{language}",\n')
    kobo.note("tar", f'''[ {tar} -eq 0 ] || exit {tar}
        mkdir -p "{session}/resources/img" "{session}/resources/fonts"
        printf "%s" "{UNPACKED}" >"{session}/resources/img/koreader.png"
        cp -RP "{kobo.root}/usbms" "{kobo.root}/usbms.body" "{session}"\n''', kobo.koreader)
    StandIns(kobo.root).add("usbms", f'''echo "usbms $LANGUAGE $(ls resources/img)" >>"{kobo.log}"
        cat resources/img/koreader.png >"{kobo.root}/shown"\n''')
    if not copies:  # the copy stops halfway
        kobo.bin.add("cp", '''for to; do :; done
            case "$*" in *fern-usb-session*) printf half >"$to"; echo "cp: no space" >&2; exit 1 ;; esac
            exec /bin/cp "$@"\n''')
    done = kobo.run(script, PRODUCT="monzaKobo", NICKEL_HOME="/home")
    t.assertEqual(done.returncode, 0, done.stderr)
    t.assertEqual(len(kobo.events("reader")), 2, "Fern comes back after the session")
    t.assertFalse(session.exists(), "nothing of the session stays")
    t.assertEqual(kobo.events("poweroff", "reboot", "sleep"), [])
    shown = kobo.root / "shown"
    return shown.read_bytes() if shown.exists() else None


def test_a_usb_session_shows_the_frond():
    def cases(kobo):
        frond = (core.REPO / PICTURE).read_bytes()
        device = kobo()
        t.assertEqual(share_storage(device), frond)
        t.assertEqual(device.events("usbms"), ["usbms C koreader.png"], "one picture, in the place the program reads")
        device = kobo()
        t.assertEqual(share_storage(device, language="es"), frond)
        t.assertEqual(device.events("usbms"), ["usbms es koreader.png"])
        # Without the frond, or when the copy fails, sharing starts as before.
        for name, how in {"no picture": {"picture": False}, "half a copy": {"copies": False}}.items():
            device = kobo()
            t.assertEqual(share_storage(device, **how), UNPACKED.encode(), name)
            t.assertEqual(device.events("usbms"), ["usbms C koreader.png"], name)
        # Nothing was unpacked: no session, as before.
        t.assertIsNone(share_storage(kobo(), tar=1))
    kobos(cases)


def test_the_usb_picture_has_the_format_of_the_one_it_replaces():
    with tarfile.open(core.stock() / "data/KoboUSBMS.tar.gz") as archive:
        name = next(n for n in archive.getnames() if n.endswith("resources/img/koreader.png"))
        before = archive.extractfile(name).read()
    # Size, bit depth, color type and interlacing, from the PNG's first chunk.
    t.assertEqual((core.REPO / PICTURE).read_bytes()[:29], before[:29])


SUPPLY = "sys/class/power_supply"
OLD, NEW = "bd71827_bat", "battery"


def minimal_busybox(device, fault):
    """Restrict the commands in the copy step to the Kobo's small BusyBox option set."""
    # Firmware 6 rejects conv=notrunc. With seek alone it truncates the output.
    device.bin.add("dd", '''
        [ "$1" = if=./usbms ] || exit 1
        case "$*" in
            "if=./usbms bs=248320 count=1"|"if=./usbms bs=248435 skip=1"|"if=./usbms bs=248439 skip=1") ;;
            "if=./usbms bs=1 skip="*)
                [ "$#" -eq 4 ] && [ "${4#count=}" -le 31 ] || exit 1 ;;
            *) exit 1 ;;
        esac
    ''' + ("printf bad\n" if fault == "short write" else 'exec /bin/dd "$@"\n'))
    for tool, allowed in (
            ("mkdir", "-m 700 ./fern-usb"), ("chmod", "700 ./fern-usb/usbms"),
            ("cut", f"-d, -f3,6 {device.root}/mnt/onboard/.kobo/version")):
        action = 'exec ' + shutil.which(tool) + ' "$@"'
        if tool == "mkdir" and fault == "no copy":
            action = "exit 1"
        device.bin.add(tool, f'''if [ "$PWD" = "{device.root}/mnt/usbms" ]; then
            [ "$*" = "{allowed}" ] || exit 1
            {action}
        fi
        exec {shutil.which(tool)} "$@"\n''')
    sha = shutil.which("sha256sum") or "shasum -a 256"
    device.bin.add("sha256sum", f'''case "$*" in
        ./usbms|./fern-usb/usbms) exec {sha} "$@" ;;
        *) exit 1 ;;
    esac\n''')


def usb_program(device, batteries, chargers, status="Charging", fault=None, result=0):
    """Catch the actual bytes passed to env, before the host can try to run ARM code."""
    script = opening(device, exits=(86, 0))
    for name in batteries:
        device.put(f"{SUPPLY}/{name}/status", status + "\n")
        device.put(f"{SUPPLY}/{name}/capacity", "100\n")
    for name in chargers:
        device.put(f"{SUPPLY}/{name}/charger_type", "SDP\n")
    archive = core.stock() / "data/KoboUSBMS.tar.gz"
    t.assertEqual(core.release().sha256_file(archive), "1447fd7a5bfe41930bb23a57e411db08a6d132b0e346f1d4e88f29b9f670967b")
    with tarfile.open(archive) as source:
        stock = source.extractfile("./usbms").read()
    original = stock + (b"changed" if fault == "other version" else b"")
    (device.root / "original").write_bytes(original)
    device.note("tar", f'''[ "$1 $2 $3" = "xzf ./data/KoboUSBMS.tar.gz -C" ] || exit 1
        mkdir -p "$4/resources/img"
        cp "{device.root}/original" "$4/usbms" && chmod 755 "$4/usbms"\n''', device.koreader)
    minimal_busybox(device, fault)
    device.note("env", f'''[ -x "$2" ] || exit 99
        cp ./usbms "{device.root}/unchanged"
        cp "$2" "{device.root}/selected"
        if [ "$2" != ./usbms ]; then exit {result}; fi\n''')
    done = device.run(script, PRODUCT="monzaKobo", NICKEL_HOME="/home")
    t.assertEqual(done.returncode, 0, done.stderr)
    t.assertEqual(len(device.events("reader")), 2, "Fern comes back")
    t.assertEqual(device.events("poweroff", "reboot", "sleep"), [])
    t.assertFalse((device.root / "mnt/usbms").exists())
    t.assertEqual((device.root / "unchanged").read_bytes(), original)
    return original, (device.root / "selected").read_bytes()


def test_usb_release_launcher():
    release = core.release()
    with tempfile.TemporaryDirectory() as folder:
        package = release.Package(Path(folder) / "package")
        release.add_core(package, core.REPO, core.stock(), folder)
        t.assertEqual((package.root / release.KOREADER / "koreader.sh").read_text(), built["koreader.sh"])
        t.assertFalse(any("usbms" in path.lower() for path in package.files), "the archive stays stock")


def test_usb_status_file():
    # Read the path the MediaTek branch will use. The launcher must never infer
    # a cable from the charge level or switch paths based on the reading.
    for status in ("Charging", "Full", "Not charging", "Discharging"):
        device = Kobo("/bin/sh")
        stock, selected = usb_program(device, [NEW], [NEW], status=status)
        start = stock.index(f"/{SUPPLY}/{OLD}/status\0".encode())
        name = selected[start:].split(b"\0", 1)[0].decode()
        t.assertEqual(device.read(name.lstrip("/")), status + "\n")


def test_usb_paths():
    def cases(kobo):
        for batteries, chargers, battery, charger in (
                ([OLD], [OLD], OLD, OLD), ([NEW], [NEW], NEW, NEW),
                ([NEW, OLD], [NEW, OLD], OLD, OLD), ([], [], OLD, OLD),
                ([NEW], [OLD], NEW, OLD), ([OLD], [NEW], OLD, NEW),
                ([NEW], ["ac/device"], NEW, "ac/device"), ([OLD], ["ac/device"], OLD, "ac/device"),
                ([NEW], [], OLD, OLD), ([], [NEW], OLD, OLD)):
            device = kobo()
            stock, selected = usb_program(device, batteries, chargers)
            expected = bytearray(stock)
            for leaf, node in (("status", battery), ("capacity", battery), ("charger_type", charger)):
                start = stock.index(f"/{SUPPLY}/{OLD}/{leaf}\0".encode())
                path = f"/{SUPPLY}/{node}/{leaf}\0".encode()
                expected[start:start + len(path)] = path
            t.assertTrue(selected == expected, (batteries, chargers))
            program = "./usbms" if selected == stock else "./fern-usb/usbms"
            t.assertEqual(device.events("env"), ["env LANGUAGE=C " + program])
    kobos(cases)


def test_usb_fallback():
    def cases(kobo):
        for fault in ("other version", "no copy", "short write", "another model", "an older reader"):
            device = kobo(OTHERS.get(fault, LIBRA))
            stock, selected = usb_program(device, [NEW], [NEW], fault=fault)
            t.assertTrue(selected == stock, fault)
            t.assertEqual(device.events("env"), ["env LANGUAGE=C ./usbms"])
        for result in (126, 127, 86):
            device = kobo()
            stock, selected = usb_program(device, [NEW], [NEW], result=result)
            expected = ["env LANGUAGE=C ./fern-usb/usbms"]
            if result != 86:  # could not start, as opposed to the program's own refusal
                expected.append("env LANGUAGE=C ./usbms")
            t.assertEqual(device.events("env"), expected)
            t.assertEqual(selected == stock, result != 86)
    kobos(cases)


def stays_in_home(device, done):
    t.assertEqual(done.returncode, 1)
    t.assertEqual(device.events("killall", "reader", "nickel.sh"), [], "Kobo Home runs on, Fern does not start")
    t.assertTrue((device.root / "run/kobo/udev/fifo").is_fifo(), "Kobo Home keeps its FIFO")


def test_waits_for_a_returning_home_to_replay_its_events():
    def cases(kobo):
        for replaying in (3, 15):
            device = kobo()
            os.mkfifo(device.root / "run/kobo/udev/fifo")
            t.assertEqual(open_fern(device, replaying=replaying).returncode, 0)
            t.assertEqual(device.events("sleep"), ["sleep 1"] * replaying)
            t.assertEqual(os.readlink(device.root / "run/kobo/udev/fifo"), "backlog")
            t.assertEqual(len(device.events("reader")), 1)
        # Still replaying after 15 s: Fern does not open, and says so in the system log.
        device = kobo()
        os.mkfifo(device.root / "run/kobo/udev/fifo")
        stays_in_home(device, open_fern(device, replaying=99))
        t.assertEqual(device.events("sleep"), ["sleep 1"] * 15)
        t.assertEqual(device.events("logger"),
                      ["logger -t koreader Home is still replaying hardware events; staying in Home"])
    kobos(cases)


def test_an_unexpected_backlog_keeps_kobo_home():
    def cases(kobo):
        for make in (lambda path: path.mkdir(), lambda path: path.symlink_to("elsewhere")):
            device = kobo()
            os.mkfifo(device.root / "run/kobo/udev/fifo")
            make(device.root / "run/kobo/udev/backlog")
            stays_in_home(device, open_fern(device))
    kobos(cases)


def test_trace_of_the_stop_of_kobo_home():
    def cases(kobo):
        for uptime, prefix in (("77.10 3.00\n", "77.10"), (None, "unknown")):
            device = kobo()
            if uptime:
                device.put("proc/uptime", uptime)
            open_fern(device, env={"KOBO_APPS_WIFI_TRACE": "1"})
            t.assertEqual(device.read("mnt/onboard/.adds/kobo-launch/wifi-launch.trace").splitlines(),
                          [f"{prefix} before_nickel_stop iface=0 socket=0 ipv4=0 nickel=running",
                           f"{prefix} after_nickel_wait iface=0 socket=0 ipv4=0 nickel=stopped"])
        # The radio is there: with an address, without one, and when `ip` cannot say.
        for answer, ipv4 in (("echo 'inet 192.0.2.5/24 scope global wlan0'", "1"), ("echo '2: wlan0: <UP>'", "0"), ("exit 1", "unknown")):
            device = kobo()
            device.put("proc/uptime", "77.10 3.00\n")
            (device.root / "sys/class/net/wlan0").mkdir(parents=True, exist_ok=True)
            device.bin.add("ip", f'[ "$*" = "-4 addr show dev wlan0" ] || exit 1\n{answer}\n')
            open_fern(device, env={"KOBO_APPS_WIFI_TRACE": "1"})
            t.assertEqual(device.read("mnt/onboard/.adds/kobo-launch/wifi-launch.trace").splitlines()[0],
                          f"77.10 before_nickel_stop iface=1 socket=0 ipv4={ipv4} nickel=running")
        device = kobo()
        device.put("proc/uptime", "77.10 3.00\n")
        open_fern(device)
        t.assertIsNone(device.read("mnt/onboard/.adds/kobo-launch/wifi-launch.trace"))
    kobos(cases)


# ---- Exit: nickel.sh

def leave_fern(kobo, product="monzaKobo", udev_sync=True, driver="unregisters", hci0=True, node=True, services=""):
    """driver: what the write that turns Bluetooth off does. services: the audio services that still run."""
    root = kobo.root
    kobo.put("proc/modules", "wlan_drv_gen4m 1 0\n")
    kobo.put("etc/resolv.conf", "nameserver 192.0.2.1\n")
    kobo.put("etc/init.d/display-init.sh", "")
    kobo.put("usr/bin/hwdetect", "")
    kobo.put("usr/libexec/platform/utils.sh", f"get_product_name() {{ echo {product}; }}\n")
    kobo.put("usr/libexec/platform/nickel-env.sh", "export FROM_NICKEL_ENV=1\n")
    if hci0:
        (root / "sys/class/bluetooth/hci0").mkdir(parents=True)
    if node:
        kobo.put("dev/wmtBluetooth", "")
    # The boot animation runs until it is stopped.
    kobo.bin.add("animator.sh", f'echo "$$" >"{root}/animator"\nexec /bin/sleep 300\n')
    kobo.bin.add("md5sum", "echo same\n")
    kobo.bin.add("nproc", "echo 2\n")
    kobo.bin.add("pkill", "exit 1\n")
    kobo.bin.add("pidof", f'case " {services} " in *" $1 "*) exit 0 ;; esac; exit 1\n')
    for name in ("pulseaudio", "speech-dispatcher"):
        kobo.note(name)
    kobo.note("wmt-wifi-power.sh", folder=kobo.koreader)
    # The write runs in the background: a wait of 250 ms is over when it had its turn.
    kobo.bin.add("usleep", f'''echo "usleep $1" >>"{kobo.log}"
        n=0; until [ -e "{root}/written" ] || [ "$n" -ge 400 ]; do /bin/sleep 0.05; n=$((n + 1)); done\n''')
    kobo.bin.add("bt-write", f'''read -r value; echo "bluetooth $value" >>"{kobo.log}"\n''' + {
        "unregisters": f'rmdir "{root}/sys/class/bluetooth/hci0"; : >"{root}/written"\n',
        "stays": f': >"{root}/written"\n',
        "hangs": f'echo "$$" >"{root}/hanging"; : >"{root}/written"; exec /bin/sleep 300\n',
        "fails": f': >"{root}/written"; exit 1\n',
    }[driver])
    home = root / "usr/local/Kobo"
    for name in ("hindenburg", "memorylogger"):
        kobo.note(name, folder=home)
    kobo.note("nickel", f'''{{ echo "library=${{LD_LIBRARY_PATH-unset}} sink=${{QT_GSTREAMER_PLAYBIN_AUDIOSINK-unset}}"
        echo "device=${{QT_GSTREAMER_PLAYBIN_AUDIOSINK_DEVICE_PARAMETER-unset}} cores=${{CPU_CORES-unset}}"
        echo "env=${{FROM_NICKEL_ENV-unset}} metrics=${{QT_USE_SYSTEM_LINE_METRICS-unset}} backtrace=${{RUST_BACKTRACE-unset}}"
        echo "product=$PRODUCT here=$PWD"; }} >"{root}/nickel-env"\n: >"{root}/home-started"\n''', home)
    if udev_sync:
        kobo.note("udev-sync.sh", folder=root / "usr/libexec/nickel")
    text = built["nickel.sh"]
    for original, stand_in in (
            ('PATH="/sbin:/bin:/usr/sbin:/usr/bin:/usr/lib:"', 'PATH="$STAND_INS"'),
            ("[ -c /dev/wmtBluetooth ]", "[ -e /dev/wmtBluetooth ]"),
            ("(echo 0 >/dev/wmtBluetooth)", "(echo 0 | bt-write)")):
        t.assertEqual(text.count(original), 1, original)
        text = text.replace(original, stand_in)
    script = kobo.koreader / "nickel.sh"
    script.write_text(core.sandbox(text, root))
    animator = root / "animator"
    try:
        done = kobo.run(script, KOREADER_DIR=str(kobo.koreader), LD_LIBRARY_PATH="/koreader/libs",
                        STAND_INS=kobo.bin.path())
        t.assertEqual(done.returncode, 0, done.stderr)
        t.assertTrue(wait_for(lambda: (root / "home-started").exists()), "Kobo Home starts")
        kobo.animation_ended = animator.exists() and ended(int(animator.read_text()))
        hanging = root / "hanging"
        kobo.write_still_runs = hanging.exists() and not ended(int(hanging.read_text()))
    finally:  # both are this test's own processes
        for name in ("animator", "hanging"):
            if (root / name).exists() and not ended(int((root / name).read_text())):
                os.kill(int((root / name).read_text()), signal.SIGKILL)
    kobo.crash_log = (kobo.read("mnt/onboard/.adds/koreader/crash.log") or "").splitlines()
    return done


def ended(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return True
    return False


def test_exit_starts_the_firmware_6_home():
    def cases(kobo):
        device = kobo()
        leave_fern(device)
        t.assertTrue(wait_for(lambda: device.events("udev-sync.sh") and device.events("memorylogger")
                              and device.events("hindenburg")))
        # Wi-Fi goes off first, then Bluetooth, then Kobo Home starts with the firmware's own arguments.
        order = [row for row in device.events() if row.split()[0] in (
            "killall", "wpa_cli", "ifconfig", "wmt-wifi-power.sh", "bluetooth", "sync", "pulseaudio", "speech-dispatcher")]
        t.assertEqual(order, ["killall -q -TERM restore-wifi-async.sh enable-wifi.sh obtain-ip.sh wmt-wifi-power.sh",
                              "killall -q -TERM udhcpc default.script dhcpcd", "wpa_cli -i wlan0 terminate",
                              "ifconfig wlan0 down", "wmt-wifi-power.sh off", "bluetooth 0",
                              "sync ", "pulseaudio --system --daemonize --disallow-exit", "speech-dispatcher --run-daemon"])
        rows = device.events()
        for name in ("nickel -platform kobo", "hindenburg ", "memorylogger ", "udev-sync.sh "):
            t.assertEqual(rows.count(name), 1, name)
            t.assertGreater(rows.index(name), rows.index("speech-dispatcher --run-daemon"), name)
        t.assertEqual(device.read("nickel-env").splitlines(), [
            "library=unset sink=unset", "device=unset cores=2", "env=1 metrics=1 backtrace=1", "product=monzaKobo here=/"])
        t.assertEqual(device.crash_log, ["Libra Colour: Bluetooth off for Home", HOME_LOG])
        t.assertFalse((device.root / "tmp/nickel-hardware-status").exists(), "no FIFO of the older firmware")
        t.assertTrue(device.animation_ended, "the boot animation is stopped before Kobo Home draws")
    kobos(cases)


def test_exit_keeps_the_audio_services_that_run():
    def cases(kobo):
        for running, started in (("pulseaudio speech-dispatcher", []),
                                 ("pulseaudio", ["speech-dispatcher --run-daemon"]),
                                 ("speech-dispatcher", ["pulseaudio --system --daemonize --disallow-exit"])):
            device = kobo()
            leave_fern(device, services=running)
            t.assertEqual(device.events("pulseaudio", "speech-dispatcher"), started, running)
    kobos(cases)


def test_exit_elsewhere_starts_home_the_usual_way():
    def cases(kobo):
        for name, version, options in (
                ("another firmware", OTHERS["another firmware"], {}),
                ("another model", LIBRA, {"product": "spaColour"}),
                ("no firmware 6 event queue", LIBRA, {"udev_sync": False})):
            device = kobo(version)
            leave_fern(device, **options)
            t.assertEqual(device.events("nickel "), ["nickel -platform kobo -skipFontLoad"], name)
            t.assertTrue((device.root / "tmp/nickel-hardware-status").is_fifo(), name)
            t.assertEqual(device.read("nickel-env").splitlines()[0],
                          f"library={device.root}/usr/local/Kobo sink=alsasink", name)
            # Only the Libra Colour firmware 6 way hands Bluetooth over and reports it.
            t.assertEqual(device.events("bluetooth", "memorylogger", "udev-sync.sh", "pulseaudio"), [], name)
            t.assertEqual(device.crash_log, [], name)
    kobos(cases)


# ---- Exit hands Bluetooth over switched off

def test_adapter_absent_changes_nothing():
    def cases(kobo):
        device = kobo()
        leave_fern(device, hci0=False)
        t.assertEqual((device.events("bluetooth", "usleep"), device.crash_log), ([], [HOME_LOG]))
    kobos(cases)


def test_no_bluetooth_node_changes_nothing():
    def cases(kobo):
        device = kobo()
        leave_fern(device, node=False)
        t.assertEqual((device.events("bluetooth", "usleep"), device.crash_log), ([], [HOME_LOG]))
        t.assertTrue((device.root / "sys/class/bluetooth/hci0").exists())
    kobos(cases)


def test_adapter_present_is_switched_off():
    def cases(kobo):
        device = kobo()
        leave_fern(device)
        t.assertEqual(device.events("bluetooth"), ["bluetooth 0"])
        t.assertFalse((device.root / "sys/class/bluetooth/hci0").exists())
        t.assertEqual(device.crash_log, ["Libra Colour: Bluetooth off for Home", HOME_LOG])
    kobos(cases)


def test_adapter_that_stays_is_waited_for_at_most_3_s():
    def cases(kobo):
        for driver in ("stays", "fails"):
            device = kobo()
            leave_fern(device, driver=driver)
            t.assertTrue((device.root / "sys/class/bluetooth/hci0").exists())
            t.assertEqual(device.events("usleep"), ["usleep 250000"] * 12, driver)
            t.assertEqual(device.crash_log,
                          ["Libra Colour: Bluetooth still registered after 3 s; Home starts anyway", HOME_LOG], driver)
    kobos(cases)


def test_stuck_write_never_holds_up_home():
    def cases(kobo):
        device = kobo()
        leave_fern(device, driver="hangs")  # Kobo Home has started while the write still hangs
        t.assertTrue(device.write_still_runs, "the write of this case hangs")
        t.assertEqual(device.events("usleep"), ["usleep 250000"] * 12)
        t.assertIn("still registered after 3 s", device.crash_log[0])
    kobos(cases)


def test_handoff_ships():
    names = [entry[0] for entry in core.release().CORE_PATCHES]
    handoff = names.index("patches/koreader-v2026.07.1-monza-bt-handoff.patch")
    t.assertGreater(handoff, names.index("patches/koreader-v2026.07.1-wifi-radio-fault.patch"))
    t.assertGreater(handoff, names.index("patches/koreader-v2026.07.1-monza-exit.patch"))


if __name__ == "__main__":
    status = run_tests(globals(), workers=4)
    _folder.cleanup()
    sys.exit(status)
