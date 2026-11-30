import Cocoa
import SwiftUI

@main
@MainActor
final class ForceLookupAIApp: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?

    private let settings = AppSettings()
    private let registry = ProviderRegistry()
    private let diagLogs = DiagnosticLogStore()
    private let settingsUIState = SettingsUIState()

    private lazy var viewModel: LookupViewModel = {
        let vm = LookupViewModel(settings: settings, registry: registry)
        vm.onLanguageDidChange = { [weak self] in
            self?.rebuildStatusMenu()
            self?.settingsWindow?.title = self?.settings.language.t("ForceLookupAI Settings", "ForceLookupAI 설정") ?? "ForceLookupAI Settings"
        }
        return vm
    }()

    private lazy var panelController = FloatingPanelController(viewModel: viewModel) { [weak self] in
        self?.openSettingsWindow()
    }

    private let forceClickTap = ForceClickTap()
    private let globalHotkey = GlobalHotkey()
    private var permissionWatchTimer: Timer?

    static func main() {
        // Handle CLI subcommands (--diagnose, --test-provider, --list-providers, --help)
        if let code = DiagnosticRunner.maybeRunCLICommand(arguments: CommandLine.arguments) {
            exit(code)
        }

        let app = NSApplication.shared
        let delegate = ForceLookupAIApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusBar()
        setupTriggers()
        startPermissionWatcher()

        if !AXTextReader.isAccessibilityTrusted(prompt: true) {
            diagLogs.append("Waiting for Accessibility permission — Force Click detection will start automatically once granted.")
            openSettingsWindow()
        } else {
            diagLogs.append("ForceLookupAI started (tapRunning=\(forceClickTap.isRunning), mode=\(settings.triggerMode.shortLabel), threshold=\(String(format: "%.2f", settings.pressureThreshold)), lang=\(settings.language.shortCode))")
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettingsWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionWatchTimer?.invalidate()
        permissionWatchTimer = nil
        forceClickTap.stop()
        globalHotkey.unregister()
    }

    private func startPermissionWatcher() {
        permissionWatchTimer?.invalidate()
        permissionWatchTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let trusted = AXTextReader.isAccessibilityTrusted(prompt: false)
                if self.settingsUIState.axTrusted != trusted {
                    self.settingsUIState.refreshPermissions()
                }
                if self.settings.isEnabled && trusted && !self.forceClickTap.isRunning {
                    self.diagLogs.append("Accessibility granted → starting Force Click event tap automatically")
                    self.applyTriggerConfig()
                }
            }
        }
    }

    // MARK: - Menu Bar

    private func setupStatusBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "sparkles.rectangle.stack", accessibilityDescription: "ForceLookupAI")
                ?? NSImage(systemSymbolName: "hand.tap", accessibilityDescription: "ForceLookupAI")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "ForceLookupAI"
        }
        statusItem = item
        rebuildStatusMenu()
    }

    private func rebuildStatusMenu() {
        let lang = settings.language
        let menu = NSMenu()

        let activeProviderName = registry.defaultProfile(preferredId: settings.defaultProviderId)?.name ?? lang.t("None", "미설정")
        let tapState = forceClickTap.isRunning
            ? lang.t("Active", "감지 중")
            : lang.t("Waiting (Permission)", "대기(권한 필요)")
        let header = NSMenuItem(
            title: "ForceLookupAI — \(settings.isEnabled ? tapState : lang.t("Paused", "일시중지")) · \(activeProviderName) [\(lang.shortCode)]",
            action: nil,
            keyEquivalent: ""
        )
        header.isEnabled = false
        menu.addItem(header)

        if !AXTextReader.isAccessibilityTrusted(prompt: false) {
            let warn = NSMenuItem(
                title: lang.t("⚠️ Accessibility Permission Required (Click)", "⚠️ 손쉬운 사용 권한 필요 (클릭하여 설정)"),
                action: #selector(openAccessibilitySettings),
                keyEquivalent: ""
            )
            warn.target = self
            menu.addItem(warn)
        }

        menu.addItem(.separator())

        let toggleItem = NSMenuItem(
            title: settings.isEnabled ? lang.t("Pause Detection", "일시중지") : lang.t("Resume Detection", "다시 활성화"),
            action: #selector(toggleEnabled),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        let langToggleItem = NSMenuItem(
            title: lang.t("Language: English → Switch to 한국어", "언어: 한국어 → Switch to English"),
            action: #selector(toggleLanguageFromMenu),
            keyEquivalent: ""
        )
        langToggleItem.target = self
        menu.addItem(langToggleItem)

        let manualItem = NSMenuItem(
            title: lang.t("Ask with Manual Input...", "직접 입력으로 질문하기..."),
            action: #selector(openManualLookup),
            keyEquivalent: "k"
        )
        manualItem.target = self
        menu.addItem(manualItem)

        let sampleItem = NSMenuItem(
            title: lang.t("Test Popover (serendipity)", "팝오버 동작 테스트 (serendipity)"),
            action: #selector(openSampleLookup),
            keyEquivalent: ""
        )
        sampleItem.target = self
        menu.addItem(sampleItem)

        menu.addItem(.separator())

        // Quick Provider submenu
        let providerMenu = NSMenu()
        for p in registry.enabledProfiles {
            let mi = NSMenuItem(title: p.name, action: #selector(selectDefaultProvider(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = p.id
            mi.state = (p.id == settings.defaultProviderId) ? .on : .off
            providerMenu.addItem(mi)
        }
        let providerRoot = NSMenuItem(title: lang.t("Default CLI Provider", "기본 CLI 프로바이더"), action: nil, keyEquivalent: "")
        providerRoot.submenu = providerMenu
        menu.addItem(providerRoot)

        // Quick Trigger mode submenu
        let triggerMenu = NSMenu()
        for mode in TriggerMode.allCases {
            let mi = NSMenuItem(title: mode.shortLabel, action: #selector(selectTriggerMode(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = mode.rawValue
            mi.state = (mode == settings.triggerMode) ? .on : .off
            triggerMenu.addItem(mi)
        }
        let triggerRoot = NSMenuItem(title: lang.t("Trigger Mode", "트리거 방식"), action: nil, keyEquivalent: "")
        triggerRoot.submenu = triggerMenu
        menu.addItem(triggerRoot)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: lang.t("Settings & CLI Providers...", "설정 및 CLI 관리..."), action: #selector(openSettingsWindow), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: lang.t("Quit ForceLookupAI", "종료"), action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
    }

    // MARK: - Triggers

    private func setupTriggers() {
        forceClickTap.onTrigger = { [weak self] event in
            Task { @MainActor [weak self] in
                await self?.handleTrigger(.forceClick(cocoaPoint: event.cocoaLocation), sourceLabel: event.source)
            }
        }

        forceClickTap.onDiagnostic = { [weak self] diag in
            Task { @MainActor [weak self] in
                guard let self, self.diagLogs.isRecording else { return }
                self.diagLogs.append(
                    "type=\(diag.rawType) \(diag.description) suppressed=\(diag.suppressed) triggered=\(diag.triggered)"
                )
            }
        }

        globalHotkey.onTrigger = { [weak self] in
            Task { @MainActor [weak self] in
                await self?.handleTrigger(.globalHotkey, sourceLabel: "GlobalHotkey")
            }
        }

        applyTriggerConfig()
    }

    private func applyTriggerConfig() {
        forceClickTap.updateConfig(ForceClickConfig(
            enabled: settings.isEnabled,
            triggerMode: settings.triggerMode,
            suppressNativeLookUp: settings.suppressNativeLookUp,
            allowStage1PressureTrigger: settings.allowStage1PressureTrigger,
            pressureThreshold: Float(settings.pressureThreshold),
            excludedBundleIDs: Set(settings.excludedBundleIDs)
        ))

        if settings.isEnabled {
            if !forceClickTap.isRunning {
                let started = forceClickTap.start()
                diagLogs.tapRunning = started
                if started {
                    diagLogs.append("CGEventTap started (ax=\(AXTextReader.isAccessibilityTrusted()), inputMon=\(CGPreflightListenEventAccess()), mode=\(settings.triggerMode.shortLabel))")
                } else {
                    diagLogs.append("CGEventTap failed to start (ax=\(AXTextReader.isAccessibilityTrusted()), inputMon=\(CGPreflightListenEventAccess()), bundle=\(Bundle.main.bundlePath))")
                }
            } else {
                diagLogs.tapRunning = true
            }
            if settings.globalHotkeyEnabled {
                let hkOK = globalHotkey.register(
                    keyCode: settings.hotkeySetting.keyCode,
                    modifiers: settings.hotkeySetting.modifiers
                )
                diagLogs.append("Global hotkey (\(settings.hotkeySetting.displayString)) registered: \(hkOK ? "OK" : "FAILED")")
            } else {
                globalHotkey.unregister()
            }
        } else {
            forceClickTap.stop()
            diagLogs.tapRunning = false
            globalHotkey.unregister()
        }

        settingsWindow?.title = settings.language.t("ForceLookupAI Settings", "ForceLookupAI 설정")
        rebuildStatusMenu()
    }

    private func handleTrigger(_ trigger: TriggerSourceKind, sourceLabel: String) async {
        guard settings.isEnabled else { return }

        let anchorPoint: CGPoint
        switch trigger {
        case .forceClick(let pt): anchorPoint = pt
        case .globalHotkey, .menuBar: anchorPoint = NSEvent.mouseLocation
        }

        let extracted = await TextExtractor.extract(trigger: trigger, settings: settings)

        if diagLogs.isRecording {
            if let ex = extracted {
                diagLogs.append("Extracted [\(sourceLabel) / \(ex.method.displayName(for: .en))] word=\(ex.word ?? "-") sentence=\(ex.sentence?.prefix(60) ?? "-") sel=\(ex.selectedText?.prefix(60) ?? "-")")
            } else {
                diagLogs.append("Extraction failed [\(sourceLabel)] — no text found")
            }
        }

        if let extracted, !extracted.isEmpty {
            viewModel.startLookup(extracted: extracted)
            panelController.show(nearCocoaPoint: anchorPoint, activateForTyping: false)
        } else {
            viewModel.startManualPrompt(initialText: "")
            panelController.show(nearCocoaPoint: anchorPoint, activateForTyping: true)
        }
    }

    // MARK: - Menu Actions

    @objc private func toggleEnabled() {
        settings.isEnabled.toggle()
        applyTriggerConfig()
    }

    @objc private func toggleLanguageFromMenu() {
        settings.toggleLanguage()
        settingsWindow?.title = settings.language.t("ForceLookupAI Settings", "ForceLookupAI 설정")
        rebuildStatusMenu()
    }

    @objc private func openManualLookup() {
        viewModel.startManualPrompt(initialText: "")
        panelController.show(nearCocoaPoint: NSEvent.mouseLocation, activateForTyping: true)
    }

    @objc private func openSampleLookup() {
        let sample = ExtractedText(
            word: "serendipity",
            sentence: "Finding that old bookstore in the rain felt like pure serendipity.",
            selectedText: nil,
            sourceAppName: "ForceLookupAI",
            sourceBundleId: Bundle.main.bundleIdentifier,
            method: .manual
        )
        viewModel.startLookup(extracted: sample)
        panelController.show(nearCocoaPoint: NSEvent.mouseLocation, activateForTyping: false)
    }

    @objc private func selectDefaultProvider(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String {
            settings.defaultProviderId = id
            rebuildStatusMenu()
        }
    }

    @objc private func selectTriggerMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let mode = TriggerMode(rawValue: raw) {
            settings.triggerMode = mode
            applyTriggerConfig()
        }
    }

    @objc private func openAccessibilitySettings() {
        _ = AXTextReader.isAccessibilityTrusted(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openSettingsWindow() {
        if let win = settingsWindow {
            win.title = settings.language.t("ForceLookupAI Settings", "ForceLookupAI 설정")
            NSApp.activate(ignoringOtherApps: true)
            win.makeKeyAndOrderFront(nil)
            return
        }

        let content = SettingsView(
            settings: settings,
            registry: registry,
            diagLogs: diagLogs,
            uiState: settingsUIState,
            onReloadEventTap: { [weak self] in
                self?.applyTriggerConfig()
            }
        )
        let hosting = NSHostingController(rootView: content)
        let window = NSWindow(contentViewController: hosting)
        window.title = settings.language.t("ForceLookupAI Settings", "ForceLookupAI 설정")
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 780, height: 600))
        window.center()
        window.isReleasedWhenClosed = false
        self.settingsWindow = window

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
