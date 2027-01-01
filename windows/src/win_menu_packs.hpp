#pragma once
#include "../../shared/companion.hpp"
#include <filesystem>
#include <set>

struct MenuPack {
    PackListing listing;
    bool isPortableExternal;
};

inline std::vector<MenuPack> mergeMenuPacks(const std::vector<PackListing>& installed,
                                            const std::vector<PackListing>& portable,
                                            const std::string& builtinDir) {
    std::vector<MenuPack> result;
    std::set<std::string> ids;
    for (const auto& item : installed) {
        ids.insert(packIdKey(item.id));
        result.push_back({item, false});
    }
    const auto builtin = std::filesystem::u8path(builtinDir).lexically_normal();
    for (const auto& item : portable) {
        if (!item.problem.empty() || std::filesystem::u8path(item.path).lexically_normal() == builtin) continue;
        if (ids.insert(packIdKey(item.id)).second) result.push_back({item, true});
    }
    return result;
}

inline std::vector<MenuPack> collectMenuPacks(const Companion& pet, const std::string& dir) {
    return mergeMenuPacks(pet.listCharacterPacks(), scanCharacterPacks(dir), pet.builtinPackDir);
}
