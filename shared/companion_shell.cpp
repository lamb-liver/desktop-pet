#include "companion.hpp"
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

void Companion::togglePass() {
    singleTapUntil = 0;
    tapRepeat.reset();
    if (temporaryUntil) temporaryUntil.reset();
    else lockClickThrough = !lockClickThrough;
    savePrefs();
    host->announcePass(passThrough());
}

void Companion::toggleHide() {
    if (snoozeUntil) cancelHide();
    else { snoozeUntil = 1e18; refreshActivity(); }
}

void Companion::hideFor(double minutes) {
    snoozeUntil = host->unixNow() + minutes * 60;
    refreshActivity();
}

void Companion::cancelHide() {
    snoozeUntil.reset();
    refreshActivity();
}

void Companion::setMode(CompanionMode m) {
    mode = m;
    savePrefs();
}

bool Companion::sizeBusy() const {
    return held.has_value() || hop.has_value() || drop.has_value() || walking() ||
           state == PetState::SitDown || state == PetState::Rising || refuge.has_value() ||
           !interactive();
}

void Companion::setWidth(int pt) {
    pt = std::min(216, std::max(108, pt));
    if (sizeBusy()) {
        deferredWidth = pt == widthPt ? std::optional<int>{} : std::optional<int>{pt};
        savePrefs();
        if (host && deferredWidth) host->showHint("完成目前動作後套用大小", "info", 2, false, 1);
        return;
    }
    deferredWidth.reset();
    if (widthPt == pt) { savePrefs(); return; }
    Rect old = position;
    widthPt = pt;
    auto area = screen.visible;
    position = DesktopLayout::resize(old, area, panelW(), panelH(),
        seat ? pack.manifest.sitXFrac : .5, seat ? pack.manifest.seatYFrac : 0,
        !seat && !freeRoamDesktop ? std::optional<double>{floorOrigin(area)} : std::nullopt);
    if (host) {
        host->place(position);
        // Re-evaluate the same ledge using the new dimensions; retain the
        // existing grace/fall behavior if it is no longer a safe support.
        if (seat) trackSeat(host->uptime());
        host->requestRedraw();
        host->syncChrome();
    }
    savePrefs();
}

void Companion::flushDeferredWidth() {
    if (deferredWidth && !sizeBusy() && !menuOpen) setWidth(*deferredWidth);
}

void Companion::toggleFreeRoam() {
    freeRoamDesktop = !freeRoamDesktop;
    savePrefs();
    if (!freeRoamDesktop && !seat && !refuge && position.y > floorOrigin(screen.visible) + 3)
        dropToFloor(host->uptime(), DropCause::Interrupted);
}

void Companion::toggleApproachCursor() {
    approachCursor = !approachCursor;
    exploreEnabled = approachCursor || seekSill;
    if (!approachCursor) {
        curiosity.reset();
        if (walking() && !visit) enterState(PetState::StopWalk, "stop", host ? host->uptime() : 0);
    }
    savePrefs();
}

void Companion::toggleSeekSill() {
    seekSill = !seekSill;
    exploreEnabled = approachCursor || seekSill;
    if (!seekSill) visit.reset();
    savePrefs();
}

void Companion::togglePinned() {
    pinned = !pinned;
    savePrefs();
    if (host) host->syncChrome();
}

void Companion::stayHereOnSill() {
    if (!seat) return;
    stayOnSill = true;
    mode = CompanionMode::Stay;
    savePrefs();
}

void Companion::resetToDefaults() {
    mode = CompanionMode::Free;
    pinned = true;
    lockClickThrough = false;
    followAllSpaces = true;
    approachCursor = true;
    seekSill = true;
    exploreEnabled = true;
    lifeEnabled = true;
    strokesEnabled = true;
    responsive = true;
    hoverChrome = true;
    reduceMotion = false;
    lastFraction = 0.82;
    stayOnSill = false;
    passHotkey = {};
    hideHotkey = {};
    reminderKind.clear();
    reminderFireAt = 0;
    setWidth(144);
}

void Companion::returnToFloor() {
    if (seat || refuge) return;
    position.y = floorOrigin(screen.visible);
    host->place(position);
}
