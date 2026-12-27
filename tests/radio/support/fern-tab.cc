// The Fern tab on Kobo Home: its long press, its colors and the one-shot open. The code under test is cut from
// forks/NickelMenu/src/nickelmenu.cc into part.inc by tests/radio/nickelmenu-fork.py. Qt is a stand-in with only what
// that code uses, and timers run on a clock that the cases move. Prints one line per check.
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <functional>
#include <map>
#include <string>
#include <vector>
#include "nickelmenu.h"
#include "openonce.h"

// ---- Qt
#define QT_VERSION_CHECK(a, b, c) (((a) << 16) | ((b) << 8) | (c))
#define QT_VERSION QT_VERSION_CHECK(6, 5, 0)
typedef int64_t qint64;
static qint64 now_ms = 1000;
struct Pending { qint64 at; const void *owner; std::function<void()> run; };
static std::vector<Pending> pending;
static void advance(qint64 ms) {
    const qint64 end = now_ms + ms;
    for (;;) {
        size_t next = pending.size();
        for (size_t i = 0; i < pending.size(); i++)
            if (pending[i].at <= end && (next == pending.size() || pending[i].at < pending[next].at)) next = i;
        if (next == pending.size()) break;
        const Pending task = pending[next];
        pending.erase(pending.begin() + next);
        now_ms = task.at;
        task.run();
    }
    now_ms = end;
}
struct QPoint { int x = 0, y = 0; };
struct QPointF { QPoint at; QPoint toPoint() const { return at; } };
struct QRect {
    int x, y, w, h;
    bool contains(QPoint p) const { return p.x >= x && p.x < x + w && p.y >= y && p.y < y + h; }
    QPoint center() const { return {x + w / 2, y + h / 2}; }
};
struct QString : std::string {
    bool isEmpty() const { return empty(); }
};
struct QEvent {
    enum Type { None, MouseButtonPress, MouseButtonRelease, MouseMove, TouchBegin, TouchUpdate, TouchEnd, TouchCancel };
    Type kind;
    explicit QEvent(Type kind) : kind(kind) {}
    Type type() const { return kind; }
};
namespace Qt { enum MouseButtons { NoButton, LeftButton }; }
struct QMouseEvent : QEvent {
    QPoint at; Qt::MouseButtons held;
    QMouseEvent(Type kind, QPoint at, Qt::MouseButtons held = Qt::LeftButton) : QEvent(kind), at(at), held(held) {}
    QPointF globalPosition() const { return {at}; }
    Qt::MouseButtons buttons() const { return held; }
};
struct QEventPoint {
    enum State { Updated, Released };
    int number; QPoint at; State now = Updated;
    int id() const { return number; }
    State state() const { return now; }
    QPointF globalPosition() const { return {at}; }
};
struct Points : std::vector<QEventPoint> {
    using std::vector<QEventPoint>::vector;
    bool isEmpty() const { return empty(); }
    const QEventPoint &constFirst() const { return front(); }
};
struct QTouchEvent : QEvent {
    Points all;
    QTouchEvent(Type kind, Points all) : QEvent(kind), all(all) {}
    const Points &points() const { return all; }
};
struct QMetaObject { const char *className() const { return "Window"; } };
struct QObject {
    virtual ~QObject() {}
    virtual bool eventFilter(QObject *, QEvent *) { return false; }
    virtual bool isWidgetType() const { return false; }
    virtual bool isWindowType() const { return false; }
    const QMetaObject *metaObject() const { static QMetaObject meta; return &meta; }
    template <class Timer, class Signal, class Run>
    static void connect(Timer *timer, Signal, QObject *, Run run) { timer->on_timeout = run; }
    QObject() {}
    explicit QObject(QObject *) {}
};
struct QWindow : QObject { bool isWindowType() const override { return true; } };
struct QWidget : QObject {
    QWidget *parent; QRect place; bool visible = true; QWidget *on_top = nullptr; QWindow handle;
    QWidget(QWidget *parent, QRect place) : parent(parent), place(place) {} // place: on the screen
    bool isWidgetType() const override { return true; }
    bool isVisible() const { return visible; }
    QWidget *window() { return parent ? parent->window() : this; }
    const QWidget *window() const { return parent ? parent->window() : this; }
    QWindow *windowHandle() { return &handle; }
    QRect rect() const { return {0, 0, place.w, place.h}; }
    QPoint mapFromGlobal(QPoint p) const { return {p.x - place.x, p.y - place.y}; }
    QPoint mapToGlobal(QPoint p) const { return {p.x + place.x, p.y + place.y}; }
    QWidget *childAt(QPoint) { return on_top; } // what is drawn on top, set by the case
    bool isAncestorOf(const QWidget *other) const {
        for (const QWidget *w = other->parent; w; w = w->parent) if (w == this) return true;
        return false;
    }
};
template <class T> struct QPointer {
    T *to;
    QPointer(T *to = nullptr) : to(to) {}
    operator T *() const { return to; }
    T *operator->() const { return to; }
};
struct QTimer {
    std::function<void()> on_timeout; int interval = 0;
    void timeout() {}
    void setSingleShot(bool) {}
    void setInterval(int ms) { interval = ms; }
    bool isActive() const { for (auto &task : pending) if (task.owner == this) return true; return false; }
    void stop() { for (size_t i = pending.size(); i--;) if (pending[i].owner == this) pending.erase(pending.begin() + i); }
    void start() { stop(); pending.push_back({now_ms + interval, this, [this] { on_timeout(); }}); }
    template <class Run> static void singleShot(int ms, QObject *owner, Run run) { pending.push_back({now_ms + ms, owner, run}); }
};
struct QElapsedTimer {
    qint64 since = -1;
    bool isValid() const { return since >= 0; }
    qint64 elapsed() const { return now_ms - since; }
    void start() { since = now_ms; }
};
struct QApplication {
    QObject *filter = nullptr;
    void installEventFilter(QObject *to) { filter = to; }
    static QWidget *popup, *modal, *active;
    static QWidget *activePopupWidget() { return popup; }
    static QWidget *activeModalWidget() { return modal; }
    static QWidget *activeWindow() { return active; }
};
QWidget *QApplication::popup, *QApplication::modal, *QApplication::active;
static QApplication application, *qApp = &application;

