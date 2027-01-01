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

void Companion::respond(const std::string& glyph, double duration, double initialAge) {
    if (!emotesEnabled || passThrough() || !interactive()) return;
    emoteGlyph = glyph;
    emoteAge = initialAge;
    emoteDuration = duration;
    emoteDrift = motionReduced() ? 0 : 3;
    // A nonzero age makes the first frame visible before the next animation tick.
    if (initialAge > 0 && !glyph.empty()) host->requestRedraw();
}

bool Companion::nearTapAnchor(Pt p) const {
    return interaction.singleTapUntil > 0 && nearTapAnchorAt(p, host->uptime());
}

bool Companion::nearTapAnchorAt(Pt p, double now) const {
    if (interaction.singleTapUntil <= 0 || now > interaction.singleTapUntil || !sameTapSeat()) return false;
    const Pt tolerance = host->doubleClickTolerance();
    return std::abs(p.x - interaction.grabStart.x) <= tolerance.x && std::abs(p.y - interaction.grabStart.y) <= tolerance.y;
}

void Companion::confirmTap(double now) {
    interaction.singleTapUntil = 0;
    interaction.tapActionID.clear();
    if (interactive() && sameTapSeat() && !interaction.held && !passThrough() && !menuOpen && !interaction.dragged && canClick()) {
        if (social.contact(now)) savePrefs();
        const std::string key = interaction.grabbedDialogue.empty() ? Rules::zoneName(interaction.grabbedZone) : interaction.grabbedDialogue;
        speakAt(now, interaction.tapRepeat.note(key, now) ? "repeat" : key);
    }
}

void Companion::tap(int count) {
    const double now = host->uptime();
    if (state == PetState::Action && activeClipID == "stretch" && now < stretchGuardUntil) return;
    inactivity.note(now);
    life.noteInteraction();
    if (count == 2 && interaction.secondAtAnchor) {
        interaction.tapRepeat.reset();
        if (pack.stretchEnabled()) {
            // Only the action started by our first click may be interrupted.
            if (state == PetState::Action && activeClipID == interaction.tapActionID)
                enterState(PetState::Action, "stretch", now);
            else if (state != PetState::Action) trigger("stretch");
            respond("✦");
        }
        return;
    }
    const bool shoe = interaction.grabbedZone == PetTouch::LeftShoe || interaction.grabbedZone == PetTouch::RightShoe;
    const bool optionalReply = seat ? pack.hasClip(shoe ? "swing" : "seatpat") :
        (shoe && pack.hasClip(touchReply(interaction.grabbedZone)));
    const bool useZone = canClick() && (pack.hasPoses || !pack.characterZones.empty() || optionalReply);
    PetTouch zone = useZone ? interaction.grabbedZone : PetTouch::Coat;
    if (emoteGlyph != "heart") respond(tapGlyph(zone), .38, .06);
    interaction.tapSeatID = seat ? std::optional{seat->id} : std::nullopt;
    interaction.tapActionID.clear();
    if (seat) standAt = std::max(standAt, now + 6);
    const auto reply = tapAction(zone, seat.has_value(), pack);
    if (canClick() && !reply.empty()) {
        if (seat && state == PetState::Perched && activeClipID != reply)
            enterState(PetState::Perched, reply, now);
        else if (!seat && state == PetState::Idle) {
            visit.reset();
            facingLeft = false;
            enterState(PetState::Action, reply, now, reply == "nuzzle" ? 2 : 0);
            interaction.tapActionID = reply;
        }
    }
    interaction.singleTapUntil = now + host->doubleClickInterval();
}

