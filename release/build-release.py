#!/usr/bin/env python3
"""Build Fern-<version>-libra-colour.zip from a public Fern tree.

Usage:
    python3 -B release/build-release.py --tree PUBLIC_TREE --version 0.1.0 --out DIST \\
        [--koreader-stock DIR] [--storytellersync-src DIR] \\
        [--nickelmenu-package Kobo.tgz] [--cre-module libkoreader-cre.so] \\
        [--require-complete]

PUBLIC_TREE is the output of release/export-public.py (or a checkout of the
public repository). The ZIP root mirrors the Kobo's USB volume:

    .adds/koreader/...   patches, icons, assets, settings, plugin files, patched core files
    .adds/kobo-launch/   Wi-Fi and Bluetooth launch helpers
    .adds/nm/            NickelMenu entry, Fern tab config and icons
    .kobo/Kobo.tgz       the Fern NickelMenu build (installed by the Kobo on restart)
    INSTALL.txt  SHA256SUMS  LICENSE  NOTICE

Four components need an input that is not in the tree. Each is skipped, with a
loud note, when its input is not given, and the ZIP is then named "-incomplete":

    core             --koreader-stock      pinned stock KOReader v2026.07.1 (kobov5) tree
    storytellersync  --storytellersync-src pinned Storyteller Sync plugin source (commit ef852ec)
    nickelmenu       --nickelmenu-package  Kobo.tgz built from forks/NickelMenu
    renderer         --cre-module          libkoreader-cre.so built from forks/crengine

The audiobook fork's btmanager.lua is never shipped. The package carries the
pinned build instead: the fork file plus the five btmanager patches, accepted only
when it reproduces the recorded SHA-256.

Standard library only; needs the `patch` command. Writes only under --out and a
temporary directory it removes.
"""
import argparse
import hashlib
import io
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import zipfile
from pathlib import Path

KOREADER_VERSION = "v2026.07.1"
AUDIOBOOK_BASE = "v0.6.20"
STORYTELLERSYNC_COMMIT = "ef852ec05e04b62569a83805ba7f54a7a9246d90"
DEVICE = "Kobo Libra Colour"
FIRMWARE = "6.0.279225"
ZIP_DATE = (2026, 1, 1, 0, 0, 0)

KOREADER = ".adds/koreader"
PLUGIN = f"{KOREADER}/plugins/audiobook.koplugin"
SYNC_PLUGIN = f"{KOREADER}/plugins/storytellersync.koplugin"

# The btmanager.lua that ships: fork file + these patches, in order, pinned by hash.
BTMANAGER_PATCHES = ["patches/audiobook-v0.6.20-manual-route-diagnostic.patch",
                     "patches/audiobook-v0.6.20-monza-pulse-query.patch",
                     "patches/audiobook-v0.6.20-airpods-in-use.patch",
                     "patches/audiobook-v0.6.20-wake-write.patch",
                     "patches/audiobook-v0.6.20-on-after-off.patch",
                     "patches/audiobook-v0.6.20-late-power-reply.patch"]
BTMANAGER_SHA256 = "d429324ee6d630b274640e900324e177e553633db0c64407f5b84906638d66d3"

# Optional developer tools that stay out of the package (see docs/development.md).
PATCHES_NOT_SHIPPED = {"2-local-ssh.lua", "2-test-mode.lua", "9-test-mode-apply.lua"}
# Shipped only together with the renderer module.
RENDERER_LOADER = "1-storyteller-pagination.lua"
RENDERER_LAYOUT = "2-fern-cue-layout.lua"
RENDERER_SHA256 = "a81540131fca401bc39c5cc04d9d2ee214e1da30e5eb1a2e46020309b03613cc"
# Kobo.tgz records its build time, so only the library inside it is pinned.
NICKELMENU_MEMBER = "imageformats/libnm.so"
NICKELMENU_LIB_SHA256 = "24dda9f28219c5921c5407a84cde637f7a0b28fe575376cb1febcc7d0ddcc5ce"

