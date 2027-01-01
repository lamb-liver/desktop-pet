// Exercise actual controller transitions with isolated preferences and a simulated ledge.
func checkSeatedTransitions() {
    check(CompanionTransitions.perchPhase(completedPat:true,builtIn:false,frames:75) == 0, "external perch")
    check(CompanionTransitions.perchPhase(completedPat:true,builtIn:true,frames:24) == 0, "short perch")
    resetPose()
    let ledge = CGRect(x:area.midX-200,y:area.midY-160,width:400,height:160)
    mockWindows = [(1001,ledge)]
    check(p.tryPerch(at:CGPoint(x:ledge.midX,y:ledge.maxY)), "sit for pat")
    let now = PetRuntime.uptime()
    p.enterState(.perched,clip:"seatpat",now:now)
    p.clipTime = 23.7 / 15
    tick()
    check(p.activeClipID == "perch" && p.frameIndex == 24 && p.view.prevImage == nil, "no duplicate frame or blend")
    tick(2)
    check(p.frameIndex == 25, "continue perch phase")
    for i in 0..<75 {
        let wait = CompanionTransitions.framesUntilPat(from:i)
        check((0...6).contains(wait), "pat entry wait bound")
        p.enterState(.perched,clip:"perch",now:now,firstFrame:i)
        p.enterState(.perched,clip:"seatpat",now:now)
        check(p.view.prevImage == nil, "no double image on entry")
    }
    let before = p.social.contacts
    for i in 0..<23 {
        p.enterState(.perched,clip:"seatpat",now:now)
        p.clipTime = Double(i)/15
        tick()
        let swing = p.perch.nextSwing
        p.kickFeet()
        tick(3)
        check(p.activeClipID == "swing" && p.view.prevImage == nil && p.perch.nextSwing == swing &&
              p.social.contacts == before, "interrupted pat cannot complete")
        func startPat() {
            p.enterState(.perched,clip:"seatpat",now:now)
            p.clipTime = Double(i)/15
            tick()
        }
        startPat()
        p.beginRise(then:nil)
        check(p.state == .rising && p.view.prevImage == nil && p.perch.nextSwing == swing, "pat to rise")
        startPat()
        p.applyProtection(true,now:now)
        check(p.activeClipID == "perch" && p.view.prevImage == nil && p.perch.nextSwing == swing, "pat hidden")
        p.shielded = false
        startPat()
        let h = point(0.35,0.67), end = CGPoint(x:h.x+40,y:h.y+50)
        p.grab(h)
        p.drag(end)
        check(p.dragged && p.seat == nil && p.view.prevImage == nil &&
              p.perch.nextSwing == swing && p.social.contacts == before, "pat to drag")
        p.release(clicks:1,at:end)
        check(p.tryPerch(at:CGPoint(x:ledge.midX,y:ledge.maxY)), "reset ledge")
    }
    resetPose()
    print("PASS seated pat alignment, interruptions and external pack fallback")
}
checkSeatedTransitions()

func checkTapAndFeedback() {
    resetPose()
    let preference = p.reduceMotionPreference
    defer { p.reduceMotionPreference = preference; p.view.emote = nil; p.cancelTap() }
    p.reduceMotionPreference = true
    p.respond("♪", .systemPink)
    check(p.view.emote?.driftX == 0, "reduced motion stops emote drift")
    let timer = Timer(timeInterval: 1, repeats: false) { _ in }
    p.tapState = .init(timer: timer, zone: .coat, anchor: .zero, seatID: 7, deadline: 42,
                       actionID: "look", interruptOnRelease: "look", dialogue: "coat")
    p.cancelTap()
    check(!timer.isValid && p.tapState.timer == nil && p.tapState.zone == nil &&
          p.tapState.anchor == nil && p.tapState.seatID == nil && p.tapState.deadline == 0 &&
          p.tapState.actionID == nil && p.tapState.interruptOnRelease == nil &&
          p.tapState.dialogue.isEmpty, "cancel tap invalidates timer and forgets pending action")
    let unmounted = Companion3D()
    unmounted.pack = p.pack
    let expected = CGPoint(x: unmounted.panelSize.width * CGFloat(p.pack.manifest.sitXFrac),
                           y: unmounted.panelSize.height * CGFloat(p.pack.manifest.seatYFrac))
    check(unmounted.sitPoint == expected, "sit point before mounting the panel")
    let sample = EnergySnapshot(role: "test", server: "test", current: 99, max: 240, restore: nil, fetchedAt: PetRuntime.now())
    check(ReminderPresentation.energyText(confirmedFull: false, current: sample, fallback: "?") == "目前電量 99/240" &&
          ReminderPresentation.energyText(confirmedFull: true, current: nil, fallback: "?") == "絕區零電量已回滿" &&
          ReminderPresentation.energyText(confirmedFull: false, current: nil, fallback: "?") == "?", "energy reminder text")
}
checkTapAndFeedback()

