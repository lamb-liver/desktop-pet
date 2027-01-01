#include "draw.hpp"
#include "product.hpp"
#include <algorithm>
#include <cmath>

static constexpr std::array<double, 4> releaseKnots{0.21, 0.42, 0.63, 0.83};

static uint8_t sat(int v) { return uint8_t(std::max(0, std::min(255, v))); }
static double clamp01(double v) { return std::max(0.0, std::min(1.0, v)); }

void Canvas::resize(int width, int height) {
    width = std::max(0, width);
    height = std::max(0, height);
    if (w == width && h == height && px.size() == size_t(w) * size_t(h) * 4) return;
    px.assign(size_t(width) * height * 4, 0);
    w = width;
    h = height;
}
void Canvas::clear() { std::fill(px.begin(), px.end(), 0); }

void Canvas::blendPixel(int x, int y, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
    if (x < 0 || y < 0 || x >= w || y >= h || a == 0) return;
    uint8_t* d = px.data() + (size_t(y) * w + x) * 4;
    int ia = 255 - a;
    d[0] = sat((b * a + d[0] * ia) / 255);
    d[1] = sat((g * a + d[1] * ia) / 255);
    d[2] = sat((r * a + d[2] * ia) / 255);
    d[3] = sat(a + d[3] * ia / 255);
}

void Canvas::fillRect(int x, int y, int rw, int rh, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
    for (int yy = y; yy < y + rh; yy++)
        for (int xx = x; xx < x + rw; xx++) blendPixel(xx, yy, r, g, b, a);
}

static double sdRound(double px, double py, double x, double y, double w, double h, double r) {
    double cx = std::abs(px - (x + w / 2)) - (w / 2 - r);
    double cy = std::abs(py - (y + h / 2)) - (h / 2 - r);
    double ox = std::max(cx, 0.0), oy = std::max(cy, 0.0);
    return std::hypot(ox, oy) + std::min(std::max(cx, cy), 0.0) - r;
}

void Canvas::fillRoundRect(double x, double y, double rw, double rh, double radius, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
    int x0 = int(std::floor(x - 1)), y0 = int(std::floor(y - 1));
    int x1 = int(std::ceil(x + rw + 1)), y1 = int(std::ceil(y + rh + 1));
    for (int yy = y0; yy <= y1; yy++) for (int xx = x0; xx <= x1; xx++) {
        double d = sdRound(xx + 0.5, yy + 0.5, x, y, rw, rh, radius);
        double cov = clamp01(0.5 - d);
        if (cov > 0) blendPixel(xx, yy, r, g, b, sat(int(a * cov)));
    }
}

void Canvas::strokeRoundRect(double x, double y, double rw, double rh, double radius, double lw, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
    int x0 = int(std::floor(x - lw - 1)), y0 = int(std::floor(y - lw - 1));
    int x1 = int(std::ceil(x + rw + lw + 1)), y1 = int(std::ceil(y + rh + lw + 1));
    for (int yy = y0; yy <= y1; yy++) for (int xx = x0; xx <= x1; xx++) {
        double d = std::abs(sdRound(xx + 0.5, yy + 0.5, x, y, rw, rh, radius));
        double cov = clamp01(lw * 0.5 + 0.5 - d);
        if (cov > 0) blendPixel(xx, yy, r, g, b, sat(int(a * cov)));
    }
}

void Canvas::fillEllipse(double cx, double cy, double rx, double ry, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
    int x0 = int(std::floor(cx - rx - 1)), y0 = int(std::floor(cy - ry - 1));
    int x1 = int(std::ceil(cx + rx + 1)), y1 = int(std::ceil(cy + ry + 1));
    for (int yy = y0; yy <= y1; yy++) for (int xx = x0; xx <= x1; xx++) {
        double nx = (xx + 0.5 - cx) / std::max(0.5, rx);
        double ny = (yy + 0.5 - cy) / std::max(0.5, ry);
        double d = std::hypot(nx, ny);
        double cov = clamp01((1.0 - d) * std::min(rx, ry));
        if (cov > 0) blendPixel(xx, yy, r, g, b, sat(int(a * cov)));
    }
}

