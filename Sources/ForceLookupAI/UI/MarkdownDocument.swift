import Foundation

/// Keep block boundaries and inline styles from the same Markdown parse. In
/// particular, splitting the input into lines first loses tables and nested lists.
struct MarkdownBlock: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case paragraph
        case heading(Int)
        case code(String)
        case rule
        case table
    }

    let id: Int
    var kind: Kind = .paragraph
    var text = AttributedString()
    var marker: String?
    var depth = 0
    var quoted = false
    var rows: [[AttributedString]] = []
    var alignments: [PresentationIntent.TableColumn.Alignment] = []
}

enum MarkdownDocument {
    static func parse(_ markdown: String) -> [MarkdownBlock] {
        guard !markdown.isEmpty else { return [] }
        let formulas = MathMarkup(markdown)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        guard let parsed = try? AttributedString(markdown: formulas.markdown, options: options), !parsed.characters.isEmpty else {
            return [MarkdownBlock(id: 0, text: AttributedString(markdown))]
        }
        var blocks: [MarkdownBlock] = []
        var listItems = Set<Int>()
        var lastRow: Int?
        let repairEmphasis = markdown.contains("**") && !markdown.contains("\\*")
        for (intent, range) in parsed.runs[\.presentationIntent] {
            guard let components = intent?.components, let leaf = components.first else {
                blocks.append(MarkdownBlock(id: -1 - blocks.count, text: formulas.restore(AttributedString(parsed[range]))))
                continue
            }

            if case .tableCell(let column) = leaf.kind, components.count >= 3,
               case .table(let columns) = components[2].kind, columns.indices.contains(column) {
                let tableID = components[2].identity
                if blocks.last?.id != tableID {
                    blocks.append(MarkdownBlock(id: tableID, kind: .table, alignments: columns.map(\.alignment)))
                    lastRow = nil
                }
                let index = blocks.count - 1
                if lastRow != components[1].identity {
                    blocks[index].rows.append(Array(repeating: AttributedString(), count: columns.count))
                    lastRow = components[1].identity
                }
                let row = blocks[index].rows.count - 1
                blocks[index].rows[row][column] = formulas.restore(inline(parsed[range], repairEmphasis: repairEmphasis))
                continue
            }

            var block = MarkdownBlock(id: leaf.identity)
            var ordered = false
            for component in components.reversed() {
                switch component.kind {
                case .orderedList: ordered = true
                case .unorderedList: ordered = false
                case .listItem(let number):
                    block.depth += 1
                    block.marker = listItems.insert(component.identity).inserted ? (ordered ? "\(number)." : "•") : nil
                case .blockQuote: block.quoted = true
                default: break
                }
            }
            switch leaf.kind {
            case .thematicBreak:
                block.kind = .rule
            case .codeBlock(let language):
                block.kind = .code(language ?? "")
                var code = String(parsed[range].characters)
                if code.last == "\n" { code.removeLast() }
                block.text = formulas.restore(AttributedString(code), literal: true)
            default:
                if case .header(let level) = leaf.kind { block.kind = .heading(level) }
                block.text = formulas.restore(inline(parsed[range], repairEmphasis: repairEmphasis))
            }
            blocks.append(block)
        }
        return blocks
    }

    private static func inline(_ source: AttributedSubstring, repairEmphasis: Bool) -> AttributedString {
        var output = AttributedString()
        for run in source.runs {
            var span = AttributedString(source[run.range])
            span.presentationIntent = nil
            if let style = run.inlinePresentationIntent,
               style.contains(.softBreak) || style.contains(.lineBreak) {
                output.append(AttributedString("\n"))
            } else if repairEmphasis, run.inlinePresentationIntent == nil, run.link == nil,
                      span.characters.contains("*") {
                output.append(repairKoreanStrong(span))
            } else {
                output.append(span)
            }
        }
        return output
    }

    // A punctuation mark before the closing ** followed by a Korean particle
    // can leave both delimiters literal under CommonMark's flanking rules.
    private static let koreanStrong = try? NSRegularExpression(
        pattern: #"(?<!\*)\*\*([^*\n]*?[\p{P}\p{S}])\*\*(?=[가-힣])"#
    )

    private static func repairKoreanStrong(_ span: AttributedString) -> AttributedString {
        let text = String(span.characters)
        guard let koreanStrong else { return span }
        let matches = koreanStrong.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard !matches.isEmpty else { return span }
        var result = AttributedString()
        var start = text.startIndex
        for match in matches {
            guard let whole = Range(match.range, in: text), let interior = Range(match.range(at: 1), in: text) else { continue }
            result.append(AttributedString(String(text[start..<whole.lowerBound])))
            var strong = AttributedString(String(text[interior]))
            strong.inlinePresentationIntent = .stronglyEmphasized
            result.append(strong)
            start = whole.upperBound
        }
        result.append(AttributedString(String(text[start...])))
        return result
    }
}
