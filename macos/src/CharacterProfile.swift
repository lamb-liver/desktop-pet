import Foundation
import CoreFoundation

struct HitZones: Codable {
    var standHeadY = 0.765
    var seatHeadY = 0.57
    var standShoeY = 0.28
    var seatShoeY = 0.30
    var shoulderY = 0.42
    var shoulderX = 0.089
    // Missing keys keep the old head band. Both values must sit above the head line.
    var standBeretY: Double? = nil
    var seatBeretY: Double? = nil

    var hasBeret: Bool {
        guard let stand = standBeretY, let seat = seatBeretY else { return false }
        return stand > standHeadY && stand < 0.95 && seat > seatHeadY && seat < 0.95
    }
}

struct CharacterZone {
    var name: String
    var standMinY = 0.0, standMaxY = 1.0
    var seatMinY = 0.0, seatMaxY = 1.0
    var minX = 0.0, maxX = 1.0
    var seatMinX: Double?, seatMaxX: Double?
    var action = "click"
    var dialogue = ""
}

func matchCharacterZone(x: CGFloat, y: CGFloat, seated: Bool, zones: [CharacterZone]) -> CharacterZone? {
    zones.first { zone in
        let y0 = seated ? zone.seatMinY : zone.standMinY
        let y1 = seated ? zone.seatMaxY : zone.standMaxY
        let x0 = seated ? zone.seatMinX ?? zone.minX : zone.minX
        let x1 = seated ? zone.seatMaxX ?? zone.maxX : zone.maxX
        return y + 1e-12 >= y0 && y - 1e-12 <= y1 && x + 1e-12 >= x0 && x - 1e-12 <= x1
    }
}


extension CharacterZone {
    init(fields: [String: Any], defaults: HitZones) throws {
        guard let name = fields["name"] as? String, !name.isEmpty else { throw PackIssue("角色區域缺少名稱") }
        self.init(name: name)
        func bound(_ key: String, _ fallback: Double) throws -> Double {
            guard let value = fields[key] else { return fallback }
            guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  (0...1).contains(n.doubleValue) else { throw PackIssue("角色區域座標有誤 · " + key) }
            return n.doubleValue
        }
        switch name {
        case "head":
            standMinY = defaults.standHeadY
            seatMinY = defaults.seatHeadY
        case "beret":
            standMinY = defaults.standBeretY ?? max(0.90, defaults.standHeadY)
            seatMinY = defaults.seatBeretY ?? max(0.73, defaults.seatHeadY)
        case "leftShoe", "rightShoe":
            standMaxY = defaults.standShoeY
            seatMaxY = defaults.seatShoeY
            if name == "leftShoe" { maxX = 0.5 } else { minX = 0.5 }
        case "shoulder":
            standMinY = defaults.shoulderY
            seatMinY = defaults.shoulderY
            standMaxY = defaults.standHeadY
            seatMaxY = defaults.seatHeadY
        default: break
        }
        standMinY = try bound(fields["standMinY"] == nil ? "standY" : "standMinY", standMinY)
        seatMinY = try bound(fields["seatMinY"] == nil ? "seatY" : "seatMinY", seatMinY)
        standMaxY = try bound("standMaxY", standMaxY)
        seatMaxY = try bound("seatMaxY", seatMaxY)
        minX = try bound("minX", minX)
        maxX = try bound("maxX", maxX)
        let left = try bound("seatMinX", minX), right = try bound("seatMaxX", maxX)
        guard standMinY <= standMaxY, seatMinY <= seatMaxY, minX <= maxX, left <= right else {
            throw PackIssue("角色區域上下界有誤 · " + name)
        }
        if ["head", "beret", "shoulder"].contains(name), standMinY == 0 || seatMinY == 0 {
            throw PackIssue("角色上半身區域缺少有效下界")
        }
        if ["leftShoe", "rightShoe"].contains(name), standMaxY == 1 || seatMaxY == 1 {
            throw PackIssue("角色鞋子區域缺少有效上界")
        }
        seatMinX = left
        seatMaxX = right
        action = fields["action"] as? String ?? "click"
        dialogue = fields["dialogue"] as? String ?? name
    }
}