func checkPointerDwell() {
    var dwell = PointerDwell()
    for i in 0...12 {
        let t = Double(i)/120
        dwell.sample(at:t, inside:true)
        if i % 4 == 0 { dwell.sample(at:t, inside:true) }
    }
    check(abs(dwell.duration - 0.1) < 1e-8, "120 Hz drag and simultaneous timer")
    dwell.sample(at:1, inside:false)
    dwell.sample(at:2, inside:true)
    dwell.sample(at:300, inside:true)
    check(dwell.duration == 0.1, "wake cannot fill dwell")
}
checkPointerDwell()

func checkClickWindow() {
    let interval = NSEvent.doubleClickInterval
    let click = ClickCandidate(zone:.coat, pressed:1, matchingSecond:false)
    check(click.count(reported:0,released:1.01,interval:interval) == nil, "zero count")
    check(click.count(reported:1,released:1.01+interval,interval:interval) == nil, "long press")
    resetPose()
    let body = point(0.5,0.55)
    let head = point(0.5,0.87)
    p.grab(body,clicks:1)
    p.release(clicks:0,at:body)
    settleDoubleClick()
    check(p.state == .idle, "zero count cannot start action")
    p.grab(body,clicks:1)
    p.release(clicks:1,at:body)
    mockCursor = body
    var longest = 0, run = 0, last = -1
    for _ in 0..<Int(interval * 30) {
        tick()
        let shown = p.view.sample!
        check(shown.clip.spec.id == "idle" && p.view.prevImage == nil, "pending idle fast path")
        run = shown.index == last ? run+1 : 1
        last = shown.index
        longest = max(longest,run)
    }
    check(longest <= 6, "no frozen anticipation")
    p.grab(head,clicks:2)
    check(p.activeClipID == "idle" && p.queuedAction == nil, "body single acknowledges without a full greeting")
    p.release(clicks:2,at:head)
    settleDoubleClick()
    check(p.activeClipID == "nuzzle" && p.queuedAction == nil, "cross-zone second single triggers only its authored clip")
    check(PetTouch.head.tapAction(seated: false, hasClip: { _ in false }) == nil, "missing zone clip does not substitute greeting")
    check(PetTouch.coat.tapAction(seated: false, hasClip: { _ in true }) == nil, "ordinary body tap is acknowledgement")
    check(PetTouch.leftShoe.tapAction(seated: true, hasClip: { $0 == "swing" }) == "swing", "seated capability is independent")
    resetPose()
    p.grab(head,clicks:1)
    p.release(clicks:1,at:head)
    p.grab(head,clicks:2)
    settleDoubleClick()
    check(p.activeClipID == "nuzzle" && p.tapState.zone == nil, "second press cancels speech and retains immediate reaction")
    p.release(clicks:0,at:head)
    settleDoubleClick()
    check(p.activeClipID == "nuzzle" && p.queuedAction == nil, "invalid second release cannot trigger stretch")
    resetPose()
    let actualFace = point(0.50,0.84)
    p.grab(actualFace,clicks:1)
    p.release(clicks:1,at:actualFace)
    check(p.tapState.dialogue == "face" && p.activeClipID == "nuzzle", "face dialogue and head response")
    check(!p.nearTapAnchor(CGPoint(x:actualFace.x+16,y:actualFace.y)), "anchor is local")
    let shoe = point(0.46,0.08)
    p.grab(shoe,clicks:2)
    p.release(clicks:2,at:shoe)
    check(p.activeClipID == "nuzzle" && p.tapState.zone == .leftShoe && p.queuedAction == nil, "different target gives feedback only while busy")
    p.cancelAllInteraction()
    resetPose()
    let face = point(0.50,0.899)
    p.grab(face,clicks:1)
    p.release(clicks:1,at:face)
    check(p.activeClipID == "nuzzle" && p.frameIndex == 2 && (p.view.emote?.age ?? 0) > 0, "visible first draw and nuzzle starts at frame 2")
    let brim = CGPoint(x:face.x,y:face.y+2)
    p.grab(brim,clicks:2)
    p.release(clicks:2,at:brim)
    check(p.activeClipID == "stretch" && p.queuedAction == nil && p.tapState.zone == nil, "second click crossing brim interrupts only the first response")
    p.grab(brim,clicks:1)
    p.release(clicks:1,at:brim)
    check(p.tapState.zone == nil && p.tapRepeat.count == 0 && p.activeClipID == "stretch", "third click is suppressed")
    resetPose()
    print("PASS click boundaries, cross-zone singles, longest unchanged ticks at 30 Hz", longest)
}
checkClickWindow()

