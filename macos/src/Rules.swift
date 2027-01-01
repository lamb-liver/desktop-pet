enum Rules {
    static let lineCooldown = 6.0
    static let repeatTapWindow = 3.0
    static let repeatTapCount = 3
    static let holdResigned = 6.0
    static let heldPoseDelay = 0.12

    static func lineGroups(_ event: String) -> [String] {
        var groups = [event]
        if event == "leftShoe" || event == "rightShoe" { groups.append("shoe") }
        groups.append("general")
        return groups
    }

    // Reminder occupies the bubble. Return and morning greetings wait.
    static func reminderHoldsSpeech(due: Bool, bannerVisible: Bool) -> Bool {
        due || bannerVisible
    }
}

// One grab session picks a single event from the current situation.
// Lift already spoken skips a second line. Perch wins over drop.
struct GrabSpeech {
    var began = -Double.infinity
    var active = false
    var liftSpoken = false
    var triedStruggle = false
    var triedHold = false

    mutating func begin(_ now: Double) {
        triedStruggle = false
        triedHold = false
        began = now
        active = true
        liftSpoken = false
    }

    mutating func noteLift(_ spoken: Bool) {
        if spoken { liftSpoken = true }
    }

    mutating func end() {
        active = false
        liftSpoken = false
        began = -Double.infinity
    }

    func heldFor(_ now: Double) -> Double { active ? now - began : 0 }
    func resigned(_ now: Double) -> Bool { active && heldFor(now) >= Rules.holdResigned }
    func shortGrab(_ now: Double) -> Bool { !resigned(now) }

    func holdEvent(_ now: Double) -> String? {
        guard active else { return nil }
        if resigned(now) { return "hold" }
        if !liftSpoken && heldFor(now) >= Rules.heldPoseDelay { return "struggle" }
        return nil
    }

    mutating func takeHeldEvent(_ now: Double, oncePerPhase: Bool) -> String? {
        guard let event = holdEvent(now) else { return nil }
        if !oncePerPhase { return event }
        if event == "hold" {
            guard !triedHold else { return nil }
            triedHold = true
        } else {
            guard !triedStruggle else { return nil }
            triedStruggle = true
        }
        return event
    }

    func releaseEvent(perched: Bool) -> String? {
        guard active else { return nil }
        return perched ? "perch" : "drop"
    }
}

// Count confirmed single taps of the same zone. Double-click and drag reset
// the streak so stretch never races a complaint line.
struct TapRepeat {
    var zone = ""
    var count = 0
    var last = -Double.infinity

    mutating func reset() {
        zone = ""
        count = 0
        last = -Double.infinity
    }

    mutating func note(_ next: String, now: Double) -> Bool {
        if count > 0 && next == zone && now >= last && now - last <= Rules.repeatTapWindow {
            count += 1
        } else {
            zone = next
            count = 1
        }
        last = now
        return count == Rules.repeatTapCount
    }
}
