import Foundation
import CoreFoundation

struct PackLoader {
    let rootURL: URL
    let resources: URL?

    struct Result {
        let manifest: PackManifest
        let profile: CharacterProfile
        let overlay: ExtrasOverlay
        let calibrations: Calibrations
        let cache: ClipCache
        let dialogue: [DialogueLine]
        let speech: SpeechPolicy
        let dialogueWarning: String
    }

    func load() throws -> Result {
        guard !rootURL.path.isEmpty, !rootURL.path.contains("\0") else { throw PackIssue("路徑不合法") }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: rootURL.path, isDirectory: &isDir), isDir.boolValue else {
            throw PackIssue("找不到影格包資料夾")
        }
        let reader = PackReader(root: rootURL.resolvingSymlinksInPath().standardizedFileURL)
        let data = try reader.read("manifest.json", as: .manifest)
        guard let m = try? JSONDecoder().decode(PackManifest.self, from: data),
              m.schema == "dereqina-3d-pack-v1", (1...120).contains(m.fps),
              (1...2048).contains(m.frameWidth), (1...2048).contains(m.frameHeight),
              (1...m.frameWidth).contains(m.maskWidth), (1...m.frameHeight).contains(m.maskHeight),
              (0...1).contains(m.footYFrac), (0...0.88).contains(m.seatYFrac),
              (0...1).contains(m.sitXFrac), m.alphaThreshold < 255
            else { throw PackIssue("manifest.json 格式、版本、尺寸、錨點或播放速率有誤") }
        guard m.clips.count <= 64 else { throw PackIssue("基礎清單超過 64 段動作") }
        let profile = try CharacterProfile(reader: reader, frameWidth: m.frameWidth)
        var ids = Set<String>()
        for s in m.clips {
            guard !s.id.isEmpty, ids.insert(s.id).inserted else { throw PackIssue("片段名稱重複或空白") }
            if ClipTraits(s.id).contains(.transition) && s.loop { throw PackIssue("過渡片段不可循環") }
        }
        let required: Set<String> = ["idle","walk","start","stop","sit","perch","rise","greeting","tuck","drowsy","look","stretch"]
        let missing = required.subtracting(ids).sorted()
        guard missing.isEmpty else { throw PackIssue("缺少片段 · " + missing.joined(separator: "、")) }
        let checked = try reader.validateAll(m.clips, manifest: m)
        let overlay = try ExtrasOverlay(base: checked, manifest: m, data: data, rootURL: rootURL, resources: resources)
        let calibrations = Calibrations(overlay: overlay, profile: profile, manifest: m)
        let policy = ClipCache.Policy(gait: overlay.library.hasPoses ? PetPack.gaitSet : [])
        let cache = try ClipCache(library: overlay.library, policy: policy)
        if let body = profile.calibration {
            let valid = cache.idle.mask.withUnsafeBytes { bytes in
                petValidBody(body, Int32(m.frameWidth), Int32(m.frameHeight), m.footYFrac,
                             bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count,
                             Int32(m.maskWidth), Int32(m.maskHeight), Int32(m.alphaThreshold))
            }
            guard valid != 0 else { throw PackIssue("bodyScale 身高或待機參考點有誤") }
        }
        let file = rootURL.appendingPathComponent("dialogue.json")
        let (dialogue, speech) = Self.loadPackDialogue(file)
        let issue = dialogue.isEmpty && PackReader.present(file) ? "dialogue.json 無法讀取或沒有有效台詞" : ""
        return Result(manifest: m, profile: profile, overlay: overlay, calibrations: calibrations,
                      cache: cache, dialogue: dialogue, speech: speech, dialogueWarning: issue)
    }

    static func catalogInfo(at url: URL) -> (id: String?, name: String, version: String)? {
        let root = url.resolvingSymlinksInPath().standardizedFileURL
        let reader = PackReader(root: root)
        guard let data = try? reader.read("manifest.json", as: .manifest),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              manifest["schema"] as? String == "dereqina-3d-pack-v1" else { return nil }
        do {
            let profile = try CharacterProfile(reader: reader, frameWidth: manifest["frameWidth"] as? Int ?? 0)
            return (profile.legacy ? nil : profile.id, profile.name, profile.version)
        } catch {
            // A broken optional profile must be listed as invalid, never as the built-in character.
            return ("", url.lastPathComponent, "")
        }
    }

    static func loadPackDialogue(_ url: URL) -> ([DialogueLine], SpeechPolicy) {
        let reader = PackReader(root: url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL)
        guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
              let data = try? reader.read(url.lastPathComponent, as: .dialogue),
              let object = try? JSONSerialization.jsonObject(with: data) else { return ([], SpeechPolicy()) }
        let policy = SpeechPolicy((object as? [String:Any])?["_delivery"])
        var rows = [DialogueLine]()
        func append(_ event: String, _ period: String, _ text: String, _ special: Any? = nil) {
            let flag = special as? NSNumber
            let rare = policy.enabled && flag.map { CFGetTypeID($0) == CFBooleanGetTypeID() && $0.boolValue } == true
            if let line = try? DialogueParser.line(event: event, period: period, text: text, special: rare) {
                rows.append(line)
            }
        }
        func take(_ node: Any, event: String? = nil) {
            if let lines = node as? [Any] {
                for item in lines {
                    if let text = item as? String { append(event ?? "general", "*", text) }
                    else if let row = item as? [String: Any] {
                        append(event ?? (row["event"] as? String) ?? "general", row["period"] as? String ?? "*", row["text"] as? String ?? "", row["special"])
                    }
                }
            }
        }
        if let array = object as? [Any] { take(array) }
        else if let dict = object as? [String: Any] {
            if let lines = dict["lines"] { take(lines) }
            for key in dict.keys.sorted() where key != "lines" && key != "_delivery" {
                if let value = dict[key] { take(value, event: key) }
            }
        }
        return (rows, rows.isEmpty ? SpeechPolicy() : policy)
    }
}
