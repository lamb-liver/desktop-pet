#pragma once
#include "physics.hpp"
#include "body_scale.h"
#include "clip_cache.hpp"
#include "speech_policy.hpp"
#include "release_pose.hpp"
#include "contact_clock.hpp"
#include <optional>
#include <cstdint>
#include <map>
#include <memory>
#include <mutex>
#include <future>
#include <deque>
#include <atomic>
#include <string>
#include <vector>

struct PackClipSpec {
    std::string id, file, maskFile;
    int frames = 0;
    double fps = 15;
    bool loop = false, seated = false;
    double angle = 0;
    int width = 0, height = 0, maskWidth = 0, maskHeight = 0;
    std::vector<std::string> frameFiles;
    int windGroups = 1;
    int windPeriod() const { return frames / windGroups; }
};

struct PackManifest {
    PetBodyScale body{};
    double walkSourceSpeedPxPerSecond = 0;
    PetExtent extent(int pt, double dpi = 1) const {
        return petExtent(body, frameWidth, frameHeight, pt, dpi);
    }
    double soleXFrac() const { return body.heightCm > 0 && frameWidth > 0 ? body.soleX/frameWidth : .5; }
    std::string schema, label, physicsMode;
    double fps = 15;
    int canonicalPt = 144;
    std::vector<int> sizesPt;
    int frameWidth = 288, frameHeight = 312, maskWidth = 144, maskHeight = 156;
    uint8_t alphaThreshold = 24;
    double footYFrac = 0.0321, seatYFrac = 0.3158, sitXFrac = 0.48;
    std::vector<PackClipSpec> clips;
};

struct CharacterZone {
    std::string name;
    double standMinY = 0, standMaxY = 1;
    double seatMinY = 0, seatMaxY = 1;
    double minX = 0, maxX = 1;
    std::string action = "click";
    std::string dialogue;
    double seatMinX = -1, seatMaxX = -1;
};

struct RgbaImage {
    int w = 0, h = 0;
    std::vector<uint8_t> px; // RGBA
};

struct LoadedClip {
    PackClipSpec spec;
    std::vector<std::vector<uint8_t>> png;
    std::vector<uint8_t> mask;
    LoadedClip();
    LoadedClip(const LoadedClip& other);
    LoadedClip& operator=(const LoadedClip& other);
    LoadedClip(LoadedClip&& other) noexcept;
    LoadedClip& operator=(LoadedClip&& other) noexcept;
    ~LoadedClip();

    struct FrameList {
        const LoadedClip* clip = nullptr;
        size_t size() const;
        bool empty() const { return size() == 0; }
        const RgbaImage& operator[](size_t index) const;
        const RgbaImage& at(size_t index) const;
        const RgbaImage& front() const;
        const RgbaImage& back() const;
        struct iterator {
            const LoadedClip* clip = nullptr;
            size_t index = 0;
            const RgbaImage& operator*() const;
            iterator& operator++() { ++index; return *this; }
            bool operator!=(const iterator& other) const { return index != other.index || clip != other.clip; }
        };
        iterator begin() const { return {clip, 0}; }
        iterator end() const { return {clip, size()}; }
    };
    FrameList images{this};

    const std::vector<uint8_t>& pngBytes(int frame) const;
    void setPng(int frame, std::vector<uint8_t> bytes);
    const RgbaImage& image(int frame) const;
    RgbaImage displayImage(int frame, int width, int height, bool sharpen) const;
    std::vector<RgbaImage> decodeAll() const;
    void dropDecoded() const;
    bool opaque(int frame, double normX, double normYFromBottom, bool flippedX, uint8_t threshold) const;
    double alpha(int frame, double x, double yFromBottom, bool flipped) const;

private:
    struct Cache;
    mutable std::unique_ptr<Cache> cache;
    Cache& state() const;
};