// ---- What the tab code calls
typedef QWidget MainNavButton;
static std::string did;              // what happened, in order
static std::string said;             // the log
static std::map<std::string, std::string> options;
static char fern[] = "Fern", other[] = "Other";
static nm_menu_item_t fern_item{NM_MENU_LOCATION(main), fern, nullptr}, other_item{NM_MENU_LOCATION(reader), other, nullptr};
static nm_menu_item_t *items[] = {&other_item, &fern_item};
static nm_open_once_result_t flag;
static nm_open_once_state_t *latch;
#define NM_LOG(...) do { char line[512]; snprintf(line, sizeof line, __VA_ARGS__); said += line; said += "\n"; } while (0)
static const char *nm_global_config_experimental(const char *key) {
    auto found = options.find(key);
    return found == options.end() ? nullptr : found->second.c_str();
}
static int nm_global_config_update() { did += "config "; return 1; }
static nm_menu_item_t **nm_global_config_items(size_t *n) { *n = 2; return items; }
static void nm_menu_item_do(nm_menu_item_t *it, void *, void *) { did += std::string("run:") + it->lbl + " "; now_ms += 3000; }
static void nm_show_toast(const QString &, int) { did += "toast "; }
extern "C" nm_open_once_result_t nm_open_once_consume(nm_open_once_state_t *state, const char *path, time_t now, nm_open_once_info_t *info) {
    did += std::string("flag:") + path + " ";
    latch = state;
    if (llabs(static_cast<long long>(now - time(nullptr))) > 60) did += "wrong-time ";
    *info = nm_open_once_info_t{1, 0, nullptr};
    return flag;
}
extern "C" const char *nm_open_once_result_str(nm_open_once_result_t) { return "result"; }
static void default_colors(MainNavButton *) { did += "colors "; }

