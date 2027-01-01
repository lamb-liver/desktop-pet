import Foundation
import CoreGraphics

// WindowServer uses a top-left (Quartz) coordinate system, while AppKit
// placement and ledges use a bottom-left one. Transform exactly at the seam.
struct QuartzRect: Equatable {
    let rect: CGRect
    init(_ rect: CGRect) { self.rect = rect }

    func appKit(top: CGFloat) -> AppKitRect {
        AppKitRect(CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height))
    }
}

struct AppKitRect: Equatable {
    let rect: CGRect
    init(_ rect: CGRect) { self.rect = rect }

    func quartz(top: CGFloat) -> QuartzRect {
        QuartzRect(CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height))
    }
}

struct ActivityWindow {
    let pid: pid_t
    let quartzBounds: QuartzRect
    let opaque: Bool
    var game: Bool
    var id: CGWindowID
    var onScreen: Bool
    var layer: Int

    // Retain CGRect access for existing diagnostic/display tests.
    var bounds: CGRect { quartzBounds.rect }

    init(pid: pid_t, bounds: CGRect, opaque: Bool, game: Bool, id: CGWindowID = 0,
         onScreen: Bool = true, layer: Int = 0) {
        self.pid = pid
        self.quartzBounds = QuartzRect(bounds)
        self.opaque = opaque
        self.game = game
        self.id = id
        self.onScreen = onScreen
        self.layer = layer
    }
}

struct RoutingDisplay {
    let frame: QuartzRect
    let fits: Bool
    let notchTopInset: CGFloat
    let desktopTopInset: CGFloat

    init(frame: QuartzRect, fits: Bool, notchTopInset: CGFloat = 0, desktopTopInset: CGFloat = 0) {
        self.frame = frame
        self.fits = fits
        self.notchTopInset = notchTopInset
        self.desktopTopInset = desktopTopInset
    }

    static func paired(_ frames: [CGRect], fits: [Bool]) -> [RoutingDisplay] {
        guard frames.count == fits.count else { return [] }
        return zip(frames, fits).map { RoutingDisplay(frame: QuartzRect($0), fits: $1) }
    }
}

struct RoutingForeground {
    let actualPID: pid_t?
    let quietPID: pid_t?
    let isSystem: Bool
    let classifiedGame: Bool

    // The real PID admits a quiet app's fullscreen window as occupancy; only
    // its ability to trigger protection is suppressed.
    var routingPID: pid_t? { quietPID == nil ? actualPID : nil }
}

enum WindowScan {
    // A missing on-screen flag is acceptable only for an on-screen-only
    // server query. A single-window query can also return hidden/other-Space
    // windows, so unknown visibility cannot safely establish a ledge.
    static func ledge(_ w: NSDictionary, top: CGFloat, excluding own: [CGWindowID],
                      assumeOnScreen: Bool = false) -> (CGWindowID, CGRect)? {
        let visible = (w[kCGWindowIsOnscreen] as? NSNumber)?.boolValue ?? assumeOnScreen
        guard visible,
              (w[kCGWindowLayer] as? NSNumber)?.intValue == 0,
              let id = (w[kCGWindowNumber] as? NSNumber)?.uint32Value, !own.contains(id),
              ((w[kCGWindowAlpha] as? NSNumber)?.doubleValue ?? 1) > 0.05,
              let bounds = w[kCGWindowBounds] as? NSDictionary,
              let box = CGRect(dictionaryRepresentation: bounds),
              box.width >= 90, box.height >= 48 else { return nil }
        return (id, QuartzRect(box).appKit(top: top).rect)
    }

    static func activity(_ w: NSDictionary, excluding ownPID: pid_t) -> ActivityWindow? {
        guard let pid = (w[kCGWindowOwnerPID] as? NSNumber)?.int32Value, pid != ownPID,
              let layer = (w[kCGWindowLayer] as? NSNumber)?.intValue, layer >= 0,
              let bounds = w[kCGWindowBounds] as? NSDictionary,
              let box = CGRect(dictionaryRepresentation: bounds),
              box.width >= 12, box.height >= 12,
              let id = (w[kCGWindowNumber] as? NSNumber)?.uint32Value else { return nil }
        let alpha = (w[kCGWindowAlpha] as? NSNumber)?.doubleValue ?? 1
        guard alpha > 0.02 else { return nil }
        // The routing model accepts arbitrary snapshots, not just the live
        // on-screen query. An unknown flag is not evidence of a visible cover.
        return ActivityWindow(
            pid: pid, bounds: box, opaque: layer == 0 && alpha >= 0.99,
            game: false, id: id,
            onScreen: (w[kCGWindowIsOnscreen] as? NSNumber)?.boolValue ?? false,
            layer: layer
        )
    }
}

