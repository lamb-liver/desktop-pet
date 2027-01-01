#include "win_app.hpp"
#include "win_decide.hpp"
#include <cstring>

static Surface* surfaceFor(WinApp* app, HWND hwnd) {
    if (hwnd == app->hover) return &app->render.hoverSurf;
    if (hwnd == app->hint) return &app->render.hintSurf;
    return &app->render.panelSurf;
}

HBITMAP createDib32(HDC dc, int width, int height, void*& bits) {
    bits = nullptr;
    if (!dc || width <= 0 || height <= 0) return nullptr;
    BITMAPINFO bi{};
    bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bi.bmiHeader.biWidth = width;
    bi.bmiHeader.biHeight = -height;
    bi.bmiHeader.biPlanes = 1;
    bi.bmiHeader.biBitCount = 32;
    bi.bmiHeader.biCompression = BI_RGB;
    auto dib = CreateDIBSection(dc, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (dib && !bits) { DeleteObject(dib); return nullptr; }
    return dib;
}

void Surface::reset() {
    // Release the memory DC first so its selected bitmap can be deleted.
    if (mem) DeleteDC(mem);
    if (dib) DeleteObject(dib);
    if (screen) ReleaseDC(nullptr, screen);
    mem = screen = nullptr;
    dib = nullptr;
    bits = nullptr;
    w = h = 0;
    pixels.clear();
    placed = false;
}

bool Surface::resize(int width, int height) {
    if (mem && w == width && h == height) return true;
    reset();
    screen = GetDC(nullptr);
    dib = createDib32(screen, width, height, bits);
    if (dib) mem = CreateCompatibleDC(screen);
    if (!mem || !SelectObject(mem, dib)) {
        reset();
        return false;
    }
    w = width;
    h = height;
    return true;
}

void present(WinApp* app, HWND hwnd, const Canvas& c, int x, int y) {
    if (hwnd == app->panel) app->render.panelStamp.reset();
    Surface& s = *surfaceFor(app, hwnd);
    bool samePx = s.w == c.w && s.h == c.h && s.pixels.size() == c.px.size()
        && std::memcmp(s.pixels.data(), c.px.data(), c.px.size()) == 0;
    switch (presentKind(samePx, s.placed, s.x == x && s.y == y, s.w == c.w && s.h == c.h)) {
    case PresentKind::Skip: app->diag.skipPresents++; return;
    case PresentKind::Move:
        if (!SetWindowPos(hwnd, nullptr, x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE)) {
            s.placed = false;
            return;
        }
        s.x = x; s.y = y;
        app->diag.movePresents++;
        return;
    case PresentKind::Full: break;
    }
    if (!s.resize(c.w, c.h)) return;
    std::memcpy(s.bits, c.px.data(), c.px.size());
    s.pixels = c.px;
    POINT pt{ x, y };
    SIZE sz{ c.w, c.h };
    POINT src{0, 0};
    BLENDFUNCTION bf{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    if (!UpdateLayeredWindow(hwnd, s.screen, &pt, &sz, s.mem, &src, 0, &bf, ULW_ALPHA)) {
        s.placed = false;
        return;
    }
    s.x = x; s.y = y; s.placed = true;
    app->diag.fullPresents++;
}

// During walking, submit the final bitmap and position atomically. The
// shared P1 PanelFrame remains the only source of sprite and hit geometry.
void WinHost::animationTick() {
    auto& p=app->pet;
    const bool walking=p.state==PetState::StartWalk || p.state==PetState::Walk || p.state==PetState::StopWalk;
    if(!walking || !app->panel || !IsWindowVisible(app->panel)) {p.tick();return;}
    batchWalk=true;walkDirty=false;walkPlacement.reset();
    p.tick();
    batchWalk=false;
    if(!walkDirty) {if(walkPlacement) place(*walkPlacement);return;}
    if(!IsWindowVisible(app->panel)) {app->render.panelStamp.reset();return;}
    if(!walkPlacement) {requestRedraw();return;}
    auto panel=p.panelFrame();
    auto stamp=panel.stamp();
    const auto frame=*walkPlacement;
    const int x=int(std::lround(frame.x));
    const int y=desktopYDown(GetSystemMetrics(SM_YVIRTUALSCREEN),GetSystemMetrics(SM_CYVIRTUALSCREEN),frame.maxY());
    panel.draw(app->render.canvas);
    present(app,app->panel,app->render.canvas,x,y);
    app->render.panelStamp=std::move(stamp);
}
void WinHost::place(Rect frame) {
    if(batchWalk) {walkPlacement=frame;return;}
    if (!app->panel) return;
    int virtH = GetSystemMetrics(SM_CYVIRTUALSCREEN);
    int virtY = GetSystemMetrics(SM_YVIRTUALSCREEN);
    int x = int(std::lround(frame.x));
    int y = desktopYDown(virtY, virtH, frame.maxY());
    const int w=int(std::lround(frame.w)),h=int(std::lround(frame.h));
    // Moving a pinned pet must not lift it above its own settings dialog.
    bool onTop = (GetWindowLongW(app->panel, GWL_EXSTYLE) & WS_EX_TOPMOST) != 0;
    UINT flags = SWP_NOACTIVATE | (onTop == app->pet.pinned ? SWP_NOZORDER : 0);
    if(SetWindowPos(app->panel, app->pet.pinned ? HWND_TOPMOST : HWND_NOTOPMOST, x, y, w, h, flags)) {
        auto& surface=app->render.panelSurf;
        surface.x=x;surface.y=y;
        if(surface.w!=w || surface.h!=h) surface.placed=false;
    } else app->render.panelSurf.placed=false;
}
void WinApp::syncAnimationTimer() {
    if (!trayWnd) return;
    const bool visible = !pet.shielded.value_or(false);
    if (visible == animationTimer) return;
    if (!visible) {
        KillTimer(trayWnd, animationId);
        animationTimer = false;
        return;
    }
    // Never advance a motion by the time spent hidden. The activity timer retries on failure.
    pet.previousTime = host.uptime();
    pet.renderState.lastDrawnIndex = -1;
    render.panelStamp.reset();
    animationTimer = SetTimer(trayWnd, animationId, 33, nullptr) != 0;
}

void WinHost::setVisible(bool visible) {
    app->syncAnimationTimer();
    app->render.panelStamp.reset();
    if (app->panel) ShowWindow(app->panel, visible ? SW_SHOWNOACTIVATE : SW_HIDE);
    if (!visible) hideChrome();
}
void setTransparent(HWND hwnd, bool pass) {
    if (!hwnd) return;
    LONG ex = GetWindowLongW(hwnd, GWL_EXSTYLE);
    LONG next = pass ? (ex | WS_EX_TRANSPARENT) : (ex & ~WS_EX_TRANSPARENT);
    if (next != ex) SetWindowLongW(hwnd, GWL_EXSTYLE, next);
}
void WinHost::cancelCapture() {
    if (app->panel && GetCapture() == app->panel) ReleaseCapture();
}
void WinHost::setPassThrough(bool pass) {
    app->pass = pass;
    setTransparent(app->panel, pass);
    setTransparent(app->hint, true);
    // A miss on the character mask is local to the panel. syncChrome owns
    // toolbar hit testing, including explicit and timed pass-through.
}
void WinHost::requestRedraw() {
    if(batchWalk) {walkDirty=true;return;}
    if (!app->panel || !IsWindowVisible(app->panel)) { app->render.panelStamp.reset(); return; }
    auto frame = app->pet.panelFrame();
    auto next = frame.stamp();
    RECT r{};
    if (!GetWindowRect(app->panel, &r)) return;
    const auto& surface = app->render.panelSurf;
    if (next && app->render.panelStamp && next->matches(*app->render.panelStamp) && surface.placed &&
        surface.x == r.left && surface.y == r.top && surface.w == r.right-r.left &&
        surface.h == r.bottom-r.top) {
        ++app->render.reusedFrames;
        ++app->diag.skipPresents;
        return;
    }
    frame.draw(app->render.canvas);
    present(app, app->panel, app->render.canvas, r.left, r.top);
    app->render.panelStamp = std::move(next);
}
int paintHintText(Canvas& c, HFONT font, const std::wstring& text, int left) {
    if (!font || text.empty() || c.w < 8 || c.h < 8) return -1;
    Surface surface;
    if (!surface.resize(c.w, c.h)) return -1;
    HDC mem = surface.mem;
    void* bits = surface.bits;
    HGDIOBJ oldFont = SelectObject(mem, font);
    SetBkMode(mem, TRANSPARENT);
    SetTextColor(mem, RGB(240, 240, 240));
    RECT rc{left, 0, c.w - 8, c.h};
    DrawTextW(mem, text.c_str(), -1, &rc, DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS);
    auto* src = static_cast<uint8_t*>(bits);
    int bright = 0;
    for (int y = 0; y < c.h; y++) {
        for (int x = 0; x < c.w; x++) {
            uint8_t* s = src + (size_t(y) * c.w + x) * 4;
            int cov = s[0];
            if (s[1] > cov) cov = s[1];
            if (s[2] > cov) cov = s[2];
            if (cov < 24) continue;
            c.blendPixel(x, y, 240, 240, 240, uint8_t(cov));
            if (cov > 180) bright++;
        }
    }
    SelectObject(mem, oldFont);
    return bright;
}

bool WinHost::showDialogue(const std::string& text, bool notice, bool battery) {
    if (!app->hint || !IsWindowVisible(app->panel) || (!notice && mono() < app->hintUntil)) return false;
    showHint(text, notice ? "dialogueNotice" : "dialogue", notice ? 6 : 3.2, false, 1);
    (void)battery;
    return app->talking;
}

static const wchar_t* hintFontFamily(bool dialogue) {
    if (dialogue) {
        // FR_PRIVATE limits registration to this process, including on portable installs.
        static const bool loaded = AddFontResourceExW(
            (exeDir() + L"\\fonts\\NaikaiFont-Regular.ttf").c_str(), FR_PRIVATE, nullptr) > 0;
        if (loaded) return L"NaikaiFont";
    }
    return L"Microsoft JhengHei UI";
}

static HFONT hintFont(bool dialogue) {
    struct Fonts {
        HFONT handles[2]{};
        ~Fonts() { for (auto handle : handles) if (handle) DeleteObject(handle); }
    };
    static Fonts cache;
    auto& font = cache.handles[dialogue];
    if (!font) font = CreateFontW(-16, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                              OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, ANTIALIASED_QUALITY,
                              DEFAULT_PITCH | FF_DONTCARE, hintFontFamily(dialogue));
    return font;
}

void WinHost::showHint(const std::string& text, const std::string& glyph, double seconds, bool battery, double frac) {
    if (!app->hint) return;
    std::wstring ws = W(text);
    int left = battery ? 30 : 12;
    HFONT font = hintFont(glyph == "dialogue");
    HDC screen = GetDC(nullptr);
    if (!screen || !font) { if (screen) ReleaseDC(nullptr, screen); return; }
    HGDIOBJ old = SelectObject(screen, font);
    SIZE sz{};
    if (!ws.empty()) GetTextExtentPoint32W(screen, ws.c_str(), int(ws.size()), &sz);
    SelectObject(screen, old);
    ReleaseDC(nullptr, screen);
    int width = hintWidthPx(int(sz.cx), left);
    Canvas c;
    c.resize(width, 32);
    drawHintPill(c, text, battery, frac);
    app->diag.hintTextPx = paintHintText(c, font, ws, left);
    RECT r{};
    GetWindowRect(app->panel, &r);
    int x = r.left + (r.right - r.left) / 2 - c.w / 2, y = std::max(0, int(r.top) - 68);
    app->talking = glyph == "dialogue" || glyph == "dialogueNotice";
    if (app->talking) {
        auto box = Rules::bubble(app->pet.position, app->pet.screen.visible, c.w, c.h);
        if (!box) { app->talking = false; return; }
        x = int(box->x);
        y = desktopYDown(GetSystemMetrics(SM_YVIRTUALSCREEN), GetSystemMetrics(SM_CYVIRTUALSCREEN), box->maxY());
    }
    if (!app->talking) {
        MONITORINFO monitor{}; monitor.cbSize = sizeof(monitor);
        if (GetMonitorInfoW(MonitorFromRect(&r, MONITOR_DEFAULTTONEAREST), &monitor)) {
            const auto& work = monitor.rcWork;
            x = std::clamp<int>(x, work.left, std::max<LONG>(work.left, work.right - c.w));
            y = std::clamp<int>(r.top - 68, work.top, std::max<LONG>(work.top, work.bottom - c.h));
        }
    }
    app->hintText = text;
    app->hintUntil = mono() + hintDurationSec(seconds);
    present(app, app->hint, c, x, y);
    ShowWindow(app->hint, SW_SHOWNOACTIVATE);
    if (app->hintCheck)
        std::fprintf(stderr, "hint textpx=%d w=%d sec=%.1f\n", app->diag.hintTextPx, c.w, seconds);
}
