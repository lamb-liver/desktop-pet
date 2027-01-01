#pragma once
#include "draw.hpp"

// One immutable snapshot for both mask sampling and the two blit passes.
// The incoming/outgoing clips may have left the LRU since frame selection.
struct SpritePose {
    ClipHandle current, previous;
    int index, oldIndex;
    bool flip, oldFlip;
    double fade;
    SpriteXform transform;
    ReleasePoseOffset release{};
    double releaseStrength=0;

    bool blending() const { return previous && fade < 0.99; }
    double alpha(double x, double y) const {
        if (!current || x < 0 || y < 0 || x >= 1 || y >= 1) return 0;
        if (!transform.identity()) {
            double u = x, v = y;
            inverseSprite(x, y, transform, u, v);
            x = u;
            y = v;
            if (x < 0 || y < 0 || x >= 1 || y >= 1) return 0;
        }
        release.inverse(x,y,releaseStrength);
        if(x<0 || y<0 || x>=1 || y>=1) return 0;
        double a = current->alpha(index, x, y, flip);
        if (!blending()) return a;
        return a * fade + previous->alpha(oldIndex, x, y, oldFlip) * (1 - fade);
    }
    void draw(Canvas& canvas) const {
        const bool deform = !transform.identity() || (release.enabled && releaseStrength > 0);
        auto pick = [&](const LoadedClip& clip, int frame) -> RgbaImage {
            if (deform) return clip.image(frame);
            return clip.displayImage(frame, canvas.w, canvas.h, true);
        };
        if (blending() && oldIndex >= 0 && oldIndex < int(previous->images.size()))
            canvas.blitSprite(pick(*previous, oldIndex), oldFlip, 1 - fade, false, transform);
        if (current && index >= 0 && index < int(current->images.size()))
            canvas.blitSprite(pick(*current, index), flip, blending() ? fade : 1, blending(), transform, &release, releaseStrength);
    }
};
