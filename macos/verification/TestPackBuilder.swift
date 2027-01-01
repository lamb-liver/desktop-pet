import zlib

struct TestPackBuilder {
    private static func crc32(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { UInt32(zlib.crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count))) }
    }

    private static func adler32(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { UInt32(zlib.adler32(1, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count))) }
    }

    private static func rawDeflate(_ data: Data) -> Data {
        var out = Data()
        var offset = 0
        repeat {
            let chunk = min(65535, data.count - offset)
            let last = offset + chunk >= data.count
            out.append(last ? 1 : 0)
            out.append(UInt8(chunk & 255)); out.append(UInt8(chunk >> 8))
            let n = UInt16(chunk)
            out.append(UInt8((~n) & 255)); out.append(UInt8((~n) >> 8))
            if chunk > 0 { out.append(data.subdata(in: offset..<(offset + chunk))) }
            offset += chunk
        } while offset < data.count
        return out
    }
    private static func writePNG(_ url: URL, w: Int, h: Int, wings: Bool) throws {
        var raw = Data()
        for y in 0..<h {
            raw.append(0)
            for x in 0..<w {
                let body = x > w / 4 && x < 3 * w / 4 && y > h / 8 && y < 7 * h / 8
                let wing = wings && x >= 4 && x < w-4 && y >= 4 && y < 40
                raw.append(contentsOf: (body || wing) ? [200, 80, 90, 255] : [0, 0, 0, 0])
            }
        }
        var zlib = Data([0x78, 0x01])
        zlib.append(rawDeflate(raw))
        let sum = adler32(raw)
        zlib.append(contentsOf: [UInt8(sum >> 24), UInt8((sum >> 16) & 255), UInt8((sum >> 8) & 255), UInt8(sum & 255)])
        func chunk(_ type: String, _ data: Data) -> Data {
            var out = Data()
            var n = UInt32(data.count).bigEndian
            withUnsafeBytes(of: &n) { out.append(contentsOf: $0) }
            var body = Data(type.utf8)
            body.append(data)
            out.append(body)
            var crc = crc32(body).bigEndian
            withUnsafeBytes(of: &crc) { out.append(contentsOf: $0) }
            return out
        }
        var ihdr = Data(count: 13)
        ihdr[0] = UInt8(w >> 24); ihdr[1] = UInt8((w >> 16) & 255); ihdr[2] = UInt8((w >> 8) & 255); ihdr[3] = UInt8(w & 255)
        ihdr[4] = UInt8(h >> 24); ihdr[5] = UInt8((h >> 16) & 255); ihdr[6] = UInt8((h >> 8) & 255); ihdr[7] = UInt8(h & 255)
        ihdr[8] = 8; ihdr[9] = 6
        var png = Data([137, 80, 78, 71, 13, 10, 26, 10])
        png.append(chunk("IHDR", ihdr)); png.append(chunk("IDAT", zlib)); png.append(chunk("IEND", Data()))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: url)
    }
    static func writePack(to dir: URL, w: Int, h: Int, character: String?, dialogue: String?, wings: Bool = false) throws {
        let clips: [(String, Bool, Bool)] = [
            ("idle", true, false), ("walk", true, false), ("start", false, false), ("stop", false, false),
            ("sit", false, true), ("perch", true, true), ("rise", false, true), ("greeting", false, false),
            ("tuck", false, false), ("drowsy", true, false), ("look", false, false), ("stretch", false, false)
        ]
        let mw = max(1, w / 2), mh = max(1, h / 2)
        var clipJSON: [String] = []
        for (id, loop, seated) in clips {
            try writePNG(dir.appendingPathComponent("frames/\(id)/000.png"), w: w, h: h, wings: wings)
            var mask = Data(count: mw * mh)
            for y in (mh / 8)..<(7 * mh / 8) {
                for x in (mw / 4)..<(3 * mw / 4) { mask[y * mw + x] = 255 }
            }
            if wings {
                for y in 2..<20 {
                    for x in 2..<(mw-2) { mask[y * mw + x] = 255 }
                }
            }
            try FileManager.default.createDirectory(at: dir.appendingPathComponent("masks"), withIntermediateDirectories: true)
            try rawDeflate(mask).write(to: dir.appendingPathComponent("masks/\(id).deflate"))
            clipJSON.append("{\"id\":\"\(id)\",\"file\":\"\(id).vmd\",\"frames\":1,\"fps\":15,\"loop\":\(loop),\"seated\":\(seated),\"angle\":0,\"width\":\(w),\"height\":\(h),\"maskWidth\":\(mw),\"maskHeight\":\(mh),\"maskFile\":\"masks/\(id).deflate\",\"frameFiles\":[\"frames/\(id)/000.png\"]}")
        }
        let manifest = """
        {"schema":"dereqina-3d-pack-v1","label":"測試包","physicsMode":"both","fps":15,"canonicalPt":144,"sizesPt":[108,144,216],"frameWidth":\(w),"frameHeight":\(h),"maskWidth":\(mw),"maskHeight":\(mh),"alphaThreshold":24,"footYFrac":\(wings ? 0.125 : 0.03),"seatYFrac":0.32,"sitXFrac":0.48,"clips":[\(clipJSON.joined(separator: ","))]}
        """
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try manifest.write(to: dir.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        if let character { try character.write(to: dir.appendingPathComponent("character.json"), atomically: true, encoding: .utf8) }
        if let dialogue { try dialogue.write(to: dir.appendingPathComponent("dialogue.json"), atomically: true, encoding: .utf8) }
    }
}
