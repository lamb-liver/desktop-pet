import AppKit

struct HoverBarState: Equatable {
    var passThrough = false
    var enabled = false
    var passHotkey = HotkeyChord()
    var hideHotkey = HotkeyChord()
}

private extension HoverAction {
    func glyph(passing: Bool) -> PetGlyph {
        switch self {
        case .menu: return .menu
        case .passThrough: return passing ? .passOff : .passThrough
        case .hide: return .hide
        }
    }
}

private final class ToolbarButton: NSAccessibilityElement {
    weak var bar: PetHoverBarView?
    let action: HoverAction

    init(bar: PetHoverBarView, action: HoverAction) {
        self.bar = bar
        self.action = action
        super.init()
        setAccessibilityParent(bar)
        setAccessibilityRole(.button)
        setAccessibilityFrameInParentSpace(bar.cellRect(action))
    }

    override func accessibilityLabel() -> String? {
        action.title(passing: bar?.state.passThrough ?? false)
    }

    override func isAccessibilityEnabled() -> Bool { bar?.canActivate == true }
    override func accessibilityPerformPress() -> Bool {
        bar?.activate(action) ?? false
    }
}

final class PetHoverBarView: NSView, NSViewToolTipOwner {
    var state = HoverBarState() { didSet { if oldValue != state { needsDisplay = true } } }
    var onAction: ((HoverAction, NSView) -> Void)?
    static let buttonWidth = CGFloat(Product.hoverButtonWidth)
    var hoverIndex = -1 { didSet { if oldValue != hoverIndex { needsDisplay = true } } }
    static let barSize = NSSize(width: Product.hoverBarWidth, height: Product.hoverBarHeight)
    private var machine = Product.HoverMachine()
    var isPressingButton: Bool { machine.pressed >= 0 }
    var tracking: Bool { Product.hoverVisible(machine) }

    func updateHover(_ sample: Product.HoverSample) -> Bool {
        Product.updateHover(&machine, sample)
    }

    func resetHover() {
        machine = Product.HoverMachine()
        hoverIndex = -1
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func cellRect(_ action: HoverAction) -> NSRect {
        NSRect(x: 4 + CGFloat(action.rawValue) * Self.buttonWidth, y: 0,
               width: Self.buttonWidth, height: bounds.height)
    }
    private func index(at point: NSPoint) -> Int {
        guard canActivate, bounds.contains(point) else { return -1 }
        return HoverAction.allCases.first { cellRect($0).contains(point) }?.rawValue ?? -1
    }

    @discardableResult
    func activate(_ action: HoverAction) -> Bool {
        guard canActivate, let onAction else { return false }
        onAction(action, self)
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil))
    }
    override func mouseMoved(with event: NSEvent) { hoverIndex = index(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hoverIndex = -1 }
    override func mouseDown(with event: NSEvent) {
        hoverIndex = index(at: convert(event.locationInWindow, from: nil))
        Product.hoverPress(&machine, index: hoverIndex)
    }
    override func mouseDragged(with event: NSEvent) {
        hoverIndex = index(at: convert(event.locationInWindow, from: nil))
    }
    override func mouseUp(with event: NSEvent) {
        let i = index(at: convert(event.locationInWindow, from: nil))
        let activated = Product.hoverRelease(&machine, index: i, inside: i >= 0)
        guard let action = HoverAction(rawValue: activated) else { return }
        activate(action)
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .toolbar }
    override func accessibilityLabel() -> String? { "桌寵工具列" }
    var canActivate: Bool {
        window?.isVisible == true && window?.ignoresMouseEvents == false && state.enabled
    }
    private lazy var buttons = HoverAction.allCases.map { ToolbarButton(bar: self, action: $0) }
    override func accessibilityChildren() -> [Any]? { canActivate ? buttons : [] }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let opaque = highContrast || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        ChromeCapsule.draw(in: bounds, radius: 9, fill: NSColor(srgbRed:0.20, green:0.20, blue:0.24, alpha:opaque ? 1 : 0.91),
                           stroke: NSColor.white.withAlphaComponent(highContrast ? 1 : 0.32))
        for action in HoverAction.allCases {
            let i = action.rawValue
            let cell = cellRect(action).insetBy(dx: 0, dy: 3)
            if hoverIndex == i {
                NSColor.white.withAlphaComponent(0.18).setFill()
                let highlight = NSBezierPath(roundedRect: cell.insetBy(dx: 1, dy: 0), xRadius: 6, yRadius: 6)
                highlight.fill()
                if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
                    NSColor.white.setStroke()
                    highlight.stroke()
                }
            }
            let icon = cell.insetBy(dx: 8, dy: 3)
            ctx.saveGState()
            PetIcons.drawGlyph(action.glyph(passing: state.passThrough), in: NSRect(x: icon.midX - 8.5, y: icon.midY - 8.5, width: 17, height: 17),
                               color: hoverIndex == i ? .white : NSColor(calibratedWhite: 0.94, alpha: 1))
            ctx.restoreGState()
            if i > 0 {
                NSColor(calibratedWhite: 1, alpha: 0.12).setFill()
                NSRect(x: cell.minX, y: 8, width: 1, height: bounds.height - 16).fill()
            }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshToolTips()
    }

    func refreshToolTips() {
        removeAllToolTips()
        for action in HoverAction.allCases { addToolTip(cellRect(action), owner: self, userData: nil) }
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag,
              point: NSPoint, userData: UnsafeMutableRawPointer?) -> String {
        guard let action = HoverAction.allCases.first(where: { cellRect($0).contains(point) }) else { return "" }
        let title = action.title(passing: state.passThrough)
        switch action {
        case .menu: return "選單（也可在她身上按右鍵）"
        case .passThrough: return Safety.menuTitle(title, chord: state.passHotkey)
        case .hide: return Safety.menuTitle(title, chord: state.hideHotkey)
        }
    }
}
