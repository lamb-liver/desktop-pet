// Inject geometry only. No display settings or foreground applications are changed.
func verifyPresentationRouting() {
    let main = CGRect(x:0, y:0, width:1920, height:1080)
    let neighbors = [
        CGRect(x:-1080, y:-477, width:1080, height:1920),
        CGRect(x:1920, y:210, width:1440, height:900),
        CGRect(x:300, y:-1440, width:2560, height:1440),
        CGRect(x:-300, y:1080, width:3840, height:2160)
    ]
    for other in neighbors {
        // Four-edge fullscreen detection permits two points of geometry slack.
        // A five-point ordinary margin is now a deliberate non-cover (below).
        for (layer, inset) in [(0,0), (0,2), (5,0)] {
            let displays = [main, other]
            var session = PlaySession()
            var protectionCauses = Set<GameShield.ProtectionCause>()
            var movie = ActivityWindow(pid:42, bounds:other.insetBy(dx:0,dy:CGFloat(inset)),
                                       opaque:true, game:false, id:91, layer:layer)
            let game = ActivityWindow(pid:43, bounds:main.insetBy(dx:80,dy:80), opaque:true, game:true, id:92)
            func route(_ front: pid_t?, _ windows: [ActivityWindow], avoid: Bool = true,
                       quiet: pid_t? = nil, fits: [Bool] = [true,true]) -> GameShield.Destination {
                let included = windows.filter {
                    session.includeWindow($0, front:front ?? quiet, frontIsSystem:false, displays:displays)
                }
                return session.destination(front:front, activeGame:front == game.pid, windows:included,
                    displays:displays, fits:fits, preferred:1, now:5, avoidFullscreen:avoid, quietPID:quiet, report:{ protectionCauses = $0 })
            }
            check(route(42,[movie]) == .rest(0) && protectionCauses == [.fullScreen(42)], "presentation on adjacent screen and exact cause")
            check(route(50,[movie]) == .rest(0), "working on another screen keeps presentation protected")
            check(route(50,[movie],fits:[false,true]) == .hidden, "no suitable refuge")
            check(route(43,[movie,game]) == .hidden && protectionCauses == [.fullScreen(42), .game(43)], "game and presentation block both; report both actual owners")
            check(route(nil,[movie]) == .rest(0), "presentation survives game exit and focus gap")
            check(route(nil,[movie,game],quiet:42) == .hidden, "quiet full screen remains occupied")
            check(route(nil,[movie],quiet:42) == .normal, "explicit quiet rule wins for its own display")
            check(route(42,[movie]) == .rest(0), "presentation tracked after quiet rule removal")
            check(route(43,[game,movie],avoid:false) == .rest(1), "game still protected without movie avoidance")
            check(route(42,[movie]) == .rest(0), "fullscreen avoidance restored")
            movie.onScreen = false
            check(route(50,[movie]) == .normal, "off-Space presentation releases screen")
            movie.onScreen = true
            check(route(50,[movie]) == .normal, "old presentation identity expired")
            check(route(42,[movie]) == .rest(0), "new presentation")
            let reuse = ActivityWindow(pid:88, bounds:other, opaque:true, game:false, id:movie.id, layer:layer)
            check(route(50,[reuse]) == .normal, "window number reused by other owner")
            check(route(42,[movie]) == .rest(0), "presentation restarts")
            let small = ActivityWindow(pid:42, bounds:other.insetBy(dx:80,dy:80), opaque:true,
                                       game:false, id:movie.id, layer:layer)
            check(route(50,[small]) == .normal && route(50,[movie]) == .normal, "exit fullscreen clears session")
        }
    }
    print("PASS 4 display layouts × 3 window geometries, focus, games, quiet rule, Space and window reuse")
}
verifyPresentationRouting()

