import AppKit
import Foundation

// Local reminder schedule, delivery, and inspect line.
extension Companion3D {
    func remindersChanged() {
        LocalReminder.persist(reminders, PetRuntime.defaults)
        if snoozeUntil != nil { scheduleActivity() }
        syncMenu()
        settingsWindow?.reloadReminders()
    }

    func scheduleReminder(_ r: LocalReminder) {
        if r.interval > 0, reminders.contains(where: { $0.kind == r.kind && $0.interval == r.interval }) {
            showHint("已有相同循環提醒，請在提醒清單管理", glyph: .info, seconds: 4)
            settingsWindow?.reloadReminders()
            return
        }
        reminders.append(r)
        remindersChanged()
        respond(r.kind.glyph, r.kind.color)
    }

    @objc func repeatWater() { scheduleReminder(LocalReminder(kind: .water, fireAt: Date(timeIntervalSinceNow: 2700), interval: 2700)) }
    @objc func repeatRest() { scheduleReminder(LocalReminder(kind: .rest, fireAt: Date(timeIntervalSinceNow: 3600), interval: 3600)) }

    func editReminder(_ id: UUID, delete: Bool, at date: Date = Date()) {
        guard let i = reminders.firstIndex(where: { $0.id == id }) else { return }
        if delete { reminders.remove(at: i) }
        else if let seconds = reminders[i].remaining {
            reminders[i].fireAt = date.addingTimeInterval(seconds)
            reminders[i].remaining = nil
        } else { reminders[i].remaining = max(0, reminders[i].fireAt.timeIntervalSince(date)) }
        remindersChanged()
    }

    @objc func remindRest25() { scheduleReminder(LocalReminder(kind: .rest, fireAt: Date(timeIntervalSinceNow: 25 * 60))) }
    @objc func remindWater45() { scheduleReminder(LocalReminder(kind: .water, fireAt: Date(timeIntervalSinceNow: 45 * 60))) }


    @objc func promptZZZBatteryReminder() {
        if let reminder = ManualEnergyInput.prompt(parent: settingsWindow?.window) { scheduleReminder(reminder) }
    }

    @objc func cancelReminder() {
        if let activeReminder { editReminder(activeReminder.id, delete: true) }
        reminderBanner = nil
    }

    private func deliverReminder(_ reminder: LocalReminder, now: Double, text: String) {
        reminderBanner = (text, now + 60)
        if refuge != nil {
            showHint(text, glyph: .info, seconds: 6, allowResting: true)
        } else {
            speak(reminder.kind.rawValue, notice: text)
        }
        view.emote = nil
        if refuge == nil && state == .idle && seat == nil && !quiet && !passThrough && status.interactive && !reduceMotionEnabled {
            let clip = reminder.kind == .zzzBattery ? "greeting" : "look"
            facingLeft = false
            enterState(.action, clip: clip, now: now, autonomous:true)
        }
        syncMenu()
    }

    var canPresentReminder: Bool {
        !desktopMonitor.isScanning && !screensAsleep && shielded == false &&
            (status.interactive || refuge != nil) && panel?.isVisible == true
    }

    func checkReminders(now: Double, at date: Date = Date()) {
        if let banner = reminderBanner, now >= banner.until {
            reminderBanner = nil
            settingsWindow?.reloadReminders()
        }
        guard let active = activeReminder, date >= active.fireAt else { reminderWake = nil; return }
        guard now >= nextReminderPresentation, canPresentReminder else { return }
        if reminderWake == nil { reminderWake = date }
        let policy = Polish.missedReminderPolicy(kind: active.kind.rawValue,
            overdueSeconds: active.interval > 0 ? 0 : date.timeIntervalSince(active.fireAt), blocked: !canPresentReminder, alreadyDelivered: false)
        guard policy != .hold else { return }

        var text = active.kind.banner
        if policy == .refreshEnergyFirst && energy.linked && energy.backgroundAllowed {
            if refreshingReminder != active {
                refreshingReminder = active
                energy.refresh(force: true)
            }
            guard !energy.fetching else { return }
            if energy.confirmedFull {
                text = "絕區零電量已回滿"
            } else if energy.error == nil, energy.pause == nil, let snapshot = energy.snapshot {
                text = "目前電量 \(snapshot.current)/\(snapshot.max)"
            }
        }
        guard let index = reminders.firstIndex(where: { $0.id == active.id }) else { return }
        if active.interval > 0 {
            let anchor = reminderWake ?? date
            let next = anchor.addingTimeInterval(active.interval)
            reminders[index].fireAt = next > date && active.fireAt <= anchor ? next : date.addingTimeInterval(active.interval)
        } else { reminders.remove(at: index) }
        if let following = activeReminder, following.fireAt.timeIntervalSince(date) < 6, policy != .skipStale {
            nextReminderPresentation = now + 6
        }
        if activeReminder.map({ $0.fireAt > date }) ?? true { reminderWake = nil }
        defer { remindersChanged() }
        guard policy != .skipStale else { return }
        if active.kind == .zzzBattery && energy.linked && energy.confirmedFull && checkHoYoLABFull() {
            // The automatic notification already played the greeting.
            reminderBanner = (text, now + 60)
            return
        }
        deliverReminder(active, now: now, text: text)
    }

    func reminderInspectLine() -> String? {
        if let active = activeReminder {
            if refreshingReminder == active && energy.fetching { return "手動估算到期 · 正在同步電量…" }
            if !canPresentReminder && active.fireAt <= Date() { return active.title + " · 已到期，待顯示後提醒" }
            return active.statusLine()
        }
        return reminderBanner?.text
    }

}
