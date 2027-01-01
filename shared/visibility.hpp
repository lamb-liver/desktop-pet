#pragma once
#include <string>

namespace Product {

struct PassSources {
    bool preferenceManual = false;
    bool timed = false;
    bool rule = false;
};

inline bool effectivePass(const PassSources& s) {
    return s.preferenceManual || s.timed || s.rule;
}

inline PassSources clearManualPass(PassSources s) {
    s.preferenceManual = false;
    return s;
}

inline PassSources clearTimedPass(PassSources s) {
    s.timed = false;
    return s;
}

inline std::string passAnnotation(const PassSources& s) {
    if (s.rule && s.timed) return "計時穿透尚未結束，且此 App 仍要求穿透";
    if (s.rule) return "此 App 仍要求穿透";
    if (s.timed && !s.preferenceManual) return "計時穿透尚未結束";
    return "";
}

struct LifeSources {
    bool preference = true, batteryPause = false, quietPause = false;
    bool systemLowPower = false, reducedMotion = false, interactive = true, responses = true;
    PassSources pass{};
};

inline constexpr struct LifeBlocker {
    bool (*active)(const LifeSources&);
    const char* label;
} lifeBlockers[] = {
    {[](const LifeSources& s) { return !s.interactive; }, "收起或避讓中"},
    {[](const LifeSources& s) { return s.quietPause; }, "安靜陪伴"},
    {[](const LifeSources& s) { return s.pass.preferenceManual; }, "手動穿透"},
    {[](const LifeSources& s) { return s.pass.timed; }, "計時穿透"},
    {[](const LifeSources& s) { return s.pass.rule; }, "App 規則穿透"},
    {[](const LifeSources& s) { return s.systemLowPower; }, "系統低耗電模式"},
    {[](const LifeSources& s) { return s.batteryPause; }, "使用電池"},
    {[](const LifeSources& s) { return s.reducedMotion; }, "減少動態效果"},
    {[](const LifeSources& s) { return !s.responses; }, "互動反應已關閉"},
};

inline bool effectiveLife(const LifeSources& s) {
    if (!s.preference) return false;
    for (const auto& reason : lifeBlockers) if (reason.active(s)) return false;
    return true;
}

inline std::string lifeAnnotation(const LifeSources& s) {
    if (!s.preference) return "";
    std::string reasons;
    for (const auto& reason : lifeBlockers) {
        if (!reason.active(s)) continue;
        if (!reasons.empty()) reasons += "、";
        reasons += reason.label;
    }
    return reasons.empty() ? "" : reasons + "，暫停自主動作";
}

} // namespace Product
