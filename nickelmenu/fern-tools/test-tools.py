# run-host:
# covers: nickelmenu/fern-tools/tools.sh nickelmenu/fern-tools/tools
# tier: everyday
"""Checks the rows of the Fern tools (tools), and their helper (tools.sh) against a throwaway fake device
tree, under two shells side by side. Nothing touches a Kobo. Run: python3 -B nickelmenu/fern-tools/test-tools.py
"""
import concurrent.futures, os, shutil, subprocess, sys, tempfile, time
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "tests/support"))
from standins import StandIns, wait_for, within  # noqa: E402  tests/support/standins.py

script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "tools.sh")
wanted = [["/bin/dash"], ["/bin/bash", "--posix"]]
shells = [s for s in wanted if os.path.exists(s[0])]
results = []  # one True or False per check
HOST_PATH = "/usr/sbin:/usr/bin:/sbin:/bin"  # where the helper finds the system's own commands


def without_dmesg(folder):
    """A copy of the helper that finds every command of this computer but dmesg, which some hosts have."""
    commands = os.path.join(folder, "host")
    os.mkdir(commands)
    for place in HOST_PATH.split(":"):
        for name in os.listdir(place):
            link = os.path.join(commands, name)
            if name != "dmesg" and not os.path.lexists(link):
                os.symlink(os.path.join(place, name), link)
    text = Path(script).read_text()
    if text.count("\nPATH=%s\n" % HOST_PATH) != 1:
        raise SystemExit("tools.sh sets its PATH in another way: update without_dmesg")
    copy = os.path.join(folder, "tools-without-dmesg.sh")
    Path(copy).write_text(text.replace("\nPATH=%s\n" % HOST_PATH, "\nPATH=%s\n" % commands))
    return copy


def note(name, cond, detail="", say=print):
    results.append(bool(cond))
    say("%s %s %s" % ("ok" if cond else "FAIL", name, detail))


def read_rows(text):
    """The rows of the hold list, in order: each label with its actions and arguments, chain lines included. Reads
    a line as NickelMenu's config.c does: spaces around the line and each field don't count, "#" starts a comment,
    and the argument is all that follows the action."""
    rows, inside = [], False
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        kind, rest = [part.strip() for part in line.split(":", 1)]
        if kind == "menu_item":
            place, label, rest = [part.strip() for part in rest.split(":", 2)]
            inside = place == "main"
            if inside:
                rows.append((label, []))
        elif not kind.startswith("chain_"):
            continue
        if inside:
            action, _, argument = rest.partition(":")
            rows[-1][1].append((action.strip(), argument.strip()))
    return rows


def steps(label):
    """What a tap on the row runs."""
    return [step for name, run in rows if name == label for step in run]


tools_folder = Path(script).parent
rows = read_rows((tools_folder / "tools").read_text(encoding="utf-8"))
note("rows are read as NickelMenu reads them",
     read_rows("#menu_item:main:Off:power:sleep\n \t menu_item : main : A : cmd_output : 9:x \n\tchain_success:power:reboot\n"
               "menu_item:reader:B:power:sleep\n  chain_always:skip:1\n  menu_item:main:C:skip:2\n")
     == [("A", [("cmd_output", "9:x"), ("power", "reboot")]), ("C", [("skip", "2")])])

# One tap acts: no step before the action that could ask, wait for a second tap or show a reminder.
note("one tap on Restart Kobo restarts, and nothing else runs", steps("↻ Restart Kobo") == [("power", "reboot")],
     steps("↻ Restart Kobo"))
note("one tap on Power off powers off, and nothing else runs", steps("◯ Power off") == [("power", "shutdown")],
     steps("◯ Power off"))
# The list opens under the finger that holds the Fern tab, so its last two rows are never one of these.
labels = [label for label, _ in rows]
note("neither is one of the last two rows", not {"↻ Restart Kobo", "◯ Power off"} & set(labels[-2:])
     and {"↻ Restart Kobo", "◯ Power off"} <= set(labels), labels)
note("no second set of rows beside tools", not (tools_folder / ".tools-native-actions").exists())
note("a row's chain lines are read too", len(steps("▥ Rescan library")) == 2, steps("▥ Rescan library"))
# The radio log check below holds the helper to 7 s, well inside this.
note("NickelMenu ends Save radio log after 9 s",
     [(action, argument.split(":")[0].strip()) for action, argument in steps("≈ Save radio log")] == [("cmd_output", "9000")])


