import AppKit

// Main-thread-owned request state; the WindowServer read alone runs off-thread.
final class WindowScanner {
    private struct Request {
        let epoch: UInt64
        let front: pid_t?
        let read: () -> CFArray?
        let frontNow: () -> pid_t?
        let retry: () -> Void
        let complete: (CFArray?) -> Void
    }

    private var epoch: UInt64 = 0
    private var busy = false
    private var latest: Request?
    private let queue = DispatchQueue(label: "local.dereqina.pet3d.window-scan", qos: .utility)

    // A cancelled private-mode request may still be physically reading, but it
    // cannot block reminders or deliver a result.
    var isScanning: Bool { latest != nil }

    func environmentChanged() { epoch &+= 1 }

    func reset() {
        environmentChanged()
        latest = nil
        // A WindowServer read cannot be interrupted. Keep its queue slot until
        // it returns; only a newly requested scan may run after reset.
    }

    func scan(front: pid_t?, read: @escaping () -> CFArray?, frontNow: @escaping () -> pid_t?,
              retry: @escaping () -> Void, complete: @escaping (CFArray?) -> Void) {
        let request = Request(epoch: epoch, front: front, read: read, frontNow: frontNow,
                              retry: retry, complete: complete)
        latest = request
        if !busy { start(request) }
    }

    private func start(_ started: Request) {
        busy = true
        // Do not retain UI callbacks on the background queue.
        let read = started.read, startedEpoch = started.epoch, startedFront = started.front
        queue.async { [weak self] in
            let list = read()
            DispatchQueue.main.async { [weak self] in
                self?.finish(list, startedEpoch: startedEpoch, startedFront: startedFront)
            }
        }
    }

    private func finish(_ list: CFArray?, startedEpoch: UInt64, startedFront: pid_t?) {
        busy = false
        guard let request = latest else { return } // reset: no foreground read or old callback
        latest = nil
        guard request.epoch == epoch else {
            // An environment event occurred without an accompanying scan
            // request (for example, sleep). Re-evaluate the current policy.
            request.retry()
            return
        }
        if startedEpoch != request.epoch || startedFront != request.front {
            // Coalesce outstanding requests to the newest environment. Never
            // route stale windows, and don't re-enter through an obsolete callback.
            latest = request
            start(request)
            return
        }
        guard request.front == request.frontNow() else { request.retry(); return }

        // Ordinary polling during the same scan uses its result rather than
        // starving routing; the newest completion handles the current policy.
        request.complete(list)
    }
}

// A narrow application identity seam allows classification in tests without
// requiring games to be running or using actual user application paths.
struct DesktopAppInfo {
    let bundleID: String
    let name: String
    let path: String
    let category: String
}

protocol DesktopAppResolving {
    associatedtype Owner: Equatable
    func resolve(_ pid: pid_t) -> Owner?
    func alive(_ owner: Owner, pid: pid_t) -> Bool
    func ready(_ owner: Owner) -> Bool
    func information(_ owner: Owner) -> DesktopAppInfo
    func path(_ owner: Owner) -> String
}

struct RunningDesktopApps: DesktopAppResolving {
    func resolve(_ pid: pid_t) -> NSRunningApplication? { NSRunningApplication(processIdentifier: pid) }
    func alive(_ owner: NSRunningApplication, pid: pid_t) -> Bool {
        !owner.isTerminated && owner.processIdentifier == pid
    }
    func ready(_ owner: NSRunningApplication) -> Bool { owner.isFinishedLaunching }
    func path(_ owner: NSRunningApplication) -> String {
        owner.bundleURL?.path ?? owner.executableURL?.path ?? ""
    }
    func information(_ owner: NSRunningApplication) -> DesktopAppInfo {
        let category = owner.bundleURL.flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String }
        return DesktopAppInfo(bundleID: owner.bundleIdentifier?.lowercased() ?? "",
                              name: owner.localizedName ?? "", path: path(owner), category: category ?? "")
    }
}

