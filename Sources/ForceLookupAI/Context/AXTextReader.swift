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
        let info = inspect(atCocoaPoint: cocoaPoint, preferSelection: preferSelectionOverCursor,
                           enableChromiumAX: enableChromiumAX)
        if let text = info.selectedText { return info.selection(text, method: .axSelected) }
        return info.cursorText()
    }

    struct Inspection {
        var appName: String?
        var bundleId: String?
        var pid: pid_t?
        var point: CGPoint?
        var hit: AXUIElement?
        var isDocument = false
        var isProtected = false
        var selectedText: String?

        func selection(_ text: String, method: ExtractionMethod) -> ExtractedText {
            ExtractedText(word: nil, sentence: nil, selectedText: text,
                          sourceAppName: appName, sourceBundleId: bundleId, method: method)
        }

        // Delay cursor lookup until the selection paths have finished. It can be
        // expensive, and a successful single-word hit says nothing about selection.
        func cursorText() -> ExtractedText? {
            guard !isProtected, let element = hit, let point else { return nil }
            if let (word, sentence) = readWordAndSentenceWithAncestors(element: element, at: point),
               word != nil || sentence != nil {
                return ExtractedText(word: word, sentence: sentence, selectedText: nil,
                                     sourceAppName: appName, sourceBundleId: bundleId, method: .axCursorWordSentence)
            }
            guard let text = readElementFallbackText(element: element), !text.isEmpty else { return nil }
            return ExtractedText(word: text.count <= 40 ? text : nil, sentence: text, selectedText: nil,
                                 sourceAppName: appName, sourceBundleId: bundleId, method: .axElementValue)
        }
    }

    static func isDocumentApp(_ bundle: String?) -> Bool {
        guard let id = bundle?.lowercased() else { return false }
        return id.hasPrefix("com.apple.safari") || id.hasPrefix("com.google.chrome")
            || id.hasPrefix("com.microsoft.edgemac") || id.hasPrefix("org.mozilla.firefox")
            || id.hasPrefix("com.brave.browser") || id.hasPrefix("com.adobe.acrobat")
            || id.hasPrefix("com.adobe.reader") || id.contains("pdf")
            || ["com.apple.preview", "net.sourceforge.skim-app.skim", "company.thebrowser.browser",
                "company.thebrowser.dia", "com.vivaldi.vivaldi", "org.chromium.chromium",
                "com.openai.chat", "com.openai.atlas", "com.operasoftware.opera",
                "com.naver.whale", "com.kagi.kagimacos"].contains(id)
    }

    static func inspect(atCocoaPoint cocoaPoint: CGPoint?, preferSelection: Bool,
                        enableChromiumAX: Bool) -> Inspection {
        let front = NSWorkspace.shared.frontmostApplication
        var info = Inspection(appName: front?.localizedName, bundleId: front?.bundleIdentifier,
                              pid: front?.processIdentifier, point: cocoaPoint.map(cocoaToAXPoint),
                              isDocument: isDocumentApp(front?.bundleIdentifier))
        guard isAccessibilityTrusted() else { return info }
        if enableChromiumAX, let pid = info.pid, let id = info.bundleId {
            maybeEnableEnhancedAX(pid: pid, bundleId: id)
        }

        let system = AXUIElementCreateSystemWide()
        let focused = elementAttribute(system, kAXFocusedUIElementAttribute)
        if let point = info.point {
            var hit: AXUIElement?
            if AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
               let hit {
                info.hit = hit
                var pid: pid_t = 0
                if enableChromiumAX, AXUIElementGetPid(hit, &pid) == .success, pid != info.pid,
                   let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier {
                    maybeEnableEnhancedAX(pid: pid, bundleId: id)
                }
            }
        }
        // A hotkey refers to the focused document, even if the pointer
        // is parked over a different application.
        var roots = [focused].compactMap { $0 }
        if let hit = info.hit {
            var owner: pid_t = 0
            if !preferSelection || (AXUIElementGetPid(hit, &owner) == .success && owner == info.pid) {
                roots.append(hit)
            }
        }
        if roots.contains(where: isSecureField) {
            info.isProtected = true
            return info
        }

        // In WebKit and PDF views the focused node, the text under the pointer
        // and the owner of the complete selection are often different nodes.
        var visited = Set<AXUIElement>()
        for root in roots {
            var current: AXUIElement? = root
            for _ in 0..<8 {
                guard let node = current, visited.insert(node).inserted else { break }
                let role = copyStringAttribute(node, kAXRoleAttribute) ?? ""
                if role == kAXApplicationRole || role == kAXWindowRole { break }
                if role == "AXWebArea" || role.hasPrefix("AXPDF") { info.isDocument = true }
                if isSecureField(node) {
                    info.isProtected = true
                    info.selectedText = nil
                    return info
                }
                // A PDF/web selection can span pages and bounds may describe
                // only the first line. Keep the proximity check for native fields.
                let checkPoint = preferSelection || (info.isDocument && role != kAXTextFieldRole) ? nil : info.point
                if let text = readSelection(node, near: checkPoint),
                   info.selectedText == nil || text.utf16.count > (info.selectedText?.utf16.count ?? 0) {
                    info.selectedText = text
                }
                if !info.isDocument && info.selectedText != nil { return info }
                if role == "AXWebArea" { break }
                current = elementAttribute(node, kAXParentAttribute)
            }
        }
        return info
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

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    private static func elementAttribute(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let result = attribute(element, name), CFGetTypeID(result) == AXUIElementGetTypeID() else { return nil }
        return (result as! AXUIElement)
    }

    private static func parameterized(_ element: AXUIElement, _ name: String, _ value: CFTypeRef) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, name as CFString, value, &result) == .success else { return nil }
        return result
    }

    private static func readSelection(_ node: AXUIElement, near point: CGPoint?) -> String? {
        var best = ""
        func consider(_ value: String?) {
            guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  text.utf16.count > best.utf16.count else { return }
            best = text
        }
        let direct = copyStringAttribute(node, kAXSelectedTextAttribute)
        let single = attribute(node, kAXSelectedTextRangeAttribute)
        if let point, let single,
           let bounds = parameterized(node, kAXBoundsForRangeParameterizedAttribute, single),
           CFGetTypeID(bounds) == AXValueGetTypeID() {
            var rect = CGRect.zero
            if AXValueGetValue(bounds as! AXValue, .cgRect, &rect), !rect.isEmpty,
               !rect.insetBy(dx: -48, dy: -48).contains(point) { return nil }
        }
        consider(direct)

        // Some PDF readers expose separate selected ranges per line or page.
        let values = attribute(node, kAXSelectedTextRangesAttribute) as? [AnyObject] ?? []
        var ranges = values.compactMap { item -> AXValue? in
            guard CFGetTypeID(item) == AXValueGetTypeID() else { return nil }
            return (item as! AXValue)
        }
        if ranges.isEmpty, let single, CFGetTypeID(single) == AXValueGetTypeID() {
            ranges = [single as! AXValue]
        }
        var pieces: [String] = []
        for value in ranges {
            var range = CFRange()
            guard AXValueGetValue(value, .cfRange, &range), range.location >= 0, range.length > 0 else { continue }
            if let text = parameterized(node, kAXStringForRangeParameterizedAttribute, value) as? String {
                pieces.append(text)
            } else if let rich = parameterized(node, kAXAttributedStringForRangeParameterizedAttribute, value) as? NSAttributedString {
                pieces.append(rich.string)
            }
        }
        consider(pieces.joined(separator: "\n"))

        // WebKit exposes a document-wide marker range even when AXSelectedText
        // on the focused static-text element contains only one paragraph.
        if let markers = attribute(node, "AXSelectedTextMarkerRange") {
            consider(parameterized(node, "AXStringForTextMarkerRange", markers) as? String)
        }
        return best.isEmpty ? nil : best
    }

    private static func readWordAndSentenceWithAncestors(element: AXUIElement, at point: CGPoint) -> (String?, String?)? {
        if let direct = readWordAndSentence(element: element, at: point) {
            return direct
        }
        // In Safari / Chrome / WebKit, AXLink or inline wrappers often delegate range lookup to a child AXStaticText or parent
        var childrenRef: CFArray?
        if AXUIElementCopyAttributeValues(element, kAXChildrenAttribute as CFString, 0, 6, &childrenRef) == .success,
           let children = childrenRef as? [AXUIElement] {
            for child in children {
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
