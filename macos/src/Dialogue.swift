import Foundation

struct Dialogue {
    private var store: DialogueStore
    private var picker = LinePicker()
    init(source: String) { store = DialogueStore(source: source) }

    var oncePerPhase: Bool { !usingCustom && store.policy.oncePerPhase }
    var usingCustom: Bool { store.custom != nil }
    var template: String { store.template }
    var loadIssue: String { store.loadIssue }
    func lines(for event: String) -> [String] { store.rows.filter { $0.event == event }.map(\.text) }

    mutating func usePackDefault(_ lines: [DialogueLine], builtin: Bool, events: [String], policy: SpeechPolicy = SpeechPolicy()) {
        picker = LinePicker()
        store.setPack(lines, builtin: builtin, events: events, policy: policy)
    }

    mutating func restore() { store.restore() }
    mutating func load(_ url: URL) -> Bool { store.load(url) }
    func inspect(_ url: URL) -> (Bool, String) { store.inspect(url) }

    func candidate(_ event: String, hour: Int, now: Double, exact: Bool = false,
                   voiceRoll: Int? = nil, tierRoll: Int? = nil) -> String? {
        var rng = SystemRandomNumberGenerator()
        return picker.candidate(event, period: DayClock.dayPart(hour), now: now, store: store,
                                exact: exact, voiceRoll: voiceRoll, tierRoll: tierRoll, using: &rng)
    }

    mutating func shown(_ text: String, now: Double) { picker.shown(text, now: now) }
}
