import AppKit

final class PetChromePanel: NSPanel {
    convenience init(size: NSSize, hasShadow: Bool = true) {
        self.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                  backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        self.hasShadow = hasShadow
    }

    convenience init(overlay: NSView) {
        self.init(size: overlay.frame.size)
        ignoresMouseEvents = true
        contentView = overlay
        alphaValue = 0
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class PetCloseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

