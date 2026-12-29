#include "../../shared/gait_profiles.hpp"
#include <cassert>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <chrono>

int main(int argc, char** argv) {
    assert(argc == 4);
    PetPack pack;
    assert(pack.load(argv[1], argv[2]));
    assert(pack.gaitContact && Gait::resolve(pack,true)==&*pack.gaitContact);
    assert(std::abs(pack.gaitContact->speed-Gait::dereqina.speed)<1e-9);
    pack.characterId="future-role";
    assert(Gait::resolve(pack,false)==&*pack.gaitContact);
    const std::string path=argv[3];
    PetPack imported;
    assert(imported.load(path,path+"/Extras"));
    pack.adopt(imported);
    assert(pack.gaitContact && Gait::resolve(pack,false)==&*pack.gaitContact);
    assert(std::abs(pack.gaitContact->speed-Gait::phoenix.speed)<1e-9);
    pack.characterId="unrelated";
    assert(Gait::resolve(pack,false)==&*pack.gaitContact);
    pack.characterVersion="future";
    auto flight=pack.acquire("flight");
    auto stride=size_t(flight->spec.maskWidth)*flight->spec.maskHeight;
    for(int i=0;i<240;++i) {
        auto bridge=pack.flightBridgeFor("wind",i);
        assert(bridge && bridge->spec.id=="flight" && bridge->spec.frames==flight->spec.frames);
        assert(bridge->images[4].px==flight->images[4].px);
        assert(std::equal(bridge->mask.begin()+4*stride,bridge->mask.end(),flight->mask.begin()+4*stride));
        assert(bridge->images[0].px != flight->images[0].px);
    }
    assert(!pack.flightBridgeFor("wind",-1) && !pack.flightBridgeFor("wind",240) && !pack.flightBridgeFor("wriggle",2));
    pack.manifest.walkSourceSpeedPxPerSecond=100;
    assert(!Gait::resolve(pack,false)); // explicit measured pack speed wins
    pack.manifest.walkSourceSpeedPxPerSecond=0;
    assert(Gait::resolve(pack,false)==&*pack.gaitContact);
    namespace fs=std::filesystem;
    auto temp=fs::temp_directory_path()/("pet-future-"+std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()));
    struct Cleanup{fs::path path;~Cleanup(){std::error_code ec;fs::remove_all(path,ec);}} cleanup{temp};
    fs::copy(fs::u8path(path),temp,fs::copy_options::recursive);
    auto readText=[](const fs::path& file){std::ifstream in(file,std::ios::binary);return std::string(std::istreambuf_iterator<char>(in),{});};
    auto writeText=[](const fs::path& file,const std::string& text){std::ofstream out(file,std::ios::binary);out<<text;};
    auto metadata=readText(temp/"character.json");
    auto id=metadata.find("phoenix-fantasy");assert(id!=std::string::npos);
    metadata.replace(id,std::string("phoenix-fantasy").size(),"future-role-compatibility");
    writeText(temp/"character.json",metadata);
    auto profile=readText(temp/"Extras/release-pose.json");
    auto vers=profile.find("\"version\":1");assert(vers!=std::string::npos);
    profile.replace(vers,11,"\"version\":2");
    writeText(temp/"Extras/release-pose.json",profile);
    {
        PetPack future;
        assert(future.load(temp.u8string(),(temp/"Extras").u8string()));
        assert(future.characterId=="future-role-compatibility" && future.gaitContact);
        assert(future.releasePoseFor("wind",107).enabled && future.flightBridgeFor("wind",17));
    }
    auto manifest=readText(temp/"Extras/manifest.json");
    auto key=manifest.find("\"sourceDigest\"");assert(key!=std::string::npos);
    auto begin=manifest.find('"',manifest.find(':',key));assert(begin!=std::string::npos);
    manifest.replace(begin+1,64,std::string(64,'0'));
    writeText(temp/"Extras/manifest.json",manifest);
    {
        PetPack future;
        assert(future.load(temp.u8string(),(temp/"Extras").u8string()));
        assert(!future.flightBridgeFor("wind",17) && future.assetWarning.find("flightBridges")!=std::string::npos);
    }
    assert(touchDialogueKey(148./288, 1-84./346, false, pack) == "face");
    assert(touchDialogueKey(115./288, 1-135./346, true, pack) == "face");
    assert(touchDialogueKey(145./288, 1-53./346, false, pack) == "head");
    pack.manifest.fps = 30;
    assert(!Gait::resolve(pack, false));

    for (double fps : {12., 15., 24., 30.}) {
        assert(Gait::frame(1/fps - .002, fps) == 1);
        assert(Gait::frame(1/fps - .004, fps) == 0);
    }
    assert(Gait::turnStopDelta(0, 1./30) == 1./30);
    assert(Gait::turnStopDelta(.8, .11) == .11);
    for (double dt : {1./60, 1./30, .046}) {
        for (int first = 0; first <= 9; ++first) {
            double time = first / Gait::fps;
            int ticks = 0;
            while (time < 18 / Gait::fps) {
                const double next = time + Gait::turnStopDelta(time, dt);
                assert(next >= time + dt && Gait::frame(next) <= Gait::frame(time) + 1);
                time = next;
                ++ticks;
            }
            assert(ticks * dt < (18 - first) / Gait::fps);
        }
    }
    for (const auto* p : {&Gait::dereqina, &Gait::phoenix}) {
        for (bool left : {false, true}) {
            const auto plan = Gait::plan(p, p->speed, 1, 3.6*p->speed, 1000, left);
            assert(plan.cycles == 4);
            assert(std::abs(plan.start + plan.span + p->braking(10,left) - plan.total) < 1e-8);
            double elapsed = 0;
            for (int i = 0; i < 36; ++i) {
                auto step = Gait::advance(*p, elapsed, 1./30, 2, left);
                assert(step.sample == (i+1)/2);
                assert(Gait::late(step.sample) == (step.sample%9 >= 6));
                assert(step.distance == p->distance(step.sample, left));
                elapsed = step.elapsed;
            }
            for (int tick = 1; tick < 36; ++tick) {
                const double jitter = tick % 4 < 2 ? -.002 : .002;
                const auto s = Gait::advance(*p, 0, tick/30. + jitter, 2, left);
                assert(s.sample == tick/2 && s.distance == p->distance(tick/2, left));
                assert(s.elapsed == tick/30. + jitter);
            }
            const auto end = Gait::advance(*p, elapsed, .2, 2, left);
            assert(end.sample == 18 && std::abs(end.distance-p->speed*1.2)<1e-8);
            for (int i=0; i<18; ++i) {
                auto b = Gait::brake(*p, i, left, true);
                assert(b.align == (i%9>0 && i%9<6));
                assert(!Gait::brake(*p, i, left, false).align);
                assert(b.pose>=0 && b.pose<=9);
            }
        }
    }
    assert(Gait::displacement(nullptr, "start", 41, true) == gaitTravel("start", 41));
    puts("PASS gait profiles and fallback");
}
