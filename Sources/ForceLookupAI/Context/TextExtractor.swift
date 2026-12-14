import Cocoa

public enum TriggerSourceKind: Sendable {
    case forceClick(cocoaPoint: CGPoint)
    case globalHotkey
    case menuBar
}

public enum TextExtractor {
    @MainActor
    public static func extract(trigger: TriggerSourceKind, settings: AppSettings,
                               selectionOnly: Bool = false) async -> ExtractedText? {
        let cursor: CGPoint
        let preferSelection: Bool
        switch trigger {
        case .forceClick(let pt):
            cursor = pt
            preferSelection = false
        case .globalHotkey, .menuBar:
            cursor = NSEvent.mouseLocation
            preferSelection = true
        }

        let info = AXTextReader.inspect(atCocoaPoint: cursor, preferSelection: preferSelection,
                                        enableChromiumAX: settings.enableChromiumAX)
        guard !info.isProtected else { return nil }
        let recentDrag = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDragged) < 12
        let waitForDocument = info.isDocument && (recentDrag || info.selectedText != nil || preferSelection || selectionOnly)
        let result = await resolve(info, clipboardEnabled: settings.enableClipboardFallback, selectionOnly: selectionOnly,
                                   copy: {
            guard let pid = info.pid else { return nil }
            return await ClipboardFallback.copySelectedTextSafely(from: pid, document: waitForDocument)
        }, cursor: { info.cursorText() })
        guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == info.pid else { return nil }
        if selectionOnly || result != nil { return result }

        if settings.enableVisionOCR,
           let (word, sentence) = await VisionOCRFallback.recognizeText(aroundCocoaPoint: cursor),
           !(word?.isEmpty ?? true) || !(sentence?.isEmpty ?? true) {
            return ExtractedText(word: word, sentence: sentence, selectedText: nil,
                                 sourceAppName: info.appName, sourceBundleId: info.bundleId, method: .visionOCR)
        }
        return nil
    }

    /// Browser and PDF selections can span multiple accessibility nodes. A
    /// cursor hit on one node must never preempt a complete selection.
    @MainActor
    static func resolve(_ info: AXTextReader.Inspection, clipboardEnabled: Bool, selectionOnly: Bool = false,
                        copy: () async -> String?, cursor: () -> ExtractedText?) async -> ExtractedText? {
        guard !info.isProtected else { return nil }
        let checkSelection = info.isDocument && clipboardEnabled
        if checkSelection, let copied = await copy(), !copied.isEmpty {
            if let ax = info.selectedText, ax.utf16.count > copied.utf16.count,
               ax.filter({ !$0.isWhitespace }).contains(copied.filter({ !$0.isWhitespace })) {
                return info.selection(ax, method: .axSelected)
            }
            return info.selection(copied, method: .clipboard)
        }
        if let ax = info.selectedText, !ax.isEmpty { return info.selection(ax, method: .axSelected) }
        if selectionOnly { return nil }
        if let hit = cursor(), !hit.isEmpty { return hit }
        if clipboardEnabled && !checkSelection, let text = await copy(), !text.isEmpty {
            return info.selection(text, method: .clipboard)
        }
        return nil
    }
}
