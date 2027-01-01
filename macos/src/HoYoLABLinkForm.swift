import AppKit
import Security

private final class HoYoLABServerBinder: NSObject, NSTextFieldDelegate {
    weak var uid: NSTextField?
    weak var server: NSPopUpButton?
    private var userPicked = false
    init(uid: NSTextField, server: NSPopUpButton) {
        self.uid = uid
        self.server = server
    }
    func applyGuess() {
        guard !userPicked, let uid, let server else { return }
        let role = uid.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = (server.selectedItem?.representedObject as? String) ?? ZZZServer.fallback.rawValue
        let suggested = ZZZServer.guess(uid: role) ?? ZZZServer.saved(current)
        if let idx = ZZZServer.all.firstIndex(where: { $0.code == suggested }) { server.selectItem(at: idx) }
    }
    func controlTextDidChange(_ obj: Notification) { applyGuess() }
    @objc func serverChanged(_ sender: NSPopUpButton) { userPicked = true }
}

private enum LinkMode { case new, recover }

private struct LinkInput {
    let role, server, id, token: String
    init?(role: String, server: String, id: String, token: String) {
        let uid = role.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !uid.isEmpty, uid.allSatisfy({ $0.isASCII && $0.isNumber }),
              let (finalID, secret) = HoYoLABZZZ.credentials(id: id, token: token) else { return nil }
        self.role = uid; self.server = ZZZServer.saved(server); self.id = finalID; self.token = secret
    }
}

private enum LinkMessages {
    static func error(_ error: Error, recovering: Bool) -> String {
        switch error {
        case is CancellationError: return "驗證已取消。請確認連動和離線設定後再試。"
        case _ where recovering && !(error is ZZZNoteError):
            return "未能儲存並核對新憑證。原連動資料已保留，請稍後再試。"
        case PetKeychain.Failure.status(errSecUserCanceled):
            return "HoYoLAB 驗證成功。已取消儲存，可勾選「僅本次連動」。"
        case PetKeychain.Failure.status(errSecAuthFailed), PetKeychain.Failure.status(errSecInteractionNotAllowed):
            return "HoYoLAB 驗證成功。Mac 鑰匙圈未授權，可勾選「僅本次連動」。"
        case is PetKeychain.Failure:
            return "HoYoLAB 驗證成功，鑰匙圈未儲存。可勾選「僅本次連動」。"
        default: return (error as? ZZZNoteError ?? .network).localizedDescription
        }
    }
}

protocol EnergyLinking: AnyObject {
    var canLink: Bool { get }
    var canRecover: Bool { get }
    var role: String { get }
    var server: String { get }
    var maskedRole: String { get }
    func verify(role: String, server: String, id: String, token: String, recovering: Bool,
                completion: @escaping (Result<ZZZNote, Error>) -> Void) -> () -> Void
    func recover(role: String, server: String, id: String, token: String, verified: ZZZNote) throws
    func link(role: String, server: String, id: String, token: String, verified: ZZZNote?, remember: Bool) throws
}
extension EnergySession: EnergyLinking {}

private final class LinkController: NSObject {
    var submit: ((NSButton) -> Void)?
    @objc func clicked(_ button: NSButton) { submit?(button) }
}

