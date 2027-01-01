#pragma once

#include <filesystem>
#include <string>
#include <string_view>

inline std::filesystem::path utf8Path(std::string_view text) {
#ifdef __cpp_char8_t
    return std::filesystem::path(std::u8string(text.begin(), text.end()));
#else
    return std::filesystem::u8path(text.begin(), text.end());
#endif
}

inline bool safePackMember(std::string_view path) {
    if (path.find_first_of("\\:") != path.npos || path.find('\0') != path.npos) return false;
    while (true) {
        const auto slash = path.find('/');
        const auto part = path.substr(0, slash);
        if (part.empty() || part == "." || part == "..") return false;
        if (slash == path.npos) return true;
        path.remove_prefix(slash + 1);
    }
}
