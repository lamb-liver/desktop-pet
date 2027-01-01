#include "win_app.hpp"
#include "win_decide.hpp"
#include "win_menu_packs.hpp"
#include "win_ui.hpp"

namespace {
HMENU buildTimedMenu() {
    HMENU timed = CreatePopupMenu();
    AppendMenuW(timed, MF_STRING, CMD_HIDE_10, L"收起 10 分鐘");
    AppendMenuW(timed, MF_STRING, CMD_HIDE_30, L"收起 30 分鐘");
    AppendMenuW(timed, MF_STRING, CMD_HIDE_60, L"收起 60 分鐘");
    AppendMenuW(timed, MF_STRING, CMD_PASS_10, L"滑鼠穿透 10 分鐘");
    return timed;
}

HMENU buildModesMenu(const Companion& pet) {
    HMENU modes = CreatePopupMenu();
    AppendMenuW(modes, MF_STRING | (pet.mode == CompanionMode::Free ? MF_CHECKED : 0), CMD_MODE_FREE, L"自由活動");
    AppendMenuW(modes, MF_STRING | (pet.mode == CompanionMode::Stay ? MF_CHECKED : 0), CMD_MODE_STAY, L"原地陪伴");
    AppendMenuW(modes, MF_STRING | (pet.mode == CompanionMode::Quiet ? MF_CHECKED : 0), CMD_MODE_QUIET, L"安靜陪伴");
    return modes;
}

HMENU buildInteractMenu(const Companion& pet) {
    HMENU interact = CreatePopupMenu();
    if (pet.seat) {
        AppendMenuW(interact, MF_STRING, CMD_STAY_SILL, pet.stayOnSill ? L"取消留在這個窗沿" : L"留在這個窗沿");
        AppendMenuW(interact, MF_STRING, CMD_RISE, L"起身");
    }
    AppendMenuW(interact, MF_STRING, CMD_GREETING, L"打招呼");
    AppendMenuW(interact, MF_STRING | (pet.pack.stretchEnabled() ? 0 : MF_GRAYED), CMD_STRETCH, L"伸懶腰");
    AppendMenuW(interact, MF_STRING, CMD_TUCK, L"整理頭髮");
    return interact;
}

HMENU buildPlaceMenu(const Companion& pet) {
    HMENU place = CreatePopupMenu();
    AppendMenuW(place, MF_STRING | (pet.widthPt == 108 ? MF_CHECKED : 0), CMD_WIDTH_108, L"小 · 108 pt");
    AppendMenuW(place, MF_STRING | (pet.widthPt == 144 ? MF_CHECKED : 0), CMD_WIDTH_144, L"標準 · 144 pt");
    AppendMenuW(place, MF_STRING | (pet.widthPt == 180 ? MF_CHECKED : 0), CMD_WIDTH_180, L"中大 · 180 pt");
    AppendMenuW(place, MF_STRING | (pet.widthPt == 216 ? MF_CHECKED : 0), CMD_WIDTH_216, L"大 · 216 pt");
    AppendMenuW(place, MF_STRING | (pet.freeRoamDesktop ? MF_CHECKED : 0), CMD_ROAM, L"自由桌面漫步（不強制掉落）");
    if (pet.deferredWidth) AppendMenuW(place, MF_STRING | MF_GRAYED, 0, W("待套用大小 · " + std::to_string(*pet.deferredWidth) + " pt").c_str());
    AppendMenuW(place, MF_STRING, CMD_FLOOR, L"回到螢幕底部");
    return place;
}

HMENU buildRemindMenu(const Companion& pet) {
    HMENU remind = CreatePopupMenu();
    AppendMenuW(remind, MF_STRING, CMD_REST, L"25 分鐘後提醒休息");
    AppendMenuW(remind, MF_STRING, CMD_WATER, L"45 分鐘後提醒喝水");
    AppendMenuW(remind, MF_STRING, CMD_MANUAL_ENERGY, L"手動輸入目前電量…");
    if (pet.hoyolab.linked) {
        AppendMenuW(remind, MF_STRING | MF_GRAYED, 0, W("UID " + pet.maskedRole() + " · " + zzzServerTitle(pet.hoyolabServer)).c_str());
        AppendMenuW(remind, MF_STRING, CMD_LINK, L"更改 HoYoLAB 連動…");
        AppendMenuW(remind, MF_STRING, CMD_UNLINK, L"解除 HoYoLAB 連動");
    } else {
        AppendMenuW(remind, MF_STRING, CMD_LINK, L"連動 HoYoLAB 即時電量…");
        if (!pet.hoyolab.error.empty()) AppendMenuW(remind, MF_STRING, CMD_UNLINK, L"重試清除 HoYoLAB 憑證");
    }
    if (!pet.hoyolabLinkStatus.empty()) AppendMenuW(remind, MF_STRING | MF_GRAYED, 0, W(pet.hoyolabLinkStatus).c_str());
    if (pet.hoyolabLinkPending) AppendMenuW(remind, MF_STRING, CMD_CANCEL_LINK, L"取消待驗證的 HoYoLAB 連動");
    if (!pet.reminderStatus().empty()) AppendMenuW(remind, MF_STRING | MF_GRAYED, 0, W(pet.reminderStatus()).c_str());
    if (pet.hoyolab.linked) AppendMenuW(remind, MF_STRING | MF_GRAYED, 0, W(pet.hoyolabStatus(true)).c_str());
    return remind;
}

HMENU buildLinesMenu() {
    HMENU lines = CreatePopupMenu();
    AppendMenuW(lines, MF_STRING, CMD_OPEN_DIALOGUE, L"開啟台詞檔…");
    AppendMenuW(lines, MF_STRING, CMD_CHECK_DIALOGUE, L"檢查台詞（不載入）…");
    AppendMenuW(lines, MF_STRING, CMD_RELOAD_DIALOGUE, L"重新載入台詞");
    AppendMenuW(lines, MF_STRING, CMD_DEFAULT_DIALOGUE, L"恢復內建台詞（保留自訂檔）");
    return lines;
}

HMENU buildPacksMenu(const Companion& pet, std::vector<MenuPack>& choices) {
    HMENU packs = CreatePopupMenu();
    auto currentId = pet.currentPackId.empty() ? std::string("dereqina") : pet.currentPackId;
    AppendMenuW(packs, MF_STRING | (currentId == "dereqina" ? MF_CHECKED : 0), CMD_PACK_BUILTIN, L"德蕾琪娜（內建）");
    for (const auto& note : {pet.packProgress, pet.packError, pet.dialogueError})
        if (!note.empty()) AppendMenuW(packs, MF_STRING | MF_GRAYED, 0, W(note).c_str());
    const auto entries = collectMenuPacks(pet, U(exeDir()));
    const auto current = std::find_if(entries.begin(), entries.end(), [&](const MenuPack& entry) {
        return packIdKey(entry.listing.id) == packIdKey(currentId);
    });
    if (currentId != "dereqina" && current == entries.end())
        AppendMenuW(packs, MF_STRING | MF_CHECKED | MF_GRAYED, 0, W("目前使用 · " + pet.pack.characterName).c_str());
    for (const auto& item : entries) {
        const auto& pack = item.listing;
        if (!pack.problem.empty()) {
            AppendMenuW(packs, MF_STRING | MF_GRAYED, 0, W(pack.problem).c_str());
            continue;
        }
        const int command = CMD_PACK_FIRST + int(choices.size());
        if (command > CMD_PACK_LAST) break;
        choices.push_back(item);
        AppendMenuW(packs, MF_STRING | (currentId == pack.id ? MF_CHECKED : 0), command, W(pack.name).c_str());
    }
    AppendMenuW(packs, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(packs, MF_STRING, CMD_LOAD_FOLDER, L"載入角色包或影格包資料夾…");
    AppendMenuW(packs, MF_STRING, CMD_OPEN_PACKS, L"打開角色包資料夾");
    AppendMenuW(packs, MF_STRING, CMD_PACK_HELP, L"如何新增角色？");
    return packs;
}

HMENU buildSettingsMenu(const Companion& pet) {
    HMENU settings = CreatePopupMenu();
    AppendMenuW(settings, MF_STRING, CMD_SETTINGS, L"陪伴設定…");
    AppendMenuW(settings, MF_STRING | (pet.approachCursor ? MF_CHECKED : 0), CMD_APPROACH, L"靠近游標");
    AppendMenuW(settings, MF_STRING | (pet.seekSill ? MF_CHECKED : 0), CMD_SEEK_SILL, L"自己找窗沿");
    AppendMenuW(settings, MF_STRING | (pet.pinned ? MF_CHECKED : 0), CMD_PIN, L"永遠置頂");
    return settings;
}

HMENU buildMenu(const Companion& pet, std::vector<MenuPack>& choices) {
    HMENU m = CreatePopupMenu();
    auto status = buildWinStatus(pet);
    AppendMenuW(m, MF_STRING | MF_GRAYED, 0, W(Product::statusSummary(status)).c_str());
    const Product::MenuControls controls(status);
    for (auto command : controls.shortcuts) {
        const auto title = W(Product::title(command));
        if (command == Product::MenuCommand::RestoreInteraction) AppendMenuW(m, MF_STRING, CMD_RECOVER_INTERACTION, title.c_str());
        else if (command == Product::MenuCommand::Rules || command == Product::MenuCommand::EditRule) AppendMenuW(m, MF_STRING, CMD_RULES, title.c_str());
        else if (command == Product::MenuCommand::CancelQueued) AppendMenuW(m, MF_STRING, CMD_CANCEL_ACTION, title.c_str());
    }
    const auto hideTitle = W(Product::title(controls.visibility));
    if (controls.visibility == Product::MenuCommand::Show) AppendMenuW(m, MF_STRING, CMD_SHOW_PET, hideTitle.c_str());
    else AppendMenuW(m, MF_STRING, CMD_TOGGLE_HIDE, hideTitle.c_str());
    AppendMenuW(m, MF_STRING | (pet.passThrough() ? MF_CHECKED : 0), CMD_TOGGLE_PASS, W(Safety::menuTitle("滑鼠穿透", pet.passHotkey)).c_str());
    auto note = Product::passAnnotation(status.pass);
    if (!note.empty()) AppendMenuW(m, MF_STRING | MF_GRAYED, 0, W(note).c_str());
    AppendMenuW(m, MF_POPUP, reinterpret_cast<UINT_PTR>(buildTimedMenu()), L"計時選項");
    AppendMenuW(m, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(m, MF_POPUP, reinterpret_cast<UINT_PTR>(buildModesMenu(pet)), L"陪伴模式");
    AppendMenuW(m, MF_POPUP, reinterpret_cast<UINT_PTR>(buildInteractMenu(pet)), L"互動");
    AppendMenuW(m, MF_POPUP, reinterpret_cast<UINT_PTR>(buildPlaceMenu(pet)), L"大小與位置");
    AppendMenuW(m, MF_POPUP, reinterpret_cast<UINT_PTR>(buildRemindMenu(pet)), L"提醒與電量");
    AppendMenuW(m, MF_POPUP, reinterpret_cast<UINT_PTR>(buildLinesMenu()), L"對話台詞");
    AppendMenuW(m, MF_POPUP, reinterpret_cast<UINT_PTR>(buildPacksMenu(pet, choices)), L"角色");
    AppendMenuW(m, MF_POPUP, reinterpret_cast<UINT_PTR>(buildSettingsMenu(pet)), L"設定");
    AppendMenuW(m, MF_STRING, CMD_CAPTURE_PASS, L"設定穿透快捷鍵…");
    AppendMenuW(m, MF_STRING, CMD_CAPTURE_HIDE, L"設定收起快捷鍵…");
    AppendMenuW(m, MF_STRING, CMD_CLEAR_HOTKEYS, L"清除快捷鍵");
    AppendMenuW(m, MF_STRING, CMD_HELP, L"操作說明");
    AppendMenuW(m, MF_STRING, CMD_REPLAY_TIPS, L"重播操作提示");
    AppendMenuW(m, MF_STRING, CMD_RESET, L"重設為預設值…");
    AppendMenuW(m, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(m, MF_STRING | MF_GRAYED, 0, W(Product::bundledVersionLabel()).c_str());
    AppendMenuW(m, MF_STRING, CMD_QUIT, L"結束桌寵");
    return m;
}

void dispatchMenuCommand(WinApp& app, HWND hwnd, int cmd, const std::vector<MenuPack>& choices) {
    auto& pet = app.pet;
    switch (cmd) {
    case CMD_GREETING: pet.trigger("greeting"); break;
    case CMD_STRETCH: pet.trigger("stretch"); break;
    case CMD_TUCK: pet.trigger("tuck"); break;
    case CMD_MODE_FREE: pet.setMode(CompanionMode::Free); break;
    case CMD_MODE_STAY: pet.setMode(CompanionMode::Stay); break;
    case CMD_MODE_QUIET: pet.setMode(CompanionMode::Quiet); break;
    case CMD_WIDTH_108: pet.setWidth(108); break;
    case CMD_WIDTH_144: pet.setWidth(144); break;
    case CMD_WIDTH_180: pet.setWidth(180); break;
    case CMD_WIDTH_216: pet.setWidth(216); break;
    case CMD_TOGGLE_PASS: pet.togglePass(); break;
    case CMD_TOGGLE_HIDE: pet.toggleHide(); break;
    case CMD_SHOW_PET:
        if (!pet.recoverShowCharacter())
            MessageBoxW(hwnd, W(pet.recoverySummary()).c_str(), L"無法顯示角色", MB_OK | MB_ICONINFORMATION);
        break;
    case CMD_RECOVER_INTERACTION:
        if (!pet.recoverInteraction())
            MessageBoxW(hwnd, W(pet.recoverySummary()).c_str(), L"無法恢復互動", MB_OK | MB_ICONINFORMATION);
        break;
    case CMD_RULES:
        MessageBoxW(hwnd, W(pet.recoverySummary()).c_str(), L"生效規則", MB_OK | MB_ICONINFORMATION);
        break;
    case CMD_CANCEL_ACTION:
        pet.queuedAction.reset();
        break;
    case CMD_CAPTURE_PASS:
    case CMD_CAPTURE_HIDE:
    case CMD_CLEAR_HOTKEYS:
        PostMessageW(app.trayWnd, WM_RECOVER, WPARAM(cmd), 0);
        break;
    case CMD_REST:
    case CMD_WATER: {
        const char* kind = cmd == CMD_REST ? "rest" : "water";
        double minutes = cmd == CMD_REST ? 25 : 45;
        pet.remind(kind, minutes);
        break;
    }
    case CMD_MANUAL_ENERGY: promptManualEnergy(app, hwnd); break;
    case CMD_LINK: promptHoYoLAB(app, hwnd); break;
    case CMD_UNLINK: unlinkHoYoLABFromUI(app, hwnd); break;
    case CMD_CANCEL_LINK: pet.cancelHoYoLABLink(); break;
    case CMD_LOAD_FOLDER: chooseExternalPack(app, hwnd); break;
    case CMD_PACK_HELP:
        MessageBoxW(hwnd, L"角色包可包含專屬動作、觸摸區和台詞。影格包主要提供動作。即使只有影格包，也可以從同一入口載入。\n\n"
                          L"先解壓 ZIP，再選擇含 manifest.json 的資料夾。程式會記住路徑，請保留原資料夾。\n\n"
                          L"想要常駐在清單裡？把整個角色資料夾放入「打開角色包資料夾」的位置，再開一次選單。",
                    L"新增角色", MB_OK | MB_ICONINFORMATION);
        break;
    case CMD_ROAM: pet.toggleFreeRoam(); break;
    case CMD_FLOOR: pet.returnToFloor(); break;
    case CMD_HELP:
        MessageBoxW(hwnd,
            L"• 點頭或帽子會出現愛心，雙擊伸懶腰。右鍵選「角色」可以換人。\n"
            L"• 開啟選單：在她身上按右鍵、把滑鼠停在她身上再按頭頂的「⋯」，或點系統匣圖示。\n"
            L"• 拖曳：按住她拖到窗沿，出現導引線時放手就會坐下。\n"
            L"• 立即收起與結束是分開的操作。\n"
            L"• 若角色收起或穿透後找不到，再執行一次程式即可叫出恢復選單。\n",
            L"桌寵 · 操作說明", MB_OK | MB_ICONINFORMATION);
        break;
    case CMD_HIDE_10: pet.hideFor(10); break;
    case CMD_HIDE_30: pet.hideFor(30); break;
    case CMD_HIDE_60: pet.hideFor(60); break;
    case CMD_PASS_10: pet.temporaryUntil = pet.host->unixNow() + 600; pet.host->announcePass(true); break;
    case CMD_STAY_SILL: pet.stayHereOnSill(); break;
    case CMD_RISE: pet.trigger("rise"); break;
    case CMD_OPEN_DIALOGUE: {
        auto path = W(pet.dialogueFilePath());
        if (!pet.prepareDialogueFile() ||
            reinterpret_cast<INT_PTR>(ShellExecuteW(hwnd, L"open", path.c_str(), nullptr, nullptr, SW_SHOWNORMAL)) <= 32)
            MessageBoxW(hwnd, L"無法開啟台詞檔，請檢查檔案與權限", L"對話台詞", MB_OK | MB_ICONWARNING);
        break;
    }
    case CMD_CHECK_DIALOGUE: {
        auto result = pet.inspectDialogue();
        MessageBoxW(hwnd, W(result.second).c_str(), L"檢查台詞", MB_OK | (result.first ? MB_ICONINFORMATION : MB_ICONWARNING));
        break;
    }
    case CMD_RELOAD_DIALOGUE: pet.selectDialogue(false); break;
    case CMD_DEFAULT_DIALOGUE: pet.selectDialogue(true); break;
    case CMD_PACK_BUILTIN: pet.requestPack(pet.builtinListing()); break;
    case CMD_OPEN_PACKS: {
        auto dir = pet.packsRoot();
        std::error_code ec;
        std::filesystem::create_directories(std::filesystem::u8path(dir), ec);
        if (ec || reinterpret_cast<INT_PTR>(ShellExecuteW(hwnd, L"open", W(dir).c_str(), nullptr, nullptr, SW_SHOWNORMAL)) <= 32)
            MessageBoxW(hwnd, L"無法打開角色包資料夾，請檢查路徑與權限。", L"角色", MB_OK | MB_ICONWARNING);
        break;
    }
    case CMD_SETTINGS: showSettings(app, nullptr); break;
    case CMD_APPROACH: pet.toggleApproachCursor(); break;
    case CMD_SEEK_SILL: pet.toggleSeekSill(); break;
    case CMD_PIN: pet.togglePinned(); break;
    case CMD_REPLAY_TIPS: pet.seenDragTip = false; pet.seenIntro = false; pet.introAt = 0; pet.maybeShowIntro(pet.host->uptime()); break;
    case CMD_RESET:
        if (MessageBoxW(hwnd, W(Product::resetConfirmationText()).c_str(), L"重設為預設值？", MB_OKCANCEL | MB_ICONQUESTION) == IDOK)
            pet.resetToDefaults();
        break;
    case CMD_QUIT: PostQuitMessage(0); break;
    default:
        if (cmd >= CMD_PACK_FIRST && cmd <= CMD_PACK_LAST) {
            const size_t index = size_t(cmd - CMD_PACK_FIRST);
            if (index >= choices.size()) break;
            const auto& choice = choices[index];
            if (choice.isPortableExternal) pet.requestExternalPack(choice.listing.path);
            else pet.requestPack(choice.listing);
        }
        break;
    }
}

struct OpenMenu {
    Companion& pet;
    HMENU menu;
    OpenMenu(Companion& pet, HMENU menu) : pet(pet), menu(menu) { pet.menuOpen = true; }
    ~OpenMenu() { pet.menuOpen = false; DestroyMenu(menu); }
};
} // namespace

void showMenu(WinApp& app, HWND hwnd) {
    auto& pet = app.pet;
    if (pet.menuOpen || app.hotkeys.capturing) return;
    pet.interaction.singleTapUntil = 0;
    std::vector<MenuPack> choices;
    int cmd;
    {
        OpenMenu popup(pet, buildMenu(pet, choices));
        POINT p{};
        GetCursorPos(&p);
        SetForegroundWindow(hwnd);
        cmd = TrackPopupMenu(popup.menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, p.x, p.y, 0, hwnd, nullptr);
        PostMessageW(hwnd, WM_NULL, 0, 0);
    }
    if (cmd) dispatchMenuCommand(app, hwnd, cmd, choices);
}

void addTrayIcon(WinApp* app) {
    if (!app || !app->trayWnd) return;
    app->nid.cbSize = sizeof(app->nid);
    app->nid.hWnd = app->trayWnd;
    app->nid.uID = 1;
    app->nid.uFlags = NIF_MESSAGE | NIF_TIP | NIF_ICON;
    app->nid.uCallbackMessage = WM_TRAY;
    app->nid.hIcon = LoadIconW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(1));
    Shell_NotifyIconW(NIM_ADD, &app->nid);
    app->diag.trayAdds++;
    app->diag.lastTray = -1;
    app->diag.lastTip.clear();
}
