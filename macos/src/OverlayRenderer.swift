import AppKit

final class OverlayRenderer {
    func drawContactShadow(bounds: NSRect, shadowAlpha: CGFloat, shadowXFrac: CGFloat, shadowYFrac: CGFloat,
                           shadowBodyWidth: CGFloat, shadowBodyHeight: CGFloat, shadowWidthScale: CGFloat, shadowHeightScale: CGFloat) {
        let a = max(0.0, min(1.0, shadowAlpha))
        guard a > 0.02 else { return }
        let cx = bounds.width * shadowXFrac
        let cy = bounds.height * shadowYFrac
        let baseW = shadowBodyWidth * 0.34 * max(0.55, shadowWidthScale)
        let baseH = max(4.0, shadowBodyHeight * 0.026) * max(0.55, shadowHeightScale)
        let layers: [(CGFloat, CGFloat, CGFloat)] = [
            (1.32, 1.35, 0.08),
            (1.00, 1.00, 0.14),
            (0.64, 0.65, 0.16)
        ]
        for (ws, hs, op) in layers {
            let w = baseW * ws, h = baseH * hs
            let rect = NSRect(x: cx - w * 0.5, y: cy - h * 0.45, width: w, height: h)
            NSColor(calibratedWhite: 0.0, alpha: op * a).setFill()
            NSBezierPath(ovalIn: rect).fill()
        }
    }

    private lazy var emoteShadow: NSShadow = {
        let s = NSShadow()
        s.shadowBlurRadius = 3.0
        s.shadowOffset = NSSize(width: 0, height: -1)
        return s
    }()

    func drawEmotes(_ emote: EmoteParticle?, bounds: NSRect, reduceMotion: Bool) {
        guard let e = emote else { return }
        let (u, alpha, pop) = e.visual(reducedMotion: reduceMotion)
        guard alpha > 0.02 else { return }
        guard let glyph = PetGlyph.emote(e.text) else {
            // 未知符號維持原本文字繪製
            let fontSize = max(12.0, bounds.width * 0.115) * pop
            let x = bounds.width * e.startXFrac + e.driftX * CGFloat(sin(u * Double.pi * 1.6)) * (bounds.width / 144.0)
            let y = bounds.height * e.startYFrac + CGFloat(u) * bounds.height * 0.105
            emoteShadow.shadowColor = NSColor(calibratedWhite: 0.0, alpha: 0.38 * alpha)
            (e.text as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: e.color.withAlphaComponent(alpha), .shadow: emoteShadow])
            return
        }
        let side = max(24.0, bounds.width * 0.21) * pop
        let cx = bounds.width * e.startXFrac + side * 0.45 + e.driftX * CGFloat(sin(u * Double.pi * 1.6)) * (bounds.width / 144.0)
        let cy = bounds.height * e.startYFrac + side * 0.45 + CGFloat(u) * bounds.height * 0.105
        var rect = NSRect(x: cx - side / 2, y: cy - side / 2, width: side, height: side)
        rect.origin.x = min(max(2, rect.origin.x), bounds.width - side - 2)
        rect.origin.y = min(max(2, rect.origin.y), bounds.height - side - 2)
        let accent: NSColor = glyph == .battery ? PetIcons.lime : (glyph == .heart ? NSColor(srgbRed: 1.0, green: 0.42, blue: 0.62, alpha: 1) : e.color.blended(withFraction: 0.35, of: PetIcons.lime) ?? e.color)
        PetIcons.drawBadge(glyph: glyph, in: rect, accent: accent, alpha: alpha)
    }

    func drawGuide(_ guide: RenderGuide, bounds: NSRect, shadowYFrac: CGFloat) {
        let sillGuide: CGRect?
        let insideShelf: Bool
        switch guide {
        case .hidden: return
        case .shelf: sillGuide = nil; insideShelf = true
        case .sill(let rect): sillGuide = rect; insideShelf = false
        }
        let shelf = CGRect(x:bounds.width*0.14,y:bounds.height*shadowYFrac-2,width:bounds.width*0.72,height:4)
        guard let line = sillGuide ?? (insideShelf ? shelf : nil) else { return }
        func capsule(_ rect:CGRect, _ color:NSColor) {
            color.setFill()
            NSBezierPath(roundedRect:rect,xRadius:rect.height/2,yRadius:rect.height/2).fill()
        }
        if sillGuide == nil {
            capsule(line.offsetBy(dx:0,dy:-0.8).insetBy(dx:-0.8,dy:-0.8),NSColor(calibratedWhite:0.06,alpha:0.35))
            capsule(line,NSColor(calibratedRed:0.31,green:0.25,blue:0.22,alpha:0.89))
            capsule(CGRect(x:line.minX+1,y:line.maxY-1.4,width:line.width-2,height:1.2),
                    NSColor(calibratedRed:1,green:0.86,blue:0.61,alpha:0.92))
            return
        }
        capsule(line.insetBy(dx:-1.5,dy:-1.5),NSColor(calibratedWhite:0.06,alpha:0.60))
        capsule(line.insetBy(dx:-0.65,dy:-0.65),NSColor.white)
        capsule(line,NSColor(calibratedRed:0.07,green:0.62,blue:0.55,alpha:1))
        if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
            NSColor.black.setStroke()
            let outline = NSBezierPath(roundedRect: line.insetBy(dx: -3, dy: -3), xRadius: 3, yRadius: 3)
            outline.lineWidth = 2
            outline.stroke()
            let label = NSAttributedString(string: "窗沿", attributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: .bold),
                .foregroundColor: NSColor.white,
                .backgroundColor: NSColor.black
            ])
            label.draw(at: NSPoint(x: line.minX, y: line.maxY + 2))
        }
    }

}
