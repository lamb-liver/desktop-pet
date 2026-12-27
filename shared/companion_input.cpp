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

void Companion::respond(const std::string& glyph) {
    if (!emotesEnabled || passThrough() || !interactive()) return;
    if (motionReduced()) {
        emoteGlyph = glyph;
        emoteAge = 0;
        emoteDuration = 1.35;
        emoteDrift = 0;
        return;
    }
    emoteGlyph = glyph;
    emoteAge = 0;
    emoteDuration = 1.35;
    emoteDrift = 3;
}

void Companion::confirmTap() {
    singleTapUntil = 0;
    anticipation.reset();
    double now = host->uptime();
    if (interactive() && seatedTap == seat.has_value() && !held && !passThrough() && !menuOpen && !dragged) {
        bool spoken = false;
        if (canClick()) {
            const std::string key = grabbedDialogue.empty() ? Rules::zoneName(grabbedZone) : grabbedDialogue;
            spoken = speak(tapRepeat.note(key, now) ? "repeat" : key);
        }
        if (!spoken) respond(tapGlyph(grabbedZone));
        if (!canClick()) return;
        const auto reply = tapAction(grabbedZone, seat.has_value(), pack);
        // Ordinary taps do not enqueue long animations behind current
        // activities. Explicit menu actions/double clicks still may queue.
        if (reply.empty()) return;
        if (seat && state == PetState::Perched && activeClipID != reply)
            enterState(PetState::Perched, reply, now);
        else if (!seat && state == PetState::Idle) trigger(reply);
    }
}

void Companion::tap(int count) {
    singleTapUntil = 0;
    anticipation.reset();
    double now = host->uptime();
    if (canClick() && count == 1 && social.contact(now)) savePrefs();
    inactivity.note(now);
    life.noteInteraction();
    if (count >= 2) {
        tapRepeat.reset();
        if (count == 2 && pack.stretchEnabled()) {
            trigger("stretch");
            respond("✦");
        }
        return;
    }
    PetTouch zone = canClick() && (pack.hasPoses || !pack.characterZones.empty()) ? grabbedZone : PetTouch::Coat;
    // Immediate acknowledgement does not affect the dialogue cooldown or
    // commit a single-click action before the double-click window closes.
    if (emoteGlyph != "heart" && (!canClick() || quiet() || state == PetState::Action ||
        tapAction(zone, seat.has_value(), pack).empty())) respond(tapGlyph(zone));
    seatedTap = seat.has_value();
    singleTapUntil = now + host->doubleClickInterval();
    if (seat) {
        standAt = std::max(standAt, now + 6);
        return;
    }
    if (state == PetState::Idle && canClick() && pack.hasPoses && !tapAction(zone, false, pack).empty()) {
        anticipation = {"look", now};
        pack.prefetch("look");
    }
    pendingClicks = 1;
}

void Companion::trigger(const std::string& clipID) {
    singleTapUntil = 0;
    if (refuge || (shielded && *shielded) || !pack.hasClip(clipID) || (clipID == "stretch" && !pack.stretchEnabled())) return;
    double now = host->uptime();
    social.rest();
    if (state == PetState::Action) {
        if (activeClipID != clipID) queuedAction = clipID;
        return;
    }
    if (walking()) {
        visit.reset();
        queuedAction = clipID;
        if (state != PetState::StopWalk) enterState(PetState::StopWalk, "stop", now);
        return;
    }
    if (drop || state == PetState::Rising) {
        queuedAction = clipID;
        return;
    }
    if (seat) {
        stayOnSill = false;
        queuedAction = clipID;
        enterState(PetState::Rising, "rise", now);
        return;
    }
    visit.reset();
    facingLeft = false;
    enterState(PetState::Action, clipID, now);
}

