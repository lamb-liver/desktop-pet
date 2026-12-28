#pragma once
#include "geom.hpp"
#include "physics.hpp"
#include "polish.hpp"
#include "safety.hpp"
#include <optional>
#include <utility>
#include <vector>

struct Seat {
    unsigned long long id = 0;
    double fraction = 0.5;
};

struct Support {
    unsigned long long id = 0;
    Rect box;
    double x = 0;
    Rect line;
};

namespace DesktopLayout {
using Windows = std::vector<std::pair<unsigned long long, Rect>>;
struct Placement { Rect frame; bool inside; };
struct SeatApproach {
    Rect from;
    std::string screen;
    double duration;
    double startedAt = 0;
    bool compatible(const Placement& target, const std::string& key) const {
        return screen == key && from.w == target.frame.w && from.h == target.frame.h;
    }
    Placement at(const Placement& target, double time) const {
        const double t = clampd((time-startedAt) / duration, 0, 1);
        if (t >= 1) return target;
        const double u = t*t*(3-2*t);
        Rect frame = target.frame;
        frame.x = from.x + (frame.x-from.x)*u;
        frame.y = from.y + (frame.y-from.y)*u;
        return {frame, false};
    }
};
struct Follow { std::optional<Placement> placement; Rect box; double grace; };

inline Windows visibleWindows(const std::vector<ActivityWindow>& snapshot) {
    Windows out;
    for (auto& w : snapshot) {
        if (!w.onScreen || w.layer != 0 || w.bounds.w < 90 || w.bounds.h < 48) continue;
        out.push_back({w.id, w.bounds});
    }
    return out;
}

// All geometry is in desktop coordinates, y up. The caller supplies a
// front-to-back window snapshot. No window enumeration or side effects here.
struct Layout {
    Rect area;
    double width, height, sitXFrac, seatYFrac, footYFrac;
    Safety::Platform platform;

    double level(const Rect& box) const {
        return std::min(box.maxY(), area.maxY() - height * (1 - seatYFrac));
    }

    std::optional<Placement> land(const Rect& box, double x) const {
        double y = level(box);
        if (y < box.minY() + 8 || box.maxY() > area.maxY() + 32) return {};
        double anchorX = x - width * sitXFrac;
        Pt origin{clampd(anchorX, area.minX(), area.maxX() - width), y - height * seatYFrac};
        if (origin.y + height * 0.88 > area.maxY() || origin.y < area.minY() - 6) return {};
        return Placement{{origin.x, origin.y, width, height}, y < box.maxY() - 0.5};
    }

    std::optional<Support> sill(const Windows& windows, Pt point, std::optional<Pt> pointer) const {
        double anchor = width * sitXFrac;
        double base = height * seatYFrac;
        std::vector<Rect> front;
        for (auto& item : windows) {
            Rect box = item.second;
            double y = level(box);
            bool nearPointer = pointer && std::abs(pointer->y - box.maxY()) <= 20 && pointer->x >= box.minX() && pointer->x <= box.maxX();
            bool nearHip = std::abs(point.y - box.maxY()) <= 28.000001;
            double sole = point.y - base + height * footYFrac;
            bool nearSole = pointer && std::abs(sole - box.maxY()) <= 14;
            bool topEdge = pointer && y < box.maxY() && std::abs(point.y - y) <= 3 && box.maxY() <= area.maxY() + 32;
            bool xok = (box.minX() <= point.x + 1e-6 && point.x <= box.maxX() + 1e-6) || nearPointer;
            if ((nearPointer || nearHip || nearSole || topEdge) && (pointer || y >= box.maxY() - 1e-6) &&
                box.maxY() <= area.maxY() + 32 && y >= box.minY() + 8 && y - base >= area.minY() - 1e-6 && xok) {
                auto insets = Safety::titlebarInsets(platform);
                double left = std::max(box.minX() + insets.left, area.minX() + anchor);
                double right = std::min(box.maxX() - insets.right, area.maxX() - width + anchor);
                if (left <= right) {
                    double x = clampd(point.x, left, right);
                    if ((nearPointer || std::abs(x - point.x) <= 24.01) && Safety::seatClearsTitlebar(x, box.minX(), box.maxX(), insets)) {
                        double lip = std::min(box.maxY() - 5, y - 1);
                        bool covered = false;
                        if (y < box.maxY() - 0.5)
                            for (auto& f : front) if (f.contains(x, box.maxY() - 5)) covered = true;
                        if (!covered) {
                            double half = std::min(58.0, width * 0.34);
                            double lo = std::max(box.minX() + 2, x - half);
                            double hi = std::min(box.maxX() - 2, x + half);
                            for (auto& cover : front) if (cover.minY() <= lip && cover.maxY() > lip) {
                                if (cover.maxX() <= x) lo = std::max(lo, cover.maxX() + 1);
                                else hi = std::min(hi, cover.minX() - 1);
                            }
                            if (x - lo >= 12 && hi - x >= 12)
                                return Support{item.first, box, x, Rect{lo, y - 1.5, hi - lo, 3}};
                        }
                    }
                }
            }
            front.push_back(box);
        }
        return std::nullopt;
    }

