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

double Companion::floorOrigin(const Rect& area) const {
    if (pack.manifest.body.heightCm > 0)
        return area.minY() + std::round(9 * panelUnit(screen) - panelH()*pack.manifest.footYFrac);
    double canonicalH = panelHeight(pack.manifest.canonicalPt > 0 ? pack.manifest.canonicalPt : 144,
                                    pack.manifest.frameWidth, pack.manifest.frameHeight);
    double inset = 4 + (canonicalH - panelH()) * pack.manifest.footYFrac;
    return area.minY() + std::max(0.0, std::round(inset));
}

Pt Companion::sitPoint() const {
    return {position.x + panelW() * pack.manifest.sitXFrac, position.y + panelH() * pack.manifest.seatYFrac};
}

bool Companion::quiet() const { return mode == CompanionMode::Quiet; }
bool Companion::passThrough() const {
    return lockClickThrough || (temporaryUntil && host && host->unixNow() < *temporaryUntil);
}
bool Companion::interactive() const {
    if (refuge) return false;
    if (snoozeUntil && host && host->unixNow() < *snoozeUntil) return false;
    if (shielded && *shielded) return false;
    return true;
}
bool Companion::motionReduced() const { return Polish::reduceMotionActive(reduceMotion, systemReduceMotion); }
bool Companion::canClick() const { return responsive && Polish::quietAllowsUserClick(quiet(), interactive(), passThrough()); }
bool Companion::canAutonomous() const {
    return canClick() && Polish::quietAllowsAutonomy(quiet(), interactive(), passThrough(), motionReduced(), lowPower()) && lifeEnabled;
}
bool Companion::lowPower() const { return batterySaver && onBatteryPower; }

Companion::Playback Companion::playbackFor(const std::string& id) const {
    if (facingLeft || (id != "start" && id != "walk" && id != "stop")) return {id, false};
    if (pack.hasRightGait()) return {"right" + id, false};
    return {id, true};
}

double Companion::walkCycleSeconds() const {
    if (genericGaitClock()) {
        if (const auto* spec = pack.clipSpec(playbackFor("walk").id); spec && spec->fps > 0) {
            const int frames = spec->loop && spec->frames % 2 == 0 ? spec->frames / 2 : spec->frames;
            return std::max(.20, frames / spec->fps);
        }
    }
    return Gait::halfSeconds;
}

double Companion::gaitTransitionScale(const std::string& clip, bool left) const {
    if (!genericGaitClock()) return 1.;
    const auto id = !left && pack.hasRightGait() ? "right" + clip : clip;
    if (const auto* spec = pack.clipSpec(id); spec && spec->fps > 0 && spec->frames > 0)
        return (spec->frames / spec->fps) / (clip == "start" ? 1.6 : 1.2);
    return 1.;
}

double Companion::nominalWalkTransitions(bool left) const {
    return strideSpeed() * (26 * gaitTransitionScale("start", left) +
                            10 * gaitTransitionScale("stop", left)) / 30.;
}

double Companion::strideSpeed() const {
    const auto* profile = contactClock();
    if (profile) return profile->speed * panelW() / pack.manifest.frameWidth;
    if (const double measured = petWalkSpeed(pack.manifest.walkSourceSpeedPxPerSecond, panelW(), pack.manifest.frameWidth); measured > 0)
        return measured;
    return pack.manifest.body.heightCm > 0 ? Gait::defaultSpeed * .5 * bodyScale()
                                         : Gait::defaultSpeed * panelW() / 288.;
}

void Companion::setSample(const ClipHandle& clip, int index, bool flip) {
    shown = clip;
    shownIndex = std::max(0, std::min(clip->spec.frames - 1, index));
    shownFlip = flip;
}

