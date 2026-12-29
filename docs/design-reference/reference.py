#!/usr/bin/env python3
"""Build, change and check atlas.html, Fern's design reference. README.md beside this file says how.

    reference.py build                          write atlas.html from the data
    reference.py picture SCREEN/STATE FILE      put a new picture in and rebuild
    reference.py outdated SCREEN/STATE REASON   say that a picture no longer shows today's screen, and rebuild
    reference.py single [FILE]                  make one file to share, with the pictures inside
    reference.py check                          check the data, the page, the code lines and the links

The pictures are in atlas-pictures/, beside the page and each named by its content.
Only `picture` needs Pillow and NumPy, and only the browser part of `check` needs Playwright.
"""
import argparse
import base64
import collections
import copy
import datetime
import hashlib
import html
import io
import json
import os
import re
import shutil
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
PAGE = ROOT / "atlas.html"
FOLDER = ROOT / "atlas-pictures"
SINGLE = ROOT / "atlas-single.html"  # Git ignores it.
# What differs in the single file: where the pictures are, and what the page may load.
PICTURES = ('<script id="pictures" type="application/json">', "</script>")
LOADS = ("img-src 'self'", "img-src data:")
KINDS = ("render", "screenshot")
WHERE = ("Home", "book", "both")
SIZES = [(1264, 1680), (1680, 1264)]  # The screen of the Kobo, upright and turned.
# What the page needs of each part of the data.
SCREEN = ("id", "name", "where", "builder", "trigger", "measurements", "states")
STATE = ("tag", "condition")
PICTURE = ("asset", "kind", "date", "frame", "crop", "bounds", "stored", "colors", "bands")


class Problem(Exception):
    """Something in the data, the page or the command to fix."""


def need(condition, message):
    if not condition:
        raise Problem(message)


# --- Data files ---------------------------------------------------------------

def read(path):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        raise Problem(f"{path.name}: {error}")


def layout(value, depth=0):
    """JSON with one picture or short value per line, so that a change shows as a few lines."""
    flat = json.dumps(value, ensure_ascii=False)
    if not isinstance(value, (dict, list)) or not value or len(flat) + depth <= 110 or "asset" in value:
        return flat
    inner = " " * (depth + 1)
    if isinstance(value, dict):
        rows = [json.dumps(k, ensure_ascii=False) + ": " + layout(v, depth + 1) for k, v in value.items()]
        opening, closing = "{", "}"
    else:
        rows = [layout(v, depth + 1) for v in value]
        opening, closing = "[", "]"
    return opening + "\n" + ",\n".join(inner + row for row in rows) + "\n" + " " * depth + closing


def write(path, value):
    path.write_text(layout(value) + "\n", encoding="utf-8")


def fields(value, names, where):
    need(isinstance(value, dict), f"{where}: this must be an object with {', '.join(names)}")
    lacking = [n for n in names if value.get(n) in (None, "") or n == "states" and not value[n]]
    need(not lacking, f"{where}: {' and '.join(lacking)} {'is' if len(lacking) == 1 else 'are'} missing")


