# Plan: Dual Neural TTS Engine (Kokoro + Supertonic)

## Goal
Replace AVSpeechSynthesizer with two local neural TTS engines, selectable in settings. Keep AVSpeechSynthesizer as fallback.

## Architecture

```
SpeechEngine.swift (current: AVSpeechSynthesizer only)
  → TTSProvider protocol
    ├── KokoroTTSProvider       (mlx-audio-swift, MLX/Metal)
    ├── SupertonicTTSProvider   ([supertonic](https://github.com/supertone-inc/supertonic) Swift/ONNX)
    └── SystemTTSProvider    (AVSpeechSynthesizer, fallback)
```

## Steps

### 1. Add Dependencies to Package.swift

```swift
dependencies: [
    .package(url: "https://github.com/Blaizzy/mlx-audio-swift.git", branch: "main"),
    // Supertonic: upstream samples live in-repo — https://github.com/supertone-inc/supertonic/tree/main/swift
    // (SPM wrapper TBD; likely vendored ONNX Runtime + models from Hugging Face `Supertone/supertonic-2`)
]
```

**Important**: 
- mlx-audio-swift requires swift-tools-version:6.2 — update Package.swift
- Supertonic Swift path: `github.com/supertone-inc/supertonic` → `swift/` (not a separate “Supertone” SDK)
- Current Swift toolchain is 6.3, so version requirement is met

### 2. Create TTSProvider Protocol

File: `Sources/Lector/TTSProvider.swift`

```swift
import AVFoundation

enum TTSEngine: String, CaseIterable {
    case kokoro = "Kokoro (Neural)"
    case supertonic = "Supertonic (Neural)"
    case system = "System Voice"
}

protocol TTSProvider {
    /// Synthesize text and play audio. Call onWordSpoken for each word timing.
    func speak(
        text: String,
        rate: Float,
        onWordSpoken: @escaping (NSRange) -> Void,
        onFinished: @escaping () -> Void
    ) async throws
    
    func pause()
    func resume()
    func stop()
    
    var isSpeaking: Bool { get }
    var isPaused: Bool { get }
}
```

### 3. Implement KokoroTTSProvider

File: `Sources/Lector/KokoroTTSProvider.swift`

Key points:
- Use `MLXAudioTTS` from mlx-audio-swift
- Load Kokoro-82M model (auto-downloads from HuggingFace on first use)
- Generate audio with `tts.generate(text:)` — returns audio buffer
- Play via `AVAudioPlayer` or `AVAudioEngine`
- **Word timing**: Kokoro returns phoneme durations internally (`predDur` in KokoroModel). 
  Use these to compute approximate word start times. Map back to NSRange for highlighting.
  Alternative: generate full audio, then run forced alignment to get exact word timestamps.
- Cache the model after first load (~160MB download, ~1s cold start)

```swift
import MLXAudioTTS

class KokoroTTSProvider: TTSProvider {
    private var tts: KokoroTTS?
    private var audioPlayer: AVAudioPlayer?
    
    func loadModel() async throws {
        // Auto-downloads from HuggingFace on first call
        tts = try await KokoroTTS.load(voiceId: "af_heart") // default voice
    }
    
    func speak(text: String, rate: Float, onWordSpoken: ..., onFinished: ...) async throws {
        guard let tts else { throw TTSError.modelNotLoaded }
        let audio = try await tts.generate(text: text)
        // Convert to AVAudioPCMBuffer, play with AVAudioEngine
        // Use phoneme durations to schedule word callbacks
    }
}
```

### 4. Implement SupertonicTTSProvider

File: `Sources/Lector/SupertonicTTSProvider.swift`

Key points:
- Supertonic uses ONNX Runtime — follow `supertonic/swift` in the official repo
- 66M model, extremely fast (167x realtime on M4 Pro)
- Check if they provide word-level timing
- If no word timing, estimate from text length / audio duration

### 5. Refactor SpeechEngine.swift

