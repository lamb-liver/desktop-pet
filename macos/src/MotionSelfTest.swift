import Foundation

// Retain --self-test as a standalone deployment acceptance gate.
func runMotionSelfTest() {
    precondition(walkEaseFactor(elapsed: 0.04, remaining: 2) < 0.25, "walk ease-in should start slow")
    precondition(walkEaseFactor(elapsed: 0.40, remaining: 2) > 0.98, "walk cruise after ease-in")
    precondition(walkEaseFactor(elapsed: 1.2, remaining: 0.05) < 0.30, "walk ease-out near goal")
    precondition(abs(stridePlaybackRate(horizontalSpeed: 25.3, cruiseSpeed: 50.6) - 0.5) < 0.02, "stride rate tracks speed")
    precondition(stridePlaybackRate(horizontalSpeed: 8.1, cruiseSpeed: 50.6) < 0.20, "stride follows slow ground speed")
    var delay = TurnDelay()
    delay.start()
    precondition(!delay.advance(0.05), "turn waits for settle")
    precondition(delay.advance(0.20), "turn completes after settle")
    var gaze = GazeHysteresis()
    precondition(gaze.observe(0.02) == 0, "gaze deadzone holds center")
    precondition(gaze.observe(-0.20) == -1, "gaze commits left")
    precondition(gaze.observe(-0.02) == -1, "gaze hysteresis holds left")
    precondition(gaze.observe(0.05) == 0, "gaze returns to center past release")
    var squash = LandingSquash()
    squash.impact(fallSpeed: 640, scale: 1)
    precondition(squash.scaleY < 0.97 && squash.scaleX > 1.0, "landing squash compresses with feet planted")
    for _ in 0..<90 { squash.advance(1.0 / 60.0) }
    precondition(abs(squash.scaleY - 1) < 0.02, "squash rebounds to rest")
    var sway = DragSway()
    for _ in 0..<20 { sway.advance(vx: 900, dt: 1.0 / 60.0, held: true, freedom: 1) }
    precondition(abs(sway.angle) > 2 && abs(sway.angle) <= 11.01, "drag sway follows velocity within cap")
    for _ in 0..<80 { sway.advance(vx: 0, dt: 1.0 / 60.0, held: false, freedom: 1) }
    precondition(abs(sway.angle) < 0.4, "drag sway damps to rest")
    var pet = PettingDetector()
    var reply: String?
    for i in 0..<18 {
        let x = 0.42 + 0.03 * sin(Double(i) * 0.7)
        reply = pet.sample(nx: x, ny: 0.84, now: Double(i) * 0.05, overBody: true, buttonsDown: false) ?? reply
    }
    precondition(reply == "nuzzle", "gentle head petting should nuzzle")
    var shortSweep = PettingDetector()
    var shortReply: String?
    for i in 0..<8 {
        let x = 0.46 + 0.02 * Double(i % 2 == 0 ? 1 : -1)
        shortReply = shortSweep.sample(nx: x, ny: 0.76, now: Double(i) * 0.05, overBody: true, buttonsDown: false) ?? shortReply
    }
    precondition(shortReply == "nuzzle", "short hat sweep should nuzzle")
    var seatedPet = PettingDetector()
    var seatedReply: String?
    for i in 0..<10 {
        let x = 0.45 + 0.025 * Double(i % 2 == 0 ? 1 : -1)
        seatedReply = seatedPet.sample(nx: x, ny: 0.64, now: Double(i) * 0.05, overBody: true, buttonsDown: false, seated: true) ?? seatedReply
    }
    precondition(seatedReply == "nuzzle", "seated head petting should nuzzle")
    var idle = InactivityWatch()
    _ = idle.observe(now: 0, userMoved: true)
    _ = idle.observe(now: 901, userMoved: false)
    precondition(idle.observe(now: 902, userMoved: true), "welcome back after long inactivity")
    var life = BehaviorScheduler()
    let a = life.pick(rnd01: 0.1, hour: 14, contacts: 4, stretch: true, poses: true, idleAway: 0)
    let b = life.pick(rnd01: 0.1, hour: 14, contacts: 4, stretch: true, poses: true, idleAway: 0)
    let c = life.pick(rnd01: 0.1, hour: 14, contacts: 4, stretch: true, poses: true, idleAway: 0)
    precondition(a != b && b != c && a != c, "scheduler avoids recent repeats")
    var sawTilt = false, sawTwirl = false
    for i in 0..<1000 {
        var idleNew = BehaviorScheduler()
        let clip = idleNew.pick(rnd01: Double(i) / 1000.0, hour: 14, contacts: 0, stretch: true, poses: true, idleAway: 0, tilt: true, twirl: true)
        if clip == "tilt" { sawTilt = true }
        if clip == "twirl" { sawTwirl = true }
    }
    precondition(sawTilt && sawTwirl, "standing idle can choose tilt and twirl")
    for i in 0..<40 {
        var idleOld = BehaviorScheduler()
        let clip = idleOld.pick(rnd01: Double(i) / 40.0, hour: 14, contacts: 0, stretch: true, poses: true, idleAway: 0)
        precondition(clip != "tilt" && clip != "twirl", "missing idle clips stay unused")
    }
}
