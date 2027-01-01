import AppKit
import ImageIO
import zlib

struct PackIssue: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

// Preserve compressed input bytes, not decoded frames. A removed or replaced folder
// cannot change this playback session or mix its images with another pack's masks.
struct ClipSnapshot {
    let spec: PackClipSpec
    let frames: [Data]
    let compressedMask: Data
    let cropped: [Int]

    func decode() throws -> LoadedClip {
        let mask = try Self.inflateMask(compressedMask, spec)
        let images = try frames.map { data -> NSImage in
            guard let image = NSImage(data: data) else { throw PackIssue("無法解碼 PNG 影格") }
            return image
        }
        return LoadedClip(spec: spec, images: images, mask: mask)
    }

    static func inflateMask(_ data: Data, _ s: PackClipSpec) throws -> Data {
        let count = s.frames * s.maskWidth * s.maskHeight
        var buffer = Data(count: count + 1)
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
            else { throw PackIssue("無法初始化遮罩解碼器") }
        defer { inflateEnd(&stream) }
        let status = data.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
            buffer.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) in
                stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
                stream.avail_in = uInt(input.count)
                stream.next_out = output.bindMemory(to: UInt8.self).baseAddress
                stream.avail_out = uInt(output.count)
                return inflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END, stream.total_out == count, stream.avail_in == 0
            else { throw PackIssue("遮罩損壞或長度不符") }
        buffer.removeLast()
        return buffer
    }
}

// Report relative pack paths without exposing absolute paths or system errors.
enum PackFile: String {
    case dialogue = "dialogue.json", character = "character.json"
    case manifest = "manifest.json", extras = "內建互動清單", frame = "PNG 影格", mask = "壓縮遮罩"

    var limit: Int {
        switch self {
        case .dialogue: return 65536
        case .character: return 20000
        case .manifest: return 2_000_000
        case .extras: return 200_000
        case .frame: return 8_000_000
        case .mask: return 20_000_000
        }
    }
}

struct PackBudget {
    private var bytesLeft = 192 * 1024 * 1024
    private var pixelsLeft = 300_000_000

    mutating func reserve(bytes: Int, for file: PackFile) throws {
        guard bytes > 0 else { throw PackIssue("\(file.rawValue) 是空檔案") }
        guard bytes <= file.limit else { throw PackIssue("\(file.rawValue) 超過 \(file.limit) 位元組") }
        guard bytes <= bytesLeft else { throw PackIssue("影格包檔案總量超過 192 MiB") }
        bytesLeft -= bytes
    }

    mutating func reserve(pixels: Int, maskPixels: Int) throws {
        guard pixels <= 48_000_000 else { throw PackIssue("單段影像超過 4,800 萬像素") }
        guard maskPixels <= 16_000_000 else { throw PackIssue("單段遮罩超過 1,600 萬像素") }
        guard pixels <= pixelsLeft else { throw PackIssue("影格包影像總量超過 3 億像素") }
        pixelsLeft -= pixels
    }
}

final class PackReader {
    let root: URL
    private let lock = NSLock()
    init(root: URL) { self.root = root }
    private var budget = PackBudget()

    func validateAll(_ specs: [PackClipSpec], manifest: PackManifest) throws -> [String: ClipSnapshot] {
        let jobs = specs.sorted { $0.frames > $1.frames }
        var index = 0
        var results = [String: ClipSnapshot]()
        var failure: Error?
        func next() -> PackClipSpec? {
            lock.lock(); defer { lock.unlock() }
            guard failure == nil, index < jobs.count else { return nil }
            defer { index += 1 }
            return jobs[index]
        }
        // Bound simultaneous inflation and image decoding, including on larger Macs.
        DispatchQueue.concurrentPerform(iterations: min(4, jobs.count)) { _ in
            while let spec = next() {
                do {
                    let value = try autoreleasepool { try validate(spec, manifest: manifest) }
                    lock.lock(); results[spec.id] = value; lock.unlock()
                } catch {
                    lock.lock(); if failure == nil { failure = error }; lock.unlock()
                }
            }
        }
        if let failure { throw failure }
        return results
    }

