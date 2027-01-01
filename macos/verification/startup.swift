import Carbon.HIToolbox

func verifyStartupRequestResolution() {
    withIsolatedDefaults { prefs, domain in
        let root = p.pack.rootURL.deletingLastPathComponent().deletingLastPathComponent()
        let packs = root.appendingPathComponent("packs")
        let fio = packs.appendingPathComponent("phoenix-fantasy")
        prefs.set("phoenix-fantasy", forKey: "pet.activePackId")
        prefs.set("/nonexistent/startup-fixture/old", forKey: "packPath")
        prefs.set("/nonexistent/startup-fixture/previous", forKey: "previousPackPath")
        let before = prefs.persistentDomain(forName: domain) ?? [:]
        let options = LaunchOptions(arguments: ["runner"])
        let request = StartupPackRequest(options: options, defaults: prefs, resources: PetRuntime.resources,
                                         packsRoot: packs, legacy: [])
        let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var loadPaths: [URL] = []
        var allWorkerReads = true
        var result: StartupPackResult?
        defer { release.signal(); PetSizes.adopt(p.pack) }
        DispatchQueue.global(qos: .userInitiated).async {
            let resolved = request.resolve(load: { url, resources in
                lock.lock()
                loadPaths.append(url)
                allWorkerReads = allWorkerReads && !Thread.isMainThread
                let first = loadPaths.count == 1
                lock.unlock()
                if first {
                    started.signal()
                    guard release.wait(timeout: .now() + 10) == .success else {
                        throw PackIssue("startup fixture gate expired")
                    }
                }
                return try PetPack(rootURL: url, resources: resources)
            })
            DispatchQueue.main.async { result = resolved }
        }
        check(started.wait(timeout: .now() + 5) == .success, "startup resolution reaches real loader on worker")
        check(NSDictionary(dictionary: before).isEqual(to: prefs.persistentDomain(forName: domain) ?? [:]),
              "background request leaves preferences unchanged while decoding")
        release.signal()
        check(waitUntil(15) { result != nil }, "background startup resolution returns to main")
        check(NSDictionary(dictionary: before).isEqual(to: prefs.persistentDomain(forName: domain) ?? [:]),
              "finished background resolution still has not mutated preferences")
        guard let resolved = result, let loaded = resolved.pack else {
            check(false, "registered fixture resolves"); return
        }
        lock.lock()
        let paths = loadPaths, onWorker = allWorkerReads
        lock.unlock()
        check(onWorker && paths.count == 1 && paths[0].standardizedFileURL == fio.standardizedFileURL &&
              loaded.characterId == "phoenix-fantasy", "registered role decodes exactly once on worker")
        let boot = Companion3D(launchOptions: options)
        check(boot.acceptStartupSelection(resolved, defaults: prefs) && boot.pack === loaded &&
              boot.currentPackId == "phoenix-fantasy" && prefs.string(forKey: "packPath") == fio.path,
              "main applies metadata and adopts exact object without a second decode")

        // Explicit malformed flag must not quietly resolve the saved actor.
        let invalid = LaunchOptions(arguments: ["runner", "--pack", "--self-test"])
        check(invalid.packSpecified && invalid.packURL == nil && invalid.selfTest,
              "flag parser distinguishes missing pack argument")
        let invalidRequest = StartupPackRequest(options: invalid, defaults: prefs, resources: PetRuntime.resources,
                                                packsRoot: packs, legacy: [])
        var unexpectedLoads = 0
        let failure = invalidRequest.resolve(load: { _, _ in
            unexpectedLoads += 1
            throw PackIssue("explicit invalid option must not load")
        })
        check(failure.pack == nil && failure.error != nil && unexpectedLoads == 0,
              "missing explicit pack cannot fall back to saved role")

        let aborted = Companion3D(launchOptions: options)
        aborted.startupPhase = .loading
        aborted.stopStartupAndServices()
        aborted.finishLaunching(resolved, defaults: prefs)
        check(aborted.startupPhase == .terminating && aborted.panel == nil && aborted.pack == nil,
              "queued worker completion cannot publish a terminated launch")
        print("PASS startup snapshot/read-only worker, one decode, main identity adoption, missing flag and terminated completion")
    }
}

func verifySystemEventMonitorMainQueue() {
    let monitor = SystemEventMonitor()
    let center = NotificationCenter()
    let name = Notification.Name("desktop-pet.startup-fixture." + UUID().uuidString)
    let lock = NSLock()
    var callbacks = 0, onMain = false
    monitor.observe(center, name: name) { _ in
        lock.lock()
        callbacks += 1
        onMain = Thread.isMainThread
        lock.unlock()
    }
    defer { monitor.removeAll() }
    DispatchQueue.global(qos: .userInitiated).async { center.post(name: name, object: nil) }
    func count() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return callbacks
    }
    check(waitUntil(3) { count() == 1 }, "system event monitor receives worker notification")
    lock.lock()
    let receivedOnMain = onMain
    lock.unlock()
    check(receivedOnMain, "AppKit service callback runs on main")
    monitor.removeAll()
    center.post(name: name, object: nil)
    waitUntil(0.05)
    check(count() == 1, "removing exact monitor token stops subsequent callback")
    print("PASS system event delivery marshalled to main and token removal")
}

