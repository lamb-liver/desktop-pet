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

bool Companion::nearTapAnchor(Pt p) const {
    if (singleTapUntil <= 0 || host->uptime() > singleTapUntil || !sameTapSeat()) return false;
    const Pt tolerance = host->doubleClickTolerance();
    return std::abs(p.x - grabStart.x) <= tolerance.x && std::abs(p.y - grabStart.y) <= tolerance.y;
}

void Companion::confirmTap() {
    singleTapUntil = 0;
    tapActionID.clear();
    if (interactive() && sameTapSeat() && !held && !passThrough() && !menuOpen && !dragged && canClick()) {
        if (social.contact(host->uptime())) savePrefs();
        const std::string key = grabbedDialogue.empty() ? Rules::zoneName(grabbedZone) : grabbedDialogue;
        speak(tapRepeat.note(key, host->uptime()) ? "repeat" : key);
    }
}

void Companion::tap(int count) {
    const double now = host->uptime();
    if (state == PetState::Action && activeClipID == "stretch" && now < stretchGuardUntil) return;
    inactivity.note(now);
    life.noteInteraction();
    if (count == 2 && secondAtAnchor) {
        tapRepeat.reset();
        if (pack.stretchEnabled()) {
            // Only the action started by our first click may be interrupted.
            if (state == PetState::Action && activeClipID == tapActionID)
                enterState(PetState::Action, "stretch", now);
            else if (state != PetState::Action) trigger("stretch");
            respond("✦");
        }
        return;
    }
    const bool shoe = grabbedZone == PetTouch::LeftShoe || grabbedZone == PetTouch::RightShoe;
    const bool optionalReply = seat ? pack.hasClip(shoe ? "swing" : "seatpat") :
        (shoe && pack.hasClip(touchReply(grabbedZone)));
    const bool useZone = canClick() && (pack.hasPoses || !pack.characterZones.empty() || optionalReply);
    PetTouch zone = useZone ? grabbedZone : PetTouch::Coat;
    if (emoteGlyph != "heart") {
        respond(tapGlyph(zone));
        if (!emoteGlyph.empty()) {
            emoteAge = .06;
            emoteDuration = .38;
            host->requestRedraw();
        }
    }
    tapSeatID = seat ? std::optional{seat->id} : std::nullopt;
    tapActionID.clear();
    if (seat) standAt = std::max(standAt, now + 6);
    const auto reply = tapAction(zone, seat.has_value(), pack);
    if (canClick() && !reply.empty()) {
        if (seat && state == PetState::Perched && activeClipID != reply)
            enterState(PetState::Perched, reply, now);
        else if (!seat && state == PetState::Idle) {
            visit.reset();
            facingLeft = false;
            enterState(PetState::Action, reply, now, reply == "nuzzle" ? 2 : 0);
            tapActionID = reply;
        }
    }
    singleTapUntil = now + host->doubleClickInterval();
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
    if (seatApproach || drop || state == PetState::Rising) {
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
    if (!interactive() || passThrough()) return;
    releasePose={};
    releaseBridge.reset();
    releaseBridgeClip.reset();
    if (deferredWalk) {
        cancelPendingTurn();
        visit.reset();
    }
    secondAtAnchor = nearTapAnchor(p);
    pendingClicks = 1;
    if (!secondAtAnchor && singleTapUntil > 0) confirmTap();
    grabMayStroke = grabMoved = false;
    grabStrokeReply.reset();
    if (!secondAtAnchor) {
        double nx = (p.x - position.x) / panelW(), ny = (p.y - position.y) / panelH();
        grabbedZone = touchPack(nx, ny, seat.has_value(), pack);
        grabbedDialogue = touchDialogueKey(nx, ny, seat.has_value(), pack);
        if (currentPackId == "dereqina" && pack.characterZones.empty() && pack.hitZones.hasBeret() &&
            faceContains(nx, ny, seat.has_value(), panelW(), panelH())) {
            grabbedZone = PetTouch::Head;
            grabbedDialogue = "face";
        }
        grabMayStroke = !Product::hoverVisible(hoverMachine) && strokesEnabled && canClick() && !motionReduced() && !lowPower() &&
            state == PetState::Idle && !seat && headPatPack(nx, ny, false, pack) && hitTest(p);
    }
    curiosity.reset(5);
    motion = FollowThrough();
    social.rest();
    if (canClick() && pack.hasPoses) pack.requestClip("look");
    const bool protectedStretch = state == PetState::Action && activeClipID == "stretch" && host->uptime() < stretchGuardUntil;
    if (!protectedStretch) emoteGlyph.clear();
    if (!protectedStretch && (grabbedZone == PetTouch::Head || grabbedZone == PetTouch::Beret)) {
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
            const double headLimit = clampd(22 * bodyScale(), 16.5 * panelUnit(screen), 26 * panelUnit(screen));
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
        } else grabSpeech.noteLift(speak("lift"));
        tapRepeat.reset();
        if (pack.hasClip("wriggle") && canClick()) pack.requestClip("wriggle");
        pack.requestClip("rise");
        if (pack.hasDragWind() && canClick() && !lowPower() && !motionReduced()) pack.requestClip("wind");
        bool fromSeat = seat.has_value() || (shown && (shown->spec.id == "perch" || shown->spec.id == "swing" ||
                                                       shown->spec.id == "seatpat" || shown->spec.id == "seattilt" ||
                                                       shown->spec.id == "sit"));
        // Idle is pinned. Never carry a seated pose into the air while the
        // first held clip is still decoding.
        if (fromSeat) {
            setSample(pack.acquire("idle"), 0, false);
            prevShown.reset();
            crossfade = 1;
            crossfadeElapsed = crossfadeDuration;
        }
        if (pack.externalGrab || contactClock() || sway.grip) sway = DragSway{};
        lastGrabUpdate = now;
        windGate = HeldVariantGate{};
        if (modernMotion() || contactClock()) motion = FollowThrough{};
        liftTime = fromSeat ? now - Rules::kHeldPoseDelay : now;
        singleTapUntil = 0;
        queuedAction.reset();
    }
    lastPointer = p;
    dragMotion.sample(p, now);
    dragged = true;
    inactivity.note(now);
    life.noteInteraction();
    visit.reset();
    seat.reset();
    seatApproach.reset();
    queuedAction.reset();
    invalidSeatSince = -1;
    insideShelf = false;
    auto screens = host->screens();
    const auto* next = DesktopLayout::screenAt(screens, p);
    bool crossed = next && (next->key != screen.key || panelUnit(*next) != panelUnit(screen));
    if (crossed) {
        screen = *next;
        windGate = HeldVariantGate{};
        if (modernMotion() || contactClock()) motion = FollowThrough{};
    }
    const auto placement = DesktopLayout::drag(p, {held->x, held->y, grabPanelW, grabPanelH},
                                               crossed, screen.visible, panelW(), panelH());
    held = Pt{placement.anchor.x, placement.anchor.y};
    grabPanelW = placement.anchor.panelW;
    grabPanelH = placement.anchor.panelH;
    position = placement.frame;
    host->place(position);
    updateHeldPose(now);
}

