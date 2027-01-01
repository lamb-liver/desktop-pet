// Exercise AppKit event handlers directly, without sending clicks to other apps.
func verifyIntroHintAndReplay() {
    let seen = "pet.seenIntroHint"
    p.panel.orderFrontRegardless()
    p.maybeShowIntroHint()
    check(!prefs.bool(forKey: seen), "no intro before the hint window exists")
    p.setupDiscoverabilityChrome()
    p.shielded = true
    p.maybeShowIntroHint()
    check(!prefs.bool(forKey: seen), "avoidance defers first use")
    p.shielded = false
    p.maybeShowIntroHint()
    let intro = Product.introHintText(menuBar: true)
    check(prefs.bool(forKey: seen) && p.hintView?.text == intro && p.hintPanel?.isVisible == true, "first visible intro")
    p.hideHoverChrome()
    p.maybeShowIntroHint()
    check(p.hintPanel?.isVisible == false, "no repeated intro")
    p.panel.orderOut(nil)
    p.replayIntroHint()
    check(p.introReplayPending && !prefs.bool(forKey: seen), "hidden replay waits")
    p.panel.orderFrontRegardless()
    let long = String(repeating: "長提示", count: 150)
    p.showHint(long, glyph: .warning, seconds: 5)
    p.maybeShowIntroHint()
    check(p.introReplayPending && area.contains(p.hintPanel!.frame) &&
          p.hintView?.accessibilityValue() as? String == long, "keep current warning and full accessible text")
    p.hideHoverChrome()
    p.maybeShowIntroHint()
    check(!p.introReplayPending && prefs.bool(forKey: seen) && p.hintView?.text == intro, "pending replay shown")
    p.hideHoverChrome()
    print("PASS first use, deferred replay and accessible long hints")
}

private final class PointerControlFixture {
    let bar: PetHoverBarView
    let hp: NSPanel
    var time = PetRuntime.uptime()
    let center: CGPoint

    init() {
        p.showCloseButton = true
        p.closePanel.alphaValue = 0
        p.panel.orderFrontRegardless()
        p.syncMenu()
        bar = p.hoverBar!
        hp = p.hoverPanel!
        center = Self.currentHoverPoint()
        mockCursor = center
    }

    private static func currentHoverPoint() -> CGPoint {
        let box = p.panel.frame
        for y in stride(from: box.midY, through: box.minY, by: -2) {
            for x in stride(from: box.minX, through: box.maxX, by: 2) {
                let pt = CGPoint(x: x, y: y)
                if p.acceptsPointer(at: pt) { return pt }
            }
        }
        fatalError("missing lower-body target")
    }

    func hoverPoint() -> CGPoint { Self.currentHoverPoint() }

    func reveal() {
        time += 1
        p.updateHoverChrome(cursor: center, now: time)
        p.updateHoverChrome(cursor: center, now: time + Product.hoverDelay + 0.05)
        check(hp.isVisible && !hp.ignoresMouseEvents, "toolbar responds after dwell")
    }

    func event(_ type: NSEvent.EventType, _ y: CGFloat, _ dx: CGFloat = 0) -> NSEvent {
        let x = 4 + PetHoverBarView.buttonWidth * 1.5 + dx
        return NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [],
            timestamp: time, windowNumber: hp.windowNumber, context: nil, eventNumber: 0,
            clickCount: 1, pressure: 1)!
    }
}

private func verifyAccessibleMenus(_ fixture: PointerControlFixture) {
    let center = fixture.center, bar = fixture.bar
    check(p.view.isAccessibilityEnabled() && p.view.accessibilityRole() == .menuButton, "pet menu is discoverable")
    assertOpensContextMenu("right click") {
        let evt = NSEvent.mouseEvent(with:.rightMouseDown, location:p.panel.convertPoint(fromScreen:center),
            modifierFlags:[], timestamp:fixture.time, windowNumber:p.panel.windowNumber,context:nil,
            eventNumber:1,clickCount:1,pressure:1)!
        p.view.rightMouseDown(with:evt)
    }
    assertOpensContextMenu("Control click") {
        let evt = NSEvent.mouseEvent(with:.leftMouseDown, location:p.panel.convertPoint(fromScreen:center),
            modifierFlags:[.control], timestamp:fixture.time, windowNumber:p.panel.windowNumber,context:nil,
            eventNumber:2,clickCount:1,pressure:1)!
        p.view.mouseDown(with:evt)
    }
    assertOpensContextMenu("accessibility") { check(p.view.accessibilityPerformShowMenu(),"show pet menu") }
    fixture.reveal()
    let controls = bar.accessibilityChildren() as! [NSAccessibilityElement]
    check(controls.map { $0.accessibilityLabel() ?? "" } == ["選單","滑鼠穿透","立即收起"],"three accessible commands")
    check(controls.allSatisfy { $0.accessibilityRole() == .button && $0.isAccessibilityEnabled() }, "toolbar enabled")
    let original = bar.state
    bar.state = HoverBarState(passThrough: true, enabled: false,
                             passHotkey: HotkeyChord(assigned: true, key: 1, registered: true, label: "⌘P"))
    let cell = bar.cellRect(.passThrough)
    check(controls[1].accessibilityLabel() == "恢復互動" && !controls[1].isAccessibilityEnabled() &&
          !controls[1].accessibilityPerformPress(), "cached accessibility element reads current state and rejects disabled action")
    let tip = bar.view(bar, stringForToolTip: 0, point: CGPoint(x: cell.midX, y: cell.midY), userData: nil)
    check(tip.contains("恢復互動") && tip.contains("⌘P"), "tooltip is owned by view and reflects current chord")
    bar.state = original

    assertOpensContextMenu("toolbar") { check(controls[0].accessibilityPerformPress(), "press first button") }
    check(!controls[1].accessibilityPerformPress(), "hidden button cannot run")
    fixture.reveal()
    check(controls[1].accessibilityPerformPress() && p.passThrough, "accessible pass-through")
    check(!p.view.accessibilityPerformShowMenu() && !controls[1].accessibilityPerformPress(), "pass-through rejects menu and stale button")
    p.toggleLockClickThrough()
    print("PASS native menus from right click, Control click, accessible character and toolbar, pass-through guard")
}

