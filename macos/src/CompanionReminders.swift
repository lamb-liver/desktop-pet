import AppKit
import Foundation

enum ReminderPresentation {
    static func energyText(confirmedFull: Bool, current: EnergySnapshot?, fallback: String) -> String {
        if confirmedFull { return "絕區零電量已回滿" }
        guard let current else { return fallback }
        return "目前電量 \(current.current)/\(current.max)"
    }

    static let bannerDuration: Double = 60
    static let chainCooldown: Double = 6
}

// Local reminder schedule, delivery, and inspect line.
extension Companion3D {
    func remindersChanged() {
        LocalReminder.persist(reminders, PetRuntime.defaults)
        if snoozeUntil != nil { scheduleActivity() }
        syncMenu()
        settingsWindow?.reloadReminders()
    }

    func scheduleReminder(_ r: LocalReminder) {
        // A recurring reminder has no separate label: its kind and interval are
        // its identity in the UI, even when paused. One-shot reminders are independent.
        if r.interval > 0, reminders.contains(where: { $0.kind == r.kind && $0.interval == r.interval }) {
            showHint("已有相同循環提醒，請在提醒清單管理", glyph: .info, seconds: 4)
            settingsWindow?.reloadReminders()
            return
        }
        reminders.append(r)
        remindersChanged()
        respond(r.kind.glyph, r.kind.color)
    }

    @objc func repeatWater() { scheduleReminder(LocalReminder(kind: .water, fireAt: PetRuntime.now().addingTimeInterval(2700), interval: 2700)) }
    @objc func repeatRest() { scheduleReminder(LocalReminder(kind: .rest, fireAt: PetRuntime.now().addingTimeInterval(3600), interval: 3600)) }

    private func clearReminderRefresh(id: UUID) {
        if refreshingReminder?.id == id { refreshingReminder = nil }
    }

    func editReminder(_ id: UUID, delete: Bool, at date: Date = PetRuntime.now()) {
        guard let i = reminders.firstIndex(where: { $0.id == id }) else { return }
        // A changed or removed deadline must not inherit this occurrence's sync marker.
        clearReminderRefresh(id: id)
        if delete { reminders.remove(at: i) }
        else if let seconds = reminders[i].remaining {
            reminders[i].fireAt = date.addingTimeInterval(seconds)
            reminders[i].remaining = nil
        } else { reminders[i].remaining = max(0, reminders[i].fireAt.timeIntervalSince(date)) }
        remindersChanged()
    }

    @objc func remindRest25() { scheduleReminder(LocalReminder(kind: .rest, fireAt: PetRuntime.now().addingTimeInterval(25 * 60))) }
    @objc func remindWater45() { scheduleReminder(LocalReminder(kind: .water, fireAt: PetRuntime.now().addingTimeInterval(45 * 60))) }


    @objc func promptZZZBatteryReminder() {
        if let reminder = ManualEnergyInput.prompt(parent: settingsWindow?.window) { scheduleReminder(reminder) }
    }

    @objc func cancelReminder() {
        reminderBanner = nil
        if let activeReminder { editReminder(activeReminder.id, delete: true) }
        else { syncMenu(); settingsWindow?.reloadReminders() }
    }

    private func deliverReminder(_ reminder: LocalReminder, now: Double, text: String) {
        reminderBanner = (text, now + ReminderPresentation.bannerDuration)
        if refuge != nil {
            showHint(text, glyph: .info, seconds: ReminderPresentation.chainCooldown, options: .init(allowResting: true))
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

    // Wait until the display scan has finished replacing the foreground app.
    var canPresentReminder: Bool {
        !desktopMonitor.isScanning && !screensAsleep && shielded == false &&
            (status.interactive || refuge != nil) && panel?.isVisible == true
    }

    // nil means the current deadline is waiting for its one server refresh.
    private func resolveEnergyReminderText(for reminder: LocalReminder) -> String? {
        guard energy.linked, energy.backgroundAllowed else { return reminder.kind.banner }
        if refreshingReminder != reminder {
            refreshingReminder = reminder
            energy.refresh(force: true)
        }
        guard !energy.fetching else { return nil }
        return ReminderPresentation.energyText(confirmedFull: energy.confirmedFull,
            current: energy.error == nil && energy.pause == nil ? energy.snapshot : nil,
            fallback: reminder.kind.banner)
    }

    private func advanceReminderSchedule(_ active: LocalReminder, now: Double, at date: Date,
                                         policy: Polish.MissedReminder) -> Bool {
        // Only consume the exact occurrence, not a paused/replaced reminder
        // with the same stable row ID.
        guard activeReminder == active,
              let index = reminders.firstIndex(where: { $0.id == active.id }) else { return false }
        clearReminderRefresh(id: active.id)
        if active.interval > 0 {
            let anchor = reminderWake ?? date
            let next = anchor.addingTimeInterval(active.interval)
            reminders[index].fireAt = next > date && active.fireAt <= anchor ? next : date.addingTimeInterval(active.interval)
        } else { reminders.remove(at: index) }
        if let following = activeReminder,
           following.fireAt.timeIntervalSince(date) < ReminderPresentation.chainCooldown, policy != .skipStale {
            nextReminderPresentation = now + ReminderPresentation.chainCooldown
        }
        if activeReminder.map({ $0.fireAt > date }) ?? true { reminderWake = nil }
        return true
    }

    func checkReminders(now: Double, at date: Date = PetRuntime.now()) {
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

        let text: String
        if policy == .refreshEnergyFirst {
            guard let resolved = resolveEnergyReminderText(for: active) else { return }
            text = resolved
        } else { text = active.kind.banner }
        guard advanceReminderSchedule(active, now: now, at: date, policy: policy) else { return }
        defer { remindersChanged() }
        guard policy != .skipStale else { return }
        if active.kind == .zzzBattery && energy.linked && energy.confirmedFull && checkHoYoLABFull() {
            // The automatic notification already played the greeting.
            reminderBanner = (text, now + ReminderPresentation.bannerDuration)
            return
        }
        deliverReminder(active, now: now, text: text)
    }

    func reminderInspectLine(at date: Date = PetRuntime.now()) -> String? {
        if let active = activeReminder {
            if refreshingReminder == active && energy.fetching { return "手動估算到期 · 正在同步電量…" }
            if !canPresentReminder && active.fireAt <= date { return active.title + " · 已到期，待顯示後提醒" }
            return active.statusLine(at: date)
        }
        return reminderBanner?.text
    }

}
