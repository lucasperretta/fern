"""Install one reviewed, manifest-driven USB batch on the Kobo, with exact rollback.

Actions:
  dry-run   MANIFEST --volume V     Preflight only. Writes nothing anywhere.
  install   MANIFEST --volume V     Preflight, save exact preimages to private/<batch>/,
                                    transfer once, read back, write receipts.
  verify    BATCH_DIR --volume V    Read-only recheck of an installed batch against its
                                    plan, for use after eject and reconnect.
  verify-restored BATCH_DIR --volume V
                                    Read-only check that the device matches the state
                                    saved before install (after a rollback).
  rollback  BATCH_DIR --volume V    Restore saved preimages, delete created paths and
                                    directories, read back, write a receipt. Every live
                                    file it overwrites or deletes is saved first under
                                    BATCH_DIR/displaced-*/.
  rehearse  MANIFEST --from-volume V
                                    Clone the touched part of V into a temporary fake
                                    volume and run install -> readback -> rollback ->
                                    readback there, then compare every byte and mode.

The tool never mounts, ejects or prompts. See docs/usb.md for the procedure.
Python 3.9+ standard library only.
"""
import argparse
import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import plistlib
import re
import shlex
import shutil
import stat
import subprocess
import sys
import tempfile
import unicodedata

HERE = Path(__file__).resolve().parent
PROJECT = HERE.parent
SIDECAR_PREFIX = "._"
TEMP_PREFIX = ".kobo-batch-tmp-"
FAT_ILLEGAL = set('?:*"<>|')
CLUSTER = 128 * 1024          # conservative FAT32/exFAT allocation unit
FREE_MARGIN = 4 * 1024 * 1024
BATCH_NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,80}$")
SHA = re.compile(r"^[0-9a-f]{64}$")
FSCK_NAME = re.compile(r"^FSCK\d{4}\.(?:\d{3}|REN)$", re.IGNORECASE)  # names dosfsck gives renamed entries
GIT_REV = PurePosixPath(".adds/koreader/git-rev")
KOBO_VERSION = PurePosixPath(".kobo/version")


class TransferError(RuntimeError):
    pass


class InjectedFailure(TransferError):
    """Raised by the failure-injection hook in tests and rehearsals."""


class VolumeGone(TransferError):
    """The volume disappeared mid-run: cable pulled, Kobo unplugged or unmounted."""


class InstallFailed(TransferError):
    """An install that wrote to the device failed. Carries the cause and the final receipt."""

    def __init__(self, message, cause, receipt, batch_dir):
        super().__init__(message)
        self.cause, self.receipt, self.batch_dir = cause, receipt, batch_dir


class RecordBlocks(TransferError):
    """An earlier record of the same batch blocks a new install. Carries the record path."""

    def __init__(self, message, batch_dir):
        super().__init__(message)
        self.batch_dir = batch_dir


# Start of the refusal rollback raises for a live file in neither known state (a torn write).
UNKNOWN_LIVE = "Live files match neither the preimage nor the installed bytes"

# Real volumes validated in this process, so a later unmount can be told apart from a missing file.
MOUNTS = set()


def volume_missing(volume):
    """True when the volume is no longer reachable (unplugged, unmounted or failing with I/O errors)."""
    try:
        if not os.path.isdir(volume):
            return True
        if str(volume) in MOUNTS and not os.path.ismount(volume):
            return True
        os.listdir(volume)
    except OSError:
        return True
    return False


def gone_check(volume, error=None):
    """Raise VolumeGone if the volume vanished; otherwise do nothing."""
    if volume_missing(volume):
        raise VolumeGone(f"The volume {volume} is no longer available (disconnected or unmounted)"
                         + (f"; last error: {type(error).__name__}: {error}" if error is not None else ""))


def require(condition, message):
    if not condition:
        raise TransferError(message)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def name_key(text):
    """How a case-insensitive, normalization-insensitive volume compares names."""
    return unicodedata.normalize("NFC", text).casefold()


def ascii_fold(text):
    """Strip accents and fold dotless/dotted i, so lookalikes of an ASCII name compare equal."""
    text = unicodedata.normalize("NFKD", text.replace("\u0131", "i").replace("\u0130", "I"))
    return "".join(c for c in text if not unicodedata.combining(c)).casefold()


DOS_RESERVED = {"CON", "PRN", "AUX", "NUL"} | {f"COM{n}" for n in range(1, 10)} | {f"LPT{n}" for n in range(1, 10)}


def full_fsync(fd):
    """F_FULLFSYNC asks macOS to flush the drive's cache too; fall back to fsync."""
    command = getattr(fcntl, "F_FULLFSYNC", None)
    if command is not None:
        try:
            fcntl.fcntl(fd, command)
            return
        except OSError:
            pass
    os.fsync(fd)


def fsync_dir(path):
    """Flush a directory entry change where the platform and filesystem allow it."""
    try:
        fd = os.open(path, os.O_RDONLY)
    except OSError:
        return
    try:
        full_fsync(fd)
    except OSError:
        pass
    finally:
        os.close(fd)


def now():
    return datetime.datetime.now().astimezone().isoformat(timespec="seconds")


def mode_text(mode):
    return "%04o" % mode


def parse_mode(value, where):
    require(isinstance(value, str) and re.fullmatch(r"0?[0-7]{3,4}", value),
            f"{where}: mode must be an octal string such as \"0700\"")
    mode = int(value, 8)
    require(mode & 0o700 == 0o700 or mode & 0o600 == 0o600,
            f"{where}: mode {value} leaves the owner unable to read and write")
    require(mode <= 0o777, f"{where}: special mode bits are not allowed")
    return mode


# --------------------------------------------------------------------------- manifest

def check_dest(text, where):
    require(isinstance(text, str) and text and "\\" not in text and "\0" not in text,
            f"{where}: bad destination {text!r}")
    rel = PurePosixPath(text)
    require(not rel.is_absolute() and rel.parts and ".." not in rel.parts and "." not in rel.parts
            and str(rel) == text, f"{where}: destination {text!r} must be a clean relative path "
            "with no trailing slash")
    require(rel.parts[0] == ".adds" and len(rel.parts) >= 2, f"{where}: destinations must be inside .adds/")
    for part in rel.parts:
        require(not part.startswith(SIDECAR_PREFIX) and not part.startswith(TEMP_PREFIX),
                f"{where}: reserved name {part!r}")
        require(part.isascii(), f"{where}: non-ASCII name {part!r}")
        require(not (FAT_ILLEGAL & set(part)) and all(ord(c) >= 32 and c != "\x7f" for c in part)
                and not part.endswith((".", " ")), f"{where}: {part!r} is not a valid FAT name")
        require(len(part) <= 255, f"{where}: name longer than 255 characters")
        require(not re.search(r"~[0-9]", part), f"{where}: {part!r} looks like a FAT 8.3 short-name alias")
        require(part.split(".")[0].upper() not in DOS_RESERVED, f"{where}: {part!r} is a reserved DOS name")
    return rel


def check_expect(value, where):
    if value is None:
        return "any"
    require(value in ("any", "absent") or (isinstance(value, str) and SHA.fullmatch(value)),
            f"{where}: expect must be \"any\", \"absent\" or a lowercase SHA-256")
    return value


def read_source(root, text, where):
    require(isinstance(text, str) and text, f"{where}: missing source")
    path = Path(text) if os.path.isabs(text) else root / text
    require(not path.is_symlink(), f"{where}: source {path} is a symlink")
    real = path.resolve(strict=True)
    require(real == root or root in real.parents, f"{where}: source {path} is outside {root}")
    require(stat.S_ISREG(real.lstat().st_mode), f"{where}: source {path} is not a regular file")
    return real, real.read_bytes()


DEVICE_KEYS = {"firmware", "model_suffix", "koreader", "kobo_version_sha256"}
REAL_DEVICE_KEYS = {"firmware", "model_suffix", "koreader"}


def check_source_pin(data, pinned, source, where):
    actual = digest(data)
    require(actual == pinned, f"{where}: source {source} has sha256 {actual}, but the manifest pins {pinned}")


