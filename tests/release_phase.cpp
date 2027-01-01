#include <set>
#include "companion.hpp"
#include "draw.hpp"
#include "gait_profiles.hpp"
#include "energy.hpp"
#include "motion.hpp"
#include "physics.hpp"
#include "pack.hpp"
#include "polish.hpp"
#include "rules.hpp"
#include "dialogue_file.hpp"
#include "pack_catalog.hpp"
#include "crypto.hpp"
#include <chrono>
#include <filesystem>
#include "product.hpp"
#include "safety.hpp"
#include "shield.hpp"
#include <cmath>
#include <cstdio>
#include <fstream>
#include <iterator>
#include <functional>
#include <map>
#include <string>
#include <vector>

static int fail(const char* msg) {
    std::fprintf(stderr, "ERROR: %s\n", msg);
    return 1;
}

int main(int argc, char** argv) {
    static const auto scratch = std::filesystem::temp_directory_path() /
        ("dereqina-host-" + std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()));
    std::filesystem::create_directories(scratch);
    std::string pack = argc > 1 ? argv[1] : "../macos/pack";
    std::string extras = argc > 2 ? argv[2] : "../macos/Extras";
    const bool exhaustive = argc > 3 && std::string(argv[3])=="--all";
    struct StubHost : Host {
        double now = 10;
        // Non-greeting scenarios must stay outside 06–10 in every local timezone.
        double unix = [] {
            std::tm noon{};
            noon.tm_year = 123; noon.tm_mon = 10; noon.tm_mday = 14;
            noon.tm_hour = 12; noon.tm_isdst = -1;
            return double(std::mktime(&noon));
        }();
        bool visible = true;
        std::map<std::string, std::string> secrets;
        std::vector<ActivityWindow> wins;
        std::vector<ScreenInfo> moreScreens;
        std::optional<int> front;
        double uptime() override { return now; }
        double unixNow() override { return unix; }
        Pt pointer{40, 40};
        Pt cursor() override { return pointer; }
        int buttons() override { return 0; }
        std::vector<ScreenInfo> screens() override {
            std::vector<ScreenInfo> out{ScreenInfo{"0", "螢幕", {0, 0, 1920, 1080}, {0, 0, 1920, 1040}, 1}};
            out.insert(out.end(), moreScreens.begin(), moreScreens.end());
            return out;
        }
        std::vector<ActivityWindow> windows() override { return wins; }
        std::optional<int> frontPid() override { return front; }
        bool frontIsSystem() override { return !front.has_value(); }
        bool classifyGame(const ActivityWindow& w) override { return w.game; }
        bool onBattery() override { return false; }
        void place(Rect) override {}
        void setVisible(bool v) override { visible = v; }
        void setPassThrough(bool) override {}
        int redraws = 0;
        void requestRedraw() override { ++redraws; }
        void showHint(const std::string&, const std::string&, double, bool, double) override {}
        std::vector<std::string> lines;
        bool showDialogue(const std::string& line, bool, bool) override {
            lines.push_back(line);
            return true;
        }
        void announcePass(bool) override {}
        void syncChrome() override {}
        std::string packsRoot = (scratch / "dereqina-test-packs").u8string();
        std::string configDir() override { return packsRoot.empty() ? scratch.u8string() : packsRoot + "/../config"; }
        std::string packsDir() override { return packsRoot; }
        bool secretRead(const std::string& account, std::string& value) override {
            auto it = secrets.find(account);
            if (it == secrets.end()) return false;
            value = it->second;
            return true;
        }
        bool secretWrite(const std::string& account, const std::string& value) override {
            secrets[account] = value;
            return true;
        }
        bool secretDelete(const std::string& account, std::string& error) override {
            secrets.erase(account);
            error.clear();
            return true;
        }
        void httpGetNote(const std::string&, const std::string&, const std::string&, const std::string&,
                         std::function<void(bool, ZZZNote, std::string)> done) override {
            done(false, {}, "offline");
        }
    };
        // Production contact-clock and interaction regression on each actual pack.
        {
            // An arbitrary future 24 fps asset and different transition
            // duration uses a proportionate distance budget, not stock frames.
            auto futurePlan=Gait::plan(nullptr,120,1,400,900,true,.75,1.5,.5);
            if (std::abs(futurePlan.start-156)>1e-7 ||
                std::abs(futurePlan.total-(futurePlan.span+176))>1e-7 ||
                Gait::quantizedTime(.041,24,.75)!=1./24 ||
                Gait::quantizedTime(.025,24,.75)!=0. ||
                Gait::quantizedTime(.75,24,.75)!=.75)
                return fail("future-pack gait duration");
            HeldVariantGate gate;
            if (gate.sample(2,0,true)!=-1 || gate.sample(2,.033,true)!=-1 ||
                gate.sample(2,.066,true)!=2) return fail("wind entry confirmation");
            if (gate.sample(8,.08,true)!=2 || gate.sample(8,.15,true)!=2 ||
                gate.sample(8,.21,false)!=2 || gate.sample(8,.22,true)!=8)
                return fail("wind dwell and in-flight blend guard");
            for (int i=0;i<12;++i)
                if (gate.sample(i%2 ? 3 : 4,.23+i*.025,true)!=8)
                    return fail("rapid wind alternation accepted");
            if (gate.sample(-1,.6,true)!=8 || gate.sample(-1,.66,true)!=-1)
                return fail("wind stop confirmation");

            Companion natural;
            StubHost h;
            if (!natural.loadPack(pack, extras)) return fail("natural motion pack");
            natural.useContactClock=true;
            // The fixture may be invoked directly on an external root; choose
            // exactly the same profile resolver used by normal pack activation.
            natural.packGait=Gait::resolve(natural.pack, natural.pack.characterId=="dereqina");
            natural.host=&h; natural.start(h.now);
            natural.approachCursor=false;
            natural.nextLifeAt=natural.nextVisitAt=1e9;
            natural.lifeEnabled=false;
            const double eps=1e-6;
            int stable=0;
            for (int size : {144,216}) for (int hz : {30,60}) for (int dir : {-1,1}) {
                natural.widthPt=size;
                natural.position={700,natural.floorOrigin(natural.screen.visible),natural.panelW(),natural.panelH()};
                natural.enterState(PetState::Idle,"idle",h.now);
                natural.previousTime=h.now;
                natural.facingLeft=dir<0;
                if (!natural.planWalk(700+dir*420,natural.screen.visible,h.now)) return fail("natural gait plan");
                const double goal=*natural.walkGoal;
                natural.midWalkPaused=true;
                int ticks=0;
                while (natural.walking() && ++ticks < 1400) {
                    const auto before=natural.renderState.shown;
                    const int index=natural.renderState.shownIndex;
                    const double x=natural.position.x;
                    h.now+=1./hz;
                    natural.tick();
                    if (natural.renderState.shown==before && natural.renderState.shownIndex==index) {
                        ++stable;
                        if (std::abs(natural.position.x-x)>eps) {
                            std::fprintf(stderr,"same-frame movement %s %d size=%d hz=%d dir=%d: %.9f\n",
                                before->spec.id.c_str(),index,size,hz,dir,natural.position.x-x);
                            return fail("pose moved without a new source sample");
                        }
                    }
                }
                if (ticks>=1400 || std::abs(natural.position.x-goal)>eps) {
                    std::fprintf(stderr,"gait final %s size=%d hz=%d dir=%d ticks=%d x=%.8f goal=%.8f state=%d\n",
                        natural.pack.characterId.c_str(),size,hz,dir,ticks,natural.position.x,goal,int(natural.state));
                    return fail("natural gait final travel");
                }
            }
            if (!stable) return fail("no duplicate-pose samples tested");

            // Exercise the real wind images and controller with repeated
            // reversals, sustained motion, then a stop. The accepted group's
            // phase must follow the same absolute clock and a live fade cannot
            // be restarted. Pin clips here; asynchronous cold loading has its
            // own existing regressions.
            natural.widthPt=144;
            natural.position={650,400,natural.panelW(),natural.panelH()};
            natural.enterState(PetState::Idle,"idle",h.now);
            const auto wriggle=natural.pack.acquire("wriggle");
            if (wriggle->spec.id!="wriggle") return fail("natural wriggle images");
            const bool hasWind=natural.pack.hasClip("wind");
            const auto wind=hasWind ? natural.pack.acquire("wind") : wriggle;
            if (hasWind && wind->spec.id!="wind") return fail("natural wind images");
            if (hasWind) {
            Pt grip{natural.position.midX(),natural.position.midY()};
            natural.grab(grip);
            int switches=0, fades=0, briefFades=0;
            double lastSwitch=-1e9;
            bool sawWind=false, sawWriggleAfter=false;
            auto group=[&]() { return natural.renderState.shown && natural.renderState.shown->spec.id=="wind" ? natural.renderState.shownIndex/24 :
                natural.renderState.shown && natural.renderState.shown->spec.id=="wriggle" ? -1 : -2; };
            auto update=[&](Pt pointer) {
                const int before=group();
                const double beforeFade=natural.renderState.crossfadeElapsed;
                const auto previous=natural.renderState.prevShown;
                h.now+=1./30;
                natural.drag(pointer);
                natural.tick();
                int after=group();
                if (after>=-1 && before>=-1 && after!=before) {
                    ++switches;
                    if (h.now-lastSwitch<.11-1e-7 || !natural.renderState.prevShown) return false;
                    lastSwitch=h.now;
                    // Check the actual outgoing and incoming silhouette masks,
                    // not a role name or synthetic fixture.
                    int different=0,either=0;
                    for (int y=0;y<32;++y) for (int x=0;x<32;++x) {
                        double nx=(x+.5)/32.,ny=(y+.5)/32.;
                        bool a=natural.renderState.prevShown->alpha(natural.renderState.prevIndex,nx,ny,natural.renderState.prevFlip)>.1;
                        bool b=natural.renderState.shown->alpha(natural.renderState.shownIndex,nx,ny,natural.renderState.shownFlip)>.1;
                        either+=a||b; different+=a!=b;
                    }
                    const double duration=either==0 || double(different)/either>.22 ? .06 : .09;
                    if (std::abs(natural.renderState.crossfadeDuration-duration)>1e-7) return false;
                    if (duration==.06) ++briefFades;
                }
                if (previous && natural.renderState.prevShown &&
                    beforeFade + 1./30 < natural.renderState.crossfadeDuration-1e-7 &&
                    natural.renderState.crossfadeElapsed+1e-7<beforeFade) return false;
                if (natural.renderState.prevShown && after>=-1 && before!=after) ++fades;
                if (after>=0) sawWind=true;
                if (sawWind && after==-1) sawWriggleAfter=true;
                if (after>=-1) {
                    double t=h.now-natural.interaction.liftTime-Rules::kHeldPoseDelay;
                    double f=natural.pack.externalGrab ? t+.003 : std::min(t,2.4)+std::max(0.,t-2.4)*.36;
                    int period=after>=0 ? 24 : wriggle->spec.frames;
                    int index=std::max(after,0)*24+int(std::fmod(f*natural.renderState.shown->spec.fps,period));
                    if (natural.renderState.shownIndex!=index) return false;
                }
                return true;
            };
            for (int i=0;i<75;++i) {
                // Alternating large velocity, then steady right and left
                // drags are intentionally within one display.
                double x= i<24 ? grip.x+((i%2)?140:-140) :
                    i<48 ? grip.x-140+(i-24)*25 : grip.x+435-(i-48)*22;
                if (!update({x,grip.y+((i%6<3)?22:-22)})) return fail("held variant timing or phase");
            }
            double stopX=grip.x-137;
            for (int i=0;i<30;++i)
                if (!update({stopX,grip.y})) return fail("held wind stopping timing or phase");
            if (!sawWind || !sawWriggleAfter || switches==0 || switches>30)
                return fail("wind switching/stopping coverage");
            natural.release(1,{stopX,grip.y});
            std::printf("PASS real held sweep: %d variant changes; %d guarded fades (%d brief)\n",switches,fades,briefFades);
            }

            // A declared phase bank is exercised through the real shared controller
            // for every source phase at both flight heights, not an injected image.
            const auto originalFlight=natural.pack.acquire("flight");
            if(natural.pack.flightBridgeFor("wind",0)) {
                int routes=0;
                natural.widthPt=144;
                for(double height:{420.0,130.0}) for(int i=0;i<wind->spec.frames;++i) {
                    natural.enterState(PetState::Idle,"idle",h.now);
                    natural.renderState.prevShown.reset(); natural.renderState.crossfade=1;
                    natural.position={650,natural.floorOrigin(natural.screen.visible)+height,natural.panelW(),natural.panelH()};
                    natural.setSample(wind,i,false);
                    natural.dropToFloor(h.now,DropCause::Release);
                    if(natural.renderState.releaseBridge!="flight" || !natural.renderState.releaseBridgeClip ||
                       natural.renderState.shown!=natural.renderState.releaseBridgeClip || natural.renderState.shownIndex!=0)
                        return fail("authored flight route not selected");
                    natural.previousTime=h.now;
                    bool tail=false;
                    for(int tick=0;tick<20;++tick) {
                        if(natural.renderState.shown->spec.id!="flight")break;
                        if(natural.renderState.shownIndex==4) {
                            tail=natural.renderState.shown->images[4].px==originalFlight->images[4].px;
                            break;
                        }
                        h.now+=1./30; natural.tick();
                    }
                    if(!tail)return fail("authored flight route exact landing tail");
                    ++routes;
                }
                std::printf("PASS shared production flight routes: %d\n",routes);
            }

            // Verify the pure interpolation retains exact frame/anchor and
            // never marks the shelf before contact.
            DesktopLayout::Placement target{{450,600,144,156},true};
            DesktopLayout::SeatApproach approach{{420,475,144,156},"0",.18};
            auto begin=approach.at(target,0), middle=approach.at(target,.09), end=approach.at(target,.18);
            if (!(begin.frame==approach.from) || begin.inside || middle.inside ||
                std::abs(middle.frame.y-537.5)>eps || !(end.frame==target.frame) || !end.inside)
                return fail("seat approach contact timing");

            // A release whose sole touches the sill but whose hip is far
            // above it should approach smoothly, preserve exact settle frames
            // and end at the validated seat anchor. A small release remains immediate.
            natural.widthPt=216;
            ActivityWindow wide;
            wide.pid=4; wide.id=97; wide.bounds={200,360,900,280};
            wide.onScreen=true; wide.layer=0;
            h.wins={wide};
            natural.enterState(PetState::Idle,"idle",h.now);
            const double anchor=650;
            natural.position={anchor-natural.panelW()*natural.pack.manifest.sitXFrac,
                640-natural.panelH()*natural.pack.manifest.footYFrac,natural.panelW(),natural.panelH()};
            auto expected=natural.layout(natural.screen.visible).land(wide.bounds,anchor);
            if (!expected) return fail("large seat expected placement");
            const Rect unsnapped=natural.position;
            natural.interaction.dragged=true;
            natural.setSample(wriggle,3,false);
            if (!natural.tryPerch(natural.sitPoint(),std::nullopt,nullptr,Pt{anchor,640}) ||
                !natural.seatApproach || !(natural.position==unsnapped) ||
                natural.state!=PetState::SitDown) return fail("large sill release teleported");
            natural.interaction.dragged=false;
            natural.previousTime=h.now;
            h.now+=1./30; natural.tick();
            if (!(natural.position.y<unsnapped.y && natural.position.y>expected->frame.y) ||
                natural.insideShelf) return fail("large sill not approaching");
            for (int i=0;i<8;++i) {h.now+=1./30; natural.tick();}
            if (natural.seatApproach || !(natural.position==expected->frame))
                return fail("large sill final validated anchor");
            natural.enterState(PetState::Idle,"idle",h.now);
            natural.seat.reset();
            natural.position=expected->frame;
            natural.interaction.dragged=true;
            natural.setSample(wriggle,3,false);
            if (!natural.tryPerch(natural.sitPoint(),std::nullopt,nullptr,Pt{anchor,640}) ||
                natural.seatApproach || !(natural.position==expected->frame))
                return fail("small sill release changed");
            natural.interaction.dragged=false;

            // Regrab cancels an approach only after crossing the actual drag threshold.
            auto beginApproach=[&]() {
                natural.seat.reset();
                natural.enterState(PetState::Idle,"idle",h.now);
                natural.position=unsnapped;
                natural.interaction.dragged=true;
                natural.setSample(wriggle,3,false);
                bool ok=natural.tryPerch(natural.sitPoint(),std::nullopt,nullptr,Pt{anchor,640});
                natural.interaction.dragged=false;
                natural.previousTime=h.now;
                return ok && natural.seatApproach.has_value();
            };
            if (!beginApproach()) return fail("regrab approach setup");
            Pt hold{natural.position.midX(),natural.position.midY()};
            natural.grab(hold);
            h.now+=1./30; natural.tick();
            if (!natural.seatApproach || !(natural.position==unsnapped)) return fail("stationary regrab moved");
            natural.drag({hold.x+30,hold.y+45});
            if (natural.seatApproach || natural.seat) return fail("regrab retained stale seat");
            natural.release(1,{hold.x+30,hold.y+45});
            if (!beginApproach()) return fail("lost support setup");
            h.wins.clear();
            h.now+=1./30; natural.tick();
            if (!(natural.position==unsnapped)) return fail("moved toward invalid support");
            for (int i=0;i<12;++i) {h.now+=1./30; natural.tick();}
            if (natural.seatApproach || natural.seat || !natural.drop ||
                natural.drop->cause!=DropCause::LostSupport) return fail("support deletion not routed to floor");
            h.wins={wide};
            if (!beginApproach()) return fail("safety setup");
            natural.applyProtection(true,h.now,true);
            if (natural.seatApproach || natural.seat || h.visible) return fail("hidden approach not cancelled");
            natural.applyProtection(false,h.now,true);
            if (!h.visible || !natural.drop || natural.seat) return fail("restored approach retained stale anchor");
            h.wins.clear();

            natural.widthPt=216;
            natural.position={480,700,natural.panelW(),natural.panelH()};
            natural.enterState(PetState::Idle,"idle",h.now);
            natural.setSample(natural.pack.acquire("rise"),31,false);
            natural.dropToFloor(h.now,DropCause::Departure);
            if (!natural.drop || !natural.drop->relaxedDeparture) return fail("high departure not selected");
            auto plan=*natural.drop;
            if (plan.pose(.2*plan.contactTime())<28 || std::abs(plan.pose(plan.contactTime())-plan.contactPose)>eps ||
                plan.pose(plan.contactTime()+plan.compression)>plan.contactPose ||
                std::abs(plan.remaining(plan.contactTime()))>eps)
                return fail("high departure contact pose");
            natural.position.y=natural.floorOrigin(natural.screen.visible)+100;
            natural.setSample(natural.pack.acquire("rise"),31,false);
            natural.dropToFloor(h.now,DropCause::Departure);
            if (!natural.drop || natural.drop->relaxedDeparture) return fail("low departure altered");
            natural.position.y=700;
            natural.setSample(natural.pack.acquire("rise"),31,false);
            natural.dropToFloor(h.now,DropCause::Release);
            if (!natural.drop || natural.drop->relaxedDeparture) return fail("manual release altered");

            std::printf("PASS natural motion %s: %d unchanged-pose ticks, timed gate, seat and departure\n",
                natural.pack.characterId.c_str(), stable);
        }
        Companion seat;
        StubHost seatHost;
        if (!seat.loadPack(pack, extras)) return fail("perch speech pack");
        seat.host = &seatHost;
        seat.start(seatHost.now);
        ActivityWindow sill;
        sill.pid = 3;
        sill.id = 7;
        sill.bounds = {200, 360, 640, 280};
        sill.onScreen = true;
        sill.layer = 0;
        seatHost.wins = {sill};
        seat.approachCursor=false;
        seat.nextLifeAt=seat.nextVisitAt=1e9;
        seat.stayOnSill=true;
        for (int hz : {30, 60}) {
            const double start = seat.previousTime = seatHost.now;
            seat.enterState(PetState::Action, "look", start);
            for (int t = 1; t < hz; ++t) {
                seatHost.now = start + double(t) / hz + (t % 3 ? -.002 : .002);
                seat.tick();
                if (seat.renderState.shownIndex != t * 15 / hz) return fail("uneven action cadence");
            }
            // A different clip can present the same frame number and blend.
            seat.setSample(seat.pack.acquire("idle"), seat.renderState.shownIndex, false);
            seatHost.redraws = 0;
            seatHost.now += .001;
            seat.tick();
            if (seat.renderState.shown->spec.id != "look" || !seatHost.redraws) return fail("missed clip change");
            seatHost.redraws = 0;
            seatHost.now += .001;
            seat.tick();
            if (seatHost.redraws) return fail("unchanged sample redrawn");
        }
        seat.enterState(PetState::Idle, "idle", seatHost.now);
        int trials=0, warped=0;
        bool calibrated=false;
        std::set<int> perches;
        for(auto name:{"wriggle","wind"}){
            if(std::string(name)=="wind" && !seat.pack.hasClip("wind")) continue;
            auto& seq=seat.pack.clip(name);
            int n=seq.spec.frames;
            if(n!=(std::string(name)=="wind"?240:24)) return fail("frame count");
            for(int phase=0;phase<n;phase++){
           if (!exhaustive && n==24 && phase!=0 && phase!=10 && phase!=23) continue;
           if (!exhaustive && n==240 && phase%24!=12 && phase!=106 && phase!=107) continue;
        Pt seatFrom{seat.position.midX(), seat.position.midY()};
        seat.grab(seatFrom);
        double targetX = (trials%2 ? 635 : 420);
        double targetY = 640 - seat.panelH() * seat.pack.manifest.seatYFrac;
        Pt grabOffset{seatFrom.x - seat.position.x, seatFrom.y - seat.position.y};
        Pt seatPointer{targetX - seat.panelW() * seat.pack.manifest.sitXFrac + grabOffset.x,
                       targetY + grabOffset.y};
        seat.drag(seatPointer);
        seatHost.now += 0.05;
        seat.tick();
                if(trials==0) {
                    std::set<int> seen;
                    for(int i=0;i<140;++i) {
                        seatHost.now+=1./60;seat.tick();
                        if(seat.renderState.shown && seat.renderState.shown->spec.id=="wriggle") seen.insert(seat.renderState.shownIndex);
                    }
                    printf("held unique frames %zu\n",seen.size());
                    if(seen.size()!=24)return fail("held incomplete");
                }
                seat.setSample(seat.pack.acquire(name),phase,false);
                seat.release(1,seatPointer);
                if (seat.pack.releasePoseFor(name,phase).enabled) calibrated=true;
                if (seat.renderState.releasePose.enabled) {
                    if (seat.releasePoseStrength()<0.999 || seat.renderState.prevShown) return fail("release warp activation");
                    ++warped;
                }
                int ix=0;
                for(int t=0;t<165;++t){
                    if(!seat.renderState.shown)return fail("empty shown");
                    auto id=seat.renderState.shown->spec.id;
                    int j=seat.renderState.shownIndex;
                    if(t==0 && !(id=="settle" && j==0)){printf("trial %d %s %d %d state%d\n",trials,id.c_str(),j,t,int(seat.state));return fail("first pose");}
                    if(id=="perch"){perches.insert(j);break;}
                    if (j != t / 4) return fail("uneven settle/sit cadence");
                    if(id!=(j<9?"settle":"sit") || (j!=ix && j!=ix+1)) {
                        printf("phase %d tick %d %s/%d expected after %d\n",phase,t,id.c_str(),j,ix);return fail("sequence");
                    }
                    ix=j;
                    if(t<14 && t%4==0) {Canvas cv;seat.render(cv);if(cv.px.empty())return fail("render");
                       if(t>=12 && seat.releasePoseStrength()!=0) {printf("t=%d clipTime=%.15f strength=%.15f\n",t,seat.clipTime,seat.releasePoseStrength());return fail("warp not zero at 200ms");}
                    }
                    seatHost.now+=1./60;seat.tick();
                }
                if(ix!=35 || seat.state!=PetState::Perched)return fail("perch state");
                if (seat.releasePoseStrength()!=0) return fail("release warp escaped settle");
                trials++;
            }
        }
        if (seat.pack.externalGrab) {
            for (double fade : {.25,.75}) for (bool wind : {false,true}) {
                if (wind && !seat.pack.hasClip("wind")) continue;
                Pt from{seat.position.midX(),seat.position.midY()}; seat.grab(from);
                const double x=seat.sitPoint().x<520?635:420;
                Pt pointer{x-seat.panelW()*seat.pack.manifest.sitXFrac+seat.interaction.held->x,
                           640-seat.panelH()*seat.pack.manifest.seatYFrac+seat.interaction.held->y};
                seat.drag(pointer);
                const auto a=seat.pack.acquire(wind?"wind":"wriggle"), b=seat.pack.acquire(wind?"wriggle":"wind");
                const int ia=wind?7*24+12:12, ib=wind?12:7*24+12;
                seat.setSample(a,ia,false); seat.renderState.prevShown=b;seat.renderState.prevIndex=ib;seat.renderState.prevFlip=false;
                seat.renderState.crossfade=fade;seat.renderState.crossfadeDuration=.09;seat.renderState.crossfadeElapsed=.09*fade;
                auto expected=seat.pack.releasePoseFor(fade<.5?b->spec.id:a->spec.id,fade<.5?ib:ia);
                seat.release(1,pointer);
                if(seat.state!=PetState::SitDown || seat.renderState.prevShown || seat.renderState.releasePose.enabled!=expected.enabled) { fprintf(stderr,"blend fade=%g wind=%d state=%d previous=%d expected=%d actual=%d held=%d position=(%g,%g) pointer=(%g,%g)\n",fade,wind,int(seat.state),bool(seat.renderState.prevShown),expected.enabled,seat.renderState.releasePose.enabled,bool(seat.interaction.held),seat.position.x,seat.position.y,pointer.x,pointer.y); return fail("blended release dominant sample"); }
                for(size_t i=0;i<4;i++) if(std::abs(seat.renderState.releasePose.bands[i].x-expected.bands[i].x)>1e-9 || std::abs(seat.renderState.releasePose.bands[i].y-expected.bands[i].y)>1e-9) return fail("blended release exact calibration");
                for(int t=0;t<165 && seat.state!=PetState::Perched;++t){seatHost.now+=1./60;seat.tick();}
                if(seat.state!=PetState::Perched) return fail("blended release reaches perch");
            }
            puts("PASS four in-blend releases use exact dominant samples");
        }
        printf("%s PASS %d release phases, settle/0..8 sit/9..35 perch/",seat.pack.characterId.c_str(),trials);
        for(auto i:perches) printf("%d ",i);
        printf(" warped=%d\n",warped);
        if (calibrated && !warped) return fail("no eligible warp");
        std::filesystem::remove_all(scratch);
        return 0;
}
