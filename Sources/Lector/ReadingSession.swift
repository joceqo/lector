import AVFoundation
import AppKit
import SwiftUI

private func llog(_ msg: String) {
    let line = "[\(Date())] \(msg)\n"
    let path = "/tmp/lector.log"
    if let fh = FileHandle(forWritingAtPath: path) {
        fh.seekToEndOfFile()
        fh.write(line.data(using: .utf8)!)
        fh.closeFile()
    } else {
        FileManager.default.createFile(atPath: path, contents: line.data(using: .utf8))
    }
}

@MainActor
final class ReadingSession: ObservableObject, @preconcurrency ReadingSessionOverlayBinding {
    @Published var state: ReadingState = .idle
    @Published var currentWordRect: CGRect? = nil
    @Published var currentWordText: String = ""
    @Published var isSourceAppActive: Bool = true

    @Published var speechRate: Float = UserDefaults.standard.object(forKey: "speechRate") as? Float ?? 0.5 {
        didSet { UserDefaults.standard.set(speechRate, forKey: "speechRate") }
    }
    @Published var highlightStyle: HighlightStyle = HighlightStyle(rawValue: UserDefaults.standard.string(forKey: "highlightStyle") ?? "") ?? .background {
        didSet { UserDefaults.standard.set(highlightStyle.rawValue, forKey: "highlightStyle") }
    }
    @Published var selectedVoiceIdentifier: String = UserDefaults.standard.string(forKey: "selectedVoiceIdentifier") ?? "" {
        didSet { UserDefaults.standard.set(selectedVoiceIdentifier, forKey: "selectedVoiceIdentifier") }
    }
    @Published var selectedKokoroVoice: String = UserDefaults.standard.string(forKey: "selectedKokoroVoice") ?? "af_heart" {
        didSet { UserDefaults.standard.set(selectedKokoroVoice, forKey: "selectedKokoroVoice") }
    }

    private let textExtractor = TextExtractor()
    let speechEngine = SpeechEngine()
    private let overlayManager = OverlayWindowManager()

    private var currentWords: [WordInfo] = []
    private var sourceAppBundleId: String?
    private var appObserver: NSObjectProtocol?
    private var scrollMonitor: Any?
    private var scrollDeltaY: CGFloat = 0
    private var scrolling: Bool = false
    private var scrollStopTimer: Timer?