def load_manifest(path, source_root=None, real_volume=False):
    """Return a plan dict. Sources are read once here; the bytes are what ships.

    real_volume makes the reviewed pins mandatory: the device block and a sha256 for every shipped file.
    Without it the same gaps are collected in "real_volume_gaps" so a rehearsal can report them."""
    raw = Path(path).read_bytes()
    try:
        manifest = json.loads(raw)
    except ValueError as error:
        raise TransferError(f"Manifest is not JSON: {error}")
    require(isinstance(manifest, dict), "Manifest must be a JSON object")
    unknown = set(manifest) - {"batch", "description", "source_root", "device", "default_mode",
                               "files", "trees"}
    require(not unknown, f"Unknown manifest keys: {sorted(unknown)}")
    batch = manifest.get("batch")
    require(isinstance(batch, str) and BATCH_NAME.fullmatch(batch), "Manifest needs a simple \"batch\" name")
    if source_root is None:
        base = Path(manifest.get("source_root", "."))
        source_root = base if base.is_absolute() else PROJECT / base
    root = Path(source_root).resolve(strict=True)
    default_mode = parse_mode(manifest.get("default_mode", "0700"), "default_mode")
    device = manifest.get("device")
    if device is not None:
        require(isinstance(device, dict) and set(device) <= DEVICE_KEYS
                and all(isinstance(v, str) and v for v in device.values()),
                f"Bad device block: allowed keys are {sorted(DEVICE_KEYS)}, each a non-empty string")
        require("kobo_version_sha256" not in device or SHA.fullmatch(device["kobo_version_sha256"]),
                "device.kobo_version_sha256 must be a lowercase SHA-256")
    gaps = []

    def real_only(condition, message):
        if not condition:
            require(not real_volume, message)
            gaps.append(message)
    real_only(device is not None and REAL_DEVICE_KEYS <= set(device),
              f"A real volume needs a \"device\" block with {sorted(REAL_DEVICE_KEYS)}")

    entries, checks = [], []
    for index, item in enumerate(manifest.get("files", [])):
        where = f"files[{index}]"
        require(isinstance(item, dict), f"{where}: must be an object")
        if item.get("verify_only"):
            # Confirmed by preflight and verify, never written, never rolled back.
            require(set(item) <= {"dest", "expect", "verify_only"} and item["verify_only"] is True,
                    f"{where}: a verify-only entry takes only \"dest\", \"expect\" and \"verify_only\": true")
            expect = item.get("expect")
            require(isinstance(expect, str) and SHA.fullmatch(expect),
                    f"{where}: a verify-only entry needs \"expect\" set to the lowercase SHA-256 it must have")
            checks.append(dict(dest=check_dest(item.get("dest"), where), expect=expect))
            continue
        require(set(item) <= {"source", "dest", "mode", "expect", "sha256"}, f"{where}: unexpected keys")
        source, data = read_source(root, item.get("source"), where)
        if "sha256" in item:
            check_source_pin(data, item["sha256"], source, where)
        else:
            real_only(False, f"{where}: a real volume needs \"sha256\" pinning the reviewed bytes of {source}")
        entries.append(dict(dest=check_dest(item.get("dest"), where), source=source, data=data,
                            mode=parse_mode(item["mode"], where) if "mode" in item else None,
                            expect=check_expect(item.get("expect"), where)))

    trees = []
    skipped = []
    for index, item in enumerate(manifest.get("trees", [])):
        where = f"trees[{index}]"
        require(isinstance(item, dict) and set(item) <= {"source", "dest", "mode", "expect", "sha256"},
                f"{where}: unexpected keys")
        dest = check_dest(item.get("dest"), where)
        pins = item.get("sha256")
        require(pins is None or (isinstance(pins, dict) and all(isinstance(v, str) for v in pins.values())),
                f"{where}: tree \"sha256\" must map each path relative to the tree source to its SHA-256")
        real_only(pins is not None,
                  f"{where}: a real volume needs \"sha256\" mapping every file of the tree to its reviewed hash")
        shipped = set()
        expect = item.get("expect", "any")
        require(expect in ("any", "absent"), f"{where}: tree expect must be \"any\" or \"absent\"")
        mode = parse_mode(item["mode"], where) if "mode" in item else None
        text = item.get("source")
        require(isinstance(text, str) and text, f"{where}: missing source")
        top = (Path(text) if os.path.isabs(text) else root / text)
        require(not top.is_symlink() and top.is_dir(), f"{where}: source {top} is not a directory")
        top = top.resolve(strict=True)
        require(top == root or root in top.parents, f"{where}: source {top} is outside {root}")
        count = 0
        for folder, dirs, files in os.walk(top):
            for name in dirs:
                if name.startswith("."):
                    skipped.append(str(Path(folder, name).relative_to(root)) + "/")
            dirs[:] = sorted(d for d in dirs if not d.startswith("."))
            for name in dirs:
                require(not os.path.islink(os.path.join(folder, name)), f"{where}: symlinked directory {name}")
            for name in sorted(files):
                if name.startswith("."):
                    # Hidden files (.DS_Store, ._*, .gitignore) ship only as explicit "files" entries.
                    skipped.append(str(Path(folder, name).relative_to(root)))
                    continue
                full = Path(folder) / name
                rel = full.relative_to(top).as_posix()
                source, data = read_source(root, str(full), where)
                if pins is not None:
                    require(rel in pins, f"{where}: {source} is not pinned in the tree's sha256 map")
                    check_source_pin(data, pins[rel], source, where)
                shipped.add(rel)
                entries.append(dict(dest=check_dest(f"{dest}/{rel}", where), source=source, data=data,
                                    mode=mode, expect="absent" if expect == "absent" else "any"))
                count += 1
        require(count, f"{where}: tree {top} has no files")
        if pins is not None:
            extra = sorted(set(pins) - shipped)
            require(not extra, f"{where}: sha256 map names files the tree does not ship: {extra}")
        trees.append(dict(dest=dest, expect=expect))

    require(entries, "Manifest lists no files to write")
    seen = {}
    for entry in entries + checks:
        key = name_key(str(entry["dest"]))
        require(key not in seen, f"Duplicate destination (case-insensitive): {entry['dest']}")
        seen[key] = entry
    file_keys = set(seen)
    spellings = {}
    for entry in entries + checks:
        for prefix in [entry["dest"]] + list(entry["dest"].parents):
            spellings.setdefault(name_key(str(prefix)), set()).add(str(prefix))
        for parent in entry["dest"].parents:
            require(name_key(str(parent)) not in file_keys,
                    f"{parent} is both a file and a directory in the manifest")
    for variants in spellings.values():
        require(len(variants) == 1, "One path is spelled in more than one case, which a FAT volume "
                f"would merge: {sorted(variants)}")
    return dict(batch=batch, manifest_sha256=digest(raw), manifest_path=str(Path(path).resolve()),
                source_root=str(root), device=device, default_mode=default_mode,
                entries=entries, checks=checks, trees=trees, skipped=skipped, real_volume_gaps=gaps)


# --------------------------------------------------------------------------- volume access

def under_volumes(text):
    folded = text.casefold()
    return folded == "/volumes" or folded.startswith("/volumes/")


def diskutil_info(path):
    try:
        return plistlib.loads(subprocess.check_output(["/usr/sbin/diskutil", "info", "-plist", str(path)],
                                                      stderr=subprocess.DEVNULL))
    except (OSError, subprocess.CalledProcessError, ValueError):
        return None


def containing_mount(path):
    path = Path(path)
    while not os.path.ismount(path):
        path = path.parent
    return path


def validate_volume(volume, fake):
    """Check the volume argument. For a fake volume this rejects /Volumes before any access."""
    text = os.path.abspath(str(volume))
    if fake:
        # Compare both the spelled and the resolved path, case-folded: APFS and FAT ignore case.
        require(not under_volumes(text), "--fake-volume may not point at /Volumes")
        volume = Path(text)
        require(volume.is_dir() and not volume.is_symlink(), f"Fake volume {volume} is not a directory")
        resolved = volume.resolve()
        require(not under_volumes(str(resolved)), f"--fake-volume {volume} resolves into /Volumes ({resolved})")
        require(not os.path.ismount(resolved), f"--fake-volume {resolved} is a mount point; "
                "use a directory inside it, never a whole volume")
        mount = containing_mount(resolved)
        if str(mount) not in ("/", "/System/Volumes/Data"):
            info = diskutil_info(mount)
            require(not (info and info.get("BusProtocol") == "USB" and info.get("Internal") is False),
                    f"--fake-volume {resolved} is on an external USB disk ({mount}); refusing")
        return resolved
    volume = Path(text)
    require(os.path.ismount(volume), f"{volume} is not a mounted volume")
    info = diskutil_info(volume) or {}
    require(info.get("MountPoint") == str(volume) and info.get("BusProtocol") == "USB"
            and info.get("Internal") is False, f"{volume} is not an external USB volume")
    MOUNTS.add(str(volume))
    return volume


def identity(volume, device):
    """Return the SHA-256 of .kobo/version, enforcing the manifest's device block."""
    version = read_version(volume)
    require(version is not None, f"{volume} has no .kobo/version, so it cannot be identified as a Kobo")
    fields = version.strip().split(b",")
    require(len(fields) == 6 and fields[0].strip(), "Unexpected .kobo/version format or empty serial")
    firmware, model = fields[2].decode("latin-1").strip(), fields[5].decode("latin-1").strip()
    if device:
        if "kobo_version_sha256" in device:
            require(digest(version) == device["kobo_version_sha256"],
                    f".kobo/version has sha256 {digest(version)}, but the manifest pins "
                    f"{device['kobo_version_sha256']} (firmware {firmware}, model {model})")
        if "firmware" in device:
            require(firmware == device["firmware"], f"Firmware {firmware} is not {device['firmware']}")
        if "model_suffix" in device:
            require(model.endswith(device["model_suffix"]),
                    f"Model {model} does not end in {device['model_suffix']}")
        if "koreader" in device:
            try:
                rev = (volume / GIT_REV).read_bytes().strip().decode(errors="replace")
            except FileNotFoundError:
                gone_check(volume)
                raise TransferError(f"{volume} has no {GIT_REV}, so the KOReader version cannot be checked "
                                    f"against {device['koreader']}. Is KOReader installed on this Kobo?")
            require(rev == device["koreader"], f"KOReader {rev} is not {device['koreader']}")
    return digest(version)


def read_version(volume):
    """The bytes of .kobo/version, or None when absent. Raises VolumeGone if the volume vanished."""
    try:
        return (volume / KOBO_VERSION).read_bytes()
    except OSError as error:
        gone_check(volume, error)
        if isinstance(error, FileNotFoundError):
            return None
        raise


def device_fields(version):
    """Serial, firmware and model from .kobo/version, or None when unavailable."""
    if not version:
        return None
    fields = version.strip().split(b",")
    if len(fields) != 6:
        return None
    return dict(serial=fields[0].decode("latin-1"), firmware=fields[2].decode("latin-1"),
                model=fields[5].decode("latin-1"))


def rev_signature(volume):
    try:
        return digest((volume / GIT_REV).read_bytes())
    except FileNotFoundError:
        gone_check(volume)
        return "absent"


def check_identity(volume, planned, preimage, accept_change=False):
    """Confirm this is the device the preimage came from, using only what install recorded.

    The manifest's device pins guard install preflight only; they are never applied here, so a
    later KOReader or firmware update cannot lock out verify or rollback. Returns None when
    nothing changed, or a record of the change the caller accepted."""
    version = read_version(volume)
    signature = digest(version) if version is not None else "absent"
    change = {}
    if signature != preimage["device_signature"]:
        old_text = preimage.get("device_version")
        old = device_fields(old_text.encode("latin-1") if old_text is not None else None)
        new = device_fields(version)
        require(version is not None, f"{volume} has no .kobo/version now, so it cannot be matched to the "
                "Kobo recorded at install")
        require(old is not None and new is not None, "The device's .kobo/version changed since install "
                "and its serial and model are unavailable, so the change cannot be accepted")
        require(old["serial"] == new["serial"] and old["model"] == new["model"],
                f"Different device: recorded {old['serial']}/{old['model']}, found {new['serial']}/{new['model']}")
        change["kobo_version"] = {"from": old, "to": new, "from_sha256": preimage["device_signature"],
                                  "to_sha256": signature}
    recorded_rev = preimage.get("koreader_rev_sha256")
    if recorded_rev is not None:
        live_rev = rev_signature(volume)
        # A batch may ship git-rev itself. Then git-rev is one of its files, not an identity
        # signal: any other bytes (a torn write) are the per-file checks' to report, as
        # UNKNOWN_LIVE in rollback; .kobo/version and the serial and model still identify the Kobo.
        shipped = planned["desired"].get(str(GIT_REV), {}).get("sha256")
        if shipped is None and live_rev != recorded_rev:
            change["koreader_git_rev"] = {"from_sha256": recorded_rev, "to_sha256": live_rev}
    if not change:
        return None
    require(accept_change, f"The device identity changed since install ({', '.join(sorted(change))}: firmware "
            "or KOReader update, or a different device). Pass --accept-identity-change if this is still "
            "the same Kobo.")
    return change