void Companion::updatePreview() {
    if (!dragged || !held || !interactive() || passThrough()) {
        preview.reset();
        sillGuide.reset();
        return;
    }
    auto hit = sill(sitPoint(), lastPointer);
    if (!hit) { preview.reset(); sillGuide.reset(); return; }
    preview = hit;
    sillGuide = hit->line.offsetBy(-position.x, -position.y);
}

void Companion::updateHeldPose(double now) {
    updatePreview();
    speakHeld(now);
    double t = now - liftTime - Rules::kHeldPoseDelay;
    Vec v = dragMotion.velocity(now);
    const auto* wind = pack.clipSpec("wind");
    int level = !wind || lowPower() || motionReduced() ? -1 : motion.sample(v, now, bodyScale()).value_or(-1);
    if (level >= 0 && wind->windGroups == 1) level = 0;
    const bool suspended = pack.externalGrab || contactClock() || modernMotion();
    const double dt = suspended ? clampd(now - lastGrabUpdate, 0, 0.05) : 1.0 / 30.0;
    const bool stableWind = modernMotion() || contactClock();
    const double fadeDt = stableWind ? std::max(0., now-lastGrabUpdate) : dt;
    if (stableWind && fadeDt > .3) windGate = HeldVariantGate{};
    lastGrabUpdate = now;
    auto advanceFade = [&] {
        if (!prevShown) return;
        crossfadeElapsed += fadeDt;
        if (crossfadeDuration <= 0 || crossfadeElapsed >= crossfadeDuration) { prevShown = nullptr; crossfade = 1; }
        else {
            double u = crossfadeElapsed / crossfadeDuration;
            crossfade = u*u*(3-2*u);
        }
    };
    if (stableWind) advanceFade();
    if (stableWind) {
        if (lowPower() || motionReduced()) { windGate = HeldVariantGate{}; level = -1; }
        else level = windGate.sample(level, now, !prevShown);
    }
    if (t >= 0 && canClick() && pack.hasHeldClips()) {
        const auto calm = pack.hasClip("wriggle") ? "wriggle" : "idle";
        const int windPeriod = wind ? wind->windPeriod() : 1;
        auto cHandle = pack.requestClip(level >= 0 ? "wind" : calm);
        if (!cHandle && stableWind && shown && heldClip(shown->spec.id)) {
            cHandle = shown;
            level = shown->spec.id == "wind" ? shownIndex / windPeriod : -1;
        }
        if (!cHandle && level >= 0) {
            level = -1;
            cHandle = pack.requestClip(calm);
        }
        if (cHandle) {
            const auto& c = *cHandle;
            const double f = pack.externalGrab ? t + 0.003 : std::min(t, 2.4) + std::max(0.0, t - 2.4) * 0.36;
            auto phase = [&](const PackClipSpec& spec, int group) {
                const int period = group >= 0 ? windPeriod : spec.frames;
                return std::max(0, group) * period + int(std::fmod(f * spec.fps, period));
            };
            const int index = phase(c.spec, level);
            const bool entering = !shown || (shown->spec.id != c.spec.id &&
                (!heldClip(shown->spec.id) || c.spec.id == "idle"));
            const bool variant = (pack.externalGrab || stableWind) && shown && heldVariantChanged(shown->spec.id, shownIndex, c.spec.id, index, windPeriod);
            // A delayed asynchronous clip must not interrupt the current blend.
            const bool waitForBlend = variant && stableWind && prevShown;
            if (!waitForBlend && (entering || variant)) {
                // Do not restart for ordinary phase changes. Reversal during a blend
                // starts from the dominant held sample, not two mixed silhouettes.
                if (!(variant && prevShown && heldClip(prevShown->spec.id) && crossfade < 0.5)) {
                    prevShown = shown;
                    prevIndex = shownIndex;
                    prevFlip = shownFlip;
                }
                crossfade = 0;
                crossfadeElapsed = 0;
                crossfadeDuration = motionReduced() ? 0 : (variant ? 0.09 : 0.12);
                if (crossfadeDuration <= 0) {
                    prevShown.reset(); crossfade = 1; crossfadeElapsed = 0;
                } else if (variant && stableWind) {
                    // For widely separated silhouettes use only a brief fade,
                    // rather than a hard cut or a long double-body blend.
                    int different = 0, either = 0;
                    for (int y=0; y<32; ++y) for (int x=0; x<32; ++x) {
                        double nx=(x+.5)/32., ny=(y+.5)/32.;
                        bool a=shown->alpha(shownIndex,nx,ny,shownFlip)>.1;
                        bool b=c.alpha(index,nx,ny,false)>.1;
                        either += a || b; different += a != b;
                    }
                    if (either == 0 || double(different)/either > .22)
                        crossfadeDuration = .06;
                }
            }
            if (!waitForBlend) setSample(cHandle, index, false);
            else if (shown) {
                const int oldLevel = shown->spec.id == "wind" ? shownIndex / windPeriod : -1;
                setSample(shown, phase(shown->spec, oldLevel), false);
            }
        }
    }
    if (!stableWind) advanceFade();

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
    // Calibrated release poses are bound to exact samples, never a blended image.
    if (dragged && (pack.externalGrab || modernMotion() || contactClock()) && shown && prevShown && heldClip(shown->spec.id) && heldClip(prevShown->spec.id)) {
        if (crossfade < .5) setSample(prevShown, prevIndex, prevFlip);
        prevShown.reset();
        crossfade = 1;
        crossfadeElapsed = crossfadeDuration;
    }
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
        if (reply == "nuzzle" && !pack.hasClip(reply)) reply = "look";
        speak("pat");
        trigger(reply);
        return;
    }
    if (!grabMoved && !drop) tap(clicks);
}
