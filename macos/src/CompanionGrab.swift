import AppKit
import Foundation
import CoreGraphics

// Grab, drag, drop, stroke, click, walk gait, and landing.
extension Companion3D {
    func applicationDidResignActive(_ notification: Notification) {
        cancelAllInteraction()
    }

    func cancelAllInteraction() {
        cancelTap()
        tapRepeat.reset()
        queuedAction = nil
        let now = PetRuntime.uptime()
        interaction.finish(at:now)
        cancelGrab(dropIfDragged: true, now: now)
    }

    // Interrupted grabs share the same state cleanup. Ordinary mouse-up keeps
    // its separate release impulse and calibrated pose bridge.
    func cancelGrab(dropIfDragged: Bool = false, cause: DropCause = .interrupted,
                    now: Double = PetRuntime.uptime()) {
        guard held != nil || dragged else { return }
        let wasDragged = dragged
        held = nil
        dragged = false
        grabSpeech.end()
        heldBlendStart = nil
        sway = DragSway()
        view.dragTiltDeg = 0
        clearPreview()
        if dropIfDragged && wasDragged && panel != nil && pack != nil {
            dropToFloor(now: now, cause: cause)
        }
    }

    func cancelTap() {
        patAt = nil
        pendingTap = nil
        pendingDialogue = ""
        tapAnchor = nil
        tapSeatID = nil
        tapActionID = nil
        interruptTapOnRelease = nil
        candidate = nil
        singleTap?.invalidate()
        singleTap = nil
    }

    func confirmTap() {
        guard let zone = pendingTap else { return }
        let sameSeat = tapSeatID == seat?.id
        let key = pendingDialogue.isEmpty ? zone.name : pendingDialogue
        cancelTap()
        guard sameSeat, status.interactive, held == nil, !passThrough, !menuOpen else { return }
        if canRespond {
            social.contact(PetRuntime.uptime())
            _ = speak(tapRepeat.note(key, now: PetRuntime.uptime()) ? "repeat" : key)
        }
    }

    // AppKit supplies the system click count. Only retain a small target
    // around the first opaque hit during the double-click interval.
    func nearTapAnchor(_ point: CGPoint) -> Bool {
        guard pendingTap != nil, tapSeatID == seat?.id, let anchor = tapAnchor, PetRuntime.uptime() <= tapDeadline else { return false }
        return abs(anchor.x - point.x) <= 4 && abs(anchor.y - point.y) <= 4
    }

    func grab(_ point: CGPoint, clicks: Int? = nil) {
        guard status.interactive, !passThrough else { return }
        heldBlendStart = nil
        view.releasePose=nil
        view.releaseStrength=0
        cancelPendingTurn()
        let f=panel.frame
        let now = PetRuntime.uptime()
        let matching = nearTapAnchor(point) && (clicks == nil || clicks == 2)
        let hit = PetTouch.zone(x:(point.x-f.minX)/f.width, y:(point.y-f.minY)/f.height,
                                seated:seat != nil, pack:pack, size:f.size)
        let shoe = hit.0 == .leftShoe || hit.0 == .rightShoe
        let optionalReply = seat != nil ? pack.hasClip(shoe ? "swing" : "seatpat") :
            (shoe && pack.hasClip(hit.0.reply))
        let useZone = canRespond && (pack.hasPoses || !pack.characterZones.isEmpty || optionalReply)
        let zone: PetTouch = matching ? (pendingTap ?? hit.0) : (useZone ? hit.0 : .coat)
        let interrupt = matching ? tapActionID : nil
        if !matching { confirmTap() }
        cancelTap()
        interruptTapOnRelease = interrupt
        grabbedDialogue = hit.1
        curiosity.reset(5)
        motionResponse=FollowThrough()
        heldVariantClock=HeldVariantClock()
        social.rest()
        if canRespond && pack.hasClip("wriggle") { pack.prefetch("wriggle") }
        if state != .action || activeClipID != "stretch" || now >= stretchGuardUntil {
            view.emote = nil
        }
        clearPreview()
        if hop != nil { dropToFloor(now: PetRuntime.uptime()) }
        // AppKit can round a fractional model origin. Scale the offset from the
        // actual frame under the pointer, or a size change magnifies that error.
        candidate = ClickCandidate(zone: zone, pressed: now, matchingSecond: matching)
        held = CGPoint(x: point.x - f.minX, y: point.y - f.minY)
        hop = nil
        interaction.begin()
        dragMotion.begin(point,at:PetRuntime.uptime())
        grabStart = point; lastPointer = point; dragged = false; velocity = .zero
        _ = handleStroke(at: point, now: now)
    }

