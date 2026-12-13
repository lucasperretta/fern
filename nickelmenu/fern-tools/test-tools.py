"""Checks tools.sh against a throwaway fake device tree. Nothing touches a Kobo.

Run: python3 -B test-tools.py
"""
import os, shutil, subprocess, sys, tempfile, time
from pathlib import Path

script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "tools.sh")
shells = [s for s in [["/bin/dash"], ["/bin/bash", "--posix"]] if os.path.exists(s[0])]
failures = 0 if shells else 1
if not shells:
    print("FAIL neither /bin/dash nor /bin/bash is available")
# The helper's PATH ends with the host's own folders. Where the host's dmesg works
# for this user, "no dmesg" can't be simulated, and that one check is skipped.
host_dmesg = shutil.which("dmesg", path="/usr/sbin:/usr/bin:/sbin:/bin")
host_dmesg_reads = bool(host_dmesg) and bool(subprocess.run(
    [host_dmesg], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout.strip())


def check(name, cond, detail=""):
    global failures
    failures += not cond
    print("  %-4s %s %s" % ("ok" if cond else "FAIL", name, detail))


def menu_actions(path, labels):
    return [tuple(field.strip() for field in line.split(":", 4)[2:])
            for line in path.read_text().splitlines()
            if line.startswith("menu_item") and line.split(":", 4)[2].strip() in labels]


tools_dir = Path(__file__).resolve().parent
check("power rows use the native confirmation action",
      menu_actions(tools_dir / ".tools-native-actions", {"↻ Restart Kobo", "◯ Power off"}) == [
          ("↻ Restart Kobo", "power_confirm", "reboot"),
          ("◯ Power off", "power_confirm", "shutdown"),
      ])


for shell in shells:
    root = tempfile.mkdtemp(prefix="fern-tools-fake-")
    board = os.path.join(root, "mnt/onboard")
    for d in ["mnt/onboard/.adds/koreader/patches", "mnt/onboard/.adds/koreader/cache/cr3cache",
              "mnt/onboard/.adds/fern-tools", "mnt/onboard/.kobo", "proc/net",
              "sys/class/power_supply/battery", "tmp", "bin", "proc/sys/kernel/random"]:
        os.makedirs(os.path.join(root, d))

    def put(rel, text):
        with open(os.path.join(root, rel), "w") as f:
            f.write(text)

    def run(*args):
        p = subprocess.run(shell + [script] + list(args), env={"FERN_TOOLS_ROOT": root, "PATH": "/usr/bin:/bin"},
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        return p.returncode, p.stdout.strip()

    put("mnt/onboard/.adds/koreader/git-rev", "v2026.07.1\n")
    put("mnt/onboard/.kobo/version", "SERIALXXXX,4.9.77,6.0.279225,4.9.77,4.9.77,00000000-0000-0000-0000-000000000390\n")
    put("mnt/onboard/.adds/.nm.initialized", "NickelMenu fork-v1.5-fern.4-g0503555\n")
    put("sys/class/power_supply/battery/capacity", "87\n")
    put("sys/class/power_supply/battery/status", "Discharging\n")
    put("mnt/onboard/.adds/koreader/cache/cr3cache/book.cr3", "x" * 300000)
    put("proc/uptime", "1000.52 900.10\n")
    put("proc/sys/kernel/random/boot_id", "boot-one\n")
    print("#### " + " ".join(shell))

    code, out = run("info")
    print("\n".join("      | " + line for line in out.splitlines()))
    check("info exits 0 and stays under 500 characters", code == 0 and len(out) < 500, "(%d chars)" % len(out))
    check("info shows storage in GB", " GB free of " in out)
    check("info shows battery, firmware, base and menu build",
          all(s in out for s in ["Battery: 87%, Discharging", "Firmware: 6.0.279225", "Fern base: KOReader v2026.07.1",
                                 "Menu: NickelMenu fork-v1.5-fern.4-g0503555", "Wi-Fi address: not connected", "SSH: off"]))
    check("info never prints the serial number", "SERIALXXXX" not in out)

    check("confirm: first tap only arms (exit 1)", run("confirm", "restart")[0] == 1)
    put("proc/uptime", "1006.00 1\n")
    check("confirm: a different action does not confirm (exit 1)", run("confirm", "poweroff")[0] == 1)
    check("confirm: second tap 6 s later confirms (exit 0)", run("confirm", "restart")[0] == 0)
    check("confirm: third tap needs a new pair (exit 1)", run("confirm", "restart")[0] == 1)
    put("proc/uptime", "1020.00 1\n")
    check("confirm: 14 s later is too late (exit 1)", run("confirm", "restart")[0] == 1)
    put("proc/uptime", "1025.00 1\n")
    check("confirm: 5 s after that confirms (exit 0)", run("confirm", "restart")[0] == 0)
    put("tmp/fern-tools-confirm-restart", "garbage 12x\n")
    check("confirm: corrupt marker never confirms (exit 1)", run("confirm", "restart")[0] == 1)
    put("tmp/fern-tools-confirm-restart", "boot:boot-one 500000\n")
    check("confirm: marker from the future never confirms (exit 1)", run("confirm", "restart")[0] == 1)
    check("confirm: unknown action is refused (exit 2)", run("confirm", "format")[0] == 2)
    check("confirm: prints nothing", run("confirm", "restart")[1] == "")
    put("proc/uptime", "1100.10 1\n")
    run("confirm", "restart")
    check("confirm: a second tap in the same second never confirms (exit 1)", run("confirm", "restart")[0] == 1)
    put("proc/uptime", "1101.20 1\n")
    check("confirm: after a too-fast pair, a tap 1.1 s later confirms (exit 0)", run("confirm", "restart")[0] == 0)
    put("proc/uptime", "1200.99 1\n")
    run("confirm", "restart")
    put("proc/uptime", "1201.01 1\n")
    check("confirm: 20 ms apart across a second boundary never confirms (exit 1)", run("confirm", "restart")[0] == 1)
    put("proc/uptime", "1201.95 1\n")
    check("confirm: 0.94 s after re-arming never confirms (exit 1)", run("confirm", "restart")[0] == 1)
    put("proc/uptime", "1300.00 1\n")
    put("tmp/fern-tools-confirm-restart", "boot:boot-one 0129500\n")
    check("confirm: a marker with a leading zero never confirms (exit 1)", run("confirm", "restart")[0] == 1)
    put("tmp/fern-tools-confirm-restart", "boot:boot-old 129700\n")
    check("confirm: a marker from an earlier boot never confirms (exit 1)", run("confirm", "restart")[0] == 1)
    put("proc/uptime", "3000000000.00 1\n")
    run("confirm", "restart")
    put("proc/uptime", "3000000003.00 1\n")
    check("confirm: works after years of uptime, past 32 bits (exit 0)", run("confirm", "restart")[0] == 0)
    put("proc/uptime", "1212.00 1\n")
    run("confirm", "restart")
    put("proc/uptime", "1222.01 1\n")
    check("confirm: 10.01 s later is too late (exit 1)", run("confirm", "restart")[0] == 1)

    marker = os.path.join(board, ".adds/koreader/patches/.patches_disabled")
    code, out = run("safe-mode")
    check("safe mode on: marker created, exit 0", code == 0 and os.path.isfile(marker) and out.startswith("Safe mode is ON"))
    check("info reports safe mode", "Fern safe mode: ON" in run("info")[1])
    code, out = run("safe-mode")
    check("safe mode off: marker removed, exit 0", code == 0 and not os.path.exists(marker) and out.startswith("Safe mode is OFF"))

    cache = os.path.join(board, ".adds/koreader/cache/cr3cache")
    code, out = run("clear-cache")
    check("clear cache: folder kept and emptied", code == 0 and os.path.isdir(cache) and not os.listdir(cache), out)
    check("clear cache: nothing else in koreader removed",
          os.path.isfile(os.path.join(board, ".adds/koreader/git-rev")) and os.path.isdir(os.path.join(board, ".adds/koreader/patches")))

    # Save menu log was removed: its tool name is now unknown, and a file it saved
    # earlier stays on the Kobo (the radio log cleanup below must keep it).
    code, out = run("save-log")
    check("save log: removed, reported as an unknown tool", code == 2 and out.strip() == "Unknown tool.", out)
    put("mnt/onboard/.adds/fern-tools/menu-log.txt", "Dec  9 nickelmenu: saved before the row was removed\n")

    # ---- Save radio log ---------------------------------------------------------
    tools_dir = os.path.join(board, ".adds/fern-tools")

    def stand_in(name, body):
        put("bin/" + name, "#!/bin/sh\n" + body)
        os.chmod(os.path.join(root, "bin", name), 0o755)

    def radio_logs():
        return sorted(n for n in os.listdir(tools_dir) if n.startswith("radio-log-"))

    def read_log(name):
        path = os.path.join(tools_dir, name)
        if not os.path.isfile(path):
            return ""
        with open(path) as f:
            return f.read()

    def section(text, title):
        # The lines of one "== title ==" section, without the heading.
        lines, inside = [], False
        for line in text.splitlines():
            if line.startswith("== ") or line == "End of radio log.":
                inside = line.startswith("== " + title)
                continue
            if inside and line:
                lines.append(line)
        return lines

    def outside_tools():
        # Every path outside .adds/fern-tools, with its size and modification time.
        seen = {}
        for dirpath, dirs, files in os.walk(root):
            dirs[:] = [d for d in dirs if os.path.join(dirpath, d) != tools_dir]
            for n in dirs + files:
                p = os.path.join(dirpath, n)
                if p == tools_dir:
                    continue
                st = os.lstat(p)
                seen[os.path.relpath(p, root)] = (st.st_size, st.st_mtime_ns)
        return seen

    for d in ["sys/class/bluetooth/hci0", "sys/class/net", "dev"]:
        os.makedirs(os.path.join(root, d), exist_ok=True)
    put("dev/wmtWifi", "")
    put("dev/wmtBluetooth", "")
    put("proc/modules", "wlan_drv_gen4m 1650688 0 - Live 0x0000000000000000\n")
    put("proc/uptime", "10084.34 1\n")
    put("tmp/fern-wifi-radio-fault", "")
    put("clock", "2026-12-10 10:18:02 UTC\n")
    stand_in("date", '[ "${1:-}" = -r ] && exec /bin/date "$@"\ncat "$FERN_TOOLS_ROOT/clock"\n')
    stand_in("dmesg", 'echo "[ 9379.420000] [WMT-FUNC][E] wmt func on WIFI fail"\n'
                      'echo "[ 9380.100000] musb-hdrc: gadget disconnected"\n')

    before = outside_tools()
    code, out = run("radio-log")
    first = "radio-log-20261210-101802.txt"
    text = read_log(first)
    check("radio log: exit 0, one file named from the clock", code == 0 and radio_logs() == [first], out)
    check("radio log: the whole kernel log, radio and other lines",
          section(text, "Kernel log") == ["[ 9379.420000] [WMT-FUNC][E] wmt func on WIFI fail",
                                          "[ 9380.100000] musb-hdrc: gadget disconnected"])
    check("radio log: no system log is reported, the kernel log is still saved",
          "The system log was not available." in out and "2 kernel lines, 0 system log lines" in out)
    check("radio log: fault marker present with its time, off-failure marker absent",
          "(/tmp/fern-wifi-radio-fault): present (since 20" in text and "(/tmp/fern-wifi-off-failed): absent" in text
          and "Fern has recorded a Wi-Fi radio fault." in out)
    check("radio log: interfaces, driver module, uptime and time saved",
          all(s in text for s in ["Wi-Fi interface wlan0: absent", "Bluetooth adapter hci0: present",
                                  "wlan_drv_gen4m: loaded", "Uptime: 10084.34 s", "Saved: 2026-12-10 10:18:02 UTC"]))
    check("radio log: result line fits cmd_output", len(out) < 500, "(%d chars)" % len(out))
    check("radio log: nothing written outside .adds/fern-tools", outside_tools() == before)
    check("radio log: no work files left", sorted(os.listdir(tools_dir)) == ["menu-log.txt", first])

    os.makedirs(os.path.join(root, "sys/class/net/wlan0"))
    os.remove(os.path.join(root, "tmp/fern-wifi-radio-fault"))
    put("tmp/fern-wifi-off-failed", "")
    stand_in("logread", 'echo "Dec 10 10:05:04 kobo daemon.info wpa_supplicant[812]: wlan0: CTRL-EVENT-DISCONNECTED"\n'
                        'echo "Dec 10 10:05:05 kobo user.info nickel: library sorted"\n'
                        'echo "Dec 10 10:05:06 kobo daemon.info dhcpcd[900]: wlan0: no IPv6 Routers available"\n'
                        'echo "Dec 10 10:05:07 kobo user.info nickel: [NickelMenu] tap item launched"\n')
    put("clock", "2026-12-10 10:19:00 UTC\n")
    code, out = run("radio-log")
    text = read_log("radio-log-20261210-101900.txt")
    check("radio log: logread radio lines only, menu and launcher lines kept",
          section(text, "System log") == ["Dec 10 10:05:04 kobo daemon.info wpa_supplicant[812]: wlan0: CTRL-EVENT-DISCONNECTED",
                                          "Dec 10 10:05:06 kobo daemon.info dhcpcd[900]: wlan0: no IPv6 Routers available",
                                          "Dec 10 10:05:07 kobo user.info nickel: [NickelMenu] tap item launched"]
          and "3 system log lines" in out and "not available" not in out, out)
    check("radio log: markers and interfaces follow the device",
          "(/tmp/fern-wifi-radio-fault): absent" in text and "(/tmp/fern-wifi-off-failed): present" in text
          and "Wi-Fi interface wlan0: present" in text and "radio fault" not in out)

    os.makedirs(os.path.join(root, "var/log"))
    put("var/log/messages.0", "Dec 10 07:56:07 kobo user.info nickel: WiFi off (older file)\n")
    put("var/log/messages", "Dec 10 10:05:04 kobo user.info nickel: WiFi on (newer file)\n"
                            "Dec 10 10:05:05 kobo user.info nickel: page turned\n")
    put("clock", "2026-12-10 10:20:00 UTC\n")
    run("radio-log")
    check("radio log: /var/log/messages and its rotated copy first, oldest first",
          section(read_log("radio-log-20261210-102000.txt"), "System log") ==
          ["Dec 10 07:56:07 kobo user.info nickel: WiFi off (older file)",
           "Dec 10 10:05:04 kobo user.info nickel: WiFi on (newer file)"])

    put("var/log/messages", "".join("Dec 10 10:00:00 kobo user.info nickel: wifi line %d\n" % i for i in range(3000)))
    stand_in("dmesg", "awk 'BEGIN { s = sprintf(\"%1000s\", \"\"); gsub(/ /, \"x\", s);"
                      " for (i = 0; i < 12000; i++) print \"[\" i \"] wmt \" s }'\n")
    put("clock", "2026-12-10 10:21:00 UTC\n")
    code, out = run("radio-log")
    text = read_log("radio-log-20261210-102100.txt")
    kernel, system = section(text, "Kernel log"), section(text, "System log")
    check("radio log: bounded to the newest 8000 kernel and 2000 system lines",
          len(kernel) == 8000 and kernel[0].startswith("[4000] ") and kernel[-1].startswith("[11999] ")
          and len(system) == 2000 and system[-1].endswith("wifi line 2999"), out)
    check("radio log: long lines cut to 512 characters, file under 5 MB",
          max([len(l) for l in text.splitlines()] or [9999]) <= 512 and len(text) < 5 * 1024 * 1024, "(%d bytes)" % len(text))

    stand_in("dmesg", "exit 1\n")
    put("clock", "2026-12-10 10:22:00 UTC\n")
    code, out = run("radio-log")
    text = read_log("radio-log-20261210-102200.txt")
    check("radio log: a failing kernel log reader is reported, the rest is saved",
          code == 0 and "The kernel log was not available." in out and len(section(text, "System log")) == 2000
          and section(text, "Kernel log") == [], out)
    os.remove(os.path.join(root, "bin/dmesg"))
    put("clock", "2026-12-10 10:22:30 UTC\n")
    code, out = run("radio-log")
    if host_dmesg_reads:
        print("  skip radio log: without dmesg (the host's own dmesg works for this user)")
    else:
        check("radio log: without dmesg it says so and still saves", code == 0 and "The kernel log was not available." in out
              and "radio-log-20261210-102230.txt" in radio_logs(), out)

    check("radio log: keeps the five newest logs", radio_logs() == [
        "radio-log-20261210-101900.txt", "radio-log-20261210-102000.txt", "radio-log-20261210-102100.txt",
        "radio-log-20261210-102200.txt", "radio-log-20261210-102230.txt"])
    put("mnt/onboard/.adds/fern-tools/radio-log-notes.txt", "mine\n")
    check("radio log: other files in the folder are never deleted",
          os.path.isfile(os.path.join(tools_dir, "menu-log.txt")) and os.path.isfile(os.path.join(tools_dir, "radio-log-notes.txt")))

    os.remove(os.path.join(root, "var/log/messages"))
    os.remove(os.path.join(root, "var/log/messages.0"))
    # Unusual durations mark the hanging readers, so a leftover one can be found.
    stand_in("dmesg", 'echo "[ 1.000000] read before the hang"\nexec sleep 41\n')
    stand_in("logread", "exec sleep 43\n")
    put("clock", "2026-12-10 10:23:00 UTC\n")
    started = time.time()
    code, out = run("radio-log")
    took = time.time() - started
    text = read_log("radio-log-20261210-102300.txt")
    check("radio log: hanging readers are stopped well inside cmd_output's 9 s",
          code == 0 and took < 7 and "kernel log reader stopped after 2 s" in out and "system log reader stopped after 2 s" in out,
          "(%.1f s) %s" % (took, out))
    check("radio log: what a stopped reader printed is kept", "read before the hang" in text)
    left = []
    for _ in range(10):  # a stopped reader may take a moment to exit
        ps = subprocess.run(["ps", "-A", "-o", "pid=,command="], stdout=subprocess.PIPE, text=True).stdout
        left = [l.split(None, 1) for l in ps.splitlines() if l.split(None, 1)[1:] in (["sleep 41"], ["sleep 43"])]
        if not left:
            break
        time.sleep(0.1)
    check("radio log: no stopped reader is left running", not left, str([c for _, c in left]))
    for pid, _ in left:
        os.kill(int(pid), 15)
    check("radio log: other files in the folder survive the cleanup",
          os.path.isfile(os.path.join(tools_dir, "radio-log-notes.txt")) and len(radio_logs()) == 6)

    # A run killed at cmd_output's limit leaves hidden work files. The next run removes
    # those of ended runs, keeps a running one's, and never touches other files.
    os.makedirs(os.path.join(root, "proc/4242"))
    stale = [".radio-log-99999", ".radio-log-99999.kernel", ".radio-log-99999.system"]
    kept = [".radio-log-4242.kernel", ".radio-log-notes", ".radio-log-99999.bak"]
    for n in stale + kept:
        put("mnt/onboard/.adds/fern-tools/" + n, "x\n")
    stand_in("dmesg", 'echo "[ 1.000000] wmt"\n')
    stand_in("logread", 'echo "Dec 10 10:23:29 kobo daemon.info dhcpcd[900]: wlan0: carrier lost"\n')
    put("clock", "2026-12-10 10:23:30 UTC\n")
    code, out = run("radio-log")
    hidden = sorted(n for n in os.listdir(tools_dir) if n.startswith("."))
    check("radio log: leftover work files of ended runs are removed, nothing else",
          code == 0 and hidden == sorted(kept), str(hidden))
    for n in kept:
        os.remove(os.path.join(tools_dir, n))

    os.chmod(tools_dir, 0o555)
    put("clock", "2026-12-10 10:24:00 UTC\n")
    code, out = run("radio-log")
    os.chmod(tools_dir, 0o755)
    if os.geteuid() == 0:  # root writes through the read-only mode
        print("  skip radio log: unwritable storage (running as root)")
    else:
        check("radio log: unwritable storage is reported, exit 0",
              code == 0 and out == "Could not save the radio log. Check the free storage.", out)

    code, out = run("nope")
    check("unknown tool: message, exit 2", code == 2 and out == "Unknown tool.")
    code, out = run()
    check("no argument: message, exit 2", code == 2 and out == "Unknown tool.")

    shutil.rmtree(root)

print("failures:", failures)
sys.exit(1 if failures else 0)
