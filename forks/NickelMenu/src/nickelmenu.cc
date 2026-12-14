#include <QAction>
#include <QApplication>
#include <QByteArray>
#include <QCoreApplication>
#include <QDialog>
#include <QElapsedTimer>
#include <QHash>
#include <QFile>
#include <QLayout>
#include <QMenu>
#include <QMetaProperty>
#include <QMouseEvent>
#include <QPointer>
#include <QProcess>
#include <QPushButton>
#include <QRegularExpression>
#include <QScreen>
#include <QScopedValueRollback>
#include <QString>
#include <QTimer>
#include <QTouchEvent>
#include <QUrl>
#include <QWidget>
#include <QWidgetAction>
#include <QWindow>

#include <cstdlib>
#include <cstring>
#include <ctime>
#include <functional>

#include <NickelHook.h>
#include "native.h"

#include "action.h"
#include "config.h"
#include "nickelmenu.h"
#include "openonce.h"
#include "util.h"

typedef QWidget MenuTextItem; // it's actually a subclass, but we don't need its functionality directly, so we'll stay on the safe side
typedef void MainWindowController;

// AbstractNickelMenuController::createMenuTextItem creates a menu item
// (allocated on the heap). The last parameter has been empty everywhere I've
// seen it. The checked option does not have any effect unless checkable is true
// (see the search menu for an example).
static MenuTextItem* (*AbstractNickelMenuController_createMenuTextItem)(void*, QMenu* menu, QString const& text, bool checkable, bool checked, QString const& /*I think it's for QObject::setObjectName*/);

// AbstractNickelMenuController::createAction finishes adding the action to the
// menu. The actionWidget should be a MenuTextItem (allocated on the heap). If
// disabled is true, the item will appear greyed out. Note that for the
// separator, even in the main menu (removed in FW 15505), it'll inherit the
// color of a Reader Menu separator (#666), rather than the usual dim (#BBB) or
// solid (#000) ones seen in the stock main menu.
//
// The code is basically:
//     act = new QWidgetAction(this, arg2);
//     act->setEnabled(arg4);
//     if (arg3)
//         connect(act, &QAction::triggered, &QWidget::hide, arg1);
//     arg1->addAction(act);
//     if (arg5)
//         arg1->addSeparator();
static QAction* (*AbstractNickelMenuController_createAction)(void*, QMenu* menu, QWidget* actionWidget, bool closeOnTap, bool disabled, bool separatorAfter);

// ConfirmationDialogFactory::showOKDialog shows an dialog box with an OK
// button, and should only be called from the main thread (or a signal handler).
// Note that ConfirmationDialog uses Qt::RichText for the body.
static void (*ConfirmationDialogFactory_showOKDialog)(QString const& title, QString const& body);
#if NM_QT_MAJOR >= 6
static QDialog *(*ConfirmationDialogFactory_getConfirmationDialog)(QWidget *parent);
static void (*ConfirmationDialog_setTitle)(QDialog *, QString const&);
static void (*ConfirmationDialog_setText)(QDialog *, QString const&);
static void (*ConfirmationDialog_setAcceptButtonText)(QDialog *, QString const&);
static void (*ConfirmationDialog_setRejectButtonText)(QDialog *, QString const&);
static void (*ConfirmationDialog_setRejectButtonVisible)(QDialog *, bool);
static void (*ConfirmationDialog_setRejectOnOutsideTap)(QDialog *, bool);
#endif

MainWindowController *(*MainWindowController_sharedInstance)();

// MainWindowController::toast shows a message as an overlay, and should only be
// called from the main thread (or a signal handler).
void (*MainWindowController_toast)(MainWindowController*, QString const& primary, QString const& secondary, int milliseconds);

// *MenuSeparator::*MenuSeparator initializes a main menu separator which can be
// added to the menu with QWidget::addAction. The menu should be its parent. It
// initializes a QAction.
static void (*LightMenuSeparator_LightMenuSeparator)(void*, QWidget* parent);
static void (*BoldMenuSeparator_BoldMenuSeparator)(void*, QWidget* parent);

// New bottom tab bar which replaced the main menu on 15505+.
typedef QWidget MainNavButton;
typedef QWidget MainNavView;
void (*MainNavView_MainNavView)(MainNavView*, QWidget* parent);
void (*MainNavButton_MainNavButton)(MainNavButton*, QWidget* parent);
void (*MainNavButton_setPixmap)(MainNavButton*, QString const& pixmapName);
void (*MainNavButton_setActivePixmap)(MainNavButton*, QString const& pixmapName);
void (*MainNavButton_setText)(MainNavButton*, QString const& text);
void (*MainNavButton_tapped)(MainNavButton*); // signal
// Fern: MainNavButton::tapGesture reverses the button's colors (dark
// background, light icon and label) when its TapGesture starts, and calls
// defaultColors when the gesture finishes or is canceled. defaultColors puts
// the normal colors back and schedules a repaint if they are reversed, and
// does nothing otherwise.
void (*MainNavButton_defaultColors)(MainNavButton*);

// Creating menus from scratch (for the menu above on 15505+).
typedef QMenu TouchMenu;
typedef TouchMenu NickelTouchMenu;
typedef int DecorationPosition;
void (*NickelTouchMenu_NickelTouchMenu)(NickelTouchMenu*, QWidget* parent, DecorationPosition position);
void (*MenuTextItem_MenuTextItem)(MenuTextItem*, QWidget* parent, bool checkable, bool italic);
void (*MenuTextItem_setText)(MenuTextItem*, QString const& text);
void (*MenuTextItem_registerForTapGestures)(MenuTextItem*);

// Selection menu stuff (14622+).
typedef void SelectionMenuController; // note: items are re-initialized every time the menu is opened
typedef QWidget SelectionMenuView;
typedef void WebSearchMixinBase;
void (*SelectionMenuController_lookupWikipedia)(SelectionMenuController*);
void (*SelectionMenuController_setupSearchOptions)(SelectionMenuController*, bool);
SelectionMenuView *(*SelectionMenuController_menuView)(SelectionMenuController*);
void (*SelectionMenuController_close)(SelectionMenuController*);
void (*SelectionMenuController_clearSelection)(SelectionMenuController*);
QString (*PageImageReader_selectedText)(QWidget*);
void (*SelectionMenuController_onSearchInBook) (SelectionMenuController*);
void (*SelectionMenuController_lookupWeb)(SelectionMenuController*); // 14622-18838
void (*SelectionMenuController_lookupGoogle)(SelectionMenuController*); // 19086+ (replaces lookupWeb, alternative 1)
void (*SelectionMenuController_lookupBaidu)(SelectionMenuController*); // 19086+ (replaces lookupWeb, alternative 2)
void (*SelectionMenuController_addMenuItem)(SelectionMenuController*, SelectionMenuView* smv, MenuTextItem* mti, const char *slot); // note: the MenuTextItem is created by SelectionMenuController_createMenuTextItem, with smv as the parent (the first QWidget* argument)
void (*SelectionMenuView_addMenuItem)(SelectionMenuView*, MenuTextItem *mti); // note: this adds the separator and the item (it doesn't connect signals or things like that)
void (*WebSearchMixinBase_doWikipediaSearch)(WebSearchMixinBase *, QString const& selection, QString const& locale);

static struct nh_info NickelMenu = (struct nh_info){
    .name            = "NickelMenu",
    .desc            = "Integrated launcher for Nickel.",
    .uninstall_flag  = NM_CONFIG_DIR "/uninstall",
#ifdef NM_UNINSTALL_CONFIGDIR
    .uninstall_xflag = NM_CONFIG_DIR,
#else
    .uninstall_xflag = NULL,
#endif
    .failsafe_delay  = 3,
};

static struct nh_hook NickelMenuHook[] = {
    {.sym = "_ZN23SelectionMenuController18setupSearchOptionsEb", .sym_new = "_nm_selection_search", .lib = "libnickel.so.1.0.0", .out = nh_symoutptr(SelectionMenuController_setupSearchOptions), .desc = nullptr, .optional = true}, //libnickel 6.0 * _ZN23SelectionMenuController18setupSearchOptionsEb
    // menu injection
    {.sym = "_ZN28AbstractNickelMenuController18createMenuTextItemEP5QMenuRK7QStringbbS4_", .sym_new = "_nm_menu_hook", .lib = "libnickel.so.1.0.0", .out = nh_symoutptr(AbstractNickelMenuController_createMenuTextItem), .desc = nullptr, .optional = true}, //libnickel 4.6 * _ZN28AbstractNickelMenuController18createMenuTextItemEP5QMenuRK7QStringbbS4_

    // bottom nav main menu button injection (15505+)
    {.sym = "_ZN11MainNavViewC1EP7QWidget", .sym_new = "_nm_menu_hook2", .lib = "libnickel.so.1.0.0", .out = nh_symoutptr(MainNavView_MainNavView), .desc = "bottom nav main menu button injection (15505+)", .optional = true}, //libnickel 4.23.15505 * _ZN11MainNavViewC1EP7QWidget

    // selection menu injection
    {.sym = "_ZN23SelectionMenuController11addMenuItemEP17SelectionMenuViewP12MenuTextItemPKc", .sym_new = "_nm_menu_hook3", .lib = "libnickel.so.1.0.0", .out = nh_symoutptr(SelectionMenuController_addMenuItem),  .desc = "selection menu injection",                     .optional = true}, //libnickel 4.20.14622 * _ZN23SelectionMenuController11addMenuItemEP17SelectionMenuViewP12MenuTextItemPKc
    {.sym = "_ZN18WebSearchMixinBase17doWikipediaSearchERK7QStringS2_",                         .sym_new = "_nm_menu_hook4", .lib = "libnickel.so.1.0.0", .out = nh_symoutptr(WebSearchMixinBase_doWikipediaSearch), .desc = "selection menu injection (wikipedia handler)", .optional = true}, //libnickel 4.20.14622 * _ZN18WebSearchMixinBase17doWikipediaSearchERK7QStringS2_

    // null
    {0},
};

