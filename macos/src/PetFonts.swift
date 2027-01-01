import AppKit
import CoreText

enum PetFonts {
    static let systemHint = NSFont.systemFont(ofSize: 12, weight: .medium)
    static let dialogueHint: NSFont = {
        guard let url = PetRuntime.resources?.appendingPathComponent("fonts/NaikaiFont-Regular.ttf"),
              let provider = CGDataProvider(url: url as CFURL),
              let font = CGFont(provider) else { return systemHint }
        return CTFontCreateWithGraphicsFont(font, 12, nil, nil)
    }()
    static func hint(dialogue: Bool) -> NSFont { dialogue ? dialogueHint : systemHint }
}
