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

// Logical state names are independent of the role pack's resolved assets.
// Keep arbitrary pack clip names possible; right-gait resolution is explicit.
struct ClipID: Equatable, Hashable {
    let rawValue: String
    init(_ rawValue: String) { self.rawValue = rawValue }

    var isGait: Bool { rawValue == "start" || rawValue == "walk" || rawValue == "stop" }

    func playback(hasRightGait: Bool, facingLeft: Bool) -> PlaybackClipID {
        PlaybackClipID(rawValue: hasRightGait && !facingLeft && isGait ? "right" + rawValue : rawValue)
    }
}

struct PlaybackClipID: Equatable, Hashable {
    let rawValue: String
}

struct ActivityState {
    let phase: PetState
    let logicalClip: ClipID
    let autonomous: Bool
    let generation: UInt64
}

// Planned motion belongs to the state machine, not to parallel controller
// fields. Visit and turn targets may legitimately be staged before entry.
struct ActivityTravel {
    var walk = WalkPlan()
    var approaching: CGPoint?
    var visit: Visit?
    var hop: HopProgress?
    var drop: DropPlan?
}

// Explicit payload lifetime policy. Transitional callers may stage a plan
// before entering its phase, but unrelated active plans cannot survive entry.
struct StateTransitionContext {
    let next: PetState

    func reconcile(_ travel: inout ActivityTravel) {
        if !next.walking {
            travel.approaching = nil
            travel.walk.goal = nil
        }
        if !next.inDescent { travel.drop = nil }
        if next != .hopping { travel.hop = nil }
    }
}

// State and logical clip are one record, never independently writable.
// A phase-only contact transition keeps playback clock ownership unchanged.
struct CompanionStateMachine {
    private(set) var activity = ActivityState(phase: .idle, logicalClip: .init("idle"),
                                              autonomous: false, generation: 0)
    var travel = ActivityTravel()
    var perchTracking = PerchTracking()

    // Run before a decode (which may recover to idle/drop) and on entry so
    // even a direct phase change uses the same invariant.
    mutating func prepareTransition(to phase: PetState) {
        StateTransitionContext(next: phase).reconcile(&travel)
    }

    mutating func enter(_ phase: PetState, clip: ClipID, autonomous: Bool) {
        prepareTransition(to: phase)
        activity = ActivityState(phase: phase, logicalClip: clip,
                                 autonomous: phase == .action && autonomous,
                                 generation: activity.generation &+ 1)
    }

    mutating func rephase(_ phase: PetState) {
        prepareTransition(to: phase)
        activity = ActivityState(phase: phase, logicalClip: activity.logicalClip,
                                 autonomous: phase == .action && activity.autonomous,
                                 generation: activity.generation &+ 1)
    }
}

// The full gait lifetime: target and authored travel, current progress and
// reference-frame clock. Speed may also be read during grounding/shadow blend.
struct WalkPlan {
    var goal: CGFloat?
    var speed = 0.0
    var cycles = 0
    var elapsed = 0.0
    var span: CGFloat = 0
    var halfSeconds = 0.6
    var origin: CGFloat = 0
    var gaitClipTime = 0.0

    var duration: Double { max(0.20, Double(cycles) * halfSeconds) }

    static func planned(from origin: CGFloat, to goal: CGFloat, edges: CGFloat,
                        speed: CGFloat, halfSeconds: Double, startSpan: CGFloat,
                        fixedSpan: CGFloat, facingLeft: Bool,
                        previousGaitTime: Double) -> WalkPlan? {
        guard [origin, goal, edges, speed, startSpan, fixedSpan].allSatisfy(\.isFinite),
              halfSeconds.isFinite, previousGaitTime.isFinite, speed > 0, halfSeconds > 0,
              startSpan >= 0, fixedSpan >= startSpan, edges >= fixedSpan else { return nil }
        let delta = goal - origin
        let stride = speed * CGFloat(halfSeconds)
        guard stride.isFinite, stride > 0, delta.isFinite,
              let count = Int(exactly: max(0, ((abs(delta)-fixedSpan)/stride).rounded())),
              let capacity = Int(exactly: max(0, ((edges-fixedSpan)/stride).rounded(.down))) else { return nil }
        let cycles = min(count, capacity)
        let sign: CGFloat = facingLeft ? -1 : 1
        let span = stride * CGFloat(cycles)
        let endpoint = origin + sign*(fixedSpan+span)
        let walkOrigin = origin + sign*startSpan
        guard span.isFinite, endpoint.isFinite, walkOrigin.isFinite else { return nil }
        return .init(goal: endpoint, speed: 0, cycles: cycles, elapsed: 0, span: span,
                     halfSeconds: halfSeconds, origin: walkOrigin, gaitClipTime: previousGaitTime)
    }
}

struct Visit {
    let id: CGWindowID
    let point: CGPoint
}

