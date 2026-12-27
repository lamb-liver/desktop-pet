#include "pack_loader.hpp"
#include "pack_import.h"
#include <filesystem>
#include <utility>

namespace fs = std::filesystem;

PackListing PackLoader::describe(const std::string& path) {
    auto dir = fs::u8path(path);
    return describePack(dir, catalogMetadata(dir / "character.json", 20000));
}

std::unique_ptr<PetPack> PackLoader::validate(const PackRequest& request,
                                           const std::string& builtinDir) {
    auto next = std::make_unique<PetPack>();
    const auto& path = request.target.path;
    // Only the original host-supplied pack may contain parent components.
    // A listing flag alone must never grant that exception to an external path.
    const bool allowed = request.target.builtin
        ? request.target.id == "dereqina" && path == builtinDir && !path.empty() && path.find('\0') == std::string::npos
        : Polish::packPathSafe(path);
    if (!allowed) {
        next->error = "路徑不合法或資料夾無法讀取";
        return next;
    }
    if (request.stage) {
        if (auto reason = petExtractPack(request.stage->archive.c_str(), path.c_str())) {
            next->error = reason;
            return next;
        }
    }
    auto local = fs::u8path(path) / "Extras";
    std::error_code ec;
    auto extras = !request.target.builtin && fs::is_directory(local, ec) ? local.u8string() : request.extras;
    if (!next->load(path, extras)) {
        if (next->error.empty()) next->error = "路徑不合法或資料夾無法讀取";
    }
    return next;
}

std::string PackLoader::recheck(const PackRequest& request, const PetPack& next,
                                const std::vector<PackListing>& catalog) {
    const auto& item = request.target;
    if (!item.problem.empty()) return item.problem;
    if (!next.error.empty()) return item.name + " · " + next.error;
    if (!packFolderReady(fs::u8path(item.path))) return item.name + " · 角色包已移除";
    if (!item.builtin) {
        auto now = describe(item.path);
        if (!now.problem.empty()) return now.problem;
        if (now.id != item.id || (next.characterId != "dereqina" && next.characterId != item.id))
            return item.name + " · ID 已變更，請重新選擇";
        bool found = false;
        for (const auto& other : catalog) {
            if (packIdKey(other.id) != packIdKey(item.id)) continue;
            if (!other.problem.empty()) return other.problem;
            std::error_code error;
            if (!fs::equivalent(fs::u8path(other.path), fs::u8path(item.path), error))
                return fs::u8path(other.path).filename().u8string() + " / " +
                                  fs::u8path(item.path).filename().u8string() + " · ID 重複 " + item.id;
            found = true;
        }
        if (request.catalog && !found) return item.name + " · 清單已變更";
    }
    return {};
}

bool PackLoader::submit(PackRequest request, const std::string& builtinDir) {
    invalidate();
    waiting = std::move(request);
    return start(builtinDir);
}

bool PackLoader::start(const std::string& builtinDir) {
    if (busy() || !waiting) return true;
    current = std::move(waiting);
    waiting.reset();
    try {
        worker = std::async(std::launch::async, validate, *current, builtinDir);
        return true;
    } catch (const std::exception&) {
        current.reset();
        return false;
    }
}

std::optional<PackResult> PackLoader::poll(const std::string& builtinDir) {
    if (!ready()) return {};
    std::unique_ptr<PetPack> result;
    try { result = worker.get(); }
    catch (const std::exception&) { /* Report only if the request is still current. */ }
    if (current) {
        PackResult completed{std::move(*current), std::move(result)};
        current.reset();
        return completed;
    }
    // Superseded while decoding. Free its snapshots before starting the latest.
    result.reset();
    if (!start(builtinDir)) return PackResult{};
    return {};
}