def exact_name_exists(parent, name):
    """True only for an entry spelled exactly like name (FAT/exFAT are case-insensitive)."""
    try:
        names = os.listdir(parent)
    except FileNotFoundError:
        return False
    if name in names:
        return True
    folded = [n for n in names if name_key(n) == name_key(name)
              or (not n.isascii() and ascii_fold(n) == ascii_fold(name))]
    if folded:
        raise TransferError(f"{parent / name} collides with existing {folded[0]!r} "
                            "by case, Unicode normalization or a lookalike letter")
    return False


def lstat_rel(volume, rel):
    """lstat a device-relative path, refusing symlinks or files along the way.

    Returns (missing_ancestor or None, stat result or None)."""
    current = volume
    for index, part in enumerate(rel.parts):
        parent, current = current, current / part
        if not exact_name_exists(parent, part):
            return (PurePosixPath(*rel.parts[:index + 1]), None)
        info = os.lstat(current)
        last = index == len(rel.parts) - 1
        if not last:
            require(stat.S_ISDIR(info.st_mode), f"{PurePosixPath(*rel.parts[:index + 1])} is not a directory")
        else:
            return (None, info)
    raise AssertionError("unreachable")


def read_regular(path):
    info = os.lstat(path)
    require(stat.S_ISREG(info.st_mode), f"{path} is not a regular file")
    with open(path, "rb") as stream:
        data = stream.read()
    return data, info


def file_state(volume, rel):
    """Exact current state of one destination."""
    missing, info = lstat_rel(volume, rel)
    if missing is not None:
        return dict(state="absent")
    require(stat.S_ISREG(info.st_mode), f"{rel} exists and is not a regular file")
    data, info = read_regular(volume / rel)
    return dict(state="file", size=len(data), sha256=digest(data), mode=mode_text(stat.S_IMODE(info.st_mode)),
                mtime_ns=info.st_mtime_ns, atime_ns=info.st_atime_ns, data=data)


def is_tracked_sidecar(rel_dir, name):
    """AppleDouble entries the tool manages.

    At the volume root that is only ._.adds and its own companions (._._.adds), which the tool's
    writes to ._.adds can produce. macOS's own root entries such as ._.Trashes are never touched."""
    if not name.startswith(SIDECAR_PREFIX):
        return False
    if rel_dir.parts:
        return True
    while name.startswith(SIDECAR_PREFIX):
        name = name[len(SIDECAR_PREFIX):]
    return name == ".adds"


def sidecar_inventory(volume, rel_dir):
    """All AppleDouble entries directly inside one existing directory."""
    found = {}
    folder = volume / rel_dir
    for name in sorted(os.listdir(folder)):
        if not is_tracked_sidecar(rel_dir, name):
            continue
        rel = rel_dir / name
        data, info = read_regular(folder / name)
        found[str(rel)] = dict(size=len(data), sha256=digest(data), mode=mode_text(stat.S_IMODE(info.st_mode)),
                               mtime_ns=info.st_mtime_ns, atime_ns=info.st_atime_ns, data=data)
    return found


def stray_temps(volume, rel_dirs):
    out = []
    for rel_dir in rel_dirs:
        folder = volume / rel_dir
        if folder.is_dir():
            out += [str(rel_dir / n) for n in os.listdir(folder) if n.startswith(TEMP_PREFIX)]
    return sorted(out)


# --------------------------------------------------------------------------- preflight

