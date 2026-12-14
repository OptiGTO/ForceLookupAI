import SwiftUI
import Cocoa

@MainActor
public final class DiagnosticLogStore: ObservableObject {
    @Published public var entries: [String] = []
    @Published public var isRecording: Bool = false
    @Published public var tapRunning: Bool = false

    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()
    private let diskQueue = DispatchQueue(label: "ForceLookupAI.diagnostics", qos: .utility)
    private let logFileURL = ProviderRegistry.configDirectoryURL.appendingPathComponent("debug.log")

    // Keep input events and extracted content in the live, bounded log only.
    public func recordEvent(_ message: @autoclosure () -> String) {
        guard isRecording else { return }
        _ = insert(message())
    }

    private func insert(_ message: String) -> String {
        let line = "[\(formatter.string(from: Date()))] \(message)"
        entries.insert(line, at: 0)
        if entries.count > 100 { entries.removeLast(entries.count - 100) }
        return line
    }

    public func append(_ message: String) {
        let line = insert(message)
        diskQueue.async { [logFileURL] in
            let data = Data((line + "\n").utf8)
            if let fh = try? FileHandle(forWritingTo: logFileURL) {
                defer { try? fh.close() }
                guard (try? fh.seekToEnd()) != nil else { return }
                try? fh.write(contentsOf: data)
            } else {
                try? FileManager.default.createDirectory(at: logFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: logFileURL, options: .withoutOverwriting)
            }
        }
    }

    public func clear() {
        entries.removeAll()
        diskQueue.async { [logFileURL] in
            try? Data().write(to: logFileURL, options: .atomic)
        }
    }
}

@MainActor
public final class SettingsUIState: ObservableObject {
    @Published public var selectedTab: Int = 0
    @Published public var axTrusted: Bool = AXTextReader.isAccessibilityTrusted()
    @Published public var inputMonitoringTrusted: Bool = CGPreflightListenEventAccess()
    @Published public var screenTrusted: Bool = VisionOCRFallback.hasScreenRecordingPermission()
    @Published public var newExcludedBundle: String = ""

    // Provider editor state
    @Published public var selectedProviderId: String?
    @Published public var draft: ProviderProfile?
    @Published public var argsMultiline: String = ""
    @Published public var followUpArgsMultiline: String = ""
    @Published public var envMultiline: String = ""
    @Published public var ndjsonDeltaPaths: String = ""
    @Published public var ndjsonFinalPaths: String = ""
    @Published public var ndjsonSessionPaths: String = ""
    @Published public var isTesting: Bool = false
    @Published public var testStatusText: String = ""
    @Published public var testSuccess: Bool?

    // Preset editor state
    @Published public var selectedPresetId: String?

    public init() {}

    public func refreshPermissions() {
        axTrusted = AXTextReader.isAccessibilityTrusted()
        inputMonitoringTrusted = CGPreflightListenEventAccess()
        screenTrusted = VisionOCRFallback.hasScreenRecordingPermission()
    }

    public func selectProvider(_ profile: ProviderProfile?) {
        selectedProviderId = profile?.id
        draft = profile
        testStatusText = ""
        testSuccess = nil
        guard let profile else { return }

        argsMultiline = profile.args.map { $0.isEmpty ? "\"\"" : $0 }.joined(separator: "\n")
        followUpArgsMultiline = profile.followUpArgs.joined(separator: "\n")
        envMultiline = profile.env
            .sorted(by: { $0.key < $1.key })
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: "\n")
        let rule = profile.ndjsonRule ?? NDJSONRule()
        ndjsonDeltaPaths = rule.deltaPaths.joined(separator: ", ")
        ndjsonFinalPaths = rule.finalPaths.joined(separator: ", ")
        ndjsonSessionPaths = rule.sessionIdPaths.joined(separator: ", ")
    }

    public func buildUpdatedDraft() -> ProviderProfile? {
        guard var updated = draft else { return nil }

        var parsedArgs: [String] = []
        for rawLine in argsMultiline.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed == "\"\"" || trimmed == "''" {
                parsedArgs.append("")
            } else if !trimmed.isEmpty {
                parsedArgs.append(trimmed)
            }
        }
        updated.args = parsedArgs

        updated.followUpArgs = followUpArgsMultiline
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var envMap: [String: String] = [:]
        for line in envMultiline.components(separatedBy: .newlines) {
            let parts = line.split(separator: "=", maxSplits: 1)
            if parts.count == 2 {
                let k = String(parts[0]).trimmingCharacters(in: .whitespaces)
                let v = String(parts[1]).trimmingCharacters(in: .whitespaces)
                if !k.isEmpty { envMap[k] = v }
            }
        }
        updated.env = envMap

        if updated.outputParser == .ndjsonPath {
            let splitCSV: (String) -> [String] = { str in
                str.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }
            updated.ndjsonRule = NDJSONRule(
                deltaPaths: splitCSV(ndjsonDeltaPaths),
                finalPaths: splitCSV(ndjsonFinalPaths),
                sessionIdPaths: splitCSV(ndjsonSessionPaths)
            )
        }
        draft = updated
        return updated
    }
}

public struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var registry: ProviderRegistry
    @ObservedObject var diagLogs: DiagnosticLogStore
    @ObservedObject var uiState: SettingsUIState
    let onReloadEventTap: () -> Void

    private var lang: AppLanguage { settings.language }

    public var body: some View {
        TabView(selection: $uiState.selectedTab) {
            GeneralSettingsTab(
                settings: settings,
                registry: registry,
                diagLogs: diagLogs,
                uiState: uiState,
                onReloadEventTap: onReloadEventTap
            )
            .tabItem { Label(lang.t("General · Trigger", "일반 · 트리거"), systemImage: "hand.tap") }
            .tag(0)

            ProvidersSettingsTab(
                settings: settings,
                registry: registry,
                uiState: uiState
            )
            .tabItem { Label(lang.t("CLI Providers", "CLI 프로바이더"), systemImage: "terminal") }
            .tag(1)

            PresetsSettingsTab(
                settings: settings,
                uiState: uiState
            )
            .tabItem { Label(lang.t("Prompt Presets", "프롬프트 프리셋"), systemImage: "text.bubble") }
            .tag(2)

            ExtractionDiagnosticTab(
                settings: settings,
                diagLogs: diagLogs,
                onReloadEventTap: onReloadEventTap
            )
            .tabItem { Label(lang.t("Extraction · Diagnostics", "추출 · 진단"), systemImage: "waveform.path.ecg") }
            .tag(3)
        }
        .frame(minWidth: 760, minHeight: 560)
        .onAppear {
            uiState.refreshPermissions()
            if uiState.selectedProviderId == nil {
                uiState.selectProvider(registry.profiles.first)
            }
            if uiState.selectedPresetId == nil {
                uiState.selectedPresetId = settings.actionPresets.first?.id
            }
        }
    }
}

// MARK: - Tab 1: General & Trigger

