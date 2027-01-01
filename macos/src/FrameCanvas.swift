import AppKit
import QuartzCore

// This child only draws. Mouse events and accessibility stay on the pet view.
final class FrameCanvas: NSView {
    let store = FrameStore()
    private let sprite = makeLayer()
    private let shadeLayer = makeLayer()
    private var shadowKey: [CGFloat] = []

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
    override var wantsUpdateLayer: Bool { true }

    private static func makeLayer() -> CALayer {
        let layer = CALayer()
        let keys = ["contents", "opacity", "transform", "position", "bounds", "contentsScale"]
        layer.actions = Dictionary(uniqueKeysWithValues: keys.map { ($0, NSNull() as CAAction) })
        layer.magnificationFilter = .linear
        layer.minificationFilter = .linear
        return layer
    }

    func clearFrames() {
        store.clear()
        shadowKey = []
    }

    private func bitmap(_ bounds: CGRect, scale: CGFloat, _ draw: () -> Void) -> CGContext? {
        let pixelsWide = Int((bounds.width * scale).rounded())
        let pixelsHigh = Int((bounds.height * scale).rounded())
        guard pixelsWide > 0, pixelsHigh > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixelsWide, height: pixelsHigh,
                bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.current?.imageInterpolation = .high
        draw()
        return context
    }

    override func updateLayer() {
        guard let view = superview as? Pet3DView, let parent = layer, let window else { return }
        let scale = window.backingScaleFactor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if sprite.superlayer !== parent {
            parent.addSublayer(shadeLayer)
            parent.addSublayer(sprite)
        }
        if sprite.contentsScale != scale || shadeLayer.bounds != bounds {
            sprite.contentsGravity = .center
            for child in [shadeLayer, sprite] {
                child.bounds = bounds
                child.position = CGPoint(x: bounds.midX, y: bounds.midY)
                child.contentsScale = scale
            }
            // Keep the previous bitmap on screen while the new device size is built.
            store.clearBlend()
            shadowKey = []
        }

        guard view.currentImage != nil else {
            shadeLayer.contents = nil
            sprite.contents = nil
            shadowKey = []
            return
        }
        autoreleasepool {
            if let frame = directFrame(view, scale: scale) {
                var keep = Set<Int>()
                if let sample = view.sample { keep.insert(sample.index); sample.clip.dropDecoded(except: keep) }
                if let previous = view.previousSample { previous.clip.dropDecoded(except: [previous.index]) }
                let key = [view.shadowYFrac, view.shadowAlpha, view.shadowWidthScale, view.shadowHeightScale, view.shadowXFrac, view.shadowBodyWidth, view.shadowBodyHeight]
                if key != shadowKey {
                    shadeLayer.contents = bitmap(bounds, scale: scale) { view.drawContactShadow() }?.makeImage()
                    shadowKey = key
                }
                let width = CGFloat(frame.image.width) / scale
                let height = CGFloat(frame.image.height) / scale
                let x = CGFloat(frame.x) / scale
                let origin = view.flipX ? bounds.width - x - width : x
                sprite.bounds = CGRect(x: 0, y: 0, width: width, height: height)
                sprite.position = CGPoint(x: origin + width / 2, y: CGFloat(frame.y) / scale + height / 2)
                let transform = view.flipX ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity
                if !CATransform3DEqualToTransform(sprite.transform, transform) { sprite.transform = transform }
                if sprite.contents as AnyObject? !== frame.image { sprite.contents = frame.image }
            } else {
                // Blends and effects already include the shadow. Swap both layers atomically.
                guard let frame = bitmap(bounds, scale: scale, { view.paintFrame(bounds) })?.makeImage() else { return }
                shadeLayer.contents = nil
                shadowKey = []
                sprite.bounds = bounds
                sprite.position = CGPoint(x: bounds.midX, y: bounds.midY)
                sprite.transform = CATransform3DIdentity
                sprite.contents = frame
            }
        }
    }

    private func directFrame(_ view: Pet3DView, scale: CGFloat) -> FrameStore.Frame? {
        guard scale == 1 || scale == 2, let (sample, pack) = view.uprightSample else { return nil }
        let spec = sample.clip.spec
        let native = bounds.width*2 == CGFloat(spec.width) && bounds.height*2 == CGFloat(spec.height)
        if !PetPack.gaitSet.contains(spec.id) && !spec.loop {
            // One-shot poses do not compete with recurring clips; pack-declared loops such as perch may cache.
            guard native, scale == 2,
                  let image = FrameStore.nativeFrame(sample, pack: pack) else { return nil }
            return FrameStore.Frame(image: image, x: 0, y: 0)
        }
        let pixels = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        return store.frame(sample, pack: pack, pixels: pixels, policy: FrameStore.policy(for: spec, pixels: pixels)) {
            let image = sample.clip.images[sample.index]
            if native && scale == 2 {
                guard let decoded = FrameStore.nativeFrame(sample, pack: pack, compact: true) else { return nil }
                return FrameStore.Frame(image: decoded, x: (spec.width - decoded.width) / 2, y: 0)
            }
            guard let surface = bitmap(bounds, scale: scale, {
                if native {
                    image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1)
                } else {
                    view.drawFramed(image, flipped: false, alpha: 1)
                }
            }) else { return nil }
            return FrameStore.compactFrame(surface)
        }
    }
}
