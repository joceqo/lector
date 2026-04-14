import ApplicationServices
import ScreenCaptureKit
import Vision
import AppKit

// MARK: - Data Types

struct WordInfo: Sendable {
    let text: String
    let range: NSRange         // position within the full extracted text
    let screenBounds: CGRect   // bounding box in screen coords (AppKit: bottom-left origin)
}

struct ExtractionResult: Sendable {
    let fullText: String
    let words: [WordInfo]
    let source: ExtractionSource
}

enum ExtractionSource: Sendable {
    case accessibility
    case ocr
}

// MARK: - TextExtractor

final class TextExtractor {

    // MARK: - Public API

    func extract() async throws -> ExtractionResult {
        // Try AX first
        if let result = try? extractViaAccessibility(), !result.words.isEmpty {
            // If all words have zero bounds, AX didn't give us real positions
            // (common with Chrome, Electron apps) — fall back to OCR
            let hasRealBounds = result.words.contains { $0.screenBounds != .zero }
            if hasRealBounds {
                return result
            }
        }
        // Fallback to OCR
        return try await extractViaOCR()
    }

    // MARK: - Strategy A: Accessibility API

    private func extractViaAccessibility() throws -> ExtractionResult {
        let systemWide = AXUIElementCreateSystemWide()

        // Get the focused UI element
        guard let focusedRaw = axValue(systemWide, kAXFocusedUIElementAttribute) else {
            throw ExtractionError.noFocusedElement
        }
        let focused = focusedRaw as! AXUIElement

        // Find the best text-bearing element
        guard let textElement = findTextElement(from: focused) else {
            throw ExtractionError.noTextFound
        }

        // Extract full text
        guard let fullText = extractText(from: textElement), !fullText.isEmpty else {
            throw ExtractionError.noTextFound
        }

        // Build word list with screen bounds
        let words = extractWordBounds(from: textElement, fullText: fullText)

        return ExtractionResult(fullText: fullText, words: words, source: .accessibility)
    }

    /// Walk up/down AX tree to find a text-bearing element.
    private func findTextElement(from element: AXUIElement) -> AXUIElement? {
        let textRoles: Set<String> = [
            kAXTextAreaRole, kAXTextFieldRole, kAXStaticTextRole,
            "AXWebArea", kAXGroupRole
        ]

        // Check if the focused element itself has text
        if let role = axValue(element, kAXRoleAttribute) as? String,
           textRoles.contains(role),
           extractText(from: element) != nil {
            return element
        }

        // Try children for text
        if let child = findTextInChildren(of: element) {
            return child
        }

        // Walk up to parent and try siblings
        if let parentRef = axValue(element, kAXParentAttribute) {
            let parent = parentRef as! AXUIElement
            if let child = findTextInChildren(of: parent) {
                return child
            }
        }

        return nil
    }

    /// Recursively search children for a text-bearing element (max depth 3).
    private func findTextInChildren(of element: AXUIElement, depth: Int = 0) -> AXUIElement? {
        guard depth < 3 else { return nil }
        guard let children = axValue(element, kAXChildrenAttribute) as? [AXUIElement] else {
            return nil
        }

        let textRoles: Set<String> = [
            kAXTextAreaRole, kAXTextFieldRole, kAXStaticTextRole
        ]

        for child in children {
            if let role = axValue(child, kAXRoleAttribute) as? String,
               textRoles.contains(role),
               extractText(from: child) != nil {
                return child
            }
        }

        // Recurse into children
        for child in children {
            if let found = findTextInChildren(of: child, depth: depth + 1) {
                return found
            }
        }

        return nil
    }

    /// Get text from an AX element — tries kAXValueAttribute, then kAXTitleAttribute, then concatenating children.
    private func extractText(from element: AXUIElement) -> String? {
        if let value = axValue(element, kAXValueAttribute) as? String, !value.isEmpty {
            return value
        }
        if let title = axValue(element, kAXTitleAttribute) as? String, !title.isEmpty {
            return title
        }
        // Try concatenating children's text
        return concatenateChildrenText(of: element)
    }

    private func concatenateChildrenText(of element: AXUIElement) -> String? {
        guard let children = axValue(element, kAXChildrenAttribute) as? [AXUIElement] else {
            return nil
        }
        var parts: [String] = []
        for child in children {
            if let text = axValue(child, kAXValueAttribute) as? String, !text.isEmpty {
                parts.append(text)
            } else if let text = axValue(child, kAXTitleAttribute) as? String, !text.isEmpty {
                parts.append(text)
            }
        }
        let combined = parts.joined(separator: " ")
        return combined.isEmpty ? nil : combined
    }

