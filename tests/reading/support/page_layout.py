"""Builds the page layout probes and runs them. Used by tests/reading/page-layout.py.

Two engines are built: "stock" is CREngine at Fern's upstream pin, "fern" is the fork's working tree,
uncommitted changes included. Both draw through the observer of tests/sentence-pagination.
A probe that fails, or answers anything but what it was asked, raises: silence never reads as a pass."""
import fcntl
import itertools
import os
from pathlib import Path
import re
import shutil
import subprocess
from concurrent.futures import ThreadPoolExecutor

REPO = Path(__file__).resolve().parents[3]
HERE = Path(__file__).resolve().parent / "page-layout"
ENGINE = Path(os.environ.get("CRENGINE_FORK") or REPO / "forks/crengine")
PARTS = [f"crengine/{part}" for part in ("include", "qimagescale", "src")]  # what is compiled
STOCK_PIN = "b32a88f"  # the upstream CREngine commit KOReader v2026.07.1 uses
WIDTH, HEIGHT, FONT, MARGIN = 400, 500, 20, 10
LINE = 27  # a line of 20 px Noto Sans, in px
PAGE = HEIGHT - 2 * MARGIN
HINT = 'span[type~="storyteller:sentence-span"] { -cr-hint: keep-inline-sentence; }'


# ---- Build -------------------------------------------------------------------

def xxhash_folder():
    """The folder with xxhash.h: XXHASH_INCLUDE, else a standard one. None when there is none."""
    named = os.environ.get("XXHASH_INCLUDE")
    folders = [named] if named else ["/opt/homebrew/include", "/usr/local/include", "/usr/include"]
    return next((folder for folder in folders if Path(folder, "xxhash.h").is_file()), None)


def missing():
    """What the build cannot do without and does not find here, or an empty string."""
    if not (ENGINE / "crengine").is_dir():
        return "needs the CREngine checkout (set CRENGINE_FORK)"
    if not shutil.which("cmake"):
        return "needs the command cmake"
    if not xxhash_folder():
        return "needs xxhash.h (set XXHASH_INCLUDE)"
    return ""


def run(command, **options):
    done = subprocess.run([str(part) for part in command], capture_output=True, **options)
    if done.returncode:
        output = (done.stdout + done.stderr).decode(errors="replace")
        raise RuntimeError(f"{command[0]} failed ({done.returncode}):\n{output[-4000:]}")
    return done.stdout


def sources(variant):
    """{path: contents} of the parts of one engine that are compiled."""
    if variant == "stock":
        import io
        import tarfile
        with tarfile.open(fileobj=io.BytesIO(run(["git", "-C", ENGINE, "archive", STOCK_PIN, *PARTS]))) as tar:
            return {item.name: tar.extractfile(item).read() for item in tar if item.isfile()}
    names = run(["git", "-C", ENGINE, "ls-files", "-z", "-c", "-o", "--exclude-standard", "--", *PARTS])
    return {name: (ENGINE / name).read_bytes()
            for name in names.decode().split("\0") if name and (ENGINE / name).is_file()}


def build(folder, variant):
    """Build one engine's probes in `folder`. In a folder built before, only what changed is compiled again."""
    tree, out = folder / f"{variant}-src", folder / f"{variant}-build"
    wanted = sources(variant)
    for name, content in wanted.items():
        path = tree / name
        if not path.is_file() or path.read_bytes() != content:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(content)
    for path in list(tree.rglob("*")):
        if path.is_file() and str(path.relative_to(tree)) not in wanted:
            path.unlink()
    run(["cmake", "-S", HERE, "-B", out, "-DCMAKE_BUILD_TYPE=Release", f"-DCRENGINE_DIR={tree}",
         f"-DXXHASH_INCLUDE={xxhash_folder()}"])
    run(["cmake", "--build", out, f"-j{max(2, (os.cpu_count() or 4) // 2)}"])
    return {"page": out / "page-probe", "book": out / "book/probe"}


def build_both(folder, own):
    """Build both engines in `folder`, which other runs may share: they wait for each other, and each
    takes its finished probes to its `own` folder before the next one may build again."""
    folder.mkdir(parents=True, exist_ok=True)
    with open(folder / "lock", "w") as lock, ThreadPoolExecutor(2) as pool:
        fcntl.flock(lock, fcntl.LOCK_EX)
        built = dict(zip(("stock", "fern"), pool.map(lambda variant: build(folder, variant), ("stock", "fern"))))
        return {variant: {name: shutil.copy(probe, own / f"{variant}-{name}") for name, probe in probes.items()}
                for variant, probes in built.items()}


# ---- Documents ---------------------------------------------------------------

def words(count, prefix="w"):
    return " ".join(f"{prefix}{i}" for i in range(count))


def cue(name, text):
    """One narration cue, as Storyteller marks it."""
    return f'<span type="storyteller:sentence-span" id="{name}">{text}</span>'


def page_of(filler, body, after=200, before=""):
    """A document with `body` after `filler` words, which decide how far down the page it starts."""
    return (f"<html><body>{before}<p>Filler {words(filler, 'f')}</p>{body}"
            f"<p>After {words(after, 'a')}</p></body></html>")


# ---- Runs --------------------------------------------------------------------

