import AppKit
import Foundation
import CoreGraphics

// Sample the pointer independently of gameplay/presentation. In particular,
// refuge, menus and held-state early exits still update its history.
struct CursorMotionSample {
    let distance: Double
    let speed: Double
}

struct CursorSampler {
    private var last: CGPoint?
    private var time: Double?

    mutating func sample(_ cursor: CGPoint, at now: Double) -> CursorMotionSample {
        defer { last = cursor; time = now }
        guard let last, let time, now >= time else { return .init(distance: 0, speed: 0) }
        let distance = hypot(cursor.x - last.x, cursor.y - last.y)
        let elapsed = now - time
        // After a suspended timer, motion is observable but its speed is not.
        let speed = elapsed > 0.5 ? 0 : distance / max(0.008, elapsed)
        return .init(distance: distance, speed: speed)
    }

    mutating func reset(to cursor: CGPoint, at now: Double) {
        last = cursor
        time = now
    }
}

struct InputSnapshot {
    let now: Double
    let date: Date
    let cursor: CGPoint
    let buttons: Int
    let motion: CursorMotionSample

    var buttonsDown: Bool { buttons != 0 }

    static func capture(using sampler: inout CursorSampler) -> InputSnapshot {
        let now = PetRuntime.uptime()
        let date = PetRuntime.now()
        let cursor = PetRuntime.cursor()
        let buttons = PetRuntime.buttons()
        return .init(now: now, date: date, cursor: cursor, buttons: buttons,
                     motion: sampler.sample(cursor, at: now))
    }
}

// Tick loop, playback, cursor handling, and state machine.
extension Companion3D {
    func enterState(_ next: PetState, clip id: String, now: Double, firstFrame: Int = 0, autonomous: Bool = false, interruption: CompanionTransitions.Exit? = nil, plannedStop: Bool = false) {
        patAt = nil
        if next != .startWalk && next != .walk && next != .stopWalk { approaching=nil }
        if next != .falling && next != .landing { drop = nil }
        if next != .walk && next != .startWalk && next != .stopWalk { walkGoal = nil }
        if next != .hopping { hop = nil }
        let asset = playbackID(id)
        let c = pack.clip(asset)
        if c.spec.id != asset {
            if panel != nil && refuge == nil { dropToFloor(now: now) }
            else { enterState(.idle, clip: "idle", now: now) }
            return
        }
        // If interrupted, start from the dominant visible layer, not a barely
        // visible target. Only looping clips can change their entry phase.
        interaction.interrupt()
        let source = view.blend < 0.5 ? view.previousSample : view.sample
        let flip = !pack.hasRightGait && Self.walkFlip(facingLeft: facingLeft, clip: id)
        var targetFrame = DisplaySample(clip:c, index:min(c.spec.frames-1,max(0,firstFrame)), flipped:flip)
        if let source {
            var change = targetFrame.difference(from: source, threshold: pack.manifest.alphaThreshold)
            // A manual interruption need not coincide with double support.
            // Find the closest part of the deceleration, including a partial turn.
            if next == .stopWalk && !plannedStop && firstFrame == 0 && c.spec.frames >= 18 {
                let early = state == .startWalk && source.index < 8
                let indices = early ? 10...17 : 0...9
                var score = Double.infinity
                for i in indices {
                    let frame=DisplaySample(clip:c,index:i,flipped:flip)
                    let cost=frame.difference(from:source,threshold:pack.manifest.alphaThreshold)
                    if cost < score { targetFrame=frame; score=cost }
                }
                change=score
            }
            if (next == .idle || next == .perched) && firstFrame == 0 && c.spec.loop && source.clip.spec.id != id {
                var best = targetFrame, score = change
                for i in stride(from:1,to:c.spec.frames,by:1) {
                    let candidate=DisplaySample(clip:c,index:i,flipped:flip)
                    let d=candidate.difference(from:source,threshold:pack.manifest.alphaThreshold)
                    if d < score { score=d; best=candidate }
                }
                if score + 0.008 < change { targetFrame=best; change=score }
            }
            let gait = next == .walk || next == .stopWalk || next == .startWalk
            let patCut = pack.builtInPoses && (id == "seatpat" || source.clip.spec.id == "seatpat")
            let blend = !patCut && interruption != .direct && Polish.allowCrossfade(prevFlip: source.flipped, nextFlip: targetFrame.flipped,
                                              prevClip: source.clip.spec.id, nextClip: c.spec.id,
                                              instantImpact: next == .landing, reduceMotion: reduceMotionEnabled)
            let large = Polish.largePoseChange(prevClip: source.clip.spec.id, nextClip: c.spec.id) || Polish.dissimilarPose(change)
            crossfadeDuration = (!blend || next == .landing || reduceMotionEnabled) ? 0.001 : (large ? 0.06 : (gait ? 0.12 : 0.18))
            if interruption == .briefBlend { crossfadeDuration = min(0.06, crossfadeDuration) }
            if blend {
                view.previousSample = source
                view.prevImage = source.clip.images[source.index]
                view.prevFlipX = source.flipped
                crossfadeElapsed = 0
                view.crossfadeAlpha = 0
            } else {
                view.endBlend()
                crossfadeElapsed = crossfadeDuration
            }
        } else {
            view.endBlend()
            crossfadeElapsed = crossfadeDuration
        }
        releaseBridge = nil
        releaseBridgeClip = nil
        view.releasePose=nil
        view.releaseStrength=0
        if CompanionSchedule.isHeldClip(source?.clip.spec.id ?? "") {
            if next == .sitDown && pack.hasClip("settle") { releaseBridge = "settle" }
            if next == .falling, let plan=drop, plan.cause == .release {
                let curve = Polish.landingCurve(height: Double(plan.height), impactSpeed: plan.topSpeed, scale: Double(bodyScale))
                if curve.flightBlend >= 0.55 && pack.hasClip("flight") { releaseBridge = "flight" }
            }
        }
        if releaseBridge=="settle", !reduceMotionEnabled, let source, !source.flipped,
           let pose=pack.releasePose(source.clip.spec.id,source.index) {
            view.releasePose=pose
            view.releaseStrength=1
        }
        if releaseBridge=="flight", !reduceMotionEnabled, let source, !source.flipped {
            releaseBridgeClip=pack.flightBridge(source.clip.spec.id,source.index)
        }
        if releaseBridge != nil {
            view.endBlend()
        }
        if next == .action && id == "stretch" { stretchGuardUntil = now + 0.3 }
        playbackGeneration &+= 1
        state = next
        autonomousAction = next == .action && autonomous
        activeClipID = id
        clipTime = (next == .stopWalk || next == .action) ? Double(targetFrame.index)/c.spec.fps : 0
        gaitClipTime = (id == "start" || id == "stop") ? gaitReferenceFrame(id,time:clipTime,spec:c.spec) : clipTime*30
        phaseOffset = targetFrame.index
        frameIndex = phaseOffset
        pack.setActiveClip(asset)
        if let bridge=releaseBridge {
            let transition=releaseBridgeClip ?? pack.clip(bridge)
            if transition.spec.id==bridge { targetFrame=DisplaySample(clip:transition,index:0,flipped:false) }
        }
        view.setFrameSample(targetFrame)
        if timer != nil { scheduleTickTimer() }
        if statusItem != nil { syncMenu() }

        // Prefetch likely next clip asynchronously so transitions never hitch
        switch next {
        case .startWalk:
            pack.prefetch(playbackID("walk"))
            pack.prefetch(playbackID("stop"))
            pack.prefetch("idle")
        case .walk:      pack.prefetch(playbackID("stop"))
        case .sitDown:   pack.prefetch("perch")
        case .hopping:   pack.prefetch("sit")
        case .perched:
            if id=="perch" && canRespond && lifeEnabled {
                if pack.hasClip("swing") { pack.prefetch("swing") }
                if pack.hasClip("seattilt") { pack.prefetch("seattilt") }
            }
            else {pack.prefetch("rise")}
        case .stopWalk, .rising, .action: pack.prefetch("idle")
        case .idle, .falling, .landing: break
        }
    }

