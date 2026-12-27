// The function that runs a NickelMenu item, nm_menu_item_do, cut from forks/NickelMenu/src/nickelmenu.cc into
// part.inc by tests/radio/nickelmenu-fork.py, with stand-ins for its actions, notices and the screen.
// "notices" prints one line per case; "rotation" prints what the launch action was given for each rotation.
#include <cassert>
#include <cstring>
#include <cstdlib>
#include <string>
#include <vector>
#include <iostream>
#include "nickelmenu.h"
#define NM_LOG(...) ((void)0)
struct QString : std::string {
    static QString fromUtf8(const char *s){ QString r; r.assign(s); return r; }
};
struct QByteArray : std::string {
    QByteArray(const std::string &s):std::string(s){}
    static QByteArray number(int n){return std::to_string(n);}
    const char *constData()const{return c_str();}
};
namespace Qt { enum ScreenOrientation { PrimaryOrientation, PortraitOrientation, LandscapeOrientation,
    InvertedPortraitOrientation, InvertedLandscapeOrientation }; }
struct QScreen { Qt::ScreenOrientation now; Qt::ScreenOrientation orientation() const { return now; } };
static QScreen *screen_now = nullptr;
struct QGuiApplication { static QScreen *primaryScreen() { return screen_now; } };
typedef char *(*nm_argtransform_t)(void *,const char *);
static const char *errstr=nullptr;
static const char *nm_err(){return errstr;}
[[maybe_unused]] static void nm_err_set(const char *s){errstr=s;}
static void nm_show_dialog(QString,QString s){std::cout<<"dialog="<<s<<"|";}
static void nm_show_toast(QString s){std::cout<<"notice="<<s<<"|";}
static int allocated=0;
static nm_action_result_t *reply(nm_action_result_type_t kind,const char *s,int skip=0){
    ++allocated;return new nm_action_result_t{kind,strdup(s),skip};
}
extern "C" void nm_action_result_free(nm_action_result_t *r){--allocated;free(r->msg);delete r;}
static int outcome;
static bool keep_off, spawn_error;
NM_ACTION_(nickel_bluetooth){
    std::cout<<"bluetooth="<<arg<<"|";
    errstr=nullptr;
    if(outcome==2){errstr="service unavailable";return nullptr;}
    return reply(NM_ACTION_RESULT_TYPE_TOAST,outcome==0?"Bluetooth is already enabled.":
        outcome==1?"Bluetooth change requested.":"Bluetooth is already disabled.");
}
NM_ACTION_(cmd_spawn){
    std::cout<<"spawn="<<arg<<"|";
    errstr=spawn_error?"launch failed":nullptr;
    return errstr?nullptr:reply(NM_ACTION_RESULT_TYPE_SILENT,"");
}
static nm_action_result_t *simulate(const char *arg){
    std::cout<<"action="<<arg<<"|";errstr=nullptr;
    if(!strcmp(arg,"keep-off")&&!keep_off){errstr="use Wi-Fi";return nullptr;}
    if(!strcmp(arg,"skip"))return reply(NM_ACTION_RESULT_TYPE_SKIP,"",2);
    if(!strcmp(arg,"Opening Fern…")||!strcmp(arg,"Bluetooth is already enabled."))return reply(NM_ACTION_RESULT_TYPE_TOAST,arg);
    return reply(NM_ACTION_RESULT_TYPE_SILENT,"");
}

#include "part.inc"

static void notices(){
    for(int mode=0;mode<7;++mode)for(outcome=0;outcome<4;++outcome)for(int flags=0;flags<(mode==6?1:4);++flags){
        keep_off=flags&1;spawn_error=flags&2;
        char enable[]="enable", other[]="disable", label[]="▤ Fern", alt[]="Other";
        char pref[]="keep-off", skip[]="skip", wireless[]="enable Wi-Fi", join[]="join", start[]="start", opening[]="Opening Fern…";
        char duplicate[]="Bluetooth is already enabled.";
        nm_menu_action_t last{opening,true,false,simulate,nullptr};
        nm_menu_action_t launch{start,true,true,NM_ACTION(cmd_spawn),&last};
        nm_menu_action_t connect{join,true,true,simulate,&launch},power{wireless,true,true,simulate,&connect};
        nm_menu_action_t skip_wifi{skip,true,false,simulate,&power},choice{pref,true,true,simulate,&skip_wifi};
        // Stop at the first action in mode 6 so later notices cannot overwrite its feedback.
        nm_menu_action_t first{mode==4?other:enable,true,true,NM_ACTION(nickel_bluetooth),mode==6?nullptr:&choice};
        nm_menu_action_t earlier{duplicate,true,true,simulate,&first};
        nm_menu_item_t item{mode==2?NM_MENU_LOCATION(reader):NM_MENU_LOCATION(main),mode==1?alt:label,mode==5?&earlier:&first};
        QString feedback;
        nm_menu_item_do(&item,nullptr,nullptr,(mode==3||mode==6)?&feedback:nullptr);
        assert(allocated==0);
        std::cout<<"feedback="<<feedback<<"\n";
    }
}

static void rotation(){
    outcome=0;
    char label[]="▤ Fern", launch[]="quiet:export FERN_HOME_ROTATION=@fern_home_rotation@; start \"$FERN_HOME_ROTATION\"";
    char other[]="quiet:start @fern_home_rotation@", opening[]="Opening Fern…";
    QScreen screen{Qt::PrimaryOrientation};
    for(int now=-1;now<=4;++now)for(char *command:{launch,other}){ // -1: no screen, 0: one Fern does not know
        screen.now=static_cast<Qt::ScreenOrientation>(now);
        screen_now=now<0?nullptr:&screen;
        nm_menu_action_t last{opening,true,false,simulate,nullptr};
        nm_menu_action_t first{command,true,true,NM_ACTION(cmd_spawn),&last};
        nm_menu_item_t item{NM_MENU_LOCATION(main),label,&first};
        nm_menu_item_do(&item,nullptr,nullptr,nullptr);
        assert(allocated==0);
        std::cout<<"\n";
    }
}

int main(int, char **arg){
    if(!strcmp(arg[1],"notices"))notices();else rotation();
}
