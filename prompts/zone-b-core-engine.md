# Zone B — Core Engine

## Context

You're working on **Lector**, a macOS menu bar app at `~/Desktop/coding/lector`. Pure Swift, SPM (`swift build`), macOS 14+. No Xcode project. No external dependencies.

Read `AGENTS.md` in the project root first — it has the full architecture.

## Your job

Create these 3 files in `Sources/Lector/`:

### 1. `TextExtractor.swift`

Extracts text and per-word screen bounding boxes from the focused window. Two strategies with fallback.

**Data types** (define at top of file):

```swift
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
```

**Class**: `final class TextExtractor`

**Method**: `func extract() async throws -> ExtractionResult`

Tries Strategy A, falls back to Strategy B.

**Strategy A — Accessibility API** (`extractViaAccessibility`):

1. `AXUIElementCreateSystemWide()` → get `kAXFocusedUIElementAttribute` → focused element
2. Walk up/down AX tree to find text-bearing element (roles: `AXTextArea`, `AXTextField`, `AXStaticText`, `AXWebArea`, `AXGroup`). If focused is a container, recurse children looking for text.
3. Get full text via `kAXValueAttribute`. If that fails, try `kAXTitleAttribute` or concatenate children's values.
4. Get character count via `kAXNumberOfCharactersAttribute`.
5. For each word (use `text.enumerateSubstrings(in:, options: .byWords)`):
   - Create `CFRange` for the word's character range
   - Call `AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString, AXValueCreate(.cfRange, &cfRange)!, &boundsValue)`
   - Extract `CGRect` via `AXValueGetValue(boundsValue as! AXValue, .cgRect, &rect)`
   - **Coordinate conversion**: AX returns CG coords (top-left origin). Convert to AppKit (bottom-left): `rect.origin.y = NSScreen.screens[0].frame.height - rect.origin.y - rect.height`
6. If `kAXBoundsForRangeParameterizedAttribute` fails, try alternative: enumerate `kAXChildrenAttribute` looking for `AXStaticText` children, get each child's `kAXPositionAttribute` + `kAXSizeAttribute` as whole-block bounds.
7. If AX fails entirely (no focused element or no text), throw and let caller fall back to Strategy B.

**Important AX API patterns in Swift**:
```swift
func axValue(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
    var value: CFTypeRef?
    let err = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
    return err == .success ? value : nil
}

func axParameterizedValue(_ element: AXUIElement, _ attribute: String, _ param: CFTypeRef) -> CFTypeRef? {
    var value: CFTypeRef?
    let err = AXUIElementCopyParameterizedAttributeValue(element, attribute as CFString, param, &value)
    return err == .success ? value : nil
}
```

**Strategy B — Vision OCR** (`extractViaOCR`):

1. Get the frontmost app's main window bounds (use AX: `kAXFocusedApplicationAttribute` → `kAXMainWindowAttribute` → `kAXPositionAttribute` + `kAXSizeAttribute`). Or use `NSWorkspace.shared.frontmostApplication` + `CGWindowListCopyWindowInfo`.
2. Capture screen region via ScreenCaptureKit:
   ```swift
   let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
   // Find the window matching the frontmost app
   let filter = SCContentFilter(desktopIndependentWindow: targetWindow)
   let config = SCStreamConfiguration()
   config.width = Int(windowBounds.width) * 2  // Retina
   config.height = Int(windowBounds.height) * 2
   let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
   ```
3. Run Vision OCR:
   ```swift
   let request = VNRecognizeTextRequest()
   request.recognitionLevel = .accurate
   request.usesLanguageCorrection = true
   let handler = VNImageRequestHandler(cgImage: image)
   try handler.perform([request])
   ```
4. Extract word-level boxes from observations:
   ```swift
   for observation in request.results ?? [] {
       guard let candidate = observation.topCandidates(1).first else { continue }
       let fullString = candidate.string
       var searchStart = fullString.startIndex
       fullString.enumerateSubstrings(in: fullString.startIndex..., options: .byWords) { word, substringRange, _, _ in
           guard let word = word else { return }
           if let box = try? candidate.boundingBox(for: substringRange) {
               // box.bottomLeft, box.topRight are in normalized coords (0-1, bottom-left origin)
               // Convert to screen coords using windowBounds
           }
       }
   }
   ```
