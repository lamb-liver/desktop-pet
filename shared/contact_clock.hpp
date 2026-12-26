#pragma once
#include <algorithm>
#include <cmath>

// Calibration for two 15 fps packs. Source pixels along
// travel, relative to the planted shoe centre at frame 0. See motion-audit.
namespace ContactClock {
// FIO-01 contact-c48806ae2aac, source pixels per full 18-frame cycle.
constexpr double fioFrame = 118.9954 / 18.;
constexpr double fps = 15.;
constexpr int halfCycle = 9;
constexpr double speed = 101.2; // source pixels per second
constexpr double step = speed * halfCycle / fps;


inline int frame(double seconds) {
    return int(std::floor(seconds * fps + 1e-8));
}
inline double stride(int sample, bool left, bool fio=false) {
    if (fio) {
        // FIO shoe edges at y=333, retaining full-cycle root travel.
        static constexpr double l[] = {0,6.5,13,20,26,33,39.5,46,53};
        static constexpr double r[] = {0,6,13,19.5,26,33,39.5,46,52.5};
        return (sample / halfCycle) * halfCycle * fioFrame + (left ? l : r)[sample % halfCycle];
    }
    static constexpr double l[] = {0,7,14.5,21,27.5,34,41,47,54};
    static constexpr double r[] = {0,7,14,21,27.5,34,40.5,47,53.5};
    return (sample / halfCycle) * step + (left ? l : r)[sample % halfCycle];
}
inline double stopping(int sample, bool left, bool fio=false) {
    if (fio) {
        static constexpr double l[] = {0,6,12,17,21,24.5,28,30,31.5,33};
        static constexpr double r[] = {0,6,12,17,21,24.5,27.5,30,31.5,32.5};
        return sample>=10 ? 5*fioFrame : (left ? l : r)[sample];
    }
    static constexpr double l[] = {0,7,12.5,18,22.5,25.5,29,31.5,33};
    static constexpr double r[] = {0,7,12.5,18,22.5,25.5,29,31,33};
    if (sample >= halfCycle) return left && sample>=10 ? 34.5 : 34.;
    return (left ? l : r)[sample];
}
inline int stopPose(int phase, bool left, bool fio=false) {
    const double x = stride(phase,left,fio);
    int best = 0;
    for (int i=1; i<=halfCycle; ++i)
        if (std::abs(stopping(i,left,fio)-x)<std::abs(stopping(best,left,fio)-x)) best=i;
    return best;
}
}
