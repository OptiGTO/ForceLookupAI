import Foundation

public struct PromptRequest: Sendable {
    public var targetText: String
    public var contextSentence: String?
    public var actionName: String
    public var systemPrompt: String
    public var renderedPrompt: String
    public var sessionId: String?
    public var isFollowUp: Bool

    public init(
        targetText: String,
        contextSentence: String? = nil,
        actionName: String,
        systemPrompt: String = "",
        renderedPrompt: String,
        sessionId: String? = nil,
        isFollowUp: Bool = false
    ) {
        self.targetText = targetText
        self.contextSentence = contextSentence
        self.actionName = actionName
        self.systemPrompt = systemPrompt
        self.renderedPrompt = renderedPrompt
        self.sessionId = sessionId
        self.isFollowUp = isFollowUp
    }
}

public enum ExecutableResolver {
    private static let lock = NSLock()
    private static var cachedSearchPaths: [String]?

    public static func searchPaths() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cachedSearchPaths {
            return cached
        }

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var paths: [String] = []

        if let shellPath = fetchLoginShellPath() {
            paths.append(contentsOf: shellPath.split(separator: ":").map(String.init))
        }
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            paths.append(contentsOf: envPath.split(separator: ":").map(String.init))
        }

        let commonPaths = [
            "\(home)/.local/bin",
            "\(home)/.bun/bin",
            "\(home)/.cargo/bin",
            "\(home)/go/bin",
            "\(home)/.npm-global/bin",
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]
        paths.append(contentsOf: commonPaths)

        var seen = Set<String>()
        let unique = paths.filter { !$0.isEmpty && seen.insert($0).inserted }
        cachedSearchPaths = unique
        return unique
    }

    public static func resolve(_ executable: String) -> String? {
        let trimmed = executable.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let expanded = (trimmed as NSString).expandingTildeInPath
        let fm = FileManager.default
        if expanded.contains("/") {
            return fm.isExecutableFile(atPath: expanded) ? expanded : nil
        }

        for dir in searchPaths() {
            let candidate = (dir as NSString).appendingPathComponent(expanded)
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    public static func combinedPATHString() -> String {
        searchPaths().joined(separator: ":")
    }

    private static func fetchLoginShellPath() -> String? {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: shell)
        proc.arguments = ["-lc", "printf '%s' \"$PATH\""]
        let out = Pipe()
        proc.standardOutput = out
        proc.standardError = FileHandle.nullDevice
        proc.standardInput = FileHandle.nullDevice

        do {
            try proc.run()
            let deadline = Date().addingTimeInterval(2.0)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.02)
            }
            if proc.isRunning {
                proc.terminate()
                return nil
            }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }
}

public final class CLIExecutionHandle: @unchecked Sendable {
    private let lock = NSLock()
    private weak var process: Process?
    private var cancelled = false

    public init(process: Process? = nil) {
        self.process = process
    }

    func attach(_ process: Process) {
        lock.lock()
        let alreadyCancelled = cancelled
        self.process = process
        lock.unlock()
        if alreadyCancelled {
            terminateProcess(process)
        }
    }

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        let proc = process
        lock.unlock()
        if let proc {
            terminateProcess(proc)
        }
    }

    private func terminateProcess(_ proc: Process) {
        guard proc.isRunning else { return }
        proc.terminate()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
        }
    }
}

public enum CLIProcessError: LocalizedError, Sendable {
    case executableNotFound(String)
    case timedOut(Int)
    case nonZeroExit(Int32, String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .executableNotFound(let exe):
            return "Executable not found: '\(exe)'. Check the binary path or PATH in Settings."
        case .timedOut(let sec):
            return "Request timed out after \(sec)s."
        case .nonZeroExit(let code, let stderr):
            let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if detail.isEmpty {
                return "CLI exited with error code \(code)."
            }
            return "CLI error (exit \(code)): \(String(detail.prefix(350)))"
        case .cancelled:
            return "Request cancelled."
        }
    }
}