private func verifyToolbarAndPassThrough(_ fixture: PointerControlFixture) {
    let center = fixture.center, bar = fixture.bar, hp = fixture.hp
    let mid = bar.bounds.midY
    do {
        let originalButtons = PetRuntime.buttons
        defer { PetRuntime.buttons = originalButtons }
        PetRuntime.buttons = { 1 }
        p.updateHoverChrome(cursor: center, now: fixture.time)
        p.updateHoverChrome(cursor: center, now: fixture.time + 0.5)
        check(!hp.isVisible && hp.ignoresMouseEvents, "external drag cannot reveal toolbar")
    }
    fixture.reveal()
    for (dx, y) in [(CGFloat(0), -4), (0, bar.bounds.maxY + 4), (PetHoverBarView.buttonWidth, mid)] {
        bar.mouseDown(with: fixture.event(.leftMouseDown, mid))
        bar.mouseDragged(with: fixture.event(.leftMouseDragged, y, dx))
        bar.mouseUp(with: fixture.event(.leftMouseUp, y, dx))
        check(!p.passThrough, "release outside toolbar button cancels")
    }
    func expectPass(_ source: String) {
        check(p.passThrough && p.panel.ignoresMouseEvents && hp.ignoresMouseEvents &&
              p.closePanel.ignoresMouseEvents && p.hintPanel?.ignoresMouseEvents == true,
              "immediate pass on all surfaces: " + source)
        check(!hp.isVisible && !p.closePanel.isVisible, "controls withdrawn: " + source)
        p.grab(center)
        check(p.held == nil, "late mouse-down rejected: " + source)
        for i in 1...30 {
            fixture.time += 0.05
            let cursor = i.isMultiple(of: 2) ? center : p.panel.frame.origin
            p.updateHoverChrome(cursor: cursor, now: fixture.time)
            check(!p.updateHit(at: cursor) && hp.ignoresMouseEvents && !hp.isVisible &&
                  p.closePanel.ignoresMouseEvents, "pass sustained: " + source)
        }
    }
    bar.mouseDown(with: fixture.event(.leftMouseDown, mid))
    do {
        let originalButtons = PetRuntime.buttons
        defer { PetRuntime.buttons = originalButtons }
        PetRuntime.buttons = { 1 }
        p.updateHoverChrome(cursor: CGPoint(x: hp.frame.midX, y: hp.frame.midY), now: fixture.time + 0.6)
    }
    bar.mouseUp(with: fixture.event(.leftMouseUp, mid))
    expectPass("manual")
    check(p.hintView?.text.contains("懸停") == false, "pass hint only lists usable controls")
    p.toggleLockClickThrough()
    check(!p.passThrough && !p.closePanel.ignoresMouseEvents && p.closePanel.isVisible, "close button restored")
    fixture.reveal()
    bar.mouseDown(with: fixture.event(.leftMouseDown, mid))
    p.temporaryPass()
    expectPass("timed")
    p.applyForegroundRule(.quiet, name: "test")
    p.endTemporaryPass()
    expectPass("rule remains")
    p.applyForegroundRule(.automatic, name: nil)
    fixture.reveal()
    bar.mouseUp(with: fixture.event(.leftMouseUp, mid))
    check(!p.passThrough, "stale release after pass cannot toggle it again")
    p.applyForegroundRule(.quiet, name: "test")
    expectPass("rule alone")
    p.applyForegroundRule(.automatic, name: nil)
    fixture.reveal()
    let away = CGPoint(x: -9000, y: -9000)
    p.updateHoverChrome(cursor: away, now: fixture.time + 1)
    p.updateHoverChrome(cursor: away, now: fixture.time + 2)
    check(hp.ignoresMouseEvents, "fading toolbar is immediately click-through")
    p.hideHoverChrome()
    mockCursor = away
    p.showCloseButton = false
    p.syncMenu()
    print("PASS toolbar bounds, stale releases, manual, timed, rule pass and fade-out")
}

