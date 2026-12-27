# run-host:
# covers: recovery/kobo-batch-transfer.py
# tier: tools
"""Host tests for recovery/kobo-batch-transfer.py. Fake volumes only; never touches /Volumes.

Run: python3 -B tests/tools/usb-batch-transfer.py
Opt-in FAT-image tests (macOS, hdiutil): KOBO_BATCH_FAT_TEST=1 python3 -B tests/tools/usb-batch-transfer.py
They create and mount a small FAT32 disk image under $TMPDIR and detach it afterwards. Two of them
use the image's mount point itself as the volume, standing in for the external USB disk.

On a fake volume a request to write everything through to the drive does nothing, and the sources
count as outside Git, which they are: the real ones cost most of the time and say nothing about the
transfer. test_r7 counts the requests, and the tests about Git use the real answer."""
import contextlib
import errno
import hashlib
import importlib.util
import io
import json
import os
from pathlib import Path, PurePosixPath
import shlex
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from collections import namedtuple
from unittest import mock

PROJECT = Path(__file__).resolve().parents[2]
TOOL = PROJECT / "recovery" / "kobo-batch-transfer.py"
spec = importlib.util.spec_from_file_location("kobo_batch_transfer", TOOL)
kbt = importlib.util.module_from_spec(spec)
spec.loader.exec_module(kbt)

GIT_STATE = kbt.git_state
VERSION = b"N4181A0000000,4.1.15,6.0.279225,4.1.15,4.1.15,00000000-0000-0000-0000-000000000390\n"
PATCHES = ".adds/koreader/patches"
PLUGIN = ".adds/koreader/plugins/audiobook.koplugin"


def sha(data):
    return hashlib.sha256(data).hexdigest()


def write(path, data, mode=0o700, mtime=None):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    if stat.S_IMODE(path.stat().st_mode) != mode:
        os.chmod(path, mode)  # a FAT volume ignores this (and may add a ._ entry), so only when needed
    if mtime is not None:
        os.utime(path, (mtime, mtime))


class NoDriveSync:
    """The tool's `fcntl` with a full sync that writes nothing through."""
    F_FULLFSYNC = getattr(kbt.fcntl, "F_FULLFSYNC", 51)

    @staticmethod
    def fcntl(fd, command):
        assert command == NoDriveSync.F_FULLFSYNC, command
        return 0


def outside_git(plan):
    """What git_state() finds for a fixture without a repository."""
    return dict(repositories=[], sources_outside_git=sorted(str(entry["source"]) for entry in plan["entries"]))


class Fixture:
    """A source tree, a fake Kobo volume and a private root in one temp directory.

    With vol given (a directory on a mounted FAT image, or its mount point), the volume lives there
    and every file on it uses mode 0700, the only mode macOS reports for FAT."""

    def __init__(self, vol=None):
        self.root = Path(tempfile.mkdtemp(prefix="kbt-test-")).resolve()
        self.patched = [] if vol else [mock.patch.object(kbt, "fcntl", NoDriveSync), mock.patch.object(os, "sync"),
                                       mock.patch.object(kbt, "git_state", outside_git)]
        for patch in self.patched:
            patch.start()
        self.src, self.private = self.root / "src", self.root / "private"
        self.vol = vol or self.root / "vol"
        self.fat = vol is not None
        self.at_mount_root = self.fat and os.path.ismount(self.vol)
        for p in (self.src, self.private):
            p.mkdir()
        self.vol.mkdir(exist_ok=self.at_mount_root)
        v = self.vol
        m = (lambda mode: 0o700) if self.fat else (lambda mode: mode)
        write(v / ".kobo/version", VERSION, 0o700)
        write(v / ".adds/koreader/git-rev", b"v2026.07.1\n", 0o700)
        # Existing file with an AppleDouble sidecar, to be replaced.
        self.panel_old = b"-- old panel\n"
        write(v / PATCHES / "2-kobo-menu-panel.lua", self.panel_old, 0o700, 1_700_000_000)
        write(v / PATCHES / "._2-kobo-menu-panel.lua", b"\x00\x05\x16\x07original sidecar", 0o700, 1_700_000_100)
        # Existing file whose bytes stay the same but whose mode changes.
        self.popup = b"-- popup\n"
        write(v / PATCHES / "KoboPopup.lua", self.popup, m(0o644), 1_700_000_200)
        # Existing file with a byte change and a mode change.
        self.screens_old = b"-- screens old\n"
        write(v / PATCHES / "kobo-menu-screens.lua", self.screens_old, m(0o600), 1_700_000_300)
        # Unrelated neighbours that must stay byte-identical.
        write(v / PATCHES / "unrelated.lua", b"-- leave me\n", 0o700, 1_700_000_400)
        write(v / PATCHES / "._unrelated.lua", b"\x00\x05\x16\x07unrelated sidecar", 0o700)
        self.main_old = b"-- audiobook main old\n"
        write(v / PLUGIN / "main.lua", self.main_old, 0o700, 1_700_000_500)

        s = self.src
        write(s / "patches/2-kobo-menu-panel.lua", b"-- new panel\n", 0o644)
        write(s / "patches/KoboPopup.lua", self.popup, 0o644)
        write(s / "patches/kobo-menu-screens.lua", b"-- screens new\n", 0o644)
        write(s / "patches/kobo-menu-plan.lua", b"-- brand new plan\n", 0o644)
        write(s / "patches/kobo-menu-icons/SOURCE.txt", b"icons\n", 0o644)
        write(s / "patches/kobo-menu-icons/green/grid.svg", b"<svg>g</svg>", 0o644)
        write(s / "patches/kobo-menu-icons/ink/deep/search.svg", b"<svg>s</svg>", 0o644)
        write(s / "patches/kobo-menu-icons/._junk", b"sidecar in source", 0o644)  # skipped
        write(s / "patches/kobo-menu-icons/.DS_Store", b"finder", 0o644)          # skipped
        write(s / "audiobook/main.lua", b"-- audiobook main new\n", 0o644)
        write(s / "audiobook/lib/deep/mini.lua", b"-- nested new\n", 0o644)

        self.manifest = dict(
            batch="menu-redesign-test",
            device=dict(firmware="6.0.279225", model_suffix="390", koreader="v2026.07.1"),
            default_mode="0700",
            files=[
                dict(source="patches/2-kobo-menu-panel.lua", dest=f"{PATCHES}/2-kobo-menu-panel.lua",
                     expect=sha(self.panel_old)),
                dict(source="patches/KoboPopup.lua", dest=f"{PATCHES}/KoboPopup.lua", mode="0700",
                     expect=sha(self.popup)),
                dict(source="patches/kobo-menu-screens.lua", dest=f"{PATCHES}/kobo-menu-screens.lua",
                     mode="0700", expect=sha(self.screens_old)),
                dict(source="patches/kobo-menu-plan.lua", dest=f"{PATCHES}/kobo-menu-plan.lua", expect="absent"),
                dict(source="audiobook/main.lua", dest=f"{PLUGIN}/main.lua", expect=sha(self.main_old)),
                dict(source="audiobook/lib/deep/mini.lua", dest=f"{PLUGIN}/lib/deep/mini.lua", expect="absent"),
            ],
            trees=[dict(source="patches/kobo-menu-icons", dest=f"{PATCHES}/kobo-menu-icons", expect="absent")],
        )
        for item in self.manifest["files"]:
            item["sha256"] = sha((self.src / item["source"]).read_bytes())
        icons = self.src / "patches/kobo-menu-icons"
        self.manifest["trees"][0]["sha256"] = {
            rel: sha((icons / rel).read_bytes()) for rel in ("SOURCE.txt", "green/grid.svg", "ink/deep/search.svg")}
        self.write_manifest()
        if self.fat:
            os.sync()

    def write_manifest(self):
        self.manifest_path = self.root / "manifest.json"
        self.manifest_path.write_text(json.dumps(self.manifest, indent=2))

    def plan(self):
        self.write_manifest()
        return kbt.load_manifest(self.manifest_path, self.src)

    @property
    def batch_dir(self):
        return self.private / self.manifest["batch"]

    def use_git(self):
        """The sources of this fixture are in a real repository."""
        kbt.git_state = GIT_STATE

    def cleanup(self):
        for patch in self.patched:
            patch.stop()
        shutil.rmtree(self.root, ignore_errors=True)
        if self.at_mount_root:
            # Empty the image but keep its mount point.
            for name in os.listdir(self.vol):
                if name in (".adds", ".kobo"):
                    shutil.rmtree(self.vol / name, ignore_errors=True)
                elif name.startswith("._") and name.endswith((".adds", ".kobo")):
                    (self.vol / name).unlink(missing_ok=True)
        elif self.fat:
            shutil.rmtree(self.vol, ignore_errors=True)


def simulate_macos(path, count):
    kbt.appledouble_simulator(path, count)