struct GameIdentityClassification {
    let bundleID: String
    let automatic: Bool

    func isGame(extraGames: Set<String>) -> Bool {
        automatic || extraGames.contains(bundleID)
    }
}

struct GameCache<Identity: Equatable> {
    private struct Entry {
        let owner: Identity
        var window: CGWindowID?
        let ready: Bool
        let classification: GameIdentityClassification
    }
    private var entries = [pid_t: Entry]()
    mutating func invalidate(_ pid: pid_t) { entries[pid] = nil }

    mutating func retainOwners(_ owners: Set<pid_t>) {
        entries = entries.filter { owners.contains($0.key) }
    }

    // Cache only owner identity and automatic classification. Explicit rules
    // belong to the caller, so changing them never needs a cache invalidation.
    mutating func lookup(
        _ pid: pid_t, window: CGWindowID?,
        resolve: () -> Identity?, alive: (Identity) -> Bool, ready: (Identity) -> Bool,
        classify: (Identity) -> (String, Bool)
    ) -> GameIdentityClassification? {
        if let hit = entries[pid], window != nil, hit.window == window,
           alive(hit.owner), hit.ready || !ready(hit.owner) {
            return hit.classification
        }
        guard let owner = resolve(), alive(owner) else { invalidate(pid); return nil }
        let launched = ready(owner)
        if var hit = entries[pid], hit.ready == launched, hit.owner == owner {
            hit.window = window
            entries[pid] = hit
            return hit.classification
        }
        let (id, automatic) = classify(owner)
        let classification = GameIdentityClassification(bundleID: id.lowercased(), automatic: automatic)
        entries[pid] = Entry(owner: owner, window: window, ready: launched, classification: classification)
        return classification
    }
}

struct GameRules {
    let knownIDs: Set<String>
    let knownNames: Set<String>
    let gamePaths: [String]
    let playCoverPath: String
    let systemOwners: Set<String>

    static let standard = GameRules(
        knownIDs: [
            "com.riotgames.leagueoflegends", "com.riotgames.league.teamfighttactics",
            "com.riotgames.leagueoflegends.gameclient", "com.hoyoverse.nap", "com.mihoyo.nap"
        ],
        knownNames: [
            "league of legends", "tftclient-mac-shipping",
            "zenless zone zero", "zenlesszonezero", "絕區零", "绝区零"
        ],
        gamePaths: ["/steamapps/common/"],
        playCoverPath: "/library/containers/io.playcover.playcover/applications/",
        systemOwners: [
            "com.apple.finder", "com.apple.dock", "com.apple.controlcenter",
            "com.apple.systemuiserver", "com.apple.notificationcenterui",
            "com.apple.loginwindow", "com.apple.screencaptureui",
            "com.apple.spotlight", "com.apple.windowmanager"
        ]
    )

    func isAutomaticGame(id: String, name: String, path: String, category: String) -> Bool {
        let lowerCategory = category.lowercased(), lowerPath = path.lowercased()
        return lowerCategory.hasPrefix("public.app-category.games")
            || lowerCategory.hasSuffix("-games")
            || gamePaths.contains(where: { lowerPath.contains($0.lowercased()) })
            || knownIDs.contains(id.lowercased())
            || knownNames.contains(name.lowercased())
    }

    func isPlayCoverApp(path: String) -> Bool {
        !playCoverPath.isEmpty && path.lowercased().contains(playCoverPath.lowercased())
    }

    func isSystemOwner(bundleID: String?) -> Bool {
        bundleID.map { systemOwners.contains($0.lowercased()) } ?? false
    }

    static func normalizeExtraGames(_ ids: Set<String>) -> Set<String> {
        Set(ids.map { $0.lowercased() })
    }
}

struct DesktopProtectionDecision {
    let route: GameShield.Destination
    let causes: Set<GameShield.ProtectionCause>
    // Monotonic uptime; non-nil only during a game launch grace period that
    // can change routing even without a new WindowServer event.
    var recheckAt: Double? = nil

    static let normal = DesktopProtectionDecision(route: .normal, causes: [])
}

struct GameShield {
    static func isGame(id: String, name: String, path: String, category: String, extra: Set<String>) -> Bool {
        GameRules.normalizeExtraGames(extra).contains(id.lowercased())
            || GameRules.standard.isAutomaticGame(id: id, name: name, path: path, category: category)
    }

    static func isPlayCoverApp(path: String) -> Bool { GameRules.standard.isPlayCoverApp(path: path) }

