# Zone A — UI Shell

## Context

You're working on **Lector**, a macOS menu bar app at `~/Desktop/coding/lector`. Pure Swift, SPM (`swift build`), macOS 14+. No Xcode project. No external dependencies.

Read `AGENTS.md` in the project root first — it has the full architecture.

## Your job

Create these 4 files in `Sources/Lector/`:

### 1. `DesignSystem.swift`

An `enum DS` namespace with nested enums for design tokens. Dark theme inspired by Clicky (github.com/farzaa/clicky).

```swift
enum DS {
    enum Colors {
        // Layered backgrounds (dark to light)
        static let background = Color(hex: "#101211")    // main fill
        static let surface1 = Color(hex: "#171918")      // cards
        static let surface2 = Color(hex: "#202221")      // inputs
        static let surface3 = Color(hex: "#272A29")      // hover
        static let surface4 = Color(hex: "#2E3130")      // pressed

        // Borders
        static let borderSubtle = Color(hex: "#373B39")
        static let borderStrong = Color(hex: "#444947")

        // Text
        static let textPrimary = Color(hex: "#ECEEED")
        static let textSecondary = Color(hex: "#ADB5B2")
        static let textTertiary = Color(hex: "#6B736F")

        // Accent (blue)
        static let accent = Color(hex: "#2563eb")
        static let accentHover = Color(hex: "#1d4ed8")
        static let accentText = Color(hex: "#60a5fa")

        // Semantic
        static let success = Color(hex: "#34D399")
        static let warning = Color(hex: "#FFB224")
        static let destructive = Color(hex: "#E5484D")

        // Reading highlight — warm amber/gold
        static let highlightColor = Color(hex: "#F59E0B")
    }

    enum CornerRadius {
        static let small: CGFloat = 6
        static let medium: CGFloat = 8
        static let large: CGFloat = 10
        static let extraLarge: CGFloat = 12
    }

    enum Animation {
        static let fast: Double = 0.15
        static let normal: Double = 0.25
        static let slow: Double = 0.4
    }
}
```

Include:
- `Color(hex:)` initializer extension
- `DSPrimaryButtonStyle` — blue accent, scales to 0.97 on press, hover glow that breathes (2.5s loop, opacity 0.18→0.32, radius 10→16px)
- `DSSecondaryButtonStyle` — surface2 fill, surface3 on hover
- `DSIconButtonStyle` — circular, 28x28, surface2 fill
- View extension `.pointerCursor()` using NSViewRepresentable for hand cursor

### 2. `PermissionManager.swift`

`@MainActor class PermissionManager: ObservableObject`

Published properties:
- `hasAccessibilityPermission: Bool`
- `hasScreenRecordingPermission: Bool`
- Computed `allPermissionsGranted: Bool`

Methods:
- `checkPermissions()` — polls both. Accessibility via `AXIsProcessTrusted()`. Screen Recording via `CGPreflightScreenCaptureAccess()`.
- `requestAccessibilityPermission()` — first call: `AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt: true])`. Subsequent calls: open `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`.
- `requestScreenRecordingPermission()` — first call: `CGRequestScreenCaptureAccess()`. Subsequent: open System Settings.
- `startPolling()` / `stopPolling()` — 2-second timer to re-check while panel is open.

Track `hasAttemptedAccessibilityPrompt` and `hasAttemptedScreenRecordingPrompt` (per-launch booleans, not persisted).

### 3. `MenuBarPanel.swift`

`@MainActor class MenuBarPanelManager`

- Creates `NSStatusItem` with `speaker.wave.2` SF Symbol (template image, 18px)
- Click toggles a `KeyablePanel: NSPanel` subclass (`canBecomeKey = true`)
- Panel: `.borderless`, `.nonactivatingPanel`, `level = .floating`, `isOpaque = false`, `backgroundColor = .clear`, `hidesOnDeactivate = false`, `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]`
- Panel size: 320px wide, dynamic height via `fittingSize`
- Position: below status item button with 4px gap
- Auto-dismiss: `NSEvent.addGlobalMonitorForEvents` for outside clicks (0.3s delay to avoid closing during system permission dialogs)
- Hosts `PanelView` via `NSHostingView`
- `Notification.Name.lectorDismissPanel` for close button
- `showPanelOnLaunch()` with 0.3s delay if permissions missing

### 4. `PanelView.swift`

`struct PanelView: View` — observes `ReadingSession` and `PermissionManager` as `@ObservedObject`.

Layout:
```
VStack(spacing: 0) {
    panelHeader       // "Lector" title + status dot + close (xmark) button
    Divider()
    if !permissionManager.allPermissionsGranted {
        permissionsSection  // "PERMISSIONS" label + 2 rows
    }
    if permissionManager.allPermissionsGranted {
        controlsSection     // "Read Screen" button + pause/stop + hotkey hint
        settingsSection     // rate slider + voice picker + highlight style
    }
    Divider()
    footerSection       // version + quit button
}
.frame(width: 320)
.background(panelBackground)
```

Permission rows: icon + label + spacer + status. Ungranted = yellow `hand.raised`/`camera` icon + blue "Grant" button. Granted = gray icon + green dot + "Granted" text.

Controls section:
- "Read Screen" primary button (full width)
- HStack: pause/resume toggle, stop button
- Text: "⌘⇧R anywhere to start reading" in tertiary

Settings section:
- "Speed" label + Slider (0.3...1.0, step 0.1, default 0.5)
- "Highlight" segmented picker: underline / background

Status dot in header: gray = idle, amber = reading, blue = paused

The `ReadingSession` object will have these published properties you should bind to:
```swift
// From ReadingSession (Zone D — you don't create this)
@Published var state: ReadingState  // .idle, .extracting, .reading, .paused, .error(String)
@Published var speechRate: Float = 0.5
@Published var highlightStyle: HighlightStyle = .underline  // enum: .underline, .background
```

For now, define the enums `ReadingState` and `HighlightStyle` at the top of PanelView.swift (or a separate small Types.swift) so your code compiles without Zone D:

```swift
enum ReadingState: Equatable {
    case idle, extracting, reading, paused, error(String)
}
enum HighlightStyle: String, CaseIterable {
    case underline, background
}
```

## Shared contracts you consume but don't create

`ReadingSession` will exist later with:
- `.startReading()`, `.pause()`, `.resume()`, `.stop()`
- `.state`, `.speechRate`, `.highlightStyle`

For now, create a **stub** `ReadingSession.swift` so the project compiles:

```swift
@MainActor class ReadingSession: ObservableObject {
    @Published var state: ReadingState = .idle
    @Published var speechRate: Float = 0.5
    @Published var highlightStyle: HighlightStyle = .underline
    func startReading() {}
    func pause() {}
    func resume() {}
    func stop() {}
}
```

This stub will be replaced by Zone D.

## Rules

- Run `swift build` after creating all files. Fix any errors.
- Use `import SwiftUI`, `import AppKit`, `import ApplicationServices` as needed.
- All classes touching UI: `@MainActor`.
- No external packages.
- Don't modify `Package.swift`, `AGENTS.md`, `CLAUDE.md`, `Info.plist`, or `Makefile`.
- Commit when done with message: `feat: Zone A — UI shell (design system, panel, permissions)`
