import AppKit
import Combine
import SwiftUI

// MARK: - Overlay binding (uses `HighlightStyle` from `PanelView.swift`)

/// Lets `OverlayView` observe reading state without depending on `ReadingSession` (Zone D).
protocol ReadingSessionOverlayBinding: ObservableObject {
    var currentWordRect: CGRect? { get }
    var highlightStyle: HighlightStyle { get }
}

// MARK: - Panel

final class OverlayPanel: NSPanel {
    init(screen: NSScreen) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        level = .screenSaver
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        hasShadow = false
        hidesOnDeactivate = false
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Manager

@MainActor
final class OverlayWindowManager: ObservableObject {
    private var overlays: [OverlayPanel] = []
    private var rebuild: (() -> Void)?
    private var screenObserver: NSObjectProtocol?

    init() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.rebuild?()
            }
        }
    }

    deinit {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    func createOverlays<Session: ReadingSessionOverlayBinding>(readingSession: Session) {
        destroyOverlays()
        rebuild = { [weak self] in
            guard let self else { return }
            self.destroyOverlays()
            self.buildOverlays(readingSession: readingSession)
        }
        buildOverlays(readingSession: readingSession)
    }

    func destroyOverlays() {
        overlays.forEach { $0.close() }
        overlays.removeAll()
        rebuild = nil
    }

    func recreateOverlays<Session: ReadingSessionOverlayBinding>(readingSession: Session) {
        createOverlays(readingSession: readingSession)
    }

    private func buildOverlays<Session: ReadingSessionOverlayBinding>(readingSession: Session) {
        for screen in NSScreen.screens {
            let panel = OverlayPanel(screen: screen)
            let hosting = NSHostingView(
                rootView: OverlayView(session: readingSession, screenFrame: screen.frame)
            )
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            hosting.frame = panel.contentLayoutRect
            hosting.autoresizingMask = [.width, .height]
            panel.contentView = hosting
            panel.orderFrontRegardless()
            overlays.append(panel)
        }
    }
}