    private var walkDuration: Double { max(0.20, Double(walkCycles) * walkHalfSeconds) }

    var stopDistance: CGFloat { pack.usesPoseGaitClock ? gaitSpan("stop",left:facingLeft) : strideSpeed * 10/30 }

    var minimumWalk: CGFloat {
        guard pack.usesPoseGaitClock else { return strideSpeed * (26+10)/30 + 2 }
        return max(gaitSpan("start",left:true)+gaitSpan("stop",left:true),
                   gaitSpan("start",left:false)+gaitSpan("stop",left:false)) + 2
    }

    func beginStopWalk(now: Double) {
        guard state == .startWalk || state == .walk else { return }
        if state == .startWalk {
            if let spec = pack.clipSpec(playbackID("start")) ?? pack.clipSpec("idle") {
                let f = gaitReferenceFrame("start",time:clipTime,spec:spec)
                walkSpeed = Double(strideSpeed) * CompanionSchedule.startSpeedFraction(frame: f)
            }
        }
        // Select the deceleration phase before creating the display sample.
        // Rendering, hit testing and gait travel must start on the same frame.
        let fraction = min(1, max(0, walkSpeed / Double(strideSpeed)))
        var first = 0
        if fraction < 0.92 {
            if let spec = pack.clipSpec(playbackID("stop")) ?? pack.clipSpec("idle") {
                first = Int(((1 - fraction) * Double(spec.frames - 1)).rounded())
            }
        }
        enterState(.stopWalk, clip: "stop", now: now, firstFrame: first)
    }

