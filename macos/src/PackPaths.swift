import Foundation

extension Polish {
    static func packPathSafe(_ path: String) -> Bool {
        guard !path.isEmpty, !path.contains("\0"), !path.contains("\\"), !path.contains(":") else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
            !$0.isEmpty && $0 != "." && $0 != ".."
        }
    }

    static func packFallbackMessage(_ detail: String) -> String {
        var out = "無法載入外部影格包"
        if !detail.isEmpty { out += "：\(detail)" }
        out += "。已保留目前角色，可回到內建素材。"
        return out
    }
}
