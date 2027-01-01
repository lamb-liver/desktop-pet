struct ClipTraits: OptionSet {
    let rawValue: UInt8
    init(rawValue: UInt8) { self.rawValue = rawValue }
    static let walk = ClipTraits(rawValue: 1)
    static let right = ClipTraits(rawValue: 2)
    static let seated = ClipTraits(rawValue: 4)
    static let isolated = ClipTraits(rawValue: 8)
    static let transition = ClipTraits(rawValue: 16)

    init(_ id: String) {
        switch id {
        case "walk": self = .walk
        case "rightwalk": self = [.walk, .right]
        case "start", "stop": self = [.walk, .transition]
        case "rightstart", "rightstop": self = [.walk, .right, .transition]
        case "sit": self = [.seated, .transition]
        case "rise": self = [.seated, .isolated, .transition]
        case "perch", "swing", "seatpat", "seattilt", "settle", "flight": self = .seated
        case "stretch", "tuck": self = .isolated
        default: self = []
        }
    }
}

extension Polish {
    static func walkClip(_ clip: String) -> Bool { ClipTraits(clip).contains(.walk) }

    static func opposingWalkFacing(prevFlip: Bool, nextFlip: Bool, prevClip: String, nextClip: String) -> Bool {
        guard walkClip(prevClip), walkClip(nextClip) else { return false }
        // Dedicated right-facing frames and mirrored base frames both encode direction.
        return (ClipTraits(prevClip).contains(.right) != prevFlip) != (ClipTraits(nextClip).contains(.right) != nextFlip)
    }

    static func allowCrossfade(prevFlip: Bool, nextFlip: Bool, prevClip: String, nextClip: String,
                               instantImpact: Bool, reduceMotion _: Bool) -> Bool {
        // Reduced motion changes the duration, not whether poses are compatible.
        if instantImpact { return false }
        if opposingWalkFacing(prevFlip: prevFlip, nextFlip: nextFlip, prevClip: prevClip, nextClip: nextClip) { return false }
        return true
    }

    static func seatedClip(_ clip: String) -> Bool { ClipTraits(clip).contains(.seated) }

    static func largePoseChange(prevClip: String, nextClip: String) -> Bool {
        guard prevClip != nextClip else { return false }
        let a = ClipTraits(prevClip), b = ClipTraits(nextClip)
        return !a.union(b).isDisjoint(with: [.walk, .isolated]) || a.contains(.seated) != b.contains(.seated)
    }

    static func dissimilarPose(_ maskDiff: Double) -> Bool {
        maskDiff > 0.008
    }
}
