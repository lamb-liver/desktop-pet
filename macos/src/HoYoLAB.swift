import Foundation
import Security
import LocalAuthentication
import CryptoKit

// HoYoLAB 絕區零即時便箋（選用）· 憑證只存 macOS Keychain，絕不寫入 UserDefaults
// GET https://sg-act-public-api.hoyolab.com/event/game_record_zzz/api/zzz/note?server=…&role_id=…
// ============================================================================

struct KeychainStore {
    let service: String

    private func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    enum Failure: LocalizedError {
        case status(OSStatus), invalid
        var errorDescription: String? {
            switch self {
            case .status(errSecUserCanceled): return "已取消鑰匙圈授權，自動同步已暫停。"
            case .status(errSecInteractionNotAllowed): return "無法讀取已儲存的連動資料，請重試或重新驗證。"
            case .status(errSecAuthFailed): return "鑰匙圈未授權。請確認 Mac 登入鑰匙圈已解鎖。"
            case .status(errSecItemNotFound): return "找不到已儲存的連動資料，請重新連動。"
            case .status(errSecNotAvailable): return "鑰匙圈服務暫時無法使用，請稍後重試。"
            case .status(let code): return "無法存取鑰匙圈（\(code)），請稍後重試。"
            case .invalid: return "已儲存的連動資料不完整或角色不符，請重新連動。"
            }
        }
    }