// Only a saved link should start background sync. Testing or cancelling leaves it untouched.
func runHoYoLABLinkForm(_ energy: any EnergyLinking, recovering: Bool = false) -> Bool {
    let mode: LinkMode = recovering ? .recover : .new
    guard (recovering ? energy.canRecover : energy.canLink) else { return false }
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = "連動 HoYoLAB 即時電量"
    alert.informativeText = """
    這是非官方工具，連動可能涉及服務條款與帳號風險。也可改用手動電量估算。請勿輸入密碼。

    「測試連線」和「驗證並連動」都會將 UID、伺服器及 Cookie 憑證 ltuid_v2、ltoken_v2 傳給 HoYoLAB（sg-act-public-api.hoyolab.com）。取消無法撤回已送出的資料。

    測試不儲存。連動成功後，憑證存入鑰匙圈，角色資料與電量存入本機偏好。勾選「僅本次連動」只在記憶體保留資料，退出後即解除。
    """
    if recovering {
        alert.messageText = "重新驗證 HoYoLAB 連動"
        alert.informativeText = """
        無法讀取原憑證。請確認 Mac 已解鎖，或填入同一帳號的兩個 Cookie。請勿輸入 Mac 或遊戲密碼。

        這是非官方工具，連動涉及帳號風險。測試與驗證都會將原角色 UID、伺服器、ltuid_v2 和 ltoken_v2 傳給 HoYoLAB（sg-act-public-api.hoyolab.com）。取消無法撤回已送出的資料。

        測試不儲存。驗證成功後會另存一筆鑰匙圈資料，讀回核對後才切換，保留舊憑證。
        """
    }
    let grid = NSGridView(numberOfColumns: 2, rows: 0)
    grid.rowSpacing = 8
    grid.columnSpacing = 8
    let uid = NSTextField(string: "")
    uid.placeholderString = "遊戲內 UID，例如 13xxxxxxxx"
    let server = NSPopUpButton(frame: .zero, pullsDown: false)
    for s in ZZZServer.all { server.addItem(withTitle: s.title); server.lastItem?.representedObject = s.code }
    if let idx = ZZZServer.all.firstIndex(where: { $0.code == energy.server }) { server.selectItem(at: idx) }
    let ltuid = NSSecureTextField(string: "")
    ltuid.placeholderString = "ltuid_v2"
    let ltoken = NSSecureTextField(string: "")
    ltoken.placeholderString = "ltoken_v2"
    for field in [uid, ltuid, ltoken] { field.widthAnchor.constraint(equalToConstant: 260).isActive = true }
    grid.addRow(with: [NSTextField(labelWithString: "UID（role_id）"), uid])
    grid.addRow(with: [NSTextField(labelWithString: "伺服器"), server])
    grid.addRow(with: [NSTextField(labelWithString: "ltuid_v2"), ltuid])
    grid.addRow(with: [NSTextField(labelWithString: "ltoken_v2"), ltoken])
    let statusLabel = NSTextField(wrappingLabelWithString: " ")
    statusLabel.textColor = .secondaryLabelColor
    statusLabel.widthAnchor.constraint(equalToConstant: 360).isActive = true
    let sessionOnly = NSButton(checkboxWithTitle: "僅本次連動（不存鑰匙圈，退出後即解除）", target: nil, action: nil)
    let stack = NSStackView(views: [grid, sessionOnly, statusLabel])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 10
    stack.frame = NSRect(x: 0, y: 0, width: 410, height: 214)
    alert.accessoryView = stack
    alert.addButton(withTitle: "驗證並連動")
    alert.addButton(withTitle: "測試連線")
    alert.addButton(withTitle: "取消")
    alert.window.initialFirstResponder = recovering ? ltuid : uid
    if recovering {
        uid.stringValue = energy.maskedRole
        uid.isEnabled = false
        server.isEnabled = false
        sessionOnly.isHidden = true
    }

    let binder = HoYoLABServerBinder(uid: uid, server: server)
    defer { withExtendedLifetime(binder) {} }
    uid.delegate = binder
    server.target = binder
    server.action = #selector(HoYoLABServerBinder.serverChanged(_:))
    if !recovering { binder.applyGuess() }

    func inputs() -> LinkInput? {
        let role = mode == .recover ? energy.role : uid.stringValue
        let code = (server.selectedItem?.representedObject as? String) ?? ZZZServer.fallback.rawValue
        return LinkInput(role: role, server: code, id: ltuid.stringValue, token: ltoken.stringValue)
    }

    var controls: [NSControl] = [ltuid, ltoken, alert.buttons[0], alert.buttons[1]]
    if !recovering { controls += [uid, server, sessionOnly] }
    var pending = false
    var cancelVerification: (() -> Void)?
    var saved = false
    defer {
        if pending {
            pending = false
            cancelVerification?()
        }
        ltuid.stringValue = ""
        ltoken.stringValue = ""
    }
    let controller = LinkController()
    let saveButton = alert.buttons[0], testButton = alert.buttons[1]
    controller.submit = { [energy] button in
        guard !pending, !saved else { return }
        guard let input = inputs() else {
            statusLabel.stringValue = "請檢查數字 UID 和兩個連動欄位，不需輸入密碼。"
            statusLabel.textColor = .systemRed
            return
        }
        pending = true
        controls.forEach { $0.isEnabled = false }
        statusLabel.stringValue = "正在驗證 HoYoLAB…"
        statusLabel.textColor = .secondaryLabelColor
        let testingConnection = button === testButton
        cancelVerification = energy.verify(role: input.role, server: input.server, id: input.id, token: input.token,
                                           recovering: mode == .recover) { [weak energy] result in
            guard pending, let energy else { return }
            defer {
                pending = false
                controls.forEach { $0.isEnabled = true }
            }
            do {
                let note = try result.get()
                if testingConnection {
                    statusLabel.stringValue = "連線成功 · 電量 \(note.current)/\(note.max)（尚未儲存）"
                    statusLabel.textColor = .systemGreen
                    return
                }
                if mode == .recover {
                    try energy.recover(role: input.role, server: input.server, id: input.id, token: input.token, verified: note)
                } else {
                    try energy.link(role: input.role, server: input.server, id: input.id, token: input.token,
                                    verified: note, remember: sessionOnly.state != .on)
                }
                saved = true
                if NSApp.modalWindow === alert.window {
                    NSApp.stopModal(withCode: .OK)
                    // Wake the modal loop when verification finished without an input event.
                    if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                        timestamp: 0, windowNumber: alert.window.windowNumber, context: nil, subtype: 0, data1: 0, data2: 0) {
                        NSApp.postEvent(event, atStart: false)
                    }
                }
            } catch {
                statusLabel.stringValue = LinkMessages.error(error, recovering: mode == .recover)
                statusLabel.textColor = .systemRed
            }
        }
    }
    for button in [saveButton, testButton] {
        button.target = controller
        button.action = #selector(LinkController.clicked(_:))
    }
    _ = alert.runModal()
    withExtendedLifetime(controller) {}
    return saved
}