struct HopProgress {
    let path: SillHop
    var checkedLaunch = false
    var checkedCrest = false
}

// Window identity/geometry still have UI-aware setters on the controller;
// observation cadence and departure deadlines are plain tracking state.
struct PerchTracking {
    var mouseWasDown = false
    var stableSince = 0.0
    var nextWindowCheck = 0.0
    var nextSeatProbe = 0.0
    var standAt = 0.0
    var invalidSince: Double?
}

enum CompanionIntent {
    case drowsy, noticeAway, waitForNap, finishNap
    case visitWindow, lifeAction, wander
}

enum ApproachAbort: Equatable { case none, cancel, brake }

struct CursorApproachIntent {
    let abort: ApproachAbort
    let inviteEligible: Bool
}

enum CursorReturnIntent: Equatable { case observe, rest, welcome, holdForReminder }

struct CompanionBrain {
    var idleTimeLeft = 3.0
    var nextLifeAt = 0.0
    var nextVisitAt = 0.0

    mutating func initializeDeadlines(now: Double, random: (ClosedRange<Double>) -> Double) {
        // Preserve the scheduler's original RNG draw order.
        nextLifeAt = now + random(14...28)
        nextVisitAt = now + random(12...24)
    }

    // Pure decision: distinguish an externally held pointer and an existing
    // pursuit from the conditions for a *new* invitation.
    static func approachIntent(input: InputSnapshot, frame: CGRect, aim: CGPoint?,
                               exploring: Bool, enabled: Bool, held: Bool, phase: PetState,
                               seated: Bool, tapping: Bool, stage: Int, awaitingReturn: Bool) -> CursorApproachIntent {
        let allowed = exploring && Polish.approachAllowed(enabled: enabled,
            buttonsDown: input.buttonsDown, draggingExternal: !held && input.buttonsDown,
            cursorSpeed: input.motion.speed)
        let abort: ApproachAbort
        if let aim, !allowed || hypot(input.cursor.x-aim.x, input.cursor.y-aim.y) > frame.width*0.72 ||
            abs(input.cursor.x-frame.midX) < frame.width*0.87 {
            abort = phase == .startWalk || phase == .walk ? .brake : .cancel
        } else {
            abort = .none
        }
        let canInvite = allowed && phase == .idle && !seated && !tapping && stage < 2 && !awaitingReturn
        return .init(abort: abort, inviteEligible: canInvite)
    }

    static func shouldWelcomeAfterPause(due: Bool, autonomous: Bool, phase: PetState,
                                        seated: Bool, resting: Bool, reminder: Bool) -> Bool {
        due && autonomous && phase == .idle && !seated && !resting && !reminder
    }

    // A nearby movement always resets the away stage, even when another
    // action/reminder blocks the greeting. The caller owns that reset and
    // speech/clip side effects, so a reminder retains its existing priority.
    static func nearbyReturnIntent(moved: Bool, nearby: Bool, stage: Int, phase: PetState,
                                   clip: ClipID, queued: Bool, tapping: Bool,
                                   awaitingReturn: Bool, reminder: Bool) -> CursorReturnIntent {
        guard moved && nearby else { return .observe }
        guard stage >= 2, !queued, !tapping, !awaitingReturn,
              phase == .idle || (phase == .action && clip.rawValue == "drowsy") else { return .rest }
        return reminder ? .holdForReminder : .welcome
    }

    static func awayIntent(away: Double, stage: Int, hour: Int) -> CompanionIntent? {
        // Same priorities as before: drowsiness takes precedence over look.
        if away >= Rules.awayDrowsyAfter(hour: hour) && stage < 2 { return .drowsy }
        if away >= 45 && stage == 0 { return .noticeAway }
        if stage >= 2 { return away < 150 ? .waitForNap : .finishNap }
        return nil
    }

    // Return ordered opportunities, not side effects. A window search can
    // fail; only then should the next available intent be tried.
    static func idleIntents(canVisit: Bool, canPlayLife: Bool, canWander: Bool) -> [CompanionIntent] {
        var intents = [CompanionIntent]()
        if canVisit { intents.append(.visitWindow) }
        if canPlayLife { intents.append(.lifeAction) }
        if canWander { intents.append(.wander) }
        return intents
    }
}

enum ReleaseBridgeChoice: String {
    case settle, flight
}

struct TransitionRequest {
    let previous: PetState
    let next: PetState
    let logicalClip: ClipID
    let firstFrame: Int
    let plannedStop: Bool
    let flipped: Bool
    let alphaThreshold: UInt8
    let builtIn: Bool
    let reduceMotion: Bool
    let interruption: CompanionTransitions.Exit?
    let previousCrossfadeDuration: Double
    let canSettle: Bool
    let canFlight: Bool
    let drop: DropPlan?
    let bodyScale: Double
}

