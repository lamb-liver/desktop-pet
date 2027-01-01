#include "win_app.hpp"
#include "win_ui.hpp"
#include "win_decide.hpp"
#include "gait_profiles.hpp"
#include <cstdio>
#include <cmath>
#include <algorithm>
#include <stdexcept>

// Fixed choices keep random rest breaks out of paired walks.
double companionRnd(double a,double b) {return a+(b-a)*.5;}
unsigned companionRng() {return 1;}

static void require(bool ok,const char* what) {
    if (!ok) throw std::runtime_error(what);
}
static Rect bounds(HWND w) {
    RECT r{};
    require(GetWindowRect(w,&r),"GetWindowRect");
    return {double(r.left),desktopYUp(GetSystemMetrics(SM_YVIRTUALSCREEN),
        GetSystemMetrics(SM_CYVIRTUALSCREEN),r.bottom),double(r.right-r.left),double(r.bottom-r.top)};
}
struct Probe : WinHost {
    double clock=100;
    bool batch=false, dirty=false;
    void place(Rect r) override { if(!batch) WinHost::place(r); }
    unsigned long long requests=0;
    void requestRedraw() override {
        if(batch) dirty=true;
        else {
#ifndef C_PREVIEW
            ++requests;
            auto before=app->render.reusedFrames;
#endif
            WinHost::requestRedraw();
#ifndef C_PREVIEW
            if(before!=app->render.reusedFrames) {
                Canvas ref;
                app->pet.render(ref);
                const auto& s=app->render.panelSurf;
                require(ref.w==s.w && ref.h==s.h && ref.px==s.pixels,"stale panel pixels");
            }
#endif
        }
    }
    void showHint(const std::string&,const std::string&,double,bool,double) override {}
    int buttons() override {return 0;}
    std::vector<ScreenInfo> simulated;
    std::vector<ScreenInfo> screens() override {
        return simulated.empty()?WinHost::screens():simulated;
    }
    void syncChrome() override {} // No tray or pointer-driven overlays.
    HWND ledge=nullptr,cover=nullptr;
    std::string configDir() override {return U(exeDir()+L"\\probe-"+std::to_wstring(GetCurrentProcessId()));}
    Pt cursor() override {return {-9999,-9999};}
    double uptime() override {return clock;}
    std::vector<ActivityWindow> windows() override {
        std::vector<ActivityWindow> result;
        for (HWND w:{cover,ledge}) if(w && IsWindowVisible(w)) {
            ActivityWindow a;
            a.bounds=bounds(w);
            a.id=reinterpret_cast<unsigned long long>(w);
            result.push_back(a);
        }
        return result;
    }
    double last=0;
    // The start clip already reaches cruise speed. Keep one clock through
    // the loop, then let the stop clip handle deceleration. The stock path
    // retains the original ease-in and edge approach for comparison.
    void advance() {
        auto& p=app->pet;
        const bool cruise=batch && p.state==PetState::Walk && p.walkGoal.has_value();
        const double duration=p.walkCycles*.6;
        const double next=p.walkElapsed+Polish::clampFrameDt(clock-p.previousTime);
        if(cruise && next>=duration-1e-8) p.walkElapsed=duration;
        p.tick();
        if(batch && p.state==PetState::Walk) {
            p.walkSpeed=p.strideSpeed();
            if(cruise) {
                p.walkElapsed=p.clipTime=std::min(duration,next);
                p.position.x=p.walkOrigin+(p.facingLeft?-1:1)*p.walkElapsed*p.walkSpeed;
            }
        }
    }
    // During steady cruise each image is held for two physics ticks.
    // Keep the 30 Hz transition ticks while poses are blending.
    double interval() const {
        const auto& p=app->pet;
        if(batch && p.state==PetState::Walk && !p.renderState.prevShown &&
           std::abs(p.walkElapsed*15-std::round(p.walkElapsed*15))<1e-7)
            return 1./15;
        return 1./30;
    }
    void frame(bool live) {
        MSG msg;
        while(PeekMessageW(&msg,nullptr,0,0,PM_REMOVE)) DispatchMessageW(&msg);
        if(live) {
            Sleep(33);
            double now=mono();
            clock+=now-last;
            last=now;
        } else clock+=interval();
        advance();
    }
};

