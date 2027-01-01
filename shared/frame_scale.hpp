#pragma once
#include "pack.hpp"
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

// High-quality separable resample plus the same micro-sharpen macOS applies
// before an upscale. Used by Windows/Linux so display-size frames stay sharp.
namespace FrameScale {

inline uint8_t sat(int v) { return uint8_t(std::max(0, std::min(255, v))); }

inline void premul(const RgbaImage& src, std::vector<float>& out) {
    out.resize(size_t(src.w) * src.h * 4);
    for (int i = 0, n = src.w * src.h; i < n; ++i) {
        float a = src.px[i * 4 + 3] / 255.f;
        out[i * 4 + 0] = src.px[i * 4 + 0] * a;
        out[i * 4 + 1] = src.px[i * 4 + 1] * a;
        out[i * 4 + 2] = src.px[i * 4 + 2] * a;
        out[i * 4 + 3] = float(src.px[i * 4 + 3]);
    }
}

inline RgbaImage unpremul(const std::vector<float>& px, int w, int h) {
    RgbaImage img;
    img.w = w; img.h = h;
    img.px.resize(size_t(w) * h * 4);
    for (int i = 0, n = w * h; i < n; ++i) {
        float a = px[i * 4 + 3];
        img.px[i * 4 + 3] = sat(int(std::lround(a)));
        if (a <= 0.5f) {
            img.px[i * 4 + 0] = img.px[i * 4 + 1] = img.px[i * 4 + 2] = 0;
            continue;
        }
        float inv = 255.f / a;
        img.px[i * 4 + 0] = sat(int(std::lround(px[i * 4 + 0] * inv)));
        img.px[i * 4 + 1] = sat(int(std::lround(px[i * 4 + 1] * inv)));
        img.px[i * 4 + 2] = sat(int(std::lround(px[i * 4 + 2] * inv)));
    }
    return img;
}

inline float lanczos(float x) {
    x = std::fabs(x);
    if (x < 1e-6f) return 1;
    if (x >= 3) return 0;
    const float pix = 3.14159265f * x;
    return (std::sin(pix) / pix) * (std::sin(pix / 3) / (pix / 3));
}

inline void resampleAxis(const std::vector<float>& src, int sw, int sh, std::vector<float>& dst,
                         int dw, int dh, bool horizontal) {
    dst.assign(size_t(dw) * dh * 4, 0);
    const int srcLen = horizontal ? sw : sh;
    const int dstLen = horizontal ? dw : dh;
    const float scale = float(srcLen) / float(dstLen);
    const float filter = std::max(1.f, scale) * 3.f;
    for (int d = 0; d < dstLen; ++d) {
        float center = (d + 0.5f) * scale - 0.5f;
        int first = std::max(0, int(std::floor(center - filter)));
        int last = std::min(srcLen - 1, int(std::ceil(center + filter)));
        float sum = 0;
        std::vector<float> wts(last - first + 1);
        for (int s = first; s <= last; ++s) {
            float w = lanczos((s - center) / std::max(1.f, scale));
            wts[s - first] = w;
            sum += w;
        }
        if (std::fabs(sum) < 1e-6f) sum = 1;
        for (int o = 0; o < (horizontal ? dh : dw); ++o) {
            float acc[4] = {0, 0, 0, 0};
            for (int s = first; s <= last; ++s) {
                int x = horizontal ? s : o;
                int y = horizontal ? o : s;
                const float* p = &src[(size_t(y) * (horizontal ? sw : dw) + x) * 4];
                float w = wts[s - first] / sum;
                acc[0] += p[0] * w; acc[1] += p[1] * w; acc[2] += p[2] * w; acc[3] += p[3] * w;
            }
            int x = horizontal ? d : o;
            int y = horizontal ? o : d;
            float* q = &dst[(size_t(y) * dw + x) * 4];
            q[0] = acc[0]; q[1] = acc[1]; q[2] = acc[2]; q[3] = acc[3];
        }
    }
}

inline RgbaImage resize(const RgbaImage& src, int dw, int dh) {
    if (src.w == dw && src.h == dh) return src;
    if (src.w <= 0 || src.h <= 0 || dw <= 0 || dh <= 0) return src;
    std::vector<float> a, b, c;
    premul(src, a);
    resampleAxis(a, src.w, src.h, b, dw, src.h, true);
    resampleAxis(b, dw, src.h, c, dw, dh, false);
    return unpremul(c, dw, dh);
}

inline int sharpenDivisor(double ratio) {
    if (ratio < 7.0 / 6) return 14;
    if (ratio < 17.0 / 12) return 9;
    return 7;
}

inline RgbaImage sharpen(const RgbaImage& src, int divisor) {
    RgbaImage out = src;
    if (src.w < 3 || src.h < 3 || divisor <= 0) return out;
    auto at = [&](int x, int y, int c) -> int {
        x = std::max(0, std::min(src.w - 1, x));
        y = std::max(0, std::min(src.h - 1, y));
        return src.px[(size_t(y) * src.w + x) * 4 + c];
    };
    for (int y = 0; y < src.h; ++y) {
        for (int x = 0; x < src.w; ++x) {
            size_t i = (size_t(y) * src.w + x) * 4;
            int a = src.px[i + 3];
            if (a == 0) {
                out.px[i] = out.px[i + 1] = out.px[i + 2] = out.px[i + 3] = 0;
                continue;
            }
            bool edge = a != 255 || x == 0 || y == 0 || x == src.w - 1 || y == src.h - 1
                || at(x - 1, y, 3) != 255 || at(x + 1, y, 3) != 255
                || at(x, y - 1, 3) != 255 || at(x, y + 1, 3) != 255;
            if (edge) continue;
            for (int c = 0; c < 3; ++c) {
                int v = at(x, y, c) * (divisor + 4)
                    - at(x - 1, y, c) - at(x + 1, y, c) - at(x, y - 1, c) - at(x, y + 1, c);
                int sharp = int(std::lround(double(v) / divisor));
                int base = src.px[i + c];
                out.px[i + c] = sat(std::max(base - 20, std::min(base + 20, sharp)));
            }
            out.px[i + 3] = 255;
        }
    }
    return out;
}

inline RgbaImage toDisplay(const RgbaImage& src, int dw, int dh, bool allowSharpen) {
    if (src.w == dw && src.h == dh) return src;
    RgbaImage work = src;
    if (allowSharpen && src.w > 0 && dw > src.w)
        work = sharpen(src, sharpenDivisor(double(dw) / double(src.w)));
    return resize(work, dw, dh);
}

} // namespace FrameScale
