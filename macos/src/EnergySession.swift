import Foundation
import Security

struct EnergySnapshot: Codable {
    let role: String
    let server: String
    let current: Int
    let max: Int
    let restore: Int?
    let fetchedAt: Date

    static func valid(current: Int, max: Int) -> Bool {
        ZZZNote.valid(current: current, max: max)
    }

    struct Live {
        let current: Int
        let max: Int
        let secondsToFull: Int?
    }

    func live(at now: Date) -> Live {
        if current >= max { return Live(current: max, max: max, secondsToFull: 0) }
        // One point per 360 s. The first point can be part-way through its cycle.
        let secondsPerPoint = Polish.energyMinutesPerPoint * 60
        let total = (max - current) * secondsPerPoint
        guard let restore, restore > total - secondsPerPoint, restore <= total else {
            return Live(current: current, max: max, secondsToFull: nil)
        }
        let elapsed = Int(Swift.min(Double(restore), Swift.max(0, now.timeIntervalSince(fetchedAt))))
        let left = restore - elapsed
        return Live(current: max - (left + secondsPerPoint - 1) / secondsPerPoint, max: max, secondsToFull: left)
    }
}

private struct EnergySnapshotCache {
    static let key = "pet.hoyolab.snapshot.v2"
    let defaults: UserDefaults
    func read(role: String, server: String) -> EnergySnapshot? {
        guard let bytes = defaults.data(forKey: Self.key),
              let saved = try? JSONDecoder().decode(EnergySnapshot.self, from: bytes),
              saved.role == role, saved.server == server,
              EnergySnapshot.valid(current: saved.current, max: saved.max) else { return nil }
        return saved
    }
    func save(_ snapshot: EnergySnapshot) {
        defaults.set(try? JSONEncoder().encode(snapshot), forKey: Self.key)
    }
    func clear() { defaults.removeObject(forKey: Self.key) }
}

private struct FullNotifier {
    private var wasFull: Bool?
    mutating func seed(_ snapshot: EnergySnapshot?) {
        wasFull = snapshot.map { $0.current >= $0.max }
    }
    mutating func consume(snapshot: EnergySnapshot, freshness: Polish.EnergyFreshness, visible: Bool, at now: Date) -> Int? {
        let live = snapshot.live(at: now)
        if live.current < live.max { wasFull = false; return nil }
        if wasFull == nil { wasFull = snapshot.current >= snapshot.max; return nil }
        guard wasFull == false, visible,
              Polish.mayAnnounceFull(snapshotCurrent: snapshot.current, snapshotMax: snapshot.max,
                                     liveCurrent: live.current, freshness: freshness,
                                     alreadyAnnounced: false) else { return nil }
        wasFull = true
        return live.max
    }
}

private struct EnergySyncController {
    private enum Request {
        case idle
        case fetching(ticket: UUID, manual: Bool, cancel: (() -> Void)?)
    }
    private var request = Request.idle
    var nextPoll = Date.distantPast
    var fetching: Bool { if case .fetching = request { return true }; return false }
    var manual: Bool {
        if case .fetching(_, let manual, _) = request { return manual }
        return false
    }
    mutating func begin(manual: Bool, now: Date) -> UUID {
        let ticket = UUID()
        request = .fetching(ticket: ticket, manual: manual, cancel: nil)
        nextPoll = now.addingTimeInterval(600)
        return ticket
    }
    func matches(_ ticket: UUID) -> Bool {
        if case .fetching(let active, _, _) = request { return ticket == active }
        return false
    }
    mutating func installCancellation(_ callback: @escaping () -> Void, ticket: UUID) {
        guard case .fetching(let active, let manual, _) = request, active == ticket else { return }
        request = .fetching(ticket: ticket, manual: manual, cancel: callback)
    }
    @discardableResult mutating func finish(_ ticket: UUID) -> Bool {
        guard matches(ticket) else { return false }
        request = .idle
        return true
    }
    mutating func cancel() -> (() -> Void)? {
        guard case .fetching(_, _, let cancel) = request else { return nil }
        request = .idle
        nextPoll = .distantPast
        return cancel
    }
}

