#include "companion.hpp"
#include "companion_rng.hpp"
#include "motion.hpp"
#include "rules.hpp"
#include "dialogue_file.hpp"
#include "version.hpp"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <ctime>
#include <random>
#include <sstream>
#include <utility>

bool Companion::prepareDialogueFile() {
    if (!host) return false;
    auto path = std::filesystem::u8path(dialogueFilePath());
    std::error_code error;
    std::filesystem::create_directories(path.parent_path(), error);
    return DialogueFile::prepare(path, dialogue);
}

void Companion::loadDialoguePreferences() {
    dialogue.custom.clear();
    dialogueError = pack.dialogueWarning;
    if (!host) return;
    if (prefs.flag(dialoguePreferenceKey(), false)) return;
    std::string issue;
    DialogueFile::load(dialogue, std::filesystem::u8path(dialogueFilePath()), &issue);
    if (!issue.empty()) dialogueError = issue;
}

std::pair<bool,std::string> Companion::inspectDialogue() const {
    return DialogueFile::inspect(dialogue, std::filesystem::u8path(dialogueFilePath()));
}

void Companion::selectDialogue(bool builtin) {
    const auto key = dialoguePreferenceKey();
    const bool previous = prefs.flag(key, false);
    prefs.setFlag(key, builtin);
    if (!prefs.path.empty() && !prefs.save()) {
        prefs.setFlag(key, previous);
        host->showHint("無法儲存台詞設定，請檢查設定目錄權限與磁碟空間", "info", 5, false, 1);
        return;
    }
    dialogue.custom.clear();
    dialogueError = pack.dialogueWarning;
    std::string issue;
    bool valid = !builtin && DialogueFile::load(dialogue, std::filesystem::u8path(dialogueFilePath()), &issue);
    if (!issue.empty()) dialogueError = issue;
    host->showHint(builtin ? "已恢復角色預設台詞，自訂檔仍保留" :
        !valid ? (issue.empty() ? "缺少 dialogue.txt" : issue) + "，已回到角色預設" :
        dialogue.custom.empty() ? "尚未填寫自訂台詞" : "已載入自訂台詞", "info", 5, false, 1);
}

Companion::LocalClock Companion::localClock() const {
    if (fakeClock) return *fakeClock;
    std::time_t t = host ? std::time_t(host->unixNow()) : std::time(nullptr);
    std::tm tm{};
#ifdef _WIN32
    localtime_s(&tm, &t);
#else
    localtime_r(&t, &tm);
#endif
    return {tm.tm_year + 1900, tm.tm_mon + 1, tm.tm_mday, tm.tm_hour, tm.tm_min};
}

int Companion::localHour() const { return localClock().hour; }

int Companion::localMinute() const { return localClock().minute; }

std::string Companion::localDayKey() const {
    auto clock = localClock();
    char day[32];
    std::snprintf(day, sizeof day, "%04d-%02d-%02d", clock.year, clock.month, clock.day);
    return day;
}

bool Companion::reminderHoldsSpeech() const {
    return Rules::reminderHoldsSpeech(reminderDue, !reminderBanner.empty());
}

bool Companion::maybeMorningGreet(double now) {
    if (reminderHoldsSpeech() || !interactive() || refuge) return false;
    auto clock = localClock();
    auto day = localDayKey();
    if (!Rules::morningGreetDue(clock.hour, clock.minute, day, lastMorning)) return false;
    // Keep the day unmarked until the line actually appears, so cooldown
    // or a missing bubble can retry later the same morning.
    if (!speak("morning")) return false;
    lastMorning = day;
    savePrefs();
    previousLife = "greeting";
    life.remember("greeting");
    if (state == PetState::Idle && !seat && canAutonomous())
        enterState(PetState::Action, "greeting", now);
    return true;
}

