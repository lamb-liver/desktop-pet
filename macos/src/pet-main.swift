import AppKit
import Foundation
import CoreGraphics
import QuartzCore
import ServiceManagement
import Darwin
import IOKit.ps

func isRunningOnBatteryPower() -> Bool {
    guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let rawType = IOPSGetProvidingPowerSourceType(snapshot)?.takeRetainedValue() else {
        return false
    }
    return (rawType as String) == kIOPSBatteryPowerValue
}

final class Companion3D: NSObject, NSApplicationDelegate {

    // Stored state stays on the controller. Behavior lives in Companion* extensions.
    let launchOptions: LaunchOptions
    var testing: Bool { launchOptions.selfTest }
    var startupPhase: StartupPhase = .idle
    var startupTicket: UUID?
    var startupJob: DispatchWorkItem?
    let systemEventMonitor = SystemEventMonitor()
    let foregroundEventMonitor = SystemEventMonitor()
    var launchPassThrough = false
    var manualPassThrough: Bool { lockClickThrough || launchPassThrough }

    var pack: PetPack! { didSet { refreshRenderContext() } }

    var panel: NSPanel!

    var closePanel: NSPanel!

    let view = Pet3DView(frame: .zero)

    var statusItem: NSStatusItem!

    var sizing = PetSizes()

    var widthPt = 144 { didSet { if oldValue != widthPt { refreshRenderContext() } } }

    var sizeSaveTimer:Timer?

    var pinned = true

    var settingsWindow: SettingsWindowController?

    var stayOnSill = false

    var originalScreenMissing = false

    var loginItemError = ""

    var loginKind: Product.LoginKind = .disabled

    var lastAnnounced = ""

    private var menuUpdateDepth = 0

    var mode: CompanionMode = .free

    var ruleQuiet = false

    var foregroundRule = AppRule.automatic

    var ruleName: String?

    var foregroundRuleID: String?

    private(set) var temporaryUntil: Date?

    var curiosity=Curiosity()

    var motionResponse=FollowThrough()
    var heldVariantClock=HeldVariantClock()

    var approaching: CGPoint? {
        get { stateMachine.travel.approaching }
        set { stateMachine.travel.approaching = newValue }
    }

    var perch = PerchObservation()

    var exploreEnabled = true

    var approachCursor = true

    var seekSill = true

    var reduceMotionPreference: Bool?

    private var appliedReduceMotion = false

    var passHotkey = HotkeyChord()

    var hideHotkey = HotkeyChord()

    var hotkeyNotice = ""

    var companionOnly = false

    var avoidFullscreen = DesktopFlag.avoidFullscreen.read(PetRuntime.defaults)

    var batterySaverEnabled = DesktopFlag.batterySaver.read(PetRuntime.defaults)

    var onBatteryPower = false

    var nextBatteryCheck: Double = 0

    let hotkeys = HotkeyRegistration()

    var reminders: [LocalReminder] = [] {
        didSet { if activeReminder != refreshingReminder { refreshingReminder = nil } }
    }
    var activeReminder: LocalReminder? { LocalReminder.next(reminders) }
    var nextReminderPresentation = 0.0
    var reminderWake: Date?
    var refreshingReminder: LocalReminder?

    var reminderBanner: (text: String, until: Double)?

    var freeRoamDesktop = DesktopFlag.freeRoamDesktop.read(PetRuntime.defaults)

    var patAt: Double?

    var social = SocialState(defaults: PetRuntime.defaults)

    var responsive = true

    var liftTime = 0.0
    var lastGrabUpdate = 0.0
    var heldBlendStart: Double?
    var heldBlendDuration = 0.12

    var gazeReference:CGPoint?

    var emotesEnabled = true

    var cursorNearby = false

    var showCloseButton = false

    var pressure: DispatchSourceMemoryPressure?

    var lifeEnabled = true

    var strokesEnabled = true

    var lockClickThrough = false

    var followAllSpaces = true

    var lowPowerMode = false

