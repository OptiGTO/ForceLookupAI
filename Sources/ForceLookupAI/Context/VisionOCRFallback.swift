import Cocoa
import Vision
import ScreenCaptureKit

public enum VisionOCRFallback {
    public static func hasScreenRecordingPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    public static func requestScreenRecordingPermission() {
        _ = CGRequestScreenCaptureAccess()
    }

    /// Captures a small rectangle centered on the Cocoa mouse location and runs Apple Vision OCR locally.
    public static func recognizeText(aroundCocoaPoint cocoaPoint: CGPoint) async -> (word: String?, sentence: String?)? {
        guard hasScreenRecordingPermission() else { return nil }

        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(cocoaPoint) }) ?? NSScreen.main,
              let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }

        let displayID = CGDirectDisplayID(screenNumber.uint32Value)
        let captureWidth: CGFloat = 560
        let captureHeight: CGFloat = 180

        // Convert Cocoa point into display-local top-left coordinates
        let localX = cocoaPoint.x - screen.frame.minX
        let localYFromBottom = cocoaPoint.y - screen.frame.minY
        let localYFromTop = screen.frame.height - localYFromBottom

        let rawRect = CGRect(
            x: localX - captureWidth / 2,
            y: localYFromTop - captureHeight / 2,
            width: captureWidth,
            height: captureHeight
        )
        let displayBounds = CGRect(origin: .zero, size: screen.frame.size)
        let sourceRect = rawRect.intersection(displayBounds)
        guard sourceRect.width > 20, sourceRect.height > 20 else { return nil }

        // Normalized cursor position inside sourceRect (Vision uses bottom-left origin 0..1)
        let normCursorX = (localX - sourceRect.minX) / sourceRect.width
        let normCursorYTop = (localYFromTop - sourceRect.minY) / sourceRect.height
        let normCursor = CGPoint(x: normCursorX, y: 1.0 - normCursorYTop)

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let scDisplay = content.displays.first(where: { $0.displayID == displayID }) else {
                return nil
            }

            let filter = SCContentFilter(display: scDisplay, excludingWindows: [])
            let config = SCStreamConfiguration()
            let scale = screen.backingScaleFactor
            config.sourceRect = sourceRect
            config.width = Int(sourceRect.width * scale)
            config.height = Int(sourceRect.height * scale)
            config.showsCursor = false

            let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            return performVisionOCR(on: cgImage, normalizedCursor: normCursor)
        } catch {
            NSLog("[ForceLookupAI] Vision OCR capture error: \(error)")
            return nil
        }
    }

    private static func performVisionOCR(on image: CGImage, normalizedCursor: CGPoint) -> (String?, String?)? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ko-KR", "en-US", "ja-JP"]
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }

        guard let observations = request.results, !observations.isEmpty else { return nil }

        // Pick observation containing cursor, or closest vertical/euclidean center
        let bestObs = observations.min { a, b in
            let distA = distance(from: normalizedCursor, to: a.boundingBox)
            let distB = distance(from: normalizedCursor, to: b.boundingBox)
            return distA < distB
        }

        guard let targetObs = bestObs,
              let candidate = targetObs.topCandidates(1).first else {
            return nil
        }

        let lineText = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lineText.isEmpty else { return nil }

        // Estimate character offset along the line bounding box to extract the clicked word
        let relX = (normalizedCursor.x - targetObs.boundingBox.minX) / max(0.001, targetObs.boundingBox.width)
        let clampedRelX = min(max(0.0, relX), 1.0)
        let approxOffset = Int(Double(lineText.utf16.count) * Double(clampedRelX))
        let (word, sentence) = AXTextReader.tokenizeWordAndSentence(in: lineText, atUTF16Offset: approxOffset)

        return (word, sentence ?? lineText)
    }

    private static func distance(from pt: CGPoint, to rect: CGRect) -> CGFloat {
        if rect.contains(pt) { return 0 }
        let dx = max(rect.minX - pt.x, 0, pt.x - rect.maxX)
        let dy = max(rect.minY - pt.y, 0, pt.y - rect.maxY)
        return hypot(dx, dy)
    }
}
