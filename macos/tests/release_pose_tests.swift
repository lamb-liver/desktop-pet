import AppKit
import CoreGraphics

@main struct ReleaseTests {
    static func main() {
        let w=144,h=156,info=CGBitmapInfo.byteOrder32Big.rawValue|CGImageAlphaInfo.premultipliedLast.rawValue
        let space=CGColorSpace(name:CGColorSpace.sRGB)!
        var a=[UInt8](repeating:0,count:w*h*4)
        for y in 40..<60 { for x in 50..<70 {
            a[(y*w+x)*4]=255;a[(y*w+x)*4+3]=255
        }}
        let cg=CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,
                       space:space,bitmapInfo:CGBitmapInfo(rawValue:info),
                       provider:CGDataProvider(data:Data(a) as CFData)!,decode:nil,shouldInterpolate:false,intent:.defaultIntent)!
        let im=NSImage(cgImage:cg,size:NSSize(width:w,height:h))
        let p=ReleasePoseOffset([0.05,-0.04,0.05,-0.04,0.05,-0.04,0.05,-0.04])!
        let shifted=p.warped(im,strength:1)!
        func centroid(_ image:NSImage)->(Double,Double) {
            let g=image.cgImage(forProposedRect:nil,context:nil,hints:nil)!
            var bytes=[UInt8](repeating:0,count:w*h*4)
            bytes.withUnsafeMutableBytes { ptr in
                let ctx=CGContext(data:ptr.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:space,bitmapInfo:info)!
                ctx.setBlendMode(.copy);ctx.draw(g,in:CGRect(x:0,y:0,width:w,height:h))
            }
            var sx=0.0, sy=0.0, s=0.0
            for y in 0..<h { for x in 0..<w {
                let q=Double(bytes[(y*w+x)*4+3])
                sx += Double(x)*q; sy += Double(y)*q; s+=q
            }}
            return(sx/s,sy/s)
        }
        let from=centroid(im),to=centroid(shifted)
        precondition(abs(to.0-from.0-7.2)<0.2 && abs(to.1-from.1+6.24)<0.2,"release direction mismatch \(from) -> \(to)")
        precondition(ReleasePoseOffset.strength(0)==1 && ReleasePoseOffset.strength(0.20)==0)
        precondition(ReleasePoseOffset([1,0,0,0,0,0,0,0])==nil)
        print("PASS release warp direction, bounded calibration and exact 200 ms fade")
    }
}