class BatchTransferTest(unittest.TestCase):
    def setUp(self):
        self.fx = Fixture()
        self.initial = kbt.tree_snapshot(self.fx.vol)

    def tearDown(self):
        self.fx.cleanup()

    def assertPristine(self):
        after = kbt.tree_snapshot(self.fx.vol)
        diff = sorted(k for k in set(after) | set(self.initial) if after.get(k) != self.initial.get(k))
        self.assertEqual(diff, [], "volume differs from the initial snapshot")

    # ------------------------------------------------------------ manifest
    def test_manifest_expands_tree_and_skips_metadata(self):
        plan = self.fx.plan()
        dests = sorted(str(e["dest"]) for e in plan["entries"])
        self.assertIn(f"{PATCHES}/kobo-menu-icons/ink/deep/search.svg", dests)
        self.assertFalse(any("._" in d or ".DS_Store" in d for d in dests))
        self.assertEqual(len(dests), 9)

    def test_manifest_rejects_unsafe_destinations(self):
        for bad in ("/abs/x.lua", ".adds/../x.lua", "outside/x.lua", f"{PATCHES}/._x.lua"):
            self.fx.manifest["files"][0]["dest"] = bad
            with self.assertRaises(kbt.TransferError, msg=bad):
                self.fx.plan()

    def test_manifest_rejects_case_duplicate(self):
        self.fx.manifest["files"].append(dict(source="patches/kobo-menu-plan.lua",
                                              dest=f"{PATCHES}/Kobo-Menu-Plan.lua"))
        with self.assertRaises(kbt.TransferError):
            self.fx.plan()

    def test_source_hash_pin(self):
        self.fx.manifest["files"][3]["sha256"] = "0" * 64
        with self.assertRaises(kbt.TransferError):
            self.fx.plan()

    # ------------------------------------------------------------ preflight / dry-run
    def test_dry_run_reports_and_writes_nothing(self):
        plan = self.fx.plan()
        pre = kbt.preflight(self.fx.vol, plan)
        self.assertEqual(pre["problems"], [])
        report = kbt.summarize(plan, pre)
        actions = {r["dest"].rsplit("/", 1)[1]: (r["action"], r["before_mode"], r["after_mode"]) for r in report["files"]}
        self.assertEqual(actions["KoboPopup.lua"], ("replace", "0644", "0700"))
        self.assertEqual(actions["kobo-menu-screens.lua"], ("replace", "0600", "0700"))
        self.assertEqual(actions["mini.lua"][0], "create")
        # Shallowest first, so install creates parents before children.
        self.assertEqual(report["create_dirs"], [
            f"{PATCHES}/kobo-menu-icons", f"{PATCHES}/kobo-menu-icons/green", f"{PATCHES}/kobo-menu-icons/ink",
            f"{PLUGIN}/lib", f"{PATCHES}/kobo-menu-icons/ink/deep", f"{PLUGIN}/lib/deep"])
        self.assertIn(f"{PATCHES}/._2-kobo-menu-panel.lua", report["appledouble"])
        self.assertPristine()
        self.assertFalse(self.fx.batch_dir.exists())

    def test_unexpected_existing_file(self):
        write(self.fx.vol / PATCHES / "kobo-menu-plan.lua", b"surprise")
        plan = self.fx.plan()
        pre = kbt.preflight(self.fx.vol, plan)
        self.assertTrue(any("expected absent" in p for p in pre["problems"]))
        with self.assertRaises(kbt.TransferError):
            kbt.install(self.fx.vol, plan, self.fx.batch_dir)
        self.assertFalse(self.fx.batch_dir.exists())

    def test_unexpected_file_in_existing_tree(self):
        self.fx.manifest["trees"][0]["expect"] = "any"
        write(self.fx.vol / PATCHES / "kobo-menu-icons/green/stale.svg", b"old")
        pre = kbt.preflight(self.fx.vol, self.fx.plan(), accept_unpinned=True)
        self.assertTrue(any("stale.svg: unexpected existing file" in p for p in pre["problems"]))

    def test_pinned_hash_mismatch(self):
        write(self.fx.vol / PLUGIN / "main.lua", b"-- drifted\n", 0o700)
        pre = kbt.preflight(self.fx.vol, self.fx.plan())
        self.assertTrue(any("main.lua: expected sha256" in p for p in pre["problems"]))

    def test_unpinned_existing_requires_flag(self):
        del self.fx.manifest["files"][4]["expect"]
        plan = self.fx.plan()
        self.assertTrue(any("not pinned" in p for p in kbt.preflight(self.fx.vol, plan)["problems"]))
        self.assertEqual(kbt.preflight(self.fx.vol, plan, accept_unpinned=True)["problems"], [])

    def test_insufficient_space(self):
        Usage = namedtuple("Usage", "total used free")
        pre = kbt.preflight(self.fx.vol, self.fx.plan(), disk_usage=lambda _p: Usage(10, 10, 1000))
        self.assertTrue(any("Not enough free space" in p for p in pre["problems"]))

    def test_case_only_collision(self):
        os.rename(self.fx.vol / PATCHES / "unrelated.lua", self.fx.vol / PATCHES / "Kobo-Menu-Plan.lua")
        with self.assertRaises(kbt.TransferError):
            kbt.preflight(self.fx.vol, self.fx.plan())

    def test_symlink_in_path_refused(self):
        os.symlink(self.fx.root, self.fx.vol / PLUGIN / "lib")
        with self.assertRaises(kbt.TransferError):
            kbt.preflight(self.fx.vol, self.fx.plan())

    def test_wrong_device_refused(self):
        write(self.fx.vol / ".adds/koreader/git-rev", b"v2026.08\n")
        with self.assertRaises(kbt.TransferError):
            kbt.preflight(self.fx.vol, self.fx.plan())

    def test_leftover_temp_file_flagged(self):
        write(self.fx.vol / PATCHES / (kbt.TEMP_PREFIX + "abc"), b"x")
        self.assertTrue(any("Leftover" in p for p in kbt.preflight(self.fx.vol, self.fx.plan())["problems"]))

    def test_fake_volume_guard_rejects_volumes_before_access(self):
        with self.assertRaises(kbt.TransferError):
            kbt.validate_volume(Path("/Volumes/KoboBatchTestDoesNotExist"), fake=True)

    # ------------------------------------------------------------ install / rollback
    def test_install_readback_and_exact_rollback(self):
        plan = self.fx.plan()
        receipt = kbt.install(self.fx.vol, plan, self.fx.batch_dir, hooks=dict(after_write=simulate_macos))
        self.assertEqual(receipt["status"], "installed")
        vol = self.fx.vol
        self.assertEqual((vol / PATCHES / "2-kobo-menu-panel.lua").read_bytes(), b"-- new panel\n")
        self.assertEqual(stat.S_IMODE((vol / PATCHES / "KoboPopup.lua").stat().st_mode), 0o700)
        self.assertEqual(stat.S_IMODE((vol / PATCHES / "kobo-menu-screens.lua").stat().st_mode), 0o700)
        self.assertEqual(stat.S_IMODE((vol / PATCHES / "2-kobo-menu-panel.lua").stat().st_mode), 0o700)
        self.assertEqual((vol / PATCHES / "kobo-menu-icons/ink/deep/search.svg").read_bytes(), b"<svg>s</svg>")
        self.assertEqual((vol / PLUGIN / "lib/deep/mini.lua").read_bytes(), b"-- nested new\n")
        # Original sidecar preserved, all simulated sidecars cleaned.
        self.assertEqual((vol / PATCHES / "._2-kobo-menu-panel.lua").read_bytes(), b"\x00\x05\x16\x07original sidecar")
        leftovers = [str(p.relative_to(vol)) for p in vol.rglob("._*")]
        self.assertEqual(sorted(leftovers), [f"{PATCHES}/._2-kobo-menu-panel.lua", f"{PATCHES}/._unrelated.lua"])
        # Private record.
        b = self.fx.batch_dir
        self.assertEqual(stat.S_IMODE(b.stat().st_mode), 0o700)
        pre = json.loads((b / "preimage.json").read_text())
        self.assertEqual(pre["files"][f"{PATCHES}/KoboPopup.lua"]["mode"], "0644")
        self.assertEqual(pre["files"][f"{PLUGIN}/lib/deep/mini.lua"], {"state": "absent"})
        self.assertIn(f"{PLUGIN}/lib", pre["absent_dirs"])
        self.assertEqual((b / "preimage/appledouble" / PATCHES / "._2-kobo-menu-panel.lua").read_bytes(),
                         b"\x00\x05\x16\x07original sidecar")
        self.assertEqual(json.loads((b / "install-receipt.json").read_text())["status"], "installed")
        # Rollback is exact, including modes, file mtimes and sidecars.
        kbt.rollback(vol, b)
        self.assertPristine()
        self.assertEqual(len(list(b.glob("rollback-receipt-*.json"))), 1)
        # Second rollback is a verified no-op.
        kbt.rollback(vol, b)
        self.assertPristine()

    def test_install_refuses_existing_batch_dir(self):
        self.fx.batch_dir.mkdir(parents=True)
        with self.assertRaises(kbt.TransferError):
            kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        self.assertPristine()

    def test_interrupted_install_then_explicit_rollback(self):
        def fail_midway(path, count):
            simulate_macos(path, count)
            if count == 4:
                raise kbt.InjectedFailure("cable pulled")
        with self.assertRaises(kbt.InstallFailed) as ctx:
            kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir, auto_rollback=False,
                        hooks=dict(after_write=fail_midway))
        self.assertIsInstance(ctx.exception.cause, kbt.InjectedFailure)
        self.assertIn("Auto-rollback was disabled", str(ctx.exception))
        self.assertNotEqual(kbt.tree_snapshot(self.fx.vol), self.initial)
        self.assertEqual(json.loads((self.fx.batch_dir / "install-receipt.json").read_text())["status"], "failed")
        kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertPristine()

    def test_interrupted_install_auto_rollback(self):
        def fail_midway(path, count):
            simulate_macos(path, count)
            if count == 7:
                raise kbt.InjectedFailure("cable pulled")
        with self.assertRaises(kbt.InstallFailed) as ctx:
            kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir, hooks=dict(after_write=fail_midway))
        self.assertIn("Auto-rollback verified", str(ctx.exception))
        self.assertIn(str(self.fx.batch_dir), str(ctx.exception))
        self.assertPristine()
        receipt = json.loads((self.fx.batch_dir / "install-receipt.json").read_text())
        self.assertEqual(receipt["auto_rollback"], "verified")

    def test_interrupted_with_leftover_temp_file(self):
        real = kbt.put_file
        calls = []
        def crash_after_stage(path, data, mode, times=None):
            calls.append(path)
            if len(calls) == 3:
                write(path.with_name(kbt.TEMP_PREFIX + "deadbeef"), data[:3])
                raise kbt.InjectedFailure("crash while staging")
            return real(path, data, mode, times)
        kbt.put_file = crash_after_stage
        try:
            with self.assertRaises(kbt.InstallFailed):
                kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir, auto_rollback=False)
        finally:
            kbt.put_file = real
        kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertPristine()

    def test_install_overwrites_existing_files_in_place(self):
        """A replaced file keeps its directory entry: no temporary file, no rename.

        On FAT every new entry needs an 8.3 alias, and macOS can hand out one that is already taken;
        the Kobo's fsck then renames the file to FSCK0000.NNN without its long name."""
        replaced = [PurePosixPath(PATCHES) / "2-kobo-menu-panel.lua", PurePosixPath(PATCHES) / "kobo-menu-screens.lua",
                    PurePosixPath(PLUGIN) / "main.lua"]
        before = {rel: os.lstat(self.fx.vol / rel).st_ino for rel in replaced}
        renames, real_replace, real_rename = [], os.replace, os.rename
        def guarded(real):
            def call(src, dst, *args, **kwargs):
                if any(Path(p).resolve().is_relative_to(self.fx.vol) for p in (src, dst)):
                    renames.append((src, dst))
                return real(src, dst, *args, **kwargs)
            return call
        with mock.patch.object(kbt.os, "replace", guarded(real_replace)), \
                mock.patch.object(kbt.os, "rename", guarded(real_rename)):
            kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        self.assertEqual(renames, [])
        self.assertEqual({rel: os.lstat(self.fx.vol / rel).st_ino for rel in replaced}, before)
        self.assertEqual((self.fx.vol / PATCHES / "2-kobo-menu-panel.lua").read_bytes(), b"-- new panel\n")
        self.assertEqual(kbt.stray_temps(self.fx.vol, [PurePosixPath(PATCHES), PurePosixPath(PLUGIN)]), [])
        kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertEqual({rel: os.lstat(self.fx.vol / rel).st_ino for rel in replaced}, before)
        self.assertPristine()

    def test_put_file_truncates_longer_content_and_creates_missing_file(self):
        target = self.fx.vol / PATCHES / "unrelated.lua"
        inode = os.lstat(target).st_ino
        kbt.put_file(target, b"x", 0o700)
        self.assertEqual(target.read_bytes(), b"x")
        self.assertEqual(os.lstat(target).st_ino, inode)
        fresh = self.fx.vol / PATCHES / "fresh.lua"
        kbt.put_file(fresh, b"-- fresh\n", 0o700)
        self.assertEqual(fresh.read_bytes(), b"-- fresh\n")
        self.assertEqual(stat.S_IMODE(os.lstat(fresh).st_mode), 0o700)
        os.symlink("unrelated.lua", self.fx.vol / PATCHES / "link.lua")
        with self.assertRaises(kbt.TransferError):
            kbt.put_file(self.fx.vol / PATCHES / "link.lua", b"no", 0o700)
        self.assertEqual(target.read_bytes(), b"x")

    def test_verify_names_a_file_the_kobo_fsck_renamed(self):
        common = self.cli_ready()
        code, out, err = self.main("install", self.fx.manifest_path, *common, "--private-root", self.fx.private)
        self.assertEqual(code, 0, out + err)
        # What dosfsck does to the second of two entries with the same 8.3 alias.
        os.rename(self.fx.vol / PATCHES / "kobo-menu-screens.lua", self.fx.vol / PATCHES / "FSCK0000.001")
        code, out, err = self.main("verify", self.fx.batch_dir, *common)
        self.assertEqual(code, 1, out + err)
        self.assertIn(f"{PATCHES}/kobo-menu-screens.lua: missing", err)
        self.assertIn(f"{PATCHES}/FSCK0000.001", err)
        self.assertIn("fsck", err)

    def test_rollback_refuses_unknown_live_state(self):
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        write(self.fx.vol / PLUGIN / "main.lua", b"-- edited on device later\n")
        with self.assertRaises(kbt.TransferError):
            kbt.rollback(self.fx.vol, self.fx.batch_dir)
        kbt.rollback(self.fx.vol, self.fx.batch_dir, force=True)
        self.assertPristine()

    def test_rollback_keeps_foreign_files_in_created_dirs(self):
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        write(self.fx.vol / PLUGIN / "lib/deep/user-note.txt", b"mine")
        with self.assertRaises(kbt.TransferError):
            kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertEqual((self.fx.vol / PLUGIN / "lib/deep/user-note.txt").read_bytes(), b"mine")

    def test_rollback_detects_corrupt_preimage(self):
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        saved = self.fx.batch_dir / "preimage/files" / PLUGIN / "main.lua"
        os.chmod(saved, 0o600)
        saved.write_bytes(b"tampered")
        with self.assertRaises(kbt.TransferError):
            kbt.rollback(self.fx.vol, self.fx.batch_dir)

    def test_install_detects_mode_that_does_not_stick(self):
        real = os.chmod
        def fat_chmod(path, mode, *a, **k):  # FAT ignores chmod on the volume
            if str(self.fx.vol) in str(path):
                return None
            return real(path, mode, *a, **k)
        kbt.os.chmod = fat_chmod
        try:
            with self.assertRaises(kbt.TransferError) as ctx:
                kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir, auto_rollback=False)
        finally:
            kbt.os.chmod = real
        self.assertIn("mode", str(ctx.exception))
        kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertPristine()

    # ------------------------------------------------------------ review regressions (b7775d7)
    def test_r1_unicode_normalization_collision(self):
        nfd, nfc = "café.lua", "café.lua"
        write(self.fx.vol / PATCHES / nfd, b"precious")
        if nfc in os.listdir(self.fx.vol / PATCHES):
            self.skipTest("filesystem normalizes names on create")
        with self.assertRaises(kbt.TransferError) as ctx:
            kbt.exact_name_exists(self.fx.vol / PATCHES, nfc)
        self.assertIn("normalization", str(ctx.exception))
        # Manifests may not name non-ASCII destinations at all.
        self.fx.manifest["files"][3]["dest"] = f"{PATCHES}/{nfc}"
        with self.assertRaises(kbt.TransferError) as ctx:
            self.fx.plan()
        self.assertIn("non-ASCII", str(ctx.exception))

    def test_r1_casefold_lookalike_collision_in_preflight(self):
        # U+212A KELVIN SIGN normalizes and casefolds to ASCII "k".
        write(self.fx.vol / PATCHES / "Kobo-menu-plan.lua", b"precious")
        with self.assertRaises(kbt.TransferError):
            kbt.preflight(self.fx.vol, self.fx.plan())
        self.assertEqual((self.fx.vol / PATCHES / "Kobo-menu-plan.lua").read_bytes(), b"precious")

    def test_r2_directory_prefix_in_two_cases_rejected(self):
        self.fx.manifest["files"] += [
            dict(source="patches/kobo-menu-plan.lua", dest=f"{PATCHES}/newdir/a.lua", expect="absent"),
            dict(source="patches/kobo-menu-plan.lua", dest=f"{PATCHES}/NewDir/b.lua", expect="absent")]
        with self.assertRaises(kbt.TransferError) as ctx:
            self.fx.plan()
        self.assertIn("more than one case", str(ctx.exception))
        self.assertPristine()

    def test_r3_force_rollback_saves_displaced_live_data(self):
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        write(self.fx.vol / PLUGIN / "main.lua", b"-- edited later\n", 0o640)
        write(self.fx.vol / PLUGIN / "lib/deep/mini.lua", b"-- also edited\n", 0o700)
        receipt = kbt.rollback(self.fx.vol, self.fx.batch_dir, force=True)
        self.assertPristine()
        root = Path(receipt["displaced"]["directory"])
        records = {r["path"]: r for r in json.loads((root / "displaced.json").read_text())}
        self.assertEqual((root / "files" / PLUGIN / "main.lua").read_bytes(), b"-- edited later\n")
        self.assertEqual(records[f"{PLUGIN}/main.lua"]["mode"], "0640")
        self.assertEqual((root / "files" / PLUGIN / "lib/deep/mini.lua").read_bytes(), b"-- also edited\n")
        self.assertTrue(receipt["forced"])

    def test_r4_sidecars_of_foreign_files_survive_in_created_dirs(self):
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        deep = self.fx.vol / PLUGIN / "lib/deep"
        write(deep / "user-note.txt", b"mine")
        write(deep / "._user-note.txt", b"its metadata")
        with self.assertRaises(kbt.TransferError):
            kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertEqual((deep / "._user-note.txt").read_bytes(), b"its metadata")
        self.assertEqual((deep / "user-note.txt").read_bytes(), b"mine")
        self.assertFalse((deep / "mini.lua").exists())
        self.assertFalse((self.fx.vol / PATCHES / "kobo-menu-icons").exists())

    def test_r4_changed_and_added_sidecars_in_existing_dirs_are_saved(self):
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        side = self.fx.vol / PATCHES / "._2-kobo-menu-panel.lua"
        write(side, b"changed after install")
        write(self.fx.vol / PATCHES / "._unrelated-new.lua", b"added after install")
        receipt = kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertPristine()
        root = Path(receipt["displaced"]["directory"])
        self.assertEqual((root / "files" / PATCHES / "._2-kobo-menu-panel.lua").read_bytes(),
                         b"changed after install")
        self.assertEqual((root / "files" / PATCHES / "._unrelated-new.lua").read_bytes(), b"added after install")

    def test_r5_refused_rollback_still_restores_appledouble(self):
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        write(self.fx.vol / PATCHES / "._2-kobo-menu-panel.lua", b"changed after install")
        write(self.fx.vol / PATCHES / "._junk", b"new")
        write(self.fx.vol / PLUGIN / "lib/deep/user-note.txt", b"mine")
        with self.assertRaises(kbt.TransferError):
            kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertEqual((self.fx.vol / PATCHES / "._2-kobo-menu-panel.lua").read_bytes(),
                         b"\x00\x05\x16\x07original sidecar")
        self.assertFalse((self.fx.vol / PATCHES / "._junk").exists())
        receipts = [json.loads(p.read_text()) for p in self.fx.batch_dir.glob("rollback-receipt-*.json")]
        self.assertEqual([r["status"] for r in receipts], ["incomplete"])
        # Once the foreign file is moved away, a second rollback finishes exactly.
        os.unlink(self.fx.vol / PLUGIN / "lib/deep/user-note.txt")
        kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertPristine()

    def test_r6_identity_change_requires_flag_and_same_serial(self):
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        version = self.fx.vol / ".kobo/version"
        original_times = (version.stat().st_atime_ns, version.stat().st_mtime_ns)
        version.write_bytes(VERSION.replace(b"6.0.279225", b"6.1.300000"))
        with self.assertRaises(kbt.TransferError):
            kbt.rollback(self.fx.vol, self.fx.batch_dir, force=True)
        version.write_bytes(VERSION.replace(b"N4181A0000000", b"N9999Z9999999").replace(b"6.0.279225", b"6.1.3"))
        with self.assertRaises(kbt.TransferError) as ctx:
            kbt.rollback(self.fx.vol, self.fx.batch_dir, accept_identity_change=True)
        self.assertIn("Different device", str(ctx.exception))
        version.write_bytes(VERSION.replace(b"6.0.279225", b"6.1.300000"))
        receipt = kbt.rollback(self.fx.vol, self.fx.batch_dir, accept_identity_change=True)
        self.assertEqual(receipt["identity_change"]["kobo_version"]["to"]["firmware"], "6.1.300000")
        self.assertEqual(receipt["identity_change"]["kobo_version"]["from"]["firmware"], "6.0.279225")
        version.write_bytes(VERSION)
        os.utime(version, ns=original_times)
        self.assertPristine()

    def test_r7_full_fsync_used_with_fallback(self):
        calls = []
        class FakeFcntl:
            F_FULLFSYNC = 51
            @staticmethod
            def fcntl(fd, command):
                calls.append(command)
                return 0
        with mock.patch.object(kbt, "fcntl", FakeFcntl):
            kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        self.assertGreater(calls.count(51), 20)  # files, directories and the private record
        class NoFullSync:
            pass
        with mock.patch.object(kbt, "fcntl", NoFullSync):
            kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertPristine()
        receipt = json.loads((self.fx.batch_dir / "install-receipt.json").read_text())
        self.assertIn("eject, reconnect", receipt["note"])

    def test_every_written_file_is_written_through_to_the_drive(self):
        # What the tool asks for, in order: a full sync names the file or folder of the volume and what it
        # holds by then; os.sync() comes with what the whole volume holds.
        fx, asked = self.fx, []
        plan = fx.plan()
        new = {str(entry["dest"]): sha(entry["data"]) for entry in plan["entries"]}

        def holds():
            return {rel: sha((fx.vol / rel).read_bytes()) for rel in new if (fx.vol / rel).is_file()}

        class Drive(NoDriveSync):
            @staticmethod
            def fcntl(fd, command):
                info = os.fstat(fd)
                for rel in {*new, *(str(Path(rel).parent) for rel in new)}:
                    path = fx.vol / rel
                    if path.exists() and os.path.samestat(path.stat(), info):
                        asked.append((rel, sha(path.read_bytes()) if path.is_file() else "folder"))
                return 0

        old = holds()
        with mock.patch.object(kbt, "fcntl", Drive), mock.patch.object(os, "sync", lambda: asked.append(holds())):
            kbt.install(fx.vol, plan, fx.batch_dir)
            transfer, asked[:] = list(asked), []
            kbt.rollback(fx.vol, fx.batch_dir)
        self.assertEqual(transfer[0], old, "the saved files are on the drive before the first write")
        self.assertEqual(transfer[-1], new, "the whole transfer is")
        self.assertEqual([item for item in transfer if isinstance(item, tuple) and item[1] != "folder"],
                         [(str(entry["dest"]), sha(entry["data"])) for entry in plan["entries"]
                          if old.get(str(entry["dest"])) != sha(entry["data"])], "each written file once")
        for rel in (rel for rel in new if old.get(rel) != new[rel]):
            self.assertEqual(transfer[transfer.index((rel, new[rel])) + 1], (str(Path(rel).parent), "folder"), rel)
        self.assertEqual({item for item in asked if isinstance(item, tuple) and item[1] != "folder"},
                         {(rel, data) for rel, data in old.items() if data != new[rel]}, "each file put back")
        self.assertEqual(asked[-1], old)
        self.assertPristine()

    def test_a_full_sync_is_a_real_one(self):
        # No stand-in: the tool's own call to the system, on one small file.
        for patch in self.fx.patched:
            patch.stop()
        self.fx.patched = []
        fd = os.open(self.fx.root / "one", os.O_WRONLY | os.O_CREAT)
        os.write(fd, b"one")
        kbt.full_fsync(fd)
        os.close(fd)
        with self.assertRaises(OSError):  # the system answers, not a stand-in
            kbt.full_fsync(fd)

    def test_r8_destination_validation(self):
        for bad in (f"{PATCHES}/x.lua/", ".adds", ".adds/", f"{PATCHES}/a?.lua", f"{PATCHES}/a:b.lua",
                    f"{PATCHES}/a*.lua", f"{PATCHES}/a\".lua", f"{PATCHES}/a<.lua", f"{PATCHES}/a>.lua",
                    f"{PATCHES}/a|.lua", f"{PATCHES}/trailing.", f"{PATCHES}/trailing ", f"{PATCHES}/tab\t.lua"):
            self.fx.manifest["files"][3]["dest"] = bad
            with self.assertRaises(kbt.TransferError, msg=bad):
                self.fx.plan()

    def test_r8_tree_skips_hidden_unless_listed(self):
        icons = self.fx.src / "patches/kobo-menu-icons"
        write(icons / ".gitignore", b"*.tmp\n")
        write(icons / ".git/HEAD", b"ref: x\n")
        write(icons / "green/.hidden.svg", b"<svg/>")
        plan = self.fx.plan()
        dests = {str(e["dest"]) for e in plan["entries"]}
        self.assertFalse(any("/." in d.split(".adds", 1)[1] for d in dests), dests)
        self.assertIn("patches/kobo-menu-icons/.gitignore", plan["skipped"])
        self.assertIn("patches/kobo-menu-icons/.git/", plan["skipped"])
        self.fx.manifest["files"].append(dict(source="patches/kobo-menu-icons/.gitignore",
                                              dest=f"{PATCHES}/kobo-menu-icons/.gitignore", expect="absent"))
        dests = {str(e["dest"]) for e in self.fx.plan()["entries"]}
        self.assertIn(f"{PATCHES}/kobo-menu-icons/.gitignore", dests)

    def test_r8_cli_rejects_inapplicable_options(self):
        fx = self.fx
        fx.manifest["source_root"] = str(fx.src)
        fx.write_manifest()
        for args in (["install", fx.manifest_path, "--volume", fx.vol, "--fake-volume", "--json"],
                     ["dry-run", fx.manifest_path, "--volume", fx.vol, "--fake-volume", "--private-root", fx.private],
                     ["rollback", fx.batch_dir, "--volume", fx.vol, "--fake-volume", "--accept-unpinned"],
                     ["verify", fx.batch_dir, "--volume", fx.vol, "--fake-volume", "--force"],
                     ["rehearse", fx.manifest_path, "--from-volume", fx.vol, "--force"]):
            r = self.run_cli(*args)
            self.assertEqual(r.returncode, 2, (args, r.stderr))
        self.assertPristine()

    def test_r8_cli_verify_is_read_only(self):
        fx = self.fx
        fx.manifest["source_root"] = str(fx.src)
        fx.write_manifest()
        common = ["--volume", fx.vol, "--fake-volume"]
        r = self.run_cli("install", fx.manifest_path, *common, "--private-root", fx.private)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("eject, reconnect", r.stdout)
        before_vol, before_rec = kbt.tree_snapshot(fx.vol), kbt.tree_snapshot(fx.batch_dir)
        r = self.run_cli("verify", fx.batch_dir, *common)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("Nothing was written", r.stdout)
        self.assertEqual(kbt.tree_snapshot(fx.vol), before_vol)
        self.assertEqual(kbt.tree_snapshot(fx.batch_dir), before_rec)
        write(fx.vol / PLUGIN / "lib/deep/mini.lua", b"-- corrupted\n")
        r = self.run_cli("verify", fx.batch_dir, *common)
        self.assertEqual(r.returncode, 1)
        self.assertIn("mismatch", r.stderr)

    # ------------------------------------------------------------ review regressions (second recheck)
    def test_ra_koreader_update_after_install(self):
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        rev = self.fx.vol / ".adds/koreader/git-rev"
        times = (rev.stat().st_atime_ns, rev.stat().st_mtime_ns)
        rev.write_bytes(b"v2026.09\n")
        with self.assertRaises(kbt.TransferError):
            kbt.verify_installed(self.fx.vol, self.fx.batch_dir)
        with self.assertRaises(kbt.TransferError):
            kbt.rollback(self.fx.vol, self.fx.batch_dir, force=True)
        result = kbt.verify_installed(self.fx.vol, self.fx.batch_dir, accept_identity_change=True)
        self.assertIn("koreader_git_rev", result["identity_change"])
        receipt = kbt.rollback(self.fx.vol, self.fx.batch_dir, accept_identity_change=True)
        self.assertIn("koreader_git_rev", receipt["identity_change"])
        rev.write_bytes(b"v2026.07.1\n")
        os.utime(rev, ns=times)
        self.assertPristine()

    def test_ra_batch_that_ships_git_rev(self):
        write(self.fx.src / "koreader/git-rev", b"v2026.09\n", 0o644)
        self.fx.manifest["files"].append(dict(source="koreader/git-rev", dest=".adds/koreader/git-rev",
                                              expect=sha(b"v2026.07.1\n")))
        receipt = kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        self.assertEqual(receipt["status"], "installed")
        self.assertIsNone(receipt["readback"]["identity_change"])
        kbt.verify_installed(self.fx.vol, self.fx.batch_dir)
        kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertPristine()

    def test_ra_batch_that_ships_git_rev_auto_rollback(self):
        write(self.fx.src / "koreader/git-rev", b"v2026.09\n", 0o644)
        self.fx.manifest["files"].append(dict(source="koreader/git-rev", dest=".adds/koreader/git-rev",
                                              expect=sha(b"v2026.07.1\n")))
        def fail_late(path, count):
            if count == 9:
                raise kbt.InjectedFailure("late failure")
        with self.assertRaises(kbt.InstallFailed):
            kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir, hooks=dict(after_write=fail_late))
        receipt = json.loads((self.fx.batch_dir / "install-receipt.json").read_text())
        self.assertEqual(receipt["auto_rollback"], "verified")
        self.assertPristine()

    def test_rb_volume_root_tracks_only_adds_sidecar(self):
        root_side = self.fx.vol / "._.Trashes"
        write(root_side, b"macOS trash metadata")
        self.initial = kbt.tree_snapshot(self.fx.vol)
        self.fx.manifest["files"].append(dict(source="patches/kobo-menu-plan.lua", dest=".adds/kobo-batch-note.lua",
                                              expect="absent"))
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        pre = json.loads((self.fx.batch_dir / "preimage.json").read_text())
        self.assertNotIn("._.Trashes", pre["appledouble"])
        times = (root_side.stat().st_atime_ns, root_side.stat().st_mtime_ns)
        root_side.write_bytes(b"macOS rewrote this meanwhile")
        kbt.verify_installed(self.fx.vol, self.fx.batch_dir)
        kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertEqual(root_side.read_bytes(), b"macOS rewrote this meanwhile")
        root_side.write_bytes(b"macOS trash metadata")
        os.utime(root_side, ns=times)
        self.assertPristine()

    def test_rb_new_root_adds_sidecar_is_cleaned(self):
        self.fx.manifest["files"].append(dict(source="patches/kobo-menu-plan.lua", dest=".adds/kobo-batch-note.lua",
                                              expect="absent"))
        def sidecar(path, count):
            write(self.fx.vol / "._.adds", b"macOS folder metadata")
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir, hooks=dict(after_write=sidecar))
        self.assertFalse((self.fx.vol / "._.adds").exists())
        kbt.verify_installed(self.fx.vol, self.fx.batch_dir)
        write(self.fx.vol / "._.adds", b"macOS folder metadata")
        kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertPristine()

    def test_volume_without_kobo_version_refused(self):
        (self.fx.vol / ".kobo" / "version").unlink()
        with self.assertRaises(kbt.TransferError):
            kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)

    def test_rc_short_name_reserved_and_long_names(self):
        for bad in ("PROGRA~1", "kobo~2.lua", "CON", "con.lua", "Prn.txt", "aux", "NUL.lua.bak",
                    "COM1", "com9.lua", "LPT1.svg", "lpt9", "x" * 256):
            self.fx.manifest["files"][3]["dest"] = f"{PATCHES}/{bad}"
            with self.assertRaises(kbt.TransferError, msg=bad):
                self.fx.plan()
        for good in ("COM10.lua", "console.lua", "a~b.lua", "x" * 255):
            self.fx.manifest["files"][3]["dest"] = f"{PATCHES}/{good}"
            self.fx.plan()

    def test_rc_dotless_and_dotted_i_lookalikes_collide(self):
        self.fx.manifest["files"].append(dict(source="patches/kobo-menu-plan.lua", dest=f"{PATCHES}/kobo-mini.lua",
                                              expect="absent"))
        for lookalike in ("kobo-mını.lua", "KOBO-MİNİ.lua", "kobo-míni.lua"):
            path = self.fx.vol / PATCHES / lookalike
            write(path, b"precious")
            with self.assertRaises(kbt.TransferError, msg=lookalike):
                kbt.preflight(self.fx.vol, self.fx.plan())
            self.assertEqual(path.read_bytes(), b"precious")
            os.unlink(path)

    # ------------------------------------------------------------ CLI
    def run_cli(self, *args):
        return subprocess.run([sys.executable, "-B", str(TOOL), *map(str, args)], capture_output=True, text=True)

    def test_cli_dry_run_install_rollback(self):
        fx = self.fx
        fx.manifest["source_root"] = str(fx.src)
        fx.write_manifest()
        common = ["--volume", fx.vol, "--fake-volume"]
        r = self.run_cli("dry-run", fx.manifest_path, *common)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("Dry run only", r.stdout)
        self.assertPristine()
        r = self.run_cli("install", fx.manifest_path, *common, "--private-root", fx.private)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        r = self.run_cli("install", fx.manifest_path, *common, "--private-root", fx.private)
        self.assertNotEqual(r.returncode, 0)
        r = self.run_cli("rollback", fx.batch_dir, *common)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertPristine()

    def test_cli_rehearse_and_interrupted_rehearse(self):
        fx = self.fx
        fx.manifest["source_root"] = str(fx.src)
        fx.write_manifest()
        for extra in ([], ["--inject-failure-after", "5"]):
            r = self.run_cli("rehearse", fx.manifest_path, "--from-volume", fx.vol, *extra)
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
            self.assertIn("exact: all", r.stdout)
        self.assertPristine()

    def test_cli_real_volume_requires_mount(self):
        self.fx.manifest["source_root"] = str(self.fx.src)
        self.fx.write_manifest()
        r = self.run_cli("dry-run", self.fx.manifest_path, "--volume", self.fx.vol)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("not a mounted volume", r.stderr)

    # ------------------------------------------------------------ final review fixes
    def main(self, *args):
        """Run the CLI in-process (so tests can patch it) and return (code, stdout, stderr)."""
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = kbt.main([str(a) for a in args])
        return code, out.getvalue(), err.getvalue()

    def cli_ready(self):
        self.fx.manifest["source_root"] = str(self.fx.src)
        self.fx.write_manifest()
        return ["--volume", self.fx.vol, "--fake-volume"]

    @contextlib.contextmanager
    def patched_call(self, name, after_calls, action):
        """Run action() once kbt.<name> has been called after_calls times, then make the real call."""
        real, calls = getattr(kbt, name), []
        def wrapper(*args, **kwargs):
            calls.append(args)
            if len(calls) == after_calls:
                action()
            return real(*args, **kwargs)
        setattr(kbt, name, wrapper)
        try:
            yield calls
        finally:
            setattr(kbt, name, real)

    def patched_put_file(self, after_calls, action):
        """Run action() once put_file has been called after_calls times."""
        return self.patched_call("put_file", after_calls, action)

    def test_f1_failed_install_reports_rollback_record_and_next_step(self):
        common = self.cli_ready()
        def boom():
            raise kbt.InjectedFailure("disk full")
        with self.patched_put_file(3, boom):
            code, out, err = self.main("install", self.fx.manifest_path, *common, "--private-root", self.fx.private)
        self.assertEqual(code, 1)
        self.assertIn("disk full", err)
        self.assertIn("Auto-rollback verified: the device matches its pre-install state", err)
        self.assertIn(f"Record: {self.fx.batch_dir}", err)
        self.assertIn("verify-restored", err)
        self.assertIn("install command again", err)
        self.assertPristine()

    def test_f1_failed_auto_rollback_names_verify_then_rollback(self):
        common = self.cli_ready()
        real_rollback = kbt.rollback
        def boom():
            raise kbt.InjectedFailure("write error")
        def broken_rollback(*a, **k):
            raise kbt.TransferError("rollback could not finish")
        kbt.rollback = broken_rollback
        try:
            with self.patched_put_file(3, boom):
                code, out, err = self.main("install", self.fx.manifest_path, *common, "--private-root",
                                           self.fx.private)
        finally:
            kbt.rollback = real_rollback
        self.assertEqual(code, 1)
        self.assertIn("Auto-rollback FAILED (TransferError: rollback could not finish)", err)
        self.assertIn(f"Record: {self.fx.batch_dir}", err)
        verify_at, rollback_at = err.index(".py verify "), err.index(".py rollback ")
        self.assertLess(verify_at, rollback_at)
        receipt = json.loads((self.fx.batch_dir / "install-receipt.json").read_text())
        self.assertTrue(receipt["auto_rollback"].startswith("failed:"))
        self.assertNotIn("--force", err)  # only a refusal over a torn file calls for it
        self.assertEqual(self.main("rollback", self.fx.batch_dir, *common)[0], 0)
        self.assertPristine()

    def test_f2_cable_pull_mid_install(self):
        common = self.cli_ready()
        unplugged = self.fx.root / "unplugged"
        def unplug():
            os.rename(self.fx.vol, unplugged)
        with self.patched_put_file(4, unplug):
            code, out, err = self.main("install", self.fx.manifest_path, *common, "--private-root", self.fx.private)
        self.assertEqual(code, 1)
        self.assertIn("Auto-rollback was not possible: the volume disappeared", err)
        self.assertIn("is gone. Reconnect the Kobo", err)
        self.assertIn(f"Record: {self.fx.batch_dir}", err)
        self.assertLess(err.index(".py verify "), err.index(".py rollback "))
        self.assertNotIn(".kobo/version", err)
        receipt = json.loads((self.fx.batch_dir / "install-receipt.json").read_text())
        self.assertTrue(receipt["volume_missing"])
        self.assertNotIn(".kobo/version", json.dumps(receipt))
        # Reconnect: verify fails (partial install), rollback restores.
        os.rename(unplugged, self.fx.vol)
        code, out, err = self.main("verify", self.fx.batch_dir, *common)
        self.assertEqual(code, 1)
        self.assertIn("Payload mismatch", err)
        self.assertEqual(self.main("rollback", self.fx.batch_dir, *common)[0], 0)
        self.assertPristine()

    def test_f2_volume_gone_before_verify_and_during_rollback(self):
        common = self.cli_ready()
        self.assertEqual(self.main("install", self.fx.manifest_path, *common, "--private-root", self.fx.private)[0], 0)
        unplugged = self.fx.root / "unplugged"
        os.rename(self.fx.vol, unplugged)
        code, out, err = self.main("verify", self.fx.batch_dir, *common)
        self.assertEqual(code, 1)
        self.assertIn(f"Fake volume {self.fx.vol} is not a directory", err)
        self.assertNotIn("mismatch", err)
        self.assertNotIn("missing, expected", err)
        self.assertNotIn(".py rollback ", err)
        self.assertEqual(out, "")
        os.rename(unplugged, self.fx.vol)
        # In-process: a rollback that loses the volume midway writes an "interrupted" receipt.
        def unplug():
            os.rename(self.fx.vol, unplugged)
        with self.patched_put_file(2, unplug):
            code, out, err = self.main("rollback", self.fx.batch_dir, *common)
        self.assertEqual(code, 1)
        self.assertIn("no longer available", err)
        self.assertIn("run rollback again", err)
        self.assertNotIn(".kobo/version", err)
        receipts = [json.loads(p.read_text()) for p in self.fx.batch_dir.glob("rollback-receipt-*.json")]
        self.assertEqual([r["status"] for r in receipts], ["interrupted"])
        self.assertTrue(receipts[0]["volume_missing"])
        os.rename(unplugged, self.fx.vol)
        self.assertEqual(self.main("rollback", self.fx.batch_dir, *common)[0], 0)
        self.assertPristine()

    def test_f2_missing_volume_in_verify_names_the_volume(self):
        common = self.cli_ready()
        self.assertEqual(self.main("install", self.fx.manifest_path, *common, "--private-root", self.fx.private)[0], 0)
        preimage, planned = kbt.load_record(self.fx.batch_dir)
        gone = self.fx.root / "gone"
        os.rename(self.fx.vol, gone)
        with self.assertRaises(kbt.VolumeGone) as ctx:
            kbt.check_identity(self.fx.vol, planned, preimage)
        self.assertIn("no longer available", str(ctx.exception))
        os.rename(gone, self.fx.vol)

    def test_f3_after_rollback_verify_hints_and_verify_restored_is_read_only(self):
        common = self.cli_ready()
        self.assertEqual(self.main("install", self.fx.manifest_path, *common, "--private-root", self.fx.private)[0], 0)
        code, out, err = self.main("rollback", self.fx.batch_dir, *common)
        self.assertEqual(code, 0, err)
        self.assertIn("Rolled back with", out)
        self.assertPristine()
        code, out, err = self.main("verify", self.fx.batch_dir, *common)
        self.assertEqual(code, 1)
        self.assertIn("not installed (it was rolled back)", err)
        self.assertIn("verify-restored", err)
        before_rec = kbt.tree_snapshot(self.fx.batch_dir)
        code, out, err = self.main("verify-restored", self.fx.batch_dir, *common)
        self.assertEqual(code, 0, err)
        self.assertIn("matches the state saved before install", out)
        self.assertIn("Nothing was written", out)
        self.assertEqual(kbt.tree_snapshot(self.fx.batch_dir), before_rec)
        self.assertPristine()
        code, out, err = self.main("rollback", self.fx.batch_dir, *common)
        self.assertEqual(code, 0, err)
        self.assertIn("Nothing to roll back", out)
        self.assertNotIn("Rolled back with", out)
        self.assertPristine()
        # verify-restored fails while the batch is installed.
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.private / "second")
        code, out, err = self.main("verify-restored", self.fx.private / "second", *common)
        self.assertEqual(code, 1)
        self.assertIn("does not match the state saved before install", err)

    def test_f4_retry_after_verified_auto_rollback_archives_record(self):
        common = self.cli_ready()
        def boom():
            raise kbt.InjectedFailure("transient")
        with self.patched_put_file(2, boom):
            self.assertEqual(self.main("install", self.fx.manifest_path, *common, "--private-root",
                                       self.fx.private)[0], 1)
        first_hash = json.loads((self.fx.batch_dir / "plan.json").read_text())["manifest_sha256"]
        code, out, err = self.main("install", self.fx.manifest_path, *common, "--private-root", self.fx.private)
        self.assertEqual(code, 0, err)
        self.assertIn("Earlier attempt archived", out)
        archived = [p for p in self.fx.private.iterdir() if p.name.startswith(self.fx.manifest["batch"] + ".attempt-")]
        self.assertEqual(len(archived), 1)
        self.assertEqual(json.loads((archived[0] / "install-receipt.json").read_text())["auto_rollback"], "verified")
        self.assertEqual(json.loads((self.fx.batch_dir / "plan.json").read_text())["manifest_sha256"], first_hash)
        pre = json.loads((self.fx.batch_dir / "preimage.json").read_text())
        self.assertEqual(pre["previous_attempt"]["path"], str(archived[0]))
        # An installed batch is never archived.
        code, out, err = self.main("install", self.fx.manifest_path, *common, "--private-root", self.fx.private)
        self.assertEqual(code, 1)
        with self.assertRaises(kbt.TransferError) as ctx:
            kbt.archive_previous(self.fx.batch_dir)
        self.assertIn("already exists", str(ctx.exception))
        self.assertEqual(len([p for p in self.fx.private.iterdir() if ".attempt-" in p.name]), 1)

    def test_f4_failed_auto_rollback_blocks_retry(self):
        def fail(path, count):
            if count == 2:
                raise kbt.InjectedFailure("x")
        with self.assertRaises(kbt.InstallFailed):
            kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir, auto_rollback=False,
                        hooks=dict(after_write=fail))
        with self.assertRaises(kbt.TransferError) as ctx:
            kbt.archive_previous(self.fx.batch_dir)
        self.assertIn("already exists", str(ctx.exception))
        self.assertTrue(self.fx.batch_dir.is_dir())
        self.assertEqual([p.name for p in self.fx.private.iterdir()], [self.fx.manifest["batch"]])

    def test_f5_real_volume_requires_source_pins_and_device(self):
        plan = self.fx.plan()
        self.assertTrue(plan["entries"])
        kbt.load_manifest(self.fx.manifest_path, self.fx.src, real_volume=True)
        del self.fx.manifest["files"][0]["sha256"]
        with self.assertRaises(kbt.TransferError) as ctx:
            kbt.load_manifest(self.fx.write_manifest() or self.fx.manifest_path, self.fx.src, real_volume=True)
        self.assertIn("needs \"sha256\"", str(ctx.exception))
        self.fx.plan()  # fake volumes may leave it out
        self.fx.manifest["files"][0]["sha256"] = sha(b"-- new panel\n")
        del self.fx.manifest["trees"][0]["sha256"]["green/grid.svg"]
        with self.assertRaises(kbt.TransferError) as ctx:
            self.fx.plan()
        self.assertIn("not pinned", str(ctx.exception))
        del self.fx.manifest["trees"][0]["sha256"]
        self.fx.write_manifest()
        with self.assertRaises(kbt.TransferError):
            kbt.load_manifest(self.fx.manifest_path, self.fx.src, real_volume=True)
        self.fx.manifest["trees"] = []
        del self.fx.manifest["device"]["koreader"]
        self.fx.write_manifest()
        with self.assertRaises(kbt.TransferError) as ctx:
            kbt.load_manifest(self.fx.manifest_path, self.fx.src, real_volume=True)
        self.assertIn("device", str(ctx.exception))

    def test_f5_source_mismatch_names_path_and_both_hashes(self):
        self.fx.manifest["files"][3]["sha256"] = "0" * 64
        with self.assertRaises(kbt.TransferError) as ctx:
            self.fx.plan()
        text = str(ctx.exception)
        self.assertIn("kobo-menu-plan.lua", text)
        self.assertIn("0" * 64, text)
        self.assertIn(sha(b"-- brand new plan\n"), text)

    @unittest.skipUnless(shutil.which("git"), "git not available")
    def test_f5_plan_records_each_repository_head_and_dirty_state(self):
        def git(folder, *args):
            subprocess.run(["git", "-C", str(folder), "-c", "user.name=t", "-c", "user.email=t@example.invalid",
                            *args], check=True, capture_output=True)
        self.fx.use_git()
        src = self.fx.src
        write(src / ".gitignore", b"forks/\n", 0o644)
        fork = src / "forks/audiobook"
        write(fork / "main.lua", b"-- fork main\n", 0o644)
        git(src, "init", "-q")
        git(src, "add", "-A")
        git(src, "commit", "-qm", "base")
        git(fork, "init", "-q")
        git(fork, "add", "-A")
        git(fork, "commit", "-qm", "fork base")
        write(src / "patches/kobo-menu-plan.lua", b"-- edited, not committed\n", 0o644)
        self.fx.manifest["files"][3]["sha256"] = sha(b"-- edited, not committed\n")
        self.fx.manifest["files"].append(dict(source="forks/audiobook/main.lua", dest=f"{PLUGIN}/fork-main.lua",
                                              expect="absent", sha256=sha(b"-- fork main\n")))
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        state = json.loads((self.fx.batch_dir / "plan.json").read_text())["git"]
        repos = {Path(r["root"]).name: r for r in state["repositories"]}
        self.assertEqual(set(repos), {src.name, "audiobook"})
        self.assertRegex(repos[src.name]["head"], "^[0-9a-f]{40}$")
        self.assertRegex(repos["audiobook"]["head"], "^[0-9a-f]{40}$")
        self.assertTrue(repos[src.name]["dirty"])
        self.assertTrue(any("kobo-menu-plan.lua" in line for line in repos[src.name]["dirty_sources"]))
        self.assertFalse(repos["audiobook"]["dirty"])
        self.assertEqual(repos["audiobook"]["dirty_sources"], [])
        self.assertTrue(any("not committed" in n for n in kbt.git_notes(state)))

    def test_f6_device_pins_and_messages(self):
        self.fx.manifest["device"]["firmware"] = "9.9.9"
        with self.assertRaises(kbt.TransferError) as ctx:
            kbt.preflight(self.fx.vol, self.fx.plan())
        self.assertEqual(str(ctx.exception), "Firmware 6.0.279225 is not 9.9.9")
        self.fx.manifest["device"]["firmware"] = "6.0.279225"
        self.fx.manifest["device"]["model_suffix"] = "391"
        with self.assertRaises(kbt.TransferError) as ctx:
            kbt.preflight(self.fx.vol, self.fx.plan())
        self.assertNotIn("b'", str(ctx.exception))
        self.assertIn("00000000-0000-0000-0000-000000000390", str(ctx.exception))
        self.fx.manifest["device"]["model_suffix"] = "390"
        self.fx.manifest["device"]["kobo_version_sha256"] = "1" * 64
        with self.assertRaises(kbt.TransferError) as ctx:
            kbt.preflight(self.fx.vol, self.fx.plan())
        self.assertIn("pins " + "1" * 64, str(ctx.exception))
        self.fx.manifest["device"]["kobo_version_sha256"] = sha(VERSION)
        self.assertEqual(kbt.preflight(self.fx.vol, self.fx.plan())["problems"], [])
        os.unlink(self.fx.vol / ".adds/koreader/git-rev")
        with self.assertRaises(kbt.TransferError) as ctx:
            kbt.preflight(self.fx.vol, self.fx.plan())
        self.assertIn("has no .adds/koreader/git-rev", str(ctx.exception))

    def test_f7_torn_rename_leaving_destination_absent_restores_without_force(self):
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        os.unlink(self.fx.vol / PLUGIN / "main.lua")
        receipt = kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertFalse(receipt["forced"])
        self.assertIn(f"recreated missing {PLUGIN}/main.lua", receipt["actions"])
        self.assertPristine()

    def test_f8_verify_separates_payload_from_sidecar_drift(self):
        common = self.cli_ready()
        self.assertEqual(self.main("install", self.fx.manifest_path, *common, "--private-root", self.fx.private)[0], 0)
        write(self.fx.vol / PATCHES / "._kobo-menu-plan.lua", b"macOS wrote this after reconnect")
        code, out, err = self.main("verify", self.fx.batch_dir, *common)
        self.assertEqual(code, 3, err)
        self.assertIn("Payload verified", out)
        self.assertIn("._kobo-menu-plan.lua", out)
        self.assertIn("no reason to roll back", out)
        write(self.fx.vol / PLUGIN / "main.lua", b"-- corrupted\n")
        code, out, err = self.main("verify", self.fx.batch_dir, *common)
        self.assertEqual(code, 1)
        self.assertIn("Payload mismatch in 1 paths", err)
        self.assertIn(f"{PLUGIN}/main.lua: sha256 {sha(b'-- corrupted' + bytes([10]))}", err)
        self.assertNotIn("._kobo-menu-plan.lua", err)

    def test_f9_preflight_warns_when_mode_differs_from_every_neighbor(self):
        self.fx.manifest["files"][3]["mode"] = "0640"
        notes = kbt.preflight(self.fx.vol, self.fx.plan())["notes"]
        self.assertTrue(any("kobo-menu-plan.lua: mode 0640 differs from every file beside it" in n for n in notes),
                        notes)
        self.fx.manifest["files"][3]["mode"] = "0700"
        notes = kbt.preflight(self.fx.vol, self.fx.plan())["notes"]
        self.assertFalse(any("differs from every file" in n for n in notes), notes)

    def test_f10_fake_volume_guard(self):
        for bad in ("/volumes/KoboBatchTestDoesNotExist", "/VOLUMES", "/Volumes/../Volumes/x"):
            with self.assertRaises(kbt.TransferError, msg=bad):
                kbt.validate_volume(Path(bad), fake=True)
        with self.assertRaises(kbt.TransferError) as ctx:
            kbt.validate_volume(Path("/"), fake=True)
        self.assertIn("mount point", str(ctx.exception))
        link = self.fx.root / "link"
        os.symlink(self.fx.vol, link)
        with self.assertRaises(kbt.TransferError):
            kbt.validate_volume(link, fake=True)
        self.assertEqual(kbt.validate_volume(self.fx.vol, fake=True), self.fx.vol.resolve())

    def test_f11_interrupted_rollback_writes_receipt(self):
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        real = kbt.os.rmdir
        def broken_rmdir(path, *a, **k):
            raise KeyboardInterrupt()
        kbt.os.rmdir = broken_rmdir
        try:
            with self.assertRaises(KeyboardInterrupt):
                kbt.rollback(self.fx.vol, self.fx.batch_dir)
        finally:
            kbt.os.rmdir = real
        receipts = [json.loads(p.read_text()) for p in self.fx.batch_dir.glob("rollback-receipt-*.json")]
        self.assertEqual([r["status"] for r in receipts], ["interrupted"])
        self.assertTrue(receipts[0]["actions"])
        self.assertFalse(receipts[0]["volume_missing"])
        kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertPristine()

    def test_f12_ds_store_in_created_directory_is_removed(self):
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        write(self.fx.vol / PATCHES / "kobo-menu-icons/green/.DS_Store", b"finder")
        receipt = kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertPristine()
        root = Path(receipt["displaced"]["directory"])
        self.assertEqual((root / "files" / PATCHES / "kobo-menu-icons/green/.DS_Store").read_bytes(), b"finder")

    def test_f13_rollback_restores_sidecar_mtime(self):
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        os.utime(self.fx.vol / PATCHES / "._unrelated.lua", (1_800_000_000, 1_800_000_000))
        receipt = kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertIn(f"restored timestamp of {PATCHES}/._unrelated.lua", receipt["actions"])
        self.assertPristine()

    def test_verify_only_entries(self):
        keep = self.fx.vol / PATCHES / "unrelated.lua"
        self.fx.manifest["files"].append(dict(dest=f"{PATCHES}/unrelated.lua", verify_only=True,
                                              expect=sha(b"-- leave me\n")))
        plan = self.fx.plan()
        report = kbt.summarize(plan, kbt.preflight(self.fx.vol, plan))
        self.assertIn(("verify", f"{PATCHES}/unrelated.lua"), [(r["action"], r["dest"]) for r in report["files"]])
        receipt = kbt.install(self.fx.vol, plan, self.fx.batch_dir)
        self.assertIn(f"{PATCHES}/unrelated.lua", receipt["readback"]["verify_only"])
        self.assertNotIn(f"{PATCHES}/unrelated.lua", receipt["readback"]["files"])
        planned = json.loads((self.fx.batch_dir / "plan.json").read_text())
        self.assertEqual(planned["verify_only"], {f"{PATCHES}/unrelated.lua": {"sha256": sha(b"-- leave me\n")}})
        times = (keep.stat().st_atime_ns, keep.stat().st_mtime_ns)
        keep.write_bytes(b"-- drifted\n")
        result = kbt.compare_installed(self.fx.vol, self.fx.batch_dir)
        self.assertTrue(any(p.startswith(f"verify-only {PATCHES}/unrelated.lua") for p in result["payload_problems"]))
        keep.write_bytes(b"-- leave me\n")
        os.utime(keep, ns=times)
        kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertPristine()
        # Mismatch at preflight; a verify-only entry takes no source.
        self.fx.manifest["files"][-1]["expect"] = "2" * 64
        problems = kbt.preflight(self.fx.vol, self.fx.plan())["problems"]
        self.assertTrue(any("verify-only entry expects sha256 " + "2" * 64 in p for p in problems), problems)
        self.fx.manifest["files"][-1]["source"] = "patches/KoboPopup.lua"
        with self.assertRaises(kbt.TransferError):
            self.fx.plan()
        self.fx.manifest["files"][-1] = dict(dest=f"{PATCHES}/unrelated.lua", verify_only=True, expect="absent")
        with self.assertRaises(kbt.TransferError):
            self.fx.plan()

    # ------------------------------------------------------------ blind recheck fixes
    def test_g1_rehearse_with_verify_only_file_in_untouched_directory(self):
        # The docs/usb.md example shape: STHOME/SEARCH.LUA is confirmed and nothing ships into STHOME.
        self.cli_ready()
        write(self.fx.vol / PATCHES / "STHOME/SEARCH.LUA", b"-- search\n", 0o700, 1_700_000_600)
        self.initial = kbt.tree_snapshot(self.fx.vol)
        self.fx.manifest["files"].append(dict(dest=f"{PATCHES}/STHOME/SEARCH.LUA", verify_only=True,
                                              expect=sha(b"-- search\n")))
        self.fx.write_manifest()
        for extra in ([], ["--inject-failure-after", "5"]):
            code, out, err = self.main("rehearse", self.fx.manifest_path, "--from-volume", self.fx.vol, *extra)
            self.assertEqual(code, 0, out + err)
            self.assertIn(f"verify   unchanged     {PATCHES}/STHOME/SEARCH.LUA", out)
            self.assertIn("exact: all", out)
            self.assertNotIn("PROBLEM", out)
        # A wrong pin still fails the rehearsal, with the real reason.
        self.fx.manifest["files"][-1]["expect"] = "2" * 64
        self.fx.write_manifest()
        code, out, err = self.main("rehearse", self.fx.manifest_path, "--from-volume", self.fx.vol)
        self.assertEqual(code, 1)
        self.assertIn(f"verify-only entry expects sha256 {'2' * 64}, found {sha(b'-- search' + bytes([10]))}", out)
        self.assertPristine()

    def test_g2_volume_gone_mid_verify_is_not_a_payload_mismatch(self):
        common = self.cli_ready()
        self.assertEqual(self.main("install", self.fx.manifest_path, *common, "--private-root", self.fx.private)[0], 0)
        unplugged = self.fx.root / "unplugged"
        def unplug():
            os.rename(self.fx.vol, unplugged)
        for action in ("verify", "verify-restored"):
            if action == "verify-restored":
                self.assertEqual(self.main("rollback", self.fx.batch_dir, *common)[0], 0)
            with self.patched_call("file_state", 4, unplug):
                code, out, err = self.main(action, self.fx.batch_dir, *common)
            self.assertEqual(code, 1, action)
            self.assertIn("VolumeGone", err)
            self.assertIn("no longer available. Reconnect the Kobo", err)
            self.assertIn("Then run it again:", err)
            self.assertIn(f".py {action} ", err)
            for wrong in ("mismatch", "does not match", "missing, ", ".py rollback ", "To restore"):
                self.assertNotIn(wrong, err, action)
            self.assertEqual(out, "", action)
            os.rename(unplugged, self.fx.vol)
            self.assertEqual(self.main(action, self.fx.batch_dir, *common)[0], 0, action)
        self.assertPristine()

    def test_g2_volume_gone_between_verify_passes(self):
        # verify found a real mismatch, then the volume vanished during its rolled-back check.
        common = self.cli_ready()
        self.assertEqual(self.main("install", self.fx.manifest_path, *common, "--private-root", self.fx.private)[0], 0)
        write(self.fx.vol / PLUGIN / "main.lua", b"-- corrupted\n")
        planned = json.loads((self.fx.batch_dir / "plan.json").read_text())
        unplugged = self.fx.root / "unplugged"
        with self.patched_call("file_state", len(planned["desired"]) + 3, lambda: os.rename(self.fx.vol, unplugged)):
            code, out, err = self.main("verify", self.fx.batch_dir, *common)
        self.assertEqual(code, 1)
        self.assertIn("no longer available. Reconnect the Kobo", err)
        self.assertNotIn(".py rollback ", err)
        os.rename(unplugged, self.fx.vol)
        code, out, err = self.main("verify", self.fx.batch_dir, *common)
        self.assertEqual(code, 1)
        self.assertIn("Payload mismatch in 1 paths", err)
        self.assertIn(".py rollback ", err)

    def test_g2_library_comparisons_raise_volume_gone(self):
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        unplugged = self.fx.root / "unplugged"
        for compare in (kbt.compare_installed, kbt.compare_restored, kbt.verify_installed, kbt.verify_rolled_back):
            with self.patched_call("file_state", 2, lambda: os.rename(self.fx.vol, unplugged)):
                with self.assertRaises(kbt.VolumeGone, msg=compare.__name__):
                    compare(self.fx.vol, self.fx.batch_dir)
            os.rename(unplugged, self.fx.vol)

    def test_g3_blocked_retry_names_rollback_which_unblocks(self):
        common = self.cli_ready()
        # Only replaced files, so a write that fails before anything changed leaves the device as it was.
        self.fx.manifest["trees"] = []
        self.fx.manifest["files"] = self.fx.manifest["files"][:3]
        self.fx.write_manifest()
        install = ("install", self.fx.manifest_path, *common, "--private-root", self.fx.private)
        real_rollback = kbt.rollback
        def boom():
            raise kbt.InjectedFailure("write error before anything changed")
        def broken_rollback(*a, **k):
            raise kbt.TransferError("rollback could not finish")
        kbt.rollback = broken_rollback
        try:
            with self.patched_put_file(1, boom):
                self.assertEqual(self.main(*install)[0], 1)
        finally:
            kbt.rollback = real_rollback
        self.assertPristine()
        code, out, err = self.main(*install)
        self.assertEqual(code, 1)
        self.assertIn("already exists and its receipts do not show a verified rollback", err)
        self.assertIn("run rollback: it is a verified no-op", err)
        self.assertNotIn("verify-restored", err)
        self.assertIn("  " + kbt.command("rollback", self.fx.batch_dir, self.fx.vol, True) + "\n", err)
        self.assertFalse([p for p in self.fx.private.iterdir() if ".attempt-" in p.name])
        # verify-restored passes but writes no receipt, so the install stays blocked.
        self.assertEqual(self.main("verify-restored", self.fx.batch_dir, *common)[0], 0)
        self.assertEqual(self.main(*install)[0], 1)
        code, out, err = self.main("rollback", self.fx.batch_dir, *common)
        self.assertEqual(code, 0, err)
        self.assertIn("Nothing to roll back", out)
        self.assertPristine()
        code, out, err = self.main(*install)
        self.assertEqual(code, 0, err)
        self.assertIn("Earlier attempt archived", out)

    @contextlib.contextmanager
    def macos_drops_companions(self):
        """Mimic macOS on FAT: replacing or removing <name> also removes its ._<name> companion."""
        real_put, real_remove = kbt.put_file, kbt.remove_file
        def drop(path):
            side = path.with_name("._" + path.name)
            if os.path.lexists(side):
                os.unlink(side)
        def put(path, data, mode, times=None):
            real_put(path, data, mode, times)
            drop(path)
        def remove(path):
            real_remove(path)
            drop(path)
        kbt.put_file, kbt.remove_file = put, remove
        try:
            yield
        finally:
            kbt.put_file, kbt.remove_file = real_put, real_remove

    def displaced(self, label):
        """Every saved live file of one action, as {device path: [bytes, ...]}."""
        out = {}
        for folder in sorted(self.fx.batch_dir.glob(f"displaced-{label}-*")):
            for record in json.loads((folder / "displaced.json").read_text()):
                out.setdefault(record["path"], []).append((folder / record["stored"]).read_bytes())
        return out

    def test_g4_drifted_companions_are_saved_before_macos_drops_them(self):
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        recorded = f"{PATCHES}/._2-kobo-menu-panel.lua"   # beside a file rollback replaces
        added = f"{PATCHES}/._kobo-menu-plan.lua"         # beside a file rollback removes
        write(self.fx.vol / recorded, b"rewritten after reconnect")
        write(self.fx.vol / added, b"new after reconnect")
        with self.macos_drops_companions():
            kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertPristine()
        saved = self.displaced("rollback")
        self.assertEqual(saved[recorded], [b"rewritten after reconnect"])
        self.assertEqual(saved[added], [b"new after reconnect"])

    def test_g4_companions_are_saved_once_and_only_when_they_drifted(self):
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        # Without the macOS behavior the AppleDouble pass meets the same entry again: still one copy.
        write(self.fx.vol / PATCHES / "._kobo-menu-plan.lua", b"new after reconnect")
        kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertPristine()
        saved = self.displaced("rollback")
        self.assertEqual(saved[f"{PATCHES}/._kobo-menu-plan.lua"], [b"new after reconnect"])
        # The recorded companion never changed, so the preimage already holds its bytes.
        self.assertNotIn(f"{PATCHES}/._2-kobo-menu-panel.lua", saved)
        self.assertEqual([p for p in saved if len(saved[p]) != 1], [])

    def test_g4_companion_that_appears_during_install_is_saved(self):
        late = self.fx.vol / PATCHES / "._kobo-menu-screens.lua"
        with self.patched_put_file(1, lambda: write(late, b"appeared after preflight")):
            with self.macos_drops_companions():
                receipt = kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        self.assertEqual(receipt["status"], "installed")
        self.assertEqual(self.displaced("install"), {f"{PATCHES}/._kobo-menu-screens.lua": [b"appeared after preflight"]})
        kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertPristine()

    def test_g5_root_companion_of_the_adds_sidecar_is_tracked(self):
        root = PurePosixPath(".")
        for name, tracked in (("._.adds", True), ("._._.adds", True), ("._._._.adds", True), ("._.Trashes", False),
                              ("._._.Trashes", False), (".adds", False), ("._adds", False), ("._.adds2", False)):
            self.assertEqual(kbt.is_tracked_sidecar(root, name), tracked, name)
        self.fx.manifest["files"].append(dict(source="patches/kobo-menu-plan.lua", dest=".adds/kobo-batch-note.lua",
                                              expect="absent"))
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        # Restoring ._.adds can make macOS add ._._.adds beside it.
        write(self.fx.vol / "._.adds", b"folder metadata")
        write(self.fx.vol / "._._.adds", b"metadata of the metadata")
        drift = kbt.compare_installed(self.fx.vol, self.fx.batch_dir)["sidecar_drift"]
        self.assertEqual(drift, ["extra ['._._.adds', '._.adds']"])
        kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertFalse((self.fx.vol / "._._.adds").exists())
        self.assertPristine()
        self.assertEqual(self.displaced("rollback")["._._.adds"], [b"metadata of the metadata"])
        # One that was there before install is recorded and restored like any other entry.
        write(self.fx.vol / "._._.adds", b"there before install", 0o700, 1_700_000_700)
        self.initial = kbt.tree_snapshot(self.fx.vol)
        second = self.fx.private / "second"
        kbt.install(self.fx.vol, self.fx.plan(), second)
        self.assertIn("._._.adds", json.loads((second / "preimage.json").read_text())["appledouble"])
        os.unlink(self.fx.vol / "._._.adds")
        with self.assertRaises(kbt.TransferError):
            kbt.verify_installed(self.fx.vol, second)
        kbt.rollback(self.fx.vol, second)
        self.assertPristine()

    def test_g6_rehearse_notes_what_a_real_volume_would_refuse(self):
        self.cli_ready()
        rehearse = ("rehearse", self.fx.manifest_path, "--from-volume", self.fx.vol)
        code, out, err = self.main(*rehearse)
        self.assertEqual(code, 0, out + err)
        self.assertNotIn("real volume", out + err)
        self.assertNotIn("⚠️", out)
        del self.fx.manifest["device"]["koreader"]
        del self.fx.manifest["files"][0]["sha256"]
        del self.fx.manifest["trees"][0]["sha256"]
        self.fx.write_manifest()
        code, out, err = self.main(*rehearse)
        self.assertEqual(code, 0, out + err)
        self.assertIn("On the real volume, dry-run and install would refuse this manifest:", out)
        self.assertIn("  A real volume needs a \"device\" block with ['firmware', 'koreader', 'model_suffix']", out)
        self.assertIn("  files[0]: a real volume needs \"sha256\" pinning the reviewed bytes of", out)
        self.assertIn("  trees[0]: a real volume needs \"sha256\" mapping every file of the tree", out)
        self.assertIn("exact: all", out)
        self.assertIn("⚠️ Rehearsed without 3 required pins", out)
        self.assertLess(out.index("would refuse this manifest"), out.index("Batch menu-redesign-test"))
        del self.fx.manifest["device"]
        self.fx.write_manifest()
        code, out, err = self.main(*rehearse)
        self.assertEqual(code, 0, out + err)
        self.assertIn("A real volume needs a \"device\" block", out)
        # The same manifest is still refused where the pins matter.
        with self.assertRaises(kbt.TransferError):
            kbt.load_manifest(self.fx.manifest_path, self.fx.src, real_volume=True)
        self.assertEqual(len(kbt.load_manifest(self.fx.manifest_path, self.fx.src)["real_volume_gaps"]), 3)
        self.assertPristine()

    @unittest.skipUnless(shutil.which("git"), "git not available")
    def test_g7_dry_run_leaves_the_git_index_alone(self):
        self.fx.use_git()
        common = self.cli_ready()
        src = self.fx.src
        for args in (["init", "-q"], ["add", "-A"], ["commit", "-qm", "base"]):
            subprocess.run(["git", "-C", str(src), "-c", "user.name=t", "-c", "user.email=t@example.invalid", *args],
                           check=True, capture_output=True)
        # Stale stat data: a plain `git status` would refresh the index and rewrite the file.
        os.utime(src / "patches/kobo-menu-plan.lua", (1_600_000_000, 1_600_000_000))
        index = src / ".git/index"
        def state():
            return (index.read_bytes(), index.stat().st_mtime_ns, index.stat().st_ino, sorted(os.listdir(src / ".git")))
        before = state()
        code, out, err = self.main("dry-run", self.fx.manifest_path, *common)
        self.assertEqual(code, 0, out + err)
        self.assertIn(f"Sources: 9 from {src} at ", out)
        self.assertEqual(state(), before)
        self.assertEqual(kbt.git_state(self.fx.plan())["repositories"][0]["dirty_sources"], [])
        self.assertEqual(state(), before)
        self.assertPristine()

    def test_g8_summary_counts_verify_only_checks_separately(self):
        def first_line():
            plan, out = self.fx.plan(), io.StringIO()
            kbt.print_summary(kbt.summarize(plan, kbt.preflight(self.fx.vol, plan)), out)
            return out.getvalue().splitlines()[0]
        self.assertEqual(first_line(), "Batch menu-redesign-test: 9 shipped files (5 create, 4 replace); "
                                       "6 new directories")
        self.fx.manifest["files"].append(dict(dest=f"{PATCHES}/unrelated.lua", verify_only=True,
                                              expect=sha(b"-- leave me\n")))
        self.assertEqual(first_line(), "Batch menu-redesign-test: 9 shipped files (5 create, 4 replace); "
                                       "1 verify-only check; 6 new directories")
        self.fx.manifest["files"].append(dict(dest=f"{PLUGIN}/main.lua.bak", verify_only=True, expect="3" * 64))
        self.assertIn("; 2 verify-only checks; ", first_line())

    def test_g8_refused_auto_rollback_over_a_torn_file_names_force(self):
        common = self.cli_ready()
        torn = self.fx.vol / PATCHES / "2-kobo-menu-panel.lua"
        def tear():
            write(torn, b"-- torn by a bad write\n")
            raise kbt.InjectedFailure("write error")
        with self.patched_put_file(3, tear):
            code, out, err = self.main("install", self.fx.manifest_path, *common, "--private-root", self.fx.private)
        self.assertEqual(code, 1)
        self.assertIn("Auto-rollback FAILED (TransferError: Live files match neither", err)
        steps = err[err.index("Next:"):]
        self.assertIn("a torn write", steps)
        self.assertIn("so rollback needs --force. It saves those live bytes under displaced-* first:", steps)
        forced = kbt.command("rollback", self.fx.batch_dir, self.fx.vol, True, "--force")
        self.assertTrue(forced.endswith(" --fake-volume --force"), forced)
        self.assertIn("     " + forced + "\n", steps)
        self.assertEqual(steps.count(".py rollback "), 1)
        self.assertLess(steps.index(".py verify "), steps.index(".py rollback "))
        # The plain rollback refuses as predicted; the printed one restores and keeps the torn bytes.
        code, out, err = self.main("rollback", self.fx.batch_dir, *common)
        self.assertEqual(code, 1)
        self.assertIn("pass --force", err)
        code, out, err = self.main("rollback", self.fx.batch_dir, *common, "--force")
        self.assertEqual(code, 0, err)
        self.assertPristine()
        self.assertEqual(self.displaced("rollback")[f"{PATCHES}/2-kobo-menu-panel.lua"], [b"-- torn by a bad write\n"])

    # ------------------------------------------------------------ second recheck fixes
    @contextlib.contextmanager
    def simulated_mount(self):
        """Treat the fake volume as a validated mount point. unmount() leaves an empty folder in its
        place, as macOS leaves the mount-point folder behind after an unmount."""
        vol, unmounted = self.fx.vol, self.fx.root / "unmounted"
        state = dict(mounted=True)
        real_ismount = os.path.ismount
        def ismount(path):
            return state["mounted"] if os.path.abspath(str(path)) == str(vol) else real_ismount(path)
        def unmount():
            os.rename(vol, unmounted)
            vol.mkdir()
            state["mounted"] = False
        kbt.MOUNTS.add(str(vol))
        try:
            with mock.patch.object(kbt.os.path, "ismount", ismount):
                yield unmount
        finally:
            kbt.MOUNTS.discard(str(vol))
            if not state["mounted"]:
                vol.rmdir()
                os.rename(unmounted, vol)

    def test_h1_preflight_after_unmount_raises_instead_of_planning_on_the_mac(self):
        # Only new paths: once the volume is gone, every one of them looks absent, as expected.
        self.fx.manifest["files"] = [f for f in self.fx.manifest["files"] if f["expect"] == "absent"]
        plan = self.fx.plan()
        with self.simulated_mount() as unmount:
            self.assertEqual(kbt.preflight(self.fx.vol, plan)["problems"], [])
            with self.patched_call("lstat_rel", 1, unmount):
                with self.assertRaises(kbt.VolumeGone):
                    kbt.preflight(self.fx.vol, plan)
        self.assertPristine()

    def test_h1_install_preflight_reports_lost_volume_and_leaves_no_record(self):
        plan = self.fx.plan()
        with self.simulated_mount() as unmount:
            with self.patched_call("lstat_rel", 1, unmount):
                with self.assertRaises(kbt.VolumeGone) as ctx:
                    kbt.install(self.fx.vol, plan, self.fx.batch_dir)
        self.assertIn("no longer available", str(ctx.exception))
        self.assertNotIn("found it absent", str(ctx.exception))
        self.assertFalse(os.path.lexists(self.fx.batch_dir))
        self.assertPristine()

    def test_h2_verify_reports_a_volume_lost_while_checking_the_rolled_back_state(self):
        common = self.cli_ready()
        self.assertEqual(self.main("install", self.fx.manifest_path, *common, "--private-root", self.fx.private)[0], 0)
        write(self.fx.vol / PLUGIN / "main.lua", b"-- corrupted\n")
        unplugged = self.fx.root / "unplugged"
        def lost():
            os.rename(self.fx.vol, unplugged)
            raise OSError(errno.EIO, "Input/output error")
        with self.patched_call("compare_restored", 1, lost):
            code, out, err = self.main("verify", self.fx.batch_dir, *common)
        self.assertEqual(code, 1)
        self.assertIn("VolumeGone", err)
        self.assertIn("no longer available. Reconnect the Kobo", err)
        for wrong in ("Payload mismatch", ".py rollback ", "To restore"):
            self.assertNotIn(wrong, err)
        os.rename(unplugged, self.fx.vol)
        # An error with the volume still present is not a lost volume: verify reports the mismatch.
        def refuse():
            raise kbt.TransferError("record unreadable")
        with self.patched_call("compare_restored", 1, refuse):
            code, out, err = self.main("verify", self.fx.batch_dir, *common)
        self.assertEqual(code, 1)
        self.assertIn("Payload mismatch in 1 paths", err)
        self.assertIn(".py rollback ", err)

    def test_h3_retry_after_interrupted_install_names_the_record_and_rollback(self):
        common = self.cli_ready()
        install = ("install", self.fx.manifest_path, *common, "--private-root", self.fx.private)
        unplugged = self.fx.root / "unplugged"
        with self.patched_put_file(4, lambda: os.rename(self.fx.vol, unplugged)):
            self.assertEqual(self.main(*install)[0], 1)
        os.rename(unplugged, self.fx.vol)
        code, out, err = self.main(*install)
        self.assertEqual(code, 1)
        self.assertIn("RecordBlocks: Preflight failed:", err)
        self.assertIn(f"{self.fx.batch_dir} holds an earlier install of this batch", err)
        self.assertIn("  " + kbt.command("rollback", self.fx.batch_dir, self.fx.vol, True) + "\n", err)
        self.assertFalse([p for p in self.fx.private.iterdir() if ".attempt-" in p.name])
        self.assertEqual(self.main("rollback", self.fx.batch_dir, *common)[0], 0)
        self.assertPristine()
        code, out, err = self.main(*install)
        self.assertEqual(code, 0, err)
        self.assertIn("Earlier attempt archived", out)
        # A record that may be archived does not explain a changed device: plain preflight failure.
        self.assertEqual(self.main("rollback", self.fx.batch_dir, *common)[0], 0)
        write(self.fx.vol / PLUGIN / "main.lua", b"-- changed by someone else\n")
        code, out, err = self.main(*install)
        self.assertEqual(code, 1)
        self.assertIn("TransferError: Preflight failed:", err)
        self.assertNotIn("RecordBlocks", err)
        self.assertNotIn(".py rollback ", err)

    def test_h4_rehearsal_clones_the_tracked_root_sidecars(self):
        write(self.fx.vol / "._.adds", b"adds folder metadata", 0o700, 1_700_000_800)
        write(self.fx.vol / "._._.adds", b"metadata of the metadata", 0o700, 1_700_000_900)
        write(self.fx.vol / "._.Trashes", b"macOS trash metadata")
        self.initial = kbt.tree_snapshot(self.fx.vol)
        self.fx.manifest["files"].append(dict(source="patches/kobo-menu-plan.lua", dest=".adds/kobo-batch-note.lua",
                                              expect="absent"))
        plan = self.fx.plan()
        clone = self.fx.root / "clone"
        clone.mkdir()
        kbt.clone_volume(self.fx.vol, clone, plan)
        for name in ("._.adds", "._._.adds"):
            self.assertEqual((clone / name).read_bytes(), (self.fx.vol / name).read_bytes(), name)
            self.assertEqual((clone / name).stat().st_mtime_ns, (self.fx.vol / name).stat().st_mtime_ns, name)
        self.assertFalse((clone / "._.Trashes").exists())
        self.assertIn("._.adds", kbt.preflight(clone, plan)["sidecars"])
        self.cli_ready()
        code, out, err = self.main("rehearse", self.fx.manifest_path, "--from-volume", self.fx.vol)
        self.assertEqual(code, 0, out + err)
        self.assertIn("exact: all", out)
        self.assertPristine()

    def test_h5_verified_rollback_unblocks_a_record_without_install_receipt(self):
        kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir)
        os.unlink(self.fx.batch_dir / "install-receipt.json")
        self.assertIsNone(kbt.retry_reason(self.fx.batch_dir))
        with self.assertRaises(kbt.RecordBlocks):
            kbt.archive_previous(self.fx.batch_dir)
        kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertEqual(kbt.retry_reason(self.fx.batch_dir),
                         "the earlier install was rolled back with a verified readback")
        archived = kbt.archive_previous(self.fx.batch_dir)
        self.assertTrue(Path(archived["path"]).is_dir())
        self.assertPristine()

    def test_h7_raw_file_not_found_from_a_lost_volume_prints_volume_gone(self):
        common = self.cli_ready()
        unplugged = self.fx.root / "unplugged"
        with self.patched_call("neighbor_modes", 1, lambda: os.rename(self.fx.vol, unplugged)):
            code, out, err = self.main("dry-run", self.fx.manifest_path, *common)
        self.assertEqual(code, 1)
        self.assertTrue(err.startswith(f"❌ VolumeGone: The volume {self.fx.vol} is no longer available"), err)
        self.assertNotIn("❌ FileNotFoundError", err)
        self.assertIn("Nothing was written to the device", err)
        self.assertEqual(out, "")
        os.rename(unplugged, self.fx.vol)
        self.assertPristine()


