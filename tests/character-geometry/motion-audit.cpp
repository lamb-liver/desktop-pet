#include "pack.hpp"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <filesystem>

// Alpha silhouette change as a fraction of the union. Does not estimate joints.
static double change(const RgbaImage& a,const RgbaImage& b) {
    double diff=0,total=0;
    for(size_t k=3;k<a.px.size();k+=4) {
        diff+=std::abs(int(a.px[k])-b.px.at(k));
        total+=std::max(a.px[k],b.px[k]);
    }
    return 100*diff/std::max(1.,total);
}
static void track(const LoadedClip& c,int first,int count,bool loop) {
    std::vector<double> delta;
    int worst=0;
    double peak=-1,lo=1e9,hi=0;
    for(int i=0;i<count;i++) {
        auto& f=c.images.at(first+i);
        int top=f.h;
        for(int y=0;y<top;y++) for(int x=0;x<f.w;x++)
            if(f.px[4*(y*f.w+x)+3]>127) {top=y; break;}
        lo=std::min(lo,double(top));hi=std::max(hi,double(top));
        if(!i) continue;
        double v=change(c.images.at(first+i-1),f);
        if(v>peak){peak=v;worst=i;}
        delta.push_back(v);
    }
    std::sort(delta.begin(),delta.end());
    double seam=loop?change(c.images.at(first+count-1),c.images.at(first)):-1;
    printf("%s[%d] n=%d median=%.2f peak=%.2f@%d seam=%.2f topRange=%.0f\n",
        c.spec.id.c_str(),first,count,delta.at(delta.size()/2),peak,first+worst,seam,hi-lo);
}
int main(int argc,char** argv){
    PetPack pack;
    const bool fio=argc==2 && std::string(argv[1])=="--fio";
    const std::string root = std::filesystem::exists("phoenix-fantasy/manifest.json")
        ? "phoenix-fantasy" : "packs/phoenix-fantasy";
    if(!pack.load(fio?root:"macos/pack",fio?root+"/Extras":"macos/Extras") ||
       pack.specCount()!=(fio?26:29)) return 1;
    for(auto& spec:pack.manifest.clips) {
        if(spec.id=="wind") continue;
        auto& c=pack.clip(spec.id);
        if(c.images.size()>1) track(c,0,int(c.images.size()),c.spec.loop);
    }
    for(auto id:{"boot","leftboot","wriggle","flight","settle","rightwalk","rightstart","rightstop","gaze","breath","nuzzle","swing","seatpat","tilt","seattilt","twirl"}) {
        if(!pack.hasClip(id) || std::any_of(pack.manifest.clips.begin(),pack.manifest.clips.end(),
            [&](const auto& spec){return spec.id==id;})) continue;
        auto& c=pack.clip(id);
        track(c,0,int(c.images.size()),c.spec.loop);
    }
    auto& w=pack.clip("wind");
    for(int k=0;k<10;k++) track(w,k*24,24,true);
    for(auto names:{std::pair{"start","walk"},{"walk","stop"},{"rightstart","rightwalk"},
                    {"rightwalk","rightstop"},{"sit","perch"},{"perch","rise"}}) {
        auto end=pack.clip(names.first).images.back();
        printf("%s -> %s %.2f\n",names.first,names.second,change(end,pack.clip(names.second).images.front()));
    }
    const auto flight = pack.acquire("flight");
    for (auto id : {"wriggle", "wind"}) {
        const auto held = pack.acquire(id);
        std::vector<double> gaps;
        for (const auto& frame : held->images) gaps.push_back(change(frame, flight->images.front()));
        const auto peak = std::max_element(gaps.begin(), gaps.end()) - gaps.begin();
        std::sort(gaps.begin(), gaps.end());
        printf("%s -> flight/0 n=%zu min=%.2f upperMedian=%.2f peak=%.2f@%td\n",
               id, gaps.size(), gaps.front(), gaps[gaps.size()/2], gaps.back(), peak);
    }
    const auto rise = pack.acquire("rise");
    for (int i = 23; i <= 28; ++i)
        printf("flight/17 -> rise/%d %.2f\n", i, change(flight->images.at(17), rise->images.at(i)));
    const auto sit = pack.acquire("sit");
    printf("settle/8 -> sit/9 %.2f\n", change(pack.acquire("settle")->images.at(8), sit->images.at(9)));
    printf("rise/35 -> sit/0 %.2f\n", change(rise->images.at(35), sit->images.front()));
}