func verifyActualLaunchAndSessionOverride() {
    withIsolatedDefaults { prefs, _ in
        let root = p.pack.rootURL.deletingLastPathComponent().deletingLastPathComponent()
        let fio = root.appendingPathComponent("packs/phoenix-fantasy")
        let oldSaved = "/nonexistent/startup-fixture/saved"
        prefs.set("dereqina", forKey: "pet.activePackId")
        prefs.set(oldSaved, forKey: "packPath")
        prefs.set(true, forKey: "preferBuiltInPack")
        DesktopFlag.lockClickThrough.save(false, to: prefs)
        let front = PetRuntime.frontApp, scan = PetRuntime.activityWindows, windows = PetRuntime.windows
        PetRuntime.frontApp = { nil }
        PetRuntime.activityWindows = { [] as NSArray }
        PetRuntime.windows = { _ in [] }
        defer {
            PetRuntime.frontApp = front
            PetRuntime.activityWindows = scan
            PetRuntime.windows = windows
            PetSizes.adopt(p.pack)
        }
        let launch = LaunchOptions(arguments: ["runner", "--pack", fio.path, "--start-pass-through"])
        let c = Companion3D(launchOptions: launch)
        defer { c.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        c.beginLaunching()
        check(c.startupPhase == .loading && c.panel == nil, "actual launch begins asynchronously before panels")
        let loading = c.statusItem?.menu?.items ?? []
        check(loading.contains { $0.title == "正在驗證角色包…" && !$0.isEnabled } &&
              loading.filter { $0.isEnabled && $0.action != nil }.map(\.title) == ["結束桌寵"],
              "loading menu offers only quit while pack decodes")
        check(!c.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false) && NSApp.modalWindow == nil &&
              c.panel == nil, "early Finder reopen waits for usable panels")
        var recoveryShown = false
        withModalPoll(timeout: 20, label: "deferred startup recovery", poll: { timer in
            guard let root = NSApp.modalWindow?.contentView,
                  let close = root.descendants(of: NSButton.self).first(where: { $0.title == "關閉" }) else { return }
            recoveryShown = true
            timer.invalidate()
            close.performClick(nil)
        }, action: {
            check(waitUntil(20) { c.startupPhase == .ready && recoveryShown },
                  "startup creates panels then shows one queued recovery dialog")
        })
        check(c.pack.characterId == "phoenix-fantasy" && c.currentPackId == "phoenix-fantasy" &&
              c.panel != nil && c.closePanel != nil && c.hintPanel != nil && c.statusItem?.menu?.item(withTitle: "設定…") != nil,
              "ready launch has selected loaded role and full controls")
        check(prefs.string(forKey: "pet.activePackId") == "dereqina" &&
              prefs.string(forKey: "packPath") == oldSaved && prefs.bool(forKey: "preferBuiltInPack"),
              "explicit launch role is temporary and preserves saved selection")
        check(c.launchPassThrough && c.manualPassThrough && c.passThrough && !c.lockClickThrough &&
              DesktopFlag.lockClickThrough.stored(in: prefs) == false,
              "launch pass-through is session-only")
        c.toggleLockClickThrough()
        check(!c.launchPassThrough && !c.manualPassThrough && !c.passThrough &&
              DesktopFlag.lockClickThrough.stored(in: prefs) == false,
              "first toggle clears session override without persisting")
        c.toggleLockClickThrough()
        check(c.lockClickThrough && DesktopFlag.lockClickThrough.stored(in: prefs) == true,
              "next toggle still persists ordinary manual setting")
        c.toggleLockClickThrough()
        print("PASS actual async launch, quit-only loading menu, queued Finder reopen and session-only overrides")
    }
}

verifyStartupRequestResolution()
verifySystemEventMonitorMainQueue()
verifyActualLaunchAndSessionOverride()

