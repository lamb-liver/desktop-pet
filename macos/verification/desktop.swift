private struct DesktopFailure: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

// Let failed checks unwind the test windows and runtime overrides before exiting.
private func requireDesktop(_ passed: Bool, _ message: String) throws {
    if !passed { throw DesktopFailure(message) }
}

// WindowServer selects the target. All generated events stay inside this test process.
private final class InputCounter: NSView {
    var clicks = 0, rightClicks = 0, scrolls = 0, selections = 0, zooms = 0
    var counts: [Int] { [clicks, rightClicks, scrolls, selections, zooms] }
    private var anchor: CGPoint?
    private var dragged = false
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        anchor = event.locationInWindow
        dragged = false
    }
    override func mouseDragged(with event: NSEvent) {
        if let anchor, anchor != event.locationInWindow { dragged = true }
    }
    override func mouseUp(with event: NSEvent) {
        guard anchor != nil else { return }
        if dragged { selections += 1 } else { clicks += 1 }
        anchor = nil
    }
    override func rightMouseDown(with event: NSEvent) { rightClicks += 1 }
    override func scrollWheel(with event: NSEvent) {
        guard event.scrollingDeltaY != 0 else { return }
        if event.modifierFlags.contains(.command) { zooms += 1 } else { scrolls += 1 }
    }

    func synthesizeSuite(at point: CGPoint, in host: NSWindow, verify: () throws -> Void) throws {
        let local = host.convertPoint(fromScreen: point)
        let screenTop = NSScreen.screens.first?.frame.maxY ?? area.maxY
        func send(_ event: NSEvent?) throws {
            guard let event else { throw DesktopFailure("cannot create local input event") }
            try verify()
            try requireDesktop(host.contentView?.hitTest(local) === self, "underlying hit test")
            host.sendEvent(event)
        }
        func mouse(_ type: NSEvent.EventType, dx:CGFloat = 0) -> NSEvent? {
            NSEvent.mouseEvent(with:type,location:CGPoint(x:local.x+dx,y:local.y),modifierFlags:[],
                timestamp:PetRuntime.uptime(),windowNumber:host.windowNumber,context:nil,
                eventNumber:1,clickCount:1,pressure:1)
        }
        for _ in 0..<30 {
            try send(mouse(.leftMouseDown))
            try send(mouse(.leftMouseUp))
            try send(mouse(.rightMouseDown))
            try send(mouse(.rightMouseUp))
            try send(mouse(.leftMouseDown))
            try send(mouse(.leftMouseDragged,dx:10))
            try send(mouse(.leftMouseUp,dx:10))
            for zoom in [false,true] {
                guard let wheel = CGEvent(scrollWheelEvent2Source:nil, units:.pixel, wheelCount:1, wheel1:8, wheel2:0, wheel3:0)
                else { throw DesktopFailure("cannot create wheel event") }
                wheel.location = CGPoint(x: local.x, y: screenTop - local.y)
                wheel.flags = zoom ? .maskCommand : []
                guard let event = NSEvent(cgEvent: wheel) else { throw DesktopFailure("cannot convert wheel event") }
                try requireDesktop(event.locationInWindow == local, "wheel uses the host's local coordinates")
                try send(event)
            }
        }
    }
}

private enum PassSource: String, CaseIterable {
    case manual, timed, rule

    func activate(on pet: Companion3D) {
        switch self {
        case .manual: pet.toggleLockClickThrough()
        case .timed: pet.temporaryPass()
        case .rule: pet.applyForegroundRule(.quiet, name: "Test")
        }
    }

    func deactivate(on pet: Companion3D) {
        switch self {
        case .manual: pet.toggleLockClickThrough()
        case .timed: pet.endTemporaryPass()
        case .rule: pet.applyForegroundRule(.automatic, name: nil)
        }
    }
}

private struct DesktopTestHarness {
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let host = panel(NSSize(width: 560, height: 460))
    let counter = InputCounter(frame: CGRect(x: 0, y: 0, width: 560, height: 460))
    let box = CGRect(x:area.midX-240,y:area.midY-230,width:480,height:230)

