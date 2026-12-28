#include "win_app.hpp"
#include <chrono>

void WinHost::httpGetNote(const std::string& role, const std::string& server, const std::string& uid,
                          const std::string& token, std::function<void(bool, ZZZNote, std::string)> done) {
    startNote(NoteLane::Refresh, role, server, uid, token, std::move(done));
}
void WinHost::httpValidateNote(const std::string& role, const std::string& server, const std::string& uid,
                               const std::string& token, NoteRequests::Done done) {
    startNote(NoteLane::Validate, role, server, uid, token, std::move(done));
}
void WinHost::cancelNoteRefresh() { app->notes.cancel(NoteLane::Refresh); }
void WinHost::cancelNoteValidation() { app->notes.cancel(NoteLane::Validate); }
void WinHost::startNote(NoteLane lane, const std::string& role, const std::string& server,
                        const std::string& uid, const std::string& token, NoteRequests::Done done) {
    const HWND target = app->trayWnd;
    app->notes.start(lane, [role, server, uid, token](const std::atomic<bool>& cancelled) {
        struct Close { void operator()(HINTERNET h) const { WinHttpCloseHandle(h); } };
        using Handle = std::unique_ptr<void, Close>;
        auto failure = [] { return NoteRequests::Result{false, {}, "網路連線失敗"}; };
        std::wstring path = L"/event/game_record_zzz/api/zzz/note?server=" + W(server) + L"&role_id=" + W(role);
        std::wstring agent = W(std::string("Dereqina3D/") + DEREQINA_VERSION);
        Handle ses(WinHttpOpen(agent.c_str(), WINHTTP_ACCESS_TYPE_DEFAULT_PROXY, nullptr, nullptr, 0));
        if (!ses || !WinHttpSetTimeouts(ses.get(), 5000, 5000, 10000, 10000) || cancelled) return failure();
        Handle con(WinHttpConnect(ses.get(), L"sg-act-public-api.hoyolab.com", INTERNET_DEFAULT_HTTPS_PORT, 0));
        if (!con || cancelled) return failure();
        Handle req(WinHttpOpenRequest(con.get(), L"GET", path.c_str(), nullptr, WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, WINHTTP_FLAG_SECURE));
        // Explicitly block HTTP redirects and automatic cookies before sending a credential.
        DWORD disabled = WINHTTP_DISABLE_REDIRECTS | WINHTTP_DISABLE_COOKIES;
        if (!req || !WinHttpSetOption(req.get(), WINHTTP_OPTION_DISABLE_FEATURE, &disabled, sizeof(disabled)))
            return failure();
        std::wstring headers = L"Cookie: ltuid_v2=" + W(uid) + L"; ltoken_v2=" + W(token) +
            L"\r\nx-rpc-client_type: 5\r\nx-rpc-app_version: 1.5.0\r\nx-rpc-language: zh-tw\r\nDS: " + W(hoyolabDS()) +
            L"\r\nOrigin: https://act.hoyolab.com\r\nReferer: https://act.hoyolab.com/\r\n";
        if (!req || cancelled ||
            !WinHttpSendRequest(req.get(), headers.c_str(), DWORD(-1), nullptr, 0, 0, 0) ||
            cancelled || !WinHttpReceiveResponse(req.get(), nullptr)) return failure();
        DWORD status = 0, statusSize = sizeof(status);
        if (!WinHttpQueryHeaders(req.get(), WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
            WINHTTP_HEADER_NAME_BY_INDEX, &status, &statusSize, WINHTTP_NO_HEADER_INDEX)) return failure();
        auto statusError = hoyolabHttpError(status);
        if (!statusError.empty()) return NoteRequests::Result{false, {}, std::move(statusError)};
        std::string body;
        constexpr size_t limit = 1024 * 1024;
        const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(15);
        char chunk[8192];
        while (!cancelled) {
            DWORD got = 0;
            if (!WinHttpReadData(req.get(), chunk, sizeof(chunk), &got)) return failure();
            if (!got) break;
            if (std::chrono::steady_clock::now() >= deadline || got > limit - body.size()) return failure();
            body.append(chunk, got);
        }
        if (cancelled) return failure();
        NoteRequests::Result result;
        result.ok = parseZZZNote(body, result.note, result.error);
        return result;
    }, [target] {
        if (target) PostMessageW(target, WM_NOTE, 0, 0);
    }, std::move(done));
}
