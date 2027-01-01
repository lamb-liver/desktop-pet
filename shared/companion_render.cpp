#include "companion.hpp"
#include "panel_frame.hpp"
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

double Companion::releasePoseStrength() const {
    return renderState.releasePose.enabled && !interaction.held && !motionReduced() && renderState.releaseBridge=="settle" &&
           renderState.shown && renderState.shown->spec.id=="settle" ? ReleasePoseOffset::strength(clipTime) : 0;
}
SpritePose Companion::spritePose() const {
    return {renderState.shown, renderState.prevShown, renderState.shownIndex, renderState.prevIndex, renderState.shownFlip, renderState.prevFlip, renderState.crossfade, spriteXform(), renderState.releasePose, releasePoseStrength()};
}

double Companion::visibleAlpha(Pt local) const {
    if (!renderState.shown || position.w <= 0 || position.h <= 0) return 0;
    return spritePose().alpha(local.x / position.w, local.y / position.h);
}

SpriteXform Companion::spriteXform() const {
    SpriteXform xf;
    xf.scaleX = squash.scaleX;
    xf.scaleY = squash.scaleY;
    xf.tiltDeg = interaction.dragTilt;
    if (sway.grip && position.h > 0 && position.w > 0) {
        xf.grip = sway.grip;
        xf.aspect = position.w / position.h;
    }
    xf.pivotX = 0.5;
    xf.pivotY = seat ? pack.manifest.seatYFrac : pack.manifest.footYFrac;
    return xf;
}

bool Companion::titlebarBlocksHit(Pt cursor) const {
    if (!seat) return false;
    auto insets = Safety::titlebarInsets(platform);
    return Safety::titlebarStripHit(cursor.x, cursor.y, trackedWindow, insets, true);
}

bool Companion::hitTest(Pt cursor) const {
    if (!interactive() || passThrough()) return false;
    if (titlebarBlocksHit(cursor)) return false;
    if (!position.contains(cursor.x, cursor.y)) return false;
    return nearTapAnchor(cursor) || visibleAlpha({cursor.x - position.x, cursor.y - position.y}) * 255 > pack.manifest.alphaThreshold;
}

PanelFrame Companion::panelFrame() const {
#ifdef _WIN32
    const double scale = 1;
#else
    const double scale = screen.scale;
#endif
    double clearance = std::max(0.0, position.y - floorOrigin(screen.visible));
    ShadowPose shadow = contactShadowPose(clearance, anatomyHeight(), std::abs(walkSpeed), squash.scaleY, seat.has_value());
    if (interaction.dragged) shadow.alpha *= std::max(0.0, 1 - clearance / 36.0) / std::max(0.05, 1 - clampd(clearance / std::max(40.0, anatomyHeight() * 0.65), 0, 1));
    double yFrac = seat ? pack.manifest.seatYFrac : pack.manifest.footYFrac;
    return {spritePose(), int(std::lround(panelW()*scale)), int(std::lround(panelH()*scale)),
            interaction.held.has_value() && interaction.dragged && sillGuide.has_value(), insideShelf, yFrac, shadow, emoteGlyph,
            emoteAge, emoteDuration, emoteX, emoteY, emoteDrift, batteryFrac,
            pack.manifest.body.heightCm > 0 ? (seat ? pack.manifest.sitXFrac : (renderState.shownFlip ? 1-headXFrac() : headXFrac())) : .5,
            anatomyWidth()/std::max(1.0,panelW()), anatomyHeight()/std::max(1.0,panelH())};
}

void Companion::render(Canvas& canvas) {
    panelFrame().draw(canvas);
}

std::string Companion::activityName() const {
    if (!interactive()) return statusTitle();
    if (interaction.dragged) return "拖曳中";
    switch (state) {
    case PetState::Rising: return "正在起身";
    case PetState::Hopping: return "跳上窗沿";
    case PetState::Falling: return "下落中";
    case PetState::Landing: return "落地緩衝";
    case PetState::SitDown: return "正在坐下";
    case PetState::Perched:
        if (activeClipID == "swing") return "晃腿看風景";
        if (activeClipID == "seatpat") return "坐著回應";
        if (activeClipID == "seattilt") return "坐著歪頭";
        return insideShelf ? "靠窗內側坐著" : "坐在窗沿";
    case PetState::StartWalk:
    case PetState::Walk: return visit ? "去窗邊坐坐" : "散步中";
    case PetState::StopWalk: return "正在收步";
    case PetState::Action: return "互動";
    case PetState::Idle:
        if (renderState.shown && (renderState.shown->spec.id == "gaze" || renderState.shown->spec.id == "breath")) return "看著游標";
        if (social.stage == 2) return "休息中";
        return statusTitle();
    }
    return statusTitle();
}

std::string Companion::statusTitle() const {
    if (snoozeUntil) return "已收起";
    if (refuge) return "副螢幕休息";
    if (shielded && *shielded) return "遊戲避讓中";
    if (seat) return "坐在窗沿";
    if (mode == CompanionMode::Stay) return "原地陪伴";
    if (mode == CompanionMode::Quiet) return "安靜陪伴";
    return "自由活動";
}

int Companion::trayIndicator() const {
    if (interactive() && passThrough()) return 1;
    if (nearestReminder()) return 2;
    if (hoyolab.linked && hoyolab.energy) {
        auto live = hoyolab.energy->live(host ? host->unixNow() : 0);
        if (live.current >= live.max) return 3;
    }
    return 0;
}
