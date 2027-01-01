import Carbon.HIToolbox

func startupChecks() {
    let early = Companion3D()
    check(!early.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false),
          "Finder reopen is handled even before panel creation")
    early.view.companion = early
    check(early.view.shadowXFrac == 0.5 && early.view.shadowYFrac == 0.032 &&
          early.view.shadowBodyWidth == early.view.bounds.width && early.view.shadowBodyHeight == early.view.bounds.height,
          "uninitialized view owner uses safe shadow defaults")
    early.shielded = false
    early.displayChanged()
    early.refreshActivity()
    early.applicationsChanged(Notification(name: NSWorkspace.activeSpaceDidChangeNotification))
    early.applyProtection(true, now: PetRuntime.uptime())
    early.applyProtection(false, now: PetRuntime.uptime(), immediate: true)
    check(early.panel == nil && early.closePanel == nil && early.timer == nil && early.activityTimer == nil,
          "early display/Space/protection notifications leave uninitialized panels safe")
    let mods = Safety.macOption | Safety.macCommand
    for (key, code) in [(49, kVK_ANSI_1), (53, kVK_ANSI_5), (33, kVK_ANSI_1),
                        (32, kVK_Space), (46, kVK_ANSI_Period), (97, kVK_ANSI_A),
                        (NSLeftArrowFunctionKey, kVK_LeftArrow), (NSF12FunctionKey, kVK_F12)] {
        let chord = HotkeyChord.binding(key: UInt32(key), modifiers: mods)
        check(chord.virtualKey == UInt32(code) && chord.label.count > 2, "character maps to intended key")
    }
    check(!Safety.macSystemConflict(key: 49, modifiers: mods) &&
          Safety.macSystemConflict(key: 32, modifiers: mods), "digit and space use distinct codes")
    check(HotkeyChord.binding(key: UInt32.max, modifiers: mods).virtualKey == nil, "no raw code fallback")
    print("PASS early reopen, shortcut mapping and unsupported keys")
    check(CompanionStatus.snoozed(.distantFuture).shortTitle == "已收起","manual hide")
    check(CompanionStatus.snoozed(Date(timeIntervalSinceNow:599)).shortTitle == "收起 10 分","timed hide")
    check(p.pack.specCount == 29 && p.pack.stretchLimit == nil && p.pack.clip("stretch").images.count == 69,"full stretch")
    print("PASS manual and timed hide, 29 clips, uncropped 69-frame stretch")
}
startupChecks()

// Shared account/fetch fixture; temporary-account tests fail if they try
// to touch a Keychain mock, while permanent-account tests can simulate failure.
final class MockEnergyFixture {
    let defaults: UserDefaults
    let allowsStoredCredentials: Bool
    var credentials = [String: String]()
    var refuseToken = false
    var replies: [(Result<ZZZNote, Error>) -> Void] = []
    var cancelled = 0

    init(defaults: UserDefaults, allowsStoredCredentials: Bool = false) {
        self.defaults = defaults
        self.allowsStoredCredentials = allowsStoredCredentials
    }

    lazy var store = EnergySession.Store(read: { [unowned self] key in
        guard self.allowsStoredCredentials else { fatalError("unexpected Keychain read") }
        return self.credentials[key] ?? ""
    }, write: { [unowned self] key, value in
        guard self.allowsStoredCredentials else { fatalError("unexpected Keychain write") }
        if self.refuseToken { throw PetKeychain.Failure.invalid }
        self.credentials[key] = value
    }, remove: { [unowned self] key in
        self.credentials.removeValue(forKey: key)
        return Safety.SecretDeleteResult()
    })

    lazy var fetch: EnergySession.Fetch = { [unowned self] _, _, _, _, reply in
        self.replies.append(reply)
        return { [unowned self] in self.cancelled += 1 }
    }

    lazy var session = EnergySession(defaults: defaults, store: store, fetch: fetch)

    func respond(_ result: Result<ZZZNote, Error>) {
        check(!replies.isEmpty, "expected an outstanding energy reply")
        replies.removeFirst()(result)
    }

    func respond(_ value: Int, _ restore: Int? = nil) {
        respond(.success(ZZZNote(current: value, max: 240, restore: restore)))
    }

    func cleanup() {
        session.unlink()
        replies.removeAll()
    }
}

