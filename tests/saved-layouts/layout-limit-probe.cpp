// Runs a list of commands on one folder of saved page layouts with a CREngine build, as one run of
// Fern would. Used by layout-limit.py.
//
// Usage: layout-limit-probe <epub.css> <regular.ttf> <layout folder> <limit in bytes> <command>...
//   start                       starts the cache again on the same folder, as a restart of Fern does
//   nospace create|write        only as the first command: Fern starts with no space for a new index, its
//                               temporary file cannot be created, or holds nothing. Lasts until "space"
//   space                       there is space again, without a restart
//   open <book>                 opens a book, lays it out or takes its saved layout, closes it
//   kill <book>                 the same, but the process ends before the book is closed
//   full <bytes> <book>         the same as open, with only so many bytes left for saved layouts
//   new <name> <book size> <layout size>
//                               saves a made-up layout for a book of that size
//   short|reject <name> <book size>   like again, but the index write or rename fails
//   again <name> <book size>    asks for that saved layout
// Output, one line per command: the command, then "name=value" for each of
//   started                     first line only: 0 when the start failed, and saved layouts are off
//   laid_out  1 when the pages were laid out or no layout was found, 0 when they came from a saved one
//   pages, text                 number of pages, and a fingerprint of the text, start and height of each
//   index_writes                times the index was written, and how many of them while closing the book
//   index                       name:size of each entry of the index file, newest first
//   files                       name:size of each saved layout, separated by commas
#include "lvdocview.h"
#include "lvdocviewprops.h"
#include "lvfntman.h"
#include <algorithm>
#include <cerrno>
#include <cstdarg>
#include <cstring>
#include <dirent.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>

static int index_writes = 0;
static bool short_index = false, reject_index = false;
static std::string no_space; // for a new index: "create" or "write" fails

// Count replacement of the index as well as the older in-place writes.
extern "C" int rename(const char *from, const char *to) {
    static auto real = (int (*)(const char *, const char *))dlsym(RTLD_NEXT, "rename");
    if (strstr(to, "/cr3cache.inx")) {
        if (reject_index) {
            errno = ENOSPC;
            return -1;
        }
        ++index_writes;
    }
    return real(from, to);
}
extern "C" int mkstemp(char *path) {
    static auto real = (int (*)(char *))dlsym(RTLD_NEXT, "mkstemp");
    if (no_space == "create") {
        errno = ENOSPC;
        return -1;
    }
    return real(path);
}
static long long space_left = -1; // for saved layouts; -1: no limit

static bool endsWith(const std::string &s, const std::string &end) {
    return s.size() >= end.size() && s.compare(s.size() - end.size(), end.size(), end) == 0;
}

// CREngine is linked statically: its calls to open() and write() come here.
static std::vector<int> layout_files;
extern "C" int open(const char *path, int flags, ...) {
    typedef int (*open_t)(const char *, int, ...);
    static open_t real = (open_t)dlsym(RTLD_NEXT, "open");
    va_list args;
    va_start(args, flags);
    int mode = (flags & O_CREAT) ? va_arg(args, int) : 0;
    va_end(args);
    int fd = real(path, flags, mode);
    if (fd >= 0) {
        if ((flags & O_TRUNC) && endsWith(path, "cr3cache.inx")) index_writes++;
        layout_files.erase(std::remove(layout_files.begin(), layout_files.end(), fd), layout_files.end());
        if (endsWith(path, ".cr3")) layout_files.push_back(fd);
    }
    return fd;
}
extern "C" ssize_t write(int fd, const void *buf, size_t count) {
    typedef ssize_t (*write_t)(int, const void *, size_t);
    static write_t real = (write_t)dlsym(RTLD_NEXT, "write");
    const char magic[] = "CoolReader3 Document Cache Directory Index";
    if (count >= sizeof(magic) && !memcmp(buf, magic, sizeof(magic)-1)) {
        if (short_index) return real(fd, buf, count/2);
        if (no_space == "write") {
            errno = ENOSPC;
            return -1;
        }
    }
    if (space_left >= 0 && std::find(layout_files.begin(), layout_files.end(), fd) != layout_files.end()) {
        if ((long long)count > space_left) {
            errno = ENOSPC;
            return -1;
        }
        space_left -= count;
    }
    return real(fd, buf, count);
}

struct Fingerprint {
    unsigned long long value = 14695981039346656037ULL;
    void add(const std::string &s) { for (unsigned char c : s) value = (value ^ c) * 1099511628211ULL; }
};

struct Callback : public LVDocViewCallback {
    int laid_out = 0;
    void OnFormatStart() override { laid_out = 1; }
};

