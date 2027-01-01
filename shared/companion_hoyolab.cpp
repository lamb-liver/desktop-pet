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
    if (!pet.hoyolab.bundledCredentials)
        return host->secretRead("ltuid_v2", uid) && host->secretRead("ltoken_v2", token);
    std::string raw;
    if (!host->secretRead(credentialBundle, raw)) return false;
    try {
        auto j = parseJson(raw);
        // Never send credentials belonging to a different saved account.
        if (j.str("role") != pet.hoyolab.role || j.str("server") != pet.hoyolabServer) return false;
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
                hoyolab.fetching = false;
                hoyolab.linked = true;
                hoyolab.bundledCredentials = true;
                hoyolab.role = role;
                hoyolabServer = selectedServer;
                hoyolab.error.clear();
                hoyolab.offline = hoyolab.authExpired = false;
                const double fetchedAt = host->unixNow();
                hoyolab.nextPoll = fetchedAt + 600;
                hoyolab.energy = EnergySnapshot{role, selectedServer, note.current, note.max, note.restore, fetchedAt};
                hoyolab.announcedFull = false;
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

std::string Companion::maskedRole() const { return Safety::maskUID(hoyolab.role); }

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
    // Retain both request epochs so late callbacks cannot revive this account.
    hoyolab = {};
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
        hoyolab.error = deletionError.empty() ? "無法刪除登入憑證，請稍後再試。" : deletionError;
        hoyolabLinkStatus = hoyolab.error;
        return false;
    }
    return true;
}

void Companion::refreshHoYoLAB(bool force) {
    if (host) refreshHoYoLABAt(force, host->unixNow());
}

void Companion::refreshHoYoLABAt(bool force, double now) {
    if (!hoyolab.linked || hoyolab.fetching) return;
    if (!force && now < hoyolab.nextPoll) return;
    hoyolab.nextPoll = now + 600;
    std::string uid, token;
    if (!readCredentials(*this, uid, token)) {
        hoyolab.authExpired = true;
        hoyolab.offline = false;
        hoyolab.error = "找不到有效的登入憑證，請重新連動 HoYoLAB。";
        return;
    }
    hoyolab.fetching = true;
    int ticket = hoyolabEpoch;
    host->httpGetNote(hoyolab.role, hoyolabServer, uid, token, [this, ticket](bool ok, ZZZNote note, std::string err) {
        if (Safety::staleHoYoLABResponse(ticket, hoyolabEpoch, hoyolab.linked)) return;
        hoyolab.fetching = false;
        if (!ok) {
            hoyolab.error = err;
            hoyolab.authExpired = err.find("登入") != std::string::npos || err.find("憑證") != std::string::npos;
            hoyolab.offline = !hoyolab.authExpired;
            return;
        }
        hoyolab.error.clear();
        hoyolab.offline = false;
        hoyolab.authExpired = false;
        EnergySnapshot snap;
        snap.role = hoyolab.role;
        snap.server = hoyolabServer;
        snap.current = note.current;
        snap.max = note.max;
        snap.restore = note.restore;
        snap.fetchedAt = host->unixNow();
        hoyolab.energy = snap;
        savePrefs();
    });
}

Polish::EnergyFreshness Companion::energyFreshness() const {
    return energyFreshnessAt(host ? host->unixNow() : 0);
}

Polish::EnergyFreshness Companion::energyFreshnessAt(double now) const {
    return Polish::classifyFreshness(hoyolab.linked, hoyolab.fetching, hoyolab.energy.has_value(), hoyolab.authExpired,
                                     hoyolab.offline, hoyolab.energy ? hoyolab.energy->fetchedAt : 0, now);
}

std::string Companion::energyFreshnessLine() const {
    return Polish::freshnessText(energyFreshness(), hoyolab.energy ? hoyolab.energy->fetchedAt : 0);
}

std::string Companion::hoyolabStatus(bool compact) const {
    if (!hoyolab.linked) return "尚未連動 HoYoLAB";
    if (!hoyolab.energy) return hoyolab.error.empty() ? "正在讀取 HoYoLAB…" : hoyolab.error;
    auto live = hoyolab.energy->live(host ? host->unixNow() : hoyolab.energy->fetchedAt);
    batteryFrac = double(live.current) / std::max(1, live.max);
    std::ostringstream o;
    o << "電量 " << live.current << "/" << live.max;
    auto freshness = energyFreshness();
    if (Polish::mayAnnounceFull(*hoyolab.energy, host->unixNow(), freshness, false))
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
