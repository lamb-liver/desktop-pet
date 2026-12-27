#include "companion.hpp"
#include "gait_profiles.hpp"
#include "dialogue_file.hpp"
#include "motion.hpp"
#include "pack_catalog.hpp"
#include "rules.hpp"
#include "version.hpp"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <ctime>
#include <filesystem>
#include <random>
#include <sstream>
#include <utility>

#include "companion_rng.hpp"

std::string Companion::packsRoot() const {
    if (host) return host->packsDir();
    return {};
}

std::string Companion::activePackId() const {
    auto id = prefs.str("pet.activePackId", "dereqina");
    return id.empty() ? "dereqina" : id;
}

std::string Companion::dialoguePreferenceKey() const {
    auto id = currentPackId.empty() ? activePackId() : currentPackId;
    if (id.empty() || id == "dereqina") return DialogueFile::preference;
    return "pet.pack." + sanitizePackId(id) + ".dialogue.builtin";
}

std::string Companion::dialogueFilePath() const {
    if (!host) return {};
    auto id = currentPackId.empty() ? activePackId() : currentPackId;
    auto root = std::filesystem::u8path(host->configDir());
    if (id.empty() || id == "dereqina") return (root / "dialogue.txt").u8string();
    return (root / "characters" / sanitizePackId(id) / "dialogue.txt").u8string();
}

void Companion::applyPackDialogue() {
    singleTapUntil = 0;
    tapRepeat.reset();
    dialogue = Rules::Dialogue{};
    dialogue.speech = pack.speech;
    dialogue.useBuiltin = currentPackId == "dereqina";
    dialogue.packDefault = pack.packDialogue;
    dialogue.zoneEvents.clear();
    for (const auto& zone : pack.characterZones) {
        const auto& key = zone.dialogue.empty() ? zone.name : zone.dialogue;
        auto& events = dialogue.zoneEvents;
        if (key.find_first_of("|\r\n") == std::string::npos &&
            std::find(events.begin(), events.end(), key) == events.end()) events.push_back(key);
    }
    loadDialoguePreferences();
}

std::vector<PackListing> Companion::listCharacterPacks() const {
    auto root = packsRoot();
    if (root.empty()) return {};
    std::error_code error;
    std::filesystem::create_directories(std::filesystem::u8path(root), error);
    return scanCharacterPacks(root, extrasDir.empty() ? builtinExtrasDir : extrasDir);
}

bool Companion::loadPack(const std::string& packPath, const std::string& extras) {
    if (builtinPackDir.empty()) {
        builtinPackDir = packPath;
        builtinExtrasDir = extras;
    }
    PetPack next;
    if (packPath.empty() || !next.load(packPath, extras)) {
        packError = next.error.empty() ? "路徑不合法或資料夾無法讀取" : next.error;
        return false;
    }
    auto id = packPath == builtinPackDir ? "dereqina" : sanitizePackId(next.characterId);
    activatePack(next, packPath, id.empty() ? "dereqina" : id, extras);
    return true;
}

PackListing Companion::builtinListing() const {
    PackListing item;
    item.id = "dereqina";
    item.name = "德蕾琪娜";
    item.path = builtinPackDir;
    item.builtin = true;
    return item;
}

bool Companion::rejectPack(const std::string& problem) {
    packProgress.clear();
    packError = problem;
    if (host) host->showHint("未切換角色包 · " + problem, "info", 5, false, 1);
    return false;
}

void Companion::requestExternalPack(const std::string& path) {
    requestPack(path == builtinPackDir ? builtinListing() : PackLoader::describe(path), false);
}

void Companion::requestPack(PackListing target, bool catalog) {
    // Invalidate before any early return, including an invalid or built-in selection.
    manualPackPending = !catalog && !target.builtin;
    packLoader.invalidate();
    if (!target.problem.empty() || target.id.empty()) {
        rejectPack(target.problem.empty() ? "無效的角色 ID" : target.problem);
        return;
    }
    packError.clear();
    packProgress = "正在檢查 " + target.name;
    if (host) host->showHint(packProgress, "info", 2, false, 1);
    if (!packLoader.submit({std::move(target), builtinExtrasDir, catalog}, builtinPackDir))
        rejectPack("無法啟動角色包檢查");
}

void Companion::pollPack() {
    auto result = packLoader.poll(builtinPackDir);
    if (!result) return;
    if (!result->candidate) {
        rejectPack("角色包檢查失敗");
        return;
    }
    commitPack(result->request, *result->candidate);
}

