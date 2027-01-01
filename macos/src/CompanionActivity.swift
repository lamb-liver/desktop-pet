import AppKit
import Foundation
import CoreGraphics

// Foreground rules, multi-monitor placement, and game refuge.
extension Companion3D {
    func updateAppObservers() {
        foregroundEventMonitor.removeAll()
        guard !companionOnly, startupPhase != .terminating else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in Self.appNotifications {
            foregroundEventMonitor.observe(center, name: name) { [weak self] note in self?.applicationsChanged(note) }
        }
    }

    func toggleCompanionOnly() {
        companionOnly.toggle()
        DesktopFlag.companionOnly.save(companionOnly, to: PetRuntime.defaults)
        updateAppObservers()
        if companionOnly {
            // A running WindowServer call can finish. Discard it even after a quick off/on cycle.
            desktopMonitor.reset()
            applyForegroundRule(.automatic, name: nil)
            clearPreview()
            perch = PerchObservation()
            trackedWindow = .zero
            if seat != nil || hop != nil {
                dropToFloor(now: PetRuntime.uptime())
            } else if visit != nil {
                visit = nil
                cancelPendingTurn()
                beginStopWalk(now: PetRuntime.uptime())
            }
        }
        refreshActivity()
    }

    func setRule(_ identifier:String, _ rule:AppRule) {
        let id = identifier.lowercased()
        guard !id.isEmpty, id != Bundle.main.bundleIdentifier?.lowercased() else { return }
        appRules[id] = rule == .automatic ? nil : rule
        extraGames = Set(appRules.filter { $0.value == .rest }.keys)
        AppRule.save(appRules, to: PetRuntime.defaults, legacyGames: extraGames)
        refreshActivity()
    }

    @objc func selectGame() {
        guard !companionOnly else { return }
        let picker = NSOpenPanel()
        picker.title = "選擇應用程式"
        picker.directoryURL = URL(fileURLWithPath:"/Applications")
        picker.allowedContentTypes = [.application]
        guard picker.runModalOnSettings(settingsWindow?.window) == .OK, let url = picker.url,
              let id = Bundle(url: url)?.bundleIdentifier?.lowercased() else { return }
        if let rule = presentAppRuleAlert(
            title: "設定「\(url.deletingPathExtension().lastPathComponent)」",
            info: "安靜穿透和收起只在前景生效。避開所在螢幕會偵測可見視窗，沒有合適的位置時暫時收起。",
            current: appRules[id] ?? .rest
        ) {
            setRule(id, rule)
        }
    }

    func applyForegroundRule(_ rule: AppRule, name: String?, identifier: String? = nil) {
        foregroundRuleID = rule == .automatic ? nil : identifier
        let entering = rule == .quiet
        foregroundRule = rule
        ruleName = name
        guard entering != ruleQuiet else { return }
        ruleQuiet = entering
        interaction.interrupt()
        let now = PetRuntime.uptime()
        if entering {
            queuedAction = nil
            view.emote = nil
            visit = nil
            cancelGrab(dropIfDragged: true, cause: .release, now: now)
            if hop != nil { dropToFloor(now:now) }
            else if state == .walk || state == .startWalk { beginStopWalk(now: now) }
        } else if !quiet {
            nextLifeAt = now + 18
            nextVisitAt = now + 15
            if seat != nil { standAt = now + 30 }
        }
        refreshPointerControls()
    }

    func refreshPointerControls() {
        guard let panel else { return }
        if passThrough {
            cancelAllInteraction()
            setHoverBar(visible: false, animated: false)
        }
        updateHit(at: PetRuntime.cursor())
        closePanel?.ignoresMouseEvents = passThrough || !status.interactive || !panel.isVisible
        syncMenu()
    }

