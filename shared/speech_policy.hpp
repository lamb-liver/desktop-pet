#pragma once
#include <map>
#include <set>
#include <string>

// Owned by a single pack. No profile means uniform selection, as before.
struct SpeechPolicy {
    std::map<std::string, int> chance;
    int specialPercent = 0;
    bool oncePerPhase = false;
    std::set<std::string> specialRows;

    bool allows(const std::string& event, unsigned roll) const {
        auto it = chance.find(event);
        return it == chance.end() || roll < unsigned(it->second);
    }
};