void Canvas::blitCanvas(const Canvas& src, int dstX, int dstY, uint8_t alpha) {
    if (!alpha || src.px.empty() || px.empty()) return;
    // Clip before computing destination coordinates, including negative offsets.
    const int x0 = int(std::clamp<int64_t>(-int64_t(dstX), 0, src.w));
    const int y0 = int(std::clamp<int64_t>(-int64_t(dstY), 0, src.h));
    const int x1 = int(std::min<int64_t>(src.w, int64_t(w) - dstX));
    const int y1 = int(std::min<int64_t>(src.h, int64_t(h) - dstY));
    for (int y = y0; y < y1; ++y) for (int x = x0; x < x1; ++x) {
        const auto* p = src.px.data() + (size_t(y) * src.w + x) * 4;
        // Preserve the battery overlay's channel order and coverage rounding.
        if (p[3]) blendPixel(dstX + x, dstY + y, p[2], p[1], p[0], uint8_t(p[3] * alpha / 255));
    }
}

// Both sampling loops already restrict x and y to the destination canvas.
static inline void compositePixel(Canvas& canvas, int x, int y, uint8_t r, uint8_t g,
                                  uint8_t b, uint8_t a, bool plusLighter) {
    if (!plusLighter) return canvas.blendPixel(x, y, r, g, b, a);
    auto* d = canvas.px.data() + (size_t(y) * canvas.w + x) * 4;
    d[0] = sat(d[0] + b * a / 255);
    d[1] = sat(d[1] + g * a / 255);
    d[2] = sat(d[2] + r * a / 255);
    d[3] = sat(d[3] + a);
}

void Canvas::blitScaled(const RgbaImage& img, bool flipX, double alpha, bool plusLighter) {
    if (img.w <= 0 || img.h <= 0 || w <= 0 || h <= 0) return;
    // Every row uses the same horizontal weights. Keep the original operation
    // order so edge pixels and fractional alpha round exactly as before.
    struct Column { int left, right; double fraction; };
    std::vector<Column> columns(w);
    for (int x = 0; x < w; ++x) {
        double u = (x + 0.5) * img.w / w - 0.5;
        if (flipX) u = img.w - 1 - u;
        int x0 = std::clamp(int(std::floor(u)), 0, img.w - 1);
        columns[x] = {x0 * 4, std::min(img.w - 1, x0 + 1) * 4, clamp01(u - x0)};
    }
    for (int y = 0; y < h; y++) {
        double v = (y + 0.5) * img.h / h - 0.5;
        int y0 = std::clamp(int(std::floor(v)), 0, img.h - 1);
        int y1 = std::min(img.h - 1, y0 + 1);
        double fy = clamp01(v - y0);
        const auto* top = img.px.data() + size_t(y0) * img.w * 4;
        const auto* bottom = img.px.data() + size_t(y1) * img.w * 4;
        for (int x = 0; x < w; x++) {
            const auto& col = columns[x];
            int l = col.left, rgt = col.right;
            if (!(top[l+3] | top[rgt+3] | bottom[l+3] | bottom[rgt+3])) continue;
            double fx = col.fraction;
            auto channel = [&](int c) {
                return (top[l+c] * (1 - fx) + top[rgt+c] * fx) * (1 - fy)
                     + (bottom[l+c] * (1 - fx) + bottom[rgt+c] * fx) * fy;
            };
            uint8_t a = sat(int(channel(3) * alpha));
            if (!a) continue;
            uint8_t r = sat(int(channel(0))), g = sat(int(channel(1))), b = sat(int(channel(2)));
            compositePixel(*this, x, y, r, g, b, a, plusLighter);
        }
    }
}

double ReleasePoseOffset::strength(double elapsed) {
    // Three frames at 15 fps. The base settle/sit playback clock is unchanged.
    if(elapsed>=0.20-1e-9) return 0;
    const double t = clamp01(elapsed / 0.20);
    return 1 - t * t * (3 - 2 * t);
}

void ReleasePoseOffset::inverse(double& x, double& yUp, double weight) const {
    if (!enabled || weight <= 0) return;
    const double y = 1 - yUp;
    size_t k = 0;
    while (k + 2 < releaseKnots.size() && y > releaseKnots[k + 1]) ++k;
    double t = clamp01((y - releaseKnots[k]) / (releaseKnots[k + 1] - releaseKnots[k]));
    x -= weight * (bands[k].x + t * (bands[k+1].x - bands[k].x));
    yUp += weight * (bands[k].y + t * (bands[k+1].y - bands[k].y));
}

