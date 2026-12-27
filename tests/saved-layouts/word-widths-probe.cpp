// See word-widths.py. One font per process: measures many texts word by word and whole.
#include "lvfntman.h"
#include "textlang.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <string>
#include <vector>

bool wholeOnly = false;      // set here, read by the test copy of measureText()
unsigned long wordRuns = 0;  // texts measured word by word
static unsigned long seed = 88172645463325252UL;
static unsigned rnd(unsigned n) { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return (seed >> 11) % n; }

// Pairs that kern or join, punctuation, accents, and what has to be measured whole.
static const char *words[] = {"To", "AVAVA", "Yo.", "“Wait,”", "fi", "ffi", "office", "flag", "Th", "The", "don’t", "l’été", "naïve",
    "Ærø", "ß", "Øy", "Ďábel", "Ệ", "ﬁn", "1/2", "10,000", "1918", "—", "–", "…", ".", ",", "”", "“", "‘", "’", "(a)", "[1]", "A", "V", "T", "Y",
    "word—word", "co-operate", "re‑enter", "extraordinarily-long-compound-word", "ÅÄÖ", "f", "j", "W", "P.", "L’", "‘T", "r,", "*", "**", "&", "€5", "50%", "a\u00a0b", "Dž"};
static const char *odd[] = {"e\u0301", "\u0301a", "soft\u00adhyphen", "\u00ad", "a\u200db", "\u200b", "\u2009", "\t", "Ελλάδα", "Москва", "שלום", "سلام", "中文", "かな", "★", "😀", "1⁄2", "\u2060x", "x\u0327\u0301", "ﷺ", "ʻa", "\ufeff", "\u202eab"};

int main(int argc, char **argv) {
    if (argc < 4) return 2;
    int texts = atoi(argv[2]);
    InitFontManager(lString8(""));
    if (!fontMan->RegisterFont(lString8(argv[1]))) { std::cout << "result unreadable" << std::endl; return 0; }
    lString32Collection faces; fontMan->getFaceList(faces);
    if (!faces.length()) { std::cout << "result unreadable" << std::endl; return 0; }
    lString8 face = UnicodeToUtf8(faces[0]);
    unsigned long compared = 0, different = 0;
    static lUInt16 a[5000], b[5000]; static lUInt8 c[5000], d[5000];
    for (int round = 0; round < 2; ++round) {
        if (round) {
            if (!strcmp(argv[3], "-")) break;
            fontMan->RegisterFont(lString8(argv[3]));
            lString32Collection all; fontMan->getFaceList(all);
            lString8 other;
            for (int i = 0; i < all.length(); ++i) if (UnicodeToUtf8(all[i]) != face) other = UnicodeToUtf8(all[i]);
            if (other.empty() || !fontMan->SetFallbackFontFaces(other)) break;
        }
        fontMan->SetKerningMode(KERNING_MODE_HARFBUZZ);
        for (int hinting = 0; hinting < 3; ++hinting) {
            fontMan->SetHintingMode((hinting_mode_t)hinting);
            for (int size : {11, 39, 47, 60, 230}) for (int weight : {400, 700}) for (int features : {0, LFNT_OT_FEATURES_P_DLIG | LFNT_OT_FEATURES_P_ONUM, LFNT_OT_FEATURES_P_SMCP}) {
                LVFontRef font = fontMan->GetFont(size, weight, features == 0 && size == 39, css_ff_serif, face, features);
                if (font.isNull()) return 3;
                for (int k = 0; k < texts; ++k) {
                    lString32 text;
                    int count = rnd(20) == 0 ? 400 : 1 + rnd(16);
                    bool any_odd = rnd(4) == 0;
                    for (int w = 0; w < count && text.length() < 4000; ++w) {
                        if (w || rnd(8) == 0) for (int s = rnd(12) == 0 ? 3 : rnd(30) != 0; s > 0; --s) text << U' ';
                        if (any_odd && rnd(6) == 0) text << Utf8ToUnicode(odd[rnd(sizeof(odd) / sizeof(*odd))]);
                        else text << Utf8ToUnicode(words[rnd(sizeof(words) / sizeof(*words))]);
                    }
                    if (text.empty()) continue;
                    TextLangCfg *lang = TextLangMan::getTextLangCfg(lString32(rnd(5) ? "en" : rnd(2) ? "tr" : "fr"));
                    lUInt32 hints = rnd(16) & (LFNT_HINT_DIRECTION_KNOWN | LFNT_HINT_BEGINS_PARAGRAPH | LFNT_HINT_ENDS_PARAGRAPH);
                    int limit = rnd(3) ? 0x7FFF : 1 + rnd(3000);
                    int spacing = rnd(10) ? 0 : 3;
                    int n = text.length();
                    wholeOnly = false; int x = font->measureText(text.c_str(), n, a, c, limit, '?', lang, spacing, false, hints);
                    wholeOnly = true;  int y = font->measureText(text.c_str(), n, b, d, limit, '?', lang, spacing, false, hints);
                    ++compared;
                    if (x != y || memcmp(a, b, x * sizeof(*a)) || memcmp(c, d, x)) {
                        if (!different++) std::cout << "differs: " << face.c_str() << ' ' << size << " [" << UnicodeToUtf8(text.substr(0, 60)).c_str() << "] " << x << ' ' << y << std::endl;
                    }
                }
            }
        }
    }
    std::cout << "result " << compared << ' ' << wordRuns << ' ' << different << std::endl;
}
