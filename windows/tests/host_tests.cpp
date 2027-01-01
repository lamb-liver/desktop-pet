#include "../src/win_decide.hpp"
#include "../src/win_launch.hpp"
#include "../src/win_menu_packs.hpp"
#include "../src/win_http.hpp"
#include "../../shared/shield.hpp"
#include "../../shared/product.hpp"
#include "../../shared/safety.hpp"

static bool desktopAndHoverTests() {
    using GameShield::Destination;
    const std::vector<Rect> screens{{0,0,1920,1080}, {1920,0,1920,1080}};
    auto route = [&](const wchar_t* cls, int width, bool game) {
        std::vector<ActivityWindow> windows;
        if (!desktopBackgroundClass(cls))
            windows.push_back({42, {0,0,double(width),1080}, true, game, 1, true, 0});
        return GameShield::destination(42, game, windows, screens, {true,true}, 0);
    };
    if (!(route(L"Progman",3840,false) == Destination::normal()) ||
        !(route(L"WorkerW",3840,false) == Destination::normal()) ||
        !(route(L"CabinetWClass",1920,false) == Destination::rest(1)) ||
        !(route(L"GameWindow",3840,true) == Destination::hidden())) return false;

    Product::HoverMachine bar;
    auto hover = [&](double now, bool nearPet, bool onBar, bool passing) {
        auto overlay = Safety::resolveOverlay(passing,false,false,false,true,true,false,false);
        return Product::updateHover(bar, {now,overlay.showHoverBar,nearPet,onBar,false}) &&
               !overlay.hoverIgnoresMouse;
    };
    if (hover(0,true,false,false) || !hover(0.9,true,false,false) ||
        !hover(1.0,false,true,false) || !keepHoverPosition(true,true,false)) return false;
    Product::hoverPress(bar,0);
    if (!keepHoverPosition(true,false,true) || !hover(1.1,false,true,false) ||
        Product::hoverRelease(bar,0,true) != 0) return false;
    return !keepHoverPosition(true,false,false) && !hover(1.2,false,true,true);
}

static bool launchTests() {
    const wchar_t* argv[]{L"pet", L"--version", L"--check-masks", L"--pack", L"D:\\my pack",
                          L"--extras", L"custom", L"--quit-after", L"2.5"};
    auto opt = parseArgs(std::size(argv), argv);
    auto absent = [](const std::wstring&) { return false; };
    resolvePackPaths(opt, L"C:", absent);
    if (!opt.showVersion || !opt.selfTest || !opt.isProbe() || opt.quitAfter != 2.5 ||
        opt.packW != L"D:\\my pack" || opt.extrasW != L"custom") return false;
    const wchar_t* hint[]{L"pet", L"--hint-check", L"--extras"};
    opt = parseArgs(std::size(hint), hint);
    resolvePackPaths(opt, L"C:", [](const auto& path) { return path == L"C:\\Resources\\pack"; });
    if (!opt.isProbe() || opt.packW != L"C:\\Resources\\pack" || opt.extrasW != L"C:\\Resources\\Extras") return false;
    opt = {};
    opt.packW = L"user\\pack";
    resolvePackPaths(opt, L"C:", absent);
    if (opt.isProbe() || !opt.extrasW.empty()) return false;
    resolvePackPaths(opt, L"C:", [](const auto&) { return true; });
    return opt.extrasW == L"user\\pack\\Extras";
}

static bool statusAndPackTests() {
    Companion pet;
    pet.shielded = true;
    pet.originalScreenMissing = true;
    pet.lockClickThrough = true;
    pet.temporaryUntil = 500;
    auto state = buildWinStatus(pet, 100);
    if (!state.hiddenByAvoidance || !state.onMainAfterFallback || !state.pass.preferenceManual ||
        !state.pass.timed || state.screenName != "主螢幕") return false;
    pet.snoozeUntil = 161;
    state = buildWinStatus(pet, 100);
    if (state.hiddenByAvoidance || !state.hiddenManual || state.hideMinutesLeft != 2) return false;
    auto packs = mergeMenuPacks({{"One","A","installed",false,"",""}},
        {{"one","B","portable",false,"",""}, {"two","C","other",false,"",""},
         {"three","D","invalid",false,"","invalid"}, {"four","E","pack",false,"",""}}, "pack");
    return packs.size() == 2 && !packs.front().isPortableExternal && packs.front().listing.path == "installed" &&
           packs.back().isPortableExternal && packs.back().listing.id == "two";
}

static bool noteRequestTests() {
    const auto request = buildHoYoNoteRequest("123", "prod_gf_jp", "456", "fixture");
    return request && request->host == "sg-act-public-api.hoyolab.com" &&
        request->path == "/event/game_record_zzz/api/zzz/note?server=prod_gf_jp&role_id=123" &&
        request->headers.find("Cookie: ltuid_v2=456; ltoken_v2=fixture\r\n") == 0 &&
        !buildHoYoNoteRequest("1&other", "prod_gf_jp", "456", "fixture") &&
        !buildHoYoNoteRequest("123", "prod_gf_jp#", "456", "fixture") &&
        !buildHoYoNoteRequest("123", "prod_gf_jp", "45\r\n6", "fixture") &&
        !buildHoYoNoteRequest("123", "prod_gf_jp", "456", "a\nb") &&
        !buildHoYoNoteRequest("123", "prod_gf_jp", "456", "a;b");
}

static bool winDecideTests() {
    if (!launchTests() || !statusAndPackTests() || !noteRequestTests()) return false;
    if (!looksLikeGame("C:\\SteamApps\\COMMON\\game.exe", "") || !looksLikeGame("steamapps/common/x", "") ||
        !looksLikeGame("", "ZENLESS") || looksLikeGame("editor.exe", "document")) return false;
    if (!desktopAndHoverTests()) return false;
    if (presentKind(true, true, true, true) != PresentKind::Skip) return false;
    if (presentKind(true, true, false, true) != PresentKind::Move) return false;
    if (presentKind(true, false, false, true) != PresentKind::Full) return false;
    if (presentKind(false, true, true, true) != PresentKind::Full) return false;
    if (presentKind(true, true, false, false) != PresentKind::Full) return false;
    if (hintWidthPx(0, 12) != 180 || hintWidthPx(200, 30) != 248 || hintWidthPx(800, 12) != 640) return false;
    if (hintDurationSec(2) != 2 || hintDurationSec(0) != 6 || hintDurationSec(0.2) != 6) return false;
    if (hintDurationSec(0.21) != 0.21) return false;
    if (desktopYUp(0, 1080, 100) != 980 || desktopYDown(0, 1080, 980) != 100) return false;
    if (desktopYUp(-200, 1080, 10) != 870) return false;
    if (!frameUsable(12, 12) || frameUsable(11, 40) || frameUsable(40, 11)) return false;
    if (!trayUnchanged(2, 2, true) || trayUnchanged(2, 3, true) || trayUnchanged(2, 2, false)) return false;
    return true;
}

#define DEREQINA_HOST_TEST_HOOK winDecideTests
#include "../../linux/tests/host_tests.cpp"
