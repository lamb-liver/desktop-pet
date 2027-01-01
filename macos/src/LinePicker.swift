import Foundation
import CoreFoundation

struct SpeechPolicy {
    var chance: [String:Int] = [:]
    var specialPercent = 0
    var oncePerPhase = false
    var enabled = false

    init(_ raw: Any? = nil) {
        func percent(_ value: Any?) -> Int? {
            guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  (0...100).contains(n.doubleValue), n.doubleValue == Double(n.intValue)
            else { return nil }
            return n.intValue
        }
        guard let config = raw as? [String:Any], percent(config["version"]) == 1 else { return }
        enabled = true
        if let flag = config["oncePerPhase"] as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() {
            oncePerPhase = flag.boolValue
        }
        specialPercent = percent(config["specialPercent"]) ?? 0
        if let rates = config["chance"] as? [String:Any] {
            chance = rates.compactMapValues { percent($0) }
        }
    }
}

struct LinePicker {
    private var recent = [String]()
    private var lastShown = -Double.infinity

    mutating func shown(_ text: String, now: Double) {
        if recent.count == 3 { recent.removeFirst() }
        recent.append(text)
        lastShown = now
    }

    func candidate<R: RandomNumberGenerator>(_ event: String, period: DayPart, now: Double,
        store: DialogueStore, exact: Bool = false, voiceRoll: Int? = nil, tierRoll: Int? = nil,
        using rng: inout R) -> String? {
        guard now - lastShown >= Rules.lineCooldown else { return nil }
        let policy = store.policy
        if store.custom == nil, let rate = policy.chance[event],
           (voiceRoll ?? Int.random(in: 0..<100, using: &rng)) >= rate { return nil }
        let preferSpecial = store.custom == nil && policy.specialPercent > 0 &&
            (tierRoll ?? Int.random(in: 0..<100, using: &rng)) < policy.specialPercent
        for group in exact ? [event] : Rules.lineGroups(event) {
            let choices = store.rows.filter {
                $0.event == group && ($0.period == nil || $0.period == period) && !recent.contains($0.text)
            }
            if preferSpecial, let line = choices.filter(\.special).randomElement(using: &rng) { return line.text }
            if let line = choices.filter({ !$0.special }).randomElement(using: &rng) { return line.text }
        }
        return nil
    }
}
