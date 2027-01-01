func verifyGaitCadenceAndHandoff() {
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
}

private final class SimulatedUptime {
    var time: Double
    init(start: Double) { time = start }
}

private func withSimulatedUptime(start: Double, _ body: (SimulatedUptime) -> Void) {
    let uptime = PetRuntime.uptime, mode = p.mode
    let hadTimer = p.timer?.isValid == true
    let clock = SimulatedUptime(start: start)
    p.setMode(.stay)
    p.timer?.invalidate()
    p.timer = nil
    PetRuntime.uptime = { clock.time }
    defer {
        p.timer?.invalidate()
        p.timer = nil
        PetRuntime.uptime = uptime
        p.setMode(mode)
        p.previousTime = uptime()
        if hadTimer { p.scheduleTickTimer() }
    }
    body(clock)
}

func verifyTickRatesAndStallRecovery() {
    withSimulatedUptime(start: PetRuntime.uptime()) { clock in
        func advance(_ step: Double) { clock.time += step; p.tick() }
        for rate in [8,15,30] {
            resetPose()
            p.previousTime = clock.time
            p.enterState(.action,clip:"stretch",now:clock.time)
            for _ in 0..<rate*2 { advance(1.0/Double(rate)) }
            check((29...30).contains(p.frameIndex),"stretch phase at \(rate)")
            let last = p.frameIndex
            advance(0.75)
            check(p.frameIndex == last,"skip stalled time at \(rate) Hz")
            for _ in 0..<rate*3 { advance(1.0/Double(rate)) }
            check(p.state == .idle,"stretch finishes at \(rate)")
            releaseAt(300)
            for _ in 0..<rate*5 { advance(1.0/Double(rate)) }
            check(p.state == .idle && abs(p.position.y-p.floorOrigin(in:area))<0.51,"landing at \(rate)")
        }
        print("PASS 8/15/30 Hz, long stall, stretch completion and landing")
    }
}

func verifyDragSwayAndInverseMask() {
    // External grab. The grip is stable in panel points even on non-square panels.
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
            check(s.angle == angle && abs(angle) <= 7, "duplicate tick and swing limit at \(hz) Hz")
            if i == hz/2-1 { check(angle < -1 && angle > -2, "steady drag settles at \(hz) Hz") }
            if i == hz-1 { check(angle > 1 && angle < 2, "reversal settles at \(hz) Hz") }
            var xf = SpriteXform()
            xf.grip = anchor
            xf.tiltDeg = angle
            xf.aspect = 216.0/260
            let a = (abs(angle) > 0.05 ? angle : 0) * Double.pi / 180
            let x = anchor.x + sin(a)*100/216
            let y = anchor.y - cos(a)*100/260
            let pt = inverseSprite(nx: x, ny: y, xf: xf)
            check(abs(pt.0-anchor.x) < 1e-8 && abs(pt.1-anchor.y+100.0/260) < 1e-8, "rotation matches hit mask at \(hz) Hz")
        }
        check(abs(s.angle) < 0.05, "quiet after stopping at \(hz) Hz")
        s.advance(vx: 700, dt: dt, held: true, freedom: 1)
        s.advance(vx: 0, dt: dt, held: false, freedom: 1)
        check(s.grip == anchor, "release retains grip while tilted at \(hz) Hz")
        for _ in 0..<(hz*2) { s.advance(vx: 0, dt: dt, held: false, freedom: 1) }
        check(s.grip == nil && s.angle == 0, "release resets grip at \(hz) Hz")
    }
    check(CompanionSchedule.heldFrame(time:1, fps:12, frames:120, level:9, external:true) == 108, "short wind group")
    check(CompanionSchedule.heldFrame(time:1, fps:12, frames:7, level:nil, external:true) == 5, "single wind loop")
    check(CompanionSchedule.heldVariantChanged("wind",11,"wind",12,windPeriod:12), "short wind variant")
    check(CompanionSchedule.heldVariantChanged("wind",20,"wind",7*24+20,windPeriod:24),"wind direction transition")
    check(!CompanionSchedule.heldVariantChanged("wind",20,"wind",21,windPeriod:24),"same direction phase does not restart blend")
    check(CompanionSchedule.heldVariantChanged("wind",20,"wriggle",20,windPeriod:24),"wind to wriggle transition")
    do {
        var scheduler = BehaviorScheduler()
        check(scheduler.pick(rnd01:0, hour:12, contacts:0, stretch:false, poses:false, idleAway:0,
                             available:{ $0 == "boot" }) == "boot", "shoe action without held or nuzzle")
    }
    print("PASS suspended grip, reversal, timing, inverse mask and release")
}

func verifyHeldVariantDebounce() {
    // Modern held variants must not switch on alternating noisy input, and a
    // stable direction must become visible promptly without resetting phase.
    var gate=HeldVariantClock()
    check(gate.select(nil,at:0)==nil,"initial suspension")
    for i in 1...20 {
        check(gate.select(i % 2 == 0 ? 1 : 2,at:Double(i)/30)==nil,"debounce noisy variant")
    }
    let start=21.0/30
    check(gate.select(4,at:start)==nil,"candidate first sample")
    check(gate.select(4,at:start+0.04)==nil,"require stable candidate")
    check(gate.select(4,at:start+0.06)==4,"stable direction accepted")
    check(gate.select(7,at:start+0.07)==4,"do not immediately replace")
    check(gate.select(7,at:start+0.13)==4,"minimum variant hold")
    check(gate.select(7,at:start+0.18,ready:false)==4,"unfinished blend cannot restart")
    check(gate.select(7,at:start+0.19)==7,"next stable direction")

    check(gate.select(nil,at:start+0.22)==7,"brief pause retains direction")
    check(gate.select(nil,at:start+0.30)==nil,"stable suspension")
}

