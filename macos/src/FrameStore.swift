import AppKit

/// The canvas adapter owns pack/size invalidation. Pixel caches, decoder, and
/// trimming algorithms do not depend on view state or role-pack identifiers.
final class FrameStore {
    typealias Frame = FrameCache.Frame
    typealias FilteredImage = FilteredFrame
    typealias FilterGeometry = FrameFilterGeometry
    private weak var pack: PetPack?
    private var pixels = CGSize.zero
    private let cache = FrameCache()
    private let blendCache = BlendCache()
    static let limit = FrameCache.limit
    static let blendLimit = BlendCache.limit
    var bytes: Int { cache.bytes }
    var blendBytes: Int { blendCache.bytes }
    var hits: Int { cache.hits }
    var renders: Int { cache.renders }
    var rejected: Int { cache.rejected }
    func clear() {
        cache.clear(); blendCache.clear(); pack = nil
    }
    func clearBlend() { blendCache.clear() }
    func filtered(_ input: NSImage, geometry: FilterGeometry) -> FilteredImage? {
        blendCache.filtered(input, geometry: geometry)
    }
    func remember(_ input: NSImage, geometry: FilterGeometry, filtered: FilteredImage, cost: Int) {
        blendCache.remember(input, geometry: geometry, filtered: filtered, cost: cost)
    }

    static func policy(for spec: PackClipSpec, pixels: CGSize) -> CachePolicy {
        let walking = spec.id == "walk" || spec.id == "rightwalk"
        return CachePolicy(pinned: spec.id == "idle" || walking, compress: pixels.width > 340 && !walking)
    }

    func frame(_ sample: DisplaySample, pack: PetPack, pixels: CGSize, policy: CachePolicy? = nil,
               render: () -> Frame?) -> Frame? {
        if self.pack !== pack {
            clear(); self.pack = pack
        }
        self.pixels = pixels
        let key = FrameKey(clip: sample.clip.renderKey, index: sample.index, variant: sample.clip.variantID,
                           pixelWidth: Int(pixels.width.rounded()), pixelHeight: Int(pixels.height.rounded()))
        return cache.frame(key: key, policy: policy ?? Self.policy(for: sample.clip.spec, pixels: pixels), render: render)
    }

    static func sourceImage(_ sample: DisplaySample, pack: PetPack) -> CGImage? {
        guard let data = sample.clip.pngData(at: sample.index) ?? pack.frameData(sample.clip.spec.id, at: sample.index)
        else { return nil }
        return FrameDecoder.sourceImage(data)
    }
    static func nativeFrame(_ sample: DisplaySample, pack: PetPack, compact: Bool = false) -> CGImage? {
        guard let image = sourceImage(sample, pack: pack) else { return nil }
        return FrameDecoder.nativeFrame(image, width: sample.clip.spec.width, height: sample.clip.spec.height, compact: compact)
    }
    static func compactFrame(_ source: CGContext) -> Frame? { AlphaTrim.compactFrame(source) }
    static func insetImage(_ source: CGContext, padding: Int = 4) -> CGImage? { AlphaTrim.insetImage(source, padding: padding) }
}
