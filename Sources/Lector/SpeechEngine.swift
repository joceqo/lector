import AVFoundation
import SwiftUI

@MainActor
final class SpeechEngine: ObservableObject {

    private static let engineDefaultsKey = "selectedTTSEngine"
    private static let supertonicVoiceKey = "selectedSupertonicVoice"

    @Published private(set) var isSpeaking: Bool = false
    @Published private(set) var isPaused: Bool = false
    @Published var currentWordRange: NSRange? = nil

    @Published var selectedEngine: TTSEngine {
        didSet {
            UserDefaults.standard.set(selectedEngine.persistenceKey, forKey: Self.engineDefaultsKey)
        }
    }

    @Published var selectedSupertonicVoice: String {
        didSet {
            UserDefaults.standard.set(selectedSupertonicVoice, forKey: Self.supertonicVoiceKey)
        }
    }

    @Published var supertonicModelsReady: Bool = SupertonicTTSProvider.modelsExist()
    @Published var supertonicDownloading: Bool = false

    var onWordSpoken: ((NSRange) -> Void)?
    var onFinished: (() -> Void)?

    private let systemProvider = SystemTTSProvider()
    private let kokoroProvider = KokoroTTSProvider()
    private let supertonicProvider = SupertonicTTSProvider()

    init() {
        let initial: TTSEngine
        if let raw = UserDefaults.standard.string(forKey: Self.engineDefaultsKey) {
            initial = TTSEngine.fromStored(raw)
        } else {
            initial = .system
        }
        _selectedEngine = Published(initialValue: initial)
        _selectedSupertonicVoice = Published(
            initialValue: UserDefaults.standard.string(forKey: Self.supertonicVoiceKey) ?? "M1"
        )
    }

    func speak(
        text: String,
        rate: Float,
        systemVoice: AVSpeechSynthesisVoice?,
        neuralVoiceIdentifier: String?
    ) async throws {
        stop()

        let engine = selectedEngine

        let onBegan: () -> Void = { [weak self] in
            self?.isSpeaking = true
            self?.isPaused = false
        }

        let onWord: (NSRange) -> Void = { [weak self] range in
            self?.currentWordRange = range
            self?.onWordSpoken?(range)
        }

        let onDone: () -> Void = { [weak self] in
            guard let self else { return }
            self.isSpeaking = false
            self.isPaused = false
            self.currentWordRange = nil
            self.onFinished?()
        }

        switch engine {
        case .system:
            try await systemProvider.speak(
                text: text,
                rate: rate,
                systemVoice: systemVoice,
                neuralVoiceIdentifier: nil,
                onSpeakingBegan: onBegan,
                onWordSpoken: onWord,
                onFinished: onDone
            )
        case .kokoro:
            try await kokoroProvider.speak(
                text: text,
                rate: rate,
                systemVoice: nil,
                neuralVoiceIdentifier: neuralVoiceIdentifier,
                onSpeakingBegan: onBegan,
                onWordSpoken: onWord,
                onFinished: onDone
            )
        case .supertonic:
            try await supertonicProvider.speak(
                text: text,
                rate: rate,
                systemVoice: nil,
                neuralVoiceIdentifier: selectedSupertonicVoice,
                onSpeakingBegan: onBegan,
                onWordSpoken: onWord,
                onFinished: onDone
            )
        }
    }

    func pause() {
        provider(for: selectedEngine).pause()
        isPaused = provider(for: selectedEngine).isPaused
    }

    func resume() {
        provider(for: selectedEngine).resume()
        isPaused = provider(for: selectedEngine).isPaused
    }

    func stop() {
        systemProvider.stop()
        kokoroProvider.stop()
        supertonicProvider.stop()
        isSpeaking = false
        isPaused = false
        currentWordRange = nil
    }

    func downloadSupertonicModels() {
        guard !supertonicDownloading else { return }
        supertonicDownloading = true
        Task {
            do {
                try await supertonicProvider.downloadModels(voiceId: selectedSupertonicVoice)
                supertonicModelsReady = true
            } catch {
                // Download failed — user can retry
            }
            supertonicDownloading = false
        }
    }

    private func provider(for engine: TTSEngine) -> TTSProvider {
        switch engine {
        case .system: systemProvider
        case .kokoro: kokoroProvider
        case .supertonic: supertonicProvider
        }
    }
}
