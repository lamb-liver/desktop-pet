#pragma once
#include <algorithm>
#include <map>
#include <memory>
#include <string>
#include <utility>
#include <vector>

struct LoadedClip;
using ClipHandle = std::shared_ptr<const LoadedClip>;

// PetPack serializes access. The cache owns at most four entries. A pose
// retains its two clip handles independently until the blend finishes.
class ClipCache {
public:
    static constexpr int capacity = 4;
    using Entry = ClipHandle;

    Entry find(const std::string& id) {
        auto it = entries.find(id);
        if (it == entries.end()) return {};
        if (order.back() != id) {
            order.erase(std::find(order.begin(), order.end(), id));
            order.push_back(id);
        }
        return it->second;
    }
    void insert(const std::string& id, Entry clip) {
        if (entries.emplace(id, std::move(clip)).second) order.push_back(id);
        if (size() > capacity) {
            auto victim = std::find_if(order.begin(), order.end(),
                [&](const auto& key) { return !pinned(key); });
            entries.erase(*victim);
            order.erase(victim);
        }
    }
    void activate(const std::string& id) { active = id; }
    void trim() {
        order.erase(std::remove_if(order.begin(), order.end(), [&](const auto& id) {
            if (pinned(id)) return false;
            entries.erase(id);
            return true;
        }), order.end());
    }
    int size() const { return static_cast<int>(entries.size()); }

private:
    bool pinned(const std::string& id) const { return id == "idle" || id == active; }
    std::map<std::string, Entry> entries;
    std::vector<std::string> order;
    std::string active;
};
