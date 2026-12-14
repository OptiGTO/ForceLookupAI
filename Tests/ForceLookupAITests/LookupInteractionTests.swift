import Cocoa
import Testing
@testable import ForceLookupAI

@Suite("Window, input and formatted answers")
struct LookupInteractionTests {
    @Test("Headings, Korean particles, inline formatting, multi-line bold and links")
    func paragraphs() throws {
        let source = """
        # 제목

        **단어(용어)**입니다. **두
        줄**과 [링크](https://example.org), `**코드**`
        """
        let blocks = MarkdownDocument.parse(source)
        try #require(blocks.count == 2)
        #expect(blocks[0].kind == .heading(1))
        let text = blocks[1].text
        #expect(String(text.characters) == "단어(용어)입니다. 두\n줄과 링크, **코드**")
        #expect(text.runs.first?.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
        #expect(text.runs.contains { $0.link?.host == "example.org" })
        #expect(text.runs.last?.inlinePresentationIntent?.contains(.code) == true)
    }

    @Test("Nested Markdown, blank cells, escaped pipes, alignment and rules")
    func structure() throws {
        let source = """
        1. one
        2. two
           - sub

        > quote

        ---

        | 단어 | 뜻 | 점수 |
        | :--- | :---: | ---: |
        | a\\|b | | **3** |
        """
        let blocks = MarkdownDocument.parse(source)
        try #require(blocks.count == 6)
        #expect(blocks.compactMap(\.marker) == ["1.", "2.", "•"])
        #expect(blocks[2].depth == 2)
        #expect(blocks[3].quoted)
        #expect(blocks[4].kind == .rule)
        let table = blocks[5]
        #expect(table.kind == .table)
        try #require(table.rows.count == 2 && table.rows[1].count == 3)
        #expect(String(table.rows[1][0].characters) == "a|b")
        #expect(table.rows[1][1].characters.isEmpty)
        #expect(table.rows[1][2].runs.first?.inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
        #expect(table.alignments == [.left, .center, .right])
    }

    @Test("Fenced code keeps whitespace, literal Markdown and nested fences while streaming")
    func code() throws {
        let code = "    **hello**\n```\n# 제목\nprint(42)"
        let unfinished = "````swift\n" + code
        let complete = unfinished + "\n````\n\n끝"
        for n in 1...complete.count {
            _ = MarkdownDocument.parse(String(complete.prefix(n)))
        }
        for source in [unfinished, complete] {
            let first = try #require(MarkdownDocument.parse(source).first)
            #expect(first.kind == .code("swift"))
            #expect(String(first.text.characters) == code)
        }
        #expect(MarkdownDocument.parse("~~~\na\n~~~").first?.kind == .code(""))
        #expect(MarkdownDocument.parse(complete).count == 2)
    }

    @Test("Resize stays within the visible display and respects minimum size")
    @MainActor func resize() {
        let screen = NSRect(x: -1200, y: 0, width: 1200, height: 800)
        #expect(FloatingPanelController.fittedSize(.zero, in: screen) == NSSize(width: 365, height: 320))
        #expect(FloatingPanelController.fittedSize(NSSize(width: 700, height: 640), in: screen) == NSSize(width: 700, height: 640))
        #expect(FloatingPanelController.fittedSize(NSSize(width: 3000, height: 1900), in: screen) == NSSize(width: 1172, height: 772))
    }

    @Test("Manual draft, cancellation, new defaults and disabled providers")
    @MainActor func input() async throws {
        let suite = UUID().uuidString
        let ud = UserDefaults(suiteName: suite)!
        defer { ud.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: ud)
        let profiles = ["first", "second"].map { ProviderProfile(id: $0, name: $0, executable: "/bin/echo", args: ["{{text}}"]) }
        let registry = ProviderRegistry(profiles: profiles)
        let vm = LookupViewModel(settings: settings, registry: registry)
        vm.startManualPrompt()
        vm.sourceDraft = "  안녕하세요  "
        vm.selectAction("translate")
        vm.selectProvider("second")
        #expect(vm.isEditingSource && !vm.isStreaming && vm.currentTargetText.isEmpty)
        vm.commitEditedSource()
        for _ in 0..<500 where vm.isStreaming { try await Task.sleep(for: .milliseconds(5)) }
        #expect(vm.currentTargetText == "안녕하세요")
        #expect(vm.responseText == "안녕하세요\n")
        let lookupID = vm.lookupID
        vm.beginEditingSource()
        vm.sourceDraft = " "
        vm.commitEditedSource()
        #expect(vm.isEditingSource)
        #expect(vm.discardSourceEdit())
        #expect(vm.currentTargetText == "안녕하세요")
        vm.selectAction("translate")
        #expect(vm.lookupID == lookupID)
        vm.followUpInput = "old"
        settings.defaultProviderId = "first"
        vm.startManualPrompt()
        #expect(vm.selectedProviderId == "first")
        #expect(vm.followUpInput.isEmpty)
        registry.profiles = profiles.map { var p = $0; p.enabled = false; return p }
        vm.startManualPrompt(initialText: "no provider")
        #expect(vm.activeProvider == nil)
        #expect(!vm.isStreaming && vm.errorMessage != nil)
    }

    @Test("Return never cancels a running stream and Stop preserves the partial answer")
    @MainActor func stop() {
        let suite = UUID().uuidString
        let ud = UserDefaults(suiteName: suite)!
        defer { ud.removePersistentDomain(forName: suite) }
        let profile = ProviderProfile(id: "test", name: "test", executable: "/bin/sleep", args: ["1"])
        let vm = LookupViewModel(settings: AppSettings(defaults: ud), registry: ProviderRegistry(profiles: [profile]))
        vm.startManualPrompt(initialText: "hi")
        vm.responseText = "partial"
        vm.followUpInput = "question"
        vm.sendFollowUp()
        #expect(vm.isStreaming && vm.followUpTurns.isEmpty && vm.followUpInput == "question")
        vm.stopGeneration()
        #expect(vm.wasStopped && !vm.isStreaming && vm.fullResult == "partial")
    }
}
