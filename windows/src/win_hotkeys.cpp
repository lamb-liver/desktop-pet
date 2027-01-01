#include "win_app.hpp"
#include "win_ui.hpp"
#include "win_dialogs_common.hpp"

static unsigned winMods() {
    unsigned mods = 0;
    if (GetKeyState(VK_MENU) & 0x8000) mods |= Safety::WinAlt;
    if ((GetKeyState(VK_LWIN) | GetKeyState(VK_RWIN)) & 0x8000) mods |= Safety::WinSuper;
    if (GetKeyState(VK_SHIFT) & 0x8000) mods |= Safety::WinShift;
    if (GetKeyState(VK_CONTROL) & 0x8000) mods |= Safety::WinControl;
    return mods;
}

void unregisterHotkeys(WinApp* app) {
    if (!app->trayWnd) return;
    UnregisterHotKey(app->trayWnd, HOT_PASS);
    UnregisterHotKey(app->trayWnd, HOT_HIDE);
    app->hotkeys.passLive = false;
    app->hotkeys.hideLive = false;
}

static UINT winModFlags(unsigned mods) {
    UINT out = 0;
    if (mods & Safety::WinAlt) out |= MOD_ALT;
    if (mods & Safety::WinSuper) out |= MOD_WIN;
    if (mods & Safety::WinShift) out |= MOD_SHIFT;
    if (mods & Safety::WinControl) out |= MOD_CONTROL;
    return out;
}

static bool registerOneHotkey(HWND tray, int id, const Safety::HotkeyChord& chord, std::string& error) {
    if (!chord.assigned) return false;
    if (Safety::conflictsWithSystem(Safety::Platform::Windows, chord.key, chord.modifiers))
        error = "這個組合與系統快捷鍵衝突，未註冊。";
    else if (!RegisterHotKey(tray, id, winModFlags(chord.modifiers), UINT(chord.key)))
        error = "快捷鍵註冊失敗，可能已被其他程式占用。";
    return error.empty();
}

void registerHotkeys(WinApp* app) {
    if (!app->trayWnd) return;
    unregisterHotkeys(app);
    std::string passErr, hideErr;
    const bool passOK = registerOneHotkey(app->trayWnd, HOT_PASS, app->pet.passHotkey, passErr);
    const bool hideOK = registerOneHotkey(app->trayWnd, HOT_HIDE, app->pet.hideHotkey, hideErr);
    app->hotkeys.passLive = passOK;
    app->hotkeys.hideLive = hideOK;
    app->pet.applyHotkeyRegistration(passOK, hideOK, passErr, hideErr);
    app->hotkeys.error.clear();
    if (app->pet.passHotkey.assigned && !passOK) app->hotkeys.error += "穿透快捷鍵：" + passErr + " ";
    if (app->pet.hideHotkey.assigned && !hideOK) app->hotkeys.error += "收起快捷鍵：" + hideErr;
}

static LRESULT CALLBACK captureProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    if (msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN) {
        if (wp == VK_ESCAPE) { DestroyWindow(hwnd); return 0; }
        const unsigned mods = winMods();
        auto* result = reinterpret_cast<Safety::HotkeyChord*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
        if (result && mods && wp >= 'A' && wp <= 'Z') {
            const UINT key = UINT(wp);
            *result = {true, key, mods, false, Safety::conflictsWithSystem(Safety::Platform::Windows, key, mods),
                       Safety::windowsLabel(key, mods)};
            DestroyWindow(hwnd);
            return 0;
        }
    }
    // Let the window procedure receive letters and Escape before dialog navigation.
    if (msg == WM_GETDLGCODE) return DLGC_WANTALLKEYS;
    return DefWindowProcW(hwnd, msg, wp, lp);
}

bool captureHotkey(WinApp* app, bool pass) {
    if (app->hotkeys.capturing) return false;
    WNDCLASSW wc{};
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = L"DereqinaHotkeyCapture";
    wc.lpfnWndProc = captureProc;
    wc.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1);
    RegisterClassW(&wc);
    Safety::HotkeyChord chord{};
    RECT area{};
    if (!SystemParametersInfoW(SPI_GETWORKAREA, 0, &area, 0)) GetWindowRect(GetDesktopWindow(), &area);
    constexpr int width = 390, height = 110;
    HWND dialog = CreateWindowExW(WS_EX_DLGMODALFRAME, wc.lpszClassName, L"設定快捷鍵",
        WS_POPUP | WS_CAPTION | WS_SYSMENU,
        (area.left + area.right - width) / 2, (area.top + area.bottom - height) / 2, width, height,
        app->panel, nullptr, wc.hInstance, nullptr);
    if (!dialog) return false;
    SetWindowLongPtrW(dialog, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(&chord));
    CreateWindowW(L"STATIC", L"按下修飾鍵與 A–Z 的組合鍵，按 Esc 取消。",
                  WS_CHILD | WS_VISIBLE, 16, 18, 350, 40, dialog, nullptr, wc.hInstance, nullptr);
    app->hotkeys.capturing = true;
    runModalWindow(dialog, app->panel, dialog);
    app->hotkeys.capturing = false;
    if (!chord.assigned) return false;
    (pass ? app->pet.passHotkey : app->pet.hideHotkey) = chord;
    app->pet.savePrefs();
    registerHotkeys(app);
    if (!app->hotkeys.error.empty())
        MessageBoxW(app->trayWnd, W(app->hotkeys.error).c_str(), L"快捷鍵未生效", MB_OK | MB_ICONWARNING);
    return true;
}
