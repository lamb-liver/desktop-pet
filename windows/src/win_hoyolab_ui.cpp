#include "win_app.hpp"
#include "win_ui.hpp"
#include "win_dialogs_common.hpp"
#include <iterator>

namespace {
enum ControlId { HoyoUid = 101, HoyoServer = 102, HoyoAccount = 103, HoyoToken = 104 };

struct HoYoLABWinForm {
    Companion& pet;
    HWND uid = nullptr, server = nullptr, ltuid = nullptr, ltoken = nullptr, status = nullptr;
    bool userPicked = false;
    bool filling = false;
};

std::string hoyolabWinServer(HWND combo) {
    int idx = int(SendMessageW(combo, CB_GETCURSEL, 0, 0));
    if (idx < 0 || size_t(idx) >= std::size(kZZZServers)) return "prod_gf_jp";
    return kZZZServers[idx].code;
}

void hoyolabWinSelect(HoYoLABWinForm* form, const std::string& code) {
    for (size_t i = 0; i < std::size(kZZZServers); i++) {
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
        if (id == HoyoServer && code == CBN_SELCHANGE && !form->filling) form->userPicked = true;
        if (id == HoyoUid && code == EN_CHANGE && !form->userPicked) {
            std::string uid = U(getWindowText(form->uid));
            hoyolabWinSelect(form, zzzSuggestedServer(uid, hoyolabWinServer(form->server), false));
        }
        if (id == IDOK) {
            auto role = U(getWindowText(form->uid));
            auto account = U(getWindowText(form->ltuid));
            auto token = U(getWindowText(form->ltoken));
            if (!form->pet.linkHoYoLAB(role, hoyolabWinServer(form->server), account, token)) {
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

} // namespace

void unlinkHoYoLABFromUI(WinApp& app, HWND hwnd) {
    if (!app.pet.unlinkHoYoLAB()) {
        MessageBoxW(hwnd, W(app.pet.hoyolab.error.empty() ? "無法解除 HoYoLAB 連動。" : app.pet.hoyolab.error).c_str(),
                    L"解除連動失敗", MB_OK | MB_ICONWARNING);
        return;
    }
    MessageBoxW(hwnd, L"已解除 HoYoLAB 連動，登入憑證已從認證管理員刪除。", L"HoYoLAB", MB_OK | MB_ICONINFORMATION);
}

void promptHoYoLAB(WinApp& app, HWND owner) {
    WNDCLASSW wc{};
    wc.lpfnWndProc = hoyolabProc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = L"DereqinaHoYoLAB";
    wc.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1);
    RegisterClassW(&wc);
    HoYoLABWinForm form{app.pet};
    form.userPicked = app.pet.hoyolab.linked;
    HWND dlg = CreateWindowExW(WS_EX_DLGMODALFRAME, L"DereqinaHoYoLAB",
                               app.pet.hoyolab.linked ? L"HoYoLAB 絕區零帳號連動" : L"連動 HoYoLAB 即時電量",
                               WS_POPUP | WS_CAPTION | WS_SYSMENU, 220, 180, 460, 320,
                               owner, nullptr, wc.hInstance, nullptr);
    if (!dlg) return;
    SetWindowLongPtrW(dlg, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(&form));
    CreateWindowW(L"STATIC", L"非官方連動。會送出 UID 與兩個 Cookie。可改手動估算。請勿輸入密碼。已存憑證不會填回。",
                  WS_CHILD | WS_VISIBLE, 12, 10, 420, 36, dlg, nullptr, wc.hInstance, nullptr);
    CreateWindowW(L"STATIC", L"UID", WS_CHILD | WS_VISIBLE, 12, 52, 80, 20, dlg, nullptr, wc.hInstance, nullptr);
    form.uid = CreateWindowW(L"EDIT", W(app.pet.hoyolab.role).c_str(), WS_CHILD | WS_VISIBLE | WS_TABSTOP | WS_BORDER | ES_AUTOHSCROLL,
                             100, 50, 330, 24, dlg, (HMENU)HoyoUid, wc.hInstance, nullptr);
    CreateWindowW(L"STATIC", L"伺服器", WS_CHILD | WS_VISIBLE, 12, 84, 80, 20, dlg, nullptr, wc.hInstance, nullptr);
    form.server = CreateWindowW(L"COMBOBOX", L"", WS_CHILD | WS_VISIBLE | WS_TABSTOP | CBS_DROPDOWNLIST | WS_VSCROLL,
                                100, 82, 330, 140, dlg, (HMENU)HoyoServer, wc.hInstance, nullptr);
    for (auto& s : kZZZServers)
        SendMessageW(form.server, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(W(zzzServerMenuTitle(s.code)).c_str()));
    CreateWindowW(L"STATIC", L"ltuid_v2", WS_CHILD | WS_VISIBLE, 12, 116, 80, 20, dlg, nullptr, wc.hInstance, nullptr);
    form.ltuid = CreateWindowW(L"EDIT", L"", WS_CHILD | WS_VISIBLE | WS_TABSTOP | WS_BORDER | ES_AUTOHSCROLL,
                               100, 114, 330, 24, dlg, (HMENU)HoyoAccount, wc.hInstance, nullptr);
    CreateWindowW(L"STATIC", L"ltoken_v2", WS_CHILD | WS_VISIBLE, 12, 148, 80, 20, dlg, nullptr, wc.hInstance, nullptr);
    form.ltoken = CreateWindowW(L"EDIT", L"", WS_CHILD | WS_VISIBLE | WS_TABSTOP | WS_BORDER | ES_AUTOHSCROLL | ES_PASSWORD,
                                100, 146, 330, 24, dlg, (HMENU)HoyoToken, wc.hInstance, nullptr);
    form.status = CreateWindowW(L"STATIC", app.pet.hoyolab.linked ? W("目前 UID " + app.pet.maskedRole()).c_str() : L"",
                                WS_CHILD | WS_VISIBLE, 12, 180, 420, 36, dlg, nullptr, wc.hInstance, nullptr);
    CreateWindowW(L"BUTTON", L"驗證並連動", WS_CHILD | WS_VISIBLE | WS_TABSTOP | BS_DEFPUSHBUTTON, 230, 230, 100, 28, dlg, (HMENU)IDOK, wc.hInstance, nullptr);
    CreateWindowW(L"BUTTON", L"取消", WS_CHILD | WS_VISIBLE | WS_TABSTOP, 340, 230, 90, 28, dlg, (HMENU)IDCANCEL, wc.hInstance, nullptr);
    // Do not refill saved cookies into the form.
    form.filling = true;
    hoyolabWinSelect(&form, zzzSavedServer(app.pet.hoyolabServer));
    form.filling = false;
    runModalWindow(dlg, owner, form.uid);
}
