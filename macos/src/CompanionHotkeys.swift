import AppKit
import Carbon.HIToolbox

private enum HotkeySlot: CaseIterable {
    case passThrough
    case hideShow

    var chordKeyPath: ReferenceWritableKeyPath<Companion3D, HotkeyChord> {
        switch self {
        case .passThrough: return \.passHotkey
        case .hideShow: return \.hideHotkey
        }
    }

    var other: HotkeySlot { self == .passThrough ? .hideShow : .passThrough }

    var preferencePrefix: String {
        self == .passThrough ? "pet.hotkey.pass" : "pet.hotkey.hide"
    }

    var assignmentTitle: String {
        self == .passThrough ? "設定穿透快捷鍵" : "設定收起快捷鍵"
    }

    // Schema 1 stored character values (ASCII D/H), not virtual key codes.
    var legacyCharacter: UInt32 { self == .passThrough ? 68 : 72 }

    func perform(on owner: Companion3D) {
        switch self {
        case .passThrough: owner.toggleLockClickThrough()
        case .hideShow: owner.toggleHideShow()
        }
    }
}

// Carbon's refCon points to a context owned by the registration, not to an
// unretained controller. A queued press must not extend the controller's life.
private final class HotkeyCallbackContext {
    weak var owner: Companion3D?

    init(owner: Companion3D) { self.owner = owner }
}

final class HotkeyRegistration {
    private struct Binding {
        let ref: EventHotKeyRef
        let id: UInt32
    }

    private static let signature: OSType = 0x44525133 // DRQ3
    private var bindings: [HotkeySlot: Binding] = [:]
    private var handlerRef: EventHandlerRef?
    private var callbackContext: HotkeyCallbackContext?
    private var nextHotkeyID: UInt32 = 0

    deinit { unregister() }

    fileprivate func ensureHandler(owner: Companion3D) -> OSStatus {
        precondition(Thread.isMainThread)
        if handlerRef != nil { return noErr }
        let context = HotkeyCallbackContext(owner: owner)
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, event, userData -> OSStatus in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hkID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hkID
            )
            guard status == noErr else { return status }
            guard hkID.signature == HotkeyRegistration.signature else { return OSStatus(eventNotHandledErr) }
            let context = Unmanaged<HotkeyCallbackContext>.fromOpaque(userData).takeUnretainedValue()
            let id = hkID.id
            DispatchQueue.main.async { [weak owner = context.owner] in
                // Ignore any queued event for a binding already removed or replaced.
                guard let owner, let slot = owner.hotkeys.slot(for: id) else { return }
                slot.perform(on: owner)
            }
            return noErr
        }
        var installed: EventHandlerRef?
        let status = InstallEventHandler(GetApplicationEventTarget(), callback, 1, &spec,
                                         Unmanaged.passUnretained(context).toOpaque(), &installed)
        guard status == noErr, let installed else {
            return status == noErr ? OSStatus(eventNotHandledErr) : status
        }
        callbackContext = context
        handlerRef = installed
        return noErr
    }

    fileprivate func register(_ slot: HotkeySlot, code: UInt32, modifiers: UInt32) -> OSStatus {
        precondition(Thread.isMainThread)
        nextHotkeyID &+= 1
        var created: EventHotKeyRef?
        let status = RegisterEventHotKey(code, modifiers,
            EventHotKeyID(signature: Self.signature, id: nextHotkeyID),
            GetApplicationEventTarget(), 0, &created)
        guard status == noErr, let created else {
            return status == noErr ? OSStatus(eventNotHandledErr) : status
        }
        // Acquire new key first: rejection must leave the old key registered.
        if let old = bindings.updateValue(Binding(ref: created, id: nextHotkeyID), forKey: slot) {
            UnregisterEventHotKey(old.ref)
        }
        return noErr
    }

    private func slot(for id: UInt32) -> HotkeySlot? {
        bindings.first(where: { $0.value.id == id })?.key
    }

    fileprivate func unregister() {
        let refs = bindings.values.map(\.ref)
        bindings.removeAll()
        let handler = handlerRef
        handlerRef = nil
        let context = callbackContext
        callbackContext = nil

        // Carbon event handler operations are not thread safe. Retain the weak
        // context until removal even if the last owner reference dies off-main.
        let cleanup = {
            withExtendedLifetime(context) {
                for ref in refs { UnregisterEventHotKey(ref) }
                if let handler { RemoveEventHandler(handler) }
            }
        }
        if Thread.isMainThread {
            cleanup()
        } else {
            DispatchQueue.main.async(execute: cleanup)
        }
    }
}