func checkAutonomousInterrupts() {
    resetPose()
    withVirtualClock { clock in
        for id in ["nuzzle", "tuck", "greeting", "look", "stretch", "drowsy"] {
            let spec = p.pack.clip(id).spec
            var worst = 0.0
            for i in 0..<spec.frames {
                p.enterState(.action,clip:id,now:clock.now,firstFrame:i,autonomous:true)
                p.view.endBlend()
                p.triggerAction(id)
                check(p.frameIndex == i && p.queuedAction == nil, "same action never rewinds")
                let start = clock.now
                p.previousTime = clock.now
                p.triggerAction("boot")
                while p.activeClipID != "boot" && clock.now-start < 1 {
                    clock.advance(0.125)
                    p.tick()
                }
                check(p.activeClipID == "boot" && p.queuedAction == nil, "player takes priority")
                worst = max(worst,clock.now-start)
            }
            check(worst <= 0.5, "reserve half a second for click confirmation")
            print("PASS interruption",id,spec.frames,"frames, max post-confirmation simulated seconds at 8 Hz",worst)
        }
    }
    resetPose()
}
checkAutonomousInterrupts()

func checkGestureArbitration() {
    var g = CompanionInteraction()
    func sweep(_ start: Double, pressed: Bool, low: Bool) -> Int {
        var wins = 0
        for (i,x) in [0.46,0.5,0.54,0.5,0.46].enumerated() {
            if g.sample(x:x,y:0.88,seated:false,now:start+Double(i)*0.06,
                        pressed:pressed,lowPower:low,speed:30) != nil { wins += 1 }
        }
        return wins
    }
    g.finish(at:0)
    g.interrupt() // a stray exit resets travel only
    check(sweep(0,pressed:false,low:false)==0, "suppressed hover")
    check(sweep(0.31,pressed:false,low:true)==0, "low power hover")
    g.begin()
    check(sweep(1,pressed:true,low:true)==1 && sweep(4,pressed:true,low:true)==0, "one response while held")
    g.finish(at:5)
    check(sweep(5.31,pressed:false,low:false)==1, "hover resumes")
    var bodyWins = 0
    for i in 0...12 {
        if case .body = g.sample(x:0.42+Double(i)*0.02,y:0.61,seated:false,now:8+Double(i)*0.08,
                                 pressed:false,lowPower:false,speed:30) { bodyWins += 1 }
    }
    check(bodyWins == 1, "body sweep after dwell")
    let originalPower = p.lowPowerMode
    let originalInteraction = p.interaction
    defer {
        p.lowPowerMode = originalPower
        p.interaction = originalInteraction
    }
    p.interaction = CompanionInteraction()
    withVirtualClock { clock in
        for width in PetSizes.presets {
            resetPose(width)
            p.resetBond()
            p.lowPowerMode = true
            clock.advance(16)
            let start = point(0.46,0.88)
            p.grab(start, clicks:1)
            for x in [0.50,0.54,0.50,0.46,0.54,0.46] {
                clock.advance(0.06)
                p.drag(point(x,0.88))
            }
            check(!p.dragged && p.social.contacts==1 && p.activeClipID=="look", "active low-power head pat \(width) \(p.activeClipID) contacts \(p.social.contacts) dragged \(p.dragged)")
            p.release(clicks:1,at:start)
            settleDoubleClick()
            check(p.queuedAction == nil && p.social.contacts==1, "no tap after pat")
            p.lowPowerMode = false
            resetPose(width)
            let h = point(0.5,0.87)
            let edge = CompanionInteraction.headLimit(width:CGFloat(width))
            p.grab(h)
            p.drag(CGPoint(x:h.x+edge-0.1,y:h.y))
            check(!p.dragged, "head tolerance")
            let end = CGPoint(x:h.x+edge+0.1,y:h.y)
            p.drag(end)
            check(p.dragged, "unidirectional head drag")
            p.release(clicks:1,at:end)
        }
    }
    resetPose()
    releaseAt(300)
    let anchor = point(0.5,0.55)
    p.grab(anchor)
    p.drag(CGPoint(x:anchor.x+30,y:anchor.y))
    check(p.dragged && p.drop == nil && !p.inDescent, "drag clears interrupted landing")
    p.applicationDidResignActive(Notification(name:NSApplication.didResignActiveNotification))
    check(p.held == nil && !p.dragged && p.queuedAction == nil, "cancel on focus loss")
    tick(80)
    check(p.state == .idle, "cancelled drag returns to floor")
    resetPose()
    print("PASS arbitration, power, suppression, body, four head limits, interrupted fall and focus loss")
}
checkGestureArbitration()

