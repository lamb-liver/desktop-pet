import AppKit
import Foundation
import CoreGraphics

// Hint display and behavior travel together so callers cannot leave a stale
// hover-energy flag when they replace a battery pill with dialogue.
struct HintOptions {
    var accent: NSColor = PetIcons.lime
    var batteryFraction: CGFloat? = nil
    var speech = false
    var dialogueFont = false
    var showsGlyph = true
    var allowResting = false
    var isHoverEnergy = false
}

// Hover bar, hint bubble, speech, and status icon.
extension Companion3D {
    private func speechOrigin(_ size: CGSize) -> CGPoint? {
        guard let panel, let area = screen?.visibleFrame else { return nil }
        return BubbleLayout.origin(pet: panel.frame, size: size, area: area,
                               toolbar: hoverPanel?.isVisible == true ? hoverPanel?.frame : nil)
    }

    @discardableResult
    func speak(_ event: String, notice: String? = nil, full: Bool = false) -> Bool {
        guard status.interactive, panel?.isVisible == true, hintPanel != nil, hintView != nil,
              refuge == nil, !screensAsleep else { return false }
        let now = PetRuntime.uptime()
        let hour = localClock().hour
        if !quiet && !passThrough && !menuOpen && (notice != nil || hoverEnergyHint || now >= hintHideAt),
           let line = dialogue.candidate(event, hour: hour, now: now, exact: notice != nil) {
            let text = (event == "water" || event == "rest") ? line : (notice ?? line)
            let size = CGSize(width: PetHintView.width(for: text, dialogue: notice == nil, showsGlyph: false), height: 30)
            if speechOrigin(size) != nil {
                showHint(text, glyph: .info, seconds: notice == nil ? 3.2 : 6,
                         options: .init(accent: .systemPink, speech: true, dialogueFont: notice == nil, showsGlyph: false))
                view.emote = nil
                dialogue.shown(text, now: now)
                return true
            }
        }
        // Functional notices are never subject to dialogue cooldown.
        if let notice {
            showHint(notice, glyph: full ? .battery : .info, seconds: 6, options: .init(batteryFraction: full ? 1 : nil))
        }
        return false
    }

    func speakHeld(now: Double) {
        if let event = grabSpeech.takeHeldEvent(now, oncePerPhase: dialogue.oncePerPhase) { speak(event) }
    }

    func setupDiscoverabilityChrome(configureWindows: Bool = true) {
        let bar = PetHoverBarView(frame: NSRect(origin: .zero, size: PetHoverBarView.barSize))
        bar.onAction = { [weak self] action, anchor in self?.hoverBarActivated(action, anchor: anchor) }
        hoverPanel = PetChromePanel(overlay: bar)
        hoverBar = bar
        syncHoverBarState()

        let hint = PetHintView(frame: NSRect(x: 0, y: 0, width: 240, height: 30))
        hintPanel = PetChromePanel(overlay: hint)
        hintView = hint
        if configureWindows {
            applyPinnedLevels()
            applyCollectionBehavior()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.startupPhase != .terminating else { return }
            self.maybeShowIntroHint()
        }
    }

    @objc func toggleHoverChrome() {
        hoverChromeEnabled.toggle()
        DesktopFlag.hoverChrome.save(hoverChromeEnabled, to: PetRuntime.defaults)
        if !hoverChromeEnabled { setHoverBar(visible: false, animated: false) }
        syncMenu()
    }

    @objc func toggleBatteryPill() {
        batteryPillEnabled.toggle()
        DesktopFlag.batteryPill.save(batteryPillEnabled, to: PetRuntime.defaults)
        syncMenu()
    }