extension Companion3D {
    private static let supportedHotkeyModifiers = Safety.macControl | Safety.macOption | Safety.macShift | Safety.macCommand

    func loadHotkeys() {
        let defaults = PetRuntime.defaults
        for slot in HotkeySlot.allCases {
            let prefix = slot.preferencePrefix
            if defaults.bool(forKey: prefix + ".assigned") {
                let key = UInt32(exactly: defaults.integer(forKey: prefix + ".key")) ?? 0
                let mods = UInt32(exactly: defaults.integer(forKey: prefix + ".mods")) ?? 0
                self[keyPath: slot.chordKeyPath] = .binding(key: key, modifiers: mods)
            } else {
                self[keyPath: slot.chordKeyPath] = HotkeyChord()
            }
        }
        if defaults.integer(forKey: "pet.hotkeys.schema") < 2 {
            let previous = defaults.object(forKey: "pet.globalHotkeys") as? Bool
            let upgrading = previous == true && !passHotkey.assigned && !hideHotkey.assigned
            if upgrading {
                // Keep the old ⌥⌘D / ⌥⌘H intent; registration will reject system conflicts.
                let mods = Safety.macOption | Safety.macCommand
                for slot in HotkeySlot.allCases {
                    self[keyPath: slot.chordKeyPath] = .binding(key: slot.legacyCharacter, modifiers: mods)
                }
            }
            saveHotkeys()
        }
    }

    func saveHotkeys() {
        let defaults = PetRuntime.defaults
        for slot in HotkeySlot.allCases {
            let prefix = slot.preferencePrefix
            let chord = self[keyPath: slot.chordKeyPath]
            defaults.set(chord.assigned, forKey: prefix + ".assigned")
            defaults.set(Int(chord.key), forKey: prefix + ".key")
            defaults.set(Int(chord.modifiers), forKey: prefix + ".mods")
        }
        defaults.set(globalHotkeysEnabled, forKey: "pet.globalHotkeys")
        defaults.set(2, forKey: "pet.hotkeys.schema")
    }

    @objc func assignPassHotkey() { assignHotkey(.passThrough) }
    @objc func assignHideHotkey() { assignHotkey(.hideShow) }
    @objc func clearHotkeys() {
        for slot in HotkeySlot.allCases {
            self[keyPath: slot.chordKeyPath] = HotkeyChord()
        }
        saveHotkeys()
        unregisterGlobalHotkeys()
        hotkeyNotice = ""
        hoverBar?.refreshToolTips()
        syncMenu()
    }

    private func assignHotkey(_ slot: HotkeySlot) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = slot.assignmentTitle
        alert.informativeText = "請按下新的快捷鍵（需包含修飾鍵）。Esc 取消。不可使用 ⌥⌘D、⌥⌘H 等系統組合。"
        alert.addButton(withTitle: "取消")
        var captured: HotkeyChord?

        // When the alert is a settings sheet, end the sheet itself so the
        // existing modal helper gets its completion and restores the parent.
        func finish(_ response: NSApplication.ModalResponse) {
            if let parent = alert.window.sheetParent {
                parent.endSheet(alert.window, returnCode: response)
            } else {
                NSApp.stopModal(withCode: response)
            }
        }

