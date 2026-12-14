import SwiftUI
import SwiftMath

@MainActor
final class TypesetFormula {
    private static let cache: NSCache<NSString, TypesetFormula> = {
        let cache = NSCache<NSString, TypesetFormula>()
        cache.countLimit = 192
        cache.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()

    let image: NSImage
    let descent: CGFloat

    private init(image: NSImage, descent: CGFloat) {
        self.image = image
        self.descent = descent
    }

    static func render(_ latex: String, display: Bool) -> TypesetFormula? {
        let key = ((display ? "D:" : "I:") + latex) as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard !latex.isEmpty, latex.utf8.count <= 8192 else { return nil }
        var math = MathImage(latex: latex, fontSize: display ? 18 : 16, textColor: .black,
                             labelMode: display ? .display : .text, textAlignment: .left)
        math.contentInsets = NSEdgeInsets(top: 2, left: 1, bottom: 2, right: 2)
        let (error, image, metrics) = math.asImage()
        guard error == nil, let image, let metrics, image.size.width > 3, image.size.height > 4,
              image.size.width < 16384, image.size.height < 4096 else { return nil }
        image.isTemplate = true
        let rendered = TypesetFormula(image: image, descent: metrics.descent + 2)
        cache.setObject(rendered, forKey: key, cost: Int(image.size.width * image.size.height * 16))
        return rendered
    }
}

/// Text with baseline-aligned math. Standalone and long equations get their
/// own horizontally scrollable row instead of shrinking or clipping the answer.
struct FormulaText: View {
    let value: AttributedString
    let language: AppLanguage
    private enum Row {
        case prose(Text)
        case formula(TypesetFormula, MathExpression)
    }

    init(_ value: AttributedString, language: AppLanguage) {
        self.value = value
        self.language = language
    }

    var body: some View {
        if value.runs.contains(where: { $0[MathAttribute.self] != nil }) {
            let rows = makeRows()
            VStack(alignment: .leading, spacing: 5) {
                ForEach(rows.indices, id: \.self) { index in
                    switch rows[index] {
                    case .prose(let text): text
                    case .formula(let rendering, let expression):
                        let baselineInset = rendering.descent + 3
                        ScrollView(.horizontal, showsIndicators: true) {
                            Image(nsImage: rendering.image)
                                .renderingMode(.template)
                                .fixedSize()
                                .accessibilityLabel(expression.latex)
                                .padding(.vertical, 3)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .alignmentGuide(.firstTextBaseline) { $0.height - baselineInset }
                        .help(expression.source)
                        .contextMenu {
                            Button(language.t("Copy LaTeX", "LaTeX 복사")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(expression.source, forType: .string)
                            }
                        }
                    }
                }
            }
        } else {
            Text(value)
        }
    }

    private func makeRows() -> [Row] {
        var rows: [Row] = []
        var text: Text?
        func append(_ piece: Text) {
            if let preceding = text { text = Text("\(preceding)\(piece)") }
            else { text = piece }
        }
        func flush() {
            if let text { rows.append(.prose(text)) }
            text = nil
        }

        let standalone = value.runs.count == 1
        for (expression, range) in value.runs[MathAttribute.self] {
            guard let expression else {
                var prose = AttributedString(value[range])
                if text == nil && !rows.isEmpty && prose.characters.first == "\n" {
                    prose.removeSubrange(prose.startIndex..<prose.characters.index(after: prose.startIndex))
                }
                if !prose.characters.isEmpty { append(Text(prose)) }
                continue
            }
            let display = expression.display || standalone
            guard let rendering = TypesetFormula.render(expression.latex, display: display) else {
                append(Text(verbatim: expression.source).monospaced())
                continue
            }
            if display || rendering.image.size.width > 280 {
                flush()
                rows.append(.formula(rendering, expression))
            } else {
                let image = Image(nsImage: rendering.image).renderingMode(.template)
                append(Text(image).baselineOffset(-rendering.descent))
            }
        }
        flush()
        return rows
    }
}
