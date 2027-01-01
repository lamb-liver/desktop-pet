import AppKit

struct FrameKey: Hashable {
    let clip: String
    let index: Int
    let variant: UUID?
    var pixelWidth: Int = 0
    var pixelHeight: Int = 0
}
struct CachePolicy {
    let pinned: Bool
    let compress: Bool
}

/// Strict byte admission for rendered frames; caller chooses pinning and compression.
final class FrameCache {
    struct Frame {
        let image: CGImage
        // Coordinates in the full, unmirrored bitmap, measured from the lower left.
        let x, y: Int
        var cost: Int { image.bytesPerRow * image.height }
    }

    private struct PixelFormat {
        let colorSpace: CGColorSpace
        let bitmapInfo: CGBitmapInfo
        let bitsPerComponent, bitsPerPixel: Int
        let interpolate: Bool
        let intent: CGColorRenderingIntent
        init?(_ image: CGImage) {
            guard let colorSpace = image.colorSpace, image.decode == nil else { return nil }
            self.colorSpace = colorSpace
            bitmapInfo = image.bitmapInfo
            bitsPerComponent = image.bitsPerComponent
            bitsPerPixel = image.bitsPerPixel
            interpolate = image.shouldInterpolate
            intent = image.renderingIntent
        }
    }

    private enum Entry {
        case direct(Frame)
        case packed(NSData, width: Int, height: Int, stride: Int, x: Int, y: Int, format: PixelFormat)

        init(_ frame: Frame, compress: Bool) {
            let image = frame.image
            if compress, let format = PixelFormat(image),
               let source = image.dataProvider?.data, CFDataGetLength(source) == frame.cost,
               let data = try? (source as NSData).compressed(using: .lz4), data.length < frame.cost {
                self = .packed(data, width: image.width, height: image.height,
                               stride: image.bytesPerRow, x: frame.x, y: frame.y, format: format)
            } else {
                self = .direct(frame)
            }
        }

        var cost: Int {
            switch self {
            case .direct(let frame): return frame.cost
            case .packed(let data, _, _, _, _, _, _): return data.length
            }
        }

        func load() -> Frame? {
            switch self {
            case .direct(let frame): return frame
            case let .packed(data, w, h, stride, x, y, format):
                guard let raw = try? data.decompressed(using: .lz4), raw.length == stride * h,
                      let provider = CGDataProvider(data: raw as CFData),
                      let image = CGImage(width: w, height: h, bitsPerComponent: format.bitsPerComponent, bitsPerPixel: format.bitsPerPixel,
                          bytesPerRow: stride, space: format.colorSpace, bitmapInfo: format.bitmapInfo,
                          provider: provider, decode: nil, shouldInterpolate: format.interpolate, intent: format.intent)
                else { return nil }
                return Frame(image: image, x: x, y: y)
            }
        }
    }

    private var frames: [FrameKey:Entry] = [:]
    private var transitions: [FrameKey] = []
    private(set) var bytes = 0
    private(set) var hits = 0
    private(set) var renders = 0
    private(set) var rejected = 0
    private var lastDecoded: (FrameKey, Frame)?
    static let limit = 64 * 1024 * 1024

    func clear() {
        frames.removeAll()
        lastDecoded = nil
        hits = 0; renders = 0; rejected = 0
        transitions.removeAll()
        bytes = 0
    }

    func frame(key: FrameKey, policy: CachePolicy, render: () -> Frame?) -> Frame? {
        if let recent = lastDecoded, recent.0 == key { hits += 1; return recent.1 }
        if let hit = frames[key] {
            if let decoded = hit.load() {
                hits += 1
                if case .packed = hit { lastDecoded = (key, decoded) }
                return decoded
            }
            // A damaged compressed entry must not cause repeated decode failures.
            remove(key)
        }
        renders += 1
        guard let frame = render() else { return nil }
        // Display-size frames share a 64 MiB budget. Keep short walking loops
        // directly displayable and pack the other pixels.
        let entry = Entry(frame, compress: policy.compress)
        let cost = entry.cost
        guard cost <= Self.limit else { rejected += 1; return frame }
        // Keep a stable subset when a full round trip exceeds the budget.
        // Never let a start/stop sequence flush the idle or walking loops.
        while bytes + cost > Self.limit,
              let victim = transitions.first(where: { policy.pinned || $0.clip != key.clip }) {
            remove(victim)
        }
        guard bytes + cost <= Self.limit else { rejected += 1; return frame }
        frames[key] = entry
        if !policy.pinned { transitions.append(key) }
        bytes += cost
        return frame
    }

    private func remove(_ key: FrameKey) {
        if let old = frames.removeValue(forKey: key) { bytes -= old.cost }
        transitions.removeAll { $0 == key }
        if lastDecoded?.0 == key { lastDecoded = nil }
    }

}