# Stock KOReader v2026.07.1 (kobov5) files the core patches modify, with their hashes.
CORE_STOCK = {
    "frontend/apps/reader/modules/readerannotation.lua": "bc33dc66bc63b92ecf9537fdd0f1b3dc41d50f30c945e2fd0dddc357bbf4d1f9",
    "frontend/apps/reader/modules/readerbookmark.lua": "755c3f91901f370c44c21546784ddc1c8efb043e9ce7aa4a6a95b82c898d91ec",
    "frontend/apps/reader/modules/readerhighlight.lua": "a2e45bcaf245db2e6c001801223d9d3f36d9dd7deb3597b124a9602361968554",
    "frontend/apps/filemanager/filemanager.lua": "24c4deeba26888b820b064769607168732384a99d7e88b740bb136c68ac09f65",
    "frontend/apps/reader/modules/readerview.lua": "73906107233da0e2e39bd2a56a99abd113e524e2e415b598b03583617fe172e1",
    "plugins/readtimer.koplugin/main.lua": "10c617eba473550d4ce03b2125ed12141cda8cf43253e72a5063d8ad6d04f5a5",
    "koreader.sh": "bb33c29c88ed982f2b7a8620ad0d3dbb42973693319be2b1961c70decde7c3b8",
    "nickel.sh": "08afdc4674714739a56a4ef9f36d92dd56ba7abdd32cf136f8b5bb791edd91df",
    "enable-wifi.sh": "ab70f30a7336da9190f08b3a35bb64b20b446c8703236539771a708db64afade",
    "disable-wifi.sh": "abea74247310e07551fa658134664ecb13b3e85cdeea969972867983c88e1761",
    "obtain-ip.sh": "cabdec6cef96005bf7cfb0ade80052458cc1f2eb1338d5cc0f134938988bc769",
    "frontend/device/kobo/device.lua": "f01982632fd34a8c1152808b99510ec70709075c8477f7b29d861690cf02330b",
    "frontend/device/generic/device.lua": "39e2b2c01242b8f6decc58cf6ad564f56e6ea30a9489e0f09555f29303b4bccf",
    "frontend/ui/network/manager.lua": "ed117774ba8f32cc044273ab4a20c84257bc92e9137d723c53facc70080b80ef",
    "frontend/ui/network/networklistener.lua": "26d5d4dc891048725fcdf8100d2023bae8d6676d13a3ffff89a7fbf1566283ea",
    "frontend/ui/network/wpa_supplicant.lua": "56c2a948e9012e0ff704a61d811dbc01237e976e1ecd194d3594d1eb50f68f12",
    "frontend/ui/widget/networksetting.lua": "25e5bc1d54649d416ee3a20568d6c7fae602f375c6b56c49e431caf7f0a7610c",
    "frontend/ui/uimanager.lua": "acf8d2e18dad832e17c6f5f677b2a89b3215b11150a79d8f86741f589855c286",
}
CORE_NEW = ["frontend/ui/network/koboquietwifi.lua", "wmt-wifi-power.sh"]
# (patch, directory it applies in), in install order.
CORE_PATCHES = [
    ("patches/koreader-v2026.07.1-fern-brand.patch", KOREADER),
    ("patches/koreader-v2026.07.1-monza-entry.patch", KOREADER),
    ("patches/koreader-v2026.07.1-monza-exit.patch", KOREADER),
    ("patches/koreader-v2026.07.1-monza-manual-wifi.patch", KOREADER),
    ("patches/koreader-v2026.07.1-daytime-narration.patch", ""),
    ("patches/koreader-v2026.07.1-wifi-launch-trace.patch", ""),
    ("patches/koreader-v2026.07.1-quiet-wake.patch", ""),
    ("patches/koreader-v2026.07.1-wifi-radio-fault.patch", ""),
    ("patches/koreader-v2026.07.1-wifi-auto-restart.patch", ""),
    ("patches/koreader-v2026.07.1-radio-log-autosave.patch", ""),
    ("patches/koreader-v2026.07.1-wifi-fixes.patch", ""),
    ("patches/koreader-v2026.07.1-wifi-address-renewal.patch", ""),
    ("patches/koreader-v2026.07.1-monza-bt-handoff.patch", ""),
    ("patches/koreader-v2026.07.1-reading-timer.patch", KOREADER),
    ("patches/koreader-v2026.07.1-home-rotation.patch", KOREADER),
    ("patches/koreader-v2026.07.1-radio-recovery.patch", KOREADER),
    ("patches/koreader-v2026.07.1-extend-highlight.patch", KOREADER),
]