static struct nh_dlsym NickelMenuDlsym[] = {
    {.name = "_ZN23SelectionMenuController14clearSelectionEv", .out = nh_symoutptr(SelectionMenuController_clearSelection), .desc = nullptr, .optional = true}, //libnickel 6.0 * _ZN23SelectionMenuController14clearSelectionEv
    {.name = "_ZN23SelectionMenuController5closeEv", .out = nh_symoutptr(SelectionMenuController_close), .desc = nullptr, .optional = true}, //libnickel 6.0 * _ZN23SelectionMenuController5closeEv
    {.name = "_ZN15PageImageReader12selectedTextEv", .out = nh_symoutptr(PageImageReader_selectedText), .desc = nullptr, .optional = true}, //libnickel 6.0 * _ZN15PageImageReader12selectedTextEv
    {.name = "_ZN23SelectionMenuController8menuViewEv", .out = nh_symoutptr(SelectionMenuController_menuView), .desc = nullptr, .optional = true}, //libnickel 6.0 * _ZN23SelectionMenuController8menuViewEv
    // menu injection
    {.name = "_ZN28AbstractNickelMenuController18createMenuTextItemEP5QMenuRK7QStringbbS4_", .out = nh_symoutptr(AbstractNickelMenuController_createMenuTextItem), .desc = nullptr, .optional = true}, //libnickel 4.6 * _ZN28AbstractNickelMenuController18createMenuTextItemEP5QMenuRK7QStringbbS4_
    {.name = "_ZN22AbstractMenuController12createActionEP5QMenuP7QWidgetbbb",                .out = nh_symoutptr(AbstractNickelMenuController_createAction), .desc = nullptr, .optional = true},       //libnickel 4.6 * _ZN22AbstractMenuController12createActionEP5QMenuP7QWidgetbbb
    {.name = "_ZN25ConfirmationDialogFactory12showOKDialogERK7QStringS2_",                   .out = nh_symoutptr(ConfirmationDialogFactory_showOKDialog), .desc = nullptr, .optional = true},          //libnickel 4.6 * _ZN25ConfirmationDialogFactory12showOKDialogERK7QStringS2_
#if NM_QT_MAJOR >= 6
    {.name = "_ZN25ConfirmationDialogFactory21getConfirmationDialogEP7QWidget", .out = nh_symoutptr(ConfirmationDialogFactory_getConfirmationDialog), .desc = nullptr, .optional = true}, //libnickel 6.0 * _ZN25ConfirmationDialogFactory21getConfirmationDialogEP7QWidget
    {.name = "_ZN18ConfirmationDialog8setTitleERK7QString", .out = nh_symoutptr(ConfirmationDialog_setTitle), .desc = nullptr, .optional = true}, //libnickel 6.0 * _ZN18ConfirmationDialog8setTitleERK7QString
    {.name = "_ZN18ConfirmationDialog7setTextERK7QString", .out = nh_symoutptr(ConfirmationDialog_setText), .desc = nullptr, .optional = true}, //libnickel 6.0 * _ZN18ConfirmationDialog7setTextERK7QString
    {.name = "_ZN18ConfirmationDialog19setAcceptButtonTextERK7QString", .out = nh_symoutptr(ConfirmationDialog_setAcceptButtonText), .desc = nullptr, .optional = true}, //libnickel 6.0 * _ZN18ConfirmationDialog19setAcceptButtonTextERK7QString
    {.name = "_ZN18ConfirmationDialog19setRejectButtonTextERK7QString", .out = nh_symoutptr(ConfirmationDialog_setRejectButtonText), .desc = nullptr, .optional = true}, //libnickel 6.0 * _ZN18ConfirmationDialog19setRejectButtonTextERK7QString
    {.name = "_ZN18ConfirmationDialog22setRejectButtonVisibleEb", .out = nh_symoutptr(ConfirmationDialog_setRejectButtonVisible), .desc = nullptr, .optional = true}, //libnickel 6.0 * _ZN18ConfirmationDialog22setRejectButtonVisibleEb
    {.name = "_ZN18ConfirmationDialog21setRejectOnOutsideTapEb", .out = nh_symoutptr(ConfirmationDialog_setRejectOnOutsideTap), .desc = nullptr, .optional = true}, //libnickel 6.0 * _ZN18ConfirmationDialog21setRejectOnOutsideTapEb
#endif
    {.name = "_ZN20MainWindowController14sharedInstanceEv",                                  .out = nh_symoutptr(MainWindowController_sharedInstance), .desc = nullptr, .optional = true},             //libnickel 4.6 * _ZN20MainWindowController14sharedInstanceEv
    {.name = "_ZN20MainWindowController5toastERK7QStringS2_i",                               .out = nh_symoutptr(MainWindowController_toast), .desc = nullptr, .optional = true},                      //libnickel 4.6 * _ZN20MainWindowController5toastERK7QStringS2_i
    {.name = "_ZN18LightMenuSeparatorC2EP7QWidget",                                          .out = nh_symoutptr(LightMenuSeparator_LightMenuSeparator), .desc = nullptr, .optional = true},           //libnickel 4.6 * _ZN18LightMenuSeparatorC2EP7QWidget
    {.name = "_ZN17BoldMenuSeparatorC1EP7QWidget",                                           .out = nh_symoutptr(BoldMenuSeparator_BoldMenuSeparator), .desc = nullptr, .optional = true},             //libnickel 4.6 * _ZN17BoldMenuSeparatorC1EP7QWidget

    // bottom nav main menu button injection (15505+)
    {.name = "_ZN13MainNavButtonC1EP7QWidget",                       .out = nh_symoutptr(MainNavButton_MainNavButton),         .desc = "bottom nav main menu button injection (15505+)", .optional = true}, //libnickel 4.23.15505 * _ZN13MainNavButtonC1EP7QWidget
    {.name = "_ZN13MainNavButton9setPixmapERK7QString",              .out = nh_symoutptr(MainNavButton_setPixmap),             .desc = "bottom nav main menu button injection (15505+)", .optional = true}, //libnickel 4.23.15505 * _ZN13MainNavButton9setPixmapERK7QString
    {.name = "_ZN13MainNavButton15setActivePixmapERK7QString",       .out = nh_symoutptr(MainNavButton_setActivePixmap),       .desc = "bottom nav main menu button injection (15505+)", .optional = true}, //libnickel 4.23.15505 * _ZN13MainNavButton15setActivePixmapERK7QString
    {.name = "_ZN13MainNavButton7setTextERK7QString",                .out = nh_symoutptr(MainNavButton_setText),               .desc = "bottom nav main menu button injection (15505+)", .optional = true}, //libnickel 4.23.15505 * _ZN13MainNavButton7setTextERK7QString
    {.name = "_ZN13MainNavButton6tappedEv",                          .out = nh_symoutptr(MainNavButton_tapped),                .desc = "bottom nav main menu button injection (15505+)", .optional = true}, //libnickel 4.23.15505 * _ZN13MainNavButton6tappedEv
    {.name = "_ZN13MainNavButton13defaultColorsEv",                  .out = nh_symoutptr(MainNavButton_defaultColors),         .desc = "NickelMenu tab colors after a long press",       .optional = true}, //libnickel 6.0 * _ZN13MainNavButton13defaultColorsEv
    {.name = "_ZN15NickelTouchMenuC2EP7QWidget18DecorationPosition", .out = nh_symoutptr(NickelTouchMenu_NickelTouchMenu),     .desc = "bottom nav main menu button injection (15505+)", .optional = true}, //libnickel 4.23.15505 * _ZN15NickelTouchMenuC2EP7QWidget18DecorationPosition
    {.name = "_ZN12MenuTextItemC1EP7QWidgetbb",                      .out = nh_symoutptr(MenuTextItem_MenuTextItem),           .desc = "bottom nav main menu button injection (15505+)", .optional = true}, //libnickel 4.23.15505 * _ZN12MenuTextItemC1EP7QWidgetbb
    {.name = "_ZN12MenuTextItem7setTextERK7QString",                 .out = nh_symoutptr(MenuTextItem_setText),                .desc = "bottom nav main menu button injection (15505+)", .optional = true}, //libnickel 4.23.15505 * _ZN12MenuTextItem7setTextERK7QString
    {.name = "_ZN12MenuTextItem22registerForTapGesturesEv",          .out = nh_symoutptr(MenuTextItem_registerForTapGestures), .desc = "bottom nav main menu button injection (15505+)", .optional = true}, //libnickel 4.23.15505 * _ZN12MenuTextItem22registerForTapGesturesEv

    // selection menu injection (14622+)
    {.name = "_ZN17SelectionMenuView11addMenuItemEP12MenuTextItem", .out = nh_symoutptr(SelectionMenuView_addMenuItem),           .desc = "selection menu injection (14622+)",        .optional = true}, //libnickel 4.20.14622 * _ZN17SelectionMenuView11addMenuItemEP12MenuTextItem
    {.name = "_ZN23SelectionMenuController15lookupWikipediaEv",     .out = nh_symoutptr(SelectionMenuController_lookupWikipedia), .desc = "selection menu injection (14622+)",        .optional = true}, //libnickel 4.20.14622 * _ZN23SelectionMenuController15lookupWikipediaEv _ZN23SelectionMenuController15lookupWikipediaERK7QString
    {.name = "_ZN23SelectionMenuController9lookupWebEv",            .out = nh_symoutptr(SelectionMenuController_lookupWeb),       .desc = "selection menu injection (14622-18838)",   .optional = true}, //libnickel 4.20.14622 4.30.18838 _ZN23SelectionMenuController9lookupWebEv
    {.name = "_ZN23SelectionMenuController12lookupGoogleEv",        .out = nh_symoutptr(SelectionMenuController_lookupGoogle),    .desc = "selection menu injection (19086+, alt 1)", .optional = true}, //libnickel 4.31.19086 * _ZN23SelectionMenuController12lookupGoogleEv _ZN23SelectionMenuController12lookupGoogleERK7QString _ZN23SelectionMenuController9lookupWebEv
    {.name = "_ZN23SelectionMenuController11lookupBaiduEv",         .out = nh_symoutptr(SelectionMenuController_lookupBaidu),     .desc = "selection menu injection (19086+, alt 2)", .optional = true}, //libnickel 4.31.19086 * _ZN23SelectionMenuController11lookupBaiduEv _ZN23SelectionMenuController11lookupBaiduERK7QString

    // selection menu injection (parental controls enabled)
    {.name = "_ZN23SelectionMenuController14onSearchInBookEv",     .out = nh_symoutptr(SelectionMenuController_onSearchInBook), .desc = "selection menu injection (14601+, parental controls enabled)", .optional = true}, //libnickel 4.20.14601 * _ZN23SelectionMenuController14onSearchInBookEv

    // null
    {0},
};

static int nm_init();

NickelHook(
    .init  = &nm_init,
    .info  = &NickelMenu,
    .hook  = NickelMenuHook,
    .dlsym = NickelMenuDlsym,
)

// AbstractNickelMenuController_createAction_before wraps
// AbstractNickelMenuController::createAction to use the correct separator for
// the menu location and to match the behaviour of QMenu::insertAction instead
// of QMenu::addAction. It also adds the property nm_action=true to the action
// and separator.
QAction *AbstractNickelMenuController_createAction_before(QAction *before, nm_menu_location_t loc, bool last_in_group, void *_this, QMenu *menu, QWidget *widget, bool close, bool enabled, bool separator);

// nm_argtranform_t transforms an action's argument and returns a new malloc'd
// string. On error, it should return NULL and set nm_err.
typedef char *(*nm_argtransform_t)(void *data, const char *arg);

// nm_menu_item_do runs a nm_menu_item_t and must be called from the thread of a
// signal handler. argtransform and argtransform_data are optional.
static void nm_menu_item_do(nm_menu_item_t *it, nm_argtransform_t argtransform, void *argtransform_data,
                            QString *feedback = nullptr);

