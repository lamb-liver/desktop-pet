import AppKit
import ImageIO

/// Native or prefiltered pixels for one bundled canvas. Only the main thread uses it.
final class FrameStore {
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

    private struct Key: Hashable {
        let clip: String
        let index: Int
        let variant: UUID?
        var walking: Bool { clip == "walk" || clip == "rightwalk" }
        var loops: Bool { clip == "idle" || walking }
    }
    // During crossfades keep the native filtered endpoints, before scaling
    // and opacity. They use a separate short-lived byte budget.
    typealias FilteredImage = (image: NSImage, inset: CGFloat)
    struct FilterGeometry: Equatable {
        let size: CGSize
        let backingScale: CGFloat
        let divisor: Int32
        var crop = false
    }
    private(set) var blendBytes = 0
    static let blendLimit = 8 * 1024 * 1024
    private var endpoints: [(input: NSImage, geometry: FilterGeometry, output: FilteredImage, cost: Int)] = []

    func filtered(_ input: NSImage, geometry: FilterGeometry) -> FilteredImage? {
        guard let index = endpoints.firstIndex(where: { $0.input === input && $0.geometry == geometry }) else { return nil }
        let hit = endpoints.remove(at: index)
        endpoints.append(hit)
        return hit.output
    }

    func remember(_ input: NSImage, geometry: FilterGeometry, filtered: FilteredImage, cost: Int) {
        guard cost >= 0 && cost <= Self.blendLimit else { return }
        if let duplicate = endpoints.firstIndex(where: { $0.input === input && $0.geometry == geometry }) {
            blendBytes -= endpoints.remove(at: duplicate).cost
        }
        while !endpoints.isEmpty && (endpoints.count >= 2 || blendBytes + cost > Self.blendLimit) {
            blendBytes -= endpoints.removeFirst().cost
        }
        endpoints.append((input, geometry, filtered, cost))
        blendBytes += cost
    }

    func clearBlend() {
        endpoints.removeAll()
        blendBytes = 0
    }

    private weak var pack: PetPack?
    private var pixels = CGSize.zero
    private var frames: [Key:Entry] = [:]
    private var transitions: [Key] = []
    private(set) var bytes = 0
    private(set) var hits = 0
    private(set) var renders = 0
    private(set) var rejected = 0
    private var lastDecoded: (Key, Frame)?
    static let limit = 36 * 1024 * 1024

    func clear() {
        clearBlend()
        frames.removeAll()
        lastDecoded = nil
        hits = 0; renders = 0; rejected = 0
        transitions.removeAll()
        bytes = 0
        pack = nil
    }

    func frame(_ sample: DisplaySample, pack: PetPack, pixels: CGSize,
               render: () -> Frame?) -> Frame? {
        if self.pack !== pack || self.pixels != pixels {
            clear()
            self.pack = pack
            self.pixels = pixels
        }
        let key = Key(clip: sample.clip.renderKey, index: sample.index, variant: sample.clip.variantID)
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
        // At 360 and 432 px the seven clips can exceed 36 MiB. Keep the
        // short walking loops directly displayable and pack the other pixels.
        let entry = Entry(frame, compress: pixels.width > 340 && !key.walking)
        let cost = entry.cost
        guard cost <= Self.limit else { rejected += 1; return frame }
        // Keep a stable subset when a full round trip exceeds the budget.
        // Never let a start/stop sequence flush the idle or walking loops.
        while bytes + cost > Self.limit,
              let victim = transitions.first(where: { key.loops || $0.clip != key.clip }) {
            remove(victim)
        }
        guard bytes + cost <= Self.limit else { rejected += 1; return frame }
        frames[key] = entry
        if !key.loops { transitions.append(key) }
        bytes += cost
        return frame
    }

    private func remove(_ key: Key) {
        if let old = frames.removeValue(forKey: key) { bytes -= old.cost }
        transitions.removeAll { $0 == key }
        if lastDecoded?.0 == key { lastDecoded = nil }
    }

