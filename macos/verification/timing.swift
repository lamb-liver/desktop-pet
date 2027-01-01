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
    do {
        var motion = DragSway()
        motion.grip = anchor
        motion.advance(vx: 900, dt: 1.0/60.0, held: true, freedom: 1)
        let angle = motion.angle
        check(abs(angle) > 0.1, "nonzero pendulum pose before handoff")
        motion.grip = nil
        check(motion.angle == angle, "pendulum-to-spring handoff retains angle")
        motion.advance(vx: 0, dt: 0, held: false, freedom: 1)
        check(motion.angle == angle, "zero-time handoff cannot snap")
        motion.grip = anchor
        check(motion.angle == angle, "spring-to-pendulum keeps current angle")
        var delay = TurnDelay()
        delay.start()
        delay.cancel()
        check(!delay.advance(0.22), "cancelled turn is not completed")
        delay.start()
        check(delay.advance(0.22) && !delay.advance(0.22), "turn completion is delivered exactly once")
        var scheduler = BehaviorScheduler()
        scheduler.remember(.look)
        check(scheduler.pick(rnd01: 0, hour: 14, contacts: 0, stretch: false, poses: false, idleAway: 0) == "tuck",
              "zero random sample skips zero-weight look")
        scheduler.remember(.look)
        check(scheduler.pick(rnd01: 0, hour: 14, contacts: 0, stretch: false, poses: false, idleAway: 0,
                             available: { $0 == "stretch" }) == "idle", "unavailable or disabled fallback stays idle")
        var watcher = GlanceWatch()
        _ = watcher.allowFollow(near: true, cursorMoved: true, dt: 2.1)
        let initial = watcher.cooldown
        _ = watcher.allowFollow(near: true, cursorMoved: true, dt: 0.1)
        check(abs(watcher.cooldown - (initial - 0.1)) < 1e-9, "glance consumes elapsed time once")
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

func verifyCursorSamplerAndSnapshot() {
    var sampler = CursorSampler()
    let first = sampler.sample(.zero, at: 1)
    check(first.distance == 0 && first.speed == 0, "first cursor sample has no history")
    let motion = sampler.sample(CGPoint(x: 3, y: 4), at: 1.05)
    check(motion.distance == 5 && abs(motion.speed - 100) < 1e-8, "cursor speed uses actual sample interval")
    let stable = sampler.sample(CGPoint(x: 3, y: 4), at: 1.10)
    check(stable.distance == 0 && stable.speed == 0, "stationary pointer has no speed")
    let stalled = sampler.sample(CGPoint(x: 6, y: 8), at: 2)
    check(stalled.distance == 5 && stalled.speed == 0, "long suspension retains displacement, not fictitious velocity")
    let reversedClock = sampler.sample(.zero, at: 0.5)
    check(reversedClock.distance == 0 && reversedClock.speed == 0, "backwards clock resets cursor history")
    sampler.reset(to: CGPoint(x: 90, y: 90), at: 3)
    let reset = sampler.sample(CGPoint(x: 90, y: 90), at: 3.05)
    check(reset.distance == 0 && reset.speed == 0, "explicit cursor baseline reset")
    check(!Polish.flyByTooFast(420) && Polish.flyByTooFast(420.001), "exact invitation-speed boundary")
    for (frame, fraction) in [(14.0, 0.08), (22, 0.5), (30, 1), (42, 1)] {
        check(CompanionSchedule.startSpeedFraction(frame: frame) == fraction, "start speed fraction at frame \(frame)")
    }

    let saved = (PetRuntime.uptime, PetRuntime.now, PetRuntime.cursor, PetRuntime.buttons)
    defer {
        PetRuntime.uptime = saved.0
        PetRuntime.now = saved.1
        PetRuntime.cursor = saved.2
        PetRuntime.buttons = saved.3
    }
    var reads = [0,0,0,0]
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    let cursor = CGPoint(x: 124, y: 235)
    PetRuntime.uptime = { reads[0] += 1; return 10 }
    PetRuntime.now = { reads[1] += 1; return date }
    PetRuntime.cursor = { reads[2] += 1; return cursor }
    PetRuntime.buttons = { reads[3] += 1; return 3 }
    sampler = CursorSampler()
    let input = InputSnapshot.capture(using: &sampler)
    check(reads == [1,1,1,1] && input.now == 10 && input.date == date && input.cursor == cursor &&
          input.buttons == 3 && input.buttonsDown && input.motion.speed == 0,
          "one coherent input snapshot reads every provider exactly once")
    print("PASS cursor sampling, stall/reverse/reset, shared gait speed curve and one input snapshot")
}

func verifyTickInputLifecycle() {
    withIsolatedDefaults { _, _ in
        let saved = (PetRuntime.uptime, PetRuntime.now, PetRuntime.cursor, PetRuntime.buttons)
        defer {
            PetRuntime.uptime = saved.0
            PetRuntime.now = saved.1
            PetRuntime.cursor = saved.2
            PetRuntime.buttons = saved.3
        }
        var time = 100.0
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        var cursor = CGPoint(x: -9000, y: -9000)
        var cursorReads = 0, buttonReads = 0
        PetRuntime.uptime = { time }
        PetRuntime.now = { date }
        PetRuntime.cursor = { cursorReads += 1; return cursor }
        PetRuntime.buttons = { buttonReads += 1; return 0 }

        let c = Companion3D()
        c.pack = p.pack
        c.screen = display
        c.panel = PetChromePanel(size: c.panelSize, hasShadow: false)
        c.closePanel = PetChromePanel(size: NSSize(width: 108, height: 32))
        c.panel.contentView = c.view
        c.view.companion = c
        c.panel.alphaValue = 0
        c.panel.ignoresMouseEvents = true
        c.shielded = false
        c.mode = .stay
        c.lifeEnabled = false
        c.move(to: display, fraction: 0.5)
        c.enterState(.idle, clip: "idle", now: time)
        c.nextLifeAt = .infinity
        c.nextVisitAt = .infinity
        c.setupDiscoverabilityChrome()
        c.introSeen = true
        c.panel.orderFrontRegardless()
        defer {
            c.timer?.invalidate()
            c.activityTimer?.invalidate()
            c.hoyolabTimer?.invalidate()
            c.sizeSaveTimer?.invalidate()
            c.panel.orderOut(nil)
            c.closePanel.orderOut(nil)
            c.hoverPanel?.orderOut(nil)
            c.hintPanel?.orderOut(nil)
        }

        c.previousTime = time
        c.cursorSampler = CursorSampler()
        func step(_ point: CGPoint, dt: Double = 0.05, _ label: String, oneRead: Bool = true) {
            time += dt
            cursor = point
            cursorReads = 0
            buttonReads = 0
            c.tick()
            if oneRead {
                check(cursorReads == 1 && buttonReads == 1, "one cursor/buttons sample per tick: " + label)
            }
        }
        let origin = cursor
        step(origin, "initial")
        check(c.lastCursorSpeed == 0, "initial tick has no speed")
        let moved = CGPoint(x: origin.x + 3, y: origin.y + 4)
        step(moved, "normal movement")
        check(abs(c.lastCursorSpeed - 100) < 1e-7, "actual tick speed for 5 pt movement in 50 ms")
        step(moved, "normal stationary")
        check(c.lastCursorSpeed == 0, "stationary active tick")

        let hiddenPoint = CGPoint(x: moved.x + 500, y: moved.y + 500)
        c.shielded = true
        step(hiddenPoint, "protected")
        c.shielded = false
        step(hiddenPoint, "after protection")
        check(c.lastCursorSpeed == 0, "inactive tick cannot leave stale pointer speed on reveal")
        c.desktopChangePending = true
        let pendingPoint = CGPoint(x: hiddenPoint.x + 200, y: hiddenPoint.y)
        step(pendingPoint, "desktop transition")
        c.desktopChangePending = false
        step(pendingPoint, "after desktop transition")
        check(c.lastCursorSpeed == 0, "desktop transition resumes from current pointer")

        c.menuOpen = true
        let menuPoint = CGPoint(x: pendingPoint.x + 400, y: pendingPoint.y)
        step(menuPoint, "menu tracking")
        // Closing a menu can happen without an intervening tick.
        cursor = CGPoint(x: menuPoint.x + 500, y: menuPoint.y)
        c.menuOpen = false
        step(cursor, "after menu")
        check(c.lastCursorSpeed == 0, "menu close reseeds pointer baseline")

        c.refuge = area
        let refugePoint = CGPoint(x: cursor.x + 500, y: cursor.y + 200)
        step(refugePoint, "refuge")
        c.refuge = nil
        step(refugePoint, "after refuge")
        check(c.lastCursorSpeed == 0, "refuge tick cannot leave stale motion on return")
        let delayedPoint = CGPoint(x: refugePoint.x - 300, y: refugePoint.y)
        step(delayedPoint, dt: 0.8, "after suspended timer")
        check(c.lastCursorSpeed == 0, "suspended timer resumes without fictitious speed")

        // Stress the replacement invariant with a finishing one-shot source
        // playing in idle. Shipped idle loops; the explicit fixture makes the
        // old finished flag true, rather than merely checking a normal wrap.
        c.enterState(.idle, clip: "greeting", now: time)
        c.clipTime = c.pack.clip("greeting").spec.duration - 0.01
        let before = c.playbackGeneration
        c.reminders = [LocalReminder(kind: .rest, fireAt: date - 1)]
        c.nextReminderPresentation = 0
        step(delayedPoint, "due reminder replacing finished prior sample", oneRead: false)
        check(c.playbackGeneration == before + 1 && c.state == .action && c.activeClipID == "look" &&
              c.frameIndex == 0 && c.clipTime == 0 && c.reminders.isEmpty,
              "finished old sample must not complete new reminder look")
        step(delayedPoint, "following reminder action")
        check(c.playbackGeneration == before + 1 && c.activeClipID == "look" && c.clipTime > 0,
              "new reminder action advances on next tick")
        print("PASS real controller uses one cursor/buttons snapshot through protection/menu/refuge, stall and reminder replacement")
    }
}

func verifySimulationCorePlans() {
    check(ClipID("walk").playback(hasRightGait: true, facingLeft: false).rawValue == "rightwalk" &&
          ClipID("walk").playback(hasRightGait: true, facingLeft: true).rawValue == "walk" &&
          ClipID("walk").playback(hasRightGait: false, facingLeft: false).rawValue == "walk" &&
          ClipID("custom-extra").playback(hasRightGait: true, facingLeft: false).rawValue == "custom-extra",
          "logical gait ID resolves only declared right-gait variants")

    var machine = CompanionStateMachine()
    machine.travel.walk.goal = 300
    machine.travel.approaching = CGPoint(x: 400, y: 50)
    machine.travel.visit = Visit(id: 10, point: CGPoint(x: 100, y: 200))
    machine.travel.hop = HopProgress(path: SillHop(from: .zero, to: CGPoint(x: 20, y: 40), scale: 1, ceiling: 100))
    machine.travel.drop = DropPlan(cause: .release, height: 100, scale: 1, downward: 0, start: 31)
    machine.enter(.falling, clip: ClipID("rise"), autonomous: false)
    check(machine.travel.walk.goal == nil && machine.travel.approaching == nil && machine.travel.hop == nil &&
          machine.travel.drop != nil && machine.travel.visit?.id == 10,
          "falling keeps only relevant travel and staged visit")
    let falling = machine.activity
    machine.rephase(.landing)
    check(machine.activity.phase == .landing && machine.activity.logicalClip == falling.logicalClip &&
          machine.activity.generation == falling.generation + 1,
          "contact rephase updates phase and generation without replacing logical asset")
    machine.enter(.action, clip: ClipID("greeting"), autonomous: true)
    check(machine.activity.autonomous && machine.activity.logicalClip.rawValue == "greeting" &&
          machine.travel.drop == nil,
          "state and logical clip transition together and clear old descent")

    guard let plan = WalkPlan.planned(from: 200, to: 400, edges: 300, speed: 50, halfSeconds: 0.6,
                                     startSpan: 43.333333, fixedSpan: 60, facingLeft: false, previousGaitTime: 5) else {
        check(false, "valid authored walk plan"); return
    }
    check(plan.cycles == 5 && plan.goal == 410 && plan.span == 150 && plan.duration == 3 &&
          abs(plan.origin - 243.333333) < 1e-6 && plan.gaitClipTime == 5,
          "walk plan uses authored full cycles and retains reference clock")
    let bounded = WalkPlan.planned(from: 400, to: 100, edges: 100, speed: 50, halfSeconds: 0.6,
                                   startSpan: 43.333333, fixedSpan: 60, facingLeft: true, previousGaitTime: 0)
    check(bounded?.cycles == 1 && bounded?.goal == 310, "left travel respects available authored braking distance")
    for speed in [CGFloat.zero, .nan] {
        check(WalkPlan.planned(from: 0, to: 200, edges: 300, speed: speed, halfSeconds: 0.6,
                               startSpan: 43, fixedSpan: 60, facingLeft: false, previousGaitTime: 0) == nil,
              "invalid gait speed is rejected rather than trapping")
    }

    let intents = CompanionBrain.idleIntents(canVisit: true, canPlayLife: true, canWander: true)
    check(intents.count == 3 && intents[0] == .visitWindow && intents[1] == .lifeAction && intents[2] == .wander,
          "brain preserves ordered visit, life and wandering opportunities")
    check(CompanionBrain.awayIntent(away: 45, stage: 0, hour: 12) == .noticeAway &&
          CompanionBrain.awayIntent(away: Rules.awayDrowsyAfter(hour: 12), stage: 1, hour: 12) == .drowsy &&
          CompanionBrain.awayIntent(away: 149, stage: 2, hour: 12) == .waitForNap &&
          CompanionBrain.awayIntent(away: 150, stage: 2, hour: 12) == .finishNap,
          "away decision preserves notice, nap and recovery priorities")

    let pack = p.pack!
    func request(previous: PetState, next: PetState, clip: String, planned: Bool = false,
                 reduced: Bool = false) -> TransitionRequest {
        TransitionRequest(previous: previous, next: next, logicalClip: ClipID(clip),
                          firstFrame: 0, plannedStop: planned, flipped: false,
                          alphaThreshold: pack.manifest.alphaThreshold, builtIn: pack.builtInPoses,
                          reduceMotion: reduced, interruption: nil, previousCrossfadeDuration: 0.18,
                          canSettle: true, canFlight: true, drop: nil, bodyScale: 1)
    }
    let stop = pack.clip("stop")
    let early = DisplaySample(clip: pack.clip("start"), index: 5, flipped: false)
    let cruise = DisplaySample(clip: pack.clip("walk"), index: 5, flipped: false)
    let interruptedStart = CompanionTransitions.planTransition(from: early, to: stop,
        request: request(previous: .startWalk, next: .stopWalk, clip: "stop"))
    check((10...17).contains(interruptedStart.entry.index), "manual early start interruption matches late brake region")
    let interruptedWalk = CompanionTransitions.planTransition(from: cruise, to: stop,
        request: request(previous: .walk, next: .stopWalk, clip: "stop"))
    check((0...9).contains(interruptedWalk.entry.index), "manual cruise interruption matches early brake region")
    let planned = CompanionTransitions.planTransition(from: cruise, to: stop,
        request: request(previous: .walk, next: .stopWalk, clip: "stop", planned: true))
    check(planned.entry.index == 0, "planned authored braking starts at first frame")
    let held = DisplaySample(clip: pack.clip("wriggle"), index: 0, flipped: false)
    let settle = CompanionTransitions.planTransition(from: held, to: pack.clip("sit"),
        request: request(previous: .idle, next: .sitDown, clip: "sit", reduced: true))
    check(settle.releaseBridge?.rawValue == "settle" && settle.blend && settle.duration == 0.001,
          "held-to-seat bridge stays calibrated and reduced motion makes the existing crossfade near direct")

    let spec = pack.clip("walk").spec
    let expected = CompanionSchedule.sample(spec, time: 0.2, phase: 0, stretchLimit: nil, alignFrames: true)
    let actual = CompanionAnimator.sample(state: .walk, logicalClip: ClipID("walk"), spec: spec,
        time: 0.2, phase: 0, hop: nil, drop: nil, stretchLimit: nil, alignFrames: true)
    check(actual == expected, "extracted animator retains ordinary frame sampling")
    print("PASS logical clips, atomic state, authored walk plans, pure transitions, animator and brain ordering")
}

func verifyDesktopMotionContracts() {
    check(MotionEasing.smoothstep(-1) == 0 && MotionEasing.smoothstep(0.5) == 0.5 &&
          MotionEasing.smoothstep(2) == 1, "ease is bounded")
    check(RiseReference.index(pose: 31, frames: 12) == 10 &&
          RiseReference.departureFrame(frames: 12) == 9 &&
          RiseReference.departureFrame(frames: 36) == 31,
          "pose rounds but physical departure uses reference-frame floor")

    let unbounded = DropPlan(cause: .release, height: 800, scale: 1, downward: 0, start: 31, x: 500)
    check(unbounded.horizontal(at: 0) == 500 && unbounded.horizontal(at: unbounded.duration) == 500,
          "absent horizontal bounds do not move a stationary release to origin")
    let edge = DropPlan(cause: .release, height: 800, scale: 1, downward: 120, start: 31,
                        x: 545, horizontal: 900, bounds: 100...550)
    check(edge.horizontal(at: edge.duration) == 550, "explicit screen bounds clamp release drift")
    for cause in [DropCause.release, .departure, .lostSupport, .interrupted] {
        for scale in [0.75, 1.0, 1.5] {
            for height in [0.0, 4, 80, 800] {
                for start in [0.0, 31.0] {
                    let plan = DropPlan(cause: cause, height: height, scale: scale, downward: 120, start: start)
                    let ctx = "\(cause.rawValue) scale=\(scale) height=\(height) start=\(start)"
                    check(plan.remaining(at: 0) == height && plan.remaining(at: plan.contactTime) == 0 &&
                          plan.duration >= plan.contactTime, "drop contact endpoints " + ctx)
                    var previous = height
                    for i in 0...120 {
                        let t = plan.contactTime * Double(i) / 120
                        let remaining = plan.remaining(at: t)
                        check(remaining.isFinite && remaining >= 0 && remaining <= previous + 1e-8,
                              "drop remains monotonic and finite " + ctx)
                        check(plan.pose(at: t).isFinite && (0...35).contains(plan.pose(at: t)),
                              "drop pose bounded " + ctx)
                        previous = remaining
                    }
                    check(abs(plan.pose(at: plan.contactTime) - plan.contactPose) < 1e-8 &&
                          (0..<24).contains(plan.index(at: plan.duration, frames: 24)),
                          "contact pose and alternate pack frame range " + ctx)
                }
            }
        }
    }

    for (from, to) in [(CGPoint(x: 100, y: 10), CGPoint(x: 200, y: 600)),
                       (CGPoint(x: 200, y: 600), CGPoint(x: 90, y: 10))] {
        let hop = SillHop(from: from, to: to, scale: 1, ceiling: 650)
        check(hop.point(0) == from && hop.point(hop.prepare) == from &&
              hop.point(hop.duration) == to && hop.point(hop.duration + 1) == to,
              "upward and deep downward hop land exactly at endpoint")
        for i in 0...120 {
            let point = hop.point(hop.duration * Double(i) / 120)
            check(point.x.isFinite && point.y.isFinite &&
                  (min(from.x,to.x)-1e-8...max(from.x,to.x)+1e-8).contains(point.x) &&
                  point.y >= min(from.y,to.y)-1e-8 && point.y <= 650 + 1e-8,
                  "hop trajectory stays finite within lateral bounds and ceiling")
        }
    }

    let velocity = CGVector(dx: 950, dy: 0)
    var initialThirtyHz = FollowThrough()
    check(initialThirtyHz.sample(velocity, time: 0, scale: 1) == nil &&
          initialThirtyHz.sample(velocity, time: 1.0 / 30, scale: 1) == nil &&
          initialThirtyHz.sample(velocity, time: 2.0 / 30, scale: 1) == 3 &&
          initialThirtyHz.sample(velocity, time: 3.0 / 30, scale: 1) == 0,
          "constant 30 Hz wind starts neutral and builds sustained deflection")
    var follow = FollowThrough()
    check(follow.sampleDirection(velocity, time: 1, scale: 1) == nil &&
          follow.sampleDirection(velocity, time: 1 + 1.0 / 60, scale: 1) == nil,
          "new high constant velocity seeds baseline without artificial acceleration")
    var restarted = FollowThrough()
    restarted.reset(velocity: velocity, time: 1, scale: 1)
    check(restarted.sampleDirection(velocity, time: 1 + 1.0 / 60, scale: 1) == nil,
          "explicit reset seeds the same velocity")
    for i in 2...60 {
        let t = 1 + Double(i) / 60
        check(follow.sampleDirection(velocity, time: t, scale: 1) ==
              restarted.sampleDirection(velocity, time: t, scale: 1), "reset and initial sampling share direction evolution")
    }
    check(follow.sampleDirection(velocity, time: 3, scale: 1) == nil &&
          follow.sampleDirection(velocity, time: 3 + 1.0 / 60, scale: 1) == nil,
          "post-stall constant velocity has no fictitious impulse")
    check(WindFrameGroup.index(for: .lateral(hair: 0, cloth: 0)) == nil &&
          WindFrameGroup.index(for: .lateral(hair: -1, cloth: -1)) == 0 &&
          WindFrameGroup.index(for: .lateral(hair: 1, cloth: 1)) == 7 &&
          WindFrameGroup.index(for: .vertical(upward: true)) == 8 &&
          WindFrameGroup.index(for: .vertical(upward: false)) == 9,
          "typed spring directions map exactly to authored ten wind groups")

    var drag = DragMotion()
    drag.begin(.zero, at: 0)
    drag.sample(CGPoint(x: 100, y: -100), at: 0.1)
    let down = drag.release(at: 0.1)
    check(down.horizontal > 0 && down.downward > 0, "signed horizontal and positive downward release")
    drag.begin(.zero, at: 1)
    drag.sample(CGPoint(x: -100, y: 100), at: 1.1)
    let up = drag.release(at: 1.1), stale = drag.release(at: 1.4)
    check(up.horizontal < 0 && up.downward == 0 && stale.horizontal == 0 && stale.downward == 0,
          "upward motion has no downward impulse and stale throw expires")

    let rect = CGRect(x: 450, y: 100, width: 144, height: 156)
    let desktop = CGRect(x: 0, y: 0, width: 1200, height: 800)
    for sign in [-1.0, 1.0] as [CGFloat] {
        var curiosity = Curiosity()
        let first = CGPoint(x: rect.midX + sign * rect.width * 3.1, y: rect.midY)
        _ = curiosity.observe(first, frame: rect, area: desktop, dt: 0.05, eligible: true)
        let next = CGPoint(x: first.x + sign * 4, y: first.y)
        var invited: CGFloat?
        for _ in 0..<20 {
            if let stop = curiosity.observe(next, frame: rect, area: desktop, dt: 0.05, eligible: true) {
                invited = stop; break
            }
        }
        guard let invited else { check(false, "far cursor invitation"); return }
        check((invited - rect.minX) * sign > 0 && abs(invited - rect.minX) <= rect.width * 1.65 + 1e-8 &&
              (desktop.minX...desktop.maxX-rect.width).contains(invited),
              "invitation target stays within one bounded authored travel on both sides")
    }
    print("PASS release axes, bounded physics, drop contacts, deep downward hop, wind seed/map, and curiosity cap")
}

verifyGaitCadenceAndHandoff()
verifyTickRatesAndStallRecovery()
verifyDragSwayAndInverseMask()
verifyHeldVariantDebounce()
verifySeatEasingAndDropPlan()
verifyCursorSamplerAndSnapshot()
verifyTickInputLifecycle()
verifySimulationCorePlans()
verifyDesktopMotionContracts()

func verifySharedMotionVectors() throws {
    struct Walk: Decodable { let elapsed, remaining, expected: Double }
    struct Sway: Decodable { let vx, dt, freedom, angle: Double; let held: Bool }
    struct Scheduler: Decodable { let rnd: Double; let stretch: Bool; let available: [String]; let remember, expected: String }
    struct FrameTime: Decodable { let elapsed, expected: Double }
    struct Energy: Decodable { let raw: String; let minutes: Double }
    struct Visibility: Decodable { let manual, timed, rule, quiet, autonomous: Bool; let status, action: String }
    struct Tap: Decodable { let time: Double; let repeatTap: Bool }
    struct Member: Decodable { let path: String; let allowed: Bool }
    struct Vectors: Decodable {
        let walk: [Walk], sway: [Sway], scheduler: [Scheduler]
        let frameTimes: [FrameTime], energyInput: [Energy], visibility: [Visibility], taps: [Tap], members: [Member]
    }
    let file = PetRuntime.resources!.deletingLastPathComponent().appendingPathComponent("shared/tests/motion_vectors.json")
    let vectors = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: file))
    for item in vectors.frameTimes {
        check(abs(Polish.clampFrameDt(item.elapsed) - item.expected) < 1e-9, "shared frame time")
    }
    for item in vectors.energyInput {
        let result = Polish.validateManualEnergy(item.raw, cancelled: false)
        check(result.ok == (item.minutes > 0) && result.minutesToFull == item.minutes, "shared energy input")
    }
    for item in vectors.visibility {
        var status = Product.StatusInput()
        status.pass = .init(preferenceManual: item.manual, timed: item.timed, rule: item.rule)
        status.quiet = item.quiet
        let rules = Polish.resolveRules(.init(), .init(manual: item.manual, timed: item.timed, rule: item.rule),
                                        .init(quiet: item.quiet))
        check(rules.autonomous == item.autonomous && Product.statusSummary(status) == item.status &&
              Product.MenuControls(status).primary.title == item.action, "shared visibility and menu")
    }
    var taps = TapRepeat()
    for item in vectors.taps { check(taps.note("coat", now: item.time) == item.repeatTap, "shared repeat tap") }
    for item in vectors.members { check(Polish.packPathSafe(item.path) == item.allowed, "shared pack path") }
    print("PASS shared frame, energy, visibility, tap and path vectors")
    for item in vectors.walk {
        check(abs(walkEaseFactor(elapsed: item.elapsed, remaining: item.remaining) - item.expected) < 1e-9, "shared walk")
    }
    var sway = DragSway()
    sway.grip = CGPoint(x: 0.514, y: 0.618)
    for step in vectors.sway {
        sway.advance(vx: step.vx, dt: step.dt, held: step.held, freedom: step.freedom)
        check(abs(sway.angle - step.angle) < 1e-9, "shared pendulum vector")
    }
    for step in vectors.scheduler {
        var scheduler = BehaviorScheduler()
        if !step.remember.isEmpty { scheduler.remember(step.remember) }
        check(scheduler.pick(rnd01: step.rnd, hour: 14, contacts: 0, stretch: step.stretch,
                              poses: false, idleAway: 0, available: { step.available.contains($0) }) == step.expected,
              "shared scheduler vector")
    }
    print("PASS shared motion vectors (walk, pendulum, scheduler)")
}
try verifySharedMotionVectors()
