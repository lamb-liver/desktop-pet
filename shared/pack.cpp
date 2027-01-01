#include "pack.hpp"
#include "pack_path.hpp"
#include "crypto.hpp"
#include "json.hpp"
#include "frame_scale.hpp"

#include <algorithm>
#include <climits>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <map>
#include <mutex>
#include <set>
#include <sstream>
#include <tuple>
#include <utility>

#define STB_IMAGE_IMPLEMENTATION
#define STBI_ONLY_PNG
#define STBI_NO_FAILURE_STRINGS
#include "stb_image.h"

static bool readFile(const std::string& path, std::vector<uint8_t>& out, size_t limit) {
    std::ifstream f(utf8Path(path), std::ios::binary);
    if (!f) return false;
    f.seekg(0, std::ios::end);
    auto n = f.tellg();
    if (n <= 0 || size_t(n) > limit) return false;
    f.seekg(0);
    out.resize(size_t(n));
    f.read(reinterpret_cast<char*>(out.data()), n);
    return bool(f);
}

static std::string joinPath(const std::string& a, const std::string& b) {
    if (a.empty()) return b;
    char sep = '/';
#ifdef _WIN32
    sep = '\\';
#endif
    if (a.back() == '/' || a.back() == '\\') return a + b;
    return a + sep + b;
}

static bool inflateRaw(const std::vector<uint8_t>& in, std::vector<uint8_t>& out, size_t expect) {
    if (in.empty() || !expect || in.size() > INT_MAX || expect > INT_MAX) return false;
    out.resize(expect);
    int len = stbi_zlib_decode_noheader_buffer(reinterpret_cast<char*>(out.data()), int(expect),
                                               reinterpret_cast<const char*>(in.data()), int(in.size()));
    return len >= 0 && size_t(len) == expect;
}

static bool pngHeaderOk(const std::vector<uint8_t>& b, int w, int h) {
    static const uint8_t sig[8] = {137, 80, 78, 71, 13, 10, 26, 10};
    static const uint8_t iend[12] = {0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130};
    if (b.size() < 24) return false;
    if (!std::equal(sig, sig + 8, b.begin())) return false;
    if (!std::equal(iend, iend + 12, b.end() - 12)) return false;
    int pw = (b[16] << 24) | (b[17] << 16) | (b[18] << 8) | b[19];
    int ph = (b[20] << 24) | (b[21] << 16) | (b[22] << 8) | b[23];
    return pw == w && ph == h;
}

static bool decodePng(const std::vector<uint8_t>& bytes, RgbaImage& img) {
    if (bytes.empty() || bytes.size() > INT_MAX) return false;
    int w = 0, h = 0, n = 0;
    unsigned char* p = stbi_load_from_memory(bytes.data(), int(bytes.size()), &w, &h, &n, 4);
    if (!p) return false;
    img.w = w; img.h = h;
    img.px.assign(p, p + w * h * 4);
    stbi_image_free(p);
    return true;
}

bool LoadedClip::opaque(int frame, double normX, double normYFromBottom, bool flippedX, uint8_t threshold) const {
    return alpha(frame, flippedX ? 1.0 - normX : normX, normYFromBottom, false) * 255.0 > threshold;
}

double LoadedClip::alpha(int frame, double x, double yFromBottom, bool flipped) const {
    if (png.empty() || mask.empty()) return 0;
    int f = std::max(0, std::min(spec.frames - 1, frame));
    double mx = flipped ? 1.0 - x : x;
    int col = std::max(0, std::min(spec.maskWidth - 1, int(mx * spec.maskWidth)));
    int row = std::max(0, std::min(spec.maskHeight - 1, spec.maskHeight - 1 - int(yFromBottom * spec.maskHeight)));
    size_t offset = size_t(f * spec.maskHeight + row) * spec.maskWidth + col;
    if (offset >= mask.size()) return 0;
    return mask[offset] / 255.0;
}

static PackClipSpec parseClip(const Json& j) {
    PackClipSpec s;
    s.id = j.str("id");
    s.file = j.str("file");
    s.frames = j.integer("frames");
    if (s.id == "wind") {
        const auto* groups = j.get("windGroups");
        s.windGroups = groups && groups->type != Json::NUL ? groups->asInt(0) : (s.frames == 240 ? 10 : 1);
    }
    s.fps = j.num("fps", 15);
    s.loop = j.flag("loop");
    s.seated = j.flag("seated");
    s.angle = j.num("angle");
    s.width = j.integer("width");
    s.height = j.integer("height");
    s.maskWidth = j.integer("maskWidth");
    s.maskHeight = j.integer("maskHeight");
    s.maskFile = j.str("maskFile");
    if (auto* ff = j.get("frameFiles"); ff && ff->type == Json::ARR)
        for (auto& x : ff->a) if (x.type == Json::STR) s.frameFiles.push_back(x.s);
    return s;
}

static bool parseManifest(const std::string& text, PackManifest& m, std::string& err) {
    try {
        Json j = parseJson(text);
        m.schema = j.str("schema");
        m.label = j.str("label");
        m.physicsMode = j.str("physicsMode");
        m.fps = j.num("fps");
        m.canonicalPt = j.integer("canonicalPt");
        m.frameWidth = j.integer("frameWidth");
        m.frameHeight = j.integer("frameHeight");
        m.maskWidth = j.integer("maskWidth");
        m.maskHeight = j.integer("maskHeight");
        m.alphaThreshold = uint8_t(j.integer("alphaThreshold"));
        m.footYFrac = j.num("footYFrac");
        m.seatYFrac = j.num("seatYFrac");
        m.sitXFrac = j.num("sitXFrac");
        if (auto* sz = j.get("sizesPt"); sz && sz->type == Json::ARR)
            for (auto& v : sz->a) m.sizesPt.push_back(v.asInt());
        if (auto* clips = j.get("clips"); clips && clips->type == Json::ARR)
            for (auto& c : clips->a) m.clips.push_back(parseClip(c));
        return true;
    } catch (...) {
        err = "manifest.json 格式、版本、尺寸、錨點或播放速率有誤";
        return false;
    }
}

