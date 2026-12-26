#include "companion.hpp"
#include "energy.hpp"
#include "polish.hpp"
#include "safety.hpp"
#include <sstream>

namespace {
constexpr const char* credentialBundle = "credentials.v1";

std::string encodeCredentials(const std::string& role, const std::string& server,
                              const std::string& uid, const std::string& token) {
    return "{\"role\":" + jsonEscape(role) + ",\"server\":" + jsonEscape(server) +
        ",\"uid\":" + jsonEscape(uid) + ",\"token\":" + jsonEscape(token) + "}";
}

bool readCredentials(Companion& pet, std::string& uid, std::string& token) {
    auto* host = pet.host;
    if (!pet.hoyolabBundledCredentials)
        return host->secretRead("ltuid_v2", uid) && host->secretRead("ltoken_v2", token);
    std::string raw;
    if (!host->secretRead(credentialBundle, raw)) return false;
    try {
        auto j = parseJson(raw);
        // Never send credentials belonging to a different saved account.
        if (j.str("role") != pet.hoyolabRole || j.str("server") != pet.hoyolabServer) return false;
        uid = j.str("uid");
        token = j.str("token");
        return !uid.empty() && !token.empty();
    } catch (...) { return false; }
}
}

bool Companion::linkHoYoLAB(const std::string& role, const std::string& server, const std::string& id, const std::string& token) {
    std::string uid, secret;
    if (!host || role.empty() || role.find_first_not_of("0123456789") != std::string::npos ||
        !hoyolabCredentials(id, token, uid, secret)) return false;
    auto selectedServer = zzzSavedServer(server);
    int ticket = ++hoyolabLinkEpoch;
    hoyolabLinkPending = true;
    hoyolabLinkStatus = "正在驗證新的 HoYoLAB 連動…";
    // No saved credentials, account preferences or live snapshot are changed until
    // this particular request is verified. A later attempt or unlink supersedes it.
    host->httpValidateNote(role, selectedServer, uid, secret,
        [this, ticket, role, selectedServer, uid, secret](bool ok, ZZZNote note, std::string) {
            if (ticket != hoyolabLinkEpoch) return;
            hoyolabLinkPending = false;
            if (!ok) {
                hoyolabLinkStatus = "HoYoLAB 驗證失敗；請檢查 UID、伺服器、憑證與網路。原連動未變更。";
            } else if (!host->secretWrite(credentialBundle, encodeCredentials(role, selectedServer, uid, secret))) {
                hoyolabLinkStatus = "無法儲存 HoYoLAB 憑證；原連動未變更。";
            } else {
                ++hoyolabEpoch;
                host->cancelNoteRefresh();
                fetching = false;
                hoyolabLinked = true;
                hoyolabBundledCredentials = true;
                hoyolabRole = role;
                hoyolabServer = selectedServer;
                hoyolabError.clear();
                energyOffline = energyAuthExpired = false;
                lastEnergyOkAt = host->unixNow();
                nextPoll = lastEnergyOkAt + 600;
                energy = EnergySnapshot{role, selectedServer, note.current, note.max, note.restore, lastEnergyOkAt};
                wasFull.reset();
                energyAnnouncedFull = false;
                savePrefs();
                // Migration: the new record replaces the two old entries in one
                // vault write. Old clients can still relink using their own forms.
                std::string ignored;
                bool removedUid = host->secretDelete("ltuid_v2", ignored);
                bool removedToken = host->secretDelete("ltoken_v2", ignored);
                hoyolabLinkStatus = removedUid && removedToken ? "HoYoLAB 連動已驗證並儲存。"
                    : "HoYoLAB 連動已更新，但舊憑證未完全移除；解除連動時會再試。";
            }
            host->showHint(hoyolabLinkStatus, "info", 5, false, 1);
        });
    return true;
}

std::string Companion::maskedRole() const { return Safety::maskUID(hoyolabRole); }

void Companion::cancelHoYoLABLink() {
    ++hoyolabLinkEpoch;
    hoyolabLinkPending = false;
    hoyolabLinkStatus.clear();
    if (host) host->cancelNoteValidation();
}

