import AppKit

enum ChromeCapsule {
    static func draw(in bounds: NSRect, radius: CGFloat, fill: NSColor, stroke: NSColor) {
        let pill = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), xRadius: radius, yRadius: radius)
        fill.setFill()
        pill.fill()
        stroke.setStroke()
        pill.lineWidth = 1.2
        pill.stroke()
    }
}