// Conservative common transparent margin across every frame including rest.
// Both edges are checked, so a flip cannot invalidate the margin.
static double margin(PetPack& pack) {
    int m=pack.manifest.frameWidth;
    for(const auto& entry:pack.snapshots) {
        const auto& id=entry.first;
        auto& c=pack.clip(id);
        require(c.spec.id==id && int(c.images.size())==c.spec.frames,"clip decode");
        int edge=m+1000;
        for(const auto& im:c.images) {
            require(im.w==pack.manifest.frameWidth,"canvas");
            for(int y=0;y<im.h;y++) for(int x=0;x<im.w;x++)
                if(im.px[4*(y*im.w+x)+3]>0) edge=std::min(edge,std::min(x,im.w-1-x));
        }
        require(edge<=pack.manifest.frameWidth/2,"empty clip");
        printf("%s frames=%d margin=%d px\n",id.c_str(),c.spec.frames,edge);
        m=std::min(m,edge);
    }
    return double(m)/pack.manifest.frameWidth;
}
static double walk(Probe& h,Rect area,bool left,bool candidate,double safe,bool live) {
    auto& p=h.app->pet;
    double w=p.panelW(), speed=p.strideSpeed();
    double pad=candidate?safe:0;
    p.screen.visible={area.x-pad,area.y,area.w+2*pad,area.h};
    p.seat.reset();
    p.rest(h.clock);
    p.facingLeft=left;
    double distance=speed*(1.2+.6*.8);
    p.position={left?area.x+distance:area.maxX()-w-distance,p.floorOrigin(area),w,p.panelH()};
    h.place(p.position);
    p.previousTime=h.clock;
    require(p.planWalk(left?p.screen.visible.x:p.screen.visible.maxX()-w,p.screen.visible,h.clock),"plan");
    double goal=*p.walkGoal, error=0,brake=-1,minGap=1e6;
    int steps=p.walkCycles, ticks=0;
    int stopFrame=-1;
    double snap=0;
    h.last=mono();
    do {
        double before=bounds(h.app->panel).x;
        h.frame(live);
        if(!p.walking()) snap=std::abs(bounds(h.app->panel).x-before);
        Rect b=bounds(h.app->panel);
        error=std::max(error,std::abs(b.x-p.position.x));
        if(p.state==PetState::StopWalk && stopFrame<0) {
            brake=left?b.x-area.x:area.maxX()-b.maxX();
            stopFrame=p.frameIndex;
        }
        const auto& c=h.app->render.canvas;
        require(c.w==b.w && c.h==b.h,"canvas size");
        for(int y=0;y<c.h;y++) for(int x=0;x<c.w;x++)
            if(c.px[4*(y*c.w+x)+3]>0)
                minGap=std::min(minGap,std::min(b.x+x-area.x,area.maxX()-b.x-x-1));
        require(++ticks<400,"walk timeout");
    } while(p.walking());
    Rect b=bounds(h.app->panel);
    double gap=left?b.x-area.x:area.maxX()-b.maxX();
    printf("%d %c %s ticks=%d steps=%d speed=%.2f pad=%.0f brake=%.0f panelGap=%.0f pixelGap=%.0f error=%.3f\n",
        p.widthPt,left?'L':'R',candidate?"trial":"stock",ticks,steps,speed,pad,brake,gap,minGap,error);
    require(error<=1 && std::abs(goal-b.x)<=1 && minGap>=0 && stopFrame>=0,"edge regression");
    constexpr int barW=Product::kHoverBarWidth,barH=Product::kHoverBarHeight;
    int raw=int(b.midX())-barW/2;
    int adjusted=std::clamp(raw,int(area.x),int(area.maxX())-barW);
    Canvas bar;
    bar.resize(barW,barH);
    drawHoverBar(bar,-1,false);
    int y=desktopYDown(GetSystemMetrics(SM_YVIRTUALSCREEN),GetSystemMetrics(SM_CYVIRTUALSCREEN),b.maxY())-barH-6;
    present(h.app,h.app->hover,bar,adjusted,y);
    ShowWindow(h.app->hover,SW_SHOWNOACTIVATE);
    Rect toolbar=bounds(h.app->hover);
    require(toolbar.y>=area.y && toolbar.maxY()<=area.maxY() && toolbar.x>=area.x && toolbar.maxX()<=area.maxX() && toolbar.w==barW,"toolbar");
    if(live) Sleep(200);
    ShowWindow(h.app->hover,SW_HIDE);
    int hits=0,lost=0;
    for(int y=1;y<b.h;y+=3) for(int x=1;x<b.w;x+=3) {
        if(!p.hitTest({p.position.x+x,p.position.y+y})) continue;
        hits++;
        if(b.x+x<area.x || b.x+x>=area.maxX()) lost++;
    }
    printf(" stopFrame=%d lastJump=%.0f toolbarShift=%d hits=%d lost=%d\n",stopFrame,snap,adjusted-raw,hits,lost);
    require(hits && !lost,"mask");
    require(snap<=1,"last frame snap");
    p.screen.visible=area;
    return minGap;
}