struct Budget {
    long long remaining = 384LL * 1024 * 1024;
    long long pixels = 0;
    bool reserve(long long bytes, long long px) {
        if (bytes > remaining || pixels + px > 1200000000) return false;
        remaining -= bytes;
        pixels += px;
        return true;
    }
};

static bool validateClip(const std::string& root, const PackClipSpec& s, const PackManifest& m, Budget& budget,
                         PetPack::Snapshot& snap, std::string& err) {
    if (s.windGroups != 1 && !(s.windGroups == 10 && s.frames % 10 == 0)) {
        err = "wind 需為單組或十組等長影格"; return false;
    }
    if (s.frames < 1 || s.frames > 600 || int(s.frameFiles.size()) != s.frames || s.fps < 1 || s.fps > 120 ||
        s.width != m.frameWidth || s.height != m.frameHeight || s.maskWidth != m.maskWidth || s.maskHeight != m.maskHeight) {
        err = "影格數、尺寸或播放速率有誤 · " + s.id;
        return false;
    }
    long long px = 1LL * s.width * s.height * s.frames;
    long long mx = 1LL * s.maskWidth * s.maskHeight * s.frames;
    if (!budget.reserve(0, px) || px > 192000000 || mx > 64000000) {
        err = "片段超出解碼上限 · " + s.id;
        return false;
    }
    if (!safePackMember(s.maskFile)) { err = "路徑不合法 · " + s.maskFile; return false; }
    std::vector<uint8_t> compressed;
    if (!readFile(joinPath(root, s.maskFile), compressed, 20000000) || !budget.reserve(compressed.size(), 0)) {
        err = "缺少檔案、無法讀取或超出容量 · " + s.maskFile;
        return false;
    }
    std::vector<uint8_t> mask;
    if (!inflateRaw(compressed, mask, size_t(s.frames) * s.maskWidth * s.maskHeight)) {
        err = "遮罩損壞或長度不符 · " + s.maskFile;
        return false;
    }
    snap.spec = s;
    snap.compressedMask = compressed;
    snap.frames.resize(s.frames);
    for (int i = 0; i < s.frames; i++) {
        const std::string& rel = s.frameFiles[i];
        if (!safePackMember(rel)) { err = "路徑不合法 · " + rel; return false; }
        if (!readFile(joinPath(root, rel), snap.frames[i], 8000000) || !budget.reserve(snap.frames[i].size(), 0)) {
            err = "缺少檔案、無法讀取或超出容量 · " + rel;
            return false;
        }
        if (!pngHeaderOk(snap.frames[i], s.width, s.height)) {
            err = "PNG 損壞或尺寸不符 · " + rel;
            return false;
        }
        size_t start = size_t(i) * s.maskWidth * s.maskHeight;
        bool any = false;
        for (int k = 0; k < s.maskWidth * s.maskHeight; k++)
            if (mask[start + k] > m.alphaThreshold) { any = true; break; }
        if (!any) { err = "遮罩全透明 · " + s.id + " 第 " + std::to_string(i) + " 格"; return false; }
        if (s.id == "stretch") {
            bool crop = false;
            for (int x = 0; x < s.maskWidth; x++)
                if (mask[start + x] > m.alphaThreshold) crop = true;
            RgbaImage img;
            if (!decodePng(snap.frames[i], img) || img.w != s.width || img.h != s.height) {
                err = "PNG 損壞或尺寸不符 · " + rel;
                return false;
            }
            for (int x = 0; x < img.w; x++)
                if (img.px[(0 * img.w + x) * 4 + 3] > m.alphaThreshold) crop = true;
            if (crop) snap.cropped.push_back(i);
        }
    }
    return true;
}

void PetPack::adopt(PetPack& other) {
    if (this == &other) return;
    std::scoped_lock lock(mu, other.mu);
    cancelClips();
    other.cancelClips();
    rootURL = std::move(other.rootURL);
    extrasURL = std::move(other.extrasURL);
    manifest = std::move(other.manifest);
    characterId = std::move(other.characterId);
    characterName = std::move(other.characterName);
    characterVersion = std::move(other.characterVersion);
    hitZones = other.hitZones;
    characterZones = std::move(other.characterZones);
    packDialogue = std::move(other.packDialogue);
    speech = std::move(other.speech);
    dialogueWarning = std::move(other.dialogueWarning);
    assetWarning = std::move(other.assetWarning);
    hasPoses = other.hasPoses;
    externalGrab = other.externalGrab;
    error = std::move(other.error);
    croppedFrames = std::move(other.croppedFrames);
    snapshots = std::move(other.snapshots);
    releasePoses = std::move(other.releasePoses);
    flightRoutes = std::move(other.flightRoutes);
    gaitContact = std::move(other.gaitContact);
    cache = std::move(other.cache);
    failed = std::move(other.failed);
}

void PetPack::resetForLoad(const std::string& packDir) {
    error.clear();
    cancelClips();
    snapshots.clear();
    releasePoses.clear();
    flightRoutes.clear();
    gaitContact.reset();
    cache = ClipCache{};
    failed.clear();
    hasPoses = false;
    externalGrab = false;
    characterId = "dereqina";
    characterName = "德蕾琪娜";
    characterVersion.clear();
    hitZones = {};
    characterZones.clear();
    packDialogue.clear();
    speech = {};
    croppedFrames.clear();
    rootURL = packDir;
    extrasURL.clear();
    assetWarning.clear();
    dialogueWarning.clear();
    manifest = {};
}

