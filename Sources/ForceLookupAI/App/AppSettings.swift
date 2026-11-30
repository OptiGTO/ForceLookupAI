import Foundation
import ServiceManagement

public enum TriggerMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case forceClick
    case optionForceClick
    case commandForceClick
    case controlForceClick

    public var id: String { rawValue }

    public func displayName(for lang: AppLanguage) -> String {
        switch self {
        case .forceClick:
            return lang.t("Force Click (Replaces native Look Up)", "Force Click 단독 (기본 Look Up 대체)")
        case .optionForceClick:
            return lang.t("⌥ Option + Force Click (Coexists with Look Up)", "⌥ Option + Force Click (기본 Look Up 공존)")
        case .commandForceClick:
            return lang.t("⌘ Command + Force Click (Coexists with Look Up)", "⌘ Command + Force Click (기본 Look Up 공존)")
        case .controlForceClick:
            return lang.t("⌃ Control + Force Click (Coexists with Look Up)", "⌃ Control + Force Click (기본 Look Up 공존)")
        }
    }

    public var shortLabel: String {
        switch self {
        case .forceClick: return "Force Click"
        case .optionForceClick: return "⌥ + Force Click"
        case .commandForceClick: return "⌘ + Force Click"
        case .controlForceClick: return "⌃ + Force Click"
        }
    }
}

