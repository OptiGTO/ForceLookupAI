import AppKit
import Testing
@testable import ForceLookupAI

@Suite("Offline math layout")
struct MathTests {
    private func formulas(_ text: AttributedString) -> [MathExpression] {
        text.runs.compactMap { $0[MathAttribute.self] }
    }

    @Test("Euler and half-angle equations retain their exact TeX and typeset")
    @MainActor func euler() throws {
        let lines = [
            #"e^{j\theta}+e^{-j\theta}=2\cos\theta"#,
            #"e^{j\theta}-e^{-j\theta}=2j\sin\theta"#,
            #"1-e^{-j\Omega}=2j\,e^{-j\Omega/2}\sin\frac{\Omega}{2}"#,
            #"1+e^{-j\Omega}=2\,e^{-j\Omega/2}\cos\frac{\Omega}{2}"#
        ]
        let blocks = MarkdownDocument.parse(lines.map { "- $\($0)$" }.joined(separator: "\n"))
        #expect(blocks.count == 4)
        #expect(blocks.allSatisfy { $0.marker == "•" })
        let math = blocks.flatMap { formulas($0.text) }
        #expect(math.map(\.latex) == lines)
        for line in lines {
            let typeset = try #require(TypesetFormula.render(line, display: true))
            #expect(typeset.image.size.width > 80)
            #expect(typeset.image.size.height > 15)
            #expect(typeset.image.isTemplate)
        }
    }

    @Test("Inline expressions, display blocks, Markdown emphasis and table cells")
    func delimiters() throws {
        let input = #"""
        **공통 인자** $e^{-j\Omega/2}$를 묶고 \(\sin x\)를 계산합니다.

        \[
        \frac{a_1+b_1}{a_2+b_2}
        \]

        $$\sum_{n=1}^{N} x_n$$

        | 식 | 결과 |
        | --- | --- |
        | $|x|$ | $x^2$ |
        """#
        let blocks = MarkdownDocument.parse(input)
        try #require(blocks.count == 4)
        #expect(formulas(blocks[0].text).map(\.latex) == [#"e^{-j\Omega/2}"#, #"\sin x"#])
        #expect(blocks[0].text.runs.first?.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
        #expect(formulas(blocks[1].text).first?.display == true)
        #expect(formulas(blocks[2].text).first?.display == true)
        #expect(blocks[3].rows.flatMap { $0 }.flatMap(formulas).map(\.latex) == ["|x|", "x^2"])
    }

    @Test("Code, dollar prices, escaped currency and incomplete streaming math stay literal")
    func literalText() throws {
        let text = #"""
        Price $5 and $10. \$25. `$x_1$`

        ```swift
        let text = "$a$"
        ```

        Incomplete $e^{j\theta}
        """#
        let blocks = MarkdownDocument.parse(text)
        #expect(blocks.flatMap { formulas($0.text) }.isEmpty)
        let code = try #require(blocks.first { $0.kind == .code("swift") })
        #expect(String(code.text.characters) == #"let text = "$a$""#)
        #expect(MarkdownDocument.parse(text + "$").flatMap { formulas($0.text) }.count == 1)
        let mixed = MarkdownDocument.parse("Price $10. Value $x+1$.")
        #expect(mixed.flatMap { formulas($0.text) }.map(\.latex) == ["x+1"])
    }

    @Test("Invalid commands fall back, and valid formulas are cached")
    @MainActor func fallback() throws {
        #expect(TypesetFormula.render(#"\unknowncommand{5}"#, display: true) == nil)
        let item = try #require(TypesetFormula.render(#"\frac{\Omega}{2}"#, display: false))
        #expect(TypesetFormula.render(#"\frac{\Omega}{2}"#, display: false) === item)
    }
}