static CharacterZone parseZone(const Json& item, const HitZones& defaults) {
    CharacterZone zone;
    const auto name = item.str("name");
    if (name.empty()) throw std::runtime_error("角色區域缺少名稱");
    zone.name = name;
    if (name == "head") {
        zone.standMinY = defaults.standHeadY;
        zone.seatMinY = defaults.seatHeadY;
    } else if (name == "beret") {
        zone.standMinY = defaults.hasBeret() ? defaults.standBeretY : std::max(.90, defaults.standHeadY);
        zone.seatMinY = defaults.hasBeret() ? defaults.seatBeretY : std::max(.73, defaults.seatHeadY);
    } else if (name == "leftShoe" || name == "rightShoe") {
        zone.standMaxY = defaults.standShoeY;
        zone.seatMaxY = defaults.seatShoeY;
        if (name == "leftShoe") zone.maxX = .5;
        else zone.minX = .5;
    } else if (name == "shoulder") {
        zone.standMinY = zone.seatMinY = defaults.shoulderY;
        zone.standMaxY = defaults.standHeadY;
        zone.seatMaxY = defaults.seatHeadY;
    }
    auto bound = [&](const char* key, double fallback) {
        const auto* field = item.get(key);
        if (!field) return fallback;
        if (field->type != Json::NUM || !(field->n >= 0 && field->n <= 1))
            throw std::runtime_error(std::string("角色區域座標有誤 · ") + key);
        return field->n;
    };
    zone.standMinY = bound(item.get("standMinY") ? "standMinY" : "standY", zone.standMinY);
    zone.seatMinY = bound(item.get("seatMinY") ? "seatMinY" : "seatY", zone.seatMinY);
    zone.standMaxY = bound("standMaxY", zone.standMaxY);
    zone.seatMaxY = bound("seatMaxY", zone.seatMaxY);
    zone.minX = bound("minX", zone.minX);
    zone.maxX = bound("maxX", zone.maxX);
    zone.seatMinX = bound("seatMinX", zone.minX);
    zone.seatMaxX = bound("seatMaxX", zone.maxX);
    if (zone.standMinY > zone.standMaxY || zone.seatMinY > zone.seatMaxY ||
        zone.minX > zone.maxX || zone.seatMinX > zone.seatMaxX)
        throw std::runtime_error("角色區域上下界有誤 · " + name);
    if ((name == "head" || name == "beret" || name == "shoulder") && (!zone.standMinY || !zone.seatMinY))
        throw std::runtime_error("角色上半身區域缺少有效下界");
    if ((name == "leftShoe" || name == "rightShoe") && (zone.standMaxY == 1 || zone.seatMaxY == 1))
        throw std::runtime_error("角色鞋子區域缺少有效上界");
    zone.action = item.str("action", "click");
    zone.dialogue = item.str("dialogue", name);
    return zone;
}

bool PetPack::loadCharacterMetadata(std::string& characterText, bool& calibrated) {
    std::vector<uint8_t> characterBytes;
    const auto path = joinPath(rootURL, "character.json");
    if (!readFile(path, characterBytes, 20000)) {
        std::error_code ec;
        if (!std::filesystem::exists(utf8Path(path), ec) && !ec) return true;
        error = "character.json 無法讀取或超過大小限制";
        return false;
    }
    try {
        characterText.assign(characterBytes.begin(), characterBytes.end());
        Json j = parseJson(characterText);
        if (j.type != Json::OBJ) throw std::runtime_error("預期 JSON 物件");
        if (auto b = j.get("bodyScale")) {
            calibrated = true;
            manifest.body = {b->num("heightCm",-1),b->num("crownX",-1),b->num("crownY",-1),
                             b->num("soleX",-1),b->num("soleY",-1)};
        }
        if (auto speed = j.get("walkSourceSpeedPxPerSecond")) {
            if (speed->type != Json::NUM || !petValidWalkSpeed(speed->n, manifest.frameWidth)) {
                error = "walkSourceSpeedPxPerSecond 步速校準有誤";
                return false;
            }
            manifest.walkSourceSpeedPxPerSecond = speed->n;
        }
        std::string id = j.str("id");
        if (!id.empty()) characterId = id;
        std::string name = j.str("name");
        if (name.empty()) name = j.str("label");
        if (!name.empty()) characterName = name;
        else if (characterId != "dereqina") characterName = characterId;
        characterVersion = j.str("version");
        if (auto* z = j.get("hitZones"); z && z->type == Json::OBJ) {
            auto take = [&](const char* key, double fallback) {
                double v = z->num(key, fallback);
                return (v > 0.05 && v < 0.95) ? v : fallback;
            };
            hitZones.standHeadY = take("standHeadY", hitZones.standHeadY);
            hitZones.seatHeadY = take("seatHeadY", hitZones.seatHeadY);
            hitZones.standShoeY = take("standShoeY", hitZones.standShoeY);
            hitZones.seatShoeY = take("seatShoeY", hitZones.seatShoeY);
            hitZones.shoulderY = take("shoulderY", hitZones.shoulderY);
            hitZones.shoulderX = take("shoulderX", hitZones.shoulderX);
            // Missing beret keys keep the old head band. Both keys must be valid.
            if (z->get("standBeretY") && z->get("seatBeretY")) {
                hitZones.standBeretY = take("standBeretY", 0);
                hitZones.seatBeretY = take("seatBeretY", 0);
                if (!hitZones.hasBeret()) {
                    hitZones.standBeretY = 0;
                    hitZones.seatBeretY = 0;
                }
            }
        }
        if (auto* zones = j.get("zones"); zones && zones->type == Json::ARR) {
            for (const auto& item : zones->a) characterZones.push_back(parseZone(item, hitZones));
            auto applyNamed = [&](const char* name, auto setter) {
                for (const auto& zone : characterZones) if (zone.name == name) { setter(zone); break; }
            };
            applyNamed("head", [&](const CharacterZone& zone) {
                hitZones.standHeadY = zone.standMinY;
                hitZones.seatHeadY = zone.seatMinY;
            });
            applyNamed("beret", [&](const CharacterZone& zone) {
                hitZones.standBeretY = zone.standMinY;
                hitZones.seatBeretY = zone.seatMinY;
            });
            applyNamed("leftShoe", [&](const CharacterZone& zone) {
                hitZones.standShoeY = zone.standMaxY;
                hitZones.seatShoeY = zone.seatMaxY;
            });
            applyNamed("shoulder", [&](const CharacterZone& zone) {
                hitZones.shoulderY = zone.standMinY;
            });
        }
    } catch (const std::exception& issue) {
        error = std::string("character.json 格式錯誤 · ") + issue.what();
        return false;
    }
    return true;
}