ReleasePoseOffset fitReleasePose(const RgbaImage& outgoing, const std::vector<RgbaImage>& settle) {
    ReleasePoseOffset result;
    if (settle.size()<4) return result;
    const RgbaImage& incoming=settle.front();
    if (outgoing.w <= 0 || outgoing.h <= 0 || outgoing.w != incoming.w || outgoing.h != incoming.h ||
        outgoing.px.size() != size_t(outgoing.w)*outgoing.h*4 || incoming.px.size() != outgoing.px.size())
        return result;
    const int w = 144, h = std::max(1, int(std::lround(144.0 * incoming.h / incoming.w)));
    Canvas a, b;
    a.resize(w,h); b.resize(w,h);
    a.blitScaled(outgoing, false, 1, false);
    b.blitScaled(incoming, false, 1, false);
    auto pixel = [](const Canvas& c, int x, int y, int ch) {
        if (x < 0 || x >= c.w || y < 0 || y >= c.h) return 0;
        return int(c.px[(size_t(y)*c.w+x)*4+ch]);
    };
    auto diff = [&](const Canvas& c, const Canvas& d, int dx, int dy, int lo, int hi, int stride) {
        double score = 0;
        int n = 0;
        for (int y = lo; y < hi; y += stride) for (int x = 0; x < w; x += stride) {
            for (int ch=0; ch<3; ++ch) score += std::abs(pixel(c,x,y,ch)-pixel(d,x-dx,y-dy,ch))/3.0;
            score += 0.85 * std::abs(pixel(c,x,y,3)-pixel(d,x-dx,y-dy,3));
            ++n;
        }
        return score / (255 * std::max(1,n));
    };
    for (size_t k = 0; k < releaseKnots.size(); ++k) {
        int lo = std::max(0,int((releaseKnots[k]-.115)*h)), hi = std::min(h,int((releaseKnots[k]+.115)*h));
        double best = diff(a,b,0,0,lo,hi,2);
        int bx=0,by=0;
        auto probe = [&](int dx,int dy) {
            // Limit displacement and penalize gratuitous shifts of the original pose.
            double score=diff(a,b,dx,dy,lo,hi,2)+.00008*(dx*dx+dy*dy);
            if (score<best) {best=score;bx=dx;by=dy;}
        };
        // Coarse-to-fine local search to avoid delaying the release event.
        for (int dy=-8;dy<=8;dy+=2) for (int dx=-12;dx<=12;dx+=2) probe(dx,dy);
        const int cx=bx,cy=by;
        for (int dy=std::max(-9,cy-1);dy<=std::min(9,cy+1);++dy)
            for (int dx=std::max(-12,cx-1);dx<=std::min(12,cx+1);++dx) probe(dx,dy);
        result.bands[k] = Pt{double(bx)/w,double(by)/h};
    }
    result.enabled=true;
    // Reject offsets that do not measurably improve the full image,
    // rather than distorting an already close release pose.
    Canvas fitted;
    fitted.resize(w,h);
    fitted.blitSprite(incoming,false,1,false,SpriteXform{},&result,1);
    const double base=diff(a,b,0,0,0,h,1);
    const double candidate=diff(a,fitted,0,0,0,h,1);
    auto outlineDiff = [](const Canvas& x,const Canvas& y) {
        size_t n=0;
        for (size_t i=3;i<x.px.size();i+=4) n += (x.px[i]>25)!=(y.px[i]>25);
        return n;
    };
    if (candidate > base * .95 || outlineDiff(a,fitted) > outlineDiff(a,b))
        return {};
    // Check the entire 200 ms actual transition, including the decay seam.
    // Leave a close or worse release unchanged instead of moving its jump.
    auto step = [](const Canvas& x,const Canvas& y) {
        double mae=0; size_t mismatch=0, uni=0;
        for(size_t i=0;i<x.px.size();++i) {
            mae+=std::abs(int(x.px[i])-int(y.px[i]));
            if(i%4==3) {
                bool a=x.px[i]>25,b=y.px[i]>25;
                mismatch+=a!=b; uni+=a||b;
            }
        }
        return std::pair<double,double>{mae/x.px.size(),100.*mismatch/std::max(size_t(1),uni)};
    };
    std::array<Canvas,4> raw;
    raw[0]=b;
    for(int i=1;i<4;++i) {
        raw[i].resize(w,h);
        raw[i].blitScaled(settle[i],false,1,false);
    }
    Canvas last=a, lastRaw=a, current;
    current.resize(w,h);
    double oldMae=0,oldOutline=0,newMae=0,newOutline=0;
    for(int n=0;n<=12;++n) {
        current.clear();
        current.blitSprite(settle[n/4],false,1,false,SpriteXform{},&result,ReleasePoseOffset::strength(n/60.0));
        auto oldStep=step(lastRaw,raw[n/4]),newStep=step(last,current);
        oldMae=std::max(oldMae,oldStep.first); oldOutline=std::max(oldOutline,oldStep.second);
        newMae=std::max(newMae,newStep.first); newOutline=std::max(newOutline,newStep.second);
        lastRaw=raw[n/4]; std::swap(last,current);
    }
    if(newMae>oldMae+.02 || newOutline>oldOutline+.05) return {};
    return result;
}

