#include "contact_clock.hpp"
#include "companion.hpp"
#include "motion.hpp"
#include "rules.hpp"
#include "companion_rng.hpp"
#include <algorithm>
#include <cmath>

void Companion::tick() {
    if (!host) return;
    if (deferredWalk && (menuOpen || interaction.held || mode != CompanionMode::Free || !canAutonomous())) {
        cancelPendingTurn();
        visit.reset();
    }
    if (shielded && *shielded) {
        host->hideChrome();
        return;
    }
    const double now = host->uptime();
    const double elapsed = std::max(0.0, now - previousTime);
    const Pt cursor = host->cursor();
    const auto& last = interaction.lastUserCursor;
    const double distance = last && now >= previousTime ? hypot2(cursor.x - last->x, cursor.y - last->y) : 0;
    interaction.lastCursorSpeed = elapsed > .5 ? 0 : distance / std::max(.008, elapsed);
    interaction.lastUserCursor = cursor;
    const double dt = elapsed > 0.5 ? 0 : Polish::clampFrameDt(elapsed);
    previousTime = now;
    if (menuOpen) return;
    pack.pollClips();
    flushDeferredWidth();
    maybeShowIntro(now);
    life.tick(dt);
    squash.advance(dt);
    if (!interaction.held) sway.advance(0, dt, false, motionReduced() ? 0 : 1);
    if (motionReduced()) {
        walkSpeed = 0;
        if (walking() && mode == CompanionMode::Free) enterState(PetState::StopWalk, "stop", now);
    }
    interaction.dragTilt = sway.angle;
    if (deferredWalk && state == PetState::Idle && deferredWalk->ready(dt) &&
        (!contactClock() || !renderState.prevShown)) {
        const auto turn = *deferredWalk;
        cancelPendingTurn();
        facingLeft = turn.left;
        planWalk(turn.goal, screen.visible, now);
    }
    if (interaction.held) {
        if (interaction.dragged) updateHeldPose(now);
        else if (state == PetState::Idle && !interaction.secondAtAnchor && canClick() && pack.hasPoses && !seat) {
            if (auto look = pack.requestClip("look"))
                setSample(look, std::min(look->spec.frames - 1, 2), false);
        }
        host->setPassThrough(false);
        host->requestRedraw();
        return;
    }
    const auto [asset, flip] = playbackFor(activeClipID);
    auto clipHandle = pack.acquire(asset);
    // acquire can return an empty placeholder if even idle is unavailable.
    if (!clipHandle || clipHandle->spec.frames <= 0) return;
    const auto sample = advanceClipSample(*clipHandle, dt);
    advanceFade(dt);
    const auto previousSample = renderState.shown;
    setSample(clipHandle, frameIndex, flip);
    sampleReleaseBridge();

    updateGaze(cursor, dt);
    if (!emoteGlyph.empty()) {
        emoteAge += dt;
        if (emoteAge >= emoteDuration) { emoteGlyph.clear(); renderState.lastDrawnIndex = -1; }
    }
    if (interaction.singleTapUntil > 0 && now >= interaction.singleTapUntil) confirmTap(now);
    const auto sampledState = state;
    updateHoYoLABEnergy(now);
    checkReminders(now);
    maybeMorningGreet(now);
    // A drag that began outside the pet must stay with its original window.
    const bool buttonDown = host->buttons() != 0;
    host->setPassThrough(buttonDown || !hitTest(cursor));
    host->syncChrome();
    syncRedrawState(previousSample);

    // A reminder can replace the sampled clip. Its first frame must not inherit
    // the old clip's completion or advance twice in the same tick.
    if (refuge || state != sampledState) return;
    Rect area = screen.visible;
    bool exploring = canAutonomous() && mode == CompanionMode::Free;
    if (auto x = curiosity.observe(cursor, position, area, dt,
                                   exploring && !deferredWalk && Polish::approachAllowed(approachCursor, buttonDown, buttonDown, interaction.lastCursorSpeed) &&
                                       state == PetState::Idle && !seat &&
                                       interaction.singleTapUntil <= 0 && social.stage < 2 && !interaction.strokes.awaitingReturn(now))) {
        double stop = Polish::approachStopX(cursor.x, position.midX(), panelW(), area.minX(), area.maxX());
        if (planWalk(stop, area, now)) { social.rest(); nextVisitAt = std::max(nextVisitAt, now + 12); return; }
    }
    if (handleWelcome(now, buttonDown || distance > 2.5)) return;
    if (handlePetting(cursor, now, dt, buttonDown)) return;
    if (handleHeadStrokes(cursor, now, buttonDown)) return;
    advanceStateMachine(area, cursor, now, dt, *clipHandle, sample, exploring);
}