func verifySeatEasingAndDropPlan() {
    check(CompanionSchedule.gaitTime(0.02,fps:24,end:1,alignFrames:true)==0,"non-15 fps pack retains first sample")
    check(abs(CompanionSchedule.gaitTime(0.043,fps:24,end:1,alignFrames:true)-1.0/24)<1e-9,"non-15 fps uses its own source cadence")
    let start=CGPoint(x:10,y:20),end=CGPoint(x:90,y:180)
    check(SeatApproach(from:start,to:CGPoint(x:15,y:20)) == nil,"small seat retains original direct placement")
    var approach=SeatApproach(from:start,to:end)!
    var last=start
    for _ in 0..<6 {
        let point=approach.advance(1.0/30)
        check(point.x>=last.x && point.y>=last.y && point.x<=end.x && point.y<=end.y,"bounded monotonic seat transition")
        last=point
    }
    check(last==end && approach.finished,"exact seat anchor")
    let plan=DropPlan(cause:.departure,height:800,scale:1,downward:0,start:31,smoothDeparture:true)
    check(plan.lateDepartureBend && plan.pose(at:plan.contactTime*0.5)>28,"high departure relaxed in air")
    check(abs(plan.pose(at:plan.contactTime)-plan.contactPose)<0.00001,"touchdown exact pose")
    check(plan.pose(at:plan.contactTime+plan.compression)<plan.contactPose,"contact absorbs weight")
    let low=DropPlan(cause:.departure,height:80,scale:1,downward:0,start:31,smoothDeparture:true)
    let manual=DropPlan(cause:.release,height:800,scale:1,downward:0,start:31,smoothDeparture:true)
    check(!low.lateDepartureBend && !manual.lateDepartureBend,"legacy low/manual drop timing")
    print("PASS stabilized wind variant, seat easing and contact-aligned high departure")
}

// Exercise the controller, not only the frame sampler. A deliberately slow
// clock is separate from the power policy, which stops autonomous walking.
func verifyWalkClock(_ pack: PetPack, strictCruise: Bool = true) {
    let saved = p.pack, mode = p.mode, uptime = PetRuntime.uptime
    defer {
        PetRuntime.uptime = uptime
        p.installPack(saved!,persist:false)
        p.setMode(mode)
        resetPose()
    }
    p.squash.impact(fallSpeed:720, scale:1)
    p.view.squashX = CGFloat(p.squash.scaleX)
    p.view.squashY = CGFloat(p.squash.scaleY)
    p.heldBlendStart = uptime()
    p.walkSpeed = 42
    p.installPack(pack,persist:false)
    check(p.squash.scaleY == 1 && p.view.squashX == 1 && p.view.squashY == 1 &&
          p.heldBlendStart == nil && p.view.prevImage == nil && p.walkSpeed == 0,
          "accepted pack starts with neutral motion")
    p.setMode(.free)
    var now = uptime()
    PetRuntime.uptime = { now }
    for width in [144,216] {
        for left in [false,true] {
            for rate in [30,8] {
                let ctx = "\(pack.characterId) w=\(width) left=\(left) \(rate)Hz"
                resetPose(width)
                let origin = p.position.x, sign: CGFloat = left ? -1 : 1
                p.facingLeft = left
                p.previousTime = now
                check(p.planWalk(to:origin + sign * p.strideSpeed * (strictCruise ? 2.4 : 2.1), in:area, now:now), "walk clock plan — \(ctx)")
                let goal = p.walkGoal!
                let start = now
                var steps = 0, braked = false
                for n in 1...200 {
                    let previous = p.position.x, before = p.state
                    let beforePose=p.view.sample
                    let jitter = [0.0,-0.002,0.001,0.002][n % 4]
                    now = start + Double(n)/Double(rate) + jitter
                    p.tick()
                    check((p.position.x - previous)*sign >= -1e-6, "no backwards correction — \(ctx)")
                    if p.state == .walk {
                        check(abs(p.walkElapsed-p.clipTime) < 1e-8, "single clock for pose and travel — \(ctx)")
                        if rate == 30 && strictCruise { check(p.frameIndex == steps / 2, "even cruise under jitter — \(ctx)") }
                        if pack.usesPoseGaitClock, before == .walk, let old=beforePose, let new=p.view.sample,
                           old.clip.spec.id==new.clip.spec.id && old.index==new.index {
                            check(abs(p.position.x-previous)<1e-6, "held image cannot slide its contact frame — \(ctx)")
                        }
                        steps += 1
                    }
                    if before == .walk && p.state == .stopWalk {
                        check(p.frameIndex == 0 && p.clipTime == 0, "brake from first pose — \(ctx)")
                        braked = true
                    }
                    if p.state == .idle { break }
                }
                check(steps > 0 && braked && p.state == .idle && abs(p.position.x-goal) < 1e-5, "complete gait distance at both sampling rates — \(ctx)")
            }
        }
    }
    print("PASS gait clock",pack.characterId,"144/216 pt, left/right, 30/8 Hz")
}

verifyGaitCadenceAndHandoff()
verifyTickRatesAndStallRecovery()
verifyDragSwayAndInverseMask()
verifyHeldVariantDebounce()
verifySeatEasingAndDropPlan()