func energyTests() throws {
    try withIsolatedDefaults { prefs, _ in
        let savedClock = PetRuntime.now
        PetRuntime.now = { Date() }
        defer { PetRuntime.now = savedClock }
        let fixture = MockEnergyFixture(defaults: prefs, allowsStoredCredentials: true)
        let e = fixture.session
        let controller = Companion3D(energy:e)
        defer {
            controller.hoyolabTimer?.invalidate()
            controller.activityTimer?.invalidate()
            controller.timer?.invalidate()
            fixture.cleanup()
        }
        let cache = "pet.hoyolab.snapshot.v2"
        let now = Date()
        func change(_ id:String,server:String="prod_gf_jp") throws {
            if e.linked { check(e.unlink().ok,"explicit account change") }
            try e.link(role:id,server:server,id:"123",token:"mock")
            e.refresh()
        }
        try change("1")
        fixture.respond(71,60840)
        check(e.snapshot?.current == 71,"initial data")
        let detail = e.statusLine()
        check(detail.contains("29%") && detail.contains("後滿（") && detail.contains("已同步"), "percentage and recovery time beside estimate")
        controller.applicationsChanged(Notification(name:NSWorkspace.screensDidSleepNotification))
        controller.refreshHoYoLABFromMenu()
        controller.hoyolabTick()
        check(fixture.replies.isEmpty,"no polling while screen sleeps")
        controller.snoozeUntil = .distantFuture
        controller.shielded = true
        controller.applicationsChanged(Notification(name:NSWorkspace.screensDidWakeNotification))
        controller.hoyolabTick()
        check(fixture.replies.isEmpty,"no background fetch after hidden wake")
        controller.refreshHoYoLABFromMenu()
        check(fixture.replies.count==1,"manual refresh after hidden wake")
        fixture.respond(71,60840)
        controller.snoozeUntil = nil
        controller.shielded = false
        controller.updateEnergySchedule()
        let saved = prefs.data(forKey:cache)!
        check(EnergySession(defaults:prefs,store:fixture.store,fetch:fixture.fetch).snapshot?.current == 71,"same role cache")
        prefs.set("prod_gf_us",forKey:"pet.hoyolab.server")
        check(EnergySession(defaults:prefs,store:fixture.store,fetch:fixture.fetch).snapshot == nil,"server isolation")
        prefs.set("prod_gf_jp",forKey:"pet.hoyolab.server")
        e.refresh(force:true)
        try change("2")
        check(e.snapshot == nil && e.fetching && fixture.replies.count == 2 && prefs.data(forKey:cache) == nil,"B starts immediately")
        fixture.respond(72)
        check(e.fetching && e.snapshot == nil && prefs.data(forKey:cache) == nil,"ignore late A")
        fixture.respond(80)
        check(e.snapshot?.current == 80 && e.snapshot?.live(at:now).secondsToFull == nil,"missing time")
        check(e.statusLine().contains("80/240") && e.statusLine(compact:true).contains("回滿時間未知"),"full and compact labels")
        e.refresh(force:true)
        e.unlink()
        fixture.respond(33)
        check(e.snapshot == nil && !e.linked && !e.fetching && prefs.data(forKey:cache) == nil && fixture.credentials.isEmpty,"unlink")
        prefs.set(saved,forKey:cache)
        try change("1")
        try change("1")
        fixture.respond(.failure(ZZZNoteError.notLoggedIn))
        check(e.fetching && e.error == nil,"same role relink ignores stale error")
        fixture.respond(239,60)
        let start=e.snapshot!.fetchedAt
        check(e.consumeFullNotice(visible:true,at:start) == nil,"not yet")
        check(e.consumeFullNotice(visible:false,at:start+61) == nil,"hidden")
        check(e.consumeFullNotice(visible:true,at:start+62) == nil,"estimated full is not confirmed")
        e.refresh(force:true)
        fixture.respond(240,0)
        check(e.consumeFullNotice(visible:false) == nil,"hidden confirmed full")
        check(e.consumeFullNotice(visible:true) == 240,"deferred full notice")
        check(e.consumeFullNotice(visible:true,at:start+63) == nil,"only once")
        fixture.refuseToken = true
        let original = fixture.credentials
        do {
            try e.link(role:"3",server:"prod_gf_us",id:"456",token:"other")
            check(false,"save failure")
        } catch { check(e.role == "1" && fixture.credentials == original,"overlay blocked") }
        e.unlink()
        do {
            try e.link(role:"3",server:"prod_gf_us",id:"456",token:"other")
            check(false,"save failure")
        } catch { check(!e.linked && fixture.credentials.isEmpty,"failed save cannot revive old account") }
        for restore in [nil,0,-1,1,999999] as [Int?] {
            let extra = restore.map { ",\"restore\":\($0)" } ?? ""
            let payload = Data("{\"retcode\":0,\"data\":{\"energy\":{\"progress\":{\"current\":80,\"max\":240}\(extra)}}}".utf8)
            let note = try HoYoLABZZZ.parse(payload)
            let live = EnergySnapshot(role:"1",server:"JP",current:note.current,max:note.max,restore:note.restore,fetchedAt:now).live(at:now+100000)
            check(live.current == 80 && live.secondsToFull == nil,"invalid restore never implies full")
        }
        let snap = EnergySnapshot(role:"1",server:"JP",current:238,max:240,restore:420,fetchedAt:now)
        check(snap.live(at:now+59).current==238 && snap.live(at:now+60).current==239 && snap.live(at:now+420).current==240,"partial interval")
        check(EnergySnapshot(role:"1",server:"JP",current:240,max:240,restore:nil,fetchedAt:now).live(at:now).secondsToFull == 0,"confirmed full")
        check(HoYoLABZZZ.credentials(id:"",token:"ltuid_v2=123; other=mock") == nil,"missing token")
        check(HoYoLABZZZ.credentials(id:"",token:"ltoken_v2=mock; other=mock") == nil,"missing ID")
        check(HoYoLABZZZ.credentials(id:"",token:"ltoken_v2=mock==; ltuid_v2=123")?.1 == "mock==","valid fields")
        check(HoYoLABZZZ.credentials(id:"123",token:"other=data; ltoken_v2=test") == nil,"incomplete paste must not use previous account")
        print("PASS energy session, stale replies, unlink, rollback, offline cache, unknown restore, timed refill, deferred notice, input validation")
    }
}
try energyTests()
func verifyEnergyFailureContracts() throws {
    try withIsolatedDefaults { defaults, _ in
        let fixture = MockEnergyFixture(defaults: defaults, allowsStoredCredentials: true)
        var now = Date(timeIntervalSince1970: 1700000000)
        let session = EnergySession(defaults: defaults, store: fixture.store, fetch: fixture.fetch, now: { now })
        var cancelled = 0
        _ = session.verify(role: "1", server: "prod_gf_jp", id: "123", token: "mock") { result in
            if case .failure(let error) = result, error is CancellationError { cancelled += 1 }
        }
        session.setOffline(true)
        fixture.respond(90)
        check(cancelled == 1 && fixture.cancelled == 1, "offline verification delivers cancellation exactly once")
        session.setOffline(false)
        try session.link(role: "1", server: "prod_gf_jp", id: "123", token: "mock", remember: false)
        session.refresh()
        fixture.respond(.success(ZZZNote(current: 0, max: 0)))
        check(session.snapshot == nil && session.syncError != nil, "injected malformed payload never becomes a snapshot")
        now += 599
        session.refresh()
        check(fixture.replies.isEmpty, "poll does not occur before 600 seconds")
        now += 1
        session.refresh()
        fixture.respond(239, 360)
        check(session.snapshot?.fetchedAt == now && session.syncError == nil, "injected clock timestamps refresh")
        check(HoYoLABZZZ.credentials(id: "123", token: "v2abc=.def")?.1 == "v2abc=.def", "v2 token accepts embedded equals")
        session.unlink()
        defaults.set(true, forKey: "pet.hoyolab.enabled")
        defaults.set("1", forKey: "pet.hoyolab.role")
        defaults.set("prod_gf_jp", forKey: "pet.hoyolab.server")
        fixture.credentials[HoYoLABZZZ.ltuidAccount] = "123"
        fixture.credentials[HoYoLABZZZ.ltokenAccount] = "mock"
        let legacy = EnergySession(defaults: defaults, store: fixture.store, fetch: fixture.fetch, now: { now })
        legacy.refresh(userInitiated: true)
        fixture.respond(239, 360)
        check(legacy.warning != nil && legacy.syncError == nil && legacy.freshness(at: now) == .synced,
              "migration failure is a warning, not failed sync")
        _ = legacy.consumeFullNotice(visible: true, at: now)
        legacy.refresh(force: true)
        fixture.respond(240, 0)
        check(legacy.confirmedFull && legacy.consumeFullNotice(visible: true, at: now) == 240,
              "migration warning does not suppress genuine full notice")
        legacy.unlink()
    }
    print("PASS energy cancellation, rejected payload, 600-second clock and migration warning")
}
try verifyEnergyFailureContracts()

func verifyUnreadableReminders() {
    withIsolatedDefaults { defaults, _ in
        let original = Data("[{\"kind\":\"future-kind\"}]".utf8)
        let now = Date(timeIntervalSince1970: 1700000000)
        defaults.set(original, forKey: LocalReminder.listKey)
        let mirror = LocalReminder(kind: .water, fireAt: now + 600)
        mirror.save(defaults)
        check(LocalReminder.restore(defaults).first?.kind == .water &&
              defaults.data(forKey: LocalReminder.listKey) == original &&
              defaults.data(forKey: LocalReminder.listKey + ".unreadable") == original,
              "unknown or unreadable list is never overwritten on restore")
        LocalReminder.persist([mirror], defaults)
        check(defaults.data(forKey: LocalReminder.listKey + ".unreadable") == original,
              "explicit new list retains recovery bytes")
        let older = Data("[{\"kind\":\"water\",\"fireAt\":\(now.timeIntervalSinceReferenceDate + 600)}]".utf8)
        defaults.set(older, forKey: LocalReminder.listKey)
        mirror.save(defaults)
        let migrated = LocalReminder.restore(defaults)
        check(migrated.count == 1 && migrated[0].interval == 0 &&
              migrated == LocalReminder.restore(defaults), "old schema defaults missing fields and persists stable ID")
        let independent = LocalReminder(kind: .rest, fireAt: now + 1200)
        let replacement = LocalReminder(kind: .zzzBattery, fireAt: now + 300)
        check(ReminderStore.merge(list: [mirror, independent], legacy: nil) == [independent], "legacy consume/cancel affects only mirror")
        check(ReminderStore.merge(list: [mirror, independent], legacy: replacement) == [independent, replacement], "legacy replacement is isolated")
        let paused = LocalReminder(kind: .rest, fireAt: now - 600, remaining: 180)
        check(paused.statusLine(at: now).contains("已暫停"), "paused reminder is not shown as overdue")
        let recurring = LocalReminder(kind: .water, fireAt: now + 2700, interval: 2700)
        let pausedRecurring = LocalReminder(kind: .rest, fireAt: now - 600, interval: 3600, remaining: 180)
        let encoded = try! JSONEncoder().encode([recurring, pausedRecurring])
        var rows = try! JSONSerialization.jsonObject(with: encoded) as! [Any]
        rows.insert(["kind": "future-kind", "fireAt": now.timeIntervalSinceReferenceDate + 1, "futureProperty": "preserve"], at: 1)
        rows.append(3)  // one malformed row must not poison the two supported records
        let mixed = try! JSONSerialization.data(withJSONObject: rows)
        defaults.set(mixed, forKey: LocalReminder.listKey)
        recurring.save(defaults)
        let controller = Companion3D()
        controller.startupPhase = .loading
        controller.emotesEnabled = false
        controller.reminders = LocalReminder.restore(defaults)
        check(controller.reminders == [recurring, pausedRecurring] && defaults.data(forKey: LocalReminder.listKey) == mixed,
              "mixed unreadable list salvages all supported records without overwriting original")
        controller.scheduleReminder(replacement) // normal controller writer, not a test-only store path
        let relaunched = LocalReminder.restore(defaults)
        check(relaunched.contains(recurring) && relaunched.contains(pausedRecurring) && relaunched.contains(replacement),
              "normal reminder mutation and relaunch retain supported recurrence and pause")
        let unreadable = LocalReminder.listKey + ".unreadable"
        let recoverable = [defaults.data(forKey: unreadable)].compactMap { $0 } +
            (defaults.array(forKey: unreadable + ".history") as? [Data] ?? [])
        check(recoverable.contains(mixed), "exact original mixed bytes survive later normal writes")

    }
    print("PASS unreadable reminder preservation and paused summary")
}
verifyUnreadableReminders()