private struct EnergyCredentials: Codable, Equatable {
    let role, server, id, token: String
}

private struct CredentialVault {
    static let account = "session.v1"
    private static let formatKey = "pet.hoyolab.combined"
    private static let recoverySlotsKey = "pet.hoyolab.recoverySlots"
    private static let activeSlotKey = "pet.hoyolab.activeSlot"
    private static let legacyConsent = "pet.hoyolab.legacyApproved"
    private static let cleanupKey = "pet.hoyolab.cleanup"
    let defaults: UserDefaults
    let store: EnergySession.Store

    var combined: Bool { defaults.bool(forKey: Self.formatKey) }
    var requiresLegacyConsent: Bool { !combined && !defaults.bool(forKey: Self.legacyConsent) }
    var needsCleanup: Bool { defaults.bool(forKey: Self.cleanupKey) }
    func clearLegacyConsent() { defaults.removeObject(forKey: Self.legacyConsent) }
    func markCombined() { defaults.set(true, forKey: Self.formatKey) }
    func beginCleanup() { defaults.set(true, forKey: Self.cleanupKey) }
    private var slots: [String] {
        (defaults.stringArray(forKey: Self.recoverySlotsKey) ?? []).filter { UUID(uuidString: $0) != nil }
    }
    private func account(for slot: String) -> String { Self.account + "." + slot }
    private var activeAccount: String {
        guard let slot = defaults.string(forKey: Self.activeSlotKey), slots.contains(slot) else { return Self.account }
        return account(for: slot)
    }
    private func encode(_ pair: EnergyCredentials) throws -> String {
        String(decoding: try JSONEncoder().encode(pair), as: UTF8.self)
    }
    func write(_ pair: EnergyCredentials) throws { try store.write(Self.account, encode(pair)) }
    private func insertAndVerify(_ pair: EnergyCredentials, key: String) throws {
        try store.insertIfAbsent(key, encode(pair))
        let saved = try store.read(key)
        guard try JSONDecoder().decode(EnergyCredentials.self, from: Data(saved.utf8)) == pair else {
            throw PetKeychain.Failure.invalid
        }
    }
    func recover(_ pair: EnergyCredentials) throws {
        let slot = UUID().uuidString
        // Record the random slot before writing: interrupted recovery remains unlinkable.
        defaults.set(slots + [slot], forKey: Self.recoverySlotsKey)
        try insertAndVerify(pair, key: account(for: slot))
        defaults.set(slot, forKey: Self.activeSlotKey)
        markCombined()
        clearLegacyConsent()
    }
    func migrate(_ pair: EnergyCredentials) throws {
        defaults.set(true, forKey: Self.legacyConsent)
        try insertAndVerify(pair, key: Self.account)
        markCombined()
        clearLegacyConsent()
    }

    func load(role: String, server: String, manual: Bool) throws -> EnergyCredentials {
        let pair: EnergyCredentials
        if combined {
            let raw = try store.read(activeAccount)
            guard let saved = try? JSONDecoder().decode(EnergyCredentials.self, from: Data(raw.utf8)),
                  saved.role == role, saved.server == server else { throw PetKeychain.Failure.invalid }
            pair = saved
        } else {
            guard manual || !requiresLegacyConsent else { throw PetKeychain.Failure.status(errSecInteractionNotAllowed) }
            pair = EnergyCredentials(role: role, server: server, id: try store.read(HoYoLABZZZ.ltuidAccount),
                                     token: try store.read(HoYoLABZZZ.ltokenAccount))
        }
        guard let checked = HoYoLABZZZ.credentials(id: pair.id, token: pair.token),
              checked.0 == pair.id, checked.1 == pair.token else { throw PetKeychain.Failure.invalid }
        return pair
    }
    func finishCleanup() -> Safety.SecretDeleteResult {
        for key in slots.map({ account(for: $0) }) + [Self.account, HoYoLABZZZ.ltokenAccount, HoYoLABZZZ.ltuidAccount] {
            let result = store.remove(key)
            if !result.ok { return result }
        }
        defaults.removeObject(forKey: Self.activeSlotKey)
        defaults.removeObject(forKey: Self.recoverySlotsKey)
        defaults.removeObject(forKey: Self.cleanupKey)
        return Safety.SecretDeleteResult()
    }
}