def preflight(volume, plan, accept_unpinned=False, disk_usage=shutil.disk_usage):
    """Inspect the volume read-only and return the preimage and the work list."""
    signature = identity(volume, plan["device"])
    problems, notes = [], []
    targets = []
    created = set()
    existing_dirs = set()
    mode_cache = {}
    for check in plan.get("checks", []):
        state = file_state(volume, check["dest"])
        if state["state"] != "file":
            problems.append(f"{check['dest']}: verify-only entry expects sha256 {check['expect']}, found it absent")
        elif state["sha256"] != check["expect"]:
            problems.append(f"{check['dest']}: verify-only entry expects sha256 {check['expect']}, "
                            f"found {state['sha256']}")
    for entry in plan["entries"]:
        rel = entry["dest"]
        missing, _ = lstat_rel(volume, rel)
        if missing is not None and missing != rel:
            # Every ancestor from the first missing one down to the parent gets created.
            for parent in [rel.parent] + list(rel.parent.parents):
                if len(parent.parts) >= len(missing.parts):
                    created.add(parent)
        before = file_state(volume, rel)
        expect = entry["expect"]
        if before["state"] == "file":
            if expect == "absent":
                problems.append(f"{rel}: expected absent, found sha256 {before['sha256']}")
            elif expect != "any" and before["sha256"] != expect:
                problems.append(f"{rel}: expected sha256 {expect}, found {before['sha256']}")
            elif expect == "any" and not accept_unpinned:
                problems.append(f"{rel}: existing file is not pinned (sha256 {before['sha256']}); "
                                "pin it with \"expect\" or pass --accept-unpinned")
        elif SHA.fullmatch(expect):
            problems.append(f"{rel}: expected sha256 {expect}, found it absent")
        if entry["mode"] is not None:
            mode = entry["mode"]
        elif before["state"] == "file":
            mode = int(before["mode"], 8)
        else:
            mode = plan["default_mode"]
        if before["state"] != "file" or int(before["mode"], 8) != mode:
            neighbors = neighbor_modes(volume, rel, mode_cache)
            if neighbors and mode not in neighbors:
                notes.append(f"{rel}: mode {mode_text(mode)} differs from every file beside it "
                             f"({', '.join(mode_text(m) for m in sorted(neighbors))}). A FAT volume may not "
                             "hold it, and readback would then fail and roll back.")
        targets.append(dict(entry=entry, before=before, mode=mode))
    for target in targets:
        parent = target["entry"]["dest"].parent
        if parent not in created:
            existing_dirs.add(parent)
    for folder in created:
        if folder.parent not in created:
            existing_dirs.add(folder.parent)
    # A changed directory can gain a ._ entry in its own parent, so watch one level up too.
    for folder in list(existing_dirs):
        if folder.parts:
            existing_dirs.add(folder.parent)
    # At the volume root only ._.adds and its companions are managed (see is_tracked_sidecar).

    planned = {str(t["entry"]["dest"]) for t in targets}
    for tree in plan["trees"]:
        missing, info = lstat_rel(volume, tree["dest"])
        if missing is not None:
            continue
        if tree["expect"] == "absent":
            problems.append(f"{tree['dest']}: tree expected absent, but the directory exists")
        require(stat.S_ISDIR(info.st_mode), f"{tree['dest']} is not a directory")
        for folder, dirs, files in os.walk(volume / tree["dest"]):
            for name in sorted(dirs + files):
                full = Path(folder) / name
                rel = PurePosixPath(full.relative_to(volume).as_posix())
                if name.startswith(SIDECAR_PREFIX):
                    continue
                if os.path.islink(full):
                    problems.append(f"{rel}: unexpected symlink in managed tree")
                elif full.is_file() and str(rel) not in planned:
                    problems.append(f"{rel}: unexpected existing file in managed tree")

    sidecars = {}
    for folder in sorted(existing_dirs):
        sidecars.update(sidecar_inventory(volume, folder))
    temps = stray_temps(volume, existing_dirs)
    if temps:
        problems.append(f"Leftover temporary files from an earlier run: {temps}")
    new_sidecars = [p for p in sidecars if PurePosixPath(p).name[2:] in
                    {t["entry"]["dest"].name for t in targets} | {c.name for c in created}]
    if plan.get("skipped"):
        notes.append(f"Hidden source paths not shipped from trees: {plan['skipped']}")
    if sidecars:
        notes.append(f"{len(sidecars)} existing AppleDouble entries recorded "
                     f"({len(new_sidecars)} belong to manifest paths)")

    usage = disk_usage(str(volume))
    def clusters(n):
        return max(1, -(-n // CLUSTER)) * CLUSTER
    need = sum(clusters(len(t["entry"]["data"])) for t in targets)
    need += max(clusters(len(t["entry"]["data"])) for t in targets)  # one staged copy at a time
    need += len(created) * CLUSTER + FREE_MARGIN
    if usage.free < need:
        problems.append(f"Not enough free space: need {need} bytes, volume has {usage.free}")
    # After an unmount macOS can leave the empty mount-point folder behind. Every path then looks
    # absent and the free space is the Mac's own, so nothing above describes the Kobo.
    gone_check(volume)
    return dict(signature=signature, targets=targets, created=sorted(created, key=lambda p: (len(p.parts), str(p))),
                existing_dirs=sorted(existing_dirs), sidecars=sidecars, problems=problems, notes=notes,
                free_bytes=usage.free, need_bytes=need)


def neighbor_modes(volume, rel, cache):
    """Modes of the regular files in the nearest existing directory above rel, excluding rel itself."""
    folder = rel.parent
    while folder.parts and lstat_rel(volume, folder)[0] is not None:
        folder = folder.parent
    if folder not in cache:
        modes = {}
        path = volume / folder
        for name in os.listdir(path):
            if name.startswith(SIDECAR_PREFIX) or name.startswith(TEMP_PREFIX):
                continue
            info = os.lstat(path / name)
            if stat.S_ISREG(info.st_mode):
                modes[name] = stat.S_IMODE(info.st_mode)
        cache[folder] = modes
    return {m for name, m in cache[folder].items() if folder / name != rel}


def summarize(plan, pre):
    rows = []
    for target in pre["targets"]:
        entry, before = target["entry"], target["before"]
        new_sha = digest(entry["data"])
        if before["state"] == "absent":
            action = "create"
        elif before["sha256"] == new_sha and int(before["mode"], 8) == target["mode"]:
            action = "same"
        else:
            action = "replace"
        rows.append(dict(dest=str(entry["dest"]), action=action, source=str(entry["source"]),
                         before_sha256=before.get("sha256", "absent"), before_mode=before.get("mode", "-"),
                         after_sha256=new_sha, after_mode=mode_text(target["mode"]), size=len(entry["data"])))
    for check in plan.get("checks", []):
        rows.append(dict(dest=str(check["dest"]), action="verify", source="-", before_sha256=check["expect"],
                         before_mode="-", after_sha256=check["expect"], after_mode="-", size=None))
    return dict(batch=plan["batch"], manifest_sha256=plan["manifest_sha256"], device_signature=pre["signature"],
                files=rows, create_dirs=[str(p) for p in pre["created"]],
                appledouble=sorted(pre["sidecars"]), free_bytes=pre["free_bytes"], need_bytes=pre["need_bytes"],
                problems=pre["problems"], notes=pre["notes"])


def print_summary(report, out=None):
    out = out or sys.stdout
    counts, checks = {}, 0
    for row in report["files"]:
        if row["action"] == "verify":
            checks += 1
        else:
            counts[row["action"]] = counts.get(row["action"], 0) + 1
    line = f"Batch {report['batch']}: {len(report['files']) - checks} shipped files"
    if counts:
        line += " (" + ", ".join(f"{v} {k}" for k, v in sorted(counts.items())) + ")"
    if checks:
        line += f"; {checks} verify-only {'check' if checks == 1 else 'checks'}"
    print(line + f"; {len(report['create_dirs'])} new directories", file=out)
    for row in report["files"]:
        if row["action"] == "verify":
            print(f"  verify   unchanged     {row['dest']}", file=out)
        else:
            print(f"  {row['action']:8} {row['before_mode']:>4} -> {row['after_mode']}  {row['dest']}", file=out)
    for folder in report["create_dirs"]:
        print(f"  mkdir    {folder}", file=out)
    print(f"Free {report['free_bytes']} bytes, need {report['need_bytes']}", file=out)
    for note in report["notes"]:
        print(f"Note: {note}", file=out)
    for problem in report["problems"]:
        print(f"PROBLEM: {problem}", file=out)


# --------------------------------------------------------------------------- private record

def strip_data(record):
    return {k: v for k, v in record.items() if k != "data"}


def write_private(path, data, mode=0o600):
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, mode)
    with os.fdopen(fd, "wb") as stream:
        stream.write(data)
        stream.flush()
        full_fsync(stream.fileno())


def write_json(path, value, exclusive=True):
    data = (json.dumps(value, indent=2, sort_keys=True) + "\n").encode()
    if exclusive:
        write_private(path, data)
    else:
        temp = path.with_name(path.name + ".tmp")
        temp.unlink(missing_ok=True)
        write_private(temp, data)
        os.replace(temp, path)


def git(folder, *args):
    """Read-only Git query. --no-optional-locks keeps `git status` from rewriting .git/index."""
    return subprocess.run(["git", "--no-optional-locks", "-C", str(folder), *args], capture_output=True,
                          text=True, check=True).stdout


def git_state(plan):
    """HEAD and dirty state of every Git repository a source comes from.

    Sources are read from the working tree, and forks/ is ignored by the main repository, so each
    repository is recorded on its own: its HEAD, whether anything in it is uncommitted, and the
    status of each shipped source (modified, untracked or ignored)."""
    repos, outside, tops = {}, [], {}
    for entry in plan["entries"]:
        source = Path(entry["source"])
        folder = source.parent
        if folder not in tops:
            try:
                tops[folder] = Path(git(folder, "rev-parse", "--show-toplevel").strip()).resolve()
            except (OSError, subprocess.CalledProcessError):
                tops[folder] = None
        top = tops[folder]
        if top is None:
            outside.append(str(source))
            continue
        repos.setdefault(top, []).append(source.relative_to(top).as_posix())
    out = []
    for top, sources in sorted(repos.items()):
        record = dict(root=str(top), sources=len(sources))
        try:
            record["head"] = git(top, "rev-parse", "HEAD").strip()
            record["branch"] = git(top, "rev-parse", "--abbrev-ref", "HEAD").strip()
            record["dirty"] = bool(git(top, "status", "--porcelain", "--untracked-files=no").strip())
            status = []
            for start in range(0, len(sources), 200):
                status += git(top, "status", "--porcelain", "--ignored", "--untracked-files=all", "--",
                              *sorted(sources)[start:start + 200]).splitlines()
            record["dirty_sources"] = status
        except (OSError, subprocess.CalledProcessError) as error:
            record.update(head="unknown", error=str(error).strip())
        out.append(record)
    return dict(repositories=out, sources_outside_git=sorted(outside))


def git_notes(state):
    notes = []
    for repo in state["repositories"]:
        line = f"Sources: {repo['sources']} from {repo['root']} at {repo.get('head', 'unknown')[:12]}"
        if repo.get("dirty_sources"):
            line += f"; {len(repo['dirty_sources'])} shipped sources are not committed: {repo['dirty_sources'][:5]}"
        elif repo.get("dirty"):
            line += "; other uncommitted changes in that repository"
        notes.append(line)
    if state["sources_outside_git"]:
        notes.append(f"{len(state['sources_outside_git'])} sources are outside any Git repository")
    return notes


def retry_reason(batch_dir):
    """Why an earlier record of this batch may be archived, or None if it must stay in place."""
    try:
        receipt = json.loads((batch_dir / "install-receipt.json").read_text())
    except (OSError, ValueError):
        receipt = {}  # a verified rollback below still counts
    if receipt.get("status") == "failed" and receipt.get("auto_rollback") == "verified":
        return "the earlier install failed and its auto-rollback was verified"
    if receipt.get("status") == "not started":
        return "the earlier install stopped before writing to the device"
    rollbacks = sorted(batch_dir.glob("rollback-receipt-*.json"))
    if rollbacks:
        try:
            last = json.loads(rollbacks[-1].read_text())
        except (OSError, ValueError):
            return None
        if last.get("status") == "rolled back":
            return "the earlier install was rolled back with a verified readback"
    return None


def archive_previous(batch_dir):
    """Move a cleanly undone earlier attempt aside so a retry gets a fresh record."""
    reason = retry_reason(batch_dir)
    if not reason:
        raise RecordBlocks(f"{batch_dir} already exists and its receipts do not show a verified rollback, so a "
                           "new install is blocked. If the batch is installed, keep the record. Otherwise run "
                           "rollback: it is a verified no-op when the device already matches the pre-install "
                           "state, and its receipt lets install run again.", batch_dir)
    stamp = datetime.datetime.now().strftime("%Y%m%dT%H%M%S")
    archived = batch_dir.with_name(f"{batch_dir.name}.attempt-{stamp}")
    serial = 1
    while os.path.lexists(archived):
        archived = batch_dir.with_name(f"{batch_dir.name}.attempt-{stamp}-{serial}")
        serial += 1
    os.rename(batch_dir, archived)
    return dict(path=str(archived), reason=reason)


def capture(batch_dir, volume, plan, pre):
    """Save exact preimages and the plan before any device write."""
    previous = archive_previous(batch_dir) if os.path.lexists(batch_dir) else None
    batch_dir.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    batch_dir.mkdir(mode=0o700)
    try:
        return capture_into(batch_dir, volume, plan, pre, previous)
    except BaseException as error:
        # Nothing touched the device yet; mark the record so a retry may archive it.
        try:
            write_json(batch_dir / "install-receipt.json",
                       dict(batch=plan["batch"], status="not started", failed_at=now(),
                            error=f"{type(error).__name__}: {error}"), exclusive=False)
        except OSError:
            pass
        raise


def capture_into(batch_dir, volume, plan, pre, previous):
    files, sidecars = {}, {}
    for target in pre["targets"]:
        rel, before = target["entry"]["dest"], target["before"]
        if before["state"] == "file":
            write_private(batch_dir / "preimage" / "files" / rel, before["data"])
        files[str(rel)] = strip_data(before)
    for rel, record in pre["sidecars"].items():
        write_private(batch_dir / "preimage" / "appledouble" / rel, record["data"])
        sidecars[rel] = strip_data(record)
    version = read_version(volume)
    preimage = dict(created_at=now(), batch=plan["batch"], volume=str(volume), device_signature=pre["signature"],
                    device_version=version.decode("latin-1") if version is not None else None,
                    koreader_rev_sha256=rev_signature(volume),
                    files=files, appledouble=sidecars,
                    existing_dirs=[str(p) for p in pre["existing_dirs"]],
                    absent_dirs=[str(p) for p in pre["created"]], previous_attempt=previous)
    desired = {str(t["entry"]["dest"]): dict(sha256=digest(t["entry"]["data"]), size=len(t["entry"]["data"]),
                                             mode=mode_text(t["mode"]), source=str(t["entry"]["source"]))
               for t in pre["targets"]}
    planned = dict(batch=plan["batch"], manifest_sha256=plan["manifest_sha256"],
                   manifest_path=plan["manifest_path"], source_root=plan["source_root"], device=plan["device"],
                   git=git_state(plan), desired=desired,
                   verify_only={str(c["dest"]): dict(sha256=c["expect"]) for c in plan.get("checks", [])})
    write_json(batch_dir / "preimage.json", preimage)
    write_json(batch_dir / "plan.json", planned)
    manifest_copy = Path(plan["manifest_path"]).read_bytes()
    require(digest(manifest_copy) == plan["manifest_sha256"], "Manifest changed while running")
    write_private(batch_dir / "manifest.json", manifest_copy)
    os.sync()
    verify_saved(batch_dir)
    return preimage, planned


def load_record(batch_dir):
    preimage = json.loads((batch_dir / "preimage.json").read_text())
    planned = json.loads((batch_dir / "plan.json").read_text())
    return preimage, planned


def verify_saved(batch_dir):
    """Prove that every saved preimage byte matches its recorded hash."""
    preimage, _ = load_record(batch_dir)
    for rel, record in preimage["files"].items():
        if record["state"] == "file":
            data = (batch_dir / "preimage" / "files" / rel).read_bytes()
            require(digest(data) == record["sha256"], f"Saved preimage of {rel} is corrupt")
    for rel, record in preimage["appledouble"].items():
        data = (batch_dir / "preimage" / "appledouble" / rel).read_bytes()
        require(digest(data) == record["sha256"], f"Saved AppleDouble {rel} is corrupt")


# --------------------------------------------------------------------------- writing

def put_file(path, data, mode, times=None):
    """Write data to path, keeping an existing directory entry.

    An existing regular file is overwritten in place. A missing one is created under its final
    name. Neither case uses a temporary file or a rename, because every new FAT directory entry
    needs an 8.3 alias. macOS's msdos driver can give a new entry an alias that another entry in
    the same directory already has, and macOS does not notice the duplicate. The Kobo's fsck does:
    it renames one of the two to FSCK0000.NNN and drops its long name, so the file disappears
    under its real name. Keeping the existing entry means a replaced file gets no new alias.
    A write that stops partway leaves a torn file; preimages, readback and rollback cover that."""
    try:
        info = os.lstat(path)
    except FileNotFoundError:
        info = None
    if info is None:
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    else:
        require(stat.S_ISREG(info.st_mode), f"Refusing to overwrite non-file {path}")
        fd = os.open(path, os.O_WRONLY | os.O_NOFOLLOW)
    with os.fdopen(fd, "wb") as stream:
        stream.write(data)
        stream.truncate(len(data))
        stream.flush()
        full_fsync(stream.fileno())
    if stat.S_IMODE(os.lstat(path).st_mode) != mode:
        os.chmod(path, mode)
    if times is not None:
        os.utime(path, ns=times)
    fsync_dir(path.parent)


def remove_file(path):
    try:
        info = os.lstat(path)
    except FileNotFoundError:
        return
    require(stat.S_ISREG(info.st_mode), f"Refusing to remove non-file {path}")
    os.unlink(path)
    fsync_dir(path.parent)


class Displacer:
    """Save live bytes and mode before the tool overwrites or deletes anything on the volume."""

    def __init__(self, batch_dir, label, known=None):
        stamp = datetime.datetime.now().strftime("%Y%m%dT%H%M%S%f")
        self.root = batch_dir / f"displaced-{label}-{stamp}"
        self.records = []
        self.known = known or {}  # AppleDouble entries whose exact bytes the preimage already holds
        self.saved = set()

    def save(self, volume, rel, reason):
        path = volume / rel
        if not os.path.lexists(path):
            return
        data, info = read_regular(path)
        key = (str(rel), digest(data), stat.S_IMODE(info.st_mode))
        if key in self.saved:
            return
        self.saved.add(key)
        stored = self.root / "files" / str(rel)
        serial = 1
        while os.path.lexists(stored):
            stored = self.root / "files" / f"{rel}.~{serial}"
            serial += 1
        write_private(stored, data)
        self.records.append(dict(path=str(rel), stored=str(stored.relative_to(self.root)), reason=reason,
                                 sha256=digest(data), size=len(data),
                                 mode=mode_text(stat.S_IMODE(info.st_mode)), mtime_ns=info.st_mtime_ns))

    def save_companion(self, volume, rel):
        """Save the ._<name> companion of a path that is about to be replaced or removed.

        On FAT macOS drops or replaces that companion itself as part of the unlink or rename, so the
        later AppleDouble pass would find it gone. One that still equals the preimage is already saved."""
        rel = PurePosixPath(str(rel))
        side = rel.parent / (SIDECAR_PREFIX + rel.name)
        if not os.path.lexists(volume / side):
            return
        data, info = read_regular(volume / side)
        record = self.known.get(str(side))
        if record and (record["sha256"], record["mode"]) == (digest(data), mode_text(stat.S_IMODE(info.st_mode))):
            return
        self.save(volume, side, f"AppleDouble companion of {rel}, which macOS drops along with it")

    def discard(self, volume, rel, reason):
        self.save(volume, rel, reason)
        self.save_companion(volume, rel)
        remove_file(volume / rel)

    def finish(self):
        if not self.records:
            return None
        write_json(self.root / "displaced.json", self.records, exclusive=False)
        return dict(directory=str(self.root), count=len(self.records))


def enforce_sidecars(volume, existing_dirs, inventory, created_dirs, batch_dir, displacer, restore_times=False):
    """Make AppleDouble state equal the preimage: drop new ones, restore changed or missing ones.

    With restore_times (rollback) an entry whose bytes and mode match but whose mtime differs gets its
    recorded timestamps back. Returns the list of actions taken."""
    actions = []
    for folder in existing_dirs:
        path = volume / folder
        if not path.is_dir():
            continue
        for name in sorted(os.listdir(path)):
            rel = str(folder / name)
            if is_tracked_sidecar(folder, name) and rel not in inventory:
                displacer.discard(volume, rel, "AppleDouble entry absent from the preimage")
                actions.append(f"removed new {rel}")
    for rel, record in inventory.items():
        target = volume / rel
        current = None
        if os.path.lexists(target):
            data, info = read_regular(target)
            current = (digest(data), mode_text(stat.S_IMODE(info.st_mode)))
        if current != (record["sha256"], record["mode"]):
            displacer.save(volume, rel, "AppleDouble entry differs from the preimage")
            displacer.save_companion(volume, rel)
            data = (batch_dir / "preimage" / "appledouble" / rel).read_bytes()
            put_file(target, data, int(record["mode"], 8), (record["atime_ns"], record["mtime_ns"]))
            actions.append(f"restored {rel}")
        elif restore_times and info.st_mtime_ns != record["mtime_ns"]:
            os.utime(target, ns=(record["atime_ns"], record["mtime_ns"]))
            if os.lstat(target).st_mtime_ns != info.st_mtime_ns:
                actions.append(f"restored timestamp of {rel}")
    for folder in created_dirs:
        path = volume / folder
        if not path.is_dir():
            continue
        for name in sorted(os.listdir(path)):
            if name.startswith(SIDECAR_PREFIX):
                displacer.discard(volume, folder / name, "AppleDouble entry in a created directory")
                actions.append(f"removed new {folder / name}")
    return actions


def settle_sidecars(volume, existing_dirs, inventory, created_dirs, batch_dir, displacer, rounds=3,
                    restore_times=False):
    """Flush, clean and recheck until macOS stops producing AppleDouble entries."""
    log = []
    for _ in range(rounds):
        os.sync()
        actions = enforce_sidecars(volume, existing_dirs, inventory, created_dirs, batch_dir, displacer,
                                   restore_times)
        log += actions
        if not actions:
            return log
    os.sync()
    require(not enforce_sidecars(volume, existing_dirs, inventory, created_dirs, batch_dir, displacer,
                                 restore_times), "AppleDouble entries keep reappearing")
    return log


def sidecar_drift(volume, existing_dirs, inventory, created_dirs):
    """Differences between the live AppleDouble (._*) entries and the recorded set, as text lines."""
    found = {}
    for folder in existing_dirs:
        if (volume / folder).is_dir():
            found.update({k: (v["sha256"], v["mode"]) for k, v in sidecar_inventory(volume, folder).items()})
    expected = {k: (v["sha256"], v["mode"]) for k, v in inventory.items()}
    drift = []
    if found != expected:
        for label, paths in (("extra", sorted(set(found) - set(expected))),
                             ("missing", sorted(set(expected) - set(found))),
                             ("changed", sorted(k for k in found if k in expected and found[k] != expected[k]))):
            if paths:
                drift.append(f"{label} {paths}")
    for folder in created_dirs:
        if (volume / folder).is_dir():
            extra = sorted(n for n in os.listdir(volume / folder) if n.startswith(SIDECAR_PREFIX))
            if extra:
                drift.append(f"new in {folder}: {extra}")
    return drift


def check_sidecars(volume, existing_dirs, inventory, created_dirs):
    drift = sidecar_drift(volume, existing_dirs, inventory, created_dirs)
    require(not drift, "AppleDouble (._*) metadata differs from the record: " + "; ".join(drift))


# --------------------------------------------------------------------------- install

MEDIUM_NOTE = ("Readback can be served from the Mac's cache. Only eject, reconnect and a fresh "
               "`verify` prove the data reached the medium.")


def install(volume, plan, batch_dir, accept_unpinned=False, auto_rollback=True, hooks=None,
            disk_usage=shutil.disk_usage):
    """Install a batch. A failure after the record exists raises InstallFailed, after auto-rollback."""
    hooks = hooks or {}
    pre = preflight(volume, plan, accept_unpinned, disk_usage)
    if pre["problems"]:
        text = "Preflight failed:\n  " + "\n  ".join(pre["problems"])
        if os.path.lexists(batch_dir) and not retry_reason(batch_dir):
            raise RecordBlocks(text + f"\n{batch_dir} holds an earlier install of this batch that was not rolled "
                               "back, which can explain these differences. If verify passes, the batch is "
                               "installed; keep the record. Otherwise restore the original state with rollback, "
                               "then run install again:", batch_dir)
        raise TransferError(text)
    preimage, planned = capture(batch_dir, volume, plan, pre)
    receipt = dict(started_at=now(), batch=plan["batch"], volume=str(volume), status="started",
                   previous_attempt=preimage.get("previous_attempt"))
    write_json(batch_dir / "install-receipt.json", receipt)
    displacer = Displacer(batch_dir, "install", pre["sidecars"])
    try:
        try:
            transfer(volume, plan, pre, batch_dir, hooks, displacer)
        finally:
            receipt["displaced"] = displacer.finish()
        readback = verify_installed(volume, batch_dir)
    except BaseException as error:
        gone = volume_missing(volume)
        receipt.update(status="failed", failed_at=now(), error=f"{type(error).__name__}: {error}",
                       volume_missing=gone)
        write_json(batch_dir / "install-receipt.json", receipt, exclusive=False)
        if gone:
            receipt["auto_rollback"] = "not possible: the volume is no longer available"
        elif not auto_rollback:
            receipt["auto_rollback"] = "disabled"
        else:
            try:
                rollback(volume, batch_dir, force=False)
                receipt["auto_rollback"] = "verified"
            except BaseException as again:
                receipt["auto_rollback"] = f"failed: {type(again).__name__}: {again}"
                receipt["volume_missing"] = volume_missing(volume)
        write_json(batch_dir / "install-receipt.json", receipt, exclusive=False)
        raise InstallFailed(install_failure_text(receipt, batch_dir), error, receipt, batch_dir) from error
    receipt.update(status="installed", finished_at=now(), readback=readback, note=MEDIUM_NOTE)
    write_json(batch_dir / "install-receipt.json", receipt, exclusive=False)
    return receipt


def install_failure_text(receipt, batch_dir):
    state = receipt["auto_rollback"]
    if state == "verified":
        outcome = "Auto-rollback verified: the device matches its pre-install state."
    elif state == "disabled":
        outcome = "Auto-rollback was disabled: the device may hold part of the batch."
    elif state.startswith("not possible"):
        outcome = "Auto-rollback was not possible: the volume disappeared. The device may hold part of the batch."
    else:
        outcome = f"Auto-rollback FAILED ({state[len('failed: '):]}). The device may hold part of the batch."
    return f"Install of {receipt['batch']} failed: {receipt['error']}\n{outcome}\nRecord: {batch_dir}"


def transfer(volume, plan, pre, batch_dir, hooks, displacer):
    require(identity(volume, plan["device"]) == pre["signature"], "Device identity changed after preflight")
    for target in pre["targets"]:
        now_state = file_state(volume, target["entry"]["dest"])
        require(now_state.get("sha256") == target["before"].get("sha256")
                and now_state.get("mode") == target["before"].get("mode"),
                f"{target['entry']['dest']} changed after preflight")
    for folder in pre["created"]:
        path = volume / folder
        if not os.path.lexists(path):
            os.mkdir(path, 0o700)
            fsync_dir(path.parent)
    written = 0
    for target in pre["targets"]:
        entry, before = target["entry"], target["before"]
        path = volume / entry["dest"]
        if before["state"] == "file" and before["sha256"] == digest(entry["data"]):
            if int(before["mode"], 8) != target["mode"]:
                os.chmod(path, target["mode"])
        else:
            displacer.save_companion(volume, entry["dest"])
            put_file(path, entry["data"], target["mode"])
        written += 1
        if "after_write" in hooks:
            hooks["after_write"](path, written)
    settle_sidecars(volume, pre["existing_dirs"], {k: strip_data(v) for k, v in pre["sidecars"].items()},
                    pre["created"], batch_dir, displacer)


def compare_installed(volume, batch_dir, accept_identity_change=False):
    """Read-only comparison of the volume with the installed plan.

    Payload problems (shipped or verify-only files, created directories, temporary files) are kept
    apart from AppleDouble drift, which is macOS metadata that KOReader never reads."""
    preimage, planned = load_record(batch_dir)
    change = check_identity(volume, planned, preimage, accept_identity_change)
    rows, verified, payload = {}, {}, []
    wanted = [(rel, want, False) for rel, want in planned["desired"].items()]
    wanted += [(rel, want, True) for rel, want in planned.get("verify_only", {}).items()]
    for rel, want, only_check in wanted:
        state = file_state(volume, PurePosixPath(rel))
        label = "verify-only " if only_check else ""
        if state["state"] != "file":
            line = f"{label}{rel}: missing, expected sha256 {want['sha256']}"
            renamed = fsck_copies(volume, PurePosixPath(rel).parent, want["sha256"])
            if renamed:
                line += (f"; the same bytes are in {', '.join(renamed)}, so the Kobo's fsck probably renamed it "
                         "(duplicate 8.3 short name on the FAT volume)")
            payload.append(line)
            continue
        if state["sha256"] != want["sha256"]:
            payload.append(f"{label}{rel}: sha256 {state['sha256']}, expected {want['sha256']}")
        elif not only_check and state["mode"] != want["mode"]:
            payload.append(f"{rel}: mode {state['mode']}, expected {want['mode']}")
        (verified if only_check else rows)[rel] = dict(sha256=state["sha256"], mode=state["mode"],
                                                       size=state["size"])
    existing = [PurePosixPath(p) for p in preimage["existing_dirs"]]
    created = [PurePosixPath(p) for p in preimage["absent_dirs"]]
    for folder in created:
        if not (volume / folder).is_dir():
            payload.append(f"created directory {folder} is missing")
    temps = stray_temps(volume, existing + created)
    if temps:
        payload.append(f"temporary files remain: {temps}")
    drift = sidecar_drift(volume, existing, preimage["appledouble"], created)
    # A volume that vanished mid-read looks like missing files; report that instead of a mismatch.
    gone_check(volume)
    return dict(files=rows, verify_only=verified, payload_problems=payload, sidecar_drift=drift,
                appledouble=sorted(preimage["appledouble"]), created_dirs=preimage["absent_dirs"],
                identity_change=change)


def fsck_copies(volume, rel_dir, sha256):
    """Entries in rel_dir named like dosfsck's renames (FSCK0000.000) that hold the given bytes.

    When two entries in a FAT directory share an 8.3 alias, the Kobo's fsck renames one of them
    this way and drops its long name."""
    folder = volume / rel_dir
    try:
        names = sorted(os.listdir(folder))
    except FileNotFoundError:
        return []
    out = []
    for name in names:
        path = folder / name
        if FSCK_NAME.match(name) and stat.S_ISREG(os.lstat(path).st_mode) and digest(path.read_bytes()) == sha256:
            out.append(str(rel_dir / name))
    return out


def verify_installed(volume, batch_dir, accept_identity_change=False, strict_sidecars=True):
    """Raise unless the payload matches the plan (and, when strict, the AppleDouble state too)."""
    result = compare_installed(volume, batch_dir, accept_identity_change)
    payload = result["payload_problems"]
    require(not payload, f"Payload mismatch ({len(payload)}): " + "; ".join(payload))
    if strict_sidecars:
        require(not result["sidecar_drift"], "Payload verified, but AppleDouble (._*) metadata differs from the "
                "record: " + "; ".join(result["sidecar_drift"]))
    return result


# --------------------------------------------------------------------------- rollback

def rollback(volume, batch_dir, force=False, accept_identity_change=False):
    preimage, planned = load_record(batch_dir)
    verify_saved(batch_dir)
    change = check_identity(volume, planned, preimage, accept_identity_change)
    existing = [PurePosixPath(p) for p in preimage["existing_dirs"]]
    created = [PurePosixPath(p) for p in preimage["absent_dirs"]]
    unknown = []
    for rel, before in preimage["files"].items():
        original, installed = before.get("sha256", "absent"), planned["desired"][rel]["sha256"]
        live = file_state(volume, PurePosixPath(rel)).get("sha256", "absent")
        # An absent file loses nothing when restored: a torn rename can leave the destination missing.
        if live not in (original, installed, "absent"):
            unknown.append(f"{rel} (live {live}, original {original}, installed {installed})")
    require(force or not unknown, UNKNOWN_LIVE + " (pass --force to overwrite them anyway; they are saved "
            "under displaced-*): " + ", ".join(unknown))
    displacer = Displacer(batch_dir, "rollback", preimage["appledouble"])
    name = "rollback-receipt-" + datetime.datetime.now().strftime("%Y%m%dT%H%M%S%f") + ".json"
    receipt = dict(started_at=now(), batch=planned["batch"], volume=str(volume),
                   forced=bool(force and unknown), overwritten_unknown=unknown, identity_change=change)
    actions, leftovers = [], []
    try:
        for rel in stray_temps(volume, existing + created):
            displacer.discard(volume, rel, "temporary file")
            actions.append(f"removed temporary file {rel}")
        for rel, before in preimage["files"].items():
            path = volume / rel
            if before["state"] == "absent":
                if os.path.lexists(path):
                    displacer.discard(volume, rel, "added by the batch")
                    actions.append(f"removed {rel}")
                continue
            data = (batch_dir / "preimage" / "files" / rel).read_bytes()
            state = file_state(volume, PurePosixPath(rel))
            if state.get("sha256") != before["sha256"]:
                displacer.save(volume, rel, "replaced by the preimage")
                displacer.save_companion(volume, rel)
                put_file(path, data, int(before["mode"], 8), (before["atime_ns"], before["mtime_ns"]))
                actions.append(f"restored {rel}" if state["state"] == "file" else f"recreated missing {rel}")
                continue
            if state["mode"] != before["mode"]:
                os.chmod(path, int(before["mode"], 8))
                actions.append(f"restored mode of {rel}")
            if state["mtime_ns"] != before["mtime_ns"]:
                os.utime(path, ns=(before["atime_ns"], before["mtime_ns"]))
                actions.append(f"restored timestamp of {rel}")
        for folder in sorted(created, key=lambda p: (-len(p.parts), str(p))):
            path = volume / folder
            if not os.path.lexists(path):
                continue
            require(stat.S_ISDIR(os.lstat(path).st_mode), f"{folder} is no longer a directory")
            names = sorted(os.listdir(path))
            foreign = [n for n in names if not (n.startswith(SIDECAR_PREFIX) or n.startswith(TEMP_PREFIX)
                                                or n == ".DS_Store")]
            if foreign:
                # Not ours to empty: keep its AppleDouble entries with the files they describe.
                leftovers.append(f"{folder}: {foreign}")
                continue
            for entry in names:
                displacer.discard(volume, folder / entry, "metadata in a created directory")
                actions.append(f"removed {folder / entry}")
            displacer.save_companion(volume, folder)
            os.rmdir(path)
            fsync_dir(path.parent)
            actions.append(f"removed directory {folder}")
        # Restore the AppleDouble state even when a directory has to stay.
        actions += settle_sidecars(volume, existing, preimage["appledouble"], [], batch_dir, displacer,
                                   restore_times=True)
    except BaseException as error:
        receipt.update(status="interrupted", interrupted_at=now(), error=f"{type(error).__name__}: {error}",
                       actions=actions, volume_missing=volume_missing(volume))
        try:
            receipt["displaced"] = displacer.finish()
        finally:
            write_json(batch_dir / name, receipt)
        raise
    receipt.update(finished_at=now(), actions=actions, displaced=displacer.finish())
    if leftovers:
        receipt.update(status="incomplete", left_in_place=leftovers)
        write_json(batch_dir / name, receipt)
        raise TransferError("Created directories hold files outside this batch; left in place: "
                            + "; ".join(leftovers) + ". Every other path was restored.")
    try:
        readback = verify_rolled_back(volume, batch_dir, accept_identity_change)
    except BaseException as error:
        receipt.update(status="readback failed", error=f"{type(error).__name__}: {error}",
                       volume_missing=volume_missing(volume))
        write_json(batch_dir / name, receipt)
        raise
    receipt.update(status="rolled back", no_op=not actions, readback=readback)
    write_json(batch_dir / name, receipt)
    return receipt


def compare_restored(volume, batch_dir, accept_identity_change=False):
    """Read-only comparison of the volume with the state saved before install."""
    preimage, planned = load_record(batch_dir)
    change = check_identity(volume, planned, preimage, accept_identity_change)
    rows, payload = {}, []
    for rel, before in preimage["files"].items():
        state = file_state(volume, PurePosixPath(rel))
        if before["state"] == "absent":
            if state["state"] != "absent":
                payload.append(f"{rel}: should be absent, found sha256 {state['sha256']}")
            rows[rel] = "absent"
        elif state["state"] != "file":
            payload.append(f"{rel}: missing, original sha256 {before['sha256']}")
        elif state["sha256"] != before["sha256"]:
            payload.append(f"{rel}: sha256 {state['sha256']}, original {before['sha256']}")
        elif state["mode"] != before["mode"]:
            payload.append(f"{rel}: mode {state['mode']}, original {before['mode']}")
        else:
            rows[rel] = dict(sha256=state["sha256"], mode=state["mode"])
    for folder in preimage["absent_dirs"]:
        missing, _ = lstat_rel(volume, PurePosixPath(folder))
        if missing is None:
            payload.append(f"created directory {folder} still exists")
    existing = [PurePosixPath(p) for p in preimage["existing_dirs"]]
    temps = stray_temps(volume, existing)
    if temps:
        payload.append(f"temporary files remain: {temps}")
    drift = sidecar_drift(volume, existing, preimage["appledouble"], [])
    gone_check(volume)  # as in compare_installed
    return dict(files=rows, payload_problems=payload, sidecar_drift=drift,
                appledouble=sorted(preimage["appledouble"]), removed_dirs=preimage["absent_dirs"],
                identity_change=change)


def verify_rolled_back(volume, batch_dir, accept_identity_change=False, strict_sidecars=True):
    result = compare_restored(volume, batch_dir, accept_identity_change)
    payload = result["payload_problems"]
    require(not payload, f"Rollback readback mismatch ({len(payload)}): " + "; ".join(payload))
    if strict_sidecars:
        require(not result["sidecar_drift"], "Files match the pre-install state, but AppleDouble (._*) "
                "metadata differs from it: " + "; ".join(result["sidecar_drift"]))
    return result


# --------------------------------------------------------------------------- rehearsal

def tree_snapshot(root):
    """Every path under root with type, mode, size, hash and file mtime."""
    out = {}
    for folder, dirs, files in os.walk(root):
        for name in dirs + files:
            full = Path(folder) / name
            info = os.lstat(full)
            rel = full.relative_to(root).as_posix()
            if stat.S_ISDIR(info.st_mode):
                out[rel] = ("dir", stat.S_IMODE(info.st_mode))
            elif stat.S_ISREG(info.st_mode):
                out[rel] = ("file", stat.S_IMODE(info.st_mode), digest(full.read_bytes()), info.st_mtime_ns)
            else:
                out[rel] = ("other", info.st_mode)
    return out


def clone_volume(source, dest, plan):
    """Copy the device identity files and every directory the batch touches or checks."""
    def copy_dir_shallow(rel):
        src = source / rel
        if not src.is_dir() or src.is_symlink():
            return False
        target = dest / rel
        target.mkdir(parents=True, exist_ok=True)
        shutil.copystat(src, target)
        for name in os.listdir(src):
            full = src / name
            if full.is_file() and not full.is_symlink():
                shutil.copy2(full, target / name)
        return True
    for rel in (KOBO_VERSION, GIT_REV):
        if (source / rel).is_file():
            (dest / rel).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source / rel, dest / rel)
    # The root's own entries stay behind, except ._.adds and its companions, which install manages.
    for name in sorted(os.listdir(source)):
        full = source / name
        if is_tracked_sidecar(PurePosixPath("."), name) and full.is_file() and not full.is_symlink():
            shutil.copy2(full, dest / name)
    dirs = set()
    for entry in plan["entries"] + plan.get("checks", []):
        dirs.update(entry["dest"].parents)
    for rel in sorted(dirs, key=lambda p: len(p.parts)):
        if str(rel) != ".":
            copy_dir_shallow(rel)
    for tree in plan["trees"]:
        src = source / tree["dest"]
        if src.is_dir():
            for folder, subdirs, _ in os.walk(src):
                for name in subdirs:
                    copy_dir_shallow(PurePosixPath((Path(folder) / name).relative_to(source).as_posix()))