# Storyteller Sync 1.2.0 at the pinned commit.
SYNC_STOCK = {
    "CacheManager.lua": "ee64ec25091b47fd1b3016e0aee75ce99ea0407f62b7ff26d9b98e22fb939508",
    "LocatorHelper.lua": "1601215954f9fcf04ce0f0dde579d5d622226669353667ad9e79f83a2fe8ba08",
    "StorytellerApi.lua": "ecf1d13615dd3ecb3d10b1a74a488044e8147116e5b53c247688db2eb7f1f22f",
    "StorytellerAuth.lua": "6795d231bbc43686d9b449ca6ba127001cfaa5cf8f7aa3830778c35c33b54e1e",
    "StorytellerBookLink.lua": "5e7287aac6090798cd03a3ab07271e7142fe57d8a5d81fd8d3be630872930628",
    "StorytellerQueue.lua": "b79649399430bb965f2f6afe3136fc3d95e6dee88743fdd82ca03be9ebb540fc",
    "StorytellerSyncEngine.lua": "537f26a47aac7e8f3f2fa36eb8278c9700a904f7497b63f770adc7d56cc3c367",
    "_meta.lua": "7fc7fb8b8418c60ab7a667815408b5904a7b7e92d67075afd2107ee2b55bdd40",
    "main.lua": "6a6b0bba124605de654e5bdc66675013c80f532a4ce2ba73c3cef3d3a1b70706",
    "LICENSE": "ffde95266cf41f31e368e758ec7c3b0b2f7172a4182e45f73ba7915921c1cdb6",
    "README.md": "2a5dcc983b6fc40701f96b5a094e8f17b71cd9dcf83bbe1e8ae44a7c924f9bee",
}
SYNC_PATCHES = ["patches/storyteller-book-sync.patch", "patches/storyteller-keep-kobo-responsive-v2.patch",
                "patches/storyteller-suspend-sync.patch", "patches/storyteller-session-fixes.patch",
                "patches/storyteller-auto-sync-default.patch", "patches/storyteller-sign-in-landscape.patch",
                "patches/storyteller-home-sync.patch", "patches/storyteller-continuous-sync.patch"]

# Nothing matching these may be in the package, wherever it came from.
NEVER_SHIP = [
    r"(^|/)\.git(/|$)", r"(^|/)\.DS_Store$", r"(^|/)\._", r"(^|/)private(/|$)",
    r"settings\.reader\.lua", r"(^|/)opds\.lua$", r"authorized_keys", r"hostkey", r"(^|/)dropbear$",
    r"\.trace$", r"\.log$", r"\.sdr(/|$)", r"\.(epub|kepub|pdf|mp3|m4b)$", r"\.bundle$",
    r"\.(orig|rej)$", r"(^|/)tests?(/|$)", r"\.patch$",
]
FAT_BAD = re.compile(r'[?:*"<>|\x00-\x1f]')
FAT_RESERVED = re.compile(r"^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\..*)?$", re.I)


def die(message):
    print(f"build-release: {message}", file=sys.stderr)
    raise SystemExit(2)


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


def sha256_file(path):
    return sha256_bytes(Path(path).read_bytes())


class Package:
    """The staged device tree. Every file is added through add()."""

    def __init__(self, root):
        self.root = Path(root)
        self.files = {}          # device path -> component
        self.components = {}     # component -> note

    def add(self, device_path, data, component):
        if device_path in self.files:
            die(f"{device_path} is shipped twice ({self.files[device_path]} and {component})")
        target = self.root / device_path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        self.files[device_path] = component

    def add_file(self, device_path, source, component):
        self.add(device_path, Path(source).read_bytes(), component)

    def add_tree(self, device_dir, source_dir, component):
        source_dir = Path(source_dir)
        if not source_dir.is_dir():
            die(f"missing directory {source_dir}")
        count = 0
        for path in sorted(source_dir.rglob("*")):
            if path.is_file() and not path.name.startswith(".") and not path.is_symlink():
                self.add_file(f"{device_dir}/{path.relative_to(source_dir).as_posix()}", path, component)
                count += 1
        if not count:
            die(f"{source_dir} has no files to ship")


