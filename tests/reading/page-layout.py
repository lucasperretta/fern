#!/usr/bin/env python3
# run-host:
# covers: forks/crengine/crengine/include/** forks/crengine/crengine/qimagescale/* forks/crengine/crengine/src/*
# covers: tests/sentence-pagination/*
# covers: tests/reading/support/page_layout.py tests/reading/support/page-layout/*
# tier: tools
# limit: 900
"""Fern's CREngine keeps fitting narration cues together. A cue that would cross the foot of
a page moves to the next one, and nothing else about the page changes. Every case lays real documents
out with stock CREngine and with Fern's, most of them at many places down the page.

The cases that lay pages out are skipped by name without the CREngine checkout (forks/crengine or
CRENGINE_FORK), CMake or xxhash.h (in XXHASH_INCLUDE or a standard include folder). The engines also need
FreeType, HarfBuzz, libjpeg, libpng, zlib, zstd and utf8proc. PAGINATION_BUILD keeps the build in a folder,
which several runs may share, so the next run compiles only what changed. FriBidi is not part of this build: right-to-left text is laid out, not reordered."""

import atexit
import contextlib
import io
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile

sys.path[:0] = [str(Path(__file__).resolve().parent / "support"),
                str(Path(__file__).resolve().parents[1] / "sentence-pagination")]
import audit  # noqa: E402
import page_layout  # noqa: E402
from page_layout import HINT, LINE, PAGE, cue, page_of, words  # noqa: E402

STOCK_TREE = Path(os.environ["KOREADER_STOCK"])
# KOReader's own rule for footnotes shown at the foot of the page (css_tweaks.lua, footnote-inpage_epub).
NOTE = '*[type~="footnote"] { -cr-hint: footnote-inpage; margin: 0 !important; }'
PIXEL = ("data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAAAAAA6mKC9AAAADUlEQVR4nGNgGAXIAAABEAABoJMR"
         "pQAAAABJRU5ErkJggg==")
probes = None
unavailable = page_layout.missing()


def setUpModule():
    global probes
    if unavailable:
        return
    scratch = Path(tempfile.mkdtemp())
    atexit.register(shutil.rmtree, scratch, True)  # also when the build fails
    kept = os.environ.get("PAGINATION_BUILD")
    probes = page_layout.Probes(page_layout.build_both(Path(kept) if kept else scratch / "build", scratch),
                                STOCK_TREE, scratch)


def both(document, css=HINT, ids="", *commands):
    """The document's first layout in stock and in Fern."""
    return tuple(probes.lay_out(engine, document, *commands, css=css, ids=ids)[0] for engine in ("stock", "fern"))


