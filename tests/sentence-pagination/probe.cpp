#include "lvdocview.h"
#include "lvdocviewprops.h"
#include "lvfntman.h"
#include "hyphman.h"
#include <algorithm>
#include <cstdio>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>
#include <unordered_set>

// One probe invocation can perform repeated renders on the same live DOM.
// Emit IDs, geometry, style fingerprints and counts only.
struct TextInfo {
    ldomXPointer first, last;
    unsigned long long content = 1469598103934665603ULL, style = 1469598103934665603ULL;
    int count = 0, italics = 0, bold = 0;
};
static void mix(unsigned long long &hash, unsigned int value) {
    hash = (hash ^ value) * 1099511628211ULL;
}
static bool whitespace(lChar32 ch) {
    return ch <= 32 || ch == 160 || (ch >= 0x2000 && ch <= 0x200b) || ch == 0x202f;
}
struct DrawTrace {
    unsigned long long text = 1469598103934665603ULL, identity = 1469598103934665603ULL;
    unsigned long long chars = 0, duplicated = 0, covered = 0, expected = 0;
    std::unordered_set<unsigned long long> expected_offsets, seen;
};
static DrawTrace* activeTrace = nullptr;
static unsigned long long coordinate(ldomNode *node, unsigned off) {
    return (static_cast<unsigned long long>(static_cast<unsigned>(node->getDataIndex())) << 32) | off;
}
void observeTextDraw(ldomNode *node, unsigned offset, const lChar32 *text, unsigned len) {
    if (!activeTrace) return;
    for (unsigned j=0; j<len; j++) {
        if (whitespace(text[j]) || text[j] == 0xAD) continue;
        auto &trace = *activeTrace;
        mix(trace.text, text[j]);
        ++trace.chars;
        if (!node || !node->isText()) continue;
        mix(trace.identity, node->getDataIndex());
        mix(trace.identity, offset+j);
        auto location = coordinate(node, offset+j);
        if (trace.expected_offsets.count(location)) {
            if (trace.seen.insert(location).second) ++trace.covered;
            else ++trace.duplicated;
        }
    }
}
static void collect(ldomNode *node, TextInfo &data, DrawTrace &trace) {
    if (node->isText()) {
        auto value = node->getText();
        auto css = node->getParentNode()->getStyle();
        const bool italic = css->font_style == css_fs_italic || css->font_style == css_fs_oblique;
        for (int i = 0; i < value.length(); i++) {
            if (whitespace(value[i])) continue;
            if (value[i] != 0xAD) trace.expected_offsets.insert(coordinate(node, i));
            if (!data.count) data.first = ldomXPointer(node, i);
            data.last = ldomXPointer(node, i);
            data.count++;
            data.italics += italic;
            data.bold += css->font_weight >= 600;
            mix(data.content, value[i]);
            mix(data.style, css->font_style);
            mix(data.style, css->font_weight);
        }
    } else if (node->getNodeName() != U"pseudoElem" && node->getRendMethod() != erm_invisible) {
        for (int i=0; i<node->getChildCount(); ++i) collect(node->getChildNode(i), data, trace);
    }
}
static void report(LVDocView &view, const std::vector<std::string> &ids, const std::string &tag) {
    std::cout << "layout " << tag << " " << view.getPageCount() << "\n";
    for (int i=0; i<view.getPageCount(); ++i)
        std::cout << "page " << i << ' ' << view.getPageStartY(i) << ' ' << view.getPageHeight(i) << "\n";
    DrawTrace trace;
    for (const auto &id : ids) {
        auto node = view.getDocument()->getElementById(Utf8ToUnicode(lString8(id.c_str())).c_str());
        if (!node) { std::cout << "missing " << id << '\n'; continue; }
        TextInfo props;
        collect(node, props, trace);
        if (!props.count) { std::cout << "empty " << id << '\n'; continue; }
        lvRect start, end;
        if (!props.first.getRect(start) || !props.last.getRect(end)) {
            std::cout << "positionless " << id << '\n'; continue;
        }
        auto trace = UnicodeToUtf8(props.first.toString() + U"|" + props.last.toString());
        unsigned long long pointer = 1469598103934665603ULL;
        for (int i=0; i<trace.length(); ++i) mix(pointer, (unsigned char)trace[i]);
        auto from = view.getBookmarkPage(props.first, true), to = view.getBookmarkPage(props.last, true);
        std::cout << "cue " << from << ' ' << to << ' ' << start.left << ' ' << start.top << ' '
                  << start.bottom << ' ' << end.left << ' ' << end.top << ' ' << end.bottom << ' '
                  << props.count << ' ' << props.content << ' ' << props.style << ' ' << props.italics << ' ' << props.bold
                  << ' ' << pointer << ' ' << id << '\n';
    }
    LVGrayDrawBuf buffer(view.GetWidth(), view.GetHeight(), 8);
    activeTrace = &trace;
    for (int page=0; page<view.getPageCount(); ++page) view.Draw(buffer, 0, page, false, false);
    activeTrace = nullptr;
    std::cout << "draw " << trace.chars << ' ' << trace.text << ' ' << trace.identity << ' '
              << trace.expected_offsets.size() << ' ' << trace.covered << ' ' << trace.duplicated << '\n';

}
int main(int argc, char **argv) {
    if (argc != 6) return 2; // book, epub.css, font dir, ID list, hyphenation data dir
    InitFontManager(lString8(""));
    for (auto face : {"Regular", "Bold", "Italic", "BoldItalic"}) {
        auto path = std::string(argv[3]) + "/Bookerly-" + face + ".ttf";
        if (!fontMan->RegisterFont(lString8(path.c_str()))) return 3;
    }
    // Mirror KOReader's initialize/setup sequence for CRE dictionary support.
    if (std::string(argv[5]) != "-" && !HyphMan::initDictionaries(lString32(argv[5]))) return 8;
    std::ifstream ids_file(argv[4]);
    std::vector<std::string> ids;
    std::string line;
    while (std::getline(ids_file, line)) if (!line.empty()) ids.push_back(line);
    if (ids.empty()) return 4;
    lString8 default_css;
    if (!LVLoadStylesheetFile(lString32(argv[2]), default_css)) return 5;
    default_css << "\np + p { margin-top: .5em !important; }\n";
    LVDocView view(8,true);
    view.setViewMode(DVM_PAGES, 1);
    view.setPageHeaderInfo(0);
    view.setDefaultFontFace(lString8("Bookerly"));
    auto prefs = LVCreatePropsContainer();
    prefs->setInt("crengine.render.block.rendering.flags", 0x7fffffff);
    prefs->setInt(PROP_RENDER_DPI, 96);
    prefs->setInt(PROP_EMBEDDED_STYLES, 1);
    prefs->setInt(PROP_EMBEDDED_FONTS, 1);
    prefs->setInt(PROP_FONT_KERNING, 3);
    view.propsApply(prefs);
    view.setDefaultInterlineSpace(100);
    std::string tag; int w,h,font,bottom,on; bool loaded = false;
    while (std::cin >> tag >> w >> h >> font >> bottom >> on) {
        view.setPageMargins(lvRect(22,32,22,bottom));
        view.Resize(w,h);
        view.setFontSize(font);
        auto css = default_css;
        if (on) css << "\nspan[type~=\"storyteller:sentence-span\"] { -cr-hint: keep-inline-sentence; }";
        view.setStyleSheet(css, false);
        if (!loaded && !view.LoadDocument(argv[1])) return 6;
        loaded = true;
        view.Render();
        report(view, ids, tag);
    }
}