// Both startup and live switching install a fully validated candidate here.
// No window calls or preference writes during adoption.
void Companion::activatePack(PetPack& next, std::string path, std::string id, std::string extras) {
    packLoader.invalidate();
    packProgress.clear();
    shown.reset();
    prevShown.reset();
    releaseBridge.reset();
    releasePose={};
    queuedAction.reset();
    visit.reset(); seat.reset(); walkGoal.reset(); deferredWalk.reset();
    drop.reset(); hop.reset(); stayOnSill = false;
    preview.reset(); sillGuide.reset(); insideShelf = false;
    grabSpeech.end(); midWalkPaused = false;
    held.reset(); dragged = false; pendingClicks = 0; emoteGlyph.clear();
    sway = DragSway{};
    dragTilt = 0;
    lastDrawnIndex = -1;
    pack.adopt(next);
    packDir = std::move(path);
    packGait = Gait::resolve(pack, packDir == builtinPackDir);
    extrasDir = std::move(extras);
    currentPackId = std::move(id);
    packError.clear();
    packFallbackNotice = false;
    preservePackChoice = false;
    position.w = panelW();
    position.h = panelH();
    applyPackDialogue();
}

bool Companion::commitPack(const PackRequest& request, PetPack& next, bool startup) {
    const auto& item = request.target;
    packProgress.clear();
    const auto catalog = item.builtin || !next.error.empty() ? std::vector<PackListing>{} : listCharacterPacks();
    auto problem = PackLoader::recheck(request, next, catalog);
    if (!problem.empty()) return rejectPack(problem);

    activatePack(next, item.path, item.id, next.extrasURL);
    if (!startup && host) {
        if (!screen.visible.empty() && !refuge) {
            position.x = clampd(position.x, screen.visible.minX(), std::max(screen.visible.minX(),screen.visible.maxX()-position.w));
            position.y = floorOrigin(screen.visible);
        }
        host->hideChrome();
        enterState(PetState::Idle, "idle", host->uptime());
        host->place(position);
        host->requestRedraw();
        savePrefs();
        if (!dialogueError.empty()) host->showHint(dialogueError, "info", 5, false, 1);
    }
    return true;
}

// Synchronous entry points are reserved for startup and isolated controller tests.
bool Companion::tryExternalPack(const std::string& path, const std::string& extras) {
    PackRequest request{PackLoader::describe(path), extras, false};
    auto candidate = PackLoader::validate(request, builtinPackDir);
    return commitPack(request, *candidate, true);
}

bool Companion::restoreBuiltinPack() {
    packLoader.invalidate();
    PackRequest request{builtinListing(), builtinExtrasDir, false};
    auto candidate = PackLoader::validate(request, builtinPackDir);
    return commitPack(request, *candidate);
}

bool Companion::switchCharacterPack(const std::string& id) {
    if (id == "dereqina") return restoreBuiltinPack();
    for (auto& item : listCharacterPacks()) {
        if (id.empty() || item.id != id) continue;
        if (!item.problem.empty()) return rejectPack(item.problem);
        PackRequest request{item, builtinExtrasDir, true};
        auto candidate = PackLoader::validate(request, builtinPackDir);
        return commitPack(request, *candidate);
    }
    return rejectPack("找不到角色包");
}

bool Companion::applySavedCharacterPack() {
    const auto saved = prefs.str("pet.packPath");
    const auto id = activePackId();
    if (saved.empty() && id == "dereqina") return true;
    if (saved == builtinPackDir && id == "dereqina") return true;
    if (!saved.empty()) {
        auto item = PackLoader::describe(saved);
        if (id == "dereqina" || item.id == id) {
            if (tryExternalPack(saved, builtinExtrasDir)) return true;
        } else packError = "角色 ID 已變更";
    } else {
        for (const auto& item : listCharacterPacks())
            if (item.id == id && item.problem.empty() && tryExternalPack(item.path, builtinExtrasDir)) return true;
        packError = "找不到唯一的角色包";
    }
    auto problem = packError;
    if (packDir != builtinPackDir) {
        PackRequest builtin{builtinListing(), builtinExtrasDir, false};
        auto candidate = PackLoader::validate(builtin, builtinPackDir);
        commitPack(builtin, *candidate, true);
    }
    preservePackChoice = true;
    packError = problem;
    packFallbackNotice = true;
    return false;
}