// Accessed on the main thread. A new generation invalidates even same-role relinks.
final class EnergySession {
    struct Store {
        var read = PetKeychain.read
        var write = PetKeychain.write
        var insertIfAbsent: (String, String) throws -> Void = { _, _ in throw PetKeychain.Failure.invalid }
        var remove: (String) -> Safety.SecretDeleteResult = { PetKeychain.delete($0) }
    }
    static let account = CredentialVault.account
    private static let pauseKey = "pet.hoyolab.paused"
    enum Pause: String { case keychain, expired, legacy, missingCredentials }
    var requiresRelink: Bool { pause == .expired || pause == .missingCredentials }
    private(set) var pause: Pause?
    enum Account { case none, temporary, permanent }
    private struct Profile { let role, server: String }
    private enum AccountRecord {
        case none, cleanupPending
        case temporary(Profile, cached: EnergyCredentials?)
        case permanent(Profile, cached: EnergyCredentials?)
    }
    private var accountRecord = AccountRecord.none
    var accountState: Account {
        switch accountRecord {
        case .none, .cleanupPending: return .none
        case .temporary: return .temporary
        case .permanent: return .permanent
        }
    }
    private var profile: Profile? {
        switch accountRecord {
        case .temporary(let profile, _), .permanent(let profile, _): return profile
        default: return nil
        }
    }
    var temporary: Bool { accountState == .temporary }
    var linked: Bool { accountState != .none }
    var unlinkTitle: String { "解除目前帳號 \(maskedRole)…" }
    var accountLabel: String { "\(temporary ? "僅本次" : "永久連動") · UID \(maskedRole) · \(ZZZServer.title(for: server))" }
    private static let offlineKey = "pet.hoyolab.offline"
    private static let hiddenKey = "pet.hoyolab.pauseWhenHidden"
    private(set) var offline: Bool
    private(set) var pauseWhenHidden: Bool
    private var hidden = false
    var backgroundAllowed: Bool { !offline && !(hidden && pauseWhenHidden) }
    var canRefresh: Bool { linked && !offline && !fetching && !requiresRelink && !needsCleanup }
    var canRecover: Bool { canRefresh && accountState == .permanent && pause == .keychain }
    var canLink: Bool { !linked && !needsCleanup && !offline }
    private var verification: UUID?
    private var cancelVerification: (() -> Void)?
    private var verificationCompletion: ((Result<ZZZNote, Error>) -> Void)?
    private var credentials: EnergyCredentials? {
        get {
            switch accountRecord {
            case .temporary(_, let cached), .permanent(_, let cached): return cached
            default: return nil
            }
        }
        set {
            switch accountRecord {
            case .temporary(let profile, _): accountRecord = .temporary(profile, cached: newValue)
            case .permanent(let profile, _): accountRecord = .permanent(profile, cached: newValue)
            default: break
            }
        }
    }
    var needsCleanup: Bool { vault.needsCleanup }
    var retryTitle: String {
        switch pause {
        case .expired, .missingCredentials: return "請先解除目前帳號再連動"
        case .legacy: return "讀取舊版連動資料…"
        case .keychain: return "重試或重新驗證…"
        case nil: return "立即重新整理"
        }
    }
    typealias Fetch = (String, String, String, String, @escaping (Result<ZZZNote, Error>) -> Void) -> () -> Void
    private let defaults: UserDefaults
    private let vault: CredentialVault
    private let fetch: Fetch
    private let clock: () -> Date
    private var sync = EnergySyncController()
    private var notifier = FullNotifier()
    private var cache: EnergySnapshotCache { EnergySnapshotCache(defaults: defaults) }
    var role: String { profile?.role ?? "" }
    var server: String { profile?.server ?? ZZZServer.fallback.rawValue }
    private(set) var snapshot: EnergySnapshot?
    private(set) var vitality: (Int, Int)?
    private(set) var cardSign: Bool?
    private(set) var videoStore: String?
    private(set) var syncError: String?
    private(set) var warning: String?
    var error: String? { syncError ?? warning }
    var fetching: Bool { sync.fetching }
    var updated: (() -> Void)?
    var maskedRole: String { Safety.maskUID(role) }

