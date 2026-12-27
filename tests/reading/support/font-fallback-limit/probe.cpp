// See tests/reading/font-fallback-limit.py. Measures one text under one width limit, into arrays of
// exactly the text's length.
// Usage: limit-probe <main font> <fallback font> <text> <limit>
//   none     1 pixel: nothing fits
//   almost   a pixel less than the first character: nothing fits. The main font's own sign for a
//            missing character can fit, and then the characters after it are read first
//   first    as wide as the first character
//   wide     no limit in practice
//   outside  reads the element before an array itself, which the address checker has to report
// Prints "fits=<characters> widths=<...>". Exit 2: the fonts don't make the case.
#include "lvfntman.h"
#include "textlang.h"
#include <cstdio>
#include <string>
struct ldomNode;
void observeTextDraw(ldomNode *, unsigned, const lChar32 *, unsigned) {}  // called by the engine's build for tests
static const int WIDE = 0x7FFF;
static lUInt16 *widths;

static int measure(const lString8 &face, const lString32 &text, int count, int limit) {
    LVFontRef font = fontMan->GetFont(40, 400, false, css_ff_serif, face, 0);
    if (font.isNull()) return -1;
    delete[] widths;
    widths = new lUInt16[count];
    lUInt8 *flags = new lUInt8[count];
    int fits = font->measureText(text.c_str(), count, widths, flags, limit, '?',
        TextLangMan::getTextLangCfg(lString32("en")), 0, false, 0);
    delete[] flags;
    return fits;
}

static int setup(const char *what) { printf("SETUP: %s\n", what); return 2; }

int main(int argc, char **argv) {
    if (argc != 5) return setup("usage");
    std::string kind = argv[4];
    InitFontManager(lString8(""));
    if (!fontMan->RegisterFont(lString8(argv[1]))) return setup("the main font can't be read");
    lString32Collection faces;
    fontMan->getFaceList(faces);
    lString8 face = UnicodeToUtf8(faces[0]), other;
    fontMan->SetKerningMode(KERNING_MODE_HARFBUZZ);
    lString32 text = Utf8ToUnicode(argv[3]);
    if (measure(face, text, 1, WIDE) != 1) return setup("the main font measures nothing");
    int alone = widths[0];
    if (kind == "outside") {
        volatile lUInt16 *array = widths;
        printf("read %d\n", array[-1]);
        return 0;
    }
    if (!fontMan->RegisterFont(lString8(argv[2]))) return setup("the fallback font can't be read");
    lString32Collection all;
    fontMan->getFaceList(all);
    for (int i = 0; i < all.length(); ++i)
        if (UnicodeToUtf8(all[i]) != face) other = UnicodeToUtf8(all[i]);
    if (other.empty() || !fontMan->SetFallbackFontFaces(other)) return setup("no fallback font");
    if (measure(face, text, 1, WIDE) != 1) return setup("the fallback font measures nothing");
    int first = widths[0];
    if (text[0] >= 0x80 && first == alone) return setup("the fallback font doesn't take over the first character");
    int limit = kind == "none" ? 1 : kind == "almost" ? first - 1 : kind == "first" ? first : WIDE;
    int fits = measure(face, text, text.length(), limit);
    printf("fits=%d widths=", fits);
    for (int i = 0; i < fits; ++i) printf("%s%d", i ? "," : "", widths[i]);
    printf("\n");
    return 0;
}
