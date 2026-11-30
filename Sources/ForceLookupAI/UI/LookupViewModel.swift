import Foundation
import SwiftUI

public struct ChatTurn: Identifiable, Equatable {
    public let id = UUID()
    public let question: String
    public var answer: String
    public var isStreaming: Bool
    public var errorMessage: String?
}

@MainActor
public final class LookupViewModel: ObservableObject {
    @Published public var extracted: ExtractedText?
    @Published public var editableSourceText: String = ""
    @Published public var isEditingSource: Bool = false
    @Published public var scope: LookupScope = .word
    @Published public var selectedActionId: String
    @Published public var selectedProviderId: String

    @Published public var responseText: String = ""
    @Published public var statusMessage: String = ""
    @Published public var errorMessage: String?
    @Published public var isStreaming: Bool = false
    @Published public var isPinned: Bool = false
    @Published public var fromCache: Bool = false
    @Published public var elapsedSeconds: Double = 0
    @Published public var ttftSeconds: Double?

    @Published public var followUpInput: String = ""
    @Published public var followUpTurns: [ChatTurn] = []
    @Published public var copiedFeedback: Bool = false
    @Published public var showFullSource: Bool = false

    public let settings: AppSettings
    public let registry: ProviderRegistry
    public var onLanguageDidChange: (() -> Void)?
    private let cache = ResponseCache(capacity: 100)

    private var activeHandle: CLIExecutionHandle?
    private var activeRunID = UUID()
    private var activeSessionId: String?
    private var elapsedTimer: Timer?
    private var runStartDate: Date?

    public init(settings: AppSettings, registry: ProviderRegistry) {
        self.settings = settings
        self.registry = registry
        self.selectedActionId = settings.defaultActionId
        self.selectedProviderId = registry.defaultProfile(preferredId: settings.defaultProviderId)?.id
            ?? settings.defaultProviderId
    }

    public var lang: AppLanguage {
        settings.language
    }

    public var activeProvider: ProviderProfile? {
        registry.profile(id: selectedProviderId) ?? registry.defaultProfile(preferredId: settings.defaultProviderId)
    }

    public var currentTargetText: String {
        let manual = editableSourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manual.isEmpty {
            return manual
        }
        return extracted?.targetText(for: scope) ?? ""
    }

    public var currentContextSentence: String? {
        guard let extracted else { return nil }
        if editableSourceText.trimmingCharacters(in: .whitespacesAndNewlines) != extracted.targetText(for: scope) {
            return nil
        }
        return extracted.contextSentence(for: scope)
    }

    public func toggleLanguage() {
        settings.toggleLanguage()
        objectWillChange.send()
        onLanguageDidChange?()

        // Re-run current lookup immediately in the newly selected language if text is present
        let target = currentTargetText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !target.isEmpty && !isEditingSource {
            followUpTurns = []
            activeSessionId = nil
            runPrimaryLookup(ignoreCache: false)
        }
    }

    public func startLookup(extracted: ExtractedText) {
        cancelCurrent()
        self.extracted = extracted
        self.followUpTurns = []
        self.activeSessionId = nil
        self.isEditingSource = false

        if extracted.selectedText != nil {
            self.scope = .sentence
        } else if extracted.word != nil {
            self.scope = .word
        } else {
            self.scope = .sentence
        }

        self.editableSourceText = extracted.targetText(for: self.scope)
        self.selectedActionId = settings.defaultActionId
        if registry.profile(id: selectedProviderId)?.enabled != true {
            self.selectedProviderId = registry.defaultProfile(preferredId: settings.defaultProviderId)?.id ?? selectedProviderId
        }

        runPrimaryLookup(ignoreCache: false)
    }

    public func startManualPrompt(initialText: String = "") {
        cancelCurrent()
        let item = ExtractedText(
            word: nil,
            sentence: initialText,
            selectedText: initialText.isEmpty ? nil : initialText,
            sourceAppName: nil,
            sourceBundleId: nil,
            method: .manual
        )
        self.extracted = item
        self.editableSourceText = initialText
        self.isEditingSource = initialText.isEmpty
        self.followUpTurns = []
        self.activeSessionId = nil
        self.responseText = ""
        self.errorMessage = nil
        self.statusMessage = initialText.isEmpty
            ? lang.t("Type text and press Enter to run", "텍스트를 입력하고 Enter를 누르세요")
            : ""
        if !initialText.isEmpty {
            runPrimaryLookup(ignoreCache: false)
        }
    }

    public func switchScope(_ newScope: LookupScope) {
        guard newScope != scope else { return }
        scope = newScope
        if let extracted {
            editableSourceText = extracted.targetText(for: newScope)
        }
        followUpTurns = []
        activeSessionId = nil
        runPrimaryLookup(ignoreCache: false)
    }

