import AppKit

struct EmoteParticle: Equatable {
    let text: String
    let color: NSColor
    var age: Double = 0
    var duration: Double = 1.35
    let startXFrac: CGFloat
    let startYFrac: CGFloat
    let driftX: CGFloat

    func visual(reducedMotion: Bool) -> (progress: Double, alpha: CGFloat, pop: CGFloat) {
        let u = reducedMotion ? 0.5 : max(0, min(1, age / duration))
        let alpha = CGFloat(min(1, u / 0.18) * (1 - max(0, (u - 0.62) / 0.38)))
        let pop: CGFloat = u < 0.20 ? (0.82 + 0.26 * CGFloat(sin((u / 0.20) * Double.pi * 0.65))) : 1
        return (u, alpha, pop)
    }
}

