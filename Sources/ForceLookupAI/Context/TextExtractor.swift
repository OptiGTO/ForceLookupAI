import Cocoa

public enum TriggerSourceKind: Sendable {
    case forceClick(cocoaPoint: CGPoint)
    case globalHotkey
    case menuBar
}

public enum TextExtractor {
    @MainActor
    public static func extract(
        trigger: TriggerSourceKind,
        settings: AppSettings
    ) async -> ExtractedText? {
        let frontApp = NSWorkspace.shared.frontmostApplication
        let appName = frontApp?.localizedName
        let bundleId = frontApp?.bundleIdentifier

        let cursorPoint: CGPoint?
        let preferSelection: Bool
        switch trigger {
        case .forceClick(let pt):
            cursorPoint = pt
            preferSelection = false
        case .globalHotkey, .menuBar:
            cursorPoint = NSEvent.mouseLocation
            preferSelection = true
        }

        // Tier 0 & Tier 1: Accessibility API (selected text + cursor hit-test)
        if let axResult = AXTextReader.extract(
            atCocoaPoint: cursorPoint,
            preferSelectionOverCursor: preferSelection,
            enableChromiumAX: settings.enableChromiumAX
        ), !axResult.isEmpty {
            return axResult
        }

        // Tier 0b: Clipboard Cmd+C fallback (for Electron/WebViews where text is selected but AX doesn't expose it)
        if settings.enableClipboardFallback {
            if let copied = await ClipboardFallback.copySelectedTextSafely(), !copied.isEmpty {
                return ExtractedText(
                    word: nil,
                    sentence: nil,
                    selectedText: copied,
                    sourceAppName: appName,
                    sourceBundleId: bundleId,
                    method: .clipboard
                )
            }
        }

        // Tier 2 (Opt-in): Apple Vision OCR around cursor
        if settings.enableVisionOCR, let pt = cursorPoint {
            if let (word, sentence) = await VisionOCRFallback.recognizeText(aroundCocoaPoint: pt),
               !(word?.isEmpty ?? true) || !(sentence?.isEmpty ?? true) {
                return ExtractedText(
                    word: word,
                    sentence: sentence,
                    selectedText: nil,
                    sourceAppName: appName,
                    sourceBundleId: bundleId,
                    method: .visionOCR
                )
            }
        }

        return nil
    }
}