    func run() throws {
        let oldCursor = mockCursor, oldWindows = mockWindows
        let oldClose = p.showCloseButton
        let oldIntro = prefs.object(forKey: "pet.seenIntroHint")
        defer {
            mockCursor = oldCursor
            mockWindows = oldWindows
            p.showCloseButton = oldClose
            prefs.set(oldIntro, forKey: "pet.seenIntroHint")
            p.hideHoverChrome()
            p.panel.orderOut(nil)
            p.closePanel.orderOut(nil)
            host.orderOut(nil)
        }
        host.hidesOnDeactivate = false
        host.level = .floating
        host.alphaValue = 0.12
        host.setFrameOrigin(CGPoint(x:area.midX-280,y:area.midY-230))
        host.contentView = counter
        host.orderFrontRegardless()
        prefs.set(true, forKey:"pet.seenIntroHint")
        p.setupDiscoverabilityChrome()
        p.setMode(.stay)
        p.closePanel.contentView = PetCloseButton(title:"Test",target:nil,action:nil)
        p.showCloseButton = true
        p.panel.orderFrontRegardless()
        try checkWindowServerTargets()
        try checkNativeWindowControls()
        try checkPassThroughInputs()
        try checkEditorFocusPreservation()
        try checkSettingsWindowLedge()
    }

