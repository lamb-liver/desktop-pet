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

void Companion::tick() {
    if (!host) return;
    if (deferredWalk && (menuOpen || held || mode != CompanionMode::Free || !canAutonomous())) {
        cancelPendingTurn();
        visit.reset();
    }
    if (shielded && *shielded) {
        host->hideChrome();
        return;
    }
    double now = host->uptime();
    double elapsed = std::max(0.0, now - previousTime);
    double playback = Polish::clampFrameDt(elapsed);
    double dt = playback;
    previousTime = now;
    if (menuOpen) return;
    pack.pollClips();
    flushDeferredWidth();
    maybeShowIntro(now);
    life.tick(dt);
    squash.advance(dt);
    if (!held) sway.advance(0, dt, false, motionReduced() ? 0 : 1);
    if (motionReduced()) {
        walkSpeed = 0;
        if (walking() && mode == CompanionMode::Free) enterState(PetState::StopWalk, "stop", now);
    }
    dragTilt = sway.angle;
    if (deferredWalk && state == PetState::Idle && deferredWalk->ready(dt) &&
        (!contactClock() || !prevShown)) {
        const auto turn = *deferredWalk;
        cancelPendingTurn();
        facingLeft = turn.left;
        planWalk(turn.goal, screen.visible, now);
    }
    if (held) {
        if (dragged) updateHeldPose(now);
        else if (state == PetState::Idle && !secondAtAnchor && canClick() && pack.hasPoses && !seat) {
            if (auto look = pack.requestClip("look"))
                setSample(look, std::min(look->spec.frames - 1, 2), false);
        }
        host->setPassThrough(false);
        host->requestRedraw();
        return;
    }
    const auto [asset, flip] = playbackFor(activeClipID);
    auto clipHandle = pack.acquire(asset);
    const auto& clip = *clipHandle;
    const bool cruising = state == PetState::Walk && walkGoal;
    const bool sync = cruising && contactClock();
    const double travelTime = std::max(.20, walkCycles * walkCycleSeconds());
    Gait::Step step{};
    if (sync) {
        step = Gait::advance(*contactClock(), walkElapsed, dt, walkCycles, facingLeft);
        clipTime = step.elapsed;
    }
    else if (drop || hop) clipTime += std::min(playback, 0.05);
    else if (state == PetState::StopWalk && deferredWalk && contactClock() && !prevShown)
        clipTime += Gait::turnStopDelta(clipTime, dt);
    else if (state == PetState::StartWalk || state == PetState::StopWalk) clipTime += dt;
    else if (cruising) {
        // The shipped start and stop clips already accelerate and brake.
        // Custom packs retain their previous easing. Use one elapsed time
        // for frame selection and travel, including at a screen edge.
        const auto& area = screen.visible;
        double edge = facingLeft ? position.x - area.minX() : area.maxX() - panelW() - position.x;
        double rate = std::max(.22, edgeApproachFactor(edge, panelW()));
        if (!packGait) {
            edge = std::min(edge, std::abs(*walkGoal - position.x));
            double ease = walkEaseFactor(walkElapsed, travelTime - walkElapsed);
            rate = std::max(.16, ease * edgeApproachFactor(edge, panelW()));
        }
        walkSpeed = strideSpeed() * rate;
        clipTime = std::min(travelTime, walkElapsed + dt * rate);
    }
    else clipTime += playback;
    double dur = double(clip.spec.frames) / std::max(1.0, clip.spec.fps);
    bool finished = false;
    if (hop && state == PetState::Hopping) frameIndex = hop->index(clipTime, clip.spec.frames);
    else if (drop && (state == PetState::Falling || state == PetState::Landing) && activeClipID == "rise")
        frameIndex = drop->index(clipTime, clip.spec.frames);
    else if (activeClipID == "stretch" && pack.stretchLimit() >= 0) {
        double end = pack.stretchLimit();
        double t = clipTime * clip.spec.fps;
        double hold = 0.32 * clip.spec.fps;
        double last = 2 * end + hold;
        finished = t >= last;
        frameIndex = int(std::lround(std::max(0.0, std::min(end, std::min(t, last - t)))));
    } else if (sync) {
        frameIndex = step.sample % clip.spec.frames;
    } else {
        // Use the walking clock's small timer tolerance for pose selection only.
        // A one-shot action backed by a loop must not flash frame 0 at the end.
        const bool loop = clip.spec.loop && state != PetState::Action;
        const double time = loop && clipTime >= dur ? std::fmod(clipTime, dur) : clipTime;
        const int sample = Gait::frame(time, clip.spec.fps);
        frameIndex = loop ? (phaseOffset + sample) % clip.spec.frames
                          : std::min(clip.spec.frames - 1, sample);
        finished = !loop && clipTime >= dur - 1e-8;
    }
    if (prevShown) {
        crossfadeElapsed += playback;
        if (crossfadeElapsed >= crossfadeDuration) { prevShown = nullptr; crossfade = 1; }
        else {
            double u = crossfadeElapsed / crossfadeDuration;
            crossfade = u * u * (3 - 2 * u);
        }
    }
    const auto previousSample = shown;
    setSample(clipHandle, frameIndex, flip);
    if (releaseBridge) {
        const bool settle = *releaseBridge == "settle";
        auto bridge = releaseBridgeClip ? releaseBridgeClip : pack.acquire(*releaseBridge);
        const auto& spec = bridge->spec;
        // Settle follows the authored clock. Flight ends at ground contact.
        const double frame = settle ? Gait::frame(clipTime, spec.fps) :
            clipTime / std::max(0.01, drop ? drop->contactTime() : 0.01) * spec.frames;
        if (spec.id == *releaseBridge && frame < spec.frames)
            setSample(bridge, int(frame), false);
        else { releaseBridge.reset(); releaseBridgeClip.reset(); }
    }
    Pt cursor = host->cursor();
    if (lastUserCursor) lastCursorSpeed = hypot2(cursor.x - lastUserCursor->x, cursor.y - lastUserCursor->y) / std::max(0.008, dt);
    if (state == PetState::Idle && canClick() && pack.hasClip("gaze") && !prevShown && !lowPower() && !motionReduced()) {
        double dx = cursor.x - (position.x + panelW() * headXFrac());
        double dy = cursor.y - (position.y + panelH() * headYFrac());
        double range = anatomyWidth() * (social.contacts >= 3 ? 2.2 : 1.65);
        bool nearby = hypot2(dx, dy) <= range;
        bool moved = social.lastCursor && hypot2(cursor.x - social.lastCursor->x, cursor.y - social.lastCursor->y) > 2;
        int side = gazeGate.observe(dx / std::max(1.0, anatomyWidth()));
        bool follow = glance.allowFollow(nearby, moved, dt) && side != 0;
        if (nearby || std::abs(social.gazeX) + std::abs(social.gazeY) > 0.08) {
            social.watching += dt;
            int index = social.lookIndex(follow ? dx / (anatomyWidth() * 0.85) : 0, follow ? dy / anatomyWidth() : 0, dt, clipTime);
            double breath = 1 - std::cos(clipTime * 2 * 3.141592653589793 / 3.35);
            bool inhale = index < 45 && breath >= 0.5 && pack.hasClip("breath");
            std::string name = inhale ? "breath" : "gaze";
            int pose = inhale && breath > 1.5 ? index + 45 : index;
            auto gazeHandle = pack.acquire(name);
            const auto& gaze = *gazeHandle;
            if (gaze.spec.id == name && pose >= 0 && pose < gaze.spec.frames) setSample(gazeHandle, pose, false);
        } else social.watching = 0;
        // Leaving gaze keeps clipTime so idle breathing does not restart.
    }
    if (!emoteGlyph.empty()) {
        emoteAge += playback;
        if (emoteAge >= emoteDuration) { emoteGlyph.clear(); lastDrawnIndex = -1; }
    }
    if (singleTapUntil > 0 && now >= singleTapUntil) confirmTap();
    if (hoyolabLinked) {
        refreshHoYoLAB(false);
        if (energy) {
            auto live = energy->live(host->unixNow());
            batteryFrac = double(live.current) / std::max(1, live.max);
            bool full = live.current >= live.max;
            if (!full) energyAnnouncedFull = false;
            else if ((reminderKind.empty() || reminderFireAt > host->unixNow()) && now >= reminderGate &&
                     Polish::mayAnnounceFull(*energy, host->unixNow(), energyFreshness(), energyAnnouncedFull) && interactive() && !refuge) {
                energyAnnouncedFull = true;
                speak("full", "絕區零電量已回滿（240/240）", true);
            }
        }
    }
    checkReminders(now);
    maybeMorningGreet(now);
    host->setPassThrough(!interactive() || passThrough() || (held == std::nullopt && !menuOpen && !hitTest(cursor)));
    host->syncChrome();
    // Idle frames are 15 fps. Redrawing every 33 ms tick wastes CPU when the pose did not change.
    int fadeKey = int(crossfade * 40);
    int tiltKey = int(dragTilt * 10);
    int squashKey = int(squash.scaleY * 100);
    int releaseWarpKey=int(releasePoseStrength()*100);
    bool poseChanged = shown != previousSample || releaseWarpKey != lastDrawnReleaseWarp ||
                       shownIndex != lastDrawnIndex || fadeKey != lastDrawnFade || tiltKey != lastDrawnTilt ||
                       squashKey != lastDrawnSquash || shownFlip != lastDrawnFlip || !emoteGlyph.empty();
    if (poseChanged) {
        lastDrawnReleaseWarp=releaseWarpKey;
        lastDrawnIndex = shownIndex;
        lastDrawnFade = fadeKey;
        lastDrawnTilt = tiltKey;
        lastDrawnSquash = squashKey;
        lastDrawnFlip = shownFlip;
        host->requestRedraw();
    }

    if (refuge) return;
    Rect area = screen.visible;
    bool exploring = canAutonomous() && mode == CompanionMode::Free;
    const bool buttonDown = host->buttons() != 0;
    if (auto x = curiosity.observe(cursor, position, area, dt,
                                   exploring && !deferredWalk && Polish::approachAllowed(approachCursor, buttonDown, buttonDown, lastCursorSpeed) &&
                                       state == PetState::Idle && !seat &&
                                       singleTapUntil <= 0 && social.stage < 2 && !strokes.awaitingReturn(now))) {
        double stop = Polish::approachStopX(cursor.x, position.midX(), panelW(), area.minX(), area.maxX());
        if (planWalk(stop, area, now)) { social.rest(); nextVisitAt = std::max(nextVisitAt, now + 12); return; }
    }
    if (handleWelcome(cursor, now, buttonDown)) return;
    if (handlePetting(cursor, now, buttonDown)) return;
    if (!Product::hoverVisible(hoverMachine) && strokesEnabled && canClick() && state == PetState::Idle && !seat && singleTapUntil <= 0 && position.contains(cursor.x, cursor.y) &&
        Polish::pettingAllowed(true, buttonDown, buttonDown, lastCursorSpeed, pettingDwell)) {
        double lx = (cursor.x - position.x) / panelW(), ly = (cursor.y - position.y) / panelH();
        if (headPatPack(lx, ly, false, pack) && visibleAlpha({cursor.x - position.x, cursor.y - position.y}) * 255 > pack.manifest.alphaThreshold) {
            if (auto response = strokes.sample(lx, now)) {
                social.contact(now);
                savePrefs();
                std::string reply = *response;
                if (canClick() && pack.hasClip("nuzzle") && social.contacts >= 3 && (*response == "look" || (social.contacts == 8 && *response == "drowsy")))
                    reply = "nuzzle";
                if (reply == "nuzzle" && !pack.hasClip(reply)) reply = "look";
                bool spoken = speak("pat");
                trigger(reply);
                if (!spoken && reply == "drowsy") respond("zZ");
                else if (!spoken && reply == "tuck") respond("✦");
                return;
            }
        } else strokes.interrupt();
    }

    switch (state) {
    case PetState::Hopping: advanceHop(area, now); break;
    case PetState::Falling:
    case PetState::Landing: advanceDrop(area, now); break;
    case PetState::SitDown:
        if (!trackSeat(now)) return;
        if (!seatApproach && invalidSeatSince < 0 && queuedAction) {
            auto req = *queuedAction;
            queuedAction.reset();
            trigger(req);
            break;
        }
        if (finished && !seatApproach) {
            enterState(PetState::Perched, "perch", now);
            speak("perch");
        }
        break;
    case PetState::Perched:
        if (!trackSeat(now)) return;
        if (invalidSeatSince >= 0) return;
        if (activeClipID == "swing" || activeClipID == "seatpat" || activeClipID == "seattilt") {
            if (finished || clipTime >= dur || !canClick()) {
                bool complete = canClick() && (finished || clipTime >= dur);
                if (complete) nextSwing = companionRnd(5.5, 11);
                if (complete && activeClipID == "seattilt") nextSeattilt = now + 22;
                int phase = 0;
                const auto& perch = pack.clip("perch");
                if (complete && activeClipID == "seatpat" && packDir == builtinPackDir && perch.spec.frames > 24) phase = 24;
                enterState(PetState::Perched, "perch", now, phase);
            }
            return;
        }
        if (!canAutonomous()) break;
        if (mode == CompanionMode::Free && !stayOnSill && now >= standAt) enterState(PetState::Rising, "rise", now);
        else if (pack.hasClip("swing") && clipTime >= nextSwing)
            enterState(PetState::Perched, "swing", now);
        else if (pack.hasClip("seattilt") && now >= nextSeattilt)
            enterState(PetState::Perched, "seattilt", now);
        break;
    case PetState::Rising:
        if (!trackSeat(now)) return;
        if (invalidSeatSince < 0 && (finished || frameIndex >= (clip.spec.frames - 1) * 31 / 35))
            dropToFloor(now, DropCause::Departure);
        break;
    case PetState::Action:
        if (finished) {
            if (queuedAction) {
                auto req = *queuedAction;
                queuedAction.reset();
                enterState(PetState::Action, req, now);
            } else {
                enterState(PetState::Idle, "idle", now);
                stateTimeLeft = companionRnd(2, 4.5);
                nextLifeAt = std::max(nextLifeAt, now + 8);
            }
        }
        break;
    case PetState::StartWalk:
        advanceGait("start", area);
        if (finished) {
            if (deferredWalk) {
                enterState(PetState::StopWalk, "stop", now);
            } else if (walkCycles == 0) enterState(PetState::StopWalk, "stop", now, 0, true);
            else enterState(PetState::Walk, "walk", now);
        }
        break;
    case PetState::StopWalk:
        advanceGait("stop", area);
        if (finished) {
            if (queuedAction) {
                auto req = *queuedAction;
                queuedAction.reset();
                facingLeft = false;
                visit.reset();
                enterState(PetState::Action, req, now);
            } else if (visit) launch(area, now);
            else if (midWalkPaused) {
                midWalkPaused = false;
                rest(now);
                if (canAutonomous()) {
                    enterState(PetState::Action, companionRnd(0, 1) < 0.55 ? "look" : "tuck", now);
                    respond("?");
                }
            }
            else {
                // A reversal stops here, not at the abandoned destination.
                if (walkGoal && !deferredWalk) position.x = clampd(*walkGoal, area.minX(), area.maxX() - panelW());
                host->place(position);
                rest(now);
                // Use the gait blend for the neutral bridge. The idle gate above
                // also waits for a fully blended sample before reversing.
                if (deferredWalk && contactClock()) {
                    deferredWalk->remaining = crossfadeSeconds(false, true);
                    if (prevShown) crossfadeDuration = std::min(crossfadeDuration, deferredWalk->remaining);
                }
            }
        }
        break;
    case PetState::Walk: {
        if (mode != CompanionMode::Free || !walkGoal) {
            visit.reset();
            enterState(PetState::StopWalk, "stop", now);
            return;
        }
        double sign = facingLeft ? -1 : 1;
        if (sync) walkSpeed = strideSpeed();
        walkElapsed = clipTime;
        double travel = sync ? step.distance * panelW() / pack.manifest.frameWidth
                             : walkSpan * ((genericGaitClock()
                                 ? Gait::quantizedTime(walkElapsed, clip.spec.fps, travelTime)
                                 : walkElapsed) / travelTime);
        double x = clampd(walkOrigin + sign * travel, area.minX(), area.maxX() - panelW());
        if (x != position.x) {
            position.x = x;
            host->place(position);
        }
        if (sync && deferredWalk && !Gait::late(frameIndex)) {
            enterState(PetState::StopWalk, "stop", now);
            break;
        }
        const int walkCyclesDone = int(walkElapsed / walkCycleSeconds());
        int cyclesLeft = std::max(0, walkCycles - walkCyclesDone);
        if (!deferredWalk && !midWalkPaused && !visit && walkCyclesDone >= 1 && cyclesLeft >= 1 &&
            companionRnd(0, 1) < midWalkPauseChance(life.mood, walkCyclesDone, cyclesLeft) * dt * 1.8) {
            midWalkPaused = true;
            enterState(PetState::StopWalk, "stop", now);
            break;
        }
        if (walkElapsed >= travelTime - 1e-8) enterState(PetState::StopWalk, "stop", now, 0, true);
        break;
    }
    case PetState::Idle:
        if (deferredWalk) return;
        if (!canAutonomous() || singleTapUntil > 0 || strokes.awaitingReturn(now)) return;
        {
            social.away += dt;
            bool moving = social.lastCursor && hypot2(cursor.x - social.lastCursor->x, cursor.y - social.lastCursor->y) > 2;
            social.lastCursor = cursor;
            bool nearby = position.insetBy(-24, -24).contains(cursor.x, cursor.y);
            if (moving && nearby) {
                bool returning = social.stage >= 2;
                social.rest();
                if (returning && !queuedAction) {
                    if (reminderHoldsSpeech()) return;
                    std::string reply = Rules::returnClip(social.contacts, pack.hasPoses, pack.hasClip("nuzzle"));
                    enterState(PetState::Action, reply, now);
                    bool spoken = speak("return");
                    if (!spoken && social.contacts < 3) respond("♪");
                    return;
                }
            }
            if (social.away >= Rules::awayDrowsyAfter(localHour()) && social.stage < 2) {
                social.stage = 2;
                enterState(PetState::Action, "drowsy", now);
                respond("zZ");
                return;
            }
            if (social.away >= 45 && social.stage == 0) {
                social.stage = 1;
                enterState(PetState::Action, "look", now);
                respond("?");
                return;
            }
            if (social.stage >= 2) {
                if (social.away < 150) return;
                social.rest();
                stateTimeLeft = 3;
                nextLifeAt = now + 18;
            }
        }
        stateTimeLeft -= dt;
        if (exploring && seekSill && !visit && now >= nextVisitAt) {
            nextVisitAt = now + companionRnd(18, 36);
            if (auto sillHit = nearbySill(area)) { startVisit(*sillHit, area, now); return; }
        }
        if (now >= nextLifeAt) {
            nextLifeAt = now + companionRnd(18, 38);
            auto pick = nextLifeAction();
            if (pick != "idle") { facingLeft = false; enterState(PetState::Action, pick, now); return; }
        }
        if (mode == CompanionMode::Free && stateTimeLeft <= 0) chooseTarget(area);
        break;
    }
}

