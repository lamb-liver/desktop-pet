#include "win_app.hpp"
#include "win_ui.hpp"
#include "win_dialogs_common.hpp"
#include "../res/controls.h"
#include <commdlg.h>

void promptManualEnergy(WinApp& app, HWND hwnd) {
    while (true) {
        auto input = promptText(hwnd, L"手動輸入目前電量", L"上限 240、每 6 分鐘 +1");
        if (!input) {
            app.pet.previewManualEnergy("", true);
            return;
        }
        auto check = app.pet.previewManualEnergy(U(*input), false);
        if (check.ok) {
            app.pet.applyManualEnergy(U(*input));
            return;
        }
        MessageBoxW(hwnd, W(check.error + " · " + check.assumption).c_str(), L"電量輸入無效", MB_OK | MB_ICONWARNING);
    }
}

void chooseExternalPack(WinApp& app, HWND hwnd) {
    auto folder = pickPackFolder(hwnd);
    if (!folder.empty()) app.pet.requestExternalPack(folder);
}

void resolveStartupPack(Companion& pet) {
    while (DialogBoxParamW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDD_PACK), nullptr,
                           choiceProc, reinterpret_cast<LPARAM>(W(pet.packError).c_str())) == IDC_RESELECT) {
        auto folder = pickPackFolder(nullptr);
        if (folder.empty()) continue;
        if (folder == pet.builtinPackDir) {
            pet.preservePackChoice = false;
            pet.packError.clear();
        } else if (!pet.tryExternalPack(folder, pet.builtinExtrasDir)) continue;
        pet.savePrefs();
        break;
    }
    pet.packFallbackNotice = false;
}

void showRecovery(WinApp* app) {
    if (app->recoveryOpen) return;
    app->recoveryOpen = true;
    std::wstring text = W(app->pet.recoverySummary());
    if (!app->hotkeys.error.empty()) text += L"\n" + W(app->hotkeys.error);
    auto cmd = DialogBoxParamW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDD_RECOVER),
                               nullptr, choiceProc, reinterpret_cast<LPARAM>(text.c_str()));
    if (cmd == IDC_SETTINGS) showSettings(*app, nullptr);
    else if (cmd == IDC_QUITPET) PostQuitMessage(0);
    else if (cmd == IDC_SHOWPET && !app->pet.recoverShowCharacter())
        MessageBoxW(nullptr, W(app->pet.recoverySummary()).c_str(), L"仍在避讓", MB_OK | MB_ICONINFORMATION);
    else if (cmd == IDC_INTERACT && !app->pet.recoverInteraction())
        MessageBoxW(nullptr, W(app->pet.recoverySummary()).c_str(), L"仍在穿透", MB_OK | MB_ICONINFORMATION);
    app->recoveryOpen = false;
}

static void importZipFile(WinApp& app, const std::wstring& path) {
    app.pet.importZip(U(path), [&app](const std::string& name) {
        auto text = W("更新「" + name + "」？原資料夾會保留在 packs 下的隱藏備份。");
        return MessageBoxW(app.settings, text.c_str(), L"更新角色包", MB_YESNO | MB_DEFBUTTON2) == IDYES;
    });
}

static int selectedReminder(HWND dlg) {
    HWND list = GetDlgItem(dlg, IDC_PET_TASKS);
    auto row = SendMessageW(list, LB_GETCURSEL, 0, 0);
    return row == LB_ERR ? -1 : int(SendMessageW(list, LB_GETITEMDATA, row, 0));
}

static void refreshPetSettings(WinApp& app, HWND dlg) {
    auto& pet = app.pet;
    bool water = pet.hasRecurringReminder("water",2700), rest = pet.hasRecurringReminder("rest",3600);
    EnableWindow(GetDlgItem(dlg, IDC_PET_EVERYWATER), !water);
    EnableWindow(GetDlgItem(dlg, IDC_PET_EVERYREST), !rest);
    SetDlgItemTextW(dlg, IDC_PET_EVERYWATER, water ? L"每 45 分喝水（已建立）" : L"每 45 分喝水");
    SetDlgItemTextW(dlg, IDC_PET_EVERYREST, rest ? L"每 60 分休息（已建立）" : L"每 60 分休息");
    auto detail = pet.packProgress.empty() ? (pet.packError.empty() ? pet.packDetails() : pet.packError) : pet.packProgress;
    SetDlgItemTextW(dlg, IDC_PET_PACKINFO, W(detail).c_str());
    HWND list = GetDlgItem(dlg, IDC_PET_TASKS);
    int selected = selectedReminder(dlg);
    bool unchanged = SendMessageW(list, LB_GETCOUNT, 0, 0) == LRESULT(pet.reminders.size());
    bool selectedExists = false;
    for (size_t i = 0; i < pet.reminders.size(); ++i) {
        const auto& r = pet.reminders[i];
        if (selected == r.id) {
            selectedExists = true;
            SetDlgItemTextW(dlg, IDC_PET_PAUSE, r.remaining < 0 ? L"暫停" : L"恢復");
        }
        if (!unchanged) continue;
        auto count = SendMessageW(list, LB_GETTEXTLEN, i, 0);
        if (count == LB_ERR) { unchanged = false; continue; }
        std::vector<wchar_t> text(size_t(count) + 1);
        SendMessageW(list, LB_GETTEXT, i, reinterpret_cast<LPARAM>(text.data()));
        unchanged = SendMessageW(list, LB_GETITEMDATA, i, 0) == r.id && W(r.summary()) == text.data();
    }
    EnableWindow(GetDlgItem(dlg, IDC_PET_PAUSE), selectedExists);
    EnableWindow(GetDlgItem(dlg, IDC_PET_DELETEITEM), selectedExists);
    if (unchanged) return;
    auto top = SendMessageW(list, LB_GETTOPINDEX, 0, 0);
    SendMessageW(list, WM_SETREDRAW, FALSE, 0);
    SendMessageW(list, LB_RESETCONTENT, 0, 0);
    for (auto& r : pet.reminders) {
        auto row = SendMessageW(list, LB_ADDSTRING, 0, reinterpret_cast<LPARAM>(W(r.summary()).c_str()));
        SendMessageW(list, LB_SETITEMDATA, row, r.id);
        if (selected == r.id) SendMessageW(list, LB_SETCURSEL, row, 0);
    }
    SendMessageW(list, LB_SETTOPINDEX, top, 0);
    SendMessageW(list, WM_SETREDRAW, TRUE, 0);
    InvalidateRect(list, nullptr, TRUE);
}

