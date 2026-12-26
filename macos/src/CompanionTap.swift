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
        if count == 2 {
            tapRepeat.reset()
            if pack.stretchEnabled {
                triggerAction("stretch")
                respond("✦",.systemOrange)
            }
            return
        }
        if !canRespond || quiet || state == .action ||
            zone.tapAction(seated: seat != nil, hasClip: { pack.hasClip($0) }) == nil {
            acknowledgeTap(zone)
        }
        if seat != nil { standAt = max(standAt,PetRuntime.uptime()+6) }
        pendingTap = zone
        pendingDialogue = pack.characterZones.isEmpty || grabbedDialogue.isEmpty ? zone.name : grabbedDialogue
        let timer = Timer(timeInterval:NSEvent.doubleClickInterval,repeats:false) { [weak self] _ in
            self?.confirmTap()
        }
        singleTap = timer
        RunLoop.main.add(timer,forMode:.common)
    }
}
