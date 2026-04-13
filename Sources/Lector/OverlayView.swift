import SwiftUI

struct OverlayView<Session: ReadingSessionOverlayBinding>: View {
    @ObservedObject var session: Session
    let screenFrame: CGRect

    private let highlightColor = Color(red: 0.96, green: 0.62, blue: 0.04)

    var body: some View {
        Canvas { context, size in
            guard let wordRect = session.currentWordRect else { return }
            let localRect = screenToLocal(wordRect, screenFrame: screenFrame, canvasSize: size)

            switch session.highlightStyle {
            case .underline:
                let underlineRect = CGRect(
                    x: localRect.minX - 2,
                    y: localRect.maxY + 2,
                    width: localRect.width + 4,
                    height: 3
                )
                let path = Path(roundedRect: underlineRect, cornerRadius: 1.5)
                let glowRect = underlineRect.insetBy(dx: -3, dy: -3)
                let glowPath = Path(roundedRect: glowRect, cornerRadius: 3)
                context.fill(glowPath, with: .color(highlightColor.opacity(0.15)))
                context.fill(path, with: .color(highlightColor.opacity(0.3)))
                context.fill(path, with: .color(highlightColor))

            case .background:
                let paddedRect = localRect.insetBy(dx: -3, dy: -2)
                let bgPath = Path(roundedRect: paddedRect, cornerRadius: 4)
                context.fill(bgPath, with: .color(highlightColor.opacity(0.25)))
                context.stroke(bgPath, with: .color(highlightColor.opacity(0.5)), lineWidth: 1)
            }
        }
        .animation(.spring(response: 0.15, dampingFraction: 0.85), value: session.currentWordRect?.origin.x)
        .animation(.spring(response: 0.15, dampingFraction: 0.85), value: session.currentWordRect?.origin.y)
        .allowsHitTesting(false)
    }

    private func screenToLocal(_ rect: CGRect, screenFrame: CGRect, canvasSize: CGSize) -> CGRect {
        let x = rect.origin.x - screenFrame.origin.x
        let y = canvasSize.height - (rect.origin.y - screenFrame.origin.y) - rect.height
        return CGRect(x: x, y: y, width: rect.width, height: rect.height)
    }
}
