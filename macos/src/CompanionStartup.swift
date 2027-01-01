import AppKit
import Foundation
import CoreGraphics
import QuartzCore
import ServiceManagement
import Darwin

struct LaunchOptions {
    let selfTest: Bool
    let packSpecified: Bool
    let packURL: URL?
    let secondarySpecified: Bool
    let secondaryDisplay: String?
    let startPassThrough: Bool

    init(arguments: [String]) {
        func value(after flag: String) -> String? {
            guard let i = arguments.firstIndex(of: flag), arguments.indices.contains(i + 1),
                  !arguments[i + 1].isEmpty, !arguments[i + 1].hasPrefix("--") else { return nil }
            return arguments[i + 1]
        }
        selfTest = arguments.contains("--self-test")
        packSpecified = arguments.contains("--pack")
        packURL = value(after: "--pack").map { URL(fileURLWithPath: $0) }
        secondarySpecified = arguments.contains("--secondary-only")
        secondaryDisplay = value(after: "--secondary-only")
        startPassThrough = arguments.contains("--start-pass-through")
    }
}

enum StartupPhase { case idle, loading, ready, terminating }

// Each observation owns its exact center/token. AppKit-bound callbacks always
// use the main queue, even for a notification posted by a background thread.
final class SystemEventMonitor {
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private var generation = UUID()

    func observe(_ center: NotificationCenter, name: Notification.Name, handler: @escaping (Notification) -> Void) {
        let ticket = generation
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
            // Removing an observer cannot retract a closure already queued on
            // main. The generation check also closes that late-callback path.
            guard self?.generation == ticket else { return }
            handler(note)
        }
        tokens.append((center, token))
    }

    func removeAll() {
        generation = UUID()
        for (center, token) in tokens { center.removeObserver(token) }
        tokens.removeAll()
    }

    deinit { removeAll() }
}

