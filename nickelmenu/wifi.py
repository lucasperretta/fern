"""Give Nickel's silent Wi-Fi connection time to finish before launching KOReader.

With --keep-off, exit 0 when the launcher should leave Nickel's Wi-Fi alone instead:
the user turned Wi-Fi off in Fern, or the radio needs a restart.
"""
import errno
import fcntl
import ipaddress
import os
from pathlib import Path
import re
import socket
import stat
import struct
import subprocess
import sys
import time


VERSION = Path("/mnt/onboard/.kobo/version")
POLL_INTERVAL = 0.25
ADDRESS_GRACE = 4
TRACE = Path("/mnt/onboard/.adds/kobo-launch/wifi-launch.trace")
UPTIME = Path("/proc/uptime")
CONTROL_DIR = Path("/var/run/wpa_supplicant")
# Fern saves fern_wifi_user_off = true only when the user turns Wi-Fi off, and removes
# it when they turn it on. Failures and background work never change it (unlike
# wifi_was_on, which KOReader also clears after a failed connection).
SETTINGS = Path("/mnt/onboard/.adds/koreader/settings.reader.lua")
WIFI_KEPT_OFF = re.compile(rb'^[ \t]*\["fern_wifi_user_off"\] = true,[ \t]*$', re.M)
# Written by Fern's wmt-wifi-power.sh when the MediaTek radio stops taking power changes.
# It is on tmpfs, so a restart, the only known recovery, clears it.
RADIO_FAULT = Path("/tmp/fern-wifi-radio-fault")
OFF_FAILED = Path("/tmp/fern-wifi-off-failed")
WPA_STATES = frozenset({
    b"DISCONNECTED", b"INACTIVE", b"INTERFACE_DISABLED", b"SCANNING",
    b"AUTHENTICATING", b"ASSOCIATING", b"ASSOCIATED", b"4WAY_HANDSHAKE",
    b"GROUP_HANDSHAKE", b"COMPLETED",
})


def trace_uptime():
    # Same clock and text as the shell and reader rows: the first /proc/uptime field.
    try:
        uptime = UPTIME.read_bytes().split()[0]
    except (OSError, IndexError):
        return "unknown"
    if uptime.strip(b"0123456789."):
        return "unknown"
    return uptime.decode("ascii")


def trace_probe(interface, stage, status=None):
    if os.environ.get("KOBO_APPS_WIFI_TRACE") != "1" or interface != "wlan0":
        return
    uptime = trace_uptime()
    try:
        operstate = Path("/sys/class/net", interface, "operstate").read_bytes().strip()
    except OSError:
        operstate = b"unavailable"
    if operstate not in (b"up", b"down", b"dormant", b"unknown", b"lowerlayerdown", b"unavailable"):
        operstate = b"other"
    try:
        interface_present = int(Path("/sys/class/net", interface).is_dir())
        module_present = int(Path("/sys/module/wlan_drv_gen4m").is_dir())
        adapter_present = int(Path("/sys/class/bluetooth/hci0").is_dir())
    except OSError:
        interface_present = module_present = adapter_present = "unknown"
    try:
        control = stat.S_ISSOCK((CONTROL_DIR / interface).stat().st_mode)
    except OSError:
        control = False
    try:
        ipv4 = "present" if interface_ipv4(interface) is not None else "absent"
    except OSError:
        ipv4 = "unknown"
    state = b"not_sampled"
    reported_ip = "unknown"
    if status is not None:
        state = status.get(b"wpa_state", b"no_status")
        state = state if state in WPA_STATES or state == b"no_status" else b"other"
        reported_ip = "present" if status.get(b"ip_address") else "absent"
    try:
        with TRACE.open("a", encoding="ascii") as trace:
            trace.write(
                f"{uptime} {stage} iface={interface_present} module={module_present} hci={adapter_present} "
                f"socket={int(control)} "
                f"operstate={operstate.decode('ascii')} ipv4={ipv4} "
                f"wpa={state.decode('ascii')} reported_ip={reported_ip}\n"
            )
    except OSError:
        pass


def read_status(interface, timeout):
    try:
        result = subprocess.run(
            ["wpa_cli", "-p", str(CONTROL_DIR), "-i", interface, "status"],
            capture_output=True, timeout=timeout,
        )
    except subprocess.TimeoutExpired:
        return {}
    if result.returncode != 0:
        return {}
    return dict(line.split(b"=", 1) for line in result.stdout.split(b"\n") if b"=" in line)


def association(status):
    if (status.get(b"wpa_state") == b"COMPLETED" and status.get(b"bssid")
            and b"id" in status and b"ssid" in status):
        return status[b"bssid"], status[b"id"], status[b"ssid"]