// Advance one simulated day at the scan cadence without changing the system clock.
func dayOfDisplayChanges() {
    let main = CGRect(x:0, y:0, width:1920, height:1080)
    let second = CGRect(x:-1080, y:-500, width:1080, height:1920)
    let game = ActivityWindow(pid:91, bounds:main, opaque:true, game:true, id:77, onScreen:true, layer:0)
    let slides = ActivityWindow(pid:80, bounds:second, opaque:true, game:false, id:78, onScreen:true, layer:0)
    var session = PlaySession()
    for secondOfDay in 0..<86400 {
        let phase = (secondOfDay / 60) % 6
        let screens = phase == 2 ? [main] : [main,second]
        let visible: [ActivityWindow]
        let expected: GameShield.Destination
        switch phase {
        case 0,5: visible = []; expected = .normal
        case 1: visible = [game]; expected = .rest(1)
        case 2: visible = [game]; expected = .hidden
        case 3: visible = [game,slides]; expected = .hidden
        default: visible = [slides]; expected = .rest(0)
        }
        let result = session.destination(front: phase == 1 || phase == 2 ? 91 : 80,
            activeGame: phase == 1 || phase == 2, windows: visible, displays: screens,
            fits: Array(repeating:true, count:screens.count), preferred:0, now:Double(secondOfDay))
        check(result == expected, "display route at simulated second \(secondOfDay)")
    }
    print("PASS 86400 simulated scans, game, presentation, portrait screen disconnect and return")
}
dayOfDisplayChanges()

func dueBatteryTest() throws {
    try withIsolatedDefaults { prefs, _ in
        let savedClock = PetRuntime.now
        PetRuntime.now = { Date() }
        defer { PetRuntime.now = savedClock }
        let fixture = MockEnergyFixture(defaults: prefs)
        let session = fixture.session
        defer { fixture.cleanup() }
        try session.link(role:"1",server:"JP",id:"123",token:"mock",verified:ZZZNote(current:239,max:240,restore:60),remember:false)
        let c = Companion3D(energy:session)
        c.panel = panel(p.panelSize)
        c.closePanel = panel(NSSize(width:108,height:32))
        c.panel.alphaValue = 0
        c.panel.ignoresMouseEvents = true
        c.panel.orderFrontRegardless()
        defer {
            c.hoyolabTimer?.invalidate()
            c.activityTimer?.invalidate()
            c.timer?.invalidate()
            c.panel.orderOut(nil)
            c.closePanel.orderOut(nil)
        }
        c.pack = p.pack
        c.screen = display
        c.setMode(.quiet)
        c.emotesEnabled = false
        let due = LocalReminder(kind:.zzzBattery, fireAt:Date(timeIntervalSinceNow:-5))
        check(due.statusLine(at: due.fireAt.addingTimeInterval(-3600)).hasSuffix("剩 1 時 0 分") &&
              due.statusLine(at: due.fireAt.addingTimeInterval(-60.1)).hasSuffix("剩 2 分") &&
              due.statusLine(at: due.fireAt).hasSuffix("提醒已到"), "reminder clock rounds up until due")
        c.reminders = [due]
        c.shielded = true
        c.checkReminders(now:1)
        check(fixture.replies.isEmpty && c.activeReminder == due,"game holds battery reminder")
        c.shielded = false
        for i in 2...7 { c.checkReminders(now:Double(i)) }
        check(fixture.replies.count == 1 && c.activeReminder == due,"single refresh, no early estimate")
        fixture.respond(.success(ZZZNote(current:82,max:240,restore:56880)))
        c.checkReminders(now:8)
        check(c.activeReminder == nil && c.reminderInspectLine()?.contains("82/240") == true,"consumption supersedes estimate")
        c.reminders = [due]
        c.checkReminders(now:9)
        fixture.respond(.failure(URLError(.notConnectedToInternet)))
        c.checkReminders(now:10)
        check(c.reminderInspectLine() == due.kind.banner,"offline remains explicitly estimated")
        c.reminders = [due]
        c.checkReminders(now:11)
        fixture.respond(.success(ZZZNote(current:240,max:240,restore:0)))
        c.checkReminders(now:12)
        check(c.reminderInspectLine()?.contains("已回滿") == true && session.consumeFullNotice(visible:true) == nil,
              "manual and confirmed reminders coalesced")
        c.checkReminders(now:73)
        check(c.reminderInspectLine() == nil && fixture.replies.isEmpty,"no duplicate reminder")
        c.reminders = [due]
        c.checkReminders(now:74)
        check(session.fetching && fixture.replies.count == 1, "due reminder awaits server")
        c.toggleOffline()
        check(!session.fetching && c.activeReminder == nil && c.reminderInspectLine() == due.kind.banner,
              "offline cancels pending sync and delivers local estimate")
        fixture.respond(.success(ZZZNote(current:10,max:240)))
        c.reminders = [due]
        c.checkReminders(now:75)
        check(fixture.replies.isEmpty && session.snapshot?.current == 240 && !session.confirmedFull, "offline reminder never queries")
        session.setOffline(false)
        let edited = LocalReminder(kind: .zzzBattery, fireAt: PetRuntime.now() - 1)
        c.reminders = [edited]
        c.checkReminders(now: 80)
        check(session.fetching && c.refreshingReminder?.id == edited.id && fixture.replies.count == 1,
              "due reminder starts one pending refresh")
        c.editReminder(edited.id, delete: false)
        check(c.refreshingReminder == nil && c.activeReminder == nil && c.reminders.first?.remaining != nil,
              "pausing a pending reminder clears its refresh ownership")
        c.checkReminders(now: 81)
        check(fixture.replies.count == 1, "paused reminder does not start another fetch")
        c.editReminder(edited.id, delete: false, at: PetRuntime.now() - 1)
        c.checkReminders(now: 82)
        check(c.refreshingReminder?.id == edited.id && fixture.replies.count == 1,
              "resuming while old fetch is pending does not duplicate the request")
        c.editReminder(edited.id, delete: true)
        check(c.refreshingReminder == nil && c.activeReminder == nil,
              "deleting a pending reminder clears its refresh ownership")
        fixture.respond(82)
        print("PASS blocked, refreshing, spent, offline, confirmed, paused and deleted energy reminders")
    }
}
try dueBatteryTest()

