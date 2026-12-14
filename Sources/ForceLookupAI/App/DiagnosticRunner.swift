import Cocoa
import Foundation

public enum DiagnosticRunner {
    @MainActor
    public static func maybeRunCLICommand(arguments: [String]) -> Int32? {
        let args = Array(arguments.dropFirst())
        guard let first = args.first else { return nil }

        switch first {
        case "--help", "-h":
            printUsage()
            return 0
        case "--list-providers":
            return runListProviders()
        case "--check-math":
            guard let formula = TypesetFormula.render(#"e^{j\theta}+\frac{\Omega}{2}"#, display: true),
                  let data = formula.image.tiffRepresentation, !data.isEmpty else {
                print("Unable to render the math sample.")
                return 1
            }
            print("Math rendering OK")
            return 0
        case "--test-provider":
            let providerId = args.count > 1 ? args[1] : ""
            let prompt = args.count > 2 ? args.dropFirst(2).joined(separator: " ") : "Reply with ONLY the word: OK"
            return runTestProvider(id: providerId, prompt: prompt)
        case "--diagnose":
            let suppress = !args.contains("--no-suppress")
            let optionOnly = args.contains("--option")
            return runForceClickDiagnostic(suppressNativeLookUp: suppress, optionOnly: optionOnly)
        default:
            return nil
        }
    }

    private static func printUsage() {
        print("""
        ForceLookupAI — macOS Force Click -> Universal AI CLI Look Up

        Usage:
          ForceLookupAI                                  Launch menu bar app
          ForceLookupAI --diagnose [--no-suppress] [--option]
                                                         Live Force Click & AX text extraction diagnostics
          ForceLookupAI --list-providers                 List configured CLI providers and resolved paths
          ForceLookupAI --check-math                     Render a sample equation with the offline fonts
          ForceLookupAI --test-provider <id> [prompt]    Stream-test a configured CLI provider
          ForceLookupAI --help                           Show this help

        Config file:
          \(ProviderRegistry.configFileURL.path)
        """)
    }

    @MainActor
    private static func runListProviders() -> Int32 {
        let registry = ProviderRegistry()
        print("Config: \(ProviderRegistry.configFileURL.path)")
        print("------------------------------------------------------------")
        for p in registry.profiles {
            let status = p.enabled ? "ON " : "OFF"
            let resolved = registry.resolvedPaths[p.id] ?? "NOT FOUND"
            print("[\(status)] \(p.id.padding(toLength: 12, withPad: " ", startingAt: 0)) | \(p.name.padding(toLength: 12, withPad: " ", startingAt: 0)) | parser=\(p.outputParser.rawValue) | \(resolved)")
        }
        return 0
    }

    private final class CLITestState: @unchecked Sendable {
        private let lock = NSLock()
        let start = Date()
        private var printedFirst = false
        private var printedSessionId: String?
        var exitCode: Int32 = 0

        func markFirstAndFormatTTFT() -> String? {
            lock.lock()
            defer { lock.unlock() }
            if printedFirst { return nil }
            printedFirst = true
            return String(format: "%.2fs", Date().timeIntervalSince(start))
        }

        func shouldPrintSessionId(_ sid: String) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if printedSessionId == sid { return false }
            printedSessionId = sid
            return true
        }
    }