void Companion::grab(Pt p) {
    releasePose={};
    if (deferredWalk) {
        cancelPendingTurn();
        visit.reset();
    }
    grabMayStroke = grabMoved = false;
    grabStrokeReply.reset();
    {
        double nx = (p.x - position.x) / panelW(), ny = (p.y - position.y) / panelH();
        grabbedZone = touchPack(nx, ny, seat.has_value(), pack);
        grabbedDialogue = touchDialogueKey(nx, ny, seat.has_value(), pack);
        grabMayStroke = strokesEnabled && canClick() && !motionReduced() && !lowPower() &&
            state == PetState::Idle && !seat && headPatPack(nx, ny, false, pack) && hitTest(p);
    }
    curiosity.reset(5);
    motion = FollowThrough();
    social.rest();
    if (canClick() && pack.hasPoses) pack.prefetch("look");
    emoteGlyph.clear();
    if (grabbedZone == PetTouch::Head || grabbedZone == PetTouch::Beret) {
        respond("heart");
        if (!emoteGlyph.empty()) {
            // Draw a visible first frame even before the next animation tick.
            emoteDuration = 0.36;
            emoteAge = 0.06;
            host->requestRedraw();
        }
    }
    strokes.interrupt();
    if (grabMayStroke) strokes.sample((p.x - position.x) / panelW(), host->uptime());
    singleTapUntil = 0;
    anticipation.reset();
    queuedAction.reset();
    preview.reset();
    sillGuide.reset();
    if (hop) dropToFloor(host->uptime());
    held = Pt{p.x - position.x, p.y - position.y};
    grabPanelW = panelW();
    grabPanelH = panelH();

    hop.reset();
    dragMotion.begin(p, host->uptime());
    grabStart = p;
    lastPointer = p;
    dragged = false;
}

void Companion::drag(Pt p) {
    if (!held) return;
    if (grabStrokeReply) { lastPointer = p; return; }
    double now = host->uptime();
    if (!dragged) {
        double dx = p.x - grabStart.x, dy = p.y - grabStart.y;
        bool exceeded = Polish::dragExceeded(dx, dy);
        grabMoved = grabMoved || exceeded;
        if (grabMayStroke) {
            // Match the macOS distinction: small horizontal return strokes pet;
            // a firm outward/vertical movement still picks up the character.
            const double distance = hypot2(dx, dy);
            const double headLimit = clampd(22 * panelW() / 144, 16.5, 26);
            const double nx = (p.x - position.x) / panelW(), ny = (p.y - position.y) / panelH();
            if (distance > headLimit || (distance > 6 && std::abs(dy) > std::abs(dx) + 2) ||
                !headPatPack(nx, ny, false, pack) || !hitTest(p)) {
                grabMayStroke = false;
                strokes.interrupt();
            } else {
                grabStrokeReply = strokes.sample(nx, now);
                lastPointer = p;
                return;
            }
        }
        if (!exceeded) return;
    }
    if (!dragged) {
        if (emoteGlyph == "heart") { emoteGlyph.clear(); lastDrawnIndex = -1; }
        grabSpeech.begin(now);
        if (!seenDragTip && !quiet() && interactive() && !passThrough() && platform == Safety::Platform::Windows) {
            seenDragTip = true;
            host->showHint("拖到視窗上緣，看到導引線就放手", "info", 3, false, 1);
            grabSpeech.noteLift(false);
        } else grabSpeech.noteLift(speak("lift"));
        tapRepeat.reset();
        pack.prefetch("rise");
        if (pack.hasPoses && canClick() && !lowPower() && !motionReduced()) pack.prefetch("wind");
        bool fromSeat = seat.has_value() || (shown && (shown->spec.id == "perch" || shown->spec.id == "swing" ||
                                                       shown->spec.id == "seatpat" || shown->spec.id == "seattilt" ||
                                                       shown->spec.id == "sit"));
        // A seated pose cannot stay in the air. Start the held pose at once.
        if (pack.externalGrab || contactClock() || sway.grip) sway = DragSway{};
        lastGrabUpdate = now;
        liftTime = fromSeat ? now - Rules::kHeldPoseDelay : now;
        singleTapUntil = 0;
        anticipation.reset();
        queuedAction.reset();
    }
    lastPointer = p;
    dragMotion.sample(p, now);
    dragged = true;
    inactivity.note(now);
    life.noteInteraction();
    visit.reset();
    seat.reset();
    queuedAction.reset();
    invalidSeatSince = -1;
    insideShelf = false;
    auto screens = host->screens();
    const auto* next = DesktopLayout::screenAt(screens, p);
    bool crossed = next && next->key != screen.key;
    if (crossed) screen = *next;
    const auto placement = DesktopLayout::drag(p, {held->x, held->y, grabPanelW, grabPanelH},
                                               crossed, screen.visible, panelW(), panelH());
    held = Pt{placement.anchor.x, placement.anchor.y};
    grabPanelW = placement.anchor.panelW;
    grabPanelH = placement.anchor.panelH;
    position = placement.frame;
    host->place(position);
    updateHeldPose(now);
}