5. Vision normalized coords → screen coords:
   ```swift
   let screenX = windowBounds.origin.x + box.bottomLeft.x * windowBounds.width
   let screenY = windowBounds.origin.y + box.bottomLeft.y * windowBounds.height  // Already AppKit convention
   let screenW = (box.topRight.x - box.bottomLeft.x) * windowBounds.width
   let screenH = (box.topRight.y - box.bottomLeft.y) * windowBounds.height
   ```

**Top-level `extract()` method**:
```swift
func extract() async throws -> ExtractionResult {
    // Try AX first
    if let result = try? extractViaAccessibility(), !result.words.isEmpty {
        return result
    }
    // Fallback to OCR
    return try await extractViaOCR()
}
```

### 2. `SpeechEngine.swift`

`@MainActor class SpeechEngine: NSObject, ObservableObject, AVSpeechSynthesizerDelegate`

**Published properties**:
- `isSpeaking: Bool = false`
- `isPaused: Bool = false`
- `currentWordRange: NSRange? = nil`

**Stored properties**:
- `private let synthesizer = AVSpeechSynthesizer()`
- `var onWordSpoken: ((NSRange) -> Void)?`
- `var onFinished: (() -> Void)?`

**Init**: `synthesizer.delegate = self`

**Methods**:
- `speak(text: String, rate: Float, voice: AVSpeechSynthesisVoice?)` — creates `AVSpeechUtterance`, sets rate/voice/pitchMultiplier=1.0, calls `synthesizer.speak(utterance)`
- `pause()` — `synthesizer.pauseSpeaking(at: .word)`
- `resume()` — `synthesizer.continueSpeaking()`
- `stop()` — `synthesizer.stopSpeaking(at: .immediate)`, reset state

**Delegate methods** (all `nonisolated`):

```swift
nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                    willSpeakRangeOfSpeechString characterRange: NSRange,
                                    utterance: AVSpeechUtterance) {
    Task { @MainActor in
        self.currentWordRange = characterRange
        self.onWordSpoken?(characterRange)
    }
}
```

Same pattern for `didStart` (set `isSpeaking = true`), `didFinish` (reset all, call `onFinished`), `didPause` (`isPaused = true`), `didContinue` (`isPaused = false`).

Import `AVFoundation`.

### 3. `GlobalHotkeyMonitor.swift`

Captures **Cmd+Shift+R** globally via CGEvent tap. Listen-only (doesn't consume the keystroke).

**Class**: `class GlobalHotkeyMonitor`

**Properties**:
- `var onHotkeyPressed: (() -> Void)?`
- `private var eventTap: CFMachPort?`
- `private var runLoopSource: CFRunLoopSource?`

**Start**:
```swift
func start() {
    let eventMask = (1 << CGEventType.keyDown.rawValue)
    
    eventTap = CGEvent.tapCreate(
        tap: .cgSessionEventTap,
        place: .headInsertEventTap,
        options: .listenOnly,
        eventsOfInterest: CGEventMask(eventMask),
        callback: { proxy, type, event, refcon -> Unmanaged<CGEvent>? in
            guard let refcon = refcon else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<GlobalHotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()
            
            if type == .keyDown {
                let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                let flags = event.flags
                // R = keycode 15, check Cmd+Shift
                if keyCode == 15,
                   flags.contains(.maskCommand),
                   flags.contains(.maskShift) {
                    DispatchQueue.main.async {
                        monitor.onHotkeyPressed?()
                    }
                }
            }
            return Unmanaged.passUnretained(event)
        },
        userInfo: Unmanaged.passUnretained(self).toOpaque()
    )
    
    guard let eventTap = eventTap else { return }
    runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
    CGEvent.tapEnable(tap: eventTap, enable: true)
}
```

**Stop**:
```swift
func stop() {
    if let eventTap = eventTap {
        CGEvent.tapEnable(tap: eventTap, enable: false)
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }
    eventTap = nil
    runLoopSource = nil
}
```

`deinit { stop() }`

**Important**: CGEvent taps require Accessibility permission. This is expected — the app's permission flow handles it.

## Rules

- Run `swift build` after creating all files. Fix any errors.
- Use `import ApplicationServices`, `import ScreenCaptureKit`, `import Vision`, `import AVFoundation` as needed.
- No external packages.
- Don't modify existing files (`Package.swift`, `AGENTS.md`, `CLAUDE.md`, `LectorApp.swift`, etc.).
- These 3 files should compile independently — they don't import each other.
- Commit when done with message: `feat: Zone B — core engine (text extraction, speech, hotkey)`
