#pragma once
#include "geom.hpp"
#include <array>

// Release-only, single-sprite inverse warp. Offsets are normalized in
// top-down coordinates; no image crossfade or stored sprite changes.
struct ReleasePoseOffset {
    std::array<Pt, 4> bands{};
    bool enabled = false;
    static double strength(double elapsed);
    void inverse(double& x, double& yUp, double weight) const;
};
