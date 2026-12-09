"""Finish powering the Libra Colour radio while Nickel still owns the screen."""
import os
from pathlib import Path
import signal
import stat
import subprocess
import time

VERSION = Path("/mnt/onboard/.kobo/version")
RADIO = Path("/dev/wmtBluetooth")
HCI = Path("/sys/class/bluetooth/hci0")
PROPS = "org.freedesktop.DBus.Properties."
ADAPTER = "string:org.bluez.Adapter1"


def property_request(method, *args):
    return subprocess.run(
        ["/usr/bin/dbus-send", "--system", "--print-reply", "--reply-timeout=400",
         "--dest=org.bluez", "/org/bluez/hci0", PROPS + method,
         ADAPTER, "string:Powered", *args],
        capture_output=True, text=True, timeout=1,
    )


def power_radio():
    version = VERSION.read_text().strip().split(",")
    if len(version) != 6 or version[2] != "6.0.279225" or not version[5].endswith("390"):
        return True  # Keep the original launcher path on other firmware.
    if not RADIO.is_char_device():
        return False

    # Give the asynchronous Nickel Settings action time to register the controller.
    if not HCI.is_dir():
        time.sleep(0.35)
    if not HCI.is_dir():
        fd = os.open(RADIO, os.O_WRONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
        try:
            device = os.fstat(fd)
            if not stat.S_ISCHR(device.st_mode) or device.st_rdev != os.makedev(156, 0):
                return False
            if os.write(fd, b"1") != 1:
                return False
        finally:
            os.close(fd)

    # Use the firmware's service policy and regular system daemon.
    if subprocess.run(["pidof", "bluetoothd"], stdout=subprocess.DEVNULL).returncode:
        subprocess.run(["/etc/init.d/bluetooth", "start"], cwd="/", stdin=subprocess.DEVNULL,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=2)

    requested = False
    for _ in range(10):
        if HCI.is_dir():
            result = property_request("Get")
            if result.returncode == 0:
                state = result.stdout.split()
                if state[-2:] == ["boolean", "true"]:
                    return True
                if state[-2:] == ["boolean", "false"] and not requested:
                    requested = True
                    property_request("Set", "variant:boolean:true")
        time.sleep(0.35)
    return False


if __name__ == "__main__":
    # This helper runs as a separate process; NickelMenu's shell launches KOReader
    # after it returns, including an unavailable bus, missing helper, or hard timeout.
    signal.signal(signal.SIGALRM, signal.SIG_DFL)
    signal.alarm(8)
    try:
        ready = power_radio()
    except (OSError, subprocess.TimeoutExpired):
        ready = False
    raise SystemExit(0 if ready else 1)