    func read(_ account: String) throws -> String {
        var query = base(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return try Self.withSilentQuery(query) { request in
            var item: CFTypeRef?
            let status = SecItemCopyMatching(request, &item)
            guard status == errSecSuccess else { throw Failure.status(status) }
            guard let data = item as? Data, let value = String(data: data, encoding: .utf8) else { throw Failure.invalid }
            return value
        }
    }

    // Never update a pre-existing item during migration. The caller must
    // read it back silently and compare all fields, including on duplicate.
    func insertIfAbsent(_ account: String, _ value: String) throws {
        var add = base(account)
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        try Self.withSilentQuery(add) { request in
            let status = SecItemAdd(request, nil)
            guard status == errSecSuccess || status == errSecDuplicateItem else { throw Failure.status(status) }
        }
    }

    private static func withSilentQuery<T>(_ attributes: [String: Any],
                                     perform: (CFDictionary) throws -> T) throws -> T {
        dispatchPrecondition(condition: .onQueue(.main))
        var query = attributes
        // This ad-hoc Mac build uses the file-based login keychain (TN3137).
        // Scope its legacy UI switch to one synchronous operation. Fail closed.
        var previous: DarwinBoolean = false
        let context = LAContext()
        context.interactionNotAllowed = true
        query[kSecUseAuthenticationContext as String] = context
        guard SecKeychainGetUserInteractionAllowed(&previous) == errSecSuccess,
              SecKeychainSetUserInteractionAllowed(false) == errSecSuccess else {
            throw Failure.status(errSecInteractionNotAllowed)
        }
        defer { SecKeychainSetUserInteractionAllowed(previous.boolValue) }
        return try perform(query as CFDictionary)
    }

    // Explicit user-authorized linking may allow the system Keychain prompt.
    func write(_ account: String, _ value: String) throws {
        let data = Data(value.utf8)
        let status = SecItemUpdate(base(account) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw Failure.status(status) }
        var add = base(account)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let result = SecItemAdd(add as CFDictionary, nil)
        guard result == errSecSuccess else { throw Failure.status(result) }
    }

    // Explicit user-authorized unlink may allow system authentication.
    func delete(_ account: String) -> Safety.SecretDeleteResult {
        Self.deletionResult(SecItemDelete(base(account) as CFDictionary))
    }

    static func deletionResult(_ status: OSStatus) -> Safety.SecretDeleteResult {
        if status == errSecSuccess { return Safety.interpretSecretDelete(apiSucceeded: true, notFound: false, detail: "") }
        if status == errSecItemNotFound { return Safety.interpretSecretDelete(apiSucceeded: false, notFound: true, detail: "") }
        let detail: String
        switch status {
        case errSecUserCanceled:
            detail = "已停止同步。已取消刪除鑰匙圈項目，可稍後重試。"
        case errSecAuthFailed:
            detail = "未獲授權刪除鑰匙圈項目，請重新授權後再試。"
        case errSecInteractionNotAllowed:
            detail = "鑰匙圈目前無法存取，請解鎖後再試。"
        case errSecNotAvailable:
            detail = "鑰匙圈服務無法使用，請稍後再試。"
        default:
            detail = "無法刪除登入憑證（\(status)），請稍後再試。"
        }
        return Safety.interpretSecretDelete(apiSucceeded: false, notFound: false, detail: detail)
    }
}

enum PetKeychain {
    typealias Failure = KeychainStore.Failure
    static let service = "local.dereqina3d.hoyolab"
    private static let standard = KeychainStore(service: service)
    static func read(_ account: String) throws -> String { try standard.read(account) }
    static func write(_ account: String, _ value: String) throws { try standard.write(account, value) }
    static func insertIfAbsent(_ account: String, _ value: String) throws { try standard.insertIfAbsent(account, value) }
    static func delete(_ account: String) -> Safety.SecretDeleteResult { standard.delete(account) }
    static func deletionResult(_ status: OSStatus) -> Safety.SecretDeleteResult { KeychainStore.deletionResult(status) }
}

enum ZZZServer: String, CaseIterable {
    case jp = "prod_gf_jp", sg = "prod_gf_sg", us = "prod_gf_us", eu = "prod_gf_eu"
    static let fallback = Self.jp
    static let all = allCases
    var code: String { rawValue }
    var title: String {
        switch self {
        case .jp: return "亞服 Asia"
        case .sg: return "台港澳 TW/HK/MO"
        case .us: return "美服 America"
        case .eu: return "歐服 Europe"
        }
    }
    static func title(for code: String) -> String { Self(rawValue: code)?.title ?? code }
    static func known(_ code: String) -> Bool { Self(rawValue: code) != nil }
    /// 國際服 UID 共 10 碼，前兩碼對應伺服器。
    static func guess(uid: String) -> String? {
        guard uid.count == 10 else { return nil }
        switch uid.prefix(2) {
        case "10": return Self.us.rawValue
        case "13": return Self.jp.rawValue
        case "15": return Self.eu.rawValue
        case "17": return Self.sg.rawValue
        default: return nil
        }
    }
    static func suggested(uid: String, current: String, userPicked: Bool) -> String {
        userPicked ? saved(current) : (guess(uid: uid) ?? saved(current))
    }
    static func saved(_ dropdown: String) -> String { (Self(rawValue: dropdown) ?? fallback).rawValue }
}

struct ZZZNote {
    static func valid(current: Int, max: Int) -> Bool {
        (1...100000).contains(max) && (0...max).contains(current)
    }
    var current: Int
    var max: Int
    var restore: Int?
    var vitality: (Int, Int)?
    var cardSignDone: Bool?
    var videoStore: String?
}

enum ZZZNoteError: LocalizedError {
    case notLoggedIn, notPublic, noRole, badResponse, server(Int), network
    var errorDescription: String? {
        switch self {
        case .notLoggedIn: return "登入憑證無效或已過期，請重新複製 ltuid_v2 與 ltoken_v2。"
        case .notPublic: return "HoYoLAB 的即時便箋未公開，請到 HoYoLAB 戰績頁開啟「實時便箋」。"
        case .noRole: return "找不到這個 UID 的絕區零角色，請確認 UID 與伺服器。"
        case .badResponse: return "回應格式無法解析。"
        case .server(let code): return "HoYoLAB 回傳錯誤（\(code)）。請稍後重試。"
        case .network: return "無法連線到 HoYoLAB，請確認網路後重試。"
        }
    }
}

enum CookieParser {
    /// 允許使用者直接貼上整段 Cookie，自動取出指定欄位。
    static func credentials(id: String, token: String) -> (String, String)? {
        func field(_ text: String, _ name: String) -> String? {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, value.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            if value.contains(";") || value.hasPrefix("ltuid_v2=") || value.hasPrefix("ltoken_v2=") ||
               (!value.hasPrefix("v2") && value.range(of: #"^[A-Za-z0-9_]+=[^=]"#, options: .regularExpression) != nil) {
                let parts = value.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
                let found = parts.filter { $0.hasPrefix(name + "=") }
                guard found.count == 1 else { return nil }
                return String(found[0].dropFirst(name.count+1))
            }
            return value
        }
        // An entire cookie line in the token field must be self-contained.
        // Never silently pair an incomplete paste with the previous account.
        let fromCookie = token.contains(";") ? field(token, HoYoLABZZZ.ltuidAccount) : nil
        if token.contains(";") && fromCookie == nil { return nil }
        guard let uid = fromCookie ?? field(id, HoYoLABZZZ.ltuidAccount),
              !uid.isEmpty, uid.allSatisfy({ $0.isASCII && $0.isNumber }),
              let secret = field(token, HoYoLABZZZ.ltokenAccount), !secret.isEmpty,
              !secret.contains(where: { $0.isWhitespace || $0 == ";" })
        else { return nil }
        return (uid, secret)
    }

}
enum ZZZNoteDecoder {
    static func intValue(_ any: Any?) -> Int? {
        if let n = any as? NSNumber {
            guard CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
            return Int(exactly: n.doubleValue)
        }
        if let s = any as? String { return Int(s) }
        return nil
    }