static HWND box(int x,int y,int w,int height) {
    HWND hwnd=CreateWindowExW(WS_EX_NOACTIVATE|WS_EX_TOOLWINDOW,L"STATIC",L"C geometry",
        WS_POPUP|SS_GRAYRECT,x,y,w,height,nullptr,nullptr,GetModuleHandleW(nullptr),nullptr);
    require(hwnd,"test window");
    ShowWindow(hwnd,SW_SHOWNOACTIVATE);
    return hwnd;
}
static void perch(Probe& h,Rect area,bool live) {
    auto& p=h.app->pet;
    int x=int(area.midX())-240;
    int y=desktopYDown(GetSystemMetrics(SM_YVIRTUALSCREEN),GetSystemMetrics(SM_CYVIRTUALSCREEN),area.midY());
    h.ledge=box(x,y,480,140);
    Rect b=bounds(h.ledge);
    Pt target{b.midX(),b.maxY()};
    bool left=p.sill({b.x+14,b.maxY()},{}).has_value();
    bool right=p.sill({b.maxX()-140,b.maxY()},{}).has_value();
    bool controls=p.sill({b.maxX()-10,b.maxY()},{}).has_value();
    h.cover=box(x+180,y-32,120,100);
    bool covered=p.sill(target,{}).has_value();
    DestroyWindow(h.cover);
    h.cover=nullptr;
    printf("ledge left=%d right=%d controls=%d covered=%d\n",left,right,controls,covered);
    require(left && right && !controls && !covered,"sill");
    require(p.tryPerch(target,{},nullptr,{}),"perch");
    double ex=0,ey=0;
    h.last=mono();
    for(int i=0;i<100;i++) {
        if(i==80) require(SetWindowPos(h.ledge,nullptr,x+37,y+21,0,0,SWP_NOZORDER|SWP_NOACTIVATE|SWP_NOSIZE),"move");
        h.frame(live);
        Rect actual=bounds(h.app->panel), line=bounds(h.ledge);
        ex=std::max(ex,std::abs(actual.x+actual.w*p.pack.manifest.sitXFrac-line.midX()));
        ey=std::max(ey,std::abs(actual.y+actual.h*p.pack.manifest.seatYFrac-line.maxY()));
    }
    printf("%d seat max dx=%.3f dy=%.3f perched=%d\n",p.widthPt,ex,ey,p.state==PetState::Perched);
    require(p.state==PetState::Perched && ex<=1 && ey<=1,"seat drift");
    DestroyWindow(h.ledge);
    h.ledge=nullptr;
    p.seat.reset();
}