    init(defaults: UserDefaults = PetRuntime.defaults, store: Store = Store(insertIfAbsent: PetKeychain.insertIfAbsent), fetch: @escaping Fetch = HoYoLABZZZ.fetch, now: @escaping () -> Date = { PetRuntime.now() }) {
        self.defaults = defaults
        self.vault = CredentialVault(defaults: defaults, store: store)
        self.fetch = fetch
        self.clock = now
        let role = defaults.string(forKey: "pet.hoyolab.role") ?? ""
        let server = defaults.string(forKey: "pet.hoyolab.server") ?? ZZZServer.fallback.rawValue
        offline = defaults.bool(forKey: Self.offlineKey)
        pauseWhenHidden = defaults.object(forKey: Self.hiddenKey) as? Bool ?? true
        if !needsCleanup && defaults.bool(forKey: "pet.hoyolab.enabled") && !role.isEmpty {
            accountRecord = .permanent(Profile(role: role, server: server), cached: nil)
        } else if needsCleanup { accountRecord = .cleanupPending }
        if linked {
            if let value = defaults.string(forKey: Self.pauseKey), let reason = Pause(rawValue: value) {
                pause = reason
                switch reason {
                case .expired: syncError = ZZZNoteError.notLoggedIn.localizedDescription
                case .missingCredentials: syncError = "找不到可用的連動資料，請重新連動 HoYoLAB。"
                case .keychain, .legacy: syncError = "同步已暫停，請重試或重新驗證。"
                }
            } else if vault.requiresLegacyConsent {
                pause = .legacy
                syncError = "請選「讀取舊版連動資料…」繼續。"
            }
        }
        if linked {
            snapshot = cache.read(role: role, server: server)
            notifier.seed(snapshot)
        }
    }

    private func cancelSync() {
        let cancel = sync.cancel()
        cancel?()
    }

    private func stopVerification() {
        verification = nil
        let cancel = cancelVerification
        cancelVerification = nil
        let completion = verificationCompletion
        verificationCompletion = nil
        cancel?()
        completion?(.failure(CancellationError()))
    }

    func setOffline(_ enabled: Bool) {
        guard offline != enabled else { return }
        offline = enabled
        defer { updated?() }
        defaults.set(enabled, forKey: Self.offlineKey)
        if enabled {
            stopVerification()
            cancelSync()
        }
    }

    func setPauseWhenHidden(_ enabled: Bool) {
        pauseWhenHidden = enabled
        defaults.set(enabled, forKey: Self.hiddenKey)
        setHidden(hidden)
    }

    func setHidden(_ value: Bool) {
        hidden = value
        if !backgroundAllowed && fetching && !sync.manual { cancelSync() }
    }

    private func reset() {
        stopVerification()
        cancelSync()
        sync.nextPoll = .distantPast
        credentials = nil
        pause = nil
        accountRecord = vault.needsCleanup ? .cleanupPending : .none
        snapshot = nil
        notifier.seed(nil)
        syncError = nil
        warning = nil
        vitality = nil
        cardSign = nil
        videoStore = nil
        defaults.removeObject(forKey: Self.pauseKey)
        vault.clearLegacyConsent()
        cache.clear()
        // Never migrate unscoped values from earlier versions.
        for key in ["current", "max", "restore", "fetchedAt"] {
            defaults.removeObject(forKey: "pet.hoyolab." + key)
        }
    }

