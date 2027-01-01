#include "contact_clock.hpp"
#include "companion.hpp"
#include "motion.hpp"
#include "rules.hpp"
#include "version.hpp"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <ctime>
#include <random>
#include <sstream>
#include <utility>

#include "companion_rng.hpp"

void Companion::dropToFloor(double now, DropCause cause, double downward, double horizontal) {
    curiosity.reset();
    interaction.strokes.interrupt();
    interaction.singleTapUntil = 0;
    walkGoal.reset();
    drop.reset();
    seat.reset();
    seatApproach.reset();
    visit.reset();
    hop.reset();
    insideShelf = false;
    nextVisitAt = now + companionRnd(35, 70);
    Rect area = screen.visible;
    position.x = clampd(position.x, area.minX(), area.maxX() - panelW());
    if (freeRoamDesktop) {
        position.y = clampd(position.y, floorOrigin(area), area.maxY() - panelH());
        finishLanding(area, now, true);
        return;
    }
    double height = position.y - floorOrigin(area);
    if (height <= Polish::kLowDropHeight) { finishLanding(area, now); return; }
    double start = 31;
    if (renderState.shown) {
        double progress = double(renderState.shownIndex) / std::max(1, renderState.shown->spec.frames - 1);
        if (renderState.shown->spec.id == "perch" || renderState.shown->spec.id == "swing" || renderState.shown->spec.id == "seatpat" ||
            renderState.shown->spec.id == "seattilt") start = 0;
        else if (renderState.shown->spec.id == "rise") start = progress * 35;
        else if (renderState.shown->spec.id == "sit") start = (1 - progress) * 35;
    }
    DropPlan plan(cause, height, bodyScale(), downward, start, position.x, horizontal, area.minX(),
                  std::max(area.minX(), area.maxX() - panelW()));
    plan.relaxedDeparture = modernMotion() && cause == DropCause::Departure &&
        height > 360 * clampd(bodyScale(), .75, 1.5) && start >= 24;
    drop = plan;
    facingLeft = false;
    const LoadedClip& rise = pack.clip("rise");
    bool valid = rise.spec.id == "rise" && rise.spec.frames >= 12;
    enterState(PetState::Falling, valid ? "rise" : "idle", now, valid ? plan.index(0, rise.spec.frames) : 0);
}

void Companion::advanceDrop(const Rect& area, double now) {
    if (!drop) { finishLanding(area, now); return; }
    const auto step = DesktopLayout::fall(*drop, clipTime, floorOrigin(area));
    if (state == PetState::Falling) {
        position.x = step.origin.x;
        position.y = step.origin.y;
        host->place(position);
        if (step.contact) {
            state = PetState::Landing;
            auto curve = Polish::landingCurve(drop->height, drop->topSpeed, bodyScale());
            squash.impact(drop->topSpeed * std::max(0.15, curve.impact), bodyScale());
            renderState.prevShown = nullptr;
            renderState.crossfade = 1;
        }
    }
    if (step.finished) finishLanding(area, now);
}

void Companion::finishLanding(const Rect& area, double now, bool keepY) {
    if (!keepY) position.y = floorOrigin(area);
    host->place(position);
    drop.reset();
    auto pending = queuedAction;
    queuedAction.reset();
    facingLeft = false;
    stateTimeLeft = companionRnd(1.5, 3.5);
    if (pending) enterState(PetState::Action, *pending, now);
    else enterState(PetState::Idle, "idle", now);
}

DesktopLayout::Layout Companion::layout(Rect area) const {
    return {area, panelW(), panelH(), pack.manifest.sitXFrac, pack.manifest.seatYFrac,
            pack.manifest.footYFrac, platform};
}

void Companion::placeOnSill(const DesktopLayout::Placement& placement) {
    insideShelf = placement.inside;
    position = placement.frame;
    host->place(position);
}

bool Companion::land(const Rect& box, double x) {
    auto placement = layout(screen.visible).land(box, x);
    if (!placement) return false;
    placeOnSill(*placement);
    return true;
}

std::optional<Support> Companion::sill(Pt point, std::optional<Pt> pointer) {
    return layout(screen.visible).sill(DesktopLayout::visibleWindows(host->windows()), point, pointer);
}

