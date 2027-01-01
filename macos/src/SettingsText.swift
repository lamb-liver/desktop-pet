import Foundation

extension Product {
    struct IntroGate {
        var seen = false
        var characterVisible = false
        var hiddenByAvoidance = false
        var hiddenByRule = false
        var asleep = false
    }

    static func canConsumeIntro(_ gate: IntroGate) -> Bool {
        !gate.seen && gate.characterVisible && !gate.hiddenByAvoidance && !gate.hiddenByRule && !gate.asleep
    }

    static func introHintText(menuBar: Bool, companionOnly: Bool = false) -> String {
        let location = menuBar ? "螢幕頂端狀態列" : "系統匣"
        let interaction = companionOnly ? "點擊或輕撫角色" : "拖曳可放上窗沿"
        return "選單在\(location) · \(interaction) · 可從選單立即收起"
    }

    enum LoginKind { case enabled, disabled, requiresApproval, failed }

    static func loginStatusLabel(_ kind: LoginKind, detail: String = "") -> String {
        switch kind {
        case .enabled: return "已啟用"
        case .disabled: return "未啟用"
        case .requiresApproval: return "待系統批准"
        case .failed: return detail.isEmpty ? "失敗" : "失敗 · \(detail)"
        }
    }

    enum ResetItem: String, CaseIterable {
        case mode = "陪伴模式", pin = "永遠置頂", pass = "持續滑鼠穿透", spaces = "跟隨所有桌面"
        case placement = "目前螢幕的尺寸（角色可操作時）與固定位置"
        case approach = "靠近游標", sill = "自己找窗沿", interaction = "自主動作、觸摸與注視"
        case hover = "浮動工具列", motion = "減少動態效果偏好", hotkeys = "快捷鍵"
        case rules = "App 避讓規則", reminders = "手動提醒"
    }

    static func resetItemList() -> [String] { ResetItem.allCases.map(\.rawValue) }

    static func resetConfirmationText() -> String {
        "將重設以下設定：" + resetItemList().joined(separator: "、") + "。保留 HoYoLAB 連動、熟悉度與其他螢幕尺寸。此動作無法復原。"
    }
}
