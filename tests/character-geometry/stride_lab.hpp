#pragma once
#include <cmath>
#include <algorithm>
#include <stdexcept>
#include <array>

// Preview only. Values are measured from the selected pack, in travel-normalised
// source pixels. Positive progression means walking towards the left.
struct FootProfile {
    struct Point { double x, check; };
    struct Side { Point walk[18], start[9], stop[11]; };
    Side side[2]{};
    int y=0, adjacent=0, last=0;
    double cycle=0;
    bool valid=false;
    double edge(const RgbaImage& im, bool left, int row, bool landing) const {
        int run[8]{}, n=0;
        bool prev=false;
        for(int i=0;i<im.w;++i) {
            bool ink=im.px.at(4*(row*im.w+(left?i:im.w-1-i))+3)>127;
            if(ink!=prev && n<8) run[n++]=i;
            prev=ink;
        }
        int k=landing && n==8 ? 4:0;
        if(n<4) throw std::runtime_error("unrecognised shoe contact");
        return (run[k]+run[k+(y==333?2:3)])*.5;
    }
    void measure(PetPack& pack) {
        valid=false;
        if(pack.manifest.frameWidth!=288 || !pack.hasRightGait()) return;
        if(pack.characterId=="phoenix-fantasy" && pack.manifest.frameHeight==346) {
            y=333; adjacent=334; last=9; cycle=118.9954;
        } else if(pack.characterId=="dereqina" && pack.manifest.frameHeight==312) {
            y=301; adjacent=300; last=10; cycle=121.44;
        } else return;
        for(int left:{0,1}) {
            auto scan=[&](const char* name,int from,int end,Point* out) {
                auto& clip=pack.clip(std::string(left?"":"right")+name);
                if(clip.spec.fps!=15 || int(clip.images.size())<end) throw std::runtime_error("incompatible gait");
                for(int i=from;i<end;++i) {
                    const auto& img=clip.images.at(i);
                    bool landing=(i-from)%9==8 && name!=std::string("stop");
                    out[i-from]={edge(img,left,y,landing),edge(img,left,adjacent,landing)};
                }
            };
            scan("walk",0,18,side[left].walk);
            scan("start",15,24,side[left].start);
            scan("stop",0,last+1,side[left].stop);
        }
        valid=true;
    }
};

