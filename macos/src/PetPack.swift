import AppKit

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

/// Lazy stand-in for the old decoded `[NSImage]` array. Subscripting decodes one
/// PNG and keeps only a small LRU of full-resolution images.
struct ClipFrames: RandomAccessCollection {
    unowned let clip: LoadedClip
    var startIndex: Int { 0 }
    var endIndex: Int { clip.frameCount }
    subscript(index: Int) -> NSImage { clip.image(at: index) }
}

final class LoadedClip {
    let spec: PackClipSpec
    let mask: Data
    let renderKey: String
    let frameOverrides: [Int: Data]
    let variantID: UUID?
    private let png: [Data]
    private let baked: [NSImage]
    private let lock = NSLock()
    private var decoded: [Int: NSImage] = [:]
    private var order: [Int] = []
    private let keep = 8
    var frameCount: Int { baked.isEmpty ? png.count : baked.count }
    var images: ClipFrames { ClipFrames(clip: self) }

    init(spec: PackClipSpec, images: [NSImage], mask: Data, renderKey: String? = nil, frameOverrides: [Int:Data] = [:]) {
        self.spec = spec; self.baked = images; self.png = []; self.mask = mask
        self.renderKey = renderKey ?? spec.id; self.frameOverrides = frameOverrides
        variantID = frameOverrides.isEmpty ? nil : UUID()
    }
    convenience init(spec: PackClipSpec, images: ClipFrames, mask: Data, renderKey: String? = nil, frameOverrides: [Int:Data] = [:]) {
        self.init(spec: spec, images: Array(images), mask: mask, renderKey: renderKey, frameOverrides: frameOverrides)
    }
    init(spec: PackClipSpec, frames: [Data], mask: Data, renderKey: String? = nil, frameOverrides: [Int:Data] = [:]) {
        self.spec = spec; self.png = frames; self.baked = []; self.mask = mask
        self.renderKey = renderKey ?? spec.id; self.frameOverrides = frameOverrides
        variantID = frameOverrides.isEmpty ? nil : UUID()
    }

    func pngData(at index: Int) -> Data? {
        if let override = frameOverrides[index] { return override }
        return png.indices.contains(index) ? png[index] : nil
    }

    func image(at index: Int) -> NSImage {
        if baked.indices.contains(index) { return baked[index] }
        lock.lock()
        if let hit = decoded[index] {
            if order.last != index {
                if let at = order.firstIndex(of: index) { order.remove(at: at) }
                order.append(index)
            }
            lock.unlock()
            return hit
        }
        lock.unlock()
        let data = pngData(at: index) ?? Data()
        let image = NSImage(data: data) ?? NSImage(size: NSSize(width: spec.width, height: spec.height))
        lock.lock()
        decoded[index] = image
        order.append(index)
        while order.count > keep, let victim = order.first {
            order.removeFirst()
            if victim != index { decoded.removeValue(forKey: victim) }
        }
        lock.unlock()
        return image
    }

    func dropDecoded(except keepers: Set<Int> = []) {
        lock.lock()
        decoded = decoded.filter { keepers.contains($0.key) }
        order = order.filter { keepers.contains($0) }
        lock.unlock()
    }

    func alpha(frame: Int, x: CGFloat, y: CGFloat, flipped: Bool) -> UInt8 {
        guard frame >= 0, frame < spec.frames, frame < frameCount, x >= 0, y >= 0, x < 1, y < 1 else { return 0 }
        let column = Int(x * CGFloat(spec.maskWidth))
        let row = spec.maskHeight - 1 - Int(y * CGFloat(spec.maskHeight))
        let offset = (frame * spec.maskHeight + row) * spec.maskWidth + (flipped ? spec.maskWidth - 1 - column : column)
        return mask.indices.contains(offset) ? mask[offset] : 0
    }

