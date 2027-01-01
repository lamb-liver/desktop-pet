import Foundation
import CoreGraphics

// Shared, clamped cubic easing for physics and presentation. The clamping
// keeps callers from extrapolating beyond a completed transition.
enum MotionEasing {
    static func smoothstep(_ value: Double) -> Double {
        let u = max(0, min(1, value))
        return u*u*(3-2*u)
    }
}

// Rise is authored on a 36-frame reference. Display pose selection rounds,
// whereas losing a sill happens at the floor of the standing-frame ratio.
enum RiseReference {
    static let last = 35.0
    static let standing = 31.0

    static func index(pose: Double, frames: Int) -> Int {
        let end = max(0, frames - 1)
        return max(0, min(end, Int((pose * Double(end) / last).rounded())))
    }

    static func departureFrame(frames: Int) -> Int {
        let end = max(0, frames - 1)
        return end * Int(standing) / Int(last)
    }
}

// The panel travels to a fixed floor. Knee compression uses the pack's own
// poses with the soles planted, so neither the panel nor its mask is scaled.
// Velocity is measured in screen points per second, independent of the
// number of mouse events. Ignore subpixel jitter and expire old throws.
struct DragMotion {
    private var point = CGPoint.zero
    private var stamp: Double = 0
    private var speed = CGVector.zero

    mutating func begin(_ p: CGPoint, at now: Double) {
        point = p
        stamp = now
        speed = .zero
    }

    mutating func sample(_ p: CGPoint, at now: Double) {
        let dt = now-stamp
        guard dt >= 0.004 else { return }
        defer { point = p; stamp = now }
        guard dt <= 0.12 else { speed = .zero; return }
        let weight = 1 - exp(-dt/0.035)
        func axis(_ d: CGFloat, old: CGFloat) -> CGFloat {
            let value = min(1100,max(-1100,d/dt))
            return old + (value-old)*weight
        }
        speed.dx = axis(p.x-point.x,old:speed.dx)
        speed.dy = axis(p.y-point.y,old:speed.dy)
    }

    func velocity(at now:Double) -> CGVector {
        let u = min(1,max(0,(now-stamp-0.025)/0.095))
        let remaining = 1 - MotionEasing.smoothstep(u)
        return CGVector(dx:speed.dx*remaining,dy:speed.dy*remaining)
    }

    // Horizontal remains signed; downward is a nonnegative magnitude, not
    // the y component of a screen-space velocity vector.
    func release(at now:Double) -> (horizontal: CGFloat, downward: CGFloat) {
        let v = velocity(at:now)
        let sideways = max(0,abs(v.dx)-55)*0.32
        return (horizontal: v.dx < 0 ? -sideways : sideways, downward: max(0, -v.dy - 25))
    }
}

enum DropCause: String { case release, departure, lostSupport, interrupted }

struct DropPlan {
    let cause: DropCause
    let lateDepartureBend: Bool
    let height, initialSpeed, topSpeed, gravity, accelerationTime, cruiseTime, brakeTime: Double
    let startPose, airPose, contactPose, deepestPose, compression, recovery: Double
    private var flightTime: Double { accelerationTime + cruiseTime + brakeTime }
    // A seated character needs time to unfold even if the sill is low.
    var contactTime: Double { max(flightTime, startPose < 12 ? 0.39 : 0) }
    let startX, drift: CGFloat
    func horizontal(at t: Double) -> CGFloat {
        let u = max(0, min(1, t / max(0.001, min(contactTime, 0.42))))
        return startX + drift * (1 - pow(1-u, 3))
    }
    var duration: Double { contactTime + compression + recovery }

