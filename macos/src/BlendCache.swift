import AppKit

typealias FilteredFrame = (image: NSImage, inset: CGFloat)
struct FrameFilterGeometry: Equatable {
    let size: CGSize
    let backingScale: CGFloat
    let divisor: Int32
    var crop = false
}

/// A crossfade owns at most two short-lived filtered endpoints.
final class BlendCache {
    // During crossfades keep the native filtered endpoints, before scaling
    // and opacity. They use a separate short-lived byte budget.
    private(set) var bytes = 0
    static let limit = 8 * 1024 * 1024
    private var endpoints: [(input: NSImage, geometry: FrameFilterGeometry, output: FilteredFrame, cost: Int)] = []

    func filtered(_ input: NSImage, geometry: FrameFilterGeometry) -> FilteredFrame? {
        guard let index = endpoints.firstIndex(where: { $0.input === input && $0.geometry == geometry }) else { return nil }
        let hit = endpoints.remove(at: index)
        endpoints.append(hit)
        return hit.output
    }

    func remember(_ input: NSImage, geometry: FrameFilterGeometry, filtered: FilteredFrame, cost: Int) {
        guard cost >= 0 && cost <= Self.limit else { return }
        if let duplicate = endpoints.firstIndex(where: { $0.input === input && $0.geometry == geometry }) {
            bytes -= endpoints.remove(at: duplicate).cost
        }
        while !endpoints.isEmpty && (endpoints.count >= 2 || bytes + cost > Self.limit) {
            bytes -= endpoints.removeFirst().cost
        }
        endpoints.append((input, geometry, filtered, cost))
        bytes += cost
    }

    func clear() {
        endpoints.removeAll()
        bytes = 0
    }

}