// The pointer is injected into Companion, never into the desktop.
static void dragTest(Probe& h,bool live) {
    auto& p=h.app->pet;
    const ScreenInfo original=p.screen;
    double worst=0,shift=0;
    for(int width:{108,144,216}) {
        p.widthPt=width;
        p.rest(h.clock);
        auto area=p.screen.visible;
        p.position={area.midX()-p.panelW()/2,p.floorOrigin(area),p.panelW(),p.panelH()};
        h.place(p.position);
        Pt anchor{p.panelW()*.48,p.panelH()*.83};
        p.grab({p.position.x+anchor.x,p.position.y+anchor.y});
        h.last=mono();
        double peak=0,angle=0;
        int frame=0;
        for(int i=0;i<90;i++) {
            Pt target{area.midX()+155*std::sin(i*.22),area.midY()+42*std::sin(i*.15)};
            p.drag(target);
            h.frame(live);
            double x=0,y=0;
            inverseSprite(.48,.83,p.spriteXform(),x,y);
            double miss=std::hypot((x-.48)*p.panelW(),(y-.83)*p.panelH());
            if(miss>peak) {peak=miss;frame=i;}
            angle=std::max(angle,std::abs(p.interaction.dragTilt));
        }
        printf("grip width=%d max=%.3f@%d tilt=%.2f\n",width,peak,frame,angle);
        worst=std::max(worst,peak);
        p.release(1,p.interaction.lastPointer);
        for(int i=0;i<100 && p.drop;i++) h.frame(false);
        require(!p.drop,"landing timeout");
    }
    p.screen=original;
    p.rest(h.clock);
    h.simulated={original,ScreenInfo{"virtual-west","West",{-1600,0,1600,1080},{-1600,0,1600,1080},2}};
    p.grab({p.position.x+p.panelW()*.48,p.position.y+p.panelH()*.83});
    for(int i=0;i<20;i++) {
        h.clock+=1./30;
        p.drag({i%2?original.visible.midX():-800.,500});
        double e=std::hypot(p.interaction.held->x-.48*p.panelW(),p.interaction.held->y-.83*p.panelH());
        shift=std::max(e,shift);
    }
    printf("DPI transitions=20 max=%.3f\n",shift);
    p.release(1,p.interaction.lastPointer);
    require(shift<.01 && worst<1,"grip drift");
}
#include "gait.hpp"
#include "stride_lab.hpp"
#include "sweep.hpp"

// One final panel commit per step. Position-only microsteps reuse the surface.
static void submitFrame(Probe& h,int x) {
    auto& p=h.app->pet;
    if(p.renderState.lastDrawnIndex!=p.renderState.shownIndex) h.dirty=true;
    if(h.dirty) {
        p.render(h.app->render.canvas);
        p.renderState.lastDrawnIndex=p.renderState.shownIndex;
    }
    int y=desktopYDown(GetSystemMetrics(SM_YVIRTUALSCREEN),GetSystemMetrics(SM_CYVIRTUALSCREEN),p.position.maxY());
    if(h.dirty || h.app->render.panelSurf.x!=x || h.app->render.panelSurf.y!=y)
        present(h.app,h.app->panel,h.app->render.canvas,x,y);
    h.dirty=false;
}

