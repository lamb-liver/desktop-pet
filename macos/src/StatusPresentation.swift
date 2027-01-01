import Foundation

extension Product {
    typealias StatusInput = Situation

    struct Situation {
        var modeTitle = "原地陪伴"
        var screenName = "主螢幕"
        var appName = ""
        var queuedAction = ""
        var hideMinutesLeft = 0
        var hiddenManual = false
        var hiddenByApp = false
        var hiddenByAvoidance = false
        var pass = PassSources()
        var passMinutesLeft = 0
        var powerPaused = false
        var quiet = false
        var companionOnly = false
        var originalScreenMissing = false
        var onMainAfterFallback = false
        var perched = false
        var stayOnSill = false
    }

    static func clipScreenName(_ name: String, maxChars: Int = 18) -> String {
        if name.count <= maxChars { return name }
        return String(name.prefix(maxChars - 1)) + "…"
    }

    static func statusSummary(_ input: StatusInput) -> String {
        if input.hiddenManual {
            if input.hideMinutesLeft > 0 { return "已收起 · \(input.hideMinutesLeft) 分鐘後顯示" }
            return "已收起"
        }
        if input.hiddenByApp { return "因 \(input.appName.isEmpty ? "App" : clipScreenName(input.appName)) 暫停顯示" }
        if input.hiddenByAvoidance { return "遊戲或全螢幕避讓中" }
        if input.pass.rule { return "滑鼠穿透中 · 依 App 規則" }
        if input.pass.preferenceManual { return "滑鼠穿透中 · 手動開啟" }
        if input.pass.timed {
            return input.passMinutesLeft > 0 ? "滑鼠穿透中 · 剩餘 \(input.passMinutesLeft) 分鐘" : "滑鼠穿透中"
        }
        if input.onMainAfterFallback || input.originalScreenMissing { return "目前位於主螢幕 · 原位置已保留" }
        if input.powerPaused { return "省電中 · 暫停自主活動" }
        if input.quiet { return "安靜陪伴中" }
        if input.companionOnly { return "已停止視窗與程式偵測" }
        if !input.queuedAction.isEmpty { return input.queuedAction }
        if input.stayOnSill && input.perched { return "留在這個窗沿 · \(clipScreenName(input.screenName))" }
        return "\(input.modeTitle) · \(clipScreenName(input.screenName))"
    }

    enum MenuCommand: String {
        case show, hide, editRule, rules, restoreInteraction, cancelQueued, place

        var title: String {
            switch self {
            case .show: return "顯示角色"
            case .hide: return "立即收起"
            case .editRule: return "編輯此規則…"
            case .rules: return "查看生效規則…"
            case .restoreInteraction: return "恢復互動"
            case .cancelQueued: return "取消下一個動作"
            case .place: return "移到此螢幕"
            }
        }
    }

    struct MenuControls {
        let visibility: MenuCommand
        private(set) var shortcuts: [MenuCommand] = []
        var primary: MenuCommand { visibility == .show ? .show : (shortcuts.first ?? visibility) }

        init(_ input: StatusInput) {
            visibility = input.hiddenManual ? .show : .hide
            let pending = !input.queuedAction.isEmpty
            if !input.hiddenManual {
                if input.hiddenByApp { shortcuts.append(.editRule) }
                else if input.hiddenByAvoidance || input.pass.rule { shortcuts.append(.rules) }
                else if input.pass.preferenceManual || input.pass.timed { shortcuts.append(.restoreInteraction) }
                else if !pending && (input.originalScreenMissing || input.onMainAfterFallback) { shortcuts.append(.place) }
            }
            if pending { shortcuts.append(.cancelQueued) }
        }
    }

    static func missingScreenMessage() -> String { "原螢幕未連接，移至主螢幕" }
}
