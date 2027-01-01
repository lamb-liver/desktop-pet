extension Companion3D {
    // Dispatch only to the test view, never to the foreground application.
    func sendMouse(_ type: NSEvent.EventType, at screenPoint: CGPoint) {
        guard let event = NSEvent.mouseEvent(with: type, location: panel.convertPoint(fromScreen: screenPoint),
            modifierFlags: [], timestamp: PetRuntime.uptime(), windowNumber: panel.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1) else {
            check(false, "could not synthesize mouse event")
            return
        }
        switch type {
        case .leftMouseDown: view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        case .leftMouseUp: view.mouseUp(with: event)
        default: check(false, "unsupported test mouse event")
        }
    }
}

extension NSView {
    func descendants<T: NSView>(of type: T.Type) -> [T] {
        var result = [T]()
        if let view = self as? T { result.append(view) }
        for child in subviews { result += child.descendants(of: type) }
        return result
    }

    func button(titled title: String) -> NSButton? {
        descendants(of: NSButton.self).first { $0.title == title }
    }

    func requireButton(_ title: String) -> NSButton {
        guard let button = button(titled: title) else { fatalError("Missing button \(title)") }
        return button
    }

    func visibleTexts() -> [String] {
        descendants(of: NSTextField.self).filter { !$0.isHidden }.map(\.stringValue)
    }
}

extension NSTabView {
    func page(labeled label: String) -> NSView {
        guard let view = tabViewItems.first(where: { $0.label == label })?.view else {
            fatalError("Missing page \(label)")
        }
        return view
    }

    @discardableResult
    func selectTab(labeled label: String) -> NSView {
        guard let item = tabViewItems.first(where: { $0.label == label }) else {
            fatalError("Missing tab \(label)")
        }
        selectTabViewItem(item)
        return page(labeled: label)
    }
}

func withModalPoll<Result>(interval: TimeInterval = 0.05, timeout: TimeInterval = 8,
                           handler: @escaping (Timer) -> Void, run: () -> Result) -> Result {
    let deadline = Date(timeIntervalSinceNow: timeout)
    let timer = Timer(timeInterval: interval, repeats: true) { timer in
        check(Date() < deadline, "modal poll timed out")
        handler(timer)
    }
    RunLoop.main.add(timer, forMode: .modalPanel)
    defer { timer.invalidate() }
    return run()
}

func withIsolatedDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
    let domain = "local.dereqina.test." + UUID().uuidString
    guard let isolated = UserDefaults(suiteName: domain) else { fatalError("Missing test defaults") }
    let previous = PetRuntime.defaults
    PetRuntime.defaults = isolated
    defer {
        PetRuntime.defaults = previous
        isolated.removePersistentDomain(forName: domain)
    }
    try body(isolated)
}

// Use private pasteboards and AppKit destination dispatch without touching Finder or the real clipboard.
final class FixtureDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
    func slideDraggedImage(to screenPoint:NSPoint) {}
    override func namesOfPromisedFilesDropped(atDestination dropDestination:URL) -> [String]? { nil }
    func enumerateDraggingItems(options enumOpts:NSDraggingItemEnumerationOptions,
                                for view:NSView?, classes classArray:[AnyClass],
                                searchOptions:[NSPasteboard.ReadingOptionKey:Any],
                                using block:(NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    init(url:URL) {
        super.init()
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects([url as NSURL])
    }
    deinit { draggingPasteboard.releaseGlobally() }
}
