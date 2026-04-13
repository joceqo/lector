import SwiftUI

@MainActor
final class ReadingSession: ObservableObject {
    @Published var state: ReadingState = .idle
    @Published var speechRate: Float = 0.5
    @Published var highlightStyle: HighlightStyle = .underline

    func startReading() {}
    func pause() {}
    func resume() {}
    func stop() {}
}