void Companion::trigger(const std::string& clipID) {
    interaction.singleTapUntil = 0;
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
    const double now = host->uptime();
    renderState.releasePose={};
    renderState.releaseBridge.reset();
    renderState.releaseBridgeClip.reset();
    if (deferredWalk) {
        cancelPendingTurn();
        visit.reset();
    }
    interaction.secondAtAnchor = nearTapAnchorAt(p, now);
    interaction.pendingClicks = 1;
    if (!interaction.secondAtAnchor && interaction.singleTapUntil > 0) confirmTap(now);
    interaction.grabMayStroke = interaction.grabMoved = false;
    interaction.grabStrokeReply.reset();
    if (!interaction.secondAtAnchor) {
        double nx = (p.x - position.x) / panelW(), ny = (p.y - position.y) / panelH();
        interaction.grabbedZone = touchPack(nx, ny, seat.has_value(), pack);
        interaction.grabbedDialogue = touchDialogueKey(nx, ny, seat.has_value(), pack);
        if (currentPackId == "dereqina" && pack.characterZones.empty() && pack.hitZones.hasBeret() &&
            faceContains(nx, ny, seat.has_value(), panelW(), panelH())) {
            interaction.grabbedZone = PetTouch::Head;
            interaction.grabbedDialogue = "face";
        }
        interaction.grabMayStroke = !Product::hoverVisible(hoverMachine) && strokesEnabled && canClick() && !quiet() && !motionReduced() &&
            state == PetState::Idle && !seat && headPatPack(nx, ny, false, pack) && hitTest(p);
    }
    curiosity.reset(5);
    interaction.motion = FollowThrough();
    social.rest();
    if (canClick() && pack.hasPoses) pack.requestClip("look");
    const bool protectedStretch = state == PetState::Action && activeClipID == "stretch" && now < stretchGuardUntil;
    if (!protectedStretch) emoteGlyph.clear();
    if (!protectedStretch && (interaction.grabbedZone == PetTouch::Head || interaction.grabbedZone == PetTouch::Beret)) {
        respond("heart", .36, .06);
    }
    interaction.strokes.interrupt();
    if (interaction.grabMayStroke) interaction.strokes.sample((p.x - position.x) / panelW(), now);
    interaction.singleTapUntil = 0;
    queuedAction.reset();
    preview.reset();
    sillGuide.reset();
    if (hop) dropToFloor(now);
    interaction.held = Pt{p.x - position.x, p.y - position.y};
    interaction.grabPanelW = panelW();
    interaction.grabPanelH = panelH();

    hop.reset();
    interaction.dragMotion.begin(p, now);
    interaction.grabStart = p;
    interaction.lastPointer = p;
    interaction.dragged = false;
}

void Companion::beginDrag(double now) {
    if (emoteGlyph == "heart") { emoteGlyph.clear(); renderState.lastDrawnIndex = -1; }
    interaction.grabSpeech.begin(now);
    if (!seenDragTip && !quiet() && interactive() && !passThrough() && platform == Safety::Platform::Windows) {
        seenDragTip = true;
        host->showHint("拖到視窗上緣，看到導引線就放手", "info", 3, false, 1);
    } else interaction.grabSpeech.noteLift(speakAt(now, "lift"));
    interaction.tapRepeat.reset();
    if (pack.hasClip("wriggle") && canClick()) pack.requestClip("wriggle");
    pack.requestClip("rise");
    if (pack.hasDragWind() && canClick() && !lowPower() && !motionReduced()) pack.requestClip("wind");
    bool fromSeat = seat.has_value() || (renderState.shown && (renderState.shown->spec.id == "perch" || renderState.shown->spec.id == "swing" ||
                                                   renderState.shown->spec.id == "seatpat" || renderState.shown->spec.id == "seattilt" ||
                                                   renderState.shown->spec.id == "sit"));
    // Idle is pinned. Never carry a seated pose into the air while the
    // first held clip is still decoding.
    if (fromSeat) {
        setSample(pack.acquire("idle"), 0, false);
        renderState.prevShown.reset();
        renderState.crossfade = 1;
        renderState.crossfadeElapsed = renderState.crossfadeDuration;
    }
    if (pack.externalGrab || contactClock() || sway.grip) sway = DragSway{};
    interaction.lastGrabUpdate = now;
    interaction.windGate = HeldVariantGate{};
    if (usesStableWind()) interaction.motion = FollowThrough{};
    interaction.liftTime = fromSeat ? now - Rules::kHeldPoseDelay : now;
    interaction.singleTapUntil = 0;
}

void Companion::drag(Pt p) {
    if (!interaction.held) return;
    if (interaction.grabStrokeReply) { interaction.lastPointer = p; return; }
    const double now = host->uptime();
    if (!interaction.dragged) {
        double dx = p.x - interaction.grabStart.x, dy = p.y - interaction.grabStart.y;
        bool exceeded = Polish::dragExceeded(dx, dy);
        interaction.grabMoved = interaction.grabMoved || exceeded;
        if (interaction.grabMayStroke) {
            // Match the macOS distinction: small horizontal return strokes pet;
            // a firm outward/vertical movement still picks up the character.
            const double distance = hypot2(dx, dy);
            const double headLimit = clampd(22 * bodyScale(), 16.5 * panelUnit(screen), 26 * panelUnit(screen));
            const double nx = (p.x - position.x) / panelW(), ny = (p.y - position.y) / panelH();
            if (distance > headLimit || (distance > 6 && std::abs(dy) > std::abs(dx) + 2) ||
                !headPatPack(nx, ny, false, pack) || !hitTest(p)) {
                interaction.grabMayStroke = false;
                interaction.strokes.interrupt();
            } else {
                interaction.grabStrokeReply = interaction.strokes.sample(nx, now);
                interaction.lastPointer = p;
                return;
            }
        }
        if (!exceeded) return;
        beginDrag(now);
    }
    interaction.lastPointer = p;
    interaction.dragMotion.sample(p, now);
    interaction.dragged = true;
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
        interaction.windGate = HeldVariantGate{};
        if (usesStableWind()) interaction.motion = FollowThrough{};
    }
    const auto placement = DesktopLayout::drag(p, {interaction.held->x, interaction.held->y, interaction.grabPanelW, interaction.grabPanelH},
                                               crossed, screen.visible, panelW(), panelH());
    interaction.held = Pt{placement.anchor.x, placement.anchor.y};
    interaction.grabPanelW = placement.anchor.panelW;
    interaction.grabPanelH = placement.anchor.panelH;
    position = placement.frame;
    host->place(position);
    updateHeldPose(now);
}

