#pragma once
#include "../../shared/energy.hpp"
#include "../../shared/version.hpp"
#include <atomic>
#include <optional>
#include <string>

struct HttpRequest {
    std::string host, path, headers, userAgent;
};

struct HttpResponse {
    bool ok = false;
    unsigned long status = 0;
    std::string body;
};

inline std::optional<HttpRequest> buildHoYoNoteRequest(const std::string& role, const std::string& server,
                                                       const std::string& uid, const std::string& token) {
    auto digits = [](const std::string& value) {
        return !value.empty() && value.find_first_not_of("0123456789") == std::string::npos;
    };
    if (!digits(role) || !digits(uid) || !zzzServerKnown(server) || token.empty()) return std::nullopt;
    for (unsigned char ch : token)
        if (ch <= 0x20 || ch == 0x7f || ch == ';') return std::nullopt;
    return HttpRequest{
        "sg-act-public-api.hoyolab.com",
        "/event/game_record_zzz/api/zzz/note?server=" + server + "&role_id=" + role,
        "Cookie: ltuid_v2=" + uid + "; ltoken_v2=" + token +
        "\r\nx-rpc-client_type: 5\r\nx-rpc-app_version: 1.5.0\r\nx-rpc-language: zh-tw\r\nDS: " + hoyolabDS() +
        "\r\nOrigin: https://act.hoyolab.com\r\nReferer: https://act.hoyolab.com/\r\n",
        "Dereqina3D/" DEREQINA_VERSION
    };
}

HttpResponse winHttpGet(const HttpRequest& request, const std::atomic<bool>& cancelled);
