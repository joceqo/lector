# Lector

@AGENTS.md

## Task Splitting Guide

This project is designed for parallel agent work. Each file is self-contained with minimal coupling.

### Work Zones

**Zone A — UI Shell** (can be done independently)
- `DesignSystem.swift` — tokens, button styles, color extensions
- `MenuBarPanel.swift` — NSStatusItem + NSPanel setup
- `PanelView.swift` — SwiftUI panel layout (permissions, controls, settings)
- `PermissionManager.swift` — permission checks + request flow

**Zone B — Core Engine** (can be done independently)
- `TextExtractor.swift` — AX API + Vision OCR text extraction
- `SpeechEngine.swift` — AVSpeechSynthesizer wrapper with word callbacks
- `GlobalHotkeyMonitor.swift` — CGEvent tap for Cmd+Shift+R

**Zone C — Overlay System** (can be done independently)
- `OverlayWindow.swift` — transparent NSPanel per monitor
- `OverlayView.swift` — SwiftUI Canvas word highlight rendering

**Zone D — Orchestration** (depends on B + C)
- `ReadingSession.swift` — wires extraction → TTS → overlay updates
- `LectorApp.swift` — app entry, AppDelegate, wires everything together

### How to Split Between Claude Code and Cursor

| Agent | Best for | Zone |
|-------|----------|------|
| **Claude Code** | Architecture decisions, AX API integration, complex async coordination, build system | Zone B, Zone D |
| **Cursor** | UI layout, SwiftUI views, design polish, button styles, panel content | Zone A, Zone C |

**Rule**: Each agent works on complete files. Don't split a single file between agents. Commit before switching agents.

### Dependencies Between Zones

```
Zone A (UI Shell) ←── depends on ──→ nothing (standalone)
Zone B (Engine)   ←── depends on ──→ nothing (standalone)  
Zone C (Overlay)  ←── depends on ──→ nothing (standalone)
Zone D (Orchestration) ── depends on ──→ Zone B + Zone C
```

Zone A, B, C can all be built in parallel. Zone D wires them together last.

### Shared Contracts (interfaces between zones)

```swift
// Zone B exposes:
struct WordInfo { let text: String; let range: NSRange; let screenBounds: CGRect }
struct ExtractionResult { let fullText: String; let words: [WordInfo] }

// Zone B SpeechEngine exposes:
// .onWordSpoken: ((NSRange) -> Void)?
// .onFinished: (() -> Void)?

// Zone C OverlayWindowManager exposes:
// .createOverlays()
// .updateHighlight(rect: CGRect?, onScreen: NSScreen?)
// .destroyOverlays()
```

As long as these contracts are respected, zones can be built independently.
