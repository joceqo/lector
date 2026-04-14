import AVFoundation

/// macOS `AVSpeechSynthesizer` backend with accurate per-word callbacks.
@MainActor
final class SystemTTSProvider: NSObject, TTSProvider, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()

    private(set) var isSpeaking: Bool = false
    private(set) var isPaused: Bool = false

    private var onSpeakingBegan: (() -> Void)?
    private var onWordSpoken: ((NSRange) -> Void)?
    private var onFinished: (() -> Void)?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(
        text: String,
        rate: Float,
        systemVoice: AVSpeechSynthesisVoice?,
        neuralVoiceIdentifier: String?,
        onSpeakingBegan: (() -> Void)?,
        onWordSpoken: @escaping (NSRange) -> Void,
        onFinished: @escaping () -> Void
    ) async throws {
        _ = neuralVoiceIdentifier
        stop()
        self.onSpeakingBegan = onSpeakingBegan
        self.onWordSpoken = onWordSpoken
        self.onFinished = onFinished

        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = rate
        utterance.pitchMultiplier = 1.0
        if let systemVoice {
            utterance.voice = systemVoice
        }

        synthesizer.speak(utterance)
    }

    func pause() {
        synthesizer.pauseSpeaking(at: .word)
    }

    func resume() {
        synthesizer.continueSpeaking()
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        isSpeaking = false
        isPaused = false
        onSpeakingBegan = nil
        onWordSpoken = nil
        onFinished = nil
    }

    // MARK: - AVSpeechSynthesizerDelegate

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in
            self.onWordSpoken?(characterRange)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isSpeaking = true
            self.isPaused = false
            let began = self.onSpeakingBegan
            began?()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isSpeaking = false
            self.isPaused = false
            let done = self.onFinished
            self.onSpeakingBegan = nil
            self.onWordSpoken = nil
            self.onFinished = nil
            done?()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isSpeaking = false
            self.isPaused = false
            let done = self.onFinished
            self.onSpeakingBegan = nil
            self.onWordSpoken = nil
            self.onFinished = nil
            done?()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isPaused = true
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isPaused = false
        }
    }
}
