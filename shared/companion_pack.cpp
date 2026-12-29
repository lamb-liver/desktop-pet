#include "companion.hpp"
#include "gait_profiles.hpp"
#include "dialogue_file.hpp"
#include "motion.hpp"
#include "pack_catalog.hpp"
#include "pack_zip.h"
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
    return scanCharacterPacks(root);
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
    activatePack(next, packPath, id.empty() ? "dereqina" : id, next.extrasURL);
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

std::string Companion::packDetails() const {
    namespace fs = std::filesystem;
    auto marker = fs::u8path(packDir) / ".release";
    std::error_code ec;
    std::string release;
    if (packDir == builtinPackDir) release = DEREQINA_VERSION;
    else if (fs::is_regular_file(fs::symlink_status(marker, ec)) && fs::file_size(marker, ec) < 32)
        std::ifstream(marker) >> release;
    std::string detail = packDir == builtinPackDir && pack.characterVersion.empty()
        ? pack.characterName + " · 隨桌寵 " + release + " 內建"
        : pack.characterName + " · 發行版 " + (release.empty() ? "未標示" : release) +
          " · 包內版本 " + (pack.characterVersion.empty() ? "未標示" : pack.characterVersion) + " · ID " + currentPackId;
    if (!pack.assetWarning.empty()) detail += " · " + pack.assetWarning;
    return detail;
}

void Companion::importZip(const std::string& archive, std::function<bool(const std::string&)> confirm) {
    namespace fs = std::filesystem;
    manualPackPending = false;
    packLoader.invalidate();
    auto stage = std::make_shared<PackStage>();
    stage->archive = archive;
    stage->confirm = std::move(confirm);
    auto root = fs::u8path(packsRoot());
    std::error_code ec;
    if (root.empty()) { rejectPack("找不到角色包目錄"); return; }
    fs::create_directories(root, ec);
    auto dir = root / (".import-" + std::to_string(std::chrono::steady_clock::now().time_since_epoch().count()));
    if (ec || !fs::create_directory(dir, ec)) { rejectPack("無法建立暫存目錄"); return; }
    stage->directory = dir;
    PackListing target;
    target.path = dir.u8string();
    packProgress = "正在驗證角色包 ZIP…";
    packError.clear();
    if (!packLoader.submit({target, builtinExtrasDir, false, stage}, builtinPackDir))
        rejectPack("無法啟動角色包檢查");
}

void Companion::installZip(const PackStage& stage, PetPack& candidate) {
    namespace fs = std::filesystem;
    packProgress.clear();
    if (!candidate.error.empty()) { rejectPack(candidate.error); return; }
    auto item = PackLoader::describe(stage.directory.u8string());
    if (!item.problem.empty() || item.id.empty() || candidate.characterId != item.id ||
        !petZipPath(item.id.c_str()) || !candidate.dialogueWarning.empty()) {
        rejectPack("角色 ID 或台詞無效"); return;
    }
    auto root = stage.directory.parent_path(), target = root / item.id;
    auto backup = root / (".backup-" + stage.directory.filename().string().substr(8));
    bool replace = false;
    std::error_code ec;
    for (const auto& old : listCharacterPacks()) {
        if (packIdKey(old.id) != packIdKey(item.id)) continue;
        target = fs::u8path(old.path);
        if (!old.problem.empty() || old.id != item.id || !fs::is_directory(fs::symlink_status(target,ec))) {
            rejectPack("同 ID 目錄重複或為連結"); return;
        }
        if (!stage.confirm || !stage.confirm(old.name + " [" + item.id + "]")) return;
        if (PackLoader::describe(old.path).id != item.id || fs::exists(backup,ec)) {
            rejectPack("角色包已變更"); return;
        }
        fs::rename(target,backup,ec);
        if (ec) { rejectPack("無法備份，已保留原角色包"); return; }
        replace = true;
        break;
    }
    if (fs::exists(fs::symlink_status(target,ec))) {
        rejectPack(replace ? "角色目錄已被占用，原資料在 " + backup.u8string() : "角色目錄已存在");
        return;
    }
    fs::rename(stage.directory,target,ec);
    if (!ec) {
        item.path = target.u8string();
        candidate.rootURL = item.path;
        if (candidate.extrasURL == (stage.directory/"Extras").u8string())
            candidate.extrasURL = (target/"Extras").u8string();
        if (commitPack({item,builtinExtrasDir,true},candidate)) return;
        fs::rename(target,stage.directory,ec);
    } else rejectPack("無法安裝角色包");
    if (replace) {
        fs::rename(backup,target,ec);
        if (ec) rejectPack("無法還原，原資料在 " + backup.u8string());
    }
}

