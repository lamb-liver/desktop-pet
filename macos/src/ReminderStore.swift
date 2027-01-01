import Foundation

/// Legacy mirror and list persistence are kept separate from the reminder value.
struct ReminderStore {
    let defaults: UserDefaults
    static let listKey = "pet.reminders.v1"
    static let kindKey = "pet.reminder.kind"
    static let fireKey = "pet.reminder.fireAt"

    func legacy() -> LocalReminder? {
        guard let raw = defaults.string(forKey: Self.kindKey), let kind = LocalReminder.Kind(rawValue: raw) else { return nil }
        let ts = defaults.double(forKey: Self.fireKey)
        guard ts.isFinite, ts > 0 else { return nil }
        return LocalReminder(kind: kind, fireAt: Date(timeIntervalSince1970: ts))
    }

    /// A missing legacy mirror could mean either cancellation or consumption;
    /// the downgrade format cannot distinguish them. Never resurrect it.
    static func merge(list: [LocalReminder], legacy: LocalReminder?) -> [LocalReminder] {
        let old = LocalReminder.next(list)
        guard old?.kind != legacy?.kind ||
              abs((old?.fireAt.timeIntervalSince1970 ?? 0) - (legacy?.fireAt.timeIntervalSince1970 ?? 0)) > 0.001
        else { return list }
        var merged = list.filter { $0.id != old?.id }
        if let legacy { merged.append(legacy) }
        return merged
    }

    func restore() -> [LocalReminder] {
        let previous = legacy()
        guard let raw = defaults.data(forKey: Self.listKey) else {
            let first = previous.map { [$0] } ?? []
            persist(first)
            return first
        }
        guard let list = try? JSONDecoder().decode([LocalReminder].self, from: raw) else {
            saveUnreadable(raw)
            // If only a future or malformed record is unreadable, retain the
            // supported records rather than throwing away an entire list.
            // Keep the full original bytes for repair by a newer version.
            var supported = Self.salvage(raw)
            if let previous, !supported.contains(where: {
                $0.kind == previous.kind && abs($0.fireAt.timeIntervalSince(previous.fireAt)) <= 0.001
            }) { supported.append(previous) }
            return supported
        }
        let merged = Self.merge(list: list, legacy: previous)
        // Older lists lacking newly defaulted fields must get stable IDs.
        let rows = (try? JSONSerialization.jsonObject(with: raw)) as? [[String: Any]]
        let requiresMigration = rows?.contains { $0["id"] == nil || $0["interval"] == nil } ?? false
        if requiresMigration { saveUnreadable(raw) }
        if requiresMigration || merged != list { persist(merged) }
        return merged
    }

    static func salvage(_ raw: Data) -> [LocalReminder] {
        guard let rows = (try? JSONSerialization.jsonObject(with: raw)) as? [Any] else { return [] }
        let decoder = JSONDecoder()
        return rows.compactMap { row in
            guard row is [String: Any], let data = try? JSONSerialization.data(withJSONObject: row),
                  let reminder = try? decoder.decode(LocalReminder.self, from: data) else { return nil }
            return reminder
        }
    }

    private func saveUnreadable(_ raw: Data) {
        let key = Self.listKey + ".unreadable"
        if let prior = defaults.data(forKey: key) {
            guard prior != raw else { return }
            let historyKey = key + ".history"
            var history = defaults.array(forKey: historyKey) as? [Data] ?? []
            if !history.contains(raw) { history.append(raw); defaults.set(history, forKey: historyKey) }
        } else { defaults.set(raw, forKey: key) }
    }

    func persist(_ list: [LocalReminder]) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        if let existing = defaults.data(forKey: Self.listKey),
           (try? JSONDecoder().decode([LocalReminder].self, from: existing)) == nil {
            saveUnreadable(existing)
        }
        defaults.set(data, forKey: Self.listKey)
        if let first = LocalReminder.next(list) { saveMirror(first) } else { clearMirror() }
    }
    func saveMirror(_ reminder: LocalReminder) {
        defaults.set(reminder.kind.rawValue, forKey: Self.kindKey)
        defaults.set(reminder.fireAt.timeIntervalSince1970, forKey: Self.fireKey)
    }
    func clearMirror() {
        defaults.removeObject(forKey: Self.kindKey)
        defaults.removeObject(forKey: Self.fireKey)
    }
}

// Compatibility for callers: the value itself does not manage storage.
extension LocalReminder {
    static let listKey = ReminderStore.listKey
    static let kindKey = ReminderStore.kindKey
    static let fireKey = ReminderStore.fireKey
    static func restore(_ defaults: UserDefaults) -> [Self] { ReminderStore(defaults: defaults).restore() }
    static func persist(_ list: [Self], _ defaults: UserDefaults) { ReminderStore(defaults: defaults).persist(list) }
    static func load(_ defaults: UserDefaults) -> Self? { ReminderStore(defaults: defaults).legacy() }
    func save(_ defaults: UserDefaults) { ReminderStore(defaults: defaults).saveMirror(self) }
    static func clear(_ defaults: UserDefaults) { ReminderStore(defaults: defaults).clearMirror() }
}