    init(cause: DropCause, height h: Double, scale: Double, downward: Double, start: Double, x: CGFloat = 0, horizontal: CGFloat = 0,
         bounds: ClosedRange<CGFloat>? = nil, smoothDeparture: Bool = false) {
        self.cause = cause
        height = max(0,h)
        let size = max(0.75,min(1.5,scale))
        lateDepartureBend = smoothDeparture && cause == .departure && height > 360 * size && start >= 24
        let strength = min(1,sqrt(height/(420 * size)))
        let factor = sqrt(size)
        // Impart only recent downward momentum. Upward throws do not
        // launch a borderless window off the top of a display.
        let entry: Double
        switch cause {
        case .release:
            gravity = 1710 * factor
            entry = max(0,min(260 * factor,downward * 0.40))
        case .departure:
            gravity = 1550 * factor
            entry = 22 * factor
        case .lostSupport:
            gravity = 1850 * factor
            entry = 65 * factor
        case .interrupted:
            gravity = 1680 * factor
            entry = 36 * factor
        }
        let brake = 9800.0 * factor
        initialSpeed = min(entry,sqrt(2 * gravity * height) * 0.55)
        let cap = min(910,(650 + 215 * min(1,height/(800 * size))) * factor)
        let peak = sqrt((2 * height + initialSpeed * initialSpeed/gravity) / (1/gravity + 1/brake))
        topSpeed = min(cap,peak)
        accelerationTime = (topSpeed - initialSpeed)/gravity
        brakeTime = topSpeed/brake
        let ramp = (initialSpeed + topSpeed) * accelerationTime/2 + topSpeed * brakeTime/2
        cruiseTime = max(0,height - ramp)/max(1,topSpeed)

        // Coordinates on the 36-frame reference rise. Keep the soles at
        // the same height throughout contact (reference frames 19...31).
        startX = x
        let impulse = min(1, height/(160*size)) * min(0.42,accelerationTime+cruiseTime+brakeTime)
        let travel = max(-36*size, min(36*size, horizontal * impulse / 3))
        if cause == .release, let bounds {
            drift = min(bounds.upperBound,max(bounds.lowerBound,x+travel))-x
        } else {
            // No screen geometry means no horizontal impulse, not a hidden
            // zero-width screen centered at the origin.
            drift = 0
        }
        startPose = min(RiseReference.last,max(0,start))
        // Ease into a crouch only as the release clears the floor. A
        // 4 pt adjustment should not have the same landing as a full jump.
        let u = min(1,max(0,(height/size - 4)/48))
        let impact = MotionEasing.smoothstep(u)
        let reach = min(1,height/(130*size))
        let tuck:Double = cause == .lostSupport ? 11 : (cause == .departure ? 8 : 9)
        airPose = RiseReference.standing - (1 + tuck * reach)*impact
        contactPose = RiseReference.standing - (2 + 3 * reach)*impact
        let bend = (1 + (cause == .departure ? 4 : 5) * strength)*impact
        deepestPose = max(19,contactPose - bend)
        compression = 0.035 + 0.032*impact + 0.046*strength
        recovery = 0.055 + 0.080*impact + 0.125*strength
    }

    func remaining(at t:Double) -> Double {
        if t <= 0 { return height }
        if t >= contactTime { return 0 }
        let t = t * flightTime / contactTime
        if t < accelerationTime {
            return max(0,height - initialSpeed*t - gravity*t*t/2)
        }
        let left = flightTime-t
        if left > brakeTime { return topSpeed*(left-brakeTime/2) }
        return topSpeed * left * left / (2 * max(0.00001,brakeTime))
    }

    func pose(at t:Double) -> Double {
        func mix(_ a:Double,_ b:Double,_ u:Double) -> Double {
            a + (b-a) * MotionEasing.smoothstep(u)
        }
        if t < contactTime {
            if lateDepartureBend {
                // A long step off a window is not the same as being dropped.
                // Keep a relaxed, nearly extended posture while airborne, and
                // prepare the knees just before the actual floor contact.
                let preparation = min(0.28, contactTime * 0.32)
                let airTime = max(0.001, contactTime - preparation)
                let relaxed = max(contactPose + 1, min(startPose, 29))
                if t < airTime { return mix(startPose, relaxed, t / airTime) }
                return mix(relaxed, contactPose, (t-airTime)/max(0.001,preparation))
            }
            if contactPose > 29 && startPose >= 12 {
                return mix(startPose,contactPose,t/max(0.001,contactTime))
            }
            let seated = startPose < 12
            let tuckTime = min(contactTime * (seated ? 0.80 : 0.52),seated ? 0.18 : 0.24)
            let reachTime = min(contactTime * (seated ? 0.19 : 0.32),0.19)
            let extend = contactTime - reachTime
            // Relax the knees progressively instead of holding the same pose
            // for most of a long fall. Keep very short drops close to standing.
            let depth = min(1,max(0,(extend-tuckTime)/0.56))
            let gathered = max(18,airPose-2*depth)
            let ready = mix(airPose,25,depth)
            if t < tuckTime {
                let u = t/max(0.001,tuckTime)
                return seated ? startPose + (gathered-startPose)*u : mix(startPose,gathered,u)
            }
            if t < extend { return mix(gathered,ready,(t-tuckTime)/max(0.001,extend-tuckTime)) }
            return mix(ready,contactPose,(t-extend)/max(0.001,reachTime))
        }
        let since = t-contactTime
        if since < compression { return mix(contactPose,deepestPose,since/compression) }
        return mix(deepestPose,RiseReference.standing,(since-compression)/recovery)
    }