Current `SpeechEngine` wraps `AVSpeechSynthesizer`. Refactor to:
- Keep it as the orchestrator
- Delegate to the active `TTSProvider`
- `AVSpeechSynthesizer` becomes `SystemTTSProvider` (the existing code)
- Add `selectedEngine: TTSEngine` property (persisted via UserDefaults)

```swift
@MainActor
class SpeechEngine: NSObject, ObservableObject {
    @Published var selectedEngine: TTSEngine = .kokoro
    
    private var activeProvider: TTSProvider?
    private let kokoroProvider = KokoroTTSProvider()
    private let supertonicProvider = SupertonicTTSProvider()
    private let systemProvider = SystemTTSProvider() // current AVSpeechSynthesizer code
    
    func speak(text: String, rate: Float, voice: AVSpeechSynthesisVoice?) {
        activeProvider = provider(for: selectedEngine)
        Task {
            try await activeProvider?.speak(text: text, rate: rate, ...)
        }
    }
}
```

### 6. Update PanelView Settings

Add an engine picker above the voice picker:

```swift
Picker("Engine", selection: $readingSession.selectedEngine) {
    ForEach(TTSEngine.allCases, id: \.self) { engine in
        Text(engine.rawValue).tag(engine)
    }
}
.pickerStyle(.segmented)
```

- When Kokoro or Supertonic selected → hide the voice picker (system voices don't apply)
- Show a voice picker specific to the selected engine (Kokoro has 54 voices)
- Persist `selectedEngine` in UserDefaults

### 7. Model Download UX

- First use of Kokoro triggers ~160MB download
- Show progress in the panel: "Downloading Kokoro model... 45%"
- Cache in `~/Library/Application Support/com.joce.lector/models/`
- Supertonic model assets follow upstream `assets` layout; same UX pattern

### 8. Word Highlighting for Neural TTS

This is the trickiest part. Options:

**Option A — Phoneme duration mapping (Kokoro)**:
- Kokoro's `generate()` returns phoneme-level durations
- Map phonemes back to words using the input text
- Schedule `onWordSpoken` callbacks at computed timestamps during playback

**Option B — Timer-based estimation**:
- Total audio duration / number of words = average word duration
- Fire callbacks at estimated intervals
- Less accurate but works for any engine

**Option C — Forced alignment (most accurate)**:
- mlx-audio-swift includes `Qwen3-ForcedAligner`
- After generating audio, run alignment to get exact word timestamps
- Adds latency (~100ms) but gives perfect highlighting

Recommend starting with Option B, then upgrading to A or C.

## File Changes Summary

| File | Action |
|------|--------|
| `Package.swift` | Add mlx-audio-swift + Supertonic/ONNX deps when wired, bump swift-tools-version |
| `Sources/Lector/TTSProvider.swift` | **NEW** — protocol + engine enum |
| `Sources/Lector/KokoroTTSProvider.swift` | **NEW** — Kokoro MLX wrapper |
| `Sources/Lector/SupertonicTTSProvider.swift` | **NEW** — Supertonic ONNX wrapper |
| `Sources/Lector/SystemTTSProvider.swift` | **NEW** — extract current AVSpeechSynthesizer code |
| `Sources/Lector/SpeechEngine.swift` | Refactor to use TTSProvider |
| `Sources/Lector/ReadingSession.swift` | Add `selectedEngine` property |
| `Sources/Lector/PanelView.swift` | Add engine picker UI |

## Risks & Notes

- **mlx-audio-swift** may have breaking API changes (it's young). Pin to a specific commit.
- **Supertonic** lives at `supertone-inc/supertonic` (Supertone Inc. product name; not “Supertone” generically)
- **Model download** on first use may surprise users — need good UX
- **Word highlighting** won't be as precise as AVSpeechSynthesizer's built-in callbacks initially
- **Memory**: Kokoro model is ~160MB in RAM when loaded. Consider lazy loading / unloading.
- Keep `System Voice` as default fallback that always works without downloads