static void (*MainNavButton_defaultColors)(MainNavButton *) = default_colors;
#include "part.inc"

// ---- Cases
static int failures = 0;
static void check(bool ok, const std::string &what) {
    printf("%s %s\n", ok ? "ok   " : "FAIL ", what.c_str());
    if (!ok) { failures++; printf("      did: %s\n      log: %s\n", did.c_str(), said.c_str()); }
}
static const QPoint ON_TAB{550, 1050}, OFF_TAB{100, 100};
struct Home {
    QWidget window{nullptr, {0, 0, 1000, 1100}}, bar{&window, {0, 1000, 1000, 100}}, tab{&bar, {500, 1000, 100, 100}};
    QWidget cover{&window, {0, 900, 1000, 200}};
    QObject shim;
    NMTabGesture *gesture;
    explicit Home(bool tap_item = true) {
        pending.clear(); options.clear(); did.clear(); said.clear();
        QApplication::popup = QApplication::modal = QApplication::active = nullptr;
        nm_tab_tap_item_last_run = QElapsedTimer();
        MainNavButton_defaultColors = default_colors;
        if (tap_item) options["menu_main_15505_tap_item"] = "Fern";
        window.on_top = &tab;
        gesture = new NMTabGesture(&shim, &tab);
        gesture->set_on_long([] { did += "menu "; });
    }
    ~Home() { delete gesture; }
    void send(QEvent &&event, QObject *to = nullptr) { application.filter->eventFilter(to ? to : &tab, &event); }
    void press(QPoint at = ON_TAB) { send(QMouseEvent(QEvent::MouseButtonPress, at)); }
    void release() { send(QMouseEvent(QEvent::MouseButtonRelease, ON_TAB)); }
};

static void colors() {
    {
        Home home;
        home.press();
        advance(599);
        check(did == "", "nothing happens before the hold time");
        advance(1);
        check(did == "colors menu ", "a long press puts the tab's colors back, then opens the menu");
        check(home.gesture->fired, "the press counts as a long press");
        home.release();
        check(did == "colors menu colors ", "lifting the finger puts them back again");
        home.release();
        check(did == "colors menu colors ", "once, though Qt delivers the release several times");
        home.gesture->menu_hiding();
        check(did == "colors menu colors colors ", "closing the menu puts them back");
    }
    {
        Home home;
        home.press();
        advance(300);
        home.release();
        advance(5000);
        check(did == "", "an ordinary tap leaves the colors to Kobo Home");
    }
    {
        Home home(false);
        home.gesture->menu_hiding();
        check(did == "colors ", "closing the menu puts them back without the tap item too");
        home.press();
        advance(5000);
        check(did == "colors ", "and without it a hold opens nothing");
    }
    {
        Home home;
        MainNavButton_defaultColors = nullptr;
        home.press();
        advance(600);
        home.release();
        home.gesture->menu_hiding();
        check(did == "menu ", "a Kobo Home without that function still opens the menu");
        const std::string line = "cannot restore the NickelMenu tab colors";
        check(said.find(line) != std::string::npos && said.find(line) == said.rfind(line), "and the log says so once");
    }
    {
        Home home;
        home.press();
        home.tab.visible = false;
        advance(600);
        check(did == "", "a tab that is gone opens no menu");
    }
    {
        Home home;
        home.press();
        home.send(QMouseEvent(QEvent::MouseMove, OFF_TAB));
        advance(5000);
        check(did == "", "sliding off the tab ends the hold");
        home.release();
        home.press(OFF_TAB);
        advance(5000);
        check(did == "", "a press elsewhere is not a hold on the tab");
    }
    {
        Home home;
        home.send(QTouchEvent(QEvent::TouchBegin, {{7, ON_TAB}}), home.window.windowHandle());
        home.send(QTouchEvent(QEvent::TouchUpdate, {{8, OFF_TAB}, {7, ON_TAB}}));
        advance(600);
        home.send(QTouchEvent(QEvent::TouchEnd, {{7, ON_TAB, QEventPoint::Released}}));
        check(did == "colors menu colors ", "a touch does the same, whatever a second finger does");
    }
}