    var menuOpen = false {
        didSet {
            if menuOpen { cancelTap(); interaction.interrupt() }
            else {
                if sizeSaveTimer != nil { saveSizes() }
                previousTime = PetRuntime.uptime()
                if oldValue {
                    // AppKit's menu tracking may suspend the normal tick.
                    cursorSampler.reset(to: PetRuntime.cursor(), at: previousTime)
                    lastCursorSpeed = 0
                }
            }
        }
    }

    var singleTap: Timer?

    var pendingTap: PetTouch?
    var tapAnchor: CGPoint?
    var tapSeatID: CGWindowID?
    var tapDeadline = 0.0
    var tapActionID: String?
    var interruptTapOnRelease: String?
    var stretchGuardUntil = 0.0
    var grabbedDialogue = ""
    var pendingDialogue = ""

    var tapRepeat = TapRepeat()

    var grabSpeech = GrabSpeech()

    var candidate: ClickCandidate?

    var deferredSize: Int?

    var crossfadeElapsed: Double = 1.0

    var crossfadeDuration: Double = 0.13

    var phaseOffset = 0

    private var stateMachine = CompanionStateMachine()

    var state: PetState { stateMachine.activity.phase }
    var logicalClipID: ClipID { stateMachine.activity.logicalClip }
    var activeClipID: String { logicalClipID.rawValue }
    var playbackGeneration: UInt64 { stateMachine.activity.generation }
    var autonomousAction: Bool { stateMachine.activity.autonomous }

    func prepareActivityTransition(_ phase: PetState) {
        stateMachine.prepareTransition(to: phase)
    }

    func commitActivity(_ phase: PetState, clip: ClipID, autonomous: Bool = false) {
        stateMachine.enter(phase, clip: clip, autonomous: autonomous)
    }

    func rephaseActivity(_ phase: PetState) {
        stateMachine.rephase(phase)
    }

    var clipTime: Double = 0

    var frameIndex = 0

    var facingLeft = false

    var queuedAction: String?

    var screen: NSScreen?

    var position = CGPoint.zero

    var velocity = CGVector.zero

    var brain = CompanionBrain()
    var stateTimeLeft: Double {
        get { brain.idleTimeLeft }
        set { brain.idleTimeLeft = newValue }
    }
    var nextLifeAt: Double {
        get { brain.nextLifeAt }
        set { brain.nextLifeAt = newValue }
    }
    var nextVisitAt: Double {
        get { brain.nextVisitAt }
        set { brain.nextVisitAt = newValue }
    }

    var drop: DropPlan? {
        get { stateMachine.travel.drop }
        set { stateMachine.travel.drop = newValue }
    }
    var seatApproach: SeatApproach?

    var dragMotion = DragMotion()

    var held: CGPoint? {
        didSet { if held == nil { clearPreview() } }
    }

    var grabStart = CGPoint.zero

    var lastCursorSpeed = 0.0

    var lastPointer = CGPoint.zero

    var dragged = false { didSet { if dragged != oldValue { refreshRenderContext(); settingsWindow?.updateLevel() } } }

    var interaction = CompanionInteraction()

    var seat: (id: CGWindowID, fraction: CGFloat)? {
        didSet {
            if oldValue?.id != seat?.id { stayOnSill = false; settingsWindow?.updateLevel() }
            if seat == nil { view.insideShelf = false; seatApproach = nil }
            refreshRenderContext()
            if oldValue?.id != seat?.id && closePanel?.isVisible == true { positionCloseButton() }
        }
    }

    var trackedWindow = CGRect.zero {
        didSet {
            if oldValue != trackedWindow && closePanel?.isVisible == true { positionCloseButton() }
        }
    }

    private var perchTracking: PerchTracking {
        get { stateMachine.perchTracking }
        set { stateMachine.perchTracking = newValue }
    }
    var mouseWasDown: Bool {
        get { perchTracking.mouseWasDown }
        set { perchTracking.mouseWasDown = newValue }
    }
    var stableSince: Double {
        get { perchTracking.stableSince }
        set { perchTracking.stableSince = newValue }
    }
    var nextWindowCheck: Double {
        get { perchTracking.nextWindowCheck }
        set { perchTracking.nextWindowCheck = newValue }
    }
    var nextSeatProbe: Double {
        get { perchTracking.nextSeatProbe }
        set { perchTracking.nextSeatProbe = newValue }
    }
    var standAt: Double {
        get { perchTracking.standAt }
        set { perchTracking.standAt = newValue }
    }

