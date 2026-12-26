#include "win_app.hpp"

Product::StatusInput winStatus() {
    Product::StatusInput in;
    auto& pet = gApp->pet;
    in.modeTitle = pet.mode == CompanionMode::Stay ? "原地陪伴" : pet.mode == CompanionMode::Quiet ? "安靜陪伴" : "自由活動";
    in.screenName = pet.screen.name.empty() ? "主螢幕" : pet.screen.name;
    in.hiddenManual = pet.snoozeUntil.has_value();
    if (pet.snoozeUntil && pet.host) {
        double left = *pet.snoozeUntil - pet.host->unixNow();
        if (left < 86400 * 30) in.hideMinutesLeft = std::max(1, int(std::ceil(left / 60.0)));
    }
    in.hiddenByAvoidance = (pet.shielded && *pet.shielded) && !pet.snoozeUntil;
    in.passManual = pet.lockClickThrough;
    in.passTimed = pet.temporaryUntil.has_value();
    in.quietMode = false; // modeTitle already indicates quiet; user clicks still work
    in.originalScreenMissing = pet.originalScreenMissing;
    in.onMainAfterFallback = pet.originalScreenMissing;
    in.perched = pet.seat.has_value();
    in.stayOnSill = pet.stayOnSill;
    if (pet.queuedAction) in.queuedAction = *pet.queuedAction;
    return in;
}

std::wstring gPromptText;
int gPromptResult = IDCANCEL;

LRESULT CALLBACK promptProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    if (msg == WM_COMMAND && (LOWORD(wp) == IDOK || LOWORD(wp) == IDCANCEL)) {
        gPromptResult = LOWORD(wp);
        if (LOWORD(wp) == IDOK) {
            wchar_t buf[64] = L"";
            GetDlgItemTextW(hwnd, 101, buf, 64);
            gPromptText = buf;
        } else gPromptText.clear();
        DestroyWindow(hwnd);
        return 0;
    }
    if (msg == WM_CLOSE) { gPromptResult = IDCANCEL; gPromptText.clear(); DestroyWindow(hwnd); return 0; }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