func checkDialogueFontsAndPackSanitization() throws {
    let speechFont = PetHintView.font(dialogue: true)
    check(speechFont.fontName == "NaikaiFont-Regular", "bundled dialogue font")
    check(PetHintView.font(dialogue: false) == NSFont.systemFont(ofSize: 12, weight: .medium), "system hint font")
    let fontSample = "嗯？我的帽子歪了嗎？ 123" as NSString
    let measured = fontSample.size(withAttributes: [.font: speechFont])
    check(PetHintView.width(for: fontSample as String, dialogue: true, showsGlyph: false) == ceil(measured.width) + 24 &&
          measured.height <= 30, "dialogue font metrics")
    check(PetHintView.width(for: fontSample as String, dialogue: false) == ceil((fontSample as NSString).size(withAttributes: [.font: PetHintView.font(dialogue: false)]).width) + 40,
          "hint keeps glyph padding")
    let file = PetRuntime.resources!.appendingPathComponent("dialogue.inc")
    let dialogue = Dialogue(source: try String(contentsOf: file, encoding: .utf8))
    // Load only the dialogue resources. No draft pack, geometry or settings are installed.
    let repo = file.deletingLastPathComponent().deletingLastPathComponent()
    let fio = PetPack.loadPackDialogue(repo.appendingPathComponent("packs/phoenix-fantasy/dialogue.json"))
    let draft = PetPack.loadPackDialogue(repo.appendingPathComponent(
        "tools/character-export/drafts/remielle-shadow-pool/dialogue.json"))
    check(!fio.0.isEmpty && !fio.1.enabled && draft.1.oncePerPhase &&
          draft.0.filter(\.special).count == 10, "dialogue profiles are isolated")
    let fixture = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
    defer { try? FileManager.default.removeItem(at: fixture) }
    let invalid: [String: Any] = [
        "_delivery": ["version": 1, "specialPercent": 10],
        "lines": [["event": "head", "text": "valid"],
                  ["event": "head", "text": "bad|field", "special": true],
                  ["event": "bad|event", "text": "invalid"],
                  ["event": "bad\tkey", "text": "invalid"],
                  ["event": "head", "text": "bad\u{2028}split", "special": true],
                  ["event": "head", "text": "bad\u{0085}split"]]
    ]
    try JSONSerialization.data(withJSONObject: invalid).write(to: fixture)
    let loaded = PetPack.loadPackDialogue(fixture)
    check(loaded.0 == [DialogueLine(event: "head", period: nil, text: "valid")], "pack dialogue delimiter and newline round-trip")
    var probe = dialogue
    let screen = CGRect(x:-1280, y:-360, width:1280, height:720)
    for (rows,policy) in [([DialogueLine](),SpeechPolicy()), fio, draft, fio, ([DialogueLine](),SpeechPolicy())] {
        probe.usePackDefault(rows, builtin:rows.isEmpty, events:[], policy:policy)
        check(probe.oncePerPhase == policy.enabled, "no policy leak on switch")
        check((probe.candidate("head",hour:12,now:10,voiceRoll:99) == nil) == policy.enabled,
              "per-pack voice rate")
        for row in probe.template.split(whereSeparator: { $0.isNewline }) where !row.hasPrefix("#") {
            let fields = row.split(separator:"|")
            check(fields.count == 3, "dialogue row")
            let event = String(fields[0])
            let notice = ["water","rest","full","zzzBattery"].contains(event)
            let text = ["full","zzzBattery"].contains(event) ? "絕區零電量已回滿（240/240）" : String(fields[2])
            let width = PetHintView.width(for:text, dialogue:!notice, showsGlyph:false)
            let height = (text as NSString).size(withAttributes:[.font:PetHintView.font(dialogue:!notice)]).height
            check(height <= 30, "single line height")
            for size: CGFloat in [108,144,216] {
                let pet = CGRect(x:screen.midX-size/2, y:screen.minY, width:size, height:size*1.2)
                check(BubbleLayout.origin(pet:pet, size:CGSize(width:width,height:30),
                                      area:screen, toolbar:nil) != nil, "room for dialogue")
            }
        }
        probe.shown("previous",now:10)
    }
}