def run_patch(directory, patch_text, label):
    result = subprocess.run(["patch", "-p1", "-N", "-s"], cwd=directory, input=patch_text,
                            capture_output=True, text=True)
    leftovers = [p for p in Path(directory).rglob("*") if p.suffix in (".rej",)]
    if result.returncode or leftovers:
        die(f"{label} does not apply cleanly:\n{result.stdout}{result.stderr}")
    for backup in Path(directory).rglob("*.orig"):
        backup.unlink()


def require_file(path, what):
    path = Path(path)
    if not path.is_file():
        die(f"missing {what}: {path}")
    return path


# --------------------------------------------------------------------------- components
# The release version, for About Fern (patches/KoboAbout.lua reads it). Built
# here from --version, never kept in the tree: a development copy has none.
VERSION_FILE = "fern-version.txt"


def add_fern(package, tree, version):
    patches = tree / "patches"
    if (patches / VERSION_FILE).exists():
        die(f"patches/{VERSION_FILE} must not be in the tree; the build writes it from --version")
    package.add(f"{KOREADER}/patches/{VERSION_FILE}", f"{version}\n".encode("ascii"), "fern")
    for path in sorted(patches.glob("*.lua")):
        if path.name in PATCHES_NOT_SHIPPED or path.name in (RENDERER_LOADER, RENDERER_LAYOUT):
            continue
        package.add_file(f"{KOREADER}/patches/{path.name}", path, "fern")
    for folder in ("fern-shelf-icons", "kobo-menu-icons", "kobo-popup-icons", "storyteller-home"):
        package.add_tree(f"{KOREADER}/patches/{folder}", patches / folder, "fern")
    # Short-name copies: Home falls back to them if the FAT volume loses a long name.
    package.add_file(f"{KOREADER}/patches/STHOME/SEARCH.LUA",
                     require_file(patches / "storyteller-home/StorytellerHomeSearch.lua", "Home search module"), "fern")
    package.add_file(f"{KOREADER}/patches/STHOME/BOOKACT.LUA",
                     require_file(patches / "storyteller-home/StorytellerBookActions.lua", "Home book actions"), "fern")
    package.add_tree(f"{KOREADER}/icons/lucide-fine", tree / "icons/lucide-fine", "fern")
    package.add_tree(f"{KOREADER}/assets/home-backgrounds", tree / "assets/home-backgrounds", "fern")
    for name in ("reader_menu_order.lua", "filemanager_menu_order.lua"):
        package.add_file(f"{KOREADER}/settings/{name}", require_file(tree / "settings" / name, "menu order"), "fern")
    package.components["fern"] = "user patches, menu icons, Home modules, backgrounds, menu order, version stamp"


def add_launcher(package, tree):
    menu = tree / "nickelmenu"
    for name in ("bluetooth.py", "wifi.py"):
        package.add_file(f".adds/kobo-launch/{name}", require_file(menu / name, "launch helper"), "launcher")
    package.add_file(".adds/nm/koreader", require_file(menu / "koreader", "NickelMenu entry"), "launcher")
    package.add_file(".adds/nm/options-ui", require_file(menu / "fern-tab/options-ui", "Fern tab config"), "launcher")
    for name in (".fern.png", ".fern-active.png"):
        package.add_file(f".adds/nm/{name}", require_file(menu / "fern-tab" / name, "Fern tab icon"), "launcher")
    entry = (menu / "koreader").read_text(encoding="utf-8")
    options = (menu / "fern-tab/options-ui").read_text(encoding="utf-8")
    label = re.search(r"(?m)^menu_item:main:([^:]+):", entry)
    tap = re.search(r"(?m)^experimental:menu_main_15505_tap_item:(.+)$", options)
    if not label or not tap or label.group(1) != tap.group(1).strip():
        die("the NickelMenu entry label and tap_item differ; a tap on the Fern tab would not launch Fern")
    package.components["launcher"] = "NickelMenu entry, Fern tab config and icons, Wi-Fi/Bluetooth helpers"