void Canvas::blitSprite(const RgbaImage& img, bool flipX, double alpha, bool plusLighter, const SpriteXform& xf,
                        const ReleasePoseOffset* release, double strength) {
    const bool warp = release && release->enabled && strength > 0;
    const bool identity = xf.identity();
    if (identity && !warp) {
        blitScaled(img, flipX, alpha, plusLighter);
        return;
    }
    if (img.w <= 0 || img.h <= 0 || w <= 0 || h <= 0) return;
    for (int y = 0; y < h; y++) {
        double ny = 1.0 - (y + 0.5) / h;
        double rowX = 0, rowY = ny;
        if (identity && warp) release->inverse(rowX,rowY,strength);
        for (int x = 0; x < w; x++) {
            double nx = (x + 0.5) / w;
            double ox = nx + rowX, oy = rowY;
            if (!identity) {
                inverseSprite(nx, ny, xf, ox, oy);
                if (warp) release->inverse(ox, oy, strength);
            }
            if (ox < 0 || oy < 0 || ox >= 1 || oy >= 1) continue;
            double u = ox * img.w - 0.5;
            if (flipX) u = img.w - 1 - u;
            double v = (1.0 - oy) * img.h - 0.5;
            int x0 = std::max(0, std::min(img.w - 1, int(std::floor(u))));
            int x1 = std::min(img.w - 1, x0 + 1);
            int y0 = std::max(0, std::min(img.h - 1, int(std::floor(v))));
            int y1 = std::min(img.h - 1, y0 + 1);
            double fx = clamp01(u - x0), fy = clamp01(v - y0);
            auto sample = [&](int sx, int sy, int c) { return img.px[(sy * img.w + sx) * 4 + c]; };
            double ch[4];
            for (int c = 0; c < 4; c++) {
                double a00 = sample(x0, y0, c), a10 = sample(x1, y0, c);
                double a01 = sample(x0, y1, c), a11 = sample(x1, y1, c);
                ch[c] = (a00 * (1 - fx) + a10 * fx) * (1 - fy) + (a01 * (1 - fx) + a11 * fx) * fy;
            }
            uint8_t a = sat(int(ch[3] * alpha));
            if (!a) continue;
            uint8_t r = sat(int(ch[0])), g = sat(int(ch[1])), b = sat(int(ch[2]));
            compositePixel(*this, x, y, r, g, b, a, plusLighter);
        }
    }
}

void drawContactShadow(Canvas& c, double yFrac, double alpha, double widthScale, double heightScale, double centerX, double bodyW, double bodyH) {
    double a = std::max(0.0, std::min(1.0, alpha));
    if (a <= 0.02) return;
    double cx = c.w * centerX;
    double cy = c.h * (1.0 - yFrac); // canvas y-down; frac is from bottom
    double baseW = c.w * bodyW * 0.34 * std::max(0.55, widthScale);
    double baseH = std::max(4.0, c.h * bodyH * 0.026) * std::max(0.55, heightScale);
    const double layers[3][3] = {{1.32, 1.35, 0.08}, {1.00, 1.00, 0.14}, {0.64, 0.65, 0.16}};
    for (auto& L : layers) {
        c.fillEllipse(cx, cy, baseW * L[0] * 0.5, baseH * L[1] * 0.5, 0, 0, 0, sat(int(255 * L[2] * a)));
    }
}