    static func parse(_ data: Data) throws -> ZZZNote {
        guard data.count <= 1024 * 1024,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ZZZNoteError.badResponse }
        let code = intValue(root["retcode"]) ?? -1
        if code != 0 {
            switch code {
            case -100, 10001, -101: throw ZZZNoteError.notLoggedIn
            case 10102: throw ZZZNoteError.notPublic
            case -10001, 10002, -10002: throw ZZZNoteError.noRole
            default: throw ZZZNoteError.server(code)
            }
        }
        guard let payload = root["data"] as? [String: Any],
              let energy = payload["energy"] as? [String: Any],
              let progress = energy["progress"] as? [String: Any],
              let current = intValue(progress["current"]),
              let maxValue = intValue(progress["max"]), ZZZNote.valid(current: current, max: maxValue) else { throw ZZZNoteError.badResponse }
        var note = ZZZNote(current: current, max: maxValue, restore: intValue(energy["restore"]))
        if let v = payload["vitality"] as? [String: Any], let c = intValue(v["current"]), let m = intValue(v["max"]) {
            note.vitality = (c, m)
        }
        if let sign = payload["card_sign"] as? String { note.cardSignDone = sign == "CardSignDone" }
        if let vhs = payload["vhs_sale"] as? [String: Any], let state = vhs["sale_state"] as? String {
            switch state {
            case "SaleStateDone": note.videoStore = "營收待領取"
            case "SaleStateDoing": note.videoStore = "營業中"
            case "SaleStateNo": note.videoStore = "尚未開店"
            default: note.videoStore = nil
            }
        }
        return note
    }

}
enum ZZZRequestBuilder {
    /// 海外版 DS：t,r,md5("salt=…&t=…&r=…")
    static func ds(now: Date = Date()) -> String {
        let t = Int(now.timeIntervalSince1970)
        let letters = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
        let r = String((0..<6).map { _ in letters.randomElement() ?? "a" })
        let digest = Insecure.MD5.hash(data: Data("salt=6s25p5ox5y14umn1p61aqyyvbvvl3lrt&t=\(t)&r=\(r)".utf8))
        return "\(t),\(r)," + digest.map { String(format: "%02x", $0) }.joined()
    }

