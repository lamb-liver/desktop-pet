#include <set>
#include "companion.hpp"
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
                if (seat.shownIndex != t * 15 / hz) return fail("uneven action cadence");
            }
            // A different clip can present the same frame number and blend.
            seat.setSample(seat.pack.acquire("idle"), seat.shownIndex, false);
            seatHost.redraws = 0;
            seatHost.now += .001;
            seat.tick();
            if (seat.shown->spec.id != "look" || !seatHost.redraws) return fail("missed clip change");
            seatHost.redraws = 0;
            seatHost.now += .001;
            seat.tick();
            if (seatHost.redraws) return fail("unchanged sample redrawn");
        }
        seat.enterState(PetState::Idle, "idle", seatHost.now);
        int trials=0, warped=0;
        std::set<int> perches;
        for(auto name:{"wriggle","wind"}){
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
                        if(seat.shown && seat.shown->spec.id=="wriggle") seen.insert(seat.shownIndex);
                    }
                    printf("held unique frames %zu\n",seen.size());
                    if(seen.size()!=24)return fail("held incomplete");
                }
                seat.setSample(seat.pack.acquire(name),phase,false);
                seat.release(1,seatPointer);
                if (seat.releasePose.enabled) {
                    if (seat.releasePoseStrength()<0.999 || seat.prevShown) return fail("release warp activation");
                    ++warped;
                }
                int ix=0;
                for(int t=0;t<165;++t){
                    if(!seat.shown)return fail("empty shown");
                    auto id=seat.shown->spec.id;
                    int j=seat.shownIndex;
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
                Pt from{seat.position.midX(),seat.position.midY()}; seat.grab(from);
                const double x=seat.sitPoint().x<520?635:420;
                Pt pointer{x-seat.panelW()*seat.pack.manifest.sitXFrac+seat.held->x,
                           640-seat.panelH()*seat.pack.manifest.seatYFrac+seat.held->y};
                seat.drag(pointer);
                const auto a=seat.pack.acquire(wind?"wind":"wriggle"), b=seat.pack.acquire(wind?"wriggle":"wind");
                const int ia=wind?7*24+12:12, ib=wind?12:7*24+12;
                seat.setSample(a,ia,false); seat.prevShown=b;seat.prevIndex=ib;seat.prevFlip=false;
                seat.crossfade=fade;seat.crossfadeDuration=.09;seat.crossfadeElapsed=.09*fade;
                auto expected=seat.pack.releasePoseFor(fade<.5?b->spec.id:a->spec.id,fade<.5?ib:ia);
                seat.release(1,pointer);
                if(seat.state!=PetState::SitDown || seat.prevShown || seat.releasePose.enabled!=expected.enabled) { fprintf(stderr,"blend fade=%g wind=%d state=%d previous=%d expected=%d actual=%d held=%d position=(%g,%g) pointer=(%g,%g)\n",fade,wind,int(seat.state),bool(seat.prevShown),expected.enabled,seat.releasePose.enabled,bool(seat.held),seat.position.x,seat.position.y,pointer.x,pointer.y); return fail("blended release dominant sample"); }
                for(size_t i=0;i<4;i++) if(std::abs(seat.releasePose.bands[i].x-expected.bands[i].x)>1e-9 || std::abs(seat.releasePose.bands[i].y-expected.bands[i].y)>1e-9) return fail("blended release exact calibration");
                for(int t=0;t<165 && seat.state!=PetState::Perched;++t){seatHost.now+=1./60;seat.tick();}
                if(seat.state!=PetState::Perched) return fail("blended release reaches perch");
            }
            puts("PASS four in-blend releases use exact dominant samples");
        }
        printf("%s PASS %d release phases, settle/0..8 sit/9..35 perch/",seat.pack.characterId.c_str(),trials);
        for(auto i:perches) printf("%d ",i);
        printf(" warped=%d\n",warped);
        if (!warped) return fail("no eligible warp");
        std::filesystem::remove_all(scratch);
        return 0;
}