    /// Extract per-word bounding boxes via kAXBoundsForRangeParameterizedAttribute.
    private func extractWordBounds(from element: AXUIElement, fullText: String) -> [WordInfo] {
        let nsText = fullText as NSString
        let screenHeight = NSScreen.screens.first?.frame.height ?? 0

        // Try parameterized bounds first
        if let words = extractWordBoundsParameterized(
            from: element, fullText: fullText, nsText: nsText,
            screenHeight: screenHeight
        ) {
            return words
        }

        // Fallback: use per-child block bounds
        return extractWordBoundsFromChildren(element: element, fullText: fullText)
    }

    /// Use kAXBoundsForRangeParameterizedAttribute for per-word rects.
    private func extractWordBoundsParameterized(
        from element: AXUIElement,
        fullText: String,
        nsText: NSString,
        screenHeight: CGFloat
    ) -> [WordInfo]? {
        var result: [WordInfo] = []
        var success = false

        fullText.enumerateSubstrings(in: fullText.startIndex..., options: .byWords) {
            [self] word, substringRange, _, _ in
            guard let word = word else { return }

            let nsRange = NSRange(substringRange, in: fullText)
            var cfRange = CFRange(location: nsRange.location, length: nsRange.length)

            guard let rangeValue = AXValueCreate(.cfRange, &cfRange) else { return }

            if let boundsRef = self.axParameterizedValue(
                element,
                kAXBoundsForRangeParameterizedAttribute,
                rangeValue
            ) {
                var rect = CGRect.zero
                if AXValueGetValue(boundsRef as! AXValue, .cgRect, &rect) {
                    // AX returns CG coords (top-left origin) → convert to AppKit (bottom-left)
                    rect.origin.y = screenHeight - rect.origin.y - rect.height

                    result.append(WordInfo(
                        text: word,
                        range: nsRange,
                        screenBounds: rect
                    ))
                    success = true
                }
            }
        }

        return success ? result : nil
    }

    /// Fallback: enumerate AXStaticText children and use their position/size as block bounds.
    private func extractWordBoundsFromChildren(element: AXUIElement, fullText: String) -> [WordInfo] {
        guard let children = axValue(element, kAXChildrenAttribute) as? [AXUIElement] else {
            // No children — return words with zero rects
            return makeWordsWithoutBounds(fullText: fullText)
        }

        let screenHeight = NSScreen.screens.first?.frame.height ?? 0
        var words: [WordInfo] = []
        var textOffset = 0

        for child in children {
            guard let role = axValue(child, kAXRoleAttribute) as? String,
                  role == kAXStaticTextRole,
                  let childText = axValue(child, kAXValueAttribute) as? String ?? axValue(child, kAXTitleAttribute) as? String,
                  !childText.isEmpty else {
                continue
            }

            // Get child's overall bounds
            var childBounds = CGRect.zero
            if let posRef = axValue(child, kAXPositionAttribute),
               let sizeRef = axValue(child, kAXSizeAttribute) {
                var point = CGPoint.zero
                var size = CGSize.zero
                AXValueGetValue(posRef as! AXValue, .cgPoint, &point)
                AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
                childBounds = CGRect(origin: point, size: size)
                // Convert CG coords → AppKit
                childBounds.origin.y = screenHeight - childBounds.origin.y - childBounds.height
            }

            childText.enumerateSubstrings(in: childText.startIndex..., options: .byWords) {
                word, substringRange, _, _ in
                guard let word = word else { return }
                let localNSRange = NSRange(substringRange, in: childText)
                let globalRange = NSRange(location: textOffset + localNSRange.location, length: localNSRange.length)
                words.append(WordInfo(
                    text: word,
                    range: globalRange,
                    screenBounds: childBounds
                ))
            }

            textOffset += childText.count + 1 // +1 for the space between children
        }

        return words
    }

    /// Last resort: words with zero-rect bounds.
    private func makeWordsWithoutBounds(fullText: String) -> [WordInfo] {
        var words: [WordInfo] = []
        fullText.enumerateSubstrings(in: fullText.startIndex..., options: .byWords) {
            word, substringRange, _, _ in
            guard let word = word else { return }
            let nsRange = NSRange(substringRange, in: fullText)
            words.append(WordInfo(text: word, range: nsRange, screenBounds: .zero))
        }
        return words
    }

    // MARK: - Strategy B: Vision OCR

    private func extractViaOCR() async throws -> ExtractionResult {
        // Get frontmost window bounds
        let windowInfo = try getWindowInfo()

        // Capture the window
        let image = try await captureWindow(windowInfo: windowInfo)

        // Run Vision OCR
        let (fullText, words) = try ocrImage(image, windowBounds: windowInfo.bounds)

        return ExtractionResult(fullText: fullText, words: words, source: .ocr)
    }