public struct CLIProcessRunner {
    public static func buildArguments(
        for profile: ProviderProfile,
        request: PromptRequest,
        tempPromptFileURL: URL? = nil
    ) -> [String] {
        let replacements: [String: String] = [
            "{{prompt}}": request.renderedPrompt,
            "{{text}}": request.targetText,
            "{{context}}": request.contextSentence ?? "",
            "{{action}}": request.actionName,
            "{{model}}": profile.model,
            "{{system}}": request.systemPrompt,
            "{{session_id}}": request.sessionId ?? "",
            "{{prompt_file}}": tempPromptFileURL?.path ?? ""
        ]

        func substitute(_ token: String) -> String {
            var result = token
            for (placeholder, value) in replacements {
                if result.contains(placeholder) {
                    result = result.replacingOccurrences(of: placeholder, with: value)
                }
            }
            return result
        }

        var args: [String] = []

        // Inject modelFlag automatically before positional prompt if model is set and {{model}} not manually used
        let templateUsesModelPlaceholder = profile.args.contains { $0.contains("{{model}}") }
        let shouldInjectModelFlag = !templateUsesModelPlaceholder
            && !(profile.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            && !(profile.modelFlag?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

        let shouldInjectFollowUp = request.isFollowUp
            && profile.followUpMode == .nativeResume
            && !(request.sessionId?.isEmpty ?? true)
            && !profile.followUpArgs.isEmpty

        // Insert optional flags right after a leading subcommand (e.g. `codex exec`, `opencode run`) or at index 0
        var prefixArgs: [String] = []
        var remainingArgs = profile.args
        if let first = remainingArgs.first, !first.hasPrefix("-"), !first.contains("{{") {
            prefixArgs.append(first)
            remainingArgs.removeFirst()
        }

        args.append(contentsOf: prefixArgs.map(substitute))

        if shouldInjectModelFlag, let flag = profile.modelFlag {
            args.append(flag)
            args.append(profile.model.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        if shouldInjectFollowUp {
            args.append(contentsOf: profile.followUpArgs.map(substitute))
        }

        args.append(contentsOf: remainingArgs.map(substitute))

        // Silence unused warning
        _ = replacements.count
        return args
    }

    @discardableResult
    public static func run(
        profile: ProviderProfile,
        request: PromptRequest,
        onEvent: @escaping @Sendable (StreamEvent) -> Void,
        onComplete: @escaping @Sendable (Result<Void, Error>) -> Void
    ) -> CLIExecutionHandle {
        let handle = CLIExecutionHandle()

        DispatchQueue.global(qos: .userInitiated).async {
            guard let executablePath = ExecutableResolver.resolve(profile.executable) else {
                onComplete(.failure(CLIProcessError.executableNotFound(profile.executable)))
                return
            }

            var tempFileURL: URL?
            if profile.inputMode == .tempFile {
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("forcelookup-\(UUID().uuidString).txt")
                do {
                    try request.renderedPrompt.write(to: tmp, atomically: true, encoding: .utf8)
                    tempFileURL = tmp
                } catch {
                    onComplete(.failure(error))
                    return
                }
            }

            let cleanupTemp = {
                if let url = tempFileURL {
                    try? FileManager.default.removeItem(at: url)
                }
            }

            let process = Process()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = buildArguments(for: profile, request: request, tempPromptFileURL: tempFileURL)

            if let wd = profile.workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines), !wd.isEmpty {
                let expanded = (wd as NSString).expandingTildeInPath
                if FileManager.default.fileExists(atPath: expanded) {
                    process.currentDirectoryURL = URL(fileURLWithPath: expanded)
                }
            } else {
                process.currentDirectoryURL = FileManager.default.temporaryDirectory
            }

            var env = ProcessInfo.processInfo.environment
            env["PATH"] = ExecutableResolver.combinedPATHString()
            env["NO_COLOR"] = "1"
            env["TERM"] = "dumb"
            for (k, v) in profile.env where !k.isEmpty {
                env[k] = v
            }
            process.environment = env

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            var stdinPipe: Pipe?
            if profile.inputMode == .stdin {
                let pipe = Pipe()
                process.standardInput = pipe
                stdinPipe = pipe
            } else {
                process.standardInput = FileHandle.nullDevice
            }

            let parser = StreamParserFactory.make(for: profile)
            let stateLock = NSLock()
            var stderrData = Data()
            var didTimeout = false
            var didFinish = false

            let stdoutHandle = stdoutPipe.fileHandleForReading
            let stderrHandle = stderrPipe.fileHandleForReading

            stdoutHandle.readabilityHandler = { fh in
                let chunk = fh.availableData
                if chunk.isEmpty {
                    fh.readabilityHandler = nil
                    return
                }
                stateLock.lock()
                let events = parser.feed(chunk)
                stateLock.unlock()
                for ev in events {
                    onEvent(ev)
                }
            }

            stderrHandle.readabilityHandler = { fh in
                let chunk = fh.availableData
                if chunk.isEmpty {
                    fh.readabilityHandler = nil
                    return
                }
                stateLock.lock()
                stderrData.append(chunk)
                stateLock.unlock()
            }

            let timeoutTimer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
            let timeoutSec = max(5, profile.timeoutSeconds)
            timeoutTimer.schedule(deadline: .now() + .seconds(timeoutSec))
            timeoutTimer.setEventHandler {
                stateLock.lock()
                let alreadyDone = didFinish
                if !alreadyDone { didTimeout = true }
                stateLock.unlock()
                if !alreadyDone {
                    handle.cancel()
                }
            }

            process.terminationHandler = { proc in
                timeoutTimer.cancel()
                stdoutHandle.readabilityHandler = nil
                stderrHandle.readabilityHandler = nil

                // Drain remaining bytes
                let trailingOut = stdoutHandle.readDataToEndOfFile()
                let trailingErr = stderrHandle.readDataToEndOfFile()

                stateLock.lock()
                didFinish = true
                if !trailingErr.isEmpty { stderrData.append(trailingErr) }
                var finalEvents: [StreamEvent] = []
                if !trailingOut.isEmpty {
                    finalEvents.append(contentsOf: parser.feed(trailingOut))
                }
                finalEvents.append(contentsOf: parser.finish())
                let timedOut = didTimeout
                let errString = String(data: stderrData, encoding: .utf8) ?? ""
                stateLock.unlock()

                cleanupTemp()

                for ev in finalEvents {
                    onEvent(ev)
                }

                if timedOut {
                    onComplete(.failure(CLIProcessError.timedOut(timeoutSec)))
                } else if handle.isCancelled {
                    onComplete(.failure(CLIProcessError.cancelled))
                } else if proc.terminationStatus != 0 {
                    onComplete(.failure(CLIProcessError.nonZeroExit(proc.terminationStatus, errString)))
                } else {
                    onComplete(.success(()))
                }
            }

            handle.attach(process)

            do {
                try process.run()
                timeoutTimer.resume()

                if let stdinPipe {
                    if let data = request.renderedPrompt.data(using: .utf8) {
                        stdinPipe.fileHandleForWriting.write(data)
                    }
                    try? stdinPipe.fileHandleForWriting.close()
                }
            } catch {
                timeoutTimer.cancel()
                stdoutHandle.readabilityHandler = nil
                stderrHandle.readabilityHandler = nil
                cleanupTemp()
                onComplete(.failure(error))
            }
        }

        return handle
    }
}