    func planWalk(to x:CGFloat, in area:CGRect, now:Double) -> Bool {
        let right = max(area.minX,area.maxX-panel.frame.width)
        let goal = min(right,max(area.minX,x))
        let delta = goal-position.x
        guard abs(delta) >= minimumWalk else { return false }
        let wantLeft = delta < 0
        if walking && wantLeft != facingLeft {
            pendingWalkLeft = wantLeft
            deferredWalk = goal
            turnDelay.start()
            if state != .stopWalk { beginStopWalk(now: now) }
            return true
        }
        if wantLeft != facingLeft && turnDelay.remaining == 0 && deferredWalk == nil {
            pendingWalkLeft = wantLeft
            deferredWalk = goal
            turnDelay.start()
            return true
        }
        facingLeft = wantLeft
        deferredWalk = nil
        turnDelay.cancel()
        walkSpeed = 0
        let spec = pack.clipSpec(playbackID("walk"))
        walkHalfSeconds = pack.usesPoseGaitClock ?
            (spec.map { Double(max(1,$0.frames/2))/max(1,$0.fps) } ?? 0.6) : 0.6
        let stride = strideSpeed*CGFloat(walkHalfSeconds)
        let edges = facingLeft ? position.x-area.minX : right-position.x
        let startSpan = pack.usesPoseGaitClock ? gaitSpan("start",left:wantLeft) : strideSpeed*26/30
        let fixed = pack.usesPoseGaitClock ? startSpan + gaitSpan("stop",left:wantLeft) : strideSpeed*36/30
        let count = Int(max(0,((abs(delta)-fixed)/stride).rounded()))
        walkCycles = min(count,Int(max(0,((edges-fixed)/stride).rounded(.down))))
        let sign:CGFloat=facingLeft ? -1 : 1
        walkGoal = position.x + sign*(fixed+stride*CGFloat(walkCycles))
        walkElapsed=0
        walkSpan=stride*CGFloat(walkCycles)
        walkOrigin=position.x+sign*startSpan
        // The 15 fps walk loop was authored at this speed.
        enterState(.startWalk,clip:"start",now:now)
        return true
    }

    func chooseTarget(in rect: CGRect, now: Double = PetRuntime.uptime()) {
        let reach = min(rect.width*0.6,strideSpeed*CGFloat(PetRuntime.random(3.0...7.0)))
        let left = position.x-rect.minX
        let right = rect.maxX-panel.frame.width-position.x
        let directions = [(-1.0,left),(1.0,right)].filter { $0.1 >= minimumWalk }
        guard !directions.isEmpty else { stateTimeLeft = 5; return }
        let direction = directions[PetRuntime.randomIndex(directions.count)]
        let length = CGFloat(PetRuntime.random(minimumWalk...max(minimumWalk,min(reach,direction.1))))
        if !planWalk(to:position.x+direction.0*length,in:rect,now:now) {
            stateTimeLeft = 3
        }
    }

    func visitTarget(in area:CGRect) -> CGPoint? {
        guard let planned = visit, let hit = sill(at:planned.point),
              hit.id == planned.id, abs(hit.box.maxY-planned.point.y) < 3 else { return nil }
        let box = hit.box, x = hit.x
        let origin = CGPoint(x:x-panel.frame.width*CGFloat(pack.manifest.sitXFrac),
                             y:box.maxY-panel.frame.height*CGFloat(pack.manifest.seatYFrac))
        let rise = origin.y-floorOrigin(in:area)
        guard origin.x >= area.minX, origin.x+panel.frame.width <= area.maxX,
              origin.y+panel.frame.height <= area.maxY,
              rise >= 0, rise <= 2.0*panel.frame.height else { return nil }
        return origin
    }

    func startVisit(_ planned:(CGWindowID,CGPoint), in area:CGRect, now:Double) {
        visit = planned
        guard let goal = visitTarget(in:area) else { visit = nil; return }
        if !planWalk(to:goal.x,in:area,now:now) { launch(in:area,now:now) }
    }

    func launch(in area:CGRect, now:Double) {
        guard let goal = visitTarget(in:area), abs(goal.x-position.x) <= minimumWalk+3,
              let planned = visit else { rest(now); return }
        if goal.y-position.y <= 4 && abs(goal.x-position.x)<4 {
            if !tryPerch(at:planned.point,expected:planned.id) { rest(now) }
            return
        }
        let rise = pack.clip("rise")
        guard rise.spec.id == "rise" else { rest(now); return }
        facingLeft = false
        checkedLaunch = false
        checkedCrest = false
        let path = SillHop(from:position,to:goal,scale:bodyScale,
                           ceiling:area.maxY-panel.frame.height)
        hop = path
        enterState(.hopping,clip:"rise",now:now,firstFrame:path.index(0,frames:rise.spec.frames))
    }

    func rest(_ now:Double) {
        visit = nil
        facingLeft = false
        walkSpeed = 0
        enterState(.idle,clip:"idle",now:now)
        stateTimeLeft = PetRuntime.random(2.5...5.0)
    }

