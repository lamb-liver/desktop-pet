import AppKit

extension LocalReminder.Kind {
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


extension LocalReminder {
    var title: String { kind == .zzzBattery ? "電量（手動估算）" : kind.title }
    var summary: String {
        let rule = interval > 0 ? " · 每 \(Int(interval / 60)) 分" : ""
        if let remaining {
            let minutes = max(0, Int(ceil(remaining / 60)))
            return title + rule + " · 已暫停（剩 \(minutes / 60) 時 \(minutes % 60) 分）"
        }
        return title + rule + " · " + targetClock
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

}
