#include "../shared/panel_frame.hpp"
#include <cassert>
#include <cstdio>

static void check(PetPack& pack,int expected) {
    auto settle=pack.acquire("settle");
    assert(settle->spec.id=="settle" && settle->images.size()==9);
    int activated=0;
    for(auto id:{"wriggle","wind"}) {
        auto clip=pack.acquire(id);
        assert(clip->spec.id==id);
        for(int phase=0;phase<clip->spec.frames;++phase) {
            auto pose=pack.releasePoseFor(id,phase);
            auto fit=fitReleasePose(clip->images[phase],settle->decodeAll());
            assert(fit.enabled==pose.enabled);
            if(pose.enabled) {
                ++activated;
                for(int i=0;i<4;++i) {
                    assert(fit.bands[i].x==pose.bands[i].x && fit.bands[i].y==pose.bands[i].y);
                }
                // Dynamic single-frame transformation must not be cached as a static PanelStamp.
                SpritePose frame{settle,{},0,0,false,false,1,{},pose,1};
                PanelFrame panel{frame,144,settle->spec.height/2,false,false,.3,{}, "",0,0,0,0,0,0};
                assert(!panel.stamp());
                Canvas a,b; a.resize(144,panel.height); b.resize(144,panel.height);
                frame.releaseStrength=ReleasePoseOffset::strength(.20);
                frame.index=3;
                frame.draw(a);
                b.blitSprite(settle->displayImage(3, b.w, b.h, true),false,1,false,{});
                assert(a.px==b.px);
                assert(ReleasePoseOffset::strength(.20)==0);
            }
        }
    }
    assert(activated==expected);
    assert(!pack.releasePoseFor("wind",-1).enabled && !pack.releasePoseFor("wind",240).enabled);
    printf("PASS %s: 264 calibrated phases, %d offsets; 200 ms returns to original pixels\n",pack.characterId.c_str(),activated);
}
int main(int argc,char** argv) {
    assert(argc==4);
    PetPack builtin,fio;
    assert(builtin.load(argv[1],argv[2]));
    assert(fio.load(argv[3],argv[2]));
    check(builtin,230);check(fio,257);
}
