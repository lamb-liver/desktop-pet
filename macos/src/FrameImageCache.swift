import AppKit

/// Strictly bounded filtered image cache, independent of decoded frames and blend endpoints.
/// Keep input identity alive as long as a key exists so pointer reuse cannot collide.
final class FrameImageCache {
    private struct Key: Hashable {
        let identity: ObjectIdentifier
        let width, height, scale: CGFloat
        let divisor: Int32
        let crop: Bool
        init(_ input: NSImage, _ geometry: FrameStore.FilterGeometry) {
            identity = ObjectIdentifier(input)
            width = geometry.size.width; height = geometry.size.height
            scale = geometry.backingScale; divisor = geometry.divisor; crop = geometry.crop
        }
    }
    private struct Entry {
        let input: NSImage
        let value: FrameStore.FilteredImage
        let cost: Int
        var used: UInt64
    }
    struct Metrics { var hits = 0; var misses = 0; var inserts = 0; var evictions = 0; var rejected = 0 }
    private var cache: [Key: Entry] = [:]
    private var sequence: UInt64 = 0
    private(set) var metrics = Metrics()
    private(set) var bytes = 0
    var limit: Int = 8 * 1024 * 1024 {
        didSet { if oldValue != limit { trim(for: 0) } }
    }

    private func trim(for cost: Int, newEntry: Bool = false) {
        while bytes + cost > max(0, limit) || (newEntry && cache.count >= 96) {
            guard let key = cache.min(by: { $0.value.used < $1.value.used })?.key,
                  let victim = cache.removeValue(forKey: key) else { return }
            bytes -= victim.cost
            metrics.evictions += 1
        }
    }

    func get(_ image: NSImage, geometry: FrameStore.FilterGeometry) -> FrameStore.FilteredImage? {
        let key = Key(image, geometry)
        guard var found = cache[key] else { metrics.misses += 1; return nil }
        sequence &+= 1; found.used = sequence; cache[key] = found
        metrics.hits += 1
        return found.value
    }
    func put(_ image: NSImage, geometry: FrameStore.FilterGeometry, output: FrameStore.FilteredImage, cost: Int) {
        guard cost > 0, cost <= limit else { metrics.rejected += 1; return }
        let key = Key(image, geometry)
        if let old = cache.removeValue(forKey: key) { bytes -= old.cost }
        trim(for: cost, newEntry: true)
        sequence &+= 1
        cache[key] = Entry(input: image, value: output, cost: cost, used: sequence)
        bytes += cost
        metrics.inserts += 1
    }
    func clear() { cache.removeAll(); metrics = Metrics(); bytes = 0; sequence = 0 }
}