    private func canVerify(_ role: String, _ server: String, recovering: Bool) -> Bool {
        recovering ? (canRecover && self.role == role && self.server == server) : canLink
    }

    func verify(role: String, server: String, id: String, token: String, recovering: Bool = false,
                completion: @escaping (Result<ZZZNote, Error>) -> Void) -> () -> Void {
        guard canVerify(role, server, recovering: recovering), verification == nil else {
            completion(.failure(ZZZNoteError.network))
            return {}
        }
        let ticket = UUID()
        verification = ticket
        verificationCompletion = completion
        let cancel = fetch(role, server, id, token) { [weak self] result in
            guard let self, self.verification == ticket else { return }
            self.verification = nil
            self.cancelVerification = nil
            self.verificationCompletion = nil
            guard self.canVerify(role, server, recovering: recovering) else {
                completion(.failure(CancellationError()))
                return
            }
            if case .success(let note) = result, !EnergySnapshot.valid(current: note.current, max: note.max) {
                completion(.failure(ZZZNoteError.badResponse))
            } else {
                completion(result)
            }
        }
        if verification == ticket { cancelVerification = cancel }
        return { [weak self] in
            if self?.verification == ticket { self?.stopVerification() }
        }
    }

    var confirmedFull: Bool { confirmedFull(at: clock()) }

    private func confirmedFull(at now: Date) -> Bool { presenter.confirmedFull(at: now) }

    // The form calls this only after a successful verification. One item prevents
    // mixed account/token pairs if Keychain denies the write or the app exits.
    func link(role: String, server: String, id: String, token: String, verified: ZZZNote? = nil, remember: Bool = true) throws {
        guard canLink, verification == nil, !role.isEmpty, !server.isEmpty,
              let (uid, secret) = HoYoLABZZZ.credentials(id: id, token: token) else { throw PetKeychain.Failure.invalid }
        if let verified, !EnergySnapshot.valid(current: verified.current, max: verified.max) { throw ZZZNoteError.badResponse }
        let pair = EnergyCredentials(role: role, server: ZZZServer.saved(server), id: uid, token: secret)
        if remember {
            try vault.write(pair)
        }
        reset()
        let profile = Profile(role: role, server: pair.server)
        accountRecord = remember ? .permanent(profile, cached: pair) : .temporary(profile, cached: pair)
        if remember {
            defaults.set(role, forKey: "pet.hoyolab.role")
            defaults.set(self.server, forKey: "pet.hoyolab.server")
            vault.markCombined()
            defaults.set(true, forKey: "pet.hoyolab.enabled")
        }
        if let verified {
            accept(verified)
            notifier.seed(snapshot)
            sync.nextPoll = clock().addingTimeInterval(600)
        }
        updated?()
    }

    // Called only by the successful verification callback for the locked UID
    // and server. Never overwrite an inaccessible item or retry it interactively.
    func recover(role: String, server: String, id: String, token: String, verified: ZZZNote) throws {
        guard canVerify(role, server, recovering: true), verification == nil,
              let (uid, secret) = HoYoLABZZZ.credentials(id: id, token: token) else {
            throw PetKeychain.Failure.invalid
        }
        guard EnergySnapshot.valid(current: verified.current, max: verified.max) else { throw ZZZNoteError.badResponse }
        let pair = EnergyCredentials(role: role, server: server, id: uid, token: secret)
        try vault.recover(pair)
        credentials = pair
        accept(verified)
        sync.nextPoll = clock().addingTimeInterval(600)
        updated?()
    }

    @discardableResult
    func unlink() -> Safety.SecretDeleteResult {
        defer { updated?() }
        let clearKeychain = accountState == .permanent || needsCleanup
        // Persist the barrier before removing any part of the saved account.
        if clearKeychain { vault.beginCleanup() }
        reset()
        for key in ["enabled", "role", "server", "combined"] { defaults.removeObject(forKey: "pet.hoyolab." + key) }
        guard clearKeychain else { return Safety.SecretDeleteResult() }
        let result = vault.finishCleanup()
        if result.ok { accountRecord = .none }
        else { syncError = "鑰匙圈待清理。" + result.error }
        return result
    }

