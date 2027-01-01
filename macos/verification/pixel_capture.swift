import AppKit
import Foundation

// Headless capture of the live pet renderer. Args: pack resources outDir
PetRuntime.defaults = UserDefaults(suiteName: "local.dereqina.pixel." + UUID().uuidString)!
PetRuntime.resources = URL(fileURLWithPath: CommandLine.arguments[2])
PetRuntime.systemReduceMotion = { false }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let packURL = URL(fileURLWithPath: CommandLine.arguments[1])
let outDir = URL(fileURLWithPath: CommandLine.arguments[3])
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let companion = Companion3D()
companion.pack = try PetPack(rootURL: packURL)
guard let screen = NSScreen.screens.last else { fputs("no display\n", stderr); exit(1) }
let panel = PetChromePanel(size: companion.panelSize, hasShadow: false)
companion.panel = panel
companion.view.companion = companion
panel.contentView = companion.view
companion.view.applyContext(companion.renderContext())

func writePNG(_ image: CGImage, to url: URL) {
    let rep = NSBitmapImageRep(cgImage: image)
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

func paint(scale: CGFloat, size: NSSize) -> CGImage {
    let w = Int((size.width * scale).rounded()), h = Int((size.height * scale).rounded())
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: scale, y: scale)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.current?.imageInterpolation = .high
    companion.view.paintFrame(CGRect(origin: .zero, size: size))
    NSGraphicsContext.restoreGraphicsState()
    return ctx.makeImage()!
}

let clips = ["idle", "walk", "greeting", "stretch"]
for width in [108, 144, 216] {
    companion.requestWidth(width)
    companion.adoptWidth(width)
    let size = PetSizes.size(width)
    panel.setContentSize(size)
    companion.view.frame = CGRect(origin: .zero, size: size)
    for clip in clips {
        guard companion.pack.hasClip(clip) else { continue }
        let loaded = companion.pack.clip(clip)
        companion.view.setFrameSample(DisplaySample(clip: loaded, index: 0, flipped: false))
        companion.view.layoutSubtreeIfNeeded()
        if let canvas = companion.view.subviews.compactMap({ $0 as? FrameCanvas }).first {
            canvas.updateLayer()
            if let raw = canvas.layer?.sublayers?.last?.contents {
                writePNG(raw as! CGImage, to: outDir.appendingPathComponent("canvas-\(clip)-\(width)-native.png"))
            }
        }
        for scale: CGFloat in [1, 2] {
            writePNG(paint(scale: scale, size: size),
                     to: outDir.appendingPathComponent("paint-\(clip)-\(width)-\(Int(scale))x.png"))
        }
    }
}
print("captured", outDir.path)
