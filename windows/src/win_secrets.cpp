#include "win_app.hpp"
#include <shlobj.h>
#include <wincred.h>

std::string WinHost::configDir() {
    wchar_t path[MAX_PATH] = {};
    SHGetFolderPathW(nullptr, CSIDL_APPDATA, nullptr, SHGFP_TYPE_CURRENT, path);
    std::wstring dir = std::wstring(path) + L"\\DereqinaPet";
    CreateDirectoryW(dir.c_str(), nullptr);
    CreateDirectoryW((dir + L"\\packs").c_str(), nullptr);
    return U(dir);
}

static std::wstring credTarget(const std::string& account) {
    return L"local.dereqina3d.hoyolab/" + W(account);
}
bool WinHost::secretRead(const std::string& account, std::string& value) {
    PCREDENTIALW cred = nullptr;
    if (!CredReadW(credTarget(account).c_str(), CRED_TYPE_GENERIC, 0, &cred)) return false;
    value.assign(reinterpret_cast<char*>(cred->CredentialBlob), cred->CredentialBlobSize);
    CredFree(cred);
    return true;
}
bool WinHost::secretWrite(const std::string& account, const std::string& value) {
    CREDENTIALW cred{};
    cred.Type = CRED_TYPE_GENERIC;
    auto target = credTarget(account);
    cred.TargetName = const_cast<wchar_t*>(target.c_str());
    cred.CredentialBlobSize = DWORD(value.size());
    cred.CredentialBlob = (LPBYTE)value.data();
    cred.Persist = CRED_PERSIST_LOCAL_MACHINE;
    cred.UserName = const_cast<wchar_t*>(L"hoyolab");
    return CredWriteW(&cred, 0);
}
bool WinHost::secretDelete(const std::string& account, std::string& error) {
    BOOL deleted = CredDeleteW(credTarget(account).c_str(), CRED_TYPE_GENERIC, 0);
    DWORD code = deleted ? ERROR_SUCCESS : GetLastError();
    auto result = Safety::interpretSecretDelete(deleted == TRUE, code == ERROR_NOT_FOUND, "無法刪除登入憑證，請稍後再試。");
    if (!result.ok) {
        error = result.error;
        return false;
    }
    PCREDENTIALW leftover = nullptr;
    if (CredReadW(credTarget(account).c_str(), CRED_TYPE_GENERIC, 0, &leftover)) {
        CredFree(leftover);
        error = "登入憑證仍在認證管理員中，請稍後再試。";
        return false;
    }
    error.clear();
    return true;
}