// _nm_menu_inject handles the QMenu::aboutToShow signal and injects menu items.
static void _nm_menu_inject(void *nmc, QMenu *menu, nm_menu_location_t loc, int at);

static void nm_show_dialog(QString const &title, QString const &body) {
    if (ConfirmationDialogFactory_showOKDialog)
        ConfirmationDialogFactory_showOKDialog(title, body);
    else
        NM_LOG("dialog unavailable: %s: %s", qPrintable(title), qPrintable(body));
}

static void nm_show_toast(const QString &text, int duration = 1500) {
    if (MainWindowController_sharedInstance && MainWindowController_toast) {
        if (auto *mwc = MainWindowController_sharedInstance()) {
            MainWindowController_toast(mwc, text, QStringLiteral(""), duration);
            return;
        }
    }
    NM_LOG("toast unavailable: %s", qPrintable(text));
}

#if NM_QT_MAJOR >= 6
NM_ACTION_(power_confirm) {
    const bool restart = !strcmp(arg, "reboot");
    NM_CHECK(nullptr, restart || !strcmp(arg, "shutdown"), "expected reboot or shutdown");
    NM_CHECK(nullptr, ConfirmationDialogFactory_getConfirmationDialog && ConfirmationDialog_setTitle
             && ConfirmationDialog_setText && ConfirmationDialog_setAcceptButtonText && ConfirmationDialog_setRejectButtonText
             && ConfirmationDialog_setRejectButtonVisible && ConfirmationDialog_setRejectOnOutsideTap,
             "native power confirmation is unavailable");

    static QPointer<QDialog> pending;
    if (pending)
        return nm_action_result_silent();

    auto *dialog = ConfirmationDialogFactory_getConfirmationDialog(nullptr);
    NM_CHECK(nullptr, dialog, "could not create native power confirmation");
    pending = dialog;

    const QString question = restart ? QObject::tr("Restart the Kobo?") : QObject::tr("Power off the Kobo?");
    ConfirmationDialog_setTitle(dialog, question);
    ConfirmationDialog_setText(dialog, QString());
    ConfirmationDialog_setAcceptButtonText(dialog, QObject::tr("Yes"));
    ConfirmationDialog_setRejectButtonText(dialog, QObject::tr("No"));
    ConfirmationDialog_setRejectButtonVisible(dialog, true);
    ConfirmationDialog_setRejectOnOutsideTap(dialog, true);
    dialog->setAttribute(Qt::WA_DeleteOnClose);
    dialog->setModal(true);
    QObject::connect(dialog, &QDialog::accepted, qApp, [restart, question] {
        nm_err_set(nullptr);
        auto *result = NM_ACTION(power)(restart ? "reboot" : "shutdown");
        if (const char *err = nm_err())
            nm_show_dialog(question, QString::fromUtf8(err));
        else if (result && result->type == NM_ACTION_RESULT_TYPE_TOAST)
            nm_show_toast(QString::fromUtf8(result->msg));
        nm_action_result_free(result);
    }, Qt::ConnectionType(Qt::QueuedConnection | Qt::SingleShotConnection));
    dialog->show();
    return nm_action_result_silent();
}

static const char *nm_ssh_control_path(const char *arg, bool &start) {
    start = !strncmp(arg, "start:/", 7);
    if (start)
        return arg + 6;
    if (!strncmp(arg, "stop:/", 6))
        return arg + 5;
    return nullptr;
}

static bool nm_ssh_control(const QString &path, const char *operation, int timeout, QByteArray &reply) {
    QProcess process;
    process.setProcessChannelMode(QProcess::MergedChannels);
    process.setWorkingDirectory(QStringLiteral("/"));
    process.start(QStringLiteral("/bin/sh"), {path, QString::fromLatin1(operation)}, QIODevice::ReadOnly);
    if (!process.waitForFinished(timeout) || process.exitStatus() != QProcess::NormalExit)
        return false;
    reply = process.readAllStandardOutput().trimmed().left(240);
    return process.exitCode() == 0;
}

NM_ACTION_(fern_ssh) {
    bool start;
    const char *path = nm_ssh_control_path(arg, start);
    NM_CHECK(nullptr, path, "expected start or stop followed by the control script path");

    QByteArray reply;
    if (!nm_ssh_control(QString::fromUtf8(path), start ? "start" : "stop", 9500, reply)) {
        const QString message = reply.isEmpty() ? QObject::tr("SSH did not answer.")
                                                : QString::fromUtf8(reply).simplified();
        nm_err_set("%s", qPrintable(message));
        return nullptr;
    }
    const QString message = start ? QObject::tr("SSH is on. Device info shows the address.")
                                  : QObject::tr("SSH is off.");
    return nm_action_result_toast("%s", qPrintable(message));
}
#endif

static int nm_init() {
    // Each menu and output feature checks its own dependencies before use.
    for (auto *symbol = NickelMenuDlsym; symbol->name; ++symbol) {
        auto *code = reinterpret_cast<void *>(reinterpret_cast<uintptr_t>(*symbol->out) & ~uintptr_t(1));
        if (*symbol->out && !nh_native_range(code, 2, PF_R | PF_X)) {
            NM_LOG("symbol outside executable memory: %s", symbol->name);
            *symbol->out = nullptr;
        }
    }
    #ifdef NM_UNINSTALL_CONFIGDIR
    NM_LOG("feature: NM_UNINSTALL_CONFIGDIR: true");
    #else
    NM_LOG("feature: NM_UNINSTALL_CONFIGDIR: false");
    #endif

    NM_LOG("updating config");

    int rev = nm_global_config_update();
    if (nm_err_peek())
        NM_LOG("... warning: error parsing config, will show a menu item with the error: %s", nm_err());

    size_t ntmp = SIZE_MAX;
    if (rev == -1) {
        NM_LOG("... info: no config file changes detected for initial config update (it should always return an error or update), stopping (this is a bug; err should have been returned instead)");
    } else if (!nm_global_config_items(&ntmp)) {
        NM_LOG("... warning: no menu items returned by nm_global_config_items, ignoring for now (this is a bug; it should always have a menu item whether the default, an error, or the actual config)");
    } else if (ntmp == SIZE_MAX) {
        NM_LOG("... warning: no size returned by nm_global_config_items, ignoring for now (this is a bug)");
    } else if (!ntmp) {
        NM_LOG("... warning: size returned by nm_global_config_items is 0, ignoring for now (this is a bug; it should always have a menu item whether the default, an error, or the actual config)");
    }

    return 0;
}

extern "C" __attribute__((visibility("default"))) MenuTextItem* _nm_menu_hook(void* _this, QMenu* menu, QString const& label, bool checkable, bool checked, QString const& thingy) {
    NM_LOG("AbstractNickelMenuController::createMenuTextItem(%p, `%s`, %d, %d, `%s`)", menu, qPrintable(label), checkable, checked, qPrintable(thingy));

    QString trmm = QCoreApplication::translate("StatusBarMenuController", "Settings");
    QString trrm = QCoreApplication::translate("DictionaryActionProxy", "Dictionary");
    QString trbm = QCoreApplication::translate("N3BrowserSettingsMenuController", "Keyboard");
    QString trlm = QCoreApplication::translate("LibraryViewMenuController", "Manage downloads");
    NM_LOG("Comparing against '%s', '%s', '%s', '%s'", qPrintable(trmm), qPrintable(trrm), qPrintable(trbm), qPrintable(trlm));

    nm_menu_location_t loc = {};
    if (label == trmm && !checkable) {
        NM_LOG("Intercepting main menu (label=Settings, checkable=false)...");
        loc = NM_MENU_LOCATION(main);
    } else if (label == trrm && !checkable) {
        NM_LOG("Intercepting reader menu (label=Dictionary, checkable=false)...");
        loc = NM_MENU_LOCATION(reader);
    } else if (label == trbm && !checkable) {
        NM_LOG("Intercepting browser menu (label=Keyboard, checkable=false)...");
        loc = NM_MENU_LOCATION(browser);
    } else if (label == trlm && !checkable) {
        NM_LOG("Intercepting library menu (label=Manage downloads, checkable=false)...");  // this is actually two menus: in "My Books", and in "My Articles"
        loc = NM_MENU_LOCATION(library);
    }

    if (loc && AbstractNickelMenuController_createAction)
        QObject::connect(menu, &QMenu::aboutToShow, std::bind(_nm_menu_inject, _this, menu, loc, menu->actions().count()));

    return AbstractNickelMenuController_createMenuTextItem(_this, menu, label, checkable, checked, thingy);
}

QString nm_menu_pixmap(const char *custom, const char *custom_temp_out, const char *fallback) {
    if (!custom || !custom_temp_out)
        return QString(fallback);

    QImage a;
    if (!a.load(QString(custom))) {
        NM_LOG("nm_menu_pixmap: error loading '%s', falling back to '%s': %s", custom, fallback, QFile::exists(custom) ? "failed to load image" : "image does not exist");
        return QString(fallback);
    }

    // The stock tab buttons come without a fallback to size against, which
    // left their custom icons unapplied. Every tab icon has the size of the
    // More icon, so size against that when no fallback is given.
    const char *reference = fallback ? fallback : ":/images/home/main_nav_more.png";
    QPixmap b;
    if (!b.load(QString(reference))) {
        NM_LOG("nm_menu_pixmap: error loading default pixmap '%s': %s", reference, QFile::exists(reference) ? "failed to load image" : "image does not exist");
        return QString(fallback);
    }

    QImage c = a.scaled(b.size(), Qt::KeepAspectRatio, Qt::SmoothTransformation);
    NM_LOG("nm_menu_pixmap: resized '%s' to match '%s' (%dx%d): %dx%d", custom, reference, b.size().width(), b.size().height(), c.size().width(), c.size().height());

    if (!c.save(QString(custom_temp_out), "PNG")) {
        NM_LOG("nm_menu_pixmap: error saving resized pixmap to '%s'", custom_temp_out);
        return QString(fallback);
    }

    return QString(custom_temp_out);
}

static const char *nm_main_menu_config(int index, const char *option) {
    char buf[strlen("menu_main_15505_9_icon_active") + 1];
    if (snprintf(buf, sizeof(buf), "menu_main_15505_%d_%s", index, option) >= static_cast<ssize_t>(sizeof(buf))) {
        NM_LOG("Failed to create main menu config key for index %d, option %s", index, option);
        return nullptr;
    }
    return nm_global_config_experimental(buf);
}

