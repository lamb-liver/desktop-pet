import AppKit

enum AlphaTrim {
    // Filter and scale the full image first. Keep a two-pixel border and copy
    // into independent storage: cropping a CGImage would retain the whole bitmap.
    static func compactFrame(_ source: CGContext) -> FrameCache.Frame? {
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
        guard right > left else { return source.makeImage().map { FrameCache.Frame(image: $0, x: 0, y: 0) } }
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
        return output.makeImage().map { FrameCache.Frame(image: $0, x: left, y: h - bottom) }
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