    // Filter and scale the full image first. Keep a two-pixel border and copy
    // into independent storage: cropping a CGImage would retain the whole bitmap.
    static func compactFrame(_ source: CGContext) -> Frame? {
        guard let data = source.data, let space = source.colorSpace, source.bitsPerPixel == 32 else { return nil }
        let w = source.width, h = source.height
        var left = w, top = h, right = 0, bottom = 0
        for y in 0..<h {
            let row = data.advanced(by: y * source.bytesPerRow).assumingMemoryBound(to: UInt32.self)
            var x = 0
            while x < w && row[x] == 0 { x += 1 }
            if x == w { continue }
            left = min(left, x)
            x = w
            while row[x - 1] == 0 { x -= 1 }
            right = max(right, x)
            top = min(top, y)
            bottom = y + 1
        }
        guard right > left else { return source.makeImage().map { Frame(image: $0, x: 0, y: 0) } }
        left = max(0, left - 2)
        right = min(w, right + 2)
        top = max(0, top - 2)
        bottom = min(h, bottom + 2)
        let width = right - left, height = bottom - top
        guard let output = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                  bytesPerRow: (width * 4 + 63) & ~63, space: space, bitmapInfo: source.bitmapInfo.rawValue),
              let destination = output.data else { return nil }
        for y in 0..<height {
            memcpy(destination.advanced(by: y * output.bytesPerRow),
                   data.advanced(by: (top + y) * source.bytesPerRow + left * 4), width * 4)
        }
        return output.makeImage().map { Frame(image: $0, x: left, y: h - bottom) }
    }

    // Decode once into the caller's surface. Asking NSImage for a CGImage
    // here can keep a second full-size representation on the loaded clip.
    static func sourceImage(_ sample: DisplaySample, pack: PetPack) -> CGImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let data = sample.clip.frameOverrides[sample.index] ?? pack.frameData(sample.clip.spec.id, at: sample.index),
              let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, options)
    }

    static func nativeFrame(_ sample: DisplaySample, pack: PetPack, compact: Bool = false) -> CGImage? {
        return autoreleasepool {
            guard let input = sourceImage(sample, pack: pack),
                  input.width == sample.clip.spec.width, input.height == sample.clip.spec.height,
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: input.width, height: input.height,
                    bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
            else { return nil }
            context.setBlendMode(.copy)
            context.draw(input, in: CGRect(x:0,y:0,width:input.width,height:input.height))
            if compact, let result = insetImage(context, padding: 0) { return result }
            return context.makeImage()
        }
    }

    // Strip equal transparent margins so the layer can center the original pixels.
    // CGImage.cropping retains the full backing store. Copy only the kept columns.
    static func insetImage(_ source: CGContext, padding: Int = 4) -> CGImage? {
        guard let data = source.data, let space = source.colorSpace else { return nil }
        let width = source.width
        var inset = width / 2
        for y in 0..<source.height {
            let row = data.advanced(by: y * source.bytesPerRow).assumingMemoryBound(to: UInt32.self)
            var x = 0
            while x < inset && row[x] == 0 && row[width - 1 - x] == 0 { x += 1 }
            inset = x
            if inset == 0 { return nil }
        }
        // A 16-pixel multiple keeps BGRA rows aligned to 64 bytes.
        inset = max(0, inset - padding)
        inset -= inset % 8
        let kept = width - 2 * inset
        guard inset > 0, kept > 0,
              let output = CGContext(data: nil, width: kept, height: source.height,
                  bitsPerComponent: 8, bytesPerRow: kept * 4, space: space,
                  bitmapInfo: source.bitmapInfo.rawValue),
              let destination = output.data else { return nil }
        for y in 0..<source.height {
            memcpy(destination.advanced(by: y * output.bytesPerRow),
                   data.advanced(by: y * source.bytesPerRow + inset * 4), kept * 4)
        }
        return output.makeImage()
    }
}
