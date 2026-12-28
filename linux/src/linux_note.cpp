#include "linux_app.hpp"
#include <curl/curl.h>
#include <libsecret/secret.h>

namespace {
inline const SecretSchema kSchema = {
    "local.dereqina3d.hoyolab", SECRET_SCHEMA_NONE,
    {{"account", SECRET_SCHEMA_ATTRIBUTE_STRING}, {nullptr, SECRET_SCHEMA_ATTRIBUTE_STRING}},
    0, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr};

} // namespace

bool LinuxHost::secretRead(const std::string& account, std::string& value) {
    GError* err = nullptr;
    gchar* pw = secret_password_lookup_sync(&kSchema, nullptr, &err, "account", account.c_str(), nullptr);
    if (err) { g_error_free(err); return false; }
    if (!pw) return false;
    value = pw;
    secret_password_free(pw);
    return true;
}
bool LinuxHost::secretWrite(const std::string& account, const std::string& value) {
    GError* err = nullptr;
    gboolean ok = secret_password_store_sync(&kSchema, SECRET_COLLECTION_DEFAULT, "Dereqina HoYoLAB",
                                             value.c_str(), nullptr, &err, "account", account.c_str(), nullptr);
    if (err) { g_error_free(err); return false; }
    return ok;
}
bool LinuxHost::secretDelete(const std::string& account, std::string& error) {
    GError* err = nullptr;
    gboolean ok = secret_password_clear_sync(&kSchema, nullptr, &err, "account", account.c_str(), nullptr);
    if (err) {
        error = err->message ? err->message : "無法刪除登入憑證，請稍後再試。";
        if (Safety::looksSensitive(error)) error = "無法刪除登入憑證，請稍後再試。";
        g_error_free(err);
        return false;
    }
    (void)ok;  // Secret Service treats a missing item as a successful clear.
    GError* verifyErr = nullptr;
    gchar* leftover = secret_password_lookup_sync(&kSchema, nullptr, &verifyErr, "account", account.c_str(), nullptr);
    if (verifyErr) {
        error = verifyErr->message ? verifyErr->message : "無法確認登入憑證已刪除，請稍後再試。";
        if (Safety::looksSensitive(error)) error = "無法確認登入憑證已刪除，請稍後再試。";
        g_error_free(verifyErr);
        if (leftover) secret_password_free(leftover);
        return false;
    }
    if (leftover) {
        secret_password_free(leftover);
        error = "登入憑證仍在密鑰庫中，請稍後再試。";
        return false;
    }
    error.clear();
    return true;
}

void LinuxHost::httpGetNote(const std::string& role, const std::string& server, const std::string& uid,
                            const std::string& token, NoteRequests::Done done) {
    startNote(NoteLane::Refresh, role, server, uid, token, std::move(done));
}
void LinuxHost::httpValidateNote(const std::string& role, const std::string& server, const std::string& uid,
                                 const std::string& token, NoteRequests::Done done) {
    startNote(NoteLane::Validate, role, server, uid, token, std::move(done));
}
void LinuxHost::cancelNoteRefresh() { app->notes.cancel(NoteLane::Refresh); }
void LinuxHost::cancelNoteValidation() { app->notes.cancel(NoteLane::Validate); }

void LinuxHost::startNote(NoteLane lane, const std::string& role, const std::string& server, const std::string& uid,
                          const std::string& token, NoteRequests::Done done) {
    app->notes.start(lane, [role, server, uid, token](const std::atomic<bool>& cancelled) {
        using R = NoteRequests::Result;
        std::unique_ptr<CURL, decltype(&curl_easy_cleanup)> c(curl_easy_init(), curl_easy_cleanup);
        if (!c || cancelled) return R{false, {}, "網路連線失敗"};
        std::string url = "https://sg-act-public-api.hoyolab.com/event/game_record_zzz/api/zzz/note?server=" + server + "&role_id=" + role;
        std::string body;
        auto write = +[](char* p, size_t s, size_t n, void* u) -> size_t {
            auto& out = *static_cast<std::string*>(u);
            constexpr size_t limit = 1024 * 1024;
            if (n && s > (limit - out.size()) / n) return 0;
            out.append(p, s * n);
            return s * n;
        };
        auto progress = +[](void* data, curl_off_t, curl_off_t, curl_off_t, curl_off_t) -> int {
            return *static_cast<const std::atomic<bool>*>(data) ? 1 : 0;
        };
        curl_slist* hdr = nullptr;
        std::string cookie = "Cookie: ltuid_v2=" + uid + "; ltoken_v2=" + token;
        std::string ds = "DS: " + hoyolabDS();
        for (const char* h : {cookie.c_str(), "x-rpc-client_type: 5", "x-rpc-app_version: 1.5.0",
                             "x-rpc-language: zh-tw", ds.c_str(), "Origin: https://act.hoyolab.com",
                             "Referer: https://act.hoyolab.com/"}) {
            auto* next = curl_slist_append(hdr, h);
            if (!next) { curl_slist_free_all(hdr); return R{false, {}, "網路連線失敗"}; }
            hdr = next;
        }
        std::unique_ptr<curl_slist, decltype(&curl_slist_free_all)> headers(hdr, curl_slist_free_all);
        curl_easy_setopt(c.get(), CURLOPT_URL, url.c_str());
        // Never follow a redirect with a manually supplied Cookie; keep TLS verification enabled.
        if (curl_easy_setopt(c.get(), CURLOPT_FOLLOWLOCATION, 0L) != CURLE_OK ||
            curl_easy_setopt(c.get(), CURLOPT_SSL_VERIFYPEER, 1L) != CURLE_OK ||
            curl_easy_setopt(c.get(), CURLOPT_SSL_VERIFYHOST, 2L) != CURLE_OK)
            return R{false, {}, "網路連線失敗"};
        curl_easy_setopt(c.get(), CURLOPT_HTTPHEADER, headers.get());
        curl_easy_setopt(c.get(), CURLOPT_WRITEFUNCTION, write);
        curl_easy_setopt(c.get(), CURLOPT_WRITEDATA, &body);
        curl_easy_setopt(c.get(), CURLOPT_TIMEOUT, 15L);
        curl_easy_setopt(c.get(), CURLOPT_NOSIGNAL, 1L);
        curl_easy_setopt(c.get(), CURLOPT_NOPROGRESS, 0L);
        curl_easy_setopt(c.get(), CURLOPT_XFERINFOFUNCTION, progress);
        curl_easy_setopt(c.get(), CURLOPT_XFERINFODATA, &cancelled);
        CURLcode rc = curl_easy_perform(c.get());
        R result;
        long status = 0;
        if (rc == CURLE_OK && !cancelled &&
            curl_easy_getinfo(c.get(), CURLINFO_RESPONSE_CODE, &status) == CURLE_OK) {
            result.error = hoyolabHttpError(status);
            if (result.error.empty()) result.ok = parseZZZNote(body, result.note, result.error);
        } else result.error = "網路連線失敗";
        return result;
    }, {}, std::move(done)); // the always-on activity timer drains both lanes
}