bool Companion::unlinkHoYoLAB() {
    hoyolabEpoch += 1;
    cancelHoYoLABLink();
    if (host) host->cancelNoteRefresh();
    hoyolabBundledCredentials = false;
    fetching = false;
    nextPoll = 0;
    hoyolabLinked = false;
    hoyolabRole.clear();
    energy.reset();
    wasFull.reset();
    hoyolabError.clear();
    std::string deletionError;
    bool allDeleted = true;
    for (const char* key : {"ltuid_v2", "ltoken_v2", credentialBundle}) {
        std::string err, leftover;
        bool removed = host && host->secretDelete(key, err);
        bool stillPresent = host && host->secretRead(key, leftover);
        if (!removed || stillPresent) {
            allDeleted = false;
            if (deletionError.empty()) deletionError = err;
        }
    }
    prefs.remove("pet.hoyolab.snapshot.v2");
    savePrefs();
    if (!allDeleted) {
        hoyolabError = deletionError.empty() ? "無法刪除登入憑證，請稍後再試。" : deletionError;
        hoyolabLinkStatus = hoyolabError;
        return false;
    }
    return true;
}

void Companion::refreshHoYoLAB(bool force) {
    if (!hoyolabLinked || fetching) return;
    double now = host->unixNow();
    if (!force && now < nextPoll) return;
    nextPoll = now + 600;
    std::string uid, token;
    if (!readCredentials(*this, uid, token)) {
        hoyolabError = "找不到有效的登入憑證，請重新連動 HoYoLAB。";
        return;
    }
    fetching = true;
    int ticket = hoyolabEpoch;
    host->httpGetNote(hoyolabRole, hoyolabServer, uid, token, [this, ticket](bool ok, ZZZNote note, std::string err) {
        if (Safety::staleHoYoLABResponse(ticket, hoyolabEpoch, hoyolabLinked)) return;
        fetching = false;
        if (!ok) {
            hoyolabError = err;
            energyOffline = err.find("登入") == std::string::npos;
            energyAuthExpired = err.find("登入") != std::string::npos || err.find("憑證") != std::string::npos;
            return;
        }
        hoyolabError.clear();
        energyOffline = false;
        energyAuthExpired = false;
        lastEnergyOkAt = host->unixNow();
        EnergySnapshot snap;
        snap.role = hoyolabRole;
        snap.server = hoyolabServer;
        snap.current = note.current;
        snap.max = note.max;
        snap.restore = note.restore;
        snap.fetchedAt = host->unixNow();
        energy = snap;
        savePrefs();
    });
}

Polish::EnergyFreshness Companion::energyFreshness() const {
    double now = host ? host->unixNow() : 0;
    return Polish::classifyFreshness(hoyolabLinked, fetching, energy.has_value(), energyAuthExpired,
                                     energyOffline, energy ? energy->fetchedAt : 0, now);
}

std::string Companion::energyFreshnessLine() const {
    return Polish::freshnessText(energyFreshness(), energy ? energy->fetchedAt : 0);
}

std::string Companion::hoyolabStatus(bool compact) const {
    if (!hoyolabLinked) return "尚未連動 HoYoLAB";
    if (!energy) return hoyolabError.empty() ? "正在讀取 HoYoLAB…" : hoyolabError;
    auto live = energy->live(host ? host->unixNow() : energy->fetchedAt);
    batteryFrac = double(live.current) / std::max(1, live.max);
    std::ostringstream o;
    o << "電量 " << live.current << "/" << live.max;
    auto freshness = energyFreshness();
    bool confirmedFull = live.current >= live.max &&
        (Polish::snapshotConfirmedFull(*energy) || freshness == Polish::EnergyFreshness::Synced);
    if (confirmedFull && freshness != Polish::EnergyFreshness::Offline && freshness != Polish::EnergyFreshness::Stale)
        o << " · 已回滿";
    else if (live.current >= live.max) o << " · 推算已滿，待同步確認";
    else if (!live.secondsToFull) o << " · 回滿時間未知";
    else {
        int m = (*live.secondsToFull + 59) / 60;
        o << " · 約 " << m << " 分後滿";
    }
    o << " · " << energyFreshnessLine();
    if (!compact) o << " · " << zzzServerTitle(hoyolabServer);
    return o.str();
}
