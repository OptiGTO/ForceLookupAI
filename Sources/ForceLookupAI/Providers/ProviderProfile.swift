import Foundation

public enum InputMode: String, Codable, CaseIterable, Sendable {
    case argTemplate
    case stdin
    case tempFile

    public func displayName(for lang: AppLanguage) -> String {
        switch self {
        case .argTemplate: return lang.t("Argument Template ({{prompt}})", "인자 템플릿 ({{prompt}})")
        case .stdin: return lang.t("Standard Input (stdin)", "표준 입력 (stdin)")
        case .tempFile: return lang.t("Temp File ({{prompt_file}})", "임시 파일 ({{prompt_file}})")
        }
    }
}

public enum OutputParserKind: String, Codable, CaseIterable, Sendable {
    case plainText
    case ndjsonPath
    case agyStreamJson
    case claudeStreamJson
    case codexJsonl

    public func displayName(for lang: AppLanguage) -> String {
        switch self {
        case .plainText: return lang.t("Plain Text (Universal Real-Time Stream)", "Plain Text (범용 실시간 스트림)")
        case .ndjsonPath: return lang.t("Custom NDJSON (JSON Key Paths)", "Custom NDJSON (JSON 경로 지정)")
        case .agyStreamJson: return "agy stream-json"
        case .claudeStreamJson: return "Claude stream-json"
        case .codexJsonl: return "Codex exec --json"
        }
    }
}

public enum FollowUpMode: String, Codable, CaseIterable, Sendable {
    case inlineHistory
    case nativeResume

    public func displayName(for lang: AppLanguage) -> String {
        switch self {
        case .inlineHistory: return lang.t("Inline History in Prompt (Universal)", "프롬프트 히스토리 포함 (범용)")
        case .nativeResume: return lang.t("CLI Native Session Resume", "CLI 네이티브 세션 이어가기")
        }
    }
}

public struct NDJSONRule: Codable, Equatable, Sendable {
    public var deltaPaths: [String]
    public var finalPaths: [String]
    public var sessionIdPaths: [String]
    public var errorPaths: [String]
    public var eventField: String?
    public var allowedEvents: [String]?

    public init(
        deltaPaths: [String] = ["delta.text", "delta.content", "text_delta", "choices.0.delta.content", "response"],
        finalPaths: [String] = ["result.response", "message.content", "text", "content", "output"],
        sessionIdPaths: [String] = ["conversation_id", "session_id", "thread_id"],
        errorPaths: [String] = ["error.message", "error"],
        eventField: String? = nil,
        allowedEvents: [String]? = nil
    ) {
        self.deltaPaths = deltaPaths
        self.finalPaths = finalPaths
        self.sessionIdPaths = sessionIdPaths
        self.errorPaths = errorPaths
        self.eventField = eventField
        self.allowedEvents = allowedEvents
    }
}

public struct ProviderProfile: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var icon: String
    public var enabled: Bool
    public var executable: String
    public var args: [String]
    public var model: String
    public var modelFlag: String?
    public var inputMode: InputMode
    public var outputParser: OutputParserKind
    public var ndjsonRule: NDJSONRule?
    public var followUpMode: FollowUpMode
    public var followUpArgs: [String]
    public var env: [String: String]
    public var workingDirectory: String?
    public var timeoutSeconds: Int
    public var stripAnsi: Bool

    public init(
        id: String,
        name: String,
        icon: String = "terminal",
        enabled: Bool = true,
        executable: String,
        args: [String],
        model: String = "",
        modelFlag: String? = nil,
        inputMode: InputMode = .argTemplate,
        outputParser: OutputParserKind = .plainText,
        ndjsonRule: NDJSONRule? = nil,
        followUpMode: FollowUpMode = .inlineHistory,
        followUpArgs: [String] = [],
        env: [String: String] = [:],
        workingDirectory: String? = nil,
        timeoutSeconds: Int = 60,
        stripAnsi: Bool = true
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.enabled = enabled
        self.executable = executable
        self.args = args
        self.model = model
        self.modelFlag = modelFlag
        self.inputMode = inputMode
        self.outputParser = outputParser
        self.ndjsonRule = ndjsonRule
        self.followUpMode = followUpMode
        self.followUpArgs = followUpArgs
        self.env = env
        self.workingDirectory = workingDirectory
        self.timeoutSeconds = timeoutSeconds
        self.stripAnsi = stripAnsi
    }
}

public enum ProviderTemplate: String, CaseIterable, Identifiable, Sendable {
    case agy
    case claude
    case codex
    case opencode
    case gemini
    case ollama
    case llm
    case custom

    public var id: String { rawValue }

    public func displayName(for lang: AppLanguage) -> String {
        switch self {
        case .agy: return "agy (Antigravity CLI)"
        case .claude: return "Claude Code CLI"
        case .codex: return "Codex CLI"
        case .opencode: return "OpenCode CLI"
        case .gemini: return "Gemini CLI"
        case .ollama: return lang.t("Ollama (Local LLM)", "Ollama (로컬 LLM)")
        case .llm: return "llm (Simon Willison CLI)"
        case .custom: return lang.t("Custom CLI / Shell Script", "커스텀 CLI / 셸 스크립트")
        }
    }

