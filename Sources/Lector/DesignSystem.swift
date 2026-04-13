import AppKit
import SwiftUI

enum DS {
    enum Colors {
        static let background = Color(hex: "#101211")
        static let surface1 = Color(hex: "#171918")
        static let surface2 = Color(hex: "#202221")
        static let surface3 = Color(hex: "#272A29")
        static let surface4 = Color(hex: "#2E3130")

        static let borderSubtle = Color(hex: "#373B39")
        static let borderStrong = Color(hex: "#444947")

        static let textPrimary = Color(hex: "#ECEEED")
        static let textSecondary = Color(hex: "#ADB5B2")
        static let textTertiary = Color(hex: "#6B736F")

        static let accent = Color(hex: "#2563eb")
        static let accentHover = Color(hex: "#1d4ed8")
        static let accentText = Color(hex: "#60a5fa")

        static let success = Color(hex: "#34D399")
        static let warning = Color(hex: "#FFB224")
        static let destructive = Color(hex: "#E5484D")

        static let highlightColor = Color(hex: "#F59E0B")
    }

    enum CornerRadius {
        static let small: CGFloat = 6
        static let medium: CGFloat = 8
        static let large: CGFloat = 10
        static let extraLarge: CGFloat = 12
    }

    enum Animation {
        static let fast: Double = 0.15
        static let normal: Double = 0.25
        static let slow: Double = 0.4
    }
}

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3:
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}

struct DSPrimaryButtonStyle: ButtonStyle {
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !isHovering)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let phase = (sin(t * 2 * .pi / 2.5) + 1) / 2
            let glowOpacity = 0.18 + phase * (0.32 - 0.18)
            let glowRadius = 10 + phase * 6

            configuration.label
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(
                    ZStack {
                        if isHovering {
                            RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                                .fill(DS.Colors.accent.opacity(glowOpacity))
                                .blur(radius: glowRadius)
                        }
                        RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                            .fill(configuration.isPressed ? DS.Colors.accentHover : DS.Colors.accent)
                    }
                )
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.easeOut(duration: DS.Animation.fast), value: configuration.isPressed)
        }
        .onHover { isHovering = $0 }
        .pointerCursor()
    }
}

struct DSSecondaryButtonStyle: ButtonStyle {
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(DS.Colors.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                    .fill(isHovering ? DS.Colors.surface3 : DS.Colors.surface2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                    .stroke(DS.Colors.borderSubtle, lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: DS.Animation.fast), value: configuration.isPressed)
            .animation(.easeOut(duration: DS.Animation.fast), value: isHovering)
            .onHover { isHovering = $0 }
            .pointerCursor()
    }
}

struct DSIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 28, height: 28)
            .background(
                Circle()
                    .fill(DS.Colors.surface2)
            )
            .overlay(
                Circle()
                    .stroke(DS.Colors.borderSubtle, lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.easeOut(duration: DS.Animation.fast), value: configuration.isPressed)
            .pointerCursor()
    }
}

private final class HandCursorNSView: NSView {
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.invalidateCursorRects(for: self)
    }
}

private struct HandCursorRepresentable: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        HandCursorNSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

extension View {
    func pointerCursor() -> some View {
        background(
            HandCursorRepresentable()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
        )
    }
}