    func index(at t:Double, frames:Int) -> Int {
        RiseReference.index(pose: pose(at:t), frames: frames)
    }
}


// Both directions share the pack's planted-foot segment of rise.
struct SillHop {
    let from, to: CGPoint
    let prepare, flight, arc: Double
    var duration: Double { prepare + flight }
    init(from:CGPoint, to:CGPoint, scale:CGFloat, ceiling:CGFloat) {
        self.from = from
        self.to = to
        let rise = max(0,to.y-from.y)
        prepare = 0.14 + min(0.10,rise/(2200*scale))
        flight = min(0.80,0.23 + sqrt(rise/(1250*scale)) + abs(to.x-from.x)/(950*scale))
        arc = min(max(0,ceiling-to.y), min(32*scale,8*scale+rise*0.09))
    }
    func point(_ t:Double) -> CGPoint {
        if t <= prepare { return from }
        if t >= duration { return to }
        let u = min(1,max(0,(t-prepare)/flight))
        let ease = MotionEasing.smoothstep(u)
        let rise = to.y-from.y
        let y: CGFloat
        if rise + arc < 0 {
            // A destination below the entire hop arc has no real-valued
            // ascent root. Use a bounded descending transfer, with the same
            // timing and easing as horizontal motion. Do not strand the pet
            // above its target (normal upward hops keep their parabola).
            y = from.y + rise * ease
        } else {
            // A parabolic ascent, crest just above the sill and settle onto it.
            let lift = sqrt(max(0,rise+arc)), drop = sqrt(arc)
            y = from.y + lift*lift - pow(lift-(lift+drop)*u,2)
        }
        return CGPoint(x:from.x+(to.x-from.x)*ease,y:y)
    }
    func index(_ t:Double, frames:Int) -> Int {
        let phase = min(1,max(0,(t-prepare)/flight))
        let pose:Double
        if t < prepare { pose = RiseReference.standing - 10*sin(.pi*t/prepare) }
        else { pose = RiseReference.standing - 12*sin(.pi*phase) + (RiseReference.last - RiseReference.standing)*phase }
        return RiseReference.index(pose: pose, frames: frames)
    }
}

// Physics returns deflection directions, not row numbers in a wind strip.
enum WindDirection: Equatable {
    case lateral(hair: Int, cloth: Int)
    case vertical(upward: Bool)
}

enum WindFrameGroup {
    static func index(for direction: WindDirection) -> Int? {
        switch direction {
        case .vertical(let upward): return upward ? 8 : 9
        case .lateral(let hair, let cloth):
            guard (-1...1).contains(hair), (-1...1).contains(cloth) else { return nil }
            let cell = (cloth + 1) * 3 + hair + 1
            // Preserve the eight lateral wind groups; the center is hanging.
            return cell == 4 ? nil : (cell > 4 ? cell - 1 : cell)
        }
    }
}

// Calibrated in points at the canonical width. The offset is driven by
// acceleration with modest sustained air drag, integrated at <= 1/120 s.
struct FollowThrough {
    private struct Spring {
        var x=0.0, speed=0.0
        var bin=0
        mutating func advance(_ target:Double, _ frequency:Double, _ dt:Double) {
            speed += (frequency*frequency*(target-x)-1.25*frequency*speed)*dt
            x = min(1.3,max(-1.3,x+speed*dt))
            if abs(x)<0.21 { bin=0 }
            if abs(x)>0.39 { bin=x<0 ? -1:1 }
        }
    }
    private var hair=Spring(), cloth=Spring(), vertical=Spring()
    private var previous=CGVector.zero
    private var lastTime:Double?
    // Seed the differentiation baseline from actual velocity at every
    // history reset. Constant movement following a gap is drag, not impulse.
    mutating func reset(velocity: CGVector, time: Double, scale: CGFloat) {
        self = Self()
        previous = CGVector(dx: velocity.dx / scale, dy: velocity.dy / scale)
        lastTime = time
    }