def appledouble_simulator(path, _count):
    """Mimic macOS on FAT: a write leaves a ._ sidecar beside the file and its new parent."""
    sidecar = path.with_name(SIDECAR_PREFIX + path.name)
    with open(sidecar, "wb") as stream:
        stream.write(b"\x00\x05\x16\x07simulated AppleDouble")
    parent = path.parent
    parent_sidecar = parent.with_name(SIDECAR_PREFIX + parent.name)
    if not os.path.lexists(parent_sidecar):
        with open(parent_sidecar, "wb") as stream:
            stream.write(b"\x00\x05\x16\x07simulated directory AppleDouble")


def rehearse(plan, from_volume, accept_unpinned=False, inject_after=None, keep=False,
             simulate_appledouble=True, out=None):
    out = out or sys.stdout
    work = Path(tempfile.mkdtemp(prefix="kobo-batch-rehearsal-"))
    volume, private = work / "volume", work / "private"
    volume.mkdir()
    log = []
    gaps = plan.get("real_volume_gaps", [])
    if gaps:
        print("Note: a rehearsal does not enforce the reviewed pins. On the real volume, dry-run and install "
              "would refuse this manifest:", file=out)
        for gap in gaps:
            print(f"  {gap}", file=out)
    try:
        clone_volume(from_volume, volume, plan)
        initial = tree_snapshot(volume)
        pre = preflight(volume, plan, accept_unpinned)
        print_summary(summarize(plan, pre), out)
        require(not pre["problems"], "Preflight failed on the rehearsal clone")
        require(tree_snapshot(volume) == initial, "Dry-run changed the clone")
        log.append("dry-run: no changes")

        def hook(path, count):
            if simulate_appledouble:
                appledouble_simulator(path, count)
            if inject_after is not None and count >= inject_after:
                raise InjectedFailure(f"injected failure after {count} writes")
        batch_dir = private / plan["batch"]
        if inject_after is None:
            receipt = install(volume, plan, batch_dir, accept_unpinned, hooks=dict(after_write=hook))
            log.append(f"install + readback: {len(receipt['readback']['files'])} files verified")
        else:
            try:
                install(volume, plan, batch_dir, accept_unpinned, auto_rollback=False,
                        hooks=dict(after_write=hook))
                raise TransferError("Injected failure did not fire")
            except InstallFailed as error:
                if not isinstance(error.cause, InjectedFailure):
                    raise
                log.append(f"install interrupted as requested: {error.cause}")
            require(tree_snapshot(volume) != initial or inject_after == 0, "Interrupted install left no trace")
        rollback(volume, batch_dir)
        log.append("rollback + readback: verified")
        final = tree_snapshot(volume)
        diff = sorted(k for k in set(initial) | set(final) if initial.get(k) != final.get(k))
        require(not diff, f"Rollback is not exact: {diff[:20]}")
        log.append(f"exact: all {len(initial)} cloned paths match bytes, modes and file mtimes")
        for line in log:
            print("✅ " + line, file=out)
        if gaps:
            print(f"⚠️ Rehearsed without {len(gaps)} required pins (listed above). Add them before the real "
                  "install.", file=out)
        return dict(work=str(work), log=log)
    finally:
        if keep:
            print(f"Rehearsal kept at {work}", file=out)
        else:
            shutil.rmtree(work, ignore_errors=True)


