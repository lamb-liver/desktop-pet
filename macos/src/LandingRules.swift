import Foundation

extension Polish {
    static let lowDropHeight = 4.0
    static let flightBlendLo = 96.0
    static let flightBlendHi = 124.0

    // The release dead zone is in desktop points at every size. Only the
    // impact, compression and flight blend use the body's scale.
    static func skipDrop(height: Double) -> Bool { height <= lowDropHeight }

    struct LandingCurve {
        var impact = 0.0, crouch = 0.0, squash = 0.0, flightBlend = 0.0
        var skipDrop = false
    }

    static func landingCurve(height: Double, impactSpeed: Double, scale: Double) -> LandingCurve {
        var out = LandingCurve()
        let size = min(1.5, max(0.75, scale))
        let h = max(0, height)
        if skipDrop(height: h) {
            out.skipDrop = true
            return out
        }
        let heightU = min(1, max(0, (h / size - lowDropHeight) / 56.0))
        let speedU = min(1, max(0, abs(impactSpeed) / (780.0 * size)))
        let u = 0.62 * heightU + 0.38 * speedU
        out.impact = u * u * (3 - 2 * u)
        out.crouch = 0.04 + 0.16 * out.impact
        out.squash = 0.018 + 0.122 * out.impact
        let span = max(1.0, (flightBlendHi - flightBlendLo) * size)
        let blend = min(1, max(0, (h - flightBlendLo * size) / span))
        out.flightBlend = blend * blend * (3 - 2 * blend)
        return out
    }
}