extension Companion3D {
    func beginLaunching() {
        guard startupPhase == .idle else { return }
        if launchOptions.secondarySpecified {
            guard let key = launchOptions.secondaryDisplay, configureSecondaryOnly(key) else { exit(4) }
        }
        startupPhase = .loading
        let defaults = PetRuntime.defaults
        if !testing { loadHotkeys() }
        loadPreferences(defaults)
        // A command-line launch override is session-only, never a saved manual setting.
        launchPassThrough = launchOptions.startPassThrough && !lockClickThrough
        if !testing { refreshLoginItemStatus() }
        if #available(macOS 12.0, *) { lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled }
        onBatteryPower = isRunningOnBatteryPower()
        reminders = LocalReminder.restore(defaults)
        if !testing { makeLoadingStatusItem() }

        let request = makeStartupPackRequest(defaults: defaults)
        let ticket = UUID()
        startupTicket = ticket
        let work = DispatchWorkItem { [weak self] in
            // request contains immutable preferences and paths. No controller
            // state or AppKit window state is read on this launch queue.
            let result = request.resolve()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.startupPhase == .loading, self.startupTicket == ticket else { return }
                self.startupJob = nil
                self.startupTicket = nil
                self.finishLaunching(result, defaults: defaults)
            }
        }
        startupJob = work
        DispatchQueue.global(qos: .userInitiated).async(execute: work)
    }

    func acceptStartupSelection(_ result: StartupPackResult, defaults: UserDefaults = PetRuntime.defaults) -> Bool {
        guard let loaded = result.pack, startupPhase != .terminating else { return false }
        result.applyMetadata(to: self, defaults: defaults)
        pack = loaded
        PetSizes.adopt(loaded)
        return true
    }

    func finishLaunching(_ result: StartupPackResult, defaults: UserDefaults) {
        guard startupPhase == .loading else { return }
        if let error = result.error { fputs("ERROR: \(error)\n", stderr) }
        if !acceptStartupSelection(result, defaults: defaults) {
            // Interactive recovery is the explicitly chosen fallback when no
            // candidate validates. It never installs into an uncreated panel.
            guard !testing, let loaded = requestStartupPack(), startupPhase == .loading else {
                if startupPhase == .terminating { return }
                fputs("ERROR: No valid pack available.\n", stderr)
                exit(testing ? 1 : 0)
            }
            pack = loaded
            PetSizes.adopt(loaded)
        }
        if testing { runSelfTest(); exit(0) }

        applyPackDialogue()
        guard checkSessionScreen() else { return }
        loadPlacement(defaults)
        makeWindows()
        setupDiscoverabilityChrome(configureWindows: false)
        applyPinnedLevels()
        applyCollectionBehavior()
        showInitialPet()
        startupPhase = .ready
        makeReadyStatusMenu()
        startServices()
        // Protection/desktop visibility must run before reminders or energy
        // can present UI; the hint surface and selected actor now exist.
        refreshActivity()
        startHoYoLABIfLinked()
        if !hotkeyNotice.isEmpty { showHint(hotkeyNotice, glyph: .warning, seconds: 6) }
        completeStartupRecovery()
    }

    private func makeLoadingStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "桌寵載入中…"
        let menu = NSMenu()
        populateLoadingMenu(menu)
        statusItem.menu = menu
    }

    func populateLoadingMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        let loading = NSMenuItem(title: "正在驗證角色包…", action: nil, keyEquivalent: "")
        loading.isEnabled = false
        menu.addItem(loading)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "結束桌寵", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        quit.isEnabled = true
        menu.addItem(quit)
    }

    private func makeReadyStatusMenu() {
        statusItem.length = NSStatusItem.squareLength
        statusItem.button?.title = ""
        let menu = NSMenu()
        populate(menu, context: false)
        menu.delegate = self
        statusItem.menu = menu
        syncMenu()
    }

    private func makeWindows() {
        panel = PetChromePanel(size: panelSize, hasShadow: false)
        panel.colorSpace = pack.hasPoses ? .sRGB : nil
        panel.ignoresMouseEvents = true
        view.companion = self
        panel.contentView = view

        let btn = PetCloseButton(title: "關閉桌寵", target: self, action: #selector(quitApp))
        btn.image = PetIcons.glyph(.power, size: 14, color: .labelColor, template: true)
        btn.toolTip = "結束桌寵（也可從狀態列選單或懸停工具列的 × 操作）"
        btn.imagePosition = .imageLeading
        btn.bezelStyle = .rounded
        btn.font = .systemFont(ofSize: 13, weight: .medium)
        let btnSize = NSSize(width: max(108, btn.fittingSize.width + 12), height: 32)
        closePanel = PetChromePanel(size: btnSize)
        closePanel.contentView = btn
    }

    private func showInitialPet() {
        let now = PetRuntime.uptime()
        previousTime = now
        brain.initializeDeadlines(now: now, random: PetRuntime.random)
        restoreLastPlacement()
        enterState(.idle, clip: "idle", now: now)
        positionCloseButton()
    }

    private func startServices() {
        let center = NotificationCenter.default
        systemEventMonitor.observe(center, name: NSApplication.didChangeScreenParametersNotification) { [weak self] _ in self?.displayChanged() }
        let ws = NSWorkspace.shared.notificationCenter
        observeMotionChanges(in: ws)
        updateAppObservers()
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification] {
            systemEventMonitor.observe(ws, name: name) { [weak self] note in self?.applicationsChanged(note) }
        }
        systemEventMonitor.observe(center, name: Notification.Name.NSProcessInfoPowerStateDidChange) { [weak self] _ in self?.powerStateChanged() }
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        pressure.setEventHandler { [weak self] in
            guard let self, self.startupPhase != .terminating else { return }
            self.view.clearDetail()
            self.pack?.trimCache()
        }
        self.pressure = pressure
        pressure.resume()
        registerGlobalHotkeys()
    }

    func stopStartupAndServices() {
        startupPhase = .terminating
        startupTicket = nil
        startupJob?.cancel(); startupJob = nil
        packCheck = nil
        packJob?.cancel(); packJob = nil
        systemEventMonitor.removeAll()
        foregroundEventMonitor.removeAll()
        pressure?.cancel(); pressure = nil
    }
}
