import Foundation

struct MathExpression: Hashable, Sendable {
    let latex: String
    let display: Bool
    let source: String
    let index: Int
}

enum MathAttribute: AttributedStringKey {
    static let name = "ForceLookupAI.Math"
    typealias Value = MathExpression
}

/// CommonMark consumes backslashes, underscores and pipes. Replace complete
/// expressions with private characters during parsing, then restore their exact
/// source and attach the typesetting instructions to just those runs.
struct MathMarkup {
    let markdown: String
    private let equations: [Character: MathExpression]

    init(_ input: String) {
        guard input.contains("$") || input.contains(#"\("#) || input.contains(#"\["#) else {
            markdown = input
            equations = [:]
            return
        }
        var masked = ""
        var entries: [Character: MathExpression] = [:]
        var scalar: UInt32 = 0xE000
        var cursor = input.startIndex
        var untouched = cursor
        var fence: (character: Character, count: Int)?
        let reserved = Set(input.unicodeScalars.filter { (0xE000...0xF8FF).contains($0.value) })

        while cursor < input.endIndex {
            let current = input[cursor]
            let next = input.index(after: cursor)
            if current == "`" || current == "~" {
                let run = input[cursor...].prefix(while: { $0 == current })
                let count = run.count
                let end = run.endIndex
                if count >= 3, input[..<cursor].reversed().prefix(while: { !$0.isNewline }).allSatisfy({ $0.isWhitespace || $0 == ">" }) {
                    if let open = fence {
                        if open.character == current, count >= open.count,
                           input[end...].prefix(while: { !$0.isNewline }).allSatisfy(\.isWhitespace) {
                            fence = nil
                        }
                    } else {
                        fence = (current, count)
                    }
                } else if fence == nil, current == "`", let closing = input[end...].range(of: run) {
                    cursor = closing.upperBound
                    continue
                }
                cursor = end
                continue
            }
            guard fence == nil else { cursor = next; continue }

            let opener: String
            let closer: String
            switch current {
            case "$":
                opener = next < input.endIndex && input[next] == "$" ? "$$" : "$"
                closer = opener
            case "\\" where next < input.endIndex:
                if input[next] == "(" { opener = #"\("#; closer = #"\)"# }
                else if input[next] == "[" { opener = #"\["#; closer = #"\]"# }
                else { cursor = input.index(after: next); continue }
            default:
                cursor = next
                continue
            }

            let bodyStart = input.index(cursor, offsetBy: opener.count)
            let display = opener == "$$" || opener == #"\["#
            guard let end = Self.closing(closer, in: input, start: bodyStart, multiline: display) else {
                cursor = bodyStart
                continue
            }
            let body = input[bodyStart..<end.lowerBound]
            let latex = body.trimmingCharacters(in: .whitespacesAndNewlines)
            // A pair of prices such as "$5 and $10" is not an equation.
            guard !latex.isEmpty, !(opener == "$" && body.last?.isWhitespace == true &&
                  (body.first?.isNumber == true || (end.upperBound < input.endIndex && input[end.upperBound].isNumber))) else {
                cursor = bodyStart
                continue
            }
            while scalar <= 0xF8FF, let value = Unicode.Scalar(scalar), reserved.contains(value) { scalar += 1 }
            guard scalar <= 0xF8FF, let value = Unicode.Scalar(scalar) else { break }
            scalar += 1
            let placeholder = Character(value)
            entries[placeholder] = MathExpression(latex: latex, display: display,
                                                   source: String(input[cursor..<end.upperBound]), index: entries.count)
            masked += input[untouched..<cursor]
            masked.append(placeholder)
            cursor = end.upperBound
            untouched = cursor
        }
        masked += input[untouched...]
        markdown = masked
        equations = entries
    }

    private static func closing(_ delimiter: String, in text: String, start: String.Index,
                                multiline: Bool) -> Range<String.Index>? {
        var position = start
        while position < text.endIndex {
            let character = text[position]
            if character == "`" || (!multiline && character.isNewline) { return nil }
            if text[position...].hasPrefix(delimiter) {
                return position..<text.index(position, offsetBy: delimiter.count)
            }
            position = text.index(after: position)
            if character == "\\", position < text.endIndex { position = text.index(after: position) }
        }
        return nil
    }

    func restore(_ value: AttributedString, literal: Bool = false) -> AttributedString {
        guard !equations.isEmpty else { return value }
        var output = AttributedString()
        var start = value.startIndex
        for position in value.characters.indices {
            guard let equation = equations[value.characters[position]] else { continue }
            output.append(AttributedString(value[start..<position]))
            let end = value.characters.index(after: position)
            var piece = AttributedString(equation.source, attributes: value[position..<end].runs.first?.attributes ?? AttributeContainer())
            if !literal && piece.inlinePresentationIntent?.contains(.code) != true {
                piece[MathAttribute.self] = equation
            }
            output.append(piece)
            start = end
        }
        output.append(AttributedString(value[start...]))
        return output
    }
}