static void main_nav_button_configure(MainNavButton *btn, const char *label, const char *icon, const char *icon_fallback, const char *icon_active, const char *icon_active_fallback) {
    if (label && MainNavButton_setText) {
        MainNavButton_setText(btn, label);
    }

    if ((icon || icon_fallback) && MainNavButton_setPixmap) {
        QString pixmap = nm_menu_pixmap(
            icon,
            "/tmp/nm_menu.png",
            icon_fallback
        );
        if (!pixmap.isEmpty()) {
            MainNavButton_setPixmap(btn, pixmap);
        }
    }

    if ((icon_active || icon_active_fallback) && MainNavButton_setActivePixmap) {
        QString pixmap = nm_menu_pixmap(
            icon_active,
            "/tmp/nm_menu.png",
            icon_active_fallback
        );
        if (!pixmap.isEmpty()) {
            MainNavButton_setActivePixmap(btn, pixmap);
        }
    }

    if (icon || icon_fallback || icon_active || icon_active_fallback) {
        QFile::remove("/tmp/nm_menu.png");
    }
}

// Fern: hold time that turns a press on the NickelMenu tab into a long press.
#define NM_TAB_LONG_PRESS_MS 600

// Fern: after a tap on the NickelMenu tab runs the tap item, further taps are
// ignored for this long, so tapping again while the item is still starting
// (Bluetooth and Wi-Fi coming up) does not run its whole chain a second time.
#define NM_TAB_TAP_ITEM_GUARD_MS 10000

// Fern: when the tap item last ran from the NickelMenu tab; invalid until then.
// It is file-static rather than part of NMTabGesture so the guard survives
// Nickel rebuilding MainNavView, which creates a new tab and a new gesture.
static QElapsedTimer nm_tab_tap_item_last_run;

// Fern: NMTabGesture holds the tap and long-press state of the NickelMenu tab
// while experimental:menu_main_15505_tap_item is set.
//
// It watches raw presses, moves and releases through an application-wide event
// filter. It only observes events and never consumes them, so Nickel's own tap
// handling for the button is unchanged. A press is matched by its global
// position against the tab's rectangle, not by its receiver, because Qt may
// deliver the press to the top-level window or an ancestor of the tab rather
// than to the tab itself; the tab must also be the widget drawn at that point,
// so a press on something covering it (the on-screen keyboard, an overlay)
// does not count. Qt delivers one physical press several times (to the window,
// then to widgets, as a touch and as a synthesized mouse press); every delivery
// after the first only restarts the timer.
//
// Holding the tab for NM_TAB_LONG_PRESS_MS calls on_long (which opens the usual
// popup) and sets `fired`, so the tapped() signal Nickel may emit when the
// finger lifts is ignored instead of also running the tap item. The next press
// on the tab clears `fired`. The timer stops when the finger lifts, when the
// finger that started the hold slides off the tab, and when the tap handler
// acts (see cancel).
//
// When the popup closes because of a press outside it, Qt replays that press
// to the widget under the finger, which may be the tab. That press neither
// starts the timer nor runs the tap item (see menu_hiding).
//
// Nickel draws the tab reversed (dark background, light icon and label) from
// the moment its TapGesture starts, and only restores it when that gesture
// finishes or is canceled. The popup opened by a long press takes the rest of
// the touch, so the tab's gesture never ends and the tab would stay dark until
// it is pressed again, even after another tab is selected. The tab's colors are
// therefore restored when the popup opens, again when the finger that held the
// tab lifts, and when the popup closes (see restore_colors).
class NMTabGesture : public QObject {
public:
    bool fired = false;

    NMTabGesture(QObject *parent, QWidget *btn) : QObject(parent), btn(btn) {
        timer.setSingleShot(true);
        timer.setInterval(NM_TAB_LONG_PRESS_MS);
        QObject::connect(&timer, &QTimer::timeout, this, [this] {
            if (!this->btn || !this->btn->isVisible()) {
                NM_LOG("NickelMenu tab is gone or hidden, not opening menu after hold");
                return;
            }
            NM_LOG("NickelMenu tab held for %d ms, opening menu", NM_TAB_LONG_PRESS_MS);
            this->fired = true;
            this->restore_on_release = true;
            this->restore_colors("long press");
            if (this->on_long)
                this->on_long();
        });
        qApp->installEventFilter(this);
    }

    void set_on_long(std::function<void()> fn) {
        on_long = fn;
    }

    // cancel stops the long-press timer for the rest of the current press. The
    // tap handler calls it when it acts, which covers Nickel emitting tapped()
    // on finger-down: the later deliveries of that same press must not restart
    // the timer and open the popup on top of what the tap just did.
    void cancel() {
        timer.stop();
        cancelled = true;
    }

    // menu_hiding is connected to the popup's aboutToHide. If a finger is down
    // when the popup hides, the press closed it, and Qt may replay that press
    // to the tab. The rest of that press, until its release, is then not a
    // press on the tab, and the tapped() it may cause (on press or on release)
    // is ignored once. A later press clears the latter, so the next normal tap
    // works. Without tap_item, nothing changes.
    //
    // It also restores the tab's colors, which a long press may have left
    // reversed (a no-op when they are not).
    void menu_hiding() {
        restore_colors("menu closed");
        if (pointer_down && nm_global_config_experimental("menu_main_15505_tap_item")) {
            closing_press = true;
            ignore_tap = true;
        }
    }

    // restore_colors puts the tab's normal colors back through Nickel's own
    // MainNavButton::defaultColors, which is what the tab's gesture calls when
    // it ends. It does nothing if the colors are not reversed, so calling it
    // more than once is harmless. Without the symbol, the tab may stay dark
    // until it is pressed again; that is logged once.
    void restore_colors(const char *why) {
        if (!btn)
            return;
        if (!MainNavButton_defaultColors) {
            if (!warned_no_default_colors) {
                NM_LOG("MainNavButton::defaultColors not found, cannot restore the NickelMenu tab colors (%s)", why);
                warned_no_default_colors = true;
            }
            return;
        }
        NM_LOG("restoring the NickelMenu tab colors (%s)", why);
        MainNavButton_defaultColors(btn);
    }

    // take_ignored_tap returns true, once, if tapped() came from the press
    // that closed the popup.
    bool take_ignored_tap() {
        if (!ignore_tap)
            return false;
        ignore_tap = false;
        return true;
    }

    // tap_item_guarded returns true if the tap item ran less than
    // NM_TAB_TAP_ITEM_GUARD_MS ago.
    static bool tap_item_guarded() {
        return nm_tab_tap_item_last_run.isValid() && nm_tab_tap_item_last_run.elapsed() < NM_TAB_TAP_ITEM_GUARD_MS;
    }

    static qint64 tap_item_elapsed() {
        return nm_tab_tap_item_last_run.elapsed();
    }

    // tap_item_ran (re)starts the guard window.
    static void tap_item_ran() {
        nm_tab_tap_item_last_run.start();
    }

    // touched returns true if any press, anywhere, was seen since this
    // gesture (and so the tab) was created.
    bool touched() const {
        return any_press;
    }

    // tab_uncovered returns true if the tab is visible and is the widget drawn
    // at its own center in its window (see hits).
    bool tab_uncovered() const {
        return btn && btn->isVisible() && hits(btn->mapToGlobal(btn->rect().center()));
    }

    void reopen_after_ssh(const QString &feedback) {
        // Rebuild after the tap finishes and the native popup gives up its grab.
        QTimer::singleShot(0, this, [this, feedback] {
            if (!tab_uncovered() || QApplication::activePopupWidget() || QApplication::activeModalWidget())
                return;
            const auto *active = QApplication::activeWindow();
            if (active && active != btn->window())
                return;
            on_long();
            if (!feedback.isEmpty()) nm_show_toast(feedback, 3000);
        });
    }

protected:
    bool eventFilter(QObject *obj, QEvent *ev) override {
        switch (ev->type()) {
        case QEvent::MouseButtonPress:
        case QEvent::TouchBegin:
            pointer_down = true;
            any_press = true;
            if (closing_press)
                break; // the press that closed the popup, replayed by Qt
            ignore_tap = false; // a new press: the closing tap is over
            // A press inside an open popup (ours or any other), or the press
            // that dismisses it, is not a press on the tab.
            if (!QApplication::activePopupWidget() && in_tab_window(obj) && press_on_tab(ev)) {
                if (!down) { // first delivery of a new physical press
                    down = true;
                    cancelled = false;
                    fired = false;
                    have_touch_id = false;
                }
                if (ev->type() == QEvent::TouchBegin && !have_touch_id) {
                    touch_id = first_point_id(static_cast<QTouchEvent*>(ev));
                    have_touch_id = true;
                }
                if (!cancelled && nm_global_config_experimental("menu_main_15505_tap_item"))
                    timer.start(); // a duplicate delivery only restarts it
            }
            break;
        case QEvent::MouseMove: {
            // Only a drag counts: synthetic enter and leave moves carry no
            // button. A synthesized mouse move follows the first touch point.
            QMouseEvent *me = static_cast<QMouseEvent*>(ev);
            if (timer.isActive() && me->buttons() != Qt::NoButton && !contains(mouse_global(me))) {
                NM_LOG("press slid off the NickelMenu tab, not a long press");
                cancel();
            }
            break;
        }
        case QEvent::TouchUpdate:
            // Only the touch point that started the hold can end it.
            if (timer.isActive() && have_touch_id)
                hold_point_update(static_cast<QTouchEvent*>(ev));
            break;
        case QEvent::MouseButtonRelease:
        case QEvent::TouchEnd:
        case QEvent::TouchCancel:
            timer.stop(); // released before the threshold: an ordinary tap
            down = false;
            pointer_down = false;
            closing_press = false;
            // The release of a long press goes to the popup, never to the
            // tab's gesture, so restore the tab here too, in case Nickel
            // reversed it after the popup opened. Once per release: Qt
            // delivers it several times.
            if (restore_on_release) {
                restore_on_release = false;
                restore_colors("long press released");
            }
            break;
        default:
            break;
        }
        return QObject::eventFilter(obj, ev);
    }

private:
    // in_tab_window returns true if obj is the top-level QWindow that shows the
    // tab, or any widget in that window (the tab, a child, an ancestor, or
    // whichever widget Qt picked as the receiver). Presses delivered to another
    // top-level window, such as a dialog covering the tab, do not count.
    bool in_tab_window(QObject *obj) const {
        if (!btn)
            return false;
        QWidget *top = btn->window();
        if (obj->isWidgetType())
            return static_cast<QWidget*>(obj)->window() == top;
        if (obj->isWindowType())
            return obj == top->windowHandle();
        return false;
    }

    // press_on_tab returns true if the tab is visible and every point of the
    // mouse or touch press lands on it (see hits).
    bool press_on_tab(QEvent *ev) const {
        if (!btn || !btn->isVisible())
            return false;
        switch (ev->type()) {
        case QEvent::MouseButtonPress:
            return hits(mouse_global(static_cast<QMouseEvent*>(ev)));
        case QEvent::TouchBegin: {
#if QT_VERSION >= QT_VERSION_CHECK(6, 0, 0)
            const auto &points = static_cast<QTouchEvent*>(ev)->points();
            for (const auto &point : points)
                if (!hits(point.globalPosition().toPoint()))
                    return false;
#else
            const auto &points = static_cast<QTouchEvent*>(ev)->touchPoints();
            for (const auto &point : points)
                if (!hits(point.screenPos().toPoint()))
                    return false;
#endif
            return !points.isEmpty();
        }
        default:
            return false;
        }
    }