    static func noteRequest(roleID: String, server: String, ltuid: String, ltoken: String) -> URLRequest? {
        guard ZZZServer.known(server), !roleID.isEmpty, roleID.allSatisfy({ $0.isASCII && $0.isNumber }),
              let pair = CookieParser.credentials(id: ltuid, token: ltoken), pair.0 == ltuid, pair.1 == ltoken else { return nil }
        var comps = URLComponents(string: HoYoLABZZZ.endpoint)!
        comps.queryItems = [URLQueryItem(name: "server", value: server), URLQueryItem(name: "role_id", value: roleID)]
        guard let url = comps.url else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("ltuid_v2=\(ltuid); ltoken_v2=\(ltoken)", forHTTPHeaderField: "Cookie")
        request.setValue("5", forHTTPHeaderField: "x-rpc-client_type")
        request.setValue("1.5.0", forHTTPHeaderField: "x-rpc-app_version")
        request.setValue("zh-tw", forHTTPHeaderField: "x-rpc-language")
        request.setValue(ds(), forHTTPHeaderField: "DS")
        request.setValue("https://act.hoyolab.com", forHTTPHeaderField: "Origin")
        request.setValue("https://act.hoyolab.com/", forHTTPHeaderField: "Referer")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.httpShouldHandleCookies = false
        return request
    }

}
final class HoYoLABClient {
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
    static let defaultSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    let session: URLSession
    init(session: URLSession = HoYoLABClient.defaultSession) { self.session = session }

    // A form and a linked account can share the session without sharing cancellation.
    func fetch(roleID: String, server: String, ltuid: String, ltoken: String,
                      completion: @escaping (Result<ZZZNote, Error>) -> Void) -> () -> Void {
        guard let request = ZZZRequestBuilder.noteRequest(roleID: roleID, server: server, ltuid: ltuid, ltoken: ltoken) else {
            completion(.failure(ZZZNoteError.badResponse))
            return {}
        }
        let task = session.dataTask(with: request) { data, response, error in
            let result: Result<ZZZNote, Error>
            if let error = error as? URLError, error.code == .cancelled {
                result = .failure(CancellationError())
            } else if error != nil {
                result = .failure(ZZZNoteError.network)
            } else if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                result = .failure(http.statusCode == 401 ? ZZZNoteError.notLoggedIn : ZZZNoteError.server(http.statusCode))
            } else if let data {
                do { result = .success(try ZZZNoteDecoder.parse(data)) } catch { result = .failure(error) }
            } else { result = .failure(ZZZNoteError.badResponse) }
            DispatchQueue.main.async { completion(result) }
        }
        task.resume()
        return { task.cancel() }
    }
}
enum HoYoLABZZZ {
    static let endpoint = "https://sg-act-public-api.hoyolab.com/event/game_record_zzz/api/zzz/note"
    static let ltuidAccount = "ltuid_v2"
    static let ltokenAccount = "ltoken_v2"
    private static let client = HoYoLABClient()
    static var session: URLSession { client.session }
    static func credentials(id: String, token: String) -> (String, String)? { CookieParser.credentials(id: id, token: token) }
    static func parse(_ data: Data) throws -> ZZZNote { try ZZZNoteDecoder.parse(data) }
    static func noteRequest(roleID: String, server: String, ltuid: String, ltoken: String) -> URLRequest? {
        ZZZRequestBuilder.noteRequest(roleID: roleID, server: server, ltuid: ltuid, ltoken: ltoken)
    }
    static func fetch(roleID: String, server: String, ltuid: String, ltoken: String,
                      completion: @escaping (Result<ZZZNote, Error>) -> Void) -> () -> Void {
        client.fetch(roleID: roleID, server: server, ltuid: ltuid, ltoken: ltoken, completion: completion)
    }
}