def add_audiobook(package, tree, work):
    fork = tree / "forks/audiobook.koplugin"
    overlay = require_file(tree / "packaging/audiobook-overlay.txt", "audiobook overlay list")
    names = [line.strip() for line in overlay.read_text().splitlines() if line.strip() and not line.startswith("#")]
    if "main.lua" not in names:
        die("packaging/audiobook-overlay.txt looks wrong: main.lua is not in it")
    for name in names:
        if name == "btmanager.lua":
            continue  # never the fork's copy; the pinned build is added below
        package.add_file(f"{PLUGIN}/{name}", require_file(fork / name, "audiobook plugin file"), "audiobook")

    fork_bt = require_file(fork / "btmanager.lua", "fork btmanager.lua")
    # The reviewed base of the pinned build. A tree without it (a checkout with
    # fork history) uses the fork file, which the hash check below still guards.
    base_bt = tree / "packaging/btmanager-base.lua"
    if not base_bt.is_file():
        base_bt = fork_bt
    build = Path(work) / "btmanager"
    build.mkdir()
    shutil.copyfile(base_bt, build / "btmanager.lua")
    for patch in BTMANAGER_PATCHES:
        run_patch(build, require_file(tree / patch, "btmanager patch").read_text(), patch)
    built = (build / "btmanager.lua").read_bytes()
    if sha256_bytes(built) != BTMANAGER_SHA256:
        die("the pinned btmanager.lua was not reproduced "
            f"(got {sha256_bytes(built)}, want {BTMANAGER_SHA256}). Its base or its patches changed; "
            "review them and update BTMANAGER_PATCHES and BTMANAGER_SHA256. Nothing was packaged.")
    if built == fork_bt.read_bytes():
        die("refusing to ship the fork's own btmanager.lua")
    package.add(f"{PLUGIN}/btmanager.lua", built, "audiobook")
    package.components["audiobook"] = (f"Audiobook Read-Along fork files over upstream {AUDIOBOOK_BASE}, "
                                       "with the pinned btmanager.lua")
    return sha256_file(fork_bt)


def add_core(package, tree, stock, work):
    stock = Path(stock)
    revision = require_file(stock / "git-rev", "KOReader git-rev").read_text().strip()
    if revision != KOREADER_VERSION:
        die(f"--koreader-stock is {revision}, need {KOREADER_VERSION}")
    stage = Path(work) / "core"
    for name, expected in CORE_STOCK.items():
        source = require_file(stock / name, "stock KOReader file")
        if sha256_file(source) != expected:
            die(f"{name} in --koreader-stock is not the stock {KOREADER_VERSION} file")
        target = stage / KOREADER / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, target)
    for patch, directory in CORE_PATCHES:
        text = require_file(tree / patch, "core patch").read_text()
        run_patch(stage / directory, text, patch)
    for name in list(CORE_STOCK) + CORE_NEW:
        path = require_file(stage / KOREADER / name, "patched core file")
        if name in CORE_STOCK and sha256_file(path) == CORE_STOCK[name]:
            die(f"{name} is unchanged after patching")
        package.add_file(f"{KOREADER}/{name}", path, "core")
    extra = {p.relative_to(stage / KOREADER).as_posix() for p in (stage / KOREADER).rglob("*") if p.is_file()}
    unexpected = extra - set(CORE_STOCK) - set(CORE_NEW)
    if unexpected:
        die(f"core patches created unexpected files: {sorted(unexpected)}")
    package.components["core"] = (f"{len(CORE_STOCK) + len(CORE_NEW)} KOReader {KOREADER_VERSION} files with the "
                                  "launch, exit, Wi-Fi and refresh patches applied")


