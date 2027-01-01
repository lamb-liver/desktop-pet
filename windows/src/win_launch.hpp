#pragma once
#include <cwchar>
#include <string>
#include <string_view>

struct LaunchOptions {
    bool selfTest = false, showVersion = false, hintCheck = false;
    double quitAfter = 0;
    std::wstring packW, extrasW;
    bool isProbe() const { return quitAfter > 0 || hintCheck; }
};

inline LaunchOptions parseArgs(int argc, const wchar_t* const* argv) {
    LaunchOptions opt;
    for (int i = 1; i < argc; ++i) {
        std::wstring_view arg = argv[i];
        if (arg == L"--self-test" || arg == L"--check-masks") opt.selfTest = true;
        else if (arg == L"--version") opt.showVersion = true;
        else if (arg == L"--pack" && i + 1 < argc) opt.packW = argv[++i];
        else if (arg == L"--extras" && i + 1 < argc) opt.extrasW = argv[++i];
        else if (arg == L"--quit-after" && i + 1 < argc) opt.quitAfter = std::wcstod(argv[++i], nullptr);
        else if (arg == L"--hint-check") opt.hintCheck = true;
    }
    return opt;
}

template<class Exists>
void resolvePackPaths(LaunchOptions& opt, const std::wstring& dir, Exists exists) {
    const bool bundled = opt.packW.empty() && opt.extrasW.empty();
    if (opt.packW.empty()) {
        if (exists(dir + L"\\pack")) opt.packW = dir + L"\\pack";
        else if (exists(dir + L"\\Resources\\pack")) opt.packW = dir + L"\\Resources\\pack";
        else opt.packW = dir + L"\\..\\macos\\pack";
    }
    if (!opt.extrasW.empty()) return;
    if (exists(opt.packW + L"\\Extras")) {
        opt.extrasW = opt.packW + L"\\Extras";
        return;
    }
    // Handle Windows separators even in the non-Windows host tests.
    const auto start = opt.packW.find_last_of(L"\\/:") + 1;
    if (opt.packW.substr(start) == L"pack") {
        auto sibling = opt.packW.substr(0, start) + L"Extras";
        if (bundled || exists(sibling)) opt.extrasW = sibling;
    }
}
