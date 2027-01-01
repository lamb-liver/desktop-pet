#pragma once
#include "physics.hpp"
#include "speech_policy.hpp"
#include <algorithm>
#include <string>
#include <sstream>
#include <vector>
#include <limits>

// Canonical companion rules for Linux/Windows. macOS mirrors the same numbers
// in macos/src/Rules.swift. Platforms only pass coordinates and, later, draw bubbles.
namespace Rules {

inline constexpr int kMorningStart = 6;
inline constexpr int kMorningEnd = 10;
inline constexpr int kSleepyStart = 23;
inline constexpr int kSleepyEnd = 6;
inline constexpr int kEveningStart = 18;
inline constexpr double kLineCooldown = 6.0;
inline constexpr double kRepeatTapWindow = 3.0;
inline constexpr int kRepeatTapCount = 3;
// Held this long, the current grab situation becomes resigned rather than a short lift.
inline constexpr double kHoldResigned = 6.0;
inline constexpr double kHeldPoseDelay = 0.12;

enum class DayPart { Night, Morning, Day, Evening };

inline bool validClock(int hour, int minute) {
    return hour >= 0 && hour <= 23 && minute >= 0 && minute <= 59;
}

inline bool morningHour(int hour) {
    return hour >= kMorningStart && hour <= kMorningEnd;
}

// 06:00–10:59. Minutes only document the inclusive clock; the hour still decides.
inline bool morningHour(int hour, int minute) {
    return validClock(hour, minute) && morningHour(hour);
}

inline bool sleepyHour(int hour) {
    return hour >= kSleepyStart || hour < kSleepyEnd;
}

// 23:00–05:59.
inline bool sleepyHour(int hour, int minute) {
    return validClock(hour, minute) && sleepyHour(hour);
}

inline DayPart dayPart(int hour) {
    if (sleepyHour(hour)) return DayPart::Night;
    if (morningHour(hour)) return DayPart::Morning;
    if (hour >= kEveningStart) return DayPart::Evening;
    return DayPart::Day;
}

inline DayPart dayPart(int hour, int minute) {
    if (!validClock(hour, minute)) return DayPart::Day;
    return dayPart(hour);
}

inline const char* dayPartName(DayPart part) {
    switch (part) {
    case DayPart::Night: return "night";
    case DayPart::Morning: return "morning";
    case DayPart::Evening: return "evening";
    case DayPart::Day: return "day";
    }
    return "day";
}

// First morning meeting of the local calendar day. Same-day relaunch stays quiet.
inline bool morningGreetDue(int hour, int minute, const std::string& today, const std::string& lastGreeted) {
    return morningHour(hour, minute) && !today.empty() && today != lastGreeted;
}

// Reminder occupies the bubble. Return and morning greetings wait.
inline bool reminderHoldsSpeech(bool reminderDue, bool bannerVisible) {
    return reminderDue || bannerVisible;
}

// Night uses the existing drowsy and stretch clips; no new sleep pose.
inline double awayDrowsyAfter(int hour) {
    return sleepyHour(hour) ? 90.0 : 120.0;
}

inline const char* returnClip(int contacts, bool poses, bool nuzzle = true) {
    if (!poses) return "look";
    if (contacts >= 8 && nuzzle) return "nuzzle";
    if (contacts >= 3) return "greeting";
    return "look";
}

inline PetTouch zoneAt(double x, double y, bool seated, const HitZones& zones = {}) {
    return touchZone(x, y, seated, zones);
}

inline const char* zoneName(PetTouch zone) {
    switch (zone) {
    case PetTouch::Head: return "head";
    case PetTouch::Beret: return "beret";
    case PetTouch::Shoulder: return "shoulder";
    case PetTouch::Coat: return "coat";
    case PetTouch::LeftShoe: return "leftShoe";
    case PetTouch::RightShoe: return "rightShoe";
    }
    return "coat";
}

// Count confirmed single taps of the same zone. Double-click and drag reset
// the streak so stretch never races a complaint line.
struct TapRepeat {
    std::string zone;
    int count = 0;
    double last = -std::numeric_limits<double>::infinity();
    void reset() {
        zone.clear();
        count = 0;
        last = -std::numeric_limits<double>::infinity();
    }
    bool note(const std::string& next, double now) {
        if (count > 0 && next == zone && now >= last && now - last <= kRepeatTapWindow) ++count;
        else {
            zone = next;
            count = 1;
        }
        last = now;
        return count == kRepeatTapCount;
    }
};

inline std::vector<std::string> lineGroups(const std::string& event) {
    std::vector<std::string> groups{event};
    if (event == "leftShoe" || event == "rightShoe") groups.push_back("shoe");
    groups.push_back("general");
    return groups;
}

// One grab session picks a single event from the current situation.
// Lift already spoken skips a second line. Perch wins over drop.
struct GrabSpeech {
    double began = -std::numeric_limits<double>::infinity();
    bool active = false;
    bool liftSpoken = false;
    bool triedStruggle = false, triedHold = false;