bool promptText(HWND owner, const wchar_t* title, const wchar_t* hint) {
    WNDCLASSW wc{};
    wc.lpfnWndProc = promptProc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = L"DereqinaPrompt";
    wc.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1);
    RegisterClassW(&wc);
    gPromptResult = IDCANCEL;
    gPromptText.clear();
    HWND dlg = CreateWindowExW(WS_EX_DLGMODALFRAME, L"DereqinaPrompt", title,
                               WS_POPUP | WS_CAPTION | WS_SYSMENU, 240, 240, 360, 160,
                               owner, nullptr, wc.hInstance, nullptr);
    CreateWindowW(L"STATIC", hint, WS_CHILD | WS_VISIBLE, 12, 12, 320, 36, dlg, nullptr, wc.hInstance, nullptr);
    HWND edit = CreateWindowW(L"EDIT", L"", WS_CHILD | WS_VISIBLE | WS_TABSTOP | WS_BORDER | ES_AUTOHSCROLL, 12, 52, 320, 24, dlg, (HMENU)101, wc.hInstance, nullptr);
    CreateWindowW(L"BUTTON", L"確定", WS_CHILD | WS_VISIBLE | WS_TABSTOP | BS_DEFPUSHBUTTON, 160, 88, 80, 26, dlg, (HMENU)IDOK, wc.hInstance, nullptr);
    CreateWindowW(L"BUTTON", L"取消", WS_CHILD | WS_VISIBLE | WS_TABSTOP, 250, 88, 80, 26, dlg, (HMENU)IDCANCEL, wc.hInstance, nullptr);
    ShowWindow(dlg, SW_SHOW);
    SetFocus(edit);
    MSG msg;
    while (IsWindow(dlg) && GetMessageW(&msg, nullptr, 0, 0)) {
        if (!IsDialogMessageW(dlg, &msg)) {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
    return gPromptResult == IDOK;
}

void promptHoYoLAB(HWND hwnd);
void unlinkHoYoLABFromUI(HWND hwnd);

void promptManualEnergy(HWND hwnd) {
    while (true) {
        if (!promptText(hwnd, L"手動輸入目前電量", L"上限 240、每 6 分鐘 +1")) {
            gApp->pet.previewManualEnergy("", true);
            return;
        }
        auto check = gApp->pet.previewManualEnergy(U(gPromptText), false);
        if (check.ok) {
            gApp->pet.applyManualEnergy(U(gPromptText));
            return;
        }
        MessageBoxW(hwnd, W(check.error + " · " + check.assumption).c_str(), L"電量輸入無效", MB_OK | MB_ICONWARNING);
    }
}

void chooseExternalPack(HWND hwnd) {
    BROWSEINFOW bi{};
    bi.hwndOwner = hwnd;
    bi.lpszTitle = L"選擇影格包資料夾";
    bi.ulFlags = BIF_RETURNONLYFSDIRS | BIF_NEWDIALOGSTYLE;
    PIDLIST_ABSOLUTE pidl = SHBrowseForFolderW(&bi);
    if (!pidl) return;
    wchar_t path[MAX_PATH] = L"";
    SHGetPathFromIDListW(pidl, path);
    CoTaskMemFree(pidl);
    std::string folder = U(path);
    if (!folder.empty()) gApp->pet.requestExternalPack(folder);
}

struct HoYoLABWinForm {
    HWND uid = nullptr, server = nullptr, ltuid = nullptr, ltoken = nullptr, status = nullptr;
    bool userPicked = false;
    bool filling = false;
};

std::wstring gHoYoText(HWND h) {
    int n = GetWindowTextLengthW(h);
    std::wstring w(n, 0);
    if (n) GetWindowTextW(h, &w[0], n + 1);
    return w;
}

std::string hoyolabWinServer(HWND combo) {
    int idx = int(SendMessageW(combo, CB_GETCURSEL, 0, 0));
    if (idx < 0 || idx >= 4) return "prod_gf_jp";
    return kZZZServers[idx].code;
}

void hoyolabWinSelect(HoYoLABWinForm* form, const std::string& code) {
    for (int i = 0; i < 4; i++) {
        if (code == kZZZServers[i].code) {
            form->filling = true;
            SendMessageW(form->server, CB_SETCURSEL, i, 0);
            form->filling = false;
            return;
        }
    }
}

LRESULT CALLBACK hoyolabProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    auto* form = reinterpret_cast<HoYoLABWinForm*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    if (msg == WM_COMMAND && form) {
        int id = LOWORD(wp);
        int code = HIWORD(wp);
        if (id == 102 && code == CBN_SELCHANGE && !form->filling) form->userPicked = true;
        if (id == 101 && code == EN_CHANGE && !form->userPicked) {
            std::string uid = U(gHoYoText(form->uid));
            hoyolabWinSelect(form, zzzSuggestedServer(uid, hoyolabWinServer(form->server), false));
        }
        if (id == IDOK) {
            auto role = U(gHoYoText(form->uid));
            auto account = U(gHoYoText(form->ltuid));
            auto token = U(gHoYoText(form->ltoken));
            if (!gApp->pet.linkHoYoLAB(role, hoyolabWinServer(form->server), account, token)) {
                SetWindowTextW(form->status, L"請填寫數字 UID、ltuid_v2 與 ltoken_v2。");
                return 0;
            }
            DestroyWindow(hwnd);
            return 0;
        }
        if (id == IDCANCEL) { DestroyWindow(hwnd); return 0; }
    }
    if (msg == WM_CLOSE) { DestroyWindow(hwnd); return 0; }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

void unlinkHoYoLABFromUI(HWND hwnd) {
    if (!gApp->pet.unlinkHoYoLAB()) {
        MessageBoxW(hwnd, W(gApp->pet.hoyolabError.empty() ? "無法解除 HoYoLAB 連動。" : gApp->pet.hoyolabError).c_str(),
                    L"解除連動失敗", MB_OK | MB_ICONWARNING);
        return;
    }
    MessageBoxW(hwnd, L"已解除 HoYoLAB 連動，登入憑證已從認證管理員刪除。", L"HoYoLAB", MB_OK | MB_ICONINFORMATION);
}

void promptHoYoLAB(HWND owner) {
    WNDCLASSW wc{};
    wc.lpfnWndProc = hoyolabProc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = L"DereqinaHoYoLAB";
    wc.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1);
    RegisterClassW(&wc);
    HoYoLABWinForm form;
    form.userPicked = gApp->pet.hoyolabLinked;
    HWND dlg = CreateWindowExW(WS_EX_DLGMODALFRAME, L"DereqinaHoYoLAB",
                               gApp->pet.hoyolabLinked ? L"HoYoLAB 絕區零帳號連動" : L"連動 HoYoLAB 即時電量",
                               WS_POPUP | WS_CAPTION | WS_SYSMENU, 220, 180, 460, 320,
                               owner, nullptr, wc.hInstance, nullptr);
    SetWindowLongPtrW(dlg, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(&form));
    CreateWindowW(L"STATIC", L"非官方連動。會送出 UID 與兩個 Cookie。可改手動估算。請勿輸入密碼。已存憑證不會填回。",
                  WS_CHILD | WS_VISIBLE, 12, 10, 420, 36, dlg, nullptr, wc.hInstance, nullptr);
    CreateWindowW(L"STATIC", L"UID", WS_CHILD | WS_VISIBLE, 12, 52, 80, 20, dlg, nullptr, wc.hInstance, nullptr);
    form.uid = CreateWindowW(L"EDIT", W(gApp->pet.hoyolabRole).c_str(), WS_CHILD | WS_VISIBLE | WS_TABSTOP | WS_BORDER | ES_AUTOHSCROLL,
                             100, 50, 330, 24, dlg, (HMENU)101, wc.hInstance, nullptr);
    CreateWindowW(L"STATIC", L"伺服器", WS_CHILD | WS_VISIBLE, 12, 84, 80, 20, dlg, nullptr, wc.hInstance, nullptr);
    form.server = CreateWindowW(L"COMBOBOX", L"", WS_CHILD | WS_VISIBLE | WS_TABSTOP | CBS_DROPDOWNLIST | WS_VSCROLL,
                                100, 82, 330, 140, dlg, (HMENU)102, wc.hInstance, nullptr);
    for (auto& s : kZZZServers)
        SendMessageW(form.server, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(W(zzzServerMenuTitle(s.code)).c_str()));
    CreateWindowW(L"STATIC", L"ltuid_v2", WS_CHILD | WS_VISIBLE, 12, 116, 80, 20, dlg, nullptr, wc.hInstance, nullptr);
    form.ltuid = CreateWindowW(L"EDIT", L"", WS_CHILD | WS_VISIBLE | WS_TABSTOP | WS_BORDER | ES_AUTOHSCROLL,
                               100, 114, 330, 24, dlg, (HMENU)103, wc.hInstance, nullptr);
    CreateWindowW(L"STATIC", L"ltoken_v2", WS_CHILD | WS_VISIBLE, 12, 148, 80, 20, dlg, nullptr, wc.hInstance, nullptr);
    form.ltoken = CreateWindowW(L"EDIT", L"", WS_CHILD | WS_VISIBLE | WS_TABSTOP | WS_BORDER | ES_AUTOHSCROLL | ES_PASSWORD,
                                100, 146, 330, 24, dlg, (HMENU)104, wc.hInstance, nullptr);
    form.status = CreateWindowW(L"STATIC", gApp->pet.hoyolabLinked ? W("目前 UID " + gApp->pet.maskedRole()).c_str() : L"",
                                WS_CHILD | WS_VISIBLE, 12, 180, 420, 36, dlg, nullptr, wc.hInstance, nullptr);
    CreateWindowW(L"BUTTON", L"驗證並連動", WS_CHILD | WS_VISIBLE | WS_TABSTOP | BS_DEFPUSHBUTTON, 230, 230, 100, 28, dlg, (HMENU)IDOK, wc.hInstance, nullptr);
    CreateWindowW(L"BUTTON", L"取消", WS_CHILD | WS_VISIBLE | WS_TABSTOP, 340, 230, 90, 28, dlg, (HMENU)IDCANCEL, wc.hInstance, nullptr);
    // Do not refill saved cookies into the form.
    form.filling = true;
    hoyolabWinSelect(&form, zzzSavedServer(gApp->pet.hoyolabServer));
    form.filling = false;
    ShowWindow(dlg, SW_SHOW);
    SetFocus(form.uid);
    MSG msg;
    while (IsWindow(dlg) && GetMessageW(&msg, nullptr, 0, 0)) {
        if (!IsDialogMessageW(dlg, &msg)) {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
}