struct ClassifiedDesktop {
    let windows: [ActivityWindow]
    let frontGame: Bool
}

struct AppClassifier<Apps: DesktopAppResolving> {
    let apps: Apps
    let rules: GameRules
    private var gameCache = GameCache<Apps.Owner>()
    private struct PlayCoverEntry {
        let owner: Apps.Owner
        let result: Bool
    }
    private var playCover = [pid_t: PlayCoverEntry]()

    init(apps: Apps, rules: GameRules = .standard) {
        self.apps = apps
        self.rules = rules
    }

    mutating func clearOwners() {
        gameCache = GameCache()
        playCover.removeAll()
    }

    mutating func invalidate(_ pid: pid_t) {
        gameCache.invalidate(pid)
        playCover[pid] = nil
    }

    mutating func gamePID(_ pid: pid_t, window: CGWindowID?, extraGames: Set<String>) -> Bool {
        let apps = self.apps, rules = self.rules
        let info = gameCache.lookup(
            pid, window: window,
            resolve: { apps.resolve(pid) },
            alive: { apps.alive($0, pid: pid) },
            ready: { apps.ready($0) }
        ) { owner in
            let info = apps.information(owner)
            let auto = rules.isAutomaticGame(id: info.bundleID, name: info.name, path: info.path, category: info.category)
            return (info.bundleID, auto)
        }
        return info?.isGame(extraGames: GameRules.normalizeExtraGames(extraGames)) ?? false
    }

    mutating func playCoverPID(_ pid: pid_t) -> Bool {
        if let hit = playCover[pid], apps.alive(hit.owner, pid: pid), apps.ready(hit.owner) {
            return hit.result
        }
        guard let owner = apps.resolve(pid), apps.alive(owner, pid: pid) else {
            playCover[pid] = nil
            return false
        }
        let path = apps.path(owner)
        let result = rules.isPlayCoverApp(path: path)
        // Launching processes may not yet report their eventual bundle path.
        // Never cache a missing identity or a path that isn't ready.
        playCover[pid] = apps.ready(owner) && !path.isEmpty ? PlayCoverEntry(owner: owner, result: result) : nil
        return result
    }

    mutating func classify(_ windows: [ActivityWindow], front: pid_t?, quietPID: pid_t?,
                           extraGames: Set<String>, displays: [RoutingDisplay]) -> ClassifiedDesktop {
        var classified = [pid_t: Bool]()
        var covers = [pid_t: Bool]()
        func isGame(_ pid: pid_t, window: CGWindowID?) -> Bool {
            if pid == quietPID { return false }
            if let hit = classified[pid] { return hit }
            let result = gamePID(pid, window: window, extraGames: extraGames)
            classified[pid] = result
            return result
        }
        var result = [ActivityWindow]()
        for var w in windows {
            if isGame(w.pid, window: w.id) {
                w.game = true
            } else if w.pid != quietPID && displays.contains(where: { GameShield.coversFullScreen(w.quartzBounds, display: $0) }) {
                // Even an unresolved or launching PID only needs one PlayCover
                // lookup per scan; ready identities additionally survive polling.
                if let hit = covers[w.pid] { w.game = hit }
                else {
                    let game = playCoverPID(w.pid)
                    covers[w.pid] = game
                    w.game = game
                }
            }
            result.append(w)
        }
        let frontGame = front.map { isGame($0, window: nil) } ?? false
        let owners = Set(classified.keys)
        gameCache.retainOwners(owners)
        playCover = playCover.filter { owners.contains($0.key) }
        return ClassifiedDesktop(windows: result, frontGame: frontGame)
    }
}

struct ProtectionEvaluator {
    private var session = PlaySession()