    public func selectAction(_ actionId: String) {
        selectedActionId = actionId
        followUpTurns = []
        activeSessionId = nil
        runPrimaryLookup(ignoreCache: false)
    }

    public func selectProvider(_ providerId: String) {
        selectedProviderId = providerId
        followUpTurns = []
        activeSessionId = nil
        runPrimaryLookup(ignoreCache: false)
    }

    public func commitEditedSource() {
        isEditingSource = false
        followUpTurns = []
        activeSessionId = nil
        runPrimaryLookup(ignoreCache: true)
    }

    public func retry() {
        runPrimaryLookup(ignoreCache: true)
    }

    public func cancelCurrent() {
        activeRunID = UUID()
        activeHandle?.cancel()
        activeHandle = nil
        stopTimer()
        isStreaming = false
        for i in followUpTurns.indices where followUpTurns[i].isStreaming {
            followUpTurns[i].isStreaming = false
        }
    }

    public func runPrimaryLookup(ignoreCache: Bool) {
        cancelCurrent()

        let currentLang = settings.language
        let target = currentTargetText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else {
            self.responseText = ""
            self.errorMessage = currentLang.t(
                "No text extracted. Type text directly or select text and try again.",
                "추출된 텍스트가 없습니다. 텍스트를 직접 입력하거나 드래그 후 다시 시도하세요."
            )
            self.isEditingSource = true
            return
        }

        guard let provider = activeProvider else {
            self.errorMessage = currentLang.t(
                "No enabled CLI provider. Add or enable one in Settings.",
                "활성화된 CLI 프로바이더가 없습니다. 설정에서 CLI를 추가/활성화하세요."
            )
            return
        }

        let preset = settings.actionPreset(id: selectedActionId)
        let context = currentContextSentence
        let cacheKey = CacheKey(
            language: currentLang,
            providerId: provider.id,
            model: provider.model,
            actionId: preset.id,
            targetText: target,
            contextSentence: context
        )

        if !ignoreCache, let cached = cache.get(cacheKey) {
            self.responseText = cached.text
            self.activeSessionId = cached.sessionId
            self.errorMessage = nil
            self.statusMessage = ""
            self.fromCache = true
            self.elapsedSeconds = 0
            self.ttftSeconds = 0
            return
        }

        let renderedPrompt = preset.renderPrompt(targetText: target, contextSentence: context, language: currentLang)
        let request = PromptRequest(
            targetText: target,
            contextSentence: context,
            actionName: preset.name,
            systemPrompt: preset.systemPrompt,
            renderedPrompt: renderedPrompt,
            sessionId: nil,
            isFollowUp: false
        )

        self.responseText = ""
        self.errorMessage = nil
        self.statusMessage = currentLang.t("Running \(provider.name)...", "\(provider.name) 실행 중...")
        self.fromCache = false
        self.isStreaming = true
        self.ttftSeconds = nil
        self.elapsedSeconds = 0

        let runID = UUID()
        self.activeRunID = runID
        startTimer()

        self.activeHandle = CLIProcessRunner.run(
            profile: provider,
            request: request,
            onEvent: { [weak self] event in
                Task { @MainActor [weak self] in
                    guard let self, self.activeRunID == runID else { return }
                    self.handlePrimaryEvent(event)
                }
            },
            onComplete: { [weak self] result in
                Task { @MainActor [weak self] in
                    guard let self, self.activeRunID == runID else { return }
                    self.stopTimer()
                    self.isStreaming = false
                    self.activeHandle = nil
                    switch result {
                    case .success:
                        self.statusMessage = ""
                        let cleaned = self.responseText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if cleaned.isEmpty && self.errorMessage == nil {
                            self.errorMessage = currentLang.t(
                                "\(provider.name) returned an empty response.",
                                "\(provider.name)에서 빈 응답이 반환되었습니다."
                            )
                        } else if !cleaned.isEmpty {
                            self.cache.set(cacheKey, text: cleaned, sessionId: self.activeSessionId)
                        }
                    case .failure(let error):
                        if case CLIProcessError.cancelled = error {
                            self.statusMessage = currentLang.t("Cancelled", "취소됨")
                        } else {
                            self.errorMessage = error.localizedDescription
                            self.statusMessage = ""
                        }
                    }
                }
            }
        )
    }

