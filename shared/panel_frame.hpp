#pragma once
#include "sprite_pose.hpp"

// Cache only the simple, single-clip path. A weak owner prevents a hidden
// panel from holding a decoded animation after trim or a pack switch.
struct PanelStamp {
    std::weak_ptr<const LoadedClip> clip;
    int index, width, height;
    bool flip, guide, shelf;
    double baseline;
    ShadowPose shadow;
    SpriteXform xf;
    double shadowX = .5, bodyW = 1, bodyH = 1;

    bool matches(const PanelStamp& other) const {
        if (clip.expired() || clip.owner_before(other.clip) || other.clip.owner_before(clip)) return false;
        if (xf.grip.has_value() != other.xf.grip.has_value()) return false;
        if (xf.grip && (xf.grip->x != other.xf.grip->x || xf.grip->y != other.xf.grip->y)) return false;
        return index == other.index && width == other.width && height == other.height &&
            flip == other.flip && guide == other.guide && shelf == other.shelf && baseline == other.baseline &&
            shadow.alpha == other.shadow.alpha && shadow.width == other.shadow.width && shadow.height == other.shadow.height &&
            shadowX == other.shadowX && bodyW == other.bodyW && bodyH == other.bodyH &&
            xf.scaleX == other.xf.scaleX && xf.scaleY == other.xf.scaleY && xf.tiltDeg == other.xf.tiltDeg &&
            xf.pivotX == other.xf.pivotX && xf.pivotY == other.xf.pivotY && xf.aspect == other.xf.aspect;
    }
};

struct PanelFrame {
    SpritePose pose;
    int width, height;
    bool guide, shelf;
    double baseline;
    ShadowPose shadow;
    std::string glyph;
    double age, duration, x, y, drift, battery;
    double shadowX = .5, bodyW = 1, bodyH = 1;

    std::optional<PanelStamp> stamp() const {
        if (!glyph.empty() || pose.blending() || !pose.current || pose.releaseStrength>0) return {};
        return PanelStamp{pose.current, pose.index, width, height, pose.flip, guide, shelf,
                          baseline, shadow, pose.transform, shadowX, bodyW, bodyH};
    }
    void draw(Canvas& canvas) const {
        canvas.resize(width, height);
        canvas.clear();
        if (guide || shelf) drawSillGuide(canvas, baseline, guide);
        drawContactShadow(canvas, baseline, shadow.alpha, shadow.width, shadow.height, shadowX, bodyW, bodyH);
        pose.draw(canvas);
        if (!glyph.empty()) drawEmoteBadge(canvas, glyph, age, duration, x, y, drift, battery);
    }
};