private func verifySideToolbarPlacement(_ fixture: PointerControlFixture) {
    let hp = fixture.hp
    // Force the side placement while seated on a nearly screen-high window.
    do {
        let originalWindows = PetRuntime.windows
        defer { PetRuntime.windows = originalWindows }
        for width in PetSizes.presets {
            p.move(to:display, fraction:0.5)
            p.requestWidth(width)
            let top = area.maxY - p.panelSize.height * (1-CGFloat(p.pack.manifest.seatYFrac)) - 8
            let box = CGRect(x:area.midX-340, y:top-220, width:680, height:220)
            PetRuntime.windows = { _ in [(CGWindowID(120),box)] }
            check(p.tryPerch(at: CGPoint(x:box.midX,y:top)), "near-top seat")
            let start = fixture.hoverPoint()
            fixture.time += 5
            p.updateHoverChrome(cursor:start, now:fixture.time)
            p.updateHoverChrome(cursor:start, now:fixture.time+0.9)
            check(hp.isVisible && area.contains(hp.frame) &&
                  !hp.frame.intersects(Safety.titlebarStrip(box)), "side toolbar clear of titlebar")
            let end = CGPoint(x: hp.frame.maxX - 10, y: hp.frame.maxY - 2)
            fixture.time += 0.9
            for step in 1...40 {
                let t = CGFloat(step) / 40
                fixture.time += 0.05
                let point = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
                p.updateHoverChrome(cursor: point, now: fixture.time)
                check(!hp.ignoresMouseEvents, "slow diagonal to side toolbar")
            }
            p.updateHoverChrome(cursor: end, now: fixture.time + 1)
            check(!hp.ignoresMouseEvents, "hold on far edge")
            check(PetRuntime.buttons() == 0 && !p.panel.isKeyWindow && !hp.isKeyWindow, "hover does not claim focus")
            p.hideHoverChrome()
        }
    }
    p.move(to:display, fraction:0.5)
    p.requestWidth(144)
    print("PASS side toolbar clear of window controls at four sizes")
    p.panel.orderOut(nil)
}

func expectVisible() {
    let start = CACurrentMediaTime()
    waitUntil(1) { p.panel.isVisible && p.status.interactive }
    check(p.panel.isVisible && p.status.interactive && p.shielded == false && p.snoozeUntil == nil, "manual reveal without game cooldown")
    print("reveal ms", Int((CACurrentMediaTime() - start) * 1000))
}
// Exercise the same NSAlert used by Finder reopen, including disabled actions.
func reopen(_ action: String, reveal: Bool, restore: Bool) {
    var clicked = false
    withModalPoll(label: "recovery alert", poll: { timer in
        guard let root = NSApp.modalWindow?.contentView else { return }
        let controls = root.descendants(of: NSButton.self)
        check(controls.first { $0.title == "顯示角色" }?.isEnabled == reveal, "reveal availability")
        check(controls.first { $0.title == "恢復互動" }?.isEnabled == restore, "restore availability")
        guard let button = controls.first(where: { $0.title == action && $0.isEnabled }) else {
            fatalError("missing recovery action")
        }
        timer.invalidate()
        let activeDialog = NSApp.modalWindow
        p.handleRelaunchRecovery()
        check(NSApp.modalWindow === activeDialog, "repeated reopen keeps a single dialog")
        clicked = true
        button.performClick(nil)
    }, action: {
        check(!p.applicationShouldHandleReopen(NSApp, hasVisibleWindows:p.panel.isVisible) && clicked,
              "reopen shows usable recovery dialog")
    })
}
func makeTimedHideItem(minutes: Int = 10) -> NSMenuItem {
    let item = NSMenuItem()
    item.tag = minutes
    return item
}

func verifyReopenRecovery() {
    // Recovery must be usable even when no status item, toolbar or key is available.
    p.toggleHoverChrome()
    check(!p.hoverChromeEnabled && !p.globalHotkeysEnabled && p.statusItem == nil, "no other control entry")
    p.toggleHideShow()
    check(!p.panel.isVisible && p.timer == nil, "hide stops tick")
    check(Safety.canRevealCharacter(p.currentRecoveryState()), "relaunch must allow revealing a manually hidden pet")
    reopen("顯示角色", reveal:true, restore:false)
    expectVisible()
    let timedHide = makeTimedHideItem()
    p.temporaryPass()
    p.hideFor(timedHide)
    check(!p.panel.isVisible && p.currentRecoveryState().hideReason.contains("計時"), "timed hide")
    check(Safety.recoverySummary(p.currentRecoveryState()).contains("保留穿透設定"), "explain independent controls")
    reopen("顯示角色", reveal:true, restore:true)
    expectVisible()
    check(p.passThrough && p.panel.ignoresMouseEvents, "revealing does not cancel temporary pass")
    reopen("恢復互動", reveal:false, restore:true)
    check(!p.passThrough && p.temporaryUntil == nil, "restore cancels temporary pass")
    p.toggleLockClickThrough()
    p.applyForegroundRule(.quiet, name:"Test")
    let combined = p.currentRecoveryState()
    check(!Safety.canRestoreInteraction(combined) && combined.passReason.contains("Test") &&
          combined.passReason.contains("手動"), "show both pass sources")
    reopen("關閉", reveal:false, restore:false)
    p.recoverInteraction()
    check(p.lockClickThrough && p.passThrough, "rule cannot silently clear manual pass")
    p.applyForegroundRule(.automatic, name:nil)
    reopen("恢復互動", reveal:false, restore:true)
    check(!p.passThrough && !p.hoverChromeEnabled, "manual pass recovers without changing toolbar")
    p.toggleHoverChrome()
    print("PASS reopen dialog, manual and timed hide, pass-through and overlapping rules")
}