void drawSillGuide(Canvas& c, double yFrac, bool preview) {
    double y = c.h * (1.0 - yFrac);
    double x = c.w * 0.14, w = c.w * 0.72, h = 4;
    if (preview) {
        c.fillRoundRect(x - 1.5, y - 1.5, w + 3, h + 3, 3, 16, 16, 16, 150);
        c.fillRoundRect(x - 0.65, y - 0.65, w + 1.3, h + 1.3, 2.5, 255, 255, 255, 230);
        c.fillRoundRect(x, y, w, h, 2, 18, 158, 140, 255);
    } else {
        c.fillRoundRect(x - 0.8, y - 0.2, w + 1.6, h + 1.6, 2.5, 16, 16, 16, 90);
        c.fillRoundRect(x, y, w, h, 2, 79, 64, 56, 227);
        c.fillRoundRect(x + 1, y, w - 2, 1.2, 0.6, 255, 219, 156, 235);
    }
}

static void drawGlyphMark(Canvas& c, const std::string& g, int cx, int cy, int s, uint8_t r, uint8_t gg, uint8_t b) {
    auto line = [&](int x0, int y0, int x1, int y1) {
        int steps = std::max(std::abs(x1 - x0), std::abs(y1 - y0));
        for (int i = 0; i <= steps; i++) {
            int x = x0 + (x1 - x0) * i / std::max(1, steps);
            int y = y0 + (y1 - y0) * i / std::max(1, steps);
            c.fillEllipse(x, y, 1.2, 1.2, r, gg, b, 255);
        }
    };
    if (g == "heart" || g == "♥") {
        c.fillEllipse(cx - s * 0.18, cy - s * 0.08, s * 0.22, s * 0.20, r, gg, b, 255);
        c.fillEllipse(cx + s * 0.18, cy - s * 0.08, s * 0.22, s * 0.20, r, gg, b, 255);
        for (int y = 0; y < s / 2; y++) c.fillRect(cx - s / 3 + y / 3, cy + y / 2, s * 2 / 3 - y / 2, 1, r, gg, b, 255);
    } else if (g == "note" || g == "♪") {
        c.fillEllipse(cx - 3, cy + 4, 3.2, 2.4, r, gg, b, 255);
        line(cx, cy + 4, cx, cy - 6);
        line(cx, cy - 6, cx + 6, cy - 4);
    } else if (g == "sparkle" || g == "✦") {
        line(cx, cy - s / 2, cx, cy + s / 2);
        line(cx - s / 2, cy, cx + s / 2, cy);
        line(cx - s / 3, cy - s / 3, cx + s / 3, cy + s / 3);
        line(cx + s / 3, cy - s / 3, cx - s / 3, cy + s / 3);
    } else if (g == "bang" || g == "!") {
        line(cx, cy - s / 2, cx, cy + 1);
        c.fillEllipse(cx, cy + s / 3, 1.6, 1.6, r, gg, b, 255);
    } else if (g == "question" || g == "?") {
        line(cx - 3, cy - 3, cx + 3, cy - 4);
        line(cx + 3, cy - 4, cx, cy + 1);
        c.fillEllipse(cx, cy + s / 3, 1.6, 1.6, r, gg, b, 255);
    } else if (g == "sleep" || g == "zZ") {
        line(cx - 6, cy - 2, cx - 1, cy - 2); line(cx - 1, cy - 2, cx - 6, cy + 3); line(cx - 6, cy + 3, cx - 1, cy + 3);
        line(cx + 1, cy - 5, cx + 6, cy - 5); line(cx + 6, cy - 5, cx + 1, cy); line(cx + 1, cy, cx + 6, cy);
    } else if (g == "coffee") {
        c.strokeRoundRect(cx - 6, cy - 3, 10, 9, 2, 1.4, r, gg, b, 255);
        line(cx + 4, cy - 1, cx + 7, cy + 2);
    } else if (g == "drop") {
        c.fillEllipse(cx, cy + 2, 5, 6, r, gg, b, 255);
    } else if (g == "menu") {
        for (int i = -1; i <= 1; i++) c.fillEllipse(cx, cy + i * 5, 1.8, 1.8, r, gg, b, 255);
    } else if (g == "close" || g == "×") {
        line(cx - 5, cy - 5, cx + 5, cy + 5);
        line(cx + 5, cy - 5, cx - 5, cy + 5);
    } else if (g == "pass" || g == "passoff") {
        line(cx - 4, cy - 6, cx - 4, cy + 5);
        line(cx - 4, cy + 5, cx + 1, cy + 1);
        line(cx + 1, cy + 1, cx + 4, cy + 6);
        if (g == "passoff") line(cx - 6, cy + 6, cx + 6, cy - 6);
    } else if (g == "hide") {
        line(cx - 6, cy, cx + 6, cy);
        line(cx - 3, cy + 4, cx + 3, cy + 4);
    } else if (g == "power") {
        c.strokeRoundRect(cx - 6, cy - 6, 12, 12, 6, 1.4, r, gg, b, 255);
        line(cx, cy - 7, cx, cy);
    } else {
        c.fillEllipse(cx, cy, 3, 3, r, gg, b, 255);
    }
}

