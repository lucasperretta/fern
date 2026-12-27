// See layout-speed.py. The observer is called only from the test copy of CREngine.
#include "lvdocview.h"
#include "lvdocviewprops.h"
#include "lvfntman.h"
#include "hyphman.h"
#include <iostream>
#include <string>

struct Fingerprint {
    unsigned long long n = 14695981039346656037ULL;
    void add(unsigned x) { n = (n ^ x) * 1099511628211ULL; }
    void add(const lString32 &text) {
        add(text.length());
        for (int k = 0; k < text.length(); ++k) add(text[k]);
    }
};

static Fingerprint geometry;
static unsigned lines, calls, chars;
void countShape(int length) { ++calls; chars += length; }
void observeLayout(LFormattedText *block) {
    geometry.add(block->GetLineCount());
    for (int i = 0; i < block->GetLineCount(); ++i) {
        const auto &line = *block->GetLineInfo(i);
        ++lines;
        geometry.add(line.x); geometry.add(line.y); geometry.add(line.baseline);
        geometry.add(line.width); geometry.add(line.height); geometry.add(line.flags);
        geometry.add(line.word_count);
        for (int j = 0; j < line.word_count; ++j) {
            const auto &word = line.words[j];
            geometry.add(word.src_text_index); geometry.add(word.flags);
            geometry.add(word.x); geometry.add(word.y); geometry.add(word.width);
            if (!(word.flags & (LTEXT_WORD_IS_IMAGE | LTEXT_WORD_IS_INLINE_BOX | LTEXT_WORD_IS_PAD))) {
                geometry.add(word.t.start); geometry.add(word.t.len);
            }
        }
    }
}

struct Callback : LVDocViewCallback {
    bool formatted = false;
    void OnFormatStart() override { formatted = true; }
};

int main(int argc, char **argv) {
    if (argc != 9) return 2;
    InitFontManager(lString8(""));
    for (auto face : {"Regular", "Italic", "Bold", "BoldItalic"}) {
        auto path = std::string(argv[2]) + "/Bookerly-" + face + ".ttf";
        if (!fontMan->RegisterFont(lString8(path.c_str()))) return 3;
    }
    if (!HyphMan::initDictionaries(lString32(argv[8]))) return 4;
    lString8 css;
    if (!LVLoadStylesheetFile(lString32(argv[1]), css)) return 5;
    css << "\np + p { margin-top: .5em !important; }\n";
    if (atoi(argv[7]))
        css << "\nspan[type~=\"storyteller:sentence-span\"] { -cr-hint: keep-inline-sentence; }\n";
    setStorageMaxUncompressedSizeFactor(20);
    if (!ldomDocCache::init(Utf8ToUnicode(lString8(argv[3])), 64 * 1024 * 1024)) return 6;
    Callback callback;
    LVDocView view(8, true);
    view.setCallback(&callback);
    view.setViewMode(DVM_PAGES, 1);
    view.setPageHeaderInfo(0);
    view.setDefaultFontFace(lString8("Bookerly"));
    auto prefs = LVCreatePropsContainer();
    prefs->setInt(PROP_RENDER_DPI, 96);
    prefs->setInt(PROP_EMBEDDED_STYLES, 1);
    prefs->setInt(PROP_EMBEDDED_FONTS, 1);
    prefs->setInt(PROP_MIN_FILE_SIZE_TO_CACHE, 65536);
    prefs->setInt("crengine.render.block.rendering.flags", 0x7fffffff);
    prefs->setInt(PROP_FONT_KERNING, 3);
    view.propsApply(prefs);
    view.setDefaultInterlineSpace(100);
    view.setPageMargins(lvRect(22, 32, 22, 125));
    view.Resize(atoi(argv[5]), atoi(argv[5]) == 1680 ? 1264 : 1680);
    view.setFontSize(atoi(argv[6]));
    view.setStyleSheet(css, false);

    if (!view.LoadDocument(argv[4])) return 7;
    view.Render();
    view.checkRender();
    int pages = view.getPageCount();
    std::cout << "result " << callback.formatted << ' ' << pages << ' ' << lines << ' '
              << geometry.n << ' ' << calls << ' ' << chars;
    Fingerprint content;
    for (int i = 0; i < pages; ++i) {
        content.add(view.getPageStartY(i));
        content.add(view.getPageHeight(i));
        content.add(view.getPageText(false, i));
        auto position = view.getPageBookmark(i);
        if (!position.isNull()) content.add(position.toString());
    }
    // What is drawn: every page of a short book, some of a long one
    LVGrayDrawBuf image(view.GetWidth(), view.GetHeight(), 8);
    for (int i = 0; i < pages; i += 1 + pages / 100) {
        view.goToPage(i);
        view.Draw(image, false);
        for (int y = 0; y < image.GetHeight(); ++y) {
            const lUInt8 *row = image.GetScanLine(y);
            for (int x = 0; x < image.GetRowSize(); ++x) content.add(row[x]);
        }
    }
    std::cout << ' ' << content.n << std::endl;
    view.updateCache();
}