    func pointerOverHead(_ point: CGPoint) -> Bool {
        let f = panel.frame
        guard f.width > 0, f.height > 0 else { return false }
        let ny = (point.y - f.minY) / f.height
        if !pack.characterZones.isEmpty {
            return PetTouch.zone(x:(point.x-f.minX)/f.width, y:ny, seated:seat != nil, pack:pack).0.isHeadPat
        }
        if seat != nil { return ny >= 0.54 && ny <= 0.84 }
        return ny >= 0.74 && ny <= 0.995
    }

    func drag(_ point: CGPoint) {
        guard var offset = held, !interaction.wonStroke else { return }
        if !dragged {
            let head = hoverBar?.tracking != true && strokesEnabled && !quiet && !reduceMotionEnabled && canRespond &&
                candidate?.zone.isHeadPat == true && pointerOverHead(point) && canPatHead()
            guard interaction.startsDrag(dx:point.x-grabStart.x, dy:point.y-grabStart.y,
                                         width:144*bodyScale, allowHead:head) else {
                lastPointer = point
                _ = handleStroke(at:point, now:PetRuntime.uptime())
                return
            }
            beginDrag()
        }
        let now = PetRuntime.uptime()
        lastPointer = point
        dragMotion.sample(point,at:now)
        let leftSeat = seat != nil
        if !dragged { view.invalidateFrame() }
        dragged = true; visit = nil; seat = nil; queuedAction = nil; invalidSeatSince = nil
        approaching=nil
        if leftSeat { syncMenu() }
        offset = transferDragIfNeeded(to: point, offset: offset, now: now)
        guard let rect = screen?.visibleFrame else { return }
        let sz = panelSize
        position = CGPoint(
            x: min(max(rect.minX, rect.maxX - sz.width), max(rect.minX, point.x - offset.x)),
            y: min(max(rect.minY, rect.maxY - sz.height), max(rect.minY, point.y - offset.y))
        )
        if panel.frame.size != sz { panel.setFrame(NSRect(origin: alignedPanelOrigin, size: sz), display: true) }
        else { syncPanelOrigin() }
        updateHeldPose(now:now)
    }

    private func beginDrag() {
        cancelTap()
        tapRepeat.reset()
        interaction.interrupt()
        grabSpeech.begin(PetRuntime.uptime())
        grabSpeech.noteLift(speak("lift"))
        // Abandon support and landing physics without changing the visible grab pose.
        drop = nil
        hop = nil
        releaseBridge = nil
        releaseBridgeClip = nil
        squash = LandingSquash()
        view.squashX = 1
        view.squashY = 1
        view.endBlend()
        if state == .rising || inDescent || state == .perched || state == .sitDown {
            // Drag reset changes the state/clip atomically, but must not
            // replace the dominant visible pose with an idle image.
            commitActivity(.idle, clip: .init("idle"))
            clipTime = 0
            phaseOffset = 0
        }
        pack.prefetch("rise")
        if pack.hasDragWind && canRespond && !effectiveLowPower {pack.prefetch("wind")}
        let fromSeat = seat != nil || CompanionSchedule.isSeatedClip(view.sample?.clip.spec.id ?? "")
        // A seated pose cannot stay in the air. Start the held pose at once.
        if pack.externalGrab || sway.grip != nil { sway = DragSway() }
        lastGrabUpdate = PetRuntime.uptime()
        liftTime = lastGrabUpdate - (fromSeat ? Rules.heldPoseDelay : 0)
    }

