import Foundation

func smooth01(_ u: Double) -> Double {
    let t = min(1, max(0, u))
    return t * t * (3 - 2 * t)
}

struct Spring1D {
    var x = 0.0, v = 0.0
    mutating func reset(_ value: Double = 0) { x = value; v = 0 }
    mutating func advance(target: Double, freq: Double, damp: Double, dt: Double) {
        let stepDt = min(0.05, max(0, dt))
        let n = max(1, Int(ceil(stepDt * 120)))
        let step = stepDt / Double(n)
        for _ in 0..<n {
            v += (freq * freq * (target - x) - damp * freq * v) * step
            x += v * step
        }
    }
}

