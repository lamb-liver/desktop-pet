import Foundation

extension Polish {
    static let staleEnergySeconds = 15.0 * 60
    static let energyMax = 240
    static let energyMinutesPerPoint = 6

    enum EnergyInput: Equatable {
        case cancelled, empty, invalid, negative, overLimit, full, valid(Int)

        init(_ raw: String, cancelled: Bool) {
            if cancelled { self = .cancelled; return }
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .folding(options: .widthInsensitive, locale: nil)
            guard !text.isEmpty else { self = .empty; return }
            guard let value = Int(text) else { self = .invalid; return }
            if value < 0 { self = .negative }
            else if value > energyMax { self = .overLimit }
            else if value == energyMax { self = .full }
            else { self = .valid(value) }
        }
    }

    struct ManualEnergyCheck {
        var ok = false, cancelled = false, current = 0
        var minutesToFull = 0.0
        var error = ""
        var assumption = "上限 \(Polish.energyMax)、每 \(Polish.energyMinutesPerPoint) 分鐘 +1"
        var estimate = ""
    }

    static func validateManualEnergy(_ raw: String, cancelled: Bool) -> ManualEnergyCheck {
        var out = ManualEnergyCheck()
        switch EnergyInput(raw, cancelled: cancelled) {
        case .cancelled:
            out.cancelled = true
            out.error = "已取消，原本的電量提醒保持不變。"
        case .empty: out.error = "請輸入目前電量。"
        case .invalid: out.error = "請輸入整數電量。"
        case .negative: out.error = "電量不能是負數。"
        case .overLimit: out.error = "電量不能超過 \(energyMax)。"
        case .full: out.error = "電量已滿，不必再設回滿提醒。"
        case .valid(let value):
            out.ok = true
            out.current = value
            out.minutesToFull = Double((energyMax - value) * energyMinutesPerPoint)
            out.estimate = "約 \(Int(out.minutesToFull)) 分後滿"
        }
        return out
    }

    enum EnergyFreshness { case firstLoad, synced, estimating, stale, offline, authExpired }

    static func freshnessLabel(_ kind: EnergyFreshness) -> String {
        switch kind {
        case .firstLoad: return "首次載入"
        case .synced: return "已同步"
        case .estimating: return "推算中"
        case .stale: return "資料過期"
        case .offline: return "離線"
        case .authExpired: return "登入失效"
        }
    }

    static func classifyFreshness(linked: Bool, fetching: Bool, hasSnapshot: Bool, authExpired: Bool,
                                  offline: Bool, fetchedAt: Double, now: Double) -> EnergyFreshness {
        if !linked { return .firstLoad }
        if authExpired { return .authExpired }
        if !hasSnapshot { return fetching ? .firstLoad : (offline ? .offline : .firstLoad) }
        let age = max(0, now - fetchedAt)
        if offline { return .offline }
        if age > staleEnergySeconds { return .stale }
        if age > 90 { return .estimating }
        return .synced
    }

    static func freshnessText(_ kind: EnergyFreshness, fetchedAt: Date?, now: Date = Date(),
                              calendar: Calendar = .current) -> String {
        guard let fetchedAt else { return freshnessLabel(kind) }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = calendar.isDate(fetchedAt, inSameDayAs: now) ? .none : .short
        formatter.timeStyle = .short
        let time = formatter.string(from: fetchedAt)
        if kind == .synced { return "已同步（\(time)）" }
        return "\(freshnessLabel(kind)) · 上次同步 \(time)"
    }

    static func mayAnnounceFull(snapshotCurrent: Int, snapshotMax: Int, liveCurrent: Int,
                                freshness: EnergyFreshness, alreadyAnnounced: Bool) -> Bool {
        if alreadyAnnounced { return false }
        if liveCurrent < snapshotMax { return false }
        if snapshotCurrent >= snapshotMax { return freshness == .synced || freshness == .estimating }
        return false
    }
}
