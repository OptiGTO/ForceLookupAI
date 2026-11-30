import Cocoa
import ApplicationServices
import NaturalLanguage

public enum ExtractionMethod: String, Sendable {
    case axSelected
    case axCursorWordSentence
    case axElementValue
    case clipboard
    case visionOCR
    case manual

    public func displayName(for lang: AppLanguage) -> String {
        switch self {
        case .axSelected: return lang.t("Selected Text (AX)", "선택 텍스트 (AX)")
        case .axCursorWordSentence: return lang.t("Cursor Word & Sentence (AX)", "커서 단어·문장 (AX)")
        case .axElementValue: return lang.t("UI Element Text (AX)", "UI 요소 텍스트 (AX)")
        case .clipboard: return lang.t("Selected Text (Clipboard)", "선택 텍스트 (클립보드)")
        case .visionOCR: return lang.t("Screen OCR (Vision)", "화면 OCR (Vision)")
        case .manual: return lang.t("Manual Input", "직접 입력")
        }
    }
}

public enum LookupScope: String, CaseIterable, Sendable {
    case word
    case sentence

    public func displayName(for lang: AppLanguage) -> String {
        switch self {
        case .word: return lang.t("Word", "단어")
        case .sentence: return lang.t("Sentence", "문장")
        }
    }
}

public struct ExtractedText: Sendable {
    public var word: String?
    public var sentence: String?
    public var selectedText: String?
    public var sourceAppName: String?
    public var sourceBundleId: String?
    public var method: ExtractionMethod

    public var isEmpty: Bool {
        (selectedText?.isEmpty ?? true) && (word?.isEmpty ?? true) && (sentence?.isEmpty ?? true)
    }

    public var hasBothWordAndSentence: Bool {
        guard let w = word, let s = sentence else { return false }
        return !w.isEmpty && !s.isEmpty && w != s
    }

    public func targetText(for scope: LookupScope) -> String {
        if let selected = selectedText, !selected.isEmpty {
            return selected
        }
        switch scope {
        case .word:
            return word ?? sentence ?? ""
        case .sentence:
            return sentence ?? word ?? ""
        }
    }

    public func contextSentence(for scope: LookupScope) -> String? {
        if let selected = selectedText, !selected.isEmpty {
            return nil
        }
        switch scope {
        case .word:
            if let s = sentence, let w = word, s != w { return s }
            return nil
        case .sentence:
            return nil
        }
    }
}