bool Companion::tryPerch(Pt point, std::optional<unsigned long long> expected, const Support* shownSupport, std::optional<Pt> pointer) {
    auto target = sill(point, pointer);
    if (!target) return false;
    if (expected && *expected != target->id) return false;
    if (shownSupport && (shownSupport->id != target->id || std::abs(shownSupport->box.maxY() - target->box.maxY()) > 6)) return false;
    auto placement = layout(screen.visible).land(target->box, target->x);
    if (!placement) return false;
    seatApproach.reset();
    const double distance = hypot2(position.x-placement->frame.x, position.y-placement->frame.y) / panelUnit(screen);
    if (modernMotion() && interaction.dragged && !motionReduced() && distance > 28) {
        seatApproach = DesktopLayout::SeatApproach{position, screen.key,
            clampd(.12 + (distance-28)/1700., .12, .18)};
        insideShelf = false;
    } else placeOnSill(*placement);
    double now = host->uptime();
    seat = Seat{target->id, (target->x - target->box.minX()) / target->box.w};
    nextSwing = companionRnd(1.2, 2.8);
    // Keep the existing random sequence. Seated tilt uses a fixed first delay.
    nextSeattilt = now + 16;
    trackedWindow = target->box;
    visit.reset();
    hop.reset();
    invalidSeatSince = -1;
    standAt = now + companionRnd(24, 45);
    facingLeft = false;
    enterState(PetState::SitDown, "sit", now);
    return true;
}

bool Companion::trackSeat(double now) {
    if (!seat) { dropToFloor(now, DropCause::LostSupport); return false; }
    auto follow = layout(screen.visible).follow(DesktopLayout::visibleWindows(host->windows()), *seat);
    if (follow.placement) {
        if (seatApproach && invalidSeatSince >= 0 && seatApproach->compatible(*follow.placement, screen.key)) {
            seatApproach->from = position;
            seatApproach->startedAt = clipTime;
        }
        if (seatApproach && state == PetState::SitDown &&
            seatApproach->compatible(*follow.placement, screen.key) &&
            clipTime-seatApproach->startedAt < seatApproach->duration) {
            placeOnSill(seatApproach->at(*follow.placement, clipTime));
        } else {
            seatApproach.reset();
            placeOnSill(*follow.placement);
        }
        trackedWindow = follow.box;
        invalidSeatSince = -1;
        return true;
    }
    if (invalidSeatSince < 0) invalidSeatSince = now;
    if (now - invalidSeatSince < follow.grace) return true;
    stayOnSill = false;
    dropToFloor(now, DropCause::LostSupport);
    return false;
}

std::optional<std::pair<unsigned long long, Pt>> Companion::nearbySill(const Rect& area) {
    return layout(area).nearby(DesktopLayout::visibleWindows(host->windows()), sitPoint().x, floorOrigin(area));
}

std::optional<Pt> Companion::visitTarget(const Rect& area) {
    if (!visit) return std::nullopt;
    auto hit = sill(visit->second, std::nullopt);
    if (!hit || hit->id != visit->first || std::abs(hit->box.maxY() - visit->second.y) >= 3) return std::nullopt;
    return layout(area).visitOrigin(*hit, floorOrigin(area));
}

void Companion::startVisit(std::pair<unsigned long long, Pt> planned, const Rect& area, double now) {
    visit = planned;
    auto goal = visitTarget(area);
    if (!goal) { visit.reset(); return; }
    if (!planWalk(goal->x, area, now)) launch(area, now);
}

void Companion::launch(const Rect& area, double now) {
    auto goal = visitTarget(area);
    if (!goal || !visit || std::abs(goal->x - position.x) > nominalWalkTransitions(goal->x < position.x) + 5) { rest(now); return; }
    if (goal->y - position.y <= 4 && std::abs(goal->x - position.x) < 4) {
        if (!tryPerch(visit->second, visit->first, nullptr, std::nullopt)) rest(now);
        return;
    }
    const LoadedClip& rise = pack.clip("rise");
    if (rise.spec.id != "rise") { rest(now); return; }
    facingLeft = false;
    checkedLaunch = checkedCrest = false;
    hop = SillHop({position.x, position.y}, *goal, bodyScale(), area.maxY() - panelH());
    enterState(PetState::Hopping, "rise", now, hop->index(0, rise.spec.frames));
}

void Companion::advanceHop(const Rect& area, double now) {
    if (!hop || !visit) { dropToFloor(now); return; }
    bool leaving = !checkedLaunch && clipTime >= hop->prepare;
    bool crest = !checkedCrest && clipTime >= hop->prepare + hop->flight * 0.65;
    if (leaving || crest) {
        auto end = visitTarget(area);
        if (!end || hypot2(end->x - hop->to.x, end->y - hop->to.y) >= 3) {
            if (leaving) rest(now);
            else dropToFloor(now, DropCause::LostSupport);
            return;
        }
        if (leaving) checkedLaunch = true;
        if (crest) checkedCrest = true;
    }
    Pt p = hop->point(clipTime);
    position.x = p.x; position.y = p.y;
    host->place(position);
    if (clipTime >= hop->duration()) {
        if (!visitTarget(area) || !tryPerch(visit->second, visit->first, nullptr, std::nullopt))
            dropToFloor(now, DropCause::LostSupport);
    }
}