    mutating func sampleDirection(_ velocity: CGVector, time: Double, scale: CGFloat) -> WindDirection? {
        let dt = time-(lastTime ?? time)
        if lastTime == nil || dt > 0.3 || dt < 0 {
            reset(velocity: velocity, time: time, scale: scale)
            return nil
        }
        if dt>=0.002 {
            let vx=velocity.dx/scale, vy=velocity.dy/scale
            let ax=(vx-previous.dx)/dt, ay=(vy-previous.dy)/dt
            let n=Int(ceil(dt*120)), step=dt/Double(n)
            let drag=max(-1,min(1,-vx/950))
            let impulse=max(-3,min(3,-ax/5100))
            let heave=max(-2.2,min(2.2,-ay/6200-vy/1050))
            for _ in 0..<n {
                hair.advance(impulse+drag,24,step)
                cloth.advance(impulse*0.85+drag,14,step)
                vertical.advance(heave,18,step)
            }
            previous=CGVector(dx:vx,dy:vy)
            lastTime=time
        }
        if vertical.bin != 0 && abs(vertical.x)>max(abs(hair.x),abs(cloth.x))+0.12 {
            return .vertical(upward: vertical.bin > 0)
        }
        if hair.bin == 0 && cloth.bin == 0 { return nil }
        return .lateral(hair: hair.bin, cloth: cloth.bin)
    }

    // Compatibility for the current frame-selection caller; the direction
    // integration above is independent of the authored wind strip.
    mutating func sample(_ velocity:CGVector, time:Double, scale:CGFloat) -> Int? {
        sampleDirection(velocity, time: time, scale: scale).flatMap(WindFrameGroup.index)
    }
}

// A short pause after moving into range is an invitation. Never pursue
// indefinitely, jump screens, or treat an unmoving pointer at startup as one.
struct Curiosity {
    var last:CGPoint?
    var target:CGPoint?
    var elapsed=0.0
    var cooldown=0.0
    mutating func reset(_ seconds:Double=0) {
        target=nil; elapsed=0
        cooldown=max(cooldown,seconds)
    }
    mutating func observe(_ cursor:CGPoint, frame:CGRect, area:CGRect, dt:Double, eligible:Bool) -> CGFloat? {
        cooldown=max(0,cooldown-dt)
        let old=last
        last=cursor
        let w=frame.width, dx=cursor.x-frame.midX
        guard eligible, cooldown<=0, let old, area.contains(cursor),
              abs(dx)>=1.43*w && abs(dx)<=3.7*w,
              cursor.y>=frame.minY, cursor.y<=frame.minY+1.8*frame.height else { reset();return nil }
        if let q=target, hypot(cursor.x-q.x,cursor.y-q.y)>10 {
            // Re-anchor while a slow movement continues, even below 3 pt/tick.
            target=cursor
            elapsed=0
        }
        if target==nil && hypot(cursor.x-old.x,cursor.y-old.y)>=3 { target=cursor }
        guard target != nil else { return nil }
        elapsed+=dt
        guard elapsed>=0.78 else { return nil }
        let travel = min(1.65*w, max(0, abs(dx) - max(w*0.94, 28)))
        reset(32)
        let stop = frame.minX + (dx < 0 ? -travel : travel)
        // Return the single intended destination in same-display coordinates.
        return min(max(area.minX,area.maxX-w), max(area.minX,stop))
    }
}

// Only the capped count survives a relaunch. No input history or timestamps are saved.
struct Bond {
    static let key = "pet.contacts.v1"
    private let defaults: UserDefaults
    private(set) var contacts: Int
    private var lastCredit = -Double.infinity

    init(defaults: UserDefaults) {
        self.defaults = defaults
        contacts = min(8, max(0, defaults.integer(forKey: Self.key)))
    }

    var title: String { contacts >= 8 ? "親密" : contacts >= 3 ? "熟悉" : "初見" }