@unittest.skipUnless(os.environ.get("KOBO_BATCH_FAT_TEST") == "1" and shutil.which("hdiutil"),
                     "opt-in: set KOBO_BATCH_FAT_TEST=1 on macOS with hdiutil")
class FatImageTest(unittest.TestCase):
    """The same cycle on a real FAT32 filesystem: macOS adds ._ entries, ignores chmod, rounds mtimes."""

    @classmethod
    def setUpClass(cls):
        cls.work = Path(tempfile.mkdtemp(prefix="kbt-fat-"))
        cls.image, cls.mount = cls.work / "kobo.dmg", cls.work / "mnt"
        cls.mount.mkdir()
        subprocess.run(["hdiutil", "create", "-quiet", "-size", "40m", "-fs", "MS-DOS FAT32", "-volname", "KBTEST",
                        "-layout", "NONE", str(cls.image)], check=True, capture_output=True)
        cls.attach()

    @classmethod
    def attach(cls):
        subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", "-mountpoint", str(cls.mount), str(cls.image)],
                       check=True, capture_output=True)

    @classmethod
    def detach(cls, force=False):
        subprocess.run(["hdiutil", "detach", "-quiet", str(cls.mount)] + (["-force"] if force else []),
                       check=True, capture_output=True)

    @classmethod
    def tearDownClass(cls):
        if os.path.ismount(cls.mount):
            try:
                cls.detach()
            except subprocess.CalledProcessError:
                cls.detach(force=True)
        shutil.rmtree(cls.work, ignore_errors=True)

    def setUp(self):
        if not os.path.ismount(self.mount):
            self.attach()
        at_root = "mount_root" in self._testMethodName
        self.fx = Fixture(vol=self.mount if at_root else self.mount / f"kobo-{self._testMethodName[-12:]}")
        self.fx.manifest["source_root"] = str(self.fx.src)
        if at_root:
            # A file directly in .adds/ puts the volume root, and so ._.adds, under management.
            self.fx.manifest["files"].append(dict(source="patches/kobo-menu-plan.lua", dest=".adds/kobo-batch-note.lua",
                                                  expect="absent", sha256=sha(b"-- brand new plan\n")))
        self.fx.write_manifest()
        self.common = ["--volume", self.fx.vol] + ([] if at_root else ["--fake-volume"])
        self.initial = self.snapshot()

    def snapshot(self):
        """The volume's state. At the mount root: only what the tool manages, not macOS's own entries."""
        if not self.fx.at_mount_root:
            return kbt.tree_snapshot(self.fx.vol)
        out = {}
        for name in sorted(os.listdir(self.fx.vol)):
            path = self.fx.vol / name
            if name in (".adds", ".kobo"):
                out.update({f"{name}/{k}": v for k, v in kbt.tree_snapshot(path).items()})
            elif kbt.is_tracked_sidecar(PurePosixPath("."), name):
                out[name] = (sha(path.read_bytes()), path.stat().st_mtime_ns)
        return out

    def assertPristine(self):
        after = self.snapshot()
        diff = sorted(k for k in set(after) | set(self.initial) if after.get(k) != self.initial.get(k))
        self.assertEqual(diff, [], "volume differs from the initial snapshot")

    @contextlib.contextmanager
    def as_real_volume(self):
        """Let the test image's mount point pass as the Kobo's external USB volume.

        Only the diskutil answer and the project root are replaced, so the real-volume path runs:
        the mount check, the source and device pins and the private-record guard."""
        real_info, real_project = kbt.diskutil_info, kbt.PROJECT
        kbt.diskutil_info = lambda path: dict(MountPoint=str(path), BusProtocol="USB", Internal=False)
        kbt.PROJECT = self.fx.root
        try:
            yield
        finally:
            kbt.diskutil_info, kbt.PROJECT = real_info, real_project
            kbt.MOUNTS.discard(str(self.mount))

    def tearDown(self):
        if not os.path.ismount(self.mount):
            self.attach()
        self.fx.cleanup()

    main = BatchTransferTest.main
    patched_call = BatchTransferTest.patched_call
    patched_put_file = BatchTransferTest.patched_put_file
    displaced = BatchTransferTest.displaced

    def remount(self):
        os.sync()
        self.detach()
        self.attach()

    def test_fat_full_cycle_with_remount(self):
        sidecars = [p for p in self.initial if Path(p).name.startswith("._")]
        self.assertTrue(sidecars, "macOS should have created AppleDouble entries on FAT")
        code, out, err = self.main("dry-run", self.fx.manifest_path, *self.common)
        self.assertEqual(code, 0, out + err)
        self.assertPristine()
        code, out, err = self.main("install", self.fx.manifest_path, *self.common, "--private-root", self.fx.private)
        self.assertEqual(code, 0, out + err)
        self.remount()
        code, out, err = self.main("verify", self.fx.batch_dir, *self.common)
        self.assertIn(code, (0, 3), out + err)  # 3: macOS rewrote ._ metadata on remount, payload verified
        self.assertIn("erified", out)
        code, out, err = self.main("rollback", self.fx.batch_dir, *self.common)
        self.assertEqual(code, 0, out + err)
        self.assertPristine()
        self.remount()
        code, out, err = self.main("verify-restored", self.fx.batch_dir, *self.common)
        self.assertEqual(code, 0, out + err)
        code, out, err = self.main("verify", self.fx.batch_dir, *self.common)
        self.assertEqual(code, 1)
        self.assertIn("verify-restored", err)
        code, out, err = self.main("rollback", self.fx.batch_dir, *self.common)
        self.assertEqual(code, 0, out + err)
        self.assertIn("Nothing to roll back", out)
        self.assertPristine()

    def detach_mid_check(self, action):
        """Force-detach the image while a read-only check is reading files, then reattach."""
        with self.patched_call("file_state", 4, lambda: self.detach(force=True)):
            code, out, err = self.main(action, self.fx.batch_dir, *self.common)
        self.assertFalse(os.path.ismount(self.mount))
        self.assertEqual(code, 1, out + err)
        self.assertIn("VolumeGone", err)
        self.assertIn("no longer available. Reconnect the Kobo", err)
        self.assertIn(f".py {action} ", err)
        for wrong in ("mismatch", "does not match", "missing, ", ".py rollback ", "To restore"):
            self.assertNotIn(wrong, err, action)
        self.assertEqual(out, "", action)
        self.attach()

    def test_fat_replaced_files_keep_their_directory_entry(self):
        """On msdos the inode number follows the directory entry, so an unchanged one across install
        and remount means no new entry, and so no new 8.3 alias, was made for a replaced file."""
        replaced = [Path(PATCHES) / "2-kobo-menu-panel.lua", Path(PATCHES) / "kobo-menu-screens.lua",
                    Path(PLUGIN) / "main.lua"]
        before = {rel: os.lstat(self.fx.vol / rel).st_ino for rel in replaced}
        code, out, err = self.main("install", self.fx.manifest_path, *self.common, "--private-root", self.fx.private)
        self.assertEqual(code, 0, out + err)
        self.remount()
        self.assertEqual({rel: os.lstat(self.fx.vol / rel).st_ino for rel in replaced}, before)
        code, out, err = self.main("verify", self.fx.batch_dir, *self.common)
        self.assertIn(code, (0, 3), out + err)
        code, out, err = self.main("rollback", self.fx.batch_dir, *self.common)
        self.assertEqual(code, 0, out + err)
        self.remount()
        self.assertEqual({rel: os.lstat(self.fx.vol / rel).st_ino for rel in replaced}, before)

    def test_fat_detach_mid_verify_and_mid_verify_restored(self):
        code, out, err = self.main("install", self.fx.manifest_path, *self.common, "--private-root", self.fx.private)
        self.assertEqual(code, 0, out + err)
        self.detach_mid_check("verify")
        code, out, err = self.main("verify", self.fx.batch_dir, *self.common)
        self.assertIn(code, (0, 3), out + err)
        code, out, err = self.main("rollback", self.fx.batch_dir, *self.common)
        self.assertEqual(code, 0, out + err)
        self.detach_mid_check("verify-restored")
        code, out, err = self.main("verify-restored", self.fx.batch_dir, *self.common)
        self.assertIn(code, (0, 3), out + err)
        self.assertPristine()

    def test_fat_drifted_companions_are_saved(self):
        # Here macOS itself drops ._<name> when <name> is replaced or removed.
        code, out, err = self.main("install", self.fx.manifest_path, *self.common, "--private-root", self.fx.private)
        self.assertEqual(code, 0, out + err)
        drift = {f"{PATCHES}/._2-kobo-menu-panel.lua": b"rewritten after reconnect",  # recorded, file replaced
                 f"{PATCHES}/._kobo-menu-plan.lua": b"new beside an added file",      # file removed
                 f"{PATCHES}/._kobo-menu-icons": b"new beside a created directory"}   # directory removed
        for rel, data in drift.items():
            (self.fx.vol / rel).write_bytes(data)
        os.sync()
        code, out, err = self.main("rollback", self.fx.batch_dir, *self.common)
        self.assertEqual(code, 0, out + err)
        self.assertPristine()
        saved = self.displaced("rollback")
        for rel, data in drift.items():
            # macOS may leave its own entry in the same place afterwards, which is saved as well.
            self.assertIn(data, saved.get(rel, []), rel)

    def test_fat_mount_root_full_cycle_with_remount(self):
        self.assertIn("._.adds", self.initial, "macOS should have created ._.adds for the new .adds directory")
        with self.as_real_volume():
            code, out, err = self.main("dry-run", self.fx.manifest_path, *self.common)
            self.assertEqual(code, 0, out + err)
            self.assertPristine()
            code, out, err = self.main("install", self.fx.manifest_path, *self.common)
            self.assertEqual(code, 0, out + err)
            self.assertIn(str(self.mount), kbt.MOUNTS)
            preimage = json.loads((self.fx.batch_dir / "preimage.json").read_text())
            self.assertIn(".", preimage["existing_dirs"])
            self.assertIn("._.adds", preimage["appledouble"])
            self.assertFalse([name for name in preimage["appledouble"]
                              if "/" not in name and not kbt.is_tracked_sidecar(PurePosixPath("."), name)])
            self.assertEqual((self.mount / ".adds/kobo-batch-note.lua").read_bytes(), b"-- brand new plan\n")
            self.remount()
            code, out, err = self.main("verify", self.fx.batch_dir, *self.common)
            self.assertIn(code, (0, 3), out + err)
            # A companion of ._.adds that shows up later is the tool's to clean; ._.Trashes is not.
            (self.mount / "._._.adds").write_bytes(b"metadata of the metadata")
            (self.mount / "._.Trashes").write_bytes(b"macOS trash metadata")
            os.sync()
            code, out, err = self.main("rollback", self.fx.batch_dir, *self.common)
            self.assertEqual(code, 0, out + err)
            self.assertPristine()
            self.assertFalse((self.mount / "._._.adds").exists())
            self.assertEqual((self.mount / "._.Trashes").read_bytes(), b"macOS trash metadata")
            self.assertEqual(self.displaced("rollback")["._._.adds"], [b"metadata of the metadata"])
            self.remount()
            code, out, err = self.main("verify-restored", self.fx.batch_dir, *self.common)
            self.assertIn(code, (0, 3), out + err)
            self.assertIn("state saved before install", out)
            self.assertPristine()
        (self.mount / "._.Trashes").unlink()

    def test_fat_mount_root_detach_mid_verify(self):
        # After a detach the empty mount point is still a directory, so only the mount check can tell.
        with self.as_real_volume():
            code, out, err = self.main("install", self.fx.manifest_path, *self.common)
            self.assertEqual(code, 0, out + err)
            self.detach_mid_check("verify")
            self.assertNotIn("--fake-volume", err)
            code, out, err = self.main("verify", self.fx.batch_dir, *self.common)
            self.assertIn(code, (0, 3), out + err)
            code, out, err = self.main("rollback", self.fx.batch_dir, *self.common)
            self.assertEqual(code, 0, out + err)
            self.detach_mid_check("verify-restored")
            code, out, err = self.main("verify-restored", self.fx.batch_dir, *self.common)
            self.assertIn(code, (0, 3), out + err)
            self.assertPristine()

    def test_fat_cable_pull_mid_install(self):
        def pull():
            self.detach(force=True)
        with self.patched_put_file(4, pull):
            code, out, err = self.main("install", self.fx.manifest_path, *self.common, "--private-root",
                                       self.fx.private)
        self.assertEqual(code, 1)
        self.assertIn("Auto-rollback was not possible: the volume disappeared", err)
        self.assertIn("Reconnect the Kobo", err)
        self.assertNotIn(".kobo/version", err)
        self.assertLess(err.index(".py verify "), err.index(".py rollback "))
        receipt = json.loads((self.fx.batch_dir / "install-receipt.json").read_text())
        self.assertTrue(receipt["volume_missing"])
        self.attach()
        code, out, err = self.main("verify", self.fx.batch_dir, *self.common)
        self.assertEqual(code, 1, out)
        code, out, err = self.main("rollback", self.fx.batch_dir, *self.common)
        self.assertEqual(code, 0, out + err)
        self.assertPristine()
        code, out, err = self.main("verify-restored", self.fx.batch_dir, *self.common)
        self.assertEqual(code, 0, out + err)

    def test_fat_failed_install_auto_rollback_and_retry(self):
        def boom():
            raise kbt.InjectedFailure("simulated write error")
        with self.patched_put_file(5, boom):
            code, out, err = self.main("install", self.fx.manifest_path, *self.common, "--private-root",
                                       self.fx.private)
        self.assertEqual(code, 1)
        self.assertIn("Auto-rollback verified", err, err)
        self.assertPristine()
        code, out, err = self.main("install", self.fx.manifest_path, *self.common, "--private-root", self.fx.private)
        self.assertEqual(code, 0, out + err)
        self.assertIn("Earlier attempt archived", out)
        code, out, err = self.main("rollback", self.fx.batch_dir, *self.common)
        self.assertEqual(code, 0, out + err)
        self.assertPristine()


    def test_fat_mount_root_unmount_mid_preflight(self):
        # macOS leaves the empty mount-point folder behind, so every path would look absent.
        full = list(self.fx.manifest["files"])
        self.fx.manifest["files"] = [f for f in full if f["expect"] == "absent"]
        self.fx.write_manifest()
        with self.as_real_volume():
            for action in ("dry-run", "install"):
                if action == "install":
                    self.fx.manifest["files"] = full
                    self.fx.write_manifest()
                with self.patched_call("lstat_rel", 1, lambda: self.detach(force=True)):
                    code, out, err = self.main(action, self.fx.manifest_path, *self.common)
                self.assertFalse(os.path.ismount(self.mount))
                self.assertEqual(code, 1, out + err)
                self.assertIn("VolumeGone", err)
                self.assertIn("Nothing was written to the device", err)
                for wrong in ("found it absent", "Preflight failed", "Dry run only"):
                    self.assertNotIn(wrong, out + err, action)
                self.assertEqual(out, "", action)
                self.assertFalse(os.path.lexists(self.fx.batch_dir), action)
                self.attach()
        self.assertPristine()



