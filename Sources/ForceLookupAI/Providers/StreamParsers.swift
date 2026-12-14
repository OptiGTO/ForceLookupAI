import Foundation

public enum StreamEvent: Equatable, Sendable {
    case delta(String)
    case replaceFinal(String)
    case sessionId(String)
    case status(String)
    case error(String)
}

public protocol StreamOutputParser: AnyObject {
    func feed(_ data: Data) -> [StreamEvent]
    func finish() -> [StreamEvent]
}

public enum ANSIStripper {
    private static let pattern = #"\x1B(?:\[[0-9;?]*[ -/]*[@-~]|\][^\x07\x1B]*(?:\x07|\x1B\\)|[@-Z\\-_])"#
    private static let regex: NSRegularExpression? = try? NSRegularExpression(pattern: pattern, options: [])

    public static func strip(_ input: String) -> String {
        guard let regex, input.contains("\u{1B}") else { return input }
        let range = NSRange(input.startIndex..., in: input)
        return regex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: "")
    }
}

public enum JSONPathExtractor {
    public static func string(at path: String, in object: Any) -> String? {
        guard let value = value(at: path, in: object) else { return nil }
        if let str = value as? String {
            return str
        }
        return nil
    }

    public static func value(at path: String, in object: Any) -> Any? {
        let components = path.split(separator: ".").map(String.init)
        var current: Any = object
        for key in components {
            if let dict = current as? [String: Any] {
                guard let next = dict[key] else { return nil }
                current = next
            } else if let array = current as? [Any], let index = Int(key), array.indices.contains(index) {
                current = array[index]
            } else {
                return nil
            }
        }
        return current
    }
}

// MARK: - Universal Plain Text Parser

public final class PlainTextStreamParser: StreamOutputParser {
    private let stripAnsi: Bool
    private var pendingBytes = Data()

    public init(stripAnsi: Bool = true) {
        self.stripAnsi = stripAnsi
    }

    public func feed(_ data: Data) -> [StreamEvent] {
        guard !data.isEmpty else { return [] }
        pendingBytes.append(data)

        // Decode valid UTF-8 prefix; keep trailing incomplete multibyte sequence
        var validLength = pendingBytes.count
        var decoded: String?
        for trim in 0..<min(4, pendingBytes.count) {
            let candidateLength = pendingBytes.count - trim
            if let str = String(data: pendingBytes.prefix(candidateLength), encoding: .utf8) {
                decoded = str
                validLength = candidateLength
                break
            }
        }

        if let str = decoded {
            pendingBytes.removeFirst(validLength)
            let cleaned = stripAnsi ? ANSIStripper.strip(str) : str
            return cleaned.isEmpty ? [] : [.delta(cleaned)]
        }
        return []
    }

    public func finish() -> [StreamEvent] {
        guard !pendingBytes.isEmpty else { return [] }
        let str = String(decoding: pendingBytes, as: UTF8.self)
        pendingBytes.removeAll()
        let cleaned = stripAnsi ? ANSIStripper.strip(str) : str
        return cleaned.isEmpty ? [] : [.delta(cleaned)]
    }
}

// MARK: - Line-Buffered NDJSON Base

public class LineBufferedJSONParser: StreamOutputParser {
    private var buffer = Data()

    public init() {}

