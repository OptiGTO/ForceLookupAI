import SwiftUI

public struct PopoverView: View {
    @ObservedObject var viewModel: LookupViewModel
    let onRequestFocus: () -> Void
    let onClose: () -> Void
    let onOpenSettings: () -> Void

    private var lang: AppLanguage { viewModel.settings.language }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.4)
            sourceSection
            actionBar
            Divider().opacity(0.4)
            responseBody
            Divider().opacity(0.4)
            footerInputBar
        }
        .background(Color.clear)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            // Provider dropdown switcher (supports ALL user-configured CLIs)
            Menu {
                ForEach(viewModel.registry.enabledProfiles) { profile in
                    Button {
                        viewModel.selectProvider(profile.id)
                    } label: {
                        HStack {
                            Text(profile.name + (profile.model.isEmpty ? "" : " (\(profile.model))"))
                            if profile.id == viewModel.selectedProviderId {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
                Divider()
                Button(lang.t("Manage CLI Providers...", "CLI 프로바이더 설정...")) {
                    onOpenSettings()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: viewModel.activeProvider?.icon ?? "terminal")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tint)
                    Text(viewModel.activeProvider?.name ?? lang.t("Select CLI", "CLI 선택"))
                        .font(.system(size: 12, weight: .semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.07))
                .clipShape(Capsule())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // Word / Sentence scope toggle when both exist
            if viewModel.extracted?.hasBothWordAndSentence == true {
                HStack(spacing: 2) {
                    ForEach(LookupScope.allCases, id: \.self) { s in
                        Button {
                            viewModel.switchScope(s)
                        } label: {
                            Text(s.displayName(for: lang))
                                .font(.system(size: 11, weight: viewModel.scope == s ? .semibold : .regular))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(viewModel.scope == s ? Color.accentColor.opacity(0.22) : Color.clear)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Color.primary.opacity(0.05))
                .clipShape(Capsule())
            }

            Spacer()

            // Timing / cache badge
            if viewModel.fromCache {
                Text(lang.t("Cached", "캐시"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())
            } else if viewModel.elapsedSeconds > 0 {
                Text(String(format: "%.1fs", viewModel.elapsedSeconds))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            // Instant EN / KO language switcher
            Button {
                viewModel.toggleLanguage()
            } label: {
                Text(lang.shortCode)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(Color.primary.opacity(0.08))
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(lang.t("Switch language (EN ↔ KO)", "언어 전환 (EN ↔ KO)"))

            Button {
                viewModel.copyFullResult()
                viewModel.copiedFeedback = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    viewModel.copiedFeedback = false
                }
            } label: {
                Image(systemName: viewModel.copiedFeedback ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12))
                    .foregroundStyle(viewModel.copiedFeedback ? .green : .secondary)
            }
            .buttonStyle(.plain)
            .help(lang.t("Copy result", "결과 복사"))

            Button {
                viewModel.isPinned.toggle()
            } label: {
                Image(systemName: viewModel.isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 12))
                    .foregroundStyle(viewModel.isPinned ? Color.accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .help(viewModel.isPinned ? lang.t("Unpin", "고정 해제") : lang.t("Pin window", "창 고정"))

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(lang.t("Close (Esc)", "닫기 (Esc)"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    // MARK: - Source Text Bar

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            if viewModel.isEditingSource {
                HStack(spacing: 6) {
                    TextField(
                        lang.t("Enter text to translate or explain...", "번역 또는 설명할 텍스트 입력..."),
                        text: $viewModel.editableSourceText
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12.5))
                    .onSubmit {
                        viewModel.commitEditedSource()
                    }
                    Button(lang.t("Run", "실행")) {
                        viewModel.commitEditedSource()
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                }
            } else {
                HStack(alignment: .top, spacing: 6) {
                    Text(viewModel.currentTargetText)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(viewModel.showFullSource ? 8 : 2)
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .onTapGesture {
                            viewModel.showFullSource.toggle()
                        }

                    Button {
                        onRequestFocus()
                        viewModel.isEditingSource = true
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(lang.t("Edit text and re-run", "텍스트 편집 후 재실행"))
                }

                if let ctx = viewModel.currentContextSentence, !ctx.isEmpty {
                    Text("\(lang.t("Context", "문맥")): \(ctx)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(viewModel.showFullSource ? 4 : 1)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.03))
    }

    // MARK: - Action Presets Bar

    private var actionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(viewModel.settings.actionPresets) { preset in
                    let isSelected = viewModel.selectedActionId == preset.id
                    Button {
                        viewModel.selectAction(preset.id)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: preset.icon)
                                .font(.system(size: 10.5))
                            Text(preset.name)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(isSelected ? Color.accentColor.opacity(0.20) : Color.primary.opacity(0.05))
                        .foregroundStyle(isSelected ? Color.accentColor : .primary)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
    }

    // MARK: - Main Streaming Response Body

    private var responseBody: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let error = viewModel.errorMessage {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(lang.t("Error", "오류 발생"), systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.orange)
                            Text(error)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                            HStack(spacing: 8) {
                                Button(lang.t("Retry", "다시 시도")) {
                                    viewModel.retry()
                                }
                                .controlSize(.small)
                                Button(lang.t("CLI Settings", "CLI 설정 열기")) {
                                    onOpenSettings()
                                }
                                .controlSize(.small)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    } else if viewModel.responseText.isEmpty && viewModel.isStreaming {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text(viewModel.statusMessage.isEmpty ? lang.t("Generating response...", "응답 생성 중...") : viewModel.statusMessage)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button(lang.t("Stop", "중단")) {
                                viewModel.cancelCurrent()
                            }
                            .controlSize(.small)
                        }
                        .padding(.vertical, 12)
                    } else if !viewModel.responseText.isEmpty {
                        MarkdownView(viewModel.responseText)
                        if viewModel.isStreaming && viewModel.followUpTurns.isEmpty {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini)
                                Text(lang.t("Streaming...", "스트리밍 중..."))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button(lang.t("Stop", "중단")) {
                                    viewModel.cancelCurrent()
                                }
                                .font(.caption2)
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                            }
                        }
                    } else if !viewModel.statusMessage.isEmpty {
                        Text(viewModel.statusMessage)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 12)
                    }

                    // Follow-up conversation turns
                    ForEach(viewModel.followUpTurns) { turn in
                        Divider().opacity(0.4)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 5) {
                                Image(systemName: "person.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(turn.question)
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            if let err = turn.errorMessage {
                                Text(err)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.orange)
                            } else if turn.answer.isEmpty && turn.isStreaming {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.mini)
                                    Text(lang.t("Generating answer...", "답변 생성 중..."))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                MarkdownView(turn.answer)
                            }
                        }
                    }

                    Color.clear.frame(height: 1).id("bottomAnchor")
                }
                .padding(12)
            }
            .onChange(of: viewModel.responseText) { _, _ in
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo("bottomAnchor", anchor: .bottom)
                }
            }
            .onChange(of: viewModel.followUpTurns.count) { _, _ in
                proxy.scrollTo("bottomAnchor", anchor: .bottom)
            }
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: - Follow-up Footer

    private var footerInputBar: some View {
        HStack(spacing: 8) {
            TextField(lang.t("Ask a follow-up... (Enter)", "추가 질문하기... (Enter)"), text: $viewModel.followUpInput)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .onTapGesture {
                    onRequestFocus()
                }
                .onSubmit {
                    viewModel.sendFollowUp()
                }

            if viewModel.isStreaming {
                Button {
                    viewModel.cancelCurrent()
                } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(lang.t("Stop generation", "생성 중단"))
            } else {
                Button {
                    viewModel.sendFollowUp()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(viewModel.followUpInput.trimmingCharacters(in: .whitespaces).isEmpty ? Color.secondary.opacity(0.5) : Color.accentColor)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.followUpInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
