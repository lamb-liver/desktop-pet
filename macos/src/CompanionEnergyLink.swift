import AppKit
import Foundation

// HoYoLAB timer, full-charge notice, and energy hint.
extension Companion3D {
    func stopEnergyTimer() {
        hoyolabTimer?.invalidate()
        hoyolabTimer = nil
    }

    func startHoYoLABIfLinked() {
        guard energy.linked, !testing else { return }
        energy.updated = { [weak self] in
            self?.checkHoYoLABFull()
            self?.syncMenu()
            self?.settingsWindow?.updateEnergyStatus()
        }
        updateEnergySchedule()
    }

    func updateEnergySchedule() {
        guard !testing else { return }
        guard energy.linked else {
            stopEnergyTimer()
            return
        }
        let wasFetching = energy.fetching
        energy.setHidden(shielded != false || refuge != nil || snoozeUntil != nil)
        if wasFetching && !energy.fetching {
            refreshingReminder = nil
            settingsWindow?.updateEnergyStatus()
        }
        guard !screensAsleep, energy.backgroundAllowed, energy.updated != nil else {
            stopEnergyTimer()
            return
        }
        guard hoyolabTimer == nil else { return }
        let t = Timer(timeInterval: 30, target: self, selector: #selector(hoyolabTick), userInfo: nil, repeats: true)
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
        hoyolabTimer = t
        energy.refresh()
        settingsWindow?.updateEnergyStatus()
    }

    @objc func toggleOffline() {
        energy.setOffline(!energy.offline)
        refreshingReminder = nil
        clearEnergyHint()
        updateEnergySchedule()
        checkReminders(now:PetRuntime.uptime())
        settingsWindow?.reloadReminders()
        syncMenu()
    }

    @objc func toggleHiddenSync() {
        energy.setPauseWhenHidden(!energy.pauseWhenHidden)
        if !energy.fetching { refreshingReminder = nil }
        updateEnergySchedule()
        settingsWindow?.reloadReminders()
        syncMenu()
    }

    @objc func hoyolabTick() {
        guard energy.linked, !screensAsleep, energy.backgroundAllowed else { return }
        energy.refresh()
        checkHoYoLABFull()
        if statusItem?.button != nil { syncMenu() }
    }

    @discardableResult
    func checkHoYoLABFull() -> Bool {
        let now = PetRuntime.now()
        let pending = activeReminder.map { $0.kind == .zzzBattery && $0.fireAt <= now } ?? false
        guard let maximum = energy.consumeFullNotice(visible: canPresentReminder && !pending, at: now) else { return false }
        let message = "絕區零電量已回滿（\(maximum)/\(maximum)）"
        if refuge != nil {
            showHint(message, glyph: .battery, seconds: 6, options: .init(batteryFraction: 1, allowResting: true))
            return true
        }
        if emotesEnabled {
            view.emote = EmoteParticle(text: "⚡️", color: PetIcons.lime, duration: 3.2, startXFrac: 0.78, startYFrac: 0.62, driftX: reduceMotionEnabled ? 0 : 4)
        }
        speak("full", notice: message, full: true)
        if state == .idle && seat == nil && !quiet && !passThrough && !reduceMotionEnabled {
            facingLeft = false
            enterState(.action, clip: "greeting", now: PetRuntime.uptime(), autonomous:true)
        }
        return true
    }

    @objc func refreshHoYoLABFromMenu() {
        guard !screensAsleep, energy.canRefresh else { return }
        energy.refresh(userInitiated: true)
        if energy.canRecover {
            _ = runHoYoLABLinkForm(energy, recovering: true)
        }
        settingsWindow?.updateEnergyStatus()
    }

    private func clearEnergyHint() {
        lastBatteryPillAt = 0
        hoverEnergyHint = false
        if hintView?.glyph == .battery {
            hideHint()
            hintView?.batteryFraction = nil
        }
    }

    @objc func unlinkHoYoLAB() {
        guard energy.linked || energy.needsCleanup else { return }
        if energy.linked {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "解除目前帳號 \(energy.maskedRole)？"
            alert.informativeText = energy.temporary
                ? "將清除本次連動資料和電量快照。更換帳號需重新連動。"
                : "將停止同步，清除此裝置上的連動憑證與電量快照。更換帳號或改用僅本次連動，請在清除後重新連動。"
            alert.addButton(withTitle:"取消")
            alert.addButton(withTitle:"解除並清除").hasDestructiveAction = true
            guard alert.runModalOnSettings(settingsWindow?.window) == .alertSecondButtonReturn else { return }
        }
        refreshingReminder = nil
        stopEnergyTimer()
        let result = energy.unlink()
        energy.updated = nil
        clearEnergyHint()
        reminderBanner = nil
        view.emote = nil
        settingsWindow?.reloadReminders()
        if !result.ok {
            showHint(result.error, glyph: .warning, seconds: 5)
        }
        syncMenu()
    }

    @objc func setupHoYoLAB() {
        guard runHoYoLABLinkForm(energy) else { return }
        clearEnergyHint()
        startHoYoLABIfLinked()
        settingsWindow?.reload()
        syncMenu()
    }

}
