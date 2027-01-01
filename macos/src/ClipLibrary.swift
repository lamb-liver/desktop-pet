import Foundation
import CryptoKit

// Only the selected snapshots count. Base and Extras retain their own read budgets.
struct ClipLibrary {
    let snapshots: [String: ClipSnapshot]
    var hasPoses: Bool { snapshots["wriggle"] != nil || snapshots["nuzzle"] != nil }
    var compressedBytes: Int {
        snapshots.values.reduce(0) { total, clip in
            total + clip.frames.reduce(clip.compressedMask.count) { $0 + $1.count }
        }
    }
    var pixels: Int {
        snapshots.values.reduce(0) { $0 + $1.spec.width * $1.spec.height * $1.spec.frames }
    }

    func digest(_ ids: [String]) -> String? {
        var hash=SHA256()
        for id in ids {
            guard let clip=snapshots[id] else { return nil }
            for frame in clip.frames { hash.update(data:frame) }
            hash.update(data:clip.compressedMask)
        }
        return hash.finalize().map { String(format:"%02x",$0) }.joined()
    }
}
