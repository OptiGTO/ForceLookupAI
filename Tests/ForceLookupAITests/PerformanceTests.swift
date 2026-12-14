import Cocoa
import Testing
@testable import ForceLookupAI

@Suite("Lookup performance and streaming regressions")
struct PerformanceTests {
    @Test("Parser handles slices, fragmented Korean text, CRLF and a final line without LF")
    func fragmentedJSON() {
        let input = Data("skip{\"text\":\"가👋\"}\r\n \n{\"text\":\"나\"}\n{\"text\":\"끝\"}".utf8).dropFirst(4)
        for width in [1, 2, 7, 16, input.count] {
            let parser = GenericNDJSONParser(rule: NDJSONRule(deltaPaths: ["text"]))
            var events: [StreamEvent] = []
            for i in stride(from: input.startIndex, to: input.endIndex, by: width) {
                events += parser.feed(input[i..<min(i + width, input.endIndex)])
            }
            events += parser.finish()
            #expect(events == [.delta("가👋"), .delta("나"), .delta("끝")])
            #expect(parser.finish().isEmpty)
        }
    }

    @MainActor private final class Events {
        var values: [StreamEvent] = []
        var completed = 0

        func delivery() -> StreamDelivery {
            StreamDelivery(onEvent: { self.values.append($0) }, onComplete: { _ in self.completed += 1 })
        }
    }

    @Test("A burst delivers the first text, one combined update, then completion")
    @MainActor func burst() async {
        let events = Events()
        let delivery = events.delivery()
        for _ in 0..<3000 {
            delivery.receive(.sessionId("same"))
            delivery.receive(.delta("가a"))
        }
        delivery.finish(.success(()))
        delivery.receive(.delta("stale"))
        delivery.finish(.success(()))
        await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
        #expect(events.values == [.sessionId("same"), .delta("가a"), .delta(String(repeating: "가a", count: 2999))])
        #expect(events.completed == 1)
    }

    @Test("An open stream flushes without waiting for the CLI to exit")
    @MainActor func liveUpdates() async throws {
        let events = Events()
        let delivery = events.delivery()
        delivery.receive(.delta("first"))
        delivery.receive(.delta("next"))
        await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
        #expect(events.values.first == .delta("first"))
        for _ in 0..<100 where events.values.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(events.values == [.delta("first"), .delta("next")])
        #expect(events.completed == 0)
        delivery.receive(.delta("obsolete"))
        delivery.receive(.replaceFinal("final"))
        delivery.receive(.delta("!"))
        delivery.receive(.error("partial"))
        delivery.finish(.success(()))
        await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
        #expect(events.values.suffix(3) == [.replaceFinal("final"), .delta("!"), .error("partial")])
        #expect(events.completed == 1)
    }

    @Test("Detailed diagnostics are opt-in, lazy, and bounded")
    @MainActor func diagnostics() {
        let log = DiagnosticLogStore()
        var evaluations = 0
        func compute() -> String { evaluations += 1; return "event" }
        log.recordEvent(compute())
        #expect(evaluations == 0)
        #expect(log.entries.isEmpty)
        log.isRecording = true
        for i in 0...150 { log.recordEvent("event \(i)") }
        #expect(log.entries.count == 100)
        #expect(log.entries.first?.hasSuffix("event 150") == true)
        #expect(log.entries.last?.hasSuffix("event 51") == true)
    }

    @Test("Fast CLI exit preserves large UTF-8 stdout and delivers stderr on failure")
    @MainActor func pipes() async {
        let registry = ProviderRegistry(profiles: [])
        let cat = ProviderProfile(id: "cat", name: "cat", executable: "/bin/cat", args: [], inputMode: .stdin)
        let text = String(repeating: "안녕 👋 abc", count: 9000)
        let result = await registry.testProvider(cat, prompt: text)
        #expect(result.success)
        #expect(result.output.utf8.elementsEqual(text.utf8))
        let failure = ProviderProfile(id: "sh", name: "sh", executable: "/bin/sh",
                                      args: ["-c", "printf 'test error' >&2; exit 7"])
        let error = await registry.testProvider(failure)
        #expect(!error.success)
        #expect(error.errorMessage?.contains("test error") == true)
    }