# --------------------------------------------------------------------------- CLI

def batch_dir_for(plan, private_root):
    root = Path(private_root).resolve() if private_root else (PROJECT / "private").resolve()
    return root / plan["batch"]


def guard_private(batch_dir, volume, fake):
    require(volume != batch_dir and volume not in batch_dir.parents, "Keep the private record off the volume")
    if not fake:
        require((PROJECT / "private").resolve() in batch_dir.parents,
                "For a real volume the record must live under the project's private/ directory")


def shell_path(path):
    rel = os.path.relpath(path)
    return shlex.quote(rel if not rel.startswith("..") else str(path))


def command(action, target, volume, fake, *extra):
    """The exact command line for a follow-up action."""
    words = ["python3", "-B", shell_path(Path(__file__).resolve()), action, shell_path(target),
             "--volume", shell_path(volume)]
    return " ".join(words + (["--fake-volume"] if fake else []) + list(extra))


def install_next_steps(receipt, batch_dir, volume, fake):
    if receipt.get("auto_rollback") == "verified":
        return ["Nothing else is needed. To recheck the device later without writing:",
                "  " + command("verify-restored", batch_dir, volume, fake),
                "After fixing the cause, run the same install command again; this record is archived "
                "automatically."]
    lines = []
    if receipt.get("volume_missing"):
        lines.append(f"The volume {volume} is gone. Reconnect the Kobo and wait for the volume to mount, then:")
    else:
        lines.append("Next:")
    lines += ["  1. Check whether the install is complete (read-only):",
              "     " + command("verify", batch_dir, volume, fake)]
    if UNKNOWN_LIVE in str(receipt.get("auto_rollback")):
        # Plain rollback would refuse for the same reason the auto-rollback did.
        return lines + ["  2. If verify passes, the batch is installed and can stay. If it fails, restore the "
                        "original. The auto-rollback refused because a file matches neither its original nor "
                        "its installed bytes (a torn write), so rollback needs --force. It saves those live "
                        "bytes under displaced-* first:",
                        "     " + command("rollback", batch_dir, volume, fake, "--force")]
    return lines + ["  2. If verify passes, the batch is installed and can stay. If it fails, restore the original:",
                    "     " + command("rollback", batch_dir, volume, fake)]