    // Coverage ratios misclassify tall maximized windows (e.g. 24pt menu bar
    // on a 2560pt portrait screen). Demand all screen edges instead.
    static let fullscreenEdgeSlack: CGFloat = 2

    static func coversFullScreen(_ window: QuartzRect, display: RoutingDisplay) -> Bool {
        let w = window.rect, f = display.frame.rect, slack = fullscreenEdgeSlack
        guard !f.isEmpty, !f.isNull, !w.isEmpty, !w.isNull,
              w.minX <= f.minX + slack, w.maxX >= f.maxX - slack,
              w.maxY >= f.maxY - slack else { return false }
        let topGap = w.minY - f.minY
        if topGap <= slack { return true }

        // A measured notch may be excluded from an actual fullscreen surface.
        // Only expand the upper edge to the notch's lower boundary when it is
        // geometrically distinct from the ordinary visible desktop. If the
        // two margins overlap, the window alone cannot establish fullscreen.
        let notch = display.notchTopInset, desktop = display.desktopTopInset
        return notch > slack && notch < f.height
            && abs(notch - desktop) > 2 * slack
            && abs(topGap - notch) <= slack
    }

    static func exposed(_ rect: CGRect, behind covers: [CGRect]) -> Bool {
        var parts = [rect]
        for cover in covers {
            parts = parts.flatMap { part -> [CGRect] in
                let cut = part.intersection(cover)
                if cut.isNull || cut.isEmpty { return [part] }
                let strips = [
                    CGRect(x: part.minX, y: part.minY, width: part.width, height: cut.minY - part.minY),
                    CGRect(x: part.minX, y: cut.maxY, width: part.width, height: part.maxY - cut.maxY),
                    CGRect(x: part.minX, y: cut.minY, width: cut.minX - part.minX, height: cut.height),
                    CGRect(x: cut.maxX, y: cut.minY, width: part.maxX - cut.maxX, height: cut.height)
                ]
                return strips.filter { !$0.isEmpty }
            }
            if parts.isEmpty { return false }
        }
        return !parts.isEmpty
    }

    enum Destination: Equatable { case normal, hidden, rest(Int) }
    enum ProtectionCause: Hashable { case game(pid_t), fullScreen(pid_t), gameStarting(pid_t) }

    static func route(
        front: pid_t?, activeGame: Bool, windows: [ActivityWindow],
        displays: [RoutingDisplay], preferred: Int?, playing: Set<pid_t> = [],
        avoidFullscreen: Bool = true, presentations: [CGWindowID: pid_t] = [:]
    ) -> DesktopProtectionDecision {
        guard !displays.isEmpty else { return DesktopProtectionDecision(route: .hidden, causes: []) }
        var covers = [CGRect](), blocked = Set<Int>(), occupied = Set<Int>()
        var locatedFront = false
        var causes = Set<ProtectionCause>()
        for w in windows where w.onScreen {
            let presenting = avoidFullscreen && (w.pid == front || presentations[w.id] == w.pid)
            for (i, display) in displays.enumerated() {
                let intersection = w.bounds.intersection(display.frame.rect)
                guard !intersection.isNull && !intersection.isEmpty else { continue }
                let foregroundGame = activeGame && w.pid == front && w.game
                if foregroundGame { locatedFront = true }
                // An occupied display is not a safe refuge for another game's
                // avoidance, even if its own foreground rule permits interaction.
                let fullCover = coversFullScreen(w.quartzBounds, display: display)
                if foregroundGame || (w.game && playing.contains(w.pid)) || (((avoidFullscreen && fullCover) || w.game) && exposed(intersection, behind: covers)) {
                    if w.game || presenting {
                        blocked.insert(i)
                        causes.insert(w.game ? .game(w.pid) : .fullScreen(w.pid))
                    }
                    if fullCover { occupied.insert(i) }
                }
            }
            if w.opaque { covers.append(w.bounds) }
        }
        if activeGame && !locatedFront {
            if let front { causes.insert(.gameStarting(front)) }
            return DesktopProtectionDecision(route: .hidden, causes: causes)
        }
        if blocked.isEmpty { return .normal }
        let safe = displays.indices.filter { displays[$0].fits && !blocked.contains($0) && !occupied.contains($0) }
        let route: Destination
        if let preferred, safe.contains(preferred) { route = .rest(preferred) }
        else { route = safe.first.map(Destination.rest) ?? .hidden }
        return DesktopProtectionDecision(route: route, causes: causes)
    }