// Synthetic owner resolution keeps the classifier proof independent of which
// applications the user has open. The two visible fullscreen windows share PID.
private final class MockDesktopApps: DesktopAppResolving {
    typealias Owner = Int
    var owner: Int? = 1
    var launched = false
    var bundlePath = ""
    var resolveCalls = 0
    var pathCalls = 0
    func resolve(_ pid: pid_t) -> Owner? { resolveCalls += 1; return owner }
    func alive(_ owner: Owner, pid: pid_t) -> Bool { self.owner == owner }
    func ready(_ owner: Owner) -> Bool { launched }
    func information(_ owner: Owner) -> DesktopAppInfo {
        DesktopAppInfo(bundleID: "fixture.desktop-app", name: "Fixture", path: bundlePath, category: "")
    }
    func path(_ owner: Owner) -> String { pathCalls += 1; return bundlePath }
}

func verifyCachedDesktopClassification() {
    let apps = MockDesktopApps()
    var classifier = AppClassifier(apps: apps)
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 2560)
    let display = RoutingDisplay(frame: QuartzRect(screen), fits: true)
    let windows = [
        ActivityWindow(pid: 17, bounds: screen, opaque: true, game: false, id: 101),
        ActivityWindow(pid: 17, bounds: screen, opaque: true, game: false, id: 102)
    ]
    func sample() -> [ActivityWindow] {
        classifier.classify(windows, front: 17, quietPID: nil, extraGames: [], displays: [display]).windows
    }
    apps.owner = nil
    check(sample().allSatisfy { !$0.game } && apps.resolveCalls == 2,
          "missing same-PID owner resolved once for ordinary and fullscreen classification")
    apps.owner = 1
    check(sample().allSatisfy { !$0.game } && apps.pathCalls == 1,
          "launching same-PID fullscreen owner path fetched only once")
    apps.launched = true
    apps.bundlePath = "/home/fixture/Library/Containers/io.playcover.PlayCover/Applications/Example.app"
    check(sample().allSatisfy { $0.game } && apps.pathCalls == 2,
          "new ready owner detects PlayCover without stale launch result")
    check(sample().allSatisfy { $0.game } && apps.pathCalls == 2,
          "ready owner path survives ordinary next scan")
    classifier.invalidate(17)
    check(sample().allSatisfy { $0.game } && apps.pathCalls == 3,
          "explicit owner invalidation rechecks path")
    classifier.clearOwners()
    check(sample().allSatisfy { $0.game } && apps.pathCalls == 4,
          "clearing owners rechecks classification")
    let small = ActivityWindow(pid: 17, bounds: screen.insetBy(dx: 100, dy: 100), opaque: true, game: false, id: 103)
    let forced = classifier.classify([small], front: 17, quietPID: nil,
        extraGames: ["FIXTURE.DESKTOP-APP"], displays: [display])
    let removed = classifier.classify([small], front: 17, quietPID: nil, extraGames: [], displays: [display])
    check(forced.frontGame && forced.windows[0].game && !removed.frontGame && !removed.windows[0].game,
          "normalized explicit game rules take effect independently of cached automatic classification")
    print("PASS cached fullscreen classifier deduplicates unresolved/launching owner, invalidates path and normalizes rules")
}
verifyCachedDesktopClassification()

