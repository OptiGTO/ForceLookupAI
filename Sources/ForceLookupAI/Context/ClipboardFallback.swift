import Cocoa
import Carbon

@MainActor
public enum ClipboardFallback {
    private struct SavedPasteboardItem {
        let payloads: [(NSPasteboard.PasteboardType, Data)]
    }
    private static var copying = false

    public static func copySelectedTextSafely(from pid: pid_t, document: Bool) async -> String? {
        guard AXTextReader.isAccessibilityTrusted(), pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        return await capture(from: .general, timeout: document ? .milliseconds(480) : .milliseconds(200),
                             stillActive: { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid },
                             copy: { sendCommandC(to: pid) })
    }

    /// Wait for a fresh, stable generation, not just the first clearContents().
    /// Some PDF and browser views publish their text a few frames later.
    static func capture(from pb: NSPasteboard, timeout: Duration, stillActive: () -> Bool,
                        copy: () -> Void) async -> String? {
        guard !copying, stillActive(), !Task.isCancelled else { return nil }
        copying = true
        defer { copying = false }
        let original = pb.changeCount
        guard let saved = snapshot(pb), original == pb.changeCount, stillActive() else { return nil }
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        copy()
        var generation: Int?
        var lastText: String?
        var stableSince = clock.now

        while clock.now < deadline {
            do { try await Task.sleep(for: .milliseconds(15)) } catch { break }
            guard stillActive() else { return nil }
            let current = pb.changeCount
            guard current != original else { continue }
            let text = selectedText(from: pb)
            guard current == pb.changeCount else { continue }
            if let generation, generation != current, let lastText,
               text?.contains(lastText) != true {
                // Another copy superseded this lookup. Do not read it into the
                // prompt or overwrite it with the old pasteboard.
                return nil
            }
            if generation != current || lastText != text {
                generation = current
                lastText = text
                stableSince = clock.now
            } else if text != nil && clock.now - stableSince >= .milliseconds(45) {
                break
            }
        }

        guard let generation, stillActive(), generation == pb.changeCount else { return nil }
        restore(saved, to: pb)
        return Task.isCancelled ? nil : lastText
    }

    static func selectedText(from pb: NSPasteboard) -> String? {
        let pieces = (pb.pasteboardItems ?? []).compactMap { item -> String? in
            if let text = item.string(forType: .string), !text.isEmpty { return text }
            for type in ["public.utf16-external-plain-text", "public.utf16-plain-text"] {
                if let bytes = item.data(forType: .init(type)), let text = String(data: bytes, encoding: .utf16),
                   !text.isEmpty { return text }
            }
            if let rtf = item.data(forType: .rtf), let rich = NSAttributedString(rtf: rtf, documentAttributes: nil) {
                return rich.string
            }
            if let rtfd = item.data(forType: .rtfd), let rich = NSAttributedString(rtfd: rtfd, documentAttributes: nil) {
                return rich.string
            }
            return nil
        }
        let result = pieces.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }

    private static func sendCommandC(to pid: pid_t) {
        guard !IsSecureEventInputEnabled(), AXTextReader.isAccessibilityTrusted(),
              CGPreflightPostEventAccess(),
              let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false) else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(pid)
        up.postToPid(pid)
    }

    private static func snapshot(_ pb: NSPasteboard) -> [SavedPasteboardItem]? {
        guard let items = pb.pasteboardItems else { return (pb.types ?? []).isEmpty ? [] : nil }
        var saved: [SavedPasteboardItem] = []
        for item in items {
            let payloads: [(NSPasteboard.PasteboardType, Data)] = item.types.compactMap { type in
                guard let data = item.data(forType: type) else { return nil }
                return (type, data)
            }
            guard !payloads.isEmpty else { return nil }
            saved.append(SavedPasteboardItem(payloads: payloads))
        }
        return saved
    }

    private static func restore(_ saved: [SavedPasteboardItem], to pb: NSPasteboard) {
        pb.clearContents()
        guard !saved.isEmpty else { return }
        let restoredItems: [NSPasteboardItem] = saved.map { savedItem in
            let item = NSPasteboardItem()
            for (type, data) in savedItem.payloads { item.setData(data, forType: type) }
            return item
        }
        pb.writeObjects(restoredItems)
    }
}