    private func advanceHop(in area:CGRect, now:Double) {
        guard let path = hop, let planned = visit else { dropToFloor(now:now); return }
        let leaving = !checkedLaunch && clipTime >= path.prepare
        let crest = !checkedCrest && clipTime >= path.prepare + path.flight*0.65
        if leaving || crest {
            guard let end = visitTarget(in:area), hypot(end.x-path.to.x,end.y-path.to.y)<3 else {
                if leaving { rest(now) }
                else { dropToFloor(now:now,cause:.lostSupport) }
                return
            }
            if leaving { checkedLaunch = true }
            if crest { checkedCrest = true }
        }
        position = path.point(clipTime)
        panel.setFrameOrigin(position)
        if clipTime >= path.duration {
            guard visitTarget(in:area) != nil, tryPerch(at:planned.point,expected:planned.id) else {
                dropToFloor(now:now,cause:.lostSupport)
                return
            }
        }
    }

    func canPatHead(buttons: Int? = nil) -> Bool {
        guard queuedAction == nil, singleTap == nil, patAt == nil, !menuOpen,
              !dragged, held != nil || (buttons ?? PetRuntime.buttons()) == 0 else { return false }
        if (state == .idle || autonomousAction) && seat == nil { return true }
        return seat != nil && activeClipID != "seatpat" && (state == .perched || state == .sitDown)
    }

    func handleStroke(at cursor: CGPoint, now: Double, buttons: Int? = nil) -> Bool {
        let pressed = held != nil
        guard hoverBar?.tracking != true, pendingTap == nil, strokesEnabled, !quiet, !reduceMotionEnabled, canRespond, canPatHead(buttons: buttons),
              pressed || !effectiveLowPower, view.prevImage == nil, panel.frame.contains(cursor) else {
            interaction.interrupt()
            return false
        }
        let local = view.convert(panel.convertPoint(fromScreen:cursor),from:nil)
        let w=view.bounds.width, h=view.bounds.height
        guard w > 0, h > 0, view.visibleAlpha(at:local)*255 > CGFloat(pack.manifest.alphaThreshold) else {
            interaction.interrupt()
            return false
        }
        guard let result = interaction.sample(x:local.x/w, y:local.y/h, seated:seat != nil, now:now,
                                              pressed:pressed, lowPower:effectiveLowPower, speed:lastCursorSpeed)
        else { return false }
        candidate = nil
        social.contact(now)
        var reply: String
        let spoken: Bool
        switch result {
        case .head(let response):
            spoken = speak("pat")
            reply = pack.hasClip("nuzzle") && social.contacts >= 3 &&
                (response == "look" || (social.contacts == 8 && response == "drowsy")) ? "nuzzle" : response
        case .body(let response):
            spoken = speak("coat")
            reply = response
            _ = inactivity.observe(now:now, userMoved:true)
            life.noteInteraction()
            life.remember(reply)
        }
        if seat != nil {
            if pack.hasClip("seatpat") { seatedReply(.head) }
            return true
        }
        if reply == "nuzzle" && !pack.hasClip(reply) { reply = "look" }
        triggerAction(reply)
        if !spoken {
            switch reply {
            case "nuzzle","look": break
            case "greeting": respond("♪",.systemPink)
            case "tuck": respond("✦",.systemOrange)
            default: respond("zZ",.systemIndigo)
            }
        }
        return true
    }

    // Explicit-time entry point used by input tests and non-tick callers.
    func handleWelcome(at cursor: CGPoint, now: Double) -> Bool {
        let input = InputSnapshot(now: now, date: PetRuntime.now(), cursor: cursor,
                                  buttons: PetRuntime.buttons(), motion: cursorSampler.sample(cursor, at: now))
        lastCursorSpeed = input.motion.speed
        return handleWelcome(input)
    }

    private func handleWelcome(_ input: InputSnapshot) -> Bool {
        let welcome = inactivity.observe(now: input.now, userMoved: input.motion.distance > 2.5 || input.buttonsDown)
        guard welcome, canAutonomous else { return false }
        guard state == .idle, seat == nil, refuge == nil else { return false }
        if reminderHoldsSpeech(at: input.date) { return false }
        playWelcome(now: input.now)
        return true
    }

    private func playWelcome(now: Double) {
        let reply = Rules.returnClip(contacts: social.contacts, poses: pack.hasPoses, nuzzle: pack.hasClip("nuzzle"))
        life.remember(reply)
        life.noteInteraction()
        enterState(.action, clip: reply, now: now, autonomous: true)
        let spoken = speak("return")
        if !spoken && social.contacts < 3 { respond("♪", .systemPink) }
    }

    func isProtectedTitlebar(_ point: CGPoint) -> Bool {
        seat != nil && Safety.titlebarStrip(trackedWindow).contains(point)
    }

