import AppKit

enum HintIcon: Equatable { case none, glyph(PetGlyph), battery(CGFloat) }
struct HintContent: Equatable {
    var text = ""
    var icon: HintIcon = .glyph(.info)
    var accent: NSColor = PetIcons.lime
    var dialogueFont = false
}

final class PetHintView: NSView {
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { text }

    private(set) var contentRevision = 0
    var content = HintContent() { didSet {
        if oldValue != content { contentRevision += 1; needsDisplay = true }
    } }
    var text: String { content.text }
    var glyph: PetGlyph {
        switch content.icon {
        case .none: return .info
        case .glyph(let glyph): return glyph
        case .battery: return .battery
        }
    }
    var accent: NSColor { content.accent }
    var batteryFraction: CGFloat? {
        get { if case .battery(let f) = content.icon { return f }; return nil }
        set {
            if let newValue { content.icon = .battery(newValue) }
            else if case .battery = content.icon { content.icon = .glyph(.battery) }
        }
    }
    var usesDialogueFont: Bool { content.dialogueFont }
    var showsGlyph: Bool { content.icon != .none }

    static func font(dialogue: Bool) -> NSFont { PetFonts.hint(dialogue: dialogue) }

    private static let textLeftWithIcon: CGFloat = 32
    private static let textLeftOnly: CGFloat = 12
    private static let rightPadWithIcon: CGFloat = 8
    private static let rightPadOnly: CGFloat = 12
    private static func padding(_ showsGlyph: Bool) -> (left: CGFloat, total: CGFloat) {
        showsGlyph ? (textLeftWithIcon, textLeftWithIcon + rightPadWithIcon) : (textLeftOnly, textLeftOnly + rightPadOnly)
    }

    static func width(for text: String, dialogue: Bool = false, showsGlyph: Bool = true) -> CGFloat {
        let size = (text as NSString).size(withAttributes: [.font: font(dialogue: dialogue)])
        return ceil(size.width) + padding(showsGlyph).total
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        ChromeCapsule.draw(in: bounds, radius: bounds.height * 0.32, fill: PetIcons.ink, stroke: accent.withAlphaComponent(0.9))
        let iconRect = NSRect(x: 9, y: bounds.midY - 9, width: 18, height: 18)
        switch content.icon {
        case .none: break
        case .battery(let f):
            PetIcons.drawBatteryCell(in: iconRect, fraction: f, outline: PetIcons.lime, fill: PetIcons.lime, casing: nil)
        case .glyph(let glyph): PetIcons.drawGlyph(glyph, in: iconRect, color: accent)
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingMiddle
        let attrs: [NSAttributedString.Key: Any] = [
            .paragraphStyle: paragraph,
            .font: Self.font(dialogue: usesDialogueFont),
            .foregroundColor: NSColor(calibratedWhite: 0.96, alpha: 1)
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let pad = Self.padding(showsGlyph)
        let rect = NSRect(x: pad.left, y: bounds.midY - size.height / 2, width: max(0, bounds.width - pad.total), height: ceil(size.height))
        (text as NSString).draw(in: rect, withAttributes: attrs)
    }
}

