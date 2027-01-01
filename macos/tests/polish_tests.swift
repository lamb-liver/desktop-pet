import Foundation

@main
enum PolishTests {
    static func check(_ ok: Bool, _ message: String) {
        if !ok {
            fputs("ERROR: \(message)\n", stderr)
            exit(1)
        }
    }

    static func main() {
        let speech = SpeechPolicy(["version":1, "chance":["head":50], "specialPercent":12, "oncePerPhase":true] as [String:Any])
        var demo = Dialogue(source:"")
        demo.usePackDefault([DialogueLine(event: "head", period: nil, text: "plain"),
                             DialogueLine(event: "head", period: nil, text: "rare", special: true)], builtin:false, events:[], policy:speech)
        check(demo.candidate("head",hour:12,now:0,voiceRoll:50,tierRoll:0) == nil, "quiet roll")
        check(demo.candidate("head",hour:12,now:0,voiceRoll:49,tierRoll:11) == "rare", "rare line")
        check(demo.candidate("head",hour:12,now:0,voiceRoll:49,tierRoll:12) == "plain", "ordinary line")
        var notices = Dialogue(source:"")
        notices.usePackDefault(DialogueParser.lenient("general|*|fallback\nwater|*|drink"), builtin:false, events:[], policy:speech)
        check(notices.candidate("rest",hour:12,now:0,exact:true) == nil &&
              notices.candidate("water",hour:12,now:0,exact:true) == "drink", "exact reminder selection")
        var longGrab = GrabSpeech()
        longGrab.begin(10)
        check(longGrab.takeHeldEvent(16,oncePerPhase:demo.oncePerPhase) == "hold", "first hold")
        check(longGrab.takeHeldEvent(40,oncePerPhase:demo.oncePerPhase) == nil, "one hold per grab")
        demo.shown("plain", now:40)
        demo.usePackDefault(DialogueParser.lenient("head|*|plain"), builtin:false, events:[])
        check(!demo.oncePerPhase && demo.candidate("head",hour:12,now:40,voiceRoll:99) == "plain", "pack isolation")
        check(!Polish.allowCrossfade(prevFlip: true, nextFlip: false, prevClip: "walk", nextClip: "walk",
                                     instantImpact: false, reduceMotion: false), "opposing walk crossfade blocked")
        check(Polish.allowCrossfade(prevFlip: true, nextFlip: true, prevClip: "walk", nextClip: "stop",
                                    instantImpact: false, reduceMotion: false), "same facing walk can blend")
        check(!Polish.allowCrossfade(prevFlip: false, nextFlip: false, prevClip: "idle", nextClip: "idle",
                                     instantImpact: true, reduceMotion: false), "landing stays instant")
        check(Polish.allowCrossfade(prevFlip: true, nextFlip: true, prevClip: "idle", nextClip: "start",
                                    instantImpact: false, reduceMotion: true), "reduce motion still records a same-facing switch")

        // Playback tolerates 8 Hz. The spring's separate cap intentionally limits catch-up after a stall.
        for hz in [8.0, 15, 30] {
            let elapsed = 1 / hz
            check(Polish.clampFrameDt(elapsed) == elapsed, "regular tick preserved")
            var spring = Spring1D(), reference = Spring1D()
            spring.advance(target: 1, freq: 8, damp: 1, dt: elapsed)
            reference.advance(target: 1, freq: 8, damp: 1, dt: min(elapsed, 0.05))
            check(spring.x == reference.x && spring.v == reference.v, "spring uses its own catch-up cap")
        }
        let tiny = Polish.landingCurve(height: 3, impactSpeed: 40, scale: 1)
        check(tiny.skipDrop && tiny.crouch == 0, "2-4 pt drop skips crouch")
        let low = Polish.landingCurve(height: 24, impactSpeed: 80, scale: 1)
        let high = Polish.landingCurve(height: 220, impactSpeed: 640, scale: 1)
        check(low.crouch < high.crouch && low.squash < high.squash, "landing scales with height and speed")
        let a = Polish.landingCurve(height: 109, impactSpeed: 400, scale: 1)
        let b = Polish.landingCurve(height: 111, impactSpeed: 400, scale: 1)
        check(abs(a.flightBlend - b.flightBlend) < 0.12, "no jump across 110 pt")
        check(a.flightBlend < 0.55 && b.flightBlend < 0.70, "flight blend stays continuous")

        var queue = Polish.ActionQueue()
        check(queue.offer("greeting", priority: .user, busy: .autonomous), "user queues over autonomy")
        check(queue.offer("stretch", priority: .user, busy: .autonomous), "pending user action is replaceable")
        check(queue.pending == "stretch", "latest user action wins")
        check(!queue.offer("look", priority: .autonomous, busy: .user), "autonomy cannot override user")
        check(!queue.offer("look", priority: .autonomous, busy: .autonomous) && queue.take() == "stretch",
              "autonomy cannot displace a pending user action even after the busy action ends")
        check(queue.offer("look", priority: .autonomous, busy: .autonomous) &&
              queue.offer("tuck", priority: .user, busy: .autonomous) && queue.take() == "tuck",
              "user action supersedes queued autonomy")
        queue.clear()
        check(queue.pending == nil, "drag hide pack switch clears pending")
        check(Polish.quietAllowsUserClick(quiet: true, interactive: true, passThrough: false), "quiet keeps clicks")
        check(Polish.reduceMotionActive(userPreference: false, systemPreference: true), "system reduce motion honored")
        check(Polish.reduceMotionActive(userPreference: true, systemPreference: false), "user reduce motion honored")
        check(Polish.clampFrameDt(0.125) == 0.125, "8 Hz playback")
        check(!Polish.allowCrossfade(prevFlip: false, nextFlip: false, prevClip: "rightwalk", nextClip: "stop",
                                     instantImpact: false, reduceMotion: false), "native right to left blocked")
        check(Polish.clampFrameDt(2.5) == Polish.maxFrameDt, "sleep dt is clamped")
        check(Polish.clampFrameDt(0.04) == 0.04, "normal dt passes")
        check(Polish.largePoseChange(prevClip: "idle", nextClip: "tuck"), "tuck is a head turn")
        check(!Polish.largePoseChange(prevClip: "idle", nextClip: "look"), "look start stays a small pose")
        check(!Polish.largePoseChange(prevClip: "idle", nextClip: "tilt"), "tilt start stays a small pose")
        check(!Polish.largePoseChange(prevClip: "tilt", nextClip: "idle"), "tilt returns without a large pose cut")
        check(!Polish.largePoseChange(prevClip: "twirl", nextClip: "idle"), "twirl returns without a large pose cut")
        check(Polish.seatedClip("seattilt") && !Polish.largePoseChange(prevClip: "perch", nextClip: "seattilt"),
              "seated tilt stays in the perch pose family")
        check(Polish.largePoseChange(prevClip: "seattilt", nextClip: "idle"), "leaving the sill remains a large pose change")
        check(Polish.dissimilarPose(0.017) && !Polish.dissimilarPose(0.0006), "pose diff shortens blend")

        for pass in [Polish.PassLayer(manual: true), Polish.PassLayer(timed: true), Polish.PassLayer(rule: true)] {
            let result = Polish.resolveRules(.init(), pass, .init())
            check(result.visible && result.clickThrough && !result.autonomous, "each pass source pauses autonomy")
        }
        for scale in [0.75, 1.0, 1.5] {
            check(Polish.landingCurve(height: 4, impactSpeed: 90, scale: scale).skipDrop &&
                 !Polish.landingCurve(height: 4.01, impactSpeed: 90, scale: scale).skipDrop, "point threshold stays physical")
        }
        var vis = Polish.VisibilitySources(asleep: false, manualHide: true, appHide: true, avoidance: false)
        var pass = Polish.PassLayer(manual: true, timed: true, rule: true)
        var life = Polish.AutonomySources(preference: true, quiet: true, batterySaver: true, reduceMotion: false)
        var rules = Polish.resolveRules(vis, pass, life)
        check(!rules.visible && rules.clickThrough && !rules.autonomous, "three layers resolve independently")
        vis.manualHide = false
        rules = Polish.resolveRules(vis, pass, life)
        check(!rules.visible && rules.clickThrough, "clearing manual hide keeps app hide")
        pass.manual = false
        rules = Polish.resolveRules(vis, pass, life)
        check(rules.clickThrough, "clearing manual pass keeps timed and rule")
        life.quiet = false
        rules = Polish.resolveRules(vis, pass, life)
        check(!rules.autonomous, "clearing quiet keeps battery pause")

        check(Polish.missedReminderPolicy(kind: "water", overdueSeconds: 40 * 60, blocked: false, alreadyDelivered: false) == .skipStale,
              "stale water skipped")
        check(Polish.missedReminderPolicy(kind: "rest", overdueSeconds: 120, blocked: true, alreadyDelivered: false) == .hold,
              "hidden reminder waits")
        check(Polish.missedReminderPolicy(kind: "rest", overdueSeconds: 120, blocked: false, alreadyDelivered: true) == .skipStale,
              "missed reminder fires at most once")
        check(Polish.missedReminderPolicy(kind: "zzzBattery", overdueSeconds: 10, blocked: false, alreadyDelivered: false) == .refreshEnergyFirst,
              "battery reminder refreshes first")

        check(!Polish.validateManualEnergy("", cancelled: false).ok, "empty energy rejected")
        check(!Polish.validateManualEnergy("-3", cancelled: false).ok, "negative energy rejected")
        check(!Polish.validateManualEnergy("240", cancelled: false).ok, "already full rejected")
        check(!Polish.validateManualEnergy("241", cancelled: false).ok, "over 240 rejected")
        let cancel = Polish.validateManualEnergy("80", cancelled: true)
        check(cancel.cancelled && !cancel.ok, "cancel keeps previous")
        let ok = Polish.validateManualEnergy("120", cancelled: false)
        check(ok.ok && ok.assumption.contains("上限 240") && ok.estimate.contains("分後滿"), "valid energy shows assumption")

        check(Polish.freshnessLabel(.firstLoad) == "首次載入", "first load label")
        check(Polish.classifyFreshness(linked: true, fetching: false, hasSnapshot: true, authExpired: false,
                                       offline: false, fetchedAt: 0, now: 20) == .synced, "fresh snapshot synced")
        check(Polish.classifyFreshness(linked: true, fetching: false, hasSnapshot: true, authExpired: false,
                                       offline: true, fetchedAt: 0, now: 20) == .offline, "offline label")
        check(Polish.classifyFreshness(linked: true, fetching: false, hasSnapshot: true, authExpired: true,
                                       offline: false, fetchedAt: 0, now: 20) == .authExpired, "auth expired")
        check(!Polish.mayAnnounceFull(snapshotCurrent: 200, snapshotMax: 240, liveCurrent: 240,
                                      freshness: .offline, alreadyAnnounced: false), "stale offline does not announce full")
        check(!Polish.mayAnnounceFull(snapshotCurrent: 240, snapshotMax: 240, liveCurrent: 240,
                                      freshness: .synced, alreadyAnnounced: true), "full notice does not repeat")
        check(Polish.mayAnnounceFull(snapshotCurrent: 240, snapshotMax: 240, liveCurrent: 240,
                                     freshness: .synced, alreadyAnnounced: false), "fresh confirmed full announces")

        check(!Polish.packPathSafe("../secret"), "path traversal rejected")
        check(!Polish.packPathSafe("/tmp/pack/../../etc"), "nested traversal rejected")
        check(Polish.packPathSafe("frames/idle/001.png"), "pack-relative files allowed")
        for path in ["/tmp/pack", "C:\\pack", "\\\\host\\share", "C:/pack", "a/../b", "./a", "a//b"] {
            check(!Polish.packPathSafe(path), "require a relative member path")
        }
        check(Polish.validateManualEnergy(" ２３９ ", cancelled: false).minutesToFull == 6, "full-width energy digits")
        check(Polish.packFallbackMessage("資料夾已移動").contains("內建素材"), "fallback copy is actionable")

        check(DayClock.morningHour(6) && DayClock.morningHour(10) && !DayClock.morningHour(11) && !DayClock.morningHour(5), "morning hours")
        check(DayClock.sleepyHour(23) && DayClock.sleepyHour(5) && !DayClock.sleepyHour(6) && !DayClock.sleepyHour(22), "sleepy hours")
        check(DayClock.dayPart(7) == .morning && DayClock.dayPart(14) == .day && DayClock.dayPart(19) == .evening && DayClock.dayPart(1) == .night, "day part")
        check(DayClock.dayPart(5, minute: 59) == .night && DayClock.dayPart(6, minute: 0) == .morning, "night morning boundary")
        check(DayClock.dayPart(10, minute: 59) == .morning && DayClock.dayPart(11, minute: 0) == .day, "morning day boundary")
        check(DayClock.dayPart(17, minute: 59) == .day && DayClock.dayPart(18, minute: 0) == .evening, "day evening boundary")
        check(DayClock.dayPart(22, minute: 59) == .evening && DayClock.dayPart(23, minute: 0) == .night, "evening night boundary")
        check(DayClock.morningGreetDue(hour: 6, minute: 0, today: "2026-12-25", lastGreeted: ""), "first morning greet")
        check(!DayClock.morningGreetDue(hour: 6, minute: 0, today: "2026-12-25", lastGreeted: "2026-12-25"), "same day silent")
        check(DayClock.morningGreetDue(hour: 10, minute: 59, today: "2026-12-26", lastGreeted: "2026-12-25"), "next morning greet")
        check(!DayClock.morningGreetDue(hour: 11, minute: 0, today: "2026-12-26", lastGreeted: "2026-12-25"), "daytime skips morning")
        check(Rules.reminderHoldsSpeech(due: true, bannerVisible: false) &&
              Rules.reminderHoldsSpeech(due: false, bannerVisible: true) &&
              !Rules.reminderHoldsSpeech(due: false, bannerVisible: false), "reminder holds speech")
        check(Rules.awayDrowsyAfter(hour: 23) == 90 && Rules.awayDrowsyAfter(hour: 5) == 90 &&
              Rules.awayDrowsyAfter(hour: 14) == 120, "night drowsy sooner")
        check(Rules.returnClip(contacts: 0, poses: true) == "look" &&
              Rules.returnClip(contacts: 3, poses: true) == "greeting" &&
              Rules.returnClip(contacts: 8, poses: true) == "nuzzle" &&
              Rules.returnClip(contacts: 8, poses: true, nuzzle: false) == "greeting" &&
              Rules.returnClip(contacts: 8, poses: false) == "look", "return clips")
        let pool = DialogueStore(source: "head|*|a\nhead|*|b\nhead|*|c\nhead|*|d")
        struct FixedRandom: RandomNumberGenerator {
            mutating func next() -> UInt64 { UInt64.max }
        }
        var rng = FixedRandom()
        var picker = LinePicker()
        func pick(_ time: Double) -> String? {
            picker.candidate("head", period: .day, now: time, store: pool, using: &rng)
        }
        check(pick(0) == "d", "injected selection")
        picker.shown("d", now: 0)
        check(pick(5.99) == nil && pick(6) == "c", "one cooldown")
        picker.shown("c", now: 6)
        picker.shown("b", now: 12)
        check(pick(18) == "a", "last three lines stay blocked")
        picker.shown("a", now: 18)
        check(pick(24) == "d", "oldest line available")
        let malformed = "head||*|bad"
        check(DialogueParser.lenient(malformed).isEmpty &&
              (try? DialogueParser.strict(malformed, events: ["head"])) == nil, "empty fields do not shift columns")
        check(BehaviorScheduler.mood(period: .day, contacts: 0, idleAway: 90, sinceInteract: 90) == .sleepy &&
              Rules.awayDrowsyAfter(hour: 13) == 120, "sleepy weighting precedes the daytime away response")

        var streak = TapRepeat()
        check(!streak.note("head", now: 0) && !streak.note("head", now: 1) && streak.note("head", now: 2),
              "third same-zone tap teases")
        check(!streak.note("head", now: 2.1), "fourth tap does not repeat")
        streak.reset()
        _ = streak.note("head", now: 0)
        _ = streak.note("head", now: 1)
        check(!streak.note("head", now: 4.01), "repeat window expired")
        streak.reset()
        _ = streak.note("head", now: 0)
        _ = streak.note("head", now: 0.4)
        check(!streak.note("coat", now: 0.8) && streak.count == 1, "zone change clears repeat")
        streak.reset()
        check(streak.count == 0, "drag clears repeat")
        check(Rules.repeatTapWindow == 3 && Rules.repeatTapCount == 3 && Rules.lineCooldown == 6, "shared tap numbers")
        check(Rules.holdResigned == 6 && Rules.heldPoseDelay == 0.12, "shared grab numbers")
        check(Rules.lineGroups("leftShoe") == ["leftShoe", "shoe", "general"], "shoe fallback groups")

        var grab = GrabSpeech()
        grab.begin(10)
        check(grab.shortGrab(15.99) && grab.holdEvent(10.05) == nil, "short grab stays lift")
        grab.noteLift(true)
        check(grab.holdEvent(12) == nil, "lift spoken skips struggle")
        check(grab.holdEvent(16) == "hold", "long grab becomes resigned")
        check(grab.releaseEvent(perched: false) == "drop", "air release drops")
        check(grab.releaseEvent(perched: true) == "perch", "sill release prefers perch")
        grab.end()
        grab.begin(20)
        check(grab.holdEvent(20.20) == "struggle", "unspoken lift can struggle")
        check(grab.releaseEvent(perched: false) == "drop", "short release is drop")

        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        var dialogue = Dialogue(source: "head|*|原台詞")
        try! "head|*|已載入".write(to: temp, atomically: true, encoding: .utf8)
        check(dialogue.load(temp), "load valid dialogue")
        try! "head|*|候選一\nhead|*|候選二".write(to: temp, atomically: true, encoding: .utf8)
        let preview = dialogue.inspect(temp)
        check(preview.0 && preview.1.contains("2 句"), "inspect counts dialogue lines")
        check(dialogue.candidate("head", hour: 12, now: 1) == "已載入", "inspect leaves loaded dialogue")
        try! "head|invalid|bad".write(to: temp, atomically: true, encoding: .utf8)
        let bad = dialogue.inspect(temp)
        check(!bad.0 && bad.1.contains("第 1 行"), "inspect reports line error")
        check(dialogue.candidate("head", hour: 12, now: 1) == "已載入", "failed inspect leaves dialogue")

        check(!dialogue.load(temp) && dialogue.usingCustom &&
              dialogue.candidate("head", hour: 12, now: 1) == "已載入", "failed reload leaves valid custom dialogue")
        print("PASS polish tests")
    }
}
