#pragma once
#include <math.h>
#include <stddef.h>
#include <stdint.h>

// Reference points are in the original idle/0 bitmap, from its upper left.
// A pack without calibration keeps the historic canvas-width setting.
typedef struct {
    double heightCm, crownX, crownY, soleX, soleY;
} PetBodyScale;

typedef struct { double width, height; } PetExtent;

static inline int petHasSupport(const uint8_t *mask, int w, int h, int threshold,
                               double x, double y) {
    int u = (int)floor(x*w), v = (int)floor(y*h);
    for (int j=v-1; j<=v+1; ++j)
        for (int i=u-1; i<=u+1; ++i)
            if (i>=0 && j>=0 && i<w && j<h && mask[j*w+i]>threshold) return 1;
    return 0;
}

// Never infer stature from the visible extent of clothing, feathers or effects.
static inline int petValidBody(PetBodyScale b, int w, int h, double foot,
                               const uint8_t *idle, size_t count, int mw, int mh, int threshold) {
    if (!(w>0 && h>0 && w<=2048 && h<=2048 && idle && mw>0 && mh>0 &&
          mw<=w && mh<=h && count>=(size_t)mw*mh &&
          b.heightCm>=20 && b.heightCm<=350 &&
          b.crownX>=0 && b.crownX<w && b.soleX>=0 && b.soleX<w &&
          b.crownY>=0 && b.soleY<=h && b.soleY-b.crownY>=h*.15 &&
          fabs(h*(1-foot)-b.soleY)<=2)) return 0;
    double factor = (145.0/140.0)*b.heightCm/(b.soleY-b.crownY);
    return factor*w>=16 && factor*h>=16 && factor*w<=512 && factor*h<=512 &&
           petHasSupport(idle,mw,mh,threshold,b.crownX/w,b.crownY/h) &&
           petHasSupport(idle,mw,mh,threshold,b.soleX/w,b.soleY/h);
}

// Round once, after unit conversion. Win32 uses physical coordinates.
// AppKit and GTK keep logical bounds and scale the backing surface separately.
static inline PetExtent petExtent(PetBodyScale b, int w, int h, double setting, double dpi) {
    double unit = (dpi>=.25 && dpi<=8) ? dpi : 1;
    if (b.heightCm<=0) {
        double width = setting*unit;
        PetExtent legacy = {width, round(round(width)*h/w)};
        return legacy;
    }
    double factor = (145.0/140.0)*b.heightCm/(b.soleY-b.crownY)*setting/144.0*unit;
    PetExtent result = {round(w*factor),round(h*factor)};
    return result;
}

// Optional measured walking speed, in the original source pixels per second.
// Four source-canvas widths per second is the upper bound for a valid pack.
static inline int petValidWalkSpeed(double speed, int frameWidth) {
    return frameWidth>0 && isfinite(speed) && speed>0 && speed<=4.0*frameWidth;
}
static inline double petWalkSpeed(double speed, double panelWidth, int frameWidth) {
    return petValidWalkSpeed(speed, frameWidth) ? speed*panelWidth/frameWidth : 0;
}