func checkDialogueCooldownAndHitZones() throws {
    let file = PetRuntime.resources!.appendingPathComponent("dialogue.inc")
    var dialogue = Dialogue(source: try String(contentsOf: file, encoding: .utf8))
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data(dialogue.template.utf8).write(to: url, options: .withoutOverwriting)
    defer { try? FileManager.default.removeItem(at: url) }
    check(dialogue.load(url) && dialogue.usingCustom, "custom template")
    let sample = "\u{feff}#head|*|停用\r\nhead|day|午安\r\ngeneral|*|在呢\r\n"
    try Data(sample.utf8).write(to: url)
    check(dialogue.load(url) && dialogue.candidate("head", hour: 12, now: 0) == "午安", "custom event")
    check(dialogue.candidate("head", hour: 23, now: 0) == "在呢", "custom fallback")
    dialogue.restore()
    check(!dialogue.usingCustom && dialogue.load(url), "restore preserves file")
    for bad in ["", "#disabled", "head|*|好\nbad|*|錯", "head|no|a", "head|*|" + String(repeating:"字",count:33)] {
        try Data(bad.utf8).write(to: url)
        check(!dialogue.load(url) && dialogue.usingCustom, "invalid reload preserves custom file")
    }
    check(dialogue.candidate("head", hour: 12, now: 0) == "午安", "last valid custom text retained")
    dialogue.restore()
    var recent: [String] = []
    for i in 0..<12 {
        let now = Double(i * 6)
        guard let text = dialogue.candidate("head", hour: 12, now: now) else { fatalError("head replies") }
        check(!recent.suffix(3).contains(text), "exclude recent lines")
        dialogue.shown(text, now: now)
        recent.append(text)
        check(dialogue.candidate("lift", hour: 12, now: now + 5.99) == nil, "cross-event cooldown")
        check(dialogue.candidate("lift", hour: 12, now: now + 6.00) != nil, "cooldown ends at 6.00")
    }
    check(dialogue.candidate("general", hour: 23, now: 72) == "這麼晚了，別太勉強自己。", "night line")
    check(dialogue.candidate("beret", hour: 12, now: 72) != nil, "beret lines")
    check(dialogue.candidate("repeat", hour: 12, now: 72) != nil, "repeat lines")
    check(dialogue.candidate("struggle", hour: 12, now: 72) != nil, "struggle lines")
    check(dialogue.candidate("hold", hour: 12, now: 72) != nil, "hold lines")
    check(dialogue.candidate("return", hour: 8, now: 72) != nil, "morning return lines")
    check(dialogue.candidate("return", hour: 23, now: 72) != nil, "night return lines")
    check(dialogue.candidate("rest", hour: 12, now: 72) != nil, "serious rest lines")
    dialogue.restore()
    let legacy = "head|*|午安\ngeneral|*|在呢\n"
    try Data(legacy.utf8).write(to: url)
    check(dialogue.load(url) && dialogue.candidate("return", hour: 12, now: 80) == "在呢", "legacy custom falls back")
    dialogue.restore()
    var grab = GrabSpeech()
    grab.begin(0)
    grab.noteLift(true)
    check(grab.holdEvent(1) == nil && grab.shortGrab(1), "lift spoken skips second line")
    check(grab.holdEvent(6) == "hold", "long grab is resigned")
    check(grab.releaseEvent(perched: true) == "perch", "perch beats drop")
    check(grab.releaseEvent(perched: false) == "drop", "short release drops")
    check(PetTouch.zone(x:0.5,y:0.85,seated:false,pack:p.pack).1 == "face", "eyes use face dialogue")
    check(PetTouch.zone(x:0.37,y:0.67,seated:true,pack:p.pack).1 == "face", "seated cheek")
    check(PetTouch.zone(x:0.42,y:0.85,seated:false,pack:p.pack,size:CGSize(width:108,height:117)).1 == "face", "small face padding")
    check(PetTouch.zone(x:0.5,y:0.91,seated:false,pack:p.pack,size:CGSize(width:108,height:117)).1 == "beret", "padding stops at hat")
    check(p.pack.hitZones.hasBeret, "built-in beret")
    check(PetTouch.zone(x:0.5,y:0.91,seated:false,zones:p.pack.hitZones) == .beret, "stand beret hit")
    check(PetTouch.zone(x:0.5,y:0.90,seated:false,zones:p.pack.hitZones) == .beret, "stand brim")
    check(PetTouch.zone(x:0.5,y:0.899,seated:false,zones:p.pack.hitZones) == .head, "stand brim to head")
    check(PetTouch.zone(x:0.5,y:0.74,seated:true,zones:p.pack.hitZones) == .beret, "seat beret hit")
    check(PetTouch.zone(x:0.5,y:0.73,seated:true,zones:p.pack.hitZones) == .beret, "seat brim")
    check(PetTouch.zone(x:0.5,y:0.729,seated:true,zones:p.pack.hitZones) == .head, "seat brim to head")
    check(PetTouch.zone(x:0.5,y:0.90,seated:false,zones:HitZones()) == .head, "missing beret keeps head")
    check(PetTouch.beret.reply == "nuzzle" && PetTouch.head.reply == "nuzzle", "hat tap still nuzzles")
    check(PetTouch.zone(x:0.50,y:0.92,seated:false,zones:p.pack.hitZones) == .beret, "canonical hat click is beret")
    check(PetTouch.zone(x:0.50,y:0.88,seated:false,zones:p.pack.hitZones).isHeadPat, "canonical pat point stays in head band")
    check(PetTouch.zone(x:0.35,y:0.68,seated:true,zones:p.pack.hitZones).isHeadPat, "seated pat point stays in head band")
    check(!PetTouch.coat.isHeadPat && !PetTouch.shoulder.isHeadPat, "body zones are not head pats")
    for width: CGFloat in [108,144,180,216] {
        for x in [area.minX,area.maxX-width] {
            let pet = CGRect(x:x,y:area.maxY-234,width:width,height:234)
            let size = CGSize(width:210,height:30)
            let origin = BubbleLayout.origin(pet:pet,size:size,area:area,toolbar:nil)!
            let box = CGRect(origin:origin,size:size)
            check(area.contains(box) && !box.intersects(pet), "screen edge, clear of stretch")
            check(BubbleLayout.origin(pet:pet,size:size,area:area,toolbar:box) == nil, "no space")
        }
    }
}