void Companion::enterState(PetState next, const std::string& clip, double now, int firstFrame, bool plannedStop) {
    if (next != PetState::StopWalk && next != PetState::Idle) cancelPendingTurn();
    if (next != PetState::Falling && next != PetState::Landing) drop.reset();
    if (next != PetState::Walk && next != PetState::StartWalk && next != PetState::StopWalk) walkGoal.reset();
    if (next != PetState::Hopping) hop.reset();
    if (next != PetState::SitDown) seatApproach.reset();
    const auto playback = playbackFor(clip);
    const auto& asset = playback.id;
    const bool flip = playback.flip;
    auto cHandle = pack.acquire(asset);
    const auto& c = *cHandle;
    if (c.spec.id != asset) {
        if (!refuge) dropToFloor(now);
        else enterState(PetState::Idle, "idle", now);
        return;
    }
    if (next == PetState::Action && clip == "stretch") stretchGuardUntil = now + .30;
    strokes.interrupt();
    int target = std::min(c.spec.frames - 1, std::max(0, firstFrame));
    bool instant = next == PetState::Landing || (state == PetState::Falling && next == PetState::Landing);
    std::string prevClip = shown ? shown->spec.id : "";
    // Sample the outgoing silhouette once per transition, independent of the
    // number of candidate frames. Reuse the winning score for the blend.
    std::vector<uint8_t> source;
    std::optional<double> bestDiff;
    auto difference = [&](int frame) {
        const bool first = source.empty();
        const bool cacheSource = source.capacity() != 0;
        size_t index = 0, different = 0;
        for (int y = 0; y < c.spec.maskHeight; y += 4) {
            for (int x = 0; x < c.spec.maskWidth; x += 4) {
                double nx = (x + 0.5) / c.spec.maskWidth;
                double ny = 1.0 - (y + 0.5) / c.spec.maskHeight;
                bool a = first ? shown->alpha(shownIndex, nx, ny, shownFlip) > 0.1 : source[index];
                if (first && cacheSource) source.push_back(a);
                different += a != (c.alpha(frame, nx, ny, flip) > 0.1);
                ++index;
            }
        }
        return index ? double(different) / index : 1.0;
    };
    auto closestFrame = [&](int lo, int hi, int step) {
        int best = target;
        source.reserve(((c.spec.maskHeight + 3) / 4) * ((c.spec.maskWidth + 3) / 4));
        for (int i = lo; i <= hi; i += step) {
            const double score = difference(i);
            if (!bestDiff || score < *bestDiff) { bestDiff = score; best = i; }
        }
        return best;
    };
    // Returning to a loop should resume near the pose we left, not snap to frame 0.
    if ((next == PetState::Idle || next == PetState::Perched) && firstFrame == 0 && shown && c.spec.loop &&
        shown->spec.id != c.spec.id && !shown->mask.empty() && !c.mask.empty()) {
        target = closestFrame(0, c.spec.frames - 1, 1);
    }
    // Only interruptions may skip part of the planned braking distance.
    if (next == PetState::StopWalk && plannedStop) {
        target = 0;
    } else if (next == PetState::StopWalk && firstFrame == 0 && state == PetState::Walk &&
        shown && contactClock()) {
        const auto brake = Gait::brake(*contactClock(), shownIndex, facingLeft, deferredWalk.has_value());
        target = brake.pose;
        if (brake.align) {
            double x = std::round(position.x) + (facingLeft ? -1 : 1) *
                       brake.offset * panelW() / pack.manifest.frameWidth;
            position.x = clampd(x,screen.visible.minX(),screen.visible.maxX()-panelW());
            if (host) host->place(position);
        }
    } else if (next == PetState::StopWalk && firstFrame == 0 && shown && !shown->mask.empty() && !c.mask.empty()) {
        bool early = state == PetState::StartWalk && shownIndex < 8;
        int lo = early ? 10 : 0;
        int hi = std::min(c.spec.frames - 1, early ? 17 : 9);
        if (lo <= hi) target = closestFrame(lo, hi, 1);
    }
    bool blend = shown && Polish::allowCrossfade(shownFlip, flip, prevClip, asset, instant, motionReduced());
    if (blend) {
        prevShown = shown;
        prevIndex = shownIndex;
        prevFlip = shownFlip;
        crossfade = 0;
        crossfadeElapsed = 0;
        bool gait = next == PetState::Walk || next == PetState::StopWalk || next == PetState::StartWalk;
        double poseDiff = 0;
        if (shown && !shown->mask.empty() && !c.mask.empty())
            poseDiff = bestDiff ? *bestDiff : difference(target);
        bool large = Polish::largePoseChange(prevClip, asset) || Polish::dissimilarPose(poseDiff);
        crossfadeDuration = motionReduced() ? 0 : crossfadeSeconds(false, gait, large);
    } else {
        prevShown = nullptr;
        crossfade = 1;
        crossfadeElapsed = crossfadeDuration;
    }
    releaseBridge.reset();
    releaseBridgeClip.reset();
    releasePose={};
    if (shown && heldClip(shown->spec.id)) {
        if (next == PetState::SitDown && pack.hasClip("settle")) releaseBridge = "settle";
        if (next == PetState::Falling && drop && drop->cause == DropCause::Release) {
            auto curve = Polish::landingCurve(drop->height, drop->topSpeed, bodyScale());
            if (curve.flightBlend >= 0.55 && pack.hasClip("flight")) releaseBridge = "flight";
        }
    }
    if(releaseBridge=="settle" && !motionReduced() && shown && !shownFlip)
        releasePose=pack.releasePoseFor(shown->spec.id,shownIndex);
    if (releaseBridge=="flight" && !motionReduced() && shown && !shownFlip)
        releaseBridgeClip=pack.flightBridgeFor(shown->spec.id,shownIndex);
    if (releaseBridge) {
        prevShown = nullptr;
        crossfade = 1;
    }
    state = next;
    activeClipID = clip;
    clipTime = (next == PetState::StopWalk || next == PetState::Action) ? double(target) / c.spec.fps : 0;
    gaitClipTime = clipTime * 30;
    phaseOffset = target;
    frameIndex = phaseOffset;
    pack.setActiveClip(asset);
    if (releaseBridge) {
        auto trHandle = releaseBridgeClip ? releaseBridgeClip : pack.acquire(*releaseBridge);
        const auto& tr = *trHandle;
        if (tr.spec.id == *releaseBridge) setSample(trHandle, 0, false);
        else setSample(cHandle, target, flip);
    } else setSample(cHandle, target, flip);
    if (host) host->requestRedraw();
}

