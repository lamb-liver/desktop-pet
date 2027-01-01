import Foundation

extension Companion3D {
    func localClock(at date: Date = PetRuntime.now()) -> (year: Int, month: Int, day: Int, hour: Int, minute: Int) {
        let comps = PetRuntime.calendar().dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return (comps.year ?? 0, comps.month ?? 0, comps.day ?? 0, comps.hour ?? 12, comps.minute ?? 0)
    }

    func localDayKey(at date: Date = PetRuntime.now()) -> String {
        let clock = localClock(at: date)
        return String(format: "%04d-%02d-%02d", clock.year, clock.month, clock.day)
    }

    func reminderHoldsSpeech(at date: Date = PetRuntime.now()) -> Bool {
        let due = activeReminder.map { date >= $0.fireAt } ?? false
        return Rules.reminderHoldsSpeech(due: due, bannerVisible: reminderBanner != nil)
    }

    @discardableResult
    func maybeMorningGreet(now: Double, at date: Date = PetRuntime.now()) -> Bool {
        if reminderHoldsSpeech(at: date) || !status.interactive || refuge != nil { return false }
        let clock = localClock(at: date)
        let day = String(format: "%04d-%02d-%02d", clock.year, clock.month, clock.day)
        let last = PetRuntime.defaults.string(forKey: "pet.lastMorningGreetDay") ?? ""
        guard DayClock.morningGreetDue(hour: clock.hour, minute: clock.minute, today: day, lastGreeted: last) else {
            return false
        }
        // Keep the day unmarked until the line actually appears, so cooldown
        // or a missing bubble can retry later the same morning.
        guard speak("morning") else { return false }
        PetRuntime.defaults.set(day, forKey: "pet.lastMorningGreetDay")
        life.remember("greeting")
        if state == .idle && seat == nil && canAutonomous {
            enterState(.action, clip: "greeting", now: now, autonomous: true)
        }
        return true
    }

    func nextLifeAction(at date: Date = PetRuntime.now()) -> String {
        // Morning greeting is handled at the input stage, not by the
        // autonomous clip chooser (which must not enter/re-enter a state).
        let hour = localClock(at: date).hour
        var pick = life.pick(rnd01: PetRuntime.random(0...1), hour: hour, contacts: social.contacts,
                             stretch: pack.stretchEnabled, poses: pack.hasPoses, idleAway: social.away,
                             tilt: pack.hasClip("tilt"), twirl: pack.hasClip("twirl"), available: { pack.hasClip($0) })
        if (pick == "tilt" && !pack.hasClip("tilt")) || (pick == "twirl" && !pack.hasClip("twirl")) { pick = "look" }
        return pick
    }
}
