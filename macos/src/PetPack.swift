import AppKit
import CoreFoundation
import ImageIO
import CryptoKit
import zlib

struct PackClipSpec: Codable {
    let id: String
    let file: String
    let frames: Int
    let fps: Double
    let loop: Bool
    let seated: Bool
    let angle: Double
    let width: Int
    let height: Int
    let maskWidth: Int
    let maskHeight: Int
    let maskFile: String
    let frameFiles: [String]
    var windGroups: Int? = nil
    // Existing packs store all ten directions/intensities in one strip.
    var windGroupCount: Int { windGroups ?? (frames == 240 ? 10 : 1) }
    var windPeriod: Int { frames / windGroupCount }
}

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

struct CharacterManifest: Codable {
    var id: String = "dereqina"
    var label: String = "德蕾琪娜"
    var name: String?
    var version: String?
    var hitZones: HitZones?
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

struct FlightBridgeRoute: Codable {
    let source: String
    let prefixFrames: Int
    let banks: [String]
    let sourceDigest: String
}

struct PackManifest: Codable {
    let schema: String
    let label: String
    let physicsMode: String
    let fps: Double
    let canonicalPt: Int
    let sizesPt: [Int]
    let frameWidth: Int
    let frameHeight: Int
    let maskWidth: Int
    let maskHeight: Int
    let alphaThreshold: UInt8
    let footYFrac: Double
    let seatYFrac: Double
    let sitXFrac: Double
    let clips: [PackClipSpec]
}

final class LoadedClip {
    let spec: PackClipSpec
    let images: [NSImage]
    let mask: Data
    let renderKey: String
    let frameOverrides: [Int: Data]
    let variantID: UUID?
    init(spec: PackClipSpec, images: [NSImage], mask: Data, renderKey: String? = nil, frameOverrides: [Int:Data] = [:]) {
        self.spec = spec; self.images = images; self.mask = mask
        self.renderKey = renderKey ?? spec.id; self.frameOverrides = frameOverrides
        variantID = frameOverrides.isEmpty ? nil : UUID()
    }
    func opaque(frame: Int, normX: CGFloat, normYFromBottom: CGFloat, flippedX: Bool, threshold: UInt8) -> Bool {
        guard !images.isEmpty else { return false }
        let f = max(0, min(spec.frames - 1, frame))
        let mx = flippedX ? (1.0 - normX) : normX
        let x = max(0, min(spec.maskWidth - 1, Int(mx * CGFloat(spec.maskWidth))))
        let y = max(0, min(spec.maskHeight - 1, spec.maskHeight - 1 - Int(normYFromBottom * CGFloat(spec.maskHeight))))
        let offset = (f * spec.maskHeight + y) * spec.maskWidth + x
        guard offset >= 0 && offset < mask.count else { return false }
        return mask[offset] > threshold
    }
}

struct PackIssue: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// Preserve compressed input bytes, not decoded frames. A removed or replaced folder
// cannot change this playback session or mix its images with another pack's masks.
private struct ClipSnapshot {
    let spec: PackClipSpec
    let frames: [Data]
    let compressedMask: Data
    let cropped: [Int]

    func decode() throws -> LoadedClip {
        let mask = try Self.inflateMask(compressedMask, spec)
        let images = try frames.map { data -> NSImage in
            guard let image = NSImage(data: data) else { throw PackIssue("無法解碼 PNG 影格") }
            return image
        }
        return LoadedClip(spec: spec, images: images, mask: mask)
    }

    static func inflateMask(_ data: Data, _ s: PackClipSpec) throws -> Data {
        let count = s.frames * s.maskWidth * s.maskHeight
        var buffer = Data(count: count + 1)
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
            else { throw PackIssue("無法初始化遮罩解碼器") }
        defer { inflateEnd(&stream) }
        let status = data.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
            buffer.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
                stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
                stream.avail_in = uInt(input.count)
                stream.next_out = output.bindMemory(to: UInt8.self).baseAddress
                stream.avail_out = uInt(output.count)
                return inflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END, stream.total_out == count, stream.avail_in == 0
            else { throw PackIssue("遮罩損壞或長度不符") }
        buffer.removeLast()
        return buffer
    }
}

// Report relative pack paths without exposing absolute paths or system errors.
enum PackFile: String {
    case manifest = "manifest.json", extras = "內建互動清單", frame = "PNG 影格", mask = "壓縮遮罩"