void drawBatteryIcon(Canvas& c, double fraction) {
    fraction = std::max(0.0, std::min(1.0, fraction));
    double s = std::min(c.w / 26.0, c.h / 24.0);
    double ox = (c.w - 26 * s) / 2, oy = (c.h - 24 * s) / 2;
    auto X = [&](double x) { return ox + x * s; };
    auto Y = [&](double y) { return oy + y * s; };
    c.strokeRoundRect(X(3), Y(4), 18.6 * s, 16 * s, 1.4 * s, 1.6, 0xC6, 0xF6, 0x00, 255);
    c.fillRect(int(X(9.2)), int(Y(2.2)), int(5.2 * s), int(1.9 * s), 0xC6, 0xF6, 0x00, 255);
    for (int i = 0; i < 4; i++) {
        double yTop = 6.4 + (3 - i) * 3.25;
        double level = std::max(0.0, std::min(1.0, fraction * 4 - i));
        if (level >= 0.999) c.fillRect(int(X(6.0)), int(Y(yTop)), int(12.6 * s), int(2.3 * s), 0xC6, 0xF6, 0x00, 255);
        else if (level > 0.001) c.fillRect(int(X(6.0)), int(Y(yTop)), int(12.6 * s * level), int(2.3 * s), 0xC6, 0xF6, 0x00, 255);
        else c.strokeRoundRect(X(5.6), Y(yTop), 13 * s, 2.3 * s, 0.4, 0.8, 0xC6, 0xF6, 0x00, 100);
    }
}

void drawEmoteBadge(Canvas& c, const std::string& glyph, double age, double duration, double startX, double startY, double driftX, double batteryFrac) {
    double u = std::max(0.0, std::min(1.0, age / std::max(0.01, duration)));
    double fadeIn = std::min(1.0, u / 0.18);
    double fadeOut = 1.0 - std::max(0.0, (u - 0.62) / 0.38);
    double alpha = fadeIn * fadeOut;
    if (alpha <= 0.02) return;
    double pop = u < 0.20 ? (0.82 + 0.26 * std::sin((u / 0.20) * 3.141592653589793 * 0.65)) : 1.0;
    double side = std::max(24.0, c.w * 0.21) * pop;
    double cx = c.w * startX + side * 0.45 + driftX * std::sin(u * 3.141592653589793 * 1.6) * (c.w / 144.0);
    double cy = c.h * (1.0 - startY) - side * 0.45 - u * c.h * 0.105;
    cx = std::min(std::max(2.0, cx - side / 2), c.w - side - 2) + side / 2;
    cy = std::min(std::max(2.0, cy - side / 2), c.h - side - 2) + side / 2;
    uint8_t a = sat(int(alpha * 255));
    c.fillRoundRect(cx - side / 2, cy - side / 2, side, side, side * 0.34, 19, 21, 18, sat(int(0.92 * a)));
    c.strokeRoundRect(cx - side / 2, cy - side / 2, side, side, side * 0.34, std::max(1.0, side * 0.055), 0xC6, 0xF6, 0x00, a);
    if (glyph == "battery" || glyph == "⚡️") {
        Canvas tmp; tmp.resize(int(side * 0.62), int(side * 0.62));
        drawBatteryIcon(tmp, batteryFrac);
        c.blitCanvas(tmp, int(cx - tmp.w / 2), int(cy - tmp.h / 2), a);
    } else {
        uint8_t ar = 0xC6, ag = 0xF6, ab = 0x00;
        if (glyph == "♥" || glyph == "heart") { ar = 255; ag = 107; ab = 158; }
        drawGlyphMark(c, glyph, int(cx), int(cy), int(side * 0.55), ar, ag, ab);
    }
}