    private func loadCredentials(manual: Bool) throws -> EnergyCredentials {
        if let credentials { return credentials }
        let pair = try vault.load(role: role, server: server, manual: manual)
        credentials = pair
        return pair
    }

    private func suspend(_ reason: Pause, _ message: String) {
        credentials = nil
        pause = reason
        if !temporary { defaults.set(reason.rawValue, forKey: Self.pauseKey) }
        syncError = message
    }

    // Run only after the server accepts this account. Keep both legacy items
    // for rollback. A failed migration must not discard the live session.
    private func migrateLegacyCredentials() {
        guard !vault.combined, let credentials else { return }
        do {
            try vault.migrate(credentials)
            warning = nil
        } catch {
            warning = "同步成功，未能驗證合併憑證。舊資料已保留，重開後可能需要授權。"
        }
    }

    private func accept(_ note: ZZZNote) {
        guard EnergySnapshot.valid(current: note.current, max: note.max) else {
            syncError = ZZZNoteError.badResponse.localizedDescription
            return
        }
        syncError = nil
        pause = nil
        if !temporary { defaults.removeObject(forKey: Self.pauseKey) }
        let value = EnergySnapshot(role: role, server: server, current: note.current,
                                   max: note.max, restore: note.restore, fetchedAt: clock())
        snapshot = value
        vitality = note.vitality
        cardSign = note.cardSignDone
        videoStore = note.videoStore
        if !temporary {
            migrateLegacyCredentials()
            cache.save(value)
        }
    }

    // A manual retry can recheck the same item silently. Timers cannot
    // dismiss a pause. No refresh path can request a system password.
    func refresh(force: Bool = false, userInitiated: Bool = false) {
        guard canRefresh, verification == nil, pause == nil || userInitiated, userInitiated || backgroundAllowed,
              force || userInitiated || clock() >= sync.nextPoll else { return }
        let ticket = sync.begin(manual: userInitiated, now: clock())
        let pair: EnergyCredentials
        do {
            pair = try loadCredentials(manual: userInitiated)
        } catch {
            guard sync.finish(ticket) else { return }
            switch error {
            case PetKeychain.Failure.invalid, PetKeychain.Failure.status(errSecItemNotFound):
                suspend(.missingCredentials, error.localizedDescription)
            default:
                suspend(.keychain, "無法讀取已儲存的連動資料，請重試或重新驗證。")
            }
            updated?()
            return
        }
        guard sync.matches(ticket), !offline else { return }
        pause = nil
        if !temporary { defaults.removeObject(forKey: Self.pauseKey) }
        syncError = nil
        let cancel = fetch(role, server, pair.id, pair.token) { [weak self] result in
            guard let self, self.linked, self.sync.finish(ticket) else { return }
            switch result {
            case .success(let note): self.accept(note)
            case .failure(let error):
                if case ZZZNoteError.notLoggedIn = error { self.suspend(.expired, error.localizedDescription) }
                else { self.syncError = (error as? ZZZNoteError ?? .network).localizedDescription }
            }
            self.updated?()
        }
        sync.installCancellation(cancel, ticket: ticket)
    }

    private var presenter: EnergyPresenter {
        EnergyPresenter(linked: linked, temporary: temporary, offline: offline, fetching: fetching,
                        needsCleanup: needsCleanup, pause: pause, snapshot: snapshot,
                        syncError: syncError, warning: warning)
    }

    func freshness(at now: Date? = nil) -> Polish.EnergyFreshness { presenter.freshness(at: now ?? clock()) }
    func freshnessLine(at now: Date? = nil, compact: Bool = false) -> String {
        presenter.freshnessLine(at: now ?? clock(), compact: compact)
    }
    func statusLine(at now: Date? = nil, compact: Bool = false) -> String {
        presenter.statusLine(at: now ?? clock(), compact: compact)
    }