void Companion::start(double now) {
    previousTime = now;
    nextLifeAt = now + companionRnd(14, 28);
    nextVisitAt = now + companionRnd(12, 24);
    introAt = now + 1.2;
    auto screens = host->screens();
    if (!screens.empty()) screen = screens.front();
    originalScreenMissing = false;
    if (!lastScreenKey.empty()) {
        bool found = false;
        for (auto& s : screens) if (s.key == lastScreenKey) { screen = s; found = true; break; }
        if (!found && !screens.empty()) {
            screen = screens.front();
            originalScreenMissing = true;
        }
    }
    if (prefs.root.get("pet.lastFraction")) {
        double frac = std::min(1.0, std::max(0.0, lastFraction));
        position = {screen.visible.minX() + std::max(0.0, screen.visible.w - panelW()) * frac, floorOrigin(screen.visible), panelW(), panelH()};
    } else {
        position = {screen.visible.maxX() - panelW() - 24, floorOrigin(screen.visible), panelW(), panelH()};
    }
    lastScreenKey = screen.key;
    enterState(PetState::Idle, "idle", now);
    host->place(position);
    host->setVisible(true);
    if (originalScreenMissing) host->showHint(Product::missingScreenMessage(), "info", 5, false, 1);
    if (hoyolabLinked) refreshHoYoLAB(true);
}

void Companion::maybeShowIntro(double now) {
    Product::IntroGate gate;
    gate.seen = seenIntro;
    gate.characterVisible = interactive() && !refuge;
    gate.hiddenByAvoidance = shielded && *shielded;
    gate.hiddenByRule = !interactive() && !(snoozeUntil && host && host->unixNow() < *snoozeUntil);
    gate.asleep = false;
    if (!Product::canConsumeIntro(gate) || now < introAt) return;
    host->showHint(Product::introHintText(false), "info", 6, false, 1);
    seenIntro = true;
    savePrefs();
    introAt = 1e18;
}