    // Legacy fixture entry point. Runtime routing uses paired displays and
    // consumes the returned causes instead of a side-channel callback.
    static func destination(
        front: pid_t?, activeGame: Bool, windows: [ActivityWindow],
        displays: [CGRect], fits: [Bool], preferred: Int?, playing: Set<pid_t> = [],
        avoidFullscreen: Bool = true, presentations: [CGWindowID: pid_t] = [:],
        report: ((Set<ProtectionCause>) -> Void)? = nil
    ) -> Destination {
        let decision = route(front: front, activeGame: activeGame, windows: windows,
            displays: RoutingDisplay.paired(displays, fits: fits), preferred: preferred,
            playing: playing, avoidFullscreen: avoidFullscreen, presentations: presentations)
        report?(decision.causes)
        return decision.route
    }
}

struct PlaySession {
    private var gameOwners = [CGWindowID: pid_t]()
    private var presentations = [CGWindowID: pid_t]()
    private var startingPID: pid_t?
    private var launchDeadline = 0.0

    private func includes(_ w: ActivityWindow, foreground: RoutingForeground, displays: [RoutingDisplay]) -> Bool {
        if w.layer == 0 || w.game { return true }
        guard presentations[w.id] == w.pid || (!foreground.isSystem && w.pid == foreground.actualPID) else { return false }
        return displays.contains { GameShield.coversFullScreen(w.quartzBounds, display: $0) }
    }

    // Keep the observation and routing in a single call: the filtered windows
    // and next session state must describe the same snapshot.
    mutating func evaluate(foreground: RoutingForeground, windows: [ActivityWindow],
                           displays: [RoutingDisplay], preferred: Int?, now: Double,
                           avoidFullscreen: Bool = true) -> DesktopProtectionDecision {
        let front = foreground.routingPID
        let visible = windows.filter { $0.onScreen && includes($0, foreground: foreground, displays: displays) }
        let activeGame = front.map { pid in
            foreground.classifiedGame || visible.contains { $0.pid == pid && $0.game }
        } ?? false
        let activePID = activeGame ? front : nil
        if startingPID != activePID {
            startingPID = activePID
            launchDeadline = now + 2
        }
        var nextOwners = [CGWindowID: pid_t]()
        var nextPresentations = [CGWindowID: pid_t]()
        var playing = Set<pid_t>()
        for w in visible {
            let full = displays.contains { GameShield.coversFullScreen(w.quartzBounds, display: $0) }
            // A video or slide deck can keep presenting on a second screen
            // while the user works elsewhere. Track the window, not its entire app.
            if avoidFullscreen && !w.game && w.pid != foreground.quietPID &&
                (w.pid == front || presentations[w.id] == w.pid) && full {
                nextPresentations[w.id] = w.pid
            }
            if w.game && (w.pid == front || gameOwners[w.id] == w.pid || full) {
                playing.insert(w.pid)
                nextOwners[w.id] = w.pid
            }
        }
        gameOwners = nextOwners
        presentations = nextPresentations

        let effectiveActive = activeGame && (now < launchDeadline || visible.contains { $0.pid == front && $0.game })
        var verdict = GameShield.route(front: front, activeGame: effectiveActive, windows: visible,
            displays: displays, preferred: preferred, playing: playing,
            avoidFullscreen: avoidFullscreen, presentations: presentations)
        if let front, verdict.causes.contains(.gameStarting(front)), launchDeadline > now {
            verdict.recheckAt = launchDeadline
        }
        return verdict
    }

    // Existing geometry fixtures may still use the old include/destination
    // calls. Both delegate to the same observation rules; production doesn't.
    func includeWindow(_ w: ActivityWindow, front: pid_t?, frontIsSystem: Bool, displays: [CGRect]) -> Bool {
        includes(w, foreground: RoutingForeground(actualPID: front, quietPID: nil, isSystem: frontIsSystem, classifiedGame: false),
                 displays: displays.map { RoutingDisplay(frame: QuartzRect($0), fits: true) })
    }

    mutating func destination(
        front: pid_t?, activeGame: Bool, windows: [ActivityWindow],
        displays: [CGRect], fits: [Bool], preferred: Int?, now: Double,
        avoidFullscreen: Bool = true, quietPID: pid_t? = nil,
        report: ((Set<GameShield.ProtectionCause>) -> Void)? = nil
    ) -> GameShield.Destination {
        let verdict = evaluate(foreground: RoutingForeground(actualPID: front ?? quietPID,
            quietPID: quietPID, isSystem: false, classifiedGame: activeGame), windows: windows,
            displays: RoutingDisplay.paired(displays, fits: fits), preferred: preferred,
            now: now, avoidFullscreen: avoidFullscreen)
        report?(verdict.causes)
        return verdict.route
    }
}
