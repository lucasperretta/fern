# run-host:
# covers: patches/koreader-v2026.07.1-wifi-address-renewal.patch release/build-release.py
# scans: patches/koreader-v2026.07.1-*.patch
# tier: everyday
"""obtain-ip.sh --adopt: a dhcpcd of Fern's own for the connection it took over from Kobo Home.

Runs the built script under /bin/sh and /bin/dash with stand-ins for every command. Each wait is counted instead of
waited. When Fern asks for it: tests/radio/wifi-address.lua. Without --adopt the script does what stock KOReader's does.
"""
import contextlib
import os
import subprocess
import sys
import tempfile
import threading
import unittest
from pathlib import Path

sys.path[:0] = [str(Path(__file__).resolve().parents[1] / "support"), str(Path(__file__).resolve().parent / "support")]
import core  # tests/radio/support/core.py
from standins import StandIns, run_tests  # tests/support/standins.py

t = unittest.TestCase()
_folder = tempfile.TemporaryDirectory()
BUILT = core.build(Path(_folder.name) / "stage", "obtain-ip.sh")["obtain-ip.sh"]
STOCK = (core.stock() / "obtain-ip.sh").read_text()
START = "dhcpcd -d -b -E -L wlan0"
LOOK = "usleep 250000"


@contextlib.contextmanager
def process():
    """A process that runs until it is killed, and that nobody sees as a zombie."""
    child = subprocess.Popen(["/bin/sleep", "60"])
    reaper = threading.Thread(target=child.wait)
    reaper.start()
    try:
        yield child.pid
    finally:
        child.kill()
        reaper.join()


def run(shell, text, *words, home=0, own=None, same=False, installed=True, home_name="dhcpcd", own_name="dhcpcd"):
    """home: for how many looks Kobo Home's dhcpcd is still running (-1: for good). own: what the interface's pid file
    says; "live" is a process that runs. same: dhcpcd has one pid file for both, as with `manager` in dhcpcd.conf.
    home_name, own_name: which programs the two processes are. Returns (exit status, the commands in order, what the script printed)."""
    with process() as home_pid, process() as own_pid:
        tmp = Path(tempfile.mkdtemp(dir=_folder.name))
        commands, log = StandIns(tmp / "bin"), tmp / "log"
        shared_file = tmp / "pid"
        own_file = shared_file if same else tmp / "wlan0.pid"
        # One that has ended leaves no process, whatever its file says.
        rows = [f"{os.getpid()} dhcpcd-dbus"]
        if home:
            shared_file.write_text(f"{home_pid}\n")
            rows.append(f"{home_pid} {home_name}")
        if own is not None:
            own_file.write_text(f"{own_pid if own == 'live' else own}\n")
            if own == "live":
                rows.append(f"{own_pid} {own_name}")
        (tmp / "processes").write_text("\n".join(rows) + "\n")
        for pid, program in (row.split() for row in rows):  # the Mac has no /proc
            (tmp / "proc" / pid).mkdir(parents=True)
            (tmp / "proc" / pid / "comm").write_text(program + "\n")
        return _run(shell, text, words, tmp, commands, log, own_file, shared_file, home, home_pid, installed)


def _run(shell, text, words, tmp, commands, log, own_file, shared_file, home, home_pid, installed):
    if installed:
        (tmp / "dhcpcd").write_text("")
        (tmp / "dhcpcd").chmod(0o755)
    commands.add("dhcpcd", f'echo "dhcpcd $*" >>"{log}"\n'
                           f'case "$*" in "-P wlan0") echo "{own_file}";; -P) echo "{shared_file}";; esac\n')
    # As the Kobo's pkill: with -x it finds dhcpcd by the name of the program, also under its title "dhcpcd: wlan0 [ip4]".
    commands.add("pkill", f"""echo "pkill $*" >>"{log}"
exact=
for word; do case "$word" in -x) exact=1;; -*) ;; *) pattern="$word";; esac; done
while read -r pid name; do
    kill -0 "$pid" 2>/dev/null || continue
    case "$name" in "$pattern") exit 0;; *"$pattern"*) [ -n "$exact" ] || exit 0;; esac
done <"{tmp}/processes"
exit 1
""")
    commands.add("usleep", f"""echo "usleep $*" >>"{log}"
if [ "$(grep -c usleep "{log}")" -eq {home} ]; then
    kill {home_pid}
    while kill -0 {home_pid} 2>/dev/null; do sleep 0.01; done
    rm -r "{tmp}/proc/{home_pid}"
fi
""")
    commands.add("udhcpc", f'echo "udhcpc $*" >>"{log}"\n')
    StandIns(tmp).add("release-ip.sh", f'echo "release-ip.sh" >>"{log}"\n')
    text = core.redirect(text, {'for fd in /proc/"$$"/fd/*; do': "for fd in; do", '"/sbin/dhcpcd"': f'"{tmp}/dhcpcd"'})
    if "--adopt" in text:
        text = core.redirect(text, {'"/proc/${pid}/comm"': f'"{tmp}/proc/${{pid}}/comm"'})
    core.no_device_paths(text, tmp, "/dev/tty")  # only a name in that loop
    script = tmp / "obtain-ip.sh"
    script.write_text(text)
    done = subprocess.run([shell, str(script), *words], cwd=tmp, env=dict(os.environ, PATH=commands.path(), INTERFACE="wlan0"),
                          capture_output=True, text=True, timeout=25)
    t.assertEqual(done.stderr, "")
    return done.returncode, log.read_text().splitlines() if log.exists() else [], done.stdout


