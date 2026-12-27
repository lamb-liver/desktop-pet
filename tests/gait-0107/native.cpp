// Headless control trace. The only test doubles are the host and random source.
#include "companion.hpp"
#include <chrono>
#include <cstdio>
#include <stdexcept>
#include <psapi.h>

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
    bool battery=false;
    bool onBattery()override{return battery;}
    void place(Rect)override{}
    void setVisible(bool)override{}
    void setPassThrough(bool)override{}
    int redraws=0;
    void requestRedraw()override{++redraws;}
    void syncChrome()override{}
    void showHint(const std::string&,const std::string&,double,bool,double)override{}
    bool showDialogue(const std::string&,bool,bool)override{return false;}
    void announcePass(bool)override{}
    std::string configDir()override{return "";}
    bool secretRead(const std::string&,std::string&)override{return false;}
    bool secretWrite(const std::string&,const std::string&)override{return false;}
    bool secretDelete(const std::string&,std::string&)override{return false;}
    void httpGetNote(const std::string&,const std::string&,const std::string&,const std::string&,
                     std::function<void(bool,ZZZNote,std::string)>)override{throw std::runtime_error("network");}
};

using Clock = std::chrono::steady_clock;

static void require(bool ok,const char* message) {
    if (!ok) throw std::runtime_error(message);
}

static double cpuMs() {
    FILETIME creation,exit,kernel,user;
    require(GetProcessTimes(GetCurrentProcess(),&creation,&exit,&kernel,&user),"GetProcessTimes");
    auto ms=[](FILETIME t){return (t.dwHighDateTime*4294967296.0+t.dwLowDateTime)*1e-4;};
    return ms(kernel)+ms(user);
}