bool Companion::handlePetting(Pt cursor, double now, bool buttonDown) {
    const bool inside = position.contains(cursor.x, cursor.y);
    if (inside) pettingDwell += 0.03;
    else pettingDwell = 0;
    if (Product::hoverVisible(hoverMachine) || !strokesEnabled || !canClick() || lowPower() || motionReduced() || state != PetState::Idle || seat || held ||
        singleTapUntil > 0 || buttonDown || !inside ||
        !Polish::pettingAllowed(true, false, false, lastCursorSpeed, pettingDwell)) {
        petting.interrupt();
        return false;
    }
    double nx = (cursor.x - position.x) / panelW();
    double ny = (cursor.y - position.y) / panelH();
    bool over = visibleAlpha({cursor.x - position.x, cursor.y - position.y}) * 255 > pack.manifest.alphaThreshold;
    auto reply = petting.sample(nx, ny, now, over && !headPatPack(nx, ny, false, pack), false);
    if (!reply) return false;
    social.contact(now);
    savePrefs();
    inactivity.note(now);
    life.noteInteraction();
    const std::string action = *reply == "nuzzle" && !pack.hasClip(*reply) ? "look" : *reply;
    life.remember(action);
    bool spoken = speak("pat");
    trigger(action);
    if (!spoken && action != "nuzzle") respond("♪");
    return true;
}

bool Companion::handleWelcome(Pt cursor, double now, bool buttonDown) {
    bool moved = lastUserCursor && hypot2(cursor.x - lastUserCursor->x, cursor.y - lastUserCursor->y) > 2.5;
    lastUserCursor = cursor;
    bool welcome = inactivity.observe(now, moved || buttonDown);
    if (!welcome || !canAutonomous()) return false;
    if (state != PetState::Idle || seat || refuge) return false;
    if (reminderHoldsSpeech()) return false;
    std::string reply = Rules::returnClip(social.contacts, pack.hasPoses, pack.hasClip("nuzzle"));
    life.remember(reply);
    life.noteInteraction();
    enterState(PetState::Action, reply, now);
    bool spoken = speak("return");
    if (!spoken && social.contacts < 3) respond("♪");
    return true;
}
