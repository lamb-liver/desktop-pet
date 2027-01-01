import Foundation

extension Polish {
    static let staleReminderSeconds = 30.0 * 60

    enum ReminderKind: Equatable {
        case rest, water, battery, custom(String)
        init(_ key: String) {
            switch key {
            case "rest": self = .rest
            case "water": self = .water
            case "zzzBattery": self = .battery
            default: self = .custom(key)
            }
        }
    }

    static func reminderTitle(_ kind: String) -> String {
        switch ReminderKind(kind) {
        case .rest: return "休息一下"
        case .water: return "喝口水"
        case .battery: return "絕區零電量回滿"
        case .custom(let title): return title
        }
    }

    enum MissedReminder { case deliverOnce, skipStale, hold, refreshEnergyFirst }

    static func missedReminderPolicy(kind: String, overdueSeconds: Double, blocked: Bool, alreadyDelivered: Bool) -> MissedReminder {
        if alreadyDelivered { return .skipStale }
        if blocked { return .hold }
        switch ReminderKind(kind) {
        case .battery: return .refreshEnergyFirst
        case .rest, .water: return overdueSeconds > staleReminderSeconds ? .skipStale : .deliverOnce
        case .custom: return .deliverOnce
        }
    }
}
