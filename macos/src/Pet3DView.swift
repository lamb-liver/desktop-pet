import AppKit
import QuartzCore

// A single index identifies the displayed PNG and its alpha plane. Keeping the
// previous plane makes hit testing independent of eviction and prefetch timing.
struct DisplaySample: Equatable {
    let clip: LoadedClip
    let index: Int
    let flipped: Bool

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.clip === rhs.clip && lhs.index == rhs.index && lhs.flipped == rhs.flipped }

    func alpha(x: CGFloat, y: CGFloat) -> CGFloat {
        let s = clip.spec
        guard x >= 0, y >= 0, x < 1, y < 1 else { return 0 }
        let col = Int(x * CGFloat(s.maskWidth))
        let row = s.maskHeight - 1 - Int(y * CGFloat(s.maskHeight))
        let offset = (index * s.maskHeight + row) * s.maskWidth + (flipped ? s.maskWidth - 1 - col : col)
        return CGFloat(clip.mask[offset]) / 255
    }

    // Sparse silhouette comparison at a transition, never on the steady-state tick.
    func difference(from old: DisplaySample, threshold: UInt8) -> Double {
        let s = clip.spec
        guard s.maskWidth == old.clip.spec.maskWidth, s.maskHeight == old.clip.spec.maskHeight else { return 1 }
        let w = s.maskWidth, h = s.maskHeight
        return clip.mask.withUnsafeBytes { (a: UnsafeRawBufferPointer) in
            old.clip.mask.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
                var union = 0, diff = 0
                let step = max(1, min(w,h) / 72)
                for y in stride(from: 0, to: h, by: step) {
                    let here = (index * h + y) * w, there = (old.index * h + y) * w
                    for x in stride(from: 0, to: w, by: step) {
                        let p = a[here+x] > threshold
                        let q = b[there + (flipped == old.flipped ? x : w-1-x)] > threshold
                        if p || q { union += 1 }
                        if p != q { diff += 1 }
                    }
                }
                return Double(diff) / Double(max(1,union))
            }
        }
    }
}

// The weak view owner exposes only rendering facts and input commands. Window
// placement, the desktop state machine and grab physics stay on the controller.
protocol PetViewOwner: AnyObject {
    func renderContext() -> RenderContext
    var widthPt: Int { get }
    var canOpenPetMenu: Bool { get }
    func toggleHideShow()
    func toggleLockClickThrough()
    func requestWidth(_ width: Int)
    func doGreeting()
    func quitApp()
    func openPetMenu(event: NSEvent?, anchor: NSView?)
    @discardableResult func updateHit(at cursor: CGPoint, buttons: Int?) -> Bool
    func acceptsPointer(at cursor: CGPoint) -> Bool
    func grab(_ point: CGPoint, clicks: Int?)
    func drag(_ point: CGPoint)
    func release(clicks: Int, at point: CGPoint)
}

struct RenderContext: Equatable {
    var attached = false
    var pack: PetPack?
    var bodySize: CGSize?
    var rightAnchor = CGPoint(x: 0.5, y: 0.032)
    var leftAnchor = CGPoint(x: 0.5, y: 0.032)
    var clearance: CGFloat?
    var seated = false
    var walkSpeed = 0.0
    var dragged = false
    var grip: CGPoint?
    var reduceMotion = false

    static func == (a: Self, b: Self) -> Bool {
        a.attached == b.attached && a.pack === b.pack && a.bodySize == b.bodySize &&
        a.rightAnchor == b.rightAnchor && a.leftAnchor == b.leftAnchor &&
        a.clearance == b.clearance && a.seated == b.seated && a.walkSpeed == b.walkSpeed &&
        a.dragged == b.dragged && a.grip == b.grip && a.reduceMotion == b.reduceMotion
    }
}

