#include "companion.hpp"
#include "stride_lab.hpp"
#include "sweep.hpp"
#include <cstdio>
double companionRnd(double a,double b){return (a+b)*.5;}
unsigned companionRng(){return 1;}
struct Stub:Host {
    double clock=100;
    double uptime()override{return clock;}
    double unixNow()override{return 1700000000;}
    Pt cursor()override{return {-9999,-9999};}
    int buttons()override{return 0;}
    std::vector<ScreenInfo> screens()override{return {{"0","test",{0,0,1920,1080},{0,0,1920,1040},1}};}
    std::vector<ActivityWindow> windows()override{return {};}
    std::optional<int> frontPid()override{return {};}
    bool frontIsSystem()override{return true;}
    bool classifyGame(const ActivityWindow&)override{return false;}
    bool onBattery()override{return false;}
    void place(Rect)override{}
    void setVisible(bool)override{}
    void setPassThrough(bool)override{}
    void requestRedraw()override{}
    void syncChrome()override{}
    void showHint(const std::string&,const std::string&,double,bool,double)override{}
    bool showDialogue(const std::string&,bool,bool)override{return true;}
    void announcePass(bool)override{}
    std::string configDir()override{return "";}
    bool secretRead(const std::string&,std::string&)override{return false;}
    bool secretWrite(const std::string&,const std::string&)override{return false;}
    bool secretDelete(const std::string&,std::string&)override{return false;}
    void httpGetNote(const std::string&,const std::string&,const std::string&,const std::string&,
                     std::function<void(bool,ZZZNote,std::string)>)override{throw std::runtime_error("network");}
};
int main(int argc,char** argv) try {
    if(argc!=4) throw std::runtime_error("trace pack width first-phase");
    Companion p; Stub h; StrideLab lab;
    p.host=&h;
    p.platform=Safety::Platform::Windows;
    if(!p.loadPack(argv[1],"macos/Extras")) throw std::runtime_error(p.packError);
    lab.feet.measure(p.pack);
    if(!lab.feet.valid) throw std::runtime_error("unsupported pack");
    p.seenIntro=true;
    p.start(h.clock);
    p.nextLifeAt=p.nextVisitAt=1e12;
    p.approachCursor=p.avoidFullscreen=p.seekSill=false;
    int width=std::stoi(argv[2]);
    for(int at=std::stoi(argv[3]);at<18;at++) for(int mode=0;mode<4;mode++) for(bool left:{true,false}) {
        lab.mode=StrideLab::Mode(mode);
        const double start=h.clock;
        const double dt=mode>=2?1./60:1./30;
        sweepLeg(p,lab,h.clock,width,left,at,0,[dt]{return dt;},[&](int x){return std::make_pair(x,1000*(h.clock-start));});
    }
    return 0;
} catch(const std::exception& e){fprintf(stderr,"%s\n",e.what());return 1;}