static INT_PTR CALLBACK settingsProc(HWND dlg, UINT msg, WPARAM wp, LPARAM lp) {
    if (msg == WM_INITDIALOG) SetWindowLongPtrW(dlg, DWLP_USER, lp);
    auto* context = reinterpret_cast<WinApp*>(GetWindowLongPtrW(dlg, DWLP_USER));
    if (!context) return FALSE;
    auto& app = *context;
    auto& pet = app.pet;
    if (msg == WM_INITDIALOG) {
        SendMessageW(dlg, WM_SETICON, ICON_SMALL, reinterpret_cast<LPARAM>(LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(1))));
        app.settings = dlg;
        DragAcceptFiles(dlg, TRUE);
        SetTimer(dlg, 1, 1000, nullptr);
        refreshPetSettings(app, dlg);
        app.winsAt = -1;
        CheckDlgButton(dlg, IDC_APPROACH, pet.approachCursor ? BST_CHECKED : BST_UNCHECKED);
        CheckDlgButton(dlg, IDC_FULLSCREEN, pet.avoidFullscreen ? BST_CHECKED : BST_UNCHECKED);
        CheckDlgButton(dlg, IDC_SILL, pet.seekSill ? BST_CHECKED : BST_UNCHECKED);
        std::wstring status = pet.pinned ? L"永遠置頂已開啟" : L"永遠置頂已關閉";
        status += pet.hoyolab.linked ? L"\nHoYoLAB 已連動 · " + W(pet.maskedRole()) + L" · " + W(zzzServerTitle(pet.hoyolabServer))
                                   : L"\nHoYoLAB 尚未連動";
        SetDlgItemTextW(dlg, IDC_STATUS, status.c_str());
        return TRUE;
    }
    if (msg == WM_TIMER) { refreshPetSettings(app, dlg); return TRUE; }
    if (msg == WM_DROPFILES) {
        auto drop = reinterpret_cast<HDROP>(wp);
        if (DragQueryFileW(drop, 0xffffffff, nullptr, 0) == 1) {
            std::vector<wchar_t> path(DragQueryFileW(drop, 0, nullptr, 0) + 1);
            DragQueryFileW(drop, 0, path.data(), UINT(path.size()));
            importZipFile(app, path.data());
        } else MessageBoxW(dlg, L"請一次拖入一個角色包 ZIP。", L"匯入角色包", MB_OK);
        DragFinish(drop);
        return TRUE;
    }
    if (msg == WM_DESTROY && app.settings == dlg) {
        app.settings = nullptr;
        app.winsAt = -1;
    }
    if (msg != WM_COMMAND) return FALSE;
    switch (LOWORD(wp)) {
    case IDC_PET_IMPORT: {
        std::vector<wchar_t> file(32768);
        OPENFILENAMEW picker{};
        picker.lStructSize = sizeof picker;
        picker.hwndOwner = dlg;
        picker.lpstrFilter = L"角色包 ZIP\0*.zip\0";
        picker.lpstrFile = file.data();
        picker.nMaxFile = DWORD(file.size());
        picker.Flags = OFN_FILEMUSTEXIST | OFN_NOCHANGEDIR;
        if (GetOpenFileNameW(&picker)) importZipFile(app, file.data());
        break;
    }
    case IDC_PET_REST: pet.remind("rest",25); break;
    case IDC_PET_WATER: pet.remind("water",45); break;
    case IDC_PET_EVERYREST: pet.remind("rest",60,true); break;
    case IDC_PET_EVERYWATER: pet.remind("water",45,true); break;
    case IDC_PET_MANUAL: promptManualEnergy(app, dlg); break;
    case IDC_PET_PAUSE:
    case IDC_PET_DELETEITEM: pet.editReminder(selectedReminder(dlg), LOWORD(wp) == IDC_PET_DELETEITEM); break;
    case IDOK: {
        bool avoid = IsDlgButtonChecked(dlg, IDC_FULLSCREEN) == BST_CHECKED;
        if (avoid != pet.avoidFullscreen) {
            pet.avoidFullscreen = avoid;
            pet.savePrefs();
            pet.refreshActivity(true);
        }
        if ((IsDlgButtonChecked(dlg, IDC_APPROACH) == BST_CHECKED) != pet.approachCursor) pet.toggleApproachCursor();
        if ((IsDlgButtonChecked(dlg, IDC_SILL) == BST_CHECKED) != pet.seekSill) pet.toggleSeekSill();
        EndDialog(dlg, IDOK);
        return TRUE;
    }
    case IDCANCEL:
        EndDialog(dlg, IDCANCEL);
        return TRUE;
    default:
        return FALSE;
    }
    refreshPetSettings(app, dlg);
    return TRUE;
}

void showSettings(WinApp& app, HWND hwnd) {
    if (app.settings) { SetForegroundWindow(app.settings); return; }
    DialogBoxParamW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDD_SETTINGS), hwnd, settingsProc,
                    reinterpret_cast<LPARAM>(&app));
}
