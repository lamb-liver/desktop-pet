#include "companion.hpp"
#include "energy.hpp"
#include "pack_catalog.hpp"
#include "safety.hpp"
#include <algorithm>
#include <sstream>
#include <iomanip>

void Companion::loadPrefs(const std::string& file) {
    prefs.load(file);
    widthPt = prefs.integer("petWidthFallback.v1", 144);
    if (widthPt < 108 || widthPt > 216) widthPt = 144;
    deferredWidth.reset();
    auto m = prefs.str("companionMode");
    mode = m == "stay" ? CompanionMode::Stay : m == "quiet" ? CompanionMode::Quiet : CompanionMode::Free;
    emotesEnabled = prefs.flag("emotesEnabled", true);
    lifeEnabled = prefs.flag("lifeEnabled", true);
    strokesEnabled = prefs.flag("strokesEnabled", true);
    responsive = prefs.flag("pet.responses", true);
    exploreEnabled = prefs.flag("pet.explore", true);
    approachCursor = prefs.root.get("pet.approachCursor") ? prefs.flag("pet.approachCursor", true) : exploreEnabled;
    seekSill = prefs.root.get("pet.seekSill") ? prefs.flag("pet.seekSill", true) : exploreEnabled;
    exploreEnabled = approachCursor || seekSill;
    lockClickThrough = prefs.flag("lockClickThrough", false);
    hoverChrome = prefs.flag("pet.hoverChrome", true);
    freeRoamDesktop = prefs.flag("pet.freeRoamDesktop", false);
    avoidFullscreen = prefs.flag("pet.avoidFullscreen", true);
    batterySaver = prefs.flag("pet.batterySaver", true);
    pinned = prefs.flag("pet.pinned", true);
    followAllSpaces = prefs.flag("followAllSpaces", true);
    reduceMotion = prefs.flag("pet.reduceMotion", false);
    lastScreenKey = prefs.str("pet.lastScreenKey");
    lastFraction = prefs.num("pet.lastFraction", 0.82);
    globalHotkeys = prefs.flag("pet.globalHotkeys", false);
    auto loadChord = [&](const char* prefix, Safety::HotkeyChord& chord) {
        chord = {};
        chord.assigned = prefs.flag(std::string(prefix) + ".assigned", false);
        chord.key = unsigned(prefs.integer(std::string(prefix) + ".key", 0));
        chord.modifiers = unsigned(prefs.integer(std::string(prefix) + ".mods", 0));
        if (chord.assigned && chord.key)
            chord.label = Safety::chordLabel(platform, chord.key, chord.modifiers);
        else chord.assigned = false;
    };
    loadChord("pet.hotkey.pass", passHotkey);
    loadChord("pet.hotkey.hide", hideHotkey);
    int schema = prefs.integer("pet.hotkeys.schema", 0);
    if (schema < 2) {
        bool previouslyEnabled = prefs.flag("pet.globalHotkeys", false);
        if (previouslyEnabled && !passHotkey.assigned && !hideHotkey.assigned) {
            unsigned mods = platform == Safety::Platform::Mac ? (Safety::MacOption | Safety::MacCommand)
                          : platform == Safety::Platform::Windows ? (Safety::WinAlt | Safety::WinSuper)
                          : (Safety::LinuxAlt | Safety::LinuxSuper);
            passHotkey = {true, unsigned('D'), mods, false, Safety::conflictsWithSystem(platform, 'D', mods),
                          Safety::chordLabel(platform, 'D', mods)};
            hideHotkey = {true, unsigned('H'), mods, false, Safety::conflictsWithSystem(platform, 'H', mods),
                          Safety::chordLabel(platform, 'H', mods)};
            hotkeyUpgradeNotice = passHotkey.conflict || hideHotkey.conflict;
        }
        prefs.setInt("pet.hotkeys.schema", 2);
    }
    globalHotkeys = passHotkey.assigned || hideHotkey.assigned;
    batteryPill = prefs.flag("pet.hoyolab.hoverPill", true);
    showCloseButton = prefs.flag("showCloseButton", false);
    social.contacts = std::min(8, std::max(0, prefs.integer("pet.contacts.v1", 0)));
    seenDragTip = prefs.flag("pet.seenDragTip", false);
    seenIntro = prefs.flag("pet.seenIntroHint", false);
    lastMorning = prefs.str("pet.lastMorningGreetDay");
    reminders.clear();
    std::istringstream input(prefs.str("pet.reminders.v1"));
    Reminder item{};
    nextReminderId = 1;
    while (input >> item.id >> item.kind >> item.fire >> item.interval >> item.remaining) {
        if (item.id < 1 || item.id >= 1000000000 || item.fire <= 0 || item.interval < 0 ||
            (item.kind != "rest" && item.kind != "water" && item.kind != "zzzBattery")) continue;
        reminders.push_back(item);
        nextReminderId = std::max(nextReminderId, item.id + 1);
    }
    // Compare the legacy mirror before rewriting it, including after a downgrade.
    const auto legacy = prefs.str("pet.reminder.kind");
    double when = prefs.num("pet.reminder.fireAt", 0);
    int old = nearestReminder();
    if (old < 0 || legacy != reminders[old].kind || std::abs(when - reminders[old].fire) > .001) {
        if (old >= 0) reminders.erase(reminders.begin() + old);
        if ((legacy == "rest" || legacy == "water" || legacy == "zzzBattery") && when > 0)
            reminders.push_back({nextReminderId++, legacy, when});
    }
    syncReminder();
    if (!applySavedCharacterPack()) packFallbackNotice = true;
    hoyolabBundledCredentials = prefs.flag("pet.hoyolab.bundledCredentials", false);
    hoyolabRole = prefs.str("pet.hoyolab.role");
    hoyolabServer = prefs.str("pet.hoyolab.server", "prod_gf_jp");
    hoyolabLinked = prefs.flag("pet.hoyolab.enabled", false) && !hoyolabRole.empty();
    if (hoyolabLinked) {
        EnergySnapshot snap;
        if (parseEnergySnapshot(prefs.str("pet.hoyolab.snapshot.v2"), snap) && snap.role == hoyolabRole && snap.server == hoyolabServer)
            energy = snap;
    }
}