    // hits returns true if the global point lies inside the tab and nothing in
    // the tab's window covers the tab there. childAt gives the widget Qt picks
    // at that point, which is normally the tab or one of its children.
    //
    // An ancestor of the tab is accepted too. childAt skips every widget that
    // has WA_TransparentForMouseEvents set, so if Nickel marks the tab that way
    // it returns the widget the tab sits in instead, and the tab would never
    // match. An ancestor lies under the tab, not over it, so accepting it does
    // not let a covered tab through: something drawn on top, such as the
    // on-screen keyboard or an overlay, is returned instead, and it is neither
    // the tab, a child of it nor an ancestor of it.
    bool hits(const QPoint &global) const {
        if (!contains(global))
            return false;
        QWidget *top = btn->window();
        QWidget *w = top->childAt(top->mapFromGlobal(global));
        return w && (w == btn || btn->isAncestorOf(w) || w->isAncestorOf(btn));
    }

    bool contains(const QPoint &global) const {
        return btn && btn->rect().contains(btn->mapFromGlobal(global));
    }

    // hold_point_update handles a touch update while the timer runs. The hold
    // point sliding off the tab cancels the long press and lifting it stops
    // the timer; other touch points are ignored.
    void hold_point_update(QTouchEvent *te) {
#if QT_VERSION >= QT_VERSION_CHECK(6, 0, 0)
        for (const auto &point : te->points()) {
            if (point.id() != touch_id)
                continue;
            if (point.state() == QEventPoint::Released)
                timer.stop();
            else if (!contains(point.globalPosition().toPoint())) {
                NM_LOG("press slid off the NickelMenu tab, not a long press");
                cancel();
            }
            return;
        }
#else
        for (const auto &point : te->touchPoints()) {
            if (point.id() != touch_id)
                continue;
            if (point.state() == Qt::TouchPointReleased)
                timer.stop();
            else if (!contains(point.screenPos().toPoint())) {
                NM_LOG("press slid off the NickelMenu tab, not a long press");
                cancel();
            }
            return;
        }
#endif
    }

    static QPoint mouse_global(QMouseEvent *me) {
#if QT_VERSION >= QT_VERSION_CHECK(6, 0, 0)
        return me->globalPosition().toPoint();
#else
        return me->globalPos();
#endif
    }

    // first_point_id returns the id of the first point of a touch press that
    // press_on_tab accepted, so it has at least one point.
    static int first_point_id(QTouchEvent *te) {
#if QT_VERSION >= QT_VERSION_CHECK(6, 0, 0)
        return te->points().constFirst().id();
#else
        return te->touchPoints().constFirst().id();
#endif
    }

    QPointer<QWidget> btn;
    std::function<void()> on_long;
    QTimer timer;
    bool down = false;          // a press on the tab was seen and no release since
    bool cancelled = false;     // the long-press timer must stay stopped for this press
    bool have_touch_id = false; // touch_id holds the point that started this press
    int touch_id = 0;           // id of the touch point that started the hold
    bool pointer_down = false;  // any press seen, anywhere, and no release since
    bool any_press = false;     // any press seen, anywhere, since the gesture was created
    bool closing_press = false; // the current press closed the popup; ignore it until its release
    bool ignore_tap = false;    // ignore one tapped() from the press that closed the popup
    bool restore_on_release = false;       // a long press opened the popup; restore the tab's colors on release
    bool warned_no_default_colors = false; // the missing defaultColors symbol was logged
};

// Fern: nm_tab_tap_item_find returns the main menu item whose label is exactly
// tap_item in the current config, or NULL.
static nm_menu_item_t *nm_tab_tap_item_find(const char *tap_item) {
    size_t items_n;
    nm_menu_item_t **items = nm_global_config_items(&items_n);
    for (size_t i = 0; items && i < items_n; i++) {
        nm_menu_item_t *it = items[i];
        if (it->loc == NM_MENU_LOCATION(main) && !strcmp(it->lbl, tap_item))
            return it;
    }
    return NULL;
}

// Fern: how long after Nickel builds the tab the open-once launch waits, so
// Home has settled and any boot-time dialog has had time to appear.
#define NM_TAB_OPEN_ONCE_DELAY_MS 8000

// Fern: the once-per-process latch of experimental:menu_main_15505_open_once.
// File-static, like the tap guard, so a rebuilt Home bar never checks again.
static nm_open_once_state_t nm_tab_open_once_state;

// Fern: experimental:menu_main_15505_open_once:<path> opens Fern once by
// itself after a restart that Fern asked for. Fern writes the flag file just
// before it restarts the Kobo. The first time Nickel builds the tab in a
// process, the flag is taken away and deleted before anything else (see
// openonce.h), so it is consumed even if the launch fails and never fires
// twice. If it was fresh, the tab's tap item runs once, after
// NM_TAB_OPEN_ONCE_DELAY_MS, through the same nm_menu_item_do a tap uses,
// unless at that moment the tab is gone, hidden or covered, a popup, a modal
// dialog or another window is up (USB connection, low battery, setup), the
// screen was touched since the tab was built, or the tap item already ran.
// Every decision is logged with an "open_once:" prefix. Without the option
// nothing is read and nothing changes.
static void nm_tab_open_once(QObject *context, QWidget *tab, NMTabGesture *gesture) {
    const char *path = nm_global_config_experimental("menu_main_15505_open_once");
    if (!path)
        return;

    nm_open_once_info_t info;
    nm_open_once_result_t r = nm_open_once_consume(&nm_tab_open_once_state, path, time(NULL), &info);
    if (info.step)
        NM_LOG("open_once: %s of the flag '%s' failed: %s", info.step, path, strerror(info.err));
    switch (r) {
    case NM_OPEN_ONCE_DONE:
        NM_LOG("open_once: already checked in this Nickel process, not checking '%s' again", path);
        return;
    case NM_OPEN_ONCE_BAD_PATH:
        NM_LOG("open_once: '%s' is not an absolute file path, ignoring the option", path);
        return;
    case NM_OPEN_ONCE_ABSENT:
        NM_LOG("open_once: no flag at '%s'", path);
        return;
    case NM_OPEN_ONCE_FRESH:
        break;
    case NM_OPEN_ONCE_STALE:
        NM_LOG("open_once: flag '%s' deleted, %lld s old (limit %d s, %d s ahead), not opening", path, info.age_s, NM_OPEN_ONCE_MAX_AGE_S, NM_OPEN_ONCE_FUTURE_S);
        return;
    default:
        NM_LOG("open_once: flag '%s': %s, not opening", path, nm_open_once_result_str(r));
        return;
    }

    NM_LOG("open_once: flag '%s' deleted, %lld s old, running the tap item in %d ms", path, info.age_s, NM_TAB_OPEN_ONCE_DELAY_MS);
    QPointer<QWidget> btn(tab);
    // The timer belongs to context, the tab's shim, which also owns gesture:
    // if Nickel destroys the bar first, the timer goes with it.
    QTimer::singleShot(NM_TAB_OPEN_ONCE_DELAY_MS, context, [btn, gesture] {
        if (!btn || !btn->isVisible()) {
            NM_LOG("open_once: the NickelMenu tab is gone or hidden, not opening");
            return;
        }
        if (QWidget *w = QApplication::activePopupWidget()) {
            NM_LOG("open_once: a popup is open (%s), not opening", w->metaObject()->className());
            return;
        }
        if (QWidget *w = QApplication::activeModalWidget()) {
            NM_LOG("open_once: a modal dialog is open (%s), not opening", w->metaObject()->className());
            return;
        }
        QWidget *active = QApplication::activeWindow();
        if (active && active != btn->window()) {
            NM_LOG("open_once: another window is active (%s), not opening", active->metaObject()->className());
            return;
        }
        if (!gesture->tab_uncovered()) {
            NM_LOG("open_once: something covers the NickelMenu tab, not opening");
            return;
        }
        if (gesture->touched()) {
            NM_LOG("open_once: the screen was touched since the tab was built, not opening");
            return;
        }
        if (gesture->tap_item_guarded()) {
            NM_LOG("open_once: the tap item ran %lld ms ago, not running it again", static_cast<long long>(gesture->tap_item_elapsed()));
            return;
        }

        nm_global_config_update();
        const char *tap_item = nm_global_config_experimental("menu_main_15505_tap_item");
        nm_menu_item_t *it = tap_item ? nm_tab_tap_item_find(tap_item) : NULL;
        if (!it) {
            NM_LOG("open_once: tap item '%s' is not a main menu item, not opening", tap_item ? tap_item : "(not set)");
            return;
        }

        NM_LOG("open_once: running item '%s'...", it->lbl);
        gesture->cancel();
        gesture->tap_item_ran(); // a tap during the run is ignored, as after a tap
        nm_menu_item_do(it, NULL, NULL);
        gesture->tap_item_ran();
        NM_LOG("open_once: done");
    });
}