struct TransitionPlan {
    let entry: DisplaySample
    let blend: Bool
    let duration: Double
    let releaseBridge: ReleaseBridgeChoice?
}

extension CompanionTransitions {
    // Pure pose/transition planning. The caller owns decode, clocks, state,
    // layers and release-profile lookup. Preserve the authored comparison
    // threshold/grid and tie-breaking; no asset regeneration is involved.
    static func planTransition(from source: DisplaySample?, to clip: LoadedClip,
                               request: TransitionRequest) -> TransitionPlan {
        let id = request.logicalClip.rawValue
        let next = request.next
        var target = DisplaySample(clip: clip, index: min(clip.spec.frames-1, max(0, request.firstFrame)),
                                   flipped: request.flipped)
        var blend = false
        var duration = request.previousCrossfadeDuration
        if let source {
            var change = target.difference(from: source, threshold: request.alphaThreshold)
            // A manual interruption need not coincide with double support.
            // Find the closest part of the deceleration, including a partial turn.
            if next == .stopWalk && !request.plannedStop && request.firstFrame == 0 && clip.spec.frames >= 18 {
                let early = request.previous == .startWalk && source.index < 8
                let indices = early ? 10...17 : 0...9
                var score = Double.infinity
                for i in indices {
                    let frame = DisplaySample(clip: clip, index: i, flipped: request.flipped)
                    let cost = frame.difference(from: source, threshold: request.alphaThreshold)
                    if cost < score { target = frame; score = cost }
                }
                change = score
            }
            if (next == .idle || next == .perched) && request.firstFrame == 0 && clip.spec.loop && source.clip.spec.id != id {
                var best = target, score = change
                for i in stride(from: 1, to: clip.spec.frames, by: 1) {
                    let candidate = DisplaySample(clip: clip, index: i, flipped: request.flipped)
                    let difference = candidate.difference(from: source, threshold: request.alphaThreshold)
                    if difference < score { score = difference; best = candidate }
                }
                if score + 0.008 < change { target = best; change = score }
            }
            let patCut = request.builtIn && (id == "seatpat" || source.clip.spec.id == "seatpat")
            blend = !patCut && request.interruption != .direct &&
                Polish.allowCrossfade(prevFlip: source.flipped, nextFlip: target.flipped,
                                     prevClip: source.clip.spec.id, nextClip: clip.spec.id,
                                     instantImpact: next == .landing, reduceMotion: request.reduceMotion)
            let large = Polish.largePoseChange(prevClip: source.clip.spec.id, nextClip: clip.spec.id) ||
                Polish.dissimilarPose(change)
            duration = (!blend || next == .landing || request.reduceMotion) ? 0.001 :
                (large ? 0.06 : (next.walking ? 0.12 : 0.18))
            if request.interruption == .briefBlend { duration = min(0.06, duration) }
        }
        var bridge: ReleaseBridgeChoice?
        if CompanionSchedule.isHeldClip(source?.clip.spec.id ?? "") {
            if next == .sitDown && request.canSettle { bridge = .settle }
            if next == .falling, let drop = request.drop, drop.cause == .release {
                let curve = Polish.landingCurve(height: Double(drop.height), impactSpeed: drop.topSpeed,
                                                scale: request.bodyScale)
                if curve.flightBlend >= 0.55 && request.canFlight { bridge = .flight }
            }
        }
        return .init(entry: target, blend: blend, duration: duration, releaseBridge: bridge)
    }
}

enum CompanionAnimator {
    static func sample(state: PetState, logicalClip: ClipID, spec: PackClipSpec, time: Double,
                       phase: Int, hop: SillHop?, drop: DropPlan?, stretchLimit: Int?,
                       alignFrames: Bool) -> (Int, Bool) {
        if let hop, state == .hopping { return (hop.index(time, frames: spec.frames), false) }
        if let drop, state.inDescent && logicalClip.rawValue == "rise" {
            return (drop.index(at: time, frames: spec.frames), false)
        }
        return CompanionSchedule.sample(spec, time: time, phase: phase, stretchLimit: stretchLimit,
                                        alignFrames: alignFrames)
    }

    static func blend(elapsed: Double, duration: Double, dt: Double) -> (elapsed: Double, alpha: CGFloat, finished: Bool) {
        let elapsed = elapsed + dt
        if elapsed >= duration { return (elapsed, 1, true) }
        let u = elapsed / duration
        return (elapsed, CGFloat(MotionEasing.smoothstep(u)), false)
    }
}

enum CompanionPresenter {
    static func frame(_ sample: DisplaySample, releaseStrength: Double, on view: Pet3DView) {
        var state = view.renderState
        state.releaseStrength = releaseStrength
        state.current.setSample(sample)
        view.apply(state)
    }

    static func advanceFeedback(on view: Pet3DView, dt: Double) {
        if var emote = view.emote {
            emote.age += dt
            view.emote = emote.age < emote.duration ? emote : nil
        }
    }
}
