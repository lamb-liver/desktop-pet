#pragma once
#include "settings.hpp"
#include "visibility.hpp"
#include "geom.hpp"
#include "version.hpp"
#include <algorithm>
#include <cmath>
#include <string>
#include <vector>

namespace Product {

inline constexpr double kHoverDelay = 0.80;
inline constexpr double kDismissHysteresis = 0.22;
inline constexpr int kHoverButtonCount = 3;
inline constexpr int kHoverButtonWidth = 34;
inline constexpr int kHoverBarWidth = kHoverButtonWidth * kHoverButtonCount + 8;
inline constexpr int kHoverBarHeight = 32;

inline std::string bundledVersionLabel() {
    return DEREQINA_VERSION_LABEL;
}

struct StatusInput {
    std::string modeTitle = "原地陪伴";
    std::string screenName = "主螢幕";
    std::string appName;
    std::string queuedAction;
    int hideMinutesLeft = 0;
    bool hiddenManual = false;
    bool hiddenByApp = false;
    bool hiddenByAvoidance = false;
    PassSources pass{};
    int passMinutesLeft = 0;
    bool quiet = false, powerPaused = false;
    bool originalScreenMissing = false;
    bool onMainAfterFallback = false;
    bool perched = false;
    bool stayOnSill = false;
};

inline std::string clipScreenName(const std::string& name, size_t maxChars = 18) {
    if (!maxChars) return {};
    size_t pos = 0, last = 0, count = 0;
    while (pos < name.size() && count < maxChars) {
        last = pos;
        const auto lead = static_cast<unsigned char>(name[pos++]);
        size_t more = (lead & 0xe0) == 0xc0 ? 1 : (lead & 0xf0) == 0xe0 ? 2 : (lead & 0xf8) == 0xf0 ? 3 : 0;
        while (more && pos < name.size() && (static_cast<unsigned char>(name[pos]) & 0xc0) == 0x80) {
            ++pos; --more;
        }
        ++count;
    }
    return pos == name.size() ? name : name.substr(0, last) + "…";
}

inline std::string statusSummary(const StatusInput& in) {
    if (in.hiddenManual) {
        if (in.hideMinutesLeft > 0) return "已收起 · " + std::to_string(in.hideMinutesLeft) + " 分鐘後顯示";
        return "已收起";
    }
    if (in.hiddenByApp) return "因 " + (in.appName.empty() ? std::string("App") : clipScreenName(in.appName)) + " 暫停顯示";
    if (in.hiddenByAvoidance) return "遊戲或全螢幕避讓中";
    if (in.pass.rule) return "滑鼠穿透中 · 依 App 規則";
    if (in.pass.preferenceManual) return "滑鼠穿透中 · 手動開啟";
    if (in.pass.timed) return in.passMinutesLeft > 0 ?
        "滑鼠穿透中 · 剩餘 " + std::to_string(in.passMinutesLeft) + " 分鐘" : "滑鼠穿透中";
    if (in.onMainAfterFallback || in.originalScreenMissing) return "目前位於主螢幕 · 原位置已保留";
    if (in.powerPaused) return "省電中 · 暫停自主活動";
    if (in.quiet) return "安靜陪伴中";
    if (!in.queuedAction.empty()) return in.queuedAction;
    if (in.stayOnSill && in.perched) return "留在這個窗沿 · " + clipScreenName(in.screenName);
    return in.modeTitle + " · " + clipScreenName(in.screenName);
}

enum class MenuCommand { Show, Hide, EditRule, Rules, RestoreInteraction, CancelQueued, Place };

inline const char* title(MenuCommand cmd) {
    switch (cmd) {
    case MenuCommand::Show: return "顯示角色";
    case MenuCommand::Hide: return "立即收起";
    case MenuCommand::EditRule: return "編輯此規則…";
    case MenuCommand::Rules: return "查看生效規則…";
    case MenuCommand::RestoreInteraction: return "恢復互動";
    case MenuCommand::CancelQueued: return "取消下一個動作";
    case MenuCommand::Place: return "移到此螢幕";
    }
    return "";
}

struct MenuControls {
    MenuCommand visibility;
    std::vector<MenuCommand> shortcuts;
    explicit MenuControls(const StatusInput& in) : visibility(in.hiddenManual ? MenuCommand::Show : MenuCommand::Hide) {
        if (!in.hiddenManual) {
            if (in.hiddenByApp) shortcuts.push_back(MenuCommand::EditRule);
            else if (in.hiddenByAvoidance || in.pass.rule) shortcuts.push_back(MenuCommand::Rules);
            else if (in.pass.preferenceManual || in.pass.timed) shortcuts.push_back(MenuCommand::RestoreInteraction);
            else if (in.queuedAction.empty() && (in.originalScreenMissing || in.onMainAfterFallback))
                shortcuts.push_back(MenuCommand::Place);
        }
        if (!in.queuedAction.empty()) shortcuts.push_back(MenuCommand::CancelQueued);
    }
    MenuCommand primary() const {
        return visibility == MenuCommand::Show || shortcuts.empty() ? visibility : shortcuts.front();
    }
};

inline std::string recoveryAction(const StatusInput& in) {
    return title(MenuControls(in).primary());
}

inline std::string hideShowTitle(bool hiddenManual) {
    return title(hiddenManual ? MenuCommand::Show : MenuCommand::Hide);
}

// 頂層選單永遠保留「立即收起／顯示角色」；其他恢復動作另列，且不重複。
inline std::vector<std::string> topLevelControlTitles(const StatusInput& in) {
    std::string recovery = recoveryAction(in);
    std::string hide = hideShowTitle(in.hiddenManual);
    std::vector<std::string> out;
    if (!recovery.empty() && recovery != hide) out.push_back(recovery);
    out.push_back(hide);
    return out;
}

inline std::string missingScreenMessage() {
    return "原螢幕未連接，移至主螢幕";
}

enum class HoverPhase { Idle, Waiting, Visible, Dismissing };

struct HoverMachine {
    HoverPhase phase = HoverPhase::Idle;
    double waitUntil = 0;
    double hideAt = 0;
    int pressed = -1;
};

struct HoverSample {
    double now = 0;
    bool allowed = false;
    bool nearCharacter = false;
    bool onBar = false;
    bool towardBar = false;
};

inline bool hoverVisible(const HoverMachine& m) {
    return m.phase == HoverPhase::Visible || m.phase == HoverPhase::Dismissing;
}

inline bool updateHover(HoverMachine& m, const HoverSample& s) {
    if (!s.allowed) {
        m = {};
        return false;
    }
    const bool engaged = s.nearCharacter || s.onBar || (hoverVisible(m) && s.towardBar);
    if (engaged) {
        m.hideAt = 0;
        if (m.phase == HoverPhase::Visible || m.phase == HoverPhase::Dismissing) {
            m.phase = HoverPhase::Visible;
            return true;
        }
        if (m.phase == HoverPhase::Idle) {
            m.phase = HoverPhase::Waiting;
            m.waitUntil = s.now + kHoverDelay;
            return false;
        }
        if (m.phase == HoverPhase::Waiting) {
            if (s.now >= m.waitUntil) {
                m.phase = HoverPhase::Visible;
                return true;
            }
            return false;
        }
    }
    if (m.phase == HoverPhase::Waiting) {
        m.phase = HoverPhase::Idle;
        m.waitUntil = 0;
        return false;
    }
    if (m.phase == HoverPhase::Visible) {
        m.phase = HoverPhase::Dismissing;
        m.hideAt = s.now + kDismissHysteresis;
        return true;
    }
    if (m.phase == HoverPhase::Dismissing) {
        if (s.now >= m.hideAt) {
            m = {};
            return false;
        }
        return true;
    }
    return false;
}

inline int hoverButtonAt(double x, double y) {
    if (x < 4 || x >= kHoverBarWidth-4 || y < 0 || y >= kHoverBarHeight) return -1;
    return int((x-4) / kHoverButtonWidth);
}
inline void hoverPress(HoverMachine& m, int index) {
    m.pressed = index >= 0 && index < kHoverButtonCount ? index : -1;
}

inline int hoverRelease(HoverMachine& m, int index, bool inside) {
    int pressed = m.pressed;
    m.pressed = -1;
    if (!inside || pressed < 0 || pressed != index) return -1;
    return pressed;
}

// A segment between the character and any toolbar button, padded by 8 points.
inline bool isInToolbarCorridor(Pt cursor, Rect character, Rect bar) {
    double lower = 0, upper = 1;
    auto insideEdge = [&](double start, double end, double point) {
        const double distance = point + 8 - start;
        const double delta = end - start;
        if (delta == 0) return distance >= 0;
        if (delta > 0) upper = std::min(upper, distance / delta);
        else lower = std::max(lower, distance / delta);
        return lower <= upper;
    };
    return insideEdge(character.minX(), bar.minX(), cursor.x) &&
           insideEdge(-character.maxX(), -bar.maxX(), -cursor.x) &&
           insideEdge(character.minY(), bar.minY(), cursor.y) &&
           insideEdge(-character.maxY(), -bar.maxY(), -cursor.y);
}

struct IntroGate {
    bool seen = false;
    bool characterVisible = false;
    bool hiddenByAvoidance = false;
    bool hiddenByRule = false;
    bool asleep = false;
};

inline bool canConsumeIntro(const IntroGate& g) {
    return !g.seen && g.characterVisible && !g.hiddenByAvoidance && !g.hiddenByRule && !g.asleep;
}

inline std::string introHintText(bool menuBar) {
    return menuBar
        ? "選單在螢幕頂端狀態列 · 拖曳可放上窗沿 · 可從選單立即收起"
        : "摸摸頭 · 拖到窗沿坐下 · 右鍵換角色 · 重開恢復控制";
}

enum class LoginKind { Enabled, Disabled, RequiresApproval, Failed };

inline std::string loginStatusLabel(LoginKind kind, const std::string& detail = "") {
    switch (kind) {
    case LoginKind::Enabled: return "已啟用";
    case LoginKind::Disabled: return "未啟用";
    case LoginKind::RequiresApproval: return "待系統批准";
    case LoginKind::Failed: return detail.empty() ? "失敗" : ("失敗 · " + detail);
    }
    return "未啟用";
}

inline std::vector<std::string> resetItemList() {
    return {
        "陪伴模式",
        "永遠置頂",
        "持續滑鼠穿透",
        "跟隨所有桌面",
        "各螢幕尺寸與底部位置",
        "靠近游標",
        "自己找窗沿",
        "自主動作、觸摸與注視",
        "浮動工具列",
        "快捷鍵",
        "App 避讓規則",
        "提醒與電量連動"
    };
}

inline std::string resetConfirmationText() {
    std::string out = "將重設以下設定：";
    auto items = resetItemList();
    for (size_t i = 0; i < items.size(); i++) {
        out += (i ? "、" : "") + items[i];
    }
    out += "。此動作無法復原。";
    return out;
}

struct PersistSnapshot {
    std::string companionMode = "free";
    bool pinned = true;
    bool lockClickThrough = false;
    bool followAllSpaces = true;
    bool approachCursor = true;
    bool seekSill = true;
    bool lifeEnabled = true;
    bool strokesEnabled = true;
    bool responsive = true;
    bool hoverChrome = true;
    bool reduceMotion = false;
    int widthPt = 144;
    std::string lastScreenKey;
    double lastFraction = 0.82;
};

inline void writeSnapshot(Settings& prefs, const PersistSnapshot& s) {
    prefs.setStr("companionMode", s.companionMode);
    prefs.setFlag("pet.pinned", s.pinned);
    prefs.setFlag("lockClickThrough", s.lockClickThrough);
    prefs.setFlag("followAllSpaces", s.followAllSpaces);
    prefs.setFlag("pet.approachCursor", s.approachCursor);
    prefs.setFlag("pet.seekSill", s.seekSill);
    prefs.setFlag("lifeEnabled", s.lifeEnabled);
    prefs.setFlag("strokesEnabled", s.strokesEnabled);
    prefs.setFlag("pet.responses", s.responsive);
    prefs.setFlag("pet.hoverChrome", s.hoverChrome);
    prefs.setFlag("pet.reduceMotion", s.reduceMotion);
    prefs.setInt("petWidthFallback.v1", s.widthPt);
    prefs.setStr("pet.lastScreenKey", s.lastScreenKey);
    prefs.setNum("pet.lastFraction", s.lastFraction);
    prefs.save();
}

inline PersistSnapshot readSnapshot(const Settings& prefs) {
    PersistSnapshot s;
    auto mode = prefs.str("companionMode", "free");
    s.companionMode = (mode == "stay" || mode == "quiet") ? mode : "free";
    s.pinned = prefs.flag("pet.pinned", true);
    s.lockClickThrough = prefs.flag("lockClickThrough", false);
    s.followAllSpaces = prefs.flag("followAllSpaces", true);
    bool legacyExplore = prefs.flag("pet.explore", true);
    s.approachCursor = prefs.root.get("pet.approachCursor") ? prefs.flag("pet.approachCursor", true) : legacyExplore;
    s.seekSill = prefs.root.get("pet.seekSill") ? prefs.flag("pet.seekSill", true) : legacyExplore;
    s.lifeEnabled = prefs.flag("lifeEnabled", true);
    s.strokesEnabled = prefs.flag("strokesEnabled", true);
    s.responsive = prefs.flag("pet.responses", true);
    s.hoverChrome = prefs.flag("pet.hoverChrome", true);
    s.reduceMotion = prefs.flag("pet.reduceMotion", false);
    s.widthPt = prefs.integer("petWidthFallback.v1", 144);
    if (s.widthPt < 108 || s.widthPt > 216) s.widthPt = 144;
    s.lastScreenKey = prefs.str("pet.lastScreenKey");
    s.lastFraction = prefs.num("pet.lastFraction", 0.82);
    if (!std::isfinite(s.lastFraction)) s.lastFraction = 0.82;
    s.lastFraction = std::min(1.0, std::max(0.0, s.lastFraction));
    return s;
}

}  // namespace Product
