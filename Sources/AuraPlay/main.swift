import AppKit
import Carbon
import ImageIO
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - キー入力・貼り付け可能なボーダレスフローティングパネル

final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class AuraPlayAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    static weak var shared: AuraPlayAppDelegate?

    private var statusItem: NSStatusItem!
    private var panel: KeyablePanel!
    private var hostingView: NSHostingView<ContentView>!

    // 画面中央上部に浮かぶ独立 Spotlight 検索ランチャー
    private var spotlightPanel: KeyablePanel!
    private var launcherHostingView: NSHostingView<SpotlightLauncherView>!

    private var viewModel: AuraPlayViewModel!
    private var localKeyMonitor: Any?
    private var lastOpenedAt: Date = .distantPast
    private var lastLauncherOpenedAt: Date = .distantPast
    private var lastStatusTitle: String = ""
    private var visibilityTransitionID: UInt64 = 0
    private var launcherTransitionID: UInt64 = 0
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        NSApp.setActivationPolicy(.accessory)
        setupEditMenu()

        let vm = AuraPlayViewModel()
        self.viewModel = vm

        // 1. メインのメニューバーポップオーバーパネル
        let contentView = ContentView(vm: vm)
        let hosting = NSHostingView(rootView: contentView)
        hosting.autoresizingMask = [.width, .height]
        self.hostingView = hosting

        let initialSize = targetPanelSize()
        let floatingPanel = KeyablePanel(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        floatingPanel.isOpaque = false
        floatingPanel.backgroundColor = .clear
        floatingPanel.hasShadow = true
        floatingPanel.isFloatingPanel = true
        floatingPanel.isMovableByWindowBackground = true
        floatingPanel.hidesOnDeactivate = false
        floatingPanel.isReleasedWhenClosed = false
        floatingPanel.delegate = self
        floatingPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        floatingPanel.contentView = hosting
        floatingPanel.level = vm.alwaysOnTop ? .floating : .popUpMenu
        self.panel = floatingPanel

        // 2. 独立 Liquid Glass Spotlight ランチャーパネル（幅 600pt）
        let launcherView = SpotlightLauncherView(vm: vm)
        let launcherHost = NSHostingView(rootView: launcherView)
        launcherHost.autoresizingMask = [.width, .height]
        self.launcherHostingView = launcherHost

        let lPanel = KeyablePanel(
            contentRect: NSRect(origin: .zero, size: targetLauncherSize()),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        lPanel.isOpaque = false
        lPanel.backgroundColor = .clear
        lPanel.hasShadow = true
        lPanel.isFloatingPanel = true
        lPanel.isMovableByWindowBackground = true
        lPanel.hidesOnDeactivate = false
        lPanel.isReleasedWhenClosed = false
        lPanel.delegate = self
        lPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        lPanel.contentView = launcherHost
        lPanel.level = .statusBar
        self.spotlightPanel = lPanel

        // 3. ViewModel コールバック配線
        vm.onWindowModeChanged = { [weak self] _ in
            self?.updatePanelSize(reanchorFromTopRight: true)
        }
        vm.onLayoutSizeNeedsUpdate = { [weak self] in
            self?.updatePanelSize(reanchorFromTopRight: true)
        }
        vm.onLauncherLayoutNeedsUpdate = { [weak self] in
            self?.updateSpotlightLauncherSize(animated: true)
        }
        vm.onAlwaysOnTopChanged = { [weak self] pinned in
            self?.panel.level = pinned ? .floating : .popUpMenu
        }
        vm.onStatusItemNeedsRefresh = { [weak self] in
            self?.refreshStatusItemVisuals()
        }
        vm.onOpenSpotlightLauncher = { [weak self] in
            self?.showSpotlightLauncher()
        }
        vm.onCloseSpotlightLauncher = { [weak self] in
            self?.hideSpotlightLauncher()
        }
        vm.onHotkeyPresetChanged = { [weak self] preset in
            self?.registerGlobalHotkey(preset: preset)
        }
        vm.onRevealMainCard = { [weak self] in
            self?.showPanelAnchored()
        }

        setupStatusItem()
        setupKeyMonitors()
        setupGlobalHotkeyHandlerIfNeeded()
        registerGlobalHotkey(preset: vm.launcherHotkey)
        refreshStatusItemVisuals()

        // 初回起動時はすぐ触れるようメニューバー直下へスマート表示
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.showPanelAnchored()
        }
    }

    /// URL スキーム（auraplay://play?q=曲名 / auraplay://open）で外部・ショートカットから直接再生
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first, url.scheme?.lowercased() == "auraplay" else { return }
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let query = comps?.queryItems?.first(where: { $0.name == "q" || $0.name == "query" })?.value ?? ""
        if !query.isEmpty {
            viewModel.playByQueryFromExternal(query)
        } else if url.host?.lowercased() == "search" {
            showSpotlightLauncher()
        } else {
            showPanelAnchored()
        }
    }

    // MARK: - 独立 Spotlight ランチャー開閉 ＆ 滑らか伸縮

    func toggleSpotlightLauncher() {
        if spotlightPanel.isVisible && viewModel.isLauncherVisible {
            hideSpotlightLauncher()
        } else {
            showSpotlightLauncher()
        }
    }

    func showSpotlightLauncher() {
        lastLauncherOpenedAt = Date()
        launcherTransitionID &+= 1
        viewModel.isLauncherVisible = true

        let targetSize = targetLauncherSize()
        let screen = screenUnderMouse() ?? NSScreen.main ?? panel.screen
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = visible.midX - targetSize.width / 2
        let topAnchorY = visible.maxY - visible.height * 0.20
        let targetFrame = NSRect(x: x, y: topAnchorY - targetSize.height, width: targetSize.width, height: targetSize.height)

        var startFrame = targetFrame
        startFrame.origin.y += 10

        spotlightPanel.setFrame(startFrame, display: false)
        spotlightPanel.alphaValue = 0.0
        NSApp.activate(ignoringOtherApps: true)
        spotlightPanel.makeKeyAndOrderFront(nil)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.20
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            spotlightPanel.animator().alphaValue = 1.0
            spotlightPanel.animator().setFrame(targetFrame, display: true)
        }

        NotificationCenter.default.post(name: .auraFocusLauncher, object: nil)
    }

    func hideSpotlightLauncher() {
        viewModel.isLauncherVisible = false
        guard spotlightPanel.isVisible else { return }

        launcherTransitionID &+= 1
        let token = launcherTransitionID
        var endFrame = spotlightPanel.frame
        endFrame.origin.y += 8

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            spotlightPanel.animator().alphaValue = 0.0
            spotlightPanel.animator().setFrame(endFrame, display: false)
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.launcherTransitionID == token else { return }
                self.spotlightPanel.orderOut(nil)
                self.spotlightPanel.alphaValue = 1.0
                self.viewModel.clearLauncherQuery()
            }
        }
    }

    private func targetLauncherSize() -> NSSize {
        let headerH: CGFloat = 58
        let footerH: CGFloat = 31
        let trimmed = viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let bodyH: CGFloat

        if !trimmed.isEmpty {
            let filtered = viewModel.filteredSearchResults
            if !filtered.isEmpty {
                let count = min(filtered.count, 6)
                bodyH = CGFloat(count) * 58 + CGFloat(max(0, count - 1)) * 4 + 17
            } else if !YouTubeSearchService.looksLikeURL(trimmed) {
                bodyH = 45
            } else {
                bodyH = 0
            }
        } else {
            // 未入力時の「最近再生・棚からすぐ再生」枠
            let quickCount = quickResumeCountForSizing()
            bodyH = quickCount > 0 ? (34 + CGFloat(quickCount) * 42 + CGFloat(max(0, quickCount - 1)) * 3 + 12) : 0
        }

        return NSSize(width: 600, height: headerH + bodyH + footerH)
    }

    private func quickResumeCountForSizing() -> Int {
        var seen = Set<String>()
        var count = 0
        for t in viewModel.recentTracks + viewModel.savedTracks {
            let trimmed = t.url.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if trimmed == "https://music.youtube.com" || trimmed == "https://www.youtube.com" {
                continue
            }
            let key = SavedTrack.extractYouTubeID(from: t.url) ?? t.url
            if seen.insert(key).inserted {
                count += 1
                if count >= 3 { break }
            }
        }
        return count
    }

    private func updateSpotlightLauncherSize(animated: Bool) {
        let size = targetLauncherSize()
        var frame = spotlightPanel.frame
        let topY = frame.maxY
        frame.size = size
        frame.origin.y = topY - size.height

        if let screen = spotlightPanel.screen ?? screenUnderMouse() ?? NSScreen.main {
            let visible = screen.visibleFrame
            frame.origin.x = max(visible.minX + 12, min(frame.origin.x, visible.maxX - size.width - 12))
            frame.origin.y = max(visible.minY + 12, frame.origin.y)
        }

        if animated && spotlightPanel.isVisible && spotlightPanel.frame.size != size {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                spotlightPanel.animator().setFrame(frame, display: true)
            }
        } else {
            spotlightPanel.setFrame(frame, display: true)
        }
    }

    private func screenUnderMouse() -> NSScreen? {
        let loc = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(loc) }
    }

    // MARK: - ステータスバー＆メインカード制御

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleStatusBarClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
            button.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        }
    }

    private func refreshStatusItemVisuals() {
        guard let button = statusItem?.button, let vm = viewModel else { return }

        let pillImage = AlbumArtProcessor.buildMenuBarPillImage(
            artwork: vm.artworkImage,
            isPlaying: vm.isPlaying,
            phase: vm.animationPhase,
            accentColor: vm.primaryGlowNS
        )
        button.image = pillImage

        let nextTitle: String
        if vm.showMenuBarTitle {
            let raw = vm.currentTitle.isEmpty ? "AuraPlay" : vm.currentTitle
            let short = raw.count > 22 ? String(raw.prefix(21)) + "…" : raw
            nextTitle = " " + short
        } else {
            nextTitle = ""
        }
        if nextTitle != lastStatusTitle {
            lastStatusTitle = nextTitle
            button.title = nextTitle
        }
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showRightClickContextMenu()
        } else {
            togglePopover()
        }
    }

    private func togglePopover() {
        if panel.isVisible {
            hidePanel()
        } else {
            showPanelAnchored()
        }
    }

    private func showPanelAnchored() {
        lastOpenedAt = Date()
        visibilityTransitionID &+= 1
        let wasVisible = panel.isVisible

        if !wasVisible {
            updatePanelSize(reanchorFromTopRight: false, animated: false)
            positionPanelNearStatusButton()
            let targetFrame = panel.frame
            var startFrame = targetFrame
            startFrame.origin.y += 8
            panel.setFrame(startFrame, display: false)
            panel.alphaValue = 0.0
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                panel.animator().alphaValue = 1.0
                panel.animator().setFrame(targetFrame, display: true)
            }
        } else {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            panel.alphaValue = 1.0
        }
    }

    private func hidePanel() {
        guard panel.isVisible else { return }
        visibilityTransitionID &+= 1
        let token = visibilityTransitionID
        var endFrame = panel.frame
        endFrame.origin.y += 6

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0.0
            panel.animator().setFrame(endFrame, display: false)
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.visibilityTransitionID == token else { return }
                self.panel.orderOut(nil)
                self.panel.alphaValue = 1.0
            }
        }
    }

    private func targetPanelSize() -> NSSize {
        if viewModel.windowMode == .miniWidget {
            return NSSize(width: 176, height: 176)
        }
        let width: CGFloat = viewModel.showBrowserDrawer ? 440 : 372
        let baseH: CGFloat = viewModel.showSettings ? 482 : 398
        let drawerExtra: CGFloat = viewModel.showBrowserDrawer ? 396 : 0
        return NSSize(width: width, height: baseH + drawerExtra)
    }

    private func updatePanelSize(reanchorFromTopRight: Bool, animated: Bool = true) {
        let size = targetPanelSize()

        var frame = panel.frame
        if reanchorFromTopRight && panel.isVisible {
            let topY = frame.maxY
            let rightX = frame.maxX
            frame.size = size
            frame.origin.y = topY - size.height
            frame.origin.x = rightX - size.width
            if let screen = panel.screen ?? NSScreen.main {
                let visible = screen.visibleFrame
                frame.origin.x = max(visible.minX + 8, min(frame.origin.x, visible.maxX - size.width - 8))
                frame.origin.y = max(visible.minY + 8, frame.origin.y)
            }
        } else {
            frame.size = size
        }

        if animated && panel.isVisible && panel.frame.size != size {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.28
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
    }

    private func positionPanelNearStatusButton() {
        let size = targetPanelSize()
        guard let button = statusItem.button,
              let btnWindow = button.window else {
            if let screen = NSScreen.main {
                let vis = screen.visibleFrame
                panel.setFrame(
                    NSRect(x: vis.maxX - size.width - 16, y: vis.maxY - size.height - 10, width: size.width, height: size.height),
                    display: true
                )
            }
            return
        }

        let rectInScreen = btnWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screenVisible = btnWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x = rectInScreen.midX - size.width / 2
        x = max(screenVisible.minX + 10, min(x, screenVisible.maxX - size.width - 10))
        let y = rectInScreen.minY - size.height - 8

        panel.setFrame(NSRect(x: x, y: max(screenVisible.minY + 10, y), width: size.width, height: size.height), display: true)
    }

    private func showRightClickContextMenu() {
        let menu = NSMenu()
        menu.delegate = self

        let playTitle = viewModel.isPlaying ? "一時停止" : "再生"
        let playItem = NSMenuItem(title: playTitle, action: #selector(menuTogglePlay), keyEquivalent: "")
        playItem.target = self
        menu.addItem(playItem)

        let nextItem = NSMenuItem(title: "次の曲", action: #selector(menuNext), keyEquivalent: "")
        nextItem.target = self
        menu.addItem(nextItem)

        let prevItem = NSMenuItem(title: "前の曲", action: #selector(menuPrev), keyEquivalent: "")
        prevItem.target = self
        menu.addItem(prevItem)

        menu.addItem(.separator())

        let searchItem = NSMenuItem(title: "Spotlight ランチャーを開く (\(viewModel.launcherHotkey.label))", action: #selector(menuOpenSearch), keyEquivalent: "f")
        searchItem.keyEquivalentModifierMask = [.command]
        searchItem.target = self
        menu.addItem(searchItem)

        let miniItem = NSMenuItem(title: "ミニアートウィジェット切替", action: #selector(menuToggleMini), keyEquivalent: "")
        miniItem.state = viewModel.windowMode == .miniWidget ? .on : .off
        miniItem.target = self
        menu.addItem(miniItem)

        let titleItem = NSMenuItem(title: "メニューバーに曲名を表示", action: #selector(menuToggleMenuBarTitle), keyEquivalent: "")
        titleItem.state = viewModel.showMenuBarTitle ? .on : .off
        titleItem.target = self
        menu.addItem(titleItem)

        let drawerItem = NSMenuItem(title: "YouTube / YT Music ブラウザ表示", action: #selector(menuToggleBrowser), keyEquivalent: "")
        drawerItem.state = viewModel.showBrowserDrawer ? .on : .off
        drawerItem.target = self
        menu.addItem(drawerItem)

        let pinItem = NSMenuItem(title: "常に最前面へピン留め", action: #selector(menuTogglePin), keyEquivalent: "")
        pinItem.state = viewModel.alwaysOnTop ? .on : .off
        pinItem.target = self
        menu.addItem(pinItem)

        let settingsItem = NSMenuItem(title: "設定を開く (⌘,)", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "AuraPlay を終了", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuTogglePlay() { viewModel.togglePlayPause() }
    @objc private func menuNext() { viewModel.nextTrack() }
    @objc private func menuPrev() { viewModel.previousTrack() }
    @objc private func menuToggleMini() {
        viewModel.toggleWindowMode()
        if !panel.isVisible { showPanelAnchored() }
    }
    @objc private func menuToggleMenuBarTitle() { viewModel.showMenuBarTitle.toggle() }
    @objc private func menuToggleBrowser() {
        viewModel.showBrowserDrawer.toggle()
        if !panel.isVisible { showPanelAnchored() }
    }
    @objc private func menuTogglePin() { viewModel.alwaysOnTop.toggle() }
    @objc private func menuOpenSearch() { showSpotlightLauncher() }
    @objc private func menuOpenSettings() {
        if !panel.isVisible { showPanelAnchored() }
        viewModel.showSettings = true
    }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    func windowDidResignKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }

        if window === spotlightPanel {
            if spotlightPanel.isVisible && Date().timeIntervalSince(lastLauncherOpenedAt) > 0.22 {
                hideSpotlightLauncher()
            }
            return
        }

        if window === panel {
            guard panel.isVisible else { return }
            guard Date().timeIntervalSince(lastOpenedAt) > 0.25 else { return }
            if !viewModel.alwaysOnTop && viewModel.windowMode == .standard {
                hidePanel()
            }
        }
    }

    // MARK: - ホットキー & キーボード操作

    private func setupGlobalHotkeyHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, _ -> OSStatus in
                Task { @MainActor in
                    AuraPlayAppDelegate.shared?.toggleSpotlightLauncher()
                }
                return noErr
            },
            1,
            &eventType,
            nil,
            &eventHandlerRef
        )
    }

    private func registerGlobalHotkey(preset: LauncherHotkeyPreset) {
        if let existing = hotKeyRef {
            UnregisterEventHotKey(existing)
            hotKeyRef = nil
        }
        let hotKeyID = EventHotKeyID(signature: 0x41555241, id: 1) // 'AURA'
        var newRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            preset.keyCode,
            preset.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &newRef
        )
        if status == noErr {
            hotKeyRef = newRef
        } else {
            viewModel.showToast("\(preset.label) は他アプリと競合中。別のキーをお試しください")
        }
    }

    private func setupKeyMonitors() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }

            // 独立 Spotlight ランチャーが前面のときのキーボード操作
            if self.spotlightPanel.isVisible {
                if event.keyCode == 125 { // ↓
                    self.viewModel.moveSearchSelection(delta: 1)
                    return nil
                }
                if event.keyCode == 126 { // ↑
                    self.viewModel.moveSearchSelection(delta: -1)
                    return nil
                }
                if event.keyCode == 48 { // Tab で すべて / 曲 / 動画 切替
                    self.viewModel.cycleSearchFilter()
                    return nil
                }
                if event.modifierFlags.contains(.command) && event.keyCode == 36 { // ⌘Return で棚保存＋再生
                    self.viewModel.confirmSearchSelection(saveToShelf: true)
                    return nil
                }
                if event.keyCode == 53 { // Esc
                    self.hideSpotlightLauncher()
                    return nil
                }
            }

            if event.modifierFlags.contains(.command) {
                let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
                if chars == "f" {
                    self.showSpotlightLauncher()
                    return nil
                }
                if chars == "," {
                    if !self.panel.isVisible {
                        self.showPanelAnchored()
                    }
                    self.viewModel.showSettings.toggle()
                    return nil
                }
                if self.viewModel.showBrowserDrawer {
                    if chars == "-" {
                        self.viewModel.zoomOutBrowser()
                        return nil
                    } else if chars == "+" || chars == "=" {
                        self.viewModel.zoomInBrowser()
                        return nil
                    } else if chars == "0" {
                        self.viewModel.resetBrowserZoom()
                        return nil
                    }
                }
            }

            if event.keyCode == 53 { // Esc
                if self.viewModel.showSettings {
                    self.viewModel.showSettings = false
                    return nil
                }
                if self.panel.isVisible {
                    self.hidePanel()
                    return nil
                }
            }
            return event
        }
    }

    private func setupEditMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "AuraPlay を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "編集")
        editMenu.addItem(withTitle: "取り消す", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "やり直す", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "カット", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "ペースト", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "すべて選択", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }
}

// MARK: - ヘッドレス視覚プレビュー出力 (--dump-preview)

@MainActor
func dumpPreviews(to directoryPath: String) {
    let dirURL = URL(fileURLWithPath: directoryPath)
    do {
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
    } catch {
        fputs("出力フォルダ作成エラー: \(error)\n", stderr)
        exit(1)
    }

    func saveCGImage(_ cgImage: CGImage, to url: URL) {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            fputs("PNG書き込み先作成エラー: \(url.path)\n", stderr)
            exit(1)
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        if !CGImageDestinationFinalize(dest) {
            fputs("PNG確定エラー: \(url.path)\n", stderr)
            exit(1)
        }
    }

    // 1. 通常メインカードプレビュー（案A Liquid Glass）
    let mainVM = AuraPlayViewModel.makePreviewViewModel()
    let mainWrapped = ZStack {
        LinearGradient(
            colors: [
                Color(red: 0.14, green: 0.17, blue: 0.28),
                Color(red: 0.09, green: 0.10, blue: 0.16)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        ContentView(vm: mainVM, isPreviewMode: true)
            .shadow(color: .black.opacity(0.48), radius: 24, y: 12)
            .padding(28)
    }
    let mainRenderer = ImageRenderer(content: mainWrapped)
    mainRenderer.scale = 2.0
    if let cg = mainRenderer.cgImage {
        saveCGImage(cg, to: dirURL.appendingPathComponent("auraplay_main_preview.png"))
    }

    // 2. ミニ・アートウィジェットプレビュー (176x176)
    let miniVM = AuraPlayViewModel.makePreviewViewModel()
    miniVM.windowMode = .miniWidget
    let miniWrapped = ZStack {
        Color(red: 0.10, green: 0.12, blue: 0.19)
        ContentView(vm: miniVM, isPreviewMode: true)
            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
            .padding(24)
    }
    let miniRenderer = ImageRenderer(content: miniWrapped)
    miniRenderer.scale = 2.0
    if let cg = miniRenderer.cgImage {
        saveCGImage(cg, to: dirURL.appendingPathComponent("auraplay_mini_preview.png"))
    }

    // 3. メニューバー常駐 Live Pill プレビュー
    let pillImg = AlbumArtProcessor.buildMenuBarPillImage(
        artwork: mainVM.artworkImage,
        isPlaying: true,
        phase: 1.4,
        accentColor: mainVM.primaryGlowNS
    )
    let menuBarPreview = ZStack {
        Color(red: 0.09, green: 0.10, blue: 0.14)
        HStack(spacing: 8) {
            Spacer()
            HStack(spacing: 6) {
                Image(nsImage: pillImg)
                    .resizable()
                    .frame(width: 40, height: 18)
                Text("Nujabes — Luv(sic.) pt3")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.white.opacity(0.10)))
            Image(systemName: "wifi")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.75))
            Text("18:45")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.42))
    }
    .frame(width: 420, height: 48)

    let pillRenderer = ImageRenderer(content: menuBarPreview)
    pillRenderer.scale = 2.0
    if let cg = pillRenderer.cgImage {
        saveCGImage(cg, to: dirURL.appendingPathComponent("auraplay_menubar_preview.png"))
    }

    // 4. 独立 Liquid Glass Spotlight ランチャープレビュー（幅 600pt）
    let searchVM = AuraPlayViewModel.makeSearchPreviewViewModel()
    let searchWrapped = ZStack {
        LinearGradient(
            colors: [
                Color(red: 0.14, green: 0.17, blue: 0.28),
                Color(red: 0.09, green: 0.10, blue: 0.16)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        SpotlightLauncherView(vm: searchVM, isPreviewMode: true)
            .shadow(color: .black.opacity(0.55), radius: 32, y: 16)
            .padding(32)
    }
    let searchRenderer = ImageRenderer(content: searchWrapped)
    searchRenderer.scale = 2.0
    if let cg = searchRenderer.cgImage {
        saveCGImage(cg, to: dirURL.appendingPathComponent("auraplay_search_preview.png"))
    }

    // 5. Liquid Glass 設定画面プレビュー
    let settingsVM = AuraPlayViewModel.makeSettingsPreviewViewModel()
    let settingsWrapped = ZStack {
        LinearGradient(
            colors: [
                Color(red: 0.14, green: 0.17, blue: 0.28),
                Color(red: 0.09, green: 0.10, blue: 0.16)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        ContentView(vm: settingsVM, isPreviewMode: true)
            .shadow(color: .black.opacity(0.48), radius: 24, y: 12)
            .padding(28)
    }
    let settingsRenderer = ImageRenderer(content: settingsWrapped)
    settingsRenderer.scale = 2.0
    if let cg = settingsRenderer.cgImage {
        saveCGImage(cg, to: dirURL.appendingPathComponent("auraplay_settings_preview.png"))
    }

    print("AuraPlay preview PNGs saved to \(directoryPath)")
}

// MARK: - エントリーポイント

if let flagIndex = CommandLine.arguments.firstIndex(of: "--dump-preview") {
    let outDir: String
    if CommandLine.arguments.indices.contains(flagIndex + 1) {
        outDir = CommandLine.arguments[flagIndex + 1]
    } else {
        outDir = FileManager.default.currentDirectoryPath + "/previews"
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    MainActor.assumeIsolated {
        dumpPreviews(to: outDir)
    }
    exit(0)
} else {
    let app = NSApplication.shared
    let delegate = AuraPlayAppDelegate()
    app.delegate = delegate
    app.run()
}