        guard let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
            guard NSApp.modalWindow === alert.window else { return event }
            if event.keyCode == UInt16(kVK_Escape) {
                finish(.alertFirstButtonReturn)
                return nil
            }
            var mods: UInt32 = 0
            if event.modifierFlags.contains(.control) { mods |= Safety.macControl }
            if event.modifierFlags.contains(.option) { mods |= Safety.macOption }
            if event.modifierFlags.contains(.shift) { mods |= Safety.macShift }
            if event.modifierFlags.contains(.command) { mods |= Safety.macCommand }
            guard mods != 0, let chars = event.charactersIgnoringModifiers?.uppercased(),
                  let scalar = chars.unicodeScalars.first else { return nil }
            let chord = HotkeyChord.binding(key: scalar.value, modifiers: mods)
            // A different layout or a keypad key must never claim another key.
            if chars.unicodeScalars.count == 1 && chord.virtualKey == UInt32(event.keyCode) {
                captured = chord
            } else {
                alert.informativeText = "無法辨識這個按鍵，請換一組快捷鍵。按 Esc 取消。"
                return nil
            }
            finish(.alertSecondButtonReturn)
            return nil
        }) else {
            hotkeyNotice = "無法開啟快捷鍵設定，請重試。"
            showHint(hotkeyNotice, glyph: .warning, seconds: 4)
            syncMenu()
            return
        }
        let response: NSApplication.ModalResponse = {
            defer { NSEvent.removeMonitor(monitor) }
            return alert.runModalOnSettings(settingsWindow?.window)
        }()
        guard response == .alertSecondButtonReturn, let chord = captured else { return }
        if !installHotkey(chord, slot: slot) {
            showHint(hotkeyNotice, glyph: .warning, seconds: 4)
        }
        syncMenu()
    }

    // Retain a forwarding entry point for callers of the existing test API.
    func installHotkey(_ candidate: HotkeyChord, pass: Bool, persist: Bool = true) -> Bool {
        installHotkey(candidate, slot: pass ? .passThrough : .hideShow, persist: persist)
    }

    private func installHotkey(_ candidate: HotkeyChord, slot: HotkeySlot, persist: Bool = true) -> Bool {
        let current = self[keyPath: slot.chordKeyPath]
        let other = self[keyPath: slot.other.chordKeyPath]
        var chord = candidate
        guard chord.assigned, let code = chord.virtualKey,
              chord.modifiers != 0, chord.modifiers & ~Self.supportedHotkeyModifiers == 0 else {
            hotkeyNotice = "快捷鍵無效，請重新指定含修飾鍵的組合。"
            return false
        }
        if chord.systemConflict {
            hotkeyNotice = "\(chord.label) 與系統快捷鍵衝突，請重新指定。"
            return false
        }
        if other.registered && other.virtualKey == code && other.modifiers == chord.modifiers {
            hotkeyNotice = "\(chord.label) 已用於另一個操作，請選用不同的快捷鍵。"
            return false
        }
        hotkeyNotice = ""
        if current.registered && current.virtualKey == code && current.modifiers == chord.modifiers { return true }
        let handlerStatus = hotkeys.ensureHandler(owner: self)
        guard handlerStatus == noErr else {
            hotkeyNotice = "無法安裝快捷鍵處理常式（\(handlerStatus)）。"
            return false
        }
        let status = hotkeys.register(slot, code: code, modifiers: chord.carbonModifiers)
        guard status == noErr else {
            hotkeyNotice = "\(chord.label) 註冊失敗（\(status)），可能已被占用。"
            return false
        }
        chord.registered = true
        chord.conflict = false
        self[keyPath: slot.chordKeyPath] = chord
        if persist { saveHotkeys() }
        hoverBar?.refreshToolTips()
        return true
    }

    func registerGlobalHotkeys() {
        unregisterGlobalHotkeys()
        hotkeyNotice = ""
        guard !testing else { return }
        var notices = [String]()
        for slot in HotkeySlot.allCases {
            let chord = self[keyPath: slot.chordKeyPath]
            guard chord.assigned else { continue }
            if !installHotkey(chord, slot: slot, persist: false) {
                self[keyPath: slot.chordKeyPath].conflict = chord.systemConflict
                notices.append(hotkeyNotice)
            }
        }
        hotkeyNotice = notices.joined(separator: " ")
        if PetRuntime.defaults.bool(forKey: "pet.globalHotkeys") != globalHotkeysEnabled {
            PetRuntime.defaults.set(globalHotkeysEnabled, forKey: "pet.globalHotkeys")
        }
    }

    func unregisterGlobalHotkeys() {
        for slot in HotkeySlot.allCases {
            self[keyPath: slot.chordKeyPath].registered = false
        }
        hotkeys.unregister()
    }

    // Keep these entry points for existing callers; menu, key and toolbar
    // actions now use the same canonical operation for both states.
    func hotkeyTogglePassThrough() { toggleLockClickThrough() }
    func hotkeyToggleHide() { toggleHideShow() }
}
