import AppKit

extension Companion3D {
    func installPack(_ loaded: PetPack, persist: Bool = true) {
        cancelTap()
        tapRepeat.reset()
        // Switching actors cancels an active grab without starting another
        // actor's drop/release animation.
        cancelGrab(dropIfDragged: false)
        if talking {
            hintPanel?.orderOut(nil)
            hintHideAt = 0
            talking = false
        }
        if persist { rememberPack(loaded.rootURL) }
        let center = position.x + panelSize.width * soleXFrac
        pack = loaded
        PetSizes.adopt(loaded)
        applyPackDialogue()
        panel.colorSpace = loaded.hasPoses ? .sRGB : nil
        let now = PetRuntime.uptime()
        clearTravel()
        grabSpeech = GrabSpeech(); grabbedDialogue = ""; queuedAction = nil
        interaction = CompanionInteraction(); facingLeft = false
        // Clear pose state only after the candidate has been accepted.
        squash = LandingSquash()
        view.squashX = 1; view.squashY = 1
        dragMotion = DragMotion(); motionResponse = FollowThrough(); sway = DragSway()
        heldBlendStart = nil; heldVariantClock = HeldVariantClock()
        liftTime = 0; lastGrabUpdate = 0; stretchGuardUntil = 0
        walkSpeed = 0; walkElapsed = 0; walkSpan = 0; walkCycles = 0; gaitClipTime = 0
        perch = PerchObservation(); view.sillGuide = nil
        life = BehaviorScheduler(); curiosity = Curiosity(); glance = GlanceWatch()
        gazeGate = GazeHysteresis(); gazeReference = nil
        cursorSampler = CursorSampler(); lastCursorSpeed = 0
        social.gazeX = 0; social.gazeY = 0; social.watching = 0
        view.emote = nil
        view.clearDetail()
        view.releasePose = nil; view.releaseStrength = 0
        view.dragTiltDeg = 0; view.currentImage = nil; view.sample = nil; view.endBlend()
        view.flipX = false; view.prevFlipX = false
        previousTime = now; nextVisitAt = now + 18; nextLifeAt = now + 14
        if let area = screen?.visibleFrame, refuge == nil {
            panel.setFrame(NSRect(origin: position, size: panelSize), display: true)
            position.x = max(area.minX, min(area.maxX - panel.frame.width, center - panel.frame.width * soleXFrac))
            position.y = floorOrigin(in:area)
            panel.setFrame(NSRect(origin: position, size: panelSize), display: true)
            stateTimeLeft = PetRuntime.random(2.2...5.2)
        }
        enterState(.idle, clip: "idle", now: now)
        // Re-evaluate the new actor's alpha mask and current protection state,
        // rather than forcing click-through until the next tick.
        refreshPointerControls()
    }

    private var builtInPackURL: URL? { PetRuntime.resources?.appendingPathComponent("pack") }

    private func normalizedPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private func bundledURL(_ url: URL) -> Bool {
        guard let builtin = builtInPackURL else { return false }
        return normalizedPath(builtin) == normalizedPath(url)
    }

    func rememberPack(_ url: URL) {
        if bundledURL(url) { rememberBuiltIn(); return }
        let defaults = PetRuntime.defaults
        if let current = pack?.rootURL, normalizedPath(current) != normalizedPath(url) {
            defaults.set(current.path, forKey: "previousPackPath")
        }
        defaults.set(url.path, forKey: "packPath")
        defaults.removeObject(forKey: "preferBuiltInPack")
    }

    private func rememberBuiltIn() {
        runtimePackID = nil
        rememberBuiltInPreference(PetRuntime.defaults)
    }

    private func rememberBuiltInPreference(_ defaults: UserDefaults) {
        defaults.removeObject(forKey: "packPath")
        defaults.removeObject(forKey: "previousPackPath")
        // An explicit restore must outlast old copies in Application Support.
        defaults.set(true, forKey: "preferBuiltInPack")
        defaults.set("dereqina", forKey: "pet.activePackId")
    }

    func initialPack(defaults: UserDefaults = PetRuntime.defaults, fallback: [URL]) -> PetPack? {
        var seen = Set<String>()
        let current = defaults.string(forKey: "packPath")
        let previous = defaults.string(forKey: "previousPackPath")
        let saved = [current, previous].compactMap { $0 }.map { URL(fileURLWithPath: $0) }
        let savedPaths = Set(saved.map(normalizedPath))
        for url in saved + fallback {
            let path = normalizedPath(url)
            guard seen.insert(path).inserted else { continue }
            do {
                let valid = try PetPack(rootURL: url)
                if savedPaths.contains(path) && current != url.path {
                    defaults.set(url.path, forKey: "packPath")
                    defaults.removeObject(forKey: "previousPackPath")
                    NSLog("已改用上次可讀的影格包")
                }
                return valid
            } catch {
                NSLog("影格包無法使用，嘗試下一個來源")
            }
        }
        return nil
    }