func energyScheduleTest() throws {
    try withIsolatedDefaults { prefs, _ in
        let savedClock = PetRuntime.now
        PetRuntime.now = { Date() }
        defer { PetRuntime.now = savedClock }
        let fixture = MockEnergyFixture(defaults: prefs)
        let session = fixture.session
        defer { fixture.cleanup() }
        try session.link(role:"9",server:"prod_gf_jp",id:"123",token:"mock",remember:false)
        let c = Companion3D(energy:session)
        defer {
            c.hoyolabTimer?.invalidate()
            c.activityTimer?.invalidate()
            c.timer?.invalidate()
            c.hoverPanel?.orderOut(nil)
            c.hintPanel?.orderOut(nil)
        }
        c.setupDiscoverabilityChrome()
        check(session.updated == nil && fixture.replies.isEmpty && c.hoyolabTimer == nil, "toolbar construction never starts sync")
        for window in [c.hoverPanel!, c.hintPanel!] {
            check(!window.canBecomeKey && !window.canBecomeMain && window.ignoresMouseEvents &&
                  window.hasShadow && window.alphaValue == 0 && !window.hidesOnDeactivate, "passive overlay")
        }
        check(!p.panel.hasShadow && p.closePanel.hasShadow && !p.closePanel.ignoresMouseEvents, "separate pet and close button policies")
        c.startHoYoLABIfLinked()
        check(fixture.replies.isEmpty && c.hoyolabTimer == nil,"wait for first display decision")
        c.shielded = false
        c.updateEnergySchedule()
        check(fixture.replies.count == 1 && c.hoyolabTimer?.isValid == true,"one initial sync")
        c.snoozeUntil = .distantFuture
        c.updateEnergySchedule()
        c.hoyolabTick()
        check(fixture.replies.count == 1 && fixture.cancelled == 1 && c.hoyolabTimer == nil,"snooze cancels background sync")
        c.snoozeUntil = nil
        c.refuge = area
        c.updateEnergySchedule()
        check(fixture.replies.count == 1 && !session.fetching,"secondary display refuge remains paused")
        c.refuge = nil
        c.shielded = true
        c.updateEnergySchedule()
        c.refreshHoYoLABFromMenu()
        check(fixture.replies.count == 2 && session.fetching,"manual refresh allowed when hidden")
        c.toggleOffline()
        check(fixture.cancelled == 2 && !session.fetching && c.hoyolabTimer == nil,"offline cancels manual refresh")
        c.shielded = false
        c.updateEnergySchedule()
        c.hoyolabTick()
        c.refreshHoYoLABFromMenu()
        check(fixture.replies.count == 2,"no timer or manual request offline")
        c.toggleOffline()
        for _ in 0..<5 { c.updateEnergySchedule(); c.hoyolabTick() }
        check(fixture.replies.count == 3 && session.fetching,"resume once")
        for reply in fixture.replies.dropLast() { reply(.failure(ZZZNoteError.notLoggedIn)) }
        check(session.fetching && session.pause == nil,"late reply ignored")
        fixture.replies.last?(.success(ZZZNote(current:90,max:240)))
        c.toggleOffline()
        c.toggleOffline()
        check(fixture.replies.count == 3, "rapid toggles respect a fresh snapshot")
        c.shielded = true
        c.updateEnergySchedule()
        c.toggleHiddenSync()
        check(c.hoyolabTimer != nil && fixture.replies.count == 3, "opt in while hidden respects ten-minute throttle")
        c.toggleHiddenSync()
        check(c.hoyolabTimer == nil, "disable background timer again")
        session.unlink()
        let orphan = Timer(timeInterval: 30, repeats: true) { _ in }
        c.hoyolabTimer = orphan
        c.updateEnergySchedule()
        check(c.hoyolabTimer == nil && !orphan.isValid, "unlink invalidates remaining energy timer")
        print("PASS startup, hide, game refuge, hidden refresh, offline cancellation and throttled resume")
    }
}
try energyScheduleTest()

// New runtime regressions use a disposable controller with a throwaway defaults
// domain and mock account. The normal companion and the real Keychain are not used.
func verifyReminderCommandClock() {
    withIsolatedDefaults { prefs, _ in
        let savedClock = PetRuntime.now
        var date = Date(timeIntervalSince1970: 1_700_000_100)
        PetRuntime.now = { date }
        defer { PetRuntime.now = savedClock }
        let c = Companion3D()
        c.remindRest25()
        c.remindWater45()
        c.repeatRest()
        c.repeatWater()
        c.repeatWater()
        check(c.reminders.count == 4, "duplicate repeat is rejected")
        let cases: [(LocalReminder.Kind, Double, Double)] = [
            (.rest, 0, 1500), (.water, 0, 2700), (.rest, 3600, 3600), (.water, 2700, 2700)
        ]
        for (kind, interval, delay) in cases {
            check(c.reminders.contains { $0.kind == kind && $0.interval == interval && $0.fireAt == date + delay },
                  "command uses injected deadline for " + kind.rawValue)
        }
        guard let rest = c.activeReminder else { check(false, "active rest fixture"); return }
        date += 120
        c.editReminder(rest.id, delete: false)
        check(c.reminders.first(where: { $0.id == rest.id })?.remaining == 1380, "pause uses injected clock")
        date += 200
        c.editReminder(rest.id, delete: false)
        check(c.reminders.first(where: { $0.id == rest.id })?.fireAt == date + 1380,
              "resume uses injected clock")
        check(LocalReminder.restore(prefs).count == 4, "all reminders remain persisted")
        print("PASS reminder commands, pause and resume use injected wall clock")
    }
}
verifyReminderCommandClock()

func verifyStatusIconAccessibility() {
    withIsolatedDefaults { _, _ in
        let c = Companion3D()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        c.statusItem = item
        defer { NSStatusBar.system.removeStatusItem(item); c.statusItem = nil }
        c.shielded = false
        c.lockClickThrough = true
        c.updateStatusIcon()
        let manual = item.button?.image?.accessibilityDescription
        check(manual == "滑鼠穿透中 · 手動開啟", "status icon manual accessibility summary")
        c.ruleQuiet = true
        c.updateStatusIcon()
        check(item.button?.image?.accessibilityDescription == "滑鼠穿透中 · 依 App 規則" &&
              item.button?.image?.accessibilityDescription != manual,
              "same appearance updates accessibility summary for rule pass")
        print("PASS accessibility label changes on same status icon appearance")
    }
}
verifyStatusIconAccessibility()