    init() {
        speechEngine.onWordSpoken = { [weak self] range in
            self?.handleWordSpoken(range: range)
        }
        speechEngine.onFinished = { [weak self] in
            self?.handleFinished()
        }

        // Watch for app activation changes to hide/show overlay
        appObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor in
                guard let self, self.state == .reading || self.state == .paused else { return }
                if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                    let isSource = app.bundleIdentifier == self.sourceAppBundleId
                    self.isSourceAppActive = isSource
                    if isSource {
                        self.overlayManager.createOverlays(readingSession: self)
                    } else {
                        self.currentWordRect = nil
                        self.overlayManager.destroyOverlays()
                    }
                }
            }
        }
    }

    // MARK: - Controls

    func startReading() {
        print("[Lector] startReading() called, current state: \(state)")
        // Stop any current session first
        if state == .reading || state == .paused {
            speechEngine.stop()
            overlayManager.destroyOverlays()
        }

        // Dismiss the panel so we read the window behind it
        NotificationCenter.default.post(name: .lectorDismissPanel, object: nil)

        state = .extracting
        currentWordRect = nil
        currentWordText = ""
        currentWords = []
        scrollDeltaY = 0
        scrolling = false

        // Capture the frontmost app BEFORE dismissing our UI
        let frontApp = NSWorkspace.shared.frontmostApplication
        let isLector = frontApp?.bundleIdentifier == Bundle.main.bundleIdentifier
        // If Lector is frontmost, find the app behind it
        if isLector {
            let apps = NSWorkspace.shared.runningApplications.filter {
                $0.isActive == false && $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier
            }
            sourceAppBundleId = apps.first?.bundleIdentifier
        } else {
            sourceAppBundleId = frontApp?.bundleIdentifier
        }
        isSourceAppActive = true
        startScrollMonitor()

        Task {
            // Brief delay for the panel to dismiss and focus to shift back
            try? await Task.sleep(for: .milliseconds(300))

            do {
                let cursor = NSEvent.mouseLocation
                llog("cursor position: (\(Int(cursor.x)), \(Int(cursor.y)))")

                let result = try await textExtractor.extract()

                llog("extraction source: \(result.source)")
                llog("full text (\(result.fullText.count) chars): \(String(result.fullText.prefix(200)))")
                llog("words: \(result.words.count)")
                for (i, w) in result.words.prefix(20).enumerated() {
                    llog("  [\(i)] \"\(w.text)\" range=\(w.range) bounds=(\(Int(w.screenBounds.origin.x)),\(Int(w.screenBounds.origin.y)) \(Int(w.screenBounds.width))x\(Int(w.screenBounds.height)))")
                }
                if result.words.count > 20 {
                    llog("  ... and \(result.words.count - 20) more words")
                }

                // Check we haven't been stopped during extraction
                guard state == .extracting else { return }

                // Find the word closest to cursor, then back up to paragraph start
                let (textToRead, wordsToTrack) = Self.sliceFromCursor(
                    cursor: cursor,
                    fullText: result.fullText,
                    words: result.words
                )

                llog("cursor-sliced: starting from char \(result.fullText.count - textToRead.count), \(wordsToTrack.count) words")

                currentWords = wordsToTrack
                overlayManager.createOverlays(readingSession: self)

                let systemVoice: AVSpeechSynthesisVoice? = selectedVoiceIdentifier.isEmpty
                    ? nil
                    : AVSpeechSynthesisVoice(identifier: selectedVoiceIdentifier)

                llog("about to speak, engine=\(speechEngine.selectedEngine), text=\(textToRead.prefix(80))...")
                state = .reading
                do {
                    llog("calling speechEngine.speak()")
                    try await speechEngine.speak(
                        text: textToRead,
                        rate: speechRate,
                        systemVoice: systemVoice,
                        neuralVoiceIdentifier: selectedKokoroVoice
                    )
                    llog("speechEngine.speak() completed normally")
                } catch is CancellationError {
                    llog("speechEngine.speak() cancelled")
                    if state == .reading {
                        stop()
                    }
                } catch {
                    llog("speechEngine.speak() error: \(error)")
                    speechEngine.stop()
                    overlayManager.destroyOverlays()
                    currentWords = []
                    currentWordRect = nil
                    currentWordText = ""
                    state = .error(error.localizedDescription)
                }
            } catch {
                state = .error(error.localizedDescription)
            }
        }
    }

    func pause() {
        guard state == .reading else { return }
        speechEngine.pause()
        state = .paused
    }

    func resume() {
        guard state == .paused else { return }
        speechEngine.resume()
        state = .reading
    }

    func stop() {
        speechEngine.stop()
        stopScrollMonitor()
        currentWords = []
        currentWordRect = nil
        currentWordText = ""
        scrollDeltaY = 0
        sourceAppBundleId = nil
        isSourceAppActive = true
        overlayManager.destroyOverlays()
        state = .idle
    }

    // MARK: - Cursor-based slicing

    /// Find the word nearest to the cursor, back up to the start of that paragraph/line,
    /// and return the text + words from that point forward.
    private static func sliceFromCursor(
        cursor: CGPoint,
        fullText: String,
        words: [WordInfo]
    ) -> (String, [WordInfo]) {
        guard !words.isEmpty else { return (fullText, words) }

        // Find word closest to cursor (distance from cursor to word center)
        let closestIdx = words.enumerated().min(by: { a, b in
            distance(cursor, a.element.screenBounds) < distance(cursor, b.element.screenBounds)
        })!.offset

        llog("closest word to cursor: [\(closestIdx)] \"\(words[closestIdx].text)\" at (\(Int(words[closestIdx].screenBounds.midX)),\(Int(words[closestIdx].screenBounds.midY)))")

        // Back up to paragraph start: find the nearest newline before this word's range
        let wordStart = words[closestIdx].range.location
        let nsText = fullText as NSString
        var paragraphStart = wordStart

        // Search backward for a newline (paragraph break)
        if wordStart > 0 {
            let searchRange = NSRange(location: 0, length: wordStart)
            let nlRange = nsText.range(of: "\n", options: .backwards, range: searchRange)
            if nlRange.location != NSNotFound {
                paragraphStart = nlRange.location + nlRange.length
            } else {
                // No newline found — back up to start of the line above for context
                paragraphStart = 0
            }
        }

        // Also try backing up one more paragraph for context
        if paragraphStart > 1 {
            let searchRange = NSRange(location: 0, length: paragraphStart - 1)
            let nlRange = nsText.range(of: "\n", options: .backwards, range: searchRange)
            if nlRange.location != NSNotFound {
                paragraphStart = nlRange.location + nlRange.length
            } else {
                paragraphStart = 0
            }
        }

        llog("paragraph start: char \(paragraphStart) (backed up from word at char \(wordStart))")

        // Slice text from paragraph start
        let slicedText = String(nsText.substring(from: paragraphStart))

        // Slice words and adjust their ranges to be relative to the new text
        let slicedWords = words.compactMap { word -> WordInfo? in
            guard word.range.location >= paragraphStart else { return nil }
            return WordInfo(
                text: word.text,
                range: NSRange(
                    location: word.range.location - paragraphStart,
                    length: word.range.length
                ),
                screenBounds: word.screenBounds
            )
        }

        return (slicedText, slicedWords)
    }

    private static func distance(_ cursor: CGPoint, _ rect: CGRect) -> CGFloat {
        guard rect != .zero else { return .greatestFiniteMagnitude }
        let cx = rect.midX
        let cy = rect.midY
        let dx = cursor.x - cx
        let dy = cursor.y - cy
        return sqrt(dx * dx + dy * dy)
    }

    // MARK: - Callbacks

    private func handleWordSpoken(range: NSRange) {
        if let wordInfo = currentWords.first(where: {
            NSIntersectionRange($0.range, range).length > 0
        }) {
            currentWordText = wordInfo.text
            // Only show overlay if source app active AND not scrolling
            if isSourceAppActive, !scrolling, wordInfo.screenBounds != .zero {
                var rect = wordInfo.screenBounds
                rect.origin.y += scrollDeltaY
                currentWordRect = rect
            } else {
                currentWordRect = nil
            }
        }
    }

    private func handleFinished() {
        stopScrollMonitor()
        currentWordRect = nil
        currentWordText = ""
        currentWords = []
        scrollDeltaY = 0
        sourceAppBundleId = nil
        isSourceAppActive = true
        overlayManager.destroyOverlays()
        state = .idle
    }

    // MARK: - Scroll Tracking

    private func startScrollMonitor() {
        stopScrollMonitor()
        scrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            Task { @MainActor in
                guard let self, self.isSourceAppActive else { return }

                self.scrollDeltaY += event.scrollingDeltaY

                // Hide highlight while scrolling
                if !self.scrolling {
                    self.scrolling = true
                    self.currentWordRect = nil
                }

                // Re-show highlight 0.3s after scroll stops
                self.scrollStopTimer?.invalidate()
                self.scrollStopTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { _ in
                    Task { @MainActor in
                        self.scrolling = false
                        if let range = self.speechEngine.currentWordRange {
                            self.handleWordSpoken(range: range)
                        }
                    }
                }
            }
        }
    }

    private func stopScrollMonitor() {
        scrollStopTimer?.invalidate()
        scrollStopTimer = nil
        if let monitor = scrollMonitor {
            NSEvent.removeMonitor(monitor)
            scrollMonitor = nil
        }
    }
}
