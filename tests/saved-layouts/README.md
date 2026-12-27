# 💾 Saved page layout tests

CREngine saves the page layout of an opened book and uses it the next time, so the book opens without being laid out again. These tests check how a saved layout is named, which ones are kept and that they give the same pages. They run on a development computer with invented books: made-up sentences, generated tones and zeros. No Kobo and no real book is needed.

## 🧪 With the host tests

`tests/run-host.sh --all` runs both, and a run without options does when CREngine changed. Each builds the CREngine checkout's working tree and an earlier revision, and compares them.

| Test | What it checks | Compared with |
|---|---|---|
| `document-identity.py` | A large read-along book is named without reading its recordings. A changed chapter, style sheet, font, picture or timing file gives another name, so an old layout is never used. Small, unusual or damaged files keep the checksum of the whole file. Same pages as before. | `63ce060` |
| `layout-limit.py` | Layouts are kept until they really take more than the limit, whatever the size of the books. The list of layouts survives failed writes, full storage and a killed process, and a restart deletes old temporary files only. Both engines can read each other's folder. | `58e95a1` |

They need what the pagination tests need (CMake, a C++17 compiler, CREngine's libraries, `xxhash.h` and the stock KOReader tree), and `document-identity.py` also needs ffmpeg. `CRENGINE_FORK` picks another checkout and `XXHASH_INCLUDE` the folder with `xxhash.h`. When something is missing, each test checks only its invented books, and the run names the cases it skipped with the reason. That includes a checkout without the change or without the revision to compare with, and the public repo, which has no CREngine checkout.

To run one alone:

```sh
XXHASH_INCLUDE=/path/to/header-directory tests/run-host.sh --only saved-layouts/layout-limit
```

## ⏱️ By hand: `layout-speed.py`

It checks that measuring text once per block saves work and changes no line, word, page, bookmark or saved layout. It needs the four Bookerly fonts, which can't be shipped, so `tests/run-host.sh` does not run or report it. Run it after a change to text measurement or line layout:

```sh
XXHASH_INCLUDE=/path/to/header-directory python3 tests/saved-layouts/layout-speed.py \
    /path/to/crengine-before /path/to/crengine-after /path/to/koreader \
    /path/to/Bookerly-font-directory read-along.epub ordinary.epub
```

The first two are CREngine trees without and with the reuse of measured text. The header of the script says what each tree and book has to be. It counts work and does not time it: how long a book takes to open is measured on a Kobo.

It also compares what is drawn, and accepts any engine that shapes less than half of the read-along book's text.

## 🔤 By hand: `word-widths.py`

CREngine measures a text word by word and uses the words it has already measured again, when the font has no rule about the space. This test compares that with the same text shaped whole: random texts, the stock fonts, any fonts you add, fonts made with a rule about the space and damaged fonts. Every width, flag and count has to be the same.

```sh
XXHASH_INCLUDE=/path/to/header-directory python3 tests/saved-layouts/word-widths.py \
    /path/to/crengine /path/to/koreader [font.ttf ...]
```

`CMAKE_PREFIX_PATH` picks another HarfBuzz, such as the version KOReader ships. `CXXFLAGS=-fsanitize=address,undefined` also looks for memory errors.