class ProbeAnswers(unittest.TestCase):
    """Only the whole answer to a script is read. Runs without the engines."""
    def refused(self, script, whole, cuts):
        layouts = page_layout.Layouts(script, whole)
        for what, line, instead in cuts:
            with self.subTest(what):
                self.assertIn(line, whole)
                with self.assertRaises(page_layout.BadAnswer):
                    page_layout.Layouts(script, whole.replace(line, instead))
        return layouts

    def test_every_page_and_element(self):
        first, second = 'page 0 y=0 h=459 text="Filler f0"\n', 'page 1 y=459 h=81 text="Cue 1"\n'
        place = "id c1 pages=1-1 y=459-513\n"
        whole = f"layout enhanced pages=2 full_renders=1\n{first}{second}{place}"
        layout, = self.refused(["ids c1", "render enhanced"], whole, (
            ("no page after the first", second, ""), ("no page", first + second, ""), ("a page twice", second, second * 2),
            ("the pages in another order", first + second, second + first),
            ("no element", place, ""), ("an element the document lacks", place, "id c1 missing\n"),
            ("another layout", "layout enhanced", "layout legacy"), ("a line cut short", "513\n", "513"),
            ("a line nobody asked for", place, place + "notes 1\n"), ("nothing", whole, "")))
        self.assertEqual((layout.pages[1], layout.at["c1"].first), ((459, 81, "Cue 1"), 1))

    def test_page_counts_of_a_view_switch(self):
        script = ["quiet first", "view scroll", "quiet scroll1", "view pages", "quiet pages1"]
        whole = "".join(f"layout {label} pages=71 full_renders=1\n" for label in ("first", "scroll1", "pages1"))
        layouts = self.refused(script, whole, (("every page count is 0", "pages=71", "pages=0"),
                                               ("one page count is 0", "first pages=71", "first pages=0"),
                                               ("no layout after a switch", "layout pages1 pages=71 full_renders=1\n", "")))
        self.assertEqual([layout.renders for layout in layouts], [1, 1, 1])

    def test_partial_layouts_of_a_view_switch(self):
        scroll, pages = "delayed scroll 0 partials=0\n", "delayed pages 0 partials=0\n"
        layouts = self.refused(["partial", "delayed shorter", "delayed scroll", "delayed pages"],
                               f"partial 1\ndelayed shorter 1 partials=0\n{scroll}{pages}", (
            ("neither switch answers", scroll + pages, ""), ("the first switch does not", scroll, ""),
            ("the second does not", pages, ""), ("partial layouts do not", "partial 1\n", "")))
        self.assertEqual(layouts.delayed, {"shorter": (True, 0), "scroll": (False, 0), "pages": (False, 0)})

    def test_a_marker_and_its_cue(self):
        script = ["ids", "render once", "draw 0", "draw 1"]
        drawn = 'draw 1 "• Opening sentence"\n'
        whole = ('layout once pages=2 full_renders=1\npage 0 y=0 h=459 text="Filler"\npage 1 y=459 h=81 text="Opening"\n'
                 'draw 0 "Filler f0"\n' + drawn)
        layout, = self.refused(script, whole, (("no draw of the second page", drawn, ""),))
        self.assertEqual((layout.page_drawing("•"), layout.page_drawing("Opening")), (1, 1))
        for what, seen in (("no marker", whole.replace("• ", "")), ("two markers", whole.replace("• ", "• • ")),
                           ("a marker on both pages", whole.replace("Filler f0", "Filler •"))):
            with self.subTest(what), self.assertRaises(page_layout.BadAnswer):
                page_layout.Layouts(script, seen)[0].page_drawing("•")
        page_layout.Layouts(script + ["draw 2"], whole + 'draw 2 ""\n')
        with self.assertRaises(page_layout.BadAnswer, msg="words on a page the layout does not have"):
            page_layout.Layouts(script + ["draw 2"], whole + 'draw 2 "end."\n')


class LaidOut(unittest.TestCase):
    """A case that needs the engines."""
    def setUp(self):
        if unavailable:
            self.skipTest(f"the cases that lay pages out: {unavailable}")


