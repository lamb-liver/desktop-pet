import Foundation

func walkEaseFactor(elapsed: Double, remaining: Double, easeSec: Double = 0.26) -> Double {
    let ease = min(0.30, max(0.22, easeSec))
    let inn = elapsed <= 0 ? 0 : smooth01(elapsed / ease)
    let out = remaining <= 0 ? 0 : smooth01(remaining / ease)
    return max(0, min(inn, out))
}

func stridePlaybackRate(horizontalSpeed: Double, cruiseSpeed: Double) -> Double {
    let cruise = max(8.0, cruiseSpeed)
    // Track actual ground speed so feet do not skate during slow-downs.
    // Keep a tiny floor only to avoid a frozen pose while still translating.
    return min(1.14, max(0.12, abs(horizontalSpeed) / cruise))
}

func edgeApproachFactor(remainingToEdge: Double, panelW: Double) -> Double {
    let span = max(36.0, panelW * 0.72)
    if remainingToEdge >= span { return 1 }
    if remainingToEdge <= 4 { return 0.18 }
    return 0.18 + 0.82 * smooth01((remainingToEdge - 4) / (span - 4))
}

struct TurnDelay {
    private(set) var remaining = 0.0
    mutating func start() { remaining = 0.22 }
    mutating func cancel() { remaining = 0 }
    mutating func advance(_ dt: Double) -> Bool {
        guard remaining > 0 else { return false }
        remaining = max(0, remaining - max(0, dt))
        return remaining == 0
    }
}