func verifyLazyCharacterMenu() {
    let previous = CharacterPackCatalog.packsRootOverride
    let directory = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("pack-menu-fixture-" + UUID().uuidString)
    CharacterPackCatalog.packsRootOverride = directory
    defer {
        CharacterPackCatalog.packsRootOverride = previous
        try? FileManager.default.removeItem(at: directory)
    }
    let context = p.contextMenu(), status = NSMenu()
    p.populate(status, context: false)
    check(!FileManager.default.fileExists(atPath: directory.path), "root menus don't scan character-pack directory")
    for root in [context, status] {
        guard let sub = root.item(withTitle: "角色包")?.submenu else {
            check(false, "root menu has character submenu"); return
        }
        check(sub.item(withTitle: "打開角色包資料夾") != nil, "lazy menu keeps folder action")
        check(root.items.filter { $0.action == #selector(Companion3D.toggleHideShow) }.count == 1,
              "root menu contains a single visibility action")
    }
    guard let sub = status.item(withTitle: "角色包")?.submenu else { return }
    p.menuWillOpen(status)
    p.menuWillOpen(sub)
    p.menuNeedsUpdate(sub)
    check(FileManager.default.fileExists(atPath: directory.path), "submenu update scans on demand")
    p.menuDidClose(sub)
    check(p.menuOpen, "closing character submenu doesn't release root menu tracking")
    p.menuDidClose(status)
    check(!p.menuOpen, "closing root ends tracking")
    print("PASS lazy character catalog, unique root visibility actions and nested tracking")
}
verifyLazyCharacterMenu()

func verifyHoverEnergyClockAndReset() throws {
    try withIsolatedDefaults { prefs, _ in
        let fixture = MockEnergyFixture(defaults: prefs)
        let session = fixture.session
        let savedClock = PetRuntime.now
        defer { PetRuntime.now = savedClock; fixture.cleanup() }
        try session.link(role: "1", server: "prod_gf_jp", id: "123", token: "mock",
                         verified: ZZZNote(current: 238, max: 240, restore: 420), remember: false)
        let c = Companion3D(energy: session)
        c.pack = p.pack
        c.screen = display
        c.panel = PetChromePanel(size: c.panelSize, hasShadow: false)
        c.closePanel = PetChromePanel(size: NSSize(width: 108, height: 32))
        c.panel.contentView = c.view
        c.view.companion = c
        c.shielded = false
        c.panel.alphaValue = 0
        c.panel.ignoresMouseEvents = true
        c.reduceMotionPreference = true
        c.move(to: display, fraction: 0.5)
        c.enterState(.idle, clip: "idle", now: PetRuntime.uptime())
        c.panel.orderFrontRegardless()
        defer {
            c.timer?.invalidate()
            c.activityTimer?.invalidate()
            c.hoyolabTimer?.invalidate()
            c.sizeSaveTimer?.invalidate()
            c.desktopMonitor.reset()
            c.panel.orderOut(nil)
            c.closePanel.orderOut(nil)
            c.hoverPanel?.orderOut(nil)
            c.hintPanel?.orderOut(nil)
        }
        c.setupDiscoverabilityChrome()
        c.introSeen = true
        c.setHoverBar(visible: true, animated: false)
        let date = session.snapshot!.fetchedAt + 60
        PetRuntime.now = { date }
        let bar = c.hoverPanel!.frame
        let now = PetRuntime.uptime()
        c.lastBatteryPillAt = now - 9
        c.updateHoverChrome(cursor: CGPoint(x: bar.midX, y: bar.midY), now: now)
        check(c.hoverEnergyHint && c.hintView?.text == session.statusLine(at: date, compact: true)
              && abs((c.hintView?.batteryFraction ?? 0) - 239.0 / 240) < 1e-6,
              "hover battery uses injected wall clock, including live fraction")
        c.showHint("reset fixture", glyph: .info, seconds: 5)
        check(!c.hoverEnergyHint, "ordinary hint clears energy-hint ownership")

        // A movement interruption must clear the grab, sway, tilt and speech
        // together rather than leaving a stale grip after pass-through.
        c.hideHoverChrome()
        let point = CGPoint(x: c.panel.frame.midX, y: c.panel.frame.midY)
        c.grab(point)
        c.drag(CGPoint(x: point.x + 60, y: point.y + 120))
        check(c.dragged && c.held != nil, "real controller drag before rule interruption")
        c.view.dragTiltDeg = 2
        c.sway.grip = CGPoint(x: 0.5, y: 0.5)
        c.grabSpeech.begin(now)
        c.applyForegroundRule(.quiet, name: "fixture")
        check(c.held == nil && !c.dragged && c.view.dragTiltDeg == 0 && c.sway.grip == nil &&
              !c.grabSpeech.active, "foreground rule cancels complete grab state")
        c.applyForegroundRule(.automatic, name: nil)
        c.move(to: display, fraction: 0.5)

        // Restore preferences without transient pass-through announcements.
        c.startTemporaryPass(until: date + 600)
        c.lockClickThrough = true
        c.showHint("reset fixture", glyph: .info, seconds: 5)
        let before = c.hintView?.text
        check(c.temporaryUntil != nil && c.lockClickThrough, "fixture has simultaneous pass sources")
        c.pinned = false
        c.followAllSpaces = false
        c.lifeEnabled = false
        c.strokesEnabled = false
        c.responsive = false
        c.hoverChromeEnabled = false
        c.approachCursor = false
        c.seekSill = false
        c.resetDesktopSettings()
        check(!c.lockClickThrough && c.temporaryUntil == nil && c.mode == .free &&
              c.pinned && c.followAllSpaces && c.lifeEnabled && c.strokesEnabled &&
              c.responsive && c.hoverChromeEnabled && c.approachCursor && c.seekSill,
              "reset restores manual/timed pass and desktop flags")
        check(!DesktopFlag.lockClickThrough.read(prefs) && DesktopFlag.pinned.read(prefs) &&
              DesktopFlag.followAllSpaces.read(prefs) && DesktopFlag.lifeEnabled.read(prefs) &&
              DesktopFlag.hoverChrome.read(prefs) && DesktopFlag.responses.read(prefs),
              "reset writes final defaults directly")
        check(c.hintView?.text == before, "reset does not emit transient pass-through notification")
        print("PASS battery wall clock, interrupted grab and batched desktop reset")
    }
}
try verifyHoverEnergyClockAndReset()

func packLimitsTest() throws {
    func rejects(_ test: () throws -> Void) -> Bool {
        do { try test(); return false } catch is PackIssue { return true } catch { return false }
    }
    for (file, limit) in [(PackFile.frame, 8_000_000), (.mask, 20_000_000),
                          (.manifest, 2_000_000), (.extras, 200_000)] {
        var budget = PackBudget()
        try budget.reserve(bytes: limit, for: file)
        check(rejects { try budget.reserve(bytes: limit + 1, for: file) }, "per-file limit")
    }
    // Exercise both accounting limits without allocating hundreds of MiB.
    var budgets = [PackBudget(), PackBudget()]
    for i in budgets.indices {
        for _ in 0..<10 { try budgets[i].reserve(bytes: 20_000_000, for: .mask) }
        var leftover = 384 * 1024 * 1024 - 200_000_000
        while leftover > 0 {
            let chunk = min(leftover, 8_000_000)
            try budgets[i].reserve(bytes: chunk, for: .frame)
            leftover -= chunk
        }
        check(rejects { try budgets[i].reserve(bytes: 1, for: .frame) }, "total bytes")
        check(rejects { try budgets[i].reserve(pixels: 192_000_001, maskPixels: 1) }, "clip pixels")
        check(rejects { try budgets[i].reserve(pixels: 16_000_001, maskPixels: 64_000_001) }, "mask pixels")
        for _ in 0..<6 { try budgets[i].reserve(pixels: 192_000_000, maskPixels: 64_000_000) }
        try budgets[i].reserve(pixels: 48_000_000, maskPixels: 1)
        check(rejects { try budgets[i].reserve(pixels: 1, maskPixels: 1) }, "total pixels")
    }
    print("PASS independent base and Extras budgets at the limit and one unit over")
}
try packLimitsTest()

func packFallbackTest() throws {
    try withIsolatedDefaults { prefs, _ in
        let bad = FileManager.default.temporaryDirectory.appendingPathComponent("pack-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: bad, withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:bad) }
        let good = URL(fileURLWithPath: CommandLine.arguments[1])
        try Data(contentsOf: good.appendingPathComponent("manifest.json")).write(to:bad.appendingPathComponent("manifest.json"))
        prefs.set(bad.path,forKey:"packPath")
        prefs.set(good.path,forKey:"previousPackPath")
        let recovered = p.initialPack(defaults:prefs, fallback:[])
        check(recovered?.specCount == 29 && recovered?.stretchLimit == nil && recovered != nil &&
              prefs.string(forKey:"packPath") == good.path && prefs.object(forKey:"previousPackPath") == nil,"pack recovery")
        prefs.removeObject(forKey:"packPath")
        prefs.set(good.path,forKey:"previousPackPath")
        check(p.initialPack(defaults:prefs, fallback:[]) != nil &&
              prefs.string(forKey:"packPath") == good.path && prefs.object(forKey:"previousPackPath") == nil,
              "promote a lone previous path")
        let boot = Companion3D()
        do {
            let resources = PetRuntime.resources
            defer { PetRuntime.resources = resources }
            PetRuntime.resources = bad
            check(boot.startupBuiltInPack() == nil && prefs.string(forKey:"packPath") == good.path,
                  "unavailable built-in does not erase paths")
        }
        prefs.set(bad.path,forKey:"previousPackPath")
        check(boot.panel == nil && boot.startupBuiltInPack()?.specCount == 29 &&
              prefs.object(forKey:"packPath") == nil && prefs.object(forKey:"previousPackPath") == nil &&
              prefs.bool(forKey:"preferBuiltInPack"), "restore before panels exist")
        prefs.removeObject(forKey:"preferBuiltInPack")
        let stale = bad.appendingPathComponent("桌寵.app/Contents/Resources/pack").path
        prefs.set(stale,forKey:"packPath"); prefs.set("dereqina",forKey:"pet.activePackId")
        check(boot.loadStartupPack()?.rootURL.standardizedFileURL == good.standardizedFileURL && prefs.object(forKey:"packPath") == nil,"stock startup never uses stale old application path")
        prefs.set(stale,forKey:"packPath"); prefs.set("pack-pmx-0.5.11",forKey:"pet.activePackId")
        check(boot.loadStartupPack()?.rootURL.standardizedFileURL == good.standardizedFileURL && prefs.string(forKey:"pet.activePackId")=="dereqina","old stock legacy ID upgrades to current stock")
        prefs.set(stale,forKey:"packPath"); prefs.set("missing-role",forKey:"pet.activePackId")
        boot.pack = boot.loadStartupPack()
        check(boot.currentPackId=="dereqina" && prefs.string(forKey:"pet.activePackId")=="missing-role" && prefs.string(forKey:"packPath")==stale,"fallback keeps real actual role and does not erase saved selection")
        print("PASS last usable pack, stock source precedence and restoration before panel creation")

        let copy = bad.appendingPathComponent("external")
        try FileManager.default.copyItem(at:good, to:copy)
        let external = try PetPack(rootURL:copy)
        try FileManager.default.moveItem(at:copy, to:bad.appendingPathComponent("unavailable"))
        check(external.clip("greeting").spec.id == "greeting" && external.clip("walk").spec.id == "walk",
              "uncached clips survive a disconnected folder")
        check((try? PetPack(rootURL:copy)) == nil, "cannot load missing folder again")
        print("PASS snapshot playback after source folder disappears")
    }
}
try packFallbackTest()

func checkDisplayPreferences() {
    withIsolatedDefaults { saved, domain in
        saved.set(["screen":"first","x":0.35],forKey:"manualHome")
        var memory = PositionMemory.load(saved)
        check(memory.fixed?.fraction == 0.35 && memory.recent == memory.fixed, "migrate old position")
        memory.recent = HomePosition(key:"second",fraction:0.72)
        memory.save(saved)
        var sizes = PetSizes()
        sizes.set(108,for:"first")
        sizes.set(216,for:"second")
        sizes.save(saved)
        let next = UserDefaults(suiteName:domain)!
        check(PositionMemory.load(next) == memory, "recent position never replaces fixed position")
        check(PetSizes.load(next).width("first") == 108 && PetSizes.load(next).width("second") == 216, "two widths persist")
        let restored = Companion3D()
        saved.set("stay", forKey:"companionMode")
        saved.set(false, forKey:"pet.pinned")
        saved.set(true, forKey:"lockClickThrough")
        saved.set(false, forKey:"followAllSpaces")
        saved.set(false, forKey:"pet.explore")
        saved.set(true, forKey:"pet.reduceMotion")
        restored.loadPreferences(next)
        check(restored.mode == .stay && !restored.pinned, "restore mode and level")
        check(restored.lockClickThrough && !restored.followAllSpaces, "restore pass and spaces")
        check(!restored.approachCursor && !restored.seekSill, "migrate disabled exploration")
        check(restored.reduceMotionPreference == true && restored.widthPt == sizes.fallback, "restore motion and width")
        saved.set(true, forKey:"pet.approachCursor")
        restored.loadPreferences(next)
        check(restored.approachCursor && !restored.seekSill, "explicit approach overrides only its legacy setting")
        next.set(["first":-1, "second":900],forKey:PetSizes.key)
        next.set(["fixed":["x":"incorrect"]],forKey:PositionMemory.key)
        check(PetSizes.load(next).widths.isEmpty && PositionMemory.load(next).fixed == nil, "bad preferences ignored")
        print("PASS positions, per-display sizes, migration and invalid saved values")
    }
}
checkDisplayPreferences()

func frameStoreCacheChecks() throws {
    guard p.pack.hasPoses else { return }
    let pack = try PetPack(rootURL: p.pack.rootURL)
    let store = FrameStore()
    let idle = pack.clip("idle")
    let first = DisplaySample(clip: idle, index: 0, flipped: false)
    let nativePixels = CGSize(width: 288, height: 312)
    func native(_ sample: DisplaySample) -> CGImage? {
        store.frame(sample, pack: pack, pixels: nativePixels) {
            FrameStore.nativeFrame(sample, pack: pack, compact: true).map {
                FrameStore.Frame(image: $0, x: (288 - $0.width) / 2, y: 0)
            }
        }?.image
    }
    let original = native(first)
    guard let original else { check(false, "decode native frame"); return }
    check(original.width < 288 && original.height == 312, "transparent columns removed")
    check(store.bytes == original.bytesPerRow * original.height, "stride-based cost")
    func restoredPixels(_ frame: CGImage) -> Data {
        let context = CGContext(data: nil, width: 288, height: 312, bitsPerComponent: 8,
                                bytesPerRow: 288 * 4, space: frame.colorSpace!,
                                bitmapInfo: frame.bitmapInfo.rawValue)!
        context.draw(frame, in: CGRect(x: (288 - frame.width) / 2, y: 0, width: frame.width, height: 312))
        return Data(bytes: context.data!, count: context.bytesPerRow * context.height)
    }
    var clips = [String: LoadedClip]()
    for id in ["idle", "start", "walk", "stop", "rightstart", "rightwalk", "rightstop"] {
        let clip = pack.clip(id)
        clips[id] = clip
        for index in clip.images.indices {
            let sample = DisplaySample(clip: clip, index: index, flipped: false)
            let cached = native(sample)
            guard let cached else { check(false, "native cache admission"); return }
            guard let full = FrameStore.nativeFrame(sample, pack: pack) else {
                check(false, "decode reference frame"); return
            }
            check(restoredPixels(cached) == restoredPixels(full), "lossless centered frame")
            check(store.bytes <= FrameStore.limit, "bounded frame store")
        }
    }
    check(pack.cachedClipCount == 7 && clips.allSatisfy { pack.clip($0.key) === $0.value },
          "return trip retains both directions")
    check(native(first) === original, "all 210 frames fit without evicting idle")
    var renders = 0
    func reduced(_ sample: DisplaySample, _ owner: PetPack) -> CGImage? {
        store.frame(sample, pack: owner, pixels: CGSize(width: sample.clip.spec.width / 2, height: sample.clip.spec.height / 2)) {
            renders += 1
            let image = original.cropping(to: CGRect(x: 0, y: 0, width: 16, height: 16))!
            return FrameStore.Frame(image: image, x: 0, y: 0)
        }?.image
    }
    let thumbnail = reduced(first, pack)
    check(thumbnail?.width == 16 && reduced(first, pack) === thumbnail
          && renders == 1, "size change invalidates native pixels and reuses thumbnail")
    let replacement = DisplaySample(clip: p.pack.clip("idle"), index: 0, flipped: false)
    _ = reduced(replacement, p.pack)
    check(renders == 2, "pack change invalidates matching frame IDs")
    // Charge the full native stride for each key to exercise overflow without
    // allocating a large synthetic pack. Loop frames must displace transitions.
    store.clear()
    let full = FrameStore.nativeFrame(first, pack: pack)!
    let entry = FrameStore.Frame(image: full, x: 0, y: 0)
    let capacity = FrameStore.limit / entry.cost
    for id in ["start", "rightstart", "idle"] {
        let clip = clips[id]!
        for index in clip.images.indices {
            let sample = DisplaySample(clip: clip, index: index, flipped: false)
            _ = store.frame(sample, pack: pack, pixels: nativePixels) { entry }
            check(store.bytes <= FrameStore.limit, "fixed byte budget during overflow")
        }
    }
    let inserted = ["start", "rightstart", "idle"].reduce(0) { $0 + clips[$1]!.frameCount }
    check(store.bytes == min(capacity, inserted) * entry.cost, "overflow exercised at native stride")
    for index in idle.images.indices {
        let sample = DisplaySample(clip: idle, index: index, flipped: false)
        let hit = store.frame(sample, pack: pack, pixels: nativePixels) { nil }
        check(hit?.image === full, "transitions cannot displace an idle loop")
    }
    let idleImages = idle.images
    let geometry = FrameStore.FilterGeometry(size: CGSize(width:180,height:195), backingScale:2, divisor:9)
    let resized = FrameStore.FilterGeometry(size: CGSize(width:216,height:234), backingScale:2, divisor:7)
    store.remember(idleImages[0], geometry: geometry, filtered: (idleImages[0], 0), cost: entry.cost)
    check(store.bytes <= FrameStore.limit && store.blendBytes == entry.cost && store.filtered(idleImages[0], geometry: geometry) != nil,
          "blend endpoint admission is independent of the full sprite cache")
    store.clear()
    for i in 0...2 {
        store.remember(idleImages[i], geometry: geometry, filtered: (idleImages[i], CGFloat(i)), cost: entry.cost)
    }
    check(store.bytes == 0 && store.blendBytes == 2 * entry.cost && store.filtered(idleImages[0], geometry: geometry) == nil &&
          store.filtered(idleImages[2], geometry: geometry)?.inset == 2, "only the two latest blend endpoints survive")
    check(store.filtered(idleImages[2], geometry: resized) == nil,
          "crossfade endpoints cannot reuse a stale crop or sharpen strength after resize")
    store.clearBlend()
    check(store.blendBytes == 0 && store.filtered(idleImages[2], geometry: geometry) == nil, "blend endpoints released after fade")
    _ = pack.clip("perch")
    check(pack.cachedClipCount == 6, "unrelated clips restore normal limit")
    pack.setActiveClip("perch")
    pack.trimCache()
    store.clear()
    check(pack.cachedClipCount == 2 && store.bytes == 0 && store.filtered(idleImages[2], geometry: geometry) == nil,
          "pressure retains only idle and active clips and clears all filtered pixels")
    let wide = CGContext(data: nil, width: 432, height: 432, bitsPerComponent: 8, bytesPerRow: 432 * 4,
                         space: CGColorSpace(name: CGColorSpace.displayP3)!,
                         bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)!
    wide.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
    wide.fill(CGRect(x: 0, y: 0, width: 432, height: 432))
    let unusual = wide.makeImage()!
    let render = FrameStore.Frame(image: unusual, x: 0, y: 0)
    let large = CGSize(width: 432, height: 432)
    _ = store.frame(first, pack: pack, pixels: large) { render }
    check(store.bytes < render.cost, "non-BGRA source actually compressed")
    let restored = store.frame(first, pack: pack, pixels: large) { nil }!.image
    check(restored.bitmapInfo == unusual.bitmapInfo && restored.colorSpace == unusual.colorSpace &&
          (restored.dataProvider!.data! as Data) == (unusual.dataProvider!.data! as Data),
          "packed frames retain actual color space, format and pixels")
    let a = LoadedClip(spec: idle.spec, images: idle.images, mask: idle.mask, renderKey: "derived",
                       frameOverrides: [0: Data([1])])
    let b = LoadedClip(spec: idle.spec, images: idle.images, mask: idle.mask, renderKey: "derived",
                       frameOverrides: [0: Data([2])])
    let aSample = DisplaySample(clip: a, index: 0, flipped: false)
    let bSample = DisplaySample(clip: b, index: 0, flipped: false)
    _ = store.frame(aSample, pack: pack, pixels: nativePixels) { entry }
    let alternative = store.frame(bSample, pack: pack, pixels: nativePixels) { render }
    check(alternative?.image === unusual, "derived variants never collide despite identical clip name and frame")
    let filtered = FrameImageCache()
    filtered.limit = entry.cost
    filtered.put(idleImages[0], geometry: geometry, output: (idleImages[0], 0), cost: entry.cost)
    filtered.put(idleImages[1], geometry: geometry, output: (idleImages[1], 0), cost: entry.cost)
    check(filtered.bytes == entry.cost && filtered.get(idleImages[0], geometry: geometry) == nil &&
          filtered.get(idleImages[1], geometry: geometry) != nil && filtered.metrics.evictions == 1,
          "filtered image budget is a strict LRU bound")
    let independentCache = FrameCache()
    let transient = CachePolicy(pinned: false, compress: false)
    let capacityForTransitions = FrameCache.limit / entry.cost
    for i in 0..<capacityForTransitions {
        _ = independentCache.frame(key: FrameKey(clip: "first-pass", index: i, variant: nil), policy: transient) { entry }
    }
    let next = FrameKey(clip: "next-loop", index: 0, variant: nil)
    _ = independentCache.frame(key: next, policy: transient) { entry }
    check(independentCache.bytes <= FrameCache.limit &&
          independentCache.frame(key: next, policy: transient) { nil } != nil,
          "new transient loop can evict previous transitions and become cached")
    print("PASS frame reuse, clip limits, and pressure")
}

func frameCanvasPixelChecks() {
    guard p.pack.hasPoses else { return }
    let replacement = DisplaySample(clip: p.pack.clip("idle"), index: 0, flipped: false)
    let window = PetChromePanel(size: NSSize(width: 144, height: 156))
    let view = Pet3DView(frame: .zero)
    view.companion = p
    window.contentView = view
    view.setFrameSample(replacement)
    func checkPixels(_ layer: CALayer, composite: Bool, mirrored: Bool = false) {
        let image = layer.contents as! CGImage
        let scale = window.backingScaleFactor
        let w = Int(view.bounds.width * scale), h = Int(view.bounds.height * scale)
        let frame = layer.frame
        let x = Int(frame.minX * scale), y = Int(frame.minY * scale)
        check(CGFloat(x) == frame.minX * scale && CGFloat(y) == frame.minY * scale &&
              frame.width * scale == CGFloat(image.width) && frame.height * scale == CGFloat(image.height)
              && layer.contentsScale == scale && layer.transform.m11 == (mirrored ? -1 : 1),
              "sprite uses integer device pixels")
        func surface() -> CGContext {
            CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: image.colorSpace!, bitmapInfo: image.bitmapInfo.rawValue)!
        }
        let reference = surface(), restored = surface()
        reference.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: reference, flipped: false)
        NSGraphicsContext.current?.imageInterpolation = .high
        if composite { view.paintFrame(view.bounds) }
        else { view.drawFramed(view.currentImage!, flipped: false, alpha: 1) }
        NSGraphicsContext.restoreGraphicsState()
        // Undo the layer's mirror before comparing every pixel, including the margins.
        let left = mirrored ? w - x - image.width : x
        restored.setBlendMode(.copy)
        restored.draw(image, in: CGRect(x: left, y: y, width: image.width, height: image.height))
        check(memcmp(reference.data!, restored.data!, w * h * 4) == 0,
              "bitmap matches full draw at \(w)×\(h), composite=\(composite), mirror=\(mirrored)")
    }
    for screen in NSScreen.screens {
        window.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY))
        for width in [144, 216, 180, 145, 144, 108, 144] {
            window.setContentSize(PetSizes.size(width))
            let children = view.subviews.compactMap { $0 as? FrameCanvas }
            check(children.count == 1, "single renderer after resize")
            guard let canvas = children.first else { continue }
            check(canvas.frame == view.bounds && canvas.hitTest(.zero) == nil &&
                  !canvas.isAccessibilityElement(), "parent owns interaction")
            canvas.updateLayer()
            let layers = canvas.layer?.sublayers ?? []
            check(layers.count == 2 && layers.last?.contents != nil, "upright character displayed")
            if width != 144 {
                let sprite = layers.last!
                check(layers.first?.contents != nil && sprite.bounds.width < view.bounds.width,
                      "separate shadow and compact sprite")
                checkPixels(sprite, composite: false)
                let firstImage = sprite.contents as! CGImage
                view.flipX = true
                canvas.updateLayer()
                let mirrored = sprite.contents as! CGImage
                check(mirrored === firstImage || (mirrored.dataProvider!.data! as Data) ==
                      (firstImage.dataProvider!.data! as Data), "mirror reuses identical pixels")
                checkPixels(sprite, composite: false, mirrored: true)
            }
            if width == 216 {
                var context = view.renderState.context
                context.grip = nil
                view.applyContext(context)
                view.setFrameSample(replacement)
                view.dragTiltDeg = 6
                view.squashX = 0.94
                view.squashY = 1.04
                let size = view.bounds.size
                let xf = SpriteXform(scaleX: 0.94, scaleY: 1.04, tiltDeg: 6, pivotX: 0.5,
                                     pivotY: Double(view.shadowYFrac), grip: nil, aspect: size.width / size.height)
                let revision = view.renderRevision
                view.apply(view.renderState)
                check(view.renderRevision == revision, "identical render snapshot does not redraw")
                for x in [0.2, 0.35, 0.5, 0.65, 0.8] {
                    for y in [0.25, 0.45, 0.65, 0.85] {
                        let nx = (floor(x * Double(replacement.clip.spec.maskWidth)) + 0.5) / Double(replacement.clip.spec.maskWidth)
                        let ny = (floor(y * Double(replacement.clip.spec.maskHeight)) + 0.5) / Double(replacement.clip.spec.maskHeight)
                        let point = CGPoint(x: nx * size.width, y: ny * size.height).applying(xf.matrix(in: size))
                        if view.bounds.contains(point) {
                            check(abs(view.visibleAlpha(at: point) - replacement.alpha(x: nx, y: ny)) < 0.01,
                                  "non-square sprite draw and hit matrix agree without grip")
                        }
                    }
                }
                let metrics = view.filterMetrics
                for _ in 0..<10 { canvas.updateLayer() }
                let after = view.filterMetrics
                check(after.misses - metrics.misses <= 1 && after.hits - metrics.hits >= 9,
                      "transformed canvas reuses sharpened frame instead of reprocessing")
                print("PASS repeated transformed frame filter: hits \(after.hits-metrics.hits), misses \(after.misses-metrics.misses)")
                let perch = p.pack.clip("perch")
                if perch.spec.loop {
                    view.dragTiltDeg = 0; view.squashX = 1; view.squashY = 1
                    view.setFrameSample(DisplaySample(clip: perch, index: 0, flipped: false))
                    let before = canvas.store.hits
                    canvas.updateLayer()
                    canvas.updateLayer()
                    check(canvas.store.hits > before, "pack-declared perch loop caches repeated frames")
                    checkPixels(layers.last!, composite: false)
                    print("PASS cached perch pixels match full AppKit draw")
                    view.setFrameSample(replacement)
                }

                view.dragTiltDeg = 0; view.squashX = 1; view.squashY = 1
                view.releasePose = ReleasePoseOffset([0.04,0,0.04,0,0.04,0,0.04,0])
                view.releaseStrength = 1
                view.flipX = true
                for x in [0.25, 0.5, 0.75] {
                    let y: CGFloat = 0.55
                    let point = CGPoint(x: x * size.width, y: y * size.height)
                    check(view.visibleAlpha(at: point) == view.sample!.alpha(x: x, y: y),
                          "mirrored image disables release inverse warp")
                }
                view.flipX = false
                view.setPreviousSample(DisplaySample(clip: replacement.clip, index: 12, flipped: false))
                view.crossfadeAlpha = 0.5
                for x in [0.25, 0.5, 0.75] {
                    let y: CGFloat = 0.55
                    let point = CGPoint(x: x * size.width, y: y * size.height)
                    let expected = (view.sample!.alpha(x: x, y: y) + view.previousSample!.alpha(x: x, y: y)) / 2
                    check(abs(view.visibleAlpha(at: point) - expected) < 1e-9, "blend and hit mask both skip warp")
                }
                view.releasePose = nil; view.releaseStrength = 0
                view.endBlend()
            }
            view.previousSample = DisplaySample(clip: replacement.clip, index: 12, flipped: false)
            view.prevImage = replacement.clip.images[12]
            view.crossfadeAlpha = 0.5
            canvas.updateLayer()
            check(layers.first?.contents == nil && layers.last?.contents != nil, "blend replaces both layers")
            checkPixels(layers.last!, composite: true)
            view.endBlend()
            view.currentImage = nil
            canvas.updateLayer()
            check(layers.allSatisfy { $0.contents == nil }, "no old image after clear")
            view.setFrameSample(replacement)
        }
    }
    print("PASS frame canvas scale, pack replacement and layer transitions")
}
try frameStoreCacheChecks()
frameCanvasPixelChecks()