func verifyHeldReminder() {
    let due = LocalReminder(kind: .rest, fireAt: Date(timeIntervalSinceNow: -12))
    p.emotesEnabled = false
    p.reminders = [due]
    due.save(prefs)
    p.toggleHideShow()
    let saved = LocalReminder.load(prefs)
    check(p.shielded == true && p.activeReminder == due && saved?.kind == due.kind &&
          abs(saved?.fireAt.timeIntervalSince(due.fireAt) ?? 1) < 0.001,
          "hide at deadline keeps reminder across restart")
    check(p.activityTimer == nil, "no repeated deadline while hidden")
    p.reminders = [saved].compactMap { $0 }
    p.toggleHideShow()
    expectVisible()
    check(p.activeReminder == nil && LocalReminder.load(prefs) == nil && p.reminderInspectLine() == due.kind.banner,
          "once after display scan, even with emotes disabled")
    let menu = NSMenu()
    p.populate(menu, context:false)
    let reminderMenu = menu.item(withTitle:"提醒")?.submenu
    check(reminderMenu?.items.contains(where: { $0.title.contains(due.kind.banner) }) == true,
          "delivered notice is readable in the reminder menu")
    p.checkReminders(now:PetRuntime.uptime()+61)
    check(p.reminderInspectLine() == nil,"banner expires once")
    p.reminders = [LocalReminder(kind:.water, fireAt:Date(timeIntervalSinceNow:-1900))]
    p.checkReminders(now:PetRuntime.uptime()+62)
    check(p.activeReminder == nil && p.reminderInspectLine() == nil,"stale water is skipped without residual banner")
    p.emotesEnabled = true
    let wake = Date()
    let dueWater = LocalReminder(kind:.water, fireAt:wake.addingTimeInterval(-10800), interval:2700)
    let dueRest = LocalReminder(kind:.rest, fireAt:wake.addingTimeInterval(-10800), interval:3600)
    let t = PetRuntime.uptime() + 70
    p.reminders = [dueWater,dueRest]
    p.remindersChanged()
    p.reminders = LocalReminder.restore(prefs)
    p.checkReminders(now:t, at:wake)
    check(p.reminderBanner?.text == dueWater.kind.banner && p.activeReminder?.id == dueRest.id,
          "three hours asleep, first repeat delivered once")
    p.checkReminders(now:t+1, at:wake.addingTimeInterval(1))
    check(p.activeReminder?.id == dueRest.id, "simultaneous reminders wait for the first bubble")
    p.checkReminders(now:t+6, at:wake.addingTimeInterval(6))
    check(p.reminderBanner?.text == dueRest.kind.banner &&
          p.reminders.map { $0.fireAt.timeIntervalSince(wake) } == [2700,3600], "repeat anchored at wake")
    p.reminders = LocalReminder.restore(prefs)
    p.checkReminders(now:t+10, at:wake.addingTimeInterval(10))
    check(p.activeReminder?.id == dueWater.id, "restart does not replay")
    p.reminders = []
    p.reminderBanner = nil
    p.nextReminderPresentation = 0
    p.remindersChanged()
    print("PASS reminder held through hide, delivered after reveal, stale water skipped")
}
func verifyRapidHideReversals() {
    for _ in 0..<50 {
        p.hotkeyToggleHide()
        p.toggleSnooze()
        // The pending completion may never cancel this newer hide.
        p.hotkeyToggleHide()
        waitUntil(0.025)
        check(p.snoozeUntil == .distantFuture && !p.panel.isVisible && p.timer == nil, "latest hide wins")
        p.toggleSnooze()
        expectVisible()
    }
    p.toggleHideShow()
    p.snoozeUntil = Date.distantPast
    p.refreshActivity()
    expectVisible()
    p.applyProtection(true, now: 10)
    check(!Safety.canRevealCharacter(p.currentRecoveryState()), "automatic avoidance cannot be bypassed")
    p.recoverShowCharacter()
    check(!p.panel.isVisible, "blocked display remains hidden")
    p.applyProtection(false, now: 10.1)
    check(!p.panel.isVisible, "automatic avoidance still has cooldown")
    p.applyProtection(false, now: 12.2)
    check(p.panel.isVisible, "automatic avoidance recovers")
    p.toggleHideShow()
    print("PASS manual and timed reveal, 50 rapid reversals, automatic avoidance cooldown")
}

// Count calls only. No real foreground app, window list or title is read here.
func verifyDesktopChecks() {
    let front = PetRuntime.frontApp, scan = PetRuntime.activityWindows, windows = PetRuntime.windows
    defer { PetRuntime.frontApp = front; PetRuntime.activityWindows = scan; PetRuntime.windows = windows }
    var apps = 0, lists = 0
    PetRuntime.frontApp = { apps += 1; return nil }
    PetRuntime.activityWindows = { lists += 1; return [] as NSArray }
    PetRuntime.windows = { _ in [] } // Use the synchronous test path.
    p.refreshActivity()
    check(apps == 0 && lists == 0 && p.timer == nil, "manual hide skips foreground and geometry checks")
    p.toggleSnooze()
    check(!p.avoidFullscreen && apps > 0 && lists > 0, "game routing still checks with fullscreen avoidance off")
    p.toggleHideShow()
    print("PASS manual hide and fullscreen preference have distinct desktop privacy effects")
}