public struct ActionPreset: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var icon: String
    public var systemPrompt: String
    public var promptTemplate: String

    public init(id: String, name: String, icon: String, systemPrompt: String, promptTemplate: String) {
        self.id = id
        self.name = name
        self.icon = icon
        self.systemPrompt = systemPrompt
        self.promptTemplate = promptTemplate
    }

    public static let builtInIDs: Set<String> = ["auto", "translate", "explain", "nuance", "tech"]

    public static func defaults(for language: AppLanguage) -> [ActionPreset] {
        switch language {
        case .en:
            return englishDefaults
        case .ko:
            return koreanDefaults
        }
    }

    public static let englishDefaults: [ActionPreset] = [
        ActionPreset(
            id: "auto",
            name: "Auto",
            icon: "wand.and.stars",
            systemPrompt: "You are a concise, accurate AI lookup assistant displayed inside a macOS Look Up popover. Skip greetings and filler; answer directly in clean Markdown.",
            promptTemplate: """
            Analyze the target text below and respond concisely in English:
            - If it is non-English: provide a natural English translation plus key vocabulary notes in context.
            - If it is an English word or sentence: give a crisp meaning and contextual explanation (plus 1 short example for single words).
            - If it is code or a technical term: explain its role and how it works briefly.

            [Target Text]
            {{text}}
            {{context_block}}
            """
        ),
        ActionPreset(
            id: "translate",
            name: "Translate",
            icon: "character.book.closed",
            systemPrompt: "You are an expert contextual translator. Output clean Markdown without preamble.",
            promptTemplate: """
            Translate the text below into natural English (if it is already in English, translate it into natural Korean).
            If it is a single word, include its part of speech, exact contextual meaning, and one brief example sentence.

            [Target Text]
            {{text}}
            {{context_block}}
            """
        ),
        ActionPreset(
            id: "explain",
            name: "Explain",
            icon: "lightbulb",
            systemPrompt: "You explain complex phrases and concepts clearly in 3-5 concise Markdown lines or bullets.",
            promptTemplate: """
            Explain what the phrase or sentence below means in clear, easy-to-understand English. Add a brief analogy or core intuition if helpful.

            [Target Text]
            {{text}}
            {{context_block}}
            """
        ),
        ActionPreset(
            id: "nuance",
            name: "Nuance",
            icon: "text.quote",
            systemPrompt: "You are a pragmatic language analyst specializing in tone, register, and subtle nuance. Keep answers concise.",
            promptTemplate: """
            Analyze the tone, nuance, and intent of the expression below in its context, and compare 2-3 close alternatives in English.

            [Target Text]
            {{text}}
            {{context_block}}
            """
        ),
        ActionPreset(
            id: "tech",
            name: "Code & Tech",
            icon: "chevron.left.forwardslash.chevron.right",
            systemPrompt: "You are a senior software engineer. Explain technical terms, commands, errors, or code snippets concisely and accurately.",
            promptTemplate: """
            Explain the meaning, behavior, and any key caveats of the technical term, command, or code snippet below in concise English.

            [Target Text]
            {{text}}
            {{context_block}}
            """
        )
    ]

    public static let koreanDefaults: [ActionPreset] = [
        ActionPreset(
            id: "auto",
            name: "자동",
            icon: "wand.and.stars",
            systemPrompt: "너는 macOS Look Up 팝오버에 표시되는 간결하고 정확한 AI 언어·지식 도우미다. 군더더기 인사 없이 핵심만 마크다운으로 깔끔하게 답하라.",
            promptTemplate: """
            아래 대상 텍스트를 분석해 한국어로 간결하게 답해줘.
            - 외국어(영어·일본어 등) 단어/문장이면: 자연스러운 한국어 번역 + 문맥 속 핵심 뜻/어휘 포인트를 설명해줘.
            - 한국어 단어/문장이면: 핵심 의미와 배경 개념을 알기 쉽게 설명해줘.
            - 코드나 기술 용어면: 역할과 동작 원리를 핵심만 정리해줘.

            [대상 텍스트]
            {{text}}
            {{context_block}}
            """
        ),
        ActionPreset(
            id: "translate",
            name: "번역",
            icon: "character.book.closed",
            systemPrompt: "너는 문맥을 정확히 반영하는 전문 번역가다. 불필요한 서론 없이 결과만 깔끔한 마크다운으로 제시하라.",
            promptTemplate: """
            아래 텍스트를 자연스러운 한국어로 번역해줘. (이미 한국어라면 자연스러운 영어로 번역해줘.)
            단어 하나인 경우 품사, 현재 문맥에서의 정확한 뜻, 짧은 예문 1개를 함께 알려줘.

            [대상 텍스트]
            {{text}}
            {{context_block}}
            """
        ),
        ActionPreset(
            id: "explain",
            name: "쉽게 설명",
            icon: "lightbulb",
            systemPrompt: "너는 복잡한 개념과 문장을 명쾌하게 풀어주는 설명 전문가다. 핵심만 3~5줄 이내의 깔끔한 마크다운으로 답하라.",
            promptTemplate: """
            아래 표현이나 문장이 무엇을 의미하는지 이해하기 쉽게 한국어로 설명해줘. 필요하면 핵심 개념이나 비유를 짧게 덧붙여줘.

            [대상 텍스트]
            {{text}}
            {{context_block}}
            """
        ),
        ActionPreset(
            id: "nuance",
            name: "문맥·뉘앙스",
            icon: "text.quote",
            systemPrompt: "너는 원어민 수준의 뉘앙스·화용론 분석가다. 간결하고 실용적으로 정리하라.",
            promptTemplate: """
            아래 표현이 주어진 문맥에서 어떤 뉘앙스·어조·의도로 쓰였는지 한국어로 분석하고, 비슷한 대체 표현 2~3가지를 비교해줘.

            [대상 텍스트]
            {{text}}
            {{context_block}}
            """
        ),
        ActionPreset(
            id: "tech",
            name: "코드·기술",
            icon: "chevron.left.forwardslash.chevron.right",
            systemPrompt: "너는 시니어 소프트웨어 엔지니어다. 기술 용어·에러·코드를 정확하고 간결하게 해설하라.",
            promptTemplate: """
            아래 기술 용어, 명령어, 또는 코드 조각의 의미·역할·주의할 점을 한국어로 핵심만 해설해줘.

            [대상 텍스트]
            {{text}}
            {{context_block}}
            """
        )
    ]

    public func renderPrompt(targetText: String, contextSentence: String?, language: AppLanguage = .en) -> String {
        let contextBlock: String
        if let ctx = contextSentence?.trimmingCharacters(in: .whitespacesAndNewlines),
           !ctx.isEmpty,
           ctx != targetText.trimmingCharacters(in: .whitespacesAndNewlines) {
            let header = language.t("[Context]", "[주변 문맥]")
            contextBlock = "\n\(header)\n\(ctx)"
        } else {
            contextBlock = ""
        }

        var rendered = promptTemplate
            .replacingOccurrences(of: "{{text}}", with: targetText)
            .replacingOccurrences(of: "{{context}}", with: contextSentence ?? "")
            .replacingOccurrences(of: "{{context_block}}", with: contextBlock)

        if !systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let header = language.t("[Instructions]", "[지침]")
            rendered = "\(header)\n\(systemPrompt)\n\n\(rendered)"
        }
        return rendered.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public struct HotkeySetting: Codable, Equatable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32 // Carbon modifier flags
    public var displayString: String

    // Default: Option + Shift + Space (keyCode 49)
    public static let defaultHotkey = HotkeySetting(
        keyCode: 49,
        modifiers: 2560, // optionKey (2048) | shiftKey (512)
        displayString: "⌥⇧Space"
    )
}

