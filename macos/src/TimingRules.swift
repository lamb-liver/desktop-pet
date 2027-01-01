import Foundation

extension Polish {
    static let maxFrameDt = 0.13 // accommodate normal 8 Hz ticks and scheduling jitter
    static func clampFrameDt(_ elapsed: Double) -> Double {
        if !(elapsed > 0) || !elapsed.isFinite { return 0 }
        return min(elapsed, maxFrameDt)
    }
}