// Queue a desktop change before the previous scan can return to the main run loop.
func verifyRoutingDuringWake() {
    let original = PetRuntime.activityWindows
    defer { PetRuntime.activityWindows = original }
    func notify(_ name: Notification.Name) { p.applicationsChanged(Notification(name: name)) }
    func withdrawn() -> Bool {
        !p.panel.isVisible && !p.closePanel.isVisible && p.hoverPanel?.isVisible == false &&
            p.hintPanel?.isVisible == false && p.timer == nil
    }
    let clear: () -> CFArray? = { [] as NSArray }
    PetRuntime.activityWindows = clear
    p.toggleSnooze()
    expectVisible()
    p.showCloseButton = true
    p.syncMenu()
    p.startTemporaryPass(until: Date(timeIntervalSinceNow: 0.1))
    check(p.hintPanel?.isVisible == true && p.passThrough, "temporary pass hint before sleep")
    p.refreshActivity()
    notify(NSWorkspace.screensDidSleepNotification)
    check(withdrawn() && p.activityTimer == nil, "sleep withdraws all panels and timers")
    let due = LocalReminder(kind: .rest, fireAt: Date(timeIntervalSinceNow: -1))
    p.reminders = [due]
    due.save(prefs)
    waitUntil(0.15)
    check(withdrawn() && p.activeReminder == due && p.activityTimer == nil, "pre-sleep scan discarded")
    notify(NSWorkspace.didWakeNotification)
    waitUntil(0.05)
    check(withdrawn() && p.activeReminder == due, "system wake alone does not deliver reminders")
    notify(NSWorkspace.screensDidWakeNotification)
    expectVisible()
    check(!p.passThrough && p.temporaryUntil == nil && p.activeReminder == nil &&
          p.reminderInspectLine() == due.kind.banner, "expire pass and deliver due reminder after wake")
    p.checkReminders(now: PetRuntime.uptime()+61)
    p.showCloseButton = false
    p.toggleHideShow()
    p.reminders = [due]
    due.save(prefs)
    p.toggleSnooze()
    // An unavailable current snapshot must take precedence over the stale clear one.
    PetRuntime.activityWindows = { nil }
    for _ in 0..<10 { notify(NSWorkspace.activeSpaceDidChangeNotification) }
    waitUntil(0.4) { p.activityTimer != nil }
    check(p.activityTimer != nil && withdrawn() && p.activeReminder == due,
          "a superseded scan cannot reveal the pet or consume a reminder")
    PetRuntime.activityWindows = clear
    p.refreshActivity()
    expectVisible()
    check(p.activeReminder == nil && p.reminderInspectLine() == due.kind.banner, "delivery on fresh clear scan")
    p.toggleHideShow()
    print("PASS sleep, system wake, display wake, pass expiry and stale Space scans")
}

// Use a running app's identity only. All windows and rules below are isolated fixtures.
func verifySleepingRules() {
    guard let owner = NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.finder").first,
          let id = owner.bundleIdentifier else { print("SKIP sleeping rules without Finder"); return }
    let original = PetRuntime.activityWindows, front = PetRuntime.frontApp
    defer { PetRuntime.activityWindows = original; PetRuntime.frontApp = front }
    PetRuntime.frontApp = { owner }
    let screens = NSScreen.screens
    guard let primary = screens.first else { print("SKIP sleeping rules without screens"); return }
    let rows = screens.enumerated().map { i, screen -> NSDictionary in
        let box = CGRect(x: screen.frame.minX, y: primary.frame.maxY-screen.frame.maxY,
                         width: screen.frame.width, height: screen.frame.height)
        return [kCGWindowOwnerPID: owner.processIdentifier, kCGWindowNumber: 100+i,
                kCGWindowBounds: box.dictionaryRepresentation, kCGWindowIsOnscreen: true,
                kCGWindowLayer: 0] as NSDictionary
    }
    p.avoidFullscreen = true
    // The foreground PID can change before the activation notification arrives.
    PetRuntime.frontApp = { nil }
    PetRuntime.activityWindows = { [] as NSArray }
    p.toggleSnooze()
    PetRuntime.frontApp = { owner }
    PetRuntime.activityWindows = { rows as NSArray }
    waitUntil(1) { p.activityTimer != nil }
    check(p.activityTimer != nil && !p.panel.isVisible, "foreground PID invalidates a stale clear scan")
    p.hideFor(makeTimedHideItem())
    p.applicationsChanged(Notification(name: NSWorkspace.screensDidSleepNotification))
    p.snoozeUntil = .distantPast
    p.setRule(id, .hide)
    p.applicationsChanged(Notification(name: NSWorkspace.screensDidWakeNotification))
    check(p.foregroundRule == .hide && !p.panel.isVisible && p.snoozeUntil == nil,
          "rule added during sleep outlasts timed hide")
    let previousTimer = p.activityTimer
    p.setRule(id, .automatic)
    waitUntil(1) { p.activityTimer !== previousTimer }
    check(p.activityTimer !== previousTimer && !p.panel.isVisible && p.shielded == true &&
          p.foregroundRule == .automatic,
          "full-screen presentation outlasts removed rule")
    if screens.count > 1 {
        PetRuntime.activityWindows = { [rows[0]] as NSArray }
        p.refreshActivity()
        waitUntil(1) { p.refuge != nil }
        check(p.panel.isVisible && p.screen != screens[0] && p.refuge != nil && p.panel.ignoresMouseEvents,
              "rest only on an unprotected display")
        p.showHint("test", glyph: .info, seconds: 1)
        check(p.hintPanel?.isVisible == false && !p.closePanel.isVisible, "rest suppresses ordinary overlays")
        let previousIntro = p.introSeen
        p.introSeen = false
        p.blockedIntroShown = false
        p.maybeShowIntroHint()
        check(p.blockedIntroShown && !p.introSeen && p.hintView?.text.contains("設定 → 桌面") == true &&
              p.hintPanel?.ignoresMouseEvents == true, "first launch refuge gives a reason and preserves actual intro")
        p.hideHoverChrome()
        p.introSeen = previousIntro
        let due = LocalReminder(kind:.zzzBattery, fireAt:Date(timeIntervalSinceNow:-1))
        p.reminders = [due]
        p.nextReminderPresentation = 0
        p.checkReminders(now: PetRuntime.uptime())
        check(p.reminders.isEmpty && p.hintPanel?.isVisible == true &&
              p.hintPanel?.ignoresMouseEvents == true && p.panel.ignoresMouseEvents &&
              p.screen!.visibleFrame.contains(p.hintPanel!.frame),
              "due functional reminder on safe refuge, never takes mouse or crosses screen")
        p.hideHoverChrome()
    }
    PetRuntime.activityWindows = { [] as NSArray }
    p.refreshActivity()
    waitUntil(1) { p.clearSince != nil }
    check(!p.status.interactive && p.clearSince != nil, "automatic cooldown after presentation")
    waitUntil(3.5) { p.status.interactive }
    check(p.status.interactive && p.panel.isVisible && p.screen == display, "return to original display")
    p.toggleHideShow()
    print("PASS timed hide, rule changes during sleep, presentation, cooldown and return on", screens.count, "displays")
}