extension Companion3D: PetViewOwner {
    private func shadowAnchor(flipped: Bool) -> CGPoint {
        guard let pack else { return CGPoint(x: 0.5, y: 0.032) }
        let y = CGFloat(seat != nil ? pack.manifest.seatYFrac : pack.manifest.footYFrac)
        guard pack.bodyScale.heightCm > 0 else { return CGPoint(x: 0.5, y: y) }
        let x = seat != nil ? CGFloat(pack.manifest.sitXFrac) : (flipped ? 1-headXFrac : headXFrac)
        return CGPoint(x: x, y: y)
    }
    func renderContext() -> RenderContext {
        let size = pack == nil ? nil : CGSize(width: anatomyWidth, height: anatomyHeight)
        let clearance: CGFloat? = pack == nil ? nil : screen.map { max(0, position.y - floorOrigin(in: $0.visibleFrame)) }
        return RenderContext(attached: true, pack: pack, bodySize: size, rightAnchor: shadowAnchor(flipped: false),
                             leftAnchor: shadowAnchor(flipped: true), clearance: clearance,
                             seated: seat != nil, walkSpeed: walkSpeed, dragged: dragged,
                             grip: pack?.externalGrab == true ? sway.grip : nil, reduceMotion: reduceMotionEnabled)
    }
    func refreshRenderContext() { view.applyContext(renderContext()) }
}

// One sample owns the image and mirror direction. The fallback is only for
// callers that supply an image without pack alpha data.
struct FramePresentation: Equatable {
    var sample: DisplaySample?
    var legacyImage: NSImage?
    var legacyFlipped = false
    var image: NSImage? { sample.map { $0.clip.images[$0.index] } ?? legacyImage }
    var flipped: Bool {
        get { sample?.flipped ?? legacyFlipped }
        set {
            if let sample { self.sample = DisplaySample(clip: sample.clip, index: sample.index, flipped: newValue) }
            legacyFlipped = newValue
        }
    }
    mutating func setImage(_ input: NSImage?) {
        if image === input { return }
        legacyFlipped = flipped
        sample = nil
        legacyImage = input
    }
    mutating func setSample(_ value: DisplaySample?) {
        if let value { legacyFlipped = value.flipped }
        sample = value
        legacyImage = nil
    }
    static func == (a: Self, b: Self) -> Bool {
        a.sample == b.sample && a.legacyImage === b.legacyImage && a.flipped == b.flipped
    }
}

enum RenderGuide: Equatable { case hidden, shelf, sill(CGRect) }
struct RenderState: Equatable {
    var current = FramePresentation()
    var previous = FramePresentation()
    var crossfade: CGFloat = 1
    var releasePose: ReleasePoseOffset?
    var releaseStrength: Double = 0
    var sillGuide: CGRect?
    var insideShelf = false
    var guide: RenderGuide { sillGuide.map(RenderGuide.sill) ?? (insideShelf ? .shelf : .hidden) }
    var emote: EmoteParticle?
    var squashX: CGFloat = 1
    var squashY: CGFloat = 1
    var tilt: CGFloat = 0
    var shadowWidth: CGFloat = 1
    var shadowHeight: CGFloat = 1
    var context = RenderContext()
}

final class Pet3DView: NSView {
    private(set) var renderState = RenderState()
    private var renderUpdateDepth = 0
    private var renderDirty = false
    private(set) var renderRevision = 0
    private func change(_ update: (inout RenderState) -> Void) {
        var next = renderState
        update(&next)
        apply(next)
    }
    func apply(_ next: RenderState) {
        guard next != renderState else { return }
        let oldPack = renderState.context.pack
        renderState = next
        renderRevision += 1
        if oldPack !== next.context.pack { configureCanvas(); clearDetail() }
        invalidateFrame()
    }
    func applyContext(_ value: RenderContext) { change { $0.context = value } }
    func beginRenderUpdates() { renderUpdateDepth += 1 }
    func endRenderUpdates() {
        renderUpdateDepth = max(0, renderUpdateDepth - 1)
        if renderUpdateDepth == 0 && renderDirty { renderDirty = false; invalidateFrame() }
    }

