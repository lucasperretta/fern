"""Checks tools.sh against a throwaway fake device tree. Nothing touches a Kobo.

Run: python3 -B test-tools.py
"""
import os, shutil, subprocess, sys, tempfile

script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "tools.sh")
shells = [["/bin/dash"], ["/bin/bash", "--posix"]]
failures = 0


def check(name, cond, detail=""):
    global failures
    failures += not cond
    print("  %-4s %s %s" % ("ok" if cond else "FAIL", name, detail))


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

    code, out = run("save-log")
    check("save log: no logread, nothing saved, exit 0", code == 0 and out.startswith("The system log is not available"))
    put("bin/logread", "#!/bin/sh\necho 'Dec  9 nickelmenu: test line'\n")
    os.chmod(os.path.join(root, "bin/logread"), 0o755)
    code, out = run("save-log")
    check("save log: writes the file, exit 0", code == 0 and os.path.isfile(os.path.join(board, ".adds/fern-tools/menu-log.txt")), out)
    code, out = run("nope")
    check("unknown tool: message, exit 2", code == 2 and out == "Unknown tool.")
    code, out = run()
    check("no argument: message, exit 2", code == 2 and out == "Unknown tool.")

    shutil.rmtree(root)

print("failures:", failures)
sys.exit(1 if failures else 0)