    public func feed(_ data: Data) -> [StreamEvent] {
        guard !data.isEmpty else { return [] }
        // Search only the new bytes. Keep just the unfinished line across reads.
        var events: [StreamEvent] = []
        var start = data.startIndex
        while let newline = data[start...].firstIndex(of: 0x0A) {
            let part = data[start..<newline]
            let lineData: Data
            if buffer.isEmpty {
                lineData = part
            } else {
                buffer.append(part)
                lineData = buffer
                buffer = Data()
            }
            if let line = String(data: lineData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !line.isEmpty {
                events.append(contentsOf: parseLine(line))
            }
            start = data.index(after: newline)
        }
        if start < data.endIndex { buffer.append(data[start...]) }
        return events
    }

    public func finish() -> [StreamEvent] {
        guard !buffer.isEmpty else { return [] }
        let remaining = String(decoding: buffer, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        buffer.removeAll()
        guard !remaining.isEmpty else { return [] }
        return parseLine(remaining)
    }

    open func parseLine(_ line: String) -> [StreamEvent] {
        []
    }

    func decodeJSONObject(_ line: String) -> [String: Any]? {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }
}

// MARK: - agy stream-json Parser

public final class AgyStreamJsonParser: LineBufferedJSONParser {
    private var emittedDelta = false

    public override func parseLine(_ line: String) -> [StreamEvent] {
        guard let json = decodeJSONObject(line) else { return [] }
        var events: [StreamEvent] = []

        if let convId = json["conversation_id"] as? String, !convId.isEmpty {
            events.append(.sessionId(convId))
        }

        let eventType = json["event"] as? String ?? ""
        switch eventType {
        case "init":
            events.append(.status("Generating response..."))
        case "step_update":
            if let update = json["step_update"] as? [String: Any] {
                if let convId = update["conversation_id"] as? String, !convId.isEmpty {
                    events.append(.sessionId(convId))
                }
                let stepType = update["step_type"] as? String ?? ""
                if stepType == "agent_response", let delta = update["text_delta"] as? String, !delta.isEmpty {
                    emittedDelta = true
                    events.append(.delta(delta))
                }
            }
        case "result":
            if let result = json["result"] as? [String: Any] {
                if let convId = result["conversation_id"] as? String, !convId.isEmpty {
                    events.append(.sessionId(convId))
                }
                if let status = result["status"] as? String, status != "SUCCESS" {
                    let errMsg = (result["error"] as? String) ?? "agy 실행 실패 (\(status))"
                    events.append(.error(errMsg))
                } else if !emittedDelta, let response = result["response"] as? String, !response.isEmpty {
                    events.append(.replaceFinal(response))
                }
            }
        case "error":
            if let msg = (json["message"] as? String) ?? (json["error"] as? String) {
                events.append(.error(msg))
            }
        default:
            break
        }
        return events
    }
}

// MARK: - Claude stream-json Parser

public final class ClaudeStreamJsonParser: LineBufferedJSONParser {
    private var emittedDelta = false

    public override func parseLine(_ line: String) -> [StreamEvent] {
        guard let json = decodeJSONObject(line) else { return [] }
        var events: [StreamEvent] = []

        if let sessionId = json["session_id"] as? String, !sessionId.isEmpty {
            events.append(.sessionId(sessionId))
        }

        let type = json["type"] as? String ?? ""
        switch type {
        case "system":
            if (json["subtype"] as? String) == "init" {
                events.append(.status("Connected to Claude..."))
            }
        case "stream_event":
            if let inner = json["event"] as? [String: Any],
               (inner["type"] as? String) == "content_block_delta",
               let delta = inner["delta"] as? [String: Any],
               (delta["type"] as? String) == "text_delta",
               let text = delta["text"] as? String, !text.isEmpty {
                emittedDelta = true
                events.append(.delta(text))
            }
        case "assistant":
            if !emittedDelta,
               let message = json["message"] as? [String: Any],
               let contents = message["content"] as? [[String: Any]] {
                let text = contents.compactMap { item -> String? in
                    guard (item["type"] as? String) == "text" else { return nil }
                    return item["text"] as? String
                }.joined()
                if !text.isEmpty {
                    emittedDelta = true
                    events.append(.replaceFinal(text))
                }
            }
        case "result":
            if (json["is_error"] as? Bool) == true {
                let err = (json["result"] as? String) ?? "Claude 실행 오류"
                events.append(.error(err))
            } else if !emittedDelta, let res = json["result"] as? String, !res.isEmpty {
                events.append(.replaceFinal(res))
            }
        default:
            if (json["is_error"] as? Bool) == true, let res = json["result"] as? String {
                events.append(.error(res))
            } else if !emittedDelta, let res = json["result"] as? String, !res.isEmpty {
                events.append(.replaceFinal(res))
            }
        }
        return events
    }
}

// MARK: - Codex exec --json Parser

public final class CodexJsonlParser: LineBufferedJSONParser {
    private var lastRenderedLengthById: [String: Int] = [:]

    public override func parseLine(_ line: String) -> [StreamEvent] {
        guard let json = decodeJSONObject(line) else { return [] }
        var events: [StreamEvent] = []

        if let threadId = json["thread_id"] as? String, !threadId.isEmpty {
            events.append(.sessionId(threadId))
        }

        let type = json["type"] as? String ?? ""
        switch type {
        case "thread.started":
            events.append(.status("Starting Codex session..."))
        case "turn.started":
            events.append(.status("Generating response..."))
        case "item.updated", "item.completed":
            if let item = json["item"] as? [String: Any],
               (item["type"] as? String) == "agent_message",
               let text = item["text"] as? String, !text.isEmpty {
                let itemId = (item["id"] as? String) ?? "default"
                let prevCount = lastRenderedLengthById[itemId] ?? 0
                if text.count > prevCount {
                    let startIdx = text.index(text.startIndex, offsetBy: prevCount)
                    let suffix = String(text[startIdx...])
                    lastRenderedLengthById[itemId] = text.count
                    events.append(.delta(suffix))
                } else if prevCount == 0 {
                    lastRenderedLengthById[itemId] = text.count
                    events.append(.delta(text))
                }
            }
        case "item.delta":
            if let delta = (json["delta"] as? String) ?? JSONPathExtractor.string(at: "delta.text", in: json), !delta.isEmpty {
                events.append(.delta(delta))
            }
        case "error", "turn.failed":
            let msg = JSONPathExtractor.string(at: "error.message", in: json)
                ?? (json["message"] as? String)
                ?? "Codex 실행 실패"
            events.append(.error(msg))
        default:
            break
        }
        return events
    }
}

// MARK: - Generic Declarative NDJSON Parser

public final class GenericNDJSONParser: LineBufferedJSONParser {
    private let rule: NDJSONRule
    private var emittedDelta = false

    public init(rule: NDJSONRule) {
        self.rule = rule
        super.init()
    }

    public override func parseLine(_ line: String) -> [StreamEvent] {
        guard let json = decodeJSONObject(line) else {
            return []
        }

        var events: [StreamEvent] = []

        for path in rule.sessionIdPaths {
            if let sid = JSONPathExtractor.string(at: path, in: json), !sid.isEmpty {
                events.append(.sessionId(sid))
                break
            }
        }

        for path in rule.errorPaths {
            if let err = JSONPathExtractor.string(at: path, in: json), !err.isEmpty {
                events.append(.error(err))
                return events
            }
        }

        if let eventField = rule.eventField, !eventField.isEmpty,
           let allowed = rule.allowedEvents, !allowed.isEmpty {
            let currentEvent = JSONPathExtractor.string(at: eventField, in: json) ?? ""
            if !allowed.contains(currentEvent) {
                return events
            }
        }

        for path in rule.deltaPaths {
            if let chunk = JSONPathExtractor.string(at: path, in: json), !chunk.isEmpty {
                emittedDelta = true
                events.append(.delta(chunk))
                return events
            }
        }

        if !emittedDelta {
            for path in rule.finalPaths {
                if let finalText = JSONPathExtractor.string(at: path, in: json), !finalText.isEmpty {
                    events.append(.replaceFinal(finalText))
                    return events
                }
            }
        }

        return events
    }
}

public enum StreamParserFactory {
    public static func make(for profile: ProviderProfile) -> StreamOutputParser {
        switch profile.outputParser {
        case .plainText:
            return PlainTextStreamParser(stripAnsi: profile.stripAnsi)
        case .ndjsonPath:
            return GenericNDJSONParser(rule: profile.ndjsonRule ?? NDJSONRule())
        case .agyStreamJson:
            return AgyStreamJsonParser()
        case .claudeStreamJson:
            return ClaudeStreamJsonParser()
        case .codexJsonl:
            return CodexJsonlParser()
        }
    }
}