void Companion::pollPack() {
    auto result = packLoader.poll(builtinPackDir);
    if (!result) return;
    if (!result->candidate) {
        rejectPack("角色包檢查失敗");
        return;
    }
    if (result->request.stage) installZip(*result->request.stage, *result->candidate);
    else commitPack(result->request, *result->candidate);
}

// Both startup and live switching install a fully validated candidate here.
// No window calls or preference writes during adoption.
void Companion::activatePack(PetPack& next, std::string path, std::string id, std::string extras) {
    packLoader.invalidate();
    packProgress.clear();
    shown.reset();
    prevShown.reset();
    releaseBridge.reset();
    releaseBridgeClip.reset();
    releasePose={};
    queuedAction.reset();
    visit.reset(); seat.reset(); seatApproach.reset(); walkGoal.reset(); deferredWalk.reset();
    drop.reset(); hop.reset(); stayOnSill = false;
    preview.reset(); sillGuide.reset(); insideShelf = false;
    grabSpeech.end(); midWalkPaused = false;
    held.reset(); dragged = false; pendingClicks = 0; emoteGlyph.clear();
    squash = LandingSquash{};
    dragMotion = DragMotion{};
    sway = DragSway{};
    facingLeft = shownFlip = prevFlip = false;
    shownIndex = prevIndex = frameIndex = phaseOffset = 0;
    state = PetState::Idle;
    activeClipID = "idle";
    clipTime = liftTime = lastGrabUpdate = stretchGuardUntil = 0;
    crossfade = crossfadeElapsed = 1;
    walkCycles = 0;
    walkSpeed = walkElapsed = walkSpan = gaitClipTime = 0;
    trackedWindow = {}; invalidSeatSince = -1;
    life = BehaviorScheduler{}; curiosity = Curiosity{}; glance = GlanceWatch{};
    strokes = HeadStroke{}; petting = PettingDetector{}; pettingDwell = 0;
    lastUserCursor.reset(); lastCursorSpeed = 0;
    gazeGate = GazeHysteresis{};
    social.gazeX = social.gazeY = social.watching = 0;
    grabMayStroke = grabMoved = secondAtAnchor = false;
    grabStrokeReply.reset(); tapActionID.clear(); tapSeatID.reset();
    grabbedDialogue = "coat"; grabbedZone = PetTouch::Coat;
    windGate = HeldVariantGate{};
    motion = FollowThrough{};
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

    const double center = position.x + position.w * pack.manifest.soleXFrac();
    activatePack(next, item.path, item.id, next.extrasURL);
    if (!startup && host) {
        if (!screen.visible.empty() && !refuge) {
            position.x = clampd(center - position.w * pack.manifest.soleXFrac(), screen.visible.minX(), std::max(screen.visible.minX(),screen.visible.maxX()-position.w));
            position.y = floorOrigin(screen.visible);
        }
        host->hideChrome();
        previousTime = host->uptime();
        nextVisitAt = previousTime + 18;
        nextLifeAt = previousTime + 14;
        stateTimeLeft = 3;
        enterState(PetState::Idle, "idle", previousTime);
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
    // A process interrupted between the two directory renames may leave only
    // a hidden backup. Offer its location without overwriting a new install.
    const auto root = std::filesystem::u8path(packsRoot());
    if (!root.empty() && id != "dereqina" && !sanitizePackId(id).empty()) {
        namespace fs = std::filesystem;
        std::error_code ec;
        fs::path backup;
        for (fs::directory_iterator it(root, ec), end; !ec && it != end; it.increment(ec)) {
            const auto dir = it->path();
            if (dir.filename().u8string().rfind(".backup-", 0) != 0 ||
                !fs::is_directory(it->symlink_status(ec)) || !packFolderReady(dir)) continue;
            if (catalogMetadata(dir/"character.json", 20000).str("id") == id && dir > backup)
                backup = dir;
        }
        if (!backup.empty()) problem += " · 可重新選取備份 " + backup.u8string();
    }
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