struct CharacterProfile {
    let id: String?
    let name: String
    let version: String
    let legacy: Bool
    let hitZones: HitZones
    let characterZones: [CharacterZone]
    let calibration: PetBodyScale?
    let measuredSpeed: Double
    let gaitMetadata: [String: Any]?

    init(reader: PackReader, frameWidth: Int) throws {
        let file = reader.root.appendingPathComponent("character.json")
        let object: [String: Any]
        if (try? file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
            throw PackIssue("character.json 必須是一般檔案")
        } else if FileManager.default.fileExists(atPath: file.path) {
            let bytes = try reader.read("character.json", as: .character)
            guard let meta = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                  meta["id"] == nil || meta["id"] is String,
                  meta["zones"] == nil || meta["zones"] is [[String: Any]],
                  meta["hitZones"] == nil || meta["hitZones"] is [String: Any] else {
                throw PackIssue("character.json 格式有誤")
            }
            object = meta
        } else { object = [:] }
        id = object["id"] as? String
        legacy = id == "dereqina" && object["hitZones"] != nil && object["zones"] == nil
        name = [object["name"] as? String, object["label"] as? String, id].compactMap { $0 }
            .first { !$0.isEmpty } ?? ""
        version = object["version"] as? String ?? ""
        var calibration: PetBodyScale?
        var measuredSpeed = 0.0
        gaitMetadata = object["gaitContact"] as? [String:Any]
        if let value = object["bodyScale"] {
            let fields = value as? [String: Any]
            func number(_ key: String) -> Double {
                guard let n = fields?[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return -1 }
                return n.doubleValue
            }
            calibration = PetBodyScale(heightCm: number("heightCm"), crownX: number("crownX"),
                                       crownY: number("crownY"), soleX: number("soleX"), soleY: number("soleY"))
        }
        if let value = object["walkSourceSpeedPxPerSecond"] {
            guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                  petValidWalkSpeed(n.doubleValue, Int32(clamping: frameWidth)) != 0 else {
                throw PackIssue("walkSourceSpeedPxPerSecond 步速校準有誤")
            }
            measuredSpeed = n.doubleValue
        }
        self.calibration = calibration
        self.measuredSpeed = measuredSpeed
        var zones = Self.legacyZones(object["hitZones"] as? [String: Any])
        let rawZones = object["zones"] as? [[String: Any]] ?? []
        let parsedZones = try rawZones.map { try CharacterZone(fields: $0, defaults: zones) }
        if let head = parsedZones.first(where: { $0.name == "head" }) {
            zones.standHeadY = head.standMinY
            zones.seatHeadY = head.seatMinY
        }
        if let beret = parsedZones.first(where: { $0.name == "beret" }) {
            zones.standBeretY = beret.standMinY
            zones.seatBeretY = beret.seatMinY
        }
        if let shoe = parsedZones.first(where: { $0.name == "leftShoe" }) {
            zones.standShoeY = shoe.standMaxY
            zones.seatShoeY = shoe.seatMaxY
        }
        if let shoulder = parsedZones.first(where: { $0.name == "shoulder" }) {
            zones.shoulderY = shoulder.standMinY
        }
        characterZones = parsedZones
        hitZones = zones
    }

    private static func legacyZones(_ values: [String: Any]?) -> HitZones {
        var zones = HitZones()
        if let raw = values {
            func take(_ key: String, _ fallback: Double) -> Double {
                guard let n = raw[key] as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return fallback }
                let value = n.doubleValue
                return (value > 0.05 && value < 0.95) ? value : fallback
            }
            zones.standHeadY = take("standHeadY", zones.standHeadY)
            zones.seatHeadY = take("seatHeadY", zones.seatHeadY)
            zones.standShoeY = take("standShoeY", zones.standShoeY)
            zones.seatShoeY = take("seatShoeY", zones.seatShoeY)
            zones.shoulderY = take("shoulderY", zones.shoulderY)
            zones.shoulderX = take("shoulderX", zones.shoulderX)
            if raw["standBeretY"] != nil && raw["seatBeretY"] != nil {
                zones.standBeretY = take("standBeretY", 0)
                zones.seatBeretY = take("seatBeretY", 0)
                if !zones.hasBeret {
                    zones.standBeretY = nil
                    zones.seatBeretY = nil
                }
            }
        }
        return zones
    }
}