    public func sendFollowUp() {
        let question = followUpInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, let provider = activeProvider else { return }
        followUpInput = ""
        cancelCurrent()

        let currentLang = settings.language
        let turnIndex = followUpTurns.count
        followUpTurns.append(ChatTurn(question: question, answer: "", isStreaming: true, errorMessage: nil))

        let useNativeSession = (provider.followUpMode == .nativeResume && !(activeSessionId?.isEmpty ?? true))
        let renderedPrompt: String
        if useNativeSession {
            renderedPrompt = question
        } else {
            if currentLang == .en {
                var history = "[Original Text]\n\(currentTargetText)"
                if let ctx = currentContextSentence, !ctx.isEmpty {
                    history += "\n\n[Context]\n\(ctx)"
                }
                history += "\n\n[Previous Response]\n\(responseText)"
                for prev in followUpTurns.dropLast() {
                    history += "\n\n[Follow-up Question]\n\(prev.question)\n[Response]\n\(prev.answer)"
                }
                history += "\n\n[New Question]\n\(question)\n\nContinue from the context above and answer concisely in English."
                renderedPrompt = history
            } else {
                var history = "[원문 텍스트]\n\(currentTargetText)"
                if let ctx = currentContextSentence, !ctx.isEmpty {
                    history += "\n\n[문맥]\n\(ctx)"
                }
                history += "\n\n[이전 응답]\n\(responseText)"
                for prev in followUpTurns.dropLast() {
                    history += "\n\n[사용자 추가 질문]\n\(prev.question)\n[응답]\n\(prev.answer)"
                }
                history += "\n\n[새 질문]\n\(question)\n\n위 문맥을 이어받아 한국어로 간결하고 정확하게 답해줘."
                renderedPrompt = history
            }
        }

        let request = PromptRequest(
            targetText: question,
            contextSentence: currentContextSentence,
            actionName: currentLang.t("Follow-up", "추가 질문"),
            systemPrompt: currentLang.t(
                "Continue the previous translation/explanation conversation concisely.",
                "이전 번역/설명 대화의 문맥을 이어받아 간결하게 답변하라."
            ),
            renderedPrompt: renderedPrompt,
            sessionId: useNativeSession ? activeSessionId : nil,
            isFollowUp: useNativeSession
        )

        self.isStreaming = true
        self.statusMessage = currentLang.t("\(provider.name) answering...", "\(provider.name) 답변 중...")
        let runID = UUID()
        self.activeRunID = runID
        startTimer()

        self.activeHandle = CLIProcessRunner.run(
            profile: provider,
            request: request,
            onEvent: { [weak self] event in
                Task { @MainActor [weak self] in
                    guard let self, self.activeRunID == runID, self.followUpTurns.indices.contains(turnIndex) else { return }
                    switch event {
                    case .delta(let text):
                        self.statusMessage = ""
                        self.followUpTurns[turnIndex].answer += text
                    case .replaceFinal(let text):
                        self.statusMessage = ""
                        self.followUpTurns[turnIndex].answer = text
                    case .sessionId(let sid):
                        self.activeSessionId = sid
                    case .status(let msg):
                        if self.followUpTurns[turnIndex].answer.isEmpty {
                            self.statusMessage = msg
                        }
                    case .error(let msg):
                        self.followUpTurns[turnIndex].errorMessage = msg
                    }
                }
            },
            onComplete: { [weak self] result in
                Task { @MainActor [weak self] in
                    guard let self, self.activeRunID == runID else { return }
                    self.stopTimer()
                    self.isStreaming = false
                    self.activeHandle = nil
                    self.statusMessage = ""
                    if self.followUpTurns.indices.contains(turnIndex) {
                        self.followUpTurns[turnIndex].isStreaming = false
                        if case .failure(let error) = result {
                            if case CLIProcessError.cancelled = error {
                                // ignore
                            } else {
                                self.followUpTurns[turnIndex].errorMessage = error.localizedDescription
                            }
                        }
                    }
                }
            }
        )
    }

    public func copyFullResult() {
        var chunks: [String] = []
        if !responseText.isEmpty { chunks.append(responseText) }
        for turn in followUpTurns where !turn.answer.isEmpty {
            chunks.append("Q: \(turn.question)\n\(turn.answer)")
        }
        let text = chunks.joined(separator: "\n\n---\n\n")
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func handlePrimaryEvent(_ event: StreamEvent) {
        switch event {
        case .delta(let text):
            if ttftSeconds == nil, let start = runStartDate {
                ttftSeconds = Date().timeIntervalSince(start)
            }
            statusMessage = ""
            responseText += text
        case .replaceFinal(let text):
            if ttftSeconds == nil, let start = runStartDate {
                ttftSeconds = Date().timeIntervalSince(start)
            }
            statusMessage = ""
            responseText = text
        case .sessionId(let sid):
            activeSessionId = sid
        case .status(let msg):
            if responseText.isEmpty {
                statusMessage = msg
            }
        case .error(let msg):
            errorMessage = msg
        }
    }

    private func startTimer() {
        stopTimer()
        let start = Date()
        runStartDate = start
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let s = self.runStartDate else { return }
                self.elapsedSeconds = Date().timeIntervalSince(s)
            }
        }
    }

    private func stopTimer() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        if let start = runStartDate {
            elapsedSeconds = Date().timeIntervalSince(start)
        }
    }
}