extern "C" __attribute__((visibility("default"))) void _nm_menu_hook2(MainNavView *_this, QWidget *parent) {
    NM_LOG("MainNavView::MainNavView(%p, %p)", _this, parent);
    MainNavView_MainNavView(_this, parent);

    if (!MainNavButton_MainNavButton || !MainNavButton_setText || !MainNavButton_tapped || !NickelTouchMenu_NickelTouchMenu || !MenuTextItem_MenuTextItem || !MenuTextItem_setText || !MenuTextItem_registerForTapGestures) {
        NM_LOG("Could not find required MainNavButton symbols, cannot add tab button for NickelMenu main menu.");
        return;
    }

#if QT_VERSION >= QT_VERSION_CHECK(6, 0, 0)
    if (!nh_native_type("MainNavButton").isValid() || !nh_native_type("NickelTouchMenu").isValid()
            || !nh_native_type("MenuTextItem").isValid()) {
        NM_LOG("native menu type unavailable, cannot add NickelMenu tab");
        return;
    }

#endif

    QHBoxLayout *bl = _this->findChild<QHBoxLayout*>();
    if (!bl) {
        NM_LOG("Could not find QHBoxLayout(should contain MainNavButtons and be contained in the QVBoxLayout of MainNavView) in MainNavView, cannot add tab button for NickelMenu main menu.");
        return;
    }

    NM_LOG("Default main menu has %d buttons", bl->count());
    for (int i = 0; i < bl->count(); ++i) {
        QWidget *widget = bl->itemAt(i)->widget();
        if (!widget || !widget->inherits("MainNavButton")) continue;
        NM_LOG("Main menu button %d = %s", i, widget->objectName().toUtf8().constData());

        MainNavButton *btn = widget;
        if (!btn) {
            NM_LOG("qobject_cast<MainNavButton*> failed on button %d", i);
            continue;
        }

        const char *label = nm_main_menu_config(i, "label");
        const char *icon = nm_main_menu_config(i, "icon");
        const char *icon_active = nm_main_menu_config(i, "icon_active");

        const char *enabled = nm_main_menu_config(i, "enabled");
        main_nav_button_configure(btn, label, icon, nullptr, icon_active, nullptr);
        if (enabled) {
            if (strcmp("0", enabled) == 0) {
                NM_LOG("Main menu button %d disabled", i);
                widget->hide();
            } else if (strcmp("1", enabled) == 0) {
                NM_LOG("Main menu button %d explicitly enabled", i);
                widget->show();
            }
        }
    }

    const char *enabled = nm_global_config_experimental("menu_main_15505_enabled");
    if (enabled && strcmp("0", enabled) == 0) {
        NM_LOG("Main menu NickelMenu button disabled");
        return;
    }

    // Fern: experimental:menu_main_15505_position:<p> places the tab at 1-based
    // position <p> among the stock MainNavButtons: it goes in front of the
    // <p>th stock MainNavButton (visible or hidden) instead of after the last
    // item. <p> is first, second or a number (1 is the same as first). The
    // index is looked up rather than assumed, because the layout may contain
    // spacers or stretch items. If the layout has fewer than <p> stock
    // MainNavButtons, the tab goes last. The per-index options above were
    // applied before this point, so <n> in menu_main_15505_<n>_* still counts
    // the stock layout items, without the NickelMenu tab. last, no option or
    // an unknown value keep the stock placement. The option is read once,
    // when Nickel builds the bar.
    int insert_at = -1; // -1: append, as stock does
    int want = 0;       // requested 1-based position, 0: last
    const char *position = nm_global_config_experimental("menu_main_15505_position");
    if (position) {
        char *end = nullptr;
        long n = 0;
        if (strcmp(position, "first") == 0)
            want = 1;
        else if (strcmp(position, "second") == 0)
            want = 2;
        else if (strcmp(position, "last") == 0)
            want = 0;
        else if ((n = strtol(position, &end, 10)) >= 1 && n <= 99 && end != position && *end == '\0')
            want = static_cast<int>(n);
        else
            NM_LOG("unknown menu_main_15505_position '%s', adding the NickelMenu button last", position);
    }
    if (want > 0) {
        int seen = 0;
        for (int i = 0; i < bl->count(); ++i) {
            QWidget *widget = bl->itemAt(i)->widget();
            if (widget && widget->inherits("MainNavButton") && ++seen == want) {
                insert_at = i;
                break;
            }
        }
        if (insert_at < 0)
            NM_LOG("menu_main_15505_position is %s but the layout has only %d MainNavButton(s), adding the NickelMenu button last", position, seen);
    }
    const bool not_last = insert_at >= 0;

    NM_LOG("Adding main menu button in tab bar for firmware 4.23.15505+.");
    MainNavButton *btn = reinterpret_cast<MainNavButton*>(nm_native_storage("MainNavButton", 256));
    if (!btn) {
        NM_LOG("Failed to allocate memory for MainNavButton, cannot add tab button for NickelMenu main menu.");
        return;
    }

    MainNavButton_MainNavButton(btn, parent);
    main_nav_button_configure(btn,
        nm_global_config_experimental("menu_main_15505_label") ?: "NickelMenu",
        nm_global_config_experimental("menu_main_15505_icon"),
        ":/images/home/main_nav_more.png",
        nm_global_config_experimental("menu_main_15505_icon_active"),
        ":/images/home/main_nav_more_active.png"
    );
    btn->setObjectName("nmButton");

    QPushButton *sh = new QPushButton(_this); // HACK: we use a QPushButton as an adaptor so we can connect an old-style signal with the new-style connect without needing a custom QObject
    if (!QWidget::connect(btn, SIGNAL(tapped()), sh, SIGNAL(pressed()))) {
        NM_LOG("Failed to connect SIGNAL(tapped()) on TouchLabel to SIGNAL(pressed()) on the QPushButton shim, cannot add tab button for NickelMenu main menu.");
        return;
    }
    sh->setVisible(false);

    // On Kobo Home, the Fern tab uses experimental:menu_main_15505_tap_item:<label>.
    // A tap runs the main menu item with that exact label through the same
    // nm_menu_item_do call the popup uses (so chain_success/chain_failure/
    // chain_always behave identically). A long press opens the popup instead.
    // Without the option, or if no main item has that label, a tap opens the
    // popup as before, so the menu always stays reachable.
    NMTabGesture *gesture = new NMTabGesture(sh, btn);

    // Fern: the popup is now a named function so both a normal tap (default) and
    // a long press (when menu_main_15505_tap_item is set) can open it.
    std::function<void()> show_menu = [btn, gesture, not_last] {
        if (!NickelTouchMenu_NickelTouchMenu || !MenuTextItem_MenuTextItem || !MenuTextItem_setText || !MenuTextItem_registerForTapGestures) {
            NM_LOG("could not find required NickelTouchMenu and MenuTextItem symbols for generating menu");
            nm_show_dialog(QLatin1String("NickelMenu"), QLatin1String("Could not find required NickelTouchMenu and MenuTextItem symbols for generating menu (this is a bug)."));
            return;
        }

        NM_LOG("checking for config updates");
        int rev = nm_global_config_update();
        NM_LOG("revision = %d", rev);

        NM_LOG("building menu");

        size_t items_n;
        nm_menu_item_t **items = nm_global_config_items(&items_n);

        if (!items) {
            NM_LOG("failed to get menu items");
            nm_show_dialog(QLatin1String("NickelMenu"), QLatin1String("Failed to get menu items (this might be a bug)."));
            return;
        }

        NickelTouchMenu *menu = reinterpret_cast<NickelTouchMenu*>(nm_native_storage("NickelTouchMenu", 512));
        if (!menu) {
            NM_LOG("failed to allocate memory for menu");
            nm_show_dialog(QLatin1String("NickelMenu"), QLatin1String("Failed to allocate memory for menu."));
            return;
        }

        NickelTouchMenu_NickelTouchMenu(menu, nullptr, 3);

#if NM_QT_MAJOR >= 6
        QHash<QString, QByteArray> ssh_states;
#endif
        for (size_t i = 0; i < items_n; i++) {
            nm_menu_item_t *it = items[i];
            if (it->loc != NM_MENU_LOCATION(main))
                continue;

            NM_LOG("adding item '%s'...", it->lbl);

            // based on _ZN23SelectionMenuController18createMenuTextItemEP7QWidgetRK7QString
            // (also see _ZN28AbstractNickelMenuController18createMenuTextItemEP5QMenuRK7QStringbbS4_, which seems to do the gestures itself instead of calling registerForTapGestures)

            MenuTextItem *mti = reinterpret_cast<MenuTextItem*>(nm_native_storage("MenuTextItem", 256));
            if (!mti) {
                NM_LOG("failed to allocate memory for config item");
                menu->deleteLater();
                nm_show_dialog(QLatin1String("NickelMenu"), QLatin1String("Failed to allocate memory for menu item."));
                return;
            }

            QString label = QString::fromUtf8(it->lbl);
            bool ssh = false;
#if NM_QT_MAJOR >= 6
            ssh = it->action && it->action->act == NM_ACTION(fern_ssh);
            if (ssh) {
                bool start;
                if (const char *path = nm_ssh_control_path(it->action->arg, start)) {
                    const QString script = QString::fromUtf8(path);
                    auto state = ssh_states.find(script);
                    if (state == ssh_states.end()) {
                        QByteArray reply;
                        if (!nm_ssh_control(script, "ownership", 1000, reply)) reply.clear();
                        state = ssh_states.insert(script, reply);
                    }
                    if (start && state.value() == "owned")
                        label += QObject::tr(" · On");
                    else if (!start && state.value() == "off")
                        label += QObject::tr(" · Off");
                }
            }
#endif
            MenuTextItem_MenuTextItem(mti, menu, false, true);
            MenuTextItem_setText(mti, label);
            MenuTextItem_registerForTapGestures(mti); // this only makes the MenuTextItem::tapped signal connect so it highlights on tap, doesn't apply to the QAction::triggered below (which needs another GestureReceiver somewhere)

            // based on _ZN22AbstractMenuController12createActionEP5QMenuP7QWidgetbbb

            QWidgetAction *ac = new QWidgetAction(menu);
            ac->setDefaultWidget(mti);
            ac->setEnabled(true);

            menu->addAction(ac);

            QWidget::connect(ac, &QAction::triggered, menu, &QMenu::hide);

            if (i != items_n-1)
                menu->addSeparator();

            // shim so we don't need to deal with GestureReceiver directly like _ZN28AbstractNickelMenuController18createMenuTextItemEP5QMenuRK7QStringbbS4_ does
            // (similar to _ZN23SelectionMenuController11addMenuItemEP17SelectionMenuViewP12MenuTextItemPKc)

            if (!QWidget::connect(mti, SIGNAL(tapped(bool)), ac, SIGNAL(triggered()))) {
                NM_LOG("could not handle touch events for menu item (connection of SIGNAL(tapped(bool)) on MenuTextItem to SIGNAL(triggered()) on QWidgetAction failed)");
                menu->deleteLater();
                nm_show_dialog(QLatin1String("NickelMenu"), QLatin1String("Could not attach touch event handlers to menu item (this is a bug)."));
                return;
            }

            // event handler

            QObject::connect(ac, &QAction::triggered, gesture, [it, gesture, ssh](bool) {
                NM_LOG("item '%s' pressed...", it->lbl);
                QString feedback;
                nm_menu_item_do(it, NULL, NULL, ssh ? &feedback : nullptr);
                if (ssh) gesture->reopen_after_ssh(feedback);
                NM_LOG("done");
            });
        }

        NM_LOG("showing menu");

        QWidget::connect(menu, &QMenu::aboutToHide, menu, &QWidget::deleteLater);
        QObject::connect(menu, &QMenu::aboutToHide, gesture, [gesture] { gesture->menu_hiding(); });

        menu->ensurePolished();
        // Stock anchors the popup at the tab's right edge, which only works for
        // the last tab: Qt pushes the popup back on screen, so it ends at the
        // right edge above the tab. Any other tab would get a popup that
        // starts where the tab ends, so it anchors at the tab's own left edge
        // instead (x 0 in the tab's coordinates, which mapToGlobal uses,
        // wherever the tab sits in the bar), at the same height. Qt still
        // pushes a popup that would overflow the right edge back on screen.
        QPoint anchor = btn->geometry().topRight() - QPoint(0, menu->sizeHint().height());
        if (not_last)
            anchor.setX(0);
        menu->popup(btn->mapToGlobal(anchor));
    };
    gesture->set_on_long(show_menu);

    QWidget::connect(sh, &QPushButton::pressed, [show_menu, gesture] {
        if (gesture->take_ignored_tap()) {
            NM_LOG("ignoring the tap that closed the NickelMenu popup");
            return;
        }
        if (gesture->fired) {
            gesture->fired = false;
            NM_LOG("ignoring the tap that ended a long press on the NickelMenu tab");
            return;
        }

        // Reload before reading the option, so a tap_item line added or removed
        // since the last reload applies to this tap. Without the option this
        // changes nothing: show_menu reloads the config itself and finds it
        // current.
        nm_global_config_update();

        if (const char *tap_item = nm_global_config_experimental("menu_main_15505_tap_item")) {
            if (nm_menu_item_t *it = nm_tab_tap_item_find(tap_item)) {
                // The long-press timer is left alone here, so holding the tab
                // still opens the popup during the guard window.
                if (gesture->tap_item_guarded()) {
                    NM_LOG("ignoring tap on the NickelMenu tab: item '%s' ran %lld ms ago (guard is %d ms)", it->lbl, static_cast<long long>(gesture->tap_item_elapsed()), NM_TAB_TAP_ITEM_GUARD_MS);
                    return;
                }

                NM_LOG("NickelMenu tab tapped, running item '%s' directly...", it->lbl);
                gesture->cancel();
                gesture->tap_item_ran(); // before running it, in case it processes events
                nm_menu_item_do(it, NULL, NULL);
                gesture->tap_item_ran(); // the guard window counts from the end of the run
                NM_LOG("done");
                return;
            }
            NM_LOG("tap item '%s' is not a main menu item, opening menu instead", tap_item);
        }

        gesture->cancel();
        show_menu();
    });

    if (not_last) {
        bl->insertWidget(insert_at, btn, 1);
        if (want == 1)
            NM_LOG("Added button first, at layout index %d.", insert_at);
        else
            NM_LOG("Added button at position %d, at layout index %d.", want, insert_at);
    } else {
        bl->addWidget(btn, 1);
        NM_LOG("Added button last, at layout index %d.", bl->count() - 1);
    }
    _this->ensurePolished();

    nm_tab_open_once(sh, btn, gesture);
}