    std::optional<std::pair<unsigned long long, Pt>> nearby(const Windows& windows, double hipX, double floor) const {
        double base = height * seatYFrac;
        double ax = width * sitXFrac;
        std::optional<std::pair<unsigned long long, Pt>> best;
        double bestScore = 1e300;
        for (size_t index = 0; index < windows.size(); index++) {
            auto [id, box] = windows[index];
            double y = box.maxY(), rise = y - base - floor;
            auto insets = Safety::titlebarInsets(platform);
            double left = std::max(box.minX() + insets.left, area.minX() + ax);
            double right = std::min(box.maxX() - insets.right, area.maxX() - width + ax);
            if (rise < 16 || rise > 2 * height || y - base + height > area.maxY() || left > right) continue;
            double xs[] = {clampd(hipX, left, right), left, right, (left + right) / 2};
            for (double x : xs) {
                double dx = std::abs(x - hipX);
                if (dx >= 3.6 * width) continue;
                Rect clearance{x - 14, y - 7, 28, 8};
                bool covered = false;
                for (size_t j = 0; j < index; j++) if (windows[j].second.intersects(clearance)) covered = true;
                if (covered) continue;
                double score = dx + 0.55 * rise;
                if (score < bestScore) { bestScore = score; best = {id, Pt{x, y}}; }
            }
        }
        return best;
    }

    std::optional<Pt> visitOrigin(const Support& hit, double floor) const {
        Pt origin{hit.x - width * sitXFrac, hit.box.maxY() - height * seatYFrac};
        double rise = origin.y - floor;
        if (origin.x < area.minX() || origin.x + width > area.maxX() || origin.y + height > area.maxY() || rise < 0 || rise > 2 * height)
            return std::nullopt;
        return origin;
    }

    Follow follow(const Windows& windows, Seat seat) const {
        double grace = 0.08;
        for (size_t i = 0; i < windows.size(); i++) {
            if (windows[i].first != seat.id) continue;
            Rect box = windows[i].second;
            double x = box.minX() + box.w * seat.fraction;
            grace = 0.20;
            double seatY = level(box);
            double lip = std::min(box.maxY() - 5, seatY - 1);
            bool blocked = false;
            for (size_t j = 0; j < i; j++)
                if (windows[j].second.contains(x, lip) || windows[j].second.contains(x, box.maxY() - 5)) blocked = true;
            if (!blocked) {
                auto placement = land(box, x);
                if (placement) return {placement, box, grace};
            }
        }
        return {{}, {}, grace};
    }
};

inline const ScreenInfo* screenAt(const std::vector<ScreenInfo>& screens, Pt pointer) {
    for (const auto& screen : screens)
        if (screen.visible.w >= 32 && screen.visible.h >= 32 && screen.frame.contains(pointer.x, pointer.y))
            return &screen;
    return nullptr;
}

inline Rect resize(Rect old, const Rect& area, double width, double height,
                   double xAnchor, double yAnchor, std::optional<double> floor) {
    const double x = old.x + (old.w - width) * xAnchor;
    const double y = floor.value_or(old.y + (old.h - height) * yAnchor);
    return {clampd(x, area.minX(), std::max(area.minX(), area.maxX() - width)),
            clampd(y, floor ? std::min(area.minY(), *floor) : area.minY(),
                   std::max(floor ? std::min(area.minY(), *floor) : area.minY(), area.maxY() - height)), width, height};
}

struct DragPlacement { Rect frame; Polish::GrabAnchor anchor; };
inline DragPlacement drag(Pt pointer, Polish::GrabAnchor anchor, bool crossed,
                          const Rect& area, double width, double height) {
    if (crossed && (std::abs(width-anchor.panelW) > .01 || std::abs(height-anchor.panelH) > .01))
        anchor = Polish::rescaleGrab(anchor, width, height);
    return {{clampd(pointer.x-anchor.x, area.minX(), area.maxX()-width),
             clampd(pointer.y-anchor.y, area.minY(), area.maxY()-height), width, height}, anchor};
}

struct DropStep { Pt origin; bool contact, finished; };
inline DropStep fall(const DropPlan& plan, double elapsed, double floor) {
    return {{plan.horizontal(elapsed), floor + plan.remaining(elapsed)},
            elapsed >= plan.contactTime(), elapsed >= plan.duration()};
}
} // namespace DesktopLayout
