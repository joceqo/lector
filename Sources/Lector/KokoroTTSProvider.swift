import AVFoundation
import MLX
import MLXAudioTTS

/// Local Kokoro synthesis via [mlx-audio-swift](https://github.com/Blaizzy/mlx-audio-swift). Word highlights use simple duration‑sharing (Option B in `PLAN-TTS.md`).
@MainActor
final class KokoroTTSProvider: TTSProvider {

    private static let modelRepo = "mlx-community/Kokoro-82M-bf16"

    /// Voice ids shipped with the model; used before the first load. Matches upstream `VOICES.md` ordering loosely.
    static let bundledVoiceList: [String] = [
        "af_alloy", "af_aoede", "af_bella", "af_heart", "af_jessica", "af_kore",
        "af_nicole", "af_nova", "af_river", "af_sarah", "af_sky",
        "am_adam", "am_echo", "am_eric", "am_fenrir", "am_liam", "am_michael", "am_onyx", "am_puck", "am_santa",
        "bf_alice", "bf_emma", "bf_isabella", "bf_lily",
        "bm_daniel", "bm_fable", "bm_george", "bm_lewis",
        "ef_dora", "em_alex", "em_santa",
        "ff_siwis",
        "hf_alpha", "hf_beta", "hm_omega", "hm_psi",
        "if_sara", "im_nicola",
        "jf_alpha", "jf_gongitsune", "jf_nezumi", "jf_tebukuro", "jm_kumo",
        "pf_dora", "pm_alex", "pm_santa",
        "zf_xiaobei", "zf_xiaoni", "zf_xiaoxiao", "zf_xiaoyi",
        "zm_yunjian", "zm_yunxi", "zm_yunxia", "zm_yunyang",
    ]

    private(set) var isSpeaking: Bool = false
    private(set) var isPaused: Bool = false

    private var model: (any SpeechGenerationModel)?

    private var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var wordWorkItems: [DispatchWorkItem] = []
    /// Invalidated when `stop()` runs so in-flight synthesis / callbacks do not fire after a new session or idle.
    private var playbackSession: UUID?

    private func klog(_ msg: String) {
        let line = "[\(Date())] [Kokoro] \(msg)\n"
        let path = "/tmp/lector.log"
        if let fh = FileHandle(forWritingAtPath: path) {
            fh.seekToEndOfFile()
            fh.write(line.data(using: .utf8)!)
            fh.closeFile()
        } else {
            FileManager.default.createFile(atPath: path, contents: line.data(using: .utf8))
        }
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
        _ = systemVoice
        klog("speak() called, text=\(text.prefix(60))...")
        stop()

        let session = UUID()
        playbackSession = session

        let voice = neuralVoiceIdentifier?.isEmpty == false ? neuralVoiceIdentifier! : "af_heart"

        klog("loading model...")
        let speechModel: any SpeechGenerationModel
        do {
            speechModel = try await loadModelIfNeeded()
        } catch {
            klog("model load failed, falling back: \(error)")
            throw TTSError.playbackFailed("Kokoro model failed to load: \(error.localizedDescription). Try System voice.")
        }
        klog("model loaded")
        guard playbackSession == session else { klog("session cancelled after load"); return }

        if let kokoro = speechModel as? KokoroModel {
            kokoro.speed = Self.kokoroSpeed(fromSpeechRate: rate)
        }

        klog("generating audio for voice=\(voice)...")
        let mlxAudio = try await speechModel.generate(
            text: text,
            voice: voice,
            refAudio: nil,
            refText: nil,
            language: nil
        )
        klog("audio generated")
        guard playbackSession == session else { klog("session cancelled after generate"); return }

        let samples = mlxAudio.asArray(Float.self)
        guard !samples.isEmpty else {
            throw TTSError.playbackFailed("Kokoro returned empty audio.")
        }

        let sampleRate = speechModel.sampleRate
        let wordRanges = Self.wordRanges(in: text)
        let duration = Double(samples.count) / Double(sampleRate)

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
        for i in 0 ..< samples.count {
            channel[i] = samples[i]
        }

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)

        audioEngine = engine
        playerNode = player

        isSpeaking = true
        isPaused = false

        klog("starting audio engine...")
        onSpeakingBegan?()

        try engine.start()
        player.play()
        klog("audio playing, scheduling word callbacks...")

        scheduleWordCallbacks(
            session: session,
            ranges: wordRanges,
            totalDuration: duration,
            onWordSpoken: onWordSpoken
        )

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

    private func finishPlayback(onFinished: @escaping () -> Void) {
        isSpeaking = false
        isPaused = false
        tearDownAudio()
        clearWordSchedule()
        onFinished()
    }

    func preloadModel() {
        Task { @MainActor in
            do {
                klog("preloading model...")
                _ = try await loadModelIfNeeded()
                klog("preload done")
            } catch {
                klog("preload failed: \(error)")
            }
        }
    }

    private func loadModelIfNeeded() async throws -> any SpeechGenerationModel {
        if let model { return model }
        klog("TTS.loadModel starting for \(Self.modelRepo) (off main thread)...")
        do {
            // Load model off MainActor — MLX Metal init can conflict with AppKit display cycle
            let loaded = try await Task.detached {
                try await TTS.loadModel(modelRepo: Self.modelRepo)
            }.value
            klog("TTS.loadModel succeeded, type=\(type(of: loaded))")
            model = loaded
            return loaded
        } catch {
            klog("TTS.loadModel FAILED: \(error)")
            throw error
        }
    }

    private static func kokoroSpeed(fromSpeechRate rate: Float) -> Float {
        let r = min(max(rate, 0.3), 1.0)
        return 2.1 - (r * 1.3)
    }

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
}
