import AppKit
import Combine
import SwiftUI

// MARK: - Clicky-style Triangle

struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let size = min(rect.width, rect.height)
        let height = size * sqrt(3.0) / 2.0
        path.move(to: CGPoint(x: rect.midX, y: rect.midY - height / 1.5))
        path.addLine(to: CGPoint(x: rect.midX - size / 2, y: rect.midY + height / 3))
        path.addLine(to: CGPoint(x: rect.midX + size / 2, y: rect.midY + height / 3))
        path.closeSubpath()
        return path
    }
}

// MARK: - Buddy Panel (small, follows cursor)

private final class BuddyPanel: NSPanel {
    init(size: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        hasShadow = false
        isMovableByWindowBackground = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Buddy Idle View (Triangle)

struct BuddyTriangleView: View {
    static let buddyBlue = Color(hex: "#3380FF")
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            Triangle()
                .fill(Self.buddyBlue)
                .frame(width: 16, height: 16)
                .rotationEffect(.degrees(-35))
                .shadow(color: Self.buddyBlue, radius: 8, x: 0, y: 0)
        }
        .buttonStyle(.plain)
        .frame(width: 36, height: 36)
    }
}

// MARK: - Buddy Active View (Triangle + Status Pill)

struct BuddyActiveView: View {
    let state: ReadingState
    let appName: String
    let onTap: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onTap) {
                Triangle()
                    .fill(BuddyTriangleView.buddyBlue)
                    .frame(width: 16, height: 16)
                    .rotationEffect(.degrees(-35))
                    .shadow(color: BuddyTriangleView.buddyBlue, radius: 8, x: 0, y: 0)
            }
            .buttonStyle(.plain)
            .frame(width: 28, height: 28)

            HStack(spacing: 5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
                Text(labelText)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DS.Colors.textPrimary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(DS.Colors.surface1.opacity(0.92))
                    .overlay(
                        Capsule()
                            .stroke(DS.Colors.borderSubtle.opacity(0.6), lineWidth: 1)
                    )
            )
        }
    }

    private var dotColor: Color {
        switch state {
        case .extracting: return DS.Colors.warning
        case .reading: return DS.Colors.highlightColor
        case .paused: return DS.Colors.accentText
        default: return DS.Colors.textTertiary
        }
    }

    private var labelText: String {
        let target = appName.isEmpty ? "" : " \(appName)"
        switch state {
        case .extracting: return "Extracting\(target)…"
        case .reading: return "Reading\(target)"
        case .paused: return "Paused\(target)"
        default: return ""
        }
    }
}

// MARK: - Cursor Buddy Manager

@MainActor
final class ReadingIndicatorManager {
    private var panel: BuddyPanel?
    private var trackingTimer: Timer?
    private var stateCancellable: AnyCancellable?
    private weak var readingSession: ReadingSession?

    // Spring physics (matches Clicky: response=0.2, dampingFraction=0.6)
    private let omega: CGFloat = 2 * .pi / 0.2          // ~31.4
    private let dampingCoeff: CGFloat = 2 * (2 * .pi / 0.2) * 0.6  // ~37.7
    private let stiffness: CGFloat = (2 * .pi / 0.2) * (2 * .pi / 0.2)  // ~986
    private let dt: CGFloat = 1.0 / 60.0

    private var currentX: CGFloat = 0
    private var currentY: CGFloat = 0
    private var velocityX: CGFloat = 0
    private var velocityY: CGFloat = 0

    // Clicky offset: +35x, +25y (in top-left coords)
    // AppKit is bottom-left, so y is inverted: +35x, -25y
    private let offsetX: CGFloat = 35
    private let offsetY: CGFloat = -25

    private var currentState: ReadingState = .idle

    func bind(to session: ReadingSession) {
        readingSession = session

        stateCancellable = session.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] state in
                self?.currentState = state
                self?.rebuildContent()
            }

        // Seed position
        let mouse = NSEvent.mouseLocation
        currentX = mouse.x + offsetX
        currentY = mouse.y + offsetY

        showIdle()
        startTracking()
    }

    private func startTracking() {
        trackingTimer = Timer.scheduledTimer(withTimeInterval: Double(dt), repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
        RunLoop.main.add(trackingTimer!, forMode: .common)
    }

    private func tick() {
        guard let panel = panel else { return }
        let mouse = NSEvent.mouseLocation

        let targetX = mouse.x + offsetX
        let targetY = mouse.y + offsetY

        // Spring physics
        let forceX = stiffness * (targetX - currentX) - dampingCoeff * velocityX
        let forceY = stiffness * (targetY - currentY) - dampingCoeff * velocityY
        velocityX += forceX * dt
        velocityY += forceY * dt
        currentX += velocityX * dt
        currentY += velocityY * dt

        let panelSize = panel.frame.size
        panel.setFrameOrigin(NSPoint(
            x: currentX,
            y: currentY - panelSize.height / 2
        ))
    }

    private func rebuildContent() {
        switch currentState {
        case .extracting, .reading, .paused:
            showActive(state: currentState)
        case .idle, .error:
            showIdle()
        }
    }

    private func showIdle() {
        let view = BuddyTriangleView(onTap: { [weak self] in
            self?.readingSession?.startReading()
        })
        let host = NSHostingView(rootView: view)
        let size = NSSize(width: 36, height: 36)

        if panel == nil {
            panel = BuddyPanel(size: size)
        }
        host.frame = NSRect(origin: .zero, size: size)
        panel?.contentView = host
        panel?.setContentSize(size)
        panel?.orderFrontRegardless()
    }

    private func showActive(state: ReadingState) {
        let appName = targetAppName()
        let view = BuddyActiveView(
            state: state,
            appName: appName,
            onTap: { [weak self] in self?.readingSession?.stop() }
        )
        let host = NSHostingView(rootView: view)
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
        let fitted = host.fittingSize
        let size = NSSize(width: max(fitted.width, 60), height: max(fitted.height, 36))

        if panel == nil {
            panel = BuddyPanel(size: size)
        }
        host.frame = NSRect(origin: .zero, size: size)
        panel?.contentView = host
        panel?.setContentSize(size)
        panel?.orderFrontRegardless()
    }

    private func targetAppName() -> String {
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.isActive && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
        if let app = apps.first {
            return app.localizedName ?? ""
        }
        return NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
    }
}