#ifndef C_PREVIEW
static void sweepWindows(Probe& h,int loops,bool live,bool messageTimer) {
    StrideLab lab;
    auto& p=h.app->pet;
    lab.feet.measure(p.pack);
    require(lab.feet.valid,"unsupported gait");
    require(loops>0 && loops<=100,"repeats 1..100");
    HANDLE timer=CreateWaitableTimerExW(nullptr,nullptr,0x2,TIMER_MODIFY_STATE|SYNCHRONIZE);
    DEVMODEW dm{};
    dm.dmSize=sizeof(dm);
    if(EnumDisplaySettingsW(nullptr,ENUM_CURRENT_SETTINGS,&dm))
        printf("primary_hz=%lu high_resolution_timer=%d live=%d repeats=%d message_timer=%d\n",dm.dmDisplayFrequency,!!timer && !messageTimer,live,loops,messageTimer);
    for(int n=0;n<loops;++n) for(int width:{108,144,216}) for(bool left:{false,true})
    for(int at=0;at<18;at++) for(int pass=0;pass<4;pass++) {
        int mode=(pass+n)%4;
        lab.mode=StrideLab::Mode(mode);
        h.batch=mode!=0; h.dirty=true;
        double period=mode>=2?1./60:1./30;
        double start=-1,deadline=0,logic=h.clock;
        // Diagnostic control: keep exactly the same controller timesteps but
        // pace them with the message queue instead of absolute deadlines.
        UINT_PTR pace=0;
        auto next=[&]() {
            if(!live) return period;
            if(messageTimer) {
                if(!pace) pace=SetTimer(nullptr,0,mode>=2 ? 17:33,nullptr);
                require(pace!=0,"SetTimer");
                MSG msg;
                while(GetMessageW(&msg,nullptr,0,0)>0) {
                    if(msg.message==WM_TIMER && !msg.hwnd && msg.wParam==pace) return period;
                    TranslateMessage(&msg); DispatchMessageW(&msg);
                }
                throw std::runtime_error("timer cancelled");
            }
            deadline+=period;
            for(;;) {
                MSG msg;
                while(PeekMessageW(&msg,nullptr,0,0,PM_REMOVE)) {
                    if(msg.message==WM_QUIT) throw std::runtime_error("cancelled");
                    TranslateMessage(&msg); DispatchMessageW(&msg);
                }
                double remain=deadline-mono();
                if(remain<=0) break;
                LARGE_INTEGER due;
                due.QuadPart=-std::max<LONGLONG>(1,LONGLONG(remain*1e7));
                if(timer && SetWaitableTimer(timer,&due,0,nullptr,nullptr,FALSE))
                    MsgWaitForMultipleObjects(1,&timer,FALSE,INFINITE,QS_ALLINPUT);
                else MsgWaitForMultipleObjects(0,nullptr,FALSE,DWORD(std::ceil(remain*1000)),QS_ALLINPUT);
            }
            if(mono()-deadline>period) deadline=mono();
            return period;
        };
        auto commit=[&](int x) {
            if(h.batch) submitFrame(h,x);
            else if(start<0) {h.place(p.position);h.requestRedraw();}
            double stamp=mono();
            if(start<0) start=deadline=stamp;
            return std::make_pair(int(bounds(h.app->panel).x),1000*(live?stamp-start:h.clock-logic));
        };
        sweepLeg(p,lab,h.clock,width,left,at,n,next,commit);
        if(pace) KillTimer(nullptr,pace);
    }
    if(timer) CloseHandle(timer);
}
#endif

