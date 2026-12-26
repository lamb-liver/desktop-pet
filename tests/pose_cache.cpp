#include "../shared/sprite_pose.hpp"
#include <cassert>
#include <cstdio>

static void check(PetPack& pack) {
    std::weak_ptr<const LoadedClip> outgoing;
    {
        SpritePose pose{pack.acquire("walk"), pack.acquire("stop"), 4, 2, false, true, .4, {}};
        outgoing = pose.previous;
        assert(pose.current->spec.id == "walk" && pose.previous->spec.id == "stop");
        Canvas a, b;
        a.resize(144, 173);
        b.resize(144, 173);
        a.clear();
        b.clear();
        pose.draw(a);
        std::vector<double> alpha;
        for (int i = 0; i < 32; ++i)
            for (int j = 0; j < 32; ++j)
                alpha.push_back(pose.alpha(i/32., j/32.));
        assert(*std::max_element(alpha.begin(), alpha.end()) > 0);
        pack.setActiveClip("perch");
        for (auto id : {"look","perch","sit","rise","start","stretch"}) {
            pack.prefetch(id);
            assert(pack.cachedClipCount() <= pack.maxCachedClips);
        }
        pack.trimCache();
        assert(pack.cachedClipCount() == 2);
        assert(pack.acquire("missing") == pack.acquire("idle"));
        pose.draw(b);
        assert(a.px == b.px);
        for (int i = 0; i < 32; ++i)
            for (int j = 0; j < 32; ++j)
                assert(pose.alpha(i/32., j/32.) == alpha[i*32+j]);
        assert(!outgoing.expired());
    }
    assert(outgoing.expired());
}

int main(int argc, char** argv) {
    assert(argc == 4);
    PetPack pack, other;
    assert(pack.load(argv[1], argv[2]));
    check(pack);
    const std::string path = argv[3];
    assert(other.load(path, path + "/Extras"));
    auto old = pack.acquire("walk");
    pack.adopt(other);
    assert(old->images.at(0).h == 312);
    assert(pack.acquire("walk")->images.at(0).h == 346);
    check(pack);
    puts("PASS both packs: eviction, trim, fallback, blend, hit testing and ownership");
}