    var limit: Int {
        switch self {
        case .manifest: return 2_000_000
        case .extras: return 200_000
        case .frame: return 8_000_000
        case .mask: return 20_000_000
        }
    }
}

struct PackBudget {
    private var bytesLeft = 192 * 1024 * 1024
    private var pixelsLeft = 300_000_000

    mutating func reserve(bytes: Int, for file: PackFile) throws {
        guard bytes > 0 else { throw PackIssue("\(file.rawValue) 是空檔案") }
        guard bytes <= file.limit else { throw PackIssue("\(file.rawValue) 超過 \(file.limit) 位元組") }
        guard bytes <= bytesLeft else { throw PackIssue("影格包檔案總量超過 192 MiB") }
        bytesLeft -= bytes
    }

    mutating func reserve(pixels: Int, maskPixels: Int) throws {
        guard pixels <= 48_000_000 else { throw PackIssue("單段影像超過 4,800 萬像素") }
        guard maskPixels <= 16_000_000 else { throw PackIssue("單段遮罩超過 1,600 萬像素") }
        guard pixels <= pixelsLeft else { throw PackIssue("影格包影像總量超過 3 億像素") }
        pixelsLeft -= pixels
    }
}

private final class PackReader {
    let root: URL
    private let lock = NSLock()
    init(root: URL) { self.root = root }
    private var budget = PackBudget()

    func validateAll(_ specs: [PackClipSpec], manifest: PackManifest) throws -> [String: ClipSnapshot] {
        let jobs = specs.sorted { $0.frames > $1.frames }
        var index = 0
        var results = [String: ClipSnapshot]()
        var failure: Error?
        func next() -> PackClipSpec? {
            lock.lock(); defer { lock.unlock() }
            guard failure == nil, index < jobs.count else { return nil }
            defer { index += 1 }
            return jobs[index]
        }
        // Bound simultaneous inflation and image decoding, including on larger Macs.
        DispatchQueue.concurrentPerform(iterations: min(4, jobs.count)) { _ in
            while let spec = next() {
                do {
                    let value = try autoreleasepool { try validate(spec, manifest: manifest) }
                    lock.lock(); results[spec.id] = value; lock.unlock()
                } catch {
                    lock.lock(); if failure == nil { failure = error }; lock.unlock()
                }
            }
        }
        if let failure { throw failure }
        return results
    }

    func read(_ rel: String, as kind: PackFile) throws -> Data {
        guard Polish.packPathSafe(rel), !rel.hasPrefix("/") else { throw PackIssue("檔案路徑必須相對於影格包") }
        let url = root.appendingPathComponent(rel).resolvingSymlinksInPath().standardizedFileURL
        guard url.path.hasPrefix(root.path + "/") else { throw PackIssue("檔案必須位於影格包內") }
        let unavailable = PackIssue("\(kind.rawValue) 缺少或無法讀取 · \(rel)")
        // Check and read the same open file. Never read past the reserved size plus one byte.
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw unavailable }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw unavailable }
        let size = Int(info.st_size)
        try lock.withLock { try budget.reserve(bytes: size, for: kind) }
        guard let bytes = try? file.read(upToCount: size + 1), bytes.count == size else { throw unavailable }
        return bytes
    }

    func validate(_ s: PackClipSpec, manifest m: PackManifest) throws -> ClipSnapshot {
        if s.id == "wind", s.windGroupCount != 1 && !(s.windGroupCount == 10 && s.frames % 10 == 0) {
            throw PackIssue("wind 需為單組或十組等長影格")
        }
        guard (1...600).contains(s.frames), s.frames == s.frameFiles.count,
              (1...120).contains(s.fps), s.width == m.frameWidth, s.height == m.frameHeight,
              s.maskWidth == m.maskWidth, s.maskHeight == m.maskHeight else {
            throw PackIssue("影格數、尺寸或播放速率有誤")
        }
        try lock.withLock {
            try budget.reserve(pixels: s.width * s.height * s.frames, maskPixels: s.maskWidth * s.maskHeight * s.frames)
        }
        let compressed = try read(s.maskFile, as: .mask)
        let mask = try ClipSnapshot.inflateMask(compressed, s)
        var frames: [Data] = [], cropped: [Int] = []
        for (i, rel) in s.frameFiles.enumerated() {
            let bytes = try read(rel, as: .frame)
            try autoreleasepool {
                // Reject an inconsistent IHDR before handing the image to ImageIO.
                guard bytes.count >= 45,
                      bytes.starts(with: [137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82]),
                      bytes[16..<20].reduce(0, { ($0 << 8) | Int($1) }) == s.width,
                      bytes[20..<24].reduce(0, { ($0 << 8) | Int($1) }) == s.height,
                      bytes.suffix(12).elementsEqual([0,0,0,0,73,69,78,68,174,66,96,130]),
                      let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                      CGImageSourceGetCount(source) == 1,
                      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      props[kCGImagePropertyPixelWidth] as? Int == s.width,
                      props[kCGImagePropertyPixelHeight] as? Int == s.height,
                      let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
                      image.width == s.width, image.height == s.height,
                      CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
                    else { throw PackIssue("PNG 損壞或尺寸不符 · " + rel) }
                let start = i * s.maskWidth * s.maskHeight
                let plane = mask[start..<(start + s.maskWidth * s.maskHeight)]
                guard plane.contains(where: { $0 > m.alphaThreshold }) else {
                    throw PackIssue("遮罩全透明 第 \(i + 1) 格")
                }
                if s.id == "stretch" {
                    guard let row = image.cropping(to: CGRect(x: 0, y: 0, width: s.width, height: 1)),
                          let ctx = CGContext(data: nil, width: s.width, height: 1, bitsPerComponent: 8,
                                              bytesPerRow: s.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                          let ptr = ctx.data else { throw PackIssue("無法檢查上緣") }
                    ctx.clear(CGRect(x: 0, y: 0, width: s.width, height: 1))
                    ctx.draw(row, in: CGRect(x: 0, y: 0, width: s.width, height: 1))
                    let alpha = UnsafeBufferPointer(start: ptr.assumingMemoryBound(to: UInt8.self), count: s.width * 4)
                    if stride(from: 3, to: alpha.count, by: 4).contains(where: { alpha[$0] > m.alphaThreshold }) ||
                        plane.prefix(s.maskWidth).contains(where: { $0 > m.alphaThreshold }) { cropped.append(i) }
                }
            }
            frames.append(bytes)
        }
        return ClipSnapshot(spec: s, frames: frames, compressedMask: compressed, cropped: cropped)
    }
}