#ifdef C_PREVIEW
#include "preview.hpp"
#else
int main(int argc,char** argv) try {
    setbuf(stdout,nullptr);
    require(SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2),"DPI");
    WinApp app;
    Probe h;
    app.host.app=h.app=&app;
    auto& p=app.pet;
    p.host=&h;
    p.platform=Safety::Platform::Windows;
    require(p.loadPack("macos/pack","macos/Extras"),"pack (run from repo root)");
    require(p.pack.specCount()==29 && p.pack.hasRightGait(),"expected built-in pack");
    if(argc>=3 && std::string(argv[1])=="--fio") {
        auto path=dirExists(exeDir()+L"\\phoenix-fantasy")?U(exeDir()+L"\\phoenix-fantasy"):"packs/phoenix-fantasy";
        require(p.tryExternalPack(path,p.builtinExtrasDir),"FIO-01 external pack");
        p.useContactClock=true;
        require(p.contactClock()==&Gait::phoenix,"FIO-01 profile");
        --argc; ++argv;
    }
    double started=mono();
    bool calibrated=argc>=2 && (std::string(argv[1])=="pack-switch" || std::string(argv[1]).find("gait-runtime")==0 ||
        std::string(argv[1]).find("drag")==0 || std::string(argv[1])=="seat");
    double fraction=calibrated ? 0 : margin(p.pack);
    if(argc==2 && std::string(argv[1])=="--measure-margin") {
        printf("scan_ms=%.1f margin_px=%d\n",(mono()-started)*1000,
               int(std::lround(fraction*p.pack.manifest.frameWidth)));
        return 0;
    }
    printf("clips=%d shared margin=%.3f\n",p.pack.specCount(),fraction);
    p.seenIntro=true;
    p.start(h.clock);
    p.mode=CompanionMode::Free;
    p.nextLifeAt=p.nextVisitAt=1e9;
    p.approachCursor=false;
    p.avoidFullscreen=false;
    p.pinned=true;
    app.panel=makeLayered(app, L"GeometryProbe",L"C",DefWindowProcW);
    app.hover=makeLayered(app, L"GeometryHover",L"C",DefWindowProcW);
    require(app.panel && app.hover,"panel");
    if(argc==3 && std::string(argv[2])=="--no-paint") {
        // Keep real window geometry for timing regressions without drawing
        // a second pet over an active user preview.
        for(HWND w:{app.panel,app.hover})
            require(SetWindowRgn(w,CreateRectRgn(0,0,0,0),FALSE)!=0,"window region");
        --argc;
    }
    setTransparent(app.hover,true);
    setTransparent(app.panel,true);
    ShowWindow(app.panel,SW_SHOWNOACTIVATE);
    Rect area=p.screen.visible;
    printf("screens=%zu scale=%.3f work=%.0fx%.0f right=%d\n",h.screens().size(),p.screen.scale,area.w,area.h,p.pack.hasRightGait());
    const std::string operation=argc>=2?argv[1]:"";
    if(argc==3 && (operation=="sweep" || operation=="sweep-live" || operation=="sweep-timer")) {
        p.useContactClock=false;
        sweepWindows(h,std::stoi(argv[2]),operation!="sweep",operation=="sweep-timer");
    } else if(argc==2 && std::string(argv[1])=="pack-switch") {
        const auto path=U(exeDir()+L"\\phoenix-fantasy");
        auto finish=[&](const char* expected) {
            double end=mono()+60;
            while(p.packLoader.busy() && mono()<end) { p.pollPack(); Sleep(5); }
            require(!p.packLoader.busy() && p.currentPackId==expected,"pack selection");
        };
        p.requestExternalPack(path);
        p.requestExternalPack(path+"/missing");
        finish("dereqina");
        require(!p.packError.empty(),"invalid pack accepted");
        p.requestExternalPack(path);
        finish("phoenix-fantasy");
        p.requestPack(p.builtinListing(),false);
        p.requestExternalPack(path);
        finish("phoenix-fantasy");
        require(p.packError.empty(),"queued selection failed");
        p.requestPack(p.builtinListing(),false);
        finish("dereqina");
        h.requestRedraw();
        auto start=app.render.reusedFrames;
        for(int i=0;i<20;++i) h.requestRedraw();
        require(app.render.reusedFrames==start+20,"stable panel cache");
    } else if(argc==2 && std::string(argv[1]).find("drag")==0) {
        p.useContactClock=true;
        dragTest(h,std::string(argv[1])=="drag-live");
    } else if(argc==2 && std::string(argv[1]).find("gait")==0) {
        if(std::string(argv[1])=="gait-dpi") {
            for(double scale:{1.,1.25,1.5,1.75,2.}) {
                p.screen.scale=scale;
                printf("simulated DPI %.2f\n",scale);
                testGait(h,area,"gait-dpi",fraction);
            }
        } else testGait(h,area,argv[1],fraction);
    } else if(argc==2 && std::string(argv[1])=="seat") {
        for(int width:{108,144,216}) {p.widthPt=width; perch(h,area,false);}
    } else for(int width:{108,144,216}) {
        p.widthPt=width;
        bool live=argc==2 && std::string(argv[1])=="live";
        double safe=std::max(0.,std::floor(fraction*p.panelW())-std::ceil(4*p.screen.scale));
        for(bool left:{true,false}) {
            double base=walk(h,area,left,false,safe,live);
            double improved=walk(h,area,left,true,safe,live);
            require(improved<base && improved>=std::ceil(4*p.screen.scale),"clearance comparison");
        }
        perch(h,area,live);
    }
    printf("redraw requests=%llu reused=%llu\n",h.requests,app.render.reusedFrames);
    puts("PASS");
    return 0;
} catch(const std::exception& e) {
    fprintf(stderr,"FAIL %s\n",e.what());
    return 1;
}
#endif
