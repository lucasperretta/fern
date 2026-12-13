// Bug-hunt probe: render one HTML file and report, per page, how many in-page footnotes the
// page carries. Used by tests/bug-hunt/pass3-pagination-inline-box-footnote.sh, which links it
// against the CRengine libraries that pagination-build.sh already built.
//
// Usage: probe <document> <base.css> <regular.ttf> < commands
// Commands, one per line:
//   size W H FONTSIZE    page size and font size (margins 10 px)
//   css <text>           extra CSS appended to base.css (replaces the previous one)
//   footnotes 0|1        in-page footnotes (DOC_FLAG_ENABLE_FOOTNOTES)
//   render               render and print "page I fn=N" for every page, then "total fn=N"
#include "lvdocview.h"
#include "lvdocviewprops.h"
#include "lvfntman.h"
#include <iostream>
#include <sstream>
#include <string>

int main(int argc, char **argv) {
    if (argc < 4) return 2;
    InitFontManager(lString8(""));
    if (!fontMan->RegisterFont(lString8(argv[3]))) return 3;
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
        } else if (cmd == "render") {
            if (!loaded) {
                if (!view.LoadDocument(argv[1])) return 6;
                loaded = true;
            }
            view.Render();
            view.checkRender();
            LVRendPageList *pages = view.getPageList();
            int total = 0;
            for (int i = 0; i < pages->length(); ++i) {
                int fn = (*pages)[i]->footnotes.length();
                total += fn;
                std::cout << "page " << i << " fn=" << fn << "\n";
            }
            std::cout << "total fn=" << total << "\n";
            std::cout.flush();
        }
    }
    return 0;
}