    private func transferDragIfNeeded(to point: CGPoint, offset: CGPoint, now: Double) -> CGPoint {
        var offset = offset
        if let next = PetRuntime.screens().first(where: { $0.frame.contains(point) }), allowed(next), screen != next {
            followDisplay(next)
            dragMotion.begin(point,at:now)
            motionResponse=FollowThrough()
            heldVariantClock=HeldVariantClock()
            let oldSize = panelSize
            adoptWidth(rememberedWidth(next))
            let scaled = Polish.rescaleGrab(.init(x: offset.x, y: offset.y,
                                                  panelW: oldSize.width, panelH: oldSize.height),
                                            newW: panelSize.width, newH: panelSize.height)
            offset = CGPoint(x: scaled.x, y: scaled.y)
            held = offset
        }
        return offset
    }

    private var alignedPanelOrigin: CGPoint {
        screen.map { alignedOrigin(position, on: $0) } ?? position
    }

    func syncPanelOrigin() {
        panel?.setFrameOrigin(alignedPanelOrigin)
    }

    func updateHeldPose(now: Double) {
        updatePreview(now: now, pointer: lastPointer)
        speakHeld(now: now)
        if reduceMotionEnabled {
            heldBlendStart = nil; heldVariantClock = HeldVariantClock(); view.endBlend()
            sway = DragSway()
            view.dragTiltDeg = 0
            return
        }
        // The hand keeps its original offset. Moving limbs never change the
        // capture radius, the preview position or the release impulse.
        let t = now-liftTime-Rules.heldPoseDelay
        let v=dragMotion.velocity(at:now)
        let windSpec = pack.clipSpec("wind")
        let modern = pack.usesPoseGaitClock
        let level = resolveHeldLevel(velocity: v, windSpec: windSpec, modern: modern, now: now)
        applyHeldClipAndBlend(t: t, level: level, windSpec: windSpec, modern: modern, now: now)
        advanceDragSway(vx: v.dx, now: now)
        _ = inactivity.observe(now: now, userMoved: true)
        life.noteInteraction()
    }

    private func resolveHeldLevel(velocity v: CGVector, windSpec: PackClipSpec?, modern: Bool, now: Double) -> Int? {
        let rawLevel = effectiveLowPower || windSpec == nil ? nil :
            motionResponse.sampleDirection(v,time:now,scale:bodyScale).flatMap(WindFrameGroup.index).map { windSpec?.windGroupCount == 1 ? 0 : $0 }
        // Do not change the legacy unscaled replay. Every modern role shares the
        // same stable variant selection, while sway still uses raw input.
        let level: Int?
        if effectiveLowPower { heldVariantClock=HeldVariantClock(); level=nil }
        else {
            let ready = view.prevImage == nil || heldBlendStart.map { now-$0 >= heldBlendDuration-1e-8 } != false
            level = modern ? heldVariantClock.select(rawLevel,at:now,ready:ready) : rawLevel
        }
        return level
    }

    private func applyHeldClipAndBlend(t: Double, level: Int?, windSpec: PackClipSpec?, modern: Bool, now: Double) {
        if t >= 0 && canRespond && pack.hasHeldClips {
            let wind = level != nil && windSpec != nil
            let name = wind ? "wind" : (pack.hasClip("wriggle") ? "wriggle" : "idle")
            let c = pack.clip(name)
            if c.spec.id == name {
                let group = wind && c.spec.windGroupCount == 10 ? level : nil
                let index = CompanionSchedule.heldFrame(time: t, fps: c.spec.fps,
                    frames: c.spec.frames, level: group, external: pack.externalGrab)
                let old = view.sample
                let switching = old?.clip.spec.id != name &&
                    (!CompanionSchedule.isHeldClip(old?.clip.spec.id ?? "") || name == "idle")
                let fromSeat = switching && CompanionSchedule.isSeatedClip(old?.clip.spec.id ?? "")
                let variant = (pack.externalGrab || modern) && old.map {
                    CompanionSchedule.heldVariantChanged($0.clip.spec.id, $0.index, name, index,
                        windPeriod: windSpec?.windPeriod ?? 1)
                } == true
                if switching || variant {
                    if fromSeat {
                        // Seat to held is a large pose change. Cut, do not blend two bodies.
                        view.endBlend(); heldBlendStart = nil
                    } else {
                        let outgoing = variant && view.blend < 0.5 &&
                            CompanionSchedule.isHeldClip(view.previousSample?.clip.spec.id ?? "") ? view.previousSample : old
                        view.previousSample = outgoing
                        view.prevImage = outgoing.map { $0.clip.images[$0.index] }
                        view.prevFlipX = outgoing?.flipped ?? false
                        if pack.externalGrab || modern {
                            heldBlendStart = now
                            if variant, let outgoing {
                                let target=DisplaySample(clip:c,index:index,flipped:false)
                                let difference=target.difference(from:outgoing,threshold:pack.manifest.alphaThreshold)
                                // With widely separated body parts a long opacity
                                // blend creates two silhouettes. Keep it brief.
                                heldBlendDuration = difference > 0.22 ? 0.06 : 0.09
                            } else {
                                heldBlendDuration=0.12
                                // Initial held transition may first be sampled
                                // after its intended transition duration. Do
                                // not restart the fade or lose the release bridge.
                                heldBlendStart=now-min(0.12,max(0,t))
                            }
                        }
                    }
                }
                view.setFrameSample(DisplaySample(clip:c,index:index,flipped:false))
                if pack.externalGrab || modern {
                    if let start = heldBlendStart, view.prevImage != nil {
                        let u = max(0,min(1,(now-start)/heldBlendDuration))
                        if u < 1 { view.crossfadeAlpha = CGFloat(MotionEasing.smoothstep(u)) }
                        else { heldBlendStart = nil; view.endBlend() }
                    } else { view.endBlend() }
                } else if view.prevImage != nil && t < 0.12 { view.crossfadeAlpha = CGFloat(t/0.12) }
                else { view.endBlend() }
            }
        }
    }

