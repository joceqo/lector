# Zone D — Orchestration

## Context

You're working on **Lector**, a macOS menu bar app at `~/Desktop/coding/lector`. Pure Swift, SPM (`swift build`), macOS 14+. No Xcode project. No external dependencies.

Read `AGENTS.md` in the project root first — it has the full architecture.

**Zones A, B, and C are already built.** Your job is to wire them together.

## Existing files you'll use (don't modify these)

### From Zone A (`Sources/Lector/`)
- `DesignSystem.swift` — `DS.Colors`, `DS.CornerRadius`, etc.
- `PermissionManager.swift` — `PermissionManager` with `.allPermissionsGranted`, `.checkPermissions()`
- `MenuBarPanel.swift` — `MenuBarPanelManager` with `.showPanel()`, `.showPanelOnLaunch()`
- `PanelView.swift` — `PanelView` observing `ReadingSession` + `PermissionManager`
- Enums: `ReadingState` (.idle, .extracting, .reading, .paused, .error(String)), `HighlightStyle` (.underline, .background)

### From Zone B (`Sources/Lector/`)
- `TextExtractor.swift` — `TextExtractor` with `extract() async throws -> ExtractionResult`. Returns `ExtractionResult(fullText:, words: [WordInfo])`. Each `WordInfo` has `.text`, `.range: NSRange`, `.screenBounds: CGRect`.
- `SpeechEngine.swift` — `SpeechEngine` with `.speak(text:rate:voice:)`, `.pause()`, `.resume()`, `.stop()`. Callbacks: `.onWordSpoken: ((NSRange) -> Void)?`, `.onFinished: (() -> Void)?`. Published: `.isSpeaking`, `.isPaused`, `.currentWordRange`.
- `GlobalHotkeyMonitor.swift` — `GlobalHotkeyMonitor` with `.start()`, `.stop()`, `.onHotkeyPressed: (() -> Void)?`

### From Zone C (`Sources/Lector/`)
- `OverlayWindow.swift` — `OverlayWindowManager` with `.createOverlays(readingSession:)`, `.destroyOverlays()`. Protocol `ReadingSessionOverlayBinding` requires `currentWordRect: CGRect?` and `highlightStyle: HighlightStyle`.
- `OverlayView.swift` — `OverlayView<Session>` renders the highlight, observes the session.

## Your job

Create/replace these 2 files:

### 1. `ReadingSession.swift` — **replace the stub from Zone A**

`@MainActor class ReadingSession: ObservableObject, ReadingSessionOverlayBinding`

**Published properties**:
- `state: ReadingState = .idle`
- `currentWordRect: CGRect? = nil`
- `currentWordText: String? = nil`
- `fullText: String? = nil`
- `highlightStyle: HighlightStyle = .underline` (persisted in UserDefaults)
- `speechRate: Float = 0.5` (persisted in UserDefaults)
- `selectedVoiceIdentifier: String? = nil` (persisted in UserDefaults)

**Owned objects**:
- `private let textExtractor = TextExtractor()`
- `private let speechEngine = SpeechEngine()`
- `let overlayManager = OverlayWindowManager()`
- `private var extractedWords: [WordInfo] = []`

**Core method — `startReading()`**:
```
1. Guard state == .idle, else return
2. state = .extracting
3. overlayManager.createOverlays(readingSession: self)
4. do {
       let result = try await textExtractor.extract()
       extractedWords = result.words
       fullText = result.fullText
   } catch {
       state = .error(error.localizedDescription)
       overlayManager.destroyOverlays()
       return
   }
5. Guard !extractedWords.isEmpty, else { state = .error("No text found"); destroyOverlays; return }
6. speechEngine.onWordSpoken = { [weak self] range in
       self?.handleWordSpoken(range: range)
   }
7. speechEngine.onFinished = { [weak self] in
       self?.handleFinished()
   }
8. state = .reading
9. speechEngine.speak(text: fullText!, rate: speechRate, voice: selectedVoice)
```

**`handleWordSpoken(range:)`**:
```swift
private func handleWordSpoken(range: NSRange) {
    // Find the WordInfo matching this spoken range
    if let word = extractedWords.first(where: { $0.range == range }) {
        currentWordRect = word.screenBounds
        currentWordText = word.text
    } else {
        // Fallback: find overlapping range
        currentWordRect = extractedWords.first(where: {
            NSIntersectionRange($0.range, range).length > 0
        })?.screenBounds
    }
}
```

