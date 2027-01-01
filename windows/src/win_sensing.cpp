#include "win_app.hpp"
#include "win_decide.hpp"
#include <dwmapi.h>
#include <shellscalingapi.h>
#include <map>

double WinHost::uptime() { return mono(); }
double WinHost::unixNow() { return double(time(nullptr)); }
Pt WinHost::cursor() {
    POINT p; GetCursorPos(&p);
    int sh = GetSystemMetrics(SM_CYVIRTUALSCREEN);
    int sy = GetSystemMetrics(SM_YVIRTUALSCREEN);
    return {double(p.x), desktopYUp(sy, sh, p.y)};
}
int WinHost::buttons() { return (GetAsyncKeyState(VK_LBUTTON) & 0x8000) ? 1 : 0; }

static BOOL CALLBACK monitorEnum(HMONITOR mon, HDC, LPRECT, LPARAM lp) {
    auto* out = reinterpret_cast<std::vector<ScreenInfo>*>(lp);
    MONITORINFOEXW mi{}; mi.cbSize = sizeof mi;
    GetMonitorInfoW(mon, &mi);
    int virtH = GetSystemMetrics(SM_CYVIRTUALSCREEN);
    int virtY = GetSystemMetrics(SM_YVIRTUALSCREEN);
    ScreenInfo s;
    s.key = U(mi.szDevice);
    s.name = s.key;
    auto conv = [&](RECT r) {
        return Rect{double(r.left), desktopYUp(virtY, virtH, r.bottom), double(r.right - r.left), double(r.bottom - r.top)};
    };
    s.frame = conv(mi.rcMonitor);
    s.visible = conv(mi.rcWork);
    UINT dpiX = 96, dpiY = 96;
    if (GetDpiForMonitor(mon, MDT_EFFECTIVE_DPI, &dpiX, &dpiY) != S_OK || dpiX < 48) dpiX = 96;
    s.scale = double(dpiX) / 96.0;
    out->push_back(s);
    return TRUE;
}

std::vector<ScreenInfo> WinHost::screens() {
    std::vector<ScreenInfo> out;
    EnumDisplayMonitors(nullptr, nullptr, monitorEnum, reinterpret_cast<LPARAM>(&out));
    if (out.empty()) out.push_back(ScreenInfo{"0", "螢幕", {0, 0, 1920, 1080}, {0, 40, 1920, 1040}, 1});
    return out;
}

static bool windowFrame(HWND hwnd, RECT& r, WinDiagnostics& diag) {
    RECT ext{};
    HRESULT hr = DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, &ext, sizeof(ext));
    if (SUCCEEDED(hr) && frameUsable(ext.right - ext.left, ext.bottom - ext.top)) {
        r = ext;
        diag.frameExtended++;
        return true;
    }
    if (!GetWindowRect(hwnd, &r)) return false;
    if (!frameUsable(r.right - r.left, r.bottom - r.top)) return false;
    diag.frameRect++;
    return true;
}

struct EnumWinContext {
    WinApp& app;
    int virtY = GetSystemMetrics(SM_YVIRTUALSCREEN);
    int virtH = GetSystemMetrics(SM_CYVIRTUALSCREEN);
    DWORD selfPid = GetCurrentProcessId();
    std::vector<ActivityWindow> windows{};
    std::map<DWORD, std::string> pidPaths{};
};

static BOOL CALLBACK enumWins(HWND hwnd, LPARAM lp) {
    auto& ctx = *reinterpret_cast<EnumWinContext*>(lp);
    if (!IsWindowVisible(hwnd) || hwnd == ctx.app.panel || hwnd == ctx.app.hover || hwnd == ctx.app.hint) return TRUE;
    // A desktop host can span all monitors and share Explorer's PID.
    // Exclude only its HWND class, not other foreground Explorer windows.
    wchar_t cls[128]{};
    if (GetClassNameW(hwnd, cls, 128) && desktopBackgroundClass(cls)) return TRUE;
    RECT r{};
    if (!windowFrame(hwnd, r, ctx.app.diag)) return TRUE;
    DWORD pid = 0; GetWindowThreadProcessId(hwnd, &pid);
    if (pid == ctx.selfPid && hwnd != ctx.app.settings) return TRUE;
    ActivityWindow w;
    w.pid = int(pid);
    w.id = reinterpret_cast<unsigned long long>(hwnd);
    w.bounds = {double(r.left), desktopYUp(ctx.virtY, ctx.virtH, r.bottom), double(r.right - r.left), double(r.bottom - r.top)};
    w.onScreen = true;
    w.layer = (GetWindowLongW(hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST) ? 3 : 0;
    w.opaque = w.layer == 0;
    wchar_t title[512]; GetWindowTextW(hwnd, title, 512);
    std::string windowTitle = U(title);
    std::string path;
    auto known = ctx.pidPaths.find(pid);
    if (known != ctx.pidPaths.end()) path = known->second;
    else {
        HANDLE proc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
        if (proc) {
            wchar_t buf[MAX_PATH]; DWORD n = MAX_PATH;
            if (QueryFullProcessImageNameW(proc, 0, buf, &n)) path = U(buf);
            CloseHandle(proc);
        }
        ctx.pidPaths[pid] = path;
    }
    w.game = looksLikeGame(path, windowTitle);
    ctx.windows.push_back(w);
    return TRUE;
}

std::vector<ActivityWindow> WinHost::windows() {
    syncSettingsLevel();
    double now = uptime();
    if (app->winsAt >= 0 && now - app->winsAt < 0.25) return app->cachedWins;
    EnumWinContext ctx{*app};
    EnumWindows(enumWins, reinterpret_cast<LPARAM>(&ctx));
    app->cachedWins = std::move(ctx.windows);
    app->winsAt = now;
    return app->cachedWins;
}
std::optional<int> WinHost::frontPid() {
    HWND f = GetForegroundWindow();
    if (!f) return std::nullopt;
    DWORD pid = 0; GetWindowThreadProcessId(f, &pid);
    return int(pid);
}
bool WinHost::frontIsSystem() {
    HWND f = GetForegroundWindow();
    if (!f) return true;
    wchar_t cls[128]{}; GetClassNameW(f, cls, 128);
    std::wstring c(cls);
    return c == L"Shell_TrayWnd" || desktopBackgroundClass(c) || c == L"DV2ControlHost";
}
bool WinHost::classifyGame(const ActivityWindow& w) { return w.game; }
bool WinHost::onBattery() {
    SYSTEM_POWER_STATUS st{};
    if (!GetSystemPowerStatus(&st)) return false;
    return st.ACLineStatus == 0;
}

int runKeyPresent() {
    HKEY key = nullptr;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Run",
                      0, KEY_READ, &key) != ERROR_SUCCESS) return 0;
    int found = 0;
    for (DWORD i = 0; ; i++) {
        wchar_t name[256];
        DWORD n = 256, type = 0, cb = 0;
        if (RegEnumValueW(key, i, name, &n, nullptr, &type, nullptr, &cb) != ERROR_SUCCESS) break;
        for (DWORD k = 0; k < n; k++) {
            if (name[k] >= L'A' && name[k] <= L'Z') name[k] = wchar_t(name[k] - L'A' + L'a');
        }
        if (wcsstr(name, L"dereqina")) found = 1;
    }
    RegCloseKey(key);
    return found;
}
