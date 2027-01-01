import CoreGraphics
import Foundation

enum HoverAction: Int, CaseIterable {
    case menu, passThrough, hide
    func title(passing: Bool) -> String {
        switch self {
        case .menu: return "選單"
        case .passThrough: return passing ? "恢復互動" : "滑鼠穿透"
        case .hide: return "立即收起"
        }
    }
}


extension Product {
    static let hoverDelay = 0.80
    static let dismissHysteresis = 0.22
    static let hoverButtonCount = HoverAction.allCases.count
    static let hoverButtonWidth = 34.0
    static var hoverBarWidth: Double { hoverButtonWidth * Double(hoverButtonCount) + 8 }
    static let hoverBarHeight = 32.0

    struct HoverMachine {
        enum Phase: Equatable {
            case idle, waiting(until: Double), visible, dismissing(hideAt: Double)
        }
        var phase: Phase = .idle
        var pressed: HoverAction?
    }

    struct HoverSample {
        var now: Double = 0
        var allowed = false
        var nearCharacter = false
        var onBar = false
        var towardBar = false
    }

    static func hoverVisible(_ machine: HoverMachine) -> Bool {
        switch machine.phase {
        case .visible, .dismissing: return true
        case .idle, .waiting: return false
        }
    }

    static func updateHover(_ machine: inout HoverMachine, _ sample: HoverSample) -> Bool {
        guard sample.allowed else { machine = HoverMachine(); return false }
        let engaged = sample.nearCharacter || sample.onBar || (hoverVisible(machine) && sample.towardBar)
        switch (machine.phase, engaged) {
        case (.idle, true): machine.phase = .waiting(until: sample.now + hoverDelay)
        case (.waiting(let until), true):
            if sample.now >= until { machine.phase = .visible }
        case (.visible, true), (.dismissing, true): machine.phase = .visible
        case (.visible, false): machine.phase = .dismissing(hideAt: sample.now + dismissHysteresis)
        case (.dismissing(let until), false):
            if sample.now >= until { machine = HoverMachine() }
        case (.waiting, false), (.idle, false): machine = HoverMachine()
        }
        return hoverVisible(machine)
    }

    static func hoverPress(_ machine: inout HoverMachine, action: HoverAction?) {
        machine.pressed = action
    }

    static func hoverRelease(_ machine: inout HoverMachine, action: HoverAction?) -> HoverAction? {
        defer { machine.pressed = nil }
        return machine.pressed == action ? action : nil
    }

    // A straight path between any point on the character and any button stays
    // inside a rectangle interpolated between the two frames for some t in 0...1.
    static func isInToolbarCorridor(cursor: CGPoint, character: CGRect, bar: CGRect) -> Bool {
        var lower: CGFloat = 0
        var upper: CGFloat = 1
        func insideEdge(_ start: CGFloat, _ end: CGFloat, _ point: CGFloat) -> Bool {
            let distance = point + 8 - start
            let delta = end - start
            if delta == 0 { return distance >= 0 }
            if delta > 0 { upper = min(upper, distance / delta) }
            else { lower = max(lower, distance / delta) }
            return lower <= upper
        }
        return insideEdge(character.minX, bar.minX, cursor.x)
            && insideEdge(-character.maxX, -bar.maxX, -cursor.x)
            && insideEdge(character.minY, bar.minY, cursor.y)
            && insideEdge(-character.maxY, -bar.maxY, -cursor.y)
    }
}