    private func packProblem(_ error: Error) -> String {
        (error as? PackIssue)?.message ?? "無法解析影格包，請確認檔案完整"
    }

    private func isLegacyStockPack(_ url: URL, legacy: [URL]) -> Bool {
        let path = normalizedPath(url)
        if bundledURL(url) || legacy.contains(where: { normalizedPath($0) == path }) ||
            path.hasSuffix("/桌寵.app/Contents/Resources/pack") || path.hasSuffix("/Dereqina3D.app/Contents/Resources/pack") { return true }
        let resolved = URL(fileURLWithPath: path)
        let contents = resolved.deletingLastPathComponent().deletingLastPathComponent()
        guard resolved.lastPathComponent == "pack", resolved.deletingLastPathComponent().lastPathComponent == "Resources",
              contents.lastPathComponent == "Contents", contents.deletingLastPathComponent().pathExtension == "app",
              let data = try? Data(contentsOf: contents.appendingPathComponent("Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return false }
        return info["CFBundleIdentifier"] as? String == "local.dereqina.pet3d.companion"
    }

    private func resolveRegisteredPack(id: String, saved: URL?, builtin: URL?, defaults: UserDefaults) -> PetPack? {
        // The registered, unique installed ID wins over paths preserved from an earlier install/backup.
        let matches = CharacterPackCatalog.scan().filter { $0.id.lowercased() == id.lowercased() }
        if matches.count == 1, let entry = matches.first, entry.problem.isEmpty, entry.id == id,
           let valid = try? PetPack(rootURL: entry.url), valid.characterId == id {
            defaults.set(entry.url.path, forKey: "packPath")
            return valid
        }
        // Never silently revive an old external path when a newer registered same-ID package is broken.
        if matches.isEmpty, let saved, let valid = try? PetPack(rootURL: saved),
           CharacterPackCatalog.listing(saved)?.id == id { return valid }
        packMessage = "上次角色無法載入 · 本次暫用內建，保留原選擇"
        return builtin.flatMap { try? PetPack(rootURL: $0) }
    }

    func loadStartupPack() -> PetPack? {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--pack") {
            guard args.indices.contains(i + 1) else {
                fputs("ERROR: --pack requires a directory\n", stderr)
                return nil
            }
            do { return try PetPack(rootURL: URL(fileURLWithPath: args[i + 1])) }
            catch {
                fputs("ERROR: \(packProblem(error))\n", stderr)
                return nil // an explicit invalid source must not silently pick another actor
            }
        }
        let defaults = PetRuntime.defaults
        let user = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        let legacy = [user?.appendingPathComponent("Dereqina3D/pack-pmx-0.5.11"),
                      user?.appendingPathComponent("Dereqina3D/pack")].compactMap { $0 }
        let builtin = builtInPackURL
        if testing {
            return (builtin.map { [$0] } ?? legacy).lazy.compactMap { try? PetPack(rootURL: $0) }.first
        }
        let savedID = defaults.string(forKey: "pet.activePackId") ?? "dereqina"
        let id = savedID.isEmpty ? "dereqina" : savedID
        let saved = defaults.string(forKey: "packPath").map { URL(fileURLWithPath: $0) }
        let legacyStockID = ["dereqina", "pack", "pack-pmx-0.5.11"].contains(id) &&
            saved.map { isLegacyStockPack($0, legacy: legacy) } == true
        if legacyStockID || (id == "dereqina" && (saved == nil || defaults.bool(forKey: "preferBuiltInPack"))) {
            // Default stock always comes from the running application, not a pre-1.0 render folder.
            guard let builtin, let valid = try? PetPack(rootURL: builtin) else { return nil }
            rememberBuiltInPreference(defaults)
            return valid
        }
        if id != "dereqina" {
            return resolveRegisteredPack(id: id, saved: saved, builtin: builtin, defaults: defaults)
        }
        // Legacy explicitly selected custom packs with no modern ID keep their saved path if valid.
        return initialPack(defaults: defaults, fallback: builtin.map { [$0] } ?? [])
    }

    func requestStartupPack() -> PetPack? {
        if secondaryKey != nil { return nil }
        var guide = true
        while let url = promptForPackURL(showGuidance: guide) {
            guide = false
            do {
                let valid = try PetPack(rootURL: url)
                rememberPack(url)
                return valid
            } catch {
                switch packErrorChoice(error, startup: true) {
                case .alertFirstButtonReturn:
                    // finishLaunching still owns panel creation. Do not install into a nil panel.
                    if let builtin = startupBuiltInPack() { return builtin }
                    let alert = NSAlert()
                    alert.messageText = "無法還原內建影格包"
                    alert.informativeText = "請重新選擇可用的影格包，或重新安裝 App。"
                    alert.addButton(withTitle: "重新選擇…")
                    alert.addButton(withTitle: "結束")
                    if alert.runModal() != .alertFirstButtonReturn { return nil }
                case .alertSecondButtonReturn: continue
                default: return nil
                }
            }
        }
        return nil
    }

    func startupBuiltInPack() -> PetPack? {
        guard let url = builtInPackURL,
              let loaded = try? PetPack(rootURL: url) else { return nil }
        rememberBuiltIn()
        return loaded
    }

    private func packErrorChoice(_ error: Error, startup: Bool) -> NSApplication.ModalResponse {
        let alert = NSAlert()
        alert.messageText = startup ? "無法開啟影格包" : "未更換影格包"
        let detail = packProblem(error)
        alert.informativeText = startup ? detail : Polish.packFallbackMessage(detail)
        alert.addButton(withTitle: "回到內建素材")
        alert.addButton(withTitle: "重新選擇…")
        alert.addButton(withTitle: startup ? "結束" : "保留目前版本")
        return alert.runModal()
    }

    private func promptForPackURL(showGuidance: Bool = false) -> URL? {
        if showGuidance {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "尚未設定 3D 桌寵影格包"
            alert.informativeText = "請選擇有效的 3D 桌寵影格包資料夾（內含 manifest.json）。之後可隨時從選單列更換。"
            alert.addButton(withTitle: "選擇資料夾…")
            alert.addButton(withTitle: "取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        }
        let picker = NSOpenPanel()
        picker.title = "選擇 3D 桌寵影格包資料夾（含 manifest.json）"
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = false
        guard picker.runModalOnSettings(settingsWindow?.window) == .OK, let url = picker.url else { return nil }
        return url
    }

    @objc func choosePackFromMenu() {
        guard let url = promptForPackURL() else { return }
        checkPack(url)
    }

    private func beginPackTask(message: String, showPanelHint: Bool = false) -> UUID {
        packJob?.cancel()
        packJob = nil
        let ticket = UUID()
        packCheck = ticket
        packMessage = message
        if showPanelHint && panel != nil { showHint(message, glyph: .info, seconds: 2) }
        return ticket
    }

    private func acceptPackResult(ticket: UUID) -> Bool {
        guard packCheck == ticket else { return false }
        packJob = nil
        packMessage = ""
        // Retain the ticket while a confirmation dialog can run a nested event loop.
        return true
    }

    private func finishPackTask(ticket: UUID) -> Bool {
        guard packCheck == ticket else { return false }
        packJob = nil
        packCheck = nil
        return true
    }

    private func showPackSelectionError(_ reason: String) {
        packMessage = "未切換角色包 · " + reason
        if panel != nil { showHint(packMessage, glyph: .warning, seconds: 5) }
    }

    private func rejectSelection(_ reason: String) {
        packCheck = nil
        packJob?.cancel()
        packJob = nil
        showPackSelectionError(reason)
    }

    private func verifiedID(_ candidate: PetPack, expected: PackListing?) throws -> String {
        let url = candidate.rootURL
        guard let current = CharacterPackCatalog.listing(url) else { throw PackIssue("角色包已移除或清單損壞") }
        if expected == nil, bundledURL(url) { return "dereqina" }
        guard current.problem.isEmpty else { throw PackIssue(current.problem) }
        guard (expected == nil || expected?.id == current.id),
              candidate.characterId == "dereqina" || candidate.characterId == current.id else {
            throw PackIssue("ID 已變更，請重新選擇")
        }
        let matches = CharacterPackCatalog.scan().filter { $0.id.lowercased() == current.id.lowercased() }
        if let conflict = matches.first(where: { !$0.problem.isEmpty }) { throw PackIssue(conflict.problem) }
        if let other = matches.first, normalizedPath(other.url) != normalizedPath(url) {
            throw PackIssue(other.url.lastPathComponent + " / " + url.lastPathComponent + " · ID 重複 " + current.id)
        }
        if expected != nil && matches.isEmpty { throw PackIssue("角色包已移除") }
        return current.id
    }

    func checkPack(_ url: URL, restoring: Bool = false, selection: PackListing? = nil) {
        let name = restoring ? "德蕾琪娜" : (selection?.name ?? url.lastPathComponent)
        let ticket = beginPackTask(message: "正在檢查 " + name, showPanelHint: true)
        let job = DispatchWorkItem { [weak self] in
            let result = Result { try PetPack(rootURL: url) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.acceptPackResult(ticket: ticket) else { return }
                defer { _ = self.finishPackTask(ticket: ticket) }
                do {
                    let candidate = try result.get()
                    if !restoring && selection == nil {
                        let m = candidate.manifest
                        let alert = NSAlert()
                        alert.messageText = "改用「" + m.label + "」？"
                        alert.informativeText = "\(m.frameWidth) × \(m.frameHeight)　\(m.fps) fps　\(candidate.specCount) 段\n" + candidate.stretchNote
                        alert.addButton(withTitle: "使用此影格包")
                        alert.addButton(withTitle: "取消")
                        guard alert.runModalOnSettings(self.settingsWindow?.window) == .alertFirstButtonReturn, self.packCheck == ticket else { return }
                    }
                    if restoring { self.rememberBuiltIn() }
                    else {
                        let id = try self.verifiedID(candidate, expected: selection)
                        self.runtimePackID = nil
                        PetRuntime.defaults.set(id, forKey: "pet.activePackId")
                    }
                    self.installPack(candidate, persist: !restoring)
                    self.settingsWindow?.reload()
                    if !self.packDialogueWarning.isEmpty {
                        self.showHint(self.packDialogueWarning, glyph: .warning, seconds: 5)
                    } else {
                        self.showHint(restoring ? "已還原內建影格包" : "已切換 " + name, glyph: .check, seconds: 2)
                    }
                } catch {
                    guard self.packCheck == ticket else { return }
                    self.showPackSelectionError(name + " · " + self.packProblem(error))
                    if !restoring && selection == nil {
                        let choice = self.packErrorChoice(error, startup: false)
                        guard self.packCheck == ticket else { return }
                        switch choice {
                        case .alertFirstButtonReturn: self.restoreBuiltInPack()
                        case .alertSecondButtonReturn:
                            if let url = self.promptForPackURL(), self.packCheck == ticket { self.checkPack(url) }
                        default: break
                        }
                    }
                }
            }
        }
        packJob = job
        packQueue.async(execute: job)
    }

    func restoreBuiltInPack() {
        guard let url = builtInPackURL else {
            rejectSelection("找不到內建影格包")
            return
        }
        checkPack(url, restoring: true)
    }

    // Startup already validated the saved path on the launch queue. Do not decode it twice.
    func applySavedCharacterPack() {
        CharacterPackCatalog.ensurePacksRoot()
        guard let pack else { return }
        let id = currentPackId
        if bundledURL(pack.rootURL) {
            if id != "dereqina" {
                runtimePackID = "dereqina"
                if packMessage.isEmpty { packMessage = "本次使用內建角色 · 保留上次角色選擇" }
            }
            return
        }
        do {
            let actual = try verifiedID(pack, expected: nil)
            if CommandLine.arguments.contains("--pack") {
                runtimePackID = actual
                return
            }
            guard id == "dereqina" || id == actual else { throw PackIssue("上次選用的角色 ID 已變更") }
            PetRuntime.defaults.set(actual, forKey: "pet.activePackId")
        } catch {
            packMessage = packProblem(error) + " · 本次暫用內建，保留原選擇"
            if let url = builtInPackURL, let fallback = try? PetPack(rootURL:url) {
                self.pack = fallback; PetSizes.adopt(fallback); runtimePackID = "dereqina"
            }
        }
    }

    @objc func selectCharacterPack(_ sender: NSMenuItem) {
        if let item = sender.representedObject as? PackListing {
            checkPack(item.url, selection: item)
        } else if let id = sender.representedObject as? String {
            switchCharacterPack(id)
        }
    }

    @objc func openCharacterPackFolder() {
        CharacterPackCatalog.ensurePacksRoot()
        NSWorkspace.shared.open(CharacterPackCatalog.packsRoot)
    }

    func switchCharacterPack(_ id: String) {
        if id == "dereqina" { restoreBuiltInPack(); return }
        guard !id.isEmpty, let listing = CharacterPackCatalog.scan().first(where: { $0.id == id }) else {
            rejectSelection("找不到角色包")
            return
        }
        guard listing.problem.isEmpty else { rejectSelection(listing.problem); return }
        checkPack(listing.url, selection: listing)
    }
}

extension Companion3D {
    func reportPackImportProblem(_ reason: String) {
        rejectSelection(reason)
        settingsWindow?.reload()
    }
    func importPack(_ archive: URL) {
        let ticket = beginPackTask(message: "正在驗證 " + archive.lastPathComponent)
        settingsWindow?.reload()
        let root = CharacterPackCatalog.packsRoot
        let stage = root.appendingPathComponent(".import-" + ticket.uuidString)
        let job = DispatchWorkItem { [weak self] in
            let files = FileManager.default
            let result = Result { () throws -> PetPack in
                try files.createDirectory(at:root, withIntermediateDirectories:true)
                try files.createDirectory(at:stage, withIntermediateDirectories:false, attributes:[.posixPermissions:0o700])
                if let error = petExtractPack(archive.path, stage.path) { throw PackIssue(String(cString:error)) }
                let candidate = try PetPack(rootURL:stage)
                guard candidate.dialogueWarning.isEmpty else { throw PackIssue(candidate.dialogueWarning) }
                return candidate
            }
            DispatchQueue.main.async { [weak self] in
                defer { try? files.removeItem(at:stage) }
                guard let self, self.acceptPackResult(ticket: ticket) else { return }
                defer {
                    if self.finishPackTask(ticket: ticket) { self.settingsWindow?.reload() }
                }
                do {
                    let candidate = try result.get()
                    guard let item = CharacterPackCatalog.listing(stage), item.problem.isEmpty,
                          item.id == candidate.characterId else { throw PackIssue("角色 ID 無效或保留") }
                    let old = CharacterPackCatalog.scan().first { $0.id.lowercased() == item.id.lowercased() }
                    let target = old?.url ?? root.appendingPathComponent(item.id)
                    if let old {
                        guard old.problem.isEmpty, old.id == item.id,
                              try target.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink == false
                        else { throw PackIssue("同 ID 目錄重複或為連結") }
                        let alert = NSAlert()
                        alert.messageText = "更新「" + old.name + "」？"
                        alert.informativeText = item.detail + "\n原資料夾會保留在 packs 下的隱藏備份。"
                        alert.addButton(withTitle:"取消")
                        alert.addButton(withTitle:"更新")
                        guard alert.runModalOnSettings(self.settingsWindow?.window) == .alertSecondButtonReturn, self.packCheck == ticket else { return }
                        // The modal may have been open while the directory changed.
                        // Recheck the current unique ID and reject a newly introduced link.
                        let matches = CharacterPackCatalog.scan().filter { $0.id.lowercased() == item.id.lowercased() }
                        let currentTarget = URL(fileURLWithPath: target.path)
                        guard matches.count == 1, let current = matches.first, current.problem.isEmpty,
                              current.id == item.id, self.normalizedPath(current.url) == self.normalizedPath(currentTarget),
                              try currentTarget.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false
                        else { throw PackIssue("角色包已變更") }
                        // Before swapping, backup contains the validated new staging tree.
                        // On success it instead contains the original user's tree (including
                        // local custom files). Retain that hidden backup intentionally as the
                        // confirmation promises; it is excluded from the visible catalog.
                        let backup = root.appendingPathComponent(".backup-" + ticket.uuidString)
                        try files.moveItem(at:stage, to:backup)
                        guard renamex_np(backup.path, target.path, UInt32(RENAME_SWAP)) == 0 else {
                            // No exchange happened: only the new staging tree is disposable.
                            try? files.removeItem(at:backup)
                            throw PackIssue("無法更新，已保留原角色包")
                        }
                    } else {
                        try files.moveItem(at:stage, to:target)
                    }
                    // The verified in-memory snapshot is already complete; rebinding
                    // its URL and installing it are nonthrowing. Never delete the backup
                    // after the swap, even if a later UI update is interrupted.
                    candidate.rootURL = target
                    self.runtimePackID = nil
                    PetRuntime.defaults.set(item.id, forKey:"pet.activePackId")
                    self.installPack(candidate)
                    self.packMessage = "已匯入 " + item.name
                    self.showHint(self.packMessage, glyph:.check, seconds:2)
                } catch {
                    guard self.packCheck == ticket else { return }
                    self.showPackSelectionError(self.packProblem(error))
                }
            }
        }
        packJob = job
        packQueue.async(execute:job)
    }
}