def adopt(shell, **state):
    status, events, out = run(shell, BUILT, "--adopt", **state)
    t.assertFalse([event for event in events if "release" in event or " -k" in event], "nothing is given back")
    return status, [event for event in events if not event.startswith("dhcpcd -P")], out


def test_without_the_word_it_is_the_stock_script():
    before, rest = BUILT.split("# Fern took over", 1)
    added, after = rest.split("\nfi\n\n", 1)
    t.assertEqual(before + after, STOCK, "one block is added, and nothing else changes")
    t.assertIn('if [ "${1}" = "--adopt" ]; then', added)
    for shell in core.shells():
        for state in ({}, {"home": -1, "own": "live"}, {"installed": False}):
            t.assertEqual(run(shell, BUILT, **state), run(shell, STOCK, **state))
        t.assertEqual(run(shell, BUILT)[1], ["release-ip.sh", "dhcpcd -d -t 30 -w wlan0"])


def test_starts_over_the_address_that_is_there():
    for shell in core.shells():
        t.assertEqual(adopt(shell), (0, [START], ""))
        # A pid file left behind says nothing: an empty one, no number, no process, one of a process that is gone.
        for own in ("", "wlan0", 0, 99999999):
            for same in (False, True):
                t.assertEqual(adopt(shell, own=own, same=same), (0, [START], ""), (own, same))


def test_a_number_that_another_program_has_now():
    for shell in core.shells():  # a pid file left behind: the process runs, and it isn't dhcpcd
        for name in ("sleep", "dhcpcd-dbus"):
            t.assertEqual(adopt(shell, own="live", own_name=name), (0, [START], ""), "in the file of the interface")
            t.assertEqual(adopt(shell, home=-1, home_name=name), (0, [START], ""), "in the shared file")


def test_waits_for_the_one_of_kobo_home():
    for shell in core.shells():
        for state in ({}, {"own": ""}, {"own": 99999999}, {"same": True}):
            status, events, out = adopt(shell, home=4, **state)
            t.assertEqual((status, events, out), (0, [LOOK] * 4 + [START], ""), state)


def test_gives_up_after_5_s():
    for shell in core.shells():
        status, events, out = adopt(shell, home=-1)
        t.assertEqual((status, events), (1, [LOOK] * 20))
        t.assertIn("still running after 5 s", out)


def test_leaves_at_once_when_the_interface_has_its_own():
    for shell in core.shells():  # after Restart Fern, or when another connection was made meanwhile
        for home in (0, -1):
            status, events, out = adopt(shell, home=home, own="live")
            t.assertEqual((status, events), (0, []))
            t.assertIn("renewed already", out)


def test_one_pid_file_for_both():
    for shell in core.shells():  # nothing tells whose it is: one that stays renews the address, and no second one starts
        status, events, out = adopt(shell, home=-1, same=True)
        t.assertEqual((status, events), (0, [LOOK] * 20))
        t.assertIn("renewed already", out)


def test_does_nothing_without_the_program():
    for shell in core.shells():
        t.assertEqual(run(shell, BUILT, "--adopt", installed=False), (0, [], ""))


def test_package_lists():
    release = core.release()
    names = [entry[0] for entry in release.CORE_PATCHES]
    t.assertEqual(names.index("patches/koreader-v2026.07.1-wifi-address-renewal.patch"),
                  names.index("patches/koreader-v2026.07.1-wifi-fixes.patch") + 1)
    t.assertEqual(release.sha256_file(core.stock() / "obtain-ip.sh"), release.CORE_STOCK["obtain-ip.sh"])


if __name__ == "__main__":
    status = run_tests(globals(), workers=4)
    _folder.cleanup()
    sys.exit(status)