Companion::ClipSample Companion::advanceClipSample(const LoadedClip& clip, double dt) {
    const bool cruising = state == PetState::Walk && walkGoal;
    const bool sync = cruising && contactClock();
    const double travelTime = std::max(.20, walkCycles * walkCycleSeconds());
    Gait::Step step{};
    if (sync) {
        step = Gait::advance(*contactClock(), walkElapsed, dt, walkCycles, facingLeft);
        clipTime = step.elapsed;
    }
    else if (drop || hop) clipTime += std::min(dt, 0.05);
    else if (state == PetState::StopWalk && deferredWalk && contactClock() && !renderState.prevShown)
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
    else clipTime += dt;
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
    return {finished, dur, travelTime, sync ? std::optional{step.distance} : std::nullopt};
}

void Companion::sampleReleaseBridge() {
    if (!renderState.releaseBridge) return;
    auto bridge = renderState.releaseBridgeClip ? renderState.releaseBridgeClip : pack.acquire(*renderState.releaseBridge);
    if (bridge && bridge->spec.id == *renderState.releaseBridge) {
        const bool settle = *renderState.releaseBridge == "settle";
        const auto& spec = bridge->spec;
        // Settle follows the authored clock. Flight ends at ground contact.
        const double frame = settle ? Gait::frame(clipTime, spec.fps) :
            clipTime / std::max(0.01, drop ? drop->contactTime() : 0.01) * spec.frames;
        if (frame >= 0 && frame < spec.frames) {
            setSample(bridge, int(frame), false);
            return;
        }
    }
    renderState.releaseBridge.reset();
    renderState.releaseBridgeClip.reset();
}

void Companion::updateGaze(Pt cursor, double dt) {
    if (interaction.singleTapUntil > 0 || state != PetState::Idle || !canClick() || renderState.prevShown || lowPower() || motionReduced() || !pack.hasClip("gaze")) return;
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
        if (gazeHandle && gazeHandle->spec.id == name && pose >= 0 && pose < gazeHandle->spec.frames)
            setSample(gazeHandle, pose, false);
    } else social.watching = 0;
    // Leaving gaze keeps clipTime so idle breathing does not restart.
}

void Companion::updateHoYoLABEnergy(double now) {
    if (!hoyolab.linked) return;
    const double wall = host->unixNow();
    refreshHoYoLABAt(false, wall);
    if (!hoyolab.energy) return;
    const auto live = hoyolab.energy->live(wall);
    batteryFrac = double(live.current) / std::max(1, live.max);
    if (live.current < live.max) {
        hoyolab.announcedFull = false;
        return;
    }
    if (reminderDueAt(wall) || now < reminderGate || !interactive() || refuge) return;
    if (Polish::mayAnnounceFull(*hoyolab.energy, wall, energyFreshnessAt(wall), hoyolab.announcedFull)) {
        hoyolab.announcedFull = true;
        const auto maximum = std::to_string(live.max);
        speakAt(now, "full", "絕區零電量已回滿（" + maximum + "/" + maximum + "）", true);
    }
}