    @MainActor
    private static func runTestProvider(id: String, prompt: String) -> Int32 {
        guard !id.isEmpty else {
            fputs("Usage: ForceLookupAI --test-provider <provider-id> [prompt]\n", stderr)
            return 2
        }

        let registry = ProviderRegistry()
        guard let profile = registry.profile(id: id) else {
            fputs("Provider '\(id)' not found. Available: \(registry.profiles.map(\.id).joined(separator: ", "))\n", stderr)
            return 1
        }

        print("Testing provider '\(profile.name)' (\(profile.executable))...")
        fflush(stdout)

        let semaphore = DispatchSemaphore(value: 0)
        let state = CLITestState()

        let req = PromptRequest(targetText: prompt, actionName: "CLI Test", renderedPrompt: prompt)
        _ = CLIProcessRunner.run(
            profile: profile,
            request: req,
            onEvent: { event in
                switch event {
                case .delta(let text):
                    if let ttft = state.markFirstAndFormatTTFT() {
                        print("[TTFT \(ttft)] ", terminator: "")
                    }
                    print(text, terminator: "")
                    fflush(stdout)
                case .replaceFinal(let text):
                    if let ttft = state.markFirstAndFormatTTFT() {
                        print("[TTFT \(ttft)] \(text)")
                    }
                case .sessionId(let sid):
                    if state.shouldPrintSessionId(sid) {
                        fputs("[session_id=\(sid)]\n", stderr)
                    }
                case .error(let msg):
                    fputs("\n[stream error] \(msg)\n", stderr)
                case .status:
                    break
                }
            },
            onComplete: { result in
                let total = String(format: "%.2fs", Date().timeIntervalSince(state.start))
                switch result {
                case .success:
                    print("\n--- DONE (\(total)) ---")
                    state.exitCode = 0
                case .failure(let err):
                    fputs("\n--- FAILED (\(total)): \(err.localizedDescription) ---\n", stderr)
                    state.exitCode = 1
                }
                semaphore.signal()
            }
        )

        semaphore.wait()
        return state.exitCode
    }

    private static func runForceClickDiagnostic(suppressNativeLookUp: Bool, optionOnly: Bool) -> Int32 {
        print("=== ForceLookupAI Force Click & AX Diagnostic ===")
        let trusted = AXTextReader.isAccessibilityTrusted(prompt: true)
        print("Accessibility trusted: \(trusted)")
        if !trusted {
            print("Grant Accessibility access to your terminal app (or ForceLookupAI.app) in System Settings -> Privacy & Security -> Accessibility, then retry.")
            return 1
        }

        let mode: TriggerMode = optionOnly ? .optionForceClick : .forceClick
        let tap = ForceClickTap(config: ForceClickConfig(
            enabled: true,
            triggerMode: mode,
            suppressNativeLookUp: suppressNativeLookUp,
            excludedBundleIDs: []
        ))

        tap.onDiagnostic = { diag in
            print(String(
                format: "[EVENT] type=%u %@ at=(%.0f, %.0f) suppressed=%@ triggered=%@",
                diag.rawType,
                diag.description,
                diag.location.x,
                diag.location.y,
                diag.suppressed ? "YES" : "no",
                diag.triggered ? "YES" : "no"
            ))
            fflush(stdout)
        }

        tap.onTrigger = { event in
            print("\n>>> FORCE CLICK TRIGGERED (\(event.source)) at Cocoa(\(Int(event.cocoaLocation.x)), \(Int(event.cocoaLocation.y)))")
            if let extracted = AXTextReader.extract(
                atCocoaPoint: event.cocoaLocation,
                preferSelectionOverCursor: false,
                enableChromiumAX: true
            ) {
                print("    App     : \(extracted.sourceAppName ?? "?") (\(extracted.sourceBundleId ?? "?"))")
                print("    Method  : \(extracted.method.displayName(for: .en))")
                if let sel = extracted.selectedText { print("    Selected: \(sel)") }
                if let w = extracted.word { print("    Word    : \(w)") }
                if let s = extracted.sentence { print("    Sentence: \(s)") }
            } else {
                print("    [No AX text extracted — clipboard/OCR fallback candidate]")
            }
            print("")
            fflush(stdout)
        }

        guard tap.start() else {
            print("Failed to start CGEventTap. Verify Accessibility permission.")
            return 1
        }

        print("Listening... (mode=\(mode.shortLabel), suppressLookUp=\(suppressNativeLookUp))")
        print("Force Click over any word in Safari/Chrome/Notes. Press Ctrl+C to stop.")
        fflush(stdout)
        CFRunLoopRun()
        return 0
    }
}