    var currentImage: NSImage? {
        get { renderState.current.image }
        set { change { $0.current.setImage(newValue) } }
    }
    var releasePose: ReleasePoseOffset? {
        get { renderState.releasePose }
        set { change { $0.releasePose = newValue } }
    }
    var releaseStrength: Double {
        get { renderState.releaseStrength }
        set { change { $0.releaseStrength = newValue } }
    }
    var prevImage: NSImage? {
        get { renderState.previous.image }
        set { change { $0.previous.setImage(newValue) } }
    }
    var prevFlipX: Bool {
        get { renderState.previous.flipped }
        set { change { $0.previous.flipped = newValue } }
    }
    var crossfadeAlpha: CGFloat {
        get { renderState.crossfade }
        set { change { $0.crossfade = newValue } }
    }
    var sillGuide: CGRect? {
        get { renderState.sillGuide }
        set { change { $0.sillGuide = newValue } }
    }
    var insideShelf: Bool {
        get { renderState.insideShelf }
        set { change { $0.insideShelf = newValue } }
    }
    var emote: EmoteParticle? {
        get { renderState.emote }
        set { change { $0.emote = newValue } }
    }
    var squashX: CGFloat {
        get { renderState.squashX }
        set { change { $0.squashX = newValue } }
    }
    var squashY: CGFloat {
        get { renderState.squashY }
        set { change { $0.squashY = newValue } }
    }
    var shadowWidthScale: CGFloat {
        get { renderState.shadowWidth }
        set { change { $0.shadowWidth = newValue } }
    }
    var shadowHeightScale: CGFloat {
        get { renderState.shadowHeight }
        set { change { $0.shadowHeight = newValue } }
    }
    private var shadowAnchor: CGPoint { flipX ? renderState.context.leftAnchor : renderState.context.rightAnchor }
    var shadowYFrac: CGFloat { shadowAnchor.y }
    var shadowXFrac: CGFloat { shadowAnchor.x }
    var shadowBodyWidth: CGFloat { renderState.context.bodySize?.width ?? bounds.width }
    var shadowBodyHeight: CGFloat { renderState.context.bodySize?.height ?? bounds.height }
    var shadowAlpha: CGFloat {
        let owner = renderState.context
        guard owner.attached else { return 0 }
        guard let clearance = owner.clearance else { return 0.82 }
        let pose = contactShadowPose(clearance: Double(clearance), panelH: Double(shadowBodyHeight),
                                     motion: owner.walkSpeed, squashY: Double(squashY),
                                     seated: owner.seated, dragged: owner.dragged)
        return CGFloat(pose.alpha)
    }

    private let overlays = OverlayRenderer()
    func drawContactShadow() {
        overlays.drawContactShadow(bounds: bounds, shadowAlpha: shadowAlpha, shadowXFrac: shadowXFrac,
            shadowYFrac: shadowYFrac, shadowBodyWidth: shadowBodyWidth, shadowBodyHeight: shadowBodyHeight,
            shadowWidthScale: shadowWidthScale, shadowHeightScale: shadowHeightScale)
    }

    private var grip: CGPoint? { renderState.context.grip }
    var dragTiltDeg: CGFloat {
        get { renderState.tilt }
        set { change { $0.tilt = newValue } }
    }
    var flipX: Bool {
        get { renderState.current.flipped }
        set { change { $0.current.flipped = newValue } }
    }
    weak var companion: (any PetViewOwner)? {
        didSet { applyContext(companion?.renderContext() ?? RenderContext()) }
    }

    var sample: DisplaySample? {
        get { renderState.current.sample }
        set { change { $0.current.setSample(newValue) } }
    }
    var previousSample: DisplaySample? {
        get { renderState.previous.sample }
        set { change { $0.previous.setSample(newValue) } }
    }
    var blend: CGFloat {
        prevImage != nil && crossfadeAlpha < 0.99 ? max(0, crossfadeAlpha) : 1
    }

    func visibleAlpha(at point: CGPoint) -> CGFloat {
        guard let sample, bounds.contains(point), bounds.width > 0, bounds.height > 0 else { return 0 }
        let point = CGPoint(x: (point.x - bounds.minX) / bounds.width,
                            y: (point.y - bounds.minY) / bounds.height)
        let mappedPoint = poseTransform.inverse(normalized: point, in: bounds.size)
        var mapped = (Double(mappedPoint.x), Double(mappedPoint.y))
        if let releasePose, shouldWarpRelease { mapped = releasePose.inverse(mapped.0, mapped.1, releaseStrength) }
        if mapped.0 < 0 || mapped.1 < 0 || mapped.0 >= 1 || mapped.1 >= 1 { return 0 }
        let x = CGFloat(mapped.0), y = CGFloat(mapped.1)
        let weight = blend
        let current = sample.alpha(x: x, y: y) * weight
        guard weight < 1, let previousSample else { return current }
        // Match additive interpolation of premultiplied pixels in draw(_:).
        return current + previousSample.alpha(x:x,y:y) * (1-weight)
    }

