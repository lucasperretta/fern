"""Fern's own copies of KOReader's start scripts, for the Python tests of this folder. Not a test.

build(folder, *names)  copies the named stock files (koreader.sh, nickel.sh, enable-wifi.sh, ...) into folder
                       and applies the core source patches to them as release/build-release.py does: its list,
                       its order. A patch that does not apply is an error. Files a patch makes are named too
                       (wmt-wifi-power.sh). Returns {name: text}.
load(name, file)       a Python file of the repo as a module of its own
release()              the release builder: which files Fern changes, and with which patches
redirect(text, {...})  replaces each device path; one that is not in the text is an error
sandbox(text, root)    puts every device path of a script below root, a copy of the Kobo's folders
no_device_paths(text)  an error when a line that runs still names /dev, /sys, /proc, /tmp, /mnt or /var/run
shells()               the shells to run a script under: the Kobo has BusyBox ash, and dash is closest to it. One
                       that this computer lacks is named as a skip; without any it is an error
"""
import functools
import importlib.util
import os
import re
import shutil
import subprocess
from pathlib import Path

REPO = Path(__file__).resolve().parents[3]
SHELLS = ("/bin/sh", "/bin/dash")


@functools.lru_cache(None)
def shells():
    there = [shell for shell in SHELLS if os.access(shell, os.X_OK)]
    if not there:
        raise RuntimeError("none of the shells to run the scripts under is here: " + ", ".join(SHELLS))
    for shell in SHELLS:
        if shell not in there:
            print(f"SKIP the cases under {shell}: this computer has no such shell", flush=True)
    return there


def load(name, file):
    spec = importlib.util.spec_from_file_location(name, REPO / file)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


@functools.lru_cache(None)
def release():
    """The release builder: which files Fern changes, and with which patches."""
    return load("build_release", "release/build-release.py")


def stock():
    tree = os.environ.get("KOREADER_STOCK", "")
    if not (Path(tree) / "koreader.sh").is_file():
        raise RuntimeError("no stock KOReader: run tests/setup-host.sh once, or set KOREADER_STOCK")
    return Path(tree)


def build(folder, *names):
    folder = Path(folder)
    root = folder / release().KOREADER
    root.mkdir(parents=True)
    for name in names:
        if name not in release().CORE_NEW:
            assert name in release().CORE_STOCK, f"{name} is not a file Fern changes"
            (root / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(stock() / name, root / name)
    for patch, directory in release().CORE_PATCHES:
        # Only the sections for these files: a patch for others starts no process.
        text = (REPO / patch).read_text()
        wanted = [section for section in re.split(r"(?m)^(?=--- (?:a/|/dev/null).*\n\+\+\+ b/)", text)
                  if any(f"\n+++ b/{prefix}{name}\n" in section for name in names
                         for prefix in ["" if directory else release().KOREADER + "/"])]
        if not wanted:
            continue
        done = subprocess.run(["patch", "-p1", "-N", "-s"], cwd=folder / directory, input="".join(wanted),
                              capture_output=True, text=True)
        if done.returncode:
            raise AssertionError(f"{patch} did not apply: {done.stdout}{done.stderr}")
    return {name: (root / name).read_text() for name in names}


def redirect(text, places):
    for path, host in places.items():
        assert path in text, f"{path} is not in the script; update the test"
        text = text.replace(path, str(host))
    return text


# At the start of a word, of a quoted text or of a pattern to take off.
DEVICE_PATH = re.compile(r"(?<![\w.}$)%])/(?!dev/null)(dev|sys|proc|tmp|mnt|run|etc|usr|var|drivers|sbin|home/root|bin/kobo)"
                         r"(?=[/\"\s;)_]|$)", re.M)


def sandbox(text, root):
    text = DEVICE_PATH.sub(lambda path: str(root) + path[0], text)
    no_device_paths(text, root)
    return text


def no_device_paths(text, *allowed):
    """allowed: this test's own folder, which may be under /tmp itself, and paths that are only words."""
    code = "\n".join(line for line in text.splitlines() if not line.lstrip().startswith("#"))
    for path in ("/dev/null", *map(str, allowed)):
        code = re.sub(re.escape(path) + r"[\w./*-]*", "<replaced>", code)
    for path in ("/dev/", "/sys/", "/proc/", "/tmp/", "/mnt/", "/var/run", "/run/"):
        assert path not in code, f"{path} is not replaced: " + next(l for l in code.splitlines() if path in l)