def gone_steps(action, target, volume, fake):
    """What to do when the volume vanished during an action."""
    head = f"The volume {volume} is no longer available. Reconnect the Kobo and wait for the volume to mount."
    if action == "rollback":
        return [head, "Then run rollback again. It accepts files already restored, still installed or missing:",
                "  " + command("rollback", target, volume, fake)]
    if action in ("verify", "verify-restored"):
        return [head, "Then run it again:", "  " + command(action, target, volume, fake)]
    return [head, "Nothing was written to the device. Then run the same command again."]


def print_rows(rows):
    for rel, row in sorted(rows.items()):
        print(f"{row if row == 'absent' else row['sha256']}\t{'-' if row == 'absent' else row['mode']}\t{rel}")


def cli_verify(volume, batch_dir, fake, accept):
    result = compare_installed(volume, batch_dir, accept)
    print_rows(result["files"])
    for rel, row in sorted(result["verify_only"].items()):
        print(f"{row['sha256']}\t{row['mode']}\t{rel}\t(verify-only)")
    if result["identity_change"]:
        print(f"⚠️ Device identity changed since install (accepted): {result['identity_change']}")
    if result["payload_problems"]:
        try:
            restored = compare_restored(volume, batch_dir, accept)
        except (TransferError, OSError) as error:
            gone_check(volume, error)
            restored = None
        print(f"❌ Payload mismatch in {len(result['payload_problems'])} paths. Nothing was written.",
              file=sys.stderr)
        rolled_back = restored is not None and not restored["payload_problems"]
        shown = result["payload_problems"][:10] if rolled_back else result["payload_problems"]
        for problem in shown:
            print(f"  {problem}", file=sys.stderr)
        if len(shown) < len(result["payload_problems"]):
            print(f"  ... and {len(result['payload_problems']) - len(shown)} more", file=sys.stderr)
        if rolled_back:
            print("The device matches the state saved before install, so this batch is not installed "
                  "(it was rolled back). To confirm that state:", file=sys.stderr)
            print("  " + command("verify-restored", batch_dir, volume, fake), file=sys.stderr)
        else:
            print("To restore the original state:", file=sys.stderr)
            print("  " + command("rollback", batch_dir, volume, fake), file=sys.stderr)
        return 1
    count = f"{len(result['files'])} files"
    if result["verify_only"]:
        count += f", {len(result['verify_only'])} verify-only files"
    if result["sidecar_drift"]:
        print(f"⚠️ Payload verified: {count} and {len(result['created_dirs'])} directories match. AppleDouble (._*) "
              "metadata differs from the record: " + "; ".join(result["sidecar_drift"]) + ". This is macOS "
              "metadata that KOReader ignores; it is no reason to roll back. Nothing was written.")
        return 3
    print(f"✅ Verified {count}, {len(result['created_dirs'])} directories and the AppleDouble state. "
          "Nothing was written.")
    return 0


