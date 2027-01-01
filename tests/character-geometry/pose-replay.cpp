// Compile against either side of a refactor with -fno-access-control.
// Write raw pixels and sampled hit coverage for byte-for-byte comparison.
#include "companion.hpp"
#include "draw.hpp"
#include <fstream>
#include <iostream>

int main(int argc, char** argv) {
    if (argc != 2) return 2;
    std::ofstream out(argv[1], std::ios::binary);
    int count = 0;
    for (bool fio : {false, true}) {
        Companion p;
        std::string dir = fio ? "packs/phoenix-fantasy" : "macos/pack";
        if (!p.pack.load(dir, fio ? dir+"/Extras" : "macos/Extras")) return 3;
        p.screen.scale = 1.25;
        p.screen.visible = {0,0,1920,1080};
        Canvas canvas;
        for (auto id : {"walk","rightwalk","stop","sit","perch","rise","wriggle","wind","settle","flight"}) {
            p.facingLeft = true;
            p.enterState(PetState::Action, id, 0);
            if (!p.renderState.shown || p.renderState.shown->spec.id != id) return 4;
            for (int w : {108,144,216}) for (int variant=0;variant<3;++variant) {
                p.widthPt=w;
                p.position={300,200,p.panelW(),p.panelH()};
                p.renderState.shownIndex=(p.renderState.shown->spec.frames-1)*variant/2;
                p.renderState.crossfade=variant*.5;
                p.renderState.shownFlip=variant==1;
                p.interaction.dragTilt=variant==1 ? -5.5 : 0;
                p.render(canvas);
                out.write(reinterpret_cast<const char*>(canvas.px.data()),canvas.px.size());
                for (int i=0;i<32;i++) for (int j=0;j<32;j++) {
                    double a=p.visibleAlpha({i*p.position.w/32.,j*p.position.h/32.});
                    out.write(reinterpret_cast<const char*>(&a),sizeof(a));
                }
                ++count;
            }
        }
    }
    out.close();
    std::cout << count << " rendered frames and " << count*1024 << " alpha samples\n";
    return out && count==180 ? 0 : 5;
}