    func setFrameSample(_ value: DisplaySample) {
        if sample == nil { configureCanvas() }
        change { $0.current.setSample(value) }
    }

    func setPreviousSample(_ value: DisplaySample?) {
        change { $0.previous.setSample(value) }
    }

    func endBlend() {
        canvas?.store.clearBlend()
        change { $0.previous = FramePresentation(); $0.crossfade = 1 }
    }

    // Keep custom packs on the AppKit path. The bundled canvas owns its pixel cache.
    private var canvas: FrameCanvas?

    var uprightSample: (DisplaySample, PetPack)? {
        guard releaseStrength<=0, prevImage == nil, emote == nil, sillGuide == nil, !insideShelf,
              !hasPoseTransform, let sample, let pack = renderState.context.pack, pack.hasPoses,
              sample.clip.images[sample.index] === currentImage else { return nil }
        return (sample, pack)
    }

    private var poseTransform: SpriteXform {
        SpriteXform(scaleX: Double(squashX), scaleY: Double(squashY),
                    tiltDeg: Double(dragTiltDeg), pivotX: 0.5, pivotY: Double(shadowYFrac),
                    grip: grip, aspect: bounds.height > 0 ? bounds.width / bounds.height : 1)
    }

    private var hasPoseTransform: Bool { poseTransform.active }
    private var shouldWarpRelease: Bool {
        releaseStrength > 0 && blend == 1 && !flipX &&
        (sample.map { $0.clip.spec.width <= 1024 && $0.clip.spec.height <= 1024 } ?? true)
    }

    func invalidateFrame() {
        if renderUpdateDepth > 0 { renderDirty = true; return }
        if let canvas { canvas.needsDisplay = true }
        else { needsDisplay = true }
    }

    func displayFeedback() {
        if let canvas { canvas.displayIfNeeded() }
        else { displayIfNeeded() }
    }

    private func configureCanvas() {
        let eligible = window != nil && renderState.context.pack?.hasPoses == true
        if eligible, let canvas {
            if canvas.frame != bounds {
                canvas.frame = bounds
                canvas.needsDisplay = true
            }
            return
        }
        guard eligible || canvas != nil else { return }
        clearDetail()
        if eligible {
            let child = FrameCanvas(frame: bounds)
            child.wantsLayer = true
            child.layerContentsRedrawPolicy = .onSetNeedsDisplay
            canvas = child
            addSubview(child)
        } else {
            canvas?.removeFromSuperview()
            canvas = nil
        }
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        configureCanvas()
    }

