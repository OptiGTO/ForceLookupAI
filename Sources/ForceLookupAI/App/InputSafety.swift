import Cocoa

/// A second copy may have the same bundle ID but a different code signature.
/// Keep it away from all permission requests, monitors and global hotkeys.
enum InputSafety: String {
    case disabled, duplicate, systemSettings, waitingForAccess, ready

    static func resolve(enabled: Bool, hasPeer: Bool, frontmost: String?, trusted: Bool) -> Self {
        guard enabled else { return .disabled }
        guard !hasPeer else { return .duplicate }
        guard frontmost != "com.apple.systempreferences" else { return .systemSettings }
        return trusted ? .ready : .waitingForAccess
    }

    static func hasPeer(current: pid_t, running: [pid_t]) -> Bool {
        running.contains { $0 > 0 && $0 != current }
    }

    @MainActor static var anotherCopyRunning: Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        return hasPeer(current: ProcessInfo.processInfo.processIdentifier,
                       running: apps.filter { !$0.isTerminated }.map(\.processIdentifier))
    }
}