    private func advanceDragSway(vx speed: CGFloat, now: Double) {
        let clearance = screen.map { position.y - floorOrigin(in:$0.visibleFrame) } ?? 0
        let freedom = min(1,max(0,clearance/32))
        // Pointer events and timer ticks both call this method. Integrate elapsed time once.
        let dt = pack.externalGrab ? max(0, now - lastGrabUpdate) : 1.0/30.0
        lastGrabUpdate = now
        if pack.externalGrab, let offset = held {
            sway.grip = CGPoint(x: offset.x / panelSize.width, y: offset.y / panelSize.height)
        }
        sway.advance(vx: Double(speed), dt: dt, held: true, freedom: perch.preview == nil ? Double(freedom) : 0)
        view.dragTiltDeg = CGFloat(sway.angle)
    }

    func release(clicks: Int, at point: CGPoint) {
        guard held != nil else { return }
        let shown = perch.preview
        if point != lastPointer { drag(point) }
        let consumed = interaction.wonStroke || interaction.moved
        held = nil
        heldBlendStart = nil // keep the current dominant sample for enterState release calibration
        let now = PetRuntime.uptime()
        interaction.finish(at:now)
        previousTime = now
        if dragged, tryPerch(at:sitPoint,shown:shown,pointer:point) {
            if sway.grip != nil { sway = DragSway() }
            respond("♪",.systemTeal)
            dragged = false
            grabSpeech.end()
            saveRecent(at:seatApproach?.target.x)
            return
        }
        if dragged {
            dragged = false
            if let event = grabSpeech.releaseEvent(perched: false, now: now) { speak(event) }
            grabSpeech.end()
            let impulse = dragMotion.release(at:now)
            dropToFloor(now:now,cause:.release,downward:impulse.downward,horizontal:impulse.horizontal)
            saveRecent(at:drop.map { $0.horizontal(at:$0.contactTime) })
            return
        }
        defer { candidate = nil; interruptTapOnRelease = nil }
        guard !consumed, !inDescent, state != .rising, let candidate,
              let count = candidate.count(reported:clicks, released:now, interval:NSEvent.doubleClickInterval)
        else { return }
        tap(count,zone:candidate.zone)
    }

    func cancelPendingTurn() {
        deferredWalk = nil
        turnDelay.cancel()
    }

    func clearTravel() {
        cancelPendingTurn()
        approaching=nil;curiosity.reset()
        interaction.begin()
        cancelTap()
        walkGoal = nil
        drop = nil
        seat = nil; visit = nil; hop = nil
        invalidSeatSince = nil; trackedWindow = .zero
        mouseWasDown = false; nextWindowCheck = 0; standAt = 0
        velocity = .zero
    }