void drawHoverBar(Canvas& c, int hoverIndex, bool passing) {
    c.clear();
    c.fillRoundRect(0.75, 0.75, c.w - 1.5, c.h - 1.5, 9, 53, 53, 65, 226);
    c.strokeRoundRect(0.75, 0.75, c.w - 1.5, c.h - 1.5, 9, 1.1, 199, 194, 211, 130);
    const char* glyphs[] = {"menu", passing ? "passoff" : "pass", "hide"};
    static_assert(sizeof(glyphs) / sizeof(*glyphs) == Product::kHoverButtonCount);
    for (int i = 0; i < Product::kHoverButtonCount; i++) {
        double x = 4 + i * Product::kHoverButtonWidth;
        if (hoverIndex == i) c.fillRoundRect(x + 1, 3, 32, c.h - 6, 6, 200, 194, 220, 65);
        drawGlyphMark(c, glyphs[i], int(x + 17), c.h / 2, 14, 245, 242, 249);
        if (i > 0) c.fillRect(int(x), 8, 1, c.h - 16, 255, 255, 255, 30);
    }
}

void drawHintPill(Canvas& c, const std::string& text, bool battery, double batteryFrac) {
    c.clear();
    c.fillRoundRect(0.6, 0.6, c.w - 1.2, c.h - 1.2, 10, 19, 21, 18, 235);
    c.strokeRoundRect(0.6, 0.6, c.w - 1.2, c.h - 1.2, 10, 1.0, 159, 174, 159, 172);
    if (battery) {
        Canvas tmp; tmp.resize(18, 18);
        drawBatteryIcon(tmp, batteryFrac);
        c.blitCanvas(tmp, 8, (c.h - tmp.h) / 2);
    }
    (void)text;
}

void drawTrayIcon(Canvas& c, int indicator) {
    c.clear();
    // hair dome + twin tails
    c.fillEllipse(9, 7, 6.2, 6.4, 30, 30, 28, 255);
    c.fillEllipse(4.2, 12, 2.1, 5.2, 30, 30, 28, 255);
    c.fillEllipse(13.8, 12, 2.1, 5.2, 30, 30, 28, 255);
    c.fillEllipse(9, 9.2, 3.3, 3.2, 30, 30, 28, 255);
    c.fillRoundRect(4.2, 2.2, 9.6, 1.7, 0.8, 30, 30, 28, 255);
    c.fillRoundRect(6.4, 1.0, 5.2, 2.4, 1.1, 30, 30, 28, 255);
    for (int y = 11; y < 18; y++) {
        int inset = (y - 11) / 3;
        c.fillRect(5 - inset, y, 8 + inset * 2, 1, 30, 30, 28, 255);
    }
    if (indicator) {
        uint8_t r = 255, g = 158, b = 38;
        if (indicator == 2) { r = 0xC6; g = 0xF6; b = 0x00; }
        if (indicator == 3) { r = 0x9E; g = 0xF0; b = 0x1A; }
        // punch hole then dot
        for (int y = 0; y < c.h; y++) for (int x = 12; x < c.w; x++) {
            double d = std::hypot(x + 0.5 - 15.8, y + 0.5 - 3.6);
            if (d < 3.3) {
                uint8_t* p = c.px.data() + (y * c.w + x) * 4;
                p[0] = p[1] = p[2] = p[3] = 0;
            }
        }
        c.fillEllipse(15.8, 3.6, 2.3, 2.3, r, g, b, 255);
    }
}