def add_storytellersync(package, tree, source, work):
    source = Path(source)
    stage = Path(work) / "storytellersync"
    stage.mkdir()
    for name, expected in SYNC_STOCK.items():
        path = require_file(source / name, "Storyteller Sync file")
        if sha256_file(path) != expected:
            die(f"{name} in --storytellersync-src is not from commit {STORYTELLERSYNC_COMMIT[:7]}")
        shutil.copyfile(path, stage / name)
    for patch in SYNC_PATCHES:
        run_patch(stage, require_file(tree / patch, "Storyteller Sync patch").read_text(), patch)
    for path in sorted(stage.iterdir()):
        package.add_file(f"{SYNC_PLUGIN}/{path.name}", path, "storytellersync")
    package.components["storytellersync"] = (f"Storyteller Sync 1.2.0 ({STORYTELLERSYNC_COMMIT[:7]}, MIT) with the "
                                             "sync-on-open/close, Keep Kobo and sync-on-sleep patches")


def add_nickelmenu(package, archive, expected):
    data = require_file(archive, "NickelMenu package").read_bytes()
    try:
        with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as tar:
            members = tar.getmembers()
            names = [m.name.lstrip("./") for m in members]
            if names != [NICKELMENU_MEMBER] or not members[0].isfile():
                die(f"the NickelMenu package must hold exactly {NICKELMENU_MEMBER}, found {names}")
            library = tar.extractfile(members[0]).read()
    except tarfile.TarError as error:
        die(f"the NickelMenu package is not a gzip tar archive: {error}")
    actual = sha256_bytes(library)
    if actual != expected:
        die(f"libnm.so in the NickelMenu package has hash {actual}, expected {expected}. "
            "Pass --nickelmenu-lib-sha256 for a reviewed rebuild.")
    if library[:4] != b"\x7fELF":
        die("libnm.so in the NickelMenu package is not an ELF library")
    package.add(".kobo/Kobo.tgz", data, "nickelmenu")
    package.components["nickelmenu"] = f"Fern NickelMenu build (libnm.so sha256 {actual[:12]}…)"


def add_renderer(package, tree, module, expected):
    data = require_file(module, "CREngine module").read_bytes()
    actual = sha256_bytes(data)
    if actual != expected:
        die(f"CREngine module hash is {actual}, expected {expected}. Pass --cre-sha256 for a reviewed rebuild.")
    if data[:4] != b"\x7fELF":
        die("the CREngine module is not an ELF library")
    package.add(f"{KOREADER}/patches/storyteller/libkoreader-cre.so", data, "renderer")
    package.add_file(f"{KOREADER}/patches/{RENDERER_LOADER}",
                     require_file(tree / "patches" / RENDERER_LOADER, "renderer loader"), "renderer")
    package.add_file(f"{KOREADER}/patches/{RENDERER_LAYOUT}",
                     require_file(tree / "patches" / RENDERER_LAYOUT, "narration cue layout"), "renderer")
    package.components["renderer"] = "CREngine module, loader and automatic narration cue layout"


# --------------------------------------------------------------------------- checks and output
def check_package(package, fork_btmanager_sha):
    seen = {}
    for device_path in package.files:
        for pattern in NEVER_SHIP:
            if re.search(pattern, device_path):
                die(f"{device_path} must never ship (rule {pattern})")
        if not (device_path.startswith(".adds/") or device_path == ".kobo/Kobo.tgz"):
            die(f"{device_path} is outside .adds/ and .kobo/Kobo.tgz")
        for part in device_path.split("/"):
            if not part.isascii() or FAT_BAD.search(part) or FAT_RESERVED.match(part) or part[-1] in ". " \
                    or len(part) > 255 or re.search(r"~\d", part):
                die(f"{device_path} is not a safe FAT name")
        folded = device_path.casefold()
        if folded in seen:
            die(f"{device_path} and {seen[folded]} differ only by case")
        seen[folded] = device_path
    shipped_bt = package.root / PLUGIN / "btmanager.lua"
    if shipped_bt.is_file():
        actual = sha256_file(shipped_bt)
        if actual == fork_btmanager_sha or actual != BTMANAGER_SHA256:
            die("the packaged btmanager.lua is not the pinned build")
    for path in package.root.rglob("*"):
        if path.is_file() and path.relative_to(package.root).as_posix() not in package.files:
            die(f"untracked file in the package: {path}")


