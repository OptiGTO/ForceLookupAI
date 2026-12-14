import Foundation

/// Serializes UI delivery across pipe callbacks. Send the first text immediately,
/// then batch adjacent deltas without delaying completion or losing the last bytes.
final class StreamDelivery: @unchecked Sendable {
    private let lock = NSLock()
    private let onEvent: @MainActor @Sendable (StreamEvent) -> Void
    private let onComplete: @MainActor @Sendable (Result<Void, Error>) -> Void
    private var sessionID: String?
    private var receivedText = false
    private var pending = ""
    private var scheduled = false
    private var finished = false

    init(onEvent: @escaping @MainActor @Sendable (StreamEvent) -> Void,
         onComplete: @escaping @MainActor @Sendable (Result<Void, Error>) -> Void) {
        self.onEvent = onEvent
        self.onComplete = onComplete
    }

    func receive(_ event: StreamEvent) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }

        switch event {
        case .sessionId(let id):
            guard id != sessionID else { return }
            sessionID = id
        case .delta(let text):
            guard !text.isEmpty else { return }
            if receivedText {
                pending.append(text)
                if !scheduled {
                    scheduled = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(40)) { [weak self] in
                        self?.flushScheduled()
                    }
                }
                return
            }
            receivedText = true
        case .replaceFinal:
            receivedText = true
            pending = ""
        case .status, .error:
            break
        }
        flushLocked()
        DispatchQueue.main.async { [onEvent] in onEvent(event) }
    }

    func finish(_ result: Result<Void, Error>) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }
        finished = true
        flushLocked()
        DispatchQueue.main.async { [onComplete] in onComplete(result) }
    }

    private func flushScheduled() {
        lock.lock()
        defer { lock.unlock() }
        scheduled = false
        flushLocked()
    }

    private func flushLocked() {
        guard !pending.isEmpty else { return }
        let text = pending
        pending = ""
        DispatchQueue.main.async { [onEvent] in onEvent(.delta(text)) }
    }
}