    func center(_ w:NSWindow) -> CGPoint { CGPoint(x:w.frame.midX,y:w.frame.midY) }
    func target(_ point:CGPoint) -> Int {
        NSWindow.windowNumber(at:point, belowWindowWithWindowNumber:0)
    }
    func requireTarget(_ point:CGPoint, _ window:NSWindow) throws {
        // WindowServer commits changes asynchronously. No animation tick is run here.
        let deadline = Date(timeIntervalSinceNow:0.3)
        while target(point) != window.windowNumber && Date() < deadline {
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.002))
        }
        try requireDesktop(target(point) == window.windowNumber, "unexpected window at \(point), expected \(window.windowNumber), got \(target(point)), visible \(window.isVisible), ignored \(window.ignoresMouseEvents)")
    }
    func move(_ point:CGPoint) throws {
        mockCursor = point
        guard let event = NSEvent.mouseEvent(with:.mouseMoved,location:p.panel.convertPoint(fromScreen:point),
            modifierFlags:[],timestamp:PetRuntime.uptime(),windowNumber:p.panel.windowNumber,
            context:nil,eventNumber:1,clickCount:0,pressure:0) else { throw DesktopFailure("cannot create mouse movement") }
        p.panel.sendEvent(event)
    }

    func checkWindowServerTargets() throws {
        for width in PetSizes.presets {
            p.move(to:display,fraction:0.5)
            p.requestWidth(width)
            mockWindows = [(310,box)]
            try requireDesktop(p.tryPerch(at:CGPoint(x:box.midX,y:box.maxY)), "controlled seat")
            tick(85)
            let r = p.panel.frame
            let head = CGPoint(x:r.minX+r.width*0.4,y:r.minY+r.height*0.68)
            for pt in [CGPoint(x:box.midX,y:box.maxY-12), CGPoint(x:box.midX,y:box.maxY+2),
                       CGPoint(x:r.minX+2,y:r.minY+2)] {
                try requireDesktop(p.updateHit(at:head), "head hit")
                try requireTarget(head, p.panel)
                try move(pt)
                try requireDesktop(p.panel.ignoresMouseEvents, "release immediately on movement")
                try requireTarget(pt, host)
            }
        }
        p.hideHoverChrome()
        let title = CGPoint(x:box.midX,y:box.maxY-10)
        let start = PetRuntime.uptime()
        p.updateHoverChrome(cursor:title,now:start)
        p.updateHoverChrome(cursor:title,now:start+0.5)
        try requireDesktop(p.hoverPanel?.isVisible == false, "titlebar dwell does not summon toolbar")
        p.hideHoverChrome()
        let high = CGRect(x:area.maxX-700,y:area.maxY-300,width:700,height:300)
        mockWindows = [(311,high)]
        let edge = CGPoint(x:high.midX,y:high.maxY-4)
        p.move(to:display,fraction:0.5)
        try requireDesktop(p.tryPerch(at:edge,pointer:edge), "inset seat")
        tick(85)
        try requireDesktop(p.closePanel.isVisible && !Safety.titlebarStrip(high).intersects(p.closePanel.frame),
              "close control avoids the titlebar")
        mockWindows = [(311, high.offsetBy(dx:0,dy:-90))]
        try requireDesktop(p.trackSeat(now:PetRuntime.uptime()+1) && p.closePanel.frame.maxY == area.maxY-12,
              "control returns when the window moves away")
        print("PASS WindowServer targets between ticks at four sizes, inset titlebar clear")
    }

    func checkNativeWindowControls() throws {
        // Check actual AppKit button centers without pressing any system control.
        let titled = NSPanel(contentRect:box,styleMask:[.titled,.closable,.miniaturizable,.resizable,.nonactivatingPanel],
                             backing:.buffered,defer:false)
        titled.hidesOnDeactivate = false
        titled.level = .floating
        titled.alphaValue = 0.12
        titled.setFrame(box,display:true)
        titled.orderFrontRegardless()
        defer { titled.orderOut(nil) }
        p.move(to:display,fraction:0.5)
        let id = CGWindowID(titled.windowNumber)
        mockWindows = [(id,titled.frame)]
        try requireDesktop(p.tryPerch(at:CGPoint(x:box.minX+110,y:box.maxY)), "seat near window controls")
        tick(85)
        for kind in [NSWindow.ButtonType.closeButton,.miniaturizeButton,.zoomButton] {
            guard let button = titled.standardWindowButton(kind) else { throw DesktopFailure("missing window button") }
            let frame = titled.convertToScreen(button.convert(button.bounds,to:nil))
            let pt = CGPoint(x:frame.midX,y:frame.midY)
            try requireDesktop(!p.updateHit(at:pt), "system control stays free")
            try requireTarget(pt,titled)
        }
        mockCursor = CGPoint(x:box.minX+110,y:box.maxY-10)
        try requireTarget(mockCursor,titled)
        let oldButtons = PetRuntime.buttons
        defer { PetRuntime.buttons = oldButtons }
        PetRuntime.buttons = { 1 }
        let moved = box.offsetBy(dx:30,dy:25)
        titled.setFrame(moved,display:true)
        mockWindows = [(id,titled.frame)]
        try requireDesktop(p.trackSeat(now:PetRuntime.uptime()+1) && p.trackedWindow == moved, "follow dragged window")
        try requireDesktop(!p.updateHit(at:center(p.panel)) && p.panel.ignoresMouseEvents && p.held == nil, "no drag takeover")
        print("PASS native close, minimize and zoom targets, controlled titlebar drag")
    }

    func checkPassThroughInputs() throws {
        p.move(to:display,fraction:0.5)
        p.requestWidth(144)
        mockWindows = [(310,box)]
        try requireDesktop(p.tryPerch(at:CGPoint(x:box.midX,y:box.maxY)), "seat for pass-through")
        mockCursor = .zero
        tick(85)
        let head = CGPoint(x:p.panel.frame.minX+p.panel.frame.width*0.4,y:p.panel.frame.minY+p.panel.frame.height*0.68)
        let corner = CGPoint(x:p.panel.frame.minX+2,y:p.panel.frame.minY+2)
        var now = PetRuntime.uptime()
        guard let bar = p.hoverPanel, let hint = p.hintPanel else {
            throw DesktopFailure("hover and hint panels must be installed")
        }
        for source in PassSource.allCases {
            mockCursor = head
            p.hideHoverChrome()
            p.syncMenu()
            now += 4
            p.updateHoverChrome(cursor:head, now:now)
            p.updateHoverChrome(cursor:head, now:now+1)
            try requireDesktop(!bar.isVisible || bar.ignoresMouseEvents, "head cannot reveal toolbar")
            let frame = p.panel.frame
            let body = (1...49).lazy.compactMap { i -> CGPoint? in
                let pt = CGPoint(x:frame.midX,y:frame.midY-CGFloat(i)*frame.height/100)
                return p.acceptsPointer(at:pt) ? pt : nil
            }.first
            guard let body else { throw DesktopFailure("seated lower-body target") }
            mockCursor = body
            p.updateHoverChrome(cursor:body, now:now+1.1)
            p.updateHoverChrome(cursor:body, now:now+1.8)
            try requireDesktop(!bar.isVisible || bar.ignoresMouseEvents, "no early toolbar")
            p.updateHoverChrome(cursor:body, now:now+1.92)
            try requireDesktop(bar.isVisible && !bar.ignoresMouseEvents && !bar.frame.intersects(frame), "side toolbar")
            try requireDesktop(!p.handleStroke(at:head,now:now+1.94), "toolbar blocks stroke")
            // Keep this optional control over the counter instead of the desktop corner.
            let closeX = bar.frame.midX > frame.midX ? box.minX + 10 : box.maxX - 118
            p.closePanel.setFrameOrigin(CGPoint(x:closeX,y:box.maxY))
            try requireDesktop(p.updateHit(at:head), "positive pet control")
            let closePoint = center(p.closePanel), barPoint = center(bar)
            try requireTarget(head,p.panel)
            try requireTarget(closePoint,p.closePanel)
            try requireTarget(barPoint,bar)
            if source == .timed {
                let away = CGPoint(x:area.minX,y:area.minY)
                p.updateHoverChrome(cursor:away,now:now+2.1)
                p.updateHoverChrome(cursor:away,now:now+2.6)
                try requireDesktop(bar.ignoresMouseEvents, "fading toolbar releases clicks")
            }
            source.activate(on: p)
            defer { source.deactivate(on: p) }
            p.showHint("Test",glyph:.info,seconds:5)
            try requireDesktop(p.passThrough && hint.isVisible && hint.ignoresMouseEvents && !bar.isVisible &&
                  !p.closePanel.isVisible && p.panel.ignoresMouseEvents, "pass withdraws controls")
            let before = counter.counts
            for pt in [head,corner,barPoint,center(hint),closePoint] {
                try requireTarget(pt,host)
                try counter.synthesizeSuite(at: pt, in: host) {
                    try requireDesktop(target(pt) == host.windowNumber, "overlay intercepted the next input")
                }
            }
            try requireDesktop(counter.counts == before.map { $0+150 } && p.held == nil && !p.menuOpen &&
                  !p.dragged && p.passThrough, "all five inputs reach the counter, got \(counter.counts)")
            print("PASS",source.rawValue,"5 locations × 5 inputs × 30, no intercepted target")
        }
        p.hideHoverChrome()
        p.showCloseButton = false
        p.syncMenu()
    }

    func checkEditorFocusPreservation() throws {
        guard let bar = p.hoverPanel, let hint = p.hintPanel else {
            throw DesktopFailure("hover and hint panels must be installed")
        }
        mockWindows = [(310, box)]
        p.requestWidth(144)
        // Exercise AppKit's field editor without activating this accessory or typing in other apps.
        let editor = NSTextView(frame:CGRect(x:0,y:0,width:500,height:120))
        editor.isRichText = false
        counter.addSubview(editor)
        defer { editor.removeFromSuperview() }
        try requireDesktop(host.makeFirstResponder(editor), "local editor accepts focus")
        var expected = ""
        let windows: [NSWindow] = [p.panel,p.closePanel,bar,hint]
        func typeOne() throws {
            try requireDesktop(host.firstResponder === editor && windows.allSatisfy { !$0.isKeyWindow && !$0.canBecomeKey },
                  "pet never takes the editor's focus")
            try requireDesktop(NSWorkspace.shared.frontmostApplication?.processIdentifier == front, "frontmost app remains unchanged")
            let ch = expected.count.isMultiple(of:2) ? "h" : "p"
            guard let key = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:PetRuntime.uptime(),
                windowNumber:host.windowNumber,context:nil,characters:ch,charactersIgnoringModifiers:ch,
                isARepeat:false,keyCode:ch == "h" ? 4 : 35) else { throw DesktopFailure("cannot create editor key") }
            host.sendEvent(key)
            expected += ch
            try requireDesktop(editor.string == expected, "editor input lost or duplicated")
        }
        mockCursor = .zero
        p.move(to:display,fraction:0.5)
        p.setMode(.free)
        try requireDesktop(p.planWalk(to:p.position.x+200,in:area,now:PetRuntime.uptime()), "walking near editor")
        for _ in 0..<30 { tick(2); try typeOne() }
        try requireDesktop(p.state == .walk, "actual walk phase")
        p.move(to:display,fraction:0.5)
        p.setMode(.stay)
        p.reminders = [LocalReminder(kind:.rest,fireAt:Date(timeIntervalSinceNow:-1))]
        p.checkReminders(now:PetRuntime.uptime())
        try requireDesktop(p.activeReminder == nil && p.reminderInspectLine() != nil, "reminder delivered")
        for _ in 0..<30 { tick(); try typeOne() }
        try requireDesktop(p.tryPerch(at:CGPoint(x:box.midX,y:box.maxY)), "seating near editor")
        for _ in 0..<30 { tick(3); try typeOne() }
        try requireDesktop(p.state == .perched, "seated beside editor")
        for _ in 0..<15 {
            p.applyProtection(true,now:PetRuntime.uptime())
            try typeOne()
            p.applyProtection(false,now:PetRuntime.uptime(),immediate:true)
            try typeOne()
        }
        print("PASS editor receives",expected.count,"local keys during walk, reminder, seating and hide/reveal")
    }

    func checkSettingsWindowLedge() throws {
        let previousWindows = PetRuntime.windows
        let previousSettings = p.settingsWindow
        let previousPinned = p.pinned
        defer {
            PetRuntime.windows = previousWindows
            p.settingsWindow = previousSettings
            p.pinned = previousPinned
            p.applyPinnedLevels()
        }
        host.orderOut(nil)
        p.move(to:display,fraction:0.5)
        p.requestWidth(144)
        p.pinned = true
        p.applyPinnedLevels()
        let settings = SettingsWindowController(companion:p)
        p.settingsWindow = settings
        guard let window = settings.window else { throw DesktopFailure("settings window unavailable") }
        defer { window.orderOut(nil) }
        window.setFrameOrigin(CGPoint(x:area.midX-window.frame.width/2,y:area.minY+24))
        window.orderFrontRegardless()
        // Exercise the actual key notification handler without activating the test app.
        let focus = Notification(name:NSWindow.didBecomeKeyNotification,object:window)
        settings.windowDidBecomeKey(focus)
        try requireDesktop(window.level.rawValue > p.panel.level.rawValue, "settings raise before drag")
        let supportID = CGWindowID(window.windowNumber)
        PetRuntime.windows = nil
        let goal = CGPoint(x:window.frame.midX,y:window.frame.maxY)
        let grip = center(p.panel)
        p.grab(grip,clicks:1)
        p.drag(goal)
        try requireDesktop(window.level == .normal, "settings lower on drag")
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.06))
        try requireDesktop(p.windowRects().contains { $0.0 == supportID }, "real settings ledge")
        p.release(clicks:1,at:goal)
        tick(85)
        try requireDesktop(p.seat?.id == supportID, "release onto settings")
        settings.windowDidBecomeKey(focus)
        try requireDesktop(window.level == .normal && p.panel.level.rawValue > window.level.rawValue, "focus keeps settings below pet")
        window.setFrameOrigin(CGPoint(x:window.frame.minX+14,y:window.frame.minY))
        try requireDesktop(p.trackSeat(now:PetRuntime.uptime()+1) && p.seat?.id == supportID, "follow own window")
        p.move(to:display,fraction:0.5)
        settings.windowDidBecomeKey(focus)
        try requireDesktop(window.level.rawValue > p.panel.level.rawValue, "restore key settings level")
        var resized = window.frame
        resized.size.width -= 60
        resized.size.height -= 32
        window.setFrame(resized,display:true)
        p.grab(center(p.panel),clicks:1)
        let settingsEdge = CGPoint(x:window.frame.midX,y:window.frame.maxY)
        p.drag(settingsEdge)
        try requireDesktop(p.perch.preview?.id == supportID, "preview uses current settings frame before WindowServer catches up")
        p.release(clicks:1,at:settingsEdge)
        tick(85)
        try requireDesktop(p.seat?.id == supportID, "seat on resized settings")
        resized.size.width += 40
        window.setFrame(resized,display:true)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05))
        let t = PetRuntime.uptime()
        try requireDesktop(p.trackSeat(now:t+1) && abs(p.trackedWindow.width-window.frame.width)<1, "follow settings resize")
        window.close()
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05))
        try requireDesktop(p.seat == nil && p.drop != nil, "closed settings release the pet")
        tick(120)
        try requireDesktop(p.drop == nil && p.state == .idle, "land after closing settings")
        print("PASS settings drag, real ledge, focus, follow, resize, release and close")
    }
}

app.finishLaunching()
do {
    try DesktopTestHarness().run()
} catch {
    check(false, String(describing: error))
}
