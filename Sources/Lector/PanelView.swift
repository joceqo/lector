import AppKit
import AVFoundation
import SwiftUI

enum ReadingState: Equatable {
    case idle, extracting, reading, paused
    case error(String)
}

enum HighlightStyle: String, CaseIterable {
    case underline, background
}

struct PanelView: View {
    @ObservedObject var readingSession: ReadingSession
    @ObservedObject var permissionManager: PermissionManager

    @State private var selectedVoiceIdentifier: String = AVSpeechSynthesisVoice.speechVoices().first?.identifier ?? ""

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    var body: some View {
        VStack(spacing: 0) {
            panelHeader
            Divider()
                .background(DS.Colors.borderSubtle)
            if !permissionManager.allPermissionsGranted {
                permissionsSection
            }
            if permissionManager.allPermissionsGranted {
                controlsSection
                settingsSection
            }
            Divider()
                .background(DS.Colors.borderSubtle)
            footerSection
        }
        .frame(width: 320)
        .background(panelBackground)
        .onAppear {
            permissionManager.checkPermissions()
            let voices = AVSpeechSynthesisVoice.speechVoices()
            if selectedVoiceIdentifier.isEmpty, let first = voices.first {
                selectedVoiceIdentifier = first.identifier
            }
        }
    }

    private var panelBackground: some View {
        RoundedRectangle(cornerRadius: DS.CornerRadius.extraLarge, style: .continuous)
            .fill(DS.Colors.background)
            .overlay(
                RoundedRectangle(cornerRadius: DS.CornerRadius.extraLarge, style: .continuous)
                    .stroke(DS.Colors.borderSubtle, lineWidth: 1)
            )
    }

    private var panelHeader: some View {
        HStack(spacing: 10) {
            Text("Lector")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DS.Colors.textPrimary)
            statusDot
            Spacer(minLength: 0)
            Button {
                NotificationCenter.default.post(name: .lectorDismissPanel, object: nil)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DS.Colors.textSecondary)
            }
            .buttonStyle(.plain)
            .pointerCursor()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var statusDot: some View {
        Circle()
            .fill(headerStatusColor)
            .frame(width: 8, height: 8)
    }

    private var headerStatusColor: Color {
        switch readingSession.state {
        case .idle, .extracting:
            return DS.Colors.textTertiary
        case .reading:
            return DS.Colors.highlightColor
        case .paused:
            return DS.Colors.accentText
        case .error:
            return DS.Colors.destructive
        }
    }

    private var permissionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PERMISSIONS")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(DS.Colors.textTertiary)
                .tracking(0.6)
                .padding(.horizontal, 14)
                .padding(.top, 12)

            permissionRow(
                granted: permissionManager.hasAccessibilityPermission,
                icon: "hand.raised.fill",
                title: "Accessibility",
                action: { permissionManager.requestAccessibilityPermission() }
            )
            permissionRow(
                granted: permissionManager.hasScreenRecordingPermission,
                icon: "camera.fill",
                title: "Screen Recording",
                action: { permissionManager.requestScreenRecordingPermission() }
            )
            .padding(.bottom, 12)
        }
    }

    private func permissionRow(
        granted: Bool,
        icon: String,
        title: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(granted ? DS.Colors.textTertiary : DS.Colors.warning)
                .frame(width: 22, alignment: .center)
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(DS.Colors.textPrimary)
            Spacer(minLength: 0)
            if granted {
                HStack(spacing: 6) {
                    Circle()
                        .fill(DS.Colors.success)
                        .frame(width: 6, height: 6)
                    Text("Granted")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DS.Colors.textSecondary)
                }
            } else {
                Button("Grant", action: action)
                    .buttonStyle(.borderedProminent)
                    .tint(Color(nsColor: .controlAccentColor))
                    .controlSize(.small)
                    .pointerCursor()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    private var controlsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                readingSession.startReading()
            } label: {
                Text("Read Screen")
            }
            .buttonStyle(DSPrimaryButtonStyle())
            .padding(.horizontal, 14)
            .padding(.top, 14)

            HStack(spacing: 10) {
                pauseResumeButton
                Button {
                    readingSession.stop()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(DSSecondaryButtonStyle())
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)

            Text("⌘⇧R anywhere to start reading")
                .font(.system(size: 11))
                .foregroundStyle(DS.Colors.textTertiary)
                .padding(.horizontal, 14)
                .padding(.bottom, 4)
        }
    }

    private var pauseResumeButton: some View {
        Group {
            switch readingSession.state {
            case .reading:
                Button {
                    readingSession.pause()
                } label: {
                    Label("Pause", systemImage: "pause.fill")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(DSSecondaryButtonStyle())
            case .paused:
                Button {
                    readingSession.resume()
                } label: {
                    Label("Resume", systemImage: "play.fill")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(DSSecondaryButtonStyle())
            default:
                Button {
                    readingSession.pause()
                } label: {
                    Label("Pause", systemImage: "pause.fill")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(DSSecondaryButtonStyle())
                .disabled(true)
                .opacity(0.45)
            }
        }
    }

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Speed")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DS.Colors.textSecondary)
                Spacer()
                Text(String(format: "%.1f×", readingSession.speechRate))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(DS.Colors.textTertiary)
            }
            Slider(value: Binding(
                get: { Double(readingSession.speechRate) },
                set: { readingSession.speechRate = Float($0) }
            ), in: 0.3 ... 1.0, step: 0.1)
            .tint(DS.Colors.accent)

            VStack(alignment: .leading, spacing: 8) {
                Text("Highlight")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DS.Colors.textSecondary)
                Picker("Highlight", selection: $readingSession.highlightStyle) {
                    ForEach(HighlightStyle.allCases, id: \.self) { style in
                        Text(style == .underline ? "Underline" : "Background")
                            .tag(style)
                    }
                }
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Voice")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DS.Colors.textSecondary)
                Picker("Voice", selection: $selectedVoiceIdentifier) {
                    ForEach(AVSpeechSynthesisVoice.speechVoices(), id: \.identifier) { voice in
                        Text(voiceDisplayName(voice)).tag(voice.identifier)
                    }
                }
                .labelsHidden()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func voiceDisplayName(_ voice: AVSpeechSynthesisVoice) -> String {
        let name = voice.name
        return name.isEmpty ? voice.identifier : name
    }

    private var footerSection: some View {
        HStack {
            Text("v\(appVersion)")
                .font(.system(size: 11))
                .foregroundStyle(DS.Colors.textTertiary)
            Spacer()
            Button("Quit Lector") {
                NSApplication.shared.terminate(nil)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(DS.Colors.accentText)
            .buttonStyle(.plain)
            .pointerCursor()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
