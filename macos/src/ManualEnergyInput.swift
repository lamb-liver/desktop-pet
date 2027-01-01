import AppKit

final class ManualEnergyInput: NSView, NSTextFieldDelegate {
    static func prompt(parent: NSWindow? = nil) -> LocalReminder? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "絕區零電量回滿提醒"
        alert.informativeText = "輸入目前電量。上限 \(Polish.energyMax)、每 \(Polish.energyMinutesPerPoint) 分鐘 +1。"
        let input = ManualEnergyInput()
        alert.accessoryView = input
        input.submit = alert.addButton(withTitle: "開始倒數")
        input.submit?.isEnabled = false
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = input.field
        guard alert.runModalOnSettings(parent) == .alertFirstButtonReturn else { return nil }
        return input.reminder
    }

    weak var submit: NSButton?
    let field = NSTextField()
    private let status = NSTextField(wrappingLabelWithString: "")
    private(set) var reminder: LocalReminder?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 80))
        field.frame = NSRect(x: 0, y: 52, width: 140, height: 24)
        field.placeholderString = "例如 120"
        field.setAccessibilityLabel("目前電量")
        field.delegate = self
        status.frame = NSRect(x: 0, y: 0, width: 300, height: 48)
        addSubview(field)
        addSubview(status)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func controlTextDidChange(_ obj: Notification) { validate() }

    func validate() {
        let check = Polish.validateManualEnergy(field.stringValue, cancelled: false)
        guard check.ok else {
            reminder = nil
            submit?.isEnabled = false
            status.stringValue = check.error
            status.textColor = .systemRed
            return
        }
        let now = PetRuntime.now()
        let due = LocalReminder(kind: .zzzBattery, fireAt: now.addingTimeInterval(check.minutesToFull * 60))
        reminder = due
        submit?.isEnabled = true
        let clock = DateFormatter.localizedString(from: now, dateStyle: .none, timeStyle: .short)
        status.stringValue = "輸入時間 \(clock) · \(check.estimate)\n預計回滿 \(due.targetClock)"
        status.textColor = .secondaryLabelColor
    }
}
