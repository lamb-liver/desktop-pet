#include "win_app.hpp"
#include "win_launch.hpp"
#include "win_ui.hpp"

bool WinApp::init(const LaunchOptions& opt) {
    host.app = this;
    pet.host = &host;
    pet.platform = Safety::Platform::Windows;
    pet.useContactClock = true;
    quitAfter = opt.quitAfter;
    hintCheck = opt.hintCheck;
    start = mono();
    if (!pet.loadPack(U(opt.packW), U(opt.extrasW))) {
        MessageBoxW(nullptr, W(pet.packError).c_str(), L"無法開啟影格包", MB_ICONERROR);
        return false;
    }
    pet.loadPrefs(host.configDir() + "\\settings.json");
    pet.loadDialoguePreferences();
    if (pet.packFallbackNotice && !opt.isProbe()) resolveStartupPack(pet);
    pet.start(mono());

    panel = makeLayered(*this, L"Dereqina3DPanel", L"桌寵", panelProc);
    hover = makeLayered(*this, L"Dereqina3DHover", L"桌寵工具列", hoverProc);
    hint = makeLayered(*this, L"Dereqina3DHint", L"桌寵提示", DefWindowProcW, true);
    if (!panel || !hover || !hint) return false;
    host.place(pet.position);
    ShowWindow(panel, SW_SHOWNOACTIVATE);

    WNDCLASSW tw{};
    tw.lpfnWndProc = trayProc;
    tw.hInstance = GetModuleHandleW(nullptr);
    tw.lpszClassName = L"Dereqina3DTray";
    RegisterClassW(&tw);
    trayWnd = CreateWindowW(L"Dereqina3DTray", L"tray", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, tw.hInstance, this);
    if (!trayWnd) return false;
    wmTaskbarCreated = RegisterWindowMessageW(L"TaskbarCreated");
    addTrayIcon(this);
    registerHotkeys(this);
    if (hintCheck) {
        host.showHint("提示文字檢查", "info", 2, false, 1);
        if (wmTaskbarCreated) SendMessageW(panel, wmTaskbarCreated, 0, 0);
    }
    if (pet.hotkeyUpgradeNotice || !hotkeys.error.empty()) {
        std::string msg = pet.hotkeyUpgradeNotice
            ? "先前的預設快捷鍵可能與系統衝突或註冊失敗，請從系統匣選單重新指定。"
            : hotkeys.error;
        host.showHint(msg, "info", 6, false, 1);
        pet.hotkeyUpgradeNotice = false;
    }
    pet.refreshActivity();
    syncAnimationTimer();
    if (!SetTimer(trayWnd, activityId, 1000, nullptr)) {
        MessageBoxW(panel, L"無法啟動背景計時器，請重新開啟桌寵。", L"桌寵", MB_ICONERROR);
        return false;
    }
    initialized = true;
    return true;
}

int WinApp::run() {
    MSG msg{};
    for (;;) {
        const BOOL result = GetMessageW(&msg, nullptr, 0, 0);
        if (result <= 0) return result == 0 ? int(msg.wParam) : 1;
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
}

WinApp::~WinApp() { shutdown(); }

void WinApp::shutdown() {
    notes.close();
    if (trayWnd) {
        KillTimer(trayWnd, animationId);
        KillTimer(trayWnd, activityId);
    }
    if (initialized && quitAfter <= 0) pet.savePrefs();
    if (nid.hWnd) Shell_NotifyIconW(NIM_DELETE, &nid);
    if (trayWnd) unregisterHotkeys(this);
    for (HWND window : {panel, hover, hint, trayWnd}) {
        if (window) DestroyWindow(window);
    }
}