    func acceptsPointer(at cursor: CGPoint) -> Bool {
        guard status.interactive, !passThrough, panel.frame.contains(cursor) else { return false }
        if isProtectedTitlebar(cursor) { return false }
        if nearTapAnchor(cursor) { return true }
        let point = view.convert(panel.convertPoint(fromScreen: cursor), from: nil)
        return view.visibleAlpha(at: point) * 255 > CGFloat(pack.manifest.alphaThreshold)
    }

    @discardableResult
    func updateHit(at cursor: CGPoint, buttons: Int? = nil) -> Bool {
        // A button already held outside the pet must not acquire a new drag target.
        let externalDrag = held == nil && (buttons ?? PetRuntime.buttons()) != 0
        let hit = !externalDrag && acceptsPointer(at: cursor)
        let ignore = !status.interactive || passThrough || (held == nil && !menuOpen && !hit)
        if panel.ignoresMouseEvents != ignore { panel.ignoresMouseEvents = ignore }
        return hit
    }

    @objc func tick() {
        let input = InputSnapshot.capture(using: &cursorSampler)
        lastCursorSpeed = input.motion.speed
        guard shielded == false, !desktopChangePending else { return }
        let now = input.now
        // The 8 Hz power-saving timer normally advances by 125 ms. Use the
        // real clock for playback, protect motion from long stalls and wake.
        let elapsed = max(0, now - previousTime)
        let dt = elapsed > 0.5 ? 0 : Polish.clampFrameDt(elapsed)
        previousTime = now
        life.tick(dt)
        squash.advance(dt)
        if held == nil { sway.advance(vx: 0, dt: dt, held: false, freedom: reduceMotionEnabled ? 0 : 1) }
        view.squashX = CGFloat(squash.scaleX)
        view.squashY = CGFloat(squash.scaleY)
        view.dragTiltDeg = CGFloat(sway.angle)
        if let area = screen?.visibleFrame {
            let clearance = max(0, position.y - floorOrigin(in: area))
            let pose = contactShadowPose(clearance: Double(clearance), panelH: Double(anatomyHeight),
                                         motion: walkSpeed, squashY: squash.scaleY,
                                         seated: seat != nil)
            view.shadowWidthScale = CGFloat(pose.width)
            view.shadowHeightScale = CGFloat(pose.height)
        }
        if deferredWalk != nil && (!exploring || held != nil || menuOpen) {
            cancelPendingTurn()
        }
        if let goal = deferredWalk, turnDelay.remaining > 0, state == .idle {
            if turnDelay.advance(dt), let area = screen?.visibleFrame {
                deferredWalk = nil
                facingLeft = pendingWalkLeft
                _ = planWalk(to: goal, in: area, now: now)
            }
        }

        if menuOpen || held != nil { updateHint(now: now) }
        if menuOpen { curiosity.reset(1); setHoverBar(visible: false); return }
        if elapsed > 0.5 { resetSeatObservation(); curiosity.reset(1) }
        if held != nil && !interaction.wonStroke {
            if dragged { updateHeldPose(now:now) }
            else { _ = handleStroke(at: lastPointer, now: now, buttons: input.buttons) }
            setHoverBar(visible: false)
            return
        }
        if walking && !exploring {
            // Finish the stride without launching a pending window visit.
            approaching = nil
            visit = nil
            beginStopWalk(now: now)
        }
        if deferredSize != nil && !sizeBusy { flushSize() }
        let (clip, finished) = advancePlayback(dt: dt)
        let generation = playbackGeneration
        displayFrame(clip: clip, input: input, dt: dt)
        // Resolve the click target after seat tracking, gravity or a state change.
        defer {
            updateHit(at: input.cursor, buttons: input.buttons)
            updateHoverChrome(cursor: input.cursor, now: now, input: input)
            if timer != nil { scheduleTickTimer() }
        }

        if refuge != nil { return }
        if held == nil && handleCursor(input, dt: dt) { return }
        // A reminder/gesture may have entered a new clip. Never apply the
        // preceding clip's completion to a newly selected action.
        guard generation == playbackGeneration, let rect = screen?.visibleFrame else { return }
        advanceState(in: rect, input: input, dt: dt, clip: clip, finished: finished)
        if seat != nil && invalidSeatSince == nil && held == nil { advanceSeatApproach(dt:dt) }
    }

