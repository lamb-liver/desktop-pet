#pragma once
#include "contact_clock.hpp"
#include "pack.hpp"

namespace Gait {
inline constexpr Profile dereqina{
    defaultSpeed,
    {{0,7,14.5,21,27.5,34,41,47,54}, {0,7,12.5,18,22.5,25.5,29,31.5,33,34,34.5}},
    {{0,7,14,21,27.5,34,40.5,47,53.5}, {0,7,12.5,18,22.5,25.5,29,31,33,34,34}}
};

// FIO-01 contact-c48806ae2aac. Shoe edges sampled at y=333.
inline constexpr double fioFrame = 118.9954 / 18.;
inline constexpr Profile phoenix{
    fioFrame * fps,
    {{0,6.5,13,20,26,33,39.5,46,53}, {0,6,12,17,21,24.5,28,30,31.5,33,5*fioFrame}},
    {{0,6,13,19.5,26,33,39.5,46,52.5}, {0,6,12,17,21,24.5,27.5,30,31.5,32.5,5*fioFrame}}
};

// Immutable static storage, independent of the decoded clip cache.
inline const Profile* resolve(const PetPack& pack, bool builtin) {
    const auto& m = pack.manifest;
    // An author-supplied measured speed takes precedence. Legacy measured contacts
    // are only usable for the exact effective PNG/mask bytes they calibrated.
    if (m.walkSourceSpeedPxPerSecond > 0 || m.fps != fps || !pack.hasRightGait()) return nullptr;
    if (pack.gaitContact) return &*pack.gaitContact;
    if (m.frameWidth != 288) return nullptr;
    if (!pack.matchesGait("start",24,false) || !pack.matchesGait("rightstart",24,false) ||
        !pack.matchesGait("walk",18,true) || !pack.matchesGait("rightwalk",18,true) ||
        !pack.matchesGait("stop",18,false) || !pack.matchesGait("rightstop",18,false)) return nullptr;
    // ID and provenance constrain the scope of old measurements. They never
    // grant a profile by themselves or decide whether a pack may be loaded.
    struct Calibration {
        bool bundled;
        const char* owner;
        int height;
        const char* digest;
        const Profile* profile;
    };
    static constexpr Calibration legacy[] = {
        {true, "dereqina", 312, "29a38367b534457f54693048d1f9ad98b7a62b1683cab8b33232263d40959fa0", &dereqina},
        {false, "phoenix-fantasy", 346, "64d79faf5a158ec86525422d3841f77919114e6e7ac7a9fa0802cbad12235958", &phoenix}
    };
    for (const auto& entry : legacy) {
        if (builtin != entry.bundled || pack.characterId != entry.owner || m.frameHeight != entry.height) continue;
        if (pack.clipSourceDigest({"start","rightstart","walk","rightwalk","stop","rightstop"}) == entry.digest)
            return entry.profile;
    }
    return nullptr;
}
} // namespace Gait