    var visit: Visit? {
        get { stateMachine.travel.visit }
        set { stateMachine.travel.visit = newValue }
    }
    var hopProgress: HopProgress? {
        get { stateMachine.travel.hop }
        set { stateMachine.travel.hop = newValue }
    }
    var hop: SillHop? {
        get { hopProgress?.path }
        set { hopProgress = newValue.map { HopProgress(path: $0) } }
    }

    // All gait scalars have a single storage owner. Older placement/grab/test
    // callers use compatibility accessors until their own APIs migrate.
    var walkPlan: WalkPlan {
        get { stateMachine.travel.walk }
        set { stateMachine.travel.walk = newValue }
    }
    var walkGoal: CGFloat? {
        get { walkPlan.goal }
        set { walkPlan.goal = newValue }
    }
    var walkSpeed: Double {
        get { walkPlan.speed }
        set { walkPlan.speed = newValue }
    }

    var turnDelay = TurnDelay()

    var deferredWalk: CGFloat?

    var pendingWalkLeft = false

    var squash = LandingSquash()

    var sway = DragSway()

    var gazeGate = GazeHysteresis()

    var life = BehaviorScheduler()

    var inactivity = InactivityWatch()

    var glance = GlanceWatch()

    var cursorSampler = CursorSampler()

    var releaseBridge: String?
    var releaseBridgeClip: LoadedClip?

    var walkCycles: Int {
        get { walkPlan.cycles }
        set { walkPlan.cycles = newValue }
    }
    var walkElapsed: Double {
        get { walkPlan.elapsed }
        set { walkPlan.elapsed = newValue }
    }
    var walkSpan: CGFloat {
        get { walkPlan.span }
        set { walkPlan.span = newValue }
    }
    var walkHalfSeconds: Double {
        get { walkPlan.halfSeconds }
        set { walkPlan.halfSeconds = newValue }
    }
    var walkOrigin: CGFloat {
        get { walkPlan.origin }
        set { walkPlan.origin = newValue }
    }
    var gaitClipTime: Double {
        get { walkPlan.gaitClipTime }
        set { walkPlan.gaitClipTime = newValue }
    }

    var refuge: CGRect?

    var shielded: Bool?

    var clearSince: Double?

    var snoozeUntil: Date?

    let desktopMonitor = DesktopMonitor()

    var appRules = [String:AppRule]()

    var extraGames = Set<String>()

    var timer: Timer?

    var activityTimer: Timer?

    var previousTime: Double = 0

    var packCheck: UUID?
    var packMessage = ""
    var runtimePackID: String? // transient fallback or explicit command-line choice; do not overwrite saved selection
    var packDialogueWarning = ""
    var packJob: DispatchWorkItem?

    let packQueue = DispatchQueue(label: "local.dereqina.pet3d.pack", qos: .userInitiated)

    var invalidSeatSince: Double? {
        get { perchTracking.invalidSince }
        set { perchTracking.invalidSince = newValue }
    }

    private(set) var secondaryKey: String?

    private var recoveryPending = false

    var hoverPanel: NSPanel?

    var hoverBar: PetHoverBarView?

    var hintPanel: NSPanel?

    var hintView: PetHintView?

    var hintHideAt: Double = 0

    var talking = false

    var hoverEnergyHint = false