def check_shell(shell):
    """Every check of the helper under one shell. Returns the lines to print."""
    lines = []

    def check(name, cond, detail=""):
        note("%s: %s" % (os.path.basename(shell[0]), name), cond, detail, lines.append)

    root = tempfile.mkdtemp(prefix="fern-tools-fake-")
    commands = StandIns(os.path.join(root, "bin"))
    board = os.path.join(root, "mnt/onboard")
    for d in ["mnt/onboard/.adds/koreader/patches", "mnt/onboard/.adds/koreader/cache/cr3cache",
              "mnt/onboard/.adds/fern-tools", "mnt/onboard/.kobo", "proc/net",
              "sys/class/power_supply/battery", "tmp", "bin"]:
        os.makedirs(os.path.join(root, d))

    def put(rel, text):
        with open(os.path.join(root, rel), "w") as f:
            f.write(text)

    def run(*args, helper=script):
        p = subprocess.run(shell + [helper] + list(args), env={"FERN_TOOLS_ROOT": root, "PATH": "/usr/bin:/bin"},
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        return p.returncode, p.stdout.strip()

    put("mnt/onboard/.adds/koreader/git-rev", "v2026.07.1\n")
    put("mnt/onboard/.kobo/version", "SERIALXXXX,4.9.77,6.0.279225,4.9.77,4.9.77,00000000-0000-0000-0000-000000000390\n")
    put("mnt/onboard/.adds/.nm.initialized", "NickelMenu fork-v1.5-fern.4-g0503555\n")
    put("sys/class/power_supply/battery/capacity", "87\n")
    put("sys/class/power_supply/battery/status", "Discharging\n")
    put("mnt/onboard/.adds/koreader/cache/cr3cache/book.cr3", "x" * 300000)
    # The host's own would flush every mounted volume, look at its processes, and hide how long
    # the helper asked to wait.
    commands.record("sync")
    commands.add("pidof", "exit 1\n")
    commands.record("sleep", 'exec /bin/sleep "$@"\n')

    code, out = run("info")
    check("info exits 0 and stays under 500 characters", code == 0 and len(out) < 500, "(%d chars)" % len(out))
    check("info shows storage in GB", " GB free of " in out)
    check("info shows battery, firmware, base and menu build",
          all(s in out for s in ["Battery: 87%, Discharging", "Firmware: 6.0.279225", "Fern base: KOReader v2026.07.1",
                                 "Menu: NickelMenu fork-v1.5-fern.4-g0503555", "Wi-Fi address: not connected", "SSH: off"]))
    check("info never prints the serial number", "SERIALXXXX" not in out)

    code, out = run("confirm", "restart")
    check("the helper has no confirmation, and leaves no file of one",
          (code, out) == (2, "Unknown tool.") and os.listdir(os.path.join(root, "tmp")) == [], out)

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

    calls = len(commands.calls("sync"))
    check("safe mode and clear cache write their changes to storage", calls == 3, "(%d calls of sync)" % calls)
    commands.add("pidof", '[ "$*" = "koreader.sh reader.lua" ]\n')
    put("mnt/onboard/.adds/koreader/cache/cr3cache/book.cr3", "x")
    check("safe mode: refused while Fern runs", run("safe-mode") == (0, "Close Fern first. Nothing changed.")
          and not os.path.exists(marker))
    check("clear cache: refused while Fern runs", run("clear-cache") == (0, "Close Fern first. Nothing changed.")
          and os.listdir(cache) == ["book.cr3"])
    commands.add("pidof", "exit 1\n")

    # Save menu log was removed: its tool name is now unknown, and a file it saved
    # earlier stays on the Kobo (the radio log cleanup below must keep it).
    code, out = run("save-log")
    check("save log: removed, reported as an unknown tool", code == 2 and out.strip() == "Unknown tool.", out)
    put("mnt/onboard/.adds/fern-tools/menu-log.txt", "Dec  9 nickelmenu: saved before the row was removed\n")

    # ---- Save radio log ---------------------------------------------------------
    tools_dir = os.path.join(board, ".adds/fern-tools")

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
        # Every path outside .adds/fern-tools, with its size and modification time. The stand-in
        # commands note their calls in bin.
        seen = {}
        ours = (tools_dir, os.path.join(root, "bin"))
        for dirpath, dirs, files in os.walk(root):
            dirs[:] = [d for d in dirs if os.path.join(dirpath, d) not in ours]
            for n in dirs + files:
                p = os.path.join(dirpath, n)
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
    commands.add("date", '[ "${1:-}" = -r ] && exec /bin/date "$@"\ncat "$FERN_TOOLS_ROOT/clock"\n')
    commands.add("dmesg", 'echo "[ 9379.420000] [WMT-FUNC][E] wmt func on WIFI fail"\n'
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
    check("radio log: scan marker is independent of power failure",
          "(/tmp/fern-wifi-radio-deaf): absent" in text)
    check("radio log: interfaces, driver module, uptime and time saved",
          all(s in text for s in ["Wi-Fi interface wlan0: absent", "Bluetooth adapter hci0: present",
                                  "wlan_drv_gen4m: loaded", "Uptime: 10084.34 s", "Saved: 2026-12-10 10:18:02 UTC"]))
    check("radio log: result line fits cmd_output", len(out) < 500, "(%d chars)" % len(out))
    check("radio log: nothing written outside .adds/fern-tools", outside_tools() == before)
    check("radio log: no work files left", sorted(os.listdir(tools_dir)) == ["menu-log.txt", first])

    os.makedirs(os.path.join(root, "sys/class/net/wlan0"))
    os.remove(os.path.join(root, "tmp/fern-wifi-radio-fault"))
    put("tmp/fern-wifi-off-failed", "")
    commands.add("logread", 'echo "Dec 10 10:05:04 kobo daemon.info wpa_supplicant[812]: wlan0: CTRL-EVENT-DISCONNECTED"\n'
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

    put("tmp/fern-wifi-radio-deaf", "")
    code, out = run("radio-log")
    text = read_log("radio-log-20261210-101900.txt")
    check("radio log: scan fault without a power fault",
          "(/tmp/fern-wifi-radio-deaf): present" in text and "(/tmp/fern-wifi-radio-fault): absent" in text
          and "radio fault" in out)
    os.remove(os.path.join(root, "tmp/fern-wifi-radio-deaf"))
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
    commands.add("dmesg", "awk 'BEGIN { s = sprintf(\"%1000s\", \"\"); gsub(/ /, \"x\", s);"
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

    commands.add("dmesg", "exit 1\n")
    put("clock", "2026-12-10 10:22:00 UTC\n")
    code, out = run("radio-log")
    text = read_log("radio-log-20261210-102200.txt")
    check("radio log: a failing kernel log reader is reported, the rest is saved",
          code == 0 and "The kernel log was not available." in out and len(section(text, "System log")) == 2000
          and section(text, "Kernel log") == [], out)
    os.remove(os.path.join(root, "bin/dmesg"))  # the link to its stand-in
    put("clock", "2026-12-10 10:22:30 UTC\n")
    code, out = run("radio-log", helper=without_dmesg(root))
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
    # The hanging readers sleep for durations no other run on this computer uses, so a leftover
    # one can be found and ended without touching anybody else's.
    hang = ["/bin/sleep %d.%d%d" % (seconds, os.getpid(), shells.index(shell)) for seconds in (410, 430)]
    commands.add("dmesg", 'echo "[ 1.000000] read before the hang"\nexec %s\n' % hang[0])
    commands.add("logread", "exec %s\n" % hang[1])
    put("clock", "2026-12-10 10:23:00 UTC\n")

    def save_with_hanging_readers():
        for old in ("bin/sleep.calls", "mnt/onboard/.adds/fern-tools/radio-log-20261210-102300.txt"):
            if os.path.exists(os.path.join(root, old)):
                os.remove(os.path.join(root, old))
        return run("radio-log")

    # cmd_output ends the helper after 9 s, so the two waits together must stay well under it.
    took, (code, out) = within(7, save_with_hanging_readers)
    text = read_log("radio-log-20261210-102300.txt")
    check("radio log: hanging readers are stopped well inside cmd_output's 9 s",
          code == 0 and took < 7 and commands.calls("sleep") == ["2", "2"]
          and "kernel log reader stopped after 2 s" in out and "system log reader stopped after 2 s" in out,
          "(%.1f s, waits %s) %s" % (took, commands.calls("sleep"), out))
    check("radio log: a reader gets its 2 s before it is stopped", took >= 3.9, "(%.1f s)" % took)
    check("radio log: what a stopped reader printed is kept", "read before the hang" in text)

    def left():
        ps = subprocess.run(["ps", "-A", "-o", "pid=,command="], stdout=subprocess.PIPE, text=True).stdout
        return [line.split(None, 1) for line in ps.splitlines() if line.split(None, 1)[1:] in ([hang[0]], [hang[1]])]

    check("radio log: no stopped reader is left running", wait_for(lambda: not left(), 60), str(left()))
    for pid, _ in left():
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
    commands.add("dmesg", 'echo "[ 1.000000] wmt"\n')
    commands.add("logread", 'echo "Dec 10 10:23:29 kobo daemon.info dhcpcd[900]: wlan0: carrier lost"\n')
    put("clock", "2026-12-10 10:23:30 UTC\n")
    code, out = run("radio-log")
    hidden = sorted(n for n in os.listdir(tools_dir) if n.startswith("."))
    check("radio log: leftover work files of ended runs are removed, nothing else",
          code == 0 and hidden == sorted(kept), str(hidden))
    for n in kept:
        os.remove(os.path.join(tools_dir, n))

    # A file in the folder's place: nobody can write below it, root included.
    os.rename(tools_dir, tools_dir + ".away")
    put("mnt/onboard/.adds/fern-tools", "")
    put("clock", "2026-12-10 10:24:00 UTC\n")
    code, out = run("radio-log")
    os.remove(tools_dir)
    os.rename(tools_dir + ".away", tools_dir)
    check("radio log: unwritable storage is reported, exit 0",
          code == 0 and out == "Could not save the radio log. Check the free storage.", out)

    code, out = run("nope")
    check("unknown tool: message, exit 2", code == 2 and out == "Unknown tool.")
    code, out = run()
    check("no argument: message, exit 2", code == 2 and out == "Unknown tool.")

    shutil.rmtree(root)
    return lines


if not shells:
    note("a shell to run the helper with", False, "neither /bin/dash nor /bin/bash is available")
for shell in wanted:
    if shell not in shells:
        print("SKIP the checks under %s: this computer has no such shell" % shell[0])
with concurrent.futures.ThreadPoolExecutor() as pool:
    for lines in pool.map(check_shell, shells):
        print("\n".join(lines))
print("%d checks, %d failures" % (len(results), results.count(False)))
sys.exit(0 if all(results) else 1)