    private func advancePlayback(dt: Double) -> (LoadedClip, Bool) {
        let clip: LoadedClip
        let asset=playbackID(activeClipID)
        if let shown = view.sample, shown.clip.spec.id == asset { clip = shown.clip }
        else { clip = pack.clip(asset) }
        if inDescent || hop != nil { clipTime += min(dt,0.05) }
        else if state == .walk, let rect = screen?.visibleFrame {
            // Apply edge braking once. Pose and displacement must use the same
            // elapsed time even when the rate changes between adjacent ticks.
            let edge = facingLeft ? position.x - rect.minX : rect.maxX - panel.frame.width - position.x
            let rate = max(0.22, edgeApproachFactor(remainingToEdge: edge, panelW: panel.frame.width))
            walkSpeed = Double(strideSpeed) * rate
            clipTime = min(walkDuration, walkElapsed + dt * rate)
        }
        else { clipTime += dt }
        let finished: Bool
        if let hop, state == .hopping {
            frameIndex = hop.index(clipTime,frames:clip.spec.frames)
            finished = false
        } else if let drop, inDescent && activeClipID == "rise" {
            frameIndex = drop.index(at:clipTime,frames:clip.spec.frames)
            finished = false
        } else {
            (frameIndex, finished) = CompanionSchedule.sample(
                clip.spec, time: clipTime, phase: phaseOffset,
                stretchLimit: activeClipID == "stretch" ? pack.stretchLimit : nil,
                alignFrames: (pack.builtInPoses || walking) && !effectiveLowPower
            )
        }
        if view.prevImage != nil {
            crossfadeElapsed += dt
            if crossfadeElapsed >= crossfadeDuration {
                view.endBlend()
            } else {
                let u = crossfadeElapsed / crossfadeDuration
                view.crossfadeAlpha = CGFloat(u*u*(3-2*u))
            }
        }
        if held == nil { view.dragTiltDeg = CGFloat(sway.angle) }
        return (clip, finished)
    }

    private func displayFrame(clip: LoadedClip, input: InputSnapshot, dt: Double) {
        let cursor = input.cursor
        var sample = DisplaySample(clip:clip,index:frameIndex,flipped:!pack.hasRightGait && Self.walkFlip(facingLeft:facingLeft,clip:activeClipID))
        if let bridge=releaseBridge {
            let c = releaseBridgeClip ?? pack.clip(bridge)
            let frame = bridge == "settle" ? clipTime * c.spec.fps :
                clipTime / max(0.01, drop?.contactTime ?? 0) * Double(c.spec.frames)
            if c.spec.id == bridge && frame < Double(c.spec.frames) {
                sample = DisplaySample(clip:c, index:Int(frame), flipped:false)
            } else { releaseBridge = nil; releaseBridgeClip = nil }
        }
        if state != .idle || quiet || !canRespond { gazeReference=nil; social.gazeX=0; social.gazeY=0 }
        if singleTap == nil && state == .idle && !quiet && canRespond && pack.hasClip("gaze") && view.prevImage == nil && !effectiveLowPower && !reduceMotionEnabled {
            let box = panel.frame
            let dx = cursor.x-(box.minX+box.width*headXFrac), dy = cursor.y-(box.minY+box.height*headYFrac)
            let range = anatomyWidth * (social.contacts >= 3 ? 2.2 : 1.65)
            let near = hypot(dx,dy) <= range
            let moved = input.motion.distance > 2
            let side = gazeGate.observe(Double(dx / max(1, anatomyWidth)))
            let follow = glance.allowFollow(near: near, cursorMoved: moved, dt: dt) && side != 0
            if near || abs(social.gazeX)+abs(social.gazeY)>0.08 {
                if near && pack.hasClip("breath") { pack.prefetch("breath") }
                if near && (gazeReference.map { hypot(cursor.x-$0.x,cursor.y-$0.y)>2 } ?? true) {
                    social.watching=0
                    gazeReference=cursor
                }
                social.watching += dt
                if follow || abs(social.gazeX)+abs(social.gazeY)>0.08 {
                    let index = social.lookIndex(dx:follow ? dx/(anatomyWidth*0.85) : 0,dy:follow ? dy/anatomyWidth : 0,dt:dt,phase:clipTime)
                    // The same 45 head directions have two additional breathing poses.
                    let breath = 1-cos(clipTime*2*Double.pi/3.35)
                    let inhale = index<45 && breath>=0.5 && pack.hasClip("breath")
                    let name = inhale ? "breath" : "gaze"
                    let pose = inhale && breath>1.5 ? index+45 : index
                    let gaze = pack.clip(name)
                    if gaze.spec.id == name && gaze.images.indices.contains(pose) {
                        sample = DisplaySample(clip:gaze,index:pose,flipped:false)
                    }
                }
            } else { gazeReference=nil; social.watching=0 }
            // Keep clipTime so leaving gaze does not restart idle breathing.
        }
        if releaseBridge=="settle",view.releasePose != nil,!reduceMotionEnabled,sample.clip.spec.id=="settle" {
            view.releaseStrength=ReleasePoseOffset.strength(clipTime)
        } else {
            view.releaseStrength=0
        }
        view.setFrameSample(sample)
        cursorNearby = panel.frame.insetBy(dx:-24,dy:-24).contains(cursor)
        if var e = view.emote {
            e.age += dt
            view.emote = e.age < e.duration ? e : nil
        }
    }

