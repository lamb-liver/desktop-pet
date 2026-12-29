import CryptoKit
import zlib

func characterPackChecks() throws {
    let packRoot = URL(fileURLWithPath: CommandLine.arguments[1])
    let manifest = try Data(contentsOf: packRoot.appendingPathComponent("manifest.json"))
    let baseManifest = try JSONDecoder().decode(PackManifest.self,from:manifest)
    let extraManifest = try JSONDecoder().decode(PackManifest.self,from:Data(contentsOf:packRoot.deletingLastPathComponent().appendingPathComponent("Extras/manifest.json")))
    check(Set(baseManifest.clips.map(\.id)).isDisjoint(with:Set(extraManifest.clips.map(\.id))),"one canonical source per bundled clip")

    let builtin = try PetPack(rootURL: packRoot)
    for (pack,expected) in [(builtin,230),(try PetPack(rootURL:packRoot.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("packs/phoenix-fantasy")),257)] {
        verifyWalkClock(pack)
        let count = ["wriggle","wind"].reduce(0) { n,id in
            n + (0..<(id=="wind" ? 240:24)).filter { pack.releasePose(id,$0) != nil }.count
        }
        check(count==expected, "release calibration matches exact shipped frames")
        if let pose=pack.releasePose("wind",107) {
            let sample=pack.clip("settle").images[0]
            check(pose.warped(sample,strength:1) != nil, "release warp renders")
            check(ReleasePoseOffset.strength(0.20)==0, "release offset zero at 200ms")
        } else { check(false,"wind case 5 phase 12 has calibration") }
    }
    let fio = try PetPack(rootURL:packRoot.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("packs/phoenix-fantasy"))
    let originalFlight=fio.clip("flight")
    let routeMaskSize=originalFlight.spec.maskWidth*originalFlight.spec.maskHeight
    var bridgeCount=0
    for phase in 0..<240 {
        guard let bridge=fio.flightBridge("wind",phase) else {check(false,"actual authored wind flight prefix");continue}
        let bank=String(format:"flight-bridge-%02d",phase/24)
        for j in 0..<4 {
            let sample=DisplaySample(clip:bridge,index:j,flipped:false)
            check(bridge.frameOverrides[j]==fio.frameData(bank,at:(phase%24)*4+j),"exact phase sprite")
            check(FrameStore.sourceImage(sample,pack:fio) != nil,"actual frame source resolves")
        }
        check(bridge.renderKey != originalFlight.renderKey && bridge.spec.id=="flight","isolated derived clip key")
        check(bridge.images[4] === originalFlight.images[4] && bridge.mask.dropFirst(4*routeMaskSize)==originalFlight.mask.dropFirst(4*routeMaskSize),"exact flight tail")
        bridgeCount+=1
    }
    check(bridgeCount==240 && builtin.flightBridge("wind",5)==nil && fio.flightBridge("wind",240)==nil,"route phase bounds and no cross-pack fallback")
    print("PASS authored flight bridge: 240 phases and original tail")
    check(PetTouch.zone(x:148/288, y:1-84/346, seated:false, pack:fio).1 == "face", "Fio standing face dialogue")
    check(PetTouch.zone(x:115/288, y:1-135/346, seated:true, pack:fio).1 == "face", "Fio seated face dialogue")
    check(PetTouch.zone(x:145/288, y:1-53/346, seated:false, pack:fio).1 == "head", "Fio hair remains head")
    check(builtin.manifest.frameWidth == 288 && builtin.manifest.frameHeight == 312, "builtin size")
    check(builtin.characterId == "dereqina" && builtin.hitZones.hasBeret, "builtin character")
    check(builtin.specCount == 29 && builtin.hasClip("tilt") && builtin.hasClip("seattilt") && builtin.hasClip("twirl"),
          "builtin pack keeps 19 extras and 29 clips")
    check(builtin.clip("tilt").images.count == 36 && builtin.clip("seattilt").images.count == 36 &&
          builtin.clip("twirl").images.count == 48, "builtin idle extras frames")
    check(PetTouch.zone(x: 0.5, y: 0.90, seated: false, pack: builtin).0 == .beret, "builtin beret hit")
    PetSizes.adopt(builtin)
    check(abs(PetSizes.size(144).height * 280/312 - 145) <= 0.5, "builtin crown to sole height")

    func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xffffffff
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ (0xedb88320 & (~(crc & 1) &+ 1)) }
        }
        return crc ^ 0xffffffff
    }
    func adler32(_ data: Data) -> UInt32 {
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in data { a = (a + UInt32(byte)) % 65521; b = (b + a) % 65521 }
        return (b << 16) | a
    }
    func rawDeflate(_ data: Data) -> Data {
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
    func writePNG(_ url: URL, w: Int, h: Int, wings: Bool) throws {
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
    func writePack(_ dir: URL, w: Int, h: Int, character: String?, dialogue: String?, wings: Bool = false) throws {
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

    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dereqina-packfw-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    // Exercise the actual third actor and a copy with deliberately different
    // acceleration/braking FPS (no image bytes or anchors are modified).
    let packFolder = packRoot.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("packs")
    let remi = try PetPack(rootURL:packFolder.appendingPathComponent("remielle-shadow-pool"))
    verifyWalkClock(remi,strictCruise:false)
    // Compare every declared phase against the exact installed profile, not
    // yesterday's count or rejected index. A fresh render changes some safety
    // rejections, so those values belong to the validated data, not the loader.
    let remiProfileURL = remi.rootURL.appendingPathComponent("Extras/release-pose.json")
    let remiProfile = try JSONDecoder().decode(ReleasePoseProfile.self,from:Data(contentsOf:remiProfileURL))
    check(remiProfile.valid,"Remielle release-pose profile shape and bounds")
    var remiOffsets = 0
    for (id,rows) in [("wriggle",remiProfile.wriggle),("wind",remiProfile.wind)] {
        check(rows.contains(where:{$0 != nil}),"Remielle \(id) is actually calibrated")
        for (phase,expected) in rows.enumerated() {
            let actual=remi.releasePose(id,phase)?.bands
            check(actual==expected,"Remielle exact actual release calibration \(id) \(phase)")
            if actual != nil { remiOffsets += 1 }
        }
    }
    if let phase=remiProfile.wind.firstIndex(where:{$0 != nil}),let pose=remi.releasePose("wind",phase) {
        check(pose.warped(remi.clip("settle").images[0],strength:1) != nil,"updated Remielle warp renders")
    } else { check(false,"updated Remielle release warp exists") }
    print("PASS Remielle exact 264-phase profile, enabled offsets",remiOffsets)
    let varied = root.appendingPathComponent("variable-cadence")
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
    try FileManager.default.copyItem(at:packFolder.appendingPathComponent("phoenix-fantasy"),to:varied)
    let newMeta=varied.appendingPathComponent("character.json")
    var newCharacter=try JSONSerialization.jsonObject(with:Data(contentsOf:newMeta)) as! [String:Any]
    newCharacter["id"]="future-role-compatibility"
    try JSONSerialization.data(withJSONObject:newCharacter).write(to:newMeta)
    let futurePoseURL=varied.appendingPathComponent("Extras/release-pose.json")
    var futurePose=try JSONSerialization.jsonObject(with:Data(contentsOf:futurePoseURL)) as! [String:Any]
    futurePose["version"]=2
    try JSONSerialization.data(withJSONObject:futurePose).write(to:futurePoseURL)
    do {
        let future=try PetPack(rootURL:varied)
        check(future.characterId=="future-role-compatibility" && future.flightBridge("wind",17) != nil && future.releasePose("wind",107) != nil,"unknown ID loads authored release and v2 settle")
        check(future.walkSourceSpeedPxPerSecond==fio.walkSourceSpeedPxPerSecond && future.walkSourceSpeedPxPerSecond>0,"unknown ID measured cadence")
    }
    // A stale route has to fall back to the ordinary flight clip, not another pack.
    let manifestURL=varied.appendingPathComponent("Extras/manifest.json")
    let validManifest=try Data(contentsOf:manifestURL)
    var stale=try JSONSerialization.jsonObject(with:validManifest) as! [String:Any]
    var staleRoutes=stale["flightBridges"] as! [[String:Any]]
    staleRoutes[0]["sourceDigest"]=String(repeating:"0",count:64)
    stale["flightBridges"]=staleRoutes
    try JSONSerialization.data(withJSONObject:stale).write(to:manifestURL)
    do {
        let future=try PetPack(rootURL:varied)
        check(future.flightBridge("wind",17)==nil && future.assetWarning.contains("flightBridges"),"stale route falls back with warning")
    }
    try validManifest.write(to:manifestURL)
    for url in [varied.appendingPathComponent("manifest.json"),varied.appendingPathComponent("Extras/manifest.json")] where FileManager.default.fileExists(atPath:url.path) {
        var obj=try JSONSerialization.jsonObject(with:Data(contentsOf:url)) as! [String:Any]
        var clips=obj["clips"] as! [[String:Any]]
        for i in clips.indices {
            let id=clips[i]["id"] as? String ?? ""
            if id == "start" || id == "rightstart" { clips[i]["fps"]=12 }
            if id == "stop" || id == "rightstop" { clips[i]["fps"]=24 }
        }
        obj["clips"]=clips
        try JSONSerialization.data(withJSONObject:obj).write(to:url)
    }
    let changedCadence=try PetPack(rootURL:varied)
    check(changedCadence.clipSpec("rightstart")?.fps == 12 && changedCadence.clipSpec("rightstop")?.fps == 24,"variable pack cadence")
    verifyWalkClock(changedCadence,strictCruise:false)
    try FileManager.default.removeItem(at:varied)
    let square = root.appendingPathComponent("square")
    try writePack(square, w: 24, h: 32, character: """
    {"id":"squarecat","name":"方塊貓","version":"1","zones":[
      {"name":"hat","standMinY":0.82,"standMaxY":1,"seatMinY":0.70,"seatMaxY":1,"action":"headPat","dialogue":"hat"},
      {"name":"head","standMinY":0.60,"standMaxY":0.82,"seatMinY":0.50,"seatMaxY":0.70,"action":"headPat","dialogue":"head"}
    ]}
    """, dialogue: "{\"hat\":[\"帽子專用句\"],\"general\":[\"方塊貓在這裡\"]}")
    let loaded = try PetPack(rootURL: square)
    check(loaded.manifest.frameWidth == 24 && loaded.manifest.frameHeight == 32, "non 12:13 pack loads")
    check(loaded.characterId == "squarecat" && loaded.characterName == "方塊貓", "character metadata")
    check(loaded.characterZones.count == 2, "data driven zones")
    check(PetTouch.zone(x: 0.5, y: 0.90, seated: false, pack: loaded).1 == "hat", "custom hat dialogue key")
    check(loaded.packDialogue.contains("帽子專用句"), "pack dialogue loaded")
    check(loaded.specCount == 12 && !loaded.hasClip("tilt") && !loaded.hasClip("twirl"),
          "custom pack stays independent of builtin extras")
    PetSizes.adopt(loaded)
    check(PetSizes.size(144).height == 192, "dynamic panel height")
    // An unknown ID, wings above the crown, wide canvas and independent hit mask.
    let wide = root.appendingPathComponent("wide")
    let calibration = """
    {"id":"test-wide","bodyScale":{"heightCm":152,"crownX":128,"crownY":18,"soleX":128,"soleY":112}}
    """
    try writePack(wide, w:256, h:128, character:calibration, dialogue:nil, wings:true)
    let winged = try PetPack(rootURL:wide)
    for actor in [builtin, fio, winged, loaded, builtin] {
        PetSizes.adopt(actor)
        for setting in [108,144,180,216] {
            let size = PetSizes.size(setting)
            let b = actor.bodyScale
            if b.heightCm == 0 {
                check(size.width == CGFloat(setting), "legacy geometry preserved")
                continue
            }
            let body = size.height * (b.soleY-b.crownY)/Double(actor.manifest.frameHeight)
            check(abs(body-b.heightCm*145/140*Double(setting)/144) <= 0.51, "body height independent of decorations")
        }
    }
    let sample = winged.clip("idle")
    for flip in [true,false] {
        check(sample.opaque(frame:0,normX:0.04,normYFromBottom:0.85,flippedX:flip,threshold:24) &&
              !sample.opaque(frame:0,normX:0.04,normYFromBottom:0.3,flippedX:flip,threshold:24),
              "wing alpha and transparent margin")
    }
    for (from,to) in [("152","true"),("152","0"),("152","360"),("112","18"),("128","260"),("112","90")] {
        try calibration.replacingOccurrences(of:from,with:to).write(to:wide.appendingPathComponent("character.json"),atomically:true,encoding:.utf8)
        check((try? PetPack(rootURL:wide)) == nil,"invalid bodyScale")
    }
    try FileManager.default.removeItem(at:wide)
    PetSizes.adopt(builtin)

    let legacy = root.appendingPathComponent("legacy")
    try FileManager.default.copyItem(at: packRoot, to: legacy)
    try """
    {"id":"dereqina","hitZones":{"standHeadY":0.765,"seatHeadY":0.57,"standBeretY":0.80,"seatBeretY":0.63,"standShoeY":0.28,"seatShoeY":0.30,"shoulderY":0.42,"shoulderX":0.089}}
    """.write(to: legacy.appendingPathComponent("character.json"), atomically: true, encoding: .utf8)
    let isolated = try PetPack(rootURL: legacy)
    check(isolated.specCount == 12 && !isolated.hasClip("wind") && !isolated.builtInPoses,"copied manifest cannot borrow bundled Extras")
    check(isolated.bodyScale.heightCm == 0, "legacy scale is not inferred from canvas")
    let oldIdle = isolated.frameData("idle",at:0)
    let idleFile = legacy.appendingPathComponent("frames/idle/000.png")
    try Data(contentsOf:legacy.appendingPathComponent("frames/walk/000.png")).write(to:idleFile)
    let reloaded = try PetPack(rootURL:legacy)
    check(reloaded.frameData("idle",at:0) != oldIdle && isolated.frameData("idle",at:0) == oldIdle,"same-path reload uses new bytes; old snapshot remains stable")
    try Data(contentsOf:packRoot.appendingPathComponent("frames/idle/000.png")).write(to:idleFile)
    try FileManager.default.copyItem(at:packRoot.deletingLastPathComponent().appendingPathComponent("Extras"),to:legacy.appendingPathComponent("Extras"))
    let old = try PetPack(rootURL: legacy)
    for id in ["stretch", "greeting", "wind", "settle"] {
        let a = builtin.clip(id), b = old.clip(id)
        check(a.spec.frames == b.spec.frames && a.mask == b.mask, "effective Extras clip unchanged: \(id)")
        for i in [0,a.spec.frames/2,a.spec.frames-1] {
            check(a.images[i].tiffRepresentation == b.images[i].tiffRepresentation, "effective Extras image unchanged: \(id) \(i)")
        }
    }
    check(old.hitZones.hasBeret && old.characterZones.isEmpty, "legacy zones stay compatible")
    check(old.specCount == 29 && old.hasClip("tilt") && old.hasClip("seattilt") && old.hasClip("twirl"),
          "legacy character.json still loads 29 clips")
    check(PetTouch.zone(x: 0.5, y: 0.90, seated: false, pack: old).0 == .beret, "legacy beret hit")

    let bad = root.appendingPathComponent("baddialogue")
    try writePack(bad, w: 24, h: 24, character: "{\"id\":\"baddialogue\",\"name\":\"壞台詞\"}", dialogue: "{not json")
    let badLines = try PetPack(rootURL: bad)
    check(badLines.packDialogue.isEmpty && !badLines.dialogueWarning.isEmpty, "broken dialogue falls back")

    func finishSelection() {
        let limit = Date().addingTimeInterval(12)
        while p.packCheck != nil && Date() < limit {
            RunLoop.current.run(until: Date().addingTimeInterval(0.005))
        }
        check(p.packCheck == nil, "background selection finished")
    }
    let oldRoot = CharacterPackCatalog.packsRootOverride
    let oldSupport = CharacterPackCatalog.supportRootOverride
    defer {
        CharacterPackCatalog.packsRootOverride = oldRoot
        CharacterPackCatalog.supportRootOverride = oldSupport
    }
    let catalog = root.appendingPathComponent("catalog")
    CharacterPackCatalog.packsRootOverride = catalog
    for n in 1...10 {
        let dir = catalog.appendingPathComponent(n == 1 ? "中文" : "Legacy\(n)")
        try FileManager.default.createDirectory(at:dir, withIntermediateDirectories:true)
        try FileManager.default.copyItem(at:square.appendingPathComponent("manifest.json"), to:dir.appendingPathComponent("manifest.json"))
        if let id = [1:"Test-A", 3:"test-a", 4:"test.a"][n] {
            try JSONSerialization.data(withJSONObject:["id":id, "version":"1"]).write(to:dir.appendingPathComponent("character.json"))
        }
        if ![1,3,10].contains(n) { continue }
        for pass in 0..<2 {
            let started = DispatchTime.now().uptimeNanoseconds
            let entries = CharacterPackCatalog.scan()
            print("catalog \(n) pass \(pass + 1) µs", (DispatchTime.now().uptimeNanoseconds - started) / 1000)
            check(entries.count == n && entries.filter { !$0.problem.isEmpty }.count == (n == 1 ? 0 : n == 3 ? 2 : 3), "metadata-only catalog")
            if n == 1 { check(entries.first?.id == "Test-A" && entries.first?.version == "1", "preserve ID") }
            else { check(entries.contains { $0.id == "Legacy2" }, "folder ID") }
        }
    }
    CharacterPackCatalog.packsRootOverride = root
    CharacterPackCatalog.supportRootOverride = root.appendingPathComponent("settings")
    let folder = CharacterPackCatalog.supportRoot.appendingPathComponent("characters/squarecat")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let target = folder.appendingPathComponent("dialogue.txt")
    try "general|*|prior".write(to: CharacterPackCatalog.supportRoot.appendingPathComponent("dialogue.txt"), atomically:true, encoding:.utf8)
    try "hat|*|target".write(to:target, atomically:true, encoding:.utf8)
    prefs.set("dereqina", forKey:"pet.activePackId")
    p.switchCharacterPack("squarecat")
    p.switchCharacterPack("baddialogue")
    check(p.currentPackId == "dereqina", "no early preference change")
    p.switchCharacterPack("squarecat")
    finishSelection()
    let hit = PetTouch.zone(x:0.5, y:0.9, seated:false, pack:p.pack)
    check(hit.0 == .head && hit.1 == "hat", "headPat action with independent event")
    check(p.dialogue.candidate("hat",hour:12,now:1e12) == "target", "first switch loads target custom event")
    check(p.dialogue.template.contains("帽子專用句"), "pack template")
    try "# comment\r\n\r\nhat|bad|oops".write(to:target,atomically:true,encoding:.utf8)
    p.loadDialoguePreferences()
    check(p.packDialogueWarning.contains("dialogue.txt 第 3 行") && p.dialogue.candidate("hat",hour:12,now:1e12) == "帽子專用句", "custom issue and fallback")
    try FileManager.default.removeItem(at:target)
    let character = square.appendingPathComponent("character.json")
    let original = try String(contentsOf:character, encoding:.utf8)
    for action in ["click","unknown"] {
        try original.replacingOccurrences(of:"headPat", with:action).write(to:character,atomically:true,encoding:.utf8)
        let changed = try PetPack(rootURL:square)
        let click = PetTouch.zone(x:0.5,y:0.9,seated:false,pack:changed)
        check(click.0 == .coat && click.1 == "hat", "ordinary click keeps hat event")
    }
    try original.write(to:character,atomically:true,encoding:.utf8)
    try FileManager.default.removeItem(at:square.appendingPathComponent("dialogue.json"))
    let extra = square.appendingPathComponent("Extras")
    try FileManager.default.createDirectory(at: extra, withIntermediateDirectories:true)
    for dir in ["frames","masks"] {
        try FileManager.default.copyItem(at:square.appendingPathComponent(dir),to:extra.appendingPathComponent(dir))
    }
    var meta = try JSONSerialization.jsonObject(with: Data(contentsOf:square.appendingPathComponent("manifest.json"))) as! [String:Any]
    var wriggle = (meta["clips"] as! [[String:Any]])[0]
    meta["clips"] = [wriggle]
    let extraManifestURL = extra.appendingPathComponent("manifest.json")
    try JSONSerialization.data(withJSONObject:meta).write(to:extraManifestURL)
    let duplicate = try PetPack(rootURL:square)
    check(duplicate.specCount==12 && duplicate.assetWarning.contains("idle"),"legacy duplicate warned; base wins")
    try Data("{not-json".utf8).write(to:extraManifestURL)
    check((try? PetPack(rootURL:square)) == nil,"present malformed Extras rejected consistently")
    try FileManager.default.removeItem(at:extraManifestURL)
    check((try? PetPack(rootURL:square)) == nil,"present Extras needs manifest")
    for bits in 0..<8 {
        for other in ["","wriggle","nuzzle"] {
            var ids = other.isEmpty ? [] : [other]
            for (index, id) in ["rightstart","rightwalk","rightstop"].enumerated() where bits & (1 << index) != 0 {
                ids.append(id)
            }
            meta["clips"] = ids.map { id -> [String:Any] in
                var clip = wriggle
                clip["id"] = id
                return clip
            }
            try JSONSerialization.data(withJSONObject:meta).write(to:extra.appendingPathComponent("manifest.json"))
            let candidate = try PetPack(rootURL:square)
            check(candidate.hasRightGait == (bits == 7), "right gait matrix")
            p.installPack(candidate, persist:false)
            for left in [true, false, true] {
                p.facingLeft = left
                for (state,id) in [(PetState.startWalk,"start"),(.walk,"walk"),(.stopWalk,"stop")] {
                    p.enterState(state,clip:id,now:PetRuntime.uptime())
                    check(p.playbackID(id) == (!left && bits == 7 ? "right" + id : id) &&
                          p.view.sample?.flipped == (!left && bits != 7), "direction and sample")
                }
            }
        }
    }
    wriggle["id"] = "wriggle"
    meta["clips"] = [wriggle]
    try JSONSerialization.data(withJSONObject:meta).write(to:extra.appendingPathComponent("manifest.json"))
    p.switchCharacterPack("squarecat")
    finishSelection()
    check(p.dialogue.candidate("beret",hour:12,now:1e12) == nil, "silent external pack")
    let blank = p.dialogue.template
    check(blank.contains("#hat|") && blank.contains("#general|") && !blank.contains("貝雷帽"), "only commented examples")
    try blank.write(to:target,atomically:true,encoding:.utf8)
    check(p.dialogue.load(target) && !p.dialogue.usingCustom, "blank template stays quiet")
    p.facingLeft = false
    check(p.pack.hasClip("wriggle") && !p.pack.hasRightGait, "partial extras")
    check(p.pack.externalGrab && !p.pack.hasDragWind && !builtin.externalGrab, "external grab provenance")
    check(!p.pack.hasClip("nuzzle") && !p.pack.hasClip("swing"), "partial pack needs no stock clips")
    check(Rules.returnClip(contacts:8,poses:p.pack.hasPoses,nuzzle:p.pack.hasClip("nuzzle")) == "greeting", "missing optional nuzzle falls back")
    p.move(to:display,fraction:0.5)
    p.setMode(.stay)
    let partialSill = CGRect(x:area.midX-220,y:area.midY-190,width:440,height:190)
    mockWindows = [(180,partialSill)]
    check(p.tryPerch(at:CGPoint(x:partialSill.midX,y:partialSill.maxY)), "partial pack can sit")
    tick(8)
    check(p.state == .perched,"partial pack reached perch")
    p.perch.nextSwing = 0
    tick(8)
    check(p.state == .perched && p.activeClipID == "perch","missing optional swing does not force fall")
    p.move(to:display,fraction:0.5)
    mockWindows = []
    for tick in 0..<360 {
        let time = Double(tick) / 30
        let frame = CompanionSchedule.heldFrame
        check(frame(time, 15, 1, nil, true) == 0, "one frame held fallback")
        check(frame(time, 15, 24, nil, true) == tick / 2 % 24, "continuous external hold")
        check(frame(time, 15, 240, 9, true) == 216 + tick / 2 % 24, "wind shares held phase")
        let bundled = min(time, 2.4) + max(0, time - 2.4) * 0.36
        check(frame(time, 15, 24, nil, false) == Int(bundled * 15) % 24, "bundled reaction timing")
    }
    for (state,id) in [(PetState.startWalk,"start"),(.walk,"walk"),(.stopWalk,"stop")] {
        p.enterState(state,clip:id,now:PetRuntime.uptime())
        check(p.playbackID(id) == id && p.view.sample?.flipped == true, "mirrored " + id)
    }
    let png = square.appendingPathComponent("frames/walk/000.png")
    let intact = try Data(contentsOf:png)
    let live = p.pack
    try Data("broken".utf8).write(to:png)
    p.switchCharacterPack("squarecat")
    finishSelection()
    check(p.pack === live && p.packMessage.contains("000.png"), "invalid PNG rejected")
    try intact.write(to:png)
    p.switchCharacterPack("squarecat")
    finishSelection()
    check(p.pack !== live && p.packMessage.isEmpty, "retry after repair")
    try FileManager.default.removeItem(at:png)
    check(CharacterPackCatalog.scan().contains { $0.id == "squarecat" }, "metadata scan skips PNG")
    check((try? PetPack(rootURL:square)) == nil, "selection validates PNG")
    let previous = p.pack
    p.switchCharacterPack("squarecat")
    finishSelection()
    check(p.pack === previous && p.currentPackId == "squarecat" && p.packMessage.contains("000.png"), "failed selection keeps active pack")
    let tests = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
    let imported = root.appendingPathComponent("imported")
    CharacterPackCatalog.packsRootOverride = imported
    for test in ["escape","link","case","wrong","corrupt","limit"] {
        let scratch = root.appendingPathComponent("check-" + test)
        try FileManager.default.createDirectory(at:scratch, withIntermediateDirectories:false)
        check(petExtractPack(tests.appendingPathComponent(test + ".zip").path, scratch.path) != nil,
              "ZIP refuses " + test)
    }
    check(!FileManager.default.fileExists(atPath:root.appendingPathComponent("escape.txt").path), "no traversal")
    p.importPack(tests.appendingPathComponent("valid.zip"))
    finishSelection()
    check(p.currentPackId == "phoenix-fantasy" && p.pack.rootURL.lastPathComponent == p.currentPackId,
          "live switch after import: " + p.packMessage)
    let importedPack = p.pack!
    prefs.set(root.appendingPathComponent("old-Fio-location").path,forKey:"packPath")
    let resolved = p.loadStartupPack()
    let persisted = prefs.string(forKey:"packPath").map { URL(fileURLWithPath:$0).resolvingSymlinksInPath().standardizedFileURL.path }
    let actual = importedPack.rootURL.resolvingSymlinksInPath().standardizedFileURL.path
    check(resolved?.rootURL.resolvingSymlinksInPath().standardizedFileURL.path == actual && persisted == actual,"installed ID resolves stale path to actual new package")
    let listing = CharacterPackCatalog.scan()
    check(listing.count == 1 && listing[0].title == importedPack.characterName &&
          listing[0].detail.contains(String(cString:petAppVersion())), "menu names and explicit release")
    p.importPack(tests.appendingPathComponent("corrupt.zip"))
    finishSelection()
    check(p.pack === importedPack && CharacterPackCatalog.scan().count == 1, "failed import preserves installed pack")
    print("PASS character pack framework, ZIP checks, live import and rollback")
}
try characterPackChecks()
