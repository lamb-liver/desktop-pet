import AppKit

struct LocalReminder: Equatable, Codable {
    enum Kind: String, Codable {
        case rest, water, zzzBattery
        var title: String { Polish.reminderTitle(rawValue) }
        var glyph: String {
            switch self {
            case .rest: return "☕️"
            case .water: return "💧"
            case .zzzBattery: return "⚡️"
            }
        }
        var color: NSColor {
            switch self {
            case .rest: return .systemOrange
            case .water: return .systemTeal
            case .zzzBattery: return .systemYellow
            }
        }
        var banner: String {
            switch self {
            case .rest: return "該起來休息一下囉"
            case .water: return "記得補充水分"
            case .zzzBattery: return "估計電量回滿了，上去看一下吧！"
            }
        }
    }
    let kind: Kind
    var fireAt: Date
    var id = UUID()
    var interval: TimeInterval = 0
    var remaining: TimeInterval?
    var title: String { kind == .zzzBattery ? "電量（手動估算）" : kind.title }
    var summary: String {
        let rule = interval > 0 ? " · 每 \(Int(interval / 60)) 分" : ""
        if let remaining {
            let minutes = max(0, Int(ceil(remaining / 60)))
            return title + rule + " · 已暫停（剩 \(minutes / 60) 時 \(minutes % 60) 分）"
        }
        return title + rule + " · " + targetClock
    }
    static let listKey = "pet.reminders.v1"
    static func next(_ list: [Self]) -> Self? {
        list.filter { $0.remaining == nil }.min { $0.fireAt < $1.fireAt }
    }
    static func restore(_ defaults: UserDefaults) -> [Self] {
        let legacy = load(defaults)
        guard let data = defaults.data(forKey: listKey) else {
            let first = legacy.map { [$0] } ?? []
            persist(first, defaults)
            return first
        }
        guard var list = try? JSONDecoder().decode([Self].self, from: data) else {
            // Keep exact original bytes, even if a later save writes a valid list.
            let backupKey = listKey + ".unreadable"
            if defaults.data(forKey: backupKey) == nil { defaults.set(data, forKey: backupKey) }
            return legacy.map { [$0] } ?? []
        }
        // A downgraded app may have consumed, cancelled or replaced the mirrored entry.
        let old = next(list)
        if old?.kind != legacy?.kind || abs((old?.fireAt.timeIntervalSince1970 ?? 0) -
                                            (legacy?.fireAt.timeIntervalSince1970 ?? 0)) > 0.001 {
            list.removeAll { $0.id == old?.id }
            if let legacy { list.append(legacy) }
            persist(list, defaults)
        }
        return list
    }
    static func persist(_ list: [Self], _ defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        defaults.set(data, forKey: listKey)
        if let first = next(list) { first.save(defaults) } else { clear(defaults) }
    }

    var targetClock: String { targetClock(relativeTo: PetRuntime.now()) }

    private func targetClock(relativeTo now: Date) -> String {
        DateFormatter.localizedString(from: fireAt,
            dateStyle: Calendar.current.isDate(fireAt, inSameDayAs: now) ? .none : .short, timeStyle: .short)
    }

    func statusLine(at now: Date = PetRuntime.now()) -> String {
        if remaining != nil { return summary }
        guard now < fireAt else { return title + "提醒已到" }
        let minutes = max(1, Int(ceil(fireAt.timeIntervalSince(now) / 60)))
        let h = minutes / 60, m = minutes % 60
        let remaining = h > 0 ? "剩 \(h) 時 \(m) 分" : "剩 \(m) 分"
        return title + " · " + targetClock(relativeTo: now) + " · " + remaining
    }

    static let kindKey = "pet.reminder.kind"
    static let fireKey = "pet.reminder.fireAt"

    static func load(_ defaults: UserDefaults) -> LocalReminder? {
        guard let raw = defaults.string(forKey: kindKey),
              let kind = Kind(rawValue: raw) else { return nil }
        let ts = defaults.double(forKey: fireKey)
        guard ts > 0 else { return nil }
        let date = Date(timeIntervalSince1970: ts)
        return LocalReminder(kind: kind, fireAt: date)
    }
    func save(_ defaults: UserDefaults) {
        defaults.set(kind.rawValue, forKey: Self.kindKey)
        defaults.set(fireAt.timeIntervalSince1970, forKey: Self.fireKey)
    }
    static func clear(_ defaults: UserDefaults) {
        defaults.removeObject(forKey: kindKey)
        defaults.removeObject(forKey: fireKey)
    }
}

final class ManualEnergyInput: NSView, NSTextFieldDelegate {
    static func prompt(parent: NSWindow? = nil) -> LocalReminder? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "絕區零電量回滿提醒"
        alert.informativeText = "輸入目前電量。上限 \(Polish.energyMax)、每 \(Polish.energyMinutesPerPoint) 分鐘 +1。"
        let input = ManualEnergyInput()
        alert.accessoryView = input
        alert.addButton(withTitle: "開始倒數")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = input.field
        while alert.runModalOnSettings(parent) == .alertFirstButtonReturn {
            if let reminder = input.reminder { return reminder }
            input.validate()
        }
        return nil
    }

    let field = NSTextField()
    private let status = NSTextField(wrappingLabelWithString: "")
    private(set) var reminder: LocalReminder?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 80))
        field.frame = NSRect(x: 0, y: 52, width: 140, height: 24)
        field.placeholderString = "例如 120"
        field.setAccessibilityLabel("目前電量")
        field.delegate = self
        status.frame = NSRect(x: 0, y: 0, width: 300, height: 48)
        addSubview(field)
        addSubview(status)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func controlTextDidChange(_ obj: Notification) { validate() }

    func validate() {
        let check = Polish.validateManualEnergy(field.stringValue, cancelled: false)
        guard check.ok else {
            reminder = nil
            status.stringValue = check.error
            status.textColor = .systemRed
            return
        }
        let now = PetRuntime.now()
        let due = LocalReminder(kind: .zzzBattery, fireAt: now.addingTimeInterval(check.minutesToFull * 60))
        reminder = due
        let clock = DateFormatter.localizedString(from: now, dateStyle: .none, timeStyle: .short)
        status.stringValue = "輸入時間 \(clock) · \(check.estimate)\n預計回滿 \(due.targetClock)"
        status.textColor = .secondaryLabelColor
    }
}