void PetPack::loadDialogue() {
    const auto file = joinPath(rootURL, "dialogue.json");
    std::error_code ec;
    const auto status = std::filesystem::symlink_status(utf8Path(file), ec);
    if (!std::filesystem::exists(status)) return;
    dialogueWarning = "dialogue.json 無法讀取或沒有有效台詞";
    std::vector<uint8_t> dialogueBytes;
    if (!std::filesystem::is_regular_file(status) || !readFile(file, dialogueBytes, 65536)) return;
    try {
        Json j = parseJson(std::string(dialogueBytes.begin(), dialogueBytes.end()));
        std::string rows;
        SpeechPolicy policy;
        const auto* config = j.get("_delivery");
        bool enabled = config && config->num("version", 0) == 1;
        if (enabled) {
            auto percent = [](double n, int fallback) {
                return n >= 0 && n <= 100 && std::floor(n) == n ? int(n) : fallback;
            };
            policy.oncePerPhase = config->flag("oncePerPhase", false);
            policy.specialPercent = percent(config->num("specialPercent", 0), 0);
            if (auto* rates = config->get("chance"))
                for (const auto& [key,value] : rates->o)
                    if (value.type == Json::NUM) policy.chance[key] = percent(value.n, 100);
        }
        auto append = [&](const std::string& event, const std::string& period, const std::string& text, bool special=false) {
            if (!dialogueFieldSafe(event) || !dialogueFieldSafe(text) || text.size() > 96) return;
            if (period != "*" && period != "morning" && period != "day" && period != "evening" && period != "night") return;
            auto row = event + "|" + period + "|" + text;
            if (enabled && special) policy.specialRows.insert(row);
            rows += row + "\n";
        };
        auto takeLines = [&](const Json& node) {
            if (node.type == Json::ARR) {
                for (auto& item : node.a) {
                    if (item.type == Json::STR) append("general", "*", item.s);
                    else if (item.type == Json::OBJ)
                        append(item.str("event", "general"), item.str("period", "*"), item.str("text"), item.flag("special",false));
                }
            }
        };
        if (j.type == Json::ARR) takeLines(j);
        else if (j.type == Json::OBJ) {
            if (auto* lines = j.get("lines")) takeLines(*lines);
            for (auto& kv : j.o) {
                if (kv.first == "lines") continue;
                if (kv.second.type == Json::ARR) {
                    for (auto& item : kv.second.a) {
                        if (item.type == Json::STR) append(kv.first, "*", item.s);
                        else if (item.type == Json::OBJ)
                            append(kv.first, item.str("period", "*"), item.str("text", item.s), item.flag("special",false));
                    }
                }
            }
        }
        if (!rows.empty()) {
            packDialogue = std::move(rows);
            speech = std::move(policy);
            dialogueWarning.clear();
        }
    } catch (...) {
        packDialogue.clear();
    }
}

static bool isTransitionClip(const std::string& id) {
    return id == "sit" || id == "rise" || id == "start" || id == "stop" || id == "rightstart" || id == "rightstop";
}

bool PetPack::loadBaseClips(size_t manifestBytes) {
    if (manifest.schema != "dereqina-3d-pack-v1" || manifest.fps < 1 || manifest.fps > 120 ||
        manifest.frameWidth < 1 || manifest.frameWidth > 2048 || manifest.frameHeight < 1 || manifest.frameHeight > 2048 ||
        manifest.maskWidth < 1 || manifest.maskWidth > manifest.frameWidth ||
        manifest.maskHeight < 1 || manifest.maskHeight > manifest.frameHeight ||
        manifest.footYFrac < 0 || manifest.footYFrac > 1 || manifest.seatYFrac < 0 || manifest.seatYFrac > 0.88 ||
        manifest.sitXFrac < 0 || manifest.sitXFrac > 1 || manifest.alphaThreshold >= 255 || manifest.clips.size() > 64) {
        error = "manifest.json 格式、版本、尺寸、錨點或播放速率有誤";
        return false;
    }
    std::set<std::string> ids;
    for (auto& s : manifest.clips) {
        if (s.id.empty() || !ids.insert(s.id).second) { error = "片段名稱重複或空白 · " + s.id; return false; }
        if (isTransitionClip(s.id) && s.loop) {
            error = "過渡片段不可循環 · " + s.id;
            return false;
        }
    }
    const char* required[] = {"idle", "walk", "start", "stop", "sit", "perch", "rise", "greeting", "tuck", "drowsy", "look", "stretch"};
    std::string missing;
    for (auto* id : required) if (!ids.count(id)) { if (!missing.empty()) missing += "、"; missing += id; }
    if (!missing.empty()) { error = "缺少片段 · " + missing; return false; }

    Budget budget;
    budget.reserve(manifestBytes, 0);
    for (auto& spec : manifest.clips) {
        Snapshot snap;
        if (!validateClip(rootURL, spec, manifest, budget, snap, error)) return false;
        snapshots[spec.id] = std::make_shared<Snapshot>(std::move(snap));
    }
    return true;
}

void PetPack::warn(const std::string& note) {
    if (!assetWarning.empty()) assetWarning += " · ";
    assetWarning += note;
}