class PetPack {
public:
    std::string rootURL;
    std::string extrasURL;
    PackManifest manifest;
    std::string characterId = "dereqina";
    std::string characterName = "德蕾琪娜";
    std::string characterVersion;
    HitZones hitZones;
    std::vector<CharacterZone> characterZones;
    std::string packDialogue, dialogueWarning, assetWarning;
    SpeechPolicy speech;
    static constexpr int maxCachedClips = ClipCache::capacity;
    bool hasPoses = false;
    bool externalGrab = false;
    bool hasDragWind() const { return hasClip("wind"); }
    bool hasHeldClips() const { return hasDragWind() || hasClip("wriggle"); }
    std::string error;
    std::vector<int> croppedFrames;
    int specCount() const { return int(snapshots.size()); }
    std::vector<std::string> declaredClipIDs() const {
        std::vector<std::string> ids;
        for (const auto& item : snapshots) ids.push_back(item.first);
        return ids;
    }
    bool matchesGait(const char* id, int frames, bool loop) const {
        auto it=snapshots.find(id);
        if (it==snapshots.end()) return false;
        const auto& spec=it->second->spec;
        return spec.frames==frames && spec.loop==loop && spec.fps==15;
    }
    const PackClipSpec* clipSpec(const std::string& id) const {
        auto it = snapshots.find(id);
        return it == snapshots.end() ? nullptr : &it->second->spec;
    }
    bool hasRightGait() const { return hasClip("rightstart") && hasClip("rightwalk") && hasClip("rightstop"); }
    bool hasClip(const std::string& id) const { return snapshots.count(id) != 0; }
    std::string clipSourceDigest(const std::vector<std::string>& ids) const;
    std::optional<Gait::Profile> gaitContact;
    ClipHandle flightBridgeFor(const std::string& source, int phase);
    ReleasePoseOffset releasePoseFor(const std::string& clip, int phase) const;
    int cachedClipCount();
    int stretchLimit() const;
    bool stretchEnabled() const;
    std::string stretchNote() const;

    bool load(const std::string& packDir, const std::string& extrasDir);
    void adopt(PetPack& other);
    ClipHandle acquire(const std::string& id);
    // Short-lived borrowed view; use acquire across another lookup or trim.
    const LoadedClip& clip(const std::string& id) { return *acquire(id); }
    // Input handlers never wait for a cold clip. Publish results on the owner thread.
    ClipHandle requestClip(const std::string& id);
    void pollClips();
    void setActiveClip(const std::string& id);
    void trimCache();

    struct Snapshot {
        PackClipSpec spec;
        std::vector<std::vector<uint8_t>> frames;
        std::vector<uint8_t> compressedMask;
        std::vector<int> cropped;
    };

private:
    void resetForLoad(const std::string& packDir);
    bool loadCharacterMetadata(std::string& characterText, bool& calibrated);
    void loadDialogue();
    bool loadBaseClips(size_t manifestBytes);
    bool loadExtras(const std::string& extrasDir, const std::vector<uint8_t>& manBytes,
                    std::string& extraManifestText);
    void loadCalibrations(const std::string& text, const std::string& extraManifestText,
                          const std::string& characterText);
    bool prepareIdle(bool calibrated);
    void warn(const std::string& note);

    std::map<std::string, std::shared_ptr<const Snapshot>> snapshots;
    std::deque<std::string> pending;
    std::string decoding;
    std::shared_ptr<std::atomic_bool> cancelled;
    std::future<ClipHandle> worker;
    void cancelClips();
    void pumpClips();
    static bool decodeSnapshot(const Snapshot&, LoadedClip&, const std::atomic_bool* stop = nullptr);
    std::map<std::string,std::vector<ReleasePoseOffset>> releasePoses;
    bool loadReleasePoses(const std::string& root);
    struct FlightRoute { int prefix; std::vector<std::pair<std::string,int>> phases; };
    std::map<std::string, FlightRoute> flightRoutes;
    bool loadFlightRoutes(const std::string& manifestText);
    bool loadGaitContact(const std::string& characterText);
    ClipCache cache;
    std::map<std::string, bool> failed;
    std::mutex mu;
    bool decodeInto(const std::string& id, LoadedClip& out);
};

