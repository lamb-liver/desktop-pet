import AppKit
import Darwin

// Deployment --self-test runs the same executable, but never reads or
// migrates the player's normal settings or installed-pack catalog.
private enum SelfTestIsolation {
    static var domain: String?
    static var support: URL?
    static func begin() {
        let token = UUID().uuidString
        let name = "local.dereqina.selftest." + token
        guard let isolated = UserDefaults(suiteName: name) else { fatalError("Cannot isolate self-test preferences") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("desktop-pet-selftest-" + token, isDirectory: true)
        domain = name; support = root
        PetRuntime.defaults = isolated
        CharacterPackCatalog.supportRootOverride = root
        CharacterPackCatalog.packsRootOverride = root.appendingPathComponent("packs", isDirectory: true)
        atexit { SelfTestIsolation.finish() }
        print("PASS isolated self-test preferences and support root")
    }
    static func finish() {
        if let domain { PetRuntime.defaults.removePersistentDomain(forName: domain) }
        if let support, FileManager.default.fileExists(atPath: support.path) { try? FileManager.default.removeItem(at: support) }
    }
}

setbuf(stdout, nil)
if CommandLine.arguments.contains("--self-test") { SelfTestIsolation.begin() }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let companion = Companion3D()
app.delegate = companion

if !companion.testing, let id = Bundle.main.bundleIdentifier {
    // Subscribe before claiming ownership so a simultaneous launch can always
    // request recovery, even before the first run loop or the pack is ready.
    let center = DistributedNotificationCenter.default()
    let recover = Notification.Name(id + ".recover")
    center.addObserver(companion, selector: #selector(Companion3D.handleRelaunchRecovery),
                       name: recover, object: id, suspensionBehavior: .deliverImmediately)

    // Per-user, independent of the app's path. Keep the descriptor until exit.
    // Never unlink the locked file: another launch must see the same inode.
    let path = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(id + ".lock").path
    let fd = open(path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_EXLOCK | O_NONBLOCK, 0o600)
    if fd == -1 && errno != EWOULDBLOCK {
        perror("無法取得桌寵啟動鎖")
        exit(1)
    }
    // Builds before 32 don't take the lock. Ignore other contenders still
    // starting up, otherwise simultaneous launches could all decide to exit.
    if fd == -1 || NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: {
        $0.processIdentifier != getpid() && $0.isFinishedLaunching && !$0.isTerminated
    }) {
        center.removeObserver(companion)
        center.postNotificationName(recover, object: id, userInfo: nil, deliverImmediately: true)
        exit(0)
    }
}
app.run()