    // Release transparent pixels and window controls between animation ticks.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        configureCanvas()
        window?.acceptsMouseMovedEvents = true
    }
    private let imageCache = FrameImageCache()
    var filterMetrics: FrameImageCache.Metrics { imageCache.metrics }
    func clearDetail() {
        imageCache.clear()
        canvas?.clearFrames()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        configureCanvas()
        clearDetail()
        invalidateFrame()
    }

    private func sourceImage(_ input: NSImage) -> CGImage? {
        if canvas != nil, let pack = renderState.context.pack,
           let frame = input === currentImage ? sample : previousSample,
           frame.clip.images[frame.index] === input,
           let source = FrameStore.sourceImage(frame, pack: pack) { return source }
        return input.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private func imageForDisplay(_ input: NSImage) -> FrameStore.FilteredImage {
        let matchingSample = [sample, previousSample].compactMap { $0 }.first { $0.clip.images[$0.index] === input }
        guard let spec = matchingSample?.clip.spec, spec.width > 0 else { return (input, 0) }
        let backing = window?.backingScaleFactor ?? 1
        let ratio = bounds.width * 2 / CGFloat(spec.width)
        let downsample = renderState.context.pack?.hasPoses == true && spec.id == "idle" &&
            spec.frames <= 96 && bounds.width * 2 <= CGFloat(spec.width) && backing == 1 && prevImage == nil
        guard downsample || ratio > 1 else { return (input, 0) }
        let divisor: Int32 = downsample ? 0 : (ratio < 7.0/6 ? 14 : (ratio < 17.0/12 ? 9 : 7))
        let crop = !downsample && canvas != nil && backing == 2 && !hasPoseTransform && ratio >= 1.25
        let geometry = FrameStore.FilterGeometry(size: bounds.size, backingScale: backing, divisor: divisor, crop: crop)
        let blendStore = prevImage != nil && !hasPoseTransform ? canvas?.store : nil
        imageCache.limit = canvas == nil ? 36 * 1024 * 1024 : 8 * 1024 * 1024
        if let ready = blendStore?.filtered(input, geometry: geometry) { return ready }
        if let ready = imageCache.get(input, geometry: geometry) { return ready }
        guard let source = sourceImage(input) else { return (input, 0) }
        let output: FrameStore.FilteredImage
        let cost: Int
        if downsample {
            output = FrameFilter.downsample(input, source: source, size: bounds.size)
            cost = max(0, Int(bounds.width)) * max(0, Int(bounds.height)) * 4
        } else {
            output = FrameFilter.sharpen(input, source: source, expected: (spec.width,spec.height),
                                         size: bounds.size, divisor: divisor, crop: crop)
            cost = source.width * source.height * 4
        }
        if output.image !== input {
            if let blendStore { blendStore.remember(input, geometry: geometry, filtered: output, cost: cost) }
            else { imageCache.put(input, geometry: geometry, output: output, cost: cost) }
        }
        return output
    }

    func drawFramed(_ img: NSImage, flipped: Bool, alpha: CGFloat, operation: NSCompositingOperation = .sourceOver) {
        NSGraphicsContext.saveGraphicsState()
        if flipped {
            let t = NSAffineTransform()
            t.translateX(by: bounds.width, yBy: 0)
            t.scaleX(by: -1, yBy: 1)
            t.concat()
        }
        let prepared = imageForDisplay(img)
        let target = bounds.insetBy(dx: prepared.inset, dy: 0)
        prepared.image.draw(in: target, from: .zero, operation: operation, fraction: alpha)
        NSGraphicsContext.restoreGraphicsState()
    }

    override func draw(_ dirtyRect: NSRect) {
        if canvas != nil && NSGraphicsContext.current?.isDrawingToScreen == true {
            NSColor.clear.setFill()
            dirtyRect.fill(using: .copy)
            return
        }
        paintFrame(dirtyRect)
    }

    func paintFrame(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using: .copy)
        guard let img = currentImage else { return }
        NSGraphicsContext.saveGraphicsState()
        overlays.drawGuide(renderState.guide, bounds: bounds, shadowYFrac: shadowYFrac)
        drawContactShadow()
        NSGraphicsContext.current?.imageInterpolation = .high
        if hasPoseTransform {
            NSGraphicsContext.current?.cgContext.concatenate(poseTransform.matrix(in: bounds.size))
        }
        if let prev = prevImage, blend < 1 {
            let a = blend
            // Isolate the guide. Weighted source-over alone would dim an
            // opaque overlap to 75% halfway through the transition.
            let cg = NSGraphicsContext.current?.cgContext
            cg?.beginTransparencyLayer(auxiliaryInfo:nil)
            drawFramed(prev, flipped:prevFlipX, alpha:1-a)
            drawFramed(img, flipped:flipX, alpha:a, operation:.plusLighter)
            cg?.endTransparencyLayer()
        } else if let releasePose, shouldWarpRelease,
                  let warped=releasePose.warped(img,strength:releaseStrength) {
            warped.draw(in:bounds,from:.zero,operation:.sourceOver,fraction:1)
        } else {
            drawFramed(img, flipped: flipX, alpha: 1.0)
        }
        NSGraphicsContext.restoreGraphicsState()
        overlays.drawEmotes(emote, bounds: bounds, reduceMotion: renderState.context.reduceMotion)
    }
}
