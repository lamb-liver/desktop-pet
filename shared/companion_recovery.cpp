#include "companion.hpp"
#include "motion.hpp"
#include "physics.hpp"
#include "shield.hpp"
#include "version.hpp"
#include <cmath>
#include <sstream>

std::string Companion::selfTest() {
    std::ostringstream o;
    o << (pack.stretchLimit() < 0 ? "stretch: 完整播放" : pack.stretchNote()) << "\n";
    if (pack.specCount() < 12) return "ERROR: Expected >= 12 clip specs\n";
    if (pack.cachedClipCount() != 1) return "ERROR: Expected lazy init with only idle cached\n";
    const LoadedClip& idle = pack.clip("idle");
    if (idle.images.empty()) return "ERROR: idle frames empty\n";
    if (idle.opaque(0, 0.01, 0.99, false, pack.manifest.alphaThreshold)) return "ERROR: Top-left corner should be transparent\n";
    if (!idle.opaque(0, 0.50, 0.50, false, pack.manifest.alphaThreshold)) return "ERROR: Center should be opaque\n";
    Rect d0{0, 0, 1920, 1080}, d1{1920, 0, 1920, 1080};
    ActivityWindow game;
    game.pid = 99; game.bounds = d0; game.opaque = true; game.game = true; game.id = 1; game.onScreen = true;
    auto hidden = GameShield::destination(99, true, {game}, {d0}, {true}, 0);
    auto rest = GameShield::destination(99, true, {game}, {d0, d1}, {true, true}, 0);
    auto normal = GameShield::destination(10, false, {}, {d0}, {true}, 0);
    if (hidden.kind != GameShield::Destination::Hidden) return "ERROR: single display game should hide\n";
    if (rest.kind != GameShield::Destination::Rest || rest.index != 1) return "ERROR: dual display should rest\n";
    if (normal.kind != GameShield::Destination::Normal) return "ERROR: idle desktop should be normal\n";
    for (int w : {108, 144, 180, 216}) {
        double h = pack.manifest.extent(w).height;
        Rect box{100, 200, 800, 500};
        double originY = box.maxY() - h * pack.manifest.seatYFrac;
        double seatY = originY + h * pack.manifest.seatYFrac;
        if (std::abs(seatY - box.maxY()) > 1e-4) return "ERROR: seatYFrac alignment error\n";
    }
    EnergySnapshot snap{"1", "prod_gf_jp", 80, 240, 160 * 360, 0};
    auto live = snap.live(0);
    if (live.current != 80) return "ERROR: energy interpolation\n";
    for (const auto& id : pack.declaredClipIDs()) {
        const auto& decoded = pack.clip(id);
        if (decoded.spec.id != id || decoded.images.size() != size_t(decoded.spec.frames))
            return "ERROR: Declared clip did not decode as requested: " + id + "\n";
        if (pack.cachedClipCount() > pack.maxCachedClips) return "ERROR: LRU cache exceeded cap\n";
    }
    o << "PASS every declared clip decoded without fallback: " << pack.specCount() << "\n";
    if (walkEaseFactor(0.04, 2) >= 0.25) return "ERROR: walk ease-in\n";
    if (stridePlaybackRate(25.3, 50.6) < 0.48 || stridePlaybackRate(25.3, 50.6) > 0.52) return "ERROR: stride rate\n";
    Gait::Turn turn{100, true};
    if (turn.ready(0.05) || !turn.ready(0.20) || !turn.left) return "ERROR: turn gate\n";
    GazeHysteresis gaze;
    if (gaze.observe(0.02) != 0 || gaze.observe(-0.2) != -1 || gaze.observe(-0.02) != -1) return "ERROR: gaze hysteresis\n";
    LandingSquash sq;
    sq.impact(640, 1);
    if (sq.scaleY >= 0.97) return "ERROR: landing squash\n";
    DragSway sw;
    for (int i = 0; i < 20; i++) sw.advance(900, 1.0 / 60.0, true, 1);
    if (std::abs(sw.angle) <= 2 || std::abs(sw.angle) > 11.01) return "ERROR: drag sway\n";
    o << "PASS DesktopPet standalone self-test (specs=" << pack.specCount()
      << ", cached=" << pack.cachedClipCount() << "/" << pack.maxCachedClips
      << ", seatYFrac=" << pack.manifest.seatYFrac << ", footYFrac=" << pack.manifest.footYFrac
      << ", version=" << DEREQINA_VERSION << ")\n";
    return o.str();
}

std::string Companion::advertisedPassShortcut() const { return Safety::advertisedLabel(passHotkey); }

std::string Companion::hideReason() const {
    if (snoozeUntil) return "手動收起中";
    if (shielded && *shielded) return "遊戲或全螢幕避讓中，結束後會自動恢復";
    if (refuge) return "目前在安全副螢幕休息，原螢幕仍在避讓，互動暫停；可前往桌面設定";
    return "";
}

std::string Companion::passReason() const {
    if (lockClickThrough) return "手動持續穿透";
    if (temporaryUntil && host && host->unixNow() < *temporaryUntil) return "暫時穿透尚未結束";
    return "";
}

std::string Companion::recoverySummary() const {
    Safety::RecoveryState state;
    state.hidden = !interactive();
    state.clickThrough = passThrough();
    state.hoverOff = !hoverChrome;
    state.autoAvoidance = ((shielded && *shielded) || refuge.has_value()) && !snoozeUntil;
    state.hideReason = hideReason();
    state.passReason = passReason();
    auto summary = Safety::recoverySummary(state);
    if (host && !reminderKind.empty() && reminderFireAt <= host->unixNow() && !interactive())
        summary += "；有到期提醒，等待角色恢復顯示";
    return summary;
}

bool Companion::recoverShowCharacter() {
    if (!host) return false;
    if (snoozeUntil) snoozeUntil.reset();
    refreshActivity(true);
    if (shielded && *shielded) return false;
    host->setVisible(true);
    host->place(position);
    return interactive();
}

bool Companion::recoverInteraction() {
    if (passThrough()) {
        Safety::RecoveryState state;
        state.clickThrough = true;
        state.passReason = passReason();
        if (!Safety::canRestoreInteraction(state)) return false;
    }
    if (temporaryUntil) temporaryUntil.reset();
    if (lockClickThrough) {
        lockClickThrough = false;
        savePrefs();
    }
    if (host) host->announcePass(passThrough());
    return !passThrough();
}

void Companion::applyHotkeyRegistration(bool passOK, bool hideOK, const std::string& passError, const std::string& hideError) {
    if (passHotkey.assigned) {
        passHotkey.registered = passOK && !passHotkey.conflict;
        if (!passOK) {
            passHotkey.registered = false;
            if (!passError.empty()) passHotkey.conflict = true;
        }
    } else passHotkey.registered = false;
    if (hideHotkey.assigned) {
        hideHotkey.registered = hideOK && !hideHotkey.conflict;
        if (!hideOK) {
            hideHotkey.registered = false;
            if (!hideError.empty()) hideHotkey.conflict = true;
        }
    } else hideHotkey.registered = false;
    globalHotkeys = (passHotkey.assigned && passHotkey.registered) || (hideHotkey.assigned && hideHotkey.registered);
}