bool Companion::speak(const std::string& event, const std::string& notice, bool full) {
    if (!host || !interactive() || refuge) return false;
    const double now = host->uptime();
    if (!quiet() && !passThrough() && !menuOpen) {
        // Dialogue must not consume the motion scheduler's random sequence.
        static thread_local std::mt19937 choices{std::random_device{}()};
        unsigned voice = 0, tier = 99;
        if (dialogue.custom.empty() && now - dialogue.lastShown >= Rules::kLineCooldown) {
            std::uniform_int_distribution<unsigned> percent(0,99);
            if (dialogue.speech.chance.count(event)) voice = percent(choices);
            if (!dialogue.speech.specialRows.empty()) tier = percent(choices);
        }
        auto line = dialogue.candidate(event, localHour(), now, choices(), voice, tier, !notice.empty());
        if (!line.empty() && !notice.empty() && event != "water" && event != "rest") line = notice;
        if (!line.empty() && host->showDialogue(line, !notice.empty(), false)) {
            emoteGlyph.clear();
            dialogue.shown(line, now);
            return true;
        }
    }
    if (!notice.empty()) host->showHint(notice, full ? "battery" : "info", 6, full, 1);
    return false;
}

void Companion::speakHeld(double now) {
    auto event = grabSpeech.takeHeldEvent(now, dialogue.custom.empty() && dialogue.speech.oncePerPhase);
    if (!event.empty()) speak(event);
}

std::string Companion::nextLifeAction() {
    int hour = localHour();
    if (maybeMorningGreet(host ? host->uptime() : 0)) return "greeting";
    std::string pick = life.pick(companionRnd(0, 1), hour, social.contacts, pack.stretchEnabled(), pack.hasPoses, social.away,
                                 pack.hasClip("tilt"), pack.hasClip("twirl"));
    if ((pick == "tilt" && !pack.hasClip("tilt")) || (pick == "twirl" && !pack.hasClip("twirl"))) pick = "look";
    previousLife = pick;
    return pick;
}

std::string Companion::Reminder::summary() const {
    auto title = kind == "zzzBattery" ? std::string("電量（手動估算）") : Polish::reminderTitle(kind);
    if (interval > 0) title += " · 每 " + std::to_string(int(interval / 60)) + " 分";
    if (remaining >= 0) {
        auto minutes = std::max(0, int(std::ceil(remaining / 60)));
        return title + " · 已暫停（剩 " + std::to_string(minutes / 60) + " 時 " + std::to_string(minutes % 60) + " 分）";
    }
    auto date = std::time_t(fire);
    char clock[32]{};
    if (auto tm = std::localtime(&date)) std::strftime(clock, sizeof clock, "%m/%d %H:%M", tm);
    return title + " · " + clock;
}

int Companion::nearestReminder() const {
    int best = -1;
    for (int i = 0; i < int(reminders.size()); ++i)
        if (reminders[i].remaining < 0 && (best < 0 || reminders[i].fire < reminders[best].fire)) best = i;
    return best;
}

void Companion::syncReminder() {
    int i = nearestReminder();
    reminderKind = i < 0 ? "" : reminders[i].kind;
    reminderFireAt = i < 0 ? 0 : reminders[i].fire;
    reminderDue = reminderDelivered = false;
    if (i < 0 || refreshingReminder != reminders[i].id) refreshingReminder = 0;
}