static void open_once() {
    const char *PATH = "/flag/open-fern-once";
    const std::string opened = "flag:/flag/open-fern-once config run:Fern ";
    const std::string kept = "flag:/flag/open-fern-once ";
    auto start = [&](Home &home, nm_open_once_result_t result = NM_OPEN_ONCE_FRESH) {
        options["menu_main_15505_open_once"] = PATH;
        flag = result;
        nm_tab_open_once(&home.shim, &home.tab, home.gesture);
    };
    {
        Home home;
        nm_tab_open_once(&home.shim, &home.tab, home.gesture);
        advance(20000);
        check(did == "", "without the option the tab code returns before touching any file");
    }
    {
        Home home;
        start(home);
        check(latch == &nm_tab_open_once_state, "the flag is consumed with the process latch");
        advance(7999);
        check(did == kept, "Kobo Home gets 8 s to settle");
        advance(1);
        check(did == opened, "a fresh flag runs the tap item once");
        check(NMTabGesture::tap_item_guarded(), "a tap right after it does not run it again");
        advance(60000);
        check(did == opened, "and never twice");
    }
    for (nm_open_once_result_t result : {NM_OPEN_ONCE_DONE, NM_OPEN_ONCE_BAD_PATH, NM_OPEN_ONCE_ABSENT, NM_OPEN_ONCE_STALE,
                                         NM_OPEN_ONCE_INVALID, NM_OPEN_ONCE_ERROR}) {
        Home home;
        start(home, result);
        advance(20000);
        check(did == kept, "flag result " + std::to_string(result) + " opens nothing");
    }
    QWidget dialog{nullptr, {0, 0, 10, 10}};
    const std::pair<const char *, std::function<void(Home &)>> guards[] = {
        {"a hidden tab", [](Home &home) { home.tab.visible = false; }},
        {"an open popup", [&](Home &) { QApplication::popup = &dialog; }},
        {"a modal dialog", [&](Home &) { QApplication::modal = &dialog; }},
        {"another active window", [&](Home &) { QApplication::active = &dialog; }},
        {"something over the tab", [](Home &home) { home.window.on_top = &home.cover; }},
        {"nothing at the tab's place", [](Home &home) { home.window.on_top = nullptr; }},
        {"a touch anywhere since the tab was built", [](Home &home) { home.press(OFF_TAB); home.release(); }},
        {"a tap that ran the item", [](Home &) { NMTabGesture::tap_item_ran(); }},
    };
    for (auto &guard : guards) {
        Home home;
        start(home);
        advance(5000);
        guard.second(home);
        advance(20000);
        check(did == kept, std::string("the delayed launch stops for ") + guard.first);
    }
    for (const char *name : {"Other", "Missing", ""}) {
        Home home;
        start(home);
        if (*name) options["menu_main_15505_tap_item"] = name; else options.erase("menu_main_15505_tap_item");
        advance(20000);
        check(did == kept + "config ", std::string("no item of the main menu: ") + (*name ? name : "not set"));
    }
    {
        Home home;
        QApplication::active = &home.window;
        home.window.on_top = &home.bar; // Kobo Home may mark the tab transparent for touches
        start(home);
        advance(20000);
        check(did == opened, "its own window and the bar under the tab do not stop it");
    }
}

int main() {
    colors();
    open_once();
    return failures ? 1 : 0;
}