    func dropToFloor(now:Double, cause:DropCause = .interrupted, downward:Double = 0, horizontal:CGFloat = 0) {
        let sample = view.blend < 0.5 ? view.previousSample : view.sample
        clearTravel()
        nextVisitAt = now + PetRuntime.random(35...70)
        guard let area = screen?.visibleFrame else { restoreLastPlacement(); return }
        position.x = max(area.minX, min(position.x, area.maxX - panel.frame.width))
        if freeRoamDesktop {
            position.y = max(floorOrigin(in:area), min(position.y, area.maxY - panel.frame.height))
            finishLanding(in:area,now:now,keepY:true)
            syncMenu()
            return
        }
        let height = position.y - floorOrigin(in:area)
        // A tiny release at floor level should not restart a crouch.
        if height <= Polish.lowDropHeight {
            finishLanding(in:area,now:now)
            syncMenu()
            return
        }
        var start = RiseReference.standing
        if let sample {
            let progress = Double(sample.index)/Double(max(1,sample.clip.spec.frames-1))
            let id = sample.clip.spec.id
            // Sit has its own reversed progress; the seated loop clips start at zero.
            if id == "sit" { start = (1-progress)*RiseReference.last }
            else if id == "rise" { start = progress*RiseReference.last }
            else if CompanionSchedule.isSeatedClip(id) { start = 0 }
        }
        let plan = DropPlan(cause:cause,height:height,scale:Double(bodyScale),
                            downward:downward,start:start,x:position.x,horizontal:horizontal,
                            bounds:area.minX...max(area.minX,area.maxX-panel.frame.width),
                            smoothDeparture:pack.usesPoseGaitClock)
        drop = plan
        facingLeft = false
        let rise = pack.clip("rise")
        // A failed optional decode must not recurse through enterState.
        let valid = rise.spec.id == "rise" && rise.spec.frames >= 12
        enterState(.falling,clip:valid ? "rise" : "idle",now:now,
                   firstFrame:valid ? plan.index(at:0,frames:rise.spec.frames) : 0)
        crossfadeDuration = min(0.085,crossfadeDuration)
        previousTime = now
        syncMenu()
    }

    func advanceDrop(in area:CGRect, now:Double) {
        guard let plan = drop else { finishLanding(in:area,now:now); return }
        if state == .falling {
            position.x = plan.horizontal(at:clipTime)
            position.y = floorOrigin(in:area) + plan.remaining(at:clipTime)
            syncPanelOrigin()
            if clipTime >= plan.contactTime {
                rephaseActivity(.landing)
                let curve = Polish.landingCurve(height: Double(plan.height), impactSpeed: plan.topSpeed, scale: Double(bodyScale))
                squash.impact(fallSpeed: plan.topSpeed * max(0.15, curve.impact), scale: Double(bodyScale))
                view.endBlend()
                view.invalidateFrame()
            }
        }
        if clipTime >= plan.duration { finishLanding(in:area,now:now) }
    }

    func finishLanding(in area: CGRect, now: Double, keepY: Bool = false) {
        if !keepY { position.y = floorOrigin(in:area) }
        syncPanelOrigin()
        velocity = .zero
        drop = nil
        let pending = queuedAction
        queuedAction = nil; facingLeft = false
        stateTimeLeft = PetRuntime.random(1.5...3.5)
        if let pending { enterState(.action, clip: pending, now: now) }
        else { enterState(.idle, clip: "idle", now: now) }
    }

    func triggerAction(_ clipID: String, startAt:Int=0) {
        cancelPendingTurn()
        cancelTap()
        guard refuge == nil, shielded != true, pack.hasClip(clipID), clipID != "stretch" || pack.stretchEnabled else { return }
        let now = PetRuntime.uptime()
        social.rest()
        switch state.route(repeating: activeClipID == clipID, seated: seat != nil, hopping: hop != nil) {
        case .ignore:
            if view.emote == nil { respond("✦", .systemOrange) }
            return
        case .queue:
            if autonomousAction {
                let exit = CompanionTransitions.exit(activeClipID, frame:frameIndex, builtIn:pack.builtInPoses)
                if exit != .finish {
                    queuedAction = nil
                    enterState(.action, clip:clipID, now:now, firstFrame:startAt, interruption:exit)
                    return
                }
            }
            queuedAction = clipID
            syncMenu()
        case .brake:
            visit = nil
            queuedAction = clipID
            if state != .stopWalk { beginStopWalk(now: now) }
            else { syncMenu() }
        case .rise:
            beginRise(then: clipID)
        case .drop:
            queuedAction = clipID
            dropToFloor(now: now)
        case .play:
            visit = nil
            facingLeft = false
            enterState(.action, clip: clipID, now: now, firstFrame: startAt)
        }
    }