void Companion::syncRedrawState(const ClipHandle& previousSample) {
    // Idle frames are 15 fps. Redrawing every 33 ms tick wastes CPU when the pose did not change.
    int fadeKey = int(renderState.crossfade * 40);
    int tiltKey = int(interaction.dragTilt * 10);
    int squashKey = int(squash.scaleY * 100);
    int releaseWarpKey = int(releasePoseStrength() * 100);
    bool poseChanged = renderState.shown != previousSample || releaseWarpKey != renderState.lastDrawnReleaseWarp ||
                       renderState.shownIndex != renderState.lastDrawnIndex || fadeKey != renderState.lastDrawnFade || tiltKey != renderState.lastDrawnTilt ||
                       squashKey != renderState.lastDrawnSquash || renderState.shownFlip != renderState.lastDrawnFlip || !emoteGlyph.empty();
    if (poseChanged) {
        renderState.lastDrawnReleaseWarp = releaseWarpKey;
        renderState.lastDrawnIndex = renderState.shownIndex;
        renderState.lastDrawnFade = fadeKey;
        renderState.lastDrawnTilt = tiltKey;
        renderState.lastDrawnSquash = squashKey;
        renderState.lastDrawnFlip = renderState.shownFlip;
        host->requestRedraw();
    }
}

bool Companion::handleHeadStrokes(Pt cursor, double now, bool buttonDown) {
    if (Product::hoverVisible(hoverMachine) || !strokesEnabled || !canClick() || quiet() ||
        motionReduced() || lowPower() || renderState.prevShown || state != PetState::Idle || seat ||
        interaction.singleTapUntil > 0 || !position.contains(cursor.x, cursor.y) ||
        !Polish::pettingAllowed(true, buttonDown, buttonDown, interaction.lastCursorSpeed, interaction.pettingDwell)) {
        interaction.strokes.interrupt();
        return false;
    }
    const Pt local{cursor.x - position.x, cursor.y - position.y};
    const double x = local.x / panelW();
    if (!headPatPack(x, local.y / panelH(), false, pack) || visibleAlpha(local) * 255 <= pack.manifest.alphaThreshold) {
        interaction.strokes.interrupt();
        return false;
    }
    auto response = interaction.strokes.sample(x, now);
    if (!response) return false;
    social.contact(now);
    savePrefs();
    std::string reply = *response;
    if (pack.hasClip("nuzzle") && social.contacts >= 3 && (reply == "look" || (social.contacts == 8 && reply == "drowsy")))
        reply = "nuzzle";
    if (reply == "nuzzle" && !pack.hasClip(reply)) reply = "look";
    const bool spoken = speakAt(now, "pat");
    trigger(reply);
    if (!spoken && reply == "drowsy") respond("zZ");
    else if (!spoken && reply == "tuck") respond("✦");
    return true;
}

void Companion::advanceStateMachine(Rect area, Pt cursor, double now, double dt, const LoadedClip& clip,
                                    const ClipSample& sample, bool exploring) {
    const bool finished = sample.finished;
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
            if (finished || clipTime >= sample.duration || !canClick()) {
                bool complete = canClick() && (finished || clipTime >= sample.duration);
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
                    if (renderState.prevShown) renderState.crossfadeDuration = std::min(renderState.crossfadeDuration, deferredWalk->remaining);
                }
            }
        }
        break;
    case PetState::Walk:
        advanceWalk(area, now, dt, clip.spec.fps, sample);
        break;
    case PetState::Idle:
        advanceIdle(area, cursor, now, dt, exploring);
        break;
    }
}