    lazy var dialogue: Dialogue = {
        let file = PetRuntime.resources?.appendingPathComponent("dialogue.inc")
        return Dialogue(source: file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")
    }()

    var hoverChromeEnabled = true

    var batteryPillEnabled = DesktopFlag.batteryPill.read(PetRuntime.defaults)

    var lastStatusIconKey = ""

    var lastBatteryPillAt: Double = 0

    let energy: EnergySession

    init(energy: EnergySession = EnergySession(), launchOptions: LaunchOptions = LaunchOptions(arguments: CommandLine.arguments)) {
        self.energy = energy
        self.launchOptions = launchOptions
        super.init()
    }

    var hoyolabTimer: Timer?

    var screensAsleep = false

    var introReplayPending = false
    var blockedIntroShown = false

    lazy var introSeen = PetRuntime.defaults.bool(forKey: "pet.seenIntroHint")

    static let appNotifications = [
        NSWorkspace.didLaunchApplicationNotification,
        NSWorkspace.didActivateApplicationNotification,
        NSWorkspace.didTerminateApplicationNotification
    ]

    var placement = DesktopPlacement()

    var desktopChangePending = false

    var revealAfterScan = false


    var quiet: Bool { mode == .quiet || ruleQuiet }

    var passSources: Product.PassSources {
        .init(preferenceManual: manualPassThrough, timed: temporaryUntil != nil, rule: ruleQuiet)
    }

    var passThrough: Bool { Product.effectivePass(passSources) }

    var exploring:Bool { canAutonomous && mode == .free }

    var reduceMotionEnabled: Bool {
        Polish.reduceMotionActive(userPreference: reduceMotionPreference ?? false,
                                  systemPreference: PetRuntime.systemReduceMotion())
    }

    @objc func toggleApproachCursor() {
        approachCursor.toggle()
        persistExploreFlags()
        if !approachCursor && approaching != nil {
            approaching = nil
            cancelPendingTurn()
            beginStopWalk(now: PetRuntime.uptime())
        }
    }

    @objc func toggleSeekSill() {
        seekSill.toggle()
        if !seekSill && visit != nil {
            visit = nil
            cancelPendingTurn()
            if hop != nil { dropToFloor(now: PetRuntime.uptime()) }
            else { beginStopWalk(now: PetRuntime.uptime()) }
        }
        persistExploreFlags()
    }

    func persistExploreFlags() {
        exploreEnabled = approachCursor || seekSill
        curiosity.reset()
        DesktopFlag.explore.save(exploreEnabled, to: PetRuntime.defaults)
        DesktopFlag.approachCursor.save(approachCursor, to: PetRuntime.defaults)
        DesktopFlag.seekSill.save(seekSill, to: PetRuntime.defaults)
        syncMenu()
    }

    @objc func toggleReduceMotion() {
        reduceMotionPreference = !(reduceMotionPreference ?? false)
        DesktopFlag.reduceMotion.save(reduceMotionPreference ?? false, to: PetRuntime.defaults)
        motionPreferenceChanged()
    }

    func observeMotionChanges(in center: NotificationCenter) {
        appliedReduceMotion = reduceMotionEnabled
        systemEventMonitor.observe(center, name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification) { [weak self] _ in self?.motionPreferenceChanged() }
    }

    @objc func motionPreferenceChanged() {
        settingsWindow?.updateMotionNotice()
        let reduced = reduceMotionEnabled
        guard appliedReduceMotion != reduced else { return }
        appliedReduceMotion = reduced
        let now = PetRuntime.uptime()
        if reduced {
            cancelPendingTurn()
            approaching = nil
            visit = nil
            sway = DragSway()
            view.dragTiltDeg = 0
            if hop != nil { dropToFloor(now: now) }
            else { beginStopWalk(now: now) }
        } else {
            // Do not immediately replay automatic activity that expired during the pause.
            nextLifeAt = max(nextLifeAt, now + 8)
            nextVisitAt = max(nextVisitAt, now + 3)
            if seat != nil { standAt = max(standAt, now + 6) }
        }
        syncMenu()
    }

    var globalHotkeysEnabled: Bool { (passHotkey.assigned && passHotkey.registered) || (hideHotkey.assigned && hideHotkey.registered) }

    private var batterySaverActive: Bool { batterySaverEnabled && onBatteryPower }

    var effectiveLowPower: Bool { lowPowerMode || batterySaverActive }

    @objc func toggleAvoidFullscreen() {
        avoidFullscreen.toggle()
        DesktopFlag.avoidFullscreen.save(avoidFullscreen, to: PetRuntime.defaults)
        refreshActivity()
    }

    @objc func toggleBatterySaver() {
        batterySaverEnabled.toggle()
        DesktopFlag.batterySaver.save(batterySaverEnabled, to: PetRuntime.defaults)
        onBatteryPower = isRunningOnBatteryPower()
        scheduleTickTimer()
        syncMenu()
    }

    // MARK: - Gentle Local-Only Reminders

    // Only the completed display scan can release a held reminder. Never consume

    // one while the previous foreground app is still being replaced.

    @objc func toggleFreeRoamDesktop() {
        freeRoamDesktop.toggle()
        DesktopFlag.freeRoamDesktop.save(freeRoamDesktop, to: PetRuntime.defaults)
        if !freeRoamDesktop, seat == nil, refuge == nil, let area = screen?.visibleFrame,
           position.y > floorOrigin(in: area) + 3 {
            dropToFloor(now: PetRuntime.uptime(), cause: .interrupted)
        }
        syncMenu()
    }

    @objc func kickFeet() {
        guard state == .perched,seat != nil,canRespond,pack.hasClip("swing") else {return}
        seatedReply(.leftShoe)
    }

    func seatedReply(_ zone:PetTouch) {
        let id=(zone == .leftShoe || zone == .rightShoe) ? "swing":"seatpat"
        guard pack.hasClip(id), activeClipID != id else { return }
        if id == "seatpat", activeClipID == "perch", pack.builtInPoses, !reduceMotionEnabled {
            let frames = CompanionTransitions.framesUntilPat(from: frameIndex)
            if frames > 0 {
                patAt = patAt ?? (clipTime + Double(frames) / 15)
                return
            }
        }
        enterState(.perched,clip:id,now:PetRuntime.uptime())
    }

    var canRespond: Bool { responsive && Polish.quietAllowsUserClick(quiet: quiet, interactive: status.interactive, passThrough: passThrough) }

    var lifeSources: Product.LifeSources {
        .init(preference: lifeEnabled, batteryPause: batterySaverActive,
              quietPause: mode == .quiet, systemLowPower: lowPowerMode, reducedMotion: reduceMotionEnabled,
              interactive: status.interactive, responses: responsive, pass: passSources)
    }

    var canAutonomous: Bool { Product.effectiveLife(lifeSources) }

    @objc func toggleResponses() {
        responsive.toggle()
        social.rest()
        DesktopFlag.responses.save(responsive, to: PetRuntime.defaults)
        syncMenu()
    }

    @objc func resetBond() {
        PetRuntime.defaults.removeObject(forKey:SocialState.key)
        social = SocialState(defaults: PetRuntime.defaults)
    }

    @objc func smile() { if pack.hasClip("nuzzle") { triggerAction("nuzzle") } }
    @objc func doze() { triggerAction("drowsy") }


    // Motion & State Machine

    // Drag & Gravity

    var inDescent: Bool { state.inDescent }

    // Window-Ledge Perch Tracking

    func playbackID(_ id: String) -> String {
        ClipID(id).playback(hasRightGait: pack.hasRightGait, facingLeft: facingLeft).rawValue
    }

    // Game & Fullscreen Avoidance

    var bodyScale: CGFloat {
        let cm = pack.bodyScale.heightCm
        return CGFloat(widthPt)/144 * (cm > 0 ? cm/140 : 1)
    }
    var soleXFrac: CGFloat {
        pack.bodyScale.heightCm > 0 ? CGFloat(pack.bodyScale.soleX)/CGFloat(pack.manifest.frameWidth) : 0.5
    }
    var anatomyWidth: CGFloat { pack.bodyScale.heightCm > 0 ? 144 * bodyScale : panelSize.width }
    var anatomyHeight: CGFloat { pack.bodyScale.heightCm > 0 ? 156 * bodyScale : panelSize.height }
    var headXFrac: CGFloat { pack.bodyScale.heightCm > 0 ? CGFloat(pack.bodyScale.crownX)/CGFloat(pack.manifest.frameWidth) : 0.5 }
    var headYFrac: CGFloat { pack.bodyScale.heightCm > 0 ? 1-CGFloat(pack.bodyScale.crownY)/CGFloat(pack.manifest.frameHeight) : 0.87 }
    var panelSize: NSSize { PetSizes.size(widthPt) }

    var sitPoint: CGPoint {
        CGPoint(
            x: position.x + panel.frame.width * CGFloat(pack.manifest.sitXFrac),
            y: position.y + panel.frame.height * CGFloat(pack.manifest.seatYFrac)
        )
    }

    // Optional session-only constraint. Never fall back to the main display.

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ note: Notification) {
        beginLaunching()
    }