// _nm_menu_hook4_item gets/sets the current menu item. It must only be called
// by one thread at a time. The item will be cleared after it has been used.
nm_menu_item_t *_nm_menu_hook4_item(nm_menu_item_t *it) {
    static nm_menu_item_t *its = NULL;
    if (it)
        return (its = it);
    if (!its)
        return NULL;
    nm_menu_item_t *tmp = its;
    its = NULL;
    return tmp;
}

typedef struct {
    QString const& selection;
} nm_selmenu_argtransform_data_t;
char *_nm_selmenu_argtransform(void *data, const char *arg);
static void nm_selection_inject(SelectionMenuController *, SelectionMenuView *, nm_menu_location_t);
static SelectionMenuController *searchMenuController;

extern "C" __attribute__((visibility("default"))) void _nm_selection_search(SelectionMenuController *_this, bool full) {
    {
        QScopedValueRollback<SelectionMenuController *> guard(searchMenuController);
        searchMenuController = _this;
        SelectionMenuController_setupSearchOptions(_this, full);
    }
    // Firmware 6 adds web search rows directly, bypassing the controller hook.
    if (!SelectionMenuController_lookupWikipedia && SelectionMenuController_menuView)
        nm_selection_inject(_this, SelectionMenuController_menuView(_this), NM_MENU_LOCATION(selection_search));
}

extern "C" __attribute__((visibility("default"))) void _nm_menu_hook3(SelectionMenuController *_this, SelectionMenuView* smv, MenuTextItem* mti, const char *slot) {
    NM_LOG("hook3: %p %p %p %s", _this, smv, mti, slot);
    SelectionMenuController_addMenuItem(_this, smv, mti, slot);

    // this is important for another reason other than positioning: it only displays if Volume::canSearch()
    nm_menu_location_t loc;
    if (!strcmp(slot, "1showSearchOptions()")) //libnickel 4.20.14622 * _ZN23SelectionMenuController17showSearchOptionsEv
        loc = NM_MENU_LOCATION(selection);
    else if (!strcmp(slot, "1onSearchInBook()") && searchMenuController != _this) //libnickel 4.20.14601 * _ZN23SelectionMenuController14onSearchInBookEv
        loc = NM_MENU_LOCATION(selection); // this one is shown instead if parental controls are enabled
    else if (!strcmp(slot, "2lookupWeb()")) //libnickel 4.20.14622 4.30.18838 _ZN23SelectionMenuController9lookupWebEv
        loc = NM_MENU_LOCATION(selection_search);
    else if (!strcmp(slot, "2lookupGoogle()")) //libnickel 4.31.19086 * _ZN23SelectionMenuController12lookupGoogleEv _ZN23SelectionMenuController12lookupGoogleERK7QString _ZN23SelectionMenuController9lookupWebEv
        loc = NM_MENU_LOCATION(selection_search);
    else if (!strcmp(slot, "2lookupBaidu()")) //libnickel 4.31.19086 * _ZN23SelectionMenuController11lookupBaiduEv _ZN23SelectionMenuController11lookupBaiduERK7QString
        loc = NM_MENU_LOCATION(selection_search);
    else
        return;

    nm_selection_inject(_this, smv, loc);
}

static void nm_selection_inject(SelectionMenuController *_this, SelectionMenuView *smv, nm_menu_location_t loc) {
    const bool modern = !SelectionMenuController_lookupWikipedia;
    if (!smv || !SelectionMenuView_addMenuItem || !MenuTextItem_MenuTextItem || !MenuTextItem_setText || !MenuTextItem_registerForTapGestures
            || (modern ? (!PageImageReader_selectedText || !SelectionMenuController_close || !SelectionMenuController_clearSelection)
                       : !WebSearchMixinBase_doWikipediaSearch)) {
        NM_LOG("selection menu dependencies unavailable");
        return;
    }

    NM_LOG("checking for config updates");
    int rev = nm_global_config_update();
    NM_LOG("revision = %d", rev);

    NM_LOG("adding items");

    size_t items_n;
    nm_menu_item_t **items = nm_global_config_items(&items_n);

    if (!items) {
        NM_LOG("failed to get menu items");
        nm_show_dialog(QLatin1String("NickelMenu"), QLatin1String("Failed to get menu items (this might be a bug)."));
        return;
    }

    for (size_t i = 0; i < items_n; i++) {
        nm_menu_item_t *it = items[i];
        if (it->loc != loc)
            continue;

        NM_LOG("adding item '%s'...", it->lbl);

        // based on _ZN23SelectionMenuController18createMenuTextItemEP7QWidgetRK7QString

        MenuTextItem *mti = reinterpret_cast<MenuTextItem*>(nm_native_storage("MenuTextItem", 256));
        if (!mti) {
            NM_LOG("failed to allocate memory for config item");
            return;
        }

        MenuTextItem_MenuTextItem(mti, smv, false, true);
        MenuTextItem_setText(mti, QString::fromUtf8(it->lbl));
        MenuTextItem_registerForTapGestures(mti);

        // based on _ZN23SelectionMenuController18setupSearchOptionsEb and _ZN23SelectionMenuController11addMenuItemEP17SelectionMenuViewP12MenuTextItemPKc, plus some custom stuff for better compatibility

        QPushButton *sh = new QPushButton(smv); // HACK: we use a QPushButton as an adaptor so we can connect an old-style signal with the new-style connect without needing a custom QObject
        if (!QWidget::connect(mti, SIGNAL(tapped(bool)), sh, SIGNAL(pressed()))) {
            NM_LOG("Failed to connect SIGNAL(tapped(bool)) on MenuTextItem to SIGNAL(pressed()) on the QPushButton shim, cannot add custom selection menu item.");
            return;
        }
        sh->setVisible(false);

        QObject::connect(sh, &QPushButton::pressed, [_this, it]() {
            NM_LOG("item '%s' pressed...", it->lbl);
            if (!SelectionMenuController_lookupWikipedia) {
                // Firmware 6 keeps the live selection in the reader, while the
                // current Bookmark can still have empty text. Use the same
                // accessor as its native search menu, without private offsets.
                QWidget *reader = nullptr;
                for (auto *widget : QApplication::allWidgets()) {
                    if (!widget->isVisible() || !widget->inherits("PageImageReader")) continue;
                    if (reader) {
                        nm_show_dialog(QStringLiteral("NickelMenu"), QStringLiteral("More than one active reader."));
                        return;
                    }
                    reader = widget;
                }
                if (!reader || !PageImageReader_selectedText) {
                    nm_show_dialog(QStringLiteral("NickelMenu"), QStringLiteral("Selected text is unavailable."));
                    return;
                }
                const QString selection = PageImageReader_selectedText(reader);
                SelectionMenuController_close(_this);
                SelectionMenuController_clearSelection(_this);
                nm_selmenu_argtransform_data_t data{selection};
                nm_menu_item_do(it, _nm_selmenu_argtransform, &data);
                return;
            }
            _nm_menu_hook4_item(it); // this is safe since it is a pointer captured by value
            NM_LOG("triggering lookupWikipedia() slot");
            SelectionMenuController_lookupWikipedia(_this);
        });

        SelectionMenuView_addMenuItem(smv, mti);
    }
}

char *_nm_selmenu_argtransform(void *data, const char *arg) {
    nm_selmenu_argtransform_data_t *d = (nm_selmenu_argtransform_data_t*)(data);

    QString src = QString::fromUtf8(arg), res;
    QRegularExpression re = QRegularExpression("\\{([1])\\|([aAfnsSuwx]*)\\|([\"$%]*)\\}");

    for (QString x = src; x.length() > 0;) {
        QRegularExpressionMatch m = re.match(x);

        if (!m.hasMatch()) {
            res += x;
            x = x.mid(x.length());
            continue;
        }

        QString tmp;

        for (int k = 0; k < m.capturedLength(1); k++) {
            switch (m.captured(1).at(k).toLatin1()) {
            case '1': tmp = d->selection; break;
            }
        }

        for (int k = 0; k < m.capturedLength(2); k++) {
            switch (m.captured(2).at(k).toLatin1()) {
            case 'a': tmp = tmp.toLower(); break;
            case 'A': tmp = tmp.toUpper(); break;
            case 'f': tmp = tmp.split(QRegularExpression("\\s")).first(); break;
            case 'n': tmp = tmp.remove(QRegularExpression("[^0-9a-zA-Z]")); break;
            case 's': tmp = tmp.trimmed(); break;
            case 'S': tmp = tmp.simplified(); break;
            case 'x': if (tmp.length() == 0) { nm_err_set("argtransform: empty substitution result for %s", qPrintable(m.captured(0))); return NULL; }; break;
            case 'w': tmp = tmp.remove(QRegularExpression("\\s")); break;
            case 'u': tmp = tmp.replace(QRegularExpression("\\s"), "_"); break;
            }
        }

        for (int k = 0; k < m.capturedLength(3); k++) {
            switch (m.captured(3).at(k).toLatin1()) {
            case '"':
                // Escape existing backslashes before adding escapes for other characters.
                tmp = tmp
                    .replace("\\", "\\\\")
                    .replace("\"", "\\\"")
                    .replace("\n", "\\n")
                    .replace("\b", "\\b")
                    .replace("\t", "\\t")
                    .replace("\f", "\\f")
                    .replace("\r", "\\r");
                // JSON also requires escapes for the remaining control characters.
                for (int c = 0; c < 0x20; ++c)
                    tmp.replace(QChar(c), QStringLiteral("\\u%1").arg(c, 4, 16, QLatin1Char('0')));
                break;
            case '$':
                tmp = tmp.replace("'", "'\"'\"'");
                break;
            case '%':
                tmp = QUrl::toPercentEncoding(tmp);
                break;
            }
        }

        res += x.left(m.capturedStart());
        res += tmp;
        x = x.mid(m.capturedEnd());
    }

    char *x = strdup(res.toUtf8().data());
    if (!x)
        nm_err_set("argtransform: could not allocate memory: %m");
    return x;
}

