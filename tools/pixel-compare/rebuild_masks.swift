import Foundation
import CoreGraphics
import ImageIO
import zlib

func fail(_ message: String) -> Never { fputs(message + "\n", stderr); exit(1) }

guard CommandLine.arguments.count == 2 else { fail("usage: rebuild_masks packRoot") }
let root = URL(fileURLWithPath: CommandLine.arguments[1])
let man = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("manifest.json"))) as! [String: Any]
let mw = man["maskWidth"] as! Int, mh = man["maskHeight"] as! Int
let fw = man["frameWidth"] as! Int, fh = man["frameHeight"] as! Int

func deflate(_ data: Data) -> Data {
    var dest = Data(count: data.count + 64)
    var destLen = uLongf(dest.count)
    let status = data.withUnsafeBytes { src in
        dest.withUnsafeMutableBytes { out in
            compress2(out.bindMemory(to: Bytef.self).baseAddress, &destLen,
                      src.bindMemory(to: Bytef.self).baseAddress, uLong(data.count), 9)
        }
    }
    guard status == Z_OK else { fail("deflate failed") }
    dest.count = Int(destLen)
    // Pack masks are raw deflate without zlib header.
    var stream = z_stream()
    var raw = Data(count: data.count + 64)
    var rawLen = 0
    data.withUnsafeBytes { src in
        raw.withUnsafeMutableBytes { out in
            stream.next_in = UnsafeMutablePointer(mutating: src.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(data.count)
            stream.next_out = out.bindMemory(to: Bytef.self).baseAddress
            stream.avail_out = uInt(out.count)
            deflateInit2_(&stream, 9, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
            deflate(&stream, Z_FINISH)
            rawLen = Int(stream.total_out)
            deflateEnd(&stream)
        }
    }
    raw.count = rawLen
    return raw
}

func maskPlane(_ url: URL) -> Data {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          image.width == fw, image.height == fh,
          let ctx = CGContext(data: nil, width: fw, height: fh, bitsPerComponent: 8, bytesPerRow: fw * 4,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let ptr = ctx.data else { fail("png " + url.lastPathComponent) }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: fw, height: fh))
    let px = ptr.assumingMemoryBound(to: UInt8.self)
    var plane = Data(count: mw * mh)
    plane.withUnsafeMutableBytes { out in
        let dst = out.bindMemory(to: UInt8.self)
        for y in 0..<mh {
            for x in 0..<mw {
                var peak: UInt8 = 0
                for oy in 0..<2 {
                    for ox in 0..<2 {
                        let sx = min(fw - 1, x * fw / mw + ox)
                        let sy = min(fh - 1, y * fh / mh + oy)
                        peak = max(peak, px[(sy * fw + sx) * 4 + 3])
                    }
                }
                dst[y * mw + x] = peak
            }
        }
    }
    return plane
}

for clip in man["clips"] as! [[String: Any]] {
    var raw = Data()
    for file in clip["frameFiles"] as! [String] {
        raw.append(maskPlane(root.appendingPathComponent(file)))
    }
    let maskFile = clip["maskFile"] as! String
    try deflate(raw).write(to: root.appendingPathComponent(maskFile))
    print("mask", clip["id"] as! String, raw.count)
}