    void begin(double now) {
        began = now;
        triedStruggle = triedHold = false;
        active = true;
        liftSpoken = false;
    }
    void noteLift(bool spoken) { if (spoken) liftSpoken = true; }
    void end() {
        active = false;
        liftSpoken = false;
        began = -std::numeric_limits<double>::infinity();
    }
    double heldFor(double now) const { return active ? now - began : 0; }
    bool resigned(double now) const { return active && heldFor(now) >= kHoldResigned; }
    bool shortGrab(double now) const { return !resigned(now); }

    std::string holdEvent(double now) const {
        if (!active) return {};
        if (resigned(now)) return "hold";
        if (!liftSpoken && heldFor(now) >= kHeldPoseDelay) return "struggle";
        return {};
    }
    std::string releaseEvent(bool perched, double now) const {
        if (!active) return {};
        if (perched) return "perch";
        (void)now;
        return "drop";
    }

    // Called every update. A quiet roll must not reroll on the next frame.
    std::string takeHeldEvent(double now, bool oncePerPhase) {
        auto event = holdEvent(now);
        if (!oncePerPhase || event.empty()) return event;
        auto& tried = event == "hold" ? triedHold : triedStruggle;
        if (tried) return {};
        tried = true;
        return event;
    }
};

// Wait between lines and do not
// repeat any of the last three lines. pet.contacts.v1 is not consulted.
struct LineMemory {
    std::string last, prev, older;
    double cooldown = 0;
    void tick(double dt) { cooldown = std::max(0.0, cooldown - dt); }
    bool recent(const std::string& line) const {
        return !line.empty() && (line == last || line == prev || line == older);
    }
    bool allows(const std::string& line) const {
        return cooldown <= 0 && !recent(line);
    }
    void remember(const std::string& line) {
        older = prev;
        prev = last;
        last = line;
        cooldown = kLineCooldown;
    }
};

struct Dialogue {
    inline static constexpr char builtIn[] =
#include "../macos/dialogue.inc"
    ;
    std::string custom;
    std::string packDefault;
    SpeechPolicy speech;
    bool useBuiltin = true;
    std::vector<std::string> zoneEvents;
    std::string defaults() const { return useBuiltin && packDefault.empty() ? &builtIn[1] : packDefault; }
    LineMemory memory;
    double lastShown = -std::numeric_limits<double>::infinity();

    struct Row { std::string period, line, raw; };
    mutable std::string indexedText;
    mutable std::map<std::string, std::vector<Row>> byEvent;

    // Callers may replace custom text directly. Cache by contents, not pointer.
    void indexLines(const char* text) const {
        if (indexedText == text) return;
        byEvent.clear();
        indexedText = text;
        std::istringstream input(indexedText);
        for (std::string row; std::getline(input, row); ) {
            auto a = row.find('|');
            if (a == std::string::npos) continue;
            auto b = row.find('|', a + 1);
            if (b == std::string::npos || b + 1 == row.size()) continue;
            byEvent[row.substr(0, a)].push_back({row.substr(a+1, b-a-1), row.substr(b+1), row});
        }
    }

    std::string candidate(const std::string& event, int hour, double now, unsigned pick,
                          unsigned voiceRoll, unsigned tierRoll, bool exact=false) const {
        if (now - lastShown < kLineCooldown) return {};
        if (custom.empty() && !speech.allows(event, voiceRoll)) return {};
        static const char* periods[] = {"night", "morning", "day", "evening"};
        const char* period = periods[static_cast<int>(dayPart(hour))];
        indexLines(!custom.empty() ? custom.c_str() : (!packDefault.empty() ? packDefault.c_str() : (useBuiltin ? builtIn : "")));
        const bool tiers = custom.empty() && !speech.specialRows.empty();
        const bool preferSpecial = tiers && tierRoll < unsigned(speech.specialPercent);
        std::vector<const std::string*> regular, special;
        for (const auto& group : exact ? std::vector<std::string>{event} : lineGroups(event)) {
            auto it = byEvent.find(group);
            if (it == byEvent.end()) continue;
            for (const auto& row : it->second) {
                if ((row.period != "*" && row.period != period) || memory.recent(row.line)) continue;
                if (tiers && speech.specialRows.count(row.raw)) {
                    if (preferSpecial) special.push_back(&row.line);
                } else regular.push_back(&row.line);
            }
            const auto& choices = special.empty() ? regular : special;
            if (!choices.empty()) return *choices[pick % choices.size()];
        }
        return {};
    }
    // Retain the v0.11.1 exact-event API for functional reminders.
    std::string candidate(const std::string& event, int hour, double now, unsigned pick, bool exact=false) const {
        return candidate(event, hour, now, pick, 0, 99, exact);
    }
    void shown(const std::string& line, double now) {
        memory.remember(line);
        lastShown = now;
    }
};

// Desktop coordinates use a bottom-left origin, including negative monitor offsets.
inline std::optional<Rect> bubble(Rect pet, Rect area, double width, double height) {
    for (double x : {pet.maxX() + 6, pet.minX() - width - 6}) {
        Rect box{x, std::min(area.maxY() - height - 2, pet.y + pet.h * 0.74), width, height};
        if (area.contains(box)) return box;
    }
    return std::nullopt;
}

}  // namespace Rules