// Exercise preferences in a separate domain, including pre-schema installs.
func checkStartup() {
    func boot() {
        p.loadHotkeys()
        p.registerGlobalHotkeys()
    }
    boot()
    check(!p.passHotkey.assigned && !p.hideHotkey.assigned && !p.globalHotkeysEnabled, "clean install")
    for enabled in [false, true] {
        prefs.removePersistentDomain(forName: domain)
        prefs.set(enabled, forKey: "pet.globalHotkeys")
        prefs.set(false, forKey: "pet.hoverChrome")
        for _ in 0..<2 {
            boot()
            check(!p.globalHotkeysEnabled && p.passHotkey.conflict == enabled &&
                  p.hideHotkey.conflict == enabled, "old preferences survive upgrade and restart")
            if enabled {
                check(p.hotkeyNotice.contains("⌥⌘D") && p.hotkeyNotice.contains("⌥⌘H") &&
                      !menu("⌥⌘D") && !menu("⌥⌘H"), "both conflicts explained, neither advertised")
            }
        }
    }
    p.clearHotkeys()
    for (key, mods) in [(-1, 8), (65, -1), (65, 0), (65, 16), (Int.max, 8)] {
        prefs.set(true, forKey: "pet.hotkey.pass.assigned")
        prefs.set(key, forKey: "pet.hotkey.pass.key")
        prefs.set(mods, forKey: "pet.hotkey.pass.mods")
        boot()
        check(!p.globalHotkeysEnabled && !p.hotkeyNotice.isEmpty, "invalid shortcut never owns a key")
    }
    p.clearHotkeys()
    print("PASS fresh, disabled, legacy conflict, two restarts and invalid shortcuts")

    // A real, short-lived Carbon reservation forces a registration failure.
    // Send no keys and leave existing system/user bindings alone.
    func reserve(_ chord: HotkeyChord) -> EventHotKeyRef? {
        var ref: EventHotKeyRef?
        guard let code = chord.virtualKey, !chord.systemConflict,
              RegisterEventHotKey(code, chord.carbonModifiers, EventHotKeyID(signature: 1, id: code + 1),
                                  GetApplicationEventTarget(), 0, &ref) == noErr else { return nil }
        return ref
    }
    var candidates = [HotkeyChord]()
    for key in "KJPLBNV".unicodeScalars {
        let chord = HotkeyChord.binding(key: key.value, modifiers: 15)
        if let ref = reserve(chord) {
            UnregisterEventHotKey(ref)
            candidates.append(chord)
        }
        if candidates.count == 3 { break }
    }
    check(candidates.count == 3, "need three unused test chords")
    let a = candidates[0], b = candidates[1], busy = candidates[2]
    let occupied = reserve(busy)!
    check(p.installHotkey(a, pass: true) && p.installHotkey(b, pass: false), "register both")
    check(prefs.bool(forKey: "pet.globalHotkeys"), "record only successful registration")
    check(!p.installHotkey(b, pass: true) && p.hotkeyNotice.contains("另一個"), "duplicate action rejected")
    check(!p.installHotkey(busy, pass: true) && p.hotkeyNotice.contains("註冊失敗"), "Carbon collision")
    check(!p.installHotkey(.binding(key: 68, modifiers: 3), pass: false), "system collision")
    check(p.passHotkey.registered && p.hideHotkey.registered && menu(a.label) && menu(b.label) &&
          !menu(busy.label), "failed edits preserve working shortcuts")
    p.unregisterGlobalHotkeys()
    check(!p.globalHotkeysEnabled && !menu(a.label) && !menu(b.label), "unregister updates menus")
    boot()
    check(menu(a.label) && menu(b.label), "failed edits never overwrite saved keys")
    UnregisterEventHotKey(occupied)
    check(p.installHotkey(busy, pass: true) && menu(busy.label) && !menu(a.label), "successful replacement")
    let released = reserve(a)
    check(released != nil, "old binding released immediately")
    if let released { UnregisterEventHotKey(released) }
    p.clearHotkeys()
    boot()
    check(!p.passHotkey.assigned && !p.hideHotkey.assigned && !p.globalHotkeysEnabled &&
          !prefs.bool(forKey: "pet.globalHotkeys"), "clear survives restart")
    check(p.installHotkey(busy, pass: false) && p.installHotkey(b, pass: true), "cleared keys available again")
    p.setupDiscoverabilityChrome()
    for panel in [p.panel!, p.closePanel!, p.hoverPanel!, p.hintPanel!] { panel.orderFrontRegardless() }
    p.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
    check(!p.panel.isVisible && !p.closePanel.isVisible && p.hoverPanel?.isVisible == false &&
          p.hintPanel?.isVisible == false && !p.globalHotkeysEnabled, "quit withdraws panels and bindings")
    for key in [busy,b] {
        let ref = reserve(key)
        check(ref != nil, "can re-register after termination")
        if let ref { UnregisterEventHotKey(ref) }
    }
    // A fresh owner releases Carbon resources even without application termination.
    var temporary: Companion3D? = Companion3D()
    check(temporary!.installHotkey(a, pass: true, persist: false), "temporary hotkey owner")
    weak var observer = temporary
    temporary = nil
    check(observer == nil, "hotkey owner does not retain controller")
    let releasedOnDeinit = reserve(a)
    check(releasedOnDeinit != nil, "deinit releases Carbon shortcut")
    if let releasedOnDeinit { UnregisterEventHotKey(releasedOnDeinit) }
    print("PASS Carbon registration, failures, persistence, replacement, clearing, termination and deinit")
}
checkStartup()
