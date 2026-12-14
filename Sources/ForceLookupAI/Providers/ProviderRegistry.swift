import Foundation

public struct ProviderTestResult: Sendable {
    public var success: Bool
    public var output: String
    public var ttftSeconds: Double?
    public var totalSeconds: Double
    public var errorMessage: String?
}

@MainActor
public final class ProviderRegistry: ObservableObject {
    @Published public var profiles: [ProviderProfile] = []
    @Published public var resolvedPaths: [String: String] = [:]

    nonisolated public static var configDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("forcelookup", isDirectory: true)
    }

    nonisolated public static var configFileURL: URL {
        configDirectoryURL.appendingPathComponent("providers.json")
    }

    init(profiles: [ProviderProfile]) {
        self.profiles = profiles
    }

    public init(resolveInBackground: Bool = false) {
        load(resolveInBackground: resolveInBackground)
    }

    public var enabledProfiles: [ProviderProfile] {
        profiles.filter { $0.enabled }
    }

    public func profile(id: String) -> ProviderProfile? {
        profiles.first { $0.id == id }
    }

    public func defaultProfile(preferredId: String) -> ProviderProfile? {
        if let preferred = enabledProfiles.first(where: { $0.id == preferredId }) {
            return preferred
        }
        return enabledProfiles.first
    }

    public func load(resolveInBackground: Bool = false) {
        let url = Self.configFileURL
        if FileManager.default.fileExists(atPath: url.path),
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([ProviderProfile].self, from: data),
           !decoded.isEmpty {
            self.profiles = decoded
            if resolveInBackground {
                Task { [weak self] in
                    let paths = await Task.detached(priority: .utility) {
                        Self.resolvePaths(for: decoded)
                    }.value
                    guard let self, self.profiles == decoded else { return }
                    self.resolvedPaths = paths
                }
            } else {
                refreshResolvedPaths()
            }
            return
        }

        // First launch: initialize from built-in catalog and auto-enable installed CLIs
        var initial = ProviderProfile.defaultCatalog
        for idx in initial.indices {
            let found = ExecutableResolver.resolve(initial[idx].executable) != nil
            initial[idx].enabled = found
        }
        // Keep at least first one enabled if none detected
        if initial.allSatisfy({ !$0.enabled }), !initial.isEmpty {
            initial[0].enabled = true
        }
        self.profiles = initial
        refreshResolvedPaths()
        save()
    }

    public func save() {
        do {
            try FileManager.default.createDirectory(at: Self.configDirectoryURL, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(profiles)
            try data.write(to: Self.configFileURL, options: .atomic)
        } catch {
            NSLog("[ForceLookupAI] Failed to save providers.json: \(error)")
        }
    }

    public func refreshResolvedPaths() {
        resolvedPaths = Self.resolvePaths(for: profiles)
    }

    nonisolated private static func resolvePaths(for profiles: [ProviderProfile]) -> [String: String] {
        var map: [String: String] = [:]
        for p in profiles {
            if let path = ExecutableResolver.resolve(p.executable) {
                map[p.id] = path
            }
        }
        return map
    }

    public func addFromTemplate(_ template: ProviderTemplate) -> ProviderProfile {
        var candidate = template.makeProfile()
        var counter = 2
        while profiles.contains(where: { $0.id == candidate.id }) {
            candidate = template.makeProfile(idSuffix: "\(counter)")
            candidate.name = "\(candidate.name) \(counter)"
            counter += 1
        }
        candidate.enabled = true
        profiles.append(candidate)
        refreshResolvedPaths()
        save()
        return candidate
    }

    public func upsert(_ profile: ProviderProfile) {
        if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[idx] = profile
        } else {
            profiles.append(profile)
        }
        refreshResolvedPaths()
        save()
    }

    public func delete(id: String) {
        profiles.removeAll { $0.id == id }
        refreshResolvedPaths()
        save()
    }

    public func move(from source: IndexSet, to destination: Int) {
        profiles.move(fromOffsets: source, toOffset: destination)
        save()
    }

    private final class TestRunState: @unchecked Sendable {
        private let lock = NSLock()
        private let start = Date()
        private var output = ""
        private var ttft: Double?
        private var streamError: String?

        func appendDelta(_ text: String) -> String {
            lock.lock()
            defer { lock.unlock() }
            if ttft == nil { ttft = Date().timeIntervalSince(start) }
            output += text
            return output
        }

        func replaceOutput(_ text: String) -> String {
            lock.lock()
            defer { lock.unlock() }
            if ttft == nil { ttft = Date().timeIntervalSince(start) }
            output = text
            return output
        }

        func setError(_ msg: String) {
            lock.lock()
            defer { lock.unlock() }
            streamError = msg
        }

        func snapshot() -> (output: String, ttft: Double?, total: Double, error: String?) {
            lock.lock()
            defer { lock.unlock() }
            return (
                output.trimmingCharacters(in: .whitespacesAndNewlines),
                ttft,
                Date().timeIntervalSince(start),
                streamError
            )
        }
    }

    public func testProvider(
        _ profile: ProviderProfile,
        prompt: String = "Reply with ONLY the word: OK",
        onProgress: (@Sendable @MainActor (String) -> Void)? = nil
    ) async -> ProviderTestResult {
        await withCheckedContinuation { continuation in
            let state = TestRunState()

            let req = PromptRequest(
                targetText: prompt,
                actionName: "Test",
                renderedPrompt: prompt
            )

            _ = CLIProcessRunner.run(
                profile: profile,
                request: req,
                onEvent: { event in
                    switch event {
                    case .delta(let text):
                        let snap = state.appendDelta(text)
                        if let onProgress {
                            Task { @MainActor in onProgress(snap) }
                        }
                    case .replaceFinal(let text):
                        let snap = state.replaceOutput(text)
                        if let onProgress {
                            Task { @MainActor in onProgress(snap) }
                        }
                    case .error(let msg):
                        state.setError(msg)
                    default:
                        break
                    }
                },
                onComplete: { result in
                    let snap = state.snapshot()
                    switch result {
                    case .success:
                        if let errMsg = snap.error {
                            continuation.resume(returning: ProviderTestResult(
                                success: false,
                                output: snap.output,
                                ttftSeconds: snap.ttft,
                                totalSeconds: snap.total,
                                errorMessage: errMsg
                            ))
                        } else {
                            continuation.resume(returning: ProviderTestResult(
                                success: true,
                                output: snap.output,
                                ttftSeconds: snap.ttft,
                                totalSeconds: snap.total,
                                errorMessage: nil
                            ))
                        }
                    case .failure(let error):
                        continuation.resume(returning: ProviderTestResult(
                            success: false,
                            output: snap.output,
                            ttftSeconds: snap.ttft,
                            totalSeconds: snap.total,
                            errorMessage: error.localizedDescription
                        ))
                    }
                }
            )
        }
    }
}
