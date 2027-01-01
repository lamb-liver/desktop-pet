import Foundation

extension Product {
    static func versionLabel(version: String?) -> String {
        let ver = version.flatMap { $0.isEmpty ? nil : $0 } ?? "0.0.0"
        return "桌寵 · \(ver)"
    }

    static func supportVersion(_ info: [String: Any]) -> String {
        let label = versionLabel(version: info["CFBundleShortVersionString"] as? String)
        guard let revision = info["DereqinaSourceRevision"] as? String,
              [40, 64].contains(revision.utf8.count),
              revision.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return label }
        let modified = info["DereqinaSourceModified"] as? Bool == true ? "（本機修改）" : ""
        return "\(label) · \(revision.prefix(12))\(modified)"
    }

    static func bundleVersionLabel(_ bundle: Bundle = .main) -> String {
        supportVersion(bundle.infoDictionary ?? [:])
    }
}
