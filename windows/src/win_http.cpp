#include "win_http.hpp"
#include "win_util.hpp"
#include <winhttp.h>
#include <chrono>
#include <memory>

HttpResponse winHttpGet(const HttpRequest& request, const std::atomic<bool>& cancelled) {
    struct Close { void operator()(HINTERNET h) const { WinHttpCloseHandle(h); } };
    using Handle = std::unique_ptr<void, Close>;
    const auto agent = W(request.userAgent), host = W(request.host);
    const auto path = W(request.path), headers = W(request.headers);
    if (cancelled || host.empty() || path.empty() || headers.empty() || agent.empty()) return {};
    Handle session(WinHttpOpen(agent.c_str(), WINHTTP_ACCESS_TYPE_DEFAULT_PROXY, nullptr, nullptr, 0));
    if (!session || !WinHttpSetTimeouts(session.get(), 5000, 5000, 10000, 10000) || cancelled) return {};
    Handle con(WinHttpConnect(session.get(), host.c_str(), INTERNET_DEFAULT_HTTPS_PORT, 0));
    if (!con || cancelled) return {};
    Handle req(WinHttpOpenRequest(con.get(), L"GET", path.c_str(), nullptr, WINHTTP_NO_REFERER,
                                  WINHTTP_DEFAULT_ACCEPT_TYPES, WINHTTP_FLAG_SECURE));
    // Never forward credentials through redirects or the system cookie store.
    DWORD disabled = WINHTTP_DISABLE_REDIRECTS | WINHTTP_DISABLE_COOKIES;
    if (!req || !WinHttpSetOption(req.get(), WINHTTP_OPTION_DISABLE_FEATURE, &disabled, sizeof(disabled))) return {};
    if (cancelled || !WinHttpSendRequest(req.get(), headers.c_str(), DWORD(-1), nullptr, 0, 0, 0) ||
        cancelled || !WinHttpReceiveResponse(req.get(), nullptr)) return {};
    DWORD status = 0, size = sizeof(status);
    if (!WinHttpQueryHeaders(req.get(), WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                             WINHTTP_HEADER_NAME_BY_INDEX, &status, &size, WINHTTP_NO_HEADER_INDEX)) return {};
    HttpResponse response{true, status, {}};
    if (status < 200 || status >= 300) return response;

    constexpr size_t limit = 1024 * 1024;
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(15);
    char chunk[8192];
    while (!cancelled && std::chrono::steady_clock::now() < deadline) {
        DWORD got = 0;
        if (!WinHttpReadData(req.get(), chunk, sizeof(chunk), &got) ||
            cancelled || std::chrono::steady_clock::now() >= deadline || got > limit - response.body.size()) return {};
        if (!got) return response;
        response.body.append(chunk, got);
    }
    return {};
}