void Companion::updatePreview(double now) {
    if (!dragged || !held || !interactive() || passThrough()) {
        preview.reset();
        sillGuide.reset();
        return;
    }
    auto hit = sill(sitPoint(), lastPointer);
    if (!hit) { preview.reset(); sillGuide.reset(); return; }
    preview = hit;
    sillGuide = hit->line.offsetBy(-position.x, -position.y);
    (void)now;
}

void Companion::updateHeldPose(double now) {
    updatePreview(now);
    speakHeld(now);
    double t = now - liftTime - Rules::kHeldPoseDelay;
    Vec v = dragMotion.velocity(now);
    auto level = lowPower() ? std::optional<int>{} : motion.sample(v, now, panelW() / 144.0);
    if (t >= 0 && canRespond() && pack.hasPoses) {
        if (!pack.hasDragWind()) level.reset();
        std::string name = level ? "wind" : "wriggle";
        auto cHandle = pack.acquire(name);
        const auto& c = *cHandle;
        if (c.spec.id == name) {
            const double f = pack.externalGrab ? t + 0.003 : std::min(t, 2.4) + std::max(0.0, t - 2.4) * 0.36;
            const int period = level ? 24 : c.spec.frames;
            const int index = level.value_or(0) * 24 + int(std::fmod(f * c.spec.fps, period));
            if (!shown || (shown->spec.id != "wriggle" && shown->spec.id != "wind")) {
                bool fromSeat = shown && (shown->spec.id == "perch" || shown->spec.id == "swing" ||
                                          shown->spec.id == "seatpat" || shown->spec.id == "seattilt" ||
                                          shown->spec.id == "sit");
                if (fromSeat) {
                    prevShown = nullptr;
                    crossfade = 1;
                    crossfadeElapsed = crossfadeDuration;
                } else {
                    prevShown = shown;
                    prevIndex = shownIndex;
                    prevFlip = shownFlip;
                    crossfade = 0;
                    crossfadeElapsed = 0;
                    crossfadeDuration = motionReduced() ? 0 : 0.12;
                }
            }
            setSample(cHandle, index, false);
        }
    }
    const bool suspended = pack.externalGrab || contactClock();
    const double dt = suspended ? clampd(now - lastGrabUpdate, 0, 0.05) : 1.0 / 30.0;
    lastGrabUpdate = now;
    if (prevShown) {
        crossfadeElapsed += dt;
        if (crossfadeDuration <= 0 || crossfadeElapsed >= crossfadeDuration) { prevShown = nullptr; crossfade = 1; }
        else {
            double u = crossfadeElapsed / crossfadeDuration;
            crossfade = u * u * (3 - 2 * u);
        }
    }
    double clearance = position.y - floorOrigin(screen.visible);
    double freedom = clampd(clearance / 32, 0, 1);
    if (suspended && motionReduced()) sway = DragSway{};
    else {
        if (suspended && held) sway.grip = Pt{held->x / panelW(), held->y / panelH()};
        sway.advance(v.dx, dt, true, preview ? 0 : freedom);
    }
    dragTilt = sway.angle;
}

void Companion::release(int clicks, Pt p) {
    if (!held) return;
    auto shownPreview = preview;
    if (p.x != lastPointer.x || p.y != lastPointer.y) drag(p);
    held.reset();
    // The shown preview is copied above for release validation only. It is
    // never a persistent decoration of the seated/standing sprite.
    preview.reset();
    sillGuide.reset();
    auto strokeReply = std::move(grabStrokeReply);
    grabStrokeReply.reset();
    grabMayStroke = false;
    strokes.interrupt();
    double now = host->uptime();
    previousTime = now;
    if (dragged && tryPerch(sitPoint(), std::nullopt, shownPreview ? &*shownPreview : nullptr, p)) {
        if (sway.grip) { sway = DragSway{}; dragTilt = 0; }
        respond("♪");
        dragged = false;
        grabSpeech.end();
        return;
    }
    if (dragged) {
        dragged = false;
        auto event = grabSpeech.releaseEvent(false, now);
        if (!event.empty()) speak(event);
        grabSpeech.end();
        Vec impulse = dragMotion.release(now);
        dropToFloor(now, DropCause::Release, impulse.dy, impulse.dx);
        return;
    }
    if (strokeReply && canClick() && strokesEnabled) {
        social.contact(now);
        savePrefs();
        inactivity.note(now);
        life.noteInteraction();
        std::string reply = *strokeReply;
        if (pack.hasClip("nuzzle") && social.contacts >= 3 && reply == "look") reply = "nuzzle";
        speak("pat");
        trigger(reply);
        return;
    }
    if (!grabMoved && !drop) tap(clicks);
}
