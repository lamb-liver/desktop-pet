#include "win_app.hpp"
#include "win_decide.hpp"
#include <cstring>
#include <iterator>

// Only the settings dialog can temporarily become a normal-level ledge.
// Leave account, recovery and confirmation dialogs above the pet.
void WinHost::syncSettingsLevel() {
    HWND window = app->settings;
    if (!window) return;
    const bool supporting = app->pet.seat && app->pet.seat->id == reinterpret_cast<unsigned long long>(window);
    const bool raise = !app->pet.interaction.dragged && !supporting;
    if (((GetWindowLongW(window, GWL_EXSTYLE) & WS_EX_TOPMOST) != 0) == raise) return;
    if (SetWindowPos(window, raise ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
                     SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE)) {
        app->winsAt = -1;
    }
}

void WinHost::hideChrome() {
    if (app->hover) ShowWindow(app->hover, SW_HIDE);
    if (app->hint) ShowWindow(app->hint, SW_HIDE);
}
void WinHost::announcePass(bool passing) {
    std::string how = "系統匣選單恢復";
    auto pass = app->pet.advertisedPassShortcut();
    if (!pass.empty()) how = pass + "、" + how;
    showHint(passing ? "穿透中 · " + how : "已恢復互動", "info", passing ? 3 : 1.6, false, 1);
}
void WinHost::syncChrome() {
    if (!app->panel) return;
    syncSettingsLevel();
    syncHoverBar();
    syncTrayIcon();
}

void WinHost::syncHoverBar() {
    POINT p; GetCursorPos(&p);
    RECT r; GetWindowRect(app->panel, &r);
    const Pt c = cursor();
    const bool nearby = c.y <= app->pet.position.midY() && app->pet.hitTest(c);
    auto overlay = Safety::resolveOverlay(app->pet.lockClickThrough,
                                          app->pet.temporaryUntil && app->pet.host && app->pet.host->unixNow() < *app->pet.temporaryUntil,
                                          false, !app->pet.interactive(), app->pet.hoverChrome, app->pet.interactive(),
                                          app->pet.interaction.held.has_value(), app->pet.menuOpen);
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(monitor);
    GetMonitorInfoW(MonitorFromWindow(app->panel, MONITOR_DEFAULTTONEAREST), &monitor);
    const RECT& work = monitor.rcWork;
    const int w = Product::kHoverBarWidth, h = Product::kHoverBarHeight;
    int hx = r.right + 8 + w <= work.right ? r.right + 8 : r.left - w - 8;
    int hy = r.top + int((r.bottom - r.top) * .82) - h;
    hx = int(clampd(hx, work.left, work.right - w));
    hy = int(clampd(hy, work.top, work.bottom - h));
    RECT hr{};
    const bool visible = app->hover && IsWindowVisible(app->hover) && GetWindowRect(app->hover, &hr);
    const bool onBar = visible && PtInRect(&hr, p);
    if (keepHoverPosition(visible, onBar, GetCapture() == app->hover)) {
        hx = hr.left;
        hy = hr.top;
    }
    const bool toward = Product::isInToolbarCorridor({double(p.x), double(p.y)},
        {double(r.left), double(r.top), double(r.right - r.left), double(r.bottom - r.top)},
        {double(hx), double(hy), Product::kHoverBarWidth, Product::kHoverBarHeight});
    Product::HoverSample sample;
    sample.now = app->pet.host ? app->pet.host->uptime() : 0;
    sample.allowed = overlay.showHoverBar && !app->pet.interaction.dragged;
    sample.nearCharacter = nearby;
    sample.onBar = onBar;
    sample.towardBar = toward;
    bool show = Product::updateHover(app->pet.hoverMachine, sample);
    setTransparent(app->hint, true);
    if (!app->pet.interactive()) hideChrome();
    if (show && app->hover) {
        setTransparent(app->hover, overlay.hoverIgnoresMouse);
        if (!visible || hr.left != hx || hr.top != hy) {
            Canvas c; c.resize(Product::kHoverBarWidth, Product::kHoverBarHeight);
            drawHoverBar(c, -1, app->pet.passThrough());
            present(app, app->hover, c, hx, hy);
            ShowWindow(app->hover, SW_SHOWNOACTIVATE);
        }
    } else if (visible) {
        ShowWindow(app->hover, SW_HIDE);
    }
}

void WinHost::syncTrayIcon() {
    if (!app->trayWnd || !app->nid.hWnd) return;
    auto& diag = app->diag;
    int ind = app->pet.trayIndicator();
    std::wstring tip = W(std::string(DEREQINA_VERSION_LABEL) + " · " + app->pet.activityName());
    if (trayUnchanged(diag.lastTray, ind, tip == diag.lastTip)) return;
    Canvas icon; icon.resize(19, 18);
    drawTrayIcon(icon, ind);
    ICONINFO ii{};
    HDC dc = GetDC(nullptr);
    void* bits = nullptr;
    HBITMAP color = createDib32(dc, icon.w, icon.h, bits);
    if (dc) ReleaseDC(nullptr, dc);
    if (!color) return;
    std::memcpy(bits, icon.px.data(), icon.px.size());
    HBITMAP mask = CreateBitmap(icon.w, icon.h, 1, 1, nullptr);
    ii.fIcon = TRUE; ii.hbmColor = color; ii.hbmMask = mask;
    HICON hi = mask ? CreateIconIndirect(&ii) : nullptr;
    DeleteObject(color);
    if (mask) DeleteObject(mask);
    if (!hi) return;
    auto update = app->nid;
    update.hIcon = hi;
    const size_t length = std::min(tip.size(), std::size(update.szTip) - 1);
    tip.copy(update.szTip, length);
    update.szTip[length] = L'\0';
    const bool modified = Shell_NotifyIconW(NIM_MODIFY, &update);
    DestroyIcon(hi);
    if (!modified) return;
    diag.lastTray = ind;
    diag.lastTip = tip;
    diag.trayModifies++;
}
