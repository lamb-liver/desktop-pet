import AppKit

extension NSAlert {
    func runModalOnSettings(_ parent: NSWindow?) -> NSApplication.ModalResponse {
        guard let parent, parent.isVisible, parent.attachedSheet == nil else { return runModal() }
        var response: NSApplication.ModalResponse = .abort
        beginSheetModal(for: parent) { result in
            response = result
            NSApp.stopModal()
        }
        NSApp.runModal(for: window)
        return response
    }
}
extension NSOpenPanel {
    func runModalOnSettings(_ parent: NSWindow?) -> NSApplication.ModalResponse {
        guard let parent, parent.isVisible, parent.attachedSheet == nil else { return runModal() }
        var response: NSApplication.ModalResponse = .abort
        beginSheetModal(for: parent) { result in
            response = result
            NSApp.stopModal()
        }
        NSApp.runModal(for: self)
        return response
    }
}