void Companion::checkReminders(double now) {
    if (!reminderBanner.empty() && now >= reminderBannerUntil) reminderBanner.clear();
    int i = nearestReminder();
    if (i < 0 || !host || reminderFireAt > host->unixNow()) { reminderWake = 0; return; }
    if (now < reminderGate) return;
    auto r = reminders[i];
    double wall = host->unixNow();
    bool blocked = !interactive() || refuge.has_value() || (shielded && *shielded);
    auto policy = Polish::missedReminderPolicy(r.kind, r.interval ? 0 : wall - r.fire, blocked, false);
    reminderDue = true;
    if (policy == Polish::MissedReminder::Hold) return;
    if (!reminderWake) reminderWake = wall;
    bool battery = r.kind == "zzzBattery";
    if (battery && hoyolabLinked && !energyOffline) {
        if (refreshingReminder != r.id) { refreshingReminder = r.id; refreshHoYoLAB(true); }
        if (fetching) return;
    }
    if (r.interval > 0) {
        double next = reminderWake + r.interval;
        reminders[i].fire = next > wall && r.fire <= reminderWake ? next : wall + r.interval;
    } else reminders.erase(reminders.begin() + i);
    syncReminder();
    savePrefs();
    if (policy == Polish::MissedReminder::SkipStale) return;
    if (!reminderKind.empty() && reminderFireAt < wall + 6) reminderGate = now + 6;
    if (reminderKind.empty() || reminderFireAt > wall) reminderWake = 0;
    reminderDelivered = true;
    reminderBanner = r.kind == "rest" ? "該起來休息一下囉" : r.kind == "water" ? "記得補充水分" : "估計電量回滿了，上去看一下吧！";
    reminderBannerUntil = now + 60;
    if (battery && hoyolabLinked && energy && energyFreshness() == Polish::EnergyFreshness::Synced) {
        auto live = energy->live(wall);
        reminderBanner = "目前電量 " + std::to_string(live.current) + "/" + std::to_string(live.max) + "，上去看一下吧！";
    }
    if (battery && hoyolabLinked && !energyOffline && energy &&
        Polish::mayAnnounceFull(*energy, wall, energyFreshness(), false)) {
        reminderBanner = "絕區零電量已回滿";
        if (energyAnnouncedFull) return;
        energyAnnouncedFull = true;
    }
    if (state == PetState::Idle && !seat && canClick())
        enterState(PetState::Action, battery ? "greeting" : "look", now);
    speak(r.kind, reminderBanner, battery && energyAnnouncedFull);
    emoteGlyph.clear();
}

bool Companion::hasRecurringReminder(const std::string& kind, double interval) const {
    return interval > 0 && std::any_of(reminders.begin(), reminders.end(), [&](const Reminder& r) {
        return r.kind == kind && r.interval == interval;
    });
}

bool Companion::remind(const std::string& kind, double minutes, bool repeat) {
    double seconds = std::max(1.0, minutes * 60);
    if (repeat && hasRecurringReminder(kind, seconds)) {
        if (host && interactive() && !refuge) host->showHint("已有相同循環提醒，請在提醒清單管理", "info", 4, false, 1);
        return false;
    }
    reminders.push_back({nextReminderId++, kind, host->unixNow() + seconds, repeat ? seconds : 0});
    syncReminder();
    savePrefs();
    respond(kind == "rest" ? "coffee" : kind == "water" ? "drop" : "battery");
    return true;
}

void Companion::editReminder(int id, bool remove) {
    auto r = std::find_if(reminders.begin(), reminders.end(), [id](const Reminder& v){ return v.id == id; });
    if (r == reminders.end()) return;
    if (remove) reminders.erase(r);
    else if (r->remaining >= 0) { r->fire = host->unixNow() + r->remaining; r->remaining = -1; }
    else r->remaining = std::max(0., r->fire - host->unixNow());
    syncReminder();
    savePrefs();
}

void Companion::cancelReminder() {
    int i = nearestReminder();
    if (i >= 0) editReminder(reminders[i].id, true);
    reminderBanner.clear();
}

std::string Companion::reminderStatus() const {
    if (!host) return "";
    if (reminderKind.empty()) return host->uptime() < reminderBannerUntil ? reminderBanner : "";
    if (reminderFireAt <= host->unixNow() && (!interactive() || refuge || (shielded && *shielded)))
        return Polish::reminderTitle(reminderKind) + " · 已到期，待顯示後提醒";
    int left = std::max(0, int(std::ceil((reminderFireAt - host->unixNow()) / 60.0)));
    return Polish::reminderTitle(reminderKind) + " · 約 " + std::to_string(std::max(1, left)) + " 分後";
}

Polish::ManualEnergyCheck Companion::previewManualEnergy(const std::string& text, bool cancelled) const {
    return Polish::validateManualEnergy(text, cancelled);
}

bool Companion::applyManualEnergy(const std::string& text) {
    auto check = Polish::validateManualEnergy(text, false);
    if (!check.ok) return false;
    return remind("zzzBattery", check.minutesToFull);
}
