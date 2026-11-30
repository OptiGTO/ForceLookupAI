import Foundation
import Testing
@testable import ForceLookupAI

@Suite("Stream Parsers & Context Tokenizer")
struct StreamParserTests {
    @Test("agy stream-json emits deltas and conversation_id without duplicate final")
    func agyStreamJsonParser() {
        let parser = AgyStreamJsonParser()
        let lines = [
            #"{"event":"init","conversation_id":"conv-123","init":{"cwd":"/"}}"#,
            #"{"event":"step_update","step_update":{"conversation_id":"conv-123","step_index":0,"state":"DONE","step_type":"user_input"}}"#,
            #"{"event":"step_update","step_update":{"conversation_id":"conv-123","step_index":1,"state":"ACTIVE","step_type":"agent_response","text_delta":"안녕"}}"#,
            #"{"event":"step_update","step_update":{"conversation_id":"conv-123","step_index":1,"state":"DONE","step_type":"agent_response","text_delta":"하세요"}}"#,
            #"{"event":"result","result":{"conversation_id":"conv-123","status":"SUCCESS","response":"안녕하세요"}}"#
        ].joined(separator: "\n") + "\n"

        let events = parser.feed(Data(lines.utf8)) + parser.finish()
        let deltas = events.compactMap { if case .delta(let s) = $0 { return s } else { return nil } }
        let sessions = events.compactMap { if case .sessionId(let s) = $0 { return s } else { return nil } }

        #expect(deltas.joined() == "안녕하세요")
        #expect(sessions.contains("conv-123"))
        #expect(!events.contains { if case .replaceFinal = $0 { return true } else { return false } })
    }

    @Test("Claude stream-json streams deltas without duplicating assistant summary")
    func claudeStreamJsonParserNoDuplicate() {
        let parser = ClaudeStreamJsonParser()
        let lines = [
            #"{"type":"system","subtype":"init","session_id":"sess-abc"}"#,
            #"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"번역: "}}}"#,
            #"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"성공"}}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"번역: 성공"}]}}"#,
            #"{"type":"result","result":"번역: 성공","session_id":"sess-abc"}"#
        ].joined(separator: "\n") + "\n"

        let events = parser.feed(Data(lines.utf8)) + parser.finish()
        let deltas = events.compactMap { if case .delta(let s) = $0 { return s } else { return nil } }
        let replaces = events.compactMap { if case .replaceFinal(let s) = $0 { return s } else { return nil } }

        #expect(deltas.joined() == "번역: 성공")
        #expect(replaces.isEmpty)
    }

    @Test("Codex JSONL parser emits incremental suffix on item.updated and item.completed")
    func codexJsonlParser() {
        let parser = CodexJsonlParser()
        let lines = [
            #"{"type":"thread.started","thread_id":"thr-001"}"#,
            #"{"type":"turn.started"}"#,
            #"{"type":"item.updated","item":{"id":"item_0","type":"agent_message","text":"Hello"}}"#,
            #"{"type":"item.completed","item":{"id":"item_0","type":"agent_message","text":"Hello world"}}"#,
            #"{"type":"turn.completed"}"#
        ].joined(separator: "\n") + "\n"

        let events = parser.feed(Data(lines.utf8)) + parser.finish()
        let deltas = events.compactMap { if case .delta(let s) = $0 { return s } else { return nil } }
        #expect(deltas.joined() == "Hello world")
    }

    @Test("PlainText parser safely decodes split UTF-8 Korean chunks and strips ANSI")
    func plainTextUTF8SplitAndANSIStrip() {
        let parser = PlainTextStreamParser(stripAnsi: true)
        let raw = Data("\u{1B}[32m한글 스트리밍\u{1B}[0m OK".utf8)
        let part1 = raw.prefix(7)
        let part2 = raw.dropFirst(7)

        let events = parser.feed(Data(part1)) + parser.feed(Data(part2)) + parser.finish()
        let combined = events.compactMap { if case .delta(let s) = $0 { return s } else { return nil } }.joined()
        #expect(combined == "한글 스트리밍 OK")
    }

