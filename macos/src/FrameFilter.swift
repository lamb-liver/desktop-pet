import AppKit
import Accelerate

/// Pixels only: no controller, view, or display-state reads.
enum FrameFilter {
    private static let sRGBSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    static func downsample(_ input: NSImage, source: CGImage, size: CGSize) -> FrameStore.FilteredImage {
        let w = Int(size.width), h = Int(size.height)
        guard w > 0, h > 0,
              let surface = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: 4*w, space: sRGBSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (input, 0) }
        surface.interpolationQuality = .high
        surface.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let scaled = surface.makeImage() else { return (input, 0) }
        return (NSImage(cgImage: scaled, size: size), 0)
    }

    static func sharpen(_ input: NSImage, source: CGImage, expected: (width: Int, height: Int),
                        size: CGSize, divisor: Int32, crop: Bool) -> FrameStore.FilteredImage {
        let w = source.width, h = source.height, row = 4*w
        guard w == expected.width, h == expected.height else { return (input, 0) }
        let flags = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        func context() -> CGContext? {
            CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:row,
                      space:sRGBSpace,bitmapInfo:flags)
        }
        guard let a = context(), let b = context(), let src = a.data, let dst = b.data else { return (input, 0) }
        a.draw(source,in:CGRect(x:0,y:0,width:w,height:h))
        var from = vImage_Buffer(data:src,height:UInt(h),width:UInt(w),rowBytes:row)
        var to = vImage_Buffer(data:dst,height:UInt(h),width:UInt(w),rowBytes:row)
        let kernel: [Int16] = [0,-1,0,-1,Int16(divisor+4),-1,0,-1,0]
        guard vImageConvolve_ARGB8888(&from,&to,nil,0,0,kernel,3,3,divisor,nil,vImage_Flags(kvImageEdgeExtend)) == kvImageNoError else { return (input, 0) }
        // A/R/G/B bytes. Never convolve colour against transparent pixels.
        // Limit edge contrast to avoid bright fringes on hair, hands and trim.
        let before = src.assumingMemoryBound(to:UInt8.self)
        let after = dst.assumingMemoryBound(to:UInt8.self)
        for y in 0..<h {
            let rowBase = y * row
            let edgeRow = y == 0 || y == h - 1
            for x in 0..<w {
                let offset = rowBase + x * 4
                let aVal = before[offset]
                if aVal == 0 {
                    after[offset] = 0; after[offset+1] = 0; after[offset+2] = 0; after[offset+3] = 0
                    continue
                }
                if aVal != 255 || edgeRow || x == 0 || x == w - 1 ||
                    before[offset - row] != 255 || before[offset + row] != 255 ||
                    before[offset - 4] != 255 || before[offset + 4] != 255 {
                    after[offset] = aVal
                    after[offset+1] = before[offset+1]
                    after[offset+2] = before[offset+2]
                    after[offset+3] = before[offset+3]
                } else {
                    after[offset] = 255
                    let c1 = Int(before[offset+1]); after[offset+1] = UInt8(max(c1 - 20, min(c1 + 20, Int(after[offset+1]))))
                    let c2 = Int(before[offset+2]); after[offset+2] = UInt8(max(c2 - 20, min(c2 + 20, Int(after[offset+2]))))
                    let c3 = Int(before[offset+3]); after[offset+3] = UInt8(max(c3 - 20, min(c3 + 20, Int(after[offset+3]))))
                }
            }
        }
        // At 1.25× and 1.5×, eight native columns map to whole pixels
        // on Retina. Keep the full source for high-quality downsampling.
        let output: FrameStore.FilteredImage
        if crop,
           let cropped = FrameStore.insetImage(b) {
            let inset = CGFloat(w - cropped.width) * size.width / CGFloat(2 * w)
            output = (NSImage(cgImage: cropped, size: .zero), inset)
        } else {
            guard let filtered = b.makeImage() else { return (input, 0) }
            output = (NSImage(cgImage: filtered, size: input.size), 0)
        }
        return output
    }
}