def load(changed=None):
    """All the data, checked for the mistakes that would break the page. `changed` holds files not written yet."""
    data = read(HERE / "reference.json")
    data["measurements"] = read(HERE / "measurements.json")
    data["screens"] = []
    names = [section["id"] for section in data["sections"]]
    need(sorted(names) == sorted(p.stem for p in (HERE / "screens").glob("*.json")),
         "reference.json: each section needs its file in screens/, and each file its section")
    for number, name in enumerate(names):
        path = HERE / "screens" / (name + ".json")
        content = copy.deepcopy(changed[path]) if changed and path in changed else read(path)
        need(isinstance(content, list), f"{path.name}: this must be a list of screens")
        for place, screen in enumerate(content, 1):
            label = isinstance(screen, dict) and (screen.get("id") or screen.get("name")) or f"screen {place}"
            fields(screen, SCREEN, f"{path.name}, {label}")
            for count, state in enumerate(screen["states"], 1):
                tag = isinstance(state, dict) and state.get("tag") or f"state {count}"
                fields(state, STATE, f"{path.name}, {label}/{tag}")
                for picture in state.get("pictures", []):
                    fields(picture, PICTURE, f"{path.name}, {label}/{tag}, a picture")
            data["screens"].append(dict(screen, g=number))
    keys = set()
    for screen in data["screens"]:
        i = screen["id"]
        need(re.fullmatch(r"[a-z0-9-]+", i) and i not in keys and i not in names + ["overview", "all"],
             f"{i}: a screen ID is lowercase, used once, and not the name of a section")
        keys.add(i)
        need(screen["where"] in WHERE, f"{i}: where must be one of {', '.join(WHERE)}")
        for state in screen["states"]:
            key = i + "/" + state["tag"]
            need(re.fullmatch(r"[a-z0-9-]+", state["tag"]) and key not in keys, f"{key}: a state tag is lowercase and used once")
            keys.add(key)
            need(state.get("where", screen["where"]) in WHERE, f"{key}: where must be one of {WHERE}")
            need(bool(state.get("pictures")) != bool(state.get("missing")),
                 f"{key}: give either pictures, or missing with the reason")
            need("outdated" not in state or state.get("pictures"), f"{key}: only a state with a picture can be outdated")
            current = sum("current" in p for p in state.get("pictures", []))
            need(not current or "outdated" in state and current < len(state["pictures"]),
                 f"{key}: `current` is only for the new pictures of a state that still has an old one")
            for picture in state.get("pictures", []):
                check_picture(key, picture, data["backdrops"])
        for part in [screen, *screen["states"]]:
            need(part.get("measurements", screen["measurements"]) in data["measurements"],
                 f"{i}: measurements.json has no set called {part.get('measurements')}")
    for screen in data["screens"]:
        for label, targets in screen.get("opens", {}).items():
            for target in targets:
                need(target in keys, f"{screen['id']}: “{label}” opens {target}, which doesn't exist")
    # A context uses the first picture of a specific state at the same screen size.
    states = {s["id"] + "/" + t["tag"]: t for s in data["screens"] for t in s["states"]}
    for key, state in states.items():
        for picture in state.get("pictures", []):
            context = picture.get("context")
            if context and context != "example":
                target = states.get(context, {}).get("pictures")
                need(context != key and target and not target[0].get("context") and target[0]["frame"] == picture["frame"],
                     f"{key}: context needs another state with a complete picture of the same size: {context}")
            # Forms may have a keyboard and a wait window outside their main border.
            if "windows" in picture:
                need(context and context != "example" and picture["windows"], f"{key}: windows need a background")
                width, height = picture["frame"]
                for x, y, w, h in picture["windows"]:
                    need(x >= 0 and y >= 0 and w > 0 and h > 0 and x + w <= width and y + h <= height,
                         f"{key}: a window leaves the picture")
            if "keyboardTop" in picture:
                need(context and context != "example" and 0 < picture["keyboardTop"] < picture["frame"][1],
                     f"{key}: give the top of the keyboard within the screen")
    for name, address in data["backdrops"].items():
        shown = [t for s in data["screens"] for t in s["states"] if s["id"] + "/" + t["tag"] == address]
        need(shown and shown[0].get("pictures"), f"reference.json: the backdrop {name} is taken from {address}, which has no picture")
        picture = shown[0]["pictures"][0]
        need(picture["frame"] == [*SIZES[0]] and picture["crop"] == [0, 0, *SIZES[0]],
             f"reference.json: the backdrop {name} needs the whole upright screen, 1264 × 1680, in {address}")
        data["backdrops"][name] = picture["asset"]
    for old, new in data["aliases"].items():
        need(old not in keys and new in keys, f"reference.json: the alias {old} must be an old address that leads to one in use")
    return data


def check_picture(key, p, backdrops):
    need(p["kind"] in KINDS, f"{key}: a picture's kind is one of {', '.join(KINDS)}")
    try:
        datetime.date.fromisoformat(p["date"])
    except ValueError:
        raise Problem(f"{key}: {p['date']} is not a date like 2026-01-31")
    width, height = p["frame"]
    for name in ("crop", "bounds"):
        x, y, w, h = p[name]
        need(x >= 0 and y >= 0 and w > 0 and h > 0 and x + w <= width and y + h <= height, f"{key}: {name} leaves the picture")
    need(p.get("backdrop", "Paper") in [*backdrops, "Paper"], f"{key}: unknown backdrop {p.get('backdrop')}")


def used(data):
    return set(data["backdrops"].values()) | {
        p["asset"] for s in data["screens"] for t in s["states"] for p in t.get("pictures", [])}


# --- The page -----------------------------------------------------------------

def stored():
    """The pictures in the folder, by content hash. Nothing else may stand there, because no scan can read it."""
    found = {}
    for path in sorted(FOLDER.glob("*")):
        if path.name == ".DS_Store" or path.name.startswith("._"):  # macOS adds them, and Git ignores them.
            continue
        need(path.is_file() and re.fullmatch(r"[0-9a-f]{16}\.webp", path.name), f"{FOLDER.name}/{path.name} is not a picture of the page")
        found[path.stem] = path.read_bytes()
    return found


