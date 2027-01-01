import Foundation

struct DialogueLine: Hashable {
    let event: String
    let period: DayPart?
    let text: String
    var special = false
    var source: String { "\(event)|\(period?.rawValue ?? "*")|\(text)" }
}

enum DialogueError: Error, Equatable {
    case unreadable, empty, fieldCount(line: Int), unknownEvent(line: Int), badPeriod(line: Int), badText(line: Int)
    var message: String {
        switch self {
        case .unreadable: return "dialogue.txt 無法讀取、超過 64 KiB 或非 UTF-8"
        case .empty: return "dialogue.txt 沒有有效台詞"
        case .fieldCount(let n): return "dialogue.txt 第 \(n) 行 · 需要三欄"
        case .unknownEvent(let n): return "dialogue.txt 第 \(n) 行 · 未知事件"
        case .badPeriod(let n): return "dialogue.txt 第 \(n) 行 · 無效時段"
        case .badText(let n): return "dialogue.txt 第 \(n) 行 · 台詞空白、超過 96 位元組或含控制字元"
        }
    }
}

enum DialogueParser {
    static func validField(_ value: String) -> Bool {
        !value.isEmpty && !value.contains("|") && !value.contains(where: { $0.isNewline }) &&
            !value.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
    }

    static func line(event: String, period: String, text: String, special: Bool = false,
                     number: Int = 1, events: Set<String>? = nil) throws -> DialogueLine {
        guard validField(event), events?.contains(event) != false else { throw DialogueError.unknownEvent(line: number) }
        let part = DayPart(rawValue: period)
        guard period == "*" || part != nil else { throw DialogueError.badPeriod(line: number) }
        guard validField(text), text.utf8.count <= 96 else { throw DialogueError.badText(line: number) }
        return DialogueLine(event: event, period: part, text: text, special: special)
    }

    private static func parse(_ source: String, events: Set<String>?) throws -> [DialogueLine] {
        var result = [DialogueLine]()
        let text = source.hasPrefix("\u{feff}") ? String(source.dropFirst()) : source
        let rows = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        for (i, raw) in rows.enumerated() {
            let row = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r"))
            if row.isEmpty || row.hasPrefix("#") { continue }
            do {
                let fields = row.components(separatedBy: "|")
                guard fields.count == 3 else { throw DialogueError.fieldCount(line: i + 1) }
                result.append(try line(event: fields[0], period: fields[1], text: fields[2], number: i + 1, events: events))
            } catch {
                // Embedded resources also contain C++ raw-string delimiters.
                if events != nil { throw error }
            }
        }
        return result
    }

    static func lenient(_ source: String) -> [DialogueLine] {
        (try? parse(source, events: nil)) ?? []
    }

    static func strict(_ source: String, events: Set<String>) throws -> [DialogueLine] {
        let lines = try parse(source, events: events)
        guard !lines.isEmpty else { throw DialogueError.empty }
        return lines
    }
}
