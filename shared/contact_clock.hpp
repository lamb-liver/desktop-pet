#pragma once
#include "physics.hpp"
#include <algorithm>
#include <array>
#include <cmath>

// Pure contact timing. Distances are source pixels until the caller scales
// them to the desktop. Profiles are selected once per pack activation.
namespace Gait {
constexpr double fps = 15.;
constexpr int halfCycle = 9;
constexpr int firstLateFrame = 6;
constexpr double halfSeconds = halfCycle / fps;
constexpr double defaultSpeed = 101.2;

struct Side {
    std::array<double, halfCycle> stride;
    std::array<double, 11> stop;
};

struct Profile {
    double speed;
    Side left, right;

    double distance(int sample, bool facingLeft) const {
        const auto& side = facingLeft ? left : right;
        return (sample / halfCycle) * (speed * halfSeconds) + side.stride[sample % halfCycle];
    }
    double braking(int sample, bool facingLeft) const {
        return (facingLeft ? left : right).stop[std::min(10, sample)];
    }
};

struct Turn {
    double goal;
    bool left;
    double remaining = 0.22;
    bool ready(double dt) { remaining -= dt; return remaining <= 0; }
};

// Tolerate slightly early timer firings when choosing a pose. Never add
// this allowance to elapsed time or the end-of-clip deadline.
inline int frame(double seconds, double rate = fps) {
    return int(std::floor((seconds + std::min(.003, .1 / rate)) * rate));
}
// Use the same source samples as frame selection; finish at the exact deadline.
inline double quantizedTime(double t, double rate, double deadline) {
    if (t >= deadline - 1e-8) return deadline;
    return std::min(deadline, frame(t, rate) / rate);
}
inline bool late(int index) { return index % halfCycle >= firstLateFrame; }

// Keep touchdown at walking cadence. As the braking distances taper off,
// shorten the settle without advancing more than one pose on a normal tick.
// A delayed tick still consumes its real dt, without an extra speed-up.
inline double turnStopDelta(double time, double dt) {
    const double rate = 1. + .5 * std::clamp((time * fps - 1.) / 5., 0., 1.);
    return std::max(dt, std::min(dt * rate, 1. / fps));
}

struct Step {
    double elapsed;
    int sample;
    double distance;
};
inline Step advance(const Profile& p, double elapsed, double dt, int cycles, bool left) {
    const double next = std::min(elapsed + dt, cycles * halfSeconds);
    const int sample = frame(next);
    return {next, sample, p.distance(sample, left)};
}

struct Brake {
    int pose;
    double offset;
    bool align;
};
inline Brake brake(const Profile& p, int index, bool left, bool reversing) {
    const int phase = index % halfCycle;
    const double x = p.distance(phase, left);
    int best = 0;
    for (int i = 1; i <= halfCycle; ++i)
        if (std::abs(p.braking(i, left)-x) < std::abs(p.braking(best, left)-x)) best = i;
    return {best, p.braking(best, left)-x, reversing && phase > 0 && !late(index)};
}

// Start/stop curves historically use a 30 Hz clock and 0.19 units/tick.
inline double displacement(const Profile* p, const std::string& clip, double time, bool left) {
    if (!p) return gaitTravel(clip, time);
    const int i = frame(time / 30.);
    const double units = 0.19 * 30 / p->speed;
    if (clip == "stop") return p->braking(i, left) * units;
    if (i >= 15) return gaitTravel("start", 30) + p->distance(i-15, left) * units;
    return gaitTravel(clip, i * 2.);
}

struct Plan {
    int cycles;
    double span, total, start;
};
inline Plan plan(const Profile* p, double speed, double scale, double requested,
                 double available, bool left, double cycleSeconds = halfSeconds,
                 double startScale = 1., double stopScale = 1.) {
    const double stride = speed * cycleSeconds;
    const double start = speed * 26 / 30 * startScale;
    const double fixed = p ? start + p->braking(10, left) * scale : start + speed * 10 / 30 * stopScale;
    const int count = int(std::max(0., std::round((requested-fixed)/stride)));
    const int cycles = std::min(count, int(std::max(0., std::floor((available-fixed)/stride))));
    return {cycles, stride * cycles, fixed + stride * cycles, start};
}
} // namespace Gait
