func check(_ ok:Bool,_ name:String, file: StaticString = #filePath, line: UInt = #line) {
    if !ok {print("FAIL",name,"at",file,line);cleanTestDefaults();exit(1)}
}
func shot(_ label:String) {
    let view=p.view, rect=view.bounds
    let b=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(rect.width*2),pixelsHigh:Int(rect.height*2),bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    b.size=rect.size
    NSGraphicsContext.saveGraphicsState()
    let context=NSGraphicsContext(bitmapImageRep:b)!
    NSGraphicsContext.current=context
    view.draw(rect)
    NSGraphicsContext.restoreGraphicsState()
    try! b.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:label+".png"))
}
func menu(_ title:String) -> Bool {
    p.contextMenu().items.contains { $0.title.contains(title) }
}

// A fixture may create real controllers, which also read PetRuntime.defaults.
func withIsolatedDefaults<T>(_ body: (UserDefaults, String) throws -> T) rethrows -> T {
    let domain = "local.dereqina.fixture." + UUID().uuidString
    let isolated = UserDefaults(suiteName: domain)!
    let previous = PetRuntime.defaults
    activeTestDomains.insert(domain)
    PetRuntime.defaults = isolated
    defer {
        PetRuntime.defaults = previous
        isolated.removePersistentDomain(forName: domain)
        activeTestDomains.remove(domain)
    }
    return try body(isolated, domain)
}

@discardableResult
func waitUntil(_ duration: Double, _ condition: () -> Bool = { false }) -> Bool {
    let deadline = Date(timeIntervalSinceNow: duration)
    while !condition() && Date() < deadline {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
    }
    return condition()
}

extension NSView {
    func descendants<T: NSView>(of type: T.Type) -> [T] {
        ((self as? T).map { [$0] } ?? []) + subviews.flatMap { $0.descendants(of: type) }
    }
}

// AppKit enters a nested run loop for modal panels and menu tracking. Always
// remove a fixture timer on returning, even if a throwing action fails.
func withModalPoll<T>(mode: RunLoop.Mode = .modalPanel, interval: TimeInterval = 0.05,
                      timeout: TimeInterval = 3, label: String,
                      poll: @escaping (Timer) -> Void, action: () throws -> T) rethrows -> T {
    let deadline = Date(timeIntervalSinceNow: timeout)
    let timer = Timer(timeInterval: interval, repeats: true) { timer in
        check(Date() < deadline, label + " timeout")
        poll(timer)
    }
    RunLoop.main.add(timer, forMode: mode)
    defer { timer.invalidate() }
    return try action()
}

func assertOpensContextMenu(_ source: String, _ action: () -> Void) {
    let holder = NSHashTable<NSMenu>.weakObjects()
    let observer = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification,
            object: nil, queue: nil) { note in
        guard let menu = note.object as? NSMenu, menu.item(withTitle: "設定…") != nil else { return }
        holder.add(menu)
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    var opened = false
    withModalPoll(mode: .eventTracking, interval: 0.04, label: "menu tracking: " + source, poll: { _ in
        guard let menu = holder.anyObject else { return }
        opened = p.menuOpen && menu.item(withTitle: "互動")?.submenu?.item(withTitle: "打招呼") != nil
        menu.cancelTrackingWithoutAnimation()
    }, action: action)
    check(opened && !p.menuOpen && p.held == nil, "native menu and release: " + source)
}

func withMockRuntime(buttons: (() -> Int)? = nil, reduceMotion: (() -> Bool)? = nil, _ body: () -> Void) {
    let previousButtons = PetRuntime.buttons
    let previousMotion = PetRuntime.systemReduceMotion
    defer {
        PetRuntime.buttons = previousButtons
        PetRuntime.systemReduceMotion = previousMotion
    }
    if let buttons { PetRuntime.buttons = buttons }
    if let reduceMotion { PetRuntime.systemReduceMotion = reduceMotion }
    body()
}


final class VirtualClock {
    var now: Double
    init(start: Double) { now = start }
    func advance(_ seconds: Double) { now += seconds }
}

func withVirtualClock(start: Double = PetRuntime.uptime(), _ body: (VirtualClock) throws -> Void) rethrows {
    let original = PetRuntime.uptime
    let clock = VirtualClock(start: start)
    PetRuntime.uptime = { clock.now }
    defer {
        PetRuntime.uptime = original
        p.previousTime = original()
    }
    try body(clock)
}

func settleDoubleClick(grace: TimeInterval = 0.04) {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: NSEvent.doubleClickInterval + grace))
}
