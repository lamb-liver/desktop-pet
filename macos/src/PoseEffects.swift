import Foundation

struct LandingSquash {
    var spring = Spring1D()
    var scaleY = 1.0, scaleX = 1.0
    mutating func impact(fallSpeed: Double, scale: Double) {
        let size = min(1.5, max(0.75, scale))
        let u = min(1, max(0, abs(fallSpeed) / (780 * size)))
        spring.x = -0.055 - 0.085 * u
        spring.v = -0.35 - 0.55 * u
        apply()
    }
    mutating func advance(_ dt: Double) {
        spring.advance(target: 0, freq: 16.5, damp: 1.18, dt: dt)
        apply()
    }
    mutating func apply() {
        scaleY = min(1.06, max(0.84, 1 + spring.x))
        scaleX = min(1.12, max(0.94, 1 - spring.x * 0.62))
    }
}

struct SpringSway {
    var spring = Spring1D()
    var angle: Double { spring.x }
    mutating func advance(vx: Double, dt: Double, held: Bool, freedom: Double) {
        let cap = 11.0
        let target = held ? min(cap, max(-cap, -vx * 0.014)) * min(1, max(0, freedom)) : 0
        spring.advance(target: target, freq: held ? 11.0 : 9.0, damp: held ? 1.35 : 1.55, dt: dt)
        spring.x = min(cap, max(-cap, spring.x))
    }
}

struct PendulumSway {
    var grip: CGPoint
    var angle: Double = 0
    var velocity: Double = 0
    private var previousVX = 0.0

    init(grip: CGPoint, angle: Double, velocity: Double) {
        self.grip = grip; self.angle = angle; self.velocity = velocity
    }

    mutating func advance(vx: Double, dt: Double, held: Bool, freedom: Double) -> Bool {
        guard dt > 0 else { return false }
        let speed = held ? min(1100, max(-1100, vx)) : 0
        let free = min(1, max(0, freedom))
        if held { velocity -= 0.115 * (speed - previousVX) * free }
        previousVX = speed
        let target = -0.002 * speed * free
        let t = min(dt, 0.5), omega = 13.0, decay = exp(-omega * t)
        let offset = angle - target, b = velocity + omega * offset
        angle = target + (offset + b * t) * decay
        velocity = (velocity - omega * b * t) * decay
        if abs(angle) > 7 { angle = angle < 0 ? -7 : 7; velocity = 0 }
        return !held && abs(angle) < 0.05 && abs(velocity) < 0.5
    }
}

struct DragSway {
    private enum Model {
        case spring(SpringSway)
        case pendulum(PendulumSway)
    }
    private var model = Model.spring(SpringSway())
    var angle: Double {
        switch model {
        case .spring(let sway): return sway.angle
        case .pendulum(let sway): return sway.angle
        }
    }
    var grip: CGPoint? {
        get {
            if case .pendulum(let sway) = model { return sway.grip }
            return nil
        }
        set {
            switch (model, newValue) {
            case (.spring(let sway), .some(let point)):
                model = .pendulum(PendulumSway(grip: point, angle: sway.angle, velocity: sway.spring.v))
            case (.pendulum(var sway), .some(let point)):
                sway.grip = point
                model = .pendulum(sway)
            case (.pendulum(let sway), .none):
                model = .spring(SpringSway(spring: Spring1D(x: sway.angle, v: sway.velocity)))
            default: break
            }
        }
    }
    mutating func advance(vx: Double, dt: Double, held: Bool, freedom: Double) {
        switch model {
        case .spring(var sway):
            sway.advance(vx: vx, dt: dt, held: held, freedom: freedom)
            model = .spring(sway)
        case .pendulum(var sway):
            let done = sway.advance(vx: vx, dt: dt, held: held, freedom: freedom)
            model = done ? .spring(SpringSway()) : .pendulum(sway)
        }
    }
}

struct ShadowPose {
    var alpha = 0.82, width = 1.0, height = 1.0
}

func contactShadowPose(clearance: Double, panelH: Double, motion: Double, squashY: Double, seated: Bool, dragged: Bool = false) -> ShadowPose {
    var s = ShadowPose()
    let range = max(40.0, panelH * 0.65)
    let lift = min(1, max(0, clearance / range))
    s.alpha = 0.82 * (dragged ? max(0, 1 - clearance / 36.0) : (1 - lift)) * (seated ? 0.92 : 1)
    s.width = 1 + lift * 0.38 + min(0.22, max(0, motion / 220.0)) + (1 - squashY) * 0.55
    s.height = 1 - lift * 0.28 + (1 - squashY) * 0.35
    s.alpha *= 1 - lift * 0.15
    return s
}

