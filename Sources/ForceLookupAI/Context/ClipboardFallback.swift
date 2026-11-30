import Cocoa
import Carbon

public enum ClipboardFallback {
    private struct SavedPasteboardItem {
        let payloads: [(NSPasteboard.PasteboardType, Data)]
    }

    /// Snapshots NSPasteboard.general, sends Cmd+C, waits briefly for updated text, and restores the original pasteboard.
    @MainActor
    public static func copySelectedTextSafely() async -> String? {
        let pb = NSPasteboard.general
        let saved = snapshot(pb)
        let beforeCount = pb.changeCount

        sendCommandC()

        // Poll up to 160ms in 20ms increments for pasteboard update
        var copied: String?
        for _ in 0..<8 {
            try? await Task.sleep(nanoseconds: 20_000_000)
            if pb.changeCount != beforeCount {
                if let text = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !text.isEmpty {
                    copied = text
                }
                break
            }
        }

        // Restore original pasteboard if it changed
        if pb.changeCount != beforeCount {
            restore(saved, to: pb)
        }

        return copied
    }

    private static func sendCommandC() {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let keyCodeC: CGKeyCode = CGKeyCode(kVK_ANSI_C)

        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCodeC, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCodeC, keyDown: false) else {
            return
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }

    private static func snapshot(_ pb: NSPasteboard) -> [SavedPasteboardItem] {
        guard let items = pb.pasteboardItems else { return [] }
        return items.map { item in
            let payloads: [(NSPasteboard.PasteboardType, Data)] = item.types.compactMap { type in
                guard let data = item.data(forType: type) else { return nil }
                return (type, data)
            }
            return SavedPasteboardItem(payloads: payloads)
        }
    }

    private static func restore(_ saved: [SavedPasteboardItem], to pb: NSPasteboard) {
        pb.clearContents()
        guard !saved.isEmpty else { return }
        let restoredItems: [NSPasteboardItem] = saved.map { savedItem in
            let item = NSPasteboardItem()
            for (type, data) in savedItem.payloads {
                item.setData(data, forType: type)
            }
            return item
        }
        pb.writeObjects(restoredItems)
    }
}