// Use real AppKit screens, but simulate the connected list and desktop notifications.
func verifyDisplayRecovery() {
    let connected = NSScreen.screens
    guard connected.count >= 2 else { print("SKIP disconnect cases need two screens"); return }
    let a = connected[0], b = connected[1]
    let originalScreens = PetRuntime.screens, originalScan = PetRuntime.activityWindows
    let originalFront = PetRuntime.frontApp, originalWindows = PetRuntime.windows
    defer {
        PetRuntime.screens = originalScreens
        PetRuntime.activityWindows = originalScan
        PetRuntime.frontApp = originalFront
        PetRuntime.windows = originalWindows
    }
    PetRuntime.frontApp = { nil }
    PetRuntime.activityWindows = { [] as NSArray }
    PetRuntime.windows = { _ in [] }
    PetRuntime.screens = { [a,b] }
    verifyDisplayDisconnectAndSwap(a, b)
    verifyRefugeCooldownAndMemory(a, b)
    verifyAsyncScanSpaceSupersession(a)
}

private func verifyDisplayDisconnectAndSwap(_ a: NSScreen, _ b: NSScreen) {
    p.toggleSnooze()
    check(p.status.interactive, "clear desktop")
    p.move(to:a, fraction:0.25)
    p.requestWidth(108)
    p.rememberPosition()
    p.move(to:a, fraction:0.73)
    p.selectDisplayKey(p.screenKey(b)!)
    p.requestWidth(216)
    let saved = PositionMemory.load(prefs)
    check(saved.fixed?.key == p.screenKey(a) && saved.recent?.key == p.screenKey(b), "distinct placement records")
    let home = CGPoint(x:b.visibleFrame.midX,y:b.visibleFrame.midY)
    p.grab(CGPoint(x:p.panel.frame.midX, y:p.panel.frame.midY))
    p.drag(home)
    check(p.dragged, "drag before disconnect")
    PetRuntime.screens = { [a] }
    p.displayChanged()
    p.release(clicks:1, at:home)
    check(p.screen == a && p.panel.isVisible && a.visibleFrame.contains(p.panel.frame) &&
          p.widthPt == 108 && p.originalScreenMissing && p.held == nil && !p.dragged,
          "losing the dragged screen puts the character on the remaining screen")
    check(abs(p.horizontalFraction()-0.73)<0.001 && PositionMemory.load(prefs) == saved,
          "fallback preserves both records and horizontal fraction")
    p.grab(CGPoint(x:p.panel.frame.midX, y:p.panel.frame.midY))
    p.drag(CGPoint(x:a.visibleFrame.midX, y:a.visibleFrame.midY))
    let grab = p.held, frame = p.panel.frame
    PetRuntime.screens = { [b,a] }
    p.displayChanged()
    check(p.screen == a && p.widthPt == 108 && p.held == grab && p.dragged && p.panel.frame == frame &&
          !p.originalScreenMissing && PositionMemory.load(prefs) == saved,
          "reconnect and primary swap preserve ongoing drag")
    p.drag(home)
    check(p.screen == b && p.widthPt == 216 && abs(p.panel.frame.midX-home.x) <= 1, "drag continues onto reconnected screen")
    PetRuntime.screens = { [a,b] }
    p.displayChanged()
    p.release(clicks:1, at:home)
    check(PositionMemory.load(prefs).fixed == saved.fixed, "release leaves fixed position intact")
    p.restoreHome()
    check(p.screen == a && abs(p.horizontalFraction()-(saved.fixed?.fraction ?? -1))<0.001 && !p.originalScreenMissing, "explicit recall")
    print("PASS simulated disconnect, reattach, primary swap, release and bookmark on physical screens")
}