void Companion::advanceWalk(Rect area, double now, double dt, double fps, const ClipSample& sample) {
    const double travelTime = sample.travelTime;
    if (mode != CompanionMode::Free || !walkGoal) {
        visit.reset();
        enterState(PetState::StopWalk, "stop", now);
        return;
    }
    double sign = facingLeft ? -1 : 1;
    if (sample.contactDistance) walkSpeed = strideSpeed();
    walkElapsed = clipTime;
    double travel = sample.contactDistance ? *sample.contactDistance * panelW() / pack.manifest.frameWidth
                         : walkSpan * ((genericGaitClock()
                             ? Gait::quantizedTime(walkElapsed, fps, travelTime)
                             : walkElapsed) / travelTime);
    double x = clampd(walkOrigin + sign * travel, area.minX(), area.maxX() - panelW());
    if (x != position.x) {
        position.x = x;
        host->place(position);
    }
    if (sample.contactDistance && deferredWalk && !Gait::late(frameIndex)) {
        enterState(PetState::StopWalk, "stop", now);
        return;
    }
    const int walkCyclesDone = int(walkElapsed / walkCycleSeconds());
    int cyclesLeft = std::max(0, walkCycles - walkCyclesDone);
    if (!deferredWalk && !midWalkPaused && !visit && walkCyclesDone >= 1 && cyclesLeft >= 1 &&
        companionRnd(0, 1) < midWalkPauseChance(life.mood, walkCyclesDone, cyclesLeft) * dt * 1.8) {
        midWalkPaused = true;
        enterState(PetState::StopWalk, "stop", now);
        return;
    }
    if (walkElapsed >= travelTime - 1e-8) enterState(PetState::StopWalk, "stop", now, 0, true);
}

void Companion::advanceIdle(Rect area, Pt cursor, double now, double dt, bool exploring) {
    if (deferredWalk) return;
    if (!canAutonomous() || interaction.singleTapUntil > 0 || interaction.strokes.awaitingReturn(now)) return;
    {
        social.away += dt;
        bool moving = social.lastCursor && hypot2(cursor.x - social.lastCursor->x, cursor.y - social.lastCursor->y) > 2;
        social.lastCursor = cursor;
        bool nearby = position.insetBy(-24, -24).contains(cursor.x, cursor.y);
        if (moving && nearby) {
            bool returning = social.stage >= 2;
            social.rest();
            if (returning && !queuedAction) {
                triggerReturnGreeting(now, false);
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
}

bool Companion::handlePetting(Pt cursor, double now, double dt, bool buttonDown) {
    const bool inside = position.contains(cursor.x, cursor.y);
    if (inside) interaction.pettingDwell += dt;
    else interaction.pettingDwell = 0;
    if (Product::hoverVisible(hoverMachine) || !strokesEnabled || !canClick() || quiet() || lowPower() ||
        motionReduced() || renderState.prevShown || state != PetState::Idle || seat || interaction.held ||
        interaction.singleTapUntil > 0 || buttonDown || !inside ||
        !Polish::pettingAllowed(true, false, false, interaction.lastCursorSpeed, interaction.pettingDwell)) {
        interaction.petting.interrupt();
        return false;
    }
    double nx = (cursor.x - position.x) / panelW();
    double ny = (cursor.y - position.y) / panelH();
    bool over = visibleAlpha({cursor.x - position.x, cursor.y - position.y}) * 255 > pack.manifest.alphaThreshold;
    auto reply = interaction.petting.sample(nx, ny, now, over && !headPatPack(nx, ny, false, pack), false);
    if (!reply) return false;
    social.contact(now);
    savePrefs();
    inactivity.note(now);
    life.noteInteraction();
    const std::string action = *reply == "nuzzle" && !pack.hasClip(*reply) ? "look" : *reply;
    life.remember(action);
    bool spoken = speakAt(now, "pat");
    trigger(action);
    if (!spoken && action != "nuzzle") respond("♪");
    return true;
}

bool Companion::handleWelcome(double now, bool active) {
    if (!inactivity.observe(now, active) || !canAutonomous()) return false;
    if (state != PetState::Idle || seat || refuge) return false;
    return triggerReturnGreeting(now, true);
}

bool Companion::triggerReturnGreeting(double now, bool recordLife) {
    if (reminderHoldsSpeech()) return false;
    std::string reply = Rules::returnClip(social.contacts, pack.hasPoses, pack.hasClip("nuzzle"));
    if (recordLife) {
        life.remember(reply);
        life.noteInteraction();
    }
    enterState(PetState::Action, reply, now);
    bool spoken = speakAt(now, "return");
    if (!spoken && social.contacts < 3) respond("♪");
    return true;
}