    func configureSecondaryOnly(_ key: String) -> Bool {
        secondaryKey = key
        return PetRuntime.screens().dropFirst().contains(where: allowed)
    }

    func completeStartupRecovery() {
        if recoveryPending { handleRelaunchRecovery() }
    }

    func currentRecoveryState() -> Safety.RecoveryState {
        var state = Safety.RecoveryState()
        state.hidden = !status.interactive
        state.clickThrough = passThrough
        state.rulePass = ruleQuiet
        state.hoverOff = !hoverChromeEnabled
        state.menuBarHidden = statusItem?.isVisible == false
        // A manual hide also sets shielded. Ending it must run the usual routing scan.
        state.manuallyHidden = snoozeUntil != nil
        if let end = snoozeUntil {
            state.hideReason = end == .distantFuture ? "手動收起中" : "計時收起中"
        } else if foregroundRule == .hide { state.hideReason = "\(ruleName ?? "App") 規則要求隱藏" }
        else if shielded == true {
            let reason = foregroundRule == .rest ? "\(ruleName ?? "App") 的避開所在螢幕規則" : (desktopMonitor.protectionReason.isEmpty ? "遊戲或全螢幕自動避讓" : desktopMonitor.protectionReason + "自動避讓")
            state.hideReason = "\(reason)生效，結束後會自動恢復。可到設定 → 桌面查看規則"
        }
        else if refuge != nil {
            let reason = foregroundRule == .rest ? "\(ruleName ?? "App") 的避開所在螢幕規則" : (desktopMonitor.protectionReason.isEmpty ? "遊戲或全螢幕自動避讓" : desktopMonitor.protectionReason + "自動避讓")
            state.hideReason = "\(reason)生效，已移到安全螢幕休息。暫停互動直到避讓解除。可到設定 → 桌面查看規則"
        }
        var reasons = [String]()
        if manualPassThrough { reasons.append(launchPassThrough ? "本次啟動穿透" : "手動持續穿透") }
        if temporaryUntil != nil { reasons.append("暫時穿透尚未結束") }
        if ruleQuiet { reasons.append("\(ruleName ?? "此 App") 要求安靜穿透，請切換 App 或修改規則") }
        state.passReason = reasons.joined(separator: "、")
        return state
    }

