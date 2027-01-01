import AppKit
import ImageIO

enum FrameDecoder {
    static func sourceImage(_ data: Data) -> CGImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, options)
    }
    static func nativeFrame(_ input: CGImage, width: Int, height: Int, compact: Bool) -> CGImage? {
        autoreleasepool {
            guard input.width == width, input.height == height,
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
            else { return nil }
            context.setBlendMode(.copy)
            context.draw(input, in: CGRect(x: 0, y: 0, width: width, height: height))
            if compact, let result = AlphaTrim.insetImage(context, padding: 0) { return result }
            return context.makeImage()
        }
    }
}
