#include "win_app.hpp"
#include "win_decide.hpp"
#include "win_ui.hpp"
#include <windowsx.h>
#include <cstdio>

static WinApp* windowApp(HWND hwnd, UINT msg, LPARAM lp) {
    if (msg == WM_NCCREATE) {
        auto* create = reinterpret_cast<CREATESTRUCTW*>(lp);
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(create->lpCreateParams));
    }
    if (msg == WM_NCDESTROY) SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
    return reinterpret_cast<WinApp*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
}

LRESULT CALLBACK panelProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    auto* app = windowApp(hwnd, msg, lp);
    if (!app) return DefWindowProcW(hwnd, msg, wp, lp);
    if (app->wmTaskbarCreated && msg == app->wmTaskbarCreated) {
        Shell_NotifyIconW(NIM_DELETE, &app->nid);
        addTrayIcon(app);
        app->host.syncChrome();
        return 0;
    }
    switch (msg) {
    case WM_LBUTTONDBLCLK:
    case WM_LBUTTONDOWN: {
        if (!app->pet.interactive() || app->pet.passThrough()) return 0;
        app->pet.grab(app->host.cursor());
        app->pet.interaction.pendingClicks = msg == WM_LBUTTONDBLCLK ? 2 : 1;
        SetCapture(hwnd);
        return 0;
    }
    case WM_MOUSEMOVE:
        if (app->pet.interaction.held) {
            app->pet.drag(app->host.cursor());
        }
        return 0;
    case WM_LBUTTONUP: {
        ReleaseCapture();
        app->pet.release(app->pet.interaction.pendingClicks, app->host.cursor());
        return 0;
    }
    case WM_RBUTTONUP: showMenu(*app, hwnd); return 0;
    case WM_NCHITTEST: {
        if (app->pass) return HTTRANSPARENT;
        POINT p{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
        ScreenToClient(hwnd, &p);
        RECT r; GetClientRect(hwnd, &r);
        double nx = r.right ? double(p.x) / r.right : 0;
        double ny = r.bottom ? 1.0 - double(p.y) / r.bottom : 0;
        if (!app->pet.nearTapAnchor(app->host.cursor()) &&
            app->pet.visibleAlpha({nx * app->pet.panelW(), ny * app->pet.panelH()}) * 255 <= app->pet.pack.manifest.alphaThreshold)
            return HTTRANSPARENT;
        return HTCLIENT;
    }
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

LRESULT CALLBACK hoverProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    auto* app = windowApp(hwnd, msg, lp);
    if (!app) return DefWindowProcW(hwnd, msg, wp, lp);
    if (msg == WM_LBUTTONDOWN) {
        POINT p{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
        int i = Product::hoverButtonAt(p.x, p.y);
        Product::hoverPress(app->pet.hoverMachine, i);
        SetCapture(hwnd);
        return 0;
    }
    if (msg == WM_LBUTTONUP) {
        POINT p{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
        int i = Product::hoverButtonAt(p.x, p.y);
        RECT rc; GetClientRect(hwnd, &rc);
        bool inside = p.x >= 0 && p.y >= 0 && p.x < rc.right && p.y < rc.bottom;
        int activated = Product::hoverRelease(app->pet.hoverMachine, i, inside);
        ReleaseCapture();
        if (activated == 0) showMenu(*app, hwnd);
        else if (activated == 1) app->pet.togglePass();
        else if (activated == 2) app->pet.toggleHide();
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

void ProbeStats::snapshotBaseline() {
    if (resGdi0 >= 0) return;
    DWORD handles = 0;
    GetProcessHandleCount(GetCurrentProcess(), &handles);
    resGdi0 = int(GetGuiResources(GetCurrentProcess(), GR_GDIOBJECTS));
    resUser0 = int(GetGuiResources(GetCurrentProcess(), GR_USEROBJECTS));
    resHandle0 = int(handles);
}

void ProbeStats::recordTick(double now) {
    if (lastTick > 0) tickMs.push_back((now - lastTick) * 1000.0);
    lastTick = now;
}

void ProbeStats::dumpReport(const WinApp& app) const {
    const auto& diag = app.diag;
    if (tickMs.empty()) std::fprintf(stderr, "tick n=0 timer=%d shielded=%d refuge=%d\n", int(app.animationTimer), int(app.pet.shielded.value_or(false)), int(app.pet.refuge.has_value()));
    if (!tickMs.empty()) {
        auto gaps = tickMs;
        std::sort(gaps.begin(), gaps.end());
        auto at = [&](double p) {
            size_t i = size_t(p * double(gaps.size() - 1));
            return gaps[i];
        };
        std::fprintf(stderr, "tick ms n=%zu p50=%.1f p95=%.1f p99=%.1f max=%.1f\n",
                     gaps.size(), at(0.50), at(0.95), at(0.99), gaps.back());
        std::fprintf(stderr, "present full=%d move=%d skip=%d tray=%d\n",
                     diag.fullPresents, diag.movePresents, diag.skipPresents, diag.trayModifies);
        std::fprintf(stderr, "frame ext=%d rect=%d trayAdd=%d monitors=%d runkey=%d hintpx=%d\n",
                     diag.frameExtended, diag.frameRect, diag.trayAdds, GetSystemMetrics(SM_CMONITORS),
                     runKeyPresent(), diag.hintTextPx);
        DWORD handles = 0;
        GetProcessHandleCount(GetCurrentProcess(), &handles);
        std::fprintf(stderr, "res gdi=%d->%lu user=%d->%lu handles=%d->%lu\n",
                     resGdi0, GetGuiResources(GetCurrentProcess(), GR_GDIOBJECTS),
                     resUser0, GetGuiResources(GetCurrentProcess(), GR_USEROBJECTS),
                     resHandle0, handles);
    }
}

static void pollManualPack(HWND hwnd, Companion& selecting) {
    selecting.pollPack();
    if (selecting.manualPackPending && selecting.packProgress.empty()) {
        selecting.manualPackPending = false;
        if (!selecting.packError.empty()) {
            auto text = W(selecting.packError) + L"\n\n已保留原角色。請從「角色」重新選擇資料夾。";
            MessageBoxW(hwnd, text.c_str(), L"未更換角色", MB_OK | MB_ICONWARNING);
        }
    }
}

static void onActivityTimer(WinApp& app) {
    app.notes.poll();
    app.pet.refreshActivity();
    app.syncAnimationTimer();
    if (!app.animationTimer) app.probe.lastTick = 0;
}

static void onAnimationTimer(WinApp& app, double now) {
    if (app.quitAfter > 0) app.probe.recordTick(now);
    app.host.animationTick();
}

static void updateHintWindow(WinApp& app, double now) {
    if (app.talking && IsWindowVisible(app.hint)) {
        auto& surface = app.render.hintSurf;
        auto box = Rules::bubble(app.pet.position, app.pet.screen.visible, surface.w, surface.h);
        if (!box || !app.pet.interactive() || app.pet.refuge) ShowWindow(app.hint, SW_HIDE);
        else {
            int x = int(box->x);
            int y = desktopYDown(GetSystemMetrics(SM_YVIRTUALSCREEN), GetSystemMetrics(SM_CYVIRTUALSCREEN), box->maxY());
            if (x != surface.x || y != surface.y) {
                SetWindowPos(app.hint, nullptr, x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
                surface.x = x;
                surface.y = y;
            }
        }
    }
    if (app.hint && app.hintUntil > 0 && now >= app.hintUntil) {
        ShowWindow(app.hint, SW_HIDE);
        if (app.hintCheck) std::fprintf(stderr, "hint hidden\n");
        app.hintUntil = 0;
    }
}

static void checkRecoveryAndQuit(WinApp& app, double now) {
    if (app.recoverEvent && WaitForSingleObject(app.recoverEvent, 0) == WAIT_OBJECT_0)
        showRecovery(&app);
    if (app.quitAfter > 0 && now - app.start >= app.quitAfter) {
        app.probe.dumpReport(app);
        PostQuitMessage(0);
    }
}

LRESULT CALLBACK trayProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    auto* app = windowApp(hwnd, msg, lp);
    if (!app) return DefWindowProcW(hwnd, msg, wp, lp);
    if (msg == WM_TRAY) {
        if (lp == WM_RBUTTONUP || lp == WM_LBUTTONUP) showMenu(*app, hwnd);
        return 0;
    }
    if (msg == WM_NOTE) {
        app->notes.poll();
        return 0;
    }
    if (msg == WM_HOTKEY) {
        if (app->hotkeys.capturing) return 0;
        if (wp == HOT_PASS && app->hotkeys.passLive) app->pet.togglePass();
        if (wp == HOT_HIDE && app->hotkeys.hideLive) app->pet.toggleHide();
        return 0;
    }
    if (msg == WM_RECOVER) {
        if (wp == CMD_CAPTURE_PASS) captureHotkey(app, true);
        else if (wp == CMD_CAPTURE_HIDE) captureHotkey(app, false);
        else if (wp == CMD_CLEAR_HOTKEYS) {
            app->pet.passHotkey = {};
            app->pet.hideHotkey = {};
            app->pet.savePrefs();
            registerHotkeys(app);
        } else showRecovery(app);
        return 0;
    }
    if (msg == WM_TIMER) {
        // KillTimer does not remove WM_TIMER messages already in the queue.
        if (wp != activityId && (wp != animationId || !app->animationTimer)) return 0;
        pollManualPack(hwnd, app->pet);
        const double now = mono();
        if (app->quitAfter > 0) app->probe.snapshotBaseline();
        if (wp == activityId) onActivityTimer(*app);
        else onAnimationTimer(*app, now);
        updateHintWindow(*app, now);
        checkRecoveryAndQuit(*app, now);
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

HWND makeLayered(WinApp& app, const wchar_t* cls, const wchar_t* title, WNDPROC proc, bool clickThrough) {
    WNDCLASSW wc{};
    wc.lpfnWndProc = proc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = cls;
    wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
    wc.style = CS_DBLCLKS;
    RegisterClassW(&wc);
    DWORD ex = WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE;
    if (clickThrough) ex |= WS_EX_TRANSPARENT;
    return CreateWindowExW(ex, cls, title, WS_POPUP, 0, 0, 144, 156, nullptr, nullptr, wc.hInstance, &app);
}
