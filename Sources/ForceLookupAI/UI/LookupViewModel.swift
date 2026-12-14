import Foundation
import SwiftUI
import Combine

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
    @Published public private(set) var isEditingSource = false
    @Published public var sourceDraft = ""
    @Published public private(set) var lookupID = UUID()
    @Published public private(set) var wasStopped = false
    @Published public var scope: LookupScope = .word
    @Published public var selectedActionId: String
    @Published public var selectedProviderId: String

    @Published public var responseText: String = ""
    @Published public var statusMessage: String = ""
    @Published public var errorMessage: String?
    @Published public var isStreaming: Bool = false
    @Published public var fromCache: Bool = false
    @Published public var elapsedSeconds: Double = 0
    @Published public var ttftSeconds: Double?

    @Published public var followUpInput: String = ""
    @Published public var followUpTurns: [ChatTurn] = []
    @Published public var showFullSource: Bool = false

    public let settings: AppSettings
    public let registry: ProviderRegistry
    public var onLanguageDidChange: (() -> Void)?
    private let cache = ResponseCache(capacity: 100)

    private var observers = Set<AnyCancellable>()
    private var activeHandle: CLIExecutionHandle?
    private var activeRunID = UUID()
    private var activeSessionId: String?
    private(set) var runStartDate: Date?

    public init(settings: AppSettings, registry: ProviderRegistry) {
        self.settings = settings
        self.registry = registry
        self.selectedActionId = settings.defaultActionId
        self.selectedProviderId = registry.defaultProfile(preferredId: settings.defaultProviderId)?.id
            ?? settings.defaultProviderId

        // Invalidate old answers after a provider or preset is edited in Settings.
        registry.$profiles.dropFirst().sink { [weak self] _ in
            self?.cache.clear()
            self?.objectWillChange.send()
        }.store(in: &observers)
        settings.$actionPresets.dropFirst().sink { [weak self] _ in
            self?.cache.clear()
            self?.objectWillChange.send()
        }.store(in: &observers)
    }

    public var lang: AppLanguage {
        settings.language
    }

    public var activeProvider: ProviderProfile? {
        guard let profile = registry.profile(id: selectedProviderId), profile.enabled else { return nil }
        return profile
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
            runPrimaryLookup(ignoreCache: false)
        }
    }

    public var canSubmitSource: Bool {
        !sourceDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var canFollowUp: Bool {
        !isEditingSource && !responseText.isEmpty && errorMessage == nil && activeProvider != nil
    }

    public var canSendFollowUp: Bool {
        canFollowUp && !isStreaming && !followUpInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func prepareLookup(_ item: ExtractedText) {
        cancelCurrent()
        extracted = item
        scope = item.selectedText == nil && item.word != nil ? .word : .sentence
        editableSourceText = item.targetText(for: scope)
        sourceDraft = ""
        isEditingSource = false
        showFullSource = false
        followUpInput = ""
        followUpTurns = []
        activeSessionId = nil
        selectedActionId = settings.actionPreset(id: settings.defaultActionId).id
        selectedProviderId = registry.defaultProfile(preferredId: settings.defaultProviderId)?.id ?? settings.defaultProviderId
    }

    public func startLookup(extracted: ExtractedText) {
        prepareLookup(extracted)
        runPrimaryLookup(ignoreCache: false)
    }

    public func startManualPrompt(initialText: String = "") {
        let text = initialText.trimmingCharacters(in: .whitespacesAndNewlines)
        prepareLookup(ExtractedText(
            word: nil, sentence: text, selectedText: text.isEmpty ? nil : text,
            sourceAppName: nil, sourceBundleId: nil, method: .manual
        ))
        if !text.isEmpty {
            runPrimaryLookup(ignoreCache: false)
            return
        }
        lookupID = UUID()
        isEditingSource = true
        responseText = ""
        fromCache = false
        wasStopped = false
        elapsedSeconds = 0
        ttftSeconds = nil
        errorMessage = nil
        statusMessage = ""
    }

    public func switchScope(_ newScope: LookupScope) {
        guard !isEditingSource, newScope != scope, let extracted else { return }
        scope = newScope
        editableSourceText = extracted.targetText(for: newScope)
        showFullSource = false
        runPrimaryLookup(ignoreCache: false)
    }

    public func selectAction(_ actionId: String) {
        guard actionId != selectedActionId, !isEditingSource || currentTargetText.isEmpty else { return }
        selectedActionId = actionId
        if !isEditingSource { runPrimaryLookup(ignoreCache: false) }
    }

    public func selectProvider(_ providerId: String) {
        guard registry.profile(id: providerId)?.enabled == true, providerId != selectedProviderId,
              !isEditingSource || currentTargetText.isEmpty else { return }
        selectedProviderId = providerId
        if !isEditingSource { runPrimaryLookup(ignoreCache: false) }
    }

    public func beginEditingSource() {
        guard !isEditingSource else { return }
        sourceDraft = currentTargetText
        isEditingSource = true
    }

    @discardableResult
    public func discardSourceEdit() -> Bool {
        guard isEditingSource, !currentTargetText.isEmpty else { return false }
        isEditingSource = false
        sourceDraft = ""
        return true
    }

    public func commitEditedSource() {
        guard isEditingSource, canSubmitSource else { return }
        let text = sourceDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditingSource = false
        sourceDraft = ""
        guard text != currentTargetText else { return }
        editableSourceText = text
        showFullSource = false
        runPrimaryLookup(ignoreCache: false)
    }

    public func retry() {
        guard !isEditingSource, !isStreaming else { return }
        if activeProvider == nil, let fallback = registry.defaultProfile(preferredId: settings.defaultProviderId) {
            selectedProviderId = fallback.id
        }
        runPrimaryLookup(ignoreCache: true)
    }

    public func stopGeneration() {
        guard isStreaming else { return }
        cancelCurrent()
        statusMessage = ""
        wasStopped = true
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
        lookupID = UUID()
        wasStopped = false
        followUpTurns = []
        followUpInput = ""
        activeSessionId = nil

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
            responseText = ""
            fromCache = false
            elapsedSeconds = 0
            statusMessage = ""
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

        self.activeHandle = runStreaming(
            profile: provider,
            request: request,
            onEvent: { [weak self] event in
                guard let self, self.activeRunID == runID else { return }
                self.handlePrimaryEvent(event)
            },
            onComplete: { [weak self] result in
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
                    } else if !cleaned.isEmpty && self.errorMessage == nil,
                              self.activeProvider == provider, self.settings.actionPreset(id: preset.id) == preset {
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
        )
    }

    public func sendFollowUp() {
        let question = followUpInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSendFollowUp, let provider = activeProvider else { return }
        wasStopped = false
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
        self.fromCache = false
        self.statusMessage = currentLang.t("\(provider.name) answering...", "\(provider.name) 답변 중...")
        let runID = UUID()
        self.activeRunID = runID
        startTimer()

        self.activeHandle = runStreaming(
            profile: provider,
            request: request,
            onEvent: { [weak self] event in
                guard let self, self.activeRunID == runID, self.followUpTurns.indices.contains(turnIndex) else { return }
                switch event {
                case .delta(let text):
                    if !self.statusMessage.isEmpty { self.statusMessage = "" }
                    self.followUpTurns[turnIndex].answer += text
                case .replaceFinal(let text):
                    if !self.statusMessage.isEmpty { self.statusMessage = "" }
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
            },
            onComplete: { [weak self] result in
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
        )
    }

    public var fullResult: String {
        var chunks: [String] = []
        if !responseText.isEmpty { chunks.append(responseText) }
        for turn in followUpTurns where !turn.answer.isEmpty {
            chunks.append("Q: \(turn.question)\n\(turn.answer)")
        }
        return chunks.joined(separator: "\n\n---\n\n")
    }

    private func handlePrimaryEvent(_ event: StreamEvent) {
        switch event {
        case .delta(let text):
            if ttftSeconds == nil, let start = runStartDate {
                ttftSeconds = Date().timeIntervalSince(start)
            }
            if !statusMessage.isEmpty { statusMessage = "" }
            responseText += text
        case .replaceFinal(let text):
            if ttftSeconds == nil, let start = runStartDate {
                ttftSeconds = Date().timeIntervalSince(start)
            }
            if !statusMessage.isEmpty { statusMessage = "" }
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

    private func runStreaming(
        profile: ProviderProfile,
        request: PromptRequest,
        onEvent: @escaping @MainActor @Sendable (StreamEvent) -> Void,
        onComplete: @escaping @MainActor @Sendable (Result<Void, Error>) -> Void
    ) -> CLIExecutionHandle {
        let delivery = StreamDelivery(onEvent: onEvent, onComplete: onComplete)
        return CLIProcessRunner.run(
            profile: profile,
            request: request,
            onEvent: { delivery.receive($0) },
            onComplete: { delivery.finish($0) }
        )
    }

    private func startTimer() {
        runStartDate = Date()
    }

    private func stopTimer() {
        if let start = runStartDate {
            elapsedSeconds = Date().timeIntervalSince(start)
            runStartDate = nil
        }
    }
}
