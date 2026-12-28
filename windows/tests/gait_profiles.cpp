#include "../../shared/gait_profiles.hpp"
#include <cassert>
#include <cstdio>

int main(int argc, char** argv) {
    assert(argc == 4);
    PetPack pack;
    assert(pack.load(argv[1], argv[2]));
    assert(Gait::resolve(pack, true) == &Gait::dereqina);
    assert(!Gait::resolve(pack, false));
    pack.characterId = "other";
    assert(!Gait::resolve(pack, true));
    pack.characterId = "dereqina";
    pack.manifest.frameHeight = 346;
    assert(!Gait::resolve(pack, true));
    pack.manifest.frameHeight = 312;
    const std::string path = argv[3];
    PetPack imported;
    assert(imported.load(path, path + "/Extras"));
    pack.adopt(imported);
    assert(Gait::resolve(pack, false) == &Gait::phoenix);
    assert(!Gait::resolve(pack, true));
    pack.characterId = "unrelated";
    assert(!Gait::resolve(pack, false));
    pack.characterId = "phoenix-fantasy";
    pack.characterVersion = "future";
    assert(Gait::resolve(pack, false) == &Gait::phoenix); // same actual gait, not version gating
    pack.manifest.walkSourceSpeedPxPerSecond = 100;
    assert(!Gait::resolve(pack, false)); // explicit measured pack speed wins
    pack.manifest.walkSourceSpeedPxPerSecond = 0;
    pack.characterVersion = "0.10.0";
    assert(Gait::resolve(pack, false) == &Gait::phoenix);
    pack.characterVersion = "0.10.1";
    assert(Gait::resolve(pack, false) == &Gait::phoenix);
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