    func beginRise(then action: String?) {
        cancelTap()
        guard state != .rising else { if let action { queuedAction = action }; return }
        let now = PetRuntime.uptime()
        stayOnSill = false
        queuedAction = action; nextVisitAt = now + PetRuntime.random(35...70)
        // Continue tracking until the feet leave the window, including manual stand-up.
        enterState(.rising, clip: "rise", now: now)
        syncMenu()
    }

    static func walkFlip(facingLeft: Bool, clip: String) -> Bool {
        !facingLeft && (clip == "start" || clip == "walk" || clip == "stop")
    }

    var strideSpeed: CGFloat {
        let measured = petWalkSpeed(pack.walkSourceSpeedPxPerSecond, panel.frame.width, Int32(pack.manifest.frameWidth))
        return measured > 0 ? measured : 50.6 * (pack.bodyScale.heightCm > 0 ? bodyScale : panel.frame.width / 144.0)
    }

    // Authored acceleration/braking curve in a reference time domain.
    // For another source duration the same normalized curve scales distance
    // with duration, so instantaneous speed and the planned endpoint agree.
    static func gaitReferenceDuration(_ id: String) -> Double {
        id == "start" ? 1.6 : 1.2
    }

    func gaitDurationScale(_ id: String, spec: PackClipSpec) -> Double {
        guard pack.usesPoseGaitClock, id == "start" || id == "stop" else { return 1 }
        return max(0.001,spec.duration / Self.gaitReferenceDuration(id))
    }

    func gaitReferenceFrame(_ id: String, time: Double, spec: PackClipSpec) -> Double {
        min(time,spec.duration) * 30 / gaitDurationScale(id,spec:spec)
    }

    func gaitSpan(_ id: String, left: Bool) -> CGFloat {
        let ref: CGFloat = id == "start" ? 26/30 : 10/30
        let asset = pack.hasRightGait && !left ? "right"+id : id
        let ratio = pack.clipSpec(asset).map { gaitDurationScale(id,spec:$0) } ?? 1
        return strideSpeed * ref * CGFloat(ratio)
    }

    static func gaitTravel(_ clip: String, _ frame: Double) -> Double {
        let v = CompanionSchedule.gaitBaseVelocity
        if clip == "start" {
            let t = max(0, frame - 14)
            return v * (t <= 16 ? t * t / 32 : t - 8)
        }
        if clip == "stop" {
            let t = min(20, max(0, frame))
            return v * (t - t * t / 40)
        }
        return 0
    }

    func advanceGait(_ clip: String, in rect: CGRect) {
        let spec = (view.sample?.clip ?? pack.clip(clip)).spec
        let t = pack.usesPoseGaitClock ?
            CompanionSchedule.gaitTime(clipTime,fps:spec.fps,end:spec.duration,alignFrames:!effectiveLowPower) :
            min(clipTime,spec.duration)
        let f = gaitReferenceFrame(clip,time:t,spec:spec)
        let d = Self.gaitTravel(clip, f) - Self.gaitTravel(clip, gaitClipTime)
        gaitClipTime = f
        guard d > 0 else { return }
        let ptPerUnit = strideSpeed / (CompanionSchedule.gaitBaseVelocity * 30.0) * CGFloat(gaitDurationScale(clip,spec:spec))
        var dx = CGFloat(d) * ptPerUnit * (facingLeft ? -1 : 1)
        if let goal = walkGoal {
            let remaining = goal-position.x
            dx = dx < 0 ? max(dx,min(0,remaining)) : min(dx,max(0,remaining))
        }
        position.x = min(max(rect.minX, rect.maxX - panel.frame.width), max(rect.minX, position.x + dx))
        syncPanelOrigin()
    }

}