    @Test("Follow-ups, cache hits and stream errors preserve the right response")
    @MainActor func lookupLifecycle() async throws {
        let suite = UUID().uuidString
        let ud = UserDefaults(suiteName: suite)!
        defer { ud.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: ud)
        let profile = ProviderProfile(id: "local", name: "local", executable: "/bin/echo", args: ["{{text}}"])
        let registry = ProviderRegistry(profiles: [profile])
        let vm = LookupViewModel(settings: settings, registry: registry)
        func waitForFinish() async throws {
            for _ in 0..<500 where vm.isStreaming { try await Task.sleep(for: .milliseconds(5)) }
            #expect(!vm.isStreaming)
            #expect(vm.runStartDate == nil)
        }
        vm.startManualPrompt(initialText: "hello")
        try await waitForFinish()
        vm.startManualPrompt(initialText: "hello")
        #expect(vm.fromCache)
        #expect(vm.responseText == "hello")
        vm.followUpInput = "again"
        vm.sendFollowUp()
        try await waitForFinish()
        #expect(vm.followUpTurns.first?.answer == "again\n")
        #expect(!vm.fromCache)
        registry.profiles[0].outputParser = .claudeStreamJson
        registry.profiles[0].args = ["""
        {"type":"assistant","message":{"content":[{"type":"text","text":"partial"}]}}
        {"type":"result","is_error":true,"result":"failed"}
        """]
        for _ in 0..<2 {
            vm.startManualPrompt(initialText: "error")
            try await waitForFinish()
            #expect(!vm.fromCache)
            #expect(vm.errorMessage == "failed")
        }
    }

    @Test("Cancellation stops even when requested immediately after starting")
    func cancel() async {
        let profile = ProviderProfile(id: "sleep", name: "sleep", executable: "/bin/sleep", args: ["3"])
        let request = PromptRequest(targetText: "", actionName: "", renderedPrompt: "")
        let start = ContinuousClock.now
        let cancelled = await withCheckedContinuation { completed in
            let handle = CLIProcessRunner.run(profile: profile, request: request, onEvent: { _ in }) { result in
                if case .failure(CLIProcessError.cancelled) = result {
                    completed.resume(returning: true)
                } else {
                    completed.resume(returning: false)
                }
            }
            handle.cancel()
        }
        #expect(cancelled)
        #expect(start.duration(to: .now) < .seconds(2))
    }

    @Test("Quick Look suppression respects modifiers, drags and the native lookup option")
    @MainActor func quickLook() async throws {
        let type = try #require(CGEventType(rawValue: 33))
        let event = try #require(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown,
                                         mouseCursorPosition: .zero, mouseButton: .left))
        let tap = ForceClickTap()
        var triggered = 0
        tap.onTrigger = { _ in triggered += 1 }
        // These synthetic events are handled locally and never posted to the system.
        event.flags = .maskCommand
        #expect(tap.handleCGEvent(type: type, event: event) != nil)
        event.flags = []
        _ = tap.handleCGEvent(type: .leftMouseDown, event: event)
        event.location = CGPoint(x: 12, y: 12)
        _ = tap.handleCGEvent(type: .leftMouseDragged, event: event)
        #expect(tap.handleCGEvent(type: type, event: event) != nil)
        _ = tap.handleCGEvent(type: .leftMouseUp, event: event)
        _ = tap.handleCGEvent(type: .leftMouseDown, event: event)
        #expect(tap.handleCGEvent(type: type, event: event) == nil)
        #expect(tap.handleCGEvent(type: type, event: event) == nil)
        tap.updateConfig(ForceClickConfig(suppressNativeLookUp: false))
        #expect(tap.handleCGEvent(type: type, event: event) != nil)
        await withCheckedContinuation { c in DispatchQueue.main.async { c.resume() } }
        #expect(triggered == 1)
    }
}
