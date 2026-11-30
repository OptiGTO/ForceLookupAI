import Foundation

public enum AppLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case en
    case ko

    public var id: String { rawValue }

    public var shortCode: String {
        switch self {
        case .en: return "EN"
        case .ko: return "KO"
        }
    }

    public var displayName: String {
        switch self {
        case .en: return "English"
        case .ko: return "한국어"
        }
    }

    public var toggled: AppLanguage {
        self == .en ? .ko : .en
    }

    /// Returns English or Korean copy based on the active language.
    @inline(__always)
    public func t(_ en: String, _ ko: String) -> String {
        self == .en ? en : ko
    }
}
