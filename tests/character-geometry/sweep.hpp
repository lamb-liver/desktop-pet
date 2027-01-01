#pragma once
#include <cstdio>
#include <vector>
struct StepRecord {
    double ms, logic, contact, neighbor;
    int x, index, flip, event;
    std::string clip;
};
// next() returns an elapsed step; submit() returns {actual window x, elapsed ms}.
// Timestamp the commit, not the start of the tick. A missed phase is an error.
template<class Next, class Submit>
void sweepLeg(Companion& p, StrideLab& lab, double& clock, int width, bool left,
              int trigger, int repeat, Next next, Submit submit) {
    p.widthPt=width;
    p.seat.reset();
    p.cancelPendingTurn();
    p.rest(clock);
    p.facingLeft=left;
    p.renderState.prevShown=nullptr;
    auto area=p.screen.visible;
    double start=area.midX()-p.panelW()*.5,sign=left?-1:1;
    p.position={start,p.floorOrigin(area),p.panelW(),p.panelH()};
    p.previousTime=clock;
    lab.braking=false;
    if(!p.planWalk(start+sign*p.strideSpeed()*4.2,area,clock)) throw std::runtime_error("walk plan");
    bool pending=false,turned=false;
    std::vector<StepRecord> records;
    double began=clock;
    auto mark=[&](int event){
        auto frame=submit(lab.x(p));
        int i=p.renderState.shownIndex;
        auto& s=lab.feet.side[p.facingLeft];
        const FootProfile::Point* point=nullptr;
        if(p.state==PetState::Walk) point=&s.walk[i];
        if(p.state==PetState::StopWalk && i<=lab.feet.last) point=&s.stop[i];
        if(p.state==PetState::StartWalk && i>=15) point=&s.start[i-15];
        double k=(p.facingLeft?1:-1)*p.panelW()/288.;
        records.push_back({frame.second,(clock-began)*1000,point?frame.first+k*point->x:0.,
            point?frame.first+k*point->check:0.,frame.first,i,p.renderState.shownFlip,event,p.renderState.shown->spec.id});
    };
    mark(0);
    for(int n=0;n<900;n++) {
        if(!turned && !pending && p.state==PetState::Walk && p.walkElapsed>=1.19 && p.renderState.shownIndex==trigger) {
            pending=true;
            records.back().event=1;
        }
        if(pending && !lab.late(p)) {
            if(!lab.turn(p,start-sign*1.8*p.strideSpeed(),clock)) throw std::runtime_error("turn plan");
            pending=false;
            turned=true;
            mark(2);
        }
        clock+=next();
        lab.advance(p,clock,pending);
        bool back=turned && p.state==PetState::Walk && p.facingLeft!=left;
        mark(back?3:0);
        if(back) {
            for(auto& r:records)
                printf("%s,%d,%c,%d,%d,%d,%.4f,%.4f,%s,%d,%d,%d,%.4f,%.4f,%d\n",
                    p.pack.characterId.c_str(),width,left?'L':'R',trigger,int(lab.mode),repeat,r.ms,
                    r.logic,r.clip.c_str(),r.index,r.flip,r.x,r.contact,r.neighbor,r.event);
            return;
        }
        if(!turned && p.state==PetState::StopWalk) break;
    }
    throw std::runtime_error("missed phase or timeout");
}
