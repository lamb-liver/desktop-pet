import Foundation

struct GazeHysteresis {
    var side = 0
    var deadzone = 0.11
    var release = 0.045
    mutating func observe(_ dxNorm: Double) -> Int {
        if side == 0 {
            if dxNorm <= -deadzone { side = -1 }
            else if dxNorm >= deadzone { side = 1 }
        } else if side < 0 {
            if dxNorm >= release { side = dxNorm >= deadzone ? 1 : 0 }
        } else if dxNorm <= -release {
            side = dxNorm <= -deadzone ? -1 : 0
        }
        return side
    }
}

struct InactivityWatch {
    var lastActive = 0.0
    var primed = false
    var welcomed = true
    mutating func observe(now: Double, userMoved: Bool, idleNeed: Double = 900) -> Bool {
        if !primed {
            lastActive = now
            primed = true
            welcomed = true
            return false
        }
        if !userMoved {
            if now - lastActive >= idleNeed { welcomed = false }
            return false
        }
        let welcome = !welcomed && now - lastActive >= idleNeed
        lastActive = now
        welcomed = true
        return welcome
    }
}

struct GlanceWatch {
    var watching = 0.0, cooldown = 0.0, hold = 2.1
    var armed = false
    private mutating func tick(_ dt: Double) { cooldown = max(0, cooldown - dt) }
    mutating func allowFollow(near: Bool, cursorMoved: Bool, dt: Double) -> Bool {
        tick(dt)
        if !near {
            watching = 0
            armed = false
            return false
        }
        if cooldown > 0 { return false }
        if cursorMoved { armed = true }
        if !armed && watching <= 0 { return false }
        watching += dt
        if watching >= hold {
            watching = 0
            armed = false
            cooldown = 5.5
            return false
        }
        return true
    }
}

