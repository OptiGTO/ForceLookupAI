import Cocoa
import Carbon
import Testing
@testable import ForceLookupAI

@Suite("Selection and close shortcuts", .serialized)
@MainActor
struct SelectionTests {
    private let cursorHit = ExtractedText(word: "first", sentence: "The first sentence.", selectedText: nil,
                                          sourceAppName: nil, sourceBundleId: nil, method: .axCursorWordSentence)
    private let whole = "The first sentence.\n\n두 번째 문장입니다.\nThird sentence with emoji 👩‍💻."

    @Test("Full browser selection wins over one focused paragraph and a cursor word")
    func browserSelection() async throws {
        for id in ["com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox", "com.apple.Preview",
                   "com.adobe.Acrobat.Pro", "com.readdle.PDFExpert-Mac"] {
            let info = AXTextReader.Inspection(bundleId: id, isDocument: AXTextReader.isDocumentApp(id),
                                               selectedText: "두 번째 문장입니다.")
            let long = whole + String(repeating: "\n문장", count: 700) + " 마지막!"
            let result = await TextExtractor.resolve(info, clipboardEnabled: true, copy: { long }, cursor: {
                Issue.record("A complete selection must not be replaced by a cursor hit")
                return cursorHit
            })
            let extracted = try #require(result)
            #expect(extracted.method == .clipboard)
            #expect(extracted.targetText(for: .word) == long)
            #expect(extracted.targetText(for: .sentence) == long)
            let prompt = ActionPreset.koreanDefaults[0].renderPrompt(targetText: extracted.targetText(for: .sentence),
                                                                    contextSentence: nil, language: .ko)
            #expect(prompt.contains(long))
        }
    }

    @Test("Fallback order preserves larger AX selections and avoids unrelated copies")
    func precedence() async {
        var info = AXTextReader.Inspection(isDocument: true, selectedText: whole)
        let longer = await TextExtractor.resolve(info, clipboardEnabled: true,
                                                 copy: { "두 번째 문장입니다." }, cursor: { cursorHit })
        #expect(longer?.selectedText == whole)
        var copies = 0
        let optedOut = await TextExtractor.resolve(info, clipboardEnabled: false,
                                                   copy: { copies += 1; return "ignore" }, cursor: { cursorHit })
        #expect(optedOut?.selectedText == whole)
        info.isProtected = true
        let secure = await TextExtractor.resolve(info, clipboardEnabled: true,
                                                 copy: { copies += 1; return "ignore" }, cursor: { cursorHit })
        #expect(secure == nil)
        let native = await TextExtractor.resolve(.init(), clipboardEnabled: true,
                                                 copy: { copies += 1; return "line from editor" }, cursor: { cursorHit })
        #expect(native?.word == "first")
        #expect(copies == 0)
        let document = AXTextReader.Inspection(isDocument: true)
        let selection = await TextExtractor.resolve(document, clipboardEnabled: true,
                                                    copy: { whole }, cursor: { cursorHit })
        #expect(selection?.selectedText == whole)
        let empty = await TextExtractor.resolve(document, clipboardEnabled: true,
                                               copy: { copies += 1; return nil }, cursor: { cursorHit })
        #expect(empty?.word == "first" && copies == 1)
    }

    @Test("A force press during drag requires a real selection, never a cursor hit")
    func dragSelection() async {
        let document = AXTextReader.Inspection(isDocument: true)
        let none = await TextExtractor.resolve(document, clipboardEnabled: true, selectionOnly: true,
                                               copy: { nil }, cursor: { cursorHit })
        #expect(none == nil)
        let copied = await TextExtractor.resolve(document, clipboardEnabled: true, selectionOnly: true,
                                                 copy: { whole }, cursor: { cursorHit })
        #expect(copied?.selectedText == whole)
    }

    @Test("PDF reader publishes several pasteboard items, including RTF")
    func richSelection() throws {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        let one = NSPasteboardItem()
        one.setString("Page 1", forType: .string)
        let two = NSPasteboardItem()
        let styled = NSAttributedString(string: "두 번째 페이지\n다음 줄")
        let rich = try #require(styled.rtf(from: NSRange(location: 0, length: styled.length), documentAttributes: [:]))
        two.setData(rich, forType: .rtf)
        #expect(pb.writeObjects([one, two]))
        #expect(ClipboardFallback.selectedText(from: pb) == "Page 1\n두 번째 페이지\n다음 줄")
    }

    @Test("A delayed copy after a clear never returns stale text and restores non-text formats")
    func delayed() async {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        let extra = NSPasteboard.PasteboardType("test.private.force.lookup")
        let data = Data([0, 255, 50, 6])
        let old = NSPasteboardItem()
        old.setString("old", forType: .string)
        old.setData(data, forType: extra)
        #expect(pb.writeObjects([old]))
        let result = await ClipboardFallback.capture(from: pb, timeout: .milliseconds(550), stillActive: { true }) {
            pb.clearContents()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(190))
                pb.setString(whole, forType: .string)
            }
        }
        #expect(result == whole)
        #expect(pb.string(forType: .string) == "old")
        #expect(pb.data(forType: extra) == data)
        let count = pb.changeCount
        let none = await ClipboardFallback.capture(from: pb, timeout: .milliseconds(45), stillActive: { true }) {}
        #expect(none == nil && pb.changeCount == count)
    }

    @Test("Changing foreground applications never submits the new app's clipboard")
    func switchedApp() async {
        let pb = NSPasteboard.withUniqueName()
        defer { pb.releaseGlobally() }
        var active = true
        let result = await ClipboardFallback.capture(from: pb, timeout: .milliseconds(100), stillActive: { active }) {
            active = false
            pb.clearContents()
            pb.setString("new", forType: .string)
        }
        #expect(result == nil)
        #expect(pb.string(forType: .string) == "new")
    }

    @Test("Cmd-W closes only the lookup and cannot dispatch the lookup hotkey")
    func shortcuts() throws {
        let lookup = GlobalHotkey()
        let close = GlobalHotkey(id: 2)
        let id = EventHotKeyID(signature: 0x464C4149, id: 2)
        #expect(close.matches(id))
        #expect(!lookup.matches(id))
        #expect(!close.matches(EventHotKeyID(signature: 0, id: 2)))
        for modifiers: NSEvent.ModifierFlags in [[], [.command], [.command, .shift], [.control], [.command, .option]] {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                                      timestamp: 0, windowNumber: 0, context: nil, characters: "ㅈ",
                                                      charactersIgnoringModifiers: "ㅈ", isARepeat: false, keyCode: UInt16(kVK_ANSI_W)))
            #expect(FloatingPanelController.isCloseShortcut(event) == (modifiers == .command))
        }
    }
}
