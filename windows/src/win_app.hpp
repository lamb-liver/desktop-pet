#pragma once
#include "win_surface.hpp"
#include "note_requests.hpp"
#include "../../shared/companion.hpp"
#include "../../shared/panel_frame.hpp"
#include <shellapi.h>

struct LaunchOptions;
struct WinApp;
struct WinHost : Host {
    WinApp* app = nullptr;
    bool batchWalk=false, walkDirty=false;
    std::optional<Rect> walkPlacement;
    void animationTick();
    void syncSettingsLevel();
    double uptime() override;
    double unixNow() override;
    Pt cursor() override;
    int buttons() override;
    std::vector<ScreenInfo> screens() override;
    std::vector<ActivityWindow> windows() override;
    std::optional<int> frontPid() override;
    bool frontIsSystem() override;
    bool classifyGame(const ActivityWindow& w) override;
    bool onBattery() override;
    void place(Rect frame) override;
    void setVisible(bool visible) override;
    void setPassThrough(bool pass) override;
    void cancelCapture() override;
    void requestRedraw() override;
    void showHint(const std::string& text, const std::string& glyph, double seconds, bool battery, double frac) override;
    Pt doubleClickTolerance() const override {
        return {GetSystemMetrics(SM_CXDOUBLECLK) * .5, GetSystemMetrics(SM_CYDOUBLECLK) * .5};
    }
    double doubleClickInterval() const override { return GetDoubleClickTime() / 1000.0; }
    bool showDialogue(const std::string& text, bool notice, bool battery) override;
    void announcePass(bool passing) override;
    void syncChrome() override;
    std::string configDir() override;
    std::string packsDir() override { return configDir() + "\\packs"; }
    bool secretRead(const std::string& account, std::string& value) override;
    bool secretWrite(const std::string& account, const std::string& value) override;
    bool secretDelete(const std::string& account, std::string& error) override;
    void hideChrome() override;
    void httpGetNote(const std::string& role, const std::string& server, const std::string& uid,
                     const std::string& token, NoteRequests::Done done) override;
    void httpValidateNote(const std::string& role, const std::string& server, const std::string& uid,
                          const std::string& token, NoteRequests::Done done) override;
    void cancelNoteRefresh() override;
    void cancelNoteValidation() override;
    void startNote(NoteLane lane, const std::string& role, const std::string& server, const std::string& uid,
                   const std::string& token, NoteRequests::Done done);
private:
    void syncHoverBar();
    void syncTrayIcon();
};

struct RenderState {
    Canvas canvas;
    std::optional<PanelStamp> panelStamp;
    unsigned long long reusedFrames = 0;
    Surface panelSurf, hoverSurf, hintSurf;
};

struct HotkeyState {
    bool passLive = false, hideLive = false, capturing = false;
    std::string error;
};

struct WinDiagnostics {
    int fullPresents = 0, movePresents = 0, skipPresents = 0;
    int trayAdds = 0, trayModifies = 0, lastTray = -1;
    int hintTextPx = -1, frameExtended = 0, frameRect = 0;
    std::wstring lastTip;
};

struct ProbeStats {
    int resGdi0 = -1, resUser0 = -1, resHandle0 = -1;
    double lastTick = 0;
    std::vector<double> tickMs;
    void snapshotBaseline();
    void recordTick(double now);
    void dumpReport(const WinApp& app) const;
};

struct WinApp {
    WinHost host;
    Companion pet;
    NoteRequestManager notes;
    HWND settings = nullptr;
    HWND panel = nullptr, hover = nullptr, hint = nullptr, trayWnd = nullptr;
    RenderState render;
    HotkeyState hotkeys;
    WinDiagnostics diag;
    ProbeStats probe;
    UINT wmTaskbarCreated = 0;
    bool recoveryOpen = false;
    std::vector<ActivityWindow> cachedWins;
    double winsAt = -1;
    NOTIFYICONDATAW nid{};
    bool animationTimer = false;
    void syncAnimationTimer();
    bool pass = false;
    std::string hintText;
    double hintUntil = 0;
    bool hintCheck = false, talking = false;
    double quitAfter = 0, start = 0;
    HANDLE recoverEvent = nullptr;
    bool init(const LaunchOptions& options);
    int run();
    ~WinApp();
private:
    bool initialized = false;
    void shutdown();
};

inline constexpr UINT_PTR animationId = 1, activityId = 2;
inline constexpr UINT WM_TRAY = WM_APP + 1;
inline constexpr UINT WM_NOTE = WM_APP + 2;
inline constexpr UINT WM_RECOVER = WM_APP + 3;
inline constexpr int HOT_PASS = 1;
inline constexpr int HOT_HIDE = 2;