def supported_grace(interface):
    if interface != "wlan0":
        return False
    version = VERSION.read_text(encoding="ascii").strip().split(",")
    return len(version) == 6 and version[2] == "6.0.279225" and version[5].endswith("390")


def interface_ipv4(interface):
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        try:
            request = struct.pack("16s24x", interface.encode("ascii"))
            reply = fcntl.ioctl(sock, 0x8915, request)  # Linux SIOCGIFADDR
        except OSError as error:
            if error.errno == errno.EADDRNOTAVAIL:
                return None
            raise
    return ipaddress.IPv4Address(reply[20:24])


def has_on_link_route(interface, address):
    if address.is_unspecified or address.is_loopback or address.is_link_local or address.is_multicast:
        return False
    if Path("/sys/class/net", interface, "operstate").read_text().strip() != "up":
        return False
    native_address = struct.unpack("=I", address.packed)[0]
    for line in Path("/proc/net/route").read_text().splitlines()[1:]:
        name, destination, _, flags, _, _, _, mask, *_ = line.split()
        if name == interface and int(flags, 16) & 3 == 1 and int(mask, 16):
            if native_address & int(mask, 16) == int(destination, 16):
                return True
    return False


def wait_for_native_address(interface, previous, deadline):
    ap = association(previous)
    if not ap or previous.get(b"ip_address") or interface_ipv4(interface) is not None:
        return False

    while (remaining := deadline - time.monotonic()) > 0:
        status = read_status(interface, min(0.5, remaining))
        if association(status) != ap:
            return False
        address = interface_ipv4(interface)
        if (address is not None and status.get(b"ip_address") == str(address).encode("ascii")
                and has_on_link_route(interface, address)):
            # Recheck the association after reading the kernel address and route.
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                return False
            confirmed = read_status(interface, min(0.5, remaining))
            return (time.monotonic() <= deadline and association(confirmed) == ap
                    and confirmed.get(b"ip_address") == status[b"ip_address"]
                    and interface_ipv4(interface) == address)
        time.sleep(min(POLL_INTERVAL, max(0, deadline - time.monotonic())))
    return False


def kept_off():
    try:
        return WIFI_KEPT_OFF.search(SETTINGS.read_bytes()) is not None
    except OSError:
        return False


def radio_fault(interface):
    try:
        return RADIO_FAULT.exists() and not Path("/sys/class/net", interface).is_dir()
    except OSError:
        return False


def wait_for_wifi(interface, timeout=8):
    if kept_off():
        trace_probe(interface, "native_kept_off")
        return True
    if radio_fault(interface):
        # Nickel can't bring it up either; don't hold the launch for it.
        trace_probe(interface, "native_radio_fault")
        return False
    trace_probe(interface, "native_probe_start")
    deadline = time.monotonic() + timeout
    status = {}
    final_probe_reserved = False
    control_socket = CONTROL_DIR / interface
    try:
        while (remaining := deadline - time.monotonic()) > 0:
            # Nickel can still be starting the radio. Until the socket appears,
            # wpa_cli cannot report status, but the connection window stays open.
            socket_present = control_socket.is_socket()
            status = (read_status(interface, min(0.5, remaining))
                      if socket_present else {})
            if status.get(b"wpa_state") == b"COMPLETED" and status.get(b"ip_address"):
                trace_probe(interface, "native_ready", status)
                for marker in (RADIO_FAULT, OFF_FAILED):  # the radio works after all
                    try:
                        marker.unlink()
                    except OSError:
                        pass
                return True
            remaining = max(0, deadline - time.monotonic())
            delay = min(POLL_INTERVAL, remaining)
            if not socket_present and not final_probe_reserved and remaining <= POLL_INTERVAL:
                # Leave time for a last status request if Nickel creates the
                # control socket between the regular poll and the deadline.
                delay = max(0, remaining - 0.1)
                final_probe_reserved = True
            time.sleep(delay)

        trace_probe(interface, "native_probe_timeout", status)
        if association(status) and supported_grace(interface):
            ready = wait_for_native_address(interface, status, deadline + ADDRESS_GRACE)
            trace_probe(interface, "native_grace_ready" if ready else "native_grace_failed")
            return ready
    except (OSError, ValueError):
        trace_probe(interface, "native_probe_error")
        return False
    return False


if __name__ == "__main__":
    INTERFACE = os.environ.get("INTERFACE") or "wlan0"
    if sys.argv[1:] == ["--keep-off"]:
        # Only the user's explicit Off skips Nickel's enable. A recorded radio
        # fault still lets Nickel try (its success clears the marker); the
        # wait below is what a fault skips.
        raise SystemExit(0 if kept_off() else 1)
    raise SystemExit(0 if wait_for_wifi(INTERFACE) else 1)
