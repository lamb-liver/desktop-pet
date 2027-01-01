func check(_ ok:Bool,_ name:String) {
    if !ok {print("FAIL",name);exit(1)}
}
func shot(_ label:String) {
    let view=p.view, rect=view.bounds
    let b=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(rect.width*2),pixelsHigh:Int(rect.height*2),bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    b.size=rect.size
    NSGraphicsContext.saveGraphicsState()
    let context=NSGraphicsContext(bitmapImageRep:b)!
    NSGraphicsContext.current=context
    view.draw(rect)
    NSGraphicsContext.restoreGraphicsState()
    try! b.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:label+".png"))
}
func menu(_ title:String) -> Bool {
    p.contextMenu().items.contains { $0.title.contains(title) }
}

func withMockRuntime(buttons: (() -> Int)? = nil, reduceMotion: (() -> Bool)? = nil, _ body: () -> Void) {
    let previousButtons = PetRuntime.buttons
    let previousMotion = PetRuntime.systemReduceMotion
    defer {
        PetRuntime.buttons = previousButtons
        PetRuntime.systemReduceMotion = previousMotion
    }
    if let buttons { PetRuntime.buttons = buttons }
    if let reduceMotion { PetRuntime.systemReduceMotion = reduceMotion }
    body()
}


final class VirtualClock {
    var now: Double
    init(start: Double) { now = start }
    func advance(_ seconds: Double) { now += seconds }
}

func withVirtualClock(start: Double = PetRuntime.uptime(), _ body: (VirtualClock) throws -> Void) rethrows {
    let original = PetRuntime.uptime
    let clock = VirtualClock(start: start)
    PetRuntime.uptime = { clock.now }
    defer {
        PetRuntime.uptime = original
        p.previousTime = original()
    }
    try body(clock)
}

func settleDoubleClick(grace: TimeInterval = 0.04) {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: NSEvent.doubleClickInterval + grace))
}