void Companion::updatePreview() {
    if (!interaction.dragged || !interaction.held || !interactive() || passThrough()) {
        preview.reset();
        sillGuide.reset();
        return;
    }
    auto hit = sill(sitPoint(), interaction.lastPointer);
    if (!hit) { preview.reset(); sillGuide.reset(); return; }
    preview = hit;
    sillGuide = hit->line.offsetBy(-position.x, -position.y);
}

static double silhouetteMismatch(const LoadedClip& a, int ia, bool flipA, const LoadedClip& b, int ib) {
    constexpr int grid = 32;
    int different = 0, either = 0;
    for (int y = 0; y < grid; ++y) for (int x = 0; x < grid; ++x) {
        const double nx = (x + .5) / grid, ny = (y + .5) / grid;
        const bool before = a.alpha(ia, nx, ny, flipA) > .1;
        const bool after = b.alpha(ib, nx, ny, false) > .1;
        either += before || after;
        different += before != after;
    }
    return either ? double(different) / either : 1.0;
}

void Companion::advanceFade(double dt) {
    if (!renderState.prevShown) return;
    renderState.crossfadeElapsed += dt;
    if (renderState.crossfadeDuration <= 0 || renderState.crossfadeElapsed >= renderState.crossfadeDuration) {
        renderState.prevShown.reset();
        renderState.crossfade = 1;
    } else {
        renderState.crossfade = smooth01(renderState.crossfadeElapsed / renderState.crossfadeDuration);
    }
}

void Companion::beginHeldFade(const LoadedClip& next, int index, bool variant) {
    // During a reversal retain the dominant held sample.
    if (!(variant && renderState.prevShown && heldClip(renderState.prevShown->spec.id) && renderState.crossfade < .5)) {
        renderState.prevShown = renderState.shown;
        renderState.prevIndex = renderState.shownIndex;
        renderState.prevFlip = renderState.shownFlip;
    }
    renderState.crossfade = 0;
    renderState.crossfadeElapsed = 0;
    renderState.crossfadeDuration = motionReduced() ? 0 : (variant ? .09 : .12);
    if (renderState.crossfadeDuration <= 0) {
        renderState.prevShown.reset();
        renderState.crossfade = 1;
    } else if (variant && usesStableWind() && silhouetteMismatch(*renderState.shown, renderState.shownIndex, renderState.shownFlip, next, index) > .22) {
        renderState.crossfadeDuration = .06;
    }
}

void Companion::applyHeldClip(double t, int level, int windPeriod) {
    const bool stableWind = usesStableWind();
    const auto calm = pack.hasClip("wriggle") ? "wriggle" : "idle";
    auto cHandle = pack.requestClip(level >= 0 ? "wind" : calm);
    if (!cHandle && stableWind && renderState.shown && heldClip(renderState.shown->spec.id)) {
        cHandle = renderState.shown;
        level = renderState.shown->spec.id == "wind" ? renderState.shownIndex / windPeriod : -1;
    }
    if (!cHandle && level >= 0) {
        level = -1;
        cHandle = pack.requestClip(calm);
    }
    if (!cHandle) return;
    const auto& c = *cHandle;
    const double f = pack.externalGrab ? t + 0.003 : std::min(t, 2.4) + std::max(0.0, t - 2.4) * 0.36;
    auto phase = [&](const PackClipSpec& spec, int group) {
        const int period = std::max(1, group >= 0 ? windPeriod : spec.frames);
        return std::max(0, group) * period + int(std::fmod(f * spec.fps, period));
    };
    const int index = phase(c.spec, level);
    const bool entering = !renderState.shown || (renderState.shown->spec.id != c.spec.id &&
        (!heldClip(renderState.shown->spec.id) || c.spec.id == "idle"));
    const bool variant = usesSuspendedDrag() && renderState.shown && heldVariantChanged(renderState.shown->spec.id, renderState.shownIndex, c.spec.id, index, windPeriod);
    // A delayed asynchronous clip must not interrupt the current blend.
    if (variant && stableWind && renderState.prevShown) {
        const int oldLevel = renderState.shown->spec.id == "wind" ? renderState.shownIndex / windPeriod : -1;
        setSample(renderState.shown, phase(renderState.shown->spec, oldLevel), false);
        return;
    }
    if (entering || variant) beginHeldFade(c, index, variant);
    setSample(cHandle, index, false);
}