// Keep the world anchor as a rounded coordinate per stance. On wide canvases
// try a one-pixel intermediate position only inside BOTH measured envelopes.
struct StrideLab {
    enum Mode { Original, Locked, Balanced, Half };
    Mode mode=Balanced;
    FootProfile feet;
    double stopBase=0;
    int stopFrom=0;
    bool braking=false;
    bool tuned() const {return feet.valid && mode!=Original;}
    bool balanced() const {return mode==Balanced || mode==Half;}
    bool late(const Companion& p) const {
        return tuned() && p.state==PetState::Walk && p.renderState.shownIndex%9>=6;
    }
    void advance(Companion& p,double now,bool pending) {
        if(!tuned()) {p.tick();return;}
        const bool cruise=p.state==PetState::Walk && p.walkGoal.has_value();
        const double dt=Polish::clampFrameDt(now-p.previousTime);
        const double duration=p.walkCycles*.6;
        double rate=1;
        if(balanced()) {
            // Keep every pose. Approach double support in three 50 ms
            // exposures instead of three 66.7 ms exposures.
            if(pending && late(p)) rate=4./3;
            if(p.deferredWalk && p.state==PetState::StopWalk && p.renderState.shownIndex>=10) rate=1.2;
            if(braking && p.state==PetState::StartWalk && p.renderState.shownIndex<7) rate=1.15;
        }
        double next=p.walkElapsed+dt*rate;
        if(cruise && next>=duration-1e-8) p.walkElapsed=duration;
        if(!cruise && rate>1) p.clipTime+=dt*(rate-1);
        p.tick();
        if(p.state==PetState::Walk) {
            if(!cruise) {
                braking=false;
                // Replace only the cruise span. Leave acceleration/braking
                // distances intact and keep the planned edge as a hard cap.
                double span=std::min(p.walkSpan,p.walkCycles*feet.cycle*.5*p.panelW()/288.);
                if(p.walkGoal) *p.walkGoal+=(p.facingLeft?-1:1)*(span-p.walkSpan);
                p.walkSpan=span;
            }
            p.walkSpeed=p.strideSpeed();
            p.walkElapsed=p.clipTime=cruise?std::min(duration,next):0;
            p.position.x=p.walkOrigin+(p.facingLeft?-1:1)*p.walkElapsed*p.walkSpan/std::max(.6,duration);
            p.frameIndex=p.renderState.shownIndex=int(std::floor(p.walkElapsed*15+1e-7))%18;
        }
    }
    int x(Companion& p) const {
        const auto& area=p.screen.visible;
        auto clamp=[&](double v){return int(std::lround(clampd(v,area.x,area.maxX()-p.panelW())));};
        if(!tuned()) return clamp(p.position.x);
        auto& f=feet.side[p.facingLeft];
        double scale=p.panelW()/288., sign=p.facingLeft?-1:1;
        int i=p.renderState.shownIndex;
        if(p.state==PetState::Walk) {
            int step=int(std::floor(p.walkElapsed*15+1e-7));
            int j=(i/9)*9;
            double travel=(step/9)*feet.cycle*.5*scale;
            int base=clamp(p.walkOrigin+sign*travel);
            double dx=(f.walk[i].x-f.walk[j].x)*scale;
            double adj=(f.walk[i].check-f.walk[j].check)*scale;
            double phase=p.walkElapsed*15-step;
            int shift=int(std::round(dx));
            if(mode==Half && phase>=.5) shift+=int(std::round(feet.cycle*scale/36));
            if(mode==Balanced && p.panelW()>=200) {
                // Pick adjacent integers straddling ideal contact. A failed
                // independent-row check suppresses the microstep.
                int lo=int(std::floor(dx)),hi=lo+1;
                if(i==j) lo=0;
                bool nearLo=std::abs(lo-adj)<=1., nearHi=std::abs(hi-adj)<=1.;
                if(nearLo && nearHi) shift=phase<.5-1e-7?lo:hi;
                else if(nearLo) shift=lo;
                else if(nearHi) shift=hi;
            }
            return clamp(base+sign*shift);
        }
        if(p.state==PetState::StartWalk && i>=15 && i<24) {
            int base=clamp(p.walkOrigin-sign*p.strideSpeed()*.6);
            double dx=(f.start[i-15].x-f.start[0].x)*scale;
            int x=clamp(base+sign*std::round(dx));
            // The next support foot becomes visible at walk/0. Reserve a
            // pixel for that change only if the outgoing shoe stays planted.
            if(mode==Balanced && p.panelW()>=200 && i==23 && p.clipTime*15>=23.5-1e-7
                && sign*(clamp(p.walkOrigin)-x)>5) {
                double next=sign*(x-base)+1;
                double check=(f.start[i-15].check-f.start[0].check)*scale;
                if(std::abs(next-dx)<=1 && std::abs(next-check)<=1) return clamp(x+sign);
            }
            return x;
        }
        if(p.state==PetState::StopWalk && braking && i<=feet.last) {
            return clamp(stopBase+sign*std::round((f.stop[i].x-f.stop[stopFrom].x)*scale));
        }
        if(p.state==PetState::StartWalk || p.state==PetState::StopWalk) {
            double residual=gaitTravel(p.activeClipID,p.gaitClipTime)-gaitTravel(p.activeClipID,2*i);
            return clamp(p.position.x-sign*residual*p.strideSpeed()/(30*.19));
        }
        return clamp(p.position.x);
    }
    bool turn(Companion& p,double destination,double now) {
        const bool match=tuned() && p.state==PetState::Walk;
        const int before=x(p),i=p.renderState.shownIndex;
        if(!p.planWalk(destination,p.screen.visible,now)) return false;
        if(!match) return true;
        auto& f=feet.side[p.facingLeft];
        int best=0;
        for(int j=1;j<=std::min(9,feet.last);++j)
            if(std::abs(f.stop[j].x-f.walk[i].x)<std::abs(f.stop[best].x-f.walk[i].x)) best=j;
        double d=(p.facingLeft?-1:1)*p.panelW()/288.;
        stopBase=before+std::round(d*(f.stop[best].x-f.walk[i].x));
        stopFrom=best;
        braking=true;
        p.position.x=stopBase;
        p.renderState.shownIndex=p.frameIndex=p.phaseOffset=best;
        p.clipTime=best/15.;
        p.gaitClipTime=best*2;
        if(balanced() && p.deferredWalk) p.deferredWalk->remaining=.10;
        return true;
    }
};