func withSpeechPanel(_ body: (VirtualClock) -> Void) {
    let oldAlpha = p.panel.alphaValue
    let oldDialogue = p.dialogue
    defer {
        p.hideHoverChrome()
        p.panel.orderOut(nil)
        p.panel.alphaValue = oldAlpha
        p.dialogue = oldDialogue
    }
    p.panel.alphaValue = 0
    p.hideHoverChrome()
    // Reinstall the current policy to clear only this test's cooldown and recent lines.
    p.applyPackDialogue()
    withVirtualClock(body)
}

func checkLiveSpeechBubbles() {
    withSpeechPanel { clock in
        resetPose()
        p.setupDiscoverabilityChrome()
        p.panel.orderFrontRegardless()
        p.tap(1, zone:.head)
        check(p.hintPanel?.isVisible == false, "tap waits for double click")
        p.confirmTap()
        check(p.hintPanel?.isVisible == true && p.hintPanel?.ignoresMouseEvents == true, "speech is passive")
        check(p.hintView?.usesDialogueFont == true, "tap uses Naikai")
        check(p.hintView?.showsGlyph == false && p.hintView?.batteryFraction == nil, "dialogue bubble is text only")
        check(p.view.emote == nil, "dialogue tap hides decorative glyph")
        p.tap(2, zone:.head)
        check(p.tapRepeat.count == 0, "double click clears repeat")
        p.tapRepeat.reset()
        check(!p.tapRepeat.note("beret", now: clock.now) && !p.tapRepeat.note("beret", now: clock.now + 0.4), "repeat starts after two")
        clock.advance(6)
        p.dialogue.restore()
        p.tapRepeat.reset()
        _ = p.tapRepeat.note("beret", now: clock.now)
        clock.advance(0.3)
        _ = p.tapRepeat.note("beret", now: clock.now)
        clock.advance(0.3)
        p.tapState.zone = .beret
        p.confirmTap()
        check(p.tapRepeat.count == 3, "third beret tap")
        let tease = p.hintView?.text ?? ""
        check(p.dialogue.lines(for: "repeat").contains(tease), "third tap speaks repeat")
        check(!p.hintPanel!.frame.intersects(p.panel.frame), "head stays visible")
        let first = p.hintView!.text
        p.speak("lift")
        check(p.hintView?.text == first, "no rapid second bubble")
        p.speak("water", notice:"記得補充水分")
        check(p.hintView?.text == "記得補充水分", "reminder survives cooldown")
        check(p.hintView?.usesDialogueFont == false, "reminder resets font")
        clock.advance(6)
        p.speak("full", notice:"電量已回滿", full:true)
        check(p.hintView!.text == "電量已回滿" && p.hintView!.batteryFraction == nil && p.hintView?.showsGlyph == false, "single full notice stays text only")
        check(p.hintView?.usesDialogueFont == false, "combined notice keeps system font")
        p.hideHoverChrome()
        check(!p.hintPanel!.isVisible, "no orphan bubble")
        print("PASS speech, recent lines, clock, size, edges, touch and reminder priority")
    }
}

