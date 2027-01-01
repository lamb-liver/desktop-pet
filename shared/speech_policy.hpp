#pragma once
#include <map>
#include <set>
#include <string>

inline bool dialogueFieldSafe(const std::string& value) {
    if (value.empty() || value.find('|') != std::string::npos) return false;
    for (unsigned char c : value) if (c < 32 || c == 127) return false;
    // Swift treats NEL and Unicode line/paragraph separators as newlines too.
    return value.find("\xc2\x85") == std::string::npos &&
           value.find("\xe2\x80\xa8") == std::string::npos &&
           value.find("\xe2\x80\xa9") == std::string::npos;
}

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
