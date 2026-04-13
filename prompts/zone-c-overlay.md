# Zone C — Overlay System

## Context

You're working on **Lector**, a macOS menu bar app at `~/Desktop/coding/lector`. Pure Swift, SPM (`swift build`), macOS 14+. No Xcode project. No external dependencies.

Read `AGENTS.md` in the project root first — it has the full architecture.

## Your job

Create these 2 files in `Sources/Lector/`:

### 1. `OverlayWindow.swift`

Creates one full-screen transparent NSPanel per connected monitor. Always on top, click-through, invisible until a highlight is drawn.

**Panel subclass**:

```swift
class OverlayPanel: NSPanel {
    init(screen: NSScreen) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        level = .screenSaver
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        hasShadow = false
        hidesOnDeactivate = false
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
```

**Manager**: `@MainActor class OverlayWindowManager: ObservableObject`

Properties:
- `private var overlays: [OverlayPanel] = []`

Methods:
- `createOverlays(readingSession: ReadingSessionOverlayBinding)` — for each `NSScreen.screens`, create `OverlayPanel`, host an `OverlayView` via `NSHostingView`, call `orderFrontRegardless()`. The `NSHostingView` must have a transparent background.
- `destroyOverlays()` — close all panels, clear array.
- `recreateOverlays(readingSession:)` — destroy + create. Called on screen parameter changes.

Listen for `NSApplication.didChangeScreenParametersNotification` to rebuild when monitors change.

**Protocol for decoupling from Zone D**:

```swift
// This protocol allows OverlayView to observe reading state
// without depending on the full ReadingSession (Zone D)
protocol ReadingSessionOverlayBinding: ObservableObject {
    var currentWordRect: CGRect? { get }
    var highlightStyle: HighlightStyle { get }
}
```

Define `HighlightStyle` if not already present:
```swift
enum HighlightStyle: String, CaseIterable, Sendable {
    case underline
    case background
}
```

### 2. `OverlayView.swift`

SwiftUI view that renders the word highlight. Hosted inside each `OverlayPanel`.

**View**: `struct OverlayView<Session: ReadingSessionOverlayBinding>: View`

Takes:
- `@ObservedObject var session: Session`
- `let screenFrame: CGRect` — the NSScreen frame this overlay covers

Uses SwiftUI `Canvas` for efficient drawing:

```swift
var body: some View {
    Canvas { context, size in
        guard let wordRect = session.currentWordRect else { return }
        let localRect = screenToLocal(wordRect, screenFrame: screenFrame, canvasSize: size)
        
        switch session.highlightStyle {
        case .underline:
            // 3pt thick rounded underline, 2px below the word
            let underlineRect = CGRect(
                x: localRect.minX - 2,
                y: localRect.maxY + 2,
                width: localRect.width + 4,
                height: 3
            )
            let path = Path(roundedRect: underlineRect, cornerRadius: 1.5)
            context.fill(path, with: .color(highlightColor))
            
            // Soft glow behind underline
            context.fill(path, with: .color(highlightColor.opacity(0.3)))
            // (glow via a second slightly larger rect)
            let glowRect = underlineRect.insetBy(dx: -3, dy: -3)
            let glowPath = Path(roundedRect: glowRect, cornerRadius: 3)
            context.fill(glowPath, with: .color(highlightColor.opacity(0.15)))
            
        case .background:
            // Semi-transparent background behind the word
            let paddedRect = localRect.insetBy(dx: -3, dy: -2)
            let bgPath = Path(roundedRect: paddedRect, cornerRadius: 4)
            context.fill(bgPath, with: .color(highlightColor.opacity(0.25)))
            
            // Subtle border
            context.stroke(bgPath, with: .color(highlightColor.opacity(0.5)), lineWidth: 1)
        }
    }
    .animation(.spring(response: 0.15, dampingFraction: 0.85), value: session.currentWordRect?.origin.x)
    .animation(.spring(response: 0.15, dampingFraction: 0.85), value: session.currentWordRect?.origin.y)
    .allowsHitTesting(false)
}
```

**Coordinate conversion** — Screen coords are AppKit (bottom-left origin). Canvas is top-left origin, local to the overlay panel's screen:

```swift
private func screenToLocal(_ rect: CGRect, screenFrame: CGRect, canvasSize: CGSize) -> CGRect {
    let x = rect.origin.x - screenFrame.origin.x
    let y = canvasSize.height - (rect.origin.y - screenFrame.origin.y) - rect.height
    return CGRect(x: x, y: y, width: rect.width, height: rect.height)
}
```

**Highlight color**: Use `Color(red: 0.96, green: 0.62, blue: 0.04)` (warm amber #F59E0B) or import from DesignSystem if available. Define a local fallback:

```swift
private let highlightColor = Color(red: 0.96, green: 0.62, blue: 0.04) // amber
```

## Rules

- Run `swift build` after creating all files. Fix any errors.
- Import `SwiftUI` and `AppKit` as needed.
- No external packages.
- Don't modify existing files.
- These 2 files should compile independently. The `ReadingSessionOverlayBinding` protocol decouples from Zone D.
- If `HighlightStyle` is already defined (by Zone A), don't redefine — use a conditional compilation or just check. If not present, define it here.
- Commit when done with message: `feat: Zone C — overlay system (transparent panels, word highlight)`