bool PetPack::loadExtras(const std::string& extrasDir, const std::vector<uint8_t>& manBytes,
                         std::string& extraManifestText) {
    // A normal external selection has no permission to borrow another character's sibling Extras.
    // Local Extras belongs to the pack; an explicitly supplied companion directory is for the host's
    // bundled pair or a developer's explicit --extras, not a search across installations.
    const auto localExtras = joinPath(rootURL, "Extras");
    std::error_code ec;
    const auto localStatus = std::filesystem::symlink_status(utf8Path(localExtras), ec);
    if (ec && ec != std::errc::no_such_file_or_directory) { error = "無法檢查 Extras 資料夾"; return false; }
    const bool local = std::filesystem::exists(localStatus);
    if (local && !std::filesystem::is_directory(localStatus)) { error = "Extras 必須是包內實體資料夾"; return false; }
    extrasURL = local ? localExtras : extrasDir;
    if (!extrasURL.empty()) {
        std::vector<uint8_t> extraBytes;
        ec.clear();
        if (!std::filesystem::is_directory(std::filesystem::symlink_status(utf8Path(extrasURL), ec)) ||
            !readFile(joinPath(extrasURL, "manifest.json"), extraBytes, 200000)) {
            error = "Extras · 缺少或無法讀取 manifest.json"; return false;
        }
        PackManifest extra;
        extraManifestText.assign(extraBytes.begin(), extraBytes.end());
        if (!parseManifest(extraManifestText, extra, error) || extra.schema != manifest.schema || extra.clips.size() > 64 ||
            extra.frameWidth != manifest.frameWidth || extra.frameHeight != manifest.frameHeight ||
            extra.maskWidth != manifest.maskWidth || extra.maskHeight != manifest.maskHeight) {
            error = "Extras · manifest.json 格式、版本、畫布或片段數有誤"; return false;
        }
        const bool explicitStock = !local && characterId == "dereqina";
        // Keep the intentionally supplied old stock pair usable, but never infer its provenance from the hash alone.
        const bool oldStock = explicitStock && sha256Hex(manBytes)=="1a90fe627dd028e0fa062be83a3400f8ae04bcd5c8799b110595fa13c58dd16b";
        const std::set<std::string> legacyOverrides{"start","stop","stretch","greeting"};
        Budget extraBudget;
        extraBudget.reserve(extraBytes.size(), 0);
        std::set<std::string> extraIds;
        for (const auto& spec : extra.clips) {
            if (spec.id.empty() || !extraIds.insert(spec.id).second) { error = "Extras · 片段名稱重複或空白"; return false; }
            if (snapshots.count(spec.id) && !(oldStock && legacyOverrides.count(spec.id))) {
                if (explicitStock) { error = "內建素材出現重複片段 · " + spec.id; return false; }
                warn("Extras 同名片段未使用（基礎優先）：" + spec.id);
                continue;
            }
            if (isTransitionClip(spec.id) && spec.loop) {
                error = "Extras · 過渡片段不可循環 · " + spec.id; return false;
            }
            Snapshot snap;
            if (!validateClip(extrasURL, spec, manifest, extraBudget, snap, error)) { error = "Extras · " + error; return false; }
            snapshots[spec.id] = std::make_shared<Snapshot>(std::move(snap));
        }
        externalGrab = !explicitStock && hasHeldClips();
    } else {
        externalGrab = hasHeldClips();
    }
    hasPoses = hasClip("wriggle") || hasClip("nuzzle");
    return true;
}

void PetPack::loadCalibrations(const std::string& text, const std::string& extraManifestText,
                               const std::string& characterText) {
    auto profileExists = [](const std::string& root) {
        std::error_code check;
        return !root.empty() && std::filesystem::exists(std::filesystem::symlink_status(utf8Path(joinPath(root,"release-pose.json")),check));
    };
    const bool extraProfile = profileExists(extrasURL);
    const bool baseProfile = profileExists(rootURL);
    if (extraProfile && baseProfile) warn("基礎 release-pose 未使用（有效 Extras 校準優先）");
    if ((extraProfile || baseProfile) && !loadReleasePoses(extraProfile ? extrasURL : rootURL))
        warn("release-pose 未使用：校準不符合實際素材或格式");
    if (!loadFlightRoutes(text) || (!extraManifestText.empty() && !loadFlightRoutes(extraManifestText))) {
        flightRoutes.clear(); warn("flightBridges 未使用：校準不符合實際素材或格式");
    }
    if (!characterText.empty() && !loadGaitContact(characterText)) warn("gaitContact 未使用：校準不符合實際素材或格式");
}

bool PetPack::prepareIdle(bool calibrated) {
    croppedFrames = snapshots.at("stretch")->cropped;
    LoadedClip idle;
    if (!decodeInto("idle", idle)) { error = "無法解碼 idle"; return false; }
    if (calibrated && !petValidBody(manifest.body, manifest.frameWidth, manifest.frameHeight,
                                    manifest.footYFrac, idle.mask.data(), idle.mask.size(),
                                    manifest.maskWidth, manifest.maskHeight, manifest.alphaThreshold)) {
        error = "bodyScale 身高或待機參考點有誤";
        return false;
    }
    cache.insert("idle", std::make_shared<LoadedClip>(std::move(idle)));
    return true;
}

bool PetPack::load(const std::string& packDir, const std::string& extrasDir) {
    resetForLoad(packDir);
    std::error_code ec;
    if (!std::filesystem::is_directory(utf8Path(packDir), ec)) {
        error = "找不到影格包資料夾";
        return false;
    }
    std::vector<uint8_t> manBytes;
    if (!readFile(joinPath(packDir, "manifest.json"), manBytes, 2000000)) {
        error = "缺少檔案、無法讀取或超出容量 · manifest.json";
        return false;
    }
    std::string text(manBytes.begin(), manBytes.end());
    if (!parseManifest(text, manifest, error)) return false;

    bool calibrated = false;
    std::string characterText, extraManifestText;
    if (!loadCharacterMetadata(characterText, calibrated)) return false;
    loadDialogue();
    if (!loadBaseClips(manBytes.size()) || !loadExtras(extrasDir, manBytes, extraManifestText)) return false;
    loadCalibrations(text, extraManifestText, characterText);
    return prepareIdle(calibrated);
}

// Optional author-generated calibration, bound to exact sprite+mask bytes.
// Invalid, absent, stale or unknown packs preserve the original release path.
std::string PetPack::clipSourceDigest(const std::vector<std::string>& ids) const {
    Sha256 digest;
    for (const auto& id : ids) {
        auto it = snapshots.find(id);
        if (it == snapshots.end()) return {};
        for (const auto& row : it->second->frames) digest.update(row.data(), row.size());
        const auto& mask = it->second->compressedMask;
        digest.update(mask.data(), mask.size());
    }
    return digest.hex();
}

