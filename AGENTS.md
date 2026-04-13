# Lector — Agent Reference

## What is Lector?

A macOS menu bar app (pure Swift, no Xcode project) that reads any on-screen text aloud with real-time word-by-word visual highlighting. Think Mozilla PDF.js text layer — but system-wide.

## Architecture Overview

```
Sources/Lector/
├── LectorApp.swift          # @main entry, AppDelegate, menu bar setup
├── DesignSystem.swift        # Color tokens, typography, button styles (dark theme)
├── PermissionManager.swift   # Accessibility + Screen Recording permission flow
├── MenuBarPanel.swift        # NSStatusItem + dropdown NSPanel (non-activating)
├── PanelView.swift           # SwiftUI panel: permissions, controls, settings
├── OverlayWindow.swift       # Full-screen transparent NSPanel per monitor
├── OverlayView.swift         # SwiftUI Canvas rendering word highlight/underline
├── TextExtractor.swift       # AX API text+bounds extraction, Vision OCR fallback
├── SpeechEngine.swift        # AVSpeechSynthesizer with word-range callbacks
├── ReadingSession.swift      # Orchestrator: extraction → TTS → overlay sync
├── GlobalHotkeyMonitor.swift # Cmd+Shift+R via CGEvent tap
├── Info.plist                # Bundle metadata (LSUIElement, usage descriptions)
```

## Tech Stack

- **Language**: Swift 5.9+, built with Swift Package Manager (`swift build`)
- **Platforms**: macOS 14+ (Sonoma)
- **UI**: SwiftUI + AppKit bridging (NSPanel for overlays and menu bar dropdown)
- **Frameworks**: ApplicationServices (AXUIElement), ScreenCaptureKit, Vision, AVFoundation
- **No external dependencies** — system frameworks only

## Build System

SPM produces a bare executable. A `Makefile` assembles the `.app` bundle:

```bash
make build   # swift build + assemble .app bundle
make run     # build + open the .app
make clean   # clean build artifacts
```

For dev iteration, `swift build && .build/debug/Lector` works fine as bare executable.

## Core Data Flow

```
User presses Cmd+Shift+R (or clicks "Read Screen")
  → ReadingSession.startReading()
    → TextExtractor.extract()
      → Try AXUIElement API: focused element → text + kAXBoundsForRangeParameterizedAttribute
      → Fallback: ScreenCaptureKit capture → VNRecognizeTextRequest → word bounding boxes
    → SpeechEngine.speak(fullText)
      → willSpeakRangeOfSpeechString callback per word
        → Map NSRange → WordInfo.screenBounds
          → Update OverlayView highlight position
```

## Key Patterns

### Overlay Windows (from Clicky)
- One `NSPanel` per `NSScreen`, borderless, transparent, `.screenSaver` level
- `ignoresMouseEvents = true` (full click-through)
- `collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]`
- Hosted SwiftUI view draws highlight via `Canvas`

### Permission Flow (from Clicky)
- One-shot system prompt per permission per app launch
- Second tap opens System Settings directly
- Polling timer checks permission state while panel is open
- Two permissions needed: Accessibility (AX + hotkey), Screen Recording (OCR fallback)

### Text Extraction — Two Strategies
1. **AX API** (primary): `AXUIElementCopyParameterizedAttributeValue` with `kAXBoundsForRangeParameterizedAttribute` gives per-word screen rects
2. **Vision OCR** (fallback): `SCScreenshotManager` capture → `VNRecognizeTextRequest` → `candidate.boundingBox(for: range)` → normalized coords → screen coords

### Coordinate Systems
- **AppKit** (NSScreen, NSEvent): bottom-left origin
- **CoreGraphics** (ScreenCaptureKit, CGEvent): top-left origin
- **Vision**: normalized 0-1, bottom-left origin
- **SwiftUI Canvas**: top-left origin, local to view
- Always convert explicitly — never assume

### Threading
- All UI: `@MainActor`
- AVSpeechSynthesizer delegates: arrive on arbitrary thread → `Task { @MainActor in ... }`
- TextExtractor: `async` methods, AX calls are sync but fast, Vision wrapped in continuation
- CGEvent tap: runs on `CFRunLoopGetMain()`

## Design System

Dark theme adapted from Clicky. Key tokens:
- Backgrounds: `#101211` → `#171918` → `#202221` (layered depth)
- Text: primary `#ECEEED` / secondary `#ADB5B2` / tertiary `#6B736F`
- Highlight color: warm amber/gold for the reading indicator
- Accent: Tailwind blue scale for interactive elements
- Animations: 0.15s fast / 0.25s normal / 0.4s slow

## Inspiration

- **Clicky** (github.com/farzaa/clicky): Menu bar panel UX, overlay window pattern, permission flow, design system structure
- **Mozilla PDF.js**: Text layer concept — canvas overlay matching word positions, not modifying the source
- **macOS Accessibility**: AXUIElement C API for text extraction from any app

## Conventions

- No Xcode project — SPM only
- No external dependencies
- `@MainActor` on all UI-touching classes
- `nonisolated` on delegate callbacks, dispatch back to main
- Screen coordinates always in AppKit convention (bottom-left origin) unless converting for a specific API
- Every file is self-contained — minimal cross-file coupling
