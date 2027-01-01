import Foundation

final class ClipCache {
    struct Policy {
        var limit = 6
        var gait: Set<String> = []
        var maximum: Int { max(limit, gait.count) }
    }

    private let policy: Policy
    private let snapshots: [String: ClipSnapshot]
    private let decode: (ClipSnapshot) throws -> LoadedClip
    private let lock = NSLock()
    // Per-clip locks let an interactive request inherit or take over queued work
    // without waiting behind other clips on the serial prefetch queue.
    private let producers: [String: NSLock]
    let idle: LoadedClip
    var maximum: Int { policy.maximum }
    private let prefetchQueue = DispatchQueue(label: "local.dereqina.pet3d.prefetch", qos: .userInitiated)
    private var cache = [String: LoadedClip]()
    private var lruOrder = [String]()
    private var pinnedIDs: Set<String> = ["idle"]
    private var failed = Set<String>()

    init(library: ClipLibrary, policy: Policy, decoder: @escaping (ClipSnapshot) throws -> LoadedClip = { try $0.decode() }) throws {
        self.policy = policy
        snapshots = library.snapshots
        producers = library.snapshots.mapValues { _ in NSLock() }
        decode = decoder
        guard let first = snapshots["idle"] else { throw PackIssue("缺少待機片段") }
        idle = try decoder(first)
        cache["idle"] = idle
        lruOrder = ["idle"]
    }

    var cachedClipCount: Int {
        lock.lock(); defer { lock.unlock() }
        return cache.count
    }

    private func touchLocked(_ id: String) {
        if let idx = lruOrder.firstIndex(of: id) { lruOrder.remove(at: idx) }
        lruOrder.append(id)
    }

    private func evictIfNeededLocked() {
        while cache.count > policy.limit {
            if cache.keys.allSatisfy(policy.gait.contains) {
                break
            }
            guard let victim = lruOrder.first(where: { !pinnedIDs.contains($0) }) else { break }
            cache.removeValue(forKey: victim)
            if let idx = lruOrder.firstIndex(of: victim) { lruOrder.remove(at: idx) }
        }
    }

    func setActiveClip(_ id: String) {
        lock.lock()
        pinnedIDs = ["idle", id]
        evictIfNeededLocked()
        lock.unlock()
    }

    // Each clip has at most one producer. A cold prefetch does not block a hit
    // for a different clip or the playback timer.
    private var loading = Set<String>()
    private var scheduled = Set<String>()
    private var generation = 0

    func lookup(_ id: String) -> LoadedClip? {
        fetch(id, background: nil)
    }

    private func fetch(_ id: String, background: Int?) -> LoadedClip? {
        guard let producer = producers[id] else { return nil }
        producer.lock()
        defer { producer.unlock() }
        lock.lock()
        if let ticket = background {
            guard ticket == generation else { lock.unlock(); return nil }
            scheduled.remove(id)
        }
        if let hit = cache[id] {
            if lruOrder.last != id { touchLocked(id) }
            lock.unlock()
            return hit
        }
        guard !failed.contains(id), let item = snapshots[id] else {
            lock.unlock()
            return nil
        }
        loading.insert(id)
        lock.unlock()
        let decoded = autoreleasepool { try? decode(item) }
        lock.lock()
        defer { loading.remove(id); lock.unlock() }
        guard let decoded else { failed.insert(id); return nil }
        if background == nil || background == generation || pinnedIDs.contains(id) {
            cache[id] = decoded
            touchLocked(id)
            evictIfNeededLocked()
        }
        return decoded
    }

    func prefetch(_ id: String) {
        lock.lock()
        let enqueue = snapshots[id] != nil && cache[id] == nil && !failed.contains(id)
            && !loading.contains(id) && scheduled.insert(id).inserted
        let ticket = generation
        lock.unlock()
        if enqueue { prefetchQueue.async { [weak self] in _ = self?.fetch(id, background: ticket) } }
    }

    func trimCache() {
        lock.lock()
        generation &+= 1
        scheduled.removeAll()
        lruOrder.removeAll { !pinnedIDs.contains($0) }
        cache = cache.filter { pinnedIDs.contains($0.key) }
        lock.unlock()
    }
}
