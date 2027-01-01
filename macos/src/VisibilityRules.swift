import Foundation

extension Product {
    struct PassSources: Equatable {
        var preferenceManual = false
        var timed = false
        var rule = false
    }

    static func effectivePass(_ s: PassSources) -> Bool {
        s.preferenceManual || s.timed || s.rule
    }

    static func clearManualPass(_ s: PassSources) -> PassSources {
        var next = s
        next.preferenceManual = false
        return next
    }

    static func clearTimedPass(_ s: PassSources) -> PassSources {
        var next = s
        next.timed = false
        return next
    }

    static func passAnnotation(_ s: PassSources) -> String {
        if s.rule && s.timed { return "計時穿透尚未結束，且此 App 仍要求穿透" }
        if s.rule { return "此 App 仍要求穿透" }
        if s.timed && !s.preferenceManual { return "計時穿透尚未結束" }
        return ""
    }

    struct LifeSources: Equatable {
        var preference = true
        var batteryPause = false
        var quietPause = false
        var systemLowPower = false
        var reducedMotion = false
        var interactive = true
        var responses = true
        var pass = PassSources()
    }

    enum LifeBlocker: String, CaseIterable {
        case hidden = "收起或避讓中", quiet = "安靜陪伴", manualPass = "手動穿透"
        case timedPass = "計時穿透", rulePass = "App 規則穿透", lowPower = "macOS 低耗電模式"
        case battery = "使用電池", reducedMotion = "減少動態效果", responsesOff = "互動反應已關閉"

        func applies(to s: LifeSources) -> Bool {
            switch self {
            case .hidden: return !s.interactive
            case .quiet: return s.quietPause
            case .manualPass: return s.pass.preferenceManual
            case .timedPass: return s.pass.timed
            case .rulePass: return s.pass.rule
            case .lowPower: return s.systemLowPower
            case .battery: return s.batteryPause
            case .reducedMotion: return s.reducedMotion
            case .responsesOff: return !s.responses
            }
        }
    }

    static func effectiveLife(_ s: LifeSources) -> Bool {
        s.preference && !LifeBlocker.allCases.contains { $0.applies(to: s) }
    }

    static func lifeAnnotation(_ s: LifeSources) -> String {
        guard s.preference else { return "" }
        let reasons = LifeBlocker.allCases.filter { $0.applies(to: s) }.map(\.rawValue)
        return reasons.isEmpty ? "" : reasons.joined(separator: "、") + "，暫停自主動作"
    }
}

extension Polish {
    struct VisibilitySources {
        var asleep = false, manualHide = false, appHide = false, avoidance = false
    }
    struct PassLayer { var manual = false, timed = false, rule = false }
    struct AutonomySources {
        var preference = true, quiet = false, batterySaver = false, reduceMotion = false
    }
    struct RuleOutputs { var visible = true, clickThrough = false, autonomous = true }

    static func resolveRules(_ vis: VisibilitySources, _ pass: PassLayer, _ life: AutonomySources) -> RuleOutputs {
        var out = RuleOutputs()
        out.visible = !(vis.asleep || vis.manualHide || vis.appHide || vis.avoidance)
        let sources = Product.PassSources(preferenceManual: pass.manual, timed: pass.timed, rule: pass.rule)
        out.clickThrough = Product.effectivePass(sources)
        out.autonomous = Product.effectiveLife(.init(preference: life.preference, batteryPause: life.batterySaver,
            quietPause: life.quiet, reducedMotion: life.reduceMotion, interactive: out.visible, pass: sources))
        return out
    }
}