// The phase list is data, never a character ID. All images/masks are the
// validated snapshots owned by this PetPack; only four (or another bounded
// authored prefix) frames are decoded on demand, not the whole bank.
bool PetPack::loadFlightRoutes(const std::string& manifestText) {
    try {
        Json doc=parseJson(manifestText);
        auto* routes=doc.get("flightBridges");
        if (!routes) return true;
        if (routes->type!=Json::ARR || routes->a.size()>2) return false;
        const auto* flight=clipSpec("flight");
        if (!flight || flight->loop) return false;
        for (const auto& route:routes->a) {
            const auto source=route.str("source");
            const auto* origin=clipSpec(source);
            const auto* banks=route.get("banks");
            const double n=route.num("prefixFrames",-1);
            if ((source!="wind" && source!="wriggle") || !origin || flightRoutes.count(source) ||
                n<1 || n>12 || std::floor(n)!=n || n>=flight->frames || !banks ||
                banks->type!=Json::ARR || banks->a.empty() || banks->a.size()>32) return false;
            FlightRoute result{int(n),{}};
            std::vector<std::string> ids{source,"flight"};
            std::set<std::string> used;
            for (const auto& bank:banks->a) {
                if (bank.type!=Json::STR || bank.s.rfind("flight-bridge-",0)!=0 || !used.insert(bank.s).second) return false;
                const auto* spec=clipSpec(bank.s);
                if (!spec || spec->loop || spec->seated || spec->fps!=flight->fps ||
                    spec->width!=flight->width || spec->height!=flight->height ||
                    spec->maskWidth!=flight->maskWidth || spec->maskHeight!=flight->maskHeight ||
                    spec->frames%result.prefix) return false;
                ids.push_back(bank.s);
                for(int i=0;i<spec->frames;i+=result.prefix) result.phases.emplace_back(bank.s,i);
            }
            if (result.phases.size()!=size_t(origin->frames) || route.str("sourceDigest")!=clipSourceDigest(ids)) return false;
            flightRoutes.emplace(source,std::move(result));
        }
        return true;
    } catch (...) {return false;}
}

ClipHandle PetPack::flightBridgeFor(const std::string& source, int phase) {
    const auto it = flightRoutes.find(source);
    if (it == flightRoutes.end() || phase < 0 || size_t(phase) >= it->second.phases.size()) return {};
    const auto& [bank, index] = it->second.phases[phase];
    const auto found = snapshots.find(bank);
    if (found == snapshots.end() || index < 0 || it->second.prefix <= 0) return {};

    const auto& snap = *found->second;
    const auto& spec = snap.spec;
    const size_t first = size_t(index), count = size_t(it->second.prefix);
    if (spec.frames <= 0 || size_t(spec.frames) != snap.frames.size() ||
        first > snap.frames.size() || count > snap.frames.size() - first ||
        spec.maskWidth <= 0 || spec.maskHeight <= 0) return {};

    const auto original = acquire("flight");
    if (!original || original->spec.id != "flight" || count > original->images.size() ||
        original->spec.maskWidth != spec.maskWidth || original->spec.maskHeight != spec.maskHeight) return {};

    // Bound the entire source mask before multiplying, including on 32-bit hosts.
    if (size_t(spec.maskWidth) > size_t(INT_MAX) / spec.maskHeight / snap.frames.size()) return {};
    const size_t stride = size_t(spec.maskWidth) * spec.maskHeight;
    if (count > original->mask.size() / stride) return {};
    std::vector<uint8_t> raw;
    if (!inflateRaw(snap.compressedMask, raw, stride * snap.frames.size())) return {};

    auto result = std::make_shared<LoadedClip>(*original);
    for (size_t j = 0; j < count; ++j) {
        RgbaImage image;
        if (!decodePng(snap.frames[first + j], image) || image.w != spec.width || image.h != spec.height) return {};
        result->setPng(int(j), snap.frames[first + j]);
        std::copy_n(raw.begin() + stride * (first + j), stride, result->mask.begin() + stride * j);
    }
    result->dropDecoded();
    return result;
}

bool PetPack::loadGaitContact(const std::string& characterText) {
    try {
        auto doc=parseJson(characterText); const auto* p=doc.get("gaitContact");
        if(!p) return true;
        const std::vector<std::string> ids{"start","rightstart","walk","rightwalk","stop","rightstop"};
        if(p->num("version")!=1 || p->str("sourceDigest")!=clipSourceDigest(ids) ||
           !matchesGait("start",24,false) || !matchesGait("rightstart",24,false) ||
           !matchesGait("walk",18,true) || !matchesGait("rightwalk",18,true) ||
           !matchesGait("stop",18,false) || !matchesGait("rightstop",18,false)) return false;
        Gait::Profile profile{};profile.speed=p->num("speed",-1);
        if(!petValidWalkSpeed(profile.speed,manifest.frameWidth)) return false;
        auto side=[&](const char* name,Gait::Side& target) {
            const auto* s=p->get(name);if(!s)return false;
            auto seq=[&](const char* key,auto& arr,double bound){
                const auto* a=s->get(key);
                if(!a || a->type!=Json::ARR || a->a.size()!=arr.size())return false;
                double prev=0;
                for(size_t i=0;i<arr.size();++i){
                    const auto& v=a->a[i];
                    if(v.type!=Json::NUM || !std::isfinite(v.n) || v.n<prev || v.n>bound || (i==0 && v.n!=0))return false;
                    arr[i]=prev=v.n;
                }
                return true;
            };
            return seq("stride",target.stride,profile.speed*.6) && seq("stop",target.stop,profile.speed*.6);
        };
        if(!side("left",profile.left) || !side("right",profile.right))return false;
        gaitContact=profile;return true;
    } catch(...) {return false;}
}

