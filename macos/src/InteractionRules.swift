import Foundation

extension Polish {
    static let dragThreshold = 3.0

    static func reduceMotionActive(userPreference: Bool, systemPreference: Bool) -> Bool {
        userPreference || systemPreference
    }

    enum ActionPriority: Int { case protection = 0, drag, landing, user, autonomous }

    struct ActionQueue {
        var pending: String?
        var pendingPriority: ActionPriority = .autonomous
        mutating func clear() { pending = nil; pendingPriority = .autonomous }
        mutating func offer(_ clip: String, priority: ActionPriority, busy: ActionPriority) -> Bool {
            guard !clip.isEmpty, priority.rawValue <= busy.rawValue,
                  pending == nil || priority.rawValue <= pendingPriority.rawValue else { return false }
            pending = clip
            pendingPriority = priority
            return true
        }
        mutating func take() -> String? {
            let out = pending
            clear()
            return out
        }
    }

    static func quietAllowsUserClick(quiet _: Bool, interactive: Bool, passThrough: Bool) -> Bool {
        // Quiet mode suppresses autonomy but preserves explicit clicks.
        return interactive && !passThrough
    }

    static func flyByTooFast(_ cursorSpeed: Double) -> Bool { cursorSpeed > 420 }

    static func pettingAllowed(enabled: Bool, buttonsDown: Bool, draggingExternal: Bool, cursorSpeed: Double, dwell: Double) -> Bool {
        enabled && !buttonsDown && !draggingExternal && !flyByTooFast(cursorSpeed) && dwell >= 0.18
    }

    static func approachAllowed(enabled: Bool, buttonsDown: Bool, draggingExternal: Bool, cursorSpeed: Double) -> Bool {
        enabled && !buttonsDown && !draggingExternal && !flyByTooFast(cursorSpeed)
    }

    static func approachStopX(cursorX: Double, panelMidX: Double, panelW: Double, areaMin: Double, areaMax: Double) -> Double {
        let gap = max(panelW * 0.94, 28)
        let target = cursorX < panelMidX ? cursorX + gap : cursorX - gap
        return min(max(areaMin, target - panelW * 0.5), max(areaMin, areaMax - panelW))
    }

    static func dragExceeded(dx: Double, dy: Double) -> Bool { hypot(dx, dy) > dragThreshold }

    struct GrabAnchor {
        var x = 0.0, y = 0.0, panelW = 144.0, panelH = 156.0
    }

    static func rescaleGrab(_ grab: GrabAnchor, newW: Double, newH: Double) -> GrabAnchor {
        var next = grab
        guard grab.panelW > 1, grab.panelH > 1 else { return grab }
        next.x *= newW / grab.panelW
        next.y *= newH / grab.panelH
        next.panelW = newW
        next.panelH = newH
        return next
    }
}
