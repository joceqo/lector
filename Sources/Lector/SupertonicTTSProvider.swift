import AVFoundation

/// [Supertonic](https://github.com/supertone-inc/supertonic) ONNX TTS — 66M params, ~167× realtime on Apple Silicon.
/// Models auto-download from HuggingFace `Supertone/supertonic-2` on first use.
@MainActor
final class SupertonicTTSProvider: TTSProvider {

    /// Voice identifiers matching upstream `voice_styles/*.json` filenames.
    static let bundledVoiceList: [String] = [
        "M1", "M2", "M3", "M4", "M5",
        "F1", "F2", "F3", "F4", "F5",
    ]

    private(set) var isSpeaking: Bool = false
    private(set) var isPaused: Bool = false

    private var engine: SupertonicTTS?

    private var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var wordWorkItems: [DispatchWorkItem] = []
    private var playbackSession: UUID?

    // MARK: - Model paths

    private static let modelBaseURL = "https://huggingface.co/Supertone/supertonic-2/resolve/main"

    private static let requiredOnnxFiles = [
        "duration_predictor.onnx", "text_encoder.onnx",
        "vector_estimator.onnx", "vocoder.onnx",
        "tts.json", "unicode_indexer.json",
    ]

    private static var modelDir: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("com.joce.lector/models/supertonic", isDirectory: true)
    }

    private static var onnxDir: URL { modelDir.appendingPathComponent("onnx", isDirectory: true) }
    private static var voiceStylesDir: URL { modelDir.appendingPathComponent("voice_styles", isDirectory: true) }

    /// Check if core ONNX model files exist on disk (no network, no actor hop).
    static nonisolated func modelsExist() -> Bool {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("com.joce.lector/models/supertonic/onnx", isDirectory: true)
        let files = [
            "duration_predictor.onnx", "text_encoder.onnx",
            "vector_estimator.onnx", "vocoder.onnx",
            "tts.json", "unicode_indexer.json",
        ]
        return files.allSatisfy { fm.fileExists(atPath: dir.appendingPathComponent($0).path) }
    }

    /// Public entry point to trigger model + voice download (called from SpeechEngine).
    func downloadModels(voiceId: String) async throws {
        try await ensureModelsDownloaded(voiceId: voiceId)
    }

    // MARK: - TTSProvider

    func speak(
        text: String,
        rate: Float,
        systemVoice: AVSpeechSynthesisVoice?,
        neuralVoiceIdentifier: String?,
        onSpeakingBegan: (() -> Void)?,
        onWordSpoken: @escaping (NSRange) -> Void,
        onFinished: @escaping () -> Void
    ) async throws {
        _ = systemVoice
        stop()

        let session = UUID()
        playbackSession = session

        let voiceId = (neuralVoiceIdentifier?.isEmpty == false) ? neuralVoiceIdentifier! : "M1"
        let speed = Self.supertonicSpeed(fromSpeechRate: rate)

        // 1. Download models + voice if needed
        try await ensureModelsDownloaded(voiceId: voiceId)
        guard playbackSession == session else { return }

        // 2. Load ONNX engine if needed
        let tts = try loadEngineIfNeeded()
        guard playbackSession == session else { return }

        // 3. Synthesize (synchronous — fast enough for main thread)
        let voicePath = Self.voiceStylesDir.appendingPathComponent("\(voiceId).json").path
        let result = try tts.synthesize(text: text, lang: "en", voiceStylePath: voicePath, speed: speed)
        guard playbackSession == session else { return }

        let samples = result.wav
        guard !samples.isEmpty else {
            throw TTSError.playbackFailed("Supertonic returned empty audio.")
        }

        let sampleRate = tts.sampleRate
        let wordRanges = Self.wordRanges(in: text)
        let duration = Double(samples.count) / Double(sampleRate)

        // 4. Build audio buffer
        let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Double(sampleRate),
            channels: 1,
            interleaved: false
        )
        guard let format else {
            throw TTSError.playbackFailed("Could not build audio format.")
        }

        let frameCount = AVAudioFrameCount(samples.count)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0]
        else {
            throw TTSError.playbackFailed("Could not allocate audio buffer.")
        }
        buffer.frameLength = frameCount
        for i in 0..<samples.count { channel[i] = samples[i] }

        // 5. Set up audio engine
        let avEngine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        avEngine.attach(player)
        avEngine.connect(player, to: avEngine.mainMixerNode, format: format)

        audioEngine = avEngine
        playerNode = player

        isSpeaking = true
        isPaused = false

        onSpeakingBegan?()

        try avEngine.start()
        player.play()

        // 6. Schedule word highlights
        scheduleWordCallbacks(
            session: session,
            ranges: wordRanges,
            totalDuration: duration,
            onWordSpoken: onWordSpoken
        )

        // 7. Await playback completion
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            player.scheduleBuffer(buffer) {
                Task { @MainActor in
                    if self.playbackSession == session {
                        self.finishPlayback(onFinished: onFinished)
                    } else {
                        self.isSpeaking = false
                        self.isPaused = false
                        self.tearDownAudio()
                        self.clearWordSchedule()
                    }
                    continuation.resume()
                }
            }
        }
    }

    func pause() {
        guard isSpeaking else { return }
        audioEngine?.pause()
        for item in wordWorkItems { item.cancel() }
        isPaused = true
    }

    func resume() {
        guard isSpeaking else { return }
        try? audioEngine?.start()
        isPaused = false
    }

    func stop() {
        playbackSession = nil
        clearWordSchedule()
        tearDownAudio()
        isSpeaking = false
        isPaused = false
    }

    // MARK: - Model Download

    private func ensureModelsDownloaded(voiceId: String) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: Self.onnxDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: Self.voiceStylesDir, withIntermediateDirectories: true)

        let onnxFiles = [
            "duration_predictor.onnx", "text_encoder.onnx",
            "vector_estimator.onnx", "vocoder.onnx",
            "tts.json", "unicode_indexer.json",
        ]
        for file in onnxFiles {
            let dest = Self.onnxDir.appendingPathComponent(file)
            if !fm.fileExists(atPath: dest.path) {
                try await downloadFile(named: "onnx/\(file)", to: dest)
            }
        }

        let voiceDest = Self.voiceStylesDir.appendingPathComponent("\(voiceId).json")
        if !fm.fileExists(atPath: voiceDest.path) {
            try await downloadFile(named: "voice_styles/\(voiceId).json", to: voiceDest)
        }
    }

    private func downloadFile(named path: String, to destination: URL) async throws {
        guard let url = URL(string: "\(Self.modelBaseURL)/\(path)") else {
            throw TTSError.playbackFailed("Invalid download URL for \(path)")
        }
        let (tempURL, response) = try await URLSession.shared.download(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw TTSError.playbackFailed("Download failed for \(path)")
        }
        try FileManager.default.moveItem(at: tempURL, to: destination)
    }

    // MARK: - Engine Loading

    private func loadEngineIfNeeded() throws -> SupertonicTTS {
        if let engine { return engine }
        let loaded = try supertonicLoadEngine(onnxDir: Self.onnxDir.path)
        engine = loaded
        return loaded
    }

    // MARK: - Speed Mapping

    private static func supertonicSpeed(fromSpeechRate rate: Float) -> Float {
        // AVSpeechSynthesizer rate [0.3, 1.0] → Supertonic speed [0.7, 1.5]
        // Default rate 0.5 → speed ~1.05
        let r = min(max(rate, 0.3), 1.0)
        let speed = 0.42 + r * 1.26
        return min(max(speed, 0.7), 1.5)
    }

    // MARK: - Word Timing (Option B — duration sharing)

    private static func wordRanges(in text: String) -> [NSRange] {
        let ns = text as NSString
        var ranges: [NSRange] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byWords]) {
            _, range, _, _ in
            if range.length > 0 { ranges.append(range) }
        }
        if ranges.isEmpty, !text.isEmpty {
            ranges.append(NSRange(location: 0, length: ns.length))
        }
        return ranges
    }

    private func scheduleWordCallbacks(
        session: UUID,
        ranges: [NSRange],
        totalDuration: Double,
        onWordSpoken: @escaping (NSRange) -> Void
    ) {
        clearWordSchedule()
        guard !ranges.isEmpty else { return }

        let n = ranges.count
        let step = totalDuration / Double(n)

        for (i, range) in ranges.enumerated() {
            let deadline = step * Double(i)
            let item = DispatchWorkItem { [weak self] in
                guard let self, self.playbackSession == session, self.isSpeaking else { return }
                onWordSpoken(range)
            }
            wordWorkItems.append(item)
            DispatchQueue.main.asyncAfter(deadline: .now() + deadline, execute: item)
        }
    }

    // MARK: - Audio Teardown

    private func finishPlayback(onFinished: @escaping () -> Void) {
        isSpeaking = false
        isPaused = false
        tearDownAudio()
        clearWordSchedule()
        onFinished()
    }

    private func clearWordSchedule() {
        for item in wordWorkItems { item.cancel() }
        wordWorkItems.removeAll()
    }

    private func tearDownAudio() {
        playerNode?.stop()
        audioEngine?.stop()
        playerNode = nil
        audioEngine = nil
    }
}