class Element:
    """Where one element landed: its first and last page, and its top and bottom in the book."""
    def __init__(self, values):
        self.first, self.last, self.top, self.bottom = map(int, values)

    def __eq__(self, other):
        return vars(self) == vars(other)

    def __repr__(self):
        return f"pages {self.first}-{self.last}, y {self.top}-{self.bottom}"

    split = property(lambda self: self.first != self.last)


class Layout:
    """What the probe printed about one layout."""
    def __init__(self, count, renders):
        self.count, self.renders = count, renders  # pages, and full renders so far
        self.pages, self.at, self.drawn, self.notes = [], {}, {}, None  # pages: (top, height, text)

    def same_places(self, other):
        return self.pages == other.pages and self.at == other.at

    def page_drawing(self, word):
        """The page `word` is drawn on. Drawn on none of the pages looked at, or twice, raises."""
        found = [page for page, drawn in self.drawn.items() for run_ in drawn if run_ == word]
        if len(found) != 1:
            raise BadAnswer(f"{word!r} is drawn {len(found)} times on pages {list(self.drawn)}")
        return found[0]


class BadAnswer(RuntimeError):
    """The probe did not print what it was asked for."""


class Answer:
    """The probe's output, taken line by line. CREngine prints its own notice there about a small cache."""
    NOTICE = re.compile(r"CRE WARNING: storage for .*|\s+consider setting or increasing 'cre_storage_size_factor'")

    def __init__(self, text):
        *self.lines, rest = text.split("\n")
        self.lines = [line for line in self.lines if not self.NOTICE.fullmatch(line)]
        self.taken = 0
        if rest:
            raise BadAnswer(f"the output stops inside a line: {rest!r}")

    def take(self, pattern):
        """The next line, which must be this one."""
        line = self.lines[self.taken] if self.taken < len(self.lines) else "nothing"
        found = re.fullmatch(pattern, line)
        if not found:
            raise BadAnswer(f"line {self.taken + 1} should be {pattern!r}, got {line!r}")
        self.taken += 1
        return found.groups()


class Layouts(list):
    """The layouts one script asked for, in order. `text` must hold every answer to the script's
    commands in full and nothing else: each page a layout says it has, each element, each page drawn."""
    def __init__(self, script, text):
        self.partial, self.delayed = None, {}  # delayed: label -> (partial layout set up, number done)
        answer, ids, paged = Answer(text), [], True
        for line in script:
            command, *rest = line.split()
            name = rest[0] if rest else ""
            if command == "ids":
                ids = rest
            elif command == "view":
                paged = name == "pages"
            elif command in ("render", "quiet"):
                count, renders = map(int, answer.take(rf"layout {re.escape(name)} pages=(\d+) full_renders=(\d+)"))
                if not count:
                    raise BadAnswer(f"layout {name} has no pages")
                layout = Layout(count, renders)
                self.append(layout)
                if command == "render":
                    for page in range(count if paged else 0):
                        top, height, words_ = answer.take(rf'page {page} y=(\d+) h=(\d+) text="(.*)"')
                        layout.pages.append((int(top), int(height), words_))
                    for element in ids:
                        layout.at[element] = Element(answer.take(
                            rf"id {re.escape(element)} pages=(\d+)-(\d+) y=(-?\d+)-(-?\d+)"))
            elif command == "draw":
                drawn = answer.take(rf'draw {name} "(.*)"')[0].split()
                if drawn and int(name) >= self[-1].count:
                    raise BadAnswer(f"draws on page {name} of {self[-1].count}")
                self[-1].drawn[int(name)] = drawn
            elif command == "notes":
                self[-1].notes = int(answer.take(r"notes (\d+)")[0])
            elif command == "partial":
                self.partial = answer.take(r"partial ([01])")[0] == "1"
            elif command == "delayed":
                set_up, done = answer.take(rf"delayed {re.escape(name)} ([01]) partials=(\d+)")
                self.delayed[name] = set_up == "1", int(done)
        if answer.taken < len(answer.lines):
            raise BadAnswer(f"not asked for: {answer.lines[answer.taken]!r}")


class Probes:
    def __init__(self, built, stock, scratch):
        self.built, self.scratch, self.numbers = built, scratch, itertools.count()
        self.fixed = [stock / "data/epub.css", stock / "fonts/noto/NotoSans-Regular.ttf"]

    def lay_out(self, variant, document, *commands, css="", ids=""):
        """Lay the document out on a 400 x 500 page. With no commands: one "render"."""
        if isinstance(document, str):
            path = self.scratch / f"{next(self.numbers)}.html"
            path.write_text(document, encoding="utf-8")
        else:
            path = document
        commands = commands or ("render once",)
        script = [f"size {WIDTH} {HEIGHT} {FONT}", f"css {css}", f"ids {ids}", *commands]
        text = run([self.built[variant]["page"], path, *self.fixed], input="\n".join(script).encode()).decode(errors="replace")
        if isinstance(document, str):
            path.unlink()
        try:
            return Layouts(script, text)
        except BadAnswer as problem:
            raise BadAnswer(f"the {variant} probe: {problem}\n{text[-2000:]}") from None

    def sweep(self, look, positions):
        """[(position, look(position))], several at a time."""
        positions = list(positions)
        with ThreadPoolExecutor(os.cpu_count() or 4) as pool:
            return list(zip(positions, pool.map(look, positions)))