private func verifyRefugeCooldownAndMemory(_ a: NSScreen, _ b: NSScreen) {
    let stored = PositionMemory.load(prefs)
    p.move(to:a, fraction:0.62)
    prefs.set([p.screenKey(b)!:[1.8,0.5]], forKey:"gameSeats")
    p.showCloseButton = true
    p.syncMenu()
    p.showHint("test", glyph:.info, seconds:2)
    check(p.closePanel.isVisible && p.hintPanel?.isVisible == true, "visible before protection")
    p.restOnDisplay(b, now:10)
    check(p.panel.isVisible && p.panel.ignoresMouseEvents && b.visibleFrame.contains(p.panel.frame) &&
          !p.closePanel.isVisible && p.hintPanel?.isVisible == false && p.hoverPanel?.isVisible == false,
          "bad saved refuge cannot spill onto protected screen, overlays withdrawn immediately")
    p.rememberPosition()
    p.place()
    check(PositionMemory.load(prefs) == stored, "refuge cannot update placement")
    p.applyProtection(true, now:11)
    p.restOnDisplay(a, now:12)
    p.restOnDisplay(b, now:13)
    p.applyProtection(false, now:14)
    p.applyProtection(false, now:15.99)
    check(p.screen == b && !p.status.interactive, "last refuge retained during cooldown")
    p.applyProtection(false, now:16)
    check(p.screen == a && p.widthPt == 108 && abs(p.horizontalFraction()-0.62)<0.001 &&
          PositionMemory.load(prefs) == stored, "return to pre-refuge location, not recent or bookmark")
    p.move(to:a, fraction:0.4)
    for i in 17...26 { p.applyProtection(false, now:Double(i)) }
    check(abs(p.horizontalFraction()-0.4)<0.001, "clear scans cannot replay return")
    print("PASS overlapping refuge, hide and cooldown, single return without overwriting position")
}

private func verifyAsyncScanSpaceSupersession(_ a: NSScreen) {
    // Withhold a real asynchronous scan until both the monitor list and Space change.
    PetRuntime.windows = nil
    let gate = DispatchSemaphore(value:0)
    defer { gate.signal() }
    PetRuntime.activityWindows = { _ = gate.wait(timeout:.now()+2); return [] as NSArray }
    p.syncMenu()
    p.showHint("test", glyph:.info, seconds:2)
    p.displayChanged()
    check(!p.panel.isVisible && !p.closePanel.isVisible && p.hintPanel?.isVisible == false,
          "old desktop hidden before asynchronous display scan")
    PetRuntime.activityWindows = { nil }
    p.applicationsChanged(Notification(name:NSWorkspace.activeSpaceDidChangeNotification))
    gate.signal()
    waitUntil(1) { p.shielded == true }
    check(p.shielded == true && !p.panel.isVisible, "late clear scan cannot reveal after a Space change")
    PetRuntime.activityWindows = { [] as NSArray }
    p.refreshActivity()
    waitUntil(1) { p.clearSince != nil }
    check(!p.panel.isVisible && p.clearSince != nil, "fresh scan observes protection cooldown")
    p.applyProtection(false, now:p.clearSince!+2.1)
    check(p.panel.isVisible && p.screen == a, "safe return after Space change")
    p.toggleHideShow()
    print("PASS pending display scan, Space supersession and safe recovery")
}

func verifyPrivacyDuringScan() {
    let original = PetRuntime.activityWindows, front = PetRuntime.frontApp, windows = PetRuntime.windows
    defer { PetRuntime.activityWindows = original; PetRuntime.frontApp = front; PetRuntime.windows = windows }
    let started = DispatchSemaphore(value:0), release = DispatchSemaphore(value:0)
    defer { release.signal() }
    var reads = 0
    PetRuntime.windows = nil
    PetRuntime.frontApp = { reads += 1; return nil }
    PetRuntime.activityWindows = {
        started.signal()
        _ = release.wait(timeout:.now()+3)
        return nil // A stale failure must not hide the character.
    }
    if p.snoozeUntil != nil { p.toggleSnooze() } else { p.refreshActivity() }
    check(started.wait(timeout:.now()+1) == .success, "privacy test has a pending scan")
    p.toggleCompanionOnly()
    let count = reads
    release.signal()
    waitUntil(0.15)
    check(p.panel.isVisible && reads == count, "late scan cannot read foreground or hide pet")
    PetRuntime.activityWindows = { [] as NSArray }
    p.toggleCompanionOnly()
    waitUntil(0.2)
    check(p.panel.isVisible && reads > count, "fresh scan after privacy ends")
    // Restore routing before the old request finishes. The fresh result must be the only one applied.
    PetRuntime.activityWindows = {
        started.signal()
        _ = release.wait(timeout:.now()+3)
        return nil
    }
    p.refreshActivity()
    check(started.wait(timeout:.now()+1) == .success, "second pending scan")
    p.toggleCompanionOnly()
    PetRuntime.activityWindows = { [] as NSArray }
    p.toggleCompanionOnly()
    let resumed = reads
    release.signal()
    waitUntil(1) { reads >= resumed + 2 }
    check(reads == resumed + 2 && p.panel.isVisible && p.clearSince == nil, "only the new scan can recheck foreground and route")
    print("PASS companion-only mode discards in-flight results, including rapid on/off")
}

// Counting reads and callbacks across the worker/main boundary without touching
// a real WindowServer or relying on scheduling sleeps for the result ordering.
private final class ScannerProbe {
    private let lock = NSLock()
    private var counts = [String: Int]()
    func mark(_ name: String) {
        lock.lock(); counts[name, default: 0] += 1; lock.unlock()
    }
    func count(_ name: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return counts[name, default: 0]
    }
    func blockedRead(_ name: String, started: DispatchSemaphore, gate: DispatchSemaphore,
                     result: String) -> CFArray? {
        mark(name)
        started.signal()
        guard gate.wait(timeout: .now() + 4) == .success else { mark("gate timeout"); return nil }
        return [result] as NSArray
    }
}

