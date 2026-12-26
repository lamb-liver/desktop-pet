import AppKit

extension Companion3D {
    func loadPreferences(_ defaults: UserDefaults) {
        sizing = PetSizes.load(defaults)
        widthPt = sizing.fallback
        mode = CompanionMode.load(defaults)
        companionOnly = DesktopFlag.companionOnly.read(defaults)
        appRules = AppRule.load(defaults)
        extraGames = Set(appRules.filter { $0.value == .rest }.keys)
        showCloseButton = DesktopFlag.showCloseButton.read(defaults)
        emotesEnabled = DesktopFlag.emotesEnabled.read(defaults)
        lifeEnabled = DesktopFlag.lifeEnabled.read(defaults)
        strokesEnabled = DesktopFlag.strokesEnabled.read(defaults)
        lockClickThrough = DesktopFlag.lockClickThrough.read(defaults)
        followAllSpaces = DesktopFlag.followAllSpaces.read(defaults)
        pinned = DesktopFlag.pinned.read(defaults)
        approachCursor = DesktopFlag.approachCursor.read(defaults)
        seekSill = DesktopFlag.seekSill.read(defaults)
        exploreEnabled = approachCursor || seekSill
        responsive = DesktopFlag.responses.read(defaults)
        hoverChromeEnabled = DesktopFlag.hoverChrome.read(defaults)
        reduceMotionPreference = DesktopFlag.reduceMotion.stored(in: defaults)
    }

}
