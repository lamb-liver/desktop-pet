#include "companion.hpp"
#include "desktop_layout.hpp"
#include "motion.hpp"
#include "rules.hpp"
#include "version.hpp"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <ctime>
#include <random>
#include <sstream>
#include <utility>

#include "companion_rng.hpp"

void Companion::cancelInteraction() {
    if (seatApproach) {
        seatApproach.reset();
        seat.reset();
        insideShelf = false;
    }
    held.reset();
    dragged = false;
    pendingClicks = 0;
    preview.reset();
    sillGuide.reset();
    grabSpeech.end();
    grabStrokeReply.reset();
    grabMayStroke = false;
    strokes.interrupt();
    queuedAction.reset();
    singleTapUntil = 0;
    tapRepeat.reset();
    host->cancelCapture();
    host->setPassThrough(true);
    host->hideChrome();
}

void Companion::applyProtection(bool hide, double now, bool immediate) {
    if (hide || immediate) clearSince.reset();
    else if ((shielded && *shielded) || refuge) {
        if (!clearSince) clearSince = now;
        if (now - *clearSince < 2.0) return;
    }
    if (shielded && *shielded == hide && !refuge) return;
    bool wasResting = refuge.has_value();
    refuge.reset();
    shielded = hide;
    if (hide) {
        host->setVisible(false);
        cancelInteraction();
        pack.trimCache();
    } else {
        if (wasResting || (!freeRoamDesktop && !seat && position.y > floorOrigin(screen.visible) + 0.5 && state != PetState::Falling))
            dropToFloor(now);
        host->setVisible(true);
        host->place(position);
    }
}

void Companion::restOnDisplay(const ScreenInfo& display, double now) {
    clearSince.reset();
    if (refuge && screen.key == display.key && screen.scale == display.scale &&
        refuge->x == display.visible.x && refuge->y == display.visible.y &&
        refuge->w == display.visible.w && refuge->h == display.visible.h &&
        position.w == panelW() && position.h == panelH() &&
        position.x == display.visible.maxX() - panelW() - 14 &&
        position.y == floorOrigin(display.visible)) return;
    cancelInteraction();
    seat.reset();
    visit.reset();
    insideShelf = false;
    cancelPendingTurn();
    sway = DragSway{};
    dragTilt = 0;
    emoteGlyph.clear();
    refuge = display.visible;
    screen = display;
    shielded = false;
    position = {display.visible.maxX() - panelW() - 14, floorOrigin(display.visible), panelW(), panelH()};
    host->place(position);
    enterState(PetState::Idle, "idle", now);
    host->setVisible(true);
}

void Companion::refreshActivity(bool immediate) {
    if (!host) return;
    double now = host->uptime();
    onBatteryPower = host->onBattery();
    if (snoozeUntil && host->unixNow() < *snoozeUntil) { applyProtection(true, now); checkReminders(now); return; }
    if (snoozeUntil) snoozeUntil.reset();
    auto screens = host->screens();
    if (screens.empty()) { applyProtection(true, now); checkReminders(now); return; }
    const double priorUnit = panelUnit(screen);
    // Pointer-driven migration rescales the grab offset in drag().
    if (!held) {
        screen = screens.front();
        for (auto& s : screens)
            if (s.visible.contains(position.midX(), position.minY() + 4) ||
                s.frame.contains(position.midX(), position.midY())) screen = s;
    }
    if (panelUnit(screen) != priorUnit && !held && !screen.visible.empty()) {
        position = DesktopLayout::resize(position, screen.visible, panelW(), panelH(),
            seat ? pack.manifest.sitXFrac : pack.manifest.soleXFrac(),
            seat ? pack.manifest.seatYFrac : pack.manifest.footYFrac,
            !seat && !freeRoamDesktop && !drop && !hop ? std::optional<double>{floorOrigin(screen.visible)} : std::nullopt);
        host->place(position);
        host->requestRedraw();
    }
    auto wins = host->windows();
    auto front = host->frontPid();
    bool frontIsSystem = host->frontIsSystem();
    std::vector<Rect> displays;
    displays.reserve(screens.size());
    for (const auto& s : screens) displays.push_back(s.frame);
    std::vector<ActivityWindow> classified;
    classified.reserve(wins.size());
    for (auto& w : wins) {
        w.game = host->classifyGame(w);
        if (playSession.includeWindow(w, front, frontIsSystem, displays))
            classified.push_back(w);
    }
    bool activeGame = front && [&] {
        for (auto& w : classified) if (w.pid == *front && w.game) return true;
        return false;
    }();
    std::vector<bool> fits;
    for (auto& s : screens) {
        const auto size = panelSize(s);
        fits.push_back(s.visible.w >= size.width + 24 && s.visible.h >= size.height + 24);
    }
    auto route = playSession.destination(front, activeGame, classified, displays, fits, 0, now, avoidFullscreen);
    if (route.kind == GameShield::Destination::Normal) applyProtection(false, now, immediate);
    else if (route.kind == GameShield::Destination::Hidden) applyProtection(true, now);
    else restOnDisplay(screens[std::min(route.index, int(screens.size()) - 1)], now);
    checkReminders(now);
}