**`handleFinished()`**:
```swift
private func handleFinished() {
    currentWordRect = nil
    currentWordText = nil
    fullText = nil
    extractedWords = []
    state = .idle
    overlayManager.destroyOverlays()
}
```

**Other methods**:
- `pause()` — `speechEngine.pause()`, `state = .paused`
- `resume()` — `speechEngine.resume()`, `state = .reading`
- `stop()` — `speechEngine.stop()`, reset all state, `destroyOverlays()`
- `togglePlayPause()` — if reading → pause, if paused → resume, if idle → startReading

**Computed**:
```swift
private var selectedVoice: AVSpeechSynthesisVoice? {
    if let id = selectedVoiceIdentifier {
        return AVSpeechSynthesisVoice(identifier: id)
    }
    return AVSpeechSynthesisVoice(language: Locale.current.language.languageCode?.identifier ?? "en-US")
}
```

**UserDefaults persistence** for `speechRate`, `highlightStyle`, `selectedVoiceIdentifier`:
```swift
init() {
    speechRate = UserDefaults.standard.float(forKey: "speechRate")
    if speechRate == 0 { speechRate = 0.5 }
    if let raw = UserDefaults.standard.string(forKey: "highlightStyle") {
        highlightStyle = HighlightStyle(rawValue: raw) ?? .underline
    }
    selectedVoiceIdentifier = UserDefaults.standard.string(forKey: "selectedVoiceIdentifier")
}
```

Use `didSet` on published properties to write back to UserDefaults.

### 2. `LectorApp.swift` — **replace the existing stub**

```swift
import SwiftUI

@main
struct LectorApp: App {
    @NSApplicationDelegateAdaptor(LectorAppDelegate.self) var delegate

    var body: some Scene {
        Settings { EmptyView() }
    }
}

@MainActor
class LectorAppDelegate: NSObject, NSApplicationDelegate {
    private var menuBarPanel: MenuBarPanelManager!
    private let readingSession = ReadingSession()
    private let permissionManager = PermissionManager()
    private let hotkeyMonitor = GlobalHotkeyMonitor()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory) // Hide dock icon

        menuBarPanel = MenuBarPanelManager(
            readingSession: readingSession,
            permissionManager: permissionManager
        )

        // Show panel on launch if permissions missing
        if !permissionManager.allPermissionsGranted {
            menuBarPanel.showPanelOnLaunch()
        }

        // Global hotkey: Cmd+Shift+R
        hotkeyMonitor.onHotkeyPressed = { [weak self] in
            Task { @MainActor in
                self?.readingSession.togglePlayPause()
            }
        }
        hotkeyMonitor.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        readingSession.stop()
        hotkeyMonitor.stop()
    }
}
```

**Important**: `MenuBarPanelManager` init signature may vary depending on how Zone A implemented it. Read `MenuBarPanel.swift` first and adapt the init call. The manager needs both `readingSession` and `permissionManager` so it can pass them to `PanelView`.

## Integration checklist

After creating both files:

1. `swift build` — must compile clean
2. Check that `ReadingSession` conforms to `ReadingSessionOverlayBinding` (from Zone C)
3. Check that `PanelView` can observe `ReadingSession` (it should already bind to `.state`, `.speechRate`, `.highlightStyle`)
4. Check that `MenuBarPanelManager` accepts the right init params — adapt if needed
5. If Zone A left a stub `ReadingSession.swift`, **delete it** before writing the real one
6. If `ReadingState` or `HighlightStyle` enums are defined in multiple files, consolidate into one file (e.g., keep them in `ReadingSession.swift` or create a small `Types.swift`)

## Rules

- Read ALL existing source files before writing anything. Understand what each zone built.
- Adapt to whatever Zone A/B/C actually implemented — the specs above are the intent, but the real code is truth.
- Fix any type mismatches, missing protocol conformances, or naming differences.
- Run `swift build`. Fix all errors.
- Don't modify Zone B files (TextExtractor, SpeechEngine, GlobalHotkeyMonitor) or Zone C files (OverlayWindow, OverlayView) unless there's a genuine bug.
- You MAY modify Zone A files (PanelView, MenuBarPanel, PermissionManager, DesignSystem) if needed to wire things together, but keep changes minimal.
- Commit when done with message: `feat: Zone D — orchestration (reading session, app wiring)`