    @objc func applicationsChanged(_ note: Notification) {
        guard startupPhase != .terminating else { return }
        if companionOnly && Self.appNotifications.contains(note.name) { return }
        // Actual foreground/Space/sleep events supersede an asynchronous
        // snapshot. Ordinary activity polling leaves its epoch intact.
        desktopMonitor.environmentChanged()
        nextWindowCheck = 0
        if note.name == NSWorkspace.screensDidSleepNotification {
            handleScreenSleep()
            return
        }
        if note.name == NSWorkspace.didWakeNotification || note.name == NSWorkspace.screensDidWakeNotification {
            resetSeatObservation()
            // A system wake can precede display wake with the screens still dark.
            if note.name == NSWorkspace.screensDidWakeNotification { screensAsleep = false }
            previousTime = PetRuntime.uptime()
            desktopMonitor.clearOwners()
        } else if (note.name == NSWorkspace.didTerminateApplicationNotification || note.name == NSWorkspace.didLaunchApplicationNotification),
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
            desktopMonitor.invalidate(app.processIdentifier)
        }
        if note.name == NSWorkspace.activeSpaceDidChangeNotification {
            cancelAllInteraction()
            prepareDesktopChange()
        }
        // Only the finished scan may bring the panels to the front.
        refreshActivity()
    }

    private func handleScreenSleep() {
        cancelGrab(dropIfDragged: true)
        screensAsleep = true
        // Withdraw every panel before wake can expose the previous desktop.
        if panel != nil {
            if shielded == false { revealAfterScan = true }
            applyProtection(true, now: PetRuntime.uptime())
        }
        scheduleTickTimer()
        scheduleActivity()
    }

    private func prepareDesktopChange() {
        guard let panel, shielded == false else { return }
        desktopChangePending = true
        closePanel?.orderOut(nil)
        hideHoverChrome()
        // Keep AppKit's mouse capture when another display is connected.
        if !PetRuntime.screens().contains(where: { $0 == screen }) {
            cancelGrab()
            clearPreview()
        }
        if held == nil { panel.orderOut(nil) }
    }

    @objc func displayChanged() {
        guard startupPhase != .terminating else { return }
        desktopMonitor.environmentChanged()
        guard checkSessionScreen() else { return }
        prepareDesktopChange()
        settingsWindow?.reloadDesktop()
        refreshActivity()
    }

    @objc func refreshActivity() { evaluateActivity(endingSnooze: false) }


    func evaluateActivity(endingSnooze cancel: Bool, windowList: CFArray? = nil, usedPrefetch: Bool = false) {
        // Notifications may arrive before the startup pack and panels are ready.
        guard startupPhase != .terminating, panel != nil, closePanel != nil else { return }
        let now = PetRuntime.uptime()
        // An asynchronous scan re-enters here. Update timers and menus once,
        // after the result, instead of rebuilding them on both passes.
        var waitingForScan = false
        var checkDueNotices = false
        defer {
            if !waitingForScan {
                // Preserve the former LIFO order: notices before clocks and menu.
                if checkDueNotices {
                    checkReminders(now: now)
                    if energy.linked { checkHoYoLABFull() }
                }
                scheduleTickTimer()
                scheduleActivity()
                syncMenu()
            }
        }
        guard !screensAsleep else { return }
        guard checkSessionScreen() else { return }
        expirePass(at: PetRuntime.now())
        if now >= nextBatteryCheck {
            nextBatteryCheck = now + 15
            onBatteryPower = isRunningOnBatteryPower()
        }
        checkDueNotices = true
        if let until = snoozeUntil {
            if !cancel && PetRuntime.now() < until {
                revealAfterScan = false
                applyProtection(true, now: now)
                return
            }
            snoozeUntil = nil
            revealAfterScan = true
        }
        // Keep sleep and manual hiding above this branch, and all desktop queries below it.
        if companionOnly {
            revealAfterScan = false
            applyProtection(false, now: now, immediate: true)
            keepPetFrontIfNeeded()
            return
        }
        let frontApp = PetRuntime.frontApp()
        if foregroundRule == .hide { revealAfterScan = true }
        let identifier = frontApp?.bundleIdentifier?.lowercased()
        let rule = identifier.flatMap { appRules[$0] } ?? .automatic
        applyForegroundRule(rule, name: rule == .automatic ? nil : frontApp?.localizedName, identifier: identifier)
        if rule == .hide {
            revealAfterScan = false
            applyProtection(true,now:now)
            return
        }
        if !usedPrefetch && PetRuntime.windows == nil && !testing {
            waitingForScan = true
            desktopMonitor.scan(front: frontApp?.processIdentifier, retry: { [weak self] in
                self?.refreshActivity()
            }) { [weak self] list in
                self?.evaluateActivity(endingSnooze: false, windowList: list, usedPrefetch: true)
            }
            return
        }
        let screens = PetRuntime.screens()
        let list = usedPrefetch ? windowList : PetRuntime.activityWindows()
        guard let list, let layout = makeDisplayLayout(screens: screens) else {
            applyProtection(true, now: now)
            return
        }
        let decision = desktopMonitor.destination(for: list, frontApp: frontApp, ruleQuiet: ruleQuiet,
            extraGames: extraGames, displays: layout.displays, preferred: layout.preferred,
            now: now, avoidFullscreen: avoidFullscreen)
        let reveal = revealAfterScan
        revealAfterScan = false
        switch decision.route {
        case .normal: applyProtection(false, now: now, immediate: reveal)
        case .hidden: applyProtection(true, now: now)
        case .rest(let i): restOnDisplay(screens[i], now: now)
        }
        keepPetFrontIfNeeded()
    }

    private func makeDisplayLayout(screens: [NSScreen]) -> (displays: [RoutingDisplay], preferred: Int?)? {
        guard let top = screens.first?.frame.maxY, let closePanel else { return nil }
        let displays = screens.map { display in
            let size = display == screen ? panelSize : PetSizes.size(rememberedWidth(display))
            let fits = allowed(display) && display.visibleFrame.width >= max(size.width, closePanel.frame.width) + 24 &&
                display.visibleFrame.height >= size.height + closePanel.frame.height + 24
            let desktopTop = max(0, display.frame.maxY - display.visibleFrame.maxY)
            let notchTop: CGFloat
            if #available(macOS 12.0, *) { notchTop = display.safeAreaInsets.top }
            else { notchTop = 0 }
            return RoutingDisplay(frame: AppKitRect(display.frame).quartz(top: top), fits: fits,
                                  notchTopInset: notchTop, desktopTopInset: desktopTop)
        }
        return (displays, screens.firstIndex { $0 == screen })
    }

    func applyProtection(_ hide: Bool, now: Double, immediate: Bool = false) {
        guard let panel else { return }
        defer { updateEnergySchedule() }
        if !hide && !immediate && (shielded == true || refuge != nil) {
            if clearSince == nil { clearSince = now }
            guard now - (clearSince ?? now) >= 2.0 else { return }
        }
        clearSince = nil
        if desktopChangePending {
            desktopChangePending = false
            if !hide && shielded == false && refuge == nil {
                reconcileDisplays()
                if !panel.isVisible { panel.orderFrontRegardless() }
                return
            }
        }
        guard shielded != hide || refuge != nil else { return }
        let wasResting = refuge != nil
        refuge = nil; shielded = hide
        if hide { enterProtection(now: now, wasResting: wasResting) }
        else { exitProtection(now: now, wasResting: wasResting) }
    }

    private func enterProtection(now: Double, wasResting: Bool) {
        if activeClipID == "seatpat" {
            enterState(.perched, clip: "perch", now: now)
            view.endBlend()
        }
        cancelAllInteraction()
        view.emote = nil
        clearPreview()
        cancelPendingTurn()
        panel?.orderOut(nil)
        closePanel?.orderOut(nil)
        hideHoverChrome()
        hintPanel?.orderOut(nil)
        pack.trimCache()
        view.clearDetail()
        if hop != nil || wasResting { dropToFloor(now: now) }
        visit = nil
        nextWindowCheck = 0
    }

    private func exitProtection(now: Double, wasResting: Bool) {
        resetSeatObservation()
        if placement.beforeRefuge != nil { returnFromRefuge() }
        else if let cur = screen, !PetRuntime.screens().contains(cur) { restoreLastPlacement() }
        else {
            let floor = screen.map { floorOrigin(in: $0.visibleFrame) } ?? 4
            let isFloatingAboveFloor = !freeRoamDesktop && seat == nil &&
                position.y > floor + 0.5 && state != .falling
            if wasResting || isFloatingAboveFloor { dropToFloor(now: now) }
        }
        nextWindowCheck = 0
        positionCloseButton()
        previousTime = now
        reconcileDisplays()
        panel?.orderFrontRegardless()
        keepPetFrontIfNeeded()
    }
}