def check_file(name, blob):
    """The privacy scan can't read a picture, so nothing else may stand in its file."""
    need(hashlib.sha256(blob).hexdigest()[:16] == name, f"the picture {name} is damaged")
    size = int.from_bytes(blob[16:20], "little")
    need(blob[:4] == b"RIFF" and blob[4:8] == (len(blob) - 8).to_bytes(4, "little") and blob[8:16] == b"WEBPVP8 "
         and blob[20 + size:] == bytes(size % 2), f"the picture {name} is not a WebP with only its image")


def compact(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":")).replace("<", "\\u003c")


def compose(data, pictures):
    """atlas.html as text. The same data and pictures always give the same bytes."""
    screens, routes, names = data["screens"], {}, used(data)
    rank = {"render": 0, "screenshot": 0, "outdated": 1, "missing": 2}
    for screen in screens:
        for state in screen["states"]:
            routes[screen["id"] + "/" + state["tag"]] = screen["id"] + "/" + state["tag"]
            state["seen"] = "missing" if "missing" in state else "outdated" if "outdated" in state else state["pictures"][0]["kind"]
            state["pics"] = state.pop("pictures", [])
            state.setdefault("reach", screen["trigger"])
        order = [rank[t["seen"]] for t in screen["states"]]
        screen["first"] = order.index(min(order))
        screen["outdated"] = any("outdated" in t for t in screen["states"])
        routes[screen["id"]] = screen["id"] + "/" + screen["states"][screen["first"]]["tag"]
    for old, new in data["aliases"].items():
        routes[old] = routes[new]
    for screen in screens:
        targets = [t.split("/")[0] for v in screen.get("opens", {}).values() for t in v]
        around = [s["id"] for s in screens if s["g"] == screen["g"]]
        place = around.index(screen["id"])
        related = dict.fromkeys(targets + around[place + 1:] + around[:place])
        related.pop(screen["id"], None)
        screen["related"] = list(related)[:6]
    lacking = sorted(names - set(pictures))
    need(not lacking, f"these pictures are in the data but not in {FOLDER.name}/: {', '.join(lacking[:6])}. "
                      f"Take each back from the commit that has it: git checkout COMMIT -- {FOLDER.name}/NAME.webp")
    for name in sorted(names):
        check_file(name, pictures[name])
    top = {"date": day(data["date"]), "groups": [[s["id"], s["name"], s["icon"]] for s in data["sections"]],
           "backdrops": data["backdrops"], "routes": routes}
    text = ("{" + "".join(f"{json.dumps(k)}:{compact(v)},\n" for k, v in top.items())
            + '"measurements":{\n' + ",\n".join(json.dumps(k) + ":" + compact(v) for k, v in data["measurements"].items())
            + '\n},\n"screens":[\n' + ",\n".join(map(compact, screens)) + "\n]}")
    plain = "".join(
        f"<details><summary>{html.escape(s['name'])} · {len(s['states'])}</summary><p>{html.escape(s['trigger'])}</p>"
        f"<p>{html.escape(' · '.join(t['tag'] for t in s['states']))}</p></details>\n" for s in screens)
    static = ("<noscript><style>aside,.bar{display:none}main{margin:0}article{padding:24px}summary{cursor:pointer}</style>"
              f"<article><h1>Fern design reference</h1>\n{plain}</article></noscript>")
    page = (HERE / "page.html").read_text(encoding="utf-8")
    for mark, part in [("/*STYLE*/", (HERE / "page.css").read_text(encoding="utf-8").strip()), ("<!--STATIC-->", static),
                       ("/*SCRIPT*/", (HERE / "page.js").read_text(encoding="utf-8").strip()), ("/*DATA*/", text),
                       ("/*PICTURES*/", json.dumps(FOLDER.name + "/"))]:
        need(page.count(mark) == 1, f"page.html must hold {mark} once")
        page = page.replace(mark, part)
    return page


def day(date):
    d = datetime.date.fromisoformat(date)
    return f"{d:%B} {d.day}, {d.year}"


def build(new=None, changed=None):
    """Write the new pictures, the page and the changed data files, then drop the pictures no state uses.
    Nothing is written when something is wrong."""
    data, pictures = load(changed), {**stored(), **(new or {})}
    names = used(data)
    page = compose(data, pictures)
    for name, blob in (new or {}).items():
        FOLDER.mkdir(exist_ok=True)
        (FOLDER / (name + ".webp")).write_bytes(blob)
    PAGE.write_text(page, encoding="utf-8")
    for path, value in (changed or {}).items():
        write(path, value)
    for name in sorted(set(pictures) - names):
        (FOLDER / (name + ".webp")).unlink()
        print(f"Removed {FOLDER.name}/{name}.webp, which no state uses.")
    print(f"atlas.html: {len(page.encode()):,} bytes, SHA-256 {hashlib.sha256(page.encode()).hexdigest()}")