def cli_verify_restored(volume, batch_dir, accept):
    result = compare_restored(volume, batch_dir, accept)
    print_rows(result["files"])
    if result["identity_change"]:
        print(f"⚠️ Device identity changed since install (accepted): {result['identity_change']}")
    if result["payload_problems"]:
        print(f"❌ The device does not match the state saved before install ({len(result['payload_problems'])} "
              "paths). Nothing was written.", file=sys.stderr)
        for problem in result["payload_problems"]:
            print(f"  {problem}", file=sys.stderr)
        return 1
    if result["sidecar_drift"]:
        print("⚠️ Files match the state saved before install, but AppleDouble (._*) metadata differs: "
              + "; ".join(result["sidecar_drift"]) + ". Nothing was written.")
        return 3
    print(f"✅ The device matches the state saved before install: {len(result['files'])} paths, "
          f"{len(result['removed_dirs'])} created directories absent, AppleDouble state equal. Nothing was written.")
    return 0


def cli_rollback(volume, batch_dir, force, accept):
    receipt = rollback(volume, batch_dir, force, accept)
    print_rows(receipt["readback"]["files"])
    if receipt["displaced"]:
        print(f"Saved {receipt['displaced']['count']} overwritten or deleted live files to "
              f"{receipt['displaced']['directory']}")
    if receipt["no_op"]:
        print(f"✅ Nothing to roll back: the device already matched the state saved before install "
              f"({len(receipt['readback']['files'])} paths). Readback verified; nothing was written to the device.")
        return 0
    for action in receipt["actions"]:
        print(f"  {action}")
    print(f"✅ Rolled back with {len(receipt['actions'])} changes. Readback verified: "
          f"{len(receipt['readback']['files'])} paths match the state saved before install. Volume left mounted.")
    print(MEDIUM_NOTE)
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="action", required=True)

    def volume_args(p):
        p.add_argument("--volume", type=Path, required=True)
        p.add_argument("--fake-volume", action="store_true", help="Volume is a test directory, not /Volumes")

    identity_help = "Allow a changed .kobo/version (same serial and model) or KOReader git-rev"

    p = sub.add_parser("dry-run", help="Preflight only; writes nothing")
    p.add_argument("manifest", type=Path)
    volume_args(p)
    p.add_argument("--accept-unpinned", action="store_true")
    p.add_argument("--source-root", type=Path, help="Default: manifest source_root or the project")
    p.add_argument("--json", action="store_true", help="Print the full report as JSON")

    p = sub.add_parser("install", help="Save preimages, transfer once and read back")
    p.add_argument("manifest", type=Path)
    volume_args(p)
    p.add_argument("--accept-unpinned", action="store_true",
                   help="Allow replacing existing files whose manifest entry has no expect hash")
    p.add_argument("--source-root", type=Path, help="Default: manifest source_root or the project")
    p.add_argument("--private-root", type=Path, help="Default: <project>/private")

    p = sub.add_parser("verify", help="Read-only recheck of an installed batch")
    p.add_argument("batch_dir", type=Path)
    volume_args(p)
    p.add_argument("--accept-identity-change", action="store_true", help=identity_help)

    p = sub.add_parser("verify-restored", help="Read-only check that the device matches its pre-install state")
    p.add_argument("batch_dir", type=Path)
    volume_args(p)
    p.add_argument("--accept-identity-change", action="store_true", help=identity_help)

    p = sub.add_parser("rollback", help="Restore the preimages with readback")
    p.add_argument("batch_dir", type=Path)
    volume_args(p)
    p.add_argument("--force", action="store_true",
                   help="Overwrite live files that match neither state (they are saved first)")
    p.add_argument("--accept-identity-change", action="store_true", help=identity_help)

    p = sub.add_parser("rehearse", help="Full cycle on a temporary clone")
    p.add_argument("manifest", type=Path)
    p.add_argument("--from-volume", type=Path, required=True,
                   help="Read-only source to clone into a temporary fake volume")
    p.add_argument("--accept-unpinned", action="store_true")
    p.add_argument("--source-root", type=Path)
    p.add_argument("--inject-failure-after", type=int, metavar="N",
                   help="Interrupt the install after N writes, then roll back explicitly")
    p.add_argument("--no-appledouble-simulation", action="store_true")
    p.add_argument("--keep", action="store_true", help="Keep the temporary rehearsal directory")
    args = parser.parse_args(argv)
    os.umask(0o077)
    volume = target = None
    fake = getattr(args, "fake_volume", False)
    try:
        if args.action in ("rollback", "verify", "verify-restored"):
            volume = validate_volume(args.volume, fake)
            target = batch_dir = args.batch_dir.resolve(strict=True)
            guard_private(batch_dir, volume, fake)
            if args.action == "verify":
                return cli_verify(volume, batch_dir, fake, args.accept_identity_change)
            if args.action == "verify-restored":
                return cli_verify_restored(volume, batch_dir, args.accept_identity_change)
            return cli_rollback(volume, batch_dir, args.force, args.accept_identity_change)
        if args.action == "rehearse":
            plan = load_manifest(args.manifest, args.source_root)
            source = Path(os.path.abspath(str(args.from_volume)))
            require(source.is_dir(), f"{source} is not a directory")
            rehearse(plan, source, args.accept_unpinned, args.inject_failure_after,
                     args.keep, not args.no_appledouble_simulation)
            return 0
        checked = validate_volume(args.volume, fake)
        plan = load_manifest(args.manifest, args.source_root, real_volume=not fake)
        volume, target = checked, args.manifest
        if args.action == "dry-run":
            pre = preflight(volume, plan, args.accept_unpinned)
            pre["notes"] += git_notes(git_state(plan))
            report = summarize(plan, pre)
            if args.json:
                print(json.dumps(report, indent=2))
            else:
                print_summary(report)
                print("Dry run only: nothing was written." if not pre["problems"] else "❌ Preflight failed.")
            return 1 if pre["problems"] else 0
        batch_dir = batch_dir_for(plan, args.private_root)
        guard_private(batch_dir, volume, fake)
        try:
            receipt = install(volume, plan, batch_dir, args.accept_unpinned)
        except InstallFailed as error:
            print(f"❌ {error}", file=sys.stderr)
            for line in install_next_steps(error.receipt, batch_dir, volume, fake):
                print(line, file=sys.stderr)
            return 1
        print_rows(receipt["readback"]["files"])
        print(f"✅ Installed and read back {len(receipt['readback']['files'])} files "
              f"({len(receipt['readback']['created_dirs'])} new directories"
              + (f", {len(receipt['readback']['verify_only'])} verify-only files confirmed"
                 if receipt["readback"]["verify_only"] else "") + "). Volume left mounted.")
        if receipt.get("previous_attempt"):
            print(f"Earlier attempt archived at {receipt['previous_attempt']['path']}")
        print(MEDIUM_NOTE)
        print(f"Receipts and preimages: {batch_dir}")
        return 0
    except (TransferError, OSError, ValueError, KeyboardInterrupt) as error:
        if isinstance(error, OSError) and volume is not None:
            try:
                gone_check(volume, error)
            except VolumeGone as gone:
                error = gone
        print(f"❌ {type(error).__name__}: {error}", file=sys.stderr)
        if isinstance(error, RecordBlocks) and volume is not None:
            print("  " + command("rollback", error.batch_dir, volume, fake), file=sys.stderr)
        if volume is not None and (isinstance(error, VolumeGone) or volume_missing(volume)):
            for line in gone_steps(args.action, target, volume, fake):
                print(line, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