    mutating func evaluate(_ classified: ClassifiedDesktop, foreground: RoutingForeground,
                           displays: [RoutingDisplay], preferred: Int?, now: Double,
                           avoidFullscreen: Bool) -> DesktopProtectionDecision {
        session.evaluate(foreground: RoutingForeground(actualPID: foreground.actualPID,
            quietPID: foreground.quietPID, isSystem: foreground.isSystem, classifiedGame: classified.frontGame),
            windows: classified.windows, displays: displays, preferred: preferred, now: now,
            avoidFullscreen: avoidFullscreen)
    }
}

enum ProtectionReasonText {
    static func format(_ decision: DesktopProtectionDecision, appName: (pid_t) -> String) -> String {
        guard decision.route != .normal else { return "" }
        return decision.causes.map {
            switch $0 {
            case .game(let pid): return "遊戲視窗（" + appName(pid) + "）"
            case .fullScreen(let pid): return "全螢幕視窗（" + appName(pid) + "）"
            case .gameStarting(let pid): return "遊戲啟動中（" + appName(pid) + "）"
            }
        }.sorted().joined(separator: "、")
    }
}

// The controller owns policy and presentation. DesktopMonitor orchestrates
// the scanner, classifier and protection evaluator without mixing their state.
final class DesktopMonitor {
    private let scanner = WindowScanner()
    private var classifier = AppClassifier(apps: RunningDesktopApps())
    private var evaluator = ProtectionEvaluator()
    // Freeze the text with the typed decision, rather than re-resolving live
    // app identities on every menu or recovery UI refresh.
    private var lastResult = (decision: DesktopProtectionDecision.normal, reason: "")

    var isScanning: Bool { scanner.isScanning }
    var lastDecision: DesktopProtectionDecision { lastResult.decision }
    var protectionReason: String { lastResult.reason }

    func environmentChanged() { scanner.environmentChanged() }
    func clearOwners() { classifier.clearOwners() }
    func invalidate(_ pid: pid_t) { classifier.invalidate(pid) }

    func reset() {
        scanner.reset()
        clearOwners()
        evaluator = ProtectionEvaluator()
        lastResult = (.normal, "")
    }

    func scan(front: pid_t?, retry: @escaping () -> Void, complete: @escaping (CFArray?) -> Void) {
        scanner.scan(front: front, read: PetRuntime.activityWindows,
                     frontNow: { PetRuntime.frontApp()?.processIdentifier }, retry: retry, complete: complete)
    }

    func destination(for list: CFArray, frontApp: NSRunningApplication?, ruleQuiet: Bool,
                     extraGames: Set<String>, displays: [RoutingDisplay], preferred: Int?,
                     now: Double, avoidFullscreen: Bool) -> DesktopProtectionDecision {
        let actualFront = frontApp?.processIdentifier
        let quietPID = ruleQuiet ? actualFront : nil
        // No foreground application is a focus gap. A real foreground owner
        // without a bundle ID is not automatically a known system application.
        let frontIsSystem = frontApp == nil ||
            classifier.rules.isSystemOwner(bundleID: frontApp?.bundleIdentifier)
        let ownPID = getpid()
        let windows = (list as NSArray).compactMap { row in
            (row as? NSDictionary).flatMap { WindowScan.activity($0, excluding: ownPID) }
        }
        let classified = classifier.classify(windows, front: quietPID == nil ? actualFront : nil,
            quietPID: quietPID, extraGames: extraGames, displays: displays)
        let foreground = RoutingForeground(actualPID: actualFront, quietPID: quietPID,
            isSystem: frontIsSystem, classifiedGame: classified.frontGame)
        let decision = evaluator.evaluate(classified, foreground: foreground, displays: displays,
            preferred: preferred, now: now, avoidFullscreen: avoidFullscreen)
        var names = [pid_t: String]()
        let reason = ProtectionReasonText.format(decision) { pid in
            if let name = names[pid] { return name }
            let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "App"
            names[pid] = name
            return name
        }
        lastResult = (decision, reason)
        return decision
    }
}