static std::string folder, css_file;
static void report(const std::string &command, const std::string &values, int closing_writes) {
    std::vector<std::string> files;
    if (DIR *dir = opendir(folder.c_str())) {
        while (dirent *entry = readdir(dir)) {
            std::string name = entry->d_name;
            struct stat st;
            if (name.find(".cr3") != std::string::npos && stat((folder + "/" + name).c_str(), &st) == 0)
                files.push_back(name + ":" + std::to_string((long long)st.st_size));
        }
        closedir(dir);
    }
    std::sort(files.begin(), files.end());
    std::ifstream in(folder + "/cr3cache.inx", std::ios::binary);
    std::stringstream content;
    content << in.rdbuf();
    std::string bytes = content.str(), index;
    size_t pos = strlen("CoolReader3 Document Cache Directory Index\nV1.01\n");
    auto number = [&]() {
        unsigned n = 0;
        for (int i = 0; i < 4 && pos < bytes.size(); ++i) n |= (unsigned)(unsigned char)bytes[pos++] << (8 * i);
        return n;
    };
    for (unsigned count = number(); count > 0 && pos < bytes.size(); --count) {
        unsigned length = number();
        std::string name = bytes.substr(std::min(pos, bytes.size()), length);
        pos += length;
        index += (index.empty() ? "" : ",") + name + ":" + std::to_string(number());
    }
    std::cout << command << values << " index_writes=" << index_writes << "/" << closing_writes
              << " index=" << index << " files=";
    for (size_t i = 0; i < files.size(); ++i) std::cout << (i ? "," : "") << files[i];
    std::cout << std::endl;
    index_writes = 0;
}

static void openBook(const std::string &command, const std::string &path) {
    LVDocView *view = new LVDocView(8, true);
    Callback callback;
    view->setCallback(&callback);
    view->setViewMode(DVM_PAGES, 1);
    view->setPageHeaderInfo(0);
    view->setDefaultFontFace(lString8("Noto Sans"));
    auto prefs = LVCreatePropsContainer();
    prefs->setInt(PROP_RENDER_DPI, 96);
    prefs->setInt(PROP_EMBEDDED_STYLES, 1);
    prefs->setInt(PROP_EMBEDDED_FONTS, 1);
    prefs->setInt("crengine.render.block.rendering.flags", 0x7fffffff);
    prefs->setInt(PROP_MIN_FILE_SIZE_TO_CACHE, 65536); // as KOReader does
    view->propsApply(prefs);
    view->setDefaultInterlineSpace(100);
    view->setPageMargins(lvRect(22, 32, 22, 125));
    view->Resize(1264, 1680);
    view->setFontSize(47);
    lString8 css;
    LVLoadStylesheetFile(lString32(css_file.c_str()), css);
    css << "\nspan[type~=\"storyteller:sentence-span\"] { -cr-hint: keep-inline-sentence; }\n";
    view->setStyleSheet(css, false);
    std::ostringstream values;
    Fingerprint text;
    int pages = 0;
    if (view->LoadDocument(path.c_str())) {
        view->Render();
        view->checkRender();
        pages = view->getPageCount();
        for (int i = 0; i < pages; ++i) {
            text.add(std::to_string(view->getPageStartY(i)) + " " + std::to_string(view->getPageHeight(i)) + " ");
            text.add(UnicodeToUtf8(view->getPageText(false, i)).c_str());
        }
    }
    values << " laid_out=" << callback.laid_out << " pages=" << pages << " text=" << std::hex << text.value;
    int before = index_writes;
    if (command == "kill") {
        report(command, values.str(), 0);
        _exit(0);
    }
    view->setCallback(NULL);
    delete view; // saves the layout, as closing a book in KOReader does
    report(command, values.str(), index_writes - before);
}

int main(int argc, char **argv) {
    if (argc < 5) return 2;
    css_file = argv[1];
    folder = argv[3];
    lvsize_t limit = (lvsize_t)atoll(argv[4]);
    InitFontManager(lString8(""));
    if (!fontMan->RegisterFont(lString8(argv[2]))) return 3;
    setStorageMaxUncompressedSizeFactor(40); // as KOReader does
    if (argc > 6 && !strcmp(argv[5], "nospace")) no_space = argv[6];
    bool started = ldomDocCache::init(Utf8ToUnicode(lString8(folder.c_str())), limit);
    if (!started && no_space.empty()) return 5;
    report("start", started ? " started=1" : " started=0", 0);
    for (int i = 5; i < argc; ++i) {
        std::string command = argv[i];
        lString32 path;
        if (command == "start") {
            if (!ldomDocCache::init(Utf8ToUnicode(lString8(folder.c_str())), limit)) return 5;
            report(command, "", 0);
        } else if (command == "nospace") {
            ++i; // see above
            report(command, "", 0);
        } else if (command == "space") {
            no_space.clear();
            report(command, "", 0);
        } else if (command == "open" || command == "kill") {
            openBook(command, argv[++i]);
        } else if (command == "full") {
            space_left = atoll(argv[++i]);
            openBook(command, argv[++i]);
            space_left = -1;
        } else if (command == "new") {
            lString32 name(argv[i + 1]);
            lUInt32 book = (lUInt32)strtoul(argv[i + 2], NULL, 10);
            std::vector<lUInt8> data(atoll(argv[i + 3]), 'x');
            i += 3;
            LVStreamRef stream = ldomDocCache::createNew(name, book, 1, book, path);
            if (stream.isNull()) return 6;
            if (!data.empty()) stream->Write(data.data(), data.size(), NULL);
            stream->Flush(true);
            stream.Clear();
            report(command, "", 0);
        } else if (command == "again" || command == "short" || command == "reject") {
            short_index = command == "short";
            reject_index = command == "reject";
            lString32 name(argv[i + 1]);
            lUInt32 book = (lUInt32)strtoul(argv[i + 2], NULL, 10);
            i += 2;
            bool found = !ldomDocCache::openExisting(name, book, 1, path).isNull();
            short_index = reject_index = false;
            report(command, found ? " laid_out=0" : " laid_out=1", 0);
        } else {
            return 2;
        }
    }
    return 0;
}