    private func handleCursor(_ input: InputSnapshot, dt: Double) -> Bool {
        let cursor = input.cursor, now = input.now
        if let area=screen?.visibleFrame {
            let externalDrag = held == nil && input.buttonsDown
            let allowed = exploring && Polish.approachAllowed(enabled: approachCursor,
                buttonsDown: input.buttonsDown, draggingExternal: externalDrag, cursorSpeed: input.motion.speed)
            if let aim=approaching {
                let moved=hypot(cursor.x-aim.x,cursor.y-aim.y)>panel.frame.width*0.72
                if !allowed || moved || abs(cursor.x-panel.frame.midX)<panel.frame.width*0.87 {
                    approaching=nil
                    cancelPendingTurn()
                    if state == .startWalk || state == .walk { beginStopWalk(now: now); return true }
                }
            }
            if curiosity.observe(cursor,frame:panel.frame,area:area,dt:dt,
                  eligible:allowed && state == .idle && seat == nil && singleTap==nil && social.stage<2 && !interaction.awaitingReturn(at:now)) != nil {
                approaching=cursor
                let stop = Polish.approachStopX(cursorX: Double(cursor.x), panelMidX: Double(panel.frame.midX),
                                                panelW: Double(panel.frame.width), areaMin: Double(area.minX), areaMax: Double(area.maxX))
                if planWalk(to: CGFloat(stop), in:area, now:now) {
                    social.rest()
                    nextVisitAt=max(nextVisitAt,now+12)
                    return true
                }
                approaching=nil
            }
        }
        let generation = playbackGeneration
        checkReminders(now: now, at: input.date)
        if generation != playbackGeneration { return true }
        if maybeMorningGreet(now: now, at: input.date) { return true }
        if handleWelcome(input) { return true }
        if handleStroke(at: cursor, now: now, buttons: input.buttons) { return true }
        if canAutonomous {
            social.away += dt
            let moving = social.lastCursor != nil && input.motion.distance > 2
            social.lastCursor = cursor
            if moving && cursorNearby {
                let returning = social.stage >= 2
                social.rest()
                if returning && queuedAction == nil && singleTap == nil && !interaction.awaitingReturn(at:now)
                    && (state == .idle || (state == .action && activeClipID == "drowsy")) {
                    if reminderHoldsSpeech(at: input.date) { return true }
                    playWelcome(now: now)
                    return true
                }
            }
        } else { social.rest(); social.lastCursor=nil }
        return false
    }