extern "C" __attribute__((visibility("default"))) void _nm_menu_hook4(WebSearchMixinBase *_this, QString const& selection, QString const& locale) {
    NM_LOG("hook4: %p %s %s", _this, qPrintable(selection), qPrintable(locale));

    nm_menu_item_t *it = _nm_menu_hook4_item(NULL);
    if (!it) {
        NM_LOG("No current menu item, continuing with default wikipedia search.");
        WebSearchMixinBase_doWikipediaSearch(_this, selection, locale);
        return;
    }

    NM_LOG("continuing execution of item %p (%s)", it, it->lbl);
    nm_selmenu_argtransform_data_t data = (nm_selmenu_argtransform_data_t){
        .selection = selection,
    };
    nm_menu_item_do(it, _nm_selmenu_argtransform, (void*)(&data)); // this is safe since data will not be used after this returns
    NM_LOG("done");
}

void _nm_menu_inject(void *nmc, QMenu *menu, nm_menu_location_t loc, int at) {
    NM_LOG("inject %d @ %d", loc, at);
    if (!AbstractNickelMenuController_createMenuTextItem || !AbstractNickelMenuController_createAction)
        return;

    int rev_o = menu->property("nm_config_rev").toInt();

    NM_LOG("checking for config updates (current revision: %d)", rev_o);
    int rev_n = nm_global_config_update(); // if there was an error it will be returned as a menu item anyways (and updated will be true)
    NM_LOG("new revision = %d%s", rev_n, rev_n == rev_o ? "" : " (changed)");

    NM_LOG("checking for existing items added by nm");

    for (auto action : menu->actions()) {
        if (action->property("nm_action") == true) {
            if (rev_o == rev_n)
                return; // already added items, menu is up to date
            menu->removeAction(action);
            delete action;
        }
    }

    NM_LOG("getting insertion point");

    auto actions = menu->actions();
    auto before = at < actions.count()
        ? actions.at(at)
        : nullptr;

    if (before == nullptr)
        NM_LOG("it seems the original item to add new ones before was never actually added to the menu (number of items when the action was created is %d, current is %d), appending to end instead", at, actions.count());

    NM_LOG("injecting new items");

    size_t items_n;
    nm_menu_item_t **items = nm_global_config_items(&items_n);

    if (!items) {
        NM_LOG("items is NULL (either the config hasn't been parsed yet or there was a memory allocation error), not adding");
        return;
    }

    // if it segfaults in createMenuTextItem, it's likely because
    // AbstractNickelMenuController is invalid, which shouldn't happen while the
    // menu which we added the signal from still can be shown... (but
    // theoretically, it's possible)

    for (size_t i = 0; i < items_n; i++) {
        nm_menu_item_t *it = items[i];
        if (it->loc != loc)
            continue;

        NM_LOG("adding item '%s'...", it->lbl);

        MenuTextItem* item = AbstractNickelMenuController_createMenuTextItem(nmc, menu, QString::fromUtf8(it->lbl), false, false, "");
        if (!item) continue;
        QAction* action = AbstractNickelMenuController_createAction_before(before, loc, i == items_n-1, nmc, menu, item, true, true, true);

        if (!action) { item->deleteLater(); continue; }
        QObject::connect(action, &QAction::triggered, [it](bool){
            NM_LOG("item '%s' pressed...", it->lbl);
            nm_menu_item_do(it, NULL, NULL);
            NM_LOG("done");
        }); // note: we're capturing by value, i.e. the pointer to the global variable, rather then the stack variable, so this is safe
    }

    NM_LOG("updating config revision property");
    menu->setProperty("nm_config_rev", rev_n);
}

// Map the Home view's top-left corner onto the native portrait panel, as
// KOReader's framebuffer rotation does. Qt Landscape starts at the top right.
static int nm_fern_home_rotation() {
    const auto *screen = QGuiApplication::primaryScreen();
    if (screen) {
        switch (screen->orientation()) {
        case Qt::PortraitOrientation:          return 0;
        case Qt::LandscapeOrientation:         return 3;
        case Qt::InvertedPortraitOrientation:  return 2;
        case Qt::InvertedLandscapeOrientation: return 1;
        default: break;
        }
    }
    return -1;
}

void nm_menu_item_do(nm_menu_item_t *it, nm_argtransform_t argtransform, void *argtransform_data, QString *feedback) {
    // Snapshot Home before any action in this invocation can change it or wait.
    const int home_rotation = it->loc == NM_MENU_LOCATION(main) ? nm_fern_home_rotation() : -1;
    static const char rotation_prefix[] = "quiet:export FERN_HOME_ROTATION=@fern_home_rotation@; ";
    const char *err = NULL;
    bool success = true;
    int skip = 0;

    for (nm_menu_action_t *cur = it->action; cur; cur = cur->next) {
        NM_LOG("action %p with argument %s : ", cur->act, cur->arg);
        NM_LOG("...success=%d ; on_success=%d on_failure=%d skip=%d", success, cur->on_success, cur->on_failure, skip);

        if (skip != 0) {
            NM_LOG("...skipping action due to skip flag (remaining=%d)", skip);
            if (skip > 0)
                skip--;
            continue;
        } else if (!((success && cur->on_success) || (!success && cur->on_failure))) {
            NM_LOG("...skipping action due to condition flags");
            continue;
        }

        nm_action_result_t *res = NULL;
        if (!argtransform && cur->act == NM_ACTION(cmd_spawn)
                && !strncmp(cur->arg, rotation_prefix, sizeof(rotation_prefix) - 1)) {
            if (home_rotation < 0) {
                // An unknown rotation never blocks the launch: the placeholder
                // stays, the command unsets it and Fern opens in its own rotation.
                NM_LOG("...Kobo Home rotation unknown, opening Fern in its own rotation");
                res = cur->act(cur->arg);
            } else {
                const QByteArray arg = "quiet:export FERN_HOME_ROTATION=" + QByteArray::number(home_rotation)
                    + "; " + (cur->arg + sizeof(rotation_prefix) - 1);
                res = cur->act(arg.constData());
            }
        } else if (!argtransform) {
            res = cur->act(cur->arg);
        } else {
            NM_LOG("...applying argtransform");
            char *arg = (*argtransform)(argtransform_data, cur->arg);
            if (arg) {
                NM_LOG("...applied argtransform: %s", arg);
                res = cur->act(arg);
                free(arg);
            }
        }
        err = nm_err();

        if (err == NULL && res && res->type == NM_ACTION_RESULT_TYPE_SKIP) {
            NM_LOG("...not updating success flag (value=%d) for skip result", success);
        } else if (!(success = err == NULL)) {
            NM_LOG("...error: '%s'", err);
            continue;
        } else if (!res) {
            NM_LOG("...warning: you should have returned a result with type silent, not null, upon success");
            continue;
        }

        NM_LOG("...result: type=%d msg='%s', handling...", res->type, res->msg);

        switch (res->type) {
        case NM_ACTION_RESULT_TYPE_SILENT:
            break;
        case NM_ACTION_RESULT_TYPE_MSG:
            nm_show_dialog(QString::fromUtf8(it->lbl), QString::fromUtf8(res->msg));
            break;
        case NM_ACTION_RESULT_TYPE_TOAST:
            // Hide only the redundant success notice from Fern's first launch action.
            // The action has run and its result already determined the chain's next step.
            if (!feedback && cur == it->action && cur->act == NM_ACTION(nickel_bluetooth)
                    && it->loc == NM_MENU_LOCATION(main) && !strcmp(it->lbl, "▤ Fern")
                    && !strcmp(cur->arg, "enable") && res->msg
                    && !strcmp(res->msg, "Bluetooth is already enabled."))
                break;
            if (feedback)
                *feedback = QString::fromUtf8(res->msg);
            else
                nm_show_toast(QString::fromUtf8(res->msg));
            break;
        case NM_ACTION_RESULT_TYPE_SKIP:
            skip = res->skip;
            break;
        }

        if (skip == -1)
            NM_LOG("...skipping remaining actions");
        else if (skip != 0)
            NM_LOG("...skipping next %d actions", skip);

        nm_action_result_free(res);
    }

    if (err) {
        NM_LOG("last action returned error %s", err);
        if (feedback)
            *feedback = QString::fromUtf8(err);
        else
            nm_show_dialog(QString::fromUtf8(it->lbl), QString::fromUtf8(err));
    }
}

QAction *AbstractNickelMenuController_createAction_before(QAction *before, nm_menu_location_t loc, bool last_in_group, void *_this, QMenu *menu, QWidget *widget, bool close, bool enabled, bool separator) {
    int n = menu->actions().count();
    QAction* action = AbstractNickelMenuController_createAction(_this, menu, widget, /*close*/false, enabled, /*separator*/false);

    if (!action) return nullptr;
    action->setProperty("nm_action", true);

    if (!menu->actions().contains(action)) {
        NM_LOG("could not find added action at end of menu (note: old count is %d, new is %d), not moving it to the right spot or adding separator", n, menu->actions().count());
        return action;
    }

    if (before != nullptr) {
        menu->removeAction(action);
        menu->insertAction(before, action);
    }

    if (close) {
        // we can't use the signal which createAction can create, as it gets lost when moving the item
        QWidget::connect(action, &QAction::triggered, [=](bool){ menu->hide(); });
    }

    if (separator) {
        // if it's the main menu, we generally want to use a custom separator
        QAction *sep;
        if (loc == NM_MENU_LOCATION(main) && LightMenuSeparator_LightMenuSeparator && BoldMenuSeparator_BoldMenuSeparator) {
            sep = reinterpret_cast<QAction*>(nm_native_storage(last_in_group ? "BoldMenuSeparator" : "LightMenuSeparator", 32));
            if (!sep) return action;
            (last_in_group
                ? BoldMenuSeparator_BoldMenuSeparator
                : LightMenuSeparator_LightMenuSeparator
            )(sep, reinterpret_cast<QWidget*>(_this));
            menu->insertAction(before, sep);
        } else {
            sep = menu->insertSeparator(before);
        }
        sep->setProperty("nm_action", true);
    }

    return action;
}