    func opaque(frame: Int, normX: CGFloat, normYFromBottom: CGFloat, flippedX: Bool, threshold: UInt8) -> Bool {
        alpha(frame: frame, x: normX, y: normYFromBottom, flipped: flippedX) > threshold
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
    let packDialogue: [DialogueLine]
    let speech: SpeechPolicy
    let dialogueWarning: String
    let assetWarning: String
    private let library: ClipLibrary
    private let cache: ClipCache
    private let calibrations: Calibrations
    private var snapshots: [String: ClipSnapshot] { library.snapshots }
    var effectiveBytes: Int { library.compressedBytes }
    var effectivePixels: Int { library.pixels }
    var hasPoses: Bool { library.hasPoses }
    let externalGrab: Bool
    let builtInPoses: Bool

    // An uninterrupted round trip needs idle plus three clips per direction.
    // Custom packs and unrelated animation combinations keep the six-clip limit.
    static let gaitSet: Set<String> = ["idle","start","walk","stop","rightstart","rightwalk","rightstop"]
    var maxCachedClips: Int { cache.maximum }
    var cachedClipCount: Int { cache.cachedClipCount }
    func strictClip(_ id: String) -> LoadedClip? { cache.lookup(id) }
    func clip(_ id: String) -> LoadedClip { strictClip(id) ?? cache.idle }
    func setActiveClip(_ id: String) { cache.setActiveClip(id) }
    func prefetch(_ id: String) { cache.prefetch(id) }
    func trimCache() { cache.trimCache() }

    func frameData(_ id: String, at index: Int) -> Data? {
        guard let frames = snapshots[id]?.frames, frames.indices.contains(index) else { return nil }
        return frames[index]
    }

    func flightBridge(_ source: String, _ phase: Int) -> LoadedClip? {
        guard let route = calibrations.flightRoutes[source], route.phases.indices.contains(phase) else { return nil }
        let (bank, offset) = route.phases[phase]
        guard let snap = snapshots[bank], let bridge = strictClip(bank),
              let original = strictClip("flight") else { return nil }
        let raw = bridge.mask
        var mask = original.mask, data = [Int:Data]()
        var frames = (0..<original.frameCount).map { original.pngData(at: $0) ?? Data() }
        let stride = snap.spec.maskWidth * snap.spec.maskHeight
        for j in 0..<route.prefix {
            let bytes = snap.frames[offset+j]
            frames[j] = bytes
            data[j] = bytes
            mask.replaceSubrange(j*stride..<(j+1)*stride, with: raw[(offset+j)*stride..<(offset+j+1)*stride])
        }
        return LoadedClip(spec:original.spec, frames:frames, mask:mask, renderKey:"flight/phase/\(source)/\(phase)", frameOverrides:data)
    }
    func releasePose(_ clip: String, _ phase: Int) -> ReleasePoseOffset? { calibrations.releaseProfile?.pose(clip,phase) }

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
        return "伸懶腰第 \(first + 1)–\(last + 1) 格有 \(croppedFrames.count) 格觸頂，\(mode)。"
    }

    static func catalogInfo(at url: URL) -> (id: String?, name: String, version: String)? {
        PackLoader.catalogInfo(at: url)
    }

    static func loadPackDialogue(_ url: URL) -> ([DialogueLine], SpeechPolicy) {
        PackLoader.loadPackDialogue(url)
    }

    init(rootURL: URL, resources: URL? = PetRuntime.resources) throws {
        self.rootURL = rootURL
        let result = try PackLoader(rootURL: rootURL, resources: resources).load()
        let profile = result.profile
        manifest = result.manifest
        library = result.overlay.library
        calibrations = result.calibrations
        cache = result.cache
        walkSourceSpeedPxPerSecond = result.calibrations.measuredSpeed
        assetWarning = result.calibrations.warnings.joined(separator: " · ")
        bodyScale = profile.calibration ?? PetBodyScale()
        builtInPoses = result.overlay.stock && library.hasPoses
        externalGrab = !result.overlay.stock && (library.snapshots["wriggle"] != nil || library.snapshots["wind"] != nil)
        packDialogue = result.dialogue
        speech = result.speech
        dialogueWarning = result.dialogueWarning
        characterId = profile.id.flatMap { $0.isEmpty ? nil : $0 } ?? "dereqina"
        characterName = profile.name.isEmpty ? "德蕾琪娜" : profile.name
        characterVersion = profile.version
        hitZones = profile.hitZones
        characterZones = profile.characterZones
    }
}