def single(args):
    """The page with its pictures inside."""
    need(args.file.resolve() != PAGE, "give the single file another name than the page")
    pictures = stored()
    page = compose(load(), pictures)
    need(PAGE.is_file() and page == PAGE.read_text(encoding="utf-8"), "atlas.html is not what the data gives. Run build first")
    if args.design:
        # The offline design file keeps measured pixels and links. Source notes stay in the working reference.
        data = load()
        data["measurements"] = {}
        for screen in data["screens"]:
            for item in [screen, *screen["states"]]:
                item.pop("builder", None)
        page = compose(data, pictures)
    inside = "{\n" + ",\n".join(f'"{name}":"{base64.b64encode(pictures[name]).decode()}"' for name in sorted(used(load()))) + "\n}"
    for old, new in [LOADS, (json.dumps(FOLDER.name + "/").join(PICTURES), inside.join(PICTURES))]:
        need(page.count(old) == 1, f"the page must hold {old} once")
        page = page.replace(old, new)
    try:
        args.file.write_text(page, encoding="utf-8")
    except OSError as error:
        raise Problem(f"{args.file} can't be written: {error.strerror}")
    print(f"{args.file}: {len(page.encode()):,} bytes, with every picture inside")


# --- One picture --------------------------------------------------------------

def find(key):
    """The file, its content and the state for SCREEN/STATE."""
    load()
    i, _, tag = key.partition("/")
    for path in sorted((HERE / "screens").glob("*.json")):
        screens = read(path)
        for screen in screens:
            for state in screen["states"]:
                if (screen["id"], state["tag"]) == (i, tag):
                    return path, screens, state
    raise Problem(f"there is no state {key}. Write it as screen/state, for example home/covers-ready")


OUTLINES = [(53, 53, 53), (49, 56, 47), (0, 0, 0)]  # Fern windows without color, with color, and stock windows.


def runs(line):
    import numpy as np
    edges = np.flatnonzero(np.diff(np.concatenate(([0], line.astype(np.int8), [0]))))
    return list(zip(edges[::2], edges[1::2]))


def join(a, b):
    x, y = min(a[0], b[0]), min(a[1], b[1])
    return [x, y, max(a[0] + a[2], b[0] + b[2]) - x, max(a[1] + a[3], b[1] + b[3]) - y]


