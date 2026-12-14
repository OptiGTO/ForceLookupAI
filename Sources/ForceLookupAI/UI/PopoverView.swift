import SwiftUI

// The Command Line Tools distribution ships the property wrapper without SwiftUIMacros.
private typealias LocalFlag = SwiftUI.State<Bool>

public struct PopoverView: View {
    @ObservedObject var viewModel: LookupViewModel
    let onRequestFocus: () -> Void
    let onClose: () -> Void
    let onOpenSettings: () -> Void
    let onResize: (NSSize) -> Void

    private enum Field { case source, question }
    @FocusState private var focus: Field?
    @LocalFlag private var moreBelow = false
    private var lang: AppLanguage { viewModel.lang }
    private var editingResult: Bool { viewModel.isEditingSource && !viewModel.currentTargetText.isEmpty }
    private var isManualEntry: Bool { viewModel.isEditingSource && viewModel.currentTargetText.isEmpty }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            sourceSection
            actionBar
            Divider()
            if isManualEntry {
                manualHint
            } else {
                responseBody
                Divider()
                footerInputBar
            }
        }
        .background(Color.clear)
        .onAppear { updateFocus() }
        .onChange(of: viewModel.isEditingSource) { _, _ in updateFocus() }
        .onChange(of: viewModel.lookupID) { _, _ in updateFocus() }
    }

    private func updateFocus() {
        focus = nil
        if viewModel.isEditingSource {
            DispatchQueue.main.async {
                if viewModel.isEditingSource { focus = .source }
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(viewModel.registry.enabledProfiles) { profile in
                    Button {
                        viewModel.selectProvider(profile.id)
                    } label: {
                        let title = profile.name + (profile.model.isEmpty ? "" : " (\(profile.model))")
                        if profile.id == viewModel.activeProvider?.id {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                    .disabled(editingResult)
                }
                Divider()
                Button(lang.t("Manage CLI Providers…", "CLI 프로바이더 설정…"), action: onOpenSettings)
            } label: {
                Label(viewModel.activeProvider?.name ?? lang.t("Select CLI", "CLI 선택"),
                      systemImage: viewModel.activeProvider?.icon ?? "terminal")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .menuStyle(.borderlessButton)
            .frame(maxWidth: 135, alignment: .leading)
            .help(viewModel.activeProvider.map { [$0.name, $0.model].filter { !$0.isEmpty }.joined(separator: " · ") }
                  ?? lang.t("Choose a provider", "CLI 선택"))

            Spacer(minLength: 0)
            timing
            Button {
                viewModel.toggleLanguage()
            } label: {
                Text(lang.shortCode)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .frame(width: 32, height: 22)
                    .background(.primary.opacity(0.07), in: Capsule())
            }
            .disabled(editingResult)
            .help(lang.t("Switch to Korean", "영어로 전환"))
            .accessibilityLabel(lang.t("Switch to Korean", "영어로 전환"))

            CopyAnswerButton(title: lang.t("Copy all answers", "전체 답변 복사"), text: { viewModel.fullResult })
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(viewModel.responseText.isEmpty)
                .id(viewModel.lookupID)

            Menu {
                Button(lang.t("Compact", "작게")) { onResize(NSSize(width: 390, height: 350)) }
                Button(lang.t("Default size", "기본 크기")) { onResize(NSSize(width: 480, height: 440)) }
                    .keyboardShortcut("0", modifiers: .command)
                Button(lang.t("Large", "크게")) { onResize(NSSize(width: 700, height: 640)) }
                Divider()
                Text(lang.t("Drag any edge to resize.", "창 가장자리를 끌어 크기를 조절할 수 있습니다."))
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 25, height: 25)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(lang.t("Resize window", "창 크기 조절"))
            .accessibilityLabel(lang.t("Resize window", "창 크기 조절"))
            iconButton("xmark", lang.t("Close (⌘W / Esc)", "닫기 (⌘W / Esc)"), action: onClose)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    @ViewBuilder private var timing: some View {
        if viewModel.wasStopped {
            Text(lang.t("Stopped", "중단됨")).font(.caption).foregroundStyle(.secondary)
        } else if viewModel.fromCache {
            Label(lang.t("Cached", "캐시"), systemImage: "bolt.fill")
                .font(.caption).foregroundStyle(.secondary)
        } else if let start = viewModel.runStartDate {
            TimelineView(.periodic(from: start, by: 0.1)) { context in
                elapsedLabel(context.date.timeIntervalSince(start))
            }
        } else if viewModel.elapsedSeconds > 0 {
            elapsedLabel(viewModel.elapsedSeconds)
        }
    }

    private func elapsedLabel(_ seconds: TimeInterval) -> some View {
        Text(String(format: "%.1fs", max(0, seconds)))
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.secondary)
    }

    private func iconButton(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 25, height: 25)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    // MARK: - Source

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            if viewModel.isEditingSource {
                HStack(alignment: .center, spacing: 6) {
                    TextField(lang.t("Type or paste text", "원문을 입력하거나 붙여넣으세요"), text: $viewModel.sourceDraft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .lineLimit(1...4)
                        .focused($focus, equals: .source)
                        .onSubmit { viewModel.commitEditedSource() }
                    if editingResult {
                        Button(lang.t("Cancel", "취소")) { viewModel.discardSourceEdit() }
                            .controlSize(.small)
                    }
                    Button(lang.t("Run", "실행")) { viewModel.commitEditedSource() }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .disabled(!viewModel.canSubmitSource)
                        .help(lang.t("Run (Return)", "실행 (Enter)"))
                }
                .padding(.vertical, 3)
            } else {
                HStack(alignment: .top, spacing: 4) {
                    if viewModel.showFullSource {
                        ScrollView {
                            sourceText(expanded: true)
                        }
                        .frame(maxHeight: 100)
                    } else {
                        sourceText(expanded: false)
                    }
                    if viewModel.extracted?.selectedText != nil && viewModel.currentTargetText.count > 28 {
                        let count = viewModel.currentTargetText.count
                        Button(lang.t("\(count) chars", "\(count)자")) { viewModel.showFullSource.toggle() }
                            .buttonStyle(.plain)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize()
                            .frame(height: 25)
                            .help(lang.t("Show the full text sent for lookup", "조회 원문 전체 확인"))
                    }
                    if viewModel.currentTargetText.count > 28 || viewModel.currentTargetText.contains("\n") || viewModel.currentContextSentence != nil {
                        iconButton(viewModel.showFullSource ? "chevron.up" : "chevron.down",
                                   viewModel.showFullSource ? lang.t("Collapse source", "원문 접기") : lang.t("Expand source", "원문 펼치기")) {
                            viewModel.showFullSource.toggle()
                        }
                    }
                    iconButton("pencil", lang.t("Edit source (⌘E)", "원문 편집 (⌘E)")) {
                        onRequestFocus()
                        viewModel.beginEditingSource()
                    }
                    .keyboardShortcut("e", modifiers: .command)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.046), in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            if focus == .source {
                RoundedRectangle(cornerRadius: 9).stroke(Color.accentColor.opacity(0.7), lineWidth: 1.5)
            }
        }
        .padding(.horizontal, 12)
    }

    private func sourceText(expanded: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(viewModel.currentTargetText)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(expanded ? nil : 2)
                .frame(minHeight: 24, alignment: .leading)
            if let context = viewModel.currentContextSentence, !context.isEmpty {
                Text(context)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(expanded ? nil : 1)
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actionBar: some View {
        HStack(spacing: 6) {
            if viewModel.extracted?.hasBothWordAndSentence == true {
                Picker(lang.t("Scope", "조회 범위"), selection: Binding(
                    get: { viewModel.scope }, set: { viewModel.switchScope($0) }
                )) {
                    ForEach(LookupScope.allCases, id: \.self) { scope in
                        Text(scope.displayName(for: lang)).tag(scope)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .fixedSize()
                Divider().frame(height: 15)
            }
            ViewThatFits(in: .horizontal) {
                presets(showIcons: true)
                presets(showIcons: false)
                Picker(lang.t("Action", "조회 방식"), selection: Binding(
                    get: { viewModel.selectedActionId }, set: { viewModel.selectAction($0) }
                )) {
                    ForEach(viewModel.settings.actionPresets) { preset in
                        Label(preset.name, systemImage: preset.icon).tag(preset.id)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            Spacer(minLength: 0)
        }
        .disabled(editingResult)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func presets(showIcons: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(viewModel.settings.actionPresets) { preset in
                let selected = preset.id == viewModel.selectedActionId
                Button {
                    viewModel.selectAction(preset.id)
                } label: {
                    HStack(spacing: 4) {
                        if showIcons { Image(systemName: preset.icon).font(.system(size: 11)) }
                        Text(preset.name).font(.system(size: 12, weight: selected ? .semibold : .regular))
                    }
                    .padding(.horizontal, showIcons ? 9 : 7)
                    .frame(height: 24)
                    .foregroundStyle(selected ? Color.accentColor : .primary)
                    .background(selected ? Color.accentColor.opacity(0.15) : Color.clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .fixedSize()
    }

    private var manualHint: some View {
        VStack(spacing: 9) {
            Image(systemName: "text.cursor")
                .font(.system(size: 24))
                .foregroundStyle(.secondary)
            Text(lang.t("Enter text above and press Return.", "위에 원문을 입력하고 Enter를 누르세요."))
                .font(.system(size: 14, weight: .medium))
            Text(lang.t("Choose an action before running.", "실행 전에 번역이나 설명 방식을 선택할 수 있어요."))
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Answers

    private var responseBody: some View {
        ScrollViewReader { proxy in
            GeometryReader { viewport in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        primaryAnswer
                        ForEach(viewModel.followUpTurns) { turn in
                            followUp(turn).id(turn.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(15)
                    .id("answerStart")
                    .background {
                        GeometryReader { content in
                            Color.clear.preference(key: MoreBelowKey.self, value:
                                content.frame(in: .named("answers")).maxY > viewport.size.height + 44)
                        }
                    }
                    Color.clear.frame(height: 1).id("answerEnd")
                }
                .coordinateSpace(name: "answers")
                .onPreferenceChange(MoreBelowKey.self) { moreBelow = $0 }
                .overlay(alignment: .bottomTrailing) {
                    if moreBelow {
                        iconButton("arrow.down", lang.t("Jump to latest", "맨 아래로 이동")) {
                            proxy.scrollTo("answerEnd", anchor: .bottom)
                        }
                        .padding(3)
                        .background(.regularMaterial, in: Circle())
                        .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
                        .padding(12)
                    }
                }
                // Keep the reader's place as text streams in. Navigate only for a new lookup or question.
                .onChange(of: viewModel.lookupID) { _, _ in
                    proxy.scrollTo("answerStart", anchor: .top)
                }
                .onChange(of: viewModel.followUpTurns.last?.id) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .top) }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder private var primaryAnswer: some View {
        if !viewModel.responseText.isEmpty {
            MarkdownView(viewModel.responseText, language: lang).equatable()
        }
        if let error = viewModel.errorMessage {
            VStack(alignment: .leading, spacing: 8) {
                Label(lang.t("Couldn’t finish the lookup", "조회를 완료하지 못했습니다"), systemImage: "exclamationmark.triangle")
                    .font(.headline)
                Text(error).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                HStack {
                    Button(lang.t("Retry", "다시 시도")) { viewModel.retry() }
                        .disabled(viewModel.isStreaming || viewModel.isEditingSource)
                    Button(lang.t("CLI Settings", "CLI 설정 열기"), action: onOpenSettings)
                }
                .controlSize(.small)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
        } else if viewModel.isStreaming && viewModel.followUpTurns.isEmpty {
            progress(viewModel.responseText.isEmpty ? lang.t("Waiting for an answer…", "답변을 기다리는 중…") : lang.t("Writing…", "작성 중…"))
        } else if viewModel.wasStopped && viewModel.responseText.isEmpty {
            Text(lang.t("Stopped before an answer arrived. Use Retry to start again.", "답변을 받기 전에 중단했습니다. 다시 시도할 수 있습니다."))
                .foregroundStyle(.secondary)
        }
    }

    private func progress(_ title: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(title).font(.callout).foregroundStyle(.secondary)
        }
    }

    private func followUp(_ turn: ChatTurn) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(turn.question)
                    .font(.system(size: 13, weight: .semibold))
                    .textSelection(.enabled)
                Spacer()
                if !turn.answer.isEmpty {
                    CopyAnswerButton(title: lang.t("Copy this answer", "이 답변만 복사"), text: { turn.answer })
                }
            }
            if !turn.answer.isEmpty { MarkdownView(turn.answer, language: lang).equatable() }
            if let error = turn.errorMessage {
                Text(error).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            } else if turn.isStreaming {
                progress(lang.t("Writing…", "작성 중…"))
            }
        }
    }

    private var footerInputBar: some View {
        HStack(spacing: 7) {
            if !viewModel.isStreaming && viewModel.followUpTurns.isEmpty && viewModel.errorMessage == nil {
                iconButton("arrow.clockwise", lang.t("Retry (⌘R)", "다시 시도 (⌘R)")) {
                    viewModel.retry()
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(viewModel.isEditingSource)
            }
            TextField(lang.t("Ask a follow-up", "추가 질문 입력"), text: $viewModel.followUpInput, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .lineLimit(1...3)
                .focused($focus, equals: .question)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
                .onTapGesture {
                    onRequestFocus()
                    focus = .question
                }
                .onSubmit { viewModel.sendFollowUp() }
                .disabled(!viewModel.canFollowUp)
            if viewModel.isStreaming {
                iconButton("stop.fill", lang.t("Stop (⌘.)", "생성 중단 (⌘.)")) {
                    viewModel.stopGeneration()
                }
                .keyboardShortcut(".", modifiers: .command)
                .foregroundStyle(.primary)
                .background(Color.primary.opacity(0.1), in: Circle())
            } else {
                iconButton("arrow.up", lang.t("Send (Return)", "전송 (Enter)")) {
                    viewModel.sendFollowUp()
                }
                .foregroundStyle(viewModel.canSendFollowUp ? Color.white : .secondary)
                .background(viewModel.canSendFollowUp ? Color.accentColor : Color.primary.opacity(0.07), in: Circle())
                .disabled(!viewModel.canSendFollowUp)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }
}

private struct MoreBelowKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = nextValue() }
}

struct CopyAnswerButton: View {
    let title: String
    let text: () -> String
    @LocalFlag private var copied = false

    var body: some View {
        Button {
            let value = text()
            guard !value.isEmpty else { return }
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setString(value, forType: .string)
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(copied ? Color.green : .secondary)
                .frame(width: 25, height: 25)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .task(id: copied) {
            guard copied else { return }
            do {
                try await Task.sleep(for: .seconds(1.2))
                copied = false
            } catch { return }
        }
    }
}
