import Foundation

struct DialogueStore {
    let builtIn: [DialogueLine]
    private(set) var custom: [DialogueLine]?
    private var packDefault: [DialogueLine]?
    private var zoneEvents: [String] = []
    private(set) var policy = SpeechPolicy()
    var defaults: [DialogueLine] { packDefault ?? builtIn }
    var rows: [DialogueLine] { custom ?? defaults }
    private(set) var loadIssue = ""

    init(source: String) { builtIn = DialogueParser.lenient(source) }

    mutating func setPack(_ lines: [DialogueLine], builtin: Bool, events: [String], policy: SpeechPolicy) {
        restore()
        self.policy = policy
        var seen = Set<String>()
        zoneEvents = events.filter { DialogueParser.validField($0) && seen.insert($0).inserted }
        packDefault = builtin && lines.isEmpty ? nil : lines
    }

    var template: String {
        let lines: [String]
        if defaults.isEmpty {
            let keys = ["general"] + zoneEvents.filter { $0 != "general" }
            lines = keys.map { "#\($0)|*|請填寫台詞" }
        } else {
            lines = defaults.map { $0.source }
        }
        return "# UTF-8　事件|時段|台詞　每行一句，行首加 # 可停用。\n" +
        "# 時段：*、morning、day、evening、night。general 是備用句。儲存後選「重新載入台詞」。\n" +
        lines.joined(separator: "\n") + "\n"
    }

    mutating func restore() { custom = nil; loadIssue = "" }

    private func read(_ url: URL) throws -> [DialogueLine] {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? 0) <= 65536,
              let handle = try? FileHandle(forReadingFrom: url) else { throw DialogueError.unreadable }
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: 65537), data.count <= 65536,
              let text = String(data: data, encoding: .utf8) else { throw DialogueError.unreadable }
        let events = Set(builtIn.map(\.event) + defaults.map(\.event) + zoneEvents + ["general"])
        do { return try DialogueParser.strict(text, events: events) }
        catch DialogueError.empty where defaults.isEmpty && text.contains("#") { return [] }
    }

    mutating func load(_ url: URL) -> Bool {
        loadIssue = ""
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        do {
            let lines = try read(url)
            custom = lines.isEmpty ? nil : lines
            return true
        } catch {
            loadIssue = ((error as? DialogueError) ?? .unreadable).message
            return false
        }
    }

    func inspect(_ url: URL) -> (Bool, String) {
        var preview = self
        guard preview.load(url) else {
            return (false, preview.loadIssue.isEmpty ? "缺少 dialogue.txt" : preview.loadIssue)
        }
        let lines = preview.custom ?? []
        return (true, "格式正確 · \(lines.count) 句、\(Set(lines.map(\.event)).count) 種事件。尚未載入，原台詞保持不變。")
    }
}