private struct GeneralSettingsTab: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var registry: ProviderRegistry
    @ObservedObject var diagLogs: DiagnosticLogStore
    @ObservedObject var uiState: SettingsUIState
    let onReloadEventTap: () -> Void

    private var lang: AppLanguage { settings.language }

    var body: some View {
        Form {
            Section(lang.t("Language / 언어", "언어 / Language")) {
                Picker(lang.t("Interface & Default Prompt Language", "UI 및 기본 프롬프트 언어"), selection: $settings.language) {
                    ForEach(AppLanguage.allCases) { item in
                        Text("\(item.displayName) (\(item.shortCode))").tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: settings.language) { _, _ in onReloadEventTap() }

                Text(lang.t(
                    "You can also switch EN ↔ KO anytime from the popover header or menu bar.",
                    "팝오버 상단의 EN/KO 버튼이나 메뉴바에서도 언제든 즉시 전환할 수 있습니다."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section(lang.t("Permissions & Detector Status", "권한 및 감지 상태")) {
                HStack {
                    Image(systemName: diagLogs.tapRunning ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(diagLogs.tapRunning ? .green : .red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lang.t(
                            "Force Click Detector: \(diagLogs.tapRunning ? "Active" : "Stopped")",
                            "Force Click 감지기: \(diagLogs.tapRunning ? "작동 중" : "중지됨")"
                        ))
                        .fontWeight(.semibold)
                        Text("\(lang.t("App path", "앱 경로")): \(Bundle.main.bundlePath)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(lang.t("Show in Finder", "Finder에서 앱 보기")) {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                    Button(lang.t("Refresh", "새로고침")) {
                        uiState.refreshPermissions()
                        onReloadEventTap()
                    }
                }

                HStack {
                    Image(systemName: uiState.axTrusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(uiState.axTrusted ? .green : .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lang.t("Accessibility — Required", "손쉬운 사용 (Accessibility) — 필수"))
                            .fontWeight(.medium)
                        Text(lang.t(
                            "Enable only the installed app in Applications. Detection pauses in System Settings. Quit the app before removing its permission.",
                            "응용 프로그램 폴더의 설치본만 허용하세요. 시스템 설정을 사용하는 동안 감지가 중지됩니다. 권한을 삭제하려면 앱을 먼저 종료하세요."
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !uiState.axTrusted {
                        Button(lang.t("Open Settings", "설정 열기")) {
                            _ = AXTextReader.isAccessibilityTrusted(prompt: true)
                            openPrivacyPane("Privacy_Accessibility")
                        }
                    }
                }

                HStack {
                    Image(systemName: uiState.inputMonitoringTrusted ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(uiState.inputMonitoringTrusted ? .green : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lang.t("Input Monitoring — Recommended", "입력 모니터링 (Input Monitoring) — 권장"))
                            .fontWeight(.medium)
                        Text(lang.t(
                            "May be required on some macOS versions for global trackpad pressure events.",
                            "macOS 버전에 따라 전역 트랙패드 압력 이벤트 수신에 필요할 수 있습니다."
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !uiState.inputMonitoringTrusted {
                        Button(lang.t("Open Settings", "설정 열기")) {
                            _ = CGRequestListenEventAccess()
                            openPrivacyPane("Privacy_ListenEvent")
                        }
                    }
                }

                HStack {
                    Image(systemName: uiState.screenTrusted ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(uiState.screenTrusted ? .green : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lang.t("Screen Recording — Optional (Vision OCR)", "화면 녹화 (Screen Recording) — 선택 (Vision OCR)"))
                            .fontWeight(.medium)
                        Text(lang.t(
                            "Only used when Vision OCR fallback is enabled for images/subtitles.",
                            "이미지·자막 위 OCR 폴백을 켠 경우에만 사용됩니다."
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !uiState.screenTrusted {
                        Button(lang.t("Open Settings", "설정 열기")) {
                            VisionOCRFallback.requestScreenRecordingPermission()
                            openPrivacyPane("Privacy_ScreenCapture")
                        }
                    }
                }
            }

            Section(lang.t("Force Click Trigger", "Force Click 트리거")) {
                Toggle(lang.t("Enable ForceLookupAI", "ForceLookupAI 활성화"), isOn: $settings.isEnabled)
                    .onChange(of: settings.isEnabled) { _, _ in onReloadEventTap() }

                Picker(lang.t("Trigger Mode", "트리거 방식"), selection: $settings.triggerMode) {
                    ForEach(TriggerMode.allCases) { mode in
                        Text(mode.displayName(for: lang)).tag(mode)
                    }
                }
                .onChange(of: settings.triggerMode) { _, _ in onReloadEventTap() }

                Toggle(lang.t("Suppress native macOS Look Up popover", "macOS 기본 Look Up(사파리 검색) 팝업 억제"), isOn: $settings.suppressNativeLookUp)
                    .onChange(of: settings.suppressNativeLookUp) { _, _ in onReloadEventTap() }

                Toggle(
                    lang.t(
                        "Detect firm press in all apps (Stage 1 pressure threshold — recommended for Chrome/Electron)",
                        "모든 앱에서 강한 누르기 감지 (Stage 1 압력 임계값 사용 — Chrome/Electron 권장)"
                    ),
                    isOn: $settings.allowStage1PressureTrigger
                )
                .onChange(of: settings.allowStage1PressureTrigger) { _, _ in onReloadEventTap() }

                if settings.allowStage1PressureTrigger {
                    HStack {
                        Text(lang.t(
                            "Pressure threshold: \(String(format: "%.2f", settings.pressureThreshold))",
                            "누르기 민감도 (임계 압력: \(String(format: "%.2f", settings.pressureThreshold)))"
                        ))
                        .font(.caption)
                        Slider(value: $settings.pressureThreshold, in: 0.45...0.95, step: 0.05)
                            .onChange(of: settings.pressureThreshold) { _, _ in onReloadEventTap() }
                        Text(lang.t("Light ↔ Firm", "약하게 ↔ 강하게"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(lang.t(
                    "Normal clicks peak around 0.20–0.35 pressure. The default 0.70 triggers smoothly with haptic feedback across Safari, Chrome, VS Code, Terminal, and Electron apps.",
                    "일반 클릭은 압력 0.20~0.35 수준입니다. 0.70 기본값이면 모든 앱(Safari, Chrome, VS Code, 터미널 등)에서 강하게 꾹 눌렀을 때 햅틱 피드백과 함께 바로 팝오버가 뜹니다."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section(lang.t("Defaults & Shortcuts", "기본 동작 및 단축키")) {
                Picker(lang.t("Default CLI Provider", "기본 CLI 프로바이더"), selection: Binding(
                    get: { registry.defaultProfile(preferredId: settings.defaultProviderId)?.id ?? "" },
                    set: { settings.defaultProviderId = $0 }
                )) {
                    if registry.enabledProfiles.isEmpty {
                        Text(lang.t("No enabled CLI", "활성화된 CLI 없음")).tag("")
                    }
                    ForEach(registry.enabledProfiles) { p in
                        Text(p.name).tag(p.id)
                    }
                }
                .disabled(registry.enabledProfiles.isEmpty)

                Picker(lang.t("Default Action Preset", "기본 액션 프리셋"), selection: $settings.defaultActionId) {
                    ForEach(settings.actionPresets) { preset in
                        Text(preset.name).tag(preset.id)
                    }
                }

                Toggle(
                    lang.t(
                        "Global Hotkey (\(settings.hotkeySetting.displayString), for external mice)",
                        "글로벌 단축키 사용 (\(settings.hotkeySetting.displayString), 외장 마우스용)"
                    ),
                    isOn: $settings.globalHotkeyEnabled
                )
                .onChange(of: settings.globalHotkeyEnabled) { _, _ in onReloadEventTap() }

                Toggle(lang.t("Launch at macOS Login", "macOS 로그인 시 자동 실행"), isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { settings.setLaunchAtLogin($0) }
                ))
            }

            Section(lang.t("Excluded Apps (Bundle ID)", "제외 앱 (Bundle ID)")) {
                HStack {
                    TextField(lang.t("e.g. com.figma.Desktop", "예: com.figma.Desktop"), text: $uiState.newExcludedBundle)
                    Button(lang.t("Add", "추가")) {
                        let trimmed = uiState.newExcludedBundle.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty && !settings.excludedBundleIDs.contains(trimmed) {
                            settings.excludedBundleIDs.append(trimmed)
                            uiState.newExcludedBundle = ""
                            onReloadEventTap()
                        }
                    }
                }
                ForEach(settings.excludedBundleIDs, id: \.self) { bid in
                    HStack {
                        Text(bid).font(.system(.body, design: .monospaced))
                        Spacer()
                        Button(role: .destructive) {
                            settings.excludedBundleIDs.removeAll { $0 == bid }
                            onReloadEventTap()
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    private func openPrivacyPane(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Tab 2: Universal CLI Providers Editor

private struct ProvidersSettingsTab: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var registry: ProviderRegistry
    @ObservedObject var uiState: SettingsUIState

    private var lang: AppLanguage { settings.language }

    var body: some View {
        HSplitView {
            // Left list of all configured CLIs
            VStack(spacing: 0) {
                List(selection: Binding(
                    get: { uiState.selectedProviderId },
                    set: { newId in
                        if let newId, let found = registry.profile(id: newId) {
                            uiState.selectProvider(found)
                        }
                    }
                )) {
                    ForEach(registry.profiles) { profile in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(registry.resolvedPaths[profile.id] != nil ? Color.green : Color.orange)
                                .frame(width: 7, height: 7)
                                .help(registry.resolvedPaths[profile.id] ?? lang.t("Executable not found", "실행 파일 미발견"))
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 4) {
                                    Text(profile.name)
                                        .fontWeight(profile.id == settings.defaultProviderId ? .semibold : .regular)
                                    if profile.id == settings.defaultProviderId {
                                        Text(lang.t("Default", "기본"))
                                            .font(.caption2)
                                            .padding(.horizontal, 4)
                                            .background(Color.accentColor.opacity(0.2))
                                            .clipShape(Capsule())
                                    }
                                }
                                Text(profile.executable)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { profile.enabled },
                                set: { newVal in
                                    var updated = profile
                                    updated.enabled = newVal
                                    registry.upsert(updated)
                                    if uiState.draft?.id == updated.id {
                                        uiState.draft?.enabled = newVal
                                    }
                                }
                            ))
                            .labelsHidden()
                            .controlSize(.mini)
                        }
                        .tag(profile.id)
                    }
                }
                .listStyle(.sidebar)

                Divider()
                HStack(spacing: 6) {
                    Menu {
                        ForEach(ProviderTemplate.allCases) { tpl in
                            Button(tpl.displayName(for: lang)) {
                                let created = registry.addFromTemplate(tpl)
                                uiState.selectProvider(created)
                            }
                        }
                    } label: {
                        Label(lang.t("Add CLI", "CLI 추가"), systemImage: "plus")
                    }
                    .controlSize(.small)

                    Spacer()

                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([ProviderRegistry.configFileURL])
                    } label: {
                        Image(systemName: "doc.text")
                    }
                    .controlSize(.small)
                    .help(lang.t("Reveal providers.json in Finder", "providers.json 열기"))

                    Button {
                        registry.load()
                        if let currentId = uiState.selectedProviderId, let refreshed = registry.profile(id: currentId) {
                            uiState.selectProvider(refreshed)
                        } else {
                            uiState.selectProvider(registry.profiles.first)
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .controlSize(.small)
                    .help(lang.t("Reload providers.json", "providers.json 다시 불러오기"))
                }
                .padding(8)
            }
            .frame(minWidth: 215, maxWidth: 255)

            // Right detail editor
            if let draft = uiState.draft {
                providerEditor(draft: draft)
            } else {
                Text(lang.t("Select a CLI provider on the left or add a new one.", "좌측에서 CLI 프로바이더를 선택하거나 새로 추가하세요."))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    private func providerEditor(draft: ProviderProfile) -> some View {
        let resolvedPath = registry.resolvedPaths[draft.id]
        let isDefault = settings.defaultProviderId == draft.id

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(draft.name)
                        .font(.title3.bold())
                    Spacer()
                    if !isDefault {
                        Button(lang.t("Set as Default", "기본으로 지정")) {
                            settings.defaultProviderId = draft.id
                        }
                        .disabled(!draft.enabled)
                        .controlSize(.small)
                    }
                    Button(lang.t("Test Run", "연결 테스트")) {
                        guard let current = uiState.buildUpdatedDraft() else { return }
                        registry.upsert(current)
                        uiState.isTesting = true
                        uiState.testSuccess = nil
                        uiState.testStatusText = lang.t("Running...", "실행 중...")
                        let currentLang = lang
                        Task {
                            let res = await registry.testProvider(current) { partial in
                                uiState.testStatusText = partial
                            }
                            uiState.isTesting = false
                            uiState.testSuccess = res.success
                            if res.success {
                                let ttft = res.ttftSeconds.map { String(format: "%.2fs", $0) } ?? "-"
                                uiState.testStatusText = currentLang.t(
                                    "Success! (TTFT \(ttft), total \(String(format: "%.2fs", res.totalSeconds))) → \(res.output)",
                                    "성공! (TTFT \(ttft), 총 \(String(format: "%.2fs", res.totalSeconds))) → \(res.output)"
                                )
                            } else {
                                uiState.testStatusText = currentLang.t(
                                    "Failed: \(res.errorMessage ?? "Unknown error")",
                                    "실패: \(res.errorMessage ?? "알 수 없는 오류")"
                                )
                            }
                        }
                    }
                    .controlSize(.small)
                    .disabled(uiState.isTesting)

                    Button(lang.t("Save", "저장")) {
                        if let updated = uiState.buildUpdatedDraft() {
                            registry.upsert(updated)
                        }
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)

                    Button(role: .destructive) {
                        registry.delete(id: draft.id)
                        uiState.selectProvider(registry.profiles.first)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .controlSize(.small)
                }

                if !uiState.testStatusText.isEmpty {
                    HStack(spacing: 6) {
                        if uiState.isTesting {
                            ProgressView().controlSize(.mini)
                        } else if let ok = uiState.testSuccess {
                            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(ok ? .green : .red)
                        }
                        Text(uiState.testStatusText)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }

                GroupBox(lang.t("Basic Info", "기본 정보")) {
                    VStack(alignment: .leading, spacing: 8) {
                        LabeledContent(lang.t("Display Name", "표시 이름")) {
                            TextField(lang.t("e.g. Claude, Ollama, MyCLI", "예: Claude, Ollama, MyCLI"), text: draftBinding(\.name, default: ""))
                        }
                        LabeledContent(lang.t("Executable (name or path)", "실행 파일 (이름 또는 경로)")) {
                            TextField(lang.t("e.g. claude or /opt/homebrew/bin/ollama", "예: claude 또는 /opt/homebrew/bin/ollama"), text: draftBinding(\.executable, default: ""))
                                .font(.system(.body, design: .monospaced))
                        }
                        HStack {
                            Text(lang.t("Resolved path:", "감지된 경로:"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(resolvedPath ?? lang.t("Not found (check PATH)", "찾을 수 없음 (PATH 확인 필요)"))
                                .font(.caption.monospaced())
                                .foregroundStyle(resolvedPath != nil ? .green : .orange)
                        }
                        HStack(spacing: 12) {
                            LabeledContent(lang.t("Default Model (optional)", "기본 모델 (선택)")) {
                                TextField(lang.t("Leave blank for CLI default", "비우면 CLI 기본값"), text: draftBinding(\.model, default: ""))
                                    .font(.system(.body, design: .monospaced))
                            }
                            LabeledContent(lang.t("Model Flag", "모델 플래그")) {
                                TextField(lang.t("e.g. --model or -m", "예: --model 또는 -m"), text: Binding(
                                    get: { uiState.draft?.modelFlag ?? "" },
                                    set: { uiState.draft?.modelFlag = $0.isEmpty ? nil : $0 }
                                ))
                                .font(.system(.body, design: .monospaced))
                            }
                        }
                    }
                    .padding(6)
                }

                GroupBox(lang.t("I/O & Streaming Parser", "입출력 및 스트리밍 파서")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker(lang.t("Prompt Input Mode", "프롬프트 전달 방식"), selection: draftBinding(\.inputMode, default: .argTemplate)) {
                            ForEach(InputMode.allCases, id: \.self) { m in
                                Text(m.displayName(for: lang)).tag(m)
                            }
                        }

                        Picker(lang.t("Output Stream Parser", "출력 스트림 파서"), selection: draftBinding(\.outputParser, default: .plainText)) {
                            ForEach(OutputParserKind.allCases, id: \.self) { k in
                                Text(k.displayName(for: lang)).tag(k)
                            }
                        }

                        if uiState.draft?.outputParser == .ndjsonPath {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(lang.t(
                                    "NDJSON key paths (comma-separated, e.g. delta.text, choices.0.delta.content)",
                                    "NDJSON 키 경로 (쉼표 구분, 예: delta.text, choices.0.delta.content)"
                                ))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                LabeledContent(lang.t("Delta paths", "델타 경로")) {
                                    TextField("delta.text, text_delta", text: $uiState.ndjsonDeltaPaths)
                                        .font(.caption.monospaced())
                                }
                                LabeledContent(lang.t("Final text paths", "최종 텍스트 경로")) {
                                    TextField("result.response, message.content", text: $uiState.ndjsonFinalPaths)
                                        .font(.caption.monospaced())
                                }
                                LabeledContent(lang.t("Session ID paths", "세션 ID 경로")) {
                                    TextField("session_id, conversation_id", text: $uiState.ndjsonSessionPaths)
                                        .font(.caption.monospaced())
                                }
                            }
                            .padding(8)
                            .background(Color.primary.opacity(0.04))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(lang.t(
                                "Arguments (one per line — variables: {{prompt}}, {{text}}, {{context}}, {{model}}, {{prompt_file}}; use \"\" for empty arg)",
                                "CLI 인자 목록 (줄바꿈으로 인자 1개씩 구분 — 변수: {{prompt}}, {{text}}, {{context}}, {{model}}, {{prompt_file}} / 빈 인자는 \"\")"
                            ))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            TextEditor(text: $uiState.argsMultiline)
                                .font(.system(size: 12, design: .monospaced))
                                .frame(height: 100)
                                .border(Color.secondary.opacity(0.25))
                        }

                        Toggle(lang.t("Strip ANSI color codes (recommended for plainText)", "ANSI 색상 코드 제거 (plainText 권장)"), isOn: draftBinding(\.stripAnsi, default: true))
                    }
                    .padding(6)
                }

                GroupBox(lang.t("Follow-Up & Advanced", "후속 질문 · 고급 옵션")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker(lang.t("Follow-Up Mode", "후속 질문 방식"), selection: draftBinding(\.followUpMode, default: .inlineHistory)) {
                            ForEach(FollowUpMode.allCases, id: \.self) { m in
                                Text(m.displayName(for: lang)).tag(m)
                            }
                        }

                        if uiState.draft?.followUpMode == .nativeResume {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(lang.t(
                                    "Extra arguments for session resume (one per line, use {{session_id}})",
                                    "세션 이어가기 추가 인자 (줄당 1개, {{session_id}} 사용)"
                                ))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                TextEditor(text: $uiState.followUpArgsMultiline)
                                    .font(.system(size: 12, design: .monospaced))
                                    .frame(height: 48)
                                    .border(Color.secondary.opacity(0.25))
                            }
                        }

                        Stepper(
                            lang.t("Timeout: \(uiState.draft?.timeoutSeconds ?? 60)s", "타임아웃: \(uiState.draft?.timeoutSeconds ?? 60)초"),
                            value: draftBinding(\.timeoutSeconds, default: 60),
                            in: 10...300,
                            step: 10
                        )

                        VStack(alignment: .leading, spacing: 4) {
                            Text(lang.t("Extra Environment Variables (KEY=VALUE, one per line)", "추가 환경 변수 (KEY=VALUE, 줄바꿈 구분)"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextEditor(text: $uiState.envMultiline)
                                .font(.system(size: 12, design: .monospaced))
                                .frame(height: 55)
                                .border(Color.secondary.opacity(0.25))
                        }
                    }
                    .padding(6)
                }
            }
            .padding(14)
        }
    }

    private func draftBinding<T>(_ keyPath: WritableKeyPath<ProviderProfile, T>, default defaultValue: T) -> Binding<T> {
        Binding(
            get: { uiState.draft?[keyPath: keyPath] ?? defaultValue },
            set: { uiState.draft?[keyPath: keyPath] = $0 }
        )
    }
}

// MARK: - Tab 3: Prompt Presets Editor

private struct PresetsSettingsTab: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var uiState: SettingsUIState

    private var lang: AppLanguage { settings.language }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(selection: $uiState.selectedPresetId) {
                    ForEach(settings.actionPresets) { preset in
                        Label(preset.name, systemImage: preset.icon)
                            .tag(preset.id)
                    }
                }
                .listStyle(.sidebar)
                Divider()
                HStack {
                    Button {
                        let newPreset = ActionPreset(
                            id: "custom-\(UUID().uuidString.prefix(6))",
                            name: lang.t("New Preset", "새 프리셋"),
                            icon: "star",
                            systemPrompt: lang.t("Answer concisely and accurately.", "간결하고 정확하게 한국어로 답변하라."),
                            promptTemplate: lang.t(
                                "Explain the text below:\n\n{{text}}\n{{context_block}}",
                                "아래 텍스트에 대해 설명해줘:\n\n{{text}}\n{{context_block}}"
                            )
                        )
                        settings.actionPresets.append(newPreset)
                        uiState.selectedPresetId = newPreset.id
                    } label: {
                        Label(lang.t("Add", "추가"), systemImage: "plus")
                    }
                    .controlSize(.small)

                    Spacer()

                    Button(lang.t("Reset Defaults", "기본값 복원")) {
                        settings.resetPresetsToDefaults()
                        uiState.selectedPresetId = settings.actionPresets.first?.id
                    }
                    .controlSize(.small)
                }
                .padding(8)
            }
            .frame(minWidth: 180, maxWidth: 220)

            if let id = uiState.selectedPresetId ?? settings.actionPresets.first?.id,
               let idx = settings.actionPresets.firstIndex(where: { $0.id == id }) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        TextField(lang.t("Preset Name", "프리셋 이름"), text: $settings.actionPresets[idx].name)
                            .font(.title3.bold())
                        if settings.actionPresets.count > 1 {
                            Button(role: .destructive) {
                                settings.actionPresets.remove(at: idx)
                                uiState.selectedPresetId = settings.actionPresets.first?.id
                            } label: {
                                Image(systemName: "trash")
                            }
                        }
                    }

                    Text(lang.t("System Instructions", "시스템 지침"))
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    TextEditor(text: $settings.actionPresets[idx].systemPrompt)
                        .font(.system(size: 12.5))
                        .frame(height: 70)
                        .border(Color.secondary.opacity(0.25))

                    Text(lang.t("Prompt Template (variables: {{text}}, {{context}}, {{context_block}})", "프롬프트 템플릿 (변수: {{text}}, {{context}}, {{context_block}})"))
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    TextEditor(text: $settings.actionPresets[idx].promptTemplate)
                        .font(.system(size: 12.5, design: .monospaced))
                        .frame(maxHeight: .infinity)
                        .border(Color.secondary.opacity(0.25))
                }
                .padding(14)
            }
        }
    }
}

// MARK: - Tab 4: Text Extraction & Live Diagnostics

private struct ExtractionDiagnosticTab: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var diagLogs: DiagnosticLogStore
    let onReloadEventTap: () -> Void

    private var lang: AppLanguage { settings.language }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form {
                Section(lang.t("Text Extraction Options", "텍스트 추출 옵션")) {
                    Toggle(
                        lang.t(
                            "Auto-enable AXEnhancedUserInterface for Chrome / Arc / VS Code / Electron",
                            "Chrome / Arc / VS Code / Electron 확장 접근성(AXEnhancedUserInterface) 자동 활성화"
                        ),
                        isOn: $settings.enableChromiumAX
                    )
                    Toggle(
                        lang.t(
                            "Use ⌘C to check the full web/PDF selection or recover unavailable text, then restore the clipboard",
                            "웹·PDF 전체 선택문 확인 및 추출 실패 시 임시 ⌘C 사용 후 클립보드 복원"
                        ),
                        isOn: $settings.enableClipboardFallback
                    )
                    Toggle(
                        lang.t(
                            "Vision OCR fallback (on-device OCR around cursor for images/subtitles — requires Screen Recording permission)",
                            "Vision OCR 폴백 (이미지·자막 위 커서 OCR — 화면 녹화 권한 필요)"
                        ),
                        isOn: $settings.enableVisionOCR
                    )
                    .onChange(of: settings.enableVisionOCR) { _, enabled in
                        if enabled && !VisionOCRFallback.hasScreenRecordingPermission() {
                            VisionOCRFallback.requestScreenRecordingPermission()
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .frame(height: 175)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(lang.t("Live Force Click & Extraction Diagnostic Log", "실시간 Force Click · 텍스트 추출 진단 로그"))
                        .font(.headline)
                    Spacer()
                    Toggle(lang.t("Record Events", "이벤트 기록"), isOn: $diagLogs.isRecording)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    Button(lang.t("Clear", "지우기")) {
                        diagLogs.clear()
                    }
                    .controlSize(.small)
                }

                Text(lang.t(
                    "Enable recording to inspect pressure events and extracted text here. Only the latest 100 log entries are kept in memory.",
                    "기록을 켜면 압력 이벤트와 추출된 텍스트를 여기에서 확인할 수 있습니다. 최근 로그 100건만 메모리에 보관합니다."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(diagLogs.entries.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(8)
                }
                .background(Color.primary.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
    }
}