final class PetPack {
    var rootURL: URL
    let manifest: PackManifest
    let bodyScale: PetBodyScale
    let walkSourceSpeedPxPerSecond: Double
    let characterId: String
    let characterName: String
    let characterVersion: String
    let hitZones: HitZones
    let characterZones: [CharacterZone]
    let packDialogue: String
    let speech: SpeechPolicy
    let dialogueWarning: String
    private(set) var assetWarning = ""
    // An uninterrupted round trip needs idle plus three clips per direction.
    // Custom packs and unrelated animation combinations keep the six-clip limit.
    static let gaitSet: Set<String> = ["idle","start","walk","stop","rightstart","rightwalk","rightstop"]
    private static let usualLimit = 6
    var maxCachedClips: Int { hasPoses ? Self.gaitSet.count : Self.usualLimit }

    func frameData(_ id: String, at index: Int) -> Data? {
        guard let frames = snapshots[id]?.frames, frames.indices.contains(index) else { return nil }
        return frames[index]
    }

    private let snapshots: [String: ClipSnapshot]
    private var releaseProfile: ReleasePoseProfile?
    private struct FlightRoute { let prefix: Int; let phases: [(String,Int)] }
    private var flightRoutes = [String:FlightRoute]()
    func flightBridge(_ source: String, _ phase: Int) -> LoadedClip? {
        guard let route = flightRoutes[source], route.phases.indices.contains(phase) else { return nil }
        let (bank, offset) = route.phases[phase]
        guard let snap = snapshots[bank],
              let raw = try? ClipSnapshot.inflateMask(snap.compressedMask, snap.spec) else { return nil }
        let original = clip("flight")
        guard original.spec.id == "flight" else { return nil }
        var images = original.images, mask = original.mask, data = [Int:Data]()
        let stride = snap.spec.maskWidth * snap.spec.maskHeight
        for j in 0..<route.prefix {
            let bytes = snap.frames[offset+j]
            guard let image = NSImage(data:bytes) else { return nil }
            images[j] = image; data[j] = bytes
            mask.replaceSubrange(j*stride..<(j+1)*stride, with: raw[(offset+j)*stride..<(offset+j+1)*stride])
        }
        return LoadedClip(spec:original.spec, images:images, mask:mask, renderKey:"flight/phase/\(source)/\(phase)", frameOverrides:data)
    }
    func releasePose(_ clip: String, _ phase: Int) -> ReleasePoseOffset? { releaseProfile?.pose(clip,phase) }
    private let lock = NSCondition()
    private let idle: LoadedClip
    private let prefetchQueue = DispatchQueue(label: "local.dereqina.pet3d.prefetch", qos: .utility)
    private var cache = [String: LoadedClip]()
    private var lruOrder = [String]()
    private var pinnedIDs: Set<String> = ["idle"]
    private var failed = Set<String>()
    private(set) var hasPoses=false
    private(set) var externalGrab = false
    private(set) var builtInPoses = false
    var specCount: Int { snapshots.count }
    var declaredClipIDs: [String] { snapshots.keys.sorted() }
    func clipSpec(_ id: String) -> PackClipSpec? { snapshots[id]?.spec }
    // Legacy packs without a measured body/pace retain their historical clock.
    // New actors opt in from their own metadata, never from a name or clip count.
    var usesPoseGaitClock: Bool { bodyScale.heightCm > 0 || walkSourceSpeedPxPerSecond > 0 }
    var hasRightGait: Bool { hasClip("rightstart") && hasClip("rightwalk") && hasClip("rightstop") }
    var hasDragWind: Bool { hasClip("wind") }
    var hasHeldClips: Bool { hasDragWind || hasClip("wriggle") }
    func hasClip(_ id: String) -> Bool { snapshots[id] != nil }
    var croppedFrames: [Int] { snapshots["stretch"]?.cropped ?? [] }
    // Only the existing clip is played. Keep one frame of clearance before contact.
    var stretchLimit: Int? { croppedFrames.first.map { $0 - 2 } }
    var stretchEnabled: Bool { (stretchLimit ?? 6) >= 6 }
    var stretchNote: String {
        guard let first = croppedFrames.first, let last = croppedFrames.last else { return "" }
        let mode = stretchEnabled ? "僅往返播放完整前段" : "已暫停播放"
        return "伸懶腰第 \(first)–\(last) 格有 \(croppedFrames.count) 格觸頂，\(mode)。"
    }
    var cachedClipCount: Int {
        lock.lock(); defer { lock.unlock() }
        return cache.count
    }

