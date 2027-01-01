import AppKit
import Foundation
import CoreGraphics

// Tick loop, playback, cursor handling, and state machine.
extension Companion3D {
    func enterState(_ next: PetState, clip id: String, now: Double, firstFrame: Int = 0, autonomous: Bool = false, interruption: CompanionTransitions.Exit? = nil, plannedStop: Bool = false) {
        view.beginRenderUpdates()
        refreshRenderContext()
        defer { refreshRenderContext(); view.endRenderUpdates() }
        patAt = nil
        prepareActivityTransition(next)
        let logical = ClipID(id)
        let asset = logical.playback(hasRightGait: pack.hasRightGait, facingLeft: facingLeft).rawValue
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
        let request = TransitionRequest(previous: state, next: next, logicalClip: logical,
            firstFrame: firstFrame, plannedStop: plannedStop,
            flipped: !pack.hasRightGait && Self.walkFlip(facingLeft: facingLeft, clip: id),
            alphaThreshold: pack.manifest.alphaThreshold, builtIn: pack.builtInPoses,
            reduceMotion: reduceMotionEnabled, interruption: interruption,
            previousCrossfadeDuration: crossfadeDuration,
            canSettle: pack.hasClip("settle"), canFlight: pack.hasClip("flight"),
            drop: drop, bodyScale: Double(bodyScale))
        let plan = CompanionTransitions.planTransition(from: source, to: c, request: request)
        var targetFrame = plan.entry
        crossfadeDuration = plan.duration
        if plan.blend, let source {
            view.setPreviousSample(source)
            crossfadeElapsed = 0
            view.crossfadeAlpha = 0
        } else {
            view.endBlend()
            crossfadeElapsed = crossfadeDuration
        }
        releaseBridge = plan.releaseBridge?.rawValue
        releaseBridgeClip = nil
        view.releasePose = nil
        view.releaseStrength = 0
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
        commitActivity(next, clip: logical, autonomous: autonomous)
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

    private var walkDuration: Double { walkPlan.duration }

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
        let minimum = minimumWalk
        let cap = approaching == nil ? CGFloat.infinity : 1.65 * panel.frame.width
        guard abs(delta) >= minimum, cap >= minimum else { return false }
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
        let asset = ClipID("walk").playback(hasRightGait: pack.hasRightGait, facingLeft: wantLeft).rawValue
        let spec = pack.clipSpec(asset)
        let halfSeconds = pack.usesPoseGaitClock ?
            (spec.map { Double(max(1,$0.frames/2))/max(1,$0.fps) } ?? 0.6) : 0.6
        let edge = wantLeft ? position.x-area.minX : right-position.x
        // Complete gait cycles round to a nearby pose. Bound their total
        // distance for invitations so the last rounded stride cannot exceed
        // Curiosity's 1.65-width limit; normal visits/walks keep their range.
        let edges = min(edge, cap)
        let startSpan = pack.usesPoseGaitClock ? gaitSpan("start",left:wantLeft) : strideSpeed*26/30
        let fixed = pack.usesPoseGaitClock ? startSpan + gaitSpan("stop",left:wantLeft) : strideSpeed*36/30
        guard let plan = WalkPlan.planned(from: position.x, to: goal, edges: edges,
            speed: strideSpeed, halfSeconds: halfSeconds, startSpan: startSpan,
            fixedSpan: fixed, facingLeft: wantLeft, previousGaitTime: gaitClipTime) else { return false }
        facingLeft = wantLeft
        deferredWalk = nil
        turnDelay.cancel()
        walkPlan = plan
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
        visit = Visit(id: planned.0, point: planned.1)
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
        let path = SillHop(from:position,to:goal,scale:bodyScale,
                           ceiling:area.maxY-panel.frame.height)
        hopProgress = HopProgress(path: path)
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
        guard var progress = hopProgress, let planned = visit else { dropToFloor(now:now); return }
        let path = progress.path
        let leaving = !progress.checkedLaunch && clipTime >= path.prepare
        let crest = !progress.checkedCrest && clipTime >= path.prepare + path.flight*0.65
        if leaving || crest {
            guard let end = visitTarget(in:area), hypot(end.x-path.to.x,end.y-path.to.y)<3 else {
                if leaving { rest(now) }
                else { dropToFloor(now:now,cause:.lostSupport) }
                return
            }
            if leaving { progress.checkedLaunch = true }
            if crest { progress.checkedCrest = true }
            hopProgress = progress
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
        guard queuedAction == nil, tapState.timer == nil, patAt == nil, !menuOpen,
              !dragged, held != nil || (buttons ?? PetRuntime.buttons()) == 0 else { return false }
        if (state == .idle || autonomousAction) && seat == nil { return true }
        return seat != nil && activeClipID != "seatpat" && (state == .perched || state == .sitDown)
    }

    func handleStroke(at cursor: CGPoint, now: Double, buttons: Int? = nil) -> Bool {
        let pressed = held != nil
        guard hoverBar?.tracking != true, tapState.zone == nil, strokesEnabled, !quiet, !reduceMotionEnabled, canRespond, canPatHead(buttons: buttons),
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
        guard CompanionBrain.shouldWelcomeAfterPause(due: welcome, autonomous: canAutonomous, phase: state,
            seated: seat != nil, resting: refuge != nil, reminder: reminderHoldsSpeech(at: input.date)) else { return false }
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
        refreshRenderContext()
        let point = view.convert(panel.convertPoint(fromScreen: cursor), from: nil)
        return view.visibleAlpha(at: point) * 255 > CGFloat(pack.manifest.alphaThreshold)
    }

    @discardableResult
    func updateHit(at cursor: CGPoint) -> Bool {
        updateHit(at: cursor, buttons: nil)
    }

    @discardableResult
    func updateHit(at cursor: CGPoint, buttons: Int?) -> Bool {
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
        view.beginRenderUpdates()
        refreshRenderContext()
        defer { refreshRenderContext(); view.endRenderUpdates() }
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
        let asset = logicalClipID.playback(hasRightGait: pack.hasRightGait, facingLeft: facingLeft).rawValue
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
        (frameIndex, finished) = CompanionAnimator.sample(state: state, logicalClip: logicalClipID,
            spec: clip.spec, time: clipTime, phase: phaseOffset, hop: hop, drop: drop,
            stretchLimit: activeClipID == "stretch" ? pack.stretchLimit : nil,
            alignFrames: (pack.builtInPoses || walking) && !effectiveLowPower)
        if view.prevImage != nil {
            let progress = CompanionAnimator.blend(elapsed: crossfadeElapsed, duration: crossfadeDuration, dt: dt)
            crossfadeElapsed = progress.elapsed
            if progress.finished { view.endBlend() }
            else { view.crossfadeAlpha = progress.alpha }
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
        if state != .idle || quiet || !canRespond { gazeReference=nil; social.gaze.x=0; social.gaze.y=0 }
        if tapState.timer == nil && state == .idle && !quiet && canRespond && pack.hasClip("gaze") && view.prevImage == nil && !effectiveLowPower && !reduceMotionEnabled {
            let box = panel.frame
            let dx = cursor.x-(box.minX+box.width*headXFrac), dy = cursor.y-(box.minY+box.height*headYFrac)
            let range = anatomyWidth * (social.contacts >= 3 ? 2.2 : 1.65)
            let near = hypot(dx,dy) <= range
            let moved = input.motion.distance > 2
            let side = gazeGate.observe(Double(dx / max(1, anatomyWidth)))
            let follow = glance.allowFollow(near: near, cursorMoved: moved, dt: dt) && side != 0
            if near || abs(social.gaze.x)+abs(social.gaze.y)>0.08 {
                if near && pack.hasClip("breath") { pack.prefetch("breath") }
                if near && (gazeReference.map { hypot(cursor.x-$0.x,cursor.y-$0.y)>2 } ?? true) {
                    social.gaze.watching=0
                    gazeReference=cursor
                }
                social.gaze.watching += dt
                if follow || abs(social.gaze.x)+abs(social.gaze.y)>0.08 {
                    let index = social.gaze.lookIndex(dx:follow ? dx/(anatomyWidth*0.85) : 0,dy:follow ? dy/anatomyWidth : 0,dt:dt,phase:clipTime)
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
            } else { gazeReference=nil; social.gaze.watching=0 }
            // Keep clipTime so leaving gaze does not restart idle breathing.
        }
        let releaseStrength = releaseBridge == "settle" && view.releasePose != nil &&
            !reduceMotionEnabled && sample.clip.spec.id == "settle" ? ReleasePoseOffset.strength(clipTime) : 0
        CompanionPresenter.frame(sample, releaseStrength: releaseStrength, on: view)
        cursorNearby = panel.frame.insetBy(dx:-24,dy:-24).contains(cursor)
        CompanionPresenter.advanceFeedback(on: view, dt: dt)
    }

    private func handleCursor(_ input: InputSnapshot, dt: Double) -> Bool {
        let cursor = input.cursor, now = input.now
        if let area=screen?.visibleFrame {
            let intent = CompanionBrain.approachIntent(input: input, frame: panel.frame, aim: approaching,
                exploring: exploring, enabled: approachCursor, held: held != nil, phase: state,
                seated: seat != nil, tapping: tapState.timer != nil, stage: social.absence.stage,
                awaitingReturn: interaction.awaitingReturn(at: now))
            if intent.abort != .none {
                approaching = nil
                cancelPendingTurn()
                if intent.abort == .brake { beginStopWalk(now: now); return true }
            }
            if let stop = curiosity.observe(cursor, frame: panel.frame, area: area, dt: dt,
                                            eligible: intent.inviteEligible) {
                approaching=cursor
                if planWalk(to: stop, in:area, now:now) {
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
            social.absence.away += dt
            let intent = CompanionBrain.nearbyReturnIntent(
                moved: social.absence.lastCursor != nil && input.motion.distance > 2,
                nearby: cursorNearby, stage: social.absence.stage, phase: state, clip: logicalClipID,
                queued: queuedAction != nil, tapping: tapState.timer != nil,
                awaitingReturn: interaction.awaitingReturn(at: now), reminder: reminderHoldsSpeech(at: input.date))
            social.absence.lastCursor = cursor
            switch intent {
            case .observe: break
            case .rest: social.rest()
            case .holdForReminder:
                social.rest()
                return true
            case .welcome:
                social.rest()
                playWelcome(now: now)
                return true
            }
        } else { social.rest(); social.absence.lastCursor=nil }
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
            if tapState.timer != nil { return }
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
            let releaseFrame = RiseReference.departureFrame(frames: clip.spec.frames)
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
        if !canAutonomous || tapState.timer != nil || interaction.awaitingReturn(at:now) { return }
        switch CompanionBrain.awayIntent(away: social.absence.away, stage: social.absence.stage,
                                         hour: localClock(at: input.date).hour) {
        case .drowsy:
            social.absence.stage = 2
            enterState(.action, clip: "drowsy", now: now, autonomous: true)
            respond("zZ", .systemIndigo)
            return
        case .noticeAway:
            social.absence.stage = 1
            enterState(.action, clip: "look", now: now, autonomous: true)
            respond("?", .systemTeal)
            return
        case .waitForNap: return
        case .finishNap:
            // A nap always ends by itself, even with no further input.
            social.rest()
            stateTimeLeft=3
            nextLifeAt=now+18
            nextVisitAt=now+15
        default: break
        }
        if (view.sample?.clip.spec.id == "gaze" || view.sample?.clip.spec.id == "breath") && social.gaze.watching < 1.4 { return }
        stateTimeLeft -= dt
        if curiosity.target != nil {return}
        let intents = CompanionBrain.idleIntents(
            canVisit: exploring && !companionOnly && seekSill && visit == nil && now >= nextVisitAt,
            canPlayLife: lifeEnabled && now >= nextLifeAt &&
                (!canRespond || social.absence.away < 40 || (social.absence.away > 50 && social.absence.away < 114)),
            canWander: mode == .free && stateTimeLeft <= 0)
        for intent in intents {
            switch intent {
            case .visitWindow:
                nextVisitAt = now + PetRuntime.random(18...36)
                if let sillHit = nearbySill(in: rect) {
                    startVisit(sillHit,in:rect,now:now)
                    return
                }
                // No viable ledge: continue to the next opportunity.
            case .lifeAction:
                nextLifeAt = now + PetRuntime.random(18...38)
                let pick = nextLifeAction(at: input.date)
                guard pick != "idle" else { continue }
                facingLeft = false
                enterState(.action, clip: pick, now: now, autonomous:true)
                return
            case .wander:
                chooseTarget(in: rect, now: now)
                return
            default: continue
            }
        }
    }

}
