import AppKit
import CoreGraphics

// Precomputed from the approved 144 px poses. Never mix two silhouettes.
struct ReleasePoseOffset: Equatable {
    let bands: [Double]
    init?(_ bands: [Double]) {
        guard bands.count == 8, bands.enumerated().allSatisfy({ i,v in
            v.isFinite && abs(v) <= (i % 2 == 0 ? 0.084 : 0.06)
        }) else { return nil }
        self.bands = bands
    }
    static func strength(_ time: Double) -> Double {
        if time>=0.20-1e-9 { return 0 }
        let t = min(1,max(0,time/0.20))
        return 1-t*t*(3-2*t)
    }
    func inverse(_ x: Double, _ yUp: Double, _ weight: Double) -> (Double,Double) {
        let knots=[0.21,0.42,0.63,0.83], y=1-yUp
        var k=0
        while k<2 && y>knots[k+1] { k+=1 }
        let t=min(1,max(0,(y-knots[k])/(knots[k+1]-knots[k])))
        return (x-weight*(bands[k*2]+t*(bands[(k+1)*2]-bands[k*2])),
                yUp+weight*(bands[k*2+1]+t*(bands[(k+1)*2+1]-bands[k*2+1])))
    }
    // Warp one premultiplied sprite in its own source coordinates. This is
    // release-only, so existing normal and fast-path rendering stay untouched.
    func warped(_ image: NSImage, strength: Double) -> NSImage? {
        guard strength>0, let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil),
              let space=CGColorSpace(name:CGColorSpace.sRGB) else { return nil }
        let w=cg.width,h=cg.height,row=w*4
        guard w>0,h>0,w<=1024,h<=1024 else { return nil }
        let info=CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        var input=[UInt8](repeating:0,count:row*h)
        let decoded=input.withUnsafeMutableBytes { ptr -> Bool in
            guard let ctx=CGContext(data:ptr.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:row,space:space,bitmapInfo:info) else { return false }
            ctx.setBlendMode(.copy)
            ctx.draw(cg,in:CGRect(x:0,y:0,width:w,height:h))
            return true
        }
        guard decoded else { return nil }
        var output=[UInt8](repeating:0,count:row*h)
        for y in 0..<h {
            let ny=1-(Double(y)+0.5)/Double(h)
            let (dx,oy)=inverse(0,ny,strength)
            if oy<0 || oy>=1 { continue }
            let sy=(1-oy)*Double(h)-0.5
            let y0=max(0,min(h-1,Int(floor(sy)))), y1=min(h-1,y0+1)
            let fy=min(1,max(0,sy-Double(y0)))
            for x in 0..<w {
                let ox=(Double(x)+0.5)/Double(w)+dx
                if ox<0 || ox>=1 { continue }
                let sx=ox*Double(w)-0.5
                let x0=max(0,min(w-1,Int(floor(sx)))),x1=min(w-1,x0+1)
                let fx=min(1,max(0,sx-Double(x0)))
                let a=y0*row+x0*4,b=y0*row+x1*4,c=y1*row+x0*4,d=y1*row+x1*4
                if (input[a+3]|input[b+3]|input[c+3]|input[d+3])==0 { continue }
                let i=y*row+x*4
                for k in 0..<4 {
                    let top=Double(input[a+k])*(1-fx)+Double(input[b+k])*fx
                    let bottom=Double(input[c+k])*(1-fx)+Double(input[d+k])*fx
                    output[i+k]=UInt8(min(255,max(0,(top*(1-fy)+bottom*fy).rounded())))
                }
            }
        }
        guard let provider=CGDataProvider(data:Data(output) as CFData),
              let warped=CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:row,space:space,
                                 bitmapInfo:CGBitmapInfo(rawValue:info),provider:provider,decode:nil,shouldInterpolate:true,intent:.defaultIntent)
        else { return nil }
        return NSImage(cgImage:warped,size:image.size)
    }
}
struct ReleasePoseProfile: Decodable {
    let version: Int
    let sourceDigest: String
    let wriggle: [[Double]?]
    let wind: [[Double]?]
    var valid: Bool {
        ((version==1 && wriggle.count==24 && wind.count==240) ||
         (version==2 && (1...1200).contains(wriggle.count+wind.count) && wriggle.count<=600 && wind.count<=600)) &&
        (wriggle+wind).allSatisfy { $0 == nil || ReleasePoseOffset($0!) != nil }
    }
    func pose(_ clip: String, _ phase: Int) -> ReleasePoseOffset? {
        let rows: [[Double]?]
        if clip=="wriggle" { rows=wriggle } else if clip=="wind" { rows=wind } else { return nil }
        guard rows.indices.contains(phase), let bands=rows[phase] else { return nil }
        return ReleasePoseOffset(bands)
    }
}