    public func makeProfile(idSuffix: String? = nil) -> ProviderProfile {
        let suffix = idSuffix.map { "-\($0)" } ?? ""
        switch self {
        case .agy:
            return ProviderProfile(
                id: "agy\(suffix)",
                name: "agy",
                icon: "sparkles",
                enabled: true,
                executable: "agy",
                args: [
                    "--output-format", "stream-json",
                    "--disable-slash-commands",
                    "--effort", "low",
                    "--sandbox",
                    "--print-timeout", "45s",
                    "-p", "{{prompt}}"
                ],
                model: "gemini-4-hydrogen-low",
                modelFlag: "--model",
                inputMode: .argTemplate,
                outputParser: .agyStreamJson,
                followUpMode: .nativeResume,
                followUpArgs: ["--conversation", "{{session_id}}"],
                timeoutSeconds: 60,
                stripAnsi: false
            )
        case .claude:
            return ProviderProfile(
                id: "claude\(suffix)",
                name: "Claude",
                icon: "brain.head.profile",
                enabled: true,
                executable: "claude",
                args: [
                    "-p",
                    "--output-format", "stream-json",
                    "--verbose",
                    "--include-partial-messages",
                    "--tools", "",
                    "--strict-mcp-config",
                    "--no-session-persistence",
                    "--effort", "low",
                    "{{prompt}}"
                ],
                model: "haiku",
                modelFlag: "--model",
                inputMode: .argTemplate,
                outputParser: .claudeStreamJson,
                followUpMode: .inlineHistory,
                followUpArgs: [],
                timeoutSeconds: 60,
                stripAnsi: false
            )
        case .codex:
            return ProviderProfile(
                id: "codex\(suffix)",
                name: "Codex",
                icon: "cpu",
                enabled: true,
                executable: "codex",
                args: [
                    "exec",
                    "--json",
                    "--ephemeral",
                    "--skip-git-repo-check",
                    "--ignore-user-config",
                    "-s", "read-only",
                    "-c", "model_reasoning_effort=\"low\"",
                    "-"
                ],
                model: "gpt-6-luna",
                modelFlag: "-m",
                inputMode: .stdin,
                outputParser: .codexJsonl,
                followUpMode: .inlineHistory,
                followUpArgs: [],
                timeoutSeconds: 90,
                stripAnsi: false
            )
        case .opencode:
            return ProviderProfile(
                id: "opencode\(suffix)",
                name: "OpenCode",
                icon: "chevron.left.forwardslash.chevron.right",
                enabled: true,
                executable: "opencode",
                args: ["run", "{{prompt}}"],
                model: "",
                modelFlag: "-m",
                inputMode: .argTemplate,
                outputParser: .plainText,
                followUpMode: .inlineHistory,
                followUpArgs: [],
                timeoutSeconds: 60,
                stripAnsi: true
            )
        case .gemini:
            return ProviderProfile(
                id: "gemini\(suffix)",
                name: "Gemini CLI",
                icon: "sparkle",
                enabled: false,
                executable: "gemini",
                args: ["-p", "{{prompt}}"],
                model: "",
                modelFlag: "-m",
                inputMode: .argTemplate,
                outputParser: .plainText,
                followUpMode: .inlineHistory,
                followUpArgs: [],
                timeoutSeconds: 60,
                stripAnsi: true
            )
        case .ollama:
            return ProviderProfile(
                id: "ollama\(suffix)",
                name: "Ollama",
                icon: "desktopcomputer",
                enabled: false,
                executable: "ollama",
                args: ["run", "{{model}}"],
                model: "qwen2.5:7b",
                modelFlag: nil,
                inputMode: .stdin,
                outputParser: .plainText,
                followUpMode: .inlineHistory,
                followUpArgs: [],
                timeoutSeconds: 90,
                stripAnsi: true
            )
        case .llm:
            return ProviderProfile(
                id: "llm\(suffix)",
                name: "llm CLI",
                icon: "terminal.fill",
                enabled: false,
                executable: "llm",
                args: [],
                model: "",
                modelFlag: "-m",
                inputMode: .stdin,
                outputParser: .plainText,
                followUpMode: .inlineHistory,
                followUpArgs: [],
                timeoutSeconds: 60,
                stripAnsi: true
            )
        case .custom:
            return ProviderProfile(
                id: "custom\(suffix)",
                name: "Custom CLI",
                icon: "wrench.and.screwdriver",
                enabled: true,
                executable: "/bin/zsh",
                args: ["-lc", "cat"],
                model: "",
                modelFlag: nil,
                inputMode: .stdin,
                outputParser: .plainText,
                ndjsonRule: NDJSONRule(),
                followUpMode: .inlineHistory,
                followUpArgs: [],
                timeoutSeconds: 60,
                stripAnsi: true
            )
        }
    }
}

public extension ProviderProfile {
    static var defaultCatalog: [ProviderProfile] {
        [
            ProviderTemplate.claude.makeProfile(),
            ProviderTemplate.agy.makeProfile(),
            ProviderTemplate.codex.makeProfile(),
            ProviderTemplate.opencode.makeProfile(),
            ProviderTemplate.gemini.makeProfile(),
            ProviderTemplate.ollama.makeProfile(),
            ProviderTemplate.llm.makeProfile()
        ]
    }
}