    mutating func credit(at time: Double) {
        guard time-lastCredit >= 4, contacts < 8 else { return }
        contacts += 1
        lastCredit = time
        defaults.set(contacts, forKey: Self.key)
    }
}

struct AwayTracker {
    var away = 0.0
    var stage = 0
    var lastCursor: CGPoint?

    mutating func rest() { away = 0; stage = 0 }
}

struct GazeFilter {
    var x = 0.0, y = 0.0, watching = 0.0

    mutating func lookIndex(dx:Double,dy:Double,dt:Double,phase:Double) -> Int {
        let rate = 1-exp(-dt*10)
        x += (max(-1,min(1,dx))-x)*rate
        y += (max(-1,min(1,dy))-y)*rate
        let blink = phase.truncatingRemainder(dividingBy:3.65)
        return (blink > 3.51 ? 45 : 0) + 9*(2+Int((y*2).rounded())) + 4+Int((x*4).rounded())
    }
}

// Keep contact/rest as one domain operation while storing each concern in its
// own small value type. The forwarding properties are migration-compatible
// for presentation/controller callers and never allow direct bond mutation.
struct SocialState {
    static let key = Bond.key
    private var relationship: Bond
    var absence = AwayTracker()
    var gaze = GazeFilter()

    init(defaults: UserDefaults) { relationship = Bond(defaults: defaults) }
    var contacts: Int { relationship.contacts }
    var bond: String { relationship.title }

    var away: Double {
        get { absence.away }
        set { absence.away = newValue }
    }
    var stage: Int {
        get { absence.stage }
        set { absence.stage = newValue }
    }
    var lastCursor: CGPoint? {
        get { absence.lastCursor }
        set { absence.lastCursor = newValue }
    }
    var gazeX: Double {
        get { gaze.x }
        set { gaze.x = newValue }
    }
    var gazeY: Double {
        get { gaze.y }
        set { gaze.y = newValue }
    }
    var watching: Double {
        get { gaze.watching }
        set { gaze.watching = newValue }
    }

    mutating func rest() { absence.rest() }
    mutating func contact(_ time:Double) {
        // Rest even when rate limiting or the capped bond rejects credit.
        absence.rest()
        relationship.credit(at: time)
    }
    mutating func lookIndex(dx:Double,dy:Double,dt:Double,phase:Double) -> Int {
        gaze.lookIndex(dx: dx, dy: dy, dt: dt, phase: phase)
    }
}

// Stabilize the *selection*, not the physical velocity/sway or animation phase.
// nil denotes hanging. A candidate must persist and the previous accepted
// variant gets time to finish its short visual transition before replacement.
struct HeldVariantClock {
    private var accepted = -1
    private var pending = -1
    private var since: Double = 0
    private var changed: Double = -.infinity
    private var previousTime: Double?
    mutating func select(_ requested: Int?, at now: Double, ready: Bool = true) -> Int? {
        if let previousTime, now < previousTime || now - previousTime > 0.3 { self = Self() }
        previousTime = now
        let candidate = requested ?? -1
        if candidate != pending { pending = candidate; since = now }
        if ready, pending != accepted, now - since >= 0.05 - 1e-8, now - changed >= 0.11 - 1e-8 {
            accepted = pending; changed = now
        }
        return accepted < 0 ? nil : accepted
    }
}

// The latest validated support remains the target. Keep true screen coordinates
// for hit-testing during the transition, and never animate beyond the support.
struct SeatApproach {
    let start: CGPoint
    var target: CGPoint
    let duration: Double
    private(set) var elapsed = 0.0
    init?(from: CGPoint, to: CGPoint) {
        let distance = hypot(to.x-from.x,to.y-from.y)
        guard distance > 28 else { return nil }
        start = from; target = to
        duration = min(0.18, max(0.12, Double(distance/900)))
    }
    mutating func advance(_ dt: Double) -> CGPoint {
        elapsed = min(duration, elapsed + max(0, dt))
        let u = elapsed/duration
        let eased = CGFloat(MotionEasing.smoothstep(u))
        return CGPoint(x:start.x+(target.x-start.x)*eased,
                       y:start.y+(target.y-start.y)*eased)
    }
    var finished: Bool { elapsed >= duration }
}