bool PetPack::loadReleasePoses(const std::string& root) {
    std::vector<uint8_t> bytes;
    if (!readFile(joinPath(root,"release-pose.json"), bytes, 200000)) return false;
    try {
        Json j=parseJson(std::string(bytes.begin(),bytes.end()));
        const auto version=j.num("version");
        if(version!=1 && version!=2) return false;
        int w=24,v=240;
        if(version==2) {
            const auto* a=j.get("wriggle"); const auto* b=j.get("wind");
            if(!a || !b || a->type!=Json::ARR || b->type!=Json::ARR || a->a.size()>600 || b->a.size()>600 ||
               (a->a.empty() && b->a.empty())) return false;
            w=int(a->a.size());v=int(b->a.size());
        }
        Sha256 digest;
        for(const auto& required:std::vector<std::pair<std::string,int>>{{"wriggle",w},{"wind",v},{"settle",9}}) {
            auto it=snapshots.find(required.first);
            if(version==2 && required.first!="settle" && required.second==0) {
                if(it!=snapshots.end())return false;
                continue;
            }
            if(it==snapshots.end()) return false;
            const auto& spec=it->second->spec;
            if(version==1) {
                if(spec.frames!=required.second || spec.fps!=15 || (required.first=="wind" && spec.windGroups!=10)) return false;
            } else if(required.first=="settle") {
                if(spec.loop || spec.frames/spec.fps<.2) return false;
            } else if(spec.frames!=required.second) return false;
            for(const auto& row:it->second->frames) digest.update(row.data(),row.size());
            const auto& mask=it->second->compressedMask;
            digest.update(mask.data(),mask.size());
        }
        if(j.str("sourceDigest")!=digest.hex()) return false;
        std::map<std::string,std::vector<ReleasePoseOffset>> ready;
        for(const auto& key:std::vector<std::pair<std::string,int>>{{"wriggle",w},{"wind",v}}) {
            auto* entries=j.get(key.first);
            if(!entries || entries->type!=Json::ARR || int(entries->a.size())!=key.second) return false;
            auto& poses=ready[key.first];
            for(const auto& entry:entries->a) {
                ReleasePoseOffset pose;
                if(entry.type!=Json::NUL) {
                    if(entry.type!=Json::ARR || entry.a.size()!=8) return false;
                    for(int k=0;k<8;++k) if(entry.a[k].type!=Json::NUM || !std::isfinite(entry.a[k].n) ||
                        std::abs(entry.a[k].n)>(k%2?0.06:0.084)) return false;
                    for(int k=0;k<4;++k) pose.bands[k]={entry.a[k*2].n,entry.a[k*2+1].n};
                    pose.enabled=true;
                }
                poses.push_back(pose);
            }
        }
        releasePoses=std::move(ready);
        return true;
    } catch(...) { releasePoses.clear(); return false; }
}

ReleasePoseOffset PetPack::releasePoseFor(const std::string& clip,int phase) const {
    auto it=releasePoses.find(clip);
    if(it==releasePoses.end() || phase<0 || size_t(phase)>=it->second.size()) return {};
    return it->second[phase];
}

bool PetPack::decodeInto(const std::string& id, LoadedClip& out) {
    auto it = snapshots.find(id);
    if (it == snapshots.end()) return false;
    return decodeSnapshot(*it->second, out);
}

bool PetPack::decodeSnapshot(const Snapshot& snap, LoadedClip& out, const std::atomic_bool* stop) {
    if (stop && stop->load()) return false;
    out.spec = snap.spec;
    out.png = snap.frames;
    out.images.clip = &out;
    if (!inflateRaw(snap.compressedMask, out.mask, size_t(snap.spec.frames) * snap.spec.maskWidth * snap.spec.maskHeight))
        return false;
    if (out.png.empty()) return false;
    RgbaImage probe;
    if (!decodePng(out.png.front(), probe) || probe.w != snap.spec.width || probe.h != snap.spec.height)
        return false;
    return true;
}

ClipHandle PetPack::acquire(const std::string& id) {
    std::lock_guard<std::mutex> lock(mu);
    if (auto hit = cache.find(id)) return hit;
    if (snapshots.count(id) && !failed.count(id)) {
        auto decoded = std::make_shared<LoadedClip>();
        if (decodeInto(id, *decoded)) {
            cache.insert(id, decoded);
            return decoded;
        }
        failed[id] = true;
    }
    if (auto idle = cache.find("idle")) return idle;
    static const auto empty = std::make_shared<const LoadedClip>();
    return empty;
}

void PetPack::cancelClips() {
    pending.clear();
    if (cancelled) cancelled->store(true);
}

// One job at a time. A job owns only its immutable snapshot, never the pack.
// Cache publication stays on the caller thread so borrowed clip() views remain valid.
void PetPack::pumpClips() {
    if (worker.valid()) {
        if (worker.wait_for(std::chrono::seconds(0)) != std::future_status::ready) return;
        ClipHandle clip;
        try { clip = worker.get(); }
        catch (const std::exception&) { /* A synchronous acquire may retry later. */ }
        if (clip && !cancelled->load()) cache.insert(decoding, std::move(clip));
        decoding.clear();
        cancelled.reset();
    }
    while (!pending.empty()) {
        auto id = std::move(pending.front());
        pending.pop_front();
        if (cache.find(id) || failed.count(id)) continue;
        decoding = id;
        cancelled = std::make_shared<std::atomic_bool>(false);
        try {
            worker = std::async(std::launch::async, [source = snapshots.at(id), stop = cancelled]() -> ClipHandle {
                auto clip = std::make_shared<LoadedClip>();
                return decodeSnapshot(*source, *clip, stop.get()) ? clip : nullptr;
            });
            return;
        } catch (const std::system_error&) {
            decoding.clear();
            cancelled.reset();
        }
    }
}

void PetPack::pollClips() {
    std::lock_guard<std::mutex> lock(mu);
    pumpClips();
}

ClipHandle PetPack::requestClip(const std::string& id) {
    std::lock_guard<std::mutex> lock(mu);
    pumpClips();
    if (auto hit = cache.find(id)) return hit;
    if (!snapshots.count(id) || failed.count(id) ||
        (decoding == id && cancelled && !cancelled->load()) ||
        std::find(pending.begin(), pending.end(), id) != pending.end()) return {};
    if (pending.size() < ClipCache::capacity) pending.push_back(id);
    if (!worker.valid()) pumpClips();
    return {};
}

void PetPack::setActiveClip(const std::string& id) {
    std::lock_guard<std::mutex> lock(mu);
    cache.activate(id);
}