    @Test("Generic NDJSON parser supports arbitrary dot-paths and array indices")
    func genericNDJSONPathParser() {
        let rule = NDJSONRule(
            deltaPaths: ["choices.0.delta.content"],
            finalPaths: ["output.text"],
            sessionIdPaths: ["meta.id"]
        )
        let parser = GenericNDJSONParser(rule: rule)
        let ndjson = """
        {"meta":{"id":"custom-99"},"choices":[{"delta":{"content":"Part 1 "}}]}
        {"choices":[{"delta":{"content":"Part 2"}}]}
        """
        let events = parser.feed(Data(ndjson.utf8)) + parser.finish()
        let deltas = events.compactMap { if case .delta(let s) = $0 { return s } else { return nil } }
        let sessions = events.compactMap { if case .sessionId(let s) = $0 { return s } else { return nil } }
        #expect(deltas.joined() == "Part 1 Part 2")
        #expect(sessions == ["custom-99"])
    }

    @Test("CLIProcessRunner keeps subcommand first before injecting model flag")
    func buildArgumentsWithSubcommandAndModelFlag() {
        var codex = ProviderTemplate.codex.makeProfile()
        codex.model = "o4-mini"
        let req = PromptRequest(targetText: "hello", actionName: "번역", renderedPrompt: "translate hello")
        let args = CLIProcessRunner.buildArguments(for: codex, request: req)
        #expect(args.first == "exec")
        #expect(args[1] == "-m")
        #expect(args[2] == "o4-mini")
    }

    @Test("NLTokenizer extracts clicked word and enclosing sentence")
    func wordAndSentenceTokenization() {
        let text = "First sentence here. The quantum entanglement phenomenon is fascinating. Last line."
        let offset = (text as NSString).range(of: "entanglement").location + 3
        let (word, sentence) = AXTextReader.tokenizeWordAndSentence(in: text, atUTF16Offset: offset)
        #expect(word == "entanglement")
        #expect(sentence == "The quantum entanglement phenomenon is fascinating.")
    }

    @Test("AppSettings defaults to English and syncs built-in presets on EN/KO toggle while preserving custom presets")
    @MainActor
    func languageDefaultsAndToggle() {
        let suiteName = "ForceLookupAITests.\(UUID().uuidString)"
        let ud = UserDefaults(suiteName: suiteName)!
        defer { ud.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: ud)
        #expect(settings.language == .en)
        #expect(settings.actionPresets.first?.name == "Auto")

        let custom = ActionPreset(id: "my-custom", name: "My Custom", icon: "star", systemPrompt: "sys", promptTemplate: "{{text}}")
        settings.actionPresets.append(custom)

        settings.toggleLanguage()
        #expect(settings.language == .ko)
        #expect(settings.actionPresets.first?.name == "자동")
        #expect(settings.actionPresets.contains(custom))

        settings.toggleLanguage()
        #expect(settings.language == .en)
        #expect(settings.actionPresets.first?.name == "Auto")
        #expect(settings.actionPresets.contains(custom))
    }

    @Test("ResponseCache isolates entries by active language")
    func cacheSeparatesLanguages() {
        let cache = ResponseCache(capacity: 10)
        let enKey = CacheKey(language: .en, providerId: "claude", model: "", actionId: "auto", targetText: "hello", contextSentence: nil)
        let koKey = CacheKey(language: .ko, providerId: "claude", model: "", actionId: "auto", targetText: "hello", contextSentence: nil)
        cache.set(enKey, text: "English answer", sessionId: nil)
        cache.set(koKey, text: "한국어 답변", sessionId: nil)
        #expect(cache.get(enKey)?.text == "English answer")
        #expect(cache.get(koKey)?.text == "한국어 답변")
    }
}
