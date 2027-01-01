import AppKit
import Foundation
import CoreGraphics
import QuartzCore
import ServiceManagement
import Darwin

extension Companion3D {
    func beginLaunching() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of:"--secondary-only") {
            guard args.indices.contains(i+1) else { exit(4) }
            guard configureSecondaryOnly(args[i+1]) else { exit(4) }
        }
        if !testing { loadHotkeys() }
        loadPreferences(PetRuntime.defaults)
        if args.contains("--start-pass-through") { lockClickThrough = true }
        refreshLoginItemStatus()
        if #available(macOS 12.0, *) {
            lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        onBatteryPower = isRunningOnBatteryPower()
        reminders = LocalReminder.restore(PetRuntime.defaults)

        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let candidate = loadStartupPack()
            DispatchQueue.main.async { [self] in finishLaunching(candidate) }
        }
    }

    func finishLaunching(_ candidate: PetPack?) {
        guard let loaded = candidate ?? (testing ? nil : requestStartupPack()) else {
            fputs("ERROR: No valid pack available.\n", stderr)
            exit(testing ? 1 : 0)
        }
        pack = loaded
        PetSizes.adopt(loaded)

        if testing {
            runSelfTest()
            exit(0)
        }

        applySavedCharacterPack()
        applyPackDialogue()
        guard checkSessionScreen() else { return }
        loadPlacement(PetRuntime.defaults)
        panel = PetChromePanel(size: panelSize, hasShadow: false)
        panel.colorSpace = pack.hasPoses ? .sRGB : nil
        applyPinnedLevels()
        panel.ignoresMouseEvents = true
        applyCollectionBehavior()
        view.companion = self
        panel.contentView = view

        // Floating top-right Close Pill (matching 2D 1.9.17)
        let btn = PetCloseButton(title: "關閉桌寵", target: self, action: #selector(quitApp))
        btn.image = PetIcons.glyph(.power, size: 14, color: .labelColor, template: true)
        btn.toolTip = "結束桌寵（也可從狀態列選單或懸停工具列的 × 操作）"
        btn.imagePosition = .imageLeading
        btn.bezelStyle = .rounded
        btn.font = .systemFont(ofSize: 13, weight: .medium)
        let btnSize = NSSize(width: max(108, btn.fittingSize.width + 12), height: 32)
        closePanel = PetChromePanel(size: btnSize)
        applyPinnedLevels()
        applyCollectionBehavior()
        closePanel.contentView = btn

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        populate(menu, context: false)
        menu.delegate = self
        statusItem.menu = menu

        let now = PetRuntime.uptime()
        previousTime = now
        nextLifeAt = now + PetRuntime.random(14...28)
        nextVisitAt = now + PetRuntime.random(12...24)
        restoreLastPlacement()
        enterState(.idle, clip: "idle", now: now)
        positionCloseButton()

        NotificationCenter.default.addObserver(
            self, selector: #selector(displayChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        let ws = NSWorkspace.shared.notificationCenter
        observeMotionChanges(in: ws)
        updateAppObservers()
        for name in [
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.didWakeNotification
        ] {
            ws.addObserver(self, selector: #selector(applicationsChanged(_:)), name: name, object: nil)
        }

        NotificationCenter.default.addObserver(
            self, selector: #selector(powerStateChanged),
            name: Notification.Name.NSProcessInfoPowerStateDidChange, object: nil
        )
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask:[.warning,.critical],queue:.main)
        pressure.setEventHandler { [weak self] in
            self?.view.clearDetail()
            self?.pack?.trimCache()
        }
        self.pressure = pressure
        pressure.resume()
        registerGlobalHotkeys()
        // A due reminder on the first activity scan needs a real hint surface.
        setupDiscoverabilityChrome()
        refreshActivity()
        startHoYoLABIfLinked()
        if !hotkeyNotice.isEmpty {
            showHint(hotkeyNotice, glyph: .info, seconds: 6)
        }
        completeStartupRecovery()
    }

}