func verifyCompanionOnly() {
    let front = PetRuntime.frontApp, scan = PetRuntime.activityWindows, windows = PetRuntime.windows
    let c = Companion3D()
    c.panel = PetChromePanel(size: c.panelSize, hasShadow: false)
    c.closePanel = PetChromePanel(size: NSSize(width:108,height:32))
    c.panel.alphaValue = 0
    c.panel.contentView = c.view
    c.view.companion = c
    c.pack = p.pack
    c.shielded = false
    c.move(to:display, fraction:0.5)
    c.panel.orderFrontRegardless()
    defer {
        c.timer?.invalidate()
        c.activityTimer?.invalidate()
        c.panel.orderOut(nil)
        NSWorkspace.shared.notificationCenter.removeObserver(c)
        PetRuntime.frontApp = front
        PetRuntime.activityWindows = scan
        PetRuntime.windows = windows
        prefs.removeObject(forKey: DesktopFlag.companionOnly.rawValue)
    }
    let box = CGRect(x: area.midX-210, y: area.midY-260, width: 420, height: 260)
    let anchor = CGPoint(x: box.midX, y: box.maxY)
    var apps = 0, lists = 0, ledges = 0
    PetRuntime.frontApp = { apps += 1; return nil }
    PetRuntime.activityWindows = { lists += 1; return [] as NSArray }
    PetRuntime.windows = { _ in ledges += 1; return [(140, box)] }
    check(!c.companionOnly && c.tryPerch(at: anchor), "default allows seating")
    c.applyForegroundRule(.quiet, name:"Test", identifier:"test")
    ledges = 0
    c.toggleCompanionOnly()
    check(c.seat == nil && c.trackedWindow == .zero && !c.ruleQuiet && c.foregroundRuleID == nil,
          "privacy releases seat and active rule")
    let reopened = Companion3D()
    reopened.loadPreferences(prefs)
    check(reopened.companionOnly && c.seekSill && c.avoidFullscreen, "privacy persists without changing original preferences")
    check(c.windowRects(only:140).isEmpty && !c.tryPerch(at:anchor) && c.nearbySill(in:area) == nil,
          "no manual, targeted, or autonomous window lookup")
    c.move(to:display, fraction:0.5)
    let head = CGPoint(x:c.panel.frame.midX, y:c.panel.frame.minY + c.panel.frame.height * 0.85)
    c.grab(head)
    c.drag(anchor)
    check(c.dragged && c.view.sillGuide == nil, "drag survives without ledge guide")
    c.release(clicks:1, at:anchor)
    check(c.held == nil && c.seat == nil, "drop without attaching")
    c.toggleHideShow()
    c.reminders = [LocalReminder(kind:.rest, fireAt:PetRuntime.now() - 1)]
    c.refreshActivity()
    check(!c.panel.isVisible && c.activeReminder != nil, "manual hide still holds reminder")
    c.toggleSnooze()
    check(c.panel.isVisible && c.activeReminder == nil && c.reminderInspectLine() == LocalReminder.Kind.rest.banner,
          "manual reveal delivers local reminder")
    for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                 NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification] {
        c.applicationsChanged(Notification(name:name))
    }
    check(apps == 0 && lists == 0 && ledges == 0 && c.panel.isVisible, "privacy makes zero desktop queries")
    c.toggleCompanionOnly()
    check(apps > 0 && lists > 0 && c.tryPerch(at:anchor) && ledges > 0, "resume foreground, routing and seating")
    c.restOnDisplay(display, now:PetRuntime.uptime())
    c.toggleCompanionOnly()
    check(c.refuge == nil && c.placement.beforeRefuge == nil && c.status.interactive, "leave game refuge immediately")
    c.toggleCompanionOnly()
    c.applyForegroundRule(.hide, name:"Test", identifier:"test")
    c.applyProtection(true, now:PetRuntime.uptime())
    c.toggleCompanionOnly()
    check(c.panel.isVisible && c.foregroundRule == .automatic, "release a rule hide without the game cooldown")
    print("PASS companion-only mode, zero desktop reads, dragging, reminder, sleep, restored seating and refuge exit")
}
verifyCompanionOnly()