    func consumeFullNotice(visible: Bool, at suppliedNow: Date? = nil) -> Int? {
        guard linked, !offline, !fetching, syncError == nil, pause == nil, let snapshot else { return nil }
        let now = suppliedNow ?? clock()
        return notifier.consume(snapshot: snapshot, freshness: freshness(at: now), visible: visible, at: now)
    }
}

private struct EnergyPresenter {
    let linked, temporary, offline, fetching, needsCleanup: Bool
    let pause: EnergySession.Pause?
    let snapshot: EnergySnapshot?
    let syncError, warning: String?
    var error: String? { syncError ?? warning }
    var requiresRelink: Bool { pause == .expired || pause == .missingCredentials }

    func confirmedFull(at now: Date) -> Bool {
        guard linked, !offline, !fetching, syncError == nil, pause == nil, let value = snapshot,
              value.current >= value.max else { return false }
        return [.synced, .estimating].contains(freshness(at: now))
    }

    func freshness(at now: Date) -> Polish.EnergyFreshness {
        if offline { return .offline }
        let auth = pause == .expired
        let offline = syncError != nil && !auth
        return Polish.classifyFreshness(linked: linked, fetching: fetching, hasSnapshot: snapshot != nil,
                                        authExpired: auth, offline: offline,
                                        fetchedAt: snapshot?.fetchedAt.timeIntervalSince1970 ?? 0,
                                        now: now.timeIntervalSince1970)
    }

    func freshnessLine(at now: Date, compact: Bool = false) -> String {
        if offline { return compact ? "完全離線" : Polish.freshnessText(.offline, fetchedAt: snapshot?.fetchedAt, now: now) }
        if requiresRelink { return "請先解除目前帳號再連動" }
        if pause == .keychain || pause == .legacy { return "同步已暫停" }
        let kind = freshness(at: now)
        if compact { return Polish.freshnessLabel(kind) }
        return Polish.freshnessText(kind, fetchedAt: snapshot?.fetchedAt, now: now)
    }

    private static func durationText(_ seconds: Int) -> String {
        let mins = max(1, (seconds + 59) / 60)
        let h = mins / 60, m = mins % 60
        if h > 0 { return m > 0 ? "\(h) 小時 \(m) 分" : "\(h) 小時" }
        return "\(m) 分"
    }

    func statusLine(at now: Date, compact: Bool = false) -> String {
        guard linked else {
            if needsCleanup { return "已停止同步，鑰匙圈待清理。請重試清除。" }
            return offline ? "完全離線 · 尚未連動" : "尚未連動 HoYoLAB"
        }
        guard let live = snapshot?.live(at: now) else {
            if offline { return "完全離線 · 尚未取得電量" }
            return fetching ? "正在讀取 HoYoLAB…" : (error ?? "尚未取得電量")
        }
        let percent = compact ? "" : "（\(100 * live.current / live.max)%）"
        let value = (temporary ? "本次 · " : "") + "電量 \(live.current)/\(live.max)\(percent) · "
        let fresh = freshnessLine(at: now, compact: compact)
        if confirmedFull(at: now) {
            return value + "已回滿 · " + fresh
        }
        if live.current >= live.max { return value + "推算已滿，待同步確認 · " + fresh }
        guard let left = live.secondsToFull else { return value + "回滿時間未知 · " + fresh }
        let estimate = value + "約 \(Self.durationText(left))後滿"
        if compact { return estimate + " · " + fresh }
        let fullAt = now.addingTimeInterval(Double(left))
        let style: DateFormatter.Style = Calendar.current.isDate(fullAt, inSameDayAs: now) ? .none : .short
        let clock = DateFormatter.localizedString(from: fullAt, dateStyle: style, timeStyle: .short)
        return estimate + "（\(clock)） · " + fresh
    }

}
