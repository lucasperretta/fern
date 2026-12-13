"""Check the first Home or reader view against the patched, pinned KOReader source."""
# run-host: {repo} {stock}

import importlib.util
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile

ROOT, STOCK = map(Path, sys.argv[1:])
LUAJIT = os.environ["LUAJIT"]


def section(root, file, start, end):
    source = (root / file).read_text()
    first = source.index(start)
    return source[first:source.index(end, first + len(start))]


def check_views(root):
    device = section(root, "frontend/device/generic/device.lua",
                     "    -- Ensure the proper rotation on startup.", "    -- Dithering")
    manager = section(root, "frontend/apps/filemanager/filemanager.lua",
                      "function FileManager:setRotationMode()", "function FileManager:initGesListener()")
    reader = section(root, "frontend/apps/reader/modules/readerview.lua",
                     "function ReaderView:onReadSettings(config)", "    self.page_scroll =")
    code = r"""
local mode, settings, home_rotation
local Screen = {
    DEVICE_ROTATED_UPRIGHT = 0,
    getRotationMode = function() return mode end,
    setRotationMode = function(_, value) mode = value end,
}
local self = { screen = Screen, isKobo = function() return true end }
local logger = { info = function() end }
local os = { getenv = function(key)
    assert(key == "FERN_HOME_ROTATION")
    return home_rotation
end }
local G_reader_settings = {
    readSetting = function(_, key) return settings[key] end,
    isTrue = function(_, key) return settings[key] == true end,
    nilOrFalse = function(_, key) return not settings[key] end,
}
local FileManager, ReaderView = {}, {}
local function start()
""" + device + "end\n" + manager + reader + r"""
end
local function open(which, saved)
    if which == "Home" then
        FileManager:setRotationMode()
    else
        local paging = which == "PDF"
        local view = {
            ui = { paging = paging },
            document = {setTileCacheValidity = function() end},
            resetLayout = function() end,
            onSetRotationMode = function(_, value) Screen:setRotationMode(value) end,
        }
        ReaderView.onReadSettings(view, {
            readSetting = function(_, key)
                if key == (paging and "kopt_rotation_mode" or "copt_rotation_mode") then
                    return saved
                end
            end,
            has = function() return false end,
        })
    end
end
_G.G_defaults = {readSetting = function() end}
for target = 0, 3 do
    local closed, saved = (target + 2) % 4, (target + 1) % 4
    for _, which in ipairs({"Home", "EPUB", "PDF"}) do
        for _, locked in ipairs({false, true}) do
            home_rotation, mode = tostring(target), 0
            settings = {closed_rotation_mode = closed, fm_rotation_mode = saved, lock_rotation = locked}
            start()
            assert(mode == target, "device startup must use Kobo Home rotation " .. target)
            open(which, saved)
            assert(mode == target, which .. " must keep the launch rotation")
            open(which, saved)
            assert(mode == (locked and target or saved), which .. " must consume the launch rotation")
        end
    end
end
for _, invalid in ipairs({false, "", "4", "2.0", " 2", "@fern_home_rotation@"}) do
    home_rotation, mode = invalid, 0
    settings = {closed_rotation_mode = 2}
    start()
    assert(mode == 2, "an ordinary launch uses the closed rotation")
    open("Home")
    assert(mode == 0, "ordinary Home uses the default when no setting exists")
end
"""
    subprocess.run([LUAJIT, "-"], input=code, text=True, check=True)


def check_restart(core):
    launch = section(core, "koreader.sh", '    ./reader.lua "$@" >>crash.log 2>&1',
                     "    # Did we crash?")
    with tempfile.TemporaryDirectory() as work:
        reader = Path(work) / "reader.lua"
        reader.write_text('#!/bin/sh\nprintf "%s:%s\\n" "${FERN_HOME_ROTATION-unset}" "$1"\nexit 85\n')
        reader.chmod(0o755)
        shell = 'export FERN_HOME_ROTATION=2\nset -- a-book\n' + launch + (
            'test "$RETURN_VALUE" = 85 || exit 1\n' + launch +
            'test "$RETURN_VALUE" = 85 || exit 1\ncat crash.log\n'
        )
        result = subprocess.check_output(["/bin/sh", "-c", shell], cwd=work, text=True)
        assert result.splitlines() == ["2:a-book", "unset:a-book"], result


def check_launcher():
    entry = (ROOT / "nickelmenu/koreader").read_text()
    spawn = next(line for line in entry.splitlines() if "cmd_spawn:quiet:" in line)
    _, command = spawn.split("cmd_spawn:quiet:", 1)
    marker = "export FERN_HOME_ROTATION=@fern_home_rotation@; "
    assert command.startswith(marker)
    with tempfile.TemporaryDirectory() as work:
        folder = Path(work)
        (folder / "onboard").mkdir()
        reader = folder / "reader"
        reader.write_text('#!/bin/sh\nprintf "%s\\n" "${FERN_HOME_ROTATION-unset}"\n')
        reader.chmod(0o755)
        for launch_mode in (None, *range(4)):
            translated = command
            if launch_mode is not None:
                translated = translated.replace("@fern_home_rotation@", str(launch_mode), 1)
            translated = translated.replace("/mnt/onboard/.adds/kobo-launch/wifi-launch.trace",
                                            shlex.quote(str(folder / "onboard" / "trace")))
            for helper in ("bluetooth.py", "wifi.py"):
                translated = translated.replace(
                    f"/usr/bin/python3 -I /mnt/onboard/.adds/kobo-launch/{helper}", "true")
            translated = translated.replace("/mnt/onboard/.adds/koreader/koreader.sh", shlex.quote(str(reader)))
            result = subprocess.check_output(["/bin/sh", "-c", translated], text=True)
            expected = f"{launch_mode}\n" if launch_mode is not None else "unset\n"
            assert result == expected, (launch_mode, result)


spec = importlib.util.spec_from_file_location("build_release", ROOT / "release/build-release.py")
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)


class Package:
    components = {}

    def add_file(self, *args):
        pass


with tempfile.TemporaryDirectory() as work:
    build.add_core(Package(), ROOT, STOCK, work)
    core = Path(work) / "core" / build.KOREADER
    check_views(core)
    check_restart(core)
check_launcher()
print("Verified all four startup rotations, Home, EPUB and PDF, lock, ordinary launch and restart")
