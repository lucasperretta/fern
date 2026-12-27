#!/usr/bin/env python3
# run-host: {stock} {fork}
# scans: assets/** icons/** nickelmenu/** patches/** settings/* forks/audiobook.koplugin/**
# tier: everyday
"""KOReader's logo: every place that can show it is known, and Fern shows something else there.

Looks through the code of the pinned KOReader and of all Fern ships, and inside KOReader's archives, such as the one
of the USB storage session. A use outside HANDLED fails, and so does an entry that no longer fits: a KOReader update
or a new patch then needs a look. What each place shows instead is tested where it says.
"""
import hashlib
import io
import re
import sys
import tarfile
import zipfile
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
USES = {"": re.compile(r"koreader\.(?:png|svg|ico)\b"), " (icon)": re.compile(r"\bicon\s*=\s*[\"']koreader[\"']")}
COMMENT = re.compile(r"""--\[(=*)\[.*?\]\1\]|--[^\n]*|("(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')""", re.S)
SESSION = "data/KoboUSBMS.tar.gz"
# Where: how many uses, and the test that shows what a person sees there instead.
HANDLED = {
    "stock/frontend/ui/screensaver.lua": (1, "tests/reading/sleep-screen-black.lua"),
    "stock/frontend/ui/quickstart.lua": (2, "tests/panel/fern-name.lua"),
    "stock/frontend/ui/elements/common_info_menu_table.lua (icon)": (1, "tests/panel/fern-name.lua"),
    "stock/plugins/opds.koplugin/opdspse.lua": (3, "tests/panel/no-koreader-logo.lua"),
    "stock/plugins/httpinspector.koplugin/main.lua": (1, "tests/panel/no-koreader-logo.lua"),
    f"stock/{SESSION}": (1, "tests/radio/kobo-home.py"),
    # The window icon of KOReader for computers: never on a Kobo.
    "stock/frontend/device/sdl/device.lua": (1, None),
    # Fern's own code that puts something else there.
    "patches/2-sleep-screen-plain.lua": (1, "tests/reading/sleep-screen-black.lua"),
    "patches/2-fern-name.lua": (1, "tests/panel/no-koreader-logo.lua"),
    "patches/koreader-v2026.07.1-fern-brand.patch": (1, "tests/radio/kobo-home.py"),
}
WORDS = {".md", ".txt", ".po", ".pot", ".mo"}  # credits, and the text of the guide that Fern leaves out; package.index only lists files
LOGO = re.compile(r"(?:^|/)koreader[^/]*\.(?:png|svg|ico|bmp|jpe?g)$", re.I)


def code(name, data):
    text = data.decode("utf-8", "replace")
    if name.endswith(".lua"):  # its comments show nothing; a text that holds "--" is no comment
        text = COMMENT.sub(lambda match: match[2] or "", text)
    return text


def members(path):
    """The files in an archive, or None when it is none."""
    data = path.read_bytes()
    if tarfile.is_tarfile(path):
        with tarfile.open(path) as archive:
            return [(m.name, archive.extractfile(m).read()) for m in archive.getmembers() if m.isfile()]
    if data[:4] == b"PK\3\4":
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            return [(name, archive.read(name)) for name in archive.namelist() if not name.endswith("/")]
    return None


def scan(places):
    """places: (name, folder). Returns how many files were read, and the uses and pictures of the logo per file."""
    files = [(f"{name}/{path.relative_to(folder)}".removeprefix("./"), path) for name, folder in places
             for path in sorted(folder.rglob("*")) if path.is_file() and ".git" not in path.relative_to(folder).parts]
    logos = {hashlib.sha256(path.read_bytes()).digest() for name, path in files
             if re.fullmatch(r"stock/resources/koreader\.(png|svg)", name)}
    uses = Counter()
    for name, path in files:
        if path.suffix in WORDS or name.startswith("stock/resources/koreader.") or name == "stock/ota/package.index":
            continue
        inside = members(path) if path.suffix in (".gz", ".zip", ".tar", ".tgz", ".bz2", ".xz") else None
        for part, data in inside or [("", path.read_bytes())]:
            if Path(part).suffix in WORDS:
                continue
            if LOGO.search(part or name) or hashlib.sha256(data).digest() in logos:
                uses[name] += 1  # the picture itself, also under another name
            elif b"\0" not in data:
                for kind, use in USES.items():
                    uses[name + kind] += len(use.findall(code(part or name, data)))
    return len(files), len(logos), +uses


def main(stock, fork):
    places = [("stock", stock), ("audiobook", fork)] + [
        (name, ROOT / name) for name in ("assets", "icons", "nickelmenu", "patches", "settings")]
    count, logos, uses = scan(places)
    errors = [] if logos == 2 else [f"KOReader's own logo files: found {logos}, not 2"]
    for name in sorted(set(uses) | set(HANDLED)):
        want, test = HANDLED.get(name, (0, None))
        if uses[name] != want:
            errors.append(f"{name}: uses KOReader's logo {uses[name]} times, {want} are handled")
        elif test and not (ROOT / test).is_file():
            errors.append(f"{name}: {test} is gone")
        else:
            print(f"handled: {name} ({want}), {test or 'never on a Kobo'}")
    print(f"Read {count} files")
    for error in errors:
        print("FAIL " + error)
    print(f"{len(set(uses) | set(HANDLED)) + 1} checks, {len(errors)} failures")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()))