func checkTimeAndReturn() {
    withSpeechPanel { clock in
        func stamp(_ year:Int,_ month:Int,_ day:Int,_ hour:Int,_ minute:Int) -> Date {
            var parts = DateComponents()
            parts.year = year; parts.month = month; parts.day = day
            parts.hour = hour; parts.minute = minute
            return PetRuntime.calendar().date(from: parts)!
        }
        let evening = Date(timeIntervalSince1970: 1_700_000_000)
        let oldNow = PetRuntime.now
        defer {
            PetRuntime.now = oldNow
            PetRuntime.defaults.removeObject(forKey: "pet.lastMorningGreetDay")
            p.cancelReminder()
            p.hideHoverChrome()
        }
        func ready() {
            // resetPose ticks. Keep those ticks off the morning window so they
            // cannot consume the once-a-day greeting before the assertion.
            PetRuntime.now = { evening }
            p.cancelReminder()
            PetRuntime.defaults.removeObject(forKey: "pet.lastMorningGreetDay")
            resetPose()
            p.setupDiscoverabilityChrome()
            p.panel.orderFrontRegardless()
            p.hideHoverChrome()
            clock.advance(6)
            p.dialogue.restore()
            check(p.panel.isVisible && p.hintPanel != nil && p.hintView != nil, "speech chrome ready")
            check(p.dialogue.candidate("morning", hour: 8, now: clock.now) != nil, "morning candidate ready")
        }

        ready()
        PetRuntime.now = { stamp(2026, 12, 25, 8, 0) }
        check(p.status.interactive && p.refuge == nil && p.reminderBanner == nil, "morning greet starts interactive")
        check(p.localClock().hour == 8 && p.localDayKey() == "2026-12-25", "fake morning clock")
        check(p.maybeMorningGreet(now: clock.now), "first morning meeting greets")
        check(PetRuntime.defaults.string(forKey: "pet.lastMorningGreetDay") == "2026-12-25", "morning day persisted")
        let first = p.hintView?.text ?? ""
        check(p.dialogue.lines(for: "morning").contains(first), "morning line")
        check(!p.maybeMorningGreet(now: clock.now + 1), "same session does not replay morning")
        PetRuntime.now = { stamp(2026, 12, 25, 9, 30) }
        check(!p.maybeMorningGreet(now: clock.now + 2), "same day relaunch stays quiet")
        PetRuntime.now = { stamp(2026, 12, 26, 6, 0) }
        clock.advance(6)
        check(p.maybeMorningGreet(now: clock.now), "next morning greets again")
        check(PetRuntime.defaults.string(forKey: "pet.lastMorningGreetDay") == "2026-12-26", "next morning day persisted")

        ready()
        PetRuntime.now = { stamp(2026, 12, 25, 15, 0) }
        mockCursor = CGPoint(x: -9000, y: -9000)
        _ = p.handleWelcome(at: mockCursor, now: clock.now)
        clock.advance(901)
        _ = p.handleWelcome(at: mockCursor, now: clock.now)
        mockCursor = CGPoint(x: p.panel.frame.midX, y: p.panel.frame.midY)
        clock.advance(0.05)
        check(p.handleWelcome(at: mockCursor, now: clock.now), "return after leaving")
        check(["look","greeting","nuzzle"].contains(p.activeClipID), "return clip")
        let back = p.hintView?.text ?? ""
        check(p.dialogue.lines(for: "return").contains(back), "return line")
        check(p.dialogue.candidate("return", hour: 15, now: clock.now + 5.99) == nil, "return cooldown 6s")
        check(p.dialogue.candidate("return", hour: 15, now: clock.now + 6.00) != nil, "return cooldown ends at 6.00")

        ready()
        PetRuntime.now = { stamp(2026, 12, 25, 8, 10) }
        p.reminders = [LocalReminder(kind: .rest, fireAt: PetRuntime.now().addingTimeInterval(-1))]
        clock.advance(1)
        p.checkReminders(now: clock.now, at: PetRuntime.now())
        check(!p.maybeMorningGreet(now: clock.now), "morning waits for reminder")
        check(PetRuntime.defaults.string(forKey: "pet.lastMorningGreetDay") == nil, "blocked morning does not persist")
        let lines = p.dialogue.lines(for: "rest")
        check(lines.contains(p.hintView?.text ?? "") && p.reminderBanner?.text == LocalReminder.Kind.rest.banner,
              "one event-specific bubble, separate reminder status")
        let originalZone = NSTimeZone.default
        let savedStage = p.social.stage
        defer { NSTimeZone.default = originalZone; p.social.stage = savedStage }
        p.enterState(.idle, clip:"idle", now:clock.now)
        p.social.stage = 2
        for offset in [8, -8, 0] {
            NSTimeZone.default = TimeZone(secondsFromGMT:offset*3600)!
            for hour in [0, 8, 12, 23] {
                PetRuntime.now = { stamp(2026, 12, 25, hour, 0) }
                check(p.activityName == "休息中", "rest label independent of time and zone")
            }
        }
        print("PASS morning once, return greeting, reminder priority and time-neutral rest")
    }
}

try checkDialogueFontsAndPackSanitization()
try checkDialogueCooldownAndHitZones()
checkLiveSpeechBubbles()
checkTimeAndReturn()