    private struct WindowCapture {
        let bounds: CGRect      // Screen coords, AppKit convention (bottom-left)
        let windowID: CGWindowID
    }

    /// Get the frontmost application's main window info.
    private func getWindowInfo() throws -> WindowCapture {
        // Use CGWindowListCopyWindowInfo to find the frontmost window
        guard let frontApp = NSWorkspace.shared.frontmostApplication else {
            throw ExtractionError.noFrontmostApp
        }

        let pid = frontApp.processIdentifier
        let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []

        for windowDict in windowList {
            guard let ownerPID = windowDict[kCGWindowOwnerPID] as? Int32,
                  ownerPID == pid,
                  let boundsDict = windowDict[kCGWindowBounds] as? [String: CGFloat],
                  let windowID = windowDict[kCGWindowNumber] as? CGWindowID else {
                continue
            }

            let x = boundsDict["X"] ?? 0
            let y = boundsDict["Y"] ?? 0
            let w = boundsDict["Width"] ?? 0
            let h = boundsDict["Height"] ?? 0

            // CGWindowList returns CG coords (top-left origin) → convert to AppKit
            let screenHeight = NSScreen.screens.first?.frame.height ?? 0
            let appKitY = screenHeight - y - h

            return WindowCapture(
                bounds: CGRect(x: x, y: appKitY, width: w, height: h),
                windowID: windowID
            )
        }

        throw ExtractionError.noWindowFound
    }

    /// Capture the target window via ScreenCaptureKit.
    private func captureWindow(windowInfo: WindowCapture) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)

        guard let targetWindow = content.windows.first(where: { $0.windowID == windowInfo.windowID }) else {
            throw ExtractionError.windowNotCapturable
        }

        let filter = SCContentFilter(desktopIndependentWindow: targetWindow)
        let config = SCStreamConfiguration()
        config.width = Int(windowInfo.bounds.width) * 2  // Retina
        config.height = Int(windowInfo.bounds.height) * 2

        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return image
    }

    /// Run Vision OCR on the captured image and extract word-level bounding boxes.
    private func ocrImage(_ image: CGImage, windowBounds: CGRect) throws -> (String, [WordInfo]) {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: image)
        try handler.perform([request])

        var fullText = ""
        var words: [WordInfo] = []

        guard let observations = request.results else {
            return ("", [])
        }

        for observation in observations {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let lineString = candidate.string

            if !fullText.isEmpty {
                fullText += "\n"
            }
            let lineStart = fullText.count
            fullText += lineString

            // Extract per-word bounding boxes
            lineString.enumerateSubstrings(in: lineString.startIndex..., options: .byWords) {
                word, substringRange, _, _ in
                guard let word = word else { return }

                let localNSRange = NSRange(substringRange, in: lineString)
                let globalRange = NSRange(location: lineStart + localNSRange.location, length: localNSRange.length)

                // Try to get a precise bounding box for this word
                if let box = try? candidate.boundingBox(for: substringRange) {
                    // Vision normalized coords: (0-1), bottom-left origin
                    let bottomLeft = box.bottomLeft
                    let topRight = box.topRight

                    // Convert to screen coords (AppKit: bottom-left origin matches Vision)
                    let screenX = windowBounds.origin.x + bottomLeft.x * windowBounds.width
                    let screenY = windowBounds.origin.y + bottomLeft.y * windowBounds.height
                    let screenW = (topRight.x - bottomLeft.x) * windowBounds.width
                    let screenH = (topRight.y - bottomLeft.y) * windowBounds.height

                    words.append(WordInfo(
                        text: word,
                        range: globalRange,
                        screenBounds: CGRect(x: screenX, y: screenY, width: screenW, height: screenH)
                    ))
                } else {
                    words.append(WordInfo(text: word, range: globalRange, screenBounds: .zero))
                }
            }
        }

        return (fullText, words)
    }

    // MARK: - AX Helpers

    private func axValue(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        return err == .success ? value : nil
    }

    private func axParameterizedValue(_ element: AXUIElement, _ attribute: String, _ param: CFTypeRef) -> CFTypeRef? {
        var value: CFTypeRef?
        let err = AXUIElementCopyParameterizedAttributeValue(element, attribute as CFString, param, &value)
        return err == .success ? value : nil
    }

    // MARK: - Errors

    enum ExtractionError: Error {
        case noFocusedElement
        case noTextFound
        case noFrontmostApp
        case noWindowFound
        case windowNotCapturable
    }
}