OLD_REV, NEW_REV = b"v2026.07.1\n", b"v2026.09\n"  # the old file is longer, so a missed truncate tears it


class TornShippedGitRev(unittest.TestCase):
    """A batch that ships git-rev (as a KOReader upgrade would) and whose write of it stops
    partway: the new, shorter bytes are written but the file is not truncated, and the write
    raises EIO. That is a torn file of the batch (UNKNOWN_LIVE), not a device identity change:
    the auto-rollback failure and the printed next step say --force, and the printed rollback
    command restores the device (bug hunt E19)."""

    def setUp(self):
        self.fx = Fixture()
        self.initial = kbt.tree_snapshot(self.fx.vol)
        write(self.fx.src / "koreader/git-rev", NEW_REV, 0o644)
        self.fx.manifest["files"].append(dict(source="koreader/git-rev", dest=".adds/koreader/git-rev",
                                              expect=sha(OLD_REV), sha256=sha(NEW_REV)))
        self.fx.manifest["source_root"] = str(self.fx.src)
        self.fx.write_manifest()
        self.common = ["--volume", self.fx.vol, "--fake-volume"]
        self.real_put_file = kbt.put_file
        torn = []

        def put_file(path, data, mode, times=None):
            if path.name == "git-rev" and not torn:
                torn.append(path)
                with open(path, "r+b") as stream:  # write, then fail before truncate
                    stream.write(data)
                raise OSError(errno.EIO, "Input/output error", str(path))
            return self.real_put_file(path, data, mode, times)
        kbt.put_file = put_file

    def tearDown(self):
        kbt.put_file = self.real_put_file
        self.fx.cleanup()

    def main(self, *args):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = kbt.main([str(a) for a in args])
        return code, out.getvalue(), err.getvalue()

    def printed_rollback(self, err):
        line = next(l for l in err.splitlines() if ".py rollback " in l)
        words = shlex.split(line.strip())
        return words[words.index("rollback"):]

    def test_torn_shipped_git_rev_is_a_torn_file_not_an_identity_change(self):
        code, _, err = self.main("install", self.fx.manifest_path, *self.common,
                                 "--private-root", self.fx.private)
        self.assertEqual(code, 1)
        live = (self.fx.vol / ".adds/koreader/git-rev").read_bytes()
        self.assertNotIn(live, (OLD_REV, NEW_REV), "the write should have left a torn git-rev")
        receipt = json.loads((self.fx.batch_dir / "install-receipt.json").read_text())
        self.assertIn(kbt.UNKNOWN_LIVE, receipt["auto_rollback"])
        self.assertIn("--force", self.printed_rollback(err))

        # 1. The batch's own torn write is not a firmware/KOReader update or a different device.
        self.assertNotIn("identity changed", receipt["auto_rollback"],
                         "auto-rollback blamed the batch's own torn git-rev on a device identity change")
        # 2. The printed rollback command restores the device.
        # The printed paths are relative to the working directory: the repo root.
        self.addCleanup(os.chdir, os.getcwd())
        os.chdir(PROJECT)
        code, _, rb_err = self.main(*self.printed_rollback(err))
        self.assertEqual(code, 0, "the printed rollback command failed:\n" + rb_err)
        self.assertEqual((self.fx.vol / ".adds/koreader/git-rev").read_bytes(), OLD_REV)

    def test_rollback_after_reconnect_names_the_torn_file(self):
        """gone_steps says a plain rollback accepts files already restored, still installed or
        missing. With a torn shipped git-rev it should at least name the torn file, not an
        identity change."""
        with self.assertRaises(kbt.InstallFailed):
            kbt.install(self.fx.vol, self.fx.plan(), self.fx.batch_dir, auto_rollback=False)
        with self.assertRaises(kbt.TransferError) as ctx:
            kbt.rollback(self.fx.vol, self.fx.batch_dir)
        self.assertIn(kbt.UNKNOWN_LIVE, str(ctx.exception),
                      "plain rollback reported an identity change instead of the torn file")


if __name__ == "__main__":
    unittest.main(verbosity=2)