@MainActor
public final class AppSettings: ObservableObject {
    private enum Keys {
        static let language = "language"
        static let isEnabled = "isEnabled"
        static let triggerMode = "triggerMode"
        static let suppressNativeLookUp = "suppressNativeLookUp"
        static let allowStage1PressureTrigger = "allowStage1PressureTrigger"
        static let pressureThreshold = "pressureThreshold"
        static let defaultProviderId = "defaultProviderId"
        static let defaultActionId = "defaultActionId"
        static let globalHotkeyEnabled = "globalHotkeyEnabled"
        static let hotkeySetting = "hotkeySetting"
        static let enableChromiumAX = "enableChromiumAX"
        static let enableClipboardFallback = "enableClipboardFallback"
        static let enableVisionOCR = "enableVisionOCR"
        static let excludedBundleIDs = "excludedBundleIDs"
        static let actionPresets = "actionPresets"
    }

    private let defaults: UserDefaults

    @Published public var language: AppLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: Keys.language)
            if oldValue != language {
                syncUnmodifiedBuiltInPresets(from: oldValue, to: language)
            }
        }
    }

    @Published public var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Keys.isEnabled) }
    }

    @Published public var triggerMode: TriggerMode {
        didSet { defaults.set(triggerMode.rawValue, forKey: Keys.triggerMode) }
    }

    @Published public var suppressNativeLookUp: Bool {
        didSet { defaults.set(suppressNativeLookUp, forKey: Keys.suppressNativeLookUp) }
    }

    @Published public var allowStage1PressureTrigger: Bool {
        didSet { defaults.set(allowStage1PressureTrigger, forKey: Keys.allowStage1PressureTrigger) }
    }

    @Published public var pressureThreshold: Double {
        didSet { defaults.set(pressureThreshold, forKey: Keys.pressureThreshold) }
    }

    @Published public var defaultProviderId: String {
        didSet { defaults.set(defaultProviderId, forKey: Keys.defaultProviderId) }
    }

    @Published public var defaultActionId: String {
        didSet { defaults.set(defaultActionId, forKey: Keys.defaultActionId) }
    }

    @Published public var globalHotkeyEnabled: Bool {
        didSet { defaults.set(globalHotkeyEnabled, forKey: Keys.globalHotkeyEnabled) }
    }

    @Published public var hotkeySetting: HotkeySetting {
        didSet {
            if let data = try? JSONEncoder().encode(hotkeySetting) {
                defaults.set(data, forKey: Keys.hotkeySetting)
            }
        }
    }

    @Published public var enableChromiumAX: Bool {
        didSet { defaults.set(enableChromiumAX, forKey: Keys.enableChromiumAX) }
    }

    @Published public var enableClipboardFallback: Bool {
        didSet { defaults.set(enableClipboardFallback, forKey: Keys.enableClipboardFallback) }
    }

    @Published public var enableVisionOCR: Bool {
        didSet { defaults.set(enableVisionOCR, forKey: Keys.enableVisionOCR) }
    }

    @Published public var excludedBundleIDs: [String] {
        didSet { defaults.set(excludedBundleIDs, forKey: Keys.excludedBundleIDs) }
    }

    @Published public var actionPresets: [ActionPreset] {
        didSet {
            if let data = try? JSONEncoder().encode(actionPresets) {
                defaults.set(data, forKey: Keys.actionPresets)
            }
        }
    }

    @Published public var launchAtLogin: Bool = false

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Default language is English (.en) for open-source distribution
        let initialLanguage = defaults.string(forKey: Keys.language).flatMap(AppLanguage.init(rawValue:)) ?? .en
        self.language = initialLanguage
        self.isEnabled = defaults.object(forKey: Keys.isEnabled) as? Bool ?? true
        self.triggerMode = (defaults.string(forKey: Keys.triggerMode)).flatMap(TriggerMode.init(rawValue:)) ?? .forceClick
        self.suppressNativeLookUp = defaults.object(forKey: Keys.suppressNativeLookUp) as? Bool ?? true
        self.allowStage1PressureTrigger = defaults.object(forKey: Keys.allowStage1PressureTrigger) as? Bool ?? true
        self.pressureThreshold = defaults.object(forKey: Keys.pressureThreshold) as? Double ?? 0.70
        self.defaultProviderId = defaults.string(forKey: Keys.defaultProviderId) ?? "claude"
        self.defaultActionId = defaults.string(forKey: Keys.defaultActionId) ?? "auto"
        self.globalHotkeyEnabled = defaults.object(forKey: Keys.globalHotkeyEnabled) as? Bool ?? true

        if let data = defaults.data(forKey: Keys.hotkeySetting),
           let decoded = try? JSONDecoder().decode(HotkeySetting.self, from: data) {
            self.hotkeySetting = decoded
        } else {
            self.hotkeySetting = .defaultHotkey
        }

        self.enableChromiumAX = defaults.object(forKey: Keys.enableChromiumAX) as? Bool ?? true
        self.enableClipboardFallback = defaults.object(forKey: Keys.enableClipboardFallback) as? Bool ?? true
        self.enableVisionOCR = defaults.object(forKey: Keys.enableVisionOCR) as? Bool ?? false
        self.excludedBundleIDs = defaults.stringArray(forKey: Keys.excludedBundleIDs) ?? [
            "com.figma.Desktop",
            "com.adobe.Photoshop",
            "org.blenderfoundation.blender"
        ]

        if let data = defaults.data(forKey: Keys.actionPresets),
           let decoded = try? JSONDecoder().decode([ActionPreset].self, from: data),
           !decoded.isEmpty {
            self.actionPresets = decoded
        } else {
            self.actionPresets = ActionPreset.defaults(for: initialLanguage)
        }

        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }

    public func toggleLanguage() {
        language = language.toggled
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            NSLog("[ForceLookupAI] SMAppService error: \(error)")
            self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }

    public func actionPreset(id: String) -> ActionPreset {
        actionPresets.first { $0.id == id }
            ?? actionPresets.first
            ?? ActionPreset.defaults(for: language)[0]
    }

    public func resetPresetsToDefaults() {
        actionPresets = ActionPreset.defaults(for: language)
    }

    /// Updates built-in presets to the target language only when they have not been customized by the user.
    private func syncUnmodifiedBuiltInPresets(from oldLang: AppLanguage, to newLang: AppLanguage) {
        let oldDefaults = Dictionary(uniqueKeysWithValues: ActionPreset.defaults(for: oldLang).map { ($0.id, $0) })
        let newDefaults = Dictionary(uniqueKeysWithValues: ActionPreset.defaults(for: newLang).map { ($0.id, $0) })

        var updated = actionPresets
        var changed = false
        for i in updated.indices {
            let current = updated[i]
            if let oldBuiltIn = oldDefaults[current.id],
               let newBuiltIn = newDefaults[current.id],
               current == oldBuiltIn {
                updated[i] = newBuiltIn
                changed = true
            }
        }
        if changed {
            actionPresets = updated
        }
    }
}