    func fade(_ window: NSWindow?, to alpha: CGFloat, animated: Bool, orderOutAtEnd: Bool) {
        guard let window else { return }
        if alpha > 0 && !window.isVisible { window.alphaValue = 0; window.orderFrontRegardless() }
        if !animated || reduceMotionEnabled {
            window.alphaValue = alpha
            if orderOutAtEnd && alpha == 0 { window.orderOut(nil) }
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = alpha > 0 ? 0.16 : 0.22
            window.animator().alphaValue = alpha
        }, completionHandler: {
            if orderOutAtEnd && window.alphaValue <= 0.01 { window.orderOut(nil) }
        })
    }

    func syncHoverBarState() {
        hoverBar?.state = HoverBarState(passThrough: passThrough, enabled: canOpenPetMenu,
                                        passHotkey: passHotkey, hideHotkey: hideHotkey)
    }

    func setHoverBar(visible: Bool, animated: Bool = true) {
        syncHoverBarState()
        guard let hp = hoverPanel else { return }
        if visible {
            hp.ignoresMouseEvents = false
            positionHoverBar()
            if !hp.isVisible || hp.alphaValue < 0.99 { fade(hp, to: 1, animated: animated, orderOutAtEnd: false) }
        } else {
            hoverBar?.resetHover()
            let wasInteractive = !hp.ignoresMouseEvents
            hp.ignoresMouseEvents = true
            if hp.isVisible && (wasInteractive || !animated) {
                fade(hp, to: 0, animated: animated, orderOutAtEnd: true)
            }
        }
    }

    private func positionHoverBar() {
        guard let hp = hoverPanel, let panel else { return }
        let size = hp.frame.size
        let area = (screen ?? PetRuntime.screens().first)?.visibleFrame ?? panel.frame
        var origin = NSPoint(x: panel.frame.maxX + 8, y: panel.frame.minY + panel.frame.height * 0.18)
        if origin.x + size.width > area.maxX { origin.x = panel.frame.minX - size.width - 8 }
        origin.x = min(max(area.minX + 2, origin.x), area.maxX - size.width - 2)
        origin.y = min(max(area.minY + 2, origin.y), area.maxY - size.height - 2)
        origin = avoidingTitlebar(origin, size:size, in:area)
        if hp.frame.origin != origin { hp.setFrameOrigin(origin) }
    }

    func avoidingTitlebar(_ origin: CGPoint, size: CGSize, in area: CGRect) -> CGPoint {
        guard seat != nil else { return origin }
        let strip = Safety.titlebarStrip(trackedWindow)
        guard strip.intersects(CGRect(origin:origin, size:size)) else { return origin }
        let above = strip.maxY + 2
        let y = above + size.height <= area.maxY - 2 ? above : strip.minY - size.height - 2
        return CGPoint(x:origin.x, y:y)
    }

    @objc func showUsageHelp() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "桌寵 · 操作說明"
        alert.informativeText = """
        • 開啟選單：在她身上按右鍵或 Control 點按、把滑鼠停在下半身再按腳邊的「⋯」，或點螢幕頂端狀態列的角色圖示。
        • 互動：點貝雷帽、頭、衣袖、靴子或身體有不同反應；把游標停在帽子或頭頂輕輕來回，或輕點頭頂，就可以摸頭。坐下時也可以摸頭。雙擊同一部位會伸懶腰。
        • 拖曳：按住她拖到窗沿或架子邊緣，出現青色導引線時放手就會坐下。
        • 滑鼠穿透與收起：預設不佔用系統快捷鍵，可在設定裡指定。穿透中請從狀態列選單恢復。
        • 找不到她或無法點擊時，再開一次 App，選「顯示角色」或「恢復互動」。
        • 她在其他螢幕時，從選單列的「大小與位置」選「移到此螢幕」。
        • 結束：狀態列選單最下方「結束桌寵」，或從右鍵選單結束。
        """
        alert.addButton(withTitle: "知道了")
        alert.addButton(withTitle: "重播操作提示")
        if alert.runModal() == .alertSecondButtonReturn { replayIntroHint() }
    }

    func updateHint(now: Double) {
        if hintHideAt > 0 && now >= hintHideAt {
            hintHideAt = 0
            talking = false
            hoverEnergyHint = false
            fade(hintPanel, to: 0, animated: true, orderOutAtEnd: true)
        } else if hintHideAt > 0, hintPanel?.isVisible == true { positionHint() }
    }

    func updateHoverChrome(cursor: CGPoint, now: Double, input: InputSnapshot? = nil) {
        guard let hp = hoverPanel, let hoverBar, let panel else { return }
        updateHint(now: now)
        let overlay = Safety.resolveOverlay(manualPass: manualPassThrough, timedPass: temporaryUntil != nil, rulePass: ruleQuiet,
                                            hidden: !status.interactive || !panel.isVisible, hoverEnabled: hoverChromeEnabled,
                                            interactive: status.interactive, held: held != nil, menuOpen: menuOpen)
        if let closePanel, closePanel.ignoresMouseEvents != overlay.closeIgnoresMouse {
            closePanel.ignoresMouseEvents = overlay.closeIgnoresMouse
        }
        let outsideDrag = (input?.buttons ?? PetRuntime.buttons()) != 0 && held == nil && !hoverBar.isPressingButton
        let available = overlay.showHoverBar && !dragged && !outsideDrag
        let near = !outsideDrag && cursor.y <= panel.frame.midY && acceptsPointer(at: cursor)
        let onBar = hp.isVisible && !hp.ignoresMouseEvents && hp.alphaValue > 0.05 && hp.frame.insetBy(dx: -6, dy: -6).contains(cursor)
        let trackingBar = available && hoverBar.tracking
        if trackingBar && !hoverBar.isPressingButton { positionHoverBar() }
        let protected = isProtectedTitlebar(cursor)
        let toward = trackingBar && !protected && Product.isInToolbarCorridor(cursor: cursor, character: panel.frame, bar: hp.frame)
        var sample = Product.HoverSample()
        sample.now = now
        sample.allowed = available
        sample.nearCharacter = near && !protected
        sample.onBar = onBar
        sample.towardBar = toward
        let show = hoverBar.updateHover(sample)
        maybeShowHoverBatteryPill(onBar: onBar, now: now, date: input?.date)
        if show {
            if !hp.isVisible || hp.ignoresMouseEvents { setHoverBar(visible: true) }
            else if !trackingBar { positionHoverBar() }
        } else if hp.isVisible && !hp.ignoresMouseEvents {
            setHoverBar(visible: false)
        }
        maybeShowIntroHint()
    }

    private func maybeShowHoverBatteryPill(onBar: Bool, now: Double, date: Date?) {
        guard onBar else {
            lastBatteryPillAt = 0
            return
        }
        guard now >= hintHideAt, batteryPillEnabled, energy.linked, !passThrough,
              now - lastBatteryPillAt > 8,
              hintPanel?.isVisible != true || hintView?.batteryFraction == nil,
              let snapshot = energy.snapshot else { return }
        lastBatteryPillAt = now
        let date = date ?? PetRuntime.now()
        let live = snapshot.live(at: date)
        showHint(energy.statusLine(at: date, compact: true), glyph: .battery, seconds: 4,
                 options: .init(batteryFraction: CGFloat(live.current) / CGFloat(max(1, live.max)), isHoverEnergy: true))
    }

    func hideHint() {
        talking = false
        hoverEnergyHint = false
        hintHideAt = 0
        fade(hintPanel, to: 0, animated: false, orderOutAtEnd: true)
    }

    func hideHoverChrome() {
        setHoverBar(visible: false, animated: false)
        hideHint()
    }

    func hoverBarActivated(_ action: HoverAction, anchor: NSView) {
        guard canOpenPetMenu, hoverBar?.canActivate == true else { return }
        switch action {
        case .menu:
            openPetMenu(anchor: anchor)
        case .passThrough:
            hotkeyTogglePassThrough()
        case .hide:
            toggleHideShow()
        }
    }

    private func positionHint() {
        guard let tp = hintPanel, let panel else { return }
        let size = tp.frame.size
        if talking {
            if let origin = speechOrigin(size), refuge == nil, status.interactive {
                if tp.frame.origin != origin { tp.setFrameOrigin(origin) }
            } else {
                tp.orderOut(nil)
                hintHideAt = 0
                talking = false
            }
            return
        }
        let area = (screen ?? PetRuntime.screens().first)?.visibleFrame ?? panel.frame
        var y = panel.frame.maxY - size.height * 0.1
        if hoverPanel?.isVisible == true { y = panel.frame.maxY + PetHoverBarView.barSize.height * 0.9 }
        if y + size.height > area.maxY { y = panel.frame.minY + panel.frame.height * 0.55 }
        let x = min(max(area.minX + 2, panel.frame.midX - size.width / 2), area.maxX - size.width - 2)
        tp.setFrameOrigin(NSPoint(x: x, y: min(y, area.maxY - size.height - 2)))
    }

    func showHint(_ text: String, glyph: PetGlyph, seconds: Double, options: HintOptions = .init()) {
        guard (status.interactive || (options.allowResting && refuge != nil && shielded == false && !screensAsleep)),
              let tp = hintPanel, let hintView, panel?.isVisible == true else { return }
        talking = options.speech
        hoverEnergyHint = options.isHoverEnergy
        let icon: HintIcon = options.showsGlyph ? (options.batteryFraction.map(HintIcon.battery) ?? .glyph(glyph)) : .none
        hintView.content = HintContent(text: text, icon: icon, accent: options.accent, dialogueFont: options.dialogueFont)
        let limit = (screen?.visibleFrame.width ?? 540) - 8
        let width = min(PetHintView.width(for: text, dialogue: options.dialogueFont, showsGlyph: options.showsGlyph), max(80, limit))
        tp.setContentSize(NSSize(width: width, height: 30))
        hintView.frame = NSRect(x: 0, y: 0, width: width, height: 30)
        hintView.needsDisplay = true
        positionHint()
        fade(tp, to: 1, animated: true, orderOutAtEnd: false)
        hintHideAt = PetRuntime.uptime() + seconds
    }

    func announcePassThroughChange() {
        guard hoverPanel != nil else { return }
        if passThrough {
            let pass = Safety.advertisedLabel(passHotkey)
            let how = ruleQuiet ? "目前 App 規則生效中" : (pass.isEmpty ? "從狀態列選單恢復" : "按 \(pass) 或從狀態列選單恢復")
            showHint("穿透中 · " + how, glyph: .passThrough, seconds: 3.0, options: .init(accent: PetIcons.passThroughHint))
        } else {
            showHint("已恢復互動", glyph: .check, seconds: 1.6)
        }
    }

    func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        let indicator: NSColor?
        if status.interactive && passThrough { indicator = PetIcons.passThroughIndicator }
        else if activeReminder != nil { indicator = PetIcons.lime }
        else if energy.confirmedFull { indicator = PetIcons.limeSoft }
        else { indicator = nil }
        let key = (indicator?.description ?? "-") + "|" + (status.interactive ? "1" : "0")
        let summary = Product.statusSummary(currentStatusInput())
        if key != lastStatusIconKey || button.image == nil {
            lastStatusIconKey = key
            // Do not mutate the appearance cache with a controller-specific label.
            let cached = PetIcons.statusIcon(indicator: indicator)
            button.image = (cached.copy() as? NSImage) ?? cached
            button.imagePosition = .imageOnly
        }
        if button.image?.accessibilityDescription != summary {
            button.image?.accessibilityDescription = summary
        }
    }

}