ALL_COMPONENTS = ["fern", "launcher", "audiobook", "core", "storytellersync", "nickelmenu", "renderer"]
MISSING_EFFECT = {
    "core": "Wi-Fi on launch, quiet Wi-Fi restore, the clean return to Kobo Home and the launch trace need them. "
            "Without them Fern still opens, but those fixes are absent.",
    "storytellersync": "Install Storyteller Sync 1.2.0 yourself; sync on open/close, Keep Kobo and sync on sleep are absent.",
    "nickelmenu": "The Fern tab opens the NickelMenu list on tap, as stock NickelMenu does. Install NickelMenu yourself.",
    "renderer": "Narrated sentences can split across pages, as in stock KOReader.",
}


def install_text(version, package, missing, pins):
    guide = f"https://github.com/lucasperretta/fern/blob/v{version}"
    lines = [
        f"Fern {version} for the {DEVICE}",
        "=" * 44,
        "",
        f"Compatible with the {DEVICE}, firmware {FIRMWARE}.",
        "",
        "Read these before writing to the Kobo:",
        f"  Safety:        {guide}/SAFETY.md",
        f"  Install:       {guide}/docs/install.md",
        f"  Agent install: {guide}/docs/agent-install.md",
        "",
        "A fresh install needs 500 MB free and two separate downloads:",
        f"  koreader-kobov5-{KOREADER_VERSION}.zip",
        f"  Audiobook Read-Along {AUDIOBOOK_BASE} release bundle with the audio programs",
        "",
        "1. Exit the reader. Connect by USB and tap Connect. Check the device and versions",
        "   in the guide. Stop and ask if .kobo/Kobo.tgz or .adds/nm/uninstall exists.",
        "2. Back up .adds/ if present and .kobo/Kobo/Kobo eReader.conf in a new owner-only",
        "   folder on your computer. Stop if creation, file count or SHA-256 checks fail.",
        "   Check for conflicts and retired files before copying. NickelMenu may rewrite",
        "   .adds/nm/doc and .adds/.nm.initialized on restart. Save custom entries separately.",
        "3. Install stock KOReader and the plugin only if missing. Check ExcludeSyncFolders",
        "   even on updates.",
        "4. Merge .adds without replacing the folder. Stop on any error.",
        "   Check .adds against SHA256SUMS. Continue only if every file matches.",
        "5. Copy .kobo/Kobo.tgz last. Check its SHA-256 against SHA256SUMS on readback.",
        "   On failure stay connected and undo only that write. Otherwise continue.",
        "6. Eject safely, unplug and let the Kobo restart. Tap the Fern tab on Kobo Home.",
        "",
        "To undo a partial install, return to an earlier version or remove Fern, follow:",
        f"  {guide}/docs/install.md#-rollback",
        "",
        "IN THIS PACKAGE",
    ]
    for name in ALL_COMPONENTS:
        if name in package.components:
            count = sum(1 for c in package.files.values() if c == name)
            lines.append(f"  [x] {name:16s} {count:4d} files  {package.components[name]}")
    if missing:
        lines += ["", "NOT IN THIS PACKAGE (this is an incomplete build)"]
        for name in missing:
            lines.append(f"  [ ] {name:16s} {MISSING_EFFECT[name]}")
    lines += ["", "PINS"]
    lines += [f"  {key}: {value}" for key, value in pins.items()]
    lines += [
        "",
        "Fern is a fork of KOReader (AGPL-3.0). No warranty. Not affiliated with KOReader, Kobo or Rakuten.",
        "See LICENSE and NOTICE.",
        "",
    ]
    return "\n".join(lines)


