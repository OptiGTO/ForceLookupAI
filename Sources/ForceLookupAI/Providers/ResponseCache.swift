import Foundation

public struct CacheKey: Hashable, Sendable {
    public let language: AppLanguage
    public let providerId: String
    public let model: String
    public let actionId: String
    public let targetText: String
    public let contextSentence: String

    public init(
        language: AppLanguage = .en,
        providerId: String,
        model: String,
        actionId: String,
        targetText: String,
        contextSentence: String?
    ) {
        self.language = language
        self.providerId = providerId
        self.model = model
        self.actionId = actionId
        self.targetText = targetText
        self.contextSentence = contextSentence ?? ""
    }
}

public struct CachedResponse: Sendable {
    public let text: String
    public let sessionId: String?
    public let createdAt: Date
}

public final class ResponseCache {
    private let capacity: Int
    private var storage: [CacheKey: CachedResponse] = [:]
    private var order: [CacheKey] = []

    public init(capacity: Int = 80) {
        self.capacity = max(1, capacity)
    }

    public func get(_ key: CacheKey) -> CachedResponse? {
        guard let value = storage[key] else { return nil }
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
            order.append(key)
        }
        return value
    }

    public func set(_ key: CacheKey, text: String, sessionId: String?) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
        }
        storage[key] = CachedResponse(text: text, sessionId: sessionId, createdAt: Date())
        order.append(key)
        while order.count > capacity {
            let evicted = order.removeFirst()
            storage.removeValue(forKey: evicted)
        }
    }

    public func clear() {
        storage.removeAll()
        order.removeAll()
    }
}
