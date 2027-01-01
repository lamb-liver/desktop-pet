#pragma once
#include "../../shared/companion.hpp"
#include <cmath>
#include <string_view>

inline bool desktopBackgroundClass(std::wstring_view name) {
    return name == L"Progman" || name == L"WorkerW";
}

inline bool keepHoverPosition(bool visible, bool onBar, bool captured) {
    return visible && (onBar || captured);
}

// Windows 呈現與桌面座標的純判斷。數值與 0.7.5 的內聯條件相同。
enum class PresentKind { Full = 0, Move = 1, Skip = 2 };

inline PresentKind presentKind(bool samePixels, bool placed, bool samePosition, bool sameSize) {
    if (samePixels && placed && samePosition) return PresentKind::Skip;
    if (samePixels && placed && sameSize) return PresentKind::Move;
    return PresentKind::Full;
}

inline int hintWidthPx(int textWidth, int leftPad) {
    int width = textWidth + leftPad + 18;
    if (width < 180) width = 180;
    if (width > 640) width = 640;
    return width;
}

inline double hintDurationSec(double seconds) {
    return seconds > 0.2 ? seconds : 6;
}

inline double desktopYUp(int originY, int span, int yDown) {
    return double(originY + span - yDown);
}

inline int desktopYDown(int originY, int span, double yUp) {
    return int(std::lround(double(originY + span) - yUp));
}

inline bool frameUsable(int width, int height) {
    return width >= 12 && height >= 12;
}

inline bool trayUnchanged(int lastIndicator, int indicator, bool tipEqual) {
    return lastIndicator == indicator && tipEqual;
}

inline Product::StatusInput buildWinStatus(const Companion& pet, double now) {
    Product::StatusInput in;
    in.modeTitle = pet.mode == CompanionMode::Stay ? "原地陪伴" : pet.mode == CompanionMode::Quiet ? "安靜陪伴" : "自由活動";
    in.screenName = pet.screen.name.empty() ? "主螢幕" : pet.screen.name;
    in.hiddenManual = pet.snoozeUntil.has_value();
    if (pet.snoozeUntil) {
        double left = *pet.snoozeUntil - now;
        if (left < 86400 * 30) in.hideMinutesLeft = std::max(1, int(std::ceil(left / 60.0)));
    }
    in.hiddenByAvoidance = ((pet.shielded && *pet.shielded) || pet.refuge.has_value()) && !pet.snoozeUntil;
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

inline Product::StatusInput buildWinStatus(const Companion& pet) {
    return buildWinStatus(pet, pet.snoozeUntil && pet.host ? pet.host->unixNow() : 0);
}

inline bool looksLikeGame(const std::string& path, const std::string& title) {
    std::string p = path, t = title;
    for (auto& c : p) if (c >= 'A' && c <= 'Z') c = char(c - 'A' + 'a');
    for (auto& c : t) if (c >= 'A' && c <= 'Z') c = char(c - 'A' + 'a');
    return p.find("steamapps\\common") != std::string::npos || p.find("steamapps/common") != std::string::npos ||
           p.find("zenlesszonezero") != std::string::npos || p.find("league of legends") != std::string::npos ||
           t.find("絕區零") != std::string::npos || t.find("zenless") != std::string::npos;
}