static void run(Companion& p,Stub& h,int width,bool left,bool battery,int hz,int target=-1) {
    const auto area=p.screen.visible;
    const double sign=left?-1.:1.;
    const double origin=area.midX()-width*.5;
    const double begin=h.clock;
    h.battery=battery;
    p.onBatteryPower=h.onBattery();
    p.widthPt=width;
    p.cancelPendingTurn();
    p.rest(begin);
    p.facingLeft=left;
    p.position={origin,p.floorOrigin(area),p.panelW(),p.panelH()};
    p.previousTime=begin;
    require(p.lowPower()==battery && p.canAutonomous()!=battery,"unexpected power mode");
    require(p.planWalk(origin+sign*4.2*p.strideSpeed(),area,begin),"outbound plan");
    const double backGoal=origin-sign*1.8*p.strideSpeed();
    bool requested=false,returning=false;
    int legs[2]={0,0};
    double firstIdle=-1, plannedEnd=0, farthest=0;
    double requestTime=0, requestX=0, brakeTime=-1, reverseTime=-1, atRequest=0;
    for (int tick=0;tick<=hz*25;++tick) {
        const char* action=tick?"tick":"begin";
        h.clock=begin+double(tick)/hz;
        int before=h.redraws;
        auto start=Clock::now();
        if (tick) p.tick();
        auto end=Clock::now();
        const auto us=std::chrono::duration<double,std::micro>(end-start).count();
        if (!requested && p.state==PetState::Walk && p.walkElapsed>=1.2-1e-8 &&
            (target<0 || p.shownIndex==target)) {
            requestTime=h.clock;
            requestX=p.position.x;
            // Include the request instant before planWalk snaps to a braking pose.
            farthest=sign*(requestX-origin);
            require(p.planWalk(backGoal,area,h.clock),"reversal rejected");
            atRequest=sign*(p.position.x-requestX);
            requested=true;
            action="request";
        }
        if (requested && brakeTime<0 && p.state==PetState::StopWalk) brakeTime=h.clock;
        if (requested && !returning && p.state==PetState::Idle) {
            if (firstIdle<0) firstIdle=h.clock;
            if (battery && h.clock-firstIdle>=.22) {
                // Battery saver cancels deferred autonomous travel. Exercise the
                // return as a separate explicitly directed walk, never as autonomy.
                require(!p.deferredWalk,"battery retained autonomous turn");
                p.facingLeft=!left;
                require(p.planWalk(backGoal,area,h.clock),"battery return rejected");
                action="manual_return";
            }
        }
        if (!returning && requested && p.state==PetState::StartWalk && p.facingLeft!=left) {
            require(firstIdle>=0 && p.walkGoal.has_value(),"turn missed idle");
            returning=true;
            reverseTime=h.clock;
            plannedEnd=*p.walkGoal;
            if (!battery) action="auto_return";
        }
        const auto& clip=p.shown;
        require(clip && p.shownIndex>=0 && p.shownIndex<clip->spec.frames,"frame index");
        require(area.contains(p.position) && std::isfinite(p.position.x),"out of bounds");
        const char* phase=nullptr;
        switch(p.state) {
            case PetState::StartWalk: phase="start"; legs[returning]|=1; break;
            case PetState::Walk: phase="walk"; legs[returning]|=2; break;
            case PetState::StopWalk: phase="stop"; legs[returning]|=4; break;
            case PetState::Idle: phase=returning?"end":"turn"; break;
            default: throw std::runtime_error("unexpected state");
        }
        if (p.state!=PetState::Idle) {
            require(p.facingLeft==(returning?!left:left),"unexpected direction");
            require(clip->spec.id==std::string(p.facingLeft?"":"right")+phase,"clip mismatch");
        }
        farthest=std::max(farthest,(p.position.x-origin)*sign);
        if (target<0) std::printf("%s,%d,%c,%d,%d,%d,%.9f,%s,%d,%s,%s,%d,%d,%.6f,%ld,%.6f,%.6f,%d,%.3f\n",
            p.pack.characterId.c_str(),width,left?'L':'R',battery,hz,tick,h.clock-begin,action,int(returning),
            phase,clip->spec.id.c_str(),p.shownIndex,int(p.shownFlip),p.position.x,std::lround(p.position.x),
            p.position.y,p.clipTime,h.redraws-before,us);
        if (returning && p.state==PetState::Idle) {
            require(legs[0]==7 && legs[1]==7,"missing gait phase");
            require(farthest>p.strideSpeed() && (origin-p.position.x)*sign>0,"short route");
            require(std::abs(p.position.x-plannedEnd)<1e-5,"final goal mismatch");
            if (target>=0) {
                require(brakeTime>=requestTime && firstIdle>=brakeTime && reverseTime>=firstIdle,"reversal order");
                std::printf("%s,%d,%c,%d,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f\n", p.pack.characterId.c_str(),
                    width,left?'L':'R',target,1000*(brakeTime-requestTime),1000*(firstIdle-requestTime),
                    1000*(reverseTime-requestTime),farthest-sign*(requestX-origin),std::abs(p.position.x-plannedEnd),atRequest);
            }
            return;
        }
    }
    throw std::runtime_error("route timeout");
}

static void straight(Companion& p,Stub& h,int width,bool left,bool locked,const std::string& pattern) {
    p.useContactClock=locked;
    p.widthPt=width;
    const Rect area=p.screen.visible;
    const double origin=area.midX()-width*.5, begin=h.clock;
    p.cancelPendingTurn();
    p.rest(begin);
    p.facingLeft=left;
    p.position={origin,p.floorOrigin(area),p.panelW(),p.panelH()};
    p.previousTime=begin;
    require(p.planWalk(origin+(left?-1.:1.)*4.2*p.strideSpeed(),area,begin),"straight plan");
    const double goal=*p.walkGoal;
    const double offsets[]={0,-.002,.001,-.001,0,.012,0,0};
    for(int tick=0;tick<=450;++tick) {
        double t=tick/30.;
        if(tick && pattern=="mixed") t+=offsets[(tick-1)%8];
        if(tick && pattern=="narrow") t+=tick%4<2?-.002:.002;
        if(pattern=="missed" && tick>=75) t+=2./30;
        h.clock=begin+t;
        if(tick) p.tick();
        auto state=p.state==PetState::StartWalk?"start":p.state==PetState::Walk?"walk":
                   p.state==PetState::StopWalk?"stop":p.state==PetState::Idle?"end":nullptr;
        require(state && p.shown && area.contains(p.position),"straight state");
        std::printf("%s,%d,%c,%d,%s,%d,%.9f,%s,%s,%d,%.8f,%ld,%.8f\n",p.pack.characterId.c_str(),
          width,left?'L':'R',int(locked),pattern.c_str(),tick,t,state,p.shown->spec.id.c_str(),
          p.shownIndex,p.position.x,std::lround(p.position.x),goal);
        if(p.state==PetState::Idle) {
            require(std::abs(p.position.x-goal)<1e-5,"straight goal mismatch");
            return;
        }
    }
    throw std::runtime_error("straight timeout");
}