void PetPack::trimCache() {
    std::lock_guard<std::mutex> lock(mu);
    cancelClips();
    cache.trim();
}

int PetPack::cachedClipCount() {
    std::lock_guard<std::mutex> lock(mu);
    return int(cache.size());
}

int PetPack::stretchLimit() const {
    if (croppedFrames.empty()) return -1;
    return croppedFrames.front() - 2;
}

bool PetPack::stretchEnabled() const {
    int lim = stretchLimit();
    return (lim < 0 ? 6 : lim) >= 6;
}

std::string PetPack::stretchNote() const {
    if (croppedFrames.empty()) return "";
    std::ostringstream o;
    o << "伸懶腰第 " << croppedFrames.front() << "–" << croppedFrames.back() << " 格有 " << croppedFrames.size()
      << " 格觸頂，" << (stretchEnabled() ? "僅往返播放完整前段" : "已暫停播放") << "。";
    return o.str();
}

struct LoadedClip::Cache {
    std::mutex mu;
    std::map<int, RgbaImage> full;
    std::vector<int> order;
    std::map<std::tuple<int,int,int,bool>, RgbaImage> display;
    std::vector<std::tuple<int,int,int,bool>> displayOrder;
    size_t displayBytes = 0;
};

static constexpr size_t kDisplayBudget = 64ull * 1024 * 1024;
static constexpr int kFullKeep = 6;

LoadedClip::Cache& LoadedClip::state() const {
    if (!cache) cache = std::make_unique<Cache>();
    return *cache;
}

LoadedClip::LoadedClip() : images{this} {}
LoadedClip::LoadedClip(const LoadedClip& other)
    : spec(other.spec), png(other.png), mask(other.mask), images{this} {}
LoadedClip& LoadedClip::operator=(const LoadedClip& other) {
    if (this == &other) return *this;
    spec = other.spec; png = other.png; mask = other.mask; images.clip = this;
    cache.reset();
    return *this;
}
LoadedClip::LoadedClip(LoadedClip&& other) noexcept
    : spec(std::move(other.spec)), png(std::move(other.png)), mask(std::move(other.mask)),
      images{this}, cache(std::move(other.cache)) {}
LoadedClip& LoadedClip::operator=(LoadedClip&& other) noexcept {
    if (this == &other) return *this;
    spec = std::move(other.spec); png = std::move(other.png); mask = std::move(other.mask);
    cache = std::move(other.cache); images.clip = this;
    return *this;
}
LoadedClip::~LoadedClip() = default;

size_t LoadedClip::FrameList::size() const { return clip ? clip->png.size() : 0; }
const RgbaImage& LoadedClip::FrameList::operator[](size_t index) const { return clip->image(int(index)); }
const RgbaImage& LoadedClip::FrameList::at(size_t index) const { return clip->image(int(index)); }
const RgbaImage& LoadedClip::FrameList::front() const { return clip->image(0); }
const RgbaImage& LoadedClip::FrameList::back() const { return clip->image(int(size() ? size() - 1 : 0)); }
const RgbaImage& LoadedClip::FrameList::iterator::operator*() const { return clip->image(int(index)); }

const std::vector<uint8_t>& LoadedClip::pngBytes(int frame) const {
    static const std::vector<uint8_t> empty;
    if (frame < 0 || size_t(frame) >= png.size()) return empty;
    return png[size_t(frame)];
}

void LoadedClip::setPng(int frame, std::vector<uint8_t> bytes) {
    if (frame < 0 || size_t(frame) >= png.size()) return;
    png[size_t(frame)] = std::move(bytes);
    dropDecoded();
}

void LoadedClip::dropDecoded() const {
    if (!cache) return;
    std::lock_guard<std::mutex> lock(cache->mu);
    cache->full.clear();
    cache->order.clear();
    cache->display.clear();
    cache->displayOrder.clear();
    cache->displayBytes = 0;
}

const RgbaImage& LoadedClip::image(int frame) const {
    static const RgbaImage empty;
    if (frame < 0 || size_t(frame) >= png.size()) return empty;
    auto& st = state();
    std::lock_guard<std::mutex> lock(st.mu);
    auto found = st.full.find(frame);
    if (found != st.full.end()) {
        st.order.erase(std::remove(st.order.begin(), st.order.end(), frame), st.order.end());
        st.order.push_back(frame);
        return found->second;
    }
    RgbaImage decoded;
    if (!decodePng(png[size_t(frame)], decoded) || decoded.w != spec.width || decoded.h != spec.height)
        return empty;
    st.full.emplace(frame, std::move(decoded));
    st.order.push_back(frame);
    while (int(st.order.size()) > kFullKeep) {
        int victim = st.order.front();
        st.order.erase(st.order.begin());
        if (victim != frame) st.full.erase(victim);
    }
    return st.full.find(frame)->second;
}

RgbaImage LoadedClip::displayImage(int frame, int width, int height, bool sharpen) const {
    if (width <= 0 || height <= 0) return image(frame);
    auto key = std::make_tuple(frame, width, height, sharpen);
    auto& st = state();
    {
        std::lock_guard<std::mutex> lock(st.mu);
        auto found = st.display.find(key);
        if (found != st.display.end()) return found->second;
    }
    RgbaImage scaled = FrameScale::toDisplay(image(frame), width, height, sharpen);
    std::lock_guard<std::mutex> lock(st.mu);
    size_t cost = scaled.px.size();
    while (!st.displayOrder.empty() && st.displayBytes + cost > kDisplayBudget) {
        auto victim = st.displayOrder.front();
        st.displayOrder.erase(st.displayOrder.begin());
        auto it = st.display.find(victim);
        if (it != st.display.end()) {
            st.displayBytes -= it->second.px.size();
            st.display.erase(it);
        }
    }
    st.displayBytes += cost;
    st.displayOrder.push_back(key);
    return st.display.emplace(key, std::move(scaled)).first->second;
}

std::vector<RgbaImage> LoadedClip::decodeAll() const {
    std::vector<RgbaImage> all(png.size());
    for (size_t i = 0; i < png.size(); ++i) all[i] = image(int(i));
    return all;
}