void Companion::updateHeldPose(double now) {
    updatePreview();
    speakHeld(now);
    double t = now - interaction.liftTime - Rules::kHeldPoseDelay;
    Vec v = interaction.dragMotion.velocity(now);
    const auto* wind = pack.clipSpec("wind");
    int level = !wind || lowPower() || motionReduced() ? -1 : interaction.motion.sample(v, now, bodyScale()).value_or(-1);
    if (level >= 0 && wind->windGroups == 1) level = 0;
    const bool suspended = usesSuspendedDrag();
    const double dt = suspended ? clampd(now - interaction.lastGrabUpdate, 0, 0.05) : 1.0 / 30.0;
    const bool stableWind = usesStableWind();
    const double fadeDt = stableWind ? std::max(0., now-interaction.lastGrabUpdate) : dt;
    if (stableWind && fadeDt > .3) interaction.windGate = HeldVariantGate{};
    interaction.lastGrabUpdate = now;
    // Stable variants finish the old fade before sampling the wind gate.
    if (stableWind) {
        advanceFade(fadeDt);
        if (lowPower() || motionReduced()) { interaction.windGate = HeldVariantGate{}; level = -1; }
        else level = interaction.windGate.sample(level, now, !renderState.prevShown);
    }
    if (t >= 0 && canClick() && pack.hasHeldClips()) {
        const int windPeriod = wind && wind->windGroups > 0 ? std::max(1, wind->windPeriod()) : 1;
        applyHeldClip(t, level, windPeriod);
    }
    if (!stableWind) advanceFade(fadeDt);

    double clearance = position.y - floorOrigin(screen.visible);
    double freedom = clampd(clearance / 32, 0, 1);
    if (suspended && motionReduced()) sway = DragSway{};
    else {
        if (suspended && interaction.held) sway.grip = Pt{interaction.held->x / panelW(), interaction.held->y / panelH()};
        sway.advance(v.dx, dt, true, preview ? 0 : freedom);
    }
    interaction.dragTilt = sway.angle;
}

void Companion::release(int clicks, Pt p) {
    if (!interaction.held) return;
    auto shownPreview = preview;
    if (p.x != interaction.lastPointer.x || p.y != interaction.lastPointer.y) drag(p);
    // Calibrated release poses are bound to exact samples, never a blended image.
    if (interaction.dragged && usesSuspendedDrag() && renderState.shown && renderState.prevShown && heldClip(renderState.shown->spec.id) && heldClip(renderState.prevShown->spec.id)) {
        if (renderState.crossfade < .5) setSample(renderState.prevShown, renderState.prevIndex, renderState.prevFlip);
        renderState.prevShown.reset();
        renderState.crossfade = 1;
        renderState.crossfadeElapsed = renderState.crossfadeDuration;
    }
    interaction.held.reset();
    // The shown preview is copied above for release validation only. It is
    // never a persistent decoration of the seated/standing sprite.
    preview.reset();
    sillGuide.reset();
    auto strokeReply = std::move(interaction.grabStrokeReply);
    interaction.grabStrokeReply.reset();
    interaction.grabMayStroke = false;
    interaction.strokes.interrupt();
    double now = host->uptime();
    previousTime = now;
    if (interaction.dragged && tryPerch(sitPoint(), std::nullopt, shownPreview ? &*shownPreview : nullptr, p)) {
        if (sway.grip) { sway = DragSway{}; interaction.dragTilt = 0; }
        respond("♪");
        interaction.dragged = false;
        interaction.grabSpeech.end();
        return;
    }
    if (interaction.dragged) {
        interaction.dragged = false;
        auto event = interaction.grabSpeech.releaseEvent(false, now);
        if (!event.empty()) speak(event);
        interaction.grabSpeech.end();
        Vec impulse = interaction.dragMotion.release(now);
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
    if (!interaction.grabMoved && !drop) tap(clicks);
}