    private static func characterMetadata(at root: URL) -> [String:Any]? {
        let file = root.appendingPathComponent("character.json")
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? 0) <= 20000,
              let bytes = try? Data(contentsOf: file), bytes.count <= 20000 else { return nil }
        return try? JSONSerialization.jsonObject(with: bytes) as? [String:Any]
    }

    static func catalogInfo(at url: URL) -> (id: String?, name: String, version: String)? {
        let root = url.resolvingSymlinksInPath().standardizedFileURL
        let reader = PackReader(root: root)
        guard let data = try? reader.read("manifest.json", as: .manifest),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              manifest["schema"] as? String == "dereqina-3d-pack-v1" else { return nil }
        guard let meta = characterMetadata(at: root) else { return (nil, "", "") }
        let name = meta["name"] as? String ?? ""
        let id: String? = meta["id"] == nil ? nil : (meta["id"] as? String ?? "")
        let legacy = id == "dereqina" && meta["hitZones"] is [String:Any] && meta["zones"] == nil
        return (legacy ? nil : id, name.isEmpty ? (meta["label"] as? String ?? "") : name, meta["version"] as? String ?? "")
    }

    init(rootURL: URL, resources: URL? = PetRuntime.resources) throws {
        self.rootURL = rootURL
        guard !rootURL.path.isEmpty, !rootURL.path.contains("\0") else { throw PackIssue("路徑不合法") }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: rootURL.path, isDirectory: &isDir), isDir.boolValue else {
            throw PackIssue("找不到影格包資料夾")
        }
        let reader = PackReader(root: rootURL.resolvingSymlinksInPath().standardizedFileURL)
        let data = try reader.read("manifest.json", as: .manifest)
        guard let m = try? JSONDecoder().decode(PackManifest.self, from: data),
              m.schema == "dereqina-3d-pack-v1", (1...120).contains(m.fps),
              (1...2048).contains(m.frameWidth), (1...2048).contains(m.frameHeight),
              (1...m.frameWidth).contains(m.maskWidth), (1...m.frameHeight).contains(m.maskHeight),
              (0...1).contains(m.footYFrac), (0...0.88).contains(m.seatYFrac),
              (0...1).contains(m.sitXFrac), m.alphaThreshold < 255
            else { throw PackIssue("manifest.json 格式、版本、尺寸、錨點或播放速率有誤") }
        guard m.clips.count <= 64 else { throw PackIssue("基礎清單超過 64 段動作") }
        manifest = m
        var calibration: PetBodyScale?
        var measuredSpeed = 0.0
        var parsedZones: [CharacterZone] = []
        var gaitMetadata: [String: Any]?
        var parsedName = "德蕾琪娜"
        var parsedVersion = ""
        if let object = Self.characterMetadata(at: rootURL) {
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
                      petValidWalkSpeed(n.doubleValue, Int32(m.frameWidth)) != 0 else {
                    throw PackIssue("walkSourceSpeedPxPerSecond 步速校準有誤")
                }
                measuredSpeed = n.doubleValue
            }
            let decodedId = object["id"] as? String ?? ""
            characterId = decodedId.isEmpty ? "dereqina" : decodedId
            var zones = HitZones()
            if let raw = object["hitZones"] as? [String: Any] {
                func take(_ key: String, _ fallback: Double) -> Double {
                    let value = (raw[key] as? NSNumber)?.doubleValue ?? fallback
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
            if let name = (object["name"] as? String).flatMap({ $0.isEmpty ? nil : $0 })
                ?? (object["label"] as? String).flatMap({ $0.isEmpty ? nil : $0 }) {
                parsedName = name
            } else if characterId != "dereqina" {
                parsedName = characterId
            }
            parsedVersion = object["version"] as? String ?? ""
                if let rawZones = object["zones"] as? [[String: Any]] {
                    for item in rawZones {
                        guard let name = item["name"] as? String, !name.isEmpty else { continue }
                        func bound(_ key: String, _ fallback: Double) -> Double {
                            let value = (item[key] as? NSNumber)?.doubleValue ?? fallback
                            return (0...1).contains(value) ? value : fallback
                        }
                        var zone = CharacterZone(name: name)
                        zone.standMinY = bound("standMinY", (item["standY"] as? NSNumber)?.doubleValue ?? 0)
                        zone.standMaxY = bound("standMaxY", 1)
                        zone.seatMinY = bound("seatMinY", (item["seatY"] as? NSNumber)?.doubleValue ?? 0)
                        zone.seatMaxY = bound("seatMaxY", 1)
                        zone.minX = bound("minX", 0)
                        zone.maxX = bound("maxX", 1)
                        let left = bound("seatMinX", zone.minX), right = bound("seatMaxX", zone.maxX)
                        if left <= right { zone.seatMinX = left; zone.seatMaxX = right }
                        zone.action = item["action"] as? String ?? "click"
                        zone.dialogue = item["dialogue"] as? String ?? name
                        if zone.standMinY > zone.standMaxY { swap(&zone.standMinY, &zone.standMaxY) }
                        if zone.seatMinY > zone.seatMaxY { swap(&zone.seatMinY, &zone.seatMaxY) }
                        parsedZones.append(zone)
                    }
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
                }
            hitZones = zones
        } else {
            characterId = "dereqina"
            hitZones = HitZones()
        }
        characterName = parsedName
        characterVersion = parsedVersion
        characterZones = parsedZones
        let file = rootURL.appendingPathComponent("dialogue.json")
        let loadedDialogue = Self.loadPackDialogue(file)
        packDialogue = loadedDialogue.0
        speech = loadedDialogue.1
        dialogueWarning = packDialogue.isEmpty && FileManager.default.fileExists(atPath: file.path)
            ? "dialogue.json 無法讀取或沒有有效台詞" : ""
        var ids = Set<String>()
        for s in m.clips {
            guard !s.id.isEmpty, ids.insert(s.id).inserted else { throw PackIssue("片段名稱重複或空白") }
            if ["sit","rise","start","stop"].contains(s.id) && s.loop { throw PackIssue("過渡片段不可循環") }
        }
        let required: Set<String> = ["idle","walk","start","stop","sit","perch","rise","greeting","tuck","drowsy","look","stretch"]
        let missing = required.subtracting(ids).sorted()
        guard missing.isEmpty else { throw PackIssue("缺少片段 · " + missing.joined(separator: "、")) }
        var checked = try reader.validateAll(m.clips, manifest: m)
        let stock = resources?.appendingPathComponent("pack").resolvingSymlinksInPath().standardizedFileURL.path ==
            rootURL.resolvingSymlinksInPath().standardizedFileURL.path
        let extraRoot = (stock ? resources! : rootURL).appendingPathComponent("Extras")
        var assetNotes = [String]()
        func warn(_ value: String) { assetNotes.append(value) }
        func present(_ url: URL) -> Bool {
            FileManager.default.fileExists(atPath:url.path) || (try? url.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink) == true
        }
        var releaseRoot = rootURL
        var routeDeclarations = [FlightBridgeRoute]()
        var routeFormatValid = true
        func readRoutes(_ data: Data) {
            guard let object=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
                  let raw=object["flightBridges"] else { return }
            guard let bytes=try? JSONSerialization.data(withJSONObject:raw,options:[.fragmentsAllowed]),
                  let list=try? JSONDecoder().decode([FlightBridgeRoute].self,from:bytes) else { routeFormatValid=false;return }
            routeDeclarations += list
        }
        readRoutes(data)
        if stock || present(extraRoot) {
            let values = try? extraRoot.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
            guard values?.isDirectory == true, values?.isSymbolicLink != true else { throw PackIssue("Extras 必須是實體資料夾") }
            let extraReader = PackReader(root:extraRoot.resolvingSymlinksInPath().standardizedFileURL)
            let extraData = try extraReader.read("manifest.json", as:.extras)
            guard let extra = try? JSONDecoder().decode(PackManifest.self,from:extraData),
                  extra.schema == m.schema, extra.clips.count <= 64,
                  extra.frameWidth == m.frameWidth, extra.frameHeight == m.frameHeight,
                  extra.maskWidth == m.maskWidth, extra.maskHeight == m.maskHeight else {
                throw PackIssue("Extras · manifest.json 格式、版本、畫布或片段數有誤")
            }
            // An explicitly paired old stock bundle can retain its original four overrides.
            // A copied/custom base with the same hash never borrows bundled Extras.
            let oldStock = stock && SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined() == "1a90fe627dd028e0fa062be83a3400f8ae04bcd5c8799b110595fa13c58dd16b"
            let legacyOverrides: Set<String> = ["start","stop","stretch","greeting"]
            var seen = Set<String>(), selected = [PackClipSpec]()
            for spec in extra.clips {
                guard !spec.id.isEmpty, seen.insert(spec.id).inserted else { throw PackIssue("Extras · 片段名稱重複或空白") }
                if checked[spec.id] != nil && !(oldStock && legacyOverrides.contains(spec.id)) {
                    if stock { throw PackIssue("內建素材出現重複片段 · " + spec.id) }
                    warn("Extras 同名片段未使用（基礎優先）：" + spec.id)
                    continue
                }
                if ["sit","rise","start","stop"].contains(spec.id) && spec.loop { throw PackIssue("Extras · 過渡片段不可循環 · " + spec.id) }
                selected.append(spec)
            }
            readRoutes(extraData)
            let poses = try extraReader.validateAll(selected,manifest:m)
            checked.merge(poses) { _, pose in pose }
            if present(extraRoot.appendingPathComponent("release-pose.json")) {
                if present(rootURL.appendingPathComponent("release-pose.json")) { warn("基礎 release-pose 未使用（有效 Extras 校準優先）") }
                releaseRoot = extraRoot
            }
        }
        hasPoses = checked["wriggle"] != nil || checked["nuzzle"] != nil
        builtInPoses = stock && hasPoses
        externalGrab = !stock && (checked["wriggle"] != nil || checked["wind"] != nil)
        let calibrationURL = releaseRoot.appendingPathComponent("release-pose.json")
        if present(calibrationURL) {
            if let bytes=try? PackReader(root:releaseRoot.resolvingSymlinksInPath().standardizedFileURL).read("release-pose.json",as:.extras),
               let profile=try? JSONDecoder().decode(ReleasePoseProfile.self,from:bytes), profile.valid {
                var digest=SHA256()
                var exact=true
                for (id,count) in [("wriggle",profile.wriggle.count),("wind",profile.wind.count),("settle",9)] {
                    if profile.version==2 && id != "settle" && count==0 {
                        if checked[id] != nil { exact=false;break }
                        continue
                    }
                    guard let clip=checked[id] else {exact=false;break}
                    if profile.version==1 {
                        guard clip.spec.frames==count,clip.spec.fps==15,
                              id != "wind" || clip.spec.windGroupCount == 10 else {exact=false;break}
                    } else if id=="settle" {
                        guard !clip.spec.loop, Double(clip.spec.frames)/clip.spec.fps >= 0.2 else {exact=false;break}
                    } else if clip.spec.frames != count {exact=false;break}
                    for data in clip.frames { digest.update(data:data) }
                    digest.update(data:clip.compressedMask)
                }
                if exact && digest.finalize().map({String(format:"%02x",$0)}).joined()==profile.sourceDigest { releaseProfile=profile }
            }
            if releaseProfile == nil { warn("release-pose 未使用：校準不符合實際素材或格式") }
        }
        func digest(_ ids: [String]) -> String? {
            var hash=SHA256()
            for id in ids {
                guard let clip=checked[id] else { return nil }
                for frame in clip.frames { hash.update(data:frame) }
                hash.update(data:clip.compressedMask)
            }
            return hash.finalize().map { String(format:"%02x",$0) }.joined()
        }
        var routes = [String:FlightRoute]()
        var routesValid = routeFormatValid && routeDeclarations.count <= 2
        if routesValid {
            for d in routeDeclarations {
                guard ["wind","wriggle"].contains(d.source), routes[d.source] == nil,
                      let origin=checked[d.source]?.spec, let flight=checked["flight"]?.spec, !flight.loop,
                      (1...12).contains(d.prefixFrames), d.prefixFrames < flight.frames,
                      !d.banks.isEmpty, d.banks.count <= 32, Set(d.banks).count == d.banks.count,
                      digest([d.source,"flight"]+d.banks) == d.sourceDigest else { routesValid=false;break }
                var phases = [(String,Int)]()
                for bank in d.banks {
                    guard bank.hasPrefix("flight-bridge-"), let spec=checked[bank]?.spec, !spec.loop, !spec.seated,
                          spec.fps==flight.fps, spec.width==flight.width, spec.height==flight.height,
                          spec.maskWidth==flight.maskWidth, spec.maskHeight==flight.maskHeight,
                          spec.frames % d.prefixFrames == 0 else { routesValid=false;break }
                    for i in stride(from:0,to:spec.frames,by:d.prefixFrames) { phases.append((bank,i)) }
                }
                guard routesValid, phases.count==origin.frames else { routesValid=false;break }
                routes[d.source]=FlightRoute(prefix:d.prefixFrames,phases:phases)
            }
        }
        if routesValid { flightRoutes=routes } else { warn("flightBridges 未使用：校準不符合實際素材或格式") }
        // macOS uses its duration-scaled contact clock. The exact measured speed
        // can come from the same metadata as the shared Windows/Linux engine.
        if let g=gaitMetadata, measuredSpeed==0 {
            let ids=["start","rightstart","walk","rightwalk","stop","rightstop"]
            let validClips=zip(ids,[24,24,18,18,18,18]).allSatisfy { id,count in
                guard let s=checked[id]?.spec else { return false }
                return s.frames==count && s.fps==15 && s.loop == (id=="walk" || id=="rightwalk")
            }
            func number(_ value: Any?) -> Double? {
                guard let n=value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
                return n.doubleValue
            }
            func side(_ key: String, speed:Double) -> Bool {
                guard let s=g[key] as? [String:Any] else {return false}
                for (name,count) in [("stride",9),("stop",11)] {
                    guard let seq=s[name] as? [Any], seq.count==count else {return false}
                    var prev=0.0
                    for (i,value) in seq.enumerated() {
                        guard let n=number(value), n>=prev, n<=speed*0.6, i != 0 || n==0 else {return false}
                        prev=n
                    }
                }
                return true
            }
            if validClips, number(g["version"]) == 1, let speed=number(g["speed"]),
               petValidWalkSpeed(speed,Int32(m.frameWidth)) != 0, side("left",speed:speed), side("right",speed:speed),
               digest(ids)==g["sourceDigest"] as? String {
                measuredSpeed=speed
            } else { warn("gaitContact 未使用：校準不符合實際素材或格式") }
        }
        snapshots = checked
        let first = try checked["idle"]!.decode()
        if let body = calibration {
            let valid = first.mask.withUnsafeBytes { bytes in
                petValidBody(body, Int32(m.frameWidth), Int32(m.frameHeight), m.footYFrac,
                             bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count,
                             Int32(m.maskWidth), Int32(m.maskHeight), Int32(m.alphaThreshold))
            }
            guard valid != 0 else { throw PackIssue("bodyScale 身高或待機參考點有誤") }
        }
        bodyScale = calibration ?? PetBodyScale()
        walkSourceSpeedPxPerSecond = measuredSpeed
        idle = first
        assetWarning = assetNotes.joined(separator:" · ")
        cache["idle"] = idle
        lruOrder = ["idle"]
    }

    private func touchLocked(_ id: String) {
        if let idx = lruOrder.firstIndex(of: id) { lruOrder.remove(at: idx) }
        lruOrder.append(id)
    }

    private func evictIfNeededLocked() {
        while cache.count > Self.usualLimit {
            if hasPoses && cache.count == Self.gaitSet.count && cache.keys.allSatisfy(Self.gaitSet.contains) {
                break
            }
            guard let victim = lruOrder.first(where: { !pinnedIDs.contains($0) }) else { break }
            cache.removeValue(forKey: victim)
            if let idx = lruOrder.firstIndex(of: victim) { lruOrder.remove(at: idx) }
        }
    }

    func setActiveClip(_ id: String) {
        lock.lock()
        pinnedIDs = ["idle", id]
        evictIfNeededLocked()
        lock.unlock()
    }

    // Each clip has at most one producer. A cold prefetch does not block a hit
    // for a different clip or the playback timer.
    private var loading = Set<String>()
    private var scheduled = Set<String>()
    private var generation = 0

    func clip(_ id: String) -> LoadedClip {
        fetch(id, background: nil)
    }

    private func fetch(_ id: String, background: Int?) -> LoadedClip {
        lock.lock()
        if let ticket = background {
            guard ticket == generation else { lock.unlock(); return idle }
            scheduled.remove(id)
            if loading.contains(id) { lock.unlock(); return idle }
        } else {
            while loading.contains(id) { lock.wait() }
        }
        if let hit = cache[id] {
            if lruOrder.last != id { touchLocked(id) }
            lock.unlock()
            return hit
        }
        guard !failed.contains(id), let item = snapshots[id] else {
            lock.unlock()
            return idle
        }
        loading.insert(id)
        lock.unlock()
        let decoded = autoreleasepool { try? item.decode() }
        lock.lock()
        defer { loading.remove(id); lock.broadcast(); lock.unlock() }
        guard let decoded else { failed.insert(id); return idle }
        if background == nil || background == generation || pinnedIDs.contains(id) {
            cache[id] = decoded
            touchLocked(id)
            evictIfNeededLocked()
        }
        return decoded
    }

    static func loadPackDialogue(_ url: URL) -> (String, SpeechPolicy) {
        guard let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? 0) <= 65536,
              let data = try? Data(contentsOf: url), data.count <= 65536,
              let object = try? JSONSerialization.jsonObject(with: data) else { return ("", SpeechPolicy()) }
        var policy = SpeechPolicy((object as? [String:Any])?["_delivery"])
        var rows: [String] = []
        func append(_ event: String, _ period: String, _ text: String, _ special: Any? = nil) {
            func fieldSafe(_ value: String) -> Bool {
                !value.isEmpty && !value.contains("|") && !value.contains(where: { $0.isNewline }) &&
                !value.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 })
            }
            guard fieldSafe(event), fieldSafe(text), text.utf8.count <= 96,
                  ["*", "morning", "day", "evening", "night"].contains(period) else { return }
            let line = "\(event)|\(period)|\(text)"
            if policy.enabled, let flag = special as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID(), flag.boolValue {
                policy.specialRows.insert(line)
            }
            rows.append(line)
        }
        func take(_ node: Any, event: String? = nil) {
            if let lines = node as? [Any] {
                for item in lines {
                    if let text = item as? String { append(event ?? "general", "*", text) }
                    else if let row = item as? [String: Any] {
                        append(event ?? (row["event"] as? String) ?? "general", row["period"] as? String ?? "*", row["text"] as? String ?? "", row["special"])
                    }
                }
            }
        }
        if let array = object as? [Any] { take(array) }
        else if let dict = object as? [String: Any] {
            if let lines = dict["lines"] { take(lines) }
            for (key, value) in dict where key != "lines" { take(value, event: key) }
        }
        return (rows.joined(separator: "\n"), rows.isEmpty ? SpeechPolicy() : policy)
    }

    func prefetch(_ id: String) {
        lock.lock()
        let enqueue = snapshots[id] != nil && cache[id] == nil && !failed.contains(id)
            && !loading.contains(id) && scheduled.insert(id).inserted
        let ticket = generation
        lock.unlock()
        if enqueue { prefetchQueue.async { [weak self] in _ = self?.fetch(id, background: ticket) } }
    }

    func trimCache() {
        lock.lock()
        generation &+= 1
        scheduled.removeAll()
        lruOrder.removeAll { !pinnedIDs.contains($0) }
        cache = cache.filter { pinnedIDs.contains($0.key) }
        lock.unlock()
    }
}
