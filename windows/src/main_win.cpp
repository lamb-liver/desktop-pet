#include "win_app.hpp"
#include "win_launch.hpp"
#include <objbase.h>
#include <cstdio>
#include <memory>

namespace {
constexpr auto recoveryName = L"Local\\Dereqina3DRecover";

class SingleInstanceGuard {
    HANDLE mutex = nullptr;
    HANDLE recover = nullptr;
    bool existing = false;
public:
    explicit SingleInstanceGuard(bool probe) {
        mutex = CreateMutexW(nullptr, TRUE, probe ? L"Local\\Dereqina3DQuitAfter" : L"Local\\Dereqina3D");
        if (!mutex) return;
        existing = GetLastError() == ERROR_ALREADY_EXISTS;
        if (existing) {
            if (!probe) {
                if (HANDLE event = OpenEventW(EVENT_MODIFY_STATE, FALSE, recoveryName)) {
                    SetEvent(event);
                    CloseHandle(event);
                }
            }
        } else {
            recover = CreateEventW(nullptr, FALSE, FALSE, probe ? L"Local\\Dereqina3DQuitAfterRecover" : recoveryName);
        }
    }
    SingleInstanceGuard(const SingleInstanceGuard&) = delete;
    SingleInstanceGuard& operator=(const SingleInstanceGuard&) = delete;
    ~SingleInstanceGuard() {
        if (recover) { SetEvent(recover); CloseHandle(recover); }
        if (mutex) {
            if (!existing) ReleaseMutex(mutex);
            CloseHandle(mutex);
        }
    }
    bool alreadyRunning() const { return existing; }
    HANDLE recoverEvent() const { return recover; }
};

struct ShellApartment {
    HRESULT result = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    ~ShellApartment() { if (SUCCEEDED(result)) CoUninitialize(); }
};

LaunchOptions launchOptions() {
    int argc = 0;
    std::unique_ptr<LPWSTR, decltype(&LocalFree)> args(
        CommandLineToArgvW(GetCommandLineW(), &argc), LocalFree);
    return args ? parseArgs(argc, args.get()) : LaunchOptions{};
}

int runSelfTest(const LaunchOptions& opt) {
    Companion pet;
    if (!pet.loadPack(U(opt.packW), U(opt.extrasW))) {
        std::fprintf(stderr, "ERROR: %s\n", pet.packError.c_str());
        return 1;
    }
    const auto report = pet.selfTest();
    const bool failed = report.rfind("ERROR:", 0) == 0;
    std::fputs(report.c_str(), failed ? stderr : stdout);
    return failed ? 1 : 0;
}
} // namespace

int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR, int) {
    auto opt = launchOptions();
    if (opt.showVersion) {
        std::printf("DesktopPet %s (Windows)\n", DEREQINA_VERSION);
        return 0;
    }
    resolvePackPaths(opt, exeDir(), dirExists);
    if (opt.selfTest) return runSelfTest(opt);

    SingleInstanceGuard instance(opt.isProbe());
    if (instance.alreadyRunning()) return 0;
    if (!instance.recoverEvent()) return 1;

    ShellApartment apartment;
    WinApp app;
    app.recoverEvent = instance.recoverEvent();
    if (!app.init(opt)) return 1;
    return app.run();
}

int main() { return wWinMain(GetModuleHandleW(nullptr), nullptr, GetCommandLineW(), SW_SHOW); }