func verifyFullscreenEdgesAndLaunchGrace() {
    let portrait = CGRect(x: 0, y: 0, width: 1440, height: 2560)
    let display = RoutingDisplay(frame: QuartzRect(portrait), fits: true)
    func belowTop(_ points: CGFloat) -> CGRect {
        CGRect(x: portrait.minX, y: portrait.minY + points, width: portrait.width, height: portrait.height - points)
    }
    check(GameShield.coversFullScreen(QuartzRect(portrait), display: display), "exact fullscreen cover")
    check(GameShield.coversFullScreen(QuartzRect(portrait.insetBy(dx: 2, dy: 2)), display: display),
          "two-point edge tolerance")
    check(!GameShield.coversFullScreen(QuartzRect(belowTop(5)), display: display),
          "five-point ordinary top margin is not fullscreen")
    check(!GameShield.coversFullScreen(QuartzRect(belowTop(24)), display: display),
          "1440×2560 maximized portrait window with menu-bar gap is not fullscreen")

    let notched = RoutingDisplay(frame: QuartzRect(portrait), fits: true, notchTopInset: 32, desktopTopInset: 40)
    let ambiguous = RoutingDisplay(frame: QuartzRect(portrait), fits: true, notchTopInset: 32, desktopTopInset: 32)
    check(GameShield.coversFullScreen(QuartzRect(belowTop(32)), display: notched) &&
          !GameShield.coversFullScreen(QuartzRect(belowTop(40)), display: notched) &&
          !GameShield.coversFullScreen(QuartzRect(belowTop(32)), display: ambiguous),
          "synthetic notch cover is accepted only when distinct from ordinary desktop margin")

    let screen = RoutingForeground(actualPID: 42, quietPID: nil, isSystem: false, classifiedGame: false)
    var session = PlaySession()
    let maximized = ActivityWindow(pid: 42, bounds: belowTop(24), opaque: true, game: false, id: 1)
    let ordinary = session.evaluate(foreground: screen, windows: [maximized], displays: [display], preferred: 0, now: 1)
    check(ordinary.route == .normal && ordinary.causes.isEmpty && ordinary.recheckAt == nil,
          "maximized portrait app remains interactive")
    let full = ActivityWindow(pid: 42, bounds: portrait, opaque: true, game: false, id: 1)
    let presentation = session.evaluate(foreground: screen, windows: [full], displays: [display], preferred: 0, now: 2)
    check(presentation.route == .hidden && presentation.causes == [.fullScreen(42)] && presentation.recheckAt == nil,
          "real fullscreen protection reports exact presentation owner")

    let launchingGame = RoutingForeground(actualPID: 91, quietPID: nil, isSystem: false, classifiedGame: true)
    var launchSession = PlaySession()
    let pending = launchSession.evaluate(foreground: launchingGame, windows: [], displays: [display], preferred: 0, now: 1)
    let expired = launchSession.evaluate(foreground: launchingGame, windows: [], displays: [display], preferred: 0, now: 3)
    check(pending.route == .hidden && pending.causes == [.gameStarting(91)] && pending.recheckAt == 3,
          "game launch grace schedules a monotonic recheck even without new window event")
    check(expired.route == .normal && expired.causes.isEmpty && expired.recheckAt == nil,
          "launch grace expires without phantom game protection")

    let quartz = QuartzRect(CGRect(x: -1080, y: -477, width: 1080, height: 1920))
    check(quartz.appKit(top: 1080).quartz(top: 1080) == quartz, "typed coordinate transforms round trip negative origin")
    let unknown: NSDictionary = [kCGWindowNumber: 123, kCGWindowLayer: 0, kCGWindowAlpha: 1,
                                  kCGWindowBounds: CGRect(x: 10, y: 20, width: 300, height: 200).dictionaryRepresentation]
    check(WindowScan.ledge(unknown, top: 1080, excluding: []) == nil &&
          WindowScan.ledge(unknown, top: 1080, excluding: [], assumeOnScreen: true)?.0 == 123,
          "unknown visibility only accepted in on-screen-only query")
    let explicitHidden = NSMutableDictionary(dictionary: unknown as! [AnyHashable: Any])
    explicitHidden[kCGWindowIsOnscreen] = false
    check(WindowScan.ledge(explicitHidden, top: 1080, excluding: [], assumeOnScreen: true) == nil,
          "explicit hidden window is never a ledge")
    print("PASS fullscreen four-edge geometry, distinct synthetic notch, typed causes, grace recheck and coordinate/visibility seam")
}
verifyFullscreenEdgesAndLaunchGrace()