def write_zip(target, root, names):
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for name in names:
            info = zipfile.ZipInfo(name, ZIP_DATE)
            info.compress_type = zipfile.ZIP_DEFLATED
            executable = name.endswith((".sh", ".py")) or name == ".adds/nm/koreader"
            info.external_attr = ((0o755 if executable else 0o644) | 0o100000) << 16
            archive.writestr(info, (root / name).read_bytes())


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--tree", type=Path, required=True, help="public Fern tree (export output)")
    parser.add_argument("--version", required=True, help="release version, for example 0.1.0")
    parser.add_argument("--out", type=Path, required=True, help="directory for the ZIP")
    parser.add_argument("--koreader-stock", type=Path, help=f"stock KOReader {KOREADER_VERSION} kobov5 tree")
    parser.add_argument("--storytellersync-src", type=Path, help="Storyteller Sync plugin source at the pinned commit")
    parser.add_argument("--nickelmenu-package", type=Path, help="Kobo.tgz built from forks/NickelMenu")
    parser.add_argument("--nickelmenu-lib-sha256", default=NICKELMENU_LIB_SHA256,
                        help="expected hash of libnm.so inside that package")
    parser.add_argument("--cre-module", type=Path, help="libkoreader-cre.so built from forks/crengine")
    parser.add_argument("--cre-sha256", default=RENDERER_SHA256, help="expected hash of that module")
    parser.add_argument("--require-complete", action="store_true", help="fail if any component is missing")
    args = parser.parse_args()

    if not re.fullmatch(r"\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.-]+)?", args.version):
        die("--version must look like 1.2.3 or 1.2.3-rc1")
    tree = args.tree.resolve()
    for needed in ("LICENSE", "NOTICE", "patches/KoboMenuPanel.lua", "forks/audiobook.koplugin/main.lua",
                   "nickelmenu/koreader"):
        require_file(tree / needed, "public tree file (is --tree an export?)")
    out = args.out.resolve()
    if str(out).lower().startswith("/volumes"):
        die("refusing to write under /Volumes")
    if not shutil.which("patch"):
        die("the `patch` command is required")
    out.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory(prefix="fern-release.") as work:
        package = Package(Path(work) / "package")
        package.root.mkdir()
        add_fern(package, tree, args.version)
        add_launcher(package, tree)
        fork_bt_sha = add_audiobook(package, tree, work)
        pins = {"KOReader": f"{KOREADER_VERSION} (kobov5)", "Audiobook Read-Along base": AUDIOBOOK_BASE,
                "btmanager.lua": BTMANAGER_SHA256}
        if args.koreader_stock:
            add_core(package, tree, args.koreader_stock, work)
        if args.storytellersync_src:
            add_storytellersync(package, tree, args.storytellersync_src, work)
            pins["Storyteller Sync"] = STORYTELLERSYNC_COMMIT
        if args.nickelmenu_package:
            add_nickelmenu(package, args.nickelmenu_package, args.nickelmenu_lib_sha256)
            pins["NickelMenu libnm.so"] = args.nickelmenu_lib_sha256
        if args.cre_module:
            add_renderer(package, tree, args.cre_module, args.cre_sha256)
            pins["libkoreader-cre.so"] = args.cre_sha256
        missing = [name for name in ALL_COMPONENTS if name not in package.components]
        if missing and args.require_complete:
            die(f"--require-complete: missing component(s): {', '.join(missing)}")
        check_package(package, fork_bt_sha)

        payload = sorted(package.files)
        sums = "".join(f"{sha256_file(package.root / name)}  {name}\n" for name in payload)
        (package.root / "SHA256SUMS").write_text(sums)
        (package.root / "INSTALL.txt").write_text(install_text(args.version, package, missing, pins))
        shutil.copyfile(tree / "LICENSE", package.root / "LICENSE")
        shutil.copyfile(tree / "NOTICE", package.root / "NOTICE")
        suffix = "-incomplete" if missing else ""
        target = out / f"Fern-{args.version}-libra-colour{suffix}.zip"
        write_zip(target, package.root, ["INSTALL.txt", "SHA256SUMS", "LICENSE", "NOTICE"] + payload)

    digest = sha256_file(target)
    Path(str(target) + ".sha256").write_text(f"{digest}  {target.name}\n")
    print(f"Built {target} ({target.stat().st_size / 1e6:.2f} MB, {len(payload)} device files)")
    print(f"SHA-256 {digest}")
    for name in ALL_COMPONENTS:
        state = "included" if name in package.components else "SKIPPED (input not given)"
        print(f"  {name:16s} {state}")
    if missing:
        print("This is an INCOMPLETE build. Pass the missing inputs, and --require-complete, for a release.")


if __name__ == "__main__":
    main()
