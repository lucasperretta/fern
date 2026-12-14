"""Exercise the actual Fern launch dispatcher with simulated actions and notices."""
from pathlib import Path
from tempfile import TemporaryDirectory
from subprocess import run


here = Path(__file__).resolve().parent
src = here.parent / "forks/NickelMenu/src"
preamble = r'''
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
typedef char *(*nm_argtransform_t)(void *,const char *);
static int nm_fern_home_rotation(){return -1;}
static const char *errstr=nullptr;
static const char *nm_err(){return errstr;}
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
'''
main = r'''
int main(){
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
'''
def exercise(path):
    text = path.read_text()
    begin = text.index("\nvoid nm_menu_item_do(")
    stop = text.index("\n}", begin) + 2
    prog = path.with_suffix(".test")
    run(["c++","-std=c++17","-Wall","-Wextra","-Werror","-DNM_QT_MAJOR=6","-I",str(src),"-x","c++","-","-o",str(prog)],
        input=preamble+text[begin:stop]+main,text=True,check=True)
    return run([str(prog)],text=True,check=True,capture_output=True).stdout.splitlines()

if __name__=="__main__":
    with TemporaryDirectory() as scratch:
        tmp=Path(scratch)
        trial = tmp / "dispatch.cc"
        trial.write_bytes((src / "nickelmenu.cc").read_bytes())
        cases = exercise(trial)
        assert len(cases) == 100
        notice = "notice=Bluetooth is already enabled.|"
        for i, line in enumerate(cases):
            mode, outcome = i // 16, (i % 16) // 4 if i < 96 else i - 96
            assert line.count("bluetooth=") == 1, line
            assert line.count("spawn=") == int(mode != 6), line
            if mode == 6:
                assert line.endswith("feedback=" + [
                    "Bluetooth is already enabled.", "Bluetooth change requested.",
                    "service unavailable", "Bluetooth is already disabled.",
                ][outcome]), line
                continue
            if mode == 3:
                assert "notice=" not in line and "dialog=" not in line, line
                continue
            # A matching message from an earlier action must stay visible.
            expected = int(mode == 5) + int(mode != 0 and outcome == 0)
            assert line.count(notice) == expected, line
            if outcome == 1:
                assert "notice=Bluetooth change requested." in line, line
            if outcome == 3:
                assert "notice=Bluetooth is already disabled." in line, line
            assert ("dialog=launch failed" in line) == bool(i & 2), line
        print("PASS Fern launch actions, notices and feedback")
