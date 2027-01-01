import Foundation

struct SpriteXform: Equatable {
    var scaleX = 1.0, scaleY = 1.0
    var tiltDeg = 0.0
    var pivotX = 0.5, pivotY = 0.032
    var grip: CGPoint?
    var aspect = 1.0
}

extension SpriteXform {
    var active: Bool { abs(tiltDeg) > 0.05 || abs(scaleX - 1) > 0.002 || abs(scaleY - 1) > 0.002 }

    func matrix(in size: CGSize) -> CGAffineTransform {
        let p = CGPoint(x: pivotX * size.width, y: pivotY * size.height)
        let a = grip.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) } ?? p
        return CGAffineTransform(translationX: a.x, y: a.y)
            .rotated(by: abs(tiltDeg) > 0.05 ? tiltDeg * .pi / 180 : 0)
            .translatedBy(x: p.x - a.x, y: p.y - a.y)
            .scaledBy(x: max(0.2, scaleX), y: max(0.2, scaleY))
            .translatedBy(x: -p.x, y: -p.y)
    }

    func inverse(normalized point: CGPoint, in size: CGSize) -> CGPoint {
        guard active, size.width > 0, size.height > 0 else { return point }
        let mapped = CGPoint(x: point.x * size.width, y: point.y * size.height)
            .applying(matrix(in: size).inverted())
        return CGPoint(x: mapped.x / size.width, y: mapped.y / size.height)
    }
}

func inverseSprite(nx: Double, ny: Double, xf: SpriteXform) -> (Double, Double) {
    let point = xf.inverse(normalized: CGPoint(x: nx, y: ny), in: CGSize(width: xf.aspect, height: 1))
    return (point.x, point.y)
}
