#include "win_app.hpp"
#include "win_http.hpp"

void WinHost::httpGetNote(const std::string& role, const std::string& server, const std::string& uid,
                          const std::string& token, NoteRequests::Done done) {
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
        const auto request = buildHoYoNoteRequest(role, server, uid, token);
        if (!request || cancelled) return NoteRequests::Result{false, {}, "無效的連動請求"};
        auto response = winHttpGet(*request, cancelled);
        if (!response.ok || cancelled) return NoteRequests::Result{false, {}, "網路連線失敗"};
        auto error = hoyolabHttpError(response.status);
        if (!error.empty()) return NoteRequests::Result{false, {}, std::move(error)};
        NoteRequests::Result result;
        result.ok = parseZZZNote(response.body, result.note, result.error);
        return result;
    }, [target] {
        if (target) PostMessageW(target, WM_NOTE, 0, 0);
    }, std::move(done));
}