    // Finder normally sends a reopen event to the running app without launching another process.

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        handleRelaunchRecovery()
        return false
    }

    @objc func handleRelaunchRecovery() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.handleRelaunchRecovery() }
            return
        }
        guard startupPhase != .terminating else { return }
        if let modal = NSApp.modalWindow {
            recoveryPending = false
            NSApp.activate(ignoringOtherApps: true)
            modal.makeKeyAndOrderFront(nil)
            return
        }
        guard startupPhase != .loading, panel != nil else {
            recoveryPending = true
            return
        }
        recoveryPending = false
        let state = currentRecoveryState()
        let summary = Safety.recoverySummary(state)
        showHint(summary, glyph: .info, seconds: 5)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "桌寵 · 恢復控制"
        alert.informativeText = summary
        let reveal = alert.addButton(withTitle: "顯示角色")
        let restore = alert.addButton(withTitle: "恢復互動")
        alert.addButton(withTitle: "查看生效規則")
        alert.addButton(withTitle: "結束")
        let close = alert.addButton(withTitle: "關閉")
        reveal.isEnabled = Safety.canRevealCharacter(state)
        restore.isEnabled = Safety.canRestoreInteraction(state)
        close.keyEquivalent = "\u{1b}"
        let response = alert.runModal()
        if response == .alertFirstButtonReturn { recoverShowCharacter() }
        else if response == .alertSecondButtonReturn { recoverInteraction() }
        else if response == .alertThirdButtonReturn { showActiveRules() }
        else if response.rawValue == NSApplication.ModalResponse.alertThirdButtonReturn.rawValue + 1 { quitApp() }
    }

    @objc func recoverShowCharacter() {
        let state = currentRecoveryState()
        if !Safety.canRevealCharacter(state) {
            showHint(state.hideReason.isEmpty ? "目前沒有可手動恢復的隱藏狀態" : state.hideReason, glyph: .info, seconds: 4)
            return
        }
        toggleSnooze()
    }

    @objc func recoverInteraction() {
        let state = currentRecoveryState()
        if !Safety.canRestoreInteraction(state) {
            showHint(state.passReason.isEmpty ? "目前沒有可手動解除的穿透" : state.passReason, glyph: .info, seconds: 4)
            return
        }
        if temporaryUntil != nil { endTemporaryPass() }
        else if manualPassThrough { toggleLockClickThrough() }
        syncMenu()
    }

    @objc func showActiveRules() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "生效規則"
        alert.informativeText = Safety.recoverySummary(currentRecoveryState())
        alert.addButton(withTitle: "前往桌面設定")
        alert.addButton(withTitle: "關閉")
        if alert.runModal() == .alertFirstButtonReturn {
            showSettings(tab: "桌面", ruleID: foregroundRuleID)
        }
    }

    var status: CompanionStatus {
        if let end = snoozeUntil { return .snoozed(end) }
        if refuge != nil { return .resting }
        if shielded == true { return foregroundRule == .hide ? .appHidden : .avoiding }
        if seat != nil { return .seated }
        return .active(ruleQuiet ? .quiet : mode)
    }

    var selectedWidth: Int { deferredSize ?? widthPt }

    var canAdjustWidth: Bool { status.interactive && screen != nil && refuge == nil }

    func actionName(_ id: String) -> String {
        switch id {
        case "greeting": return "打招呼"
        case "tuck": return "整理頭髮"
        case "stretch": return "伸懶腰"
        case "look": return "轉頭看看"
        case "tilt": return "慢慢歪頭"
        case "twirl": return "繞繞側髮"
        case "nuzzle": return "歪頭笑"
        case "boot","leftboot": return "看看靴子"
        case "drowsy": return "打瞌睡"
        default: return "互動"
        }
    }

    var activityName: String {
        guard status.interactive else { return status.title }
        if dragged { return "拖曳中" }
        switch state {
        case .rising: return "正在起身"
        case .hopping: return "跳上窗沿"
        case .falling: return "下落中"
        case .landing: return "落地緩衝"
        case .sitDown: return "正在坐下"
        case .perched where activeClipID=="swing": return "晃腿看風景"
        case .perched where activeClipID=="seatpat": return "坐著回應"
        case .perched where activeClipID=="seattilt": return "坐著歪頭"
        case .perched: return view.insideShelf ? "靠窗內側坐著" : "坐在窗沿"
        case .startWalk, .walk: return approaching != nil ? "靠近游標" : (visit != nil ? "去窗邊坐坐" : "散步中")
        case .stopWalk: return "正在收步"
        case .action: return actionName(activeClipID)
        case .idle where view.sample?.clip.spec.id == "gaze" || view.sample?.clip.spec.id == "breath": return "看著游標"
        case .idle where social.stage == 2: return "休息中"
        default: return status.title
        }
    }

    @objc func cancelQueuedAction() { queuedAction = nil; syncMenu() }


    func respond(_ glyph: String, _ color: NSColor) {
        guard emotesEnabled, !quiet, !passThrough, status.interactive else { return }
        view.emote = EmoteParticle(text:glyph, color:color, startXFrac:0.78, startYFrac:0.62, driftX:3)
    }

    // Temporary pass-through never writes the user's permanent setting.

    @objc func temporaryPass() { startTemporaryPass(until: PetRuntime.now().addingTimeInterval(600)) }
    var canStartTemporaryPass: Bool { !passThrough && status.interactive && held == nil }

    func startTemporaryPass(until end: Date) {
        guard canStartTemporaryPass, end > PetRuntime.now() else { return }
        cancelTap()
        tapRepeat.reset()
        interaction.interrupt()
        view.emote = nil
        temporaryUntil = end
        refreshPointerControls()
        announcePassThroughChange()
    }

    func clearTemporaryPassState() {
        temporaryUntil = nil
    }

    @objc func endTemporaryPass() {
        clearTemporaryPassState()
        refreshPointerControls()
        announcePassThroughChange()
    }

    func expirePass(at now: Date) {
        if let end = temporaryUntil, now >= end { endTemporaryPass() }
    }

    func currentStatusInput() -> Product.StatusInput {
        var input = Product.StatusInput()
        input.modeTitle = mode.title
        input.screenName = screen?.localizedName ?? "主螢幕"
        input.appName = ruleName ?? ""
        if let pending = queuedAction {
            let prefix: String
            if walking { prefix = "收步後" }
            else if state == .rising { prefix = "起身後" }
            else if inDescent { prefix = "落地後" }
            else { prefix = "接著" }
            input.queuedAction = prefix + actionName(pending)
        }
        if let end = snoozeUntil {
            input.hiddenManual = true
            if end != .distantFuture {
                input.hideMinutesLeft = max(1, Int(ceil(end.timeIntervalSince(PetRuntime.now()) / 60)))
            }
        }
        input.hiddenByApp = snoozeUntil == nil && foregroundRule == .hide
        input.hiddenByAvoidance = snoozeUntil == nil && (shielded == true || refuge != nil) && foregroundRule != .hide
        input.passManual = manualPassThrough
        if let end = temporaryUntil {
            input.passTimed = true
            input.passMinutesLeft = max(1, Int(ceil(end.timeIntervalSince(PetRuntime.now()) / 60)))
        }
        input.powerPaused = effectiveLowPower && lifeEnabled
        input.quiet = mode == .quiet
        input.companionOnly = companionOnly
        input.passRule = ruleQuiet
        input.originalScreenMissing = originalScreenMissing
        input.onMainAfterFallback = originalScreenMissing
        input.perched = seat != nil
        input.stayOnSill = stayOnSill
        return input
    }

    // Synchronous compound commands should publish their settled UI once,
    // even when nested state helpers ask for intermediate menu refreshes.
    func withBatchedMenuUpdates(_ changes: () -> Void) {
        menuUpdateDepth += 1
        defer {
            menuUpdateDepth -= 1
            if menuUpdateDepth == 0 { syncMenu() }
        }
        changes()
    }

    func syncMenu() {
        syncHoverBarState()
        guard startupPhase != .loading, startupPhase != .terminating, menuUpdateDepth == 0 else { return }
        settingsWindow?.updateLifeNotice()
        settingsWindow?.updatePlacement()
        let summary = Product.statusSummary(currentStatusInput())
        updateStatusIcon()
        if let button = statusItem?.button {
            if !button.title.isEmpty { button.title = "" }
            if button.imagePosition != .imageOnly { button.imagePosition = .imageOnly }
            let banner = reminderBanner.map { " · " + $0.text } ?? ""
            let waiting = activeReminder.flatMap { !canPresentReminder && $0.fireAt <= PetRuntime.now() ? " · 有到期提醒等待顯示" : nil } ?? ""
            let reason = !status.interactive ? " · " + Safety.recoverySummary(currentRecoveryState()) + " · 設定 → 桌面" : ""
            let info = summary + " · " + activityName + reason + banner + waiting
            if button.toolTip != info {
                button.toolTip = info
                button.setAccessibilityLabel("桌寵")
                button.setAccessibilityValue(summary)
                button.image?.accessibilityDescription = summary
                button.setAccessibilityHelp(info)
            }
        }
        announceOnce(summary)
        guard let closePanel else { return }
        let visible = !desktopChangePending && status.interactive && showCloseButton && !passThrough && panel.isVisible
        if visible != closePanel.isVisible {
            if visible { positionCloseButton(); closePanel.orderFrontRegardless() }
            else { closePanel.orderOut(nil) }
        }
    }

}