    func read(_ rel: String, as kind: PackFile) throws -> Data {
        guard Polish.packPathSafe(rel) else { throw PackIssue("檔案路徑必須相對於影格包") }
        let url = root.appendingPathComponent(rel).resolvingSymlinksInPath().standardizedFileURL
        guard url.path.hasPrefix(root.path + "/") else { throw PackIssue("檔案必須位於影格包內") }
        let unavailable = PackIssue("\(kind.rawValue) 缺少或無法讀取 · \(rel)")
        // Check and read the same open file. Never read past the reserved size plus one byte.
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw unavailable }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw unavailable }
        let size = Int(info.st_size)
        try lock.withLock { try budget.reserve(bytes: size, for: kind) }
        guard let bytes = try? file.read(upToCount: size + 1), bytes.count == size else { throw unavailable }
        return bytes
    }

    func validate(_ s: PackClipSpec, manifest m: PackManifest) throws -> ClipSnapshot {
        if s.id == "wind", s.windGroupCount != 1 && !(s.windGroupCount == 10 && s.frames % 10 == 0) {
            throw PackIssue("wind 需為單組或十組等長影格")
        }
        guard (1...600).contains(s.frames), s.frames == s.frameFiles.count,
              (1...120).contains(s.fps), s.width == m.frameWidth, s.height == m.frameHeight,
              s.maskWidth == m.maskWidth, s.maskHeight == m.maskHeight else {
            throw PackIssue("影格數、尺寸或播放速率有誤")
        }
        try lock.withLock {
            try budget.reserve(pixels: s.width * s.height * s.frames, maskPixels: s.maskWidth * s.maskHeight * s.frames)
        }
        let compressed = try read(s.maskFile, as: .mask)
        let mask = try ClipSnapshot.inflateMask(compressed, s)
        var frames: [Data] = [], cropped: [Int] = []
        for (i, rel) in s.frameFiles.enumerated() {
            let bytes = try read(rel, as: .frame)
            try autoreleasepool {
                // Reject an inconsistent IHDR before handing the image to ImageIO.
                guard bytes.count >= 45,
                      bytes.starts(with: [137,80,78,71,13,10,26,10,0,0,0,13,73,72,68,82]),
                      bytes[16..<20].reduce(0, { ($0 << 8) | Int($1) }) == s.width,
                      bytes[20..<24].reduce(0, { ($0 << 8) | Int($1) }) == s.height,
                      bytes.suffix(12).elementsEqual([0,0,0,0,73,69,78,68,174,66,96,130]),
                      let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                      CGImageSourceGetCount(source) == 1,
                      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      props[kCGImagePropertyPixelWidth] as? Int == s.width,
                      props[kCGImagePropertyPixelHeight] as? Int == s.height,
                      let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
                      image.width == s.width, image.height == s.height,
                      CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
                    else { throw PackIssue("PNG 損壞或尺寸不符 · " + rel) }
                let start = i * s.maskWidth * s.maskHeight
                let plane = mask[start..<(start + s.maskWidth * s.maskHeight)]
                guard plane.contains(where: { $0 > m.alphaThreshold }) else {
                    throw PackIssue("遮罩全透明 第 \(i + 1) 格")
                }
                if s.id == "stretch" {
                    guard let row = image.cropping(to: CGRect(x: 0, y: 0, width: s.width, height: 1)),
                          let ctx = CGContext(data: nil, width: s.width, height: 1, bitsPerComponent: 8,
                                              bytesPerRow: s.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                          let ptr = ctx.data else { throw PackIssue("無法檢查上緣") }
                    ctx.clear(CGRect(x: 0, y: 0, width: s.width, height: 1))
                    ctx.draw(row, in: CGRect(x: 0, y: 0, width: s.width, height: 1))
                    let alpha = UnsafeBufferPointer(start: ptr.assumingMemoryBound(to: UInt8.self), count: s.width * 4)
                    if stride(from: 3, to: alpha.count, by: 4).contains(where: { alpha[$0] > m.alphaThreshold }) ||
                        plane.prefix(s.maskWidth).contains(where: { $0 > m.alphaThreshold }) { cropped.append(i) }
                }
            }
            frames.append(bytes)
        }
        return ClipSnapshot(spec: s, frames: frames, compressedMask: compressed, cropped: cropped)
    }

    static func present(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path) ||
            (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
    }
}
