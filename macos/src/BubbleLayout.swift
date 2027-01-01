import CoreGraphics

enum BubbleLayout {
    static func origin(pet: CGRect, size: CGSize, area: CGRect, toolbar: CGRect?) -> CGPoint? {
        for x in [pet.maxX + 6, pet.minX - size.width - 6] {
            let y = min(area.maxY - size.height - 2, pet.minY + pet.height * 0.74)
            let box = CGRect(origin: CGPoint(x: x, y: y), size: size)
            if area.contains(box) && toolbar?.intersects(box) != true { return box.origin }
        }
        return nil
    }
}
