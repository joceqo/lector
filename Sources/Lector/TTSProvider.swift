import AVFoundation
import Foundation

enum TTSEngine: String, CaseIterable, Codable {
    case system
    case kokoro
    /// [Supertonic](https://github.com/supertone-inc/supertonic) — ONNX TTS from Supertone Inc. (not the separate Supertone API product.)
    case supertonic

    var persistenceKey: String { rawValue }

    var displayName: String {
        switch self {
        case .system: "System"
        case .kokoro: "Kokoro"
        case .supertonic: "Supertonic"
        }
    }

    /// Maps stored raw values, including legacy `supertone` from earlier drafts.
    static func fromStored(_ raw: String) -> TTSEngine {
        if raw == "supertone" { return .supertonic }
        return TTSEngine(rawValue: raw) ?? .system
    }
}

enum TTSError: LocalizedError {
    case modelNotLoaded
    case supertonicUnavailable
    case playbackFailed(String)

    var errorDescription: String? {
        switch self {
        case .modelNotLoaded:
            return "The speech model is not loaded yet."
        case .supertonicUnavailable:
            return "Supertonic is not integrated in this build yet. Use System or Kokoro, or wire ONNX from github.com/supertone-inc/supertonic/tree/main/swift."
        case .playbackFailed(let reason):
            return reason
        }
    }
}

/// Plays synthesized speech and drives `onWordSpoken` for highlight sync. All methods are main-actor isolated.
@MainActor
protocol TTSProvider: AnyObject {
    var isSpeaking: Bool { get }
    var isPaused: Bool { get }

    /// - Parameter onSpeakingBegan: Called once when audible playback is about to start (system: `didStart`; Kokoro: right before audio engine starts).
    func speak(
        text: String,
        rate: Float,
        systemVoice: AVSpeechSynthesisVoice?,
        neuralVoiceIdentifier: String?,
        onSpeakingBegan: (() -> Void)?,
        onWordSpoken: @escaping (NSRange) -> Void,
        onFinished: @escaping () -> Void
    ) async throws

    func pause()
    func resume()
    func stop()
}
