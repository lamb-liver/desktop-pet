import Foundation

struct LocalReminder: Equatable, Codable {
    enum Kind: String, Codable { case rest, water, zzzBattery }
    let kind: Kind
    var fireAt: Date
    var id: UUID
    var interval: TimeInterval
    var remaining: TimeInterval?

    init(kind: Kind, fireAt: Date, id: UUID = UUID(),
         interval: TimeInterval = 0, remaining: TimeInterval? = nil) {
        self.kind = kind; self.fireAt = fireAt; self.id = id
        self.interval = interval; self.remaining = remaining
    }

    private enum CodingKeys: String, CodingKey { case kind, fireAt, id, interval, remaining }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        kind = try values.decode(Kind.self, forKey: .kind)
        fireAt = try values.decode(Date.self, forKey: .fireAt)
        id = try values.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        interval = try values.decodeIfPresent(TimeInterval.self, forKey: .interval) ?? 0
        remaining = try values.decodeIfPresent(TimeInterval.self, forKey: .remaining)
        guard interval.isFinite, interval >= 0, fireAt.timeIntervalSince1970.isFinite,
              remaining.map({ $0.isFinite && $0 >= 0 }) ?? true else {
            throw DecodingError.dataCorruptedError(forKey: .interval, in: values, debugDescription: "Invalid reminder timing")
        }
    }

    static func next(_ list: [Self]) -> Self? {
        list.filter { $0.remaining == nil }.min { $0.fireAt < $1.fireAt }
    }
}
