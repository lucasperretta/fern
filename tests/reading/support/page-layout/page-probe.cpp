// Renders one document with a CREngine build and reports its pages, where chosen elements landed
// and what was drawn. Driven by tests/reading/page-layout.py.
//
// Usage: probe <document> <base.css> <regular.ttf> [more font files...] < commands
// Commands, one per line:
//   size W H FONTSIZE          page size and font size (margins 10 px)
//   flags N                    crengine.render.block.rendering.flags (decimal; 0 = legacy)
//   view pages|scroll          view mode
//   css <text>                 extra CSS appended to base.css (replaces the previous one)
//   footnotes 0|1              in-page footnotes (DOC_FLAG_ENABLE_FOOTNOTES)
//   ids a b c                  element IDs to report (an empty element reports its own box)
//   render LABEL               render and print the report
//   quiet LABEL                render, print only the page count and the number of full renders so far
//   cache DIR                  before loading: keep a document cache in DIR (any file size)
//   partial                    enable partial rerendering (needs a rendered, cached EPUB)
//   delayed LABEL              print whether a partial rerendering was set up since the last
//                              "delayed" (and clear it), and the partial rerenderings done
//   text P                     print the full text of page P
//   draw P                     print the text runs drawn on page P
//   notes                      print the number of in-page footnotes on all pages together
#include "lvdocview.h"
#include "lvdocviewprops.h"
#include "lvfntman.h"
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

static std::string utf8(const lString32 &s) { return std::string(UnicodeToUtf8(s).c_str()); }

// Called by the instrumented lvtextfm.cpp (instrument.py) for every text run it draws.
static std::string *drawn = nullptr;
void observeTextDraw(ldomNode *, unsigned, const lChar32 *text, unsigned len) {
    if (!drawn) return;
    *drawn += utf8(lString32(text, len));
    *drawn += ' ';
}

static std::string oneLine(std::string s, size_t head, size_t tail) {
    for (auto &c : s) if (c == '\n' || c == '\r' || c == '\t') c = ' ';
    if (s.size() <= head + tail + 5) return s;
    return s.substr(0, head) + " ... " + s.substr(s.size() - tail);
}

// Counts full renders (ldomDocument::render calls OnFormatStart only when it lays out again).
struct RenderCounter : public LVDocViewCallback {
    int full = 0;
    void OnFormatStart() override { ++full; }
};