class PageLayout(LaidOut):
    def none(self, found, message):
        """No position shows the fault; `found` is [(position, what was seen or nothing)]."""
        bad = [(position, seen) for position, seen in found if seen]
        self.assertFalse(bad, f"{message}: {len(bad)} of {len(found)} positions, first {bad[:1]}")

    def some(self, found, message):
        """The scene did come up: without that the case says nothing."""
        self.assertTrue(any(seen for _, seen in found), f"{message}: at none of {len(found)} positions")

    def test_heading_stays_with_its_paragraph(self):
        # A heading asks to stay with what follows (stock html5.css); its paragraph opens with a cue that must move.
        text = "<h2 id='h'>Chapter Two</h2><p>" + cue("c1", f"Opening sentence {words(45)} end.") \
            + " " + cue("c2", "Short second sentence.") + "</p>"
        seen = probes.sweep(lambda n: both(page_of(n, text), ids="h c1"), range(40, 221, 6))
        self.some([(n, stock.at["c1"].split) for n, (stock, _) in seen], "stock splits the opening cue")
        self.none([(n, fern.at["c1"].split) for n, (_, fern) in seen], "the opening cue is split")
        for engine, which in (("stock", 0), ("Fern", 1)):
            self.none([(n, pair[which].at["h"].first != pair[which].at["c1"].first and pair[which].at)
                       for n, pair in seen], f"{engine} leaves the heading alone at the foot of a page")

    def test_margin_does_not_push_an_unbreakable_block(self):
        # A stanza that fits at the foot of a page while its bottom margin does not.
        css = HINT + " .poem { page-break-inside: avoid; margin-bottom: 3em; } .poem p { margin: 0; }"
        text = ("<div class='poem' id='poem'><p>Line one of the stanza</p><p>Line two of the stanza</p>"
                "<p>Line three of the stanza</p></div><p>" + cue("c1", f"Cue one {words(8, 'x')} end.") + " "
                + cue("c2", f"Cue two {words(30, 'y')} end.") + "</p>")
        seen = probes.sweep(lambda n: both(page_of(n, text, after=300), css, "poem"), range(10, 201, 2))

        def only_margin_overflows(layout):
            poem, foot = layout.at["poem"], layout.pages[layout.at["poem"].first][0] + PAGE
            return poem.bottom <= foot < poem.bottom + 60
        self.some([(n, only_margin_overflows(stock)) for n, (stock, _) in seen], "only the margin goes past the foot")
        self.none([(n, stock.at["poem"].first != fern.at["poem"].first and (stock.at, fern.at))
                   for n, (stock, fern) in seen], "the stanza is on another page than in stock")

    def test_first_line_style_draws_no_text_twice(self):
        # ::first-line draws the opening words from a copy; a forced break after them must not draw them again.
        style = "p.o::first-line { font-weight: bold; }"
        text = "<p class='o'>" + cue("c1", f"Opening {words(30, 'x')} end.") + " " \
            + cue("c2", f"Second {words(12, 'y')} end.") + "</p>"
        places = [(n, css) for n in range(100, 161, 4) for css in (HINT + " " + style, style)]

        def look(place):
            layout = probes.lay_out("fern", page_of(place[0], text, after=300), "render once",
                                    *(f"draw {page}" for page in range(4)), css=place[1], ids="c1")[0]
            drawn = [word for page in range(4) for word in layout.drawn[page]]
            return layout, [word for word in ["Opening"] + words(30, "x").split() if drawn.count(word) != 1]
        seen = probes.sweep(look, places)
        self.some([(n, layout.at["c1"].split) for (n, css), (layout, _) in seen if css == style],
                  "the opening cue crosses a page without the hint")
        self.none([(n, wrong) for n, (_, wrong) in seen], "words of the opening cue not drawn exactly once")

    def test_initial_letter_keeps_its_lines(self):
        # The cue after the first line crosses the page, but that line belongs to a three-line initial letter.
        css = HINT + " p.dc::first-letter { initial-letter: 3; }"
        text = "<p class='dc'>" + " ".join((cue("c1", "Once upon a time."), cue("c2", f"Second sentence {words(30)} end."),
                                            cue("c3", f"Third {words(30, 'x')} end."))) + "</p>"
        seen = probes.sweep(lambda n: both(page_of(n, text), css, "c1 c2"), range(116, 145, 2))

        def broken(layout):
            first, second = layout.at["c1"], layout.at["c2"]
            return (not first.split and second.first == first.first + 1
                    and first.bottom - first.top < 2 * LINE and layout.at)
        self.some([(n, stock.at["c2"].split) for n, (stock, _) in seen], "stock splits the second cue")
        self.none([(n, broken(stock)) for n, (stock, _) in seen], "stock breaks after the initial letter's first line")
        self.none([(n, broken(fern)) for n, (_, fern) in seen], "the page ends inside the initial letter")
        self.none([(n, not stock.same_places(fern) and fern.at) for n, (stock, fern) in seen],
                  "a paragraph with an initial letter is laid out differently")

    def test_marker_stays_with_its_text(self):
        # Something drawn before a block's first cue must not stay behind when that cue moves.
        kinds = {
            "list marker": ("li { list-style-position: inside; }", "<ul><li>", "</li></ul>", "•"),
            "::before text": ('p.n::before { content: "Note: "; }', '<p class="n">', "</p>", "Note:"),
            "inline block": ("span.orn { display: inline-block; }", '<p><span class="orn">ORN</span>', "</p>", "ORN"),
            "image": ("img { height: 1em; }", f'<p><img id="orn" src="{PIXEL}"/>', "</p>", None),
        }
        for kind, (style, opening, closing, mark) in kinds.items():
            text = opening + cue("c1", f"Opening sentence {words(30)} end.") + " " \
                + cue("c2", f"Second {words(10, 'x')} end.") + closing

            def look(place):
                n, css = place
                layout = probes.lay_out("fern", page_of(n, text), "render once", "draw 0", "draw 1",
                                        css=css, ids="c1" if mark else "orn c1")[0]
                cue_page = layout.page_drawing("Opening")
                self.assertEqual(cue_page, layout.at["c1"].first, "the cue is drawn where it landed")
                mark_page = layout.page_drawing(mark) if mark else layout.at["orn"].first
                return layout, mark_page != cue_page and layout.drawn
            with self.subTest(kind):
                seen = probes.sweep(look, [(n, css) for n in range(132, 149, 4) for css in (f"{HINT} {style}", style)])
                self.some([(n, layout.at["c1"].split) for (n, css), (layout, _) in seen if css == style],
                          "the first cue crosses a page without the hint")
                self.some([(n, layout.at["c1"].first == 1) for (n, css), (layout, _) in seen if css != style],
                          "the first cue moves to the next page with the hint")
                self.none([(n, alone) for n, (_, alone) in seen], f"the {kind} is alone at the foot of the page")

    def test_cue_that_fits_a_page_is_not_split(self):
        # Starting in the middle of a line, a long cue measures one line taller than on a page of its own.
        found = []
        for size in (136, 138, 140):
            big = cue("c2", f"Big {words(size)} end.")
            if probes.lay_out("fern", f"<html><body><p>{big}</p></body></html>", css=HINT, ids="c2")[0].at["c2"].split:
                continue
            found += [((size, lead), pair) for lead, pair in probes.sweep(
                lambda lead: both(page_of(20, "<p>" + cue("c1", f"Lead {words(lead, 'l')} end.") + f" {big}</p>"),
                                  ids="c2"), (3, 6, 9))]
        self.some([(n, stock.at["c2"].split) for n, (stock, _) in found], "stock splits a cue that fits alone")
        self.none([(n, fern.at["c2"].split and fern.at) for n, (_, fern) in found], "a cue that fits a page is split")

    def test_embedded_block_is_not_cut_through_a_line(self):
        # A block inside an inline element, after a cue that moves: its own lines still decide the page breaks.
        def look(place):
            filler, size = place
            text = "<p>" + cue("c1", "Short one.") + " " + cue("c2", f"Second {words(30, 's')} end.") \
                + f' <span>lead <span style="display:block" id="eb">Block {words(size, "b")} end.</span> tail</span> ' \
                + cue("c3", f"Third {words(20, 'x')} end.") + "</p>"
            return both(page_of(filler, text, after=0), ids="c2 eb")
        seen = probes.sweep(look, [(n, size) for n in (132, 138, 144, 150) for size in (150, 400)])

        def starts(layout):
            block = layout.at["eb"]
            return [top - block.top for top, _, _ in layout.pages if block.top < top < block.bottom]
        self.some([(n, stock.at["c2"].split and not fern.at["c2"].split) for n, (stock, fern) in seen],
                  "a cue before the block moves")
        self.none([(n, not starts(fern)) for n, (_, fern) in seen], "no page starts inside the block")
        for engine, which in (("stock", 0), ("Fern", 1)):
            self.none([(n, [top for top in starts(pair[which]) if top % LINE]) for n, pair in seen],
                      f"{engine} starts a page in the middle of a line")

    def test_inline_block_moves_with_its_words(self):
        def look(place):
            filler, lead = place
            text = "<p>" + cue("c1", "Short one.") + " " + cue(
                "c2", words(lead, "v") + ' <span id="ref">REF</span> <span id="ib" style="display:inline-block">BOX</span>'
                f' <span id="nxt">NXT</span> Long {words(40, "l")} end.') + " " + cue("c3", f"Third {words(20, 'x')} end.") + "</p>"
            return both(page_of(filler, text, after=0), ids="ref ib nxt c2")
        seen = probes.sweep(look, [(n, lead) for n in range(132, 157, 6) for lead in (0, 3)])

        def apart(layout):
            at = layout.at
            return at["ib"].top not in (at["ref"].top, at["nxt"].top) and at
        self.some([(n, stock.at["c2"].split and not fern.at["c2"].split) for n, (stock, fern) in seen], "the cue moves")
        self.none([(n, apart(stock)) for n, (stock, _) in seen], "stock puts the box on another line than its neighbors")
        self.none([(n, apart(fern)) for n, (_, fern) in seen], "the box is not on a line of its neighbors")

    def test_paragraph_with_a_footnote_keeps_the_note(self):
        # The plan cannot know the note's height, so a paragraph that links to one is laid out as in stock.
        def look(place):
            filler, link = place
            text = "<p>" + " ".join((cue("c1", f"Short one{link}."), cue("c2", f"Second {words(40, 'l')} end."),
                                     cue("c3", f"Third {words(20, 'x')} end."))) \
                + '</p><aside type="footnote" id="n1"><p>The note text.</p></aside>'
            return both(page_of(filler, text), f"{HINT} {NOTE}", "c2", "render once", "notes")
        plain = '<a href="#n1">1</a>'
        for kind, link in (("a plain link", plain),
                           ("an inline block", f'<span style="display:inline-block">{plain}</span>')):
            with self.subTest(kind):
                seen = probes.sweep(look, [(n, link) for n in range(120, 157, 6)])
                self.some([(n, stock.at["c2"].split) for n, (stock, _) in seen], "stock splits a cue of the paragraph")
                self.none([(n, not stock.same_places(fern) and fern.at) for n, (stock, fern) in seen],
                          "the paragraph is laid out differently")
                self.none([(n, stock.notes != 1) for n, (stock, _) in seen], "stock does not show the note once")
                self.none([(n, fern.notes != 1) for n, (_, fern) in seen], "the note is not shown once")

    def test_footnotes_leave_later_cues_and_pages_whole(self):
        names = " ".join(f"c{i}" for i in range(1, 9))

        def cues(linked=0):
            link = '<a href="#n1">1</a>'
            return "<p>" + " ".join(cue(f"c{i}", f"Cue {i} {words(14, f'x{i}')}{link if i == linked else ''} end.")
                                    for i in range(1, 9)) + "</p>"
        css = f"{HINT} {NOTE}"
        early = '<p>Intro<a href="#n1">1</a>.</p><aside type="footnote" id="n1"><p>The note.</p></aside>'
        with self.subTest("a note early in the book"):
            for kind, before in (("no note", ""), ("an early note", early)):
                seen = probes.sweep(lambda n: both(page_of(n, cues(), after=300, before=before), css, names,
                                                   "render once", "notes"), range(20, 301, 7))
                split = [(n, [[name for name, at in layout.at.items() if at.split] for layout in pair])
                         for n, pair in seen]
                self.some([(n, stock) for n, (stock, _) in split], f"{kind}: stock splits a cue")
                self.none([(n, fern) for n, (_, fern) in split], f"{kind}: a cue is split")
                self.none([(n, fern.notes != bool(before)) for n, (_, fern) in seen], f"{kind}: the number of notes shown")
        with self.subTest("a note after the paragraph that links to it"):
            def look(n):
                document = page_of(n, cues(3), after=600).replace("</body>", '<aside type="footnote" id="n1"><p>Note '
                                                                  + words(30, "n") + "</p></aside></body>")
                return both(document, css, names, "render once", "notes")
            seen = probes.sweep(look, range(20, 121, 5))
            for engine, which in (("stock", 0), ("Fern", 1)):
                self.none([(n, pair[which].notes < 1) for n, pair in seen], f"{engine} does not show the note")
                self.none([(n, [number for number, (_, height, text) in enumerate(pair[which].pages)
                                if height == 0 and not text]) for n, pair in seen], f"{engine} makes a page without text")

    def test_legacy_layout_forgets_the_moved_cue(self):
        # The same open document, switched to CREngine's legacy layout, is laid out as if it had started there.
        ids = " ".join(f"c{i}" for i in range(1, 9))
        document = page_of(27, "<p>" + " ".join(cue(f"c{i}", f"Cue {i} {words(14, f'x{i}')} end.")
                                                for i in range(1, 9)) + "</p>", after=300)
        moved, switched = probes.lay_out("fern", document, "render enhanced", "flags 0", "render legacy", css=HINT, ids=ids)
        plain, = probes.lay_out("fern", document, css="", ids=ids)
        fresh, = probes.lay_out("fern", document, "flags 0", "render legacy", css=HINT, ids=ids)
        self.assertFalse(moved.same_places(plain), "a cue moved before the switch")
        self.assertFalse(any(at.split for at in moved.at.values()), "no cue is split before the switch")
        self.assertTrue(switched.same_places(fresh), f"after the switch {switched.at}, fresh {fresh.at}")

    def test_right_to_left_paragraph_is_left_as_stock_lays_it_out(self):
        # A forced break would let the rest of the paragraph choose its own direction, so Fern does not plan it.
        ids = " ".join(f"c{i}" for i in range(1, 7))

        def look(place):
            filler, word = place
            text = "<p>" + " ".join(cue(f"c{i}", f"{words(8 + 5 * i, word)} end.") for i in range(1, 7)) + "</p>"
            return both(page_of(filler, text), ids=ids)
        for word, moves in (("שלום", False), ("w", True)):
            seen = probes.sweep(look, [(n, word) for n in range(60, 181, 6)])
            found = [(n, not stock.same_places(fern) and fern.at) for n, (stock, fern) in seen]
            if moves:
                self.some(found, "the same paragraph in Latin letters: a cue moves")
            else:
                self.some([(n, any(at.split for at in stock.at.values())) for n, (stock, _) in seen],
                          "stock splits a right-to-left cue")
                self.none(found, "a right-to-left paragraph is laid out differently")

    def test_view_switch_lays_out_again_only_when_needed(self):
        def switches(engine, narrated, css):
            text = "".join("<p>" + (cue(f"c{i}", f"Paragraph {i} {words(60)}") if narrated else
                                    f"Paragraph {i} {words(60)}") + "</p>" for i in range(1, 301))
            views = [line for i in (1, 2) for view in ("scroll", "pages") for line in (f"view {view}", f"quiet {view}{i}")]
            return probes.lay_out(engine, f"<html><body>{text}</body></html>", "quiet first", *views, css=css)[-1].renders
        stock = switches("stock", False, "")
        self.assertEqual(stock, 1, "stock lays a book out once for four view switches")
        self.assertEqual(switches("fern", False, ""), stock, "a book without narration: as stock")
        self.assertEqual(switches("fern", True, HINT), 5, "narrated cues: once, then again for each of the four switches")

    def test_view_switch_after_a_partial_layout(self):
        # After a partial layout (a new page height), a book without cues must not set up another one on every switch.
        def switches(engine, narrated):
            book, cache = (probes.scratch / f"{engine}-{narrated}{end}" for end in (".epub", ".cache"))
            write_epub(book, narrated)
            cache.mkdir()
            seen = probes.lay_out(
                engine, book, f"cache {cache}", "quiet first", "partial", "size 400 470 20", "quiet shorter",
                "delayed shorter", "view scroll", "quiet scroll", "delayed scroll", "view pages", "quiet pages",
                "delayed pages", css=HINT)
            self.assertTrue(seen.partial, f"{engine}: partial layouts are on")
            self.assertEqual(seen.delayed["shorter"], (True, 0), f"{engine}: the new height sets one up")
            return seen.delayed["scroll"][0] + seen.delayed["pages"][0]
        stock = switches("stock", False)
        self.assertEqual(stock, 0, "stock sets up no other")
        self.assertEqual(switches("fern", False), stock, "a book without narration: as stock")
        self.assertEqual(switches("fern", True), 2, "narrated cues: one for each switch")


