// With ±2 ms scheduling jitter a 15 fps pose should span two 30 Hz ticks.
// Model absolute tick times, not a fixed per-tick error that would accumulate.
for id in ["start", "walk", "stop", "rightstart", "rightwalk", "rightstop", "idle", "sit", "perch", "swing", "greeting"] {
    let spec = p.pack.clip(id).spec
    func sample(_ time: Double, alignFrames: Bool = true) -> (Int, Bool) {
        CompanionSchedule.sample(spec, time: time, phase: 0, stretchLimit: nil, alignFrames: alignFrames)
    }
    let ticks = spec.frames * 2 * (spec.loop ? 20 : 1)
    for tick in 1..<ticks {
        let time = Double(tick) / 30 + (tick % 4 < 2 ? 0.002 : -0.002)
        check(sample(time) == ((tick / 2) % spec.frames, false), "even gait timing for \(id)")
    }
    check(sample(1/15.0 - 0.004).0 == 0, "do not round distant frames forward")
    check(sample(1/15.0 - 0.002, alignFrames: false).0 == 0, "ordinary sampling is unchanged")
    check(!sample(spec.duration - 0.002).1 && sample(spec.duration).1 == !spec.loop,
          "frame tolerance cannot finish a step early")
}
let framePeriod = 1.0 / 15
for offset in [-0.002, 0, 0.002, framePeriod / 2] {
    let time = 2 * framePeriod + offset
    let next = time + CompanionSchedule.firstRestDelay(time: time)
    check(abs(next - 3 * framePeriod) < 0.00001, "stay in phase after returning to 15 Hz")
}
print("PASS gait cadence, loop wrap, timer handoff and original deadlines")

p.setMode(.stay)
p.timer?.invalidate()
var sim = CACurrentMediaTime()
PetRuntime.uptime = { sim }
func advance(_ step:Double) { sim += step; p.tick() }
for rate in [8,15,30] {
    resetPose()
    p.previousTime = sim
    p.enterState(.action,clip:"stretch",now:sim)
    for _ in 0..<rate*2 { advance(1.0/Double(rate)) }
    check((29...30).contains(p.frameIndex),"stretch phase at \(rate)")
    let last = p.frameIndex
    advance(0.75)
    check(p.frameIndex == last,"skip stalled time")
    for _ in 0..<rate*3 { advance(1.0/Double(rate)) }
    check(p.state == .idle,"stretch finishes at \(rate)")
    releaseAt(300)
    for _ in 0..<rate*5 { advance(1.0/Double(rate)) }
    check(p.state == .idle && abs(p.position.y-p.floorOrigin(in:area))<0.51,"landing at \(rate)")
}
PetRuntime.uptime = { CACurrentMediaTime() }
print("PASS 8/15/30 Hz, long stall, stretch completion and landing")

// External grab. The grip is stable in panel points even on non-square panels.
do {
    let anchor = CGPoint(x: 0.514, y: 0.618)
    for hz in [30, 60, 120] {
        let dt = 1.0 / Double(hz)
        var s = DragSway()
        s.grip = anchor
        for i in 0..<(2*hz) {
            let vx = i < hz/2 ? 900.0 : i < hz ? -900.0 : 0.0
            s.advance(vx: vx, dt: dt, held: true, freedom: 1)
            let angle = s.angle
            s.advance(vx: vx, dt: 0, held: true, freedom: 1)
            check(s.angle == angle && abs(angle) <= 7, "duplicate tick and swing limit")
            if i == hz/2-1 { check(angle < -1 && angle > -2, "steady drag settles") }
            if i == hz-1 { check(angle > 1 && angle < 2, "reversal settles") }
            var xf = SpriteXform()
            xf.grip = anchor
            xf.tiltDeg = angle
            xf.aspect = 216.0/260
            let a = (abs(angle) > 0.05 ? angle : 0) * Double.pi / 180
            let x = anchor.x + sin(a)*100/216
            let y = anchor.y - cos(a)*100/260
            let pt = inverseSprite(nx: x, ny: y, xf: xf)
            check(abs(pt.0-anchor.x) < 1e-8 && abs(pt.1-anchor.y+100.0/260) < 1e-8, "rotation matches hit mask")
        }
        check(abs(s.angle) < 0.05, "quiet after stopping")
        s.advance(vx: 700, dt: dt, held: true, freedom: 1)
        s.advance(vx: 0, dt: dt, held: false, freedom: 1)
        check(s.grip == anchor, "release retains grip while tilted")
        for _ in 0..<(hz*2) { s.advance(vx: 0, dt: dt, held: false, freedom: 1) }
        check(s.grip == nil && s.angle == 0, "release resets grip")
    }
}
check(CompanionSchedule.heldVariantChanged("wind",20,"wind",7*24+20),"wind direction transition")
check(!CompanionSchedule.heldVariantChanged("wind",20,"wind",21),"same direction phase does not restart blend")
check(CompanionSchedule.heldVariantChanged("wind",20,"wriggle",20),"wind to wriggle transition")
print("PASS suspended grip, reversal, timing, inverse mask and release")

// Exercise the controller, not only the frame sampler. A deliberately slow
// clock is separate from the power policy, which stops autonomous walking.
func verifyWalkClock(_ pack: PetPack) {
    let saved = p.pack, mode = p.mode, uptime = PetRuntime.uptime
    defer {
        PetRuntime.uptime = uptime
        p.pack = saved
        p.setMode(mode)
        resetPose()
    }
    p.pack = pack
    p.setMode(.free)
    var now = uptime()
    PetRuntime.uptime = { now }
    for width in [144,216] {
        for left in [false,true] {
            for rate in [30,8] {
                resetPose(width)
                let origin = p.position.x, sign: CGFloat = left ? -1 : 1
                p.facingLeft = left
                p.previousTime = now
                check(p.planWalk(to:origin + sign * p.strideSpeed * 2.4, in:area, now:now), "walk clock plan")
                let goal = p.walkGoal!
                let start = now
                var steps = 0, braked = false
                for n in 1...200 {
                    let previous = p.position.x, before = p.state
                    let jitter = [0.0,-0.002,0.001,0.002][n % 4]
                    now = start + Double(n)/Double(rate) + jitter
                    p.tick()
                    check((p.position.x - previous)*sign >= -1e-6, "no backwards correction")
                    if p.state == .walk {
                        check(abs(p.walkElapsed-p.clipTime) < 1e-8, "single clock for pose and travel")
                        if rate == 30 { check(p.frameIndex == steps / 2, "even cruise under jitter") }
                        steps += 1
                    }
                    if before == .walk && p.state == .stopWalk {
                        check(p.frameIndex == 0 && p.clipTime == 0, "brake from first pose")
                        braked = true
                    }
                    if p.state == .idle { break }
                }
                check(steps > 0 && braked && p.state == .idle && abs(p.position.x-goal) < 1e-5,
                      "complete gait distance at both sampling rates")
            }
        }
    }
    print("PASS gait clock",pack.characterId,"144/216 pt, left/right, 30/8 Hz")
}
