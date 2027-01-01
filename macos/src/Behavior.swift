import Foundation

enum Mood: String, CaseIterable { case curious, relaxed, playful, sleepy }

/// The authored weights and cooldowns are kept together; order is the
/// established random-selection order and remains deterministic.
enum BehaviorClip: String, CaseIterable {
    case look, tuck, stretch, boot, leftboot, nuzzle, greeting, drowsy, tilt, twirl

    struct Rule {
        let cooldown: Double
        let curious, relaxed, playful, sleepy: Double
        func weight(_ mood: Mood) -> Double {
            switch mood {
            case .curious: return curious
            case .relaxed: return relaxed
            case .playful: return playful
            case .sleepy: return sleepy
            }
        }
    }

    var rule: Rule {
        switch self {
        case .look: return Rule(cooldown: 16, curious: 3.2, relaxed: 1.8, playful: 1, sleepy: 1.1)
        case .tuck: return Rule(cooldown: 18, curious: 1.6, relaxed: 2.4, playful: 1, sleepy: 1.8)
        case .stretch: return Rule(cooldown: 42, curious: 1.3, relaxed: 1.4, playful: 2, sleepy: 0.45)
        case .boot, .leftboot: return Rule(cooldown: 28, curious: 0.8, relaxed: 1, playful: 2.6, sleepy: 0.45)
        case .nuzzle: return Rule(cooldown: 36, curious: 0.8, relaxed: 1, playful: 2.6, sleepy: 0.45)
        case .greeting: return Rule(cooldown: 32, curious: 0.8, relaxed: 1, playful: 2.6, sleepy: 0.45)
        case .drowsy: return Rule(cooldown: 48, curious: 0.8, relaxed: 1, playful: 1, sleepy: 3.4)
        case .tilt: return Rule(cooldown: 32, curious: 0.18, relaxed: 0.18, playful: 0.12, sleepy: 0.10)
        case .twirl: return Rule(cooldown: 36, curious: 0.12, relaxed: 0.12, playful: 0.14, sleepy: 0.08)
        }
    }

    var cooldownKey: BehaviorClip { self == .leftboot ? .boot : self }
}

struct BehaviorScheduler {
    private(set) var mood: Mood = .relaxed
    private(set) var recent: [BehaviorClip] = []
    private var cooldown: [BehaviorClip: Double] = [:]
    private var sinceInteract = 1e9

    mutating func tick(_ dt: Double) {
        let elapsed = max(0, dt)
        for key in Array(cooldown.keys) { cooldown[key] = max(0, (cooldown[key] ?? 0) - elapsed) }
        sinceInteract += elapsed
    }
    mutating func noteInteraction() { sinceInteract = 0 }

    static func mood(period: DayPart, contacts: Int, idleAway: Double, sinceInteract: Double) -> Mood {
        // Mood only biases random choices. The explicit away response has a separate deadline.
        if period == .night || idleAway >= 90 { return .sleepy }
        if sinceInteract < 70 && contacts >= 3 { return .playful }
        if sinceInteract < 40 || period == .morning { return .curious }
        return .relaxed
    }

    private func weight(_ clip: BehaviorClip) -> Double {
        guard !recent.contains(clip), (cooldown[clip.cooldownKey] ?? 0) <= 0 else { return 0 }
        return clip.rule.weight(mood)
    }

    mutating func pick(rnd01: Double, hour: Int, contacts: Int, stretch: Bool, poses: Bool, idleAway: Double,
                       tilt: Bool = false, twirl: Bool = false, available: (String) -> Bool = {_ in true}) -> String {
        let enabled = Set(BehaviorClip.allCases.filter { clip in
            switch clip {
            case .stretch: return stretch && available(clip.rawValue)
            case .nuzzle, .greeting: return poses && contacts >= 3 && available(clip.rawValue)
            case .tilt: return tilt && available(clip.rawValue)
            case .twirl: return twirl && available(clip.rawValue)
            default: return available(clip.rawValue)
            }
        })
        return pick(rnd01: rnd01, contacts: contacts, idleAway: idleAway,
                    period: DayClock.dayPart(hour), enabled: enabled)
    }

    mutating func pick(rnd01: Double, contacts: Int, idleAway: Double,
                       period: DayPart, enabled: Set<BehaviorClip>) -> String {
        mood = Self.mood(period: period, contacts: contacts,
                         idleAway: idleAway, sinceInteract: sinceInteract)
        let weighted = BehaviorClip.allCases.compactMap { clip -> (BehaviorClip, Double)? in
            guard enabled.contains(clip) else { return nil }
            let value = weight(clip)
            return value > 0 ? (clip, value) : nil
        }
        let sum = weighted.reduce(0) { $0 + $1.1 }
        if sum <= 0 {
            var fallback: BehaviorClip = recent.first == .tuck ? .look : .tuck
            if recent.contains(fallback) { fallback = recent.first == .look ? .stretch : .look }
            // Preserve repetition as the last resort, but never select a clip
            // absent from the pack or disabled in preferences.
            guard let chosen = ([fallback, .look, .tuck] + BehaviorClip.allCases).first(where: enabled.contains) else { return "idle" }
            remember(chosen)
            return chosen.rawValue
        }
        var remaining = min(0.999999, max(0, rnd01)) * sum
        for (clip, value) in weighted {
            remaining -= value
            if remaining <= 0 { remember(clip); return clip.rawValue }
        }
        let chosen = weighted.last!.0
        remember(chosen)
        return chosen.rawValue
    }
    mutating func remember(_ clip: String) {
        if let known = BehaviorClip(rawValue: clip) { remember(known) }
    }
    mutating func remember(_ clip: BehaviorClip) {
        recent.insert(clip, at: 0)
        if recent.count > 3 { recent.removeLast() }
        cooldown[clip.cooldownKey] = clip.rule.cooldown
    }
}

extension Rules {
    // Night uses the existing drowsy and stretch clips; no new sleep pose.
    static func awayDrowsyAfter(hour: Int) -> Double {
        DayClock.sleepyHour(hour) ? 90 : 120
    }

    static func returnClip(contacts: Int, poses: Bool, nuzzle: Bool = true) -> String {
        if !poses { return "look" }
        if contacts >= 8 && nuzzle { return "nuzzle" }
        if contacts >= 3 { return "greeting" }
        return "look"
    }
}