bool Companion::planWalk(double x, const Rect& area, double now) {
    double right = std::max(area.minX(), area.maxX() - panelW());
    double goal = clampd(x, area.minX(), right);
    double delta = goal - position.x;
    double minimumWalk = nominalWalkTransitions(delta < 0) + 2;
    if (std::abs(delta) < minimumWalk) return false;
    bool wantLeft = delta < 0;
    if (walking() && wantLeft != facingLeft) {
        deferredWalk = Gait::Turn{goal, wantLeft};
        // With the stance foot already behind the available stop poses,
        // finish this contact before handing over to the other foot.
        if (state == PetState::Walk && contactClock() && Gait::late(renderState.shownIndex))
            return true;
        if (state != PetState::StopWalk) enterState(PetState::StopWalk, "stop", host ? host->uptime() : 0);
        return true;
    }
    if (wantLeft != facingLeft && !deferredWalk) {
        deferredWalk = Gait::Turn{goal, wantLeft};
        return true;
    }
    facingLeft = wantLeft;
    cancelPendingTurn();
    const double edges = facingLeft ? position.x - area.minX() : right - position.x;
    const auto plan = Gait::plan(contactClock(), strideSpeed(), panelW()/pack.manifest.frameWidth,
                                 std::abs(delta), edges, facingLeft, walkCycleSeconds(),
                                 gaitTransitionScale("start", facingLeft), gaitTransitionScale("stop", facingLeft));
    const double sign = facingLeft ? -1 : 1;
    walkCycles = plan.cycles;
    walkGoal = position.x + sign * plan.total;
    walkElapsed = 0;
    walkSpan = plan.span;
    walkOrigin = position.x + sign * plan.start;
    walkSpeed = 0;
    midWalkPaused = false;
    enterState(PetState::StartWalk, "start", now);
    return true;
}

void Companion::chooseTarget(const Rect& area) {
    double reach = std::min(area.w * 0.6, strideSpeed() * companionRnd(3, 7));
    double left = position.x - area.minX();
    double right = area.maxX() - panelW() - position.x;
    std::vector<std::pair<double, double>> dirs;
    if (left >= nominalWalkTransitions(true) + 2) dirs.push_back({-1, left});
    if (right >= nominalWalkTransitions(false) + 2) dirs.push_back({1, right});
    if (dirs.empty()) { stateTimeLeft = 5; return; }
    auto direction = dirs[companionRng() % dirs.size()];
    double minimumWalk = nominalWalkTransitions(direction.first < 0) + 2;
    double length = companionRnd(minimumWalk, std::max(minimumWalk, std::min(reach, direction.second)));
    if (!planWalk(position.x + direction.first * length, area, host->uptime())) stateTimeLeft = 3;
}

void Companion::rest(double now) {
    visit.reset();
    facingLeft = false;
    enterState(PetState::Idle, "idle", now);
    stateTimeLeft = companionRnd(2.5, 5);
}

void Companion::advanceGait(const std::string& clip, const Rect& area) {
    const LoadedClip& specClip = renderState.shown ? *renderState.shown : pack.clip(clip);
    const double duration = double(specClip.spec.frames) / specClip.spec.fps;
    double f = std::min(clipTime, duration) * 30.0;
    if (genericGaitClock()) f = Gait::quantizedTime(clipTime, specClip.spec.fps, duration) * 30.;
    const auto* profile = contactClock();
    // Normalize the existing acceleration/braking curve to the actual asset
    // duration, without changing calibrated or legacy pack timing.
    auto displacement = [&](double t) {
        const double scale = genericGaitClock() ? duration / (clip == "start" ? 1.6 : 1.2) : 1.;
        return Gait::displacement(profile, clip, t / scale, facingLeft) * scale;
    };
    double d = displacement(f) - displacement(gaitClipTime);
    gaitClipTime = f;
    if (d <= 0) return;
    double ptPerUnit = strideSpeed() / (0.19 * 30.0);
    double dx = d * ptPerUnit * (facingLeft ? -1 : 1);
    if (walkGoal) {
        double remaining = *walkGoal - position.x;
        dx = dx < 0 ? std::max(dx, std::min(0.0, remaining)) : std::min(dx, std::max(0.0, remaining));
    }
    position.x = clampd(position.x + dx, area.minX(), area.maxX() - panelW());
    host->place(position);
}