def write_epub(path, narrated):
    """Three chapters: partial layouts work chapter by chapter."""
    def paragraph(chapter, number):
        text = f"Paragraph {number} {words(60)}"
        return f"<p>{cue(f'c{chapter}-{number}', text) if narrated else text}</p>"
    with zipfile.ZipFile(path, "w") as book:
        book.writestr("mimetype", "application/epub+zip")
        book.writestr("META-INF/container.xml", '<?xml version="1.0"?><container version="1.0" '
                      'xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile '
                      'full-path="content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
        items = "".join(f'<item id="ch{n}" href="ch{n}.xhtml" media-type="application/xhtml+xml"/>' for n in range(3))
        spine = "".join(f'<itemref idref="ch{n}"/>' for n in range(3))
        book.writestr("content.opf", '<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="2.0" '
                      'unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>T</dc:title>'
                      f'<dc:identifier id="id">x</dc:identifier></metadata><manifest>{items}</manifest>'
                      f"<spine>{spine}</spine></package>")
        for n in range(3):
            book.writestr(f"ch{n}.xhtml", '<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml">'
                          f"<head><title>{n}</title></head><body>{''.join(paragraph(n, i) for i in range(80))}</body></html>")


def write_narrated_epub(path):
    """Three chapters of 60 cues, the second without narration. The first cue of each paragraph is
    narrated in two pieces, so the timing file names it twice."""
    manifest, files = [], {}
    for n in range(3):
        cues = [f"c{n}-{i}" for i in range(60)]
        spans = [cue(name, f"Cue {name} {words(3 * i % 23)}.") for i, name in enumerate(cues)]
        files[f"ch{n}.xhtml"] = ('<html xmlns="http://www.w3.org/1999/xhtml"><head><title>T</title></head><body>'
                                 + "".join(f"<p>{' '.join(spans[i:i + 6])}</p>" for i in range(0, 60, 6)) + "</body></html>")
        overlay = "" if n == 1 else f' media-overlay="smil{n}"'
        manifest.append(f'<item id="ch{n}" href="ch{n}.xhtml" media-type="application/xhtml+xml"{overlay}/>')
        if overlay:
            files[f"ch{n}.smil"] = ('<smil xmlns="http://www.w3.org/ns/SMIL"><body><seq>' + "".join(
                f'<par><text src="ch{n}.xhtml#{name}"/></par>' * (2 if i % 6 == 0 else 1) for i, name in enumerate(cues))
                + "</seq></body></smil>")
            manifest.append(f'<item id="smil{n}" href="ch{n}.smil" media-type="application/smil+xml"/>')
    files["META-INF/container.xml"] = ('<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile '
                                       'full-path="book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
    files["book.opf"] = ('<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id"><metadata '
                         'xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>T</dc:title><dc:identifier id="id">x'
                         f"</dc:identifier></metadata><manifest>{''.join(manifest)}</manifest><spine>"
                         + "".join(f'<itemref idref="ch{n}"/>' for n in range(3)) + "</spine></package>")
    with zipfile.ZipFile(path, "w") as book:
        book.writestr("mimetype", "application/epub+zip")
        for name, content in files.items():
            book.writestr(name, content)


class WholeBook(LaidOut):
    def setUp(self):
        super().setUp()
        self.fonts = Path(os.environ.get("SENTENCE_FONT_DIR") or probes.scratch / "fonts")
        if not self.fonts.is_dir():  # the audit asks for Bookerly by file name; Noto Sans stands in
            self.fonts.mkdir()
            for face in ("Regular", "Bold", "Italic", "BoldItalic"):
                (self.fonts / f"Bookerly-{face}.ttf").symlink_to(STOCK_TREE / f"fonts/noto/NotoSans-{face}.ttf")

    def test_every_cue_across_chapters(self):
        """The audit's own checks on a book of several chapters, some cues narrated in two pieces."""
        book, names = probes.scratch / "chapters.epub", probes.scratch / "chapters.ids"
        write_narrated_epub(book)
        cues, references, chapters = audit.package_anchors(book)
        self.assertEqual((len(cues), references, chapters), (120, 140, 2))
        order = audit.overlay_order(book)
        self.assertEqual([len(chapter) for chapter in order], [70, 70])
        self.assertEqual({name.split("_")[3] for name in order[1]}, {"2"}, "the third chapter, not the second")
        names.write_text("\n".join(cues) + "\n")
        stock, fern = (audit.render(probes.built[engine]["book"], book, names, STOCK_TREE / "data", self.fonts, engine == "fern")
                       for engine in ("stock", "fern"))
        with contextlib.redirect_stdout(io.StringIO()):
            audit.analyze(stock, fern, cues, order, set())

    def test_every_cue_of_a_narrated_book(self):
        """The audit of tests/sentence-pagination on its generated book, in seven sizes and margins."""
        done = subprocess.run([sys.executable, "-B", audit.__file__, probes.built["stock"]["book"], probes.built["fern"]["book"],
                               STOCK_TREE / "data", self.fonts],
                              capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertIn("all ", done.stdout)


if __name__ == "__main__":
    unittest.main(verbosity=2)