int main(int argc, char **argv) {
    if (argc < 4) return 2;
    InitFontManager(lString8(""));
    for (int i = 3; i < argc; ++i)
        if (!fontMan->RegisterFont(lString8(argv[i]))) return 3;
    lString8 base_css;
    if (!LVLoadStylesheetFile(lString32(argv[2]), base_css)) return 5;
    LVDocView view(8, true);
    view.setViewMode(DVM_PAGES, 1);
    view.setPageHeaderInfo(0);
    view.setDefaultFontFace(lString8("Noto Sans"));
    auto prefs = LVCreatePropsContainer();
    prefs->setInt(PROP_RENDER_DPI, 96);
    prefs->setInt(PROP_EMBEDDED_STYLES, 1);
    prefs->setInt("crengine.render.block.rendering.flags", 0x7fffffff);
    view.propsApply(prefs);
    view.setDefaultInterlineSpace(100);
    view.setPageMargins(lvRect(10, 10, 10, 10));
    RenderCounter counter;
    view.setCallback(&counter);
    std::vector<std::string> ids;
    std::string line;
    bool loaded = false;
    while (std::getline(std::cin, line)) {
        std::istringstream in(line);
        std::string cmd;
        in >> cmd;
        if (cmd == "size") {
            int w, h, f; in >> w >> h >> f;
            view.Resize(w, h);
            view.setFontSize(f);
        } else if (cmd == "flags") {
            long long v; in >> v;
            auto p = LVCreatePropsContainer();
            p->setInt("crengine.render.block.rendering.flags", (int)v);
            view.propsApply(p);
        } else if (cmd == "view") {
            std::string m; in >> m;
            view.setViewMode(m == "scroll" ? DVM_SCROLL : DVM_PAGES, 1);
        } else if (cmd == "footnotes") {
            int on; in >> on;
            auto p = LVCreatePropsContainer();
            p->setInt(PROP_FOOTNOTES, on);
            view.propsApply(p);
        } else if (cmd == "css") {
            std::string rest; std::getline(in, rest);
            lString8 css = base_css;
            css << "\n" << rest.c_str();
            view.setStyleSheet(css, false);
        } else if (cmd == "ids") {
            ids.clear();
            std::string id;
            while (in >> id) ids.push_back(id);
        } else if (cmd == "text") {
            // text P: the full text of page P after the last render, on one line
            int p; in >> p;
            std::cout << "text " << p << " \"" << oneLine(utf8(view.getPageText(false, p)), 1u << 30, 0) << "\"\n";
        } else if (cmd == "draw") {
            // draw P: the text runs actually drawn on page P
            int p; in >> p;
            std::string out;
            LVGrayDrawBuf buffer(view.GetWidth(), view.GetHeight(), 8);
            drawn = &out;
            view.Draw(buffer, 0, p, false, false);
            drawn = nullptr;
            std::cout << "draw " << p << " \"" << oneLine(out, 1u << 30, 0) << "\"\n";
        } else if (cmd == "notes") {
            LVRendPageList *pages = view.getPageList();
            int total = 0;
            for (int i = 0; i < pages->length(); ++i) total += (*pages)[i]->footnotes.length();
            std::cout << "notes " << total << "\n";
        } else if (cmd == "cache") {
            std::string dir; in >> dir;
            if (!ldomDocCache::init(Utf8ToUnicode(lString8(dir.c_str())), 64 * 1024 * 1024)) return 7;
            auto p = LVCreatePropsContainer();
            p->setInt(PROP_MIN_FILE_SIZE_TO_CACHE, 0);
            view.propsApply(p);
        } else if (cmd == "partial") {
            bool on = view.getDocument()->enablePartialRerendering(true) || view.getDocument()->isPartialRerenderingEnabled();
            std::cout << "partial " << (on ? 1 : 0) << "\n";
        } else if (cmd == "delayed") {
            std::string label; in >> label;
            std::cout << "delayed " << label << " " << (view.getDocument()->isRerenderingDelayed(true) ? 1 : 0)
                      << " partials=" << view.getDocument()->getPartialRerenderingsCount() << "\n";
        } else if (cmd == "quiet") {
            // quiet LABEL: render and print only the page count and the full-render count
            std::string label; in >> label;
            if (!loaded) {
                if (!view.LoadDocument(argv[1])) return 6;
                loaded = true;
            }
            view.Render();
            view.checkRender();
            std::cout << "layout " << label << " pages=" << view.getPageCount() << " full_renders=" << counter.full << "\n";
        } else if (cmd == "render") {
            std::string label; in >> label;
            if (!loaded) {
                if (!view.LoadDocument(argv[1])) return 6;
                loaded = true;
            }
            view.Render();
            view.checkRender();
            int n = view.getPageCount();
            std::cout << "layout " << label << " pages=" << n << " full_renders=" << counter.full << "\n";
            if (view.getViewMode() == DVM_PAGES)
                for (int i = 0; i < n; ++i)
                    std::cout << "page " << i << " y=" << view.getPageStartY(i) << " h=" << view.getPageHeight(i)
                              << " text=\"" << oneLine(utf8(view.getPageText(false, i)), 60, 40) << "\"\n";
            for (auto &id : ids) {
                ldomNode *node = view.getDocument()->getElementById(Utf8ToUnicode(lString8(id.c_str())).c_str());
                if (!node) { std::cout << "id " << id << " missing\n"; continue; }
                // First and last non-space characters inside the element.
                ldomXPointer first, last;
                std::vector<ldomNode *> stack{node};
                std::vector<ldomNode *> texts;
                while (!stack.empty()) {
                    ldomNode *n = stack.back(); stack.pop_back();
                    if (n->isText()) { texts.push_back(n); continue; }
                    for (int k = n->getChildCount() - 1; k >= 0; --k) stack.push_back(n->getChildNode(k));
                }
                for (auto *t : texts) {
                    lString32 s = t->getText();
                    for (int k = 0; k < s.length(); ++k) {
                        if (s[k] <= 32) continue;
                        if (first.isNull()) first = ldomXPointer(t, k);
                        last = ldomXPointer(t, k);
                    }
                }
                // An element without text (an image) reports its own position.
                if (first.isNull() && node->isElement() && node->getChildCount() == 0)
                    first = last = ldomXPointer(node, 0);
                if (first.isNull()) { std::cout << "id " << id << " empty\n"; continue; }
                lvRect a, b;
                first.getRect(a);
                last.getRect(b);
                int pf = view.getBookmarkPage(first, true);
                int pl = view.getBookmarkPage(last, true);
                std::cout << "id " << id << " pages=" << pf << "-" << pl << " y=" << a.top << "-" << b.bottom << "\n";
            }
        } else {
            std::cerr << "unknown command: " << cmd << "\n";
            return 8;
        }
    }
    return 0;
}