def windows(a):
    """Outer borders of the framed windows, the largest first, without shadows."""
    import numpy as np
    height, width, _ = a.shape
    found = []
    for color in OUTLINES:
        ink = (a == np.array(color)).all(axis=2)
        lines = [(int(y), int(s), int(e)) for y in np.flatnonzero(ink.sum(axis=1) >= .2 * width)
                 for s, e in runs(ink[y]) if .2 * width <= e - s < width - 4]
        for y, s, e in lines:
            for z, s2, e2 in reversed(lines):
                if z - y < 60:
                    break
                if abs(s - s2) > 8 or abs(e - e2) > 8:
                    continue
                middle = slice(y + 45, z - 45) if z - y > 98 else slice((y + z) // 2 - 4, (y + z) // 2 + 4)
                left = [x for x in range(max(0, min(s, s2) - 40), min(s, s2) + 8) if ink[middle, x].mean() > .97]
                right = [x for x in range(max(e, e2) - 8, min(width, max(e, e2) + 40)) if ink[middle, x].mean() > .97]
                if left and right:
                    found.append([left[0], y, right[-1] - left[0] + 1, z - y + 1])
                    break
    return sorted((b for b in found if b[2] * b[3] >= 9000), key=lambda b: -b[2] * b[3])


def panel(a):
    """The panel, from below the status bar or the folder header to its lower outline."""
    import numpy as np
    flat = (np.abs(a - a[:, :1]).max(axis=2) <= 2).all(axis=1)
    lower = [y for y in range(300, a.shape[0] - 4)
             if flat[y - 3:y + 1].all() and np.abs(a[y + 1, 0] - a[y, 0]).max() > 40 and np.abs(a[y - 4, 0] - a[y, 0]).max() > 40
             and any((np.abs(a[y, 0] - np.array(c)) <= 2).all() for c in OUTLINES + [(206, 199, 208)])]
    heads = [y for y in (99, 116) if flat[y - 1:y + 1].all() and a[y].min() <= 250]
    if heads and lower:
        return [0, heads[-1] + 1, a.shape[1], lower[0] - heads[-1]]


def find_bounds(image, old):
    """The screen itself, without the status bar, the page behind it or the shadow."""
    import numpy as np
    whole = [0, 0, *image.size]
    if old and old["bounds"][2:] == old["frame"]:
        return whole, "the whole picture, as before"
    a = np.asarray(image).astype(np.int16)
    framed, pan = windows(a), panel(a)
    box = framed[0] if framed else None
    for other in framed[1:]:
        if other[2] > .3 * image.width and join(box, other) not in (box, other):
            box = join(box, other)
    if pan and (not box or not old or old["bounds"][0] == 0):
        if box and box[1] + box[3] > pan[1] + pan[3]:
            pan = join(pan, box)
        return [int(v) for v in pan], "the panel found in the picture"
    if box:
        return [int(v) for v in box], "the window found in the picture"
    if old and old["frame"] == list(image.size):
        return old["bounds"], "those of the picture before, because no window was found"
    return whole, "the whole picture, because no window was found"


def colors(image, bounds):
    """Up to four colors inside the bounds, most common first."""
    import numpy as np
    x, y, w, h = bounds
    pixels = np.asarray(image)[y:y + h, x:x + w].reshape(-1, 3)
    codes, counts = np.unique(pixels.astype(np.int64) @ [65536, 256, 1], return_counts=True)
    best = sorted(zip(-counts, codes))[:4]
    return ["#%06x" % code for n, (count, code) in enumerate(best) if not n or -count >= .004 * len(pixels)]


def bands(image, bounds):
    """The first twelve runs of three or more dark rows, without the frame and the rail."""
    import numpy as np
    x, y, w, h = bounds
    rail = x == 0 and 0 < y < 200 and h > 150 and image.getpixel((0, y + 33)) in [(233, 238, 224), (235, 235, 235)]
    left, right = max(x + 15, 160) if rail else x + 15, x + w - 15
    if right <= left or h <= 32:
        return []
    ink = np.asarray(image.crop((left, y + 15, right, y + h - 15)).convert("L")) < 135
    found = []
    for top, end in runs(ink.any(axis=1)):
        if end - top >= 3:
            across = np.flatnonzero(ink[top:end].any(axis=0))
            found.append([int(v) for v in (left + across[0], y + 15 + top, across[-1] - across[0] + 1, end - top)])
    return found[:12]


def picture(args):
    try:
        from PIL import Image
        import numpy  # noqa: F401
    except ImportError:
        raise Problem("this step needs Pillow and NumPy: python3 -m pip install pillow numpy")
    path, screens, state = find(args.state)
    before = state.get("pictures", [])
    page = args.page or (1 if len(before) < 2 else 0)
    need(page, f"{args.state} has {len(before)} pictures. Say which one with --page")
    need(1 <= page <= len(before) + 1, f"--page goes from 1 to {len(before) + 1} here")
    try:
        with Image.open(args.file) as source:
            image = source.convert("RGB")
    except FileNotFoundError:
        raise Problem(f"there is no file {args.file}")
    except (OSError, ValueError, SyntaxError, Image.DecompressionBombError):
        raise Problem(f"{args.file} is not a picture that can be read")
    old = before[page - 1] if page <= len(before) else None
    sizes = list(dict.fromkeys([*SIZES, *(tuple(p["frame"]) for p in before)]))
    need(image.size in sizes, f"{args.file} is {image.width} × {image.height}. Give the whole screen in its own size: "
                              + " or ".join(f"{w} × {h}" for w, h in sizes))
    if args.bounds:
        need(re.fullmatch(r"\d+(,\d+){3}", args.bounds), "--bounds is x,y,width,height in pixels of the file, such as 0,117,1264,806")
        bounds, how = [int(v) for v in args.bounds.split(",")], "as given"
    else:
        bounds, how = find_bounds(image, old)
    size = [max(1, round(v / 2)) for v in image.size]
    data = io.BytesIO()
    image.resize(size, Image.Resampling.LANCZOS).save(data, format="WEBP", method=4, quality=70, exif=b"", icc_profile=b"")
    blob = data.getvalue()
    name = hashlib.sha256(blob).hexdigest()[:16]
    entry = {"asset": name, "kind": "screenshot" if args.screenshot else "render",
             "date": args.date or datetime.date.today().isoformat()}
    note = args.note if args.note is not None else (old or {}).get("note")
    if note:
        entry["note"] = note
    entry.update(frame=list(image.size), crop=[0, 0, *image.size], bounds=bounds, stored=size, colors=[], bands=[])
    check_picture(args.state, entry, {})
    entry.update(colors=colors(image, bounds), bands=bands(image, bounds))
    before[page - 1:page] = [entry]
    was, left = state.get("outdated"), []
    if was:
        entry["current"] = True
        left = [n for n, p in enumerate(before, 1) if "current" not in p]
        if not left:
            del state["outdated"]
            for p in before:
                del p["current"]
    state.pop("missing", None)
    state.pop("pictures", None)
    state["pictures"] = before
    build({name: blob}, {path: screens})
    print(f"{args.state}: {len(blob):,} bytes. Bounds {bounds}, {how}.")
    if note and args.note is None:
        print(f"Kept the note “{note}” If it is no longer true, run this again with --note.")
    dropped = [k for k in ("backdrop", "fill", "sheet") if k in (old or {})]
    if dropped:
        print(f"Dropped {', '.join(dropped)}: the old picture was only a part, and the new one is whole.")
    if left:
        print(f"The state stays outdated until picture {' and '.join(map(str, left))} is replaced too: {was}")
    elif was:
        print("The state is no longer outdated.")
    same = [s["id"] + "/" + t["tag"] for s in load()["screens"] for t in s["states"]
            if old and any(p["asset"] == old["asset"] for p in t.get("pictures", []))]
    if same:
        print(f"The old picture still shows in {', '.join(same)}. Replace it there too, or mark it outdated.")
    print(f"Look at atlas.html#{args.state} in both views: Isolated must show the screen itself. If not, give --bounds.")
    print(f"If it shows nothing private, add {name} to looked-at.txt beside this script. Until then the public export stops.")


def outdated(args):
    path, screens, state = find(args.state)
    need(state.get("pictures"), f"{args.state} has no picture, so there is nothing to mark")
    need(args.reason.strip(), "say what changed")
    pictures = state.pop("pictures")
    for p in pictures:
        p.pop("current", None)
    state["outdated"] = args.reason.strip()
    state["pictures"] = pictures
    build(changed={path: screens})
    print(f"{args.state} is marked outdated.")


# --- Check --------------------------------------------------------------------

CITED = re.compile(r"((?:[\w.-]+/)*[\w.-]+\.(?:lua|sh|patch|cpp|cc|c|h|md|py|json))\b(?::(\d[\d–, -]*))?")


def strings(value):
    if isinstance(value, str):
        yield value
    elif isinstance(value, dict):
        for v in value.values():
            yield from strings(v)
    elif isinstance(value, list):
        for v in value:
            yield from strings(v)


def stock_tree(given):
    """The stock KOReader tree: as given, KOREADER_STOCK, or the one tests/setup-host.sh keeps, as tests/run-host.sh finds it."""
    tree = given or os.environ.get("KOREADER_STOCK")
    if not tree:
        note = Path(os.environ.get("FERN_TEST_CACHE") or Path.home() / ".cache/fern-test") / "host-env"
        found = note.is_file() and re.search(r"^KOREADER_STOCK=(.+)$", note.read_text(encoding="utf-8"), re.M)
        tree = found and found[1]
    return Path(tree) if tree else None


def check_code(data, code, stock):
    """Each cited file exists and has the cited lines. What the lines say needs a reader."""
    cited = collections.defaultdict(dict)
    parts = [(f"screens/{data['sections'][s['g']]['id']}.json, {s['id']}", s) for s in data["screens"]]
    parts += [(f"measurements.json, {name}", part) for name, part in data["measurements"].items()]
    for owner, part in parts:
        for x in strings(part):
            for f, n in CITED.findall(x):
                if "/" in f or n:
                    cited[f, n.strip(" ,")][owner] = True
    problems, opened, skipped = [], 0, collections.Counter()
    if stock and not (stock / "frontend/ui/widget/titlebar.lua").is_file():
        problems.append(f"{stock} is not a stock KOReader tree. Set KOREADER_STOCK or --koreader")
        stock = None
    for (file, lines), owners in sorted(cited.items()):
        top = "/".join(file.split("/")[:2])
        if file.startswith("plugins/storytellersync.koplugin/"):
            skipped["Storyteller Sync, another project's plugin"] += 1
            continue
        if file.startswith(("frontend/", "plugins/")) or file in ("koreader.sh", "reader.lua"):
            if not stock:
                skipped["KOReader (no stock tree: run tests/setup-host.sh, or set KOREADER_STOCK)"] += 1
                continue
            path = stock / file
        else:
            if file.startswith("forks/") and not (code / top).is_dir():
                skipped[top + " (not in this checkout)"] += 1
                continue
            path = code / file
        if not path.is_file():
            problems.append(f"{'; '.join(owners)}: {file}{':' if lines else ''}{lines} doesn't exist")
            continue
        last = len(path.read_text(encoding="utf-8", errors="replace").splitlines())
        if any(not 0 < int(n) <= last for n in re.findall(r"\d+", lines)):
            problems.append(f"{'; '.join(owners)}: {file}:{lines} goes past line {last}")
        opened += 1
    return problems, opened, skipped


def check_links(data):
    """Every link to the page from the project's Markdown opens a section, a screen or a state."""
    known = {"", "overview", "all", *data["aliases"]} | {s["id"] for s in data["sections"]}
    for s in data["screens"]:
        known |= {s["id"], *(s["id"] + "/" + t["tag"] for t in s["states"])}
    sections = tuple(s["id"] + "/" for s in data["sections"])
    problems, count = [], 0
    files = [*ROOT.glob("*.md"), *(p for d in ("docs", ".claude", "release") for p in (ROOT / d).rglob("*.md"))]
    for path in files:
        for target, address in re.findall(r"\]\(([^)#\s]*atlas\.html)(?:#([^)\s]*))?\)", path.read_text(encoding="utf-8")):
            count += 1
            # The public repo's own files live under release/public/ and link from its root.
            base = path.parent
            if not (base / target).resolve() == PAGE and "release/public" not in path.as_posix():
                problems.append(f"{path.relative_to(ROOT)}: {target} is not atlas.html")
            address = re.sub(r"~\d+$", "", address)
            if address not in known and not (address.startswith(sections) and address.split("/", 1)[1] in known):
                problems.append(f"{path.relative_to(ROOT)}: atlas.html#{address} opens nothing")
    return problems, count


def check_browser(program, address):
    """Open a copy of the page and its pictures, offline, at two widths, and go to every address."""
    from playwright.sync_api import Error, sync_playwright
    problems = []
    with tempfile.TemporaryDirectory() as folder, sync_playwright() as play:
        copy = Path(folder) / "atlas.html"
        copy.write_bytes(PAGE.read_bytes())
        shutil.copytree(FOLDER, copy.with_name(FOLDER.name))
        browser = play.chromium.launch(executable_path=program)
        opened = 0
        for width, height in ((1440, 900), (390, 844)):
            context = browser.new_context(viewport={"width": width, "height": height}, offline=True)
            tab = context.new_page()
            tab.on("console", lambda m: problems.append(f"console: {m.text}"))
            tab.on("pageerror", lambda e: problems.append(f"error: {e}"))
            tab.on("request", lambda r: r.url.startswith(("file:", "data:")) or problems.append(f"request: {r.url}"))
            tab.goto(copy.as_uri())
            opened += tab.evaluate(BROWSER)
            wrong = tab.evaluate("wrong")
            problems += [f"{width} px: {x}" for x in wrong]
            context.close()
        # The Inspector must explain missing pictures even in the smaller single file.
        single_file = copy.with_name("single.html")
        single(argparse.Namespace(file=single_file, design=True))
        tab = browser.new_context(offline=True).new_page()
        tab.goto(single_file.as_uri() + "#" + address)
        reasons = {s["id"] + "/" + t["tag"]: t["missing"] for s in load()["screens"]
                   for t in s["states"] if "missing" in t}
        problems += tab.evaluate('''reasons => Object.entries(reasons).flatMap(([key, reason]) => {
            history.pushState({}, '', '#' + key);
            render();
            return $('.inspector').textContent.includes(reason) ? [] : [key + ' lacks a reason in the single file'];
        })''', reasons)
        tab.context.close()
        # A picture that isn't there must say so.
        for path in copy.with_name(FOLDER.name).iterdir():
            path.unlink()
        tab = browser.new_context(offline=True).new_page()
        tab.goto(copy.as_uri() + "#" + address)
        try:
            tab.locator(".viewport .absent").wait_for(timeout=5000)
        except Error:
            problems.append(f"{address} doesn't say that its picture is missing")
        browser.close()
    return problems, opened


BROWSER = """async()=>{
 window.wrong=[];let n=0;
 const go=h=>{history.pushState({},'',h);render()},wide=h=>{if(root.scrollWidth>innerWidth)wrong.push(h+' scrolls sideways')};
 for(const h of ['#overview','#all',...groups.map(g=>'#'+g[0])]){go(h);wide(h);n++;
  if(current>=0||(h==='#overview')!==summary||h!=='#overview'&&h!=='#all'&&section<0)wrong.push(h+' opens something else')}
 for(const [from,to] of Object.entries(D.routes)){
  const [id,tag]=to.split('/');
  for(const h of ['#'+from,'#'+groups[records[byId.get(id)].g][0]+'/'+to]){go(h);n++;
   if(records[current]?.id!==id||state(current)?.tag!==tag)wrong.push(h+' opens something else')}
  if(from!==to)continue;
  if(state(current).missing&&!$('.inspector').textContent.includes(state(current).missing))wrong.push(to+' has no reason for its missing picture');
  for(let k=0;k<state(current).pics.length;k++){
   if(k)go('#'+to+'~'+k);
   const box=$('.viewport canvas');
   for(let t=0;t<200&&!box?.dataset.ready;t++)await new Promise(r=>setTimeout(r,10));
   if(!box?.dataset.ready)wrong.push(to+' shows no picture')}
  wide(to);
  for(const a of $$('#content a[href^="#"]'))if(locate(a.getAttribute('href'))[4])wrong.push(to+' has a dead link '+a.getAttribute('href'))
 }
 return n}"""


def check(args):
    failed = []

    def report(name, problems, detail):
        print(("✅ " if not problems else "❌ ") + name + ": " + detail)
        for problem in problems[:20]:
            print("   " + problem)
        if len(problems) > 20:
            print(f"   and {len(problems) - 20} more")
        failed.extend(problems)

    data = load()
    states = [t for s in data["screens"] for t in s["states"]]
    shown = [t for t in states if t.get("pictures")]
    report("Data", [], f"{len(data['screens'])} screens, {len(states)} states; {len(shown)} with a picture, "
                       f"{sum('outdated' in t for t in states)} of them outdated; {len(states) - len(shown)} missing")
    kept = stored()
    extra = set(kept) - used(data)
    need(PAGE.is_file(), "there is no atlas.html. Run build")
    same = compose(load(), kept) == PAGE.read_text(encoding="utf-8")
    report("Page", ([] if same else ["atlas.html is not what the data gives. Run build, and never edit the page"])
           + [f"the picture {x} is in no state" for x in sorted(extra)],
           f"{PAGE.stat().st_size:,} bytes, and {len(kept)} pictures of {sum(map(len, kept.values())):,} bytes; a rebuild " + ("gives" if same else "does not give") + " the same bytes")
    problems, opened, skipped = check_code(data, args.code.resolve(), stock_tree(args.koreader))
    report("Code lines", problems, f"{opened} looked up")
    for name, count in skipped.items():
        print(f"⚠️ Skipped: {count} code lines of {name}")
    problems, count = check_links(data)
    report("Links from the docs", problems, str(count))
    try:
        from playwright.sync_api import Error
    except ImportError:
        print("⚠️ Skipped: the browser check needs Playwright and its Chromium")
        return 1 if failed else 0
    address = next(s["id"] + "/" + t["tag"] for s in data["screens"] for t in s["states"] if t.get("pictures"))
    try:
        problems, opened = check_browser(args.chromium, address)
    except Error as error:
        report("Browser", [str(error).splitlines()[0]], "it stopped. Is Chromium installed? python3 -m playwright install chromium")
    else:
        report("Browser", problems, f"{opened} addresses opened offline, at 1440 and 390 px wide")
    return 1 if failed else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("build", help="write atlas.html from the data")
    p = commands.add_parser("picture", help="put a new picture in and rebuild")
    p.add_argument("state", metavar="SCREEN/STATE")
    p.add_argument("file", type=Path, help="the whole screen, in its own size")
    p.add_argument("--page", type=int, help="which picture of the state, from 1; the next number adds one")
    p.add_argument("--screenshot", action="store_true", help="it was captured on a Kobo; otherwise it is a render")
    p.add_argument("--date", help="the day it was made, such as 2026-01-31; otherwise today")
    p.add_argument("--note", help="what a reader must know about the picture; without it the old note stays")
    p.add_argument("--bounds", metavar="X,Y,W,H", help="where the screen itself is, in pixels of the file")
    p = commands.add_parser("outdated", help="say that a picture no longer shows today's screen, and rebuild")
    p.add_argument("state", metavar="SCREEN/STATE")
    p.add_argument("reason", help="what changed, in a sentence")
    p = commands.add_parser("single", help="make one file to share, with the pictures inside")
    p.add_argument("--design", action="store_true", help="leave out code references and capture notes")
    p.add_argument("file", type=Path, nargs="?", default=SINGLE, help="where to write it; otherwise atlas-single.html beside the page")
    p = commands.add_parser("check", help="check the data, the page, the code lines and the links")
    p.add_argument("--code", type=Path, default=ROOT, help="another checkout of Fern to look the code lines up in")
    p.add_argument("--koreader", type=Path, help="the stock KOReader tree; otherwise KOREADER_STOCK, then the one of tests/setup-host.sh")
    p.add_argument("--chromium", help="the Chromium to use; otherwise the one of Playwright")
    args = parser.parse_args()
    try:
        if args.command == "build":
            build()
        elif args.command == "picture":
            picture(args)
        elif args.command == "outdated":
            outdated(args)
        elif args.command == "single":
            single(args)
        else:
            return check(args)
    except Problem as problem:
        print(f"❌ {problem}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