int main(int argc,char** argv) try {
    require(argc==2 || (argc==3 && (std::string(argv[2])=="turns" || std::string(argv[2])=="straight")),
            "usage: native builtin|external [turns|straight]");
    Stub h;
    Companion p;
    p.host=&h;
    p.platform=Safety::Platform::Windows;
    p.useContactClock=true;
    // Resolve external metadata with the same builtin root as normal startup.
    p.builtinPackDir="macos/pack";
    const bool builtin=std::string(argv[1])=="builtin";
    require(builtin || std::string(argv[1])=="external","profile");
    const double startup=cpuMs();
    if (!p.loadPack(builtin?p.builtinPackDir:"packs/phoenix-fantasy",builtin?"macos/Extras":"packs/phoenix-fantasy/Extras"))
        throw std::runtime_error(p.packError);
    require(p.contactClock() && p.pack.hasRightGait(),"missing bundled profile");
    p.seenIntro=true;
    p.lastMorning=p.localDayKey();
    p.start(h.clock);
    p.nextLifeAt=p.nextVisitAt=1e12;
    p.approachCursor=p.avoidFullscreen=p.seekSill=false;
    const double loaded=cpuMs();
    if (argc==3 && std::string(argv[2])=="straight") {
        std::puts("pack,width,initial,locked,pattern,tick,t,phase,clip,frame,x,x_px,goal");
        for(int width:{144,216}) for(bool left:{false,true}) for(bool locked:{true,false})
            for(auto pattern:{"ideal","narrow","mixed","missed"}) straight(p,h,width,left,locked,pattern);
        require(std::fflush(stdout)==0 && !std::ferror(stdout),"write straight");
        std::fprintf(stderr,"%s PASS straight=32\n",p.pack.characterId.c_str());
        return 0;
    }
    if (argc==3) {
        std::puts("pack,width,initial,request_frame,brake_ms,rest_ms,reverse_ms,overshoot_pt,goal_error_pt,request_shift_pt");
        for (int width:{144,216}) for (bool left:{false,true}) for(int frame=0;frame<18;++frame)
            run(p,h,width,left,false,30,frame);
        require(std::fflush(stdout)==0 && !std::ferror(stdout),"write turns");
        std::fprintf(stderr,"%s PASS turns=72\n",p.pack.characterId.c_str());
        return 0;
    }
    std::puts("pack,width,initial,battery,hz,tick,t,action,leg,phase,clip,frame,flip,x,x_px,y,clip_time,redraws,tick_us");
    for (int width:{108,144,180,216}) for (bool left:{false,true}) {
        run(p,h,width,left,false,30);
        run(p,h,width,left,true,30);
        run(p,h,width,left,true,8);
    }
    require(std::fflush(stdout)==0 && !std::ferror(stdout),"write trace");
    PROCESS_MEMORY_COUNTERS m{};
    require(GetProcessMemoryInfo(GetCurrentProcess(),&m,sizeof(m)),"GetProcessMemoryInfo");
    std::fprintf(stderr,"%s PASS routes=24 load_cpu_ms=%.3f routes_cpu_ms=%.3f peak_working_set_bytes=%llu\n",
        p.pack.characterId.c_str(),loaded-startup,cpuMs()-loaded,(unsigned long long)m.PeakWorkingSetSize);
    return 0;
} catch(const std::exception& e) {
    std::fprintf(stderr,"FAIL: %s\n",e.what());
    return 1;
}
