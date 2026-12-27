// Opens one document with a CREngine build and reports its identity (which names its saved
// layout), what was read from its file, and its pages. Used by document-identity.py.
//
// Usage: identity-probe <epub.css> <regular.ttf> <layout folder> <document>
// Output, one "name value" per line:
//   identity       the document's identity when loading starts, as 8 hexadecimal digits
//   read_identity  bytes read from the document before loading starts (after the open call)
//   read_layout    bytes read from the document before pages are laid out, or in all from a saved layout
//   loaded         1 when the document could be loaded
//   laid_out       1 when the pages were laid out, 0 when they came from a saved layout
//   layout_file    name of the saved layout
//   pages, text    number of pages, and a fingerprint of the text, start and height of each one
//   ms             milliseconds: identity, load, layout, saving the layout
#include "lvdocview.h"
#include "lvdocviewprops.h"
#include "lvfntman.h"
#include <chrono>
#include <dlfcn.h>
#include <iostream>
#include <string>
#include <sys/stat.h>
#include <unistd.h>

static struct stat document;
static unsigned long long bytes_read = 0;

// CREngine is linked statically: its calls to read() come here.
extern "C" ssize_t read(int fd, void *buf, size_t count) {
    typedef ssize_t (*read_t)(int, void *, size_t);
    static read_t real = (read_t)dlsym(RTLD_NEXT, "read");
    ssize_t n = real(fd, buf, count);
    struct stat st;
    if (n > 0 && document.st_ino && fstat(fd, &st) == 0 && st.st_ino == document.st_ino && st.st_dev == document.st_dev)
        bytes_read += (unsigned long long)n;
    return n;
}

static double now() {
    using namespace std::chrono;
    return duration<double, std::milli>(steady_clock::now().time_since_epoch()).count();
}

struct Callback : public LVDocViewCallback {
    LVDocView *view = nullptr;
    unsigned identity = 0;
    unsigned long long read_identity = 0, read_layout = 0;
    double loading = 0;
    int laid_out = 0;
    void OnLoadFileStart(lString32) override {
        loading = now();
        identity = view->getFileCRC32();
        read_identity = bytes_read;
    }
    void OnFormatStart() override {
        laid_out = 1;
        read_layout = bytes_read;
    }
};

int main(int argc, char **argv) {
    if (argc != 5) return 2;
    InitFontManager(lString8(""));
    if (!fontMan->RegisterFont(lString8(argv[2]))) return 3;
    lString8 css;
    if (!LVLoadStylesheetFile(lString32(argv[1]), css)) return 4;
    setStorageMaxUncompressedSizeFactor(20); // as KOReader does: keeps the pages of these books in memory
    if (!ldomDocCache::init(Utf8ToUnicode(lString8(argv[3])), 64 * 1024 * 1024)) return 5;
    if (stat(argv[4], &document) != 0) return 6;

    LVDocView view(8, true);
    Callback callback;
    callback.view = &view;
    view.setCallback(&callback);
    view.setViewMode(DVM_PAGES, 1);
    view.setPageHeaderInfo(0);
    view.setDefaultFontFace(lString8("Noto Sans"));
    auto prefs = LVCreatePropsContainer();
    prefs->setInt(PROP_RENDER_DPI, 96);
    prefs->setInt(PROP_EMBEDDED_STYLES, 1);
    prefs->setInt(PROP_EMBEDDED_FONTS, 1);
    prefs->setInt("crengine.render.block.rendering.flags", 0x7fffffff);
    view.propsApply(prefs);
    view.setDefaultInterlineSpace(100);
    view.setPageMargins(lvRect(22, 32, 22, 125));
    view.Resize(1264, 1680);
    view.setFontSize(47);
    css << "\nspan[type~=\"storyteller:sentence-span\"] { -cr-hint: keep-inline-sentence; }\n";
    view.setStyleSheet(css, false);

    double t0 = now();
    bool loaded = view.LoadDocument(argv[4]);
    double t1 = now();
    char hex[16];
    snprintf(hex, sizeof(hex), "%08x", callback.identity);
    std::cout << "identity " << hex << "\nread_identity " << callback.read_identity << "\nloaded " << loaded << "\n";
    if (!loaded) return 0;
    view.Render();
    view.checkRender();
    double t2 = now();
    unsigned long long text = 14695981039346656037ULL;
    auto add = [&](const std::string &s) { for (unsigned char c : s) text = (text ^ c) * 1099511628211ULL; };
    int pages = view.getPageCount();
    if (!callback.laid_out) callback.read_layout = bytes_read;
    for (int i = 0; i < pages; ++i) {
        add(std::to_string(view.getPageStartY(i)) + " " + std::to_string(view.getPageHeight(i)) + " ");
        add(UnicodeToUtf8(view.getPageText(false, i)).c_str());
    }
    double t3 = now();
    view.updateCache();
    double t4 = now();
    std::string file = UnicodeToUtf8(view.getDocument()->getCacheFilePath()).c_str();
    std::cout << "read_layout " << callback.read_layout << "\nlaid_out " << callback.laid_out
              << "\nlayout_file " << file.substr(file.rfind('/') + 1) << "\npages " << pages << "\ntext " << std::hex << text << std::dec
              << "\nms " << (int)(callback.loading - t0) << " " << (int)(t1 - callback.loading) << " " << (int)(t2 - t1) << " " << (int)(t4 - t3) << "\n";
    return 0;
}