inline const CharacterZone* matchCharacterZone(double x, double y, bool seated, const std::vector<CharacterZone>& zones) {
    for (const auto& zone : zones) {
        double y0 = seated ? zone.seatMinY : zone.standMinY;
        double y1 = seated ? zone.seatMaxY : zone.standMaxY;
        double x0 = seated && zone.seatMinX >= 0 ? zone.seatMinX : zone.minX;
        double x1 = seated && zone.seatMaxX >= 0 ? zone.seatMaxX : zone.maxX;
        if (y + 1e-12 >= y0 && y - 1e-12 <= y1 && x + 1e-12 >= x0 && x - 1e-12 <= x1)
            return &zone;
    }
    return nullptr;
}

inline bool faceContains(double x, double y, bool seated, double width, double height) {
    const double pad = clampd((144 - width) / 12, 0, 3);
    const double dx = pad / std::max(1.0, width), dy = pad / std::max(1.0, height);
    return x >= (seated ? .33 : .44) - dx && x <= (seated ? .42 : .56) + dx &&
           y >= (seated ? .63 : .80) - dy &&
           y <= std::min((seated ? .71 : .875) + dy, seated ? .729 : .899);
}

inline PetTouch touchPack(double x, double y, bool seated, const PetPack& pack) {
    if (!pack.characterZones.empty()) {
        if (auto* zone = matchCharacterZone(x, y, seated, pack.characterZones))
            return zone->action == "headPat" ? PetTouch::Head : touchFromName(zone->name);
        return PetTouch::Coat;
    }
    return touchZone(x, y, seated, pack.hitZones);
}

// Head gestures obey explicit pack actions, not the display name of a zone.
inline bool headPatPack(double x, double y, bool seated, const PetPack& pack) {
    if (!pack.characterZones.empty()) {
        auto* zone = matchCharacterZone(x, y, seated, pack.characterZones);
        return zone && zone->action == "headPat";
    }
    return headPatZone(touchZone(x, y, seated, pack.hitZones));
}

// Explicit zone clips are optional. A body tap is an acknowledgement,
// not a request for a full greeting animation.
inline std::string tapAction(PetTouch zone, bool seated, const PetPack& pack) {
    if (seated) {
        const char* id = (zone == PetTouch::LeftShoe || zone == PetTouch::RightShoe) ? "swing" : "seatpat";
        return pack.hasClip(id) ? id : "";
    }
    if (zone == PetTouch::Coat) return {};
    const char* id = touchReply(zone);
    if (pack.hasClip(id)) return id;
    if (std::string(id)=="nuzzle" && pack.hasPoses && pack.hasClip("look")) return "look";
    return "";
}

inline const char* tapGlyph(PetTouch zone) {
    switch (zone) {
    case PetTouch::LeftShoe: case PetTouch::RightShoe: return "!";
    case PetTouch::Head: case PetTouch::Beret: case PetTouch::Shoulder: return "✦";
    case PetTouch::Coat: return "♪";
    }
    return "♪";
}

inline std::string touchDialogueKey(double x, double y, bool seated, const PetPack& pack) {
    if (!pack.characterZones.empty()) {
        if (auto* zone = matchCharacterZone(x, y, seated, pack.characterZones))
            return zone->dialogue.empty() ? zone->name : zone->dialogue;
        return "coat";
    }
    switch (touchZone(x, y, seated, pack.hitZones)) {
    case PetTouch::Head: return "head";
    case PetTouch::Beret: return "beret";
    case PetTouch::Shoulder: return "shoulder";
    case PetTouch::LeftShoe: return "leftShoe";
    case PetTouch::RightShoe: return "rightShoe";
    case PetTouch::Coat: return "coat";
    }
    return "coat";
}