    private func advanceState(in rect: CGRect, input: InputSnapshot, dt: Double, clip: LoadedClip, finished: Bool) {
        let now = input.now
        switch state {
        case .hopping:
            advanceHop(in:rect,now:now)

        case .falling, .landing:
            advanceDrop(in:rect,now:now)

        case .sitDown:
            if !trackSeat(now: now, input: input) { return }
            if finished {
                enterState(.perched, clip: "perch", now: now)
                speak("perch")
            }

        case .perched:
            if !trackSeat(now: now, input: input) { return }
            guard invalidSeatSince == nil else {return}
            if activeClipID=="swing" || activeClipID=="seatpat" || activeClipID=="seattilt" {
                if finished || clipTime >= clip.spec.duration || !canRespond {
                    let complete = canRespond && (finished || clipTime >= clip.spec.duration)
                    if complete { perch.nextSwing = PetRuntime.random(5.5...11) }
                    if complete && activeClipID == "seattilt" {
                        perch.nextSeattilt = now + 22
                    }
                    let phase = CompanionTransitions.perchPhase(
                        completedPat: complete && activeClipID == "seatpat",
                        builtIn: pack.builtInPoses, frames: pack.clipSpec("perch")?.frames ?? 0)
                    enterState(.perched, clip:"perch", now:now, firstFrame:phase)
                }
                return
            }
            if singleTap != nil { return }
            if let patAt {
                if !canRespond { self.patAt = nil }
                else if clipTime >= patAt { enterState(.perched,clip:"seatpat",now:now) }
                return
            }
            if exploring && !stayOnSill && now >= standAt { beginRise(then: nil) }
            else if canAutonomous && pack.hasClip("swing") && clipTime >= perch.nextSwing {
                enterState(.perched,clip:"swing",now:now)
            }
            else if canAutonomous && pack.hasClip("seattilt") && now >= perch.nextSeattilt {
                enterState(.perched,clip:"seattilt",now:now)
            }

        case .rising:
            guard trackSeat(now: now, input: input) else { return }
            // Presentation may anticipate a frame by a few milliseconds.
            // Keep ledge departure on the original physical timeline.
            let releaseFrame = (clip.spec.frames - 1) * 31 / 35
            if invalidSeatSince == nil && (finished || clipTime * clip.spec.fps >= Double(releaseFrame)) {
                dropToFloor(now:now,cause:.departure)
            }

        case .action:
            if finished || (clip.spec.loop && clipTime >= clip.spec.duration) {
                if let request = queuedAction {
                    queuedAction = nil
                    enterState(.action,clip:request,now:now)
                } else {
                    enterState(.idle,clip:"idle",now:now)
                    stateTimeLeft = PetRuntime.random(2.0...4.5)
                    nextLifeAt=max(nextLifeAt,now+8)
                    nextVisitAt=max(nextVisitAt,now+3)
                }
            }

        case .startWalk:
            advanceGait("start", in: rect)
            let startSpec = clip.spec
            let startF = gaitReferenceFrame("start",time:clipTime,spec:startSpec)
            walkSpeed = Double(strideSpeed) * CompanionSchedule.startSpeedFraction(frame: startF)
            if finished {
                walkSpeed = Double(strideSpeed)
                if walkCycles == 0 { enterState(.stopWalk, clip:"stop", now:now, plannedStop:true) }
                else { enterState(.walk,clip:"walk",now:now) }
            }

        case .stopWalk:
            advanceGait("stop", in:rect)
            if finished {
                if let request=queuedAction {
                    queuedAction=nil; facingLeft=false; visit=nil
                    enterState(.action,clip:request,now:now)
                } else if visit != nil { launch(in:rect,now:now) }
                else {
                    let arrived = approaching != nil
                    rest(now)
                    if arrived {
                        // Give the existing gaze a full beat before wandering off.
                        social.rest()
                        stateTimeLeft=max(stateTimeLeft,4.4)
                        nextLifeAt=max(nextLifeAt,now+4.4)
                        nextVisitAt=max(nextVisitAt,now+8)
                    }
                    // A manual stop is a new placement. Save after the final
                    // stride and any queued width, without changing the bookmark.
                    if mode == .stay && !ruleQuiet {
                        flushSize()
                        saveRecent()
                    }
                }
            }

        case .walk:
            guard walkGoal != nil else {
                visit = nil
                beginStopWalk(now: now)
                return
            }
            let sign: CGFloat = facingLeft ? -1 : 1
            walkElapsed = clipTime
            let travel = pack.usesPoseGaitClock ?
                CompanionSchedule.gaitTime(walkElapsed,fps:clip.spec.fps,end:walkDuration,alignFrames:!effectiveLowPower) :
                walkElapsed
            position.x = walkOrigin + sign * walkSpan * CGFloat(travel / walkDuration)
            position.x=max(rect.minX,min(rect.maxX-panel.frame.width,position.x))
            panel.setFrameOrigin(screen.map { alignedOrigin(position, on: $0) } ?? position)
            if walkElapsed >= walkDuration - 1e-8 {
                // The planned distance includes the entire braking curve.
                // Closest-pose matching is only for interrupted strides.
                enterState(.stopWalk, clip:"stop", now:now, plannedStop:true)
            }

        case .idle:
            advanceIdle(in: rect, input: input, dt: dt)
        }
    }

    private func advanceIdle(in rect: CGRect, input: InputSnapshot, dt: Double) {
        let now = input.now
        if deferredWalk != nil || turnDelay.remaining > 0 { return }
        if !canAutonomous || singleTap != nil || interaction.awaitingReturn(at:now) { return }
        if social.away >= Rules.awayDrowsyAfter(hour: localClock(at: input.date).hour) && social.stage < 2 {
            social.stage=2
            enterState(.action,clip:"drowsy",now:now, autonomous:true)
            respond("zZ",.systemIndigo)
            return
        }
        if social.away >= 45 && social.stage == 0 {
            social.stage=1
            enterState(.action,clip:"look",now:now, autonomous:true)
            respond("?",.systemTeal)
            return
        }
        if social.stage >= 2 {
            if social.away < 150 { return }
            // A nap always ends by itself, even with no further input.
            social.rest()
            stateTimeLeft=3
            nextLifeAt=now+18
            nextVisitAt=now+15
        }
        if (view.sample?.clip.spec.id == "gaze" || view.sample?.clip.spec.id == "breath") && social.watching < 1.4 { return }
        stateTimeLeft -= dt
        if curiosity.target != nil {return}
        if exploring && !companionOnly && seekSill && visit == nil && now >= nextVisitAt {
            nextVisitAt = now + PetRuntime.random(18...36)
            if let sillHit = nearbySill(in: rect) {
                startVisit(sillHit,in:rect,now:now)
                return
            }
        }
        if lifeEnabled && now >= nextLifeAt && (!canRespond || social.away < 40 || (social.away > 50 && social.away < 114)) {
            nextLifeAt = now + PetRuntime.random(18...38)
            let pick = nextLifeAction(at: input.date)
            facingLeft = false
            enterState(.action, clip: pick, now: now, autonomous:true)
            return
        }
        if mode == .free && stateTimeLeft <= 0 {
            chooseTarget(in: rect, now: now)
        }
    }

}
