import AppKit

extension Companion3D {
    func acknowledgeTap(_ zone: PetTouch) {
        switch zone {
        case .head, .beret, .shoulder: respond("✦", .systemTeal)
        case .leftShoe, .rightShoe: respond("!", .systemOrange)
        case .coat: respond("♪", .systemPink)
        }
    }

    func tap(_ count: Int, zone: PetTouch) {
        let now = PetRuntime.uptime()
        if state == .action && activeClipID == "stretch" && now < stretchGuardUntil { return }
        if count == 2 {
            let interrupt = tapState.interruptOnRelease == activeClipID && state == .action
            cancelTap()
            tapRepeat.reset()
            guard pack.stretchEnabled else { return }
            if interrupt {
                enterState(.action, clip:"stretch", now:now, interruption:.briefBlend)
            } else if state != .action {
                triggerAction("stretch")
            }
            respond("✦",.systemOrange)
            return
        }

        // First draw must be visible even before the next low-power tick.
        acknowledgeTap(zone)
        if var e = view.emote {
            e.age = 0.07
            e.duration = 0.38
            view.emote = e
            view.displayFeedback()
        }
        if seat != nil { standAt = max(standAt,now+6) }
        if canRespond, let reply = zone.tapAction(seated:seat != nil, hasClip:{ pack.hasClip($0) }, allowHeadFallback:pack.hasPoses) {
            if seat != nil && state == .perched && activeClipID != reply {
                enterState(.perched, clip:reply, now:now)
            } else if seat == nil && state == .idle {
                triggerAction(reply, startAt:reply == "nuzzle" ? 2 : 0)
                if state == .action && activeClipID == reply { tapState.actionID = reply }
            }
        }
        tapState.zone = zone
        tapState.dialogue = grabbedDialogue.isEmpty ? zone.name : grabbedDialogue
        tapState.anchor = grabStart
        tapState.seatID = seat?.id
        tapState.deadline = now + NSEvent.doubleClickInterval
        let timer = Timer(timeInterval:NSEvent.doubleClickInterval,repeats:false) { [weak self] _ in
            self?.confirmTap()
        }
        tapState.timer = timer
        RunLoop.main.add(timer,forMode:.common)
    }
}