public enum AXTextReader {
    private static let chromiumElectronBundles: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.canary",
        "company.thebrowser.Browser",
        "com.brave.Browser",
        "com.microsoft.edgemac",
        "com.vivaldi.Vivaldi",
        "org.chromium.Chromium",
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92", // Cursor
        "com.tinyspeck.slackmacgap",
        "notion.id",
        "md.obsidian",
        "com.hnc.Discord",
        "com.electron.realtimeboard"
    ]

    public static func isAccessibilityTrusted(prompt: Bool = false) -> Bool {
        if prompt {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        }
        return AXIsProcessTrusted()
    }

    /// Converts Cocoa global coordinates (bottom-left of primary screen) to Accessibility / CG coordinates (top-left of primary screen).
    public static func cocoaToAXPoint(_ cocoaPoint: CGPoint) -> CGPoint {
        let primaryHeight = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.screens.first?.frame.height
            ?? 0
        return CGPoint(x: cocoaPoint.x, y: primaryHeight - cocoaPoint.y)
    }

    public static func extract(
        atCocoaPoint cocoaPoint: CGPoint?,
        preferSelectionOverCursor: Bool,
        enableChromiumAX: Bool
    ) -> ExtractedText? {
        guard isAccessibilityTrusted(prompt: false) else { return nil }

        let frontApp = NSWorkspace.shared.frontmostApplication
        let appName = frontApp?.localizedName
        let bundleId = frontApp?.bundleIdentifier

        if enableChromiumAX, let pid = frontApp?.processIdentifier, let bid = bundleId {
            maybeEnableEnhancedAX(pid: pid, bundleId: bid)
        }

        let axPoint = cocoaPoint.map(cocoaToAXPoint)

        // 1. Check focused element selected text first
        if let selected = readSelectedText(nearAXPoint: preferSelectionOverCursor ? nil : axPoint) {
            return ExtractedText(
                word: nil,
                sentence: nil,
                selectedText: selected,
                sourceAppName: appName,
                sourceBundleId: bundleId,
                method: .axSelected
            )
        }

        // 2. If we have a cursor point, perform hit-test for word + surrounding sentence
        if let point = axPoint {
            let systemWide = AXUIElementCreateSystemWide()
            var hitRef: AXUIElement?
            let err = AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &hitRef)
            if err == .success, let element = hitRef {
                if isSecureField(element) {
                    return nil
                }

                // Enable enhanced AX on hit element's owning app too (even if not frontmost)
                if enableChromiumAX {
                    var hitPid: pid_t = 0
                    if AXUIElementGetPid(element, &hitPid) == .success {
                        if let app = NSRunningApplication(processIdentifier: hitPid),
                           let hitBid = app.bundleIdentifier {
                            maybeEnableEnhancedAX(pid: hitPid, bundleId: hitBid)
                        }
                    }
                }

                if let (word, sentence) = readWordAndSentenceWithAncestors(element: element, at: point) {
                    return ExtractedText(
                        word: word,
                        sentence: sentence,
                        selectedText: nil,
                        sourceAppName: appName,
                        sourceBundleId: bundleId,
                        method: .axCursorWordSentence
                    )
                }

                if let fallbackText = readElementFallbackText(element: element) {
                    let trimmed = fallbackText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        return ExtractedText(
                            word: trimmed.count <= 40 ? trimmed : nil,
                            sentence: trimmed,
                            selectedText: nil,
                            sourceAppName: appName,
                            sourceBundleId: bundleId,
                            method: .axElementValue
                        )
                    }
                }
            }
        }

        return nil
    }

    private static func maybeEnableEnhancedAX(pid: pid_t, bundleId: String) {
        guard chromiumElectronBundles.contains(bundleId) else { return }
        let appElem = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(appElem, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(appElem, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    private static func isSecureField(_ element: AXUIElement) -> Bool {
        if let subrole = copyStringAttribute(element, kAXSubroleAttribute), subrole == kAXSecureTextFieldSubrole {
            return true
        }
        return false
    }

    private static func readSelectedText(nearAXPoint point: CGPoint?) -> String? {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focused = focusedRef else {
            return nil
        }
        let focusedElement = focused as! AXUIElement

        if isSecureField(focusedElement) { return nil }

        guard let selected = copyStringAttribute(focusedElement, kAXSelectedTextAttribute)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !selected.isEmpty else {
            return nil
        }

        // If triggered via cursor (Force Click), check whether cursor is near the selected range
        if let pt = point {
            var rangeRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(focusedElement, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
               let rangeVal = rangeRef {
                var boundsRef: CFTypeRef?
                if AXUIElementCopyParameterizedAttributeValue(
                    focusedElement,
                    kAXBoundsForRangeParameterizedAttribute as CFString,
                    rangeVal,
                    &boundsRef
                ) == .success, let boundsVal = boundsRef {
                    var rect = CGRect.zero
                    if AXValueGetValue(boundsVal as! AXValue, .cgRect, &rect), !rect.isEmpty {
                        let expanded = rect.insetBy(dx: -48, dy: -48)
                        if !expanded.contains(pt) {
                            return nil
                        }
                    }
                }
            }
        }

        return selected
    }

    private static func readWordAndSentenceWithAncestors(element: AXUIElement, at point: CGPoint) -> (String?, String?)? {
        if let direct = readWordAndSentence(element: element, at: point) {
            return direct
        }
        // In Safari / Chrome / WebKit, AXLink or inline wrappers often delegate range lookup to a child AXStaticText or parent
        var childrenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &childrenRef) == .success,
           let children = childrenRef as? [AXUIElement] {
            for child in children.prefix(6) {
                if let res = readWordAndSentence(element: child, at: point) {
                    return res
                }
            }
        }
        var current = element
        for _ in 0..<2 {
            var parentRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &parentRef) == .success,
                  let parent = parentRef else { break }
            let parentElem = parent as! AXUIElement
            if isSecureField(parentElem) { break }
            if let res = readWordAndSentence(element: parentElem, at: point) {
                return res
            }
            current = parentElem
        }
        return nil
    }

    private static func readWordAndSentence(element: AXUIElement, at point: CGPoint) -> (String?, String?)? {
        var mutablePoint = point
        guard let pointVal = AXValueCreate(.cgPoint, &mutablePoint) else { return nil }

        var rangeRef: CFTypeRef?
        let rangeErr = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXRangeForPositionParameterizedAttribute as CFString,
            pointVal,
            &rangeRef
        )
        guard rangeErr == .success, let rangeObj = rangeRef else {
            return nil
        }

        var hitRange = CFRange(location: 0, length: 0)
        guard AXValueGetValue(rangeObj as! AXValue, .cfRange, &hitRange), hitRange.location >= 0 else {
            return nil
        }

        // Fetch total character count if available to clamp cleanly
        var totalChars: Int?
        var countRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXNumberOfCharactersAttribute as CFString, &countRef) == .success,
           let num = countRef as? NSNumber {
            totalChars = num.intValue
        }

        let windowRadius = 400
        let startLoc = max(0, hitRange.location - windowRadius)
        let desiredEnd = hitRange.location + max(1, hitRange.length) + windowRadius
        let endLoc = totalChars.map { min($0, desiredEnd) } ?? desiredEnd
        let length = max(1, endLoc - startLoc)

        var queryRange = CFRange(location: startLoc, length: length)
        guard let rangeParam = AXValueCreate(.cfRange, &queryRange) else { return nil }

        var textRef: CFTypeRef?
        let textErr = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXStringForRangeParameterizedAttribute as CFString,
            rangeParam,
            &textRef
        )

        var chunk: String?
        if textErr == .success, let str = textRef as? String, !str.isEmpty {
            chunk = str
        } else if let fullVal = copyStringAttribute(element, kAXValueAttribute), !fullVal.isEmpty {
            // Fallback to slicing kAXValueAttribute directly
            let ns = fullVal as NSString
            let clampedStart = min(max(0, startLoc), ns.length)
            let clampedLen = min(length, ns.length - clampedStart)
            if clampedLen > 0 {
                chunk = ns.substring(with: NSRange(location: clampedStart, length: clampedLen))
            }
        }

        guard let textChunk = chunk, !textChunk.isEmpty else { return nil }
        let relativeUTF16Offset = max(0, hitRange.location - startLoc)
        return tokenizeWordAndSentence(in: textChunk, atUTF16Offset: relativeUTF16Offset)
    }

    public static func tokenizeWordAndSentence(in text: String, atUTF16Offset utf16Offset: Int) -> (String?, String?) {
        let utf16 = text.utf16
        guard !utf16.isEmpty else { return (nil, nil) }
        let safeOffset = min(max(0, utf16Offset), max(0, utf16.count - 1))
        guard let utf16Idx = utf16.index(utf16.startIndex, offsetBy: safeOffset, limitedBy: utf16.endIndex),
              let strIndex = String.Index(utf16Idx, within: text) ?? text.indices.first else {
            return (nil, nil)
        }

        let wordTokenizer = NLTokenizer(unit: .word)
        wordTokenizer.string = text
        var word: String?
        wordTokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            if range.contains(strIndex) || (strIndex == range.upperBound) {
                word = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                return false
            }
            return true
        }

        let sentenceTokenizer = NLTokenizer(unit: .sentence)
        sentenceTokenizer.string = text
        var sentence: String?
        sentenceTokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            if range.contains(strIndex) || (strIndex == range.upperBound) {
                sentence = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                return false
            }
            return true
        }

        // Clean overly long single lines without punctuation
        if let s = sentence, s.count > 600 {
            let ns = s as NSString
            sentence = ns.substring(to: 600)
        }
        return (word?.isEmpty == true ? nil : word, sentence?.isEmpty == true ? nil : sentence)
    }

    private static func readElementFallbackText(element: AXUIElement) -> String? {
        let attrs = [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute]
        for attr in attrs {
            if let str = copyStringAttribute(element, attr)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !str.isEmpty, str.count <= 1500 {
                return str
            }
        }
        // Check immediate parent once (useful for web link / static text wrappers)
        var parentRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &parentRef) == .success,
           let parent = parentRef {
            let parentElem = parent as! AXUIElement
            if !isSecureField(parentElem) {
                for attr in attrs {
                    if let str = copyStringAttribute(parentElem, attr)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !str.isEmpty, str.count <= 800 {
                        return str
                    }
                }
            }
        }
        return nil
    }

    private static func copyStringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let str = value as? String else {
            return nil
        }
        return str
    }
}