void Companion::savePrefs() {
    if (!refuge && !screen.key.empty() && screen.visible.w > panelW()) {
        lastScreenKey = screen.key;
        lastFraction = clampd((position.x - screen.visible.minX()) / std::max(1.0, screen.visible.w - panelW()), 0, 1);
    }
    prefs.setInt("petWidthFallback.v1", deferredWidth.value_or(widthPt));
    prefs.setStr("companionMode", mode == CompanionMode::Stay ? "stay" : mode == CompanionMode::Quiet ? "quiet" : "free");
    prefs.setFlag("emotesEnabled", emotesEnabled);
    prefs.setFlag("lifeEnabled", lifeEnabled);
    prefs.setFlag("strokesEnabled", strokesEnabled);
    prefs.setFlag("pet.responses", responsive);
    exploreEnabled = approachCursor || seekSill;
    prefs.setFlag("pet.explore", exploreEnabled);
    prefs.setFlag("pet.approachCursor", approachCursor);
    prefs.setFlag("pet.seekSill", seekSill);
    prefs.setFlag("lockClickThrough", lockClickThrough);
    prefs.setFlag("pet.hoverChrome", hoverChrome);
    prefs.setFlag("pet.freeRoamDesktop", freeRoamDesktop);
    prefs.setFlag("pet.avoidFullscreen", avoidFullscreen);
    prefs.setFlag("pet.batterySaver", batterySaver);
    prefs.setFlag("pet.pinned", pinned);
    prefs.setFlag("followAllSpaces", followAllSpaces);
    prefs.setFlag("pet.reduceMotion", reduceMotion);
    if (!lastScreenKey.empty()) prefs.setStr("pet.lastScreenKey", lastScreenKey);
    prefs.setNum("pet.lastFraction", lastFraction);
    prefs.setFlag("pet.globalHotkeys", passHotkey.assigned || hideHotkey.assigned);
    prefs.setInt("pet.hotkeys.schema", 2);
    auto saveChord = [&](const char* prefix, const Safety::HotkeyChord& chord) {
        prefs.setFlag(std::string(prefix) + ".assigned", chord.assigned);
        prefs.setInt(std::string(prefix) + ".key", int(chord.key));
        prefs.setInt(std::string(prefix) + ".mods", int(chord.modifiers));
    };
    saveChord("pet.hotkey.pass", passHotkey);
    saveChord("pet.hotkey.hide", hideHotkey);
    prefs.setFlag("pet.hoyolab.hoverPill", batteryPill);
    prefs.setFlag("showCloseButton", showCloseButton);
    prefs.setInt("pet.contacts.v1", social.contacts);
    prefs.setFlag("pet.seenDragTip", seenDragTip);
    prefs.setFlag("pet.seenIntroHint", seenIntro);
    if (!lastMorning.empty()) prefs.setStr("pet.lastMorningGreetDay", lastMorning);
    std::ostringstream list;
    list << std::setprecision(17);
    for (const auto& r : reminders)
        list << r.id << ' ' << r.kind << ' ' << r.fire << ' ' << r.interval << ' ' << r.remaining << '\n';
    prefs.setStr("pet.reminders.v1", list.str());
    if (!reminderKind.empty()) {
        prefs.setStr("pet.reminder.kind", reminderKind);
        prefs.setNum("pet.reminder.fireAt", reminderFireAt);
        prefs.setFlag("pet.reminder.due", reminderDue);
        prefs.setFlag("pet.reminder.delivered", reminderDelivered);
    } else {
        prefs.remove("pet.reminder.kind");
        prefs.remove("pet.reminder.fireAt");
        prefs.remove("pet.reminder.due");
        prefs.remove("pet.reminder.delivered");
    }
    // A temporary fallback must survive autosave and normal shutdown.
    if (!preservePackChoice) {
        if (!packDir.empty() && packDir != builtinPackDir) prefs.setStr("pet.packPath", packDir);
        else prefs.remove("pet.packPath");
        if (packDir == builtinPackDir || currentPackId.empty() || currentPackId == "dereqina")
            prefs.setStr("pet.activePackId", "dereqina");
        else prefs.setStr("pet.activePackId", sanitizePackId(currentPackId));
    }
    prefs.setFlag("pet.hoyolab.enabled", hoyolabLinked);
    prefs.setFlag("pet.hoyolab.bundledCredentials", hoyolabBundledCredentials);
    prefs.setStr("pet.hoyolab.role", hoyolabRole);
    prefs.setStr("pet.hoyolab.server", hoyolabServer);
    if (energy) prefs.setStr("pet.hoyolab.snapshot.v2", energySnapshotJson(*energy));
    else prefs.remove("pet.hoyolab.snapshot.v2");
    if (!prefs.path.empty() && !prefs.save() && host && interactive())
        host->showHint("設定未儲存，請檢查設定目錄權限與磁碟空間", "info", 5, false, 1);
}
