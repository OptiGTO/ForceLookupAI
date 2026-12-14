import SwiftUI

private typealias BlockState = SwiftUI.State<[MarkdownBlock]>

public struct MarkdownView: View, Equatable {
    public let markdown: String
    let language: AppLanguage
    @BlockState private var blocks = []

    public init(_ markdown: String, language: AppLanguage = .en) {
        self.markdown = markdown
        self.language = language
    }

    public static func == (lhs: MarkdownView, rhs: MarkdownView) -> Bool {
        lhs.markdown == rhs.markdown && lhs.language == rhs.language
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocks) { block in
                MarkdownBlockView(block: block, language: language).equatable()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: markdown) {
            let parsed = await Self.render(markdown)
            guard !Task.isCancelled else { return }
            blocks = parsed
        }
    }

    nonisolated private static func render(_ source: String) async -> [MarkdownBlock] {
        MarkdownDocument.parse(source)
    }
}

private struct MarkdownBlockView: View, Equatable {
    let block: MarkdownBlock
    let language: AppLanguage

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if block.depth > 0 {
                Text(verbatim: block.marker ?? "")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 14, alignment: .trailing)
            }
            content
        }
        .padding(.leading, CGFloat(max(0, block.depth - 1)) * 15)
        .padding(.leading, block.quoted ? 12 : 0)
        .overlay(alignment: .leading) {
            if block.quoted { Capsule().fill(Color.accentColor.opacity(0.55)).frame(width: 3) }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder private var content: some View {
        switch block.kind {
        case .rule:
            Divider().padding(.vertical, 3)
        case .heading(let level):
            FormulaText(block.text, language: language)
                .font(.system(size: level == 1 ? 18 : level == 2 ? 16 : 14.5, weight: .bold))
                .padding(.top, 3)
                .fixedSize(horizontal: false, vertical: true)
        case .paragraph:
            FormulaText(block.text, language: language)
                .font(.system(size: 14))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        case .code(let label):
            codeBlock(label)
        case .table:
            table
        }
    }

    private func codeBlock(_ label: String) -> some View {
        let code = String(block.text.characters)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: label.isEmpty ? language.t("Code", "코드") : label)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                CopyAnswerButton(title: language.t("Copy code", "코드 복사"), text: { code })
            }
            ScrollView(.horizontal, showsIndicators: true) {
                Text(verbatim: code)
                    .font(.system(size: 12.5, design: .monospaced))
                    .fixedSize()
                    .padding(.bottom, 5)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
    }

    private var table: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(block.rows.indices, id: \.self) { row in
                    GridRow(alignment: .top) {
                        ForEach(block.rows[row].indices, id: \.self) { col in
                            FormulaText(block.rows[row][col], language: language)
                                .font(.system(size: 13, weight: row == 0 ? .semibold : .regular))
                                .frame(maxWidth: 240, alignment: alignment(col))
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                        }
                    }
                    .background(Color.primary.opacity(row == 0 ? 0.09 : row.isMultiple(of: 2) ? 0.035 : 0))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.primary.opacity(0.12)))
            .padding(.bottom, 4)
        }
    }

    private func alignment(_ column: Int) -> Alignment {
        switch block.alignments[column] {
        case .right: return .trailing
        case .center: return .center
        default: return .leading
        }
    }
}