func verifyScannerEpochCoalescing() {
    do {
        let scanner = WindowScanner(), probe = ScannerProbe()
        let started = DispatchSemaphore(value: 0), gate = DispatchSemaphore(value: 0)
        defer { gate.signal(); scanner.reset() }
        scanner.scan(front: 7,
            read: { probe.blockedRead("old read", started: started, gate: gate, result: "same epoch") },
            frontNow: { probe.mark("old front"); return 7 },
            retry: { probe.mark("retry") }, complete: { _ in probe.mark("old completion") })
        check(started.wait(timeout: .now() + 1) == .success && scanner.isScanning, "scanner has physical read in flight")
        scanner.scan(front: 7, read: { probe.mark("new read"); return ["unexpected"] as NSArray },
            frontNow: { probe.mark("new front"); return 7 }, retry: { probe.mark("retry") },
            complete: { list in
                check(Thread.isMainThread && (list as? [String]) == ["same epoch"], "coalesced latest completion receives read on main")
                probe.mark("new completion")
            })
        gate.signal()
        check(waitUntil(2) { probe.count("new completion") == 1 }, "same epoch latest completion")
        check(probe.count("old read") == 1 && probe.count("new read") == 0 &&
              probe.count("old front") == 0 && probe.count("new front") == 1 &&
              probe.count("old completion") == 0 && probe.count("retry") == 0 && !scanner.isScanning,
              "ordinary same-epoch requests reuse in-flight result exactly once")
    }
    do {
        let scanner = WindowScanner(), probe = ScannerProbe()
        let started = DispatchSemaphore(value: 0), gate = DispatchSemaphore(value: 0)
        defer { gate.signal(); scanner.reset() }
        scanner.scan(front: 7,
            read: { probe.blockedRead("old read", started: started, gate: gate, result: "stale") },
            frontNow: { probe.mark("old front"); return 7 },
            retry: { probe.mark("retry") }, complete: { _ in probe.mark("old completion") })
        check(started.wait(timeout: .now() + 1) == .success, "old environment read started")
        scanner.environmentChanged()
        scanner.scan(front: 7, read: { probe.mark("new read"); return ["fresh"] as NSArray },
            frontNow: { probe.mark("new front"); return 7 }, retry: { probe.mark("retry") },
            complete: { list in
                check((list as? [String]) == ["fresh"], "new epoch cannot consume stale list")
                probe.mark("new completion")
            })
        gate.signal()
        check(waitUntil(2) { probe.count("new completion") == 1 }, "new epoch restarts reader")
        check(probe.count("old read") == 1 && probe.count("new read") == 1 &&
              probe.count("old front") == 0 && probe.count("new front") == 1 &&
              probe.count("old completion") == 0 && probe.count("retry") == 0 && !scanner.isScanning,
              "new epoch runs newest read without old foreground or retry")
    }
    do {
        let scanner = WindowScanner(), probe = ScannerProbe()
        let started = DispatchSemaphore(value: 0), gate = DispatchSemaphore(value: 0)
        let nextStarted = DispatchSemaphore(value: 0)
        defer { gate.signal(); scanner.reset() }
        scanner.scan(front: 7,
            read: { probe.blockedRead("old read", started: started, gate: gate, result: "discarded") },
            frontNow: { probe.mark("old front"); return 7 },
            retry: { probe.mark("retry") }, complete: { _ in probe.mark("old completion") })
        check(started.wait(timeout: .now() + 1) == .success, "privacy cancellation pending physical read")
        scanner.reset()
        check(!scanner.isScanning, "reset immediately removes logical scan")
        scanner.scan(front: 8, read: { probe.mark("new read"); nextStarted.signal(); return ["after reset"] as NSArray },
            frontNow: { probe.mark("new front"); return 8 }, retry: { probe.mark("retry") },
            complete: { list in
                check((list as? [String]) == ["after reset"], "new scan after reset owns result")
                probe.mark("new completion")
            })
        check(nextStarted.wait(timeout: .now() + 0.05) == .timedOut,
              "reset does not start concurrent WindowServer read")
        gate.signal()
        check(waitUntil(2) { probe.count("new completion") == 1 }, "new request waits for physical old slot")
        check(probe.count("old front") == 0 && probe.count("old completion") == 0 &&
              probe.count("new read") == 1 && probe.count("new front") == 1 && probe.count("retry") == 0,
              "privacy reset cannot read foreground or deliver obsolete callback")
    }
    print("PASS scanner same-epoch coalescing, desktop supersession and private reset with one physical read")
}

func verifyRecoverySuite() {
    let now = PetRuntime.now, front = PetRuntime.frontApp, scan = PetRuntime.activityWindows
    defer { PetRuntime.now = now; PetRuntime.frontApp = front; PetRuntime.activityWindows = scan }
    // This suite uses real timer deadlines and Date(timeIntervalSinceNow:).
    PetRuntime.now = { Date() }
    // Exercise a deterministic unobstructed desktop through the asynchronous scan.
    // Real games on the host may otherwise send the test pet into a refuge.
    PetRuntime.frontApp = { nil }
    PetRuntime.activityWindows = { [] as NSArray }
    p.avoidFullscreen = false
    p.panel.alphaValue = 0
    p.panel.ignoresMouseEvents = true
    p.move(to: display, fraction: 0.5)
    verifyIntroHintAndReplay()
    let fixture = PointerControlFixture()
    verifyAccessibleMenus(fixture)
    verifyToolbarAndPassThrough(fixture)
    verifySideToolbarPlacement(fixture)
    verifyReopenRecovery()
    verifyHeldReminder()
    verifyRapidHideReversals()
    verifyDesktopChecks()
    verifyRoutingDuringWake()
    verifySleepingRules()
    verifyDisplayRecovery()
    verifyPrivacyDuringScan()
    verifyScannerEpochCoalescing()
}
verifyRecoverySuite()
